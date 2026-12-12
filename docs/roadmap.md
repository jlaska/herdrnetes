# MVP implementation roadmap

*Agent-generated (Claude Code); written on the owner's instruction of 2026-12-12. A proposal for owner review; it changes no ADR or requirement status.*

## Purpose

Move from experimentation to building a usable Kubernetes-hosted Herdr platform. This roadmap orders issue-driven work, separates the MVP from hardening, process and research, and gives each milestone measurable exit criteria. Tracking epic: #126. Milestones are named R0 to R4 so they do not collide with the measurement IDs M1 to M6 of EXP-008/EXP-009.

## Principles

- **Target architecture:** [ADR-0002](decisions/ADR-0002-openshell-owned-execution.md) (accepted by the owner 2026-12-12, effective on merge of the convergence PR): OpenShell owns the agent process, the agent owns its conversation, Herdr is a disposable client attached through `hn-attach`, each sandbox owns its default PVC and Git push is the durability path.
- **Evidence labels:** DEM (demonstrated, scope stated: one RUN, N=2, n=1), DECIDED (owner-accepted), HYP (hypothesis). Acceptance establishes feasibility, not production readiness. Historical EXP-008/EXP-009 verdicts are preserved and never reclassified.
- **Live work needs authorization:** any live, cluster, gateway, security-policy or credential step needs separate explicit owner authorization per [AGENTS.md](../AGENTS.md). Nothing here grants it; criteria marked (live) in issues are gated. Experiment-style items (rollback, N>2, W1, M3 window, restoration runs) are not authorized to run now.
- **Categories:** mvp, hardening (post-MVP), research (unvalidated hypotheses), process.
- **Priorities.** MVP items: P0 = on the MVP critical path (deploy, then CLI, then a usable agent session); P1 = MVP-required but not blocking the deploy path. Hardening, research and process items: P1 = first post-MVP wave; P2 = later. Every dependency of a P0 item is itself P0. Epic #1 has no priority (a tracker).

## MVP milestones

### R0 Hygiene
| Item | Pri | Depends on |
|---|---|---|
| #38 Sanitize private address | P0 | none |
| #113 Live-shape fixtures | P0 | none |

Exit: evidence scan reports 0 unreviewed private-range addresses; fixture suite passes and rejects one deliberately wrong stub.

### R1 Deployable Herdr
| Item | Pri | Depends on |
|---|---|---|
| #119 Gateway credential lifecycle | P0 | none |
| #120 Agent sandbox image and profile (folds #10, #17, #23, #27) | P0 | none |
| #123 GitOps Herdr deployment | P0 | #119, #120 |

Exit: Herdr runs from GitOps in a non-experiment namespace with image digests pinned, drift check clean and egress denied except to gateway and IdP (live negative test); image build reproducible by digest; credential rotation rehearsed on a disposable credential (live).

### R2 Sandbox lifecycle CLI
| Item | Pri | Depends on |
|---|---|---|
| #121 Platform CLI | P0 | #113, #120, #123 |
| #118 Dry-run orphan sweep | P1 | #113, #121 |

Exit: offline tests pass against fixtures (positive and negative); in a disposable namespace two sandboxes are created, Herdr is restarted and both reattach to their own panes (live); dry-run sweep makes zero mutating calls.

### R3 Usable agent sessions
| Item | Pri | Depends on |
|---|---|---|
| #25 Remote access (offline evaluation first) | P0 | #123 |
| #26 Git credential delivery to sandboxes | P1 | none |
| #112 Retention, hydration, PVC decision (folds #31, #34) | P1 | #26 |

Exit: a fresh remote client attaches to a running session and reconnects with unchanged pane identity, and unauthorized access is rejected (live); the retention decision and the owner's `allow_driver_config` statement are recorded; push-before-delete is enforced or warned in a test.

### R4 Operability
| Item | Pri | Depends on |
|---|---|---|
| #114 Status and observability (with #16) | P1 | #119, #121 |
| #122 Smoke and regression suite | P1 | #113, #121 |
| #110 Rollback with sandboxes attached | P1 | #123, #122 |

Exit: the `status` command exits non-zero on a missing registration or cross-wired pane; the smoke suite passes after the first deployment and is a checklist item for every image bump; a rollback result (pass or fail, with owner disposition) is recorded.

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
| #124 Gateway standing audit and backup | P2 | #114, #33 |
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

- Close with the EXP-009 closeout (owner-directed): #70, #72, #73, #74 (convergence issue), #79, #93 (criteria met; FIND-110 is referenced by #107) and #97 (superseded by #113).
- Folded: #31 and #34 into #112; #10, #17, #23, #27 into #120 (sub-scope, not dependencies).
- #102: closes once the convergence PR documents the credential-expiry rule; #119 applies it. Epic #1: owner decides closure.

## Definition of MVP done

- [ ] Herdr deployed by GitOps from pinned digests with egress limited to gateway and IdP (#123, #119).
- [ ] A user creates, attaches and deletes a sandbox with the platform CLI from a remote client, using documented steps (#121, #25).
- [ ] The agent image is reproducible and an agent conversation resumes after a sandbox pod restart (#120).
- [ ] At least two sandboxes reattach to their own panes after a Herdr restart and after an image upgrade, no cross-wiring, input usable, recorded per sandbox (#122).
- [ ] The status command reports registration state (#114); the orphan sweep is available in dry-run (#118).
- [ ] Repository retention and Git credential delivery are decided and push-before-delete is tested (#112, #26).
- [ ] Rollback result recorded with an owner disposition; a failure does not block MVP done (#110).
- [ ] Ships with the Herdr identity at OpenShell role `user` and the node-wide ptrace_scope=1 relaxation as accepted residual risks, recorded by the owner (#116, #117).
- [ ] Every (live) criterion above has an owner-authorized run record; unvalidated items stay labelled HYP.
