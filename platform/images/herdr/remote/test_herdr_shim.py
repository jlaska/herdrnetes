"""Unit tests for the remote-access refusal shim (argv only; never runs a real Herdr)."""
from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path

import pytest

SHIM = Path(__file__).resolve().parent / "herdr-shim"
SHELLS = [s for s in (["sh"], ["bash", "--posix"], ["dash"]) if shutil.which(s[0])]

FAKE_REAL = """#!/bin/sh
printf 'ARGV:'; for a in "$@"; do printf ' [%s]' "$a"; done; printf '\\n'
env | sort | sed 's/^/ENV /'
"""


@pytest.fixture
def shim(tmp_path: Path) -> Path:
    real = tmp_path / "herdr.real"
    real.write_text(FAKE_REAL)
    real.chmod(0o755)
    text = SHIM.read_text()
    text = text.replace("REAL=/opt/herdr/herdr.real #", f"REAL={real} #")
    text = text.replace("SOCK=/run/herdr-sock/herdr.sock #", f"SOCK={tmp_path}/herdr.sock #")
    assert str(real) in text and f"{tmp_path}/herdr.sock" in text
    out = tmp_path / "herdr"
    out.write_text(text)
    out.chmod(0o755)
    return out


def run(shell: list[str], shim: Path, *args: str, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    e = {"PATH": os.environ["PATH"], **(env or {})}
    return subprocess.run([*shell, str(shim), *args], capture_output=True, text=True, env=e, check=False)


ALLOWED = [
    ("status", "client", "--json"),
    ("status", "server", "--json"),
    ("remote-client-bridge",),
    ("remote-client-bridge", "--idle-timeout-v1"),
]

REFUSED = [
    (),
    ("--session", "x", "status", "server", "--json"),
    ("status", "server", "--json", "--session", "x"),
    ("status", "server"),
    ("status", "--json"),
    ("status", "other", "--json"),
    ("server",),
    ("server", "stop"),
    ("server", "live-handoff"),
    ("update",),
    ("install",),
    ("remote-client-bridge", "--other"),
    ("remote-client-bridge", "--idle-timeout-v1", "extra"),
    ("--remote", "host"),
    ("status client --json",),
    ("status", "client", "--json; touch pwned"),
    ("status", "client", "$(touch pwned)"),
]


@pytest.mark.parametrize("shell", SHELLS, ids=lambda s: s[0])
@pytest.mark.parametrize("argv", ALLOWED)
def test_allowed_verbs_pass_through_with_clean_env(shell: list[str], shim: Path, argv: tuple[str, ...]) -> None:
    r = run(shell, shim, *argv, env={"SSH_AUTH_SOCK": "/x", "SECRET_TOKEN": "t", "HOME": "/home/evil", "HERDR_SOCKET_PATH": "/evil"})
    assert r.returncode == 0, r.stderr
    assert r.stdout.splitlines()[0] == "ARGV:" + "".join(f" [{a}]" for a in argv)
    env_names = sorted(line[4:].split("=", 1)[0] for line in r.stdout.splitlines() if line.startswith("ENV "))
    assert env_names == ["HERDR_SOCKET_PATH", "HOME", "LANG", "PATH", "XDG_CONFIG_HOME"] or set(env_names) <= {
        "HERDR_SOCKET_PATH", "HOME", "LANG", "PATH", "XDG_CONFIG_HOME", "PWD", "SHLVL", "_", "OLDPWD"}
    assert "ENV HOME=/nonexistent" in r.stdout and "ENV XDG_CONFIG_HOME=/nonexistent/.config" in r.stdout
    assert "SECRET_TOKEN" not in r.stdout and "SSH_AUTH_SOCK" not in r.stdout and "/evil" not in r.stdout
    assert "ENV HERDR_SOCKET_PATH=" in r.stdout and r.stdout.count("herdr.sock") == 1


@pytest.mark.parametrize("shell", SHELLS, ids=lambda s: s[0])
@pytest.mark.parametrize("argv", REFUSED)
def test_everything_else_is_refused_with_255_and_runs_nothing(
    shell: list[str], shim: Path, argv: tuple[str, ...], tmp_path: Path
) -> None:
    r = subprocess.run([*shell, str(shim), *argv], capture_output=True, text=True, cwd=tmp_path,
                       env={"PATH": os.environ["PATH"]}, check=False)
    assert r.returncode == 255
    assert "ARGV:" not in r.stdout and r.stdout == ""
    assert "refused" in r.stderr
    assert not (tmp_path / "pwned").exists()


def test_negative_control_the_fake_real_binary_does_record_argv(shim: Path) -> None:
    r = run(["sh"], shim, "remote-client-bridge")
    assert "ARGV: [remote-client-bridge]" in r.stdout


def test_missing_real_binary_fails_closed_not_open(shim: Path, tmp_path: Path) -> None:
    (tmp_path / "herdr.real").unlink()
    r = run(["sh"], shim, "status", "server", "--json")
    assert r.returncode != 0 and r.stdout == ""


def test_script_never_evaluates_client_text() -> None:
    text = SHIM.read_text()
    code = "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("#"))
    for banned in ("eval ", "sh -c", "bash -c", "`", "$(", "xargs", "source ", ". /"):
        assert banned not in code, banned
    assert text.startswith("#!/bin/sh\n") and "set -eu" in text
    assert text.count("exec ") == 1


def test_shim_is_posix_sh_syntax_clean() -> None:
    for shell in SHELLS:
        r = subprocess.run([*shell, "-n", str(SHIM)], capture_output=True, text=True, check=False)
        assert r.returncode == 0, r.stderr
