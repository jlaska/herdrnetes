# ADR-0002: OpenShell-owned agent execution with Herdr as a disposable client

- **Status:** **Proposed**, not accepted. Agent-generated (Opus orchestrator) for owner review, 2026-12-04. It does not change
  [ADR-0001](ADR-0001-trusted-mvp.md), any requirement, or any experiment status until the owner accepts it.
- **Date:** 2026-12-04
- **Evidence:** [EXP-006](../experiments/06-isolated-execution.md), [EXP-008](../experiments/08-openshell-execution.md) Stages A–D2;
  tracking [#39](https://github.com/jlaska/herdrnetes/issues/39), epic [#1](https://github.com/jlaska/herdrnetes/issues/1).
- **Relationship to ADR-0001:** if accepted, it would supersede ADR-0001 decision 4 (accept agent interruption on Herdr pod
  replacement) and part of decision 6 (defer OpenShell/Kata) for agent execution. Decision 3 (the shared workspace PVC) would be
  revisited, not silently replaced (see Consequences). Decisions 1, 2 and 5 are unaffected.

Labels: **DEM** demonstrated (observed evidence, scope stated), **HYP** hypothesis (not yet tested), **FUT** future requirement,
**P** proposal.

## Context

ADR-0001 runs agents inside the Herdr pod, so a Herdr upgrade, rollback or pod replacement ends every agent process (EXP-001,
EXP-002). REQ-009 asks agents to survive Herdr upgrades and restarts, and REQ-011 asks for OpenShell/Kata isolation. Both are
**Future**. EXP-006 showed that a process owned outside Herdr can survive Herdr restarts. EXP-008 then tested the specific
arrangement this ADR proposes:
- OpenShell owns each agent as the canonical main process of a sandbox (Kubernetes driver, Kata RuntimeClass).
- Herdr only attaches to it as a client.

**What the evidence shows (DEM, with scope):**

| Claim | Evidence | Scope |
|---|---|---|
| The sandbox main process is independent of Herdr: it survives pane close, reattach and clean or forced Herdr restart | FIND-081 (Stage A, accepted) | local Podman, one run, synthetic process. EXP-006 FIND-071..074 showed the same for a tmux holder, not OpenShell (Alternative B) |
| A Herdr server's client chain ends with it; it never outlives Herdr | FIND-082 | local Podman |
| Supervised client recovery is not process recovery | FIND-085 | local Podman |
| Single writer, read-only viewers | FIND-086 | local Podman |
| A detached sandbox outlives the CLI that created it; explicit delete removes it | FIND-087 | local Podman |
| A Kubernetes-driver main process survived a graceful gateway restart (~105 s unavailable) and a 1 s-grace gateway termination | FIND-088, FIND-089 (accepted at documented scopes) | Stage B, synthetic, n=1; pure SIGKILL, node loss and gateway OOM untested |
| Workload pod deletion fails closed: the process is lost and the sandbox stays in Error until explicit delete | FIND-090 (accepted at documented scope) | Stage B |
| A real Claude Code agent ran as the sandbox main process | FIND-094 (accepted at amended scope) | Stage C, n=1 |
| Its model traffic passed OpenShell's credential proxy; only placeholder forms were seen in the **readable** workload environments and files | FIND-095 (proposed; narrowed by the 1126-1017 addendum) | Stage C, n=1 |
| The real agent survived SIGKILL of its only terminal client and a graceful gateway scale 0→1 (~90 s) | FIND-096, FIND-097 (proposed) | Stage C, n=1; the client was a `sandbox connect` stand-in, not Herdr |
| Durable state survived workload loss under native sandbox stop/start; `claude --resume` recalled the conversation (one human nudge) | FIND-099, FIND-100 (proposed) | Stage C4, n=1 |
| **Herdr in Kubernetes as a disposable client:** across Herdr restart, digest-only image change, rollback, upgrade and forced restart, the same process and conversation persisted, and Herdr reattached automatically through its resume interface (`hn-attach`) | D1 RUN 1203-0956 (record not yet owner-approved; no FIND ID assigned) | counter process, no model, n=1, owner-defined gates |
| The same with a **real agent**: same process and conversation at all 14 events; Fully restored with automatic reattach at D-T4a, D-T5a, D-T5b, D-T6 and D-T4b; usable input after restore at D-T4a and D-T5a; model-driven progress inside the Herdr-absent window at D-T4a, D-T5a and D-T5b (window-limited at D-T6 and D-T4b) | D2 RUN 1204-0645 ([closeout](../../experiments/exp-008/stage-d/d2/reports/d2-run-1204-0645.md); not yet owner-approved; no FIND ID assigned) | n=1, one agent, one model (Haiku 5.5), one task, owner-defined gates |

## Decision (P)

1. **The agent process is owned by OpenShell.**
   - Each agent runs as the canonical main process of its own OpenShell sandbox, using the Kubernetes driver and the Kata
     RuntimeClass, from an immutable pinned agent image.
   - Herdr never creates, stops or deletes sandboxes. An operator path or a future controller does that.
   - **This holds by convention, not by enforcement.** OpenShell v0.1.9 has no attach-only credential. The workspace role `user`
     that Herdr's gateway identity needs for `CreateSshSession` also permits exec, sandbox create/delete/stop/start, provider
     attach/detach, `UpdateSandbox` and `ExposeService` (STAGE-D-PROPOSAL §4.1).
2. **The conversation is owned by the agent inside its sandbox.**
   - The transcript and agent state live on the sandbox's durable volume.
   - Herdr's session data records only how to reattach: the sandbox name and the expected main-process start time.
3. **Client attachment is owned by Herdr and is disposable.**
   - A Herdr pane runs `hn-attach <sandbox> <main_process_started_at_ms>`, which registers with Herdr's self-reported resume
     interface and runs `openshell sandbox connect` as a child.
   - After any Herdr restart, upgrade, rollback or pod replacement, Herdr retypes the registered command and the pane reattaches.
   - The attachment is never the source of truth for whether the agent is alive. The gateway's sandbox state is.
4. **Credentials are owned by OpenShell providers.**
   - Model credentials reach agents only as placeholders, resolved by the gateway proxy. The key value never enters the Herdr pod.
   - Herdr holds its own gateway client identity. In the D2 audit, Herdr's sessions came from a principal distinct from the
     operator's; mapping that principal to the Herdr service account is INF, confirmed privately by the owner.
5. **Workspace lifecycle is not decided by this ADR.**
   - Today each sandbox gets its own default PVC (FIND-099).
   - ADR-0001's single shared workspace PVC and REQ-010's per-repository PVCs remain open. The proposed EXP-009 only studies
     per-repository attachment offline (E0) and keeps per-sandbox default PVCs, so **the integrated MVP's workspace question
     stays open after EXP-009.**
6. **Herdr upgrades are expected to become non-disruptive for agents** (n=1 evidence per event type). OpenShell gateway and
   workload changes remain disruptive and need their own procedure (see Failure domains).

## Failure domains and recovery expectations

| Event | Expected behaviour | Status |
|---|---|---|
| Herdr pod restart, image change, rollback, upgrade, forced deletion | Agent continues; Herdr reattaches automatically | **DEM** for continuity and automatic reattach (D1, D2; n=1 each). Usable input after reattach was shown only at D-T4a and D-T5a (D2 M5). The interval while Herdr is absent can be shorter than an agent step, so M3 is window-limited there |
| Herdr state PVC lost (it holds the pane registrations) | Agents continue; Herdr cannot reattach automatically; manual `hn-attach` per sandbox | **HYP**, untested |
| Terminal client or pane loss | Agent continues; reattach on demand | **DEM**: a real Herdr pane only in Stage A (local, synthetic). For a real agent, the SIGKILLed client was a `sandbox connect` stand-in (FIND-096) |
| Gateway graceful restart, short-grace termination | Agent continues. Panes reattach **only if the gateway (and IdP) return within `hn-attach`'s 120 s retry budget**; otherwise the pane releases its resume and needs a manual reattach | **DEM** for the agent process with a synthetic process (FIND-088/089, ~105 s) and graceful scale with a real agent (FIND-097, ~90 s), both with `sandbox connect` stand-ins, not Herdr. **HYP** for Herdr reattach after a gateway outage, and for forced gateway loss with the Kubernetes driver (on Podman a forced restart replaced the process: FIND-083/084) |
| Workload pod deletion | The process is lost. The sandbox fails closed; durable state may allow a `--resume` with human confirmation | **DEM** fail-closed (FIND-090); resume n=1 (FIND-099/100) |
| Node loss, gateway OOM | Unknown; presumably like workload deletion | **Untested** |
| Full-cluster shutdown and hibernation | Unknown | **FUT** (REQ-012, EXP-007; no evidence) |
| Several sandboxes under one Herdr; lifecycle reconciliation; automatic reconnection after sandbox replacement | Unknown | **HYP/FUT**. Proposed next experiment |

## Alternatives considered

| Alternative | Trade-off | Why not chosen now |
|---|---|---|
| A. Keep ADR-0001: agents inside the Herdr pod | Simplest. Every Herdr upgrade interrupts agents (EXP-001/002) | Fails REQ-009 by construction |
| B. A process holder outside Herdr without OpenShell (EXP-006 tmux pod pattern) | Survives Herdr restarts (FIND-071..074). No credential proxy, policy engine or Kata boundary; we would maintain it | It meets REQ-009 but not REQ-011, and it is bespoke |
| C. A custom agent-pod controller or `agent-runner` | Full control. Large build and review surface; duplicates OpenShell | Deferred by AGENTS.md until requirements emerge |
| D. OpenShell without Kata (runc) | Fewer prerequisites. Weaker isolation; REQ-013 still open | Kata ran in D1 and D2 with a Kata gate at `create`; keep it unless evidence says otherwise |
| E. Herdr creating and managing sandboxes | One control surface. Couples agent lifecycle to Herdr's again | Contradicts "disposable client". Note that Herdr's credential already *permits* this (decision 1); the choice is a convention |
| F. An attach-only broker pod (STAGE-D Option B) | Moves the gateway credential out of the Herdr pod; panes reach only allowlisted sandboxes | A narrower blast radius than role `user`. One more component; not built or tested. **Candidate for the future credential-scoping work** |

## Security limitations and deferred validation

- **D2 M6 is not demonstrated.**
  - RUN 1204-0645 stopped at D-T8 (v) on a harness defect. The fix, R1 (EXP-008 Stage D2 Amendment 4), is not yet verified live.
  - The sandbox-side blocked-destination claim rests on Stage C/C4 runs, not on D2.
- **The credential scans match patterns only.** They detect key prefixes, JWTs and `oidc_token.json`; opaque secrets are not
  detected.
- **The agent's key form is a launch-time record**, not a live per-process read, and PID 1's environment was unreadable.
- **Herdr holds a gateway client credential**, an OIDC client in the attach children's environment (STAGE-D2 R-4).
  - Compromising the Herdr pod gives workspace role `user` over every sandbox in its workspace: typing into agents, exec, create,
    delete, stop and start sandboxes, and attach or detach providers.
  - It can use the credential proxy as a **key oracle** for the allowed endpoint, and read transcripts and repositories.
  - The key value itself never enters the pod.
  - Each attachment's 24 h session token appears in `ps`, and the CLI does not revoke it on exit.
  - Scoping (per-sandbox attach, or the broker of Alternative F) is **FUT**.
- **The gateway is a single point of control.** Its audit logs (OCSF on stdout) do not survive pod restarts.
- **Node prerequisites:** Kata needs node configuration. The Talos `ptrace_scope` relaxation (REQ-013) is still in place.
- **All results are n=1** on one cluster with OpenShell 0.1.9, Agent Sandbox 1.0.12 and Herdr 0.9.4/0.9.5, against
  owner-defined gates.

## Explicit non-goals

- No live migration of agent processes between nodes, and no survival of workload pod deletion.
- No multi-tenant or untrusted-human access. Herdr remains a single trusted operator's client.
- No sandbox creation, deletion or scheduling by Herdr.
- No agent-runner integration.
- No decision on per-repository versus shared workspace storage, or on hibernation.

## Consequences

- **If accepted:**
  - REQ-009 and REQ-011 have a candidate architecture with n=1 evidence. Promoting them is a separate owner decision under the
    traceability rule.
  - Herdr upgrades are expected to be decoupled from agents (n=1 per event type).
  - Operations gain a gateway, an Agent Sandbox controller, a Kata RuntimeClass and provider credentials to run, upgrade and audit.
  - ADR-0001 decision 4 and the OpenShell/Kata part of decision 6 would be superseded, and decision 3 (workspace storage)
    revisited.
  - `docs/architecture.md` (its lifecycle-separation paragraph is stale relative to EXP-008) and
    `docs/experiments/08-openshell-execution.md` would reference this ADR in a follow-up.
- **Risks:**
  - The small samples.
  - Upstream churn in OpenShell (0.1.x) and Herdr's resume interface.
  - A single gateway.
  - Unvalidated multi-sandbox behaviour.
  - The unmeasured live sandbox-side security boundary in D2.

## Revisit

Revisit if any of the following happens:
- a repeat run contradicts process or conversation continuity across Herdr events;
- the R1 live verification or M6 fails;
- several sandboxes under one Herdr show reattach interference;
- OpenShell or Herdr removes the interfaces used here: `sandbox connect`, the resume report, or provider placeholders;
- the owner sets workspace or hibernation requirements that this ownership model cannot meet.
