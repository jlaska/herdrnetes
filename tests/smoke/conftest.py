"""Smoke suite pytest wiring. Live tests never run by default: they need HN_SMOKE_MODE=live."""
from __future__ import annotations

import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))


def pytest_configure(config: pytest.Config) -> None:
    config.addinivalue_line("markers", "live: needs a real deployment and an owner authorization record; never default")


def pytest_collection_modifyitems(config: pytest.Config, items: list[pytest.Item]) -> None:
    import os
    if os.environ.get("HN_SMOKE_MODE") == "live":
        return
    skip = pytest.mark.skip(reason="live smoke runs only with HN_SMOKE_MODE=live plus HN_SMOKE_LIVE_AUTHORIZATION")
    for item in items:
        if "live" in item.keywords:
            item.add_marker(skip)
