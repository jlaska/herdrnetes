---
name: evidence-closeout
description: Write or review herdrnetes run reports, experiment closeouts, owner audit checklists and publication scans, and perform independent review of draft PRs. Use when closing out a run or experiment, reviewing a PR, or preparing an owner decision package.
---

# Evidence closeout and review

## Closeout rules

- **Preserve original verdicts.** A recorded STOP, FAIL or NOT-CLEAN stays recorded. Later checks, owner actions or other stages' evidence are recorded separately and never retroactively turn a result into a PASS.
- Record each criterion separately as **gating**, **recorded**, **window-limited** or **untested**, with its observed result.
- Cite exact image digests, versions, commits, commands, inputs and timestamps. Counts and classifications, not raw logs.
- **Owner-only items** (revocations, authoritative spend, membership changes, gateway state, credential logout) stay OPEN until the owner supplies evidence. Never assert completion on the owner's behalf. Write them as a short actionable checklist: item, why, how to verify, evidence to attach.
- Link `REQ-###`, `EXP-###`, `FIND-###`, `ADR-####`. Proposed findings remain proposed until the owner accepts them.

## Independent review

- Review the **actual diff and files** against the issue's acceptance criteria, not the author's summary.
- Check: verdict preservation, overclaiming, fail-closed behavior, test coverage of each rule, consistency across documents, stale statuses, and publication safety.
- Classify each finding BLOCKER / SHOULD-FIX / NIT with file:line and a concrete fix. The author fixes, disputes with a reason, or defers to the owner; re-review until confirmed material findings are resolved.

## Publication scan

Before every push, scan all added lines for: API key / token / JWT shapes, private keys, IPs, UUIDs, internal hostnames or domains, email addresses other than noreply, principal hashes and raw evidence. Report the scan command and result in the PR.

## Owner decision package

Concise: what is ready to review (PRs, merge order), what was validated (exact results), genuine decisions needing owner authority (with options and a recommendation), owner-only checklist, and the next milestone. Nothing is merged, accepted or authorized by the package itself.
