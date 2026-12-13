"""`hn status` (#114, #16): per-sandbox health joined across the gateway, Herdr and the work probe.

Schema: platform/contract/status-schema.json. Interface for workstream E:

    from hn.status import run_status
    # in the argparse wiring for the `status` subcommand (add --json as a store_true flag):
    return run_status(ctx, json=ns.json)          # returns the process exit code

Read-only: every call goes through ctx.runner and none is mutating (tests assert zero).
Fails closed: anything that cannot be determined is a named problem and an unhealthy row.
"""

from __future__ import annotations

import json as _json
import re
import sys
from dataclasses import dataclass, field
from types import ModuleType
from typing import Any, TextIO

from . import repo as _repo_module
from .herdrctl import Herdr, Registration, parse_registrations
from .lifecycle import Context
from .naming import is_valid_attach_name
from .openshell import ParseError, SandboxInfo, checked, parse_sandbox_get, parse_sandbox_list
from .runner import Result

SCHEMA_VERSION = 1
EXIT_OK = 0
EXIT_UNKNOWN = 5  # state could not be determined (Herdr/pod unreadable)
EXIT_GATEWAY = 6  # sandbox list/get failed
EXIT_UNHEALTHY = 8  # at least one named row is unhealthy; 7 is the contract's partial-failure code, not reused

# ASSUMPTION (needs owner-of-image/E confirmation): where the Herdr pod keeps these files.
# Overridable per call via StatusPaths so a different image layout needs no code change.
HERDR_SESSION_PATH = "/home/herdr/.config/herdr/session.json"
HERDR_SERVER_LOG_PATH = "/home/herdr/.config/herdr/herdr-server.log"
ATTACH_STATE_DIR = "/run/hn-attach"  # tmpfs of the Herdr pod (design section 0)

ATTACH_RC_MEANING = {10: "terminal: main process exited", 11: "identity differs from registration",
                     12: "retries exhausted", 13: "auth_failed"}
# Herdr `persist.restore` outcomes (src/persist/io.rs, v0.9.5) that mean state was NOT restored.
RESTORE_BAD = ("read_error", "unsupported_version", "parse_error")
# NOT source-verified: the log line layout is assumed from the tracing fields in src/persist/io.rs.
_RESTORE_RE = re.compile(r'event="?persist\.restore"?.*?outcome="?([a-z_]+)"?')


def parse_pane_list(text: str) -> list[tuple[str | None, str | None]]:
    """(label, restore_error) per pane of a `herdr pane list` response.

    Verified against herdrdev/herdr v0.9.5 (2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01): `restore_error` is a field of the
    API `PaneInfo` (src/api/schema/panes.rs:460), set when a pane's saved directory or shell could not be restored
    (src/persist/restore.rs:443-450; src/app/agent_resume.rs:260,291) and copied into PaneInfo at src/app/creation.rs:352.
    It is runtime terminal state: `PaneSnapshot` (src/persist/snapshot.rs:100-113) has no such field, so it is NOT in
    session.json and only the live pane list can show it. The list is `PaneList { panes: Vec<PaneInfo> }`
    (src/api/schema/response.rs:120). NOT live-verified: the CLI's JSON envelope (`result.panes`, assumed to match the
    `result.pane` shape that Herdr.open_pane already reads) and that `label` holds the `hn create` pane label.
    """
    try:
        d = _json.loads(text)
        panes = d["result"]["panes"]
        if not isinstance(panes, list):
            raise TypeError("panes is not a list")
        out: list[tuple[str | None, str | None]] = []
        for p in panes:
            lab, err = p.get("label"), p.get("restore_error")
            if (lab is not None and not isinstance(lab, str)) or (err is not None and not isinstance(err, str)):
                raise TypeError("label/restore_error must be strings")
            out.append((lab, err or None))
        return out
    except (ValueError, KeyError, TypeError, AttributeError) as e:
        raise ParseError(f"herdr pane list: unexpected output shape: {e}") from e


