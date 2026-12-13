"""Lifecycle: create, list, attach, delete (design 3.2-3.4). Every external call goes through ctx.runner.

Each command function returns an exit code (platform/contract/exit-codes.md) and prints to stdout/stderr;
expected refusals are HnError(rc, message) and never a traceback. Mutating verbs run the identity guard first.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import sys
import time
from collections.abc import Callable, Sequence
from dataclasses import asdict, dataclass, is_dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import Any, Protocol

from . import exitcodes as rc
from .config import Config, ConfigError, check_create_argv, check_ident
from .errors import ParseError
from .exitcodes import HnError, sanitize
from .herdrctl import HalfPane, Herdr, Registration
from .naming import NamingError, generate, is_scheme_name, is_valid_attach_name, slugify, validate
from .openshell import (
    SandboxInfo,
    SandboxRow,
    checked,
    parse_name_limit_error,
    parse_sandbox_get,
    parse_sandbox_list,
)
from .runner import Runner


def _utc_now() -> str:
    return datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


@dataclass(frozen=True)
class Context:
    cfg: Config
    runner: Runner
    sleep: Callable[[float], None] = time.sleep
    monotonic: Callable[[], float] = time.monotonic
    now: Callable[[], str] = _utc_now
    audit_path: str | None = None  # overrides cfg.audit_log (tests)


class RepoApi(Protocol):
    """What E needs from workstream G (module hn.repo or hn.repo.FakeRepo)."""

    def hydrate(self, ctx: Context, name: str, alias: str, branch: str | None = None) -> None: ...
    def probe(self, ctx: Context, name: str) -> Any: ...


def build_create_argv(cfg: Config, name: str, providers: list[str], command: Sequence[str] = ()) -> list[str]:
    """Build the `openshell sandbox create` argv from config only; user input never becomes a raw flag."""
    if cfg.agent_image is None:
        raise ValueError("images.agent is not configured")
    validate(name)
    argv = ["openshell", "sandbox", "create", "--workspace", cfg.workspace, "--name", name, "--from", cfg.agent_image]
    for p in providers:
        check_ident(p, "provider")
        argv += ["--provider", p]
    check_create_argv(cfg, argv)
    if command:
        argv += ["--", *command]
    return argv


# ---------------------------------------------------------------- helpers

def err(msg: str) -> None:
    print(sanitize(msg), file=sys.stderr)


def out(msg: str) -> None:
    print(sanitize(msg))


def out_json(data: Any) -> None:
    """JSON output: json.dumps escapes control characters itself (ensure_ascii), so it is not flattened."""
    print(json.dumps(data, indent=2))


def _os(cfg: Config, *args: str) -> list[str]:
    return ["openshell", *args[:2], "--workspace", cfg.workspace, *args[2:]]


def sandbox_list(ctx: Context) -> list[SandboxRow]:
    res = ctx.runner.run(_os(ctx.cfg, "sandbox", "list"), timeout=60)
    if res.rc != 0:
        raise HnError(rc.GATEWAY, f"sandbox list failed (rc={res.rc}): {res.stderr.strip()[:200]}")
    try:
        rows = parse_sandbox_list(res.stdout, res.stderr)
    except ParseError as e:
        raise HnError(rc.UNKNOWN, f"cannot parse the sandbox list (failing closed): {e}") from e
    return rows


def sandbox_get(ctx: Context, name: str) -> SandboxInfo:
    res = ctx.runner.run(_os(ctx.cfg, "sandbox", "get", "-o", "json", "--", name), timeout=60)
    try:
        return parse_sandbox_get(checked(res, "sandbox get"))
    except ParseError as e:
        raise HnError(rc.UNKNOWN, f"cannot read the state of {name}: {e}") from e


def require_name(name: str, cfg: Config) -> str:
    if not name.startswith(cfg.prefix + "-") or not is_valid_attach_name(name):
        raise HnError(rc.GUARD, f"invalid sandbox name {name!r}: must match the attach rule "
                                f"^{cfg.prefix}-[a-z0-9-]{{1,16}}$ (at most 19 characters)")
    return name


def identity_guard(ctx: Context) -> str:
    """Refuse mutating verbs unless the active principal is known and is not Herdr's (fail closed, design 3.4)."""
    c = ctx.cfg
    if not c.principal_argv:
        raise HnError(rc.GUARD, "identity guard: identity.principal_argv is not configured, so the active principal "
                                "cannot be determined (refusing)")
    if not c.herdr_principal or not c.operator_principal:
        raise HnError(rc.GUARD, "identity guard: identity.operator_principal and identity.herdr_principal must both be "
                                "configured (positive allowlist; refusing)")
    res = ctx.runner.run(list(c.principal_argv), timeout=30)
    lines = [ln.strip() for ln in res.stdout.splitlines() if ln.strip()]
    if res.rc != 0 or len(lines) != 1:
        raise HnError(rc.GUARD, "identity guard: the active principal could not be determined (refusing)")
    who = lines[0]
    if who == c.herdr_principal:
        raise HnError(rc.GUARD, "identity guard: the active principal is the Herdr principal; mutating verbs must "
                                "run as the human operator (refusing)")
    if who != c.operator_principal:
        raise HnError(rc.GUARD, "identity guard: the active principal is not the configured operator principal (refusing)")
    return who


