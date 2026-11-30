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

## 5. Owner checkpoint, continued (2026-11-29, later)

Agent-generated. **Not approved.** The owner reported that homelab#1301 was merged and that the app password exists. The agent
did not create, read or use the app password, and did not touch Authentik or GitOps.

### 5.1 Authentik reconciliation (LIVE, read-only, non-secret fields only): PASS

| Check | Result |
|---|---|
| homelab#1301 | MERGED 2026-11-29T20:08Z, merge commit `0dbadf86`. |
| Argo CD `tallon-iv-authentik` | Synced, Healthy, last operation Succeeded. The synced revision is the current homelab `main` and comes after the merge. No BlueprintInstance is in a non-successful state. No sync was forced. |
| Provider (the only one with `client_id=openshell-cli`) | grant_types `[authorization_code, refresh_token, client_credentials]`. client_type `public`. The bound application slug is still `openshell`. The gateway ConfigMap issuer path `/application/o/openshell/` and audience `openshell-cli` are unchanged. |
| `herdrnetes-exp008d` | 1 user. type service_account, active, path `goauthentik.io/service-accounts`, no usable password, not superuser. Direct groups are exactly `[OpenShell Users]`, and its ancestor closure is the same. Roles 0. Not in `OpenShell Admins`, `Admins` or `authentik Admins`. |
| OpenShell groups | Both have parents `[]`, children `[]`, roles 0 and is_superuser false. Users have 1 member (the service account). Admins have 1 member. |
| App-password credential (metadata only) | 1 token, intent app_password, expiring, expires 2026-12-04. Instance-wide app_password count is 1 (0 before). The Token model has no creation timestamp, so "≤ 7 days" is consistent but not provable from the database. |
| Provider-secret path residue | No `ak-Provider for OpenShell-client_credentials` user exists. |

**Correction to §1 #11 and pre-d1-readiness §4:** the live provider shows `access_token_validity=hours=1`, not 24 h. The source of
the earlier 24 h figure is unresolved. The issued token's `lifetime_s` from identity-check pass 1 is the deciding evidence.

### 5.2 OpenShell inventory and workspace creation (LIVE)

An existing, unexpired owner OIDC session (`OpenShell Admins`) was already cached. The agent did **not** refresh it or log in.
With it, the agent ran the approved read-only inventory. Only `default` existed. `default` had 0 explicit members, 0 providers
and 0 sandboxes. The agent then ran `openshell workspace create --name exp008d`, as approved in Phase A. It created no provider,
no sandbox and no membership. Verified afterwards: `exp008d` is Active with 0 members, 0 providers and 0 sandboxes.

**Client-binary note:** the `openshell` on PATH is now Homebrew **0.1.10**. `owner-identity-check.sh` correctly refuses anything
other than 0.1.9. Run it with the pinned build, which is already on the workstation: `OPENSHELL_BIN=~/.cache/hxc/bin/openshell`
(sha256 `2db8e54f…7e69`). The inventory and the workspace create above used 0.1.10.

**Credential-storage note:** the owner keeps the app password in the GNOME keyring. Any process running as the owner's UID,
including an agent, can query the keyring. "No agent active" therefore remains a procedural control and is not isolation, which
is consistent with AGENTS.md. The agent did not query the keyring.

### 5.3 Probe prerequisites (verified; probes not created)

Both workspaces exist. `exp008d-probe-pos` is not present in `exp008d`, and `exp008d-probe-neg` is not present in `default`. The
pinned `COUNTER_IMG` digest resolves in the registry and contains `/usr/bin/sleep`. The §3 step 7 commands carry no provider, no
repository, no model, no credential and no forwarding.

### 5.4 PR #56 owner-review corrections (offline)

1. **Owner-check output safety.** On every failure path, `owner-identity-check.sh` now prints only a fixed category from an
   allowlist (`AUTH_REJECTED`, `SCOPE_REJECTED`, `TLS`, `NETWORK`, `UNAUTHENTICATED`, `MISSING_SCOPE(<known>|unlisted)`,
   `MISSING_ROLE`, `NOT_FOUND`, `NOT_MEMBER`, `OTHER`), together with the rc and the phase. No IdP or gateway text is printed.
   Raw outputs stay in the 0700 temporary root, which is removed at exit. Successful-response fields (whoami
   `identity_provider`, `roles`, `scopes`, and the `roles_at_claim_path` and `scope` claims) are shape-checked: anything that
   is not a short plain word is printed as `<withheld>`. The version line is sanitised and must equal `openshell 0.1.9`. Python
   errors are captured privately.
2. **No silent orphan.** `create-state=attempted` is written before `sandbox create`. When the create returns 0, the script
   immediately writes `admitted-unverified` and `created-sandbox-id=none`, before any `get`. Post-create verification now also
   checks the name and run label. Cleanup deletes only through the unchanged `sbx_identity_guard`/`sbx_discover` guards. The
   following cases are reported for owner inspection, with rc ≠ 0 and a residue record:
   - an unverified or in-flight create that is later not found;
   - a sandbox reported in another workspace;
   - an ambiguous `get`;
   - a sandbox that appears late during the wait.

   Absence is re-confirmed on every rc=0 path.
