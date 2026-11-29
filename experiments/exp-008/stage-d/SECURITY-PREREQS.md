# EXP-008 Stage D0: security prerequisites for D1 (owner decision D-4)

Agent-generated analysis. Offline only: no cluster, no gateway, no credentials, no IdP contact. Nothing here is an
accepted decision. It resolves what can be resolved from the pinned OpenShell v0.1.9 source and from what this repo
already records, and it lists the facts only the owner can supply.

- Source: OpenShell v0.1.9 tarball, sha256 `e92705150f012d8d0b080db9af3c2c38df3425782cc68355b9179342e59531ba`
  (checked out under the scratchpad as `OpenShell-v0.1.9`). Citations use the prefix `OS/` for paths inside it.
- Repo facts: `experiments/exp-008/k8s/README.md` (Stage B), `STAGE-C-PROPOSAL.md`, `STAGE-D-PROPOSAL.md` (§4, §6.3).
- Status vocabulary: **VERIFIED-FROM-SOURCE** (read in the pinned source), **RECORDED-IN-REPO** (cited), and
  **UNKNOWN-NEEDS-OWNER** (not determinable offline). General Linux or OpenSSH behaviour that is not in the pinned
  source is marked **(general)** and is not VERIFIED-FROM-SOURCE.
- Owner D-4 (verbatim): conditional preference for (a), NOT approved for live provisioning. This file does not
  provision, request or handle any credential.

## 0. Verdict

**D1 readiness on D-4: BLOCKED pending owner facts.** Nothing in the source rules option (a) out. The source shows
option (a) is only as narrow as three gateway settings the repo does not record, and which the owner must confirm
(Section 3). Two of the three possible outcomes are blockers, not caveats.

| Gateway state (owner supplies) | Consequence for option (a) |
|---|---|
| OIDC issuer set, **both** role names non-empty (RBAC mode) | Isolation to one scratch workspace is **enforced by the gateway** (Section 2, Q2/Q4). D-4(a) can proceed once Section 3 items B1-B8 are met. |
| OIDC issuer set, both role names **empty** (auth-only) | The run principal is a **Platform Admin of every workspace**. Workspace membership is bypassed. **D1 BLOCKED** (needs a new security/architecture decision). |
| No OIDC issuer (mTLS only), or `allow_unauthenticated_users` | Same: every authenticated caller is Platform Admin (empty `admin_role`). **D1 BLOCKED.** Option (c) is not narrower either (Q8). |
| Not yet confirmed | **D1 BLOCKED.** Do not infer RBAC mode from the Helm defaults or from Stage B (Section 4, "Why not inferred"). |

Even in RBAC mode, an attach-capable principal keeps Create, Delete, Exec, ForwardTcp, ExposeService and provider
attach inside the scratch workspace (Q6). That is a property of v0.1.9, not of the attach path, and it matches
STAGE-D-PROPOSAL §4.1. The scratch workspace is therefore the only available bound, and it is real only if RBAC mode
and membership are confirmed.

## 1. Fact table (answers to the 10 questions)

### Q1. CLI noninteractive OIDC client-credentials

