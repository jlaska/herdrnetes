# Runbook: smoke suite and per-image-bump checklist

Agent-generated; offline. Implements #122. What it proves and does not prove: `tests/smoke/PROVES.md`. Live steps are marked and need an explicit owner authorization record for the specific run; nothing in this repository grants it.

## Offline (fixture mode)

```text
uv run pytest -q tests/smoke
uv run python tests/smoke/run_smoke.py --mode fixture [--json]
```

Exit of `run_smoke.py`: 0 pass, 1 a step failed, 2 usage, 3 live refused, 4 blocked. Until the `hn` commands exist the fixture run is blocked (reported, not passed).

## Per-image-bump checklist

Run after every change to the Herdr image digest, agent image digest, or OpenShell/Herdr version pin.

1. [ ] Digest pins and lints pass in CI (`tools/digest_pin_lint.py`, `tools/coupling_lint.py`).
2. [ ] Fixture-mode smoke passes in CI.
3. [ ] (live; needs owner authorization) The owner posts, unedited, a comment containing the exact line `AUTHORIZE smoke namespace=<ns> gateway=<gw> workspace=<ws>` (matching the run's values; no agent attribution footer; younger than `HN_SMOKE_AUTH_MAX_AGE_HOURS`, default 72); record its URL (the report records its `updated_at`) and the credential expiry (no run within 24 h of expiry).
4. [ ] (live) With two sandboxes attached, run the suite; both sandboxes pass every per-sandbox check.
5. [ ] (live) For a Herdr image bump follow `upgrade.md`; the suite's upgrade step needs `HN_SMOKE_EXPECT_HERDR_DIGEST`.
6. [ ] (live) Attach the per-sandbox result JSON (sanitized; no hostnames or principals beyond role names) to the PR or issue.
7. [ ] If a check fails: do not promote; follow `rollback.md`; record the result and owner disposition.

## Continuity steps (REQ-009, REQ-019; MVP-D7)

After the upgrade check, per agent (two agents in one Herdr workspace): `same_workspace`, `distinct_pane`, `pvc_bound` (own bound PVC), `conversation_resumes` (own conversation), plus `pvc_distinct` and `conversation_distinct`. Then:

| Step | What happens | Pass means |
| --- | --- | --- |
| `d7:*` | a third agent is started and deleted (plain `hn delete`, clean tree) while the two continue | the two have the same pane and agent process start time afterwards, no cross-wiring |
| `reconnect:*` | the Herdr client disconnects and reconnects | same pane and process start per agent |
| `attach_kill:*` | the hn-attach child of one agent is killed; bounded settle polls are the retry budget | same pane and process for it, the other agent unchanged |
| `forced_pod_delete:*` | the Herdr pod is deleted without grace | see below |

**Forced Herdr pod deletion (ADR-0002; `upgrade.md` "forced restart").** Expected outcome: the pod UID changes; every agent keeps running in its sandbox (same process start; conversation still resumes); panes reattach after the pod returns (a new pane id is acceptable; registered, `reattach=auto`, not cross-wired); the restored layout may be older than the last save, which is recorded (`layout_recorded`: `older` or `saved` pass, `unknown` fails), never asserted current. Result slots per agent: `forced_pod_delete:agent_running`, `:pane_reattached`, `:conversation_resumes` (blocked slots are emitted per agent when the step cannot run). This is a forced restart, not evidence for a graceful restart or an upgrade.

Live probes (all optional inputs; unset means the step is **blocked**, never pass): `HN_SMOKE_PANE_CMD` (runs in the Herdr pod with the sandbox name appended; prints `{"pane","workspace"}`), `HN_SMOKE_AGENT_START_CMD` (in the sandbox; prints the agent process start time), `HN_SMOKE_CONV_CMD` (in the sandbox; prints `{"id","resumes"}`), `HN_SMOKE_LAYOUT_CMD` (in the Herdr pod; prints `saved` or `older`). PVC lookup assumes the label `openshell.io/sandbox=<name>` (unverified). Disruptive: `HN_SMOKE_RECONNECT_CMD` (the operator's command that disconnects and reconnects the native `herdr --remote` client; blocked on #25, sshd sidecar transport), and `HN_SMOKE_ALLOW_FORCED_POD_DELETE=1` for the forced deletion; both sit behind the same owner authorization record. Not run by this change.

## Live mode

(live; needs owner authorization)

```text
export HN_SMOKE_LIVE_AUTHORIZATION=https://github.com/jlaska/herdrnetes/issues/<n>#issuecomment-<id>   # verified with `gh api`: owner author, exact AUTHORIZE line, unedited, fresh
export HN_SMOKE_GH_BIN=/absolute/path/to/gh   # required; called with --hostname github.com and GH_HOST/GH_ENTERPRISE_TOKEN/GH_REPO unset
export HN_SMOKE_NAMESPACE=... HN_SMOKE_GATEWAY=... HN_SMOKE_WORKSPACE=... HN_SMOKE_ALIAS=...
export HN_SMOKE_OPERATOR_PRINCIPAL=... HN_SMOKE_HERDR_PRINCIPAL=...
export HN_SMOKE_EGRESS_URL=<https URL the policy must deny>
export HN_SMOKE_EGRESS_ALLOWED_URL=<https URL the policy allows>   # positive control: a broken network is not a denial
export HN_SMOKE_AUDIT_CMD='<command; run with --since <UTC time>; prints {"principal":..,"verb":..,"sandbox":..} per line>'
export HN_SMOKE_PREV_HERDR_DIGEST=sha256:<Herdr digest that ran BEFORE the bump>
export HN_SMOKE_EXPECT_HERDR_DIGEST=sha256:<new Herdr digest>   # after the owner's GitOps bump
uv run python tests/smoke/run_smoke.py --mode live --json
# or: HN_SMOKE_MODE=live uv run pytest -q tests/smoke/test_smoke_live.py -s
```

**Residual risk (owner-accepted, pending the dedicated agent identity):** agents share the owner's GitHub account, so an agent holding the owner's token could post a conforming comment. The check proves a specific, fresh, unedited owner-account comment exists, not that a human wrote it. Review the comment history before a live run.

Refused (exit 3) unless the authorization comment verifies; gh missing, offline or erroring also refuses. `hn create` is assumed to print the new sandbox name on stdout; the suite acts only on names that `hn create` reported in this run. Smoke sandboxes are real and are never deleted automatically. The report ends with a cleanup list: for each sandbox created by the run, `hn delete <name> --discard-unpushed-work --confirm <name>`, and `git push origin --delete smoke/<id>` for the branch unique to this run. The operator or owner runs these and records them in the evidence; the deletion-protection step deliberately leaves one dirty sandbox.

`kubectl rollout restart` on a GitOps-managed StatefulSet may interact with Argo CD selfHeal or sync (a revert or an in-flight sync can race the restart). Check the Application's sync policy before the live run; the namespace is bound by the authorization comment, and the suite refuses to start otherwise. The restart step requires the Herdr pod UID to change.
