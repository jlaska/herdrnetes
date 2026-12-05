---
name: issue-orchestration
description: Coordinate GitHub issue queues, multi-agent engineering work, dependencies, iterative reviews, and autonomous execution in Herdrnetes.
---

# Issue orchestration

1. Read AGENTS.md, the assigned issue and parent tracker, dependencies, existing PRs and relevant evidence. Identify current scope and actual authorization. Check branch status and preserve owner changes.
2. Build a small work queue tied to issue numbers; avoid duplicating existing issues. Separate offline work from owner-only or live gates. Record dependencies in issues and use their acceptance criteria, not chat history, as the work contract.
3. Delegate substantive work. Prefer Opus as orchestrator, Sonnet for implementation/research and independent critique, Haiku for scoped fact extraction, test execution and verification. Give each agent only its issue, relevant references, expected artifacts, constraints and file/worktree ownership; do not send all project context.
4. Parallelize independent work and coordinate branches/worktrees. The orchestrator owns integration; prevent simultaneous edits to overlapping files. Research must challenge implementation assumptions, and implementation must challenge unsupported research.
5. Iterate: evidence → approach → critique → implementation → focused and regression tests → independent review of actual artifacts → fixes → retest. Feed findings across dependent issues; do not merely combine reports.
6. Continue until authorized acceptance criteria are met. No arbitrary session deadlines. Retry recoverable problems, preserve justified operational limits and fail-closed gates, and continue unblocked work when another issue needs owner input.
7. Update issue/PR links and statuses as each deliverable becomes review-ready. Keep dependent work open until prerequisites are met; distinguish draft-ready, owner-merged, and live-verified. Never accept ADRs, merge PRs, or authorize a live run.
8. End with a short owner decision package: completed artifacts, verification, unresolved risks, outstanding owner-only actions and next issue. Do not stop at a plan or first review.
