---
name: issue-orchestration
description: Coordinate several herdrnetes GitHub issues with sub-agents and git worktrees, using issues as the durable work queue. Use when acting as lead or orchestrating agent across a tracker (e.g. #39, #70) or more than one assigned issue.
---

# Issue orchestration

You are the orchestrator. Issues are the work queue; this skill is only the procedure.

## Bootstrap

1. Read `AGENTS.md`, `docs/requirements.md`, `docs/architecture.md` and accepted ADRs in `docs/decisions/`.
2. Read the parent tracker and every assigned issue: `gh issue view <n>` (body and comments). Read linked draft PRs (`gh pr view <n>`; `gh pr diff <n>`) **before** changing anything they touch.
3. Fetch over HTTPS only (see Git below), then build a dependency graph from the issues' *Dependencies/coordination* lines. Independent issues run in parallel; dependent ones start in parallel where useful and finalize after their inputs.
4. Record the plan as a comment on the parent tracker: issue → owner agent → branch/PR → dependencies.

## Delegation

| Work | Model |
|---|---|
| Orchestration, integration, final judgment | Opus (you) |
| Substantive engineering, research, independent review | Sonnet |
| Bounded checks: run a suite, verify a claim, grep, scan | Haiku |

- Give each sub-agent **only** its issue number, the relevant skill name(s), the files/PRs/sources it needs, its worktree path and branch, and what is already ruled out. The brief is its only context.
- One writer per branch at a time. Use a separate worktree per concurrent writer; a second writer on the same PR works on a side branch that you cherry-pick.
- Reviewers get the code or document, not your conclusion. Ask them to challenge it.
- Cross-feed: when one workstream's finding affects another (e.g. security → design → ADR), send it explicitly.

## Loop

implement → test → independent review → remediate → re-test → verify, until every acceptance criterion in the issue is met or a genuine blocker remains. Do not stop after planning, a first draft or a first review. Continue independent work when one item is blocked.

- No artificial time deadlines. **Keep** justified command timeouts, retry bounds, spending caps and STOP rules.
- Verify a sub-agent's claims (test counts, file contents, source citations) before you repeat them.

## Durable record

- Comment progress, findings, blockers and PR links on each issue as they happen, and update tracker checklists.
- PR descriptions state they are **agent-generated**, list exact validation results and link issues.
- Ask the owner only for decisions that need owner authority (live execution, credentials, ADR acceptance, merges, policy changes) or genuine blockers. Batch them in one decision package.

## Git (from AGENTS.md; non-negotiable)

- Branches `agent/*` only; unsigned (`-c commit.gpgsign=false`); owner noreply identity; PRs are drafts; owner squash-merges.
- Network commands: `SSH_AUTH_SOCK` unset, explicit HTTPS URL with `gh auth git-credential`; never bare `git fetch origin` if `origin` is SSH.
- Never touch owner GPG/SSH agents or hardware keys; never merge; never bypass protections.
