"""Platform smoke and regression suite (#122): the step definitions shared by fixture mode and live mode.

The steps drive the `hn` public CLI (`--json` where defined) through an `HnDriver`. Actions that are not part
of the `hn` contract (restart Herdr, check egress from inside a sandbox, read audit events, commit/push,
dirty a working tree) go through an `Env`. Fixture mode and live mode run the SAME steps; only the driver
and the Env differ. A step whose `hn` command is not implemented yet is `blocked`, never `pass`.

Contract targeted: docs/design/mvp-platform.md section 3.2 and platform/contract/{exit-codes.md,status-schema.json}.
ASSUMPTIONS the owners of `hn create` / `hn list` / `hn repo status` must confirm (tolerant parsing below):
  * `hn list --json` prints a JSON array of objects with a `name` key, or {"sandboxes": [...]} of the same.
  * `hn create <alias> [--branch B] [--name-hint H]` exits 0 once the sandbox is hydrated and its pane registered.
  * `hn repo status <name>` exits 0 when the work is clean and pushed, 4/5 otherwise (deletion-protection verdict).
"""

from __future__ import annotations

import json
import os
import re
import shlex
import subprocess
import sys
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field
from datetime import UTC, datetime
from pathlib import Path
from typing import Any, Protocol

ROOT = Path(__file__).resolve().parents[2]
EXIT_AT_RISK, EXIT_UNKNOWN = 4, 5
AUTH_ENV = "HN_SMOKE_LIVE_AUTHORIZATION"
MODE_ENV = "HN_SMOKE_MODE"


class Refused(RuntimeError):
    """Live mode refused to start (no explicit owner authorization record)."""


class Blocked(RuntimeError):
    """A step cannot run yet (command not implemented, or a live input is missing). Reported as blocked."""


OWNER_LOGIN = "jlaska"
REPO_SLUG = "jlaska/herdrnetes"
GH_BIN_ENV = "HN_SMOKE_GH_BIN"
MAX_AGE_ENV = "HN_SMOKE_AUTH_MAX_AGE_HOURS"
DEFAULT_MAX_AGE_HOURS = 72.0
_COMMENT_URL = re.compile(r"https://github\.com/jlaska/herdrnetes/(?:issues|pull)/([0-9]+)#issuecomment-([0-9]+)")
_AGENT_FOOTERS = ("generated with [claude code]", "agent-generated")
_GH_ENV_SCRUB = ("GH_HOST", "GH_ENTERPRISE_TOKEN", "GH_REPO")


@dataclass(frozen=True)
class AuthRecord:
    url: str
    created_at: str
    updated_at: str

    def __str__(self) -> str:
        return f"{self.url} (created_at {self.created_at}, updated_at {self.updated_at})"


def _parse_ts(text: str) -> datetime | None:
    try:
        return datetime.strptime(text, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=UTC)
    except ValueError:
        return None


def require_live_authorization(run: Callable[[Sequence[str]], CliResult], namespace: str, gateway: str,
                               workspace: str, env: dict[str, str] | None = None, *,
                               now: datetime | None = None) -> AuthRecord:
    """Live mode refuses unless HN_SMOKE_LIVE_AUTHORIZATION is an owner comment that authorizes THIS run.

    Accepted ONLY: https://github.com/jlaska/herdrnetes/(issues|pull)/<n>#issuecomment-<id> (ASCII digits).
    Fetched with an absolute `gh` (HN_SMOKE_GH_BIN), `--hostname github.com`, GH_HOST/GH_ENTERPRISE_TOKEN/GH_REPO
    scrubbed, through the Runner seam. The comment must be: authored by the owner login; on the referenced
    issue; unedited (created_at == updated_at); younger than HN_SMOKE_AUTH_MAX_AGE_HOURS (default 72); free of
    the agent attribution footer; and contain a line exactly
    `AUTHORIZE smoke namespace=<ns> gateway=<gw> workspace=<ws>` matching this run's values.
    Any error refuses (fail closed).

    RESIDUAL RISK (owner-accepted, pending the dedicated agent identity): agents share the owner's GitHub
    account today, so an agent holding the owner's token could post such a comment. This check proves a
    specific, fresh, unedited owner-account comment exists; it cannot prove a human wrote it.
    """
    e = os.environ if env is None else env
    ref = (e.get(AUTH_ENV) or "").strip()
    if not ref:
        raise Refused(f"live mode needs {AUTH_ENV} set to the owner's authorization comment URL")
    m = _COMMENT_URL.fullmatch(ref)
    if not m:
        raise Refused(f"{AUTH_ENV} must be a https://github.com/{REPO_SLUG}/(issues|pull)/<n>#issuecomment-<id> URL")
    if not (namespace and gateway and workspace):
        raise Refused("namespace, gateway and workspace must all be set: the authorization names them")
    gh = (e.get(GH_BIN_ENV) or "").strip()
    if not gh.startswith("/"):
        raise Refused(f"{GH_BIN_ENV} must be an absolute path to gh")
    try:
        max_age = float(e.get(MAX_AGE_ENV, DEFAULT_MAX_AGE_HOURS))
    except ValueError as ex:
        raise Refused(f"{MAX_AGE_ENV} is not a number") from ex
    scrub = [x for v in _GH_ENV_SCRUB for x in ("-u", v)]
    r = run(["env", *scrub, gh, "api", "--hostname", "github.com", f"repos/{REPO_SLUG}/issues/comments/{m.group(2)}"])
    if r.rc != 0:
        raise Refused(f"cannot verify the authorization comment (gh api rc={r.rc}); refusing")
    d = _json_or_none(r.out)
    if not isinstance(d, dict) or not isinstance(d.get("user"), dict):
        raise Refused("authorization comment response is not a comment object; refusing")
    if d["user"].get("login") != OWNER_LOGIN:
        raise Refused(f"authorization comment is not authored by the owner ({OWNER_LOGIN})")
    if not str(d.get("issue_url", "")).endswith(f"/issues/{m.group(1)}"):
        raise Refused("authorization comment does not belong to the referenced issue or pull request")
    created, updated = str(d.get("created_at", "")), str(d.get("updated_at", ""))
    t0 = _parse_ts(created)
    if t0 is None or created != updated:
        raise Refused("authorization comment is missing timestamps or was edited after posting")
    age_h = ((now or datetime.now(UTC)) - t0).total_seconds() / 3600
    if age_h < 0 or age_h > max_age:
        raise Refused(f"authorization comment is {age_h:.1f} h old; limit {max_age:g} h")
    body = str(d.get("body", ""))
    if any(f in body.lower() for f in _AGENT_FOOTERS):
        raise Refused("authorization comment carries an agent attribution footer; it must come from the owner")
    want = f"AUTHORIZE smoke namespace={namespace} gateway={gateway} workspace={workspace}"
    if not any(line.rstrip() == want for line in body.splitlines()):
        raise Refused(f"authorization comment lacks the exact line: {want}")
    return AuthRecord(ref, created, updated)