class Problem(str):
    """A problem line that carries its class explicitly. `unknown=False` marks a determined problem whose text embeds
    Herdr-supplied strings (pane label, restore_error reason): its words never steer the exit code."""

    unknown: bool | None = None

    def __new__(cls, text: str, unknown: bool | None = None) -> Problem:
        o = super().__new__(cls, text)
        o.unknown = unknown
        return o

    def prefixed(self, prefix: str) -> Problem:
        return Problem(prefix + str(self), self.unknown)


def _pre(p: str, prefix: str) -> str:
    return p.prefixed(prefix) if isinstance(p, Problem) else prefix + p


@dataclass(frozen=True)
class StatusPaths:
    session: str = HERDR_SESSION_PATH
    server_log: str = HERDR_SERVER_LOG_PATH
    attach_state_dir: str = ATTACH_STATE_DIR


class GatewayError(RuntimeError):
    """sandbox list/get could not be read (exit 6)."""


@dataclass
class HerdrState:
    """Herdr pod/StatefulSet readiness and restore state, reported outside the readiness probe (#16)."""

    pod_ready: bool | None = None
    statefulset_ready: bool | None = None
    restart_count: int | None = None
    image_digest: str | None = None
    rollout_in_progress: bool | None = None
    session_readable: bool = False
    restore_outcome: str | None = None  # last `persist.restore` outcome in the server log, if readable
    # Live panes from `herdr pane list` as (label, restore_error); None when the list was not readable.
    live_panes: list[tuple[str | None, str | None]] | None = None
    problems: list[str] = field(default_factory=list)

    @property
    def healthy(self) -> bool:
        return not self.problems


# ---------------------------------------------------------------- Herdr access


def _herdr_exec(ctx: Context, argv: list[str]) -> Any:
    cfg = ctx.cfg
    if cfg.herdr_access == "remote":
        if not cfg.herdr_target:
            raise GatewayError("herdr.target is required for herdr.access = remote")
        try:
            wrapped = Herdr(cfg, ctx.runner)._wrap(argv)
        except ParseError as e:  # unsafe token: nothing runs; reported as a status problem, not a traceback
            return Result(2, "", f"refused unsafe herdr argument: {e}")
        return ctx.runner.run(wrapped)
    base = ["kubectl"] + (["-n", cfg.herdr_namespace] if cfg.herdr_namespace else [])
    return ctx.runner.run([*base, "exec", cfg.herdr_pod, "-c", "herdr", "--", *argv])


def _kubectl_json(ctx: Context, kind: str, name: str) -> dict[str, Any]:
    ns = ["-n", ctx.cfg.herdr_namespace] if ctx.cfg.herdr_namespace else []
    res = ctx.runner.run(["kubectl", *ns, "get", kind, name, "-o", "json"])
    d = _json.loads(checked(res, f"kubectl get {kind}"))
    if not isinstance(d, dict):
        raise ParseError(f"kubectl get {kind}: expected an object")
    return d


def _digest(image_id: str | None) -> str | None:
    m = re.search(r"sha256:[0-9a-f]{64}", image_id or "")
    return m.group(0) if m else None


