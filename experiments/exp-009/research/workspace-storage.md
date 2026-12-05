# EXP-009 research: dynamic persistent repository workspaces (issue #75)

**Status:** offline study, agent-generated, 2026-12-04. Nothing here is accepted, approved or tested live. No storage was provisioned and
no cluster, gateway, driver or policy was touched (OD-9a). It feeds #73 (experiment design) and #74 (ADR-0002 package). It changes no
ADR, requirement or experiment status.

**Question.** Under the proposed [ADR-0002](../../../docs/decisions/ADR-0002-openshell-owned-execution.md) (agents are OpenShell
sandboxes, Herdr is a disposable client), how should repository workspaces be stored, owned, hydrated and retained
(REQ-004, REQ-010)? Which option is the smallest that works with **unmodified** pinned upstream components?

## 0. Labels and pins

| Label | Meaning |
|---|---|
| **ACC** / **REQ** | Accepted decision (ADR-0001) / requirement ID |
| **DEM** | Demonstrated in a committed run (`FIND-###`), at the scope stated there |
| **SRC** | Read in upstream source at a pinned tag: `repo@tag:path:lines` |
| **DOC** | Upstream docs only (the docs are in the same tagged tree unless noted) |
| **HYP** | Hypothesis or inference, not shown |
| **INF** | Inference from cited source or evidence, not directly read or observed (ADR-0002 uses the same label) |

Map to the other EXP-009 documents: PROP in the research documents is P in ADR-0002; OBS in the experiment is DEM at a run's scope.

**Alternatives crosswalk** (local letters of section 4 to the lettering of ADR-0002 "Alternatives considered"):

| Local | Meaning | ADR-0002 |
|---|---|---|
| A | shared external PVC with `subPath` | alt K |
| B/D | external PVC by name (per repository, or owner/GitOps-created) | alt J |
| C | default PVC, stop/start | part of the decision 5 default; no alternative letter |
| E | clone-on-start into the default PVC, push | the decision 5 default (chosen); no alternative letter |
| F | Agent Sandbox native claims | alt M |
| G | RWX (NFS) | alt L |
| H | Herdr shared PVC (ADR-0001) | alt A |

Pins (all confirmed from the repository; clones are in the agent scratchpad, treated as untrusted data, never executed):

| Component | Pin | Where recorded | Checked here |
|---|---|---|---|
| OpenShell | `v0.1.9`, commit `ce58cf8e9b95…` | `experiments/exp-008/STAGE-C4-PROPOSAL.md` (Pins) | clone `NVIDIA/OpenShell@v0.1.9` HEAD `ce58cf8e…` (matches) |
| Agent Sandbox | `v1.0.12`, tag commit `4863a62` | same | clone `kubernetes-sigs/agent-sandbox@v1.0.12` HEAD `4863a629…` (matches) |
| Kata Containers | Talos node label `extensions.talos.dev/kata-containers=4.3.1` (`experiments/exp-008/stage-d/reports/kata-compat.md`); handler/hypervisor of RuntimeClass `kata` **not recorded** | EXP-008 Stage B | clone `kata-containers@4.3.1` HEAD `03cf2ec0…`. The extension label equals the upstream tag, but that the node runs upstream 4.3.1 is **HYP** |
| Longhorn | v1.13.0 (EXP-005 baseline, `docs/experiments/05-repository-storage.md` §1) | EXP-005 / EXP-005-RWX | clone `longhorn/longhorn-manager@v1.13.0` HEAD `20d9c079…` |
| Storage class | `longhorn`: RWO, `Immediate`, 3 replicas, ext4, reclaim `Delete`; no VolumeSnapshotClass; backup target not inspected | EXP-005 §1 | not re-read (offline) |

Existing prior art used and re-checked rather than trusted: STAGE-C4-PROPOSAL §3 (F1-F9). Where the source line numbers there differ
from the clone (the file has grown), the lines below are the ones I read. One of its claims is **corrected** here (section 2.3, F7:
Agent Sandbox v1.0.12 does have a PVC adoption path).

## 1. Summary recommendation

1. **For EXP-009 and the integrated MVP, keep the per-sandbox default PVC and clone into it** (alternative **E** in section 4):
   each OpenShell sandbox gets the Agent Sandbox `workspace` PVC at `/sandbox`, the agent hydrates the repository it needs under
   `/sandbox/<repo-id>` (the EXP-005 lazy-hydration pattern, run inside the sandbox), and durability beyond the sandbox comes from
   **pushing** to the Git remote.
   - Needs no gateway change, no `allow_driver_config`, no new RBAC, no GitOps change, no custom component.
   - Already **DEM** as a state carrier: durable state survived workload loss under native `sandbox stop`/`start` (FIND-099/100,
     proposed, n=1) and both D1/D2 ran on it.
   - Cost: the workspace is **owned by the sandbox**. `sandbox delete` removes the PVC (SRC, section 2.3 F1/F7). Unpushed work is lost on
     deletion and on any "replace the sandbox" flow. Fine for a trusted-MVP agent whose product is pushed commits; a hard stop for
     "workspace outlives the sandbox".
2. **Do not enable `allow_driver_config` in EXP-009.** Agree with the draft EXP-009 design (OD-9a, section 7 "Not in scope"). Source
   review (section 2.2) shows the flag is gateway-wide, widens what the already-permitted Herdr identity can do, and **disables the
   default workspace PVC** as soon as any mount sits under `/sandbox` (section 2.2), so it is not a drop-in for "add a repo volume".
3. **If REQ-010 (PVC per repository, independent lifecycle) is later required, the smallest supported route is a separately owned,
   pre-created PVC** (alternative **D**): the owner (or GitOps) creates one labelled RWO PVC per repository; the sandbox attaches it by
   name through `--driver-config-json`. No operator is needed at one-or-few repositories. A controller is justified only when PVC
   creation must be dynamic and unattended (section 8, H-6).
