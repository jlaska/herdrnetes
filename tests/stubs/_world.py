"""Stateful "world" for the replay stubs (#138, #122): enough memory that the real `hn` can run a whole lifecycle.

STUB-DERIVED. Active only when HN_STUB_STATE names a JSON state file. The world decides WHICH fixture answers a call
(`<tool>/<fixture verb>.<variant>.{out,err,rc[,args]}`, variants named `world...`) and which `{{PLACEHOLDER}}`
values to substitute; all output text lives in the committed template fixtures, the world only supplies names,
numbers and the Herdr session document. It records effects (create, delete, panes) in the state file, but only for a
call that the stub actually answered with rc 0 (see _stub.main). Anything it does not recognise returns None, so the
static fixtures (and the stub's refusal of unknown argv) apply unchanged.

State (JSON): {"counter": int, "sandboxes": {name: {"seq": int, "ms": int, "phase": str, "dirty": bool}},
"workspaces": [{"id", "label", "next_pane", "panes": {pid: {"num": int, "label": str|null, "agent": [name, ms]|null}}}],
"faults": [...]}.
Faults (negative scenarios, set by the test): "cross_wire" labels every pane after the first sandbox's with the first
sandbox's name; "no_registration" never records the second sandbox's `hn-attach` registration; "probe_clean" makes
the work probe report a clean tree although the tree is dirty (a broken probe, so deletion protection is bypassed).
"""
from __future__ import annotations

import json
import re
from collections.abc import Callable
from pathlib import Path
from typing import Any

BASE_MS = 1796952700000
NAME = re.compile(r"hn-[a-z0-9-]{1,16}")
HERE = Path(__file__).resolve().parent
# provenance: tests/fixtures/herdr/session.default-and-named.json (FIND-111) supplies the default workspace; named workspaces are built here
BASE_FIXTURE = HERE.parent / "fixtures" / "herdr" / "session.default-and-named.json"

SESSION_PATH = "/home/herdr/.config/herdr/session.json"  # the configured defaults hn uses (config.DEFAULT_SESSION_PATH, status.py)
SERVER_LOG_PATH = "/home/herdr/.config/herdr/herdr-server.log"
ATTACH_STATE = re.compile(r"/run/hn-attach/(hn-[a-z0-9-]{1,16})\.json")

Handled = tuple[str, str, dict[str, str], Callable[[], None] | None]


def _load(path: Path) -> dict[str, Any]:
    if not path.exists():
        return {"counter": 0, "sandboxes": {}, "workspaces": [], "faults": []}
    return json.loads(path.read_text(encoding="utf-8"))  # type: ignore[no-any-return]


def _save(path: Path, st: dict[str, Any]) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(st, sort_keys=True), encoding="utf-8")
    tmp.replace(path)


def _remote(argv: list[str]) -> list[str]:
    return argv[argv.index("--") + 1:] if "--" in argv else []


def _target_name(argv: list[str], remote_ok: bool = True) -> str | None:
    """The sandbox a get/delete/exec names: `get ... -- NAME` (lifecycle form), else the last NAME-shaped token before `--`."""
    if "--" in argv:
        head, tail = argv[:argv.index("--")], argv[argv.index("--") + 1:]
        if remote_ok and len(tail) == 1 and NAME.fullmatch(tail[0]):
            return tail[0]
    else:
        head = argv
    found = [t for t in head if NAME.fullmatch(t)]
    return found[-1] if found else None


def _session(st: dict[str, Any]) -> str:
    base = json.loads(BASE_FIXTURE.read_text(encoding="utf-8"))
    wss: list[dict[str, Any]] = [base["workspaces"][0]]  # the default workspace, as recorded
    for w in st["workspaces"]:
        panes: dict[str, Any] = {}
        for pid, p in w["panes"].items():
            d: dict[str, Any] = {"cwd": "<cwd>"}
            if p["label"] is not None:
                d["label"] = p["label"]
            if p["agent"] is not None:
                d["agent_resume"] = {"source": "herdrnetes-openshell", "agent": "openshell",
                                     "argv": ["hn-attach", p["agent"][0], str(p["agent"][1])]}
            panes[pid] = d
        wss.append({"id": w["id"], "custom_name": w["label"], "public_pane_numbers": {k: v["num"] for k, v in w["panes"].items()},
                    "tabs": [{"custom_name": None, "panes": panes}]})
    return json.dumps({"version": 3, "workspaces": wss}, indent=2)


