"""hn: operator CLI (create/list/attach/delete/sweep; status and repo are wired through EXTERNAL_HANDLERS)."""

from __future__ import annotations

import argparse
import sys
from collections.abc import Callable, Sequence
from typing import Any, cast

from . import config as config_mod
from . import exitcodes as rc
from .exitcodes import HnError, sanitize
from .lifecycle import Context, RepoApi, attach, create, delete, list_sandboxes
from .runner import SubprocessRunner
from .sweep import sweep

EXIT_USAGE = rc.USAGE
COMMANDS = ("create", "list", "attach", "delete", "status", "sweep", "repo", "doctor")
STUB_COMMANDS = ("status", "repo")  # have no built-in handler: a missing EXTERNAL_HANDLERS entry is "not implemented"


def _status_handler(ctx: Context, ns: argparse.Namespace) -> int:
    from .lifecycle import warn_workspace_mismatch
    from .status import run_status
    warn_workspace_mismatch(ctx)  # stderr only: never changes the table or the JSON on stdout
    return run_status(ctx, json=ns.json)


def _repo_handler(ctx: Context, ns: argparse.Namespace) -> int:
    from . import repo as repo_mod
    from .lifecycle import identity_guard, warn_workspace_mismatch
    if ns.repo_cmd == "hydrate":
        identity_guard(ctx)  # hydrate mutates the sandbox: same guard and workspace warning as create
        warn_workspace_mismatch(ctx)
        code, text = repo_mod.repo_hydrate_cmd(ctx, ns.name, ns.alias, ns.branch)
        (sys.stdout if code == 0 else sys.stderr).write(sanitize(text) + "\n")
        return code
    if ns.repo_cmd == "status":
        code, text = repo_mod.repo_status_cmd(ctx, ns.name, ns.json)  # the report is the output at every exit code
        sys.stdout.write(sanitize(text) + "\n")
        return code
    sys.stderr.write("usage: hn repo {hydrate NAME ALIAS [--branch B] | status NAME [--json]}\n")
    return rc.USAGE


# {command: callable(ctx, namespace) -> exit code}; status is workstream H, repo is workstream G.
EXTERNAL_HANDLERS: dict[str, Callable[[Context, argparse.Namespace], int]] = {
    "status": _status_handler,
    "repo": _repo_handler,
}


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="hn", description="herdrnetes operator CLI")
    p.add_argument("--config", help="config file (default $HN_CONFIG or ~/.config/herdrnetes/config.toml)")
    sub = p.add_subparsers(dest="command", metavar="COMMAND")
    c = sub.add_parser("create", help="create a sandbox for a repo alias, hydrate it and open a Herdr pane")
    c.add_argument("alias")
    c.add_argument("--branch")
    c.add_argument("--name-hint", dest="name_hint")
    ls = sub.add_parser("list", help="list sandboxes joined with Herdr registrations")
    ls.add_argument("--json", action="store_true")
    a = sub.add_parser("attach", help="(re)open a Herdr pane for a sandbox")
    a.add_argument("name")
    d = sub.add_parser("delete", help="delete a sandbox after the deletion-protection probe")
    d.add_argument("name")
    d.add_argument("--discard-unpushed-work", action="store_true", dest="discard")
    d.add_argument("--confirm", help="the exact sandbox name, required with --discard-unpushed-work")
    s = sub.add_parser("sweep", help="read-only orphan report")
    s.add_argument("--dry-run", action="store_true", dest="dry_run")
    s.add_argument("--json", action="store_true")
    st = sub.add_parser("status", help="per-sandbox health across the gateway, Herdr and the work probe")
    st.add_argument("--json", action="store_true")
    dr = sub.add_parser("doctor", help="read-only configuration and consistency checks (0 ok, 5 unknown, 8 warning or problem)")
    dr.add_argument("--json", action="store_true")
    dr.add_argument("--repo-root", default=".", dest="repo_root",
                    help="checkout holding deploy/images.lock.yaml and platform/attach/credcheck (default: .)")
    rp = sub.add_parser("repo", help="repository hydration and work-state report")
    rsub = rp.add_subparsers(dest="repo_cmd", metavar="REPO_COMMAND")
    rh = rsub.add_parser("hydrate", help="hydrate a configured repo alias into a sandbox")
    rh.add_argument("name")
    rh.add_argument("alias")
    rh.add_argument("--branch")
    rs = rsub.add_parser("status", help="read-only work-state report for a sandbox (0 clean, 4 at risk, 5 unknown)")
    rs.add_argument("name")
    rs.add_argument("--json", action="store_true")
    return p


def _default_repo() -> RepoApi:
    from . import repo
    return cast(RepoApi, repo)


def main(argv: Sequence[str] | None = None, ctx: Context | None = None, repo: RepoApi | None = None) -> int:
    parser = build_parser()
    ns, extra = parser.parse_known_args(list(sys.argv[1:] if argv is None else argv))  # argparse exits 2 on usage errors
    if ns.command is None:
        parser.print_usage(sys.stderr)
        return rc.USAGE
    if ns.command in STUB_COMMANDS and ns.command not in EXTERNAL_HANDLERS:
        sys.stderr.write(f"hn {ns.command}: not implemented\n")
        return rc.USAGE
    if extra:
        sys.stderr.write(f"hn {ns.command}: unrecognized arguments: {' '.join(extra)}\n")
        return rc.USAGE
    try:
        if ns.command == "doctor":  # builds its own context: a config that does not load is a reported check, not a crash
            from .doctor import run_doctor
            return run_doctor(ns.config, ctx, as_json=ns.json, repo_root=ns.repo_root)
        if ctx is None:
            ctx = Context(config_mod.load(ns.config), SubprocessRunner())
        api = repo if repo is not None else _default_repo()
        if ns.command in EXTERNAL_HANDLERS:
            return int(EXTERNAL_HANDLERS[ns.command](ctx, ns))
        handlers: dict[str, Any] = {
            "create": lambda: create(ctx, api, ns.alias, ns.branch, ns.name_hint),
            "list": lambda: list_sandboxes(ctx, ns.json),
            "attach": lambda: attach(ctx, ns.name),
            "delete": lambda: delete(ctx, api, ns.name, ns.discard, ns.confirm),
            "sweep": lambda: sweep(ctx, ns.dry_run, ns.json),
        }
        return int(handlers[ns.command]())
    except HnError as e:
        sys.stderr.write(f"hn {ns.command}: {sanitize(e.message)}\n")
        return e.rc
    except config_mod.ConfigError as e:
        sys.stderr.write(f"hn {ns.command}: configuration error: {e}\n")
        return rc.USAGE


if __name__ == "__main__":
    sys.exit(main())
