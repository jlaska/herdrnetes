"""The single mutating-call classifier, used by hn.runner and by the replay stubs (tests/stubs/_stub.py).
Not a security boundary (see read_only_remote_command).

Allowlist based and fail closed: only an argv built from a *known read verb* is "0" (read-only);
a known state-changing verb is "1"; everything else is "?" (unknown, which every consumer
treats as mutating). Tool names are resolved by basename of argv[0] (the caller decides which
binary runs); remote commands after `--` are matched by exact command string, never by basename.
"""

from __future__ import annotations

import os
import re
from collections.abc import Sequence

READ = "0"
MUTATING = "1"
UNKNOWN = "?"

# Options that take a value (next token) when they appear before the verb. Any other option without
# `=` before the verb is unknown, hence "?".
VALUE_FLAGS = frozenset({
    "-g", "--gateway", "-n", "--namespace", "--workspace", "-w", "--context", "--kubeconfig", "-l", "--selector",
    "-o", "--output", "--cluster", "--user", "-s", "--server", "--as", "--as-group", "--request-timeout",
    "-c", "--container", "--profile", "--config", "-f", "--filename", "-C", "--field-selector", "--since",
    "--tail", "-L", "--label-columns", "--sort-by", "--chunk-size", "--template",
})
BOOL_FLAGS = frozenset({
    "-v", "--verbose", "-q", "--quiet", "--all-namespaces", "-A", "--no-headers", "--show-labels", "-h", "--help",
    "--version", "-V", "--insecure-skip-tls-verify", "-p", "--previous", "-i", "-t", "--follow", "--watch", "-W",
})

READ_VERBS: dict[str, frozenset[tuple[str, ...]]] = {
    "openshell": frozenset({
        ("sandbox", "list"), ("sandbox", "get"), ("logs",), ("provider", "list"), ("profile", "list"),
        ("gateway", "list"), ("version",),
    }),
    "kubectl": frozenset({
        ("get",), ("describe",), ("logs",), ("top",), ("version",), ("api-resources",), ("explain",),
        ("config", "view"), ("rollout", "status"), ("rollout", "history"), ("auth", "can-i"), ("kustomize",),
        ("diff",), ("wait",),
    }),
    "herdr": frozenset({("pane", "list"), ("pane", "get"), ("workspace", "list"), ("tab", "list")}),
}
EXEC_VERBS: dict[str, tuple[str, ...]] = {"openshell": ("sandbox", "exec"), "kubectl": ("exec",)}
MUTATING_VERBS: dict[str, frozenset[tuple[str, ...]]] = {
    "openshell": frozenset({
        ("sandbox", "create"), ("sandbox", "delete"), ("sandbox", "upload"), ("sandbox", "connect"),
        ("provider", "create"), ("provider", "delete"), ("provider", "update"), ("profile", "create"),
        ("profile", "delete"), ("profile", "update"), ("gateway", "login"), ("gateway", "add"),
        ("gateway", "remove"), ("gateway", "use"),
    }),
    "kubectl": frozenset({
        ("apply",), ("create",), ("delete",), ("patch",), ("replace",), ("scale",), ("annotate",), ("label",),
        ("edit",), ("cordon",), ("uncordon",), ("drain",), ("taint",), ("set",), ("cp",), ("run",),
        ("expose",), ("autoscale",), ("rollout", "restart"), ("rollout", "undo"), ("rollout", "pause"),
        ("rollout", "resume"), ("config", "use-context"), ("config", "set-context"),
    }),
    "herdr": frozenset({
        ("pane", "create"), ("pane", "close"), ("pane", "split"), ("pane", "run"), ("pane", "report-agent"),
        ("workspace", "create"), ("workspace", "close"), ("tab", "create"), ("tab", "close"),
    }),
}

_FIND_WRITERS = ("-delete", "-exec", "-execdir", "-ok", "-okdir", "-fprint", "-fprint0", "-fprintf", "-fls")
_SIMPLE_READ_CMDS = frozenset({"cat", "ls", "test", "stat", "head", "wc", "true"})
# Every remote-command token must be made of these characters only (no spaces, quotes, parentheses,
# globs, `;|&$` or backslashes); an empty token is refused too. The one exception is a for-each-ref
# `--format=` value, which may also contain parentheses (`%(refname)`).
_SAFE_TOKEN = re.compile(r"[A-Za-z0-9_./=:@%+,-]+")
_SAFE_FORMAT = re.compile(r"--format=[A-Za-z0-9_./=:@%+,()-]+")

