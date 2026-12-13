"""hn: operator CLI. Wave 0 skeleton; subcommands are stubs returning exit 2 until built."""

from __future__ import annotations

import argparse
import sys
from collections.abc import Sequence

EXIT_USAGE = 2
COMMANDS = ("create", "list", "attach", "delete", "status", "sweep", "repo")


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="hn", description="herdrnetes operator CLI (skeleton: commands not yet implemented)")
    p.add_argument("--config", help="config file (default $HN_CONFIG or ~/.config/herdrnetes/config.toml)")
    sub = p.add_subparsers(dest="command", metavar="COMMAND")
    for c in COMMANDS:
        sp = sub.add_parser(c, help=f"{c} (not implemented yet)")
        sp.add_argument("args", nargs="*")
    return p


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_parser()
    ns, extra = parser.parse_known_args(list(sys.argv[1:] if argv is None else argv))
    if ns.command is None:
        parser.print_usage(sys.stderr)
        return EXIT_USAGE
    if extra:
        sys.stderr.write(f"hn {ns.command}: arguments not yet supported: {' '.join(extra)}\n")
    sys.stderr.write(f"hn {ns.command}: not implemented\n")
    return EXIT_USAGE


if __name__ == "__main__":
    sys.exit(main())
