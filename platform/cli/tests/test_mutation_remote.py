"""hn.mutation: ssh / kubectl exec reads of Herdr state (integration follow-up). Positive and negative controls."""
from __future__ import annotations

import pytest
from hn.mutation import READ, classify, is_mutating

SSH = ["ssh", "-T", "-o", "BatchMode=yes", "herdr-host"]


@pytest.mark.parametrize("argv", [
    [*SSH, "cat", "/home/herdr/.config/herdr/session.json"],
    ["ssh", "herdr-host", "cat", "/run/hn-attach/hn-repo-ab12c.json"],
    ["ssh", "-T", "op@herdr-host", "tail", "-n", "200", "/home/herdr/.config/herdr/herdr-server.log"],
    [*SSH, "herdr", "pane", "list"],
    [*SSH, "herdr", "workspace", "list"],
    [*SSH, "herdr", "pane", "get", "w2:p1"],
    ["kubectl", "exec", "herdr-0", "-n", "herdr", "--", "herdr", "pane", "list"],
    ["kubectl", "-n", "herdr", "exec", "herdr-0", "-c", "herdr", "--", "herdr", "tab", "list"],
    ["kubectl", "-n", "herdr", "exec", "herdr-0", "--", "cat", "/x/session.json"],
])
def test_remote_reads_are_read_only(argv: list[str]) -> None:
    assert classify(argv) == READ and not is_mutating(argv)


@pytest.mark.parametrize("argv", [
    [*SSH, "herdr", "pane", "close", "w2:p1"],                       # known herdr mutation
    [*SSH, "herdr", "pane", "send-text", "w2:p1", "x"],              # unlisted herdr verb
    [*SSH, "herdr", "pane", "list", "--follow"],                     # option on a read verb
    [*SSH, "herdr", "pane", "get", "w1:p1", "w1:p2"],                # extra positionals
    [*SSH, "herdr", "pane", "get"],                                  # `get` needs exactly one id
    [*SSH, "herdr", "pane", "list", "w1:p1"],                        # `list` takes none
    [*SSH, "herdr", "workspace", "list", "x"],
    [*SSH, "herdr", "server", "stop"],
    [*SSH, "rm", "-rf", "x"],
    [*SSH, "cat", "/x; rm -rf /"],                                   # unsafe characters
    [*SSH, "cat", "$(id)"],
    [*SSH, "tail", "-f", "/x/log"],
    [*SSH, "tail", "--follow", "/x/log"],
    ["ssh", "-oProxyCommand=x", "herdr-host", "cat", "/x"],           # unknown option
    ["ssh", "-J", "jump", "herdr-host", "cat", "/x"],
    ["ssh", "-o", "ProxyCommand=x", "herdr-host", "cat", "/x"],
    ["ssh", "-E.@herdr-host", "herdr", "pane", "list"],               # user part parsed by ssh as the -E option
    ["ssh", "-J@herdr-host", "herdr", "pane", "list"],
    ["ssh", "-S./x@herdr-host", "herdr", "pane", "list"],
    ["ssh", "-F.@herdr-host", "herdr", "pane", "list"],
    ["ssh", "-.@herdr-host", "cat", "/x"],
    ["ssh", ".x@herdr-host", "cat", "/x"],
    ["ssh", "-T", "-o", "BatchMode=yes"],                             # no target
    ["ssh", "-T", "-bad", "cat", "/x"],                               # target looks like an option
    ["ssh", "a b", "cat", "/x"],                                      # target with a space
    ["ssh", "-T", "herdr-host"],                                      # no remote command
    ["ssh"],
    ["kubectl", "-n", "herdr", "exec", "herdr-0", "--", "herdr", "pane", "close", "w2:p1"],
    ["kubectl", "-n", "herdr", "exec", "herdr-0", "--", "herdr", "pane", "list", "--follow"],
    ["kubectl", "-n", "herdr", "exec", "herdr-0", "--", "herdr", "pane;rm", "list"],
    ["kubectl", "-n", "herdr", "exec", "herdr-0", "--", "sh", "-c", "herdr pane list"],
    ["kubectl", "-n", "herdr", "exec", "herdr-0", "--", "Herdr", "pane", "list"],  # remote names match exactly
])
def test_everything_else_is_mutating_or_unknown(argv: list[str]) -> None:
    assert is_mutating(argv)


def test_ssh_without_a_remote_command_is_unknown() -> None:
    assert classify([*SSH]) == "?" and classify(["ssh", "-T", "herdr-host"]) == "?"
