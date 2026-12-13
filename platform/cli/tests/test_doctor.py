"""`hn doctor` (#138): read-only checks, each with a positive and a negative control; zero mutating calls."""
from __future__ import annotations

import json
import sys
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest
from cli_world import DIGEST, World, make_cfg
from helpers import ROOT
from hn import doctor
from hn import exitcodes as rc
from hn.lifecycle import Context
from hn.main import main
from hn.runner import RecordingRunner, SubprocessRunner

LOCK = """schema: 1
inputs:
  herdr_version: 0.9.5
images:
  agent:
    repository: r.example.invalid/agent
    containerfile: platform/images/agent/Containerfile
    digest: sha256:%s
    status: %s
  herdr:
    repository: r.example.invalid/herdr
    digest: sha256:%s
    status: placeholder
"""
AGENT_HEX = "0" * 64


def meta(days: int | None) -> str:
    """credential-meta.yaml expiring in `days` days (None: no entry)."""
    if days is None:
        return "credentials: []\n"
    today = datetime.now(UTC).date()
    return (f"credentials:\n  - role: gateway-oidc-client\n    issued: {(today - timedelta(days=100)).isoformat()}\n"
            f"    expires: {(today + timedelta(days=days)).isoformat()}\n    rotation_owner: owner\n")


def repo_root(tmp: Path, *, days: int | None = 90, lock: str | None = None) -> Path:
    (tmp / "deploy").mkdir(exist_ok=True)
    (tmp / "platform" / "attach").mkdir(parents=True, exist_ok=True)
    for f in ("credcheck", "hn-attach"):
        link = tmp / "platform" / "attach" / f
        if not link.exists():
            link.symlink_to(ROOT / "platform" / "attach" / f)
    (tmp / "deploy" / "credential-meta.yaml").write_text(meta(days), encoding="utf-8")
    (tmp / "deploy" / "images.lock.yaml").write_text(lock if lock is not None else LOCK % (AGENT_HEX, "published", "1" * 64), encoding="utf-8")
    return tmp


def cred_file(tmp: Path, workspace: str, mode: int = 0o600) -> str:
    p = tmp / "cred.env"
    p.write_text(f"OPENSHELL_GATEWAY=gw\nOPENSHELL_WORKSPACE={workspace}\nOPENSHELL_OIDC_CLIENT_SECRET=do-not-print-me\n", encoding="utf-8")
    p.chmod(mode)
    return str(p)


def run(tmp: Path, world: World | None = None, *, root: Path | None = None, cfg_over: dict[str, object] | None = None,
        ) -> tuple[list[doctor.Check], int, RecordingRunner, RecordingRunner]:
    runner = RecordingRunner(handler=world or World())
    local = RecordingRunner()
    real = SubprocessRunner()
    local.handler = lambda argv: real.run(list(argv))  # really runs credcheck; recorded
    ctx = Context(make_cfg(**(cfg_over or {})), runner)
    checks = doctor.run_checks(ctx, root or repo_root(tmp), local)
    return checks, doctor.exit_code(checks), runner, local


def by(checks: list[doctor.Check]) -> dict[str, doctor.Check]:
    return {c.name: c for c in checks}


def test_all_ok_exits_zero_and_makes_no_mutating_call(tmp_path: Path) -> None:
    cfg = {"gateway": {"name": "gw", "workspace": "herdrnetes", "credential_file": cred_file(tmp_path, "herdrnetes")},
           "git": {"user_name": "A B", "user_email": "1+x@users.noreply.github.com"}}
    checks, code, runner, local = run(tmp_path, cfg_over=cfg)
    got = by(checks)
    assert {n: c.status for n, c in got.items()} == {"config": "ok", "workspace": "ok", "credential": "ok", "allowlist": "ok", "image": "ok",
                                                      "gateway": "ok", "herdr": "ok"}, got
    assert code == 0
    assert runner.calls and runner.mutating_count == 0
    assert len(local.calls) == 1 and local.calls[0][3] == "meta"  # the one local subprocess: credcheck meta


