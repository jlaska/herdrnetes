"""hn.repo client: argv-only exec, strict probe parsing, fail-closed unknown handling, `hn repo` handlers."""

from __future__ import annotations

import copy
import json
import subprocess
from collections.abc import Sequence
from pathlib import Path
from typing import Any

import pytest
from hn import config
from hn.errors import ParseError
from hn.lifecycle import Context
from hn.repo import (
    HydrateError,
    ProbeUnknown,
    hydrate,
    parse_probe,
    probe,
    repo_hydrate_cmd,
    repo_status_cmd,
)
from hn.runner import RecordingRunner, Result
from repo_helpers import HYDRATE, NOREPLY, PROBE, Env

NAME = "hn-repo-ab12c"
CFG = config.parse({
    "gateway": {"name": "gw-example", "workspace": "herdrnetes"},
    "repos": {"demo": {"url": "https://github.com/example/demo", "default_branch": "main"}},
})

GOOD: dict[str, Any] = {
    "schema_version": 1, "git_available": True, "recorded_repos": ["/sandbox/work/demo"],
    "repos": [{"path": "/sandbox/work/demo", "branch": "main", "dirty": False, "untracked": 0, "ignored": 0,
               "unpushed": 0, "has_remote": True, "remote_verified": False, "stash": 0, "in_progress": False,
               "error": None}],
    "unmanaged_files": 0, "complete": True,
}


def ctx_with(stdout: str, rc: int = 0, stderr: str = "") -> tuple[Context, RecordingRunner]:
    r = RecordingRunner(lambda argv: Result(rc, stdout, stderr))
    return Context(CFG, r), r


def mutate(**kw: Any) -> str:
    d = copy.deepcopy(GOOD)
    d.update(kw)
    return json.dumps(d)


def test_probe_argv_is_exec_only_and_readonly() -> None:
    ctx, r = ctx_with(json.dumps(GOOD))
    assert probe(ctx, NAME).clean
    (argv,) = r.calls
    assert argv[:9] == ("openshell", "-g", "gw-example", "sandbox", "exec", "--workspace", "herdrnetes", NAME, "--no-tty")
    assert argv[argv.index("--") + 1:] == ("hn-probe",)
    assert r.mutating_count == 0


def test_probe_parses_every_field() -> None:
    d = copy.deepcopy(GOOD)
    d["repos"][0].update(dirty=True, untracked=3, ignored=2, unpushed=4, stash=1, in_progress=True, branch=None,
                         has_remote=False, remote_verified=True, error="x")
    p = parse_probe(json.dumps(d))
    r = p.repos[0]
    assert (r.dirty, r.untracked, r.ignored, r.unpushed, r.stash, r.in_progress, r.branch, r.has_remote,
            r.remote_verified, r.error) == (True, 3, 2, 4, 1, True, None, False, True, "x")
    assert not p.clean


@pytest.mark.parametrize("bad", [
    mutate(schema_version=2), mutate(schema_version=True), mutate(schema_version="1"),
    mutate(complete="true"), mutate(git_available=1), mutate(unmanaged_files=-1), mutate(unmanaged_files=True),
    mutate(recorded_repos=[1]), mutate(repos={}), mutate(extra=1),
    json.dumps(GOOD)[:-5],                       # truncated
    json.dumps(GOOD) + "\ngarbage",              # trailing garbage
    json.dumps(GOOD) + json.dumps(GOOD),         # two documents
    json.dumps({k: v for k, v in GOOD.items() if k != "complete"}),
    "", "[]", "null", "not json",
])
def test_parse_negative(bad: str) -> None:
    with pytest.raises(ParseError):
        parse_probe(bad)


@pytest.mark.parametrize("field,value", [
    ("dirty", 0), ("dirty", "no"), ("unpushed", "1"), ("unpushed", False), ("unpushed", -1), ("untracked", 1.5),
    ("branch", 5), ("error", 5), ("remote_verified", None), ("in_progress", 0), ("path", 1),
])
def test_parse_repo_field_types(field: str, value: Any) -> None:
    d = copy.deepcopy(GOOD)
    d["repos"][0][field] = value
    with pytest.raises(ParseError):
        parse_probe(json.dumps(d))


