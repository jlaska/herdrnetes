# MVP provisioner design (option B of MVP-D2)

*Agent-generated (Claude Code); offline design for [#141](https://github.com/jlaska/herdrnetes/issues/141). Status: **Proposed**. It implements [ADR-0003](../decisions/ADR-0003-agent-start-provisioner.md), which is itself Proposed and not accepted (it amends ADR-0002 decisions 1 and 7 and non-goals 3, 4 and 6). Grants no live authority.*

Inputs: [MVP-D2 evaluation](mvp-d2-agent-start.md) (PR #150), [design of record](mvp-platform.md), [Git credential delivery](git-credential-delivery.md), merged `platform/cli/src/hn/*`, `platform/contract/*`, `platform/images/herdr/*` (entrypoint, config, sshd shim), `deploy/base`, `deploy/components/remote-access`, Herdr v0.9.5 source (commit `2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01`).

Labels: **SRC** source-verified (read, not run), **DEM** demonstrated, **INF** inference, **HYP** untested, **P** proposal.

Owner decisions in force (2026-12-12): MVP-D2 = option B; the MVP user population is a single trusted operator; MVP-D1 = sshd sidecar on the private load-balancer pool; MVP-D3 per-sandbox provider with a single-repo token and no automatic raw-credential fallback; D4 Herdr stays at role `user` temporarily; D5 deletion-protection details; D7 N = 2 plus a 3rd started and deleted.

## 1. Components

```text
 client (LAN)                         Kubernetes namespace (platform)
 ┌──────────────┐  ssh -T (D1)   ┌──────────────────────── Herdr pod ───────────────────────┐
 │ herdr --remote│───────────────▶│ sshd sidecar ──(unix socket volume)──▶ herdr container   │
 │ --remote-     │  bridge only   │  (no credential,                       - herdr server     │
 │  keybindings  │                │   shim: 3 verbs)                       - hn-attach panes  │
 │  server       │                │                                        - hn-start trigger │
 └──────────────┘                │                                        - projected token  │
                                  └──────────────────────────────┬────────────────────────────┘
                                         TLS + SA token (aud hn-provisioner)
                                  ┌──────────────────────────────▼──────────────┐
                                  │ hn-provisioner Deployment (1 replica)        │
                                  │  HTTP API + embedded `hn` library            │
                                  │  gateway credential (own OIDC client)        │
                                  │  token store (per-alias), state volume       │
                                  └───────────────┬───────────────┬──────────────┘
                                                  │ gRPC/HTTPS    │ TokenReview
                                          OpenShell gateway   kube-apiserver
```

| Component | New or changed | Role |
|---|---|---|
| `hn-provisioner` (service) | **new**, `platform/provisioner/` | HTTP API in front of the `hn` library: start, abort, delete, list, status. Holds create authority and the alias token store |
| `hn-provisioner` image | **new**, `platform/images/provisioner/` | Python by digest, `openshell` CLI pinned like the Herdr image, the `hn` wheel and the service. Non-root, read-only root filesystem |
| `deploy/components/provisioner/` | **new** optional kustomize component | Deployment, Service, ServiceAccount, RBAC for TokenReview, NetworkPolicies, state PVC, SealedSecret references, ConfigMap, Herdr StatefulSet patch |
| `hn-start` trigger | **new**, `platform/trigger/hn-start` (POSIX sh), baked into the Herdr image | The in-pod native trigger: alias menu, API client, local pane flow |
| Herdr image | **changed** (`platform/images/herdr/`) | adds `curl`, `jq` (from the pinned apt snapshot), `hn-start` and a CA bundle mount path. The key binding is **not** baked; the component generates the config (section 1) |
| `hn` library | **changed** (`platform/cli`) | seams in section 6 |
| sshd sidecar shim | **unchanged** | still exactly `status client\|server --json` and `remote-client-bridge [--idle-timeout-v1]`; see section 8 |

**Component or base (REQ-021).** The provisioner is an **optional component**, not part of the base. The base stays a Herdr that holds no create path and no repository tokens; adding the component is what grants create authority, and it is an explicit, reviewable overlay change (like `remote-access`). **The key binding is not baked into the base config.** The image carries only the inert pieces (`hn-start`, `curl`, `jq`); the component's StatefulSet patch points `HERDR_CONFIG_PATH` at a ConfigMap it generates, containing the baked defaults plus the one `[[keys.command]]` entry (REQ-021 clean: no provisioner-specific behaviour in the base). Without the component, `hn-start` is never bound; run by hand it prints "provisioner not configured" and exits 2. The generated file replaces the whole Herdr configuration, so it must carry the operator's defaults (ADR-0003 Owner question 9: owner accepts).

## 2. Provisioner API (P)

Transport: HTTPS, port 8443, server certificate from a Secret, CA public certificate in a ConfigMap mounted into the Herdr pod (owner supplies both; no cert-manager assumed). Plain HTTP is refused. All endpoints except `GET /healthz` require `Authorization: Bearer <projected token>`.

Common rules: JSON bodies, `Content-Type: application/json`, size limit 4 KiB, unknown fields rejected, strict regexes on every value (the same regexes `hn` already uses: alias `[a-z0-9][a-z0-9-]{0,31}`, sandbox name `^hn-[a-z0-9-]{1,16}$` at most 19 characters, branch `[A-Za-z0-9][A-Za-z0-9._/-]{0,100}`, idempotency key UUID). Nothing from a request is ever interpolated into a shell line or an `openshell` flag; `hn`'s `build_create_argv` and the mutation classifier remain the only way to build argv.

| Method and path | Request | Success response | Purpose |
|---|---|---|---|
| `GET /healthz` | none | `200 {"ok":true}` | liveness; no detail, no secrets |
| `GET /v1/aliases` | none | `200 {"aliases":[{"alias","default_branch"}]}` | alias menu for the trigger |
| `POST /v1/starts` | `{"alias","branch"?, "idempotency_key"}` | `202 {"request_id","state"}`; the same key with **the same parameters** returns the same record; the same key with a different alias or branch is `409` (`reason: key_mismatch`, `hn_exit` 2) | begin a start |
| `GET /v1/starts/{id}` | none | `200 {"request_id","state","step","sandbox"?,"started_ms"?,"hn_exit"?,"leftovers":[...]}` | poll |
| `POST /v1/starts/{id}/ack` | `{"pane"}` (opaque pane id, validated) | `200` | trigger registered the pane. **Retryable for the whole TTL**, idempotent, and also accepted for an `unacknowledged` record |
| `POST /v1/starts/{id}/abort` | `{}` | `200 {"state":"aborted"}` or `200 {"state":"failed","hn_exit":7,"leftovers":[...]}` | the **explicit** trigger abort (pane registration failed, or the user cancelled). The only automatic-deletion path after `attach_ready`, and it goes through the protected delete (section 5 rule 3) |
| `POST /v1/starts/{id}/cleanup` | `{}` | `200 {"cleaned":[...],"leftovers":[...]}` | retry removal of the recorded leftovers of a `failed` request (journal-created items only) so the user does not need `openshell` commands |
| `GET /v1/sandboxes` | none | `200 {"sandboxes":[{"name","phase","created_by_request"?}]}` | gateway-side list, platform prefix only (the trigger joins with local panes) |
| `DELETE /v1/sandboxes/{name}` | `{"confirm": "<name>"}` | `200 {"deleted":true,"leftovers":[],"warnings":[...]}` | protected delete (probe with remote verification), no override. `warnings` carries the unmanaged-files count and `remote_verified` (the trigger shows them). The retyped name is the only confirmation (deliberate) |
| `GET /v1/status` | none | `200` limits in use **and what holds each slot** (acknowledged agents, `unacknowledged` starts, orphans, leftovers, indeterminate sandboxes), credential, token and TLS expiry days, gateway reachable, journal health | `hn status`-style health |

**States** of a start: `accepted`, `creating`, `waiting_ready`, `delivering_credential`, `hydrating`, `attach_ready` (carries `sandbox`, `started_ms`), `acknowledged` (terminal, success), `unacknowledged` (no ack within the TTL; **not terminal and never auto-deleted**, shown by `/v1/status`), `failed` (terminal, with `hn_exit` and `leftovers`), `aborted` (terminal).

**Error body:** `{"error":{"hn_exit":<int|null>,"name":"<exit name>","reason":"<short token>","message":"<text without secrets>"}}`. Mapping to `platform/contract/exit-codes.md` (no new exit code is added; the contract changes only by a PR naming every consumer):

| Situation | HTTP | `hn_exit` / name | Notes |
|---|---|---|---|
| Missing or invalid token, wrong ServiceAccount or pod | 401 / 403 | null | the provisioner's own authentication; not an `hn` outcome (rc 13 stays `hn-attach` only) |
| Malformed request, unknown field, unknown alias | 400 / 404 | 2 usage | |
| Create-form guard, name rule, identity guard, **limit or rate refused** | 403 / 429 | 3 guard (`reason`: `form`, `identity`, `quota`, `rate`, `busy`) | `busy` = a start is already in flight |
| Deletion protection: work at risk | 409 | 4 at-risk | message names the cause |
| Unknown state (fail closed) | 409 | 5 unknown | exactly like 4 |
| Gateway or authentication failure of the provisioner | 502 | 6 gateway | |
| Partial failure | 200 on a terminal record (`state: failed`) or 500 on a synchronous delete | 7 partial | `leftovers` is an exact list |
| Unhealthy status | 200 with `"healthy":false` | 8 unhealthy | |
| Internal bug | 500 | 1 error | |

**Authentication and authorization** (ADR-0003 decisions 3 and 4):
1. TLS server certificate; the trigger pins the CA from the mounted ConfigMap.
2. Bearer token: a projected ServiceAccount token, audience `hn-provisioner`, `expirationSeconds` 600, mounted into the `herdr` container (the sshd sidecar does not mount it, which is friction and not a boundary, section 8) at `/var/run/hn-provisioner/token`. The trigger re-reads the file per call.
3. The provisioner calls `TokenReview` (its ServiceAccount has only `tokenreviews.authentication.k8s.io` `create`) with the same audience, then requires: authenticated, username equals the Herdr ServiceAccount, and the `authentication.kubernetes.io/pod-name` extra equals the Herdr pod. Anything else is 403. TokenReview results are cached for at most 30 seconds and never beyond token expiry. (HYP: whether the pod-name extra is present when the ServiceAccount has automount disabled and the token comes from an explicit projected volume; behaviour on this cluster, including egress to the API server.) **What this buys is pod identity and defence in depth if NetworkPolicy ingress is not enforced; it does not separate the sshd sidecar from the `herdr` container (section 8).** The "minimal B" variant (ADR-0003 Owner question 7) drops items 2 and 3 and relies on NetworkPolicy ingress plus TLS client certificates.
4. Authorization: alias allowlist from the provisioner ConfigMap (the `hn` `[repos]` table, so aliases, URLs and default branches are the same as for the operator CLI); no other input selects what is created.
5. Limits (config, defaults P): `max_sandboxes = 3` (the D7 ceiling: two concurrent agents plus a third started and deleted) counted from `sandbox list` (prefix `hn-`) at request time, one start in flight (a second returns 429 `busy`), at most 6 accepted starts per hour (token bucket rebuilt from the journal), request body 4 KiB. The HTTP server (stdlib `http.server`) sets a socket read timeout (10 s), a header-size and request-line limit, a connection cap (8 concurrent) and drops idle connections, so a slow client cannot hold the worker. Config load **rejects two aliases whose sandbox slug (`naming.slugify`, 8 characters) collide**.
6. Every request is logged as one JSON line to stdout: time, request id, route, alias, sandbox, caller pod name, outcome, hn exit. No tokens, headers, repository contents or credential paths. A **central redaction filter** sits on every log sink and every response/error body (known secret values loaded by the provisioner, token-shaped strings, bearer headers), and `hn.exitcodes.sanitize` is applied to every text taken from the gateway or a sandbox. The subprocess runner uses an **environment allowlist** (only what `openshell` needs; the credential file path, never its value). Secret-hygiene tests with synthetic tokens assert all of it.

## 3. Start sequence and who performs each step

Exact order (`platform/cli/src/hn/lifecycle.py` `create` is the proven skeleton: create, `_wait_ready`, hydrate, baseline `sandbox get`, register pane):

| # | Step | Performed by | Detail | On failure |
|---|---|---|---|---|
| 0 | Key press, alias chosen | trigger popup (section 4) | lists aliases (`GET /v1/aliases`), user selects; generates an idempotency key | exit 2, nothing created |
| 1 | `POST /v1/starts` | trigger then provisioner | authenticate, authorize, check limits, **generate the planned sandbox name and the planned provider name and write the intent to the journal** (request id, alias, planned names, intent time), return 202 | 4xx, nothing created |
| 2 | Create sandbox | provisioner (`hn` `build_create_argv`) | `openshell sandbox create --workspace W --name N --from <digest> --provider <inference> -- hn-launch`. The journal records the attempted name before the call (including each retried name in the collision loop: "already exists" means **not ours**, never cleaned) and the outcome after it. **A create failure is not proof that nothing exists** (rc 124 timeout, 126, any non-zero, a killed process): on any non-definitive failure the provisioner runs `sandbox get <planned name>`; a sandbox that exists and passes the adoption test (section 5 rule 2) is recorded as created by this request and cleaned per rule 2 | cleanup (section 5) |
| 3 | Wait `Ready` | provisioner (`_wait_ready`) | bounded by `ready_timeout_s` | cleanup |
| 4 | Provider and credential delivery | provisioner | create provider `<N>-g` from the alias token over stdin (never argv or logs), attach to the sandbox. **HYP:** whether a provider attached after create reaches later processes, and whether `provider create` accepts stdin at all. If the live spike (#26) shows it must be bound at create, step 4 moves before step 2 inside the provisioner and nothing outside changes; the planned provider name was journaled at intent, so an abandoned provider is found and removed by name (rule 2) | cleanup |
| 5 | Hydrate | provisioner (`hn.repo` client, `sandbox exec hn-hydrate`) | clone, branch, ready marker | cleanup |
| 6 | Launch marker | provisioner | `sandbox get`: phase `Ready` and `main_process_started_at_ms` read as the identity baseline (as `create` does after hydration). State `attach_ready` with `sandbox` and `started_ms` | cleanup |
| 7 | Pane flow | trigger follower, **in the Herdr pod** | local `herdr`: workspace for the alias (create if absent) or `pane split`; `pane rename` to the sandbox name; `pane send-text hn-attach N MS` and `Enter` (mirrors `herdrctl.open_pane`); verify the registration appears in the local session (retry with a bounded wait: the session file may lag a pane change, HYP) | trigger closes a half pane (`herdr pane close`), then `POST abort` |
| 8 | `POST /v1/starts/{id}/ack` | trigger follower | marks `acknowledged`, closes the journal entry. Retried until success or the TTL | the record becomes `unacknowledged`, never deleted (section 5 rule 4) |

The trigger never talks to the gateway; the provisioner never talks to Herdr. Pane operations are local socket calls inside the Herdr container (SRC: custom commands receive `HERDR_SOCKET_PATH` and `HERDR_BIN_PATH`, `src/app/custom_commands.rs:244-254`), so the start needs **no ssh, no kubectl and no Kubernetes credential on the client**, before #25 (an operator attached with `kubectl exec -it` can use the same key) and after #25 (the user attached with `herdr --remote`). `herdr.access = kubectl|remote` is an `hn` operator-workstation setting and is not used by this path.

## 4. The in-Herdr trigger (P)

**Form: a `[[keys.command]]` popup, not the plugin.** Minimal native form with one action and alias input:

```toml
# generated by deploy/components/provisioner (not in the base config)
[[keys.command]]
key = "prefix+alt+n"   # to be checked against the 0.9.5 default bindings (HYP: clash)
type = "popup"
command = "/usr/local/bin/hn-start"
description = "start an agent"
width = "80%"
height = "60%"
```

Why this and not the thin plugin of #115: a popup is an interactive terminal process, so it can take the alias choice; there is no plugin registration state (`herdr plugin link` state lives in the user's Herdr home), no manifest and no extra trust surface (DOC `plugins.mdx`: plugins run with Herdr's full trust and are not sandboxed). SRC and DOC basis: custom commands of types `shell`, `pane`, `popup` and `plugin_action` are executed by the server (`src/app/custom_commands.rs:212-226`).

**The popup is modal and a start is long.** A popup receives all terminal input (including Escape) until its command exits (`configuration.mdx`); a start can take around fifteen minutes (create, Ready, hydrate); a popup needs an active workspace ("no active workspace" on a fresh Herdr) and a second press while one is open fails ("popup already open"). So the popup does **only the short, interactive part** and the long part runs detached:
1. `hn-start` (popup) lists aliases, takes the choice, calls `POST /v1/starts`, then launches the **follower** with `setsid` (own session, stdout and stderr to a per-request log under `/run/hn-start/`, mode 0600) and exits. The popup closes in seconds. The follower polls, does the pane flow, acks, and writes the outcome to its log and to a Herdr notification (`herdr notification ...`, DOC `cli-reference.mdx` Notifications) so a failure is visible without the popup.
2. **Cancel:** `hn-start --cancel <request>` (also a menu item) calls `POST abort` and signals the follower; the follower traps `INT`/`TERM`, aborts the request if it is before the pane flow, and leaves nothing running. A Ctrl-C in the popup before it detaches cancels the not-yet-created request.
3. **Lock:** one start at a time (the provisioner returns `busy`). A client-side lock file under `/run/hn-start/` (a tmpfs `emptyDir` mounted by the component, since the root filesystem is read-only) holds the follower pid; a stale lock (pid gone, or older than the start timeout plus margin) is ignored and replaced.
4. **First run:** a fresh Herdr has no workspace, so the popup cannot open. The entrypoint (or the first-run step of the runbook) creates a default workspace; `hn-start` also refuses with a clear message if none exists. Added to the live-verification list.
5. **Alternative:** `type = "pane"` (a temporary zoomed pane) for the follower if the popup behaves badly in live use (HYP).

**Requirement on the client:** attach with `herdr --remote <target> --remote-keybindings server`. With the default local keybindings the client clears custom commands (`src/client/shell/config.rs:237,325`); with `server` it binds the server's published commands and sends only the opaque id back (`config.rs:228-262,267`; `src/protocol/wire.rs:1006`). A saved-machine client merges the selected server's commands (the Local-source branch, INF). **Omitting the flag is silent: the key simply does nothing.** Mitigations: a runbook line at the top of the start-an-agent runbook, a client wrapper snippet that always passes the flag, and a hint in `hn doctor` ("if the start key does nothing, attach with `--remote-keybindings server`"). The server keybindings replace the user's local ones, so the generated `config.toml` must carry the defaults the operator expects.

**`hn-start` behaviour (POSIX sh + curl + jq):**
- reads the CA bundle and the token file; refuses to run if either is missing (rc 2);
- never echoes the token: curl reads the Authorization header from a config file on stdin (`-K -`) fed by a **here-document**, not a tty and not argv, so it is not in `ps`;
- validates every value it parses from a response with `case` globs (sandbox name `hn-*`, digits for `started_ms`) before using it in any `herdr` call; it never `eval`s or interpolates response text into a shell line;
- every provisioner-supplied text shown to the user (messages, leftovers, warnings) is passed through a strip of non-printable and control characters (an `hn.exitcodes.sanitize` equivalent, tested), and the server side already applies `sanitize`;
- menu: `[s]tart`, `[a]ttach`, `[d]elete`, `[l]ist` (unacknowledged starts are marked), `[c]ancel`. **`[a]ttach`** re-runs the pane flow (step 7, then ack) for an existing sandbox that is `attach_ready` or `unacknowledged` or has no local registration, for example after a Herdr restart during a start. It reads the sandbox's `sandbox`/`started_ms` from `GET /v1/starts/{id}` and never creates anything. The start-an-agent runbook mentions it;
- delete: lists sandboxes, requires the user to retype the sandbox name, calls `DELETE`, shows `warnings` (unmanaged files, `remote_verified`), then closes the matching pane (found in the local `session.json` with the same `jq` filter the tests compare against `hn.herdrctl.parse_registrations`); a refusal (rc 4 or 5) is printed with the cause and "override: run `hn delete NAME --discard-unpushed-work --confirm NAME` on the operator workstation";
- a hard timeout on every call, and an overall follower timeout that covers the whole start (create, Ready, credential, hydrate: about 15 minutes by this document's own figure, so the configured `ready_timeout_s` plus the hydrate bound plus a margin, not just `ready_timeout_s`); on expiry the follower reports and leaves the record for the provisioner's own TTL rules.

**Image delta:** `curl` and `jq` from the pinned apt snapshot (the Herdr image comment "No python3/git/node" stays true), `hn-start`, a CA ConfigMap mount.

## 5. Failure and cleanup (REQ-018, REQ-020)

**Journal.** An append-only JSON-lines file on a small PVC (storage class is an overlay value), fsynced before and after every gateway mutation: `intent{request,key,alias,planned_sandbox,planned_provider,t}`, `attempt{name}` (each name tried in the create collision loop), `created{sandbox}`, `provider{name}`, `attach_ready`, `acknowledged`, `aborted`, `cleaned{items}`, `leftover{items}`.
- **Write-ahead hooks (how it is wired).** `provision` and `protected_delete` take an optional `on_step` observer, and the provisioner also wraps its `Runner` in a **journalling decorator** that uses `hn.mutation.is_mutating` (the single classifier) to write an intent record before every mutating argv and a result record after it. Any argv the classifier calls mutating or unknown is therefore journaled; nothing mutating can bypass the journal.
- **Torn write:** a last line without its terminating newline, or that fails to parse, is discarded on replay (the preceding record stands, and the missing outcome is resolved by reading the gateway).
- **Compaction and retention:** terminal requests are compacted into a one-line summary after 7 days, the journal is rotated at a size bound, and open (non-terminal) requests are never dropped.
- **Journal loss** (volume lost): the next start proceeds, but ownership of any existing `hn-` sandbox is unknown, so none is ever auto-removed; they are reported as orphans (`/v1/status`, `hn sweep --dry-run`) and removed one at a time by the protected delete (MVP-D9). Whether the gateway offers sandbox labels or metadata to record request ownership on the sandbox itself is **HYP**; if it does, the label is written at create and used to rebuild ownership.
- **Idempotency key** is stored with the request parameters; the same key with different parameters is refused (`409`).

**Rules:**
1. **Only what this request created is ever removed.** Cleanup consults the journal. A sandbox or provider not recorded as created by the request is never touched (negative test: a pre-existing sandbox of the same repository and a pre-existing provider survive every injected failure). This is the #143 criterion.
2. **A failure before `attach_ready`** (steps 2 to 6): remove the sandbox, then its provider (no pane was attached and no user input was possible, so no work or conversation can exist). The order matches section 7: sandbox first (stops use), then provider. **Non-definitive create failures** (timeout, kill, any non-zero without a clear "refused" outcome): run `sandbox get <planned name>`. **Adoption test:** the planned name is adopted as ours only if it was **absent at intent time** (the intent record stores the absence check) **and** its creation or main-process start instant is not earlier than the intent timestamp; otherwise it is foreign and never touched. **Third outcome, indeterminate:** if the planned name exists, was absent at intent time, and neither its creation nor its start instant is available (a timed-out create that is still provisioning), ownership is **not provable**: nothing is deleted, the request ends `failed` with `hn_exit` 7 and the leftover "sandbox NAME exists, ownership not provable; inspect before removal", and the sandbox counts against the cap until an operator decides. *Foreign* means it existed at intent time or fails the timestamp comparison. After a crash with an `intent` but no outcome the same test applies on replay. An "already exists" refusal in the collision loop means the name is **not ours**, and it is journaled as an attempted name only. If a removal fails the record ends `failed` with `hn_exit` 7 and the exact `leftovers` (also in the journal, `GET /v1/starts/{id}` and `GET /v1/status`); `POST cleanup` retries them.
3. **Explicit abort after `attach_ready`** (the trigger's `POST abort`: the pane could not be registered, or the user cancelled): removal goes through the **protected delete** (the D5 probe, no override). A probe that is not clean leaves the sandbox in place and reports it.
4. **Never auto-delete after `attach_ready` otherwise.** A lost ack, a closed popup, a killed follower or a provisioner restart does **not** delete: the D5 probe covers Git state, not the agent conversation or other state on the volume. After the TTL (10 minutes, ack stays accepted during it and afterwards) the record becomes `unacknowledged`: it is surfaced in `/v1/status`, in the popup list and in `hn sweep --dry-run`, and removed only by an explicit abort or a deliberate protected delete. A later `ack` is still accepted and clears the mark.
5. **Idempotent retry:** the same key returns the existing record. A new key after a `failed` record starts a new sandbox only after the earlier request's resources are removed or listed as leftovers; leftovers do not block but stay in `/v1/status`.
6. **Provisioner restart:** replay the journal; a non-terminal request before `attach_ready` is advanced to rule 2; **records at or after `attach_ready` are never touched** (rule 4). Steps are idempotent (`sandbox get` before a retry, `provider list` before `provider create`).
7. **Single in-flight start** removes interleaved cleanups.
8. **Orphans** (platform-prefix sandboxes with no journal entry or no Herdr registration) are reported by `GET /v1/sandboxes` joined by the trigger with local registrations, and by `hn sweep --dry-run`; removal is one protected delete at a time (MVP-D9).

## 6. Reusing the `hn` library (P; concrete seams)

The provisioner is `platform/provisioner/src/hn_provisioner/` depending on the `hn` package by path (one uv workspace; `platform/cli` stays installable on its own). Today `lifecycle.create` and `delete` fuse gateway steps with Herdr pane steps and print to stdout; the provisioner needs only the first. Exact changes (package WP-1):

| Module | Change |
|---|---|
| `hn/lifecycle.py` | Split `create` into `provision(ctx, repo, alias, branch, name_hint) -> Provisioned(name, started_ms, created=[...])` (create through the baseline `sandbox get`, raising `HnError` with `leftovers`) and the existing pane step. `create` becomes `provision` plus `_register_pane`, behaviour and output unchanged. Likewise `delete` into `protected_delete(ctx, repo, name) -> DeleteResult` (probe, TOCTOU re-read, sandbox delete, provider delete) and `Herdr` pane release. The override path stays in `delete` and is not reachable from `protected_delete`'s API |
| `hn/lifecycle.py` | Add **credential delivery** (#26, #143): create the per-sandbox provider from a `TokenSource` protocol. `StdinTokenSource` (operator, prompt) and `FileTokenSource` (provisioner, one file per alias, reads once, never logged). The delivery code is shared by `hn create` and the provisioner. Removal of the provider is already in `_do_delete` |
| `hn/herdrctl.py` | Add `NullHerdr` (no registrations, no panes) so the provisioner's `Context` needs no `herdr.access`; `Herdr` unchanged |
| `hn/config.py` | A `[provisioner]` table (listen address, limits, journal path, token-store directory, TTLs). `[repos]`, `[images]`, `[providers]`, `[gateway]`, `[identity]` are reused as they are. For the provisioner, `identity.operator_principal` is the provisioner's gateway principal and `identity.herdr_principal` stays Herdr's, so the existing identity guard (refuse the Herdr principal, require the configured one) is unchanged and still fail-closed |
| `hn/runner.py`, `hn/mutation.py`, `hn/naming.py`, `hn/openshell.py`, `hn/repo/*` | Reused unchanged: the single `Runner` seam, the mutating-call classifier, the name scheme and 19-character limit, the gateway parsers, hydrate and probe |
| `hn_provisioner` (new) | HTTP server (stdlib `http.server`, TLS), TokenReview client, limits, journal, worker, JSON schemas; no business logic duplicated from `hn` |

Output discipline: `provision` and `protected_delete` return structured results and raise `HnError`; they do not print. The CLI wrappers print as today. Both accept the optional `on_step` observer used by the journal (section 5), and `protected_delete` calls `hn.repo.probe(..., verify_remote=True)` (the provisioner holds the token, so the remote tip is checked, `repo/client.py:54-67`) and returns `unmanaged_files` and `remote_verified` for the API `warnings`. The `delete` CLI keeps its current behaviour.

## 7. Delete, list, status, break-glass

- **Delete (user path):** `DELETE /v1/sandboxes/{name}` runs the D5 protection probe through `hn.repo.probe` with remote verification (read-only `sandbox exec hn-probe`), the identity re-read just before delete, then removes the **sandbox first (stops use), then its provider**. A provider that cannot be removed is reported in `leftovers` as **token-bearing** (loud in the trigger and in `/v1/status`). Refuses with 4 or 5 and the cause; **no override** is accepted (a body field for it is rejected as an unknown field). Unmanaged-files and `remote_verified` come back as `warnings`. The only confirmation is the retyped name, a deliberate choice. The trigger closes the pane after success.
- **One token per alias is shared by every sandbox of that alias.** Deleting a provider removes OpenShell's copy only. Revoking a token is a GitHub-side operator step (credential rotation runbook), not something deletion does.
- **A new destructive path.** Herdr can now delete sandboxes through the provisioner, which D5 did not consider, and the probe is accident-level protection only (role `user` can alter sandbox state or delete directly). ADR-0003 Owner question 1(a).
- **Why delete is in the provisioner and not only on the workstation:** the sshd shim permits no API verbs, so a workstation `hn delete` cannot close the Herdr pane without `kubectl exec`; the day-to-day path must need neither kubectl nor a Kubernetes credential.
- **Override delete, sweep, doctor, status with Herdr registrations:** `hn` on the operator workstation (operator OIDC identity), as before (design of record decision 1, kubectl fallback operator-only). Owner question 1(b).
- **List:** `GET /v1/sandboxes` (gateway view, platform prefix) joined by the trigger with the local session; `GET /v1/status` for limits, unacknowledged starts, leftovers and expiry (credential, token store, TLS certificate and CA).

## 8. What the sshd sidecar verb allowlist must and must not permit

Under this design the stock native client needs **exactly** the verbs the shim already allows (`herdr/remote/herdr-shim`): `status client --json`, `status server --json`, `remote-client-bridge`, `remote-client-bridge --idle-timeout-v1`. Nothing is added.

Must **not** be permitted (and the shim tests keep asserting refusal, exit 255): `remote-api-bridge` (not needed: no `herdr --machine` is used because the trigger runs in the pod), `server stop`, `plugin`, `workspace`, `pane`, any `cat`, any shell. The D1 amendment that listed `remote-api-bridge` and `cat session.json` for the option-A path (#151) is not needed by option B and should not be adopted for it.

**The sidecar is not a separate trust domain.** It mounts the Herdr socket volume (`HERDR_SOCKET_PATH=/run/herdr-sock/herdr.sock`), ships the real `herdr` binary and runs as uid 1000, so a sidecar compromise can drive the Herdr socket API (`pane run`, `send-text`) and obtain code execution in the `herdr` container, where the provisioner token file is readable and where `hn-attach` and its credential live. **A compromised sidecar is equivalent to a compromised `herdr` container**, and it now sits behind a LoadBalancer Service (PR #153) on the private pool. Mounting the token only into `herdr` therefore adds friction, not a boundary. The token and TokenReview give pod identity and defence in depth if NetworkPolicy ingress is not enforced; they do not give container separation. This is the single-operator assumption plus the inherited shim statement ("an SSH identity that can run the bridge is equivalent to a shell in the Herdr container").

## 9. Deployment component `deploy/components/provisioner/` (P)

| File | Content |
|---|---|
| `kustomization.yaml` | `kind: Component`; resources below; patch on the Herdr StatefulSet; ConfigMap generator for the `hn` provisioner config |
| `deployment.yaml` | 1 replica, `Recreate`, non-root, `readOnlyRootFilesystem`, drop all capabilities, `seccompProfile: RuntimeDefault`, `automountServiceAccountToken: true` (it needs TokenReview), tmpfs for OpenShell state, image by digest (`images.lock.yaml` entry, digest-pin lint) |
| `service.yaml` | ClusterIP, port 8443 |
| `serviceaccount.yaml`, `rbac.yaml` | SA `hn-provisioner`; ClusterRole with `create` on `tokenreviews.authentication.k8s.io` only; ClusterRoleBinding |
| `networkpolicy.yaml` | Ingress to the provisioner: only pods labelled as the Herdr pod, port 8443. Egress: DNS, the gateway pods (as in `herdr-egress`), the IdP endpoint, the API server for TokenReview; everything else denied (no GitHub egress: provider creation goes through the gateway). Additional egress policy for the Herdr pod to the provisioner Service (policies are additive to `herdr-egress`) |
| `pvc.yaml` | state volume for the journal |
| `sealedsecret-gateway-credential.yaml`, `sealedsecret-repo-tokens.yaml`, `sealedsecret-tls.yaml` | file-per-key Secrets (credential file contract, one token per alias, the server certificate and key); placeholders only, the owner seals them. Expiry recorded in the non-secret `credential-meta` |
| `patch-statefulset.yaml` | adds a **projected** ServiceAccount token volume (audience `hn-provisioner`, 600 s) and the CA ConfigMap volume, mounted into the `herdr` container (not the sidecar: friction, not a boundary); sets `HERDR_CONFIG_PATH` to the generated config (baked defaults plus the key binding), and mounts a **tmpfs `emptyDir`** (`medium: Memory`) at `/run/hn-start` for the follower's lock and logs; `automountServiceAccountToken: false` stays |
| `configmap` (generated) | `hn` provisioner config: `[gateway]`, `[repos]` allowlist, `[images]`, `[providers]`, `[identity]` principals, `[provisioner]` limits |

Environment-specific values (gateway endpoint, IdP, API-server address, storage class, image digests, alias list) are overlay inputs; the component carries placeholders only. Everything here is offline text; applying it is a live change that needs explicit owner authorization (`docs/runbooks/deploy.md`).

## 10. Work breakdown (file-disjoint packages)

Dependencies: WP-1 defines the interfaces; WP-2 to WP-6 can proceed against fakes in parallel. Each package lists its owned paths; shared files have **one owner and a sequence**, as in design of record section 6: `platform/contract/*` and `tests/stubs`, `tests/fixtures` (owner WP-0; others propose by small PR to its paths); `deploy/images.lock.yaml` (owner WP-5, one entry per image, rebased in merge order); the root `pyproject.toml`, `uv.lock` and `tools/check.sh` (owner WP-3 adds the `platform/provisioner` workspace member and its test path in **one early PR** before WP-2 and WP-5 land; later packages only add files under their own paths); `platform/images/herdr/Containerfile` and `entrypoint.sh` (owner of the Herdr image, workstream D; WP-4 contributes additive lines through a PR to D's paths: `curl`, `jq`, the `hn-start` COPY, the default-workspace step). The Herdr `config.toml` is **not** edited: the component generates the config (section 1), so WP-4 and WP-5 do not collide there.

| WP | Owns (paths) | Content | Depends on |
|---|---|---|---|
| **WP-0 contract** | `platform/contract/provisioner-api.md`, `platform/contract/provisioner-api.schema.json`, `tests/fixtures/provisioner/` | API, states, error mapping, JSON schemas, golden request/response fixtures including every error row | none |
| **WP-1 `hn` seams** | `platform/cli/src/hn/{lifecycle,herdrctl,config}.py`, `platform/cli/tests/` (new tests only) | `provision`/`protected_delete` split, `TokenSource`, `NullHerdr`, `[provisioner]` config; existing `hn` tests unchanged and green | WP-0 |
| **WP-2 provisioner core** | `platform/provisioner/src/hn_provisioner/{journal,limits,start,remove,worker}.py`, `platform/provisioner/tests/` | journal, limits, start state machine, cleanup rules 1 to 7, idempotency, restart replay | WP-1 interfaces (against fakes) |
| **WP-3 provisioner API and auth** | `platform/provisioner/src/hn_provisioner/{api,auth,tls,main}.py`, `platform/provisioner/pyproject.toml` | HTTP handlers, strict validation, TokenReview client (fake in tests), TLS, request log | WP-0 |
| **WP-4 in-Herdr trigger** | `platform/trigger/hn-start`, `platform/trigger/tests/`, `platform/images/herdr/Containerfile` (additive lines only, via D) | `hn-start`, key binding, `curl`/`jq`, CA mount path | WP-0 |
| **WP-5 image and component** | `platform/images/provisioner/`, `deploy/components/provisioner/`, `deploy/images.lock.yaml` (one entry), `tests/policy/provisioner_*` | image, manifests, policy tests (see tests), digest pin | WP-3 for the entrypoint |
| **WP-6 credentials and runbooks** | `docs/runbooks/{provisioner,start-agent}.md`, `docs/runbooks/credential-rotation.md` (sections), `deploy/credential-meta.yaml` (entries), `platform/contract/cred-file.md` (a provisioner section) | provisioner credential and token-store lifecycle, rotation, expiry check for both, start/delete runbook, client instructions (`--remote-keybindings server`) | WP-0 |
| **WP-7 integration** | `tests/smoke/` (additive), `tests/stubs/` (additive) | fixture-mode end-to-end: trigger against a fake provisioner, provisioner against replayed `openshell` fixtures, failure matrix | WP-1 to WP-4 |

**Test strategy (all offline):**
- **Fakes for the provisioner API:** a `FakeProvisioner` HTTP server in `tests/` implementing WP-0 (driven by the golden fixtures) so the trigger (WP-4) and the smoke suite never need the real service; the provisioner's own tests use the shared `Runner` stubs.
- **Fixture replay for `openshell`:** the existing `tests/stubs` replay mechanism (`tests/fixtures/openshell`) for create, Ready polling, `sandbox exec hn-hydrate`/`hn-probe`, provider create/delete; extend with the provider-attach and name-collision shapes.
- **Crash-point tests:** kill the provisioner (or the fake runner) at every journal boundary: after intent and before create; after create returns and before the `created` record; between each later step; after `attach_ready` and before ack; during cleanup; with a torn last journal line; replay must end in rule 2, 3 or 4 exactly as specified and must never touch a foreign sandbox or any record at or after `attach_ready`.
- **Create-uncertainty tests:** a timed-out create whose sandbox exists but reports no creation or start instant is **indeterminate** (never deleted, request `failed` with exit 7 and the "ownership not provable" leftover, still counted against the cap); create returns rc 124, 126, a killed process, and a non-zero with a sandbox that does exist (adopted: absent at intent time and start instant not before intent) and one that existed before intent or whose start instant is earlier (foreign, untouched); "already exists" in the collision loop is never cleaned.
- **Failure injection at every step:** create, Ready timeout, credential or provider setup, hydrate, launch marker (missing `main_process_started_at_ms`), pane registration (trigger side), abort, provisioner restart mid-start (journal replay), and an injected cleanup failure (exit 7, exact `leftovers`).
- **Negative tests:** pre-existing sandbox and provider are never removed; unknown alias, extra field, bad branch, bad name, oversize body, wrong audience, wrong ServiceAccount, wrong pod, expired token, no token; a start while one is in flight (`busy`), over the sandbox cap, over the rate; delete with a dirty tree, untracked file, unpushed commit, stash, in-progress merge, probe unreachable (4 or 5), delete override field rejected; the same idempotency key with a different alias or branch (409); two aliases with colliding slugs (config refused); a lost ack, a restart and an expired TTL never delete (`unacknowledged`, still ackable, surfaced); delete order is sandbox then provider and a leftover provider is reported as token-bearing; `unmanaged_files` and `remote_verified` appear in `warnings`; redaction of synthetic tokens in logs, responses, exceptions and the environment of subprocesses (env allowlist); slow-client, oversize-header and connection-cap behaviour of the HTTP server; trigger tests for the detached follower (Ctrl-C trap, stale lock, no workspace, popup closes after POST, strip of control characters).
- **Secret hygiene:** synthetic tokens never appear in any argv, log line, response body, journal line, error message or exception text (assert over recorded argv and captured logs).
- **Parity:** the trigger's `jq` registration filter runs over the existing session fixtures and must equal `hn.herdrctl.parse_registrations`; the trigger's pane calls are asserted by exact argv against a stub `herdr` for each fixture shape (new workspace, split of an existing one, dedupe).
- **Policy tests (`tests/policy/`):** the Herdr StatefulSet has a tmpfs `emptyDir` at `/run/hn-start` and a read-only root filesystem is not broken by the trigger; the Herdr StatefulSet gets the token volume mounted only in the `herdr` container; the sidecar has no token; `automountServiceAccountToken: false` stays on the Herdr SA; the RBAC is only `tokenreviews:create`; provisioner egress allows nothing but DNS, gateway, IdP and API server; the base renders without the component; digest-pin lint passes; the shim test still refuses `remote-api-bridge`.

**Live criteria (each needs a separate owner authorization record; none granted):** TokenReview and projected token on the cluster; the full path (`herdr --remote --remote-keybindings server`, key, start, pane) through the sshd bridge on the load-balancer path (#145); provider delivery timing and placeholder substitution for git (#26 spike); provisioner restart mid-start; one injected real failure; the delete protection probe through the provisioner.

## 11. Issue changes (for the orchestrator to apply; nothing here edits GitHub)

**New work item:** *MVP: Agent-start provisioner service and in-Herdr trigger (REQ-018; ADR-0003)*, parent #126, milestone **R2 Agent start flow and repository workflow**, labels `mvp`, `P0`.
- **Scope:** WP-0 to WP-7 above (service, image, component, trigger, hn seams, runbooks, tests). Out of scope: multi-user operation, REQ-014 broker, the plugin proper, delete override from the pod, the transport.
- **Offline criteria:** API contract and golden fixtures; `hn` seams with existing tests green; start state machine and cleanup rules with failure injection at each step; idempotency and restart replay; limits and rate; authentication tests; secret-hygiene tests; trigger tests with a fake provisioner and stub `herdr`; policy tests; runbooks; `tools/check.sh` green.
- **Live criteria:** the list at the end of section 10.
- **Blocked by:** acceptance of ADR-0003 (for any live work and for closure; offline proceeds against the draft, design of record decision 11), #121 (hn seams land there or in the same stack), #113 fixtures, #123 (component attachment point), #26 (token store and provider spike for live), #119 (credential lifecycle for the second credential), #25 and #140 decided (D1) for the live end-to-end.

**Re-scope #115** from "Research: thin Herdr plugin (post-MVP P2)" to the MVP item **"In-Herdr trigger (`hn-start` popup, `--remote-keybindings server`)"** (WP-4): moved to milestone R2, priority P0. The plugin proper (picker beyond the popup, read-only diagnostics) stays post-MVP P2 under #146 as a separate research item. #115's acceptance "pinned-source check shows no plugin is on the reattach critical path" is satisfied by the choice of a custom command (no plugin).

**Criteria changes:**
- **#143** (start flow): "one user action" is one key press in the Herdr TUI; the step-order test is over the provisioner's argv sequence (create, Ready, credential, hydrate, launch marker) **plus** the trigger's local `herdr` argv (workspace/split, rename, send-text, Enter, ack); failure injection adds provisioner restart at each journal boundary, a create that times out but exists, pane-registration failure with explicit abort, and an unacknowledged start that is never auto-deleted; the popup returns after the POST and the follower is detached; the key is bound only when the client attaches with `--remote-keybindings server` (runbook and `hn doctor` hint); cleanup only of journal-created resources; idempotency key replaces "re-run"; "no kubectl, no Kubernetes credential" holds for both phases (the `herdr.access` criteria apply to operator `hn` only); runbook "start an agent" includes `--remote-keybindings server`.
- **#121** (platform CLI): add the `hn` library seams (WP-1) as criteria: `provision`/`protected_delete` split with unchanged CLI behaviour, `NullHerdr`, `TokenSource`; the protection algorithm is one implementation shared with the provisioner; the override remains CLI-only; `hn` documented as break-glass.
- **#144** (multiple agents): naming, one pane per sandbox and workspace-per-alias are enforced across provisioner and trigger; `max_sandboxes` default 3 covers D7 (N = 2 plus a third); concurrent start requests are serialized (`busy` is a defined, user-visible outcome); a test starts two agents and a third and deletes it.
- **#26** (credential delivery): the token source is the provisioner token store (file per alias) not the operator's stdin; the provider is created by the provisioner; expiry recorded and checked at start (a start refused when the token is expired); no helper fallback in the provisioner; the live spike runs through the provisioner path.
- **#25** (remote access): the sshd shim allowlist stays exactly three verbs (no `remote-api-bridge`); client instructions include `--remote-keybindings server`; live check that the custom-command popup works through the bridge on the load-balancer path.
- **#123** (deployment): optional component `deploy/components/provisioner/`; base unchanged and renders without it; StatefulSet patch (projected token, CA) with policy tests; overlay inputs listed; `images.lock.yaml` entry.
- **#145** (remote client end-to-end): live criterion: from a LAN client, `herdr --remote <target> --remote-keybindings server`, press the key, pick an alias, agent pane appears, no kubectl and no Kubernetes credential; delete from the same TUI refuses a dirty sandbox.
- **#119** (credential lifecycle) and **#122** (smoke): include the provisioner credential and token store in rotation and expiry checks; extend the smoke suite with a fixture-mode start through the provisioner.
- **#116** (REQ-014 broker): note that the broker and the provisioner are separate identities; no change to scope.
- Design of record decision 1 and REQ-018 text: updated by the orchestrator after ADR-0003 is accepted.

## 12. Unverified and open

All of these are **HYP** (not read in source or tested here); each is on the live-verification list or needs an offline source read first.

1. Whether role `user` permits provider update, profile update or `UpdateSandbox`, and so a route by which a compromised Herdr could make the proxy substitute a repository token toward a destination it controls (the claim that Herdr cannot read the tokens depends on this).
2. Whether `openshell provider create` accepts the token on stdin or from a file (otherwise it appears in `/proc/<pid>/cmdline` or `environ` of a short-lived process in the provisioner pod).
3. Whether TokenReview returns the `authentication.kubernetes.io/pod-name` extra for a projected token when the ServiceAccount has `automountServiceAccountToken: false`.
4. Whether a second OIDC client can be mapped to workspace role `user`.
5. Provider attach after sandbox create (whether placeholders reach later processes) and placeholder substitution for git (credential-delivery record HYP-1 to HYP-3).
6. The provider name length limit for `<sandbox>-g` (sandbox names are at most 19 characters).
7. Whether the gateway offers sandbox labels or metadata to record request ownership.
8. Whether a `sandbox create` that times out or is killed always leaves a sandbox findable by `sandbox get <planned name>`.
9. Whether a popup works through the sshd bridge with `--remote-keybindings server`, needs an existing workspace, and how it behaves on Ctrl-C, on a second press and when the follower is detached with `setsid`.
10. Session snapshot timing: whether `session.json` reflects a new pane registration soon enough to verify it, and the `jq` filter parity with `hn.herdrctl` on every real session shape (`DEFAULT_SESSION_PATH` is itself an assumption in `config.py`).
11. Whether `prefix+alt+n` clashes with a 0.9.5 default binding, and that the generated config carries the defaults the operator expects.
12. Whether the CNI enforces NetworkPolicy ingress (and egress to the API server) as assumed.
13. Whether `--verify-remote` in the delete probe works through the placeholder credential.
Also: OpenShell 0.1.10 CLI against the 0.1.9 gateway; the whole path on the load-balancer path (#145).

**Owner questions:** see ADR-0003 (delete (a) and (b), token custody and the GitHub App follow-up, the second identity and the repository-write delta, limits (3), TLS issuance and rotation, the decision 7 and non-goals amendment, minimal B, popup behaviour and first run, where the key binding lives).
