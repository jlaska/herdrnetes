"""In-process simulation of the `hn` CLI contract and of the Env actions, with injectable faults.

Used only to prove that the smoke steps detect each failure (negative controls). It is NOT evidence about
the real `hn`; fixture mode against the real CLI is test_smoke_fixture.py.
"""
from __future__ import annotations

import json
from dataclasses import dataclass, field

from smokelib import AuditEvent, CliResult, Egress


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

    # ---- hn
    def run(self, *args: str) -> CliResult:
        cmd = args[0]
        if cmd in self.not_implemented:
            return CliResult(2, "", f"hn {cmd}: not implemented\n")
        if cmd == "create":
            self.n += 1
            name = f"hn-smoke-{'abcde'[self.n]}0000"
            self.sandboxes.append(name)
            self.audit.append(AuditEvent("operator", "create"))
            if self.faults.herdr_creates:
                self.audit.append(AuditEvent("herdr", "create"))
            return CliResult(0, name + "\n", "")
        if cmd == "list":
            return CliResult(0, json.dumps([{"name": s} for s in self.sandboxes]), "")
        if cmd == "status":
            return self._status()
        if cmd == "delete":
            if self.faults.delete_not_refused:
                self.sandboxes.remove(args[1])
                return CliResult(0, "", "")
            return CliResult(4 if args[1] in self.dirty else 0, "", "work at risk\n")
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
        return CliResult(0 if healthy else 7, json.dumps({"schema_version": 1, "healthy": healthy, "sandboxes": rows}), "")

    # ---- env
    def restart_herdr(self) -> None:
        self.restarted = True

    def herdr_image_digest(self) -> str | None:
        return "sha256:" + ("b" if self.upgraded else "a") * 64

    def upgrade_herdr_image(self) -> str:
        self.upgraded = not self.faults.upgrade_noop
        return self.herdr_image_digest() or ""

    def egress_attempt(self, sandbox: str) -> Egress:
        return Egress(self.faults.egress, "simulated")

    def audit_events(self) -> list[AuditEvent]:
        return list(self.audit)

    def commit_and_push(self, sandbox: str, marker: str) -> bool:
        self.pushed = not self.faults.push_fails
        return self.pushed

    def marker_present(self, sandbox: str, marker: str) -> bool:
        return self.pushed and not self.faults.fresh_lacks_marker

    def make_dirty(self, sandbox: str) -> None:
        self.dirty.add(sandbox)
