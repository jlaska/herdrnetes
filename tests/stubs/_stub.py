#!/usr/bin/env python3
"""Shared fixture-replay stub for openshell, kubectl and herdr (stdlib only).

Usage (via the wrapper executables): _stub.py <tool> [argv...]

Environment:
  HN_STUB_FIXTURES   directory holding <tool>/<verb>.<scenario>.{out,err,rc[,args]}  (required)
  HN_STUB_SCENARIO   default scenario name (default: "default")
  HN_STUB_SCENARIOS  overrides, "sandbox-get=ready,profile-list=empty"; per object `sandbox-get@<name>=error`
  HN_STUB_LOG        file to append one line per invocation to (optional)
  HN_STUB_STATE      JSON state file (optional): turns on the stateful "world" (tests/stubs/_world.py). The world answers
                     the lifecycle verbs from <verb>.world[-variant] TEMPLATE fixtures ({{NAME}} placeholders) and
                     records creates, deletes and Herdr panes in the state file; every other verb falls through to the
                     static fixtures below. Used by tests/smoke fixture mode (#122, #138).

The verb is the first two non-option tokens after the global options (-g/--gateway,
-n/--namespace, --workspace, --context, -o ... and their values), joined with "-"
("sandbox list" -> sandbox-list). A fixture may carry <verb>.<scenario>.args, a
whitespace-separated token list that must appear, in order, in the argv; otherwise the
call is refused. Unknown verb, scenario or arguments are REFUSED: rc 97, message on stderr,
nothing replayed. Every invocation is logged before it is answered:

  <tool> MUTATING=<0|1|?> verdict=<replay|refused> argv=<shlex-joined argv>
"""
from __future__ import annotations

import os
import re
import shlex
import sys
from pathlib import Path

REFUSED_RC = 97
VERB_PART = re.compile(r"[a-z0-9][a-z0-9_-]*")

# The single classifier lives in the product package; the stub imports it (no copy that can drift).
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "platform" / "cli" / "src"))
from hn.mutation import VALUE_FLAGS, classify  # noqa: E402


def split_argv(argv: list[str]) -> tuple[str, list[str]]:
    """Return (verb, rest-after-verb). Verb parts are restricted so a verb can never form a path."""
    i = 0
    words: list[str] = []
    while i < len(argv) and len(words) < 2:
        a = argv[i]
        if a == "--":
            break
        if a in VALUE_FLAGS:
            i += 2
            continue
        if a.startswith("-"):
            i += 1
            continue
        words.append(a)
        i += 1
    return "-".join(words), argv[i:]


def marker(tool: str, argv: list[str]) -> str:
    """MUTATING marker: 0 read-only, 1 known mutating, ? unknown (counts as mutating)."""
    return classify([tool, *argv])


def log(tool: str, mutating: str, verdict: str, argv: list[str]) -> None:
    path = os.environ.get("HN_STUB_LOG")
    if not path:
        return
    line = f"{tool} MUTATING={mutating} verdict={verdict} argv={shlex.join(argv)}\n"
    with open(path, "a", encoding="utf-8") as f:
        f.write(line)


def refuse(tool: str, mutating: str, argv: list[str], why: str) -> int:
    log(tool, mutating, "refused", argv)
    sys.stderr.write(f"hn-stub[{tool}]: REFUSED: {why}: argv={shlex.join(argv)}\n")
    return REFUSED_RC


def scenario_for(verb: str, argv: list[str]) -> str:
    """HN_STUB_SCENARIOS entries: `verb=scen` or, per sandbox/object name, `verb@<token>=scen`."""
    table: dict[str, str] = {}
    for item in os.environ.get("HN_STUB_SCENARIOS", "").split(","):
        k, _, v = item.partition("=")
        if k.strip() and v.strip():
            table[k.strip()] = v.strip()
    for tok in argv:
        if f"{verb}@{tok}" in table:
            return table[f"{verb}@{tok}"]
    return table.get(verb) or os.environ.get("HN_STUB_SCENARIO", "default")


def main() -> int:
    tool, argv = sys.argv[1], sys.argv[2:]
    verb, _rest = split_argv(argv)
    mut = marker(tool, argv)
    fx = os.environ.get("HN_STUB_FIXTURES")
    if not fx:
        return refuse(tool, mut, argv, "HN_STUB_FIXTURES is not set")
    if not verb or not all(VERB_PART.fullmatch(w) for w in verb.split("-") if w) or ".." in verb:
        return refuse(tool, mut, argv, "no usable verb in argv")
    scen = scenario_for(verb, argv)
    subs: dict[str, str] = {}
    commit = None
    state = os.environ.get("HN_STUB_STATE")
    if state:  # stateful world: may choose its own fixture (verb, scenario) and substitutions, or refuse
        import _world
        w = _world.handle(tool, argv, Path(state), verb)
        if isinstance(w, str):
            return refuse(tool, mut, argv, w)
        if w is not None:
            verb, scen, subs, commit = w
    if not VERB_PART.fullmatch(scen):
        return refuse(tool, mut, argv, "bad scenario name")
    base = Path(fx) / tool / f"{verb}.{scen}"
    rc_file = base.with_suffix(base.suffix + ".rc")
    if not rc_file.is_file():
        return refuse(tool, mut, argv, f"no fixture {rc_file}")
    args_file = base.with_suffix(base.suffix + ".args")
    if args_file.is_file() and not args_match(args_file.read_text().split(), argv):
        return refuse(tool, mut, argv, f"fixture requires args {args_file.read_text().split()}")
    log(tool, mut, "replay", argv)
    for suffix, stream in ((".out", sys.stdout), (".err", sys.stderr)):
        p = base.with_suffix(base.suffix + suffix)
        if p.is_file():
            text = p.read_text(encoding="utf-8")
            for k, v in subs.items():
                text = text.replace("{{" + k + "}}", v)
            stream.write(text)
            stream.flush()
    code = int(rc_file.read_text().strip() or "0")
    if commit is not None and code == 0:  # the world records an effect only for a call that was answered successfully
        commit()
    return code


def args_match(need: list[str], argv: list[str]) -> bool:
    """Ordered-subsequence match. A token `re:<regex>` must fullmatch some argv token (pins e.g. a name pattern)."""
    pos = 0
    for tok in need:
        while pos < len(argv):
            a = argv[pos]
            pos += 1
            if (re.fullmatch(tok[3:], a) is not None) if tok.startswith("re:") else (a == tok):
                break
        else:
            return False
    return True


if __name__ == "__main__":
    sys.exit(main())
