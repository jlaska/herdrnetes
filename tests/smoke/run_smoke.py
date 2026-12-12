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
from collections.abc import Sequence
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from smokelib import (  # noqa: E402
    CliResult,
    LiveEnv,
    Refused,
    SmokeConfig,
    SubprocessHn,
    fixture_env,
    hn_driver,
    run_smoke,
)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--mode", choices=("fixture", "live"), required=True)
    ap.add_argument("--json", action="store_true")
    ns = ap.parse_args(argv)
    if ns.mode == "live":
        import subprocess
        ev = os.environ

        def _run(a: Sequence[str]) -> CliResult:
            try:
                p = subprocess.run(list(a), capture_output=True, text=True, check=False, timeout=600)
            except OSError as ex:  # e.g. gh not installed: reported as rc 127, which refuses (fail closed)
                return CliResult(127, "", str(ex))
            return CliResult(p.returncode, p.stdout, p.stderr)

        try:
            env = LiveEnv(_run, namespace=ev.get("HN_SMOKE_NAMESPACE", ""), sts=ev.get("HN_SMOKE_STATEFULSET", "herdr"),
                          pod=ev.get("HN_SMOKE_POD", "herdr-0"), gateway=ev["HN_SMOKE_GATEWAY"],
                          workspace=ev["HN_SMOKE_WORKSPACE"], environ=dict(ev))
            cfg = SmokeConfig(alias=ev["HN_SMOKE_ALIAS"], operator_principal=ev["HN_SMOKE_OPERATOR_PRINCIPAL"],
                              herdr_principal=ev["HN_SMOKE_HERDR_PRINCIPAL"])
        except Refused as ex:
            sys.stderr.write(f"smoke: refused: {ex}\n")
            return 3
        except KeyError as k:
            sys.stderr.write(f"smoke: missing environment variable {k}\n")
            return 2
        rep = run_smoke(SubprocessHn(dict(ev)), env, cfg, authorization=str(env.authorization))
    else:
        tmp = Path(tempfile.mkdtemp(prefix="hn-smoke-"))
        drv = hn_driver(tmp)
        rep = run_smoke(drv, fixture_env(drv), SmokeConfig(settle_polls=1, settle_interval_s=0))
    sys.stdout.write(rep.to_json() + "\n" if ns.json else rep.render())
    if rep.ok:
        return 0
    return 4 if any(r.status == "blocked" for r in rep.results) and not any(r.status == "fail" for r in rep.results) else 1


if __name__ == "__main__":
    sys.exit(main())
