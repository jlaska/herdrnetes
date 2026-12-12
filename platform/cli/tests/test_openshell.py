"""Parsers: a fixture test plus a NEGATIVE control (deliberately wrong-shape output must be rejected, #113)."""

from __future__ import annotations

import pytest
from helpers import fx
from hn import herdrctl, openshell
from hn.openshell import ParseError


def test_sandbox_get_ready() -> None:
    i = openshell.parse_sandbox_get(fx("openshell", "sandbox-get", "ready"))
    assert (i.phase, i.exit_code, i.main_process_started_at_ms) == ("Ready", None, 1796952754387)


def test_sandbox_get_error_phase() -> None:
    assert openshell.parse_sandbox_get(fx("openshell", "sandbox-get", "error")).phase == "Error"


@pytest.mark.parametrize("bad", [
    "name: x\nphase: Ready\n",                                     # YAML-ish, not JSON
    '{"name": "x", "phase": "Ready"}',                             # no main_process_started_at_ms
    '{"name": "x", "phase": "Ready", "main_process_started_at_ms": "1"}',  # string, not int
    '{"name": "x", "phase": "", "main_process_started_at_ms": 1}',
    "[]", "",
])
def test_sandbox_get_negative(bad: str) -> None:
    with pytest.raises(ParseError):
        openshell.parse_sandbox_get(bad)


def test_sandbox_list() -> None:
    rows = openshell.parse_sandbox_list(fx("openshell", "sandbox-list", "two"))
    assert [r.name for r in rows] == ["hn-repo-ab12c", "hn-docs-q7r8s"]
    assert openshell.parse_sandbox_list(fx("openshell", "sandbox-list", "empty")) == []


@pytest.mark.parametrize("bad", [
    "Error: status: Unauthenticated, message: \"token rejected\"\n",
    "  Error: transport error\n",
    "Warning: OIDC token has expired\nhn-repo-ab12c Ready\n",
])
def test_sandbox_list_negative(bad: str) -> None:
    with pytest.raises(ParseError):
        openshell.parse_sandbox_list(bad)


def test_profile_list_both_forms() -> None:
    rows = openshell.parse_profile_list(fx("openshell", "profile-list", "nonempty"))
    assert [(r.name, r.type, r.scope) for r in rows] == [("hn-anthropic", "provider", "workspace")]
    assert openshell.parse_profile_list(fx("openshell", "profile-list", "empty")) == []


@pytest.mark.parametrize("bad", [
    "ID TYPE\n",                                              # the old stub's header (FIND-114 defect)
    "NAME TYPE CATEGORY SOURCE SCOPE\n",                      # header without rows
    "No profiles found.\nextra\n",
    "", "something else\n",
])
def test_profile_list_negative(bad: str) -> None:
    with pytest.raises(ParseError):
        openshell.parse_profile_list(bad)


def test_name_limit_error() -> None:
    e = openshell.parse_name_limit_error(fx("openshell", "sandbox-create", "name-too-long", "err"))
    assert (e.length, e.limit) == (25, 19)


@pytest.mark.parametrize("bad", ["", "maximum length (25 > 19)\n", "Error: status: NotFound, message: \"sandbox not found\"\n"])
def test_name_limit_error_negative(bad: str) -> None:
    with pytest.raises(ParseError):
        openshell.parse_name_limit_error(bad)


def test_session_registrations_in_named_workspace() -> None:
    regs = herdrctl.parse_registrations((__import__("helpers").FIXTURES / "herdr" / "session.default-and-named.json").read_text())
    assert {r.sandbox for r in regs} == {"hn-repo-ab12c", "hn-docs-q7r8s"}
    assert all(r.workspace == "herdrnetes" for r in regs)  # none in workspaces[0] (FIND-111)


def test_session_negative() -> None:
    for bad in ("{}", "not json", '{"workspaces": [{"tabs": [{"panes": {"1": {"agent_resume": {"argv": ["x"]}}}}]}]}'):
        with pytest.raises(ParseError):
            herdrctl.parse_registrations(bad)
