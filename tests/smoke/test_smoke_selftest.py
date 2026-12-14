"""Self-tests of the smoke steps against an in-process simulation: positive path plus one negative control
per check. Proves the suite DETECTS each failure; says nothing about the real hn (see PROVES.md)."""
from __future__ import annotations

import json
from datetime import UTC, datetime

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
    assert len(per) == 4 and rep.cleanup and all(c.startswith(('hn delete', 'git push')) for c in rep.cleanup)  # two smoke sandboxes, the D7 third agent and the fresh recovery sandbox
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
    (Faults(operator_create_unaudited=True), "audit_counts"),
    (Faults(audit_only_foreign=True), "audit_scope"),
    (Faults(list_omits_created=True), "created_are_listed"),
    (Faults(no_restart=True), "restart_happened"),
    (Faults(egress_control_broken=True), "egress_control"),
    (Faults(status_rc_nonzero_but_healthy=True), "baseline:status_exit"),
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


@pytest.mark.parametrize(("fault", "step"), [
    ("workspace_split", "same_workspace"), ("pvc_shared", "pvc_distinct"), ("pvc_unbound", "pvc_bound"),
    ("conversation_lost", "conversation_resumes"), ("d7_disturbs", "d7:same_process"),
    ("reconnect_crosswire", "reconnect:same_pane"), ("reconnect_restarts_agent", "reconnect:same_process"),
    ("attach_kill_new_pane", "attach_kill:same_pane"), ("forced_delete_kills_agent", "forced_pod_delete:agent_running"),
    ("layout_unknown", "forced_pod_delete:layout_recorded"),
])
def test_negative_continuity_faults_fail_their_step(fault: str, step: str) -> None:
    sim = Sim(faults=Faults(agent_faults=(fault,)))
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert not rep.ok and any(r.step == step and r.status == "fail" for r in rep.results), rep.render()


def test_reconnect_crosswire_is_scored_per_sandbox_and_globally() -> None:
    sim = Sim(faults=Faults(agent_faults=("reconnect_crosswire",)))
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    per = rep.per_sandbox()
    a, b = sorted(per)[:2]
    assert per[a]["reconnect:same_pane"] == "fail" and per[b]["reconnect:same_pane"] == "fail"


def test_blocked_continuity_probe_is_blocked_and_does_not_hide_other_steps() -> None:
    class NoReconnect(Sim):
        def client_reconnect(self) -> None:
            raise Blocked("reconnect transport not available (#25)")
    sim = NoReconnect()
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert not rep.ok and any(r.step == "reconnect" and r.status == "blocked" for r in rep.results)
    assert any(r.step == "attach_kill:same_pane" and r.status == "pass" for r in rep.results)
    assert any(r.step == "git:fresh_recovers" and r.status == "pass" for r in rep.results)


def test_forced_pod_delete_blocked_fills_a_blocked_slot_per_agent() -> None:
    class NoForce(Sim):
        def force_delete_herdr_pod(self) -> None:
            raise Blocked("forced deletion not authorized")
    sim = NoForce()
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    slots = [r for r in rep.results if r.step == "forced_pod_delete:agent_running"]
    assert len(slots) == 2 and all(r.status == "blocked" and r.sandbox for r in slots) and not rep.ok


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
    assert not rep.ok and any(r.step == "create" and r.status == "fail" for r in rep.results)


def test_audit_events_for_other_sandboxes_are_out_of_scope() -> None:
    sim = Sim(faults=Faults(foreign_audit_events=True))
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert rep.ok, rep.render()  # a foreign sandbox's herdr create must not fail this run
    assert "2 out-of-scope" in next(r.detail for r in rep.results if r.step == "audit_scope")


def test_cleanup_lists_exact_commands_and_deletes_nothing() -> None:
    sim = Sim()
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert len(rep.deleted) == 1  # only the D7 third agent, deleted on purpose through plain `hn delete` (clean tree)
    for n in rep.sandboxes:
        line = f"hn delete {n} --discard-unpushed-work --confirm {n}"
        assert (line in rep.cleanup) == (n not in rep.deleted)  # an already-deleted sandbox is not listed for cleanup
    assert any(c.startswith("git push origin --delete smoke/") for c in rep.cleanup)
    assert len(sim.sandboxes) == 3  # four created, the third removed; the dirty one was refused


