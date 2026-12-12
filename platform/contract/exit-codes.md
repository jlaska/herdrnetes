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
| 13 | auth-failed | Passed through only from `hn-attach`; `hn` never generates 13 itself |

`hn status` returns non-zero (named row on stdout) for a missing registration, a cross-wired pane or `hn-attach` rc 13.

## `hn-attach`

| Code | Meaning |
| --- | --- |
| 10 | Sandbox did not become attachable within the retry window |
| 11 | Sandbox identity differs from the registration (restarted or replaced): refuse, do not attach |
| 12 | Invalid argument or sandbox name (fails `names.tsv`) |
| 13 | `auth_failed`: gateway login failed; no silent retry |

Provenance: copy-then-rework of the stage-d hn-attach contract (exit codes 10/11/12/13) recorded in the design document.
