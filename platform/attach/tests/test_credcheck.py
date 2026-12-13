"""credcheck: credential-file format and expiry checks, with negative controls (#119)."""
from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[3]
CREDCHECK = ROOT / "platform" / "attach" / "credcheck"
SENTINEL = "s3ntinel-not-a-real-secret-value"
GOOD = (
    f"OPENSHELL_OIDC_CLIENT_SECRET={SENTINEL}\n"
    "OPENSHELL_GATEWAY=gw-placeholder\n"
    "OPENSHELL_WORKSPACE=ws-placeholder\n"
)


def run(*args: str, tz: str | None = None) -> subprocess.CompletedProcess[str]:
    env = {"PATH": os.environ["PATH"]}
    if tz:
        env["TZ"] = tz
    return subprocess.run([sys.executable, "-I", str(CREDCHECK), *args], env=env, capture_output=True,
                          text=True, check=False)


def cred(tmp_path: Path, text: str, mode: int = 0o400) -> Path:
    p = tmp_path / f"env{mode:o}"
    p.unlink(missing_ok=True)
    p.write_text(text)
    p.chmod(mode)
    return p


def meta(tmp_path: Path, issued: str, expires: str) -> Path:
    p = tmp_path / "meta.yaml"
    p.write_text(f"credentials:\n  - role: gateway-oidc-client\n    issued: {issued}\n"
                 f"    expires: {expires}\n    rotation_owner: owner\n")
    return p


# ---- credential file ----------------------------------------------------------------------------

def test_good_file_passes_and_prints_no_value(tmp_path: Path) -> None:
    r = run("file", str(cred(tmp_path, GOOD)))
    assert r.returncode == 0, r.stdout
    assert SENTINEL not in r.stdout + r.stderr


def test_optional_keys_accepted(tmp_path: Path) -> None:
    extra = GOOD + "OPENSHELL_SYSTEM_GATEWAY_DIR=/var/run/x\nHN_ATTACH_MTLS_DIR=/var/run/m\n"
    assert run("file", str(cred(tmp_path, extra, 0o600))).returncode == 0


def test_relative_mtls_dir_is_rejected(tmp_path: Path) -> None:
    r = run("file", str(cred(tmp_path, GOOD + "HN_ATTACH_MTLS_DIR=relative/m\n", 0o600)))
    assert r.returncode == 10 and "absolute" in r.stdout


@pytest.mark.parametrize("bad,why", [
    (GOOD + "AWS_SECRET_ACCESS_KEY=abc\n", "forbidden key"),
    (GOOD + "export OPENSHELL_GATEWAY=x\n", "export prefix"),
    (GOOD.replace(SENTINEL, f'"{SENTINEL}"'), "double-quoted value"),
    (GOOD.replace(SENTINEL, f"'{SENTINEL}'"), "single-quoted value"),
    (GOOD.replace(SENTINEL, "$(cat /etc/passwd)"), "command substitution"),
    (GOOD.replace(SENTINEL, "a b"), "whitespace in value"),
    (GOOD + "OPENSHELL_GATEWAY=other\n", "duplicate key"),
    (GOOD + "# comment\n", "comment line"),
    (GOOD.replace("OPENSHELL_WORKSPACE=ws-placeholder", "OPENSHELL_WORKSPACE=default"), "default workspace"),
    (GOOD.replace(f"OPENSHELL_OIDC_CLIENT_SECRET={SENTINEL}\n", ""), "missing required key"),
    (GOOD.replace(SENTINEL, ""), "empty value"),
    (GOOD.replace("\n", "\r\n"), "CRLF"),
    (GOOD + "OPENSHELL_GATEWAY = x\n", "spaces around ="),
    (GOOD.replace(SENTINEL, "a\x00b"), "NUL in value"),
    (GOOD.replace(SENTINEL, "a\x01b"), "control char in value"),
    (GOOD.replace(SENTINEL, "a\x7fb"), "DEL in value"),
    (GOOD.replace(SENTINEL, "caf\u00e9"), "non-ASCII in value"),
    (GOOD.replace(SENTINEL, "a\u200bb"), "zero-width char in value"),
])
def test_invalid_file_rejected_rc10_without_leaking(tmp_path: Path, bad: str, why: str) -> None:
    r = run("file", str(cred(tmp_path, bad)))
    assert r.returncode == 10, (why, r.stdout)
    assert SENTINEL not in r.stdout + r.stderr, why
    assert "cat /etc/passwd" not in r.stdout