def test_cleanup_is_listed_even_when_a_step_blocks_midway() -> None:
    class Blocking(Sim):
        def run(self, *args: str) -> CliResult:
            if args[0] == "status":
                raise Blocked("boom")
            return super().run(*args)
    sim = Blocking()
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert not rep.ok and len(rep.sandboxes) == 2 and len(rep.cleanup) == 3


def test_each_branch_is_unique_to_the_run() -> None:
    s1, s2 = Sim(), Sim()
    s2.n = 10
    r1, r2 = run_smoke(s1, s1, CFG, sleep=lambda s: None), run_smoke(s2, s2, CFG, sleep=lambda s: None)
    assert r1.cleanup[-1] != r2.cleanup[-1] and "smoke/" in r1.cleanup[-1]


def test_only_names_reported_by_create_are_adopted() -> None:
    sim = Sim()
    sim.sandboxes.append("hn-preexist-00000")  # present before the run; not created by it
    run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert "hn-preexist-00000" not in sim.adopted and len(sim.adopted) == 4  # two, the D7 third, the fresh one
    assert "hn-preexist-00000" not in sim.dirty


# ---- live authorization (all through the Runner seam; no network)

URL = "https://github.com/jlaska/herdrnetes/issues/122#issuecomment-99"
NS = "smk-ns"
LINE = f"AUTHORIZE smoke namespace={NS} gateway=gw workspace=ws"
GH = "/usr/bin/gh"
NOW = datetime(2026, 12, 12, 12, 0, 0, tzinfo=UTC)
ENV0 = {AUTH_ENV: URL, "HN_SMOKE_GH_BIN": GH}


def comment(login: str = "jlaska", body: str = f"Approved.\n{LINE}\n", issue: str = "122",
            created: str = "2026-12-12T10:00:00Z", updated: str = "2026-12-12T10:00:00Z") -> str:
    return json.dumps({"user": {"login": login}, "body": body, "created_at": created, "updated_at": updated,
                       "issue_url": f"https://api.github.com/repos/jlaska/herdrnetes/issues/{issue}"})


def gh(out: str, rc: int = 0, calls: list[list[str]] | None = None):  # type: ignore[no-untyped-def]
    def run(argv):  # type: ignore[no-untyped-def]
        if calls is not None:
            calls.append(list(argv))
        return CliResult(rc, out, "")
    return run


def auth(run, environ=None, ns: str = NS):  # type: ignore[no-untyped-def]
    return require_live_authorization(run, ns, "gw", "ws", ENV0 if environ is None else environ, now=NOW)


def test_authorization_accepted_records_timestamps_and_scrubs_gh_call() -> None:
    calls: list[list[str]] = []
    rec = auth(gh(comment(), calls=calls))
    assert rec.url == URL and rec.created_at == rec.updated_at == "2026-12-12T10:00:00Z" and "created_at" in str(rec)
    assert calls == [["env", "-u", "GH_HOST", "-u", "GH_ENTERPRISE_TOKEN", "-u", "GH_REPO", GH, "api", "--hostname",
                      "github.com", "repos/jlaska/herdrnetes/issues/comments/99"]]


def test_authorization_freshness_window_is_configurable() -> None:
    old = comment(created="2026-12-08T10:00:00Z", updated="2026-12-08T10:00:00Z")  # 98 h before NOW
    with pytest.raises(Refused):
        auth(gh(old))
    assert auth(gh(old), {**ENV0, "HN_SMOKE_AUTH_MAX_AGE_HOURS": "120"})


