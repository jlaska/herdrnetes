"""The only subprocess seam: argv list in, (rc, stdout, stderr) out.

Every module that talks to openshell, kubectl or herdr takes a Runner as a parameter, so tests
inject a RecordingRunner or FixtureRunner and assert exact argv lists and mutating-call counts.
"""

from __future__ import annotations

import os
import subprocess
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass, field
from typing import Protocol

from .gitenv import git_env
from .mutation import is_mutating as _is_mutating

DEFAULT_TIMEOUT_S = 120.0


@dataclass(frozen=True)
class Result:
    rc: int
    stdout: str
    stderr: str


class Runner(Protocol):
    def run(self, argv: Sequence[str], *, timeout: float | None = None, stdin: str | None = None) -> Result: ...


class SubprocessRunner:
    """Real runner. Never uses a shell; argv is passed as a list."""

    def __init__(self, env: Mapping[str, str] | None = None) -> None:
        self._env = dict(env) if env is not None else None

    def run(self, argv: Sequence[str], *, timeout: float | None = None, stdin: str | None = None) -> Result:
        effective = timeout if timeout is not None else DEFAULT_TIMEOUT_S
        try:
            p = subprocess.run(
                list(argv),
                input=stdin,
                stdin=subprocess.DEVNULL if stdin is None else None,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=effective,
                env=self._env if self._env is not None else os.environ.copy(),
                check=False,
            )
        except FileNotFoundError as e:
            return Result(127, "", f"{argv[0]}: {e.strerror}")
        except subprocess.TimeoutExpired:
            return Result(124, "", f"timeout after {effective}s: {argv[0]}")
        except OSError as e:  # PermissionError, exec format error, ...
            return Result(126, "", f"{argv[0]}: {e.strerror or e}")
        return Result(p.returncode, p.stdout, p.stderr)


def is_mutating(argv: Sequence[str]) -> bool:
    """Allowlist classifier shared with the replay stubs: only known read verbs are non-mutating."""
    return _is_mutating(argv)


@dataclass
class RecordingRunner:
    """Test runner: records every call, answers from a handler (default: rc 0, empty)."""

    handler: Callable[[Sequence[str]], Result] | None = None
    calls: list[tuple[str, ...]] = field(default_factory=list)

    def run(self, argv: Sequence[str], *, timeout: float | None = None, stdin: str | None = None) -> Result:
        self.calls.append(tuple(argv))
        return self.handler(argv) if self.handler else Result(0, "", "")

    @property
    def mutating_calls(self) -> list[tuple[str, ...]]:
        return [c for c in self.calls if is_mutating(c)]

    @property
    def mutating_count(self) -> int:
        return len(self.mutating_calls)


class FixtureRunner(RecordingRunner):
    """RecordingRunner whose answers come from the replay stubs in tests/stubs.

    argv[0] is mapped to <stubs_dir>/<basename>, run with HN_STUB_* set, so the stub's own
    refusal of unknown argv (rc 97) applies.
    """

    def __init__(self, stubs_dir: str, fixtures_dir: str, scenario: str = "default",
                 scenarios: str = "", log: str | None = None) -> None:
        super().__init__()
        env = git_env({k: v for k, v in os.environ.items() if k in ("PATH", "LANG")}, home="")
        env.update({"HN_STUB_FIXTURES": fixtures_dir, "HN_STUB_SCENARIO": scenario, "HN_STUB_SCENARIOS": scenarios})
        if log:
            env["HN_STUB_LOG"] = log
        self._stubs = stubs_dir
        self._real = SubprocessRunner(env)

    def run(self, argv: Sequence[str], *, timeout: float | None = None, stdin: str | None = None) -> Result:
        self.calls.append(tuple(argv))
        mapped = [os.path.join(self._stubs, os.path.basename(argv[0])), *argv[1:]]
        return self._real.run(mapped, timeout=timeout, stdin=stdin)
