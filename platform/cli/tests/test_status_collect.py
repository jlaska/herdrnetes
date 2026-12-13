"""hn status collector: positive path, FIND-111 registrations, named rows for each failure, schema, read-only."""
from __future__ import annotations

import io
import json
from dataclasses import replace

import pytest
from hn import status
from hn.repo import ProbeResult, RepoState
from test_status_support import MS, A, B, World, clean_probe, make, pod, schema, session, sts, validate


def rows(doc: dict) -> dict[str, dict]:  # type: ignore[type-arg]
    return {r["name"]: r for r in doc["sandboxes"]}


def healthy_world() -> World:
    w = World()
    w.attach_state = {A: '{"last_rc": null, "input_ready": true}', B: '{"last_rc": null, "input_ready": true}'}
    return w


def test_healthy_all_rows_and_schema() -> None:
    ctx, runner, repo = make(healthy_world())
    doc = status.collect(ctx, repo=repo)
    assert validate(doc, schema()) == []
    assert doc["healthy"] is True and set(rows(doc)) == {A, B}
    for r in doc["sandboxes"]:
        assert r["registered"] and r["reattach"] == "auto" and r["input_ready"] is True
        assert not r["cross_wired"] and r["healthy"] and r["problems"] == []
        assert (r["dirty"], r["unpushed"], r["phase"]) == (False, 0, "Ready")
    assert runner.mutating_count == 0  # read-only


def test_registrations_found_outside_default_workspace() -> None:
    """FIND-111: the registrations are in a named workspace, not workspaces[0]."""
    ctx, _, repo = make(healthy_world())
    assert all(r["registered"] for r in status.collect(ctx, repo=repo)["sandboxes"])


def test_negative_control_default_workspace_only_lookup_would_miss() -> None:
    w = healthy_world()
    w.session_json = json.dumps({"version": 3, "workspaces": [{"custom_name": None, "tabs": [{"panes": {"1": {"cwd": "x"}}}]}]})
    ctx, _, repo = make(w)
    assert not any(r["registered"] for r in status.collect(ctx, repo=repo)["sandboxes"])


def test_missing_registration_is_a_named_row() -> None:
    w = healthy_world()
    w.session_json = session([(A, MS[A], A)])
    ctx, _, repo = make(w)
    doc = status.collect(ctx, repo=repo)
    r = rows(doc)[B]
    assert doc["healthy"] is False and r["healthy"] is False and r["registered"] is False and r["reattach"] is None
    assert any("missing registration" in p for p in r["problems"]) and rows(doc)[A]["healthy"]


def test_cross_wired_label_names_both_rows() -> None:
    w = healthy_world()
    w.session_json = session([(A, MS[A], A), (A, MS[A], B)])  # pane titled B registered to A
    ctx, _, repo = make(w)
    doc = status.collect(ctx, repo=repo)
    assert doc["healthy"] is False
    assert rows(doc)[A]["cross_wired"] and rows(doc)[B]["cross_wired"]
    assert any("cross-wired" in p for p in rows(doc)[B]["problems"])


def test_cross_wired_identity_swap_detected_without_labels() -> None:
    w = healthy_world()
    w.session_json = session([(A, MS[B], None), (B, MS[A], None)])  # each pane carries the other's identity
    ctx, _, repo = make(w)
    doc = status.collect(ctx, repo=repo)
    assert rows(doc)[A]["cross_wired"] and rows(doc)[B]["cross_wired"] and not doc["healthy"]


def test_negative_control_label_equal_to_registration_is_not_cross_wired() -> None:
    ctx, _, repo = make(healthy_world())
    assert not any(r["cross_wired"] for r in status.collect(ctx, repo=repo)["sandboxes"])


def test_stale_identity_after_sandbox_restart_is_unhealthy() -> None:
    w = healthy_world()
    w.sandboxes[A]["ms"] = MS[A] + 5000
    ctx, _, repo = make(w)
    r = rows(status.collect(ctx, repo=repo))[A]
    assert not r["healthy"] and any("exits 11" in p for p in r["problems"]) and not r["cross_wired"]


def test_duplicate_registration() -> None:
    w = healthy_world()
    w.session_json = session([(A, MS[A], A), (A, MS[A], A), (B, MS[B], B)])
    ctx, _, repo = make(w)
    assert any("duplicate" in p for p in rows(status.collect(ctx, repo=repo))[A]["problems"])