def test_parse_repo_missing_or_extra_key() -> None:
    def drop_untracked(r: dict[str, Any]) -> None:
        r.pop("untracked")

    def drop_verified(r: dict[str, Any]) -> None:
        r.pop("remote_verified")

    def add_extra(r: dict[str, Any]) -> None:
        r["zzz"] = 1

    for mut in (drop_untracked, drop_verified, add_extra):
        d = copy.deepcopy(GOOD)
        mut(d["repos"][0])
        with pytest.raises(ParseError):
            parse_probe(json.dumps(d))


@pytest.mark.parametrize("rc,out", [(1, json.dumps(GOOD)), (124, ""), (127, ""), (0, json.dumps(GOOD)[:40]), (0, "")])
def test_probe_failures_are_unknown(rc: int, out: str) -> None:
    ctx, _ = ctx_with(out, rc, "boom")
    with pytest.raises(ProbeUnknown):
        probe(ctx, NAME)


def test_probe_rejects_invalid_sandbox_name_without_calling() -> None:
    ctx, r = ctx_with(json.dumps(GOOD))
    with pytest.raises(ProbeUnknown):
        probe(ctx, "x; rm -rf /")
    assert r.calls == []


def test_status_exit_codes() -> None:
    assert repo_status_cmd(ctx_with(json.dumps(GOOD))[0], NAME)[0] == 0
    d = copy.deepcopy(GOOD)
    d["repos"][0]["unpushed"] = 2
    assert repo_status_cmd(ctx_with(json.dumps(d))[0], NAME) == (4, "/sandbox/work/demo: unpushed")
    d["repos"][0]["error"] = "x"
    assert repo_status_cmd(ctx_with(json.dumps(d))[0], NAME)[0] == 5
    assert repo_status_cmd(ctx_with(mutate(complete=False))[0], NAME)[0] == 5
    assert repo_status_cmd(ctx_with(mutate(repos=[]))[0], NAME)[0] == 5   # recorded repo missing from the probe
    assert repo_status_cmd(ctx_with("garbage")[0], NAME)[0] == 5
    assert repo_status_cmd(ctx_with("", 1)[0], NAME)[0] == 5
    code, text = repo_status_cmd(ctx_with(json.dumps(GOOD))[0], NAME, as_json=True)
    assert code == 0 and json.loads(text)["clean"] is True


