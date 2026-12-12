#!/usr/bin/env python3
"""Digest-pin lint: images in deploy/ manifests and Containerfiles must be pinned by @sha256:.

Checks (under ROOT, default repository root):
  * Containerfile*/Dockerfile* anywhere under platform/ and deploy/: every `FROM <image>` must contain
    `@sha256:<64 hex>`, except `FROM scratch` and `FROM <earlier stage alias>`.
  * deploy/**/*.yaml|yml: every `image:` value must contain `@sha256:<64 hex>`; kustomize `newTag:` is refused.
  * `:latest` anywhere in those files is refused.
Exit 0 clean, 1 findings, 2 usage.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

DIGEST = re.compile(r"@sha256:[0-9a-f]{64}\b")
LATEST = re.compile(r":latest\b")
FROM = re.compile(r"^\s*FROM\s+(?:--\S+\s+)*(\S+)(?:\s+AS\s+(\S+))?\s*$", re.IGNORECASE)
IMAGE = re.compile(r"^\s*-?\s*image:\s*[\"']?([^\s\"'#]+)")
NEWTAG = re.compile(r"^\s*newTag:")
SKIP_PARTS = {".venv", "__pycache__", "node_modules"}


def lint_containerfile(rel: str, text: str) -> list[str]:
    out: list[str] = []
    stages: set[str] = set()
    for n, line in enumerate(text.splitlines(), 1):
        if LATEST.search(line):
            out.append(f"{rel}:{n}: ':latest' is not allowed")
        m = FROM.match(line)
        if not m:
            continue
        img, alias = m.group(1), m.group(2)
        if img != "scratch" and img not in stages and not DIGEST.search(img):
            out.append(f"{rel}:{n}: FROM {img} is not pinned by @sha256 digest")
        if alias:
            stages.add(alias)
    return out


def lint_yaml(rel: str, text: str) -> list[str]:
    out: list[str] = []
    for n, line in enumerate(text.splitlines(), 1):
        if LATEST.search(line):
            out.append(f"{rel}:{n}: ':latest' is not allowed")
        if NEWTAG.match(line):
            out.append(f"{rel}:{n}: kustomize newTag is a tag pin; use digest")
        m = IMAGE.match(line)
        if m and not DIGEST.search(m.group(1)):
            out.append(f"{rel}:{n}: image {m.group(1)} is not pinned by @sha256 digest")
    return out


def scan(root: Path) -> list[str]:
    findings: list[str] = []
    for d in ("platform", "deploy"):
        base = root / d
        if not base.is_dir():
            continue
        for p in sorted(base.rglob("*")):
            if not p.is_file() or SKIP_PARTS & set(p.parts):
                continue
            rel, name = p.relative_to(root).as_posix(), p.name
            is_cf = name.startswith(("Containerfile", "Dockerfile"))
            is_yaml = d == "deploy" and p.suffix in (".yaml", ".yml")
            if not (is_cf or is_yaml):
                continue
            text = p.read_text(encoding="utf-8")
            findings += lint_containerfile(rel, text) if is_cf else lint_yaml(rel, text)
    return findings


def main(argv: list[str]) -> int:
    if len(argv) > 1:
        print("usage: digest_pin_lint.py [ROOT]", file=sys.stderr)
        return 2
    root = Path(argv[0]) if argv else Path(__file__).resolve().parents[1]
    findings = scan(root)
    for f in findings:
        print(f)
    print(f"digest-pin-lint: {len(findings)} finding(s)")
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
