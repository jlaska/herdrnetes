# Runbook: troubleshooting by exit code

Agent-generated; offline. Implements the #114 criterion "troubleshooting runbook keyed by `hn` exit code" (REQ-020). The codes are defined by the [exit-codes contract](../../platform/contract/exit-codes.md); this page adds the cause, a read-only way to confirm it and the next step. A test (`tests/policy/test_troubleshooting_runbook.py`) fails when a code in the contract has no entry here. Every confirm command below is read-only. Nothing here has been run against a live system; the live steps need owner authorization.

Start with `hn doctor` (config, credential workspace, image digest, credential expiry, allowlist consistency, gateway and Herdr reads) and `hn status` ([status runbook](status.md)). Other pages: [cli](cli.md), [credential rotation](credential-rotation.md), [rollback](rollback.md).

## `hn`

### hn rc 0 (ok)

Cause: success; for `hn status` every sandbox and Herdr healthy. Confirm: nothing to do. Next step: none. A `skip` line in `hn doctor` means that check was not configured, not that it passed.

### hn rc 1 (error)

Cause: an unexpected internal error (a bug; never used for an expected refusal). Confirm: re-run the same command and keep the traceback. Next step: do not retry a mutating command blindly; run `hn status` to see what state is visible, then file an issue with the sanitized traceback (no tokens, hostnames or workspace ids).

### hn rc 2 (usage)

Cause: bad arguments, a configuration that does not load, `--discard-unpushed-work` without `--confirm`, or a command that is not implemented yet. Confirm: `hn doctor` reports an invalid config as a problem with the validation message. Next step: fix the argument or the config file named in the message ([cli](cli.md)); nothing was changed.

### hn rc 3 (guard)

Cause: identity or guard refusal: wrong principal, create-form guard, name rule, `--confirm` not the exact name, or the delete audit line could not be written. Confirm: the refusal message names the guard; check the active principal with the configured `principal_argv` command and the name against `platform/contract/names.tsv`. Next step: use the correct principal or name; never bypass the guard. Nothing was changed.

### hn rc 4 (at-risk)

Cause: deletion protection refused because work is at risk (dirty tree, untracked files, unpushed commits, stash, in-progress operation). Confirm: the refusal lists the causes; `hn status` shows `dirty` and `unpushed` per row. Next step: push or save the work, then retry; only the owner decides on `--discard-unpushed-work --confirm <exact name>`, which writes an audit line.

### hn rc 5 (unknown)

Cause: state could not be determined, so it fails closed and is refused exactly like 4. Examples: the probe could not run (sandbox not Ready), Herdr `session.json` or the pane list is unreadable, the `sandbox list` output is unparseable, a credential file or expiry metadata is unreadable. Confirm: `hn status` and `hn doctor` name the unknown item (`unknown`, `unreadable`, `unparseable`). Next step: restore the ability to read it (pod Ready, Herdr reachable, credential file mounted) and re-run; do not delete while the work state is unknown.

### hn rc 6 (gateway)

Cause: the gateway or its authentication failed (list/get/delete). Confirm: `hn doctor` gateway check; `openshell -g <gateway> sandbox list --workspace <workspace>` (read-only). Next step: check the gateway is reachable and the credential is valid ([credential rotation](credential-rotation.md)); for a login failure inside a pane see rc 13.

### hn rc 7 (partial)

Cause: a multi-step command (typically `hn delete`) succeeded in part; the cleanup list was printed. Confirm: re-read the printed list; `hn status` shows leftover registrations (orphan row) and `hn list` leftover sandboxes. Next step: complete exactly the listed cleanup steps one at a time; 7 is never reused for status or doctor.

### hn rc 8 (unhealthy)

Cause: `hn status` found at least one named unhealthy row (missing registration, cross-wired pane, stale identity, phase not Ready, hn-attach rc 10/11/12/13, a pane with `restore_error`, a registered agent pane missing from the live Herdr), or `hn doctor` reported a warning or problem. Confirm: the row and its problem text on stdout; `hn status --json` for tooling. Next step: apply the matching response in the [status runbook](status.md) table. 5 wins over 8 when something is also unknown.

### hn rc 13 (auth-failed, passed through)

Cause: `hn` never generates 13; it appears only as an `hn-attach` exit code surfaced by `hn status` (`last hn-attach rc 13`) or relayed from `hn attach`. The gateway login failed or timed out, or `sandbox get` answered `Unauthenticated`. Confirm: `hn status` names the row with rc 13; `hn doctor` credential check shows expiry (read-only). Next step: see [hn-attach rc 13](#hn-attach-rc-13-auth_failed).

## `hn-attach`

`hn-attach` runs inside a Herdr pane; its codes appear as `last hn-attach rc N` in `hn status`. Meanings and the "Herdr resume released" column are in the contract.

### hn-attach rc 0 (detach)

Cause: normal end of the attach session. Confirm: the pane returned to the shell; the resume is released, so `hn status` now reports a missing registration for this sandbox (expected after a detach). Next step: none, or `hn attach <name>` to reattach.

### hn-attach rc 2 (usage or validation)

Cause: bad argument count, invalid expected-start value, sandbox name failing `names.tsv`, a credential workspace that is `default` or missing, or an unusable state directory. Confirm: the stderr line `hn-attach: invalid ...`; `credcheck file <path>` validates the credential file offline (never prints values). Next step: fix the name or credential file; the registration is not released.

### hn-attach rc 3 (baseline unavailable)

Cause: cannot read `main_process_started_at_ms` for the baseline, including baseline retries exhausted. Confirm: `openshell sandbox get --workspace <workspace> -o json <name>` (read-only). Next step: fix gateway reachability or the sandbox, then `hn attach <name>`; the resume is not released.

### hn-attach rc 10 (terminal)

Cause: the sandbox main process has exited or is in a terminal phase. Confirm: `hn status` phase; `sandbox get` as above. Next step: recover or delete the sandbox deliberately (`hn delete` runs deletion protection); do not re-attach blindly.

### hn-attach rc 11 (identity changed)

Cause: the main process start time differs from the registered baseline (restarted or replaced); attach is refused. Confirm: `hn status` row "registration identity differs". Next step: first verify the sandbox was intentionally replaced or restarted (`hn status`, `openshell sandbox get`); if it was not, treat it as an incident and do not attach. Only then `hn attach <name>` to register the new identity.

### hn-attach rc 12 (retries exhausted)

Cause: the retry budget for an interruption ran out (gateway or network down for the whole budget). Confirm: `hn doctor` gateway check; the `hn-attach` log lines in the pane. Next step: restore connectivity, then `hn attach <name>`.

### hn-attach rc 13 (auth_failed)

Cause: gateway login failed or timed out; no silent retry. Confirm: `credcheck meta` (or `hn doctor` credential check) for expiry; `credcheck file <path>` for file validity. Next step: [credential rotation](credential-rotation.md) section "On rc 13 `auth_failed`".

### hn-attach rc 127 (no ssh)

Cause: the internal ssh shim found no `ssh` in PATH (image defect). Confirm: `command -v ssh` in the pane (read-only). Next step: report the image; it needs a rebuild ([agent image](agent-image.md)).

### hn-attach rc 129 and 143 (SIGHUP, SIGTERM)

Cause: the pane or pod was stopped (128+N). The saved Herdr resume is not released. Confirm: `hn status` shows the registration. Next step: usually none; Herdr restores the pane. If not restored see the restore problems in the [status runbook](status.md).

### hn-attach rc 130 (SIGINT)

Cause: user cancel. The resume is released. Confirm: `hn status` shows a missing registration. Next step: `hn attach <name>` to reattach.
