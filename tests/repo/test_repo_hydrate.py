"""hn-hydrate and the end-to-end retention workflow, offline against a local bare remote (REQ-016)."""

from __future__ import annotations

import subprocess
from pathlib import Path

import pytest
from repo_helpers import HYDRATE, NOREPLY, Env


class Box:
    """One simulated sandbox filesystem (work root + state dir)."""

    def __init__(self, env: Env, name: str) -> None:
        self.env = env
        self.root = env.tmp / name
        self.work = self.root / "work"
        self.state = self.root / "hn"

    def hydrate(self, url: object, alias: str = "demo", *, email: str = NOREPLY, extra: tuple[str, ...] = (),
                allow_local: bool = True) -> subprocess.CompletedProcess[str]:
        args = ["--url", str(url), "--alias", alias, "--user-name", "Agent", "--user-email", email,
                "--work-root", str(self.work), "--state-dir", str(self.state), *extra]
        return self.env.run_script(HYDRATE, args, extra_env={} if allow_local else {"HN_HYDRATE_ALLOW_LOCAL": "0"})

    @property
    def repo(self) -> Path:
        return self.work / "demo"


@pytest.fixture
def box(env: Env) -> Box:
    return Box(env, "sbx1")


def test_clone_identity_marker_and_record(env: Env, box: Box) -> None:
    remote = env.bare_remote()
    p = box.hydrate(remote)
    assert p.returncode == 0, p.stderr
    assert (box.repo / "README").read_text() == "seed\n"
    assert env.git(box.repo, "config", "--local", "user.email").strip() == NOREPLY
    assert env.git(box.repo, "config", "--local", "commit.gpgsign").strip() == "false"
    assert (box.state / "ready").read_text().startswith("alias=demo")
    assert (box.state / "repos").read_text().splitlines() == [str(box.repo)]
    assert not list(box.state.glob(".ready.*")) and not list(box.work.glob(".*.tmp.*"))


def test_idempotent_rerun_keeps_local_work(env: Env, box: Box) -> None:
    remote = env.bare_remote()
    assert box.hydrate(remote).returncode == 0
    (box.repo / "wip.txt").write_text("keep me")
    env.commit(box.repo)
    p = box.hydrate(remote)
    assert p.returncode == 0 and "refreshed" in p.stdout
    assert (box.repo / "wip.txt").read_text() == "keep me"
    assert (box.state / "repos").read_text().splitlines() == [str(box.repo)]  # not recorded twice


def test_rerun_picks_up_new_remote_commits_without_touching_tree(env: Env, box: Box) -> None:
    remote = env.bare_remote()
    box.hydrate(remote)
    other = env.clone(remote, env.tmp / "other")
    env.commit(other, "new.txt")
    env.git(other, "push", "-q", "origin", "HEAD")
    assert box.hydrate(remote).returncode == 0
    assert not (box.repo / "new.txt").exists()
    assert "new.txt" in env.git(box.repo, "ls-tree", "-r", "--name-only", "origin/main")


def test_different_remote_for_existing_alias_refused(env: Env, box: Box) -> None:
    a, b = env.bare_remote("a.git"), env.bare_remote("b.git")
    assert box.hydrate(a).returncode == 0
    p = box.hydrate(b)
    assert p.returncode == 3 and "different remote" in p.stderr


def test_trailing_dot_git_is_the_same_remote(env: Env, box: Box) -> None:
    remote = env.bare_remote("r.git")
    assert box.hydrate(remote).returncode == 0
    assert box.hydrate(f"{remote}/").returncode == 0  # trailing slash and .git suffix are not a different remote


def test_branch_existing_and_new(env: Env, box: Box) -> None:
    remote = env.bare_remote()
    seed = env.clone(remote, env.tmp / "s2")
    env.git(seed, "checkout", "-q", "-b", "feat")
    env.commit(seed, "f.txt")
    env.git(seed, "push", "-q", "origin", "feat")
    assert box.hydrate(remote, extra=("--branch", "feat")).returncode == 0
    assert env.git(box.repo, "symbolic-ref", "--short", "HEAD").strip() == "feat"


def test_absent_remote_branch_fails_rc4_and_leaves_nothing(env: Env, box: Box) -> None:
    remote = env.bare_remote()
    p = box.hydrate(remote, extra=("--branch", "does-not-exist"))
    assert p.returncode == 4
    assert not box.repo.exists() and not (box.state / "ready").exists() and not list(box.work.glob(".*"))
    assert box.hydrate(remote).returncode == 0
    assert box.hydrate(remote, extra=("--branch", "does-not-exist")).returncode == 4  # re-run: also checked


