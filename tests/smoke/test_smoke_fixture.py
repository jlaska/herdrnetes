"""Fixture mode: the real `hn` CLI against the shared replay stubs (tests/stubs, stateful world), offline, in CI.

A whole lifecycle runs through `hn create/list/status/delete/repo status`: two sandboxes, panes registered in a
replayed Herdr session, the configured `identity.principal_argv` stub, and the deletion-protection refusal of a
dirty tree. Every step is a real check: the negative fixtures below each break exactly one thing and the suite
must report the matching step as failed (a check that cannot fail would show here). Nothing is live.
"""
from __future__ import annotations

from pathlib import Path

import pytest
from smokelib import FixtureHn, Report, SmokeConfig, fixture_env, hn_driver, run_smoke

CFG = SmokeConfig(settle_polls=1, settle_interval_s=0)
EXPECTED_STEPS = {
    "create", "two_sandboxes", "created_are_listed", "baseline:registered", "baseline:reattach_auto",
    "baseline:no_cross_wiring", "baseline:input_usable", "baseline:status_exit", "restart_happened",
    "after_restart:registered", "egress_control", "egress_denied", "audit_counts", "audit_scope",
    "upgrade:image_changed", "after_upgrade:status_exit", "git:commit_push", "git:fresh_create", "git:fresh_recovers",
    "deletion_protection", "deletion_protection:probe_reports_risk",
    "same_workspace", "distinct_pane", "pvc_bound", "pvc_distinct", "conversation_resumes", "conversation_distinct",
    "d7:third_started", "d7:third_deleted", "d7:same_pane", "d7:same_process", "d7:no_cross_wiring",
    "reconnect:same_pane", "reconnect:same_process", "reconnect:no_cross_wiring",
    "attach_kill:same_pane", "attach_kill:same_process", "attach_kill:other_unchanged",
    "forced_pod_delete:happened", "forced_pod_delete:agent_running", "forced_pod_delete:pane_reattached",
    "forced_pod_delete:conversation_resumes", "forced_pod_delete:layout_recorded", "forced_pod_delete:no_cross_wiring",
}


def go(tmp: Path, faults: tuple[str, ...] = (), env_faults: tuple[str, ...] = ()) -> tuple[Report, FixtureHn]:
    drv = hn_driver(tmp, faults)
    return run_smoke(drv, fixture_env(drv, env_faults), CFG, sleep=lambda s: None), drv


def failed(rep: Report) -> set[str]:
    return {r.step for r in rep.results if r.status != "pass"}


def test_fixture_mode_end_to_end(tmp_path: Path) -> None:
    rep, drv = go(tmp_path)
    assert rep.ok, rep.render()
    assert EXPECTED_STEPS <= {r.step for r in rep.results}, "a step silently disappeared"
    assert len(rep.sandboxes) == 4  # two baseline, the D7 third agent (deleted) and the fresh one of the Git workflow
    assert all(r.status == "pass" for r in rep.results)


def test_end_to_end_replays_only_known_calls_and_never_mutates_outside_the_lifecycle(tmp_path: Path) -> None:
    rep, drv = go(tmp_path)
    assert rep.ok, rep.render()
    log = drv.stub_log.read_text(encoding="utf-8").splitlines()
    assert log and not [ln for ln in log if "verdict=refused" in ln]
    assert not [ln for ln in log if "MUTATING=?" in ln], "an unclassified call reached the stubs"
    mutating = [ln for ln in log if "MUTATING=1" in ln]
    # four creates; the only delete replayed is the D7 third agent's (clean); the dirty sandbox's delete is refused
    assert sum("sandbox create" in ln for ln in mutating) == 4
    deletes = [ln for ln in mutating if "delete" in ln]
    # the third's sandbox and its own per-sandbox provider, and nothing that names another sandbox
    assert len(deletes) == 2 and all(rep.deleted[0] in ln for ln in deletes), deletes
    assert rep.cleanup and all(c.startswith(("hn delete", "git push")) for c in rep.cleanup)  # nothing deleted automatically


def test_two_sandboxes_have_distinct_per_name_state(tmp_path: Path) -> None:
    rep, drv = go(tmp_path)
    a, b = rep.sandboxes[:2]
    ps = rep.per_sandbox()
    assert a != b and ps[a]["baseline:registered"] == ps[b]["baseline:registered"] == "pass"
    import json
    st = json.loads(drv.state.read_text(encoding="utf-8"))
    assert st["sandboxes"][a]["ms"] != st["sandboxes"][b]["ms"] and st["sandboxes"][b]["dirty"] is True
    assert st["sandboxes"][a]["dirty"] is False