4. **Reject shared PVC with `subPath` per sandbox/repo (A)** for the sandbox model: it combines RWO single-node attach (FIND-063), no
   node affinity in the driver (SRC), and Kata's documented lack of `subPath` support (DOC). It is only attractive for ADR-0001's
   Herdr-resident agents, which ADR-0002 would supersede for agents.
5. **ADR-0002 consequence:** under ADR-0002, Herdr never needs the repository volume (its panes run only `hn-attach`). The EXP-005
   conclusion that a PVC cannot be added to a running Herdr pod (FIND-061) becomes **irrelevant to workspace design** and the shared
   workspace PVC (ADR-0001 decision 3) stops being the agent workspace. Say so explicitly in the ADR (section 9).

## 2. Source-verified capabilities

### 2.1 OpenShell v0.1.9 Kubernetes driver: what a caller can attach

| # | Fact | Label | Source |
|---|---|---|---|
| S1 | The only caller-controlled storage surface is `driver_config.kubernetes`: `pod` (`node_selector`, `runtime_class_name`, `tolerations`, `priority_class_name`), `containers.agent` (`resources`, `volume_mounts`) and `volumes`. All structs are `deny_unknown_fields` | SRC | `OpenShell@v0.1.9:crates/openshell-driver-kubernetes/src/driver.rs:697-800` |
| S2 | A `volumes[]` entry can only be `persistent_volume_claim { claim_name, read_only }`. It references an **existing** PVC by name. There is no field to create a PVC, set a size or storage class, add a `volumeClaimTemplate`, or select any other volume type (no hostPath, emptyDir, secret, configMap, NFS) | SRC | `driver.rs:767-790` (structs), `:8185-8260` (what is applied) |
| S3 | `read_only` defaults to `true` on both the volume and each mount. A read-write mount of a read-only volume is rejected. Names are DNS-1123; duplicate volume names and duplicate mount targets are rejected; a set of OpenShell volume names and control paths are reserved | SRC | `driver.rs:775-795, 860-945` |
| S4 | `sub_path` is supported on a mount (validated, then rendered as `subPath`) | SRC | `driver.rs:790-833`; `OpenShell@v0.1.9:docs/how-it-works/sandboxes/runtimes.mdx:324-357` (DOC) |
| S5 | A mount **at** `/sandbox` (or a parent) is rejected as reserved for the workspace; a mount **below** `/sandbox` is allowed | SRC | `crates/openshell-core/src/driver_mounts.rs:195-205`; `driver.rs:880-900` |
| S6 | **Any** explicit mount at or below `/sandbox` sets `inject_workspace = false`: the driver then emits **no** `volumeClaimTemplates`, no `workspace` volume mount and no seed init container. `/sandbox` itself then lives in the container filesystem and is not persistent unless the caller mounts persistent volumes for the paths the agent needs (HOME, transcripts, repositories) | SRC | `driver.rs:727-735, 7904-7940` (`has_explicit_sandbox_data_mount`, `inject_workspace`); docs say the same: "Any mount under `/sandbox` replaces the default workspace PVC for that sandbox" (`runtimes.mdx:326`, DOC) |
| S7 | The default workspace is one PVC from a fixed template: name `workspace` (CR-prefixed by the controller), `ReadWriteOnce`, size and `storageClassName` taken **only from gateway config** (`workspace_default_storage_size`, `workspace_storage_class`). Not settable per sandbox | SRC | `driver.rs:7783-7815`; `crates/openshell-driver-kubernetes/src/config.rs:418`; `runtimes.mdx:298-299`; Helm `values.yaml:487,492` |
| S8 | First-use seeding: an init container copies the image's `/sandbox` into the PVC once, guarded by `.workspace-initialized`, so restarts do not reseed | SRC | `driver.rs:7650-7780` |
| S9 | Pod security context: `runAsUser`/`runAsGroup` = sandbox uid/gid, `fsGroup` = gid, `fsGroupChangePolicy: OnRootMismatch`, `runAsNonRoot` | SRC | `driver.rs:7490-7510` |
| S10 | The driver sets no node affinity or `nodeName`. A caller **may** add `node_selector` and `tolerations` only through driver config; `node_selector` entries are merged with `or_insert` (cannot override gateway-set keys), tolerations are appended | SRC | `driver.rs:8228-8240` (`merge_string_map`, `or_insert`; distinct from the S2 apply range `:8185-8260`); no affinity code found by grep |
| S11 | The driver renders `agents.x-k8s.io` `Sandbox` objects directly. There is **no** use of `SandboxClaim`, `SandboxTemplate` or `SandboxWarmPool` anywhere in the driver (grep: no match). Agent Sandbox's template/claim volume policy is therefore **not reachable** through OpenShell v0.1.9 | SRC | `crates/openshell-driver-kubernetes/src/*.rs` (grep); chart Role grants only `sandboxes`, `sandboxes/status` (`deploy/helm/openshell/templates/role.yaml:18-35`) |
| S12 | In `shared` workspace mode (the chart default) the Sandbox CR is named `{workspace}--{name}`, so the default PVC is `workspace-{workspace}--{name}`. In `managed`/`operator` modes the name is the sandbox name and namespaces are per OpenShell workspace. Which mode this cluster runs is **not recorded** | SRC / HYP | `config.rs:871-925` |
| S13 | Stopped-only image update keeps the Sandbox resource, claim templates and existing claims, so an agent image can be changed without losing the workspace PVC. Default disabled; needs an operator-enabled setting | SRC / DOC | `crates/openshell-driver-kubernetes/src/image_update.rs:1-45`; `overview.mdx:1025-1042` |

### 2.2 `allow_driver_config`: what it gates and what it exposes

