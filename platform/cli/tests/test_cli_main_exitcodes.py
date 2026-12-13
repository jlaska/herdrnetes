"""Command dispatch and exit-code mapping through hn.main.main (contract: platform/contract/exit-codes.md)."""

from __future__ import annotations

from pathlib import Path

import pytest
from cli_world import Box, World, make_ctx
from cli_world import BranchFakeRepo as FakeRepo
from hn.lifecycle import Context
from hn.main import main
from hn.repo import FakeRepo as PlainRepo
from hn.repo import ProbeResult, RepoState
from hn.runner import RecordingRunner, Result

NAME = "hn-repo-ab12c"


def test_missing_config_is_usage(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert main(["--config", str(tmp_path / "nope.toml"), "list"]) == 2
    assert "configuration error" in capsys.readouterr().err


def test_bad_config_is_usage(tmp_path: Path) -> None:
    cfg = tmp_path / "c.toml"
    cfg.write_text('[gateway]\nname = "g"\nworkspace = "default"\n')
    assert main(["--config", str(cfg), "list"]) == 2


@pytest.mark.parametrize("argv", [["create"], ["delete"], ["attach"], ["delete", NAME, "--bogus"], ["sweep", "--nope"]])
def test_usage_errors_exit_2(argv: list[str]) -> None:
    w = World()
    ctx, _, rr = make_ctx(w)
    try:
        code = main(argv, ctx=ctx, repo=FakeRepo())
    except SystemExit as e:  # argparse's own usage exit
        code = e.code
    assert code == 2 and rr.calls == []


def test_create_end_to_end_through_main(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr = make_ctx()
    assert main(["create", "repo", "--name-hint", "docs"], ctx=ctx, repo=FakeRepo()) == 0
    assert "created hn-docs-" in capsys.readouterr().out


def test_guard_refusal_maps_to_3_and_prints_message(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr = make_ctx(World(principal="herdr-svc"))
    assert main(["create", "repo"], ctx=ctx, repo=FakeRepo()) == 3
    assert "Herdr principal" in capsys.readouterr().err and rr.mutating_count == 0


def test_delete_exit_codes_through_main() -> None:
    risky = ProbeResult.ok(recorded_repos=("/r",), repos=(RepoState.pristine("/r", unpushed=1),))
    w = World()
    w.boxes[NAME] = Box()
    ctx, _, rr = make_ctx(w)
    repo = PlainRepo(results={NAME: risky})
    assert main(["delete", NAME], ctx=ctx, repo=repo) == 4
    assert main(["delete", NAME, "--discard-unpushed-work"], ctx=ctx, repo=repo) == 2
    assert main(["delete", NAME, "--discard-unpushed-work", "--confirm", "hn-x"], ctx=ctx, repo=repo) == 3
    assert rr.mutating_count == 0 and NAME in w.boxes


def test_gateway_failure_maps_to_6() -> None:
    ctx, w, rr = make_ctx(World(list_rc=1))
    assert main(["list"], ctx=ctx, repo=FakeRepo()) == 6


def test_sweep_via_main(capsys: pytest.CaptureFixture[str]) -> None:
    w = World()
    ctx0, _, _ = make_ctx(w)
    rr = RecordingRunner(handler=lambda a: Result(0, "No providers found.\n", "") if list(a[:3]) == ["openshell", "provider", "list"] else w(a))
    ctx = Context(ctx0.cfg, rr)
    assert main(["sweep", "--dry-run"], ctx=ctx, repo=FakeRepo()) == 0
    unk, _, _ = make_ctx()  # World serves no `provider list`: unreadable provider state is exit 5, never a clean pass
    assert main(["sweep", "--dry-run"], ctx=unk, repo=FakeRepo()) == 5
    assert main(["sweep"], ctx=ctx, repo=FakeRepo()) == 2
    assert rr.mutating_count == 0


def test_hn_never_generates_13() -> None:
    from hn import exitcodes
    assert 13 not in {v for k, v in vars(exitcodes).items() if k.isupper() and isinstance(v, int)}
