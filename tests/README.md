# Tests

- `uv run pytest -q` (or `tools/check.sh`) runs every testpath. The root `conftest.py` isolates the whole session from the owner's git config, GPG agent, SSH agent and hooks (session-scoped autouse fixture; environment restored afterwards). Never create a git commit in a test outside this isolation: a global `commit.gpgsign=true` would trigger a pinentry on the owner's hardware key (incident recorded on #29).
- Shell harnesses run outside pytest (for example `platform/attach/tests/run.sh`) must `. tests/git-isolation.sh` (path relative to the repository root) before any `git` call. It exports the same variables as `conftest.py`; keep the two in step. `tests/test_git_isolation.py` checks both.
- `tests/stubs` and `tests/fixtures`: see `tests/fixtures/PROVENANCE.md` and `tests/stubs/_stub.py`.
