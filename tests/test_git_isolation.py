"""The test session must be unable to reach the owner's git/GPG/SSH configuration."""
from __future__ import annotations

import os
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]


def git(*args: str, cwd: Path, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, check=False, env=env,
                          timeout=30)


def test_environment_is_isolated() -> None:
    assert os.environ["GIT_CONFIG_GLOBAL"] == "/dev/null" and os.environ["GIT_CONFIG_SYSTEM"] == "/dev/null"
    assert os.environ["GIT_CONFIG_NOSYSTEM"] == "1" and os.environ["GIT_TERMINAL_PROMPT"] == "0"
    for k in ("SSH_AUTH_SOCK", "GPG_AGENT_INFO"):
        assert k not in os.environ
    assert os.environ["GNUPGHOME"] and list(Path(os.environ["GNUPGHOME"]).iterdir()) == []


def test_fresh_repo_does_not_sign_and_commits_without_any_agent(tmp_path: Path) -> None:
    assert git("init", "-q", cwd=tmp_path).returncode == 0
    r = git("config", "--get", "commit.gpgsign", cwd=tmp_path)
    assert r.stdout.strip() == "false"
    assert git("config", "--get", "gpg.program", cwd=tmp_path).stdout.strip() == "/bin/false"
    assert git("config", "--get", "core.hooksPath", cwd=tmp_path).stdout.strip() == "/dev/null"
    (tmp_path / "f").write_text("x")
    git("add", "f", cwd=tmp_path)
    c = git("commit", "-q", "-m", "t", cwd=tmp_path)
    assert c.returncode == 0, c.stderr
    assert git("log", "-1", "--format=%ae", cwd=tmp_path).stdout.strip() == "noreply@example.invalid"
    assert git("cat-file", "-p", "HEAD", cwd=tmp_path).stdout.count("gpgsig") == 0


def test_owner_config_cannot_leak_in(tmp_path: Path) -> None:
    """Even with a hostile HOME config present, the isolated environment wins."""
    home = tmp_path / "home"
    home.mkdir()
    (home / ".gitconfig").write_text("[commit]\n\tgpgsign = true\n[gpg]\n\tprogram = /bin/false\n")
    env = {**os.environ, "HOME": str(home), "XDG_CONFIG_HOME": str(home)}
    repo = tmp_path / "r"
    repo.mkdir()
    git("init", "-q", cwd=repo, env=env)
    assert git("config", "--get", "commit.gpgsign", cwd=repo, env=env).stdout.strip() == "false"


@pytest.mark.skipif(not (ROOT / "tests" / "git-isolation.sh").is_file(), reason="script missing")
def test_shell_script_matches_conftest(tmp_path: Path) -> None:
    out = subprocess.run(
        ["sh", "-c", ". tests/git-isolation.sh && env"], cwd=ROOT, capture_output=True, text=True, check=True,
        env={"PATH": os.environ["PATH"], "SSH_AUTH_SOCK": "/nonexistent/sock", "GPG_AGENT_INFO": "x"},
    ).stdout
    sh = dict(line.split("=", 1) for line in out.splitlines() if "=" in line)
    for k in ("GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_CONFIG_NOSYSTEM", "GIT_CONFIG_COUNT", "GIT_TERMINAL_PROMPT"):
        assert sh[k] == os.environ[k], k
    for i in range(int(os.environ["GIT_CONFIG_COUNT"])):
        assert sh[f"GIT_CONFIG_KEY_{i}"] == os.environ[f"GIT_CONFIG_KEY_{i}"]
        assert sh[f"GIT_CONFIG_VALUE_{i}"] == os.environ[f"GIT_CONFIG_VALUE_{i}"]
    assert "SSH_AUTH_SOCK" not in sh and "GPG_AGENT_INFO" not in sh
