"""hn: operator CLI. create/list/attach/delete/sweep are implemented here; status (H) and repo (G) are wired by their owners."""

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
COMMANDS = ("create", "list", "attach", "delete", "status", "sweep", "repo")
STUB_COMMANDS = ("status", "repo")  # owned by workstreams H and G; they replace these stubs
# INTEGRATION HOOK (single point): the orchestrator registers `status` (H) and `repo` (G) handlers here at integration,
# as {command: callable(ctx, namespace) -> exit code}. Until then those commands are stubs that exit 2.
EXTERNAL_HANDLERS: dict[str, Callable[[Context, argparse.Namespace], int]] = {}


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
    for name in STUB_COMMANDS:
        sp = sub.add_parser(name, help=f"{name} (implemented by another workstream)")
        sp.add_argument("args", nargs="*")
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
