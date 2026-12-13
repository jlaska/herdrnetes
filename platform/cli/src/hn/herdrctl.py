"""Herdr session.json parsing. Registrations live in named workspaces, not only workspaces[0] (FIND-111)."""

from __future__ import annotations

import json
import re
import shlex
from dataclasses import dataclass
from typing import Any

from .config import Config
from .errors import ParseError
from .naming import is_valid_attach_name
from .runner import Result, Runner


@dataclass(frozen=True)
class Registration:
    workspace: str | None  # custom_name; None for the default workspace
    pane: str
    sandbox: str
    started_ms: int
    ref: str | None = None  # public pane id usable with the herdr CLI ("<workspace id>:p<n>"), when derivable


_MS = re.compile(r"[0-9]+", re.ASCII)


def _parse_one(pid: str, ar: object) -> tuple[str, int]:
    if not isinstance(ar, dict):
        raise ParseError(f"session.json: pane {pid}: agent_resume is not an object")
    argv = ar.get("argv")
    if (ar.get("source") != "herdrnetes-openshell" or not isinstance(argv, list) or len(argv) != 3
            or not all(isinstance(a, str) for a in argv) or argv[0] != "hn-attach"
            or _MS.fullmatch(argv[2]) is None or not is_valid_attach_name(argv[1])):
        raise ParseError(f"session.json: pane {pid}: unrecognised agent_resume")
    return argv[1], int(argv[2])


def parse_registrations(text: str) -> list[Registration]:
    try:
        d = json.loads(text)
    except json.JSONDecodeError as e:
        raise ParseError(f"session.json: not JSON: {e}") from e
    if not isinstance(d, dict) or not isinstance(d.get("workspaces"), list):
        raise ParseError("session.json: no workspaces list")
    out: list[Registration] = []
    for ws in d["workspaces"]:
        if not isinstance(ws, dict) or not isinstance(ws.get("tabs"), list):
            raise ParseError("session.json: workspace without tabs")
        wname = ws.get("custom_name")
        if wname is not None and not isinstance(wname, str):
            raise ParseError("session.json: workspace custom_name must be a string or null")
        for tab in ws["tabs"]:
            panes = tab.get("panes") if isinstance(tab, dict) else None
            if not isinstance(panes, dict):
                raise ParseError("session.json: tab without panes")
            for pid, pane in panes.items():
                if not isinstance(pane, dict):
                    raise ParseError(f"session.json: pane {pid} is not an object")
                if pane.get("agent_resume") is None:
                    continue
                sandbox, ms = _parse_one(pid, pane["agent_resume"])
                out.append(Registration(wname, pid, sandbox, ms, _ref(ws, pid)))
    return out


_ID_RE = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.:-]*")
_ATTACH_TEXT_RE = re.compile(r"hn-attach [a-z0-9-]{1,19} [0-9]{1,19}")
_SAFE_RE = re.compile(r"[A-Za-z0-9_./=@:+,-]+")


def valid_id(v: object) -> bool:
    return isinstance(v, str) and _ID_RE.fullmatch(v) is not None


def _ref(ws: dict[str, Any], pid: str) -> str | None:
    nums = ws.get("public_pane_numbers")
    num = nums.get(pid) if isinstance(nums, dict) else None
    ref = f"{ws.get('id')}:p{num}" if isinstance(num, int) else None
    return ref if ref and valid_id(ref) else None


@dataclass(frozen=True)
class Workspace:
    id: str | None
    name: str | None
    pane_refs: tuple[str, ...]


def parse_workspaces(text: str) -> list[Workspace]:
    """Every workspace with the public ids of its panes (used to find the per-alias workspace)."""
    try:
        d = json.loads(text)
    except json.JSONDecodeError as e:
        raise ParseError(f"session.json: not JSON: {e}") from e
    if not isinstance(d, dict) or not isinstance(d.get("workspaces"), list):
        raise ParseError("session.json: no workspaces list")
    out: list[Workspace] = []
    for ws in d["workspaces"]:
        if not isinstance(ws, dict):
            raise ParseError("session.json: workspace is not an object")
        nums = ws.get("public_pane_numbers")
        refs = tuple(sorted(r for k in (nums if isinstance(nums, dict) else {}) if (r := _ref(ws, k))))
        out.append(Workspace(ws.get("id") if valid_id(ws.get("id")) else None, ws.get("custom_name"), refs))
    return out


