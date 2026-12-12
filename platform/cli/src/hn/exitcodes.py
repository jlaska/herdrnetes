"""Exit codes of `hn` (contract: platform/contract/exit-codes.md). 13 is never generated here."""

from __future__ import annotations

import re

OK = 0
ERROR = 1
USAGE = 2
GUARD = 3
AT_RISK = 4
UNKNOWN = 5
GATEWAY = 6
PARTIAL = 7


_CTRL = re.compile(r"[\x00-\x1f\x7f-\x9f]")


def sanitize(text: str) -> str:
    """Replace control characters (incl. newlines, ANSI escapes) in text that may come from a sandbox or the gateway."""
    return _CTRL.sub("?", text)


class HnError(Exception):
    """An expected refusal or failure: carries the exit code and the message shown to the operator."""

    def __init__(self, rc: int, message: str, leftovers: list[str] | None = None) -> None:
        super().__init__(message)
        self.leftovers = leftovers or []
        self.rc = rc
        self.message = message