def herdr_state(ctx: Context, paths: StatusPaths = StatusPaths()) -> tuple[HerdrState, list[Registration] | None, str]:
    """Pod/StatefulSet readiness, restore state and registrations. Never raises; unknowns become problems."""
    st = HerdrState()
    regs: list[Registration] | None = None
    raw_session = ""
    # 1. pod + StatefulSet readiness (kubectl). In remote mode kubectl may be absent: informational then.
    strict = ctx.cfg.herdr_access == "kubectl"
    try:
        pod = _kubectl_json(ctx, "pod", ctx.cfg.herdr_pod)
        sts = _kubectl_json(ctx, "statefulset", ctx.cfg.herdr_pod.rsplit("-", 1)[0])
        cs = pod.get("status", {}).get("containerStatuses") or []
        st.pod_ready = bool(cs) and all(c.get("ready") is True for c in cs) and pod["status"].get("phase") == "Running"
        st.restart_count = sum(int(c.get("restartCount", 0)) for c in cs)
        st.image_digest = _digest(cs[0].get("imageID")) if cs else None
        spec_n, ready_n = sts.get("spec", {}).get("replicas", 1), sts.get("status", {}).get("readyReplicas", 0)
        st.statefulset_ready = ready_n == spec_n
        stt = sts.get("status", {})
        st.rollout_in_progress = stt.get("currentRevision") != stt.get("updateRevision")
        if not st.pod_ready:
            st.problems.append("herdr pod not ready")
        if not st.statefulset_ready:
            st.problems.append("herdr StatefulSet not fully ready")
        if st.rollout_in_progress:
            st.problems.append("herdr StatefulSet rollout in progress")
    except (ParseError, ValueError, KeyError, TypeError, AttributeError, GatewayError) as e:
        if strict:
            st.problems.append(f"herdr pod/StatefulSet state unknown: {e}")
    # 2. registrations from session.json across ALL workspaces (FIND-111)
    res = _herdr_exec(ctx, ["cat", paths.session])
    if res.rc != 0:
        st.problems.append(f"herdr session.json unreadable (rc {res.rc}): {res.stderr.strip()[:120]}")
    else:
        raw_session = res.stdout
        try:
            regs = parse_registrations(raw_session)
            st.session_readable = True
        except ParseError as e:
            st.problems.append(f"herdr session.json unparseable: {e}")
    # 3. restore outcome in the server log (outside the readiness probe). A bounded `tail -n` is allowed by the
    # classifier (mutation.py), but the log is read with `cat` and bounded here (last 2000 lines) to keep one read path.
    log = _herdr_exec(ctx, ["cat", paths.server_log])
    if log.rc == 0:
        outcomes = _RESTORE_RE.findall("\n".join(log.stdout.splitlines()[-2000:]))
        st.restore_outcome = outcomes[-1] if outcomes else None
        if st.restore_outcome in RESTORE_BAD:
            st.problems.append(f"herdr restore outcome {st.restore_outcome}: layouts/agents were not restored")
    # 4. live panes (#16; decision: the result goes to `hn status` output, not to an alert). `herdr pane list` is a
    # read verb in the mutation classifier. restore_error is runtime state and is not in session.json (see parse_pane_list).
    pl = _herdr_exec(ctx, ["herdr", "pane", "list"])
    if pl.rc != 0:
        st.problems.append(f"herdr pane list unreadable (rc {pl.rc}): restore state unknown (a refused or failed read is never healthy)")
    else:
        try:
            st.live_panes = parse_pane_list(pl.stdout)
        except ParseError as e:
            st.problems.append(f"herdr pane list unparseable: {e}")
    for label, err in st.live_panes or []:
        if err and not (label and is_valid_attach_name(label)):  # labelled panes name their sandbox row instead
            st.problems.append(Problem(f"pane {(label or '(unlabelled)')[:40]} restore_error: {err[:120]}", unknown=False))
    return st, regs, raw_session


def _pane_labels(raw_session: str) -> list[str | None]:
    """Pane `label` of every pane carrying an agent_resume, in the same order as parse_registrations."""
    out: list[str | None] = []
    for ws in _json.loads(raw_session)["workspaces"]:
        for tab in ws["tabs"]:
            for pane in tab["panes"].values():
                if isinstance(pane, dict) and pane.get("agent_resume"):
                    lab = pane.get("label")
                    out.append(lab if isinstance(lab, str) else None)
    return out


# ---------------------------------------------------------------- attach state