def test_workspace_mismatch_between_config_and_credential_file_is_a_problem(tmp_path: Path) -> None:
    cfg = {"gateway": {"name": "gw", "workspace": "herdrnetes", "credential_file": cred_file(tmp_path, "otherws")}}
    checks, code, _, _ = run(tmp_path, cfg_over=cfg)
    w = by(checks)["workspace"]
    assert w.status == "problem" and "'herdrnetes'" in w.detail and "'otherws'" in w.detail and code == 8
    assert "do-not-print-me" not in json.dumps([c.__dict__ for c in checks])


def test_workspace_check_skips_without_a_credential_file_and_is_unknown_when_unreadable(tmp_path: Path) -> None:
    assert by(run(tmp_path)[0])["workspace"].status == "skip"
    cfg = {"gateway": {"name": "gw", "workspace": "herdrnetes", "credential_file": str(tmp_path / "missing")}}
    checks, code, _, _ = run(tmp_path, cfg_over=cfg)
    assert by(checks)["workspace"].status == "unknown" and code == 5


@pytest.mark.parametrize(("days", "status", "word"), [(90, "ok", "outside"), (3, "warn", "lead time"),
                                                      (-2, "problem", "expired"), (None, "unknown", "fails closed")])
def test_credential_expiry_from_credcheck_meta(tmp_path: Path, days: int | None, status: str, word: str) -> None:
    checks, _, _, local = run(tmp_path, root=repo_root(tmp_path, days=days))
    c = by(checks)["credential"]
    assert c.status == status and word in c.detail
    assert "gateway-oidc-client" not in c.detail  # credcheck's own output is never echoed


def test_credential_is_unknown_when_credcheck_is_not_found(tmp_path: Path) -> None:
    assert by(run(tmp_path, root=tmp_path / "nothing-here")[0])["credential"].status == "unknown"


def test_image_digest_vs_lock(tmp_path: Path) -> None:
    other = "r.example.invalid/agent@sha256:" + "f" * 64
    assert by(run(tmp_path)[0])["image"].status == "ok"
    d = tmp_path / "differs"
    d.mkdir()
    assert by(run(tmp_path, root=repo_root(d, lock=LOCK % ("a" * 64, "published", "1" * 64)))[0])["image"].status == "problem"
    p = tmp_path / "placeholder"
    p.mkdir()
    pl = by(run(tmp_path, root=repo_root(p, lock=LOCK % (AGENT_HEX, "placeholder", "1" * 64)))[0])["image"]
    assert pl.status == "warn" and "placeholder" in pl.detail
    n = tmp_path / "unlisted"
    n.mkdir()
    assert by(run(tmp_path, root=repo_root(n), cfg_over={"images": {"agent": other.replace("agent", "elsewhere")}})[0])["image"].status == "warn"
    assert DIGEST.endswith(AGENT_HEX)
    assert by(run(tmp_path, cfg_over={"images": {}})[0])["image"].status == "skip"
    z = tmp_path / "nolock"
    z.mkdir()
    assert by(run(tmp_path, root=z)[0])["image"].status == "unknown"


def test_gateway_and_herdr_reachability(tmp_path: Path) -> None:
    checks, code, runner, _ = run(tmp_path, World(list_rc=1))
    assert by(checks)["gateway"].status == "problem" and code == 8 and runner.mutating_count == 0
    checks, code, _, _ = run(tmp_path, World(session_rc=1))
    assert by(checks)["herdr"].status == "problem" and code == 8
    checks, code, _, _ = run(tmp_path, World(session_text="not json"))
    assert by(checks)["herdr"].status == "unknown" and code == 5
    checks, code, _, _ = run(tmp_path, World(list_text="Error: something\n"))
    assert by(checks)["gateway"].status == "unknown" and code == 5


def test_unknown_wins_over_warning_and_a_warning_is_never_exit_zero(tmp_path: Path) -> None:
    warn = [doctor.Check("a", "warn", ""), doctor.Check("b", "ok", "")]
    assert doctor.exit_code(warn) == 8
    assert doctor.exit_code([*warn, doctor.Check("c", "unknown", "")]) == 5
    assert doctor.exit_code([doctor.Check("a", "skip", ""), doctor.Check("b", "ok", "")]) == 0


def test_config_summary_warns_on_missing_pieces(tmp_path: Path) -> None:
    c = by(run(tmp_path)[0])["config"]  # make_cfg has no [git] identity
    assert c.status == "warn" and "[git]" in c.detail and "hydrate" in c.detail
    c2 = by(run(tmp_path, cfg_over={"images": {}, "identity": {}, "repos": {}})[0])["config"]
    assert all(x in c2.detail for x in ("images.agent", "identity.principal_argv", "[repos.*]"))


