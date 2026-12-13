"""Parsers: a fixture test plus a NEGATIVE control (deliberately wrong-shape output must be rejected, #113)."""

from __future__ import annotations

import pytest
from helpers import fx
from hn import herdrctl, openshell
from hn.errors import ParseError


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


def test_sandbox_get_optional_keys() -> None:
    i = openshell.parse_sandbox_get('{"phase": "Provisioning"}')
    assert (i.name, i.main_process_started_at_ms, i.exit_code) == (None, None, None)
    assert openshell.parse_sandbox_get('{"phase": "Error", "main_process_started_at_ms": null}').phase == "Error"
    i = openshell.parse_sandbox_get('{"phase": "Ready", "main_process_started_at_ms": 5, "exit_code": 0}')
    assert (i.main_process_started_at_ms, i.exit_code) == (5, 0)


@pytest.mark.parametrize("bad", [
    '{"phase": "Ready", "main_process_started_at_ms": true}',
    '{"phase": "Provisioning", "main_process_started_at_ms": true}',
    '{"phase": "Provisioning", "main_process_started_at_ms": 1.5}',
    '{"phase": "Ready", "main_process_started_at_ms": 1, "exit_code": true}',
    '{"phase": "Ready", "main_process_started_at_ms": 1, "exit_code": "0"}',
    '{"phase": "Ready"}', '{"phase": 5}', '{"name": 3, "phase": "Ready", "main_process_started_at_ms": 1}',
])
def test_sandbox_get_more_negatives(bad: str) -> None:
    with pytest.raises(ParseError):
        openshell.parse_sandbox_get(bad)


@pytest.mark.parametrize("bad", [
    "hn-repo-ab12c\n",                                  # no phase column
    "hn-repo-ab12c Ready extra\n",                      # headerless rows are exactly two fields
    "other-prefix Ready\n",                             # headerless rows must be hn names
    "hn-repo-ab12c Bogus\n",                            # headerless rows need a known phase
    "NAME PHASE\nError: boom\n", "NAME PHASE\nUPPER Ready\n", "NAME PHASE\nhn-x ready\n", "NAME PHASE\nhn-x\n",
    "Error: status: Unavailable\n", "No sandboxes found\n", "No sandboxes found.\nextra\n", "no sandboxes found.\n",
    "No sandboxes found. \nNAME PHASE\n",
])
def test_sandbox_list_more_negatives(bad: str) -> None:
    with pytest.raises(ParseError):
        openshell.parse_sandbox_list(bad)


def test_sandbox_list_empty_line_and_paged_listing() -> None:
    assert openshell.parse_sandbox_list("No sandboxes found.\n") == []  # OpenShell v0.1.10 run.rs ~L2918
    with pytest.raises(ParseError):
        openshell.parse_sandbox_list("NAME PHASE\nhn-repo-ab12c Ready\n", "Next page token: t\n")


def test_sandbox_list_headerless_known_rows() -> None:
    assert [r.name for r in openshell.parse_sandbox_list("hn-repo-ab12c Ready\n")] == ["hn-repo-ab12c"]


def test_profile_list_five_columns_and_header() -> None:
    for bad in ("A B C D E\nhn-x provider AGENT user workspace\n", "NAME TYPE CATEGORY SOURCE SCOPEX\nhn-x a b c d\n","NAME TYPE CATEGORY SOURCE SCOPE\nhn-x provider AGENT user\n",
                "NAME TYPE CATEGORY SOURCE SCOPE\nhn-x provider AGENT user workspace extra\n",
                "NAME TYPE CATEGORY SOURCE\nhn-x provider AGENT user\n"):
        with pytest.raises(ParseError):
            openshell.parse_profile_list(bad)


def test_name_limit_requires_client_message() -> None:
    wrapped = "Error:   × message: \"name exceeds\n  │ maximum length (25 > 19)\"\n"
    with pytest.raises(ParseError):
        openshell.parse_name_limit_error(wrapped)  # right numbers, wrong error class
    ok = "code: 'Client specified an invalid argument', message: \"name exceeds maximum length (25 > 19)\""
    assert openshell.parse_name_limit_error(ok).limit == 19


def test_checked_requires_rc0() -> None:
    from hn.runner import Result
    assert openshell.checked(Result(0, "x", ""), "w") == "x"
    with pytest.raises(ParseError):
        openshell.checked(Result(1, "x", "bad"), "w")


def test_parse_error_is_shared() -> None:
    from hn.errors import ParseError as E
    assert openshell.ParseError is E


def test_new_fixtures_replay_through_stubs(tmp_path) -> None:  # type: ignore[no-untyped-def]
    from helpers import FIXTURES, STUBS
    from hn.runner import FixtureRunner
    r = FixtureRunner(str(STUBS), str(FIXTURES), scenario="unauthenticated")
    res = r.run(["openshell", "sandbox", "get", "-o", "json", "hn-repo-ab12c"])
    assert res.rc == 1 and "Unauthenticated" in res.stderr
    res = FixtureRunner(str(STUBS), str(FIXTURES), scenario="rejected").run(["openshell", "gateway", "login"])
    assert res.rc == 1 and r.mutating_count == 0


HERDR = '{"workspaces": [{"custom_name": null, "tabs": [{"panes": {"1": {"agent_resume": %s}}}]}]}'


@pytest.mark.parametrize("ar", [
    '{"source": "herdrnetes-openshell", "argv": ["hn-attach", "hn-repo-ab12c", "\\u00b2"]}',     # superscript two
    '{"source": "herdrnetes-openshell", "argv": ["hn-attach", "hn-repo-ab12c", "\\u0663"]}',     # arabic-indic digit
    '{"source": "herdrnetes-openshell", "argv": ["hn-attach", "hn-repo-ab12c", "12 "]}',
    '{"source": "herdrnetes-openshell", "argv": ["hn-attach", "hn-repo-ab12c", ""]}',
    '{"source": "herdrnetes-openshell", "argv": ["hn-attach", "hn-repo-ab12c", 12]}',
    '{"source": "herdrnetes-openshell", "argv": ["hn-attach", "hn-repo-ab12c"]}',
    '{"source": "herdrnetes-openshell", "argv": ["hn-attach", "xyz-repo-ab12c", "12"]}',          # not an hn name
    '{"source": "herdrnetes-openshell", "argv": ["hn-attach", "hn-repo-ab12c\\n", "12"]}',
    '{"source": "other", "argv": ["hn-attach", "hn-repo-ab12c", "12"]}',
    '{"source": "herdrnetes-openshell", "argv": ["other", "hn-repo-ab12c", "12"]}',
    '{"source": "herdrnetes-openshell"}', '{}', '[]', '"x"', '5', 'true',
])
def test_herdrctl_agent_resume_negatives(ar: str) -> None:
    with pytest.raises(ParseError):
        herdrctl.parse_registrations(HERDR % ar)


def test_herdrctl_more_shapes() -> None:
    good = '{"source": "herdrnetes-openshell", "argv": ["hn-attach", "hn-repo-ab12c", "12"]}'
    assert herdrctl.parse_registrations(HERDR % good)[0].started_ms == 12
    assert herdrctl.parse_registrations(HERDR % "null") == []
    for bad in ('{"workspaces": [{"custom_name": 5, "tabs": []}]}',
                '{"workspaces": [{"tabs": [{"panes": {"1": 5}}]}]}', '{"workspaces": [5]}'):
        with pytest.raises(ParseError):
            herdrctl.parse_registrations(bad)