@pytest.mark.parametrize(("environ", "run", "ns"), [
    ({}, gh(comment()), NS),                                                    # unset
    ({AUTH_ENV: "yes", "HN_SMOKE_GH_BIN": GH}, gh(comment()), NS),              # not a URL
    ({AUTH_ENV: "/etc/hostname", "HN_SMOKE_GH_BIN": GH}, gh(comment()), NS),    # file form dropped
    ({AUTH_ENV: "https://github.com/jlaska/herdrnetes/issues/122", "HN_SMOKE_GH_BIN": GH}, gh(comment()), NS),
    ({AUTH_ENV: "https://github.com/evil/repo/issues/1#issuecomment-1", "HN_SMOKE_GH_BIN": GH}, gh(comment()), NS),
    ({AUTH_ENV: "https://github.com/jlaska/herdrnetes/issues/12\u0663#issuecomment-99", "HN_SMOKE_GH_BIN": GH}, gh(comment()), NS),  # non-ASCII digit
    ({AUTH_ENV: "https://github.com/jlaska/herdrnetes/issues/122#issuecomment-9\u0669", "HN_SMOKE_GH_BIN": GH}, gh(comment()), NS),
    ({AUTH_ENV: URL}, gh(comment()), NS),                                       # gh path missing
    ({AUTH_ENV: URL, "HN_SMOKE_GH_BIN": "gh"}, gh(comment()), NS),              # gh path not absolute
    (ENV0, gh(comment(login="mallory")), NS),                                   # not the owner
    (ENV0, gh(comment(body="smoke run approved in smk-ns")), NS),               # no exact line
    (ENV0, gh(comment(body=LINE.replace("gw", "other"))), NS),                  # wrong gateway
    (ENV0, gh(comment(body=LINE.replace("ws", "other"))), NS),                  # wrong workspace
    (ENV0, gh(comment(body=LINE + "-2")), NS),                                  # namespace prefix only
    (ENV0, gh(comment(body="x " + LINE)), NS),                                  # not a whole line
    (ENV0, gh(comment()), ""),                                                  # no target namespace
    (ENV0, gh(comment(issue="7")), NS),                                         # comment on another issue
    (ENV0, gh(comment(updated="2026-12-12T11:00:00Z")), NS),                    # edited after posting
    (ENV0, gh(comment(created="", updated="")), NS),                            # no timestamps
    (ENV0, gh(comment(body=LINE + "\n\U0001F916 Generated with [Claude Code](https://claude.com/claude-code)")), NS),
    (ENV0, gh(comment(body=LINE + "\nAgent-generated through the shared account")), NS),
    (ENV0, gh(comment(created="2026-12-12T13:00:00Z", updated="2026-12-12T13:00:00Z")), NS),  # from the future
    ({**ENV0, "HN_SMOKE_AUTH_MAX_AGE_HOURS": "soon"}, gh(comment()), NS),
    (ENV0, gh("", rc=1), NS),                                                   # gh missing/offline/error
    (ENV0, gh("not json"), NS),                                                 # garbage
])
def test_authorization_rejection_paths(environ, run, ns) -> None:  # type: ignore[no-untyped-def]
    with pytest.raises(Refused):
        require_live_authorization(run, ns, "gw", "ws", environ, now=NOW)


def mk_live(run, extra: dict[str, str] | None = None) -> LiveEnv:  # type: ignore[no-untyped-def]
    return LiveEnv(run, namespace=NS, sts="herdr", pod="herdr-0", gateway="gw", workspace="ws",
                   environ={**ENV0, **(extra or {})}, now=NOW)


def gh_then(calls: list[list[str]], other: CliResult | None = None):  # type: ignore[no-untyped-def]
    def run(argv):  # type: ignore[no-untyped-def]
        calls.append(list(argv))
        return CliResult(0, comment(), "") if "api" in argv else (other or CliResult(0, "200", ""))
    return run


def test_liveenv_refuses_before_any_other_command() -> None:
    calls: list[list[str]] = []
    with pytest.raises(Refused):
        LiveEnv(gh("", rc=1, calls=calls), namespace=NS, sts="s", pod="p", gateway="gw", workspace="ws", environ=ENV0, now=NOW)
    assert len(calls) == 1 and "api" in calls[0]


def test_liveenv_exec_only_on_adopted_sandboxes_and_commands_are_asserted() -> None:
    calls: list[list[str]] = []
    live = mk_live(gh_then(calls), {"HN_SMOKE_EGRESS_URL": "https://x.example.invalid/"})
    with pytest.raises(AssertionError):
        live.egress_attempt("hn-other-zzzzz")
    live.adopt("hn-x-aaaaa")
    assert live.egress_attempt("hn-x-aaaaa").state == "allowed"  # http 200 must never count as denied
    assert calls[-1][:7] == ["openshell", "-g", "gw", "sandbox", "exec", "--workspace", "ws"]
    live.restart_herdr()
    assert ["kubectl", "-n", NS, "rollout", "restart", "statefulset/herdr"] in calls