@pytest.mark.parametrize("mode", [0o640, 0o644, 0o604, 0o660, 0o777])
def test_group_or_world_accessible_rejected_rc11(tmp_path: Path, mode: int) -> None:
    r = run("file", str(cred(tmp_path, GOOD, mode)))
    assert r.returncode == 11 and SENTINEL not in r.stdout


def test_missing_file_rc11(tmp_path: Path) -> None:
    assert run("file", str(tmp_path / "nope")).returncode == 11


def test_forbidden_key_name_not_echoed(tmp_path: Path) -> None:
    r = run("file", str(cred(tmp_path, GOOD + "MY_PRIVATE_THING=1\n")))
    assert r.returncode == 10 and "MY_PRIVATE_THING" not in r.stdout


# ---- expiry metadata ----------------------------------------------------------------------------
# 90-day credential, issued 2027-01-01, expires 2027-04-01 (lead 7 d, blackout 24 h).

@pytest.mark.parametrize("now,rc", [
    ("2027-02-01", 0),
    ("2027-03-24", 0),             # 8 d left
    ("2027-03-25", 20),            # exactly 7 d left: inside the lead time
    ("2027-03-30", 20),
    ("2027-03-31T00:00:01Z", 21),  # < 24 h
    ("2027-03-31", 21),            # exactly 24 h
    ("2027-04-01", 22),
    ("2027-05-01", 22),
])
def test_expiry_thresholds(tmp_path: Path, now: str, rc: int) -> None:
    assert run("meta", str(meta(tmp_path, "2027-01-01", "2027-04-01")), "--now", now).returncode == rc


@pytest.mark.parametrize("now,rc", [
    ("2027-01-02", 0),    # lifetime 10 d: lead 5 d
    ("2027-01-06", 20),   # 5 d left
    ("2027-01-10", 21),
])
def test_short_lived_uses_half_lifetime(tmp_path: Path, now: str, rc: int) -> None:
    assert run("meta", str(meta(tmp_path, "2027-01-01", "2027-01-11")), "--now", now).returncode == rc


def test_14_day_credential_uses_7_days(tmp_path: Path) -> None:
    p = meta(tmp_path, "2027-01-01", "2027-01-15")
    assert run("meta", str(p), "--now", "2027-01-07").returncode == 0
    assert run("meta", str(p), "--now", "2027-01-08").returncode == 20


@pytest.mark.parametrize("issued,expires", [
    ("2027-01-01", "2027-13-01"), ("2027-02-30", "2027-04-01"), ("2027-1-1", "2027-04-01"),
    ("tomorrow", "2027-04-01"), ("2027-04-01", "2027-01-01"), ("2027-04-01", "2027-04-01"),
])
def test_malformed_dates_fail_closed_rc12(tmp_path: Path, issued: str, expires: str) -> None:
    assert run("meta", str(meta(tmp_path, issued, expires)), "--now", "2027-02-01").returncode == 12


@pytest.mark.parametrize("body", [
    "", "credentials: []\n", "credentials:\n  - issued: 2027-01-01\n",
    "credentials:\n  - issued: 2027-01-01\n    expires: 2027-04-01\n    rotation_owner: o\n    host: x\n",
    "other: 1\n", "credentials:\n  - issued: 2027-01-01\n    issued: 2027-01-02\n",
])
def test_missing_or_malformed_meta_fails_closed(tmp_path: Path, body: str) -> None:
    p = tmp_path / "m.yaml"
    p.write_text(body)
    assert run("meta", str(p), "--now", "2027-02-01").returncode == 12


