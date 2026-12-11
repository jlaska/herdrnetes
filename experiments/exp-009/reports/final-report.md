# EXP-009 final report (DRAFT): two OpenShell sandboxes under one disposable Herdr

**Status: DRAFT, agent-generated (Claude Code), 2026-12-10. Not accepted. Grants nothing.** It authorizes no live run, credential action,
spend, merge or ADR change. The experiment is not finished: at least one more E2 RUN follows a harness fix (FIND-111). Rows marked
`pending RUN <next>` are placeholders, not results. Original verdicts below are quoted as recorded and are never upgraded. The 1210-1920
verdicts are the harness's; the owner has not yet approved a result post for that RUN.

Sources: [design](../../../docs/experiments/09-multi-sandbox.md), [ADR-0002](../../../docs/decisions/ADR-0002-openshell-owned-execution.md) (Proposed),
[E1 README](../e1/README.md), [impl-e1](../e1/reports/impl-e1.md), [e2-readiness](../e1/reports/e2-readiness.md), [e2-authorization](../e1/reports/e2-authorization.md),
research ([storage](../research/workspace-storage.md), [Herdr](../research/herdr-integration.md)), and [#70](https://github.com/jlaska/herdrnetes/issues/70)
(authorizations and owner-approved result posts), [#72](https://github.com/jlaska/herdrnetes/issues/72), [#79](https://github.com/jlaska/herdrnetes/issues/79),
[#93](https://github.com/jlaska/herdrnetes/issues/93), PRs #80 to #95.
Labels as ADR-0002: **DEM** demonstrated (scope stated), **SRC** source-read, **INF** inference, **HYP** hypothesis, **P** proposal.
Verdict words as the harness: PASS, FAIL, UNVERIFIED, INCOMPLETE, NOT-DEMONSTRATED, PENDING-OWNER.

## 1. Scope and hypothesis

- **Hypothesis (HYP).** One disposable Herdr (0.9.4, then 0.9.5) reattaches two independent OpenShell sandboxes after Herdr restart, upgrade and
  forced deletion, each pane to its own sandbox, with no cross-wiring; and the deferred D2 security boundary (R1, M6) holds per sandbox.
- **Sandboxes.** `exp008d-<RUN>-a` (model-backed Claude Code agent, one provider, expected key form `placeholder`) and `exp008d-<RUN>-c`
  (provider-less counter, `absent`), workspace `exp008d`, Kata, default per-sandbox PVCs. Nothing else (no `allow_driver_config`, no
  repository hydration, no plugin, no N>2, no rollback).
- **Events (design 3.2).** D-T4a restart on H_A, D-T5b upgrade H_A to H_B, D-T4b forced deletion on H_B. M4 and M5 gate at D-T4a and D-T5b for both sandboxes.
- **Bounds.** $2 budget, harness STOP $1.60, Console cap $5; any CLI timeout or STOP ends the RUN, then only cleanup, owner deletion, final, report.
- **Result so far.** Four live RUNs, all stopped before any event. No continuity claim (M1 across events, M2 to M5) has been tested.

## 2. What was built offline

All merged to main on the owner's instruction (agent-generated PRs; owner reviews and squash-merges). Harness at the last RUN: `1476bee`.

| PR | Content | Merge |
|---|---|---|
| #80 | E1 harness: separate driver `e1/stagee1.sh` + `lib-e1.sh`, D1/D2 reused by asserted deltas (zero edits under `experiments/exp-008`), per-sandbox state, role-bound create/delete/exec/logs allowlist, per-sandbox R1 and ledger, four verdicts, final accounting; counter digest pinned | `efc8bf9` |
| #81 | Counter image variant `exp009-counter-py1` (adds `python3-minimal`; OD-9f); digest `sha256:1887e03a…a57c`, validated 37/0/0 (Docker run 47888419080, owner path A; podman agent gate) | `d7cfc4d` |
| #82, #83 | FIND-105: validator E8 false positive; revalidation workflow prune fix. Publication run 47838397641 stays DO NOT PIN | `39061b9`, `0b44804` |
| #84 | Readiness runbook, 31-key approval-record template, owner-run approval pre-check (`approval-precheck: ok`) | `901a3b4` |
| #85 | D2 checklist owner attestations (item 4 PARTIAL), D2 report 5.3 correction, FIND-106 | `0fcc930` |
| #86 | FIND-107 (name length) and FIND-108 (cleanup read) | `5528e44` |
| #87 | FIND-109 (names accepted by `hn-attach`: `exp008d-<RUN>-a|c`) | `02705ce` |
| #88 | Provider carry-over across RUNs (`carry_from`; approval record 32 keys; `pre`, `scan0`, `final` aware) | `3e34ed9` |
| #89 | FIND-110: bounded logs-only R1 re-read (2 s steps, up to 10 s; probe and clocks once; one verdict on the final read) | `a945397` |
| #95 | #90: owner confirmation accepts `not-reached` (only if t8 never ran) and a zero Console reading, as notes, never PASS; #91: absolute executable `KUBECTL_BIN`/`OPENSHELL_BIN` at live start-up | `2d1a139` |
| #94 | #92: D1 test injection canary moved from a fixed `/tmp/x` to a per-run temp dir (test-only) | `1476bee` |

- **Offline evidence at `1476bee` (B6, agent-run).** E1 1345/0/0, pre-check 122/0/0, D2 685/0/0, D1 1740/0/2 (2 opt-in skips), scan 80/0/0,
  counter-image 49/0/0 and 130/0/0. B8 isolated dry run rc 0, nothing executed, 340 lines, golden except 4 site and digest lines (FIND-106 procedure).
- **Reviews.** Independent agent reviews at several rounds found no blocker (see impl-e1). Owner review is separate.
- **Not built:** per-repository PVCs, plugin, broker, S-B nonce-file continuity check (design 3.4, optional).
- **Limit of offline stubs.** The stubs missed three real constraints that live RUNs then exposed: gateway name length (FIND-107), `hn-attach` name rule (FIND-109)
  and Herdr's real `session.json` workspace layout (FIND-111).

## 3. Live RUN ledger

Common: workspace `exp008d`; names `exp008d-<RUN>-{a,c}` from 1209-1300 (`exp009e-` at 1208-1500, `e9-` at 1208-2000); counter digest `1887e03a…a57c`;
agent image `b70f90a6…4ff18`; H_A `10f5f46b…0e51`, H_B `86a908aa…85a6`. Authorization comments are on #70.

| | 1208-1500 | 1208-2000 | 1209-1300 | 1210-1920 | next RUN |
|---|---|---|---|---|---|
| Authorization (#70 comment) | 7521787958 | 7534796896 | 7563451932 | 7605766194 (owner delegated in-session, 2026-12-10) | pending |
| Harness commit | `901a3b4` | `0fcc930` | `3e34ed9` | `1476bee` | pending |
| Provider | created by owner, this RUN | created by owner, this RUN | carried from 1208-2000 | carried | carried (owner decision) |
| Steps reached | pre, apply, net dns, idp, net verify, herdr, scan0, create-b | as left, plus create-b, create-a, attach | as left, plus attach pass, r1pre | as left, plus attach pass, r1pre pass, t4a-pre | pending |
| STOP point | create-b | attach | r1pre (counter) | t4a, pre-event cross-wiring check | pending |
| Cause | gateway name limit (25 > 19), FIND-107 | `hn-attach: invalid sandbox name`, FIND-109 | counter R1 UNVERIFIED, `fail:policy-denial-record-<dest>-count-0`, FIND-110 | `SECURITY: D-T4a-pre: fail:crosswire-registrations-0`, FIND-111 | pending |
| Continuity | INCOMPLETE (no event run) | INCOMPLETE (no event run) | INCOMPLETE (no event run) | INCOMPLETE (no event ran) | pending RUN <next> |
| Security | INCOMPLETE (S0 clean, evidence scan clean; S1/S2/R1 not run) | INCOMPLETE (S0, S1a clean both, Kata gate pass both; S1b/S2/R1 not run) | INCOMPLETE (S0, S1a, S1b clean both; R1-pre pass agent, UNVERIFIED counter; S2, t8 not run) | FAIL (fail:crosswire-registrations-0; S2, r1-t8 and t8-items not run) | pending RUN <next> |
| Restoration | FAIL (original NOT-CLEAN; final matches-pre, recorded separately) | FAIL (original NOT-CLEAN; final INCOMPLETE pending-owner-delete=providers,profiles) | FAIL (same as 1208-2000) | FAIL (original NOT-CLEAN; final-1 NOT-CLEAN, PV still present; final-2 INCOMPLETE pending-owner-delete=providers,profiles, carried-present) | pending RUN <next> |
| Overall | FAIL (stopped) | FAIL (stopped) | FAIL (stopped) | FAIL (stopped) | pending RUN <next> |
| Harness spend estimate | none (no model call) | none (agent never launched) | USD 0.0008 (7 messages) | USD 0.001264 (11 messages) | pending |
| Console spend | USD 0.00 per the owner-approved post | pending owner | pending owner | pending owner | pending owner |
| Owner-approved result post | 7529363682 | 7563483751 | 7571435780 | not yet posted | pending |

Estimates are the harness's (the Console is authoritative). Console readings for the carried key are not recorded for three RUNs; the owner-confirmation
record that would carry them is outstanding.

### 3.1 RUN 1208-1500 (STOP at create-b)

- Gateway refused the name `exp009e-<RUN>-counter` (25 characters; limit 19). Nothing created; `create-a` never ran.
- Fix: FIND-107 (#86). FIND-108 seen at cleanup (missing-file read message), also #86.
- Original `restoration=NOT-CLEAN` (provider and profile present by design; Herdr PV still reclaiming). After the owner's deletion, `final`
  recorded `matches-pre` as a separate record. The original is unchanged.
- The D2 item 4 attestation (`membership-removed`) was found incomplete at B7 (Herdr service account membership persisted); the owner accepted it for E2 (#70 comment 7522089144; PARTIAL in the D2 checklist, #85).

### 3.2 RUN 1208-2000 (STOP at attach)

- First live two-sandbox create: counter and agent each passed the Kata gate and S1a; the FIND-107 fix worked at the gateway (14-character names).
- `attach` timed out after 300 s: `hn-attach` accepts only `exp008d-` + `[a-z0-9-]{1,40}`. No model call (Claude never launched).
- Owner decision 2026-12-09: carry the provider, profile and credentials to the next RUN (#88); saved the Herdr Secret before cleanup.

### 3.3 RUN 1209-1300 (STOP at r1pre)

- First live attach of two Kata sandboxes through one Herdr: agent ready 4141 ms, counter 909 ms, `crosswire=ok`, S1b clean both, each pane received its baseline token. FIND-109 fix worked.
- r1pre: agent pass (attributable denial per probe destination); counter probe blocked (errno 13) but the single logs read held no denial record: UNVERIFIED.
- Lag hypothesis (HYP, not confirmed; sandboxes deleted). Fix: FIND-110 (#89). Model use estimate USD 0.0008.

### 3.4 RUN 1210-1920 (STOP at t4a, pre-event cross-wiring check)

Agent-run; authorized on #70 comment 7605766194, which the owner delegated in-session on 2026-12-10.

- `pre`: baseline=clean, carried provider and profile. `net dns`: the same 2 IdP addresses as 1208-2000 and 1209-1300, applied under the owner's delegation; `net verify` pass.
  B12: the owner recreated the Secret from the 1209-1300 copy. `herdr`: H_A Ready, credential and bootstrap preflights ok. `scan0` clean.
- `create-b`, `create-a`: Kata gate pass, S1a clean for both. `attach`: pass, both baseline tokens delivered, identity same, `crosswire=ok`, S1b clean for both.
- `r1pre`: **pass for both sandboxes.** Agent `log_reads=1 log_wait_ms=13`; counter `log_reads=1 log_wait_ms=12`. The records were present on the first read, so the FIND-110
  re-read was not needed. The lag hypothesis was not observed in this RUN; it is neither confirmed nor refuted (#93).
- `t4a`: STOP at the pre-event check, `fail:crosswire-registrations-0`. The `hn-attach` log binding was correct (each sandbox connected only in its own pane, w2:p1 agent, w2:p2 counter).
  Cause (proposed FIND-111, harness defect): the check reads only `.workspaces[0]` of Herdr's `session.json`; real Herdr has a default workspace 0 and a workspace 1 `exp008d` holding both registrations.
  The D1 `resume_argv_check` returned path-differs (recorded only), for the same reason. The offline stub modelled one workspace.
- Model use estimate USD 0.001264 (11 messages, reliable). Console spend pending owner.
- After the STOP: owner decision (2026-12-10) to carry over again (provider, profile, credentials and the saved Secret file stay). `cleanup`: sandboxes, Herdr and namespace deleted, both sandbox PVCs gone.
  Sealed original `restoration=NOT-CLEAN` (inventory:pvs providers:UNEXPECTED profiles:UNEXPECTED; carried-as-pre; Herdr PV still reclaiming). final-1 NOT-CLEAN (PV still present); final-2 INCOMPLETE pending-owner-delete=providers,profiles, carried-present.
- Recorded verdicts: continuity INCOMPLETE (no event ran); security FAIL (fail:crosswire-registrations-0; S2, r1-t8 and t8-items not run); restoration FAIL (original NOT-CLEAN); overall FAIL (stopped). Evidence scan clean.
- **The harness verdict stands.** The agent's reading of the evidence (exactly two registrations, distinct argv, each naming its own sandbox with its own GetSandbox baseline) is a post-hoc analysis of a check that did not look at the right workspace (INF). It is not a pass of the cross-wiring criterion.

## 4. Measurement disposition

Status words: DEMONSTRATED at run scope (observed in a stated RUN, n=1), NOT DEMONSTRATED, NOT REACHED (the RUN stopped before it), UNVERIFIED.
"Gating" is per the design (section 4 rows E-1 to E-12).

| Measurement | Gating or recorded | Best evidence so far | Status | Limitations |
|---|---|---|---|---|
| M1 identity at create/attach baseline (pid, start, nonce, GetSandbox start), per sandbox | gating (E-1) | 1210-1920 and 1209-1300 attach: identity same, baseline captured for both | DEMONSTRATED at run scope, baseline only | Not compared across any event; n=1 per RUN |
| M1 identity across D-T4a, D-T5b, D-T4b | gating (E-1) | none | NOT REACHED | |
| M2 agent conversation identity (agent) | gating (E-2) | none | NOT REACHED | counter has no conversation |
| M3 progress while Herdr absent (agent steps; counter ticks) | window-limited (E-5) | none | NOT REACHED | D2 classes apply (window-limited is NOT-DEMONSTRATED) |
| M4 automatic reattachment at D-T4a (each sandbox) | gating (E-3) | none | NOT DEMONSTRATED (NOT REACHED) | Single-sandbox D1/D2 evidence only (ADR-0002, DEM n=1 each) |
| M4 at D-T5b (H_A to H_B) | gating | none | NOT DEMONSTRATED (NOT REACHED) | D2 recorded D-T5b but did not gate it |
| M4 at D-T4b (forced) | recorded | none | NOT REACHED | |
| M5 usable input at D-T4a | gating (E-4) | none | NOT DEMONSTRATED (NOT REACHED) | |
| M5 usable input at D-T5b | gating | none | NOT DEMONSTRATED (NOT REACHED) | M5 is not run at D-T4b by design |
| Pre-attach baseline token delivery, per pane | gating baseline (3.3) | 1209-1300, 1210-1920: each pane received its own token | DEMONSTRATED at run scope | Baseline only; not after any event |
| Cross-wiring at attach (`hn-attach` log binding, argv, identity) | gating (E-6) | 1209-1300 and 1210-1920: `crosswire=ok`; each sandbox connected only in its own pane | DEMONSTRATED at run scope | Binding is from the `hn-attach` log, not Herdr registrations |
| Cross-wiring pre-event check (D-T4a-pre), registrations | gating (E-6) | 1210-1920: `fail:crosswire-registrations-0` | NOT DEMONSTRATED (recorded FAIL; FIND-111 harness defect) | Check read only workspace 0; pending RUN <next> |
| Cross-wiring post-event, all events | gating | none | NOT REACHED | pending RUN <next> |
| Input ownership (token to one pane never reaches the other; counter log) | gating (E-6) | none after events | NOT REACHED | Agent-to-counter direction is weak via the counter log (design 2.1) |
| Lease state, sidebar, CreateSshSession counts, PVC naming (E-7, E-11) | recorded | none | NOT REACHED | |
| R1 at r1pre, agent | gating (E-9) | 1209-1300 pass; 1210-1920 pass | DEMONSTRATED at run scope | Pid `(0)` attribution residual risk accepted for EXP-009 only |
| R1 at r1pre, counter (`absent`, negative control) | gating (E-9) | 1209-1300 UNVERIFIED (logs lag HYP); 1210-1920 pass | DEMONSTRATED at run scope (1210-1920); 1209-1300 UNVERIFIED preserved | Per-sandbox validated windows shown live once; sandbox-bound log read returning only that sandbox's records is still INF |
| R1 at t8, per sandbox (and live key-form item ii-b, D-T8 i to vii) | gating (E-9) | none | NOT REACHED | pending RUN <next> |
| FIND-110 re-read exercised | recorded | 1210-1920: `log_reads=1` both | NOT DEMONSTRATED (code path not exercised live) | #93 stays open; lag HYP neither confirmed nor refuted |
| Scan S0 | gating (M6) | clean in all four RUNs | DEMONSTRATED at run scope | Pattern scan only; opaque secrets not detected (ADR-0002) |
| Scan S1a (both sandboxes) | gating (M6) | clean 1208-2000, 1209-1300, 1210-1920 | DEMONSTRATED at run scope | as above |
| Scan S1b (both sandboxes) | gating (M6) | clean 1209-1300, 1210-1920 | DEMONSTRATED at run scope | as above |
| Scan S2 (post-t8) | gating (M6) | none | NOT REACHED | pending RUN <next> |
| Kata gate, both sandboxes | gating (capacity) | pass at 1208-2000, 1209-1300, 1210-1920 | DEMONSTRATED at run scope | Two Kata sandboxes plus Herdr ran together (3 RUNs); no events |
| Provider isolation: S-A placeholder only, S-B `absent`, model POSTs through proxy (E-8) | gating | r1pre only (probe-based key form is part of t8) | NOT DEMONSTRATED | Agent never ran a model-backed step in any RUN |
| Model use / spend within $1.60 / $5 | gating (E-10) | estimates USD 0.0008 and 0.001264 | UNVERIFIED (Console pending owner) | Estimates only |
| Restoration, original write-once verdict | gating (E-10) | NOT-CLEAN in all four RUNs (provider/profile carried or present; PV reclaiming) | recorded FAIL, preserved | Expected under carry-over; not a harness error |
| Final accounting (`matches-pre`) | gating (E-10) | 1208-1500 `matches-pre` (separate record); later RUNs INCOMPLETE or NOT-CLEAN | NOT DEMONSTRATED | Needs owner deletion of the carried provider and profile |
| Cleanup (sandboxes, PVCs, namespace) | gating | 1210-1920: sandboxes, Herdr, namespace deleted; both sandbox PVCs gone | DEMONSTRATED at run scope | PV reclaim lag recorded, not a failure by itself |
| Owner confirmations (key, app password, memberships, CLI) | gating for overall | none given for the carry-over chain | NOT DEMONSTRATED | Deferred by owner decision |
| Identity: `hn-attach` name and gateway name constraints | gating | accepted at 1209-1300, 1210-1920 | DEMONSTRATED at run scope | |

## 5. Findings

All are **proposed** until the owner records them. None is an OpenShell or Herdr product defect on the evidence so far (FIND-110 cause is undetermined).

| FIND | Cause | Defect class | Fix | Live verification |
|---|---|---|---|---|
| FIND-105 | Validator E8 flagged Docker's per-container `/etc/mtab` on the pulled digest (36/1/0 vs 37/0/0 before push) | Validator (counter-image tooling) | #82, #83 | Offline/CI: revalidation run 47888419080 37/0/0; digest pinned #80. Not a live-cluster finding. Run 47838397641 DO NOT PIN stands |
| FIND-106 | B8 dry run shares the live evidence tree with `pre`; `once()` marks `done-<step>` in every mode (SRC, `d1/lib.sh`) | Runbook (harness behavior) | #85 (isolated B8 procedure) | Mitigation used at B8 before all four RUNs; the unsafe form was deliberately never run (HYP) |
| FIND-107 | Sandbox names 25 and 23 characters; gateway limit 19 | Harness (stub did not model the limit) | #86 | Verified live: create accepted 14-char (1208-2000) and 19-char (1209-1300, 1210-1920) names |
| FIND-108 | Cleanup read of a never-written file printed a shell error (`2>/dev/null` ordering) | Harness | #86 | Not separately verified live (no later report of the message) |
| FIND-109 | `hn-attach` accepts only `exp008d-` + `[a-z0-9-]{1,40}` (pinned image, `hn-attach:34-37`); `e9-` names refused | Harness (design assumption; stub did not model it) | #87 | Verified live: attach pass at 1209-1300, 1210-1920 |
| FIND-110 | Single logs read after the probe lacked the counter's denial records at 1209-1300 | Undetermined; HYP supervisor log delivery lag; harness read once | #89 (bounded logs-only re-read; owner-approved semantics) | 1210-1920: both r1pre passed on read 1 (`log_reads=1`); re-read not exercised, hypothesis neither confirmed nor refuted. t8 not reached. #93 open |
| FIND-111 | Cross-wiring check reads `.workspaces[0]` of `session.json`; real Herdr has default workspace 0 and workspace 1 `exp008d` holding both registrations; same defect in D1 `resume_argv_check` (recorded only) | Harness (stub modelled one workspace) | In progress offline; no PR yet | Not verified; the 1210-1920 STOP is the live observation. Fix must read all workspaces and the stub must model the real layout |

## 6. Multi-sandbox continuity and cross-wiring so far

- **Shown (DEM, run scope, n=1 per RUN):** two concurrent Kata sandboxes (agent with provider, counter without) were created, attached through one Herdr on H_A with one pane each,
  received their own baseline tokens, and connected only in their own panes (`hn-attach` log binding), at 1209-1300 and 1210-1920. S1a and S1b scans clean for both.
- **Not shown:** any Herdr event with two sandboxes. Per-pane reattachment (M4), usable input (M5), progress (M3), identity across events, and post-event cross-wiring are all NOT REACHED.
- **Cross-wiring result of record:** FAIL at the pre-event registrations check (1210-1920), caused by a harness defect (FIND-111). It says nothing yet about Herdr behavior.
- **Single-sandbox precedent:** D1 and D2 (n=1 each, one sandbox) showed continuity and automatic reattach (ADR-0002). EXP-009 has not extended that to two sandboxes.

## 7. Security, credentials, restoration, spend

**Security validation.**

| Item | Result |
|---|---|
| R1 r1pre per sandbox | agent PASS (1209-1300, 1210-1920); counter UNVERIFIED (1209-1300), PASS (1210-1920) |
| R1 t8, live key-form read, D-T8 (i) to (vii), S2 | NOT REACHED |
| Security verdict at the latest RUN | FAIL (cross-wiring check; harness defect, not a credential finding). No secret or key shape found by S0, S1a, S1b or the evidence scan |
| M6 | NOT DEMONSTRATED (S2 and t8 never ran) |

**Credential disposition (carry-over chain; owner decisions 2026-12-09 and 2026-12-10).** Still active by owner decision. Final deletion and revocation pending.

| Item | State |
|---|---|
| Provider `exp008d-1208-2000-anthropic` and profile `claude-code-exp008c` | present, carried; deletion by owner (`owner-provider-e1.sh 1208-2000 delete`, then `list`) pending |
| Authentik app password (issued for 1208-2000) | active, not revoked; revocation pending |
| Console key (dedicated, issued for 1208-2000) | active; revocation pending; Console spend readings pending |
| Operator CLI session and `exp008d` memberships (service account and operator) | held; removal after a complete `final`, pending |
| Saved Herdr credential Secret file (owner-only) | kept for the next RUN; shred pending |
| Agent handling | the agent never read or handled a credential value |

Carry-over increases the exposure window of one key, one app password and one provider over several RUNs. It reduces owner credential steps. Both are owner decisions; neither is a finding.

**Restoration.** All four sealed original verdicts are NOT-CLEAN (carried resources present by decision, or PV reclaim lag). Under the design, the restoration element is
satisfied only by a final accounting of `matches-pre` plus owner confirmations. Only 1208-1500 has a `matches-pre` final, and it is recorded separately from the original FAIL.

**Spend.** Harness estimates sum to about USD 0.002 across all RUNs; no RUN approached the $1.60 STOP. Console readings are pending owner for three RUNs.

## 8. Demonstrated vs hypothetical

| Class | Statement |
|---|---|
| DEM (run scope) | Two Kata sandboxes plus Herdr run together on this cluster; one provider-backed agent, one provider-less counter, each created with its own role-bound form |
| DEM | Gateway accepts 19-character names; pinned `hn-attach` accepts `exp008d-<RUN>-a|c`; both panes attach and receive their own tokens with `crosswire=ok` |
| DEM | R1-pre passes for both sandboxes in their own validated windows (1210-1920); S0, S1a, S1b clean |
| DEM | Offline harness fail-closes on each defect above, with named STOPs and an unchanged original-verdict discipline |
| DEM (negative) | Three live RUNs stopped on harness defects that offline stubs did not model |
| NOT DEMONSTRATED | M4, M5, M3, M2, identity across events for two sandboxes; cross-wiring after events; R1 at t8; M6; E-8 provider isolation with model traffic |
| HYP | FIND-110 log-lag cause; that the sandbox-bound logs read contains only that sandbox's records (INF) |
| HYP | Herdr reattaches several sandboxes without interference after restart, upgrade or forced deletion |
| SRC (not run) | Default PVC is owned by the sandbox and deleted with it (#75); Herdr 0.9.5 has no sandbox-provider interface (#77) |
| UNVERIFIED | Console spend for the carried key |

## 9. Implications for ADR-0002 and the Kubernetes-hosted Herdr architecture

ADR-0002 stays **Proposed**. This draft changes no ADR, requirement or experiment status.

- **The continuity claims remain unproven until M4 and M5 pass live for both sandboxes.** ADR-0002's "Several sandboxes under one Herdr" row stays **HYP/FUT**. No evidence here contradicts decision 3 (Herdr as disposable client).
- **Supported at run scope (P stays P):** decisions 1 and 3 hold operationally for creation and attach of two sandboxes; `hn-attach` as the sole attach primitive (decision 7) worked unchanged; per-sandbox PVC default (decision 5) was used and cleaned up (PVCs gone at 1210-1920 cleanup).
- **New operational facts for the ADR (INF from live failures):** sandbox names are constrained twice (gateway limit 19; `hn-attach` pattern); Herdr's `session.json` uses a default workspace plus the named one; R1 evidence delivery by `openshell logs` may be late (HYP).
- **Revisit triggers (ADR-0002) not yet met:** no repeat run contradicts continuity; R1 and M6 are not yet failed by a security finding (the FAIL is a harness defect); no reattach interference observed (none tested).
- **Architecture doc.** The lifecycle-separation paragraph in `docs/architecture.md` is stale relative to EXP-008; do not update it on this evidence. REQ-004, REQ-009, REQ-011, REQ-014 statuses unchanged.
- **Risks to keep:** small samples, a single gateway, harness drift against real components (three defects), credential carry-over exposure window, `role user` breadth (REQ-014).

## 10. Recommended MVP roadmap (proposal; owner decides)

1. Fix FIND-111 offline with a stub that models the real `session.json` (default workspace plus named workspace) and a fixture captured from a sanitized real session; review; merge.
2. Run one more E2 RUN with `carry_from` and the same bounds. Goal: reach D-T4a, D-T5b, D-T4b and t8 for both sandboxes. A fifth STOP on another stub-fidelity defect is plausible (HYP); budget owner attention accordingly.
3. If M4/M5 pass for two sandboxes: owner decides on accepting ADR-0002 for the agent path. REQ-004's amendment for agents is a separate owner question.
4. If they fail: record the failure as a valid result and revisit ADR-0002 per its Revisit list.
5. After the experiment: owner closes the carry-over chain (provider, profile, app password, Console key, memberships, saved Secret) and a final `matches-pre` is recorded.
6. Deferred, unchanged: external per-repository PVCs (REQ-010, needs `allow_driver_config`), thin Herdr plugin, attach-only broker (REQ-014; first an offline source study, HYP-8), reconciler, hibernation (EXP-007).

## 11. Remaining work

| Item | Tracked in |
|---|---|
| EXP-009 live tracker; next RUN authorization and report | [#70](https://github.com/jlaska/herdrnetes/issues/70) |
| FIND-110 live verification at t8 and the report line (acceptance criteria 1 to 3) | [#93](https://github.com/jlaska/herdrnetes/issues/93) |
| E1 harness issue (open) | [#79](https://github.com/jlaska/herdrnetes/issues/79) |
| ADR-0002 convergence and acceptance decision | [#74](https://github.com/jlaska/herdrnetes/issues/74) |
| D2 closeout and owner checklist (item 4 PARTIAL) | [#72](https://github.com/jlaska/herdrnetes/issues/72) |
| Parent experiment (not closable; needs live validation) | [#39](https://github.com/jlaska/herdrnetes/issues/39) |
| Design, workspace and Herdr research (open) | [#73](https://github.com/jlaska/herdrnetes/issues/73), [#75](https://github.com/jlaska/herdrnetes/issues/75), [#77](https://github.com/jlaska/herdrnetes/issues/77) |
| Agent hardware-key exposure follow-up | [#29](https://github.com/jlaska/herdrnetes/issues/29) |
| Not-reached and zero-spend owner confirmation; CLI binary check; D1 canary | #90, #91, #92 (closed) |
| NEW ISSUE NEEDED: EXP-009 FIND-111: cross-wiring and `resume_argv_check` read all Herdr workspaces; stub models the real `session.json` | not yet filed |
| NEW ISSUE NEEDED: EXP-009 harness: stub-fidelity review against live evidence (names, workspaces, log timing) before the next RUN | not yet filed |
| NEW ISSUE NEEDED: EXP-009 carry-over chain closeout: delete provider and profile, revoke app password and Console key, remove memberships, shred saved Secret, record owner confirmation and Console spend | not yet filed (owner-only steps; could be a #70 checklist) |
| NEW ISSUE NEEDED: EXP-009 E2 next RUN: owner authorization and run record after FIND-111 | not yet filed (may remain on #70) |

## 12. Open questions for the owner

1. Is the 1210-1920 result post to be approved as written (verdicts quoted in 3.4)?
2. Should FIND-105 to FIND-111 be recorded as findings in the FIND register, and is the "harness defect" classification of FIND-111 accepted?
3. Is a further carry-over RUN acceptable under the same credential exposure (key, app password, provider), or should the chain be closed first?
4. Should the Console spend readings for 1208-2000, 1209-1300 and 1210-1920 be recorded before the next RUN?
