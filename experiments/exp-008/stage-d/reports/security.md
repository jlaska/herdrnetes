# Security-analysis agent report (EXP-008 Stage D0, owner decision D-4)

Agent-generated. Offline only. Deliverable: `experiments/exp-008/stage-d/SECURITY-PREREQS.md`.
Nothing run against a cluster, gateway, IdP or credential. Nothing committed.

## Method
Read the brief, STAGE-D-PROPOSAL §4/§6.3, and the pinned OpenShell v0.1.9 source (tarball sha256
`e92705150f012d8d0b080db9af3c2c38df3425782cc68355b9179342e59531ba`): docs (access-control, authentication, workspaces,
Kubernetes workspaces, observability), `crates/openshell-server` (auth, authz, workspace_authz, multiplex, grpc/sandbox,
workspace, audit), `crates/openshell-cli` (oidc_auth, gateway, ssh, main), `crates/openshell-bootstrap`,
`crates/openshell-core` (config, paths, forward), the Kubernetes driver README and the Helm chart (values,
`_toml.tpl`, `gateway-config.yaml`), and `proto/openshell.proto` authorization annotations. Searched the repo for
recorded gateway auth mode (none beyond `workspace_mode = "shared"` and the owner's interactive OIDC login).

## Verdict
D1 on D-4: **BLOCKED pending owner facts.** Option (a) is viable in source if and only if the gateway is OIDC with
both role names non-empty (RBAC), the principal is role `user` only, and it is a member of exactly one scratch
workspace. If the gateway is auth-only or mTLS-only, the principal is Platform Admin of all workspaces: hard block.

## Key verified findings
- CLI client-credentials is supported only via env `OPENSHELL_OIDC_CLIENT_SECRET`; client id, issuer, audience and
  scopes come from gateway metadata (`gateway add --oidc-*`). A bootstrap `gateway login`/`gateway add` is required
  before `sandbox connect` (no stored token means a hard error). Token cache is
  `$XDG_CONFIG_HOME/openshell/gateways/<name>/oidc_token.json`, 0600 in 0700 dirs, no refresh token, renewal repeats
  the grant and needs the secret again. Config root falls back to `$HOME/.config` only if `XDG_CONFIG_HOME` is empty.
  `ssh` and the `ssh-proxy` child inherit the full env, so the secret is in `/proc/<pid>/environ` of three processes.
- Auth-only requires explicit empty `admin_role` AND `user_role`; omitted keys mean RBAC with defaults; the Helm
  legacy empty values are dropped, not rendered as `""`. Env/args on the workload override the ConfigMap file.
- Scope checks are skipped when `scopes_claim` is empty. Scopes cannot narrow attach: `CreateSshSession` and
  `ForwardTcp` need `sandbox:write`, the same scope as Exec/Create/Delete/Expose. Role `user` is all-or-nothing; no
  finer-grained option without a code change or a new interceptor component.
- Workspace membership is a gateway-store record keyed by IdP `sub`, enforced before sandbox lookup on every
  sandbox RPC (non-members get a masked NotFound). A `user` member cannot create workspaces or add members.
- `workspace_mode = "shared"` is a namespace mapping only. Gateway API isolation does not depend on it, but there is
  no Kubernetes-level separation between workspaces in that mode.
- mTLS-only: every cert holder is Platform Admin (no policy, empty admin role). With OIDC, mTLS user auth is off by
  default; if enabled, a cert is narrow only if its OU is exactly the user role. Option (c) is not narrower.
- Audit: one OCSF API Activity record per call to write methods (Create/Delete/Exec/ForwardTcp/CreateSshSession/
  Expose/Update...) with `actor.user` = OIDC `sub`. Reads are not recorded per call (only a first-use logon).
  Sinks: stdout at INFO under the install's log filter, opt-in JSONL, OTLP. Enabling JSONL/OTLP is a gateway config
  change.
- SSH session token: 24 h default (configurable), in ProxyCommand argv (visible in `ps`), not principal-bound,
  requires an authenticated workspace-`user` principal as well, max 3 relays per token, never revoked by `connect`.

## Recommendations (for owner review)
- D-T7a P3: a second scratch pod with the same run principal (same pinned image digest, scripted pty, logs read via
  `kubectl logs`); fallback `kubectl exec` into the Herdr pod.
- D-T8 (vii): require a positive control from the chosen OCSF sink before any negative claim; otherwise record
  "unmeasured".
- Same-UID: tmpfs/env allowlists are hygiene against persistence and accident, not a boundary.

## Unverified
Install's actual RBAC mode, scopes claim, mTLS settings, workspace layout, IdP behaviour (`client_secret_post`,
audience mapping, roles claim shape, token lifetime), console OCSF visibility, effect of token revocation on an open
relay, mid-stream token expiry behaviour. All are listed as owner checks O-1..O-12 in SECURITY-PREREQS.md §7.

## Corrections to STAGE-D-PROPOSAL §4.1 (suggested, for the proposal agent / owner)
- "UpdateConfig is admin-only" is more precisely workspace role `admin` (`proto/openshell.proto:484-486`), and
  `dual` auth mode; a `user` member is denied either way.
- "Auth-only OIDC mode makes every user a Platform Admin" is confirmed; add that mTLS-only also does.
- The session token is not principal-bound; "usable only with an authenticated principal" is correct but the principal
  need only be any workspace `user` of that sandbox's workspace.

## Update (review M2)
- `sandbox get` also calls `GetSandboxConfig`, which needs scope `config:read` (`proto/openshell.proto:456-463`,
  `run.rs:1643-1664`). With `scopes_claim` set, sandbox:read/write alone fail every get. SECURITY-PREREQS.md updated:
  row 3.3, B5, the `--oidc-scopes` example, O-5/O-6 (confirm `config:read`), new gate B5b (positive `sandbox get` on the
  scratch sandbox; masked NotFound on `default`), and a "Gateway calls made by hn-attach" section (multiple audited
  CreateSshSession/ForwardTcp per reattach, nested 60 s/120 s retries, tokens never revoked) feeding D-T8 (vii).
