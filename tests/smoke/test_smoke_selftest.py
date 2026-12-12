"""Self-tests of the smoke steps against an in-process simulation: positive path plus one negative control
per check. Proves the suite DETECTS each failure; says nothing about the real hn (see PROVES.md)."""
from __future__ import annotations

import json
from pathlib import Path

import pytest
from simulation import Faults, Sim
from smokelib import (
    AUTH_ENV,
    AuditEvent,
    Blocked,
    CliResult,
    LiveEnv,
    Refused,
    SmokeConfig,
    require_live_authorization,
    run_smoke,
)

CFG = SmokeConfig(operator_principal="operator", herdr_principal="herdr", settle_polls=1)


def go(sim: Sim) -> dict[str, str]:
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    return {f"{r.step}/{r.sandbox}" if r.sandbox else r.step: r.status for r in rep.results}


def test_positive_all_pass_with_per_sandbox_results() -> None:
    sim = Sim()
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert rep.ok, rep.render()
    per = rep.per_sandbox()
    assert len(per) == 3  # two smoke sandboxes plus the fresh recovery sandbox
    first, second = sorted(per)[:2]
    for n in (first, second):
        assert per[n]["after_restart:reattach_auto"] == "pass" and per[n]["egress_denied"] == "pass"
        assert per[n]["after_upgrade:input_usable"] == "pass"
    assert json.loads(rep.to_json())["ok"] is True


@pytest.mark.parametrize(("faults", "failing"), [
    (Faults(cross_wire=True), "baseline:no_cross_wiring"),
    (Faults(no_reattach_after_restart=True), "after_restart:reattach_auto"),
    (Faults(input_dead=True), "baseline:input_usable"),
    (Faults(egress="allowed"), "egress_denied"),
    (Faults(egress="unknown"), "egress_denied"),
    (Faults(herdr_creates=True), "audit_counts"),
    (Faults(upgrade_noop=True), "upgrade:image_changed"),
    (Faults(push_fails=True), "git:commit_push"),
    (Faults(fresh_lacks_marker=True), "git:fresh_recovers"),
    (Faults(delete_not_refused=True), "deletion_protection"),
])
def test_negative_controls_each_fault_fails_its_check(faults: Faults, failing: str) -> None:
    results = go(Sim(faults=faults))
    bad = [k for k, v in results.items() if v == "fail"]
    assert any(k.startswith(failing) for k in bad), (failing, bad)
    assert not run_smoke(Sim(faults=faults), Sim(faults=faults), CFG, sleep=lambda s: None).ok


def test_cross_wire_is_scored_per_sandbox_not_globally() -> None:
    sim = Sim(faults=Faults(cross_wire=True))
    per = run_smoke(sim, sim, CFG, sleep=lambda s: None).per_sandbox()
    names = sorted(per)
    assert per[names[0]]["baseline:no_cross_wiring"] == "fail" and per[names[1]]["baseline:no_cross_wiring"] == "pass"


def test_not_implemented_command_is_blocked_never_pass() -> None:
    sim = Sim(not_implemented={"create"})
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert not rep.ok and [r.status for r in rep.results] == ["blocked"]


def test_empty_report_is_not_ok() -> None:
    from smokelib import Report
    assert not Report("x").ok


def test_two_sandboxes_required() -> None:
    class One(Sim):
        def run(self, *args: str) -> CliResult:
            if args[0] == "create" and self.sandboxes:
                return CliResult(0, "", "")
            return super().run(*args)
    sim = One()
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert not rep.ok and any(r.step == "two_sandboxes" and r.status == "fail" for r in rep.results)


def test_audit_event_by_unknown_principal_is_reported_in_detail() -> None:
    sim = Sim()
    sim.audit.append(AuditEvent("stranger", "delete"))
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert "stranger" in next(r.detail for r in rep.results if r.step == "audit_counts")


# ---- live refusal

def test_live_refuses_without_authorization_record() -> None:
    for env in ({}, {AUTH_ENV: ""}, {AUTH_ENV: "yes"}, {AUTH_ENV: "/nonexistent/record"},
                {AUTH_ENV: "https://example.com/issues/1"}):
        with pytest.raises(Refused):
            require_live_authorization(env)


def test_live_accepts_issue_comment_url_and_existing_file(tmp_path: Path) -> None:
    url = "https://github.com/jlaska/herdrnetes/issues/122#issuecomment-1"
    assert require_live_authorization({AUTH_ENV: url}) == url
    f = tmp_path / "record.md"
    f.write_text("owner authorization")
    assert require_live_authorization({AUTH_ENV: str(f)}) == str(f)


def test_liveenv_construction_refuses_and_commands_are_asserted() -> None:
    calls: list[list[str]] = []

    def run(argv):  # type: ignore[no-untyped-def]
        calls.append(list(argv))
        return CliResult(0, "200", "")

    with pytest.raises(Refused):
        LiveEnv(run, namespace="n", sts="herdr", pod="herdr-0", gateway="g", workspace="w", environ={})
    assert calls == []  # refusal happens before any command
    env = {AUTH_ENV: "https://github.com/jlaska/herdrnetes/issues/122#issuecomment-1",
           "HN_SMOKE_EGRESS_URL": "https://blocked.example.invalid/"}
    live = LiveEnv(run, namespace="n", sts="herdr", pod="herdr-0", gateway="g", workspace="w", environ=env)
    assert live.egress_attempt("hn-x-aaaaa").state == "allowed"  # http 200 must never count as denied
    assert calls[-1][:7] == ["openshell", "-g", "g", "sandbox", "exec", "--workspace", "w"]
    live.restart_herdr()
    assert ["kubectl", "-n", "n", "rollout", "restart", "statefulset/herdr"] in calls


def test_live_egress_classification_and_blocked_inputs() -> None:
    env = {AUTH_ENV: "https://github.com/jlaska/herdrnetes/issues/122", "HN_SMOKE_EGRESS_URL": "https://x.example.invalid/"}
    res = iter([CliResult(7, "000", ""), CliResult(127, "", "curl: not found"), CliResult(0, "403", "")])
    live = LiveEnv(lambda a: next(res), namespace="n", sts="s", pod="p", gateway="g", workspace="w", environ=env)
    assert [live.egress_attempt("x").state for _ in range(3)] == ["denied", "unknown", "unknown"]  # 403 with rc 0 is not a denial we can trust
    nolive = LiveEnv(lambda a: CliResult(0, "", ""), namespace="n", sts="s", pod="p", gateway="g", workspace="w",
                     environ={AUTH_ENV: env[AUTH_ENV]})
    for fn in (nolive.egress_attempt, ):
        with pytest.raises(Blocked):
            fn("x")
    with pytest.raises(Blocked):
        nolive.audit_events()
    with pytest.raises(Blocked):
        nolive.upgrade_herdr_image()


def test_empty_curl_output_with_rc0_is_unknown_not_allowed_or_denied() -> None:
    env = {AUTH_ENV: "https://github.com/jlaska/herdrnetes/issues/122", "HN_SMOKE_EGRESS_URL": "https://x.example.invalid/"}
    live = LiveEnv(lambda a: CliResult(0, "", ""), namespace="n", sts="s", pod="p", gateway="g", workspace="w", environ=env)
    assert live.egress_attempt("x").state == "unknown"