def _find_pane(st: dict[str, Any], ref: str) -> tuple[dict[str, Any], str, dict[str, Any]] | None:
    wid, _, num = ref.partition(":p")
    for w in st["workspaces"]:
        if w["id"] == wid:
            for pid, p in w["panes"].items():
                if str(p["num"]) == num:
                    return w, pid, p
    return None


def handle(tool: str, argv: list[str], state_path: Path, verb: str) -> Handled | str | None:
    st = _load(state_path)

    def commit(fn: Callable[[dict[str, Any]], None]) -> Callable[[], None]:
        def run() -> None:
            cur = _load(state_path)
            fn(cur)
            _save(state_path, cur)
        return run

    words = verb.split("-")  # the stub's verb: the first two non-option tokens
    if tool == "openshell":
        return _openshell(st, argv, words, commit)
    if tool == "kubectl" and words[0] == "exec":
        return _kubectl_exec(st, argv, commit)
    return None


def _openshell(st: dict[str, Any], argv: list[str], words: list[str], commit: Any) -> Handled | str | None:
    sbs: dict[str, Any] = st["sandboxes"]
    verb = tuple(words[:2])
    if verb == ("sandbox", "list"):
        if not sbs:
            return "sandbox-list", "empty", {}, None
        rows = "".join(f"{n} {s['phase']}\n" for n, s in sorted(sbs.items(), key=lambda kv: kv[1]["seq"]))
        return "sandbox-list", "world", {"ROWS": rows}, None
    if verb == ("sandbox", "create") and "--name" in argv:
        name = argv[argv.index("--name") + 1]
        if name in sbs:
            return "sandbox-create", "world-exists", {"NAME": name}, None

        def add(cur: dict[str, Any]) -> None:
            cur["counter"] += 1
            cur["sandboxes"][name] = {"seq": cur["counter"], "ms": BASE_MS + cur["counter"] * 1000, "phase": "Ready", "dirty": False}
        return "sandbox-create", "world", {"NAME": name}, commit(add)
    if verb == ("sandbox", "get"):
        got = _target_name(argv)
        if got is None or got not in sbs:
            return "sandbox-missing", "world", {"NAME": got or "unknown"}, None
        return "sandbox-get", "world", {"NAME": got, "MS": str(sbs[got]["ms"]), "PHASE": sbs[got]["phase"]}, None
    if verb == ("sandbox", "delete"):
        name = _target_name(argv, remote_ok=False) or ""
        if name not in sbs:
            return "sandbox-missing", "world", {"NAME": name}, None

        def drop(cur: dict[str, Any]) -> None:
            cur["sandboxes"].pop(name, None)
        return "sandbox-delete", "world", {"NAME": name}, commit(drop)
    if verb == ("provider", "delete"):
        return "provider-delete", "world", {}, None
    if verb == ("sandbox", "exec"):
        box = _target_name(argv, remote_ok=False)  # after `--` comes the command (`hn-probe` is NAME-shaped), not a sandbox
        remote = _remote(argv)
        if box is None or box not in sbs or not remote:
            return "sandbox-missing", "world", {"NAME": box or "unknown"}, None
        if remote[0] == "hn-probe":
            dirty = bool(sbs[box]["dirty"]) and "probe_clean" not in st["faults"]
            return "sandbox-exec-hn-probe", "world-dirty" if dirty else "world", {}, None
        if remote[0] == "hn-hydrate":
            return "sandbox-exec-hn-hydrate", "world", {}, None
    return None