def credential_workspace(cfg: Config) -> str | None:
    """The OPENSHELL_WORKSPACE the hn-attach credential file names, when hn can read it and it names exactly one.

    None when no file is configured, it is unreadable, or it does not name exactly one workspace (callers that need
    to tell these apart use `credential_file_state`). The value is a workspace name, never a secret.
    """
    return credential_file_state(cfg)[0]


def credential_file_state(cfg: Config) -> tuple[str | None, str]:
    """(workspace or None, reason): reason is "" when found, else "not-configured", "unreadable" or "no-single-value"."""
    path = cfg.credential_file
    if not path:
        return None, "not-configured"
    try:
        lines = Path(os.path.expanduser(path)).read_text(encoding="utf-8").splitlines()
    except (OSError, UnicodeDecodeError):
        return None, "unreadable"
    vals = [ln.split("=", 1)[1].strip() for ln in lines if ln.startswith("OPENSHELL_WORKSPACE=")]
    return (vals[0], "") if len(vals) == 1 else (None, "no-single-value")


def warn_workspace_mismatch(ctx: Context) -> None:
    """Warn if the credential file (when hn can see it) names a different workspace than gateway.workspace."""
    ws = credential_workspace(ctx.cfg)
    if ws is not None and ws != ctx.cfg.workspace:
        err(f"hn: WARNING gateway.workspace is {ctx.cfg.workspace!r} but the hn-attach credential file names "
            f"{ws!r}; hn and the panes would act on different workspaces")


def _registrations(herdr: Herdr) -> list[Registration]:
    try:
        return herdr.registrations()
    except ParseError as e:
        raise HnError(rc.UNKNOWN, f"cannot read Herdr registrations: {e}") from e


def _cleanup(items: list[str]) -> int:
    err("partial failure; remaining cleanup:")
    for i in items:
        err(f"  - {i}")
    return rc.PARTIAL


# ---------------------------------------------------------------- create

