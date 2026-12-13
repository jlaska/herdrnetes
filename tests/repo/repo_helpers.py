"""Shared helpers: REAL git repos in tmp dirs, with the owner's git config fully isolated (never signs)."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from collections.abc import Callable, Sequence
from pathlib import Path
from typing import Any

import pytest
from hn.gitenv import git_env

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / "platform" / "sandbox-scripts"
PROBE = SCRIPTS / "hn-probe"
HYDRATE = SCRIPTS / "hn-hydrate"
SCHEMA = json.loads((ROOT / "platform" / "contract" / "probe-schema.json").read_text())
NOREPLY = "12345+agent@users.noreply.github.com"


def isolated_env(home: Path, path: str | None = None) -> dict[str, str]:
    """Scrubbed git environment (hn.gitenv): no inherited git config, signer or agents; own GNUPGHOME and HOME.

    Commit identity comes from the isolation config entries (GIT_CONFIG_*), so no GIT_AUTHOR_* variables are set.
    """
    home.mkdir(parents=True, exist_ok=True)
    gnupg = home / "gnupg"
    gnupg.mkdir(mode=0o700, exist_ok=True)
    env = git_env({"PATH": path if path is not None else os.environ["PATH"]}, gnupghome=str(gnupg))
    env.update({"HOME": str(home), "HN_HYDRATE_ALLOW_LOCAL": "1", "LANG": "C.UTF-8"})
    return env


class Env:
    def __init__(self, tmp: Path) -> None:
        self.tmp = tmp
        self.env = isolated_env(tmp / "home")

    def git(self, cwd: Path | str, *args: str, check: bool = True) -> str:
        p = subprocess.run(
            ["git", "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false", "-c", "protocol.file.allow=always",
             "-c", "init.defaultBranch=main", "-C", str(cwd), *args],
            env=self.env, capture_output=True, text=True, check=False,
        )
        if check and p.returncode != 0:
            raise AssertionError(f"git {args}: {p.stderr}")
        return p.stdout

    def bare_remote(self, name: str = "remote.git") -> Path:
        r = self.tmp / name
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(r)], env=self.env, check=True)
        seed = self.tmp / f"seed-{name}"
        self.git(self.tmp, "clone", "-q", str(r), str(seed))
        (seed / "README").write_text("seed\n")
        self.git(seed, "add", "README")
        self.git(seed, "commit", "-q", "-m", "seed")
        self.git(seed, "push", "-q", "origin", "HEAD:main")
        return r

    def clone(self, remote: Path, where: Path) -> Path:
        self.git(self.tmp, "clone", "-q", str(remote), str(where))
        return where

    def commit(self, repo: Path, fname: str = "w.txt", text: str = "x\n") -> None:
        (repo / fname).write_text(text)
        self.git(repo, "add", "--", fname)
        self.git(repo, "commit", "-q", "-m", f"add {fname}")

    def run_script(self, script: Path, args: Sequence[str], *, shell: Sequence[str] = ("sh",),
                   path: str | None = None, extra_env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
        env = dict(self.env)
        if path is not None:
            env["PATH"] = path
        env.update(extra_env or {})
        return subprocess.run([*shell, str(script), *args], env=env, capture_output=True, text=True, check=False)

    def probe_raw(self, roots: Sequence[Path], state: Path | None = None, **kw: Any) -> subprocess.CompletedProcess[str]:
        args: list[str] = []
        for r in roots:
            args += ["--scan-root", str(r)]
        args += ["--state-dir", str(state if state else self.tmp / "no-state")]
        args += kw.pop("extra", [])
        return self.run_script(PROBE, args, **kw)

    def probe(self, roots: Sequence[Path], state: Path | None = None, **kw: Any) -> dict[str, Any]:
        p = self.probe_raw(roots, state, **kw)
        assert p.returncode == 0, p.stderr
        d: dict[str, Any] = json.loads(p.stdout)
        check_schema(d)
        return d


def check_schema(d: dict[str, Any]) -> None:
    """Minimal validator for probe-schema.json (types, required, additionalProperties, minimum, const)."""
    def ok(v: Any, s: dict[str, Any], where: str) -> None:
        types = s.get("type")
        if "const" in s:
            assert v == s["const"], where
        if types:
            names = types if isinstance(types, list) else [types]
            py = {"string": str, "boolean": bool, "integer": int, "array": list, "object": dict, "null": type(None)}
            assert any(isinstance(v, py[t]) and not (t == "integer" and isinstance(v, bool)) for t in names), f"{where}: {v!r}"
        if "minimum" in s and isinstance(v, int):
            assert v >= s["minimum"], where
        if isinstance(v, dict):
            for k in s.get("required", []):
                assert k in v, f"{where}.{k} missing"
            if s.get("additionalProperties") is False:
                assert set(v) <= set(s.get("properties", {})), f"{where}: extra keys {set(v) - set(s['properties'])}"
            for k, sub in s.get("properties", {}).items():
                if k in v:
                    ok(v[k], sub, f"{where}.{k}")
        if isinstance(v, list) and "items" in s:
            for i, it in enumerate(v):
                ok(it, s["items"], f"{where}[{i}]")
    ok(d, SCHEMA, "$")
    assert next(iter(d)) == "schema_version"


def tools_without_git(dest: Path) -> str:
    """A PATH directory holding the probe's non-git tools only (symlinks)."""
    dest.mkdir(parents=True, exist_ok=True)
    for t in ("sh", "find", "od", "awk", "sed", "tr", "sort", "grep", "wc", "cat", "dirname", "env"):
        src = shutil.which(t)
        assert src, t
        (dest / t).symlink_to(src)
    return str(dest)


@pytest.fixture
def env(tmp_path: Path) -> Env:
    return Env(tmp_path)


@pytest.fixture
def one_repo(env: Env) -> Callable[[], tuple[Path, Path]]:
    """Factory: (scan root, clean clone of a fresh bare remote)."""
    def make() -> tuple[Path, Path]:
        remote = env.bare_remote()
        root = env.tmp / "scan"
        root.mkdir()
        return root, env.clone(remote, root / "repo")
    return make
