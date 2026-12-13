# Runbook: `hn` operator CLI and `hn-attach`

Status: offline-built (agent-generated, MVP workstream E, issues #121 and #118). Nothing here has been run against a live gateway, cluster or Herdr. Sections marked **(live; needs owner authorization)** are steps for a later, separately authorized run. Design of record: [mvp-platform design](../design/mvp-platform.md) sections 3 and 4 E. Exit codes: [exit-codes contract](../../platform/contract/exit-codes.md).

## Install

```sh
uv tool install ./platform/cli        # installs `hn` (stdlib only at runtime)
hn --help
```

`hn` runs on the operator workstation under the operator's own OpenShell OIDC session. It is not shipped in the Herdr image (ADR-0002 decision 1): Herdr never creates or deletes sandboxes. `hn-attach` (`platform/attach/hn-attach`, POSIX sh) is the only component that runs in a Herdr pane.

## Configuration

`~/.config/herdrnetes/config.toml` (override with `--config` or `HN_CONFIG`). No secrets, no baked-in workspace or namespace. Example with placeholders:

```toml
[gateway]   name = "<gateway>"; workspace = "<workspace>"      # workspace must not be "default"
[herdr]     access = "kubectl"                                  # or "remote" (target = "<ssh target>")
            namespace = "<namespace>"; pod = "herdr-0"
            session_path = "/home/herdr/.config/herdr/session.json"   # ASSUMED location; verify live
[images]    agent = "<registry>/<path>@sha256:<64 hex>"         # digest only; tags refused
[providers] inference = "<provider name>"
[repos.<alias>] url = "https://<host>/<owner>/<repo>"
[create]    ready_timeout_s = 300; ready_poll_s = 2             # allowed_flags defaults to the four safe flags
[delete]    scan_roots = ["/sandbox"]; probe_timeout_s = 60; audit_log = "~/.local/state/herdrnetes/delete-audit.log"
[identity]  operator_principal = "<principal>"; herdr_principal = "<herdr principal>"
            principal_argv = ["<command>", "<args>"]            # prints the ACTIVE principal on one line
```

Identity guard (create, delete) is a positive allowlist: `identity.operator_principal` is required (a config error if `[identity]` is present without it; the guard refuses if it is absent) and the active principal must equal it exactly. `hn` also refuses (exit 3) when `principal_argv` or `herdr_principal` is not configured, when the command fails or prints other than one line, or when the principal equals `herdr_principal`. Use an absolute path as `principal_argv[0]`; a bare command name is resolved through `PATH`. `hn attach` and `hn list` deliberately have no identity guard: they do not mutate the gateway. **Open item:** the repository has no fixture showing how the OpenShell CLI reports the active principal, so the query is a config-declared command, not an assumed subcommand. The owner should supply the real command; Herdr's role-`user` identity remains accepted residual risk and `hn` does not claim to enforce it.

## Commands

| Command | What it does | Refusals (exit) |
| --- | --- | --- |
| `hn create <alias> [--branch B] [--name-hint H]` | identity guard; picks `hn-<slug8>-<id5>` against `sandbox list`; `sandbox create --workspace W --name N --from <digest> --provider <inference> -- hn-launch`, built from config only; waits for Ready (bounded); `hn.repo.hydrate`; reads the start time; opens or reuses the Herdr workspace titled with the alias, labels the pane with the sandbox name (`herdr pane rename`), and sends `hn-attach N <ms>` | unknown alias/branch 2; guard or create-form refusal 3; gateway 6; any failure after the sandbox exists: 7 with a cleanup list |
| `hn list [--json]` (`--json` prints a bare array of `{name, phase, registered, pane, workspace}`) | joins `sandbox list` with registrations from the Herdr session file across all workspaces; shows registrations whose sandbox is gone | gateway 6; unreadable or wrong-shape state 5 |
| `hn attach <name>` | opens a pane if none is registered; no-op if registered with the same identity | name rule 3; identity mismatch 3 (hn-attach would exit 11); not Ready or unreadable 5 |
| `hn delete <name> [--discard-unpushed-work --confirm <name>]` | see below | see below |
| `hn sweep --dry-run [--json]` | read-only orphan report (sandboxes, providers, pane registrations) | without `--dry-run` 2; unreadable state or an uncheckable provider list 5 |
| `hn status`, `hn repo ...` | wired through the single `EXTERNAL_HANDLERS` hook in `main.py` (see [status](status.md)) | see the exit-codes contract |
| `hn doctor [--json] [--repo-root DIR]` | read-only consistency checks, see [Doctor](#doctor) | 8 warning or problem; 5 unknown |

Herdr access: `kubectl` runs `kubectl [-n NS] exec POD -c herdr -- herdr ...`; `remote` runs `ssh -T -o BatchMode=yes TARGET herdr ...` with every token checked against a strict allowlist and shell-quoted (the remote end joins argv into a shell line). No local shell string is ever built.

### Gateway and workspace selection

Every OpenShell call `hn` makes passes `--workspace <gateway.workspace>`. `gateway.name` is **not** passed as `-g`: the gateway is whichever the operator's OpenShell session selects (`OPENSHELL_GATEWAY` or the active gateway), and `gateway.name` is informational. Check the active gateway before a live run. **Workspace mismatch risk:** `hn` reads `gateway.workspace` from its config while `hn-attach` reads `OPENSHELL_WORKSPACE` from the mounted credential file; nothing compares the two. If they differ, `hn` and the panes act on different workspaces (a sandbox created in one is not found by the other). Optional `gateway.credential_file` (a path hn can read) makes `create` and `delete` warn on a difference. `hn doctor` compares them whenever `gateway.credential_file` is set (see [Doctor](#doctor)); without that setting, compare by hand.

### Delete and the override

1. Name rule and `--confirm` syntax are checked (no calls yet). `--discard-unpushed-work` needs `--confirm` (exit 2); a `--confirm` that is not the exact name is refused (exit 3).
2. Identity guard (exit 3).
3. `sandbox get`: not readable, or phase not Ready, is *unknown* (exit 5). An `Error` phase message says the workload was lost and work may still be on the sandbox volume, recoverable only by the operator.
4. `hn.repo.probe`; the result must be `ProbeResult.clean`. Dirty tree, untracked files, unpushed commits, stash, in-progress merge/rebase, or no remote: *at risk*, exit 4, with the causes named. Probe error or timeout, incomplete probe, git unavailable, schema mismatch, a recorded repository missing, a per-repo error, or a result of the wrong shape: *unknown*, exit 5. Both refuse and nothing is changed.
5. With `--discard-unpushed-work --confirm <exact name>` the refusal becomes an override: the causes are printed as what will be lost, one audit line is appended to `delete.audit_log` (timestamp, name, verdict, SHA-256 of the probe result; no repository contents), and the delete proceeds. If the audit line cannot be written the delete is refused (exit 3). The identity guard still runs first. A clean workspace deletes without any flag.
   Between the probe and the delete, `sandbox get` is read again; if the phase or main-process start time changed, or it cannot be read, nothing is changed (exit 5). Residual window: the sandbox can still change between that last read and the delete call (no atomic compare-and-delete exists in the CLI), and an agent can write to the workspace between probe and delete; the override and the probe are best effort, not a lock. If the gateway error names this exact sandbox as not found (shape not live-verified; "workspace/gateway/certificate/command not found" never counts) AND a successful `sandbox list` in the same workspace lacks it, nothing can be lost; any other case is refused with exit 5: no `--discard-unpushed-work` is needed and `hn delete` only removes the leftover provider and pane. Output from sandboxes and the gateway (paths, probe errors, names) is stripped of control characters before it is printed.
6. Mutations in order: `sandbox delete`; `provider delete --workspace <W> <name>-g` (per-sandbox Git provider; "not found" counts as already gone); `herdr pane close` for each registration. If `sandbox delete` fails nothing else is touched (exit 6). Any later failure prints a cleanup list and exits 7.

### Doctor

`hn doctor` collects the configuration and consistency checks in one read-only report. It runs from the operator workstation with the same config as the other commands (`--config`/`HN_CONFIG`). It never mutates: every `openshell`, `kubectl` and `herdr` call is a read (tests assert zero mutating calls). Secrets are never printed: a credential file is read only for its workspace name, and `credcheck`'s output is not echoed (only its exit code, mapped to a sentence).

| Check | What it compares | Result |
| --- | --- | --- |
| `config` | the config loads and validates; a summary, and what is not configured (`images.agent`, the `[identity]` trio, `[git]`, `[repos.*]`, `create.allow_driver_config`) | ok; warn when something that create/delete/hydrate need is missing or relaxed; an invalid config is a `problem` (exit 8, with the validation message), not a crash |
| `workspace` | `gateway.workspace` vs `OPENSHELL_WORKSPACE` in `gateway.credential_file` (same logic as the create/delete warning) | ok; problem on a mismatch; unknown if the file is unreadable or names no single workspace; skip if `credential_file` is unset |
| `credential` | `credcheck meta` on `deploy/credential-meta.yaml` (non-secret expiry dates) | ok; warn inside the rotation lead time (credcheck 20); problem inside the 24 h blackout or expired (21, 22); unknown for missing or inconsistent metadata (12) or an unexpected code |
| `image` | the digest of `images.agent` vs the matching entry (same repository or digest) in `deploy/images.lock.yaml` | ok on a match; problem on a differing digest; warn when the lock entry is still `status: placeholder`, or when no lock entry matches; unknown if the lock is unreadable; skip without `images.agent` |
| `gateway` | `openshell sandbox list --workspace W` | ok on rc 0; problem on a non-zero rc; unknown when the listing cannot be parsed |
| `herdr` | the Herdr session file read through `herdr.access` | ok when read and parsed; problem when it cannot be read; unknown when it cannot be parsed |

`--repo-root DIR` (default `.`) names the checkout that holds `deploy/images.lock.yaml`, `deploy/credential-meta.yaml` and `platform/attach/credcheck`; run `hn doctor` from the repository root or pass it. **`--repo-root` makes `hn doctor` execute that checkout's `platform/attach/credcheck`** (with `python -I` and an environment of only `PATH` and `LANG`); point it only at a checkout you trust. credcheck is not shipped in the installed `hn` package, so it is not located automatically. `--json` prints `{"schema_version": 1, "ok": bool, "checks": [{"name", "status", "detail"}]}`. Exit 0 only when every check is ok or skipped; 5 if any check is unknown (wins); otherwise 8 for any warning or problem ([exit codes](../../platform/contract/exit-codes.md)). Today `hn doctor` is expected to report the credential metadata as unknown (the committed list is empty) and the agent image as a warning until the owner publishes the image and records the lock entry.

### Sweep

`hn sweep --dry-run` makes only read calls (`sandbox list`, `provider list`, a `cat` of the Herdr session file). It flags: a prefixed sandbox with no registration; a registration with no sandbox; sandboxes in phase `Error`; and a platform-prefixed per-sandbox git provider (`<sandbox>-g`) whose sandbox no longer exists (kind `provider-without-sandbox`, with the owning sandbox name in the reason). Unprefixed providers, the shared inference provider and providers whose sandbox exists are never reported. Only `<name>-g` for a scheme name (`hn-<slug>-<id5>`, the names `hn delete` can act on) is reported; other prefixed providers are not reported at all. The provider listing shape is SOURCE-DERIVED from OpenShell v0.1.10 (`provider_list`), not live-captured. If `provider list` fails, cannot be parsed or has more than one page, the report says `providers: unknown (...)` and exits 5: an unreadable listing is never read as "no orphans". That exit 5 applies even when other orphans were found (fail closed; the orphans are still printed). The sandbox listing is likewise refused (exit 5) when it has more than one page (`Next page token` on stderr), so a present sandbox never looks absent; an empty gateway (`No sandboxes found.`, OpenShell v0.1.10 `run.rs`) is a valid empty listing. `sandbox list` and `provider list` are separate reads, not atomic: re-run the sweep before acting on a provider orphan.

**PVC-bearing objects are not checked (decision, #118).** Under ADR-0002 each sandbox owns its default PVC, deleted with the sandbox. The pinned OpenShell v0.1.10 API and CLI expose no volume or storage listing, and the operator client holds no Kubernetes credential in the end-user path, so coverage is out of reach there and is reported as `not_checked: pvcs` rather than faked. Break-glass for an operator who holds cluster read access (read-only; PVC naming and owner references are UNVERIFIED until a live run): `kubectl -n <sandbox-namespace> get pvc -o custom-columns=NAME:.metadata.name,OWNER:.metadata.ownerReferences[*].name`, then compare against `openshell sandbox list`. Sweep never deletes anything and never prints a delete command for PVCs; remove a leaked sandbox (and its PVC) one at a time with `hn delete`. There is no non-dry-run sweep.

## `hn-attach`

`hn-attach <sandbox> [<expected-start-ms>]`. Name rule is the `attach_rule` column of `platform/contract/names.tsv`: `^<prefix>-[a-z0-9-]{1,N}$`, at most 19 characters, prefix from `HN_ATTACH_PREFIX` (default `hn`). The workspace is read from the validated credential file (exactly one `OPENSHELL_WORKSPACE`, a DNS label other than `default`, equal to any inherited value) and passed as `--workspace` on every call. The wrapper also writes `$HN_ATTACH_STATE_DIR/<sandbox>.json` (default `/run/hn-attach`, tmpfs, replaced atomically) containing `{"last_rc": <int|null>, "input_ready": <bool>, "pid": <int>, "updated_at": <epoch s>}` for `hn status`: `input_ready` is true while a `sandbox connect` launched under a confirmed identity is running (false before the first connect, after it exits, and at exit); `last_rc` is null until `hn-attach` exits, then its exit code. An unauthenticated or missing-credentials error from `sandbox get` (a rejected cached token, FIND-113; message shapes STUB-DERIVED) exits 13 at once without retry. Exit codes as proven in the original state machine: 2 invalid argument, sandbox name or credential workspace; 3 baseline identity unavailable; 10 terminal (the main process finished); 11 identity changed (NEW MAIN PROCESS, refuse); 12 retries exhausted; 13 `auth_failed` (no silent retry). **Contract mismatch to resolve (owner/workstream A):** `platform/contract/exit-codes.md` lists 10 as not attachable within the retry window and 12 as invalid argument or name; the implementation keeps the proven meanings above and the tests assert them; state is tmpfs only; registration uses `herdr pane report-agent`.

Tests: `bash platform/attach/tests/run.sh` (also run by `uv run pytest`). The suite runs under `dash` when present and under `bash --posix`; dash was not available on the build host, so only `bash --posix` was exercised.

## Live acceptance steps (live; needs owner authorization)

None of these has been run. Each needs the owner's explicit authorization for the specific scope and run (AGENTS.md).

1. (live; needs owner authorization) #121 happy path in a disposable namespace: `hn create <alias>` with real G hydration, confirm the pane shows the attached agent, restart Herdr, confirm the pane reattaches with the same identity, `hn list` shows the registration.
2. (live; needs owner authorization) #121 end-to-end Git flow with #112/#26: hydrate, edit, commit, push, `hn delete`, recreate, recover the commit in the fresh sandbox.
3. (live; needs owner authorization) Verify the assumptions flagged above: the Herdr `session.json` path, the public pane id form (`<workspace id>:p<n>`), the `herdr pane send-text`/`send-keys` flow, `sandbox delete` and `provider delete` argument shapes, the per-sandbox provider name `<sandbox>-g`, and the real principal query for `identity.principal_argv`.
4. (live; needs owner authorization) #118: `hn sweep --dry-run` against a gateway holding one orphan; confirm it reports it and that gateway audit logs show only reads.