def test_missing_meta_file_rc12(tmp_path: Path) -> None:
    assert run("meta", str(tmp_path / "none.yaml")).returncode == 12


def test_worst_entry_wins(tmp_path: Path) -> None:
    p = tmp_path / "m.yaml"
    p.write_text("credentials:\n"
                 "  - issued: 2027-01-01\n    expires: 2027-04-01\n    rotation_owner: o\n"
                 "  - issued: 2026-01-01\n    expires: 2027-02-01\n    rotation_owner: o\n")
    assert run("meta", str(p), "--now", "2027-02-02").returncode == 22


def test_all_combines_and_takes_max(tmp_path: Path) -> None:
    m = meta(tmp_path, "2027-01-01", "2027-04-01")
    assert run("all", str(cred(tmp_path, GOOD)), str(m), "--now", "2027-02-01").returncode == 0
    assert run("all", str(cred(tmp_path, GOOD)), str(m), "--now", "2027-03-30").returncode == 20
    assert run("all", str(cred(tmp_path, GOOD, 0o644)), str(m), "--now", "2027-03-30").returncode == 11
    assert run("all", str(cred(tmp_path, GOOD)), str(m), "--now", "2027-05-01").returncode == 22


@pytest.mark.parametrize("argv", [(), ("bogus",), ("file",), ("meta", "a", "b"), ("meta", "--now"),
                                  ("meta", "--now", "garbage")])
def test_usage_errors_rc2(argv: tuple[str, ...]) -> None:
    assert run(*argv).returncode == 2


def test_repo_meta_is_non_secret_and_fails_closed_until_issued() -> None:
    assert run("meta", "--now", "2027-01-01").returncode == 12  # empty list: owner must record the issue


def test_warning_never_masks_a_file_error(tmp_path: Path) -> None:
    m = meta(tmp_path, "2027-01-01", "2027-04-01")
    bad = cred(tmp_path, GOOD + "UNKNOWN_KEY=1\n")
    assert run("all", str(bad), str(m), "--now", "2027-03-30").returncode == 10


def test_bad_mode_is_kept_when_format_also_bad(tmp_path: Path) -> None:
    assert run("file", str(cred(tmp_path, GOOD + "UNKNOWN_KEY=1\n", 0o644))).returncode == 11
    p = tmp_path / "bin"
    p.write_bytes(b"\xff\xfe\x00")
    p.chmod(0o644)
    assert run("file", str(p)).returncode == 11
    p2 = tmp_path / "bin2"
    p2.write_bytes(b"\xff\xfe\x00")
    p2.chmod(0o400)
    assert run("file", str(p2)).returncode == 10


def test_cr_check_alone_is_rc10(tmp_path: Path) -> None:
    r = run("file", str(cred(tmp_path, GOOD.replace("\n", "\r\n"))))
    assert r.returncode == 10 and "CR characters" in r.stdout


def test_symlinked_file_is_followed_and_checked(tmp_path: Path) -> None:
    real = cred(tmp_path, GOOD)
    link = tmp_path / "link"
    link.symlink_to(real)
    assert run("file", str(link)).returncode == 0
    real.chmod(0o644)
    assert run("file", str(link)).returncode == 11


def test_directory_is_not_a_credential_file(tmp_path: Path) -> None:
    assert run("file", str(tmp_path)).returncode == 11


def test_owner_only_modes_pass(tmp_path: Path) -> None:
    assert run("file", str(cred(tmp_path, GOOD, 0o600))).returncode == 0


def multi(tmp_path: Path, *spans: tuple[str, str]) -> Path:
    p = tmp_path / "multi.yaml"
    p.write_text("credentials:\n" + "".join(
        f"  - issued: {i}\n    expires: {e}\n    rotation_owner: o\n" for i, e in spans))
    return p


