# EXP-009 E2: proposed owner authorization and execution checklist (agent-generated; grants nothing)

> This document grants nothing. **Agent-written documents never authorize anything, and agents never merge PRs.** It is a proposal for
> the owner (#79; owner instruction of 2026-12-05). Live E2 is authorized only when the owner fills every placeholder in part A, removes its
> DRAFT line, posts the text on the E2 issue, and creates the approval record of step B5. Until then: no live run, no cluster mutation, no
> credential or provider operation and no model call. E2 is a measurement: FAIL or UNVERIFIED is a valid, reportable result.

## A. Authorization text (copy-paste; the owner fills in every `<...>` and then deletes the DRAFT line)

Placeholders to fill: `<RUN>` (MMDD-HHMM), `<COMMIT>` (40-hex, on main), `<COUNTER_DIGEST>` (the digest pinned in
`e1/k8s/sandbox-counter-e1.env` at `<COMMIT>`. As pinned by #80 it is `sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c`, from revalidation run 47888419080's REVALIDATED
line, never from publication run 47838397641, whose summary says DO NOT PIN). Delete the first line only when no `<...>` remains.

```
DRAFT - DO NOT POST WHILE ANY <...> REMAINS
EXP-009 E2 LIVE AUTHORIZATION (owner)

I authorize exactly one live EXP-009 E2 run, RUN=<RUN>, with the E1 harness at commit <COMMIT> (on main),
experiments/exp-009/e1/stagee1.sh --live, under $HX/owner-approval-e1 (header E1-approved-by-owner, 32 keys, as the harness checks).

Scope: the steps pre, apply, net dns, idp, net verify, herdr, scan0, create-b, create-a, attach, r1pre, t4a, t5b, t4b, t8,
cleanup, final, report, in this order, once each, except that cleanup, final (read-only, records restoration-final-<k>) and report
may be repeated. Before idp, I approve the measured /32 set (IDP_CIDRS) from net dns; idp runs only with the set I approved.
Global STOP rule: after any STOP, refusal, CLI timeout, wall-clock limit or $1.60 spend STOP, only cleanup may run,
then my provider/profile deletion, then final, then my remaining credential cleanup and confirmations, then report. Only the operator CLI session and all exp008d memberships (the service account's and the operator's) are held until a complete final; the service-account app password may be revoked right after cleanup. Workspace exp008d only, under OD-9g: (a) the clean-baseline verification at pre passes
and (b) the D2 credential cleanup is complete (my attestation d2_owner_checklist_complete in the approval record).

Sandboxes (exactly two; never a third; names within the gateway's 19-character limit (19 characters here) and accepted by the pinned image's hn-attach (`exp008d-` + [a-z0-9-]{1,40}); proposed FIND-107 and FIND-109):
  S-B, role counter: exp008d-<RUN>-c, image ghcr.io/jlaska/herdrnetes-exec@sha256:<COUNTER_DIGEST>
       (OD-9f: the EXP-006 counter plus python3-minimal), NO provider, expected key form `absent`,
       executable binding /usr/bin/bash running /usr/local/bin/counter.sh (owner-accepted).
  S-A, role agent: exp008d-<RUN>-a, image ghcr.io/jlaska/herdrnetes-exec@sha256:b70f90a6fc045d45cdef4642e00fa188c167b95a976cfac2f7fea73de9ff4f18,
       exactly one provider exp008d-<RUN>-anthropic (or, if the record says carry_from=<earlier RUN>, exactly the carried provider
       exp008d-<carry_from>-anthropic), profile claude-code-exp008c, expected key form `placeholder`,
       executable /usr/local/bin/claude.
Provider and profile: created by me (owner step OC-3b, experiments/exp-009/e1/owner/owner-provider-e1.sh, the E1 derivation of the D2 owner
script: same key handling, S0 gate on the E1 evidence tree and the baseline=clean line) after scan0 and before create-a, and deleted by me
after cleanup (same script, `delete`, then `list`). The agent never creates, reads or deletes them. For E2 I provision, owner only and
before `pre`, a fresh operator CLI login and the exp008d memberships D2 removed (the Herdr service account's, and the operator's if it is not an admin), and, before `herdr` and OC-3b, a new dedicated short-lived Authentik app
password with its credential Secret and a new dedicated Console key; the agent never sees or handles any of them.

Herdr images (experiments/exp-008/stage-d/VERSIONS.md 2b): H_A ghcr.io/jlaska/herdrnetes-herdr@sha256:10f5f46bc1073dcceb9cc589a7156c4ea28442ca7571ff8b400f161c05ef0e51
(0.9.4, baseline), H_B ghcr.io/jlaska/herdrnetes-herdr@sha256:86a908aac3b7edfceb70b07a3aa39aba2ce932201eca472d176f89d4f69985a6 (0.9.5),
H_B2 ghcr.io/jlaska/herdrnetes-herdr@sha256:6fe2af925e8420c0fcbe25fe5e14e28590c28b6c6b6c92558baf7f2bb9ef66c3 (bound, not used by an event).
Events, exactly: D-T4a (graceful Herdr pod restart on H_A), D-T5b (image upgrade H_A -> H_B, Herdr 0.9.4 -> 0.9.5), D-T4b (forced
Herdr pod deletion on H_B). Automatic reattachment (M4) and usable input (M5) are gating at D-T4a and at the D-T5b image upgrade, for
BOTH sandboxes; at D-T4b M4 is recorded and M5 is not run.

Allowlisted command forms: those of the D1 harness (kubectl in the run namespace only) and the D2 overlay, plus the owner-accepted E1
widenings: the role-bound S-A create (one run-bound --provider) and the S-B create (counter image, no provider); one identity-guarded
delete per sandbox; per sandbox the fixed X5 `sandbox exec` (C-04a) and the fixed `openshell logs --workspace exp008d <sandbox> -n 1000
--since 15m` (C-04b); the fixed workload scripts per role, including the live key-form script C-06a and its counter variant, X4, X5 and
pycheck; the read-only listings (sandbox, gateway, provider, profile, pvc). The harness refuses every --driver-config* form; I have
confirmed beforehand that the gateway setting allow_driver_config is disabled (OD-9a; the harness records it only as unmeasured).

Spend: $2 budget, harness STOP at $1.60 (estimate), $5 Console cap (authoritative). OD-7 run-level control wall_max_s=21600.
Every operator CLI call keeps its client timeout, and any timeout STOPs the run (no retry, no other deadline).
R1 is gating per sandbox at r1pre and t8: an attributable policy denial in the sandbox's own validated window, the bound key form and
the probe-window ledger. Unverified or ambiguous attribution STOPs. Each R1 probe runs exactly once; if the single logs read lacks a record for some destination in the window, only the logs are re-read every 2 s for up to 10 s after the first read (each read keeps its client timeout) (FIND-110, owner-approved 2026-12-09), the verdict is computed once on the final read, and a record still absent at the bound STOPs as unverified (no further retry). The two sandboxes' probes are separated by 5 s (E1_R1_SEP_S=5,
owner-accepted). A late or duplicate denial record placed in an earlier passed window STOPs (owner-accepted). Residual risk: the
supervisor's denial record carries pid (0), so a record is bound by binary, destination, reason and window only; I accept this for this
controlled experiment only, not as a general security guarantee.

Cleanup: both sandboxes are deleted through the identity-guarded forms (agent first), their default PVCs must disappear, then the run
namespace. After I delete the provider and profile (and confirm by `list` that both names are absent), and BEFORE I revoke or log out any
operator credential, a SEPARATE, READ-ONLY final accounting (step `final`, repeatable, each run writing restoration-final-<k>) records the
restoration without deleting anything; the original restoration verdict stays as written. The final accounting is an authenticated
inventory through the operator CLI, so it needs the operator CLI session in the isolated home and, if the operator principal is not a platform admin, its exp008d membership: I
keep those (and, conservatively, every exp008d membership) until `final` has recorded a complete accounting (no `list-failed` line, no listing error), and `final` refuses, recording
nothing, when the operator CLI cannot list (a false refusal is recoverable: I re-establish the session and the agent re-runs `final`). The
sources do not settle whether the listing depends on the service account's or the operator's membership, so I hold ALL exp008d memberships
(the service account's and the operator's) until `final` has recorded a complete accounting. The Herdr service account's app password is used
by no listing; I may revoke it right after cleanup, once the run namespace and its credential Secret are gone. After `final` I remove the
memberships with the operator CLI logout (and revoke the app password if I have not), record my confirmations, and the agent runs `report`. Console key revocation, the Console spend check and the D-T8 (vii) audit counts do not affect the inventory and may follow
the provider deletion at any time.

NOT authorized: any other step or flag; a third sandbox or a second provider; any create flag outside the recorded forms;
--driver-config*, --policy, --upload, --keep, --forward, --expose; another workspace; per-repository or external PVCs (EXP-009-W1);
gateway, cluster, Kata or NetworkPolicy changes; a Herdr plugin or broker; rollback or other events; retries after a STOP; any
credential handling by the agent; posting results without my approval (I post the sanitized report, or approve its exact text
first); merging any PR. No overall PASS is claimed until my owner-confirmation record $HX/owner-confirmation-e1 is complete, including
t8_vii_counts_recorded=yes; until then the overall verdict is at best PASS-PENDING-OWNER.
```

## B. Execution checklist (ordered)

All commands run from the repository root at the authorized commit; `E1=experiments/exp-009/e1/stagee1.sh`. Evidence lives in the owner's
`$HX/run-e1/<RUN>/` (0700, local; never committed); `e/` below means `$HX/run-e1/<RUN>/e/` and `<r>` is `agent` or `counter`.

**Global STOP rule:** after any STOP (exit 3), refusal, CLI timeout, wall-clock limit or $1.60 spend STOP, the only agent step that may run
is `cleanup` (B24), followed by the owner's provider and profile deletion (B25), then `final` (B26), the owner's remaining credential cleanup (B27),
the owner confirmation record (B28) and `report` (B29). No other step is retried or resumed.

| # | Who | Step | Command or stage | Evidence | STOP point |
|---|---|---|---|---|---|
| B1 | owner | #80 (E1 harness, which also carries the counter pin of B2 item 5) merged; the authorized commit is on main (#68, #69, #78, #81 (`d7cfc4d`), #82 (`39061b9`), #83 (`0b44804`) and #80 (`efc8bf9`, 2026-12-07) are on main; done) | GitHub; the owner checks `git branch --contains <COMMIT>` lists main | merge commits | missing: do not proceed |
| B2 | owner, agent | Counter image (PR #81; items 1 to 4 done on 2026-12-07; item 5 in force on main since #80 merged as `efc8bf9`; done) | see "Counter image prerequisite" below | workflow job summary, validate.sh output, the E1 pin commit | any failed gate: do not proceed |
| B3 | owner | D2 owner checklist complete (OD-9g b): key revocation, spend confirmation, Authentik app password removal, membership removal, gateway generation check, t8(vii) counts, CLI logout. The checklist marks item 7 (CLI logout) optional, but the approval record's `d2_owner_checklist_complete` requires all seven, so for E2 it is required (B7 then logs in afresh). As of 2026-12-05 the checklist lists every item OPEN and no owner evidence is recorded on #39, #68 or #72 | `experiments/exp-008/stage-d/d2/reports/owner-audit-checklist.md` | the owner's records | the approval record must attest it |
| B4 | owner | `allow_driver_config` is disabled on the gateway (OD-9a) | owner, read-only, by the owner's own means | owner note | enabled: do not proceed |
| B5 | owner | Approval record | owner writes `$HX/owner-approval-e1` (header `E1-approved-by-owner`, the 31 keys of `lib-e1.sh` `E1_KEYS`, mode 0600; template in `e2-readiness.md` section 4) and `$HX/site-d1.env`, then, offline and before posting part A, runs `experiments/exp-009/e1/owner/owner-approval-precheck-e1.sh <RUN>` at `<COMMIT>`, in the same shell environment as the live steps (`CTX`, `KUBECTL_BIN`, `OPENSHELL_BIN`, `D1_WORKSPACE=exp008d` exported; no credential-like variable). It runs the harness's live start-up gates and `e1_approval_gate` on copies and runs no step | the record (local); `approval-precheck: ok` | anything but `ok`: fix the record and re-run; the live gate would refuse it and, under the global STOP rule, end the RUN |
| B6 | agent | Offline regression at the authorized commit | `tests/e1/run.sh`, `exp-008/stage-d/tests/d2/run.sh`, `tests/d1/run.sh`, `tests/d1/scan.sh` (env -i) | suite counts | any FAIL |
| B7 | owner | E2 operator access, owner only in the owner's own terminal (the agent never sees or handles any of it), after `$HX/site-d1.env` exists (B5) and before `pre`. OD-9g (b) revoked the D2 access, so provision again: (i) a fresh operator CLI login in `$HX/home` (the pinned CLI named in `$HX/site-d1.env`); (ii) the `exp008d` memberships D2 removed, namely the Herdr service account `herdrnetes-exp008d` (`user` role; needed for attach, d1-setup §3 step 6 / §6.2, SECURITY-PREREQS 6.1) and the operator principal, if it is not a platform admin (the repo does not settle whether the operator's `sandbox list` needs a membership; d1-setup 5.2 records an `OpenShell Admins` session). Verify with the same calls `pre` and `final` use: `sandbox list --workspace exp008d` through the isolated operator CLI (`owner-provider-e1.sh <RUN> list` lists provider and profile names only and is not that check), and `workspace member list --workspace exp008d` | owner, own terminal | owner note (yes/no, counts only) | `pre` and every later listing fail without it |
| B8 | agent | Dry run | `$E1 <RUN> all` (dry-run is the default; nothing executes; `all` omits `final`) | `e/transcript.txt` (compare with `tests/e1/golden`; only the counter digest may differ, being the published one) | any refusal. **Pointer (2026-12-08, FIND-106 proposed):** as written this dry run shares the live evidence tree and would make live `pre` fail; see `e2-readiness.md` section 7 for the isolated invocation used. Part A is unchanged |
| B9 | agent | Read-only guards, inventory, clean baseline (OD-9g a), render | `$E1 --live <RUN> pre` | `e/inv/pre/`, `e/obs/baseline-check.txt`, `e/rendered/` | `fail:baseline-not-clean:*` |
| B10 | agent | Namespace, NetworkPolicy, gateway ConfigMap | `$E1 --live <RUN> apply` | `e/transcript.txt` | apply failure |
| B11 | agent, owner | Network preflight | `$E1 --live <RUN> net dns`; the owner approves the measured `/32` set from `e/obs/net-dns.txt`; then `IDP_CIDRS=<approved set> $E1 --live <RUN> idp`; `$E1 --live <RUN> net verify` | `e/obs/net-dns.txt`, `e/obs/idp-cidrs.txt`, `e/obs/net-verify.verdict` | any preflight failure; no `idp` without the owner's approval of the set |
| B12 | owner | Credential Secret in the run namespace (as D1; under `carry_from` recreated from the owner's saved file): first a NEW dedicated, short-lived Authentik app password for the Herdr service account `herdrnetes-exp008d` (owner only, expiry as in d1-setup, never shared with the agent; it is the service account's credential, not an operator credential, and no harness listing uses it), then the Secret from it, after `net verify` and before `herdr` | owner | name only | missing Secret |
| B13 | agent | Herdr on H_A | `$E1 --live <RUN> herdr` | `e/obs/cred-preflight.txt`, `e/obs/gateway-bootstrap.txt` | any preflight failure |
| B14 | agent | S0 baseline scan; the run provider must not exist yet (under `carry_from`: the carried provider must exist and no other run-shaped provider) | `$E1 --live <RUN> scan0` | `e/obs/scan-S0.verdict`, `e/inv/s0/` | hit; incomplete; a provider present means OC-3b ran out of order: STOP |
| B15 | owner | **Skipped under `carry_from=<RUN>` (round 12): run `owner-provider-e1.sh <carry_from> list` instead and check both names are listed.** Provider and profile (OC-3b), only after B14 passed: the owner creates a NEW dedicated Console key for E2 (the D2 key was revoked at B3; the E2 key is typed only at the script's hidden prompt) and runs `experiments/exp-009/e1/owner/owner-provider-e1.sh <RUN> profile-import` and `create` (owner only; `create` refuses unless the E1 `scan0` verdict is clean and `pre` recorded `baseline=clean`) | owner record | — |
| B16 | agent | S-B create (counter), Kata gate, identity, python3 preflight, S1a | `$E1 --live <RUN> create-b` | `e/sbx/counter/obs/{create-sbx.json,kata-gate.txt,base-ident.txt,python3-preflight.txt,recorded-create.txt}`, `e/obs/scan-S1a-counter.verdict` | image refusal, baseline, Kata, python3 absent, scan |
| B17 | agent | S-A create (agent, run provider), Kata gate, transcript, S1a | `$E1 --live <RUN> create-a` | `e/sbx/agent/obs/...`, `e/inv/mid/`, `e/obs/scan-S1a-agent.verdict` | second provider, Kata, scan, spend |
| B18 | agent | One pane per sandbox, S1b, baseline tokens, cross-wiring baseline | `$E1 --live <RUN> attach` | `e/sbx/<r>/obs/attach.txt`, `e/obs/scan-S1b-<r>.verdict`, `e/obs/attach-crosswire.txt` | scan, token not delivered, cross-wiring |
| B19 | agent | R1-pre per sandbox | `$E1 --live <RUN> r1pre` | `e/sbx/<r>/obs/r1-r1pre.{txt,verdict}`, `e/sbx/<r>/r1-windows.tsv` | any R1 failure (unverified or ambiguous included) |
| B20 | agent | D-T4a | `$E1 --live <RUN> t4a` | `e/obs/gates.txt`, `e/events.tsv`, `e/obs/D-T4a-*`, `e/sbx/<r>/obs/D-T4a-*` | any gating FAIL (event, M4, M5), cross-wiring, identity, spend, CLI timeout, wall clock |
| B21 | agent | D-T5b (H_A -> H_B) | `$E1 --live <RUN> t5b` | as B20 for D-T5b | as B20 |
| B22 | agent | D-T4b (forced, H_B) | `$E1 --live <RUN> t4b` | as B20 for D-T4b | as B20 (M4 recorded only, M5 not run) |
| B23 | agent | D-T8 per sandbox, S2 | `$E1 --live <RUN> t8` | `e/obs/t8-scan.txt`, `e/sbx/<r>/obs/t8-items.txt`, `e/sbx/<r>/obs/r1-t8.*` | any item or R1 failure, secret, CLI timeout |
| B24 | agent | Cleanup (also after any STOP) | `$E1 --live <RUN> cleanup` | `e/obs/restoration.txt` (sealed original), `e/inv/post/`, `e/obs/residue.txt`, `e/obs/residue-original.txt`, `e/sbx/<r>/obs/pvc-cleanup.txt` | incomplete cleanup: owner inspection. After it, once the run namespace and the credential Secret are gone, the owner may already revoke the service-account app password (no listing uses it). ALL exp008d memberships, the service account's and the operator's, are kept until a complete `final` |
| B25 | owner | Provider and profile deletion with `experiments/exp-009/e1/owner/owner-provider-e1.sh <RUN> delete` (under `carry_from`: `<carry_from>` in place of `<RUN>`), then `list` to confirm both names are absent. After a STOP before OC-3b, `delete` printing "provider delete failed (record it)" is expected: record it as "never created". Keep the operator CLI session and ALL exp008d memberships (B7) until B26 is complete. Console key revocation, the Console spend check and the D-T8 (vii) gateway audit counts do not affect the inventory and may be done now or after B26 | owner | owner records | — |
| B26 | agent | Separate read-only final accounting, AUTHENTICATED (operator CLI listings), after B25 and before any operator credential revocation or logout; repeatable | `$E1 --live <RUN> final` | `e/obs/final-probe-<n>.txt` (one per attempt), `e/inv/final-<k>/`, `e/obs/restoration-final-<k>.txt` | nothing is deleted; refused before cleanup; refused with `final refused: operator CLI listing failed (...); nothing recorded` (no `inv/final-<k>`, no `restoration-final-<k>`, earlier records untouched) when the operator CLI cannot list: the owner logs in again and the agent re-runs it; repeat until a record shows no `list-failed` and no listing error |
| B27 | owner | Only after B26 recorded a complete accounting: operator credential cleanup (operator CLI logout, removal of all exp008d memberships, the service account's and the operator's, and the service-account app password if B24 did not already revoke it) and, if not yet done, Console key revocation (the E2 key), spend check and audit counts | owner | owner records | — |
| B28 | owner | Owner confirmations | owner writes `$HX/owner-confirmation-e1` (`E1-owner-confirmation`; `run`, `provider_profile_deleted=yes`, `credentials_cleaned=key-revoked,authentik-app-password-removed,membership-removed,cli-logged-out`, `t8_vii_counts_recorded=yes` (or `not-reached`, accepted only when the harness's evidence shows `t8` never ran; the overall verdict is then never PASS), `spend_confirmed_usd=<amount>` (`0` to `0.0000` is a confirmed zero Console reading, reported as `spend-confirmed-zero`, plus the note `spend-zero-vs-estimate` when the harness estimate is above USD 0.01; notes are never gates); 0600; an invalid record confirms nothing) | the record | — |
| B29 | agent | Report | `$E1 --live <RUN> report` | per sandbox first, then `e1_verdict_continuity`, `_security`, `_restoration`, `_overall` | see below |
| B30 | owner | Publication | the owner posts the sanitized report, or approves its exact sanitized text before the agent posts it; the local evidence scan (`evidence-scan=` in the report) must be clean | the posted report | a DO-NOT-PUBLISH finding |

**Verdict vocabulary (B29):** FAIL, UNVERIFIED, INCOMPLETE, NOT-DEMONSTRATED, PENDING-OWNER, PASS, and for overall also
`PASS-PENDING-OWNER (outstanding: ...)`. Overall is PASS only with continuity, security and restoration PASS (the final accounting
`matches-pre`) and every owner confirmation recorded; it is FAIL after any STOP outside the unverified class, any FAIL verdict, or an
owner-confirmed spend over $1.60 or $5; UNVERIFIED only when every STOP condition is of the unverified class. The global STOP rule above applies.

### Counter image prerequisite (B2)

1. Agent (PR #81, squash-merged to main as `d7cfc4d73e39da554f26a2d8bcb6764807f699c1`, the approved publication `SOURCE_SHA`; `experiments/exp-009/counter-image/` on main): the image source, `validate.sh`, `tests/mutation-controls.sh` and an
   inactive publishing workflow. Before publication, `validate.sh` and the mutation controls have run only against a LOCAL build (results in the
   counter-image README).
2. Owner: installs the inactive workflow as `.github/workflows/exp009-counter-image.yml` with `SOURCE_SHA: d7cfc4d73e39da554f26a2d8bcb6764807f699c1` (identical to the
   proposed file except that line) and dispatches it on main (agents have no workflow scope).
3. Workflow: builds, pushes `exp009-counter-py1` and re-validates the pushed digest itself. Its job summary is default-negative ("DO NOT
   PIN"). The digest is taken only from a job summary that also carries the "VALIDATED" line, never from a local build or a failed run.
4. Owner or agent (on the owner's instruction): pulls that published digest anonymously (no registry credential) and runs `experiments/exp-009/counter-image/validate.sh` (on main at `d7cfc4d`)
   against it with `--base` set to the EXP-006 digest (`9c8fc9d0...7a16`). This is a hard gate: no pin unless it passes.
5. Agent: pins the job-summary digest in `experiments/exp-009/e1/k8s/sandbox-counter-e1.env` in a reviewed commit; owner reviews and
   merges it. That commit must be on main before `<COMMIT>` is authorized.

**Status (2026-12-07; agent record, grants nothing).** Items 1 to 4 are done, with one recorded failure and an owner-approved recovery.
Item 5 is on main (#80, `efc8bf9`):
- Item 3: publication run 47838397641 pushed `exp009-counter-py1` -> `sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c`. Its post-push `validate.sh` gave 36/1/0 (E8, Docker
  init-layer `/etc/mtab`, FIND-105, a validator defect), so its summary stayed **DO NOT PIN**. That verdict stands.
- The validator was corrected by #82 (`39061b9`), and the revalidation workflow by #83 (`0b44804`; run 47873397314 stopped before any pull).
- Owner recovery path A (2026-12-07, #79) is a one-time revalidation of this digest only, with no gate waived. The owner-dispatched,
  read-only run 47888419080 (`SOURCE_SHA` `0b44804`) pulled anonymously, matched image id `00b36b64…6ac3`, passed the added-layer
  `/etc/mtab` gate and gave `validate.sh --engine docker` **37/0/0**. Its summary says **REVALIDATED** for this digest.
- Item 4: the agent's anonymous podman gate in a clean checkout at `0b44804` gave **37/0/0**. The tag still resolves to the
  digest, and the manifest bytes hash to it.
- Item 5: the pin is on main since the owner squash-merged #80 as `efc8bf9` (2026-12-07). Both workflows are disabled.

Details: `experiments/exp-009/counter-image/README.md`, "Revalidation run 47888419080".

### Not verified live

The real CLI's stderr behaviour on a healthy `sandbox list` is unverified. The `final` probe refuses on a broad stderr keyword set (fail-closed and
recoverable). If the real CLI routinely prints a matching banner or warning, `final` will refuse every time and must be re-examined; the per-attempt
`obs/final-probe-<n>.txt` evidence (rc, stdout, stderr) shows why.

Offline stubs only so far: `openshell logs` delivery and format for a second sandbox; the counter's `/proc/<pid>/exe` under Kata; the default
PVC's owner naming; a two-pane Herdr `session.json` (its shape was observed live in RUN 1210-1920: a default workspace plus the `exp008d` workspace holding both registrations; the post-event content, whether the post-event file was saved after the restart rather than being a stale pre-restart copy that already shows both registrations (the bounded re-read waits for a late save but does not prove one), and the `cwd` key are not verified live, see FIND-111); the FIND-112 bounded in-pod scan re-scan (RUN 1211-0809 STOPped at S1a-agent on one unreadable process, comm `runc:[2:INIT]`; the probe-`runc init` cause is a hypothesis, unproven, and a re-scan finding the process gone is not verified live; a process unreadable in an earlier scan that exited before the final scan is never measured); CreateSshSession counts (gateway audit); the mediated
`blocked:PermissionError:13` result for S-B; the `sandbox list` output format (third-sandbox check); workspace mode and `allowDriverConfig`
(no approved read form); the counter image under OpenShell and Kata. The published digest is validated on Docker (run 47888419080) and
podman (agent gate), both outside OpenShell. E2 is a measurement: FAIL or UNVERIFIED is a valid result.
