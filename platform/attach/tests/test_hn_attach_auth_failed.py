"""hn-attach rc 13 `auth_failed`: a failing gateway login ends the attach, no silent retry (#119).

Runs platform/attach/hn-attach (workstream E) against the Wave 0 openshell stub with a LOCAL fixture
directory. Skipped, with a message, while hn-attach does not exist yet (E generalizes it). The
runner and assertions are validated by negative controls against tiny fake scripts, so the real
tests cannot pass vacuously once the script lands.

Interface assumed (taken from the attach script proven in the proven image, which E ports):
  hn-attach <sandbox> [<expected-start-ms>]; env HN_ATTACH_CRED_FILE (credential file),
  OPENSHELL_BIN (absolute path of the CLI), HN_ATTACH_STATE_DIR (tmpfs state; the script also sets
  HOME and XDG_CONFIG_HOME below it, so a cached oidc_token.json lives under <state>/xdg/openshell/
  gateways/<gateway>/), HERDR_BIN (stub), HERDR_PANE_ID unset (so no `herdr pane report-agent`).
  Sandbox name and workspace come from HN_TEST_SANDBOX / HN_TEST_WORKSPACE because E's naming rule
  may differ; if the script refuses them with rc 2 the test skips with a message instead of failing.

Fixtures (local to this test; candidates for tests/fixtures/openshell/ if A adopts them):
  gateway-login.default.{rc,err}  rc 1, authentication-failure text on stderr (no secret)
  sandbox-get.default.{rc,err}    rc 1, "Unauthenticated" on stderr (case 2: cached token rejected)

Timeout budget: hn-attach's restored-run retry budget defaults to 120 s; the runs below pass an
expected-start argument only with HN_ATTACH_RETRY_TOTAL_S=3 so that a (wrongly) retrying script
terminates quickly, and the subprocess timeout (150 s) exceeds the default budget regardless.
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
GATEWAY = "gw-placeholder"


def cred_text() -> str:
    ws = os.environ.get("HN_TEST_WORKSPACE", "ws-placeholder")
    return (f"OPENSHELL_OIDC_CLIENT_SECRET={SENTINEL}\nOPENSHELL_GATEWAY={GATEWAY}\nOPENSHELL_WORKSPACE={ws}\n")


def run_attach(script: Path, tmp_path: Path, *, login_rc: int = 1, get_rc: int | None = None,
               cached_token: bool = False) -> tuple[subprocess.CompletedProcess[str], list[str]]:
    w = Path(tempfile.mkdtemp(dir=tmp_path))  # fresh dir per call (credential file is read-only)
    cred = w / "env"
    cred.write_text(cred_text())
    cred.chmod(0o400)
    state = w / "state"
    state.mkdir()
    fx = w / "fx" / "openshell"
    fx.mkdir(parents=True)
    (fx / "gateway-login.default.rc").write_text(f"{login_rc}\n")
    if login_rc:
        (fx / "gateway-login.default.err").write_text("Error: authentication failed (invalid_grant)\n")
    if get_rc is not None:
        (fx / "sandbox-get.default.rc").write_text(f"{get_rc}\n")
        (fx / "sandbox-get.default.err").write_text("Error: Unauthenticated\n")
    if cached_token:  # fresh pod has none; a cached one makes the script skip the login bootstrap
        tok = state / "xdg" / "openshell" / "gateways" / GATEWAY / "oidc_token.json"
        tok.parent.mkdir(parents=True)
        tok.write_text("{}\n")
    log = w / "stub.log"
    home = w / "home"
    home.mkdir()
    env = {
        "PATH": f"{STUBS}{os.pathsep}{os.environ['PATH']}",
        "HOME": str(home), "XDG_CONFIG_HOME": str(home / "xdg"),
        "HN_STUB_FIXTURES": str(w / "fx"), "HN_STUB_LOG": str(log),
        "HN_ATTACH_CRED_FILE": str(cred), "HN_ATTACH_STATE_DIR": str(state),
        "OPENSHELL_BIN": str(STUBS / "openshell"), "HERDR_BIN": str(STUBS / "herdr"),
        "HN_ATTACH_RETRY_TOTAL_S": "3", "HN_ATTACH_POLL_S": "1",
    }
    sandbox = os.environ.get("HN_TEST_SANDBOX", "hn-sandbox-a")
    r = subprocess.run([str(script), sandbox, "1700000000000"], env=env, capture_output=True, text=True,
                       timeout=150, check=False)
    return r, (log.read_text().splitlines() if log.exists() else [])


def argv_of(call: str) -> str:
    return call.split(" argv=", 1)[1] if " argv=" in call else ""


def assert_auth_failed_semantics(r: subprocess.CompletedProcess[str], calls: list[str], *,
                                 max_logins: int = 1) -> None:
    assert r.returncode == 13, (r.returncode, r.stderr)
    logins = [c for c in calls if "gateway login" in argv_of(c)]
    assert len(logins) <= max_logins, f"saw {len(logins)} login attempts (no silent retry)"
    gets = [c for c in calls if c.startswith("openshell ") and "sandbox get" in argv_of(c)]
    assert len(gets) <= 1, f"saw {len(gets)} sandbox get attempts (no silent retry)"
    # the classifier counts `gateway login` (writes the token cache) as mutating; it is the one permitted attempt
    assert not any(c.startswith("openshell ") and "MUTATING=1" in c and "gateway login" not in argv_of(c)
                   for c in calls), "mutating openshell call"
    assert SENTINEL not in r.stdout + r.stderr + "".join(calls), "secret value leaked"
    assert "auth_failed" in r.stderr + r.stdout


# ---- negative controls for the assertions (fake scripts; always run) -------------------------------

def _fake(tmp_path: Path, body: str) -> Path:
    p = Path(tempfile.mkdtemp(dir=tmp_path)) / "fake-hn-attach"
    p.write_text("#!/bin/sh\n" + body)
    p.chmod(0o755)
    return p


LOGIN = '"$OPENSHELL_BIN" gateway login -- gw-placeholder >/dev/null 2>&1'
FAIL13 = '{ echo "hn-attach: event=classify result=auth_failed" >&2; exit 13; }'


def test_control_accepts_a_conforming_script(tmp_path: Path) -> None:
    r, calls = run_attach(_fake(tmp_path, f"{LOGIN} || {FAIL13}\n"), tmp_path)
    assert_auth_failed_semantics(r, calls)


def test_control_rejects_a_silent_retry(tmp_path: Path) -> None:
    r, calls = run_attach(_fake(tmp_path, f"{LOGIN} || {LOGIN} || {FAIL13}\n"), tmp_path)
    with pytest.raises(AssertionError, match="no silent retry"):
        assert_auth_failed_semantics(r, calls)


def test_control_rejects_wrong_rc_leak_and_mutation(tmp_path: Path) -> None:
    r, calls = run_attach(_fake(tmp_path, f'{LOGIN} || {{ echo auth_failed >&2; exit 1; }}\n'), tmp_path)
    with pytest.raises(AssertionError):
        assert_auth_failed_semantics(r, calls)
    leak = f'{LOGIN} || {{ echo "auth_failed {SENTINEL}" >&2; exit 13; }}\n'
    r, calls = run_attach(_fake(tmp_path, leak), tmp_path)
    with pytest.raises(AssertionError, match="leaked"):
        assert_auth_failed_semantics(r, calls)
    mut = f'{LOGIN}; "$OPENSHELL_BIN" sandbox create --name x >/dev/null 2>&1; {FAIL13}\n'
    r, calls = run_attach(_fake(tmp_path, mut), tmp_path)
    with pytest.raises(AssertionError):
        assert_auth_failed_semantics(r, calls)


# ---- the real script (workstream E) --------------------------------------------------------------

needs_script = pytest.mark.skipif(
    not HN_ATTACH.exists(),
    reason="platform/attach/hn-attach not present yet (workstream E generalizes it); activates once it lands")


def _skip_if_refused(r: subprocess.CompletedProcess[str]) -> None:
    if r.returncode == 2:
        pytest.skip("hn-attach refused the test sandbox/workspace names (rc 2); set HN_TEST_SANDBOX / "
                    f"HN_TEST_WORKSPACE to names its rule accepts: {r.stderr.strip()[:120]}")


@needs_script
def test_login_failure_is_rc13_without_retry(tmp_path: Path) -> None:
    r, calls = run_attach(HN_ATTACH, tmp_path)
    _skip_if_refused(r)
    assert_auth_failed_semantics(r, calls)
    assert any("gateway login" in argv_of(c) for c in calls), "login was never attempted"


@needs_script
@pytest.mark.xfail(strict=False, reason="the proven script maps only a failed login to rc 13; a cached token "
                   "rejected at `sandbox get` ends rc 3. FIND-113 observed auth_failed at attach; E decides "
                   "whether to classify an Unauthenticated get as 13 (owner-visible contract question).")
def test_cached_token_rejected_at_sandbox_get_is_rc13(tmp_path: Path) -> None:
    r, calls = run_attach(HN_ATTACH, tmp_path, get_rc=1, cached_token=True)
    _skip_if_refused(r)
    assert_auth_failed_semantics(r, calls, max_logins=0)


@needs_script
def test_positive_control_successful_login_is_not_rc13(tmp_path: Path) -> None:
    r, _ = run_attach(HN_ATTACH, tmp_path, login_rc=0)
    _skip_if_refused(r)
    assert r.returncode != 13  # later verbs are refused by the stub; any other rc proves login passed
