# EXP-009 final report: two OpenShell sandboxes under one disposable Herdr

**Status note (2026-12-12):** accepted by the owner; ADR-0002 accepted as target MVP architecture in the PR that records this note; statements below about ADR-0002 being Proposed are historical.

**Status: agent-generated (Claude Code), 2026-12-12; for owner acceptance. Not accepted. Grants nothing.** It authorizes no live run, credential action,
spend, merge or ADR change. The live phase is complete (seven E2 RUNs; no further RUN is planned or authorized). Original verdicts below are quoted as recorded
and are never upgraded. The result posts for all seven RUNs are owner-approved comments on [#70](https://github.com/jlaska/herdrnetes/issues/70).
No RUN produced an overall PASS.

Sources: [design](../../../docs/experiments/09-multi-sandbox.md), [ADR-0002](../../../docs/decisions/ADR-0002-openshell-owned-execution.md) (Proposed),
[E1 README](../e1/README.md), [impl-e1](../e1/reports/impl-e1.md), [e2-readiness](../e1/reports/e2-readiness.md), [e2-authorization](../e1/reports/e2-authorization.md),
research ([storage](../research/workspace-storage.md), [Herdr](../research/herdr-integration.md)), and [#70](https://github.com/jlaska/herdrnetes/issues/70)
(authorizations and owner-approved result posts), [#72](https://github.com/jlaska/herdrnetes/issues/72), [#79](https://github.com/jlaska/herdrnetes/issues/79),
[#93](https://github.com/jlaska/herdrnetes/issues/93), [#98](https://github.com/jlaska/herdrnetes/issues/98), PRs #80 to #104.
Labels as ADR-0002: **DEM** demonstrated (scope stated), **SRC** source-read, **INF** inference, **HYP** hypothesis, **P** proposal.
Verdict words as the harness: PASS, FAIL, UNVERIFIED, INCOMPLETE, NOT-DEMONSTRATED, PENDING-OWNER.

## 0. Summary

- **Seven live RUNs; six STOPped: 1208-1500, then five of the six RUNs that used the one provider created at 1208-2000 (1208-2000 to 1211-1647). 1211-1854 completed every live step. None is an overall PASS.**
  Each STOP is classified in section 3 (harness defect, environment race or credential lifecycle; none is a product defect on the evidence).
- **The last RUN, 1211-1854, ran every live step with no STOP.** Harness overall FAIL (the label `stopped: wall-clock-over-21600s` is FIND-115, a reporting defect; no STOP fired;
  the verdict would be FAIL anyway because restoration is FAIL). Continuity NOT-DEMONSTRATED, security PASS, restoration FAIL (original NOT-CLEAN; final-2 `matches-pre`).
- **Demonstrated (DEM, one RUN, not a rate):** two concurrent sandboxes (a model-backed agent and a counter) were auto-reattached by one Herdr, with no cross-wiring and no identity change,
  after a graceful restart, a 0.9.4 to 0.9.5 upgrade and a forced pod deletion. Input was usable after the restart and the upgrade. Every measured security gate passed.
- **Not demonstrated:** M3 continuity across the outage, a clean original restoration under carry-over, rollback, more than two sandboxes, per-repository PVCs (EXP-009-W1),
  other workspaces, and any reliability rate.
- ADR-0002 stays **Proposed**. Section 9 is evidence for the owner's decision, not acceptance. ADR-0001's trusted MVP is not superseded.

## 1. Scope and hypothesis

- **Hypothesis (HYP).** One disposable Herdr (0.9.4, then 0.9.5) reattaches two independent OpenShell sandboxes after Herdr restart, upgrade and
  forced deletion, each pane to its own sandbox, with no cross-wiring; and the deferred D2 security boundary (R1, M6) holds per sandbox.
- **Sandboxes.** `exp008d-<RUN>-a` (model-backed Claude Code agent, one provider, expected key form `placeholder`) and `exp008d-<RUN>-c`
  (provider-less counter, `absent`), workspace `exp008d`, Kata, default per-sandbox PVCs. Nothing else (no `allow_driver_config`, no
  repository hydration, no plugin, no N>2, no rollback).
- **Events (design 3.2).** D-T4a restart on H_A, D-T5b upgrade H_A to H_B, D-T4b forced deletion on H_B. M4 and M5 gate at D-T4a and D-T5b for both sandboxes.
- **Bounds.** $2 budget, harness STOP $1.60, Console cap $5; any CLI timeout or STOP ends the RUN, then only cleanup, owner deletion, final, report.
- **Result.** Seven live RUNs. Six STOPped: at create-b (1208-1500), attach (1208-2000, 1211-1647), r1pre (1209-1300), the t4a pre-event check (1210-1920) and create-a (1211-0809). 1211-1854 ran all three events (section 3.7).

## 2. What was built offline

All merged to main on the owner's instruction (agent-generated PRs; owner reviews and squash-merges). Harness at the last RUN: `b6cc1d1` (`d2feff0` for `final` and `report`).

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
| #99 | FIND-111: registrations and `resume_argv_check` read all Herdr workspaces; stub models the real `session.json`; post-event bounded re-read | `065950a` |
| #101 | FIND-112: bounded re-scan when the sole defect is unreadable processes | `b6cc1d1` |
| #104 | FIND-114: final accounting normalizes the live profile listing | `d2feff0` |

- **Offline evidence at `b6cc1d1` (B6 at 1211-1854, agent-run).** E1 1523/0/0, pre-check 122/0/0, D2 685/0/0, D1 1740/0/2 (2 opt-in skips), scan 80/0/0,
  counter-image 49/0/0 and 130/0/0. B8 isolated dry run rc 0, nothing executed, 340 lines, golden except 4 site and digest lines (FIND-106 procedure).
- **Reviews.** Independent agent reviews at several rounds found no blocker (see impl-e1). Owner review is separate.
- **Not built:** per-repository PVCs, plugin, broker, S-B nonce-file continuity check (design 3.4, optional).
- **Limit of offline stubs.** The stubs missed four real constraints (three caused STOPs; FIND-114 affected the final accounting): gateway name length (FIND-107), `hn-attach` name rule (FIND-109),
  Herdr's real `session.json` workspace layout (FIND-111) and the live profile listing format (FIND-114).

## 3. Live RUN ledger

Common: workspace `exp008d`; names `exp008d-<RUN>-{a,c}` from 1209-1300 (`exp009e-` at 1208-1500, `e9-` at 1208-2000); counter digest `1887e03a…a57c`;
agent image `b70f90a6…4ff18`; H_A `10f5f46b…0e51`, H_B `86a908aa…85a6`. Authorization comments are on #70. Carry-over: from 1208-2000 on, the provider, profile, Console key and
memberships were carried (`carry_from=1208-2000`) by owner decision after every STOP.

| | 1208-1500 | 1208-2000 | 1209-1300 | 1210-1920 | 1211-0809 | 1211-1647 | 1211-1854 |
|---|---|---|---|---|---|---|---|
| Authorization (#70 comment) | 7521787958 | 7534796896 | 7563451932 | 7605766194 | 7621582891 | 7635958064 | 7639302981 |
| Harness commit | `901a3b4` | `0fcc930` | `3e34ed9` | `1476bee` | `065950a` | `b6cc1d1` | `b6cc1d1` (final-2, report: `d2feff0`) |
| Provider | created by owner | created by owner | carried | carried | carried | carried | carried |
| Steps reached | pre, apply, net dns, idp, net verify, herdr, scan0, create-b | plus create-b, create-a, attach | plus attach pass, r1pre | plus attach pass, r1pre pass, t4a-pre | pre to scan0, create-b, create-a | pre to scan0, create-b, create-a, attach | all live steps, three events, t8, cleanup, owner closeout, final-2 |
| STOP point | create-b | attach | r1pre (counter) | t4a, pre-event cross-wiring check | create-a (S1a-agent scan) | attach | none |
| Cause | gateway name limit (25 > 19), FIND-107 | `hn-attach: invalid sandbox name`, FIND-109 | counter R1 UNVERIFIED, `fail:policy-denial-record-<dest>-count-0`, FIND-110 | `SECURITY: D-T4a-pre: fail:crosswire-registrations-0`, FIND-111 | in-pod scan raced a transient `runc` init process, FIND-112 | carried app password expired, `auth_failed`, FIND-113 | not applicable (label `stopped: wall-clock-over-21600s` is FIND-115) |
| Class | harness defect | harness defect | undetermined (harness read once; HYP log lag) | harness defect | harness or environment race | operational (credential lifecycle) | none |
| Continuity | INCOMPLETE | INCOMPLETE | INCOMPLETE | INCOMPLETE | INCOMPLETE | INCOMPLETE | NOT-DEMONSTRATED |
| Security | INCOMPLETE | INCOMPLETE | INCOMPLETE | FAIL (`fail:crosswire-registrations-0`) | UNVERIFIED (S1a-agent incomplete) | INCOMPLETE | PASS |
| Restoration (original, sealed) | FAIL (NOT-CLEAN; final `matches-pre`, separate) | FAIL (NOT-CLEAN) | FAIL | FAIL | FAIL | FAIL | FAIL (NOT-CLEAN; final-2 `matches-pre`, separate) |
| Overall | FAIL (stopped) | FAIL (stopped) | FAIL (stopped) | FAIL (stopped) | FAIL (stopped) | FAIL (stopped) | FAIL (label per FIND-115) |
| Harness model-use estimate | none | none | USD 0.0008 | USD 0.001264 | none | none | USD 0.0066 (56 messages) |
| Console spend | USD 0.00 (own key; owner-approved post) | covered by the carried-key total below | same | same | same | same | USD 0.15 for the carried key across all six carried RUNs (upper bound for any one) |
| Owner-approved result post | 7529363682 | 7563483751 | 7571435780 | 7621501852 | 7635945772 | 7639282175 | 7652416412 |

Details for the original per-step security and restoration wording of 1208-1500 to 1209-1300 are in 3.1 to 3.3 (INCOMPLETE rows list which scans ran).
Estimates are the harness's; the Console is authoritative. The Console key was shared by the six carried RUNs and read once (section 7).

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
- Model use estimate USD 0.001264 (11 messages, reliable).
- After the STOP: owner decision (2026-12-10) to carry over again (provider, profile, credentials and the saved Secret file stay). `cleanup`: sandboxes, Herdr and namespace deleted, both sandbox PVCs gone.
  Sealed original `restoration=NOT-CLEAN` (inventory:pvs providers:UNEXPECTED profiles:UNEXPECTED; carried-as-pre; Herdr PV still reclaiming). final-1 NOT-CLEAN (PV still present); final-2 INCOMPLETE pending-owner-delete=providers,profiles, carried-present.
- Fix: FIND-111 (#96), PR #99; live-verified at 1211-1854.
- Recorded verdicts: continuity INCOMPLETE (no event ran); security FAIL (fail:crosswire-registrations-0; S2, r1-t8 and t8-items not run); restoration FAIL (original NOT-CLEAN); overall FAIL (stopped). Evidence scan clean.
- **The harness verdict stands.** The agent's reading of the evidence (exactly two registrations, distinct argv, each naming its own sandbox with its own GetSandbox baseline) is a post-hoc analysis of a check that did not look at the right workspace (INF). It is not a pass of the cross-wiring criterion.

### 3.5 RUN 1211-0809 (STOP at create-a, S1a-agent scan incomplete)

Authorized on #70 comment 7621582891; harness `065950a` (FIND-111 fix #99 merged); `carry_from=1208-2000`.

- Preconditions as before: B6 all expected (E1 1426/0/0), B8 isolated dry run rc 0, `pre` clean baseline, `net dns` same 2-address set (applied under the owner's delegation), `herdr` Ready, `scan0` clean. `create-b`: counter Kata pass, S1a clean.
- `create-a`: agent created, then **STOP** `scan S1a-agent: incomplete or ambiguous (isolation unmeasured, not clean)`, before the agent's Kata result was recorded.
- Cause (FIND-112, #100; harness or environment race, not a product defect): the in-pod scan read 6 processes, 0 hits, every file check `0 ok`, `scan_complete 1`, but one process (`runc:[2:INIT]`, environ) was unreadable. The gate failed closed as designed.
  Hypothesis (HYP, not proven): the Herdr pod's exec probe was starting while the scan ran. Fix #101 (bounded re-scan), offline only.
- After the STOP: carry over (owner decision, 2026-12-11). `cleanup` complete; sealed original `restoration=NOT-CLEAN`; final-1 `INCOMPLETE pending-owner-delete=providers,profiles` (PV gone).
- Verdicts: continuity INCOMPLETE; security UNVERIFIED (S0 and S1a-counter clean; counter Kata pass; the rest not run); restoration FAIL (original); overall FAIL (stopped). No model call.
- FIND-111's fix was not exercised (the RUN never reached `attach` or `t4a`).

### 3.6 RUN 1211-1647 (STOP at attach, gateway login failed)

Authorized on #70 comment 7635958064; harness `b6cc1d1` (FIND-112 fix #101 merged); `carry_from=1208-2000`.

- Preconditions as before (E1 1523/0/0). Both sandboxes created; Kata pass and S1a clean for both on the first scan (`scan_reads=1`: the FIND-112 re-scan was not needed).
  The agent's first `net dns` call passed the step as one quoted argument and the harness rejected it as an unknown step; nothing ran, nothing was recorded, nothing STOPped.
- `attach`: **STOP** `pane never became input-ready (timeout after 300 s, basis=not-connected)`. The agent pane showed `result=auth_failed rc=13`: the OIDC client-credentials token could not be fetched with the Herdr Secret's credential, although `net verify` had just passed.
- Cause (FIND-113, #102; operational, credential lifetime; not a harness or product defect): the carried app password, issued for 1208-2000, had expired. Owner-confirmed 2026-12-11. The same Secret file had worked at 1210-1920.
- After the STOP: owner decision to issue a new app password (and a new saved Secret file) and run once more; provider, profile, Console key and memberships stay carried. `cleanup` complete; sealed original `restoration=NOT-CLEAN`; final-1 INCOMPLETE pending the carried provider's deletion.
- Verdicts: continuity INCOMPLETE; security INCOMPLETE (S0, S1a clean; Kata pass; S1b, R1, S2, t8 not run); restoration FAIL (original); overall FAIL (stopped). No model call.

### 3.7 RUN 1211-1854 (all live steps completed; harness overall FAIL)

Authorized on #70 comment 7639302981; harness `b6cc1d1` for live steps; `final` (final-2) and `report` at `d2feff0` (FIND-114 fix #104, owner decision); `carry_from=1208-2000`; new owner-provisioned Herdr service-account app password.

- Pre-event: B6 all expected (E1 1523/0/0, pre-check 122/0/0, D2 685/0/0, D1 1740/0/2, scan 80/0/0, counter-image 49/0/0 and 130/0/0); B8 dry run rc 0, 340 lines; `pre` clean baseline; `net dns` same 2-address set; `scan0` clean.
  Counter and agent created (Kata gate pass, S1a clean on first read). `attach` pass: each sandbox connected only in its own pane, `crosswire=ok`, S1b clean. The new app password resolved FIND-113. `r1pre` pass for both (`log_reads=1` each).
- Events (per sandbox; aggregates never hide an individual result):

| Event | Agent | Counter | Herdr unavailable | Aggregate |
|---|---|---|---|---|
| D-T4a graceful restart (H_A) | M4 PASS, M5 PASS; M3 NOT-DEMONSTRATED-WINDOW-LIMITED | M4 PASS, M5 PASS; counter progress NOT-DEMONSTRATED-WINDOW-LIMITED | about 2.2 s | NOT-DEMONSTRATED-WINDOW-LIMITED |
| D-T5b upgrade H_A to H_B (0.9.4 to 0.9.5) | PASS, M4 PASS, M5 PASS, progress ok | PASS, M4 PASS, M5 PASS, progress ok | about 12.0 s | PASS |
| D-T4b forced deletion (H_B) | PASS; M4 recorded `reattach=auto, lease=acquired`; M5 not run (by design) | the same | about 1.7 s | PASS |

  Identity `same` and class `Fully restored` for both sandboxes at every event. At D-T4a the outage window (about 2.4 s) was shorter than the 3 s gate window, so M3 was not measurable: not demonstrated, which differs from failed.
  FIND-111 (#96, #99) verified live: pre- and post-event cross-wiring checks read the registrations from the right workspace; `registrations=ok` and `crosswire=ok` at every event.
- `t8`: items ii, ii-b, iii (agent; not applicable to the counter) and v passed for both; R1 passed for both, egress `blocked`, `crosswire=ok`, S2 clean on the first read (0 unreadable).
  FIND-110 re-read used live for the first time: the agent's t8 denial record was absent on the first read and present on the second (`log_reads=2`, about 2.3 s); the counter's was present on the first. This is one observation consistent with the log-lag hypothesis (#93), not a rate and not a proof.
  FIND-112's bounded re-scan was not exercised (every scan clean on its first read).
- Cleanup: sandboxes, Herdr and the run namespace deleted; both sandbox PVCs gone. Sealed original `restoration=NOT-CLEAN` (carried provider and profile present by decision; Herdr's PV still reclaiming).
- Owner B25: carried provider and profile deleted, both absent in `list`. `final`: final-1 (`b6cc1d1`) NOT-CLEAN with `profiles:UNEXPECTED`, a harness defect (FIND-114, #103: the live `profile list` prints a header row when non-empty and `No profiles found.` when empty; the stub always printed a header); fixed offline in #104; the approval record's `revision` alone was updated.
  final-2 (`d2feff0`): **`restoration=matches-pre`** with provider and profile `carried-deleted`. The original verdict and final-1 are unchanged.
- D-T8 (vii) gateway audit (owner read the gateway; the agent tallied counts only, method B): gateway unchanged (generation 15 throughout, restart count 0, pod started before the RUN, window complete). 50 OCSF lines; 6 sandbox-side `sandbox_jwt` lines excluded.
  Operator identity 13 lines (`CreateSandbox` 2, `DeleteSandbox` 2, `ExecSandbox` 4, `DeleteProvider` 1, `DeleteProviderProfile` 1, `ListProviders` 1, `ListSandboxes` 2). Herdr identity 31 lines (`CreateSshSession` 8, `ForwardTcp` 16, `GetSandbox` 7; no create or delete).
  Every mutating operation belongs to the operator principal; no third principal. The owner confirmed the counts and the principal mapping (the mapping is inferred from behaviour). Read methods are not audited per call.
- Owner B27: app password and Console key revoked, `exp008d` memberships removed, operator CLI logged out (verified: the isolated CLI now requires login), saved Secret file removed. Owner B28: `owner-confirmation-e1` valid for 1211-1854, no outstanding items.
- Evidence scan clean.
- Verdicts (`report` at `d2feff0`): continuity **NOT-DEMONSTRATED**; security **PASS**; restoration **FAIL** (original NOT-CLEAN sealed, never reclassified; final-2 matches-pre); overall **FAIL**. The harness prints `FAIL (stopped: wall-clock-over-21600s)`:
  no STOP fired (no marker, no refusal) and the live steps ended 1 h 42 min after `t_start`, inside OD-7's 6 h; the report evaluates elapsed time at report time, which includes the owner closeout (FIND-115, #105; reporting defect, verdict unchanged).
- Final-accounting scope for earlier carried RUNs (owner decision): `final` was not re-run for them. The deletion of their carried objects is evidenced by 1211-1854's final-2; their original verdicts and final-1 records are unchanged.

## 4. Measurement disposition

Status words: DEMONSTRATED at run scope (observed in a stated RUN, n=1), NOT DEMONSTRATED, NOT REACHED (no RUN got there), UNVERIFIED. "Gating" is per the design (section 4 rows E-1 to E-12).
"Best RUN" is 1211-1854 unless stated.

| Measurement | Gating or recorded | Best evidence | Status | Limitations |
|---|---|---|---|---|
| M1 identity at create/attach baseline, per sandbox | gating (E-1) | 1209-1300, 1210-1920, 1211-1854: identity same, baseline captured for both | DEMONSTRATED at run scope | n=1 per RUN |
| M1 identity across D-T4a, D-T5b, D-T4b | gating (E-1) | 1211-1854: identity `same`, `Fully restored`, both sandboxes, all three events | DEMONSTRATED at run scope | One RUN, two sandboxes |
| M2 agent conversation identity | gating (E-2) | not itemized in the posted result | UNVERIFIED in this report (see section 13) | Counter has no conversation |
| M3 progress while Herdr absent, D-T4a | window-limited (E-5) | 1211-1854: outage about 2.4 s shorter than the 3 s gate window, both sandboxes | NOT-DEMONSTRATED (window-limited; not a failure) | Needs a longer outage window or a different gate |
| M3 progress while Herdr absent, D-T5b | window-limited (E-5) | 1211-1854: about 12.0 s outage; agent and counter progress ok | DEMONSTRATED at run scope | n=1 |
| M3 at D-T4b | recorded | 1211-1854: event PASS (outage about 1.7 s) | PASS as posted; per-measure detail not itemized | |
| M4 automatic reattachment at D-T4a (each sandbox) | gating (E-3) | 1211-1854: PASS agent, PASS counter | DEMONSTRATED at run scope | n=1; no rate |
| M4 at D-T5b (H_A to H_B) | gating | 1211-1854: PASS both | DEMONSTRATED at run scope | n=1 |
| M4 at D-T4b (forced) | recorded | 1211-1854: `reattach=auto, lease=acquired`, both | DEMONSTRATED at run scope (recorded) | n=1 |
| M5 usable input at D-T4a and D-T5b | gating (E-4) | 1211-1854: PASS both sandboxes, both events | DEMONSTRATED at run scope | M5 is not run at D-T4b by design |
| Pre-attach baseline token delivery, per pane | gating baseline | 1209-1300, 1210-1920, 1211-1854 | DEMONSTRATED at run scope | |
| Cross-wiring at attach (`hn-attach` log binding, argv, identity) | gating (E-6) | `crosswire=ok` at 1209-1300, 1210-1920, 1211-1854 | DEMONSTRATED at run scope | |
| Cross-wiring pre/post-event checks (registrations) | gating (E-6) | 1210-1920: FAIL (FIND-111 harness defect). 1211-1854: `registrations=ok`, `crosswire=ok` at every event | DEMONSTRATED at run scope (1211-1854); 1210-1920 FAIL preserved | FIND-111 fixed and live-verified |
| Input ownership (token to one pane never reaches the other) | gating (E-6) | 1211-1854: no cross-wiring at any event | DEMONSTRATED at run scope | Agent-to-counter direction is weak via the counter log (design 2.1) |
| Lease state, sidebar, CreateSshSession counts, PVC naming (E-7, E-11) | recorded | 1211-1854: lease `acquired` at D-T4b; `CreateSshSession` 8 (OBS, private evidence, counts only: by timestamp in the private audit log, attach plus three events, one per sandbox each) | partly recorded; sidebar and PVC naming not itemized in the posted result | |
| R1 at r1pre, agent | gating (E-9) | pass at 1209-1300, 1210-1920, 1211-1854 | DEMONSTRATED at run scope | Pid `(0)` attribution residual risk accepted for EXP-009 only |
| R1 at r1pre, counter | gating (E-9) | 1209-1300 UNVERIFIED (preserved); pass at 1210-1920, 1211-1854 | DEMONSTRATED at run scope; 1209-1300 UNVERIFIED preserved | Sandbox-bound logs read returning only that sandbox's records is still INF |
| R1 at t8, per sandbox; live key-form items ii, ii-b, iii, v | gating (E-9) | 1211-1854: pass both; egress `blocked` | DEMONSTRATED at run scope | |
| D-T8 items (i), (iv), (vi) | gating | not itemized in the posted result | UNVERIFIED in this report (section 13) | |
| D-T8 (vii) gateway audit | gating | 1211-1854: operator identity 13 lines, Herdr identity 31 lines (`CreateSshSession` 8, `ForwardTcp` 16, `GetSandbox` 7; no create or delete), no third principal; gateway unchanged | DEMONSTRATED at run scope | Owner read the gateway; agent tally of counts only; principal mapping inferred; read methods not audited per call |
| FIND-110 re-read exercised | recorded | 1211-1854 t8: agent `log_reads=2` (about 2.3 s), counter `log_reads=1` | DEMONSTRATED (code path used live once) | One observation consistent with the lag HYP (#93); not a rate |
| FIND-112 re-scan exercised | recorded | every scan clean on first read at 1211-1647 and 1211-1854 | NOT DEMONSTRATED (code path not exercised live) | |
| Scan S0 | gating (M6) | clean in all seven RUNs where reached | DEMONSTRATED at run scope | Pattern scan only; opaque secrets not detected (ADR-0002) |
| Scan S1a (both sandboxes) | gating (M6) | clean 1208-2000, 1209-1300, 1210-1920, 1211-1647, 1211-1854; 1211-0809 agent incomplete (FIND-112) | DEMONSTRATED at run scope | as above |
| Scan S1b (both sandboxes) | gating (M6) | clean 1209-1300, 1210-1920, 1211-1854 | DEMONSTRATED at run scope | |
| Scan S2 (post-t8) | gating (M6) | 1211-1854: clean on first read, 0 unreadable | DEMONSTRATED at run scope | |
| M6 | gating | S0, S1a, S1b, S2 clean at 1211-1854; security PASS | DEMONSTRATED at run scope | |
| Kata gate, both sandboxes | gating (capacity) | pass in five RUNs with both sandboxes (1211-0809: counter only; its STOP came before the agent's Kata result) | DEMONSTRATED at run scope | Two Kata sandboxes plus Herdr ran together, including through all three events |
| Provider isolation (E-8): S-A placeholder only, S-B `absent`, model POSTs through proxy | gating | 1211-1854: security PASS; agent model use 56 messages (estimate) | DEMONSTRATED at run scope | Per-step detail as in the posted result |
| Model use and spend within $1.60 / $5 | gating (E-10) | Harness estimates about USD 0.0087 summed; Console USD 0.15 for the shared key across six RUNs | DEMONSTRATED within limits (Console figure owner-recorded as an upper bound for any one RUN) | ~20x unexplained gap between estimates and Console (not a gate) |
| Restoration, original write-once verdict | gating (E-10) | NOT-CLEAN in all seven RUNs | recorded FAIL, preserved | Structural under carry-over (section 7) |
| Final accounting (`matches-pre`) | gating (E-10) | 1208-1500 final `matches-pre` (separate); 1211-1854 final-2 `matches-pre` after FIND-114 | DEMONSTRATED for 1208-1500 and 1211-1854; not re-run for the other carried RUNs by owner decision | Recorded separately from the original FAIL |
| Cleanup (sandboxes, PVCs, namespace) | gating | both sandbox PVCs confirmed gone at 1210-1920 and 1211-1854; for the other RUNs, sandboxes, Herdr and the namespace were deleted and sandbox PVCs were not itemized in the posts | DEMONSTRATED at run scope | Herdr PV reclaim lag recorded, not a failure by itself |
| Owner confirmations | gating for overall | 1208-1500 has its own confirmation record with items outstanding (per its post 7529363682). The six carried RUNs share the single 1211-1854 record by owner decision (#98): `spend_confirmed_usd=0.15`, valid, no outstanding items | DEMONSTRATED (single record) | |
| Name constraints (gateway 19 characters; `hn-attach` pattern) | gating | accepted at 1209-1300, 1210-1920, 1211-0809, 1211-1647, 1211-1854 | DEMONSTRATED at run scope | |
| Rollback event | not in design scope | none | NOT DEMONSTRATED | |
| More than two sandboxes; per-repo PVCs (EXP-009-W1); other workspaces | out of scope | none | NOT DEMONSTRATED | |

## 5. Findings

All are **proposed** until the owner records them in the FIND register. None is an OpenShell or Herdr product defect on the evidence (FIND-110's cause is undetermined; FIND-113 is a credential-lifecycle defect).

| FIND | Issue / PR | Cause | Defect class | Status |
|---|---|---|---|---|
| FIND-105 | PRs #82, #83 | Validator E8 flagged Docker's per-container `/etc/mtab` on the pulled digest | Validator (counter-image tooling) | Fixed; offline/CI only (revalidation run 47888419080 37/0/0). Run 47838397641 DO NOT PIN stands |
| FIND-106 | PR #85 | B8 dry run shares the live evidence tree with `pre`; `once()` marks `done-<step>` in every mode | Runbook | Fixed (isolated B8 procedure); used at B8 in all seven RUNs; the unsafe form was never run |
| FIND-107 | PR #86 | Sandbox names 25 and 23 characters; gateway limit 19 | Harness (stub did not model it) | Fixed; live-verified (14- and 19-character names accepted) |
| FIND-108 | PR #86 | Cleanup read of a never-written file printed a shell error | Harness | Fixed; not separately verified live |
| FIND-109 | PR #87 | `hn-attach` accepts only `exp008d-` + `[a-z0-9-]{1,40}`; `e9-` refused | Harness (design assumption) | Fixed; live-verified (attach pass in three RUNs (1209-1300, 1210-1920, 1211-1854)) |
| FIND-110 | #93, PR #89 | Single logs read lacked the counter's denial records at 1209-1300 | Undetermined; HYP supervisor log lag | Fixed offline; first live use at 1211-1854 t8 (`log_reads=2`), consistent with the HYP; #93 open |
| FIND-111 | #96, PR #99 | Cross-wiring and `resume_argv_check` read `.workspaces[0]`; real `session.json` has a default and a named workspace | Harness (stub modelled one workspace) | Fixed; **live-verified** at 1211-1854 (all events) |
| FIND-112 | #100, PR #101 | In-pod scan raced a transient `runc` init process (unreadable environ) | Harness or environment race (HYP on cause) | Fixed offline (bounded re-scan); **not exercised live**. Issue #100 closed |
| FIND-113 | #102 | Carried app password (issued for 1208-2000) expired; `auth_failed` at attach | Operational: credential lifecycle | Resolved operationally (new password; resolved live at 1211-1854). Proposed process rule on expiry still **open for the owner**; #102 open |
| FIND-114 | #103, PR #104 | Final accounting misread the live profile listing (header row vs `No profiles found.`) | Harness (stub always printed a header) | Fixed; **live-verified** by 1211-1854 final-2 `matches-pre` |
| FIND-115 | #105 | Report evaluates OD-7 wall clock at report time, labelling a completed RUN `stopped: wall-clock-over-21600s` | Harness (reporting) | **Open**; fix not started; verdict unchanged |

**STOP classification.** 1208-1500 harness (FIND-107); 1208-2000 harness (FIND-109); 1209-1300 undetermined, harness read once (FIND-110); 1210-1920 harness (FIND-111);
1211-0809 harness or environment race (FIND-112); 1211-1647 operational credential lifecycle (FIND-113). Three STOPs were stub-fidelity defects (names, `hn-attach` rule, `session.json` layout), and FIND-114 (live profile listing at final) was a fourth stub-fidelity defect that affected the final accounting; stub fidelity is the main lesson.

## 6. Multi-sandbox continuity and cross-wiring

- **Shown (DEM, one RUN, 1211-1854):** two concurrent Kata sandboxes (agent with provider, counter without) under one Herdr were reattached automatically (M4) after a graceful restart (about 2.2 s Herdr unavailable), a 0.9.4 to 0.9.5 upgrade (about 12.0 s) and a forced pod deletion (about 1.7 s).
  Each pane reconnected to its own sandbox with identity `same` and no cross-wiring (`crosswire=ok`, `registrations=ok` at every event). Input was usable after the restart and the upgrade (M5). Progress through the 12 s upgrade outage was observed for both (M3 at D-T5b).
- **Not shown:** M3 across the restart (outage shorter than the gate window), reliability (n=1), rollback, N>2, per-repo PVCs, other workspaces.
- **Single-sandbox precedent:** D1 and D2 (n=1 each) showed continuity and automatic reattach (ADR-0002). 1211-1854 extends this to two sandboxes at n=1; it is not a rate.
- **Earlier cross-wiring FAIL (1210-1920)** was the FIND-111 harness defect and is preserved as recorded.

## 7. Security, credentials, restoration, spend

**Security, per RUN (original verdicts).** 1208-1500 INCOMPLETE (S0 clean); 1208-2000 INCOMPLETE (S0, S1a, Kata pass both); 1209-1300 INCOMPLETE (R1-pre agent pass, counter UNVERIFIED); 1210-1920 FAIL (FIND-111 harness defect; S0, S1a, S1b clean; R1-pre pass both);
1211-0809 UNVERIFIED (S1a-agent incomplete, FIND-112); 1211-1647 INCOMPLETE (S0, S1a clean; attach failed on credential expiry); **1211-1854 PASS** (S0, S1a, S1b, S2 clean; R1 pass at r1pre and t8 for both; D-T8 items ii, ii-b, iii, v pass; gateway audit as in 3.7).
No secret or key shape was found by any scan.

**Credential disposition (carry chain, #98, closed with this report).**

| Item | State |
|---|---|
| Provider `exp008d-1208-2000-anthropic` and profile `claude-code-exp008c` | deleted by the owner at 1211-1854 B25; absent in `list`; final-2 `carried-deleted` |
| Herdr service-account app password (the second one, issued after FIND-113) and the Console key | revoked (B27) |
| `exp008d` memberships (service account and operator) | removed (B27) |
| Operator CLI session | logged out; isolated CLI verified to require login (B27) |
| Saved Herdr credential Secret file | removed (B27) |
| Agent handling | the agent never read or handled a credential value |

Carry-over extended the exposure window of one key, one app password and one provider over six RUNs, and it reduced owner credential steps. FIND-113 is the observed cost: the app password (maximum 7-day expiry under d1-setup) expired between RUNs.
The earlier app password (issued for 1208-2000) and the earlier saved Secret copy were replaced and shredded before 1211-1854 (owner, 2026-12-11).
Proposed rule (P, open for the owner, #102): record the expiry of every carried credential in each authorization and authorize no RUN within 24 h of it.

**Restoration.** All seven sealed original verdicts are NOT-CLEAN and are preserved. Under carry-over this is structural, not a harness error: the pre-run baseline is restored only after the cleanup step, and at cleanup time the carried provider and profile are, by design, still present,
so the original verdict can never be `matches-pre`. In addition, Herdr's PV was still being reclaimed at cleanup time in several RUNs (reclaim lag). A clean original restoration would therefore need either no carry-over or a verdict design that waits for PV reclaim and treats carried objects as expected (follow-up, section 11).
The separate final accounting is the meaningful check: 1208-1500 and 1211-1854 (final-2, after FIND-114) are `matches-pre`. By owner decision `final` was not re-run for the other carried RUNs; 1211-1854's final-2 evidences the deletion of the carried objects. Earlier final-1/final-2 records stay as recorded.

**Spend.** Harness estimates: 1209-1300 USD 0.0008; 1210-1920 USD 0.001264; 1211-1854 USD 0.0066; the other RUNs made no model call (sum about USD 0.0087; the posted 1211-1854 text says about $0.008).
By owner decision there is **one** confirmation record, for 1211-1854, `spend_confirmed_usd=0.15`: the Console total for the shared carried key across the six RUNs 1208-2000 to 1211-1854, an upper bound for any one RUN with no per-RUN split. 1208-1500 used its own key (USD 0.00 per its approved post).
This is under the $1.60 STOP and the $5 cap. **Observation (not a gate):** the Console figure is about 20 times the harness estimates; the gap is unexplained see section 11.

## 8. Demonstrated vs hypothetical

| Class | Statement |
|---|---|
| DEM (run scope, 1211-1854) | Two concurrent Kata sandboxes under one Herdr (agent with provider, counter without) auto-reattach (M4) after restart, 0.9.4 to 0.9.5 upgrade and forced pod deletion, with identity `same` and no cross-wiring |
| DEM | Input usable (M5) after restart and after upgrade, both sandboxes; progress ok through the 12 s upgrade outage (M3 at D-T5b) |
| DEM | R1 pass at r1pre and t8 per sandbox; S0, S1a, S1b, S2 clean; D-T8 (vii) audit: no mutating operation outside the operator principal, Herdr identity limited to `CreateSshSession`, `ForwardTcp`, `GetSandbox` |
| DEM | Name constraints known and met (gateway 19 characters; `hn-attach` pattern); FIND-111, FIND-114 fixes verified live |
| DEM (one observation) | Logs read needed a second read (`log_reads=2`) at t8 for the agent, consistent with the log-lag hypothesis |
| OBS | Six STOPs: five attributed to harness, environment or credential-lifecycle defects; one (1209-1300, FIND-110) undetermined; none attributable to a product defect on the evidence |
| NOT DEMONSTRATED | M3 across the D-T4a outage; a clean original restoration under carry-over; rollback; N>2; per-repo PVCs (W1); other workspaces; reliability rates |
| HYP | FIND-110 log-lag cause; that the sandbox-bound logs read contains only that sandbox's records (INF); FIND-112 exec-probe cause |
| HYP | Herdr reattaches several sandboxes without interference at larger N, other workspaces, other timing, or repeated runs |
| SRC (not run) | Default PVC is owned by the sandbox and deleted with it (#75); Herdr 0.9.5 has no sandbox-provider interface (#77) |
| UNEXPLAINED | About 20x gap between harness spend estimates and Console total for the carried key |

## 9. Implications for ADR-0002 and the Kubernetes-hosted Herdr architecture

**Evidence for the owner's decision, not acceptance.** ADR-0002 stays **Proposed**; this report changes no ADR status. ADR-0001's trusted MVP is not superseded. Statements below are labelled; none is a decision.

- **Supports (DEM, n=1):** ADR-0002 decision 3 (Herdr as a disposable client) and decision 7 (`hn-attach` as the sole attach primitive): with two sandboxes, one Herdr restart, upgrade and forced deletion left both OpenShell-owned sandboxes running and reattached automatically with no cross-wiring.
  The "Several sandboxes under one Herdr" row may move from HYP/FUT toward DEM at n=1 for N=2 and workspace `exp008d`; it remains unproven for larger N, other workspaces and rates.
- **Supports (DEM):** decision 1 (OpenShell owns execution) and decision 5 (per-sandbox PVC default): creation, attach, events and cleanup worked, and both sandbox PVCs were deleted with the sandboxes. The R1 and M6 security gates held per sandbox in the measured gates, with the accepted pid `(0)` attribution caveat.
- **Does not support or settle:** M3 continuity across the outage (not measurable at the graceful-restart window); the agent conversation-level continuity (M2) is not itemized here; per-repo PVCs and REQ-010 (needs `allow_driver_config`); REQ-014 least-privilege attach (observed Herdr identity calls were limited to attach traffic in one audit, but the identity still holds role `user`; no mechanism was tested).
- **New operational facts for the ADR (INF from live failures):** sandbox names are constrained twice; Herdr's `session.json` uses a default workspace plus the named one; R1 evidence delivery by `openshell logs` may lag (one consistent observation); a carried provider and credential lifecycle needs an explicit expiry rule; the stub-fidelity gap, not product behavior, caused three of six STOPs.
- **Design observation (carry-over and restoration).** A write-once original restoration verdict cannot be `matches-pre` under carry-over, because the baseline compares against objects deliberately left in place, and Herdr's PV may still be reclaiming at cleanup time. The experiment's restoration gate therefore needs redesign (or no carry-over) before it can be a PASS criterion.
- **Revisit triggers (ADR-0002):** none met by this evidence: no repeat run contradicted continuity, no security finding failed R1 or M6, and no reattach interference was observed (tested once, at N=2).
- **Open owner decisions that this report cannot make:** whether the single-RUN evidence is sufficient to accept ADR-0002 for the agent path; whether REQ-004 should be amended for agents; and whether more RUNs or a different gate are needed first.
- **Architecture and requirements docs:** observed-evidence notes only (see `docs/architecture.md`, `docs/requirements.md` and the EXP-009 design); no requirement is promoted and REQ-004 is unchanged.
- **Risks to keep:** small samples (n=1), single gateway, harness drift against real components, credential carry-over exposure, `role user` breadth (REQ-014).

## 10. Recommended MVP roadmap (proposal; owner decides)

1. Owner decides on ADR-0002 using section 9 (accept, hold, or require further evidence). Until then, ADR-0001's trusted MVP stands.
2. If more evidence is wanted before accepting: one repeat RUN at the final harness to measure M3 with a longer outage window (or an accepted different gate) and to gain a second sample; fix FIND-115 first so the label is correct.
3. Fix the restoration verdict design under carry-over (or run without carry-over) before any RUN whose restoration verdict must be PASS.
4. Adopt a credential-expiry rule (#102) before any further RUN that carries credentials.
5. Then, in order and each separately authorized: a rollback event; N>2; per-repo PVCs (EXP-009-W1, REQ-010, needs `allow_driver_config`); other workspaces.
6. Deferred, unchanged: thin Herdr plugin, attach-only broker (REQ-014; first an offline source study, HYP-8), reconciler, hibernation (EXP-007).

## 11. Remaining work

| Item | Tracked in |
|---|---|
| EXP-009 live tracker and final-report acceptance | [#70](https://github.com/jlaska/herdrnetes/issues/70) |
| FIND-110 live verification: first live re-read observed at 1211-1854 t8 (agent `log_reads=2`); owner decides whether #93's acceptance criteria are met | [#93](https://github.com/jlaska/herdrnetes/issues/93) |
| Credential-expiry process rule (proposed; owner decision) | [#102](https://github.com/jlaska/herdrnetes/issues/102) |
| FIND-115: report must not evaluate the OD-7 wall clock at report time; fix not started | [#105](https://github.com/jlaska/herdrnetes/issues/105) |
| Carry chain closeout (closed by 1211-1854 B25 to B28; closes with this report) | [#98](https://github.com/jlaska/herdrnetes/issues/98) |
| E1 harness issue | [#79](https://github.com/jlaska/herdrnetes/issues/79) |
| ADR-0002 convergence and acceptance decision | [#74](https://github.com/jlaska/herdrnetes/issues/74) |
| D2 closeout and owner checklist (item 4 PARTIAL) | [#72](https://github.com/jlaska/herdrnetes/issues/72) |
| Parent experiment (not closable; this report records one RUN of two-sandbox evidence, no overall PASS) | [#39](https://github.com/jlaska/herdrnetes/issues/39) |
| Design, workspace and Herdr research | [#73](https://github.com/jlaska/herdrnetes/issues/73), [#75](https://github.com/jlaska/herdrnetes/issues/75), [#77](https://github.com/jlaska/herdrnetes/issues/77) |
| Agent hardware-key exposure follow-up | [#29](https://github.com/jlaska/herdrnetes/issues/29) |
| Closed: FIND-111 #96/#99, FIND-112 #100/#101, FIND-114 #103/#104, owner confirmation and CLI check #90, #91, #92 | closed |
| TO BE FILED: M3 measurement with a longer outage window or a different gate (D-T4a window-limited) | not yet filed |
| TO BE FILED: restoration verdict design under carry-over and PV reclaim wait (original verdict structurally NOT-CLEAN) | not yet filed |
| TO BE FILED: spend estimate vs Console gap (about 20x; unexplained) | not yet filed |
| TO BE FILED: rollback event | not yet filed |
| TO BE FILED: more than two sandboxes | not yet filed |
| TO BE FILED: per-repo PVCs, EXP-009-W1 (REQ-010; `allow_driver_config`) | not yet filed |
| TO BE FILED: stub-fidelity review against live evidence (names, workspaces, log timing, live CLI listings) | not yet filed |

## 12. Open questions for the owner

1. Accept this report as the EXP-009 record (agent-generated; seven RUNs; no overall PASS)?
2. Record FIND-105 to FIND-115 in the FIND register with the classifications in section 5 (FIND-113 operational, not product)?
3. Is the single-RUN, N=2 evidence enough to move ADR-0002's "several sandboxes" row toward demonstrated, or is a repeat RUN wanted first? (ADR-0002 acceptance and any REQ-004 amendment remain yours.)
4. Adopt the credential-expiry rule (record expiry; no RUN within 24 h of it) from #102?
5. Should the restoration gate be redesigned (no carry-over, or wait for PV reclaim and treat carried objects as expected) before any further RUN?
6. Which follow-ups in section 11 should be filed, and in what order?

## 13. Facts not sourced in this report

Stated rather than guessed: M2 agent conversation identity, D-T8 items (i), (iv) and (vi), sidebar status and PVC naming (E-11), and per-RUN Console spend are not itemized in the posted results;
the sum of harness estimates (about USD 0.0087 from the listed values) differs slightly from the posted "about $0.008".
