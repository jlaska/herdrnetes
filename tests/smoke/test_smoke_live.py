"""Live mode: the same steps against a real deployment. NEVER runs by default.

Runs only with HN_SMOKE_MODE=live and HN_SMOKE_LIVE_AUTHORIZATION naming the owner authorization record
(the owner's authorization comment is verified through `gh api`). See docs/runbooks/smoke.md for the full environment.
"""
from __future__ import annotations

import os
import subprocess
import sys

import pytest
from smokelib import (
    CliResult,
    LiveEnv,
    SmokeConfig,
    SubprocessHn,
    run_smoke,
)

pytestmark = pytest.mark.live


def _run(argv):  # type: ignore[no-untyped-def]
    try:
        p = subprocess.run(list(argv), capture_output=True, text=True, check=False, timeout=600)
    except OSError as ex:
        return CliResult(127, "", str(ex))
    return CliResult(p.returncode, p.stdout, p.stderr)


def test_live_smoke() -> None:
    if os.environ.get("HN_SMOKE_MODE") != "live":
        pytest.skip("live mode not selected")
    e = os.environ
    env = LiveEnv(  # raises Refused (test errors loudly) unless the owner's authorization comment verifies
        _run, namespace=e["HN_SMOKE_NAMESPACE"], sts=e.get("HN_SMOKE_STATEFULSET", "herdr"),
                  pod=e.get("HN_SMOKE_POD", "herdr-0"), gateway=e["HN_SMOKE_GATEWAY"], workspace=e["HN_SMOKE_WORKSPACE"],
                  environ=dict(e))
    cfg = SmokeConfig(alias=e["HN_SMOKE_ALIAS"], operator_principal=e["HN_SMOKE_OPERATOR_PRINCIPAL"],
                      herdr_principal=e["HN_SMOKE_HERDR_PRINCIPAL"])
    rep = run_smoke(SubprocessHn(dict(e), [sys.executable, "-m", "hn.main"]), env, cfg, authorization=str(env.authorization))
    print(rep.to_json())
    assert rep.ok, rep.render()