| # | Fact | Status | Evidence |
|---|---|---|---|
| 1.1 | `OPENSHELL_OIDC_CLIENT_SECRET` selects the client-credentials grant. There is no flag for the secret; the env var is the only input. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-cli/src/oidc_auth.rs:33,281-312`; `OS/docs/how-it-works/gateways/authentication.mdx:193` |
| 1.2 | The grant sends client id and secret in the POST **body** (`AuthType::RequestBody`), `scope` from whitespace-split `oidc_scopes`, and an extra `audience` parameter when `oidc_audience` is set. The IdP must accept `client_secret_post`, and must map the audience itself if it ignores the `audience` parameter. | VERIFIED-FROM-SOURCE | `oidc_auth.rs:117-124,293-311` |
| 1.3 | Client id, issuer, audience and scopes come from **gateway metadata**, not env: `gateway add <endpoint> --name N --oidc-issuer I --oidc-client-id C --oidc-audience A --oidc-scopes "S"`. The CLI client id defaults to `openshell-cli`. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-cli/src/commands/gateway.rs:840-1010,1195-1228`; `main.rs:1343-1354,2702-2714` |
| 1.4 | `gateway add` (OIDC) and `gateway login` contact **only the IdP** (discovery plus token endpoint), not the gateway. With the secret set, `gateway add` authenticates in the same call; `gateway login <name>` re-runs the grant. | VERIFIED-FROM-SOURCE | `gateway.rs:962-975` (add), `1220-1228` (login); neither calls a gateway RPC |
| 1.5 | Without a stored token every gateway command stops with "OIDC credentials are missing; run `openshell gateway login`". **A bootstrap step is required before `sandbox connect`**: `gateway login <name>` (or `gateway add`) with the secret in that process's env. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-cli/src/main.rs:182-190` |
| 1.6 | Metadata can be supplied read-only: `metadata.json` is read from `$OPENSHELL_SYSTEM_GATEWAY_DIR` (absolute path, default `/etc/openshell`) when no user entry exists. Tokens, mTLS bundles and `last_sandbox` stay per-user state. A user entry of the same name shadows it. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-bootstrap/src/paths.rs:9-39,77-89`; `authentication.mdx:400` |
| 1.7 | Token cache: `$XDG_CONFIG_HOME/openshell/gateways/<name>/oidc_token.json`, file mode **0600**, parent directories **0700**. It holds `access_token` (a JWT), `issuer`, `client_id`, `expires_at`, `client_credentials: true`, and **no refresh token**. The client secret is never stored. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-bootstrap/src/oidc_token.rs:1-65`; `OS/crates/openshell-core/src/paths.rs:109-147` |
| 1.8 | Refresh: when `now + 30 s >= expires_at` the CLI repeats the grant. This needs `OPENSHELL_OIDC_CLIENT_SECRET` in that process's env. If the secret is absent the command errors; if renewal fails but the token has not truly expired, the CLI **warns and continues** with the cached token. | VERIFIED-FROM-SOURCE | `oidc_token.rs:120-130`; `oidc_auth.rs:536-558`; `main.rs:192-236` |
| 1.9 | Directory selection: `$XDG_CONFIG_HOME` if set and non-empty, **else `$HOME/.config`**. So setting only `HOME` to a tmpfs also works, but leaving both on the home PVC does not. `last_sandbox` and `active_gateway` are also written under the same root. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-core/src/paths.rs:28-45`; `metadata.rs:282-296` |
| 1.10 | No CLI write goes to `~/.ssh`, with one exception: `ssh-config` installation writes `~/.ssh/config` (`ssh.rs:2275-2276`). `hn-attach` must never call it. The ssh invocation uses `UserKnownHostsFile=/dev/null`, `GlobalKnownHostsFile=/dev/null` and `ControlPath=none`. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-core/src/forward.rs:955-967`; `ssh.rs:2275` |
| 1.11 | `ssh` is started with the full parent environment (no `env_clear`), so `OPENSHELL_OIDC_CLIENT_SECRET`, if exported to `openshell sandbox connect`, is present in `/proc/<pid>/environ` of `openshell`, `ssh` and the `ssh-proxy` ProxyCommand child. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-cli/src/ssh.rs:215-240` (only `.env` additions; no `env_clear` anywhere in the file) |
| 1.12 | The `ssh-proxy` child **re-runs the auth path** (`apply_auth`) from the same config root, so it needs the same `XDG_CONFIG_HOME` and, if the token is within 30 s of expiry, the secret. | VERIFIED-FROM-SOURCE | `main.rs:4170-4183` |
| 1.13 | Whether the IdP (a) allows `client_secret_post`, (b) emits a roles claim and a scopes claim for the service account, (c) maps `aud` to the gateway audience, and (d) the access-token lifetime. | UNKNOWN-NEEDS-OWNER | O-5, O-6, O-11 |
| 1.14 | Consequence: the secret can stay out of `openshell sandbox connect`'s environment **only** while the cached token is valid. After expiry the next connect needs the secret again (or a fresh `gateway login`). Which is acceptable depends on the token lifetime (1.13d) and the run length. | Derived from 1.5-1.8 | n/a |

### Q2. Gateway auth modes in v0.1.9

| # | Fact | Status | Evidence |
|---|---|---|---|
| 2.1 | Modes: mTLS user auth, OIDC (RBAC or auth-only), mTLS operator (`OU=operator`), reverse-proxy/edge JWT, and `allow_unauthenticated_users` (dev). The gateway **refuses to start** with no user authentication configured unless `allow_unauthenticated_users` is set. | VERIFIED-FROM-SOURCE | `OS/docs/kubernetes/access-control.mdx:11-17`; `OS/crates/openshell-server/src/cli.rs:856-872,882` |
| 2.2 | RBAC is on when OIDC is configured and **both** `admin_role` and `user_role` are non-empty. The compiled defaults are `openshell-admin`, `openshell-user`, roles claim `realm_access.roles`, scopes claim empty. Omitting the role keys therefore means RBAC with the defaults. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-core/src/config.rs:577-594,1054-1063`; `access-control.mdx:83-85` |
| 2.3 | Auth-only mode requires **explicit** `admin_role = ""` and `user_role = ""`. Exactly one empty value is rejected at startup. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-server/src/auth/authz.rs:41-52`; `access-control.mdx:83-87,106-107`; `lib.rs:866-873` |
| 2.4 | Config keys (Helm): `gatewayConfig."openshell.gateway.oidc".{issuer,audience,roles_claim,admin_role,user_role,scopes_claim,jwks_ttl_secs}`; the rendered file is ConfigMap `<fullname>-config`, key `gateway.toml`. Legacy `server.oidc.*` values are translated, and an empty legacy `adminRole`/`userRole`/`scopesClaim` is **dropped** (not emitted as `""`), so it does not select auth-only mode. CLI flags and `OPENSHELL_*` env on the workload container **override the file**. | VERIFIED-FROM-SOURCE | `OS/deploy/helm/openshell/templates/gateway-config.yaml:1-22`; `templates/_toml.tpl:154-169`; `values.yaml:689-715`; `cli.rs:1670-1690` |
| 2.5 | Auth-only: every authenticated principal is treated as Platform Admin and bypasses workspace membership (`admin_role.is_empty()` is true). When OIDC is not configured at all, the server state's `admin_role` is also empty, with the same effect. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-server/src/auth/workspace_authz.rs:151-156,263-265`; `lib.rs:651-654`; `OS/docs/how-it-works/workspaces.mdx:76-79` |
| 2.6 | A principal with **no roles claim** (claim path missing or not an array) gets an empty role list. In RBAC mode every workspace-scoped method returns `PERMISSION_DENIED "role 'openshell-user' required"`. In auth-only mode it passes. The only role-free method is `GetCurrentUser` (`whoami`). | VERIFIED-FROM-SOURCE | `OS/crates/openshell-server/src/auth/oidc.rs:534-548`; `authz.rs:82-114,271-281`; `OS/proto/openshell.proto:32-36` |
| 2.7 | Which of these modes the **current install** uses; whether `adminRole`/`userRole` were set in values or GitOps; whether the workload overrides them via env/args. | UNKNOWN-NEEDS-OWNER | O-1, O-2, O-3 |

### Q3. `scopes_claim`

| # | Fact | Status | Evidence |
|---|---|---|---|
| 3.1 | If `scopes_claim` is empty, scope checks are **skipped**: `scopes_enabled = !scopes_claim.is_empty()`, and `check_scope` runs only when it is true. The identity's `scopes` are set to `[]`. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-server/src/multiplex.rs:324-328`; `lib.rs:868-872`; `authz.rs:116-118`; `oidc.rs:906-910` |
| 3.2 | If set, each RPC needs the scope in its proto annotation. `openshell:all` satisfies every scope. A method with no scope annotation passes. Standard OIDC scopes are ignored. Parsing accepts a space-delimited string or a JSON array. | VERIFIED-FROM-SOURCE | `authz.rs:124-155`; `oidc.rs:557-580`; `authentication.mdx:281` |
| 3.3 | Per-RPC scopes: `GetSandbox`/`ListSandboxes`/`GetSandboxLogs`/`WatchSandbox` need `sandbox:read`. `CreateSshSession`, `ForwardTcp`, `ExecSandbox`, `ExecSandboxInteractive`, `CreateSandbox`, `DeleteSandbox`, `Stop/Start/Suspend/ResumeSandbox`, `UpdateSandbox`, `ExposeService`, `AttachSandboxProvider`, `DetachSandboxProvider`, `RevokeSshSession` all need `sandbox:write`. **`GetSandboxConfig` needs `config:read`** (dual auth, workspace `user`), and `openshell sandbox get` calls it right after `GetSandbox` (a failure aborts the get unless a configuration error is already recorded). With `scopes_claim` set, a principal holding only `sandbox:read`/`sandbox:write` fails every `get`. | VERIFIED-FROM-SOURCE | `OS/proto/openshell.proto:456-463`; `OS/crates/openshell-cli/src/run.rs:1643-1664`; `OS/proto/openshell.proto:50-52,76-78,174-176,183-185,221-223,230-232,266-268,275-277,284-286,295-297,892-894,145-147,155-157` |
| 3.4 | **Scopes cannot narrow an attach principal.** Attaching needs `sandbox:write` (`CreateSshSession`, `ForwardTcp`), and every destructive or exec method needs the same scope. Scope enforcement only adds a second requirement (the token must carry the scope), it does not split attach from exec. | Derived from 3.3 | n/a |
| 3.5 | Whether `scopes_claim` is set in this install, and the claim name the IdP uses. | UNKNOWN-NEEDS-OWNER | O-1, O-5 |

