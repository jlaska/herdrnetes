"""hn delete: identity guard, deletion protection (REQ-015), override semantics, partial failure (#121)."""

from __future__ import annotations

from dataclasses import replace
from pathlib import Path

import pytest
from cli_world import PRINCIPAL_ARGV, Box, World, make_ctx
from hn.exitcodes import AT_RISK, GATEWAY, GUARD, PARTIAL, UNKNOWN, USAGE, HnError
from hn.lifecycle import Context, delete
from hn.repo import FakeRepo, ProbeResult, RepoState

NAME = "hn-repo-ab12c"
CLEAN = ProbeResult.ok(recorded_repos=("/sandbox/work/repo",), repos=(RepoState.pristine("/sandbox/work/repo", remote_verified=True),))


def setup(probe: object = CLEAN, ms: int | None = 1000, tmp: Path | None = None, **world_kw: object):  # type: ignore[no-untyped-def]
    w = World(**world_kw)  # type: ignore[arg-type]
    w.boxes[NAME] = Box()
    if ms is not None:
        w.register("repo", NAME, ms)
    ctx, _, rr = make_ctx(w)
    if tmp is not None:
        ctx = Context(ctx.cfg, ctx.runner, ctx.sleep, ctx.monotonic, ctx.now, audit_path=str(tmp / "audit.log"))
    repo = FakeRepo(results={NAME: probe})  # type: ignore[dict-item]
    return ctx, w, rr, repo


def deletes(rr) -> list[tuple[str, ...]]:  # type: ignore[no-untyped-def]
    return [c for c in rr.calls if "delete" in c or "close" in c]


def test_clean_pushed_workspace_deletes_without_override(tmp_path: Path) -> None:
    ctx, w, rr, repo = setup(tmp=tmp_path)
    assert delete(ctx, repo, NAME) == 0
    assert NAME not in w.boxes and not w.workspaces["repo"]  # sandbox gone, pane closed
    seq = [c[1:3] for c in rr.calls if c[0] == "openshell"]
    assert seq.index(("sandbox", "get")) < seq.index(("sandbox", "delete")) < seq.index(("provider", "delete"))
    assert ("openshell", "provider", "delete", "--workspace", "herdrnetes", f"{NAME}-g") in rr.calls
    assert ("openshell", "sandbox", "delete", "--workspace", "herdrnetes", NAME) in rr.calls
    assert not (tmp_path / "audit.log").exists()


def test_identity_guard_is_first_and_blocks_everything() -> None:
    ctx, w, rr, repo = setup(principal="herdr-svc")
    with pytest.raises(HnError) as e:
        delete(ctx, repo, NAME)
    assert e.value.rc == GUARD and rr.calls == [PRINCIPAL_ARGV]
    ctx, w, rr, repo = setup(principal="", principal_rc=1)
    with pytest.raises(HnError) as e:
        delete(ctx, repo, NAME)
    assert e.value.rc == GUARD and rr.mutating_count == 0 and NAME in w.boxes


