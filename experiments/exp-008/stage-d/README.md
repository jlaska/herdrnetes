# EXP-008 Stage D0: Option A implementation (agent-generated; offline only; not approved)

> **Status:** D0 is implemented and tested offline and locally. The owner authorized D0 only (issue
> [#39 comment](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7246142754), 2026-11-28).
> - No cluster, gateway, IdP, credential, model call, image push or workflow activation was used.
> - **D1 and D2 are not authorized.**
> - **D1 is BLOCKED** on the D-4 owner facts ([SECURITY-PREREQS.md](SECURITY-PREREQS.md)).
> - ADR-0001 and the requirements are unchanged. Nothing here is an accepted finding.
>
> Design: [STAGE-D-PROPOSAL.md](../STAGE-D-PROPOSAL.md), Amendments 1 and 2. PR #54 was squash-merged to `main` at
> `714b5d267c1ddba767c7a0614f0e2d3b4e67e608`.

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
| `image/hn-attach` | The wrapper: POSIX sh, 283 lines, sha256 `b4ecc6afd3aec93c07398fa0d39c71b97083582406a2ec2936c307bf1a8a4bd1` (D1; the D0 revision was `7058636f…9bcb`, 261 lines) | [reports/hn-attach.md](reports/hn-attach.md) |
| `image/` (Containerfile, entrypoint, config, ssh_config, build.sh) | Pinned Herdr images H_A (0.9.4), H_B (0.9.5) and H_B2 (the 0.9.5 digest-only control). Claude Code and Codex are removed. | [VERSIONS.md](VERSIONS.md), [reports/image.md](reports/image.md) |
| `local/` | Real local Herdr 0.9.4/0.9.5 plus a stub `openshell`: restore, SIGKILL, cross-version and lease trials. `lease.sh` is the shared wrap-aware input-lease classifier. | `local/evidence/1128-230946/` (lead's final run, complete). For the earlier runs only `records.txt` and `binaries.txt` are kept: `1128-211203` (initial), `1128-213803` (after the review fixes), `1128-223024` (pane signal check). See [local/evidence/README.md](local/evidence/README.md). |
| `k8s/` | Scratch-only templates: namespace, Herdr StatefulSet with a persistent home PVC, tmpfs state, Secret-file reference, egress NetworkPolicy, P3 pod | [reports/d1.md](reports/d1.md) |
| `d1/` | The D1 harness (`staged1.sh`; dry-run by default; its `herdr` step includes a credential-file readability preflight) and [PROTOCOL.md](d1/PROTOCOL.md), which covers the D1 sequence and the D2 reuse plan. `owner-identity-check.sh` is the **owner-only** O-6/O-7 script; agents never run it. | [reports/d1.md](reports/d1.md), [SECURITY-PREREQS.md](SECURITY-PREREQS.md) section 7 |
| `d2/` | **D2 preparation (proposal only, not implemented, not authorized):** the H_B image smoke-test evidence for scan v2 (`d2/evidence/scan-image-1203/`, script `tests/d1/scan-image.sh`) and the proposal review record. Design: [STAGE-D2-PROPOSAL.md](../STAGE-D2-PROPOSAL.md) | [d2/reports/review-d2-proposal.md](d2/reports/review-d2-proposal.md) |
| `SECURITY-PREREQS.md` | D-4 gateway auth/RBAC analysis from the pinned source, the D1 blocker logic and the owner-only checks | [reports/security.md](reports/security.md) |
| `reports/review-sonnet.md` | Independent security and lifecycle review. All majors were fixed; one nit was declined, with the reason given. | — |
| `proposed-workflow-exp008d-herdr-image.yml` | Inactive build-only workflow; the owner installs it | — |

## Running the offline tests

Set `KUBECONFIG=/dev/null` for every command.

Closeout re-run, 2026-11-29, under `env -i` with a controlled PATH:
- PATH: a directory holding only the real `shellcheck` 0.11.0 (and `kubeconform` 0.8.0 for that run), then Homebrew
  (`uv`, `jq`), then `/usr/bin:/bin`. No mise shims.

| Suite | Command | Result |
|---|---|---|
| hn-attach unit (dash 0.5.13.6 and `bash --posix`) | `DASH=<dash binary> tests/hn-attach/run.sh` | PASS 215 / 0 / 0 |
| Lease classifier | `local/lease-selftest.sh` | PASS 21 / 0 |
| Local Herdr integration | `local/run.sh --versions "0.9.5 0.9.4"` (about 6 min) | PASS 67 / 0 / 0 with the D1 `hn-attach` (`b4ecc6af…`), evidence `local/evidence/1130-114605/` (reports/d1-preflight.md §2.6a). Earlier runs used the D0 `hn-attach`. |
| Image | `tests/image/run.sh` | PASS 71 / 0 / 1. The skip is the rebuild check. |
| Image, **separate verified run** | `REBUILD_CHECK=1 tests/image/run.sh`, after building r1 with the same `OUT_DIR` | PASS 74 / 0 / 0. H_A, H_B and H_B2 are bit-identical, and the digests equal [VERSIONS.md](VERSIONS.md). |
| D1 harness, plus the Stage C/C4 suites | `RUN_EXISTING=1 tests/d1/run.sh` (shellcheck required on PATH) | PASS 475 / 0 / 1. The skip is kubeconform. C4: 61 Python + 338 shell. C0-C3: 28 Python + 176 shell. |
| D1 harness, **separate verified run** | `KUBECONFORM=1 tests/d1/run.sh` (downloads public schemas) | PASS 475 / 0 / 1. kubeconform `-strict`: 7 resources valid. The skip is RUN_EXISTING, which is covered by the row above. |
| Stage A ACK matcher | `bash local/tests/ack-test.sh` (from `experiments/exp-008/`) | passed 61, failed 0 |

The D1 count rose from 402 to 475. The 73 new assertions cover:
- the credential-file preflight: parser cases, the stub-exec stop and pass, and the rendered manifest values;
- the owner-only identity script against a stub `openshell`.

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