### Q4. Workspace membership

| # | Fact | Status | Evidence |
|---|---|---|---|
| 4.1 | Membership is a gateway-stored `WorkspaceMember` record keyed by (workspace, OIDC `sub`), with role `user` or `admin`. The IdP role `user_role` is **also** required for any workspace method (an IdP role alone grants nothing in a workspace; membership alone does not pass the method check). | VERIFIED-FROM-SOURCE | `OS/crates/openshell-server/src/auth/workspace_authz.rs:110-150`; `OS/docs/how-it-works/workspaces.mdx:35-40` |
| 4.2 | `GetSandbox`, `CreateSshSession`, `ForwardTcp` (the ssh relay), `ExecSandbox*`, `Delete`, `Create` authorize the **caller-named** workspace (`workspace_scope` is required; an empty value is invalid) before any sandbox lookup. A non-member gets `NotFound "sandbox not found"` (denial is masked, and an OCSF `not_workspace_member` event is emitted). | VERIFIED-FROM-SOURCE | `OS/crates/openshell-server/src/grpc/sandbox.rs:197-230,1035-1049,2859-2890,3440-3453`; `workspace_authz.rs:88-123` |
| 4.3 | Listing: `ListSandboxes` of a named workspace needs membership. `all_workspaces` needs Platform Admin. A `user` member sees only workspaces it belongs to (`workspace list`). | VERIFIED-FROM-SOURCE | `workspace_authz.rs:56-70,226-240`; `OS/docs/how-it-works/workspaces.mdx:62-67,251-255` |
| 4.4 | A role-`user` principal **cannot** create workspaces (`CreateWorkspace` needs the global admin role) and **cannot** add itself or anyone: `AddWorkspaceMember` needs workspace **Admin** membership, and assigning the Admin role needs Platform Admin. | VERIFIED-FROM-SOURCE | `proto/openshell.proto:800-802,836-838`; `OS/crates/openshell-server/src/grpc/workspace.rs:455-504`; `authz.rs:82-89` |
| 4.5 | The membership subject is the IdP `sub`. `whoami` returns it, and an owner can also read it at the IdP. For a service account it is the service-account user id. | VERIFIED-FROM-SOURCE (gateway side); UNKNOWN-NEEDS-OWNER (IdP value) | `OS/crates/openshell-server/src/grpc/auth_rpc.rs:35-60`; `workspaces.mdx:98-103` |
| 4.6 | The `default` workspace is created automatically and OIDC users are **not** added to it. Which workspace the earlier stages used is not recorded in the repo (the harnesses pass no `--workspace`, so the CLI default `default` applied). Whether the scratch workspace exists, and who is in `default`, is not recorded. | VERIFIED-FROM-SOURCE (default behaviour); UNKNOWN-NEEDS-OWNER (this install) | `workspaces.mdx:96-98,157-160`; `experiments/exp-008/k8s/stageb.sh:133`; O-4 |

### Q5. `workspace_mode = "shared"`

| # | Fact | Status | Evidence |
|---|---|---|---|
| 5.1 | The mode only maps OpenShell workspaces to **Kubernetes namespaces**: `shared` (default) puts all sandboxes in one static namespace and names resources `{workspace}--{name}`. `managed` creates `openshell-{gateway_id}-{workspace}`. `operator` uses pre-provisioned namespaces. | VERIFIED-FROM-SOURCE | `OS/docs/kubernetes/workspaces.mdx:11-24`; `OS/crates/openshell-driver-kubernetes/README.md:19-47`; `driver.rs:2113-2116,2592` |
| 5.2 | Logical isolation does not depend on the mode. RPC access is decided from the gateway store (workspace, name), and no gateway RPC takes a Kubernetes namespace or object name. So a `user` member of workspace A cannot reach workspace B's sandboxes through the gateway API in `shared` mode. | VERIFIED-FROM-SOURCE | `grpc/sandbox.rs:197-230`; `proto/openshell.proto` (requests carry `workspace_scope` + sandbox name only) |
| 5.3 | `shared` provides **no Kubernetes-level** separation between workspaces: one namespace, one sandbox ServiceAccount, and the README states "only the driver and its trusted Agent Sandbox controller may administer the sandbox namespace". Pod-to-pod and Kubernetes RBAC isolation between workspaces are not provided by OpenShell in this mode, and `operator` allowlisting "is not a tenant isolation boundary". | VERIFIED-FROM-SOURCE | `OS/crates/openshell-driver-kubernetes/README.md:56-65` |
| 5.4 | `shared` is recorded for this install and is a namespace mapping only. Not evidence of RBAC isolation. | RECORDED-IN-REPO | `experiments/exp-008/k8s/README.md:15-16`; `STAGE-C-PROPOSAL.md:55` (K9) |
| 5.5 | The scratch workspace's providers are the only ones its members can use or attach. Provider reads redact credentials; `GetProviderCredentials` is operator-only. So the key's exposure is limited to the proxy-oracle path in STAGE-D-PROPOSAL §4.1, and only for providers that exist in the scratch workspace. | VERIFIED-FROM-SOURCE | `proto/openshell.proto:313-331` (GetProvider `provider:read`, workspace user), `323` (operator-only); `OS/docs/how-it-works/workspaces.mdx:49-52` |

### Q6. Can an attach-capable principal be narrower than role `user`?

| # | Fact | Status | Evidence |
|---|---|---|---|
| 6.1 | No. Attach needs role `user` + scope `sandbox:write` + workspace membership `user`; that same set authorizes Create, Delete, Stop/Start, Suspend/Resume, `UpdateSandbox`, `ExposeService`/`DeleteService`, `ExecSandbox`, `ExecSandboxInteractive`, `ForwardTcp` (arbitrary TCP into the sandbox), provider attach/detach and `RevokeSshSession`. Roles `user` and the scope are all-or-nothing. | VERIFIED-FROM-SOURCE | `proto/openshell.proto` lines in 3.3; `authz.rs:82-155` |
| 6.2 | What the same principal **cannot** do: workspace admin methods (`UpdateConfig`, `CreateProvider`, templates, members), platform methods (`CreateWorkspace`, `GetGatewayInfo`), `GetProviderCredentials`. | VERIFIED-FROM-SOURCE | `proto/openshell.proto:41-43,304-306,484-486,800-802,836-838`; `323` |
| 6.3 | Finer-grained options without a code change: none in the gateway's own auth. The gateway interceptor extension (`[[openshell.gateway.interceptors]]`) is an external service the operator would deploy. That is a **new component and a gateway change**, outside D-4 and this analysis. | VERIFIED-FROM-SOURCE (absence); extension noted only | `OS/docs/how-it-works/gateways/configuration.mdx:455-471,1019`; `multiplex.rs:268-300` |
| 6.4 | Not a mitigation: per-token limit of 3 concurrent SSH relays and the gateway-wide rate limit do not constrain Create/Exec. | VERIFIED-FROM-SOURCE | `grpc/sandbox.rs:3085-3100` |