def _attach_state(ctx: Context, name: str, paths: StatusPaths) -> tuple[int | None, bool | None, str | None]:
    """(last_rc, input_ready, problem) from <attach_state_dir>/<name>.json written by hn-attach.

    PROPOSED CONTRACT with E: {"last_rc": int|null, "input_ready": bool|null}. A missing file is
    'not recorded' (None), a malformed one is a problem.
    """
    res = _herdr_exec(ctx, ["cat", f"{paths.attach_state_dir}/{name}.json"])
    if res.rc != 0:
        return None, None, None
    try:
        d = _json.loads(res.stdout)
        rc, ready = d.get("last_rc"), d.get("input_ready")
        if (rc is not None and (not isinstance(rc, int) or isinstance(rc, bool))) or (
                ready is not None and not isinstance(ready, bool)):
            raise ValueError("wrong field types")
        return rc, ready, None
    except (ValueError, AttributeError) as e:
        return None, None, f"hn-attach state file malformed: {e}"


# ---------------------------------------------------------------- collection


def _work_state(repo: Any, ctx: Context, name: str) -> tuple[bool | None, int | None, str | None]:
    try:
        p = repo.probe(ctx, name)
    except Exception as e:  # noqa: BLE001 - any probe failure is "unknown" (fail closed)
        return None, None, f"work state unknown: {type(e).__name__}: {e}"
    if not p.complete or not p.git_available:
        return None, None, "work state unknown: probe incomplete"
    dirty = any(r.dirty or r.untracked or r.stash or r.in_progress or r.error for r in p.repos)
    if any(r.unpushed is None for r in p.repos):  # an unknown count is never reported as zero
        return dirty, None, "work state unknown: unpushed commit count unavailable"
    unpushed = sum(max(r.unpushed or 0, 0 if r.has_remote else 1) for r in p.repos)
    err = next((r.error for r in p.repos if r.error), None)
    return dirty, unpushed, (f"work state unknown: repo error {err}" if err else None)


def collect(ctx: Context, *, repo: ModuleType | Any | None = None, paths: StatusPaths = StatusPaths()) -> dict[str, Any]:
    """Wave 0 interface: the status document (valid against status-schema.json)."""
    return _collect(ctx, repo, paths)[0]