class HalfPane(ParseError):
    """A pane was created but a later step failed: the pane id is carried so the caller can list it for cleanup."""

    def __init__(self, pane: str, message: str) -> None:
        super().__init__(message)
        self.pane = pane


class Herdr:
    """Argv builder + thin client for the Herdr CLI, reached via `herdr.access` (remote: ssh, kubectl: exec).

    Every call is an argv list; nothing is run through a local shell. Over ssh the remote end joins the argv
    into a shell line, so every token is first checked against a strict allowlist and then shell-quoted.
    """

    def __init__(self, cfg: Config, runner: Runner) -> None:
        self.cfg, self.runner = cfg, runner
        if cfg.herdr_access == "kubectl":
            for what, v in (("herdr.pod", cfg.herdr_pod), ("herdr.namespace", cfg.herdr_namespace)):
                if v is not None and not re.fullmatch(r"[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?", v):
                    raise ParseError(f"{what} {v!r} is not a valid Kubernetes name")
        if cfg.herdr_access == "remote":
            t = cfg.herdr_target
            if not t or t.startswith("-") or not re.fullmatch(r"[A-Za-z0-9_.@:-]+", t):
                raise ParseError("herdr.target is missing or malformed (required for access = remote)")

    def _wrap(self, remote: list[str]) -> list[str]:
        c = self.cfg
        if c.herdr_access == "remote":
            assert c.herdr_target is not None
            for a in remote:
                if not _SAFE_RE.fullmatch(a) and not _ATTACH_TEXT_RE.fullmatch(a):
                    raise ParseError(f"refusing to send an unsafe token to herdr over ssh: {a!r}")
            return ["ssh", "-T", "-o", "BatchMode=yes", c.herdr_target, *[shlex.quote(a) for a in remote]]
        pre = ["kubectl"] + (["-n", c.herdr_namespace] if c.herdr_namespace else [])
        return [*pre, "exec", c.herdr_pod, "-c", "herdr", "--", *remote]

    def cli(self, *args: str) -> Result:
        return self.runner.run(self._wrap(["herdr", *args]), timeout=30)

    def read_session(self) -> str:
        res = self.runner.run(self._wrap(["cat", self.cfg.herdr_session_path]), timeout=30)
        if res.rc != 0:
            raise ParseError(f"cannot read the Herdr session file: rc={res.rc}: {res.stderr.strip()[:160]}")
        return res.stdout

    def registrations(self) -> list[Registration]:
        return parse_registrations(self.read_session())

    def workspaces(self) -> list[Workspace]:
        return parse_workspaces(self.read_session())

    def _pane_id(self, res: Result, path: tuple[str, ...]) -> str:
        if res.rc != 0:
            raise ParseError(f"herdr failed: rc={res.rc}: {res.stderr.strip()[:160]}")
        try:
            v: Any = json.loads(res.stdout)
            for k in path:
                v = v[k]
        except (json.JSONDecodeError, KeyError, TypeError) as e:
            raise ParseError("herdr: unexpected output shape (no pane id)") from e
        if not valid_id(v):
            raise ParseError("herdr: pane id has an unexpected form")
        assert isinstance(v, str)
        return v

    def open_pane(self, label: str, name: str, started_ms: int, existing: Workspace | None) -> str:
        """Open a pane running `hn-attach <name> <ms>`: split the alias workspace, or create it."""
        if not _SAFE_RE.fullmatch(label):
            raise ParseError(f"workspace label {label!r} has unsafe characters")
        if existing and existing.pane_refs:
            pane = self._pane_id(self.cli("pane", "split", existing.pane_refs[0], "--direction", "right", "--no-focus"),
                                 ("result", "pane", "pane_id"))
        else:
            pane = self._pane_id(self.cli("workspace", "create", "--label", label, "--no-focus"),
                                 ("result", "root_pane", "pane_id"))
        steps = (("rename", pane, name),  # pane label = sandbox name; the alias is the workspace title
                 ("send-text", pane, f"hn-attach {name} {int(started_ms)}"), ("send-keys", pane, "Enter"))
        for step in steps:
            r = self.cli("pane", *step)
            if r.rc != 0:
                raise HalfPane(pane, f"herdr pane {step[0]} failed: rc={r.rc}: {r.stderr.strip()[:160]}")
        return pane

    def close_pane(self, ref: str) -> None:
        r = self.cli("pane", "close", ref)
        if r.rc != 0:
            raise ParseError(f"herdr pane close failed: rc={r.rc}: {r.stderr.strip()[:160]}")
