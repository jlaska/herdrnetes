# Runbook: repository hydration, push-before-delete and Git credentials

Operator procedures for workstream G (REQ-016, REQ-015 deletion protection, REQ-008). Offline facts are tested in `tests/repo/`; steps marked **(live; needs owner authorization)** have never been run.

## Concepts

- `hn-hydrate` (in the agent image, run via `openshell sandbox exec`) clones the configured repository into `/sandbox/work/<alias>`, checks out the branch, sets a repository-local noreply identity and unsigned commits, records the path in `/sandbox/.hn/repos` and writes `/sandbox/.hn/ready` last, atomically. Re-running with the same remote only fetches; a different remote for the same alias is refused (rc 3).
- `hn-probe` is read-only (no fetch, no index refresh, hooks and fsmonitor disabled) and prints one JSON document. `hn delete` refuses (rc 4 at risk, rc 5 unknown) unless every repo is clean and pushed.

## Commands

| Task | Command | Notes |
|---|---|---|
| Hydrate / re-hydrate | `hn repo hydrate <sandbox> <alias> [--branch B]` | Identity from `HN_GIT_USER_NAME` / `HN_GIT_USER_EMAIL` (noreply only) or the config `[git]` table (`user_name`, `user_email`, set together; the email must be a GitHub noreply address). Precedence: explicit option, then `[git]`, then the environment variables. Repository aliases (`[repos.<alias>]`) must match `[a-z0-9][a-z0-9-]{0,31}` |
| See what blocks deletion | `hn repo status <sandbox> [--json]` | exit 0 clean, 4 at risk, 5 unknown |
| Delete | `hn delete <sandbox>` | Probe first; override only with `--discard-unpushed-work --confirm <exact name>` |

(The `hn repo` argparse wiring is owned by workstream E; the handlers are `hn.repo.repo_hydrate_cmd` and `hn.repo.repo_status_cmd`.)

## Reading a refusal

| Probe says | Meaning | Fix |
|---|---|---|
| `dirty` | Uncommitted tracked change, staged change or any untracked file (ignored files do not count) | Commit or remove |
| `unpushed` | Commits on any branch (or detached HEAD) not reachable from a remote-tracking ref; never-pushed and no-remote repos count | `git push` (set an upstream for new branches) |
| `stash` | Stash entries | Apply/commit, or drop deliberately |
| `in-progress` | Merge, rebase, cherry-pick, revert or bisect state | Finish or abort |
| `no-remote` | No remote configured: work cannot be pushed | Add a remote, push |
| `error`, `complete=false`, git missing, rc 5 | State unknown | Investigate; the same refusal as at risk |

A probe without `--verify-remote` trusts local remote-tracking refs (`remote_verified=false`): a stale ref can understate unpushed work. Run `git fetch` in the sandbox if in doubt; the optional verify mode (live remote access) cross-checks branch tips against `git ls-remote`.

## Probe coverage and limits (REQ-015 notes)

- **Counted as unpushed:** every commit reachable from any ref (branches, tags, notes, other refs, a detached HEAD) and from no remote-tracking ref. Stash entries are counted separately. Untracked files are at risk; ignored files are reported by count only and are **destroyed on delete** (owner to confirm this policy).
- **Discovery:** repositories (including bare ones) up to `--max-depth` (default 4) under the scan roots, symlinked roots followed, plus recorded repositories and every linked worktree a found repository lists, even outside the scan roots. A directory still open at the maximum depth outside any found repository makes the probe `complete=false` (unknown, refused) instead of silently clean. Only `node_modules`, `.cache` and `.npm` are exempt from that check; `.local`, `.config`, `.claude` and `.hn` are scanned like any other directory. **Residual:** a repository deeper than max-depth under one of the three exempt directories is not detected.
- **Stale tracking refs:** without `--verify-remote` the probe trusts remote-tracking refs, so a remote that lost commits after the last fetch can hide unpushed work (`remote_verified=false`). `hn.repo.probe(..., verify_remote=True)` contacts the remote with a bounded timeout when a git credential is available; the delete path should use it then. Residual risk when it cannot be used: accepted and recorded here.
- **Ready marker:** `/sandbox/.hn/ready` line 1 is `alias=<first hydrated alias>` (read by hn-launch), line 2 `path=...`, further aliases as `also=<alias>` lines.
- **Hydrate:** a requested branch must exist on the remote (rc 4 otherwise); no credential helper runs and only https (plus local transports in tests) is allowed.

## Git credentials (decision: docs/design/git-credential-delivery.md)

1. Create one fine-grained PAT for exactly one repository (Contents read/write), with an expiry. Record the expiry date. Never use a classic token or the owner's SSH/GPG/YubiKey identities.
2. Give it to `hn` on stdin or the no-echo prompt only. Never as an argument, never in config, never in a ticket or log.
3. **Current state (offline-verified only).** `hn delete` removes a per-sandbox provider named `<sandbox>-g` if one exists (cleanup only). `hn create` does **not** yet create it: creating the per-sandbox git provider from a token on stdin, with the expiry recorded and creation refused when no expiry is given, is planned under #26 / #143 after the live spike and is **not implemented**. Until then REQ-008 / REQ-018 credential delivery is not met and no credential reaches the sandbox from `hn`. Revoke the PAT on GitHub when the sandbox is deleted or the expiry passes; the provider deletion does not revoke it.
4. If the git-host provider cannot substitute the credential (spike outcome), the owner decides on the documented fallback; do not improvise a token in the environment. There is no automatic fallback to an agent-readable raw credential: any such mode is an explicit operator opt-in (MVP-D3, owner 2026-12-12), and `hn-git-credential` refuses any value that is not an OpenShell placeholder unless `HN_GIT_ALLOW_RAW_TOKEN=1`.

## Recovery after delete

Committed and pushed work: create a new sandbox and run `hn repo hydrate`. Unpushed work in a deleted sandbox is lost with its PVC. A sandbox in `Error` cannot be probed (workload lost); the work may remain on the PVC and is recoverable only by the operator before the PVC is deleted.

## Live acceptance (all live; needs owner authorization)

See section 5 of the decision record: credential spike, then end-to-end hydrate, commit, push, delete, fresh sandbox, recovery.