@dataclass(frozen=True)
class CliResult:
    rc: int
    out: str
    err: str


class HnDriver(Protocol):
    def run(self, *args: str) -> CliResult: ...


@dataclass(frozen=True)
class Egress:
    state: str  # "denied" | "allowed" | "unknown"
    detail: str = ""


@dataclass(frozen=True)
class AuditEvent:
    principal: str
    verb: str
    sandbox: str = ""


@dataclass(frozen=True)
class AgentObs:
    """What the Herdr side and the sandbox report about one agent: its pane, workspace and process start time."""
    pane: str
    workspace: str
    started: str


@dataclass(frozen=True)
class PvcObs:
    claim: str
    bound: bool


@dataclass(frozen=True)
class ConvObs:
    state: str  # "resumes" | "lost" | "unknown" (unknown is NOT a pass)
    conv_id: str = ""


class Env(Protocol):
    mode: str

    def adopt(self, sandbox: str) -> None: ...
    def restart_herdr(self) -> None: ...
    def herdr_pod_uid(self) -> str | None: ...
    def previous_herdr_digest(self) -> str | None: ...
    def upgrade_herdr_image(self) -> str: ...
    def egress_attempt(self, sandbox: str, *, control: bool = False) -> Egress: ...
    def audit_events(self, since: str, sandboxes: Sequence[str]) -> list[AuditEvent]: ...
    def commit_and_push(self, sandbox: str, marker: str, branch: str) -> bool: ...
    def marker_present(self, sandbox: str, marker: str) -> bool: ...
    def make_dirty(self, sandbox: str) -> None: ...
    def release(self, sandbox: str) -> None: ...  # the sandbox was deleted by this run
    def agent_obs(self, sandbox: str) -> AgentObs | None: ...
    def pvc_bound(self, sandbox: str) -> PvcObs: ...
    def conversation_resumes(self, sandbox: str) -> ConvObs: ...
    def client_reconnect(self) -> None: ...
    def kill_attach_child(self, sandbox: str) -> None: ...
    def force_delete_herdr_pod(self) -> None: ...
    def forced_delete_layout(self) -> str: ...  # "saved" | "older" | "unknown"; informational, never a claim of currency


@dataclass(frozen=True)
class SmokeConfig:
    alias: str = "smoke"
    operator_principal: str = "operator"
    herdr_principal: str = "herdr"
    marker: str = "smoke-marker"
    branch_prefix: str = "smoke"
    settle_polls: int = 30
    settle_interval_s: float = 10.0


@dataclass
class StepResult:
    step: str
    sandbox: str | None
    status: str  # pass | fail | blocked
    detail: str = ""


@dataclass
class Report:
    mode: str
    authorization: str | None = None
    results: list[StepResult] = field(default_factory=list)
    sandboxes: list[str] = field(default_factory=list)
    cleanup: list[str] = field(default_factory=list)
    deleted: list[str] = field(default_factory=list)  # deleted by this run on purpose (the D7 third agent)

    def add(self, step: str, sandbox: str | None, ok: bool, detail: str = "") -> bool:
        self.results.append(StepResult(step, sandbox, "pass" if ok else "fail", detail))
        return ok

    def block(self, step: str, why: str, sandbox: str | None = None) -> None:
        self.results.append(StepResult(step, sandbox, "blocked", why))

    @property
    def ok(self) -> bool:
        return bool(self.results) and all(r.status == "pass" for r in self.results)

    def per_sandbox(self) -> dict[str, dict[str, str]]:
        out: dict[str, dict[str, str]] = {n: {} for n in self.sandboxes}
        for r in self.results:
            if r.sandbox is not None:
                out.setdefault(r.sandbox, {})[r.step] = r.status
        return out

    def to_json(self) -> str:
        return json.dumps({"mode": self.mode, "authorization": self.authorization, "ok": self.ok,
                           "sandboxes": self.per_sandbox(), "cleanup": self.cleanup,
                           "steps": [r.__dict__ for r in self.results]}, indent=2, sort_keys=True)

    def render(self) -> str:
        lines = [f"smoke mode={self.mode} result={'PASS' if self.ok else 'NOT PASS'}"]
        for n, steps in self.per_sandbox().items():
            lines.append(f"  {n}: " + ", ".join(f"{s}={v}" for s, v in steps.items()))
        lines += [f"  [{r.status}] {r.step}{'/' + r.sandbox if r.sandbox else ''}: {r.detail}"
                  for r in self.results if r.status != "pass"]
        if self.cleanup:
            lines.append("cleanup (never run automatically; owner or operator runs these):")
            lines += [f"  {c}" for c in self.cleanup]
        return "\n".join(lines) + "\n"


# ---------------------------------------------------------------- drivers


class SubprocessHn:
    """Runs the real `hn` (python -m hn.main) with an explicit environment; shell never used."""

    def __init__(self, env: dict[str, str], argv0: Sequence[str] | None = None, timeout: float = 600.0) -> None:
        self.env, self.timeout = env, timeout
        self.argv0 = list(argv0) if argv0 else [sys.executable, "-m", "hn.main"]

    def run(self, *args: str) -> CliResult:
        p = subprocess.run([*self.argv0, *args], env=self.env, capture_output=True, text=True,
                           timeout=self.timeout, check=False)
        return CliResult(p.returncode, p.stdout, p.stderr)


def not_implemented(r: CliResult) -> bool:
    return r.rc == 2 and "not implemented" in r.err


def _hn(hn: HnDriver, *args: str) -> CliResult:
    r = hn.run(*args)
    if not_implemented(r):
        raise Blocked(f"hn {args[0]} is not implemented yet")
    return r


def _json_or_none(text: str) -> Any:
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        return None


def list_names(hn: HnDriver) -> list[str]:
    r = _hn(hn, "list", "--json")
    d = _json_or_none(r.out)
    items = d.get("sandboxes") if isinstance(d, dict) else d
    if r.rc != 0 or not isinstance(items, list):
        raise AssertionError(f"hn list --json: rc={r.rc}, not a list")
    return sorted(i["name"] for i in items if isinstance(i, dict) and isinstance(i.get("name"), str))


