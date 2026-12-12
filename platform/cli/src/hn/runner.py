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
        try:
            p = subprocess.run(
                list(argv),
                input=stdin,
                capture_output=True,
                text=True,
                timeout=timeout if timeout is not None else DEFAULT_TIMEOUT_S,
                env=self._env if self._env is not None else os.environ.copy(),
                check=False,
            )
        except FileNotFoundError as e:
            return Result(127, "", f"{argv[0]}: {e.strerror}")
        except subprocess.TimeoutExpired:
            return Result(124, "", f"timeout after {timeout}s: {argv[0]}")
        return Result(p.returncode, p.stdout, p.stderr)


# Verbs that change state. Matches the stub's classification (tests/stubs/_stub.py).
_MUTATING_PAIRS = {
    ("sandbox", "create"), ("sandbox", "delete"), ("provider", "create"), ("provider", "delete"),
    ("provider", "update"), ("pane", "create"), ("pane", "close"), ("pane", "report-agent"),
    ("workspace", "create"), ("workspace", "close"),
}
_MUTATING_KUBECTL = {"apply", "create", "delete", "patch", "replace", "scale", "annotate", "label", "edit"}
_GLOBAL_WITH_VALUE = {"-g", "--gateway", "-n", "--namespace", "--workspace", "--context", "-w"}
_READONLY_EXEC = {"cat", "ls", "test", "stat", "find", "hn-probe", "head", "wc", "true"}
_READONLY_GIT = {"status", "rev-list", "for-each-ref", "ls-remote", "log", "rev-parse", "diff", "show", "branch",
                 "remote"}


def is_mutating(argv: Sequence[str]) -> bool:
    """Classify an argv as state-changing (conservative: unknown exec counts as mutating)."""
    if not argv:
        return False
    tool = os.path.basename(argv[0])
    words: list[str] = []
    i = 1
    while i < len(argv) and len(words) < 2 and argv[i] != "--":
        a = argv[i]
        if a in _GLOBAL_WITH_VALUE:
            i += 2
            continue
        if not a.startswith("-"):
            words.append(a)
        i += 1
    if tool == "kubectl":
        if words and words[0] in _MUTATING_KUBECTL:
            return True
        if words and words[0] != "exec":
            return False
    elif (len(words) == 2 and (words[0], words[1]) in _MUTATING_PAIRS):
        return True
    if "exec" in words:
        cmd = list(argv[list(argv).index("--") + 1:]) if "--" in argv else []
        if not cmd:
            return True
        if cmd[0] == "git":
            sub = cmd[1] if len(cmd) > 1 else ""
            if sub == "stash" and cmd[2:3] == ["list"]:
                return False
            return sub not in _READONLY_GIT
        return os.path.basename(cmd[0]) not in _READONLY_EXEC
    return False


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
        env = {k: v for k, v in os.environ.items() if k in ("PATH", "HOME", "LANG")}
        env.update({"HN_STUB_FIXTURES": fixtures_dir, "HN_STUB_SCENARIO": scenario, "HN_STUB_SCENARIOS": scenarios})
        if log:
            env["HN_STUB_LOG"] = log
        self._stubs = stubs_dir
        self._real = SubprocessRunner(env)

    def run(self, argv: Sequence[str], *, timeout: float | None = None, stdin: str | None = None) -> Result:
        self.calls.append(tuple(argv))
        mapped = [os.path.join(self._stubs, os.path.basename(argv[0])), *argv[1:]]
        return self._real.run(mapped, timeout=timeout, stdin=stdin)
