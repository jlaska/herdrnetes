---
name: experiment-engineering
description: Offline engineering of herdrnetes experiment harnesses, test suites, stubs, fixtures and security validation (fail-closed checks, STOP rules, secret handling). Use when changing code under experiments/ or adding regression tests.
---

# Offline experiment engineering

## Before changing code

- Read the assigned issue, its draft PR (`gh pr diff`), the approved proposal/amendments it implements, and the existing harness and tests. Note the current suite baselines **at your actual head** before editing.
- Changes must implement what the approved proposal or issue authorizes. Anything beyond that is a proposal for owner review, written down, not implemented.

## Safety rules

- **Offline only.** Stubs and sanitized fixtures replace cluster, gateway, provider and model calls. Never run a live harness mode.
- **Fail closed.** Unreadable, missing, duplicate, malformed, contradictory, raced or unexpected evidence is a STOP or "unverified", never a pass. Generic failure (DNS error, timeout, connection refused) is not evidence of a specific control unless it is attributable.
- **Never emit secrets.** Classify key/credential *shape* (absent / placeholder / real-key-shape) without printing values; never print raw environment. Tests must include secret-shaped inputs and assert they never reach output.
- **Bounded children.** Every external call has a justified timeout; no orphaned background processes; clean up temp files.
- Preserve existing STOP rules, budgets and timeouts. Do not weaken an approved control to make a test pass.

## Tests

- Positive **and** negative controls for each new check; assert the specific STOP reason, not just non-zero exit.
- Edge cases: empty, malformed, duplicate, contradictory, wrong identity, timeout, secret shapes.
- Replay sanitized historical fixtures where the issue references prior runs.
- Goldens: unrelated goldens stay **byte-identical**; any intended golden change is explained.
- Run the full relevant suites on a clean tree and record exact `PASS/FAIL/SKIP` counts with the commit hash. Compare against the recorded baselines.

## Review

Hand the actual diff to an independent reviewer (Sonnet) with the issue's acceptance criteria. Remediate confirmed findings, re-run all suites, and record which findings were fixed, disputed (with reason) or deferred to the owner.

## Publication

Public repository: no tokens, keys, internal hostnames, IPs, UUIDs, principal hashes or raw logs. Fixtures are minimal and sanitized. Run a publication scan over every added line before pushing.
