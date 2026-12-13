# Exit codes (contract)

Owned by workstream A; changed only by a PR that names every consumer. Design: [docs/design/mvp-platform.md](../../docs/design/mvp-platform.md) section 3.2.

## `hn`

| Code | Name | Meaning |
| --- | --- | --- |
| 0 | ok | Success; for `hn status`, every sandbox healthy |
| 1 | error | Unexpected internal error (a bug; never used for an expected refusal) |
| 2 | usage | Usage or configuration error, or a command that is not implemented yet |
| 3 | guard | Identity or guard refusal (wrong principal, create-form guard, name rule) |
| 4 | at-risk | Deletion protection refused: work is at risk (dirty, unpushed, stash, in-progress operation) |
| 5 | unknown | State could not be determined (fails closed; refused exactly like 4) |
| 6 | gateway | Gateway or authentication failure |
| 7 | partial | Partial failure; the cleanup list is printed |
| 8 | unhealthy | `hn status` reports one or more unhealthy rows; `hn doctor` reports a warning or problem (7 stays partial failure) |
| 13 | auth-failed | Passed through only from `hn-attach`; `hn` never generates 13 itself |

`hn status` returns 8 (named row on stdout) for a missing registration, a cross-wired pane or `hn-attach` rc 13.

`hn doctor` (read-only; adds no code): 0 every check is ok (a skipped check is shown as `skip`); 8 any check is a warning or a problem (including a configuration that does not load); 5 a check could not determine its answer (unreadable credential file, missing expiry metadata, unparseable Herdr session, unparseable `sandbox list`), which wins over 8 and fails closed. It never returns 13 or 7.

## `hn-attach`

Verified against the proven prototype script (header comment and the `finish`/`exit` call sites) and its tests; the sh implementation here is workstream E (pending).

| Code | Meaning | Herdr resume released |
| --- | --- | --- |
| 0 | Detach (normal end of the attach session) | yes |
| 2 | Usage or validation failure: bad argument count, invalid expected-start value, invalid sandbox name (fails `names.tsv`) or workspace, unusable state directory | no |
| 3 | Baseline identity unavailable (cannot read `main_process_started_at_ms`), including baseline retries exhausted | no |
| 10 | Terminal: the sandbox main process has exited or is in a terminal phase | yes |
| 11 | Identity changed: the main process start time differs from the registered baseline (restarted or replaced); refuse, never attach | yes |
| 12 | Retries exhausted (the retry budget for an interruption ran out) | yes |
| 13 | `auth_failed`: gateway login failed or timed out; no silent retry. Orchestrator decision (FIND-113): `Unauthenticated` at `sandbox get` is also 13 | yes |
| 127 | Internal ssh shim: no `ssh` in PATH | n/a |
| 129 / 143 | SIGHUP / SIGTERM (128+N): NOT released, the saved Herdr resume survives | no |
| 130 | SIGINT (user cancel) | yes |

Provenance: carried over from the earlier attach prototype; see the design document.