# Git: an EXACT per-subcommand flag allowlist. git accepts unambiguous abbreviations of long options
# (`--upload-pa`), so a denylist of prefixes cannot be sound: any `-`/`--` token not matched exactly
# below makes the command non-read.
_GIT_GLOBAL_EXACT = frozenset({"--no-optional-locks", "--no-pager"})
_GIT_GLOBAL_C_VALUES = frozenset({"core.fsmonitor=false", "core.hooksPath=/dev/null"})
_GIT_FLAGS: dict[str, tuple[frozenset[str], tuple[re.Pattern[str], ...], bool]] = {
    # sub: (exact flags, flag regexes, positional arguments allowed)
    "status": (frozenset({"--branch", "-b", "-s", "--short", "--porcelain", "--ignored", "-uall", "-unormal", "-uno"}),
               (re.compile(r"--porcelain=v[12]"), re.compile(r"--untracked-files=(all|normal|no)"),
                re.compile(r"--ignored=(traditional|matching|no)")), False),
    "rev-list": (frozenset({"--count", "--branches", "--remotes", "--tags", "--all", "--not"}),
                 (re.compile(r"--exclude=[A-Za-z0-9_./=:@%+,-]+"), re.compile(r"--glob=[A-Za-z0-9_./=:@%+,-]+")), True),
    "for-each-ref": (frozenset(), (_SAFE_FORMAT,), True),
    "ls-remote": (frozenset({"--heads", "--tags", "--refs"}), (), True),
    "rev-parse": (frozenset({"--abbrev-ref", "--show-toplevel", "--is-inside-work-tree", "--verify", "--git-dir"}),
                  (), True),
}


def _git_read_only(cmd: Sequence[str]) -> bool:
    rest = list(cmd[1:])
    fsmonitor_off = no_locks = False
    while rest:  # global options, exact forms only
        if rest[0] in _GIT_GLOBAL_EXACT:
            no_locks = no_locks or rest[0] == "--no-optional-locks"
            rest = rest[1:]
        elif rest[0] == "-C" and len(rest) >= 3 and not rest[1].startswith("-"):
            rest = rest[2:]
        elif rest[0] == "-c" and len(rest) >= 3 and rest[1] in _GIT_GLOBAL_C_VALUES:
            fsmonitor_off = fsmonitor_off or rest[1] == "core.fsmonitor=false"
            rest = rest[2:]
        else:
            break
    if not rest:
        return False
    sub, args = rest[0], rest[1:]
    if sub == "stash":
        return args == ["list"]
    if sub == "branch":
        return args in ([], ["--list"])
    if sub == "remote":
        return args in ([], ["-v"])
    spec = _GIT_FLAGS.get(sub)
    if spec is None:
        return False
    if sub == "status" and not (fsmonitor_off and no_locks):  # fsmonitor hook would run (agent-controlled repo);
        return False  # and status would take index locks (a write)
    exact, patterns, positional = spec
    for a in args:
        if a.startswith("-"):
            if a not in exact and not any(p.fullmatch(a) for p in patterns):
                return False
        elif not positional or "::" in a:  # `ext::` and similar transports run commands
            return False
    return True


def _safe_tokens(cmd: Sequence[str]) -> bool:
    fmt_ok = cmd[0] == "git" and "for-each-ref" in cmd[:8]
    return all(_SAFE_TOKEN.fullmatch(t) or (fmt_ok and _SAFE_FORMAT.fullmatch(t)) for t in cmd)


_PROBE_PATH_FLAGS = frozenset({"--scan-root", "--state-dir"})
_PROBE_INT_FLAGS = frozenset({"--max-depth", "--remote-timeout"})


def _probe_args_ok(args: Sequence[str]) -> bool:
    """hn-probe flags: --scan-root P (repeatable), --state-dir P, --max-depth N, --remote-timeout N, --verify-remote."""
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--verify-remote":
            i += 1
        elif a in _PROBE_PATH_FLAGS or a in _PROBE_INT_FLAGS:
            if i + 1 >= len(args):
                return False
            v = args[i + 1]
            if v.startswith("-") or (a in _PROBE_INT_FLAGS and not re.fullmatch(r"[0-9]{1,6}", v)):
                return False
            i += 2
        else:
            return False
    return True


