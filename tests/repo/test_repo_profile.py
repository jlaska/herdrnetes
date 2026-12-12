"""Offline lint of platform/profiles/git-*.yaml (stdlib only): required keys, one endpoint, no secret material."""

from __future__ import annotations

import re
from pathlib import Path

import pytest

PROFILES = sorted((Path(__file__).resolve().parents[2] / "platform" / "profiles").glob("git-*.yaml"))


def test_profiles_exist() -> None:
    assert PROFILES


@pytest.mark.parametrize("path", PROFILES, ids=lambda p: p.name)
def test_profile_shape(path: Path) -> None:
    text = path.read_text()
    for key in ("id", "display_name", "category", "credentials", "endpoints", "binaries"):
        assert re.search(rf"^{key}:", text, re.M), key
    assert re.search(r"^# provenance:", text, re.M)
    assert re.findall(r"^\s+- host: (\S+)", text, re.M) == ["github.com"]
    assert re.search(r"port: 443", text) and "enforcement: enforce" in text
    assert "env_vars: [GIT_TOKEN]" in text
    assert not re.search(r"gh[pousr]_[A-Za-z0-9]{20,}|github_pat_", text)
    assert "value:" not in text  # a profile never carries a credential value