def create(ctx: Context, repo: RepoApi, alias: str, branch: str | None = None, name_hint: str | None = None) -> int:
    cfg = ctx.cfg
    if alias not in cfg.repos:
        raise HnError(rc.USAGE, f"unknown repo alias {alias!r}; configured: {', '.join(sorted(cfg.repos)) or '(none)'}")
    if branch is not None and not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._/-]{0,100}", branch):
        raise HnError(rc.USAGE, f"invalid branch name {branch!r}")
    providers = [cfg.inference_provider] if cfg.inference_provider else []
    herdr = _herdr(ctx)
    identity_guard(ctx)
    warn_workspace_mismatch(ctx)
    name = ""
    for attempt in range(3):  # collision retry: regenerate against a fresh list if the gateway reports a clash
        existing = {r.name for r in sandbox_list(ctx)}
        try:
            name = generate(name_hint or alias, existing)
            argv = build_create_argv(cfg, name, providers, ["hn-launch"])
        except (NamingError, ValueError, ConfigError) as e:
            raise HnError(rc.GUARD if isinstance(e, ConfigError) else rc.USAGE, f"cannot build the create command: {e}") from e
        res = ctx.runner.run(argv, timeout=300)
        if res.rc == 0:
            break
        try:
            lim = parse_name_limit_error(res.stderr)
            raise HnError(rc.GUARD, f"the gateway refused the name ({lim.length} > {lim.limit} characters)")
        except ParseError:
            pass
        if "already exists" in res.stderr.lower() and attempt < 2:
            continue
        raise HnError(rc.GATEWAY, f"sandbox create failed (rc={res.rc}): {res.stderr.strip()[:200]}")
    else:
        raise HnError(rc.GATEWAY, "sandbox create kept colliding with existing names")
    # From here the sandbox exists: any failure is a partial failure with a cleanup list.
    left = [f"sandbox {name} exists (not deleted automatically); inspect it, then `hn delete {name}`"]
    try:
        info = _wait_ready(ctx, name)
        repo.hydrate(ctx, name, alias, branch=branch)
        info = sandbox_get(ctx, name)  # identity baseline after hydration
        pane = _register_pane(ctx, herdr, alias, name, _started_ms(info))
    except HnError as e:
        err(f"hn create: {e.message}")
        return _cleanup(left + e.leftovers)
    except Exception as e:  # hydrate (workstream G) or an unexpected failure
        err(f"hn create: {type(e).__name__}: {e}")
        return _cleanup(left)
    out(f"created {name} (repo {alias}, main process started {info.main_process_started_at_ms}, pane {pane})")
    return rc.OK


def _herdr(ctx: Context) -> Herdr:
    try:
        return Herdr(ctx.cfg, ctx.runner)
    except ParseError as e:
        raise HnError(rc.USAGE, str(e)) from e


def _wait_ready(ctx: Context, name: str) -> SandboxInfo:
    deadline = ctx.monotonic() + ctx.cfg.ready_timeout_s
    last = "unknown"
    while True:
        res = ctx.runner.run(_os(ctx.cfg, "sandbox", "get", "-o", "json", "--", name), timeout=60)
        if res.rc == 0:
            try:
                info = parse_sandbox_get(res.stdout)
            except ParseError as e:
                raise HnError(rc.UNKNOWN, f"unreadable sandbox state: {e}") from e
            last = info.phase
            if info.phase == "Ready":
                return info
            if info.phase == "Error":
                raise HnError(rc.UNKNOWN, f"sandbox {name} entered phase Error")
        if ctx.monotonic() >= deadline:
            raise HnError(rc.UNKNOWN, f"sandbox {name} not Ready within {ctx.cfg.ready_timeout_s}s (last phase {last})")
        ctx.sleep(ctx.cfg.ready_poll_s)


def _started_ms(info: SandboxInfo) -> int:
    """A Ready sandbox always reports its start instant (parser-enforced); anything else is not attachable."""
    if info.main_process_started_at_ms is None:
        raise HnError(rc.UNKNOWN, f"sandbox {info.name or '?'} reports no start instant; not attaching")
    return info.main_process_started_at_ms


def _register_pane(ctx: Context, herdr: Herdr, alias: str, name: str, ms: int) -> str:
    try:
        regs = herdr.registrations()
        for r in regs:
            if r.sandbox == name:  # dedupe: one pane per sandbox name
                return r.ref or r.pane
        wss = herdr.workspaces()
        existing = next((w for w in wss if w.name == alias), None)
        return herdr.open_pane(alias, name, ms, existing)
    except HalfPane as e:
        raise HnError(rc.PARTIAL, f"Herdr pane registration failed: {e}",
                      [f"Herdr pane {e.pane} was created but not set up; close it: herdr pane close {e.pane}"]) from e
    except ParseError as e:
        raise HnError(rc.PARTIAL, f"Herdr pane registration failed: {e}") from e


# ---------------------------------------------------------------- list