def test_hydrate_argv(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("HN_GIT_USER_NAME", "Agent")
    monkeypatch.setenv("HN_GIT_USER_EMAIL", NOREPLY)
    ctx, r = ctx_with("")
    hydrate(ctx, NAME, "demo")
    hydrate(ctx, NAME, "demo", branch="feat")
    a, b = r.calls
    assert a[a.index("--") + 1] == "hn-hydrate" and a[-2:] == ("--branch", "main")
    assert b[-2:] == ("--branch", "feat")
    assert "https://github.com/example/demo" in a and NOREPLY in a
    assert all("token" not in x.lower() for x in a)


@pytest.mark.parametrize("alias", ["my.repo", "a" * 40, "UP"])
def test_hydrate_rejects_alias_the_launcher_would_refuse(alias: str, monkeypatch: pytest.MonkeyPatch) -> None:
    ctx, r = ctx_with("")
    ctx.cfg.repos[alias] = ctx.cfg.repos["demo"]
    with pytest.raises(HydrateError, match="invalid repo alias"):
        hydrate(ctx, NAME, alias, git_user_name="A", git_user_email=NOREPLY)
    assert r.calls == []


def test_hydrate_guards(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("HN_GIT_USER_NAME", "Agent")
    monkeypatch.setenv("HN_GIT_USER_EMAIL", "owner@example.com")
    ctx, r = ctx_with("")
    with pytest.raises(HydrateError, match="noreply"):
        hydrate(ctx, NAME, "demo")
    with pytest.raises(HydrateError, match="unknown repo alias"):
        hydrate(ctx, NAME, "nope", git_user_email=NOREPLY)
    monkeypatch.delenv("HN_GIT_USER_EMAIL")
    with pytest.raises(HydrateError, match="identity"):
        hydrate(ctx, NAME, "demo")
    assert r.calls == []
    bad_ctx, _ = ctx_with("", 3, "refused")
    with pytest.raises(HydrateError):
        hydrate(bad_ctx, NAME, "demo", git_user_name="A", git_user_email=NOREPLY)
    assert repo_hydrate_cmd(bad_ctx, NAME, "nope")[0] == 3


def test_real_scripts_through_the_client(env: Env, tmp_path: Path) -> None:
    """The client against the real scripts: a runner that executes the exec'd command locally."""
    remote = env.bare_remote()
    work, state = tmp_path / "w", tmp_path / "s"

    def handler(argv: Sequence[str]) -> Result:
        cmd = list(argv[argv.index("--") + 1:])
        script = {"hn-probe": PROBE, "hn-hydrate": HYDRATE}[cmd[0]]
        args = cmd[1:]
        if cmd[0] == "hn-hydrate":
            args[args.index("--url") + 1] = str(remote)
            args += ["--work-root", str(work), "--state-dir", str(state)]
        else:
            args += ["--scan-root", str(work), "--state-dir", str(state)]
        p = subprocess.run(["sh", str(script), *args], env=env.env, capture_output=True, text=True, check=False)
        return Result(p.returncode, p.stdout, p.stderr)

    ctx = Context(CFG, RecordingRunner(handler))
    hydrate(ctx, NAME, "demo", git_user_name="Agent", git_user_email=NOREPLY)
    assert probe(ctx, NAME).clean
    env.commit(work / "demo")
    code, text = repo_status_cmd(ctx, NAME)
    assert code == 4 and "unpushed" in text
    env.git(work / "demo", "push", "-q", "origin", "HEAD")
    assert repo_status_cmd(ctx, NAME)[0] == 0
    (work / "demo" / "u").write_text("x")
    assert repo_status_cmd(ctx, NAME)[0] == 4


def test_probe_verify_remote_adds_flag_and_timeout() -> None:
    ctx, r = ctx_with(json.dumps(GOOD))
    probe(ctx, NAME, verify_remote=True)
    cmd = r.calls[0][r.calls[0].index("--") + 1:]
    assert "--verify-remote" in cmd and "--remote-timeout" in cmd


def test_probe_runner_oserror_is_unknown() -> None:
    def boom(argv: Sequence[str]) -> Result:
        raise PermissionError("nope")

    with pytest.raises(ProbeUnknown):
        probe(Context(CFG, RecordingRunner(boom)), NAME)


def test_null_unpushed_is_unknown_not_at_risk() -> None:
    d = copy.deepcopy(GOOD)
    d["repos"][0]["unpushed"] = None
    assert repo_status_cmd(ctx_with(json.dumps(d))[0], NAME)[0] == 5


@pytest.mark.parametrize("script_rc,expected", [(2, 2), (3, 3), (4, 7), (124, 6), (127, 6), (1, 6)])
def test_hydrate_exit_code_maps_script_rc(script_rc: int, expected: int, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("HN_GIT_USER_NAME", "Agent")
    monkeypatch.setenv("HN_GIT_USER_EMAIL", NOREPLY)
    ctx, _ = ctx_with("", script_rc, "refusing: words that used to be matched as text")
    assert repo_hydrate_cmd(ctx, NAME, "demo")[0] == expected


def test_probe_with_flags_is_still_classified_read_only() -> None:
    cfg = config.parse({"gateway": {"name": "gw-example", "workspace": "herdrnetes"}, "delete": {"scan_roots": ["/sandbox", "/data"]}})
    r = RecordingRunner(lambda argv: Result(0, json.dumps(GOOD), ""))
    probe(Context(cfg, r), NAME, verify_remote=True)
    assert r.mutating_count == 0
