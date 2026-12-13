"""Status collector interface (workstream H implements; schema: platform/contract/status-schema.json)."""

from __future__ import annotations

from typing import Any

from .lifecycle import Context


def collect(ctx: Context) -> dict[str, Any]:
    raise NotImplementedError("hn status is implemented by workstream H")