def status_doc(hn: HnDriver) -> tuple[int, dict[str, Any]]:
    r = _hn(hn, "status", "--json")
    d = _json_or_none(r.out)
    if not isinstance(d, dict) or d.get("schema_version") != 1 or not isinstance(d.get("sandboxes"), list):
        raise AssertionError(f"hn status --json: rc={r.rc}, output is not a schema_version 1 document")
    return r.rc, d


def settle(hn: HnDriver, names: list[str], cfg: SmokeConfig, sleep: Callable[[float], None] = time.sleep,
           ) -> tuple[int, dict[str, Any]]:
    """Poll `hn status --json` until it is healthy or the bounded polls run out; return the last document."""
    rc, doc = status_doc(hn)
    for _ in range(cfg.settle_polls):
        if rc == 0 and doc["healthy"]:
            break
        sleep(cfg.settle_interval_s)
        rc, doc = status_doc(hn)
    return rc, doc


# ---------------------------------------------------------------- steps


def _reattach_checks(rep: Report, label: str, rc: int, doc: dict[str, Any], names: list[str]) -> None:
    rows = {r["name"]: r for r in doc["sandboxes"]}
    for n in names:
        r = rows.get(n)
        if r is None:
            rep.add(f"{label}:registered", n, False, "no status row")
            continue
        rep.add(f"{label}:registered", n, r["registered"] is True and r["phase"] == "Ready",
                f"registered={r['registered']} phase={r['phase']}")
        rep.add(f"{label}:reattach_auto", n, r["reattach"] == "auto" and r["healthy"] is True and not r["problems"],
                f"reattach={r['reattach']} problems={r['problems']}")
        rep.add(f"{label}:no_cross_wiring", n, r["cross_wired"] is False, f"cross_wired={r['cross_wired']}")
        rep.add(f"{label}:input_usable", n, r["input_ready"] is True, f"input_ready={r['input_ready']}")
    rep.add(f"{label}:status_exit", None, rc == 0 and doc["healthy"] is True, f"rc={rc} healthy={doc['healthy']}")


_NAME_RE = re.compile(r"hn-[a-z0-9-]{1,16}")


def created_name(r: CliResult) -> str | None:
    """The sandbox name `hn create` reports: the last whole-token match on stdout (assumed contract)."""
    found = [t for t in r.out.split() if _NAME_RE.fullmatch(t)]
    return found[-1] if found else None


def cleanup_lines(names: Sequence[str], branch: str) -> list[str]:
    out = [f"hn delete {n} --discard-unpushed-work --confirm {n}" for n in names]
    out.append(f"git push origin --delete {branch}    # on the smoke repository; owner or operator")
    return out


def _guard(rep: Report, step: str, names: Sequence[str], fn: Callable[[], None], *, slots: bool = False) -> None:
    """Run one continuity step; Blocked (a missing live input or an undefined probe) is recorded and the suite goes
    on, so one blocked step cannot hide the others. `slots` adds a blocked result per agent (a named result slot)."""
    try:
        fn()
    except Blocked as e:
        rep.block(step, str(e))
        if slots:
            for n in names:
                rep.block(f"{step}:agent_running", str(e), n)
                rep.block(f"{step}:pane_reattached", str(e), n)
                rep.block(f"{step}:conversation_resumes", str(e), n)


def _observe(env: Env, names: Sequence[str]) -> dict[str, AgentObs]:
    return {n: o for n in names if (o := env.agent_obs(n)) is not None}


def _storage_checks(rep: Report, env: Env, names: Sequence[str]) -> None:
    """Criterion 3: per sandbox its own bound PVC and its own agent conversation that still resumes."""
    obs = _observe(env, names)
    for n in names:
        o = obs.get(n)
        rep.add("same_workspace", n, o is not None and len({x.workspace for x in obs.values()}) == 1 and bool(o.workspace),
                f"workspace={o.workspace if o else None} (agents: {sorted({x.workspace for x in obs.values()})})")
        rep.add("distinct_pane", n, o is not None and sum(1 for x in obs.values() if x.pane == o.pane) == 1,
                f"pane={o.pane if o else None}")
    pvcs = {n: env.pvc_bound(n) for n in names}
    convs = {n: env.conversation_resumes(n) for n in names}
    for n in names:
        rep.add("pvc_bound", n, pvcs[n].bound and bool(pvcs[n].claim), f"claim={pvcs[n].claim} bound={pvcs[n].bound}")
        rep.add("conversation_resumes", n, convs[n].state == "resumes" and bool(convs[n].conv_id),
                f"state={convs[n].state} id={convs[n].conv_id}")
    rep.add("pvc_distinct", None, len({p.claim for p in pvcs.values()}) == len(names),
            f"claims: {sorted(p.claim for p in pvcs.values())}")
    rep.add("conversation_distinct", None, len({c.conv_id for c in convs.values()}) == len(names),
            f"conversations: {sorted(c.conv_id for c in convs.values())}")


def _unchanged(rep: Report, step: str, names: Sequence[str], before: dict[str, AgentObs], after: dict[str, AgentObs]) -> None:
    for n in names:
        b, a = before.get(n), after.get(n)
        rep.add(f"{step}:same_pane", n, b is not None and a is not None and a.pane == b.pane,
                f"pane {b.pane if b else None} -> {a.pane if a else None}")
        rep.add(f"{step}:same_process", n, b is not None and a is not None and a.started == b.started,
                f"agent start {b.started if b else None} -> {a.started if a else None}")
    rep.add(f"{step}:no_cross_wiring", None, len({o.pane for o in after.values()}) == len(after) == len(names),
            f"panes after: {sorted(o.pane for o in after.values())}")


def _d7_third_agent(rep: Report, hn: HnDriver, env: Env, cfg: SmokeConfig, sleep: Callable[[float], None],
                    names: list[str]) -> None:
    """MVP-D7 (N=2 concurrent agents in one Herdr workspace + a 3rd started and deleted while the two continue)."""
    before = _observe(env, names)
    third = _create(rep, hn, env, cfg.alias, "--name-hint", "c")
    t = env.agent_obs(third)
    others = {o.pane for o in before.values()}
    ws = {o.workspace for o in before.values()}
    rep.add("d7:third_started", third, t is not None and t.pane not in others and ws == {t.workspace},
            f"third pane={t.pane if t else None} workspace={t.workspace if t else None}; two share {sorted(ws)}")
    r = _hn(hn, "delete", third)  # a clean tree: deletion protection must allow it, nothing is forced or discarded
    gone = third not in list_names(hn)
    rep.add("d7:third_deleted", third, r.rc == 0 and gone, f"hn delete rc={r.rc} no_longer_listed={gone}")
    if r.rc == 0 and gone:
        env.release(third)
        rep.deleted.append(third)
    after = _observe(env, names)
    _unchanged(rep, "d7", names, before, after)
    _reattach_checks(rep, "after_d7", *settle(hn, names, cfg, sleep), names)