def test_blackout_and_expired_entries_yield_expired(tmp_path: Path) -> None:
    p = multi(tmp_path, ("2027-01-01", "2027-04-01"), ("2026-01-01", "2027-04-01"))
    assert run("meta", str(p), "--now", "2027-03-31T12:00:00Z").returncode == 21
    p = multi(tmp_path, ("2027-01-01", "2027-04-01"), ("2026-01-01", "2027-03-30"))
    assert run("meta", str(p), "--now", "2027-03-31T12:00:00Z").returncode == 22


def test_blackout_beats_lead_warning_and_ok(tmp_path: Path) -> None:
    p = multi(tmp_path, ("2027-01-01", "2027-04-01"), ("2027-01-01", "2027-04-05"), ("2027-01-01", "2028-01-01"))
    assert run("meta", str(p), "--now", "2027-03-31T12:00:00Z").returncode == 21


def test_one_day_credential_blackout(tmp_path: Path) -> None:
    p = multi(tmp_path, ("2027-01-01", "2027-01-02"))
    assert run("meta", str(p), "--now", "2027-01-01T06:00:00Z").returncode == 21
    assert run("meta", str(p), "--now", "2027-01-02T00:00:00Z").returncode == 22


def test_lead_days_override_is_a_floor_not_a_cap(tmp_path: Path) -> None:
    p = meta(tmp_path, "2027-01-01", "2027-01-11")  # 10 d life: half-life lead 5 d
    assert run("meta", str(p), "--now", "2027-01-06", "--lead-days", "3").returncode == 20
    assert run("meta", str(p), "--now", "2027-01-05", "--lead-days", "3").returncode == 0
    q = meta(tmp_path, "2027-01-01", "2027-04-01")
    assert run("meta", str(q), "--now", "2027-02-01", "--lead-days", "100").returncode == 20


def test_all_error_precedence(tmp_path: Path) -> None:
    badm = tmp_path / "bad.yaml"
    badm.write_text("nonsense\n")
    assert run("all", str(cred(tmp_path, GOOD + "UNKNOWN_KEY=1\n")), str(badm)).returncode == 12
    good_m = meta(tmp_path, "2027-01-01", "2027-04-01")
    assert run("all", str(cred(tmp_path, GOOD, 0o644)), str(good_m), "--now", "2027-05-01").returncode == 22
    assert run("all", str(cred(tmp_path, GOOD, 0o644)), str(badm)).returncode == 12


def test_naive_now_is_utc_not_local(tmp_path: Path) -> None:
    p = meta(tmp_path, "2027-01-01", "2027-04-01")
    for tz in ("Asia/Tokyo", "America/Los_Angeles", "UTC"):
        assert run("meta", str(p), "--now", "2027-03-25T00:00:00", tz=tz).returncode == 20, tz
        assert run("meta", str(p), "--now", "2027-03-24T23:59:59", tz=tz).returncode == 0, tz


def test_meta_with_entries_after_empty_inline_list_rejected(tmp_path: Path) -> None:
    p = tmp_path / "m.yaml"
    p.write_text("credentials: []\n  - issued: 2027-01-01\n    expires: 2028-01-01\n    rotation_owner: o\n")
    assert run("meta", str(p), "--now", "2027-02-01").returncode == 12


def test_non_utf8_meta_does_not_echo_bytes(tmp_path: Path) -> None:
    p = tmp_path / "m.yaml"
    p.write_bytes(b"credentials:\n  - issued: \xff\xfe\n")
    r = run("meta", str(p))
    assert r.returncode == 12 and "0xff" not in r.stdout and "position" not in r.stdout and "UnicodeDecodeError" in r.stdout


def test_bad_mode_beats_crlf(tmp_path: Path) -> None:
    assert run("file", str(cred(tmp_path, GOOD.replace("\n", "\r\n"), 0o644))).returncode == 11


def test_fifo_is_rejected_without_blocking(tmp_path: Path) -> None:
    fifo = tmp_path / "fifo"
    os.mkfifo(fifo, 0o600)
    r = subprocess.run([sys.executable, "-I", str(CREDCHECK), "file", str(fifo)], capture_output=True, text=True,
                       timeout=10, check=False)
    assert r.returncode == 11