### Q7. Audit evidence (D-T8 vii)

| # | Fact | Status | Evidence |
|---|---|---|---|
| 7.1 | For every call by a **user or mTLS operator** to a state-changing method, the gateway emits one OCSF API Activity record, with `actor.user` = the principal's subject, `src_endpoint` (immediate peer address), `api.operation`, `resources` (workspace and target), status and a `status_detail` (`rejected:<code>`/`error:<code>`/`no_op:`). The catalogue includes `CreateSandbox`, `DeleteSandbox`, `Stop/Start/Suspend/ResumeSandbox`, `UpdateSandbox`, `ExecSandbox`, `ExecSandboxInteractive`, `ForwardTcp`, `CreateSshSession`, `RevokeSshSession`, `ExposeService`, `DeleteService`, `Attach/DetachSandboxProvider`, `UpdateConfig`, provider and workspace writes. No bodies or credentials are recorded. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-server/src/auth/audit/catalog.rs:19-62`; `auth/audit.rs:696-707,853-890`; `OS/docs/observability/ocsf-json-export.mdx:62-70` |
| 7.2 | Read methods (`GetSandbox`, `ListSandboxes`, `GetSandboxLogs`, `WatchSandbox`) are **not** recorded per call. The only trace is an Authentication "logon" event the **first** time a replica accepts a given credential (deduplicated by a digest of principal + bearer), and for each SSH session token. | VERIFIED-FROM-SOURCE | `audit.rs:309-380`; `ocsf-json-export.mdx:55` |
| 7.3 | Denials (`missing_role`, `missing_scope`, `not_workspace_member`, `insufficient_workspace_role`, `platform_admin_required`) and authentication failures are recorded with the principal. Reasons are low-cardinality. | VERIFIED-FROM-SOURCE | `audit.rs:711-760`; `ocsf-json-export.mdx:32-60` |
| 7.4 | Sinks: (i) gateway stdout shorthand (`OCSF AUTH:`/`OCSF API:`) via tracing target `ocsf` at INFO, "subject to the diagnostic log filter", so whether it appears depends on the install's `log_level`/`RUST_LOG`; (ii) the opt-in JSONL file `[openshell.gateway.ocsf_log]` (Helm `server.ocsfLog.enabled`), which is **independent of `RUST_LOG`**; (iii) OTLP log export. Enabling (ii) or (iii) is a **gateway config change and restart**. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-ocsf/src/tracing_layers/event_bridge.rs:62-72`; `configuration.mdx:704-738,888-894`; `values.yaml:426-445`; `ocsf-json-export.mdx:71` |
| 7.5 | The identifier is the OIDC `sub`, **not** the IdP client id or its display name. The subject for a service account is the IdP's service-account user id. The owner must map it to the client before D-T8 (vii) can be read. `preferred_username` is only a display name. | VERIFIED-FROM-SOURCE | `audit.rs:696-699`; `oidc.rs:910-918` |
| 7.6 | Implication for D-T8 (vii) ("no Exec, Create, Delete or Expose by the Herdr principal"): a negative claim is supportable **only if** the OCSF stream was actually captured for the run window. A log filter that drops the records would make the check pass vacuously. The method needs a positive control (Section 5). `CreateSshSession` and `ForwardTcp` by the same principal are **expected** records and must be excluded explicitly. | Derived | n/a |
| 7.7 | Whether this install's console filter shows `OCSF` lines, whether `ocsf_log` or OTLP log export is enabled, retention, and who can read it. | UNKNOWN-NEEDS-OWNER | O-1, O-8 |

### Q8. mTLS non-operator client certificate

