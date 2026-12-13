"""Repository hydration and deletion-protection probe interface (workstream G implements).

Schema: platform/contract/probe-schema.json. `parse_probe` is the strict parser for the probe's
JSON output; `FakeRepo` is the test double E codes against. Everything fails closed: a field the
probe did not report is a ParseError, never a default.
"""

from __future__ import annotations

import json
import posixpath
from dataclasses import dataclass, field
from typing import Any

from ..errors import ParseError
from ..lifecycle import Context

PROBE_SCHEMA_VERSION = 1


@dataclass(frozen=True)
class RepoState:
    """One repository. Every safety field is required; `unpushed=None` means unknown (never clean).

    For a detached HEAD (`branch=None`) `unpushed` counts commits reachable from HEAD or any branch
    and from no remote-tracking ref, so a detached commit is unpushed work.
    """

    path: str
    dirty: bool
    untracked: int
    unpushed: int | None
    stash: int
    in_progress: bool
    has_remote: bool
    remote_verified: bool
    branch: str | None = None
    ignored: int = 0
    error: str | None = None

    @classmethod
    def pristine(cls, path: str, **kw: Any) -> RepoState:
        """Test constructor: a fully pushed, clean repo, with every field spelled out. Override with kwargs."""
        base: dict[str, Any] = {"dirty": False, "untracked": 0, "unpushed": 0, "stash": 0, "in_progress": False,
                                "has_remote": True, "remote_verified": False, "branch": "main"}
        base.update(kw)
        return cls(path, **base)

    @property
    def safe(self) -> bool:
        return (
            self.error is None
            and not self.dirty
            and self.untracked == 0
            and self.unpushed == 0  # None (unknown) is not 0
            and self.stash == 0
            and not self.in_progress
            and self.has_remote
        )


@dataclass(frozen=True)
class ProbeResult:
    schema_version: int
    complete: bool
    git_available: bool
    recorded_repos: tuple[str, ...]
    unmanaged_files: int
    repos: tuple[RepoState, ...]

    @classmethod
    def ok(cls, repos: tuple[RepoState, ...] = (), recorded_repos: tuple[str, ...] = ()) -> ProbeResult:
        """Test constructor: a complete probe with git available."""
        return cls(PROBE_SCHEMA_VERSION, True, True, recorded_repos, 0, repos)

    @property
    def clean(self) -> bool:
        """Deletion-protection decision for one probe (fails closed)."""
        found = {posixpath.normpath(r.path) for r in self.repos}
        return (
            self.schema_version == PROBE_SCHEMA_VERSION
            and self.complete is True
            and self.git_available is True
            and all(posixpath.normpath(p) in found for p in self.recorded_repos)
            and all(r.safe for r in self.repos)
        )


_TOP = {"schema_version", "complete", "git_available", "recorded_repos", "unmanaged_files", "repos"}
_REPO_REQUIRED = {"path", "branch", "dirty", "untracked", "ignored", "unpushed", "has_remote", "remote_verified",
                  "stash", "in_progress"}
_REPO_ALL = _REPO_REQUIRED | {"error"}


def _bool(d: dict[str, Any], k: str, where: str) -> bool:
    v = d[k]
    if type(v) is not bool:
        raise ParseError(f"probe: {where}{k} must be a boolean")
    return v


def _int(d: dict[str, Any], k: str, where: str, nullable: bool = False) -> int | None:
    v = d[k]
    if v is None and nullable:
        return None
    if type(v) is not int or v < 0:
        raise ParseError(f"probe: {where}{k} must be a non-negative integer")
    return v


def _str_or_none(d: dict[str, Any], k: str, where: str, nullable: bool) -> str | None:
    v = d.get(k)
    if v is None and nullable:
        return None
    if not isinstance(v, str) or not v:
        raise ParseError(f"probe: {where}{k} must be a non-empty string")
    return v


