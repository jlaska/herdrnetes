#!/bin/sh
# One-shot local/CI check: locked sync, ruff, mypy, pytest, both lints, publication scan if present.
set -eu
cd "$(dirname "$0")/.."
uv sync --locked
uv run ruff check
uv run mypy
uv run pytest -q
uv run python tools/coupling_lint.py
uv run python tools/digest_pin_lint.py
if [ -f scripts/scan-private-identifiers.py ]; then python3 scripts/scan-private-identifiers.py; else echo "scan-private-identifiers.py not present; skipped"; fi
