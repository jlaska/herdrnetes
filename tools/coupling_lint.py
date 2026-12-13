#!/usr/bin/env python3
"""Experiment-coupling lint: product code must not depend on, or carry names from, experiments/.

Scans platform/, deploy/ and tests/ under ROOT (default: repository root). Forbidden (case-insensitive):
exp[-_ ]?0<digits>[letter] (exp008d, exp-009, EXP 006 ...), the words experiment(s), stage-d; and
(case-sensitive) E1_ and the word RUN. Exempt: tests/fixtures/PROVENANCE.md; comment-only lines of the
form `<comment marker> provenance: ...`; and, in Containerfile*/Dockerfile*, line-leading `RUN ` instructions.
Exit 0 clean, 1 findings, 2 usage.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

SCAN_DIRS = ("platform", "deploy", "tests")
EXEMPT_FILES = {"tests/fixtures/PROVENANCE.md"}
SKIP_PARTS = {".venv", "__pycache__", ".mypy_cache", ".ruff_cache", ".pytest_cache", "node_modules"}
FORBIDDEN_CI = re.compile(r"exp[-_ ]?0\d+[a-z]?|\bexperiments?\b|stage-d", re.IGNORECASE)
FORBIDDEN_CS = re.compile(r"\bE1_|\bRUN\b")
PROVENANCE = re.compile(r"\s*(?:#|//|<!--|;)\s*provenance:", re.IGNORECASE)
CONTAINER_RUN = re.compile(r"\s*RUN\s")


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
            container = p.name.startswith(("Containerfile", "Dockerfile"))
            for n, line in enumerate(text.splitlines(), 1):
                if PROVENANCE.match(line):
                    continue
                m = FORBIDDEN_CI.search(line) or (None if container and CONTAINER_RUN.match(line) else FORBIDDEN_CS.search(line))
                if m:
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
