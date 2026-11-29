# Independent review (Sonnet): hn-attach, SECURITY-PREREQS, entrypoint/Containerfile, Herdr headless resume (agent-generated; offline only)

Scope: `image/hn-attach` (179 lines), `SECURITY-PREREQS.md` claims (a)-(f) against OpenShell v0.1.9, `image/entrypoint.sh`,
`image/Containerfile`, and the Herdr 0.9.5 headless-resume question. No cluster, gateway, credential or commit.
Scratch experiments are under the lead's scratchpad `rev/` (t1.sh retry budget, t2.sh credential parsing, t3.sh shim race).
Test suite: `DASH=<dash 0.5.13.6> tests/hn-attach/run.sh` gave **PASS 167 / FAIL 0 / SKIP 0** (dash and bash --posix).

## Part 1: findings

### MAJOR

**M1. The retry budget is never reset after a successful reattach** (`hn-attach:168-170`, `t0` set once at the first transport
classification and never cleared).
Scenario: a drop at hour 0 (retry succeeds), a healthy attach for 3 h, a second drop. `el = now - t0` is about 10800 s, so
`[ "$el" -lt 120 ]` fails immediately: exit 12 with a release and no retry at all. The same applies to any later drop.
Reproduced with a stub (`rev/t1.sh`): connect 1 fails, connect 2 "attaches" 8 s then fails, with total 6 s. Output:
`retries exhausted after 9s`, exit 12, after only 2 connects. The proposal text says "at most 120 s in total", which most naturally
means per interruption. The test suite only covers a continuous failure run, so it cannot see this.
Fix: reset `t0=` and `bo=1` when a connect lasted longer than a threshold (for example more than 30 s or more than the CLI's own
recovery window), or record `t_conn_start` and reset on `rc` with duration above N.

**M2. SECURITY-PREREQS omits a scope that `sandbox get` needs (`config:read`)** (`SECURITY-PREREQS.md` Q3 row 3.3, B5, and the
example `--oidc-scopes "sandbox:read sandbox:write"` in section 6/commands).
`openshell sandbox get` makes two RPCs: `GetSandbox` and then `GetSandboxConfig` (`OS/crates/openshell-cli/src/run.rs:1643-1664`;
the error is propagated unless a configuration failure message exists). `GetSandboxConfig` is annotated
`scope: "config:read"`, `workspace_role: "user"` (`OS/proto/openshell.proto:456-463`). When `scopes_claim` is set and the IdP client
carries only `sandbox:read sandbox:write` (exactly what B5 and the example advise), `get` is denied `PERMISSION_DENIED`, so
`hn-attach` exits 3 at baseline (and, mid-run, loops as "transport" until exit 12). The claim "Attaching needs sandbox:write... scopes
cannot narrow" stays true, but the scope list for the wrapper is `sandbox:read sandbox:write config:read` (or `openshell:all`).
Fix: add `config:read` to 3.3/B5/the example; D1 should include a positive scope probe for `sandbox get`. Also note `hn-attach` could
avoid the second RPC only by not using `sandbox get -o json` (no alternative exists in v0.1.9 that returns `exit_code`), so keep the
requirement.

**M3. A restored run gets no retry at baseline** (`hn-attach:137`).
At pod restart Herdr types the resume about 0.75 s after server start (Part 3). In that window gateway DNS/network, the IdP (the cold-tmpfs
`gateway login` bootstrap runs inside this first `os_run`) or the gateway may simply not answer yet. `get_state` fails once,
`hn-attach` exits 3 ("cannot read baseline identity"). The mid-run path retries for 120 s, the one path that runs at the least ready
moment does not. The remedy in the message path is a manual `hn-attach <S>` with no second arg, which takes a **fresh baseline** and so
silently adopts whatever main process exists (see M5).
Fix: when `EXPECT` is set (restored) or in general, retry the baseline `get` within `RETRY_TOTAL`, with the same backoff; keep exit 3 only
after the budget. Print the full resume command including the baseline in the failure message so the manual re-run keeps the identity.

