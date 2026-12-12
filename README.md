# herdrnetes

Kubernetes-native Herdr workspaces with persistent sessions, GitOps lifecycle management, and secure agent execution.

> **Status (2026-12-12): moving from experimentation to building.** [ADR-0002](docs/decisions/ADR-0002-openshell-owned-execution.md) is accepted as the **target MVP architecture**: OpenShell owns agent execution (Kubernetes driver, Kata) and Herdr is a disposable client. It rests on single-RUN, N=2 evidence of feasibility (EXP-008, EXP-009), not on production validation; open items (rollback, N>2, repository hydration, least-privilege attach, hibernation) remain experiments or MVP validation items. The trusted in-pod baseline of ADR-0001 is superseded in part and remains the experimental baseline.

## Objectives

Host one unified Herdr server in Kubernetes, independent of any particular workstation. Preserve repository files, Herdr session state, and agent conversation history across application restarts and Argo CD image updates. The experiments began with trusted in-pod agents and a shared workspace PVC (ADR-0001). The target MVP runs each agent in its own OpenShell Kata sandbox that survives Herdr restarts and upgrades, with per-sandbox workspaces and Git push for durability (ADR-0002). MVP completion (owner-approved definition, [roadmap](docs/roadmap.md)) also requires native remote Herdr access, scoped repository credential delivery, a platform CLI that hydrates repositories and refuses to delete unpushed work, and recovery of committed work in a fresh sandbox. Dynamic per-repository storage, least-privilege attachment and full-cluster recovery remain later work.

## Project navigation

- [Agent guidance](AGENTS.md) — what an agent must read and how to record changes
- [Requirements](docs/requirements.md) — agreed and candidate capabilities, with traceable IDs
- [Architecture](docs/architecture.md) — target MVP (ADR-0002), lifecycle, execution and storage boundaries; demonstrated vs decided vs unvalidated
- Architecture decisions: [ADR-0002](docs/decisions/ADR-0002-openshell-owned-execution.md) (accepted target MVP, 2026-12-12) and [ADR-0001](docs/decisions/ADR-0001-trusted-mvp.md) (trusted experimental baseline, superseded in part)
- [MVP roadmap](docs/roadmap.md) — issue-driven milestones R0–R4, hardening, process and research; tracking epic [#126](https://github.com/jlaska/herdrnetes/issues/126)
- [Experiment index](docs/experiments/README.md) — test plans, findings and evidence format
- [Experiment issue template](.github/ISSUE_TEMPLATE/experiment.md)

## How to contribute findings

GitHub issues track experimental progress; Markdown in Git is the authoritative knowledge base. For each experiment, capture reproducible commands/configuration, exact image digests and versions, results and evidence, updated requirements, and proposed ADR changes. Failed hypotheses count as findings. Humans review proposed architecture decisions.

**Security:** This is a public repository. Do not commit credentials, tokens, private keys, private infrastructure details, or sensitive log output.
