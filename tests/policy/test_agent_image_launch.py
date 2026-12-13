"""hn-launch modes (fresh/resume/refuse) against a fake agent binary. Offline: no network, no real agent, no credential.

The sandbox root, the agent binary and the settings seed are redirected with HN_LAUNCH_TEST=1 (honoured only then).
"""
from __future__ import annotations

import os
import shutil
import subprocess
import threading
import time
import uuid
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
LAUNCH = ROOT / "platform" / "images" / "agent" / "hn-launch"
SEED = ROOT / "platform" / "images" / "agent" / "claude-settings-seed.json"
PH_PREFIX = "openshell" + ":resolve:"
PLACEHOLDER = PH_PREFIX + "env:v1_ANTHROPIC_API_KEY"
REAL_SHAPE = "sk-ant-" + "api03-SYNTHETIC0000000000000000000000"

SHELLS = [["sh"], ["bash", "--posix"]] + ([["dash"]] if shutil.which("dash") else [])
FAKE_AGENT = """#!/bin/sh
{
  echo "pwd=$(pwd)"
  for a in "$@"; do echo "arg=$a"; done
  echo "home=$HOME"; echo "cfg=$CLAUDE_CONFIG_DIR"
  echo "auth_token=${ANTHROPIC_AUTH_TOKEN:-unset}"; echo "oauth=${CLAUDE_CODE_OAUTH_TOKEN:-unset}"; echo "capikey=${CLAUDE_API_KEY:-unset}"
  echo "rit=${CLAUDE_CODE_RESUME_INTERRUPTED_TURN:-unset}"; echo "rx=${CLAUDE_CODE_RESUME_FOO:-unset}"
  echo "gt=${GIT_TRACE:-unset}"; echo "gtc=${GIT_TRACE_CURL:-unset}"
  echo "telemetry=${DISABLE_TELEMETRY:-unset}"; echo "errrep=${DISABLE_ERROR_REPORTING:-unset}"; echo "tp=${GIT_TERMINAL_PROMPT:-unset}"
  case ${ANTHROPIC_API_KEY:-} in @PP@*) echo "key=placeholder" ;; '') echo "key=absent" ;; *) echo "key=other" ;; esac
} >"$OUTF"
""".replace("@PP@", PH_PREFIX)


class Sandbox:
    def __init__(self, tmp: Path) -> None:
        self.root = tmp / "sandbox"
        self.out = tmp / "agent.out"
        self.agent = tmp / "fakeagent"
        self.agent.write_text(FAKE_AGENT)
        self.agent.chmod(0o755)
        (self.root / ".hn").mkdir(parents=True)
        (self.root / "work").mkdir()

    def marker(self, alias: str | None = "repo-a") -> None:
        (self.root / ".hn" / "ready").write_text("" if alias is None else f"alias={alias}\npath=/sandbox/work/{alias}\n")

    def workdir(self, alias: str = "repo-a") -> Path:
        d = self.root / "work" / alias
        d.mkdir(parents=True, exist_ok=True)
        return d

    def run(self, *args: str, shell: list[str] | None = None, env: dict[str, str] | None = None,
            test_mode: bool = True, timeout_s: str = "0", poll: str = "1") -> subprocess.CompletedProcess[str]:
        e = {
            "PATH": os.environ["PATH"], "OUTF": str(self.out), "ANTHROPIC_API_KEY": PLACEHOLDER,
            "HN_READY_TIMEOUT": timeout_s, "HN_READY_POLL": poll,
        }
        if test_mode:
            e.update(HN_LAUNCH_TEST="1", HN_SANDBOX_ROOT=str(self.root), HN_AGENT_BIN=str(self.agent),
                     HN_SETTINGS_SEED=str(SEED))
        e.update(env or {})
        return subprocess.run([*(shell or ["sh"]), str(LAUNCH), *args], env=e, capture_output=True, text=True, timeout=30)

    def agent_out(self) -> dict[str, list[str]]:
        d: dict[str, list[str]] = {}
        for line in self.out.read_text().splitlines():
            k, _, v = line.partition("=")
            d.setdefault(k, []).append(v)
        return d

    def session(self) -> dict[str, str]:
        text = (self.root / ".hn" / "agent-session").read_text()
        return dict(line.split("=", 1) for line in text.splitlines())

    def transcript(self, sid: str, slug: str = "slug") -> Path:
        p = self.root / ".claude" / "projects" / slug / f"{sid}.jsonl"
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text('{"type":"user"}\n')
        return p


