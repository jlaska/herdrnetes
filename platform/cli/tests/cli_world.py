"""In-memory fake of openshell + herdr + the principal query, driven through a RecordingRunner handler.

Shapes follow the live-shape fixtures (tests/fixtures): `sandbox list` table, `sandbox get -o json`, Herdr
session.json with default + named workspaces. Not live-verified beyond those fixtures.
"""

from __future__ import annotations

import json
import shlex
from collections.abc import Sequence
from dataclasses import dataclass, field

from hn import config
from hn.lifecycle import Context
from hn.repo import FakeRepo
from hn.runner import RecordingRunner, Result

DIGEST = "r.example.invalid/agent@sha256:" + "0" * 64


def make_cfg(**over: object) -> config.Config:
    data: dict[str, object] = {
        "gateway": {"name": "gw", "workspace": "herdrnetes"},
        "herdr": {"access": "kubectl", "namespace": "ns", "pod": "herdr-0"},
        "images": {"agent": DIGEST},
        "providers": {"inference": "hn-anthropic"},
        "repos": {"repo": {"url": "https://example.invalid/o/repo"}},
        "identity": {"operator_principal": "alice", "herdr_principal": "herdr-svc", "principal_argv": list(PRINCIPAL_ARGV)},
        "create": {"ready_timeout_s": 10, "ready_poll_s": 1},
    }
    data.update(over)
    return config.parse(data)


@dataclass
class BranchFakeRepo(FakeRepo):
    """FakeRepo whose hydrate accepts `branch` (the interface G was asked to implement); records it."""

    branches: list[str | None] = field(default_factory=list)

    def hydrate(self, ctx: Context, name: str, alias: str, branch: str | None = None) -> None:  # type: ignore[override]
        super().hydrate(ctx, name, alias)
        self.branches.append(branch)


@dataclass
class Box:
    phase: str = "Ready"
    ms: int = 1000
    get_fails: bool = False
    not_ready_gets: int = 0


@dataclass
class Pane:
    ref: str
    registered: tuple[str, int] | None = None


