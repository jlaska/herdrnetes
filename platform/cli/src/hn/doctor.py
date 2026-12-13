"""`hn doctor` (#138): read-only consistency checks in one place.

Checks (each is ok, warn, problem, unknown or skip):
  config            the config loads and validates; a summary of what is and is not configured (no secrets exist in it)
  workspace         gateway.workspace vs the OPENSHELL_WORKSPACE of the hn-attach credential file (when hn can read it)
  credential        expiry, from `credcheck meta` (subprocess; only its exit code is read, its output is never printed)
  image             images.agent digest vs deploy/images.lock.yaml
  gateway           `openshell sandbox list` exit code (reachability and authentication)
  herdr             the Herdr session file can be read and parsed (reachability of the pod or ssh target)

Exit codes (platform/contract/exit-codes.md): 0 every check ok (skips are shown, never counted as ok evidence);
5 a check could not determine its answer (fails closed, wins over 8); 8 any warning or problem.

Read-only: every call through ctx.runner is a read (tests assert zero mutating calls). The one local subprocess,
`credcheck meta`, goes through a separate seam (`local`) because it is not an openshell/kubectl/herdr call.
"""

from __future__ import annotations

import json
import re
import sys
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any, TextIO

from . import config as config_mod
from . import exitcodes as rc
from .config import Config
from .errors import ParseError
from .exitcodes import HnError, sanitize
from .herdrctl import Herdr, parse_registrations
from .lifecycle import Context, credential_file_state, sandbox_list
from .runner import Runner, SubprocessRunner

SCHEMA_VERSION = 1
EXIT_OK, EXIT_UNKNOWN, EXIT_UNHEALTHY = rc.OK, rc.UNKNOWN, 8
OK, WARN, PROBLEM, UNKNOWN, SKIP = "ok", "warn", "problem", "unknown", "skip"

# credcheck exit codes (platform/attach/credcheck): rc -> (status, meaning). Anything else is unknown.
CREDCHECK_MEANING: dict[int, tuple[str, str]] = {
    0: (OK, "expiry metadata present and outside the lead time"),
    12: (UNKNOWN, "expiry metadata missing, malformed or inconsistent (fails closed)"),
    20: (WARN, "inside the rotation lead time: rotate now (still usable)"),
    21: (PROBLEM, "inside the 24 h live-run blackout: no live run may be authorized"),
    22: (PROBLEM, "expired"),
}
_LOCK_ENTRY = re.compile(r"^  ([A-Za-z0-9_.-]+):\s*$")
_LOCK_FIELD = re.compile(r"^    (repository|digest|status):\s*(\S+)\s*$")
_DIGEST = re.compile(r"sha256:[0-9a-f]{64}")


@dataclass(frozen=True)
class Check:
    name: str
    status: str
    detail: str


def parse_images_lock(text: str) -> dict[str, dict[str, str]]:
    """Minimal reader for deploy/images.lock.yaml's `images:` block (stdlib only; no YAML library)."""
    out: dict[str, dict[str, str]] = {}
    cur: dict[str, str] | None = None
    in_images = False
    for ln in text.splitlines():
        if re.match(r"^\S", ln):
            in_images = ln.rstrip() == "images:"
            cur = None
            continue
        if not in_images or ln.lstrip().startswith("#"):
            continue
        m = _LOCK_ENTRY.match(ln)
        if m:
            cur = out.setdefault(m.group(1), {})
            continue
        f = _LOCK_FIELD.match(ln)
        if f and cur is not None:
            cur[f.group(1)] = f.group(2)
    return out


def _config_check(cfg: Config) -> list[Check]:
    notes: list[str] = []
    gaps: list[str] = []
    if not cfg.agent_image:
        gaps.append("images.agent (create will refuse)")
    if not (cfg.principal_argv and cfg.operator_principal and cfg.herdr_principal):
        gaps.append("identity.principal_argv / operator_principal / herdr_principal (mutating verbs will refuse)")
    if cfg.git_user_name is None:
        gaps.append("[git] user identity (hydrate will refuse)")
    if not cfg.repos:
        gaps.append("[repos.*] (create has no alias to use)")
    notes.append(f"workspace={cfg.workspace} herdr.access={cfg.herdr_access} repos={len(cfg.repos)} "
                 f"allowed_flags={len(cfg.allowed_flags)} driver_config={'allowed' if cfg.allow_driver_config else 'refused'}")
    if cfg.allow_driver_config:
        gaps.append("create.allow_driver_config is true (driver-level flags are permitted)")
    if gaps:
        return [Check("config", WARN, "valid; " + "; ".join(notes) + "; not configured or relaxed: " + "; ".join(gaps))]
    return [Check("config", OK, "valid; " + "; ".join(notes))]


