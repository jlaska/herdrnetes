"""Herdr session.json parsing. Registrations live in named workspaces, not only workspaces[0] (FIND-111)."""

from __future__ import annotations

import json
from dataclasses import dataclass

from .openshell import ParseError


@dataclass(frozen=True)
class Registration:
    workspace: str | None  # custom_name; None for the default workspace
    pane: str
    sandbox: str
    started_ms: int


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
        for tab in ws["tabs"]:
            panes = tab.get("panes") if isinstance(tab, dict) else None
            if not isinstance(panes, dict):
                raise ParseError("session.json: tab without panes")
            for pid, pane in panes.items():
                ar = pane.get("agent_resume") if isinstance(pane, dict) else None
                if not ar:
                    continue
                argv = ar.get("argv")
                if (ar.get("source") != "herdrnetes-openshell" or not isinstance(argv, list) or len(argv) != 3
                        or argv[0] != "hn-attach" or not str(argv[2]).isdigit()):
                    raise ParseError(f"session.json: pane {pid}: unrecognised agent_resume")
                out.append(Registration(ws.get("custom_name"), pid, str(argv[1]), int(argv[2])))
    return out