def test_orphan_registration_is_a_row() -> None:
    w = healthy_world()
    w.session_json = session([(A, MS[A], A), (B, MS[B], B), ("hn-gone-zzzzz", 1, None)])
    ctx, _, repo = make(w)
    r = rows(status.collect(ctx, repo=repo))["hn-gone-zzzzz"]
    assert r["phase"] == "missing" and r["registered"] and not r["healthy"]


@pytest.mark.parametrize(("rc", "word"), [(13, "auth_failed"), (11, "identity"), (10, "exited"), (12, "retries")])
def test_attach_rc_surfaced(rc: int, word: str) -> None:
    w = healthy_world()
    w.attach_state[B] = json.dumps({"last_rc": rc, "input_ready": None})
    ctx, _, repo = make(w)
    doc = status.collect(ctx, repo=repo)
    r = rows(doc)[B]
    assert r["last_attach_rc"] == rc and not r["healthy"] and not doc["healthy"]
    assert any(f"rc {rc}" in p and word in p for p in r["problems"])


def test_attach_rc_zero_and_absent_state_are_tolerated() -> None:
    w = healthy_world()
    w.attach_state[A] = '{"last_rc": 0, "input_ready": true}'
    del w.attach_state[B]
    ctx, _, repo = make(w)
    doc = status.collect(ctx, repo=repo)
    assert doc["healthy"] and rows(doc)[B]["last_attach_rc"] is None and rows(doc)[B]["input_ready"] is None


def test_malformed_attach_state_fails_closed() -> None:
    w = healthy_world()
    w.attach_state[A] = '{"last_rc": "13"}'
    ctx, _, repo = make(w)
    assert not rows(status.collect(ctx, repo=repo))[A]["healthy"]


def test_input_not_ready() -> None:
    w = healthy_world()
    w.attach_state[A] = '{"last_rc": null, "input_ready": false}'
    ctx, _, repo = make(w)
    assert not rows(status.collect(ctx, repo=repo))[A]["healthy"]


def test_phase_not_ready_and_no_probe_exec_on_unready_sandbox() -> None:
    w = healthy_world()
    w.sandboxes[A]["phase"] = "Error"
    ctx, _, repo = make(w)
    r = rows(status.collect(ctx, repo=repo))[A]
    assert not r["healthy"] and r["dirty"] is None and r["unpushed"] is None


def test_get_returning_another_sandbox_is_rejected() -> None:
    w = healthy_world()
    w.sandboxes[B]["name"] = A
    ctx, _, repo = make(w)
    assert any("sandbox state unknown" in p for p in rows(status.collect(ctx, repo=repo))[B]["problems"])


def test_dirty_and_unpushed_summary_is_reported_but_not_unhealthy() -> None:
    ctx, _, repo = make(healthy_world(), probes={
        A: ProbeResult.ok(recorded_repos=("/r",), repos=(RepoState.pristine("/r", dirty=True, unpushed=3),)), B: clean_probe()})
    doc = status.collect(ctx, repo=repo)
    assert (rows(doc)[A]["dirty"], rows(doc)[A]["unpushed"]) == (True, 3) and doc["healthy"]


def test_never_pushed_repo_counts_as_unpushed() -> None:
    ctx, _, repo = make(healthy_world(), probes={
        A: ProbeResult.ok(recorded_repos=("/r",), repos=(RepoState.pristine("/r", has_remote=False),)), B: clean_probe()})
    assert rows(status.collect(ctx, repo=repo))[A]["unpushed"] == 1


def test_probe_failure_and_incomplete_probe_fail_closed() -> None:
    ctx, _, repo = make(healthy_world(), probes={A: replace(ProbeResult.ok(), complete=False)})  # B has no entry -> KeyError
    doc = status.collect(ctx, repo=repo)
    for n in (A, B):
        assert rows(doc)[n]["dirty"] is None and not rows(doc)[n]["healthy"]
        assert any("work state unknown" in p for p in rows(doc)[n]["problems"])


def test_default_repo_module_is_not_implemented_yet_so_unknown() -> None:
    ctx, _, _ = make(healthy_world())
    assert not status.collect(ctx)["healthy"]  # real hn.repo.probe raises NotImplementedError until workstream G


# ---- Herdr pod/StatefulSet readiness and restore state (#16)