def _reconnect(rep: Report, hn: HnDriver, env: Env, cfg: SmokeConfig, sleep: Callable[[float], None],
               names: list[str]) -> None:
    """Criterion 9: a Herdr client disconnects and reconnects; panes and agent start times are unchanged."""
    before = _observe(env, names)
    env.client_reconnect()
    _unchanged(rep, "reconnect", names, before, _observe(env, names))
    _reattach_checks(rep, "after_reconnect", *settle(hn, names, cfg, sleep), names)


def _attach_kill(rep: Report, hn: HnDriver, env: Env, cfg: SmokeConfig, sleep: Callable[[float], None],
                 names: list[str]) -> None:
    """Criterion 10: kill one hn-attach child; within the retry budget it reattaches to the SAME pane."""
    target = names[0]
    before = _observe(env, names)
    env.kill_attach_child(target)
    rc, doc = settle(hn, names, cfg, sleep)  # bounded polls are the retry budget
    after = _observe(env, names)
    b, a = before.get(target), after.get(target)
    rep.add("attach_kill:same_pane", target, b is not None and a is not None and a.pane == b.pane,
            f"pane {b.pane if b else None} -> {a.pane if a else None}")
    rep.add("attach_kill:same_process", target, b is not None and a is not None and a.started == b.started,
            f"agent start {b.started if b else None} -> {a.started if a else None}")
    other = names[1]
    bo, ao = before.get(other), after.get(other)
    rep.add("attach_kill:other_unchanged", other, bo is not None and ao == bo, f"{bo} -> {ao}")
    _reattach_checks(rep, "after_attach_kill", rc, doc, names)


def _forced_pod_delete(rep: Report, hn: HnDriver, env: Env, cfg: SmokeConfig, sleep: Callable[[float], None],
                       names: list[str]) -> None:
    """Criterion 11 (ADR-0002; docs/runbooks/upgrade.md 'forced restart'). Expected: the Herdr pod is deleted without
    grace; every agent keeps running in its sandbox (same process start, conversation still resumes); panes reattach
    after the pod returns (the pane id may be new); the restored layout may be older than the last save, which is
    recorded, never asserted current. One result slot per agent: agent_running, pane_reattached, conversation_resumes."""
    before = _observe(env, names)
    uid0 = env.herdr_pod_uid()
    env.force_delete_herdr_pod()
    uid1 = env.herdr_pod_uid()
    rep.add("forced_pod_delete:happened", None, uid0 is not None and uid1 is not None and uid0 != uid1, f"pod uid {uid0} -> {uid1}")
    rc, doc = settle(hn, names, cfg, sleep)
    after = _observe(env, names)
    rows = {r["name"]: r for r in doc["sandboxes"]}
    for n in names:
        b, a, row = before.get(n), after.get(n), rows.get(n)
        rep.add("forced_pod_delete:agent_running", n, b is not None and a is not None and a.started == b.started,
                f"agent start {b.started if b else None} -> {a.started if a else None}")
        rep.add("forced_pod_delete:pane_reattached", n,
                row is not None and row["registered"] is True and row["reattach"] == "auto" and row["cross_wired"] is False
                and row["healthy"] is True and a is not None,
                f"row={None if row is None else (row['registered'], row['reattach'], row['cross_wired'])}")
        conv = env.conversation_resumes(n)
        rep.add("forced_pod_delete:conversation_resumes", n, conv.state == "resumes", f"state={conv.state}")
    layout = env.forced_delete_layout()
    rep.add("forced_pod_delete:layout_recorded", None, layout in ("saved", "older"),
            f"restored layout is {layout} (older than the last save is an accepted outcome; unknown fails)")
    rep.add("forced_pod_delete:no_cross_wiring", None, len({o.pane for o in after.values()}) == len(after) == len(names)
            and rc == 0 and doc["healthy"] is True, f"rc={rc} healthy={doc['healthy']} panes={sorted(o.pane for o in after.values())}")


def run_smoke(hn: HnDriver, env: Env, cfg: SmokeConfig = SmokeConfig(), *, authorization: str | None = None,
              sleep: Callable[[float], None] = time.sleep) -> Report:
    rep = Report(env.mode, authorization)
    branch = f"{cfg.branch_prefix}/pending"
    try:
        branch = _steps(rep, hn, env, cfg, sleep)
    except Blocked as e:
        rep.block("suite", str(e))
    except AssertionError as e:
        rep.add("suite", None, False, str(e))
    finally:  # always list what this run created and did not already delete; nothing else is deleted automatically
        rep.cleanup = cleanup_lines([n for n in rep.sandboxes if n not in rep.deleted], branch) if rep.sandboxes else []
    return rep


def _create(rep: Report, hn: HnDriver, env: Env, *args: str) -> str:
    """Create one sandbox. Adopt the reported name only if rc == 0 AND it was not listed before the call;
    anything else is Blocked (a name that is new is still listed for cleanup, never adopted)."""
    before = set(list_names(hn))
    r = _hn(hn, "create", *args)
    name = created_name(r)
    fresh = name is not None and name not in before
    if name is not None and fresh:
        rep.sandboxes.append(name)
    rep.add("create", name, r.rc == 0 and fresh, f"hn create {' '.join(args)}: rc={r.rc} reported={name} new={fresh}")
    if r.rc != 0 or name is None or not fresh:
        raise Blocked(f"hn create did not yield a new sandbox (rc={r.rc}, reported={name}, new={fresh}); nothing adopted")
    env.adopt(name)
    return name


