"""Config `[git] user_name/user_email` (noreply only) used by hn repo hydrate."""
from __future__ import annotations

import pytest
from hn import config
from hn.lifecycle import Context
from hn.repo import repo_hydrate_cmd
from hn.runner import RecordingRunner, Result

NOREPLY = "1051173+someone@users.noreply.github.com"
BASE = {"gateway": {"name": "gw", "workspace": "ws"}, "repos": {"repo": {"url": "https://github.com/o/r"}}}


def cfg(git: object) -> config.Config:
    return config.parse({**BASE, "git": git})


def test_git_identity_parsed() -> None:
    c = cfg({"user_name": "Some Agent", "user_email": NOREPLY})
    assert (c.git_user_name, c.git_user_email) == ("Some Agent", NOREPLY)
    c0 = config.parse(BASE)
    assert c0.git_user_name is None and c0.git_user_email is None


@pytest.mark.parametrize("git", [
    {"user_name": "A", "user_email": "private@example.com"},            # not a noreply address
    {"user_name": "A", "user_email": "x@users.noreply.github.com.evil.example"},
    {"user_name": "A", "user_email": "a b@users.noreply.github.com"},
    {"user_name": "A"}, {"user_email": NOREPLY},                          # only one of the pair
    {"user_name": "A\nB", "user_email": NOREPLY}, {"user_name": "-x;rm", "user_email": NOREPLY},
    {"user_name": "A", "user_email": NOREPLY, "signing_key": "k"},        # unknown key
    {"user_name": 3, "user_email": NOREPLY}, "x",
])
def test_git_identity_negative_controls(git: object) -> None:
    with pytest.raises(config.ConfigError):
        cfg(git)


def _hydrate_argv(c: config.Config, monkeypatch: pytest.MonkeyPatch) -> tuple[int, str, list[tuple[str, ...]]]:
    rr = RecordingRunner(handler=lambda a: Result(0, "", ""))
    code, text = repo_hydrate_cmd(Context(c, rr), "hn-repo-ab12c", "repo")
    return code, text, rr.calls


def test_hydrate_uses_config_identity_and_config_wins_over_env(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("HN_GIT_USER_NAME", "Env Name")
    monkeypatch.setenv("HN_GIT_USER_EMAIL", "9+env@users.noreply.github.com")
    code, _, calls = _hydrate_argv(cfg({"user_name": "Cfg Name", "user_email": NOREPLY}), monkeypatch)
    assert code == 0 and len(calls) == 1
    argv = calls[0]
    assert argv[argv.index("--user-name") + 1] == "Cfg Name" and argv[argv.index("--user-email") + 1] == NOREPLY


def test_hydrate_without_any_identity_is_refused_and_runs_nothing(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("HN_GIT_USER_NAME", raising=False)
    monkeypatch.delenv("HN_GIT_USER_EMAIL", raising=False)
    code, text, calls = _hydrate_argv(config.parse(BASE), monkeypatch)
    assert code == 2 and "[git]" in text and calls == []


@pytest.mark.parametrize("alias", ["my.repo", "a" * 33, "Upper", "a_b"])
def test_repo_alias_must_match_the_launcher_rule(alias: str) -> None:
    with pytest.raises(config.ConfigError):
        config.parse({**BASE, "repos": {alias: {"url": "https://github.com/o/r"}}})
