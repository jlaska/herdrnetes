# Runbook: deploy Herdr by GitOps (REQ-002, #123)

Agent-generated (Claude Code) through the owner's shared account. **Nothing in this runbook has been run.** Every step marked
**(live; needs owner authorization)** changes a cluster, a registry, a repository setting or a credential and needs explicit owner
authorization for that step and run (AGENTS.md). Unmarked steps are offline and safe.

Design of record: [docs/design/mvp-platform.md](../design/mvp-platform.md) section 4 D. Architecture: ADR-0002. Manifests: `deploy/`.

## What is deployed

- `deploy/base`: one-replica Herdr StatefulSet (home PVC with `Retain`, tmpfs `/run/hn-attach`, read-only credential Secret at
  `/var/run/hn-attach/credential/env`, no service-account token, restricted security context), default-deny NetworkPolicy plus egress
  to DNS, the gateway pods and the IdP only.
- `deploy/overlays/prod`: namespace, image digests (`images:`), gateway and IdP values, StorageClass, SealedSecret placeholder.
- `deploy/argocd`: AppProject and Application, **manual sync**.
- `deploy/components/remote-access` and `deploy/overlays/prod-remote`: optional sshd sidecar (REQ-007); a separate owner decision, see the
  last section.
- `deploy/images.lock.yaml`: the image digests; tests keep the overlays equal to it.

## 0. Offline checks (any time)

```sh
uv run python tools/digest_pin_lint.py && uv run python tools/coupling_lint.py
uv run pytest -q tests/policy platform/images/herdr/remote
kubectl kustomize deploy/overlays/prod | less        # render only; no cluster contact
HN_REQUIRE_FILLED=1 uv run pytest -q tests/policy/test_deploy_base.py   # fails while placeholders remain (expected before step 3)
```

## 1. Prerequisites the owner provides

Owner decisions and inputs, none of which an agent may create:

