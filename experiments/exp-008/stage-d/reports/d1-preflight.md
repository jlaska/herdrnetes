# EXP-008 Stage D: D-5 publication package and non-mutating D1 preflight

Agent-generated, 2026-11-30. **Not approved; nothing here authorizes publication or D1.** Tracking: issue #39. Companion to
[d1-setup.md](d1-setup.md) §6 (security closeout) and [kata-compat.md](kata-compat.md) (runtime gate).

No image was pushed, no registry login occurred, no pod, Secret, policy or sandbox was created, and no credential was read.
Labels: **OBS** = observed by the agent (local or read-only cluster); **SRC** = OpenShell v0.1.9 source; **INF** = inference.
Hostnames, addresses and the kube-system UID are written as placeholders.

## 1. Summary

| Area | Status |
|---|---|
| D-5 images (local) | **Ready to publish, pending owner authorization** (§2) |
| P2 local round trip with the D1 `hn-attach` | **PASS 67/0/0** after a narrow harness fix (§2.6a) |
| Gateway metadata + CA delivery to the Herdr pod | **BLOCKED: template gap** (§3.1) |
| Cluster identity, scratch namespace, gateway Service | PASS (§3.2) |
| NetworkPolicies (DNS, gateway) | PASS as rendered; IdP path **PENDING D1 PREFLIGHT** (§3.3) |
| Credential Secret procedure | Prepared (§4); app password expires 2026-12-04 |
| Audit capture (stdout OCSF) | Prepared; the positive control is captured in-run (§5) |
| Cleanup | PASS (design) (§6) |
| Kata | Not BLOCKED; PENDING D1 items (kata-compat.md §5) |

## 2. D-5 image publication package (for owner approval; not executed)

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

### 2.5 Recording and D1 references

After the push: add VERSIONS.md §2b (registry digests, push date, verification output); set `IMG_HA`, `IMG_HB`, `IMG_HB2` in the D1
environment (`d1/PROTOCOL.md` §2 item 2; the `d1/lib.sh` defaults are all-zero placeholders that live mode refuses);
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

### 3.3 PENDING D1 PREFLIGHT: IdP path and `IDP_CIDR`

Cilium enforces Kubernetes NetworkPolicy (`enable-policy=default`, kube-proxy replacement). The rendered default-deny plus
`herdr-egress` allows kube-dns (53) and the gateway pod (8080) only, matching live labels. IdP egress needs `IDP_CIDR`, which
`render.sh` reads from the environment. It is an owner parameter (pre-d1-readiness step 13), not in `site-d1.env`. From the
workstation the issuer host resolves to public addresses. The in-cluster answer (CoreDNS forwards to the node resolver) and any
hairpin through an in-cluster load balancer, where an `ipBlock` would not match the backend identity, cannot be determined without a pod.
The Kata socketLB change (kata-compat.md §1) adds one more reason to measure, not assume.

Bounded commands for later owner approval (in the scratch namespace, after `apply`, one `restartPolicy: Never` pod with label
`herdrnetes.io/egress-profile=herdr` and the pinned H_B image, 60 s ceiling, deleted afterwards):

```sh
timeout 5 getent hosts <idp-host>
timeout 5 bash -c 'exec 3<>/dev/tcp/<idp-host>/443'                         && echo idp-443-ok || echo idp-443-blocked
timeout 5 bash -c 'exec 3<>/dev/tcp/openshell.openshell.svc.cluster.local/8080' && echo gw-ok  || echo gw-blocked
timeout 5 bash -c 'exec 3<>/dev/tcp/<external-probe-host>/443'               && echo UNEXPECTED || echo external-blocked
```

TLS and discovery are then proven by D1's `herdr` step (first `gateway login`), after §3.1 is fixed.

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
  printf 'OPENSHELL_GATEWAY=%s\n' '<gateway-name>'
  printf 'OPENSHELL_WORKSPACE=exp008d\n'
  printf 'OPENSHELL_SYSTEM_GATEWAY_DIR=%s\n' '<fixed path from the §3.1 fix>'; } >"$F"; unset B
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
| Scratch namespace, StatefulSet, PVC `home-herdr-0`, Secret, NetworkPolicies, P3 pod | namespace deletion (PVC retention `whenDeleted: Delete`; StorageClass reclaim `Delete`) | namespace and PV gone |
| Ambiguous outcomes (`absent` after an unverified create, `ambiguous`, `mismatch`, late appearance) | **nothing deleted**; namespace kept; `residue-owner.txt` written; rc ≠ 0 | owner inspects as admin and decides |
| Credential | owner: delete the app-password token; remove the `exp008d` membership; delete the local temp file; delete the Secret if the namespace was kept | Authentik app_password count back to 0 (agent metadata check, names and counts only) |

Lifetimes: the JWT lasts 3,600 s. The SSH session token TTL is 86,400 s (SECURITY-PREREQS §9.1). An established relay is authorized once
at stream start, so token expiry does not cut it; only stopping or deleting the sandbox does (INF, §9.4). Removing the membership
disables residual session tokens for new streams. Mid-stream expiry is a D1 observation, not an assumption.

## 7. Outstanding before D1 can be requested

1. **Fix §3.1** (gateway metadata and CA delivery) in a reviewed follow-up PR, together with the optional Kata early-stop assertion
   (kata-compat.md §5).
2. **Authorize D-5** and push (§2.3); the agent then verifies (§2.4) and records the digests (§2.5).
3. **Renew the app password** if D1 falls after about 2026-12-02 (§4).
4. **Approve the bounded network preflight** (§3.3) and supply `IDP_CIDR`.
5. Prepare `$HX/site-d1.env` (including `PIN_KUBE_SYSTEM_UID`), the ConfigMap inputs from §3.1, and `$HX/owner-approval-d1`.
6. Then a separate D1 execution authorization.
