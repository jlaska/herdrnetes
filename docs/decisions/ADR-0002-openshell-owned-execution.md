# ADR-0002: OpenShell-owned agent execution with Herdr as a disposable client

- **Status:** **Accepted** (owner, 2026-12-12) as the **target MVP architecture**. The acceptance takes effect when the PR that records it is
  merged by the owner. It is not a production-readiness decision: the unvalidated items are listed in [Acceptance](#acceptance-2026-12-12).
  Originally agent-generated (Opus orchestrator) as a Proposed ADR for owner review, 2026-12-04. It supersedes
  [ADR-0001](ADR-0001-trusted-mvp.md) in part (see Relationship to ADR-0001).
- **Date:** 2026-12-04 (proposed); **accepted** 2026-12-12
- **Owner decisions of 2026-12-05:** offline owner decisions for EXP-009 were recorded on [#74](https://github.com/jlaska/herdrnetes/issues/74#issuecomment-7437920016). They did **not** accept this ADR (historical record; acceptance is the 2026-12-12 decision below), and REQ-014 is Future (proposed).
- **Evidence:** [EXP-006](../experiments/06-isolated-execution.md), [EXP-008](../experiments/08-openshell-execution.md) Stages A–D2;
  tracking [#39](https://github.com/jlaska/herdrnetes/issues/39), epic [#1](https://github.com/jlaska/herdrnetes/issues/1).
  Offline research inputs (not evidence of live behaviour): [workspace storage (#75)](../../experiments/exp-009/research/workspace-storage.md),
  [Herdr integration (#77)](../../experiments/exp-009/research/herdr-integration.md); design
  [EXP-009](../experiments/09-multi-sandbox.md) (#73); D2 as in [PR #68](https://github.com/jlaska/herdrnetes/pull/68) **as hardened
  by [#76](https://github.com/jlaska/herdrnetes/issues/76)** (offline, not live-verified). Package issue [#74](https://github.com/jlaska/herdrnetes/issues/74).
- **Relationship to ADR-0001 (as accepted 2026-12-12):** this ADR supersedes ADR-0001 decision 4 (accept agent interruption on Herdr pod
  replacement) and, **in part**, decision 1 (agent processes no longer run in the one Herdr instance; Herdr itself stays one
  trusted instance), decision 3 (the shared workspace PVC no longer describes where *agents* work, because Herdr no longer
  hosts them (decision 5 below); it stays in force for Herdr-resident use and for Herdr's own state volume) and decision 6 (defer
  OpenShell/Kata) for agent execution. Decisions 2 and 5 of ADR-0001 are unaffected. The deferrals of agent-runner integration and of dynamic
  per-repository PVCs in ADR-0001 decision 6 remain in force. REQ-004 is reconciled in [requirements](../requirements.md), not here.

Labels: **DEM** demonstrated (observed evidence, scope stated), **SRC** source-verified at a pinned tag (read, not run),
**DOC** upstream documentation only, **INF** inference from evidence, not directly observed,
**HYP** hypothesis (not yet tested, including inference from source), **FUT** future requirement, **P** proposal.
The research documents use ACC, DEM, SRC, DOC, HYP and PROP; PROP means P here. The experiment uses OBS for DEM at a run's scope.

## Acceptance (2026-12-12)

**Owner decision, 2026-12-12.** The owner accepted the [EXP-009 final report](../../experiments/exp-009/reports/final-report.md) ([#106](https://github.com/jlaska/herdrnetes/pull/106)),
accepted FIND-105 to FIND-115 with the classifications in its section 5, accepted the single-RUN, N=2 evidence below as sufficient to establish architectural
**feasibility**, and accepted this ADR as the **target MVP architecture**. No further EXP-009 E2 RUN is planned. The goal is to move from experimentation to building a usable
Kubernetes-hosted Herdr platform.

**What is accepted (DECIDED).** The Decision section below, decisions 1 to 7, as the architecture the MVP is built toward:
OpenShell owns the agent process (Kubernetes driver, Kata); the agent owns its conversation; Herdr is a disposable client that attaches through `hn-attach` and the resume interface;
OpenShell providers own inference credentials; each sandbox owns its default per-sandbox PVC with Git push for durability; upstream Herdr with no required plugin, service or fork.
Decision 5 (workspace) is accepted **as the default**, with repository hydration and Git credential delivery still to be designed and validated. Decision 1's
"by convention, not by enforcement" caveat and the Security limitations remain in force; REQ-014 stays Future (proposed). Acceptance changes no live permission and grants no authority to run
live experiments, mutate the cluster or gateway, or handle credentials.

**Evidence basis (DEMONSTRATED, with scope).**
- EXP-008 Stages A to D2 (see the evidence table in Context): single sandbox, n=1 per stage, real agent at Stage C/C4 and D2.
- EXP-009 RUN 1211-1854 ([final report](../../experiments/exp-009/reports/final-report.md), sections 3.7, 6, 8): **one RUN, N=2 sandboxes** (a model-backed Claude Code agent with one provider, and a
  provider-less counter), workspace `exp008d`, Kata, default per-sandbox PVCs, Herdr 0.9.4 then 0.9.5. Events: graceful Herdr restart, 0.9.4 to 0.9.5 image upgrade, forced Herdr pod deletion.
  Observed: both sandboxes auto-reattached (M4) with identity unchanged and no cross-wiring at every event; usable input (M5) after the restart and the upgrade; progress through the roughly 12 s upgrade
  outage; R1 and M6 security gates passed per sandbox (security PASS); the Herdr identity's audited calls were `CreateSshSession`, `ForwardTcp` and `GetSandbox` only.
  The RUN's harness overall verdict was FAIL (continuity NOT-DEMONSTRATED, restoration FAIL under carry-over); those verdicts are preserved and are not reclassified by this acceptance.
- Not separately owner-approved: the D2 closeout (RUN 1204-0645; no FIND ID assigned) is recorded as not yet owner-approved, and D2 ended in a security STOP at D-T8 (v), so it is not an unqualified PASS.
- Owner-accepted at limited scope: FIND-099 to FIND-101 were accepted by the owner on 2026-11-27 at evidence-limited scopes (#39); FIND-099 and FIND-100 are n=1.
- Six earlier RUNs STOPped on harness, environment or credential-lifecycle defects, none attributable to a product defect on the evidence (final report section 5).

**What is NOT validated (HYPOTHESIS / MVP validation items).** Acceptance does not convert any of these into evidence. The operator path, repository hydration and push-before-delete, and gateway operations items below are tracked as REQ-015, REQ-016 and REQ-017 in [requirements](../requirements.md) and sequenced in the [roadmap](../roadmap.md).
- M3 progress across the outage at graceful restart (the outage was shorter than the gate window; not measurable, not a failure) and agent conversation identity (M2) itemized per event.
- Rollback of the Herdr image with several sandboxes; more than two sandboxes; other workspaces; repeated RUNs and any reliability rate (n=1 everywhere).
- Herdr reattach after a gateway outage longer than `hn-attach`'s retry budget; Herdr state PVC loss; node loss; gateway OOM or forced gateway loss with the Kubernetes driver; full-cluster hibernation (EXP-007).
- Repository hydration into a sandbox, scoped Git credential delivery and egress for it (EXP-004), push-before-delete operations, backup (#33); per-repository external PVCs (EXP-009-W1, REQ-010; needs `allow_driver_config`).
- Least-privilege attach and constrained inference (REQ-014; no mechanism chosen or tested); a Herdr plugin, attach-only broker or reconciler.
- Sandbox lifecycle tooling: creation and deletion are operator-run in the experiments; the MVP operator path or controller is not designed.
- The restoration gate design under carry-over (tracked separately, below) and the spend estimate versus Console gap (about 20x, unexplained).
- Plugin-launch parity and `herdr update --handoff` behaviour (#77); the cause of FIND-110 log lag (HYP).

**Owner decisions recorded with this acceptance (2026-12-12).**
- The single-RUN, N=2 evidence is sufficient to establish architectural feasibility; no further E2 RUN.
- Credential-expiry rule adopted (#102): record the expiry of every carried or reused credential, and do not authorize a live RUN within 24 h of it.
- Restoration gate redesign is tracked separately: distinguish per-RUN cleanup with expected carried resources from the final carry-chain restoration; all historical verdicts are preserved.

**Corrections of this date to the text below** (each also marked in place): the status header and Relationship to ADR-0001 (no longer conditional); the Failure-domains row on several sandboxes
(HYP/FUT to DEM at N=2, n=1) and the Herdr-restart row; the "D2 M6 is not demonstrated" limitation (live R1 and M6 passed in EXP-009 RUN 1211-1854); the Consequences wording ("If accepted"); and the
stale pointer to a follow-up on `docs/architecture.md`. The Decision text, Alternatives, Non-goals and Revisit triggers are unchanged.

**Later MVP requirements that touch this ADR (cross-reference added 2026-12-12 with the owner's MVP definition update; it changes no decision).**
- REQ-018 (transparent agent start) must be met within decision 1 (Herdr never creates, stops or deletes sandboxes) unless the owner accepts an amendment. The entry point and provisioning identity are decision MVP-D2 (#141). Its default, the platform CLI on the user's client under the operator identity, needs no amendment.
- This ADR does not decide the remote-access transport for Herdr clients. That is REQ-007 and decision MVP-D1 (#140).
- REQ-019 (several agents per Herdr workspace) extends the N=2 evidence above. It is an MVP validation item (#144), not a change of decision.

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
| Its model traffic passed OpenShell's credential proxy; only placeholder forms were seen in the **readable** workload environments and files | FIND-095 (accepted at amended scope, owner 2026-11-26, per the 1126-1017 addendum) | Stage C, n=1 |
| The real agent survived SIGKILL of its only terminal client and a graceful gateway scale 0→1 (~90 s) | FIND-096, FIND-097 (accepted at amended scopes, owner 2026-11-26) | Stage C, n=1; the client was a `sandbox connect` stand-in, not Herdr |
| Durable state survived workload loss under native sandbox stop/start; `claude --resume` recalled the conversation (one human nudge) | FIND-099, FIND-100 (accepted at tested scope, owner 2026-11-27, #39) | Stage C4, n=1 |
| **Herdr in Kubernetes as a disposable client:** across Herdr restart, digest-only image change, rollback, upgrade and forced restart, the same process and conversation persisted, and Herdr reattached automatically through its resume interface (`hn-attach`) | D1 RUN 1203-0956 (continuity findings accepted by the owner at their recorded scope, 2026-12-03, per STAGE-D2-PROPOSAL; no FIND ID assigned) | counter process, no model, n=1, owner-defined gates |
| The same with a **real agent**: same process and conversation at all 14 events; Fully restored with automatic reattach at D-T4a, D-T5a, D-T5b, D-T6 and D-T4b; usable input after restore at D-T4a and D-T5a; model-driven progress inside the Herdr-absent window at D-T4a, D-T5a and D-T5b (window-limited at D-T6 and D-T4b) | D2 RUN 1204-0645 ([closeout](../../experiments/exp-008/stage-d/d2/reports/d2-run-1204-0645.md); not yet owner-approved; no FIND ID assigned). **The run ended in a security STOP at D-T8 (v); it is NOT an unqualified PASS, and restoration is NOT-CLEAN** | n=1, one agent, one model (Haiku 5.5), one task, owner-defined gates |

## Decision

*Labelled P (proposal) when written, 2026-12-04; accepted as the target MVP architecture on 2026-12-12 (see Acceptance). The P labels below are kept as written and mean "decided, with the evidence stated" from that date.*

In one line: **OpenShell owns the process, the agent owns the conversation, Herdr owns a disposable attachment and the user
interface, and a provider owns the inference credential.** Workspace ownership is decision 5.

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
   - The resume command is a documented Herdr feature (0.9.2+; SRC `agent_resume.rs`), so this needs no Herdr change or fork.
4. **Credentials are owned by OpenShell providers.**
   - Model credentials reach agents only as placeholders, resolved by the gateway proxy. The key value never enters the Herdr pod.
   - Herdr holds its own gateway client identity. In the D2 audit, Herdr's sessions came from a principal distinct from the
     operator's; mapping that principal to the Herdr service account is INF; owner confirmation is not recorded.
   - Keeping the key out of the pod does **not** stop a compromised Herdr from causing proxied model calls (see Security
     limitations and proposed REQ-014).
5. **Workspace ownership (P; default for the integrated MVP, not yet validated for repositories).**
   - **Default:** each sandbox owns its default per-sandbox PVC at `/sandbox`. The agent hydrates repositories into it, and
     durability beyond the sandbox is **Git push** to the remote. Needs no gateway change, RBAC or GitOps change (SRC, #75). The
     PVC carries state (FIND-099/100 DEM, n=1; D1/D2 ran on it); in-sandbox hydration was not run in any sandbox, and delivery of
     a scoped Git credential and egress into a sandbox is open (EXP-004; HYP).
   - Herdr mounts no agent workspace. EXP-005's finding that a PVC cannot be added to a running Herdr pod (FIND-061) therefore
     does not constrain agent workspaces. Herdr keeps its own state PVC.
   - **Deferred, owner-gated:** a pre-created, labelled external PVC per repository, attached by name with `--driver-config-json`,
     for retention beyond the sandbox or REQ-010's independent per-repository lifecycle. It requires the **gateway-wide**
     `allow_driver_config = true`, which widens what workspace role `user` (Herdr's identity) can do. Any mount at or under
     `/sandbox` also **removes** the default PVC and its seed (SRC), so agent HOME and transcripts would need their own mount.
     Not enabled by this ADR or by EXP-009.
   - Per-repository PVCs (REQ-010), shared-PVC `subPath`, RWX and Agent Sandbox native claims are **not** chosen (Alternatives).
   - So the question stays open for REQ-010 and for workspace retention. EXP-009 uses default PVCs only and does not validate
     repository hydration.
6. **Herdr upgrades are expected to become non-disruptive for agents** (P; DEM n=1 per event type, see the table above). OpenShell gateway and
   workload changes remain disruptive and need their own procedure (see Failure domains).
7. **Herdr integration surface: upstream Herdr, no required plugin, service or fork (P).**
   - `hn-attach` is the **sole attach primitive**. It cannot move into a plugin: it owns the identity baseline, fail-closed refusal,
     exit classification and the credential allowlist, and a cold-restored plugin pane is a shell, not a relaunch of its entrypoint (SRC:
     the snapshot persists an argv launch only for panes created by argv, `PaneSnapshot.launch_argv`, and replays it only for
     panes imported by a live handoff; otherwise Herdr spawns a shell and types the resume command; not tested, HYP-1 in #77). The
     `herdr update --handoff` path is untested here.
   - A **thin, read-mostly plugin** (static action, keybinding, picker that opens a pane running `hn-attach` with a distinct cwd) is
     an **optional UX layer**, deferred past EXP-009. It must not create, stop or delete sandboxes. It adds no isolation: a plugin
     runs in the Herdr pod with the pod's credential.
   - **Plugin-owned lifecycle** (the Blaxel/Boxers model) and a **Herdr fork or provider interface** are rejected. Herdr 0.9.5 has
     no sandbox-provider interface (SRC), and no requirement is uniquely met by a fork.
   - A **service/broker** is justified only by proposed REQ-014 (below), not by Herdr integration. It is a separate
     decision.

## Failure domains and recovery expectations

| Event | Expected behaviour | Status |
|---|---|---|
| Herdr pod restart, image change, rollback, upgrade, forced deletion | Agent continues; Herdr reattaches automatically | **DEM** for continuity and automatic reattach (D1, D2; n=1 each). Usable input after reattach was shown only at D-T4a and D-T5a (D2 M5). The interval while Herdr is absent can be shorter than an agent step, so M3 is window-limited there. *Added 2026-12-12:* **DEM** at N=2 for restart, 0.9.4 to 0.9.5 upgrade and forced deletion (EXP-009 RUN 1211-1854, n=1; M4 and M5 at restart and upgrade; M3 at upgrade only). Rollback with several sandboxes is not demonstrated |
| Herdr state PVC lost (it holds the pane registrations) | Agents continue; Herdr cannot reattach automatically; manual `hn-attach` per sandbox | **HYP**, untested |
| Terminal client or pane loss | Agent continues; reattach on demand | **DEM**: a real Herdr pane only in Stage A (local, synthetic). For a real agent, the SIGKILLed client was a `sandbox connect` stand-in (FIND-096) |
| Gateway graceful restart, short-grace termination | Agent continues. Panes reattach **only if the gateway (and IdP) return within `hn-attach`'s 120 s retry budget**; otherwise the pane releases its resume and needs a manual reattach | **DEM** for the agent process with a synthetic process (FIND-088/089, ~105 s) and graceful scale with a real agent (FIND-097, ~90 s), both with `sandbox connect` stand-ins, not Herdr. **HYP** for Herdr reattach after a gateway outage, and for forced gateway loss with the Kubernetes driver (on Podman a forced restart replaced the process: FIND-083/084) |
| Workload pod deletion | The process is lost. The sandbox fails closed; durable state may allow a `--resume` with human confirmation | **DEM** fail-closed (FIND-090); resume n=1 (FIND-099/100) |
| Node loss, gateway OOM | Unknown; presumably like workload deletion | **Untested** |
| Full-cluster shutdown and hibernation | Unknown | **FUT** (REQ-012, EXP-007; no evidence) |
| Sandbox deletion (including any "replace the sandbox" flow) | The default workspace PVC is deleted with it (owner-reference garbage collection; no retain option at the pin). Unpushed work and the transcripts on that volume are lost | **SRC** (#75) and **observed** at Stage B cleanup (n=1, synthetic process; [Stage B README](../../experiments/exp-008/k8s/README.md): per-sandbox PVC, reclaim `Delete`, deleted with the sandbox) and at Stage C cleanup ([Stage C README](../../experiments/exp-008/stage-c/README.md), PV inventory: sandbox PVC→PV recorded and checked gone). Not a numbered FIND; mitigation is push before delete, and stop/start for restarts |
| External PVC (if ever enabled): label removed or PVC deleted or recreated (new UID) under a **running** sandbox | The gateway's admission re-check (30 s) suspends the sandbox: the agent process ends. A recreated PVC of the same name cannot be reused by an existing sandbox | **SRC** (#75), untested; relevant only if the deferred route is taken |
| Herdr restart with a plugin-opened pane (if a plugin is ever added) | After a cold restore the pane returns as a shell (persisted `launch_argv` is replayed only for handoff-imported panes). Recovery depends on the resume registration, not the plugin. The `herdr update --handoff` path is untested | **SRC** (`persist/snapshot.rs`, `persist/restore.rs`); **HYP** that a plugin-opened pane registers and restores like a manual one (#77 HYP-1) |
| Several sandboxes under one Herdr | Each pane reattaches to its own sandbox; no cross-wiring | *Corrected 2026-12-12:* **DEM** for N=2 (agent plus counter), workspace `exp008d`, one RUN (EXP-009 RUN 1211-1854). N>2, other workspaces and rates are **HYP** |
| Lifecycle reconciliation; automatic reconnection after sandbox replacement | Unknown | **HYP/FUT** |

## Alternatives considered

| Alternative | Trade-off | Why not chosen now |
|---|---|---|
| A. Keep ADR-0001: agents inside the Herdr pod | Simplest. Every Herdr upgrade interrupts agents (EXP-001/002) | Fails REQ-009 by construction |
| B. A process holder outside Herdr without OpenShell (EXP-006 tmux pod pattern) | Survives Herdr restarts (FIND-071..074). No credential proxy, policy engine or Kata boundary; we would maintain it | It meets REQ-009 but not REQ-011, and it is bespoke |
| C. A custom agent-pod controller or `agent-runner` | Full control. Large build and review surface; duplicates OpenShell | Deferred by AGENTS.md until requirements emerge |
| D. OpenShell without Kata (runc) | Fewer prerequisites. Weaker isolation; REQ-013 still open | Kata ran in D1 and D2 with a Kata gate at `create`; keep it unless evidence says otherwise |
| E. Herdr creating and managing sandboxes | One control surface. Couples agent lifecycle to Herdr's again | Contradicts "disposable client". Note that Herdr's credential already *permits* this (decision 1); the choice is a convention |
| F. An attach-only broker pod (STAGE-D Option B) | Moves the gateway credential out of the Herdr pod; panes reach only allowlisted sandboxes | A narrower blast radius than role `user`. One more component; not built or tested; whether OpenShell 0.1.9 lets a broker relay an interactive session without becoming a PTY proxy is unproven (HYP-8, #77). **The only candidate for proposed REQ-014 (least-privilege attach); orthogonal to Herdr integration** |
| G. A thin read-mostly Herdr plugin in front of `hn-attach` | Picker, keybinding, automatic distinct cwd. Cannot replace resume (a cold-restored plugin pane is a shell) | **Optional UX, deferred past EXP-009**: adds an unvalidated launch path to the thing under test and no isolation. Parity with a manual pane is HYP |
| H. Plugin-owned sandbox lifecycle (Blaxel/Boxers model) | Single-surface UX | Contradicts decision 1 and makes create/delete the routine path for the broad credential. Rejected |
| I. Fork Herdr or add a sandbox-provider interface | Native integration | None exists at 0.9.5 (SRC); breaks the pinned-upstream image rule; no requirement uniquely needs it. Rejected |
| J. External labelled PVC per repository (or per agent), attached by name | Workspace outlives the sandbox; per-repository lifecycle (REQ-010) | **Deferred, owner-gated.** Needs gateway-wide `allow_driver_config` (widens role `user`), per-PVC labels, a second mount for HOME and transcripts, and is untested under Kata. Retention is its only advantage over default PVC plus push |
| K. One shared PVC with `subPath` per sandbox or repository | Matches ADR-0001's single PVC | **Rejected** for sandboxes: RWO single-node attach (FIND-063) with no node affinity in the driver, Kata documents `subPath` as unsupported, and it needs `allow_driver_config` |
| L. RWX (NFS) workspace volume | Cross-node sharing | **Deferred**: visibility lag, lost unlocked appends, slow Git, teardown errors on this cluster (FIND-066..070); Kata plus NFS untested |
| M. Agent Sandbox native claims, templates, warm pools | Native volume policy | **Not reachable**: the OpenShell 0.1.9 driver renders `Sandbox` objects directly and never uses claims or templates (SRC) |
| N. Narrow upstream Herdr enhancement (for example a persisted plugin-pane entrypoint on restore, or a resume-time hook), filed by the owner | Native and lowest to maintain if accepted | **Not needed** for the validated path (resume already works); unknown latency; no requirement uniquely needs it. Revisit only if a concrete defect in the validated path cannot be worked around. Any upstream filing is an owner decision (#77 Alt D) |

## Security limitations and deferred validation

- **D2 M6 was not demonstrated in D2** (RUN 1204-0645 stopped at D-T8 (v) on a harness defect; the sandbox-side blocked-destination claim rested on Stage C/C4 runs).
  - *Corrected 2026-12-12:* the R1 fix (EXP-008 Stage D2 Amendment 4, with the EXP-009 hardening) was verified live in EXP-009 RUN 1211-1854: R1 passed at r1pre and t8 and S0, S1a, S1b and S2 were clean for both sandboxes (DEM, one RUN, N=2; the accepted pid `(0)` attribution residual risk applies to EXP-009 only).
- **The credential scans match patterns only.** They detect key prefixes, JWTs and `oidc_token.json`; opaque secrets are not
  detected.
- **The agent's key form is a launch-time record**, not a live per-process read, and PID 1's environment was unreadable.
- **Plugins add no boundary.** Herdr does not sandbox plugins, and a plugin runs with the pod's full environment, including the
  gateway credential; `herdr plugin install` clones a repository and runs build commands, which conflicts with immutable images
  unless a plugin is baked in (SRC/DOC, #77).
- **`allow_driver_config` is gateway-wide and widens role `user`** (SRC, #75). It lets Herdr's identity, or any CLI-login holder,
  create sandboxes that mount any approved PVC read-write and set scheduling constraints; the per-PVC label is the only control.
  This ADR does not enable it, and every sandbox created with driver config must be deleted before it is turned off.
- **Herdr holds a gateway client credential**, an OIDC client in the attach children's environment (STAGE-D2 R-4).
  - Compromising the Herdr pod gives workspace role `user` over every sandbox in its workspace: typing into agents, exec, create,
    delete, stop and start sandboxes, and attach or detach providers.
  - It can use the credential proxy as a **key oracle** for the allowed endpoint, and read transcripts and repositories.
  - The key value itself never enters the pod.
  - Each attachment's 24 h session token appears in `ps`, and the CLI does not revoke it on exit.
  - Scoping (per-sandbox attach, or the broker of Alternative F) is **FUT**, tracked by proposed REQ-014 below.
- **The gateway is a single point of control.** Its audit logs (OCSF on stdout) do not survive pod restarts.
- **Node prerequisites:** Kata needs node configuration. The Talos `ptrace_scope` relaxation (REQ-013) is still in place.
- **All results are n=1** on one cluster with OpenShell 0.1.9, Agent Sandbox 1.0.12 and Herdr 0.9.4/0.9.5, against
  owner-defined gates.

## Explicit non-goals

- No live migration of agent processes between nodes, and no survival of workload pod deletion.
- No multi-tenant or untrusted-human access. Herdr remains a single trusted operator's client.
- No sandbox creation, deletion or scheduling by Herdr.
- No agent-runner integration.
- No per-repository PVCs, shared workspace PVC for agents, RWX or `allow_driver_config` now; no repository hydration or Git credential
  delivery design; no backup design (#33). No decision on hibernation.
- No Herdr plugin, broker, service or fork is built or authorized; no change to OpenShell roles, policies or the gateway.
- Herdr's sidebar status for attached panes is a static `idle` (known gap, HYP that `HERDR_AGENT` or metadata could improve it).

## Consequences

- **As accepted (2026-12-12):**
  - REQ-009 and REQ-011 have an accepted target architecture with n=1 evidence (partial: see Acceptance). Their register status is
    reconciled in [requirements](../requirements.md) and is not a claim of full verification.
  - Herdr upgrades are expected to be decoupled from agents (n=1 per event type).
  - Operations gain a gateway, an Agent Sandbox controller, a Kata RuntimeClass and provider credentials to run, upgrade and audit.
  - ADR-0001 decision 4 is superseded, and decision 1 (agents in the Herdr instance), the OpenShell/Kata part of decision 6
    and decision 3 are superseded in part. Decision 3 (shared workspace PVC) no
    longer applies to agents, which use per-sandbox PVCs; it still applies to Herdr-resident use and Herdr's state volume.
    ADR-0001 is marked superseded in part. REQ-004 (Agreed: one shared workspace PVC for the initial trusted implementation) is clarified, not removed, in [requirements](../requirements.md):
    it scopes to the Herdr-resident trusted baseline; the amendment for the agent path was approved by the owner on 2026-12-12.
  - A workspace is owned by its sandbox. Unpushed work is lost on sandbox deletion, so operations must verify the push first.
  - `docs/architecture.md` and `docs/experiments/08-openshell-execution.md` reference this ADR (done 2026-12-12 with the acceptance).
- **Risks:**
  - The small samples.
  - Upstream churn in OpenShell (0.1.x) and Herdr's resume interface.
  - A single gateway.
  - Unvalidated multi-sandbox behaviour.
  - The unmeasured live sandbox-side security boundary in D2.
  - Everything in the offline research (#75, #77) is source reading at pinned tags, not observation; mounting an external PVC under
    Kata, plugin-launch parity and in-sandbox hydration are untested.

## Revisit

Revisit if any of the following happens:
- a repeat run contradicts process or conversation continuity across Herdr events;
- the R1 live verification or M6 fails;
- several sandboxes under one Herdr show reattach interference;
- OpenShell or Herdr removes the interfaces used here: `sandbox connect`, the resume report, or provider placeholders;
- the owner sets workspace or hibernation requirements that this ownership model cannot meet, including workspace retention
  beyond the sandbox (which would activate Alternative J) or OpenShell adding a retain/snapshot option for default workspaces;
- a defect in the validated resume path that only a plugin or an upstream change can fix.

## REQ-014 (Future, proposed 2026-12-05; in `docs/requirements.md`)

The owner established the ID for review on [#74](https://github.com/jlaska/herdrnetes/issues/74#issuecomment-7437920016); it is not
Agreed. Working text (the register row is the short form): *The agent-attachment
path and the model-inference path shall follow least privilege. (1) A client that only attaches terminals to agent sandboxes shall
hold a credential that permits attach to an allowlisted set of sandboxes and nothing else: no exec, no create/delete/stop/start, no
provider attach/detach, no `UpdateSandbox`, no `ExposeService`. (2) A compromised attach client shall not be able to induce
unbounded proxied model calls: inference access shall be constrained (for example by per-sandbox policy, rate or spend limits, or
endpoint scope) independently of key secrecy.*

- **Why.** OpenShell v0.1.9 role `user`, which `CreateSshSession` needs, permits much more than attach (SRC; STAGE-D proposal 4.1).
  Hiding the key value (decision 4) does not prevent a compromised Herdr from typing into agents or causing proxied model calls.
  Both are accepted risks of the trusted MVP, not production-ready.
- **Status of evidence.** The breadth of `user` is source-read (STAGE-D proposal 4.1); no negative test of a non-attach call from the Herdr identity was run. A narrower
  credential or a broker relay is **unproven** (#77 HYP-8), so the first step is an offline source study, not a broker.
- **Not done here.** No broker, role, policy or allowlist change is made or authorized. The candidate mechanism is Alternative F.
  Traceability if adopted: REQ-011, ADR-0002 Security limitations.
