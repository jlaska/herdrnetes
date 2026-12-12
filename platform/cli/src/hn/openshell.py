"""Parsers for OpenShell CLI output, each backed by a live-shape fixture and a negative control (#113)."""

from __future__ import annotations

import json
import re
from dataclasses import dataclass

from .runner import Result


class ParseError(ValueError):
    """Output did not have the expected live shape; callers treat this as 'unknown' and fail closed."""


@dataclass(frozen=True)
class SandboxInfo:
    name: str
    phase: str
    exit_code: int | None
    main_process_started_at_ms: int


@dataclass(frozen=True)
class SandboxRow:
    name: str
    phase: str | None


@dataclass(frozen=True)
class ProfileRow:
    name: str
    type: str
    category: str
    source: str
    scope: str


@dataclass(frozen=True)
class NameLimitError:
    length: int
    limit: int


_PROFILE_HEADER = ["NAME", "TYPE", "CATEGORY", "SOURCE", "SCOPE"]
NO_PROFILES = "No profiles found."


def parse_sandbox_get(text: str) -> SandboxInfo:
    try:
        d = json.loads(text)
    except json.JSONDecodeError as e:
        raise ParseError(f"sandbox get: not JSON: {e}") from e
    if not isinstance(d, dict):
        raise ParseError("sandbox get: expected a JSON object")
    name, phase, ms, code = d.get("name"), d.get("phase"), d.get("main_process_started_at_ms"), d.get("exit_code")
    if not isinstance(name, str) or not isinstance(phase, str) or not phase:
        raise ParseError("sandbox get: missing name/phase")
    if not isinstance(ms, int) or isinstance(ms, bool):
        raise ParseError("sandbox get: main_process_started_at_ms missing or not an integer")
    if code is not None and (not isinstance(code, int) or isinstance(code, bool)):
        raise ParseError("sandbox get: exit_code must be an integer or null")
    return SandboxInfo(name, phase, code, ms)


def parse_sandbox_list(text: str) -> list[SandboxRow]:
    """Optional `NAME [PHASE]` header, then one row per sandbox, first field the name."""
    rows: list[SandboxRow] = []
    lines = [ln.split() for ln in text.splitlines() if ln.strip()]
    if lines and lines[0][0] == "NAME":
        lines = lines[1:]
    for f in lines:
        if f[0].lower().startswith(("error", "warning")) or not re.fullmatch(r"[a-z0-9][a-z0-9-]*", f[0]):
            raise ParseError(f"sandbox list: unexpected line {' '.join(f)!r}")
        rows.append(SandboxRow(f[0], f[1] if len(f) > 1 else None))
    return rows


def parse_profile_list(text: str) -> list[ProfileRow]:
    """Header + rows when non-empty; the single line `No profiles found.` when empty (FIND-114)."""
    lines = [ln.split() for ln in text.splitlines() if ln.strip()]
    if len(lines) == 1 and " ".join(lines[0]) == NO_PROFILES:
        return []
    if not lines or lines[0] != _PROFILE_HEADER:
        raise ParseError("profile list: neither the 5-column header nor 'No profiles found.'")
    out: list[ProfileRow] = []
    for f in lines[1:]:
        if len(f) != 5:
            raise ParseError(f"profile list: expected 5 columns, got {len(f)}")
        out.append(ProfileRow(*f))
    if not out:
        raise ParseError("profile list: header with no rows (the CLI prints 'No profiles found.' instead)")
    return out


_NAME_LIMIT_RE = re.compile(r"name exceeds\s+(?:│\s*)?maximum length \((\d+) > (\d+)\)")


def parse_name_limit_error(stderr: str) -> NameLimitError:
    """The gateway's refusal of a too-long sandbox name; the CLI wraps it onto two lines (FIND-107)."""
    m = _NAME_LIMIT_RE.search(stderr)
    if not m or "Client specified an invalid argument" not in stderr:
        raise ParseError("not a name-limit error")
    return NameLimitError(int(m.group(1)), int(m.group(2)))


def checked(res: Result, what: str) -> str:
    """stdout of a successful call; anything else is an error (never parse a failed call)."""
    if res.rc != 0:
        raise ParseError(f"{what}: rc={res.rc}: {res.stderr.strip()[:200]}")
    return res.stdout
