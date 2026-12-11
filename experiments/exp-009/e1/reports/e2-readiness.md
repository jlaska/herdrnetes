# EXP-009 E2: readiness status and owner runbook (agent-generated; grants nothing)

*Agent-generated (Claude Code), 2026-12-07, offline only. Part of #70, after #79. This file authorizes nothing. It does not change
[`e2-authorization.md`](e2-authorization.md), which remains the authorization text (part A) and the ordered execution checklist (part B, steps B1
to B30). This file records which part-B prerequisites are met. It gives the owner the remaining owner-only actions in order, and it gives the
exact approval-record template.*

Live E2 still needs, in this order: the D2 owner checklist (section 2), the owner's pre-authorization checks (section 3), a valid approval
record (section 4), and then a separate, explicit owner authorization (part A, posted by the owner). No agent performs, or is shown, any
credential step.

## 1. Agent-verified status (2026-12-07; offline or anonymous read-only)

| Checklist item | Status | Evidence |
|---|---|---|
| B1: E1 harness on main | **done** | #80 squash-merged as `efc8bf91a3339d633eecdd4027fefda98193fa83` (2026-12-07T20:15Z) |
| B2: counter image pinned | **done** | `e1/k8s/sandbox-counter-e1.env` at `efc8bf9`: `ghcr.io/jlaska/herdrnetes-exec@sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c` (revalidation run 47888419080 and agent podman gate 37/0/0; run 47838397641 DO NOT PIN preserved) |
| Image availability | **pass** | Anonymous `skopeo --no-creds` (no login): the manifest bytes of H_A `10f5f46b…0e51`, H_B `86a908aa…85a6`, H_B2 `6fe2af92…66c3`, the agent image `b70f90a6…4ff18` and the counter `1887e03a…a57c` each hash to their pinned digest. Tag `exp009-counter-py1` still resolves to `1887e03a…a57c` |
| Publishing workflows | **disabled** | `exp009-counter-image` and `exp009-counter-revalidate`: `disabled_manually`. The two EXP-006 image workflows are active. They do not touch the pinned digests, because E2 uses digests, never tags |
| Site file shape | **pass (names and counts only)** | `$HX/site-d1.env` exists (0600) and sets all 20 D1 site keys. Its `IMG_HA`, `IMG_HB` and `IMG_HB2` lines each exactly equal the D-5 digests above. No value other than those public digests was read or printed |
| B6: offline regression at `efc8bf9` | **run; 4 match, 2 dispositioned** | D1 1739/1/2 is a host artifact (`/tmp/x`, owner action); counter-image tests 128/1/0 is a real regression from #80, fixed in this PR. Section 6. Repeat at `<COMMIT>` |
| B5 support | **new, offline** | `e1/owner/owner-approval-precheck-e1.sh` (section 4) and its tests `tests/e1/precheck.sh` (73/0/0) |

