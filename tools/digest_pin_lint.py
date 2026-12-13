#!/usr/bin/env python3
"""Digest-pin lint: images in deploy/ manifests and Containerfiles must be pinned by @sha256:.

Checks (under ROOT, default repository root), on text with `#` comments removed:
  * Containerfile*/Dockerfile* under platform/ and deploy/: every `FROM <image>` carries
    `@sha256:<64 hex>`, except `FROM scratch`, `FROM <earlier stage alias>`, and `FROM $ARG`/`${ARG}`
    whose `ARG NAME=<default>` is itself digest-pinned (an ARG without a pinned default is refused).
  * deploy/**/*.yaml|yml|tmpl: every `image:` value (block or flow map, quoted or not; a value on the
    next line after `image:`, `>` or `|` is followed) carries `@sha256:<64 hex>`; kustomize `newTag:` is
    refused; `newName:` with `digest:` is accepted (newName is not an image reference by itself).
  * `:latest` anywhere in those files is refused.
Known limits: image references assembled by templating (`${REGISTRY}/x@...` in a manifest) are checked
textually only; YAML anchors and Helm values files are not interpreted.
Exit 0 clean, 1 findings, 2 usage.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

DIGEST = re.compile(r"@sha256:[0-9a-f]{64}\b")
LATEST = re.compile(r":latest\b")
FROM = re.compile(r"^\s*FROM\s+(?:--\S+\s+)*(\S+)(?:\s+AS\s+(\S+))?\s*$", re.IGNORECASE)
ARG = re.compile(r"^\s*ARG\s+([A-Za-z_][A-Za-z0-9_]*)(?:=(\S*))?\s*$")
VAR = re.compile(r"^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$")
IMAGE = re.compile(r"""(?:^|[\s{,])image:\s*(?P<v>[^\s,}]*)""")  # a YAML key, not `agent-image:tag`
NEWTAG = re.compile(r"^\s*-?\s*newTag:")
SKIP_PARTS = {".venv", "__pycache__", "node_modules"}
YAML_SUFFIXES = (".yaml", ".yml", ".tmpl")


def strip_comment(line: str) -> str:
    """Drop a `#` comment (at line start or after whitespace); quoted `#` is not special-cased."""
    return re.sub(r"(^|\s)#.*$", "", line)


def lint_containerfile(rel: str, text: str) -> list[str]:
    out: list[str] = []
    stages: set[str] = set()
    args: dict[str, str] = {}
    for n, raw in enumerate(text.splitlines(), 1):
        line = strip_comment(raw)
        if LATEST.search(line):
            out.append(f"{rel}:{n}: ':latest' is not allowed")
        am = ARG.match(line)
        if am:
            args[am.group(1)] = am.group(2) or ""
        m = FROM.match(line)
        if not m:
            continue
        img, alias = m.group(1), m.group(2)
        v = VAR.match(img)
        if v:
            if not DIGEST.search(args.get(v.group(1), "")):
                out.append(f"{rel}:{n}: FROM {img}: ARG {v.group(1)} has no digest-pinned default")
        elif img != "scratch" and img not in stages and not DIGEST.search(img):
            out.append(f"{rel}:{n}: FROM {img} is not pinned by @sha256 digest")
        if alias:
            stages.add(alias)
    return out


def lint_yaml(rel: str, text: str) -> list[str]:
    out: list[str] = []
    lines = [strip_comment(ln) for ln in text.splitlines()]
    for n, line in enumerate(lines, 1):
        if LATEST.search(line):
            out.append(f"{rel}:{n}: ':latest' is not allowed")
        if NEWTAG.match(line):
            out.append(f"{rel}:{n}: kustomize newTag is a tag pin; use digest")
        for m in IMAGE.finditer(line):
            val = m.group("v").strip("\"'")
            if val in ("", ">", "|", ">-", "|-", ">+", "|+"):  # value on the following line(s)
                nxt = next((x.strip().strip("\"'") for x in lines[n:] if x.strip()), "")
                val = nxt
            if not DIGEST.search(val):
                out.append(f"{rel}:{n}: image {val or '(empty)'} is not pinned by @sha256 digest")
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
            is_yaml = d == "deploy" and p.suffix in YAML_SUFFIXES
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