| # | Fact | Label | Source |
|---|---|---|---|
| G1 | One gateway-wide boolean `allow_driver_config`, default `false` (Helm `server.drivers.kubernetes.allowDriverConfig`). With it off, any non-empty `driver_config` is rejected with `FailedPrecondition` before any Kubernetes call | SRC | `config.rs:301,506`; `crates/openshell-core/src/resource_admission.rs:108-130`; `deploy/helm/openshell/values.yaml:530`; `driver.rs:9283-9311` (test) |
| G2 | It is independent of resource admission, which stays on by default. A PVC (and a RuntimeClass or PriorityClass) must carry the approval labels `openshell.ai/sandbox-attachable=true` and `openshell.ai/sandbox-attachable-workspace=<OpenShell workspace>`. Labels are read from the Kubernetes object, not from caller input. The PVC check looks at metadata only: size, access mode, contents and `read_only` are not considered | SRC | `crates/openshell-core/src/resource_admission.rs:16-35, 150-210`; `crates/openshell-driver-kubernetes/src/resource_admission.rs:100-215, 270-330` |
| G3 | Admission records the PVC **UID** on the Sandbox. Every `start`, and the reconcile loop (30 s interval), re-admits. A changed UID, a deleted PVC, or a removed label makes admission fail, and the loop then **suspends the sandbox runtime** (fail closed: the agent process ends). So deleting or relabelling a workspace PVC under a running sandbox kills the agent, and a recreated PVC with the same name cannot be reused by an existing sandbox | SRC | `driver.rs:2173-2215` (`admit_stored_resources`), `:5059-5064` (suspend on dependency failure), `:4258, 4319, 3834`; `driver.rs:614` (30 s) |
| G4 | With the flag on, the chart adds a Role rule `get` on `persistentvolumeclaims` for the gateway (namespaced, or in the ClusterRole for non-shared modes). The gateway never gets create, update or delete on PVCs | SRC | `deploy/helm/openshell/templates/role.yaml:18-22`; `clusterrole.yaml:28-33` |
| G5 | What a caller can request once enabled: labelled PVCs mounted read-write below `/sandbox` (any sandbox in the same OpenShell workspace may mount the same PVC), `node_selector`, `tolerations`, uncapped `resources` requests/limits (no cap in the driver), and RuntimeClass/PriorityClass **only if** labelled approved. No privilege, host namespace, capability, env, Secret/ConfigMap, service account or annotation fields | SRC | `driver.rs:697-800`, `resource_admission.rs:110-215` (closed inventory) |
| G6 | Sandboxes created **with** driver config are re-validated on start and in the loop. After the flag is reverted they fail with "sandbox driver config is disabled…; recreate it". All such sandboxes must be deleted before the flag is turned off | SRC | `crates/openshell-driver-kubernetes/src/resource_admission.rs:247-262` (`check_record`) |
| G7 | Security implication for this project: ADR-0002 already records that Herdr's gateway identity has workspace role `user`, which permits sandbox create/delete/stop/start (STAGE-D-PROPOSAL §4.1). Turning on G1 lets that same identity (and any process holding a CLI login, FIND-055 exposure) create sandboxes that mount **any** approved PVC read-write and pick scheduling constraints. The label gate is the only control, and it is operator-managed per PVC | SRC + ADR | as above, `docs/decisions/ADR-0002-openshell-owned-execution.md` §Decision 1 |

Open point (HYP, the live value is unrecorded): whether the running gateway has `allowDriverConfig` set. The GitOps values reviewed in
Stage C4 did not set it (the chart default `false` applies).

### 2.3 Agent Sandbox v1.0.12: PVC ownership and retention

| # | Fact | Label | Source |
|---|---|---|---|
| A1 | `spec.volumeClaimTemplates` creates one PVC per template, named `<template>-<sandbox name>`, owned by the Sandbox. It is kept while the Sandbox is suspended and garbage-collected when the Sandbox object is deleted. The list is immutable after creation | SRC | `agent-sandbox@v1.0.12:api/v1beta1/sandbox_types.go:296-312`; `controllers/sandbox_controller.go:2211-2290` (`reconcilePVCs`) |
| A2 | There is **no** PVC retention policy field and no PVC delete call in the controller; deletion is ownerReference garbage collection only. `shutdownPolicy` (`Delete`/`Retain`) applies to the Sandbox object at expiry, not to the PVC | SRC | same; `sandbox_types.go:370-403` |
| A3 | `operatingMode: Suspended` terminates the Pod and keeps the Sandbox and its volumes; resuming reattaches them | SRC | `sandbox_types.go:238-257` |
| A4 | **Adoption path (corrects STAGE-C4 F7):** if a PVC named `<template>-<sandbox name>` already exists and is **unowned**, the controller adopts it (sets itself as controller owner) only when it carries `agents.x-k8s.io/adoptable=true` or the sandbox-name-hash tracking label. A PVC owned by another controller is refused. After adoption the PVC is owned again, so it is deleted with the Sandbox | SRC | `controllers/sandbox_controller.go:2222-2252`; labels at `sandbox_types.go:167-176` |
| A5 | OpenShell uses only the fixed `workspace` template (S7), so A4 could in principle re-adopt a hand-prepared `workspace-<CR name>` PVC for a same-named replacement sandbox. This is **unsupported by OpenShell** (no retain/restore option in v0.1.9: the driver comment calls the PVC "temporary — will be replaced by snapshotting") and untested | SRC / HYP | `driver.rs:1028-1040` (workspace template comment), template near `:7783`; STAGE-C4 F7 |
| A6 | Externally attached PVCs (OpenShell driver config) are plain `persistentVolumeClaim` volumes on the Pod. Neither OpenShell (get-only RBAC) nor Agent Sandbox adds an owner reference or finalizer to them, so they outlive the sandbox | SRC (inference from RBAC and `reconcilePVCs` scope) | G4; `reconcilePVCs` only touches template-named PVCs |

### 2.4 Kata Containers 4.3.1 and volumes