| # | Fact | Status | Evidence |
|---|---|---|---|
| 8.1 | **No OIDC issuer, client CA configured:** mTLS user auth defaults **on**. No authz policy is built (it exists only when OIDC is configured) and `admin_role` is empty, so a client-certificate holder gets **no role/scope check and is Platform Admin for workspaces**. Not narrower than auth-only. Only the operator-only methods (`GetProviderCredentials`) stay closed. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-server/src/cli.rs:1780-1793`; `multiplex.rs:324-328`; `lib.rs:651-654`; `workspace_authz.rs:263-265` |
| 8.2 | **OIDC issuer set:** mTLS user auth defaults **off**, unless `[openshell.gateway.mtls_auth] enabled = true` is explicit. If on, a cert principal has subject = CN and roles = the cert's **OU values**, and then passes the same `AuthzPolicy` and workspace membership as an OIDC user. So a cert is only narrow if its OU is exactly the user role (not the admin role, not `operator`) **and** its CN is a member of one workspace. The Helm-generated client cert is not documented to carry such an OU. | VERIFIED-FROM-SOURCE | `cli.rs:1780-1793`; `multiplex.rs:1620-1650,1355-1360,1395-1405`; `access-control.mdx:19,57` |
| 8.3 | `OU=operator` (when `operator_enabled`) is a cluster-wide operator with user and platform-admin capabilities plus `GetProviderCredentials`. Anyone who can issue certs under the trusted client CA can mint one. There is no per-certificate revocation (close connections and rotate the CA). | VERIFIED-FROM-SOURCE | `authentication.mdx:72-93`; `multiplex.rs:268-298` |
| 8.4 | Conclusion: option (c) is **not** narrower unless the install is OIDC+RBAC **and** `mtls_auth.enabled` **and** certs are issued with a user-only OU, and the client CA is not shared with operator issuance. The first condition equals option (a)'s precondition, so (c) adds a PKI burden without a better bound. | Derived | n/a |
| 8.5 | This install's client CA, `mtls_auth.enabled`, `operator_enabled`. | UNKNOWN-NEEDS-OWNER | O-1, O-2 |

### Q9. SSH session token

| # | Fact | Status | Evidence |
|---|---|---|---|
| 9.1 | `CreateSshSession` mints a random UUID token stored in the gateway store (bound to the sandbox id and the workspace), default TTL **86400 s**, configurable by `ssh_session_ttl_secs` (0 = never expires). | VERIFIED-FROM-SOURCE | `OS/crates/openshell-core/src/config.rs:1404-1406`; `config_file.rs:148`; `grpc/sandbox.rs:3460-3483` |
| 9.2 | The token goes into the ProxyCommand **argv**: `openshell ssh-proxy --gateway <url> --sandbox <S> --workspace <W> --token <T> --gateway-name <G>`, so it is visible in `ps` and `/proc/*/cmdline` to every UID that can see the process (here, all panes). `ssh` also holds it as a `-o ProxyCommand=...` argument. | VERIFIED-FROM-SOURCE | `OS/crates/openshell-core/src/forward.rs:931-948,955-967`; `ssh.rs:166-205` |
| 9.3 | The token is **not sufficient alone**: an SSH target needs a non-empty token **and** an authenticated principal that passes workspace `user` authorization for that sandbox (`ForwardTcp` is a `bearer` method). The token is checked for not-revoked, matching sandbox id and expiry. It is **not bound to the creating principal**, so any workspace-`user` principal that learns it can use it for that sandbox. At most 3 concurrent relays per token. | VERIFIED-FROM-SOURCE | `grpc/sandbox.rs:2859-2890,2975-3100`; `proto/openshell.proto:284-286` |
| 9.4 | Revocation: `RevokeSshSession` (workspace `user`, `sandbox:write`) marks the record revoked. `openshell sandbox connect` **never calls it**. The only caller in the CLI is the `sandbox forward` path. Therefore the connect token lives until TTL. Whether revocation drops an already-established relay is not determined here. | VERIFIED-FROM-SOURCE (no revoke on connect); UNKNOWN (effect on live relay) | `grep` of `OS/crates/openshell-cli/src`: only `run.rs:2474-2482`; `grpc/sandbox.rs:3532-3580` |
| 9.5 | Net effect for the proposal's §4.1 claim "adds no capability beyond the credential already present": **confirmed**, with two refinements: the token is not principal-bound, and it is stronger than "no capability" in one case: a token copied out of `ps` plus any other workspace-`user` principal in the scratch workspace gives an attach path. In this design the only such principal is the run principal itself, which is already in the pod. | Derived | n/a |

## 2. Same-UID reality (what tmpfs and env allowlists do and do not protect)

All panes, `hn-attach`, the `openshell` child and the agent shells in the Herdr pod run as one UID.

**They do protect against (accidental or persistence-class exposure):**
1. **Persistence to the home PVC.** Longhorn snapshots, backups, replica copies, and a later pod replacing the volume
   cannot contain `oidc_token.json`, `metadata.json` or the secret, if `XDG_CONFIG_HOME` (and `HOME`, see 1.9) point
   at tmpfs. (Verified path logic: 1.7, 1.9.)
2. **`session.json` and Herdr state.** Herdr records pane `agent_resume` argv, so the credential must never be in
   argv. Env-only delivery to the child keeps it out of that file. (Whether Herdr stores any pane environment is not
   verified here: UNKNOWN, an owner-free local check on the isolated Herdr belongs to the hn-attach/local D0 agent.)
3. **Inherited environment.** The EXP-002 `env -i` allowlist stops pod env vars from reaching every pane shell and
   every agent. A secret exported only into the `openshell` child is not in the pane shell's environment.
4. **Accidental logging.** `env`, `set`, shell history, `hn-attach`'s own log and agent transcripts do not capture a
   value that is never in the pane's env or argv. `hn-attach` must not log argv or the credential file path content.
5. **Casual `cat` of the Secret volume** from a pane that does not know the path.

**They do not protect against any process in the pod (all same UID):**
1. Reading the credential file (a mounted Secret file is readable by the container UID; file mode only matters
   across UIDs). A tmpfs does not change that.
2. Reading `/proc/<pid>/environ` of the `openshell`, `ssh` and `ssh-proxy` children (1.11). Same-UID read is
   permitted; Yama `ptrace_scope` restricts ptrace attach, not this read **(general)**.
3. Reading `oidc_token.json` (0600, same UID) and the session token in `ps` (9.2).
4. Using the credential **from anywhere**: the client secret is a portable bearer for the IdP token endpoint. A
   compromised pane can exfiltrate it and mint tokens from outside the pod if the IdP is reachable. NetworkPolicy
   limits pod egress, not the secret's use elsewhere. Revocation at the IdP is the only bound, which is why D-T9
   requires owner-confirmed revocation.
5. Kubernetes-side exposure of the Secret object (anyone with `get secret` in the scratch namespace, including the
   cluster-admin harness credential per STAGE-C-PROPOSAL.md:257).
6. A tmpfs is memory-backed: it is lost on pod replacement. That is intended (each incarnation must re-bootstrap per
   1.5) but means D-T4a/D-T4b restored panes need the bootstrap to run again. `hn-attach` must handle "token cache
   empty" as a normal start.

State for the record: **tmpfs, env allowlists and file modes are hygiene controls against persistence and accident.
The trust boundary is the pod.** D-T8 (i) tests the former, not the latter.

## 3. D1 blocker logic

D1 is **unblocked only if all of B1-B8 hold**. Any "no" or "unknown" in B1-B4 is a blocker; B5-B8 are decisions.

| ID | Condition | Resolved by | Source basis |
|---|---|---|---|
| B1 | OIDC issuer set, and **both** `admin_role` and `user_role` non-empty (RBAC), including any env/arg overrides on the workload. Not auth-only, not mTLS-only, not `allow_unauthenticated_users`. | O-1, O-2, O-3 | 2.2-2.5, 8.1 |
| B2 | The run principal is **not** Platform Admin: its roles claim contains `user_role` and does **not** contain `admin_role`. The roles claim path matches `roles_claim`. | O-5, O-6 | 2.6, 4.1 |
| B3 | The run principal's `sub` is a member (role `user`) of **exactly one** scratch OpenShell workspace, and of no other (including `default`). Only that workspace holds the run's provider. | O-4, O-7 | 4.1-4.3, 5.5 |
| B4 | Positive and negative identity probes by the owner agree: `whoami` shows `identity_provider: oidc`, roles `[user_role]`; other workspaces are denied. | O-6, O-7 | 4.2, 2.6 |
| B5 | `scopes_claim`: record it. Not a blocker either way (3.4). If set, the IdP client's scopes include `sandbox:read`, `sandbox:write` **and `config:read`** (needed by `sandbox get`; not necessarily `openshell:all`). If unset, the IdP scopes are not enforced and must not be cited as a control. | O-1, O-5 | 3.1-3.4 |
| B5b | **Positive scope probe (D1 gate):** as the principal, `openshell sandbox get <S> --workspace <scratch>` succeeds (exercises `GetSandbox` + `GetSandboxConfig`), and `sandbox get <X> --workspace default` returns the masked NotFound for an `<X>` that **exists** in `default` (an absent name gives NotFound to members too). | O-7 | 3.3, 4.2 |
| B6 | CLI compatibility: the IdP accepts `client_secret_post`; issues a token whose `aud` equals the gateway `audience`, and whose roles claim path is populated for the service account; the token lifetime is known; the IdP discovery document is reachable from the Herdr pod; the metadata bootstrap (1.5) is accepted by `hn-attach`. | O-5, O-11, O-12 | 1.2-1.8 |
| B7 | D-T8 (vii) method decided and **has a positive control**: either the OCSF stream (JSONL or OTLP) is already enabled, or the owner accepts a gateway config change to enable it, or the owner accepts reading gateway stdout and shows that `OCSF API:` lines appear for an owner mutation. Without one of these, D-T8 (vii) must be recorded as **not measurable**, not as PASS. | O-1, O-8, O-9 | 7.1-7.7 |
| B8 | D-T7a P3 chosen (Section 6). | owner decision | 9.3, 1.11 |

**Hard stops (not fixable without a new decision):** auth-only or mTLS-only gateway (B1); the owner cannot confirm
the principal's roles (B2); the scratch workspace cannot be created without giving the principal an admin
membership; `ssh` relay requires a role the owner will not grant. In those cases D1 is BLOCKED pending a new
security/architecture decision. Do not fall back to owner-admin device login, and do not assume mTLS is narrower
(D-4 text, and Q8).

**Why not inferred (Section 4):** Stage B/C used the owner's interactive OIDC login (RECORDED-IN-REPO,
`k8s/README.md:19`, `STAGE-C-PROPOSAL.md:256`). A successful owner login is consistent with RBAC **and** with
auth-only, and the owner may be a Platform Admin in either. The chart's value comments say "leave empty for
authentication-only" (`values.yaml:704-709`), and the docs say omitted fields mean RBAC (`access-control.mdx:83-85`);
the rendered file decides, so the owner must read it.

## 4. What the repo already records (RECORDED-IN-REPO)

| Fact | Cite |
|---|---|
| Gateway v0.1.9 (digest in README), one-replica StatefulSet, `workspace_mode = "shared"` | `experiments/exp-008/k8s/README.md:15` |
| `shared` is a namespace mapping, not storage and not isolation evidence | `k8s/README.md:16`; `STAGE-C-PROPOSAL.md:55` |
| Gateway is OIDC-authenticated: the CLI ran with the owner's interactive OIDC login, logged out at the end | `k8s/README.md:19`; `STAGE-C-PROPOSAL.md:256` |
| RBAC mode, roles, scopes claim, workspace layout are **not** recorded (and must not be, with hostnames) | `STAGE-D-PROPOSAL.md:§4.2` last paragraph |
| Stage B/C CLI used no `--workspace`, so the CLI default workspace (`default`) applied | `k8s/stageb.sh:133`; `stage-c/stagec.sh:204` |
| Stage C used a cluster-admin kube credential for the harness | `STAGE-C-PROPOSAL.md:257` |

## 5. D-T8 audit method (proposal for owner decision, not accepted)

Goal of (vii): show the Herdr principal made no `ExecSandbox*`, `CreateSandbox`, `DeleteSandbox`, `ExposeService` call.

1. **Identify the principal** by `sub` (7.5) from the owner's whoami output (O-6) and bind it in the run record as
   `<sa-subject>`. Do not record the client id or hostnames.
2. **Capture window.** Record gateway pod name and the UTC start/end of the run. Capture the OCSF stream for that
   window from whichever sink B7 selects. Prefer JSONL or OTLP (independent of `RUST_LOG`); stdout is acceptable
   only after a positive control.
3. **Positive control (required).** Before D1, the owner performs one benign mutation as themself or as the
   principal (for example, the harness's own `CreateSshSession` by the principal is already a record) and shows a
   matching `OCSF API:` record in the same sink. The expected, whitelisted records for the principal are
   **multiple** `CreateSshSession` and `ForwardTcp` per reattach (see 'Gateway calls made by hn-attach' below) (both `CREATE`/`OTHER` activities), plus first-use AUTH logon events.
4. **Negative claim.** For the window and `<sa-subject>`, count API Activity records whose `api.operation` is in
   {`ExecSandbox`, `ExecSandboxInteractive`, `CreateSandbox`, `DeleteSandbox`, `ExposeService`, `AttachSandboxProvider`,
   `DetachSandboxProvider`, `UpdateSandbox`, `StopSandbox`, `StartSandbox`}. PASS requires 0 and requires the
   positive control. Record the owner's own sandbox create/delete separately by their own `sub`.
5. **Not covered by (vii):** reads (7.2). Use the first-logon event and the gateway's per-credential logon to show
   which credentials were used; do not claim "no reads".

If none of the sinks can be made to show records, D-T8 (vii) is **UNMEASURED**, and the run should stop at the
decision rather than proceed with an untested claim.

### Gateway calls made by hn-attach (for D-T8 expectations)
- Each `sandbox get`: `GetSandbox` (`sandbox:read`) + `GetSandboxConfig` (`config:read`). Reads, not audited per call.
- Each `sandbox connect` attempt: `CreateSshSession` (an **audited write**, mints a new token), then `ForwardTcp` via
  the `ssh-proxy` child (plus its own `GetSandbox` for the owner hint). `connect` has an internal recovery loop of
  about 60 s that can mint further sessions, nested inside hn-attach's 120 s retry budget, so one reattach can produce
  several `CreateSshSession`/`ForwardTcp` records.
- Session tokens are never revoked by `connect` and live for the 24 h TTL, so tokens accumulate until expiry; record
  the count in D-T9 residue.
- Whitelist for D-T8 (vii) is therefore any number of `CreateSshSession` and `ForwardTcp` (and first-use logon
  events) by the principal; the forbidden set is unchanged.

## 6. D-T7a P3: independent second attachment source

**Constraint:** independent of the Herdr server and its pod, no second OpenShell credential broader than the run
principal, no `kubectl port-forward` (STAGE-D-PROPOSAL §4.3).

| Option | Credential used | Independence | Exposure added | Verdict |
|---|---|---|---|---|
| (1) **Second scratch pod** running `openshell sandbox connect S` under a scripted pty, with the **same run principal** (same Secret, mounted read-only) | Same run principal | Separate pod: own network source, PID namespace, own tmpfs config root, no Herdr. Gateway sees a different peer address and a distinct `ForwardTcp`/session token. | The Secret is mounted in one more pod in the same scratch namespace; one more NetworkPolicy entry. Pod is deleted at D-T9. | **Recommended** |
| (2) `kubectl exec` into the Herdr pod | Same run principal (file); transport uses the harness's **kube** credential (cluster-admin per STAGE-C-PROPOSAL §3) | Same pod, same UID, same network source and filesystem as P2. Weaker independence: shared `/proc`, shared hn-attach state. | No new pod; relies on a broad kube credential for the transport. | Fallback only |

**Recommendation: option (1).** Rationale: (a) the independence the test needs is of the attaching client, and a
separate pod is the only choice that provides a different process tree and network source; (b) it uses the same
run principal, so it needs no extra OpenShell right and does not widen what a compromised pane can do beyond the
existing pod (the secret is already readable there, so a second copy of the same Secret object adds one pod, not
one principal); (c) it avoids driving a pty through `kubectl exec`, since the scripted client can record its
banner and the typed token to the pod log and the harness reads `kubectl logs`; (d) it can use the **same pinned
Herdr image digest** with a different command, so no new image is needed; (e) the gateway's per-token limit and
the lease semantics are unaffected, because P3 mints its own session token.

Requirements for the harness agent: scratch-namespace NetworkPolicy parity with the Herdr pod (gateway Service,
DNS, IdP only); a separate `XDG_CONFIG_HOME` tmpfs in the pod; the same bootstrap (1.5); delete the pod at the end
of D-T7a and again in D-T9; record the pod's UID and image digest in the evidence.

## 7. OWNER-ONLY READ-ONLY CHECKS

Run these yourself. Nothing here needs an agent, an agent credential, or a mutation. Post **only** the redacted
output described. Replace `<...>` with your values locally; do not paste hostnames, issuer URLs, namespaces you want
private, subjects, tokens or secrets. Items marked **(live)** contact the gateway as you and are read-only RPCs.

Tier A (config only, no principal credential, no gateway contact) resolves B1, B5, B7 and part of B6. Do these
first. Tier B needs the dedicated principal to exist and is owner-run live. Tier C is IdP-side.

### Tier A: gateway configuration (offline-equivalent)

**O-1. Rendered gateway.toml, selected keys only.** Resolves Q2.7, Q3.5, Q7.7, Q8.5; B1, B5, B7.
```
kubectl -n <GW_NS> get configmap <RELEASE>-config -o jsonpath='{.data.gateway\.toml}' \
 | awk '/^\[/{print; next}
        /^[[:space:]]*issuer[[:space:]]*=/{print "  issuer = <set>"; next}
        /^[[:space:]]*(admin_role|user_role|roles_claim|scopes_claim|audience|workspace_mode|enabled|operator_enabled|allow_unauthenticated_users|ssh_session_ttl_secs|client_ca_path|rotation|log_level|disable_tls)[[:space:]]*=/{print "  " $0}'
```
Post the output. Replace `audience` with `<redacted>` if it looks like a URL. `client_ca_path` presence only
(the path is fine). If the ConfigMap name differs, `kubectl -n <GW_NS> get cm` and say which.

**O-2. Overrides on the gateway workload (names only).** Resolves B1 (env can override the file). Resolves Q8.5.
```
kubectl -n <GW_NS> get statefulset,deployment -o jsonpath='{range .items[*].spec.template.spec.containers[*]}{range .env[*]}{.name}{"\n"}{end}{range .args[*]}{@}{"\n"}{end}{end}' \
 | sed 's/=.*//' | grep -i -E 'OIDC|MTLS|OPERATOR|CLIENT_CA|SSH_SESSION|UNAUTH|LOG|WORKSPACE|OCSF|^--' | sort -u
