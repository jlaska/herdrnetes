# Requirements

This is a **living requirements register**. Requirements are not implementation decisions.

**Status key:** Agreed = user-selected objective/constraint; Candidate = needs validation; Future = explicitly deferred.

| ID | Status | Requirement |
| --- | --- | --- |
| REQ-001 | Agreed | One unified Herdr server manages multiple terminal workspaces and Git repositories. |
| REQ-002 | Agreed | Application images are immutable with pinned Herdr and agent CLI versions, deployed by Argo CD/GitOps. |
| REQ-003 | Agreed | Herdr session data, native agent history, and repository changes survive application image replacement. |
| REQ-004 | Agreed | Initial trusted implementation uses one shared repository/workspace PVC and separate persistent home/session state. |
| REQ-005 | Agreed | Optional integration services use independent pods; same vs separate Kubernetes namespaces remains open. |
| REQ-006 | Candidate | Restore usable Herdr layouts, directories, and agent conversations after clean/forced restart, GitOps upgrade, rollback, pod deletion, and node maintenance. Exact guarantees are experimental. |
| REQ-007 | Candidate | Support remote Herdr client attachment and mobile browser access (e.g. Ovis) independent of a particular workstation. |
| REQ-008 | Candidate | Support Git access and commit signing without a YubiKey physically attached to the Herdr host. |
| REQ-009 | Future | Agent processes remain alive while Herdr itself upgrades/restarts, using independently managed execution lifecycles. |
| REQ-010 | Future | Lazily provision and hydrate a PVC per repository without restarting the unified Herdr server. |
| REQ-011 | Future | Support agent isolation via OpenShell and potentially Kata Containers. |
| REQ-012 | Future | Recover safely from full-cluster shutdown/hibernation with backed-up persistent state. |
| REQ-013 | Future (proposed 2026-11-25, agent-added for owner review) | Run OpenShell sandboxes under Kata Containers and restore the Talos KSPP default `kernel.yama.ptrace_scope=2`, removing the node-wide `ptrace_scope=1` relaxation (`talos/<cluster>/patches/global/yama-ptrace.yaml`) only after validating OpenShell's task-memory operations in the Kata guest, other workloads' independence from the relaxation, and REQ-011; with an ordered migration and a GitOps rollback. See [EXP-008 Stage C README, section 9](../experiments/exp-008/stage-c/README.md#9-deferred-security-requirement-kata-containers-and-talos-ptrace-restoration-not-part-of-stage-c). |
| REQ-014 | Future (proposed 2026-12-05; owner-established for review, agent-added) | Least-privilege attachment and constrained inference: the identity a Herdr client uses to attach to agent sandboxes holds only attach authority for the sandboxes it serves (not sandbox create/delete/exec, policy or provider management), and agent inference access is constrained to approved endpoints through a mediated provider with no raw credential inside the sandbox. OpenShell v0.1.9 role `user`, which `CreateSshSession` needs, permits more than attach (source-read; see [ADR-0002](decisions/ADR-0002-openshell-owned-execution.md) and [#74](https://github.com/jlaska/herdrnetes/issues/74#issuecomment-7437920016)). No mechanism is chosen or tested; REQ-004 is unchanged. |

## EXP-009 evidence notes (observed; no requirement status changed)

Agent-generated, 2026-12-12; see the [EXP-009 final report](../experiments/exp-009/reports/final-report.md). One RUN (1211-1854), two sandboxes, workspace `exp008d`; not a rate. The owner decides any status change.

- **REQ-009 (Future):** observed that two concurrent OpenShell sandboxes under one Herdr were auto-reattached with no cross-wiring after a Herdr restart, a 0.9.4 to 0.9.5 upgrade and a forced pod deletion; input usable after restart and upgrade. M3 (progress across the outage) was demonstrated at the upgrade event only; rollback, N>2 and rates are not demonstrated.
- **REQ-011 (Future):** observed two Kata sandboxes plus Herdr running together; the measured R1 and M6 security gates passed per sandbox in that RUN.
- **REQ-010 (Future):** not exercised; per-repository PVCs (EXP-009-W1) need `allow_driver_config` and were not run.
- **REQ-014 (Future, proposed):** the audit of the Herdr identity showed only `CreateSshSession`, `ForwardTcp` and `GetSandbox` calls in that RUN; the identity still holds role `user`. No least-privilege mechanism was tested.
- **REQ-004 is unchanged**, as is ADR-0001's trusted MVP; ADR-0002 remains Proposed.

## Initial trusted MVP non-goals

- Transparent process live migration or independent agent process continuity.
- Strong agent-to-agent isolation inside one trusted container.
- Per-repository PVC dynamic mount orchestration.
- Integrating or refactoring the separate `agent-runner` project before validation.

## Traceability and updates

Link findings (`FIND-###`) and architecture decisions (`ADR-####`) back to requirement IDs. Do not promote a candidate requirement or hypothesis to verified behavior without reproducible evidence.
