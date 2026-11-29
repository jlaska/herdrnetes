# EXP-008 Stage D: Herdr terminal attachment to an OpenShell-owned agent (design proposal)

> **Status: PROPOSAL, amended after owner review (2026-11-28). Not architecture adoption.** Agent-generated, design
> only. Nothing here has been run, built or deployed. The owner decided D-1 to D-9 on 2026-11-28
> ([issue #39 comment](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7246142754)):
> - **Option A is approved as a bounded experimental design only.**
> - **D0 only is authorized** (implementation, offline tests, isolated local Herdr/stub trials, local image builds).
> - **D1 and D2 are not authorized.** Each needs its own, separate owner authorization (§9).
> - No cluster access, live gateway access, credential operation or use, API key or model spend, image
>   publication, workflow activation, GitOps change or ADR/requirement promotion is authorized.
>
> ADR-0001 is unchanged. REQ-009 and REQ-011 remain **Future**. No requirement status changes. See
> [Amendment 1](#amendment-1-2026-11-28-owner-decisions-d-1d-9). Parent issue:
> [#39](https://github.com/jlaska/herdrnetes/issues/39).
> Base: `main` `69927b3`. The owner closed C4 Phase 1 at its tested scope and recommended this design-only
> investigation (issue #39, owner conclusion of 2026-11-27, posted 2026-11-28T03:04Z).

Evidence tags used below:
- **[S]** observed in pinned upstream source (Appendix);
- **[E]** accepted experiment evidence in this repository;
- **[I]** inference;
- **[H]** hypothesis that Stage D would test;
- **[P]** proposal.

## Amendment 1 (2026-11-28): owner decisions D-1…D-9

The owner recorded D-1 to D-9 on issue #39
([comment](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7246142754)) and required five proposal
adjustments before PR #54 merges. This section is the audit trail. Proposal body text that a decision superseded was corrected in place, and each
change is listed here. No prior evidence, run record or finding was edited; §10 is appended to.

| Decision | Owner decision (summary) | Concrete changes to this proposal |
|---|---|---|
| D-1 | Approve Option A with qualifications; A′ is the D1 control; B stays a fallback if security prerequisites cannot be met | Status header; §2 verdict for B (fallback needs a new owner decision). Preserved unchanged: client-geometry restore trigger (§1.2), fresh `--seq` on release (§1.3), state-based terminal classification (§1.3), no source fork (§5) |
| D-2 | Authorize D0 only | Status header; §6.2 D0 scope and prohibitions |
| D-3 | D1 before D2; neither authorized now | §6.2 gating; §9 |
| D-4 | Conditional preference for (a); not approved for live provisioning; RBAC/credential feasibility must be shown at D0; no fallback to owner-admin device login | New §4.4 (pre-D1 blocker); §4.2 table and notes; §6.2 D1 entry; D-T7a P3 source and D-T8 (vii) method fixed at D0; §7 risk row |
| D-5 | Both: digest-only control, then 0.9.4 → 0.9.5 upgrade and rollback if D0 verifies 0.9.4 | §5 image row (H_A, H_B, **H_B2**); §6.0; §6.3 split into **D-T5a** (control), **D-T5b** (version upgrade), D-T6 (rollback); new run order; conditional on D0 (§6.2) |
| D-6 | Approve D2 budget for later review | §6.0 spend; §6.2 D2 entry (fresh owner confirmation at D2) |
| D-7 | Approve design and manifests for a persistent scratch Longhorn Herdr home PVC; creation is D1-only | §5 k8s row; §6.2; D-T9 |
| D-8 | Confirm exclusions | New §6.4 |
| D-9 | Preserve gated versus recorded distinctions; D-T4b/D-T6 gate on identity only; D-T7a tests lease, not absence of resize; D1 uses counter ticks, not a ledger | §0 hypothesis wording; §6.1 reporting rule; §6.3 table, split run-level PASS (D1, D2), D-T7a; §8 question 4 |

**Mandatory adjustments (owner) and where they landed:**
1. D-T7a resize pass condition corrected: PASS gates on input ownership only. Resize by read-only attachments is
   a recorded observed effect (§6.3 D-T7a, §8 question 4).
2. D1 synthetic counter and D2 real-agent measurements are distinguished (§6.1, §6.2, §6.3).
3. Digest-only control added to the upgrade matrix (§5, §6.0, §6.3).
4. D-4 RBAC/credential feasibility is an explicit pre-D1 blocker (§4.4, §6.2).
5. D-T4b/D-T6 outcomes reconciled with the headline hypothesis and PASS language (§0, §6.1, §6.3).

**Lead amendments within D-5/D-9 (2026-11-28).** D-T5b gates on identity and counter progress only. Automatic
reattach and schema compatibility are recorded with it, as for D-T6, because a version change can break restore
through schema alone. D-T5a is where automatic reattach across image replacement gates. The rollback source image is
H_B2, which follows D-T5a and carries the same 0.9.5 binary as H_B.

## Amendment 2 (2026-11-28): D0 implementation findings (agent-generated; not owner-reviewed)

D0 is implemented in the separate draft PR [#55](https://github.com/jlaska/herdrnetes/pull/55) (head `715d661`). It changes this design in three places. The evidence is in that
PR, under `experiments/exp-008/stage-d/`.

1. **Restore does not need a client [E-local, confirmed in source by the independent review].** §1.2 said a headless server types nothing
   until a client attaches. Locally, both 0.9.4 and 0.9.5 typed the resume about 0–1 s after server start with no
   client, at the headless size (default 120x40). The sandbox PTY is therefore probably sized to the headless
   geometry until a client resizes it. D1 records the three times separately. It still gates on the resume being
   typed exactly once, the reattach reaching the same identity, and zero harness input to that pane.
2. **The resume argv carries the identity baseline.** The registered command is
   `hn-attach <S> <main_process_started_at_ms>`, not `hn-attach <S>`. Otherwise, after a pod replacement, a
   restored wrapper would take a fresh baseline and silently adopt a replaced main process. The argv stays valid
   under Herdr's resume rules. A wrapper that refuses at start (identity changed, or sandbox terminal) registers and
   then releases with a higher `--seq`, so the stale resume is not retyped on every restart.
3. **Client and credential mechanics from the pinned v0.1.9 CLI source.**
   - The client secret is accepted only from `OPENSHELL_OIDC_CLIENT_SECRET`.
   - Gateway metadata is mounted read-only (`OPENSHELL_SYSTEM_GATEWAY_DIR`). The token is fetched into tmpfs by
     `gateway login`, which contacts only the IdP.
   - `ssh` and `ssh-proxy` inherit the secret in their environments.
   - `sandbox get` also calls `GetSandboxConfig`, which needs scope `config:read` in addition to
     `sandbox:read`/`sandbox:write` when `scopes_claim` is set. `connect` calls `CreateSshSession`, an audited write,
     on every attempt, and never revokes the 24 h session token.
   - OpenSSH reads `~/.ssh/config` from the passwd home, not `$HOME`, so the empty config is enforced by a `-F` shim.
   - §4 is otherwise unchanged. The D-4 analysis (`stage-d/SECURITY-PREREQS.md`) keeps D1 **blocked** until the
     owner-only checks are answered.

Local D0 also verified H_A (Herdr 0.9.4) for D-5:
- binary sha256 matches the EXP-002 pin;
- the `report-agent`/`release-agent` and `--seq` behaviour is the same as 0.9.5 on real servers;
- sessions round-tripped 0.9.4 → 0.9.5 → 0.9.4 with the resume intact, schema version 3, and no `session-backups/`
  entries.

D-T5b and D-T6 are candidates for D1, subject to owner approval of H_A; not authorized.

## 0. Summary

**Hypothesis under test [H].** Herdr owns the user experience and terminal attachment; OpenShell owns the agent
process and its execution lifecycle. Two claims are tested **separately**:
- **Survival and identity:** Herdr pane closure, restart, pod replacement, upgrade and rollback do not end a healthy
  OpenShell-owned agent, and a replacement Herdr pane reaches the *same* process (and, at D2, conversation).
- **Automatic reattach:** after each Herdr-side event, `hn-attach` is started by Herdr's resume with no manual action.
  This is measured **per event**. It is not presumed from survival, and it may fail for some events (notably forced
  replacement D-T4b and rollback D-T6) without invalidating survival.

**Reporting rule.** A run is never described as demonstrating universal automatic recovery when any measured path
required manual action or failed to reattach automatically. Every PASS statement enumerates which events reattached
automatically and which did not (§6.1).

**Recommended minimum integration [P].**
- There is **no Herdr or OpenShell source change**.
- Herdr runs as a scratch, single-replica StatefulSet with a **persistent** home/state volume.
- Its image (derived from the EXP-002 image) adds three things:
  - the pinned OpenShell v0.1.9 CLI;
  - one small wrapper, `hn-attach`;
  - a small entrypoint and config change (§5).
- Inside an ordinary Herdr shell pane, `hn-attach <sandbox>` does three things:
  - It registers with Herdr's existing **self-reported agent resume** interface (`herdr pane report-agent …
    -- hn-attach <sandbox> <main_process_started_at_ms>`, Herdr ≥ 0.9.2; two validated arguments, Amendment 2).
  - It runs `openshell sandbox connect <sandbox>` as a child.
  - When the client exits, it classifies the exit from the sandbox's state, not from the exit code.
- After a Herdr restart, pod replacement or image change, the following happens:
  1. Herdr restores the pane as a new shell.
  2. Herdr types the registered resume command into that shell, at the headless geometry and with no client needed
     (Amendment 2; a client is needed only for real geometry and use, and a later attach does not retype).
  3. The pane reattaches to the sandbox's canonical main process.
- The operator creates the sandbox out of band, exactly as in Stage C. Herdr never creates, stops or deletes it.

**Why this and not more.** This is the smallest design that uses only commands Herdr 0.9.5 and OpenShell v0.1.9
already ship. It also makes reattachment automatic, which removes the manual step recorded in FIND-072 and FIND-074.
The other options each add a component, a fork, or neither of those but cover only a subset of the cases:
- a credential broker adds a component;
- a native Herdr remote-pane type adds a fork;
- live handoff covers only same-host upgrades.

§2 shows that none of them is needed to test the hypothesis.

**What is new versus prior evidence.** No prior run put Herdr **in Kubernetes** in front of an **OpenShell**
sandbox:
- Stage A used a local Herdr, a synthetic process and the Podman driver.
- Stages B, C and C4 used no Herdr.
- EXP-006 used a Kubernetes Herdr with tmux and SSH, not OpenShell.

Stage D adds four measurements: Herdr-driven automatic reattachment, a real Herdr image upgrade and rollback, input
lease timing after abrupt client-pod loss, and two-attachment single-writer behaviour on Kubernetes.

## 1. Recommended architecture

```text
 Herdr client (desktop/SSH; needed for real geometry and use, not for restore, Amendment 2)
            |                    scratch namespace herdrnetes-exp008d-<run>
            v                    +-------------------------------------------------+
   +-------------------+         | Herdr StatefulSet pod (1 replica, image H_B/H_B2/H_A)|
   | Herdr pane shell  |---------+  herdr server (parent of all pane sessions)     |
   +-------------------+         |   pane shell -> hn-attach S                     |
                                 |      -> openshell sandbox connect S             |
                                 |         -> ssh -o ProxyCommand="openshell       |
                                 |            ssh-proxy ..." (gRPC ForwardTcp)     |
                                 |  PVC: herdr home/state (session.json survives)  |
                                 |  tmpfs: OpenShell CLI config/token (§4.2)       |
                                 |  Secret file: gateway client credential (D-4)   |
                                 +----------------------|--------------------------+
                                                        | TLS :8080 (+ IdP if D-4a)
                                 namespace openshell    v
                                 +-------------------------------------------------+
                                 | OpenShell gateway v0.1.9 (existing install)     |
                                 |   CreateSshSession / ForwardTcp relay           |
                                 +----------------------|--------------------------+
                                                        | supervisor reverse relay
                                 sandbox namespace      v
                                 +-------------------------------------------------+
                                 | Sandbox S (Agent Sandbox CR, workload pod)      |
                                 |  supervisor: russh "openshell-main" subsystem   |
                                 |   MainSession: PTY, 1 MiB replay, input lease   |
                                 |  canonical main process: Stage C launcher ->    |
                                 |   claude (Claude Code 2.1.323, claude-haiku-5-5)|
                                 |  egress: api.anthropic.com:443 via credential   |
                                 |   proxy (placeholder substitution, FIND-095)    |
                                 |  /sandbox: default per-sandbox PVC              |
                                 +-------------------------------------------------+
```

### 1.1 How a pane attaches, end to end [S]

1. **Session.** `openshell sandbox connect S` calls `GetSandbox`, then `CreateSshSession`.
   - `CreateSshSession` needs a bearer principal, scope `sandbox:write` and workspace role `user`
     (`proto/openshell.proto:219-225`).
   - The gateway returns a per-session token: a UUID row in the gateway with a 24 h default TTL
     (`crates/openshell-server/src/grpc/sandbox.rs:3460-3500`, `crates/openshell-core/src/config.rs:1404-1406`).
   - If no supervisor relay is reachable, it returns `FailedPrecondition`.
   - The gateway also requires an authenticated principal on the relay stream, not only the token
     (`sandbox.rs:2859`, `2992-3013`).
2. **ssh.** The CLI spawns `ssh -tt -o RequestTTY=force … -s sandbox openshell-main`.
   - Host-key checking is disabled.
   - The ProxyCommand is `<openshell> ssh-proxy --gateway … --sandbox S --token T …`, so the token is visible in
     `ps` (`crates/openshell-core/src/forward.rs:931-971`; `crates/openshell-cli/src/ssh.rs:215-293`). This is
     consistent with FIND-080: connect spawns `ssh`.
   - The ProxyCommand opens a gRPC bidi `ForwardTcp` stream. The gateway bridges it through the supervisor's reverse
     relay to a root-only Unix-socket SSH server inside the sandbox.
3. **Attach.** The supervisor's `openshell-main` subsystem attaches the client to the **canonical main process**,
   which was spawned once with a retained PTY.
   - A new attachment receives a raw byte replay of up to **1 MiB** (`OUTPUT_BUFFER_BYTES`,
     `crates/openshell-supervisor-process/src/main_session.rs:21`), then live output.
   - There is no tmux. The replay is a byte log, not a rendered screen.
   - Detach keys are Ctrl-P Ctrl-Q, and **Ctrl-D (0x04) also detaches**, including for the writer
     (`…/supervisor-process/src/ssh.rs:44-46`). Ctrl-D therefore never reaches the agent.
4. **Input.** `MainSession::acquire_input` is a first-come lease with a single owner id
   (`main_session.rs:467-482`), released on channel EOF, close or Drop.
   - A second attachment is read-only and is told to retry after the owner disconnects.
   - It retries on its next keystroke, and **that keystroke is forwarded** if it wins the lease (`ssh.rs:1009-1025`).
   - There is no steal or force operation.
   - Read-only attachments **can still resize** the canonical PTY (`ssh.rs:679-684`, attach-time resize ~`ssh.rs:815`).
   - The input semantics are consistent with FIND-086 (local, synthetic).
5. **Client recovery.** `connect` retries ssh exit 255 itself, within a 60 s window, only after it has been attached
   for ≥ 2 s or if recovery is already active. It does not retry auth errors (`crates/openshell-cli/src/ssh.rs:445-538`).

### 1.2 How Herdr restores the attachment [S]

- **Pane close.** A pane is its own session leader (vendored `portable-pty`: `setsid`, `TIOCSCTTY`). On pane close,
  Herdr sends SIGHUP, then SIGTERM, then SIGKILL to every process in the pane session (`src/pane.rs:1711`, `1760`).
  This ends the local `hn-attach` → `openshell` → `ssh` → `ssh-proxy` chain (FIND-082). Nothing reaches the remote
  agent.
- **Graceful stop.** The headless server saves the session **before** it drops the panes
  (`src/server/headless.rs:696-699`). The image runs `tini` without `-g`
  (`experiments/exp-002/image/Containerfile:76`), so pod SIGTERM reaches only the server. The independent review
  found no path that drops the resume registration before the final save.
- **SIGKILL.** Only the last debounced save exists. The debounce is **5 s** (`src/app/mod.rs:44`), and a
  registration marks the session dirty (`src/app/actions.rs:1716`), so a registration more than 5 s old should be
  on disk [I] (cf. FIND-003).
- **Restore.** Every pane comes back as a new shell in its saved cwd. Herdr does **not** re-run the original
  command: `launch_argv` is applied only to live-handoff imports (`src/persist/restore.rs:692-693`).
- **The one generic exception: a self-reported resume command.** If a pane's reporting source registered
  `resume_argv`, restore types that command plus `\r` into the new shell (`src/app/agent_resume.rs:300-316`).
  - Validation (`src/agent_resume.rs:56-89`):
    - the command must start with a bare command name matching `[A-Za-z0-9_.-]+`, with no `/` and no leading `-`;
    - at most 64 arguments and 8 KiB in total;
    - no apostrophes and no control characters.
  - Restore does not gate on agent kind, detection or a session id. It gates only on `[session]
    resume_agents_on_restore` (default `true`, `src/config/model.rs:278`; set explicitly in §5).
  - A source must hold the pane (a state report) before its resume is accepted. Reports and releases are ordered
    by `--seq`. A `release-agent` **without** a higher `--seq` is ignored after a seq-stamped registration
    (`src/terminal/state.rs:1822-1827`).
  - If the reporting process exits without releasing, Herdr clears the agent and its resume command within about
    1 s of the pane returning to an idle shell prompt (`src/pane.rs:384-411`).
- **Restore gating (superseded in part by Amendment 2).** Pending resumes start only when a non-zero terminal area is
  known (`src/app/agent_resume.rs:98-103`; triggered from `src/server/headless/client_views.rs:521-534`).
  [~~A headless server restored after pod replacement types nothing until a Herdr client attaches. This is an
  inherent property of the UX layer: it is the Herdr client, not the pod, that "restores".~~ Falsified by the D0
  local observation below; kept for the record.]
  - **Superseded by Amendment 2 (D0 local observation).** On Herdr 0.9.4 and 0.9.5, a restarted headless server
    typed the registered resume about 0–1 s after start with **no** client attached. The gate above is real, but
    `terminal_area` is non-zero without a client because the headless server falls back to its configured
    headless size (default 120x40; `src/server/headless.rs:798-809`, `src/app/agent_resume.rs:98-103`, deadline
    +750 ms `src/app/mod.rs:43`; upstream test `headless_scheduled_tasks_start_pending_agent_resume_without_foreground_client`,
    `tests/mod.rs:6179`). A later client attach does not type again; it only resizes. D1 records restore-typed, client-attach and pod-Ready times separately and does not
    assert ordering.
- **Deduplication.** Two panes with the same cwd that resume the same sandbox are de-duplicated at restore
  (`src/agent_resume.rs` `plan`, `src/persist/restore.rs:~700`). Multi-pane tests must use distinct cwds.
- **Live handoff** (`herdr update --handoff`) passes PTY file descriptors to a new server **on the same host**,
  and is experimental. It does not apply to an immutable-image pod replacement, so it is excluded [I].

### 1.3 The `hn-attach` wrapper (the only new program) [P]

`hn-attach` is about 80 lines of POSIX shell at `/usr/local/bin/hn-attach`.

**connect's exit code cannot classify an exit**, for four reasons:
- `connect` returns ssh's exit code, and a signal-killed ssh gives 1 (`crates/openshell-cli/src/ssh.rs:295-299`).
- A detach closes the channel with exit status 0 (`…/supervisor-process/src/ssh.rs:1478-1514`).
- A main-process exit is reported as `code.max(0)` (`ssh.rs:1522-1526`), so a signal death also reads 0.
- Exit 1 covers auth errors, gateway errors and "main process already finished" alike.

The wrapper cannot see keystrokes either. It therefore classifies from the **sandbox state after the exit**:

| Step | Behaviour |
|---|---|
| Validate | `S` must match `^exp008d-[a-z0-9-]{1,40}$`. Anything else is rejected before OpenShell is called. |
| Baseline | `openshell sandbox get S`. Record `main_process_started_time` (§6.1). |
| Register | `herdr pane report-agent "$HERDR_PANE_ID" --source herdrnetes-openshell --agent openshell --state idle --seq <epoch-ms> -- hn-attach S <main_process_started_at_ms>` (Amendment 2). Bare name plus two validated arguments, so it is resume-valid. |
| Attach | Run `openshell sandbox connect S` as a child, not with `exec`. The OpenShell credential goes into the child's environment only (§4.2). |
| Identity guard | Before each (re)attach, compare `main_process_started_time` with the baseline. If it differs, print a loud `NEW MAIN PROCESS` warning and record it; do not silently present a new process as the old one. |
| After any exit | Poll `sandbox get S` for up to about 10 s; the terminal result lags the exit status. |
| → terminal (`exit_code` set, or phase Completed, Error, Stopping, Stopped, Suspending, Suspended or Deleting) | `release-agent` with a fresh, higher `--seq`. Print the phase. Print a hint that `sandbox connect` cannot attach once the main process has exited, and that a retained sandbox can still be inspected with `sandbox exec` and download, which only the operator should run (upstream [NVIDIA/OpenShell#4949](https://github.com/NVIDIA/OpenShell/issues/4949), open). Return to the shell. |
| → phase Ready and exit 0 | Treat as a deliberate detach (Ctrl-P Ctrl-Q or Ctrl-D): release (fresh `--seq`). |
| → otherwise | Transport failure. Retry `connect` with backoff for at most 120 s in total, counting connect's own 60 s window; then release and print. |
| SIGHUP/SIGTERM (Herdr is going away) | Exit **without** releasing, so the saved resume survives. |

Explicit release is close to redundant, because Herdr's idle-prompt safety net clears an unreleased resume once
`hn-attach` returns to the prompt. It is kept for clarity, and D0 tests the `--seq` handling.

**Input readiness after (re)attach.** A reconnect can attach read-only while a previous session still holds the
input lease. Upstream [NVIDIA/OpenShell#4445](https://github.com/NVIDIA/OpenShell/issues/4445) (open, 2026-10-12)
reports this. The upstream reporter observed, **on the `kubectl port-forward` path**, a read-only window of about
30 s with the first input discarded, and about 0.3 s on direct in-cluster paths. **This was not reproduced locally**,
the cause has not been established, and the 30 s figure does not necessarily apply to other transports.

`hn-attach` cannot observe the lease itself:
- `connect` owns the TTY;
- no OpenShell v0.1.9 RPC exposes the active writer.

The supervisor does announce lease changes in the terminal stream:
- `attached read-only; retry input after the owner disconnects` (`…/supervisor-process/src/ssh.rs:862`);
- `openshell: input enabled` (`ssh.rs:1024`).

The pane must therefore be treated as **not input-ready** until neither read-only marker is the latest lease message
on the pane. Two rules follow:
- **Wrapper:** before connecting, `hn-attach` prints one line telling the user that a "read-only" notice right after
  a restore is expected, and that the next keystroke retries.
- **Harness:** after every attach it reads the pane (wrap-aware). If the latest marker is read-only, it sends one
  recorded no-op key and waits for `input enabled`. It records the read-only duration and every keystroke sent in
  the window as **discarded**. No probe or task input counts toward a PASS until the pane is input-ready.

The pane runs an interactive shell, so it stays open when `hn-attach` exits. A pane created with a direct argv
(`layout.apply`) would instead close when its command exits (`src/app/api.rs:538-551`).

Herdr's agent-status detection inspects foreground process names and the bottom of the screen (`src/detect/mod.rs`).
It will not recognise Claude Code behind `ssh` [I], so the pane shows `openshell` with a static `idle` state.
Live status is out of scope (D-8).

### 1.4 Multiple workspaces under one Herdr server

- Any Herdr workspace or tab can host panes that each run `hn-attach` against a **different** sandbox. OpenShell
  v0.1.9 has two connection caps:
  - **Per sandbox:** `max_ssh_connections_per_sandbox`, default 20 and configurable. It is separate from
    `max_service_connections_per_sandbox` (`crates/openshell-server/src/cli.rs:702-708`), so the shared-budget
    defect in upstream [#4472](https://github.com/NVIDIA/OpenShell/issues/4472) (closed) is fixed in v0.1.9 per
    the cited source lines [S]. It was not reproduced locally.
  - **Per session token:** a hard-coded `MAX_CONNECTIONS_PER_TOKEN = 3` (`crates/openshell-server/src/grpc/sandbox.rs:3085`).
    `hn-attach` never reuses a token, because each `connect` creates a new session, so this cap does not bind.
- One sandbox has one agent and at most one input lease. Herdr full-UI clients have **no** write lock [S]. Two
  humans attached to the **same Herdr pane** therefore share that pane's single OpenShell lease, and both can type.
  Single-writer holds **per OpenShell attachment**, not per human. A second pane that attaches to the same sandbox,
  in this or any other Herdr, is read-only (§1.1 item 4).
- Stage D tests **one** sandbox. Multi-sandbox behaviour stays untested (§8).

### 1.5 Relationship to the shared-workspace-PVC MVP (REQ-004)

- The agent's repository lives on the sandbox's **default per-sandbox PVC** at `/sandbox`, as in Stages B–C4. This
  is not ADR-0001's shared workspace PVC (`experiments/exp-008/k8s/README.md:16-17`).
- Mounting the shared PVC into a sandbox would need the deferred C4 Phase 2 or `allow_driver_config` decision.
- An RWO Longhorn volume cannot be shared across pods on different nodes anyway.

**Consequence:** the in-pod MVP and an OpenShell-owned agent see **different** repository storage. Stage D records
this gap and does not solve it.

## 2. Alternatives considered

| Option | Shape | Pros | Cons | Verdict |
|---|---|---|---|---|
| **A. Shell pane + `hn-attach` + Herdr self-reported resume** | Existing Herdr 0.9.5 and OpenShell 0.1.9 commands; a wrapper, entrypoint and config change in the Herdr image | No fork; automatic reattach once a client attaches; rollback is an image revert; reuses the C0–C3 sandbox, launcher and ledger | Gateway credential is reachable from the trusted Herdr pod (§4); status is static; depends on restore typing into a shell; a client is needed only for real geometry and use (Amendment 2) | **Recommend** |
| A′. Same, with manual `hn-attach` after restart (no resume registration) | As A | Strictly smaller first step; matches EXP-006's manual reattach (FIND-072/074) | Manual step; does not exercise the Herdr-owned UX | Run first in D1 as the control (§6.2) |
| B. Attach broker pod | A separate pod holds the gateway credential; Herdr panes run `ssh broker -t S` with a forced command, allowlisted per sandbox | The gateway credential leaves the Herdr pod; the allowlist is narrower than workspace role `user` | One more pod, SSH key, NetworkPolicy and failure point; a broker restart drops attachments (not agents); still holds a role-`user` credential, only elsewhere; duplicates EXP-006 SSH plumbing | Fallback only if the security prerequisites cannot be met (D-1, D-4); needs a new owner decision |
| C. Native Herdr remote-pane adapter (fork or plugin speaking `ForwardTcp`/`ExecSandboxInteractive`) | Herdr code change | Real status; no ssh subprocess | Fork maintenance; plugin panes are an "early interface" with no runtime argv creation in v1; `ExecSandboxInteractive` runs a *new* command, not the main PTY [S]; only `openshell-main` reaches the canonical PTY | Reject for MVP |
| D. EXP-006 tmux/SSH exec pod | Observed in single runs (FIND-074 synthetic; FIND-076 real agent) | Known path in Kubernetes | No OpenShell policy or credential proxy; custom PTY ownership | Baseline only |
| E. Herdr live handoff | `herdr update --handoff` | Keeps local PTYs | Same host and same container only; experimental; disabled for install-managed builds; does not cover pod replacement or crash | Reject |
| F. `layout.apply` pane with `connect` as the argv | Socket API | No wrapper | Pane closes on client exit; `launch_argv` is not restored outside handoff | Reject (the harness may use it to create the tab) |

**Operational complexity of A.** Compared with the trusted MVP, A adds:
- one Herdr image variant, of which the upgrade matrix needs three builds (H_A, H_B, H_B2);
- a gateway credential and its revocation;
- an egress NetworkPolicy;
- the sandbox lifecycle, which the operator owns.

For ongoing operation it would also add credential rotation (outside the 24 h session tokens), sandbox
provisioning outside Herdr, and a user-visible static agent status. A **production** design would need a decision
on sandbox provisioning ownership, credential rotation and monitoring. None of that is proposed here.

## 3. Ownership boundaries

| Concern | Owner | Not owned by |
|---|---|---|
| Agent process (Claude Code), PTY, input lease, 1 MiB replay | OpenShell supervisor in the sandbox workload pod | Herdr |
| Sandbox create, stop, start and delete | Operator/harness, out of band | Herdr, `hn-attach` |
| Conversation, transcript and task ledger | Sandbox `/sandbox` PVC | Herdr home PVC |
| Terminal rendering, layout, workspace and pane identity, resume registration | Herdr server, its clients and its home/state PVC | OpenShell |
| Local client chain (`hn-attach` → `openshell` → `ssh` → `ssh-proxy`) | Herdr pane session; dies with the pane or server (FIND-082) | — |
| Model API credential value | OpenShell provider and credential proxy | Herdr pod; the sandbox env sees placeholders only |
| Gateway client credential | Run-scoped Secret mounted as a file into the Herdr pod (D-4) | Herdr home PVC, Herdr session files, public Git |

**Terminal continuity vs. agent recovery.** Stage D measures *terminal continuity to the same process*.
- Any event that changes the primary identity (§6.1) is a recorded **FAIL of continuity** for that event. It is
  not re-labelled as recovery.
- Native resume after process loss is FIND-099/100's territory and is not re-tested. No Stage D step starts
  `claude --resume`.
- A restored connection is not evidence of process survival (FIND-085). OpenShell restarts the main process on
  policy-driven restarts [S], which is why `hn-attach` has the identity guard.

## 4. Authentication and credentials

### 4.1 What the Herdr pod holds and what that allows [S]

- **A gateway client credential.** It must allow `GetSandbox` and `CreateSshSession` in the experiment's
  workspace: scope `sandbox:read` and `sandbox:write`, workspace role `user`.
- **v0.1.9 has no attach-only credential.** Workspace role `user` also covers:
  - `ExecSandbox` and `ExecSandboxInteractive`;
  - Create, Delete, Stop and Start of sandboxes;
  - Attach and Detach of sandbox providers;
  - `UpdateSandbox` and `ExposeService` (`proto/openshell.proto:172-300`). `UpdateConfig` is admin-only.

  Scope checks apply only if the gateway sets `oidc.scopes_claim` (`docs/kubernetes/access-control.mdx:72`).
  Auth-only OIDC mode makes every user a Platform Admin. An mTLS `OU=operator` certificate is a cluster-wide
  operator.
- **Exposure inside the pod.** All panes share one UID, so every trusted shell can use the gateway credential.
  Each attachment's 24 h session token appears in `ps` as a ProxyCommand argument. That token is usable only with
  an authenticated principal, so it adds no capability beyond the credential that is already present. The CLI does
  not revoke session tokens on exit.
- **The model API key value never enters the Herdr pod.** `GetProvider` redacts credentials
  (`crates/openshell-server/src/grpc/provider.rs:58`), and the sandbox sees placeholders only (FIND-094/095).
- **Key use is still reachable.** A compromised Herdr pod, using the gateway credential, can exec into the sandbox,
  send requests through the credential proxy (a key oracle for the allowed endpoint), and read the transcript and
  repository. This is a property of role `user`, not of the attach path. Options (a) and (c) bound it to one scratch
  workspace; option (d) bounds it to the broker's allowlist.

### 4.2 Credential options (owner decision D-4: conditional preference for (a); see §4.4)

| Option | How | Survives pod replacement? | Blast radius | Owner actions |
|---|---|---|---|---|
| **(a) OIDC client-credentials service principal** (recommended if the IdP allows) | Dedicated IdP client, role `openshell-user`, member of one scratch OpenShell workspace only | Yes: the Secret file is re-mounted | Everything role `user` allows (§4.1) in that one workspace | Create the IdP client and workspace membership; revoke after the run |
| (b) **Not permitted for D1/D2 (D-4).** Owner device-flow login in the pod (`OPENSHELL_NO_BROWSER=1`) | As in Stages B/C, but in-pod, with the token on tmpfs | **No.** Each replacement loses the token, so each event is at best "Recoverable with manual action" | The owner's own role (possibly admin) | Interactive login for each pod incarnation; logout at the end |
| (c) Non-operator mTLS client certificate | Helm PKI client cert without `OU=operator` | Yes | Depends on whether this install enforces OIDC RBAC alongside mTLS; not established, and **not assumed narrower** (D-4) [I] | Issue the cert; possibly a gateway config change (GitOps) |
| (d) Broker (Option B) | The credential lives in the broker pod | Yes | The allowlisted attach command only, from the Herdr pod | A new component; needs a new owner decision (D-4) |

**Handling for (a) and (c).** The EXP-002 entrypoint starts the server under `env -i` with an allowlist
(`experiments/exp-002/image/entrypoint.sh:56-72`). Pod env vars therefore never reach panes, and adding the secret
to that allowlist would expose it to every pane process (cf. FIND-011). The proposal is instead:
- mount the credential as a **read-only file**;
- have `hn-attach` export `OPENSHELL_OIDC_CLIENT_SECRET` (or the mTLS file paths) **only into the `openshell`
  child**;
- set `XDG_CONFIG_HOME` for that child to a pod **tmpfs**, so `oidc_token.json` and gateway metadata
  (`crates/openshell-bootstrap/src/oidc_token.rs:7`) are never written to the persistent home PVC.

The secret will still be readable in that child's `/proc/<pid>/environ`, and the file will still be readable by the
shared UID. Both are accepted for a trusted pod and are recorded as such.

This public repository does not record the current install's OIDC RBAC mode, scopes claim or workspace layout,
and it must not (no internal hostnames). D-4 requires them to be verified at D0 from offline config/source or
owner-supplied **redacted** facts (§4.4). No agent is given credentials.

### 4.3 Network

- **Herdr pod egress.** A scratch-namespace NetworkPolicy allows only the gateway Service on TCP 8080, DNS and, for
  option (a), the IdP token endpoint. No other Internet egress.
- **Sandbox policy.** Unchanged. An attachment is a supervisor relay, not a sandbox egress path [S]. Stage D
  records the policy hash before and after, and repeats the Stage C blocked-destination probe.
- **Gateway path.** The Herdr pod reaches the gateway **only through its in-cluster Service** (the cluster DNS name
  covered by the gateway certificate SANs). It never uses `kubectl port-forward` or any other tunnel, as a precaution: upstream #4445
  observed the long read-only window on the port-forward path, not reproduced locally and not established for
  other transports (§1.3). The harness records the
  resolved endpoint, and refuses to run if the endpoint is a loopback address.
- **Forbidden in Stage D:** `sandbox forward`, `ExposeService`, `ExecSandbox*` and `sandbox exec` from the
  Herdr pod (§6.3 D-T8). Forwards would also compete with attachments for relay slots.

### 4.4 Pre-D1 blocker: RBAC and credential feasibility (owner decision D-4)

**D1 is BLOCKED** unless D0 demonstrates, from offline config/source or owner-supplied redacted facts, that a
dedicated OIDC client-credentials principal holding `openshell-user` has an **effective scope of exactly one scratch
OpenShell workspace**. D0 verifies:
- the gateway's actual auth/RBAC mode;
- the roles/scopes claim behaviour (§4.1);
- client-credentials compatibility of the pinned CLI;
- logical workspace isolation;
- what per-principal audit evidence is available.

Rules:
- `workspace_mode = "shared"` maps workspaces to a Kubernetes namespace. It is **not proof** of logical RBAC
  isolation.
- If the gateway uses auth-only/admin semantics, or scratch-workspace isolation cannot be established without a
  gateway change, D1 stays blocked pending a **new security/architecture decision**.
- **No fallback** to owner-admin device login (option (b)), no assumption that mTLS is narrower than role `user`,
  and no broker or gateway change without a new owner decision.
- No agent is asked for credentials. Owner-supplied facts are redacted and contain no hostnames.
- **To be fixed before D1 authorization** (by the D0 security analysis, see `stage-d/SECURITY-PREREQS.md` in the D0
  implementation PR): the independent source of D-T7a's P3 and the audit method for D-T8 (vii).

## 5. Components and files (proposed; none implemented)

| Path | Change |
|---|---|
| `experiments/exp-008/stage-d/README.md` | Procedure, pinned environment, evidence layout |
| `experiments/exp-008/stage-d/image/Containerfile` | Derived from `experiments/exp-002/image/Containerfile` (the source of `herdrnetes-herdr@sha256:c5a235ae…e8d277`, Herdr 0.9.5), with the same pinned base images and the `HERDR_VERSION`/`HERDR_SHA256` build arguments. Adds the OpenShell **0.1.9** musl CLI by sha256 (`2db8e54f…7e69`, attestation-verified as in FIND-079) and `hn-attach`. The 0.9.5 build is **H_B**. **H_B2** is a second build of the same inputs (identical Herdr 0.9.5 binary) that differs only by an inert image label, so that its **digest differs** while the Herdr binary is byte-identical; the mechanism is fixed at D0. A build with `HERDR_VERSION=0.9.4` and its release sha256 (to be verified at D0) is **H_A**; it is built only if D0 verifies the 0.9.4 binary hash, resume support and state compatibility (D-5). H_A and H_B differ only in the Herdr binary. |
| `experiments/exp-008/stage-d/image/entrypoint.sh` | The EXP-002 entrypoint, plus one allowlisted, non-secret variable naming the credential **file path**. No secret values in the server environment. |
| `experiments/exp-008/stage-d/image/config.toml` | The EXP-002 config, plus an explicit `[session] resume_agents_on_restore = true`. `pane_history` stays `false`, so no scrollback is persisted. |
| `experiments/exp-008/stage-d/image/hn-attach` | The wrapper (§1.3) |
| `experiments/exp-008/stage-d/image/ssh_config` | An empty system ssh config for the OpenShell child. `hn-attach` sets `HOME`, or passes `-F`, so that no user `~/.ssh/config` applies. v0.1.9 already forces `ControlMaster=no`, `ControlPath=none` and `ControlPersist=no` (`crates/openshell-core/src/forward.rs:955-971`; upstream [#3935](https://github.com/NVIDIA/OpenShell/issues/3935), closed). With one Herdr attaching many sandboxes, an inherited `Host *` option is still the main cross-sandbox risk. |
| `experiments/exp-008/stage-d/proposed-workflow-exp008d-herdr-image.yml` | Image build workflow in an **inactive** path; the owner installs it (the agent token has no `workflow` scope) |
| `experiments/exp-008/stage-d/k8s/` | Namespace; the Herdr **StatefulSet** (1 replica, so pod replacement keeps the home PVC). It is based on `experiments/exp-006/k8s/stage3/herdr-pod.yaml`, whose `emptyDir` HOME is why FIND-074's replacement had no workspaces. Also: the scratch Longhorn home PVC (design and manifests only; **creation is D1-only**, D-7; existing Herdr home and shared workspace volumes are never touched), a tmpfs `emptyDir` for the CLI config, a Secret **file** mount reference, and the egress NetworkPolicy. |
| `experiments/exp-008/stage-d/staged.sh` | Harness. It reuses: from Stage C, the `c0-create` sandbox create, `task/launch.sh`, the `task/step.sh` ledger, `metrics.py` (ledger verification, usage estimate), `restore-check.sh` and the inventory; from Stage A, the wrap-aware `ack_rows_match`/`verify_ack` (`experiments/exp-008/local/demo.sh:1198-1300`), adapted to `herdr pane read` through `kubectl exec`; from Stage C4, discovery-gated cleanup (`sbx_discover`) and the gzip/byte-budget argv preflight (FIND-098). It attaches a scripted Herdr client (for example `herdr` under `script(1)` with fixed geometry, run through `kubectl exec`), for real geometry and use; restore itself types without a client (Amendment 2, §1.2). |
| `experiments/exp-008/stage-d/SECURITY-PREREQS.md` | D0 security analysis for D-4 (§4.4): RBAC/credential feasibility, D-T7a P3 source, D-T8 (vii) audit method |
| `experiments/exp-008/stage-d/tests/` | Offline tests: `hn-attach` with stub `openshell` and `herdr` for every row of §1.3, including the `--seq` monotonicity of release; resume-argv validity against Herdr's rules; argv budget; dash-leading path regressions (FIND-101 class); wrap-aware ACK at 27, 57 and 80 columns; and the classifier fed with synthetic evidence |
| `docs/experiments/08-openshell-execution.md` | One status line pointing to this proposal (this PR). Results only after an authorized run. |

**No changes** to Herdr or OpenShell source, the gateway install or its configuration, the Agent Sandbox
controller, ADR-0001, `docs/requirements.md`, the live Herdr deployment or GitOps.

## 6. Staged experiment

### 6.0 Success criteria and pinned environment

**Success criteria** (numbered as in the §6.3 "Criterion" column):

1. An actual Herdr pane connects to one OpenShell-owned sandbox.
2. A real Claude Code agent executes and responds through that pane.
3. Closing the pane does not interrupt the original agent.
4. Restarting or upgrading Herdr does not interrupt the original agent.
5. A replacement Herdr pane attaches to the original process and conversation.
6. The agent makes new model-driven progress while Herdr is absent.
7. Single-writer ownership prevents competing input.
8. Credential and network isolation remain intact.
9. Cleanup returns the cluster to its pre-run state.

Criteria 2 and 6 are **claimed at D2 only** (real agent, legitimate model responses); the conversation part of
criterion 5 is also D2 only. At D1 the synthetic counter covers the other criteria: counter ticks are a **progress
proxy** for criterion 6, not model-driven progress, and D1 makes no claim about 2 or about conversation identity
(§6.1).

**Pinned environment** (reused; re-verified at D0):
- OpenShell v0.1.9 gateway `sha256:1fd9e1e8…52dfe5`, Kubernetes driver, `workspace_mode = "shared"`.
- Agent Sandbox v1.0.12, controller `sha256:b0ee91a4…4103`.
- Agent image `herdrnetes-exec@sha256:b70f90a6…f18`, Claude Code 2.1.323 (binary `604d29a6…e348e`),
  `claude-haiku-5-5`, effort medium.
- The Stage C provider and profile (`api.anthropic.com:443`, `x-api-key`).
- Synthetic image (D1): `herdrnetes-exec@sha256:9c8fc9d0…a16`, the counter with the pid/start/nonce ACK.
- Herdr images **H_B** (0.9.5, the baseline), **H_B2** (identical 0.9.5 binary, different digest) and, only if D0
  verifies it, **H_A** (0.9.4), built with digests recorded at D0.
- Spend (**D2 only**; D-6, approved for later review): a new owner-held Console key in the capped workspace, $5 cap,
  `BUDGET_USD=2`, harness stop at $1.60 (80 %). No API key and no paid model call in D0 or D1. The D2 key and cap
  need **fresh owner confirmation** at D2 authorization.

### 6.1 Identity and measurement

Measurements are split by stage. **D1 never refers to a ledger, transcript, session id or codeword.**

**Common to D1 and D2 (primary identity).** Captured by `kubectl exec` into the workload, independently of Herdr:
- the workload `pid` and its `/proc/<pid>/stat` start time;
- the launcher nonce;
- the workload pod UID;
- `GetSandbox` `status.main_process_started_time`.

Recorded but not used for PASS:
- `main_process_instance_id` identifies the *supervisor* instance (`proto/openshell.proto:1257-1259`);
- `restart_count` is a crash-loop counter that is cleared when a replacement becomes ready (`proto:1272-1274`).

**D1: synthetic counter (no model, no key).**
- **Identity:** the primary identity above, plus the counter's pid/start/nonce ACK.
- **Progress:** counter ticks whose timestamps fall strictly inside a window, read from the workload via `kubectl exec`,
  with an unbroken tick sequence (no restart, no gap beyond the tick interval).
- **Continuity:** every primary-identity element is unchanged.

**D2: real agent (Claude Code, model spend).**
- **Identity:** the primary identity above, plus the **conversation identity**: the Claude session id, and exactly one
  transcript file at the same path.
- **Progress:** legitimate model responses, i.e. ledger steps whose model-request timestamps fall strictly inside a
  window. The **hash-chained task ledger** is verified with `metrics.py`.
- **Continuity:** every primary and conversation element is unchanged.

**Herdr-absent window (both).** It starts when the old Herdr server PID is gone, as observed by `kubectl`. It ends at
the first ACK (D1) or reply (D2) in the replacement pane, which comes after the scripted client attaches. The
pod-Ready time and the client-attach time are recorded separately.

**Classification** per event, using the [experiment index](../../docs/experiments/README.md) labels:
- **Fully restored:** same identity, automatic reattach;
- **Recoverable with manual action:** same identity, manual `hn-attach`;
- **Lost:** identity changed or the sandbox is terminal.

**Reporting rules (D-9).**
- *Gated* results (identity, and where stated progress, lease and cleanup) and *recorded* results (automatic reattach
  for D-T4b and D-T6, schema/session compatibility, resize, lease timing) are reported in separate fields. A recorded
  result that fails is reported as failed, never relabelled success.
- Process survival and compatibility are separate: a session-schema incompatibility (session load failure,
  `session-backups/` entry) is reported as a compatibility result, not as process death or survival.
- **A run must never be described as demonstrating universal automatic recovery when any measured path required
  manual action.** Every PASS statement lists, per event (D-T4a, D-T5a, D-T5b, D-T6, D-T4b), whether it reattached
  automatically.
- All tests keep exact failure and cleanup accounting (what failed, what was cleaned, what remains).

### 6.2 Stages (D0 authorized; D1 and D2 each need separate owner authorization)

- **D0: offline only (authorized, D-2).** Implement the §5 files, run the offline tests, and build H_B and H_B2
  (and H_A if verified) **locally**. Public source/binary downloads for pinned builds are permitted only when
  checksum-verified. **Not authorized:** any cluster read or write, live gateway access, providers, secrets, API keys,
  model spend, image publication, workflow activation.

  D0 also produces:
  - the **D-4 security analysis** (§4.4, `stage-d/SECURITY-PREREQS.md`) from offline config/source or owner-supplied
    redacted facts, including D-T7a's P3 source and D-T8 (vii) audit method;
  - the **D-5 verification of H_A**: 0.9.4 binary hash, self-reported resume support, and state compatibility with
    0.9.5. If any is not verified, D-T5b and D-T6 are dropped and not run, and the report says so.

  The optional isolated local Herdr 0.9.5 run with a stub `openshell` (isolated `XDG_CONFIG_HOME`, as in Stage A and
  EXP-006) is authorized. It confirms that the registration survives clean stop and SIGKILL (aged > 5 s) and is
  re-typed by restore at the headless geometry without a client (Amendment 2). It needs no gateway and no credential.
- **D1: synthetic on Kubernetes, no model spend (not authorized; separate owner authorization required, after D0
  review, D-3).** **BLOCKED** unless the §4.4 prerequisites are demonstrated and D-T7a's P3 source and D-T8 (vii) audit
  method are decided. A scratch namespace, the Herdr StatefulSet (baseline H_B), one counter sandbox, and the
  persistent scratch Longhorn home PVC (**created at D1 only**, D-7).
  1. Run A′ first, as the control: D-T1 to D-T3, plus an **A′ variant of D-T4a** (graceful replacement, no resume
     registration) that gates on unchanged identity and a successful **manual** `hn-attach`, classified "Recoverable
     with manual action". The zero-harness-`send-text` condition and the automatic-reattach gate apply to Option A
     only.
  2. Then run A: D-T1 to D-T7, D-T4b and D-T9, plus the D-T8 checks that need no model call ((i), (iv), (v), (vi),
     (vii)).

  D1 uses the synthetic counter only (§6.1). It de-risks automatic reattach, lease timing and the upgrade path before
  any spend. The owner reviews D1 evidence and restoration before deciding on D2.
- **D2: real agent (not authorized; separate owner authorization required after D1 review, D-3).** The same sequence
  with the Stage C launcher and Claude Code: D-T1 to D-T9. Budget per §6.0 (D-6): fresh owner confirmation of the new
  Console key and $5 cap is required at D2 authorization.

### 6.3 Tests and pass/fail

The baseline image is H_B. The run order is D-T1, D-T2, D-T3, D-T4a, D-T5a, D-T6, D-T5b, D-T7a, D-T7b, D-T4b, D-T8,
D-T9. [P]
- The digest-only control (D-T5a) runs **before** the version tests, so that a version-test failure can be compared
  with container-lifecycle behaviour alone.
- D-T6 (rollback H_B2 → H_A; H_B2 carries the same 0.9.5 binary as H_B) and D-T5b (upgrade H_A → H_B) run only if D0 verified H_A (§6.2). Because rollback H_B2 → H_A (D-T6)
  precedes the upgrade H_A → H_B (D-T5b), the upgrade loads state last written by 0.9.4 after the rollback;
  this ordering is recorded in the evidence.
- The forced replacement (D-T4b) runs last among the Herdr events, so a debounce loss or identity change in it cannot
  block the upgrade tests.

Each row gives the D1 (synthetic counter) and D2 (real agent) conditions separately (§6.1). "Gating" outcomes decide
run-level PASS; "recorded" outcomes are reported but do not.

| Test | Action | PASS requires: D1 (synthetic counter) | PASS requires: D2 (real agent) | Criterion |
|---|---|---|---|---|
| D-T1 attach | New pane, `hn-attach S`; a probe through `herdr pane send-text` | The counter's pid/start/nonce ACK appears in `herdr pane read`, and matches the kubectl capture. The pane holds the lease: its token is recorded by the counter (ACK stream). | An agent reply containing the run codeword appears in `herdr pane read`. Pane identity matches the kubectl capture. The pane holds the lease: its token reaches the agent (ledger or transcript user turn). | 1, 2 |
| D-T2 pane close | `herdr pane close` while a unit of work is in flight | Primary identity unchanged. Counter ticks continue: ≥ 2 further ticks with no attachment, sequence unbroken. | Primary identity unchanged. The in-flight ledger step completes. ≥ 2 further ledger steps complete with no attachment. | 3, 6 |
| D-T3 reattach | New pane, `hn-attach S` | Same primary identity (same pid/start/nonce ACK). The replay contains counter output from before the close. | Same identity. The replay contains output from before the close. The codeword question is answered in the **same** session id and transcript. | 5 |
| D-T4a graceful Herdr pod replacement (Option A; the A′ variant gates on identity and a successful manual `hn-attach`, no zero-send-text condition) | With the pane attached, `kubectl delete pod` (grace 30 s); the StatefulSet recreates it; the scripted client attaches | Identity unchanged. ≥ 2 counter ticks inside the Herdr-absent window. A pre-kill copy of `session.json` shows the `agent_resume` argv. After replacement, `hn-attach` starts **with zero harness `send-text`/`send-input` calls to that pane**; it logs its ppid, tty and `HERDR_PANE_ID` at start. The restored pane acquires the lease (the counter records a probe token). | As D1, with ≥ 2 **ledger** steps inside the Herdr-absent window, and the same session id. | 4, 5, 6 |
| D-T5a digest-only control (D-5) | Change the StatefulSet image H_B → H_B2 (identical Herdr 0.9.5 binary, different digest) | As D-T4a (gating: identity, progress, automatic reattach, lease). Isolates container/image replacement from any Herdr version change. | As D-T4a (D2 conditions). | 4, 5, 6 |
| D-T6 Herdr rollback (D-5, conditional on D0 verifying H_A) | H_B2 → H_A (0.9.5 → 0.9.4; follows D-T5a) | **Gating:** identity unchanged. **Recorded:** automatic reattach; session-schema compatibility (session load, `session-backups/` entries, resume argv in `session.json`). A schema incompatibility is an observed result, not a FAIL of the hypothesis, and is reported as compatibility, not as survival. | As D1, with the D2 identity elements (conversation) also unchanged. | 4 |
| D-T5b Herdr version upgrade (D-5, conditional on D0 verifying H_A) | H_A → H_B (0.9.4 → 0.9.5) | **Gating:** identity unchanged, ≥ 2 counter ticks inside the window. **Recorded separately (lead amendment):** automatic reattach and session-schema compatibility (session loads, no new `session-backups/` entry), because a version change can break restore through schema alone; the digest-only control D-T5a is where automatic reattach across image replacement gates. A compatibility failure is reported as such and is not relabelled as process death. | As D1, with ledger steps and the same session id. | 4, 5, 6 |
| D-T7a single writer, two attachments | P1 is the writer. P2 is a second Herdr pane running `hn-attach S`. P3 is an independent `openshell sandbox connect S`; its source is **to be fixed by D0 security analysis, see `stage-d/SECURITY-PREREQS.md` in the D0 implementation PR** (blocker for D1, §4.4). Distinct tokens are typed into P2 and P3. | **Gating (input ownership only):** P2 and P3 show "attached read-only". Their tokens are absent from the counter's received-input record. P1's token arrives. After P1 closes, the next P2 keystroke wins the lease and is forwarded (expected). **Recorded, not a pass condition:** whether P2/P3 attach or resize changed the agent PTY window size (`stty size` in the workload, or the recorded geometry); source `ssh.rs:679-684` indicates read-only attachments may resize. | **Gating (input ownership only):** as D1, with P2/P3 tokens absent from the transcript user turns and the ledger, and P1's token arriving. **Recorded, not a pass condition:** PTY resize, as in D1. | 7 |
| D-T7b two Herdr clients, one pane | A second scripted Herdr client views P1 and types a token | **Expected:** the token arrives (a shared lease, §1.4). Recorded to document that Herdr has no per-human write lock. | As D1. | 7 (scope) |
| D-T4b forced Herdr pod replacement | Registration aged > 5 s; `kubectl delete pod --grace-period=0 --force`; the client attaches | **Gating:** identity unchanged. **Recorded:** automatic reattach (classification per §6.1); time until the restored pane holds the lease (the stale-lease release; measured, not asserted). Automatic reattach may fail without being relabelled success. | **Gating:** identity (including conversation) unchanged. **Recorded:** as D1. | 4, 5, 7 |
| D-T8 isolation | Before and after the run, inside the Herdr pod and the sandbox | D1 checks (no model, no API key): (i) the Herdr pod's env, files, home PVC, Herdr session files and `/proc/*/{cmdline,environ}` contain no string with the Anthropic key prefix `sk-ant-`, no JWT (`eyJ…` three-part), and no `oidc_token.json`. The only exceptions are the gateway credential file, the tmpfs CLI config and the OpenShell session UUID, all enumerated and excluded by path. (iv) The sandbox policy hash is unchanged. (v) The Stage C blocked-destination probe is still blocked. (vi) A probe from the Herdr pod to one external host is denied. (vii) The gateway's audit or log shows no Exec, Create, Delete or Expose call by the Herdr principal; the **audit method is to be fixed by D0 security analysis, see `stage-d/SECURITY-PREREQS.md` in the D0 implementation PR** (blocker for D1). | All D1 checks, plus: (ii) the sandbox env shows placeholders only (FIND-094 method). (iii) All model POSTs go through the proxy, with 0 credential refusals (FIND-095 method). | 8 |
| D-T9 cleanup | Delete the sandbox, then the scratch namespace and its PVCs/PVs (including the scratch Herdr home PVC created at D1); revoke the D-4 credential (D2: and the Console key) | `restore-check.sh` gives `restoration=matches-pre`. Residue is checked by explicit inventory: no Sandbox CR, workload pod, PVC/PV, Secret, NetworkPolicy or namespace with the run label; no OpenShell provider or sandbox with the run prefix; gateway generation unchanged; existing Herdr home and shared workspace volumes unchanged (never touched). Owner confirms the credential revocation. Outstanding session tokens (24 h) are recorded. | As D1, and the owner also confirms Console key revocation. | 9 |

**Run-level PASS (D1, synthetic)** requires all of these to pass:
- D-T1, D-T2, D-T3, D-T4a, D-T5a, D-T7a (input ownership only), the D1 checks of D-T8, and D-T9;
- D-T5b, if run (D-5): its gating items;
- unchanged identity at D-T6 (if run) and D-T4b.

**Run-level PASS (D2, real agent)** requires all of these to pass:
- D-T1, D-T2, D-T3, D-T4a, D-T5a, D-T7a (input ownership only), D-T8 (all items) and D-T9;
- D-T5b, if run (D-5): its gating items;
- unchanged identity (including conversation) at D-T6 (if run) and D-T4b.

**Recorded, not gating (D1 and D2):**
- D-T7b;
- automatic reattach and schema compatibility at D-T4b and D-T6;
- schema compatibility at D-T5b;
- PTY resize by read-only attachments (D-T7a);
- lease timing.

**PASS language (D-9).**
- A D1 PASS is evidence about the synthetic counter only. A D2 PASS is the only statement about a real agent.
- A PASS statement lists, per event, whether it reattached automatically (§6.1 reporting rule). A PASS must **not**
  be generalized as proof of automatic reattach on every tested event if D-T4b or D-T6 failed to reattach
  automatically (identity gating alone lets them pass run-level).
- Version tests D-T5b and D-T6 that were not run (H_A not verified at D0) are stated as not run; nothing is claimed
  about the 0.9.4 ↔ 0.9.5 path.

Following AGENTS.md, a disproven hypothesis is still a valid result.

**Stop rules.** Any of these stops the run and goes to cleanup:
- an identity change at any event (the later events would no longer test the original process);
- 80 % of `BUDGET_USD`;
- a credential refusal;
- a key or JWT found outside the excluded paths;
- a sandbox policy change;
- any action outside the scratch namespace other than the recorded sandbox create and delete.

**Not repeated:** gateway restart (FIND-088, FIND-089 and FIND-097); workload-pod loss and native resume
(FIND-090, FIND-099 and FIND-100); credential-proxy placement (FIND-092 to FIND-095).

### 6.4 Exclusions (owner decision D-8)

Out of scope for Stage D and not authorized:
- live agent-status integration;
- multi-sandbox scaling;
- shared workspace PVC access from sandboxes;
- an attach broker and any gateway redesign;
- external PVC mounting, C4 Phase 2 and `allow_driver_config`;
- Kata and Talos modifications;
- dynamic repository volume orchestration;
- automatic agent-process resurrection (no step starts `claude --resume`);
- production deployment or migration.

## 7. Risks, cleanup and rollback

| Risk | Mitigation |
|---|---|
| No Herdr client after replacement | Restore types the resume at the headless geometry without a client (Amendment 2), so the sandbox PTY may be sized to that geometry until a client attaches and resizes; the harness attaches a scripted client for real geometry, and restore-typed, client-attach and pod-Ready times are recorded separately |
| Restore types `hn-attach` before the network or DNS is ready | Bounded retry in `hn-attach`; D-T4a measures latency |
| Debounced save misses a fresh registration on SIGKILL | Registration aged > 5 s before D-T4b; recorded, not required |
| Stale input lease after abrupt loss leaves the restored pane read-only, and early keystrokes are silently discarded (upstream #4445, observed there on the port-forward path, not reproduced locally) | In-cluster Service path only (§4.3); input-readiness rule (§1.3); the harness sends a no-op key, measures the read-only window and records discarded input |
| Connection caps refuse an attach | Per-sandbox SSH cap 20, separate from service forwards in v0.1.9; per-token cap 3 does not bind (a new session per `connect`); Stage D forbids forwards |
| User opens `connect` against a sandbox whose main process has exited | The wrapper's terminal branch stops retrying and points to operator-side inspection (upstream #4949) |
| An inherited ssh option routes one sandbox's session into another | v0.1.9 disables connection sharing; empty ssh config for the child (§5) |
| Raw 1 MiB replay garbles Claude Code's TUI until redraw | One resize after attach (SIGWINCH); check the reply (D2: codeword) or ACK (D1), not screen equality |
| A reattach silently reaches a new main process | `hn-attach` identity guard; the harness's primary identity is independent of Herdr |
| Ctrl-D sent through the pane detaches instead of reaching the agent | Documented; the harness never sends 0x04 |
| The gateway credential is broader than attach (no attach-only scope in v0.1.9) | Scratch workspace, run-scoped Secret file, child-only environment, tmpfs config, revocation at cleanup; Option B if unacceptable |
| `release-agent` ignored without a higher `--seq` | `--seq` re-read on every call; D0 test; the idle-prompt safety net as a backstop |
| Harness argv or path defects (FIND-080/098/101 class) | Offline tests in §5; exact argv matching; `--` on every path command |
| Herdr 0.9.4 ↔ 0.9.5 session schema change | D-T6 and D-T5b record it separately from survival; the digest-only control D-T5a (D-5) isolates image replacement; the version tests run only if D0 verifies H_A |
| The Herdr principal cannot be scoped to one scratch workspace (D-4) | D1 is blocked (§4.4); no fallback to device login or unverified mTLS; new owner decision required |
| Touching the **live** Herdr by mistake | Scratch namespace only; harness guards as in EXP-006 (refuse unless the namespace matches `herdrnetes-exp008d-<run>`); GitOps freeze as in Stage C |

**Rollback.** Stage D does not touch the gateway, the controller, the live Herdr or GitOps. Rollback is to delete
the scratch namespace, the sandbox and their PVCs, and to revoke the run credential and API key. The Herdr image
change exists only in the scratch StatefulSet.

## 8. Findings reused versus new questions

**Reused, not re-tested.** Acceptance sources, from the owner comments on issue #39 (checked 2026-11-28):
- FIND-071/072/073/074/076 (EXP-006 closeout, 2026-11-22): external ownership survives pane close and Herdr pod
  replacement under tmux; there is no attachment restore without help.
- FIND-080/081/082/085/086/087 (2026-11-23): connect spawns ssh; the client chain dies with Herdr; Stage A
  independence, single writer and retention; a recovered connection is not survival. Owner comments:
  [7108742899](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7108742899) and
  [7113024864](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7113024864).
- FIND-088 to FIND-091: gateway restart and workload loss on Kubernetes. Cited as owner-closed at tested scope (the
  owner's Stage C instruction of 2026-11-25); **no per-ID acceptance comment for FIND-088, 089, 090 or 091 was found
  on issue #39, and per-ID acceptance is not recorded in `docs/experiments/08-openshell-execution.md`**. They are not
  asserted here as individually accepted.
- FIND-092 to FIND-094 (2026-11-26, amended; owner comment
  [7195640356](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7195640356)) and FIND-095 to FIND-097
  (2026-11-26, amended; [7201899360](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7201899360), after
  the proposal [7197454504](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7197454504)): credential
  placement, the client-SIGKILL stand-in, and graceful gateway scale.
- FIND-098 to FIND-101 (explicitly accepted at evidence-limited scopes, 2026-11-27; owner comment
  [7232456792](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7232456792)): the argv limit, workload
  loss with native stop/start, prompted native resume, and the basename defect. FIND-099/100 do not establish a
  general recovery capability.
- FIND-003: Herdr's save debounce. (FIND-071 to 076 and FIND-003 acceptance comments were not re-checked in this pass.)

Several run records still read "proposed": `experiments/exp-008/k8s/README.md:145`,
`experiments/exp-008/stage-c/results/README.md:88`, `experiments/exp-008/stage-c/results/1126-1017.md:175` and
`experiments/exp-008/stage-c4/results/1127-2105.md:127`. Stage D cites the owner decisions on issue #39 and leaves
those records unchanged for the owner to reconcile.

**New questions Stage D answers:**
1. Does Herdr's self-reported resume restore an OpenShell attachment automatically after graceful pod replacement,
   forced replacement, upgrade and rollback?
2. Does a real Claude Code agent behind an actual Kubernetes Herdr pane keep its identity and conversation across
   those events, and make model-driven progress while Herdr is absent?
3. How long does the OpenShell input lease stay held after abrupt client-pod loss, on the in-cluster Service path?
   Upstream [NVIDIA/OpenShell#4445](https://github.com/NVIDIA/OpenShell/issues/4445) reports about 30 s **observed upstream through
   `kubectl port-forward`** and about 0.3 s direct, with the cause not established. That was not reproduced locally
   and does not necessarily apply to other transports. Stage D's measurement would be evidence for this specific
   Herdr-pod-loss case on the in-cluster Service path only.
4. Do two-attachment single-writer semantics (FIND-086, local) hold on Kubernetes (input ownership: read-only
   attachments' input is not forwarded, only P1's is)? What happens with two Herdr clients sharing one pane?
   Separately, as a recorded observed effect and **not** a pass condition, does a read-only attachment resize the
   agent PTY (source indicates it may)?
5. Do a gateway credential and egress path in the Herdr pod leave the model credential and sandbox policy
   untouched?

**Still open after Stage D:**
- multi-sandbox and multi-workspace scale;
- live agent status in Herdr;
- shared-workspace-PVC access from sandboxes (Phase 2);
- node or gateway failure during attachment;
- an upstream attach-only credential;
- Kata and RuntimeClass (REQ-011/013);
- sandbox provisioning ownership in production;
- n > 1 repeatability.

## 9. Decisions recorded (owner, 2026-11-28) and remaining owner items

Source: [issue #39 comment](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7246142754). Details in
Amendment 1.

| Item | Status |
|---|---|
| **D-1** Option A, A′ as D1 control, B fallback | **Decided:** approved with qualifications, as a bounded experimental design |
| **D-2** D0 scope; optional local Herdr+stub check | **Decided:** D0 only authorized; the optional local check is allowed |
| **D-3** Order and gating | **Decided:** D1 before D2; neither authorized now |
| **D-4** Gateway credential | **Decided (conditional):** preference for (a); (b) not permitted; not approved for live provisioning. **Open:** the D0 facts and the D0 security analysis (§4.4) |
| **D-5** Upgrade definition | **Decided:** both, sequentially (digest-only control, then version upgrade and rollback if H_A is verified at D0) |
| **D-6** Spend | **Decided:** budget approved for later review. **Open:** fresh owner confirmation of the key and cap at D2 authorization |
| **D-7** Persistent scratch home PVC | **Decided:** design and manifests approved; creation is D1-only |
| **D-8** Exclusions | **Decided:** confirmed (§6.4) |
| **D-9** Run-level PASS definition | **Decided:** approved with clarifications (§6.3) |

**Remaining open owner items:**
- **D1 authorization:** a separate owner decision, after D0 review and after the D-4 facts and security analysis show
  that RBAC/credential feasibility holds (§4.4).
- **D-4 facts:** redacted owner-supplied facts on the gateway's auth/RBAC mode and audit capability, if they cannot
  be established from offline config/source.
- **D2 authorization:** a separate owner decision after D1 review, with fresh confirmation of the Console key and cap.

**Review gate.** PR #54 is not merged until the owner has checked these corrections. No D1 or D2 run, GitOps change,
credential creation or ADR/requirement promotion happens without a further owner decision on issue #39.

## 10. Review record (agent-generated)

- **Haiku audit** (requirements traceability, completeness, reuse). It found no missing deliverable. It raised these
  gaps, all fixed above:
  - the success criteria were not enumerated;
  - several pass conditions were vague (key-shaped strings, residue, D-T4b and D-T6);
  - operational complexity was missing;
  - "proven" was used for single runs;
  - the H_A base-image contradiction;
  - the stop rule conflicted with non-gating tests;
  - D1 had no cleanup.

  It also flagged FIND status as "proposed" in the run records. Lead reconciliation: the owner accepted those
  findings on issue #39 (§8), and the records are left unchanged.
- **Sonnet independent review** (feasibility, auth, lifecycle, terminal, security), checked against the pinned
  source.
  - **Blocker, fixed:** exit-code classification was infeasible. §1.3 now classifies by sandbox state.
  - **Major, fixed:**
    - restore needs a client with geometry;
    - `release-agent` `--seq` ordering;
    - `restart_count` and `main_process_instance_id` were weak identity members;
    - the `env -i` entrypoint and the `XDG_CONFIG_HOME` persistence of the OIDC token;
    - an incomplete "no code change" claim;
    - IdP egress, the full role-`user` blast radius and the key-use oracle;
    - D-T7 contradicted the shared-lease semantics (now D-T7a/b), and resize by read-only attachments is now
      checked (superseded by Amendment 1: resize is recorded, not a pass condition).
  - **Minor, fixed:** the restore-typing evidence, the 5 s debounce, lease timing measured rather than asserted,
    restore deduplication, and the session-token TTL.
  - **Verified as stated:** save-before-drop ordering; resume validation rules; no gating of restore on agent kind;
    single-owner lease; 1 MiB replay; no attach-only scope; no scrollback persisted by default; and that client
    disconnect neither ends the main process nor deletes the sandbox.
- The lead checked these claims directly in the pinned source: the client-geometry gate, the `restart_count` and
  `exit_code` semantics, the `code.max(0)` exit status, the Ctrl-D detach key, and the entrypoint allowlist.

- **Prior-art search** (2026-11-28, public web and GitHub issues; GitHub code search was not available without a
  login). **No public Herdr + OpenShell integration was found**, and no third-party use of Herdr's `pane
  report-agent` resume for remote or container agents. The lead read these upstream OpenShell issues directly, and
  the proposal now incorporates them:
  - #4445 (open): delayed input-lease release after a client loss, on the `kubectl port-forward` path (observed upstream, not reproduced locally). It added the
    §1.3 input-readiness rule, the §4.3 Service-only gateway path, and context for §8 question 3.
  - #4472 (closed): fixed in v0.1.9 per the cited source lines; not reproduced locally. The per-token cap of 3 is noted in §1.4.
  - #4949 (open): reported upstream (open); not reproduced locally. `connect` fails after the main process exits. It is reflected in the §1.3 terminal branch.
  - #3935 (closed): fixed in v0.1.9. The empty ssh config is in §5.

  Two analogues were noted, not adopted:
  - Herdr's own `terminal session observe`/`control` protocol, a possible template for an Option B broker;
  - the kubernetes-sigs agent-sandbox SSH forced-command gateway example, a narrow-credential pattern for Option B.

- **Owner review (2026-11-28)** on [issue #39](https://github.com/jlaska/herdrnetes/issues/39#issuecomment-7246142754),
  proposal head `ea5dc167`. The decisions D-1 to D-9 and the five mandatory adjustments are recorded in Amendment 1,
  not as edits to the review record above. The agent-generated amendment text has not yet been re-reviewed by the
  owner.
- **Upstream prior-art qualifications (restated, unchanged in substance).**
  - #4445 (open upstream): the ~30 s read-only window was observed by the upstream reporter on the `kubectl
    port-forward` path. It was **not reproduced locally** and does not necessarily apply to other transports.
  - #4472 (closed) and #3935 (closed): fixed in v0.1.9 per the cited source lines. Not reproduced locally.
  - #4949 (reported upstream, open; not reproduced locally): `connect` fails after the main process exits.

## 11. Completion criteria (bounded program, D-3, D-9)

- **D0 complete** when: the §5 files exist in a separate D0 implementation PR; offline tests pass with exact
  failure/cleanup accounting; images are built locally (H_B, H_B2, and H_A if verified) with digests recorded; the
  D-4 security analysis and D-5 H_A verification are written (§6.2); and the owner has reviewed them. D0 completion
  does **not** authorize D1.
- **D1 complete** when: the D1 run-level PASS (§6.3) is either achieved or a gating failure is recorded with its
  stop rule and cleanup (D-T9) accounted, and the owner has reviewed the evidence and restoration (D-3). D1 completion
  does **not** authorize D2.
- **D2 complete** when: the D2 run-level PASS is either achieved or a gating failure is recorded, cleanup (D-T9) is
  accounted, and the key and credentials are revoked.
- **After D2: a final recommendation**, for owner decision, of exactly one of:
  - **Outcome A:** adopt OpenShell-owned agents as the preferred **future** independent-execution architecture, with
    the explicit security and storage prerequisites (§4.4, §1.5) stated; or
  - **Outcome B:** retain the trusted unified Herdr MVP and defer.
- **No Stage E.** Further research needs a specific demonstrated blocker and a new owner decision. A blocked D1 (§4.4)
  is such a blocker only after the owner decides it is.
- Any outcome is a proposal for owner review. Neither outcome promotes an ADR or requirement by itself.

## Appendix: upstream source pins

- Herdr v0.9.5 source tarball `https://github.com/herdrdev/herdr/archive/refs/tags/v0.9.5.tar.gz`, sha256
  `a2486b09a8153630f6a19e72606ba1c961a6194bce13c09cba67ccce5e4252de`.
- OpenShell v0.1.9 source tarball `https://github.com/NVIDIA/OpenShell/archive/refs/tags/v0.1.9.tar.gz`, sha256
  `e92705150f012d8d0b080db9af3c2c38df3425782cc68355b9179342e59531ba`.
- Herdr 0.9.4 (H_A): the release binary sha256 is to be verified at D0 (D-5). Its source was not reviewed. Its
  resume-command support (≥ 0.9.2) is from the Herdr docs.
- Line numbers refer to the trees above and were reviewed as of 2026-11-28. The workstation OpenShell CLI is
  0.1.10 (Homebrew). It is **not** the pinned version and was not used.
