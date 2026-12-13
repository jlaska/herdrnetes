# Agent instructions

This repository records evidence-driven architecture discovery toward, and now the building of, a Kubernetes-hosted Herdr MVP. An assigned issue defines the scope of work, not authority to build or deploy the entire platform.

## Start here

1. Read [README](README.md), [requirements](docs/requirements.md), [architecture](docs/architecture.md), and relevant accepted [ADRs](docs/decisions/), and the [MVP roadmap](docs/roadmap.md).
2. Read your assigned GitHub issue, its dependencies, current PRs and relevant [experiment](docs/experiments/). Check current Git/issue state; do not rely on stale handoffs.
3. For MVP work, start from epic [#126](https://github.com/jlaska/herdrnetes/issues/126) and the roadmap's "How an agent picks up MVP work": respect GitHub "blocked by" dependencies and `needs-owner-decision` labels, do offline criteria first, and check the open PR stack before writing code.
4. Load only the relevant repository skills below. An issue carries task-specific facts, acceptance criteria and authorized scope; existing reports are the evidence. Do not reload every experiment or skill.

## Repository skills

| Skill | Load for |
| --- | --- |
| [.claude/skills/issue-orchestration/SKILL.md](.claude/skills/issue-orchestration/SKILL.md) | Multi-issue coordination, delegation, dependencies, autonomous execution |
| [.claude/skills/experiment-engineering/SKILL.md](.claude/skills/experiment-engineering/SKILL.md) | Harness design, implementation, regression tests, security assertions |
| [.claude/skills/architecture-research/SKILL.md](.claude/skills/architecture-research/SKILL.md) | Pinned-source research, alternatives, requirements and proposed ADRs |
| [.claude/skills/evidence-closeout/SKILL.md](.claude/skills/evidence-closeout/SKILL.md) | Findings, independent final review, sanitized publication and handoff |

## Core rules

- Accepted ADRs and requirements govern the current architecture; new designs remain proposals until owner approval. ADR-0002 (OpenShell-owned execution) is the accepted target MVP architecture (owner, 2026-12-12) and supersedes ADR-0001 in part; ADR-0001's trusted in-pod setup is the experimental baseline. Acceptance grants no live permission. No ADR is superseded silently by later experiments.
- Distinguish accepted decisions, requirements, hypotheses, observed evidence and proposals. Link findings to REQ/EXP/FIND/ADR identifiers. A failed hypothesis is a valid result.
- Record exact versions/digests, scope, commands, inputs and observations, with sensitive details sanitized. Readiness alone is not session recovery; distinguish restart, forced restart, upgrade and rollback.
- Offline work is the default. Live experiments, credential/provider operations, cluster/gateway/security policy/GitOps mutations require explicit owner authorization for the specific scope and run. Do not assume an issue, proposal or merged PR grants live permission.
- No artificial agent or experiment deadlines. Preserve approved STOP rules, spending caps, operational timeouts and retries; do not silently weaken safety controls.
- Continue authorized work through test, review and remediation; report genuine blockers and keep unrelated work moving. Never fabricate a PASS or revise historical evidence to fit a result.
- This is a public repository. Never commit tokens, keys, raw sensitive logs, internal hostnames or private infrastructure identifiers. Scan publication candidates; keep private evidence outside commits and PRs.

## Agent Git policy

Owner decision, 2026-11-23. Follow-up to [#29](https://github.com/jlaska/herdrnetes/issues/29) (FIND-055).

- **Branches.** Agents commit and push only on `agent/*` branches. They never commit or push to `main`, `release/*` or any other branch.
- **Unsigned commits.** Agent commits are unsigned. Disable signing explicitly on every agent Git command (`-c commit.gpgsign=false`), without changing global Git configuration.
- **Identity.** Author agent commits with the GitHub noreply address, never a private address. Never forge the owner's authorship or signature. Agent commits currently use the owner's noreply identity. This is a temporary consequence of the shared-account workflow and does not imply human authorship or approval. Agent-created PRs must identify themselves clearly as agent-generated. A dedicated agent identity is planned.
- **Credentials.** Push over the existing permitted HTTPS workflow with `SSH_AUTH_SOCK` unset. Never use the owner's GPG agent, SSH agent, hardware keys or YubiKeys, and never ask the owner to unlock one for an agent. If a signed commit is needed, the owner makes it in their own terminal. Disabling commit signing and unsetting `SSH_AUTH_SOCK` prevent incidental signing. They do **not** isolate agents from the owner's GPG agent or other credentials while agent processes share the owner's UID.
- **Mechanical check.** Run `scripts/agent-git.sh --self-test` at the start of every agent session and run every agent Git command through `scripts/agent-git.sh`. The wrapper unsets `SSH_AUTH_SOCK`, disables the SSH transport, disables signing and sets the noreply identity on each command. It refuses `fetch`, `pull`, `push`, `ls-remote` and `clone` unless the target is an explicit `https://github.com/` URL; named remotes such as `origin` are refused because they may be SSH. A failed self-test blocks Git work until it is resolved. Never run a bare `git fetch origin`.
- **Integration.** Agent changes reach `main` only through pull requests, and **squash merge** is the only approved method. Merge commits and rebase merges are not approved. The owner reviews and merges; agents do not merge their own PRs and do not bypass repository protections. A GitHub Verified signature on the squash commit is not a substitute for owner review.
- **Future.** Scoped, short-lived agent credentials (see [EXP-004](docs/experiments/04-git-identity.md)) are planned. They will replace the shared HTTPS credential. They are not implemented yet.


## Completion

An issue is ready when its acceptance criteria are verified, material review findings addressed or explicitly dispositioned, artifacts and evidence linked, and follow-ups recorded. Do not close a parent experiment that still requires live validation. Preparation-ready is not execution approval. The owner reviews and squash-merges; agents report remaining owner decisions only.
