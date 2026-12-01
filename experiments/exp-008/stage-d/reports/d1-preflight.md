# EXP-008 Stage D: D-5 publication package and non-mutating D1 preflight

Agent-generated, 2026-11-30. **Not approved; nothing here authorizes publication or D1.** Tracking: issue #39. Companion to
[d1-setup.md](d1-setup.md) §6 (security closeout) and [kata-compat.md](kata-compat.md) (runtime gate).

The agent pushed no image and performed no registry login. **D-5 update (2026-11-30):** the owner published the three images
from the owner terminal (issue #39), and the agent verified them anonymously and read-only (§2.4a). The authoritative registry digests
are in [VERSIONS.md §2b](../VERSIONS.md). No pod, Secret, policy or sandbox was created, and no credential was read.
Labels: **OBS** = observed by the agent (local or read-only cluster); **SRC** = OpenShell v0.1.9 source; **INF** = inference.
Hostnames, addresses and the kube-system UID are written as placeholders.

## 1. Summary

| Area | Status |
|---|---|
| D-5 images | **Published by the owner 2026-11-30; registry digests, config, layers and `hn-attach` content VERIFIED** (§2.4a, VERSIONS.md §2b). Cluster no-impact check pending (§2.5) |
| P2 local round trip with the D1 `hn-attach` | **PASS 67/0/0** after a narrow harness fix (§2.6a) |
| Gateway metadata + CA delivery to the Herdr pod | **RESOLVED offline (follow-up PR, §3.1a)**; owner inputs pending (§8) |
| Cluster identity, scratch namespace, gateway Service | PASS (§3.2) |
| NetworkPolicies (DNS, gateway) | PASS as rendered. Network-only RUN `1201-0836` (2026-12-01): default-deny and gateway reachability **observed PASS**, cleaned up; the IdP resolved pod-side to **two** addresses no single allowed CIDR covers, so `idp` was not run (§3.3b). Multi-address `IDP_CIDRS` support: **offline, pending owner review** (§3.3b). IdP path still **PENDING** a fresh network-only RUN |
| Credential Secret procedure | Prepared (§4); app password expires 2026-12-04 |
| Audit capture (stdout OCSF) | Prepared; the positive control is captured in-run (§5) |
| Cleanup | PASS (design) (§6) |
| Kata | Not BLOCKED; early-stop gate implemented in `create` (§3.4); PENDING D1 items (kata-compat.md §5) |

## 2. D-5 image publication package (authorized and executed by the owner 2026-11-30; verified §2.4a)

§2.1-§2.3 are kept as the pre-publication record. For D1, use only the registry digests in §2.4a / VERSIONS.md §2b. The local
manifest digests below are not pullable.

### 2.1 Destination and tags

Registry repository: `ghcr.io/jlaska/herdrnetes-herdr`. This is the existing package, already **public** (anonymous
`skopeo list-tags` works, OBS). Existing tags: `exp002-h095-c311`, `exp002-h094-c311`, `exp002-h080-c311`, `exp002-h095-c325`. No `latest`,
no `exp008d-*` (OBS, 2026-11-30). Owner decision: the pushed images become public. They contain no credential (reports/security.md,
image.md). The alternative, a new private package, would need a pull secret and is not recommended.

| Variant | Proposed tag | Local manifest digest | Local image id (config digest) |
|---|---|---|---|
| H_A (Herdr 0.9.4) | `exp008d-h094-hn283-r2` | `sha256:a65506ba87a81c5114a8a77c658daba7f23902315f9b5c021f6de576015b60a3` | `a9832adeda9095390e8b338ba2514a2ffa2b390842a8aca51e4187476d226b79` |
| H_B (0.9.5) | `exp008d-h095-hn283-r2` | `sha256:a54508637e1e5d5efd01075771063acf06ccb4daf52715056e2146fed0ef63ae` | `e7a844eff3cfc3dc012b7b4e0e63674de3bb44117642185327c098d8abe01791` |
| H_B2 (0.9.5, digest-only control) | `exp008d-h095-hn283-ctl-r2` | `sha256:13203f5aed0a97f054dc8ab83741efa0867ec3127575bb2d124cc82eda47e81b` | `7f11b6d1f815ec92db7f0b76c2994483a69caed2ad65f83dfc4a8260e434be1a` |

Tags are human labels only; every consumer pins `name@sha256:`.

### 2.2 Local identity and provenance (OBS)

- `localhost/exp008d-herdr:{hA,hB,hB2}-{r1,r2}` present; r1 = r2 image ids, matching VERSIONS.md §2a; 13 layers each.
- Labels: `io.herdrnetes.herdr.version` 0.9.4 / 0.9.5 / 0.9.5; `io.herdrnetes.openshell.version` 0.1.9;
  `io.herdrnetes.exp008d.digest-control` `none` / `none` / `control-b2`; `org.opencontainers.image.source` = this repository.
- **`hn-attach` in each image** (`podman run --rm --network=none --entrypoint sha256sum <img> /usr/local/bin/hn-attach`):
  `b4ecc6afd3aec93c07398fa0d39c71b97083582406a2ec2936c307bf1a8a4bd1` for all three, equal to `image/hn-attach` at this head.
- H_B and H_B2 layer lists are identical (the digest-only control relationship holds locally).
- Herdr binaries extracted from hA-r2 / hB-r2 match the pinned sha256 values (`493304fb…5b23`, `14d9e8bc…929d`).
- No rebuild is needed for Kata: the Herdr image is not the sandbox runtime, and no Herdr input depends on it.

### 2.3 Owner push procedure (owner terminal, no agent active)

```sh
unset HISTFILE SSH_AUTH_SOCK
# A PAT limited to write:packages, short-lived, from your password manager on stdin, never argv:
<password-manager-command> | podman login ghcr.io --username <owner> --password-stdin
R=ghcr.io/jlaska/herdrnetes-herdr; D=$(mktemp -d)
skopeo list-tags --no-creds docker://$R          # re-check: no exp008d-* tag exists yet
podman push --format oci --digestfile "$D/hA"  a9832adeda90 "docker://$R:exp008d-h094-hn283-r2"
podman push --format oci --digestfile "$D/hB"  e7a844eff3cf "docker://$R:exp008d-h095-hn283-r2"
podman push --format oci --digestfile "$D/hB2" 7f11b6d1f815 "docker://$R:exp008d-h095-hn283-ctl-r2"
podman logout ghcr.io
cat "$D/hA" "$D/hB" "$D/hB2"                       # the published manifest digests
```

Do not pass `--compression-format` or `--force-compression`; recompression would change layer digests and could break the
layer-identity check. INF: the registry digest may still differ from the local manifest digest. **The registry digest is
authoritative.** Revoke the PAT afterwards.

### 2.4 Registry-side verification (anonymous, read-only; the agent may run these after the push)

```sh
for t in exp008d-h094-hn283-r2 exp008d-h095-hn283-r2 exp008d-h095-hn283-ctl-r2; do
  skopeo inspect --no-creds --raw docker://$R:$t | sha256sum           # equals the digestfile value
done
skopeo inspect --no-creds --raw docker://$R@<HB>  | jq -r '.layers[].digest' > l1
skopeo inspect --no-creds --raw docker://$R@<HB2> | jq -r '.layers[].digest' > l2
cmp l1 l2 && wc -l < l1                                                # 13 identical layers
skopeo inspect --no-creds --config docker://$R@<d> | sha256sum         # equals the local image id
podman run --rm --network=none --entrypoint sha256sum $R@<d> /usr/local/bin/hn-attach   # b4ecc6af…
skopeo inspect --no-creds --raw docker://$R:exp002-h095-c311 | sha256sum                 # unchanged
```

H_A versus H_B: 11 shared layers; layers 3 and 13 differ.

### 2.4a Registry-side verification results (OBS, 2026-11-30; anonymous, read-only)

The owner pushed the images on 2026-11-30 and reported the `--digestfile` values on issue #39. The agent then checked them with
`skopeo` 1.22.3 using `--no-creds`/`--src-no-creds`, with no login and no credential. Details are in VERSIONS.md §2b.

| Check | H_A `exp008d-h094-hn283-r2` | H_B `exp008d-h095-hn283-r2` | H_B2 `exp008d-h095-hn283-ctl-r2` |
|---|---|---|---|
| Raw manifest sha256 (tag and `@digest`) = owner-reported | **PASS** `sha256:10f5f46b…0e51` | **PASS** `sha256:86a908aa…85a6` | **PASS** `sha256:6fe2af92…66c3` |
| Config digest = local image id | **PASS** `a9832ade…6b79` | **PASS** `e7a844ef…1791` | **PASS** `7f11b6d1…be1a` |
| 13 diff-ids = local; blob and decompressed-layer hashes | **PASS** | **PASS** | **PASS** |
| `hn-attach` sha256 `b4ecc6af…4bd1` (extracted from the published layer, not executed) | **PASS** | **PASS** | **PASS** |
| `herdr` binary sha256 (layer 3) | **PASS** `493304fb…` (0.9.4) | **PASS** `14d9e8bc…` (0.9.5) | = H_B (identical layers) |

- **H_B / H_B2:** 13 identical compressed layer digests and 13 identical diff-ids. They differ only in the `digest-control` label
  (and its build-arg text in the history), giving distinct config and manifest digests: **PASS**.
- **H_A / H_B:** 11 shared layers; layers 3 and 13 differ: **PASS**.
- **EXP-002 tags:** all four resolve to the digests recorded in `experiments/exp-002/evidence/images/*.digest`: **UNCHANGED**.
- **Why the registry digest differs from the local manifest digest:** the local manifests reference uncompressed `tar` layers. The push
  gzip-compressed them. Config and diff-ids are identical, so this is the expected INF from §2.3, not a discrepancy.
- **Not verified here:** `podman run` of the published images was not used. Image content was verified by hashing files extracted from
  the published blobs, and in-image execution remains as observed locally on the identical layers (§2.2) and in D1. The §2.5 cluster
  no-impact check was not run (no cluster access in this checkpoint).

### 2.5 Recording and D1 references

**Done (this PR):** VERSIONS.md §2b records the registry digests, the push date and the verification output. `d1/PROTOCOL.md` §2 item 2
now gives the exact `IMG_HA`, `IMG_HB`, `IMG_HB2` values. The owner sets them in the D1 environment or `$HX/site-d1.env`. The
`d1/lib.sh` defaults stay as all-zero placeholders that live mode refuses, so an unset variable cannot fall through to any image;
`HERDR_IMAGE`/`P3_IMAGE` follow from them via `k8s/render.sh`. `k8s/sandbox-counter.env` (`COUNTER_IMG`, herdrnetes-exec) is
unrelated and unchanged. No-impact check: no cluster workload references an `exp008d-*` tag
(`kubectl get pods -A -o jsonpath='{..image}' | tr ' ' '\n' | grep -c exp008d` → 0), and existing workloads pin `exp002` digests.

### 2.6 P2 local behavioural round trip

The committed P2 evidence (`local/evidence/1128-230946/`) and the archived re-run (`1129-085920`, 08:59) both **predate** the
workspace-targeting `hn-attach` (`01840f7`, 2026-11-29 11:40). P2 had not been run with the D1 `hn-attach` (`b4ecc6af…`). It was
re-run offline on 2026-11-30 with Herdr binaries extracted from the local H_A/H_B images (sha256 verified), the current `hn-attach`
and the stub `openshell`.

**§2.6a P2 re-run results (OBS, 2026-11-30).**

- First attempt: `PASS 5 / FAIL 24`. Every attach failed with `hn-attach: event=refuse reason=workspace rc=2`. The corrected `hn-attach`
  failed closed as designed, because `local/run.sh` still supplied no credential file and so no `OPENSHELL_WORKSPACE`. This harness
  gap is in PR #56's own scope. The failed evidence is kept out of the repository (`local/evidence-archive-uncommitted/1130-113903-prefix-noworkspace`).
- Fix (`local/run.sh`): each run writes a credential file containing only `OPENSHELL_WORKSPACE=exp008d` (no secret, no gateway, so no
  login), and a new check asserts that every stub `openshell` call carries `--workspace exp008d`.
- Re-run: **`PASS 67 / FAIL 0 / SKIP 0`**, evidence `local/evidence/1130-114605/`. Cross-version records: 0.9.4→0.9.5 and
  0.9.5→0.9.4 both show schema written 3 and loaded 3, resume typed and reattached, and `session-backups` 0 → 0.
- Command: `HN_P2_DL=<dir with herdr-0.9.4/0.9.5 extracted from hA-r2/hB-r2> KUBECONFIG=/dev/null local/run.sh --versions "0.9.5 0.9.4"`.

What P2 does **not** cover, and why that is acceptable: P2 runs the binaries on the host, not inside the images. In-image behaviour
(no git, no python3) is exercised by D1's `t5a`/`t6`/`t5b` under the real kubelet; the D-5 matrix keeps those cells `[D1]`.

## 3. Kubernetes and network preflight

### 3.1 BLOCKED: the Herdr pod receives neither gateway metadata nor the gateway CA

`hn-attach` performs OIDC bootstrap from read-only metadata at
`$OPENSHELL_SYSTEM_GATEWAY_DIR/gateways/<gateway>/metadata.json` (issuer, client ID, audience, scopes including `groups`), and the CLI
trusts the gateway's server certificate through `gateways/<gateway>/mtls/ca.crt` or native roots (SRC `openshell-cli/src/tls.rs:106`).
The gateway server certificate comes from a private CA (`openshell-server-tls`; no cert-manager Certificate, OBS).

`k8s/herdr-statefulset.yaml.tmpl` mounts only the credential Secret (key `env`) at `/var/run/hn-attach/credential`, and the image bakes in
neither file. PROTOCOL §2 item 12 has the Secret name an `OPENSHELL_SYSTEM_GATEWAY_DIR`, but nothing backs that path. As rendered,
the first `gateway login` in the pod would fail (exit 13, credential-refusal STOP).

**No client certificate is needed.** SRC `openshell-server/src/cli.rs:539-543`: the gateway sets `require_client_auth: false` because
sandboxes authenticate with bearer tokens; client certificates are optional and only promoted under an explicit mTLS policy. The
`openshell-client-tls` Secret must **not** be used for Herdr.

Proposed fix (separate reviewed PR, not PR #56): a non-secret ConfigMap with keys `metadata.json` and `ca.crt`, mounted read-only
with `items` paths `gateways/<gateway>/metadata.json` and `gateways/<gateway>/mtls/ca.crt` under a fixed
`OPENSHELL_SYSTEM_GATEWAY_DIR`, plus `HN_ATTACH_MTLS_DIR` pointing at the `mtls` directory (already supported by `hn-attach:139-140`
and the entrypoint allowlist), applied by the `apply`/`herdr` steps, with offline tests. The CA certificate and metadata are not
secret, but they carry internal names: they come from the owner's `$HX` at run time and are never committed.

### 3.1a Resolution (follow-up PR to #56; offline only, not exercised against a cluster)

- **Inputs.** The owner places `metadata.json`, `ca.crt` and the public `server.crt` in `$HX/d1-gateway/` (§8). Nothing from them is committed.
- **Validation** (`k8s/gateway-config.py`, run by `render.sh` at `pre`). Refuses: any other file in the directory (e.g. `tls.key`,
  `oidc_token.json`); symlinks, world-writable, empty or > 64 KiB files; any `PRIVATE KEY`, `client_secret`, `access_token`, `refresh_token`,
  `OPENSHELL_OIDC_CLIENT_SECRET` or JWT-shaped text in any file; metadata that is not a JSON object with exactly the v0.1.9 `GatewayMetadata`
  fields `name`, `gateway_endpoint`, `is_remote`, `gateway_port`, `auth_mode`, `oidc_issuer`, `oidc_client_id`, `oidc_audience`, `oidc_scopes`
  (an unknown field is refused, so no remote/SSH, edge or VM field and no credential-shaped key can ride along); `name` ≠ `POD_GATEWAY_NAME`;
  `gateway_endpoint` ≠ `https://<GATEWAY_SVC_DNS>:8080` (the in-cluster Service, never loopback); `auth_mode` ≠ `oidc`; issuer, client id or
  audience ≠ the owner's expected values; an issuer that is not a plain https URL; scopes without `groups`; a CA file with anything but
  CERTIFICATE blocks, or a certificate that does not parse, does not re-encode to exactly its own DER (bytes hidden after the certificate),
  is not `CA:TRUE` or is expired (the ConfigMap carries the canonical re-encoded PEM, and that is what is hashed); a BOM, NUL byte or duplicate
  JSON key; a group-writable file or one not owned by the invoking user (inputs are opened `O_NOFOLLOW` and read bounded); an issuer on a port
  other than 443 or with an IP-literal host; in live mode, a missing `server.crt`, one not signed
  by `ca.crt` for `sslserver`, expired, or not covering `GATEWAY_SVC_DNS`. Reasons are printed as codes; file content is never echoed.
- **Packaging.** An immutable ConfigMap `exp008d-gateway-config` in `herdrnetes-exp008d-<RUN>` with keys `metadata.json` and `ca.crt` only
  (`server.crt` is never packaged), rendered as JSON-encoded strings so no content can alter the document structure. `apply` creates it; the
  KW apply guard refuses any other ConfigMap name, extra keys, `binaryData`, a mutable ConfigMap, a private-key marker, a pod mounting another
  ConfigMap or other keys, and an empty manifest.
- **Mounts.** Herdr StatefulSet and P3 pod: `configMap` volume, `optional: false`, `defaultMode 0444`, `readOnly: true`, at `/etc/openshell-d1`,
  items `gateways/<gw>/metadata.json` and `gateways/<gw>/mtls/ca.crt`; env `OPENSHELL_SYSTEM_GATEWAY_DIR=/etc/openshell-d1` and
  `HN_ATTACH_MTLS_DIR=/etc/openshell-d1/gateways/<gw>/mtls`. The existing entrypoint allowlist passes both to the Herdr server env, and the
  unchanged `hn-attach` symlinks the CA directory into its tmpfs XDG config (new offline hn-attach scenario `d1bootstrap`, with a kubelet-style
  `..data` layout). Issuer, audience, client id and `groups` come only from the metadata; the identity is only the Secret's service-account
  client secret (`hn-attach` still strips `OPENSHELL_GATEWAY_INSECURE`, `OPENSHELL_GATEWAY_ENDPOINT` and every `OPENSHELL_TLS_*`).
  `openshell-client-tls` is not referenced anywhere (test-asserted).
- **In-pod check** (`herdr` step, fixed script `gwcfg`, booleans and public-file hashes only): the mounted `metadata.json` and `ca.crt` have the
  validated sha256 and are not writable; the registry root holds only `gateways`, which holds exactly one gateway, whose `mtls/` holds only
  `ca.crt` (no `tls.crt`/`tls.key`, no `active_gateway`); both env paths match; the credential file has exactly one `OPENSHELL_GATEWAY` equal
  to `POD_GATEWAY_NAME`, no `OPENSHELL_SYSTEM_GATEWAY_DIR` other than `/etc/openshell-d1`, and no key outside the hn-attach allowlist. Any
  failure STOPs before `create`.
- **When each property is verified (three distinct stages; only stage 3 is a gateway connection):**
  1. *Offline validation* (`pre`, workstation, `k8s/gateway-config.py`): the owner's public `server.crt` chains to the supplied `ca.crt`
     for `sslserver` and covers `GATEWAY_SVC_DNS`; the metadata names that endpoint, the expected issuer, client id and audience, and `groups`.
     This predicts that TLS hostname verification *should* pass. It is not a connection.
  2. *In-pod preflight* (`herdr`, fixed scripts `credperm`, `credws`, `gwcfg`): kubelet projected exactly the validated `metadata.json` and
     `ca.crt` at the expected read-only paths, the env points at them, and the credential file selects the same gateway and workspace. These are
     **file checks only**. The Herdr pod starting and these checks passing do **not** show TLS connectivity, that the CLI accepts the metadata,
     or OIDC authentication; no `openshell` command runs in the pod during `herdr`.
  3. *Live TLS and OIDC* (first `hn-attach` execution): the first `gateway login` (IdP TLS, discovery and the client-credentials token for the
     service account) and the first `sandbox get` / `sandbox connect` to the gateway with the mounted CA happen when `hn-attach` first runs in a
     Herdr pane. That is the manual attach in `ctl` (D-T1 inside the A' control), after `create` and the Kata gate, so only under the separate D1
     execution authorization. A failure there is exit 13 (auth) or a transport error and is handled by the existing credential-refusal stop rule.
     (The operator-side `sandbox create` in `create` uses the owner's own workstation CLI registration and says nothing about the pod path.)

### 3.2 PASS

- Cluster identity: the harness pins `CTX` and `PIN_KUBE_SYSTEM_UID` from `$HX/site-d1.env` (`d1/lib.sh:88,127`); the owner records
  the live kube-system UID there (`kubectl --context <ctx> get ns kube-system -o jsonpath='{.metadata.uid}'`).
- Scratch namespace `herdrnetes-exp008d-<RUN>` (`d1/lib.sh:70`) does not exist; `pre` refuses an existing one.
- Gateway: Service `openshell` / namespace `openshell`, ClusterIP, 8080 (gRPC, TLS on) and 9090; pod labels
  `app.kubernetes.io/name=openshell`; the server SANs include `openshell.openshell.svc`. No NetworkPolicy selects the gateway pod.
- Rendered Herdr pod: image by digest only; non-root 1000, seccomp RuntimeDefault, all capabilities dropped, read-only root, no
  service-account token, PSA restricted; Secret mounted read-only `0400`. `OPENSHELL_WORKSPACE` appears in no manifest; it lives only
  in the Secret's `env`, where `hn-attach` (`ws_select`) and the `credws` and `create` checks fail closed. No RuntimeClass: runc.
- P3 scratch pod template: same egress profile and security context as Herdr; `restartPolicy: Never`; single bounded command. The
  §3.1 gap applies to P3 as well.

### 3.3 PENDING D1 PREFLIGHT: IdP path and `IDP_CIDRS`

Cilium enforces Kubernetes NetworkPolicy (`enable-policy=default`, kube-proxy replacement). The rendered default-deny plus
`herdr-egress` allows kube-dns (53) and the gateway pod (8080) only, matching live labels. IdP egress needs `IDP_CIDRS` (an exact
set of IPv4 /32s; §3.3b), which the owner passes to the `idp` step only. It is an owner parameter (pre-d1-readiness step 13), never in `site-d1.env`. From the
workstation the issuer host resolves to public addresses. The in-cluster answer (CoreDNS forwards to the node resolver) and any
hairpin through an in-cluster load balancer, where an `ipBlock` would not match the backend identity, cannot be determined without a pod.
The Kata socketLB change (kata-compat.md §1) adds one more reason to measure, not assume.

**Prepared as harness steps (not run).** Template `k8s/netcheck-pod.yaml.tmpl`, rendered at `pre`: ONE pod `netcheck` in the run namespace,
label `herdrnetes.io/egress-profile=herdr` (so exactly the D1 default-deny + `herdr-egress` [+ `herdr-egress-idp`] policies select it), the
pinned H_B digest, no Secret, no ConfigMap, no env, no service-account token, `restartPolicy: Never`, `activeDeadlineSeconds: 60`, every probe
`timeout 5`, except the per-address IdP probes (`timeout 3`, at most 8, in parallel; worst case about 28 s). The IdP host is derived from the validated issuer; nothing is typed by hand.

```sh
# owner terminal, after `pre` and `apply` (same RUN). Under a network-preflight approval use `--live --net-only` (§3.3a);
# under the full D1 approval, plain `--live`.
staged1.sh --live --net-only <RUN> net dns   # records obs/net-dns.txt: "idp_dns <addr>" lines (POD-side answer), idp_443,
#   "idp_ip_443 <addr> ok|blocked" per address, gw_8080, ext_dns, ext_443
#   gate: 1..8 public pod-resolved addresses, gw_8080=ok, ext_dns=ok, ext_443=blocked, idp_443=blocked and EVERY idp_ip_443 blocked
#   (no IdP policy yet: proves default-deny covers each IdP address)
IDP_CIDRS=<a>/32,<b>/32 staged1.sh --live --net-only <RUN> idp    # the owner types exactly the addresses in obs/net-dns.txt
#   refused unless every entry is a public IPv4 /32, no duplicates, <= 8, and the set EQUALS the pod-resolved set (order-free);
#   applies networkpolicy-idp only (one ipBlock per address, TCP 443); records obs/idp-cidrs.txt
staged1.sh --live --net-only <RUN> net verify   # gate: idp_443=ok, EVERY approved idp_ip_443 ok, pod-resolved set unchanged,
#   gw_8080=ok, ext_dns=ok, ext_443=blocked
```

Review hardening: the pod must also resolve the external probe host (`ext_dns=ok`), otherwise an external `blocked` proves nothing; a
reserved pod-side answer (0/8, 127/8, 169.254/16, 224/4, 240/4) STOPs `net dns`; `idp` refuses an RFC1918/CGNAT/reserved `IDP_CIDRS` entry
with **no** override (`IDP_CIDR_PRIVATE_OK` applies only to the legacy full-D1 `IDP_CIDR`); `net verify` requires the pod-resolved set to equal
the approved set; and the KW apply guard refuses any NetworkPolicy `ipBlock` that is not IPv4 /24..32, and under `--net-only` any `ipBlock` that
is not exactly /32 or more than 8 of them (so even a hand-edited manifest cannot open 0.0.0.0/0 or widen the network-only path).

Each run applies the pod, waits at most 90 s for `Succeeded`, reads `kubectl logs`, deletes it (`--wait=true --timeout=60s`) and confirms it
is gone **before** the verdict; `cleanup` deletes a leftover `netcheck` pod before the namespace. Each phase is single-attempt. `herdr` refuses
to start in live mode unless `net verify` passed in the run. If `net dns` shows no address, the gateway blocked, external egress open, or the IdP
reachable before its policy, the run STOPs and the agent reports the smallest correction for owner approval. If the pod-resolved address is an
in-cluster load-balancer VIP (hairpin), `net verify` will show `idp_443=blocked` even with a matching `IDP_CIDRS`; that is the stop case the
measurement exists to catch, and the correction (e.g. a policy selecting the in-cluster backend) is an owner decision, not a harness change.

Limits: TCP only. The image has no TLS client except `openshell`, which needs a credential. So TLS is first *predicted* by the offline
`server.crt` chain + Service-name check (§3.1a stage 1) and first *observed* only at the first `hn-attach` execution in `ctl` (§3.1a stage 3:
`gateway login` for IdP TLS, discovery and token; `sandbox get`/`connect` for gateway TLS with the mounted CA). Neither this preflight nor the
`herdr` step's file checks establish TLS or OIDC.

### 3.3b Multi-address IdP egress (`IDP_CIDRS`): RUN `1201-0836` finding and offline correction

Keep these four states apart:

1. **Previous RUN `1201-0836` (observed, closed).** On 2026-12-01 the owner authorized one network-only RUN (`--live --net-only`). `pre`,
   `apply`, `net dns` and `cleanup` ran; `cleanup` reported `restoration=matches-pre`, and a later namespace lookup found no namespace. No
   sandbox, Herdr instance or credential was created or used. `net dns` observed `idp_443=blocked`, `gw_8080=ok`, `ext_dns=ok`,
   `ext_443=blocked`: the default-deny policy is effective and the gateway is reachable. The pod resolved the IdP host to **two public IPv4
   addresses in different /16 networks** (the addresses stay in the owner's local evidence, not in this repository). The legacy `IDP_CIDR`
   (one /24..32 that must cover every pod-resolved address) cannot express that, so `idp` and `net verify` were not run. That RUN, its
   approval and its evidence are closed and are not reused.
2. **Multi-address support (this change): offline only, pending owner review.** Not exercised against a cluster.
3. **A future network-only RUN** needs a fresh, revision-bound `owner-approval-d1-net-<RUN>` after this change is squash-merged (the record's
   `revision=` binds the new HEAD, so no earlier record can authorize it).
4. **D1 itself** still needs its own execution approval (`owner-approval-d1`), a valid credential and its own passing network checks.

**Input contract.** `IDP_CIDRS=<a>/32[,<b>/32...]` (example: `IDP_CIDRS=192.0.2.10/32,198.51.100.7/32`; TEST-NET only):

- Environment only, on the `idp` step only. Set (even empty) on any other step, it exits 2 before any side effect. `cleanup` and `report`
  ignore a leftover value so teardown is never blocked. Under `--net-only`, `site-d1.env` refuses the key; full D1 refuses it if a sourced
  site file sets or changes it. `IDP_CIDR` together with `IDP_CIDRS` exits 2.
- `--net-only` accepts **only** `IDP_CIDRS`: the legacy `IDP_CIDR` (which allows a /24) exits 2 there. Full D1 keeps `IDP_CIDR` unchanged
  and also accepts `IDP_CIDRS`.
- Only digits, `.`, `/` and `,`; no empty elements; each entry an IPv4 `/32` in canonical form (octets 0..255, no leading zeros); no
  duplicates; at most 8 (a constant, not configurable).
- Public addresses only, with no override: 0/8, 127/8, 169.254/16, 224/4, 240/4, RFC1918, 100.64/10 (CGNAT), 192.0.0/24, 198.18/15 and a
  few special-purpose blocks (6to4 relay, AS112, AMT, a cloud metadata address) are refused. TEST-NET (192.0.2/24, 198.51.100/24,
  203.0.113/24) is accepted offline for tests and refused in live mode.
- The canonical set must **equal** the set the pod resolved at `net dns` (order-independent; missing or extra addresses are named in the
  STOP reason). It is never inferred from workstation DNS, and DNS answers are never admitted automatically: the owner types the set.
- A refusal STOPs before `once idp`, before rendering and before any apply. The RUN is then cleanup-only (single attempt, as before).
- Evidence (local RUN tree, never committed): `obs/idp-cidrs.txt` (`mode=cidrs`, `approved=<canonical set>`, `count=`, `basis=obs/net-dns.txt
  sha256=<hex>`, `match=exact`), `idp-applied`, `idp-mode`. The approval-record format is unchanged.

**Rendered policy** (synthetic addresses). Same name, labels and pod selector as before; one rule, one `ipBlock` per approved address, TCP 443
only; `render.sh` builds the peer list only from regex-validated values and removes any earlier `networkpolicy-idp.yaml` before validating:

```yaml
spec:
  podSelector:
    matchLabels:
      herdrnetes.io/egress-profile: herdr
  policyTypes:
    - Egress
  egress:
    - to:
        - ipBlock:
            cidr: 192.0.2.10/32
        - ipBlock:
            cidr: 198.51.100.7/32
      ports:
        - protocol: TCP
          port: 443
```

**Per-address verification.** The netcheck pod (still rendered at `pre`, with no user input) probes TCP 443 to each pod-resolved address and
prints `idp_ip_443 <addr> ok|blocked`. It regex-checks each address in the pod first, probes at most 8 (with `idp_dns_overflow` beyond that),
runs the probes in parallel with `timeout 3`, and keeps the 60 s deadline. `net dns` requires every address to be blocked. `net verify` requires
every approved address to be reachable, exactly one result per address and none for an unresolved address, and a pod-resolved set equal to the
approved set. A new, dropped or replaced address is a STOP, never a policy extension. These are TCP results only, not proof of TLS or OIDC.

**Limitations (recorded, not solved here).**

- A static /32 policy is tied to one DNS observation. A CDN-fronted IdP can rotate addresses, so `net verify` (or a later D1 step) can fail
  after a change. The response is a new measurement and a new owner selection, never broad egress, an FQDN policy or a Cilium redesign in this
  experiment.
- The approved set is bound to the pod-side DNS observation and the owner's typed input. It is **not** bound to the approval record, whose
  format is unchanged. Binding the set (or its hash) into the record would be a format change and is left as an owner decision. Until then the
  bound is "exactly what the pod resolved, at most 8 public /32s", and a tampered pod-side resolver would be trusted. The owner reviews
  `obs/net-dns.txt` before typing the set.
- Offline checks cannot tell a public-looking in-cluster pod, Service or node CIDR from a real public address. The owner confirms that the
  addresses are not cluster-internal.

**Next network-only RUN (plan only; not executed, not authorized by this change).**

1. After the squash merge, the owner chooses a new `<RUN>` and writes a fresh revision-bound `owner-approval-d1-net-<RUN>` (§3.3a).
2. `staged1.sh --live --net-only <RUN> pre`, then `apply` (disposable namespace, default-deny, gateway policy, gateway ConfigMap).
3. `net dns`: the pod-resolved addresses are recorded in `obs/net-dns.txt`, each must be `blocked`.
4. The owner reads `obs/net-dns.txt` and types exactly that set: `IDP_CIDRS=<a>/32,<b>/32 staged1.sh --live --net-only <RUN> idp`. If the
   set differs from RUN `1201-0836`, the newly measured set is the one to approve. Earlier addresses are never reused automatically.
5. `net verify`: each approved address ok on TCP 443, the IdP host ok, gateway ok, unrelated external 443 blocked, DNS set unchanged.
6. `cleanup` (also after a STOP or after the window), then confirm that no namespace remains; `report`.

A passing network-only RUN does not authorize D1. D1 needs a new RUN, the full D1 approval, a valid credential (the current app password
expires 2026-12-04; renewal is owner-only) and its own passing network checks.

### 3.3a Network-preflight-only authorization (`--net-only`; implemented offline, not exercised against a cluster)

Without it, `--live` needs the full D1 approval for every step, and that approval cannot permit the network preflight without also
permitting `herdr` and `create`. `staged1.sh --live --net-only <RUN> <step>` is a separate, narrower scope:

- **Steps:** only `pre`, `apply`, `net dns`, `idp`, `net verify`, `cleanup` and `report`. Any other step (`herdr`, `create`, `ctl`,
  `t1`..`t8`, `all`) exits 2 before any side effect, even with a valid record.
- **No fallback.** `--net-only` never reads `owner-approval-d1`, and plain `--live` never reads the network record.
- **Record** `~/.cache/hxd/owner-approval-d1-net-<RUN>`: created by the owner, never by the agent. Requirements:
  - `HX_D1` is refused under `--live --net-only`.
  - A regular file, not a symlink, owned by you, not group- or world-writable, at most 1 KiB.
  - Exactly 8 lines in this order, matched exactly (no substring matches):
    ```
    EXP008D-D1-NETWORK-PREFLIGHT-APPROVED-BY-OWNER/1
    run=<RUN>
    revision=<git HEAD of a checkout with no tracked changes under experiments/exp-008>
    context=<CTX>
    kube_system_uid=<PIN_KUBE_SYSTEM_UID>
    site_env_sha256=<sha256 of $HX/site-d1.env>
    window_start=<YYYY-MM-DDTHH:MM:SSZ>
    window_end=<YYYY-MM-DDTHH:MM:SSZ>
    ```
  - The window is UTC, half-open, and at most 4 h long.
  - The applies need the window. `cleanup`, `report` and the cleanup deletes do not, so cleanup stays possible after the window or a STOP.
- **Guards that apply under this scope:**
  - `site-d1.env` is **parsed, never sourced**. Only allowlisted `KEY=value` lines are accepted: no quotes, spaces or shell syntax,
    no duplicate keys, and comment lines are allowed. The file is read once, and those bytes are the ones the record's sha256 binds.
    Under live, every parameter must come from the file, and the same names in the environment are ignored. `IDP_CIDR`, `IDP_CIDRS`,
    `GW_CFG_SRC` and any other key are refused. (Full-D1 `--live` still sources the file as before. That is unchanged by design and noted for review.)
  - Before every live mutation, the record, the checkout, the site hash and the live kube-system UID are checked again.
  - Only these `kubectl` forms are allowed: apply of the namespace, networkpolicy, gateway-config, networkpolicy-idp and netcheck-pod
    manifests (kinds Namespace, NetworkPolicy, ConfigMap, and a Pod named `netcheck` only), `delete pod netcheck`, and deletion of the
    run's PVCs and namespace.
  - `openshell` and every exec or stream wrapper are refused.
- **Cleanup without OpenShell.** No login exists during the preflight, so cleanup checks the cluster's Sandbox CR list instead of
  calling OpenShell. It deletes the namespace only when that list is readable, names no sandbox for this run, and no full-D1 step ever ran
  in the run. Otherwise it keeps the namespace and reports it for your inspection.
- **Limit (same UID).** The agent runs as your UID, so file ownership cannot prove that you created the record. That rests on procedure
  (AGENTS.md). Only a directory the agent's UID cannot write would make it technical.

**Creating the record** (owner terminal, no agent active, after `site-d1.env` and `d1-gateway/` are final):

```sh
cd <repo> && git switch --detach <approved revision> && test -z "$(git status --porcelain --untracked-files=no -- experiments/exp-008)"
HX=~/.cache/hxd RUN=<MMDD-HHMM>; . "$HX/site-d1.env"; umask 077
printf '%s\n' EXP008D-D1-NETWORK-PREFLIGHT-APPROVED-BY-OWNER/1 "run=$RUN" "revision=$(git rev-parse HEAD)" "context=$CTX" \
  "kube_system_uid=$PIN_KUBE_SYSTEM_UID" "site_env_sha256=$(sha256sum <"$HX/site-d1.env" | cut -c1-64)" \
  "window_start=<YYYY-MM-DDTHH:MM:SSZ>" "window_end=<at most 4 h later>" >"$HX/owner-approval-d1-net-$RUN"
chmod 600 "$HX/owner-approval-d1-net-$RUN"
```

### 3.4 Kata early-stop gate (kata-compat.md §5, recommendation 1)

Implemented in `create`, immediately after the sandbox id is verified and the workload pod is identified by the existing
`boundary-pair=<id>,boundary-role=workload` query (exactly one pod, else STOP): one read-only `kubectl get pod` of that pod returns UID,
`boundary-pair`, `boundary-role` and `spec.runtimeClassName`; UID, sandbox id and role must equal the recorded ones and the class must be exactly
`kata` (unset = runc, or any other value, STOPs). Then the baseline `ident` and a `ptysize` read must succeed (one `<rows> <cols>` line).
`obs/kata-gate.txt` records only `runtimeClassName`, workload pod UID, sandbox id, role, `baseline_identity=captured`, the PTY size and
`verdict=pass`. A failure STOPs before `ctl`; because the verified id is already recorded, `cleanup` deletes the sandbox only through the unchanged
name + label + workspace + id guard, never a workload pod directly, and an ambiguous discovery still deletes nothing. No Kata, RuntimeClass,
Talos, containerd or Cilium setting is touched.

## 4. Credential delivery: owner-only procedure (not executed)

Run in your own terminal with no agent active. The agent never sees the value. The file format is unquoted `KEY=VALUE` lines;
`hn-attach` accepts only `OPENSHELL_OIDC_CLIENT_SECRET`, `OPENSHELL_GATEWAY`, `OPENSHELL_WORKSPACE` and
`OPENSHELL_SYSTEM_GATEWAY_DIR` (`hn-attach:9`).

```sh
set -eu; umask 077; unset HISTFILE
NS=herdrnetes-exp008d-<RUN>; SEC=<CRED_SECRET>
F=$(mktemp -p "$XDG_RUNTIME_DIR" d1cred.XXXXXX); trap 'shred -u "$F" 2>/dev/null || rm -f "$F"' EXIT
read -rs -p 'app password: ' K; echo
B=$(printf '%s' "herdrnetes-exp008d:$K" | base64 -w0); unset K        # printf is a builtin: nothing on argv
{ printf 'OPENSHELL_OIDC_CLIENT_SECRET=%s\n' "$B"
  printf 'OPENSHELL_GATEWAY=%s\n' '<POD_GATEWAY_NAME>'      # must equal metadata.json "name" (checked in the pod by gwcfg)
  printf 'OPENSHELL_WORKSPACE=exp008d\n'; } >"$F"; unset B    # no OPENSHELL_SYSTEM_GATEWAY_DIR: the pod env sets /etc/openshell-d1
test "$(grep -c '^OPENSHELL_WORKSPACE=' "$F")" = 1 && grep -qx 'OPENSHELL_WORKSPACE=exp008d' "$F"
! grep -q "[\"'[:cntrl:]]" "$F" || { echo 'bad characters'; exit 1; }
kubectl --context <ctx> -n "$NS" create secret generic "$SEC" --from-file=env="$F"
kubectl --context <ctx> -n "$NS" get secret "$SEC" \
  -o go-template='{{range $k,$v := .data}}{{$k}} bytes={{len (base64decode $v)}}{{"\n"}}{{end}}'   # expect exactly "env bytes=<N>"
```

Never use `-o yaml`/`-o json` on this Secret. In the pod, `defaultMode 0400` with fsGroup 1000 is verified by `cred_preflight_ok`. There
is no fallback identity: if the Secret or workspace check fails, D1 STOPs.

**Expiry.** The current app password expires **2026-12-04**. Renewal (re-running the grant) happens throughout the run, because the
JWT lasts 3,600 s and `WALL_MAX` is 5,400 s. If D1 cannot finish with at least 24 h of margin before expiry, create a new app password
(≤ 7 days, homelab#1303) immediately before D1 and delete the old one. **Revoke right after D1**: delete the app-password token in
Authentik and remove the `exp008d` membership.

## 5. Audit capture (method B: gateway stdout OCSF, accepted)

The gateway logs at `info`, and `OCSF API:` / `OCSF AUTH:` lines are present (OBS: 33 in one hour). Read methods are not audited per
call (SECURITY-PREREQS 7.2). The gateway pod restarted on 2026-11-29 at 23:09Z, so earlier history is gone; logs are not durable
across restarts.

```sh
umask 077; A=$HX/audit-<RUN>; mkdir -p -m 700 "$A"
kubectl --context <ctx> -n openshell get pod openshell-0 \
  -o jsonpath='{.metadata.uid} {.status.containerStatuses[0].restartCount}{"\n"}' > "$A/gw-before"
T0=$(date -u +%FT%TZ)                                         # at run start
# ... D1 ...
kubectl --context <ctx> -n openshell get pod openshell-0 -o jsonpath='…same…' > "$A/gw-after"
kubectl --context <ctx> -n openshell logs openshell-0 --since-time="$T0" > "$A/gw-raw.log"
grep -E 'OCSF (AUTH|API):' "$A/gw-raw.log" > "$A/ocsf.log"
```

If `gw-before` ≠ `gw-after`, D-T8 (vii) is **UNMEASURED**. Attribution: `user:<sub>` equals the service-account subject (known to the
owner, never committed), plus `workspace:exp008d`, the created sandbox id and the run window. Exclude sandbox-side
`protocol:sandbox_jwt` logon noise. Commit only counts and redacted lines (subject, UUIDs and addresses replaced); raw logs stay local
at `0600`.

## 6. Cleanup

| Resource | Removal | Verification |
|---|---|---|
| OpenShell sandbox `exp008d-<RUN>` (workspace `exp008d`) | `staged1 cleanup`: deletes only on `sbx_discover = present` with matching id, name and run label | `openshell sandbox list --workspace exp008d` empty; no `Sandbox` CR, workload pod, `os-supervisor-*` pod or `workspace-exp008d--*` PVC in `openshell` (read-only `kubectl get`) |
| Scratch namespace, StatefulSet, PVC `home-herdr-0`, Secret, gateway ConfigMap, NetworkPolicies, P3 pod, netcheck pod (deleted explicitly first) | namespace deletion (PVC retention `whenDeleted: Delete`; StorageClass reclaim `Delete`) | namespace and PV gone |
| Ambiguous outcomes (`absent` after an unverified create, `ambiguous`, `mismatch`, late appearance) | **nothing deleted**; namespace kept; `residue-owner.txt` written; rc ≠ 0 | owner inspects as admin and decides |
| Credential | owner: delete the app-password token; remove the `exp008d` membership; delete the local temp file; delete the Secret if the namespace was kept | Authentik app_password count back to 0 (agent metadata check, names and counts only) |

Lifetimes: the JWT lasts 3,600 s. The SSH session token TTL is 86,400 s (SECURITY-PREREQS §9.1). An established relay is authorized once
at stream start, so token expiry does not cut it; only stopping or deleting the sandbox does (INF, §9.4). Removing the membership
disables residual session tokens for new streams. Mid-stream expiry is a D1 observation, not an assumption.

## 7. Outstanding before D1 can be requested

1. ~~Fix §3.1~~ and add the Kata early-stop gate: done offline in the follow-up PR (§3.1a, §3.4); needs owner review and squash merge.
2. ~~**Authorize D-5** and push (§2.3); the agent then verifies (§2.4) and records the digests (§2.5).~~ Done 2026-11-30: published
   by the owner, verified (§2.4a), and recorded (VERSIONS.md §2b) in a documentation PR that awaits owner merge. The §2.5 cluster
   no-impact check (read-only `kubectl get pods -A`) is still open and can run at the start of the network preflight.
3. **Renew the app password** if D1 falls after about 2026-12-02 (§4).
4. **Approve the bounded network preflight** (§3.3) and supply `IDP_CIDRS` (the exact pod-resolved /32 set; §3.3b). A network-only
   approval runs under `--live --net-only` with its own record (§3.3a); it cannot reach `herdr` or `create`. RUN `1201-0836` measured
   DNS and default-deny and was cleaned up; a fresh RUN and record are needed after the `IDP_CIDRS` change is merged (§3.3b).
5. Prepare `$HX/site-d1.env` (including `PIN_KUBE_SYSTEM_UID`, `POD_GATEWAY_NAME`, `OIDC_EXPECT_ISSUER/CLIENT_ID/AUDIENCE`), the
   `$HX/d1-gateway/` inputs (§8), and, for D1 itself, `$HX/owner-approval-d1`. Plain `--live` checks `CTX`, `KUBECTL_BIN` and
   `OPENSHELL_BIN` before reading `site-d1.env`, so export those three in the shell for full D1. `--net-only` reads them from the file.
6. Then a separate D1 execution authorization.

## 8. Owner-only gateway input procedure (non-secret files; not executed)

Owner terminal, no agent active. These files are public material, but they carry internal names, so they stay in `$HX` and are never committed.
Never use `-o yaml`/`-o json` on a Secret: `openshell-server-tls` also holds `tls.key`. Read one key at a time.

```sh
set -eu; umask 022; unset HISTFILE
G=$HX/d1-gateway; mkdir -p "$G"; chmod 755 "$G"
# 1. CA (public): either the ca.crt your own CLI registration already trusts ...
cp ~/.config/openshell/gateways/<your-registration>/mtls/ca.crt "$G/ca.crt"      # NOT tls.crt / tls.key from that directory
#    ... or, equivalently, the single ca.crt key of the server TLS Secret:
# kubectl --context <ctx> -n openshell get secret openshell-server-tls -o jsonpath='{.data.ca\.crt}' | base64 -d >"$G/ca.crt"
# 2. Server certificate (public, verification only; never packaged):
kubectl --context <ctx> -n openshell get secret openshell-server-tls -o jsonpath='{.data.tls\.crt}' | base64 -d >"$G/server.crt"
# 3. metadata.json: start from your registration and keep ONLY the nine allowed fields. Name, endpoint, port and is_remote are SET
#    for the pod (your own registration may use another port; the validator refuses any gateway_port except 8080):
jq '{name: "<POD_GATEWAY_NAME>", gateway_endpoint: "https://<GATEWAY_SVC_DNS>:8080", is_remote: true, gateway_port: 8080, auth_mode,
     oidc_issuer, oidc_client_id, oidc_audience, oidc_scopes}' ~/.config/openshell/gateways/<your-registration>/metadata.json >"$G/metadata.json"
chmod 644 "$G"/*; ls -A "$G"                      # exactly: ca.crt metadata.json server.crt
grep -l 'PRIVATE KEY' "$G"/* && echo 'STOP: remove the key' || true
```

`GATEWAY_SVC_DNS` must be a name in the server certificate's SANs (§3.2 lists `openshell.openshell.svc`); the live-mode validator refuses a
`server.crt` that does not cover it, which is the offline proof that TLS hostname verification will pass. The expected issuer, client id and
audience go in `site-d1.env` as `OIDC_EXPECT_*` and must be what the Authentik application really uses; the validator compares, it does not infer.
Optional local dry check: `staged1.sh --dry-run <RUN> pre` validates the inputs and renders without touching the cluster.