**M4. `gateway login` has no timeout, runs inside every `os_run` until a token exists, and can stall the whole wrapper**
(`hn-attach:94-97`; OpenShell `oidc_auth.rs:96-103` builds a `reqwest` client with **no timeout**).
Scenario: the IdP accepts TCP and never answers. `get_state` (`$(os_run get ...)`) blocks indefinitely (the `timeout "$GET_TMO"` only
wraps the final `exec` of `sandbox get`, not the login before it). Consequences: `HN_ATTACH_GET_TIMEOUT_S` and `RETRY_TOTAL` are not
bounds, and POSIX shells defer the HUP/TERM trap while a foreground `$(...)` runs, so a signal is not honoured until the login returns
(a pane close still HUPs the whole process group, so the login child dies, but a plain `kill -TERM <hn-attach>` hangs). A wrong secret
also re-hits the IdP on every poll second (`POLL_INT=1`, up to 10 get + connect per exit) because no token file is ever created.
Also `gateway login` with `auth_mode=cloudflare_jwt` metadata would try the browser flow (no timeout, `OPENSHELL_NO_BROWSER` only
suppresses the opener).
Fix: wrap the login in `timeout "$GET_TMO"`; remember a failed login in the state dir (stamp file) and do not retry it more than once
per N seconds; treat auth failure as its own exit code rather than "baseline unavailable".

### MINOR

**m1. Identity compare treats `started_ms == 0` and a missing field differently** (`hn-attach:142,159,177`). `main_process_started_at_ms`
is set to 0 on main exit and, with a restart policy, `exit_code` is **retained** while the phase becomes `Starting`
(`OS/crates/openshell-server/src/compute/mod.rs:6942-6981, 7023`). So (a) automatic-restart backoff (`Starting`, `exit_code` set) is
classified `terminal` (exit 10, "has finished") although the sandbox will start a new main process; the wrapper's message is misleading
but the outcome (no reconnect, release) is the same as exit 11; (b) a get that returns no `main_process_started_at_ms` (status absent)
leaves `STARTED` empty and the identity guard silently passes (`[ -n "$STARTED" ] && ...`): fail-open. The JSON also carries
`main_process_instance_id` (`run.rs:3330-3332`, the canonical generation id) which is a stronger baseline than a millisecond
timestamp. Fix: when `STARTED` is empty after a successful get with a Ready phase, treat as unavailable; consider comparing
`main_process_instance_id` too.

**m2. The ssh shim is rewritten non-atomically on every start** (`hn-attach:64-73`). Two panes share `$STATE/bin/ssh`. I reproduced
(`rev/t3.sh`) 700 of 3000 shim execs failing (`rc=126`, "Permission denied/Text file busy") while another instance re-wrote the file.
Impact is bounded: openshell reports a spawn error, the wrapper classifies it as transport and retries, so it is noise, not a silent
detach (an empty-file exec did not occur because Linux gives ETXTBSY while it is open for write). It also means a same-UID process can
replace the shim freely, but that is inside the pod trust boundary (SECURITY-PREREQS section 2). Fix: write to `$STATE/bin/ssh.$$` and `mv -f`, or
install the shim in the image and drop the per-start write.

**m3. Credential file parsing is literal** (`hn-attach:79-84`, `t2.sh`): CR is kept (`"OPENSHELL_GATEWAY=gw\r"` reaches the child
with `\r`), quotes are kept (`KEY="a b"` yields a value with quotes), no whitespace trimming. A key containing spaces that equals a
run of adjacent allowlist names (for example `OPENSHELL_GATEWAY OPENSHELL_WORKSPACE`) matches `case " $ALLOW " in *" $k "*`, and
`export` then errors: dash terminates the subshell (hn-attach rc 3), bash --posix continues (rc 12), so the behaviour is shell-dependent. All of this is
operator-controlled input (mounted Secret), so there is no injection, only silent auth failure. Fix: reject values containing CR/quotes
with a log line (name only), and match the key against each allowlist word with a loop or `case $k in A|B|C)`.

**m4. Ctrl-C while the tty is cooked (baseline, poll, retry sleep) exits 130 without releasing** (`hn-attach:133`, `on_sig`). While `ssh`
holds raw mode the byte reaches the sandbox, so this affects only the wrapper's own waiting phases. The user cannot cancel a retry loop
without leaving a registration that retypes on the next restart. Design choice per proposal, but undocumented for INT; consider
release on INT only when no child is running.

**m5. First connect has no re-check after the baseline** (`hn-attach:139-148`). Between the baseline `get`, the `register` call and
the first `connect` (includes a possible login and a CreateSshSession round trip), the main process can be replaced and `connect` attaches
to the new one; the guard only fires after that attach ends. Narrow window; a second `get` immediately before the first connect shrinks it
(cannot be closed without a server-side compare).

**m6. `REG=1` is set even when `report-agent` fails** (`hn-attach:57`). Harmless (a failed register means no resume exists and the later
release is a no-op) but the log line `rc=$?` is the only signal. If `date` runs backwards between hn-attach instances in one pane (or two
instances start in the same ms), a lower/equal `--seq` is silently ignored by the server (`hook_report_is_newer`,
`terminal/state.rs:1945-1950`); seq state is in memory only, so a server restart is unaffected. Instance A releasing after instance B
registered in the same pane would clear B's resume (same source/agent): unlikely (two wrappers in one pane).