def test_ready_marker_keeps_first_alias_on_line_one(env: Env, box: Box) -> None:
    a, b = env.bare_remote("a.git"), env.bare_remote("b.git")
    assert box.hydrate(a, alias="first").returncode == 0
    assert box.hydrate(b, alias="second").returncode == 0
    assert box.hydrate(a, alias="first").returncode == 0
    lines = (box.state / "ready").read_text().splitlines()
    assert lines[0] == "alias=first" and lines[1] == f"path={box.work}/first" and lines[2:] == ["also=second"]
    assert (box.state / "repos").read_text().splitlines() == [f"{box.work}/first", f"{box.work}/second"]


def test_credential_helper_and_protocols_are_locked_down(env: Env, box: Box) -> None:
    """A helper in the (hostile) environment config must not run; ssh/ext transports are refused."""
    marker = env.tmp / "helper-ran"
    helper = env.tmp / "helper.sh"
    helper.write_text(f"#!/bin/sh\ntouch {marker}\n")
    helper.chmod(0o755)
    remote = env.bare_remote()
    n = int(env.env["GIT_CONFIG_COUNT"])
    env.env[f"GIT_CONFIG_KEY_{n}"] = "credential.helper"
    env.env[f"GIT_CONFIG_VALUE_{n}"] = str(helper)
    env.env["GIT_CONFIG_COUNT"] = str(n + 1)
    assert box.hydrate(remote).returncode == 0
    assert not marker.exists()
    p = box.hydrate("ext::sh -c touch% " + str(marker), alias="evil")
    assert p.returncode == 3 and not marker.exists()


@pytest.mark.parametrize("email", [
    "owner@example.com", "me@users.noreply.github.com.evil.example", "x@gmail.com", "a b@users.noreply.github.com",
    "u@users.noreply.github.com\nx", "",
])
def test_non_noreply_identity_refused_before_any_change(env: Env, box: Box, email: str) -> None:
    p = box.hydrate(env.bare_remote(), email=email or "x")
    assert p.returncode == 3
    assert not box.work.exists() and not box.state.exists()


@pytest.mark.parametrize("alias", ["../x", "A", "-x", "a/b", "a..b", "", "x" * 41, "x" * 33, "my.repo", "a b", "x.lock"])
def test_bad_alias_refused(env: Env, box: Box, alias: str) -> None:
    p = box.hydrate(env.bare_remote(), alias=alias or "x/")
    assert p.returncode in (2, 3)
    assert not box.state.exists()


@pytest.mark.parametrize("url", [
    "https://user:token@github.example.invalid/o/r.git", "https://tok@github.example.invalid/o/r.git",
    "ssh://git@github.example.invalid/o/r.git", "git@github.example.invalid:o/r.git", "http://x.example.invalid/r",
    "--upload-pack=touch /tmp/x",
])
def test_bad_urls_refused(env: Env, box: Box, url: str) -> None:
    p = box.hydrate(url)
    assert p.returncode in (2, 3) and not box.work.exists()


def test_local_urls_refused_without_test_flag(env: Env, box: Box) -> None:
    p = box.env.run_script(HYDRATE, ["--url", str(env.bare_remote()), "--alias", "demo", "--user-name", "A",
                                     "--user-email", NOREPLY, "--work-root", str(box.work), "--state-dir", str(box.state)],
                           extra_env={"HN_HYDRATE_ALLOW_LOCAL": ""})
    assert p.returncode == 3


def test_failed_clone_leaves_nothing_and_no_ready_marker(env: Env, box: Box) -> None:
    p = box.hydrate(env.tmp / "missing.git")
    assert p.returncode == 4
    assert not (box.state / "ready").exists() and not box.repo.exists() and not list(box.work.glob(".*"))


def test_existing_non_repo_dir_refused(env: Env, box: Box) -> None:
    box.repo.mkdir(parents=True)
    (box.repo / "precious").write_text("x")
    assert box.hydrate(env.bare_remote()).returncode == 3
    assert (box.repo / "precious").exists()


def test_depth_clone_is_probe_safe(env: Env, box: Box) -> None:
    remote = env.bare_remote()
    assert box.hydrate(remote, extra=("--depth", "1")).returncode == 0
    d = env.probe([box.work], box.state)
    assert d["repos"][0]["unpushed"] == 0 and d["complete"]


def test_no_credential_ever_written(env: Env, box: Box) -> None:
    remote = env.bare_remote()
    box.hydrate(remote)
    cfg = (box.repo / ".git" / "config").read_text()
    assert "extraheader" not in cfg and "[credential" not in cfg and "Authorization" not in cfg


# --- end to end: the REQ-016 workflow, offline -----------------------------------------------------------------