@dataclass
class World:
    boxes: dict[str, Box] = field(default_factory=dict)
    workspaces: dict[str, list[Pane]] = field(default_factory=dict)  # label -> panes
    principal: str = "alice"
    principal_rc: int = 0
    create_err: str | None = None
    create_collisions: int = 0  # first N creates fail with "already exists" and the name appears in the list
    delete_rc: int = 0
    provider_delete: tuple[int, str] = (0, "")
    herdr_fail: set[str] = field(default_factory=set)
    session_rc: int = 0
    session_text: str | None = None
    list_rc: int = 0
    list_text: str | None = None
    created_not_ready: int = 0
    pending: dict[str, str] = field(default_factory=dict)
    labels: dict[str, str] = field(default_factory=dict)
    get_err: str | None = None
    n_ws: int = 1

    def session(self) -> str:
        wss = [{"id": "w1", "custom_name": None, "public_pane_numbers": {"1": 1},
                "tabs": [{"panes": {"1": {"cwd": "<cwd>"}}}]}]
        for i, (label, panes) in enumerate(self.workspaces.items(), start=2):
            pm: dict[str, dict[str, object]] = {}
            nums: dict[str, int] = {}
            for p in panes:
                n = int(p.ref.split(":p")[1])
                key = str(100 * i + n)
                nums[key] = n
                pm[key] = {"cwd": "<cwd>"}
                if p.registered:
                    pm[key]["agent_resume"] = {"source": "herdrnetes-openshell", "agent": "openshell",
                                               "argv": ["hn-attach", p.registered[0], str(p.registered[1])]}
            wss.append({"id": f"w{i}", "custom_name": label, "public_pane_numbers": nums, "tabs": [{"panes": pm}]})
        return json.dumps({"version": 3, "workspaces": wss})

    def register(self, label: str, name: str, ms: int) -> str:
        panes = self.workspaces.setdefault(label, [])
        ref = f"w{list(self.workspaces).index(label) + 2}:p{len(panes) + 1}"
        panes.append(Pane(ref, (name, ms)))
        return ref

    # -- the handler
    def __call__(self, argv: Sequence[str]) -> Result:
        a = list(argv)
        if is_principal_query(a):
            return Result(self.principal_rc, f"{self.principal}\n" if self.principal else "", "")
        remote = a[a.index("--") + 1:] if a[0] == "kubectl" and "--" in a else (
            shlex.split(" ".join(a[5:])) if a[0] == "ssh" else [])
        if remote:
            return self._remote(remote)
        if a[0] == "openshell":
            return self._openshell(a[1:])
        return Result(97, "", f"world: unexpected argv {a}")

    def _openshell(self, a: list[str]) -> Result:
        verb = (a[0], a[1])
        if verb == ("sandbox", "list"):
            if self.list_rc:
                return Result(self.list_rc, "", "Error: unauthenticated")
            if self.list_text is not None:
                return Result(0, self.list_text, "")
            return Result(0, "NAME PHASE\n" + "".join(f"{n} {b.phase}\n" for n, b in self.boxes.items()), "")
        if verb == ("sandbox", "get"):
            name = a[-1]
            b = self.boxes.get(name)
            if b is None:
                return Result(1, "", self.get_err or f'Error: status: NotFound, message: sandbox "{name}" not found')
            if b.get_fails:
                return Result(1, "", "Error: transport error")
            phase = b.phase
            if b.not_ready_gets > 0:
                b.not_ready_gets -= 1
                phase = "Provisioning"
            return Result(0, json.dumps({"id": "sid", "name": name, "phase": phase, "exit_code": None,
                                         "main_process_started_at_ms": b.ms}, indent=2) + "\n", "")
        if verb == ("sandbox", "create"):
            name = a[a.index("--name") + 1]
            if self.create_err:
                return Result(1, "", self.create_err)
            if self.create_collisions > 0:
                self.create_collisions -= 1
                self.boxes[name] = Box()
                return Result(1, "", "Error: sandbox already exists")
            self.boxes[name] = Box(phase="Ready", ms=2000, not_ready_gets=self.created_not_ready)
            return Result(0, f"created {name}\n", "")
        if verb == ("sandbox", "delete"):
            name = a[-1]
            if self.delete_rc == 0:
                self.boxes.pop(name, None)
                return Result(0, "", "")
            return Result(self.delete_rc, "", "Error: delete failed")
        if verb == ("provider", "delete"):
            return Result(self.provider_delete[0], "", self.provider_delete[1])
        return Result(97, "", f"world: unexpected openshell {a}")

    def _remote(self, r: list[str]) -> Result:
        if r[0] == "cat":
            if self.session_rc:
                return Result(self.session_rc, "", "cat: no such file")
            return Result(0, self.session_text if self.session_text is not None else self.session(), "")
        assert r[0] == "herdr", r
        sub = " ".join(r[1:3])
        if sub in self.herdr_fail:
            return Result(1, "", f"herdr {sub} failed")
        if sub == "workspace create":
            label = r[r.index("--label") + 1]
            self.workspaces[label] = [Pane(f"w{len(self.workspaces) + 2}:p1")]
            return Result(0, json.dumps({"result": {"root_pane": {"pane_id": self.workspaces[label][0].ref}}}), "")
        if sub == "pane split":
            base = r[3]
            for panes in self.workspaces.values():
                if any(p.ref == base for p in panes):
                    ref = f"{base.split(':')[0]}:p{len(panes) + 1}"
                    panes.append(Pane(ref))
                    return Result(0, json.dumps({"result": {"pane": {"pane_id": ref}}}), "")
            return Result(1, "", "no such pane")
        if sub == "pane rename":
            self.labels[r[3]] = r[4]
            return Result(0, "", "")
        if sub == "pane send-text":
            self.pending[r[3]] = r[4]
            return Result(0, "", "")
        if sub == "pane send-keys":
            text = self.pending.pop(r[3], "")
            _, name, ms = text.split()
            for panes in self.workspaces.values():
                for p in panes:
                    if p.ref == r[3]:
                        p.registered = (name, int(ms))
            return Result(0, "", "")
        if sub == "pane close":
            for panes in self.workspaces.values():
                panes[:] = [p for p in panes if p.ref != r[3]]
            return Result(0, "", "")
        return Result(97, "", f"world: unexpected herdr {r}")


# A read-classified argv (the real principal query command is an owner decision); the World answers it.
PRINCIPAL_ARGV = ("openshell", "gateway", "list")


def is_principal_query(argv: list[str]) -> bool:
    return tuple(argv) == PRINCIPAL_ARGV


def make_ctx(world: World | None = None, **cfg_over: object) -> tuple[Context, World, RecordingRunner]:
    w = world or World()
    rr = RecordingRunner(handler=w)
    clock = {"t": 0.0}

    def sleep(s: float) -> None:
        clock["t"] += s

    ctx = Context(make_cfg(**cfg_over), rr, sleep=sleep, monotonic=lambda: clock["t"], now=lambda: "2026-12-12T00:00:00Z")
    return ctx, w, rr
