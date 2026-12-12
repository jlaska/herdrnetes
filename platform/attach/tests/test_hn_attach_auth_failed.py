"""hn-attach rc 13 `auth_failed`: a failing `gateway login` ends the attach, no silent retry (#119).

Runs platform/attach/hn-attach (workstream E) against the Wave 0 openshell stub with a LOCAL
fixture directory that makes `gateway login` fail. Skipped, with a message, while hn-attach does
not exist yet. The runner/assertions are validated by negative controls against two tiny fake
scripts, so the test cannot pass vacuously once the real script lands.

Fixture needed (kept local to this test; it would belong in tests/fixtures/openshell/ if workstream
A adopts it): `gateway-login.default.{rc,err}` with rc 1 and a gateway-style authentication-failure
message on stderr (no secret value). Assumed hn-attach interface, to be reconciled with E:
`hn-attach <sandbox> <started_at_ms>`, credential file path in HN_ATTACH_CREDENTIAL_FILE, openshell
resolved from PATH.
"""
from __future__ import annotations

import os
import subprocess
import tempfile
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[3]
HN_ATTACH = ROOT / "platform" / "attach" / "hn-attach"
STUBS = ROOT / "tests" / "stubs"
SENTINEL = "s3ntinel-not-a-real-secret-value"
CRED = (f"OPENSHELL_OIDC_CLIENT_SECRET={SENTINEL}\nOPENSHELL_GATEWAY=gw-placeholder\n"
        "OPENSHELL_WORKSPACE=ws-placeholder\n")


def _fixtures(tmp_path: Path, rc: int) -> Path:
    d = tmp_path / "fx" / "openshell"
    d.mkdir(parents=True)
    (d / "gateway-login.default.rc").write_text(f"{rc}\n")
    if rc:
        (d / "gateway-login.default.err").write_text("Error: authentication failed (invalid_grant)\n")
    return d.parent


def run_attach(script: Path, tmp_path: Path, login_rc: int = 1) -> tuple[subprocess.CompletedProcess[str], list[str]]:
    tmp_path = Path(tempfile.mkdtemp(dir=tmp_path))  # fresh dir per call (credential file is read-only)
    cred = tmp_path / "env"
    cred.write_text(CRED)
    cred.chmod(0o400)
    log = tmp_path / "stub.log"
    env = {
        "PATH": f"{STUBS}{os.pathsep}{os.environ['PATH']}",
        "HN_STUB_FIXTURES": str(_fixtures(tmp_path, login_rc)),
        "HN_STUB_LOG": str(log),
        "HN_ATTACH_CREDENTIAL_FILE": str(cred),
    }
    r = subprocess.run([str(script), "hn-sandbox-a", "1700000000000"], env=env, capture_output=True, text=True,
                       timeout=60, check=False)
    lines = log.read_text().splitlines() if log.exists() else []
    return r, lines


def assert_auth_failed_semantics(r: subprocess.CompletedProcess[str], calls: list[str]) -> None:
    assert r.returncode == 13, (r.returncode, r.stderr)
    logins = [c for c in calls if " argv=" in c and "gateway login" in c.split(" argv=", 1)[1]]
    assert len(logins) == 1, f"expected exactly one login attempt (no silent retry), saw {len(logins)}"
    assert not any("MUTATING=1" in c for c in calls), "auth failure must not mutate anything"
    assert SENTINEL not in r.stdout + r.stderr + "".join(calls), "secret value leaked"
    assert not any(SENTINEL in c for c in calls), "secret value in argv"
    assert "auth_failed" in r.stderr + r.stdout


# ---- negative controls for the assertions (fake scripts; always run) -------------------------------

def _fake(tmp_path: Path, body: str) -> Path:
    p = tmp_path / "fake-hn-attach"
    p.write_text("#!/bin/sh\n" + body)
    p.chmod(0o755)
    return p


def test_control_assertions_accept_a_conforming_script(tmp_path: Path) -> None:
    ok = _fake(tmp_path, 'openshell gateway login >/dev/null 2>&1 || { echo "hn-attach: auth_failed" >&2; exit 13; }\n')
    r, calls = run_attach(ok, tmp_path)
    assert_auth_failed_semantics(r, calls)


def test_control_assertions_reject_a_silent_retry(tmp_path: Path) -> None:
    retry = _fake(tmp_path, "openshell gateway login >/dev/null 2>&1 || openshell gateway login >/dev/null 2>&1 "
                            '|| { echo "hn-attach: auth_failed" >&2; exit 13; }\n')
    r, calls = run_attach(retry, tmp_path)
    with pytest.raises(AssertionError, match="no silent retry"):
        assert_auth_failed_semantics(r, calls)


def test_control_assertions_reject_wrong_rc_and_leak(tmp_path: Path) -> None:
    wrong = _fake(tmp_path, 'openshell gateway login >/dev/null 2>&1 || { echo "auth_failed" >&2; exit 1; }\n')
    r, calls = run_attach(wrong, tmp_path)
    with pytest.raises(AssertionError):
        assert_auth_failed_semantics(r, calls)
    leak = _fake(tmp_path, f'openshell gateway login >/dev/null 2>&1 || {{ echo "auth_failed {SENTINEL}" >&2; exit 13; }}\n')
    r, calls = run_attach(leak, tmp_path)
    with pytest.raises(AssertionError, match="leaked"):
        assert_auth_failed_semantics(r, calls)


# ---- the real script (workstream E) --------------------------------------------------------------

@pytest.mark.skipif(not HN_ATTACH.exists(), reason="platform/attach/hn-attach not present yet (workstream E "
                    "generalizes it); this test activates automatically once it lands")
def test_hn_attach_login_failure_is_rc13_without_retry(tmp_path: Path) -> None:
    r, calls = run_attach(HN_ATTACH, tmp_path)
    assert_auth_failed_semantics(r, calls)


@pytest.mark.skipif(not HN_ATTACH.exists(), reason="platform/attach/hn-attach not present yet (workstream E)")
def test_hn_attach_login_success_is_not_rc13(tmp_path: Path) -> None:
    """Positive control: with a succeeding login the rc must not be 13 (the stub refuses later verbs)."""
    r, _ = run_attach(HN_ATTACH, tmp_path, login_rc=0)
    assert r.returncode != 13
