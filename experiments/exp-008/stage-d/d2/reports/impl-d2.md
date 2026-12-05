# EXP-008 Stage D2: offline implementation report (agent-generated, 2026-12-03)

**Not approved. Offline only.** Agent-generated (Opus orchestrator, Haiku narrow checks, Sonnet independent review).
Tracking: [#39](https://github.com/jlaska/herdrnetes/issues/39). Design record: PR #65 (`STAGE-D2-PROPOSAL.md`, Amendment 1).
Base: `main` `16d61eabb2445d003702f6f354c399c7869a0574`.

No Kubernetes or gateway mutation, credential, provider or profile operation, model call, image build, live RUN or merge was performed.
Every test ran with `KUBECONFIG=/dev/null` under `env -i`, with stub `kubectl` and `openshell` and a simulated agent workload
(`tests/d2/stubs/agentsim.py`, no model).

## 1. Results (OBS)

> The table below is from `9ac417d`. The results on the final head, after the owner-review corrections, are recorded in the PR #66
> description and comment, so that the head they describe stays the tested head.

| Suite | Command | Result |
|---|---|---|
| D2 overlay | `KUBECONFIG=/dev/null bash tests/d2/run.sh` | **PASS 239 / FAIL 0 / SKIP 0** (at `9ac417d`; the golden is stable across runs) |
| D1 regression | `KUBECONFIG=/dev/null bash tests/d1/run.sh` | **PASS 1739 / FAIL 0 / SKIP 2**, identical to the `main` baseline (skips: kubeconform, which needs a schema download; the RUN_EXISTING Stage C/C4 suites, whose files are unchanged) |
| Scanner v2 | `KUBECONFIG=/dev/null bash tests/d1/scan.sh` | **PASS 80 / FAIL 0 / SKIP 0** |

The D1 dry-run golden transcript is **byte-identical** to `main`: the file is unchanged, and both suites compare a fresh D1 dry run against it.
The D2 golden (`tests/d2/golden/dry-all-transcript.txt`) is new. Probe tokens and the codeword are fixed in dry-run, so it is exact.

Environment: Fedora workstation, bash 5, GNU coreutils, `uv` (Homebrew) running Python 3 stdlib only, `jq`, shellcheck. The suites need no
network.

## 2. What the tests establish (offline, stubbed)

- **Allowlist.** Exactly one run-bound `--provider`, at a fixed position. Every other create flag, a misplaced or second provider,
  another run's provider, a changed argv, a second create, and a create before S0 is clean are all refused (rc 97, logged). The only
  provider and profile calls are the two read-only listings.
- **Approval.** The D2 record must repeat every binding: run, revision, context, pin, site sha256, workspace, scope, the three Herdr
  digests, the agent digest, provider, profile, $2 / $1.60 / $5, `STEP_SLEEP=2`, `MAX=250`, `WALL_MAX=5400` (since amended to 21600 by OD-7, proposal Amendment 3) and `h_a_approved`. A single
  mismatch, a missing, duplicate or unknown key, a D1 header or a writable file is refused. Live D2 never accepts `owner-approval-d1`, and
  live D1 never accepts a D2 record. A `WALL_MAX` changed after init (for example by the site file) is refused.
- **Scan gates.** S0, S1a, S1b and S2 STOP on a hit and on incomplete or empty output, with tagged markers and metadata only. `create`
  refuses without a clean S0, and `scan0` STOPs if the run's provider already exists (OC-3b out of order). No probe is typed before S1b.
  `t1`…`t8` refuse to run without a clean S1b.
- **Identity.** A changed session id, a changed transcript head, or a second transcript is an identity change (STOP).
- **M3.** The classes are reported separately: `pass`, `window-limited` (gate `M3-NOT-DEMONSTRATED-WINDOW-LIMITED`, never PASS),
  continuity failure (a stall over 3·M outranks any step count, and harness turns cannot mask it), `progress-failure`, and `unmeasured`
  (STOP; task-exhausted is distinguished). The server-unavailable interval is recorded separately and does not gate.
- **M5.** It runs only after the M4 gate line, and the M5 probe is the first harness send after the trigger. It requires a strict
  in-session reply and a further step. An unanswered or wrongly formatted reply is an M5 FAIL. M5 never runs on an exhausted or
  unmeasured task.
- **Spend.** Below $1.60 passes. $1.60, unreliable, decreasing, or unlocatable after the baseline STOPs. `not-yet-locatable` is tolerated
  before the baseline. The parameters are readonly and the environment cannot change them.
- **D-T8.** (ii), (iii) and (v) failures each STOP. *(Amendment 4: (v) as first implemented was defective. It required `placeholder` on the `kubectl exec` path, where no placeholder is ever injected, and the stub hid this by returning `placeholder`. RUN `1204-0645` STOPped on it. R1 replaces it with two boundaries; see the proposal's Amendment 4.)* (ii) requires at least one readable environ, records the unreadable count, and treats
  empty output as a failure. A real-key shape is a secret hit.
- **Restoration.** With the provider still present: `INCOMPLETE pending-owner-delete`. After the owner deletes it and `cleanup` is re-run:
  `matches-pre`. Unrelated changes are `NOT-CLEAN`. The run provider present before the run is UNEXPECTED. Failed listings are
  UNVERIFIABLE.
- **Evidence.** A key shape in the local evidence is DO-NOT-PUBLISH. A missing directory or a grep error is INCOMPLETE, never clean.

## 3. Independent reviews

**Haiku (narrow claim checks): all TRUE.**
- No Stage C or C4 file was changed.
- X2 and X3L are byte-identical to Stage C. X4 and X5 differ only by the split key prefix.
- Every `staged1.sh` and `lib.sh` hunk is stage-gated or keeps its default value for D1.
- The agent digest equals Stage C/C4's.
- The task-delta targets exist exactly once.
- No secret-shaped strings or internal hostnames were found.

**Sonnet (protocol and security).** It confirmed that the create allowlist, live gate, M4/M5 separation, acks binding and owner key
handling hold. Its findings and their dispositions:

| # | Finding | Severity | Disposition |
|---|---|---|---|
| 1 | Restoration false pass if the run provider pre-exists | CONFIRMED | **Fixed.** `d2_names` returns UNEXPECTED for the run provider in pre. `scan0` STOPs if the provider already exists. The owner script refuses `create` unless S0 is clean |
| 2 | ERROR lines in the listings passed as "removed" | CONFIRMED | **Fixed.** They give UNVERIFIABLE, and `create` STOPs on a failed listing |
| 3 | D-T8 (ii) failure did not STOP; unreadable environ ignored | CONFIRMED | **Fixed.** New `t8-ii-failed` STOP; at least one readable environ is required; the unreadable count is recorded |
| 4 | Evidence scan failed open | CONFIRMED | **Fixed.** INCOMPLETE on a missing directory or grep error. Binary files are still skipped (`-I`, documented) |
| 5 | `WALL_MAX` not bound | CONFIRMED | **Fixed.** The live gate asserts `WALL_MAX = 5400` after the site file is read (21600 since OD-7) |
| 6a | `progressed` was checked before `frozen` | CONFIRMED | **Fixed.** Frozen is checked first |
| 6b | Harness turns could mask a stall | CONFIRMED | **Fixed.** The activity set excludes typed turns and tool-less replies |
| 6c | `unmeasured` (not exhausted) did not STOP | CONFIRMED | **Fixed.** New `m3-unmeasured` STOP, and no M5 probe |
| 6d | The stall window is the margin-shrunk `metrics.window` interval, not `[t_gone−M, t_attach+M]` (§5.1 text) | CONFIRMED | **Not changed; deviation for owner review** (§4) |
| 7 | No spend check inside long waits | PLAUSIBLE | **Partly addressed.** A check now precedes every typed input, including read-only probes. Residual: up to about 300 s of wait without a check, bounded by `MAX=250` and the $5 Console cap |
| 8 | `LAST` range could reject late replies | PLAUSIBLE | **No change.** `LAST` is recorded but not gated. The gate is delivery, strict format and codeword |
| 9 | `D1_RUNDIR` unvalidated; `type_readonly_probe` without a spend check | LOW | **Fixed.** Validation added (`run` or `run-d2` only), and the wrapper added |
| 10 | Secrets and evidence | — | No path writes a credential or the placeholder to a committed file. The run's random codeword appears in the local harness transcript (non-secret) |

An earlier defect found during implementation is also fixed. `staged1.sh` defines `verify_ack` and `probe_delivery` after the overlay is
sourced, so the D1 versions silently replaced the D2 ones. They now live in `d2/late-d2.sh`, which is sourced after the `staged1.sh`
helpers. A load-order guard refuses to source it too early.

## 4. Deviations and remaining risks (for owner review)

1. **M3 stall window (finding 6d): resolved by owner decision (review of #66).** Stall detection now runs independently on the wider
   interval `[t_gone − M, t_client_attach + M]`, on agent activity only, and a stall outranks a two-step PASS. Step counting keeps the
   conservative, clock-adjusted window. A regression test covers two counted steps with a stall that only the widened boundary reveals.
   Proposal Amendment 2 (PR #65) describes the rule. The Sonnet re-review reproduced a false PASS: queue-operation entries masked a
   stall. Activity is now a whitelist (step attempts and completions, `step.sh` tool calls, and their results), with tests for masking
   entries, a lo-side stall, a +5 s skew, and a window shorter than M.
1b. **Hard M3 failure at identity-only events.** D-T6, D-T4b and A′ gate on identity, but a continuity or progress failure there now
   writes `<event>-M3 FAIL` and STOPs. D-T6, D-T4b and D-T5b are tested in stub-exec. A′ uses the same `finish_event` path and has no
   separate stub test, because the simulator cannot stall only at A′-T4a. Task exhaustion and other unmeasured results give
   `M3-UNMEASURED` (never FAIL) and STOP.
1a. **Event-gate enforcement (owner review of #66).** Any recorded gating FAIL STOPs the RUN once the gate lines are written. M5 is
   never typed after a hard-failed event. Window-limited is NOT PASS but may continue. Stub-exec tests check the exit codes and the
   absence of extra probe sends.
2. **Not exercised against a real system.** The real Claude Code transcript shapes, real `ssh-proxy` and `openshell` process
   environments, Kata `/proc` readability for X1/X4, and real model latency against the 2 s cadence are not tested. The simulator mirrors
   the shapes that `metrics.py` and `metrics4.py` already parse. It is not evidence about the live system.
3. **M3 feasibility is HYP.** Whether two model-backed steps fit an 8–12 s replacement is untested. A window-limited result is
   reported as such (Amendment 1).
4. **Spend checks are not continuous** (finding 7). Exposure is bounded by `MAX=250` and the $5 Console cap.
5. **The scanner detects patterns only.** A clean S0, S1a, S1b or S2 does not show that opaque tokens or app passwords are absent
   (Amendment 1, Clarification B). Reports say so.
6. **Same-UID limits.** The approval and source checks guard against accidents and harness misuse, not against a hostile process
   running as the owner's UID (as in D1).
7. **The owner script (C-17) is untested by design.** Agents never run it. Its key handling is a copy of the Stage C script, checked
   by review only.

## 5. Not done

- No live RUN.
- No credential, provider or profile.
- No model call.
- No image build.
- No change to Stage C or C4 files.
- No ADR or requirement change.
- No merge.