| # | Fact | Label | Source |
|---|---|---|---|
| K1 | `volumeMounts.subPath` is **not supported** by Kata, per its Limitations page | DOC | `kata-containers@4.3.1:docs/Limitations.md:195-198` |
| K2 | The default shared filesystem for the QEMU runtime is virtio-fs; volumes are served by a host `virtiofsd`. The default build sets `disable_block_device_use := true`, so a PVC filesystem is shared with the guest through virtio-fs rather than hot-plugged as a block device. The `kata-qemu-nvidia-cpu-runtime-rs` class is the exception (`shared_fs = none`, block-based). Which handler RuntimeClass `kata` points at is not recorded | DOC / SRC | `docs/how-to/how-to-use-virtio-fs-with-kata.md`; `src/runtime/Makefile:265,267`; `docs/kata-deploy-runtimeclasses.md:138-158` |
| K3 | Direct block-volume assignment exists only through `kata-ctl direct-volume`, runtime-rs/Dragonball, outside normal Kubernetes PVC flow | DOC | `docs/how-to/how-to-run-kata-containers-with-kinds-of-Block-Volumes.md` |
| K4 | Kata docs list `fsGroup` among settings to set explicitly for guest-pulled images. Whether kubelet's `fsGroup` ownership change on the host mount is honoured through virtio-fs for Longhorn PVCs is shown only for the **default** workspace PVC (the Stage B/C/D sandboxes wrote to it as the sandbox user) | DOC / DEM | `docs/Limitations.md:262-290`; EXP-008 FIND-094..100 |

### 2.5 Longhorn v1.13.0: RWO and RWX

| # | Fact | Label | Source |
|---|---|---|---|
| L1 | RWO volumes attach to **one node**, not one pod: a second pod on the same node mounted the shared volume and `flock` excluded across both pods; a pod on another node stayed Pending with Multi-Attach | DEM | FIND-063 (EXP-005 M2, cluster) |
| L2 | Per-repo Longhorn PVC lifecycle: bind ~3 s, workspace pod Ready ~14 s, cross-node move ~20 s (attachment release ~8 s, new attach ~18 s), PV removed ~11 s after PVC deletion; deleting a PVC under a running consumer is deferred by `pvc-protection`; a missing PVC leaves a pod Pending without affecting others. These are plain runc pods, **not Kata** | DEM | FIND-062 (EXP-005 M2) |
| L3 | Longhorn's CSIDriver sets only `PodInfoOnMount` (no `fsGroupPolicy`), so Kubernetes uses the default `ReadWriteOnceWithFSType`: kubelet applies `fsGroup` to RWO ext4 volumes, **not** to RWX/NFS | SRC | `longhorn-manager@v1.13.0:csi/deployment.go:678` (only `PodInfoOnMount`); Longhorn pvc-ownership page (DOC, via `experiments/exp-005-rwx/RESEARCH.md` §4) |
| L4 | RWX is a regular PVC with `ReadWriteMany`; the share-manager pod (privileged, in the Longhorn namespace) attaches the block volume on its own node and exports it over NFSv4.1; clients mount NFS from a ClusterIP Service. The share-manager runs only while a consumer exists | SRC / DOC | `controller/share_manager_controller.go:481-490,683`; `csi/node_server.go:548-566`; `experiments/exp-005-rwx/RESEARCH.md` §2 |
| L5 | RWX demonstrated on this cluster (one run, two nodes, synthetic repos): flock serialised hydration across nodes; `RENAME_NOREPLACE` unsupported; cross-node visibility of new and rewritten files reached or exceeded the 30 s probe bound; unlocked `O_APPEND` from two clients lost records; small-file Git one to two orders of magnitude slower than emptyDir; deletion produced ext4/JBD2 errors | DEM | FIND-066..070 (accepted at stated scope); #36 open |
| L6 | RWX failover semantics (up to 90 s lock-reclaim grace, 30 s with fast failover, IO pause) are documentation only; no failure injection was run | DOC | EXP-005-RWX RESEARCH §8 |
| L7 | Kata + Longhorn **RWX** (NFS client mount shared into a Kata guest) was never tested. Kata + Longhorn **RWO** was exercised only through the default OpenShell workspace PVC | HYP / DEM | EXP-008 runs |

## 3. Criteria for the comparison

C1 identity/ownership; C2 lazy hydration (REQ-010, no Herdr restart); C3 Git worktrees and agent concurrency; C4 scheduling and attach;
C5 sandbox replacement; C6 Herdr replacement; C7 retention/deletion; C8 backup/recovery; C9 permissions (UID, `fsGroup`); C10 GitOps
fit; C11 security cost and prerequisites; C12 support at the pinned versions.

## 4. Alternatives matrix

Options: **A** shared external PVC with `subPath` per repo or sandbox; **B** one external PVC per repository, attached by name;
**C** sandbox-specific storage *via the default PVC with a retained sandbox* (stop/start, no deletion); **D** separately owned
per-sandbox or per-workspace PVC (owner/GitOps-created, attached by name); **E** clone-on-start into the default per-sandbox PVC and
push; **F** Agent Sandbox native templates/claims; **G** RWX (NFS) workspace volume; **H** ADR-0001's Herdr-resident shared PVC
(reference).

B and D differ only in naming and granularity (per repo versus per sandbox), so they share most cells and are listed together as
**B/D**.