def _collect(ctx: Context, repo: Any, paths: StatusPaths) -> tuple[dict[str, Any], HerdrState]:
    repo = repo if repo is not None else _repo_module
    cfg, run = ctx.cfg, ctx.runner
    base = ["openshell", "-g", cfg.gateway_name]
    try:
        listed = parse_sandbox_list(checked(run.run([*base, "sandbox", "list", "--workspace", cfg.workspace]),
                                            "sandbox list"))
    except ParseError as e:
        raise GatewayError(str(e)) from e
    names = [r.name for r in listed if is_valid_attach_name(r.name)]
    infos: dict[str, SandboxInfo | str] = {}
    for n in names:
        try:
            got = parse_sandbox_get(checked(
                run.run([*base, "sandbox", "get", "--workspace", cfg.workspace, "-o", "json", n]), f"sandbox get {n}"))
            infos[n] = got if got.name == n else f"sandbox get returned name {got.name!r}"
        except ParseError as e:
            infos[n] = str(e)

    hs, regs, raw = herdr_state(ctx, paths)
    labels: list[str | None] = []
    if regs is not None:
        try:
            labels = _pane_labels(raw)
        except (ValueError, KeyError, TypeError):
            labels = []
        if len(labels) != len(regs):
            labels = [None] * len(regs)

    by_name: dict[str, list[Registration]] = {}
    for r in regs or []:
        by_name.setdefault(r.sandbox, []).append(r)
    started = {n: i.main_process_started_at_ms for n, i in infos.items() if isinstance(i, SandboxInfo)}

    problems: dict[str, list[str]] = {n: [] for n in names}
    for n in by_name:
        problems.setdefault(n, [])  # registrations without a sandbox still get a named row
    cross: set[str] = set()
    # cross-wire heuristics (limits): (1) relies on the pane label being the sandbox name, which `hn create`
    # (workstream E) must set; a renamed or unlabelled pane is not caught by it; (2) the identity-swap check only
    # fires when two sandboxes' start times differ; it cannot see a pane that is wired to the right identity of
    # a wrong terminal. Absence of a cross-wired flag is not proof of correct wiring.
    for r, label in zip(regs or [], labels, strict=True):
        if label and label != r.sandbox and is_valid_attach_name(label):
            for n in (r.sandbox, label):
                cross.add(n)
                problems.setdefault(n, []).append(
                    f"cross-wired: pane labelled {label} is registered to {r.sandbox} (workspace {r.workspace or 'default'})")
        for other, ms in started.items():
            if other != r.sandbox and ms == r.started_ms and started.get(r.sandbox) != r.started_ms:
                for n in (r.sandbox, other):
                    cross.add(n)
                    problems.setdefault(n, []).append(
                        f"cross-wired: registration of {r.sandbox} carries the identity of {other}")

    # #16: restore errors on a sandbox's pane, and registered panes that are absent from the live pane list
    # (an expected agent that was not restored). Needs a readable session (registrations) and pane list.
    if hs.live_panes is not None:
        live = {lab for lab, _ in hs.live_panes if lab}
        for lab, err in hs.live_panes:
            if err and lab and is_valid_attach_name(lab):
                problems.setdefault(lab, []).append(Problem(f"pane restore_error: {err[:120]} (agent not running in this pane)", unknown=False))
        for n in by_name:
            if n not in live:
                problems[n].append("registered agent pane missing from the live Herdr (not restored; hn-attach is not running)")

    rows: list[dict[str, Any]] = []
    for n in sorted(problems):
        info = infos.get(n)
        probs = problems[n]
        phase = info.phase if isinstance(info, SandboxInfo) else "unknown"
        if info is None:  # only known from registrations
            probs.append("registered pane but no such sandbox (orphan registration)")
            phase = "missing"
        elif isinstance(info, str):
            probs.append(f"sandbox state unknown: {info}")
        elif phase != "Ready":
            probs.append(f"phase {phase}, expected Ready")
        mine = by_name.get(n, [])
        registered = bool(mine)
        if not registered:
            probs.append("missing registration in Herdr (no pane runs hn-attach for this sandbox)")
        elif len(mine) > 1:
            probs.append(f"duplicate registration ({len(mine)} panes)")
        elif isinstance(info, SandboxInfo) and mine[0].started_ms != info.main_process_started_at_ms:
            probs.append("registration identity differs from the sandbox (restarted or replaced; hn-attach exits 11)")
        last_rc, ready, bad = (None, None, None)
        if regs is not None and (registered or phase != "missing"):
            last_rc, ready, bad = _attach_state(ctx, n, paths)
        if bad:
            probs.append(bad)
        if last_rc not in (None, 0):
            probs.append(f"last hn-attach rc {last_rc} ({ATTACH_RC_MEANING.get(last_rc, 'failed')})")
        if ready is False:
            probs.append("input not ready")
        dirty: bool | None = None
        unpushed: int | None = None
        if phase == "Ready":
            dirty, unpushed, werr = _work_state(repo, ctx, n)
            if werr:
                probs.append(werr)
        probs.extend(_pre(p, "herdr: ") for p in hs.problems)
        rows.append({
            "name": n, "phase": phase, "registered": registered,
            "reattach": "auto" if registered else None,
            "input_ready": ready, "cross_wired": n in cross, "last_attach_rc": last_rc,
            "dirty": dirty, "unpushed": unpushed, "healthy": not probs, "problems": probs,
        })
    if not rows and hs.problems:  # Herdr-level problems with no sandbox rows still need a named row
        rows.append({"name": "herdr", "phase": "n/a", "registered": False, "reattach": None, "input_ready": None,
                     "cross_wired": False, "last_attach_rc": None, "dirty": None, "unpushed": None,
                     "healthy": False, "problems": [_pre(p, "herdr: ") for p in hs.problems]})
    healthy = all(r["healthy"] for r in rows) and hs.healthy
    return {"schema_version": SCHEMA_VERSION, "healthy": healthy, "sandboxes": rows}, hs