def test_main_doctor_reports_an_invalid_config_as_a_problem_not_a_crash(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    bad = tmp_path / "c.toml"
    bad.write_text('[gateway]\nname = "gw"\nworkspace = "default"\n', encoding="utf-8")
    assert main(["--config", str(bad), "doctor", "--json"]) == 8
    d = json.loads(capsys.readouterr().out)
    assert d["ok"] is False and d["checks"][0]["name"] == "config" and d["checks"][0]["status"] == "problem"
    assert main(["--config", str(tmp_path / "absent.toml"), "doctor"]) == 8


def test_main_doctor_json_and_text_through_the_cli_entry(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    ctx = Context(make_cfg(), RecordingRunner(handler=World()))
    code = main(["doctor", "--json", "--repo-root", str(repo_root(tmp_path))], ctx=ctx)
    d = json.loads(capsys.readouterr().out)
    assert code == 8 and d["schema_version"] == 1 and [c["name"] for c in d["checks"]] == [
        "config", "workspace", "credential", "allowlist", "image", "gateway", "herdr"]  # warn: config lacks [git]; skip: no credential file
    assert main(["doctor", "--repo-root", str(tmp_path / "x")], ctx=ctx) == 5  # no lock, no credcheck: unknown wins
    assert "doctor:" in capsys.readouterr().out and rc.UNKNOWN == 5 and sys.version_info >= (3, 11)


def test_image_check_is_unknown_for_a_non_utf8_lock_or_an_entry_without_recognised_fields(tmp_path: Path) -> None:
    a = tmp_path / "a"
    a.mkdir()
    r = repo_root(a)
    (r / "deploy" / "images.lock.yaml").write_bytes(b"images:\n  agent:\n    repository: \xff\xfe\n")
    assert by(run(tmp_path, root=r)[0])["image"].status == "unknown"
    b = tmp_path / "b"
    b.mkdir()
    r2 = repo_root(b, lock="images:\n  agent:\n    note: x\n")
    assert by(run(tmp_path, root=r2)[0])["image"].status == "unknown"


def test_credcheck_is_run_isolated(tmp_path: Path) -> None:
    _, _, _, local = run(tmp_path)
    assert local.calls[0][1] == "-I"
    env = doctor._minimal_env()
    assert set(env) <= {"PATH", "LANG"}


def test_allowlist_consistency_positive_and_negative_controls(tmp_path: Path) -> None:
    assert by(run(tmp_path)[0])["allowlist"].status == "ok"
    root = repo_root(_sub(tmp_path, "drift"))
    (root / "platform" / "attach" / "hn-attach").unlink()
    text = (ROOT / "platform" / "attach" / "hn-attach").read_text()
    (root / "platform" / "attach" / "hn-attach").write_text(text.replace(" HN_ATTACH_MTLS_DIR\"", "\"", 1), encoding="utf-8")
    checks, code, _, _ = run(tmp_path, root=root)
    c = by(checks)["allowlist"]
    assert c.status == "problem" and "HN_ATTACH_MTLS_DIR" in c.detail and "ignores" in c.detail and code == 8
    (root / "platform" / "attach" / "hn-attach").write_text("#!/bin/sh\n", encoding="utf-8")
    assert by(run(tmp_path, root=root)[0])["allowlist"].status == "unknown"


def test_allowlist_keys_reports_the_reverse_direction_as_a_warning(tmp_path: Path) -> None:
    root = repo_root(_sub(tmp_path, "rev"))
    (root / "platform" / "attach" / "hn-attach").unlink()
    text = (ROOT / "platform" / "attach" / "hn-attach").read_text()
    (root / "platform" / "attach" / "hn-attach").write_text(text.replace('HN_ATTACH_MTLS_DIR"', 'HN_ATTACH_MTLS_DIR OPENSHELL_EXTRA"', 1), encoding="utf-8")
    c = by(run(tmp_path, root=root)[0])["allowlist"]
    assert c.status == "warn" and "OPENSHELL_EXTRA" in c.detail


def _sub(tmp: Path, name: str) -> Path:
    (tmp / name).mkdir()
    return tmp / name
