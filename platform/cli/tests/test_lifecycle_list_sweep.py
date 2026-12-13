"""hn list and hn sweep --dry-run (#121, #118). Sweep must make zero mutating calls."""

from __future__ import annotations

import json
import shutil
from collections.abc import Sequence
from pathlib import Path

import pytest
from cli_world import Box, World, make_ctx
from helpers import FIXTURES, STUBS, make_cfg_for_stub
from hn.exitcodes import GATEWAY, UNKNOWN, USAGE, HnError
from hn.lifecycle import Context, list_sandboxes
from hn.openshell import ParseError, parse_provider_list
from hn.runner import FixtureRunner, RecordingRunner, Result
from hn.sweep import find_orphans, sweep


def with_providers(w: World, text: str | None = "No providers found.\n", rc_: int = 0, err: str = "") -> object:
    """Handler wrapper: serves `openshell provider list` (World does not), delegates everything else."""
    def handler(argv: Sequence[str]) -> Result:
        if list(argv[:3]) == ["openshell", "provider", "list"]:
            return Result(rc_, text or "", err)
        return w(argv)
    return handler


def ctx_with(w: World, text: str | None = "No providers found.\n", rc_: int = 0, err: str = "") -> tuple[Context, RecordingRunner]:
    ctx, _, _ = make_ctx(w)
    rr = RecordingRunner(handler=with_providers(w, text, rc_, err))  # type: ignore[arg-type]
    return Context(ctx.cfg, rr, sleep=ctx.sleep, monotonic=ctx.monotonic, now=ctx.now), rr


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



def test_sweep_dry_run_makes_zero_mutating_calls_and_only_read_calls(capsys: pytest.CaptureFixture[str]) -> None:
    w = world_two()
    w.boxes["hn-lost-aaaaa"] = Box()  # sandbox with no registration
    w.register("repo", "hn-gone-bbbbb", 5)  # registration with no sandbox
    ctx, rr = ctx_with(w)
    assert sweep(ctx, dry_run=True) == 0
    assert rr.mutating_count == 0
    assert rr.calls and all(c[:3] in (("openshell", "sandbox", "list"), ("openshell", "provider", "list"))
                            or (c[0] == "kubectl" and c[-2] == "cat") for c in rr.calls)
    out = capsys.readouterr().out
    assert "ORPHAN sandbox-without-registration hn-lost-aaaaa" in out
    assert "ORPHAN registration-without-sandbox hn-gone-bbbbb" in out
    assert "hn-repo-ab12c" not in out.replace("not checked", "")


def test_sweep_flags_error_phase_and_json(capsys: pytest.CaptureFixture[str]) -> None:
    w = world_two()
    w.boxes["hn-repo-ab12c"].phase = "Error"
    ctx, rr = ctx_with(w)
    assert sweep(ctx, dry_run=True, as_json=True) == 0
    d = json.loads(capsys.readouterr().out)
    assert [o["kind"] for o in d["orphans"]] == ["sandbox-error-phase"] and d["not_checked"] == ["pvcs"]
    assert "get pvc" in d["pvc_break_glass"] and "delete" not in d["pvc_break_glass"]


def test_sweep_without_dry_run_is_refused_before_any_call() -> None:
    ctx, _, rr = make_ctx(world_two())
    with pytest.raises(HnError) as e:
        sweep(ctx, dry_run=False)
    assert e.value.rc == USAGE and rr.calls == []


def test_sweep_fails_closed_on_unreadable_state() -> None:
    for kw in ({"session_rc": 1}, {"list_text": "Error: x\n"}, {"session_text": "{not json"}):
        ctx, rr = ctx_with(World(**kw))  # type: ignore[arg-type]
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


# ---------------------------------------------------------------- sweep: providers (#118, REQ-020)

ORPHAN_TABLE = (FIXTURES / "openshell" / "provider-list.orphan.out").read_text()


def test_provider_fixtures_parse_and_negative_controls_are_rejected() -> None:
    assert [p.name for p in parse_provider_list(ORPHAN_TABLE)] == ["hn-anthropic", "hn-gone-bbbbb-g", "hn-repo-ab12c-g", "team-shared-g"]
    assert parse_provider_list((FIXTURES / "openshell" / "provider-list.empty.out").read_text()) == []
    for bad in ("provider-list.garbage.out", "provider-list.wrong-shape.out"):
        with pytest.raises(ParseError):
            parse_provider_list((FIXTURES / "openshell" / bad).read_text())
    with pytest.raises(ParseError):
        parse_provider_list(ORPHAN_TABLE, "Next page token: abc\n")
    with pytest.raises(ParseError):
        parse_provider_list("NAME TYPE CREDENTIAL_KEYS CONFIG_KEYS\n")
    with pytest.raises(ParseError):
        parse_provider_list("")