def test_pod_not_ready_marks_every_row() -> None:
    w = healthy_world()
    w.pod_json = pod(ready=False)
    ctx, _, repo = make(w)
    doc = status.collect(ctx, repo=repo)
    assert not doc["healthy"] and all(any(p.startswith("herdr: herdr pod not ready") for p in r["problems"]) for r in doc["sandboxes"])


def test_rollout_in_progress_and_statefulset_not_ready() -> None:
    w = healthy_world()
    w.sts_json = sts(ready=0, rolling=True)
    ctx, _, repo = make(w)
    hs = status.herdr_state(ctx)[0]
    assert hs.statefulset_ready is False and hs.rollout_in_progress is True and len(hs.problems) == 2


def test_pod_ready_but_restore_outcome_bad_is_reported_outside_readiness() -> None:
    """FIND-021/#16: readiness is true, yet the session was not restored."""
    w = healthy_world()
    w.server_log = 'event="persist.restore" outcome="ok"\nevent="persist.restore" outcome="unsupported_version"\n'
    ctx, _, repo = make(w)
    hs = status.herdr_state(ctx)[0]
    assert hs.pod_ready is True and hs.restore_outcome == "unsupported_version"
    assert not status.collect(ctx, repo=repo)["healthy"]


def test_unreadable_server_log_is_informational_only() -> None:
    w = healthy_world()
    w.server_log = None
    ctx, _, repo = make(w)
    assert status.collect(ctx, repo=repo)["healthy"]


def test_session_unreadable_and_unparseable() -> None:
    for kw in ({"session_rc": 1}, {"session_json": "not json"}):
        w = healthy_world()
        for k, v in kw.items():
            setattr(w, k, v)
        ctx, _, repo = make(w)
        doc = status.collect(ctx, repo=repo)
        assert not doc["healthy"] and not any(r["registered"] for r in doc["sandboxes"])


def test_unrecognised_agent_resume_fails_closed() -> None:
    w = healthy_world()
    w.session_json = session([(A, MS[A], A)]).replace("herdrnetes-openshell", "other")
    ctx, _, repo = make(w)
    assert not status.collect(ctx, repo=repo)["healthy"]


def test_non_platform_names_are_ignored() -> None:
    w = healthy_world()
    w.sandboxes["scratch-box"] = {"phase": "Ready", "ms": 1}
    ctx, _, repo = make(w)
    assert "scratch-box" not in rows(status.collect(ctx, repo=repo))


def test_remote_access_uses_ssh_and_kubectl_failure_is_informational() -> None:
    from hn import config
    from hn.lifecycle import Context
    from hn.runner import RecordingRunner, Result
    cfg = config.parse({"gateway": {"name": "gw", "workspace": "ws"}, "herdr": {"access": "remote", "target": "herdr-host"}})
    w = healthy_world()

    def h(argv):  # type: ignore[no-untyped-def]
        if argv[0] == "ssh":
            assert argv[1:5] == ["-T", "-o", "BatchMode=yes", "herdr-host"] and argv[5] in ("cat", "herdr")
            return w.handle(["kubectl", "exec", "--", *argv[5:]])
        if argv[0] == "kubectl":
            return Result(1, "", "no kubectl here")
        return w.handle(argv)

    runner = RecordingRunner(handler=h)
    _, _, repo = make(w)
    assert status.collect(Context(cfg, runner), repo=repo)["healthy"]
    assert runner.mutating_count == 0


def test_kubectl_access_execs_in_the_herdr_container() -> None:
    from hn import config
    from hn.lifecycle import Context
    from hn.runner import RecordingRunner
    cfg = config.parse({"gateway": {"name": "gw", "workspace": "ws"}, "herdr": {"access": "kubectl", "pod": "herdr-0"}})
    runner = RecordingRunner()
    status._herdr_exec(Context(cfg, runner), ["cat", "/x"])
    assert runner.calls[0][:6] == ("kubectl", "exec", "herdr-0", "-c", "herdr", "--")


def test_remote_access_refuses_unsafe_token_before_running() -> None:
    from hn import config
    from hn.lifecycle import Context
    from hn.runner import RecordingRunner
    cfg = config.parse({"gateway": {"name": "gw", "workspace": "ws"}, "herdr": {"access": "remote", "target": "herdr-host"}})
    runner = RecordingRunner()
    res = status._herdr_exec(Context(cfg, runner), ["cat", "/x; id"])
    assert res.rc != 0 and "refused unsafe herdr argument" in res.stderr
    assert runner.calls == []