def list_sandboxes(ctx: Context, as_json: bool = False) -> int:
    rows = [r for r in sandbox_list(ctx) if r.name.startswith(ctx.cfg.prefix + "-")]
    regs = _registrations(_herdr(ctx))
    by = {r.sandbox: r for r in regs}
    entries = [{"name": r.name, "phase": r.phase, "registered": r.name in by,
                "pane": (by[r.name].ref or by[r.name].pane) if r.name in by else None,
                "workspace": by[r.name].workspace if r.name in by else None} for r in rows]
    known = {r.name for r in rows}
    for r in regs:
        if r.sandbox not in known:
            entries.append({"name": r.sandbox, "phase": None, "registered": True, "pane": r.ref or r.pane,
                            "workspace": r.workspace})
    if as_json:
        out_json(entries)
    else:
        out(f"{'NAME':<20} {'PHASE':<12} {'PANE':<10} WORKSPACE")
        for e in entries:
            note = "" if e["phase"] else "  (registration without sandbox)"
            out(f"{e['name']:<20} {e['phase'] or '-':<12} {e['pane'] or '-':<10} {e['workspace'] or '-'}{note}")
    return rc.OK


# ---------------------------------------------------------------- attach

def attach(ctx: Context, name: str) -> int:
    require_name(name, ctx.cfg)
    herdr = _herdr(ctx)
    info = sandbox_get(ctx, name)
    if info.phase != "Ready":
        raise HnError(rc.UNKNOWN, f"sandbox {name} is in phase {info.phase}, not Ready; not attaching")
    mine = [r for r in _registrations(herdr) if r.sandbox == name]
    for r in mine:
        if r.started_ms != info.main_process_started_at_ms:
            raise HnError(rc.GUARD, f"identity mismatch: {name} was registered at {r.started_ms} but its main process "
                                    f"now started at {info.main_process_started_at_ms} (restarted or replaced); "
                                    "hn-attach would refuse with exit 11. Not attaching; remove the stale pane first.")
    if mine:
        out(f"{name} already registered (pane {mine[0].ref or mine[0].pane}); nothing to do")
        return rc.OK
    pane = _register_pane(ctx, herdr, _alias_for(ctx.cfg, name), name, _started_ms(info))
    out(f"attached {name} (pane {pane})")
    return rc.OK


def _alias_for(cfg: Config, name: str) -> str:
    """Herdr workspace label for a re-opened pane: the repo alias whose slug is in the name, else the slug."""
    parts = name.split("-")
    slug = parts[1] if len(parts) >= 3 else name
    for a in cfg.repos:
        try:
            if slugify(a) == slug:
                return a
        except NamingError:
            continue
    return slug


# ---------------------------------------------------------------- delete

def _probe_causes(p: Any) -> tuple[bool, list[str]]:
    """(unknown?, causes). Unknown = the state could not be established (rc 5); else at risk (rc 4)."""
    unknown: list[str] = []
    risk: list[str] = []
    if getattr(p, "schema_version", None) != 1:
        unknown.append("probe schema version mismatch")
    if not getattr(p, "complete", False):
        unknown.append("probe did not complete")
    if not getattr(p, "git_available", False):
        unknown.append("git is not available in the sandbox")
    paths = {r.path for r in p.repos}
    for rp in p.recorded_repos:
        if rp not in paths:
            unknown.append(f"recorded repository {rp} was not found")
    for r in p.repos:
        if r.error is not None:
            unknown.append(f"{r.path}: probe error: {r.error}")
        if r.untracked is None:  # defence in depth: unknown is never "no untracked files"
            unknown.append(f"{r.path}: untracked file count is unknown")
        elif r.untracked:
            risk.append(f"{r.path}: {r.untracked} untracked file(s)")
        if r.unpushed is None:
            unknown.append(f"{r.path}: unpushed commit count is unknown")
        if r.dirty:
            risk.append(f"{r.path}: uncommitted or untracked changes")
        if r.unpushed:  # None was handled as unknown above
            risk.append(f"{r.path}: {r.unpushed} unpushed commit(s)")
        if r.stash:
            risk.append(f"{r.path}: {r.stash} stash entr{'y' if r.stash == 1 else 'ies'}")
        if r.in_progress:
            risk.append(f"{r.path}: merge/rebase/cherry-pick in progress")
        if not r.has_remote:
            risk.append(f"{r.path}: no remote configured (work exists only here)")
    return (not risk, unknown + risk) if (unknown or risk) else (False, [])


