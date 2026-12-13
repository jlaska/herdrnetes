"""Operator-side client for hn-hydrate and hn-probe: argv-only `openshell sandbox exec` through the Runner.

Everything here fails closed: any exec failure, timeout, non-zero rc, truncated or malformed JSON, schema
mismatch or trailing garbage raises ProbeUnknown, which callers must treat as "unknown" (exit code 5).
"""

from __future__ import annotations

import json
import os
import re

from ..errors import ParseError
from ..lifecycle import Context
from ..naming import validate
from ..runner import Result
from . import ProbeResult, parse_probe

EXIT_AT_RISK = 4
EXIT_UNKNOWN = 5
EXIT_USAGE = 2
EXIT_GUARD = 3
EXIT_GATEWAY = 6
EXIT_PARTIAL = 7  # git operation failed inside the sandbox: report, nothing changed outside it

_ALIAS_RE = re.compile(r"[a-z0-9][a-z0-9._-]{0,39}")
_NOREPLY_RE = re.compile(r"(?:[0-9]+\+)?[A-Za-z0-9][A-Za-z0-9-]*@users\.noreply\.github\.com")


class ProbeUnknown(Exception):
    """The protection state could not be determined (fail closed; refused exactly like at-risk)."""


class HydrateError(Exception):
    """`rc` follows the hn-hydrate contract: 2 usage/identity not configured, 3 refusal, 4 git/exec failure."""

    def __init__(self, message: str, rc: int = 4) -> None:
        super().__init__(message)
        self.rc = rc


def _exec_argv(ctx: Context, name: str, command: list[str], timeout_s: int) -> list[str]:
    validate(name)
    return [
        "openshell", "-g", ctx.cfg.gateway_name, "sandbox", "exec", "--workspace", ctx.cfg.workspace, name,
        "--no-tty", "--no-login-shell", "--timeout", str(timeout_s), "--", *command,
    ]


# --- probe client ------------------------------------------------------------------------------------------------
# Parsing is the single strict parser `hn.repo.parse_probe` (platform/contract/probe-schema.json).