3. **Target-image dash run:** see VERSIONS.md §2. In H_B under dash and `bash --posix`: `PASS 231 / FAIL 0 / SKIP 0`.

Offline results:
- `tests/d1/run.sh`: `PASS 638 / FAIL 0 / SKIP 2`.
- With `RUN_EXISTING=1` (stage-c and stage-c4): `PASS 639 / FAIL 0 / SKIP 1`. The remaining skip is kubeconform, which needs a
  schema download.
- `tests/hn-attach/run.sh` on the host: `PASS 128 / FAIL 0 / SKIP 1`.
- `tests/image/run.sh` with `REBUILD_CHECK=1`: `PASS 71 / FAIL 0 / SKIP 3`. The three skips are stale scratch rebuild records.
  Podman image ids remain r1 = r2.

New fault-injection cases:
- create ok + get fails, followed by cleanup with get still failing, cleanup after get recovers, and a repeat cleanup;
- create ok + not found later;
- create ok + get reports `default`;
- get shows another run's label;
- the run dies mid-create;
- a sandbox appears late;
- secret-bearing errors at login (rc 1 and rc 0), at whoami, in scratch probes and in other-workspace probes;
- hostile whoami success fields and a nested roles claim.

Image ids are unchanged, because no image input changed: H_A `a9832ade…`, H_B `e7a844ef…`, H_B2 `7f11b6d1…`.
Independent Sonnet review: no blockers. Its three SHOULD-FIX findings were fixed: the final absence check, the `attempted`
window, and the shape-checking of success fields. NITs fixed: withheld wording, the dangling verdict text, the version
sanitisation, and the weak test (replaced).

### 5.5 Classifier fix: R3/R4/W2 reported `OTHER` (owner run, 2026-11-30)

**Observed by the owner** after adding the principal to `exp008d`:
- R1 OK, and W1 OK (`exp008d` visible, `default` hidden).
- R3, R4 and W2 each gave rc=1, class `OTHER`.
- `default` has 0 members (admin check).

**Cause.** There are two independent causes. Both are verified against the pinned binary (`2db8e54f…`) and the v0.1.9 source.

1. **Wrong error format.** The CLI turns gateway errors into text with miette `into_diagnostic()` over a **tonic 0.14.6** `Status`
   (`Cargo.lock`). Since tonic 0.13, `Display` prints `code: '<Code description>', message: "<msg>"`, and the description is
   prose, for example "The caller does not have permission to execute the specified operation" or "Some requested entity was
   not found". The binary contains these strings and does not contain `status: PermissionDenied`. The classifier, and the stub
   it was tested against, expected the older `status: PermissionDenied` / `NotFound` tokens. As a result, no real denial ever
   matched.
2. **Line wrapping.** The workspace enables miette `fancy` and the CLI installs no hook, so the default graphical handler wraps
   messages at 80 columns with `│` prefixes. It does this even when stderr is a file, and it breaks words mid-token (observed
   offline with an isolated HOME and a long nonexistent gateway name). Even a correct pattern could not match a single line.
   With `NO_GRAPHICS=1`, the pinned binary prints one unwrapped `Error: …` line (observed).

**Expected server responses (v0.1.9 source).**
- ListSandboxes (R3) and ListWorkspaceMembers (W2) both call `authorize_workspace`. A non-member gets `PermissionDenied`,
  "not a member of workspace '<ws>'; ask a platform admin to run: …" (`auth/workspace_authz.rs:170`, `auth/audit.rs:724`).
- GetSandbox (R4) rewrites any `PermissionDenied` to `NotFound "sandbox not found"` (`grpc/sandbox.rs:217-218`). That is the
  same response as for a truly absent sandbox.

**Fix.**
- `os()` passes `NO_GRAPHICS=1`.
- `classify()` accepts only the exact narratable lines:
  - `NOT_MEMBER` only when the denial names the expected forbidden workspace;
  - `NOT_FOUND` only for the exact line ending `message: "sandbox not found"`;
  - scope and role denials only with the `PermissionDenied` prefix.
- These return `OTHER` and therefore **INCONCLUSIVE**: the legacy format, wrapped output (`OTHER_WRAPPED`), a not-a-member
  denial naming another workspace, any other `NotFound` message, and Unauthenticated.
- R4 is now INCONCLUSIVE unless the owner sets `OC_NEGCTL_VERIFIED=yes` after verifying, as admin, that the negative-control
  sandbox exists. The output policy is unchanged: only fixed class words are printed.

**Evidence status.**
- *Inference:* re-running pass 2 should turn R3 and W2 into `NOT_MEMBER`.
- *Measured:* nothing yet. The owner must re-run. R4 stays INCONCLUSIVE until P− exists and is verified.

**Tests.**
- `tests/d1/run.sh`: `PASS 719 / FAIL 0 / SKIP 2`.
- The new cases cover the real format, the attestation on and off, legacy text, wrapped output, a wrong-workspace denial, a
  near-miss NotFound and Unauthenticated, each with leak checks.
