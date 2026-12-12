"""`hn sweep --dry-run`: read-only orphan report (#118). Never calls a mutating verb.

Reads: `openshell sandbox list` and the Herdr session file (via cat). Flags a sandbox carrying the platform
prefix with no registration, and a registration whose sandbox no longer exists. Providers and PVC-bearing
objects are not checked: no verified list fixture exists for them (see docs/runbooks/cli.md).
"""

from __future__ import annotations

import json
from dataclasses import dataclass

from . import exitcodes as rc
from .exitcodes import HnError
from .lifecycle import Context, _herdr, out, sandbox_list
from .openshell import ParseError


@dataclass(frozen=True)
class Orphan:
    kind: str  # "sandbox-without-registration" | "registration-without-sandbox" | "sandbox-error-phase"
    name: str
    detail: str


def find_orphans(ctx: Context) -> list[Orphan]:
    rows = [r for r in sandbox_list(ctx) if r.name.startswith(ctx.cfg.prefix + "-")]
    herdr = _herdr(ctx)
    try:
        regs = herdr.registrations()
    except ParseError as e:
        raise HnError(rc.UNKNOWN, f"cannot read Herdr registrations (failing closed): {e}") from e
    registered = {r.sandbox for r in regs}
    names = {r.name for r in rows}
    found: list[Orphan] = []
    for r in rows:
        if r.name not in registered:
            found.append(Orphan("sandbox-without-registration", r.name, f"phase {r.phase or 'unknown'}"))
        if r.phase == "Error":
            found.append(Orphan("sandbox-error-phase", r.name, "workload lost; operator-recoverable only"))
    for g in regs:
        if g.sandbox not in names:
            found.append(Orphan("registration-without-sandbox", g.sandbox, f"pane {g.ref or g.pane}"))
    return found


def sweep(ctx: Context, dry_run: bool, as_json: bool = False) -> int:
    if not dry_run:
        raise HnError(rc.USAGE, "hn sweep only supports --dry-run in the MVP; delete with `hn delete <name>`")
    orphans = find_orphans(ctx)
    if as_json:
        out(json.dumps({"dry_run": True, "orphans": [o.__dict__ for o in orphans], "not_checked": ["providers", "pvcs"]}, indent=2))
    else:
        for o in orphans:
            out(f"ORPHAN {o.kind} {o.name} ({o.detail})")
        out(f"sweep (dry run): {len(orphans)} orphan(s); nothing was changed; providers and PVCs not checked")
    return rc.OK
