"""Shared helpers for the status tests: a scripted world behind one RecordingRunner, and a schema subset validator."""
from __future__ import annotations

import json
import shlex
from collections.abc import Sequence
from dataclasses import dataclass, field
from typing import Any

from helpers import CONTRACT
from hn import config
from hn.lifecycle import Context
from hn.repo import FakeRepo, ProbeResult, RepoState
from hn.runner import RecordingRunner, Result

CFG = config.parse({"gateway": {"name": "gw", "workspace": "ws"},
                    "herdr": {"access": "kubectl", "namespace": "hns", "pod": "herdr-0"}})
A, B = "hn-repo-ab12c", "hn-docs-q7r8s"
MS = {A: 1796952754387, B: 1796952731049}


def schema() -> dict[str, Any]:
    return json.loads((CONTRACT / "status-schema.json").read_text(encoding="utf-8"))


def validate(value: Any, sch: dict[str, Any], path: str = "$") -> list[str]:
    """Validator for the JSON-schema subset used by the contract schemas (no jsonschema dependency)."""
    errs: list[str] = []
    if "const" in sch and value != sch["const"]:
        errs.append(f"{path}: expected {sch['const']!r}")
    t = sch.get("type")
    if t is not None:
        types = t if isinstance(t, list) else [t]
        py = {"object": dict, "array": list, "string": str, "boolean": bool, "integer": int, "null": type(None)}
        ok = any(isinstance(value, py[x]) and not (x == "integer" and isinstance(value, bool)) for x in types)
        if not ok:
            return [*errs, f"{path}: expected {types}, got {type(value).__name__}"]
    if isinstance(value, dict):
        for k in sch.get("required", []):
            if k not in value:
                errs.append(f"{path}: missing {k}")
        props = sch.get("properties", {})
        if sch.get("additionalProperties") is False:
            errs += [f"{path}: unexpected {k}" for k in value if k not in props]
        for k, v in value.items():
            if k in props:
                errs += validate(v, props[k], f"{path}.{k}")
    if isinstance(value, list) and "items" in sch:
        for i, v in enumerate(value):
            errs += validate(v, sch["items"], f"{path}[{i}]")
    if isinstance(value, int) and not isinstance(value, bool) and "minimum" in sch and value < sch["minimum"]:
        errs.append(f"{path}: below minimum")
    return errs


def session(panes: list[tuple[str, int, str | None]], ws: str | None = "herdrnetes") -> str:
    """session.json with a default workspace plus a named one holding (sandbox, ms, label) panes."""
    named: dict[str, Any] = {}
    for i, (sb, ms, label) in enumerate(panes, start=2):
        p: dict[str, Any] = {"cwd": "<cwd>", "agent_resume": {
            "source": "herdrnetes-openshell", "agent": "openshell", "argv": ["hn-attach", sb, str(ms)]}}
        if label:
            p["label"] = label
        named[str(i)] = p
    return json.dumps({"version": 3, "workspaces": [
        {"custom_name": None, "tabs": [{"panes": {"1": {"cwd": "<cwd>"}}}]},
        {"custom_name": ws, "tabs": [{"panes": named}]}]})


def pod(ready: bool = True, restarts: int = 0, digest: str = "a" * 64) -> str:
    return json.dumps({"status": {"phase": "Running", "containerStatuses": [
        {"ready": ready, "restartCount": restarts, "imageID": f"r.example.invalid/herdr@sha256:{digest}"}]}})


def sts(ready: int = 1, rolling: bool = False) -> str:
    return json.dumps({"spec": {"replicas": 1}, "status": {
        "readyReplicas": ready, "currentRevision": "r1", "updateRevision": "r2" if rolling else "r1"}})


@dataclass
class World:
    sandboxes: dict[str, dict[str, Any]] = field(default_factory=lambda: {
        A: {"phase": "Ready", "ms": MS[A]}, B: {"phase": "Ready", "ms": MS[B]}})
    session_json: str | None = None
    session_rc: int = 0
    pod_json: str = field(default_factory=pod)
    sts_json: str = field(default_factory=sts)
    attach_state: dict[str, str] = field(default_factory=dict)
    server_log: str | None = 'event="persist.restore" outcome="ok"\n'
    gateway_rc: int = 0
    pane_list_json: str | None = None  # None: derived from the session (every labelled pane live, no restore error)
    pane_list_rc: int = 0

    def __post_init__(self) -> None:
        if self.session_json is None:
            self.session_json = session([(A, MS[A], A), (B, MS[B], B)])

    def derived_pane_list(self) -> str:
        try:
            workspaces = json.loads(self.session_json or "{}").get("workspaces", [])
        except ValueError:
            workspaces = []
        panes = [{"pane_id": f"w_1-{i}", "label": p.get("label")}
                 for ws in workspaces for t in ws["tabs"] for i, p in enumerate(t["panes"].values())]
        return json.dumps({"id": "x", "result": {"type": "pane_list", "panes": panes}})

    def handle(self, argv: Sequence[str]) -> Result:
        a = list(argv)
        if a[0] == "openshell":
            if self.gateway_rc:
                return Result(self.gateway_rc, "", "gateway: unauthenticated")
            if "list" in a:
                return Result(0, "NAME PHASE\n" + "".join(f"{n} {s['phase']}\n" for n, s in self.sandboxes.items()), "")
            n = a[-1]
            s = self.sandboxes.get(n)
            if "get" in a and s and a[-3:-1] == ["-o", "json"]:
                return Result(0, json.dumps({"name": s.get("name", n), "phase": s["phase"], "exit_code": None,
                                             "main_process_started_at_ms": s["ms"]}), "")
            return Result(1, "", "not found")
        if a[0] == "kubectl" and "get" in a:
            return Result(0, self.pod_json if "pod" in a else self.sts_json, "")
        if a[0] == "kubectl" and "exec" in a and a[-3:] == ["herdr", "pane", "list"]:
            return Result(self.pane_list_rc, self.pane_list_json or self.derived_pane_list(), "")
        if a[0] == "kubectl" and "exec" in a:
            path = a[-1]
            if path.endswith("session.json"):
                return Result(self.session_rc, self.session_json or "", "")
            if path.endswith(".log"):
                return Result(0 if self.server_log is not None else 1, self.server_log or "", "")
            name = path.rsplit("/", 1)[-1].removesuffix(".json")
            if name in self.attach_state:
                return Result(0, self.attach_state[name], "")
            return Result(1, "", "no such file")
        return Result(97, "", "unexpected " + shlex.join(a))


def clean_probe() -> ProbeResult:
    return ProbeResult.ok(recorded_repos=("/sandbox/r",), repos=(RepoState.pristine("/sandbox/r"),))


def make(world: World | None = None, probes: dict[str, ProbeResult] | None = None) -> tuple[Context, RecordingRunner, FakeRepo]:
    w = world or World()
    runner = RecordingRunner(handler=w.handle)
    return Context(CFG, runner), runner, FakeRepo(results=probes if probes is not None else {A: clean_probe(), B: clean_probe()})
