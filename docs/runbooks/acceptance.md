# Runbook: MVP acceptance, end-to-end live validation run (#145)

*Agent-generated (Claude Code); offline. Implements the offline deliverables of [#145](https://github.com/jlaska/herdrnetes/issues/145). Nothing in this runbook has been run and nothing here grants live permission. Start-flow steps are PROVISIONAL (see below).*

This runbook maps every item of the [Definition of MVP done](../roadmap.md#definition-of-mvp-done) to numbered steps. Each step has an exact command or procedure and a named evidence record. The step table is machine-linted by `tests/policy/test_acceptance_runbook.py` (a dry rehearsal against fixtures: every roadmap item covered, every step has a command and a unique evidence name, no step marked PASS). The lint proves the runbook is complete. It does not prove any step works.

## Scope and decided basis

- **Client.** A remote LAN client with **no Kubernetes credential** and no `kubectl`, `oc` or `openshell` on its path. The user path never uses them (steps S10, S20).
- **Transport (MVP-D1, owner 2026-12-12).** Native `herdr --remote` over the sshd sidecar (the optional `deploy/components/remote-access/` component), exposed by a Service on the cluster's existing private load-balancer pool. No Tailscale or overlay dependency. The base carries no transport.
- **Start path (MVP-D2, owner 2026-12-12): option B, in-pod provisioner.** A native Herdr `[[keys.command]]` popup trigger in the Herdr pod calls the provisioner API (a separate Deployment that holds create authority), and the trigger opens the pane locally. Clients attach with `herdr --remote --remote-keybindings server`, so the trigger keybinding is served by the pod. **ADR-0003 (amending ADR-0002 decision 1) is proposed and NOT accepted.** Every step marked **PROVISIONAL** may change, and may not be run, until ADR-0003 is accepted by the owner and the provisioner is implemented (#141, #143). Where this runbook shows an `hn` command inside a Herdr shell pane, the placement of `hn` is also PROVISIONAL.
- **Break-glass (not the user path).** See [Operator break-glass path](#operator-break-glass-path-not-counted). A run that needs it for a user-path step has failed that step.
- Related runbooks: [smoke](smoke.md), [cli](cli.md), [status](status.md), [upgrade](upgrade.md), [rollback](rollback.md), [deploy](deploy.md), [upgrade-gateway](upgrade-gateway.md), [credential-rotation](credential-rotation.md), [repo-and-git-credentials](repo-and-git-credentials.md). Authorization: [template](acceptance-authorization-template.md).

## Preconditions (no step starts without them)

1. Every blocker of #145 is closed (#143, #144, #25, #122, #110, #114, #118, #123, #119, #38) and ADR-0003 is accepted (or the owner records an alternative start path for this run).
2. The owner has signed an authorization record from the [template](acceptance-authorization-template.md) as a comment on #145 (step S01). The `AUTHORIZE smoke` line used by `tests/smoke/smokelib.py` is a different thing. It authorizes only the smoke suite and is never reused here.
3. The credential expiry check passes (S02, the #102 rule).
4. Evidence goes to a private directory first (`<private-evidence-dir>`), is sanitized and scanned, and only then published (S60).

## Step table

Columns: **Items** = Definition-of-done item numbers (table below). **Mode**: `live` (needs the signed authorization), `ref` (by reference: cites an offline check that is re-run here, and/or an authorized run record in the named issue), `offline`, `owner` (an owner action). **On failure**: `block` (MVP is not done) or `disposition` (recorded; the owner must record a disposition, MVP-D8). **Result** is `NOT RUN` in the committed runbook. Results are recorded in the evidence records, never as PASS in this file.

| Step | Items | Mode | Command or procedure | Evidence record | Blocked by | On failure | Result |
|---|---|---|---|---|---|---|---|
| S01 | 14 | owner | Owner posts the signed authorization record (template) as an unedited comment on #145 and records its URL. No live step runs before it. | ACC-01-authorization | #145 | block | NOT RUN |
| S02 | 12, 14 | live | On the checkout under test: `python3 platform/attach/credcheck meta deploy/credential-meta.yaml`. Require rc 0. rc 20: rotate first (credential-rotation.md) and re-check. rc 21 or 22: no live run may start. Record the rc and the expiry dates in the template. | ACC-02-credcheck | #119 | block | NOT RUN |
| S03 | 11 | offline | On the acceptance revision: `uv run python tools/coupling_lint.py` and `uv run python tools/digest_pin_lint.py`. Both exit 0. | ACC-03-no-experiment-dependency | #121, #123, #120, #122 | block | NOT RUN |
| S04 | 2 | ref | `uv run pytest -q tests/policy/test_deploy_base.py tests/policy/test_deploy_remote_access.py`. The base renders with no cluster identifiers and no transport; the transport is an optional component; extension points are in deploy.md. | ACC-04-extensibility-ref | #123 | block | NOT RUN |
| S05 | 13 | owner | Owner records MVP-D4 on #126: acceptance of Herdr at OpenShell role `user`, node-wide `ptrace_scope=1`, and the authority of a remote-access login (stated by the D1 record, PR #151). Link the comment. | ACC-05-residual-risk-acceptance | #126 | block | NOT RUN |
| S06 | 1 | ref | Cite the authorized #123 run record (GitOps deploy from pinned digests, non-experiment namespace, drift check clean, egress denied except gateway and IdP, state PVC survives a restart). Re-run `uv run python tools/digest_pin_lint.py`. Step S50 and S51 re-check the digest and the gateway in this run. | ACC-06-deployment-ref | #123, #119 | block | NOT RUN |
| S07 | 12 | ref | Cite the committed upgrade-gateway.md and credential-rotation.md and the authorized #119 rotation rehearsal record and #123 records. Run `uv run pytest -q platform/attach/tests`. | ACC-07-gateway-ops-ref | #123, #119 | block | NOT RUN |
| S10 | 3 | live | On the fresh client: `for t in kubectl oc openshell; do command -v "$t" && echo "FOUND $t"; done; ls -d "$HOME/.kube"; echo "KUBECONFIG=${KUBECONFIG:-unset}"`. Expect no FOUND, no `.kube`, KUBECONFIG unset. | ACC-10-client-has-no-k8s-credential | #25 | block | NOT RUN |
| S11 | 3, 10 | live | `herdr --remote <remote-target> --remote-keybindings server` from the fresh client (PROVISIONAL flag form, ADR-0003), where `<remote-target>` is the transport address recorded in the authorization record (never published). Observe an attached session, no `detached_server_daemon` prompt, no install or update prompt. Screenshot or terminal transcript, sanitized. | ACC-11-remote-attach | #25, #140, #142 | block | NOT RUN |
| S12 | 3 | live | From a client without an authorized key: `ssh -o BatchMode=yes -o IdentitiesOnly=yes -i <unauthorized-key> <remote-target>`. Expect refusal and no shell. Then `herdr --remote <remote-target>` with the same key: refused. | ACC-12-unauthorized-rejected | #25 | block | NOT RUN |
| S13 | 3 | ref | `uv run pytest -q tests/policy/test_deploy_remote_access.py` (forced command, no install, stop or update branch). In this run: from the S11 session confirm no install, stop or update action is offered or reachable; record what was tried. | ACC-13-no-install-stop-update | #25, #142 | block | NOT RUN |
| S20 | 4 | live | PROVISIONAL (ADR-0003 not accepted). In the S11 session press the server-side `[[keys.command]]` start trigger for repository alias `<alias>` (the popup calls the provisioner API; exact keybinding and arguments come from the ADR-0003, #141 and #143 records). One user action only. Afterwards run `history` (client and pane) and confirm no `openshell`, `kubectl` or `oc` was typed by the user. Record the pane, sandbox name and the hydrate, credential and launch outcomes. | ACC-20-transparent-start-agent-1 | #143, #141, #121, #112, #26, #120 | block | NOT RUN |
| S21 | 4 | ref | `uv run pytest -q platform/cli/tests tests/repo`. Failure injection: a failure at each start phase is reported and leaves nothing unreported (cite the #143 authorized failure-injection record). | ACC-21-start-failure-injection-ref | #143 | block | NOT RUN |
| S22 | 5, 4 | live | PROVISIONAL. In the same Herdr workspace start the second agent exactly as S20 (MVP-D7, N = 2). Record the second pane and sandbox name. | ACC-22-transparent-start-agent-2 | #144, #143 | block | NOT RUN |
| S23 | 5 | live | `hn list --json` (PROVISIONAL placement: Herdr shell pane of the remote session). For each agent record: sandbox name, pane id, main process start time, PVC name, provider name. All distinct; both agents running and conversing independently (send one different prompt to each and record each reply). | ACC-23-agent-independence | #144, #120 | block | NOT RUN |
| S24 | 5, 8 | live | PROVISIONAL. Start a third agent in the same workspace, confirm it, delete it with `hn delete <third-name>` (clean workspace, rc 0), then confirm agents 1 and 2 are unchanged (same process start time, panes responsive, no cross-wiring). | ACC-24-third-agent-start-and-delete | #144, #121 | block | NOT RUN |
| S25 | 5 | ref | Cite the authorized #120 record (conversation resumes after its sandbox pod restarts) and #122 per-agent records. | ACC-25-conversation-resume-ref | #120, #122 | block | NOT RUN |
| S30 | 6 | live | In agent 1 (disposable repository from the authorization record): edit a file, `git commit`, `git push` with the scoped credential delivered by the platform. Verify the pushed commit on the remote with `git ls-remote <repo-url> <branch>` from the client. | ACC-30-edit-commit-push | #26, #112, #143 | block | NOT RUN |
| S31 | 6 | live | In agent 1: `git ls-remote <unrelated-repo-url>` for the unrelated disposable repository named in the authorization record. Expect denial. | ACC-31-unrelated-repo-denied | #26 | block | NOT RUN |
| S32 | 6 | ref | `uv run pytest -q tests/policy/test_cred_no_plaintext.py`. Cite the #26/#112 record that the credential is per sandbox or per repository, least privilege, expiry recorded, and absent from the image, the repository and the Herdr pod. | ACC-32-credential-scope-ref | #26, #112 | block | NOT RUN |
| S33 | 8 | live | Agent 1 workspace: make an uncommitted edit, `hn delete <name>`: expect rc 4 (at risk), nothing changed. Commit locally without pushing: `hn delete <name>`: expect rc 4. Record rc, causes and that the sandbox, PVC, provider and pane remain. | ACC-33-delete-refused-unpushed | #121 | block | NOT RUN |
| S34 | 8 | live | `hn delete <name> --discard-unpushed-work --confirm <not-the-name>`: expect refusal (rc 3) and no change. Then push (S30) so the workspace is clean. | ACC-34-discard-guard | #121 | block | NOT RUN |
| S35 | 8, 6 | live | After the push: `hn delete <name>` expect rc 0. Verify the sandbox, its PVC, the provider `<name>-g` and the pane registration are gone and agent 2 is untouched (`hn list`, process start time unchanged). | ACC-35-delete-after-push | #121 | block | NOT RUN |
| S36 | 6 | live | PROVISIONAL (start path). Recreate: start an agent for the same alias and branch. In the fresh sandbox `git log -1 --format=%H` equals the commit pushed in S30. Record the sandbox name differs from the deleted one or is a fresh object (PVC age). | ACC-36-recreate-recover | #143, #112 | block | NOT RUN |
| S37 | 8 | ref | `uv run pytest -q platform/cli/tests`. Cite the #121 record: every refusal path (uncommitted, untracked, stash, unpushed, in-progress merge or rebase, undeterminable fails closed) and the partial-failure leftovers report (rc 7). | ACC-37-refusal-paths-ref | #121, #118 | block | NOT RUN |
| S40 | 7 | live | Baseline per live agent: `hn status --json` (must be rc 0) and `hn list --json`: pane id, sandbox name, main process start time, a marker typed into each pane. | ACC-40-continuity-baseline | #122 | block | NOT RUN |
| S41 | 7, 3 | live | Disconnect: close the client terminal or drop the network. Reconnect: `herdr --remote <remote-target>`. Compare every agent to S40: same pane, same sandbox, same process start time, input usable, no cross-wiring. Record per agent. | ACC-41-disconnect-reconnect | #25 | block | NOT RUN |
| S42 | 7 | ref | Cite the authorized #122 record of attach-child loss within the retry budget (hn-attach rc 12 not reached) and `uv run pytest -q platform/attach/tests`. | ACC-42-attach-child-loss-ref | #122 | block | NOT RUN |
| S43 | 7, 1 | live | Graceful Herdr restart, performed by the owner or operator per deploy.md (an operator action, not the user path; the client only reconnects). Client: `herdr --remote <remote-target>`. Compare every agent to S40 per agent. Confirm the Herdr state PVC kept session metadata and pane registrations. | ACC-43-graceful-restart | #122, #123 | block | NOT RUN |
| S44 | 7 | live | Forced Herdr pod deletion by the owner or operator. Reconnect and compare every agent to S40, per agent. | ACC-44-forced-pod-deletion | #122 | block | NOT RUN |
| S45 | 7 | live | Herdr image upgrade per upgrade.md, with the new digest from `deploy/images.lock.yaml` and `HN_SMOKE_EXPECT_HERDR_DIGEST` set. Reconnect and compare every agent to S40, per agent. State which of restart, forced restart or upgrade happened (readiness alone is not recovery). | ACC-45-image-upgrade | #122, #123 | block | NOT RUN |
| S46 | 7 | live | Rollback per rollback.md with the agents attached. Record the result with the template in rollback.md section 5 (success or failure, per agent, no cross-wiring). | ACC-46-rollback-result | #110 | disposition | NOT RUN |
| S47 | 7 | owner | Owner records an explicit disposition of the S46 result on #145 (accepted as is, follow-up issue, or retry). A missing disposition blocks MVP done. A rollback failure with a recorded disposition does not by itself block (MVP-D8). | ACC-47-rollback-owner-disposition | #110 | block | NOT RUN |
| S50 | 9, 7 | live | `hn status --json`: expect rc 0 and every row healthy (sandbox phase, registration, reattach, no cross-wire). Fault control by reference: `uv run pytest -q platform/cli/tests` (rc 8 on missing registration or cross-wired pane). | ACC-50-status-clean | #114 | block | NOT RUN |
| S51 | 9, 1 | live | `hn doctor --json --repo-root <trusted-checkout>`: expect rc 0. rc 5 (unknown, for example empty credential metadata) or rc 8 is a failed step. Record each check (config, workspace, credential, image digest, gateway, herdr). | ACC-51-doctor-clean | #114 | block | NOT RUN |
| S52 | 9 | ref | The troubleshooting runbook keyed by exit code exists: docs/runbooks/status.md and platform/contract/exit-codes.md. Cite #114 and #16 records. | ACC-52-troubleshooting-runbook-ref | #114, #16 | block | NOT RUN |
| S53 | 10 | live | From the remote client session: `hn list`, `hn attach <name>` (reopens the pane for a live agent), and a delete already shown in S35. Follow only the documented steps in cli.md; record any undocumented step as a failure. | ACC-53-operator-lifecycle | #121, #25 | block | NOT RUN |
| S54 | 8, 9 | live | After all deletes and recoveries: `hn sweep --dry-run` expect rc 0 and no orphans (sandbox without registration, registration without sandbox, sandboxes in Error). Orphan detection itself is by reference to the #118 record. No bulk deletion (MVP-D9). | ACC-54-sweep-no-orphans | #118 | block | NOT RUN |
| S60 | 14 | offline | Sanitize and scan the publication candidate directory (see the template): `python3 scripts/scan-private-identifiers.py` on the commit candidate; exit 0. Raw logs stay private. | ACC-60-publication-scan | #38 | block | NOT RUN |
| S61 | 14 | owner | Index every (live) criterion of the Definition of MVP done to its authorized run record (this run's authorization, or the earlier per-issue authorization). A live criterion with no run record stays HYP. | ACC-61-run-record-index | #145 | block | NOT RUN |
| S62 | 15 | owner | Owner reviews the sanitized evidence (S01 to S61), records acceptance on #145 and checks off the Definition of MVP done in #126. Agents do not check it off. | ACC-62-owner-acceptance | #145 | block | NOT RUN |

## Definition-of-done coverage

Item titles are the roadmap's bold titles, copied exactly (the lint parses them from the roadmap and compares).

| # | Definition-of-done item | Steps | Evidence | Mode |
|---|---|---|---|---|
| 1 | Deployment | S06, S43, S51 | ACC-06-deployment-ref, ACC-43-graceful-restart, ACC-51-doctor-clean | ref and live |
| 2 | Deployment extensibility | S04 | ACC-04-extensibility-ref | by reference |
| 3 | Native remote access (required) | S10, S11, S12, S13, S41 | ACC-10-client-has-no-k8s-credential, ACC-11-remote-attach, ACC-12-unauthorized-rejected, ACC-13-no-install-stop-update | live |
| 4 | Transparent agent start | S20, S21, S22 | ACC-20-transparent-start-agent-1, ACC-21-start-failure-injection-ref | live (PROVISIONAL) |
| 5 | Multiple independent agents per Herdr workspace | S22, S23, S24, S25 | ACC-23-agent-independence, ACC-24-third-agent-start-and-delete | live (PROVISIONAL) |
| 6 | Scoped Git credentials and end-to-end repository workflow (required) | S30, S31, S32, S35, S36 | ACC-30-edit-commit-push, ACC-31-unrelated-repo-denied, ACC-36-recreate-recover | live |
| 7 | Continuity across Herdr disconnects, restarts and upgrades | S40, S41, S42, S43, S44, S45, S46, S47, S50 | ACC-41-disconnect-reconnect, ACC-45-image-upgrade, ACC-47-rollback-owner-disposition | live |
| 8 | Safe sandbox cleanup | S24, S33, S34, S35, S37, S54 | ACC-33-delete-refused-unpushed, ACC-35-delete-after-push, ACC-54-sweep-no-orphans | live and ref |
| 9 | Operational diagnostics | S50, S51, S52, S54 | ACC-50-status-clean, ACC-51-doctor-clean | live and ref |
| 10 | Operator lifecycle | S11, S53 | ACC-53-operator-lifecycle | live |
| 11 | No experiment dependencies | S03 | ACC-03-no-experiment-dependency | by reference (offline lint) |
| 12 | Gateway operations minimum | S02, S07 | ACC-02-credcheck, ACC-07-gateway-ops-ref | by reference |
| 13 | Accepted residual risks | S05 | ACC-05-residual-risk-acceptance | owner record |
| 14 | Evidence discipline | S01, S02, S60, S61 | ACC-01-authorization, ACC-60-publication-scan, ACC-61-run-record-index | by reference and owner |
| 15 | MVP acceptance (final step; #145) | S62 | ACC-62-owner-acceptance | owner |

## Failed-step rules

1. **A failed step is a recorded result, never a PASS.** Record `FAIL`, the rc and the observation in the evidence record. Never retry silently to turn it green, never edit an earlier record, never skip a step to keep the run moving, and never mark a step PASS in this file. A retry is a new, separately recorded attempt within the authorized retry budget.
2. **An unrun, blocked or undeterminable step is not a pass.** `NOT RUN`, `BLOCKED` and `UNKNOWN` all fail closed (for example `hn` rc 5, `hn doctor` rc 5, credcheck rc 12).
3. **Failures that block MVP done** (On failure = `block`): every step except S46. In particular: any failure of remote access (S10 to S13), transparent start (S20 to S22), independence (S23 to S25), credentials and the repository workflow (S30 to S36), deletion protection (S33 to S35), any continuity failure after disconnect, graceful restart, forced deletion or upgrade (S40 to S45), a non-zero `hn status`, `hn doctor` or `hn sweep --dry-run` (S50, S51, S54), use of the break-glass path for a user step, a cross-wired pane or a lost agent, a credential found in the Herdr pod, an undocumented step needed (S53), and a missing owner record (S01, S05, S47, S61, S62).
4. **A rollback failure (S46) does not by itself block MVP done (MVP-D8).** It requires the owner's explicit disposition (S47). The result and the disposition are both recorded. Without a recorded disposition the item is not done.
5. **STOP rules apply immediately.** A STOP condition in the authorization record halts the run. Stop, record the state, and report. Do not repair live state outside the authorized scope.
6. A failure that reveals a defect is filed against the owning issue (out of scope for #145). The run is repeated from the failed step's phase only if the owner authorizes it.
7. A step that cannot run because the start path is not implemented is `BLOCKED` (PROVISIONAL steps S20, S22, S24, S36 until ADR-0003 is accepted and the provisioner exists).

## Operator break-glass path (not counted)

For diagnosis when a user-path step failed, an operator on the operator workstation (with Kubernetes and gateway credentials) can run `hn` directly and, for pane operations, `kubectl exec` into the Herdr pod (the operator-only fallback of the live validation sequence). This is not the user path. Using it does not satisfy any step. It stays outside the evidence of S10 to S54, which must come from the remote client. Its use is recorded as an incident note, and a step that depended on it is recorded `FAIL`. Operator actions that the runbook itself assigns to the owner or operator (S43 to S45 restarts, upgrade and rollback) are not the break-glass path, because the user path is the client that reconnects afterwards.

## Evidence record format

Each `ACC-<nn>-<slug>` record holds: step id, UTC start and end, the exact command, the observed rc and a sanitized excerpt, the authorization comment URL, the image digests, the result (`PASS`, `FAIL`, `BLOCKED`, `UNKNOWN`) and who recorded it. Records are written to the private directory first. Only the sanitized form (see the template) is committed or attached. The committed copy of this runbook never carries a result other than `NOT RUN`.