def _no_duplicates(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in pairs:
        if k in out:
            raise ParseError(f"probe: duplicate key {k!r}")
        out[k] = v
    return out


def _no_constant(name: str) -> Any:
    raise ParseError(f"probe: {name} is not valid JSON")


def parse_probe(text: str) -> ProbeResult:
    """THE strict parser for hn-probe output (schema: platform/contract/probe-schema.json). Duplicate keys,
    NaN/Infinity, missing/extra keys and mistyped values raise ParseError."""
    try:
        d = json.loads(text, object_pairs_hook=_no_duplicates, parse_constant=_no_constant)
    except json.JSONDecodeError as e:
        raise ParseError(f"probe: not JSON: {e}") from e
    if not isinstance(d, dict):
        raise ParseError("probe: expected a JSON object")
    if set(d) != _TOP:
        raise ParseError(f"probe: keys must be exactly {sorted(_TOP)}, got {sorted(d)}")
    if type(d["schema_version"]) is not int or d["schema_version"] != PROBE_SCHEMA_VERSION:
        raise ParseError(f"probe: schema_version must be {PROBE_SCHEMA_VERSION}")
    recorded = d["recorded_repos"]
    if not isinstance(recorded, list) or not all(isinstance(p, str) and p for p in recorded):
        raise ParseError("probe: recorded_repos must be a list of non-empty strings")
    raw_repos = d["repos"]
    if not isinstance(raw_repos, list):
        raise ParseError("probe: repos must be a list")
    repos: list[RepoState] = []
    for i, r in enumerate(raw_repos):
        where = f"repos[{i}]."
        if not isinstance(r, dict) or not _REPO_REQUIRED <= set(r) <= _REPO_ALL:
            raise ParseError(f"probe: {where[:-1]} must have keys {sorted(_REPO_REQUIRED)} (+ optional error)")
        unpushed = _int(r, "unpushed", where, nullable=True)
        err = r.get("error")
        if err is not None and not isinstance(err, str):
            raise ParseError(f"probe: {where}error must be a string or null")
        repos.append(RepoState(
            path=_str_or_none(r, "path", where, False) or "",
            dirty=_bool(r, "dirty", where),
            untracked=_int(r, "untracked", where) or 0,
            unpushed=unpushed,
            stash=_int(r, "stash", where) or 0,
            in_progress=_bool(r, "in_progress", where),
            has_remote=_bool(r, "has_remote", where),
            remote_verified=_bool(r, "remote_verified", where),
            branch=_str_or_none(r, "branch", where, True),
            ignored=_int(r, "ignored", where) or 0,
            error=err,
        ))
    return ProbeResult(
        schema_version=PROBE_SCHEMA_VERSION,
        complete=_bool(d, "complete", ""),
        git_available=_bool(d, "git_available", ""),
        recorded_repos=tuple(recorded),
        unmanaged_files=_int(d, "unmanaged_files", "") or 0,
        repos=tuple(repos),
    )


@dataclass
class FakeRepo:
    """In-memory stand-in: set `results[name]`; records hydrate calls."""

    results: dict[str, ProbeResult] = field(default_factory=dict)
    hydrated: list[tuple[str, str]] = field(default_factory=list)

    def hydrate(self, ctx: Context, name: str, alias: str, *, branch: str | None = None) -> None:
        self.hydrated.append((name, alias))

    def probe(self, ctx: Context, name: str) -> ProbeResult:
        return self.results[name]


from .client import (  # noqa: E402  (client imports the dataclasses above)
    HydrateError,
    ProbeUnknown,
    hydrate,
    probe,
    repo_hydrate_cmd,
    repo_status_cmd,
)

__all__ = [
    "PROBE_SCHEMA_VERSION", "FakeRepo", "HydrateError", "ProbeResult", "ProbeUnknown", "RepoState",
    "hydrate", "parse_probe", "probe", "repo_hydrate_cmd", "repo_status_cmd",
]
