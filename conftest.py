"""Root conftest: git/GPG/SSH isolation for the whole test session, installed in `pytest_configure`
so it also covers git calls made at collection time (applies to every testpath).

Incident (recorded on #29): a test ran `git commit` under the owner's global config (commit.gpgsign=true) and
triggered a GPG pinentry on a hardware key. No test may reach the owner's git config, GPG agent, SSH agent or
hooks. All GIT_* variables (GIT_DIR, GIT_WORK_TREE, GIT_INDEX_FILE, GIT_CONFIG_PARAMETERS, GIT_SSH_COMMAND,
GIT_EXEC_PATH ...) and GPG_TTY/SSH_AUTH_SOCK are removed first, then the isolation variables are set. A guard
wraps subprocess.Popen: launching git/gpg with an env that lacks GIT_CONFIG_GLOBAL=/dev/null (or that still
carries GIT_DIR and friends) raises. Tests that build their own env use `hn.gitenv.git_env()`. Shell harnesses:
source tests/git-isolation.sh (see tests/README.md); keep them in step. The guard does not see git launched
indirectly through `sh -c`; do not do that.
"""
from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
from typing import Any

import pytest
from hn.gitenv import git_env, scrubbed

_STATE: dict[str, Any] = {}
_GUARDED = {"git", "gpg", "gpg2", "gpgsm", "gpg-agent"}


def _guarded_init(orig: Any) -> Any:
    def init(self: Any, args: Any, *a: Any, **kw: Any) -> None:
        argv = [args] if isinstance(args, (str, bytes, os.PathLike)) else list(args)
        first = os.path.basename(os.fsdecode(argv[0])) if argv else ""
        if first in _GUARDED:
            env = kw.get("env")
            env = os.environ if env is None else env
            gh = env.get("GNUPGHOME", "")
            real_home = os.path.realpath(os.path.expanduser("~"))
            bad_gpg = first.startswith("gpg") and (
                not gh or os.path.realpath(gh) == real_home or os.path.realpath(gh).startswith(real_home + os.sep)
                or os.path.realpath(gh).startswith(os.path.join(real_home, ".gnupg")))
            if bad_gpg or "SSH_AUTH_SOCK" in env or env.get("GIT_CONFIG_GLOBAL") != "/dev/null" or env.get("GIT_CONFIG_NOSYSTEM") != "1" or any(
                    k.startswith("GIT_") and k not in scrubbed(env) and not k.startswith(("GIT_CONFIG", "GIT_TERMINAL"))
                    for k in env):
                raise RuntimeError(f"test isolation guard: refusing to launch {first!r} without the isolated git env "
                                   "(no SSH_AUTH_SOCK; for gpg a GNUPGHOME outside the real home; use hn.gitenv.git_env())")
        orig(self, args, *a, **kw)
    return init


def pytest_configure(config: pytest.Config) -> None:
    gh = tempfile.mkdtemp(prefix="hn-gnupg-")
    os.chmod(gh, 0o700)
    _STATE["saved"] = dict(os.environ)
    _STATE["gnupg"] = gh
    new = git_env(os.environ, gnupghome=gh)
    os.environ.clear()
    os.environ.update(new)
    _STATE["popen"] = subprocess.Popen.__init__
    subprocess.Popen.__init__ = _guarded_init(_STATE["popen"])  # type: ignore[method-assign]


def pytest_unconfigure(config: pytest.Config) -> None:
    if "popen" in _STATE:
        subprocess.Popen.__init__ = _STATE.pop("popen")  # type: ignore[method-assign]
    if "saved" in _STATE:
        os.environ.clear()
        os.environ.update(_STATE.pop("saved"))
    shutil.rmtree(_STATE.pop("gnupg", ""), ignore_errors=True)
