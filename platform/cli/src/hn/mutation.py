"""The single mutating-call classifier, used by hn.runner and by the replay stubs (tests/stubs/_stub.py).

Allowlist based and fail closed: only an argv built from a *known read verb* is "0" (read-only);
a known state-changing verb is "1"; everything else is "?" (unknown, which every consumer
treats as mutating). Tool names are resolved by basename of argv[0] (the caller decides which
binary runs); remote commands after `--` are matched by exact command string, never by basename.
"""

from __future__ import annotations

import os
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
_GIT_READ = frozenset({"status", "rev-list", "for-each-ref", "ls-remote", "log", "rev-parse", "diff", "show"})
_GIT_DANGEROUS_PREFIXES = ("--output", "--upload-pack", "--exec", "--ext-diff", "--textconv")


def _git_read_only(cmd: Sequence[str]) -> bool:
    rest = list(cmd[1:])
    if rest[:1] == ["-C"] and len(rest) >= 3:
        rest = rest[2:]
    if not rest:
        return False
    sub, args = rest[0], rest[1:]
    if any(a.startswith(_GIT_DANGEROUS_PREFIXES) or a == "-u" for a in args):
        return False
    if sub in _GIT_READ:
        return True
    if sub == "stash":
        return args == ["list"]
    if sub == "branch":
        return all(a in ("--list", "-a", "-r", "-v", "-vv", "--show-current") for a in args)
    if sub == "remote":
        return args in ([], ["-v"])
    return False


def read_only_remote_command(cmd: Sequence[str]) -> bool:
    """Exact-string allowlist of read-only commands that may run inside a sandbox or pod."""
    if not cmd:
        return False
    c = cmd[0]
    if c in ("hn-probe", "/usr/local/bin/hn-probe"):
        return len(cmd) == 1
    if c in _SIMPLE_READ_CMDS:
        return True
    if c == "tail":  # bounded reads only: no follow (-f, -F, -fn5, --follow, --retry), which never ends
        return not any(a.startswith(("--follow", "--retry")) or (a.startswith("-") and not a.startswith("--")
                                                                 and ("f" in a or "F" in a)) for a in cmd[1:])
    if c == "find":
        return not any(a in _FIND_WRITERS or a.startswith("-fprint") for a in cmd[1:])
    if c == "git":
        return _git_read_only(cmd)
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


def classify(argv: Sequence[str]) -> str:
    """"0" read-only, "1" known mutating, "?" unknown (treat as mutating)."""
    if not argv:
        return UNKNOWN
    tool = os.path.basename(argv[0])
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
