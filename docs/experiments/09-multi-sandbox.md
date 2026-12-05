# EXP-009: Two OpenShell sandboxes under one disposable Herdr (bounded proposal)

**Status:** **Proposed.** Agent-generated (Opus orchestrator) for owner review, 2026-12-04. **Nothing is authorized:** no
implementation, no live run, no cluster or gateway change, no credential. Builds on the proposed
[ADR-0002](../decisions/ADR-0002-openshell-owned-execution.md) and on [EXP-008](08-openshell-execution.md) Stage D2. Tracking:
a new issue, linked from [#39](https://github.com/jlaska/herdrnetes/issues/39), once the owner approves.

**Requirements:** REQ-001 and REQ-006, plus Future REQ-009, REQ-010 and REQ-011. Nothing is promoted by this proposal.

## 1. Why this, and why this small

**What is shown so far.** EXP-008 D1 and D2 showed **one** sandbox surviving every Herdr event, with Herdr reattaching
automatically (n=1 each).

**Two things are still missing before the integrated MVP can build on ADR-0002:**
- **Several agents at once.** Does one Herdr reattach more than one sandbox, each pane to the right one, without interference?
- **A security boundary we deferred.** D2 left the live R1 verification and M6 open. Owner option (c) folds them into the next
  live run instead of a standalone D2 rerun.

**Why bundle them.** Both need the same live setup: Herdr, a Kata sandbox with a provider, and the owner's credential checkpoints.
One run avoids a second round of owner credential work. The cost is a larger harness delta (§2 E1). OD-9b offers the unbundled
alternative.

**What it does not try to do.**
- **Per-repository workspace PVCs (REQ-010).** STAGE-C-PROPOSAL K10 records the only documented route: a pre-existing PVC mounted
  through `--driver-config-json`.
  - That needs the gateway setting `allow_driver_config = true` (default off) and an approval label on the PVC.
  - Turning it on changes gateway security policy.
  - EXP-009 therefore only **confirms the source-level details offline** (E0) and asks for an owner decision.
  - It keeps per-sandbox default PVCs, so **the integrated MVP's workspace question stays open after EXP-009.**
- **Also deferred:**
  - a lifecycle reconciler component;
  - automatic sandbox re-creation after workload loss;
  - hibernation (EXP-007);
  - more than two sandboxes;
  - multiple humans.

## 2. Stages

| Stage | What | Live? |
|---|---|---|
| **E0** | Offline confirmation of K10 from the OpenShell 0.1.9 Kubernetes-driver source (OD-9a): what `driver-config` may attach, the approval-label rule, and what else `allow_driver_config` exposes. Output: a short report and an owner decision on whether a later experiment may enable it | No |
| **E1** | Offline harness delta from the D2 harness (§2.1); regression: D1 and D2 goldens unchanged, plus a new E1 golden | No |
| **E2** | One bounded live RUN after owner approval, with the owner checkpoints as in D2 | Yes |

### 2.1 The E1 delta (larger than one parameter)

- **Two sandboxes in one RUN.** Each gets its own name, the recorded id at `create`, identity capture, ledger or counter log, and
  S1a/S1b/S2 scans.
- **A second `create` form.** S-B is created **without** `--provider`, which is D1's form.
- **R1 per sandbox (security change, OD-9c).** It needs:
  - an element-by-element `sandbox exec` allowlist and identity guard for each of the two recorded sandboxes;
  - the expected mediated key form bound per sandbox in the approval record (S-A `placeholder`, S-B `absent`).
  - Today `d2_x5_verdict` hard-codes `placeholder` on the sandbox path, and the allowlist binds one sandbox.
  - This is a **third** allowlist change after C-04 and C-04a, which Amendment 4 called the last. It needs explicit owner approval.
- **Two Herdr panes** with **distinct working directories**. Herdr de-duplicates panes with the same cwd that resume the same
  sandbox (STAGE-D-PROPOSAL, deduplication). Each pane has its own `hn-attach` registration.
- **Prerequisite check.** The X5 probe runs `python3 -I`. E1 verifies that the S-B counter image ships `python3`. If it does not,
  the S-B negative control is unrunnable and OD-9c must choose another negative control.

## 3. E2 design

### 3.1 Sandboxes

- **S-A, real agent.** The D2 agent image and task (Claude Code, Haiku 5.5), with a run-scoped provider. Same budget rules as D2:
  $2 budget, harness STOP at $1.60, Console cap $5.
- **S-B, counter.** The EXP-006/D1 counter image, with **no provider**. No model, and it is the negative control for credential
  injection. Its identity is pid, process start, nonce and the GetSandbox main-process start time; it has no conversation.
- Each sandbox keeps its own default PVC (FIND-099). No driver-config, no shared PVC.
- **Capacity stop.** If either sandbox is not Ready with the Kata gate passing within the D2 readiness bound, STOP before any
  event. Two Kata sandboxes plus Herdr have not run together on this cluster.

### 3.2 Events and order

Baseline Herdr image **H_A**, pinned as in D2 (VERSIONS.md §2b). Three events, each taking both panes at once:
1. **D-T4a** restart on H_A.
2. **D-T5b** upgrade H_A→H_B.
3. **D-T4b** forced deletion on H_B.

After each event, a **cross-wiring check**: each pane's post-event identity must match its own sandbox, never the other's.

**Recorded only:** per-pane input lease state (D2's D-T7a recorded a `contested` p2 lease), and the count and timing of concurrent
`CreateSshSession` calls at restore, from the gateway audit.

### 3.3 Security (R1 live verification and M6 closure)

- **D-T8 on both sandboxes** with the per-sandbox R1 checks (§2.1):
  - S-A: mediated `placeholder`, both destinations blocked on both boundaries.
  - S-B: mediated `absent`, both blocked. This is a live **negative control**: injection follows provider attachment.
- **The full M6:**
  - S0, S1a, S1b and S2 for both sandboxes;
  - D-T8 (i)–(vii), with the gateway audit captured from RUN start (`gw-before`);
  - D-T9 `restoration=matches-pre`;
  - the owner's credential and spend confirmations.
- **Owner-optional hardening (OD-9d):**
  - require OpenShell's `PermissionError` class on the mediated path;
  - a live per-process read of the agent's key form (Stage C X1);
  - a client-side timeout on the operator CLI.

## 4. Success criteria

| ID | Criterion | Gating |
|---|---|---|
| E-1 | M1 unchanged for both sandboxes at every event; M2 (conversation identity) unchanged for S-A | Yes |
| E-2 | M4 *Fully restored*, automatic, for **both** panes at D-T4a and D-T5b. At D-T4b it is recorded | Yes |
| E-3 | No cross-wiring: each pane's post-event identity matches its own sandbox | Yes (security) |
| E-4 | M5 usable input on S-A after D-T4a; a counter token delivered to S-B after D-T4a | Yes |
| E-5 | M3 on S-A at D-T4a and D-T5b, using D2's §5.1 classes (window-limited is not a failure and not a PASS) | Yes, with D2 classes |
| E-6 | R1 live: S-A `placeholder` and S-B `absent` on the mediated path; both blocked on both boundaries | Yes (security) |
| E-7 | M6 complete (§3.3) | Yes (security) |
| E-8 | Read-only captures after each event and after cleanup: gateway `sandbox list` versus the panes' registrations, consistent; empty after cleanup | Recorded |

A failure of E-3 or E-6 is a security STOP. Every other failure follows the D2 STOP rules. The STOP classes are kept as-is:
*window-limited*, *unmeasured* and *control-inconclusive* are not PASS, and they are not reclassified.

## 5. Dependencies

1. **ADR-0002 owner review.** The experiment can proceed with the ADR still Proposed, but the ADR decides whether the result is
   framed as validation of it.
2. **Merged:** the R1 remediation and the D2 closeout (EXP-008 Stage D2 Amendment 4; the draft PR on
   `agent/exp008-d2-r1-closeout`).
3. **Owner credentials:** the Authentik app password for the Herdr client, the Console key, and the provider/profile steps, as in D2.
4. **Cluster:** Kata capacity for two sandboxes plus Herdr (with the §3.1 capacity stop).
5. **E0** is independent and can run first.

## 6. Owner decisions

| ID | Decision |
|---|---|
| OD-9a | Approve the E0 offline confirmation (read-only source review) |
| OD-9b | Choose the scope: (i) **bundled**, as proposed: one real agent plus one counter, with R1/M6 closure in the same RUN; or (ii) **unbundled**: two counters only (no provider, no spend, no R1 change for S-A) for the multiplex question, plus a separate small R1/M6 live run |
| OD-9c | Approve the third allowlist change: per-sandbox `sandbox exec` binding and a per-sandbox expected mediated key form (§2.1), or choose another negative control |
| OD-9d | Include or defer the optional hardening items (§3.3) |
| OD-9e | Bounds: one RUN; spend as in D2; wall clock (proposed 4 h from `pre`, with owner checkpoints scheduled so owner waits do not consume it) |

## 7. Not in scope

- Enabling `allow_driver_config` or attaching any PVC.
- Shared workspace PVC changes.
- A reconciler component.
- Sandbox re-creation.
- Gateway upgrades or forced gateway loss.
- Node drain.
- Hibernation.
- Changes to Kata, Talos, GitOps or NetworkPolicy architecture.
