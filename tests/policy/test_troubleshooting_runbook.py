"""Every exit code in the contract has a troubleshooting entry (#114, REQ-020)."""
from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONTRACT = (ROOT / "platform" / "contract" / "exit-codes.md").read_text(encoding="utf-8")
RUNBOOK = (ROOT / "docs" / "runbooks" / "troubleshooting.md").read_text(encoding="utf-8")


def codes(section: str) -> list[str]:
    body = CONTRACT.split(f"## `{section}`", 1)[1].split("\n## ", 1)[0]
    return [m.group(1) for m in re.finditer(r"^\| (\d+(?: / \d+)?) \|", body, re.M)]


def has_entry(prefix: str, code: str) -> bool:
    wanted = set(re.findall(r"\d+", code))
    for h in re.findall(r"^### (.+)$", RUNBOOK, re.M):
        m = re.match(rf"{re.escape(prefix)} rc ([0-9 and]+) \(", h)
        if m and wanted <= set(re.findall(r"\d+", m.group(1))):
            return True
    return False


def test_contract_sections_are_parsed() -> None:
    assert {"0", "8", "13"} <= set(codes("hn")) and {"10", "13", "129 / 143"} <= set(codes("hn-attach"))


def test_every_hn_code_has_a_runbook_entry() -> None:
    missing = [c for c in codes("hn") if not has_entry("hn", c)]
    assert not missing, f"hn exit codes without a troubleshooting entry: {missing}"


def test_every_hn_attach_code_has_a_runbook_entry() -> None:
    missing = [c for c in codes("hn-attach") if not has_entry("hn-attach", c)]
    assert not missing, f"hn-attach exit codes without a troubleshooting entry: {missing}"


def test_negative_control_an_unlisted_code_is_not_found() -> None:
    assert not has_entry("hn", "99") and not has_entry("hn-attach", "9")


def test_entries_have_cause_confirm_and_next_step() -> None:
    parts = re.split(r"^### ", RUNBOOK, flags=re.M)[1:]
    for p in parts:
        assert "Cause:" in p and "Next step:" in p, p.splitlines()[0]
        assert "Confirm:" in p, p.splitlines()[0]
