# EXP-008 Stage D1 protocol (synthetic counter) and D2 reuse plan

Status: **D0 only.** The harness is built and tested offline; nothing here has run against a cluster. D1 needs a
separate owner approval (proposal section 6.2). All statements about live behavior are **proposals** until observed.

Evidence labels used below: `[S]` source-derived, `[P]` proposal, `[I]` inferred, `[U]` unverified in D0.

## 1. What D1 answers

D1 runs a synthetic counter agent behind an actual Kubernetes Herdr, with no model and no spend. It de-risks automatic
reattach, input-lease timing and the Herdr upgrade path before D2 spends any money.

Progress and identity are measured with counter ticks and process identity, not with a Claude ledger:

| Element | Source |
|---|---|
| counter `pid`, `/proc/<pid>/stat` start time, launcher `nonce` | fixed exec script in the workload pod (`WXS[ident]`) |
| workload pod UID | `kubectl get pod` |
| `GetSandbox` `main_process_started_time` | `openshell sandbox get -o json` |
| progress | `COUNT n=<N>` rows in `counter.log` inside the Herdr-absent window; `n` must be strictly consecutive |

Any element that differs from the baseline is an identity change: the event is **Lost** and the run stops.

## 2. Preconditions (owner)

All of these are owner steps. The harness never creates, reads or deletes a credential.

1. Approval record for D1 on issue #39, and `$HX/owner-approval-d1` (non-empty) for `--live`. `HX` defaults to `~/.cache/hxd`.
   **Network preflight only:** `--live --net-only` with the owner's record `~/.cache/hxd/owner-approval-d1-net-<RUN>` (d1-preflight.md §3.3a).
   It binds RUN, revision, context, kube-system UID, the site file and a UTC window of at most 4 h, and permits only `pre`, `apply`, `net dns`,
   `idp`, `net verify`, `cleanup` and `report`. It never reads `owner-approval-d1`, and plain `--live` never reads it.
2. Images built and digests recorded (image agent): **H_A** (Herdr 0.9.4), **H_B** (0.9.5, the baseline), **H_B2** (a digest-only rebuild of H_B).
   In-pod tools the harness scripts need, checked in the local `exp008d-herdr:hB-r1` image under `--network=none`: bash, sh, find, grep, sed, awk (mawk), tr, cat, tail, ls, wc, sleep, timeout, date, printenv, stty, ps, pidof and `script` (util-linux) are present. `jq` and `python3` are absent and are **not** used in-pod (jq runs on the workstation only). bash `/dev/tcp` works for the egress probe.
   Exported as `IMG_HA`, `IMG_HB`, `IMG_HB2` (`name@sha256:<64 hex>`). **Published 2026-11-30 (D-5) and verified read-only by the agent; use exactly these
   registry digests** (VERSIONS.md §2b). Never use a tag or a local manifest digest:
   ```
   export IMG_HA=ghcr.io/jlaska/herdrnetes-herdr@sha256:10f5f46bc1073dcceb9cc589a7156c4ea28442ca7571ff8b400f161c05ef0e51   # H_A, Herdr 0.9.4
   export IMG_HB=ghcr.io/jlaska/herdrnetes-herdr@sha256:86a908aac3b7edfceb70b07a3aa39aba2ce932201eca472d176f89d4f69985a6   # H_B, 0.9.5 (baseline)
   export IMG_HB2=ghcr.io/jlaska/herdrnetes-herdr@sha256:6fe2af925e8420c0fcbe25fe5e14e28590c28b6c6b6c92558baf7f2bb9ef66c3  # H_B2, digest-only control
   ```
   The `d1/lib.sh` defaults are all-zero placeholders, which live mode refuses. `HERDR_IMAGE`/`P3_IMAGE` are derived from `IMG_HB` by the harness.
3. The run-scoped gateway credential **Secret** in the scratch namespace, referenced by name (`CRED_SECRET`). The manifest does not contain it.
   The owner creates it after `net verify` (the namespace exists from `apply`) and before `herdr` (which checks it by name and never reads it).
   Its `env` file holds `OPENSHELL_OIDC_CLIENT_SECRET`, `OPENSHELL_GATEWAY=<POD_GATEWAY_NAME>` and `OPENSHELL_WORKSPACE=exp008d`, and nothing else
   (`OPENSHELL_SYSTEM_GATEWAY_DIR` now comes from the pod env; if present in the file it must equal `/etc/openshell-d1`). The `herdr` step checks this.
