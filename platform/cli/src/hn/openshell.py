"""Parsers for OpenShell CLI output, each backed by a live-shape fixture and a negative control (#113)."""

from __future__ import annotations

import json
import re
from dataclasses import dataclass

from .errors import ParseError
from .naming import ATTACH_RE
from .runner import Result

__all__ = ["ParseError"]  # re-exported: the historical import location


@dataclass(frozen=True)
class SandboxInfo:
    """Only phase, exit_code and main_process_started_at_ms are live-proven keys; name may be absent.

    `main_process_started_at_ms` is None (unknown) while the sandbox is not Ready; for a Ready
    sandbox it is required.
    """

    name: str | None
    phase: str
    exit_code: int | None
    main_process_started_at_ms: int | None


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
class ProviderRow:
    name: str
    type: str
    credential_keys: int
    config_keys: int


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
    if not isinstance(phase, str) or not phase:
        raise ParseError("sandbox get: missing phase")
    if name is not None and not isinstance(name, str):
        raise ParseError("sandbox get: name must be a string")
    if ms is None:
        if phase == "Ready":
            raise ParseError("sandbox get: a Ready sandbox must report main_process_started_at_ms")
    elif type(ms) is not int:
        raise ParseError("sandbox get: main_process_started_at_ms must be an integer")
    if code is not None and type(code) is not int:
        raise ParseError("sandbox get: exit_code must be an integer or null")
    return SandboxInfo(name, phase, code, ms)


KNOWN_PHASES = frozenset({"Ready", "Provisioning", "Pending", "Error", "Terminating", "Deleting", "Unknown", "Starting"})
_NAME_ANY = re.compile(r"[a-z0-9]([a-z0-9-]*[a-z0-9])?")
_PHASE_ANY = re.compile(r"[A-Z][A-Za-z]*")


NO_SANDBOXES = "No sandboxes found."  # OpenShell v0.1.10 run.rs sandbox_list (~L2918), exact single line


def parse_sandbox_list(text: str, stderr: str = "") -> list[SandboxRow]:
    """A `NAME PHASE` table (header required unless every row is `<hn name> <known phase>`), or no output.

    Exactly the single line `No sandboxes found.` is an empty listing. Any other line (Error:, Warning:, free
    text) is rejected: a listing that cannot be recognised as a table must not be read as "no sandboxes". A
    `Next page token` line on stderr (OpenShell prints it when more than one page exists) means the listing is
    incomplete and is refused, so a present sandbox can never look absent.
    """
    if "Next page token" in stderr:
        raise ParseError("sandbox list: more than one page (incomplete listing)")
    lines = [ln.split() for ln in text.splitlines() if ln.strip()]
    if len(lines) == 1 and " ".join(lines[0]) == NO_SANDBOXES:
        return []
    header = bool(lines) and lines[0][:2] == ["NAME", "PHASE"]
    if header:
        lines = lines[1:]
    rows: list[SandboxRow] = []
    for f in lines:
        if len(f) < 2:
            raise ParseError(f"sandbox list: unexpected line {' '.join(f)!r}")
        name, phase = f[0], f[1]
        if header:
            ok = _NAME_ANY.fullmatch(name) is not None and _PHASE_ANY.fullmatch(phase) is not None
        else:
            ok = len(f) == 2 and ATTACH_RE.fullmatch(name) is not None and phase in KNOWN_PHASES
        if not ok:
            raise ParseError(f"sandbox list: unexpected line {' '.join(f)!r}")
        rows.append(SandboxRow(name, phase))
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


_PROVIDER_HEADER = ["NAME", "TYPE", "CREDENTIAL_KEYS", "CONFIG_KEYS"]
NO_PROVIDERS = "No providers found."


def parse_provider_list(text: str, stderr: str = "") -> list[ProviderRow]:
    """`openshell provider list` (table form; SOURCE-DERIVED from OpenShell v0.1.10 `provider_list`, not live-captured).

    Header `NAME TYPE CREDENTIAL_KEYS CONFIG_KEYS` plus rows `<name> <type> <int> <int>`, or the single line
    `No providers found.`. A `Next page token:` line on stderr means the listing is incomplete (100 per page);
    that is refused, never read as the whole set. Anything else is a ParseError, so an unrecognised listing can
    never be read as "no providers".
    """
    if "Next page token" in stderr:
        raise ParseError("provider list: more than one page (incomplete listing)")
    lines = [ln.split() for ln in text.splitlines() if ln.strip()]
    if len(lines) == 1 and " ".join(lines[0]) == NO_PROVIDERS:
        return []
    if not lines or lines[0] != _PROVIDER_HEADER:
        raise ParseError("provider list: neither the 4-column header nor 'No providers found.'")
    out: list[ProviderRow] = []
    for f in lines[1:]:
        if len(f) != 4 or not _NAME_ANY.fullmatch(f[0]) or not f[2].isdigit() or not f[3].isdigit():
            raise ParseError(f"provider list: unexpected line {' '.join(f)!r}")
        out.append(ProviderRow(f[0], f[1], int(f[2]), int(f[3])))
    if not out:
        raise ParseError("provider list: header with no rows (the CLI prints 'No providers found.' instead)")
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
