# EXP-009: Two OpenShell sandboxes under one disposable Herdr (bounded proposal; complete 2026-12-12)

**Status:** **Complete** (owner, 2026-12-12): the live phase is finished, the [final report](../../experiments/exp-009/reports/final-report.md) is accepted ([#106](https://github.com/jlaska/herdrnetes/pull/106)), and no further E2 RUN is planned. The design below was a proposal and is kept as written with dated amendments. Agent-generated for owner review, 2026-12-04 (finalizes the design for
[#73](https://github.com/jlaska/herdrnetes/issues/73), part of [#70](https://github.com/jlaska/herdrnetes/issues/70)).
**Owner decisions of 2026-12-05** ([#74 comment](https://github.com/jlaska/herdrnetes/issues/74#issuecomment-7437920016)) are **decisions for offline implementation** only (section 9);
the design stays a **proposal for live**. **Nothing live is authorized:** no live run, no cluster or gateway change, no credential, no
allowlist change in force. Offline implementation is tracked as E1 in [#79](https://github.com/jlaska/herdrnetes/issues/79).
Builds on [ADR-0002](../decisions/ADR-0002-openshell-owned-execution.md) (**Proposed** when this design was written; **Accepted** as the target MVP architecture by the owner on 2026-12-12) and on
[EXP-008](08-openshell-execution.md) Stage D2. Tracking: [#39](https://github.com/jlaska/herdrnetes/issues/39) and #70; a live issue is
opened only after the owner reviews E1 ([#79](https://github.com/jlaska/herdrnetes/issues/79)) and gives fresh live authorization.

**Results (2026-12-12, agent-generated; accepted by the owner 2026-12-12):** seven live E2 RUNs (1208-1500 to 1211-1854) ran under [#70](https://github.com/jlaska/herdrnetes/issues/70); none produced an overall PASS and six STOPped: five attributed to harness, environment or credential-lifecycle defects (FIND-107 to FIND-113), one (1209-1300, FIND-110) undetermined, none attributable to a product defect on the evidence (OBS).
RUN 1211-1854 completed every live step: two concurrent sandboxes were auto-reattached with no cross-wiring after restart, upgrade and forced deletion (M4/M5 PASS; security PASS); continuity NOT-DEMONSTRATED (M3 window-limited at D-T4a); restoration FAIL (original NOT-CLEAN, structural under carry-over; final-2 `matches-pre`); harness overall FAIL (label per FIND-115).
This is one RUN at N=2, not a rate. Not demonstrated: rollback, N>2, per-repo PVCs (EXP-009-W1), other workspaces. The owner accepted this single-RUN, N=2 evidence as sufficient to establish architectural feasibility and accepted ADR-0002 as the target MVP architecture (2026-12-12; see its Acceptance section). Findings are in section 11. Full record: [final report](../../experiments/exp-009/reports/final-report.md). Sections 2 to 9 below remain the proposal as written, with the dated amendments.

**Requirements:** REQ-001 and REQ-006, plus Future REQ-009, REQ-010 and REQ-011 (and proposed Future REQ-014 for the attach/inference context). Nothing is promoted by this proposal; REQ-004 is unchanged. *(At the time; superseded 2026-12-12 by ADR-0002 acceptance: REQ-009 and REQ-011 are now Agreed (MVP target) and REQ-004 scope is clarified, see the requirements register.)*
**Evidence labels:** ACC accepted, OBS observed (DEM in ADR-0002 and the research documents), SRC source-read, DOC upstream docs only, INF inference, HYP hypothesis, PROP proposal (P in ADR-0002). Everything in sections 2 to 7
is PROP unless labelled.

**Inputs:** the offline research for [workspace storage (#75)](../../experiments/exp-009/research/workspace-storage.md) and
[Herdr native integration (#77)](../../experiments/exp-009/research/herdr-integration.md); EXP-008 D2 as in
[PR #68](https://github.com/jlaska/herdrnetes/pull/68) **as hardened by [#76](https://github.com/jlaska/herdrnetes/issues/76)**
(called "#68+#76" below). The #76 details below were filled from its offline implementation (nothing run live); remaining open
items are in section 8. Since 2026-12-05 the R1 details also reflect the final corrections to #68 (strict clock validation, see 2.1 item 3).

**#76 sources:** `experiments/exp-008/stage-d/d2/lib-d2.sh` (`d2_x5_verdict`, `d2_policy_verdict`, `d2_clock_verdict`, `d2_window_verdict`, `d2_t8_extra`, `d2_agentkey_verdict`, `d2_tmo`,
`WXS[agentkey]`, `WXS[clock]`), `stage-d/d2/README.md`, `stage-d/d2/reports/impl-d2.md` (6.2, 6.4) and `STAGE-D2-PROPOSAL.md` annotation A4-1 (its separate live observation was replaced by the in-run plan, owner decision 4), as
carried on the #76 branch until merged. Names below were checked there.

## 1. Why this, and why this small

**Shown so far.** EXP-008 D1 and D2 showed **one** sandbox surviving every Herdr event with Herdr reattaching automatically (n=1 each).

**Still missing before the integrated MVP can build on ADR-0002:**
- **Several agents at once.** Does one Herdr reattach more than one sandbox, each pane to the right one, without interference?
- **A deferred security boundary.** D2 left live R1 verification and M6 open. Owner option (c) in the [D2 closeout](../../experiments/exp-008/stage-d/d2/reports/d2-run-1204-0645.md) (defer M6 to the next live experiment) folds them into this run.

**Why bundle (OD-9b).** Both need the same setup: Herdr, a Kata sandbox with a provider, the owner's credential checkpoints. One run
avoids a second round of owner credential work. The cost is a larger harness delta (section 2). The unbundled alternative stays in OD-9b.

**What it does not try to do.**
- **Per-repository workspace PVCs (REQ-010).** The offline study (#75, SRC at OpenShell 0.1.9) confirms the only route is a
  pre-existing, labelled PVC mounted through `--driver-config-json`, which needs the gateway-wide `allow_driver_config = true`.
  EXP-009 does **not** enable it. Consistent with proposed ADR-0002 decision 5 (P) *(at the time; superseded 2026-12-12 by ADR-0002 acceptance)*: the default per-sandbox PVC plus Git push is the
  proposed default for the integrated MVP; per-repository or externally owned PVCs and retention beyond the sandbox remain
  **open and deferred** (REQ-010), and EXP-009 does not validate repository workflows.
- **Deferred:** a lifecycle reconciler, sandbox re-creation, hibernation (EXP-007), more than two sandboxes, multiple humans, a Herdr
  plugin (#77: harness-launched panes only, no plugin on the critical path), repository hydration.

## 2. Stages

| Stage | What | Live? |
|---|---|---|
| **E0** | **Discharged by #75 (SRC) and the owner decision of 2026-12-05 (OD-9a):** `allow_driver_config` stays disabled; EXP-009-W1 is deferred. Unresolved read-only facts (live `workspace_mode`, `allowDriverConfig`, Kata handler) are recorded by the E2 preflight, not by a new stage | No |
| **E1** | Offline harness delta from the D2 harness (section 2.1), tracked in [#79](https://github.com/jlaska/herdrnetes/issues/79). Regression: D1 and D2 goldens unchanged, plus a new E1 golden and E1 stub-exec cases | No |
| **E2** | One bounded live RUN after separate owner approval, with the D2 owner checkpoints (section 7) | Yes |

### 2.1 Offline implementation changes needed (list only; none implemented here; implementation is E1, [#79](https://github.com/jlaska/herdrnetes/issues/79))

1. **Two-sandbox RUN state.** Per sandbox: own name, id recorded at `create`, identity capture (M1), ledger or counter log, S1a/S1b/S2
   scans, label/UID guard (`wpod_ok`). Every evidence record carries `run`, `sandbox` and `role` (`agent` or `counter`).
2. **Second `create` form (mutating allowlist widening, PROP, OD-9c).** Today `_d2_O_create` (`lib-d2.sh`) requires exactly one
   `--provider`, at a fixed position after `--from <agent image>`, and refuses a second create in the same run and any other name.
   - S-B's create is a **fixed second form**: `--from <counter image>`, **no** `--provider`, the exact recorded argv; the S0-clean
     and "already created" guards apply per sandbox. A second sandbox `delete` (identity-guarded, today bound to the one recorded
     name) is needed for cleanup.
   - S-A keeps exactly one `--provider` (C-04). Neither may carry any other create flag, and **no `--driver-config*` for either** (#75).
3. **Per-sandbox R1 (security change, OD-9c).**
   - `sandbox exec` allowlist generalized from one bound sandbox to exactly the two recorded sandboxes: the fixed form, element by
     element, with each sandbox name passing the identity guard (recorded id, this run's label, this workspace). Anything else is refused.
   - The approval record binds `{run, sandbox, role, expected_key_form}` per sandbox (S-A `placeholder`, S-B `absent`). `role` is
     checked against the sandbox, so S-B's `absent` cannot be accepted for S-A and S-A's `placeholder` cannot be accepted for S-B.
   - `d2_x5_verdict` takes the expected form as an argument bound to the approval record instead of hard-coding `placeholder`.
     **`absent` is accepted only for the sandbox whose record says role `counter` with no provider**; for provider-backed S-A it fails
     and STOPs exactly as today. No relaxation of any provider-backed check.
   - #76 hardening, each applied per sandbox (names from `lib-d2.sh`; offline only, **PROP** until merged and approved):
     - **Attributable denial.** The mediated probe passes a destination only on `blocked:PermissionError:13`; DNS, timeout or refused
       give `fail:<dest>-blocked-unattributed`. Because EACCES is also given for identity-unavailable and invalid-destination denials
       (SRC, OpenShell v0.1.9 `network_broker.rs tcp_denial_errno`), `d2_policy_verdict` also requires exactly one python3 record
       `NET:OPEN ... DENIED ... [reason:transparent_tcp_policy_denied]` per destination in that sandbox's `openshell logs`
       (`[sandbox] [OCSF ] [ocsf]`), with a **node-clock bracket**: `t0` and `t1` are read from the workload container's clock
       (`KXW clock`, i.e. `WXS[clock]`, `date +%s%3N`) immediately before and after the mediated exec, and a record counts only if its timestamp lies in
       [`t0` - 2 s, `t1` + 2 s] (`D2_WINDOW_TOL_S=2`). Any other python3 record for that destination (out-of-window, other reason,
       ALLOWED, duplicate) fails: this is the **D2 rule** (#68+#76). **E1 relaxes only the out-of-window case, and only** for a record
       inside an earlier recorded-and-passed window of the same sandbox (probe-window ledger, 3.5); everything else still fails. This
       slightly weakens the foreign-connect check inside earlier windows and falls under the owner-accepted residual risk below, for
       EXP-009 only. With `--since 15m` and events hours apart the ledger rule rarely fires; it matters mainly for back-to-back checks. The logs read is a new fixed allowlist entry **C-04b**: `openshell logs --workspace <WS> <sandbox> -n 1000
       --since 15m` (identity guard applies; any other form refused).
     - **Strict clock validation** (added in #68, 88eecc9; offline, not live-verified): each clock read must exit 0 and print exactly one
       13-digit millisecond epoch within a plausibility range (2026-01-01 to 2100-01-01); `t1 >= t0`; and `t1 - t0` no more than the
       operator-observed elapsed time spanning both reads plus 1 s. Failures STOP as `fail:policy-denial-window-` plus one of
       `clock-rc-<n>`, `clock-timeout`, `clock-empty`, `clock-multiline`, `clock-malformed`, `clock-implausible` (epoch out of range),
       `malformed`, `operator-clock-reversed`, `reversed`, `implausible` (bracket longer than operator elapsed + 1 s).
     - **Residual attribution risk (owner accepted 2026-12-05, #74 decision 2, option (a)).** The record's pid is `(0)`, so binding is by
       binary, host, reason and window only: a foreign python3 connect to the same destination inside the bracket, combined with a
       dropped probe record, would still pass. Accepted **for the controlled EXP-009 experiment only, not as a general security
       guarantee**. Log lag can cause a false `record-missing` STOP (no retry; reported as *unverified*, 3.5). See the FIND-110 amendment in 3.5: bounded log re-read.
       No recorded evidence yet that `openshell logs` delivers these records live: verified inside the run, not by a separate experiment (3.5).
     - **Live agent key form.** New fixed script `WXS[agentkey]` (allowlist **C-06a**, pod identity guard) and
       `d2_agentkey_verdict <file> <rc> <expected> <baseline>`: pid comes from the launcher's identity record, `/proc/<pid>/exe`
       must be the agent binary, process start is read before and after and must equal the baseline `procstart`, output is
       enumerated lines only, and only `ANTHROPIC_API_KEY` / key-shaped values are classified. Expected form is a per-sandbox
       argument: `placeholder` (provider-backed) or `absent` (provider-less). A raw key or JWT shape returns `secret` (security STOP).
       Other STOP reasons: `fail:agent-key-form-<f>-expected-<f>`, `agent-environ-unreadable`, `agent-environ-empty`, `agent-exe-*`,
       `agent-identity-changed`, `agent-raced`, `no-agent-pid`, `key-count-form-mismatch`. At D-T8 it is item (ii-b); STOP line
       `t8-agentkey-failed`.
     - **Client timeouts.** Every `kubectl`/`openshell` call runs under `/usr/bin/timeout --kill-after=5` (process group): kubectl
       60 s (N+30 s when the call has its own `--timeout=N`), `sandbox exec` 90 s (the probe's own 60 s plus connect and stream
       drain), `sandbox create` 300 s (the D1 readiness bound), `sandbox delete` 180 s, anything else 60 s. A timeout (rc 124/137) is
       logged to `obs/cli-timeouts.txt` and STOPs (`fail:cli-timeout`, "operator CLI call timed out"). Rationale: each bound sits
       above the call's own limit so the CLI's own error wins when it works. Owner decided 2026-12-05: any timeout STOPs the run, with no
       retries and no additional deadlines. A
       remote `sh -c` is not killed by the local kubectl kill.
   - **Offline changes specific to EXP-009:** `d2_agentkey_verdict` hard-codes the exe as `claude`. S-B's process is the counter, so
     the expected binary must become a per-role, approval-bound value, and S-B's baseline identity file must supply `pid` and
     `procstart` in the same form. `d2_policy_verdict`'s fixed destinations and `python3` binary must be confirmed for the S-B
     image. `agentkey` and `policy` run once per sandbox with that sandbox's own name, baseline and probe window (windows are not pooled).
     `WXS[agentkey]` also reads the fixed launcher record `/sandbox/c/launch/identity` (as `WXS[ident]` does), which the counter image
     may lack. A per-role script variant would be a further C-06a-type allowlist widening, beyond what #76 proposes.
   - S-B expects key form `absent`, and its mediated probe must **still** show attributable broker denial for both destinations;
     provider-less status never relaxes the denial requirement.
   - This is a **new allowlist widening** (after C-04 and C-04a) and needs explicit owner approval (OD-9c). It includes the second
     mutating `create` form and second `delete` of item 2, not only the read-only `exec` generalization. **Approved for offline
     implementation (owner, 2026-12-05, OD-9c, with C-04b and C-06a); not approved for live use** until the owner reviews the implemented E1.
4. **Two Herdr panes, harness-launched, distinct cwds.** `ReportedAgentResume::plan` (`agent_resume.rs:41`) de-duplicates on
   source, agent, cwd and argv (SRC, #77). Distinct cwd is belt-and-braces, because the two argv already differ; the check that matters
   is that no two registered argv are identical (cross-wiring, 3.4). Each pane has its own cwd and its own `hn-attach` registration. No plugin.
5. **Instrumentation** (read-only, section 3.4): per-pane registered resume argv and cwd from Herdr session state; sidebar status;
   gateway `CreateSshSession` audit counts; lease state; each sandbox's PVC name/owner/class and `workspace_mode`; and a per-pane
   **usable-input check** after D-T4a and D-T5b (3.4).
6. **Prerequisite check.** The X5 probe runs `python3 -I`. E1 ([#79](https://github.com/jlaska/herdrnetes/issues/79), offline, under
   review) resolved this **negatively from repo sources** (SRC): the EXP-006 counter image (`experiments/exp-006/exec-image/Containerfile`:
   trixie-slim plus tini, tmux, openssh-server, procps) installs no `python3`, so S-B's X5 probe cannot run. E1 fails closed: STOP before
   any sandbox with a provider is created. Not substituted silently. **OD-9f decided (owner, 2026-12-05): option (a)**, a minimal
   EXP-009 counter image variant adding `python3-minimal`. It is prepared and validated offline in
   [#81](https://github.com/jlaska/herdrnetes/pull/81), published as `exp009-counter-py1`
   (`sha256:1887e03a…a57c`), revalidated under the owner's path A after FIND-105 (run 47888419080), and pinned in E1 by
   [#80](https://github.com/jlaska/herdrnetes/pull/80) (section 9).
   - **E1 resolutions of choices the design left open.** The sandbox names, 5 s probe separation, counter executable binding,
     role-bound create and delete forms and the late duplicate-denial STOP were **owner-accepted on 2026-12-05**:
     - Create order: counter (S-B) first, so the python3, capacity and Kata checks STOP before the provider-backed S-A exists.
     - Distinct pane cwds are **recorded only**: there is no allowlisted way to set a pane cwd without typing `cd`.
     - Pane-to-sandbox binding is taken from each pane's `hn-attach` log (session panes are keyed by number).
     - The agent-to-counter token-crossing direction is weak via the counter log (it records only `mark` lines), so pane-render and
       `hn-attach` checks carry that direction.
     - R1 probes for the two sandboxes run sequentially with a 5 s separation (2 x 2 s tolerance + 1 s), so windows are disjoint.
     - Sandbox names `exp008d-<RUN>-{a,c}` (agent, counter; 19 characters) in workspace `exp008d` (originally `exp009e-<RUN>-{agent,counter}`, then `e9-<RUN>-{a,c}`; the pinned Herdr image's `hn-attach` accepts only `exp008d-` + `[a-z0-9-]{1,40}`, so `e9-` names failed live at attach, RUN 1208-2000, proposed FIND-109; the gateway refuses names over 19 characters, so the original names failed live at create-b, proposed FIND-107; the new names are a proposal pending owner re-acceptance). **OD-9g decided (owner, 2026-12-05):** reuse `exp008d`,
       subject to a clean baseline verification and completion of the outstanding D2 credential cleanup. The H_A baseline requires
       `h_a_approved=1`, as in D2.
7. **Per-sandbox verdict code**: aggregate PASS is computed from per-sandbox results and must not hide an individual failure or
   cross-wiring (each criterion below is evaluated twice, not once over a pooled value).
8. **Goldens and stubs:** E1 golden; stub cases for every new fail-closed rule, with the STOP reason asserted (section 3.5).
9. **R1-pre probe and probe-window ledger** (3.5), and **final restoration accounting** (section 6): both new offline changes in E1.

## 3. E2 design

### 3.1 Sandboxes and bounds (OD-9e)

- **S-A, model-backed agent.** D2 agent image and task (Claude Code, Haiku 5.5), run-scoped provider. **Budget $2, harness STOP at $1.60,
  Console cap $5** (unchanged, D-6; the Console cap is authoritative, the harness figure is an estimate).
- **S-B, deterministic counter.** EXP-006/D1 counter image, **no provider**, no model, no spend. Identity: pid, process start, nonce
  and GetSandbox main-process start time. It is the negative control for credential injection and has no conversation.
- **Exactly two sandboxes; exactly one model-backed agent.** A third sandbox or second provider is a STOP.
- Each sandbox keeps its default PVC (#75; no mount at or under `/sandbox`, which would replace it). The two PVCs are separate, so
  there is no RWO co-location constraint.
- **Bounds.** No new elapsed-time deadline is introduced. Retained as justified: per-step timeouts and poll/retry bounds with their
  existing technical rationale (readiness, `STEP_SLEEP`/`MAX` task sizing, CLI timeouts), spend STOP/cap, and the approved D2
  run-level safety control (OD-7) as-is; the owner retained it for the two-sandbox run (OD-9e, 2026-12-05).
- **Capacity stop.** If either sandbox is not Ready with the Kata gate passing within the D2 readiness bound, STOP before any event.
  Two Kata sandboxes plus Herdr have not run together on this cluster (P7 in #75: two Longhorn volumes).

### 3.2 Events: a justified bounded matrix

Baseline Herdr image **H_A** (Herdr 0.9.4) and upgrade image **H_B** (Herdr 0.9.5), pinned as in D1/D2 by the registry manifest digests in
[VERSIONS.md](../../experiments/exp-008/stage-d/VERSIONS.md) section 2b (tags are labels only); D-T5b is the 0.9.4 to 0.9.5 upgrade. Exactly three events, each acting on the Herdr pod and therefore on both panes at once (so per-pane results are
two observations per event, not two events):

| Event | Why it is in the matrix |
|---|---|
| **D-T4a** restart on H_A (clean) | the baseline reattachment of two panes |
| **D-T5b** upgrade H_A to H_B | image-upgrade path; resume registrations must survive a new binary. **Departs from D2:** D2 gated M4 and M5 at D-T4a and D-T5a (digest-only change) and only recorded D-T5b (M4 *Fully restored*; M5 not run; M3 passed at the 2-step minimum, 5.57 s). This design drops the digest-only D-T5a and gates the upgrade, because the upgrade is the event of interest for two panes. **Owner confirmed 2026-12-05:** both M4 (automatic reattachment) and M5 (usable input) are gating at D-T5b, for both sandboxes |
| **D-T4b** forced Herdr deletion on H_B | the worst case; recorded, not gating for M4 (D2 precedent); M5 is **not run** (untested), as in D2 |

Not added: rollback, per-sandbox single events, sandbox stop/start, gateway events. Each would multiply live spend or scope without
answering the multiplex question (justification only; owner may widen). Sandboxes are never deleted by the harness during events.

After each event: cross-wiring check (3.4) and per-sandbox assessment (section 4).

### 3.3 Controls

- **Positive controls (live):** S-A and S-B each pass M1 identity read before the first event; each pane's token delivery and
  progress is observed before any event (a baseline the later assessment compares against). Model usage present on S-A.
- **Negative controls (live):** S-B `absent` on the mediated path (injection follows provider attachment); both destinations blocked on
  both sandboxes. S-B receives **only** its own tokens; a token typed into pane A must never appear in S-B's counter log or the reverse.
- **Offline controls (E1):** replay of D2 `1204-0645` and Stage C/C4 fixtures; synthetic: `absent` on S-A (STOP), `placeholder` on
  S-B (STOP, role mismatch), sandbox name swapped between records, wrong `role`, REAL-KEY-SHAPE on each sandbox, unattributable
  denial (unverified, STOP), clock-read failure, reversed, implausible or over-long windows, overlapping probe windows, a record
  reused across windows, an unexplained out-of-window record, each ledger case (record inside an earlier passed window of the same
  sandbox ignored; same record in another sandbox's window not ignored), malformed/duplicate/unknown lines, exec failure and CLI timeout on each sandbox, swapped resume argv.

### 3.4 Instrumentation (all read-only, counts/classes only, no values)

- **Usable-input check after D-T4a and D-T5b (gating, per pane):** S-A types a probe into its pane and requires the strict reply in
  the same session; S-B receives its **own** counter token and it appears in its **own** counter log, never the other sandbox's token
  or log. Recorded at D-T4b only (M5 not run there).
- Per pane before and after **every** event: Herdr's registered resume argv and cwd (from session state), the attached sandbox name
  as seen by the pane's `hn-attach` chain, M1 identity of that sandbox. Cross-wiring = any pane whose post-event argv, cwd or
  attached identity matches the other sandbox, or any two panes with identical argv.
- Recorded only: Herdr sidebar status per pane (expected static `idle`; settles #77 HYP-5), input lease state per pane (D2 D-T7a
  recorded a `contested` lease), count and timing of concurrent `CreateSshSession` calls at restore (gateway audit), resume start
  condition with no client terminal size (#77 HYP-9), each sandbox's PVC name/owner reference/storage class and that each PVC
  disappears with its sandbox at cleanup, gateway `workspace_mode`/`allowDriverConfig`.
- Optional, recorded only, **not** gating (PROP, owner may decline): S-B writes a nonce file in its default PVC and re-reads it after
  each event (volume-content continuity; adds no component). I would not gate on it: it tests Longhorn, not Herdr.

### 3.5 Security (R1 live verification and M6 closure)

- **D-T8 on both sandboxes** with the per-sandbox R1 checks of 2.1:
  - S-A: mediated `placeholder`, both destinations `blocked:PermissionError:13` **and** one matching policy-denial log record each;
    workload-container boundary `absent` or `placeholder`, both blocked.
  - S-B: mediated `absent`, both blocked with the same attributable denial; workload-container boundary `absent`.
  - Live key-form read (ii-b) bound to process identity: S-A agent `placeholder`; S-B `absent`.
  - STOP names: `fail:<dest>-blocked-unattributed`, `fail:policy-denial-record-*` (missing, count, out-of-window, conflicting; classification in 3.5),
    `fail:policy-denial-logs-timeout` / `-rc-*`, `fail:policy-denial-window-unknown`, and the strict clock-validation names
    `fail:policy-denial-window-*` (exact set in 2.1 item 3; #68, offline), the `fail:agent-*` family above, `fail:agent-identity-unreadable`,
    `fail:baseline-identity-unreadable`, `fail:agent-real-shape-count-malformed`, `fail:agent-key-form-malformed`,
    `fail:no-agent-pid`, `fail:key-count-form-mismatch`, `fail:cli-timeout`, `secret`. **Role mismatch** has
    no #76 name (#76 is single-sandbox); an EXP-009 name is an offline change and is not defined here.
#### R1-pre and in-run log-delivery verification (PROP; to be implemented offline in E1 ([#79](https://github.com/jlaska/herdrnetes/issues/79)); not live-verified)

Owner decision 4 (2026-12-05): no separate live observation experiment. Whether `openshell logs` delivers the two denial records is
verified **inside** the authorized run:
- **R1-pre**, per sandbox, after that sandbox's S1b scan and **before the first event**: the same mediated probe and C-04b read as D-T8,
  fully gating. It verifies log delivery before any event spend.
- **D-T8 R1**, per sandbox (gating), as above.
- **Unverified versus failure (E1).** Exactly two results are classified *unverified (log delivery not shown)*: `fail:policy-denial-record-missing`
  (empty logs) and `fail:policy-denial-record-<dest>-count-0` with no conflicting or out-of-window record. Both STOP and are reported as
  unverified, not as a policy failure. Everything else (conflicting, duplicate count, unexplained out-of-window record) is a
  policy-attribution failure.
- **Isolation rules** so earlier probe records can neither invalidate nor falsely satisfy later checks: (1) each check counts only
  records inside its **own validated window**, placing a record by its own supervisor-stamped timestamp (SRC/INF from a `lib-d2.sh`
  comment, not OBS); a record arriving after the read is not counted (unverified), and if read later it falls in its own window, not the next;
  (2) windows of the same sandbox must not overlap, including the 2 s tolerance, else STOP;
  (3) a python3 record for a probe destination outside the current window is ignored only if it lies inside an earlier, **recorded and
  passed** probe window of the **same** sandbox (per-sandbox probe-window ledger, storing each validated `t0_s`, `t1_s` and the 2 s
  tolerance), otherwise it fails as unexplained; (4) a record can satisfy at most one window; (5) logs are read with the sandbox-bound
  C-04b form, so one sandbox's records should not be counted for the other. That the sandbox-bound read returns only that sandbox's
  records is **HYP/INF**, not evidenced. Mitigation: a **recorded-only** check at R1-pre and D-T8 that each sandbox's read contains no
  probe-shaped record inside the **other** sandbox's window(s), and running the two sandboxes' R1 probes **sequentially with disjoint windows**.
- **No retry on log lag** (owner kept the timeout STOP and added no deadlines): lag yields an *unverified* STOP, reported as such.
  **Amended (FIND-110, owner-approved 2026-12-09):** live RUN 1209-1300 STOPped at `r1pre` (counter: `fail:policy-denial-record-example.com-count-0`, probe blocked, no DENIED record in the one logs read; hypothesis: supervisor log delivery lags the probe, not confirmed). The probe still runs once and the clocks are read once; only the LOGS are re-read every 2 s for up to 10 s (`E1_R1_LOG_WAIT_S`, checked before each re-read, counted from the end of the first read; each read keeps its client timeout, so the worst case is 10 s plus one client timeout, and a timeout STOPs through the cli-timeouts rule) until every destination has a probe-shaped record in the window, then the verdict is computed once, unchanged, on the final read. A record still missing at the bound is an *unverified* STOP as before; the history above is not revised.
  **Amended (FIND-111, proposed; harness defect, offline fix, not live-verified):** live RUN 1210-1920 (original verdict STOP, kept) stopped at `t4a`'s pre-event cross-wiring check (`fail:crosswire-registrations-0`): the real Herdr `session.json` has two workspaces, a default one with a plain pane and the harness's `exp008d` workspace (`workspace create --label`, then `pane split`) with both registrations, while the harness read only `.workspaces[0]`. The E1 layer now collects registrations across all workspaces (stricter: a stray registration anywhere counts; both registrations must be in one workspace), uses an E1 overlay for the per-sandbox check (D1's function is unchanged), and treats an unfound registration as UNMEASURED instead of ignoring it. Second item, post-event read semantics: the post-event `session.json` read is repeated every 2 s for up to 10 s after the first read only while fewer than 2 registrations are visible (Herdr saves it debounced; a count of 2 or more is judged at once; the verdict is unchanged and computed once on the final read; `session_reads` and `session_wait_ms` are recorded). The re-read waits for a late save; it does not prove that a save happened (a stale pre-restart file already showing both registrations is judged as it is; recorded only: `session_post_same_as_pre`). Nothing was captured post-event live yet.
  **Amended (FIND-112, proposed; harness/environment race, offline fix, not live-verified):** live RUN 1211-0809 (original verdict STOP, kept) stopped at `create-a`: the S1a-agent in-pod scan found no match and every file check `ok`, but one process (comm `runc:[2:INIT]`, field `environ`) was unreadable, so the verdict was `incomplete` (fail-closed, as designed; security UNVERIFIED). Hypothesis, not proven: a kubelet exec probe of the Herdr pod had a `runc init` alive during the scan. The E1 layer now re-runs the full scan every 2 s for up to 10 s after the first scan, only while the sole defect is unreadable processes (no hit, `scan_complete 1`, every file check `ok`, a consistent unreadable count); a clean verdict still needs one complete scan that read every process, any hit in any scan is an immediate FAIL, any other incomplete reason keeps today's verdict, and the bound reached is the same `incomplete` STOP. It applies to S0, S1a, S1b and S2. Every scan is kept as evidence, with `scan_reads`, `scan_wait_ms` and the unreadable processes' comm recorded only. The D1 scan template and parser are unchanged. Residual risk: a process unreadable in an earlier scan that exited before the final scan was never measured.

- **Full M6:** S0, S1a, S1b, S2 for **both** sandboxes; D-T8 (i)-(vii) with the gateway audit from RUN start (`gw-before`) and
  per-sandbox policy hash; original restoration verdict recorded as-is (expected `INCOMPLETE pending-owner-delete`); `matches-pre` is judged in the final accounting after owner-only cleanup (section 6); provider and profile removed; residue inventory empty; and the owner's
  credential and spend confirmations. A hit or incomplete scan on either sandbox STOPs the RUN.
- A failure of any criterion marked "security" is a security STOP. Window-limited, unmeasured and control-inconclusive are never PASS
  and are not reclassified (D2 classes).

## 4. Success criteria, per sandbox

Every row is assessed **separately for S-A and S-B**. The class column applies to both unless a cell says otherwise.
**Gating** = fails or STOPs the run; **Recorded** = captured, not pass/fail; **Window-limited** = valid only if the window is long
enough, otherwise "not demonstrated" (not PASS, not FAIL); **Untested** = explicitly not covered.

| ID | Criterion | S-A (agent) | S-B (counter) | Class |
|---|---|---|---|---|
| E-1 | Stable process identity (M1): pid, start, nonce, pod UID, GetSandbox start time byte-identical to `create` baseline at every event | yes | yes | Gating |
| E-2 | Agent conversation identity (M2): same session id and transcript lineage | yes | n/a (no conversation) | Gating (S-A) |
| E-3 | Automatic correct reattachment (M4): each pane returns to *its own* sandbox with no operator action | D-T4a, D-T5b | D-T4a, D-T5b | Gating at D-T4a and D-T5b for both sandboxes; Recorded at D-T4b |
| E-4 | Usable input (M5): after D-T4a **and** D-T5b, S-A accepts a typed probe with the strict reply in the same session; S-B receives its own counter token in its own counter log (owner decision 8, 2026-12-05). D-T4b: M5 not run (untested), as in D2 | yes | yes | Gating at D-T4a and D-T5b for both sandboxes |
| E-5 | Progress while Herdr is absent: S-A model-backed steps (M3, D2 classes, hash-chained ledger, >=2 steps in window); S-B counter strictly increases with no gap or reset across the window | M3 at D-T4a, D-T5b | counter advance across the same windows | Window-limited for S-A (D2 3M rule); S-B Gating if the window holds >=2 ticks at the counter's cadence, else Window-limited |
| E-6 | No cross-wiring and input ownership: post-event argv/cwd/identity per pane matches its own sandbox; a token typed to one pane never reaches the other sandbox | yes | yes | Gating (security) |
| E-7 | Lease/input state per pane | recorded | recorded | Recorded |
| E-8 | Provider isolation: S-A sees placeholders only and every model POST succeeds through the proxy; S-B has no provider key, no injection, no model traffic | placeholders | `absent` | Gating (security) |
| E-9 | Hardened R1 per sandbox (2.1 item 3, 3.5) with attributable denial, at R1-pre and D-T8 | `placeholder` | `absent` (negative control) | Gating (security) |
| E-10 | Full M6 accounting per sandbox (3.5), spend within $1.60 STOP / $5 cap; restoration element satisfied only by the **final accounting** of `matches-pre` plus the owner's confirmations (section 6), the original verdict staying as recorded | yes | yes (no spend) | Gating (security) |
| E-11 | Sidebar status, `CreateSshSession` count/timing, PVC name/class/ownership, S-B nonce continuity (optional), registrations vs gateway `sandbox list` after each event and empty after cleanup | recorded | recorded | Recorded |
| E-12 | Rollback, per-sandbox single-sandbox events, sandbox stop/start, gateway events, N>2, per-repo PVC, plugin launch, replace-sandbox flows | not tested | not tested | Untested |

Rules: an individual sandbox's failure of a Gating row is not offset by the other's PASS; the report states results per sandbox
first. Owner correction of 2026-12-05: the report gives four separate verdicts.
- **Continuity:** M1–M5 and progress.
- **Security:** R1, cross-wiring, input ownership, M6 S0/S1a/S1b/S2 and D-T8.
- **Restoration:** the original write-once verdict plus the final accounting.
- **Overall.**

Verdicts use the words PASS, FAIL, UNVERIFIED, INCOMPLETE, NOT-DEMONSTRATED and PENDING-OWNER. The overall verdict is never an
unqualified PASS while M6 accounting or owner confirmations remain outstanding; it reads `PASS-PENDING-OWNER (outstanding: ...)`.
Log attribution that cannot be tied to exactly one sandbox is security **UNVERIFIED**, never window-limited progress. A run whose
only non-PASS is window-limited progress is not demonstrated.

## 5. Prerequisites and dependencies

1. **#68 as hardened by #76** merged (R1 attributable denial, strict clock validation, live key-form, CLI timeout), plus the D2 closeout (#72).
   EXP-009 live is blocked until both land and E1 ([#79](https://github.com/jlaska/herdrnetes/issues/79)) is reviewed.
2. **ADR-0002 owner review.** Live could proceed with the ADR Proposed; the ADR decided how the result is framed. *(Resolved 2026-12-12: ADR-0002 accepted.)*
3. **Owner credentials:** Authentik app password for the Herdr client, Console key, provider/profile steps, as in D2.
4. **Cluster:** Kata capacity for two sandboxes plus Herdr (3.1 capacity stop); a read-only capacity check that the gateway's default PVC size and free Longhorn capacity fit two sandboxes; any change to the gateway default is a new owner proposal (section 7), not part of this one.
5. **E0 closure** (owner records "not enabled"), independent and first.
6. S-B image has `python3`: **not met by the EXP-006 counter image**. Under OD-9f (a), it is met once the
   [#81](https://github.com/jlaska/herdrnetes/pull/81) variant has been published by the owner, has passed `validate.sh` against the
   published digest and is pinned in E1 by a reviewed commit. **Status (2026-12-07, agent record):** the variant is published, and its digest passed
   `validate.sh` 37/0/0 on Docker (revalidation run 47888419080, owner path A, after FIND-105) and under podman (agent gate). It is
   pinned in [#80](https://github.com/jlaska/herdrnetes/pull/80). The prerequisite is met when the owner merges #80. Publication run
   47838397641's DO NOT PIN verdict is preserved.

## 6. STOP and cleanup

- **STOP (all D2 rules retained):** secret hit or incomplete scan at S0/S1a/S1b/S2 on either sandbox; spend STOP at $1.60 or
  unreliable usage; capacity/Kata gate failure; identity Lost or unmeasured; cross-wiring; allowlist refusal; role/expected-key
  mismatch; unattributable or unverified R1 result (R1-pre or D-T8, including a failed clock bracket or overlapping probe windows); an unexplained policy-denial record; a failed or incorrect automatic reattachment (M4) or a failed usable-input check at D-T4a or D-T5b; a third sandbox or unexpected provider.
- A STOP writes its reason, then cleanup runs. Cleanup order (D2, extended by sandbox): sandboxes deleted first (each PVC goes with it,
  recorded), then provider and profile, then the original restoration verdict and residue inventory are recorded as-is (`matches-pre` is judged in the final accounting below); a provider
  still present is `present-owner-delete-pending` until the owner confirms. No unpushed-work concern: neither sandbox holds repository data.
- Owner confirms: Console key revoked, provider/profile deleted, Authentik app password and membership removed.
- **Final restoration accounting** (PROP; D2 overlay in #68, inherited by E1; owner correction 4, 2026-12-05):
  1. The first `cleanup` writes the **original** restoration verdict write-once. With the provider still present it is expected to be
     `restoration=INCOMPLETE pending-owner-delete`.
  2. After the owner confirms provider/profile deletion, the agent re-runs `cleanup` (it then finds nothing to delete) within the same
     run authorization. This produces a **separate** `restoration-final-<k>` record from a fresh inventory (`inv/final-<k>`), carrying
     the original verdict verbatim.
  3. The original verdict and post inventory are never re-run in place, overwritten or reclassified; the report shows both. E-10's
     restoration element is satisfied only by a final accounting of `matches-pre` plus the owner's confirmations.
  4. `obs/residue-original.txt` (sealed with the original verdict) is shown alongside the final accounting, so a final `matches-pre`
     cannot hide original residue.
  5. The cleanup re-run is a live CLI/kubectl sequence using only the already-approved read-only inventory forms and identity-guarded
     deletes (which find nothing). It must be explicitly covered by the live run authorization (the owner states it there) or get its own checkpoint (7).

## 7. Approval checkpoints (all owner; none granted)

1. **Done 2026-12-05 (offline only):** OD-9a..e decided as recorded in section 9. This does not authorize anything live.
2. **Still required:** live approval of the **implemented** allowlist (OD-9c, including the second mutating `create` form and second `delete`; plus C-04b and C-06a from #76), after reviewing the implemented and independently reviewed E1 ([#79](https://github.com/jlaska/herdrnetes/issues/79)). The 2026-12-05 approval covers offline implementation only.
3. **Still required:** fresh live authorization for the RUN: credentials, provider/profile creation, model spend within $2 / $1.60 / $5.
4. Per D2: checkpoints before `create`, before each event class as D2 scheduled them, and cleanup confirmation. The final-accounting cleanup re-run (section 6) must be covered explicitly in the run authorization or have its own checkpoint.
5. Any scope not in this document (more events, more sandboxes, `allow_driver_config`, EXP-009-W1, a thin Herdr plugin, a broker, external PVC experiments; the last three deferred by the owner) is a **new proposal** needing
   its own approval; it is not part of this one.

## 8. Remaining open items from #76

- Resolved from the #76 implementation: attribution marker, live key-form format and process binding, timeout values, STOP names.
- (a) Per-role expected binary for `agentkey` and a role-mismatch STOP name: **to be implemented offline in E1 ([#79](https://github.com/jlaska/herdrnetes/issues/79))**; not live-verified.
- (b) Whether `openshell logs` carries the denial records live: **in-run plan** (R1-pre, 3.5), no separate experiment (owner decision 4). PROP.
- (c) Whether any CLI timeout STOPs the run: **decided**, timeout STOPs, no retries, no new deadlines (owner, 2026-12-05).
- (d) Final merge status of #68+#76 and #69: still **pending owner merges**; references may move.

## 9. Owner decisions

Recorded 2026-12-05 on [#74](https://github.com/jlaska/herdrnetes/issues/74#issuecomment-7437920016) as **decisions for offline implementation**. They did not authorize any live operation, accept
ADR-0002 (Proposed at the time; accepted 2026-12-12), or change REQ-004. Live use still needs the owner's review of E1 ([#79](https://github.com/jlaska/herdrnetes/issues/79)),
live approval of the implemented allowlist, and fresh live authorization (section 7).

| ID | Decision |
|---|---|
| OD-9a | **Decided:** `allow_driver_config` stays disabled; default per-sandbox PVCs suffice for EXP-009. Durable repository retention beyond sandbox deletion **remains open** (REQ-010). EXP-009-W1 is **deferred** |
| OD-9b | **Bundled design retained** (not changed by the owner): one model-backed agent plus one provider-less counter, two independent sandboxes under one Herdr. Alternative (two counters plus a separate small R1/M6 run) not taken |
| OD-9c | **Approved for offline implementation**, including the narrowly scoped second-sandbox `create` (from the counter image without `--provider`, exact argv) and `delete` forms and per-role identity binding: allowlist for exactly the two recorded sandboxes, approval record binding `{run, sandbox, role, expected_key_form}`, `absent` accepted only for the provider-less counter. Live use needs approval of the implemented allowlist |
| OD-9d | **All hardened R1 checks gating**; C-04b and C-06a **approved for offline implementation**. Residual attribution risk accepted for EXP-009 only (2.1 item 3). Log delivery verified in-run (3.5) |
| OD-9e | **Caps unchanged** (two sandboxes, one model-backed agent, $2 budget, $1.60 STOP, $5 Console cap, three-event matrix of 3.2); OD-7 run-level control **retained**; timeout STOP retained; **no additional deadlines** |
| OD-9f | **Decided (owner, 2026-12-05): (a)**, a minimal EXP-009 counter image variant adding `python3-minimal`. The counter script and its behaviour are preserved, the existing immutable build and digest-pinning workflow is followed, and historical pins are unchanged. Prepared and validated locally in [#81](https://github.com/jlaska/herdrnetes/pull/81); published by the owner (run 47838397641, DO NOT PIN, FIND-105), revalidated under owner path A (run 47888419080, REVALIDATED) and pinned in [#80](https://github.com/jlaska/herdrnetes/pull/80) |
| OD-9g | **Decided (owner, 2026-12-05):** reuse workspace `exp008d`, subject to a clean baseline verification and completion of the outstanding D2 credential cleanup |

Also decided 2026-12-05: post-upgrade reattachment and usable input gating at D-T5b for both sandboxes (3.2, section 4); REQ-014 established as
Future (proposed), see [requirements](../requirements.md); thin Herdr plugin, broker implementation and external PVC experiments deferred.

Also decided in the owner's second instruction of 2026-12-05 (offline preparation, [#79](https://github.com/jlaska/herdrnetes/issues/79)):
- Accepted: sandbox names, the Herdr 0.9.4 -> 0.9.5 upgrade, role-bound create and delete forms, the late duplicate-denial STOP, the
  5 s probe separation and the counter executable binding.
- Existing spending and operational safety controls are retained.
- The proposed live authorization includes a separate read-only final accounting after owner cleanup.
- Corrections: separate continuity, security, restoration and overall verdicts (section 4 rules); ambiguous cross-sandbox log
  attribution is security UNVERIFIED.
- No live experiment, cluster mutation, credential action, provider operation or PR merge is authorized by this.

## 10. Not in scope

Enabling `allow_driver_config` or attaching any PVC; shared workspace PVC changes; a Herdr plugin; a reconciler; sandbox
re-creation; gateway upgrades or forced gateway loss; node drain; hibernation; Kata, Talos, GitOps or NetworkPolicy changes.

## 11. Findings (accepted by the owner, 2026-12-12)

Agent-generated from the [final report](../../experiments/exp-009/reports/final-report.md) section 5. **Owner decision, 2026-12-12:** FIND-105 to FIND-115 are accepted and recorded with the classifications below. None is an OpenShell or Herdr product defect on the evidence; FIND-110's cause is undetermined (HYP: supervisor log lag). Acceptance records the finding; it does not close an open issue or change a RUN verdict.

| FIND | Issue / PR | Classification | Observation and status (OBS = observed at run scope) | Requirements (mapping refined 2026-12-12 against REQ-015 to REQ-017) |
|---|---|---|---|---|
| FIND-105 | PRs [#82](https://github.com/jlaska/herdrnetes/pull/82), [#83](https://github.com/jlaska/herdrnetes/pull/83) | Validator defect (counter-image tooling) | Validator check E8 flagged Docker's per-container `/etc/mtab` on the pulled digest. Fixed; offline and CI only (revalidation 37/0/0). The first publication run's DO NOT PIN verdict stands | REQ-009 (harness tooling; REQ-015 applies to MVP tooling) |
| FIND-106 | PR [#85](https://github.com/jlaska/herdrnetes/pull/85) | Runbook defect | The B8 dry run shared the live evidence tree with `pre`. Fixed by an isolated B8 procedure; the unsafe form was never run | REQ-009 (harness runbook; REQ-015 applies to MVP tooling) |
| FIND-107 | PR [#86](https://github.com/jlaska/herdrnetes/pull/86) | Harness defect (stub fidelity) | Sandbox names of 25 and 23 characters exceeded the gateway limit of 19. Fixed; live-verified (OBS) | REQ-009; REQ-015 (the 19-character name limit constrains operator naming) |
| FIND-108 | PR #86 | Harness defect | A cleanup read of a never-written file printed a shell error. Fixed; not separately verified live | REQ-009 |
| FIND-109 | PR [#87](https://github.com/jlaska/herdrnetes/pull/87) | Harness defect (design assumption) | `hn-attach` accepts only `exp008d-` plus `[a-z0-9-]{1,40}`. Fixed; live-verified (OBS, attach passed in three RUNs) | REQ-009; REQ-015 (MVP `hn-attach` and CLI must not keep the experiment name rule) |
| FIND-110 | [#93](https://github.com/jlaska/herdrnetes/issues/93), PR [#89](https://github.com/jlaska/herdrnetes/pull/89) | Undetermined (HYP: supervisor log lag) | A single logs read lacked the counter's denial records at RUN 1209-1300. Bounded re-read added; first live use at 1211-1854 t8 (`log_reads=2`, one observation consistent with the HYP, not a rate). Issue #93 is closed (criteria met); FIND-110 is referenced by #107 | REQ-009 |
| FIND-111 | [#96](https://github.com/jlaska/herdrnetes/issues/96), PR [#99](https://github.com/jlaska/herdrnetes/pull/99) | Harness defect (stub fidelity) | Cross-wiring and resume checks read `.workspaces[0]`; the real `session.json` has a default and a named workspace. Fixed; live-verified at every event of 1211-1854 (OBS) | REQ-009 |
| FIND-112 | [#100](https://github.com/jlaska/herdrnetes/issues/100), PR [#101](https://github.com/jlaska/herdrnetes/pull/101) | Harness or environment race (HYP on cause) | An in-pod scan raced a transient `runc` init process. Bounded re-scan added; not exercised live | REQ-011; REQ-015 (operator verification step) |
| FIND-113 | [#102](https://github.com/jlaska/herdrnetes/issues/102) | Operational (credential lifecycle) | A carried app password expired between RUNs (`auth_failed` at attach). Resolved operationally; the process rule is **adopted** (owner, 2026-12-12; see the [experiment index](README.md)) | REQ-009; REQ-017 (gateway credential lifecycle, #119) |
| FIND-114 | [#103](https://github.com/jlaska/herdrnetes/issues/103), PR [#104](https://github.com/jlaska/herdrnetes/pull/104) | Harness defect (stub fidelity) | Final accounting misread the live `profile list` output. Fixed; live-verified by 1211-1854 final-2 `matches-pre` (OBS) | REQ-009; REQ-015 (operator accounting steps) |
| FIND-115 | [#105](https://github.com/jlaska/herdrnetes/issues/105) | Harness defect (reporting) | The report evaluated the OD-7 wall clock at report time and labelled a completed RUN `stopped: wall-clock-over-21600s`. **Open**; verdict unchanged | REQ-009 |

Lesson accepted with the findings: stub fidelity against live behaviour, not product behaviour, caused three of the six STOPs (names, `hn-attach` rule, `session.json` layout) and a fourth defect at final accounting (FIND-114).

**Owner decisions recorded 2026-12-12.** The single-RUN, N=2 evidence (RUN 1211-1854) establishes architectural feasibility; no further E2 RUN. Credential-expiry rule adopted (#102). Restoration gate redesign (per-RUN cleanup with expected carried resources versus final carry-chain restoration; all historical verdicts preserved) is tracked separately. ADR-0002 accepted as the target MVP architecture. EXP-008 ([#39](https://github.com/jlaska/herdrnetes/issues/39)) is closed as complete after the convergence PR merges, with its historical verdicts preserved; EXP-009 ([#70](https://github.com/jlaska/herdrnetes/issues/70)) likewise.
