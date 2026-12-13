# Architecture

> **Status (2026-12-12):** the **target MVP architecture is [ADR-0002](decisions/ADR-0002-openshell-owned-execution.md), Accepted by the owner**: OpenShell owns agent execution, Herdr is a disposable client. It is accepted as the architecture to build toward, on single-RUN, N=2 evidence of feasibility. It is not a validated production design: the unvalidated items are listed below and in the ADR's Acceptance section. [ADR-0001](decisions/ADR-0001-trusted-mvp.md) (trusted in-pod execution) is superseded in part and survives as the experimental baseline.

Evidence classes used here: **DEMONSTRATED** (observed; scope and link given), **DECIDED** (accepted ADR or owner decision), **HYPOTHESIS / UNVALIDATED** (not observed).

## Target MVP architecture (DECIDED: ADR-0002)

```text
Herdr remote clients (native `herdr --remote`; transport per MVP-D1, none predetermined)
          |
   Herdr StatefulSet (1 replica, immutable pinned image)      <- disposable client
      |  panes run `hn-attach <sandbox> <start-time>`
      |  (registered with Herdr's resume interface; no plugin, fork or service)
      |
      +-- Herdr state PVC (session metadata, pane registrations)
      |
      v  OpenShell gateway identity (attach only by convention)
   OpenShell gateway  --- Agent Sandbox controller, Kubernetes driver, Kata RuntimeClass
      |                     providers hold the inference credential (placeholder in sandbox)
      +-- sandbox A: agent as canonical main process, immutable pinned image,
      |              default per-sandbox PVC at /sandbox (transcripts, repositories)
      +-- sandbox B: ...                     durability beyond the sandbox = Git push

Optional mobile/integration services: separate pods (namespace decision open)
GitOps: Argo CD drives Herdr image and declarative configuration changes
Operator path (REQ-015, REQ-018, REQ-020): a reusable platform CLI (outside experiments/) starts agents in one action
  (provision, hydrate, credential, launch, attach), lists, attaches, diagnoses and deletes them, refusing deletion of
  unpushed work; where the start action runs and with which identity is MVP-D2 (default: the user's client, operator identity)
```

Ownership (DECIDED, ADR-0002): OpenShell owns the process, the agent owns the conversation, Herdr owns a disposable attachment and the user interface, a provider owns the inference credential, each sandbox owns its workspace. Herdr never creates, stops or deletes sandboxes; this holds by convention, not enforcement (OpenShell v0.1.9 role `user`; REQ-014 is Future, proposed).

### What is demonstrated, decided and unvalidated

| Aspect | DEMONSTRATED (scope) | DECIDED | HYPOTHESIS / UNVALIDATED |
| --- | --- | --- | --- |
| Agent survives Herdr restart, upgrade, forced deletion | One sandbox, n=1 each (EXP-008 D1, D2); two sandboxes, one RUN, N=2, auto-reattach, no cross-wiring, input usable after restart and upgrade ([EXP-009 final report](../experiments/exp-009/reports/final-report.md), RUN 1211-1854) | ADR-0002 decisions 1, 3, 6, 7 | M3 progress across a short outage; Herdr rollback with several sandboxes; N>2; other workspaces; reliability rates |
| Sandbox isolation and credentials | R1 and M6 gates pass per sandbox, one RUN; model traffic via credential proxy (EXP-008 Stage C, EXP-009) | Kata plus OpenShell providers (decisions 1, 4) | Attach-only least privilege and constrained inference (REQ-014); opaque-secret detection; Kata plus Talos `ptrace_scope` (REQ-013) |
| Workspace | Per-sandbox PVC carried state (EXP-008 C4, D1, D2); deleted with the sandbox (observed at cleanup) | Per-sandbox PVC plus Git push is the default (decision 5) | Repository hydration, scoped Git credential and egress into a sandbox (EXP-004); per-repository external PVCs (REQ-010, `allow_driver_config`, owner-gated); backup |
| Failure and outage cases | Workload pod deletion fails closed (FIND-090); gateway graceful restart kept the process, with `sandbox connect` stand-ins (FIND-088, FIND-089 accepted at documented scopes; FIND-097 accepted at amended scope, owner 2026-11-26) | ADR-0002 failure-domain table | Herdr reattach after a gateway outage beyond `hn-attach`'s retry budget; Herdr state PVC loss; node loss; gateway OOM; hibernation (EXP-007) |
| Operations | Gateway audit counts for one RUN (Herdr identity: attach traffic only) | Operations take on gateway, controller, Kata RuntimeClass, provider credentials | Sandbox lifecycle tooling or controller; audit-log retention; gateway as single point of control |

## Lifecycle and data boundaries (target MVP)