def test_egress_classification_control_never_denied_and_empty_output_unknown() -> None:
    res = iter([CliResult(0, "", "")])
    seq = [CliResult(7, "000", ""), CliResult(127, "", "curl: not found"), CliResult(0, "403", "")]
    it = iter(seq)

    def run(argv):  # type: ignore[no-untyped-def]
        return CliResult(0, comment(), "") if "api" in argv else next(it)

    live = mk_live(run, {"HN_SMOKE_EGRESS_URL": "https://x.example.invalid/", "HN_SMOKE_EGRESS_ALLOWED_URL": "https://y.example.invalid/"})
    live.adopt("x")
    assert [live.egress_attempt("x").state for _ in range(3)] == ["denied", "unknown", "unknown"]
    it2 = iter([CliResult(7, "000", ""), CliResult(0, "", "")])
    live2 = mk_live(lambda a: CliResult(0, comment(), "") if "api" in a else next(it2),
                    {"HN_SMOKE_EGRESS_URL": "https://x.example.invalid/", "HN_SMOKE_EGRESS_ALLOWED_URL": "https://y.example.invalid/"})
    live2.adopt("x")
    assert live2.egress_attempt("x", control=True).state == "unknown"  # a refused connection is not an allowed control
    assert live2.egress_attempt("x", control=True).state == "unknown"  # nor is empty output with rc 0
    del res


def test_upgrade_previous_digest_is_explicit_and_can_pass_when_running_equals_expected() -> None:
    old, new = "sha256:" + "a" * 64, "sha256:" + "b" * 64

    def run(argv):  # type: ignore[no-untyped-def]
        if "api" in argv:
            return CliResult(0, comment(), "")
        return CliResult(0, f"r.example.invalid/herdr@{new}", "")  # the bump already rolled out

    live = mk_live(run, {"HN_SMOKE_PREV_HERDR_DIGEST": old, "HN_SMOKE_EXPECT_HERDR_DIGEST": new})
    assert live.previous_herdr_digest() == old and live.upgrade_herdr_image() == new  # d0 != d1: step can pass
    for extra in ({"HN_SMOKE_EXPECT_HERDR_DIGEST": new},                                    # prev missing
                  {"HN_SMOKE_PREV_HERDR_DIGEST": new, "HN_SMOKE_EXPECT_HERDR_DIGEST": new},  # nothing bumped
                  {"HN_SMOKE_PREV_HERDR_DIGEST": old, "HN_SMOKE_EXPECT_HERDR_DIGEST": "sha256:" + "c" * 64}):  # not rolled out
        with pytest.raises(Blocked):
            mk_live(run, extra).upgrade_herdr_image()


def test_blocked_live_inputs() -> None:
    live = mk_live(gh_then([]))
    live.adopt("x")
    for fn in (lambda: live.egress_attempt("x"), lambda: live.audit_events("t", ["x"]), live.upgrade_herdr_image):
        with pytest.raises(Blocked):
            fn()


def test_audit_command_gets_since_and_requires_sandbox_field() -> None:
    calls: list[list[str]] = []
    line = json.dumps({"principal": "operator", "verb": "create", "sandbox": "x"})
    live = mk_live(gh_then(calls, CliResult(0, line + "\n" + json.dumps({"principal": "p", "verb": "v"}) + "\n", "")),
                   {"HN_SMOKE_AUDIT_CMD": "audit-tool --json"})
    evs = live.audit_events("2026-12-12T00:00:00Z", ["x"])
    assert calls[-1] == ["audit-tool", "--json", "--since", "2026-12-12T00:00:00Z"]
    assert evs == [AuditEvent("operator", "create", "x")]  # the event without a sandbox is dropped


def test_adoption_requires_rc0_and_a_new_name() -> None:
    class Reuse(Sim):  # `hn create` reports a sandbox that already existed
        def run(self, *args: str) -> CliResult:
            if args[0] == "create":
                return CliResult(0, "hn-preexist-00000\n", "")
            return super().run(*args)
    sim = Reuse()
    sim.sandboxes.append("hn-preexist-00000")
    rep = run_smoke(sim, sim, CFG, sleep=lambda s: None)
    assert not rep.ok and sim.adopted == set() and rep.sandboxes == [] and rep.cleanup == []
    assert any(r.status == "blocked" for r in rep.results)

    class Fail(Sim):  # rc != 0 but a new name was reported: listed for cleanup, never adopted
        def run(self, *args: str) -> CliResult:
            r = super().run(*args)
            return CliResult(1, r.out, "boom") if args[0] == "create" else r
    sim2 = Fail()
    rep2 = run_smoke(sim2, sim2, CFG, sleep=lambda s: None)
    assert not rep2.ok and sim2.adopted == set() and len(rep2.sandboxes) == 1 and len(rep2.cleanup) == 2
