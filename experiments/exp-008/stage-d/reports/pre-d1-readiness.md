# EXP-008 Stage D: pre-D1 security and workspace readiness (O-4 to O-12)

Agent-generated, 2026-11-29. **Not approved; no decision is accepted here.** Proposed finding IDs (FIND-102..105) are for owner
review. Tracking: issue #39. D1 and D2 were not run. Nothing was created, changed or deleted in the cluster, the gateway or the IdP.

Evidence labels: **SRC** = read in pinned OpenShell v0.1.9 source (tarball sha256
`e92705150f012d8d0b080db9af3c2c38df3425782cc68355b9179342e59531ba`, re-verified; `OS/` prefix) or the deployed Authentik
2026.8.7 source (`AK/`, tag `version/2026.8.7`); **LIVE** = read-only cluster / GitOps metadata observed 2026-11-29;
**INF** = inference; **ACCEPTED** = owner-accepted O-1..O-3 (B1), not re-checked.

Redaction: no hostnames, subjects, IPs, client secrets, tokens, node names or private-repo paths are recorded. Workspace and
namespace names are generic.

## 1. O-4: existing OpenShell workspaces (INCONCLUSIVE)

The owner authorised read-only use of the owner's existing CLI session. The cached access token had **expired** (~16 h before the
check; expiry compared to the clock without reading the token). The cache holds a refresh token, so any CLI call would have silently
minted a new access token. That is a new credential, outside the authorisation, so **no gateway call was made**. Kubernetes access
was not used to read the gateway database (prohibited).

What *is* established without the gateway:

| Fact | Evidence |
|---|---|
| No OpenShell sandbox exists in **any** workspace (0 `sandboxes.agents.x-k8s.io` objects, 0 pods labelled `openshell.ai/managed-by=openshell`) | LIVE |
| Every earlier stage used `default` (sandbox objects named `workspace-default--exp008…` in Stage B/C evidence; harnesses passed no `--workspace`) | repo evidence; SECURITY-PREREQS 4.6 |
| No workspace is declared in GitOps (workspaces are runtime state) | LIVE |
| Gateway audit log (current pod, since 2026-11-26) shows owner provider writes: `CreateProvider` ×2, `DeleteProvider` ×3, `ImportProviderProfiles` ×2, `DeleteProviderProfile` ×3 | LIVE (counts only) |

Not established: the workspace list, membership of `default`, and whether providers remain in `default`. These need the owner (§12, step 5).

**Answers to O-4 questions 1-6:** (1) unknown beyond `default`; (2) no dedicated Stage D workspace is known, and none is expected
(the owner did not create one); (3) unknown; (4) none known to be suitable; (5) **no**: there is no sandbox anywhere, so no existing
resource can serve a positive or negative probe; (6) possibly: `default` may hold owner providers. That is one more reason the
principal must never be a member of `default`.

## 2. Workspace recommendation: create `exp008d`

**Recommendation: create a new logical workspace `exp008d`.** Do not reuse `default`: it cannot be deleted
(`OS/crates/openshell-server/src/grpc/workspace.rs:303-307`), it holds the history of earlier stages, and it may hold providers.