@pytest.fixture
def sb(tmp_path: Path) -> Sandbox:
    return Sandbox(tmp_path)


def started(s: Sandbox) -> bool:
    return s.out.exists()


# ---------------------------------------------------------------- fresh
@pytest.mark.parametrize("shell", SHELLS, ids=lambda s: s[0])
def test_fresh_starts_agent_in_alias_dir(sb: Sandbox, shell: list[str]) -> None:
    sb.marker("repo-a")
    wd = sb.workdir()
    r = sb.run(shell=shell)
    assert r.returncode == 0, r.stderr
    o = sb.agent_out()
    assert o["pwd"] == [str(wd)]
    assert o["arg"][0] == "--session-id" and len(o["arg"]) == 2
    sess = sb.session()
    assert sess["session"] == o["arg"][1] and sess["alias"] == "repo-a" and sess["agent"] == "claude"
    uuid.UUID(sess["session"])
    assert o["home"] == [str(sb.root)] and o["cfg"] == [str(sb.root / ".claude")]
    assert o["telemetry"] == ["1"] and o["errrep"] == ["1"] and o["tp"] == ["0"]
    assert (sb.root / ".claude" / "settings.json").read_text() == SEED.read_text()


def test_fresh_alias_from_argument_or_env(sb: Sandbox) -> None:
    sb.marker(None)  # marker without content: alias must come from elsewhere
    sb.workdir("viaarg")
    assert sb.run("viaarg").returncode == 0
    assert sb.agent_out()["pwd"] == [str(sb.root / "work" / "viaarg")]
    shutil.rmtree(sb.root / ".hn")
    (sb.root / ".hn").mkdir()
    sb.marker(None)
    sb.out.unlink()
    sb.workdir("viaenv")
    assert sb.run(env={"HN_REPO_ALIAS": "viaenv"}).returncode == 0
    assert sb.agent_out()["pwd"] == [str(sb.root / "work" / "viaenv")]


def test_fresh_waits_for_marker_then_starts(sb: Sandbox) -> None:
    sb.workdir()
    threading.Timer(1.5, sb.marker).start()
    t0 = time.monotonic()
    r = sb.run(timeout_s="10", poll="1")
    assert r.returncode == 0, r.stderr
    assert time.monotonic() - t0 >= 1.0
    assert started(sb)


def test_fresh_timeout_without_marker_does_not_start(sb: Sandbox) -> None:
    sb.workdir()
    r = sb.run("repo-a", timeout_s="2", poll="1")
    assert r.returncode == 3 and "ready marker not present" in r.stderr
    assert not started(sb) and not (sb.root / ".hn" / "agent-session").exists()


def test_fresh_zero_timeout_checks_once(sb: Sandbox) -> None:
    sb.workdir()
    sb.marker()
    assert sb.run(timeout_s="0").returncode == 0  # marker already there: a zero timeout still succeeds


def test_symlinked_marker_is_not_a_marker(sb: Sandbox, tmp_path: Path) -> None:
    sb.workdir()
    real = tmp_path / "elsewhere"
    real.write_text("repo-a\n")
    (sb.root / ".hn" / "ready").symlink_to(real)
    r = sb.run("repo-a")
    assert r.returncode == 3 and not started(sb)


def test_marker_directory_is_not_a_marker(sb: Sandbox) -> None:
    sb.workdir()
    (sb.root / ".hn" / "ready").mkdir()
    assert sb.run("repo-a").returncode == 3 and not started(sb)


def test_missing_work_dir_refuses(sb: Sandbox) -> None:
    sb.marker()
    r = sb.run()
    assert r.returncode == 1 and "work directory" in r.stderr and not started(sb)
    assert not (sb.root / ".hn" / "agent-session").exists()


