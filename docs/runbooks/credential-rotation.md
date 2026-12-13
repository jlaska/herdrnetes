# Runbook: Herdr gateway credential lifecycle (REQ-017, #119)

Agent-generated; **proposal until owner approval**; offline-authored, no step here has been run. Steps marked
**(live; needs owner authorization)** touch the IdP, the cluster or the gateway and are not authorized by this
document, by #119 or by any merged PR (AGENTS.md).

## Scope and model

The Herdr pod attaches panes to OpenShell sandboxes through `hn-attach`, which logs in to the gateway as
a service identity from a credential file (contract: [cred-file](../../platform/contract/cred-file.md);
allowlisted keys `OPENSHELL_OIDC_CLIENT_SECRET`, `OPENSHELL_GATEWAY`, `OPENSHELL_WORKSPACE`,
`OPENSHELL_SYSTEM_GATEWAY_DIR`, optional `HN_ATTACH_MTLS_DIR`). The file is mounted read-only at
`/var/run/hn-attach/credential/env` and `hn-attach` keeps nothing on persistent storage.

Evidence base (EXP-009, [report](../experiments/09-multi-sandbox.md), FIND-113, #102): a Herdr
service-account identity logging in to the gateway through the IdP worked across carried RUNs, and a
carried 7-day app password silently expired between RUNs (`auth_failed` at attach). That lifecycle failure
is what this runbook prevents. **Not validated:** the gateway OIDC *client-credentials* form
(`OPENSHELL_OIDC_CLIENT_SECRET`) specifically, its IdP-side maximum lifetime and its rotation behaviour;
EXP-009 used an IdP-issued service-account app password. Which credential type to issue is an owner
decision (D1 below).

## Expiry rules

- Every credential has a record in `deploy/credential-meta.yaml`: issue date, expiry date, rotation owner role.
  Dates only; no identifiers, hostnames or values (public repository).
- **Lead time:** rotate when fewer than **7 days** remain; for a credential whose lifetime is under 14 days,
  when less than **half the lifetime** remains (a 10-day credential warns at 5 days). Justification: 7 days
  covers an owner away for a week plus a failed first attempt; half-life keeps short-lived credentials from
  being rotated on the day they are issued. `credcheck meta` exits 20 inside the lead time.
- **No live run is authorized within 24 h of any expiry** (rule adopted in #102; experiment index README).
  `credcheck meta` exits 21 inside that window; the live-run authorization must state each expiry date.
- Expiry counts from 00:00 UTC of the `expires` date (conservative: the whole day is treated as unusable).
- Tool: `platform/attach/credcheck` (stdlib python3; exit codes 0 ok, 10 file invalid, 11 file mode/unreadable,
  12 metadata missing or malformed (fail closed), 20 rotate now, 21 blackout, 22 expired; values are never printed).
  Run `credcheck meta` at least weekly and before every live-run authorization. An empty
  `deploy/credential-meta.yaml` fails closed (rc 12) until the first issue is recorded, so **do not enable any
  scheduled or CI `credcheck meta` job before the first credential is recorded**.
- If the IdP's maximum lifetime is **under 14 days**, the half-life rule applies automatically (for example a
  10-day credential warns at 5 days); under 2 days rotation is a deployment-automation question for the owner.
  Rotate by the same procedure and accept the shorter lead.
- The #102 rule says expiry is "recorded privately by the owner"; the design (section 4 B) puts expiry **dates only**
  in Git for tooling. A public expiry date reveals no value or identity; if the owner prefers privacy, keep the
  metadata in a private copy and pass it with `credcheck meta PATH`. Either way the live-run authorization states the date.
- `credcheck file` is stricter than the contract: the contract says unknown keys are "ignored and reported" by
  `hn-attach`, whereas `credcheck` **rejects** them (rc 10) so a mis-keyed secret cannot sit unnoticed in the deployed file.

## Procedure: issue

1. (live; needs owner authorization) Owner issues the service credential at the IdP with the shortest
   lifetime the IdP allows that is at least 14 days (so the 7-day lead rule applies), scoped to the Herdr
   gateway identity only. Record nothing secret outside the next steps.
2. Owner writes the credential file on the owner's workstation with mode 0400 in a private directory
   (not the repository, not an agent worktree): `KEY=VALUE` lines, unquoted, allowlisted keys only.
3. Validate: `python3 platform/attach/credcheck file <path>` must exit 0.
4. Record the dates: edit `deploy/credential-meta.yaml` (entry `role: gateway-oidc-client`, `issued`,
   `expires`, `rotation_owner: owner`) and open a PR; `python3 platform/attach/credcheck meta` must exit 0.

## Procedure: seal and deploy

5. (live; needs owner authorization) Seal on the owner's workstation against the cluster sealing
   certificate, strict scope, for the Secret `herdr-gateway-credential` and the deployed namespace, single key
   `env` (shape: `deploy/base/sealed-secrets/herdr-gateway-credential.sealedsecret.template.yaml`). If the owner
   chooses another mechanism (D2), steps 5-7 change but the mount path, mode and metadata do not.
6. Commit only the sealed output, in the overlay, via an owner-reviewed PR (agents never see the plaintext).
   `tests/policy/test_cred_no_plaintext.py` must stay green.
7. (live; needs owner authorization) Argo CD syncs the overlay (auto-sync policy is workstream D's); the
   Secret appears, the pod restarts or remounts. Check with `kubectl get secret` metadata only, never `-o yaml` data.
8. Verify without printing the value: pod ready; `hn-attach` of a test sandbox logs in (no rc 13).
9. Securely delete the plaintext file on the workstation.

## Procedure: rotate (before expiry)

10. `credcheck meta` reports rc 20 (or a calendar reminder at the lead time fires).
11. (live; needs owner authorization) Issue the replacement credential (step 1) **while the old one is still
    valid**, so rollback is possible.
12. Repeat steps 2-9 with the new file. Update `issued` and `expires` in `deploy/credential-meta.yaml` in the
    same PR as the new SealedSecret so the metadata and the deployed credential cannot drift.
13. After verification (step 8), (live; needs owner authorization) revoke the old credential at the IdP.
14. Owner sign-off line (copy into the PR): `Rotation signed off by <owner>, <date>: new credential
    verified, old credential revoked, credential-meta updated.`

## Procedure: revoke (compromise or retirement)

15. (live; needs owner authorization) Revoke at the IdP first. This ends gateway access immediately; with the
    Secret still mounted, `hn-attach` now fails its login with rc 13, which is expected.
16. Then remove or replace the SealedSecret through GitOps. Removing the Secret outright makes the pod's
    credential mount missing, so the pod may not start or stay ready; that is a deployment failure, not rc 13.
    Replace it with the new credential (rotation) or scale the Herdr StatefulSet down (retirement) first.
17. Remove the entry from `deploy/credential-meta.yaml` only when no credential remains; otherwise replace it.
18. If exposure in a PR or log is suspected, follow the AGENTS.md publication rules and history checks.

## Rehearsal on a disposable credential (live; needs owner authorization)

Objective: run the issue, seal, deploy, rotate and revoke steps end to end on a **disposable** identity,
never the production one, in a disposable namespace or the gateway test workspace.

1. Owner authorizes the specific scope and run (credential type, IdP, namespace, expiry date, STOP rules).
2. Issue a disposable credential with a short lifetime (record the expiry date in the authorization, per the
   #102 rule; no run within 24 h of it).
3. Execute issue, seal, deploy, verify. Confirm the pod mount is read-only, mode 0400, no value in logs.
4. Rotate to a second disposable credential; confirm attach works before revoking the first.
5. Revoke both; confirm `hn-attach` yields rc 13 `auth_failed` and does not retry silently; confirm cleanup.
6. Record the audit evidence below. A failed rehearsal is a valid result.

## On rc 13 `auth_failed`

`hn-attach` exits 13 when `gateway login` fails and does **not** retry (silent retries hide expiry and can
lock an identity). It is surfaced by `hn status`. Triage:

1. `credcheck meta`: expired (22) or inside blackout (21) means rotate now (procedure above).
2. `credcheck file` on the owner's copy of the deployed file: format or mode problems (10, 11).
3. Check the IdP for revocation or disablement of the service identity, and the gateway for reachability
   (rc 13 is not a network error; transport failures are different exit codes in `hn-attach`).
4. Do not loop restarts. Fix the cause, then restart the attach once.

## Audit evidence to record (no secrets)

Per issue, rotation and rehearsal, in the PR or issue: dates (issued, expires, rotated, revoked) and the
rotation owner role; `credcheck` exit codes and timestamps (never output containing values); Secret name,
namespace, mode, mount path and resourceVersion (never data); the Argo sync revision; commit/PR ids; the
owner sign-off line; outcome of the attach check (rc only). Never record the value, the file, the IdP client
identifier, hostnames or tailnet names.

## Owner decisions surfaced

- D1: credential type to issue (IdP client-credentials secret as in the contract, or a service-account app
  password as in EXP-009), and the IdP maximum lifetime (unknown offline).
- D2: sealing mechanism (Sealed Secrets proposed; external secrets operator or SOPS alternatives).
- D3: reminder mechanism for the 7-day lead time (calendar, a scheduled `credcheck meta` job in CI proposed
  under deploy/ci-proposed by workstream D; the agent token has no workflow scope, so the owner installs it).