def test_gateway_failure_raises_and_exit_6() -> None:
    w = healthy_world()
    w.gateway_rc = 1
    ctx, _, repo = make(w)
    with pytest.raises(status.GatewayError):
        status.collect(ctx, repo=repo)
    out, err = io.StringIO(), io.StringIO()
    assert status.run_status(ctx, False, repo=repo, out=out, err=err) == 6 and "gateway" in err.getvalue()


# ---- run_status exit codes and rendering


def run(w: World, as_json: bool) -> tuple[int, str]:
    ctx, runner, repo = make(w)
    out = io.StringIO()
    rc = status.run_status(ctx, as_json, repo=repo, out=out, err=io.StringIO())
    assert runner.mutating_count == 0
    return rc, out.getvalue()


def test_exit_zero_only_when_healthy_json_validates() -> None:
    rc, out = run(healthy_world(), True)
    assert rc == 0 and validate(json.loads(out), schema()) == []


def test_exit_nonzero_with_named_row_for_missing_registration_and_cross_wire() -> None:
    w = healthy_world()
    w.session_json = session([(A, MS[A], A)])
    rc, out = run(w, False)
    assert rc == 8 and B in out and "missing registration" in out and "UNHEALTHY" in out
    w2 = healthy_world()
    w2.session_json = session([(A, MS[A], A), (A, MS[A], B)])
    rc, out = run(w2, True)
    assert rc == 8 and validate(json.loads(out), schema()) == []
    assert [r["name"] for r in json.loads(out)["sandboxes"] if r["cross_wired"]] == sorted([A, B])


def test_exit_5_when_herdr_state_unknown_and_13_named_in_table() -> None:
    w = healthy_world()
    w.session_rc = 1
    assert run(w, False)[0] == 5
    w2 = healthy_world()
    w2.attach_state[A] = '{"last_rc": 13}'
    rc, out = run(w2, False)
    assert rc == 8 and "auth_failed" in out and "rc 13" in out


def test_schema_contract_keys_match_output() -> None:
    sch = schema()
    ctx, _, repo = make(healthy_world())
    row = status.collect(ctx, repo=repo)["sandboxes"][0]
    assert set(row) == set(sch["properties"]["sandboxes"]["items"]["properties"])  # drift guard


def test_exit_codes_do_not_reuse_partial_failure_7() -> None:
    assert status.EXIT_UNHEALTHY == 8 and status.EXIT_UNHEALTHY != 7
    assert {status.EXIT_OK, status.EXIT_UNKNOWN, status.EXIT_GATEWAY, status.EXIT_UNHEALTHY} == {0, 5, 6, 8}


def test_unknown_class_problem_returns_5_even_with_a_determined_bad_row() -> None:
    w = healthy_world()
    w.session_json = session([(A, MS[A], A)])  # B: missing registration (determined, bad)
    ctx, _, repo = make(w, probes={A: replace(ProbeResult.ok(), complete=False)})  # A: work state unknown
    out = io.StringIO()
    assert status.run_status(ctx, True, repo=repo, out=out, err=io.StringIO()) == 5


def test_herdr_problem_with_zero_sandboxes_emits_named_row() -> None:
    w = World(sandboxes={})
    w.session_json = session([])
    w.pod_json = pod(ready=False)
    ctx, _, repo = make(w, probes={})
    doc = status.collect(ctx, repo=repo)
    assert [r["name"] for r in doc["sandboxes"]] == ["herdr"] and not doc["healthy"]
    assert validate(doc, schema()) == []


def test_server_log_read_is_bounded_to_recent_lines() -> None:
    w = healthy_world()
    w.server_log = 'event="persist.restore" outcome="parse_error"\n' + "x\n" * 5000
    ctx, _, repo = make(w)
    assert status.herdr_state(ctx)[0].restore_outcome is None  # old outcome fell outside the bound


def test_table_output_is_sanitized_and_json_is_escaped(monkeypatch: pytest.MonkeyPatch) -> None:
    ctx, _, repo = make(healthy_world())
    doc, hs = status._collect(ctx, repo, status.StatusPaths())
    evil = "x\x1b[2Jy\x9b"
    doc["sandboxes"][0]["name"] = f"hn-{evil}"
    doc["sandboxes"][0]["problems"] = [f"bad {evil}"]
    doc["sandboxes"][0]["healthy"] = False
    doc["healthy"] = False
    monkeypatch.setattr(status, "_collect", lambda c, r, p: (doc, hs))
    table, js = io.StringIO(), io.StringIO()
    assert status.run_status(ctx, json=False, out=table) == 8
    assert "\x1b" not in table.getvalue() and "\x9b" not in table.getvalue() and "\n" in table.getvalue()
    assert "bad x?[2Jy?" in table.getvalue()
    status.run_status(ctx, json=True, out=js)  # JSON escapes control characters itself (control)
    assert "\x1b" not in js.getvalue() and json.loads(js.getvalue())["sandboxes"][0]["problems"] == [f"bad {evil}"]


