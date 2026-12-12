"""Herdr session.json parsing. Registrations live in named workspaces, not only workspaces[0] (FIND-111)."""

from __future__ import annotations

import json
import re
from dataclasses import dataclass

from .errors import ParseError
from .naming import is_valid_attach_name


@dataclass(frozen=True)
class Registration:
    workspace: str | None  # custom_name; None for the default workspace
    pane: str
    sandbox: str
    started_ms: int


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
                out.append(Registration(wname, pid, sandbox, ms))
    return out