def test_work_dir_symlink_refused(sb: Sandbox, tmp_path: Path) -> None:
    sb.marker()
    (tmp_path / "outside").mkdir()
    (sb.root / "work" / "repo-a").symlink_to(tmp_path / "outside")
    assert sb.run().returncode == 1 and not started(sb)


@pytest.mark.parametrize("alias", ["../etc", "Repo", "a b", "-x", "a/b", "a" * 33, "a;b", "a\nb", "x.y", "a_b"])
def test_bad_alias_argument(sb: Sandbox, alias: str) -> None:
    sb.marker()
    sb.workdir()
    r = sb.run(alias)
    assert r.returncode == 2 and "alias" in r.stderr and not started(sb)


@pytest.mark.parametrize("content", ["alias=../x\n", "alias=UPPER\n", "alias=a b\n", "alias=\n", "\n", "",
                                      "repo-a\n", "path=/x\nalias=repo-a\n"])  # bare / not-first-line alias is refused
def test_bad_alias_in_marker(sb: Sandbox, content: str) -> None:
    (sb.root / ".hn" / "ready").write_text(content)
    r = sb.run()
    assert r.returncode == 2 and not started(sb)


def test_boundary_alias_lengths_accepted(sb: Sandbox) -> None:
    for alias in ("a", "a" * 32, "0-9"):
        sb.marker(alias)
        sb.workdir(alias)
        shutil.rmtree(sb.root / ".hn")
        (sb.root / ".hn").mkdir()
        sb.marker(alias)
        assert sb.run().returncode == 0, alias


def test_marker_alias_mismatch_refused(sb: Sandbox) -> None:
    sb.marker("repo-a")
    sb.workdir("repo-b")
    r = sb.run("repo-b")
    assert r.returncode == 1 and "differs" in r.stderr and not started(sb)


def test_bad_timeout_values(sb: Sandbox) -> None:
    for v in ("abc", "-1", "1.5"):
        assert sb.run(timeout_s=v).returncode == 2
    assert sb.run(poll="0").returncode == 2


# ---------------------------------------------------------------- resume
def fresh_then_transcript(sb: Sandbox) -> str:
    sb.marker()
    sb.workdir()
    assert sb.run().returncode == 0
    sid = sb.session()["session"]
    sb.out.unlink()
    sb.transcript(sid)
    return sid


@pytest.mark.parametrize("shell", SHELLS, ids=lambda s: s[0])
def test_resume_needs_no_marker_and_uses_native_resume(sb: Sandbox, shell: list[str]) -> None:
    sid = fresh_then_transcript(sb)
    (sb.root / ".hn" / "ready").unlink()
    r = sb.run(shell=shell)
    assert r.returncode == 0, r.stderr
    o = sb.agent_out()
    assert o["arg"] == ["--resume", sid]
    assert o["pwd"] == [str(sb.root / "work" / "repo-a")]
    assert sb.session()["session"] == sid  # unchanged


def test_resume_explicit_mode_and_matching_alias(sb: Sandbox) -> None:
    sid = fresh_then_transcript(sb)
    assert sb.run("resume", "repo-a").returncode == 0
    assert sb.agent_out()["arg"] == ["--resume", sid]


def test_resume_refuses_missing_transcript(sb: Sandbox) -> None:
    sid = fresh_then_transcript(sb)
    next(sb.root.glob(f".claude/projects/*/{sid}.jsonl")).unlink()
    r = sb.run()
    assert r.returncode == 1 and "transcript" in r.stderr and not started(sb)
    assert (sb.root / ".hn" / "agent-session").exists()  # state untouched: no fallback to fresh


def test_resume_refuses_non_unique_transcript(sb: Sandbox) -> None:
    sid = fresh_then_transcript(sb)
    sb.transcript(sid, slug="other")
    assert sb.run().returncode == 1 and not started(sb)


def test_resume_refuses_work_dir_gone(sb: Sandbox) -> None:
    fresh_then_transcript(sb)
    shutil.rmtree(sb.root / "work" / "repo-a")
    assert sb.run().returncode == 1 and not started(sb)


