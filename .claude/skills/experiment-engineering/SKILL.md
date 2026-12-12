---
name: experiment-engineering
description: Design or implement offline experiment harnesses, security checks, bounded live-run proposals, regression controls, and trustworthy measurement semantics.
---

# Experiment engineering

- Read the assigned issue, pinned implementation and experiment specification. Derive a testable hypothesis and precise success/failure criteria; isolate changes from unrelated stages. State what is gating, recorded-only, window-limited or untested.
- Inspect existing harnesses and historical sanitized fixtures before editing. Reuse validated helpers when suitable. Establish baseline test/golden results at the actual revision.
- Keep distinct measurement layers distinct. For example, Kubernetes exec connectivity denial does not demonstrate OpenShell-mediated policy denial. Require attributable evidence rather than accepting DNS errors, generic failure or timeout.
- Bind observations and commands to approved run, process/sandbox identity and role. For multiple sandboxes, assess each independently; aggregate success must not hide cross-wiring or an individual failure.
- For credentials, emit classifications/counts only, never values or raw environments. Treat unreadable, malformed, ambiguous, contradictory, missing or incomplete evidence as unverified/STOP where required. Never weaken an assertion just to pass.
- Design realistic positive and negative controls, replay historical fixtures, check the actual STOP reason and exercise invalid identities, malformed outputs and timeouts end to end. Run applicable regression suites and verify unrelated goldens remain unchanged.
- Use offline stubs/fixtures and isolated test environments. Operational timeouts, polling/retry bounds and budgets must have a technical rationale; do not invent arbitrary elapsed-time deadlines or bypass approved safety bounds.
- For live proposals, specify exact scope, pinned versions, mutation allowlist, prerequisites, authorization checkpoints, budget, controls, STOP, cleanup and restoration evidence. Record the expiry date of every carried or reused credential, and do not propose a RUN within 24 h of it (owner rule, 2026-12-12; see docs/experiments/README.md). New or broadened permissions require owner review; a proposal is not live authorization.
- Obtain independent review of actual code and tests, remediate confirmed issues, retest, and record untested behavior explicitly. Do not present offline test success as a live result.
