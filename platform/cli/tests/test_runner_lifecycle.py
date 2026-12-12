from __future__ import annotations

import pytest
from helpers import FIXTURES, STUBS
from hn import config, lifecycle, repo, status
from hn.runner import FixtureRunner, RecordingRunner, Result, SubprocessRunner, is_mutating


@pytest.mark.parametrize(("argv", "mut"), [
    (["openshell", "sandbox", "list"], False),
    (["openshell", "-g", "gw", "sandbox", "get", "--workspace", "w", "-o", "json", "n"], False),
    (["openshell", "sandbox", "create", "--name", "n"], True),
    (["openshell", "--workspace", "w", "sandbox", "delete", "n"], True),
    (["openshell", "provider", "create", "x"], True),
    (["openshell", "sandbox", "exec", "n", "--", "git", "status", "--porcelain"], False),
    (["openshell", "sandbox", "exec", "n", "--", "git", "push"], True),
    (["openshell", "sandbox", "exec", "n", "--", "rm", "-rf", "x"], True),
    (["openshell", "sandbox", "exec", "n"], True),
    (["kubectl", "get", "pods"], False),
    (["kubectl", "-n", "ns", "delete", "pod", "x"], True),
    (["herdr", "pane", "close", "1"], True),
    (["herdr", "pane", "list"], False),
])
def test_is_mutating(argv: list[str], mut: bool) -> None:
    assert is_mutating(argv) is mut


def test_recording_runner_counts() -> None:
    r = RecordingRunner()
    r.run(["openshell", "sandbox", "list"])
    r.run(["openshell", "sandbox", "delete", "n"])
    assert r.mutating_count == 1 and len(r.calls) == 2


def test_subprocess_runner_missing_binary_and_stdin() -> None:
    assert SubprocessRunner().run(["/nonexistent/xx"]).rc == 127
    assert SubprocessRunner().run(["cat"], stdin="hi").stdout == "hi"


def test_fixture_runner_replays_and_refuses(tmp_path) -> None:  # type: ignore[no-untyped-def]
    log = tmp_path / "log"
    r = FixtureRunner(str(STUBS), str(FIXTURES), scenario="ready", log=str(log))
    ok = r.run(["openshell", "sandbox", "get", "-o", "json", "hn-repo-ab12c"])
    assert ok.rc == 0 and '"phase": "Ready"' in ok.stdout
    bad = r.run(["openshell", "sandbox", "get", "hn-repo-ab12c"])  # missing `-o json`
    assert bad.rc == 97
    assert r.mutating_count == 0
    assert log.read_text().count("MUTATING=0") == 2


def test_build_create_argv_guarded() -> None:
    cfg = config.parse({"gateway": {"name": "g", "workspace": "herdrnetes"},
                        "images": {"agent": "r.example.invalid/a@sha256:" + "0" * 64}})
    argv = lifecycle.build_create_argv(cfg, "hn-repo-ab12c", ["inf"])
    assert argv[:6] == ["openshell", "sandbox", "create", "--workspace", "herdrnetes", "--name"]
    with pytest.raises(ValueError):
        lifecycle.build_create_argv(cfg, "exp-bad-name", [])
    with pytest.raises(config.ConfigError):
        lifecycle.build_create_argv(config.parse({"gateway": {"name": "g", "workspace": "w"},
                                                  "images": {"agent": "r.example.invalid/a@sha256:" + "0" * 64},
                                                  "create": {"allowed_flags": ["--name"]}}), "hn-repo-ab12c", [])


def ctx() -> lifecycle.Context:
    cfg = config.parse({"gateway": {"name": "g", "workspace": "herdrnetes"}})
    return lifecycle.Context(cfg, RecordingRunner())


def test_interfaces_not_implemented_and_fake() -> None:
    c = ctx()
    with pytest.raises(NotImplementedError):
        repo.hydrate(c, "n", "a")
    with pytest.raises(NotImplementedError):
        repo.probe(c, "n")
    with pytest.raises(NotImplementedError):
        status.collect(c)
    fake = repo.FakeRepo({"n": repo.ProbeResult(repos=(repo.RepoState("/sandbox/work/a"),))})
    assert fake.probe(c, "n").clean
    assert not repo.ProbeResult(complete=False).clean
    assert not repo.ProbeResult(repos=(repo.RepoState("/p", unpushed=1),)).clean
    assert not repo.ProbeResult(recorded_repos=("/p",)).clean  # recorded repo missing: unknown
    fake.hydrate(c, "n", "a")
    assert fake.hydrated == [("n", "a")]


def test_result_is_value() -> None:
    assert Result(0, "a", "") == Result(0, "a", "")
