"""hn list and hn sweep --dry-run (#121, #118). Sweep must make zero mutating calls."""

from __future__ import annotations

import json
import shutil
from pathlib import Path

import pytest
from cli_world import Box, World, make_ctx
from helpers import FIXTURES, ROOT, STUBS, make_cfg_for_stub
from hn.exitcodes import GATEWAY, UNKNOWN, USAGE, HnError
from hn.lifecycle import Context, list_sandboxes
from hn.runner import FixtureRunner, RecordingRunner
from hn.sweep import find_orphans, sweep

LOCAL = ROOT / "platform" / "cli" / "tests" / "fixtures"


def world_two() -> World:
    w = World()
    w.boxes["hn-repo-ab12c"] = Box()
    w.boxes["hn-docs-q7r8s"] = Box()
    w.register("repo", "hn-repo-ab12c", 1000)
    w.register("repo", "hn-docs-q7r8s", 1000)
    return w


def test_list_joins_sandboxes_and_registrations(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr = make_ctx(world_two())
    assert list_sandboxes(ctx, as_json=True) == 0
    d = json.loads(capsys.readouterr().out)
    assert isinstance(d, list)
    by = {e["name"]: e for e in d}
    assert all({"name", "phase", "registered", "pane"} <= set(e) for e in d)
    assert by["hn-repo-ab12c"]["pane"] == "w2:p1" and by["hn-docs-q7r8s"]["pane"] == "w2:p2"
    assert by["hn-repo-ab12c"]["workspace"] == "repo" and rr.mutating_count == 0


def test_list_shows_registration_without_sandbox_and_ignores_foreign_sandboxes(capsys: pytest.CaptureFixture[str]) -> None:
    w = world_two()
    w.boxes.pop("hn-docs-q7r8s")
    w.boxes["other-thing"] = Box()  # not ours: not listed
    ctx, _, _ = make_ctx(w)
    assert list_sandboxes(ctx) == 0
    out = capsys.readouterr().out
    assert "registration without sandbox" in out and "other-thing" not in out


def test_list_failures_are_classified() -> None:
    ctx, _, _ = make_ctx(World(list_rc=1))
    with pytest.raises(HnError) as e:
        list_sandboxes(ctx)
    assert e.value.rc == GATEWAY
    ctx, _, _ = make_ctx(World(session_rc=1))
    with pytest.raises(HnError) as e:
        list_sandboxes(ctx)
    assert e.value.rc == UNKNOWN
    ctx, _, _ = make_ctx(World(list_text="Error: nope\n"))
    with pytest.raises(HnError) as e:
        list_sandboxes(ctx)
    assert e.value.rc == UNKNOWN


# ---------------------------------------------------------------- sweep

READ_ONLY = {("openshell", "sandbox", "list"), ("kubectl", "exec")}


def test_sweep_dry_run_makes_zero_mutating_calls_and_only_read_calls(capsys: pytest.CaptureFixture[str]) -> None:
    w = world_two()
    w.boxes["hn-lost-aaaaa"] = Box()  # sandbox with no registration
    w.register("repo", "hn-gone-bbbbb", 5)  # registration with no sandbox
    ctx, _, rr = make_ctx(w)
    assert sweep(ctx, dry_run=True) == 0
    assert rr.mutating_count == 0
    assert rr.calls and all(c[:3] == ("openshell", "sandbox", "list") or (c[0] == "kubectl" and c[-2] == "cat") for c in rr.calls)
    out = capsys.readouterr().out
    assert "ORPHAN sandbox-without-registration hn-lost-aaaaa" in out
    assert "ORPHAN registration-without-sandbox hn-gone-bbbbb" in out
    assert "hn-repo-ab12c" not in out.replace("not checked", "")


def test_sweep_flags_error_phase_and_json(capsys: pytest.CaptureFixture[str]) -> None:
    w = world_two()
    w.boxes["hn-repo-ab12c"].phase = "Error"
    ctx, _, rr = make_ctx(w)
    assert sweep(ctx, dry_run=True, as_json=True) == 0
    d = json.loads(capsys.readouterr().out)
    assert [o["kind"] for o in d["orphans"]] == ["sandbox-error-phase"] and d["not_checked"] == ["providers", "pvcs"]


def test_sweep_without_dry_run_is_refused_before_any_call() -> None:
    ctx, _, rr = make_ctx(world_two())
    with pytest.raises(HnError) as e:
        sweep(ctx, dry_run=False)
    assert e.value.rc == USAGE and rr.calls == []


def test_sweep_fails_closed_on_unreadable_state() -> None:
    for kw in ({"session_rc": 1}, {"list_text": "Error: x\n"}, {"session_text": "{not json"}):
        ctx, _, rr = make_ctx(World(**kw))  # type: ignore[arg-type]
        with pytest.raises(HnError) as e:
            find_orphans(ctx)
        assert e.value.rc == UNKNOWN and rr.mutating_count == 0


def test_negative_control_the_mutation_counter_would_catch_a_delete() -> None:
    rr = RecordingRunner()
    rr.run(["openshell", "sandbox", "delete", "hn-repo-ab12c"])
    rr.run(["ssh", "-T", "host", "herdr", "pane", "close", "w2:p1"])
    rr.run(["kubectl", "exec", "herdr-0", "--", "herdr", "pane", "send-text", "w2:p1", "x"])
    assert rr.mutating_count == 3


def _fixture_dir(tmp: Path) -> Path:
    d = tmp / "fx"
    shutil.copytree(FIXTURES, d)
    shutil.copytree(LOCAL, d, dirs_exist_ok=True)
    return d


def test_sweep_against_the_replay_stubs_logs_only_non_mutating_calls(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    log = tmp_path / "stub.log"
    runner = FixtureRunner(str(STUBS), str(_fixture_dir(tmp_path)), scenarios="sandbox-list=two,exec-herdr-0=sessionids",
                           log=str(log))
    ctx = Context(make_cfg_for_stub(), runner)
    assert sweep(ctx, dry_run=True) == 0
    lines = log.read_text().splitlines()
    assert lines and all(" MUTATING=0 verdict=replay " in ln for ln in lines)
    assert runner.mutating_count == 0
    assert "0 orphan(s)" in capsys.readouterr().out  # both registered sandboxes exist in the listing


def test_sweep_against_stubs_flags_a_registration_whose_sandbox_is_gone(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    runner = FixtureRunner(str(STUBS), str(_fixture_dir(tmp_path)), scenarios="sandbox-list=empty,exec-herdr-0=sessionids")
    assert sweep(Context(make_cfg_for_stub(), runner), dry_run=True) == 0
    out = capsys.readouterr().out
    assert out.count("ORPHAN registration-without-sandbox") == 2 and runner.mutating_count == 0


def test_stub_negative_controls_fail_closed(tmp_path: Path) -> None:
    fx = _fixture_dir(tmp_path)
    for scen in ("sandbox-list=garbage,exec-herdr-0=sessionids", "sandbox-list=two,exec-herdr-0=nosession"):
        runner = FixtureRunner(str(STUBS), str(fx), scenarios=scen)
        with pytest.raises(HnError) as e:
            find_orphans(Context(make_cfg_for_stub(), runner))
        assert e.value.rc == UNKNOWN
