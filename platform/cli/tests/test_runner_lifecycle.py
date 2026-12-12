from __future__ import annotations

import subprocess
import sys
from pathlib import Path

import pytest
from helpers import FIXTURES, STUBS
from hn import config, lifecycle, repo
from hn.mutation import classify
from hn.runner import DEFAULT_TIMEOUT_S, FixtureRunner, RecordingRunner, Result, SubprocessRunner, is_mutating

READ = [
    ["openshell", "sandbox", "list"],
    ["openshell", "-g", "gw", "sandbox", "get", "--workspace", "w", "-o", "json", "n"],
    ["openshell", "provider", "list"], ["openshell", "profile", "list"], ["openshell", "logs", "--workspace", "w", "n"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "--no-optional-locks", "status", "--porcelain=v2", "--branch", "--untracked-files=all"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "stash", "list"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "branch"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "remote", "-v"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "-C", "/sandbox/w", "--no-optional-locks", "-c", "core.fsmonitor=false", "status", "-s"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--scan-root", "/sandbox", "--scan-root", "/work", "--state-dir", "/sandbox/.hn", "--max-depth", "4", "--verify-remote", "--remote-timeout", "20"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "rev-list", "--count", "--branches", "--not", "--remotes"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "rev-list", "--count", "main", "--not", "--remotes", "--exclude=refs/x"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "for-each-ref", "--format=%(refname)", "refs/heads"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "ls-remote", "--heads", "--refs", "origin"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "branch", "--list"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "rev-parse", "--abbrev-ref", "HEAD"],
    ["openshell", "sandbox", "exec", "n", "--", "find", "/sandbox", "-maxdepth", "4", "-name", ".git"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe"],
    ["openshell", "sandbox", "exec", "n", "--", "tail", "-n", "50", "/sandbox/.hn/log"],
    ["openshell", "sandbox", "exec", "n", "--", "tail", "-20", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "head", "-n", "5", "x"],
    ["kubectl", "get", "pods"], ["kubectl", "--kubeconfig", "f", "-n", "ns", "get", "pods", "-l", "a=b", "-o", "json"],
    ["kubectl", "-l", "a=b", "get", "pods"], ["kubectl", "rollout", "status", "sts/x"],
    ["kubectl", "exec", "herdr-0", "--", "cat", "/x"], ["herdr", "pane", "list"], ["herdr", "--version"],
]
MUTATING = [
    ["openshell", "sandbox", "create", "--name", "n"], ["openshell", "--workspace", "w", "sandbox", "delete", "n"],
    ["openshell", "provider", "create", "x"], ["openshell", "provider", "delete", "x"],
    ["openshell", "profile", "create", "x"], ["openshell", "profile", "delete", "x"],
    ["openshell", "sandbox", "upload", "n", "f"], ["openshell", "sandbox", "connect", "n"],
    ["openshell", "gateway", "login"], ["openshell", "gateway", "add", "x"],
    ["openshell", "sandbox", "exec", "n"], ["openshell", "sandbox", "exec", "n", "--", "git", "push"],
    ["openshell", "sandbox", "exec", "n", "--", "rm", "-rf", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "/tmp/cat", "x"],            # exact string, not basename
    ["openshell", "sandbox", "exec", "n", "--", "./cat", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "find", ".", "-delete"],
    ["openshell", "sandbox", "exec", "n", "--", "find", ".", "-exec", "rm", "{}", ";"],
    ["openshell", "sandbox", "exec", "n", "--", "find", ".", "-ok", "rm", "{}", ";"],
    ["openshell", "sandbox", "exec", "n", "--", "find", ".", "-fprint", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "branch", "-D", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "branch", "newbranch"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "remote", "add", "o", "u"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "diff"], ["openshell", "sandbox", "exec", "n", "--", "git", "log"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "show", "HEAD"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "status", "--porcelain"],   # fsmonitor not disabled
    ["openshell", "sandbox", "exec", "n", "--", "git", "-c", "core.fsmonitor=false", "status", "--porcelain"],  # no --no-optional-locks
    ["openshell", "sandbox", "exec", "n", "--", "git", "--no-optional-locks", "status", "--porcelain"],  # no fsmonitor off
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--bogus"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--scan-root=-x"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--scan-root", "-x"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--scan-root"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--scan-root", "a b"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--max-depth", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--max-depth", "-1"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--remote-timeout", "1000000"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--verify-remote=1"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "extra"],
    ["openshell", "sandbox", "exec", "n", "--", "/tmp/hn-probe"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "ls-remote", "--upload-pack=x", "u"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "ls-remote", "--upload-pa=CMD", "."],
    ["openshell", "sandbox", "exec", "n", "--", "git", "ls-remote", "--up=CMD", "."],
    ["openshell", "sandbox", "exec", "n", "--", "git", "ls-remote", "-u", "CMD", "."],
    ["openshell", "sandbox", "exec", "n", "--", "git", "ls-remote", "--exec=CMD", "."],
    ["openshell", "sandbox", "exec", "n", "--", "git", "ls-remote", "ext::touch"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "ls-remote", "--heads", "--tag"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "rev-list", "--output=x", "HEAD"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "rev-list", "--out=x", "HEAD"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "rev-list", "--exclud=x", "HEAD"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "for-each-ref", "--form=x"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "for-each-ref", "--shell"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "status", "--porcelai", "-c", "x=y"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.pager=x", "status", "-s"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.sshCommand=x", "rev-list", "--count"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "--no-optional-locks", "-c", "core.fsmonitor=true", "status", "-s"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "--exec-path=x", "status"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "branch", "--list", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "branch", "-a"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "stash", "list", "--x"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "status", "-s", "extra"],     # no positionals for status
    # N2: unsafe characters in any remote token
    ["openshell", "sandbox", "exec", "n", "--", "cat", "a b"], ["openshell", "sandbox", "exec", "n", "--", "cat", "a;b"],
    ["openshell", "sandbox", "exec", "n", "--", "cat", "$(x)"], ["openshell", "sandbox", "exec", "n", "--", "cat", ""],
    ["openshell", "sandbox", "exec", "n", "--", "cat", "a\nb"], ["openshell", "sandbox", "exec", "n", "--", "ls", "*"],
    ["openshell", "sandbox", "exec", "n", "--", "ls", "a|b"], ["openshell", "sandbox", "exec", "n", "--", "ls", "`x`"],
    ["openshell", "sandbox", "exec", "n", "--", "ls", "a\\b"], ["openshell", "sandbox", "exec", "n", "--", "ls", "'a'"],
    ["openshell", "sandbox", "exec", "n", "--", "cat", "--format=%(x)"],              # parens only for for-each-ref
    # N3: tail long-option abbreviations
    ["openshell", "sandbox", "exec", "n", "--", "tail", "--fo", "x"], ["openshell", "sandbox", "exec", "n", "--", "tail", "--f", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "tail", "--re", "x"], ["openshell", "sandbox", "exec", "n", "--", "tail", "--lines=5", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "tail", "-nf", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "git", "-c", "core.pager=x", "log"],
    ["openshell", "sandbox", "exec", "n", "--", "hn-probe", "--extra"],
    ["openshell", "sandbox", "exec", "n", "--", "tail", "-f", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "tail", "-F", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "tail", "-fn5", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "tail", "--follow=name", "x"],
    ["openshell", "sandbox", "exec", "n", "--", "tail", "--retry", "x"],
    ["kubectl", "-n", "ns", "delete", "pod", "x"], ["kubectl", "apply", "-f", "x"],
    ["kubectl", "rollout", "restart", "sts/x"], ["kubectl", "cp", "a", "b"], ["kubectl", "drain", "n"],
    ["kubectl", "cordon", "n"], ["kubectl", "taint", "n", "k=v:NoSchedule"], ["kubectl", "set", "image", "x"],
    ["kubectl", "exec", "herdr-0", "--", "touch", "x"],
    ["herdr", "pane", "close", "1"], ["herdr", "pane", "run", "1"], ["herdr", "pane", "split", "1"],
    ["herdr", "pane", "send-text", "1", "x"], ["herdr", "pane", "send-keys", "1", "x"],
    ["herdr", "pane", "release-agent", "1"], ["herdr", "pane", "report-agent", "1"],
    ["herdr", "tab", "create"], ["herdr", "tab", "close", "1"], ["herdr", "workspace", "create", "x"],
    ["herdr", "workspace", "close", "x"],
    ["env", "openshell", "sandbox", "delete", "n"], ["env", "-i", "A=b", "kubectl", "delete", "pod", "x"],
    ["env"], ["env", "-u", "X", "openshell", "sandbox", "create"],
    # unknown tool, unknown verb, unknown option before the verb: unknown counts as mutating
    ["sh", "-c", "true"], ["openshell", "frobnicate"], ["openshell", "--weird", "sandbox", "list"], [], ["openshell"],
]


@pytest.mark.parametrize("argv", READ)
def test_read_only(argv: list[str]) -> None:
    assert is_mutating(argv) is False
    assert classify(argv) == "0"


@pytest.mark.parametrize("argv", MUTATING)
def test_mutating_or_unknown(argv: list[str]) -> None:
    assert is_mutating(argv) is True


def test_known_mutating_vs_unknown_marker() -> None:
    assert classify(["openshell", "sandbox", "delete", "n"]) == "1"
    assert classify(["openshell", "frobnicate"]) == "?"
    assert classify(["env", "openshell", "sandbox", "delete", "n"]) == "1"


def test_stub_and_runner_share_one_classifier() -> None:
    import importlib.util

    spec = importlib.util.spec_from_file_location("_stub", STUBS / "_stub.py")
    assert spec and spec.loader
    stub = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(stub)
    assert stub.classify is classify
    for argv in READ + MUTATING:
        if argv:
            assert stub.marker(argv[0], argv[1:]) == classify(argv)


def test_recording_runner_counts() -> None:
    r = RecordingRunner()
    r.run(["openshell", "sandbox", "list"])
    r.run(["openshell", "sandbox", "delete", "n"])
    assert r.mutating_count == 1 and len(r.calls) == 2


def test_subprocess_runner_missing_binary_and_stdin() -> None:
    assert SubprocessRunner().run(["/nonexistent/xx"]).rc == 127
    assert SubprocessRunner().run(["cat"], stdin="hi").stdout == "hi"
    src = str(Path(__file__).resolve().parents[1] / "src")
    code = (f"import sys; sys.path.insert(0, {src!r}); from hn.runner import SubprocessRunner;"
            "print(repr(SubprocessRunner().run(['cat']).stdout))")
    p = subprocess.run([sys.executable, "-c", code], input="leak", capture_output=True, text=True, check=False)
    assert p.stdout.strip() == "''", p  # the child's stdin is /dev/null, not the caller's stdin


def test_subprocess_runner_timeout_rc_124_and_message() -> None:
    r = SubprocessRunner().run(["sleep", "5"], timeout=0.2)
    assert r.rc == 124 and "0.2" in r.stderr


def test_subprocess_runner_default_timeout_applies(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: dict[str, object] = {}

    def fake(argv: list[str], **kw: object) -> object:
        seen.update(kw)
        raise subprocess.TimeoutExpired(argv, kw["timeout"])  # type: ignore[arg-type]

    monkeypatch.setattr(subprocess, "run", fake)
    r = SubprocessRunner().run(["x"])
    assert seen["timeout"] == DEFAULT_TIMEOUT_S and r.rc == 124 and str(DEFAULT_TIMEOUT_S) in r.stderr


def test_subprocess_runner_oserror_and_bad_bytes(tmp_path: Path) -> None:
    f = tmp_path / "noexec"
    f.write_text("x")
    f.chmod(0o644)
    assert SubprocessRunner().run([str(f)]).rc == 126
    assert SubprocessRunner().run(["printf", "\\377"]).stdout == "\ufffd"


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
    for bad in ("a b", "-x", "a;b", ""):
        with pytest.raises(config.ConfigError):
            lifecycle.build_create_argv(cfg, "hn-repo-ab12c", [bad])
    with pytest.raises(config.ConfigError):
        lifecycle.build_create_argv(config.parse({"gateway": {"name": "g", "workspace": "w"},
                                                  "images": {"agent": "r.example.invalid/a@sha256:" + "0" * 64},
                                                  "create": {"allowed_flags": ["--name"]}}), "hn-repo-ab12c", [])


def ctx() -> lifecycle.Context:
    cfg = config.parse({"gateway": {"name": "g", "workspace": "herdrnetes"}})
    return lifecycle.Context(cfg, RecordingRunner())


def test_fake_repo() -> None:
    c = ctx()
    fake = repo.FakeRepo({"n": repo.ProbeResult.ok(repos=(repo.RepoState.pristine("/sandbox/work/a"),))})
    assert fake.probe(c, "n").clean
    fake.hydrate(c, "n", "a")
    assert fake.hydrated == [("n", "a")]


def test_result_is_value() -> None:
    assert Result(0, "a", "") == Result(0, "a", "")
