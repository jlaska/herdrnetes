# EXP-008 Stage D0: Option A implementation (agent-generated; offline only; not approved)

> **Status:** D0 is implemented and tested offline and locally. The owner authorized D0 only (issue
> [#39 comment](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7246142754), 2026-11-28).
> - No cluster, gateway, IdP, credential, model call, image push or workflow activation was used.
> - **D1 and D2 are not authorized.**
> - **D1 is BLOCKED** on the D-4 owner facts ([SECURITY-PREREQS.md](SECURITY-PREREQS.md)).
> - ADR-0001 and the requirements are unchanged. Nothing here is an accepted finding.
>
> Design: [STAGE-D-PROPOSAL.md](../STAGE-D-PROPOSAL.md) (draft PR #54), Amendments 1 and 2.

Option A has five parts:
- an ordinary Herdr shell pane runs `hn-attach <sandbox>`;
- `hn-attach` registers Herdr's self-reported resume command and runs the pinned OpenShell 0.1.9
  `sandbox connect` as a child;
- after any exit, `hn-attach` classifies the outcome from the sandbox's authoritative state;
- OpenShell owns the agent process;
- Herdr owns the terminal.

There is no Herdr or OpenShell source change.

## Layout

| Path | What | Owner of evidence |
|---|---|---|
| `image/hn-attach` | The wrapper: POSIX sh, 261 lines, sha256 `7058636fece941528620476c6ea4df2ba1eda518be6c9d7a659b916352369bcb` | [reports/hn-attach.md](reports/hn-attach.md) |
| `image/` (Containerfile, entrypoint, config, ssh_config, build.sh) | Pinned Herdr images H_A (0.9.4), H_B (0.9.5) and H_B2 (the 0.9.5 digest-only control). Claude Code and Codex are removed. | [VERSIONS.md](VERSIONS.md), [reports/image.md](reports/image.md) |
| `local/` | Real local Herdr 0.9.4/0.9.5 plus a stub `openshell`: restore, SIGKILL, cross-version and lease trials. `lease.sh` is the shared wrap-aware input-lease classifier. | `local/evidence/1128-211203/` (initial), `1128-213803/` (after the review fixes), `1128-223024/` (pane signal check), `1128-230946/` (lead's final run) |
| `k8s/` | Scratch-only templates: namespace, Herdr StatefulSet with a persistent home PVC, tmpfs state, Secret-file reference, egress NetworkPolicy, P3 pod | [reports/d1.md](reports/d1.md) |
| `d1/` | The D1 harness (`staged1.sh`; dry-run by default) and [PROTOCOL.md](d1/PROTOCOL.md), which covers the D1 sequence and the D2 reuse plan | [reports/d1.md](reports/d1.md) |
| `SECURITY-PREREQS.md` | D-4 gateway auth/RBAC analysis from the pinned source, the D1 blocker logic and the owner-only checks | [reports/security.md](reports/security.md) |
| `reports/review-sonnet.md` | Independent security and lifecycle review. All majors were fixed; one nit was declined, with the reason given. | — |
| `proposed-workflow-exp008d-herdr-image.yml` | Inactive build-only workflow; the owner installs it | — |

## Running the offline tests

Set `KUBECONFIG=/dev/null` for every command.

| Suite | Command | Result (lead's integration run) |
|---|---|---|
| hn-attach unit (dash and `bash --posix`) | `DASH=<dash binary> tests/hn-attach/run.sh` | PASS 215 / 0 / 0 |
| Lease classifier | `local/lease-selftest.sh` | PASS 21 / 0 |
| Local Herdr integration | `local/run.sh --versions "0.9.5 0.9.4"` (about 6 min) | PASS 65 / 0 / 0 |
| Image | `tests/image/run.sh` (add `REBUILD_CHECK=1` for the rebuild comparison) | PASS 71 / 0 / 1 (74 / 0 / 0 with the rebuild check) |
| D1 harness, plus the Stage C/C4 suites | `RUN_EXISTING=1 tests/d1/run.sh` | PASS 402 / 0 / 1 (needs shellcheck on PATH) |

## What D0 showed, and what it did not

The following was **shown locally**, at n=1 per scenario, with a stub OpenShell:
- With Herdr 0.9.4 and 0.9.5:
  - the resume registration survives a clean stop;
  - it survives a SIGKILL more than 5 s after registration;
  - it is lost on a SIGKILL 1 s after registration (recorded);
  - it is typed exactly once after restart;
  - it does not replay a prior command;
  - it is released on detach with a higher `--seq`;
  - a refused restored run, on an identity change, clears it.
- Sessions round-tripped 0.9.4 ↔ 0.9.5 (schema v3, no backups).
- A headless server types the resume **without** a client attached (Amendment 2; confirmed in source).

The following is **not shown**:
- behaviour against a real OpenShell gateway, real `ssh` or `ssh-proxy`, or real input-lease timing;
- behaviour on Kubernetes;
- any credential path;
- any real agent.

Those belong to D1 and D2.