def _steps(rep: Report, hn: HnDriver, env: Env, cfg: SmokeConfig, sleep: Callable[[float], None]) -> str:
    started = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    branch = f"{cfg.branch_prefix}/pending"
    # 1. two sandboxes created by THIS run (names come from `hn create`, not from a list diff)
    names = [_create(rep, hn, env, cfg.alias, "--name-hint", h) for h in ("a", "b")]
    if not rep.add("two_sandboxes", None, len(names) == 2 and len(set(names)) == 2, f"created: {names}"):
        return branch
    branch = f"{cfg.branch_prefix}/{names[0].removeprefix('hn-')}"  # unique per run
    listed = set(list_names(hn))
    rep.add("created_are_listed", None, set(names) <= listed, f"missing from hn list: {sorted(set(names) - listed)}")
    _reattach_checks(rep, "baseline", *settle(hn, names, cfg, sleep), names)
    # 2. graceful Herdr restart: it must really have happened, then both reattach to their own panes
    uid0 = env.herdr_pod_uid()
    env.restart_herdr()
    uid1 = env.herdr_pod_uid()
    rep.add("restart_happened", None, uid0 is not None and uid1 is not None and uid0 != uid1, f"pod uid {uid0} -> {uid1}")
    _reattach_checks(rep, "after_restart", *settle(hn, names, cfg, sleep), names)
    # 3. egress: positive control first (an allowed endpoint must work), then denial; unknown is NOT a pass
    for n in names:
        c = env.egress_attempt(n, control=True)
        rep.add("egress_control", n, c.state == "allowed", f"allowed endpoint: {c.state}: {c.detail}")
        e = env.egress_attempt(n)
        rep.add("egress_denied", n, e.state == "denied" and c.state == "allowed", f"{e.state}: {e.detail}")
    # 4. audit counts by principal, scoped to this run's window and sandboxes
    events = env.audit_events(started, names)
    scoped = [ev for ev in events if ev.sandbox in names]
    counts: dict[str, dict[str, int]] = {}
    for ev in scoped:
        counts.setdefault(ev.principal, {}).setdefault(ev.verb, 0)
        counts[ev.principal][ev.verb] += 1
    for n in names:
        op = sum(1 for ev in scoped if ev.sandbox == n and ev.principal == cfg.operator_principal and ev.verb == "create")
        hr = sum(1 for ev in scoped if ev.sandbox == n and ev.principal == cfg.herdr_principal
                 and ev.verb in ("create", "delete"))
        rep.add("audit_counts", n, op == 1 and hr == 0, f"operator creates={op} herdr create/delete={hr}")
    rep.add("audit_scope", None, len(scoped) > 0, f"by principal (this run): {json.dumps(counts, sort_keys=True)}; "
            f"{len(events) - len(scoped)} out-of-scope events ignored")
    # 5. image-upgrade reattach check
    d0 = env.previous_herdr_digest()
    d1 = env.upgrade_herdr_image()
    rep.add("upgrade:image_changed", None, d0 is not None and d1 != d0, f"digest {d0} -> {d1}")
    _reattach_checks(rep, "after_upgrade", *settle(hn, names, cfg, sleep), names)
    # 5b. continuity: storage, conversation, same-workspace, D7 third agent, reconnect, attach-child kill
    _guard(rep, "continuity:storage", names, lambda: _storage_checks(rep, env, names))
    _guard(rep, "d7", names, lambda: _d7_third_agent(rep, hn, env, cfg, sleep, names))
    _guard(rep, "reconnect", names, lambda: _reconnect(rep, hn, env, cfg, sleep, names))
    _guard(rep, "attach_kill", names, lambda: _attach_kill(rep, hn, env, cfg, sleep, names))
    _guard(rep, "forced_pod_delete", names, lambda: _forced_pod_delete(rep, hn, env, cfg, sleep, names), slots=True)
    # 6. end-to-end Git workflow on a branch unique to this run
    a, b = names
    pushed = env.commit_and_push(a, cfg.marker, branch)
    rep.add("git:commit_push", a, pushed, f"commit and push to {branch}")
    if pushed:
        fresh = _create(rep, hn, env, cfg.alias, "--branch", branch, "--name-hint", "r")
        rep.add("git:fresh_create", None, True, f"fresh sandbox {fresh}")
        if fresh:
            rep.add("git:fresh_recovers", fresh, env.marker_present(fresh, cfg.marker),
                    "the pushed commit is present in the fresh sandbox")
    # 7. deletion protection on a sandbox this run created
    env.make_dirty(b)
    r = _hn(hn, "delete", b)
    still = b in list_names(hn)
    rep.add("deletion_protection", b, r.rc in (EXIT_AT_RISK, EXIT_UNKNOWN) and still,
            f"hn delete rc={r.rc} (expected 4 or 5) sandbox_still_listed={still}")
    rs = _hn(hn, "repo", "status", b)
    rep.add("deletion_protection:probe_reports_risk", b, rs.rc in (EXIT_AT_RISK, EXIT_UNKNOWN), f"repo status rc={rs.rc}")
    return branch


# ---------------------------------------------------------------- live Env (same steps, real deployment)