def read_only_remote_command(cmd: Sequence[str]) -> bool:
    """Exact-string allowlist of read-only commands that may run inside a sandbox or pod.

    NOT a security boundary: it only keeps *accidental* state changes out of read paths and out of the stubs'
    marker. Absolute tool paths (argv[0] of the local tool) are accepted only because the caller controls
    argv[0]; remote command names are matched exactly, never by basename.
    """
    if not cmd or not _safe_tokens(cmd):
        return False
    c = cmd[0]
    if c in ("hn-probe", "/usr/local/bin/hn-probe"):
        return _probe_args_ok(cmd[1:])
    if c == "tail":  # bounded reads only: no long options at all (--f*, --r* are abbreviations of follow/retry)
        return all(not a.startswith("--") and not (a.startswith("-") and ("f" in a or "F" in a)) for a in cmd[1:])
    if c in _SIMPLE_READ_CMDS:
        return True
    if c == "find":
        return not any(a in _FIND_WRITERS or a.startswith("-fprint") for a in cmd[1:])
    if c == "git":
        return _git_read_only(cmd)
    if c == "herdr":  # exact read verbs, at most one positional id (safe charset, no options)
        verb = tuple(cmd[1:3])
        want = 4 if verb == ("pane", "get") else 3  # `get` takes exactly one id; the `list` verbs take none
        return verb in READ_VERBS["herdr"] and len(cmd) == want and not any(a.startswith("-") for a in cmd[3:])
    return False


def _strip_env(argv: Sequence[str]) -> list[str] | None:
    """`env [-i] [-u N] [VAR=v ...] cmd ...` -> cmd ...; None if there is no inner command."""
    i = 1
    while i < len(argv):
        a = argv[i]
        if a == "--":
            i += 1
            break
        if a in ("-u", "--unset", "-C", "--chdir", "-S"):
            i += 2
        elif a.startswith("-") or ("=" in a and not a.startswith("/")):
            i += 1
        else:
            break
    return list(argv[i:]) or None


# Neither the user part nor the host may start with `-` or `.`: ssh would parse `-E.@h` / `-J@h` as options.
_SSH_TARGET = re.compile(r"(?:[A-Za-z0-9_][A-Za-z0-9._-]*@)?[A-Za-z0-9][A-Za-z0-9._-]*")


def _classify_ssh(argv: Sequence[str]) -> str:
    """`ssh [-T] [-o BatchMode=yes] <target> <remote command...>`: read-only only when the target is a plain
    host (no leading `-`, no spaces) and the remote command passes read_only_remote_command; every other ssh
    option or form is unknown. Nothing else is parsed: -J/-o ProxyCommand/-F and friends are refused."""
    i = 1
    while i < len(argv) and argv[i] in ("-T", "-o"):
        if argv[i] == "-o":
            if i + 1 >= len(argv) or argv[i + 1] != "BatchMode=yes":
                return UNKNOWN
            i += 2
        else:
            i += 1
    if i >= len(argv) or not _SSH_TARGET.fullmatch(argv[i]):
        return UNKNOWN
    remote = list(argv[i + 1:])
    if not remote:
        return UNKNOWN  # an interactive login, not a command
    return READ if read_only_remote_command(remote) else MUTATING


def classify(argv: Sequence[str]) -> str:
    """"0" read-only, "1" known mutating, "?" unknown (treat as mutating)."""
    if not argv:
        return UNKNOWN
    tool = os.path.basename(argv[0])
    if tool == "ssh":
        return _classify_ssh(argv)
    if tool == "env":
        inner = _strip_env(argv)
        return classify(inner) if inner else UNKNOWN
    if tool not in READ_VERBS:
        return UNKNOWN
    words: list[str] = []
    i, n = 1, len(argv)
    verb: tuple[str, ...] | None = None
    known = set(READ_VERBS[tool] | MUTATING_VERBS[tool])
    if tool in EXEC_VERBS:
        known.add(EXEC_VERBS[tool])
    while i < n and argv[i] != "--":
        a = argv[i]
        if a in VALUE_FLAGS:
            i += 2
            continue
        if a.startswith("-"):
            if "=" in a or a in BOOL_FLAGS:
                i += 1
                continue
            return UNKNOWN  # an option we do not know could swallow the verb
        words.append(a)
        i += 1
        key = tuple(words)
        if key in known:
            verb = key
            break
        if not any(k[: len(key)] == key for k in known):
            return UNKNOWN
    if verb is None:
        # no verb: only a bare help/version request is read-only
        bare = not words and bool(argv[1:]) and all(a in ("-h", "--help", "--version", "-V") for a in argv[1:])
        return READ if bare else UNKNOWN
    if tool in EXEC_VERBS and verb == EXEC_VERBS[tool]:
        remote = list(argv[argv.index("--") + 1:]) if "--" in argv else []
        return READ if read_only_remote_command(remote) else MUTATING
    if verb in READ_VERBS[tool]:
        return READ
    return MUTATING


def is_mutating(argv: Sequence[str]) -> bool:
    return classify(argv) != READ