def _audit(ctx: Context, name: str, verdict: str, evidence: str) -> None:
    path = Path(os.path.expanduser(ctx.audit_path or ctx.cfg.audit_log))
    digest = hashlib.sha256(evidence.encode()).hexdigest()
    line = f"{ctx.now()} delete-override name={name} verdict={verdict} evidence_sha256={digest}\n"
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("a", encoding="utf-8") as f:
            f.write(line)
    except OSError as e:
        raise HnError(rc.GUARD, f"cannot append the local audit line ({e.strerror}); refusing to discard work") from e


def delete(ctx: Context, repo: RepoApi, name: str, discard: bool = False, confirm: str | None = None) -> int:
    cfg = ctx.cfg
    require_name(name, cfg)
    if confirm is not None and not discard:
        raise HnError(rc.USAGE, "--confirm is only valid together with --discard-unpushed-work")
    if discard and confirm is None:
        raise HnError(rc.USAGE, f"--discard-unpushed-work requires --confirm {name}")
    if discard and confirm != name:
        raise HnError(rc.GUARD, "--confirm does not match the sandbox name exactly; nothing was changed")
    herdr = _herdr(ctx)
    identity_guard(ctx)
    warn_workspace_mismatch(ctx)

    verdict = "clean"
    evidence = ""
    causes: list[str] = []
    rcode = rc.OK
    probe: Any = None
    res = ctx.runner.run(_os(cfg, "sandbox", "get", "-o", "json", "--", name), timeout=60)
    state: SandboxInfo | None = None
    try:
        state = parse_sandbox_get(checked(res, "sandbox get"))
    except ParseError as e:
        if res.rc != 0 and _confirmed_gone(ctx, name, res.stderr):
            return _delete_stale(ctx, herdr, name)
        causes, rcode, verdict = [f"sandbox state could not be read: {e}"], rc.UNKNOWN, "unknown"
    if state is not None and state.phase != "Ready":
        extra = (" The workload was lost (Error phase); work may still be on the sandbox volume and is only "
                 "recoverable by the operator.") if state.phase == "Error" else ""
        causes, rcode, verdict = [f"sandbox phase is {state.phase}, not Ready, so it cannot be probed.{extra}"], rc.UNKNOWN, "unknown"
    if state is not None and state.phase == "Ready":
        try:
            probe = repo.probe(ctx, name)
        except Exception as e:  # unreachable sandbox, timeout, unparseable output, unimplemented probe
            causes, rcode, verdict = [f"deletion-protection probe failed: {type(e).__name__}: {e}"], rc.UNKNOWN, "unknown"
        else:
            try:
                # defence in depth: the risk is recomputed from the fields as well as taken from `clean`
                unk, causes = _probe_causes(probe)
                if not probe.clean and not causes:
                    causes, unk = ["probe result is not clean for an unrecognised reason"], True
                if causes:
                    rcode, verdict = (rc.UNKNOWN, "unknown") if unk else (rc.AT_RISK, "at-risk")
                evidence = _canon(probe)
            except Exception as e:  # a result of the wrong shape is never treated as clean
                causes, rcode, verdict = [f"probe result unusable: {type(e).__name__}: {e}"], rc.UNKNOWN, "unknown"
    um = getattr(probe, "unmanaged_files", None) if probe is not None else None
    if not isinstance(um, int) or isinstance(um, bool):
        err(f"hn delete: warning: files under /sandbox outside any repository could not be counted; any such files will be destroyed with {name}")
    elif um > 0:
        err(f"hn delete: warning: {um} file(s) under /sandbox outside any repository will be destroyed with {name} (not covered by the push check)")
    if rcode != rc.OK:
        if not discard:
            err(f"hn delete: refusing to delete {name}: {'work is at risk' if rcode == rc.AT_RISK else 'state is unknown'}")
            for c in causes:
                err(f"  - {c}")
            err(f"to discard anyway: hn delete {name} --discard-unpushed-work --confirm {name}")
            return rcode
        out(f"discarding {name}; the following will be lost or could not be ruled out:")
        for c in causes:
            out(f"  - {c}")
    if state is not None:  # TOCTOU: the identity probed must still be the identity deleted (residual window: see runbook)
        again = ctx.runner.run(_os(cfg, "sandbox", "get", "-o", "json", "--", name), timeout=60)
        try:
            now = parse_sandbox_get(checked(again, "sandbox get"))
        except ParseError as e:
            err(f"hn delete: {name} could not be re-read just before deleting ({e}); nothing was changed")
            return rc.UNKNOWN
        if (now.phase, now.main_process_started_at_ms) != (state.phase, state.main_process_started_at_ms):
            err(f"hn delete: {name} changed between the probe and the delete (phase or main process); nothing was changed")
            return rc.UNKNOWN
    if rcode != rc.OK:
        _audit(ctx, name, verdict, evidence or "\n".join(causes))
    return _do_delete(ctx, herdr, name)