```
Post the name list only. If any `OPENSHELL_OIDC_ADMIN_ROLE`, `OPENSHELL_OIDC_USER_ROLE`, `OPENSHELL_OIDC_SCOPES_CLAIM` or
`--oidc-*role*` appears, state its value yourself as one of `set-nonempty` or `empty`.

**O-3. GitOps values, keys only.** Resolves B1 if O-1 is inconclusive; confirms intent.
```
grep -n -E 'adminRole|userRole|scopesClaim|rolesClaim|admin_role|user_role|scopes_claim|roles_claim|workspace_mode|workspaceMode|clientCaSecretName|mtls_auth|operator_enabled|ocsfLog|logLevel|allow_unauthenticated|ssh_session_ttl|sshSessionTtl' <your values files>
```
Post `file:key: value` for non-secret keys. Write `issuer: <set>` instead of any URL.

### Tier B: workspace and identity facts (live, read-only, owner-run)

**O-4. Workspaces and membership (as a Platform Admin; your own session, not the principal).** Resolves Q4.6; B3.
```
openshell workspace list
openshell workspace member list --workspace <SCRATCH_WS>
openshell workspace member list --workspace default
```
Post: workspace names (rename to `<scratch>`/`default`), and for each member list only `role` and the count, with
subjects as `<sub-1>`, `<sub-2>`. State whether the scratch workspace exists and holds only the run's provider.

**O-6 + O-7 (+ O-11). Identity and isolation as the dedicated principal: one owner-run script.** Resolves B2, B3,
B4, B5b, Q1.13, Q4.5. Run it **after** you have created the IdP client (O-5), yourself, in your own interactive terminal:
```
experiments/exp-008/stage-d/d1/owner-identity-check.sh
```
[`d1/owner-identity-check.sh`](d1/owner-identity-check.sh) replaces the earlier inline commands. Those commands lost
the temporary directories between calls, and they passed the secret through `env` argv.

- **Checks before the secret is used.**
  - It requires an interactive terminal. This is a convenience against accidental non-interactive runs, **not** a
    control: a same-UID agent can fake a terminal.
  - It refuses an openshell whose version is not 0.1.9, and it refuses a non-`https://` issuer or endpoint.
  - On the terminal only, it shows the resolved openshell path and sha256 (with a warning if it is not the pinned
    linux-musl build), the issuer host, the gateway host and the client id. It then requires a typed `yes` before
    it reads the secret.
  - Check these yourself: a preset `OC_*` variable or an earlier `openshell` on PATH would otherwise decide where the
    secret goes.