3a. **Gateway bootstrap inputs (non-secret; d1-preflight.md §3.1).** The owner places, in `$HX/d1-gateway/` (outside the repository), exactly:
   `metadata.json` (the OpenShell gateway registration as the D1 pod must see it: `name` = `POD_GATEWAY_NAME`, `auth_mode` `oidc`,
   `gateway_endpoint` = `https://<GATEWAY_SVC_DNS>:8080`, issuer, client id, audience, scopes including `groups`), `ca.crt` (the PUBLIC CA that signs
   the gateway server certificate) and `server.crt` (the gateway's PUBLIC server certificate, used only to verify the chain and that it covers
   `GATEWAY_SVC_DNS`; never packaged). Any other file is refused. `pre` validates them with `k8s/gateway-config.py` against the site values
   `POD_GATEWAY_NAME`, `OIDC_EXPECT_ISSUER`, `OIDC_EXPECT_CLIENT_ID`, `OIDC_EXPECT_AUDIENCE` and renders the run-scoped, immutable ConfigMap
   `exp008d-gateway-config` (keys `metadata.json`, `ca.crt` only). `apply` creates it in the run namespace. It is mounted read-only at
   `/etc/openshell-d1` (`OPENSHELL_SYSTEM_GATEWAY_DIR`) in the Herdr and P3 pods, with `HN_ATTACH_MTLS_DIR=/etc/openshell-d1/gateways/<gw>/mtls`.
   `openshell-client-tls` and every private key are never used: with OIDC the v0.1.9 CLI needs only `ca.crt` (`OS/crates/openshell-cli/src/tls.rs`
   `sdk_client_config`). Validation refusals print reason codes only, never file content. `gateway_port` must be 8080.
   **Verification stages** (d1-preflight.md §3.1a): (1) *offline* at `pre`: `server.crt` chains to `ca.crt` and covers `GATEWAY_SVC_DNS`;
   (2) *in-pod preflight* at `herdr`: file checks only (mounted metadata/CA equal the validated files; the credential selects that gateway). They
   do **not** establish TLS or OIDC, and no `openshell` command runs in the pod at `herdr`; (3) *live TLS + OIDC*: the first `hn-attach`
   execution (the manual attach in `ctl`, after `create` and the Kata gate, under the D1 authorization) performs the first `gateway login`
   and the first gateway connection.
4. **Operator route (O-3, owner-defined).** Operator-side `sandbox create/delete/get/list` may reuse the Stage C operator route. Nothing the Herdr pod
   (or the P3 pod) uses may be a loopback port-forward or any tunnel: the pod's gateway endpoint must be the in-cluster Service, checked at `pre`
   and read back from the pod. The harness also refuses a loopback `OPERATOR_GW_ENDPOINT`.
5. H_A (Herdr 0.9.4) approval for D1 (`H_A_APPROVED=1`); otherwise `t6` and `t5b` are recorded NOT RUN.
6. `$HX/site-d1.env` with `GATEWAY_SVC_DNS`, `GATEWAY_NS`, `GATEWAY_POD_LABEL_KEY/VALUE`, `CRED_SECRET`, `CTX`, `KUBECTL_BIN`,
   `OPENSHELL_BIN` (pinned CLI, sha256 checked by the owner), `PIN_KUBE_SYSTEM_UID`, `PROBE_HOST`, `POD_GATEWAY_NAME`, `OIDC_EXPECT_ISSUER`,
   `OIDC_EXPECT_CLIENT_ID`, `OIDC_EXPECT_AUDIENCE`. No internal names go in the repository. Neither `IDP_CIDRS` nor `IDP_CIDR` is a site
   value: the IdP addresses are measured pod-side by `net dns`, and the owner passes the exact set to the `idp` step only (environment,
   that step only; `site-d1.env` refuses both under `--net-only`, and full D1 refuses `IDP_CIDRS` from a sourced site file).
