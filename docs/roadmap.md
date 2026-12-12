# MVP implementation roadmap

*Agent-generated (Claude Code); written on the owner's instruction of 2026-12-12. The owner authorized this merge on 2026-12-12. Owner decisions recorded here: ADR-0002 accepted as the target MVP architecture; REQ-015 to REQ-017 agreed (see [requirements](requirements.md)). The Definition of MVP done below mixes owner-specified items and items marked agent-proposed for owner confirmation.*

## Purpose

Move from experimentation to building a usable Kubernetes-hosted Herdr platform. This roadmap orders issue-driven work, separates the MVP from hardening, process and research, and gives each milestone measurable exit criteria. Tracking epic: #126. Milestones are named R0 to R4 so they do not collide with the measurement IDs M1 to M6 of EXP-008/EXP-009.

## Principles

- **Target architecture:** [ADR-0002](decisions/ADR-0002-openshell-owned-execution.md) (accepted by the owner 2026-12-12): OpenShell owns the agent process, the agent owns its conversation, Herdr is a disposable client attached through `hn-attach`, each sandbox owns its default PVC and Git push is the durability path.
- **Evidence labels:** DEM (demonstrated, scope stated: one RUN, N=2, n=1), DECIDED (owner-accepted), HYP (hypothesis). Acceptance establishes feasibility, not production readiness. Historical EXP-008/EXP-009 verdicts are preserved and never reclassified.
- **Live work needs authorization:** any live, cluster, gateway, security-policy or credential step needs separate explicit owner authorization per [AGENTS.md](../AGENTS.md). Nothing here grants it; criteria marked (live) in issues are gated. Experiment-style items (rollback, N>2, W1, M3 window, restoration runs) are not authorized to run now.
- **MVP tooling is a product component (owner, 2026-12-12).** It lives in a new code location outside `experiments/`, and carries no exp008d/exp009 workspace names, sandbox-name schemes, RUN ids, harness scripts or experiment namespaces. Experiment harnesses are not imported or wrapped; fixtures (#113) are copied from observed live shapes, not linked to harness code (REQ-015; #121, #123, #120, #122).
- **Categories:** mvp, hardening (post-MVP), research (unvalidated hypotheses), process.
- **Priorities.** MVP items: P0 = on the MVP critical path (deploy, then CLI, then a usable agent session); P1 = MVP-required but not blocking the deploy path. Hardening, research and process items: P1 = first post-MVP wave; P2 = later. Every dependency of a P0 item is itself P0 (checked mechanically; the graph is acyclic). Epic #1 has no priority (a tracker).

## MVP milestones

### R0 Hygiene
| Item | Pri | Depends on |
|---|---|---|
| #38 Sanitize private addresses | P0 | none |
| #113 Live-shape fixtures | P0 | none |

Exit: the evidence scan distinguishes synthetic test data (documentation or test-range addresses used by tests, kept with their test semantics) from real private identifiers (sanitized in the current tree); it reports 0 unreviewed real private-range addresses. No history rewrite. The fixture suite passes and rejects one deliberately wrong stub. (#38 owner decision, 2026-12-12.)

### R1 Deployable Herdr
| Item | Pri | Depends on |
|---|---|---|
| #119 Gateway credential lifecycle (REQ-017) | P0 | none |
| #120 Agent sandbox image and profile (supersedes #10, #17, #23, #27) | P0 | none |
| #123 GitOps Herdr deployment, plus gateway upgrade runbook (REQ-002, REQ-017) | P0 | #119, #120 |

Exit: Herdr runs from GitOps in a non-experiment namespace with image digests pinned, drift check clean and egress denied except to gateway and IdP (live negative test); the Herdr state PVC persists across a pod restart (live); image build reproducible by digest and free of experiment-specific names; credential rotation rehearsed on a disposable credential (live); gateway, controller and RuntimeClass upgrade runbook committed.

### R2 Sandbox lifecycle and repository workflow CLI
| Item | Pri | Depends on |
|---|---|---|
| #26 Scoped Git credential delivery to sandboxes (REQ-008) | P0 | #120 |
| #112 Retention and hydration design (supersedes #31, #34) (REQ-016) | P0 | #26 |
| #121 Platform CLI: create (hydrate), list, attach, delete with protection (REQ-015) | P0 | #113, #120, #123, #112 |
| #118 Dry-run orphan sweep | P1 | #113, #121 |

Exit: offline tests pass against fixtures (positive and negative), including every deletion-protection refusal in the REQ-015 rule and acceptance only with the explicit override flag; a code-location check shows no experiment-specific names or imports; the retention decision and the owner's `allow_driver_config` statement are recorded; in a disposable namespace two sandboxes are created and hydrated, Herdr is restarted and both reattach to their own panes (live).

### R3 Usable agent sessions
| Item | Pri | Depends on |
|---|---|---|
| #25 Native remote Herdr access (REQUIRED, REQ-007) | P0 | #123 |

Exit: a fresh authorized remote client runs `herdr --remote` (or the native client over the chosen private path) and attaches to a running session without user-visible `kubectl`, reconnects, and an unauthorized client is rejected (live); no install, stop or update branch is reachable against the live server.

### R4 Operability
| Item | Pri | Depends on |
|---|---|---|
| #114 Status and observability (with #16) | P1 | #119, #121 |
| #122 Smoke and regression suite | P1 | #113, #121 |
| #110 Rollback with sandboxes attached | P1 | #123, #122 |

Exit: the `status` command exits non-zero on a missing registration or cross-wired pane; the smoke suite passes after the first deployment and is a checklist item for every image bump (graceful restart and image upgrade with two sandboxes, per-sandbox results); a rollback result (pass or fail, with owner disposition) is recorded.

## Dependency graph

```mermaid
graph LR
  I8["#8"]
  I20["#20"]
  I25["#25"]
  I26["#26"]
  I33["#33"]
  I109["#109"]
  I110["#110"]
  I111["#111"]
  I112["#112"]
  I113["#113"]
  I114["#114"]
  I115["#115"]
  I116["#116"]
  I118["#118"]
  I119["#119"]
  I120["#120"]
  I121["#121"]
  I122["#122"]
  I123["#123"]
  I124["#124"]
  I125["#125"]
  I123 --> I110
  I122 --> I110
  I121 --> I111
  I122 --> I111
  I26 --> I112
  I120 --> I26
  I112 --> I121
  I119 --> I114
  I121 --> I114
  I121 --> I115
  I109 --> I116
  I113 --> I118
  I121 --> I118
  I113 --> I121
  I120 --> I121
  I123 --> I121
  I113 --> I122
  I121 --> I122
  I119 --> I123
  I120 --> I123
  I114 --> I124
  I33 --> I124
  I122 --> I125
  I123 --> I125
  I123 --> I25
  I123 --> I8
  I33 --> I8
  I112 --> I8
  I25 --> I20
```

## Hardening (post-MVP)
| Item | Pri | Depends on |
|---|---|---|
| #116 Attach-only broker study | P1 | #109 |
| #109 Spend estimate gap | P1 | none |
| #117 Restore ptrace default | P1 | none |
| #33 Backup of sandbox, Herdr and gateway state | P1 | none |
| #13 Node drain test | P1 | none |
| #15 Single-writer guard | P1 | none |
| #124 Gateway standing audit and backup (REQ-017 hardening; upgrade runbook moves to #123) | P2 | #114, #33 |
| #14 Config reload | P2 | none |
| #18 Argo webhook latency | P2 | none |
| #22 Ovis sidecar hardening | P2 | none |

## Process
| Item | Pri | Depends on |
|---|---|---|
| #108 Restoration gate redesign | P1 | none |
| #105 FIND-115 wall clock | P2 | none |
| #29 Signing-key isolation | P1 | none |

## Research (unvalidated hypotheses)

All are authorization-gated and not authorized to run now. M3 was DEMONSTRATED at D-T5b (upgrade, about 12 s outage) and was not measurable at D-T4a (graceful restart, about 2.4 s against the 3 s gate).
| Item | Pri | Depends on |
|---|---|---|
| #125 Failure modes beyond EXP-009 | P1 | #122, #123 |
| #107 M3 gate and unitemized measures | P2 | none |
| #111 N>2 sandboxes | P2 | #121, #122 |
| #115 Thin Herdr plugin | P2 | #121 |
| #8 Full-cluster hibernation (REQ-012) | P2 | #123, #33, #112 |
| #20 Phone access | P2 | #25 |
| #21 Browser services transport | P2 | none |
| #11 EXP-001 deferred items | P2 | none |
| #24 Focus hazard and stall tolerance | P2 | none |
| #36 Longhorn RWX race | P2 | none |

## Tracked elsewhere / closing

- Superseded and closed (owner decision, 2026-12-12), scope preserved in the replacement issue: #10, #17, #23, #27 by #120; #31, #34 by #112. They are closed, not folded as sub-scope, and are not dependencies.
- Closed by the orchestrator after this PR merges, with disposition notes and historical verdicts preserved: #39 (EXP-008) and #70 (EXP-009). #74 and #102 close with this PR.
- EXP-009 closeout (owner-directed): #72, #73, #79, #93 (already closed, criteria met; FIND-110 referenced by #107) and #97 (superseded by #113) are already closed. #16 is implemented by #114 and stays open until then.
- Epic #1: owner decides closure.

## Definition of MVP done

The goal (owner): a Kubernetes-hosted Herdr usable for real daily development with multiple independent coding agents, persistent Herdr state, remote attachment, repository workflows and agent continuity across Herdr upgrades. **Owner-specified items** (2026-12-12) are unmarked; items marked **[agent-proposed, for owner confirmation]** were added by the agent to complete the list. Each item is traced to requirements and issues. Criteria are targets (HYP) until a recorded run; (live) criteria need separate owner authorization.

- [ ] **Deployment.** Herdr deployed by GitOps from pinned digests in a non-experiment namespace, egress limited to gateway and IdP, Herdr state (session metadata, pane registrations) on a PVC that survives pod restart (REQ-002, REQ-003; #123, #119).
- [ ] **Multiple independent agents.** At least two sandboxes, each with its own agent process, conversation and per-sandbox PVC, run concurrently and an agent conversation resumes after a sandbox pod restart (REQ-001, REQ-009, REQ-011; #120, #122).
- [ ] **Continuity across Herdr upgrades.** Both sandboxes reattach to their own panes after a Herdr restart and after an image upgrade, no cross-wiring, input usable, recorded per sandbox (REQ-009, REQ-006; #122). Rollback result recorded with an owner disposition (#110). **[agent-proposed: a rollback failure does not block MVP done]**
- [ ] **Remote attachment (required).** A fresh authorized client uses native `herdr --remote` (or the native client over a private path), with no user-visible `kubectl`; unauthorized access is rejected (REQ-007; #25). **[agent-proposed: reconnect keeps pane identity]**
- [ ] **Operator lifecycle.** A user creates, lists, attaches to and deletes sandboxes with the platform CLI from a remote client using documented steps (REQ-015; #121, #25); status reports registration state (#114). **[agent-proposed: the orphan sweep is available in dry-run (#118)]**
- [ ] **End-to-end Git workflow.** Hydrate a repository into a sandbox, edit, commit, push, delete and recreate, and recover the committed work in a fresh sandbox (REQ-016, REQ-003, REQ-008; #112, #26, #121).
- [ ] **Deletion protection.** The CLI refuses to delete per the rule in REQ-015 (uncommitted changes, untracked files, stashes, unpushed commits, in-progress merge/rebase, undeterminable state: fail closed); discarding requires `--discard-unpushed-work`; every refusal path is tested (REQ-016, REQ-015; #121, #112). The stash and merge/rebase cases are orchestrator defaults for owner confirmation.
- [ ] **Scoped repository credentials (required).** Credentials are delivered per sandbox or per repository, least privilege, short-lived where possible, never baked into images or committed (REQ-008; #26).
- [ ] **No experiment dependencies.** MVP tooling lives outside `experiments/` and contains no exp008d/exp009 names, sandbox-name schemes, RUN ids, harness scripts or experiment namespaces; experiment harnesses are neither imported nor wrapped (REQ-015; #121, #123, #120, #122).
- [ ] **Gateway operations minimum.** A documented upgrade procedure and the credential lifecycle (REQ-017; #123, #119). #123 absorbing the upgrade runbook is an orchestrator default; the owner may override. Standing audit and backup are hardening (#124).
- [ ] **Accepted residual risks.** **[agent-proposed, for owner confirmation]** Ships with the Herdr identity at OpenShell role `user` and the node-wide ptrace_scope=1 relaxation as known residual risks (#116, #117); the owner records acceptance.
- [ ] **Evidence discipline.** Every (live) criterion has an owner-authorized run record; unvalidated items stay labelled HYP.
- [ ] **MVP acceptance (final step; depends on #25, #121, #26, #112).** (live) From a remote client: hydrate, edit, commit, push, delete, recreate and recover the commit in a fresh sandbox, with deletion protection refusing an unpushed workspace.
