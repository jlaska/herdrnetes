# EXP-009 E1 offline implementation report (agent-generated)

**Offline only.** Nothing was run against a cluster, gateway, credential or model. These are stub results, not live evidence; no
requirement or ADR changes. Issue [#79](https://github.com/jlaska/herdrnetes/issues/79); design `docs/experiments/09-multi-sandbox.md`.

## Base

- Built on #68 (hardened D2, `c45def3`; #68, #69 and #78 are now squash-merged to main as `c42bfe6`, `5ec3d4d`, `e59ac5b`, so PR #80 is no longer stacked: strict node-clock validation `d2_clock_verdict`/`d2_window_verdict`, write-once restoration verdict
  and `restoration-final-<k>`). E1 calls these D2 functions; it does not copy them.
- Files: `e1/stagee1.sh`, `e1/lib-e1.sh`, `e1/README.md`, `tests/e1/run.sh`, `tests/e1/stubs/{kubectl,openshell}`,
  `tests/e1/golden/dry-all-transcript.txt`, and (round 7) `e1/owner/owner-provider-e1.sh`. **No file under `experiments/exp-008` is modified.**

## Environment

Fedora Linux 7.3.6 (x86_64), GNU bash 5.3.9, GNU coreutils `timeout` 9.12, jq 1.8.2, Python 3.13.16 (system, stubs only), uv 0.13.6
(Homebrew; `d2metrics.py` and the YAML scope check run through `uv run --offline`), shellcheck 0.11.0.

## Commands

All suites run under `env -i` with `KUBECONFIG=/dev/null` and the Homebrew uv on PATH (the mise uv shim fails under `env -i`):

```
cd experiments/exp-009
env -i HOME=$HOME PATH=/home/linuxbrew/.linuxbrew/bin:/usr/bin:/bin KUBECONFIG=/dev/null bash tests/e1/run.sh
cd ../exp-008/stage-d
env -i HOME=$HOME PATH=/home/linuxbrew/.linuxbrew/bin:<shellcheck dir>:/usr/bin:/bin KUBECONFIG=/dev/null bash tests/d2/run.sh
env -i ... bash tests/d1/run.sh
env -i ... bash tests/d1/scan.sh
```

## Round 7 (owner-procedure corrections; offline only, nothing live)

