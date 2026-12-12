from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
FIXTURES = ROOT / "tests" / "fixtures"
STUBS = ROOT / "tests" / "stubs"
CONTRACT = ROOT / "platform" / "contract"


def fx(tool: str, verb: str, scenario: str, kind: str = "out") -> str:
    return (FIXTURES / tool / f"{verb}.{scenario}.{kind}").read_text(encoding="utf-8")


def make_cfg_for_stub():  # type: ignore[no-untyped-def]
    from cli_world import make_cfg
    return make_cfg()
