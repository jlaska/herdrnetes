#!/usr/bin/env python3
"""Shared fixture-replay stub for openshell, kubectl and herdr (stdlib only).

Usage (via the wrapper executables): _stub.py <tool> [argv...]

Environment:
  HN_STUB_FIXTURES   directory holding <tool>/<verb>.<scenario>.{out,err,rc[,args]}  (required)
  HN_STUB_SCENARIO   default scenario name (default: "default")
  HN_STUB_SCENARIOS  per-verb overrides, "sandbox-get=ready,profile-list=empty"
  HN_STUB_LOG        file to append one line per invocation to (optional)

The verb is the first two non-option tokens after the global options (-g/--gateway,
-n/--namespace, --workspace, --context and their values), joined with "-"
("sandbox list" -> sandbox-list). A fixture may carry <verb>.<scenario>.args, a
whitespace-separated token list that must appear, in order, in the argv; otherwise the
call is refused. Unknown verb, scenario or arguments are REFUSED: rc 97, message on stderr,
nothing replayed. Every invocation is logged before it is answered:

  <tool> MUTATING=<0|1> verdict=<replay|refused> argv=<shlex-joined argv>
"""
from __future__ import annotations

import os
import shlex
import sys
from pathlib import Path

REFUSED_RC = 97
GLOBAL_WITH_VALUE = {"-g", "--gateway", "-n", "--namespace", "--workspace", "--context", "-w"}

MUTATING_VERBS: dict[str, set[str]] = {
    "openshell": {"sandbox-create", "sandbox-delete", "provider-create", "provider-delete",
                  "provider-update", "profile-create", "profile-delete", "sandbox-upload"},
    "kubectl": {"apply-", "create-", "delete-", "patch-", "replace-", "scale-", "annotate-", "label-",
                "edit-", "cordon-", "drain-", "rollout-restart", "rollout-undo", "set-", "taint-"},
    "herdr": {"pane-create", "pane-close", "pane-split", "pane-run", "pane-report-agent",
              "workspace-create", "workspace-close", "tab-create", "tab-close"},
}
# `exec` is mutating unless the remote command is a recognised read-only one.
READONLY_CMDS = {"cat", "ls", "test", "stat", "find", "hn-probe", "head", "wc", "true"}
READONLY_GIT = {"status", "rev-list", "for-each-ref", "ls-remote", "log", "rev-parse", "diff", "stash-list",
                "show", "branch", "remote"}


def split_argv(argv: list[str]) -> tuple[str, list[str]]:
    """Return (verb, rest-after-verb)."""
    i, words = 0, []
    while i < len(argv) and len(words) < 2:
        a = argv[i]
        if a == "--":
            break
        if a in GLOBAL_WITH_VALUE:
            i += 2
            continue
        if a.startswith("-"):
            i += 1
            continue
        words.append(a)
        i += 1
    return "-".join(words), argv[i:]


def remote_command(argv: list[str]) -> list[str]:
    return argv[argv.index("--") + 1:] if "--" in argv else []


def is_mutating(tool: str, verb: str, argv: list[str]) -> bool:
    if verb.endswith("-exec") or verb.startswith("exec"):
        cmd = remote_command(argv)
        if not cmd:
            return True
        if cmd[0] == "git":
            sub = cmd[1] if len(cmd) > 1 else ""
            if sub == "stash" and cmd[2:3] == ["list"]:
                sub = "stash-list"
            return sub not in READONLY_GIT
        return os.path.basename(cmd[0]) not in READONLY_CMDS
    patterns = MUTATING_VERBS.get(tool, set())
    if verb in patterns:
        return True
    return any(p.endswith("-") and verb.startswith(p) for p in patterns)


def log(tool: str, mutating: bool, verdict: str, argv: list[str]) -> None:
    path = os.environ.get("HN_STUB_LOG")
    if not path:
        return
    line = f"{tool} MUTATING={int(mutating)} verdict={verdict} argv={shlex.join(argv)}\n"
    with open(path, "a", encoding="utf-8") as f:
        f.write(line)


def refuse(tool: str, mutating: bool, argv: list[str], why: str) -> int:
    log(tool, mutating, "refused", argv)
    sys.stderr.write(f"hn-stub[{tool}]: REFUSED: {why}: argv={shlex.join(argv)}\n")
    return REFUSED_RC


def scenario_for(verb: str) -> str:
    for item in os.environ.get("HN_STUB_SCENARIOS", "").split(","):
        k, _, v = item.partition("=")
        if k.strip() == verb and v:
            return v.strip()
    return os.environ.get("HN_STUB_SCENARIO", "default")


def main() -> int:
    tool, argv = sys.argv[1], sys.argv[2:]
    verb, _rest = split_argv(argv)
    mut = is_mutating(tool, verb, argv)
    fx = os.environ.get("HN_STUB_FIXTURES")
    if not fx:
        return refuse(tool, mut, argv, "HN_STUB_FIXTURES is not set")
    if not verb:
        return refuse(tool, mut, argv, "no verb in argv")
    scen = scenario_for(verb)
    base = Path(fx) / tool / f"{verb}.{scen}"
    rc_file = base.with_suffix(base.suffix + ".rc")
    if not rc_file.is_file():
        return refuse(tool, mut, argv, f"no fixture {rc_file}")
    args_file = base.with_suffix(base.suffix + ".args")
    if args_file.is_file():
        need = args_file.read_text().split()
        it = iter(argv)
        if not all(tok in it for tok in need):  # ordered-subsequence check
            return refuse(tool, mut, argv, f"fixture requires args {need}")
    log(tool, mut, "replay", argv)
    for suffix, stream in ((".out", sys.stdout), (".err", sys.stderr)):
        p = base.with_suffix(base.suffix + suffix)
        if p.is_file():
            stream.write(p.read_text(encoding="utf-8"))
            stream.flush()
    return int(rc_file.read_text().strip() or "0")


if __name__ == "__main__":
    sys.exit(main())