### NIT

- Clean detach always pays the full `POLL_S` (10 s): the poll loop breaks only when `now >= end` (`hn-attach:155-163`), even when the
  first get shows Ready and non-terminal.
- Stale `PHASE`/`STARTED` survive a failed `get_state` (`return 1` leaves old values), so `seen=1` plus an old `Ready` can classify detach
  after later failures (`hn-attach:164`). Only reached with rc 0.
- Header comment says "never in argv"; the OpenShell **session token** is in the ssh/ssh-proxy argv (SECURITY-PREREQS 9.2 states it; the
  comment should too). Each connect attempt mints a new 24 h SSH session that `connect` never revokes.
- Ambient `OPENSHELL_TLS_CA/CERT/KEY`, `OPENSHELL_LOCAL_TLS_DIR`, `OPENSHELL_GATEWAY_TLS_SERVER_NAME`, `OPENSHELL_SSH_LOG_LEVEL` are not unset in
  `os_run` (only INSECURE, ENDPOINT, secret, SSH_AUTH_SOCK, SSH_ASKPASS). The entrypoint `env -i` allowlist keeps them out of panes, so only
  a manual export matters.

### Checks that came out clean

- **Baseline/argv**: the manual no-arg path takes a fresh baseline by design (documented); `EXPECT` is digit-only and at most 19 chars;
  comparison is string equality, so `0001000` vs `1000` fails closed. Registered resume is `hn-attach <S> <ms>` (valid for Herdr's
  validator). A refused restored run registers once and releases with a higher seq (`hn-attach:139,142`), which does clear the saved resume
  (Herdr agrees: tests f). Source of 0 or non-digits yields exit 3.
- **Classification**: the terminal set `exit_code` non-null or phase in {Completed, Error, Stopping, Stopped, Suspending, Suspended,
  Deleting} is identical to upstream's own probe (`OS/crates/openshell-cli/src/ssh.rs:456-500`). `exit_code: null` is parsed correctly
  (`run.rs:3091` emits null when absent). A terminal sandbox found while polling (also lagging) is caught; a terminal sandbox whose get fails for the whole poll
  falls into the bounded transport loop and is re-checked before every reattach (`hn-attach:175-178`), so the #4949 retry loop cannot
  run past 120 s plus one connect.
- **JSON parsing**: `sandbox get -o json` is `serde_json::to_string_pretty` of a top-level object (`output.rs:171-180`, `run.rs:1678`), so
  top-level keys are at exactly 2 spaces, nested `provisioning.phase`/conditions are deeper, and string values cannot contain a raw newline
  (escaped), so attacker-controlled labels/annotations cannot forge a top-level line. `head -n 1` takes the first match. The 2-space anchor
  depends on pretty printing and key order is irrelevant. Verified, not injectable.
- **Names and quoting**: sandbox name validated before any call; `--` before the name; no `eval`; the secret is only exported inside the
  `os_run` subshell and only via `export`, so it is not in argv, the log, stderr, the state dir or the Herdr session. `get` stderr goes to
  /dev/null; `connect` stderr goes to the pane and OpenShell does not print the secret. umask 077 gives 0700 dirs and 0600 files; `ssh_config`
  fallback is 0600.
- **Never creates/stops/deletes/execs/forwards**: the only openshell argvs are `sandbox get -o json -- S`, `sandbox connect -- S`,
  `gateway login -- GW`. `gateway login` (`OS/crates/openshell-cli/src/commands/gateway.rs:1193-1262`) reads local metadata, then for
  `oidc` performs discovery plus the token request against the **IdP only** (`oidc_auth.rs:283-321`); no gateway RPC. Two things to state
  explicitly: `sandbox get` also calls `GetSandboxConfig` (M2), and `sandbox connect` calls `GetSandbox` + **`CreateSshSession`**
  (`ssh.rs:127-205`), a gateway write (OCSF-audited, needs `sandbox:write`), once per attach attempt. `connect` itself runs its own 60 s
  recovery loop (`ssh.rs:540-660`), so the wrapper's 120 s total covers two nested loops.
- **ssh isolation**: `Command::new("ssh")` is resolved from PATH (`ssh.rs:225`) with no `-F`; the shim prepends `-F <empty config>`, which also
  disables `/etc/ssh/ssh_config`. A pane user can replace the shim, but that user is the same UID that can read the credential, so no new boundary.

### Test-suite spot checks (5 assertions)