1. Registry location (the manifests assume `ghcr.io/jlaska/herdrnetes-herdr` and `...-herdr-sshd`; change repository names in
   `deploy/images.lock.yaml` and the overlays' `images:` entries together if different; the base names only a placeholder repository).
2. Cluster values: gateway namespace, gateway pod label, the IdP address(es) (`/32` ipBlocks), StorageClass whose **PV reclaim policy
   is `Retain`**, the gateway name and its public CA certificate for `deploy/overlays/prod/gateway-config/`.
3. A credential file in the `platform/contract/cred-file.md` format, sealed with the cluster's sealed-secrets controller key into
   `deploy/overlays/prod/sealedsecret-credential.yaml` (key `env`). The plaintext never enters the repository or an agent session.
   Record issue date, expiry date and rotation owner in the non-secret `credential-meta` file (workstream B).
4. `platform/attach/hn-attach` (workstream E) merged: the Herdr image build copies it.

## 2. Publish the images (live; needs owner authorization)

The agent token has no `workflow` scope and agents do not publish images.

1. Review `deploy/ci-proposed/herdr-image.yml`, pin the third-party actions by commit SHA, install it as
   `.github/workflows/herdr-image.yml` in a signed owner commit, and create the `image-publish` environment with required reviewer. (live; needs owner authorization)
2. Run the workflow manually (`workflow_dispatch`); it builds both Containerfiles from the repository root and prints the digests. (live; needs owner authorization)
   Local alternative: `podman build -f platform/images/herdr/Containerfile .`, then push and read the digest from the registry.
3. Record the digests: edit `deploy/images.lock.yaml` (`digest`, `status: published`) **and** the `images:` digests in
   `deploy/overlays/prod/kustomization.yaml` (and `prod-remote` if used) in one owner commit. `uv run pytest -q tests/policy` must pass.
   Tags are never used by manifests (the lint and tests refuse them).

## 3. Fill cluster values and re-verify offline

Replace every `REPLACE-*` and documentation-range (`192.0.2.x`) placeholder in the overlay and the SealedSecret placeholder, then run
`HN_REQUIRE_FILLED=1 uv run pytest -q tests/policy` (the release gate: it covers `prod`, `prod-remote` and every `images.lock.yaml` entry, and passes only when no placeholder remains; `HN_REQUIRE_FILLED=prod` gates only `prod` and the Herdr image, for owners not using remote access). Set the repository variable `HN_REQUIRE_FILLED` accordingly so the installed CI workflow enforces it from then on. Review the rendered output once (`kubectl kustomize deploy/overlays/prod`) for private
identifiers before committing; this repository is public, so cluster-specific values the owner does not want public stay out of it
(use a private overlay repository or sealed values).

## 4. First sync (live; needs owner authorization)

1. Argo CD installed and the Application namespace known. Apply `deploy/argocd/appproject.yaml` and `application.yaml`. (live; needs owner authorization)
2. Review the diff in the Argo CD UI or `argocd app diff herdrnetes`, then **manually** sync once. Automated sync stays off until the owner decides. (live; needs owner authorization)
3. Expected: pod `herdr-0` Ready (readiness is only "the server answers on its socket", not session recovery).
4. Verify the home PV: `kubectl get pv -o custom-columns=NAME:.metadata.name,RECLAIM:.spec.persistentVolumeReclaimPolicy,CLAIM:.spec.claimRef.name`
   shows `Retain` for the `home-herdr-0` claim. If not, stop and fix the StorageClass or patch the PV before relying on the volume. (live; needs owner authorization)

**Config-only changes.** The gateway and sshd ConfigMaps carry a content hash in their name (no `disableNameSuffixHash`), so a change to their content
changes the pod template and replaces the pod through the StatefulSet rollout: it is a pod restart, plan it as one (step 7 shows what to compare).

## 5. Drift check (live; needs owner authorization)

```sh
kubectl diff -k deploy/overlays/prod        # exit 0 and empty output = no drift
```
Record the date, the Git revision and the result in the deployment record (sanitized: no addresses or names). Any diff means a
manual change in the cluster or an unsynced commit; do not "fix" it by editing live objects.

## 6. Egress negative test (live; needs owner authorization)

From inside the Herdr pod (shares the pod's NetworkPolicy), using only tools already in the image:

0. The IdP rule must be a single `/32` address (the tests refuse anything wider); if the IdP has several addresses, add one rule peer per address. The DNS rule assumes the standard `k8s-app: kube-dns` pods in `kube-system`; with NodeLocal DNSCache or another resolver the rule must be adapted before this step, or name resolution fails (which the next check detects).
1. Expected allowed: DNS resolves the gateway Service name (`getent hosts <gateway service>.<gateway namespace>.svc`), then TCP to the gateway Service pods on 8080 and to the IdP on 443 (`herdr-0` logs and `hn-attach` login succeed).
2. Expected denied (each must time out or be refused): a connection to any other cluster Service or pod IP, an arbitrary public address on 443, a
   DNS name outside the cluster. Use `bash -c 'exec 3<>/dev/tcp/<host>/<port>'` with a short `timeout`; no packages are installed.
3. Record the allowed/denied matrix (sanitized). A denied connection that succeeds is a **stop** condition: do not proceed to sandbox creation.

## 7. State survives a pod restart (live; needs owner authorization)

Before: note `herdr-0` UID, `herdr status server --json`, and the registered sessions (`hn status` or the registration listing the CLI provides).
Then delete the pod once (`kubectl delete pod herdr-0`) and wait for Ready. After: the same PVC is bound, and the registrations present before
are present afterwards. Readiness alone is not recovery; compare the registrations. Restart, forced restart, upgrade and rollback are different
cases: this step covers a graceful restart only.

## 8. Rollback

- Image/manifest change: revert the owner commit and manually sync; the PVC and its data are untouched (retention is `Retain`).
- If a PV shows `Released` after a claim deletion, its data is intact but it will not rebind: the owner clears `spec.claimRef` (live; needs owner authorization), then recreates the `home-herdr-0` claim from the StatefulSet so it binds the same PV; check data before any further action. Never delete a `Retain` PV to "clean up".
- Never delete the namespace or the PVC as part of rollback; deleting the StatefulSet leaves the PVC in place.
- Removing the application entirely: set the Application to non-cascading delete first so Argo CD does not prune the PVC. (live; needs owner authorization)

## sshd settings that look unusual

`StrictModes no` is deliberate and asserted by the tests: the key directory is an `emptyDir` whose mount root is world-writable, which StrictModes rejects. The keys are copied by the
init container into a `0700` subdirectory of a tmpfs, `0600`, owned by the sshd user, and only that user (uid 1000) runs in the pod. Do not "fix" it by re-enabling StrictModes without moving the keys.

## Remote access component (REQ-007; owner-gated, live)

`deploy/overlays/prod-remote` adds the credential-free sshd sidecar. It is **not** referenced by the Application. Enabling it replaces the Herdr
pod and needs the owner to: accept the proposal in `docs/research/remote-access-options.md` (an SSH identity equals a shell in the Herdr
container), install the tailnet proxy operator and ACL outside this repository (no operator is installed from here), seal the host key and
authorized keys into `deploy/components/remote-access/sealedsecret-ssh.yaml` (every `authorized_keys` line must start with `restrict`; the client always uses `ssh -T`, so `PermitTTY no` is set and a PTY request fails), publish the `herdr-sshd` image, and set the proxy namespace and
labels in `deploy/overlays/prod-remote`. The live validation sequence is section 8 of that research document. (live; needs owner authorization)
The server-as-session-leader entrypoint change in that document is not implemented here: until it is rehearsed offline and authorized, the
stock client shows a default-No restart prompt on each attach and the shim refuses `server stop`.

## Extension points (REQ-021)

`deploy/base` is a generic skeleton: no namespace, registry, StorageClass, gateway or IdP topology, and no remote-access transport. It renders
alone (`kubectl kustomize deploy/base`) and holds only placeholder forms (an all-zero digest, a `registry.example.invalid` repository).
Everything environment-specific is supplied by an overlay. Each input is addressed by resource name (no list-index patch paths).

| Input (register name) | Where it is set | Example placeholder | Covered by |
| --- | --- | --- | --- |
| `namespace` | `namespace:` and `namespace.yaml` in the overlay | `herdrnetes` | `test_deploy_base.py` (namespace checks), `test_deploy_extensibility.py` |
| `image-repository-and-digest` | overlay `images:` (name maps the base placeholder repository) | `ghcr.io/jlaska/herdrnetes-herdr`, digest `sha256:...01` | `check_images`, `test_deploy_images.py`, digest-pin lint |
| `storage-class` | `patch-storage.yaml` | `REPLACE-storage-class` | values register; PVC template equality test |
| `gateway-egress` | `patch-egress.yaml` (appended to `herdr-egress`) | `REPLACE-gateway-namespace`, `REPLACE-gateway`, TCP 8080 | `check_network_policy` (egress set is exactly gateway and IdP) |
| `idp-egress` | `patch-egress.yaml` | `192.0.2.10/32` (RFC 5737), TCP 443 | `check_network_policy` (single /32) |
| `gateway-registry` | `gateway-config/` files and `patch-gateway-config.yaml` | `REPLACE-gateway-service` | values register; release gate |
| `gateway-credential` | `sealedsecret-credential.yaml` | `PLACEHOLDER-sealed-by-owner` | `check_no_plaintext_secrets`, credential mount checks |

`tests/policy/test_deploy_extensibility.py` renders the base and the prod overlay, diffs them, and fails if any differing field is not in
this register (`ENV_VALUE_REGISTER` in `tests/policy/deploy_policy.py`), if a register entry is no longer set by any overlay, or if an entry is missing from
this table. To add an environment value: set it in an overlay, add it to `ENV_VALUE_REGISTER`, and add a row here. The same test file asserts the base has
no cluster identifiers and no transport surface (no sshd, ssh or 2222, no LoadBalancer or NodePort Service, no tailscale annotation).

Optional components (kustomize components under `deploy/components/`, enabled by an overlay):

- `remote-access`: the sshd sidecar, its Service and ingress policy (REQ-007, MVP-D1). Enabled by `deploy/overlays/prod-remote`; see the remote access documentation. Not part of the base.
- Provisioner: a separate component holding create authority for starting agents is planned (MVP-D2, ADR-0003, #141). ADR-0003 is a draft and not accepted; nothing is implemented here.

Adding a new environment: copy `deploy/overlays/prod` to `deploy/overlays/<name>`, change the `namespace`, the `images:` repository and digest, the
two patch files, the gateway config files and the sealed credential, then add the overlay to the policy tests' render list and an Argo CD
Application path (`deploy/argocd`, owner-authored). Run `tools/check.sh`; every existing security check runs against each overlay you add.

A configurable Helm distribution is post-MVP (#147). It must preserve digest pinning of every image, the default-deny and egress-set checks, and
Argo CD compatibility (plain rendered manifests that sync without hooks that need cluster-side secrets).
