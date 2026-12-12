# Runbook: `hn status`

Agent-generated; offline. Implements #114 and #16 (restore state outside the readiness probe). Code: `platform/cli/src/hn/status.py`. Schema: `platform/contract/status-schema.json`. Live criteria are marked and need explicit owner authorization.

## Run

```text
hn status            # table
hn status --json     # schema_version 1 document
```

Read-only: it issues no mutating call (tests assert zero). It runs on the operator workstation.

## Reading the output

One row per platform sandbox in the configured gateway workspace (names matching the attach rule). Columns: phase, Herdr registration (searched across all workspaces, FIND-111), `reattach` (`auto` when a registration exists), `input_ready`, `cross_wired`, last hn-attach rc, dirty, unpushed, health. Problems are printed under the row. A registration with no sandbox gets its own row (`phase: missing`).

The `herdr:` lines report Herdr pod and StatefulSet readiness, restart count, and the last `persist.restore` outcome from the server log. These come from outside Herdr's readiness probe (`herdr status server`), so a Ready pod can still show a restore problem (FIND-021, #16). The `herdr:` problems also mark every row unhealthy.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | every row healthy and Herdr healthy |
| 5 | any problem that means "could not be determined" (Herdr session unreadable, sandbox or work state unknown, malformed attach state); fails closed and wins over 8 |
| 6 | the gateway list or get failed |
| 8 | at least one named row is determined unhealthy: missing registration, cross-wired pane, stale identity, hn-attach rc 10/11/12/13, phase not Ready, unknown work state, input not ready |

Codes 5 and 6 follow `platform/contract/exit-codes.md`; 8 is proposed there for workstream A to record. Code 7 (partial failure) is deliberately not reused.

## Problem meanings and responses

| Problem | Response |
| --- | --- |
| missing registration | `hn attach <name>`; do not create a second pane by hand |
| cross-wired | stop; do not type into either pane; record both rows; owner decides |
| registration identity differs | the sandbox restarted or was replaced; `hn attach <name>` after checking the sandbox |
| last hn-attach rc 13 (`auth_failed`) | gateway login failed; check the credential Secret and rotation runbook (#119); no silent retry |
| work state unknown | the probe could not run (sandbox not Ready or exec unreachable); treat as at risk; do not delete |
| herdr restore outcome unsupported_version / parse_error / read_error | the saved layout was not restored; see `rollback.md` |

## Not determined by `hn status`

`dirty` and `unpushed` come from the deletion-protection probe (workstream G) and are informational: unpushed work does not make a row unhealthy, an unknown work state does. `input_ready` and `last_attach_rc` come from the hn-attach state file (proposed contract, below).

With Herdr-level problems and no sandbox rows, a synthetic row named `herdr` carries them.

## Cross-wire check: limits

It relies on the pane `label` being the sandbox name (workstream E's `hn create` must set it); a renamed or unlabelled pane is not caught by the label rule. The identity rule only fires when two sandboxes' start times differ. No cross-wired flag is not proof of correct wiring; the smoke suite and an operator check remain the evidence.

## Assumptions to confirm (offline implementation)

- The `persist.restore` log layout is NOT source-verified (assumed from the tracing fields in `src/persist/io.rs`). The log is read with `cat` and bounded to the last 2000 lines in the CLI, because the Runner classifies `tail` as mutating.
- Herdr pod paths: `/home/herdr/.config/herdr/session.json`, `herdr-server.log` beside it (overridable via `StatusPaths`).
- hn-attach writes `/run/hn-attach/<sandbox>.json` with `{"last_rc": int|null, "input_ready": bool|null}`; a missing file reads as "not recorded".
- Cross-wire rule: a pane whose `label` names a sandbox other than the one it is registered to, or whose registered start time equals another sandbox's. The label convention must be set by `hn create`.

## Live validation

(live; needs owner authorization) Run `hn status` and `hn status --json` against the disposable namespace after the first deployment and compare with the fixture results in `platform/cli/tests/test_status_collect.py`.