1. `"creds: parent shell env never holds the secret"` (`run.sh` creds block): only greps `$T/state`; it never inspects the hn-attach
   process environment. The label overclaims; the real guarantee comes from code reading (export happens in the subshell).
2. `"no files written under $HOME of the caller"`: asserts only `[ -d "$T/state/home" ]`. Vacuous; it does not compare the caller's HOME.
3. `"calls: only get / connect / gateway login"`: real, but the stub answers `gateway login` with exit 64 and there is no test that the login
   is skipped once `oidc_token.json` exists, nor a test for its timeout; so M4 and the "once" in the following assertion name are unchecked.
4. `"transport: bounded (elapsed within [4, 13])"`: genuine with immediate failures, but it cannot catch M1 (budget never reset) or a
   hanging connect/login. Genuinely useful and tight for what it checks.
5. `"seq bumped when clock does not advance (5000 then 5001)"` and the pty SIGHUP/TERM/INT tests: real (fake `date`, real pty, child stdin
   and exit 128+N, signal event, no release). `"terminal exit_code: exit 10"` (Ready with `exit_code 0`) models #4949 correctly.
General caveat: the stub emits the JSON shape the parser expects, so the parser is validated against the stub, not against OpenShell output
(I checked the real shape in source above, and it matches).

## Part 2: SECURITY-PREREQS claims against `OpenShell-v0.1.9`

| Claim | Verdict | Evidence |
|---|---|---|
| (a) RBAC iff OIDC + both role names non-empty; auth-only makes every principal Platform Admin | **VERIFIED** | `crates/openshell-server/src/auth/authz.rs:41-52` (validate: both or neither), `authz.rs:70-95` (empty required role skips the check); `lib.rs:866-873` (policy built only when OIDC set); `auth/workspace_authz.rs:151-156,263-265` (`is_platform_admin` returns true when `admin_role` is empty, so membership is bypassed); `lib.rs:651-654`. |
| (b) empty `scopes_claim` skips scope checks; `CreateSshSession` needs `sandbox:write` like Exec/Create/Delete | **VERIFIED**, with an omission | `lib.rs:870` and `multiplex.rs:324-328` (`scopes_enabled = !scopes_claim.is_empty()`), `authz.rs:111-113`. Proto: `CreateSshSession` 222, `ExecSandbox` 276, `CreateSandbox` 51, `DeleteSandbox` 175, `ForwardTcp` 285 all `sandbox:write` + `workspace_role: user`. **Omission**: `sandbox get` also needs `config:read` via `GetSandboxConfig` (`openshell.proto:456-463`), see M2. |
| (c) workspace membership enforced before sandbox lookup with masked NotFound; role `user` cannot add members or create workspaces | **VERIFIED** | `grpc/sandbox.rs:197-230` (authorize first; `PermissionDenied` mapped to `not_found("sandbox not found")`, then store lookup), used by `handle_get_sandbox` (1035-1049), `handle_create_ssh_session` (3440-3453), forward (2859-2890); `auth/workspace_authz.rs:160-173` (non-member denial, audit event). `AddWorkspaceMember` needs workspace `admin` (`openshell.proto:837-838`; `grpc/workspace.rs:480-504`), assigning Admin needs Platform Admin (`workspace.rs:457-473`), `CreateWorkspace` needs `global_role: platform_admin` (`openshell.proto:801-802`). Nuance: a workspace *Admin member* who is not a Platform Admin can add `user` members; the claim is about role `user`, which is correct. |
| (d) OCSF audit records write methods with actor = OIDC `sub` | **VERIFIED** | `auth/audit/catalog.rs:21-61` lists Create/Delete/Stop/.../ExecSandbox/ExecSandboxInteractive/ForwardTcp/CreateSshSession/RevokeSshSession/provider/workspace writes; `auth/audit.rs:696-707` (`principal_user` uses `identity.subject` for User and Operator); `audit.rs:853-890` (`emit_mutation`, status and `rejected:`/`error:` detail). `GetSandbox`/List are not in the catalog, matching 7.2. Caveat: `Supervisor`/`Sandbox` principals use a different user kind, irrelevant here. |
| (e) mTLS-only gives every cert holder Platform Admin | **VERIFIED** | `authz_policy` is `None` without OIDC (`multiplex.rs:324`; `1402-1405` applies the policy only when `Some`), `admin_role` empty (`lib.rs:651-654`) so `is_platform_admin` is true; mTLS user auth defaults on when a client CA is set and no OIDC issuer (`cli.rs:1780-1793`); cert identity is CN with OU roles (`multiplex.rs:1620-1650`), roles unused without a policy. With OIDC set, defaults off. |
| (f) client secret only via `OPENSHELL_OIDC_CLIENT_SECRET`, inherited by ssh/ssh-proxy children | **VERIFIED** | `oidc_auth.rs:33,283-296` (env is the only input; no flag), `commands/gateway.rs:1220`, `main.rs:195-224` and `oidc_auth.rs:536-558` (renew needs the env); no `env_clear`/`env_remove` in `ssh.rs` or `main.rs` (grep clean); `ssh.rs:215-240` builds `Command::new("ssh")` with env additions only; the `ssh-proxy` child re-runs `apply_auth` (`main.rs:4170-4183`). |

