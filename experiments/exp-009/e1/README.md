# EXP-009 Stage E1: offline two-sandbox harness (agent-generated; offline only; not approved for live use)

> **Status: offline implementation of [#79](https://github.com/jlaska/herdrnetes/issues/79). Nothing was run against a cluster.**
> - Design: [09-multi-sandbox.md](../../../docs/experiments/09-multi-sandbox.md) sections 2.1, 3, 4 and 6, with the owner decisions of
>   2026-12-05 ([#74](https://github.com/jlaska/herdrnetes/issues/74#issuecomment-7437920016)) and the review refinements of the EXP-009 design.
> - OD-9c (second create and delete, per-role binding), C-04b and C-06a are approved **for offline implementation only**. Live E2 needs the
>   owner's review of this code, live approval of the implemented allowlist (listed below) and fresh live authorization.
> - No credential, provider, profile, model call, cluster, gateway or image build was used. ADR-0002 stays Proposed; REQ-004 is unchanged.

## How it fits

E1 is a **separate driver**, `e1/stagee1.sh`, with its library `e1/lib-e1.sh`. It reuses the accepted D1 harness and the hardened D2
overlay (#68, now squash-merged to main as `c42bfe6`; written against `c45def3`) **without changing any file under `experiments/exp-008`**:

1. it sources `d1/lib.sh` and `d2/lib-d2.sh` (and `d2/late-d2.sh`) exactly as D2 does, keeping the D1 and D2 versions of the role-specific
   functions as `d1x_*` and `d2x_*`;
2. it loads the helper and step definitions of `d1/staged1.sh` (the region from `nap() {` to `run_step() {`, and the parameter region) by
   asserted marker lines; staged1.sh is never executed and any other top-level statement in that region fails the load;
3. it applies three asserted text deltas (each must match exactly once, otherwise the load fails): `d1_init` accepts the `run-e1` evidence
   tree; `render_all` and `step_pre` start Herdr on H_A;
4. it rebinds the per-sandbox state files of every loaded D1/D2 function from `$E/<f>` to `$ES/<f>` (`ES` = `$E/sbx/<role>`) by one
   mechanical substitution and lints that none is left. The unchanged D1 and D2 code therefore runs once per sandbox.
   The rebound set (38 functions) is pinned by the tests, which also check that each rebound text differs from the loaded text only by that
   substitution. Every other `$E/<name>` in loaded code must be on an explicit shared list (`E1_SHARED_E`), and a per-sandbox name in the
   `${E}` or `"$E"/` forms fails the load. `$E/$n` in `d1/lib.sh` `sbx_discover` belongs to the network-preflight-only scope, which E1 never uses;
5. it unsets every loaded D1/D2 definition that E1 never reaches (closure over function-name tokens from the E1 functions, the driver's
   steps and the staged1.sh parameter code): the single-sandbox `step_create`, `step_t8`, `herdr_event`, `d2_t8_extra`, `kata_gate_passed`
   and 39 others (44 in all; `E1_UNSET`, pinned by the tests), so a future call fails loudly.

Why a separate driver and not `--stage e1` hooks in staged1.sh: zero edits under exp-008 (so the D1 and D2 behaviour and goldens are
untouched by construction, and exp-008 can change without merge conflicts), the dependency points from EXP-009 to EXP-008 only,
and every reused piece is either sourced unchanged or changed by an asserted, counted delta that fails loudly on drift.

## Owner decisions (owner instruction of 2026-12-05 on [#79](https://github.com/jlaska/herdrnetes/issues/79))

- **OD-9f, counter image.** S-B uses a minimal EXP-009 counter image variant that adds `python3-minimal`; `counter.sh` and its behaviour are
  preserved and historical pins are unchanged. It is built from `experiments/exp-009/counter-image/` on main (PR #81, squash-merged as `d7cfc4d`, the publication `SOURCE_SHA`),
  image `ghcr.io/jlaska/herdrnetes-exec`, tag `exp009-counter-py1`, published only after owner approval. E1 reads the S-B image from its own
  `e1/k8s/sandbox-counter-e1.env` (exp-008's `sandbox-counter.env` is untouched); the file pins the revalidated published digest
  `sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c` (publication run 47838397641, DO NOT PIN preserved; owner path A; REVALIDATED by run 47888419080; agent podman gate 37/0/0;
  FIND-105). The harness refuses a placeholder, a tag-only reference, the EXP-006 digest `9c8fc9d0...` and the agent image for S-B before
  any create (stub-exec and live; a dry run executes nothing and only notes it); the approval record binds the digest; tests inject a fake
  well-formed digest (`E1_COUNTER_IMG_TEST`, honoured only with `D1_TESTING=1`, `KUBECONFIG=/dev/null` and never in live). The live create-b
  python3 check stays as defence in depth.
- **OD-9g, workspace.** Reuse workspace `exp008d`, subject to (a) a clean baseline verification and (b) completion of the outstanding D2
  credential cleanup. (a) is `e1_baseline_check` at `pre`: read-only, from the D1/D2 `pre` inventory (sandbox list, Sandbox CRs, namespaces,
  PVs, providers, profiles; no new cluster call); a leftover exp008d/exp009e sandbox or CR, run namespace (Herdr pods), workspace or run PVC,
  run provider or the D2 profile, or a failed listing, STOPs before any create. A listing counts as failed when it carries error text
  (kubectl/openshell errors, klog lines, the network-preflight-only marker), when the namespace listing lacks `kube-system`, or when a client
  timeout was recorded during `pre`; an empty sandbox, Sandbox CR or PV listing is legitimate. The baseline is evaluated once, at `pre`. Between
  `pre` and the creates come the harness's own `apply`, `net dns`, `idp`, `net verify`, `herdr` and `scan0`, none of which creates a sandbox
  or provider (`apply` creates the run namespace, and `herdr` the Herdr StatefulSet with its home PVC), and then the owner's
  provider/profile step. `scan0` re-checks only that the run provider does not yet exist, so the
  baseline is a snapshot from before those steps. (b) is the approval-record key `d2_owner_checklist_complete`,
  which must read exactly `key-revoked,spend-confirmed,authentik-app-password-removed,membership-removed,gateway-generation-checked,t8-vii-counts-recorded,cli-logged-out`.
- **Sandbox names (proposed, supersede the earlier `exp009e-<RUN>-{agent,counter}` and FIND-107's `e9-<RUN>-{a,c}`; owner re-acceptance needed):** `exp008d-<RUN>-a` (agent) and
  `exp008d-<RUN>-c` (counter), exactly 19 characters. FIND-109 (proposed; live E2 RUN 1208-2000, step `attach`): the pinned Herdr image's `hn-attach`
  (`experiments/exp-008/stage-d/image/hn-attach:34-37`) accepts only `exp008d-` followed by `[a-z0-9-]{1,40}` and printed `hn-attach: invalid sandbox name` for `e9-1208-2000-a`; the image is pinned and unchanged, so the names conform. The gateway refuses a sandbox name over 19 characters (live E2 RUN 1208-1500, create-b:
  `... "name exceeds` / `│ maximum length (25 > 19)"` as the CLI wraps it; proposed FIND-107). The harness refuses any longer name at the approval gate (`record:sandbox-name-too-long-<key>`,
  so the owner's offline pre-check catches it), at the binding check (`fail:sandbox-name-too-long`) and immediately before the create. The attach rule is checked at the same four layers (`record:sandbox-name-not-attachable-<key>`, `fail:sandbox-name-not-attachable`). Roles stay `agent`/`counter`; only the name suffix is shortened.
- **Owner-accepted (no longer proposals):** the Herdr 0.9.4 -> 0.9.5 upgrade (H_A
  baseline, D-T5b); the role-bound create and delete forms; the late duplicate denial STOP; the 5 s probe separation; the counter executable
  binding (bash running `/usr/local/bin/counter.sh`).
- All existing spending and operational safety controls are retained. The proposed live authorization includes a separate read-only final
  accounting after the owner's provider/profile deletion and before the owner's operator credential cleanup (`final`; round 7). Proposed authorization text and checklist: [reports/e2-authorization.md](reports/e2-authorization.md).
- **Owner procedure order (round 7).** After `cleanup`: the owner deletes the provider and profile (`e1/owner/owner-provider-e1.sh <RUN> delete`, then
  `list`), the agent runs the authenticated `final` (repeat until a record shows no `list-failed` and no listing error), and only THEN the owner revokes
  the remaining credentials (operator CLI logout and ALL exp008d memberships, the service account's and the operator's, held until a complete `final`
  because the sources do not settle which one the listing depends on); the Herdr service account's app password is used by no listing and may be revoked
  right after `cleanup`, once the run namespace and its Secret are gone. The owner then records the owner confirmation and the agent runs `report`. Console key
  revocation, spend and audit counts do not affect the inventory. `e1/owner/owner-provider-e1.sh` is the owner-run OC-3b script (agents never run
  it): the D2 script with its key handling unchanged, but gated on the E1 evidence tree (`run-e1`, the S0 verdict and `baseline=clean`).
- **Resume registrations across all Herdr workspaces (round 15, FIND-111, proposed).** EXP-009 E2 RUN 1210-1920 STOPped at `t4a`'s pre-event check (`SECURITY: D-T4a-pre: fail:crosswire-registrations-0`). The real `session.json` has TWO workspaces: `workspaces[0]` is Herdr's default workspace with one plain pane and `workspaces[1]` (`custom_name` `exp008d`, created by the harness's `workspace create --label exp008d`, then `pane split`) holds both registrations; the harness read only `.workspaces[0].tabs[0].panes` and counted 0. (1) **Item 1, workspaces.** `e1_resume_pair_check` and the recorded-only `registered_cwd` now cover every workspace, tab and pane (`E1_REGS_JQ`). Nothing is loosened: a stray registration in any workspace now counts (exactly two, as before, over a wider search), and both registrations must be in ONE workspace (`fail:crosswire-registrations-in-different-workspaces`); the workspace name `exp008d` is recorded, not required (the count and the one-per-sandbox, own-baseline and distinct-argv rules already bind the registrations to the two sandboxes; a name check would only add a false-STOP path). The per-sandbox check is the E1 overlay `e1_resume_argv_check` (same results as D1's `resume_argv_check`, across all workspaces); D1's function is unchanged and no E1 code reaches it any more. Any overlay result other than `ok` or `baseline-differs` (not found, wrong form) after a passing pair check is now UNMEASURED, a security STOP of the unverified class, instead of being ignored (only `baseline-differs` acted before). (2) **Item 2, post-event read semantics.** Herdr saves `session.json` debounced and no post-event snapshot had been captured live. The post-event read is repeated every 2 s for up to 10 s after the first read (`E1_SESS_POLL_S`, `E1_SESS_WAIT_S`) only while fewer than 2 registrations are visible, which covers a save that comes late but does not prove that a save happened; a count of 2 (even malformed) or more stops the polling at once and is judged as read, so a stray registration is never waited out. Every read is kept (`<ev>-session-post.json.<n>`), the final read is copied to `<ev>-session-post.json`, the verdict is computed once on it and is unchanged (a count still < 2 at the bound is the same FAIL), and `session_reads=<n> session_wait_ms=<ms>` is recorded in the crosswire evidence. Pre-event reads and dry mode do not poll; `t8` reads no session.json. **Limitation (stale snapshot):** the re-read waits only for registrations to appear. If Herdr has not saved since the restart and the pre-restart `session.json` still shows both registrations, the count is already 2, the file is judged at once and nothing proves that Herdr saved after the restart (the registrations are identical before and after a correct restart, so content alone cannot tell). The gate design is unchanged. Recorded only: `session_post_same_as_pre=yes|no` in the crosswire evidence (byte equality of the final post-event read with the pre-event snapshot; `yes` is expected and shows nothing about a re-save). The offline stub default is now the real two-workspace shape; the single-workspace shape is an explicit test case. Not live-verified.
- **Bounded re-scan when the in-pod secret scan races a transient process (round 16, FIND-112, proposed).** EXP-009 E2 RUN 1211-0809 STOPped at `create-a` (`scan S1a-agent: incomplete or ambiguous`): no match, every file check `ok`, `scan_complete 1`, but one process (comm `runc:[2:INIT]`, field `environ`) was unreadable, so the unchanged parser said `incomplete` (correctly fail-closed). **Hypothesis, unproven:** a kubelet exec probe of the Herdr pod had a `runc init` alive during the scan. The E1 overlay (`e1_scan_measure`; `d2_scan` for S0, S1a, S1b and `e1_step_t8` for S2; D1 and D2 untouched) now re-runs the FULL scan every 2 s up to 10 s after the first scan, but only while the sole defect is unreadable processes (exec rc 0, positive count equal to the per-process lines, and the unchanged parser says `clean` without them). A clean verdict needs one scan with `proc_unreadable 0`. A hit in any scan is the existing `hit` verdict at once with no further scan; any other incomplete reason keeps today's verdict after that one scan; the bound reached is the same `incomplete` STOP. Every scan is kept (`scan-<id>.txt.<n>`; the final one is `scan-<id>.txt`), and `scan-<id>.reads.txt` records `scan_reads`, `scan_wait_ms` and the sanitized comm and field of each unreadable process (recorded only). Dry mode never re-scans; verdict strings and the dry-run golden are unchanged. Not live-verified.
- **R1 log re-read (round 13, FIND-110, owner-approved 2026-12-09).** EXP-009 E2 RUN 1209-1300 STOPped at `r1pre` for the counter: the X5 probe was blocked (errno 13) but the one logs read taken right after the probe held no DENIED record (`fail:policy-denial-record-example.com-count-0`, class unverified), while the agent sandbox's check in the same RUN passed. Supervisor log delivery lagging the probe is a HYPOTHESIS (the sandboxes were deleted; not confirmed). The harness now re-reads the LOGS (never the probe, never the clocks) every 2 s while the read succeeded (rc 0) but some probe destination has no probe-shaped python3 record inside this check's validated window, until all have one or 10 s have passed since the first read (`E1_R1_LOG_WAIT_S`, checked only before each re-read; each read keeps its client timeout, so the worst case is 10 s plus one client timeout, and a timeout STOPs through the cli-timeouts rule; the bound and interval scale by `NAP_FACTOR` only in the offline stub/dry modes). That heuristic only says records may have arrived: the verdict is computed once, by the unchanged `e1_window_policy` / `e1_policy_ledger_verdict` / `e1_r1_class`, on the final read. Every read is kept (`raw/r1-<role>-<check>-logs.txt.<n>`, the final one also at `raw/r1-<role>-<check>-logs.txt`), `obs/r1-<check>.txt` records `log_reads` and `log_wait_ms`, the probe runs once, the ledger gets one line per check. A record still absent at the bound is unverified and STOPs as before; a non-zero logs rc ends the polling at once; a record that arrives after the final read is still handled by the multiset/unexplained rules of later windows. `r1-last-bracket` is written at the probe bracket end before any re-read, and the two sandboxes' checks stay sequential, so windows and the 5 s separation are unaffected.
- **Provider carry-over (round 12, owner decision 2026-12-09, #70, #87).** The approval record carries `carry_from=none|<RUN>` (always present). `none`: exactly the previous behaviour, `provider=exp008d-<RUN>-anthropic`.
  `<RUN>` (`MMDD-HHMM`, never the current RUN): the record's `provider` must be `exp008d-<carry_from>-anthropic` and that one provider, plus the D2 profile `claude-code-exp008c`, is reused from an earlier RUN
  (the owner decided not to delete them after RUN 1208-2000 STOPped at `attach`). The bound provider is the only one the agent create may name; `pre` accepts exactly it (and the profile) and records
  `carried=provider:<name>,profile:<name>` next to `baseline=clean`, refusing `fail:carried-provider-absent` if it is gone; `scan0` requires it; `final` shows `carried-deleted` or `carried-present` explicitly.
  Owner steps under carry: B12 recreate the Herdr Secret from the saved file; B15 skipped (run `owner-provider-e1.sh <carry_from> list` instead); B25 `owner-provider-e1.sh <carry_from> delete`; B27 as usual. See [impl-e1.md](reports/impl-e1.md) round 12.

## Verdicts (correction 1, owner 2026-12-05)

The report gives four verdicts separately; this is reporting structure only (every STOP and gating rule is unchanged). Vocabulary, worst
first: FAIL, UNVERIFIED, INCOMPLETE, NOT-DEMONSTRATED, PENDING-OWNER, PASS.

- **continuity:** M1 to M5 and progress, per sandbox and per event (the event, M4 and M5 gate lines; window-limited is NOT-DEMONSTRATED,
  unmeasured is UNVERIFIED, not run is INCOMPLETE).
- **security:** R1 (R1-pre and D-T8), cross-wiring and input ownership, M6 scans S0/S1a/S1b/S2 and the D-T8 items, per sandbox; ambiguous
  attribution (correction 2) is UNVERIFIED with a named `security-unverified:ambiguous-attribution:*` reason.
- **restoration:** the write-once original verdict plus the latest final accounting (PENDING-OWNER until the final accounting shows
  `matches-pre`).
- **overall:** FAIL when any verdict is FAIL, or the owner-confirmed spend exceeds the $1.60 harness STOP (`spend-over-stop-threshold`) or the
  $5 Console cap (`spend-over-console-cap`) (design E-10: spend within $1.60 STOP / $5 cap), or the run STOPped. A STOPped run reads UNVERIFIED
  (naming the unverified components) only when EVERY recorded STOP condition is of the unverified class: an incomplete secret scan, a
  cross-wiring finding that is itself unverified or unmeasured, an R1 failure classified unverified or ambiguous, counter or M3 unmeasured, and
  the STOP message is one of those; any other condition (spend, refusal, third sandbox, wall clock, binding, a FAIL) makes it FAIL. It is never
  an unqualified PASS while the final accounting or an owner confirmation is outstanding: it then reads `PASS-PENDING-OWNER (outstanding: ...)`,
  naming each item (`final-accounting`, `owner-cleanup-confirmation`, `credential-confirmation`, `gateway-audit-counts`, `spend-confirmation`).
- The **local evidence scan** (`d2_evidence_scan`) runs before the verdicts: a key or JWT shape in the evidence is security FAIL, an incomplete
  scan UNVERIFIED.
- **Owner confirmation record** `$HX/owner-confirmation-e1` (owner-written after the final accounting and the owner's operator credential cleanup; hardened like the approval record:
  owner-owned, not group/world-writable, at most 1024 bytes, printable ASCII, no blank line, exactly these lines, each once):
  `E1-owner-confirmation`, `run=<RUN>`, `provider_profile_deleted=yes`,
  `credentials_cleaned=key-revoked,authentik-app-password-removed,membership-removed,cli-logged-out`, `t8_vii_counts_recorded=yes` (the D-T8 (vii)
  gateway audit counts) or `not-reached`, `spend_confirmed_usd=<decimal, at most 3 integer and 4 fraction digits>`. An invalid record confirms nothing.
  `not-reached` is accepted only when the harness's own evidence shows `t8` never ran (no `done-t8` marker, no t8 evidence under `obs/` or either
  sandbox's `obs/`, no D-T8 gate line, evidence tree present); otherwise the audit counts stay outstanding. It confirms nothing about the measurement:
  security stays INCOMPLETE and the overall verdict is never PASS. A spend of `0` to `0.0000` is a confirmed zero Console reading, reported as the
  note `spend-confirmed-zero` (report line `e1: owner confirmation notes ...`) next to the harness estimate, not as an outstanding item; when the harness estimate
  (last `est_usd` in `obs/spend.txt`, the `e1: spend` line) is above USD 0.01 the note `spend-zero-vs-estimate` is added (a note only, never a gate). Over-threshold logic is unchanged.
- **CLI binaries at live start-up (#91).** `e1_cli_bins_ok` (called by `e1_init` and again in `stagee1.sh` after the site file, which may set them) refuses live
  unless `KUBECTL_BIN` and `OPENSHELL_BIN` are absolute paths that resolve (symlinks followed) to regular executable files: `fail:cli-bin-not-absolute-executable`
  naming the variable, never the value. The owner pre-check reports it as `env:kubectl_bin-openshell_bin-must-be-absolute-executable-files`. Live only:
  dry-run executes nothing, and stub-exec is a test mode (its stubs are absolute paths anyway); `experiments/exp-008` is unchanged.
- **Restoration accounting and failed listings:** the residue inventory records a failed listing as `list-failed:<kind>`; the restoration verdict
  is then INCOMPLETE, never `matches-pre`.
- **Registrations:** a registration that does not identify its sandbox (null or absent argv, or no argv[1]) is UNVERIFIED (ambiguous
  attribution); a structurally malformed one (a session that is not JSON, an argv or sandbox element of the wrong type) stays
  `fail:crosswire-registration-malformed` / `-session-unreadable` (FAIL). Both STOP.

## S-B assumptions and the counter image variant (correction 3)

E1's S-B assumptions are read from `experiments/exp-006/exec-image/counter.sh`, which the variant preserves:
- executable binding: `#!/usr/bin/env bash`, so `/proc/<pid>/exe` is `/usr/bin/bash` and argv[1] is `/usr/local/bin/counter.sh` (the
  identity record `pid`/`start`/`nonce` is written to `<outdir>/identity` = `/sandbox/out/identity`);
- tick cadence: one `COUNT n=<n>` per loop, each loop waiting at most 1 s for input (`read -r -t 1`), which `E1_SB_TICK_MS`,
  `E1_SB_GATE_MS` and `E1_SB_EDGE_WAIT_MS` rest on;
- python3: the X5 probe runs `python3 -I` from PATH in both boundaries, and the supervisor's denial record must name a `.../python3[0-9.]*`
  binary (D2 regex); `python3-minimal` on Debian trixie provides `/usr/bin/python3` (-> `python3.13`). The C-06a variant does not use python.
The offline evidence that the variant keeps these is `experiments/exp-009/counter-image/validate.sh` (on main since PR #81,
`d7cfc4d`). The live create-b python3 preflight remains.

## Change map

| Id | Where (`lib-e1.sh` unless named) | What | Design |
|---|---|---|---|
| E1-01 | `stagee1.sh`, sections 1-4 | Driver; D1/D2 reuse; staged1.sh regions by asserted markers; `--stage` and `--net-only` refused | 2.1 |
| E1-02 | `_e1_sub_fn d1_init` | Evidence under `$HX/run-e1/<RUN>` (asserted delta); never mixed with D1 or D2 runs | 2.1 item 1 |
| E1-03 | `_e1_sub_fn render_all`, `step_pre` | Baseline Herdr image **H_A** (VERSIONS.md 2b: 0.9.4) so that D-T5b is H_A to H_B with no rollback event | 3.2 |
| E1-04 | `_e1_rebind_all`, `e1_use`, `e1_as`, dispatchers | Two-sandbox RUN state: per sandbox name, recorded id, workload pod, identity baseline, acks, inputs, ledger in `$E/sbx/<role>`; `meta` and a `run= sandbox= role=` first line on every per-sandbox E1 record; role-specific D1 (counter) or D2 (agent) `fetch_acks`, `ident_capture`, `ident_cmp`, `type_when_ready`, `verify_ack`, `probe_delivery` | 2.1 item 1 |
| E1-05 | `e1_approval_check`, `e1_approval_gate`, `d1_full_approval_ok` | Live reads only `$HX/owner-approval-e1`: header `E1-approved-by-owner`, exactly 32 keys once each (D2's 20 plus `events`, `counter_img`, `d2_owner_checklist_complete`, `carry_from` (round 12) and per sandbox `sa_/sb_{sandbox,role,expected_key_form,expected_exe}`); `h_a_approved=1`; `wall_max_s=21600` (OD-7); revision rule extended to exp-009. Never falls back to the D2 or D1 record | 2.1 item 3, 7 |
| E1-06 | `e1_bind_load`, `e1_bind_check`, `e1_expected_form` | Per-sandbox bindings, checked against the fixed role table at start and re-checked at every use. Named STOPs (below). `absent` is accepted only for the slot whose role is `counter` | 2.1 item 3 |
| E1-07 | `_e1_O_create`, `e1_build_create` | **Role-bound create (OD-9c widening):** S-A the D2 form, exactly one run-bound `--provider` right after `--from <agent image>`; S-B `--from <counter image>`, no provider, the D1 counter argv. Element-by-element comparison with the recorded argv; one create per role; a third create, an unrecorded name, the other role's name, `--provider=`, a second provider, `--driver-config*`, `--policy`, `--upload`, `--keep`, `--no-keep`, `--forward`, `--expose`, `--editor` refused; S0 clean required, and S1a-counter clean for S-A | 2.1 item 2 |
| E1-08 | `O` | `sandbox exec` (C-04a fixed X5), `logs` (C-04b fixed form), `get` and `delete` only for the selected one of the two recorded sandboxes, through the unchanged D2/D1 forms; no sandbox call without a selected sandbox | 2.1 item 3 |
| E1-09 | `sbx_identity_guard`, `sbx_discover` | The D1 guard (recorded id, name, run label, workspace) plus the `exp008.stage=e1` and `exp009.role=<role>` labels; discovery reports `mismatch:role-or-stage-label` (no delete, owner inspection) | 2.1 item 2 |
| E1-10 | `e1_step_create` | Create order **create-b (counter) before create-a (agent)**: the provider-less sandbox's prerequisites (Kata capacity, python3) are established before the model-backed one exists. Per sandbox: Kata gate, baseline identity, PTY size, python3 preflight, S1a scan, distinct ids and pods, third-sandbox check; second-provider check before create-a | 3.1, 6 |
| E1-11 | `KXW`, `e1_kxw` | Workload scripts bound to the selected sandbox's own pod and script set; a script of one role against the other role's pod, a mixed set or a shared pod is refused | 2.1 item 3 |
| E1-12 | `E1_WXS_B[agentkey]` | **C-06a-type widening:** the counter variant of the live key-form script, derived from the D2 script by two asserted substitutions (identity record `/sandbox/out/identity`; executable class `counter` = `/proc/<pid>/exe` is `/usr/bin/bash` and argv[1] is `/usr/local/bin/counter.sh`). The counter's identity record has `pid`/`start`/`nonce`; the D1 identity capture adds `procstart`, which is what the D2 verdict binds | 2.1 item 3 |
| E1-13 | `e1_python3_preflight`, `WXS[pycheck]` | Read-only `python3` presence check in both workload pods after the Kata gate; absent or unreadable STOPs. Repo sources show the EXP-006 counter image has no python3; S-B therefore uses the EXP-009 counter variant (OD-9f), and this live check stays as defence in depth | 2.1 item 6 |
| E1-14 | `e1_x5_verdict`, `e1_agentkey_verdict`, `e1_t8_role` | Per-sandbox R1 on the unchanged D2 verdicts with the approval-bound expected key form and executable; S-B workload path must be `absent`; D-T8 (ii) for S-B requires no placeholder anywhere; (iii) applies to S-A only | 2.1 item 3, 3.5 |
| E1-15 | `e1_window_policy`, `e1_policy_ledger_verdict`, `e1_r1_class`, `e1_r1_foreign`, `e1_r1` | Strict node-clock window from each sandbox's own workload clock (`d2_clock_verdict`, `d2_window_verdict` of #68); per-sandbox probe-window ledger; unverified vs attribution-failure labels; sequential probes with a separation; recorded cross-sandbox check; FIND-110: after the single probe the LOGS (only) are re-read every 2 s for up to `E1_R1_LOG_WAIT_S`=10 s after the first read (checked before each re-read; each read keeps its client timeout, so the worst case is 10 s plus one client timeout, and a timeout STOPs through the cli-timeouts rule) until every destination has a probe-shaped record in the window (`e1_r1_window`, `e1_r1_logs_ready`, a heuristic that never decides pass), then the verdict is computed once on the final read; `log_reads=<n> log_wait_ms=<ms>` recorded | 2.1 item 9, 3.5 |
| E1-16 | `e1_step_attach`, `e1_step_r1pre` | One harness-launched pane per sandbox (root pane for S-A, a split for S-B); S1b per sandbox before its first typed input; a baseline token per pane (positive controls); R1-pre per sandbox before the first event, gating (the probe runs once; FIND-110 bounded log re-read as in E1-15) | 3.3, 3.5 |
| E1-17 | `e1_event`, `e1_pane_restore`, `e1_counter_progress`, `e1_gate` | Exactly D-T4a, D-T5b, D-T4b; one Herdr action, then each sandbox separately: M1, M4 (own `-M4` line, gating at D-T4a/D-T5b, recorded at D-T4b), lease, progress (S-A M3 with D2 classes; S-B counter) | 3.2, 4 |
| E1-18 | `e1_m5` | M5 per sandbox at D-T4a and D-T5b, only after both M4 lines: S-A strict probe reply plus a further step; S-B its own `mark` token ACKed in its own log with its baseline pid/start/nonce and pane, plus a further tick. D-T4b: not run | 3.4, 4 E-4 |
| E1-19 | `e1_crosswire`, `e1_resume_pair_check`, `e1_resume_argv_check`, `e1_session_post`, `e1_token_cross` | Before and after every event: each pane's hn-attach chain attached to its own sandbox; exactly two registrations, one per sandbox, not identical, each with its own GetSandbox baseline; tokens never reach the other sandbox's log/transcript or pane. Security STOP | 2.1 items 4-5, 3.4, E-6 |
| E1-20 | `e1_record_create`, `e1_pvc_gone`, `$ev-sidebar.json` | Recorded only: default PVC name/owner/class per sandbox and its disappearance, inferred workspace mode, `allowDriverConfig` (unmeasured), CreateSshSession counts (owner-gated), sidebar status, lease basis | 3.4, E-7, E-11 |
| E1-21 | `stop_rules` | E1 STOPs first, then every D1 and D2 rule (refusals, OD-7 wall clock, identity, scans, policy hash, credential, gating FAIL lines, spend, M3, CLI timeout) | 6 |
| E1-22 | `e1_cleanup_all`, `e1_residue_inventory`, `e1_step_cleanup` | Both sandboxes deleted through the guarded form after discovery (agent first); PVC must disappear (else residue); namespace only when both are confirmed gone; the D2 write-once restoration verdict and `restoration-final-<k>` (inherited from #68, not duplicated) | 6 |
| E1-23 | `e1_step_report`, `e1_verdict_{continuity,security,restoration,overall}`, `e1_restoration_report` | Per sandbox first, then the aggregate gate lines, then four separately reported verdicts (below); the original restoration verdict, its residue and the latest final accounting side by side | 4 rules, 2.1 item 7 |
| E1-25 | `e1_counter_img_load`, `e1_counter_img_verdict`, `k8s/sandbox-counter-e1.env` | OD-9f: the S-B image comes from E1's own env file (digest-pinned to the revalidated published digest; formerly a marked placeholder); placeholder, tag-only, EXP-006 digest and agent image are refused before any create; the approval record binds the digest | OD-9f |
| E1-26 | `e1_baseline_check` (step `pre`), `d2_owner_checklist_complete` | OD-9g: workspace exp008d is reused only from a clean baseline (read-only, from the D1/D2 `pre` inventory; STOP before any create) and with the owner's attestation of the D2 owner checklist in the approval record | OD-9g |
| E1-27 | `e1_step_final` (step `final`) | The separate, read-only, AUTHENTICATED final accounting after the owner's provider/profile deletion and BEFORE the owner's operator credential revocation and CLI logout: one read-only probe (`e1_final_probe`: `sandbox list --workspace exp008d`; a failure refuses with `final refused: operator CLI listing failed ...; nothing recorded`, writing no `inv/final-<k>` or `restoration-final-<k>`), then residue, `inv/final-<k>`, `restoration-final-<k>`; deletes nothing | 6 |
| E1-28 | `e1_r1_class` (`ambiguous`), `e1_crosswire`, `e1_resume_pair_check`, `e1_verdict_security` | Correction 2: a record or instance that cannot be attributed to exactly one sandbox is security UNVERIFIED with a named `security-unverified:ambiguous-attribution:*` reason (STOPs kept), never window-limited | 3.5, E-6 |
| E1-24 | `tests/e1/` | Runner, stubs, dry-run golden | 2.1 item 8 |

## Allowlist: what is new compared with D2 (all need owner approval before any live use)

Mutating:
1. A **second `sandbox create`**, the fixed S-B form: `--from <counter image> --detach --tty --restart-policy never --no-auto-providers --label exp008.run=<RUN> --label exp008.stage=e1 --label exp009.role=counter -- /usr/local/bin/counter.sh /sandbox/out`, no provider (OD-9c).
2. The S-A create keeps the D2 form; its labels change from `exp008.stage=d2` to `exp008.stage=e1` plus `exp009.role=agent`.
3. A **second identity-guarded `sandbox delete`**, for the S-B name only.

Read-only:
4. The fixed X5 `sandbox exec` (C-04a) and the fixed `logs` read (C-04b) for a **second** sandbox (S-B), each behind S-B's identity guard.
5. New fixed workload scripts in the S-B pod: the C-06a counter variant (`agentkey`, E1-12), the X5 probe (`probe`) and X4 (`credb`), identical
   to D2's; and a new fixed script `pycheck` in both pods (E1-13).
6. `kubectl -n <gateway ns> get pvc -o jsonpath=<name|owner kind|owner name|storage class>` (E1-20).

Unchanged: the D1 kubectl mutation forms, the Herdr subcommand allowlist (`pane split` and `pane list` were already allowed), provider and
profile listings (C-05), no `--driver-config*` for either sandbox (`allow_driver_config` stays disabled, OD-9a).

## Named STOPs added by E1

- Binding: `fail:role-mismatch`, `fail:sandbox-name-not-bound`, `fail:expected-key-form-not-bound`, `fail:expected-exe-not-bound`.
- Evidence vs binding: `fail:key-form-placeholder-on-sandbox-path-expected-absent`, `fail:key-form-<f>-on-kubectl-path-expected-absent`,
  `fail:agent-exe-<x>-expected-counter` (plus the unchanged D2 names, e.g. `fail:key-form-absent-on-sandbox-path`,
  `fail:agent-key-form-<f>-expected-<f>`).
- R1 ledger: `fail:policy-denial-window-overlap`, `fail:policy-denial-window-check-reused`, `fail:policy-denial-record-<dest>-unexplained`,
  `fail:policy-denial-window-<clock or window reason>` (from #68's helpers). Each R1 failure is labelled `UNVERIFIED (log delivery not shown)`,
  `ATTRIBUTION FAILURE`, `PROBE FAILURE` or `SECRET`. Unverified = a failed or timed-out logs read, an empty log, or a destination
  with no record while no destination has a conflicting, duplicate or out-of-window record; everything else about the denial record is an
  attribution failure. Both STOP.
- Cross-wiring (security): `fail:crosswire-<role>-attached-in-<other>-pane`, `fail:crosswire-registrations-<n>`, `fail:crosswire-identical-argv`,
  `fail:crosswire-<role>-registrations-<n>`, `fail:crosswire-baseline-of-other-sandbox`, `fail:crosswire-session-unreadable`,
  `fail:crosswire-hn-attach-log-unreadable`, `fail:crosswire-registration-malformed`, `fail:crosswire-baseline-unreadable`,
  `fail:crosswire-unmeasured-pane-not-recorded`, `fail:crosswire-unmeasured-<role>-{log,pane}-unreadable`, `fail:crosswire-token-unknown`,
  `fail:crosswire-<role>-attached-in-an-unrecorded-pane`, `fail:crosswire-unmeasured-<role>-not-attached-in-own-pane` (positive binding: at
  every check each sandbox must have a connected instance in its own recorded pane and none in any other pane),
  `fail:crosswire-token-counter-reached-agent-transcript`, `fail:crosswire-token-agent-reached-counter-log`, `fail:crosswire-token-<role>-rendered-in-<other>-pane`.
- Round 4: `fail:baseline-not-clean:<leftover-*|unverifiable:*>` (OD-9g), `fail:counter-image-{placeholder,tag-only,exp006-digest-without-python3,is-the-agent-image,malformed}`
  (OD-9f), `record:missing|mismatch-d2_owner_checklist_complete`, and security UNVERIFIED `security-unverified:ambiguous-attribution:{window-overlap-<role>-<check>,record-in-<other>-window-<check>,cross-sandbox:*}`,
  `unverified:ambiguous-attribution:{hn-attach-instance-without-pane-<role>,registration-without-sandbox}`.
- Other: `fail:third-sandbox`, `fail:unexpected-provider`, `fail:sandbox-ids-not-distinct`, `fail:workload-pods-not-distinct`,
  `fail:python3-absent`, `fail:python3-check-{timeout,rc-<n>,malformed}`, gating `-M4 FAIL` lines, S-B progress unmeasured (`COUNTER-UNMEASURED`;
  also when no tick precedes the window or none follows it). No M5 input is typed into either pane after any recorded STOP condition
  (`e1_stop_condition`: STOPPED, a refusal, any gating FAIL line including the other sandbox's, the OD-7 wall clock (`WALL_MAX`, value
  unchanged), and every STOP marker file), re-evaluated
  immediately before each sandbox's input: `<event>/<role>-M5 NOT-RUN stop-condition:<f>`. The aggregate is written and the run STOPs on the
  underlying reason. The run level is never PASS while any STOP condition exists, and it also requires S0, S1a and S1b of both sandboxes, S2,
  and every D-T8 item of both sandboxes to pass.

## Gating, recorded, window-limited, untested

| Criterion | S-A | S-B | Class here |
|---|---|---|---|
| M1 identity (incl. GetSandbox start) at every event | 10 elements | 6 elements | Gating |
| M2 conversation identity | sid, transcript lineage | n/a | Gating |
| M4 automatic reattachment into its own pane, with lease | D-T4a, D-T5b | D-T4a, D-T5b | Gating; recorded at D-T4b |
| M5 usable input | D-T4a, D-T5b | D-T4a, D-T5b | Gating; not run at D-T4b |
| Progress | M3, D2 classes | counter: >= 2 consecutive ticks inside the window, continuous from the last tick before it AND into the first tick after it, when the conservative window is >= 3000 ms | S-A window-limited never PASS; S-B gating, else window-limited. The 3000 ms gate rests on the 1 s cadence read from `counter.sh` (`read -t 1`): source-derived, not live-verified |
| Cross-wiring and input ownership | yes | yes | Gating (security) |
| R1 (R1-pre and D-T8) | placeholder | absent | Gating (security) |
| D-T8 (ii), (ii-b), (v) | yes | yes | Gating; (iii) S-A only |
| Sidebar, lease basis, PVC, workspace mode, allowDriverConfig, CreateSshSession, cross-sandbox log records, registered pane cwd | | | Recorded only |
| Live log delivery, real CLI output formats, S-B nonce continuity (optional in the design) | | | Untested / not implemented |

## R1 probe windows (design 3.5, review refinements)

Per sandbox, `$ES/r1-windows.tsv` holds one line per check with a validated window: `check t0_s t1_s tol_s lo hi verdict` (tol 2 s). A record
is placed by its own supervisor timestamp. A check counts only records in its own window; windows of one sandbox must not overlap; a
probe-shaped record outside the window is ignored only when it lies inside an earlier window of the same sandbox that is recorded **and
passed**, is itself a policy-denial record in the exact D2 form, and is accounted for by that window's recorded satisfying records compared as
a **multiset** (each recorded line exempts one occurrence). Anything else placed there fails: an ALLOWED or other-reason record is
`conflicting`, an extra or duplicate denial (for example one that arrived after that check read the log) is `unexplained`; in a failed window or
in no window a record is `unexplained`. The two sandboxes are probed one after the other, and the second waits until 2 x 2 s + 1 s have passed since the first's bracket
ended. Whether a sandbox's log holds only its own records is a **hypothesis**: `e1_r1_foreign` records any probe-shaped record inside the
other sandbox's windows and overlapping windows; the report flags them and a flag keeps run-level PASS from being established. Residual attribution risk (record pid `(0)`) is accepted by the owner
for this controlled experiment only and is not mitigated here.

## Other recorded-only details

- **Registered pane cwd** (design 3.4, E-6): recorded from the Herdr session JSON at every cross-wiring check with a session (`registered_cwd:`
  in `obs/<label>-crosswire.txt`). The Herdr snapshot stores a cwd (`persist/snapshot.rs`, research #77), but the JSON key `cwd` is an
  assumption not confirmed from a pinned fixture; when absent it is recorded as `not-measured`. It is never gating (distinct argv carry the check).
- **S-B continuity at the window edges** (E1-17): the ticks just before and just after the Herdr-absent window must be adjacent to the ticks
  inside it, and when the window holds no tick, to each other (a reset or stall is `no`). The first tick after `t_client_attach` may not be in
  the log yet when it is read right after the event, so a missing one is re-read `POLL_S` apart (the harness's inherited poll cadence) for at
  most 2 counter periods (`E1_SB_EDGE_WAIT_MS` = 2 x the 1 s cadence of `counter.sh`) before it is classified unmeasured (which STOPs). This is
  not a run deadline and weakens no STOP; the re-reads and the time spent are recorded (`edge_rereads`, `edge_wait_ms`).
- **PVC disappearance** (E1-20): the poll bound is inherited, not new: d1/lib.sh `cleanup_all` waits up to 30 x `POLL_S` for a deleted sandbox
  to be absent, and E1 waits the same bound (`E1_PVC_WAIT_POLLS=30`) for its default PVC, which ownerReference garbage collection removes after
  the Sandbox. The observed time is recorded; it never STOPs; a surviving PVC is residue and makes cleanup incomplete.

## Not verified live (round 7c)

FIND-111 (round 15): the real two-workspace `session.json` shape is observed (RUN 1210-1920, sanitized fixture `tests/e1/fixtures/session-shape-1210-1920.json`); not live-verified: that the fixed harness passes the pre-event check there, and whether a post-event `session.json` shows both registrations on the first read or only after Herdr's debounced save (the bounded re-read covers a save that comes up to 10 s late; nothing was captured live), and whether a post-event file that already shows both registrations was saved after the restart (a stale pre-restart file would be judged as it is; see the stale-snapshot limitation in round 15).
FIND-112 (round 16): not live-verified: the cause (a probe's `runc init` is the hypothesis, unproven); that a re-scan finds the transient process gone on the real cluster (a process unreadable at every scan for 10 s still STOPs as `incomplete`); that 10 s is long enough. Residual risk: a process unreadable in an earlier scan that exited before the final scan was never measured; a clean verdict after a re-scan does not cover it (its comm is recorded in `scan-<id>.reads.txt`).

The real CLI's stderr behaviour on a healthy `sandbox list` is unverified. The `final` probe refuses on a broad stderr keyword set (fail-closed,
recoverable). If the real CLI routinely prints a matching banner or warning, `final` will refuse and must be re-examined; `obs/final-probe-<n>.txt`
shows why.

## Running the offline tests

```
cd experiments/exp-009 && env -i HOME=$HOME PATH=<uv>:/usr/bin:/bin KUBECONFIG=/dev/null bash tests/e1/run.sh
cd experiments/exp-008/stage-d && env -i ... bash tests/d2/run.sh; bash tests/d1/run.sh; bash tests/d1/scan.sh
```

The stub `all` loop (dry-run and stub-exec only) runs every step except `final`, which needs a sealed original verdict and is exercised
separately by the tests. Results, environment and counts: [reports/impl-e1.md](reports/impl-e1.md).