def _canon(probe: Any) -> str:
    data = asdict(probe) if is_dataclass(probe) and not isinstance(probe, type) else probe
    return json.dumps(data, sort_keys=True, separators=(",", ":"), default=str)


def _names_missing_sandbox(stderr: str, name: str) -> bool:
    """The gateway text says THIS sandbox is not found (NotFound shape STUB-DERIVED, not live-captured).

    "workspace not found", "gateway X not found", "certificate not found" or "command not found" never match: the
    line must mention a sandbox, the exact name and a not-found phrase.
    """
    n = rf"(?<![\w-]){re.escape(name)}(?![\w-])"
    for line in stderr.splitlines():
        if re.search(rf"sandbox\b[^\n]*{n}[^\n]*not ?found|not ?found[^\n]*sandbox\b[^\n]*{n}", line, re.IGNORECASE):
            return True
    return False


def _confirmed_gone(ctx: Context, name: str, stderr: str) -> bool:
    """Absent only if the error names this sandbox AND a successful `sandbox list` in the same workspace lacks it."""
    if not _names_missing_sandbox(stderr, name):
        return False
    res = ctx.runner.run(_os(ctx.cfg, "sandbox", "list"), timeout=60)
    if res.rc != 0:
        return False
    try:
        return name not in {r.name for r in parse_sandbox_list(res.stdout, res.stderr)}
    except ParseError:
        return False


def _delete_stale(ctx: Context, herdr: Herdr, name: str) -> int:
    out(f"{name} no longer exists on the gateway; nothing can be lost; removing its leftover provider and pane")
    return _do_delete(ctx, herdr, name, delete_sandbox=False)


def _do_delete(ctx: Context, herdr: Herdr, name: str, delete_sandbox: bool = True) -> int:
    cfg = ctx.cfg
    regs: list[Registration] = []
    left: list[str] = []
    try:
        regs = [r for r in herdr.registrations() if r.sandbox == name]
    except ParseError as e:
        left.append(f"Herdr registrations could not be read ({e}); close any pane for {name} by hand")
    if delete_sandbox:
        res = ctx.runner.run(_os(cfg, "sandbox", "delete", name), timeout=120)
        if res.rc != 0:
            err(f"hn delete: sandbox delete failed (rc={res.rc}): {res.stderr.strip()[:200]}; nothing else was changed")
            return rc.GATEWAY
    provider = f"{name}-g"
    if is_scheme_name(name):
        pr = ctx.runner.run(_os(cfg, "provider", "delete", provider), timeout=60)
        if pr.rc != 0 and "not found" not in pr.stderr.lower():
            left.append(f"openshell provider delete {provider}   (rc={pr.rc})")
    for r in regs:
        if r.ref is None:
            left.append(f"close the Herdr pane registered for {name} (workspace {r.workspace or 'default'}, key {r.pane})")
            continue
        try:
            herdr.close_pane(r.ref)
        except ParseError as e:
            left.append(f"herdr pane close {r.ref}   ({e})")
    if left:
        out(f"deleted sandbox {name}")
        return _cleanup(left)
    out(f"deleted {name}")
    return rc.OK