def _kubectl_exec(st: dict[str, Any], argv: list[str], commit: Any) -> Handled | str | None:
    remote = _remote(argv)
    faults: list[str] = st["faults"]
    if remote[:1] == ["cat"] and len(remote) == 2:
        if remote[1] == SESSION_PATH:
            return "exec-herdr-0-session", "world", {"SESSION": _session(st)}, None
        m = ATTACH_STATE.fullmatch(remote[1])
        if m:  # keyed by sandbox: only a sandbox that exists and is registered has a state file (written by hn-attach)
            reg = any(p["agent"] and p["agent"][0] == m.group(1) for w in st["workspaces"] for p in w["panes"].values())
            if reg:
                return "exec-herdr-0-attach-state", "world", {}, None
            return "exec-herdr-0-no-file", "world", {}, None
        if remote[1] == SERVER_LOG_PATH:
            return "exec-herdr-0-server-log", "world", {}, None
        return None
    if remote == ["herdr", "pane", "list"]:  # read-only; the live panes with their labels (no restore_error in the world)
        panes = [{"pane_id": f"{w['id']}:p{p['num']}", "label": p["label"]} for w in st["workspaces"] for p in w["panes"].values()]
        return "exec-herdr-0-pane-list", "world", {"PANES": json.dumps(panes)}, None
    if remote[:2] == ["herdr", "workspace"] and remote[2:3] == ["create"] and "--label" in remote:
        label = remote[remote.index("--label") + 1]
        n = len(st["workspaces"]) + 2  # w1 is the recorded default workspace

        def add_ws(cur: dict[str, Any]) -> None:
            cur["workspaces"].append({"id": f"w{n}", "label": label, "next_pane": 2,
                                      "panes": {"1": {"num": 1, "label": None, "agent": None}}})
        return "exec-herdr-0-workspace-create", "world", {"PANE": f"w{n}:p1"}, commit(add_ws)
    if remote[:3] == ["herdr", "pane", "split"] and len(remote) >= 4:
        found = _find_pane(st, remote[3])
        if found is None:
            return "exec-herdr-0-pane-missing", "world", {}, None
        w = found[0]
        num = w["next_pane"]

        def add_pane(cur: dict[str, Any]) -> None:
            cw = next(x for x in cur["workspaces"] if x["id"] == w["id"])
            cw["panes"][str(cw["next_pane"] + 100)] = {"num": cw["next_pane"], "label": None, "agent": None}
            cw["next_pane"] += 1
        return "exec-herdr-0-pane-split", "world", {"PANE": f"{w['id']}:p{num}"}, commit(add_pane)
    if remote[:2] == ["herdr", "pane"] and len(remote) >= 4 and remote[2] in ("rename", "send-text", "send-keys", "close"):
        found = _find_pane(st, remote[3])
        if found is None:
            return "exec-herdr-0-pane-missing", "world", {}, None
        wid, pid = found[0]["id"], found[1]
        sbs = sorted(st["sandboxes"], key=lambda n: st["sandboxes"][n]["seq"])

        def edit(cur: dict[str, Any]) -> None:
            cw = next(x for x in cur["workspaces"] if x["id"] == wid)
            pane = cw["panes"][pid]
            if remote[2] == "rename" and len(remote) >= 5:
                lab = remote[4]
                if "cross_wire" in faults and sbs and lab != sbs[0]:
                    lab = sbs[0]  # the pane carries the first sandbox's label while registered to its own
                pane["label"] = lab
            elif remote[2] == "send-text" and len(remote) >= 5:
                m = re.fullmatch(r"hn-attach (hn-[a-z0-9-]{1,16}) ([0-9]+)", remote[4])
                if m and not ("no_registration" in faults and len(sbs) >= 2 and m.group(1) == sbs[1]):
                    pane["agent"] = [m.group(1), int(m.group(2))]
            elif remote[2] == "close":
                del cw["panes"][pid]
        return "exec-herdr-0-pane-edit", "world", {}, commit(edit)
    return None
