"""`hn sweep --dry-run`: read-only orphan report (#118). Never calls a mutating verb.

Reads: `openshell sandbox list`, `openshell provider list` and the Herdr session file (via cat). Flags a sandbox
carrying the platform prefix with no registration, a registration whose sandbox no longer exists, and a
platform-prefixed per-sandbox provider (`<sandbox>-g`) whose sandbox no longer exists. Unprefixed objects and the
shared inference provider are never reported. PVC-bearing objects are NOT checked: the gateway exposes no
volume listing and the operator client holds no Kubernetes credential (docs/runbooks/cli.md, Sweep).
"""

from __future__ import annotations

from dataclasses import dataclass

from . import exitcodes as rc
from .exitcodes import HnError
from .lifecycle import Context, _herdr, _os, out, out_json, sandbox_list
from .naming import is_scheme_name
from .openshell import ParseError, parse_provider_list

PVC_BREAK_GLASS = (
    "kubectl -n <sandbox-namespace> get pvc -o custom-columns=NAME:.metadata.name,OWNER:.metadata.ownerReferences[*].name"
)


@dataclass(frozen=True)
class Orphan:
    kind: str  # sandbox-without-registration | registration-without-sandbox | sandbox-error-phase | provider-without-sandbox
    name: str
    detail: str


@dataclass(frozen=True)
class Survey:
    orphans: list[Orphan]
    providers_unknown: str | None  # why the provider check could not be completed; None when it was


def _orphan_providers(ctx: Context, sandbox_names: set[str]) -> list[Orphan]:
    res = ctx.runner.run(_os(ctx.cfg, "provider", "list"), timeout=60)
    if res.rc != 0:
        raise ParseError(f"provider list failed (rc={res.rc}): {res.stderr.strip()[:200]}")
    pre = ctx.cfg.prefix + "-"
    found: list[Orphan] = []
    for p in parse_provider_list(res.stdout, res.stderr):
        if p.name == ctx.cfg.inference_provider or not p.name.startswith(pre) or not p.name.endswith("-g"):
            continue  # unprefixed, the shared inference provider, or not a per-sandbox git provider: never reported
        owner = p.name[: -len("-g")]
        if not is_scheme_name(owner):
            continue  # `hn delete` only removes `<name>-g` for scheme names; reporting others would be unactionable
        if owner not in sandbox_names:
            found.append(Orphan("provider-without-sandbox", p.name, f"per-sandbox git provider; sandbox {owner} no longer exists"))
    return found


def survey(ctx: Context) -> Survey:
    all_rows = sandbox_list(ctx)
    rows = [r for r in all_rows if r.name.startswith(ctx.cfg.prefix + "-")]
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
    unknown: str | None = None
    try:
        found.extend(_orphan_providers(ctx, {r.name for r in all_rows}))
    except ParseError as e:
        unknown = str(e)
    return Survey(found, unknown)


def find_orphans(ctx: Context) -> list[Orphan]:
    return survey(ctx).orphans


def sweep(ctx: Context, dry_run: bool, as_json: bool = False) -> int:
    if not dry_run:
        raise HnError(rc.USAGE, "hn sweep only supports --dry-run in the MVP; delete with `hn delete <name>`")
    s = survey(ctx)
    status = rc.OK if s.providers_unknown is None else rc.UNKNOWN
    if as_json:
        d: dict[str, object] = {"dry_run": True, "orphans": [o.__dict__ for o in s.orphans], "not_checked": ["pvcs"],
                                "pvc_break_glass": PVC_BREAK_GLASS}
        if s.providers_unknown is not None:
            d["unknown"] = {"providers": s.providers_unknown}
        out_json(d)
    else:
        for o in s.orphans:
            out(f"ORPHAN {o.kind} {o.name} ({o.detail})")
        if s.providers_unknown is not None:
            out(f"providers: unknown ({s.providers_unknown}); this is not 'no orphans'")
        out(f"sweep (dry run): {len(s.orphans)} orphan(s); nothing was changed; PVCs not checked (needs cluster read; "
            f"operator break-glass, read-only: {PVC_BREAK_GLASS})")
    return status
