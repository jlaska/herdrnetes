# Runbook: Herdr image upgrade with sandboxes attached

Agent-generated; offline procedure. Implements part of #122. Live steps are marked and need an explicit owner authorization record. Readiness alone is not session recovery: a Ready pod is not evidence that panes reattached.

## Preconditions

1. [ ] New Herdr image is referenced by `@sha256:` digest only and passed the digest-pin lint.
2. [ ] `hn status` is healthy (exit 0) before starting; record it. Two or more sandboxes are attached.
3. [ ] Every sandbox's work is pushed or accepted at risk (`hn repo status <name>`): an upgrade must not need sandbox deletion.
4. [ ] Rollback target digest and `rollback.md` are at hand; a copy of `session.json` is saved (see `rollback.md`).
5. [ ] (live) Owner authorization record for this upgrade; credential expiry recorded.

## Procedure (live; needs owner authorization)

1. Owner commits the new digest in the GitOps overlay; Argo rolls the StatefulSet (graceful: the pod is terminated and recreated; the home PVC persists).
2. Do not delete sandboxes or panes by hand.
3. Poll `hn status` (bounded). Expected: pod ready, then every row `registered`, `reattach=auto`, healthy, `input_ready` true, no `cross_wired`.
4. Run the smoke suite with `HN_SMOKE_PREV_HERDR_DIGEST` (the old digest, recorded before the bump) and `HN_SMOKE_EXPECT_HERDR_DIGEST` set; its upgrade step checks the digest changed and re-runs the reattach checks per sandbox.
5. Record per-sandbox results and the Herdr `persist.restore` outcome.

## Distinguish what happened

| Event | How it differs |
| --- | --- |
| graceful restart (rollout) | SIGTERM, saved layout written, same PVC; the expected path here (HYP: Herdr's v0.9.4 changelog says the server log records why it stopped; that the layout is saved on SIGTERM is not source-verified here) |
| forced restart | pod deleted/killed without grace; the saved layout may be older. Expected (ADR-0002): agents keep running in their sandboxes, panes reattach after the pod returns. Check and per-agent result slots: `smoke.md` "Forced Herdr pod deletion" |
| upgrade | new binary reads the saved layout (SNAPSHOT_VERSION must not be lower than the file's, see `rollback.md`) |

Report each separately; do not call a restart evidence for an upgrade.

## If it fails

Stop. Do not retry blindly. Follow `rollback.md`. A failed upgrade is a recorded result with an owner disposition.
