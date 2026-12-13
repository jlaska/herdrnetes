"""hn-attach's `sandbox get -o json` parsing against the committed fixtures (#113 criterion 2).

platform/attach/tests/run.sh drives hn-attach with a hand-written stub. This module instead replays the
shared fixtures (tests/fixtures/openshell/sandbox-get.*) through the fixture-replay stub (tests/stubs,
HN_STUB_FIXTURES / HN_STUB_STATE), so the shell parser is checked against the recorded shape. Provenance and
live-verification status of each fixture: tests/fixtures/PROVENANCE.md (ready/error/world are STUB-DERIVED
except the three parsed keys). hn-attach is never modified here.

Exit codes asserted (hn-attach header): 10 terminal, 11 identity changed, 3 baseline unavailable.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
HN_ATTACH = ROOT / "platform" / "attach" / "hn-attach"
STUBS = ROOT / "tests" / "stubs"
FIXTURES = ROOT / "tests" / "fixtures"
NAME = "hn-repo-ab12c"
FIXTURE_MS = "1796952754387"  # main_process_started_at_ms in sandbox-get.ready.out / .error.out
GATEWAY, WORKSPACE = "gw-placeholder", "ws-placeholder"


def run(tmp: Path, expect: str | None, *, fixtures: Path = FIXTURES, scenario: str | None = None,
        state: Path | None = None, name: str = NAME) -> tuple[subprocess.CompletedProcess[str], list[str]]:
    cred = tmp / "env"
    cred.write_text(f"OPENSHELL_GATEWAY={GATEWAY}\nOPENSHELL_WORKSPACE={WORKSPACE}\n")
    cred.chmod(0o400)
    (tmp / "state").mkdir(exist_ok=True)
    (tmp / "home").mkdir(exist_ok=True)
    log = tmp / "stub.log"
    env = {
        "PATH": f"{STUBS}{os.pathsep}{os.environ['PATH']}",
        "HOME": str(tmp / "home"), "XDG_CONFIG_HOME": str(tmp / "home" / "xdg"),
        "HN_STUB_FIXTURES": str(fixtures), "HN_STUB_LOG": str(log),
        "HN_ATTACH_CRED_FILE": str(cred), "HN_ATTACH_STATE_DIR": str(tmp / "state"),
        "OPENSHELL_BIN": str(STUBS / "openshell"), "HERDR_BIN": str(STUBS / "herdr"),
        "HN_ATTACH_RETRY_TOTAL_S": "2", "HN_ATTACH_POLL_S": "1", "HN_ATTACH_GET_TIMEOUT_S": "20",
    }
    if scenario:
        env["HN_STUB_SCENARIOS"] = f"sandbox-get={scenario}"
    if state:
        env["HN_STUB_STATE"] = str(state)
    args = [str(HN_ATTACH), name] + ([expect] if expect else [])
    r = subprocess.run(args, env=env, capture_output=True, text=True, timeout=60, check=False)
    return r, (log.read_text().splitlines() if log.exists() else [])


def gets(calls: list[str]) -> list[str]:
    return [c for c in calls if "sandbox get" in c and "verdict=replay" in c]


def world_state(tmp: Path, phase: str, ms: int = 1796952760000) -> Path:
    p = tmp / "world.json"
    p.write_text(json.dumps({"counter": 1, "workspaces": [], "faults": [],
                             "sandboxes": {NAME: {"seq": 1, "ms": ms, "phase": phase, "dirty": False}}}))
    return p


def test_ready_fixture_parses_to_baseline_and_phase(tmp_path: Path) -> None:
    r, calls = run(tmp_path, FIXTURE_MS, scenario="ready")
    # The parser read the identity and phase from the fixture; the only later verb, `sandbox connect`, has no fixture
    # and is refused (rc 97), so the final rc is 12 (retries exhausted), never 10/11/3/13.
    assert gets(calls), calls
    assert f"event=baseline sandbox={NAME} started_time={FIXTURE_MS} expected={FIXTURE_MS} phase=Ready" in r.stderr, r.stderr
    assert r.returncode == 12, (r.returncode, r.stderr)  # connect refused by the stub -> retries exhausted
    assert all("sandbox connect" in c for c in calls if "MUTATING=1" in c), "mutating call other than connect"


def test_ready_fixture_with_different_baseline_is_identity_changed(tmp_path: Path) -> None:
    r, _ = run(tmp_path, "1796952754000", scenario="ready")  # carried baseline differs from the fixture's value
    assert r.returncode == 11, (r.returncode, r.stderr)
    assert "NEW MAIN PROCESS" in r.stderr


def test_error_fixture_phase_is_terminal_rc10(tmp_path: Path) -> None:
    r, calls = run(tmp_path, FIXTURE_MS, scenario="error")
    assert r.returncode == 10, (r.returncode, r.stderr)
    assert "phase=Error exit_code=null" in r.stderr
    assert gets(calls)


def test_unauthenticated_fixture_is_rc13_without_login_retry(tmp_path: Path) -> None:
    tok = tmp_path / "state" / "xdg" / "openshell" / "gateways" / GATEWAY / "oidc_token.json"
    tok.parent.mkdir(parents=True)
    tok.write_text("{}\n")
    r, calls = run(tmp_path, FIXTURE_MS, scenario="unauthenticated")
    assert r.returncode == 13, (r.returncode, r.stderr)
    assert len(gets(calls)) == 1


def test_world_ready_fixture_renders_and_parses(tmp_path: Path) -> None:
    ms = 1796952760000
    r, calls = run(tmp_path, str(ms), state=world_state(tmp_path, "Ready", ms))
    assert f"event=baseline sandbox={NAME} started_time={ms} expected={ms} phase=Ready" in r.stderr, r.stderr
    assert r.returncode == 12, (r.returncode, r.stderr)  # connect refused by the stub -> retries exhausted
    assert gets(calls)


def test_world_error_phase_is_terminal_rc10(tmp_path: Path) -> None:
    r, _ = run(tmp_path, None, state=world_state(tmp_path, "Error"))
    assert r.returncode == 10, (r.returncode, r.stderr)
    assert "phase=Error" in r.stderr


def test_world_missing_sandbox_is_baseline_unavailable_rc3(tmp_path: Path) -> None:
    r, _ = run(tmp_path, None, state=world_state(tmp_path, "Ready"), name="hn-gone-zz9")
    assert r.returncode == 3, (r.returncode, r.stderr)


# ---- negative controls: a wrong-shape document must NOT be read as a baseline --------------------------------------

def _shaped_fixtures(tmp: Path, transform: str) -> Path:
    fx = tmp / "fx"
    shutil.copytree(FIXTURES / "openshell", fx / "openshell")
    out = fx / "openshell" / "sandbox-get.ready.out"
    doc = json.loads(out.read_text())
    if transform == "compact":  # valid JSON, but not the 2-space pretty form the sed parser is written for
        out.write_text(json.dumps(doc) + "\n")
    elif transform == "renamed-key":  # the identity key is absent under its recorded name
        doc["started_at_ms"] = doc.pop("main_process_started_at_ms")
        out.write_text(json.dumps(doc, indent=2) + "\n")
    elif transform == "nested":  # the keys exist but one level down, not at the top level
        out.write_text(json.dumps({"sandbox": doc}, indent=2) + "\n")
    return fx


def test_negative_control_wrong_shapes_fail_closed_rc3(tmp_path: Path) -> None:
    for i, shape in enumerate(("compact", "renamed-key", "nested")):
        sub = tmp_path / f"c{i}"
        sub.mkdir()
        r, _ = run(sub, None, fixtures=_shaped_fixtures(sub, shape), scenario="ready")
        assert r.returncode == 3, (shape, r.returncode, r.stderr)
        assert not re.search(r"event=baseline", r.stderr), (shape, r.stderr)


def test_negative_control_unmodified_fixture_is_accepted(tmp_path: Path) -> None:
    # same harness, untouched copy: proves the failures above come from the shape, not from the copy/harness
    fx = _shaped_fixtures(tmp_path, "none")
    r, _ = run(tmp_path, None, fixtures=fx, scenario="ready")
    assert "event=baseline" in r.stderr, r.stderr