| Item | Value |
|---|---|
| Name | `exp008d` (DNS-1123 label; passes `validate_workspace_name`, `OS/…/auth/workspace_authz.rs:94-123`) |
| Who creates | Owner, as Platform Admin (`OpenShell Admins`). `CreateWorkspace` needs the platform-admin role (SRC, `OS/proto/openshell.proto:800-802`) |
| Command | `openshell workspace create --name exp008d` (SRC, `OS/crates/openshell-cli/src/main.rs:2511-2530`) |
| Membership | One member: the Stage D service principal's `sub`, role **`user`**: `openshell workspace member add --workspace exp008d --subject <sa-sub> --role user` (SRC, `main.rs:2574-2585`). Member of no other workspace. The owner keeps platform-admin access without a membership record. |
| Provider | **None for D1.** D1 creates its sandbox with `--no-auto-providers` and no model. A provider is needed only for D2 (real agent) and needs separate authorisation. |
| Selection | Operator side: explicit `--workspace exp008d` on every sandbox call (§5). Herdr side: `OPENSHELL_WORKSPACE=exp008d` in the credential file, and `hn-attach` passes `--workspace` explicitly (§5). |
| Cleanup per run | The harness deletes its sandbox. Deleting a sandbox also deletes its SSH session rows (SRC, `OS/crates/openshell-server/src/compute/mod.rs:6379-6392,6491-6540`). |
| Final deletion | After Stage D (after D2, or after a decision not to run it), in this order: sandboxes, then providers/templates/services/policies, then `openshell workspace delete exp008d`. **Caution:** a delete attempt on a non-empty workspace marks it *Terminating* first and then fails. The workspace then refuses new sandboxes (SRC, `workspace.rs:294-440`). Delete it only when it is empty and no further runs are planned. Members are cascade-deleted. |

`workspace_mode = "shared"` (ACCEPTED B1) puts every workspace's sandboxes into one Kubernetes namespace. `exp008d` isolates the
principal **at the gateway API only**. It is not a Kubernetes tenant boundary (SECURITY-PREREQS 5.3).

## 3. Membership and isolation model

- **Gateway authorisation (SRC).** Every workspace method needs (a) `OpenShell Users` (or Admins) in the token's `groups` claim, by
  exact, case-sensitive match (`OS/…/auth/authz.rs:76-100`; `oidc.rs:534-548`), **and** (b) a `WorkspaceMember` record for the
  token's `sub` in the caller-named workspace (`workspace_authz.rs:140-190`).
- **Empty workspace (SRC).** An empty `workspace_scope` is rejected by the server (`workspace_authz.rs:94-123`), so `""` never means
  `default` server-side. The CLI, however, **defaults the flag to `default`** when neither the flag nor `OPENSHELL_WORKSPACE` is set
  (`main.rs:466-477`). This is the client-side fallback §5 removes.
- **Non-member, `default` (SRC).** The principal gets `PermissionDenied "not a member of workspace"` on list, and a masked
  `NotFound "sandbox not found"` on get. The masked NotFound counts as evidence only when the sandbox exists.
- **`--all-workspaces` (SRC)** needs platform admin. The harness refuses it.
- **Membership removal takes effect on the next RPC** (checked per call, SRC). It is therefore the fastest revocation lever, faster
  than IdP revocation (§9).

## 4. Probe availability (O-7 / B4 / B5b)

**No existing resource can serve as a probe: no sandbox exists anywhere (LIVE).** Before `owner-identity-check.sh` can produce
evidence, the owner must create:

| Probe | Resource the owner creates (as admin) | Used by |
|---|---|---|
| P+ | A disposable sandbox in `exp008d` with no provider, e.g. `openshell sandbox create --workspace exp008d --name exp008d-probe --no-auto-providers --from <pinned counter image> -- <cmd>` | R1 (list), R2 (`get` = `GetSandbox` + `GetSandboxConfig`, B5b) |
| P− | A disposable sandbox in `default` with no provider, e.g. `--workspace default --name exp008d-neg` | R3 (list `default` → not a member), R4 (`get` → masked NotFound for an **existing** sandbox) |

Delete both after the check. D1 creates its own sandbox and needs neither. Without P+ and P−, R2 and R4 are **INCONCLUSIVE** by
design, never PASS.

## 5. D1 harness workspace targeting: defect confirmed and corrected (proposed FIND-102)