# ---- #16: restore_error and missing agents, outside the readiness probe (API pane list, not session.json)


def pane_list(*panes: dict) -> str:  # type: ignore[type-arg]
    return json.dumps({"id": "x", "result": {"type": "pane_list", "panes": list(panes)}})


def test_restore_error_on_a_sandbox_pane_is_a_named_row_problem() -> None:
    w = healthy_world()
    w.pane_list_json = pane_list({"pane_id": "w_1-1", "label": A, "restore_error": "Saved directory is unavailable."},
                                 {"pane_id": "w_1-2", "label": B})
    ctx, runner, repo = make(w)
    doc = status.collect(ctx, repo=repo)
    assert validate(doc, schema()) == [] and not doc["healthy"]
    assert any("restore_error" in p for p in rows(doc)[A]["problems"]) and rows(doc)[B]["healthy"]
    assert runner.mutating_count == 0


def test_unlabelled_restore_error_is_a_herdr_level_problem() -> None:
    w = healthy_world()
    w.pane_list_json = pane_list({"pane_id": "w_1-1", "label": A}, {"pane_id": "w_1-2", "label": B},
                                 {"pane_id": "w_1-3", "restore_error": "Could not start the saved shell"})
    ctx, _, repo = make(w)
    doc = status.collect(ctx, repo=repo)
    assert not doc["healthy"] and all("herdr: pane (unlabelled) restore_error" in r["problems"][0] for r in doc["sandboxes"])


def test_registered_agent_pane_missing_from_live_herdr() -> None:
    w = healthy_world()
    w.pane_list_json = pane_list({"pane_id": "w_1-2", "label": B})
    ctx, _, repo = make(w)
    doc = status.collect(ctx, repo=repo)
    assert any("missing from the live Herdr" in p for p in rows(doc)[A]["problems"]) and rows(doc)[B]["healthy"]


def test_negative_control_clean_pane_list_is_healthy() -> None:
    ctx, _, repo = make(healthy_world())
    assert status.collect(ctx, repo=repo)["healthy"]


@pytest.mark.parametrize("kw", [{"pane_list_rc": 1}, {"pane_list_json": "not json"},
                                {"pane_list_json": '{"result": {"panes": 3}}'}])
def test_refused_or_malformed_pane_list_is_unknown_not_healthy(kw: dict) -> None:  # type: ignore[type-arg]
    w = healthy_world()
    for k, v in kw.items():
        setattr(w, k, v)
    rc, out = run(w, False)
    assert rc == 5 and ("restore state unknown" in out or "pane list unparseable" in out)


def test_herdr_supplied_restore_error_text_cannot_change_the_exit_code() -> None:
    w = healthy_world()
    w.pane_list_json = pane_list({"pane_id": "w_1-1", "label": A, "restore_error": "unknown unreadable malformed unparseable"},
                                 {"pane_id": "w_1-2", "label": B})
    rc, out = run(w, False)
    assert rc == 8 and "restore_error" in out
    assert not status.is_unknown(status.Problem("pane restore_error: unknown", unknown=False)) and status.is_unknown("herdr pane list unreadable (rc 1)")


@pytest.mark.parametrize("word", ["unknown", "unreadable", "unparseable", "malformed"])
def test_herdr_supplied_pane_label_cannot_change_the_exit_code(word: str) -> None:
    w = healthy_world()
    w.pane_list_json = pane_list({"pane_id": "w_1-1", "label": A}, {"pane_id": "w_1-2", "label": B},
                                 {"pane_id": "w_1-3", "label": word, "restore_error": "gone"})
    rc, out = run(w, False)
    assert rc == 8 and f"pane {word} restore_error" in out
    w.pane_list_json = pane_list({"pane_id": "w_1-1", "label": A}, {"pane_id": "w_1-2", "label": B}, {"pane_id": "x", "label": word + "x" * 80, "restore_error": "unknown"})
    assert run(w, True)[0] == 8
