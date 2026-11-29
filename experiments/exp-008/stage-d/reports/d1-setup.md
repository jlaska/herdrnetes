# EXP-008 Stage D: Authentik and workspace setup for D1 (B2, B3, B4, B5b, B6)

Agent-generated, 2026-11-29. **Not approved; no decision is accepted here.** Tracking: issue #39. Follows
[pre-d1-readiness.md](pre-d1-readiness.md). D1 and D2 were not run.

Owner authorisation (2026-11-29) covered the following. Enable `client_credentials` on the **existing** OpenShell Authentik provider for a
dedicated named service account with an app password, once the safeguards below pass. Create one logical workspace, `exp008d`.
Probe sandboxes need a separate go-ahead. The owner also chose to have the agent read live, **non-secret** Authentik metadata
through `kubectl exec … ak shell`.

Evidence labels: **LIVE** = read-only observation, 2026-11-29. **GITOPS** = homelab repository, `main` at `3e5ef0179`.
**SRC** = Authentik source, tag `version/2026.8.7`, commit `37f6d5ec`. **INF** = inference.

Redaction: no hostnames, subjects, secrets or token keys appear here. The Authentik query printed only names, counts and booleans.
It never read `Token.key` or any secret field.

## 1. Phase A: pre-change safeguards

| # | Safeguard | Result | Evidence |
|---|---|---|---|
| 1 | The provider is the one the gateway uses | PASS | GITOPS: application slug `openshell` is bound to "Provider for OpenShell". LIVE: it is the only provider with `client_id=openshell-cli` (count 1) and the only application on it is `openshell` |
| 2 | Client ID equals the gateway audience | PASS | GITOPS `client_id: openshell-cli` = openshell values `audience`. LIVE: the gateway ConfigMap has `audience = "openshell-cli"` |
| 3 | Issuer stays compatible | PASS | The issuer path is `/application/o/openshell/` (trailing slash). The live gateway ConfigMap holds the same issuer string as GitOps. Neither the slug nor the issuer changes |
| 4 | Interactive auth-code/PKCE keeps working | PASS | SRC: `grant_types` is read only at `token/base.py:74` and `views/authorize.py:233`. Nothing branches on the presence of `client_credentials`. The confidential-client secret check (`base.py:82-97`) is unchanged and does not apply to a public client |
| 5 | Existing grants are not removed or altered | PASS | The diff only appends `client_credentials`. The rendered blueprint has `[authorization_code, refresh_token, client_credentials]`. LIVE before the change: `[authorization_code, refresh_token]`, which matches GitOps |
| 6 | Access policy understood and enforced | PASS | LIVE: `policy_engine_mode=all`, with one enabled, non-negated `ExpressionPolicy openshell-access-policy` (Admins OR Users via `ak_is_group_member`). SRC: both client_credentials paths call `check_policy_access` (`client_credentials.py:70,151`) and fail with `invalid_grant` |
| 7 | Group relationships, including parents | PASS | LIVE: both OpenShell groups have `parents=[]`, `children=[]`, 0 roles and `is_superuser=false`. SRC: `ak_is_group_member` includes the ancestors of the user's groups (`core/models.py:416-418`, `:177-181`), so child groups would matter, and none exist. The `groups` claim lists direct groups only |
| 8 | Dedicated account gets exactly the user group | PASS (design) | The blueprint sets `groups: [OpenShell Users]`, and the M2M set is replaced on apply. There is no parent, so nothing is inherited. Verified on the issued token in Phase E |
| 9 | Existing app-password users | PASS | LIVE: **0** `app_password` token rows in the whole instance. Effective members: Admins = 1 (the owner), Users = 0. SRC: path B accepts only an unexpired `app_password` token of an active user, with no account-password fallback (`client_credentials.py:53-81`). No one gains access today. *Residual:* any future OpenShell member who creates an app password, the owner (an Admin) included, could mint tokens non-interactively |
| 10 | Provider-secret path | PASS | SRC: if the posted secret equals the provider's own `client_secret`, the code `update_or_create`s user `ak-Provider for OpenShell-client_credentials` (type service_account, no groups), **before** the policy check. The policy then denies it. `is_active` is not checked on this path. LIVE: no such user exists. Who can use the secret, without reading it: Authentik superusers (groups `Admins`, `authentik Admins`), anyone with exec or database access to the Authentik namespace, and holders of Authentik database backups. INF: such a use leaves a stray user and no OpenShell access. Keep that user out of both OpenShell groups |
| 11 | Credential revocable independently | PASS | SRC: the app password is a separate `Token` row. Deleting it, letting it expire, or deactivating the user stops new tokens, and the provider secret is untouched. No refresh token is issued for this grant. *Residual:* JWTs already issued stay valid until `exp` (up to 24 h), because the gateway validates offline. Fastest cut: remove the `exp008d` membership (pre-d1-readiness §9) |
| 12 | No new provider, issuer, audience or RBAC change | PASS | The diff touches only the provider's `grant_types` and adds one user |