def _workspace_check(cfg: Config) -> Check:
    ws, why = credential_file_state(cfg)
    if why == "not-configured":
        return Check("workspace", SKIP, "gateway.credential_file is not set; nothing to compare (set it to enable this check)")
    if ws is None:
        reason = "unreadable" if why == "unreadable" else "does not name exactly one OPENSHELL_WORKSPACE"
        return Check("workspace", UNKNOWN, f"the credential file {reason}; cannot compare with gateway.workspace")
    if ws != cfg.workspace:
        return Check("workspace", PROBLEM, f"gateway.workspace is {cfg.workspace!r} but the hn-attach credential file names "
                                           f"{ws!r}; hn and the panes would act on different workspaces")
    return Check("workspace", OK, f"hn and the credential file both use workspace {cfg.workspace!r}")


def _credential_check(local: Runner, root: Path) -> Check:
    script, meta = root / "platform" / "attach" / "credcheck", root / "deploy" / "credential-meta.yaml"
    if not script.is_file() or not meta.is_file():
        return Check("credential", UNKNOWN, f"credcheck or credential-meta.yaml not found under {root} (use --repo-root)")
    # -I: no user site, no PYTHON* environment, no cwd on sys.path. NOTE: this still EXECUTES the checkout's credcheck.
    res = local.run([sys.executable, "-I", str(script), "meta", str(meta)], timeout=30)
    status, meaning = CREDCHECK_MEANING.get(res.rc, (UNKNOWN, f"credcheck exited {res.rc}"))
    return Check("credential", status, f"credcheck meta rc={res.rc}: {meaning}")  # its output is never echoed


def allowlist_keys(credcheck_text: str, hn_attach_text: str) -> tuple[set[str], set[str]] | None:
    """(keys credcheck accepts, keys hn-attach exports from the credential file); None if either is not recognisable.

    Read as text, never executed: unlike `_credential_check` this runs nothing from the checkout.
    """
    cc = re.search(r"^ALLOWED = \(([^)]*)\)", credcheck_text, re.M)
    ha = re.search(r'^ALLOW="([^"]+)"', hn_attach_text, re.M)
    if not cc or not ha:
        return None
    return set(re.findall(r'"([A-Z][A-Z0-9_]*)"', cc.group(1))), set(ha.group(1).split())


def _allowlist_check(root: Path) -> Check:
    """#114 m9: a key credcheck accepts but hn-attach ignores is silently dropped at runtime."""
    attach = root / "platform" / "attach"
    try:
        keys = allowlist_keys((attach / "credcheck").read_text(encoding="utf-8"), (attach / "hn-attach").read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError):
        return Check("allowlist", UNKNOWN, f"credcheck or hn-attach not readable under {root} (use --repo-root)")
    if keys is None:
        return Check("allowlist", UNKNOWN, "could not recognise the credcheck ALLOWED or hn-attach ALLOW list")
    accepted, exported = keys
    ignored, unvalidated = sorted(accepted - exported), sorted(exported - accepted)
    if ignored:
        return Check("allowlist", PROBLEM, f"credcheck accepts {', '.join(ignored)} but hn-attach ignores it (a value in the file is silently dropped)")
    if unvalidated:
        return Check("allowlist", WARN, f"hn-attach exports {', '.join(unvalidated)} but credcheck rejects it (the file would fail validation)")
    return Check("allowlist", OK, f"credcheck and hn-attach agree on {len(accepted)} credential-file keys")


