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
  `matches-pre` as a separate **final accounting**: the first measured verdict seals `obs/restoration.txt` and `inv/post` (write-once; the sealed input `obs/residue.txt` is
  also kept as `obs/residue-original.txt`). A later `cleanup` captures `inv/final-<k>/` and writes `obs/restoration-final-<k>.txt` (original verdict verbatim, final accounting,
  basis, UTC time, a fixed "original unchanged, not reclassified" note); `report` prints both. Pre-existing runs (e.g. RUN `1204-0645`) have no such record: their
  equivalent was the manual §5.2 resource-absence check, which is not re-run and does not change `restoration=NOT-CLEAN`. Unrelated changes are `NOT-CLEAN`. The run provider present before the run is UNEXPECTED. Failed listings are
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

## 6. Issue #76: R1 hardening (agent-generated, offline; proposals for owner review)

Follow-up to the RUN `1204-0645` closeout and Amendment 4 (draft PR #68). Offline only: stubs and sanitized fixtures, no cluster,
gateway, credential, provider or model. The proposal annotation is **A4-1** in `STAGE-D2-PROPOSAL.md`. It does not change the text of Amendment 4.

### 6.1 What changed

| Item | Change | Status |
|---|---|---|
| Mediated path attribution | `d2_x5_verdict` (sandbox path) accepts only `blocked:PermissionError:13` for both destinations. `gaierror`, timeouts, refused/reset connections and any other class fail as `fail:<dest>-blocked-unattributed`. `d2_policy_verdict` additionally needs, per destination, exactly one python3 `DENIED ... transparent_tcp_policy_denied` supervisor record inside the probe's node-clock bracket | Implemented offline. The log source is **unverified live** (6.2) |
| Live agent key form | `WXS[agentkey]` and `d2_agentkey_verdict`: the key form of the identified agent process, bound to the baseline `pid` and `procstart`, enumerated output only | Implemented offline. **New workload script: needs owner approval** |
| Logs read | `_d2_O_logs`: one fixed read-only `openshell logs` form | Implemented offline. **New allowlist entry C-04b: needs owner approval** |
| Client timeouts | `d2_tmo`, `_kargv`, `_exec` override: `timeout --kill-after=5` around every non-stream kubectl and every openshell call | Implemented offline |

### 6.2 How attribution is established, and what is not

- **S (OpenShell v0.1.9 source).** A denied transparent TCP connect returns `EACCES` for `PolicyDenied`, `IdentityUnavailable` and
  `InvalidDestination` (`crates/openshell-sandbox/src/network_broker.rs`, `tcp_denial_errno`). So the client's `PermissionError:13` proves
  an OpenShell broker denial and excludes DNS and connectivity failures, but it does **not** distinguish policy from the other two reasons.
  Only the supervisor decision record (`crates/openshell-supervisor-network/src/proxy.rs`, reason `transparent_tcp_policy_denied`) does.
- **O (Stage C 1125-2153, 1126-1017).** The client errno and the two policy-denial records were both seen for the probe, once the records
  were extracted by hand from the supervisor log.
- **S (v0.1.9, verified).** `log_push.rs` pushes OCSF events to the gateway (source `sandbox`, level `OCSF`, shorthand message), `validation.rs:1163`
  keeps `OCSF` at INFO rank, and `openshell logs` prints them. So the records are expected in the fixed `logs` form.
- **Not established live.** The push is best-effort (`try_send`; lines dropped when the channel is full) and the read is a `-n 1000` tail, so the probe's own
  record may be missing, which STOPs (fail closed). Minimal live observation, owner-approved and read-only: one fixed probe plus one fixed `logs`
  read in a throwaway sandbox, recording whether both records appear and in which node-clock bracket.
- **Residual false-pass direction.** The shorthand pid is always `(0)`; attribution to this probe rests on binary, host, port, reason and the node-clock
  bracket (`WXS[clock]` before and after the exec, validated by `d2_clock_verdict` and `d2_window_verdict`; t0 - 2 s .. t1 + 2 s, `D2_WINDOW_TOL_S=2`, for second truncation, ms timestamps and exec latency). A foreign python3 connect to the
  same host:port in those seconds plus a dropped probe record would pass. A per-probe discriminator (unique port or marker host) would close it but
  changes the approved probe, so it is a proposal for owner review only.
- The check can therefore **only pass live if the log source works**. That is deliberate: no retroactive PASS and no weaker fallback.

### 6.3 STOP reasons added or sharpened (each asserted by a test)

`fail:<dest>-blocked-unattributed`, `fail:cli-timeout`, `fail:policy-denial-record-missing`, `fail:policy-denial-record-<host>-count-<n>`,
`fail:policy-denial-record-<host>-conflicting`, `fail:policy-denial-record-<host>-out-of-window`, `fail:policy-denial-logs-rc-<n>`,
`fail:policy-denial-logs-timeout`, `fail:policy-denial-window-unknown`; for the agent key form: `fail:agent-key-form-<form>-expected-<form>`,
`fail:agent-key-form-malformed`, `fail:key-count-form-mismatch`, `fail:agent-environ-unreadable`, `fail:agent-environ-empty`, `fail:agent-real-shape-count-malformed`,
`fail:agent-exe-<other|unreadable>`, `fail:agent-identity-changed`, `fail:agent-raced`, `fail:agent-identity-unreadable`, `fail:no-agent-pid`,
`fail:baseline-identity-unreadable`, `fail:unexpected-line`, `fail:<key>-count-<n>`, `fail:no-output`, `fail:exec-rc-<n>`. A raw key or JWT shape
anywhere in a probe or agent-key output is `secret` (a secret hit). The new STOP lines are `t8 (ii-b): ...` and `operator CLI call timed out ...`.

### 6.4 Limitations

- Nothing was run live. The agent-key script was executed only against a synthetic `/proc` in a temporary directory.
- The agent environ may be unreadable to the `kubectl exec` user in the real workload (Stage C recorded `nonce=unreadable` as an accepted
  alternative for the agent's nonce). The new check treats that as a STOP, so a live run may STOP here. If it does, the evidence needed is
  which uid owns the agent process and whether the exec user can read its environ; reading it through the OpenShell-mediated exec path is
  a separate allowlist proposal.
- The window uses the node clock (`WXS[clock]`), so operator/node skew does not matter. Each read is strictly validated (rc, one 13-digit line, plausible range; never stripped or repaired), and the pair is checked for reversal and for a node bracket longer than the operator-observed elapsed time + 1 s (no skew bound, no new deadline); failures are `fail:policy-denial-window-<reason>` and STOP. The M3 skew read uses the same validator (failure -> `0 unknown`); `--since 15m` is operator-clock computed and its margin is large.
  The records carry no harness nonce (see the residual false-pass direction above).
- Residual risks of the skew-independent window (not detected): a frozen or stale but internally consistent clock pair, and a clock read from a different node than the one whose supervisor stamps the records (a stale pair fails closed through out-of-window in most cases). A crash between `inventory post` and the first verdict leaves nothing sealed, so the "original" verdict is the first one actually written; an empty or non-`restoration=` first line is not a verdict and does not seal.
- A `t8` rerun is a conservative STOP: `obs/cli-timeouts.txt` is sticky, and stale records from an earlier probe fall outside the bracket (out-of-window).
- `--timeout=` is parsed as `Ns`, `Nm` or `Nh`; any other form gets the 60 s default.
- `timeout --kill-after` kills the whole group while the monitored CLI is alive. A TERM-ignoring *grandchild* that outlives an already-exited CLI is not killed (not a known behaviour of kubectl or openshell); the test covers a CLI and child that ignore TERM.
- A remote command that itself exits 124 or 137 is indistinguishable from a client timeout and would STOP (fail closed).
- `d2/lib-d2.sh` duplicates the `o` branch of the D1 `_exec` so that openshell runs under a timeout without editing `d1/`. A test pins the
  sha256 of the D1 `_exec`, so a D1 change forces a review of the D2 copy.
- The raw supervisor log is kept in the local raw directory only; the evidence tree holds just the two decision lines.

- Review (Sonnet) findings not fixed, for owner review:   `openshell logs` may drop lines or lag the probe (a false record-missing STOP is possible, no retry); the agent exe check needs the resolved
  path `/usr/local/bin/claude` (a symlinked or node-wrapped install STOPs); only `ANTHROPIC_API_KEY` is classified and `sk-ant-` counted (no
  OAuth/JWT variable counts); a local timeout does not stop the remote `sh -c` in the pod; raw logs rely on `d2_evidence_scan` over the raw directory.
  Fixed: record anchored to `[sandbox] [OCSF ] [ocsf]`, last-line-without-newline, octal `--timeout=` parse, an invented fixture reason.

### 6.5 Inputs for EXP-009 (per-sandbox R1)

Bind each observation to run, sandbox and role: the agent key form from that sandbox's own pid and baseline, the probe and log read naming that
sandbox. A provider-less sandbox is the negative control: expected `absent` (`d2_agentkey_verdict <file> <rc> absent <baseline>`), and its
mediated probe must still show the broker denial for both destinations. See A4-1 in the proposal.

### 6.6 Results

Baselines verified at `cf729ea` before editing: D2 381/0/0, D1 1739/0/2, scanner 80/0/0. After the changes (D2 run on the final tree after
review fixes; D1 and scanner run on the commit before the review fixes, which touch only D2 files): **D2 563/0/0**, **D1 1739/0/2**, **scanner 80/0/0**.
The D1 golden is unchanged (no file under `d1/` or `k8s/` differs); the D2 golden gained only the `O logs` line and the `agentkey` script
(12 added lines, none removed).