@pytest.mark.parametrize("body", [
    "session=not-a-uuid\nalias=repo-a\nagent=claude\n",
    "alias=repo-a\nagent=claude\n",
    "session=%(sid)s\nalias=../x\nagent=claude\n",
    "session=%(sid)s\nalias=repo-a\nextra=1\n",
    "session=%(sid)s\n",
    "",
])
def test_resume_refuses_corrupt_session_file(sb: Sandbox, body: str) -> None:
    sid = str(uuid.uuid4())
    sb.workdir()
    sb.transcript(sid)
    (sb.root / ".hn" / "agent-session").write_text(body % {"sid": sid} if "%(sid)s" in body else body)
    r = sb.run()
    assert r.returncode == 1 and not started(sb)


def test_resume_refuses_alias_argument_mismatch(sb: Sandbox) -> None:
    fresh_then_transcript(sb)
    sb.workdir("repo-b")
    r = sb.run("repo-b")
    assert r.returncode == 1 and "recorded alias" in r.stderr and not started(sb)


def test_session_file_symlink_refused(sb: Sandbox, tmp_path: Path) -> None:
    sid = str(uuid.uuid4())
    sb.workdir()
    sb.transcript(sid)
    real = tmp_path / "s"
    real.write_text(f"session={sid}\nalias=repo-a\nagent=claude\n")
    (sb.root / ".hn" / "agent-session").symlink_to(real)
    assert sb.run().returncode == 1 and not started(sb)


# ---------------------------------------------------------------- refuse and explicit modes
def test_explicit_refuse_exits_nonzero(sb: Sandbox) -> None:
    sb.marker()
    sb.workdir()
    r = sb.run("refuse")
    assert r.returncode == 1 and "refused" in r.stderr and not started(sb)


def test_explicit_fresh_with_existing_state_refused(sb: Sandbox) -> None:
    fresh_then_transcript(sb)
    r = sb.run("fresh")
    assert r.returncode == 1 and "state says resume" in r.stderr and not started(sb)


def test_explicit_resume_without_state_refused(sb: Sandbox) -> None:
    sb.marker()
    sb.workdir()
    r = sb.run("resume")
    assert r.returncode == 1 and "state says fresh" in r.stderr and not started(sb)


def test_too_many_arguments(sb: Sandbox) -> None:
    assert sb.run("fresh", "a", "b").returncode == 2


# ---------------------------------------------------------------- credentials and environment
def test_environment_is_scrubbed_for_the_agent(sb: Sandbox) -> None:
    sb.marker()
    sb.workdir()
    r = sb.run(env={"ANTHROPIC_AUTH_TOKEN": "synthetic-bearer", "CLAUDE_CODE_OAUTH_TOKEN": "synthetic-oauth",
                    "CLAUDE_API_KEY": "synthetic-key", "CLAUDE_CODE_RESUME_INTERRUPTED_TURN": "1",
                    "CLAUDE_CODE_RESUME_FOO": "1", "GIT_TRACE": "1", "GIT_TRACE_CURL": "1"})
    assert r.returncode == 0
    o = sb.agent_out()
    for k in ("auth_token", "oauth", "capikey", "rit", "rx", "gt", "gtc"):
        assert o[k] == ["unset"], k
    assert o["key"] == ["placeholder"]


def test_claude_json_has_only_the_placeholder_tail(sb: Sandbox) -> None:
    sb.marker()
    sb.workdir()
    assert sb.run().returncode == 0
    text = (sb.root / ".claude" / ".claude.json").read_text()
    assert PLACEHOLDER[-20:] in text and PLACEHOLDER not in text
    assert text == (sb.root / ".claude.json").read_text()


@pytest.mark.parametrize("value", ["", REAL_SHAPE, "something-else", PH_PREFIX + "x y", PH_PREFIX + "a", PH_PREFIX + 'a"b' * 8])
def test_non_placeholder_credential_refused_and_never_echoed(sb: Sandbox, value: str) -> None:
    sb.marker()
    sb.workdir()
    r = sb.run(env={"ANTHROPIC_API_KEY": value})
    assert r.returncode == 5 and not started(sb)
    if value:
        assert value not in r.stderr and value not in r.stdout
    assert not (sb.root / ".hn" / "agent-session").exists()