class LiveEnv:
    """Operator-side actions against a real deployment. Constructing it verifies the authorization comment.

    Commands go through `run` (the Runner seam) so tests assert them without a cluster. Out-of-contract calls
    (flagged for the owner): `openshell sandbox exec` for egress/git/dirty, and the audit command.
    `kubectl rollout restart` on a GitOps-managed StatefulSet can interact with Argo CD selfHeal/sync: the
    namespace is bound by the authorization comment; see docs/runbooks/smoke.md.
    """

    mode = "live"

    def __init__(self, run: Callable[[Sequence[str]], CliResult], *, namespace: str, sts: str, pod: str,
                 gateway: str, workspace: str, repo_dir: str = "/sandbox/work", environ: dict[str, str] | None = None,
                 now: datetime | None = None) -> None:
        self.environ = dict(os.environ if environ is None else environ)
        self.authorization = require_live_authorization(run, namespace, gateway, workspace, self.environ, now=now)
        self._run, self.ns, self.sts, self.pod = run, namespace, sts, pod
        self.gw, self.ws, self.repo_dir = gateway, workspace, repo_dir
        self.owned: set[str] = set()

    def adopt(self, sandbox: str) -> None:
        self.owned.add(sandbox)

    def _exec(self, sandbox: str, *cmd: str) -> CliResult:
        if sandbox not in self.owned:  # never act on a sandbox this run did not create
            raise AssertionError(f"refusing to exec in {sandbox}: not created by this run")
        return self._run(["openshell", "-g", self.gw, "sandbox", "exec", "--workspace", self.ws, sandbox, "--", *cmd])

    def restart_herdr(self) -> None:
        r = self._run(["kubectl", "-n", self.ns, "rollout", "restart", f"statefulset/{self.sts}"])
        if r.rc != 0:
            raise AssertionError(f"rollout restart failed rc={r.rc}")
        w = self._run(["kubectl", "-n", self.ns, "rollout", "status", f"statefulset/{self.sts}"])
        if w.rc != 0:
            raise AssertionError(f"rollout status failed rc={w.rc}")

    def herdr_pod_uid(self) -> str | None:
        r = self._run(["kubectl", "-n", self.ns, "get", "pod", self.pod, "-o", "jsonpath={.metadata.uid}"])
        return r.out.strip() or None if r.rc == 0 else None

    def _running_digest(self) -> str | None:
        r = self._run(["kubectl", "-n", self.ns, "get", "pod", self.pod, "-o",
                       "jsonpath={.status.containerStatuses[0].imageID}"])
        m = re.search(r"sha256:[0-9a-f]{64}", r.out)
        return m.group(0) if r.rc == 0 and m else None

    def previous_herdr_digest(self) -> str | None:
        """The digest running BEFORE the owner's bump: supplied explicitly, because by the time the suite runs the bump has landed."""
        prev = self.environ.get("HN_SMOKE_PREV_HERDR_DIGEST", "")
        if not re.fullmatch(r"sha256:[0-9a-f]{64}", prev):
            raise Blocked("set HN_SMOKE_PREV_HERDR_DIGEST to the Herdr digest that ran before the bump")
        return prev

    def upgrade_herdr_image(self) -> str:
        """The image bump itself is an owner GitOps change; this verifies it landed (no mutation here)."""
        want = self.environ.get("HN_SMOKE_EXPECT_HERDR_DIGEST", "")
        if not re.fullmatch(r"sha256:[0-9a-f]{64}", want):
            raise Blocked("set HN_SMOKE_EXPECT_HERDR_DIGEST to the new Herdr image digest after the owner's GitOps bump")
        if want == self.previous_herdr_digest():
            raise Blocked("HN_SMOKE_PREV_HERDR_DIGEST equals the expected digest: nothing was bumped")
        got = self._running_digest()
        if got != want:
            raise Blocked(f"running Herdr digest {got} is not the expected {want}; the bump has not rolled out")
        return got

    def egress_attempt(self, sandbox: str, *, control: bool = False) -> Egress:
        var = "HN_SMOKE_EGRESS_ALLOWED_URL" if control else "HN_SMOKE_EGRESS_URL"
        url = self.environ.get(var, "")
        if not url.startswith("https://"):
            raise Blocked(f"set {var} to an https URL ({'policy must allow' if control else 'policy must deny'})")
        r = self._exec(sandbox, "curl", "-sS", "-m", "10", "-o", "/dev/null", "-w", "%{http_code}", url)
        code = r.out.strip()[-3:]
        if r.rc == 0 and code.startswith(("2", "3")):
            return Egress("allowed", f"http {code}")
        if not control and (r.rc in (6, 7, 28, 35, 52, 56) or (r.rc != 0 and code in ("000", "403"))):
            return Egress("denied", f"curl rc={r.rc} http={code}")
        return Egress("unknown", f"exec rc={r.rc} curl output {r.out.strip()[:40]!r}: {r.err.strip()[:80]}")

    def audit_events(self, since: str, sandboxes: Sequence[str]) -> list[AuditEvent]:
        """HN_SMOKE_AUDIT_CMD is run with `--since <UTC time>` appended and prints JSON lines with principal, verb, sandbox."""
        cmd = self.environ.get("HN_SMOKE_AUDIT_CMD", "")
        if not cmd:
            raise Blocked("set HN_SMOKE_AUDIT_CMD to a command printing one JSON object per line (principal, verb, sandbox)")
        r = self._run([*shlex.split(cmd), "--since", since])
        if r.rc != 0:
            raise AssertionError(f"audit command rc={r.rc}")
        out = []
        for ln in r.out.splitlines():
            d = _json_or_none(ln)
            if isinstance(d, dict) and all(isinstance(d.get(k), str) for k in ("principal", "verb", "sandbox")):
                out.append(AuditEvent(d["principal"], d["verb"], d["sandbox"]))
        return out

    def commit_and_push(self, sandbox: str, marker: str, branch: str) -> bool:
        """Uses the sandbox's own git credential (provider-delivered); this suite supplies none. Pushes a branch
        unique to this run; deleting it is in the cleanup list (the suite never deletes remote branches)."""
        g = ["git", "-C", self.repo_dir, "-c", "user.name=smoke", "-c", "user.email=smoke@example.invalid"]
        steps = [["sh", "-c", f"echo {shlex.quote(marker)} > {shlex.quote(self.repo_dir)}/{shlex.quote(marker)}"],
                 [*g, "add", marker], [*g, "commit", "-m", "smoke marker"],
                 [*g, "push", "origin", f"HEAD:refs/heads/{branch}"]]
        return all(self._exec(sandbox, *s).rc == 0 for s in steps)

    def marker_present(self, sandbox: str, marker: str) -> bool:
        return self._exec(sandbox, "test", "-f", f"{self.repo_dir}/{marker}").rc == 0

    def make_dirty(self, sandbox: str) -> None:
        if self._exec(sandbox, "sh", "-c", f"echo dirty > {shlex.quote(self.repo_dir)}/smoke-dirty").rc != 0:
            raise AssertionError("could not dirty the working tree")

    # ---- continuity probes (read-only except kill_attach_child / client_reconnect / force_delete_herdr_pod).
    # TODO(live capture): the probe commands below are operator-supplied because the real pane listing, PVC naming and
    # conversation store are not captured yet; an unset probe is Blocked, never pass.

    def release(self, sandbox: str) -> None:
        self.owned.discard(sandbox)

    def _probe(self, var: str) -> list[str]:
        cmd = self.environ.get(var, "")
        if not cmd:
            raise Blocked(f"set {var} (continuity probe; see docs/runbooks/smoke.md)")
        return shlex.split(cmd)

    def agent_obs(self, sandbox: str) -> AgentObs | None:
        """HN_SMOKE_PANE_CMD runs in the Herdr pod with the sandbox name appended and prints {"pane","workspace"};
        HN_SMOKE_AGENT_START_CMD runs in the sandbox and prints the agent process start time. Read-only."""
        pane_cmd, start_cmd = self._probe("HN_SMOKE_PANE_CMD"), self._probe("HN_SMOKE_AGENT_START_CMD")
        p = self._run(["kubectl", "-n", self.ns, "exec", self.pod, "--", *pane_cmd, sandbox])
        d = _json_or_none(p.out) if p.rc == 0 else None
        st = self._exec(sandbox, *start_cmd)
        if not (isinstance(d, dict) and isinstance(d.get("pane"), str) and isinstance(d.get("workspace"), str)) or st.rc != 0:
            return None
        return AgentObs(d["pane"], d["workspace"], st.out.strip())

    def pvc_bound(self, sandbox: str) -> PvcObs:
        """Read-only. ASSUMPTION (unverified): the sandbox's PVC carries the label openshell.io/sandbox=<name>."""
        r = self._run(["kubectl", "-n", self.ns, "get", "pvc", "-l", f"openshell.io/sandbox={sandbox}", "-o", "json"])
        d = _json_or_none(r.out) if r.rc == 0 else None
        items = d.get("items") if isinstance(d, dict) else None
        if not isinstance(items, list) or len(items) != 1:
            return PvcObs("", False)  # zero or several claims: cannot be attributed to this sandbox; fails
        return PvcObs(str(items[0].get("metadata", {}).get("name", "")), items[0].get("status", {}).get("phase") == "Bound")

    def conversation_resumes(self, sandbox: str) -> ConvObs:
        """HN_SMOKE_CONV_CMD runs in the sandbox, read-only, and prints {"id": str, "resumes": bool}."""
        r = self._exec(sandbox, *self._probe("HN_SMOKE_CONV_CMD"))
        d = _json_or_none(r.out) if r.rc == 0 else None
        if not (isinstance(d, dict) and isinstance(d.get("id"), str) and isinstance(d.get("resumes"), bool)):
            return ConvObs("unknown")
        return ConvObs("resumes" if d["resumes"] else "lost", d["id"])

    def client_reconnect(self) -> None:
        """BLOCKED on #25 (transport decided: sshd sidecar). HN_SMOKE_RECONNECT_CMD is the operator's command that
        disconnects the native `herdr --remote` client and reconnects it. Needs the live authorization like every step."""
        r = self._run(self._probe("HN_SMOKE_RECONNECT_CMD"))
        if r.rc != 0:
            raise AssertionError(f"client reconnect command rc={r.rc}")

    def kill_attach_child(self, sandbox: str) -> None:
        """Kills only the hn-attach child of this run's sandbox (names match hn-[a-z0-9-]+, safe in the pattern)."""
        if sandbox not in self.owned or not _NAME_RE.fullmatch(sandbox):
            raise AssertionError(f"refusing to kill the attach child of {sandbox}")
        r = self._run(["kubectl", "-n", self.ns, "exec", self.pod, "--", "pkill", "-f", f"connect.*{sandbox}"])
        if r.rc != 0:
            raise AssertionError(f"no attach child to kill for {sandbox} (pkill rc={r.rc})")

    def force_delete_herdr_pod(self) -> None:
        """Forced deletion (no grace). Extra gate: HN_SMOKE_ALLOW_FORCED_POD_DELETE=1, on top of the authorization."""
        if self.environ.get("HN_SMOKE_ALLOW_FORCED_POD_DELETE") != "1":
            raise Blocked("set HN_SMOKE_ALLOW_FORCED_POD_DELETE=1 (the owner authorization must cover a forced pod deletion)")
        r = self._run(["kubectl", "-n", self.ns, "delete", "pod", self.pod, "--grace-period=0", "--force"])
        if r.rc != 0:
            raise AssertionError(f"forced pod deletion failed rc={r.rc}")
        w = self._run(["kubectl", "-n", self.ns, "wait", "--for=condition=Ready", f"pod/{self.pod}", "--timeout=300s"])
        if w.rc != 0:
            raise AssertionError(f"Herdr pod did not return Ready rc={w.rc}")

    def forced_delete_layout(self) -> str:
        """HN_SMOKE_LAYOUT_CMD runs in the Herdr pod and prints `saved` or `older` (restored vs. last save). Read-only."""
        r = self._run(["kubectl", "-n", self.ns, "exec", self.pod, "--", *self._probe("HN_SMOKE_LAYOUT_CMD")])
        v = r.out.strip()
        return v if r.rc == 0 and v in ("saved", "older") else "unknown"


