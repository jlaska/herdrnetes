"""Fixture mode: the real `hn` CLI against the shared replay stubs (tests/stubs, stateful world), offline, in CI.

A whole lifecycle runs through `hn create/list/status/delete/repo status`: two sandboxes, panes registered in a
replayed Herdr session, the configured `identity.principal_argv` stub, and the deletion-protection refusal of a
dirty tree. Every step is a real check: the negative fixtures below each break exactly one thing and the suite
must report the matching step as failed (a check that cannot fail would show here). Nothing is live.
"""
from __future__ import annotations

from pathlib import Path

from smokelib import FixtureHn, Report, SmokeConfig, fixture_env, hn_driver, run_smoke

CFG = SmokeConfig(settle_polls=1, settle_interval_s=0)
EXPECTED_STEPS = {
    "create", "two_sandboxes", "created_are_listed", "baseline:registered", "baseline:reattach_auto",
    "baseline:no_cross_wiring", "baseline:input_usable", "baseline:status_exit", "restart_happened",
    "after_restart:registered", "egress_control", "egress_denied", "audit_counts", "audit_scope",
    "upgrade:image_changed", "after_upgrade:status_exit", "git:commit_push", "git:fresh_create", "git:fresh_recovers",
    "deletion_protection", "deletion_protection:probe_reports_risk",
}


def go(tmp: Path, faults: tuple[str, ...] = ()) -> tuple[Report, FixtureHn]:
    drv = hn_driver(tmp, faults)
    return run_smoke(drv, fixture_env(drv), CFG, sleep=lambda s: None), drv


def failed(rep: Report) -> set[str]:
    return {r.step for r in rep.results if r.status != "pass"}


def test_fixture_mode_end_to_end(tmp_path: Path) -> None:
    rep, drv = go(tmp_path)
    assert rep.ok, rep.render()
    assert EXPECTED_STEPS <= {r.step for r in rep.results}, "a step silently disappeared"
    assert len(rep.sandboxes) == 3  # two baseline sandboxes and the fresh one of the Git workflow
    assert all(r.status == "pass" for r in rep.results)


def test_end_to_end_replays_only_known_calls_and_never_mutates_outside_the_lifecycle(tmp_path: Path) -> None:
    rep, drv = go(tmp_path)
    assert rep.ok, rep.render()
    log = drv.stub_log.read_text(encoding="utf-8").splitlines()
    assert log and not [ln for ln in log if "verdict=refused" in ln]
    assert not [ln for ln in log if "MUTATING=?" in ln], "an unclassified call reached the stubs"
    mutating = [ln for ln in log if "MUTATING=1" in ln]
    # three creates; the suite deletes nothing (its one delete attempt is refused by deletion protection)
    assert sum("sandbox create" in ln for ln in mutating) == 3
    assert not [ln for ln in mutating if "delete" in ln], "a delete was replayed although every delete was refused"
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
