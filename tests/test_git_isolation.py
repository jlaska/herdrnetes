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
    assert not [k for k in os.environ if k.startswith("GIT_") and not k.startswith(("GIT_CONFIG", "GIT_TERMINAL"))]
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


def test_git_env_scrubs_and_isolates(tmp_path: Path) -> None:
    from hn.gitenv import git_env
    dirty = {"GIT_DIR": "/x", "GIT_WORK_TREE": "/y", "GIT_INDEX_FILE": "i", "GIT_CONFIG_PARAMETERS": "'a=b'",
             "GIT_SSH_COMMAND": "evil", "GIT_EXEC_PATH": "/e", "GPG_TTY": "/dev/pts/0", "SSH_AUTH_SOCK": "/s",
             "PATH": "/usr/bin", "LANG": "C"}
    e = git_env(dirty, gnupghome=str(tmp_path), home=str(tmp_path))
    for k in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_CONFIG_PARAMETERS", "GIT_SSH_COMMAND", "GIT_EXEC_PATH",
              "GPG_TTY", "SSH_AUTH_SOCK"):
        assert k not in e, k
    assert e["GIT_CONFIG_GLOBAL"] == "/dev/null" and e["HOME"] == str(tmp_path) and e["PATH"] == "/usr/bin"


def test_guard_refuses_unisolated_git_and_gpg(tmp_path: Path) -> None:
    with pytest.raises(RuntimeError, match="isolation guard"):
        subprocess.run(["git", "--version"], env={"PATH": os.environ["PATH"]}, check=False)
    with pytest.raises(RuntimeError, match="isolation guard"):
        subprocess.run(["gpg", "--version"], env={"PATH": os.environ["PATH"]}, check=False)
    with pytest.raises(RuntimeError, match="isolation guard"):
        subprocess.run(["git", "--version"], env={**os.environ, "GIT_DIR": "/x"}, check=False)
    with pytest.raises(RuntimeError, match="isolation guard"):
        subprocess.run(["/usr/bin/git", "--version"], env={"PATH": "x", "GIT_CONFIG_GLOBAL": "/home/o/.gitconfig"}, check=False)
    assert subprocess.run(["git", "--version"], capture_output=True, check=False).returncode == 0   # inherited isolated env
    from hn.gitenv import git_env
    assert subprocess.run(["git", "--version"], env=git_env(), capture_output=True, check=False).returncode == 0
    assert subprocess.run(["true"], env={"PATH": os.environ["PATH"]}, check=False).returncode == 0   # only git/gpg are guarded


def test_fixture_runner_env_is_isolated(tmp_path: Path) -> None:
    from hn.runner import FixtureRunner
    r = FixtureRunner(str(ROOT / "tests/stubs"), str(ROOT / "tests/fixtures"))
    env = r._real._env
    assert env is not None and env["GIT_CONFIG_GLOBAL"] == "/dev/null" and env["HOME"] != os.environ.get("HOME")
    assert "SSH_AUTH_SOCK" not in env


def test_guard_requires_gnupghome_and_no_ssh_agent(tmp_path: Path) -> None:
    from hn.gitenv import git_env
    good = git_env()
    with pytest.raises(RuntimeError, match="isolation guard"):
        subprocess.run(["git", "--version"], env={**good, "SSH_AUTH_SOCK": "/s"}, check=False)
    with pytest.raises(RuntimeError, match="isolation guard"):
        subprocess.run(["gpg", "--version"], env={**good, "SSH_AUTH_SOCK": "/s"}, check=False)
    no_gh = {k: v for k, v in good.items() if k != "GNUPGHOME"}
    with pytest.raises(RuntimeError, match="isolation guard"):
        subprocess.run(["gpg", "--version"], env=no_gh, check=False)
    real = os.path.expanduser("~")
    for bad in (real, os.path.join(real, ".gnupg"), os.path.join(real, "x")):
        with pytest.raises(RuntimeError, match="isolation guard"):
            subprocess.run(["gpg", "--version"], env={**good, "GNUPGHOME": bad}, check=False)
    # git does not need GNUPGHOME under the real home rule
    assert subprocess.run(["git", "--version"], env=no_gh, capture_output=True, check=False).returncode == 0


def test_git_env_tempdirs_are_registered_and_removed() -> None:
    from hn import gitenv
    from hn.runner import FixtureRunner
    before = set(gitenv._TEMPDIRS)
    env = gitenv.git_env(home="")
    FixtureRunner(str(ROOT / "tests/stubs"), str(ROOT / "tests/fixtures"))
    new = [d for d in gitenv._TEMPDIRS if d not in before]
    assert len(new) >= 4 and {env["GNUPGHOME"], env["HOME"]} <= set(new)
    assert all(Path(d).is_dir() for d in new)
    gitenv.cleanup_tempdirs()
    assert not any(Path(d).exists() for d in new) and gitenv._TEMPDIRS == []
