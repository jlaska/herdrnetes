# MVP-D2: agent start entry point and provisioning identity

*Agent-generated (Claude Code); offline research for [#141](https://github.com/jlaska/herdrnetes/issues/141). Not accepted. No live step was run or is authorized.*

- **Status:** Proposed (agent recommendation); awaiting owner decision MVP-D2.
- **Informs:** REQ-018 (transparent agent start), REQ-015, REQ-020; relates to REQ-014 ([#116](https://github.com/jlaska/herdrnetes/issues/116)) and the thin plugin ([#115](https://github.com/jlaska/herdrnetes/issues/115)). Consumed by [#143](https://github.com/jlaska/herdrnetes/issues/143) and [#121](https://github.com/jlaska/herdrnetes/issues/121). Coordinates with [#140](https://github.com/jlaska/herdrnetes/issues/140) (transport, researched concurrently; nothing here presumes its result).
- **Governing decisions:** [ADR-0002](../decisions/ADR-0002-openshell-owned-execution.md) decision 1 (Herdr never creates, stops or deletes sandboxes; a convention, not enforcement) and Alternatives E, F, G, H. The design of record is `docs/design/mvp-platform.md` from PR #130 (unmerged), section 5 decision 1 (`hn` on the operator workstation) and section 3 (`herdr.access`).
- **Labels:** **DEM** demonstrated, **DECIDED** accepted by the owner, **SRC** source-verified at a pinned tag (read, not run), **DOC** upstream documentation at that tag, **INF** inference, **HYP** hypothesis, untested.

## 1. Result in brief

1. **Herdr has no native mechanism that runs on the client machine under `herdr --remote`.** Every native trigger (custom command keybindings, plugin actions, plugin panes, event hooks, link handlers, status-bar commands) is executed by the Herdr **server**, which is the pod, as the pod's user. The client sends only an opaque command id. Herdr has no agent-launcher definitions, no layout templates and no command palette at 0.9.5. (SRC, section 3.)
2. A native one-keypress start is therefore **only possible by running provisioning logic in the Herdr pod** (option B with a separate provisioner, or option C with Herdr's own identity). There is no native option that keeps create authority on the client.
3. **Recommendation: option A** (`hn` on the client under the operator identity), with `herdr.access = remote` implemented by Herdr's own `--machine` API forwarding. ADR-0002 stays unchanged and no ADR-0003 is drafted. Option B is the documented upgrade path once REQ-014 narrows Herdr's credential; before that it adds components without reducing what a compromised Herdr can do.

## 2. Evidence base

| Item | Pin | Note |
|---|---|---|
| Herdr | upstream `herdrdev/herdr` tag `v0.9.5` (tag object `7573e82`, commit `2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01`); installed locally `herdr 0.9.5` | Latest stable release at research time. Source read from a shallow clone of that tag. Paths below are relative to the repository root at that commit. Documentation is `docs/next/website/src/content/docs/*.mdx` at the same commit (its CHANGELOG has an empty Unreleased section and `0.9.5` on top). |
| Herdr preview | `preview-2026-12-05-47171967debc` (commit `47171967`), 47 commits ahead of v0.9.5 | Only commit titles were read (GitHub compare). One `feat:` commit (OSC 7501 program status, #6349); the rest are fixes. No launcher, template, palette or client-side command change by title. **HYP:** full diff not read. |
| OpenShell | CLI 0.1.10 installed (`openshell --help` read only); gateway 0.1.9 per ADR-0002 | No gateway contacted. Role claims are taken from ADR-0002 (citing STAGE-D-PROPOSAL 4.1), not re-read from OpenShell source here. |
| `hn` | `platform/cli/src/hn/{lifecycle,herdrctl}.py` on `gh/agent/mvp-138-smoke-doctor` (unmerged) | Offline skeleton. |

## 3. Native Herdr launch mechanisms and where they execute

Question asked: when a user is connected with `herdr --remote <target>`, where does each mechanism run, as whom, and can it call out to a provisioner?

**Mechanism of execution (SRC).** The client TUI renders locally. A `--remote` client is started with `HERDR_REMOTE_KEYBINDINGS` set (`src/client/handshake.rs:35-47`), which selects the keybinding source: `local` (default, `RemoteLocal`) or `server` (`Endpoint`). In `RemoteLocal` the snapshot's command list is ignored (`src/client/shell/config.rs:237`) and any local `[[keys.command]]` entries are cleared (`src/client/shell/config.rs:325`). In `Endpoint` mode the client builds key bindings from the server's published manifest and keeps only an opaque `command_id` and labels (`src/protocol/wire.rs:1006`; comment at `src/client/shell/config.rs:267`: "The client never executes this field"). On a keypress the client sends `command.invoke` with that id; the server resolves it from its own registry and executes it (`src/app/custom_commands.rs:80-110, 212-226`) with `HERDR_SOCKET_PATH`, `HERDR_BIN_PATH` and active workspace, tab and pane ids in the environment (`custom_command_env`, `src/app/custom_commands.rs:244`). DOC agrees: "Local custom command keybindings are not sent, because those commands would run on the remote host" (`persistence-remote.mdx:59`); "Custom commands and plugins advertised by the selected server still run there" (`connecting-machines.mdx:112`); custom commands "belong to the server where the panes run" (`configuration.mdx:53`).

| # | Mechanism (0.9.5) | Where it runs under `--remote` | Identity | Can call a provisioner | Source |
|---|---|---|---|---|---|
| 1 | `[[keys.command]]` type `shell` (detached `/bin/sh -lc`), `pane`, `popup` | Herdr server (pod). Only works with `--remote-keybindings server`; with the default local keybindings no custom command is bound at all | Pod user of the Herdr server, with the pod's environment and mounted credentials | Yes, anything the pod can reach (network, files, `openshell`) | SRC `config.rs:237,325`; `custom_commands.rs:212-226,288`; DOC `configuration.mdx` custom command section |
| 2 | `[[keys.command]]` type `plugin_action` and `herdr plugin action invoke` | Server | Same. DOC: plugin commands "run as your user, inherit your environment, and can call the full Herdr CLI"; Herdr "does not review or sandbox plugin code" | Yes | DOC `plugins.mdx` (Trust and security, Commands and environment) |
| 3 | Plugin `[[panes]]` (overlay, popup, split, tab, zoomed): an interactive picker process | Server (a pane process of the server) | Same | Yes. This is the only native way to get **user input** (for example choosing a repository alias) because a shell custom command has no argument prompt | DOC `plugins.mdx` Panes; CLI `herdr plugin pane open` |
| 4 | Plugin `[[events]]` hooks and `[[startup]]` | Server | Same | Yes, but event-driven, not user-driven | DOC `plugins.mdx` |
| 5 | Plugin `[[link_handlers]]` (Ctrl-click a matching URL) | Server (plugin action) | Same | Yes | DOC `plugins.mdx` |
| 6 | Status-bar `command` entries | Server | Same | Read-only display, not a launcher | DOC `configuration.mdx` status area |
| 7 | Socket API and CLI: `workspace create`, `pane split`, `pane run`, `pane rename`, `agent start`, `plugin pane open` | The socket belongs to the server. A client reaches it with `herdr --machine <label> <command>` (saved SSH machine; JSON over a non-interactive `ssh ... herdr --session S remote-api-bridge`), or from inside a pod pane over the local socket | `--machine`: the SSH login user on the pod, that is Herdr's user. In-pod: Herdr's user | `--machine` is the way a client-side program drives panes with no kubectl | SRC `src/cli/target.rs:212` (machine prefix), `src/remote/attach.rs:2666-2716` (`remote-api-bridge`); DOC `cli-reference.mdx` Saved SSH machines |
| 8 | `herdr agent start <name> --kind KIND --pane ID` | Server; launches one of Herdr's built-in agent kinds (claude, codex and so on) as a local process in an existing shell pane | Pod user | Not a provisioner. It starts the agent **in the pod**, which is the ADR-0001 model that ADR-0002 replaced | DOC `cli-reference.mdx` Agents |
| 9 | Agent definitions or launchers, layout or workspace templates, command palette | **None exist.** `config-reference.json` has no launcher or template keys. "Agent manifests" are detection rules, not launchers. The only layout automation is a plugin (the example repository's `dev-layout-bootstrap`) | n/a | n/a | SRC `docs/next/website/src/data/config-reference.json`; DOC `cli-reference.mdx` (`agent-manifests` is a server command for detection) |
| 10 | Local (client-side) execution of any of the above | **Not available** under `--remote` or saved machines: "Herdr does not copy local command plugins, configuration, executables, or secrets onto SSH hosts" and local custom commands are cleared | n/a | n/a | SRC `config.rs:237,325`; DOC `connecting-machines.mdx:112` |

Conclusions:

- **Client-side native trigger: none (SRC).** The only way a keypress inside the remote TUI starts something is by running it on the server. A "native Herdr trigger on the client invoking `hn`" does not exist for a `--remote` session.
- **A weak client-side hybrid exists (HYP):** a user can also run a *local* Herdr server on the workstation (saved-machine "Local") and bind a plugin action there that runs `hn create`. It would only fire from a Local workspace, not from the remote workspace the user is looking at, so it is a terminal with extra steps. It is not recommended and is not tested.
- **Identity of anything native is Herdr's identity.** The bridge and every trigger run as the Herdr user in the Herdr container (consistent with the #140 statement that the bridge is a shell as the Herdr user). That user has the mounted gateway client credential for `hn-attach` (design of record section 3, credential file at `/var/run/hn-attach/credential/env`) and is a role-`user` principal that can technically create sandboxes (ADR-0002 decision 1, DECIDED as a convention).
- **Observation that shapes the blast-radius analysis (INF from the two points above):** anyone holding the remote-access SSH key already gets a shell in the Herdr container as that user. The "Herdr never creates" rule is therefore not enforced against a remote-access user today. It is enforced only by convention (ADR-0002), and the REQ-014 broker (Alternative F) is the proposed enforcement. This affects how much B and C add (section 6) but does not make C acceptable.

## 4. How pane operations reach Herdr (all options)

The start flow needs: create a workspace for the repository alias (or reuse it), split a pane, run `hn-attach <sandbox> <ms>` in it, and read session state for deduplication. (Design of record section 3.2; `hn` skeleton `herdrctl.py` `Herdr._wrap`, `open_pane`, `read_session`.)

| Phase | Path | End-user path? |
|---|---|---|
| Before #25 | `herdr.access = kubectl`: `kubectl exec <herdr pod> -c herdr -- herdr ...` from the operator workstation (`herdrctl.py`) | **No.** Operator only, documented fallback (design of record decision 1). The end user has no remote Herdr access before #25 at all. |
| After #25 | `herdr.access = remote`. Current skeleton: `ssh -T -o BatchMode=yes <target> herdr ...` and `cat session.json`. **Proposed refinement (SRC, DOC):** use Herdr's own `herdr --machine <label> workspace/pane ...` and `api snapshot`, which forward the JSON API over non-interactive SSH to `remote-api-bridge`, never install, start or restart a server (`cli-reference.mdx`: "the bridge never installs, starts, or restarts a server"), and do not interpolate payloads into a shell line | **Yes:** no kubectl, no Kubernetes credential |

What this needs from the #140 transport (state, not presume):
- The SSH account reached by the client must be allowed to run `herdr --session <s> remote-api-bridge` (and `--check`), not only `herdr remote-client-bridge`. A forced command pinned to `remote-client-bridge` would break `hn` pane operations (`src/remote/attach.rs:2666-2716`). If #140 pins a forced command, the skeleton's `ssh ... herdr ...` and `cat` reads break too. **HYP:** unverified against any chosen transport.
- A one-time interactive `herdr machine add <target>` on the client, which can prompt to install or restart a remote server (default No) (`connecting-machines.mdx`). Whether that is acceptable against FIND-026 and FIND-027 is for #140; `--machine` calls themselves never install or start.

For options B and C pane operations are **local socket calls inside the pod** (`HERDR_SOCKET_PATH` is injected, `custom_command_env`), so they need neither kubectl nor SSH nor #25. That is a real advantage of B and C. It is also why they only matter to a user who already has remote access (#25) or an operator `kubectl exec -it` session.

## 5. Options

### Option A: `hn` on the client workstation, operator OIDC identity (design of record default)

- **Start action.** In any client terminal: `hn create <repo-alias>`. It creates the sandbox, waits for Ready, delivers the scoped credential (#26), hydrates (#112), launches the agent, and opens the pane (via section 4). The user's already attached `herdr --remote` TUI shows the new pane because the pane is created in the server (server owns panes and any attached client shows them; DOC `persistence-remote.mdx`, `concepts`). The user runs no `openshell` or `kubectl` command (REQ-018 as written is met).
- **Client prerequisites (DECIDED/DOC unless marked):** `hn` (design: `uv tool install ./platform/cli` or pinned `uvx`); the `openshell` CLI (0.1.10 locally; gateway 0.1.9, version skew HYP); a Herdr client binary 0.9.5 or later with a saved machine for `--machine`; an SSH key authorised by the #140 transport; the operator OIDC login for the gateway. No Kubernetes credential and no kubectl.
- **Gateway reachability and login.** `openshell` addresses a gateway by URL (`--gateway-endpoint`) or a registered name; `openshell gateway add <endpoint> --oidc-issuer ...` registers an OIDC gateway and `openshell gateway login` runs the browser login (CLI 0.1.10 `--help`). So the client needs network reach to the gateway endpoint over HTTPS. **This reach is required by REQ-015 regardless of the start option** because `hn list`, `hn delete` and the deletion-protection probe (`sandbox exec`) run on the operator's workstation (design section 3.2, 3.3). A therefore adds no gateway exposure beyond REQ-015's. Whether the #140 transport also carries gateway traffic (for example an overlay network) or the gateway needs its own exposure is #140's answer. If #140 provides SSH-only reach and the gateway stays cluster-internal, A and REQ-015 both need a second path. **HYP.**
- **Works from a remote Herdr client?** Yes, but not from inside the remote TUI: the user needs a second client terminal (or a local shell alias or Local Herdr pane) to run `hn create`. The result appears in the open TUI. This is the UX cost against B and C.
- **Identity.** Mutating calls run as the human operator's OIDC session. `hn` refuses to run mutating verbs if the active principal equals Herdr's (`identity_guard`, design 3.4; `lifecycle.py:119`). Create authority never enters the Herdr pod.
- **Blast radius.** Compromise of the operator workstation gives the operator's authority (accepted by definition of operator). Compromise of Herdr gives nothing new relative to today.
- **New components.** Zero new runtime components. `hn` is already a work item (#121, #143).
- **Failure and cleanup (REQ-020).** `hn` is a single foreground process on the user's terminal: it prints each step, removes what it created on failure or exits 7 with an exact leftover list, and re-run is idempotent (#143 criteria). Weakness: the process dies with the client (laptop sleep, dropped network) and leaves a partial state to be reported on the next run. `hn sweep --dry-run` and `hn status` cover orphans (REQ-020).
- **Pane operations:** section 4.

### Option B: native trigger in Herdr calling a separate provisioner that holds create authority

- **Smallest viable component (HYP; not built).** A small **provisioner** pod in the platform namespace, separate from Herdr, running the same `hn` library behind a narrow request API. Its API has one mutating verb, `create(alias)` (plus read-only `status(request_id)`); `delete` is not exposed, so the REQ-015 deletion-protection path stays operator-only.
  - **Identity:** its own OIDC client at the gateway (role `user`, because OpenShell 0.1.9 has no create-only role, ADR-0002 decision 1 and Alternative F), distinct from Herdr's. It also holds the per-alias repository tokens or the issuer credential (#26) because nobody at a terminal supplies them.
  - **Authentication of requests:** the caller is the Herdr pod, authenticated at pod level: a projected Kubernetes service-account token with a dedicated audience, validated through TokenReview, plus a NetworkPolicy allowing ingress only from the Herdr pod (HYP). This authenticates "the Herdr pod", **not the human**. Under `--remote` every user is the same pod user, so per-user attribution is lost. For the single-operator MVP that is tolerable. For more users it is not.
  - **Constraints:** a repository-alias allowlist (alias maps to a repository URL, an agent image digest and a provider profile; no free-form arguments), a cap on concurrent sandboxes carrying the platform prefix, a rate limit, fixed naming, and an audit line per request. Create forms outside the allowlist are refused, as in `hn`'s create-form guard (design 3.4).
  - **Compromise of the provisioner:** can create sandboxes for allowlisted aliases up to the caps, and (because its role is `user`) anything role `user` permits if the credential itself is stolen, plus read the alias tokens. This is the same ceiling as a compromised Herdr today, concentrated in a component with a smaller attack surface and no terminal content.
- **Native trigger.** A plugin (this is #115's "thin plugin", baked into the image, because `herdr plugin install` clones and builds at runtime, ADR-0002 Security limitations) declares an action and an optional popup pane. The pane lists the allowlisted aliases, calls the provisioner, then opens the pane over the **local** socket. It needs `--remote-keybindings server` for the key to exist on a `--remote` client (section 3, row 1). The default local keybindings carry no custom command. For saved machines the Local-source branch merges the server's manifest (`config.rs:240-262`), so it likely works there (INF).
- **Relation to #116 and #115.** The REQ-014 broker (F) is attach-only; the provisioner is create-only. They are mirror images and could share a base image and deployment pattern, but must hold **separate gateway identities** or REQ-014's least-privilege purpose is lost. #115 becomes the trigger half of B. It is not authority and stays post-MVP P2. B promotes it to MVP and makes it security-relevant, because the plugin runs with Herdr's full trust and calls the provisioner as Herdr.
- **Does B reduce what a compromised Herdr can do? Not before REQ-014.** Herdr keeps a role-`user` credential for `CreateSshSession` (ADR-0002 decision 1, Security limitations). A compromised Herdr can create and delete sandboxes with that credential and ignore the provisioner entirely. B's benefits before REQ-014 are UX (one key), start in the server (survives a client disconnect), and a constrained default path. They are not containment. After REQ-014 (Herdr holds attach-only authority) B becomes the *only* create path from the Herdr side, and its allowlist and caps are real controls.
- **Failure and cleanup (REQ-020).** The flow runs detached from the user's client, so a dropped connection does not strand a partial sandbox, which is better than A. Reporting is worse: a detached shell custom command has no output channel, and a `pane` or `popup` command closes when it exits, which would erase the failure text unless the trigger waits for a key (INF from `configuration.mdx` custom command types). The provisioner needs its own state to make a re-run idempotent and to report leftovers; that logic is `hn`'s plus a persistent request record. HYP.
- **Gateway reach.** The client needs no gateway reach for the start. It still needs it for `hn delete`/`list` (REQ-015), so this saves nothing unless delete is also moved (which is Alternative H, rejected).
- **New components:** provisioner service (image, Deployment, service account, NetworkPolicy, secret store of alias tokens, request log) and the baked plugin, plus an ADR-0003. At least three new artifacts beyond A.
- **Pane operations:** local socket in the pod for both phases; no kubectl, no SSH (section 4).

### Option C: `hn` runs in the Herdr pod under Herdr's identity (ADR-0002 Alternative E)

- **Start action.** A custom command or plugin action runs `hn create` directly in the pod. Same trigger mechanics as B, no extra component.
- **Amendment needed.** ADR-0002 decision 1 changes from "Herdr never creates, stops or deletes sandboxes" to "the Herdr identity creates sandboxes". Alternative E would be reversed, the design of record's identity guard (refuse mutating verbs under Herdr's principal, section 3.4) would be inverted, the `hn` binary would ship in the Herdr image (design section 3 says it does not), and REQ-018's text ("starting it from inside Herdr needs a separate provisioning identity") would be contradicted.
- **Identity and blast radius.** Creation is attributed in gateway audit to Herdr's principal, not the human. In addition to what a compromised Herdr can do today (ADR-0002 Security limitations: exec, create, delete, stop and start, provider attach and detach, key-oracle use, transcripts), C puts the **repository tokens** (or the issuer credential, #26) and the create-time inputs into the Herdr pod, where every pane shell and every plugin can read them. Today the key value for inference never enters the pod (ADR-0002 decision 4). C breaks that property for Git. It also makes create and delete a routine, unreviewed code path for the broadest credential, which is the reason Alternative H was rejected. No constraint (allowlist, quantity limit) can be enforced against a compromised Herdr, because the constraints are code running as the attacker.
- **Failure and cleanup.** Same as B, without a request record, and cleanup shares a fate with Herdr: a Herdr restart or upgrade (the thing ADR-0002 is built to survive) during a start interrupts it mid-way. Worse than B and A on REQ-020.
- **New components:** none besides the trigger. **Pane operations:** local socket.
- C is the smallest build but the only option that is a direct reversal of an accepted decision and that moves secrets into the pod.

### Hybrid considered: A with a native client-side trigger

Not available natively (section 3, row 10). The closest honest hybrid is **A with a native in-pod trigger that only prints the command to run** (for example a popup showing `hn create <alias>`). It adds no capability and is not recommended.

## 6. Comparison

| Criterion | A: `hn` on client | B: native trigger + provisioner | C: `hn` in pod |
|---|---|---|---|
| **UX transparency** | One command in a client terminal. No openshell or kubectl. Needs a second terminal next to the remote TUI. | One keypress in the TUI plus a picker, if the user attaches with `--remote-keybindings server` (HYP for saved machines). | Same as B, without the provisioner. |
| **Identity** | Operator OIDC, human attributable. Create authority stays outside the pod (consistent with ADR-0002 d1). | Separate provisioner identity (role `user`; no narrower role in 0.9.5 gateway). Caller authenticated as "the Herdr pod", not the person. Needs ADR-0003. | Herdr's identity. Needs an ADR amendment reversing Alternative E. |
| **Blast radius** | No change from today. Operator workstation compromise = operator authority (accepted). | Provisioner compromise: allowlisted creates up to caps, plus stolen credential's role-`user` reach and alias tokens. **Compromised Herdr is unchanged until REQ-014**. | Compromised Herdr gets create and delete as a routine path **and** the repository tokens. No enforceable constraint. |
| **New components** | 0 (`hn` is already planned) | 3+: provisioner, baked plugin, ADR-0003; alias token store; request log | 0 beyond trigger; `hn` baked into the Herdr image; secret mounts in the Herdr pod |
| **Failure and cleanup (REQ-020)** | Foreground, step-by-step output, exit 7 with leftovers, idempotent re-run. Dies with the client connection. | Survives client disconnect. Reporting needs design (detached command has no output). Needs persistent request state. | Survives client disconnect but dies with a Herdr restart or upgrade. Reporting as B. |
| **Remote access (#140)** | Needs: SSH account allowed to run `remote-api-bridge` (or `ssh herdr ...`); client reach to the gateway (already required by REQ-015). | Needs nothing from the transport for create or pane ops (local socket); needs `--remote-keybindings server` on the client. Gateway reach still needed for delete. | Same as B. |
| **Pane ops before #25** | Operator-only `kubectl exec` (`herdr.access = kubectl`); not an end-user path | Local socket in pod (the user has no remote access yet; operator `kubectl exec -it` only) | Same as B |
| **Pane ops after #25** | `herdr.access = remote` via `herdr --machine` or `ssh`; no kubectl, no Kubernetes credential | Local socket; no kubectl, no SSH | Same as B |
| **ADR impact** | None. ADR-0002 unchanged. | New ADR-0003 amending decision 1 | ADR amendment reversing Alt E and the identity guard |

## 7. Recommendation

**Adopt option A for the MVP**, implemented with `herdr.access = remote` over Herdr's own `--machine` API forwarding once #25 exists, and `kubectl exec` as the operator-only fallback before it. ADR-0002 is unchanged, so no ADR-0003 is drafted.

Rationale:

1. The native investigation shows native UX is only possible by running provisioning in the pod. That is either C (reverses an accepted decision and moves repository tokens into the pod) or B (a new component).
2. B does not buy containment while Herdr keeps a role-`user` credential, and even the SSH-key holder already has a shell as Herdr's user (INF, section 3). Its allowlist and caps constrain the *UX path*, not an attacker. It becomes valuable only after REQ-014 narrows Herdr's credential. Building it first would spend three components to move the create authority one hop without removing it.
3. REQ-018 as owner-worded (one user action, no `openshell` or `kubectl` command, no unreported leftovers) is met by A. A also puts the human's identity in the gateway audit trail and keeps repository tokens on the operator side, which is where design section 3 G already places them (token supplied at create by stdin or prompt).
4. A's gateway reach is not incremental: REQ-015's `hn delete` and `hn list` already need it.

**Runner-up cost (B).** One provisioner component with its own gateway identity and alias-token store, a baked plugin (#115 promoted from post-MVP P2 to MVP), an accepted ADR-0003, a TokenReview and NetworkPolicy design, a request record for idempotency and cleanup reporting, a failure-reporting UX for detached commands, and `--remote-keybindings server` on every client. In return: a one-key start inside the TUI, a start that survives client disconnects, and no client gateway reach for the start only. **Trigger to revisit:** REQ-014 is built and Herdr no longer holds create authority, or the owner decides the second-terminal UX is unacceptable. At that point B is the coherent design (provisioner and attach-only broker as sibling identities).

Why not C: it is the cheapest build but the only option that reverses ADR-0002 d1 in practice, weakens decision 4's property for Git credentials, makes Herdr's restart a start-failure mode, and cannot enforce any constraint against a compromised Herdr.

## 8. Requirements the recommendation places on other work

- **#140 (transport):** the SSH account must allow `herdr remote-api-bridge` (or the skeleton's `ssh herdr ...` and session read), not only the client bridge. Client reach to the gateway must be stated (same path or separate). No kubectl or Kubernetes credential on the client.
- **#143:** the start flow calls pane operations through the `Herdr` seam only. `read_session` should move from `cat session.json` to an API read (`api snapshot` or `pane list`) when `herdr.access = remote` is implemented, so a restrictive SSH command policy does not break it (HYP, to be checked in #25).
- **#121/#143 documentation:** the runbook states that the user runs `hn create` in a client terminal and that the pane appears in the open Herdr client.

## 9. Unverified and open

- **HYP:** whether saved machines (`herdr machine`) bind the selected server's custom commands in the local keymap (read from `config.rs:240-262`; not run). Needed only to size option B.
- **HYP:** full diff of the 2026-12-05 preview not read. Only commit titles.
- **HYP:** OpenShell role definitions were taken from ADR-0002, not re-read from source here. Whether a create-only role or a narrower mapping exists in 0.1.10 would change the provisioner's ceiling (and option B's value).
- **HYP:** `herdr --machine` pane operations against this deployment. No live Herdr was contacted.
- **HYP:** the openshell client 0.1.10 against gateway 0.1.9 (skew), and the browser-based `gateway login` on a headless client.
- **Owner questions:** (1) Is a second client terminal acceptable for MVP-D2, or is a one-key start inside the Herdr TUI a requirement? A yes to the latter selects B and a new ADR-0003 (and promotes #115). (2) Is a single operator the MVP user population? B authenticates the Herdr pod, not the person. (3) May REQ-018's "starts it from inside Herdr" wording be read as post-MVP?

## 10. What changes if the owner decides otherwise

- **B chosen:** draft ADR-0003 amending ADR-0002 decision 1 (provisioner identity, request authentication, allowlist and caps, separation from the REQ-014 broker), re-scope #115 into the MVP, add a provisioner issue under #126.
- **C chosen:** an ADR amending decision 1 and reversing Alternative E, with the repository-token handling for the pod specified first.
- **A chosen:** record MVP-D2 on #141; update design of record decision 1 (add the `--machine` refinement), #143 and #121. ADR-0002 unchanged.