def test_sweep_reports_orphan_provider_with_item_and_reason_only(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, rr = ctx_with(world_two(), ORPHAN_TABLE)
    found = find_orphans(ctx)
    assert [(o.kind, o.name) for o in found] == [("provider-without-sandbox", "hn-gone-bbbbb-g")]
    assert "hn-gone-bbbbb" in found[0].detail
    assert sweep(ctx, dry_run=True) == 0
    out = capsys.readouterr().out
    assert "ORPHAN provider-without-sandbox hn-gone-bbbbb-g" in out
    for never in ("team-shared-g", "hn-anthropic", "hn-repo-ab12c-g"):  # unprefixed, shared inference, sandbox exists
        assert never not in out
    assert rr.mutating_count == 0


def test_sweep_provider_check_fails_closed_and_is_never_no_orphans(capsys: pytest.CaptureFixture[str]) -> None:
    for text, r, err in (("Error: x\n", 0, ""), ("NAME TYPE CATEGORY SOURCE SCOPE\nhn-x-aaaaa-g provider A u w\n", 0, ""),
                         ("", 1, "Error: unauthenticated"), (ORPHAN_TABLE, 0, "Next page token: t")):
        ctx, rr = ctx_with(world_two(), text, r, err)
        assert sweep(ctx, dry_run=True) == UNKNOWN
        out = capsys.readouterr().out
        assert "providers: unknown" in out and "not 'no orphans'" in out and rr.mutating_count == 0
    ctx, _ = ctx_with(world_two(), "Error: x\n")
    assert sweep(ctx, dry_run=True, as_json=True) == UNKNOWN
    assert "providers" in json.loads(capsys.readouterr().out)["unknown"]


def test_sweep_never_issues_a_delete_argv() -> None:
    w = world_two()
    w.boxes["hn-lost-aaaaa"] = Box()
    ctx, rr = ctx_with(w, ORPHAN_TABLE)
    assert sweep(ctx, dry_run=True) == 0
    assert rr.calls
    for c in rr.calls:
        assert c[:3] != ("openshell", "sandbox", "delete") and c[:3] != ("openshell", "provider", "delete")
        assert not (c[0] == "kubectl" and "delete" in c[:4])
        assert "delete" not in c and "close" not in c


def test_paged_sandbox_list_is_unknown_never_orphan_for_sweep_list_and_delete_check(capsys: pytest.CaptureFixture[str]) -> None:
    w = world_two()
    base = with_providers(w, ORPHAN_TABLE)

    def handler(argv: Sequence[str]) -> Result:
        r = base(argv)  # type: ignore[operator]
        if list(argv[:3]) == ["openshell", "sandbox", "list"] and r.rc == 0:
            return Result(0, r.stdout, "Next page token: abc\n")
        return r  # type: ignore[no-any-return]
    ctx0, _, _ = make_ctx(w)
    rr = RecordingRunner(handler=handler)
    ctx = Context(ctx0.cfg, rr)
    with pytest.raises(HnError) as e:
        sweep(ctx, dry_run=True)
    assert e.value.rc == UNKNOWN and rr.mutating_count == 0
    assert "ORPHAN" not in capsys.readouterr().out
    with pytest.raises(HnError):
        list_sandboxes(ctx)


def test_empty_gateway_still_reports_orphan_providers(capsys: pytest.CaptureFixture[str]) -> None:
    w = World(list_text="No sandboxes found.\n")
    ctx, _ = ctx_with(w, ORPHAN_TABLE)
    assert sweep(ctx, dry_run=True) == 0
    out = capsys.readouterr().out
    assert "ORPHAN provider-without-sandbox hn-gone-bbbbb-g" in out and "ORPHAN provider-without-sandbox hn-repo-ab12c-g" in out
    assert "providers: unknown" not in out


def test_non_scheme_prefixed_provider_is_not_reported() -> None:
    table = "NAME TYPE CREDENTIAL_KEYS CONFIG_KEYS\nhn-shared-g github 1 0\nhn-gone-bbbbb-g github 1 0\n"
    ctx, _ = ctx_with(world_two(), table)
    assert [o.name for o in find_orphans(ctx)] == ["hn-gone-bbbbb-g"]
