# ADR-0001: Start with a trusted unified Herdr pod and immutable images

- **Status:** **Superseded in part by [ADR-0002](ADR-0002-openshell-owned-execution.md) (2026-12-12).** Originally: Accepted for the experimental baseline (not a final production decision).
- **Date:** 2026-11-15

> **Supersession note (2026-12-12, owner acceptance of ADR-0002).** The original text below is unchanged. ADR-0002 is the target MVP architecture.
>
> | ADR-0001 decision | Status now |
> | --- | --- |
> | 1. One Herdr instance with trusted local shells and agents | **Superseded in part.** One trusted Herdr instance stays. Agent processes no longer run in it; OpenShell owns them as sandbox main processes. Trusted in-pod shells and agents remain the EXP-001/EXP-002 baseline and a valid Herdr-resident use |
> | 2. Immutable OCI images, pinned Herdr and agent CLI versions | **Remains valid** (also for agent images and the Herdr image) |
> | 3. Durable Herdr/home/agent state, distinct from a shared workspace PVC | **Superseded in part.** Durable, distinct Herdr state stays. The shared workspace PVC no longer describes where agents work (per-sandbox PVCs plus Git push, ADR-0002 decision 5); it still applies to Herdr-resident use and Herdr's state volume |
> | 4. Accept agent interruption on Herdr pod replacement temporarily | **Superseded.** Herdr restart, upgrade and forced deletion no longer end agent processes (demonstrated at N=2, one RUN; see ADR-0002 Acceptance) |
> | 5. Optional integration services in separate pods; namespace choice deferred | **Remains valid** |
> | 6. Defer agent-runner, OpenShell/Kata, per-repository PVCs | **Superseded in part.** OpenShell/Kata is no longer deferred for agent execution. Agent-runner integration and dynamic per-repository PVCs (REQ-010) stay deferred |
>
> The Consequences below that still hold: shared trusted in-pod execution is not a security boundary, and agent resume and image rollback guarantees must be verified, not assumed. The Revisit trigger "uninterrupted execution becomes a near-term requirement" has been met.

## Context

We want a Kubernetes-native Herdr experience resilient to workstation restarts and GitOps upgrades. We ultimately want running agent processes to survive Herdr application updates, but attempting execution separation before observing native Herdr recovery adds unnecessary complexity.

## Decision

1. Run one Herdr instance with trusted local shells and agent processes for the initial experiments.
2. Build immutable OCI images with pinned Herdr and agent CLI versions. Do not depend on mutable tools installed into persistent volumes.
3. Keep Herdr/home/agent state durable and distinct from a **shared workspace PVC**.
4. Accept agent process interruption on Herdr pod replacement *temporarily*; test session and conversation recovery explicitly.
5. Deploy optional integration services in separate pods; defer namespace topology choice.
6. Defer agent-runner integration/refactoring, OpenShell/Kata, and dynamic per-repository PVCs.

## Consequences and risks

GitOps version changes are reproducible but still terminate in-pod PTYs. Agent resume, session-schema compatibility, and image rollback are not guaranteed; experiments must verify these. Shared trusted execution is not a security boundary. Process continuity requires a later independently managed execution model.

## Revisit

Revisit when experimental evidence contradicts restore assumptions, or when uninterrupted execution becomes a near-term requirement.
