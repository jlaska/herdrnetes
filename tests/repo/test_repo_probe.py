"""hn-probe against REAL git repositories (design 3.3). Positive and negative controls; read-only assertions."""

from __future__ import annotations

import hashlib
import os
import shutil
from collections.abc import Callable
from pathlib import Path

import pytest
from repo_helpers import PROBE, Env, tools_without_git

Factory = Callable[[], tuple[Path, Path]]


def only(d: dict) -> dict:  # type: ignore[type-arg]
    assert len(d["repos"]) == 1, d
    return d["repos"][0]  # type: ignore[no-any-return]


def test_clean_repo_is_clean(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    d = env.probe([root])
    r = only(d)
    assert d["complete"] and d["git_available"] and d["schema_version"] == 1
    assert (r["dirty"], r["unpushed"], r["stash"], r["in_progress"], r["untracked"], r["error"]) == (False, 0, 0, False, 0, None)
    assert r["has_remote"] is True and r["branch"] == "main" and r["path"] == str(repo)
    assert r["remote_verified"] is False


def test_dirty_tracked_change(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    (repo / "README").write_text("changed\n")
    r = only(env.probe([root]))
    assert r["dirty"] is True and r["untracked"] == 0


def test_staged_change(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    (repo / "n.txt").write_text("x")
    env.git(repo, "add", "n.txt")
    assert only(env.probe([root]))["dirty"] is True


def test_untracked_only_is_reported_untracked(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    (repo / "d").mkdir()
    (repo / "d" / "a").write_text("1")
    (repo / "d" / "b").write_text("2")
    r = only(env.probe([root]))
    assert r["dirty"] is False and r["untracked"] == 2  # (dirty = tracked changes; untracked is at risk on its own)
    # --untracked-files=all lists files, not the directory


def test_ignored_only_is_clean(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    (repo / ".gitignore").write_text("*.log\n")
    env.git(repo, "add", ".gitignore")
    env.git(repo, "commit", "-q", "-m", "ignore")
    env.git(repo, "push", "-q", "origin", "HEAD")
    (repo / "a.log").write_text("x")
    r = only(env.probe([root]))
    assert r["dirty"] is False and r["ignored"] == 1 and r["unpushed"] == 0


def test_stash_is_at_risk(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    (repo / "README").write_text("wip\n")
    env.git(repo, "stash")
    r = only(env.probe([root]))
    assert r["stash"] == 1 and r["dirty"] is False


def test_unpushed_commit(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.commit(repo)
    r = only(env.probe([root]))
    assert r["unpushed"] == 1 and r["dirty"] is False
    env.git(repo, "push", "-q", "origin", "HEAD")
    assert only(env.probe([root]))["unpushed"] == 0  # negative control: pushed -> clean


def test_branch_without_upstream_is_unpushed(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.git(repo, "checkout", "-q", "-b", "feature")
    env.commit(repo)
    env.git(repo, "checkout", "-q", "main")  # the work now lives only on a branch with no upstream
    r = only(env.probe([root]))
    assert r["unpushed"] == 1 and r["branch"] == "main"


def test_new_branch_without_commits_is_clean(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.git(repo, "checkout", "-q", "-b", "feature")  # same commit as origin/main: nothing to lose
    assert only(env.probe([root]))["unpushed"] == 0


def test_never_pushed_repo_without_remote(env: Env) -> None:
    root = env.tmp / "scan"
    repo = root / "local"
    repo.mkdir(parents=True)
    env.git(repo, "init", "-q", "-b", "main")
    env.commit(repo)
    r = only(env.probe([root]))
    assert r["has_remote"] is False and r["unpushed"] == 1


def test_remote_configured_but_never_pushed(env: Env) -> None:
    root = env.tmp / "scan"
    repo = root / "local"
    repo.mkdir(parents=True)
    env.git(repo, "init", "-q", "-b", "main")
    env.commit(repo)
    env.git(repo, "remote", "add", "origin", str(env.bare_remote()))  # no remote-tracking refs exist
    r = only(env.probe([root]))
    assert r["has_remote"] is True and r["unpushed"] == 1


def test_detached_head_with_unique_commit(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.git(repo, "checkout", "-q", "--detach")
    env.commit(repo)
    r = only(env.probe([root]))
    assert r["branch"] is None and r["unpushed"] == 1


def test_detached_head_without_unique_commits_is_clean(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.git(repo, "checkout", "-q", "--detach")
    r = only(env.probe([root]))
    assert r["branch"] is None and r["unpushed"] == 0


def _conflict(env: Env, repo: Path) -> None:
    env.git(repo, "checkout", "-q", "-b", "other")
    env.commit(repo, "c.txt", "other\n")
    env.git(repo, "checkout", "-q", "main")
    env.commit(repo, "c.txt", "main\n")


def test_merge_in_progress(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    _conflict(env, repo)
    env.git(repo, "merge", "other", check=False)
    r = only(env.probe([root]))
    assert r["in_progress"] is True and r["dirty"] is True


def test_rebase_in_progress(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    _conflict(env, repo)
    env.git(repo, "checkout", "-q", "other")
    env.git(repo, "rebase", "main", check=False)
    assert only(env.probe([root]))["in_progress"] is True


def test_cherry_pick_in_progress(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    _conflict(env, repo)
    env.git(repo, "cherry-pick", "other", check=False)
    assert only(env.probe([root]))["in_progress"] is True


def test_worktree_is_discovered_and_probed(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    wt = root / "wt"
    env.git(repo, "worktree", "add", "-q", "-b", "wtb", str(wt))
    assert (wt / ".git").is_file()
    env.commit(wt, "in-wt.txt")
    d = env.probe([root])
    by = {r["path"]: r for r in d["repos"]}
    assert set(by) == {str(repo), str(wt)}
    assert by[str(wt)]["unpushed"] == 1 and by[str(wt)]["branch"] == "wtb"


WEIRD = ['sp ace', 'qu"ote', "back\\slash", "new\nline", "unié中\U0001f600", "-dash", "tab\there"]


@pytest.mark.parametrize("name", WEIRD)
def test_weird_path_names_roundtrip(env: Env, name: str) -> None:
    root = env.tmp / "scan"
    repo = root / name
    repo.mkdir(parents=True)
    env.git(repo, "init", "-q", "-b", "main")
    env.commit(repo)
    d = env.probe([root])
    assert [r["path"] for r in d["repos"]] == [str(repo)]  # exact string recovered after JSON decoding
    assert only(d)["unpushed"] == 1


def test_newline_in_parent_does_not_hide_repo(env: Env) -> None:
    """Hostile layout: a path whose lines look like other paths must not hide real work."""
    root = env.tmp / "scan"
    repo = root / "a\nb" / "inner"
    repo.mkdir(parents=True)
    env.git(repo, "init", "-q", "-b", "main")
    env.commit(repo)
    assert [r["path"] for r in env.probe([root])["repos"]] == [str(repo)]


def test_recorded_repo_outside_scan_roots_is_probed(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    state = env.tmp / "state"
    state.mkdir()
    (state / "repos").write_text(f"{repo}\n")
    d = env.probe([env.tmp / "empty-root"], state)  # missing scan root: incomplete, but the recorded repo is found
    assert [r["path"] for r in d["repos"]] == [str(repo)] and d["recorded_repos"] == [str(repo)]
    assert d["complete"] is False


def test_recorded_repo_missing_reports_error(env: Env) -> None:
    root = env.tmp / "scan"
    root.mkdir()
    state = env.tmp / "state"
    state.mkdir()
    (state / "repos").write_text(f"{root}/gone\n")
    r = only(env.probe([root], state))
    assert r["error"] == "path missing"


def test_recorded_dir_that_is_not_a_repo_reports_error(env: Env) -> None:
    root = env.tmp / "scan"
    (root / "plain").mkdir(parents=True)
    state = env.tmp / "state"
    state.mkdir()
    (state / "repos").write_text(f"{root}/plain\n")
    assert "not a usable git repository" in only(env.probe([root], state))["error"]


def test_corrupt_repo_reports_error(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    (repo / ".git" / "HEAD").write_text("garbage\n")
    r = only(env.probe([root]))
    assert r["error"]  # never reported as clean


def test_unmanaged_files_counted_not_blocking(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    (root / "notes.txt").write_text("x")
    (root / ".cache").mkdir()
    (root / ".cache" / "hidden").write_text("x")
    d = env.probe([root])
    assert d["unmanaged_files"] == 1 and only(d)["dirty"] is False


def test_empty_scan_root(env: Env) -> None:
    root = env.tmp / "scan"
    root.mkdir()
    d = env.probe([root])
    assert d["repos"] == [] and d["complete"] is True


def test_git_missing_reports_incomplete(env: Env, one_repo: Factory) -> None:
    root, _ = one_repo()
    p = tools_without_git(env.tmp / "bin")
    d = env.probe([root], path=p)
    assert d["git_available"] is False and d["complete"] is False and d["repos"] == []


def test_usage_errors(env: Env) -> None:
    for bad in (["--bogus"], ["--max-depth", "x"], ["--scan-root"]):
        p = env.run_script(PROBE, bad)
        assert p.returncode == 2 and p.stdout == ""


def _snapshot(repo: Path) -> dict[str, tuple[str, int]]:
    out = {}
    for p in sorted(repo.rglob("*")):
        if p.is_file() and not p.is_symlink():
            out[str(p)] = (hashlib.sha256(p.read_bytes()).hexdigest(), p.stat().st_mtime_ns)
    return out


def test_probe_never_modifies_the_repo(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.commit(repo)
    (repo / "README").write_text("modified\n")
    (repo / "u.txt").write_text("u")
    os.utime(repo / "README", (1, 1))  # make the index stat data stale: a refreshing git would rewrite .git/index
    env.git(repo, "stash", "list")
    before = _snapshot(repo)
    for _ in range(2):
        env.probe([root])
    assert _snapshot(repo) == before


def test_fsmonitor_and_hooks_in_repo_config_are_not_executed(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    marker = env.tmp / "pwned"
    hook = env.tmp / "evil.sh"
    hook.write_text(f"#!/bin/sh\ntouch {marker}\n")
    hook.chmod(0o755)
    env.git(repo, "config", "core.fsmonitor", str(hook))
    env.git(repo, "config", "core.hooksPath", str(env.tmp))
    env.probe([root])
    assert not marker.exists()


def test_bash_posix_matches_sh(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.commit(repo)
    a = env.probe([root])
    b = env.probe([root], shell=("bash", "--posix"))
    assert a == b


def test_verify_remote_catches_stale_tracking_ref(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.commit(repo)
    env.git(repo, "push", "-q", "origin", "HEAD")
    remote = Path(env.git(repo, "config", "remote.origin.url").strip())
    env.git(remote, "update-ref", "refs/heads/main", "HEAD~1")  # remote lost the commit; tracking ref is stale
    assert only(env.probe([root]))["unpushed"] == 0  # offline probe trusts the tracking ref
    r = only(env.probe([root], extra=["--verify-remote"]))
    assert r["remote_verified"] is True and r["unpushed"] >= 1


def test_verify_remote_unreachable_stays_unverified(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.git(repo, "remote", "set-url", "origin", str(env.tmp / "nowhere.git"))
    r = only(env.probe([root], extra=["--verify-remote"]))
    assert r["remote_verified"] is False


# --- review round: depth, refs other than branches, symlinked roots, bare repos, worktrees, markers ------------------


def test_repo_deeper_than_max_depth_makes_probe_incomplete(env: Env) -> None:
    root = env.tmp / "scan"
    deep = root / "a" / "b" / "c" / "ok3"          # .git at depth 5 with the default max depth of 4
    deep.mkdir(parents=True)
    env.git(deep, "init", "-q", "-b", "main")
    env.commit(deep)
    d = env.probe([root])
    assert d["repos"] == [] and d["complete"] is False
    ok = env.probe([root], extra=["--max-depth", "6"])  # negative control: scanning deeper finds it
    assert [r["path"] for r in ok["repos"]] == [str(deep)] and ok["complete"] is True


def test_dirs_inside_a_repo_at_max_depth_do_not_make_it_incomplete(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    (repo / "src" / "pkg").mkdir(parents=True)  # directories at and beyond depth 4 inside a found repo
    (repo / "src" / "pkg" / "m.py").write_text("x")
    assert env.probe([root])["complete"] is True


def test_tag_only_commit_is_unpushed(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.git(repo, "checkout", "-q", "--detach")
    env.commit(repo)
    env.git(repo, "tag", "keep-me")
    env.git(repo, "checkout", "-q", "main")
    r = only(env.probe([root]))
    assert r["unpushed"] == 1  # reachable only from the tag


def test_commit_reachable_only_from_a_tag_after_detached_checkout_back(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.git(repo, "checkout", "-q", "--detach")
    env.commit(repo)
    env.git(repo, "tag", "t1")
    env.git(repo, "checkout", "-q", "--detach", "origin/main")  # detached at a pushed commit
    r = only(env.probe([root]))
    assert r["branch"] is None and r["unpushed"] == 1


def test_notes_only_commit_is_unpushed(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.git(repo, "notes", "add", "-m", "private note", "HEAD")
    assert only(env.probe([root]))["unpushed"] >= 1


def test_stash_commits_are_not_double_counted_as_unpushed(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    (repo / "README").write_text("wip\n")
    env.git(repo, "stash")
    r = only(env.probe([root]))
    assert r["stash"] == 1 and r["unpushed"] == 0


def test_symlinked_scan_root_is_followed(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    link = env.tmp / "link"
    link.symlink_to(root)
    d = env.probe([link])
    assert [r["path"] for r in d["repos"]] == [str(link / "repo")] and d["complete"] is True


def test_scan_root_that_is_not_a_directory_is_incomplete(env: Env) -> None:
    f = env.tmp / "afile"
    f.write_text("x")
    for bad in (f, env.tmp / "missing"):
        d = env.probe([bad])
        assert d["complete"] is False


def test_scan_root_starting_with_dash_is_refused(env: Env) -> None:
    p = env.run_script(PROBE, ["--scan-root", "-delete", "--state-dir", str(env.tmp)])
    assert p.returncode == 2 and p.stdout == ""


def test_bare_repository_with_unpushed_branch_is_found(env: Env) -> None:
    root = env.tmp / "scan"
    root.mkdir()
    bare = root / "mirror.git"
    env.git(env.tmp, "init", "-q", "--bare", "-b", "main", str(bare))
    work = env.clone(bare, env.tmp / "w")
    env.commit(work)
    env.git(work, "push", "-q", "origin", "HEAD:main")
    d = env.probe([root])
    r = only(d)
    assert r["path"] == str(bare) and r["dirty"] is False and r["unpushed"] >= 1 and r["has_remote"] is False
    assert r["error"] is None  # bare repositories skip `git status` (which would fail there)


def test_linked_worktree_outside_scan_roots_is_probed(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    outside = env.tmp / "elsewhere" / "wt"
    env.git(repo, "worktree", "add", "-q", "-b", "far", str(outside))
    (outside / "dirty.txt").write_text("x")
    d = env.probe([root])
    by = {r["path"]: r for r in d["repos"]}
    assert str(outside) in by and by[str(outside)]["untracked"] == 1


@pytest.mark.parametrize("marker,is_dir", [
    ("MERGE_HEAD", False), ("CHERRY_PICK_HEAD", False), ("REVERT_HEAD", False), ("REBASE_HEAD", False),
    ("BISECT_LOG", False), ("rebase-merge", True), ("rebase-apply", True), ("sequencer", True),
])
def test_each_in_progress_marker_counts(env: Env, one_repo: Factory, marker: str, is_dir: bool) -> None:
    root, repo = one_repo()
    p = repo / ".git" / marker
    p.mkdir() if is_dir else p.write_text("x\n")
    assert only(env.probe([root]))["in_progress"] is True


def test_real_bisect_in_progress(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    env.commit(repo)
    env.git(repo, "bisect", "start")
    assert only(env.probe([root]))["in_progress"] is True


def test_status_failure_is_an_error_not_clean(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    (repo / ".git" / "index").write_bytes(b"not an index")
    r = only(env.probe([root]))
    assert r["error"] == "git status failed"


def test_rev_list_failure_reports_null_unpushed(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    ref = repo / ".git" / "refs" / "heads" / "broken"
    ref.write_text("0" * 40 + "\n")  # dangling ref: rev-list --all fails
    r = only(env.probe([root]))
    assert r["unpushed"] is None and r["error"]


def test_output_matches_schema_exactly_for_every_repo_state(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    d = env.probe([root])
    assert set(d) == {"schema_version", "complete", "git_available", "recorded_repos", "unmanaged_files", "repos"}
    assert set(d["repos"][0]) == {"path", "branch", "dirty", "untracked", "ignored", "unpushed", "has_remote",
                                  "remote_verified", "stash", "in_progress", "error"}


def _git_shim(env: Env, log: Path) -> str:
    """PATH dir whose `git` records argv (one line, NUL-free) and then runs the real git."""
    real = shutil.which("git")
    d = env.tmp / "shimbin"
    d.mkdir(exist_ok=True)
    shim = d / "git"
    shim.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> {log}\nexec {real} \"$@\"\n")
    shim.chmod(0o755)
    return f"{d}:{env.env['PATH']}"


def test_bare_repo_never_runs_git_status(env: Env) -> None:
    root = env.tmp / "scan"
    root.mkdir()
    env.git(env.tmp, "init", "-q", "--bare", "-b", "main", str(root / "m.git"))
    log = env.tmp / "git.log"
    only(env.probe([root], path=_git_shim(env, log)))
    calls = log.read_text()
    assert "rev-list" in calls and " status " not in calls


def test_repo_under_a_directory_named_HEAD_is_found(env: Env) -> None:
    root = env.tmp / "scan"
    repo = root / "HEAD" / "hidden"
    repo.mkdir(parents=True)
    env.git(repo, "init", "-q", "-b", "main")
    env.commit(repo)
    d = env.probe([root])
    assert [r["path"] for r in d["repos"]] == [str(repo)] and d["repos"][0]["unpushed"] == 1


def test_head_file_without_objects_is_not_a_repo(env: Env) -> None:
    root = env.tmp / "scan"
    (root / "x").mkdir(parents=True)
    (root / "x" / "HEAD").write_text("ref: refs/heads/main\n")
    assert env.probe([root])["repos"] == []


@pytest.mark.parametrize("hidden,incomplete", [(".local", True), (".config", True), (".claude", True), (".hn", True),
                                               (".cache", False), (".npm", False), ("node_modules", False)])
def test_depth_exemptions(env: Env, hidden: str, incomplete: bool) -> None:
    root = env.tmp / "scan"
    (root / hidden / "a" / "b" / "c").mkdir(parents=True)  # a directory at depth 4
    assert env.probe([root])["complete"] is (not incomplete)


def test_quoted_linked_worktree_path_makes_probe_incomplete(env: Env, one_repo: Factory) -> None:
    root, repo = one_repo()
    wt = env.tmp / "far" / "wt\nnewline"
    env.git(repo, "worktree", "add", "-q", "-b", "nl", str(wt))
    d = env.probe([root])
    assert d["complete"] is False