Extra checks: LIVE JWT federation sources and providers = 0, so the `client_assertion` path cannot validate. SRC: enabling
`client_credentials` does **not** enable `grant_type=password`. The token endpoint has no rate limiting and creates no Event on
failure. Successful requests create a `LOGIN` Event with `method=token`.

**Phase A verdict: all 12 PASS. The change was prepared.**

## 2. Phase B and C: GitOps change (one PR)

- **jlaska/homelab#1301** (draft), branch `agent/openshell-client-credentials-exp008d`, commit `d128d6d20056e5cdf1e51cc73e126612817581b9`
  (unsigned, noreply author). **Not merged, not applied.**
- Provider: `grant_types += client_credentials`. Nothing else changes.
- User `herdrnetes-exp008d`: `type: service_account`, path `goauthentik.io/service-accounts`, direct group `OpenShell Users` only,
  no password (SRC: the serializer calls `set_unusable_password()`, `core/api/users.py:198-224`). `is_active` is not set, so a
  deactivation survives later blueprint applies.
- Validation: the rendered `tallon-iv` overlay differs from `main` only in these lines, and pre-commit passed. An independent Sonnet
  review asked for two comment fixes, which were applied. It found no blocker.
- The credential is outside the agent's reach. The owner creates the app password in the admin UI. The agent never sees it.

## 3. Prepared owner steps (not executed)

The agent has no OpenShell administrator session and must not refresh the owner's. Run these yourself, in order, with no agent
active in the terminal for the credential steps.

1. Review and squash-merge homelab#1301. Let Argo reconcile normally. Then the agent re-runs the read-only metadata check: expected
   grants of three, the user present with type service_account and groups `[OpenShell Users]`, and 0 app passwords.
2. Admin UI → Directory → Tokens → Create: user `herdrnetes-exp008d`, intent **App password**, **expiry ≤ 7 days**. Keep the key
   private. Compute `base64("herdrnetes-exp008d:<key>")` locally.
3. `openshell gateway login` (fresh interactive owner session), then read-only O-4, posting names and counts only:
   `openshell workspace list`; `openshell workspace member list --workspace default`; `openshell provider list --workspace default`.
4. If `exp008d` is absent: `openshell workspace create --name exp008d`. If it exists: stop and report its members and contents.
5. Pass 1: `OC_SHOW_SUBJECT=1 experiments/exp-008/stage-d/d1/owner-identity-check.sh`, with secret = step 2 value,
   `OC_SCRATCH_WS=exp008d`, `OC_OTHER_WS=default`. Expected: `iss_equals_issuer`, `aud_contains_gateway_audience`,
   `has_user_role` true, `has_admin_role` false, `roles_exactly_user_role` true. Note the subject locally.
6. `openshell workspace member add --workspace exp008d --subject <subject from step 5> --role user`. Then
   `openshell workspace member list --workspace exp008d` should show exactly one member with role `user`.
7. **Separate go-ahead needed.** Create the probes as owner. Both use the D1-approved digest-pinned `COUNTER_IMG`
   (`ghcr.io/jlaska/herdrnetes-exec@sha256:…`), no provider, no repository, no model:
   - `openshell sandbox create --workspace exp008d --name exp008d-probe-pos --no-auto-providers --from "$COUNTER_IMG" --detach -- sleep 3600`
   - `openshell sandbox create --workspace default --name exp008d-probe-neg --no-auto-providers --from "$COUNTER_IMG" --detach -- sleep 3600`
8. Pass 2: the same script with `OC_SCRATCH_SANDBOX=exp008d-probe-pos`, `OC_OTHER_SANDBOX=exp008d-probe-neg` and
   `OC_WORKSPACE_PROBES=yes`. Expected: whoami shows the principal and `[OpenShell Users]`; R1 and R2 OK; R3 list `default` gives
   not-a-member; R4 get P− gives masked NotFound; W1 lists only `exp008d`. Anything else is INCONCLUSIVE. Any cross-workspace
   success is a **security failure**: stop. Post the redacted output to #39.
9. Cleanup, verified:
   `openshell sandbox delete --workspace exp008d exp008d-probe-pos`; `openshell sandbox delete --workspace default exp008d-probe-neg`;
   then `openshell sandbox list --workspace exp008d` and `--workspace default` should show neither.

## 4. Readiness after this setup (proposed; owner to accept)

| Gate | Status | Closes on |
|---|---|---|
| B1 | PASS (accepted) | — |
| B2 user role, not admin | PENDING owner | step 5 token claims, plus step 1 metadata |
| B3 one scratch workspace | PENDING owner | steps 3, 4, 6 and pass 2 W1 |
| B4 positive and negative probes | PENDING owner go-ahead | steps 7 and 8 |
| B5 | PASS (accepted) | — |
| B5b sandbox-get, cross-workspace | PENDING owner go-ahead | step 8 R2 and R4 |
| B6 client-credentials compatibility | Config PASS (Phase A); token pending | step 5 (token half). Reachability stays a D1 preflight gate |
| B7, B8 | PASS (accepted) | — |

D1 is **not yet ready to request**. It becomes ready once steps 1-9 PASS, PR #56 is merged, and the D-5 image push decision is made.
