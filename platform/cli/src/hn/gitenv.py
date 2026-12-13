"""Git/GPG/SSH isolation for tests and fixture runners (shared; mirrors tests/git-isolation.sh).

`git_env()` builds a scrubbed environment: every GIT_* variable, GPG_TTY, GPG_AGENT_INFO, SSH_AUTH_SOCK and
askpass variable of the caller is dropped, then the isolation variables are set. A test that builds its own
env for a subprocess must use it.
"""

from __future__ import annotations

import atexit
import os
import shutil
import tempfile
from collections.abc import Mapping

GIT_CONFIG_ENTRIES = (
    ("commit.gpgsign", "false"),
    ("tag.gpgSign", "false"),
    ("gpg.program", "/bin/false"),
    ("user.name", "hn test"),
    ("user.email", "noreply@example.invalid"),
    ("core.hooksPath", "/dev/null"),
)
SCRUB_EXACT = frozenset({"GPG_TTY", "GPG_AGENT_INFO", "SSH_AUTH_SOCK", "SSH_ASKPASS", "SSH_AGENT_PID", "GNUPGHOME"})


_TEMPDIRS: list[str] = []


def _mkdtemp(prefix: str) -> str:
    if not _TEMPDIRS:
        atexit.register(cleanup_tempdirs)
    d = tempfile.mkdtemp(prefix=prefix)
    os.chmod(d, 0o700)
    _TEMPDIRS.append(d)
    return d


def cleanup_tempdirs() -> None:
    """Remove every temp dir created by this module (also registered with atexit)."""
    while _TEMPDIRS:
        shutil.rmtree(_TEMPDIRS.pop(), ignore_errors=True)


def isolation_vars(gnupghome: str) -> dict[str, str]:
    env = {
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_SYSTEM": "/dev/null",
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_COUNT": str(len(GIT_CONFIG_ENTRIES)),
        "GIT_TERMINAL_PROMPT": "0",
        "GNUPGHOME": gnupghome,
    }
    for i, (k, v) in enumerate(GIT_CONFIG_ENTRIES):
        env[f"GIT_CONFIG_KEY_{i}"] = k
        env[f"GIT_CONFIG_VALUE_{i}"] = v
    return env


def scrubbed(base: Mapping[str, str]) -> dict[str, str]:
    return {k: v for k, v in base.items() if not k.startswith("GIT_") and k not in SCRUB_EXACT}


def git_env(base: Mapping[str, str] | None = None, gnupghome: str | None = None, home: str | None = None) -> dict[str, str]:
    """Scrubbed copy of `base` (default os.environ) plus the isolation variables.

    A fresh empty GNUPGHOME (and HOME, when `home` is "") is created when not given; the caller owns cleanup of
    directories it passes in; directories created here are removed by cleanup_tempdirs() (atexit).
    """
    env = scrubbed(os.environ if base is None else base)
    env.update(isolation_vars(gnupghome or _mkdtemp("hn-gnupg-")))
    if home is not None:
        env["HOME"] = home or _mkdtemp("hn-home-")
    return env