- **Private root.** It creates **one** private temporary root (`umask 077`, mode 0700) and points `HOME` and
  `XDG_CONFIG_HOME` at it for **every** openshell call.
- **Setup and read-only phases are separate:**
  - **SETUP (contacts the IdP only, not the gateway).** `gateway add <endpoint> --name d4check --oidc-issuer ...
    --oidc-client-id ... --oidc-audience ... --oidc-scopes "<granted scopes>"` registers the gateway in the temporary
    root and runs the client-credentials grant (1.4).
    - The secret is read with `read -s` from the terminal into a shell variable.
    - It is exported only into that one child's environment, through a subshell, never through argv, so it does not
      show in `ps`.
    - It is unset right after.
    - It is never written to a file, the repo or shell history.
    - The token cache's mode is printed. The token's claims are printed as names, shapes and match booleans only (O-11).
  - **READ-ONLY (gateway).** `whoami --output json`, then the probes below. No secret is in the environment for these
    calls; they use the cached token. The script never issues create, member add, delete, exec, connect or forward.
- **Same-UID limits (general).**
  - While `gateway add` runs, the secret is in that process's `/proc/<pid>/environ`.
  - The token cache sits in the temporary root for the duration of the run.
  - Modes 0700/0600 protect both only against other UIDs, not against processes of your own UID.
  - So run it in a session where no agent is active.
- **Cleanup.** On every exit, including Ctrl-C, the temporary root, which holds the metadata and the token cache, is
  removed. The IdP token is **not revoked** by this; it expires after the printed `lifetime_s`.
- **Non-secret inputs.** The endpoint, issuer, client id, audience, scopes, workspace and sandbox names are prompted
  for, or taken from `OC_*` environment variables. They are typed at a prompt, so they stay out of the shell history.
- **Output.**
  - The subject is replaced by `<sa-subject>`, including the server's `--subject` hint in denial messages.
  - URLs, UUIDs and the names you typed are replaced by placeholders.
  - Role and scope names are posted.
  - Redaction is string-based. Read the output before posting it, especially if one of your names is a substring of
    another.