def probe(ctx: Context, name: str, *, verify_remote: bool = False) -> ProbeResult:
    """Run hn-probe in the sandbox. Read-only. Raises ProbeUnknown for every failure mode.

    `verify_remote=True` (the delete path, when a git credential is available) adds `--verify-remote`:
    the probe contacts the remote and cross-checks branch tips, so stale tracking refs cannot hide unpushed work.
    """
    cfg = ctx.cfg
    # Bare `hn-probe` (default scan root /sandbox) is the form hn.mutation classifies as read-only; flags are only
    # added when configured or requested (see the PR: mutation.read_only_remote_command should allow them).
    cmd = ["hn-probe"]
    if tuple(cfg.scan_roots) != ("/sandbox",):
        for root in cfg.scan_roots:
            cmd += ["--scan-root", root]
    if verify_remote:
        cmd += ["--verify-remote", "--remote-timeout", str(max(5, cfg.probe_timeout_s // 3))]
    try:
        argv = _exec_argv(ctx, name, cmd, cfg.probe_timeout_s)
        res: Result = ctx.runner.run(argv, timeout=cfg.probe_timeout_s + 15)
    except (ValueError, OSError) as e:
        raise ProbeUnknown(f"probe could not be run: {e}") from e
    if res.rc != 0:
        raise ProbeUnknown(f"hn-probe exec failed (rc={res.rc}): {res.stderr.strip()[:200]}")
    try:
        return parse_probe(res.stdout)
    except ParseError as e:
        raise ProbeUnknown(str(e)) from e


# --- hydration ----------------------------------------------------------------------------------------------


def hydrate(ctx: Context, name: str, alias: str, *, branch: str | None = None,
            git_user_name: str | None = None, git_user_email: str | None = None) -> None:
    """Idempotently hydrate `alias` (from config) into the sandbox. Raises HydrateError on any failure.

    Identity: explicit arguments, then config `[git] user_name/user_email`, then HN_GIT_USER_NAME /
    HN_GIT_USER_EMAIL (a noreply address; hn-hydrate refuses others). No credential is passed: the transport authenticates
    through whatever the sandbox provides (docs/design/git-credential-delivery.md).
    """
    repo = ctx.cfg.repos.get(alias)
    if repo is None:
        raise HydrateError(f"unknown repo alias {alias!r} (not in config)", 3)
    if not _ALIAS_RE.fullmatch(alias):
        raise HydrateError(f"invalid repo alias {alias!r}", 3)
    uname = git_user_name or ctx.cfg.git_user_name or os.environ.get("HN_GIT_USER_NAME")
    uemail = git_user_email or ctx.cfg.git_user_email or os.environ.get("HN_GIT_USER_EMAIL")
    if not uname or not uemail:
        raise HydrateError("git identity not configured (config [git] user_name/user_email, or HN_GIT_USER_NAME / "
                           "HN_GIT_USER_EMAIL)", 2)
    if not _NOREPLY_RE.fullmatch(uemail):
        raise HydrateError("refusing git identity: only a GitHub noreply address is allowed", 3)
    cmd = ["hn-hydrate", "--url", repo.url, "--alias", alias, "--user-name", uname, "--user-email", uemail,
           "--branch", branch or repo.default_branch]
    try:
        argv = _exec_argv(ctx, name, cmd, 600)
        res = ctx.runner.run(argv, timeout=615)
    except ValueError as e:
        raise HydrateError(f"invalid sandbox name: {e}", 3) from e
    except OSError as e:
        raise HydrateError(f"hydrate could not be run: {e}", 6) from e
    if res.rc != 0:
        # script rc 2/3/4 pass through; anything else (exec failure, timeout, 127) is a gateway-side failure
        rc = res.rc if res.rc in (2, 3, 4) else 6
        raise HydrateError(f"hn-hydrate failed (rc={res.rc}): {res.stderr.strip()[:200]}", rc)


# --- subcommand handlers (workstream E wires argparse to these) ---------------------------------------------


def repo_hydrate_cmd(ctx: Context, name: str, alias: str, branch: str | None = None) -> tuple[int, str]:
    """`hn repo hydrate <name> <alias> [--branch B]` -> (exit code, message for stdout/stderr)."""
    try:
        hydrate(ctx, name, alias, branch=branch)
    except HydrateError as e:
        return {2: EXIT_USAGE, 3: EXIT_GUARD, 4: EXIT_PARTIAL}.get(e.rc, EXIT_GATEWAY), str(e)
    return 0, f"hydrated {alias} in {name}"


def repo_status_cmd(ctx: Context, name: str, as_json: bool = False, verify_remote: bool = False) -> tuple[int, str]:
    """`hn repo status <name> [--json]`: read-only report; 0 clean, 4 at risk, 5 unknown."""
    try:
        p = probe(ctx, name, verify_remote=verify_remote)
    except ProbeUnknown as e:
        return EXIT_UNKNOWN, f"unknown: {e}"
    lines = []
    for r in p.repos:
        flags = [f for f, on in (("dirty", r.dirty), ("untracked", r.untracked > 0), ("unpushed", r.unpushed is None or r.unpushed > 0), ("stash", r.stash > 0),
                                 ("in-progress", r.in_progress), ("no-remote", not r.has_remote)) if on]
        lines.append(f"{r.path}: {'error: ' + r.error if r.error else ', '.join(flags) or 'clean'}")
    if as_json:
        text = json.dumps({"clean": p.clean, "complete": p.complete, "repos": [vars(r) for r in p.repos]})
    else:
        text = "\n".join(lines) or "no repositories found"
    if p.clean:
        return 0, text
    unknown = (not p.complete or not p.git_available or any(r.error or r.unpushed is None for r in p.repos)
               or any(x not in {r.path for r in p.repos} for x in p.recorded_repos))
    return (EXIT_UNKNOWN if unknown else EXIT_AT_RISK), text
