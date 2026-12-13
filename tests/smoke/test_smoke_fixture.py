"""Fixture mode: the real `hn` CLI against the shared replay stubs (tests/stubs), offline, in CI.

Targets the CLI contract; a failing or blocked step fails the end-to-end test (marked xfail with the reason below)
and is never turned into a pass. Known gap for integration (wave 2): the shared stub serves one
fixture per verb+scenario, so two distinct sandboxes (`sandbox get` by name) need per-name scenarios from A.
"""
from __future__ import annotations

from pathlib import Path

import pytest
from smokelib import FixtureEnv, SmokeConfig, hn_driver, run_smoke


@pytest.mark.xfail(strict=False, raises=AssertionError, reason=(
    "observed: the first suite step fails (`hn list --json` rc=6) because the shared replay stubs have no "
    "openshell sandbox-list scenario `default`; a whole lifecycle would also need per-name `sandbox get` scenarios "
    "(two sandboxes) and create/pane fixtures from workstream A. An unexpected pass (XPASS) is reported, never assumed."))
def test_fixture_mode_end_to_end_needs_per_name_stub_scenarios(tmp_path: Path) -> None:
    rep = run_smoke(hn_driver(tmp_path), FixtureEnv(), SmokeConfig(settle_polls=1, settle_interval_s=0),
                    sleep=lambda s: None)
    assert rep.ok, rep.render()  # never converted to a pass: a failing or blocked step fails the test (xfail)


def test_negative_control_skeleton_hn_cannot_produce_a_pass(tmp_path: Path) -> None:
    """While hn is the Wave 0 skeleton the suite must report blocked/not-ok, never green."""
    from hn.main import COMMANDS  # noqa: F401  (import proves the skeleton is on the path)
    rep = run_smoke(hn_driver(tmp_path), FixtureEnv(), SmokeConfig(settle_polls=1), sleep=lambda s: None)
    skeleton = all(
        "not implemented" in r.detail for r in rep.results if r.status == "blocked")
    if not any(r.status == "blocked" for r in rep.results):
        pytest.skip("hn commands are implemented; the fixture end-to-end test now decides")
    assert skeleton and not rep.ok
