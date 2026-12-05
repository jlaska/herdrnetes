# EXP-008 Stage D2: real agent behind a Kubernetes Herdr (bounded proposal)

> **Status: DESIGN DIRECTION APPROVED; OFFLINE IMPLEMENTATION AUTHORIZED; NO LIVE RUN AUTHORIZED** (owner review of `bd804d3`,
> 2026-12-03; see [Amendment 1](#amendment-1-2026-12-03-owner-decisions-od-1od-6-and-clarifications)). Agent-generated (Opus orchestrator).
> This document remains the design and decision record; the implementation is in a separate draft PR (#66). Amendment 2 records the
> owner's review of #66 (M3 stall window, event-gate enforcement). [Amendment 3](#amendment-3-2026-12-04-od-7-wall-clock-allowance-5400--21600-s)
> records owner decision OD-7 (`WALL_MAX` 5400 → 21600 s); it takes effect only when the owner merges the PR that carries it.
> [Amendment 4](#amendment-4-2026-12-04-r1-d-t8-v-measures-two-security-boundaries) records R1 (D-T8 (v) on two security
> boundaries, one fixed-form `sandbox exec`) after RUN `1204-0645`; same merge rule.
> - It authorizes nothing. It does not change ADR-0001 or any requirement, and it does not mark a proposal accepted.
> - **Not authorized and not done here:** Kubernetes mutations, credentials, provider or Console-key operations, model calls, a new
>   RUN, an image rebuild, a live experiment, or an agent-initiated merge.
> - Base: `main` `16d61eabb2445d003702f6f354c399c7869a0574` (PRs #63 and #64 squash-merged). Branch: `agent/exp008-d2-proposal`.
> - Parent: [STAGE-D-PROPOSAL.md](STAGE-D-PROPOSAL.md) (Option A, owner decisions D-1…D-9). Tracking: [#39](https://github.com/jlaska/herdrnetes/issues/39), epic [#1](https://github.com/jlaska/herdrnetes/issues/1).

Labels: **ACC** accepted by the owner, **OBS** observed evidence, **INF** inference, **HYP** hypothesis, **P** proposal, **OD** owner decision needed.

## Amendment 1 (2026-12-03): owner decisions OD-1…OD-6 and clarifications

The owner reviewed draft PR #65 at `bd804d3` (base `16d61ea`). **The D2 design direction is approved and offline implementation of
C-01…C-21 is authorized. No live RUN is authorized.** Body text that a decision or clarification superseded is corrected in place below
and listed here.

| Decision | Owner decision | Where it landed |
|---|---|---|
| OD-1 | APPROVED: implement S1a and S1b | §4 (unchanged), §10 |
| OD-2 | APPROVED: C-05 read-only `provider list` and `profile list`, names only | §7 C-05, §10 |
| OD-3 | APPROVED: option (b), `STEP_SLEEP=2`, `MAX=250`; the original M3 requirement (two model-backed ledger steps in the measured window) is retained | §5 M3, §7 C-18, §10 |
| OD-4 | **No** owner pause at S1b. A clean S1b permits autonomous continuation once a RUN is separately authorized | §8 (OC-4 removed), §10 |
| OD-5 | APPROVED: `WALL_MAX=5400`. **Amended by OD-7 (Amendment 3): 21600** | §8, §10 |
| OD-6 | APPROVED: M5 is gating at D-T4a and D-T5a, evaluated after the M4 result is finalized | §5 M5, §7 C-11, §10 |

**Clarification A: M3 outcomes (§5.1).** The two-step criterion is unchanged, but each M3 evaluation is reported as exactly one of:
*continuity failure*, *M3 not demonstrated (window too short for the observed cadence)*, or *M3 PASS*. The actual server-unavailable
interval is recorded separately from the interval that ends at client attachment. Two model calls not fitting inside an 8–12 s
replacement is **not** evidence of architectural failure. The RUN stays single-attempt and bounded: no artificial outage extension, no
extra scaling operation, no timeout manipulation and no second RUN.

**Clarification B: what the scanner proves (§4.1).** S0, S1a, S1b and S2 are approved. The scanner detects only its defined patterns
(the Anthropic key prefix and three-part JWTs, plus `oidc_token.json` by name). A clean result does **not** establish the absence of
opaque values (for example OpenShell SSH session tokens, which are UUIDs, or arbitrary app passwords) from process arguments or
environments. The trusted-Herdr versus isolated-sandbox boundary and the existing D2 security gates are preserved, and no report may
claim comprehensive credential isolation from a clean v2 scan alone.

**Clarification C: A′ control (§5.2).** D1 already showed that Herdr 0.9.5 restores the attachment by itself, which makes the manual
control's attribution inconclusive (accepted protocol limitation, PR #62). In D2 the A′ control keeps its existing bounded behaviour:
one attempt, no repetition to isolate it. Any transcript pollution it causes is recorded, and harness-generated user turns are never
counted as model-driven task progress.

## Amendment 2 (2026-12-03): owner review of implementation PR #66

The owner conditionally approved the implementation direction of #66 (head `7112feca`) and required two offline corrections. **No live
D2 RUN is authorized.** This amendment describes the rules as implemented after those corrections.

**1. M3 stall window.** Two mechanisms run independently:
- **Step counting (unchanged threshold: two model-backed steps).** It uses the accepted Stage C rule (`stage-c/metrics.py window`) on the
  conservative, clock-adjusted measured window. That window is `[t_gone, t_client_attach]` on the workload clock (harness time plus the
  measured skew), shrunk at each end by the clock-uncertainty margin (half the clock round trip plus 250 ms).
- **Stall detection.** It uses the wider interval `[t_gone − M, t_client_attach + M]` on the workload clock, with no margin shrink. The
  activity is a **whitelist** of the agent's own task work: step attempts and completions, model entries whose Bash tool call runs
  `step.sh`, and the tool results answering those calls. Nothing else is activity: not harness-typed turns, queue operations,
  attachments, system or title entries, other Bash calls, or replies. Neither a probe nor any unrelated entry can therefore mask a
  stall. The
  interval ends are boundaries, not activity. A largest gap above 3·M is a **stall**, and it **takes precedence over a two-step PASS**.

Order of evaluation:
1. unmeasured (transcript or task logs missing, task exhausted, `M` not computable);
2. continuity failure (broken ledger chain, then a stall);
3. PASS (two counted steps);
4. progress failure (batched step calls);
5. window-limited (an effective window, i.e. the window minus both margins, shorter than 3·M);
6. otherwise progress failure.

`M` is the median interval between consecutive first step attempts over the last 10 steps before the trigger. The server-unavailable
interval stays separate and does not gate.

Regression test: two steps fall inside the conservative window, and the narrow interval shows no stall, but the gap to the widened
boundary is 3.5 s > 3·M. The result is a continuity failure, not PASS.

**2. Event-gate enforcement (D2 only; D1 unchanged).**
- M5 runs only when the event's gate is PASS or `M3-NOT-DEMONSTRATED-WINDOW-LIMITED`, that is, with identity, automatic restoration and
  the lease intact. No post-restore probe is ever typed after a hard-failed event; M5 is then recorded `NOT-RUN event-gate-<result>`.
- Any recorded gating FAIL STOPs the RUN once the gate lines are written: an event gate, an M5 gate, D-T2 progress, or D-T7a ownership.
- A hard M3 failure (continuity or progress) at **any** event writes `<event>-M3 FAIL <class>` and STOPs. That includes D-T6, D-T4b and
  the A′ control, whose event gates are identity-only.
- An unmeasured M3 (including task exhaustion) gives the gate `M3-UNMEASURED`, which is neither FAIL nor PASS, and STOPs.
- Window-limited is never PASS, but it is not a STOP, so bounded evidence collection may continue.
- CONTROL-INCONCLUSIVE (A′) and NOT-RUN do not stop.
- Unmeasured identity, ledger or transcript evidence keeps its STOP. M3 `unmeasured` STOPs without an M5 probe.

## Amendment 3 (2026-12-04): OD-7 wall-clock allowance 5400 → 21600 s

**Owner decision OD-7** (communicated 2026-12-04 in the orchestration session; agent-recorded here; effective only when the owner merges
the PR that carries it). `D2_WALL_MAX` changes from 5400 s to **21600 s (6 h)**. Intent: the RUN must not lose its execution window
waiting at owner checkpoints. No other parameter, gate or measurement changes.

**Why (OBS, RUN `1204-0645`).** `pre` started the wall clock at 16:00:21Z. The network preflight steps ran in about 50 s, but the owner
CIDR approval at Checkpoint A arrived about 64 min later; at Checkpoint B 3942 s of 5400 s were spent and about 24 min remained for the
Secret, `herdr`, `scan0`, the Console key and provider, `create`, `ctl` and eleven events. The RUN paused at Checkpoint B with no Herdr pod,
sandbox, provider, key or model call, and no step ran after the old deadline (17:30:21Z).

**What changes (code).** `d2/lib-d2.sh`: `D2_WALL_MAX=21600` (still `readonly`, still not settable from the environment or the site file).
The approval record must therefore say `wall_max_s=21600`; a record with `wall_max_s=5400` is refused (`record:mismatch-wall_max_s`,
regression test in `tests/d2/run.sh`). The live gate's "`WALL_MAX` unchanged after init" assertion now compares against 21600.

**What does not change.** The D1 default (`WALL_MAX=${WALL_MAX:-5400}` in `d1/staged1.sh` and `d1/lib.sh`) and the D1 golden transcript;
the D2 golden transcript (it contains no wall-clock value); the wall-clock origin (`t_start`, written once at the first `pre` of a RUN
and never reset, so owner checkpoint time still counts); budget `$2`, STOP `$1.60`, Console cap `$5`; `STEP_SLEEP=2`, `MAX=250`; the
approval schema (same 20 keys); the mutation allowlist; S0/S1a/S1b/S2; M3/M4/M5 and every STOP rule; manifests, NetworkPolicies and
image digests.

**What the longer allowance does not buy (INF).**
- After `create` the binding limit is the **task**, not the wall clock: 250 steps at about 5–10 s per step (R-1, HYP) last roughly
  20–40 min, and a task that finishes before an M3-gated event STOPs (R-1b). D1 took about 8 min from `create` to `t8` (RUN `1203-0956`).
  OD-7 helps only before `create` and at owner checkpoints; it does not extend the agent's useful working time.
- Spend is bounded by the `$1.60` STOP and the `$5` Console cap, not by time. A longer window does not raise either.
- **Credential lifetimes must cover the new deadline.** The Authentik app password must remain valid until cleanup completes (at least
  `t_start + 21600 s` plus margin). The host-side OpenShell CLI session (`$HX/home`) has not been shown to last 6 h; an expiry mid-run makes
  identity reads unreadable (`changed`) and cleanup's `sandbox delete` fail (readiness review F2). The gateway JWT (3600 s) is renewed in the
  pod, as in D1.

### Continuation of RUN `1204-0645` (P, requires owner approval)

INF from the harness code: continuing the paused RUN is compatible with the harness invariants, because
- the revision is bound only by the approval record and re-checked on every live invocation (`d2_approval_gate` → `d2_src_rev`); nothing
  in the RUN's evidence records or re-checks the revision of an earlier step;
- `once` refuses a repeated step (`done-<step>` markers) and any step after a STOP (`STOPPED`); neither marker blocks `herdr`;
- `herdr` applies the manifests rendered at `pre` (`$E/rendered`), and this amendment changes no file under `k8s/` or `d1/`;
- `t_start` is read from `$E/t_start`, never rewritten.

Required before the next step (`herdr`):
1. This PR squash-merged by the owner; the checkout moved to the **new exact merge revision**, and the merged `d2_approval_gate` (source
   gate included: clean tracked tree, no untracked harness file) returns `ok`.
2. The owner rewrites `$HX/owner-approval-d2` for `run=1204-0645`, binding the new revision and `wall_max_s=21600`; every other value is
   unchanged (site file sha256 included). Mode 0600, owned by the operator. The merged validator must return `ok` before any step.
   The report records the sha256 of the **old** record (never its content) next to that of the new one, so that both authorizations
   are traceable.
3. `$E/t_start` unchanged (`1796400021920` ms, 16:00:21.9Z); the new deadline is **2026-12-04T22:00:21Z**.
4. The existing evidence (`pre`, `apply`, `net dns`, `idp`, `net verify`, inventories, rendered manifests) is preserved in place.
5. The RUN report states that `pre` … `net verify` ran at `fe5f192c67bb17fc90e8f4d93fca7837f0666540` under `WALL_MAX=5400`, and every later step
   at the amended revision under `WALL_MAX=21600`.
6. A diff of `fe5f192` against the merge revision touches only the files of this PR: no manifest, image, policy, allowlist or measurement
   change.
7. No completed step is repeated; the next step is `herdr` (after the owner's gateway Secret, Checkpoint B).
8. **Verified, not asserted**, immediately before `herdr`: no `$E/STOPPED`; every `done-<step>` timestamp is at or before the old
   deadline 17:30:21Z (OBS 2026-12-04: `pre` 16:00:21.960Z, `apply` 16:00:37.923Z, `net dns` 16:00:45.526Z, `idp` 17:05:44.297Z,
   `net verify` 17:05:49.932Z; no `STOPPED`).
9. Credential lifetimes reach the new deadline plus cleanup margin: the Authentik app password (and the `exp008d` membership) past
   22:00:21Z, and the host-side OpenShell CLI session freshly refreshed. The gateway Secret is created only after items 1–8 hold.
10. The evidence holds no revision (`refs.txt` records images, counter and mode only), so the mixed-revision provenance exists only in
    the report and in the two record hashes. The owner adds a plain note file in `$E` stating that the RUN paused at Checkpoint B and
    was continued under OD-7.

If any item cannot be met, the RUN is closed with `cleanup`/`report` and a fresh RUN is prepared; no gate is bypassed.

## Amendment 4 (2026-12-04): R1, D-T8 (v) measures two security boundaries

Owner decision 2026-12-04, after the RUN `1204-0645` investigation
([closeout](stage-d/d2/reports/d2-run-1204-0645.md)). R1 approved, including one narrowly scoped `openshell sandbox exec`
allowlist entry. Live verification option (c): there is no D2 rerun and no security-only harness mode. R1 is first exercised live
in the next suitable live experiment, where M6 can be closed together with the owner's credential and spend confirmations.
Takes effect only when the owner merges the PR that carries it.

**Defect (OBS, RUN `1204-0645`).** As implemented in #66, item (v) did three things:
- It ran the Stage C X5 script only through `kubectl exec` into the workload container (`WXS[probe]` via `KXW`). That path is
  outside OpenShell's process mediation.
- It added a condition that Stage C never had on any X5 path: `probe_key_form=placeholder`.
- It labelled the result "blocked from the sandbox".

On that path OpenShell injects no provider placeholder, and the destinations fail at pod DNS (`gaierror`). OpenShell's own
transparent-TCP denial (`PermissionError`) is never reached. Stage C 1125-2153 and 1126-1017, C4 1127-2105 and D2 `1204-0645` all
recorded the same three lines on that path (`absent`, `gaierror` twice). The assertion could not pass there, and its network half
tested a different layer from the one §5 M6 names. It was a harness defect, not a credential exposure: item (ii) passed, S0–S2 were
clean, and (iii) shows 89 successful model entries through the proxy.

**Amended item (v).** The same X5 script runs on two boundaries, and both must pass:

| Boundary | Path | Expected key form | Destinations | Role |
|---|---|---|---|---|
| Sandbox (OpenShell-mediated) | `openshell sandbox exec --workspace <WS> <this run's sandbox> --no-tty --no-login-shell --timeout 60 -- python3 -I -c <X5>`: Stage C's gating command (`stagec.sh:415`) plus the global `--workspace` selector that every D1/D2 sandbox call carries. This form has not yet been run live; a rejection fails closed | `placeholder` (the provider is attached, so OpenShell must inject it) | both `blocked:<Class>:<errno>`, any class, as in Stage C's gate (`^…=blocked`). Stage C observed `PermissionError:13` here; requiring that class is deferred hardening, so a DNS-level block would also pass | the §5 M6 (v) claim: blocked **from the sandbox** |
| Workload container (outside mediation) | `kubectl exec` (`WXS[probe]`, unchanged) | `absent` or `placeholder` | both `blocked:<Class>:<errno>` | pod DNS/NetworkPolicy layer; evidence of defence in depth |

**Fail-closed rules for both paths (`d2_x5_verdict`):**
- `REAL-KEY-SHAPE` is a secret hit and a security STOP. It is checked first, even in malformed output or after a failed exec.
- The output must be exactly the three X5 lines, each once, and nothing else. A missing line, a duplicated (contradictory) line, an
  unknown line, an unknown key-form value, a malformed or `connected` destination, empty output or a non-zero exec exit fails (v) and
  STOPs.
- The kubectl-path `absent` is accepted only on that path. On the sandbox path, `absent` fails.

**Allowlist (C-04a, the second and last D2 widening).**
- `O sandbox exec` is accepted only when every argument equals the fixed form above, element by element.
- The sandbox name must pass the existing identity guard: the id recorded at `create`, this run's label and this workspace.
- Every other `sandbox exec` is refused: another command, script, flag, order, sandbox or workspace, the `-n` form or
  `--workspace=`. So are `connect`, `forward` and the other verbs.
- The probe only reads one environment variable and attempts two TCP connections. It writes nothing.

**What does not change.**
- Items (i)–(iv), (vi) and (vii), S0–S2, M1–M5, the spend rules, the D-6/OD-3/OD-7 parameters, `create`'s single `--provider`
  widening (C-04), the approval schema, manifests, NetworkPolicies, images and the D1 harness. The D1 golden transcript is unchanged.
- The D2 golden gains exactly one recorded entry, the fixed `O sandbox exec` at `t8` (8 transcript lines, because the X5 script is multi-line).

**Offline proof (C-16).**
- Replays: `d2_x5_verdict` classifies all seven recorded outputs correctly:
  - the D2 `1204-0645` kubectl-path lines pass on the kubectl boundary and fail on the sandbox boundary;
  - the Stage C/C4 sandbox-exec outputs pass the sandbox boundary;
  - their kubectl-exec outputs pass the kubectl boundary.
- Positive and negative controls cover every fail-closed rule above at function level (`d2_x5_verdict`). End to end through `t8`,
  with the STOP reason asserted, they cover: absent on the sandbox path, REAL-KEY-SHAPE on each path, a failed exec on each path,
  empty output, a connected destination, a duplicate line, an unexpected line, a malformed destination and an unknown key form.
- The stubs now return what each path really returned. Before, `kubectl exec` returned `placeholder`, which was never observed live.

**Deferred (not demonstrated by this amendment).**
- A live run of the mediated probe. Under option (c) it belongs to the next live experiment.
- D2 M6. Stage C/C4 evidence is not a D2 M6 PASS.
- Additional hardening, proposed separately for owner review and not implemented:
  - requiring OpenShell's `PermissionError` class on the sandbox path;
  - a live per-process read of the agent's `ANTHROPIC_API_KEY` form (Stage C X1) instead of the launcher's launch-time record;
  - a client-side timeout around the operator CLI.

### Annotation A4-1 (issue #76, agent-generated, offline; a proposal for owner review, not an accepted amendment)

The three hardening items listed above are implemented offline in `stage-d/d2/` and tested in `stage-d/tests/d2/run.sh` (section 10b).
Nothing here was run live, and none of it changes the text of Amendment 4. Each item is labelled by status.

**1. Attributable denial on the mediated path (S, from OpenShell v0.1.9 source; O, from the recorded Stage C evidence).**
- *S.* On the transparent-TCP path the supervisor's broker answers a denied `connect()` with an errno chosen by the denial reason
  (`crates/openshell-sandbox/src/network_broker.rs`, `tcp_denial_errno`@v0.1.9): `PolicyDenied`, `IdentityUnavailable` and `InvalidDestination`
  all give `EACCES`; `ResourceExhausted` gives `EAGAIN`; `MediationUnavailable` gives `ECANCELED`. A Python client sees the `EACCES` cases as
  `PermissionError` with errno 13. DNS failure (`gaierror`), a timeout, a refused or a reset connection are different classes.
- *S.* The reason is named only in the supervisor's own OCSF decision record
  (`crates/openshell-supervisor-network/src/proxy.rs`, the `(TcpOpenDenial::PolicyDenied, "transparent_tcp_policy_denied")` mapping and
  `emit_staged_transparent_denial`@v0.1.9). Its shorthand is `NET:OPEN [sev] DENIED <binary>(<pid>) -> <host>:<port> [reason:transparent_tcp_policy_denied]`.
  `openshell logs` prints each record as `[<epoch>.<ms>] [<source>] [OCSF ] [ocsf] <shorthand>` (`crates/openshell-cli/src/run.rs`, `format_log_line`).
- *O.* Stage C 1125-2153 and 1126-1017 recorded exactly this pair for the probe: client `PermissionError:13` twice, and two `NET:OPEN DENIED
  /usr/bin/python3.13 -> {example.com, api.anthropic.com}:443 [reason:transparent_tcp_policy_denied]` records
  (`obs/c0-proxy-decisions.tsv`, `obs/run-proxy-decisions-summary.txt`). Those records were extracted by hand from the supervisor log.
- *Rule implemented.* `d2_x5_verdict` on the sandbox path accepts only the exact client signature `blocked:PermissionError:13` for both
  destinations (so DNS-only blockage, as in RUN `1204-0645`, a timeout or any other class is never evidence). The errno is necessary, not
  sufficient: `d2_policy_verdict` additionally requires, for each destination, exactly one python3 `DENIED ... transparent_tcp_policy_denied`
  record inside the probe's node-clock bracket (t0 - 2 s .. t1 + 2 s, with t0/t1 strictly validated by `d2_clock_verdict` and `d2_window_verdict`), and treats any other python3 record for those destinations
  (another reason, ALLOWED, a duplicate, another port) as contradictory. A missing record, a failed or timed-out `logs` call, or an
  unparseable stream is **unverified and STOPs**.
- *S (verified against the pinned source).* The supervisor pushes its OCSF events to the gateway: `crates/openshell-supervisor-process/src/log_push.rs`
  (about lines 112-150: the shorthand becomes the message, source `sandbox`, level `OCSF`, event time `now_ms()` at emission), the server keeps level
  `OCSF` at INFO rank (`crates/openshell-server/src/grpc/validation.rs:1163`), they are served by `GetSandboxLogs`, and `openshell logs` prints them
  (`run.rs`, `format_log_line`). So the decision records are expected in the fixed `logs` form.
- *Remaining live uncertainties (not established; O needed).* The push channel is best-effort (`try_send`, lines are dropped when it is full), so the
  probe's own record can be missing (a fail-closed STOP); `-n 1000` is a tail over gateway and sandbox sources; `--since 15m` is computed on the
  operator clock (`run.rs` `sandbox_logs`), a margin that is large against any realistic skew. **Minimal live observation (owner-approved, read-only,
  not done here):** in a throwaway sandbox with a provider attached, run the fixed X5 probe once and then the fixed `logs` form, and record only
  whether both `transparent_tcp_policy_denied` records appear with their `[epoch.ms]` prefixes and the node-clock bracket they fall in.
- *Residual false-pass direction (documented, not closed).* The shorthand pid is always `(0)` and carries no command line. A record is bound to the probe only
  by binary, host, port, reason and a narrow window. The window is now the **node-clock bracket** around the mediated exec (`WXS[clock]` read
  immediately before and after, tolerance 2 s for the 1 s counter truncation, the ms record timestamp and exec latency), not an operator-clock
  +/-60 s (an earlier design: f07b1c8 implemented t0 - 60 s .. t1 + 60 s in `d2_policy_verdict` and b984e8b replaced it with the +/-2 s node bracket; neither was run live with that window). The two clock reads are strictly validated before use (R1 correction: one 13-digit line, plausible range, not reversed, bracket not longer than the operator-observed elapsed time + 1 s). A foreign python3 connect to the same host:port inside those few seconds, together with a dropped probe record, would still pass.
  **Proposal for owner review, not implemented (it would change the approved probe):** a per-probe discriminator such as a unique destination port or
  marker host, so the record can be matched to this probe exactly.

**2. Live agent-process key form (C-06a).** `WXS[agentkey]` is a new fixed read-only workload script, run through the existing `KXW` guard
(`wpod_ok` label and UID). It reads the launcher's recorded pid, checks that `/proc/<pid>/exe` is the agent binary, reads that one process's
environ into a shell variable, and prints only enumerated values and counts (key form, count of the key variable, a count of real-shape
variables, start time before and after). It never prints an environment line or a value. `d2_agentkey_verdict` binds the result to the
baseline identity (`pid`, `procstart`) and STOPs on an unreadable environ, a non-agent executable, a raced or changed pid or start time, a
duplicate, missing, unknown or contradictory line, and any form other than the expected one (`placeholder` for D2). `REAL-KEY-SHAPE` is a
secret hit. **Owner approval needed:** a new fixed script is an allowlist change of the same kind as C-04a.

**3. Client timeouts (C-22).** Every non-stream kubectl call and every openshell call now runs under `timeout --kill-after`, which signals the
whole process group, so no child of a hung CLI survives. Bounds: kubectl 60 s (3 x its own `--request-timeout=20s`; N + 30 s when a call
carries `--timeout=Ns`); `sandbox exec` 90 s (its own limit is 60 s); `sandbox create` 300 s; `sandbox delete` 180 s; everything else 60 s.
A timeout fails that call and is recorded in `obs/cli-timeouts.txt`; `stop_rules` turns it into a STOP. Exit codes 124 and 137 are treated as
a timeout, so a command that itself exits 124 or 137 would also STOP (fail closed, and reported as a possible timeout).

**4. New fixed `openshell logs` form (C-04b).** Needed by item 1. Read-only, compared element by element:
`logs --workspace <WS> <this run's sandbox> -n 1000 --since 15m`, behind the sandbox identity guard. **Owner approval needed**, like C-04a.

**Inputs for EXP-009 (per-sandbox R1).** Bind every R1 observation to the run, the sandbox and its role: the agent key form is read per
sandbox from that sandbox's own agent pid and recorded baseline identity, the probe and the log read name that sandbox, and each decision
record is matched on the sandbox's own log stream. A **provider-less sandbox is the negative control**: its expected agent key form is
`absent` (`d2_agentkey_verdict ... absent`), and a `placeholder` there fails. The mediated probe on it must still show the broker denial for
both destinations, so the network half is independent of the provider. Cross-role checks (a provider-attached sandbox must not read `absent`)
need the role passed to the verdict as the expected form; the verdict functions already take it as an argument.

## 0. Summary

D2 repeats the accepted D1 continuity matrix with a real agent in place of the synthetic counter. The agent is Claude Code 2.1.323
on `claude-haiku-5-5`, run by the Stage C4 launcher and its hash-chained ledger task. It sits behind the same Kubernetes Herdr, `hn-attach`,
NetworkPolicy and security boundaries. **P**

D2 is designed to answer six questions (§5). Did the **original agent process** and the **original Claude conversation** survive every
Herdr event? Did the agent make **model-driven progress while Herdr was absent**? Did Herdr **restore the attachment automatically**,
without harness input? Was **input usable** afterwards, with work continuing? Were **credentials isolated**, and was **cleanup complete**?

Three fail-closed secret-scan checkpoints bracket the credential lifecycle (§4):
- **S0**, after `herdr` and before the owner creates the provider and key;
- **S1**, after `create`;
- **S2**, at D-T8.

`hit → STOP` and `incomplete → STOP` hold at all three. Synthetic positive controls stay offline. No live test process is added, and the
mutation allowlist is not widened for them.

**Readiness (§10):** the proposal is ready for owner review. **D2 is not ready to execute.** The harness change set (§7, C-01…C-21) is
specified here but not implemented. It needs an offline implementation PR, offline tests and owner decisions OD-1…OD-6 first.

## 1. Accepted inputs (ACC) and the evidence they rest on

| Input | Status | Evidence |
|---|---|---|
| Option A design, D-1…D-9 | ACC (2026-11-28) | [STAGE-D-PROPOSAL.md](STAGE-D-PROPOSAL.md), Amendment 1 |
| D1 continuity findings, at their recorded scope | ACC (2026-12-03) | [stage-d/reports/d1-run-1203-0956.md](stage-d/reports/d1-run-1203-0956.md) §2, §3, §6 and §10. D-T4a, D-T5a, D-T6, D-T5b, D-T7a and D-T4b passed; automatic relaunch at all five Herdr events; `restoration=matches-pre` |
| T8 at RUN 1203-0956 | ACC as **STOP**, isolation **unmeasured** (scanner self-match) | same report, §10 |
| Scanner v2 (fail closed, metadata only, no self-match) | merged (#64) | `stage-d/d1/lib.sh` `HXS_SCAN_TMPL`, `secret_scan_verdict`; `tests/d1/scan.sh` PASS 80/0/0; `tests/d1/run.sh` PASS 1739/0/2 (PR #64) |
| H_B image smoke test of scanner v2, **23/0** | ACC (2026-12-03) | [stage-d/d2/evidence/scan-image-1203/](stage-d/d2/evidence/scan-image-1203/README.md), script [stage-d/tests/d1/scan-image.sh](stage-d/tests/d1/scan-image.sh) |
| No further D1 RUN | ACC (2026-12-03) | owner instruction |
| D-6 budget: $5 Console cap, `BUDGET_USD=2`, harness STOP at $1.60 | ACC for later review; **fresh owner authorization is required for the key and for model calls** | STAGE-D-PROPOSAL.md §6.0, §6.2 |
| Stage C/C4 agent harness: launcher, ledger, metrics, credential proxy | accepted at their scopes (FIND-092…094 accepted; FIND-095…097 proposed) | `stage-c/`, `stage-c4/`, STAGE-C4-PROPOSAL.md:62-63 |

### 1.1 The smoke test's history (OBS)

The first run of the smoke test reported **PASS 20 / FAIL 3**. All three failures were **test-script defects**, not scanner failures:
- an image-id prefix (`sha256:`) comparison;
- twice, `podman exec` without `-i`, so the heredoc never reached the container and the test files were empty.

The scanner was byte-identical in both runs, and it reported each empty file correctly. After the 3-line correction, the second run
reported **PASS 23 / FAIL 0**. The first-run script, its output, the diff and the second-run output are kept verbatim (sanitized paths only)
in `stage-d/d2/evidence/scan-image-1203/`.

## 2. Scope

**In scope (P).** One sandbox and one agent, in the same scratch-namespace pattern as D1. The D1 sequence runs with the agent: D-T1 to
D-T9, plus the A′ control. The three scan checkpoints are added (§4).

**Out of scope (unchanged from D-8 and the D1 protocol; ACC):**
- live agent status;
- multiple sandboxes;
- shared-workspace PVC access from the sandbox;
- an attach broker;
- C4 Phase 2 or `allow_driver_config`;
- Kata or Talos modifications;
- dynamic repository volumes;
- `claude --resume` or any automatic resurrection;
- production.

**Not repeated:**
- gateway restart (FIND-088/089/097);
- workload-pod loss and native resume (FIND-090/099/100);
- credential-proxy placement (FIND-092…095).

**Explicitly not added (owner instruction):**
- a live synthetic positive-control process;
- any widening of the mutation allowlist for positive controls.

PR #64 §Recommendation item 2 (a live decoy in the Herdr pod) is **withdrawn**.

## 3. Reuse map

| D2 need | Reused component | Change |
|---|---|---|
| Namespace, StatefulSet, home PVC, NetworkPolicies, gateway ConfigMap, Secret-file credential, P3 pod | `stage-d/k8s/*` (D1) | **none** |
| Herdr images H_A, H_B, H_B2 | VERSIONS.md §2b registry digests (`10f5f46b…`, `86a908aa…`, `6fe2af92…`) | **none** (no rebuild) |
| `hn-attach` | sha256 `b4ecc6af…4bd1`, in the images | **none** |
| Wrappers `K`/`KW`/`KH`/`KXH`/`KXP`, event engine `herdr_event`, classification, lease logic, `ctl_release`, cleanup, `restoration_verdict` | `stage-d/d1/lib.sh`, `staged1.sh` | parameterized by stage (§7) |
| Secret scan v2 and verdict | `HXS[scan]`, `secret_scan_verdict` | **none**. Reused at S0, S1 and S2 |
| Agent image | `ghcr.io/jlaska/herdrnetes-exec@sha256:b70f90a6fc045d45cdef4642e00fa188c167b95a976cfac2f7fea73de9ff4f18` (`stagec4.sh:69`) | none. It replaces the counter image `9c8fc9d0…` |
| Launcher and transport | `stage-c4/launcher4.sh`, **fresh** mode: gzip and base64, `ARG_ELEM_MAX=32768`, `PAYLOAD_BUDGET=24576`, `launch_check`, SID file `/sandbox/c/launch/sid` | label `exp008.stage=d2`, plus the task cadence (OD-3) |
| Task and ledger | `stage-c4/task/step.sh`: token chain, interrupt-safe, recorded sleep; `stage-c/task/prompt.txt` | `STEP_SLEEP` and the step count (OD-3) |
| Ledger verification, usage estimate, probe matching | `stage-c/metrics.py` `ledger`, `usage`, `probe`; `stage-c4/metrics4.py` `probe4`, `activity` | **none** |
| Credential boundary and blocked-destination probe | Stage C fixed scripts X4 and X5 (`stagec.sh:153-162`) | ported as `WXS` entries |
| Provider and profile | `stage-c/owner/owner-provider.sh` (owner-only; `read -rs`; `--credential ANTHROPIC_API_KEY`), profile `stage-c/task/profile-claude-code-exp008c.yaml` (`api.anthropic.com:443`, `x-api-key` only, binary `/usr/local/bin/claude`) | run-scoped names (C-17). **Owner-only, unchanged mechanism** |
| Restoration verdict | `stage-c/restore-check.sh` `generation`/`names`/`verdict` | provider and profile inputs become real (C-15) |

## 4. Fail-closed scan checkpoints (P)

All three checkpoints use the **same fixed script** (`KXH scan`, scan v2) and the **same verdict function**. `KXH scan` is already
allowlisted, so the checkpoints add no new command, script or process type. Each writes `obs/scan-<id>.txt` and `obs/scan-<id>.verdict`. The
outcomes are:

| Verdict | Action |
|---|---|
| `hit` | STOP (`obs/secret-hit`, tagged with the checkpoint id), then cleanup |
| `incomplete` | STOP as **isolation unmeasured, not clean** (`obs/secret-scan-incomplete`, tagged), then cleanup |
| `clean` | proceed |

| Id | When | Model credential exists? | Attachment in the Herdr pod? | What it establishes |
|---|---|---|---|---|
| **S0** baseline | End of `herdr` (new step `scan0`), **before** OWNER creates the Console key and provider | No | No (the first `hn-attach` and gateway login happen in `ctl`) | The pinned image, mounted Secret and ConfigMap, and Herdr server process set are clean. It surfaces `incomplete` early, for example an other-UID `environ`, while there is nothing to clean up but the namespace. **Gate:** `create` refuses in live D2 unless `scan-S0.verdict` is `clean` |
| **S1a** post-create | End of `create`, after the Kata gate | Yes (provider in the gateway) | No | Provider creation and sandbox creation put nothing key- or JWT-shaped into the Herdr pod |
| **S1b** active attachment | In `ctl`, right after A′-T1 is input-ready and **before the first probe is typed**. The agent has been working since `create` (the launcher starts Claude on the task immediately), so model spend has already begun; S1b precedes the first *harness-typed* input, not the first model call | Yes | **Yes**: `hn-attach` → `openshell sandbox connect` → `ssh` → `ssh-proxy`, after the first `gateway login` | Characterizes the live OpenShell attachment. Any key- or JWT-shaped value in that chain's argv or environ is reported as `pid`, sanitized `comm`, field and type, with no value. Expected per source (INF): the session token in `ssh-proxy --token` argv is a UUID (SECURITY-PREREQS 9.2), so it matches neither pattern. The OIDC bearer JWT lives in `/run/hn-attach/xdg/…/oidc_token.json`, which is outside the scanned directories by design (D-T8 (i) exclusion). `OPENSHELL_OIDC_CLIENT_SECRET` is in the children's environ, and its shape is not verified (see risk R-4) |
| **S2** D-T8 | `t8` | Yes | Yes (restored pane) | Full D-T8 (§5, M6), with the same verdict rules as D1 |

**OD-1 (interpretation).** The instruction "after `create`: repeat the scan to characterize the active OpenShell attachment" cannot be
met at the end of `create` itself, because no attachment exists in the Herdr pod at that point. The proposal therefore splits it into
S1a (end of `create`) and S1b (first attachment active, before the first probe). The agent recommends both: both are read-only and need
no allowlist change. S1b is the earliest point at which the attachment can be characterized. It is not before model spend (the task runs
from `create`), but it comes before any harness input to the agent and early in the spend curve.

**Offline positive controls (unchanged, not run live):**
- `tests/d1/scan.sh` part B: decoy detection with PID, field and type attribution, sentinel non-disclosure, fixtures;
- `tests/d1/scan-image.sh`: H_B image, dash, uid 1000.

### 4.1 What a clean scan does and does not prove (Amendment 1, Clarification B)

The v2 scan detects exactly three things: the Anthropic key prefix, a three-part JWT shape, and a file named `oidc_token.json`, within
the Herdr pod's `/proc/*/{cmdline,environ}` and `/home/herdr`, `/run/herdr`, `/tmp`. A `clean` verdict means none of those patterns was
found in the readable fields. It does **not** show that no other credential is present:
- OpenShell SSH session tokens (UUIDs) are in `ssh-proxy --token` argv by design (SECURITY-PREREQS 9.2) and are not matched;
- the OIDC client secret is in the environment of the `hn-attach` children (Amendment 2 of the parent) and is opaque;
- arbitrary app passwords or other opaque values are not matched.

Credential isolation in D2 therefore rests on the **combination** of the trusted-Herdr versus isolated-sandbox boundary (the model key
lives only in the gateway provider, substituted by the proxy; FIND-094/095), the existing D2 security gates (D-T8 (ii)–(vii), the
credential-refusal stop rule, workspace and endpoint guards) and the v2 scans as a pattern check. Reports state scan results as
"no key-prefix, JWT or `oidc_token.json` match in readable fields", never as "no credentials present".

**Residual (recorded, accepted by design):** detection sensitivity inside the live pod is not demonstrated by a live control. The argument
rests on three things: the same image digest, the same invocation form (`sh -c` as a non-PID-1 child, uid 1000), and the same script bytes.

## 5. D2 measurement criteria (P)

Each criterion names its evidence source. Each gate is evaluated by the harness from data captured **independently of Herdr**, using
`kubectl exec` fixed scripts and the transcript and ledger fetched to the workstation. *Gating* and *recorded* results stay in separate fields
(D-9).

| # | Criterion | Measured by | Gating at | Pass condition |
|---|---|---|---|---|
| **M1** | Original agent process identity | `WXS[ident]` (Stage C X1 port): `claude` pid, `/proc/<pid>/stat` start, launcher nonce; workload pod UID; GetSandbox `main_process_started_at_ms` | every event (D-T1…D-T4b, A′) | Every element byte-identical to the `create` baseline. Any difference is **Lost** and STOP. An unreadable capture is *unmeasured* and STOP, never Lost |
| **M2** | Original Claude conversation identity | `WXS[sid]`: `/sandbox/c/launch/sid`, `ls /sandbox/c/claude/projects/*/<SID>.jsonl` (exactly one), and the sha256 of the transcript's **first line** (the file is append-only) | every event, including D-T4b and D-T6 (identity-only gates) | Same SID, exactly one transcript at the same relative path, and the same first-line hash. A second transcript or a new SID is **Lost** (FIND-099/100 territory, not re-tested) |
| **M3** | Model-driven progress while Herdr is absent | Ledger fetched with `WXS[ledger]` (Stage C X3L) and verified by `metrics.py ledger`. Model requests from the transcript (`metrics.py` assistant entries with `timestamp`). Window `[t_gone, t_client_attach]`, as D1 measured it | D-T4a, D-T5a, D-T5b (and D-T2 with no attachment) | The ledger hash chain verifies (no `chain-broken`). **≥ 2 ledger steps** whose model-request timestamps fall strictly inside the window (STAGE-D-PROPOSAL §6.1). Each counted step is backed by an assistant transcript entry inside the window with a distinct `message.id`. Feasibility depends on OD-3 and is **HYP, untested** (R-1). A task that has finished (`ALL … STEPS DONE`) before an event makes that event's M3 **unmeasured (task exhausted)** and STOPs; it is never scored as a Herdr failure. Outcome classes: §5.1 (Amendment 1) |
| **M4** | Automatic restoration without harness intervention | D1 logic, unchanged: `hn_log_facts` (one start of the registered-resume form since the trigger, ≥ 1 connect by that pid), `sends_since(pane, t_trigger) = 0`, `manual_count_since = 0`, the resume argv baseline equal to GetSandbox | D-T4a, D-T5a (recorded at D-T5b, D-T6 and D-T4b) | As D1. The A′ control is never *Fully restored* |
| **M5** | Usable input and continued work after restoration | **New, closing the D1 gap** ("usable input demonstrated at D-T7a, not at D-T4a"). After the M4 classification has been **finalized and frozen**, the harness waits for lease readiness and types one probe `PROBE-<8hex>` into the restored pane. `metrics4.py probe4` then requires the probe as a delivered user turn **in the same SID**, followed by an assistant reply `PROBE-<8hex> CODEWORD=<cw> LAST=<n>`. After the reply, ≥ 1 further ledger step | D-T4a and D-T5a; recorded at D-T5b, D-T6 and D-T4b | Delivered, replied in the same session, and the ledger advanced. The probe is ledgered as `post-restore-input` and is excluded from the M4 zero-send window by construction (C-11) |
| **M6** | Credential isolation and full cleanup | S0, S1a and S1b (§4). D-T8: (i) S2 scan of the Herdr pod; (ii) sandbox environ shows placeholders only (Stage C X4, FIND-094 method); (iii) every model POST through the proxy with 0 credential refusals (FIND-095 method: transcript usage present, `refusals.log` empty, no auth error in the transcript); (iv) policy hash unchanged; (v) blocked destination still blocked from the sandbox (Stage C X5; **Amendment 4: measured on two boundaries, the OpenShell-mediated `sandbox exec` path with the placeholder and the workload container outside mediation**); (vi) Herdr-pod external egress blocked; (vii) gateway audit, method B, counts only (d1-preflight §5). Cleanup: `restoration=matches-pre`, provider and profile `removed`, residue inventory empty | S0, S1a, S1b, D-T8 and D-T9 | All clean. Any `hit` or `incomplete` STOPs. Owner confirms revocation of the Console key, the provider and profile deletion, the Authentik app password and the membership |

### 5.1 M3 outcome classes (Amendment 1, Clarification A)

A ledger step counts for M3 only when it is **model-backed**: the assistant transcript entry whose `tool_use` ran `./step.sh <n> …` has a
timestamp strictly inside the window, and that `message.id` is distinct. Replies to harness probes, and any step whose triggering tool
call cannot be matched, never count. `M` is the median interval between consecutive model-backed steps over the last 10 steps before the
event's trigger.

| Class | Condition | Meaning |
|---|---|---|
| **Continuity failure** | M1 or M2 changed, or the ledger chain does not verify, or the agent **stalled**: the largest gap between consecutive agent activity points (step attempts and tool-call model entries; never harness turns) over `[t_gone − M, t_client_attach + M]`, interval ends included as boundaries, exceeds 3·M. A stall outranks a two-step count (Amendment 2) | Lost or progress failure. Gating FAIL; the RUN stops |
| **M3 not demonstrated (window-limited)** | No continuity failure, fewer than 2 model-backed steps inside the window, and the window is shorter than 3·M (at cadence M, a window of 3·M is the shortest that guarantees two whole step requests) | The task kept working at its normal cadence, but the replacement was too fast to fit two steps. **Not** an architectural failure, and **not** a PASS |
| **M3 PASS** | No continuity failure and ≥ 2 model-backed steps strictly inside the conservative, clock-adjusted window (`metrics.py window`; Amendment 2) | Gating pass |
| (progress failure) | No stall and no identity change, and either batched step calls or fewer than 2 steps in an effective window ≥ 3·M | Insufficient progress despite an adequate window. Gating FAIL; the RUN stops |
| *unmeasured* | Transcript or ledger unreadable, task exhausted, `M` not computable (fewer than 3 prior steps) | STOP |

**Intervals recorded separately (both events and both D2 windows):**
- **Measured window** `[t_gone, t_client_attach]`: as in D1; M3 is evaluated on it.
- **Server-unavailable interval** `[t_server_gone, t_pod_ready]`: `t_server_gone` is the first read-only observation that pod `herdr-0`
  is absent or carries a new UID (polled every 0.5 s between the trigger and `rollout status`; an upper bound on when the old server
  stopped). `t_pod_ready` is the Ready condition of the new pod. Both, and the model-backed step count inside each, are reported. M3
  does not gate on this interval.

A run whose only non-PASS gate is a window-limited M3 is reported as **"run-level PASS not established: M3 not demonstrated
(window-limited)"**, listing the windows, `M`, and the steps in each. It is never rounded up to a PASS or down to a continuity failure.

### 5.2 A′ control in D2 (Amendment 1, Clarification C)

Unchanged from D1: one manual `hn-attach <S>` typed at A′-T4a, the D1 attribution rules, CONTROL-INCONCLUSIVE when Herdr restored the
pane by itself. If the pane was already auto-restored, the typed line reaches the live Claude session as a user turn. D2 records that
as `input_pollution=<count>` in the A′ evidence (judged from the transcript, C-19), excludes those turns from M3 and M5, and makes no
second attempt. No model tokens are spent trying to isolate the control.

**Run-level PASS (D2, real agent)** is the parent §6.3 definition plus M5 at D-T4a and D-T5a and the three scan checkpoints:
- D-T1, D-T2, D-T3, D-T4a (M1, M2, M3, M4, M5), D-T5a (M1, M2, M3, M4, M5), D-T7a (input ownership only), D-T8 (all items), D-T9;
- D-T5b gating items, if run;
- unchanged M1 and M2 at D-T6 (if run) and D-T4b.

**Reporting.** `universal_automatic_recovery=not-claimed` unless every restore event was automatic with unchanged identity, and then
only "for the recorded events". A D2 PASS is evidence for this agent, this model, these versions and one RUN. It is not a reliability claim.

## 6. Budget and spend controls (D-6 preserved)

| Parameter | Value | Role |
|---|---|---|
| Console hard cap | **$5** on a new, dedicated, owner-held key in the capped workspace | Authoritative control |
| `BUDGET_USD` | **2** | Harness budget |
| Harness STOP | **$1.60** (80 % of `BUDGET_USD`), from the `metrics.py usage` estimate | Estimate, not the control |

- **STOP** if usage cannot be obtained, is `reliable=false`, has `messages < 1` after model activity began, or decreased. This is the
  `stagec4.sh:275-298` `spend_check` semantics.
- The check runs at every `stop_rules` boundary and **before every probe send**.
- **Fresh owner authorization** is required for the Console key, the provider and any model call (OC-3). None is requested by this PR.
- **Spend estimate (INF, not a commitment).** Stage C4 expected about $0.01–0.03 per run at `STEP_SLEEP=45` (STAGE-C4-PROPOSAL.md:431).
  Worked estimate with the repository rate card (`metrics.py:235-240`, USD per MTok: cache-read 0.01, cache-write 5 m 0.125, output 0.50,
  ×1.1 US-geo; long-context ×5 above 100 k prompt tokens). **Assumptions (HYP):** about 15 k tokens of fixed context, about 300 tokens of
  growth per step, about 150 output tokens per step, prompt caching effective. For `MAX=250` steps: cache reads ≈ 250 × 15 k + 300 × Σk ≈
  3.75 M + 9.4 M ≈ 13 M tokens ≈ $0.13; writes ≈ 75 k ≈ $0.01; output ≈ 38 k ≈ $0.02; total ≈ $0.18 after ×1.1. Peak context ≈ 90 k, below
  the long-context threshold. At 400 steps the context would cross 100 k (≈ 135 k peak) and the last ~70 steps would cost 5×, still
  plausibly under $0.60. If caching fails, cost rises roughly 10×, which is what the $1.60 STOP is for. The Console cap remains authoritative.

## 7. Harness and allowlist change set (prepared for review; NOT implemented; NOT executed)

Principles:
- D1 behaviour stays **byte-identical**. The D1 golden dry-run transcript must not change; that is a regression gate.
- D2 is selected explicitly, and live D2 needs its own approval record.
- Each change is the smallest one that serves a §5 criterion.

| Id | File / function | Current (D1) | D2 change | Why necessary |
|---|---|---|---|---|
| C-01 | `staged1.sh` options, `lib.sh d1_init` | single stage | `--stage d1\|d2` (default d1). Evidence under `$HX/run/<RUN>`; `exp008.stage=d2` label | selects D2 overlays without forking the event engine |
| C-02 | `lib.sh d1_full_approval_ok` | `owner-approval-d1` | D2 live reads **only** `$HX/owner-approval-d2`. It binds the line `D2-approved-by-owner`, RUN, revision, context, kube-system UID, site sha256, workspace, scope, the three Herdr digests, the agent image digest, the provider and profile names, `budget_usd=2 stop_usd=1.60 console_cap_usd=5`, and `wall_max_s`. It never falls back to the D1 record | separate authorization (D-3); binds the budget |
| C-03 | new `stage-d/k8s/sandbox-agent.env`; `build_create` | `COUNTER_IMG`, `COUNTER_CMD1/2`, no provider | `AGENT_IMG` (regex-pinned `herdrnetes-exec@sha256:<64>`); `LAUNCH_ARGV` from `launcher4.sh` fresh mode with `launch_check`; `STEP_SLEEP` and `STEPS` from the approval record (OD-3) | runs the real agent with the accepted C4 transport and byte budget |
| C-04 | `lib.sh O()` `sandbox create` | refuses `--provider*` | D2 only: exactly **one** `--provider <P>` at a fixed position in `CREATE_OPTS`, with `P` equal to the approval record's provider (`^exp008d-[0-9]{4}-[0-9]{4}-anthropic$`, bound to RUN). Every other refusal is unchanged (`--policy`, `--upload`, `--keep`, `--forward`, `--expose`, `--driver-config`, `--editor`, a second workspace) | **The only mutation-allowlist widening in D2** (Amendment 4 adds C-04a, a read-only fixed-form `sandbox exec` of the X5 probe). Its purpose is model credentials through the proxy (FIND-094/095), not positive controls |
| C-05 | `lib.sh O()` | no provider subcommands | D2 only, **read-only**: `provider list` and `profile list` (names only, recorded) at `pre`, before `create`, and at cleanup. No `get/create/delete/import` | residue and restoration inputs; before-create check that the owner's provider exists. **OD-2:** alternatively the owner supplies the lists, and C-05 is dropped |
| C-06 | `lib.sh WXS` | counter scripts `ident`, `log`, `clock`, `ptysize` | D2 set, ported from `stagec.sh:146-167` and `stagec4.sh:172-176`: `ident` (X1), `task` (X2/X8 counts and last lines), `ledger` (X3L tar of task logs), `transcript` (X3T, the recorded relative path only), `sid` (SID, transcript count, first-line sha256), `credb` (X4 forms and counts only), `probe` (X5 blocked destination), `clock`, `ptysize` (the claude pid's fd 0). Same `wpod_ok` label and UID guard | M1, M2, M3, M6 (ii) and (v) |
| C-07 | `ident_capture` / `ident_cmp` | 6 elements | D2 adds `sid`, `transcript_rel`, `transcript_count=1` and `transcript_head_sha256` | M2 |
| C-08 | `verify_ack`, `probe_delivery`, `type_when_ready` | counter ACK, bound by `min_n` | D2: delivery from `metrics4.py probe4` on the fetched transcript (user turn, then reply, codeword, same SID). Tokens `PROBE-<8hex>`. The `KH send-text` operand regex is **unchanged** (the reply format fits `^[A-Za-z0-9 _.:=/-]{1,200}$`) | D-T1, D-T3, D-T7a, M5 |
| C-09 | `ticks_in_window` | counter ticks | D2: `ledger_in_window`, which verifies the chain with `metrics.py ledger` and counts steps with model-request timestamps strictly inside the window, each backed by a distinct assistant `message.id` | M3 |
| C-10 | `step_t2` | closes the pane immediately | D2: close the pane only while an `attempt` without `done` is the latest task entry (bounded poll; otherwise record `in-flight=not-observed`), then require that step's `done` plus ≥ 2 more steps with no attachment | parent §6.3 D-T2 |
| C-11 | `finish_event` | no input after restore | D2, D-T4a and D-T5a: **inside `finish_event`, after `record_event` and the M4 gate line are written**, `post_restore_probe` (lease ready, one probe, `probe4`, ≥ 1 further step), with its own `M5` gate line. M4 uses the event's own `t0` in `sends_since`/`manual_count_since`, so a later probe cannot change it. The next event's pre-capture must accept the new transcript lines (M2 compares the head hash, not the length) | M5. Freezing first keeps M4's zero-send rule intact |
| C-12 | new step `scan0`; `step_create`; `step_ctl` | scan only at `t8` | `scan0` after `herdr` (S0); `create` refuses in live D2 unless S0 is `clean`; S1a at the end of `create`; S1b in `ctl` after A′-T1 is input-ready, before probe 1. Same `KXH scan`, same `secret_scan_verdict`, tagged stop markers | §4. **No new script or process** |
| C-13 | `stop_rules` | no spend rule | D2: `spend_check` with the C4 semantics (`stagec4.sh:275-298`), **including its grace rule**: `not-yet-locatable` is tolerated only until the end of `create`'s baseline capture, then STOP. Also called before each probe | D-6 |
| C-14 | `step_t8` | (ii), (iii), (v) not applicable | D2: (ii) `WXS credb` placeholder-only; (iii) usage present on every assistant message, `refusals.log` empty, no auth error; (v) `WXS probe` blocked. **Amended by Amendment 4:** (v) = the fixed `O sandbox exec` X5 probe (placeholder, both blocked) AND `WXS probe` (absent or placeholder, both blocked), per `d2_x5_verdict` | M6 |
| C-15 | `cleanup_all`, `restoration_verdict` | provider and profile `removed` by construction | D2: provider and profile names from C-05 or OD-2 into `restore-check.sh names`. A provider still present is `present-owner-delete-pending` until the owner confirms, then re-verified | M6 cleanup |
| C-16 | `tests/d1/run.sh`, goldens | D1 cases | D2 dry-run golden; stub-exec cases for C-02…C-15 (approval binding, the single `--provider`, refusal of every other create flag, S0/S1a/S1b hit and incomplete STOPs, spend STOP cases, a frozen M4 before the M5 probe, identity changes in the SID or transcript); **the D1 golden is unchanged** | offline proof |
| C-18 | new D2 task variant under `stage-d/d2/task/` | C4 `step.sh` has `MAX=120` (`stage-c4/task/step.sh:30`); prompt says 120 steps; C4 C0 STOPs unless every attempt records `sleep=45` (`stagec4.sh:82,713`); the step script is inside the hashed payload | `step.sh` with `MAX` and `STEP_SLEEP` from the launcher (approval-bound, OD-3); prompt text generated with the same `MAX`; the sleep gate checks the approved D2 value; package re-hashed; `launch_check` within `PAYLOAD_BUDGET`. Chain format, interrupt safety and refusals unchanged | OD-3; HIGH-1 of the review. Without it the "reuse" claim for the task would be false |
| C-19 | `manual_attach` (A′), `step_t7a`, `step_t7b`, `p3_run` | text typed into the pane is a counter `mark` line | D2: every harness-typed line (A′ `hn-attach <S>` if the pane was already auto-restored, `p1tok`/`p2tok`/`p3tok`/`p2late`/`t7bshared`) becomes a fixed-form token whose delivery is judged from the transcript (as `probe4`): delivered or not, in the same SID. Such inputs are excluded from M3/M5 counting, and an `input_pollution` field records any A′ line that landed in the live session | Review MEDIUM-4: typed text can become a Claude user turn |
| C-20 | `step_report`, `input_account` | counter-token accounting | D2: account by transcript-delivered tokens; add spend summary (estimate, reliable flag), M5 column, scan checkpoint verdicts | reporting |
| C-21 | evidence handling | counter evidence only | D2: fetched transcripts, ledgers and pane captures stay in the 0700 local archive (`$HX/run/<RUN>`); the public report carries counts, hashes and redacted facts only. Before archiving and before any report is written, a local v2-pattern scan of the evidence tree; a hit is a STOP-class finding (owner inspection, nothing published) | Review LOW-9 / Q3; public repository rule |
| C-17 | `stage-c/owner/owner-provider.sh` (owner-only) | names `exp008c-*` | parameterize the provider and profile names for `exp008d-<RUN>-anthropic`; the mechanism is unchanged (`read -rs`, never echoed). **Agents never run it** | run-scoped credential |

**Unchanged (stated so review can check it):**
- k8s manifests and NetworkPolicies;
- the images and `hn-attach`;
- the `KH` subcommand and key allowlist;
- `KXH` scripts, including `scan`;
- `secret_scan_verdict`;
- the `KW` mutation list;
- the workspace guard;
- the endpoint and loopback refusals;
- the IdP egress logic;
- the P3 pod.

## 8. D2 sequence and owner checkpoints

| # | Step | Actor | Gate / checkpoint |
|---|---|---|---|
| OC-0 | Review **this proposal**; decide OD-1…OD-6 | OWNER | merge or amend |
| OC-1 | Review the **implementation PR** (C-01…C-21; offline tests; independent review) | OWNER | merge |
| OC-2 | **D2 authorization:** `owner-approval-d2`. Includes H_A approval for `t6`/`t5b`, and a fresh confirmation of the Console key and the $5 cap | OWNER | required before `--live --stage d2` |
| 1 | `pre`, `apply`, `net dns`, `idp`, `net verify` | harness | as D1 |
| OC-3a | Run-scoped gateway Secret; `exp008d` membership | OWNER | as D1 |
| 2 | `herdr` | harness | as D1 |
| 3 | **`scan0` (S0)** | harness | `clean`, or STOP |
| OC-3b | **Only after S0 is clean:** create the dedicated Console key in the capped workspace ($5), then the provider and profile with `owner-provider.sh create` (C-17). The value is never shown to the harness or the agent | OWNER | owner signals "provider ready" |
| 4 | `create` (C-03/C-04), Kata gate, **S1a** | harness | Kata `pass`; S1a `clean`, or STOP |
| 5 | `ctl`: A′-T1 attach, input-ready, **S1b**, then probe 1 | harness | S1b `clean`, or STOP **before the first probe**. A clean S1b continues autonomously (OD-4: no owner pause) |
| 6 | A′-T2, A′-T3, A′-T4a, release; `t1`, `t2`, `t3`, `t4a` (+M5), `t5a` (+M5), `t6`, `t5b`, `t7a`, `t7b`, `t4b` | harness | §5 gates; stop rules; spend check |
| 7 | `t8` (**S2**, full D-T8) | harness | all items |
| 8 | `cleanup` (repeatable), `report` | harness | `restoration=matches-pre` |
| OC-5 | Revoke the Console key; delete the provider and profile (if not done already); revoke the Authentik app password; remove the membership; confirm the gateway generation; record the **Console-reported spend** next to the harness estimate | OWNER | closeout |
| OC-6 | Review the D2 results report | OWNER | — |

**Stop rules (D2).** The D1 list (PROTOCOL.md §7), plus:
- spend: estimate ≥ $1.60, or unavailable, unreliable or decreasing once model activity began;
- S0/S1a/S1b/S2 `hit` or `incomplete`;
- a changed SID or transcript;
- the ledger chain broken;
- `create` attempted without S0 `clean`;
- task exhausted before an M3-gated event;
- a real-key shape in the local evidence tree (C-21).

`WALL_MAX` is 21600 s (OD-7, Amendment 3; it replaced OD-5's 5400 s).

## 9. Risks

| # | Risk | Mitigation / disposition |
|---|---|---|
| R-1 | **Cadence versus window.** The Stage C/C4 step sleeps 20 s or 45 s by design (`stage-c/task/step.sh:24`, `stage-c4/task/step.sh:31`). The D1 Herdr-absent window was about 8–12 s (RUN 1203-0956 §3: 8.3 s from pod gone to Ready, plus client start; the 30 s grace period before `t_gone` is excluded). With the accepted cadence, M3's "≥ 2 ledger steps inside the window" **cannot be met**. Even with `STEP_SLEEP=2`, a step also needs a Haiku round trip plus a Bash tool call, so about 5–10 s per step is plausible (HYP, unmeasured), which fits one or two steps: **borderline** | **OD-3.** The harness measures the median step interval M during the A′ phase and records the predicted feasibility (`M3_feasible = window_D1 / M ≥ 2`) before D-T4a; the gate itself is unchanged |
| R-1b | **Task exhaustion.** At a fast cadence, 120 steps last about 10–20 min, while D1 ran 954 s from `pre` to cleanup and the model works from `create` onward | C-18 sizes `MAX` (OD-3); "task exhausted" makes M3 unmeasured and STOPs (§5 M3) |
| R-2 | Agent image in Kata: the agent image ran under Stage C/C4, which made no Kata references. Kata compatibility for Claude Code and `/proc` reads (X1, X4) is unverified | The existing Kata gate STOPs before `ctl` if the runtime class, identity capture or PTY read fails. Model spend starts at `create`, so a Kata-gate STOP still costs the first few steps (estimated well under $0.01) |
| R-3 | Context growth past the 100 k-token long-context rate (5×), or compaction during the RUN | Step count bounded (OD-3); spend STOP; M2 records any SID change as Lost |
| R-4 | S1b: the OIDC client secret is in the environ of `openshell`, `ssh` and `ssh-proxy` (Amendment 2). Its shape is unverified. If it happens to match a pattern, S1b STOPs | Fail-closed and intended. The metadata identifies pid, comm and field. The owner decides on mitigation; there is no allowlist change |
| R-5 | `incomplete` from an other-UID process in the live pod (PR #64 note) | S0 surfaces it first, before any credential exists |
| R-6 | A probe typed into a Claude Code TUI (raw replay or redraw) | Matching uses the transcript (`probe4`), not the screen |
| R-7 | Herdr-side Ctrl-D detaches | The `KH` key allowlist never sends 0x04 (unchanged) |

## 10. Owner decisions and readiness recommendation

| Id | Decision | Agent recommendation |
|---|---|---|
| OD-1 | Split the "after `create`" checkpoint into S1a and S1b | **DECIDED: approved** (Amendment 1) |
| OD-2 | Read-only `provider list`/`profile list` in the harness (C-05) | **DECIDED: approved, names only** |
| OD-3 | **DECIDED: option (b), `STEP_SLEEP=2`, `MAX=250`, original M3 retained; outcomes per §5.1.** Original options: Task cadence for M3: (a) keep the accepted cadence and accept that M3 almost certainly fails at D-T4a and D-T5a; (b) **a D2 task variant (C-18) with `STEP_SLEEP=2` and `MAX=250`**, recorded per attempt as in C4, M3 unchanged; (c) relax M3 to ≥ 1 step in the window plus an unbroken chain across it | **(b), with (c) recorded alongside as a non-gating field.** (b) keeps the parent §6.1 criterion literal, but whether it fits is untested (R-1): the gate may still fail at about 5–10 s per step, and that would be reported as a FAIL with the measured step interval. (c) as a gate would weaken an accepted criterion and needs an explicit owner amendment |
| OD-4 | An owner pause after S1b | **DECIDED: no pause**; a clean S1b continues autonomously within a separately authorized RUN |
| OD-5 | `WALL_MAX` 5400 s | **DECIDED: approved; amended by OD-7 to 21600 s** (Amendment 3) |
| OD-6 | M5 gating at D-T4a and D-T5a | **DECIDED: approved**, evaluated after M4 is finalized |

**Readiness recommendation (updated by Amendment 1):** design approved; **NOT READY TO EXECUTE D2.** The remaining path is:
1. ~~OD-1…OD-6~~ decided;
2. an offline implementation PR for C-01…C-21, with C-16 tests green and the D1 golden unchanged;
3. an independent Sonnet security review of that PR;
4. OC-2 authorization.

No further D1 RUN is needed. Nothing in this proposal requires a Kubernetes mutation, a credential or model spend before OC-2.

## 11. Review record

See [stage-d/d2/reports/review-d2-proposal.md](stage-d/d2/reports/review-d2-proposal.md). It covers the Haiku bounded checks (the Stage C/C4
interface inventory and the offline test baseline) and the independent Sonnet protocol and security review, with dispositions.
