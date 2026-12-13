# Remote access runbook (#25, MVP-D1)

Native `herdr --remote` over the sshd sidecar (`deploy/components/remote-access/`, overlay `deploy/overlays/prod-remote`), exposed by a
`Service` of type `LoadBalancer` on the cluster's existing private load-balancer pool. Decision record: `docs/design/mvp-d1-remote-transport.md`
(PR #151). Requirements: REQ-007 (no public exposure), REQ-021 (environment-specific values are overlay inputs).

**Every step marked (live) needs an owner authorization record for that scope and run. Nothing here is authorized by this document.**
An SSH identity that can run the bridge is equivalent to a shell in the Herdr container (single trusted operator, MVP).

## What the component enforces (offline-tested, `tests/policy/test_remote_access_lb.py`)

- Service `herdr-ssh`: `LoadBalancer`, port 2222 only, `externalTrafficPolicy: Local` (keeps the client source address so the source
  restriction is meaningful; with `Cluster` the address is SNATed to a node), `loadBalancerSourceRanges` = the owner's LAN CIDRs. The
  pool is chosen by an annotation that is an overlay input. No `loadBalancerIP`, no `nodePort`, no Ingress, no Tailscale annotation.
- NetworkPolicy `herdr-remote-access-ingress`: TCP/2222 from the same CIDRs only (`ipBlock`, no selectors); the base default-deny stays.
- sshd: key-only (`AuthenticationMethods publickey`, no password, no keyboard-interactive), `MaxAuthTries 3`, one ed25519 host key from the
  sealed Secret, `authorized_keys` from the same Secret, `AllowUsers herdr` (login shell `/bin/sh`), `PermitTTY no`, `DisableForwarding yes`
  (TCP, agent, X11, stream-local, tunnel), no `Subsystem`, no `ForceCommand`.
- Login environment (decision record 2.5): `SetEnv PATH=/opt/herdr-shim:...`, `HOME`/`XDG_CONFIG_HOME` unwritable, `HERDR_SOCKET_PATH` equal to
  the server container's value. The bridge resolves the socket from `HERDR_SOCKET_PATH` first, and the sidecar mounts the socket read-only,
  so it never starts a second server.
- The "shim as forced command" requirement is met as the **only `herdr` on PATH**: a `ForceCommand` is not workable because the stock client
  probes through the login shell (`command -v herdr`, `/bin/sh -s`) and a refused probe falls into the install path
  (`docs/research/remote-access-options.md` section 3). The shim matches argv only, allows `status client|server --json` and
  `remote-client-bridge [--idle-timeout-v1]`, and refuses everything else with exit 255. Whether client-side `hn` pane verbs must also pass is
  an open item for #141 / ADR-0003 (not accepted); the allowlist is unchanged.

## Owner steps (offline preparation, in an owner-controlled checkout)

1. Fill the overlay inputs in `deploy/overlays/prod-remote/kustomization.yaml` (never commit real values to this public repository; use an
   owner-held overlay): the LAN source CIDRs (Service `loadBalancerSourceRanges` and the NetworkPolicy `from` list, kept equal), the
   pool-selection annotation key and pool name of your load balancer implementation, and the published `herdr-sshd` image digest
   (`deploy/images.lock.yaml`). Confirm the pool is private by construction (not routed publicly).
2. Generate an ed25519 host key and your client public keys yourself, on your own machine. Agents never see key material:
   `ssh-keygen -t ed25519 -N '' -f herdr-host-key` and one `restrict ssh-ed25519 AAAA... device` line per operator device.
3. Before sealing, verify that every `authorized_keys` line starts with `restrict` (`grep -vc '^restrict ' authorized_keys` must print 0) and
   that it holds only public keys. Then seal them into `deploy/components/remote-access/sealedsecret-ssh.yaml` (`ssh_host_ed25519_key`, `authorized_keys`; exactly these two
   keys) with your cluster's sealing key. Record the host key fingerprint (`ssh-keygen -lf herdr-host-key.pub`) and delete the plaintext.
4. Review and check the render of YOUR overlay (the repository overlay only holds placeholders). Keep the owner overlay in a directory of
   your checkout that is not committed and run the policy suite against it:
   `HN_OVERLAY_DIR=<your-overlay-dir> HN_REQUIRE_FILLED=1 uv run pytest -q tests/policy/test_remote_access_lb.py tests/policy/test_deploy_remote_access.py`.
   It renders your overlay with the same helper and fails on empty `loadBalancerSourceRanges` (allow-all in Kubernetes), a source range that
   is not private or is wider than /16, a missing or placeholder pool annotation, a NetworkPolicy that differs from the Service ranges, and any
   remaining `REPLACE-` marker. Also read the render once (`kubectl kustomize <your-overlay-dir>`).
5. Point the Argo CD Application at `deploy/overlays/prod-remote` in an owner-authored commit. (live; needs owner authorization: replaces the Herdr pod)

## Client prerequisites

- Use the default Herdr session: the 0.9.5 client sends `--session <name>` for a named session and the shim refuses it (known gap, #141).
- OpenSSH client and the private key matching a sealed public key; a Herdr client at the tested version (0.9.5, equal to the server's).
- Reach to the pool address from an allowed LAN range (off-LAN clients are out of scope for MVP-D1).
- Pin the host key before first use: add the sealed host key's public half to `known_hosts` for the pool address and port 2222
  (`[<address>]:2222 ssh-ed25519 AAAA...`). Herdr forces `StrictHostKeyChecking=yes`, so an unpinned or changed key fails closed.
  Never accept a key on first connect.

## Live checks owned by #25 (all (live); each needs an owner authorization record)

1. Authorized attach: `herdr --remote <user>@<address>:2222` from an allowed LAN client attaches to the running server; `herdr` panes list.
2. Unauthorized rejected: a key not in `authorized_keys` and a client from a non-allowed address are refused (connection or auth failure);
   a password attempt is not offered. Confirm from the pod that the NetworkPolicy saw the client source address (needs `externalTrafficPolicy: Local`
   preserved through the pool; if the CNI cannot evaluate the `ipBlock` against it, record that as a finding, do not widen the range).
3. Disconnect and reconnect keeps panes and agents: kill the client, reattach, panes and running agent processes are unchanged.
4. No install, stop or update branch reachable: the client never prints an install or `server stop` prompt; a refused shim verb exits 255 and the
   client reports a connection error. No second `herdr server` process or socket appears in the Herdr container after attach (environment contract).
5. No `detached_server_daemon` prompt: depends on #142 (server as session leader). Until it lands, the stock client shows a default-No restart
   prompt on each attach; answer No.
6. No public exposure: the Service address is in the private pool and unreachable from outside the LAN (owner-run probe).

Record the results with the authorization record and fingerprint; a failed check is a valid result and blocks use of the transport.
