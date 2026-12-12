#!/usr/bin/env python3
"""Experiment-coupling lint: product code must not depend on, or carry names from, experiments/.

Scans platform/, deploy/ and tests/ under ROOT (default: repository root). Forbidden:
a path reference to `experiments/`, and the tokens exp00[0-9], exp008d, E1_*, and the word RUN.
Exempt: tests/fixtures/PROVENANCE.md, and lines that are provenance comments, i.e. a comment
marker followed by `provenance:` (`# provenance: copied from <source> @ <commit>`).
Exit 0 clean, 1 findings, 2 usage.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

SCAN_DIRS = ("platform", "deploy", "tests")
EXEMPT_FILES = {"tests/fixtures/PROVENANCE.md"}
SKIP_PARTS = {".venv", "__pycache__", ".mypy_cache", ".ruff_cache", ".pytest_cache", "node_modules"}
FORBIDDEN = re.compile(r"experiments/|exp00[0-9]|exp008d|E1_|\bRUN\b")
PROVENANCE = re.compile(r"(?:#|//|<!--|;)\s*provenance:", re.IGNORECASE)


def scan(root: Path) -> list[str]:
    findings: list[str] = []
    for d in SCAN_DIRS:
        base = root / d
        if not base.is_dir():
            continue
        for p in sorted(base.rglob("*")):
            if not p.is_file() or SKIP_PARTS & set(p.parts):
                continue
            rel = p.relative_to(root).as_posix()
            if rel in EXEMPT_FILES:
                continue
            try:
                text = p.read_text(encoding="utf-8")
            except (UnicodeDecodeError, OSError):
                continue
            for n, line in enumerate(text.splitlines(), 1):
                m = FORBIDDEN.search(line)
                if m and not PROVENANCE.search(line):
                    findings.append(f"{rel}:{n}: forbidden reference {m.group(0)!r}")
    return findings


def main(argv: list[str]) -> int:
    if len(argv) > 1:
        print("usage: coupling_lint.py [ROOT]", file=sys.stderr)
        return 2
    root = Path(argv[0]) if argv else Path(__file__).resolve().parents[1]
    findings = scan(root)
    for f in findings:
        print(f)
    print(f"coupling-lint: {len(findings)} finding(s)")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
