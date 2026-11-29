# EXP-008 Stage D: Herdr terminal attachment to an OpenShell-owned agent (design proposal)

> **Status: PROPOSAL, not approved.** Agent-generated, design only (2026-11-28). Nothing here has been run,
> built or deployed. No live experiment, cluster access, credential operation, implementation, GitOps change or
> architecture adoption is authorized. ADR-0001 is unchanged. REQ-009 and REQ-011 remain **Future**. No
> requirement status changes. Parent issue: [#39](https://github.com/jlaska/herdrnetes/issues/39).
> Base: `main` `69927b3`. The owner closed C4 Phase 1 at its tested scope and recommended this design-only
> investigation (issue #39, owner conclusion of 2026-11-27, posted 2026-11-28T03:04Z).

Evidence tags used below:
- **[S]** observed in pinned upstream source (Appendix);
- **[E]** accepted experiment evidence in this repository;
- **[I]** inference;
- **[H]** hypothesis that Stage D would test;
- **[P]** proposal.

## 0. Summary

**Hypothesis under test [H].** Herdr owns the user experience and terminal attachment; OpenShell owns the agent
process and its execution lifecycle. Herdr pane closure, restart, pod replacement, upgrade and rollback do not end
a healthy OpenShell-owned agent. A replacement Herdr pane reaches the *same* process and conversation.

**Recommended minimum integration [P].**
- There is **no Herdr or OpenShell source change**.
- Herdr runs as a scratch, single-replica StatefulSet with a **persistent** home/state volume.
- Its image (derived from the EXP-002 image) adds three things:
  - the pinned OpenShell v0.1.9 CLI;
  - one small wrapper, `hn-attach`;
  - a small entrypoint and config change (§5).
- Inside an ordinary Herdr shell pane, `hn-attach <sandbox>` does three things:
  - It registers with Herdr's existing **self-reported agent resume** interface (`herdr pane report-agent …
    -- hn-attach <sandbox>`, Herdr ≥ 0.9.2).
  - It runs `openshell sandbox connect <sandbox>` as a child.
  - When the client exits, it classifies the exit from the sandbox's state, not from the exit code.
- After a Herdr restart, pod replacement or image change, the following happens:
  1. Herdr restores the pane as a new shell.
  2. Once a Herdr client attaches, Herdr types the registered resume command into that shell.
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
 Herdr client (desktop/SSH; required for restore, §1.2)
            |                    scratch namespace herdrnetes-exp008d-<run>
            v                    +-------------------------------------------------+
   +-------------------+         | Herdr StatefulSet pod (1 replica, image H_A/H_B)|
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
- **Restore needs a client.** Pending resumes start only when a client has reported a non-zero terminal area
  (`src/app/agent_resume.rs:98-103`; triggered from `src/server/headless/client_views.rs:521-534`). A headless
  server restored after pod replacement types nothing until a Herdr client attaches. This is an inherent property
  of the UX layer: it is the Herdr client, not the pod, that "restores".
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
| Register | `herdr pane report-agent "$HERDR_PANE_ID" --source herdrnetes-openshell --agent openshell --state idle --seq <epoch-ms> -- hn-attach S`. Bare name plus one validated argument, so it is resume-valid. |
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
reports this. Through `kubectl port-forward`, the read-only window lasted about 30 s and the first input was
discarded. Direct in-cluster paths recovered in about 0.3 s. The cause has not been established.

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
    defect in upstream [#4472](https://github.com/NVIDIA/OpenShell/issues/4472) (closed) is already fixed in the
    pinned version.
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
| **A. Shell pane + `hn-attach` + Herdr self-reported resume** | Existing Herdr 0.9.5 and OpenShell 0.1.9 commands; a wrapper, entrypoint and config change in the Herdr image | No fork; automatic reattach once a client attaches; rollback is an image revert; reuses the C0–C3 sandbox, launcher and ledger | Gateway credential is reachable from the trusted Herdr pod (§4); status is static; depends on restore typing into a shell; needs a client to trigger restore | **Recommend** |
| A′. Same, with manual `hn-attach` after restart (no resume registration) | As A | Strictly smaller first step; matches EXP-006's manual reattach (FIND-072/074) | Manual step; does not exercise the Herdr-owned UX | Run first in D1 as the control (§6.2) |
| B. Attach broker pod | A separate pod holds the gateway credential; Herdr panes run `ssh broker -t S` with a forced command, allowlisted per sandbox | The gateway credential leaves the Herdr pod; the allowlist is narrower than workspace role `user` | One more pod, SSH key, NetworkPolicy and failure point; a broker restart drops attachments (not agents); still holds a role-`user` credential, only elsewhere; duplicates EXP-006 SSH plumbing | Defer; adopt if the owner rejects D-4 (a)/(c) |
| C. Native Herdr remote-pane adapter (fork or plugin speaking `ForwardTcp`/`ExecSandboxInteractive`) | Herdr code change | Real status; no ssh subprocess | Fork maintenance; plugin panes are an "early interface" with no runtime argv creation in v1; `ExecSandboxInteractive` runs a *new* command, not the main PTY [S]; only `openshell-main` reaches the canonical PTY | Reject for MVP |
| D. EXP-006 tmux/SSH exec pod | Observed in single runs (FIND-074 synthetic; FIND-076 real agent) | Known path in Kubernetes | No OpenShell policy or credential proxy; custom PTY ownership | Baseline only |
| E. Herdr live handoff | `herdr update --handoff` | Keeps local PTYs | Same host and same container only; experimental; disabled for install-managed builds; does not cover pod replacement or crash | Reject |
| F. `layout.apply` pane with `connect` as the argv | Socket API | No wrapper | Pane closes on client exit; `launch_argv` is not restored outside handoff | Reject (the harness may use it to create the tab) |

**Operational complexity of A.** Compared with the trusted MVP, A adds:
- one Herdr image variant, of which D-T5 needs two builds;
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

### 4.2 Credential options (owner decision D-4)

| Option | How | Survives pod replacement? | Blast radius | Owner actions |
|---|---|---|---|---|
| **(a) OIDC client-credentials service principal** (recommended if the IdP allows) | Dedicated IdP client, role `openshell-user`, member of one scratch OpenShell workspace only | Yes: the Secret file is re-mounted | Everything role `user` allows (§4.1) in that one workspace | Create the IdP client and workspace membership; revoke after the run |
| (b) Owner device-flow login in the pod (`OPENSHELL_NO_BROWSER=1`) | As in Stages B/C, but in-pod, with the token on tmpfs | **No.** Each replacement loses the token, so each event is at best "Recoverable with manual action" | The owner's own role (possibly admin) | Interactive login for each pod incarnation; logout at the end |
| (c) Non-operator mTLS client certificate | Helm PKI client cert without `OU=operator` | Yes | Depends on whether this install enforces OIDC RBAC alongside mTLS; not established [I] | Issue the cert; possibly a gateway config change (GitOps) |
| (d) Broker (Option B) | The credential lives in the broker pod | Yes | The allowlisted attach command only, from the Herdr pod | A new component |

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
and it must not (no internal hostnames). The owner confirms them in D-4.

### 4.3 Network

- **Herdr pod egress.** A scratch-namespace NetworkPolicy allows only the gateway Service on TCP 8080, DNS and, for
  option (a), the IdP token endpoint. No other Internet egress.
- **Sandbox policy.** Unchanged. An attachment is a supervisor relay, not a sandbox egress path [S]. Stage D
  records the policy hash before and after, and repeats the Stage C blocked-destination probe.
- **Gateway path.** The Herdr pod reaches the gateway **only through its in-cluster Service** (the cluster DNS name
  covered by the gateway certificate SANs). It never uses `kubectl port-forward` or any other tunnel: upstream #4445
  observed the long read-only window specifically on the port-forward path (§1.3). The harness records the
  resolved endpoint, and refuses to run if the endpoint is a loopback address.
- **Forbidden in Stage D:** `sandbox forward`, `ExposeService`, `ExecSandbox*` and `sandbox exec` from the
  Herdr pod (§6.3 D-T8). Forwards would also compete with attachments for relay slots.

## 5. Components and files (proposed; none implemented)

| Path | Change |
|---|---|
| `experiments/exp-008/stage-d/README.md` | Procedure, pinned environment, evidence layout |
| `experiments/exp-008/stage-d/image/Containerfile` | Derived from `experiments/exp-002/image/Containerfile` (the source of `herdrnetes-herdr@sha256:c5a235ae…e8d277`, Herdr 0.9.5), with the same pinned base images and the `HERDR_VERSION`/`HERDR_SHA256` build arguments. Adds the OpenShell **0.1.9** musl CLI by sha256 (`2db8e54f…7e69`, attestation-verified as in FIND-079) and `hn-attach`. The 0.9.5 build is **H_B**. A build with `HERDR_VERSION=0.9.4` and its release sha256 (to be pinned at D0) is **H_A**. The two builds differ only in the Herdr binary. |
| `experiments/exp-008/stage-d/image/entrypoint.sh` | The EXP-002 entrypoint, plus one allowlisted, non-secret variable naming the credential **file path**. No secret values in the server environment. |
| `experiments/exp-008/stage-d/image/config.toml` | The EXP-002 config, plus an explicit `[session] resume_agents_on_restore = true`. `pane_history` stays `false`, so no scrollback is persisted. |
| `experiments/exp-008/stage-d/image/hn-attach` | The wrapper (§1.3) |
| `experiments/exp-008/stage-d/image/ssh_config` | An empty system ssh config for the OpenShell child. `hn-attach` sets `HOME`, or passes `-F`, so that no user `~/.ssh/config` applies. v0.1.9 already forces `ControlMaster=no`, `ControlPath=none` and `ControlPersist=no` (`crates/openshell-core/src/forward.rs:955-971`; upstream [#3935](https://github.com/NVIDIA/OpenShell/issues/3935), closed). With one Herdr attaching many sandboxes, an inherited `Host *` option is still the main cross-sandbox risk. |
| `experiments/exp-008/stage-d/proposed-workflow-exp008d-herdr-image.yml` | Image build workflow in an **inactive** path; the owner installs it (the agent token has no `workflow` scope) |
| `experiments/exp-008/stage-d/k8s/` | Namespace; the Herdr **StatefulSet** (1 replica, so pod replacement keeps the home PVC). It is based on `experiments/exp-006/k8s/stage3/herdr-pod.yaml`, whose `emptyDir` HOME is why FIND-074's replacement had no workspaces. Also: the scratch Longhorn home PVC, a tmpfs `emptyDir` for the CLI config, a Secret **file** mount reference, and the egress NetworkPolicy. |
| `experiments/exp-008/stage-d/staged.sh` | Harness. It reuses: from Stage C, the `c0-create` sandbox create, `task/launch.sh`, the `task/step.sh` ledger, `metrics.py` (ledger verification, usage estimate), `restore-check.sh` and the inventory; from Stage A, the wrap-aware `ack_rows_match`/`verify_ack` (`experiments/exp-008/local/demo.sh:1198-1300`), adapted to `herdr pane read` through `kubectl exec`; from Stage C4, discovery-gated cleanup (`sbx_discover`) and the gzip/byte-budget argv preflight (FIND-098). It attaches a scripted Herdr client (for example `herdr` under `script(1)` with fixed geometry, run through `kubectl exec`), so restore has a terminal area (§1.2). |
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

**Pinned environment** (reused; re-verified at D0):
- OpenShell v0.1.9 gateway `sha256:1fd9e1e8…52dfe5`, Kubernetes driver, `workspace_mode = "shared"`.
- Agent Sandbox v1.0.12, controller `sha256:b0ee91a4…4103`.
- Agent image `herdrnetes-exec@sha256:b70f90a6…f18`, Claude Code 2.1.323 (binary `604d29a6…e348e`),
  `claude-haiku-5-5`, effort medium.
- The Stage C provider and profile (`api.anthropic.com:443`, `x-api-key`).
- Synthetic image (D1): `herdrnetes-exec@sha256:9c8fc9d0…a16`, the counter with the pid/start/nonce ACK.
- Herdr images H_A and H_B, built and with digests recorded at D0.
- Spend: the Stage C pattern. A new dedicated Console key in the capped workspace, `BUDGET_USD=2`, and a harness
  stop at 80 %.

### 6.1 Identity and measurement

- **Primary identity** is captured by `kubectl exec` into the workload, independently of Herdr:
  - the workload `pid` and its `/proc/<pid>/stat` start time;
  - the launcher nonce;
  - the workload pod UID;
  - `GetSandbox` `status.main_process_started_time`.
- **Conversation identity:** the Claude session id, and exactly one transcript file at the same path.
- **Recorded but not used for PASS:**
  - `main_process_instance_id` identifies the *supervisor* instance (`proto/openshell.proto:1257-1259`);
  - `restart_count` is a crash-loop counter that is cleared when a replacement becomes ready (`proto:1272-1274`).
- **Continuity:** every primary and conversation element is unchanged.
- **Herdr-absent window.** It starts when the old Herdr server PID is gone, as observed by `kubectl`. It ends at the
  first ACK or reply in the replacement pane, which comes after the scripted client attaches. The pod-Ready time and
  the client-attach time are recorded separately.
- **Progress:** ledger steps whose model-request timestamps fall strictly inside a window. The ledger is
  hash-chain-verified with `metrics.py`.
- **Classification** per event, using the [experiment index](../../docs/experiments/README.md) labels:
  - **Fully restored:** same identity, automatic reattach;
  - **Recoverable with manual action:** same identity, manual `hn-attach`;
  - **Lost:** identity changed or the sandbox is terminal.

### 6.2 Stages (each needs separate owner approval)

- **D0: offline only.** Implement the §5 files, run the offline tests, and build H_A and H_B (the owner installs the
  workflow). No cluster access and no credentials.

  Optionally, run a *local* Herdr 0.9.5 under an isolated `XDG_CONFIG_HOME` with a stub `openshell`, as in Stage A
  and EXP-006. It would confirm that the registration survives clean stop and SIGKILL (aged > 5 s) and is re-typed
  after a client attaches. It needs no gateway and no credential.
- **D1: synthetic on Kubernetes, no model spend.** A scratch namespace, the Herdr StatefulSet on H_A, and one counter
  sandbox.
  1. Run A′ first: D-T1 to D-T4a with manual `hn-attach`, as the control.
  2. Then run A: D-T1 to D-T7, and D-T9.

  D1 de-risks automatic reattach, lease timing and the upgrade path before any spend.
- **D2: real agent.** The same sequence with the Stage C launcher and Claude Code: D-T1 to D-T9.

### 6.3 Tests and pass/fail

The run order is D-T1, D-T2, D-T3, D-T4a, D-T5, D-T6, D-T7, D-T4b, D-T8, D-T9. The forced replacement runs last
among the Herdr events, so a debounce loss or identity change in it cannot block the upgrade tests.

| Test | Action | PASS requires | Criterion |
|---|---|---|---|
| D-T1 attach | New pane, `hn-attach S`; a probe through `herdr pane send-text` | An ACK (D1), or an agent reply containing the run codeword (D2), in `herdr pane read`. The pane's identity matches the kubectl capture. The pane holds the lease: its token reaches the agent (ledger or transcript user turn). | 1, 2 |
| D-T2 pane close | `herdr pane close` while a step has started but not completed (per the ledger) | Primary identity unchanged. The in-flight step completes. ≥ 2 further ledger steps complete with no attachment. | 3, 6 |
| D-T3 reattach | New pane, `hn-attach S` | Same identity. The replay contains output from before the close. The codeword question is answered in the **same** session id and transcript. | 5 |
| D-T4a graceful Herdr pod replacement | With the pane attached, `kubectl delete pod` (grace 30 s); the StatefulSet recreates it; the scripted client attaches | Identity unchanged. ≥ 2 ledger steps inside the Herdr-absent window. A pre-kill copy of `session.json` shows the `agent_resume` argv. After replacement, `hn-attach` starts **with zero harness `send-text`/`send-input` calls to that pane**; it logs its ppid, tty and `HERDR_PANE_ID` at start. Same session. The restored pane acquires the lease. | 4, 5, 6 |
| D-T5 Herdr upgrade | Change the StatefulSet image H_A → H_B (Herdr 0.9.4 → 0.9.5, or digest-only, per D-5) | As D-T4a, plus the session loads with no new `session-backups/` entry | 4, 5, 6 |
| D-T6 Herdr rollback | H_B → H_A | Identity unchanged (gating). Automatic reattach and session-schema compatibility are **recorded**. A schema incompatibility is an observed result, not a FAIL of the hypothesis. | 4 |
| D-T7a single writer, two attachments | P1 is the writer. P2 is a second Herdr pane running `hn-attach S`. P3 is an independent `openshell sandbox connect S` (a second scratch pod, or `kubectl exec` into the Herdr pod, per D-4). Distinct tokens are typed into P2 and P3. | P2 and P3 show "attached read-only". Their tokens are absent from the transcript user turns and the ledger. P1's token arrives. The agent PTY's window size is unchanged by P2/P3 attach or resize (from `stty size` in the workload, or the recorded geometry). After P1 closes, the next P2 keystroke wins the lease and is forwarded (expected). | 7 |
| D-T7b two Herdr clients, one pane | A second scripted Herdr client views P1 and types a token | **Expected:** the token arrives (a shared lease, §1.4). Recorded to document that Herdr has no per-human write lock. | 7 (scope) |
| D-T4b forced Herdr pod replacement | Registration aged > 5 s; `kubectl delete pod --grace-period=0 --force`; the client attaches | Identity unchanged (gating). Automatic reattach is **recorded** (classification per §6.1). Time until the restored pane holds the lease is **measured** (the stale-lease release; not asserted). | 4, 5, 7 |
| D-T8 isolation | Before and after the run, inside the Herdr pod and the sandbox | (i) The Herdr pod's env, files, home PVC, Herdr session files and `/proc/*/{cmdline,environ}` contain no string with the Anthropic key prefix `sk-ant-`, no JWT (`eyJ…` three-part), and no `oidc_token.json`. The only exceptions are the gateway credential file, the tmpfs CLI config and the OpenShell session UUID, all enumerated and excluded by path. (ii) The sandbox env shows placeholders only (FIND-094 method). (iii) All model POSTs go through the proxy, with 0 credential refusals (FIND-095 method). (iv) The sandbox policy hash is unchanged. (v) The Stage C blocked-destination probe is still blocked. (vi) A probe from the Herdr pod to one external host is denied. (vii) The gateway's audit or log shows no Exec, Create, Delete or Expose call by the Herdr principal. | 8 |
| D-T9 cleanup | Delete the sandbox, then the scratch namespace and its PVCs/PVs; revoke the D-4 credential and the Console key | `restore-check.sh` gives `restoration=matches-pre`. Residue is checked by explicit inventory: no Sandbox CR, workload pod, PVC/PV, Secret, NetworkPolicy or namespace with the run label; no OpenShell provider or sandbox with the run prefix; gateway generation unchanged. Owner confirms the credential and key revocation. Outstanding session tokens (24 h) are recorded. | 9 |

**Run-level PASS (D2)** requires all of these to pass:
- D-T1, D-T2, D-T3, D-T4a, D-T5, D-T7a, D-T8 and D-T9;
- unchanged identity at D-T6 and D-T4b.

D-T7b, and the automatic-reattach and schema fields of D-T4b and D-T6, are recorded. Following AGENTS.md, a
disproven hypothesis is still a valid result.

**Stop rules.** Any of these stops the run and goes to cleanup:
- an identity change at any event (the later events would no longer test the original process);
- 80 % of `BUDGET_USD`;
- a credential refusal;
- a key or JWT found outside the excluded paths;
- a sandbox policy change;
- any action outside the scratch namespace other than the recorded sandbox create and delete.

**Not repeated:** gateway restart (FIND-088, FIND-089 and FIND-097); workload-pod loss and native resume
(FIND-090, FIND-099 and FIND-100); credential-proxy placement (FIND-092 to FIND-095).

## 7. Risks, cleanup and rollback

| Risk | Mitigation |
|---|---|
| No Herdr client after replacement, so nothing restores | Inherent to the design (§1.2); the harness attaches a scripted client; the attach time is recorded |
| Restore types `hn-attach` before the network or DNS is ready | Bounded retry in `hn-attach`; D-T4a measures latency |
| Debounced save misses a fresh registration on SIGKILL | Registration aged > 5 s before D-T4b; recorded, not required |
| Stale input lease after abrupt loss leaves the restored pane read-only, and early keystrokes are silently discarded (upstream #4445) | In-cluster Service path only (§4.3); input-readiness rule (§1.3); the harness sends a no-op key, measures the read-only window and records discarded input |
| Connection caps refuse an attach | Per-sandbox SSH cap 20, separate from service forwards in v0.1.9; per-token cap 3 does not bind (a new session per `connect`); Stage D forbids forwards |
| User opens `connect` against a sandbox whose main process has exited | The wrapper's terminal branch stops retrying and points to operator-side inspection (upstream #4949) |
| An inherited ssh option routes one sandbox's session into another | v0.1.9 disables connection sharing; empty ssh config for the child (§5) |
| Raw 1 MiB replay garbles Claude Code's TUI until redraw | One resize after attach (SIGWINCH); check the codeword reply, not screen equality |
| A reattach silently reaches a new main process | `hn-attach` identity guard; the harness's primary identity is independent of Herdr |
| Ctrl-D sent through the pane detaches instead of reaching the agent | Documented; the harness never sends 0x04 |
| The gateway credential is broader than attach (no attach-only scope in v0.1.9) | Scratch workspace, run-scoped Secret file, child-only environment, tmpfs config, revocation at cleanup; Option B if unacceptable |
| `release-agent` ignored without a higher `--seq` | `--seq` re-read on every call; D0 test; the idle-prompt safety net as a backstop |
| Harness argv or path defects (FIND-080/098/101 class) | Offline tests in §5; exact argv matching; `--` on every path command |
| Herdr 0.9.4 ↔ 0.9.5 session schema change | D-T6 records it; the digest-only alternative (D-5) isolates image replacement |
| Touching the **live** Herdr by mistake | Scratch namespace only; harness guards as in EXP-006 (refuse unless the namespace matches `herdrnetes-exp008d-<run>`); GitOps freeze as in Stage C |

**Rollback.** Stage D does not touch the gateway, the controller, the live Herdr or GitOps. Rollback is to delete
the scratch namespace, the sandbox and their PVCs, and to revoke the run credential and API key. The Herdr image
change exists only in the scratch StatefulSet.

## 8. Findings reused versus new questions

**Reused, not re-tested.** All of these were owner-accepted at their stated scopes:
- FIND-071/072/073/074/076 (EXP-006 closeout, 2026-11-22): external ownership survives pane close and Herdr pod
  replacement under tmux; there is no attachment restore without help.
- FIND-080/081/082/085/086/087 (2026-11-23): connect spawns ssh; the client chain dies with Herdr; Stage A
  independence, single writer and retention; a recovered connection is not survival.
- FIND-088 to FIND-091: gateway restart and workload loss on Kubernetes. Accepted per the owner's Stage C
  instruction of 2026-11-25.
- FIND-092 to FIND-094 (2026-11-26, amended) and FIND-095 to FIND-097 (2026-11-26, amended): credential placement,
  the client-SIGKILL stand-in, and graceful gateway scale.
- FIND-098 to FIND-101 (2026-11-27): the argv limit, workload loss with native stop/start, prompted native resume,
  and the basename defect.
- FIND-003: Herdr's save debounce.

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
   Upstream [NVIDIA/OpenShell#4445](https://github.com/NVIDIA/OpenShell/issues/4445) reports about 30 s through
   `kubectl port-forward` and about 0.3 s direct, with the cause not established. Stage D's measurement would be
   evidence for this specific Herdr-pod-loss case only.
4. Do two-attachment single-writer semantics (FIND-086, local) hold on Kubernetes? What happens with two Herdr
   clients sharing one pane, and does a read-only attachment resize the agent PTY?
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

## 9. Decisions required from the owner before implementation

- **D-1** Approve, amend or reject Option A as the Stage D design, with A′ as the D1 control and B as the fallback.
- **D-2** Authorize D0 (offline implementation, tests and image builds). Say whether the optional local
  Herdr+stub check is allowed.
- **D-3** Order and gating: D1 (synthetic) before D2 (real agent), or D2 directly.
- **D-4** Gateway credential: option (a), (b), (c) or (d) of §4.2. Confirm the gateway's OIDC RBAC mode, scopes
  claim and a dedicated scratch OpenShell workspace. Confirm whether the gateway audit log can show calls per
  principal (D-T8 vii), and which pod runs D-T7a's P3.
- **D-5** Herdr upgrade definition: the 0.9.4 → 0.9.5 version change (which also tests schema compatibility), a
  digest-only image change, or both.
- **D-6** Spend: reuse the Stage C cap ($5 Console hard cap, `BUDGET_USD=2`) with a new key.
- **D-7** Approve a persistent scratch Herdr home PVC (Longhorn) in the scratch namespace. Automatic reattach after
  pod replacement needs it.
- **D-8** Confirm these are out of scope: live agent status, multi-sandbox scale, shared-PVC access and the broker.
- **D-9** Confirm the run-level PASS definition (§6.3), in particular that D-T4b and D-T6 gate on identity only.

**Review gate.** This proposal stops here. No implementation, build or run happens until the owner records
decisions D-1 to D-9 on issue #39.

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
      checked.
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
  - #4445 (open): delayed input-lease release after a client loss, on the `kubectl port-forward` path. It added the
    §1.3 input-readiness rule, the §4.3 Service-only gateway path, and context for §8 question 3.
  - #4472 (closed): already fixed in v0.1.9. The per-token cap of 3 is noted in §1.4.
  - #4949 (open): `connect` fails after the main process exits. It is reflected in the §1.3 terminal branch.
  - #3935 (closed): fixed in v0.1.9. The empty ssh config is in §5.

  Two analogues were noted, not adopted:
  - Herdr's own `terminal session observe`/`control` protocol, a possible template for an Option B broker;
  - the kubernetes-sigs agent-sandbox SSH forced-command gateway example, a narrow-credential pattern for Option B.

## Appendix: upstream source pins

- Herdr v0.9.5 source tarball `https://github.com/herdrdev/herdr/archive/refs/tags/v0.9.5.tar.gz`, sha256
  `a2486b09a8153630f6a19e72606ba1c961a6194bce13c09cba67ccce5e4252de`.
- OpenShell v0.1.9 source tarball `https://github.com/NVIDIA/OpenShell/archive/refs/tags/v0.1.9.tar.gz`, sha256
  `e92705150f012d8d0b080db9af3c2c38df3425782cc68355b9179342e59531ba`.
- Herdr 0.9.4 (H_A): the release binary sha256 is to be pinned at D0. Its source was not reviewed. Its
  resume-command support (≥ 0.9.2) is from the Herdr docs.
- Line numbers refer to the trees above and were reviewed as of 2026-11-28. The workstation OpenShell CLI is
  0.1.10 (Homebrew). It is **not** the pinned version and was not used.