def test_negative_cross_wired_pane_fails_the_no_cross_wiring_check(tmp_path: Path) -> None:
    rep, _ = go(tmp_path, ("cross_wire",))
    assert not rep.ok
    assert "baseline:no_cross_wiring" in failed(rep) and "baseline:status_exit" in failed(rep)


def test_negative_missing_registration_fails_the_registered_check(tmp_path: Path) -> None:
    rep, _ = go(tmp_path, ("no_registration",))
    assert not rep.ok
    assert {"baseline:registered", "baseline:reattach_auto", "baseline:status_exit"} <= failed(rep)


def test_negative_dirty_probe_reporting_clean_fails_deletion_protection(tmp_path: Path) -> None:
    rep, drv = go(tmp_path, ("probe_clean",))
    assert not rep.ok
    # the later `repo status` of the now-deleted sandbox is rc 5 (unknown), which is an accepted refusal verdict; the
    # check that must catch the bypass is the one that requires the dirty sandbox to still be listed
    assert "deletion_protection" in failed(rep)
    assert any("sandbox delete" in ln for ln in drv.stub_log.read_text(encoding="utf-8").splitlines()), \
        "the negative control must have deleted the dirty sandbox for the check to fail for the right reason"


def test_negative_wrong_principal_blocks_creation(tmp_path: Path) -> None:
    drv = hn_driver(tmp_path)
    drv.env["HN_STUB_PRINCIPAL"] = "herdr"  # the Herdr principal must never create sandboxes
    rep = run_smoke(drv, fixture_env(drv), CFG, sleep=lambda s: None)
    assert not rep.ok and rep.sandboxes == []
    assert not [ln for ln in drv.stub_log.read_text(encoding="utf-8").splitlines() if "sandbox create" in ln]


def test_replay_stub_refuses_an_unknown_world_call(tmp_path: Path) -> None:
    """The world answers only the shapes hn uses; anything else is refused loudly (rc 97), nothing recorded."""
    import subprocess
    drv = hn_driver(tmp_path)
    p = subprocess.run([str(Path(drv.env["PATH"].split(":")[0]) / "openshell"), "sandbox", "frobnicate"], env=drv.env,
                       capture_output=True, text=True, check=False)
    assert p.returncode == 97


def test_doctor_through_the_replay_stubs_is_read_only(tmp_path: Path) -> None:
    """`hn doctor` against the stub world: gateway and Herdr reachable, and not one mutating call reaches the stubs."""
    import json

    from smokelib import ROOT
    drv = hn_driver(tmp_path)
    r = drv.run("doctor", "--json", "--repo-root", str(ROOT))
    d = json.loads(r.out)
    got = {c["name"]: c["status"] for c in d["checks"]}
    assert got["gateway"] == "ok" and got["herdr"] == "ok" and got["config"] == "ok"
    # the committed credential metadata is still empty (fails closed) and the agent image is not in the lock yet
    assert got["credential"] == "unknown" and r.rc == 5
    log = drv.stub_log.read_text(encoding="utf-8").splitlines()
    assert log and not [ln for ln in log if "MUTATING=1" in ln or "MUTATING=?" in ln or "verdict=refused" in ln]


CONTINUITY_FAULTS = [
    ("workspace_split", "same_workspace"),
    ("pvc_shared", "pvc_distinct"),
    ("pvc_unbound", "pvc_bound"),
    ("conversation_lost", "conversation_resumes"),
    ("d7_disturbs", "d7:same_process"),
    ("reconnect_crosswire", "reconnect:same_pane"),
    ("reconnect_restarts_agent", "reconnect:same_process"),
    ("attach_kill_new_pane", "attach_kill:same_pane"),
    ("forced_delete_kills_agent", "forced_pod_delete:agent_running"),
    ("layout_unknown", "forced_pod_delete:layout_recorded"),
]


@pytest.mark.parametrize(("fault", "step"), CONTINUITY_FAULTS)
def test_negative_continuity_fault_fails_its_step_in_fixture_mode(tmp_path: Path, fault: str, step: str) -> None:
    rep, _ = go(tmp_path, env_faults=(fault,))
    assert not rep.ok and step in failed(rep), (fault, sorted(failed(rep)))


def test_forced_pod_delete_has_a_result_slot_per_agent(tmp_path: Path) -> None:
    rep, _ = go(tmp_path)
    ps = rep.per_sandbox()
    for n in rep.sandboxes[:2]:
        assert {ps[n][f"forced_pod_delete:{s}"] for s in ("agent_running", "pane_reattached", "conversation_resumes")} == {"pass"}
        assert ps[n]["pvc_bound"] == "pass" and ps[n]["conversation_resumes"] == "pass"
