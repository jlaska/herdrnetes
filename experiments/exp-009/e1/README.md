# EXP-009 Stage E1: offline two-sandbox harness (agent-generated; offline only; not approved for live use)

> **Status: offline implementation of [#79](https://github.com/jlaska/herdrnetes/issues/79). Nothing was run against a cluster.**
> - Design: [09-multi-sandbox.md](../../../docs/experiments/09-multi-sandbox.md) sections 2.1, 3, 4 and 6, with the owner decisions of
>   2026-12-05 ([#74](https://github.com/jlaska/herdrnetes/issues/74#issuecomment-7437920016)) and the review refinements of the EXP-009 design.
> - OD-9c (second create and delete, per-role binding), C-04b and C-06a are approved **for offline implementation only**. Live E2 needs the
>   owner's review of this code, live approval of the implemented allowlist (listed below) and fresh live authorization.
> - No credential, provider, profile, model call, cluster, gateway or image build was used. ADR-0002 stays Proposed; REQ-004 is unchanged.

## How it fits

E1 is a **separate driver**, `e1/stagee1.sh`, with its library `e1/lib-e1.sh`. It reuses the accepted D1 harness and the hardened D2
overlay (#68 at `c45def3`) **without changing any file under `experiments/exp-008`**:

1. it sources `d1/lib.sh` and `d2/lib-d2.sh` (and `d2/late-d2.sh`) exactly as D2 does, keeping the D1 and D2 versions of the role-specific
   functions as `d1x_*` and `d2x_*`;
2. it loads the helper and step definitions of `d1/staged1.sh` (the region from `nap() {` to `run_step() {`, and the parameter region) by
   asserted marker lines; staged1.sh is never executed and any other top-level statement in that region fails the load;
3. it applies three asserted text deltas (each must match exactly once, otherwise the load fails): `d1_init` accepts the `run-e1` evidence
   tree; `render_all` and `step_pre` start Herdr on H_A;
4. it rebinds the per-sandbox state files of every loaded D1/D2 function from `$E/<f>` to `$ES/<f>` (`ES` = `$E/sbx/<role>`) by one
   mechanical substitution and lints that none is left. The unchanged D1 and D2 code therefore runs once per sandbox.

Why a separate driver and not `--stage e1` hooks in staged1.sh: zero edits under exp-008 (so the D1 and D2 behaviour and goldens are
untouched by construction, and #68 could change underneath without merge conflicts), the dependency points from EXP-009 to EXP-008 only,
and every reused piece is either sourced unchanged or changed by an asserted, counted delta that fails loudly on drift.

## Change map

| Id | Where (`lib-e1.sh` unless named) | What | Design |
|---|---|---|---|
| E1-01 | `stagee1.sh`, sections 1-4 | Driver; D1/D2 reuse; staged1.sh regions by asserted markers; `--stage` and `--net-only` refused | 2.1 |
| E1-02 | `_e1_sub_fn d1_init` | Evidence under `$HX/run-e1/<RUN>` (asserted delta); never mixed with D1 or D2 runs | 2.1 item 1 |
| E1-03 | `_e1_sub_fn render_all`, `step_pre` | Baseline Herdr image **H_A** (VERSIONS.md 2b: 0.9.4) so that D-T5b is H_A to H_B with no rollback event | 3.2 |
| E1-04 | `_e1_rebind_all`, `e1_use`, `e1_as`, dispatchers | Two-sandbox RUN state: per sandbox name, recorded id, workload pod, identity baseline, acks, inputs, ledger in `$E/sbx/<role>`; `meta` and a `run= sandbox= role=` first line on every per-sandbox E1 record; role-specific D1 (counter) or D2 (agent) `fetch_acks`, `ident_capture`, `ident_cmp`, `type_when_ready`, `verify_ack`, `probe_delivery` | 2.1 item 1 |
| E1-05 | `e1_approval_check`, `e1_approval_gate`, `d1_full_approval_ok` | Live reads only `$HX/owner-approval-e1`: header `E1-approved-by-owner`, exactly 30 keys once each (D2's 20 plus `events`, `counter_img` and per sandbox `sa_/sb_{sandbox,role,expected_key_form,expected_exe}`); `h_a_approved=1`; `wall_max_s=21600` (OD-7); revision rule extended to exp-009. Never falls back to the D2 or D1 record | 2.1 item 3, 7 |
| E1-06 | `e1_bind_load`, `e1_bind_check`, `e1_expected_form` | Per-sandbox bindings, checked against the fixed role table at start and re-checked at every use. Named STOPs (below). `absent` is accepted only for the slot whose role is `counter` | 2.1 item 3 |
| E1-07 | `_e1_O_create`, `e1_build_create` | **Role-bound create (OD-9c widening):** S-A the D2 form, exactly one run-bound `--provider` right after `--from <agent image>`; S-B `--from <counter image>`, no provider, the D1 counter argv. Element-by-element comparison with the recorded argv; one create per role; a third create, an unrecorded name, the other role's name, `--provider=`, a second provider, `--driver-config*`, `--policy`, `--upload`, `--keep`, `--no-keep`, `--forward`, `--expose`, `--editor` refused; S0 clean required, and S1a-counter clean for S-A | 2.1 item 2 |
| E1-08 | `O` | `sandbox exec` (C-04a fixed X5), `logs` (C-04b fixed form), `get` and `delete` only for the selected one of the two recorded sandboxes, through the unchanged D2/D1 forms; no sandbox call without a selected sandbox | 2.1 item 3 |
| E1-09 | `sbx_identity_guard`, `sbx_discover` | The D1 guard (recorded id, name, run label, workspace) plus the `exp008.stage=e1` and `exp009.role=<role>` labels; discovery reports `mismatch:role-or-stage-label` (no delete, owner inspection) | 2.1 item 2 |
| E1-10 | `e1_step_create` | Create order **create-b (counter) before create-a (agent)**: the provider-less sandbox's prerequisites (Kata capacity, python3) are established before the model-backed one exists. Per sandbox: Kata gate, baseline identity, PTY size, python3 preflight, S1a scan, distinct ids and pods, third-sandbox check; second-provider check before create-a | 3.1, 6 |
| E1-11 | `KXW`, `e1_kxw` | Workload scripts bound to the selected sandbox's own pod and script set; a script of one role against the other role's pod, a mixed set or a shared pod is refused | 2.1 item 3 |
| E1-12 | `E1_WXS_B[agentkey]` | **C-06a-type widening:** the counter variant of the live key-form script, derived from the D2 script by two asserted substitutions (identity record `/sandbox/out/identity`; executable class `counter` = `/proc/<pid>/exe` is `/usr/bin/bash` and argv[1] is `/usr/local/bin/counter.sh`). The counter's identity record has `pid`/`start`/`nonce`; the D1 identity capture adds `procstart`, which is what the D2 verdict binds | 2.1 item 3 |
| E1-13 | `e1_python3_preflight`, `WXS[pycheck]` | Read-only `python3` presence check in both workload pods after the Kata gate; absent or unreadable STOPs. **Repo sources show the pinned counter image has no python3** (see owner decisions) | 2.1 item 6 |
| E1-14 | `e1_x5_verdict`, `e1_agentkey_verdict`, `e1_t8_role` | Per-sandbox R1 on the unchanged D2 verdicts with the approval-bound expected key form and executable; S-B workload path must be `absent`; D-T8 (ii) for S-B requires no placeholder anywhere; (iii) applies to S-A only | 2.1 item 3, 3.5 |
| E1-15 | `e1_window_policy`, `e1_policy_ledger_verdict`, `e1_r1_class`, `e1_r1_foreign`, `e1_r1` | Strict node-clock window from each sandbox's own workload clock (`d2_clock_verdict`, `d2_window_verdict` of #68); per-sandbox probe-window ledger; unverified vs attribution-failure labels; sequential probes with a separation; recorded cross-sandbox check | 2.1 item 9, 3.5 |
| E1-16 | `e1_step_attach`, `e1_step_r1pre` | One harness-launched pane per sandbox (root pane for S-A, a split for S-B); S1b per sandbox before its first typed input; a baseline token per pane (positive controls); R1-pre per sandbox before the first event, gating | 3.3, 3.5 |
| E1-17 | `e1_event`, `e1_pane_restore`, `e1_counter_progress`, `e1_gate` | Exactly D-T4a, D-T5b, D-T4b; one Herdr action, then each sandbox separately: M1, M4 (own `-M4` line, gating at D-T4a/D-T5b, recorded at D-T4b), lease, progress (S-A M3 with D2 classes; S-B counter) | 3.2, 4 |
| E1-18 | `e1_m5` | M5 per sandbox at D-T4a and D-T5b, only after both M4 lines: S-A strict probe reply plus a further step; S-B its own `mark` token ACKed in its own log with its baseline pid/start/nonce and pane, plus a further tick. D-T4b: not run | 3.4, 4 E-4 |
| E1-19 | `e1_crosswire`, `e1_resume_pair_check`, `e1_token_cross` | Before and after every event: each pane's hn-attach chain attached to its own sandbox; exactly two registrations, one per sandbox, not identical, each with its own GetSandbox baseline; tokens never reach the other sandbox's log/transcript or pane. Security STOP | 2.1 items 4-5, 3.4, E-6 |
| E1-20 | `e1_record_create`, `e1_pvc_gone`, `$ev-sidebar.json` | Recorded only: default PVC name/owner/class per sandbox and its disappearance, inferred workspace mode, `allowDriverConfig` (unmeasured), CreateSshSession counts (owner-gated), sidebar status, lease basis | 3.4, E-7, E-11 |
| E1-21 | `stop_rules` | E1 STOPs first, then every D1 and D2 rule (refusals, OD-7 wall clock, identity, scans, policy hash, credential, gating FAIL lines, spend, M3, CLI timeout) | 6 |
| E1-22 | `e1_cleanup_all`, `e1_residue_inventory`, `e1_step_cleanup` | Both sandboxes deleted through the guarded form after discovery (agent first); PVC must disappear (else residue); namespace only when both are confirmed gone; the D2 write-once restoration verdict and `restoration-final-<k>` (inherited from #68, not duplicated) | 6 |
| E1-23 | `e1_step_report`, `e1_run_level`, `e1_restoration_report` | Per sandbox first, then the aggregate; run-level PASS only when every gating row of both sandboxes passed; the original restoration verdict, its residue and the latest final accounting side by side | 4 rules, 2.1 item 7 |
| E1-24 | `tests/e1/` | Runner, stubs, dry-run golden | 2.1 item 8 |

## Allowlist: what is new compared with D2 (all need owner approval before any live use)

Mutating:
1. A **second `sandbox create`**, the fixed S-B form: `--from <counter image> --detach --tty --restart-policy never --no-auto-providers --label exp008.run=<RUN> --label exp008.stage=e1 --label exp009.role=counter -- /usr/local/bin/counter.sh /sandbox/out`, no provider (OD-9c).
2. The S-A create keeps the D2 form; its labels change from `exp008.stage=d2` to `exp008.stage=e1` plus `exp009.role=agent`.
3. A **second identity-guarded `sandbox delete`**, for the S-B name only.

Read-only:
4. The fixed X5 `sandbox exec` (C-04a) and the fixed `logs` read (C-04b) for a **second** sandbox (S-B), each behind S-B's identity guard.
5. New fixed workload scripts in the S-B pod: the C-06a counter variant (`agentkey`, E1-12), the X5 probe (`probe`) and X4 (`credb`), identical
   to D2's; and a new fixed script `pycheck` in both pods (E1-13).
6. `kubectl -n <gateway ns> get pvc -o jsonpath=<name|owner kind|owner name|storage class>` (E1-20).

Unchanged: the D1 kubectl mutation forms, the Herdr subcommand allowlist (`pane split` and `pane list` were already allowed), provider and
profile listings (C-05), no `--driver-config*` for either sandbox (`allow_driver_config` stays disabled, OD-9a).

## Named STOPs added by E1

- Binding: `fail:role-mismatch`, `fail:sandbox-name-not-bound`, `fail:expected-key-form-not-bound`, `fail:expected-exe-not-bound`.
- Evidence vs binding: `fail:key-form-placeholder-on-sandbox-path-expected-absent`, `fail:key-form-<f>-on-kubectl-path-expected-absent`,
  `fail:agent-exe-<x>-expected-counter` (plus the unchanged D2 names, e.g. `fail:key-form-absent-on-sandbox-path`,
  `fail:agent-key-form-<f>-expected-<f>`).
- R1 ledger: `fail:policy-denial-window-overlap`, `fail:policy-denial-window-check-reused`, `fail:policy-denial-record-<dest>-unexplained`,
  `fail:policy-denial-window-<clock or window reason>` (from #68's helpers). Each R1 failure is labelled `UNVERIFIED (log delivery not shown)`,
  `ATTRIBUTION FAILURE`, `PROBE FAILURE` or `SECRET`. Unverified = a failed or timed-out logs read, an empty log, or a destination
  with no record while no destination has a conflicting, duplicate or out-of-window record; everything else about the denial record is an
  attribution failure. Both STOP.
- Cross-wiring (security): `fail:crosswire-<role>-attached-in-<other>-pane`, `fail:crosswire-registrations-<n>`, `fail:crosswire-identical-argv`,
  `fail:crosswire-<role>-registrations-<n>`, `fail:crosswire-baseline-of-other-sandbox`, `fail:crosswire-session-unreadable`,
  `fail:crosswire-hn-attach-log-unreadable`, `fail:crosswire-registration-malformed`, `fail:crosswire-baseline-unreadable`,
  `fail:crosswire-unmeasured-pane-not-recorded`, `fail:crosswire-unmeasured-<role>-{log,pane}-unreadable`, `fail:crosswire-token-unknown`,
  `fail:crosswire-token-counter-reached-agent-transcript`, `fail:crosswire-token-agent-reached-counter-log`, `fail:crosswire-token-<role>-rendered-in-<other>-pane`.
- Other: `fail:third-sandbox`, `fail:unexpected-provider`, `fail:sandbox-ids-not-distinct`, `fail:workload-pods-not-distinct`,
  `fail:python3-absent`, `fail:python3-check-{timeout,rc-<n>,malformed}`, gating `-M4 FAIL` lines, S-B progress unmeasured (`COUNTER-UNMEASURED`;
  also when no tick precedes the window). After an identity, cross-wiring, secret, credential, sandbox-count, unmeasured, spend, CLI-timeout or
  refusal finding no M5 input is typed into either pane (`e1_input_blocked`: `<event>/<role>-M5 NOT-RUN stop-condition:<f>`); the aggregate is
  written and the run STOPs on the underlying reason.

## Gating, recorded, window-limited, untested

| Criterion | S-A | S-B | Class here |
|---|---|---|---|
| M1 identity (incl. GetSandbox start) at every event | 10 elements | 6 elements | Gating |
| M2 conversation identity | sid, transcript lineage | n/a | Gating |
| M4 automatic reattachment into its own pane, with lease | D-T4a, D-T5b | D-T4a, D-T5b | Gating; recorded at D-T4b |
| M5 usable input | D-T4a, D-T5b | D-T4a, D-T5b | Gating; not run at D-T4b |
| Progress | M3, D2 classes | counter, >= 2 consecutive ticks when the window is >= 3 s | S-A window-limited never PASS; S-B gating, else window-limited |
| Cross-wiring and input ownership | yes | yes | Gating (security) |
| R1 (R1-pre and D-T8) | placeholder | absent | Gating (security) |
| D-T8 (ii), (ii-b), (v) | yes | yes | Gating; (iii) S-A only |
| Sidebar, lease basis, PVC, workspace mode, allowDriverConfig, CreateSshSession, cross-sandbox log records | | | Recorded only |
| Live log delivery, real CLI output formats, S-B nonce continuity (optional in the design) | | | Untested / not implemented |

## R1 probe windows (design 3.5, review refinements)

Per sandbox, `$ES/r1-windows.tsv` holds one line per check with a validated window: `check t0_s t1_s tol_s lo hi verdict` (tol 2 s). A record
is placed by its own supervisor timestamp. A check counts only records in its own window; windows of one sandbox must not overlap; a
probe-shaped record outside the window is ignored only inside an earlier window of the same sandbox that is recorded **and passed** (a record
there that the earlier check did not see is noted as late in `obs/r1-<check>-late.txt`); in a failed window or in no window it is
`unexplained`. The two sandboxes are probed one after the other, and the second waits until 2 x 2 s + 1 s have passed since the first's bracket
ended. Whether a sandbox's log holds only its own records is a **hypothesis**: `e1_r1_foreign` records any probe-shaped record inside the
other sandbox's windows and overlapping windows; the report flags them and a flag keeps run-level PASS from being established. Residual attribution risk (record pid `(0)`) is accepted by the owner
for this controlled experiment only and is not mitigated here.

## Running the offline tests

```
cd experiments/exp-009 && env -i HOME=$HOME PATH=<uv>:/usr/bin:/bin KUBECONFIG=/dev/null bash tests/e1/run.sh
cd experiments/exp-008/stage-d && env -i ... bash tests/d2/run.sh; bash tests/d1/run.sh; bash tests/d1/scan.sh
```

Results, environment and counts: [reports/impl-e1.md](reports/impl-e1.md).
