"""Shared exception types."""

from __future__ import annotations


class ParseError(ValueError):
    """Output did not have the expected live shape; callers treat this as 'unknown' and fail closed."""
