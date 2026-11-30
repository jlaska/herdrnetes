# EXP-008 Stage D: Kata Containers runtime compatibility gate for D1

Agent-generated, 2026-11-30. **Not approved; no decision is accepted here.** Tracking: issue #39. This is a narrow compatibility
check of the mechanisms D1 depends on. It is not a Kata experiment series. No sandbox, pod, RuntimeClass, Talos, Cilium or OpenShell
change was made. Nothing was created to "prove" Kata execution.

Labels: **LIVE** = read-only `kubectl get` and existing Prometheus/kube-state-metrics, 2026-11-30. **GITOPS** = homelab `main`
including #1304 (merged 2026-11-29T23:08:56Z) and #1305 (merged 2026-11-30T02:14:10Z). **SRC** = OpenShell v0.1.9 source.
**REPO** = this repository. **INF** = inference. No hostnames or addresses are recorded.

## 1. Actual runtime configuration

| Layer | Status | Evidence |
|---|---|---|
| Kata configured in GitOps | **CONFIRMED** | GITOPS: RuntimeClass `kata` (handler `kata`, overhead 250m / 2200Mi); openshell values `server.defaultRuntimeClassName: kata`; Talos schematic with the Kata extension. #1305 removed the temporary pilot `nodeSelector` |
| Kata deployed and available | **CONFIRMED** | LIVE: RuntimeClass `kata` created 2026-11-29T23:09:09Z, no `scheduling` block. All three nodes run Talos v1.14.6 / containerd 2.3.7 with label `extensions.talos.dev/kata-containers=4.3.1`. Argo `tallon-iv-kata-runtimeclass`, `tallon-iv-openshell` and `tallon-iv-cilium` are Synced/Healthy |
| Kata selected in the OpenShell workload configuration | **CONFIRMED** | LIVE gateway ConfigMap: `[openshell.drivers.kubernetes] default_runtime_class_name = "kata"`, `allow_driver_config = false` (callers cannot override driver config). Gateway pod restarted at 23:09:23Z, 14 s after the RuntimeClass was created |
| Kata execution observed | **CONFIRMED at pod-spec level** | LIVE `kube_pod_runtimeclass_name_info`: the owner's probe workload pods `exp008d--exp008d-probe-pos` and `default--exp008d-probe-neg` (2026-11-30, about 16:28–16:31Z) had `runtimeclass_name=kata` and RuntimeClass pod overhead applied; both reached `SandboxReady`, their `agent` containers ran about 150 s, and they were killed cleanly on delete. In-guest evidence (guest kernel, kata-agent) was not captured; the Talos API was not used |

**Topology under Kata (LIVE).** Each sandbox is a `Sandbox` CR (agents.x-k8s.io) that creates:

- a **workload pod** `<workspace>--<name>` in namespace `openshell`, with init containers `openshell-sandbox-bootstrap` and
  `workspace-init`, regular container `agent`, label `openshell.ai/boundary-role=workload`, and **RuntimeClass `kata`**;
- a separate **supervisor pod** `os-supervisor-<uuid>`, with container `supervisor`, label `boundary-role=supervisor`, and **no
  RuntimeClass (runc)**. SRC: the driver has separate `default_runtime_class_name` and `supervisor_runtime_class_name` settings.

The supervisor/workload split and its NetworkPolicies (`openshell-sandbox-supervisors`, `openshell-sandbox-workloads`, 30 days old)
**predate** Kata. The D1 harness already keys on it (`d1/staged1.sh:283`, labels `boundary-pair`/`boundary-role=workload`).

**Unchanged runtimes (LIVE).** Gateway `openshell-0`: no RuntimeClass. The existing Herdr pod `herdr-0` (`herdrnetes-exp`): no
RuntimeClass. The D1 Herdr StatefulSet template sets none, so the D1 Herdr pod runs under runc as designed.

**Cluster-wide side effect (GITOPS + LIVE).** #1304 also set Cilium `socketLB.hostNamespaceOnly: true` (live
`bpf-lb-sock-hostns-only=true`, `kube-proxy-replacement=true`), "required for Kata guests to reach ClusterIP Services". This moves
ClusterIP translation for **every** pod, including the runc Herdr pod, from connect time to per-packet. Kubernetes NetworkPolicy is
still enforced (`enable-policy=default`). INF: policy is evaluated on the post-translation backend identity, so the D1
`podSelector` rule for the gateway and the IdP `ipBlock` should behave as before. **Not observed**: a runc pod in a policy-restricted
namespace reaching the gateway Service after this change.

## 2. Compatibility with D1 mechanisms