Status of 2026-12-08 (run day, RUN 1208-1500; owner facts relayed on [#70](https://github.com/jlaska/herdrnetes/issues/70), [#72](https://github.com/jlaska/herdrnetes/issues/72#issuecomment-7520862157)). Nothing later than B8 is recorded here.

| Checklist item | Status | Evidence |
|---|---|---|
| B3: D2 owner checklist | **posted, with the item 4 caveat** | [#72 comment](https://github.com/jlaska/herdrnetes/issues/72#issuecomment-7520862157). Item 4 (`membership-removed`) was incomplete as attested: the Herdr service account's membership was not removed (found at B7). The owner accepted this for E2 under OD-9g (b) ([#70](https://github.com/jlaska/herdrnetes/issues/70#issuecomment-7522089144)) |
| B4: `allow_driver_config` disabled | **yes** | owner read-only check, 2026-12-08 ([#70](https://github.com/jlaska/herdrnetes/issues/70#issuecomment-7521787958)); see FIND-106 for the related ConfigMap observation |
| B5: approval record | **written; pre-check ok** | `approval-precheck: ok` from a clean checkout at `901a3b4` |
| B6: offline regression at `901a3b4` | **all match** | E1 863/0/0, D2 685/0/0, D1 1739/0/2, scan 80/0/0, counter-image self-test 49/0/0, counter-image tests 130/0/0, pre-check 73/0/0 |
| B7: operator access | **verified** | `sandbox list` rc=0, no sandboxes; `member list` shows exactly one member, the Herdr service account (role `user`); the operator principal lists without a membership ([#70](https://github.com/jlaska/herdrnetes/issues/70#issuecomment-7522089144)) |
| B8: dry run | **pass (isolated; see FIND-106)** | rc=0, nothing executed, 0 refused, no STOP, 340 transcript lines, identical to the golden except 3 site-parameter values |

R1 log lag (FIND-110, 2026-12-09; owner-approved semantics, offline): RUN 1209-1300 STOPped at `r1pre` for the counter sandbox (`fail:policy-denial-record-example.com-count-0`, the probe itself blocked). Each R1 check still runs its probe once, but if the single logs read lacks a record for some destination in the check's window, only the logs are re-read every 2 s for up to 10 s after the first read (each read keeps its client timeout, so the worst case is 10 s plus one client timeout, and a timeout STOPs through the cli-timeouts rule); the verdict is computed once on the final read, and a record still absent at the bound STOPs as unverified (no further retry). Not live-verified (impl-e1 round 13).

Not verified, and not verifiable offline: everything listed in `e2-authorization.md` "Not verified live".

## 2. Owner: D2 closeout (B3, OD-9g b). All seven items are required for E2

The approval record's `d2_owner_checklist_complete` must list all seven items. The harness refuses a partial list. Item 7 (CLI logout) is
optional in the D2 checklist, but it is **required** for E2: B7 then logs in again. The source of the items is
[`owner-audit-checklist.md`](../../../exp-008/stage-d/d2/reports/owner-audit-checklist.md). As of 2026-12-07 no owner evidence for them is
recorded on #39, #68 or #72.

Do these in your own terminal or consoles. Post **one** comment on #72 with only the sanitized facts in the right-hand column: no key text,
key id, password, user or principal identifier, UUID, address or hostname. The agent then updates the checklist statuses from that comment in
a docs PR and does not reinterpret them.

| # | Owner action | Post on #72 (sanitized) |
|---|---|---|
| 1 | Console: revoke the dedicated D2 API key (RUN 1204-0645) | `1 key revoked: yes, <date>` |
| 2 | Console: usage for 2026-12-04 16:00Z to 21:40Z for that key | `2 spend: $<amount>, <n> requests` (harness estimate was $0.0108; over $1.60 or $5 must be stated) |
| 3 | Authentik: delete the app password behind `exp008d-d1-oidc` (a login with it fails) | `3 app password removed: yes, <date>` |
| 4 | Remove the `exp008d` memberships granted for D2 (operator and Herdr service account) | `4 memberships removed: yes, <date>` |
| 5 | Read the gateway StatefulSet `metadata.generation`, `status.observedGeneration` and readiness yourself (read-only `kubectl get statefulset -o jsonpath=...` in the gateway namespace from your site file) | `5 generation <g>/<og>, ready 1/1` (agent tally was 15 before, after and later) |
| 6 | Compare the D-T8 (vii) tally (55 lines, 53 attributed, 2 excluded `sandbox_jwt`) with the gateway log for the D2 window; map principals privately | `6 counts match: yes` or the differing counts; `mapping confirmed: yes/no` |
| 7 | Log out the isolated operator CLI in `$HX/home` (or remove its cached session) | `7 cli logged out: yes, <date>` |

Then the attestation value is exactly
`key-revoked,spend-confirmed,authentik-app-password-removed,membership-removed,gateway-generation-checked,t8-vii-counts-recorded,cli-logged-out`.
Closing these items does **not** change the preserved D2 verdicts: the STOP at D-T8 (v), `restoration=NOT-CLEAN`, and M6 NOT DEMONSTRATED.

## 3. Owner: pre-authorization checks

1. **`<COMMIT>`.** It is the main commit you will check out to run E2. If you merge this PR first (recommended, because it adds the pre-check),
   `<COMMIT>` is its squash commit. Otherwise it is `efc8bf9`. The pre-check is not present there, so it cannot be run at `<COMMIT>`, and
   the B5 requirement to run it (in `e2-authorization.md` at this PR) does not exist at `efc8bf9`. The harness binds `revision` to the
   checkout's `HEAD`, so run every step from a clean checkout at exactly `<COMMIT>`. Untracked files under `e1/` and tracked changes under
   `experiments/exp-008` or `experiments/exp-009` are refused.
2. **B4.** By your own read-only means, confirm that the gateway setting `allow_driver_config` is disabled. Record `B4 allow_driver_config
   disabled: yes` on the E2 issue. If it is enabled, do not proceed.
3. **OD-9g (a).** Nothing for you to do. `pre` verifies the clean baseline of workspace `exp008d` (no sandbox, provider or profile from
   earlier runs; under `carry_from` exactly the carried provider and the D2 profile may be present, and the provider must be) and STOPs otherwise. To avoid spending a RUN on a predictable failure, check with the same calls B7 lists, after B7.
4. **Site file.** If you edit `$HX/site-d1.env` for any reason (for example `CRED_SECRET`, which must name the Secret you create at B12), do
   it **before** writing the approval record. The record binds the file's sha256.
5. **Host canary.** Move or delete `/tmp/x` (your file, dated 2026-12-05). The D1 suite uses that fixed path as an injection canary, and its
   presence fails B6 (section 6).
6. **Stale records.** `$HX/owner-approval-d2` and the D1 records are never read by E1. You may leave them; E1 reads only
   `$HX/owner-approval-e1`.

## 4. Owner: the approval record (B5) and its offline pre-check

Write `$HX/owner-approval-e1` (`HX=$HOME/.cache/hxd`), mode 0600, ASCII, one `key=value` per line, every key exactly once and in any order,
ending with a newline. The first line is the header. Fill in the `<...>` values (`<RUN>` in four places, plus `<COMMIT>`, the context, the
kube-system pin and the site file's sha256). Everything else is fixed by `<COMMIT>`, and the harness
refuses any other value.

```
E1-approved-by-owner
run=<RUN>
revision=<COMMIT>
context=<CTX, exactly as your site file sets it>
kube_system_uid=<PIN_KUBE_SYSTEM_UID, exactly as your site file sets it>
site_sha256=<sha256sum < $HX/site-d1.env | cut -c1-64>
workspace=exp008d
scope=pre,apply,net,idp,herdr,scan0,create-b,create-a,attach,r1pre,t4a,t5b,t4b,t8,cleanup,final,report
events=D-T4a,D-T5b,D-T4b
img_ha=ghcr.io/jlaska/herdrnetes-herdr@sha256:10f5f46bc1073dcceb9cc589a7156c4ea28442ca7571ff8b400f161c05ef0e51
img_hb=ghcr.io/jlaska/herdrnetes-herdr@sha256:86a908aac3b7edfceb70b07a3aa39aba2ce932201eca472d176f89d4f69985a6
img_hb2=ghcr.io/jlaska/herdrnetes-herdr@sha256:6fe2af925e8420c0fcbe25fe5e14e28590c28b6c6b6c92558baf7f2bb9ef66c3
agent_img=ghcr.io/jlaska/herdrnetes-exec@sha256:b70f90a6fc045d45cdef4642e00fa188c167b95a976cfac2f7fea73de9ff4f18
counter_img=ghcr.io/jlaska/herdrnetes-exec@sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c
provider=exp008d-<RUN>-anthropic
profile=claude-code-exp008c
carry_from=none
d2_owner_checklist_complete=key-revoked,spend-confirmed,authentik-app-password-removed,membership-removed,gateway-generation-checked,t8-vii-counts-recorded,cli-logged-out
budget_usd=2
stop_usd=1.60
console_cap_usd=5
step_sleep=2
steps_max=250
wall_max_s=21600
h_a_approved=1
sa_sandbox=exp008d-<RUN>-a
sa_role=agent
sa_expected_key_form=placeholder
sa_expected_exe=/usr/local/bin/claude
sb_sandbox=exp008d-<RUN>-c
sb_role=counter
sb_expected_key_form=absent
sb_expected_exe=/usr/bin/bash:/usr/local/bin/counter.sh
```

Write `d2_owner_checklist_complete` only when all seven items in section 2 are actually done. It is your attestation, and the harness cannot
verify it.

**`carry_from` (round 12; owner decision 2026-12-09; 32 keys in all).** Always present. `none` is the template above (the run's own provider, created at B15). To reuse the provider and profile left by an
earlier RUN (for example `1208-2000`), set both lines below and change nothing else:

```
provider=exp008d-<carry_from>-anthropic
carry_from=<carry_from>
```

`<carry_from>` is `MMDD-HHMM` of the earlier RUN, never the current RUN. The harness refuses every other combination, at the offline pre-check and live: `record:mismatch-carry_from` (malformed, or equal to the RUN),
`record:mismatch-provider` (carry with any provider other than `exp008d-<carry_from>-anthropic`; `none` with any provider other than `exp008d-<RUN>-anthropic`), `record:missing-carry_from`, `record:duplicate-carry_from`.
Under carry the steps differ as follows. B12: recreate the Herdr Secret from your saved file (your own script, outside the repository). B15 is skipped: the provider and profile already exist; run
`owner-provider-e1.sh <carry_from> list` and check both names are listed (the harness verifies them at `pre` and `scan0` and STOPs with `fail:carried-provider-absent` otherwise). B25: delete them with
`owner-provider-e1.sh <carry_from> delete` (that script reads no evidence tree for `list` or `delete`, so it works after the earlier RUN was cleaned up), then `list`. B27: revocation as usual, at the end.
`pre` prints `baseline=clean` and records `carried=provider:exp008d-<carry_from>-anthropic,profile:claude-code-exp008c`; `final` records `carried-deleted` (expected) or `carried-present` (INCOMPLETE, pending your deletion).
The earlier RUN's global STOP rule is unchanged: it gets only `cleanup`, `final` and `report`.

**`<RUN>`** is `MMDD-HHMM`, chosen by you, and is the same in the record, the authorization text, every harness call and the owner provider
script. It names the run namespace, the two sandboxes and the provider. Pick it when you are ready to start. The OD-7 control
`wall_max_s=21600` limits the run once it has started, not the gap before it.

**Offline pre-check (required before you post part A).** Run it from the checkout at `<COMMIT>`:

```sh
experiments/exp-009/e1/owner/owner-approval-precheck-e1.sh <RUN>
# expect exactly: approval-precheck: ok
```

Run it **in the same shell environment you will use for the live steps**. The live harness reads `CTX`, `KUBECTL_BIN`, `OPENSHELL_BIN` and
`D1_WORKSPACE=exp008d` from the environment at start-up, before it sources the site file. It refuses to start if a credential-like variable is
set (`SSH_AUTH_SOCK`, `ANTHROPIC_*`, `OPENAI_*`, `CLAUDE_*`, `GH_*`, `GITHUB_TOKEN`). `pre` also refuses a leftover `IDP_CIDR` or
`IDP_CIDRS` export, which belongs to the `idp` step only, and refuses a `KUBECTL_BIN` or `OPENSHELL_BIN` that is not an absolute path to a regular executable file (checked again after the site file), and the run must use `$HOME/.cache/hxd`, so `HX_D1` must be unset. The pre-check
reports each of these as an `env:*` code. Run it from your own terminal. Inside an agent session, the `CLAUDE_*` variables trip the
credential check, and it correctly reports `env:credential-like-variable-set`.

The pre-check copies the site file and the record (`cp -p -P`, after checking that both are regular files owned by you) into a temporary
0700 directory. In live mode, it then runs the harness's own start-up code: `d1_init`, `e1_init`, the site-parameter region (sourcing the site
file, as live does), and the OD-7 check. It stops after the live gate function `e1_approval_gate` and never runs a step. Those functions run no
cluster or gateway command. As extra guards, the pre-check sets `KUBECONFIG=/dev/null`, and the temporary directory holds no operator CLI
session. Nothing under `$HX` is written. It prints only `ok` or one reason code, never a value. The codes come from three places:
- the live start-up refusals: `env:*`, `site:*`, for example `site:CRED_SECRET-unset`, `site:placeholder-value`,
  `site:placeholder-herdr-digests`, `env:kubectl_bin-openshell_bin-must-be-absolute-executable-files`;
- the gate itself: `record:*`, `src:*`, for example `record:mismatch-site_sha256`, `src:tracked-changes-exp009`;
- the pre-check's own file checks: `file:*`.

Fix the cause and re-run until it prints `ok`. Re-run it after any change to the environment, the site file, the record or `HEAD`. It cannot
check what only the live steps measure: the live kube-system UID, cluster reachability, the clean baseline of `exp008d`, the operator CLI
session, earlier-attempt STOPPED/done-* markers, and everything after start-up. It runs the start-up with `stagee1.sh`'s shell options, readonly declarations, exports and positional parameters in `stagee1.sh`'s order; its tests are `experiments/exp-009/tests/e1/precheck.sh`, which compare that state and the resulting refusals with `stagee1.sh --live` itself.

## 5. Owner: the authorization (part A)

1. Copy part A of [`e2-authorization.md`](e2-authorization.md) at `<COMMIT>`. Replace `<RUN>`, `<COMMIT>` and `<COUNTER_DIGEST>`
   (`sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c`, from the pin). Delete the DRAFT line only when no `<...>` is left.
2. Post it on the E2 issue (or on #70 if none has been opened), together with your B4 note and a link to your #72 checklist comment.
3. Only then does the run-day sequence begin: B6 at `<COMMIT>`, B7 access provisioning, B8 dry run, B9 `pre`, and so on, exactly as part B
   orders them, including the global STOP rule and the owner-only steps B11 (approve the measured `/32` set), B12, B15, B25, B27 and B28.

An agent does not start any `--live` step until your posted authorization names the RUN and the commit it is working from.

## 6. B6 offline regression at `efc8bf9` (observed)

Agent run of 2026-12-07: a clean detached worktree at `efc8bf9`, `env -i` with an explicit PATH, the suites one at a time. The worktree was
removed afterwards and left no tracked change. The D1, D2 and E1 goldens are byte-identical.

| Suite | Observed | Expected | Disposition |
|---|---|---|---|
| `experiments/exp-009/tests/e1/run.sh` | 863/0/0 | 863/0/0 | match |
| `experiments/exp-008/stage-d/tests/d2/run.sh` | 685/0/0 | 685/0/0 | match |
| `experiments/exp-008/stage-d/tests/d1/run.sh` | **1739/1/2** | 1739/0/2 | **host artifact, not a harness result.** The failing check is `[ ! -e /tmp/x ]` after the IDP_CIDRS injection cases (`tests/d1/run.sh`, "shell syntax in IDP_CIDRS was executed"). On this host `/tmp/x` predates the run: it is a 70,669-byte file of the owner's with mtime 2026-12-05. The probe `$(touch /tmp/x)` would leave a 0-byte file or bump the mtime, and neither happened. The agent did not read or delete the file. Owner: move or delete `/tmp/x`, then re-run D1 at `<COMMIT>`. The fixed canary path is a latent test weakness, recorded here and not changed, because D1 tests are preserved |
| `experiments/exp-008/stage-d/tests/d1/scan.sh` | 80/0/0 | 80/0/0 | match |
| `experiments/exp-009/counter-image/validate.sh --self-test` | 49/0/0 | 49/0/0 | match |
| `experiments/exp-009/counter-image/tests/run.sh` | **128/1/0** | 129/0/0 | **real regression on main, fixed in this PR.** The guard "no file in this directory names a new herdrnetes-exec digest" admitted only the EXP-006 base. #80 then added the verbatim REVALIDATED line (README "Revalidation run 47888419080"), which names the pinned digest in full. The README evidence is unchanged. The guard now also admits exactly the digest pinned in `e1/k8s/sandbox-counter-e1.env` (one added check, so the count is 130/0/0 at this branch). Any other digest still fails, confirmed by a negative control |

Repeat B6 at `<COMMIT>` on run day. Expected there, with this PR merged: E1 863/0/0, D2 685/0/0, D1 1739/0/2 (once `/tmp/x` is gone),
scan 80/0/0, counter-image self-test 49/0/0, counter-image tests 130/0/0, pre-check `tests/e1/precheck.sh` 73/0/0.

## 7. FIND-106 (proposed): the B8 dry run shares the live evidence tree (agent-generated; offline analysis; plus an owner observation)

**Defect (runbook, not harness code).** B8 in `e2-authorization.md` runs `$E1 <RUN> all` (dry run) and B9 runs `$E1 --live <RUN> pre` with the same RUN.
Both use the evidence tree `$HX/run-e1/<RUN>/e` (`d1_init`, `HX=${HX_D1:-$HOME/.cache/hxd}`), and `once()` in `experiments/exp-008/stage-d/d1/lib.sh:64`
writes `done-<step>` in every mode. A dry run as written therefore marks `pre` done, and the live `pre` fails "pre already ran (single attempt)", which
ends the RUN under the global STOP rule. Hypothesis from reading the code; the dry run as written was deliberately not executed against the live tree.

**Observed mitigation (agent, 2026-12-08, B8).** The dry run used `HX_D1` set to a throwaway directory seeded with copies of the owner's site file and gateway
inputs (as `tests/e1/run.sh` does with fixtures), `KUBECONFIG=/dev/null`, and PATH-shadowed `kubectl` and `openshell` touch-files. Result: rc=0, nothing
executed, 0 refused, no STOP, 340 transcript lines, identical to the golden except 3 site-parameter values (credential Secret name, gateway registration
name, probe host). Without a site file in the throwaway base, render refuses on metadata name, endpoint, issuer and audience; that is a dry-run-only artifact.
The live evidence tree was not touched.

**Proposed corrected B8 invocation.** `HX_D1=<throwaway dir seeded with copies of $HX/site-d1.env and the gateway inputs> KUBECONFIG=/dev/null
PATH=<dir with touch-file kubectl and openshell first>:$PATH $E1 <RUN> all`, then compare `transcript.txt` with `tests/e1/golden`, expecting only the
digest and site-parameter values to differ. B9 then runs with the real `HX`. No part A text is changed by this proposal.

**Owner observation (read-only, 2026-12-08).** The live gateway ConfigMap shows `allow_driver_config = false` and `workspace_mode = "shared"`. This answers
part of the EXP-009 E0 unresolved read-only facts (`docs/experiments/09-multi-sandbox.md`: live `workspace_mode` and `allowDriverConfig`; the Kata handler
remains for the E2 preflight).