Also noticed while checking: claim 9.2 (session token in ProxyCommand argv) is correct: `forward.rs:931-948` puts `--token <T>` in the ProxyCommand string and
`sandbox_ssh_args` passes it as `-o ProxyCommand=...` (`forward.rs:955-967`).

## Part 3: Herdr 0.9.5 clientless resume

**Confirmed by source: a restarted headless server types the saved resume with no client attached.**

- `src/server/headless.rs:798-809`: with no foreground client `sync_foreground_client_state` sets `effective_size = headless_size` and calls
  `sync_runtime_view_geometry` (790-795), which computes the view at that size (default 120x40, `config.rs:79-80`). Also
  `src/server/headless/render.rs:456-478` computes the view at `effective_size` when there are no render targets.
- `src/app/agent_resume.rs:98-103`: candidates exist as soon as `view.terminal_area` is non-zero, and
  `agent_resume.rs:20-40` arms the deadline at `now + PENDING_AGENT_RESUME_THEME_WAIT` (750 ms, `app/mod.rs:43`).
- `src/server/headless.rs:3371-3377`: the scheduled tick calls `start_pending_agent_resumes(now, pending_agent_resume_due(now))`; at the deadline
  `allow_empty_theme` is true, so the theme wait is only a delay. `start_pending_agent_resume` (`agent_resume.rs:227-300`) spawns the shell at
  `rows`/`cols` taken from the headless-derived pane infos and sends `<command>\r`.
- `src/app/state.rs:938-945` (`new_pane_area`) is only the fallback for **new** panes when `terminal_area` is zero; it is not the restore path,
  but it uses the same headless size.
- Upstream test names the behaviour: `headless_scheduled_tasks_start_pending_agent_resume_without_foreground_client`
  (`src/server/headless/tests/mod.rs:6179`, "clientless resume should wait briefly for a host theme").

**No second typing on later attach.** After the first start, `start_pending_agent_resume` inserts the runtime and sets
`pending_agent_resume_plan = None` (`agent_resume.rs:296-299`), and `pending_agent_resume_candidates` skips any terminal that already has a runtime
(`agent_resume.rs:112-118`; `start_pending_agent_resumes` re-checks at 207). A client attaching within the 750 ms window supplies a host theme and
real size, so the resume would start earlier at the client's size (that is why a very fast attach can avoid the 120x40 sizing). If it attaches
later, the pane is simply resized (SIGWINCH reaches `ssh`; OpenShell propagates it). STAGE-D-PROPOSAL 1.2 ("no typing before a client attaches") is therefore wrong
and D1 assertions should be "exactly once, zero harness sends, size corrected after attach".

## Part 1b: entrypoint.sh and Containerfile (credential path handling)

- `entrypoint.sh`: server env is `env -i` with a fixed allowlist; only the credential **path** (`HN_ATTACH_CRED_FILE`), gateway/workspace names
  (validated `[A-Za-z0-9._-]`), `OPENSHELL_SYSTEM_GATEWAY_DIR` and `HN_ATTACH_MTLS_DIR` (absolute, no whitespace/control) pass. The secret never
  enters the Herdr server or pane env (verified by the dry-run name list at lines 87-91). No defect found. Nit: path checks do not reject `..` or
  symlink targets, irrelevant for operator-supplied paths.
- `Containerfile`: `/run/hn-attach` is created 0700 uid 1000; `hn-attach`, `openshell` and `herdr` pinned by SHA-256 (tarball and inner binary for
  openshell); `bash` installed; no shell history of secrets (`bashrc` uses `HISTFILE` on the PVC, but the secret is never in a command line).
  Anything mounted over `/run/hn-attach` (emptyDir) hides the 0700 mode; the entrypoint re-`chmod`s it (lines 40-43), good. `hn-attach`'s own
  `mkdir -p` would not fix a pre-existing permissive directory (no stat/owner check), only the entrypoint does.
- Cross-check: the Containerfile ships `openssh-client`, and `hn-attach` relies on PATH `ssh` being that binary; OK.