| Area | Finding |
|---|---|
| Lifecycle | Create → `SandboxReady` → delete observed under Kata for two probes (LIVE). The probes ran no exec, SSH, PTY or attach. A container restart stays inside the same pod VM; pod loss means a new VM and a new pod UID (INF). **D1 does not restart the gateway** (PROTOCOL §3 step list), so gateway-restart survival is not a D1 dependency. It was shown only under runc (FIND-088/089) |
| Process identity | `WXS[ident]` (`d1/lib.sh:242`) reads `/proc/<pid>/stat` through `kubectl exec` into the workload container. Under Kata this is the guest PID namespace and guest-boot-relative start ticks. Both stay self-consistent for one container lifetime. The identity is a tuple (pid, start ticks, launcher nonce, pod UID, `main_process_started_at_ms`). A VM restart changes the nonce, pod UID and boot clock, so it is detected. No host-PID assumption exists in the harness (no crictl, nsenter, hostPID). Start ticks must not be compared across pods; the harness does not do so |
| Resource names | `containers[0]` = `agent` (init containers are separate). The labels match. The harness does not parse pod names |
| Attachment | `sandbox connect` goes gateway → supervisor pod (2222) → workload (5500), the pre-existing path. Only the workload hop and the PTY are inside the guest. `kubectl exec` now goes through kata-agent; `stty -F /proc/<pid>/fd/0` (`WXS[ptysize]`) depends on guest `/proc` and devpts. **Not exercised under Kata** |
| Storage | Longhorn workspace PVC provisioned, attached and used by the Kata pod (LIVE). The image was pulled by digest by the host containerd |
| Network | The sandbox NetworkPolicies are unchanged. The socketLB change is §1. D1's own policies (default-deny, DNS, gateway pod, optional IdP `ipBlock`) are unchanged in text |
| Cleanup | Discovery (`sbx_discover`, `d1/lib.sh:366`) keys on the OpenShell sandbox list and labels, and is runtime-independent. After the probes no CR, PVC, PV, workload or supervisor pod remained (LIVE). VM teardown on the node cannot be observed via Kubernetes |
| `ptrace_scope` | #1305 already removed the Talos `ptrace_scope=1` relaxation in GitOps. Rationale: the task-memory probe runs inside the workload, now in the guest. Live node sysctl not read (Talos API not used). INF: the 150 s probe runs without a `Failed` workload support the rationale (under runc the same failure appeared about 2 s after start, `k8s/README.md:77`). **Cleanup note only:** nothing further to remove; record whether the Talos machine config was re-applied |

## 3. Impact on existing evidence

| Stage D assumption | Earlier evidence (runc unless stated) | Kata impact | Additional verification needed | Verdict |
|---|---|---|---|---|
| Sandbox launches successfully | Stage C `c0-create` Ready (stage-c/README.md:193); FIND-091b | Probe launches under Kata observed (LIVE) | The counter image with the D1 argv: D1 `create` step | **PENDING D1** |
| Process survives gateway restart | FIND-088/089 | Not measured under Kata. INF: unchanged (gateway-side, VM independent of gateway) | None for D1; D1 does not restart the gateway | **Not a D1 dependency** (unmeasured under Kata) |
| Stable process identity | Stage B/C pid/start/nonce; FIND-090 | Guest PID namespace and boot clock; the tuple remains valid and comparable within one pod | Baseline `ident` at `create`, re-read at `ctl`/`t1` | **PENDING D1** |
| SSH/PTY attachment | Stage A/C reattach; D0 offline | exec via kata-agent, guest PTY and the 5500 hop never exercised under Kata | D1 `ctl` (manual `hn-attach`) and `t1` | **PENDING D1** |
| Network isolation | `k8s/networkpolicy*.tmpl`; FIND-092 to 095 | Policies unchanged; the ClusterIP datapath changed cluster-wide | D1 `pre`/`herdr` reachability and `t8` egress probe | **PENDING D1** |
| Cleanup/resource discovery | Stage B/C cleanup CLEAN | Discovery runtime-independent; probe deletion left no residue (LIVE) | D1 `cleanup` plus a read of `openshell`-namespace pods/PVCs | **PASS** (discovery); VM teardown unobservable |

The owner-verified OIDC role, workspace membership and cross-workspace authorization results (d1-setup.md §6) are gateway functions
and remain valid. No row is BLOCKED.

## 4. Stop conditions

| Condition | Hit? | Basis |
|---|---|---|
| Intended Kata runtime cannot be confirmed | No | §1, four layers confirmed |
| Pods unexpectedly use a different runtime | No | Workload = kata; supervisor, gateway and Herdr = runc, consistent with config. Whether the supervisor should also run under Kata is an owner design choice, not a D1 issue |
| Required sandbox operations unsupported | Not shown | exec/PTY/attach not yet exercised (PENDING D1) |
| Identity measurements no longer comparable | No | §2 |
| Network isolation materially differs | Not known | socketLB change noted; D1 measures reachability and egress |
| Cleanup guarantees no longer hold | No | §2 |
| Runtime change requires cluster or Talos changes | No | Already in place; nothing requested |

## 5. Verdict and recommendation

**Kata gate: PASS for configuration and selection; PENDING D1 for exec/PTY/attach, identity and network under Kata. Not BLOCKED.**

Recommendation: **keep the D1 plan.** D1 exercises exactly the unmeasured mechanisms in its first live steps (`create` baseline
identity, `ctl` manual `hn-attach`, `t1`–`t3`), before any Herdr image transition. D1 is synthetic and spends nothing, so an early
failure costs one STOP plus guarded cleanup. A separate Kata preflight sandbox is therefore not proposed by default.

Proposed for owner decision:

1. **Kata early-stop gate inside D1 (recommended).** After `create`, record the workload pod's `runtimeClassName` and STOP unless it
   is `kata`; the baseline `ident` and a `ptysize` read must succeed before `ctl`. This needs a small reviewed harness change: one
   read-only `kubectl get` field and one assertion at `d1/staged1.sh:283`, plus a test. It belongs in the follow-up D1 harness PR
   (see d1-preflight.md), not in PR #56.
2. *Alternative, only if the owner prefers it:* a one-sandbox bounded preflight through the existing harness steps `pre` → `apply` →
   `herdr` → `create` → `cleanup` (no Herdr image transitions), about 10 minutes, the same digests and workspace. It needs its own
   owner authorization because it creates a sandbox.

Optional, non-blocking observations to add to the D1 report: the agent container `restartCount`, guest-versus-host clock skew, and an
`openshell`-namespace pod and PVC listing after cleanup.