7. An isolated OpenShell CLI registration `exp008d` (owner login) reaching the gateway by a route that is **not** loopback or a tunnel.
8. GitOps freeze as in Stage C if the owner requires it.
9. **OpenShell workspace `exp008d` (pre-D1 correction, `reports/pre-d1-readiness.md` §5).** The v0.1.9 CLI falls back to `default` silently
   when neither `--workspace` nor `OPENSHELL_WORKSPACE` is set (`OS/crates/openshell-cli/src/main.rs:466-477`). Therefore:
   - the owner has created the logical workspace `exp008d` and added the Herdr service principal to it with role `user` (and to no other workspace);
   - the harness is started with `D1_WORKSPACE=exp008d` exported (required in every mode; anything else, or a `site-d1.env` that changes it, exits 2).
     The approved name is the constant `D1_APPROVED_WORKSPACE` in `lib.sh`; a different name is a reviewed code change;
   - the credential Secret's `env` file contains exactly one line `OPENSHELL_WORKSPACE=exp008d`. `hn-attach` refuses (exit 2, no gateway call)
     a missing, duplicated or conflicting value and any name other than its pinned `exp008d`, and passes `--workspace` explicitly on `sandbox get` and `sandbox connect`.
     The `herdr` step checks this independently in the pod (`credws`: booleans only, never file content), the `create` step checks it again
     immediately before the mutation, and either STOPs on a mismatch;
   - the read-only gateway metadata (`OPENSHELL_SYSTEM_GATEWAY_DIR`) requests scopes that include `groups` (Authentik emits the `groups` claim,
     the gateway's `roles_claim`, only for that scope). `hn-attach` and the D0 images must be rebuilt with this `hn-attach` before D1.

## 3. Run sequence

`staged1.sh [--dry-run|--stub-exec|--live] <RUN> <step> [arg]`; the default is `--dry-run`. Each mutating step is single-attempt.
After a STOP (exit 3) only `cleanup` and `report` run.

**Revised order (this PR).** Each item maps onto a step boundary; items 4, 6 and 11 are owner actions.

| # | Action | Step |
|---|---|---|
| 1 | Verify target cluster (kube-system UID pin, context) and run identity (`RUN`, approval file, workspace `exp008d`) | `pre` |
| 2 | Render the approved manifests; validate the owner's gateway inputs; render the gateway ConfigMap and the netcheck pod | `pre` |
| 3 | Create the disposable namespace and the default-deny + DNS/gateway NetworkPolicies | `apply` |
| 4 | Populate the run-scoped gateway metadata/CA ConfigMap from the owner's validated `$HX/d1-gateway` inputs | `apply` (inputs owner-supplied, item 3a) |
| 5 | Bounded network reachability preflight: measure pod-side IdP DNS; apply the IdP policy for the owner-selected `IDP_CIDRS` (exact /32 set equal to the measured set); re-verify each address | `net dns` → `idp` → `net verify` |
| 6 | Privately create the run-scoped credential Secret | OWNER (d1-preflight.md §4) |
| 7 | Create the D1 Herdr workload | `herdr` |
| 8 | Verify credential (perm, workspace), gateway metadata, CA and workspace prerequisites in the pod (file checks only; TLS/OIDC are first exercised by the first `hn-attach` in `ctl`) | `herdr` (`credperm`, `credws`, `gwcfg`) |
| 9 | Create the one D1 sandbox | `create` |
| 10 | Verify Kata RuntimeClass, baseline process identity and PTY size; STOP before `ctl` on any failure | `create` (Kata gate) |
| 11 | Continue only under a separate D1 execution authorization | `ctl` onward |

`live` mode enforces the order: `herdr` STOPs unless `net verify` passed in this run, and no step after `create` runs unless the Kata gate
record says `verdict=pass`. A run that ends after item 5 (network preflight only) is cleaned up with `cleanup` and does not count as a D1 attempt.

| # | Step | Does | Gate |
|---|---|---|---|
| 0 | `pre` | endpoint refusal (in-cluster Service only, port 8080, never loopback or a tunnel), cluster pin, pre inventory, manifest render with H_A | endpoint and pin must pass |
| 1a | `apply` | `kubectl apply` of the namespace, NetworkPolicy and the gateway ConfigMap `exp008d-gateway-config` | |
| 1n | `net dns` | one netcheck pod (no Secret/ConfigMap/token, 60 s deadline): pod-side IdP DNS answer, gateway Service 8080, unrelated external 443; deleted and verified gone | gateway ok, external blocked, IdP blocked (no IdP policy yet) **for the host and for each pod-resolved address** (`idp_ip_443 <addr> blocked`), 1..8 canonical public pod-resolved addresses |
| 1i | `idp` | `IDP_CIDRS=<a>/32[,<b>/32...]` (owner-selected from `obs/net-dns.txt`; environment, this step only) applied as `networkpolicy-idp`: one `ipBlock` per address, TCP 443 only; validated set recorded in `obs/idp-cidrs.txt` | every entry an IPv4 /32, public (no RFC1918/CGNAT/loopback/link-local/multicast/reserved; TEST-NET refused live), no duplicates, ≤ 8, and the set **equals** the pod-resolved set (no missing, no extra); never inferred from workstation DNS. Full D1 only: legacy `IDP_CIDR` (/24..32 covering every address) is still accepted; `--net-only` refuses it |
| 1v | `net verify` | the same pod again; then **owner creates the Secret** | IdP host 443 ok **and every approved address 443 ok** (`idp_ip_443 <addr> ok`), pod-resolved set still **equal** to the approved set (a changed or added address is a STOP, never a policy extension), gateway ok, external still blocked. TCP reachability only, not TLS or OIDC |
| 1b | `herdr` | `net verify` passed (live), Secret and ConfigMap present (by name), apply StatefulSet, rollout, reads back `HN_GATEWAY_ENDPOINT` from the pod and re-checks it; **credential-file preflight** (below); **gateway bootstrap preflight** `gwcfg` (mounted `metadata.json`/`ca.crt` sha256 equal the validated inputs, read-only, nothing else in the registry or `mtls/`, env paths, credential selects the same gateway and carries no unexpected key). File checks only: **no** gateway connection, TLS or OIDC happens here | Kubernetes readiness only; **not** evidence about sessions, TLS or authentication |
| 2 | `create` | `openshell sandbox create` of the pinned counter (no provider, no model); records sandbox id, workload pod, policy hash, baseline identity; **Kata early-stop gate**: the one workload pod (same UID, `boundary-pair` = sandbox id, role `workload`) has `spec.runtimeClassName` exactly `kata`, baseline identity captured, `ptysize` read succeeds; `obs/kata-gate.txt` | id and pod discovered; Kata gate `verdict=pass` or STOP (the verified sandbox stays tracked for guarded cleanup) |
| 3 | `ctl` | **A' control**: D-T1, D-T2, D-T3, then D-T4a with a MANUAL `hn-attach` typed by the harness; then **ctl release**: the last control pane is closed once and the release verified (no hn-attach connected, pane not listed, identity unchanged, counter advanced) | recorded as CONTROL (*Recoverable with manual action*) only for a delivered, attributable manual action; otherwise CONTROL-INCONCLUSIVE. A failed release STOPs before `t1` |
| 4 | `t1 t2 t3` | **A**: attach (typed `hn-attach`), pane close (counter keeps ticking), reattach (replay contains earlier ACK) | identity unchanged |
| 5 | `t4a` | graceful Herdr pod replacement (grace 30 s); the harness sends **nothing** to the restored pane | identity, automatic reattach and lease (see 4) |
| 6 | `t5a` | **D-T5a** control: digest-only H_B to H_B2 (same binary); baseline image is H_B (0.9.5) | identity + at least 2 counter ticks + automatic reattach (clean control) |
| 7 | `t6` | **D-T6** rollback H_B2 to H_A (0.9.5 to 0.9.4; the source is H_B2, the same binary as H_B) | identity + counter progress; automatic reattach and schema compatibility (session loads, no new `session-backups/` entry) recorded separately |
| 8 | `t5b` | **D-T5b** upgrade H_A to H_B (0.9.4 to 0.9.5) | identity + counter progress; reattach and schema recorded separately |
| 9 | (rule) | `t6` and `t5b` are recorded **NOT RUN** with the reason unless `H_A_APPROVED=1` (H_A owner-approved for D1); `t5b` is also not run if `t6` was not | |
| 10 | `t7a` | single writer, two attachments | input ownership (see 5) |
| 11 | `t7b` | second scripted Herdr client types into the same pane | recorded only (expected: shared lease) |
| 12 | `t4b` | forced pod replacement (`--grace-period=0 --force`), registration aged more than 5 s | identity **only** |
| 13 | `t8` | isolation subset (see 6) | no key/JWT outside excluded paths, egress blocked, policy hash unchanged |
| 14 | `cleanup` | guarded cleanup (see 7) | `restoration=matches-pre` |
| 15 | `report` | events, input accounting, the universal-recovery line | |

The three Herdr image transitions are kept **distinct** and follow the amended proposal order: the digest-only control (`t5a`), the rollback
(`t6`), then the upgrade (`t5b`). The baseline is H_B; there is no unscored repositioning step.

## 3a. hn-attach contract used by the harness (D1: sha256 b4ecc6af...4bd1, 283 lines, PR #56; it adds fail-closed workspace selection to the D0 contract of 7058636f...9bcb, which added the start-event `sigign` field and an ignored-signal warning)

- Registered resume, at exactly `.workspaces[0].tabs[0].panes["<n>"].agent_resume` (`panes` is an object keyed by pane number; schema 3, Herdr 0.9.4 and 0.9.5):
  `{"source":"herdrnetes-openshell","agent":"openshell","argv":["hn-attach","<S>","<main_process_started_ms>"]}`. Before every Herdr event the harness copies `session.json`
  and checks the path, `source`, `agent`, the 3-element argv, and that the third element equals the GetSandbox `main_process_started_at_ms` captured at baseline. A differing
  baseline is an **identity signal** (STOP). A registration found only by the generic search is reported as `path-differs` (diagnostic, never ok); an absent one is recorded.
- Log lines are `hn-attach: event=<ev> sandbox=<S> k=v ... pid=<n> ts=<epoch-ms>`; events: `start baseline baseline_retry guard register connect exit classify retry release signal done`.
  The harness separates instances by `pid`, takes the restored instance as the first `start` since the trigger, and reads `connect`, `baseline expected=<ms>`, `guard result=uncertain`,
  `baseline_retry`, `exit dur_s` and `done rc`. The pod clock is compared with the harness clock once per event (`pod_clock_minus_harness_ms`), so `ts` converts to harness time.
- Input readiness additionally requires an `event=connect` from THE PANE'S OWN instance (matched by `start ... pane=<pane>` and its pid, with no later exit/done). [U] That HERDR_PANE_ID
  equals the id the Herdr CLI reports is assumed, not verified.
- The `start` event also carries `sigign=<hex>`; `event=warn reason=signals_ignored` (SIGHUP or SIGTERM ignored on entry) from a restored instance is **recorded as an observation** (`obs/<ev>-observations.txt`, `warn_signals_ignored` in the facts), never a stop. Credential-refusal detection matches only textual markers (`result=auth_failed`, Unauthenticated, PermissionDenied), never bare numbers: every line carries `pid`, `ts` and `sigign` digits.
- Exit codes: 0 detach, 10 terminal (Lost, STOP), 11 identity changed (NEW MAIN PROCESS: Lost, STOP), 12 transport exhausted, **13 gateway auth failure (released)**, 2 usage, 3 baseline unavailable,
  130 SIGINT (**releases**), 129/143 SIGHUP/SIGTERM (not released: the saved resume survives). 13 is classified *Recoverable with manual action* for that event (reattach none) AND triggers the
  **credential-refusal stop rule**. 12, 2, 3 and signals also mean no automatic reattach.
- A restarted headless Herdr types the registered resume about 0-1 s after start with **no client attached** (D0 local finding). The harness does **not** assert "nothing typed before client attach".
  Recorded separately, from the log's own `ts` where present: restore-typed time (the restored instance's `start` ts, converted), pod-Ready time, client-attach time, restore-to-input-ready
  and connect-after-start. Gates: resume typed exactly once (`starts=1`), a `connect` by the restored instance, same identity, zero harness `send-text`/`send-keys` to that pane. The agent PTY is likely sized to the
  headless 120x40 until a client attaches; the observed `stty` size is recorded after each event and never gated.

