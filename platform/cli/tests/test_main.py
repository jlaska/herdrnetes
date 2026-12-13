from __future__ import annotations

import subprocess
import sys

import pytest
from hn.main import COMMANDS, EXTERNAL_HANDLERS, STUB_COMMANDS, main


def test_help_exit0(capsys: pytest.CaptureFixture[str]) -> None:
    with pytest.raises(SystemExit) as e:
        main(["--help"])
    assert e.value.code == 0
    assert "create" in capsys.readouterr().out


@pytest.mark.parametrize("cmd", STUB_COMMANDS)
def test_stub_commands_exit2_without_a_registered_handler(cmd: str, monkeypatch: pytest.MonkeyPatch,
                                                          capsys: pytest.CaptureFixture[str]) -> None:
    assert cmd in EXTERNAL_HANDLERS  # integration registers status (H) and repo (G)
    monkeypatch.delitem(EXTERNAL_HANDLERS, cmd)
    assert main([cmd]) == 2
    assert "not implemented" in capsys.readouterr().err


def test_no_command_is_usage() -> None:
    assert main([]) == 2


def test_module_entry() -> None:
    p = subprocess.run([sys.executable, "-m", "hn.main", "--help"], capture_output=True, text=True, check=False)
    assert p.returncode == 0 and "usage: hn" in p.stdout


def test_all_commands_are_known() -> None:
    assert set(STUB_COMMANDS) <= set(COMMANDS) and {"create", "list", "attach", "delete", "sweep"} <= set(COMMANDS)
