#!/usr/bin/env python3
"""Smoke suite entry point. `--mode fixture` is offline; `--mode live` refuses without an authorization record.

  uv run python tests/smoke/run_smoke.py --mode fixture
  HN_SMOKE_LIVE_AUTHORIZATION=<owner record> HN_SMOKE_NAMESPACE=... uv run python tests/smoke/run_smoke.py --mode live
Exit: 0 all steps pass; 1 a step failed; 2 usage; 3 live refused; 4 blocked (command or input not available).
"""
from __future__ import annotations

import argparse
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from smokelib import (  # noqa: E402
    CliResult,
    FixtureEnv,
    LiveEnv,
    Refused,
    SmokeConfig,
    SubprocessHn,
    hn_driver,
    require_live_authorization,
    run_smoke,
)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--mode", choices=("fixture", "live"), required=True)
    ap.add_argument("--json", action="store_true")
    ns = ap.parse_args(argv)
    if ns.mode == "live":
        try:
            ref = require_live_authorization()
        except Refused as e:
            sys.stderr.write(f"smoke: refused: {e}\n")
            return 3
        import subprocess
        e = os.environ

        def _run(a):  # type: ignore[no-untyped-def]
            p = subprocess.run(list(a), capture_output=True, text=True, check=False, timeout=600)
            return CliResult(p.returncode, p.stdout, p.stderr)

        try:
            env = LiveEnv(_run, namespace=e["HN_SMOKE_NAMESPACE"], sts=e.get("HN_SMOKE_STATEFULSET", "herdr"),
                          pod=e.get("HN_SMOKE_POD", "herdr-0"), gateway=e["HN_SMOKE_GATEWAY"],
                          workspace=e["HN_SMOKE_WORKSPACE"], environ=dict(e))
            cfg = SmokeConfig(alias=e["HN_SMOKE_ALIAS"], operator_principal=e["HN_SMOKE_OPERATOR_PRINCIPAL"],
                              herdr_principal=e["HN_SMOKE_HERDR_PRINCIPAL"])
        except KeyError as k:
            sys.stderr.write(f"smoke: missing environment variable {k}\n")
            return 2
        rep = run_smoke(SubprocessHn(dict(e)), env, cfg, authorization=ref)
    else:
        tmp = Path(tempfile.mkdtemp(prefix="hn-smoke-"))
        rep = run_smoke(hn_driver(tmp), FixtureEnv(), SmokeConfig(settle_polls=1, settle_interval_s=0))
    sys.stdout.write(rep.to_json() + "\n" if ns.json else rep.render())
    if rep.ok:
        return 0
    return 4 if any(r.status == "blocked" for r in rep.results) and not any(r.status == "fail" for r in rep.results) else 1


if __name__ == "__main__":
    sys.exit(main())
