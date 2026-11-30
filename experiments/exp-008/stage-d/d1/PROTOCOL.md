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
2. Images built and digests recorded (image agent): **H_A** (Herdr 0.9.4), **H_B** (0.9.5, the baseline), **H_B2** (a digest-only rebuild of H_B).
   In-pod tools the harness scripts need, checked in the local `exp008d-herdr:hB-r1` image under `--network=none`: bash, sh, find, grep, sed, awk (mawk), tr, cat, tail, ls, wc, sleep, timeout, date, printenv, stty, ps, pidof and `script` (util-linux) are present. `jq` and `python3` are absent and are **not** used in-pod (jq runs on the workstation only). bash `/dev/tcp` works for the egress probe.
   Exported as `IMG_HA`, `IMG_HB`, `IMG_HB2` (`name@sha256:<64 hex>`).
3. The run-scoped gateway credential **Secret** in the scratch namespace, referenced by name (`CRED_SECRET`). The manifest does not contain it.
   The owner creates it after `apply` (which creates the namespace) and before `herdr` (which checks it by name and never reads it).
4. **Operator route (O-3, owner-defined).** Operator-side `sandbox create/delete/get/list` may reuse the Stage C operator route. Nothing the Herdr pod
   (or the P3 pod) uses may be a loopback port-forward or any tunnel: the pod's gateway endpoint must be the in-cluster Service, checked at `pre`
   and read back from the pod. The harness also refuses a loopback `OPERATOR_GW_ENDPOINT`.
5. H_A (Herdr 0.9.4) approval for D1 (`H_A_APPROVED=1`); otherwise `t6` and `t5b` are recorded NOT RUN.
6. `$HX/site-d1.env` with `GATEWAY_SVC_DNS`, `GATEWAY_NS`, `GATEWAY_POD_LABEL_KEY/VALUE`, `CRED_SECRET`, `CTX`, `KUBECTL_BIN`,
   `OPENSHELL_BIN` (pinned CLI, sha256 checked by the owner), `PIN_KUBE_SYSTEM_UID`, `PROBE_HOST`. No internal names go in the repository.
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

`staged1.sh [--dry-run|--stub-exec|--live] <RUN> <step>`; the default is `--dry-run`. Each mutating step is single-attempt.
After a STOP (exit 3) only `cleanup` and `report` run.

| # | Step | Does | Gate |
|---|---|---|---|
| 0 | `pre` | endpoint refusal (in-cluster Service only, port 8080, never loopback or a tunnel), cluster pin, pre inventory, manifest render with H_A | endpoint and pin must pass |
| 1a | `apply` | `kubectl apply` of the namespace and NetworkPolicy; then **owner creates the Secret** | |
| 1b | `herdr` | Secret present (by name), apply StatefulSet, rollout, reads back `HN_GATEWAY_ENDPOINT` from the pod and re-checks it; **credential-file preflight** (below) | Kubernetes readiness only; **not** evidence about sessions |
| 2 | `create` | `openshell sandbox create` of the pinned counter (no provider, no model); records sandbox id, workload pod, policy hash, baseline identity | id and pod discovered |
| 3 | `ctl` | **A' control**: D-T1, D-T2, D-T3, then D-T4a with a MANUAL `hn-attach` typed by the harness | recorded as CONTROL; class is *Recoverable with manual action* |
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

Per event, from `classify <identity> <reattach>`:

| Identity | Reattach | Label |
|---|---|---|
| changed or terminal | any | **Lost** |
| same | `auto` (hn-attach started by itself, zero harness sends to the pane, zero manual actions) | **Fully restored** |
| same | `manual` (the harness typed `hn-attach`) or `none` | **Recoverable with manual action** |
| same | `na` (attach and pane-close events) | not a restore event |

Rules:

- A path that needed any manual action is **never** labeled *Fully restored*. The A' control is *Recoverable with manual action* by definition.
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
(the log is shared by every hn-attach in the pod, so this is necessary, not sufficient). Every keystroke is ledgered with `lease_note_key` (`keys.log`).

- `type_when_ready` types a token only when ready. Otherwise the token is **withheld** (never sent) and ledgered.
- `wait_ready` polls; on each read-only reading it sends one recorded no-op key (counted **discarded**); it records
  `attach_to_ready_ms` (elapsed from the client attach), or `timeout`.
- Delivery is judged from the agent side only: a token is **delivered** when its `ACK <word> ...` is in the counter log.
  A sent token with no ACK is `sent_not_delivered` (an anomaly, recorded).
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

## 7. Stop rules (D1 adaptation of section 6.3; there is no spend rule)

STOP, then cleanup only, on: an identity change at any event; any wrapper refusal (an action outside the allowlist was attempted);
a credential refusal seen in the hn-attach log; a key or JWT outside the excluded paths; a sandbox policy hash change; wall clock over
`WALL_MAX` (5400 s); a failed rollout or a Herdr pod that is not Ready. Exit 3 is a STOP, exit 4 a harness precondition failure.

## 8. Cleanup, ordering and residue

`cleanup` is repeatable, needs no `once`, and is safe after a failure at any point. Order:

1. kill only the scripted client PID this run recorded;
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

- `kubectl`: run namespace only; `apply -f` of the rendered Namespace, Service, StatefulSet, NetworkPolicy; `set image` (digest only);
  `delete pod herdr-0` (grace 30, or 0 with force); `rollout status`; `delete pvc -l <run label>`; `delete namespace <run ns>` (label-checked).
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
