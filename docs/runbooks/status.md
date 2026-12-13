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

### Restore state (#16)

**Decision (#16): the result goes to `hn status` output** (named problem rows and exit 8/5), not to an alert or the readiness probe. `hn status` runs `herdr pane list` (a read verb in the mutation classifier) and reports:

- a pane carrying `restore_error`: a problem on the sandbox row when the pane `label` is that sandbox's name, otherwise a `herdr:` problem naming the pane (which marks every row);
- a registered pane (from `session.json`) with no live pane labelled with the sandbox name: "registered agent pane missing from the live Herdr (not restored; hn-attach is not running)".

`restore_error` is runtime API state, not `session.json` state. In Herdr v0.9.5 it is a field of the API `PaneInfo` (`src/api/schema/panes.rs:460`), set when a saved directory or shell cannot be restored (`src/persist/restore.rs:443-450`, `src/app/agent_resume.rs:260,291`) and copied at `src/app/creation.rs:352`; the persisted `PaneSnapshot` (`src/persist/snapshot.rs:100-113`) has no such field. The pane list is `PaneList { panes }` (`src/api/schema/response.rs:120`). Pinned source: herdrdev/herdr commit 2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01.

If the pane list cannot be read (a failed or refused call, for example `herdr.access = remote` through an sshd sidecar shim that allows only a restricted command set, or a changed output shape), `hn status` reports `herdr pane list unreadable/unparseable: restore state unknown`, never healthy, and exits 5. **Remote access through the sshd sidecar shim:** the shim is documented to allow only `herdr status client|server --json` and `remote-client-bridge`, and to wrap only `herdr`. Not verified live, but the `cat session.json`, `cat herdr-server.log` and `herdr pane list` reads are then expected to be refused, so with `herdr.access = remote` through the shim `hn status` is unusable: it fails closed with exit 5 on every run until the access path changes. The access path may change with the provisioner design (ADR-0003, proposed, not accepted). Problems that embed Herdr-supplied text (the pane label and the `restore_error` reason) carry an explicit class (`status.Problem`) and are classified from that, not from their words, so neither can change the exit code (tests use the labels `unknown`, `unreadable`, `unparseable`, `malformed`).

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | every row healthy and Herdr healthy |
| 5 | any problem that means "could not be determined" (Herdr session unreadable, sandbox or work state unknown, malformed attach state); fails closed and wins over 8 |
| 6 | the gateway list or get failed |
| 8 | at least one named row is determined unhealthy: missing registration, cross-wired pane, stale identity, hn-attach rc 10/11/12/13, phase not Ready, unknown work state, input not ready |

Codes 5, 6 and 8 are recorded in `platform/contract/exit-codes.md`; per-code cause and next step are in the [troubleshooting runbook](troubleshooting.md). Code 7 (partial failure) is deliberately not reused.

## Problem meanings and responses

| Problem | Response |
| --- | --- |
| missing registration | `hn attach <name>`; do not create a second pane by hand |
| cross-wired | stop; do not type into either pane; record both rows; owner decides |
| registration identity differs | the sandbox restarted or was replaced; `hn attach <name>` after checking the sandbox |
| last hn-attach rc 13 (`auth_failed`) | gateway login failed; check the credential Secret and rotation runbook (#119); no silent retry |
| work state unknown | the probe could not run (sandbox not Ready or exec unreachable); treat as at risk; do not delete |
| pane restore_error | the pane's saved directory or shell was not restored; restore the directory and restart the session; do not recreate the agent by hand |
| registered agent pane missing from the live Herdr | the saved layout did not bring the pane back; check `herdr restore outcome`, then `hn attach <name>` |
| herdr pane list unreadable | restore state unknown; fix Herdr access (see above) and re-run |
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

- HYP: the `herdr pane list` JSON envelope is `{"result": {"panes": [...]}}` and each pane's `label` is the sandbox name set by `hn create` (assumed from the `result.pane` shape `Herdr.open_pane` already reads); not live-verified. `restore_error` as a `PaneInfo` field is source-verified (above).
- HYP: an agent pane whose process is not running is derived only from absence of the labelled pane; `agent` / `agent_status` of a present pane are not used (hn-attach reports `--state idle`).

## Live validation

(live; needs owner authorization) Run `hn status` and `hn status --json` against the disposable namespace after the first deployment and compare with the fixture results in `platform/cli/tests/test_status_collect.py`.