## 4. Classification and what may be claimed

Per event, from `classify <identity> <reattach> [delivery]`:

| Identity | Reattach | Label |
|---|---|---|
| changed or terminal (independent capture, or an ACK whose pid/start/nonce differ from the baseline) | any | **Lost** |
| unmeasured (the identity capture failed) | any | *Identity not measured* (STOP; never Lost) |
| same, probe `not-sent`/`not-delivered` (D-T1) | `na` | *Probe not delivered (identity unchanged)* (STOP; never Lost) |
| same, probe `pane-unverified` (D-T1) | `na` | *Probe delivered, pane verification failed (identity unchanged)* (STOP) |
| same, A' manual action attempted but not confirmed delivered | `manual-undelivered` | *Inconclusive control (manual action not delivered)*, gate CONTROL-INCONCLUSIVE |
| same, A' manual action delivered but no restore attributable to it: a registered-resume-form (`expected=<baseline>`) or unknown-form instance started since the trigger, no connected harness-typed instance in the control pane, or the attributed instance ended | `manual-unattributed` | *Inconclusive control (no restore attributable to the manual action)*, gate CONTROL-INCONCLUSIVE |
| same | `auto` (hn-attach started by itself, zero harness sends to the pane, zero manual actions) | **Fully restored** |
| same | `manual` (the harness typed `hn-attach`) or `none` | **Recoverable with manual action** |
| same | `na` (attach and pane-close events) | not a restore event |

