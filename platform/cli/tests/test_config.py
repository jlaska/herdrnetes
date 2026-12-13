from __future__ import annotations

import copy
from pathlib import Path
from typing import Any

import pytest
from hn import config

DIGEST = "registry.example.invalid/agent@sha256:" + "a" * 64
GOOD: dict[str, Any] = {
    "gateway": {"name": "gw-example", "workspace": "herdrnetes"},
    "images": {"agent": DIGEST},
    "repos": {"demo": {"url": "https://github.com/example/demo"}},
}


def mod(**kw: Any) -> dict[str, Any]:
    d = copy.deepcopy(GOOD)
    for path, v in kw.items():
        t, k = path.split("__")
        d.setdefault(t, {})[k] = v
    return d


def test_good_config() -> None:
    c = config.parse(GOOD)
    assert c.workspace == "herdrnetes" and c.allowed_flags == config.DEFAULT_ALLOWED_FLAGS
    assert c.repos["demo"].default_branch == "main"


def test_no_baked_in_workspace() -> None:
    with pytest.raises(config.ConfigError, match="workspace"):
        config.parse({"gateway": {"name": "gw"}})


def test_workspace_default_refused() -> None:
    with pytest.raises(config.ConfigError, match="default"):
        config.parse(mod(gateway__workspace="default"))


@pytest.mark.parametrize("img", ["registry.example.invalid/agent:latest", "registry.example.invalid/agent",
                                 "registry.example.invalid/agent@sha256:abc", "agent:1.2@sha256:" + "a" * 64 + "x"])
def test_tag_images_refused(img: str) -> None:
    with pytest.raises(config.ConfigError, match="digest"):
        config.parse(mod(images__agent=img))


FORBIDDEN = ["--driver-config", "--upload", "--policy", "--expose", "--forward", "--editor"]


@pytest.mark.parametrize("flag", FORBIDDEN)
def test_forbidden_flag_needs_opt_in(flag: str) -> None:
    with pytest.raises(config.ConfigError, match="allow_driver_config"):
        config.parse(mod(create__allowed_flags=["--name", flag]))
    c = config.parse(mod(create__allowed_flags=["--name", flag], create__allow_driver_config=True))
    assert flag in c.allowed_flags


@pytest.mark.parametrize("flag", FORBIDDEN)
@pytest.mark.parametrize("variant", ["{}=x", "{}-suffix", "{}-", "{}x"])
@pytest.mark.parametrize("opt_in", [False, True])
def test_forbidden_flag_variants_never_allowed(flag: str, variant: str, opt_in: bool) -> None:
    with pytest.raises(config.ConfigError, match="unknown create flag"):
        config.parse(mod(create__allowed_flags=["--name", variant.format(flag)], create__allow_driver_config=opt_in))


@pytest.mark.parametrize("flag", ["--nam", "--workspac", "--provid", "-n", "--from-x"])
def test_allowed_flags_must_be_exact_known(flag: str) -> None:
    with pytest.raises(config.ConfigError):
        config.parse(mod(create__allowed_flags=[flag]))


def test_create_argv_guard() -> None:
    c = config.parse(GOOD)
    config.check_create_argv(c, ["--workspace", "w", "--name=n", "--", "--policy"])  # after -- is the command
    bad_forms = [[f"{f}{v}", "x"] for f in FORBIDDEN for v in ("", "=/etc", "-foo")]
    bad_forms += [["-n", "x"], ["-f"], ["--NAME", "x"], ["--nam", "x"], ["--name", "ok", "--provider", "-x"]]
    for bad in bad_forms:
        with pytest.raises(config.ConfigError):
            config.check_create_argv(c, bad)


@pytest.mark.parametrize("flag", FORBIDDEN)
def test_create_argv_guard_with_opt_in_allows_exact_only(flag: str) -> None:
    c = config.parse(mod(create__allowed_flags=["--name", flag], create__allow_driver_config=True))
    config.check_create_argv(c, [flag, "x"])
    config.check_create_argv(c, [flag + "=x"])
    with pytest.raises(config.ConfigError):
        config.check_create_argv(c, [flag + "-suffix", "x"])


@pytest.mark.parametrize("ws", ["default", "Default", "DEFAULT", " default", "default ", "\tdefault\n"])
def test_workspace_default_variants_refused(ws: str) -> None:
    with pytest.raises(config.ConfigError):
        config.parse(mod(gateway__workspace=ws))


@pytest.mark.parametrize(("table", "key", "bad"), [
    ("gateway", "name", "-x"), ("gateway", "name", "a b"), ("gateway", "workspace", "a/b"),
    ("herdr", "pod", "--rm"), ("herdr", "namespace", "a;b"), ("herdr", "target", "-oProxyCommand=x"),
    ("providers", "inference", "-x"), ("providers", "inference", "a b"),
])
def test_identifiers_validated(table: str, key: str, bad: str) -> None:
    with pytest.raises(config.ConfigError):
        config.parse(mod(**{f"{table}__{key}": bad}))


def test_herdr_target_allows_user_at_host() -> None:
    assert config.parse(mod(herdr__target="user@host.example.invalid")).herdr_target == "user@host.example.invalid"


@pytest.mark.parametrize("img", ["registry.example.invalid:5000/agent@sha256:" + "a" * 64,
                                 "registry.example.invalid/agent:1.2@sha256:" + "b" * 64])
def test_digest_forms_accepted(img: str) -> None:
    assert config.parse(mod(images__agent=img)).agent_image == img


@pytest.mark.parametrize("url", [
    "git@github.com:a/b.git", "http://github.com/a/b", "ssh://github.com/a/b", "https://user:pw@github.com/a/b",
    "https://tok@github.com/a/b", "https://", "https:///a/b", "https://github.com/a b", "file:///x", "httpsx://a/b",
])
def test_repo_url_refused(url: str) -> None:
    with pytest.raises(config.ConfigError):
        config.parse(mod(repos__bad={"url": url}))


def test_load_and_missing(tmp_path: Path) -> None:
    p = tmp_path / "c.toml"
    p.write_text('[gateway]\nname = "gw"\nworkspace = "herdrnetes"\n')
    assert config.load(p).gateway_name == "gw"
    with pytest.raises(config.ConfigError):
        config.load(tmp_path / "nope.toml")
    p.write_text("not = [toml")
    with pytest.raises(config.ConfigError, match="TOML"):
        config.load(p)
