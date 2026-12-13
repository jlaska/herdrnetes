# MVP-D1: transport for native `herdr --remote` (decision record)

*Agent-generated (Claude Code); offline research only. No cluster, gateway, network, SSH, overlay-network or credential operation was performed, and nothing here authorizes one.*

**Status:** Decided: E2 sshd sidecar + X1 private load-balancer Service (owner 2026-12-12). The analysis below is kept as written; the agent recommendation was E1, which was not chosen.
**Issue:** [#140](https://github.com/jlaska/herdrnetes/issues/140) (parent [#25](https://github.com/jlaska/herdrnetes/issues/25), epic [#126](https://github.com/jlaska/herdrnetes/issues/126)). Requirements: REQ-007, REQ-015, REQ-021. Related: [#141](https://github.com/jlaska/herdrnetes/issues/141) (MVP-D2), [#142](https://github.com/jlaska/herdrnetes/issues/142), [#123](https://github.com/jlaska/herdrnetes/issues/123).

## Owner decision (2026-12-12) (DECIDED)

The owner decided MVP-D1 on #140: **E2, the sshd sidecar** (the optional `deploy/components/remote-access/` component), exposed by **X1, a Service on the cluster's existing private load-balancer pool**. Clients are **LAN-only**, and the owner states the pool is **private by construction** (not publicly routed). No Tailscale or overlay dependency. Base manifests carry no transport. The agent recommendation in Section 6 was E1 (sshd in the Herdr container); it is retained as the recommendation not chosen, and E1's recorded losses and the sidecar's partial isolation (Section 3.2, Section 6) describe the trade between the two options; the owner chose E2. The answers to the record's open questions are in Section 9. This decision grants no live permission: the live steps of #25 each need a separate owner authorization.

Because MVP-D2 was decided as option B (in-pod provisioner; ADR-0003 is being drafted and is not accepted), day-to-day pane operations no longer need to traverse SSH from the client. The sidecar's verb allow-list is **not** finalized here; ADR-0003's design owns it.

**Supersession.** This record supersedes the research document of PR #129 ([docs/research/remote-access-options.md](../research/remote-access-options.md)) as the MVP-D1 record. That document is retained as research input, with a header note and no other change. In it and in PR #132 (a sidecar component) and PR #130 (design of record, section 5 decision 7, "Tailscale SSH sidecar first"), an sshd sidecar and Tailscale are **candidates, not defaults**. Nothing was selected until the owner recorded MVP-D1 on 2026-12-12 (E2 + X1); decision 7 and REQ-007 are updated in this PR, and the roadmap by PR #149.

**Evidence labels** (roadmap): **DEM** demonstrated, scope stated; **DECIDED** owner-accepted; **HYP** hypothesis. Added for this record: **SRC** read in pinned upstream source, not run; **DOC** upstream documentation; **OWNER-CTX** a fact about the owner's private infrastructure, taken from read-only context, described generically, not reproducible from this repository and to be confirmed by the owner (treated as HYP until confirmed).

**Owner direction (DECIDED, 2026-12-12):** prefer the simplest secure native remote transport using existing infrastructure; no predetermined OpenSSH sidecar or Tailscale dependency.

## 1. Summary

1. **Upstream Herdr has exactly one remote transport: an `ssh` process (SRC).** Neither 0.9.5 nor the newest preview build adds another transport or a switch that disables the install, stop or update branches. So the open choice is where the SSH endpoint runs and how clients reach it (Section 2, 4).
2. **Recommendation (P) (not chosen):** run a **plain OpenSSH `sshd` inside the Herdr container** (public-key only, one account, one pinned host key, no sidecar, no shim, no moved socket) and reach it through a **Service exposed on the cluster's existing private load balancer**, with an overlay-level NetworkPolicy and source restriction. Use an overlay-network exposure (NodePort on overlay-connected nodes, or an operator-managed proxy) only if the owner says clients cannot reach the private network any other way.
3. **Why:** every candidate gives the same authority on success: a shell as the Herdr user in the Herdr container (FIND-025, SRC; Section 5). A sidecar does not reduce that blast radius, because the bridge opens panes in the Herdr container. It adds a container, an image, a shared socket volume, a socket-path move and a PATH shim for partial protection against one narrower threat (a pre-authentication `sshd` compromise). Tailscale SSH adds an external dependency and a credential and replaces public-key authentication with identity-based authentication.
4. **What is lost against the runner-up** (the sshd sidecar, Section 6): partial isolation of a pre-authentication `sshd` flaw (the sidecar must still reach the client socket), keeping the host key and authorized keys away from panes, plus an independent restart domain for `sshd`.
5. **`hn` gateway reach** is a separate path from this transport (Section 7). It needs the same private-network reach, `hn`, the OpenShell CLI and an OIDC login on the client. It needs no `kubectl` and no Kubernetes credential. The same SSH path carries `hn`'s Herdr pane operations (`herdr.access = remote`).

## 2. Pinned-source findings (acceptance 1)

Upstream repository `herdrdev/herdr` (named in `experiments/exp-008/stage-d/image/Containerfile`). All references are to files at the commit shown; `file:line`.

| Pin | Value |
| --- | --- |
| Herdr 0.9.5 (latest stable release at research time; installed locally as `herdr 0.9.5`; the version built into the image) | tag `v0.9.5`, commit `2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01` |
| Newest published build at research time | preview build `preview-2026-12-05-47171967debc` (pre-release, 2026-12-05), commit `47171967debcccb0d1997e645df6247261b3cbaa`, 47 commits after `v0.9.5` (crate version still `0.9.5`) |

Reading was offline from a clone at those commits. Release availability was read from the public release list. Sources were not built or run.

### 2.1 Supported remote transports

| Finding | v0.9.5 | Preview 47171967 |
| --- | --- | --- |
| The only remote transport is the OpenSSH client: `Command::new("ssh")` for probes, bridge and interactive auth; `scp` for install (SRC) | `src/remote/attach.rs:758, 838, 844` | `attach.rs:797, 975, 1021` |
| No other transport exists: no TCP or WebSocket listener or relay in `src/` (grep for `TcpListener`, `TcpStream`, `websocket`, `rustls`, `tailscale` finds only an agent-hook text pattern and a Windows `--listen stdio://` test string) (SRC) | none | none |
| Target form: a host, an `ssh_config` alias or `ssh://user@host:port`, rejected only if it starts with `-` (SRC, DOC) | `src/remote/args.rs:119-127`; `docs/next/website/src/content/docs/persistence-remote.mdx:52` | unchanged (`args.rs` not in the diff) |
| Host-key policy is `StrictHostKeyChecking=yes` for non-interactive probes and for the interactive authentication command, so an unpinned host key is a hard failure, not trust-on-first-use (SRC) | `attach.rs:766, 1220` | `attach.rs:805, 1410` |
| Non-interactive probes use `BatchMode=yes`; the user's SSH config is included first in a generated config (`[remote].manage_ssh_config`, default true); a private `ControlMaster` socket is used on Linux and macOS (SRC, DOC) | `attach.rs:1213-1251`; `src/config/model.rs:1064-1070`; `persistence-remote.mdx:78` | same, plus fixes for blocked shared connections (`6521382d`) |

### 2.2 Server-side requirements (what the SSH endpoint must provide)

| Requirement | Source (v0.9.5) |
| --- | --- |
| Run `ssh -T <target> ...` commands: `/bin/sh -s` probes (`uname`), `command -v herdr` through the account's login shell and through `/bin/sh -s`, a known-paths test, `herdr status client --json`, `herdr [--session N] status server --json`, then `exec herdr remote-client-bridge [--idle-timeout-v1]` | `attach.rs:1530` (`detect_remote_platform`), `1681`, `1731-1745` (`remote_binary_on_path_any`), `1785-1799` (`remote_client_status`), `2118` (`remote_server_status`), `397-412` (`bridge_command_with_idle_timeout`) |
| The `herdr` the probes find must be the real binary, at an endpoint generation the client accepts. Local and remote versions need not match once both support the stable generation | `attach.rs:1313-1345` (`prepare_discovered_remote_herdr`); `persistence-remote.mdx:76` |
| The bridge process must run as the server's uid and connect to the client socket; sockets are mode 0600. It does `status` on the API socket, then copies stdio | `src/remote/host.rs:6-38`; `src/server/socket_paths.rs:23-47` (`HERDR_SOCKET_PATH` derives `<stem>-client.sock`; `--session` overrides it) |
| A working `ssh` client on the workstation and OpenSSH authentication (key or agent); no passphrase prompts in non-interactive probes | `persistence-remote.mdx:80-87`; `attach.rs:1213-1229` |

### 2.3 Install, stop and update branches (FIND-026) and bridge auto-start (FIND-027)

| Branch | Condition (SRC, v0.9.5) | Disable switch? |
| --- | --- | --- |
| **Install** to `~/.local/bin/herdr` over `scp`/`ssh` | Reached only when no candidate binary passes `status client --json` (`attach.rs:1331-1345`, `2003`, `2615-2625`). Non-interactive runs fail without modifying the host. The remote path is fixed (`install_suffix`, `attach.rs:480`); only the local source can be overridden (`HERDR_REMOTE_BINARY`, `attach.rs:35, 1822`) | **No** |
| **Stop and restart** (`herdr server stop` over SSH, kills every pane) | `remote_server_restart_reason` (`src/remote/restart_policy.rs:16-37`) returns a reason for endpoint-generation mismatch, missing saved-machine capabilities, or `!detached_server_daemon`. `detached_server_daemon` is `getsid(0) == getpid()` in the server (`src/platform/mod.rs:312`, `src/api/server.rs:73`). The prompt defaults to No and is interactive only (`attach.rs:2282-2300`); the stop runs at `attach.rs:2383-2395` | **No** |
| **Update / live handoff** | Only with the explicit `--handoff` flag (`restart_policy.rs:58-60`, `args.rs:54`) | The flag is not passed by default |
| **Bridge auto-start (FIND-027)** | `ensure_remote_server_running` spawns a **new** server only when the client socket is **not listening** (`host.rs:40-63`; `src/server/autodetect.rs:204`). A listening server with a different generation is an error, not a spawn | **No** |
| `herdr machine add` (saved machines) starts the requested session's background server before saving (`cli-reference.mdx:64`, DOC) | server-start path in the saved-machine setup (`SavedSshSetup::connect`, `attach.rs:93-110`) | No. Harmless under E1: the server is always up when `sshd` serves, so nothing is spawned |
| `herdr --machine <label> server stop` is a forwarded stop path (`cli-reference.mdx:70-79`, DOC) | runs the CLI on the remote server over SSH | No. Not guarded by Herdr; under E1 it is the same authority as a shell (Section 5) and is accepted, as is a mistaken stop (Section 4) |
| A refused probe is **not** a visible failure | `remote_client_status` turns only SSH status 255 into an error; any other non-zero exit returns `Ok(None)`, the candidate is rejected, and the install path follows (`attach.rs:1785-1799`) | n/a |

DEM background: EXP-003 FIND-023 to FIND-027, FIND-031 (the same bridge works over `kubectl exec` at local 0.9.5, n=1), FIND-034 (a 0.9.4 client attached to a 0.9.5 server; a 0.8.0 client was rejected).

### 2.4 What the newer build changes (acceptance 1, "anything newer")

- **No new transport and no disable switch.** `host.rs`, `restart_policy.rs`, `args.rs`, `src/config/` and `detached_server_daemon` are unchanged. The install, stop and update branches and the bridge auto-start are as in 0.9.5 (SRC, from `git diff v0.9.5 47171967`). No newer stable release exists (the newest tag is `v0.9.5`).
- `src/remote/attach.rs`, `process.rs` and `saved.rs` change (about 1,200 added lines): Windows remote probes, tcsh login-shell ready marker (`65da135f`), recovery of blocked shared SSH connections (`6521382d`), cancelling stale connection attempts (`87e5c13c`). These affect **client robustness**, not the server-side contract. They matter in one place: the ready marker and `command -v` run through the SSH account's login shell, so the account's shell should be `bash` or `sh` (not an exotic shell).
- Consequence: the evaluation holds for 0.9.5 and for the preview. A client one version ahead stays inside the PR #129 client-version policy: re-run the prompt-path rehearsal (Section 8) with any client version before use. A future endpoint-generation bump would make the client ask to "stop and update" (default No); this record does not remove that branch, it keeps it unreachable in normal operation (Section 4).

### 2.5 E1 precondition: the sshd login environment must resolve to the server's socket

The bridge locates the server only through its own environment: `client_socket_path()` uses `--session`, then `HERDR_SOCKET_PATH`, then `HERDR_CLIENT_SOCKET_PATH`, then `config_dir()` (`socket_paths.rs:23-47`), and `config_dir()` depends on `XDG_CONFIG_HOME`/`HOME`. If the login resolves a different directory, the socket is "not listening" and the bridge **spawns a second server** (`host.rs:40-63`). The image's entrypoint sets `HOME`, `XDG_CONFIG_HOME` and the other variables only for the server, under `env -i` (`platform/images/herdr/entrypoint.sh`, PR #132), so an sshd session does **not** inherit them. E1 therefore has an explicit contract: the `sshd` account's environment (home directory in `/etc/passwd`, or `SetEnv HOME=... XDG_CONFIG_HOME=...` in `sshd_config`) must set exactly the server's `HOME` and `XDG_CONFIG_HOME` (and `HERDR_SOCKET_PATH` if the overlay ever sets it, plus `PATH`). The PR #129/#132 sidecar config needed the same `SetEnv`. **Under the decided E2**, the sidecar's `sshd_config` (PR #153, open) already pins this with `SetEnv` (`PATH`, `HOME`, `XDG_CONFIG_HOME`, `HERDR_SOCKET_PATH`), and PR #153 (open) implements the X1 exposure in the component (`externalTrafficPolicy: Local`, `loadBalancerSourceRanges`, no `ForceCommand`); this section describes the contract either endpoint must meet. Required check (Section 8): a bridge started through `sshd` finds the live socket, and no second server process or socket appears.

## 3. Candidate matrix (acceptance 2)

Two independent choices are being made: **where the SSH endpoint runs** (E) and **how the client reaches it** (X). The five issue candidates map onto them:

| Issue candidate | Endpoint | Exposure |
| --- | --- | --- |
| (1) sshd in the Herdr container | **E1** | any X |
| (2) sshd sidecar (PR #129 options A and C) | **E2** | A: overlay operator proxy; C: private LB |
| (3) Tailscale SSH (PR #129 option B) | **E3** `tailscaled --ssh` in the pod | the overlay itself |
| (4) existing private service exposure vs overlay | any | **X1** private load balancer Service; **X2** NodePort; **X3** TCP ingress; **X4** overlay (operator proxy, or NodePort on overlay-connected nodes); **X5** public tunnel |
| (5) `kubectl exec` | **E5** operator break-glass only | none |

Further candidates found in the source or the infrastructure context: **E6** SSH to the server and run `herdr` there (the documented tmux-style path, `persistence-remote.mdx:48`; same sshd as E1, no `herdr --remote`, usable as a fallback with zero extra components; it needs a PTY, so the per-key option must be `restrict,pty` and the config must not set `PermitTTY no`, whereas `herdr --remote` itself uses `-T`; the E6 claim holds only with that setting; under the PR #153 sshd_config (PermitTTY no) the E6 fallback is unavailable); **E7** an `ssh_config` `ProxyCommand` that calls `kubectl exec` (rejected: this is the "custom bridge" the owner excludes, FIND-026 path C); an independent SSH bastion pod (rejected, PR #129 option D: it needs an unauthenticated socket proxy or a Kubernetes exec credential); reaching Herdr through the OpenShell gateway (rejected: Herdr is not an OpenShell sandbox, ADR-0002 decision 1; it would need a gateway feature that does not exist).

Cell labels: SRC (Section 2), DEM (existing experiment), DOC, OWNER-CTX, HYP. "n/a" means not applicable.

### 3.1 Simplest

| Criterion | E1 sshd in container | E2 sshd sidecar | E3 Tailscale SSH in pod | E5 kubectl exec | X1 private LB | X4 overlay (operator) | X4 overlay (NodePort on nodes) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| New components | sshd package in the Herdr image; a config file; entrypoint start (HYP: no extra container, volume, image or shim) | E1's items plus a sidecar container and image, init container, shared socket volume, shim; the socket moves (`HERDR_SOCKET_PATH`) so every shell needs the variable (PR #129 section 5.3, PR #132) | `tailscaled` sidecar plus its state Secret, an ACL SSH rule, shim as E2 (DOC; non-root operation HYP) | none new | one `Service` of `type: LoadBalancer` (a LAN load balancer exists, OWNER-CTX) | the operator, a proxy workload, an ACL tag; the operator is not present in the cluster (OWNER-CTX) | one `Service` of `type: NodePort`; nodes are overlay members through a host-level extension (OWNER-CTX; whether the node firewall and datapath serve the port on that interface is HYP) |
| New credentials | host private key (Secret); client public keys (non-secret) | same as E1, host key kept out of the Herdr container | tailnet auth key; no SSH key to manage | a Kubernetes credential per user (excluded) | none | operator OAuth credential and a tailnet identity for the proxy | none |
| External dependency | none | none | the overlay's control plane (SaaS) | none | none (needs the client to reach the private network) | overlay control plane (SaaS) | the overlay already in use (OWNER-CTX) |
| Stock client works | yes (SRC: stock `ssh`, real `herdr` on PATH; HYP until rehearsed) | yes (HYP; needs the shim to pass probes unchanged) | yes (HYP; host-key trust must be wired into `known_hosts` because the client forces strict checking) | no, needs a shim (E7) | yes | yes | yes |
| GitOps optional kustomize component | yes: image build-arg plus a component adding the Service, NetworkPolicy, Secret, ConfigMap (Section 8) | yes, as PR #132, with a larger patch | yes, larger | n/a | overlay patch to the component's Service | overlay patch plus operator install elsewhere | overlay patch |
| No kubectl or Kubernetes credential on the client | yes | yes | yes | **no** | yes | yes | yes |

### 3.2 Secure

| Criterion | E1 sshd in container | E2 sshd sidecar | E3 Tailscale SSH | E5 kubectl exec |
| --- | --- | --- | --- | --- |
| Encrypted transport | SSH (SRC: the only transport) | SSH | SSH over the overlay (DOC) | Kubernetes API TLS (DEM, EXP-003) |
| Pinned host key | owner-generated ed25519 key in a Secret; strict checking is forced by the client (SRC `attach.rs:766, 1220`); client holds the fingerprint in `known_hosts` | same | published by the control plane (DOC); trust must be injected into client `known_hosts` (HYP) | n/a |
| Public-key user authentication | `PasswordAuthentication no`, `AuthenticationMethods publickey`, one account, `restrict` per key (`restrict,pty` if E6 is wanted) (HYP: non-root sshd needs `UsePAM no` and a 0600 key copy, to be rehearsed) | same | **no**: tailnet identity and ACL, not SSH keys (DOC) | RBAC identity |
| Not publicly exposed | depends on X: X1 and X2 on a private range are not public if the owner confirms the pool is private (OWNER-CTX/HYP); X5 is public and excluded | same | overlay only | API server |
| FIND-026 guard (install, stop, update unreachable) | **install:** the real `herdr` is on the account's `PATH`, so no probe fails (HYP, rehearse). **stop:** reasons do not occur: same binary gives equal generation, `detached_server_daemon` is true once #142 lands. A newer client that demands an update triggers the interactive default-No prompt only. **update:** `--handoff` is never passed | **install and stop** as E1, through a shim that must answer every probe (PR #129 section 3); refusing a probe falls into the install path, so the shim never refuses a probe the client sends | as E2, plus a root-versus-non-root question for `tailscaled` (HYP) | none (no `herdr --remote`) |
| FIND-027 guard (no unattended server start) | The bridge shares the container with the server. `sshd` starts after the server answers `status server`, readiness gates the Service endpoint, and (#142) the container exits when the server exits, so `sshd` cannot outlive the server. Requires the Section 2.5 environment contract, else the bridge cannot find the socket and spawns a second server. Residual: a bridge connecting inside a dying container (HYP; negligible) | independent containers: the sidecar can be alive while the Herdr container restarts, so a read-only socket mount, an unwritable home and a shim are needed (HYP: whether `connect()` works on a read-only mount) | as E2 | `kubectl exec ... remote-client-bridge` during a restart can start a second server (FIND-027, DEM at the check-then-use level) |
| Blast radius of a successful login | shell as uid 1000 in the Herdr container: every pane (FIND-025), the home PVC, the `hn-attach` credential file and gateway material mounted there (SRC for FIND-025; PR #129 section 1.2) | **the same**, because the bridge opens panes in the Herdr container; the sidecar's emptiness limits only the sidecar | same, plus a tailnet identity in the Herdr pod | same, with a Kubernetes credential |
| Additional exposure from the endpoint design | a pre-authentication `sshd` flaw lands in the Herdr container with its mounts; the host private key is readable by every pane (uid 1000), allowing a host impersonation by someone who already controls a pane | a pre-authentication flaw lands in a container without credential mounts, but that container must `connect()` to the client socket (a read-only mount does not block `connect()`, HYP), so a compromised sidecar `sshd` most likely yields pane control and thus a shell anyway: the isolation is **partial** (it keeps the credential files and the host key from a direct read, not the panes) | the Tailscale daemon's attack surface in the pod | n/a |

### 3.3 Exposure choices (X)

| Criterion | X1 private LB Service | X2 NodePort | X3 TCP ingress (e.g. through the shared ingress controller) | X4a overlay operator | X4b NodePort on overlay-connected nodes | X5 public tunnel |
| --- | --- | --- | --- | --- | --- | --- |
| New components | none (a LAN load balancer and address pool exist, OWNER-CTX) | none | a new TCP entry point on the shared ingress controller: SSH has no SNI, so it needs a dedicated entry point (HYP) | operator, proxy, ACL (DOC) | none | tunnel daemon, and the client needs a helper (DOC) |
| New credentials | none | none | none | operator OAuth, tailnet identity | none | tunnel credential |
| Reachability for a remote client | the private network only; whether off-LAN clients reach the pool is an owner fact (open question 1) | node addresses on the private network or overlay | as X1 | tailnet members (DOC) | tailnet members, if the datapath serves NodePort on the overlay interface (HYP) | anywhere |
| Not public | yes if the pool is private (OWNER-CTX) | yes if nodes are private | yes if the entry point is internal | yes (DOC) | yes | **no**, needs explicit owner acceptance (REQ-007, AGENTS) |
| Shares a failure domain | no | no | yes: the shared ingress | operator | no | the tunnel |
| Fit | **first choice** where reachable | unneeded where X1 exists | rejected: more invasive than X1 | fallback if X1 and X4b are unreachable | candidate before X4a, needs a one-line rehearsal | excluded unless the owner accepts |

## 4. FIND-026 and FIND-027 guards per candidate (acceptance 3)

Guard table: see Section 3.2 (rows "FIND-026 guard" and "FIND-027 guard") and the blast-radius row, which covers all of E1, E2, E3 and E5. Guards that make a branch unreachable rather than merely unlikely (P):

- **Install unreachable.** `herdr` resolves to the real binary at `/usr/local/bin/herdr` for the login shell and for `/bin/sh -s` (the sshd default `PATH` on the base image includes `/usr/local/bin`, HYP; otherwise `SetEnv PATH=`). The client then never reaches the install prompt (`attach.rs:1331-1345`). As a second barrier, the install writes `~/.local/bin/herdr` under the home directory (HYP: whether it succeeds on the persistent home volume; the base root filesystem is read-only).
- **Stop and update unreachable in normal operation.** #142 makes `detached_server_daemon` true; the bridge binary is the server binary, so the generation matches; `--handoff` is never passed; saved-machine capabilities are not required by `--remote` for an unsaved target (`require_surface_interest` is false unless the target is a saved endpoint, `attach.rs` `run_remote`). The residual is a client from a future generation: an interactive default-No prompt. Control: pin the tested client range in the user guide and re-run the prompt-path test per client version.
- **Why no verb-refusing shim by default.** A shim that refuses `server stop` does not protect against an authenticated user, who already has a shell (Section 5). It helps only against a mistaken "y". It also breaks `hn`'s Herdr pane operations over the same SSH path (`herdr workspace`, `pane`, design of record decision 1 and contract with E). Under ADR-0002 a mistaken stop restarts Herdr and the sandboxes keep running; `hn-attach` reattaches (DEM at N=2, n=1, EXP-009). The shim stays a documented optional hardening: if the owner wants it, it must allow-list the verbs `hn` uses (including `herdr --session <s> remote-api-bridge` and `remote-api-bridge --check`, `attach.rs:2666`, and reading `session.json`, needed by D2/#150 section 8 and the current `hn` session read), and refuse with status 255 only for `server stop`, `server live-handoff`, `update`, `install` (PR #129 section 3).
- **Unattended server start unreachable.** The `sshd` start is ordered after `status server` succeeds; the Service endpoint is gated by readiness; the container exits when the server exits (#142 acceptance); a stopped `sshd` stays visible through readiness (an `sshd` exit makes the pod not ready; it does not restart Herdr). A server that is not running is therefore not a state in which `sshd` is serving (HYP until rehearsed; the stop-first rehearsal is in Section 8).

## 5. Blast radius (all candidates)

A holder of an accepted SSH identity gets: keystroke control of every pane (FIND-025, SRC and DEM), the ability to open a new pane, which is a shell as uid 1000 **in the Herdr container**, with everything that container mounts (home PVC, the `hn-attach` credential file, gateway client material), and therefore the Herdr identity at the OpenShell gateway (role `user`, accepted residual risk, ADR-0002 decision 1, REQ-014 Future). This is the same authority as `kubectl exec` today, moved from Kubernetes RBAC to SSH keys. It is not an attach-only identity. The recommendation does not change this; no candidate does. A single-operator model (DECIDED for the MVP, ADR-0001/ADR-0002) is assumed. Keys are one per operator and device, each with `restrict`, and revocation is by editing the authorized-keys Secret.

## 6. Recommendation (acceptance 4)

**Recommended (P; NOT CHOSEN: owner decided E2 + X1 on 2026-12-12; kept as written):** E1 sshd in the Herdr container, exposed by X1 (a Service of type LoadBalancer on the cluster's existing private load balancer). Where the owner's clients cannot reach that private network, the next-simplest exposure is X4b (NodePort on overlay-connected nodes, no new component), then X4a (operator proxy). The endpoint component is identical under every exposure; only the overlay patch differs.

**Simplest meeting the security criteria.** E1 needs the fewest new components (no container, image, volume, socket move or shim) and no new external dependency or SaaS credential, and the existing private load balancer adds none. It meets every security criterion in Scope: SSH encryption, a pinned host key, public-key authentication, no public exposure (given a private pool), the FIND-026 and FIND-027 guards above, and a stated blast radius that is the same as every alternative.

**What is lost against the next-simplest (E2, the sshd sidecar):**
- The sshd attack surface sits in the Herdr uid and process tree, beside the credential mounts. A pre-authentication `sshd` flaw reaches them directly. The sidecar's isolation is only partial (it must also reach the client socket, so a compromised sidecar likely yields pane control and a shell, Section 3.2). Mitigation: pinned Debian `openssh-server` from the image's snapshot, key-only, `MaxAuthTries`, source ranges, `LogLevel VERBOSE`.
- The host private key and the authorized-keys file are readable by every pane (same uid), and a pane can kill `sshd` (same uid; see the launch design in Section 8). It enables impersonating the server to a client that trusts that key, and needs a position on the network path and control of a pane, which already equals the operator's authority.
- No independent restart domain: an `sshd` crash is visible (readiness) but is not auto-restarted without restarting the pod.
- The Herdr image gains `sshd` (the EXP-003 baseline had none).

**Tie rule.** E1 and E2 are not tied. E1 has fewer components. If the owner weighs the sidecar's partial pre-authentication isolation above the extra container, volume and `HERDR_SOCKET_PATH` move, E2 is the runner-up and is a drop-in: the optional component directory and its inputs (Section 8) are the same. E3 (Tailscale SSH) ranks below E2: the same component count, plus an external dependency and credential, and it drops public-key authentication (HYP).

**Not recommended:** E5 as the user path (excluded by REQ-007); X3 and X5.

**Conditions that change the recommendation** (these are the owner's facts, open questions 1 and 2): if clients cannot reach the private load balancer pool and no overlay path works, X4a is the simplest remaining; if the owner will not accept `sshd` in the Herdr image, E2.

**Coordination with #141.** Historical (written assuming option A; D2 was decided as option B on 2026-12-12).  Assumed MVP-D2 default option A (`hn` on the client workstation under the operator OIDC identity). Nothing here argues against it; it makes the SSH path do two jobs (the `herdr --remote` bridge and `hn`'s Herdr CLI calls), which favours a stock-shell `sshd` over a verb-limited shim. If D2 chooses an in-Herdr trigger or provisioner, no transport change follows.

**What the `sshd` account must allow** (stock shell, no `ForceCommand`, no `Subsystem`): `herdr status client|server --json`, `herdr remote-client-bridge`, `herdr --session <s> remote-api-bridge [--check]`, the `herdr` CLI verbs `hn` uses for pane operations, and reading `session.json` (for example `cat`) from the server's state directory.

## 7. Gateway reach for `hn` and the client prerequisites (acceptance 6)

**Path:** separate from the SSH transport. `hn` talks to the OpenShell gateway over HTTPS with OIDC (ADR-0002; design of record section 3), directly from the client under the operator's identity (as assumed when this was evaluated, option A; superseded: the owner chose option B on 2026-12-12 (ADR-0003 being drafted, not accepted), so whether `hn` runs on the client or in-pod, and what it needs over SSH, is owned by ADR-0003's design). The SSH transport does not carry gateway traffic. Whether the gateway is reachable from the client without any `kubectl` depends on the gateway's own exposure (an internal HTTPS ingress exists, OWNER-CTX; EXP-008 reached it through operator-run paths, not a client-ready one). The same private-network reach is needed for both, so the transport adds no new reach requirement beyond what `hn` already needs when X1 is used. That is the main "existing infrastructure" argument for X1.

**Client needs, for `herdr --remote`:** OpenSSH client; an SSH private key whose public half the owner added to the authorized-keys Secret; the host-key fingerprint, provided out of band and written to `known_hosts` (the client forces strict checking); the Herdr client at a tested version (0.9.4 and 0.9.5 were DEM-attached to a 0.9.5 server over `kubectl exec`; re-test with the SSH path); a route to the exposure address; an `ssh_config` alias or `ssh://user@host:port` target. No tailnet membership is needed unless the owner selects X4.

**Client needs, for `hn`:** As evaluated under option A (superseded by D2 option B; see the ADR-0003 proposal):  `hn` (installed with `uv`, design of record), the OpenShell CLI at the pinned version, an OIDC login to the gateway, a route to the gateway endpoint, and `herdr.access = remote` with the SSH target (so pane registration runs `ssh <target> herdr ...`). No `kubectl` and no Kubernetes credential. Before #25, the documented operator-only `kubectl exec` fallback remains.

## 8. Transport-agnostic boundary for #123 (acceptance 7)

**Base manifests carry no transport.** The Herdr StatefulSet, its headless Service (no port), NetworkPolicy and ServiceAccount contain no `sshd`, no SSH port, no socket-path override, no Service of type LoadBalancer or NodePort, no overlay annotation and no SSH Secret. (The base of PR #132 is already shaped this way: its headless Service exposes no port.)

**Optional component directory:** `deploy/components/remote-access/` (kustomize `Component`), the path PR #132 and the design of record already name; it is renamed or re-filled to the chosen endpoint after the owner decides. Overlays that want remote access list it under `components:`; overlays that do not, omit it.

**Inputs, by kind:**
- *Overlay values (no defaults in the component):* the exposure (`Service.spec.type` and its annotations or pool selection, for X1/X2/X4), source ranges, the NetworkPolicy peer selectors, the image digest (a build argument pins `sshd`; a separate image only for E2).
- *Owner-supplied secrets (SealedSecrets or placeholders, never committed in plaintext):* the `sshd` host private key; the authorized public keys (non-secret, may be a ConfigMap).
- *Component-owned (fixed, tested):* the `sshd` configuration, the listener port (2222), the readiness addition, `DisableForwarding yes`, key-only authentication, one account.

**Image and entrypoint (E1).** The Herdr image always carries `openssh-server` (one image digest, no second image). `sshd` starts only if the component sets an enabling variable (for example `HERDR_SSHD=1`, validated like the other entrypoint variables) and mounts the config and keys; the base sets nothing, so the base pod starts no `sshd` and exposes no port. Adding `sshd` changes the shared image digest in the image lock for every overlay (one pod replacement). E2 would need a second image digest instead.

**Offline check for #123** (policy test, no cluster):
1. Render `deploy/base` and each overlay without the component. Assert: no `HERDR_SSHD` variable, no port 2222 or 22, no `HERDR_SOCKET_PATH`, no Service other than the headless one, no `LoadBalancer`/`NodePort`/`Ingress`, no `tailscale.com/*` annotation, no SSH Secret or ConfigMap, and `automountServiceAccountToken` false.
2. Render the overlay with the component. Assert the expected objects exactly: the SSH Service (type from the overlay patch), one additive NetworkPolicy allow (TCP 2222 from the overlay-named peers), the authorized-keys and `sshd_config` ConfigMaps, the host-key SealedSecret or placeholder, and the patched StatefulSet (enabling variable, config and key mounts, port 2222, readiness addition). Assert no service-account token, port 2222 only, no public Service type without an explicit overlay value, and a clean secret scan of the rendered output.
3. The release gate that fails on placeholder digests applies to both overlays (as in PR #132).

Rehearsals (offline, local container, no cluster): the prompt-path test with the stock 0.9.5 client; **a bridge started through `sshd` finds the live server socket and no second server process or socket appears (Section 2.5)**; a stop-first test (no second server, no state created anywhere); `sshd -t` and negative authentication tests with throw-away keys; the `sshd` ordering and exit behaviour under tini. Live validation stays in #25 under separate owner authorization.

## 9. Owner decision (recorded) and follow-ups

**Decision MVP-D1 (owner):** Historical request (answered 2026-12-12: E2 + X1). Adopt the recommendation (E1 plus X1), choose E2, E3 or an exposure from Section 3, or give another instruction. The owner records it on #140. Follow-ups: design of record decision 7 and the REQ-007 text are done in this PR; the roadmap is updated by PR #149; #25 and the remote-access component of #123 follow; PR #129's document is historical. Design-of-record decision 1 (`hn` placement) and the Stage-1 text in `mvp-platform.md` are left for the ADR-0003 follow-up.

**Open questions that need the owner (facts, not agent-resolvable):**
1. **Answered (owner, 2026-12-12): clients are LAN-only** and reach the private load-balancer pool. (Original question: do the owner's remote clients (the places `herdr --remote` and `hn` will run) reach the private load balancer pool and the gateway endpoint today, and over which existing path (LAN only, or an already-operated overlay or VPN route)?)
2. **Answered by the decision: E2** (sidecar chosen). (Original question: does the owner accept `sshd` in the Herdr image and a host key readable by panes (the E1 trade), or prefer the sidecar's isolation?)
3. **Answered (owner, 2026-12-12): the pool is private by construction** (no public routing). (Original question: is the pool private?)
4. Key custody: the owner holds the host and operator keys; agents never see them.

**How `sshd` is started (constraint; the final design is an open item for #142 and #25).** The entrypoint ends in `exec env -i ... herdr server`, and #142 makes the server a session leader. `sshd` must be launched **before** that `exec` by a process that is not the server and not inside a pane's session: the entrypoint starts, with `setsid`, a small background loop that waits for `herdr status server` to succeed and then runs `sshd -D`, so `sshd` is reparented to `tini` and is not a descendant of the server or of any pane. Environment: the Section 2.5 contract (its own `HOME`/`XDG_CONFIG_HOME`; no secret values in variables; the host key and authorized keys come from files), and sessions get theirs through `SetEnv`. Constraint for #142: its `setsid` change must not put the `sshd` loop in the server's session. A pane can still signal `sshd` (same uid); that is an accepted E1 loss. HYP until rehearsed.

**Dependencies and conflicts to watch:** E1 changes `platform/images/herdr/entrypoint.sh` (start `sshd` detached after the server is ready, keep `exec herdr server` last) and the image build; #142 changes the same entrypoint (session leader, container exit). Land #142 first or coordinate.

## 10. Not verified

Not run: the local `herdr --remote` probe sequence against a container `sshd`, non-root `sshd` behaviour (`UsePAM no`, key modes, `HOME`), `sshd` default `PATH` on the base image, `command -v herdr` under the account shell, the NodePort-on-overlay datapath, and everything about the owner's network reach (OWNER-CTX). Tailscale facts are DOC-level and unpinned. No version of Tailscale, OpenSSH or the operator is pinned here; pin before any manifest is written.

## 11. Sources

- Herdr `v0.9.5` `2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01` and preview `47171967debcccb0d1997e645df6247261b3cbaa` (public repository `herdrdev/herdr`).
- [EXP-003](../experiments/03-remote-access.md) FIND-023 to FIND-027, FIND-031, FIND-034; [requirements](../requirements.md) REQ-007, REQ-015, REQ-021; [roadmap](../roadmap.md) R0, R3, MVP-D1; [ADR-0002](../decisions/ADR-0002-openshell-owned-execution.md).
- Input, not decision: PR #129 research (superseded by this record); PR #132 (component and image); PR #130 (design of record decision 7).