def test_placeholder_never_echoed_on_success(sb: Sandbox) -> None:
    sb.marker()
    sb.workdir()
    r = sb.run()
    assert PLACEHOLDER not in r.stderr and PLACEHOLDER not in r.stdout


def test_missing_agent_binary(sb: Sandbox) -> None:
    sb.marker()
    sb.workdir()
    sb.agent.unlink()
    r = sb.run()
    assert r.returncode == 4 and not (sb.root / ".hn" / "agent-session").exists()


def test_test_overrides_ignored_without_flag(sb: Sandbox) -> None:
    """Negative control: HN_SANDBOX_ROOT and HN_AGENT_BIN must not redirect production paths."""
    sb.marker()
    sb.workdir()
    r = sb.run(test_mode=False, env={"HN_SANDBOX_ROOT": str(sb.root), "HN_AGENT_BIN": str(sb.agent)})
    assert r.returncode in (1, 3, 4) and not started(sb)
    assert not (sb.root / ".hn" / "agent-session").exists()


# ---------------------------------------------------------------- review follow-ups
@pytest.mark.parametrize("sid", [
    "0123456789abcdef0123456789abcdef0123",          # 36 hex, no hyphens
    "01234567-89ab-cdef-0123-456789abcde",           # 35 chars
    "01234567-89ab-cdef-0123-456789abcdef0",         # 37 chars
    "0123456-789ab-cdef-0123-456789abcdef0",         # hyphens misplaced
    "01234567-89AB-CDEF-0123-456789ABCDEF",          # uppercase
    "01234567-89ab-cdef-0123-456789abcdeg",          # non-hex
    "../../etc/passwd-0123-4567-89ab-cdef0123456",   # path characters
])
def test_malformed_recorded_session_id_refused(sb: Sandbox, sid: str) -> None:
    sb.workdir()
    (sb.root / ".hn" / "agent-session").write_text(f"session={sid}\nalias=repo-a\nagent=claude\n")
    r = sb.run()
    assert r.returncode == 1 and "session id" in r.stderr and not started(sb)


@pytest.mark.parametrize("value", [
    PH_PREFIX + "env:v1_OTHER_VAR",
    PH_PREFIX + "env:vX_ANTHROPIC_API_KEY",
    PH_PREFIX + "env:v_ANTHROPIC_API_KEY",
    PH_PREFIX + "env:1_ANTHROPIC_API_KEY",
    PH_PREFIX + "env:v1_ANTHROPIC_API_KEY_extra",
    PH_PREFIX + "v1_ANTHROPIC_API_KEY",
    PH_PREFIX + "env:v1_ANTHROPIC_API_KEY" + "sk-ant-" + "x",
])
def test_placeholder_shape_enforced(sb: Sandbox, value: str) -> None:
    sb.marker()
    sb.workdir()
    r = sb.run(env={"ANTHROPIC_API_KEY": value})
    assert r.returncode == 5 and not started(sb) and value not in r.stderr


def test_placeholder_versions_accepted(sb: Sandbox) -> None:
    sb.marker()
    sb.workdir()
    assert sb.run(env={"ANTHROPIC_API_KEY": PH_PREFIX + "env:v12_ANTHROPIC_API_KEY"}).returncode == 0


def test_claude_json_preserved_when_current_and_rewritten_when_tail_changes(sb: Sandbox) -> None:
    sid = fresh_then_transcript_marker(sb)
    cj = sb.root / ".claude" / ".claude.json"
    cj.write_text(cj.read_text().rstrip()[:-1] + ', "extraKey": 42}\n')
    assert sb.run().returncode == 0 and "extraKey" in cj.read_text()  # same placeholder: untouched
    assert sid
    r = sb.run(env={"ANTHROPIC_API_KEY": PH_PREFIX + "env:v2_ANTHROPIC_API_KEY"})
    assert r.returncode == 0
    text = cj.read_text()
    assert "extraKey" not in text and (PH_PREFIX + "env:v2_ANTHROPIC_API_KEY")[-20:] in text  # HYP: overwritten


def fresh_then_transcript_marker(sb: Sandbox) -> str:
    sid = fresh_then_transcript(sb)
    return sid
