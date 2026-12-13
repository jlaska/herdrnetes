> **Superseded as the MVP-D1 record by [docs/design/mvp-d1-remote-transport.md](../design/mvp-d1-remote-transport.md) (#140); retained as research input; its recommendation is not a decision.**
>
> The labels "Recommendation (P)" and "(RECOMMENDED)" below are historical: they record the position of PR #129 at its time and are not a decision, a default or a presumption of the sidecar or Tailscale.

# Native `herdr --remote` access: options and recommendation (#25 Stage 1)

**Status:** Proposal for owner decision. Agent-generated (Claude Code), offline research only. No cluster, tailnet, SSH or
credential operation was performed, and nothing here authorizes one. It does not change an ADR or requirement.
Part of [#25](https://github.com/jlaska/herdrnetes/issues/25) (P0, MVP; REQ-007). Mobile/Ovis ([#20](https://github.com/jlaska/herdrnetes/issues/20)) is out of scope except where noted.

Labels: **DEM** observed in an existing experiment (scope stated), **SRC** read in pinned upstream source (not run),
**DOC** upstream documentation, **HYP** hypothesis or inference, untested, **P** proposal.

**Pinned source.** Herdr `v0.9.5`, commit `2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01` (cloned and read at that tag;
files under `src/remote/` and `src/server/`). The same version is the one built by
`experiments/exp-008/stage-d/image/build.sh` (`HERDR_VERSION=0.9.5`) and recorded in EXP-003 (commit `2ecf19a`).
Tailscale facts are DOC only (tailscale.com knowledge base, read 2026-12-12; no version pinned; must be re-pinned before use).

## 1. Summary and recommendation

**Recommendation (P): add a minimal, credential-free OpenSSH sidecar to the Herdr pod that runs the stock Herdr binary
against a shared socket volume, expose it to the tailnet through an independent Tailscale-operator proxy (L3 Service
exposure), and rely on structural guards plus a thin refusal shim rather than on parsing client commands. Treat the SSH
identity as equivalent to a shell in the Herdr container (single-operator model). Keep `kubectl exec` as the operator-only
fallback.**

1. A unix socket cannot cross pods, so the SSH endpoint that runs `remote-client-bridge` must share the pod. Every
   "independent bastion" option needs either an unauthenticated network listener on the socket (rejected) or Kubernetes
   `pods/exec` credentials in the bastion (rejected as a larger blast radius).
2. **Blast radius, stated plainly (SRC).** Bridge access gives full keystroke control of every pane and the ability to open a
   new pane. A new local pane is a uid-1000 shell **in the Herdr container**, with everything that container mounts: the home PVC
   and the `hn-attach` credential and gateway mTLS material. So an SSH identity that can run the bridge is equivalent to a shell in
   the Herdr container. The sidecar's own lack of mounts limits the sidecar, not what the bridge can reach through the server.
   This is the same authority as `kubectl exec` today, moved from Kubernetes RBAC to SSH keys and tailnet ACL. It is not
   an attach-only identity and does not meet REQ-014's least-privilege intent (REQ-014 is Future).
3. **No authorization boundary exists below SSH authentication.** The refusal shim and structural guards remove the client's
   install/stop/update and second-server hazards; they do not restrict a hostile authenticated user.
4. The tailnet identity lives in the operator-managed proxy StatefulSet, not in the Herdr pod, so a Herdr restart does not
   touch tailnet state and a transport restart does not touch Herdr.
5. **FIND-026 resolved (SRC, section 2.1):** no switch disables install/stop/update, but they are reached only after probe
   failures or a restart reason. With the real binary available to the stock probes, no probe fails. Any refusal of a probe
   **does not fail visibly**: a non-zero exit other than 255 sends the stock client into the install prompt path
   (section 3). Hence the design never refuses a probe the client sends; it answers them with the real binary.
6. **The `detached_server_daemon` restart prompt** is caused by the server not being a session leader
   (`getsid(0) == getpid()`, SRC `src/platform/mod.rs`, `src/api/server.rs`). The honest fix is to start the server as a session
   leader under tini (a `setsid` wrapper); this is deploy-workstream work with an offline rehearsal (section 7). Fallback: accept
   the prompt (default No) with `server stop` refused.

Owner decisions: section 9.
## 2. What `herdr --remote` does at v0.9.5 (SRC)

Entry: `src/remote/attach.rs::run_remote`. Order of operations, each over a **separate** `ssh -T <target> ...` process
(through a temporary SSH config that includes the user's config first, `-C`, and a private ControlMaster socket on Linux
and macOS; `[remote].manage_ssh_config=false` disables the generated config):

| Step | Remote command run through the SSH session | Source |
| --- | --- | --- |
| Platform probe | `/bin/sh -s`, script on **stdin**: `uname -s; uname -m` (preceded by a `printf` ready-marker) | `detect_remote_platform`, `sh_output` |
| Binary discovery | login-shell `command -v herdr` (via `ssh <target> <command>`, the user's shell), then `/bin/sh -s` with `command -v herdr`, then a `/bin/sh -s` script that tests known paths (`~/.local/bin/herdr`, Homebrew, mise, Nix) with `test -x` | `remote_binary_on_path_any`, `known_remote_binary_candidate_script` |
| Client capability | `/bin/sh -s` stdin script `test -x <path> && <path> status client --json` | `remote_client_status` |
| Server state | `<path> [--session N] status server --json` (parsed: `running`, `version`, `capabilities.{endpoint_protocol_generation,detached_server_daemon,surface_interest,health_check,live_handoff}`) | `remote_server_status` |
| Bridge | ssh command argument `printf '\n%s\n' <marker>` then `exec <path> [--session N] remote-client-bridge [--idle-timeout-v1]`; the local side then runs `herdr client` against a local forwarded socket | `bridge_command_with_idle_timeout`, `bridge_connection` |

Remote side of the bridge (`src/remote/host.rs::run_remote_client_bridge`): `ensure_remote_server_running()`; if the client
socket is listening it requires `endpoint_protocol_generation == 1` from `status`, else it returns an error (no spawn). It
spawns a **new** server daemon (`spawn_server_daemon`, waits 5 s) only when nothing is listening. It then optionally registers `SSH_AUTH_SOCK` with the server API (`ssh_agent.rs`), connects to
`client_socket_path()` and copies stdio. DEM (EXP-003 FIND-023, local 0.9.5 server): the stream is a length-prefixed bincode stream.

**Socket path (SRC).** `HERDR_SOCKET_PATH` overrides the API socket and the client socket is derived as `<stem>-client.sock`
in the same directory (`src/server/socket_paths.rs`, `src/session.rs::active_api_socket_path`). Without the override both live in
`$XDG_CONFIG_HOME/herdr/` (the home PVC in our image). The EXP-008 entrypoint already forwards `HERDR_SOCKET_PATH` to the server
if set (`experiments/exp-008/stage-d/image/entrypoint.sh`). Sockets are `0600`, so the bridge process must run as the server's uid (1000).
Named sessions (`--session`) override `HERDR_SOCKET_PATH` and use per-session data directories (section 2.2); MVP uses the default session only.

### 2.1 FIND-026 resolved from source: install, stop and update branches

All of the following are in `prepare_discovered_remote_herdr`, `ensure_remote_server_ready`, `confirm_remote_*` (SRC).

- **Install.** Reached only if no candidate binary passes `status client --json` with `endpoint_protocol_generation == 1`
  (and, for saved machines, the surface-interest, presentation-fence and health-check capabilities). It then asks
  `[y/N]` (interactive only; non-interactive runs return an error and modify nothing, also stated in the upstream docs, DOC
  `docs/next/website/src/content/docs/persistence-remote.mdx` in the v0.9.5 tree) and writes `~/.local/bin/herdr` over `scp`/`ssh`. The remote path cannot
  be overridden (`install_suffix = .local/bin/herdr`); only the *local source* can (`HERDR_REMOTE_BINARY`).
- **Stop and restart.** `remote_server_restart_reason` returns a reason if: generation mismatch, saved-endpoint capabilities
  missing, **or `!detached_server_daemon`** (`DaemonDetach`). For `DaemonDetach` the client prints "restart the remote server
  now? [y/N]" (default No, interactive only; non-interactive prints a note and continues). A "yes" runs `herdr server stop` over SSH
  (`stop_remote_server`) which kills every pane. The field is `getsid(0) == getpid()` in the server (`src/platform/mod.rs`, `src/api/server.rs`): a session-leader test, not daemonization. For the three "required upgrade" reasons, non-interactive fails and interactive
  asks "stop and update ... [y/N]".
- **Live handoff** (`server live-handoff --import-exe`) only with the explicit `--handoff` flag.
- **Consequence for us.** Our server is started directly by `tini -> herdr server` (`stage-d/image`), reported by EXP-003 as
  `detached_server_daemon: false`, `restart_needed: false` (DEM, 0.9.5 EXP-002 pod). `restart_needed` is not what the client
  reads; the client reads `detached_server_daemon`. **HYP (high confidence from SRC): an interactive `herdr --remote` against the
  unmodified server prompts once per attach to restart the server.** The default is No, but a stray "y" kills all panes. No flag
  disables the prompt.
- **There is no switch that disables these branches (SRC).** Prevention is remote-side: keep every probe succeeding (a failed probe,
  other than ssh status 255, leads to the install prompt, section 3), make the server a session leader, and make the commands that
  perform stop/install (`herdr server stop`, `server live-handoff`, writing `~/.local/bin/herdr`, `scp`) fail.

### 2.2 FIND-027 resolved: the bridge auto-starts a server, including for named sessions

SRC: `ensure_remote_server_running` (`host.rs:44-62`) spawns a server daemon only when the client socket is **not listening**. When a
server is listening but reports a different endpoint generation it returns an error and does not spawn. In an sshd sidecar a
spawn would start a **second, unsupervised server** in the sidecar with its own empty state. FIND-027's earlier observation
concerned bare `herdr` in the pod (DEM, local); the same code path applies to the bridge (SRC).

**Named sessions defeat the path override (SRC).** For a non-default session the client appends `--session NAME`
(`attach.rs` `session_args`), and `--session` takes precedence over `HERDR_SOCKET_PATH` (`socket_paths.rs`, `session.rs`
`active_api_socket_path`): the session sockets live under the config directory, not in the shared volume. A bridge with `--session`
in the sidecar would look in an empty per-session directory and spawn a second server. MVP therefore uses the default session
only, and the shim refuses `--session`.

**The structural guard is primary (P):** the socket volume is mounted **read-only** in the sidecar and the sidecar's `HOME`,
`XDG_CONFIG_HOME` and state directories are unwritable (read-only root, no writable home), so a spawned server cannot create or bind
sockets or state anywhere. Whether `connect()` to a socket still succeeds through a read-only mount is **kernel semantics to
verify** (HYP; connecting requires write permission on the socket inode, which is a mode-bit matter, not a mount-flag matter;
test locally, section 7). If a read-only mount blocks `connect()`, fall back to a read-write mount of only the socket directory
plus the unwritable home, and keep the shim's socket-listening check as defence in depth.
### 2.3 Version skew (SRC + DEM)

Client and server need only share endpoint generation 1; private protocol 22 is matched only for direct-terminal attach and
handoff (FIND-024, SRC). DEM (EXP-003 FIND-034, n=1): a 0.9.4 client attached to the 0.9.5 server; a 0.8.0 client was rejected
cleanly. Because the remote `herdr` binary used for the bridge is the **same binary as the server** (same image), the bridge side
always matches the server. Workstation clients may upgrade independently. A newer client version is safe only if the
generation stays 1; a future generation bump makes the client request "update" (section 8a).

### 2.4 Reconnect and identity (DEM + HYP)

DEM (EXP-003, `kubectl exec` transport): killed client, killed transport, 60 s stall and idle all left the server and panes intact,
and rerunning the printed reattach command restored the UI in ~0.5 s. `--remote` does not auto-reconnect an interactive session.
Pane identity (workspace/tab/pane IDs, PIDs) is a property of the server, not the transport (HYP, consistent with DEM above).
Across a Herdr restart or upgrade, the pod is replaced (ADR-0001/FIND-029 for Herdr-resident agents). Under ADR-0002 (proposed),
the agent processes live in OpenShell sandboxes and Herdr reattaches through `hn-attach` (DEM D1/D2 scope n=1), so after a Herdr
restart the client must be rerun and sees the restored workspace; the same pane **IDs** after restore are a property of Herdr's
session restore, not of this transport. SRC: the snapshot persists `public_pane_numbers` (`src/persist/snapshot.rs`), which suggests stable pane numbers (HYP until section 7 test 9 and live step 10).

## 3. Can a remote-side shim make the client safe? What the stock client needs

**A bridge-only shim or `ForceCommand` is not workable.** The client's preflight calls `herdr` with `status client --json`
and `status server --json` before it runs the bridge, and runs `/bin/sh -s` with a stdin script for `uname`, `command -v`
and the known-paths check (section 2). Failing any probe leads to the **install branch**, because
`remote_client_status` (`attach.rs:1785-1799`) turns only ssh exit status 255 into an error. Any other non-zero exit (for example a gate's 126)
returns `Ok(None)`, the candidate is rejected, and `confirm_remote_install_with_running_server` and
`confirm_remote_install` run (`attach.rs:2003`, prompts at about `:2013-2035`, `:2110-2118`). A refusal is therefore **not** a visible failure; it
moves the user toward the install/stop prompts. (This corrects the first draft of this document.)

**Design consequences (P):**

- **Do not parse or execute client-supplied text.** The stdin script (`home=${HOME:-}`, `user=${USER:-}`,
  `version='<client version>'`, the `emit()` function, the known-paths list that embeds the client version, `attach.rs:1681-1730`) is
  shell with client-chosen values. Matching it line by line is fragile and any execution of client text is a command-injection risk.
- **Preferred: no gate over the shell at all.** The sshd account's shell is stock `/bin/sh`; the stock probes run unmodified, with the real
  `herdr` binary on `PATH`. Safety comes from structure: no credentials and no PVC in the sidecar; `DisableForwarding yes`;
  unwritable HOME; read-only socket mount; a read-only root filesystem (so the install branch's `scp`/`ssh` write to
  `~/.local/bin/herdr` fails even if reached); and a thin shim for the `herdr` name.
- **Thin `herdr` shim (P):** installed ahead of the real binary on `PATH` for the SSH account, it passes through
  `status client --json`, `status server --json` and `remote-client-bridge [--idle-timeout-v1]`, and refuses `--session`, `server stop`,
  `server live-handoff`, `update`, `install` and no-argument start with a clear message and exit status 255 (so the client sees a
  connection failure rather than falling into its install flow, HYP: confirm in the local rehearsal that 255 is surfaced as an error and no prompt follows).
  The shim never evals client text; it matches argv only.
- **If any stdin matching is kept (not recommended):** match the **whole** stdin against fixed, version-parameterised templates
  (one per tested client version) and run the gate's **own** stored command, never the client's text. An unrecognised script is
  answered by closing with exit 255, never 126.

**Safety limits (SRC):** none of this is an authorization boundary. The bridge opens a new pane on request, which is a Herdr-container shell
(section 1, item 2). A newer client may add probes; the local rehearsal (section 7) and a pinned client range (section 8a) cover that.

**The `detached_server_daemon` field.** `remote_server_restart_reason` returns `DaemonDetach` when
`!detached_server_daemon`, and the server computes that field as `getsid(0) == getpid()` (SRC). Our server runs as `tini -> herdr server` and is not
a session leader, so the stock client prompts "restart the remote server now? [y/N]" (default No). Options:
- **A (preferred, honest):** run the server as a session leader (`setsid herdr server` under tini, or a tini subreaper arrangement).
  This changes the entrypoint and the shutdown path, so it needs an offline rehearsal (Podman, SIGTERM and graceful shutdown,
  `status server --json` showing `true`, EXP-008 `hn-attach` behaviour unchanged) before any live use. It is a workstream D change.
- **B (fallback):** keep the server as is, accept the default-No prompt on each interactive attach, and rely on the shim refusing `server stop`
  (a "y" then fails with status 255 and kills nothing).
- **C (rejected as primary):** rewriting the JSON in the shim makes the status untrue and couples the shim to the status schema.
## 4. Transport options

Common facts for all options: the client runs `ssh -T <target> ...` from the workstation (needs only an OpenSSH client, SRC;
DOC: Tailscale SSH works with a plain `ssh` client). The command must reach a process running as uid 1000 that can connect to the
Herdr client socket and API socket. Herdr itself has no user authentication (FIND-025).

### 4.1 Option A: sshd sidecar in the Herdr pod, reached over the tailnet via the Tailscale operator (RECOMMENDED)

- **Command path:** workstation `ssh` -> tailnet -> operator-managed proxy pod (L3 DNAT, DOC: `tailscale.com/expose` or
  `loadBalancerClass: tailscale`, TCP supported, single-replica StatefulSet, config and state in a Secret) -> ClusterIP Service
  port 2222 -> sshd sidecar (`herdr-0`) -> shim -> `herdr.real remote-client-bridge` -> shared socket.
- **Socket access:** `emptyDir` (`medium: Memory`; ownership via `fsGroup` or an init container, since an emptyDir has no owner field) mounted at
  `/run/herdr-sock` read-write in the Herdr container and read-only in the sidecar, with
  `HERDR_SOCKET_PATH=/run/herdr-sock/herdr.sock` in the Herdr container (already forwarded by `entrypoint.sh`) and set by the shim
  (SSH sessions do not inherit the container environment). Only the socket directory is shared.
- **Host key:** sshd host key pair generated once by the owner and stored in a SealedSecret (`ed25519`); the public half is
  given to users out-of-band and pinned in their `known_hosts` (`StrictHostKeyChecking=yes` is what `herdr --remote` uses for its
  non-interactive probes, SRC; interactive runs honor the user's ssh config). Persisted: the host key (Secret).
- **User auth:** public key only (`PasswordAuthentication no`, `KbdInteractiveAuthentication no`), a single account (uid 1000)
  with `authorized_keys` from an owner-sealed Secret (init-copied to a tmpfs with mode 0600 for the non-root sshd); one key per operator/device,
  each with `restrict`. Tailnet ACL additionally limits which tailnet identities can reach the proxy.
- **Persisted state:** SSH host key (Secret), `authorized_keys` (Secret/ConfigMap), tailnet node state (Secret, operator-owned).
  Nothing on the home PVC.
- **GitOps change set:** StatefulSet gains the sidecar, the `emptyDir`, the env var; new ConfigMap (sshd_config) and shim, new
  SealedSecret (host key, authorized keys), a ClusterIP Service, an operator-exposure annotation or an `Ingress`-style resource, a
  NetworkPolicy allow (ingress from the proxy only) and a ProxyClass/ACL tag. Requires the Tailscale operator installed (owner).
- **Attack surface vs ADR-0002 / REQ-014:** adds one authenticated listener (sshd 2222) reachable only from the operator proxy
  (NetworkPolicy). The sidecar itself holds no credentials, but **whoever passes SSH authentication can drive the bridge and open a
  pane, which is a uid-1000 shell in the Herdr container with its mounts** (home PVC, hn-attach credential, gateway mTLS). The authority is
  equivalent to `kubectl exec` into the Herdr container. It is not attach-only and does not satisfy REQ-014's intent. The
  tailnet proxy holds a tailnet key but no cluster credential beyond what the operator grants it.
- **Restart/upgrade behaviour:** a Herdr pod replacement drops the SSH session; the sidecar restarts with the pod and the
  operator proxy keeps its tailnet identity. Operator or proxy restart drops only the TCP path. The client reruns `herdr --remote`
  (about 0.5 s on the kubectl path, DEM; unmeasured here). While Herdr is down the bridge cannot connect and (with the structural guards) cannot spawn a second server; the client reports an error.
- **Co-located vs independent:** SSH endpoint co-located (required, see section 1, item 1); tailnet identity independent.
- **Client prerequisites:** a tailnet member device, an SSH private key authorised in the pod, the host key in `known_hosts`, an
  OpenSSH client, the same-generation `herdr` client.
- **Mobile (REQ-007):** a phone running an SSH-capable terminal on the tailnet can run the same SSH command; native
  `herdr --remote` needs the Herdr client binary, which is desktop-only. Ovis (#20) is a separate browser path and is untouched by
  this option (it would also be reachable through an operator Service). HYP.
- **Risks:** extra containers in the Herdr pod: a change to sidecar image or sshd config replaces the pod (FIND-029; under ADR-0002 the
  agents survive, DEM D1/D2 at their scope, but under ADR-0001 they do not). Keep the sidecar image pinned and rarely changed.
  sshd in the sidecar needs a non-root uid 1000 listener (HYP: OpenSSH sshd as a non-root user works only with `UsePAM no`, an
  own host key copied to a tmpfs with mode 0600, and can authenticate only that same uid; verify in the offline image test).

### 4.2 Option B: Tailscale SSH (`tailscaled --ssh`) as a sidecar in the Herdr pod

- **Command path:** workstation `ssh` -> tailnet -> tailscaled in the Herdr pod (replaces sshd, port 22 on the tailnet address) -> `herdr`
  shim as the target user.
- **Socket:** same shared `emptyDir`; tailscaled sidecar also needs `NET_ADMIN`/`/dev/net/tun` or userspace networking.
- **Host key and auth:** the host key is generated by tailscaled and published to the control plane (DOC); authentication is
  tailnet identity by ACL `ssh` rules (accept or check mode with periodic re-auth). No SSH key to manage.
- **Persisted state:** tailnet node state (Secret via `TS_KUBE_SECRET`, HYP), no SSH key material.
- **Attack surface:** removes a listener we operate but moves SSH authority into the sidecar's tailnet identity and ACL;
  Tailscale SSH accepts any OS user on the tailnet client side with no local key (DOC: poor fit for multi-user clients).
  `autogroup:nonroot` allows login as any non-root user on the destination. tailscaled in the Herdr pod holds the tailnet credential
  in the pod that also hosts panes (larger blast radius than A).
- **Open points (HYP):** whether tailscaled running as uid 1000 can start sessions as that same user (DOC page does not
  cover containers or non-root). A root sidecar sharing a pod with panes is not acceptable here. Restarting tailscaled ends SSH
  sessions (DOC).
- **Restart/upgrade:** a tailscaled upgrade replaces the Herdr pod; a Herdr upgrade drops the tailnet identity unless state is in a Secret.
- **Verdict:** possible alternative if the owner prefers no SSH key management. Needs a live test of the non-root question.
  Not recommended as first choice because it couples tailnet credentials to the Herdr pod.

### 4.3 Option C: sshd sidecar behind a private LoadBalancer or cluster-internal-only Service (no Tailscale)

Same pod layout as A. Exposure through a cloud-private LoadBalancer or a bare-metal LB address restricted by NetworkPolicy and
source ranges. Host-key and user auth are as in A. Advantages: no tailnet dependency. Disadvantages: depends on the cluster's LB
and routing (not known offline), and "private" must be proven by the owner (private addressing only, no public exposure; never
record the address in the repo). Equivalent to A for socket access, state and restart behaviour, with a larger network attack surface
if mis-scoped. HYP; viable fallback if the operator is not wanted.

### 4.4 Option D: independent SSH bastion pod with `kubectl exec`-free path

- **Command path:** workstation -> bastion pod (own sshd) -> ? There is no `kubectl exec`-free route from a different pod to a
  unix socket. The only network-reachable bridges are (i) a new TCP-to-unix proxy (e.g., `socat`) in the Herdr pod, **unauthenticated**,
  which makes any pod in the namespace that passes NetworkPolicy a pane controller (FIND-025), or (ii) Kubernetes `pods/exec`
  from the bastion's ServiceAccount, i.e., a Kubernetes credential in the bastion with a shell in the Herdr container.
- **Verdict:** (i) is rejected (adds an unauthenticated control channel); (ii) is Option E with an extra hop. Not recommended.

### 4.5 Option E: `kubectl exec` fallback (operator only; already demonstrated)

- `kubectl exec -i herdr-0 -c herdr -- herdr remote-client-bridge` (DEM, EXP-003 paths A/B), driven from a local wrapper used as an
  SSH `ProxyCommand`-like transport or by `herdr client` with `HERDR_CLIENT_SOCKET_PATH`. Requires Kubernetes credentials and
  `pods/exec` on the Herdr pod on each workstation; that RBAC grants a shell in the Herdr container (all state, including the home PVC).
  Native `herdr --remote` itself cannot use it without a local `ssh` shim, which is "custom bridge" and excluded by the owner goal.
- Use: break-glass and diagnostics; also the documented fallback of `hn` (`herdr.access = "kubectl"`). No new surface.

### 4.6 Comparison

| | A: sshd sidecar + operator proxy | B: Tailscale SSH sidecar | C: sshd sidecar + private LB | D: bastion pod | E: `kubectl exec` |
| --- | --- | --- | --- | --- | --- |
| Reaches socket via | shared emptyDir | shared emptyDir | shared emptyDir | exec or unauthenticated TCP proxy | exec |
| Host key | Secret, pinned | tailnet-published | Secret, pinned | Secret | none (k8s TLS) |
| User auth | SSH pubkey + tailnet ACL | tailnet ACL | SSH pubkey + net policy | SSH pubkey | k8s RBAC |
| Tailnet/SSH state in Herdr pod | no (key in Secret) | yes (tailnet state) | no | no | no |
| Pod replacement to add | yes (sidecar) | yes (sidecar) | yes (sidecar) | no for Herdr, but needs TCP proxy in pod | no |
| Native `herdr --remote` works | yes (HYP) | yes (HYP) | yes (HYP) | yes only with (i) | no |
| Credentials on workstation | SSH key, tailnet | tailnet | SSH key | SSH key | Kubernetes |
| Authority of a successful login | shell in Herdr container (via bridge) | same, plus tailnet cred in the pod | same as A | cluster exec or same as A | shell in Herdr container |
| Fit with #25 acceptance | yes | yes (non-root unknown) | yes (LB unknown) | no | no |

## 5. Proposed design (Option A)

### 5.1 Kustomize component sketch (text only; not files)

```text
deploy/components/remote-access/
  kustomization.yaml          # kind: Component
  patch-statefulset.yaml      # adds: volume herdr-sock (emptyDir, medium Memory, sizeLimit 1Mi); pod securityContext.fsGroup 1000 with fsGroupChangePolicy OnRootMismatch
                              #   (emptyDir has no owner/mode setting; use fsGroup or an init container that chowns/chmods 0700; fsGroup also changes group ownership/mode of mounted Secret volumes, so
                              #   the init container still copies keys to tmpfs with 0600);
                              #   container herdr gets mount /run/herdr-sock (rw) and env HERDR_SOCKET_PATH=/run/herdr-sock/herdr.sock;
                              #   container sshd (digest-pinned, runAsUser/Group 1000, runAsNonRoot, allowPrivilegeEscalation false,
                              #   drop ALL, readOnlyRootFilesystem, seccomp RuntimeDefault) mounts: herdr-sock READ-ONLY,
                              #   sshd-config (ConfigMap, ro), tmpfs /run/sshd, /tmp only;
                              #   HOME and XDG_CONFIG_HOME are set by sshd `SetEnv` (and the shim) to unwritable paths; PATH likewise
                              #   (`SetEnv PATH=<shim dir>:/usr/bin:/bin`, real binary NOT on PATH, so the login-shell probe at attach.rs:896/1731 resolves the shim);
                              #   image omits scp, sftp-server, ssh client and other helpers;
                              #   NO home PVC, NO credential Secret, NO OpenShell mTLS volume, NO service-account token;
                              #   initContainer copies the Secret host key and authorized_keys to a tmpfs and chmods 0600
                              #   (non-root sshd rejects a Secret mount with wrong mode/owner)
  sshd-config.yaml            # ConfigMap: Port 2222; PasswordAuthentication no; KbdInteractiveAuthentication no; AuthenticationMethods publickey;
                              #   AllowUsers herdr; DisableForwarding yes (covers TCP, unix-socket (-L/-R of sockets), agent, X11 and tunnel
                              #   forwarding; AllowTcpForwarding no alone does NOT cover AllowStreamLocalForwarding, which defaults to yes);
                              #   PermitOpen none; PermitUserRC no; PermitUserEnvironment no; PermitRootLogin no; GatewayPorts no;
                              #   no Subsystem lines; MaxSessions 4; MaxStartups 3:50:10; LoginGraceTime 20; UsePAM no; LogLevel VERBOSE
                              #   (key fingerprint per login); authorized_keys entries carry `restrict` (not `no-pty`, the client uses -T)
  herdr-shim                  # POSIX sh or tiny static program: the refusal shim of section 3, at /usr/local/bin/herdr,
                              #   real binary at /opt/herdr/herdr.real (same digest as the server container)
  service.yaml                # ClusterIP Service herdr-ssh, port 2222 only; tailscale.com/expose annotation (operator);
                              #   hostname and tags per owner ACL (not in this repo)
  networkpolicy.yaml          # additive allow: ingress to herdr-0 TCP/2222 from the operator proxy only; existing deny-ingress stays
  sealedsecret-hostkey.yaml   # PLACEHOLDER; created by the owner, never committed in plaintext
  sealedsecret-authkeys.yaml  # PLACEHOLDER or ConfigMap of public keys
```

**Image footprint.** Adding `sshd` to the Herdr image loses the EXP-003 baseline of "no sshd in the image". Prefer a **separate
sidecar image** built from the same pinned Herdr binary digest (same `HERDR_VERSION`/`HERDR_SHA256` build args, REQ-002), so the bridge is
byte-identical to the server and the Herdr image stays unchanged apart from environment. Workstream D decides the build layout.

### 5.2 Guards (P), in order of strength

1. Structural: no credentials/PVC in the sidecar; read-only socket mount and unwritable home (no spawned server can bind); read-only root;
   `DisableForwarding yes` (a `ssh -L /tmp/x:/run/herdr-sock/herdr-client.sock` request is refused, not just TCP forwards).
2. Shim: refuses `--session`, `server stop|live-handoff`, `update`, `install`, no-argument start (status 255); passes through the three probe/bridge verbs.
3. sshd: pubkey only; one account; `restrict` per key; no subsystems (`scp`/`sftp` unavailable).
4. Network: operator proxy only; tailnet ACL; NetworkPolicy.

### 5.3 Herdr-side requirements for workstream D

- StatefulSet: shared `emptyDir` socket volume, ownership via `fsGroup` or an init container (an emptyDir has no mode or owner field),
  mounted read-write in the Herdr container and read-only in the sidecar. Sidecar uid 1000 (sockets are `0600`).
- **`HERDR_SOCKET_PATH` must be set for every shell, not only the server.** Once the sockets move out of the config directory, a bare
  `herdr`, `hn` over `kubectl exec`, or a pane shell without the variable finds no socket and **spawns a second server**
  (FIND-027, SRC). Set it in the image's environment/profile for all shells and the pane shell (`pane-shell`), and make `hn`
  pass it. Evaluate the alternative of keeping sockets where they are and sharing them with a `subPath` of the config directory:
  that avoids the variable but exposes more of the home PVC path structure to the sidecar (mount only the socket files' directory,
  which would require a dedicated subdirectory). The deploy workstream picks one and tests both fail-closed behaviours.
- Run the server as a session leader (section 3, option A) with an offline rehearsal.
- Sidecar crash must not restart the Herdr container; readiness probe on the sidecar is independent. Sidecar spec changes replace the pod (FIND-029).
- `automountServiceAccountToken: false` stays; NetworkPolicy keeps default-deny and adds the single allow.
- **Audit (HYP).** The operator proxy performs DNAT, so sshd sees the proxy address, not the tailnet identity. Rely on sshd
  `LogLevel VERBOSE` key fingerprints (one key per operator/device), and on tailnet audit logs held by the owner. The stock client enables
  `ControlMaster=auto`/`ControlPersist=600` (`attach.rs:1231-1250`), so several `ssh` invocations share one connection: `MaxSessions` must
  allow the probes and bridge (4 is a starting value).
## 6. Residual risks and honest limits

- **SSH identity = shell in the Herdr container (SRC, FIND-025).** Single-operator MVP only. Not least-privilege (REQ-014 stays Future).
- **No authorization boundary in the gate or shim.** They protect the client's own helper branches, not against a hostile key holder.
- **Client drift.** A new client may send new probes. Without a command parser this cannot break the probes; a new `herdr --remote` flow
  (new verbs) would be caught only by the local rehearsal; pin the tested client range.
- **Prompt on stop.** Until the server is a session leader, each interactive attach asks to restart the server (default No); "y" is refused by the shim.
- **Host-key rotation** requires a coordinated `known_hosts` update; pod replacement does not rotate the key (Secret).
- **Agent forwarding.** `DisableForwarding yes` prevents a forwarded `SSH_AUTH_SOCK`; the bridge registers it with the server if set (SRC `ssh_agent.rs`). Keep it disabled.
- **Concurrency.** Concurrent clients share focus and input (DEM FIND-033).
- **Tailnet ACL, ProxyClass, tags and operator version:** DOC-only here; re-pin before any manifest is written.
## 7. Offline test plan (policy tests for the deploy workstream)

All tests are offline: rendering, static checks, local container runs without cluster, tailnet or credentials (local Podman, as in EXP-008/009).

1. **Render policy (`tests/policy/remote_*`).**
   - Sidecar mounts: the socket volume **read-only**, sshd config, host key and authorized keys (init-copied to tmpfs). No home PVC, credential Secret, mTLS volume or service-account token; `automountServiceAccountToken` false.
   - Sidecar: uid/gid 1000, `runAsNonRoot`, `allowPrivilegeEscalation: false`, drop ALL, `readOnlyRootFilesystem`, seccomp `RuntimeDefault`, no privileged/hostNetwork/hostPID/hostPath.
   - Digest-pinned images; the sidecar's `herdr.real` digest equals the server image's Herdr digest.
   - Only port 2222 added; Service exposes only 2222; no NodePort, no HTTP Ingress, no `LoadBalancer` without an explicit private class.
   - NetworkPolicy keeps default-deny ingress and adds exactly one allow (TCP/2222 from the proxy).
   - Secrets are SealedSecrets or placeholders; secret scan of the component and rendered output (key headers, `tskey-`, internal hostnames, private-range and tailnet address literals) finds nothing.
   - `HERDR_SOCKET_PATH` is set in the Herdr container and in the image's shell environment/profile for panes and exec sessions.
2. **sshd config policy.** Assert `DisableForwarding yes`, `PermitOpen none`, `PermitUserRC no`, pubkey only, single `AllowUsers`, no `Subsystem`, no `ForceCommand` (stock shell), `SetEnv PATH=<shim dir>:/usr/bin:/bin` and `SetEnv HOME`/`XDG_CONFIG_HOME` pointing at unwritable paths, `UsePAM no`; run `sshd -t` locally with a throw-away host key.
3. **Shim unit tests (argv only; if a shell script, it `exec`s the real binary with stdio untouched, a clean environment and `HERDR_SOCKET_PATH` set).** Pass-through for `status client --json`, `status server --json`, `remote-client-bridge [--idle-timeout-v1]`; refusal with exit status **255** for `--session X ...`, `server stop`, `server live-handoff`, `update`, `install`, no argument, and `status server --json --session x` (all 255). Never evaluates client text.
4. **Prompt-path test (replaces the earlier "refusal is visible" assumption).** With the **stock 0.9.5 client** in a local rehearsal: (a) each probe the client sends succeeds, no install/stop prompt appears, and `command -v herdr` returns the shim from both the login shell and `/bin/sh -s`; (b) when the shim refuses (forced by test hook) with 255, the client reports a connection error and **no install, stop or update prompt is printed**; (c) when a probe exits non-zero other than 255, record the prompt (documenting B1) and assert the sidecar never reaches that state in normal operation.
5. **Structural guard tests (local isolated `herdr server`).** (a) Read-only socket mount: `connect()` works (kernel semantics to verify); (b) with the server stopped, the bridge exits with an error and **no second server process appears and no socket or state is created anywhere**, including with `--session` (refused); (c) a bare `herdr` without `HERDR_SOCKET_PATH` in the Herdr container is detected by the test (documenting the second-server hazard) and the image profile sets the variable.
6. **sshd negative tests (local, throw-away keys).** Password login, wrong key, root login, TCP `-L`/`-R`, **unix-socket `-L`/`-R` to the herdr socket**, `-A`, `-X`, `scp`/`sftp`, interactive shell with `-t`, `ProxyJump` re-use, and a modified `authorized_keys` all fail.
7. **End-to-end local rehearsal (Podman, loopback only).** Two containers sharing a tmpfs socket volume; stock `herdr --remote` 0.9.5 attaches via the sidecar; detach and rerun; restart the sshd container and confirm the Herdr server and pane PIDs and start times are unchanged; stop the Herdr container first and confirm refusal without a second server. Rehearse the **session-leader** server. Caveats: `setsid` forks when the caller is a process-group leader (tini may then see an early exit), and `setsid -w` does not forward SIGTERM; upstream itself uses `setsid()` in `pre_exec` (`platform/mod.rs`). The test asserts `getsid(pid)==pid` for the herdr server, SIGTERM delivery and graceful shutdown, container exit when the server exits, `status server --json` reporting `detached_server_daemon: true` with no restart prompt, and `hn-attach` registration unchanged.
8. **Version skew (local).** 0.9.4 client against the 0.9.5 server through the sidecar attaches (DEM EXP-003 via exec); a pre-endpoint client is rejected.
9. **Pane identity across restart (source + local).** Snapshot code persists `public_pane_numbers` and `next_public_pane_number` (SRC, `src/persist/snapshot.rs`), suggesting the same public pane numbers after restore; confirm with a local stop/start of an isolated server and compare IDs. Workspace/tab IDs still HYP.
## 8. Live validation steps requiring owner authorization (not authorized by this document)

Prerequisites: #123 (the GitOps Herdr StatefulSet) deployed; this proposal accepted by the owner; the operator and ACL scope approved.
Each step needs explicit owner authorization for that specific scope and run (AGENTS.md; #25 "Owner approval is required before opening ingress, changing Tailscale SSH or
routing, adding SSH identities, or changing the Herdr StatefulSet").

1. **Baseline capture (read-only).** Pod UID, server PID/start time, workspace/tab/pane IDs, agent session/sandbox IDs, `herdr status server --json`, restart counts.
2. **Prepare identities.** The owner creates the SSH host key and operator client public keys, seals them, and defines the tailnet ACL/tag for the proxy; no key material is shared with agents.
3. **GitOps change (one owner-signed commit).** Apply the `remote-access` component. Expected: one planned Herdr pod replacement (FIND-029; agents under ADR-0002 are in sandboxes). Record before/after identities.
4. **Operator proxy check.** The Service and proxy become Ready; the proxy reaches TCP/2222; no other port exposed; verify from a non-authorized tailnet device that the connection is rejected (acceptance: unauthorized rejected) and from a non-tailnet device that it is unreachable.
5. **Host key verification.** Compare the presented host key fingerprint with the owner's sealed key.
6. **Preflight dry run without Herdr.** From an authorized client, `ssh -T <target> '/bin/sh -s'` with the `uname` probe; `status client --json` and `status server --json`; verify `server stop` is refused (status 255) and logged. **Do not run `herdr --remote` first.**
7. **First `herdr --remote <target>` from a fresh client** (acceptance). Observe: no install prompt, no stop prompt, same workspace IDs and agent session. If a prompt appears, answer No, stop, and report; do not retry blindly.
8. **Reconnect.** Detach and rerun; kill the client; kill the SSH transport; confirm server PID, pane PIDs and start times unchanged (acceptance).
9. **Transport restart.** Delete the operator proxy pod; the path returns; Herdr and panes unchanged (acceptance: access path survives restart of its own transport).
10. **Herdr restart/upgrade.** One graceful Herdr pod restart (under the owner's approved procedure, ADR-0002 `hn-attach` flow): the client reruns and sees the restored workspace; compare pane IDs; record the shim behaviour while the server is down (expected refusal, no second server).
11. **Negative checks.** Unauthorized key, forwarded agent, `scp`, TCP and unix-socket forwards, `--session`, all refused.
12. **Rollback.** Revert the GitOps commit; confirm the pre-change baseline returns and no SSH/tailnet artifact remains besides the owner-held keys.
13. **Evidence.** Sanitized record (no addresses, hostnames, tailnet names, fingerprints, keys or tokens) in a follow-up report.

Stop conditions: any prompt that offers install, stop or update; any second server process; any change to pane/agent PIDs not
explained by a planned replacement; any exposure outside the tailnet.

## 8a. Client version policy (P)

Pin the tested client range (for example `0.9.4` and `0.9.5`) in the user guide; re-run tests 4 and 7 (prompt path and end-to-end rehearsal) with any new client version before
use. A generation bump (`ENDPOINT_PROTOCOL_GENERATION`) requires server and shim review. The known-paths probe embeds the client version (`attach.rs:1681-1690`); that is harmless to the design because nothing parses it.

## 9. Owner decisions needed

1. Accept Option A (sshd sidecar + Tailscale operator proxy) as the MVP path, or choose B (Tailscale SSH) or C (private LB).
2. Accept that an SSH identity able to run the bridge is **equivalent to a shell in the Herdr container** (home PVC, hn-attach credential and mTLS material), single-operator model, with REQ-014 least-privilege still Future. If not acceptable, this option does not meet the MVP security posture and only `kubectl exec` remains.
3. Whether the Tailscale operator may be installed and the ACL/tag defined (outside this repo).
4. Who holds the sshd host key and operator keys (owner-sealed; agents never see them).
5. `detached_server_daemon`: authorize the server-as-session-leader change (offline rehearsal first; live only with owner authorization), or accept the default-No restart prompt on each attach.
6. Accept that adding the sidecar replaces the Herdr pod and that later sidecar changes do too; and a separate sidecar image (recommended) versus adding sshd to the Herdr image.
7. Accept moving the sockets via `HERDR_SOCKET_PATH` (environment required in every shell) versus a `subPath` alternative.
## 10. Evidence index

- SRC (herdr `v0.9.5`, `2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01`): `src/remote/attach.rs` (`run_remote`, `prepare_discovered_remote_herdr`,
  `ensure_remote_server_ready`, `confirm_remote_install_with_running_server`, `confirm_remote_server_stop`, `stop_remote_server`,
  `bridge_command_with_idle_timeout`, `known_remote_binary_candidate_script`, `apply_noninteractive_ssh_options`), `src/remote/host.rs`,
  `src/remote/restart_policy.rs`, `src/remote/ssh_agent.rs`, `src/remote/args.rs`, `src/server/socket_paths.rs`, `src/session.rs`.
- DOC: Herdr docs at the same tag, `docs/next/website/src/content/docs/persistence-remote.mdx` (v0.9.5 tree);
  Tailscale SSH knowledge base page and Kubernetes operator cluster-ingress page (read 2026-12-12; unpinned).
- DEM: EXP-003 FIND-023..027, FIND-031..034 (docs/experiments/03-remote-access.md), EXP-002 server status values.
- REQ-007, REQ-014, REQ-002, REQ-005; ADR-0001, ADR-0002 (Proposed).