| Criterion | A shared + subPath | B/D external PVC by name | C default PVC, stop/start | E clone + push (default PVC) | F Agent Sandbox claims | G RWX (NFS) | H Herdr shared PVC (ADR-0001) |
|---|---|---|---|---|---|---|---|
| C12 supported at pins | Mount path supported (S4); `subPath` on Kata documented unsupported (K1); needs G1 | Supported, needs G1 + label (S2, G2) | Supported; stop/start admitted from `Error` (FIND-099 n=1) | Supported, nothing extra (S7, S8) | **Not reachable** via OpenShell (S11) | Supported by Longhorn (L4); Kata+NFS untested (L7); needs G1 | Supported (ADR-0001) |
| C1 identity/ownership | One PVC, many tenants; ownership by convention only | PVC name is the identity; owner-created; one workspace-scoped label gate (G2) | Owned by Sandbox CR (A1) | Owned by Sandbox CR (A1) | Would be claim-owned | PVC owned by the user; many pods | One PVC owned by the Herdr StatefulSet |
| C2 lazy hydration | In-sandbox hydrate into a subPath; no new volume | Volume must exist **before** sandbox create (volumes are immutable on a Pod, FIND-061 principle); new repo = new sandbox or owner pre-provisioning | Hydrate in-sandbox (`request-repo` pattern, FIND-058/059 on RWO ext4) | **Same, no prerequisite** | n/a | Hydrate in-sandbox; `rename-fallback`, flock-guarded (FIND-068) | DEM (FIND-058..060) |
| C3 worktrees / concurrency | Several sandboxes on one repo share `.git` over RWO: same node only (L1); `flock` shown for runc pods only, not Kata guests (HYP) | One sandbox per repo is natural; second sandbox on same repo needs same node (L1) and `node_selector` (S10, G1) | One sandbox owns its clone; worktrees absolute-path (FIND-064) stable if `/sandbox/<id>` is stable | Per-sandbox clones: no shared-Git contention by construction; one extra clone per sandbox | n/a | Cross-node possible but visibility lag, `O_APPEND` loss, slow Git (FIND-066/067/069) | Single writer pod, DEM |
| C4 scheduling / attach | RWO pins all sandboxes to one node; driver adds no affinity (S10): Multi-Attach Pending (L1) | RWO attach ~14-20 s on replacement (L2, runc); Kata adds untested latency; node pin only if the PVC is shared | Same node or reattach on resume (A3); no extra constraint | As C | n/a | No node pin for workloads; share-manager SPOF, 90 s grace (L6) | Herdr StatefulSet only |
| C5 sandbox replacement | n/a | **Best:** delete and recreate the sandbox, PVC survives (A6); existing sandbox cannot survive PVC recreate (G3) | Replace = delete: workspace lost (A1). Stop/start keeps it | Same as C; push is the recovery path | n/a | Survives | n/a |
| C6 Herdr replacement | Independent of Herdr | Independent | Independent | Independent | n/a | Independent | Herdr replacement ends agents (ADR-0001) |
| C7 retention / deletion | Deletes by convention, subPath dirs left behind | Explicit and separate (owner deletes PVC; reclaim `Delete` also deletes the Longhorn volume, FIND-062 timings) | Deleted with the sandbox; no retain option (A2, F7) | Same | n/a | RWX teardown not kernel-clean in 1.13.0 (FIND-070) | Whole workspace one unit |
| C8 backup / recovery | One restore unit; no VolumeSnapshotClass or recorded backup target (EXP-005 §1, #33) | Per-volume restore granularity **if** a backup target exists (not recorded) | Same gap | **Git remote is the backup**, covers committed work only | n/a | Same gap + NFS semantics | Same gap (#33) |
| C9 permissions | Kubelet-created `subPath` dirs are root-owned `0750` on first mount (kubernetes behaviour, HYP, not source-checked) vs `runAsNonRoot` | `fsGroup` + `OnRootMismatch` on RWO ext4 (S9, L3). Fresh volume root is root-owned; kubelet chowns on mount (default PVC proof only, K4) | DEM on default PVC | DEM on default PVC | n/a | `fsGroup` not applied to RWX (L3); root `0777` from the share-manager (EXP-005-RWX RESEARCH §4, DOC) | uid 1000 (EXP-005) |
| C10 GitOps | PVC is a static manifest; labels needed | PVC + labels are static manifests; a **dynamic** per-repo PVC needs something to create it (owner, Argo ApplicationSet or a controller) | Nothing new | Nothing new | n/a | StorageClass exists; RWX PVC manifest | StatefulSet template |
| C11 security cost | G1: gateway-wide, widens `user` role (G7) | G1 plus per-PVC label hygiene; any sandbox in the OpenShell workspace can mount an approved PVC read-write | None | None; clone needs a scoped Git credential (EXP-004) and an egress allowance | n/a | G1 + NFS single server | Herdr holds repository data |
| **Verdict** | **Reject** | **Phase 2, only if REQ-010 / retention beyond the sandbox is required** | Fallback for resume, not a workspace strategy | **Recommended now** | **Not available** at the pins | Defer; only if cross-node sharing is required | Unchanged for non-agent use |

## 5. Evaluation notes by criterion

### 5.1 Identity and ownership

- Under E and C the identity is the sandbox: PVC `workspace-<CR name>` is owned by the Sandbox CR (A1, S12). The conversation
  and transcripts live in the same volume (ADR-0002 decision 2), so conversation and workspace share fate. That is **good** for resume
  and **bad** for any plan to keep a workspace across sandbox replacement.
- Under B/D identity is the PVC name plus the `sandbox-attachable-workspace` label (G2). Nothing in OpenShell links a PVC to a
  repository or to a sandbox; that mapping must live in the owner's manifests (HYP, naming convention to be proposed in #73/#74).
- A sandbox in B/D is not owner-linked to the PVC (A6), which is what gives retention, and also why a forgotten PVC is a leak:
  reclaim `Delete` only helps once someone deletes the claim.

### 5.2 Lazy hydration (REQ-010)

- The proven mechanism is staging + `RENAME_NOREPLACE` + per-repo `flock` (FIND-059), idempotent under 8-way concurrency, safe across
  SIGKILL, on RWO ext4. It ran inside a **Herdr pod**, not a Kata sandbox (HYP for Kata/virtio-fs semantics of `RENAME_NOREPLACE`
  and `flock`; the harness already falls back safely, as FIND-068 showed on NFS).
- Hardening before real use is #34 (https, credential helper, free-space check, orphaned helpers, worktrees outside managed ids).
- Per-repo volumes cannot be hydrated "on demand into a running sandbox": a Pod's volume list is immutable and no non-privileged
  route exists (FIND-061). With B/D the new repo means a **new sandbox** (or pre-provisioning). With E or C the new repo is a new
  directory in the existing volume, with no restart.
- Hydration needs the sandbox's network policy to allow the Git remote and a scoped credential. EXP-004 covers the credential
  design; how it is delivered into a sandbox (provider placeholder versus another path) is **not studied here** (HYP/open).

### 5.3 Git worktrees and agent concurrency

- Worktrees store absolute paths with git 2.47.3 (FIND-064). Any remount at a different path breaks them until `git worktree
  repair`. The mount point must therefore be stable (`/sandbox/<id>` under E; a fixed `mount_path` under B/D).
- Two agents on one repository are two sandboxes. Under E each has its own clone and branch: no shared `.git`, no cross-sandbox
  locking, at the cost of extra clone time and space (EXP-005: one 200 MiB clone took 26 s). Under A and B (shared volume) they share
  `.git` and require same-node RWO placement (L1) and a worktree-per-agent discipline. Cross-Kata-guest lock behaviour on one
  virtio-fs share is unmeasured (HYP).
- EXP-009's two sandboxes are **different** workloads (agent plus counter), so no shared repository is needed for the experiment.

### 5.4 Scheduling and attach

- RWO attaches per node (L1) and the driver adds no node affinity (S10). A replacement pod can land on a different node; the old
  attachment must release first (~8 s) and the new one attach (~18 s) (L2, runc pods). The Kata, Longhorn and OpenShell supervisor
  startup path adds to that and was not measured per node move.
- Under E/C the default PVC has the same behaviour, and the only demonstrated replacement path is stop/start on the same CR (FIND-099).
  Whether the scheduler moves it to another node on resume is not recorded.
- An RWO external PVC shared by two sandboxes (A, or two sandboxes on one repo under B) needs `node_selector` (G1) or luck. Use
  `ReadWriteOncePod` for a PVC that must have one writer (Longhorn supports it, `csi/controller_server.go:594`, `requireExclusiveAccess`; HYP for the
  OpenShell admission path, which ignores access mode).

### 5.5 Sandbox replacement and Herdr replacement

- Herdr: under ADR-0002 Herdr does not mount the workspace, so Herdr pod replacement is orthogonal. D1/D2 already show the
  sandbox and its default PVC are unaffected by Herdr events (DEM, n=1 each).
- Sandbox deletion: E/C lose the workspace (A1). B/D keep it. There is no OpenShell retain/snapshot/restore option at v0.1.9 (F7).
- Sandbox "replacement after workload loss" is **not** automatic: FIND-090 shows the sandbox fails closed; recovery is stop/start
  (FIND-099/100) or recreation.
- G3: a **running** sandbox is tied to the PVC UID and labels. Do not relabel or recreate an attached PVC; it ends the agent.

### 5.6 Retention, deletion, backup and recovery

- E/C: retention = lifetime of the Sandbox CR. A stop keeps the PVC; `delete` removes it by garbage collection (A1, A2). With Longhorn
  reclaim `Delete` the volume goes with it (FIND-062 timings).
- B/D: owner-controlled deletion, independent of the sandbox. The sandbox deletion itself leaves the PVC (A6, HYP until observed).
- Backup: no VolumeSnapshotClass exists and no backup target was inspected (EXP-005 §1; #33). Per-repo PVCs do **not** improve
  recovery today (EXP-005 §5.6). For E, the remote is the recovery source for committed work; uncommitted and untracked files have no
  backup in any option (consistent with #33's open crash-consistency question).

### 5.7 Permissions (UID, `fsGroup`)

- Sandbox pods run non-root with `fsGroup` and `OnRootMismatch` (S9). On Longhorn RWO ext4, kubelet applies the group because the
  CSIDriver leaves the default policy (L3). The default PVC path is demonstrated end to end under Kata (DEM, EXP-008).
- For an external PVC: the fresh ext4 root is root-owned; the sandbox's `fsGroup` handling should make it group-writable
  (HYP, same mechanism as the default PVC but unobserved on an externally created volume). The seed init container does **not** run
  for external mounts (S6), so any directory skeleton (HOME, `.claude`, repository roots) must come from the image entrypoint or the
  agent.
- `subPath` directories that do not exist are created by kubelet as root with restrictive modes (Kubernetes behaviour, HYP, not
  source-checked); pre-create them or avoid `subPath`.
- RWX/NFS: `fsGroup` is not applied (L3); the share-manager forces the volume root to `0777` on every start (EXP-005-RWX RESEARCH §4, DOC).

### 5.8 GitOps

- E/C need nothing new: the default PVC is created by the controller. Storage class and size are two gateway values (S7), owner-owned
  in the OpenShell chart values.
- B/D: PVC and labels are ordinary manifests in the owner's GitOps repo, applied by the owner. Herdr and the gateway must **not**
  create PVCs (G4; and the #31 principle that Herdr never holds `pods/create`). Dynamic creation without a controller would be an
  owner action per new repository. Whether Argo CD would prune or health-check hand-labelled PVCs is untested (HYP).
- Turning G1 on is a gateway chart value change plus a gateway restart, entered and left by owner commits; every sandbox created with
  driver config must be deleted before reverting (G6).

## 6. Smallest viable MVP (storage only)

**MVP-S1 (recommended; nothing new to approve beyond ADR-0002 itself):**

1. Each agent sandbox uses the default per-sandbox `workspace` PVC mounted at `/sandbox` (S7). Size and class stay the gateway
   defaults.
2. The agent image (or a tool run in the sandbox) hydrates a repository into `/sandbox/<repo-id>` using the EXP-005 hydration
   pattern, after #34 hardening. Stable path, worktrees beside it with a reserved prefix.
3. Work is made durable by commit and push to the remote. Handoff or replacement of an agent is "clone and continue from the branch".
4. Operational rule: use `sandbox stop` / `start` (FIND-099) for restarts, `delete` only after the push is verified.
5. Herdr holds no workspace volume and no repository data.

What it provides: a persistent workspace and home/session state on the sandbox PVC, the REQ-010 intent as a
directory per repository (as FIND-058 already allowed), REQ-009 and REQ-011 per ADR-0002. It **does not satisfy REQ-004 as worded**
(one shared workspace PVC with home/session state kept separate); ADR-0001 decision 3 also wants agent state distinct from the
workspace, whereas here both share one PVC. Whether to amend REQ-004 for the agent path is an owner decision. What it does not: a per-repository volume,
workspace retention across sandbox deletion, restore granularity, cross-sandbox sharing.

**MVP-S2 (only if the owner needs retention beyond the sandbox; an owner decision plus a later live experiment):**

1. Owner decision on `allow_driver_config = true` for a bounded window (G1, G6) and approval labels.
2. The owner creates one labelled RWO PVC per repository (or per agent), size and class set in the manifest.
3. Sandbox create passes `--driver-config-json` mounting the PVC read-write at `/sandbox/<repo-id>` (no `subPath`), **and** a second
   mount (another PVC, or the same PVC with `subPath`) for the agent's HOME and transcripts, because S6 removes the default PVC.
4. Recreate the sandbox to change image or after loss, reusing the PVC. Never relabel or recreate the PVC while attached (G3).

S2 is materially larger than S1: a gateway security-policy change, a second persistence surface for agent state and the Kata `subPath`
uncertainty (K1). It also does not remove the need for push as a backup.

## 7. Prerequisites and owner-approval items

| # | Item | Needed for | Status |
|---|---|---|---|
| P1 | ADR-0002 accepted (or the experiment proceeds with it Proposed, per EXP-009 §5) | S1, S2 | owner |
| P2 | **`allow_driver_config = true` and approval labels**: gateway-wide flag, a gateway restart, widens Herdr's `user` role and any CLI-login holder (G7); owner-managed PVC labels; reversal procedure (delete all driver-config sandboxes first, G6) | S2 only | **owner approval required; not requested here** |
| P3 | Hardened hydration tool (#34): https source, scoped credential helper (EXP-004), free-space check, helper-process cleanup, reserved worktree prefix | S1 and S2 | open |
| P4 | A way to deliver a scoped Git credential and network allowance into a sandbox (provider/policy design; not covered by this study) | S1 and S2 | open (cross-check #73, #77) |
| P5 | Backup target or VolumeSnapshotClass and a restore test (#33) | any claim of recoverability | open |
| P6 | Record the running gateway's `workspace_mode`, `workspace_storage_class`, `workspace_default_storage_size`, `allowDriverConfig` and the Kata RuntimeClass handler (read-only gateway config / RuntimeClass inspection) | to settle S12, K2, G1 | owner-run read-only check, not done here |
| P7 | Capacity: each sandbox is one 3-replica Longhorn volume at the gateway default size | two-sandbox run | capacity check in EXP-009's capacity stop (§3.1 of the design) |

## 8. Risks

| ID | Risk | Source of the concern | Mitigation / owner |
|---|---|---|---|
| R1 | Unpushed work lost on sandbox deletion (E/C) | A1, A2, F7 | push before delete, use stop/start; consider S2 later |
| R2 | `allow_driver_config` widens the already broad Herdr credential and is gateway-wide, not per sandbox | G1, G5, G7 | keep off in EXP-009; bounded window if ever enabled; ADR-0002 alt F (attach-only broker) |
| R3 | Mounting below `/sandbox` silently drops the default PVC and the seed, losing agent state (transcripts) | S6 | document in any design that uses driver config; mount HOME/state on a PVC explicitly |
| R4 | Kata `subPath` unsupported (DOC) and Kata + external PVC unobserved | K1, L7 | avoid `subPath`; test one PVC mount first |
| R5 | RWO single-node attach and no affinity from the driver: second consumer Multi-Attach Pending | L1, S10 | one writer per PVC; `ReadWriteOncePod`; `node_selector` only if G1 |
| R6 | Relabelling or recreating an attached PVC kills the agent; recreated PVC cannot be reused by an old sandbox | G3 | procedure rule |
| R7 | Longhorn RWX issues (stale visibility, `O_APPEND` loss, slow Git, teardown errors) | FIND-066..070, #36 | do not use RWX for Git until #32/#36 are resolved |
| R8 | Per-sandbox default PVC size is gateway-wide; one clone per sandbox multiplies space and time | S7, EXP-005 | read-only capacity check for the two-sandbox case; any change to the gateway default is a separate owner proposal |
| R9 | Orphaned PVCs from external ownership (B/D) | A6 | owner inventory, label scheme |
| R10 | No backup target; uncommitted state unrecoverable | EXP-005 §1, #33 | do not claim recovery |
| R11 | Agent Sandbox PVC adoption (A4) could be misused to claim an unrelated unowned PVC if it has the tracking label | A4 | name and label discipline; not used by this plan |
| R12 | Upstream churn: OpenShell 0.1.x notes a future snapshot/restore replacement of the default workspace | F7 | revisit at upgrade |

## 9. Minimal future experiment (proposal, not authorized)

Riskiest hypotheses, in order: **H-1** an external, labelled RWO Longhorn PVC mounts correctly into a **Kata** sandbox and is
writable by the sandbox user without `subPath` (K1, K4, L7); **H-2** a deleted-and-recreated sandbox re-attaches the same PVC and the
data survives (A6, G3); **H-3** mounting below `/sandbox` loses agent state unless HOME is also mounted (S6).

**EXP-009-W1 (live, one sandbox, only after owner approval of P2 for a bounded window):**
- One pre-created PVC (small size, existing `longhorn` class, labelled; counter image, no provider, no model, no spend).
- Create sandbox S-W1 with the PVC mounted at `/sandbox/work/<id>` read-write (no `subPath`) plus the default behaviour disabled
  as per S6; write a nonce file and a Git repository; record uid/gid, `stat`, `fsGroup` result and attach time.
- Delete the sandbox, verify the PVC survives, create S-W2 with the same PVC, read the nonce, run `git fsck`.
- Negative controls: the same create with an unlabelled PVC must be refused; with the label removed while running, record the
  suspension (G3); a `subPath` mount recorded as an observation (K1).
- Steps: S1 baseline PVC state, mount, replace, cleanup; STOP if capacity or Kata gate fails; budget: no model spend; cleanup deletes
  sandboxes first, then removes the labels, then the PVC, then verifies PV and Longhorn volume absence (G6 order).

This can be run as an optional **extension** of the E2 run or a separate short run; it does not change the two-sandbox design. If the
owner declines P2, the study stays at S1 and the only open item is the Kata default-PVC behaviour already demonstrated.

## 10. Implications for ADR-0002 and EXP-009

**ADR-0002 (proposed text for the drafting agent; no change made here):**

1. Decision 5 (workspace lifecycle) can be tightened from "not decided" to: *the integrated MVP uses the per-sandbox default PVC and
   Git push for durability (MVP-S1); per-repository PVCs and retention beyond the sandbox are a deferred, owner-gated option
   (MVP-S2, requiring `allow_driver_config`)*. Keep it labelled P (proposal).
2. State that **Herdr does not mount the agent workspace**, so ADR-0001 decision 3 (shared workspace PVC) no longer applies to agents
   and FIND-061 does not constrain the design. The ADR already says decision 3 is "revisited"; make the reason explicit and keep
   Herdr's own state PVC.
3. Add to Security limitations: `allow_driver_config` is gateway-wide and widens role `user` (G7); it is **not** enabled by this ADR.
4. Add to Failure domains: *sandbox deletion loses the default workspace PVC (HYP-from-source, observed on cleanup in Stage B/C)*; *a
   running sandbox with an external PVC fails closed if the PVC is relabelled or recreated (SRC, G3)*.
5. Add Alternatives (local letters; ADR-0002 alt J, K, L and M respectively): B/D (external PVC), A (shared + `subPath`, rejected), G (RWX, deferred), F (Agent Sandbox native claims: not
   reachable through OpenShell v0.1.9, S11).
6. Revisit trigger: OpenShell adds a retain/snapshot option for workspaces, or an owner requirement for workspace retention appears.

**EXP-009 design (`docs/experiments/09-multi-sandbox.md`):**

1. **E0 is largely discharged by this study.** Section 2.1-2.3 confirm K10 at the pin: PVC-by-name only, `allow_driver_config` gate,
   labels `openshell.ai/sandbox-attachable` and `...-workspace`, `read_only` defaults to true, a mount below `/sandbox` replaces the
   default PVC. Add the corrections the draft lacks: mounts below `/sandbox` **remove the default PVC and seed** (S6); a running
   sandbox is **suspended** if its PVC label or UID changes (G3); the default-PVC name depends on `workspace_mode` (S12); no node
   affinity (S10).
2. **Keep both sandboxes on default per-sandbox PVCs** (matches §3.1). The two sandboxes are separate PVCs, so there is no RWO
   co-location constraint. Add a capacity note: two Longhorn volumes plus Herdr's volumes (P7).
3. Add two **recorded-only** observations to the E2 run, both read-only and already cheap: each sandbox's PVC name, owner reference
   and storage class (to settle S12/A1), and, at cleanup, that each PVC disappears with its sandbox (F1/A1, expected, previously
   observed in Stage B/C cleanup).
4. **OD-9a result:** the offline study finds no reason to enable `allow_driver_config` in EXP-009. Recommend the owner record
   "not enabled in EXP-009" and decide separately on EXP-009-W1 (section 9).
5. Do not add a shared-workspace or repository-hydration criterion to E2: hydration inside the sandbox is a Phase-2 item (P3, P4).
   If the owner wants workspace evidence in the bundled run, the cheapest addition is S-B writing a nonce and a small Git
   repository to its default PVC, with the same nonce read after each Herdr event (continuity of volume content, no new component).

## 11. What remains hypothesis

- External-PVC mount into a Kata sandbox, `fsGroup`/ownership on externally created volumes, `subPath` under Kata (H-1, K1, K4, L7).
- Whether a deleted sandbox leaves an externally attached PVC untouched, and that a replacement sandbox can reuse it (A6, H-2).
- RWO node placement on sandbox resume or replacement, and its timing under Kata.
- Cross-sandbox `flock`/Git behaviour on a shared virtio-fs-backed volume.
- Git credential delivery and egress for in-sandbox hydration (P4).
- Live `workspace_mode`, `allowDriverConfig`, Kata handler and Kata runtime version (P6).
- Backup and crash-consistent restore (#33); RWX failover and teardown (#32, #36).

## 12. References

- Repository: `docs/experiments/05-repository-storage.md` (FIND-058..065); `experiments/exp-005-rwx/RESULTS.md` and `RESEARCH.md`
  (FIND-066..070); `experiments/exp-008/STAGE-C4-PROPOSAL.md` §3; `docs/decisions/ADR-0001-trusted-mvp.md`; the proposed
  `docs/decisions/ADR-0002-openshell-owned-execution.md`; `docs/experiments/09-multi-sandbox.md`.
- Upstream (read at the tags above): `NVIDIA/OpenShell@v0.1.9` `crates/openshell-driver-kubernetes/src/{driver.rs,resource_admission.rs,config.rs,image_update.rs}`,
  `crates/openshell-core/src/{driver_mounts.rs,resource_admission.rs}`, `deploy/helm/openshell/{values.yaml,templates/role.yaml,templates/clusterrole.yaml}`,
  `docs/how-it-works/sandboxes/{runtimes.mdx,overview.mdx}`, `docs/how-it-works/gateways/configuration.mdx`, `rfc/0006-driver-config-passthrough`;
  `kubernetes-sigs/agent-sandbox@v1.0.12` `api/v1beta1/sandbox_types.go`, `controllers/sandbox_controller.go`;
  `kata-containers/kata-containers@4.3.1` `docs/Limitations.md`, `docs/kata-deploy-runtimeclasses.md`, `src/runtime/Makefile`;
  `longhorn/longhorn-manager@v1.13.0` `csi/deployment.go`, `csi/node_server.go`, `controller/share_manager_controller.go`.
