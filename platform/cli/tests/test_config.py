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


def test_forbidden_flag_needs_opt_in() -> None:
    with pytest.raises(config.ConfigError, match="allow_driver_config"):
        config.parse(mod(create__allowed_flags=["--name", "--upload"]))
    c = config.parse(mod(create__allowed_flags=["--name", "--upload"], create__allow_driver_config=True))
    assert "--upload" in c.allowed_flags


def test_create_argv_guard() -> None:
    c = config.parse(GOOD)
    config.check_create_argv(c, ["--workspace", "w", "--name", "n", "--", "--policy"])  # after -- is the command
    for bad in (["--policy", "x"], ["--upload=/etc"], ["--driver-config-foo", "1"]):
        with pytest.raises(config.ConfigError):
            config.check_create_argv(c, bad)


def test_https_repo_only() -> None:
    with pytest.raises(config.ConfigError, match="https"):
        config.parse(mod(repos__bad={"url": "git@github.com:a/b.git"}))


def test_load_and_missing(tmp_path: Path) -> None:
    p = tmp_path / "c.toml"
    p.write_text('[gateway]\nname = "gw"\nworkspace = "herdrnetes"\n')
    assert config.load(p).gateway_name == "gw"
    with pytest.raises(config.ConfigError):
        config.load(tmp_path / "nope.toml")
    p.write_text("not = [toml")
    with pytest.raises(config.ConfigError, match="TOML"):
        config.load(p)