| # | Change | Rationale | Tests |
|---|---|---|---|
| 1 | New owner-run script `e1/owner/owner-provider-e1.sh`, derived from the D2 owner script (exp-008 untouched). Only the header, the HERE path (`../../../exp-008`), the S0 gate path (`$HX/run-e1/$RUN/e/obs/scan-S0.verdict`), a second gate requiring `obs/baseline-check.txt` to hold the exact line `baseline=clean` (OD-9g a) and the prompt text (names the dedicated EXP-009 E2 key) differ. `e2-authorization.md` Part A and B15 now name it. | The D2 script gates `create` on `$HX/run-d2/<RUN>/e/obs/scan-S0.verdict`, but E1 writes `$HX/run-e1/<RUN>/e/` (`D1_RUNDIR=run-e1`): under E1 the gate would always refuse, or be satisfied by an unrelated D2 run's evidence. Provider `exp008d-<RUN>-anthropic` and profile `claude-code-exp008c` match `D2_PROVIDER`/`D2_PROFILE` in the E1 harness. | Section 11: executable, `bash -n`, `shellcheck -S error`; the code diff against the D2 script (comments removed) pinned to exactly the intended lines; five key-handling lines byte-identical; no `run-d2`; gate paths; HERE resolves to exp-008 and the Stage C profile exists; provider/profile names equal the harness values; refusals with a temporary HOME (usage rc 2, no `site-d1.env` rc 1, unpinned CLI `CLI sha256 mismatch` rc 1). The S0/baseline gate itself is not executed offline: it sits after the pinned CLI sha256 check, which I did not reorder (the real CLI is not available to the test), so it is covered by the pinned diff. |
| 2a | Procedure order (credential rule superseded by 7b/7c: app password revocable after cleanup, ALL memberships and the CLI session held until a complete `final`): owner deletes provider and profile (`delete`, then `list`), agent `final`, THEN the owner's remaining credential cleanup (membership removal, CLI logout), owner confirmation record, `report`, publication. Part A, Part B (renumbered B1-B30), the global STOP rule, README and the `e1_owner_outstanding` comment updated. Console key revocation, spend and audit counts may follow the provider deletion. | Dependency analysis (below): `final` lists through the operator CLI; the old order (B24 credential cleanup before B25 `final`) would run it unauthenticated, record listing failures and, because the report uses the latest `restoration-final-<k>`, let it supersede a valid earlier record. | Documentation only; the mechanical guard below is tested. |
| 2b | `e1_final_probe`, called by `e1_step_final` after the sealed-verdict check and before the residue inventory or any k is claimed: one `O sandbox list --workspace "$WS"` (the residue inventory's form). rc != 0, an error/authentication/expiry/connection keyword on stderr, or an error-message line shape on stdout (see round 7b) refuses with `final refused: operator CLI listing failed (authenticated inventory must precede operator credential revocation and logout); nothing recorded` (exit 4, no STOPPED entry: repeatable). A client timeout (rc 124/137) STOPs. kubectl listing semantics are unchanged (a failed PV listing at `final` still records INCOMPLETE). `final` is not in the dry-run `all` loop and the probe returns at once in dry-run. | Fail closed: nothing is recorded and earlier records are untouched. | Section 11: failing `sandbox list` and an Unauthenticated message with rc 0 (stub knob `fail-sandbox-list` content `unauth-rc0`) each refused rc 4 with the named reason, no `inv/final-*`, no `restoration-final-*`, no STOPPED, sealed verdict untouched, nothing deleted; positive path writes `restoration-final-1` (`matches-pre`); a later refused final leaves `restoration-final-1` and `inv/final-1` unchanged and the report keeps using it; repeatable (`restoration-final-2`). The timeout branch is not exercised offline. |
| 3 | Owner access provisioning for E2 (superseded by 7b: provisioning is now B7 and B5 is the approval record; B12 and B15 expanded). | OD-9g (b) requires the D2 credential cleanup (including app password removal, membership removal and CLI logout) before E2, but the old checklist then never provisioned what E2 needs before `pre`: a fresh operator CLI login in `$HX/home`, the membership, a new dedicated short-lived app password and Secret, a new dedicated Console key. The gap was real. The steps are owner-only and revoked again in the post-`final` cleanup (B27). | Documentation only. |
| 4 | Reconcile with merged main: README, this report and `e2-authorization.md` no longer say #68 is unmerged or #80 is stacked. B1 requires #80 and #81 merged plus the counter pin commit; B2 and the counter-image prerequisite refer to `experiments/exp-009/counter-image/validate.sh` on main (after #81 merges). Nothing owner-only is marked done. | #68, #69, #78 are on main. | Documentation only. |

**Credential and listing dependency (item 2).** The operator CLI (`O`) runs as `env -i HOME=$HX/home XDG_CONFIG_HOME=$HX/home/.config <pinned CLI> -g exp008d ...` (`d1/lib.sh:230`, `d2/lib-d2.sh:82`): it uses only the cached OIDC token in that isolated home, no environment secret. SECURITY-PREREQS.md (Q1.5, Section 4) and `d2/reports/owner-audit-checklist.md` item 7 describe the cached interactive operator session there, and without it every command stops with "OIDC credentials are missing". A named-workspace listing needs workspace membership for a non-admin principal (SECURITY-PREREQS 4.3; owner-audit-checklist item 4 speaks of the operator's `exp008d` membership), and d1-setup.md section 5.2 records the owner's session as `OpenShell Admins`, so the repository does not settle whether the listing needs the membership or only the session; the procedure therefore keeps both until `final` completes. The Authentik app password belongs to the service account `herdrnetes-exp008d` whose credential Secret the Herdr pod uses (d1-setup.md section 3, PROTOCOL.md item 3); it is not read by the harness's operator listings. The owner-audit-checklist labels it the "static operator credential for the gateway IdP login", which is ambiguous, and it may be revoked right after `cleanup` (7b/7c); all memberships are held until a complete `final`. The Console key and spend do not touch the gateway or the CLI.

### Round 7b (two independent reviews of `92125ac`: no blocker)

| Item | Disposition |
|---|---|
| C-SF1 probe patterns | Fixed. stdout and stderr are captured separately. Refuse on rc != 0; on a keyword (`error`, `unable`, unauthenticated, unauthorized, forbidden, permission denied, not member, credentials are missing, auth_failed, plus the C-SF2 set) anywhere in STDERR; on STDOUT only the message shapes `^(error\|Error\|ERROR)[: ]`, `^(unable\|Unable) to ` and `^OIDC credentials are missing`. Tests: rows named `error-svc`, `unable-x`, `forbidden-ws-sbx`, `my-unauthorized-sbx` and every other keyword pass; an empty listing passes; rc != 0, rc 0 with the auth error only on stderr, the documented OIDC message and the Unauthenticated message refuse. |
| C-SF2 stderr set | Widened with `expired`, `failed to refresh`, `oidc`, `unavailable`, `could not connect`, `connection refused`, `deadline`, `login`. A false refusal is recoverable (the owner re-establishes the session and the agent re-runs `final`; nothing is recorded). The SECURITY-PREREQS 1.8 renewal warning on a still-valid token therefore also refuses: accepted as fail-closed and recoverable. Documented in the code comment. |
| C-NIT3 | Each attempt writes `obs/final-probe-<n>.txt` (rc, stdout, stderr); earlier attempts are never overwritten (tested). |
| C-NIT4 | After a refused `final`, `obs/residue.txt` is byte-identical (cksum), and the whole `inv/final-1` directory is compared with a snapshot by recursive diff. The source-text grep test was dropped in favour of the behavioural probe tests. |
| D-SF1 | `stagee1.sh` header for `final` now states the new order. |
| D-SF2 | Checklist reordered: B5 is the approval record and `site-d1.env`; B7 is the owner access provisioning and check, after `site-d1.env` exists and before `pre`. B7 verifies the call `pre`/`final` use (`sandbox list --workspace exp008d` through the isolated operator CLI) and `workspace member list --workspace exp008d`, in the owner's terminal; `owner-provider-e1.sh <RUN> list` is stated not to be that check. |
| D-SF3 | B7 and B12 name the principals: the Herdr service account `herdrnetes-exp008d` (`user` membership needed for attach) and the operator principal (membership only if it is not an admin; the repo does not settle it). |
| D-NIT4 | Rule stated in Part A, the STOP rule, B24, B25, B27 and the README: only the operator CLI session and the membership its listings use are held until a complete `final`; the service-account app password (and its membership, unless the owner finds the operator listing depends on it) may be revoked right after `cleanup`, once the namespace and Secret are gone. |
| D-NIT5 | Covered by D-SF2. |
| D-NIT6 | Older round tables are marked as using pre-renumbering B-numbers; B25 notes that `delete` printing "provider delete failed (record it)" after a STOP before OC-3b is expected and is recorded as "never created". |

Nothing was disputed.

### Round 7c (re-reviews of `cb07edb`: no blocker, no code SHOULD-FIX)

| Item | Disposition |
|---|---|
| NIT A | stdout shapes are now `^[[:space:]]*(error\|Error\|ERROR):`, `^[[:space:]]*(unable\|Unable) to ` and `^[[:space:]]*OIDC credentials are missing` (a colon cannot occur in a sandbox name). Tests: rows named `error`, `Error` and `error-svc` pass. |
| NIT B | A stub variant prints an indented `  Error: status: Unauthenticated` with rc 0; the probe and a full `final` refuse it. |
| NIT C | The broad stderr set is kept. "Not verified live" items added to `e2-authorization.md` and the README: the real CLI's stderr on a healthy `sandbox list` is unverified; a routine matching banner would make `final` refuse and must be re-examined via `obs/final-probe-<n>.txt`. |
| SF1 | Rows 2a and 3 above are marked superseded by 7b/7c with current numbers (provisioning B7, approval record B5); the dependency paragraph no longer says the app password is revoked after `final`. |
| NIT 2 | One conservative rule everywhere (Part A, STOP rule, B24, B25, B27, README, code comment): the service-account app password may be revoked right after `cleanup`; ALL exp008d memberships (service account's and operator's) and the operator CLI session are held until a complete `final`, then removed at B27 with the CLI logout. |
| NIT 3 | B7 now cites d1-setup section 3 step 6 (the member add) and section 6.2 (workspace membership); both verified in the file (there is no 5.6). |

Round 7 counts: E1 860/0/0 after round 7c (853 after round 7b, 819 after round 7; baseline 769/0/0 at `03e4068`), D2 685/0/0, D1 1739/0/2, scan 80/0/0, run sequentially under `env -i`. The D1, D2 and E1 goldens are unchanged (`git status` shows no golden modified); `git diff agent-https/main -- experiments/exp-008` is empty. One environmental note: the D1 suite asserts that `/tmp/x` does not exist; a stray file of that name (not created by this work) made that single assertion fail once, and D1 was re-run with the file moved aside and restored.

## Round 8 (2026-12-05: #81 merged; counter-image publication readiness; offline only)

- **Main merged.** #81 is squash-merged to main as `d7cfc4d73e39da554f26a2d8bcb6764807f699c1`, the approved publication `SOURCE_SHA`. Main was merged
  into this branch at `2e18a84` without conflicts or history rewrite. The diff against main is the same 11 files under
  `experiments/exp-009/{e1,tests/e1}`, and `git diff d7cfc4d HEAD -- experiments/exp-008` is empty. The `experiments/exp-009/counter-image/` tree
  at `d7cfc4d` is identical to #81's reviewed head `4652ad1`.
- **Reconciled (documentation only).**
  - The README, the comment in `k8s/sandbox-counter-e1.env` and `e2-authorization.md` no longer say #81 is unmerged. This supersedes round 7
    row 4's "after #81 merges".
  - B1 now requires #80 and the counter pin commit; #81 is already on main.
  - The counter-image prerequisite names `SOURCE_SHA` `d7cfc4d` and the one-line install diff, and says the published digest is pulled
    anonymously.
  - B3 states that the checklist marks item 7 (CLI logout) optional, but the approval record's `d2_owner_checklist_complete`
    (`lib-e1.sh`) requires all seven, so it is required for E2. It also states that no owner evidence for any item is recorded on #39, #68
    or #72.
- **The counter pin is not changed.** `E1_COUNTER_IMG` is still the marked placeholder. The image is not published yet: the tag
  `exp009-counter-py1` returns `manifest unknown` anonymously, and the workflow is not installed.
- **Pre-publication checks at `d7cfc4d`:** `validate.sh --self-test` 41/0/0, including the D2 parser drift pin; `counter-image/tests/run.sh`
  92/0/0.
- **Review.** One independent Sonnet reviewer covered the owner publication instructions, the agent's post-publication gate script and
  this reconciliation. No blocker. The confirmed SHOULD-FIXes are applied:
  - the gate requires `PASS 37 / FAIL 0 / SKIP 0`, not only exit 0;
  - the gate requires a clean, pinned validation checkout;
  - podman pulls use an explicit empty `--authfile`;
  - the local digest is checked;
  - the owner instructions cover README approval step 5's records and say "set or confirm PUBLIC";
  - the B3 wording is corrected.
- **Counts at `2e18a84`** (sequential, `env -i`): E1 860/0/0, D2 685/0/0, D1 1739/0/2, scan 80/0/0. D1's first run was 1739/1/2: the only
  FAIL was the known stray `/tmp/x` assertion (`tests/d1/run.sh:1160`). D1 was re-run with the file moved aside, and the file was
  restored with sha256 and stat unchanged. The goldens are unchanged. The round 8 edits that follow are comment and documentation only;
  the suites run again after the pin commit.

## Round 9 (2026-12-07: counter digest pinned after owner recovery path A; offline only)

- **Owner decisions in force.** Recovery path A (2026-12-07, #79) is a one-time revalidation of `sha256:1887e03a…a57c` only. It waives
  no gate. Run 47838397641's DO NOT PIN verdict and run 47873397314's stop are preserved.
- **Run verified (read-only).** The owner-dispatched `exp009-counter-revalidate` run 47888419080 used the workflow file at `98ad5aa`.
  That file equals the proposed file at `0b44804` except `SOURCE_SHA` (`0b448042…5098`). The run used ref `main`, and every step
  succeeded. Observed:
  - image id `00b36b64…6ac3`;
  - the added layer does not touch `/etc/mtab`;
  - `validate.sh --engine docker` gave 37/0/0;
  - the summary has `REVALIDATED` for this exact digest.

  Both workflows are `disabled_manually`. `validate.sh` at `0b44804` is identical to `39061b9`.
- **Agent podman gate.** Clean detached checkout at `0b44804`, anonymous with an empty `--authfile`:
  - the tag still resolves to the digest;
  - the manifest bytes hash to it;
  - the config and the podman image id are `00b36b64…6ac3`;
  - `validate.sh --base <EXP-006 digest> <digest>` gave **37/0/0**.
- **Main merged** (`98ad5aa`) at `3bda707`, without conflicts or history rewrite.
- **Pin (`ec4a79a`).** `k8s/sandbox-counter-e1.env` now holds the digest and its provenance.
  - Tests: `PUBIMG` added; the env-file check asserts the pinned digest, no placeholder marking, and the provenance strings.
  - A new loader check without test injection reads the pinned digest and the verdict accepts it.
  - Every refusal test (placeholder, tag-only, EXP-006, agent image, record mismatch) is kept. The placeholder is still refused.
  - The E1 golden changed by exactly the S-B `--from` line.
- **Docs (`846fe49`, `ec88311`).**
  - The counter-image README has the revalidation record and the final FIND-105 record.
  - `e2-authorization.md`: B1, B2 and the counter-image prerequisite status; `<COUNTER_DIGEST>` comes from the pin.
  - The E1 README and `docs/experiments/09-multi-sandbox.md` (section 5 item 6 and OD-9f) are updated.
- **Review.** Two independent Sonnet reviews ran, then a focused re-review of the fixes.
  - Pin and tests: no blocker or should-fix. NIT 1 (link the podman-gate record) was applied. The NIT on the commit trailer's model
    name was declined: the trailer follows the session's attribution instruction.
  - Docs: no blocker. All three SHOULD-FIXes were applied: the whole pre-run bullet is marked historical; the installed workflow copies
    are named; item 5 is "prepared in #80", not done on main. The wording NITs were applied.
  - Re-review: no blocker or should-fix. NIT 1 ("is designed to fail closed; no run has shown that case") was applied. NIT 2
    (cosmetic) was not.
  - No finding was disputed except the trailer NIT.
- **Publication scan.** `gitleaks` 8.30.1 over the agent commits found no leaks. A pattern scan of the added lines (home or tmp paths,
  private addresses, internal hosts, token and key shapes) found no match.
- **Counts** (sequential, `env -i`, `KUBECONFIG=/dev/null`):
  - at `ec4a79a`: E1 863/0/0, D2 685/0/0, D1 1739/0/2, scan 80/0/0, counter-image `validate.sh --self-test` 49/0/0,
    `counter-image/tests/run.sh` 129/0/0;
  - E1 again at `ec88311` (comment-only env-file change): 863/0/0.

  D1 ran with the stray `/tmp/x` moved aside; it was restored with sha256 and stat unchanged. The D1 and D2 goldens are byte-identical
  to `b984e8b`, and `git diff main HEAD -- experiments/exp-008` is empty. E1 rose from 860 to 863 for the new pin checks.

## Round 10 (2026-12-08: sandbox names within the gateway limit; offline only, not live-verified)

- **Observed live (EXP-009 E2, RUN 1208-1500, 2026-12-08).** `create-b` STOPPED: the gateway refused `openshell sandbox create --workspace exp008d
  --name exp009e-1208-1500-counter ...` with rc=1, nothing created. The CLI's stderr was, verbatim (its wrapped rendering, two lines):

  ```
  Error:   × code: 'Client specified an invalid argument', message: "name exceeds
    │ maximum length (25 > 19)"
  ```

  The agent name `exp009e-<RUN>-agent` (23 characters) also exceeds 19. D2's `exp008d-<RUN>` (17) worked; the run provider
  name `exp008d-<RUN>-anthropic` (27) was accepted, so the limit applies to sandbox names.
- **Proposed FIND-107 (sandbox-name length; the offline stubs did not model the gateway limit).** The names were derived and checked only
  against their own pattern, and the E1 openshell stub accepted any name, so 863/0/0 E1 tests passed. Status: observed live (one gateway refusal, one RUN);
  fixed offline, not live-verified. FIND-106 is reserved by open PR #85.
- **Proposed FIND-108 (cleanup read of a file that was never written).** After that STOP, `cleanup` printed `.../sbx/counter/obs/pvc-create.txt: No such file or directory`
  from `e1_pvc_gone`: the `2>/dev/null` followed the `<` redirection, so the shell reported the open failure. Cleanup otherwise behaved correctly. Status: observed live; fixed offline.
- **Change.** Names are `e9-<RUN>-a` (agent) and `e9-<RUN>-c` (counter): 14 characters for every valid RUN (`MMDD-HHMM` is 9). Nothing parses names by
  prefix or suffix except `e1_init`, the leftover/third-sandbox greps and the tests; PVC, label, identity-guard and cross-wiring code use the role or the whole name. The role keys, panes and evidence directories keep `agent`/`counter`.
  `E1_SBX_NAME_MAX=19` (one readonly constant) is checked in `e1_init`, in `e1_approval_check` (`record:sandbox-name-too-long-sa_sandbox|sb_sandbox`, found by the owner's offline pre-check), in `e1_bind_check`
  (`fail:sandbox-name-too-long`) and in `_e1_O_create` immediately before the create (refused, rc 97). The cleanup read is guarded and records `pvc_at_create=absent(no create recorded for this sandbox)`.
  The leftover-baseline greps match both the old and the new names. D1 and D2 code, behaviour and goldens are unchanged.
- **Tests.** The E1 openshell stub refuses a `sandbox create` name over 19 characters (rc 1, the gateway's error shape; the literal limit is independent of the harness constant).
  Section 12 of `tests/e1/run.sh` covers the old 25/23-character names (function, create guard, approval record, binding STOP), the stub's refusal end to end, a harness STOP on a gateway refusal its own check did not predict (stub limit lowered), cleanup after a failed create, and boundary RUNs. No existing assertion was changed except the names themselves.
- **Results (offline, `env -i`).** E1 902/0/0 (was 863), E1 approval pre-check 75/0/0 (was 73), D2 685/0/0, D1 1739/0/2, scanner 80/0/0, counter-image `validate.sh --self-test` 49/0/0 and `tests/run.sh` 130/0/0. The E1 golden changed only in the sandbox names (reverse-mapping `e9-<RUN>-a|c` to the old names reproduces the previous golden byte for byte); the D1 and D2 goldens are untouched.
- **Not verified.** Live behaviour of the new names at the gateway, and whether any other gateway limit applies (for example to labels, the default PVC name `workspace-exp008d--<sandbox>`, or other resource names), is unmeasured. The owner must re-accept the new names and reissue the approval record.

## Round 11 (2026-12-09: sandbox names accepted by the pinned image's hn-attach; offline only, not live-verified)

- **Observed live (EXP-009 E2, RUN 1208-2000).** With FIND-107's `e9-<RUN>-a|c` names the creates succeeded, then step `attach` STOPPED. Every pane capture showed:

  ```
  [herdr@herdr ~]$ hn-attach e9-1208-2000-a
  hn-attach: invalid sandbox name
  ```

  and the harness timed out (`attach_to_ready_ms=timeout after=300s last=uncertain basis=not-connected polls=90`). The cause is `experiments/exp-008/stage-d/image/hn-attach:34-37`:
  the name must start with `exp008d-` and the rest must match `[a-z0-9-]{1,40}`. The pre-FIND-107 names (`exp009e-...`) would have failed the same rule.
- **Proposed FIND-109 (sandbox names not accepted by hn-attach; the offline hn-attach stub did not model the rule).** The stub attached any recorded name, so the suites passed.
  Status: observed live (one RUN, all panes); fixed offline, not live-verified. The Herdr image is pinned and unchanged; the harness conforms.
- **Change.** Names are `exp008d-<RUN>-a` (agent) and `exp008d-<RUN>-c` (counter): 8 + 9 + 2 = 19 characters, exactly `E1_SBX_NAME_MAX`. `e1_sbx_name_attach_ok` (prefix `exp008d-`, rest `[a-z0-9-]{1,40}`, referencing hn-attach:34-37)
  is checked at the same four layers as the length limit, after it: `e1_init` (`fail:sandbox-name-not-attachable`), `e1_approval_check` (`record:sandbox-name-not-attachable-sa_sandbox|sb_sandbox`, found by the owner's offline pre-check, which calls it),
  `e1_bind_check` (`fail:sandbox-name-not-attachable`) and `_e1_O_create` immediately before the create (refused, rc 97). The hn-attach rule does not replace the length check; the length reason is reported first.
- **Collision review (the prefix `exp008d-` is shared).** Names in play for RUN `MMDD-HHMM`: E1 sandboxes `exp008d-<RUN>-a|c`; D1/D2 sandbox `exp008d-<RUN>`; run provider `exp008d-<RUN>-anthropic`; run namespace `herdrnetes-exp008d-<RUN>`; workspace `exp008d`;
  default PVC / Sandbox CR `exp008d--exp008d-<RUN>-a|c` (shared-workspace form) or `exp008d-<RUN>-a|c`. Every matcher over these names was audited:
  - Provider name: `^exp008d-[0-9]{4}-[0-9]{4}-anthropic$` (lib-e1.sh create wrapper, D2 `lib-d2.sh` init and create wrapper, baseline `leftover-run-provider`) is end-anchored; `-a` and `-c` can never match it, and it cannot match a sandbox name. The create wrapper checks `${10}` (the provider) only for the agent; the `--name` is checked separately, by exact recorded name.
    `e1_provider_check` (`^exp008d-<RUN>-` over the PROVIDER listing, minus the exact `$D2_PROVIDER`) would flag a provider named like a sandbox; sandbox names never appear in the provider listing.
  - Run namespace: `leftover-run-namespace` and `leftover-pvc` match `herdrnetes-exp008d-` / `workspace-exp008d--`, which the sandbox names do not contain as such; the namespace is selected by the `herdrnetes.io/run-id` label, not by name. A sandbox name (no `herdrnetes-` prefix) cannot be read as the namespace.
  - Leftover/baseline (`e1_baseline_check`): the sandbox and Sandbox CR greps keep `exp008d-[0-9]{4}-[0-9]{4}` (which already covers the D1/D2 `exp008d-<RUN>` form and, as a prefix, the new `exp008d-<RUN>-a|c`), `exp008d--` (CR form), `exp009e-` and the old `e9-<RUN>-a|c`. Leftover E1 sandboxes of the old and new forms and D1/D2 sandboxes are therefore all flagged; new tests cover `exp008d-<RUN>-a`, `exp008d-<RUN>-c` with a status column and the Sandbox CR form.
    A leftover `exp008d-<RUN>-anthropic` appears only in the PROVIDER listing, which has its own anchored check; the sandbox greps are not applied to it.
  - Third-sandbox check (`e1_sandbox_count_check`): was `e9-<RUN>-[a-z0-9-]+` (a name extending the recorded two was caught). With the shared prefix it is `(^|[^a-z0-9-])exp008d-<RUN>(-[a-z0-9-]+)?`, so it also catches the bare D1/D2 sandbox `exp008d-<RUN>` of the same RUN; the recorded two are compared by exact name. A provider name in a SANDBOX listing would also be flagged (fail closed, owner inspection); the real sandbox list does not show providers.
  - Cleanup identity guard: `sbx_identity_guard`/`sbx_discover` (D1, unchanged) compare the exact name (`.name == $SBX`), the recorded sandbox id, the `exp008.run` label and the workspace; delete is sent with the exact recorded name, and the create/get/delete/exec wrapper refuses any name that is not one of the two recorded (`e1_role_of_name`). Only the exact run sandboxes can be deleted. `sbx_discover`'s Sandbox CR count (`grep -c -F $SBX`) and `e1_residue_inventory` (`grep -F $SBX`) are substring matches; `exp008d-<RUN>-a` is a substring of a longer name such as `exp008d-<RUN>-anthropic` or `-ab` only if such a name appears in the Sandbox CR or sandbox listing. That can only add a false "ambiguous" or residue line (owner inspection), never a deletion: the delete decision is the exact-identity guard. `-a` and `-c` are not substrings of each other.
  - Run windows, R1 and cross-wiring: R1 windows, observation scans and `e1_crosswire` bind by the whole recorded name or role (jq `.[1] == $s`, `hn_log_facts`, `e1_role_of_name`), not by prefix. The E1 evidence records start with `run=<RUN> sandbox=<name> role=<role>` and the tests assert them.
  - Goldens and fixtures: the E1 dry-run transcript golden changed only in the sandbox names; D1 and D2 goldens and suites are unchanged.
- **Tests.** The offline hn-attach stub (`tests/e1/stubs/kubectl`) enforces the real rule, written out independently of the harness; it prints `hn-attach: invalid sandbox name` into the pane and starts no attach instance for any other name (the live symptom). The openshell stub keeps its literal 19-character gateway limit.
  Section 12 of `tests/e1/run.sh` adds: `e9-` and `exp009e-` names refused by the check, the stub, the create guard, the approval record and the binding STOP; the new names accepted (exactly 19 characters); a 20-character name refused by length; rest boundaries (40 accepted, 41, uppercase, underscore, empty refused). The baseline tests add leftover E1 sandboxes in the new form. `tests/e1/precheck.sh` adds the attach reasons for the owner's pre-check.
- **Results (offline, `env -i`, shellcheck on PATH).** E1 934/0/0 (was 909), E1 approval pre-check 81/0/0 (was 75), D2 685/0/0, D1 1739/0/2, scanner 80/0/0, counter-image `validate.sh --self-test` 49/0/0 and `tests/run.sh` 130/0/0. The E1 golden changed only in the sandbox names; D1 and D2 goldens, code and the pinned image and `hn-attach` are untouched.
- **Not verified.** Live attach with the new names. Whether other `hn-attach` or Herdr restrictions exist on the name beyond lines 34-37 (read from the pinned source only). The owner must re-accept the new names and reissue the approval record.

## Round 12 (2026-12-09: owner-recorded provider carry-over across RUNs; offline only, not live-verified)

- **Owner decision, 2026-12-09 ([#70](https://github.com/jlaska/herdrnetes/issues/70), stacked on #87).** EXP-009 E2 RUN 1208-2000 STOPped at `attach` (FIND-109, fixed by [#87](https://github.com/jlaska/herdrnetes/pull/87)).
  The global STOP rule stays: 1208-2000 gets only `cleanup`, `final` and `report`. The owner decided NOT to delete provider `exp008d-1208-2000-anthropic` or profile `claude-code-exp008c` and not to revoke the Console key
  or the Authentik app password; the next RUN carries them over. Before this round a new RUN could not: `pre` (OD-9g a) flagged any `exp008d-<RUN>-anthropic` as `leftover-run-provider`, and the agent create required the run's own provider.
- **Design.** One new approval-record key, `carry_from=none|<RUN>` (always present; 32 keys). `<RUN>` matches `^[0-9]{4}-[0-9]{4}$` and differs from the current RUN. `provider` must equal `exp008d-<carry_from>-anthropic` under carry
  and `exp008d-<RUN>-anthropic` under `none`; every other combination is refused (`record:mismatch-carry_from`, `record:mismatch-provider`, `record:missing-carry_from`, `record:duplicate-carry_from`) by `e1_approval_check`, hence by the live gate and
  by the owner's offline pre-check. The bound provider is derived once: `e1_init` reads `carry_from` from the record (`E1_CARRY`, readonly; live only from the record; the offline tests use `$HX/e1-carry-test`, honoured only with
  `D1_TESTING=1`, `KUBECONFIG=/dev/null` and a non-live mode) and E1 overrides the D2 name function `d2_provider_name`, so `D2_PROVIDER` IS the bound provider for every D2/E1 use (create argv, create wrapper, `e1_binding` lines, mid listing check,
  restoration). `experiments/exp-008` is unchanged. `e1_approval_gate` additionally requires the record to still say what start-up read (`record:carry_from-changed-after-init`).
- **Create wrapper.** The agent create still requires exactly one `--provider` right after `--from <agent image>`, equal to the bound provider and matching the end-anchored `^exp008d-[0-9]{4}-[0-9]{4}-anthropic$`; under carry the run's own provider is refused.
- **`pre` (OD-9g a).** Under carry exactly provider `exp008d-<carry_from>-anthropic` and profile `claude-code-exp008c` may be present. `obs/baseline-check.txt` gets `carry_from=<RUN>` and
  `carried=provider:exp008d-<carry_from>-anthropic,profile:claude-code-exp008c` (`profile:none` if the profile is absent; it is not required at `pre`) and still `baseline=clean`. A missing carried provider STOPs with `fail:carried-provider-absent`;
  any other run-shaped provider (the run's own included), and any sandbox, Sandbox CR, namespace or PVC leftover fail as before. With `none` the code path and the file are unchanged.
- **`scan0`.** D2's check (the run's provider must not yet exist) cannot hold under carry, so E1 calls `e1_step_scan0`: unchanged for `none`; under carry the bound provider must be listed (`fail:carried-provider-absent`) and no other run-shaped provider may be (`fail:unexpected-provider`). `e1_provider_check` at create-a likewise flags the run's own provider under carry.
- **Restoration (`cleanup`, `final`).** The carried objects were present at `pre`, so the cleanup-time comparison sees them as matching pre (`carried-as-pre`, recorded in `obs/carried-restoration.txt`; a carried provider already absent at the original verdict is `NOT-CLEAN`, because deletion belongs after `cleanup`).
  At `final`, after the owner's `owner-provider-e1.sh <carry_from> delete`: absent is the expected end state and recorded as `carried-deleted`; present is recorded as `carried-present` and the final verdict is `INCOMPLETE pending-owner-delete=...` (PENDING-OWNER in the report), never a silent pass. The
  `final_accounting=` line gets the suffix `carried=provider:<name>:<state>,profile:<name>:<state>`. Every other row of the provider and profile listings is still compared with pre (any difference is `UNEXPECTED ... changed-besides-carried`, `NOT-CLEAN`). Implemented as E1 wrappers over the kept D2 `d2_names` and `restoration_verdict`; with `none` they delegate unchanged.
- **Owner script.** `owner-provider-e1.sh` is unchanged (key handling byte-pinned). Its `list` and `delete` read no evidence tree (only `create` is gated on the run's `scan-S0.verdict` and `baseline=clean`), so `owner-provider-e1.sh <carry_from> list|delete` works for the carried RUN after that RUN was cleaned up.
- **Owner steps under carry.** B12 recreate the Herdr Secret from the owner's saved file; B15 skipped (run `owner-provider-e1.sh <carry_from> list`); B25 delete the carried provider and profile with `owner-provider-e1.sh <carry_from> delete`; B27 revocation as usual at the end.
- **Security reasoning (why it stays fail-closed).** The carry is explicit and owner-recorded: it exists only if the owner writes `carry_from` into a record that binds the checkout, site file and every other key; a malformed, missing, duplicated, self-referential or mismatching value is refused offline and live before any step. The bound provider is a single exact name; no pattern widens what the agent create may name, and the profile allowance is the one D2 profile name. A promised but missing provider STOPs, so a typo cannot silently fall back to the run's own provider. Under carry any other provider, sandbox, CR, namespace or PVC still fails the baseline, and the restoration still compares every other row to pre.
  The provider is a long-lived Console-key-backed object: carrying it lengthens the key's exposure window, which is the owner's explicit decision; revocation (B27) and deletion (B25) remain owner steps, and `final` shows it if the deletion has not happened.
- **Tests.** `tests/e1/run.sh` section 13 and `tests/e1/precheck.sh` (records, bound provider, create wrapper, `pre`, `scan0`, a full carried run through `cleanup` and four `final` variants, the non-carry paths unchanged). The E1 golden is unchanged.
- **Results (offline, `env -i`, shellcheck on PATH).** E1 1054/0/0 (was 934; section 13 adds 119, plus the 32-key and no-suffix checks), E1 approval pre-check 97/0/0 (was 81), D2 685/0/0, D1 1739/0/2, scanner 80/0/0, counter-image `validate.sh --self-test` 49/0/0 and `tests/run.sh` 130/0/0. The E1 golden, D1 and D2 goldens, `owner-provider-e1.sh` and everything under `experiments/exp-008` are unchanged. shellcheck findings in the touched files did not increase.
- **Not verified.** Everything live: whether the carried provider still works after the Secret is recreated, and the real listing format at `pre`/`final` under carry (the stub's name-per-line form is modelled on the D1/D2 listing code).

## Round 13 (2026-12-09: FIND-110, bounded R1 log re-read; offline only, not live-verified)

- **Live finding (FIND-110).** EXP-009 E2 RUN 1209-1300 STOPped at step `r1pre` for the counter sandbox: `sandbox_path=pass policy=fail:policy-denial-record-example.com-count-0 class=unverified op_ms=785`. The X5 probe WAS blocked
  (PermissionError, errno 13), but the OpenShell `logs` read taken immediately after the probe ended at the `ExecSandbox (relay): command started` line with no DENIED records. For the agent sandbox in the same RUN the same check passed (its
  DENIED records for the two probe destinations were present). Hypothesis (NOT confirmed; the sandboxes were deleted): supervisor log delivery lags the probe, and the harness read the logs exactly once (round 1 design: "no retry on log lag").
- **Owner decision (2026-12-09).** Approved measurement-semantics change: re-read the logs, and only the logs, for a bounded time before the one verdict.
- **Implementation (`e1_r1`, both `r1pre` and `t8`).** After the single probe and its clock bracket (`r1-last-bracket` is still written at the bracket end, before any re-read), the logs are read. If the read succeeded (rc 0), the probe passed
  its own sandbox-path verdict and the check has a valid window (`e1_r1_window`, the same unchanged `d2_clock_verdict` / `d2_window_verdict` calls `e1_window_policy` uses), and some probe destination (`D2_PROBE_DESTS`) has no probe-shaped python3
  record placed inside that window (`e1_r1_logs_ready`, a heuristic only), only the logs are re-read every `E1_R1_LOG_POLL_S`=2 s until every destination has a candidate record or `E1_R1_LOG_WAIT_S`=10 s have passed since the first read. The bound is checked only before each re-read and polling starts after the first read completes; each re-read keeps the existing client timeout (d2x_O, C-22), so the worst case is 10 s plus one client timeout, and a timeout STOPs through the cli-timeouts rule.
  A non-zero logs rc on any read ends the polling at once (existing `fail:policy-denial-logs-rc-*` classification). Then `e1_window_policy` -> `e1_policy_ledger_verdict` -> `e1_r1_class` run exactly once on the final read, unchanged.
  Not changed: the probe runs once, the clocks are taken once, `$ES/r1-windows.tsv` gets one line per check, every gating function and the d2_* functions (byte-for-byte). Window-restricted candidates matter at `t8`: the R1-pre records
  are still in the log and must not end the polling early. The early-stop heuristic never decides pass.
- **Evidence.** Every read is kept (`raw/r1-<role>-<check>-logs.txt.<n>`, with `.err`; the final read is also at the existing path). `obs/r1-<check>.txt` gains `log_reads=<n> log_wait_ms=<ms>` (not written in dry mode, whose output is unchanged).
  The STOP text for the unverified class reads `UNVERIFIED (log delivery not shown; the logs were re-read for up to 10 s; probe not re-run)`.
- **Unchanged STOP semantics.** A record still absent at the bound: class unverified, `r1-<role>-<check>-failed`, `stop_rules` STOP, no further retry. A record arriving after the final read is handled by the existing multiset / `-unexplained`
  rules in later windows of the same sandbox; they were not loosened. The re-reads run before the next sandbox's probe starts (the two sandboxes' checks are sequential), so the operator-clock separation (`E1_R1_SEP_S`, measured from the bracket end)
  only grows and `e1_r1_foreign` is unaffected (it reads the final read).
- **Test hook.** The 10 s bound and 2 s interval scale by `NAP_FACTOR` only when `D1_TESTING=1`, `KUBECONFIG=/dev/null` and the factor (`e1_r1_napf`) is a decimal greater than 0 and below 1 (the stub and dry modes; a zero factor is refused); otherwise they are the full values. The openshell stub gained
  `logs-delay-reads`, `logs-delay-dest` and `logs-rc-from`, and appends the `ExecSandbox (relay): command started` line after each exec.
- **Also fixed.** `read -r lr le <file 2>/dev/null` printed "No such file" because the redirection of the input is processed before `2>/dev/null`; the read is now wrapped in a group with the stderr redirection outside.
- **Tests.** New section 14 of `tests/e1/run.sh` (123 cases): records on the first read (reads=1), on read 2 or 3, one destination late, never (bounded reads, unverified STOP, one probe, one ledger line), logs rc 1 on the second and on the first read, a failing probe (no polling), `t8` with late records for both sandboxes (the R1-pre records on the first read do not end the polling), two sequential sandboxes with polling (no overlap, no cross-sandbox flag), and the heuristic and window helper at function level. The B8 golden is unchanged (dry mode does not poll and its output has no new field).
- **Results (offline, `env -i`, shellcheck on PATH).** E1 1177/0/0 (was 1054; section 14 adds 123), E1 approval pre-check 97/0/0, D2 685/0/0, D1 1739/0/2, scanner 80/0/0, counter-image `validate.sh --self-test` 49/0/0 and `tests/run.sh` 130/0/0. The E1, D1 and D2 goldens are unchanged; `experiments/exp-008` is unchanged; shellcheck findings in the touched files did not increase.
- **Not verified.** That live log delivery arrives within 10 s (or at all), and the lag hypothesis itself. A longer lag still STOPs as unverified.

## Round 14 (2026-12-10: owner confirmation of not-reached measurements and zero spend, #90; CLI binaries at live start-up, #91; offline only, not live-verified)

- **#90, problem.** `e1_owner_outstanding` accepted only `t8_vii_counts_recorded=yes` and `spend_confirmed_usd` > 0. A RUN that STOPped before `t8` (RUN 1209-1300 stopped at `r1pre`) never produced the D-T8 (vii) audit counts, and a Console reading of $0.00 (RUN 1208-2000 made no model call; RUN 1209-1300 was estimated at USD 0.0008) was rejected. Such a RUN could not leave PENDING-OWNER, or the owner had to attest something untrue.
- **#90, `not-reached`.** `t8_vii_counts_recorded=not-reached` is accepted only when `_e1_t8_never_ran` holds: the evidence tree exists (`$E/obs`), no `$E/done-t8` (`once t8` writes it first, in every mode, so even a t8 that stopped at once leaves it; a symlink counts), no `obs/t8-*` or `obs/r1-t8*`, no `sbx/*/obs/t8-*` or `r1-t8*`, no `D-T8` line in `gates.txt`. Otherwise the item stays outstanding (`gateway-audit-counts`). An absent evidence tree shows nothing and is refused. Evidence of earlier steps (`done-t4b`, R1-pre records) is not t8 evidence.
- **#90, zero spend.** A value in the existing grammar (at most 3 integer and 4 fraction digits) that is numerically 0 (`0`, `0.0` ... `0.0000`) is a confirmed zero Console reading. Over-threshold logic is unchanged and runs for values > 0 only. Empty, malformed, negative, exponent and 5-fraction-digit values are still `spend-confirmation` outstanding.
- **#90, reporting.** Both statements are notes, not outstanding items: `e1_owner_notes` prints `gateway-audit-counts-not-reached` and `spend-confirmed-zero` (or `none`) from the same single evaluation as `e1_owner_outstanding` (`_e1_owner_eval`, two lines); the report prints `e1: owner confirmation notes (not outstanding items, never a PASS): ...` after the verdicts, next to the unchanged `e1: spend` estimate line. An invalid record yields no notes.
- **#90, `spend-zero-vs-estimate` (PR #95 review).** When the owner confirms zero and the harness estimate (the last numeric `est_usd=` in `obs/spend.txt`, the `e1: spend` report line) is above USD 0.01, `e1_owner_notes` adds a third note, `spend-zero-vs-estimate`. A note only: it is never a gate, an outstanding item or a verdict input. Exactly 0.01 and below adds nothing.
- **#90, a not-reached measurement is never PASS.** `e1_verdict_security` is INCOMPLETE when t8 did not run (`scan-S2=not-run`, `r1-t8=not-run`, `t8-items=not-run` per sandbox), so `e1_verdict_overall` returns `INCOMPLETE (continuity: ...; security: INCOMPLETE; ...)` and never reaches the PASS-PENDING-OWNER branch. The owner record never feeds a verdict. Defence in depth: if the not-reached note ever met a security verdict of PASS (contradictory evidence), the overall is `INCOMPLETE (owner record says t8 was not reached but the security verdict is PASS; contradictory evidence)`. Continuity and security verdicts are unchanged.
- **#90, tests.** New section 15 of `tests/e1/run.sh`: not-reached accepted on the t4b snapshot, refused on the t8 snapshot, refused for each single piece of t8 evidence (done-t8, a done-t8 symlink, `obs/t8-scan.txt`, `t8-egress.txt`, `t8-agent-failed`, a sandbox `t8-items.txt`, `r1-t8.verdict`, an `obs/r1-t8` record, a D-T8 gate line, no evidence tree), tolerated unrelated evidence, five near-miss values, not-reached in an invalid/other-run/group-writable record, seven zero forms, ten non-zero or malformed spend forms, over-threshold unchanged, both notes together, and end to end through the report (zero spend, not-reached after t8, a t4b RUN that never reached t8: security INCOMPLETE, overall never PASS, the contradiction guard). The two spend cases `0` and `0.0` moved from the "not a confirmation" loop to the zero cases.
- **#91, problem.** `d1_init` (live) only checks that `KUBECTL_BIN` and `OPENSHELL_BIN` are non-empty; only `staged1.sh --net-only` requires an absolute executable `KUBECTL_BIN`. A relative path, a PATH name, a missing or non-executable file would fail late or resolve through PATH.
- **#91, check.** `e1_cli_bins_ok` (E1 layer only; `experiments/exp-008` and its goldens are byte-identical) requires each value to be an absolute path (a leading `/`) that `realpath -e` resolves (symlinks followed) to a regular file with the execute bit. A bare name, a relative path, an empty value, a missing or dangling path, a directory (also through a symlink) and a non-executable file are refused with `fail:cli-bin-not-absolute-executable (<VARIABLE> ...)`, naming the variable and never the value. It runs in `e1_init` and again in `stagee1.sh` after the parameter region, because the site file is sourced after `e1_init` and may set both variables; the values that will actually run are the ones checked.
- **#91, trust model (PR #95 review).** `-x` is the execute bit for the running user, and the window between the check and the later exec is accepted: the same UID could replace the file, and a same-UID attacker already controls everything the harness protects (documented in a comment at `e1_cli_bins_ok`). Review-driven test additions: the post-site call must sit after `eval "$_p"` and before `e1_approval_gate` in `stagee1.sh` (positional assertion), a positive control (live `e1_init` with good binaries returns 0 and writes the per-sandbox state), and the refusal case asserts that no per-sandbox state is written.
- **#91, live only.** Dry-run executes nothing (the dry-run test uses PATH-shadowed binaries and no `KUBECTL_BIN`), and stub-exec is a test mode whose binaries are the stubs (absolute paths under `tests/e1/stubs`, which would pass anyway; the harness is never given a different binary there). `d1_init`'s own non-empty check is live only for the same reason. The pre-check runs the live start-up, so it applies the check.
- **#91, pre-check.** `owner-approval-precheck-e1.sh` maps the message to `env:kubectl_bin-openshell_bin-must-be-absolute-executable-files`, and mirrors the post-site-file check (a site file `KUBECTL_BIN` or `OPENSHELL_BIN` is refused too). Its start-up statement sequence, compared with `stagee1.sh` by `tests/e1/precheck.sh`, is unchanged (the new calls are not option, readonly or export statements).
- **#91, tests.** `tests/e1/run.sh` section 15 (c): the accepted forms (two absolute executables, symlinks), for each variable nine refused forms (relative, bare name, `./`, missing, non-executable, directory, symlink to a directory, dangling symlink, empty) checked at function level, as the `e1_init` live refusal (rc 2) and as no refusal in stub-exec, dry-run mode unaffected, the message names the variable and not the value, the post-site call in `stagee1.sh`, the test stubs accepted, `experiments/exp-008` untouched. `tests/e1/precheck.sh`: both variables times eight refused forms, both bad, no value in the output, site-file values (relative, missing, directory) for both variables, a symlink to an executable accepted.
- **Results (offline, `env -i`, shellcheck on PATH).** E1 1345/0/0 (was 1195 at the rebase base de9e47b: section 15 adds 152 cases, 145 at the first commit and 7 from the PR #95 review, and two spend cases moved out of the "not a confirmation" loop, net +150), E1 approval pre-check 122/0/0 (was 97; 25 new cases), D2 685/0/0, D1 1739/0/2, scanner 80/0/0. The E1, D1 and D2 goldens and all of `experiments/exp-008` are unchanged. shellcheck: no new findings in `lib-e1.sh`, `stagee1.sh`, the pre-check or `tests/e1/precheck.sh`; `tests/e1/run.sh` gained info-level findings of the classes it already has (SC2016 in the single-quoted `L1` scripts, SC2015).
- **Not verified.** Live behaviour: that the live `t8` evidence set is exactly what `_e1_t8_never_ran` looks for (the names come from the offline stubs and the harness code), and a real `KUBECTL_BIN`/`OPENSHELL_BIN` under the owner's shell.

## Round 15 (2026-12-10: FIND-111, resume registrations across all Herdr workspaces; post-event read semantics; offline only, not live-verified)

- **Live observation (EXP-009 E2 RUN 1210-1920, harness at `1476bee`; the original verdict STOP is preserved).** `t4a` STOPped at its pre-event cross-wiring check: `SECURITY: D-T4a-pre: fail:crosswire-registrations-0`. The hn-attach log binding part of `e1_crosswire` passed (each sandbox connected only in its own pane, `w2:p1` agent, `w2:p2` counter). `e1_resume_pair_check`, the recorded-only `registered_cwd` jq and D1's `resume_argv_check` (called by `e1_event` for each sandbox) read only `.workspaces[0].tabs[0].panes`. The real `session.json` has two workspaces: `workspaces[0]` the default one (custom_name null, one plain pane, no `agent_resume`) and `workspaces[1]` (`custom_name` `exp008d`) with both registrations (sanitized copy: `tests/e1/fixtures/session-shape-1210-1920.json`). The per-sandbox check recorded `path-differs` for both sandboxes (only in `obs/<ev>-resume.txt`). The registrations would have passed every other rule: exactly two, distinct argv, each with its own sandbox and baseline. This is proposed FIND-111, a harness defect; the offline stub modelled one workspace and E0 listed "a two-pane Herdr session.json" as stub-only.
- **Cause (why two workspaces).** From the source, not from a live read of Herdr: `pane_new` (the D1 `staged1.sh` helper E1 loads) creates the first pane with `herdr workspace create --label exp008d --no-focus` and every later pane with `pane split <base> --direction right --no-focus`. A Herdr server always starts with a default workspace, so `workspace create` adds a second one, and both panes live in it (live pane ids `w2:p1` and `w2:p2`; the second workspace's `id` is `w2`). The default workspace and its plain pane are not created by the harness. D1 evidence says the same: D1 RUN 1203-0956 recorded the correct registration at `.workspaces[1]` (`w5`) and listed "`resume_argv_check` reads `.workspaces[0]` only and reports `path-differs`" as a recorded, non-gating harness limitation; D1 RUN 1202-1636 recorded `resume_registration=absent` from a pre-event `session.json` listing only `w1` and left the question open ("stale file or path limitation?"), which is a separate timing question (the save is debounced). So the claim that `.workspaces[0]` was correct for D1/D2 is not supported by the evidence: the path was never shown correct live; D1/D2 simply did not gate on it (D2 only recorded the result, E1 is the first stage that gates on the count). Whether the default workspace always exists (for example with a different Herdr start-up) the source read here does not settle; the fix does not depend on it.
- **Fix, item 1: all workspaces.** `E1_REGS_JQ` collects every `agent_resume` across `.workspaces[].tabs[].panes{}` (tolerating non-array or non-object entries without error) with its workspace index; `e1_resume_pair_check` and the `registered_cwd` record use it. Every existing rule is kept (exactly two, malformed, structurally ambiguous/UNVERIFIED, distinct argv, hn-attach form, one per sandbox, own baseline). It is stricter: a stray registration in any workspace, tab or pane is now counted (`registrations-3`). New: both registrations must be in ONE workspace (`fail:crosswire-registrations-in-different-workspaces`). Decision on identifying the harness workspace: NOT required by name or pane id. Reasons: the count (exactly 2) plus one registration per sandbox with its own baseline already bind the registrations to the two sandboxes, so a third registration anywhere fails; the workspace name `exp008d` is a label Herdr stored in a field this harness has seen once, and a required name or an `id`-to-`w<n>` mapping (`public_pane_numbers`) is source-unverified, so requiring it adds a false-STOP path without closing a hole the count does not. Splitting across workspaces and tabs of other workspaces are caught; two tabs of one workspace pass. The name and index are in the evidence (`session-pre.json`).
- **Fix, per-sandbox overlay.** `e1_resume_argv_check` has D1's `resume_argv_check` semantics and results (`ok`, `absent`, `malformed`, `other-argv`, `bad-source`, `bad-agent`, `baseline-differs:<seen>`, `path-differs`) across all workspaces; `e1_event` calls it. `path-differs` now means only a registration outside `workspaces[].tabs[].panes{}`. D1's function and `PROTOCOL.md` are untouched (`experiments/exp-008` is byte-identical to `1476bee`); it is pruned from the loaded E1 library because nothing reaches it (it joins the pinned list of unreached D1/D2 definitions in the test), and a test asserts that. I searched every `.workspaces[0]` and `agent_resume` use reachable from E1 (lib-e1.sh, stagee1.sh, lib-d2.sh, late-d2.sh and the loaded `staged1.sh` region): the only ones were the three above and `resume_argv_check` itself; `t8` and `e1_crosswire t8` read no `session.json`, and the post-event path calls `e1_crosswire` with the pair check only (it never called a per-sandbox resume check).
- **Fix, UNMEASURED (coordinator addition A).** Only `baseline-differs` acted on the overlay result, so a registration that was not found hid a baseline mismatch. Now, when the pair check passed but a sandbox's overlay result is neither `ok` nor `baseline-differs:*`, `e1_event` appends `D-T4a-pre: unverified:resume-registration-unmeasured:<role>:<result>` to `obs/crosswire` (a security STOP of the unverified class). It only runs after a passing pair check, so no existing reason changes; for example a wrong `source` or `agent`, which the pair check never examined, is now caught.
- **Fix, item 2: post-event read semantics (coordinator addition B).** Herdr saves `session.json` debounced, and no post-event E1 snapshot has been captured live. `e1_session_post` reads once; while the registration count across all workspaces is below 2 it re-reads every 2 s (`E1_SESS_POLL_S`) for up to 10 s after the first read (`E1_SESS_WAIT_S`; each read keeps the kubectl client timeout; the bound is a debounce allowance, not an experiment deadline). A count of 2 or more, even if malformed, stops at once and is judged as read: a stray registration is never waited out. Reads are kept as `<ev>-session-post.json.<n>`, the final one is copied to `<ev>-session-post.json`, the verdict (`e1_crosswire` with `e1_resume_pair_check`) is computed once on it and is unchanged, a count still < 2 at the bound is the same `fail:crosswire-registrations-<n>`, and `session_reads=<n> session_wait_ms=<ms>` goes into `obs/<ev>-post-crosswire.txt`. Pre-event reads are long after any save, so they do not poll; dry mode reads once; `t8` reads no session. The test scaling is `e1_r1_napf` (FIND-110), guarded the same way (`D1_TESTING=1`, `KUBECONFIG=/dev/null`, 0 < factor < 1).
- **Limitation (review of PR #99).** The re-read is skipped when the count is already 2, so after a Herdr restart a stale pre-restart `session.json` that still shows both registrations is judged without proof that Herdr saved again; the re-read guarantees only that a late save is waited for, not that a post-event save happened. The gate design is deliberately unchanged. Recorded only, non-gating: `session_post_same_as_pre=yes|no` (byte equality of the final post-event read with `<ev>-session-pre.json`; the registrations are the same before and after a correct restart, so `yes` is the expected value and is not evidence of staleness or of a fresh save). The dry golden is unchanged (dry mode only consumes the record). Review items also applied: the overlay, the cwd record and the pair check share one set of container guards (`E1_PANES_JQ`); the dry branch of `e1_crosswire` consumes the re-read record; the exp-008 byte-identity test SKIPs when `1476bee` is absent; the never-appears test asserts the bound (5 to 7 reads, `session_wait_ms` in [1800, 3000] at factor 0.2), and mutants that stop after one poll or run at three times the bound fail it.
- **Stub (coordinator addition C).** The default stub `session.json` is the live shape: workspace `w1` default (custom_name null, pane `"1"` without `agent_resume`), workspace `w2` `exp008d` with pane keys `"2"` and `"3"` and both registrations; `$SIM/h/session-single-ws` selects the old single-workspace shape, `session-late=<N>` makes reads before N after the first restart show no registrations, `session-post` fixes the post-restart content. The stub's pane ids stay `pwa`/`pwb`: they come from the unchanged D1 stub's `workspace create`/`pane split`, about a hundred test lines address them by name, and the harness treats a pane id as an opaque token that matches `[A-Za-z0-9_:.-]` (live `w2:p1` and D2's `w4:p1` already satisfy that pattern). Not changing them loses no coverage that a rename would add. Pane ids not being refreshed after a Herdr restart (audit A4) is accepted risk, supported by D2 live evidence (ids persisted across three restarts).
- **Tests.** `tests/e1/run.sh` section 16 and `tests/e1/fixtures/session-shape-1210-1920.json`: the real shape passes the pair check and both overlay answers (also with the run's own names and baselines); documented controls with the old jq (counts 0) and with D1's unchanged function (`path-differs`); stray third registration in the default workspace, the harness workspace, a second tab or a third workspace is a FAIL; a split across workspaces is a FAIL; swapped baselines, identical argv, both registrations for one sandbox, malformed, zero, one, no `workspaces`, a non-array `workspaces` are FAILs; a registration without a sandbox is UNVERIFIED; the explicit single-workspace shape and two tabs of one workspace pass; end to end (default stub; explicit single-workspace; stray registration STOPs before any action on the Herdr pod; split STOPs); the post-event re-read (late on read 2 and 3 pass, never appears FAILs at the bound, a count of 3 or two malformed registrations on read 1 FAIL with `session_reads=1`, dry mode does not poll, the test hook is guarded); the UNMEASURED STOP. All older E1 cases that write their own single-workspace session still pass unchanged (they are the explicit single-workspace tests).
- **Not verified live.** That the fixed harness passes the pre-event check on the real session; whether the post-event `session.json` shows both registrations on the first read or only after the debounced save, and whether a file that already shows both registrations was saved after the restart (the stale-snapshot limitation above); the `custom_name` key as a stable Herdr field (recorded, not required).
- **Results.** (offline, `env -i`, shellcheck on PATH, run on the committed tree) E1 1426/0/0 (was 1345; section 16 and the PR #99 review items add 81 cases), E1 approval pre-check 122/0/0, D2 685/0/0, D1 1740/0/2, scanner 80/0/0. The E1 golden `tests/e1/golden/dry-all-transcript.txt` is unchanged (dry mode does not poll and the dry event path is the same); the D1 and D2 goldens and all of `experiments/exp-008` are byte-identical to `1476bee`. Not live-verified.

## Results

| Suite | Result | Note |
|---|---|---|
| E1 (`tests/e1/run.sh`) | PASS 902 / FAIL 0 / SKIP 0 | after round 10 (sandbox names; 863 after round 9, the counter pin; 860 after round 7c, 853 after round 7b, 819 after round 7, 769 after round 6; 765 at `99d9685`, 703 at `93cd7f5`, 626 at `b653275`, 617 at `64f1a94`, 541 at `92f0bca`); about 17 minutes; the E1 golden changed by one line in round 4 (see below) and not in round 5 |
| D2 (`tests/d2/run.sh`) | PASS 685 / FAIL 0 / SKIP 0 | at `c45def3` + E1; the D2 golden is byte-identical to `b984e8b` |
| D1 (`tests/d1/run.sh`) | PASS 1739 / FAIL 0 / SKIP 2 | the two SKIPs are opt-in (kubeconform schema download, existing Stage C/C4 suites); D1 golden byte-identical |
| Scanner (`tests/d1/scan.sh`) | PASS 80 / FAIL 0 / SKIP 0 | |

Baseline before any change (at `b984e8b`): D2 575/0/0, D1 1739/0/2, scan 80/0/0.

## What the E1 suite covers

1. Dry-run golden (`stagee1.sh all`), with kubectl and openshell PATH-shadowed by a touch-file binary: nothing executed, nothing refused;
   transcript shape (two creates, provider placement, order S0, create-b, S1a-counter, create-a; S1b before each pane's first input; two
   fixed X5 execs, two C-04b reads and one delete per sandbox; H_A baseline; one image change to H_B); D1 and D2 dry-run goldens unchanged.
2. Loader: asserted deltas, drift detection, path-rebinding lint, per-role script sets, the counter C-06a variant equals the D2 script except
   the two asserted substitutions; repo-source checks for python3 in the counter image.
3. Approval record: every key mismatch, missing/duplicate/unknown keys, D2 header, permissions; live never accepts owner-approval-d2/-d1 and
   refuses an unbound record before any client call.
4. Binding mismatches as named STOPs end to end, before any create.
5. The role-bound allowlist (creates, exec/logs/delete per sandbox, workload-script role binding).
6. Per-sandbox R1 verdicts and replay of the Stage C 1125-2153/1126-1017, C4 1127-2105 and D2 1204-0645 fixtures.
7. Ledger and window: own window, overlap, reuse, stale records that would invalidate or satisfy, late record in a passed window, record
   in a failed window, unexplained record, per-sandbox scoping, unverified vs attribution-failure classes, every clock/window reason.
8. The stub-exec positive path for both sandboxes through cleanup, the write-once original verdict and `restoration-final-1`, and the report.
9. Negative controls end to end, each with the STOP reason asserted, per sandbox where it applies.
10. Cleanup: surviving PVC, role-label mismatch at discovery, failed delete, cleanup after an R1-pre STOP.

## Not covered here

Anything live: real `openshell logs` delivery and line format for a second sandbox, `sandbox list` output format (the third-sandbox check
greps names), Herdr `session.json` with two panes (the stub follows the D1 schema; `cwd` is recorded only), the counter's `/proc/<pid>/exe`
under Kata (source-derived), the default PVC's owner naming, workspace mode and `allowDriverConfig` (no approved read form), CreateSshSession
counts (owner-gated gateway audit). The optional S-B nonce-file continuity check of the design (3.4) is not implemented.

## Independent review (agent, read-only; owner review still required)

A separate reviewer read `lib-e1.sh`, `stagee1.sh` and the tests. No high-severity fail-open was found. Confirmed findings, all remediated
and re-tested:

1. Input after a STOP condition: an M5 probe could be typed into one pane after the other sandbox's identity changed. Now no M5 input is
   typed after any recorded STOP condition (`e1_input_blocked`; lines `NOT-RUN stop-condition:<f>`); tests assert no send after the trigger.
2. Token-crossing and pane-binding checks passed on unreadable evidence. They now fail closed (`fail:crosswire-unmeasured-*`).
3. A cross-sandbox log flag did not affect the run-level result. It now keeps run-level PASS from being established.
4. `e1_agentkey_verdict` did not bind the expected key form to the role. It now refuses a mismatch (`fail:expected-key-form-not-bound`).
5. A failed or timed-out logs read was labelled an attribution failure. It is now labelled unverified.
6. The counter's unmeasured progress used the S-A label. It now uses `COUNTER-UNMEASURED`, and the window-limited label is checked per role.
7. A surviving default PVC did not make cleanup incomplete. It now does, without keeping the run namespace (the PVC is in the gateway namespace).
8. A short or malformed registration and an unreadable baseline passed the registration-pair check. Both now fail closed.
9. S-B progress: the skew is validated, and a window with no preceding tick is unmeasured.
10. The revision rule no longer exempts untracked `evidence/` paths under `e1/`.

Not changed: the `refused()` test helper asserts rc 97 and a logged refusal, not the reason text (the end-to-end STOP tests assert reasons).

## Second review round (two independent reviews of `92f0bca`: security; measurement and tests)

| Finding | Disposition | Regression test (tests/e1/run.sh) |
|---|---|---|
| B1 ledger exempted any python3 record in an earlier passed window (ALLOWED, other reason, exact duplicate) | Fixed: exempt only an exact D2 policy-denial record that is in that window's recorded satisfying set, as a multiset; else `-conflicting` or `-unexplained`. The late-record "note" is gone: a late extra denial now fails | section 7 "B1: ..." (the three repros and the legitimate re-read over two windows), section 9 end-to-end extra denial and ALLOWED record at D-T8 |
| S1 run level PASS after a STOP (secret in a file at D-T8) | Fixed: never PASS with STOPPED or any STOP condition; S0, S1a, S1b of both sandboxes, S2 and every D-T8 item of both sandboxes required; a secret hit now also writes `t8-<role>-failed` | "run level ... makes it FAIL" for each condition (repro rv/p6), fs real-key shape per sandbox through `report` |
| S2 input after the other sandbox's gating FAIL | Fixed: `e1_stop_condition` (every STOP condition, any `^[^ ]+ FAIL` line) re-evaluated before each M5 | M4 FAIL and M5 FAIL in both directions: the other sandbox's M5 is `NOT-RUN stop-condition:...`, zero sends |
| S3 cross-wiring check had no positive binding | Fixed: each sandbox needs a connected instance in its own pane and none in any other pane, at every call site | third-pane instance, no instance in own pane, resume swap, M4 failures (now `crosswire-unmeasured-<role>-not-attached-in-own-pane`) |
| S4 registered cwd claimed but not read | Fixed as recorded-only: read from the session JSON (`cwd`, key name an assumption, `not-measured` if absent); stub gives distinct cwds | "registered cwd recorded per registration" |
| S5 counter stall after two early ticks passed | Fixed: the first tick after the window end must be the last in-window tick + 1 (else `no`; unmeasured if no tick follows). README states the 3000 ms gate rests on the source-derived 1 s cadence | function-level boundary at exactly 3000 ms and 1 ms under; stall at the window end; no tick after; the reviewer's repro |
| S6 loader robustness | Fixed: unreached D1/D2 definitions are unset (44, pinned); the rebound list (38) is pinned; each rebound text equals the loaded text with only the `$E/<f>` to `$ES/<f>` substitution (count-checked); `${E}` and `"$E"/` forms are linted; every other `$E/<name>` must be on `E1_SHARED_E`; `$E/$n` (net scope) documented | section 2 pins and equality, "calling one is an error" |
| S7 `refused()` asserted only rc 97 | Fixed: each case asserts its refusal reason, and each case now runs in a fresh run (the reason check exposed that earlier cases had leaked state into later ones) | section 5 |
| S8 new PVC poll bound | Fixed: the bound is D1 `cleanup_all`'s sandbox-absence wait (cited constant `E1_PVC_WAIT_POLLS=30`), never a STOP, observed time recorded, disclosed in README | cleanup PVC tests |
| Missing controls | Added: hn-attach log unreadable; session not JSON and null argv; token rendered in the other pane; counter progress unmeasured (log unreadable, no tick before the window); exactly-3000 ms boundary; S-B kubectl-path X5, X4 and C-06a exec failure and client timeout; fs real-key shape per sandbox gives a non-PASS run level; rebound count pinned | sections 2, 9 |
| NITs | Fixed: key-prefix test literal split; a NUL byte in the approval record is refused (byte count); `obs/input-account.txt` and `obs/m3-skew-clock.txt` are per sandbox; `r1-last-bracket` is per sandbox | "a NUL byte in the E1 record is refused" |

Test-harness fixes found while remediating: (1) `refused()` cases had shared one run, so later cases could be refused for an earlier case's
state (exposed once the reason is asserted); each case now runs fresh. (2) Copies of an old snapshot replayed the simulated agent's whole
wall-clock gap at once and ran past the D2 task size (250 steps, M3 task-exhausted), which could make an event STOP for that reason instead
of the one under test; each copy now restarts the simulated agent's step clock.

No finding is disputed. The E1 golden is unchanged by this round (the dry-run argv transcript is identical).

## Third review round (independent re-review of `64f1a94`: no blocker; S5 judged partially fixed)

| Finding | Disposition | Regression test (tests/e1/run.sh) |
|---|---|---|
| 1 (SHOULD-FIX) a window with no tick skipped both continuity checks, so a reset or stall was window-limited | Fixed: when the window holds no tick, the ticks before and after it must be adjacent, else `no` | "no tick in a short window, counter reset: no"; positive "adjacent ticks around it: window-limited"; "no tick in an adequate window: no" |
| 2 (SHOULD-FIX) a missing first tick after `t_client_attach` STOPped at once | Fixed: re-read `POLL_S` apart (inherited cadence) for at most 2 counter periods (`E1_SB_EDGE_WAIT_MS`, from the 1 s cadence) before unmeasured; re-reads and time recorded; documented in README. No run deadline, no STOP weakened | "the first tick ... appears on a later re-read: classified normally"; "no tick after the window end, within the bounded re-reads: unmeasured" (records `edge_wait_ms`) |
| 3 (NIT) unrecorded-pane branch also fires on `pane=unknown` and on a stale connect | Kept fail-closed; comment states both cases are deliberate STOPs | existing third-pane test |
| 4 (NIT) run level ignored the OD-7 wall clock | Fixed: `e1_stop_condition` includes `WALL_MAX` (value unchanged), so it blocks input and run-level PASS | "FAIL once the OD-7 wall clock (WALL_MAX) is exceeded" |
| 5 (NIT) stale comment above `e1_input_blocked` | Fixed | n/a |
| 6 (NIT) other sandbox's M5 reason asserted by prefix only | Fixed: pinned to `NOT-RUN stop-condition:gating-fail:D-T5b/<other>` in both directions | the two M4-failure cases |
| 7 (NIT) SC2254 on the allowlist-glob `case` | Fixed: `# shellcheck disable=SC2254` with the reason | n/a |

No finding is disputed.

## Round 4 (owner decisions of 2026-12-05 on #79 and three corrections)

| Item | Disposition | Regression test (tests/e1/run.sh) |
|---|---|---|
| OD-9f counter image variant | S-B image from `e1/k8s/sandbox-counter-e1.env` (marked placeholder until publication); placeholder, tag-only, EXP-006 digest and agent image refused before any create (create-b precondition and the create form itself; dry-run only notes it); the approval record binds the digest and refuses an unpublishable one; tests inject a fake digest; live python3 check kept | section 1 (env file, verdicts), section 3 (record), section 9b (each refusal end to end, no create sent; the create form itself) |
| OD-9g (a) clean baseline | `e1_baseline_check` at `pre`, read-only from the D1/D2 `pre` inventory; STOP before any create; create-b requires `baseline=clean` | section 9b: leftover sandbox (exp008d, exp009e), Sandbox CR, run namespace, workspace PVC, run provider, D2 profile, failed listing; clean baseline; create-b without the record |
| OD-9g (b) D2 owner checklist attestation | approval key `d2_owner_checklist_complete` with an exact value | section 3: missing, partial |
| Owner-accepted items | marked owner-accepted in README; no code change was pending | n/a |
| Separate read-only final accounting | new step `final` (deletes nothing); refused before cleanup | section 8: completes, no delete call, restoration PASS; refused before cleanup |
| Correction 1, four verdicts | `e1_verdict_{continuity,security,restoration,overall}` replace the run-level line; overall `PASS-PENDING-OWNER (outstanding: ...)` until the final accounting and the owner confirmations (`$HX/owner-confirmation-e1`) are recorded; spend over the Console cap or any FAIL is FAIL; a STOP is FAIL or UNVERIFIED | section 8 (each stage of outstanding items, spend over cap, partial and group-writable confirmation), section 9 (each STOP condition, wall clock, scans, items, real-key shape through `report`) |
| Correction 2, ambiguous attribution | same-sandbox window overlap and an unexplained record inside the other sandbox's window are R1 class `ambiguous`; cross-sandbox log flags, an hn-attach instance without a pane and a registration without a sandbox are security UNVERIFIED with named reasons; STOPs kept; never window-limited | section 7/9: window overlap at D-T8 per sandbox, record in the other sandbox's window (and the no-window case stays an attribution failure), cross-sandbox flag verdicts, pane-less instance, null argv |
| Correction 3, S-B assumptions | read from `exp-006/exec-image/counter.sh` (bash + `/usr/local/bin/counter.sh`, `read -t 1` cadence, `python3` from PATH, `/usr/bin/python3` from python3-minimal); pointer to `experiments/exp-009/counter-image/validate.sh` (on `agent/exp009-counter-image`) | n/a (documentation; offline evidence is validate.sh) |
| E2 authorization and checklist | `reports/e2-authorization.md`: copy-paste owner text (grants nothing until posted) and the ordered owner/agent checklist with stage names and evidence files | n/a |

E1 golden: one line changes, the S-B `sandbox create` (`--from ...@sha256:9c8fc9d0...` becomes the committed placeholder
`...@sha256:0000...0000`), because S-B's image now comes from `e1/k8s/sandbox-counter-e1.env` (OD-9f). No other dry-run argv changes: the
baseline check reads the `pre` inventory files, and the verdicts, owner-confirmation reading and the `final` step add no dry-run call.
`d2_report` is not used by E1 (it is one of the unreached D2 definitions the loader unsets); the E1 report carries the equivalent lines.
No finding is disputed.

> Note: the B-numbers (B1-B9 and similar) in the round 4-6 tables below refer to the E2 checklist as numbered BEFORE round 7 and are historical;
> round 7 renumbered the checklist (B1-B30).

## Round 5 (two independent reviews of `93cd7f5`: no strict blocker)

| Item | Disposition |
|---|---|
| A1 owner record | `e1_owner_outstanding` hardened like the approval record: regular, owner-owned, not group/world-writable, at most 1024 bytes, byte count equal to `${#buf}` under `LC_ALL=C` (a NUL byte fails), printable ASCII only (CR fails), final newline, no blank line, header plus exactly the 5 expected keys once each (6 lines), `run=<RUN>`. Any invalid record confirms nothing: `invalid-owner-confirmation` plus every item. Spend must be a decimal > 0 (`abc`, `-1`, `0`, `0.0`, `1e2`, 5 fraction digits, empty fail). Tests: NUL after the header and in a value, duplicate key, unknown key, extra line, blank line, CRLF, another run, the 7 spend forms, missing file, group-writable. |
| A2 baseline | `e1_baseline_check` fails closed on the four kubectl/openshell listings: error text (`error`, `unable`, connection/auth errors, klog `E/W` lines, the `not-used(network-preflight-only)` marker) gives `unverifiable:<listing>-listing-failed`; the namespace listing must contain `namespace/kube-system`; a client timeout recorded during `pre` is `unverifiable:cli-timeout-during-pre`. Empty sandbox, CR and PV listings stay legitimate. Negative controls: each failed listing, a namespace listing without kube-system, the marker, a timeout. README: the baseline is evaluated at `pre`, which must run immediately before the creates (only OC-3b in between; `scan0` re-checks the provider's absence). I did not add a re-check at `create-b`: it would need a fresh listing (no existing file is newer than `pre`), which is a new live call. |
| A3 overall | `e1_stop_conditions` lists every recorded STOP condition; UNVERIFIED only when all are of the unverified class (secret-scan-incomplete, crosswire lines that are themselves `unverified:`/`unmeasured`, R1 failures classified unverified or ambiguous, counter/M3 unmeasured) AND every STOP message is of that class; otherwise FAIL. The UNVERIFIED line names the unverified components. Tests: R1-unverified only (UNVERIFIED, `unverified: security`); spend-stopped + incomplete scan, wall clock + R1 unverified, refusal + R1 unverified, third sandbox + incomplete scan, binding failure + R1 unverified, R1 unverified with an unrelated STOP message: all FAIL. |
| A4 evidence, audit counts, spend | The report runs `d2_evidence_scan` before the verdicts; a key or JWT shape is security FAIL (`evidence-secret-shape`), an incomplete scan UNVERIFIED, no scan INCOMPLETE. The owner record gains `t8_vii_counts_recorded=yes`; without it `gateway-audit-counts` stays outstanding. Confirmed spend > $1.60 is overall FAIL `spend-over-stop-threshold`, > $5 `spend-over-console-cap` (exactly $1.60 passes). Tests for each. |
| A5 decisions | Recorded: `crosswire-unmeasured-*` is UNVERIFIED and still STOPs. A registration that does not identify its sandbox (null or absent argv, no argv[1]) is UNVERIFIED (ambiguous attribution), still a STOP. A structurally malformed registration (session not JSON: `-session-unreadable`; argv neither array nor null; a sandbox element neither string nor absent; argv not `hn-attach <sbx> <ms>`) stays `fail:crosswire-registration-malformed` (FAIL). Tests split: no argv[1], no argv, argv a string, sandbox element a number. |
| A6 exact assertions | `blneg` asserts the complete reason followed by ` (OD-9g`, so `leftover-sandbox` no longer matches `leftover-sandbox-cr`; R1 and D-T8 attribution failures and the crosswire security UNVERIFIED assert the full verdict line. Item (v): R1 unverified with a passing workload-container probe is security UNVERIFIED; with a failing probe FAIL. |
| A7 small fixes | `final` added to the `IDP_CIDRS` unset list; the residue inventory records `list-failed:<kind>` for a failed namespace, PV, Sandbox CR, sandbox or PVC listing and the restoration verdict is then INCOMPLETE, never `matches-pre` (test: failed PV listing at `final`); the `dry && log || stop` at create-b is an `if`; README notes that the stub `all` omits `final`; E1-05 now says 31 keys. |
| B1-B9 E2 authorization | `e2-authorization.md` rewritten: DRAFT first line and placeholder list (B1); Part A states 5 s probe separation, late/duplicate-denial STOP, counter executable binding, the pid (0) residual risk accepted for this experiment only, M4/M5 gating at D-T4a and D-T5b for both sandboxes, OD-9g conditions (B2); counter image prerequisite from PR #81 with roles, workflow re-validation, `validate.sh --base <EXP-006>` against the pulled published digest as a hard gate, pin from the job summary, pin commit merged first, validate.sh so far local only (B3); `allow_driver_config` owner preflight B4 and reworded Part A (B4); global STOP rule, STOP columns aligned, provider present at scan0 = OC-3b out of order = STOP (B5); owner approves `IDP_CIDRS` before `idp` and publication (B6); `final` repeatable and read-only (B7); "Not verified live" paragraph (B8); full checklist path, commit-on-main check, full verdict vocabulary with the A3 rule, agents authorize nothing and never merge (B9). |

Round 5 counts: E1 765/0/0, D2 685/0/0, D1 1739/0/2, scan 80/0/0, run sequentially under `env -i`. The D1, D2 and E1 goldens are
byte-identical to round 4 (the evidence scan moved before the verdicts and the residue `list-failed` lines add no dry-run call);
`git diff c45def3 HEAD -- experiments/exp-008` is empty. Disputed: nothing. One partial: A2's optional re-check at `create-b` was not
added (it would need a new live listing; see A2).

## Round 6 (independent re-review of `99d9685`: no blocker, three SHOULD-FIX; fixed by the orchestrating agent)

| Item | Disposition |
|---|---|
| S1 baseline timing | The lib-e1.sh comment and the README no longer say `pre` runs "immediately" before the creates. They list what runs in between: the harness's own `apply`, `net dns`, `idp`, `net verify`, `herdr` and `scan0`, none of which creates a sandbox or provider (`apply` creates the run namespace and `herdr` the Herdr StatefulSet with its home PVC), and then the owner's provider/profile step. `scan0` re-checks only the run provider's absence, so the baseline is a snapshot from before those steps. |
| S2 evidence scan | `e1_verdict_security` also reads the scan's result line. A result other than `evidence-scan=clean`, with no hit file (e.g. `INCOMPLETE (no evidence directory)`), gives UNVERIFIED `evidence-scan-not-clean`; a `evidence-scan=HIT` line is FAIL even if the hit file is missing. The report removes a stale `obs/evidence-secret-hit` before it re-scans. The scan is authoritative and writes the file again if a key shape remains, so after the owner redacts the evidence a clean re-scan clears the FAIL. Tests: the re-scan after redaction leaves the stale hit file in place and expects no `evidence-secret-shape`, and the scan line is clean. A non-clean scan line with no hit file gives exactly `UNVERIFIED (evidence-scan-not-clean)`. |
| S3 Part A | `e2-authorization.md` Part A now carries the conditions Part B already had: the owner approves the measured IDP_CIDRS set before `idp`; the owner posts the sanitized report or approves its exact text first; and no overall PASS is claimed until `$HX/owner-confirmation-e1` is complete, including `t8_vii_counts_recorded=yes`. B2 and the counter-image section are updated: the digest comes only from a job summary carrying the "VALIDATED" line (the summary is default-negative), and the "being revised" wording is gone. |
| NITs (not changed) | Kept as documented residuals. (1) An unrecognised openshell failure text with no recorded timeout could read as an empty sandbox listing; the namespace listing is protected by the kube-system requirement, and a positive marker would need the live output format, which is unmeasured. (2) A few STOP assertions match the `FAIL (stopped: ` prefix; the paired STOP-class assertions are exact. (3) The UNVERIFIED-only STOPPED-message allowlist errs to FAIL, which is conservative. |

Round 6 counts: E1 769/0/0, D2 685/0/0, D1 1739/0/2, scan 80/0/0, run sequentially under `env -i`. The D1, D2 and E1 goldens are
unchanged; `git diff c45def3 HEAD -- experiments/exp-008` is empty.
