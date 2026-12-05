# EXP-008 D2 (RUN 1204-0645): owner-only audit checklist

Agent-generated for owner review (issue #72, part of #39, PR #68). **Every item is OPEN.** Agents did not perform, and cannot
assert, any of these. An item closes only when the owner supplies the sanitized evidence below. Attach counts and yes/no facts,
never keys, tokens, subjects, UUIDs, addresses, hostnames or raw logs (public repository).

Evidence check at time of writing: #39 and #68 comments contain no owner-supplied revocation, spend, membership or logout evidence.
The only owner-reported facts are provider and profile deletion (report §5.2) and the owner's acceptance of the agent tally (§5.3).

| # | Item | Why | Owner verifies | Sanitized evidence to attach | Status |
|---|---|---|---|---|---|
| 1 | Revoke the dedicated Console API key | The key backed the run provider; an unrevoked key outlives the RUN (M6 owner confirmation) | Console shows the key as revoked/deleted; a harmless authenticated call with it is refused (owner's choice) | Statement "key revoked" with date; no key text or key id | OPEN |
| 2 | Record authoritative Console spend | Harness estimate ($0.0108, last check after `t4b`) is not authoritative and has no estimate after `t4b` | Console usage for the run window (16:00Z to 21:40Z, 2026-12-04) and the key | Total spend (USD) and request count for the window | OPEN |
| 3 | Revoke the Authentik app password behind `exp008d-d1-oidc` | Static operator credential for the gateway IdP login | Authentik shows the app password deleted; a login attempt with it fails | "revoked" with date; no password or user identifiers | OPEN |
| 4 | Remove the `exp008d` membership granted for this RUN | Least privilege after the RUN | Group/role listing no longer includes the operator for `exp008d` | "membership removed" with date | OPEN |
| 5 | Gateway generation | Confirms the gateway was not changed by the RUN (agent read: 15 before, after and later) | Owner reads the StatefulSet generation and observed generation themselves | The generation number(s) and "ready 1/1" | OPEN (agent tally only) |
| 6 | D-T8 (vii) counts audit | Confirms every mutating operation belongs to the operator principal; second principal mapped to the Herdr service account is inference | Owner compares the §5.3 counts (55 lines, 53 attributed, 2 excluded `sandbox_jwt`) against the gateway log and maps principals privately | "counts match" or the differing counts; mapping confirmed yes/no. No principal identifiers | OPEN (agent tally only) |
| 7 | Optional: log out the isolated operator CLI (`$HX/home`) | Removes the cached session token from the isolated home | `openshell` status in that home shows logged out (or the cache directory removed) | "logged out" with date | OPEN (optional) |

## Final restoration accounting

- For **future runs**, the final accounting is produced by re-running the `cleanup` step after the owner confirms provider and profile deletion, within that run's
  authorization. Once nothing is left it is read-only apart from local records: it captures `inv/final-<k>/` and writes `obs/restoration-final-<k>.txt`. The original
  `obs/restoration.txt` and `inv/post` are sealed and never rewritten, so the original verdict is not reclassified.
- For **RUN 1204-0645** the equivalent was the manual §5.2 resource-absence verification. It is **not** re-run and does not change `restoration=NOT-CLEAN`.

## What this checklist does not cover

- **Offline remediation of the D-T8 (v) harness defect** is #68 (Amendment 4) with further R1 hardening in #76 (implemented offline in #68, fa5a90e and later; independently reviewed; not live-verified). It is
  offline only.
- **Later live verification** of R1 and M6 is #70 (option (c)). It is not authorized and is not part of this checklist. There is no
  D2 rerun and no standalone mode.
- The preserved verdicts (STOP at D-T8 (v); `restoration=NOT-CLEAN`) are not changed by closing any item above.
