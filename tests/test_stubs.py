"""Stub fidelity: replay, refusal of unknown argv, mutation marker in the log (#113)."""
from __future__ import annotations

import os
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
STUBS = ROOT / "tests" / "stubs"
FIXTURES = ROOT / "tests" / "fixtures"


def run(tool: str, *args: str, log: Path | None = None, scenario: str = "default", scenarios: str = "",
        fixtures: Path | None = FIXTURES) -> subprocess.CompletedProcess[str]:
    env = {"PATH": os.environ["PATH"], "HN_STUB_SCENARIO": scenario, "HN_STUB_SCENARIOS": scenarios}
    if fixtures is not None:
        env["HN_STUB_FIXTURES"] = str(fixtures)
    if log is not None:
        env["HN_STUB_LOG"] = str(log)
    return subprocess.run([str(STUBS / tool), *args], env=env, capture_output=True, text=True, check=False)


def test_replay_out_err_rc(tmp_path: Path) -> None:
    r = run("openshell", "profile", "list", scenario="empty")
    assert (r.returncode, r.stdout) == (0, "No profiles found.\n")
    r = run("openshell", "-g", "gw", "sandbox", "create", "--workspace", "w", "--name", "hn-x", scenario="name-too-long")
    assert r.returncode == 1 and "maximum length (25 > 19)" in r.stderr


def test_per_verb_scenarios() -> None:
    r = run("openshell", "profile", "list", scenario="nonempty", scenarios="profile-list=empty")
    assert r.stdout == "No profiles found.\n"


@pytest.mark.parametrize("argv", [
    ("sandbox", "frobnicate"), ("provider", "list"), (), ("sandbox", "get", "n"),  # last: requires `-o json`
])
def test_unknown_argv_refused_loudly(argv: tuple[str, ...], tmp_path: Path) -> None:
    log = tmp_path / "l"
    r = run("openshell", *argv, scenario="ready", log=log)
    assert r.returncode == 97 and "REFUSED" in r.stderr and r.stdout == ""
    assert "verdict=refused" in log.read_text()


def test_unknown_tool_and_scenario_refused(tmp_path: Path) -> None:
    assert run("kubectl", "get", "pods").returncode == 97
    assert run("herdr", "pane", "list").returncode == 97
    assert run("openshell", "profile", "list", scenario="nope").returncode == 97


def test_missing_fixture_dir_refused() -> None:
    assert run("openshell", "profile", "list", fixtures=None).returncode == 97


def test_log_mutating_marker(tmp_path: Path) -> None:
    log = tmp_path / "l"
    run("openshell", "sandbox", "list", scenario="two", log=log)
    run("openshell", "sandbox", "delete", "hn-x", log=log)  # refused (no fixture) but still marked mutating
    run("openshell", "sandbox", "create", "--name", "hn-averylongreponam-ab12c", scenario="name-too-long", log=log)
    run("kubectl", "-n", "ns", "delete", "pod", "p", log=log)
    run("herdr", "pane", "close", "1", log=log)
    run("openshell", "sandbox", "exec", "n", "--", "git", "--no-optional-locks", "-c", "core.fsmonitor=false", "status", log=log)
    run("openshell", "sandbox", "exec", "n", "--", "touch", "x", log=log)
    lines = log.read_text().splitlines()
    assert [ln.split()[1] for ln in lines] == [f"MUTATING={m}" for m in (0, 1, 1, 1, 1, 0, 1)]
    assert lines[0].endswith("argv=sandbox list")


def test_session_fixture_has_default_and_named_workspace() -> None:
    import json
    d = json.loads((FIXTURES / "herdr" / "session.default-and-named.json").read_text())
    names = [w["custom_name"] for w in d["workspaces"]]
    assert names[0] is None and names[1] == "herdrnetes"
    assert "agent_resume" not in json.dumps(d["workspaces"][0])  # FIND-111: registrations are not in workspaces[0]


def test_unknown_verb_logged_as_unknown_mutating(tmp_path: Path) -> None:
    log = tmp_path / "l"
    run("openshell", "sandbox", "frobnicate", log=log)
    run("openshell", "gateway", "login", scenario="rejected", log=log)
    run("kubectl", "rollout", "restart", "sts/x", log=log)
    lines = log.read_text().splitlines()
    assert [ln.split()[1] for ln in lines] == ["MUTATING=?", "MUTATING=1", "MUTATING=1"]
    assert run("openshell", "gateway", "login", scenario="rejected").returncode == 1


@pytest.mark.parametrize("argv", [("..", "x"), ("sandbox", "../../etc"), ("a/b", "c"), ("SANDBOX", "get"), ("../evil", "x")])
def test_verb_path_parts_sanitised(argv: tuple[str, ...], tmp_path: Path) -> None:
    # fixtures that a path-forming verb WOULD reach if it were not sanitised
    for rel in ("openshell/a/b-c.default.rc", "evil-x.default.rc", "openshell/../evil-x.default.rc",
                "openshell/sandbox-../../etc.default.rc"):
        q = tmp_path / rel
        q.parent.mkdir(parents=True, exist_ok=True)
        q.write_text("0")
    assert run("openshell", *argv, fixtures=tmp_path).returncode == 97


def test_bad_scenario_name_refused(tmp_path: Path) -> None:
    d = tmp_path / "openshell" / "profile-list..."
    d.mkdir(parents=True)
    (d / "x.rc").write_text("0")
    assert run("openshell", "profile", "list", scenario="../x", fixtures=tmp_path).returncode == 97


def test_args_pins_name_pattern() -> None:
    ok = run("openshell", "sandbox", "get", "-o", "json", "hn-repo-ab12c", scenario="ready")
    assert ok.returncode == 0
    for name in ("exp-bad-name", "hn-repo-ab12c-too-long-name", "HN-x"):
        r = run("openshell", "sandbox", "get", "-o", "json", name, scenario="ready")
        assert r.returncode == 97, name


def test_per_sandbox_scenarios_for_same_verb() -> None:
    sc = "sandbox-get@hn-repo-ab12c=ready,sandbox-get@hn-docs-q7r8s=error"
    a = run("openshell", "sandbox", "get", "-o", "json", "hn-repo-ab12c", scenarios=sc)
    b = run("openshell", "sandbox", "get", "-o", "json", "hn-docs-q7r8s", scenarios=sc)
    assert '"Ready"' in a.stdout and '"Error"' in b.stdout
    c = run("openshell", "sandbox", "get", "-o", "json", "hn-other-zzzzz", scenarios=sc)  # no entry: default scenario
    assert c.returncode == 97


def test_unauthenticated_and_login_rejected_fixtures() -> None:
    r = run("openshell", "sandbox", "get", "-o", "json", "hn-repo-ab12c", scenario="unauthenticated")
    assert r.returncode == 1 and "Unauthenticated" in r.stderr and r.stdout == ""
    r = run("openshell", "gateway", "login", scenario="rejected")
    assert r.returncode == 1 and "authentication failed" in r.stderr