# ---------------------------------------------------------------- CLI entry


def _yn(v: bool | None) -> str:
    return "?" if v is None else ("yes" if v else "no")


def render_table(doc: dict[str, Any], hs: HerdrState) -> str:
    lines = [f"{'NAME':<20} {'PHASE':<9} {'REG':<4} {'REATTACH':<9} {'INPUT':<6} {'XWIRE':<6} {'RC':<4} "
             f"{'DIRTY':<6} {'UNPUSHED':<9} HEALTH"]
    for r in doc["sandboxes"]:
        lines.append(f"{r['name']:<20} {r['phase']:<9} {_yn(r['registered']):<4} {r['reattach'] or '-':<9} "
                     f"{_yn(r['input_ready']):<6} {_yn(r['cross_wired']):<6} "
                     f"{'-' if r['last_attach_rc'] is None else r['last_attach_rc']!s:<4} {_yn(r['dirty']):<6} "
                     f"{'?' if r['unpushed'] is None else r['unpushed']!s:<9} {'ok' if r['healthy'] else 'UNHEALTHY'}")
        lines.extend(f"    {r['name']}: {p}" for p in r["problems"] if not p.startswith("herdr: "))
    lines.append(f"herdr: pod_ready={_yn(hs.pod_ready)} statefulset_ready={_yn(hs.statefulset_ready)} "
                 f"restarts={hs.restart_count if hs.restart_count is not None else '?'} "
                 f"restore_outcome={hs.restore_outcome or 'unknown'}")
    lines.extend(f"herdr: {p}" for p in hs.problems)
    lines.append("status: " + ("healthy" if doc["healthy"] else "UNHEALTHY"))
    return "\n".join(lines) + "\n"


_UNKNOWN_MARKERS = ("unknown", "unreadable", "unparseable", "malformed")


def is_unknown(problem: str) -> bool:
    """Problems that mean 'could not be determined' (exit 5) rather than 'determined and bad' (exit 8)."""
    if isinstance(problem, Problem) and problem.unknown is not None:  # classified from structure, not from words
        return problem.unknown
    return any(m in problem for m in _UNKNOWN_MARKERS)


class _LineSanitizer:
    """Wraps a text stream; control characters inside a line are replaced, line breaks are kept."""

    def __init__(self, inner: TextIO) -> None:
        self.inner = inner

    def write(self, text: str) -> int:
        from .exitcodes import sanitize
        return self.inner.write("\n".join(sanitize(ln) for ln in text.split("\n")))


def run_status(ctx: Context, json: bool, *, repo: Any | None = None, paths: StatusPaths = StatusPaths(),
               out: TextIO | None = None, err: TextIO | None = None) -> int:
    """Print the status and return the exit code: 0 healthy; 5 any unknown-class problem; 6 gateway; 8 named unhealthy row(s)."""
    base, err = out or sys.stdout, err or sys.stderr
    # the table carries names and problem strings from the gateway/Herdr/sandbox: never raw to a terminal
    w: Any = base if json else _LineSanitizer(base)
    try:
        doc, hs = _collect(ctx, repo, paths)
    except GatewayError as e:
        err.write(f"hn status: gateway read failed: {e}\n")
        return EXIT_GATEWAY
    w.write(_json.dumps(doc, indent=2, sort_keys=True) + "\n" if json else render_table(doc, hs))
    if doc["healthy"]:
        return EXIT_OK
    if not hs.session_readable or any(is_unknown(p) for r in doc["sandboxes"] for p in r["problems"]):
        return EXIT_UNKNOWN  # unknown fails closed with 5 (contract), even when other rows are also unhealthy
    return EXIT_UNHEALTHY
