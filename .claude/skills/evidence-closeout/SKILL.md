---
name: evidence-closeout
description: Close out experiment and issue work, preserve findings and original verdicts, perform independent review, scan publication evidence, and prepare owner handoffs.
---

# Evidence, review and closeout

1. Review the issue acceptance criteria and actual source changes, tests, evidence and dependencies. Use an independent reviewer for material implementation/security claims; address confirmed findings and rerun affected tests.
2. Record each measure independently, including gating vs non-gating observations, failures, incomplete results and limitations. Distinguish offline evidence, live evidence, owner attestations and source-derived hypotheses.
3. Preserve original STOP and restoration verdicts. Later resource-absence checks or cleanup attestations are separate observations, not retroactive PASS. Label deferred validation and avoid claiming completion of owner-only actions without explicit evidence.
4. Reconcile requirement/FIND/ADR links, experiment reports and PR claims. Track unresolved limitations as explicit follow-ups. Ensure cross-workstream research and implementation conclusions agree.
5. Review the complete candidate diff and run applicable publication/evidence checks before committing. Never publish secrets, private logs, paths or environment identifiers; publish only sanitized observations. A failed or incomplete scan blocks publication, not merely a warning.
6. Follow the AGENTS.md Git policy; clearly identify agent-generated draft PRs, link relevant issues and list exact tests, review dispositions, scope, risks, dependencies and what was not executed.
7. Produce a concise owner handoff: review-ready PRs and merge order, test outcomes, true blockers, owner-only credential/spend/audit actions, deferred live authorization and next work. Do not close an experiment solely because offline preparation is complete.