@pytest.mark.parametrize(("state", "cause"), [
    (RepoState.pristine("/sandbox/work/repo", dirty=True), "uncommitted or untracked"),
    (RepoState.pristine("/sandbox/work/repo", unpushed=2), "2 unpushed commit"),
    (RepoState.pristine("/sandbox/work/repo", stash=1), "1 stash entry"),
    (RepoState.pristine("/sandbox/work/repo", in_progress=True), "merge/rebase/cherry-pick in progress"),
    (RepoState.pristine("/sandbox/work/repo", has_remote=False), "no remote configured"),
])
def test_at_risk_cases_refuse_rc4_and_name_the_cause(state: RepoState, cause: str, capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr, repo = setup(ProbeResult.ok(recorded_repos=(state.path,), repos=(state,)))
    assert delete(ctx, repo, NAME) == AT_RISK
    err = capsys.readouterr().err
    assert cause in err and "--discard-unpushed-work --confirm " + NAME in err
    assert rr.mutating_count == 0 and NAME in w.boxes


@pytest.mark.parametrize("probe", [
    replace(ProbeResult.ok(), complete=False),
    replace(ProbeResult.ok(), git_available=False),
    replace(ProbeResult.ok(), schema_version=2),
    ProbeResult.ok(recorded_repos=("/sandbox/work/repo",), repos=()),
    ProbeResult.ok(recorded_repos=("/sandbox/work/repo",), repos=(RepoState.pristine("/sandbox/work/repo", error="git failed"),)),
])
def test_unknown_probe_results_refuse_rc5(probe: ProbeResult, capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr, repo = setup(probe)
    assert delete(ctx, repo, NAME) == UNKNOWN
    assert "state is unknown" in capsys.readouterr().err and rr.mutating_count == 0


def test_probe_failure_and_wrong_shape_fail_closed(capsys: pytest.CaptureFixture[str]) -> None:
    class Boom(FakeRepo):
        def probe(self, ctx: Context, name: str):  # type: ignore[no-untyped-def]
            raise TimeoutError("probe timed out")

    ctx, w, rr, _ = setup()
    assert delete(ctx, Boom(), NAME) == UNKNOWN and "timed out" in capsys.readouterr().err
    # negative control: a wrong-shape result (not a ProbeResult) is never treated as clean
    ctx, w, rr, repo = setup(probe={"clean": True})
    assert delete(ctx, repo, NAME) == UNKNOWN and rr.mutating_count == 0
    # the unimplemented G interface fails closed too
    from hn import repo as real
    ctx, w, rr, _ = setup()
    assert delete(ctx, real, NAME) == UNKNOWN  # type: ignore[arg-type]
    assert rr.mutating_count == 0 and NAME in w.boxes


def test_sandbox_not_ready_or_unreadable_is_unknown_without_probing(capsys: pytest.CaptureFixture[str]) -> None:
    for phase, hint in (("Provisioning", "not Ready"), ("Error", "workload was lost")):
        ctx, w, rr, repo = setup()
        w.boxes[NAME].phase = phase
        assert delete(ctx, repo, NAME) == UNKNOWN
        assert hint in capsys.readouterr().err and rr.mutating_count == 0
    ctx, w, rr, repo = setup()
    w.boxes[NAME].get_fails = True
    assert delete(ctx, repo, NAME) == UNKNOWN and rr.mutating_count == 0


# ---- override semantics

def test_discard_requires_confirm_and_exact_name(tmp_path: Path) -> None:
    risky = ProbeResult.ok(recorded_repos=("/r",), repos=(RepoState.pristine("/r", unpushed=3),))
    ctx, w, rr, repo = setup(risky, tmp=tmp_path)
    with pytest.raises(HnError) as e:
        delete(ctx, repo, NAME, discard=True)
    assert e.value.rc == USAGE
    with pytest.raises(HnError) as e:
        delete(ctx, repo, NAME, discard=True, confirm="hn-repo-zzzzz")
    assert e.value.rc == GUARD
    with pytest.raises(HnError) as e:
        delete(ctx, repo, NAME, confirm=NAME)  # --confirm alone is not an override
    assert e.value.rc == USAGE
    assert rr.calls == [] and NAME in w.boxes and not (tmp_path / "audit.log").exists()


def test_override_deletes_prints_loss_and_appends_audit_line(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    risky = ProbeResult.ok(recorded_repos=("/sandbox/work/repo",),
                        repos=(RepoState.pristine("/sandbox/work/repo", unpushed=3, dirty=True),))
    ctx, w, rr, repo = setup(risky, tmp=tmp_path)
    assert delete(ctx, repo, NAME, discard=True, confirm=NAME) == 0
    out = capsys.readouterr().out
    assert "3 unpushed commit" in out and "uncommitted or untracked" in out
    assert NAME not in w.boxes
    (line,) = (tmp_path / "audit.log").read_text().splitlines()
    assert line.startswith("2026-12-12T00:00:00Z delete-override name=hn-repo-ab12c verdict=at-risk evidence_sha256=")
    assert len(line.split("evidence_sha256=")[1]) == 64 and "/sandbox" not in line  # a hash, never repo contents


def test_override_still_runs_the_identity_guard(tmp_path: Path) -> None:
    risky = ProbeResult.ok(recorded_repos=("/r",), repos=(RepoState.pristine("/r", unpushed=3),))
    ctx, w, rr, repo = setup(risky, tmp=tmp_path, principal="herdr-svc")
    with pytest.raises(HnError) as e:
        delete(ctx, repo, NAME, discard=True, confirm=NAME)
    assert e.value.rc == GUARD and NAME in w.boxes and not (tmp_path / "audit.log").exists()


def test_override_on_error_phase_and_unknown_state(tmp_path: Path) -> None:
    ctx, w, rr, repo = setup(tmp=tmp_path)
    w.boxes[NAME].phase = "Error"
    assert delete(ctx, repo, NAME, discard=True, confirm=NAME) == 0
    assert "verdict=unknown" in (tmp_path / "audit.log").read_text() and NAME not in w.boxes


def test_override_refused_if_the_audit_line_cannot_be_written(tmp_path: Path) -> None:
    risky = ProbeResult.ok(recorded_repos=("/r",), repos=(RepoState.pristine("/r", unpushed=3),))
    ctx, w, rr, repo = setup(risky, tmp=tmp_path)
    blocker = tmp_path / "file"
    blocker.write_text("x")
    ctx = Context(ctx.cfg, ctx.runner, ctx.sleep, ctx.monotonic, ctx.now, audit_path=str(blocker / "sub" / "audit.log"))
    with pytest.raises(HnError) as e:
        delete(ctx, repo, NAME, discard=True, confirm=NAME)
    assert e.value.rc == GUARD and NAME in w.boxes and not deletes(rr)


@pytest.mark.parametrize("name", ["", "foo", "hn-", "hn-a;rm", "hn-12345678901234567"])
def test_delete_invalid_names_make_no_calls(name: str) -> None:
    ctx, w, rr, repo = setup()
    with pytest.raises(HnError) as e:
        delete(ctx, repo, name)
    assert e.value.rc == GUARD and rr.calls == []


# ---- partial failure

def test_sandbox_delete_failure_changes_nothing_else(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr, repo = setup(delete_rc=1)
    assert delete(ctx, repo, NAME) == GATEWAY
    assert not any(c[1:3] == ("provider", "delete") or "close" in c for c in rr.calls)
    assert w.workspaces["repo"]  # pane untouched


def test_provider_delete_failure_is_partial_with_cleanup_list(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr, repo = setup(provider_delete=(1, "Error: boom"))
    assert delete(ctx, repo, NAME) == PARTIAL
    err = capsys.readouterr().err
    assert f"openshell provider delete {NAME}-g" in err and NAME not in w.boxes and not w.workspaces["repo"]


def test_provider_already_absent_is_not_a_failure() -> None:
    ctx, w, rr, repo = setup(provider_delete=(1, "Error: provider not found"))
    assert delete(ctx, repo, NAME) == 0


def test_pane_close_failure_and_unreadable_registrations_are_partial(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr, repo = setup(herdr_fail={"pane close"})
    assert delete(ctx, repo, NAME) == PARTIAL and "herdr pane close w2:p1" in capsys.readouterr().err
    ctx, w, rr, repo = setup(session_rc=1)
    assert delete(ctx, repo, NAME) == PARTIAL and "close any pane" in capsys.readouterr().err
    assert NAME not in w.boxes


def test_no_registration_means_no_pane_call() -> None:
    ctx, w, rr, repo = setup(ms=None)
    assert delete(ctx, repo, NAME) == 0 and not any("close" in c for c in rr.calls)


def test_delete_warns_about_unmanaged_files_without_changing_refusal(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    probe = replace(CLEAN, unmanaged_files=7)
    ctx, w, rr, repo = setup(probe, tmp=tmp_path)
    assert delete(ctx, repo, NAME) == 0
    assert "7 file(s) under /sandbox outside any repository will be destroyed" in capsys.readouterr().err
    ctx, w, rr, repo = setup(CLEAN, tmp=tmp_path)
    assert delete(ctx, repo, NAME) == 0
    assert "warning" not in capsys.readouterr().err
    ctx, w, rr, repo = setup(ProbeResult.ok(repos=(RepoState.pristine("/sandbox/work/repo", dirty=True),)), tmp=tmp_path)
    assert delete(ctx, repo, NAME) == AT_RISK
