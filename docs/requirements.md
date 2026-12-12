# Requirements

This is a **living requirements register**. Requirements are not implementation decisions.

**Status key:** Agreed = user-selected objective/constraint; Candidate = needs validation; Future = explicitly deferred; Agreed (MVP target) = adopted as a target of the accepted MVP architecture (ADR-0002, 2026-12-12), which is not a claim of full verification (evidence is stated in the row). Evidence classes used throughout: **DEMONSTRATED** (observed, with scope and a link), **DECIDED** (an accepted ADR or owner decision), **HYPOTHESIS / UNVALIDATED** (not observed).

**Architecture of record (2026-12-12):** [ADR-0002](decisions/ADR-0002-openshell-owned-execution.md) is **Accepted** as the target MVP architecture (OpenShell owns agent execution; Herdr is a disposable client). [ADR-0001](decisions/ADR-0001-trusted-mvp.md) is superseded in part: trusted in-pod execution is the experimental baseline, not the MVP target. Requirement statuses below are reconciled with that decision; none is claimed fully verified.

| ID | Status | Requirement |
| --- | --- | --- |
| REQ-001 | Agreed | One unified Herdr server manages multiple terminal workspaces and Git repositories. |
| REQ-002 | Agreed | Application images are immutable with pinned Herdr and agent CLI versions, deployed by Argo CD/GitOps. |
| REQ-003 | Agreed | Herdr session data, native agent history, and repository changes survive application image replacement. |
| REQ-004 | Agreed (scope clarified 2026-12-12; agent-added for owner review in this PR) | The Herdr-resident trusted baseline (ADR-0001, EXP-001/002/005) uses one shared repository/workspace PVC and separate persistent home/session state. **Under ADR-0002 the default for agent workspaces is a per-sandbox PVC with Git push for durability (ADR-0002 decision 5, DECIDED as the default; repository hydration UNVALIDATED);** the shared PVC and separate home/state remain for Herdr-resident use and Herdr's own state volume. The original wording is unchanged; only its scope is clarified. |
| REQ-005 | Agreed | Optional integration services use independent pods; same vs separate Kubernetes namespaces remains open. |
| REQ-006 | Candidate | Restore usable Herdr layouts, directories, and agent conversations after clean/forced restart, GitOps upgrade, rollback, pod deletion, and node maintenance. Exact guarantees are experimental. |
| REQ-007 | Candidate | Support remote Herdr client attachment and mobile browser access (e.g. Ovis) independent of a particular workstation. |
| REQ-008 | Candidate | Support Git access and commit signing without a YubiKey physically attached to the Herdr host. |
| REQ-009 | Agreed (MVP target) (ADR-0002, 2026-12-12; partially demonstrated; agent-reconciled for owner review in this PR). Was Future | Agent processes remain alive while Herdr itself upgrades/restarts, using independently managed execution lifecycles. DECIDED: OpenShell-owned sandboxes (ADR-0002). DEMONSTRATED: see EXP-009 notes below (n=1). UNVALIDATED: rollback, N>2, rates, gateway outage with Herdr. |
| REQ-010 | Future | Lazily provision and hydrate a PVC per repository without restarting the unified Herdr server. |
| REQ-011 | Agreed (MVP target) for the OpenShell/Kata sandbox (ADR-0002, 2026-12-12; partially demonstrated; agent-reconciled for owner review in this PR). Was Future | Support agent isolation via OpenShell and potentially Kata Containers. DECIDED: Kubernetes driver with a Kata RuntimeClass (ADR-0002 decision 1). DEMONSTRATED: R1 and M6 gates per sandbox at N=2, one RUN. UNVALIDATED: attach-only least privilege (REQ-014), the Talos `ptrace_scope` relaxation (REQ-013), node prerequisites beyond this cluster. |
| REQ-012 | Future | Recover safely from full-cluster shutdown/hibernation with backed-up persistent state. |
| REQ-013 | Future (proposed 2026-11-25, agent-added for owner review) | Run OpenShell sandboxes under Kata Containers and restore the Talos KSPP default `kernel.yama.ptrace_scope=2`, removing the node-wide `ptrace_scope=1` relaxation (`talos/<cluster>/patches/global/yama-ptrace.yaml`) only after validating OpenShell's task-memory operations in the Kata guest, other workloads' independence from the relaxation, and REQ-011; with an ordered migration and a GitOps rollback. See [EXP-008 Stage C README, section 9](../experiments/exp-008/stage-c/README.md#9-deferred-security-requirement-kata-containers-and-talos-ptrace-restoration-not-part-of-stage-c). |
| REQ-014 | Future (proposed 2026-12-05; owner-established for review, agent-added) | Least-privilege attachment and constrained inference: the identity a Herdr client uses to attach to agent sandboxes holds only attach authority for the sandboxes it serves (not sandbox create/delete/exec, policy or provider management), and agent inference access is constrained to approved endpoints through a mediated provider with no raw credential inside the sandbox. OpenShell v0.1.9 role `user`, which `CreateSshSession` needs, permits more than attach (source-read; see [ADR-0002](decisions/ADR-0002-openshell-owned-execution.md) and [#74](https://github.com/jlaska/herdrnetes/issues/74#issuecomment-7437920016)). No mechanism is chosen or tested; REQ-004 scope is clarified in its row. |

## EXP-009 evidence notes (observed)

Agent-generated, 2026-12-12; see the [EXP-009 final report](../experiments/exp-009/reports/final-report.md), accepted by the owner on 2026-12-12 together with FIND-105 to FIND-115 and the finding that single-RUN, N=2 evidence establishes architectural feasibility. One RUN (1211-1854), two sandboxes, workspace `exp008d`; not a rate.

- **REQ-009:** DEMONSTRATED (one RUN) that two concurrent OpenShell sandboxes under one Herdr were auto-reattached with no cross-wiring after a Herdr restart, a 0.9.4 to 0.9.5 upgrade and a forced pod deletion; input usable after restart and upgrade. M3 (progress across the outage) was demonstrated at the upgrade event only. UNVALIDATED: rollback, N>2, reliability rates.
- **REQ-011:** DEMONSTRATED (one RUN) that two Kata sandboxes plus Herdr ran together; the measured R1 and M6 security gates passed per sandbox.
- **REQ-010 (Future):** not exercised; per-repository PVCs (EXP-009-W1) need `allow_driver_config` and were not run. Deferred by the owner.
- **REQ-014 (Future, proposed):** the audit of the Herdr identity showed only `CreateSshSession`, `ForwardTcp` and `GetSandbox` calls in that RUN; the identity still holds role `user`. No least-privilege mechanism was tested. Not decided.
- **REQ-004:** scope clarified in the register row above. ADR-0001 is superseded in part by ADR-0002 (accepted 2026-12-12).

## MVP scope, later hardening and research

ADR-0002 (accepted 2026-12-12) is the architecture of record for REQ-001, REQ-002, REQ-003, REQ-009 and REQ-011: OpenShell-owned Kata sandboxes, Herdr attaching through `hn-attach`, per-sandbox default PVCs plus Git push. *Agent proposal for owner review:* how each requirement is realized in that architecture is not yet decided. In particular REQ-003 (repository changes survive) depends on repository hydration and Git push, which is UNVALIDATED, and sandbox deletion destroys its default PVC and any unpushed work.
Items that remain **requirements without a validated mechanism** (HYPOTHESIS / UNVALIDATED, in the roadmap rather than assumed):

| Area | Status | Requirement or gap |
| --- | --- | --- |
| Later hardening | Future | REQ-014 least-privilege attach and constrained inference; REQ-013 Kata plus restored `ptrace_scope`; credential-expiry and restoration-gate process rules for any live work (see experiment README) |
| Later capability | Future | REQ-010 per-repository PVCs (`allow_driver_config`, owner-gated); REQ-012 and EXP-007 hibernation and backup (#33); larger N, rollback with several sandboxes |
| Research / validation | Candidate | REQ-006 restore guarantees for the agent path beyond the cases measured; REQ-007 remote and mobile access; REQ-008 Git access and signing, including scoped credential delivery into a sandbox |
| **Proposed, no ID assigned (owner to decide)** | Proposed | (a) An operator path for creating and deleting sandboxes, because Herdr never does (ADR-0002 decision 1; the experiments used harness-driven operator steps). (b) Repository hydration into a sandbox plus a push-before-delete rule, because sandbox deletion deletes its default PVC (ADR-0002 failure domains). (c) Operating the gateway, Agent Sandbox controller and Kata RuntimeClass (upgrade, audit-log retention; the gateway's audit logs do not survive pod restarts). These follow from ADR-0002's Consequences; they are not agreed requirements. |

## Initial trusted baseline non-goals (annotated 2026-12-12 for ADR-0002)

- Transparent process live migration (still a non-goal under ADR-0002). Independent agent process continuity is no longer a non-goal: it is REQ-009, the ADR-0002 target.
- Strong agent-to-agent isolation inside one trusted container (the in-pod baseline; ADR-0002 addresses isolation per sandbox).
- Per-repository PVC dynamic mount orchestration (still deferred, REQ-010).
- Integrating or refactoring the separate `agent-runner` project before validation.

## Traceability and updates

Link findings (`FIND-###`) and architecture decisions (`ADR-####`) back to requirement IDs. Do not promote a candidate requirement or hypothesis to verified behavior without reproducible evidence.