# ---------------------------------------------------------------- fixture Env (offline)


class AgentModel:
    """Deterministic model of per-agent pane/process/PVC/conversation state for fixture mode and the simulation.

    Replays recorded shapes (`cfg`, from fixtures/env.json); it observes nothing. `faults` break exactly one
    behaviour each so the matching step can be shown to fail (negative controls): reconnect_crosswire,
    reconnect_restarts_agent, attach_kill_new_pane, d7_disturbs, forced_delete_kills_agent, workspace_split,
    pvc_shared, pvc_unbound, conversation_lost, layout_unknown.
    """

    def __init__(self, cfg: dict[str, Any], faults: Sequence[str] = ()) -> None:
        self.c, self.f = cfg, set(faults)
        self.agents: dict[str, AgentObs] = {}
        self.idx: dict[str, int] = {}
        self.n = 0
        self.pod_deletions = 0
        self.gen = 0

    def adopt(self, sandbox: str) -> None:
        i, self.n = self.n, self.n + 1
        self.idx[sandbox] = i
        ws = str(self.c["workspace"]) + ("-split" if "workspace_split" in self.f and i == 1 else "")
        self.agents[sandbox] = AgentObs(f"{self.c['pane_prefix']}{i}", ws, self.c["started"][i % len(self.c["started"])])

    def release(self, sandbox: str) -> None:
        self.agents.pop(sandbox, None)
        if "d7_disturbs" in self.f:
            self._restart_first()

    def _restart_first(self) -> None:
        self.gen += 1
        first = min(self.agents, key=lambda k: self.idx[k], default=None)
        if first:
            o = self.agents[first]
            self.agents[first] = AgentObs(o.pane, o.workspace, f"restarted-{self.gen}")

    def obs(self, sandbox: str) -> AgentObs | None:
        return self.agents.get(sandbox)

    def reconnect(self) -> None:
        if "reconnect_crosswire" in self.f and len(self.agents) >= 2:
            a, b = sorted(self.agents, key=lambda k: self.idx[k])[:2]
            self.agents[a], self.agents[b] = (AgentObs(self.agents[b].pane, self.agents[a].workspace, self.agents[a].started),
                                              AgentObs(self.agents[a].pane, self.agents[b].workspace, self.agents[b].started))
        if "reconnect_restarts_agent" in self.f:
            self._restart_first()

    def kill_attach_child(self, sandbox: str) -> None:
        o = self.agents[sandbox]
        if "attach_kill_new_pane" in self.f:
            self.agents[sandbox] = AgentObs(o.pane + "-new", o.workspace, o.started)

    def force_delete(self) -> None:
        self.pod_deletions += 1
        if "forced_delete_kills_agent" in self.f:
            self._restart_first()

    def pvc(self, sandbox: str) -> PvcObs:
        i = self.idx[sandbox]
        return PvcObs(f"{self.c['pvc_prefix']}{0 if 'pvc_shared' in self.f and i == 1 else i}", not ("pvc_unbound" in self.f and i == 1))

    def conv(self, sandbox: str) -> ConvObs:
        i = self.idx[sandbox]
        return ConvObs("lost" if "conversation_lost" in self.f and i == 1 else "resumes", f"{self.c['conv_prefix']}{i}")

    def layout(self) -> str:
        return "unknown" if "layout_unknown" in self.f else str(self.c["forced_layout"])