- Mutation check: run against the previous script, the new tests fail on R3, R4 and W2 (19 failures), which reproduces the
  owner's result.

## 6. Security closeout: owner verification of 2026-11-30 (accepted by the owner)

Agent-generated record of **owner-accepted** results. Labels: **OWNER** = run and reported by the owner, accepted by the owner;
**LIVE** = observed independently by the agent through read-only Kubernetes metadata and existing Prometheus/kube-state-metrics,
2026-11-30. The agent did not run the identity script, use the app password, query the keyring, use cached tokens or log in.
No credential, encoded secret, JWT or service-account subject is recorded here. The probes are **not** to be repeated.

### 6.1 Identity and token claims (OWNER, accepted): PASS

| Check | Result |
|---|---|
| Principal | Service account `herdrnetes-exp008d`, OIDC `client_credentials` grant |
| `iss`, `aud`, client ID | Equal the gateway issuer, the gateway audience (`openshell-cli`) and the provider client ID |
| Roles claim (`groups`) | Exactly `[OpenShell Users]`; `OpenShell Admins` absent |
| Access-token lifetime | 3,600 s. This settles the §5.1 correction: the effective lifetime is 1 h, not 24 h |
| Refresh token | None issued |

### 6.2 Workspace membership (OWNER, accepted): PASS

The principal is a member of exactly one workspace, `exp008d`, with role `user`. `default` has zero explicit members.

### 6.3 Isolation probes (OWNER, accepted): all PASS

| Probe | Expected | Result |
|---|---|---|
| R1 list sandboxes in `exp008d` | OK | OK |
| R2 get positive control `exp008d-probe-pos` | OK | OK |
| R3 list sandboxes in `default` | NOT_MEMBER | NOT_MEMBER |
| R4 get negative control `exp008d-probe-neg` in `default` | masked NOT_FOUND, with the control verified to exist | masked NOT_FOUND (`OC_NEGCTL_VERIFIED=yes`) |
| W1 workspace visibility | only `exp008d` | only `exp008d` |
| W2 list `default` members | NOT_MEMBER | NOT_MEMBER |

The owner independently confirmed, as admin, that both probe sandboxes existed before the negative-control test. The classifier
correction of §5.5 is therefore verified against the live gateway: R3 and W2 produced the expected `NOT_MEMBER` lines.

### 6.4 Independent corroboration (LIVE)

The agent cannot observe R1–R4 or W1–W2 outcomes; those rest on the owner's report. It can corroborate the controls and cleanup:

- `kube_pod_info` and `kube_pod_runtimeclass_name_info` show the workload pods `exp008d--exp008d-probe-pos` and
  `default--exp008d-probe-neg` (owner kind `Sandbox`) present between about 16:28 and 16:31 UTC. Sandbox events show
  `SandboxPodCreated` and `SandboxReady` for both. Both controls existed during the probe window.
- `Killing` events for both workload pods and both `os-supervisor-*` pods at 16:31:01–16:31:06 UTC.
- After cleanup: no `Sandbox` (agents.x-k8s.io) objects, no workspace PVCs, no probe PVs and no sandbox or supervisor pods remain
  in the `openshell` namespace. The owner's `openshell sandbox list` for both workspaces returned `No sandboxes found` (OWNER).

### 6.5 Cleanup: PASS

Both probe sandboxes were deleted (OWNER), and Kubernetes shows no residue (LIVE, §6.4).

### 6.6 B1–B8 after the owner verification (proposed status; the owner accepted the underlying results)

| Gate | Status | Basis |
|---|---|---|
| B1 OIDC + RBAC roles | PASS | accepted earlier (pre-d1-readiness) |
| B2 user role, not admin | **PASS** | §6.1 token claims; §5.1 Authentik metadata |
| B3 exactly one scratch workspace | **PASS** | §6.2; W1, W2 |
| B4 positive and negative probes | **PASS** | §6.3 |
| B5 `scopes_claim` recorded | PASS | accepted earlier |
| B5b cross-workspace sandbox get | **PASS** | §6.3 R2, R4 |
| B6 client-credentials compatibility | **Token half PASS**; reachability from the Herdr pod **PENDING D1 PREFLIGHT** | §6.1; see `d1-preflight.md` |
| B7 audit method (stdout OCSF) | PASS (accepted). The pre-run positive-control capture is part of D1 | `d1-preflight.md` §audit |
| B8 P3 chosen | PASS | accepted earlier |

These results hold for the gateway configuration under which they were measured: gateway config checksum unchanged since the
gateway pod start at 2026-11-29T23:09Z, which is also when sandboxes started running under Kata (see `kata-compat.md`).
Authorization is a gateway function and is not affected by the sandbox runtime.

### 6.7 Remaining D1-specific prerequisites

Listed in [d1-preflight.md](d1-preflight.md) with status and owner actions. In brief: gateway metadata and CA delivery to the Herdr
pod (template gap), D-5 publication, the in-cluster IdP path and `IDP_CIDR`, credential renewal (the app password expires
2026-12-04), the D1 Secret, and the Kata items marked PENDING D1 in [kata-compat.md](kata-compat.md).