**Defect (confirmed, SRC + code).** In D0 (#55), `lib.sh` `O()` ran `sandbox create|get|list|delete` with no workspace, and the
create allowlist **refused** `--workspace*`. `_exec` cleared the environment in live mode. With no flag and no env var, the v0.1.9 CLI
targets `default` (`main.rs:466-477`). Meanwhile `hn-attach` would use whatever `OPENSHELL_WORKSPACE` the credential file held, or
silently `default` if it held none. Live, this would have split the run: the owner creates the sandbox in `default`, and the principal
(a member of `exp008d` only) cannot see it. Worse, it pushes the operator towards adding the principal to `default`.

**Correction (draft PR, offline only):**

| Guarantee | Implementation |
|---|---|
| 1. Every operator-side sandbox op targets the scratch workspace | `O()` requires arguments 3-4 to be exactly `--workspace exp008d` for every `sandbox` subcommand. All call sites pass it (create, get, list, the identity-guard get, cleanup discovery, delete, inventory) |
| 2. Herdr's `OPENSHELL_WORKSPACE` targets the same workspace | The credential file must hold exactly one `OPENSHELL_WORKSPACE=exp008d`. `hn-attach` passes `--workspace "$WSEL"` explicitly on `sandbox get` and `sandbox connect` (the flag wins over the env, SRC). `connect` carries it into `ssh-proxy --workspace` (SRC, `ssh.rs:2143`) |
| 3. Independent checks | Operator: `D1_WORKSPACE` checked against the lib constant `D1_APPROVED_WORKSPACE`. Herdr: the in-pod `credws` script reports only `cred_ws=match/missing/multiple/mismatch/unreadable` and `env_ws=unset/match/mismatch`. `credws_ok` STOPs the `herdr` step on anything except `match` + `unset/match`. `hn-attach` refuses on its own as well, and pins the name: `HN_WS=exp008d`, like its `exp008d-` sandbox prefix. `credws` runs again immediately before `sandbox create` |
| 4. Same workspace for create/inspect/identity/cleanup | `sandbox get -o json` `.workspace` (SRC, `run.rs:3022,3121`) must equal `exp008d` after create (STOP), in the delete identity guard (refuse) and in cleanup discovery (`mismatch:workspace`) |
| 5. Missing/mismatch fails closed | `d1_init` exits 2 when `D1_WORKSPACE` is unset, empty, `default` or any other name. A `site-d1.env` that changes it exits 2. `hn-attach` exits 2 (before any gateway call or Herdr registration) when the value is missing, empty, duplicated, not exactly `exp008d` (including `default`, other labels, prefixes, case variants and quoting), or in conflict with an inherited value |
| 6. Allowlist accepts only the approved workspace | Refused: no flag, another name, `--workspace=…`, a second `--workspace`, the flag after the name, `--all-workspaces`, and any workspace flag on `gateway list` |
| 7. No silent fallback to `default` | The operator CLI never has `OPENSHELL_WORKSPACE` in its env (`env -i` live, `env -u` in stub mode), so only the enforced flag selects. A sandbox found only in another workspace is `ambiguous` and is never deleted |
| 8. Tests | Missing/invalid config, `=`-form/duplicate/position bypasses, inherited `OPENSHELL_WORKSPACE=default`, a gateway reporting another workspace, a sandbox only in another workspace, cleanup refusal end to end, create STOP, site-file override, `credws` script behaviour (run under `sh`), herdr-step STOP, 15 `hn-attach` scenarios, and the create-time re-check. An independent Sonnet review found no blocking issue; its three low findings (Herdr-side pin, create-time re-check, one weak assertion) were fixed |

Owner-script compatibility (`d1/owner-identity-check.sh`) also changed:
- Default `OC_ROLES_CLAIM` is now `groups`, the recorded `roles_claim`. It was `realm_access.roles`, which would print `null`.
- Default `OC_SCOPES` is now `openid groups sandbox:read sandbox:write config:read`. Authentik emits `groups` only for scope `groups` (§6).
- The claims output adds `has_user_role`, `has_admin_role`, `roles_exactly_user_role` and `sub_shape`. Authentik subjects are 64-hex, not UUIDs.

**Required before D1 (not done here).** Rebuild H_A/H_B/H_B2 with the corrected `hn-attach` and record the new digests. The D0
digests in `VERSIONS.md` contain the old `hn-attach` and stay as historical evidence. Pushing images still needs D-5 authorisation.

## 6. O-5: Authentik service-principal feasibility (proposed FIND-103)

Deployed: Authentik **2026.8.7** (LIVE image; the GitOps chart pin is 2026.8.6, a cosmetic drift). The OpenShell application is
blueprint-managed (LIVE). Its provider is a **public** client whose id equals the gateway `audience`. Its grants are
`authorization_code` and `refresh_token` only, so **`client_credentials` is not enabled**. Access-token validity is 24 h. The `groups`
claim comes from a custom scope mapping for scope `groups`, which emits direct group names.

| Question | Answer | Basis |
|---|---|---|
| client_credentials grant | Supported once added to the provider's `grant_types`; today rejected | SRC `AK/…/oauth2/views/token/base.py:74-76`; LIVE |
| `client_secret_post` | Accepted (POST body). No confidential/public check on this grant. Do **not** make the provider confidential: that breaks the interactive PKCE login | SRC `AK/…/oauth2/utils.py:110-135`; `token/base.py:82-96` |
| Identity | (A) secret = provider secret → auto user `ak-<provider name>-client_credentials` (service account), created on first request; or (B) secret = base64(`<svc-user>:<app-password>`) → a **named** service-account user | SRC `AK/…/token/client_credentials.py:32-81,132-159` |
| `groups` claim | Emitted only if scope `groups` is requested. Unknown scopes (`sandbox:*`, `config:read`) are silently dropped, which is harmless because `scopes_claim` is empty (ACCEPTED) | SRC `token/base.py:105-119`; `views/userinfo.py:67-104` |
| Audience | `aud = provider client_id`. The `audience` parameter is ignored. A **new** provider would carry its own client_id and a different per-provider `iss`, so the gateway (single exact `audience`, exact `iss`, SRC `OS/…/auth/oidc.rs:890-893`; no `azp` check) would reject it unless a mapping forges `aud`/`iss` (not recommended) | SRC `AK/…/id_token.py:93`; `models.py:365-378` |
| Conclusion | Feasible **only by reusing the existing OpenShell provider** (A or B), which yields a matching `aud` and `iss` natively | INF from the above |
| Lifetime / refresh | Provider-wide 24 h (also applies to humans). No refresh token for this grant; the CLI re-runs it ~30 s before expiry | SRC `token.py`; SECURITY-PREREQS 1.8 |
| Revocation | (B) delete the app password or deactivate the user (`is_active` checked). (A) rotate the provider secret; `is_active` is **not** checked on the generated path, so remove the group instead. Issued JWTs stay valid to `exp`, because the gateway does no introspection | SRC `client_credentials.py:43,57` |
| Only `OpenShell Users` | Yes: direct membership {OpenShell Users} only. The claim is direct-only, but the access policy uses ancestors, so check that neither OpenShell group has a parent | SRC `AK/…/core/models.py` (`ak_groups`); LIVE policy |
| Kept out of Admins | Yes, by membership. Verified only from the issued token (`has_admin_role: false`) | must be verified per token |
| Network | Pod → IdP over HTTPS (discovery + token endpoint); see §10 | — |

**Recommendation: option B** (named service account + app password on the existing provider). The identity is named, the
credential is revocable per user, `is_active` is enforced, and the provider-wide secret is never distributed. Option A is the simpler
fallback. Both need one **owner GitOps change**: add `client_credentials` to the OpenShell provider's grant types. Side effect: the
provider-secret path (A) then also exists. It mints tokens only for a user that passes the OpenShell access policy, so keep the
auto-created `ak-…-client_credentials` user out of both OpenShell groups (INF from SRC).

Authentik group configuration is **not** evidence of token behaviour. B2 is decided only by the issued token (§7).

## 7. O-6 / O-7 / O-11: owner identity check, prerequisites

`d1/owner-identity-check.sh` is compatible after the §5 default changes. Inputs for this install:

| Input | Value |
|---|---|
| `OC_CLIENT_ID` | the existing OpenShell CLI client id |
| `OC_AUDIENCE` | the same value (= gateway `audience`) |
| `OC_ISSUER` | the gateway's configured issuer, exactly, including its trailing slash (the gateway compares `iss` exactly) |
| `OC_SCOPES` | default `openid groups sandbox:read sandbox:write config:read` |
| `OC_ROLES_CLAIM` | default `groups` |
| secret (typed, hidden) | option B: `base64("<svc-user>:<app-password>")`; option A: the provider secret |
| `OC_SCRATCH_WS` / `OC_SCRATCH_SANDBOX` | `exp008d` / P+ |
| `OC_OTHER_WS` / `OC_OTHER_SANDBOX` | `default` / P− |
| `OC_WORKSPACE_PROBES` | `yes` is allowed (scopes are not enforced) |

Expected PASS evidence: `aud_contains_gateway_audience: true`, `iss_equals_issuer: true`, `has_user_role: true`,
`has_admin_role: false`, `roles_exactly_user_role: true`, `refresh_token_in_cache: false`, whoami `identity_provider: oidc` with
roles `[OpenShell Users]`, R1/R2 ok, R3/R4 denied as expected, W1 lists only `exp008d`. Missing scopes, missing resources and
unexpected denial texts are already reported INCONCLUSIVE by the script (offline-tested).

The script is run in **two passes**. Pass 1 has no membership yet and uses `OC_SHOW_SUBJECT=1`: it prints the `sub` to the terminal
only and returns denials. Then the owner adds the membership. Pass 2 is the evidence run.

## 8. O-8 / O-9: audit capability (proposed FIND-104). Recommendation **B**

Bounded, filtered read of the current gateway container log (counts and operation names only; no line printed):

| Observation | Value (LIVE) |
|---|---|
| `OCSF API:` / `OCSF AUTH:` lines | 24 / 15, in 19 179 lines retained since pod start (2026-11-26); `--previous`: 0 |
| Operations seen | CreateSandbox 2, DeleteSandbox 3, ExecSandbox 1, CreateSshSession 3, ForwardTcp 3, Start/StopSandbox 1/1, provider writes (§1) |
| Attribution | All 24 carry a `user:<subject>` actor label (1 distinct principal: the owner). Line format `API:{ACTIVITY} [{SEV}][ DENIED] user:<sub> from <ip:port> [op:/openshell.v1.OpenShell/<Method> … reason:…]` (SRC, `OS/crates/openshell-ocsf/src/…/shorthand.rs:355-392`; `tracing_setup.rs:41-61`) |
| Filter | `log_level = info`, no `RUST_LOG`, no JSONL/OTLP sink (ACCEPTED B1). OCSF reaches stdout at INFO (SRC) |

- **Positive control: exists.** Earlier owner mutations (create, exec, SSH session, forward) are attributable records in the same
  sink. No operation was run to generate it.
- **Recommendation: B. Existing stdout is sufficient**, with three conditions:
  1. Retention is the container lifetime only. Capture the filtered log for the run window **before** any gateway restart. A gateway
     restart during the run makes D-T8(vii) **UNMEASURED**.
  2. Bind the principal's `sub` from pass 2 (§7). The principal's own expected `CreateSshSession`/`ForwardTcp` records are its
     in-window positive control.
  3. Count by `op:` method and actor, never printing lines.
- Still missing: the principal's records, which exist only during D1. Reads are not audited per call (SECURITY-PREREQS 7.2).

## 9. O-10: SSH session TTL (86 400 s). Recommendation: **retain for D1**

| Concern | Finding |
|---|---|
| Tokens minted per reattach | Several `CreateSshSession` per reattach (connect's own recovery loop). Count them in D-T9 residue from the audit records |
| Token outlives secret revocation | The session token is useless without a **workspace-`user` principal**: `ForwardTcp` authenticates the bearer and checks membership (SRC, `grpc/sandbox.rs:2850-2905,2975-3100`). Removing the principal's `exp008d` membership disables every residual token at once, before TTL |
| Sandbox deletion | Deletes all of that sandbox's session rows (SRC, §2). After a successful D1 cleanup, no D1 session token remains valid, whatever the TTL |
| Established relays | Auth is checked once at stream start. Expiring or revoking the OIDC or session token does **not** cut a live relay; stopping or deleting the sandbox does (SRC, `sandbox.rs:3183-3222`; INF for the conclusion) |
| argv exposure | Same-UID only (pod is the trust boundary, SECURITY-PREREQS §2). Unchanged by TTL |

A TTL change is a gateway configuration change with a restart. That restart would also reset the audit-log retention (§8). It is
not justified for one bounded (≤ 5 400 s) model-free run. **Cleanup order (proposed):** delete the D1 sandbox (harness), then the
owner removes the principal's `exp008d` membership, then revokes the IdP credential. Record the session-token count and whether
each step succeeded.

P3 (separate scratch pod, owner decision): no technical blocker found. The pod uses the same Secret and the same `hn-attach`, so it
inherits the §5 workspace checks.

## 10. O-12: IdP reachability (pending a D1 preflight)

| Path | Rule in `k8s/networkpolicy*.yaml.tmpl` | Assessment |
|---|---|---|
| DNS | kube-dns pods in `kube-system`, 53/UDP+TCP | Matches the live labels (`k8s-app=kube-dns`, `kubernetes.io/metadata.name=kube-system`) (LIVE) |
| Gateway via in-cluster Service | `namespaceSelector` + `podSelector` on the gateway pod labels, TCP 8080 | Under Cilium (kube-proxy replacement: LIVE) the Service is translated to the backend pod and the policy matches the pod identity. The gateway pod labels exist (LIVE). Expected to work; INF until preflight |
| IdP discovery + token | optional `ipBlock` `IDP_CIDR`, TCP 443 | The issuer host resolves (workstation DNS) to **public** address(es), **not** the in-cluster ingress LoadBalancer (LIVE, yes/no only). A `/32` `ipBlock` therefore applies only if in-cluster DNS returns the same, stable address(es). A rotating or CDN address set would need a FQDN-based policy (CiliumNetworkPolicy `toFQDNs`), which is a new object kind outside the D1 allowlist and needs approval |

**Can reachability be established from configuration alone? No.** Mark it *pending a separately approved D1 preflight*: from the
scratch namespace with the policies applied, (a) resolve the issuer host, (b) GET the discovery document, (c) reach the token endpoint
(the bootstrap `gateway login`), (d) reach the gateway Service on 8080, and (e) confirm that an unrelated external host stays blocked.
The harness already STOPs on a failed bootstrap (`hn-attach` exit 13 → credential refusal).

## 11. Readiness gates

| Gate | Status | Basis / what closes it |
|---|---|---|
| B1 Gateway OIDC RBAC | **PASS** (configuration) | ACCEPTED O-1..O-3 |
| B2 Principal has user role, not admin | **NOT READY** | The principal does not exist; client_credentials is not enabled. Closes on the issued token: `has_user_role: true`, `has_admin_role: false`, whoami roles |
| B3 Exactly one scratch workspace | **NOT READY** | `exp008d` does not exist (no evidence of any non-`default` workspace; O-4 INCONCLUSIVE). Closes on the owner's `workspace list`/`member list` (redacted) + pass 2 W1 |
| B4 Positive and negative probes | **NOT READY** | No probe resources exist (§4). Closes on pass 2 R1-R4 |
| B5 Effective scope configuration understood | **PASS** | `scopes_claim` empty → scopes not enforced (ACCEPTED). The CLI must request `groups` (roles); `sandbox:*`/`config:read` are requested for compatibility and dropped by Authentik (SRC) |
| B5b Sandbox-get and cross-workspace probes | **NOT READY** | Needs P+ and P− (§4) |
| B6 IdP client-credentials compatibility and reachability | **NOT READY** | Feasible only via the existing provider (§6), and the grant is not enabled. Reachability is INCONCLUSIVE until the D1 preflight (§10) |
| B7 Attributable audit evidence | **PASS** (method B: stdout) | Positive control present (§8). Conditional: capture before any gateway restart. In-window principal records measured in D1 |
| B8 Independent second attachment source | **PASS** (decision) | Owner chose the separate scratch pod; no blocker found |

**D1 is not ready.** B2, B3, B4, B5b and B6 are open. Each needs owner actions, not more experimentation.

## 12. Remaining owner-only actions, in order

1. Review this report and the draft offline PR (squash merge is the owner's).
2. Choose option B or A (§6). Authentik GitOps: add `client_credentials` to the OpenShell provider's grant types and sync.
3. Authentik: create the service account (no password). Its direct group is `OpenShell Users` only. Confirm that neither OpenShell
   group has a parent. For B, create an app password and compute the secret locally (never paste it).
4. Log in to OpenShell interactively as the owner (fresh session) and create the workspace: `openshell workspace create --name exp008d`.
5. O-4, read-only: `openshell workspace list`, `openshell workspace member list --workspace default`,
   `openshell provider list --workspace default`. Post only names (`default`/`exp008d`/`<other-N>`), member counts and roles.
6. Identity check, pass 1 (`OC_SHOW_SUBJECT=1`): note the `sub` locally.
7. `openshell workspace member add --workspace exp008d --subject <sa-sub> --role user`.
8. Create P+ (in `exp008d`) and P− (in `default`), both disposable and with no provider (§4).
9. Identity check, pass 2. Post the redacted output to #39 (closes B2, B3 with step 5, B4, B5b, and the token half of B6).
10. Delete P+ and P−.
11. Rebuild the three images with the corrected `hn-attach`, record the digests, and decide D-5 (image push) for D1.
12. Author the D1 Secret `env`: `OPENSHELL_OIDC_CLIENT_SECRET`, `OPENSHELL_GATEWAY`, exactly one `OPENSHELL_WORKSPACE=exp008d`, and
    `OPENSHELL_SYSTEM_GATEWAY_DIR`. The read-only metadata's scopes must include `groups`.
13. Authorise D1 (which includes the §10 reachability preflight and `IDP_CIDR`), with `D1_WORKSPACE=exp008d` exported.
14. After D1: harness cleanup, then remove the membership, then revoke the IdP credential (§9). Keep `exp008d` for D2 or delete it once
    it is empty (§2).

## 13. Actions that require new authorisation

- Enabling `client_credentials` on the Authentik OpenShell provider; creating the service account and app password (owner, GitOps/IdP).
- Creating `exp008d`, adding the membership, creating and deleting the probe sandboxes P+ and P− (owner, gateway mutations).
- Any OpenShell CLI use by an agent with a refreshed or new token (the expired session was **not** refreshed).
- Rebuilding and pushing images (D-5), the D1 network preflight, and D1 itself. D2 and its provider are separate.
- Not recommended, but would need approval if wanted: changing `ssh_session_ttl_secs`, enabling the OCSF JSONL/OTLP sink,
  FQDN-based egress policy, or a separate Authentik provider with forged `aud`/`iss`.

The path after these gates is unchanged: one synthetic D1 run, then one conditional D2 run, then the architecture decision, then a
usable Herdr MVP. No new stage is proposed.