DEFAULT_MODEL_CFG: dict[str, Any] = {"workspace": "ws-1", "pane_prefix": "pane-", "pvc_prefix": "pvc-", "conv_prefix": "conv-",
                                     "started": ["2026-01-01T00:00:01Z", "2026-01-01T00:00:02Z", "2026-01-01T00:00:03Z",
                                                 "2026-01-01T00:00:04Z"], "forced_layout": "older"}


class FixtureEnv:
    """Env actions replayed from tests/smoke/fixtures/env.json; nothing here touches a cluster.

    `state` is the stub world's state file (HN_STUB_STATE): `make_dirty` records the dirty tree there so that the
    replayed work probe of that sandbox reports it (the real dirtying is an in-sandbox exec in live mode).
    """

    mode = "fixture"

    def __init__(self, path: Path | None = None, state: Path | None = None, faults: Sequence[str] = ()) -> None:
        self.d = json.loads((path or Path(__file__).resolve().parent / "fixtures" / "env.json").read_text(encoding="utf-8"))
        self.model = AgentModel(self.d["continuity"], faults)
        self.state = state
        self.upgraded = False
        self.pushed = False
        self.restarts = 0

    def adopt(self, sandbox: str) -> None:
        self.model.adopt(sandbox)

    def release(self, sandbox: str) -> None:
        self.model.release(sandbox)

    def agent_obs(self, sandbox: str) -> AgentObs | None:
        return self.model.obs(sandbox)

    def pvc_bound(self, sandbox: str) -> PvcObs:
        return self.model.pvc(sandbox)

    def conversation_resumes(self, sandbox: str) -> ConvObs:
        return self.model.conv(sandbox)

    def client_reconnect(self) -> None:
        self.model.reconnect()

    def kill_attach_child(self, sandbox: str) -> None:
        self.model.kill_attach_child(sandbox)

    def force_delete_herdr_pod(self) -> None:
        self.restarts += 1
        self.model.force_delete()

    def forced_delete_layout(self) -> str:
        return self.model.layout()

    def restart_herdr(self) -> None:
        self.restarts += 1

    def herdr_pod_uid(self) -> str | None:
        return f"uid-{self.restarts}"

    def previous_herdr_digest(self) -> str | None:
        return str(self.d["herdr_digest_before"])

    def upgrade_herdr_image(self) -> str:
        self.upgraded = True
        return str(self.d["herdr_digest_after"])

    def egress_attempt(self, sandbox: str, *, control: bool = False) -> Egress:
        d = self.d["egress_control" if control else "egress"]
        return Egress(d["state"], d["detail"])

    def audit_events(self, since: str, sandboxes: Sequence[str]) -> list[AuditEvent]:
        return [AuditEvent(e["principal"], e["verb"], sandboxes[e["slot"] % len(sandboxes)] if sandboxes else "")
                for e in self.d["audit"]]

    def commit_and_push(self, sandbox: str, marker: str, branch: str) -> bool:
        self.pushed = True
        return True

    def marker_present(self, sandbox: str, marker: str) -> bool:
        return self.pushed

    def make_dirty(self, sandbox: str) -> None:
        if self.state is None:
            raise Blocked("fixture mode needs the stub world state file to record a dirty tree")
        st = json.loads(self.state.read_text(encoding="utf-8"))
        if sandbox not in st["sandboxes"]:
            raise AssertionError(f"cannot dirty {sandbox}: not in the stub world")
        st["sandboxes"][sandbox]["dirty"] = True
        self.state.write_text(json.dumps(st, sort_keys=True), encoding="utf-8")


class FixtureHn(SubprocessHn):
    """Real `hn` with the shared replay stubs first on PATH (fixture mode); config, HOME and the stub world live in tmp."""

    def __init__(self, tmp: Path, faults: Sequence[str] = ()) -> None:
        cfg = tmp / "config.toml"
        cfg.write_text(FIXTURE_CONFIG, encoding="utf-8")
        self.state = tmp / "world.json"
        self.state.write_text(json.dumps({"counter": 0, "sandboxes": {}, "workspaces": [], "faults": list(faults)}), encoding="utf-8")
        self.stub_log = tmp / "stub.log"
        env = {"PATH": f"{ROOT / 'tests' / 'stubs'}{os.pathsep}{os.environ['PATH']}", "HOME": str(tmp),
               "HN_CONFIG": str(cfg), "HN_STUB_FIXTURES": str(ROOT / "tests" / "fixtures"), "HN_STUB_SCENARIO": "default",
               "HN_STUB_STATE": str(self.state), "HN_STUB_LOG": str(self.stub_log),
               "PYTHONPATH": str(ROOT / "platform" / "cli" / "src")}
        super().__init__(env, [sys.executable, "-m", "hn.main"], timeout=60)


FIXTURE_CONFIG = """[gateway]
name = "gw"
workspace = "smokews"
[herdr]
access = "kubectl"
namespace = "hns"
[images]
agent = "registry.example.invalid/agent@sha256:3333333333333333333333333333333333333333333333333333333333333333"
[identity]
operator_principal = "operator"
herdr_principal = "herdr"
principal_argv = ["hn-principal"]
[git]
user_name = "Smoke Fixture"
user_email = "1+smoke@users.noreply.github.com"
[repos.smoke]
url = "https://example.invalid/owner/repo"
"""


def hn_driver(tmp: Path, faults: Sequence[str] = ()) -> FixtureHn:
    return FixtureHn(tmp, faults)


def fixture_env(hn: FixtureHn, faults: Sequence[str] = ()) -> FixtureEnv:
    return FixtureEnv(state=hn.state, faults=faults)
