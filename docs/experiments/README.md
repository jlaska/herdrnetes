# Experiment index and evidence conventions

GitHub Issues coordinate work. These Markdown records capture reproducible procedures, verified observations, findings, and architecture implications. Closing an issue without incorporating findings here is insufficient.

| ID | Experiment | Document |
| --- | --- | --- |
| EXP-001 | Herdr session recovery | [01-session-recovery](01-session-recovery.md) |
| EXP-002 | Trusted Kubernetes deployment and Argo CD upgrades | [02-kubernetes-deployment](02-kubernetes-deployment.md) |
| EXP-003 | Remote and mobile access | [03-remote-access](03-remote-access.md) |
| EXP-004 | Git credentials and commit signing | [04-git-identity](04-git-identity.md) |
| EXP-005 | Repository lifecycle / storage | [05-repository-storage](05-repository-storage.md) |
| EXP-006 | Independent agent execution / OpenShell/Kata | [06-isolated-execution](06-isolated-execution.md) |
| EXP-007 | Full-cluster hibernation and recovery | [07-cluster-hibernation](07-cluster-hibernation.md) |
| EXP-008 | OpenShell-owned execution with Herdr as a disposable client | [08-openshell-execution](08-openshell-execution.md) |
| EXP-009 | Two OpenShell sandboxes under one disposable Herdr (**complete**, owner 2026-12-12; one RUN at N=2, no further RUN) | [09-multi-sandbox](09-multi-sandbox.md) |

## Record for every run

- Hypothesis and measurable expected result.
- Exact tested images/digests, Herdr/agent versions, platform details.
- Procedures/commands and relevant redacted configuration.
- Observations and supporting evidence (logs, screenshots, reproducible steps).
- Result classification per relevant artifact: **Fully restored**, **Recoverable with manual action**, or **Lost**.
- Numbered important findings (`FIND-###`) cross-linked to `REQ-###`, issues, and ADRs.
- Contradictions, new hypotheses, follow-up tasks and implications.

A disproven hypothesis can still constitute a successful experiment. Never commit credentials or unredacted sensitive logs.

## Live-run rules (adopted)

- **Credential-expiry rule (owner, 2026-12-12; from [#102](https://github.com/jlaska/herdrnetes/issues/102), FIND-113).** Each live-run authorization records the expiry of every carried or reused credential (for example an app password or key reused across RUNs), as a date only, never a value. **No live RUN is authorized within 24 h of any such expiry.** Expiry is recorded privately by the owner; the authorization states the date. A RUN that finds a credential expired is an operational STOP, not a product finding.
- **Restoration verdicts under carry-over.** A per-RUN cleanup verdict with expected carried resources is distinct from the final carry-chain restoration. Historical verdicts are preserved and never reclassified. The redesign of the restoration gate is tracked separately (not yet filed; see the [EXP-009 final report](../../experiments/exp-009/reports/final-report.md), section 11).
