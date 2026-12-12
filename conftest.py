"""Root conftest: git/GPG/SSH isolation for the whole test session (applies to every testpath).

Incident (recorded on #29): a test ran `git commit` under the owner's global config
(commit.gpgsign=true) and triggered a GPG pinentry on a hardware key. No test may reach the owner's
git config, GPG agent, SSH agent or hooks. os.environ is edited directly (MonkeyPatch is
function-scoped) and restored at session end. Shell harnesses outside pytest: source
tests/git-isolation.sh (see tests/README.md); keep the two in step.
"""
from __future__ import annotations

import os
import tempfile
from collections.abc import Iterator

import pytest

GIT_CONFIG_ENTRIES = (
    ("commit.gpgsign", "false"),
    ("tag.gpgSign", "false"),
    ("gpg.program", "/bin/false"),
    ("user.name", "hn test"),
    ("user.email", "noreply@example.invalid"),
    ("core.hooksPath", "/dev/null"),
)
UNSET = ("SSH_AUTH_SOCK", "GPG_AGENT_INFO", "SSH_ASKPASS", "GIT_ASKPASS")


def isolated_git_env(gnupghome: str) -> dict[str, str]:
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


@pytest.fixture(scope="session", autouse=True)
def _git_gpg_ssh_isolation() -> Iterator[None]:
    saved = {k: os.environ.get(k) for k in [*UNSET, *isolated_git_env("")]}
    with tempfile.TemporaryDirectory(prefix="hn-gnupg-") as gh:
        os.chmod(gh, 0o700)
        for k in UNSET:
            os.environ.pop(k, None)
        os.environ.update(isolated_git_env(gh))
        try:
            yield
        finally:
            for k, v in saved.items():
                if v is None:
                    os.environ.pop(k, None)
                else:
                    os.environ[k] = v
