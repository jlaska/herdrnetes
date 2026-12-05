# EXP-009 E2: proposed owner authorization and execution checklist (agent-generated; grants nothing)

> This document grants nothing. It is a proposal prepared for the owner (#79; owner instruction of 2026-12-05). Live E2 is authorized only when
> the owner posts the text in part A, with its placeholders filled in, on the E2 issue, and creates the approval record of step B5. Until then:
> no live run, no cluster mutation, no credential or provider operation and no model call.

## A. Authorization text (copy-paste; the owner fills in `<...>` and posts it)

```
EXP-009 E2 LIVE AUTHORIZATION (owner)

I authorize exactly one live EXP-009 E2 run, RUN=<MMDD-HHMM>, with the E1 harness at commit <40-hex commit on main>,
experiments/exp-009/e1/stagee1.sh --live, under $HX/owner-approval-e1 (header E1-approved-by-owner, 31 keys, as the harness checks).

Scope: the steps pre, apply, net dns, idp, net verify, herdr, scan0, create-b, create-a, attach, r1pre, t4a, t5b, t4b, t8,
cleanup, final, report, in this order, once each (cleanup and report may be repeated). Workspace exp008d only (OD-9g).

Sandboxes (exactly two; never a third):
  S-B, role counter: exp009e-<RUN>-counter, image ghcr.io/jlaska/herdrnetes-exec@sha256:<published exp009-counter-py1 digest>
       (OD-9f: the EXP-006 counter plus python3-minimal), NO provider, expected key form `absent`,
       executable /usr/bin/bash running /usr/local/bin/counter.sh.
  S-A, role agent: exp009e-<RUN>-agent, image ghcr.io/jlaska/herdrnetes-exec@sha256:b70f90a6fc045d45cdef4642e00fa188c167b95a976cfac2f7fea73de9ff4f18,
       exactly one provider exp008d-<RUN>-anthropic, profile claude-code-exp008c, expected key form `placeholder`,
       executable /usr/local/bin/claude.
Provider and profile: created by me (owner step OC-3b, d2/owner/owner-provider-d2.sh) after scan0 and before create-a, and deleted by
me after cleanup, as in D2. The agent never creates, reads or deletes them.

Herdr images (VERSIONS.md 2b): H_A ghcr.io/jlaska/herdrnetes-herdr@sha256:10f5f46bc1073dcceb9cc589a7156c4ea28442ca7571ff8b400f161c05ef0e51
(0.9.4, baseline), H_B ghcr.io/jlaska/herdrnetes-herdr@sha256:86a908aac3b7edfceb70b07a3aa39aba2ce932201eca472d176f89d4f69985a6 (0.9.5),
H_B2 ghcr.io/jlaska/herdrnetes-herdr@sha256:6fe2af925e8420c0fcbe25fe5e14e28590c28b6c6b6c92558baf7f2bb9ef66c3 (bound, not used by an event).
Events, exactly: D-T4a (graceful Herdr pod restart on H_A), D-T5b (image upgrade H_A -> H_B), D-T4b (forced Herdr pod deletion on H_B).

Allowlisted command forms: those of the D1 harness (kubectl in the run namespace only) and the D2 overlay, plus the E1 widenings:
the role-bound S-A create (one run-bound --provider) and the S-B create (counter image, no provider); one identity-guarded delete per
sandbox; per sandbox the fixed X5 `sandbox exec` (C-04a) and the fixed `openshell logs --workspace exp008d <sandbox> -n 1000 --since 15m`
(C-04b); the fixed workload scripts per role, including the live key-form script C-06a and its counter variant, X4, X5 and pycheck; the
read-only listings (sandbox, gateway, provider, profile, pvc). `--driver-config*` stays refused (allow_driver_config disabled, OD-9a).

Spend: $2 budget, harness STOP at $1.60 (estimate), $5 Console cap (authoritative). OD-7 run-level control wall_max_s=21600.
Every operator CLI call keeps its client timeout, and any timeout STOPs the run (no retry, no other deadline).
R1 is gating per sandbox at r1pre and t8: attributable policy denial in the sandbox's own validated window, the bound key form, the
probe-window ledger; unverified or ambiguous attribution STOPs.

Cleanup: both sandboxes are deleted through the identity-guarded forms (agent first), their default PVCs must disappear, then the run
namespace. After I delete the provider and profile and finish the credential cleanup, a SEPARATE, READ-ONLY final accounting (step
`final`) records restoration-final-<k> without deleting anything; the original restoration verdict stays as written.

NOT authorized: any other step or flag; a third sandbox or a second provider; any create flag outside the recorded forms;
--driver-config*, --policy, --upload, --keep, --forward, --expose; another workspace; per-repository or external PVCs (EXP-009-W1);
gateway, cluster, Kata or NetworkPolicy changes; a Herdr plugin or broker; rollback or other events; retries after a STOP; any
credential handling by the agent; merging any PR.
```

## B. Execution checklist (ordered)

All commands run from the repository root at the authorized commit; `E1=experiments/exp-009/e1/stagee1.sh`. Evidence lives in the
owner's `$HX/run-e1/<RUN>/` (0700, local; never committed). `e/` below means `$HX/run-e1/<RUN>/e/`; `<r>` is `agent` or `counter`.

| # | Who | Step | Command or stage | Evidence | STOP point |
|---|---|---|---|---|---|
| B1 | owner | #68, #69 and #80 merged | GitHub | merge commits | missing: do not proceed |
| B2 | owner, agent | Counter image published, validated offline and pinned by digest (OD-9f) | owner publishes `exp009-counter-py1`; `experiments/exp-009/counter-image/validate.sh`; agent pins the digest in `e1/k8s/sandbox-counter-e1.env` in a reviewed commit | validate.sh output; the pin commit | the harness refuses the placeholder, a tag-only reference, the EXP-006 digest and the agent image before any create |
| B3 | owner | D2 owner checklist complete (OD-9g b): key revocation, spend confirmation, Authentik app password removal, membership removal, gateway generation check, t8(vii) counts, CLI logout | D2 `owner-audit-checklist.md` | the owner's own records | the approval record must attest it (`d2_owner_checklist_complete`) |
| B4 | agent | Offline regression at the authorized commit | `tests/e1/run.sh`, `exp-008/stage-d/tests/d2/run.sh`, `tests/d1/run.sh`, `tests/d1/scan.sh` (env -i) | suite counts | any FAIL |
| B5 | owner | Approval record | owner writes `$HX/owner-approval-e1` (header `E1-approved-by-owner`, the 31 keys in `lib-e1.sh` `E1_KEYS`, mode 0600) and `$HX/site-d1.env` | the record (local) | the harness refuses any mismatch (`record:*`) |
| B6 | agent | Dry run | `$E1 <RUN> all` (dry-run is the default; nothing executes) | `e/transcript.txt` (compare with `tests/e1/golden`) | any refusal |
| B7 | agent | Read-only guards, inventory, clean baseline (OD-9g a), render | `$E1 --live <RUN> pre` | `e/inv/pre/`, `e/obs/baseline-check.txt`, `e/rendered/` | `fail:baseline-not-clean:*` |
| B8 | agent | Namespace, NetworkPolicy, gateway ConfigMap | `$E1 --live <RUN> apply` | `e/transcript.txt` | apply failure |
| B9 | agent | Network preflight | `$E1 --live <RUN> net dns`; `IDP_CIDRS=<measured /32 set> $E1 --live <RUN> idp`; `$E1 --live <RUN> net verify` | `e/obs/net-dns.txt`, `e/obs/idp-cidrs.txt`, `e/obs/net-verify.verdict` | any preflight failure |
| B10 | owner | Credential Secret in the run namespace (as D1) | owner | name only | missing Secret |
| B11 | agent | Herdr on H_A | `$E1 --live <RUN> herdr` | `e/obs/cred-preflight.txt`, `e/obs/gateway-bootstrap.txt` | any preflight failure |
| B12 | agent | S0 baseline scan (provider must not exist yet) | `$E1 --live <RUN> scan0` | `e/obs/scan-S0.verdict`, `e/inv/s0/` | hit, incomplete, provider present |
| B13 | owner | Provider and profile (OC-3b) | `experiments/exp-008/stage-d/d2/owner/owner-provider-d2.sh` (owner only) | owner record | — |
| B14 | agent | S-B create (counter), Kata gate, identity, python3 preflight, S1a | `$E1 --live <RUN> create-b` | `e/sbx/counter/obs/{create-sbx.json,kata-gate.txt,base-ident.txt,python3-preflight.txt,recorded-create.txt}`, `e/obs/scan-S1a-counter.verdict` | image refusal, Kata, python3 absent, scan |
| B15 | agent | S-A create (agent, run provider), Kata gate, transcript, S1a | `$E1 --live <RUN> create-a` | `e/sbx/agent/obs/...`, `e/inv/mid/`, `e/obs/scan-S1a-agent.verdict` | second provider, Kata, scan, spend |
| B16 | agent | One pane per sandbox, S1b, baseline tokens, cross-wiring baseline | `$E1 --live <RUN> attach` | `e/sbx/<r>/obs/attach.txt`, `e/obs/scan-S1b-<r>.verdict`, `e/obs/attach-crosswire.txt` | scan, token not delivered, cross-wiring |
| B17 | agent | R1-pre per sandbox | `$E1 --live <RUN> r1pre` | `e/sbx/<r>/obs/r1-r1pre.{txt,verdict}`, `e/sbx/<r>/r1-windows.tsv` | any R1 failure (unverified or ambiguous included) |
| B18 | agent | D-T4a | `$E1 --live <RUN> t4a` | `e/obs/gates.txt`, `e/events.tsv`, `e/obs/D-T4a-*`, `e/sbx/<r>/obs/D-T4a-*` | any gating FAIL, cross-wiring, identity, spend |
| B19 | agent | D-T5b (H_A -> H_B) | `$E1 --live <RUN> t5b` | as B18 for D-T5b | as B18 |
| B20 | agent | D-T4b (forced, H_B) | `$E1 --live <RUN> t4b` | as B18 for D-T4b | identity, cross-wiring |
| B21 | agent | D-T8 per sandbox, S2 | `$E1 --live <RUN> t8` | `e/obs/t8-scan.txt`, `e/sbx/<r>/obs/t8-items.txt`, `e/sbx/<r>/obs/r1-t8.*` | any item or R1 failure, secret |
| B22 | agent | Cleanup (also after any STOP) | `$E1 --live <RUN> cleanup` | `e/obs/restoration.txt` (sealed original), `e/inv/post/`, `e/obs/residue.txt`, `e/obs/residue-original.txt`, `e/sbx/<r>/obs/pvc-cleanup.txt` | incomplete cleanup: owner inspection |
| B23 | owner | Provider and profile deletion; credential cleanup (key revocation, Authentik app password, membership, CLI logout); Console spend check | owner | owner records | — |
| B24 | agent | Separate read-only final accounting | `$E1 --live <RUN> final` | `e/inv/final-<k>/`, `e/obs/restoration-final-<k>.txt` | nothing is deleted |
| B25 | owner | Owner confirmations | owner writes `$HX/owner-confirmation-e1` (header `E1-owner-confirmation`; `run`, `provider_profile_deleted=yes`, `credentials_cleaned=key-revoked,authentik-app-password-removed,membership-removed,cli-logged-out`, `spend_confirmed_usd=<amount>`; 0600) | the record | — |
| B26 | agent | Report | `$E1 --live <RUN> report` | report: per sandbox first, then `e1_verdict_continuity`, `_security`, `_restoration`, `_overall` | overall is `PASS` only with the final accounting `matches-pre` and every owner confirmation recorded; otherwise `PASS-PENDING-OWNER (outstanding: ...)` or worse |
| B27 | agent | Publication | sanitized report on the E2 issue; local evidence scan (`evidence-scan=` in the report) | the report | a DO-NOT-PUBLISH finding |
