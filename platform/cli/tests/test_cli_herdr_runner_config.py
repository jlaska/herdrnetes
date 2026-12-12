"""Herdr argv construction, runner classification of ssh/kubectl-exec herdr calls, new config keys."""

from __future__ import annotations

import json

import pytest
from cli_world import PRINCIPAL_ARGV, make_cfg
from helpers import FIXTURES
from hn import config
from hn.herdrctl import Herdr, parse_registrations, parse_workspaces
from hn.openshell import ParseError
from hn.runner import RecordingRunner, Result, is_mutating


@pytest.mark.parametrize(("argv", "mut"), [
    (["ssh", "-T", "-o", "BatchMode=yes", "h", "herdr", "pane", "close", "w2:p1"], True),
    (["ssh", "-T", "h", "herdr", "workspace", "create", "--label", "x"], True),
    # the foundation classifier is allowlist-only and does not know `ssh`: unknown counts as mutating (fail closed)
    (["ssh", "-T", "h", "cat", "/x/session.json"], True),
    (["ssh", "h", "rm", "-rf", "x"], True),
    (["kubectl", "-n", "ns", "exec", "herdr-0", "-c", "herdr", "--", "herdr", "pane", "send-keys", "p", "Enter"], True),
    (["kubectl", "-n", "ns", "exec", "herdr-0", "-c", "herdr", "--", "herdr", "pane", "list"], True),  # remote herdr is not allowlisted
    (["kubectl", "-n", "ns", "exec", "herdr-0", "-c", "herdr", "--", "cat", "/x/session.json"], False),
    (["openshell", "sandbox", "list", "--workspace", "w"], False),
])
def test_runner_classifies_remote_herdr_calls(argv: list[str], mut: bool) -> None:
    assert is_mutating(argv) is mut


def test_registrations_expose_public_pane_refs() -> None:
    text = (FIXTURES.parent.parent / "platform/cli/tests/fixtures/kubectl/exec-herdr-0.sessionids.out").read_text()
    regs = parse_registrations(text)
    assert [(r.sandbox, r.ref) for r in regs] == [("hn-repo-ab12c", "w2:p1"), ("hn-docs-q7r8s", "w2:p2")]
    assert [(w.name, w.pane_refs) for w in parse_workspaces(text)] == [(None, ("w1:p1",)), ("herdrnetes", ("w2:p1", "w2:p2"))]


def test_placeholder_workspace_ids_give_no_ref_rather_than_a_wrong_one() -> None:
    regs = parse_registrations((FIXTURES / "herdr" / "session.default-and-named.json").read_text())
    assert len(regs) == 2 and all(r.ref is None for r in regs)


def test_workspaces_parser_rejects_wrong_shape() -> None:
    for bad in ("not json", "[]", json.dumps({"workspaces": ["x"]})):
        with pytest.raises(ParseError):
            parse_workspaces(bad)


def test_remote_mode_refuses_unsafe_tokens_and_targets() -> None:
    cfg = make_cfg(herdr={"access": "remote", "target": "host"})
    rr = RecordingRunner(handler=lambda a: Result(0, "", ""))
    h = Herdr(cfg, rr)
    with pytest.raises(ParseError):
        h.cli("pane", "close", "w2:p1; rm -rf /")
    assert rr.calls == []
    for t in ("-oProxyCommand=x", "a b", "h;x", "$(x)"):
        with pytest.raises((ParseError, config.ConfigError)):  # the config layer now refuses these first
            Herdr(make_cfg(herdr={"access": "remote", "target": t}), rr)
    h.cli("pane", "close", "w2:p1")
    assert rr.calls == [("ssh", "-T", "-o", "BatchMode=yes", "host", "herdr", "pane", "close", "w2:p1")]


def test_kubectl_mode_argv() -> None:
    rr = RecordingRunner(handler=lambda a: Result(0, "", ""))
    Herdr(make_cfg(), rr).cli("pane", "close", "w2:p1")
    assert rr.calls == [("kubectl", "-n", "ns", "exec", "herdr-0", "-c", "herdr", "--", "herdr", "pane", "close", "w2:p1")]


def test_open_pane_refuses_malformed_herdr_output() -> None:
    for out in ("not json", json.dumps({"result": {}}), json.dumps({"result": {"root_pane": {"pane_id": "a b;c"}}})):
        rr = RecordingRunner(handler=lambda a, out=out: Result(0, out, ""))
        with pytest.raises(ParseError):
            Herdr(make_cfg(), rr).open_pane("repo", "hn-repo-ab12c", 5, None)
        assert not any("send-text" in c for c in rr.calls)


def test_new_config_keys_and_negative_controls() -> None:
    c = make_cfg(herdr={"access": "kubectl", "session_path": "/h/s.json"}, delete={"audit_log": "/tmp/a.log"})
    assert c.herdr_session_path == "/h/s.json" and c.audit_log == "/tmp/a.log" and c.principal_argv == PRINCIPAL_ARGV
    for bad in ({"herdr": {"session_path": "relative.json"}}, {"herdr": {"session_path": "/a b"}},
                {"identity": {"principal_argv": "x"}}, {"identity": {"principal_argv": [""]}},
                {"create": {"ready_timeout_s": 0}}, {"create": {"ready_poll_s": True}}):
        with pytest.raises(config.ConfigError):
            make_cfg(**bad)