def _image_check(cfg: Config, root: Path) -> Check:
    if not cfg.agent_image:
        return Check("image", SKIP, "images.agent is not configured")
    lock = root / "deploy" / "images.lock.yaml"
    try:
        entries = parse_images_lock(lock.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError):
        return Check("image", UNKNOWN, f"{lock} not readable as UTF-8 text (use --repo-root)")
    empty = sorted(k for k, e in entries.items() if not e)
    if not entries or empty:
        return Check("image", UNKNOWN, f"{lock}: " + (f"entry {', '.join(empty)} has no recognised fields" if empty else "no image entries found"))
    repo, _, digest = cfg.agent_image.partition("@")
    match = [(k, e) for k, e in entries.items() if e.get("repository") == repo or e.get("digest") == digest]
    if not match:
        return Check("image", WARN, f"images.agent ({digest[:19]}...) is not recorded in images.lock.yaml; the lock and the config can drift")
    key, e = match[0]
    if not e.get("repository") or not _DIGEST.fullmatch(e.get("digest", "")):
        return Check("image", UNKNOWN, f"the lock entry {key} has no readable digest")
    if e.get("digest") != digest:
        return Check("image", PROBLEM, f"images.agent digest {digest[:19]}... differs from the lock entry {key} ({e['digest'][:19]}...)")
    if e.get("status") == "placeholder":
        return Check("image", WARN, f"images.agent matches lock entry {key}, but its status is placeholder (not a published image)")
    return Check("image", OK, f"images.agent matches lock entry {key} ({digest[:19]}...)")


def _gateway_check(ctx: Context) -> Check:
    try:
        rows = sandbox_list(ctx)
    except HnError as e:
        status = UNKNOWN if e.rc == rc.UNKNOWN else PROBLEM
        return Check("gateway", status, sanitize(e.message))
    return Check("gateway", OK, f"`sandbox list` succeeded ({len(rows)} sandbox(es) in workspace {ctx.cfg.workspace})")


def _herdr_check(ctx: Context) -> Check:
    try:
        h = Herdr(ctx.cfg, ctx.runner)
        raw = h.read_session()
    except ParseError as e:
        return Check("herdr", PROBLEM, sanitize(str(e)))
    try:
        regs = parse_registrations(raw)
    except ParseError as e:
        return Check("herdr", UNKNOWN, f"the Herdr session file was read but not understood: {sanitize(str(e))}")
    return Check("herdr", OK, f"session file read ({len(regs)} registration(s))")


def run_checks(ctx: Context, root: Path, local: Runner) -> list[Check]:
    return [*_config_check(ctx.cfg), _workspace_check(ctx.cfg), _credential_check(local, root), _allowlist_check(root), _image_check(ctx.cfg, root),
            _gateway_check(ctx), _herdr_check(ctx)]


def exit_code(checks: Sequence[Check]) -> int:
    if any(c.status == UNKNOWN for c in checks):
        return EXIT_UNKNOWN
    return EXIT_UNHEALTHY if any(c.status in (WARN, PROBLEM) for c in checks) else EXIT_OK


def render(checks: Sequence[Check], code: int) -> str:
    lines = [f"{c.status.upper():<8}{c.name:<11}{c.detail}" for c in checks]
    lines.append("doctor: " + {EXIT_OK: "all checks ok", EXIT_UNKNOWN: "UNKNOWN (a check could not be determined)",
                               EXIT_UNHEALTHY: "WARNINGS OR PROBLEMS"}[code])
    return "\n".join(sanitize(ln) for ln in lines) + "\n"


def _minimal_env() -> dict[str, str]:
    import os
    return {k: v for k, v in os.environ.items() if k in ("PATH", "LANG")}


def run_doctor(config_path: str | None, ctx: Context | None, *, as_json: bool, repo_root: str = ".",
               local: Runner | None = None, out: TextIO | None = None) -> int:
    """Print the report and return the exit code. A config that does not load is itself a reported problem."""
    w = out or sys.stdout
    root = Path(repo_root)
    try:
        if ctx is None:
            ctx = Context(config_mod.load(config_path), SubprocessRunner())
    except config_mod.ConfigError as e:
        checks = [Check("config", PROBLEM, f"configuration error: {e}")]
        code = EXIT_UNHEALTHY
    else:
        checks = run_checks(ctx, root, local or SubprocessRunner(_minimal_env()))
        code = exit_code(checks)
    if as_json:
        doc: dict[str, Any] = {"schema_version": SCHEMA_VERSION, "ok": code == EXIT_OK, "checks": [c.__dict__ for c in checks]}
        w.write(json.dumps(doc, indent=2, sort_keys=True) + "\n")
    else:
        w.write(render(checks, code))
    return code