| Boundary | Lifecycle |
| --- | --- |
| Herdr, agent and `hn-attach` executables, OS libraries, build tools | Immutable OCI images, pinned, replaced on GitOps update (ADR-0001 decision 2, still valid) |
| Declarative configuration | Versioned, applied with GitOps |
| Herdr session metadata (pane registrations, sandbox name and expected start time) | Herdr state PVC; must outlive Herdr pods |
| Agent processes and PTYs | Owned by OpenShell sandboxes; survive Herdr restart, upgrade and forced deletion (DEMONSTRATED, n=1); lost on workload pod deletion (fails closed) |
| Agent conversation, transcripts, repositories, uncommitted changes | The sandbox's default per-sandbox PVC; **deleted with the sandbox**: push before delete; durability beyond the sandbox is Git push |
| Inference and other credentials | OpenShell providers and the gateway proxy; never in images, public Git or the Herdr pod (the key value) |
| Herdr's gateway client credential | Held by Herdr (an accepted risk of the target MVP; REQ-014) |
| Cache contents | Rebuildable; persistent only if demonstrated useful |

## Trusted baseline (ADR-0001; superseded in part; experimental baseline)

One Herdr StatefulSet runs trusted shells and Claude/Codex agents in-pod, with persistent home/session state and a shared workspace PVC (Longhorn RWO may suffice; NFS CSI/RWX is a future option). This is the setup EXP-001 to EXP-005 measured: Herdr upgrades keep layout, cwd and conversation history, but terminate in-pod PTYs. It remains valid for Herdr-resident use and for Herdr's own state, and REQ-004 describes it. It is not the MVP target for agents. Use a single active Herdr writer.

## Recovery contracts

- DEMONSTRATED: continuity of the agent process and conversation across Herdr restart, upgrade and forced deletion with automatic reattach (EXP-008 D1/D2, EXP-009), distinct from restoring layout or transcript. Readiness of Herdr is not recovery of an agent session. Restart, forced restart, upgrade and rollback are distinct events.
- UNVALIDATED: Herdr rollback with several sandboxes; Herdr-only versus agent-image-only version change in the sandbox path; state schema migration across rollback; snapshot or backup before destructive changes.
- Not recoverable by design: workload pod deletion (fail closed; `claude --resume` after native stop/start recovered the conversation once with a human nudge, n=1: FIND-099, FIND-100, accepted at tested scope, owner 2026-11-27). Node loss and gateway OOM are untested.

## Scope: MVP, later hardening, research

- **MVP build (DECIDED):** ADR-0002 as above. Herdr reattaching OpenShell Kata sandboxes with default PVCs plus Git push.
- **Required for MVP completion (Definition of MVP done, owner 2026-12-12, including the MVP definition update; not yet built or validated), see [roadmap](roadmap.md):**
  - Native remote Herdr access over the simplest secure transport upstream Herdr supports, with no user-visible `kubectl`. No OpenSSH sidecar or Tailscale dependency is presumed, and the transport is decision MVP-D1 (REQ-007; #25, #140).
  - Transparent agent start: one action provisions the sandbox, hydrates the repository, delivers the scoped credential, launches the agent and attaches a pane (REQ-018; #143). Under ADR-0002 decision 1, Herdr itself does not provision. The entry point and identity are MVP-D2 (#141).
  - Multiple independently running agents per Herdr workspace (REQ-019; #144).
  - Scoped repository credentials and the end-to-end workflow: hydrate, commit, push, delete, recreate, recover in a fresh sandbox (REQ-008, REQ-016, REQ-003; #26, #112, #121).
  - Continuity across Herdr disconnects, restarts and upgrades; rollback recorded (REQ-009; #122, #25, #110).
  - Safe cleanup and diagnostics: deletion protection per the REQ-015 rule, no-leak delete, dry-run orphan sweep, `hn status` and `hn doctor` (REQ-015, REQ-020; #121, #118, #114).
  - Platform CLI as a reusable product component with no experiment-specific names, schemes, namespaces or harness imports (REQ-015; #121).
  - Deployment extensibility: environment values in overlays and components only; Helm distribution is post-MVP (REQ-021; #123, #147).
  - Gateway operations minimum: upgrade procedure and credential lifecycle (REQ-017; #123, #119). Standing audit and backup are hardening (#124).
- **Later hardening (Future):** attach-only credential or broker (REQ-014, Alternative F; first an offline source study), Kata plus `ptrace_scope` restoration (REQ-013), optional thin Herdr plugin for UX.
- **Later capability and research (post-MVP epic #146):** configurable Helm distribution (REQ-021), per-repository PVCs (REQ-010), hibernation and backup (EXP-007, REQ-012), N>2 scaling (#111), mobile and browser access (EXP-003), reconciler. Plugin-owned lifecycle and a Herdr fork are rejected (ADR-0002).

See [ADR-0002](decisions/ADR-0002-openshell-owned-execution.md), [ADR-0001](decisions/ADR-0001-trusted-mvp.md) and the [experiment index](experiments/README.md). Earlier EXP-006 observation of a tmux-held process surviving Herdr pod replacement (FIND-074, FIND-076) is the alternative-B precedent; EXP-008 Stage A (local Podman) found that both gateway restart modes replaced the process under that driver (FIND-083, FIND-084); the Kubernetes driver survived a graceful gateway restart (FIND-088, FIND-089).
