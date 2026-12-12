"""Repository hydration and deletion-protection probe interface (workstream G implements).

Schema: platform/contract/probe-schema.json. `FakeRepo` is the test double E codes against.
"""

from __future__ import annotations

from dataclasses import dataclass, field

from ..lifecycle import Context

PROBE_SCHEMA_VERSION = 1


@dataclass(frozen=True)
class RepoState:
    path: str
    dirty: bool = False
    unpushed: int = 0
    stash: int = 0
    in_progress: bool = False
    untracked: int = 0
    ignored: int = 0
    branch: str | None = "main"
    has_remote: bool = True
    remote_verified: bool = False
    error: str | None = None


@dataclass(frozen=True)
class ProbeResult:
    schema_version: int = PROBE_SCHEMA_VERSION
    complete: bool = True
    git_available: bool = True
    recorded_repos: tuple[str, ...] = ()
    unmanaged_files: int = 0
    repos: tuple[RepoState, ...] = ()

    @property
    def clean(self) -> bool:
        """Deletion-protection decision for one probe: clean only if complete and every repo is safe."""
        return (
            self.schema_version == PROBE_SCHEMA_VERSION
            and self.complete
            and self.git_available
            and all(p in {r.path for r in self.repos} for p in self.recorded_repos)
            and all(
                r.error is None and not r.dirty and r.unpushed == 0 and r.stash == 0 and not r.in_progress
                and r.has_remote
                for r in self.repos
            )
        )


def hydrate(ctx: Context, name: str, alias: str) -> None:
    raise NotImplementedError("repo hydration is implemented by workstream G")


def probe(ctx: Context, name: str) -> ProbeResult:
    raise NotImplementedError("the deletion-protection probe client is implemented by workstream G")


@dataclass
class FakeRepo:
    """In-memory stand-in: set `results[name]`; records hydrate calls."""

    results: dict[str, ProbeResult] = field(default_factory=dict)
    hydrated: list[tuple[str, str]] = field(default_factory=list)

    def hydrate(self, ctx: Context, name: str, alias: str) -> None:
        self.hydrated.append((name, alias))

    def probe(self, ctx: Context, name: str) -> ProbeResult:
        return self.results[name]
