# What the smoke suite proves, versus the recorded live trial

Agent-generated; offline. Issue #122. Steps: `tests/smoke/smokelib.py`. Operating procedure: `docs/runbooks/smoke.md`.

## What a green smoke run proves

Per sandbox (two independent sandboxes, each with its own pane and registration), after each of: creation, a graceful Herdr restart, and a Herdr image upgrade.

| Check | Evidence source | Meaning |
| --- | --- | --- |
| both sandboxes created | `hn create` rc and `hn list --json` diff | the operator path works for two sandboxes |
| registered, `reattach=auto`, healthy | `hn status --json` row | Herdr holds one registration per sandbox, identity matches the sandbox |
| no cross-wiring | `cross_wired == false` per row | no pane is registered to the other sandbox's identity |
| input usable | `input_ready == true` per row | hn-attach reports the pane accepts input |
| egress denied | in-sandbox probe, `denied` only (`unknown` fails), with a positive control that an allowed URL works | the policy denies a URL it must deny, and the network was otherwise up |
| restart happened | Herdr pod UID changes | the restart under test occurred |
| audit counts by principal | audit command output since the run started, only this run's sandboxes | per sandbox: the operator principal created it once; the Herdr principal never created or deleted |
| image-upgrade reattach | digest changed, then the reattach checks again | an upgrade with sandboxes attached leaves both reattached |
| Git workflow | commit and push in one sandbox; a fresh sandbox has the commit | work survives sandbox replacement through the remote |
| same workspace, distinct panes | agent observations (pane, workspace) | the agents share one Herdr workspace with their own panes |
| PVC and conversation | per-sandbox PVC claim and conversation probe | each sandbox has its own bound PVC and a conversation that resumes (after the upgrade and after a forced pod deletion) |
| D7 third agent | observations before/after starting and deleting a third agent | the two others keep pane and process start time; no cross-wiring |
| client reconnect | observations before/after | panes and process start times unchanged |
| attach-child kill | observations before/after killing one hn-attach child | same pane and process for it; the other unchanged. Does not prove the retry-budget timing (hn-attach's own suite owns that) |
| forced Herdr pod deletion | pod UID, agent start, status row, conversation probe, layout probe, per agent | agents kept running, panes reattached, layout recorded as saved or older; never that the layout is current |
| deletion protection | `hn delete` on a dirty sandbox is refused (4 or 5) and the sandbox remains | work at risk is not deleted |

Results are per sandbox (`Report.per_sandbox()`); a blocked step is never a pass; an empty report is not ok.

## What it does NOT prove (versus the recorded live trial)

- No rates. The recorded live trial measured reliability over repeated attempts; the smoke suite runs each step once. A pass is not a reliability claim (#107 may add that).
- No write-once evidence, approval records, STOP rules or independent scoring. The suite is a repeatable regression check, not a trial verdict, and cannot revise or replace the trial's recorded results.
- The trial measurements M4 (identity unchanged after restart) and M5 (input usable) are approximated by `hn status` rows, not re-derived from raw Herdr state by an independent reader.
- Node loss, rollback and credential expiry are out of scope (forced Herdr pod deletion is now defined: `docs/runbooks/smoke.md`) (rollback: `docs/runbooks/rollback.md`, #110).
- Fixture mode proves the CLI contract and the suite logic offline. It proves nothing about a real gateway, Herdr or cluster. Only live mode (needs an owner authorization record) produces deployment evidence.

## Mode differences

| | Fixture mode | Live mode |
| --- | --- | --- |
| `hn` | real CLI, shared replay stubs on PATH | real CLI, real gateway |
| Env actions | recorded shapes in `fixtures/env.json` | kubectl rollout restart, `openshell sandbox exec`, audit command |
| Runs by default in pytest | yes | never: needs `HN_SMOKE_MODE=live` and `HN_SMOKE_LIVE_AUTHORIZATION` naming the owner record |
| Currently | passes offline (stateful stub world, see below) | not run; nothing authorized |

Suite self-tests (`test_smoke_selftest.py`) run the same steps against an in-process simulation with injected faults, one negative control per check.

## Fixture-mode limits

- The stub world never returns a transient phase (Provisioning, Pending), a failed create or a slow call: no latency, retry or `ready_timeout_s` behaviour is exercised.
- The continuity steps (workspace, PVC, conversation, D7, reconnect, attach kill, forced pod deletion) replay a deterministic model of recorded placeholder shapes in `fixtures/env.json` (`AgentModel`): they pass by replay and prove only the suite logic and that each check can fail (one negative control per fault). Live reconnect is blocked on #25; live probes are operator-supplied commands, unset means blocked.
- Egress, audit counts, the image upgrade, Git commit/push and the marker check replay `fixtures/env.json` (`FixtureEnv`): those steps pass by construction in fixture mode and prove only the suite logic. Only live mode produces evidence for them.

## Known gaps to close at integration

- Fixture mode runs through a stateful stub world (`tests/stubs/_world.py`, `HN_STUB_STATE`; templates in `tests/fixtures/*/*.world*`, rows in `PROVENANCE.md`). Its create, delete, pane and probe output shapes are STUB-DERIVED, not live-captured: a green fixture run proves the CLI and the suite logic against assumed shapes, nothing about the real gateway or Herdr. Negative fixtures (cross-wired pane, missing registration, a probe that hides a dirty tree, wrong principal) prove the matching checks can fail.
- Out-of-contract calls: egress, commit/push and dirtying use `openshell sandbox exec`; audit uses a configured command. If `hn` gains equivalent verbs, switch to them.
- `hn create` prints the new sandbox name on stdout; the suite adopts only names it reports.
- `hn list --json` shape and `hn repo status` exit codes are assumed (see the `smokelib.py` docstring).
