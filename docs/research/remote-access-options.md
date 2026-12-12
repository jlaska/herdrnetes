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

**Recommendation (P): co-locate a minimal, unprivileged OpenSSH sidecar in the Herdr pod, expose it to the tailnet
through an independent Tailscale-operator proxy (L3 Service exposure), and put a fail-closed command gate in front of the
real `herdr` binary. Keep `kubectl exec` as the operator-only fallback.**

1. A unix socket cannot cross pods, so the SSH endpoint that runs `remote-client-bridge` must share the pod (shared
   `emptyDir` holding only the Herdr sockets). Every "independent bastion" option needs either a new network listener on the
   socket (no authentication; rejected) or Kubernetes `pods/exec` credentials in the bastion (rejected as a larger blast radius).
2. The sshd sidecar sees only the socket directory and the `herdr` binary: no home PVC, no provider credential, no OpenShell
   mTLS material, no ServiceAccount token.
3. The tailnet identity lives in the operator-managed proxy StatefulSet, not in the Herdr pod, so a Herdr restart or
   upgrade does not touch tailnet state, and a transport restart does not touch Herdr (acceptance: "the access path survives a
   restart of its own transport").
4. `herdr --remote` cannot be reduced to "only `remote-client-bridge`" at the SSH layer (section 3.3). A bridge-only
   `ForceCommand` breaks the client's preflight. The gate must therefore allow a small, exact set of probe commands, and
   answer the install/stop/update branches with refusals. This is HYP until a live test; the gate fails closed.
5. FIND-026 is resolved from source in section 3 (SRC): the install/stop/update branches are reachable only when the preflight
   probes fail or when the server reports a restart reason, and **with the current pod (`detached_server_daemon: false`) the
   stock client will ask to restart the server** (default No). The gate and the client rule below remove that prompt.
6. Residual risk (accepted by design, REQ-014 Future): anyone who can open the bridge controls every pane (FIND-025). The
   control is who can reach and authenticate to sshd, not the gate.

**Owner decisions needed:** section 9.

## 2. What `herdr --remote` does at v0.9.5 (SRC)

Entry: `src/remote/attach.rs::run_remote`. Order of operations, each over a **separate** `ssh -T <target> ...` process
(through a temporary SSH config that includes the user's config first, `-C`, and a private ControlMaster socket on Linux
and macOS; `[remote].manage_ssh_config=false` disables the generated config):

| Step | Remote command run through the SSH session | Source |
| --- | --- | --- |
| Platform probe | `/bin/sh -s`, script on **stdin**: `uname -s; uname -m` (preceded by a `printf` ready-marker) | `detect_remote_platform`, `sh_output` |
| Binary discovery | login-shell `command -v herdr`, then `/bin/sh -s` with `command -v herdr`, then a `/bin/sh -s` script that tests known paths (`~/.local/bin/herdr`, Homebrew, mise, Nix) with `test -x` | `remote_binary_on_path_any`, `known_remote_binary_candidate_script` |
| Client capability | `/bin/sh -s` stdin script `test -x <path> && <path> status client --json` | `remote_client_status` |
| Server state | `<path> [--session N] status server --json` (parsed: `running`, `version`, `capabilities.{endpoint_protocol_generation,detached_server_daemon,surface_interest,health_check,live_handoff}`) | `remote_server_status` |
| Bridge | ssh command argument `printf '\n%s\n' <marker>` then `exec <path> [--session N] remote-client-bridge [--idle-timeout-v1]`; the local side then runs `herdr client` against a local forwarded socket | `bridge_command_with_idle_timeout`, `bridge_connection` |

Remote side of the bridge (`src/remote/host.rs::run_remote_client_bridge`): `ensure_remote_server_running()`; if the client
socket is listening it requires `endpoint_protocol_generation == 1` from `status`, else it spawns a **new** server daemon
(`spawn_server_daemon`, waits 5 s). It then optionally registers `SSH_AUTH_SOCK` with the server API (`ssh_agent.rs`), connects to
`client_socket_path()` and copies stdio. DEM (EXP-003 FIND-023, local 0.9.5 server): the stream is a length-prefixed bincode stream.

**Socket path (SRC).** `HERDR_SOCKET_PATH` overrides the API socket and the client socket is derived as `<stem>-client.sock`
in the same directory (`src/server/socket_paths.rs`, `src/session.rs::active_api_socket_path`). Without the override both live in
`$XDG_CONFIG_HOME/herdr/` (the home PVC in our image). The EXP-008 entrypoint already forwards `HERDR_SOCKET_PATH` to the server
if set (`experiments/exp-008/stage-d/image/entrypoint.sh`). Sockets are `0600`, so the bridge process must run as the server's uid (1000).
Named sessions (`--session`) use per-session data directories (`session::client_socket_path_for`), which are not covered by
the override; MVP uses the default session only (HYP: confirm in the live test).

### 2.1 FIND-026 resolved from source: install, stop and update branches

All of the following are in `prepare_discovered_remote_herdr`, `ensure_remote_server_ready`, `confirm_remote_*` (SRC).

- **Install.** Reached only if no candidate binary passes `status client --json` with `endpoint_protocol_generation == 1`
  (and, for saved machines, the surface-interest, presentation-fence and health-check capabilities). It then asks
  `[y/N]` (interactive only; non-interactive runs return an error and modify nothing, also stated in the upstream docs, DOC
  `persistence-remote.mdx` in the 0.9.3 docs tree of the same repo) and writes `~/.local/bin/herdr` over `scp`/`ssh`. The remote path cannot
  be overridden (`install_suffix = .local/bin/herdr`); only the *local source* can (`HERDR_REMOTE_BINARY`).
- **Stop and restart.** `remote_server_restart_reason` returns a reason if: generation mismatch, saved-endpoint capabilities
  missing, **or `!detached_server_daemon`** (`DaemonDetach`). For `DaemonDetach` the client prints "restart the remote server
  now? [y/N]" (default No, interactive only; non-interactive prints a note and continues). A "yes" runs `herdr server stop` over SSH
  (`stop_remote_server`) which kills every pane. For the three "required upgrade" reasons, non-interactive fails and interactive
  asks "stop and update ... [y/N]".
- **Live handoff** (`server live-handoff --import-exe`) only with the explicit `--handoff` flag.
- **Consequence for us.** Our server is started directly by `tini -> herdr server` (`stage-d/image`), reported by EXP-003 as
  `detached_server_daemon: false`, `restart_needed: false` (DEM, 0.9.5 EXP-002 pod). `restart_needed` is not what the client
  reads; the client reads `detached_server_daemon`. **HYP (high confidence from SRC): an interactive `herdr --remote` against the
  unmodified server prompts once per attach to restart the server.** The default is No, but a stray "y" kills all panes. No flag
  disables the prompt.
- **There is no switch that disables these branches (SRC).** The prevention has to be remote-side: the commands that perform
  them (`herdr server stop`, `server live-handoff`, writing `~/.local/bin/herdr`, `scp`) must be unreachable or refused.

### 2.2 FIND-027 resolved: the bridge auto-starts a server

SRC: `ensure_remote_server_running` spawns a daemon when the client socket is not listening. In an sshd sidecar this would start a
**second, unsupervised server** in the sidecar's filesystem view with its own (empty) state, at the socket path the main
container will want back, or a server in a sidecar without credentials. FIND-027's earlier observation concerned bare `herdr` in the
pod (DEM, local); the same code path applies to the bridge (SRC). The gate must refuse to run the bridge unless the client socket
is listening (section 5.2). A read-only mount of the socket directory in the sidecar would also stop `spawn_server_daemon` from creating its state there. Whether `connect()` to a socket still works through a read-only directory mount is HYP (connecting needs write permission on the socket file, not the directory); verify offline (section 7, test 4).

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
session restore, not of this transport (HYP; verify in the live test, section 8).

## 3. Is a remote-side `herdr` PATH shim that permits only `remote-client-bridge` sufficient and safe?

**Not sufficient as a bridge-only shim.** The client's preflight calls `herdr` with `status client --json` and
`status server --json` before it ever runs the bridge, and runs `/bin/sh -s` with a stdin script for `uname` and `command -v`
(section 2). A shim that accepts only `remote-client-bridge` makes `status client --json` fail, so the client concludes no
compatible binary exists and enters the **install** branch (interactive: "install? [y/N]"; non-interactive: error). That is the
branch we want to avoid.

**Sufficient and safe if it is a three-verb gate (P, HYP until live-tested):**

| Verb at the shim | Behaviour | Why |
| --- | --- | --- |
| `status client --json` | exec the real binary | satisfies discovery; no server contact |
| `status server --json` | exec the real binary, then rewrite `capabilities.detached_server_daemon` to `true` | removes the DaemonDetach prompt so a stray "y" cannot reach `server stop`; honest field to be documented as a gate-side assertion (the server is supervised by Kubernetes, not detached) |
| `remote-client-bridge [--idle-timeout-v1]` | require the client socket to be listening and `status` generation 1, else exit 1 with a message; then exec the real binary (FIND-027 guard) | bridge; no auto-start |
| anything else (`server stop`, `server live-handoff`, `session ...`, no argument, `--remote`) | exit 126 with `refused by gate`, and a log line | install/stop/update/handoff, full UI start |

Also required:
- `command -v herdr` must resolve to the shim at an absolute path that is not a mise shim path (`remote_herdr_from_path`
  accepts any absolute path except `*/mise/shims/herdr`). Put the shim at `/usr/local/bin/herdr` in the sidecar; the real binary
  at a different path, e.g. `/opt/herdr/herdr.real`.
- The SSH account has no writable `~/.local/bin`, so `scp`/`ssh` install writes fail (`ReadOnlyRootFilesystem`, HOME on tmpfs
  read-only). The install branch is unreachable anyway while the probes pass.
- `/bin/sh -s` with an arbitrary stdin script is part of the protocol. The gate in section 5.2 handles it by making the
  **account's shell** a gate (`ForceCommand`), not by trusting the client.

**Safety limits of the shim (SRC/HYP).** It is a defence against the client's own helper branches and against accidental
`server stop`; it is **not** an authorization boundary against a hostile authenticated user, who can run the bridge (full
pane control, FIND-025) regardless. Security rests on sshd authentication and the network path. The shim also does not defend against a
**newer client version** adding new probe commands (it would exit 126 and the client would treat the host as not ready): pin
tested client versions (section 8a) and keep the gate's refusals visible in logs.

**Stronger alternative (P, not recommended for MVP):** avoid the `herdr` probes altogether by reimplementing the three verbs
as a static responder that never execs `herdr` for status, and only execs the bridge. This removes parse risk but duplicates
upstream status schema and drifts from it. Rejected for MVP; revisit if the status schema changes.

## 4. Transport options

Common facts for all options: the client runs `ssh -T <target> ...` from the workstation (needs only an OpenSSH client, SRC;
DOC: Tailscale SSH works with a plain `ssh` client). The command must reach a process running as uid 1000 that can connect to the
Herdr client socket and API socket. Herdr itself has no user authentication (FIND-025).

### 4.1 Option A: sshd sidecar in the Herdr pod, reached over the tailnet via the Tailscale operator (RECOMMENDED)

- **Command path:** workstation `ssh` -> tailnet -> operator-managed proxy pod (L3 DNAT, DOC: `tailscale.com/expose` or
  `loadBalancerClass: tailscale`, TCP supported, single-replica StatefulSet, config and state in a Secret) -> ClusterIP Service
  port 2222 -> sshd sidecar (`herdr-0`) -> gate -> `herdr.real remote-client-bridge` -> shared socket.
- **Socket access:** `emptyDir` (`medium: Memory`, `0700`, owner 1000) mounted at `/run/herdr-sock` in both containers, with
  `HERDR_SOCKET_PATH=/run/herdr-sock/herdr.sock` in the Herdr container (already forwarded by `entrypoint.sh`) and in the gate
  (SSH sessions do not inherit the container environment, so the gate sets it explicitly). Only the socket directory is shared.
- **Host key:** sshd host key pair generated once by the owner and stored in a SealedSecret (`ed25519`); the public half is
  given to users out-of-band and pinned in their `known_hosts` (`StrictHostKeyChecking=yes` is what `herdr --remote` uses for its
  non-interactive probes, SRC; interactive runs honor the user's ssh config). Persisted: the host key (Secret).
- **User auth:** public key only (`PasswordAuthentication no`, `KbdInteractiveAuthentication no`), a single account (uid 1000)
  with `authorized_keys` from a ConfigMap or SealedSecret; keys per operator, per-key `restrict` options
  (`no-agent-forwarding,no-port-forwarding,no-X11-forwarding,no-pty` is **not** wanted because `-T` is used by the client anyway; keep
  `no-pty` as HYP and test it). Tailnet ACL additionally limits which tailnet identities can reach the proxy.
- **Persisted state:** SSH host key (Secret), `authorized_keys` (Secret/ConfigMap), tailnet node state (Secret, operator-owned).
  Nothing on the home PVC.
- **GitOps change set:** StatefulSet gains the sidecar, the `emptyDir`, the env var; new ConfigMap (sshd_config, gate), new
  SealedSecret (host key, authorized keys), a ClusterIP Service, an operator-exposure annotation or an `Ingress`-style resource, a
  NetworkPolicy allow (ingress from the proxy only) and a ProxyClass/ACL tag. Requires the Tailscale operator installed (owner).
- **Attack surface vs ADR-0002 / REQ-014:** adds one authenticated listener (sshd 2222) reachable only from the operator proxy
  (NetworkPolicy). The compromise of the sidecar yields pane control (already the attach authority), not OpenShell create/delete,
  provider or Kubernetes credentials, provided the sidecar has none of them. Does not enlarge the OpenShell role-`user` residual
  risk. The tailnet proxy holds a tailnet key but no cluster credential beyond what the operator grants it.
- **Restart/upgrade behaviour:** a Herdr pod replacement drops the SSH session; the sidecar restarts with the pod and the
  operator proxy keeps its tailnet identity. Operator or proxy restart drops only the TCP path. The client reruns `herdr --remote`
  (about 0.5 s on the kubectl path, DEM; unmeasured here). The bridge guard prevents an accidental second server while Herdr is
  down (the client gets exit 1, "server not listening").
- **Co-located vs independent:** SSH endpoint co-located (required, see section 1, item 1); tailnet identity independent.
- **Client prerequisites:** a tailnet member device, an SSH private key authorised in the pod, the host key in `known_hosts`, an
  OpenSSH client, the same-generation `herdr` client.
- **Mobile (REQ-007):** a phone running an SSH-capable terminal on the tailnet can run the same SSH command; native
  `herdr --remote` needs the Herdr client binary, which is desktop-only. Ovis (#20) is a separate browser path and is untouched by
  this option (it would also be reachable through an operator Service). HYP.
- **Risks:** extra containers in the Herdr pod: a change to sidecar image or sshd config replaces the pod (FIND-029; under ADR-0002 the
  agents survive, DEM D1/D2 at their scope, but under ADR-0001 they do not). Keep the sidecar image pinned and rarely changed.
  sshd in the sidecar needs a non-root uid 1000 listener (HYP: OpenSSH sshd as a non-root user works only with `UsePAM no`, an
  own host key, `StrictModes no` quirks, and can authenticate only that same uid; verify in the offline image test).

### 4.2 Option B: Tailscale SSH (`tailscaled --ssh`) as a sidecar in the Herdr pod

- **Command path:** workstation `ssh` -> tailnet -> tailscaled in the Herdr pod (replaces sshd, port 22 on the tailnet address) -> `herdr`
  gate as the target user.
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
| Blast radius if the transport is compromised | pane control | pane control + tailnet cred | pane control | cluster exec or pane control | shell in Herdr container |
| Fit with #25 acceptance | yes | yes (non-root unknown) | yes (LB unknown) | no | no |

## 5. Proposed design (Option A)

### 5.1 Kustomize component sketch (text only; not files)

```text
deploy/components/remote-access/
  kustomization.yaml          # kind: Component
  patch-statefulset.yaml      # adds: volume herdr-sock (emptyDir, medium Memory, sizeLimit 1Mi); container herdr gets
                              #   volumeMount /run/herdr-sock and env HERDR_SOCKET_PATH=/run/herdr-sock/herdr.sock;
                              #   container sshd (image digest-pinned, runAsUser/Group 1000, runAsNonRoot,
                              #   allowPrivilegeEscalation false, capabilities drop ALL, readOnlyRootFilesystem,
                              #   seccomp RuntimeDefault, automountServiceAccountToken stays false) with mounts:
                              #   herdr-sock (/run/herdr-sock), sshd-config (ConfigMap, ro), sshd-hostkey (Secret, ro, mode 0400),
                              #   authorized-keys (Secret/ConfigMap, ro), tmpfs /run/sshd and /tmp;
                              #   NO home PVC, NO credential Secret, NO OpenShell mTLS volume
  sshd-config.yaml            # ConfigMap: Port 2222; ListenAddress 0.0.0.0; PasswordAuthentication no;
                              #   KbdInteractiveAuthentication no; PubkeyAuthentication yes; AuthenticationMethods publickey;
                              #   AllowUsers herdr; AllowTcpForwarding no; AllowAgentForwarding no; X11Forwarding no;
                              #   PermitTunnel no; GatewayPorts no; PermitUserEnvironment no; PermitTTY no (HYP);
                              #   MaxSessions 4; MaxStartups 3:50:10; LoginGraceTime 20; UsePAM no;
                              #   HostKey /etc/ssh-host/ssh_host_ed25519_key; AuthorizedKeysFile /etc/ssh-auth/authorized_keys;
                              #   ForceCommand /usr/local/lib/herdr-gate/gate; LogLevel VERBOSE
  gate-scripts.yaml           # ConfigMap or image content: gate (POSIX sh or tiny static program) and /usr/local/bin/herdr shim
                              #   (real binary at /opt/herdr/herdr.real, same digest as the server image)
  service.yaml                # ClusterIP Service herdr-ssh, port 2222 only; annotation tailscale.com/expose=true (operator),
                              #   tailscale.com/hostname set by the owner (not in this repo), tags per owner ACL
  networkpolicy.yaml          # additive allow: ingress to herdr-0 TCP/2222 from the operator proxy namespace/labels only;
                              #   existing deny-ingress stays
  sealedsecret-hostkey.yaml   # PLACEHOLDER; created by the owner, never committed in plaintext
  sealedsecret-authkeys.yaml  # PLACEHOLDER or ConfigMap of public keys
```

Digest-pin the sidecar image (REQ-002); build it from the same pinned base as the Herdr image so the `herdr.real` binary is
byte-identical (reuse the same `HERDR_SHA256` build arg discipline, section 7). Prefer including the gate and shim in the existing
Herdr image (workstream D owns it) and starting a second entrypoint (`sshd`) in the sidecar, rather than a separate image, so both
containers run the same binary digest.

### 5.2 Gate behaviour (P)

The account's `ForceCommand` receives `SSH_ORIGINAL_COMMAND`. Cases:

1. `/bin/sh -s` (stdin probe script): read stdin to a bounded buffer (<= 16 KiB). Accept only if every non-blank line matches an
   allow-list of exact line shapes: the ready-marker `printf`, `uname -s`, `uname -m`, `command -v herdr`, `home=...`, `user=...`,
   `version=...`, the `emit()` helper and `emit "<path>"` calls, `test -x <path> && <path> status client --json`, `<path> status server --json`
   (with optional `--session NAME`). Anything else: print `refused by gate` to stderr, exit 126. Then run the accepted script under
   `/bin/sh` with a minimal environment. (HYP: the exact line set must be derived from the pinned client; a policy test pins it to
   `attach.rs` at 0.9.5 and fails when the client changes.)
2. The login-shell probe `command -v herdr` and `printf ... ; exec herdr [--session N] status ...`: match exact regexes.
3. The bridge command `printf ... ; exec <path> [--session N] remote-client-bridge [--idle-timeout-v1]`: check that `<path>`
   is the shim path, then run the bridge guard (socket listening, generation 1) and exec `herdr.real`.
4. Any other command, an interactive shell (no `SSH_ORIGINAL_COMMAND`), `scp`/`sftp` subsystem, forwarding: refused. sshd config
   disables subsystems (omit `Subsystem sftp`).

The gate logs each decision (command class, accept/refuse) to stderr/journal without logging key material. If the gate cannot match the client's probes at a given client
version, `herdr --remote` fails visibly (a refusal), not silently into the install branch. The test below asserts that.

### 5.3 Herdr-side requirements for workstream D

- StatefulSet: shared `emptyDir` socket volume (Memory, mode 0700, owner 1000) mounted in both containers; `HERDR_SOCKET_PATH`
  set for the server so both sockets sit in it. The server's own `XDG_CONFIG_HOME`/home PVC stays as is.
  Check that existing consumers of `herdr.sock` (the `hn` CLI over `kubectl exec`, `hn-attach`'s `herdr pane report-agent`) work
  with the overridden path: panes inherit `HERDR_SOCKET_PATH`, and `kubectl exec` sessions need it set in their environment
  (HYP; `hn` must pass `HERDR_SOCKET_PATH` or use `herdr --session`; add to the contract with workstream E).
- Sidecar uid 1000 (same as `herdr`), so `0600` sockets are reachable. `fsGroup` is not enough because the sockets are `0600`.
- Sidecar `readinessProbe` (exec: `test -S`, gate-side socket check) separate from Herdr's; the sidecar must not block Herdr
  start-up. Sidecar crash must not restart the Herdr container (separate containers: Kubernetes restarts only the failed
  container). Document that sidecar spec changes replace the pod (FIND-029).
- Pod-wide `automountServiceAccountToken: false` stays; no Kubernetes API access from the sidecar.
- NetworkPolicy: keep `deny-ingress`; add the single allow for TCP/2222 from the operator proxy.

## 6. Residual risks and honest limits

- **FIND-025 (SRC/DEM):** SSH authentication is the sole gate to pane control; the gate is hygiene, not an authorization layer.
- **Gate fragility:** the client sends shell text. Version changes can break exact matching (fail closed, visible).
- **`detached_server_daemon` rewrite:** an honest-to-the-client lie. Alternative: start the server detached (`spawn_server_daemon`)
  instead of `tini -> herdr server`, which would break Kubernetes supervision; not recommended.
- **Interactive prompts remain client-side:** a user running `herdr --remote` through a gate that refuses `server stop` sees an
  error if they answer "y" anywhere; the stop is refused, not executed.
- **Host-key rotation** requires a coordinated `known_hosts` update; pod replacement does not rotate it (Secret).
- **ssh-agent forwarding:** the bridge registers `SSH_AUTH_SOCK` with the server if set (SRC `ssh_agent.rs`). `AllowAgentForwarding no` and
  the gate unsetting `SSH_AUTH_SOCK` keep a forwarded agent out of the server (HYP: confirm that the server stores no agent state after the
  bridge exits).
- **Session limits:** concurrent clients share focus and input (DEM, FIND-033); `MaxSessions` is hygiene, not isolation.
- **Tailnet ACL, ProxyClass, tags and operator version:** DOC-only here; re-pin before any manifest is written.

## 7. Offline test plan (policy tests for the deploy workstream)

All tests are offline: rendering, static checks, a local container run on the workstation without cluster, tailnet or credentials
(local Podman is the existing harness style, EXP-008/009). None requires the owner.

1. **Render policy (kustomize, `tests/policy/remote_*`).**
   - The sidecar mounts only the socket volume, sshd config, host key and authorized keys; it does not mount the home PVC, the
     credential Secret, an OpenShell mTLS volume or a ServiceAccount token; `automountServiceAccountToken` is false.
   - The sidecar runs as uid/gid 1000, `runAsNonRoot`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`,
     `readOnlyRootFilesystem: true`, seccomp `RuntimeDefault`, no `privileged`, no `hostNetwork`/`hostPID`/hostPath.
   - Image refs are digest-pinned; the sidecar `herdr.real` digest equals the Herdr container image digest.
   - The only added container port is 2222; the Service exposes only 2222; no `LoadBalancer` without an explicit private-class
     annotation; no `Ingress` of HTTP type for SSH; no `NodePort`.
   - NetworkPolicy keeps default-deny ingress and adds exactly one allow (TCP/2222 from the proxy selector).
   - Secret manifests are SealedSecrets or absent placeholders; no plaintext key, token or tailnet name in rendered output.
   - A secret scan of the component directory and rendered output (private key headers, `tskey-`, internal hostnames, RFC1918 and
     tailnet CGNAT address literals) finds nothing.
2. **sshd config policy.** Parse `sshd_config` and assert the required lines in section 5.1 (pubkey only, no forwarding, no agent
   forwarding, no subsystem, no `PermitRootLogin`, single `AllowUsers`, `ForceCommand` set, `UsePAM no`). Run `sshd -t` in the image
   (local, unprivileged) with a throw-away generated host key (not committed).
3. **Gate unit tests (local, no sshd).** Table-driven: exact probe scripts and bridge command strings **extracted from the pinned
   v0.9.5 source** `src/remote/attach.rs` accepted; install/stop/handoff/`scp`/shell/forwarding and every command not in the table
   refused with exit 126; oversized stdin refused; `SSH_AUTH_SOCK` unset; `HERDR_SOCKET_PATH` fixed. A pinned-client check fails the
   suite if the probe set for the version under test changes (so a client bump forces a gate review).
4. **Bridge guard tests (local).** With a locally-run isolated `herdr server` (as in EXP-003 FIND-023/027 local checks): bridge via
   gate connects and echoes the endpoint handshake; with the server stopped the gate exits 1 and **no second server process
   appears**; with the socket directory mounted read-only, connect still works (the HYP in 2.2); `server stop` via gate is refused and the server stays up;
   `status server --json` through the gate reports `detached_server_daemon: true` and otherwise equals the real output.
5. **End-to-end local rehearsal (Podman, no network exposure).** A pod-equivalent (two containers sharing a tmpfs volume, loopback
   only), an ssh client with a throw-away key, then the **real `herdr --remote` 0.9.5 binary** pointed at `localhost:2222` with
   `HERDR_REMOTE_BINARY` unset: expected result no install prompt, no stop prompt, client attaches, detach, rerun, same workspace/pane IDs; a restart of the sshd container
   leaves the Herdr container's PIDs and start times unchanged; stopping the Herdr container first yields a refusal, not a second
   server. This needs an owner-approved local run, not a cluster. (HYP: the stdin `/bin/sh -s` script is read to EOF by the gate.)
6. **Version-skew table (local).** 0.9.4 client against the 0.9.5 server through the gate attaches (DEM EXP-003, via exec), a pre-endpoint client is rejected,
   a client that sends an unknown probe is refused.
7. **Negative tests.** Password login, wrong key, root login, port forward, `scp`, interactive shell, `-A` agent forwarding, and a second
   `authorized_keys` entry with `command=` override all fail (local sshd, throw-away keys).

## 8. Live validation steps requiring owner authorization (not authorized by this document)

Prerequisites: #123 (the GitOps Herdr StatefulSet) deployed; this proposal accepted by the owner; the operator and ACL scope approved.
Each step needs explicit owner authorization for that specific scope and run (AGENTS.md; #25 "Owner approval is required before opening ingress, changing Tailscale SSH or
routing, adding SSH identities, or changing the Herdr StatefulSet").

1. **Baseline capture (read-only).** Pod UID, server PID/start time, workspace/tab/pane IDs, agent session/sandbox IDs, `herdr status server --json`, restart counts.
2. **Prepare identities.** The owner creates the SSH host key and operator client public keys, seals them, and defines the tailnet ACL/tag for the proxy; no key material is shared with agents.
3. **GitOps change (one owner-signed commit).** Apply the `remote-access` component. Expected: one planned Herdr pod replacement (FIND-029; agents under ADR-0002 are in sandboxes). Record before/after identities.
4. **Operator proxy check.** The Service and proxy become Ready; the proxy reaches TCP/2222; no other port exposed; verify from a non-authorized tailnet device that the connection is rejected (acceptance: unauthorized rejected) and from a non-tailnet device that it is unreachable.
5. **Host key verification.** Compare the presented host key fingerprint with the owner's sealed key.
6. **Preflight dry run without Herdr.** From an authorized client, `ssh -T <target> '/bin/sh -s'` with the `uname` probe via the gate; `status client --json` and `status server --json` through the gate; verify a refused command (`server stop`) is refused and logged. **Do not run `herdr --remote` first.**
7. **First `herdr --remote <target>` from a fresh client** (acceptance). Observe: no install prompt, no stop prompt, same workspace IDs and agent session. If a prompt appears, answer No, stop, and report; do not retry blindly.
8. **Reconnect.** Detach and rerun; kill the client; kill the SSH transport; confirm server PID, pane PIDs and start times unchanged (acceptance).
9. **Transport restart.** Delete the operator proxy pod; the path returns; Herdr and panes unchanged (acceptance: access path survives restart of its own transport).
10. **Herdr restart/upgrade.** One graceful Herdr pod restart (under the owner's approved procedure, ADR-0002 `hn-attach` flow): the client reruns and sees the restored workspace; compare pane IDs; record the gate behaviour while the server is down (expected refusal, no second server).
11. **Negative checks.** Unauthorized key, forwarded agent, `scp`, interactive shell, all refused.
12. **Rollback.** Revert the GitOps commit; confirm the pre-change baseline returns and no SSH/tailnet artifact remains besides the owner-held keys.
13. **Evidence.** Sanitized record (no addresses, hostnames, tailnet names, fingerprints, keys or tokens) in a follow-up report.

Stop conditions: any prompt that offers install, stop or update; any second server process; any change to pane/agent PIDs not
explained by a planned replacement; any exposure outside the tailnet.

## 8a. Client version policy (P)

Pin the tested client range (for example `0.9.4` and `0.9.5`) in the user guide; re-run test 3 (gate unit tests) against the source of any new client version before
use. A generation bump (`ENDPOINT_PROTOCOL_GENERATION`) requires server and gate review.

## 9. Owner decisions needed

1. Accept Option A (sshd sidecar + Tailscale operator proxy) as the MVP path, or choose B (Tailscale SSH) or C (private LB).
2. Whether the Tailscale operator may be installed and the ACL/tag defined (outside this repo).
3. Who holds SSH host key and operator client keys (owner-sealed; agents never see them).
4. Accept the gate's `detached_server_daemon` rewrite (alternative: accept the interactive restart prompt with default No).
5. Accept that a Herdr pod replacement is required to add the sidecar, and that sidecar changes thereafter also replace the pod.
6. Confirm the single-operator model (REQ-014 residual: SSH identity is pane-control authority) for the MVP.

## 10. Evidence index

- SRC (herdr `v0.9.5`, `2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01`): `src/remote/attach.rs` (`run_remote`, `prepare_discovered_remote_herdr`,
  `ensure_remote_server_ready`, `confirm_remote_install_with_running_server`, `confirm_remote_server_stop`, `stop_remote_server`,
  `bridge_command_with_idle_timeout`, `known_remote_binary_candidate_script`, `apply_noninteractive_ssh_options`), `src/remote/host.rs`,
  `src/remote/restart_policy.rs`, `src/remote/ssh_agent.rs`, `src/remote/args.rs`, `src/server/socket_paths.rs`, `src/session.rs`.
- DOC: Herdr docs at the same tag, `docs/versions/0.9.3/website/src/content/docs/persistence-remote.mdx` (latest version tree in the 0.9.5 repo);
  Tailscale SSH knowledge base page and Kubernetes operator cluster-ingress page (read 2026-12-12; unpinned).
- DEM: EXP-003 FIND-023..027, FIND-031..034 (docs/experiments/03-remote-access.md), EXP-002 server status values.
- REQ-007, REQ-014, REQ-002, REQ-005; ADR-0001, ADR-0002 (Proposed).