Rules:

- A path that needed any manual action is **never** labeled *Fully restored*. The A' control is *Recoverable with manual action* by definition.
- **Owner decisions (PR #62 review, 2026-12-03):** an A' control that is CONTROL-INCONCLUSIVE does **not** stop the experiment, and it is
  never counted as a successful manual-restore control (gate CONTROL only for reattach `manual`). A failed control-pane release, an identity
  change, a credential refusal and every other existing stop rule still stop the RUN. That manual restoration cannot be isolated on Herdr
  0.9.5 (its registered resume may relaunch hn-attach by itself after a pod restart) is an **accepted protocol limitation**.
- `report` prints `universal_automatic_recovery=not-claimed (...)` unless **every** restore event was automatic with unchanged identity,
  and even then only "for the recorded events".
- D-T4b and D-T6 **gate on unchanged identity only**. Automatic reattach, lease acquisition and session-schema compatibility are
  recorded in `events.tsv` as separate columns and may fail without being relabeled success. A schema incompatibility at D-T6 is an observed result.
- D-T4a requires unchanged identity, automatic reattach and an acquired lease. D-T5a requires unchanged identity, at least 2 consecutive counter
  ticks in the Herdr-absent window and automatic reattach. D-T5b and D-T6 require unchanged identity and the same counter progress only.
- In dry-run nothing is measured: classes print `DRY-RUN (not measured)` and no gate prints PASS.

## 5. Input readiness and ownership

A pane is **not input-ready** until `openshell: input enabled` is the latest lease marker in the pane (`lease_state` returns `ready`).
`lease_state` is a pure mapping of `lease_classify` from `../local/lease.sh` (hn-attach agent): read-only, input-ready, uncertain. There is **no fallback**:
`lib.sh` fails hard if the library cannot be sourced. `lease_classify` returns input-ready also when no marker was printed (an uncontested attach prints none), and a
pane that has not connected yet also shows no marker, so the harness additionally requires an `event=connect` in the hn-attach log before it calls a pane ready
(the log is shared by every hn-attach in the pod, so this is necessary, not sufficient). With **no** marker, `pane_lease` also requires that this pane's
instance is the **only** connected hn-attach in the pod (`uncontested-no-marker`); no marker while another instance is still connected is
`contested` and nothing is typed (RUN 1202-1636, FIND-B: a retained A' attachment). The basis (`marker`, `uncontested-no-marker`) is recorded
as `lease_basis=` in `<event>-ready.txt`. Every keystroke is ledgered with `lease_note_key` (`keys.log`).

- `type_when_ready` types a token only when ready. Otherwise the token is **withheld** (never sent) and ledgered.
- `wait_ready` polls; on each read-only reading it sends one recorded no-op key (counted **discarded**); it records
  `attach_to_ready_ms` (elapsed from the client attach), or `timeout`.
- Delivery is judged from the agent side only: a token is **delivered** when its `ACK <word> ... n=<n>` is in the counter log **with
  n >= min_n**. From the counter read immediately before that send: `after_n` = its highest n, `prior_ack_n` = the highest n of an
  `ACK <word>` row already in it (0 if none), `min_n = max(after_n, prior_ack_n + 1)` (all three in `inputs.tsv`). The pinned counter
  (`experiments/exp-006/exec-image/counter.sh`) ACKs with the CURRENT tick n and logs `COUNT n+1` right after an ACK, so a genuine new ACK
  may equal `after_n` (kept) while a same-word ACK already in the read is excluded (PR #62 owner review R2). A sent token with no bound ACK
  is `sent_not_delivered` (an anomaly, recorded); a send whose counter read failed or was empty is `unbound` (never delivered). In
  `input_account` each send's window ends at the next send of the same word, so a later same-word ACK never credits an earlier send. D-T1/D-T3 poll for the bound ACK at most `ACK_WAIT_POLLS` times and never re-send.
- Before D-T1 (and A'-T1) creates its pane, no hn-attach instance may be connected (`no_prior_attachment`), else STOP.
- D-T7a gates on **ownership**: P1's token is delivered; the P2 and P3 tokens are not; after P1 closes, P2's next keystroke wins the lease
  and is delivered (`p2late`). PTY size before and after (`stty` in the workload) is a **separate observation** in
  `resize-observation.txt`, not a pass condition.
- P3 is an independent attachment source, `P3_SOURCE=pod` (default) or `exec`, owner-selectable. `pod`: a scratch pod `p3` in the run namespace
  (`k8s/p3-pod.yaml.tmpl`) with the same pinned image digest, the same run-principal Secret (read-only file), its own tmpfs state dir and the same
  NetworkPolicy profile (`egress-profile=herdr`); it runs `hn-attach` under `script(1)`, types one token (`p3tok`) and exits; the harness reads
  `kubectl logs`, records the pod UID and image, and deletes the pod at the end of `t7a` and again at cleanup. `exec`: the fallback, `hn-attach`
  through `kubectl exec -i` into the Herdr pod (weaker independence; [U] it may not get a TTY).

## 6. D-T8 subset in D1

(i) key, JWT and `oidc_token.json` scan in the Herdr pod (counts only; content is never captured), (iv) policy hash against the create-time hash,
(vi) external egress probe from the Herdr pod must be blocked. Items (ii), (iii) and (v) are marked not-applicable-D1 (no provider, no model
traffic, no blocked-destination probe). Item (vii) (gateway audit per principal) is owner-gated by D-4.

Scan version 2 (T8 closeout, proposal, not run live). The RUN 1203-0956 scan matched its own `sh -c` text and so always reported
`proc_hits >= 1`; it also counted files rather than processes and treated unreadable or empty output as clean. Version 2 reports metadata only:
`proc_hit pid=<n> comm=<sanitized> field=cmdline|environ type=key_prefix|jwt`, with `proc_hits` as a count of distinct processes. Matched values,
file names and environment content are never printed. `secret_scan_verdict` returns `hit`, `incomplete` or `clean`. `hit` keeps the existing
security STOP (`obs/secret-hit`). `incomplete` covers an unreadable field, a tool or grep error, truncated or v1 output, or a failed exec; it stops
as "isolation unmeasured" (`obs/secret-scan-incomplete`) and is never reported as clean. Regression: `tests/d1/scan.sh`.

## 7. Stop rules (D1 adaptation of section 6.3; there is no spend rule)

STOP, then cleanup only, on: a gateway input refusal at `pre`; a failed network preflight (`net dns`/`net verify`), an `IDP_CIDRS` set that is not
exactly the pod-measured set of public /32s, a pod-resolved set that changed between `net dns` and `net verify`, or (full D1 only) an `IDP_CIDR`
that is wider than /24 or does not cover the pod-measured addresses; a missing ConfigMap or a failed `gwcfg` check at `herdr`; a failed Kata gate at
`create` (RuntimeClass not exactly `kata`, workload identity changed or ambiguous, baseline identity or PTY size not captured); an identity change at any event; any wrapper refusal (an action outside the allowlist was attempted);
a credential refusal seen in the hn-attach log; a key or JWT outside the excluded paths; a sandbox policy hash change; wall clock over
`WALL_MAX` (5400 s); a failed rollout or a Herdr pod that is not Ready. Exit 3 is a STOP, exit 4 a harness precondition failure.

## 8. Cleanup, ordering and residue

`cleanup` is repeatable, needs no `once`, and is safe after a failure at any point. Order:

1. kill only the scripted client PID this run recorded (the netcheck and P3 pods are deleted with the namespace step below, before the namespace);
2. **discover** the sandbox (`present` | `absent` | `ambiguous:<why>` | `mismatch:<why>`, as Stage C4 `sbx_discover`); delete only on `present`,
   and only when id/name/run-label match what this run created. After a create that failed after admission (id unknown) the run-unique
   name **and** label must both match. Any other result leaves the sandbox alone and records `residue-owner.txt`;
3. wait until the sandbox is gone (its workload pod lives outside the run namespace);
4. only then delete PVCs by run label, then the namespace (and only with this run's label); if step 2 or 3 failed the namespace is kept;
5. residue inventory (namespace, PV claimRef, Sandbox CR, OpenShell sandbox by run prefix), post inventory, and
   `stage-c/restore-check.sh generation|verdict`. No provider or profile exists in D1, so those inputs are `removed` only when no residue was found.

**Credential-file preflight (step 1b; for a future authorized scratch run only).** The fixed script `credperm` (`lib.sh` `HXS`)
runs in `herdr-0` as the container user. It prints only:
- `id -u`, `id -g` and `id -G`;
- `stat -L` of `$HN_ATTACH_CRED_FILE`: file type, octal mode, owner uid and owner gid;
- whether that UID can **open** the file, via `(: <file)`, which opens and closes it without reading.

The file content is never read or printed.

`cred_preflight_ok` stops the run unless every one of these holds:
- the container runs as uid 1000, with group 1000 (fsGroup) among its groups;
- the target is a regular file;
- the file has no write bit and no world bits;
- it is owned by uid 1000 or group-owned by 1000;
- it is openable.

Expected with the template (`runAsUser: 1000`, `fsGroup: 1000`, Secret `defaultMode: 0400`): kubelet group-owns the projected
file to the fsGroup and adds group read, giving `0440 0:1000`. That kubelet behaviour is **(general)**, not shown here; the preflight
measures it. The observed line goes to `obs/cred-preflight.txt`. A `0400 0:1000` file that does not open is refused, with
"check fsGroup and the Secret defaultMode". Tested offline (parser cases and stub-exec wiring) only.

Owner steps after cleanup: revoke the run credential and delete its Secret if it persists; confirm the gateway generation. [P]

## 9. Mutation allowlist (summary; enforced in `lib.sh`, tested in `tests/d1/run.sh`)

- `kubectl`: run namespace only; `apply -f` of the rendered Namespace, Service, StatefulSet, NetworkPolicy, Pod (P3, netcheck) and the one
  ConfigMap `exp008d-gateway-config` (immutable, keys `metadata.json` and `ca.crt` only, no private key; a pod may mount no other ConfigMap and
  only those two keys; an empty manifest is refused); `set image` (digest only); `delete pod herdr-0` (grace 30, or 0 with force);
  `delete pod p3|netcheck --wait=true --timeout=60s`; `rollout status`; `delete pvc -l <run label> --wait=false` (nonblocking: a pod still mounting the claim goes only with the namespace); `delete namespace <run ns>` (label-checked).
  Never `-n herdrnetes-exp`, `port-forward`, `scale`, `exec` outside the fixed scripts, or any client-redirecting option.
- `kubectl exec`: fixed scripts only, in `herdr-0` or in **this** run's workload pod after a label and UID check (read-only identity capture).
- `herdr`: `pane list|read|send-text|send-keys|close|split`, `workspace create`, `status server`. Printable operands only; keys `Enter|Escape|Up|Down`;
  never `server stop`, `pane run`, Ctrl-D or Ctrl-P.
- `openshell`: `sandbox get|list`, `gateway list`, one exact `sandbox create`, and `sandbox delete` of the sandbox this run created.
  Never exec, forward, connect, provider, policy, upload or download from the harness.
  Every `sandbox` call carries `--workspace exp008d` as arguments 3-4, exactly; a missing, different, `=`-form or second workspace selector and
  `--all-workspaces` are refused; `OPENSHELL_WORKSPACE` is never in the operator CLI's environment. The `get` JSON's `workspace`
  (`OS/crates/openshell-cli/src/run.rs:3121`) must equal `exp008d` for the create check, the delete identity guard and cleanup discovery
  (`mismatch:workspace` otherwise; a sandbox found only elsewhere is `ambiguous`, never `absent`, and is never deleted).

---

## D2 (real agent): protocol and reuse plan. No D2 framework is implemented in D0.

D2 repeats the D1 sequence with the Stage C launcher and Claude Code, under a separate approval and the proposal's budget decision D-6.

**Reuse:**

| D2 need | Reused from |
|---|---|
| namespace, StatefulSet, NetworkPolicy, wrappers, allowlist, event engine, classification, stop rules, cleanup, restoration verdict | D1 (`d1/lib.sh`, `d1/staged1.sh`, `k8s/`) |
| the agent as the sandbox main process, `task/launch.sh`, `task/step.sh` hash-chained ledger, prompt and settings | Stage C / C4 (`stage-c/task`, `stage-c4/task`, `stage-c4/launcher4.sh` gzip transport and byte budget) |
| ledger verification and the usage estimate | `stage-c/metrics.py` (`usage`, ledger verify), `stage-c4/metrics4.py` |
| Herdr-absent-window progress | ledger steps whose model-request timestamps fall strictly inside the window, replacing counter ticks |
| conversation identity | Claude session id and exactly one transcript file at the same path (as C4) |
| provider and profile | the Stage C provider and profile (`api.anthropic.com:443`, `x-api-key`), created and deleted by the owner |

**Changes from D1** (all D2-only, none implemented):

1. `COUNTER_IMG` is replaced by the Stage C agent image digest (Claude Code 2.1.323 per the proposal pins); `--provider` is added to the create argv.
   The D1 wrapper forbids `--provider` today, so D2 needs a reviewed allowlist change, not a flag.
2. Probes and the D-T1 criterion become a reply containing the run codeword in `herdr pane read`; the exec-side identity adds the Claude session id.
3. D-T2 closes the pane while a ledger step has started but not completed (per the ledger).
4. D-T8 adds (ii) placeholder-only sandbox env, (iii) all model POSTs through the proxy with zero credential refusals, and (v) the blocked-destination probe.
5. A spend guard is added to `stop_rules`.

**Budget (D-6):** a new dedicated Console key in the capped workspace; **$5 Console hard cap** (authoritative); `BUDGET_USD=2`;
harness STOP at 80 percent of `BUDGET_USD` (**$1.60**) using the `metrics.py usage` estimate. Also STOP if usage cannot be obtained or is not
reliable once model activity has begun. The estimate is not the control; the Console cap is. The key is revoked at cleanup (owner).
Not repeated in D2: gateway restart (FIND-088/089/097), workload-pod loss and native resume (FIND-090/099/100), credential-proxy placement (FIND-092 to FIND-095).
