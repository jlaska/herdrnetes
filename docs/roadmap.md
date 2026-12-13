# MVP implementation roadmap

*Agent-generated (Claude Code). First written on the owner's instruction of 2026-12-12, and the owner authorized that merge on 2026-12-12. **Restructured the same day on the owner's MVP definition update of 2026-12-12**: delivery hierarchy, phase milestones, dependencies and an expanded Definition of MVP done. The owner accepted the restructure, including the detail of REQ-009 and REQ-018 to REQ-021, and authorized its squash merge (PR #148, 2026-12-12). **Owner decisions of 2026-12-12 (second instruction):** MVP-D3 to MVP-D10 defaults approved, with qualifications on D3, D4 and D8 (see [Owner decisions](#owner-decisions)). **MVP-D1 and MVP-D2 decided the same day:** D1, the sshd sidecar exposed on the existing private load-balancer pool; D2, option B (in-pod provisioner; ADR-0003 proposed, pending owner acceptance). The MVP user population is a single trusted operator. Owner decisions recorded here: ADR-0002 accepted as the target MVP architecture; REQ-015 to REQ-017 agreed; REQ-018 to REQ-021 and the REQ-007/REQ-009 MVP scopes specified (see [requirements](requirements.md), where the agent-proposed detail in each row is marked). Items marked as orchestrator defaults or agent-proposed still await owner confirmation.*

## Purpose

Move from experimentation to a usable Kubernetes-hosted Herdr platform. The roadmap orders the issue-driven work and separates the MVP from post-MVP hardening, capability, process and research. Each phase milestone has measurable exit criteria, and every MVP item has offline and live acceptance criteria. The repository and its GitHub issues are meant to be enough for an agent with no earlier conversation context to execute the MVP. Tracking epic: [#126](https://github.com/jlaska/herdrnetes/issues/126); post-MVP epic: #146. Milestones are named R0 to R4 so that they do not collide with the measurement IDs M1 to M6 of EXP-008/EXP-009.

## The MVP in one paragraph (owner, 2026-12-12)

A Kubernetes-hosted Herdr used for real daily development. The user reaches it with **native Herdr remote access** over the simplest secure transport that upstream Herdr supports. No OpenSSH sidecar or Tailscale dependency is assumed in advance. **Starting an agent transparently provisions an OpenShell sandbox**, then **hydrates the repository, delivers a scoped credential, launches the agent and attaches it** to a Herdr pane. **Several agents run independently in one Herdr workspace**. Agents use **scoped Git credentials** for end-to-end repository workflows, and they **continue across Herdr disconnects, restarts and upgrades**. Sandboxes are **cleaned up safely**, and the platform has **operational diagnostics**. The deployment stays **extensible**. A configurable Helm distribution is post-MVP.

## Principles

- **Target architecture:** [ADR-0002](decisions/ADR-0002-openshell-owned-execution.md) (accepted by the owner 2026-12-12). OpenShell owns the agent process and the agent owns its conversation. Herdr is a disposable client attached through `hn-attach`. Each sandbox owns its default PVC, and Git push is the durability path. Herdr never creates, stops or deletes sandboxes (decision 1). Transparent agent start (REQ-018) is built within that rule unless the owner accepts an amendment (MVP-D2).
- **Evidence labels:** DEM (demonstrated, scope stated: one RUN, N=2, n=1), DECIDED (owner-accepted), HYP (hypothesis). Acceptance establishes feasibility, not production readiness. Historical EXP-008/EXP-009 verdicts are preserved and never reclassified.
- **Live work needs authorization:** any live, cluster, gateway, security-policy or credential step needs separate, explicit owner authorization per [AGENTS.md](../AGENTS.md), recorded for the specific scope and run. Nothing here grants it. Criteria marked (live) in issues are gated. Follow the #102 credential-expiry rule: record the expiry of every carried credential and authorize no live run within 24 h of it. Experiment-style items (N>2, W1, M3 window, restoration runs) are post-MVP research and are not authorized.
- **MVP tooling is a product component (owner, 2026-12-12).** It lives outside `experiments/` and carries no exp008d/exp009 workspace names, sandbox-name schemes, RUN ids, harness scripts or experiment namespaces. Experiment harnesses are not imported or wrapped. Fixtures (#113) are copied from observed live shapes, not linked to harness code (REQ-015).
- **Categories (labels):** `mvp`, `hardening`, `research`, `process`; `enhancement` for post-MVP capability. `needs-owner-decision` marks an issue whose closure needs an owner decision; offline evaluation proceeds.
- **Glossary.** *Herdr workspace*: a Herdr session workspace holding tabs and panes (REQ-019). *Gateway workspace*: the OpenShell gateway namespace for sandboxes, passed as `--workspace` (never `default`). *Agent*: one agent process, owned by one OpenShell sandbox, attached to one Herdr pane.
- **Priorities.** MVP items: **P0 = required for MVP done**, meaning the MVP acceptance issue depends on it, directly or transitively. P1 = an MVP-supporting tracker or sub-item that does not gate acceptance (#138; #16, a sub-issue of #114). Post-MVP items: P1 = first post-MVP wave; P2 = later. Every blocker of a P0 item is itself P0. The graph is acyclic.

## Delivery hierarchy

- **Epic [#126](https://github.com/jlaska/herdrnetes/issues/126)** (MVP). Its GitHub **sub-issues** are the MVP work items below. Some items have their own sub-issues (#25: #140, #142; #114: #16).
- **Milestones** R0 to R4 are the delivery phases. Every MVP issue is in exactly one milestone. Post-MVP issues are in the `Post-MVP` milestone.
- **Dependencies** are recorded as GitHub issue dependencies ("blocked by") and repeated in each issue's Delivery block. A blocker gates the dependent issue's **(live) criteria and closure**. Offline implementation may proceed against `platform/contract/` and fakes before its blockers close (design of record, decision 11, PR #130).
- **Epic #146** holds hardening, capability (Helm), process and research items as sub-issues. Epic #1 (architecture discovery) is historical; the owner decides its closure.

### How an agent picks up MVP work

1. Read AGENTS.md, this roadmap, [requirements](requirements.md) and ADR-0002, then the issue and its Delivery block.
2. Take an issue whose offline criteria you can do now. Blockers gate (live) criteria and closure, and offline work may proceed against `platform/contract/` and fakes (design-of-record decision 11, an orchestrator default). An issue labelled `needs-owner-decision` is open for offline evaluation. Do not implement beyond its stated default until the owner records the decision.
3. Never run a (live) criterion without an owner authorization record for that run.
4. Check main and the open PRs before writing code. The offline implementation stack is merged (see [Offline implementation PR stack](#offline-implementation-pr-stack-merged-2026-12-12)). Build on main and on the PR that owns the paths, and do not duplicate it.
5. Close nothing yourself: open a PR, link it in the issue, and report to the owner.

## MVP milestones

Columns: **Blocked by** = GitHub dependencies; **Offline** = agent work now; **Live** = owner-authorized runs. The status of the implementation PRs is in [Offline implementation PR stack](#offline-implementation-pr-stack-merged-2026-12-12).

### R0 Foundation and decisions
| Item | Pri | Blocked by | Offline | Live |
|---|---|---|---|---|
| #38 Sanitize private identifiers (PR #128) | P0 | none | scanner, sanitization | none |
| #113 Live-shape fixtures and stub fidelity (PR #130) | P0 | none | fixtures, negative control | none (captures come from later live runs) |
| #138 Post-implementation follow-ups (tracker; PR #139) | P1 | none | items re-homed (below) | none |
| #140 Select the simplest supported secure transport for native remote (decision MVP-D1) | P0 | none | pinned-source evaluation, decision record | none |
| #141 Agent start entry point and provisioning identity (decision MVP-D2) | P0 | none | analysis; a proposed ADR only if ADR-0002 decision 1 must change | none |

Exit: the evidence scan reports 0 unreviewed real private-range addresses, and synthetic test data keeps its test semantics (#38 owner decision, 2026-12-12; no history rewrite). The fixture suite passes and rejects a deliberately wrong stub. The owner has recorded MVP-D1 and MVP-D2. The design of record (`docs/design/mvp-platform.md`, PR #130) reflects them: decision 7 (transport) and decision 1 (where `hn` runs). If MVP-D2 chooses provisioning from inside Herdr, a proposed ADR amending ADR-0002 decision 1 is accepted first. #138's items have a home issue each.

### R1 Deployable platform
| Item | Pri | Blocked by | Offline | Live |
|---|---|---|---|---|
| #119 Gateway credential lifecycle (REQ-017) | P0 | none | runbook, expiry check, rc 13 test | rotation rehearsal on a disposable credential |
| #120 Agent sandbox image and provider profile | P0 | none | reproducible build, validator, launcher modes | resume after sandbox pod restart; Codex resume |
| #123 GitOps Herdr deployment, gateway upgrade runbook, deployment extensibility (REQ-002, REQ-017, REQ-021) | P0 | #119, #120 | manifests, policy tests, overlay/component boundary | Argo sync, drift check, egress negative test, state PVC survives restart |
| #142 Herdr server as a session leader (sub-issue of #25) | P0 | none | local Podman rehearsal, entrypoint change with tests | none; closes on offline criteria (the live check is a #25 criterion) |

Exit: Herdr runs from GitOps in a non-experiment namespace with image digests pinned, a clean drift check and egress denied except to gateway and IdP (live negative test). The Herdr state PVC persists across a pod restart (live). The image build is reproducible by digest and free of experiment-specific names. Environment-specific values live only in overlays or components, and the base renders with no cluster identifiers and no remote-access transport (offline test). Credential rotation has been rehearsed on a disposable credential (live). The gateway, controller and RuntimeClass upgrade runbook is committed. The server-as-session-leader rehearsal passes.

### R2 Agent start flow and repository workflow
| Item | Pri | Blocked by | Offline | Live |
|---|---|---|---|---|
| #26 Scoped Git credential delivery (REQ-008; decision MVP-D3) | P0 | #120 | decision record, fake-issuer tests, delivery interface | credential spike (proxy substitution for Git), push to a disposable repository, unrelated repository denied |
| #112 Retention and hydration (REQ-016) | P0 | #26 | decision record, hydration design, protection rules on #121 | (only if option B) W1, not authorized |
| #121 Platform CLI lifecycle primitives and deletion protection (REQ-015, REQ-020; MVP-D5) | P0 | #113, #120, #123, #112 | fixture tests, every refusal path, `--confirm`, no-leak delete | happy path, end-to-end Git workflow with recovery in a fresh sandbox |
| #143 Transparent agent start (REQ-018) | P0 | #141, #121, #112, #26 | one-action flow, step-order and failure-injection tests; no kubectl call with `herdr.access = remote` | start an agent on a disposable repository from the operator workstation |
| #144 Multiple independent agents per Herdr workspace (REQ-019; MVP-D7) | P0 | #143 | naming, dedupe, isolation of mutating calls, three-sandbox fixtures | two concurrent agents in one workspace, a third started and deleted while they continue |

Exit: offline tests pass against fixtures, positive and negative. They cover every deletion-protection refusal in the REQ-015 rule (accepted only with the explicit override), every injected failure in the start flow (nothing unreported is left), and the isolation of one agent's mutating calls from another's. A code-location check finds no experiment-specific names or imports. The retention decision and the owner's `allow_driver_config` statement are recorded. In a disposable namespace, and from the operator workstation in one action each, two agents start in one Herdr workspace. Each is hydrated with a scoped credential, commits and pushes, and the work is recovered in a fresh sandbox after delete and recreate (live). Until #25 is done, Herdr pane operations may use the documented operator-only `kubectl exec` fallback (`herdr.access = kubectl`, design-of-record decision 1). Starting agents from a remote client with no Kubernetes credential is proven in R3/R4 (#25, #145).

### R3 Remote access and continuity
| Item | Pri | Blocked by | Offline | Live |
|---|---|---|---|---|
| #25 Native remote Herdr access (REQ-007) | P0 | #123, #140, #142 | optional transport component and policy tests per MVP-D1 | authorized client attaches; unauthorized rejected; client disconnect and reconnect keep panes and agents (owned here); no install/stop/update branch; no `detached_server_daemon` prompt |
| #122 Smoke, regression and continuity suite (REQ-009, REQ-019) | P0 | #113, #121, #144, #25 | fixture mode end to end (PR #139) | graceful restart, forced deletion, image upgrade, attach-child loss, with several agents in one workspace; re-runs the #25 reconnect check as a regression item |
| #110 Rollback with sandboxes attached (MVP-D8) | P0 | #123, #122 | written prediction | rollback result recorded with an owner disposition |

Exit: a fresh authorized remote client attaches with native `herdr --remote` over the transport chosen in MVP-D1, with no user-visible `kubectl` and no Kubernetes credential. An unauthorized client is rejected. No install, stop or update branch is reachable against the live server. After a client disconnect and reconnect, after an attach child is lost within the retry budget, after a graceful restart, after a forced pod deletion and after an image upgrade, every agent in the workspace is still running and its pane reattaches to the same sandbox, with input usable and no cross-wiring, recorded per agent (live). A rollback result is recorded with an owner disposition (live).

### R4 Operations and MVP acceptance
| Item | Pri | Blocked by | Offline | Live |
|---|---|---|---|---|
| #114 Status and operational diagnostics (REQ-020; sub-issue #16) | P0 | #119, #121 | `hn status`, `hn doctor` (PR #139), exit codes, troubleshooting runbook | same results against a disposable namespace |
| #118 Safe cleanup: orphan detection (REQ-020; MVP-D9) | P0 | #113, #121 | dry-run never mutates; detects leaked sandboxes, providers, PVC-bearing objects, pane registrations | after deletes, the sweep reports no orphans |
| #145 MVP acceptance: end-to-end live validation run | P0 | #143, #144, #25, #122, #110, #114, #118, #123, #119, #38 | acceptance runbook, authorization record template, evidence table per Definition-of-done item | the whole Definition of MVP done, from a remote client with no Kubernetes credential |

Exit: `hn status` exits non-zero on a missing registration or a cross-wired pane. `hn doctor` reports configuration and consistency faults. The orphan sweep finds no leaks after deletes. The owner accepts the acceptance-run evidence and checks off the Definition of MVP done in #126.

## Dependency graph (MVP)

Arrows point from blocker to dependent. Post-MVP dependencies are in the post-MVP tables.

```mermaid
graph LR
  I38["#38"]
  I113["#113"]
  I138["#138"]
  TR["#140"]
  SD["#141"]
  I119["#119"]
  I120["#120"]
  I123["#123"]
  SL["#142"]
  I26["#26"]
  I112["#112"]
  I121["#121"]
  ST["#143"]
  MU["#144"]
  I25["#25"]
  I122["#122"]
  I110["#110"]
  I114["#114"]
  I118["#118"]
  AC["#145"]
  I119 --> I123
  I120 --> I123
  I120 --> I26
  I26 --> I112
  I113 --> I121
  I120 --> I121
  I123 --> I121
  I112 --> I121
  SD --> ST
  I121 --> ST
  I112 --> ST
  I26 --> ST
  ST --> MU
  I123 --> I25
  TR --> I25
  SL --> I25
  I113 --> I122
  I121 --> I122
  MU --> I122
  I25 --> I122
  I123 --> I110
  I122 --> I110
  I119 --> I114
  I121 --> I114
  I113 --> I118
  I121 --> I118
  ST --> AC
  MU --> AC
  I25 --> AC
  I122 --> AC
  I110 --> AC
  I114 --> AC
  I118 --> AC
  I123 --> AC
  I119 --> AC
  I38 --> AC
```

#138 has no dependents (P1 tracker). #38 blocks #145 because the acceptance evidence is published and scanned.

## Owner decisions

**The owner decided MVP-D1 and MVP-D2 on 2026-12-12** after the #140 and #141 evaluations. #141 keeps the `needs-owner-decision` label until the owner accepts ADR-0003. **The owner approved the defaults of MVP-D3 to MVP-D10 on 2026-12-12**, with the qualifications quoted in the Status column; each is also recorded on its home issue. This table is authoritative; the epic copies it.

| ID | Decision | Home | Status (2026-12-12) | Gates |
|---|---|---|---|---|
| MVP-D1 | Native remote transport: the simplest secure transport upstream Herdr supports (owner: no predetermined OpenSSH sidecar or Tailscale) | #140 | **Decided (owner, 2026-12-12): the sshd sidecar (E2), exposed by a Service on the cluster's existing private load-balancer pool (X1).** Clients are on the LAN and the pool is private by construction; there is no Tailscale or overlay dependency. The evaluation recommended sshd in the Herdr container; the owner chose the runner-up. Record: PR #151 | #25, the remote-access component of #123/PR #132 |
| MVP-D2 | Agent start entry point and provisioning identity | #141 | **Decided (owner, 2026-12-12): option B, an in-pod provisioner.** A native Herdr trigger asks a separate provisioner holding create authority. This amends ADR-0002 decision 1 through ADR-0003, which is **Proposed, pending owner acceptance**, and pulls #115 into the MVP. The MVP user population is a single trusted operator. The evaluation recommended A′, `hn` on the workstation. Record: PR #150 | #143 |
| MVP-D3 | Git credential mechanism | #26 | **Approved with qualification.** A per-sandbox OpenShell provider holding a single-repository token with its expiry recorded, pending a live spike of proxy substitution for Git. Fallback: credential-helper delivery with the exposure documented. Owner qualification: **no automatic fallback to agent-readable raw credentials**; any such mode is an explicit operator choice, never a silent fallback | #26 (live), #112, #143 |
| MVP-D4 | Accepted residual risks: Herdr identity at OpenShell role `user`; node-wide `ptrace_scope=1` | #126 | **Approved with qualification.** Ship with both, recorded as residual risks (#116, #117 post-MVP). Owner qualification: the residual risks are **accepted temporarily, for the trusted MVP** | MVP done |
| MVP-D5 | Deletion-protection details beyond the owner rule: refuse on stash and in-progress merge/rebase; the override also needs `--confirm <exact name>`; a local audit line (timestamp, name, probe verdict, hash; no repository content) suffices | #121 | **Approved** as stated (each has an offline criterion on #121) | #121 |
| MVP-D6 | Image publication, installing the `deploy/ci-proposed/` workflows (the agent token has no `workflow` scope), manual first Argo sync | #123 (with #120) | **Approved:** the owner performs them | R1 live |
| MVP-D7 | Acceptance N for REQ-019 | #144 | **Approved:** two concurrent agents in one Herdr workspace, plus a third started and deleted while the two continue | #144 (live), #145 |
| MVP-D8 | A rollback failure is a recorded result and does not block MVP done | #110 | **Approved with qualification.** Owner qualification: **a rollback failure requires an explicit owner disposition**, recorded on #110 before MVP done | #110 |
| MVP-D9 | Cleanup scope: dry-run sweep plus one-at-a-time protected delete; no bulk deletion in the MVP | #118 | **Approved** as stated | #118 |
| MVP-D10 | The gateway, controller and RuntimeClass upgrade runbook lives in #123 (not a new issue) | #123 | **Approved** as stated | #123 |

## Offline versus live validation

- **Offline** (agent work, no authorization): code, manifests, images built locally, fixture-replay and real-git tests, lints, publication scan, runbooks, decision records, pinned-source research. A local Podman rehearsal (#142) is offline, but the session permission system has blocked it before, so the owner may need to allow it or run it.
- **Live** (owner authorization record per run): anything that touches the cluster, the gateway, Argo CD, an IdP, a tailnet or network exposure, a real credential or provider, a real Git host, or model spend.

### Live validation sequence

This sequence comes from #138. It is a suggested order, and each step needs its own authorization record and the #102 expiry check. The issue's (live) criteria are the contract.

1. Owner publishes the agent and Herdr images (and any transport image that MVP-D1 requires), records the digests in `deploy/images.lock.yaml`, and installs the `deploy/ci-proposed/` workflows (MVP-D6).
2. #123: deploy with Argo CD, manual sync, in a non-experiment namespace; drift check; egress negative test; state PVC survives a restart.
3. #119: rotation rehearsal on a disposable credential.
4. #121: `hn` happy path in a disposable namespace, from the operator workstation (operator-only `kubectl exec` fallback for pane operations until #25). Capture fixtures from live output for #113 and #121: empty `sandbox list`, not-found text, principal query, Herdr pane id and rename forms, read verbs for the mutating classifier.
5. #26 and #112: credential spike (does proxy substitution work for Git over HTTPS?), then the end-to-end Git workflow with recovery in a fresh sandbox.
6. #143 and #144: transparent start of two agents in one workspace, and a third started and deleted (operator workstation).
7. #25: remote access over the MVP-D1 transport, including client disconnect and reconnect, and no `detached_server_daemon` prompt (#142).
8. #122: smoke and continuity suite (restart, forced deletion, upgrade, attach-child loss; reconnect regression).
9. #110: rollback result with an owner disposition.
10. #114 and #118 against the live namespace, then #145 from a remote client with no Kubernetes credential.

## Offline implementation PR stack (merged 2026-12-12)

All are agent-generated, offline-only and independently reviewed. On the owner's instruction of 2026-12-12, the agent squash-merged #128 and the stack #130 to #139 in dependency order. Each merge followed an independent review against the revised requirements and MVP-D3..D10, with no blocker found. Both MAJOR findings were fixed in PR #139, and the minor items were filed on #114, #118, #121 and #123. At every merge step, `tools/check.sh` passed on exactly the merged tree. Merging is not live verification: every (live) criterion remains open.

| PR | Issues | Content |
|---|---|---|
| #128 | #38 | Sanitization and private-identifier scanner |
| #129 | #25 | Stage 1 remote-access research (input to MVP-D1; its sidecar-plus-Tailscale recommendation is no longer presumed). **Open**: superseded as the MVP-D1 record by PR #151 (#140) |
| #130 | #113, #121 | Design of record `docs/design/mvp-platform.md`, contracts, fixture stubs, lints, `hn` skeleton |
| #131 | #119 | Credential lifecycle |
| #132 | #123, #25 | GitOps deployment, Herdr image, remote-access kustomize component (sidecar; to be revisited under MVP-D1) |
| #136 | #112, #26 | Repository hydration, push-before-delete probe, Git credential delivery record |
| #135 | #120 | Agent image |
| #134 | #121, #118 | `hn` CLI and `hn-attach` |
| #133 | #114, #122, #110, #16 | Status, smoke, rollback |
| #137 | integration | Cross-workstream wiring |
| #139 | #138, #122, #114 | Smoke fixture mode end to end, `hn doctor` |

Merged in this order: #128, then #130, #131, #132, #136, #135, #134, #133, #137, #139. When MVP-D1 and MVP-D2 are recorded, update the design of record (decisions 1 and 7) and the remote-access component in a follow-up PR under #140 / #141, not by rewriting merged history.

## Post-MVP (epic #146, milestone Post-MVP)

Not started before MVP done unless the owner pulls an item in.

### Capability
| Item | Pri | Depends on |
|---|---|---|
| #147 Configurable Helm distribution (REQ-021 Future) | P1 | #123 |

### Hardening
| Item | Pri | Depends on |
|---|---|---|
| #116 Attach-only broker study (REQ-014; also relevant to MVP-D2 option B) | P1 | #109 |
| #109 Spend estimate gap | P1 | none |
| #117 Restore ptrace default (REQ-013) | P1 | none |
| #33 Backup of sandbox, Herdr and gateway state | P1 | none |
| #13 Node drain test | P1 | none |
| #15 Single-writer guard | P1 | none |
| #124 Gateway standing audit and backup (REQ-017 hardening; upgrade runbook is in #123) | P2 | #114, #33 |
| #14 Config reload | P2 | none |
| #18 Argo webhook latency | P2 | none |
| #22 Ovis sidecar hardening | P2 | none |

### Process
| Item | Pri | Depends on |
|---|---|---|
| #108 Restoration gate redesign | P1 | none |
| #29 Signing-key isolation (FIND-055) | P1 | none |
| #105 FIND-115 wall clock | P2 | none |

### Research (unvalidated hypotheses; authorization-gated, not authorized)

M3 was DEMONSTRATED at D-T5b (upgrade, about 12 s outage) and was not measurable at D-T4a (graceful restart, about 2.4 s against the 3 s gate).
| Item | Pri | Depends on |
|---|---|---|
| #125 Failure modes beyond EXP-009 | P1 | #122, #123 |
| #107 M3 gate and unitemized measures | P2 | none |
| #111 N>2 sandboxes (scaling beyond REQ-019's MVP acceptance) | P2 | #121, #122 |
| #115 Thin Herdr plugin (relevant to MVP-D2 option B) | P2 | #121 |
| #8 Full-cluster hibernation (REQ-012) | P2 | #123, #33, #112 |
| #20 Phone access | P2 | #25 |
| #21 Browser services transport | P2 | none |
| #11 EXP-001 deferred items | P2 | none |
| #24 Focus hazard and stall tolerance | P2 | none |
| #36 Longhorn RWX race | P2 | none |

## Tracked elsewhere / closing

- Superseded and closed (owner decision, 2026-12-12), scope preserved in the replacement issue: #10, #17, #23, #27 by #120; #31, #34 by #112. They are closed, not folded in as sub-scope, and they are not dependencies.
- Closed with disposition notes and historical verdicts preserved: #39 (EXP-008), #70 (EXP-009), #74, #102.
- EXP-009 closeout (owner-directed): #72, #73, #79, #93 (FIND-110 referenced by #107) and #97 (superseded by #113) are closed. #16 is implemented by #114 and is its sub-issue.
- #138's offline items are re-homed: smoke fixture mode to #122 (PR #139), the server-as-session-leader change to #142, `hn doctor` to #114 (PR #139), classifier read verbs to #121 (after live captures). Its live sequence is now the [Live validation sequence](#live-validation-sequence) above.
- Epic #1: owner decides closure.

## Definition of MVP done

The goal (owner): a Kubernetes-hosted Herdr usable for real daily development, with multiple independent coding agents, persistent Herdr state, native remote access, transparent agent start, repository workflows, continuity across Herdr disconnects, restarts and upgrades, and safe operations. Items are owner-specified (2026-12-12, including the MVP definition update) unless marked **[agent-proposed, for owner confirmation]**. Their measurable detail follows the requirement rows, which mark agent-proposed detail. Each item is traced to requirements and issues. Criteria are targets (HYP) until a recorded run. (live) criteria need separate owner authorization. The final step, #145, demonstrates them together.

- [ ] **Deployment.** Herdr is deployed by GitOps from pinned digests in a non-experiment namespace, with egress limited to gateway and IdP. Herdr state (session metadata, pane registrations) is on a PVC that survives a pod restart (REQ-002, REQ-003; #123, #119).
- [ ] **Deployment extensibility.** Environment-specific values live only in overlays or optional components. The base has no cluster identifiers and assumes no remote-access transport. Extension points are documented. Helm distribution is post-MVP (REQ-021; #123, #147).
- [ ] **Native remote access (required).** A fresh authorized client uses native `herdr --remote` over the simplest secure transport upstream Herdr supports, as chosen in MVP-D1. There is no user-visible `kubectl` and no Kubernetes credential on the client. Unauthorized access is rejected, and no install, stop or update branch is reachable. No OpenSSH sidecar or Tailscale dependency is presumed (REQ-007; #25, #140, #142).
- [ ] **Transparent agent start.** One user action provisions an OpenShell sandbox, hydrates the repository, delivers the scoped credential, launches the agent and attaches a Herdr pane. The user runs no `openshell` or `kubectl` command, and a failure at any step leaves nothing unreported (REQ-018; #143, #141, #121, #112, #26, #120).
- [ ] **Multiple independent agents per Herdr workspace.** Several agents run concurrently in one Herdr workspace, each with its own sandbox, process, conversation, per-sandbox PVC and credential. Starting, deleting or losing one does not affect the others, and an agent conversation resumes after its sandbox pod restarts (REQ-001, REQ-009, REQ-011, REQ-019; #144, #120, #122). Acceptance N per MVP-D7.
- [ ] **Scoped Git credentials and end-to-end repository workflow (required).** Credentials are delivered per sandbox or per repository, least privilege, short-lived where possible, and never baked into images, committed or present in the Herdr pod. An unrelated repository is denied. The workflow hydrates a repository, edits, commits and pushes, deletes and recreates the sandbox, and recovers the committed work in a fresh sandbox (REQ-008, REQ-016, REQ-003; #26, #112, #121, #143).
- [ ] **Continuity across Herdr disconnects, restarts and upgrades.** Every agent in the workspace keeps running and its pane reattaches to its own sandbox, with input usable and no cross-wiring, recorded per agent. This holds after a client disconnect and reconnect, after an attach child is lost within the retry budget, and after a graceful restart, a forced pod deletion and an image upgrade (REQ-009, REQ-006; #122, #25). A rollback result is recorded with an owner disposition (#110). A rollback failure does not by itself block MVP done, but requires an explicit owner disposition (MVP-D8, owner 2026-12-12). The earlier agent-proposed item "reconnect keeps pane identity" is now covered by the owner-specified disconnect requirement.
- [ ] **Safe sandbox cleanup.** Deletion is refused according to the REQ-015 rule: uncommitted changes, untracked files, stashes, unpushed commits, an in-progress merge or rebase, or undeterminable state (fail closed). Discarding requires `--discard-unpushed-work`, and every refusal path is tested. A delete removes the sandbox and its PVC, the per-sandbox credential provider and the pane registration, and touches no other agent. A partial failure reports the exact leftovers. A dry-run sweep detects orphans (REQ-015, REQ-016, REQ-020; #121, #118, #112). The stash and merge/rebase cases, `--confirm` and the audit line are MVP-D5, and there is no bulk orphan deletion in the MVP (MVP-D9); both approved by the owner 2026-12-12.
- [ ] **Operational diagnostics.** `hn status` reports sandbox phase, registration, reattach and cross-wiring per agent, and exits non-zero on a fault. `hn doctor` reports configuration and consistency faults (workspace mismatch, image digest drift, credential expiry). A troubleshooting runbook is keyed by exit code (REQ-020; #114, #16).
- [ ] **Operator lifecycle.** A user lists, attaches to and deletes agents with the platform CLI from a remote client using documented steps (REQ-015; #121, #25).
- [ ] **No experiment dependencies.** MVP tooling lives outside `experiments/` and contains no exp008d/exp009 names, sandbox-name schemes, RUN ids, harness scripts or experiment namespaces. Experiment harnesses are neither imported nor wrapped (REQ-015; #121, #123, #120, #122).
- [ ] **Gateway operations minimum.** A documented upgrade procedure and the credential lifecycle (REQ-017; #123, #119). #123 holds the upgrade runbook (MVP-D10, approved 2026-12-12). Standing audit and backup are hardening (#124).
- [ ] **Accepted residual risks.** **(MVP-D4, approved 2026-12-12: accepted temporarily for the trusted MVP)** The MVP ships with the Herdr identity at OpenShell role `user` and the node-wide `ptrace_scope=1` relaxation as known residual risks (#116, #117), and the owner's temporary acceptance is recorded on #126. The authority of a remote-access login, as stated by #140, is recorded with them.
- [ ] **Evidence discipline.** Every (live) criterion has an owner-authorized run record, and unvalidated items stay labelled HYP.
- [ ] **MVP acceptance (final step; #145).** (live) From a remote client over the chosen transport: start agents transparently, several in one workspace; hydrate, edit, commit and push; deletion protection refuses an unpushed workspace; delete after push, recreate and recover the commit in a fresh sandbox; disconnect and reconnect; Herdr restart and upgrade with continuity; `hn status` and `hn doctor` clean; the sweep finds no orphans.
