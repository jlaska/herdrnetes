# EXP-009 E2: proposed owner authorization and execution checklist (agent-generated; grants nothing)

> This document grants nothing. **Agent-written documents never authorize anything, and agents never merge PRs.** It is a proposal for
> the owner (#79; owner instruction of 2026-12-05). Live E2 is authorized only when the owner fills every placeholder in part A, removes its
> DRAFT line, posts the text on the E2 issue, and creates the approval record of step B6. Until then: no live run, no cluster mutation, no
> credential or provider operation and no model call. E2 is a measurement: FAIL or UNVERIFIED is a valid, reportable result.

## A. Authorization text (copy-paste; the owner fills in every `<...>` and then deletes the DRAFT line)

Placeholders to fill: `<RUN>` (MMDD-HHMM), `<COMMIT>` (40-hex, on main), `<COUNTER_DIGEST>` (the published `exp009-counter-py1` digest,
taken from the publishing workflow's job summary). Delete the first line only when no `<...>` remains.

```
DRAFT - DO NOT POST WHILE ANY <...> REMAINS
EXP-009 E2 LIVE AUTHORIZATION (owner)

I authorize exactly one live EXP-009 E2 run, RUN=<RUN>, with the E1 harness at commit <COMMIT> (on main),
experiments/exp-009/e1/stagee1.sh --live, under $HX/owner-approval-e1 (header E1-approved-by-owner, 31 keys, as the harness checks).

Scope: the steps pre, apply, net dns, idp, net verify, herdr, scan0, create-b, create-a, attach, r1pre, t4a, t5b, t4b, t8,
cleanup, final, report, in this order, once each, except that cleanup, final (read-only, records restoration-final-<k>) and report
may be repeated. Before idp, I approve the measured /32 set (IDP_CIDRS) from net dns; idp runs only with the set I approved.
Global STOP rule: after any STOP, refusal, CLI timeout, wall-clock limit or $1.60 spend STOP, only cleanup may run,
then my owner steps, then final and report. Workspace exp008d only, under OD-9g: (a) the clean-baseline verification at pre passes
and (b) the D2 credential cleanup is complete (my attestation d2_owner_checklist_complete in the approval record).

Sandboxes (exactly two; never a third):
  S-B, role counter: exp009e-<RUN>-counter, image ghcr.io/jlaska/herdrnetes-exec@sha256:<COUNTER_DIGEST>
       (OD-9f: the EXP-006 counter plus python3-minimal), NO provider, expected key form `absent`,
       executable binding /usr/bin/bash running /usr/local/bin/counter.sh (owner-accepted).
  S-A, role agent: exp009e-<RUN>-agent, image ghcr.io/jlaska/herdrnetes-exec@sha256:b70f90a6fc045d45cdef4642e00fa188c167b95a976cfac2f7fea73de9ff4f18,
       exactly one provider exp008d-<RUN>-anthropic, profile claude-code-exp008c, expected key form `placeholder`,
       executable /usr/local/bin/claude.
Provider and profile: created by me (owner step OC-3b, experiments/exp-008/stage-d/d2/owner/owner-provider-d2.sh) after scan0 and before
create-a, and deleted by me after cleanup, as in D2. The agent never creates, reads or deletes them.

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
the probe-window ledger. Unverified or ambiguous attribution STOPs. The two sandboxes' probes are separated by 5 s (E1_R1_SEP_S=5,
owner-accepted). A late or duplicate denial record placed in an earlier passed window STOPs (owner-accepted). Residual risk: the
supervisor's denial record carries pid (0), so a record is bound by binary, destination, reason and window only; I accept this for this
controlled experiment only, not as a general security guarantee.

Cleanup: both sandboxes are deleted through the identity-guarded forms (agent first), their default PVCs must disappear, then the run
namespace. After I delete the provider and profile and finish the credential cleanup, a SEPARATE, READ-ONLY final accounting (step
`final`, repeatable, each run writing restoration-final-<k>) records the restoration without deleting anything; the original
restoration verdict stays as written.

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
is `cleanup` (B23), followed by the owner steps (B24), then `final` (B25) and `report` (B27). No other step is retried or resumed.

| # | Who | Step | Command or stage | Evidence | STOP point |
|---|---|---|---|---|---|
| B1 | owner | #68, #69 and #80 merged; the authorized commit is on main | GitHub; the owner checks `git branch --contains <COMMIT>` lists main | merge commits | missing: do not proceed |
| B2 | owner, agent | Counter image (PR #81, branch `agent/exp009-counter-image`) | see "Counter image prerequisite" below | workflow job summary, validate.sh output, the E1 pin commit | any failed gate: do not proceed |
| B3 | owner | D2 owner checklist complete (OD-9g b): key revocation, spend confirmation, Authentik app password removal, membership removal, gateway generation check, t8(vii) counts, CLI logout | `experiments/exp-008/stage-d/d2/reports/owner-audit-checklist.md` | the owner's records | the approval record must attest it |
| B4 | owner | `allow_driver_config` is disabled on the gateway (OD-9a) | owner, read-only, by the owner's own means | owner note | enabled: do not proceed |
| B5 | agent | Offline regression at the authorized commit | `tests/e1/run.sh`, `exp-008/stage-d/tests/d2/run.sh`, `tests/d1/run.sh`, `tests/d1/scan.sh` (env -i) | suite counts | any FAIL |
| B6 | owner | Approval record | owner writes `$HX/owner-approval-e1` (header `E1-approved-by-owner`, the 31 keys of `lib-e1.sh` `E1_KEYS`, mode 0600) and `$HX/site-d1.env` | the record (local) | the harness refuses any mismatch (`record:*`) |
| B7 | agent | Dry run | `$E1 <RUN> all` (dry-run is the default; nothing executes; `all` omits `final`) | `e/transcript.txt` (compare with `tests/e1/golden`; only the counter digest may differ, being the published one) | any refusal |
| B8 | agent | Read-only guards, inventory, clean baseline (OD-9g a), render | `$E1 --live <RUN> pre` | `e/inv/pre/`, `e/obs/baseline-check.txt`, `e/rendered/` | `fail:baseline-not-clean:*` |
| B9 | agent | Namespace, NetworkPolicy, gateway ConfigMap | `$E1 --live <RUN> apply` | `e/transcript.txt` | apply failure |
| B10 | agent, owner | Network preflight | `$E1 --live <RUN> net dns`; the owner approves the measured `/32` set from `e/obs/net-dns.txt`; then `IDP_CIDRS=<approved set> $E1 --live <RUN> idp`; `$E1 --live <RUN> net verify` | `e/obs/net-dns.txt`, `e/obs/idp-cidrs.txt`, `e/obs/net-verify.verdict` | any preflight failure; no `idp` without the owner's approval of the set |
| B11 | owner | Credential Secret in the run namespace (as D1) | owner | name only | missing Secret |
| B12 | agent | Herdr on H_A | `$E1 --live <RUN> herdr` | `e/obs/cred-preflight.txt`, `e/obs/gateway-bootstrap.txt` | any preflight failure |
| B13 | agent | S0 baseline scan; the run provider must not exist yet | `$E1 --live <RUN> scan0` | `e/obs/scan-S0.verdict`, `e/inv/s0/` | hit; incomplete; a provider present means OC-3b ran out of order: STOP |
| B14 | owner | Provider and profile (OC-3b), only after B13 passed | `experiments/exp-008/stage-d/d2/owner/owner-provider-d2.sh` (owner only) | owner record | — |
| B15 | agent | S-B create (counter), Kata gate, identity, python3 preflight, S1a | `$E1 --live <RUN> create-b` | `e/sbx/counter/obs/{create-sbx.json,kata-gate.txt,base-ident.txt,python3-preflight.txt,recorded-create.txt}`, `e/obs/scan-S1a-counter.verdict` | image refusal, baseline, Kata, python3 absent, scan |
| B16 | agent | S-A create (agent, run provider), Kata gate, transcript, S1a | `$E1 --live <RUN> create-a` | `e/sbx/agent/obs/...`, `e/inv/mid/`, `e/obs/scan-S1a-agent.verdict` | second provider, Kata, scan, spend |
| B17 | agent | One pane per sandbox, S1b, baseline tokens, cross-wiring baseline | `$E1 --live <RUN> attach` | `e/sbx/<r>/obs/attach.txt`, `e/obs/scan-S1b-<r>.verdict`, `e/obs/attach-crosswire.txt` | scan, token not delivered, cross-wiring |
| B18 | agent | R1-pre per sandbox | `$E1 --live <RUN> r1pre` | `e/sbx/<r>/obs/r1-r1pre.{txt,verdict}`, `e/sbx/<r>/r1-windows.tsv` | any R1 failure (unverified or ambiguous included) |
| B19 | agent | D-T4a | `$E1 --live <RUN> t4a` | `e/obs/gates.txt`, `e/events.tsv`, `e/obs/D-T4a-*`, `e/sbx/<r>/obs/D-T4a-*` | any gating FAIL (event, M4, M5), cross-wiring, identity, spend, CLI timeout, wall clock |
| B20 | agent | D-T5b (H_A -> H_B) | `$E1 --live <RUN> t5b` | as B19 for D-T5b | as B19 |
| B21 | agent | D-T4b (forced, H_B) | `$E1 --live <RUN> t4b` | as B19 for D-T4b | as B19 (M4 recorded only, M5 not run) |
| B22 | agent | D-T8 per sandbox, S2 | `$E1 --live <RUN> t8` | `e/obs/t8-scan.txt`, `e/sbx/<r>/obs/t8-items.txt`, `e/sbx/<r>/obs/r1-t8.*` | any item or R1 failure, secret, CLI timeout |
| B23 | agent | Cleanup (also after any STOP) | `$E1 --live <RUN> cleanup` | `e/obs/restoration.txt` (sealed original), `e/inv/post/`, `e/obs/residue.txt`, `e/obs/residue-original.txt`, `e/sbx/<r>/obs/pvc-cleanup.txt` | incomplete cleanup: owner inspection |
| B24 | owner | Provider and profile deletion; credential cleanup (key revocation, Authentik app password, membership, CLI logout); Console spend check; D-T8 (vii) gateway audit counts | owner | owner records | — |
| B25 | agent | Separate read-only final accounting (repeatable) | `$E1 --live <RUN> final` | `e/inv/final-<k>/`, `e/obs/restoration-final-<k>.txt` | nothing is deleted; refused before cleanup |
| B26 | owner | Owner confirmations | owner writes `$HX/owner-confirmation-e1` (`E1-owner-confirmation`; `run`, `provider_profile_deleted=yes`, `credentials_cleaned=key-revoked,authentik-app-password-removed,membership-removed,cli-logged-out`, `t8_vii_counts_recorded=yes`, `spend_confirmed_usd=<amount>`; 0600; an invalid record confirms nothing) | the record | — |
| B27 | agent | Report | `$E1 --live <RUN> report` | per sandbox first, then `e1_verdict_continuity`, `_security`, `_restoration`, `_overall` | see below |
| B28 | owner | Publication | the owner posts the sanitized report, or approves its exact sanitized text before the agent posts it; the local evidence scan (`evidence-scan=` in the report) must be clean | the posted report | a DO-NOT-PUBLISH finding |

**Verdict vocabulary (B27):** FAIL, UNVERIFIED, INCOMPLETE, NOT-DEMONSTRATED, PENDING-OWNER, PASS, and for overall also
`PASS-PENDING-OWNER (outstanding: ...)`. Overall is PASS only with continuity, security and restoration PASS (the final accounting
`matches-pre`) and every owner confirmation recorded; it is FAIL after any STOP outside the unverified class, any FAIL verdict, or an
owner-confirmed spend over $1.60 or $5; UNVERIFIED only when every STOP condition is of the unverified class. The global STOP rule above applies.

### Counter image prerequisite (B2, PR #81)

1. Agent (PR #81): the image source, `validate.sh`, `tests/mutation-controls.sh` and an inactive publishing workflow. Before
   publication, `validate.sh` and the mutation controls have run only against a LOCAL build (results in the PR #81 README).
2. Owner: installs the inactive workflow and dispatches it (agents have no workflow scope).
3. Workflow: builds, pushes `exp009-counter-py1` and re-validates the pushed digest itself. Its job summary is default-negative ("DO NOT
   PIN"). The digest is taken only from a job summary that also carries the "VALIDATED" line, never from a local build or a failed run.
4. Owner or agent (on the owner's instruction): pulls that published digest and runs `experiments/exp-009/counter-image/validate.sh` (from PR #81)
   against it with `--base` set to the EXP-006 digest (`9c8fc9d0...7a16`). This is a hard gate: no pin unless it passes.
5. Agent: pins the job-summary digest in `experiments/exp-009/e1/k8s/sandbox-counter-e1.env` in a reviewed commit; owner reviews and
   merges it. That commit must be on main before `<COMMIT>` is authorized.

### Not verified live

Offline stubs only so far: `openshell logs` delivery and format for a second sandbox; the counter's `/proc/<pid>/exe` under Kata; the default
PVC's owner naming; a two-pane Herdr `session.json` (and its `cwd` key); CreateSshSession counts (gateway audit); the mediated
`blocked:PermissionError:13` result for S-B; the `sandbox list` output format (third-sandbox check); workspace mode and `allowDriverConfig`
(no approved read form); the counter image variant beyond its local build. E2 is a measurement: FAIL or UNVERIFIED is a valid result.
