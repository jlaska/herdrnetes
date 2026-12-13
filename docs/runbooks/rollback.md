# Runbook: Herdr image rollback with sandboxes attached

Agent-generated; offline prediction and procedure. Implements #110. Live steps are marked and need an explicit owner authorization record. No rollback has been run; the prediction below is a hypothesis from pinned source, not evidence.

## 1. Offline prediction (source-read, HYP)

Pinned source: Herdr tags v0.9.4 (commit `7e26bad94044eba205033111a0ce8033ede7e24f`) and v0.9.5 (commit `2ecf19a95fc3a7fff75b6ce3655ef04f4625ec01`), read from a local checkout; no network or cluster used.

| Fact | Source |
| --- | --- |
| session snapshot format version is 3 in both tags | `src/persist/snapshot.rs:12` `SNAPSHOT_VERSION: u32 = 3` at v0.9.4 and v0.9.5 |
| a snapshot with `version > SNAPSHOT_VERSION` is rejected: `snapshot version N is newer than supported M` | `src/persist/snapshot.rs:486-492` (`parse_snapshot`) |
| the loader then logs outcome `unsupported_version`, "session file is from a newer herdr version, ignoring", and restores nothing | `src/persist/io.rs:113-122` |
| other load outcomes: `missing`, `read_error`, `parse_error` | `src/persist/io.rs:100-130` |
| `src/persist/` is byte-identical between v0.9.4 and v0.9.5 | `git diff v0.9.4 v0.9.5 --stat -- src/persist` is empty |
| the only `agent_resume` change is the reserved native-state source list; hn-attach registers `source = herdrnetes-openshell`, not a reserved source | `git diff v0.9.4 v0.9.5 -- src/agent_resume.rs` |
| pane `agent_resume` is `{source, agent, argv}` with unknown JSON fields tolerated (no `deny_unknown_fields`) | `src/persist/snapshot.rs` (`PaneSnapshot`, `PaneAgentResumeSnapshot`; `grep -c deny_unknown_fields` is 0) |

**Predicted outcome for rollback v0.9.5 to v0.9.4 (HYP):** the older binary reads the v0.9.5-written `session.json` (same version 3, same persist code). Both registrations are present, `hn status` shows both rows registered with `reattach=auto`, identity unchanged (the registration records the sandbox start time, which a Herdr rollback does not change), input usable, no cross-wiring. Outcome in the server log: no `unsupported_version`. This predicts the rollback works; it is falsified by any row failing, by a `persist.restore` outcome other than the normal restore, or by changed registration identity.

**Predicted outcome for a rollback across a snapshot-version bump (HYP, not applicable to 0.9.x):** the older binary ignores the newer file and starts with no layout. Registrations would be lost until `hn attach` recreates panes; a later save by the older binary may overwrite the newer file (inference from the loader returning no snapshot; not source-verified). Treat that as the failure to prevent: keep a copy of `session.json` before any upgrade.

Not covered by the prediction: other files changed between v0.9.4 and v0.9.5 (`src/remote/attach.rs`, `src/terminal/state.rs`, `src/app/actions.rs`, `src/client/shell/`, `src/detect/`, `src/integration/`), PVC format, config schema (`config.toml`) differences, the OpenShell binary, and anything outside `src/persist/` and `src/agent_resume.rs`.

## 2. Preconditions

1. [ ] Rollback target digest known and pinned; the image that was running before the upgrade is still pullable.
2. [ ] Before the upgrade: copy of `session.json` saved off the PVC (operator-side, sanitized if published).
3. [ ] Two sandboxes attached and `hn status` healthy before the rollback; record it.
4. [ ] (live) Owner authorization record for this rollback.

## 3. Procedure (live; needs owner authorization)

1. Owner reverts the digest in the GitOps overlay (a revert commit, not a force-push); Argo rolls the StatefulSet.
2. Do not delete sandboxes, panes or the PVC.
3. Poll `hn status` (bounded). Expect each row: registered, `reattach=auto`, healthy, `input_ready` true, not `cross_wired`; `herdr:` lines show pod ready and a normal restore outcome.
4. Score per sandbox: identity unchanged (EXP-009 measurement M4), input usable (M5), no cross-wiring. Run `smoke.md` live mode.
5. Record per-sandbox results, the Herdr digests before and after, and the `persist.restore` outcome.

## 4. Failed rollback is a recorded result

If any sandbox fails a check: stop; do not retry blindly or edit `session.json` by hand. Record the result with the prediction, observed rows and logs (sanitized) on #110, and ask the owner for a disposition. Recovery options for the owner to choose: restore the saved `session.json` and restart Herdr; roll forward to the previous digest; `hn attach <name>` per row. A failed rollback does not by itself block MVP done, but it requires the owner's explicit disposition, recorded on #110, before MVP done is declared (MVP-D8, owner 2026-12-12).

## 5. Result record template

```text
Date / owner authorization record:
Herdr digest before / after:
Prediction (section 1) held: yes / no, because:
Sandbox  identity-unchanged  input-usable  cross-wired  reattach=auto
  A
  B
persist.restore outcome:
Owner disposition:
```