Request **only the scopes O-5 shows as granted**. If `scopes_claim` is set, an IdP may refuse a token request for a scope
the client lacks.

| Probe | Call | RPC: scope, role | Expected (RBAC, correct membership) | Status |
|---|---|---|---|---|
| — | `whoami` | `GetCurrentUser`: none (bearer only) | `identity_provider: oidc`; `roles` = `[user_role]` and no `admin_role`; `scopes` include `config:read` when `scopes_claim` is set | required |
| R1 | `sandbox list --workspace <scratch>` | `ListSandboxes`: `sandbox:read`, workspace `user` | succeeds | required |
| R2 | `sandbox get <S> --workspace <scratch>` | `GetSandbox` `sandbox:read` + `GetSandboxConfig` `config:read`, workspace `user` | succeeds (B5b); needs an existing sandbox | required (skipped and reported if no sandbox is given) |
| R3 | `sandbox list --workspace <other>` | `ListSandboxes`: `sandbox:read`, workspace `user` | `PermissionDenied` "not a member of workspace" (exact text only) | required |
| R4 | `sandbox get <X> --workspace <other>` | `GetSandbox`: `sandbox:read`, workspace `user` | masked `NotFound` "sandbox not found"; evidence **only if `<X>` exists** in `<other>` | required (INCONCLUSIVE when no existing `<X>` is given) |
| W1 | `workspace list` | `ListWorkspaces`: **`workspace:read`**, role `user` | lists only `<scratch>` | **optional** |
| W2 | `workspace member list --workspace <other>` | `ListWorkspaceMembers`: **`workspace:read`**, workspace `user` | denied (non-member) | **optional** |

RPC annotations: `OS/proto/openshell.proto:32-35,83-89,456-463,816-822,852-858`. **VERIFIED-FROM-SOURCE.**

- The required probes use only `sandbox:read` and `config:read`. They are inside the scopes recommended in B5.
- W1 and W2 need `workspace:read`, which the recommended scope set does **not** include. So W1 and W2 are optional.
  Run them only if `scopes_claim` is unset or `workspace:read` is granted (`OC_WORKSPACE_PROBES=yes`).
- A `scope '...' required` failure is reported as **INCONCLUSIVE**. It is **not** evidence that the sandbox is
  isolated, and it is not evidence that it is not isolated.
- **What a denial does and does not show** (`OS/crates/openshell-server/src/auth/workspace_authz.rs:153-194`;
  `grpc/sandbox.rs:197-233`):
  - The membership lookup does not check that the workspace exists. A mistyped `<other>` also returns "not a member".
    R3 therefore counts only if `<other>` exists (per O-4) and R1 passed.
  - `GetSandbox` returns the same masked NotFound to a non-member and to a member asking for an absent sandbox. R4
    therefore counts only for a sandbox that exists in `<other>`.
  - Any other denial text, such as an ingress 403/404, is reported INCONCLUSIVE.
- An unexpected success of R3 or R4 is reported as a B1/B3 failure: D1 stays BLOCKED.
- B3 ("member of exactly one workspace") rests on O-4 (your Platform Admin member lists) when W1/W2 are not run. R3/R4
  show only that the one `<other>` workspace you name is denied.
- The real subject is never in the posted output. For the D-T8 filter (Section 5 step 1), `OC_SHOW_SUBJECT=1`
  prints it to your terminal only, marked `LOCAL ONLY`. It can also be read at the IdP (4.5).
- **Do not** run `workspace create`, `member add`, or `sandbox create` as the principal. Under auth-only they would
  succeed and mutate state.

### Tier C: IdP and operational facts

**O-5. IdP client facts for the dedicated client (no secret).** Resolves Q1.13; B2, B5, B6.
Post yes/no for each, from the IdP console: service-account/client-credentials grant enabled; `client_secret_post`
accepted (client authentication = secret); service account holds the realm role equal to `user_role` and **not**
`admin_role`; an audience mapper makes `aud` equal the gateway `audience`; the client's scopes (list names only; confirm `config:read` is granted);
the access-token lifespan (minutes); no refresh/offline tokens issued; the secret can be revoked and rotated by you.

**O-11. Token claims (names and shapes only).** Resolves B2, B6, Q1.13. The O-6/O-7 script already prints this, from the
token in its temporary root; it never prints the token itself. The manual form below is only for a token you obtained another way and never paste:
```
printf '%s' "$TOKEN" | cut -d. -f2 | tr '_-' '/+' | awk '{while(length($0)%4)$0=$0"=";print}' | base64 -d \
 | uv run python -I -c 'import sys,json;c=json.load(sys.stdin);print({"aud":c.get("aud"),"azp":c.get("azp"),"lifetime_s":c["exp"]-c["iat"],"roles":(c.get("realm_access") or {}).get("roles"),"scope":c.get("scope"),"sub_is_uuid":len(str(c["sub"]))==36})'
```
Post that dictionary only. Use the claim names your `roles_claim`/`scopes_claim` actually point at (the example is
Keycloak-shaped).

**O-8. Does the gateway console show OCSF records at the current filter?** Resolves Q7.4, Q7.7; B7.
```
kubectl -n <GW_NS> logs <gateway-pod> --since=30m \
 | grep -E 'OCSF (AUTH|API):' | sed -E 's/[0-9a-f]{8}-[0-9a-f-]{27}/<uuid>/g; s/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/<ip>/g' | head -20
```
Run it shortly after you perform any owner mutation or login. Post the lines, with any subject replaced by `<sub-N>`.
If it prints nothing, say so; that means B7 needs the OCSF JSONL or OTLP sink (a gateway config change that only you
can approve).

**O-9. Positive-control decision.** Resolves B7. State one of: (A) JSONL/OTLP already enabled, with the retention
period; (B) you will enable `server.ocsfLog.enabled` for the run (gateway restart, your GitOps change); (C) stdout is
sufficient per O-8; (D) none: record D-T8 (vii) as unmeasured.

**O-12. Reachability for bootstrap.** Resolves B6. Confirm yes/no: the IdP discovery and token endpoints are
reachable from a pod in the scratch namespace (with NetworkPolicy as you intend to apply it), and the issuer URL in
the gateway's OIDC config is the one the token's `iss` carries. Post yes/no only.

**O-10. Session TTL and scratch-pod decision.** Resolves Q9.1 and B8. From O-1 post `ssh_session_ttl_secs` (or
"unset" meaning 86400). Record your choice for D-T7a P3: Section 6 option (1) or (2).

## 8. Not covered, by design

- No broker, no gateway code or config proposal beyond reading existing settings. Enabling the OCSF sink (B7 option
  B) is the owner's existing-config choice, not a change this analysis recommends.
- No test of live behaviour (revocation effect on an open relay, mid-stream token expiry, lease interaction).
  Those are D1 measurements, not prerequisites.
- IdP product behaviour is not verifiable from OpenShell source and is limited to the owner checks above.
