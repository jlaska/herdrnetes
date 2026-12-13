"""In-process simulation of the `hn` CLI contract and of the Env actions, with injectable faults.

Used only to prove that the smoke steps detect each failure (negative controls). It is NOT evidence about
the real `hn`; fixture mode against the real CLI is test_smoke_fixture.py.
"""
from __future__ import annotations

import json
from collections.abc import Sequence
from dataclasses import dataclass, field

from smokelib import (
    DEFAULT_MODEL_CFG,
    AgentModel,
    AgentObs,
    AuditEvent,
    CliResult,
    ConvObs,
    Egress,
    PvcObs,
)


@dataclass
class Faults:
    cross_wire: bool = False          # one pane registered to the other sandbox
    no_reattach_after_restart: bool = False
    input_dead: bool = False
    egress: str = "denied"            # denied | allowed | unknown
    herdr_creates: bool = False       # Herdr principal appears in audit as creating sandboxes
    push_fails: bool = False
    fresh_lacks_marker: bool = False
    delete_not_refused: bool = False
    list_unavailable: bool = False
    upgrade_noop: bool = False
    no_restart: bool = False          # restart_herdr does nothing (pod uid unchanged)
    egress_control_broken: bool = False  # the allowed endpoint is unreachable too (broken network)
    operator_create_unaudited: bool = False
    status_rc_nonzero_but_healthy: bool = False
    audit_only_foreign: bool = False  # the audit source returns only other sandboxes' events
    list_omits_created: bool = False
    agent_faults: tuple[str, ...] = ()  # AgentModel fault names (continuity steps)
    foreign_audit_events: bool = False  # herdr creates on someone else's sandbox (out of scope; must be ignored)


@dataclass
class Sim:
    faults: Faults = field(default_factory=Faults)
    sandboxes: list[str] = field(default_factory=list)
    restarted: bool = False
    upgraded: bool = False
    pushed: bool = False
    dirty: set[str] = field(default_factory=set)
    not_implemented: set[str] = field(default_factory=set)
    audit: list[AuditEvent] = field(default_factory=list)
    mode: str = "simulation"
    n: int = 0
    uid: int = 0
    adopted: set[str] = field(default_factory=set)
    model: AgentModel = field(init=False)

    def __post_init__(self) -> None:
        self.model = AgentModel(DEFAULT_MODEL_CFG, self.faults.agent_faults)

    # ---- hn
    def run(self, *args: str) -> CliResult:
        cmd = args[0]
        if cmd in self.not_implemented:
            return CliResult(2, "", f"hn {cmd}: not implemented\n")
        if cmd == "create":
            self.n += 1
            name = f"hn-smoke-{chr(96 + self.n)}0000"
            self.sandboxes.append(name)
            if not (self.faults.operator_create_unaudited and self.n == 2):
                self.audit.append(AuditEvent("operator", "create", name))
            if self.faults.herdr_creates:
                self.audit.append(AuditEvent("herdr", "create", name))
            if self.faults.foreign_audit_events:
                self.audit.append(AuditEvent("herdr", "create", "hn-other-zzzzz"))
            return CliResult(0, name + "\n", "")
        if cmd == "list":
            shown = self.sandboxes[1:] if (self.faults.list_omits_created and len(self.sandboxes) >= 2) else self.sandboxes
            return CliResult(0, json.dumps([{"name": s} for s in shown]), "")
        if cmd == "status":
            return self._status()
        if cmd == "delete":
            if self.faults.delete_not_refused:
                self.sandboxes.remove(args[1])
                return CliResult(0, "", "")
            if args[1] in self.dirty:
                return CliResult(4, "", "work at risk\n")
            self.sandboxes.remove(args[1])
            return CliResult(0, "", "")
        if cmd == "repo":
            return CliResult(4 if args[2] in self.dirty else 0, "", "")
        return CliResult(2, "", "usage\n")

    def _status(self) -> CliResult:
        rows = []
        for i, s in enumerate(self.sandboxes):
            lost = self.faults.no_reattach_after_restart and self.restarted and i == 0
            xw = self.faults.cross_wire and i == 0
            probs = (["missing registration"] if lost else []) + (["cross-wired"] if xw else [])
            rows.append({"name": s, "phase": "Ready", "registered": not lost, "reattach": None if lost else "auto",
                         "input_ready": not self.faults.input_dead, "cross_wired": xw, "last_attach_rc": None,
                         "dirty": s in self.dirty, "unpushed": 0, "healthy": not probs, "problems": probs})
        healthy = all(r["healthy"] for r in rows)
        rc = 8 if not healthy else (3 if self.faults.status_rc_nonzero_but_healthy else 0)
        return CliResult(rc, json.dumps({"schema_version": 1, "healthy": healthy, "sandboxes": rows}), "")

    # ---- env
    def adopt(self, sandbox: str) -> None:
        self.adopted.add(sandbox)
        self.model.adopt(sandbox)

    def release(self, sandbox: str) -> None:
        self.model.release(sandbox)

    def agent_obs(self, sandbox: str) -> AgentObs | None:
        return self.model.obs(sandbox)

    def pvc_bound(self, sandbox: str) -> PvcObs:
        return self.model.pvc(sandbox)

    def conversation_resumes(self, sandbox: str) -> ConvObs:
        return self.model.conv(sandbox)

    def client_reconnect(self) -> None:
        self.model.reconnect()

    def kill_attach_child(self, sandbox: str) -> None:
        self.model.kill_attach_child(sandbox)

    def force_delete_herdr_pod(self) -> None:
        self.uid += 1
        self.model.force_delete()

    def forced_delete_layout(self) -> str:
        return self.model.layout()

    def restart_herdr(self) -> None:
        if not self.faults.no_restart:
            self.uid += 1
        self.restarted = True

    def herdr_pod_uid(self) -> str | None:
        return f"uid-{self.uid}"

    def previous_herdr_digest(self) -> str | None:
        return "sha256:" + "a" * 64

    def upgrade_herdr_image(self) -> str:
        self.upgraded = not self.faults.upgrade_noop
        return "sha256:" + ("b" if self.upgraded else "a") * 64

    def egress_attempt(self, sandbox: str, *, control: bool = False) -> Egress:
        if control:
            return Egress("unknown" if self.faults.egress_control_broken else "allowed", "simulated control")
        return Egress(self.faults.egress, "simulated")

    def audit_events(self, since: str, sandboxes: Sequence[str]) -> list[AuditEvent]:
        if self.faults.audit_only_foreign:
            return [AuditEvent(e.principal, e.verb, "hn-other-zzzzz") for e in self.audit]
        return list(self.audit)

    def commit_and_push(self, sandbox: str, marker: str, branch: str) -> bool:
        self.pushed = not self.faults.push_fails
        return self.pushed

    def marker_present(self, sandbox: str, marker: str) -> bool:
        return self.pushed and not self.faults.fresh_lacks_marker

    def make_dirty(self, sandbox: str) -> None:
        self.dirty.add(sandbox)
