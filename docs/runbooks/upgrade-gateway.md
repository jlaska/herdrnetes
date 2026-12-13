# Runbook: upgrade the OpenShell gateway, the Agent Sandbox controller and the Kata RuntimeClass (REQ-017 minimum, #123)

Agent-generated (Claude Code). **Not executed; nothing here is validated against a live cluster.** Gateway, controller and Kata
installation are owned by the owner's cluster tooling, not by this repository; this runbook is the documented upgrade procedure the
MVP minimum of REQ-017 requires. Steps marked **(live; needs owner authorization)** change a cluster. Standing audit, audit-log
retention and backup are hardening (#124) and are not covered. Terms: *restart*, *forced restart*, *upgrade* and *rollback* are
different cases; passing readiness is not session recovery.

## Scope and ordering

Upgrade one component at a time, in this order, with the checks below between steps: (1) Kata RuntimeClass / Kata runtime, (2) Agent Sandbox
controller, (3) OpenShell gateway. Never combine an upgrade with a credential rotation or with a Herdr image change.

## 0. Pre-checks (all required before any change)

1. **Pin the target.** Record current and target versions and image digests of the component (source release notes read at the pinned version;
   no `latest`). Read the release notes for CRD, API, database or on-disk state changes and for sandbox-restart consequences. Stop if the notes are missing.
2. **Credential expiry at least 24 hours (#102 rule).** The gateway credential used by `hn-attach` must have **at least 24 h** remaining
   (read the non-secret `credential-meta` expiry date). If less, rotate first (credential rotation runbook, workstream B) and upgrade later.
   Do not upgrade with a credential that could expire mid-procedure.
3. **Inventory.** Record, sanitized: gateway version, controller version, RuntimeClass names and handlers, the list of sandboxes with their
   states, and for every sandbox whose work is not pushed the unpushed-work status (REQ-015 deletion-protection rules: unknown state is refused).
   Push or save work first; a sandbox that cannot be probed is treated as holding unpushed work.
4. **Herdr state.** `herdr status server --json` and the registration list recorded; `herdr-0` Ready; PVC `Bound` with PV reclaim policy `Retain`.
5. **Rollback material.** Previous manifests/values and, where the component keeps state (the gateway database), a backup or snapshot taken by the
   owner's tooling. If a state migration is irreversible, state so and require explicit owner approval to proceed.
6. **Offline drift check** of the Herdr deployment: `kubectl diff -k deploy/overlays/prod` is clean. (live; needs owner authorization)
7. **Quiet window.** No sandbox creation or deletion in progress. An upgrade of a component that restarts sandboxes (read the release notes) requires
   the owner to accept that interactive agents will stop; agents resume only as `hn-attach` and `resume_agents_on_restore` define.

## 1. Kata RuntimeClass / Kata runtime (live; needs owner authorization)

1. Apply the new runtime to **one** node first (or a labelled canary node pool) according to the owner's node tooling; keep the old RuntimeClass.
2. Create one throwaway sandbox on the canary through the gateway using the existing smoke procedure (workstream H). Verify it starts under the
   Kata handler and reaches Ready; delete it only through the normal `hn` deletion protection path.
3. Roll to the remaining nodes one at a time. A node reboot or runtime restart can stop running sandboxes; check the inventory before each node.
4. Rollback: restore the previous runtime on that node and the previous RuntimeClass handler; do not delete the RuntimeClass while sandboxes use it.

## 2. Agent Sandbox controller (live; needs owner authorization)

1. Apply new CRDs only if the release notes require it and **before** the controller (CRDs are never deleted during an upgrade).
2. Upgrade the controller Deployment to the pinned digest; wait for its rollout and for leader election.
3. Verify: existing sandboxes unchanged (same UIDs and PVCs), a new throwaway sandbox is created and reconciled, controller logs show no reconcile errors.
4. Rollback: re-apply the previous controller digest. Do not roll back CRDs if the new CRD versions already stored objects; follow the release notes.

## 3. OpenShell gateway (live; needs owner authorization)

1. Confirm the gateway database backup/snapshot from pre-check 5.
2. Upgrade the gateway to the pinned digest by the owner's tooling. The gateway restart ends in-flight CLI connections; `hn-attach` retries login per
   its contract (exit 13 `auth_failed` is a failure, not retried silently).
3. Verify in order: gateway Ready; `openshell` login from the Herdr pod via `hn-attach` succeeds (credential contract: no secret in argv or logs);
   the sandbox list matches the inventory; one throwaway sandbox create/connect/delete through `hn`; the Herdr egress negative test of
   `docs/runbooks/deploy.md` section 6 still passes (gateway pod labels unchanged, otherwise update the overlay values first).
4. Gateway audit logs do not survive pod restarts (REQ-017 note); capture anything needed from the old pod before the upgrade. (Retention is #124.)
5. Rollback: restore the previous gateway digest and, if the release notes say the database schema changed, the pre-upgrade backup. Re-verify as in 3.

## 4. After any step

Record, sanitized (no addresses, hostnames or identifiers): component, from/to version and digest, date, checks run and results, anything refused.
Re-run `kubectl diff -k deploy/overlays/prod` (clean). File a follow-up for any failed or skipped check; a failed check is a valid result and is
not rewritten afterwards. If Herdr or the sandbox inventory differs from the pre-check inventory, stop and treat it as an incident before continuing.

## STOP conditions

Credential validity under 24 h; any sandbox with unknown or unpushed state that the step would stop; missing release notes or rollback material; any
deviation in the inventory not explained by the planned change; a failing throwaway-sandbox check.