def test_end_to_end_push_before_delete_and_recovery(env: Env) -> None:
    remote = env.bare_remote()
    s1 = Box(env, "sandbox-one")
    assert s1.hydrate(remote).returncode == 0
    assert env.probe([s1.work], s1.state)["repos"][0]["unpushed"] == 0

    (s1.repo / "feature.txt").write_text("the work\n")
    env.git(s1.repo, "add", "feature.txt")
    d = env.probe([s1.work], s1.state)  # edited + staged: deletion must be blocked
    assert d["repos"][0]["dirty"] is True

    env.git(s1.repo, "commit", "-q", "-m", "feature")
    d = env.probe([s1.work], s1.state)  # committed, not pushed: still blocked
    assert d["repos"][0]["unpushed"] == 1 and d["repos"][0]["dirty"] is False

    env.git(s1.repo, "push", "-q", "origin", "HEAD")
    r = env.probe([s1.work], s1.state)["repos"][0]  # pushed: deletion allowed
    assert (r["dirty"], r["unpushed"], r["stash"], r["in_progress"], r["error"]) == (False, 0, 0, False, None)

    # "delete" sandbox one; a fresh sandbox hydrates from the same remote and recovers the committed work.
    s2 = Box(env, "sandbox-two")
    assert not s2.root.exists()
    assert s2.hydrate(remote).returncode == 0
    assert (s2.repo / "feature.txt").read_text() == "the work\n"
    assert env.probe([s2.work], s2.state)["repos"][0]["unpushed"] == 0


def test_unpushed_work_is_not_recovered_in_a_fresh_sandbox(env: Env) -> None:
    """Negative control: without the push, a fresh hydrate does not have the commit (why the probe must block)."""
    remote = env.bare_remote()
    s1 = Box(env, "sandbox-one")
    s1.hydrate(remote)
    env.commit(s1.repo, "lost.txt")
    s2 = Box(env, "sandbox-two")
    s2.hydrate(remote)
    assert not (s2.repo / "lost.txt").exists()
    assert env.probe([s1.work], s1.state)["repos"][0]["unpushed"] == 1


def _shim(env: Env, log: Path) -> str:
    import shutil
    real = shutil.which("git")
    d = env.tmp / "shimbin"
    d.mkdir(exist_ok=True)
    shim = d / "git"
    shim.write_text(f"#!/bin/sh\nprintf '%s|%s\\n' \"$GIT_ALLOW_PROTOCOL\" \"$*\" >> {log}\nexec {real} \"$@\"\n")
    shim.chmod(0o755)
    return f"{d}:{env.env['PATH']}"


def test_every_network_git_call_disables_credential_helpers(env: Env, box: Box) -> None:
    """Records the real git argv: a repo-local or global helper cannot be consulted on clone or fetch."""
    log = env.tmp / "git.log"
    env.env["PATH"] = _shim(env, log)
    remote = env.bare_remote()
    assert box.hydrate(remote).returncode == 0
    assert box.hydrate(remote).returncode == 0  # refresh path
    script_calls = [ln for ln in log.read_text().splitlines() if not ln.startswith("|")]  # only hn-hydrate sets the env
    net = [ln for ln in script_calls if " clone " in ln or " fetch " in ln]
    assert len(net) >= 2 and all("-c credential.helper= " in ln for ln in net)


def test_allowed_protocols_are_restricted_by_environment(env: Env, box: Box) -> None:
    log = env.tmp / "git.log"
    env.env["PATH"] = _shim(env, log)
    remote = env.bare_remote()
    box.hydrate(remote)
    first = [ln for ln in log.read_text().splitlines() if not ln.startswith("|")]
    assert first and all(ln.startswith("https:file|") for ln in first)  # test flag set by the fixture
    log.unlink()
    env.env["HN_HYDRATE_ALLOW_LOCAL"] = ""
    b2 = Box(env, "sbx-b")
    b2.hydrate("https://github.example.invalid/o/r.git")  # refused later by the network; only the env matters
    assert {ln.split("|")[0] for ln in log.read_text().splitlines() if not ln.startswith("|")} == {"https"}


def test_ext_transport_is_blocked_by_git_itself(env: Env, box: Box) -> None:
    """Defence in depth: even without the URL check, GIT_ALLOW_PROTOCOL=https makes git refuse ext::."""
    marker = env.tmp / "ext-ran"
    p = subprocess.run(["sh", "-c", 'GIT_ALLOW_PROTOCOL=https git clone "$1" "$2"', "sh", f"ext::sh -c touch% {marker}",
                        str(env.tmp / "x")], env=env.env, capture_output=True, text=True, check=False)
    assert p.returncode != 0 and not marker.exists()


def test_refresh_with_other_branch_on_shallow_single_branch_clone(env: Env, box: Box) -> None:
    remote = env.bare_remote()
    seed = env.clone(remote, env.tmp / "s3")
    env.git(seed, "checkout", "-q", "-b", "feat")
    env.commit(seed, "f.txt")
    env.git(seed, "push", "-q", "origin", "feat")
    assert box.hydrate(remote, extra=("--depth", "1")).returncode == 0
    assert box.hydrate(remote, extra=("--depth", "1", "--branch", "feat")).returncode == 0
    assert box.hydrate(remote, extra=("--branch", "nope")).returncode == 4
