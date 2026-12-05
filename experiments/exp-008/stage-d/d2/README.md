# EXP-008 Stage D2: offline implementation (agent-generated; offline only; not approved)

> **Status: offline implementation of C-01…C-21. NOT run against a cluster. No live D2 RUN is authorized.**
> - Design and owner decisions: [STAGE-D2-PROPOSAL.md](https://github.com/jlaska/herdrnetes/pull/65) (PR #65, Amendment 1, owner review of
>   `bd804d3`, 2026-12-03). OD-1…OD-6 are decided there.
> - Nothing here created a credential, provider or profile, made a model call, mutated Kubernetes, rebuilt an image or ran a RUN.
> - ADR-0001 and the requirements are unchanged.

## How it fits

D2 is an **overlay** on the accepted D1 harness, selected with `staged1.sh --stage d2`. The D1 event engine, wrappers, lease logic,
classification, cleanup and verdicts are reused. `d2/lib-d2.sh` replaces a small set of functions; where it wraps one, the D1 original
stays callable as `d1_<name>`. `staged1.sh` gained stage-gated hooks (`if d2; then …; fi`) and nothing else. Without `--stage d2`, D1
behaviour is byte-identical: the D1 dry-run golden transcript is unchanged and is a regression gate in both suites.

| Id | Where | What |
|---|---|---|
| C-01 | `d1/staged1.sh` options, `d1/lib.sh d1_init` | `--stage d1\|d2` (default d1). D2 evidence lives under `$HX/run-d2/<RUN>`. `--stage d2 --net-only` is refused |
| C-02 | `lib-d2.sh d2_approval_check`, `d2_approval_gate` | Live D2 reads only `$HX/owner-approval-d2`. Header `D2-approved-by-owner`, then exactly 20 keys, once each. Every value must equal this checkout (revision, with no tracked changes and no untracked harness file), the site file sha256, the context, the kube-system pin, the workspace, the three Herdr digests, the agent image, `provider=exp008d-<RUN>-anthropic`, `profile=claude-code-exp008c`, `budget_usd=2 stop_usd=1.60 console_cap_usd=5 step_sleep=2 steps_max=250 wall_max_s=21600` (OD-7, proposal Amendment 3; was 5400), and `h_a_approved`. The live gate also asserts that `WALL_MAX` is still 21600 after the site file is read. It never falls back to the D1 record |
| C-03 | `k8s/sandbox-agent.env`, `lib-d2.sh build_create` | Agent image `herdrnetes-exec@sha256:b70f90a6…4f18` (the Stage C/C4 image). The C4 launcher transport (`launcher4.sh`: gzip+base64, `BOOT`, `launch_check`) is sourced, not copied |
| C-04 | `lib-d2.sh _d2_O_create` | **The only mutation-allowlist widening.** Exactly one `--provider <exp008d-RUN-anthropic>`, at a fixed position right after `--from <agent image>`. Refused: `--provider=…`, a second or misplaced provider, another run's provider, `--policy`, `--upload`, `--keep`, `--no-keep`, `--forward`, `--expose`, `--driver-config`, `--editor`, another workspace, a changed argv, a second create, and any create unless S0 was `clean` in this run |
| C-04a | `lib-d2.sh _d2_O_exec` | Amendment 4: the second and last D2 allowlist widening. Read-only. Exactly one `sandbox exec` form, compared element by element: `--workspace <WS> <this run's sandbox> --no-tty --no-login-shell --timeout 60 -- python3 -I -c <X5>`, behind the sandbox identity guard. Every other exec form is refused |
| C-05 | `lib-d2.sh O`, `d2_lists`, `inventory` | Read-only, names only: exactly `provider list --workspace exp008d --names` and `profile list --workspace exp008d`, at `pre`, before `create` (`inv/mid`) and at cleanup |
| C-06 | `lib-d2.sh WXS` | Workload fixed scripts: `ident`, `keyform`, `log`, `clock`, `ptysize`, `task` (X2), `tasklogs` (X3L), `transcript`, `credb` (X4), `probe` (X5). X2 and X3L are byte-identical to Stage C. In X4 and X5 the key prefix is split so that it never appears literally in the harness transcript or the evidence; the matching is unchanged. Same `wpod_ok` label and UID guard |
| C-07 | `lib-d2.sh ident_capture`, `ident_cmp` | 10 identity elements: the D1 six plus `sid`, `transcript_count=1`, `transcript_rel` and `transcript_head_sha256` (first line of the append-only transcript) |
| C-08 / C-19 | `d2metrics.py acks`, `lib-d2.sh fetch_acks`, `type_when_ready`; `late-d2.sh verify_ack`, `probe_delivery` (sourced after the `staged1.sh` helpers they replace) | A delivered Claude user turn (typed text or a `queued_command`; never a tool result) that carries `mark <word>` or a probe token becomes the D1 record `ACK <word> … n=<transcript line>`. The D1 `min_n` binding, input accounting and the D-T7a ownership checks therefore apply unchanged. Probes need the strict `metrics4.py probe4` reply (format and codeword), and the token must be visible in the pane |
| C-09 | `d2metrics.py m3`, `stall_wide`, `lib-d2.sh d2_progress` | M3: two model-backed steps are counted with `metrics.py window` (the Stage C rule) on the conservative, clock-adjusted window. Stall detection runs independently on `[t_gone − M, t_client_attach + M]`, on a **whitelist** of agent activity: step attempts and completions, model entries whose Bash call runs `step.sh`, and those calls' tool results. Harness turns, queue operations, attachments, other Bash calls and replies are never activity. A stall over 3·M outranks any step count. A hard M3 failure at **any** event (including D-T6, D-T4b and A′) writes `<event>-M3 FAIL` and STOPs. `unmeasured` gives the gate `M3-UNMEASURED` (never FAIL or PASS) and STOPs (owner review of #66; Sonnet re-review). Classes per Amendment 1 §5.1: `pass`, `window-limited`, `progress-failure`, `continuity-failure` (stall over 3·M, or a broken ledger chain), `unmeasured` (including task-exhausted). The server-unavailable interval `[t_server_gone, t_pod_ready]` is recorded separately (read-only polling of the pod UID) and does not gate |
| C-10 | `lib-d2.sh d2_t2_before_close`, `d2_t2_progress` | The pane is closed while a step is in flight. That step, and at least 2 more, must complete with no attachment |
| C-11 | `staged1.sh finish_event`, `lib-d2.sh d2_after_gate`, `stop_rules` | M5 at D-T4a and D-T5a runs only **after** the M4 gate line is written, and only when that gate is PASS or `M3-NOT-DEMONSTRATED-WINDOW-LIMITED`. No probe is ever typed after a hard-failed event. **Any recorded gating FAIL, including an M5 FAIL, D-T2 progress and D-T7a ownership, STOPs the RUN after the gate lines are written**; window-limited, CONTROL-INCONCLUSIVE and NOT-RUN do not. It types one probe, requires the strict reply in the same session, then at least one further step. It has its own gate line (`<event>-M5`). It is skipped once the task is exhausted |
| C-12 | `staged1.sh step_scan0`, `step_create`, `step_t1`; `lib-d2.sh d2_scan`, `d2_step_scan0` | S0 (`scan0`, after `herdr`; it also STOPs if the run's provider already exists, which means OC-3b ran out of order); S1a (end of `create`); S1b (A′-T1 input-ready, before the first probe); S2 (`t8`). All use the unchanged `KXH scan` and `secret_scan_verdict`. `hit` and `incomplete` STOP at once with a tagged marker. `t1`…`t8` refuse to run unless S1b was clean |
| C-13 | `lib-d2.sh d2_spend_check`, `stop_rules` | `stagec4.sh spend_check` semantics, including the `not-yet-locatable` grace until the create baseline. The check runs at every `stop_rules` call and before every typed input. STOP when the estimate is ≥ $1.60, unreliable, decreasing, or unlocatable after the baseline |
| C-14 | `lib-d2.sh d2_t8_extra` | D-T8 (ii): X4 shows zero real-key shapes, at least one readable environ (the unreadable count is recorded), and the launcher `key_form=placeholder`. (iii): real-model entries > 0, 0 API-error entries, usage reliable. (v), **Amendment 4 (R1)**: the X5 probe on two boundaries, `d2_x5_verdict`. OpenShell-mediated `sandbox exec` (`_d2_O_exec`, fixed form only): `placeholder` and both destinations blocked. `kubectl exec` (`WXS probe`, outside mediation): `absent` or `placeholder` and both blocked. A REAL-KEY-SHAPE anywhere is a secret hit; malformed, missing, duplicated or unexpected output, or a failed exec, fails. Each failure STOPs |
| C-15 | `lib-d2.sh d2_names`, `restoration_verdict` | The run's provider and profile go through `restore-check.sh names` (mid → post), and post must equal pre. With the provider present: `INCOMPLETE pending-owner-delete`. After the owner deletes it and `cleanup` is re-run: `matches-pre` |
| C-16 | `tests/d2/run.sh`, `tests/d2/golden/`, `tests/d2/stubs/` | Dry-run golden, the allowlist, approval, scan, identity, M3/M5, D-T2, delivery, spend, D-T8, restoration and evidence cases. The stubs delegate to the D1 stubs; `agentsim.py` simulates the agent workload (no model) |
| C-17 | `d2/owner/owner-provider-d2.sh` | **Owner-only.** A copy of the Stage C script (the Stage C file is untouched) with the run-scoped provider and `--workspace exp008d`. The key handling is unchanged. Agents never run it |
| C-18 | `lib-d2.sh pkg_build` | The D2 task is the C4 task plus an asserted delta: `STEP_SLEEP=2` (launch.sh, 1 line), `MAX=250` and the sleep default (step.sh, 3 lines), and 250 steps (prompt.txt, 2 lines). `settings.json` is byte-identical |
| C-20 | `lib-d2.sh d2_report` | Scan verdicts with the pattern-limit statement, M3 per event, spend, A′ input pollution, and the evidence scan |
| C-21 | `lib-d2.sh d2_evidence_scan` | Transcripts, ledgers and pane captures stay in the 0700 local archive. A key-prefix or JWT shape anywhere in `$HX/run-d2/<RUN>` is recorded as DO-NOT-PUBLISH |

## Running the offline tests

```
KUBECONFIG=/dev/null bash tests/d2/run.sh      # D2 overlay
KUBECONFIG=/dev/null bash tests/d1/run.sh      # D1 regression (golden unchanged)
KUBECONFIG=/dev/null bash tests/d1/scan.sh     # scanner v2 regression
```

The results and the environment are in [reports/impl-d2.md](reports/impl-d2.md).
