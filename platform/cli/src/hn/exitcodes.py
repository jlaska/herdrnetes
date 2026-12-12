"""Exit codes of `hn` (contract: platform/contract/exit-codes.md). 13 is never generated here."""

from __future__ import annotations

OK = 0
ERROR = 1
USAGE = 2
GUARD = 3
AT_RISK = 4
UNKNOWN = 5
GATEWAY = 6
PARTIAL = 7


class HnError(Exception):
    """An expected refusal or failure: carries the exit code and the message shown to the operator."""

    def __init__(self, rc: int, message: str) -> None:
        super().__init__(message)
        self.rc = rc
        self.message = message
