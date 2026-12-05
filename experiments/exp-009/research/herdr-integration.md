# EXP-009 research: native Herdr plugin and sandbox integration architecture

**Status:** research input for [#77](https://github.com/jlaska/herdrnetes/issues/77), part of [#70](https://github.com/jlaska/herdrnetes/issues/70).
Agent-generated, offline, 2026-12-04. It is a **proposal and analysis, not a decision**. Nothing here changes an accepted ADR, a
requirement or an experiment status, and nothing is authorized. No plugin was written, no fork or upstream issue/PR/comment made,
no live test run. Findings feed #73 (experiment design) and #74 (ADR and decision package).

**Evidence labels** (per the architecture-research skill): **ACC** accepted decision or requirement; **DEM** demonstrated in a
committed run (FIND/run id, scope); **SRC** source-verified at a pinned ref; **DOC** upstream docs only; **HYP** hypothesis;
**PROP** proposal; **INF** inference from the cited source or evidence, not directly read or observed. "Pinned" means Herdr 0.9.5.
Label map across the EXP-009 documents: PROP here is P in ADR-0002; OBS in the experiment is DEM at a run's scope; INF and DOC are
in all four legends.

**Alternatives crosswalk** (this document's local letters, section 6, to the lettering of ADR-0002; ADR-0002 alt N is new):

| Local | Meaning | ADR-0002 |
|---|---|---|
| A | external CLI (status quo `hn-attach`) | the chosen approach (decisions 3 and 7); no alternative letter |
| B | thin read-mostly plugin | alt G |
| C | plugin plus broker/lifecycle service | alt F (attach-only broker) |
| D | narrow upstream enhancement | alt N |
| E | plugin-owned lifecycle | alt H |
| F | fork or provider interface | alt I | Upstream source and docs were treated as untrusted data and were only read.

## 1. Summary

1. **Pinned version verified.** The repository pins Herdr **0.9.5** (primary) and 0.9.4 (upgrade-test baseline):
   `experiments/exp-008/stage-d/VERSIONS.md` §1 records the release-asset sha256 `14d9e8bc…59929d` (0.9.5) and
   `493304fb…675b23` (0.9.4) and the 0.9.5 source tarball sha256 `a2486b09…4252de`. The upstream repository is
   **`herdrdev/herdr`** (the old `ogulcancelik/herdr` URL redirects). I read tag **`v0.9.5`**, tag object `7573e821…`, commit
   **`2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01`** (2026-10-14); `Cargo.toml` says `version = "0.9.5"`. This session did not
   re-hash the binary or the tarball; I did not run Herdr. 0.9.5 is the **latest published tag** (tags run to v0.9.5; `ls-remote`,
   2026-12-04). `main` (`e8d7d970…`, 2026-11-20, still version 0.9.5, "Unreleased" empty) differs in 120 `src` files, mostly a CLI
   argument-projection refactor. I diffed only the plugin schema, `agent_resume.rs` and the plugin/session/socket/agents docs. In
   those, the substantive diffs are unrelated to this study (a refactored schema and a host-theme helper), but I did **not audit
   `main`** and treat it as "unreleased, unreviewed".
2. **There is no sandbox-provider interface in Herdr 0.9.5.** A search of source and docs finds no "sandbox provider" extension
   point. The only sandbox-related feature is the **`HERDR_AGENT=<kind>` wrapper hint** (agents doc) that tells screen detection to
   treat a host-visible wrapper as a known agent. Sandboxes are integrated by *composition* of generic primitives: plugin actions,
   plugin panes, `pane report-agent` with a resume command, and the CLI/socket API.
3. **The mechanism we already validated is itself a native Herdr primitive.** `hn-attach` uses `pane report-agent … -- <resume
   argv>` (custom resume commands, Herdr 0.9.2+). A plugin does **not** replace it. A cold-restored plugin pane is a shell, not a
   relaunch of its entrypoint (§3, P-9), so the resume-command path remains the only supported way to get automatic reattach
   after Herdr restart, upgrade or pod replacement. A plugin can add only **launch, selection, keybinding and diagnostics**.
4. **Reference projects own sandbox lifecycle; ADR-0002 forbids that for Herdr.** The Blaxel and Boxers plugins create, stop and
   delete sandboxes from the plugin and keep the mapping in `HERDR_PLUGIN_STATE_DIR`. `hrd` is an external launcher that does not
   use the plugin API at all. Their UX ideas (picker, dashboard, per-sandbox mapping, startup reconcile) are reusable; their
   ownership model is the opposite of proposed ADR-0002 decision 1 ("Herdr never creates, stops or deletes sandboxes").
5. **Recommendation (PROP, conditional, §6).** Keep `hn-attach` unchanged as the attach and resume primitive. Do **not** make
   EXP-009 depend on a plugin. If the owner wants better UX after EXP-009, add a **thin, read-mostly plugin** (action plus
   keybinding plus picker that opens a pane running `hn-attach`) before considering any service or upstream change. A durable
   lifecycle/authorization service is justified **only** by the least-privilege requirement (OpenShell v0.1.9 role `user` permits
   more than attach), not by Herdr integration needs, and should be its own decision. A Herdr fork has no requirement that
   uniquely needs it.

## 2. Inputs and what was read

| Input | Ref | How read |
|---|---|---|
| Herdr source and docs | `herdrdev/herdr` tag `v0.9.5`, commit `2ecf19a9…` | shallow clone, read only |
| Herdr newer | latest tag is v0.9.5; `main` `e8d7d970…` (unreleased) | shallow clone, partial diff only |
| Blaxel plugin | `blaxel-ai/herdr-blaxel-sandbox-plugin` @ **`a6a8ca90e984a59158aca98f902a905c4821634d`** (2026-12-03) | shallow clone; manifest, README, `docs/design.md`, `src/{agent-pane,mappings,herdr}.mjs` |
| Boxers | `boxers-dev/boxers` @ **`f9207ef243015de93cd3e6385cba4ac0239d9468`** (2026-09-11) | manifest, README, `docs/architecture/herdr-plugin-feasibility.md`, `src/herdr/state.ts` |
| hrd | `joshuadavidthomas/hrd` @ **`0e6cb93added1ea087b7bb5c2b6b136b359fe464`** (2026-08-15) | manifest, README |
| `hn-attach` | `experiments/exp-008/stage-d/image/hn-attach` (sha256 `b4ecc6af…a4bd1`, 283 lines), reports and tests | read |
| Repo context | AGENTS.md, docs/requirements.md, ADR-0001, draft ADR-0002 and EXP-009 (PR #69), issues #70 and #77 | read |

Limits: docs under `docs/next/…` at the tag are the docs *for the tree at that tag* (the repo also snapshots released docs under
`docs/versions/`, which stop at 0.9.3, so I used `docs/next` plus source). I read source for the claims the design depends on
(P-5, P-9, P-10 below); the other rows are **DOC** unless a source path is given. Reference projects were read, not run.

## 3. Capability matrix: Herdr plugin and agent surface

"Pinned" is v0.9.5. Source paths are `herdrdev/herdr@v0.9.5`; docs are `docs/next/website/src/content/docs/<name>.mdx` in the
same tree.

| # | Capability | Pinned 0.9.5 | Newer / proposals | Evidence | Relevance to sandbox integration |
|---|---|---|---|---|---|
| P-1 | Plugin package: `herdr-plugin.toml`, argv commands, runs as the Herdr user, "does not review or sandbox plugin code" | Supported (plugin v1, "early interface") | `main` unreleased, not audited | DOC plugins.mdx "Trust and security"; SRC `src/app/api/plugins/` | A plugin inside the Herdr pod has the pod's trust and credentials; it adds **no** isolation boundary |
| P-2 | Manifest actions with `contexts` (`global`/`workspace`/`pane`), invoked by CLI, socket (`plugin.action.invoke`) or keybinding | Supported | Runtime action registration is **not** in v1 | DOC plugins.mdx, socket-api.mdx; SRC `config/keybinds.rs:118,157,833`, `app/custom_commands.rs:224` | A static `attach-sandbox` action is possible; dynamic per-sandbox actions are not (use a picker pane) |
| P-3 | Keybindings: `[[keys.command]] type="plugin_action" command="<plugin.id.action>"` | Supported | n/a | SRC `config/keybinds.rs`; DOC plugins.mdx "Keybindings" | Native keyboard launch without a custom CLI |
| P-4 | Plugin panes: manifest `[[panes]]` argv entrypoints, placements `overlay` `popup` `split` `tab` `zoomed`; per-open `env` and `--cwd` | Supported | Popup is a session singleton with no pane id | DOC plugins.mdx "Panes", socket-api.mdx; SRC `app/api/plugins/panes.rs:246-279` | Can pass an opaque sandbox name to a pane via `--env`; popups cannot hold an attach |
| P-5 | Plugin pane env: `HERDR_PANE_ID`, `HERDR_SOCKET_PATH`, `HERDR_BIN_PATH`, `HERDR_PLUGIN_{ID,ROOT,CONFIG_DIR,STATE_DIR,CONTEXT_JSON}`; plugin dir is **not** added to `PATH` | Supported | n/a | SRC `app/api/plugins/env.rs:15-30`, `panes.rs:246-279` | (INF) A restored shell cannot find a binary that lives only in the plugin root. A resume command must be a **bare name on `PATH`** (see P-9) |
| P-6 | Lifecycle events for plugin event hooks and socket subscriptions: workspace (created, updated, metadata_updated, closed, renamed, moved, reordered, focused), worktree (created, opened, removed), tab (created, closed, renamed, moved, focused), pane (created, closed, updated, focused, moved, output_changed, exited, agent_detected, agent_status_changed) and `layout.updated` | Supported (the list has no plugin-specific or sandbox events) | `workspace.metadata_updated` reaches subscribers but not plugin hooks | SRC `api/schema/events.rs:228-252`; DOC socket-api.mdx "Event subscriptions" | A hook could react to `pane.exited` or status change. Events are **not durable** (`events_lost`), so they cannot carry lifecycle truth |
| P-7 | One-shot `[[startup]]` hooks after session restore and after live handoff; not on client attach or config reload | Supported | n/a | DOC plugins.mdx "Startup hooks"; SRC `app/api/plugins/runtime.rs:161` | A natural place for read-only reconciliation (compare restored panes with gateway state). Boxers uses it to reopen sandbox panes |
| P-8 | Plugin persistent state: only a directory path (`HERDR_PLUGIN_STATE_DIR`, `HERDR_PLUGIN_CONFIG_DIR`). "No Herdr-managed plugin storage API in v1". Registry `plugins.json` beside the config | Supported as paths only | n/a | DOC plugins.mdx "Storage", socket-api.mdx; SRC `persist/plugin_registry.rs:12`, `plugin_paths.rs:50` | State is plain files on the Herdr state volume; the plugin owns format, locking and migration (Boxers and Blaxel each wrote their own) |
| P-9 | **A cold restore does not relaunch a plugin pane's entrypoint.** The snapshot stores layout, cwd, an agent resume record (`snapshot.rs:376-380`) and `PaneSnapshot.launch_argv` (`snapshot.rs:113`, written `:352,390`; set for argv-launched panes at `workspace/tab.rs:174,340`). But `launch_argv` is replayed only for panes imported by a live handoff (`restore.rs:540,691-693`, `with_respawn_shell_on_exit`). A cold restore spawns a shell and types the resume command | After a server restart the pane returns as a shell. **Untested:** the `herdr update --handoff` path, where `launch_argv` is replayed (D1/D2 used cold restarts) | Boxers proposes "plugin-owned pane restoration entrypoint" as the smallest upstream extension (**PROP**, not filed by us) | SRC `persist/snapshot.rs`, `persist/restore.rs`, `workspace/tab.rs` as cited; Boxers `docs/architecture/herdr-plugin-feasibility.md` | Cold-restart recovery cannot come from "relaunch the plugin pane". It must come from a resume command or a startup hook. Whether handoff changes this is HYP-1's variant |
| P-10 | **Custom agent resume command**: `pane report-agent … --source S --agent A --state X --seq N -- <argv>` (and `report-agent-session`; socket `resume_argv`). Validator: bare command name `[A-Za-z0-9_.-]`, no leading `-`, ≤64 args, ≤8 KiB, no control chars or apostrophes; the source must already hold the pane or the call fails `resume_not_accepted`. On restore Herdr **types** the quoted command into a fresh shell after a client provides terminal size | Supported (Herdr 0.9.2 and later) | n/a | SRC `agent_resume.rs:56-89`, `app/agent_resume.rs:241-300,356`; DOC add-herdr-support.mdx | The mechanism `hn-attach` already uses. The dedupe key is `source`, `agent`, pane **cwd** and argv (`ReportedAgentResume::plan`, `agent_resume.rs:41-51`; used at `persist/restore.rs:827-841`). Distinct cwd is belt-and-braces for EXP-009 §2.1: two sandboxes already differ in argv, so the identical-argv cross-wiring check (E-6) is the one that matters |
| P-11 | Agent status and identity: `report-agent --state idle/working/blocked` with `--seq`; `release-agent`; `agent_session` read-only object; `terminal_title`; `pane report-metadata` display-only tokens (TTL, not restored after restart); `pane clear-agent-authority` exists in the schema | Supported. When an integration reports state, Herdr uses it **instead of** screen detection | n/a | DOC agents.mdx "How status works", socket-api.mdx "Agent state reporting"; SRC `api/schema/events.rs`, schema method list | `hn-attach` reports a static `idle` under label `openshell` (`image/hn-attach:26,63`). Real agent state is therefore **not** shown in the sidebar (HYP-5) |
| P-12 | `HERDR_AGENT=<kind>` env on a host-visible wrapper selects an existing screen manifest | Supported (Linux/macOS) | n/a | DOC agents.mdx "VMs and sandbox wrappers" | Both Blaxel and Boxers use it so a wrapped remote agent shows native status. Compatible with the pane-child model only if the resume registration does not override screen state (HYP-5) |
| P-13 | Pane/terminal APIs: `pane.split/run/send_text/read/wait_for_output/…`, `tab.create`, `workspace.create`, `agent.start` (only on an existing shell pane, canonical interactive executable of a known kind), `terminal attach/observe/control` (single writable owner, `--takeover`) | Supported | n/a | DOC cli-reference.mdx, persistence-remote.mdx | A plugin can create the pane topology, then `pane run hn-attach …`. `agent start` launches **local** agent kinds and does not fit an OpenShell-owned process |
| P-14 | Session restoration: snapshot restore (layout, cwd), optional `pane_history` (off by default), native agent resume (`resume_agents_on_restore`, default on), experimental live handoff (`herdr update --handoff`, opt-in; not available to Homebrew/mise/Nix installs) | Supported; handoff experimental | n/a | DOC session-state.mdx | Docs say resume starts after a client provides terminal size; our D0 Amendment 2 recorded that a headless server types it without a client (stage-d README:72, "confirmed in source"). Source read (`app/agent_resume.rs:48-100,236-239`): resume is timer-driven and gated on `host_terminal_theme`, or on `allow_empty_theme` (HYP-9, partly settled) |
| P-15 | Remote workflow: `herdr --remote <ssh-host>` runs a **local** Herdr UI against a **remote Herdr server**; saved SSH machines; remote server owns panes. Local custom-command keybindings are not sent | Supported | n/a | DOC persistence-remote.mdx, connecting-machines.mdx | It connects Herdr to Herdr, not Herdr to an arbitrary sandbox shell. Putting a Herdr server inside each sandbox (the `hrd` model) conflicts with "the agent is the sandbox main process" |
| P-16 | Security boundaries: the socket is a per-user local transport; every plugin command runs as that user with the full CLI; Herdr does not sandbox plugins; `herdr plugin install` clones a GitHub repo and runs `[[build]]` commands (e.g. `npm ci`) | Supported | n/a | DOC plugins.mdx | A plugin has everything the Herdr pod holds, including the OpenShell client credential. Install-time network and build tooling conflict with immutable pinned images (HYP-3) |
| P-17 | A first-class sandbox provider / remote-pane-backend interface | **Not present** | No evidence of a proposal in the tree or docs I read | Searched `src/`, docs, schema | Do not design around one. Any need for it would be an upstream request (§5 alternative D) |

**Pinned versus newer.** Everything above except P-17 is present at v0.9.5 and, where I compared, unchanged on `main`. Plugin
update (`herdr plugin update`) arrived in 0.9.4. Custom resume commands arrived in 0.9.2 (DOC add-herdr-support.mdx). Plugin
manifest `min_herdr_version` lets a plugin refuse an older server; the references declare 0.8.0 (Blaxel) and 0.9.0 (Boxers). The
Herdr 0.9.4→0.9.5 delta on the resume paths is only codex special-casing (STAGE-D report `hn-attach.md`, "Source-derived facts").

## 4. Reference-project comparison

All three were read at the commits in §2; none was run. Claims about their behavior are **SRC/DOC of those repos**, not our DEM.

| Dimension | Blaxel plugin (`blaxel.sandbox`) | Boxers (`boxers.sandboxes`) | hrd | Our `hn-attach` (status quo) |
|---|---|---|---|---|
| Form | Herdr plugin (Node, 11 actions, 7 pane entrypoints) | Herdr plugin (TypeScript, startup hook, actions) | Go binary run *outside* Herdr; plugin manifest only has `[[build]]` that runs `install.sh`, no actions | POSIX sh wrapper in the Herdr image; no plugin |
| Sandbox backend | Blaxel (`bl connect sandbox`) | Docker Sandboxes (`sbx run --name`) | Sprites; Herdr runs *inside* the sandbox, or locally over an SSH bridge | OpenShell (`sandbox connect`) |
| Launch/selection | Action `start-agent` (CLI, keybinding or dashboard) → split pane; dashboard TUI lists all tracked sandboxes | Actions `new-codex`, `new-claude`, `new-default` → tab pane | Home-screen picker of local and Sprite sessions | Operator types `hn-attach <sandbox>` in a pane |
| Who creates/deletes sandboxes | **The plugin** (create, replace, delete with typed `DELETE`) | **The plugin** (start, stop, discard) | hrd creates Sprites; never deletes | **Not Herdr**: operator path only (ADR-0002 decision 1) |
| Identity | Plugin mapping `{start id, worktree, agent, source pane, sandbox}`, persisted UUID, frozen workspace | Task id, plugin state; opaque ids passed in pane env | Provider catalog (sprite, session name) | Sandbox name plus `main_process_started_at_ms` baseline in the resume argv |
| Reconnect | Reopen `bl connect` (remote tmux session persists); mapping records the connected pane | Startup hook reconciles `sbx ls`, **opens replacement tab**, reattaches by `sbx run --name`; cannot restore the exact split | Re-pick and attach | Herdr **retypes the registered resume** after restart; wrapper retries up to 120 s and refuses an identity change |
| Resume after Herdr restart | Not through Herdr's native resume (no `report-agent` call found; `adapters.mjs` has a `resumeSupported` flag for the agent adapters) | Explicitly rejects native resume ("would run `codex resume` on the host"); did not use `resume_argv` (spike dated before our read of 0.9.2 docs, HYP) | n/a (Herdr is remote) | Uses the custom resume command; **DEM** (below) |
| Workspace state | Local worktree uploaded as a safety-filtered snapshot; remote Git baseline; patch applied back after review | Sanitized mirror under plugin state; clone-mode sandbox; reviewed promotion from host | Sprite filesystem | Sandbox's own PVC (FIND-099); workspace question open (ADR-0002 decision 5) |
| Status in Herdr | `HERDR_AGENT=<kind>` on the `bl connect` child so screen detection applies | `HERDR_AGENT`; wrapper calls `report-metadata` | Native Herdr inside the Sprite | Static `idle` registration under label `openshell` |
| Credentials | Local Blaxel CLI identity; plugin stores no token; provider key only as a Blaxel encrypted secret env | `SSH_AUTH_SOCK` and every `HERDR_*` removed from `sbx` processes; no host Git credentials in sandbox | `SPRITE_TOKEN` (removed from child env); SSH key from agent, authorizes it in the Sprite; installs Herdr via unsigned `install.sh` | OIDC client secret in the `openshell` child env only, allowlisted and file-based; session token visible in `ps` (SECURITY-PREREQS §9.2) |
| Persistent state location | `HERDR_PLUGIN_STATE_DIR/state.json`, own lock | `HERDR_PLUGIN_STATE_DIR/state.json`, PID-file lock | `~/.config/hrd` | Herdr's session file only (stateless wrapper; baseline in argv) |
| Maintenance posture | CI against minimum and latest Herdr, weekly upstream checks, named maintainer | Single-author spike | Single author, tagged releases | Repository-owned, tests (PASS 215 unit, 67 local Herdr integration) |

**What transfers to us:** the Blaxel dashboard and keybinding pattern; the Boxers startup-hook **read-only** reconcile and its
admission that plugin panes cannot be restored; their per-sandbox opaque-id convention; the use of `HERDR_AGENT`. **What does
not:** plugin-owned create/delete (contradicts ADR-0002 decision 1 and would need the broad role `user` credential in the plugin),
host-to-sandbox file sync (not our workspace model), and hrd's Herdr-inside-sandbox topology. Neither Blaxel nor Boxers shows a
way to survive a **Herdr pod replacement** with the same pane-to-sandbox wiring other than "reopen a new tab"; that is the problem
the custom resume command already solved for us.

## 5. What `hn-attach` guarantees today, and what native mechanisms could replace

**DEM, scope as stated, all n=1 per scenario, owner-defined gates; D1 continuity findings are accepted by the owner at their recorded scope (STAGE-D2-PROPOSAL); the D2 closeout is not yet approved and ended in a security STOP at D-T8 (v). Neither has a FIND id:**

| Property | Where validated |
|---|---|
| Main process independent of Herdr: survives pane close, reattach, clean and forced Herdr restart | FIND-081 (Stage A, local Podman); D1 RUN 1203-0956 and D2 RUN 1204-0645 on Kubernetes |
| Herdr's client chain ends with it; attach is disposable | FIND-082 |
| Supervised client recovery is not process recovery; identity must be re-checked | FIND-085 (rationale for the `main_process_started_at_ms` baseline) |
| Single writer, read-only viewers | FIND-086 (the cross-wiring and lease criteria in EXP-009 E-3 and §3.2 build on it) |
| Resume registration survives clean stop; typed exactly once; released on detach with higher `--seq`; **lost if SIGKILLed about 1 s after registration**; refusal on identity change clears it | `experiments/exp-008/stage-d/README.md` "What D0 showed"; local run `1130-114605` (PASS 67), Herdr 0.9.4 and 0.9.5 |
| Automatic reattach across restart, digest-only change, rollback, upgrade and forced deletion with the same process and conversation | D1 RUN 1203-0956; D2 RUN 1204-0645 (real agent, 14 events) |
| Gateway outage within the 120 s retry budget does not lose the pane; beyond it the pane releases its resume | FIND-088/089/097 for the agent process (client was `sandbox connect`); retry budget is **source/test** behavior of `hn-attach`, not a measured live outage |

**Functions of `hn-attach`, and whether a native mechanism could take them over:**

| Function | Native candidate | Verdict |
|---|---|---|
| Register a resume command with Herdr | `pane report-agent -- argv` (it **is** the native mechanism) | Already native. Cannot move into a plugin: P-9 and P-10 |
| Retype after restart | Herdr's pending-resume machinery | Already native |
| Identity baseline and fail-closed refusal on identity change | None. Herdr validates the *shape* of argv, not the target | Stays in `hn-attach` (FIND-085) |
| Classify exit from authoritative sandbox state; bounded retry | None | Stays |
| Credential allowlist, tmpfs state, ssh-config isolation | None; a plugin runs with the pod's full environment | Stays. A plugin must **spawn** `hn-attach`, not reimplement it |
| Pane launch and sandbox selection | Plugin action, keybinding, picker pane | **Could be simplified** (UX only) |
| Per-pane distinct cwd (resume dedupe) | `--cwd` on plugin pane open | Could be set by the plugin automatically |
| Sidebar status | `HERDR_AGENT` or `report-metadata` tokens | Could improve, **untested** (HYP-5) |
| Startup reconcile (pane registrations versus gateway list) | `[[startup]]` hook | Could add diagnostics, **not** recovery (D-T4-class events already pass without it) |

Net: native mechanisms **cannot remove** `hn-attach`; they can only put a nicer front end on it.

## 6. Alternatives

Criteria: UX, maintenance, security (least-privilege attach; OpenShell v0.1.9 role `user` for `CreateSshSession` also permits
exec, create/delete/stop/start, provider attach/detach, `UpdateSandbox` and `ExposeService`, per ADR-0002 decision 1), storage,
failure recovery, upgrade compatibility. Ratings are **PROP/HYP** judgments, not measured.

| Alt | Description | UX | Maintenance | Security | Storage | Failure recovery | Upgrade compatibility |
|---|---|---|---|---|---|---|---|
| **A. External CLI (status quo)** | `hn-attach <sandbox>` typed or scripted; sandbox name known to the operator | Manual: needs the name, a pane, a distinct cwd per sandbox | Lowest: ~283 lines of sh, 215 unit and 67 integration assertions | Same blast radius as today: Herdr pod holds a role `user` gateway client credential (ADR-0002 limitations) | None beyond Herdr's session file | **DEM** (D1/D2) | Depends only on `pane report-agent`/`release-agent` and `sandbox connect/get` (0.9.2+) |
| **B. Thin plugin, direct OpenShell** | Static actions (`attach`, `list`), keybinding, a picker pane over `openshell sandbox list/get` (read-only calls), opens a pane that runs `hn-attach`; optional startup diagnostic. No create/delete | Good: one key, picker, auto distinct cwd | Moderate: a manifest plus a script; follows plugin v1 changes; a second place to pin | **No change in privilege** (same credential, same pod). A plugin adds code in the same trust domain. It must not call create/delete (convention, as today) | Plugin config/state dir for an optional allowlist file; on the Herdr volume | Restart recovery unchanged (resume command). A plugin pane lost to restart returns as shell and is reattached by the resume | Needs `min_herdr_version` ≥ the version tested; plugin API is "early"; install must not fetch from GitHub at runtime (HYP-3) |
| **C. Plugin plus durable lifecycle/authorization service** | An in-cluster broker (ADR-0002 Alt F, "attach-only broker") holds the gateway credential, allowlists sandboxes, may also own create/delete/reconcile. Herdr pod holds only a broker token | Same as B, plus consistent lifecycle UI | Highest: a new service to build, secure, upgrade, audit, with its own state and failure modes | **Only option that can enforce least-privilege attach** (narrows blast radius from role `user` to an allowlist) but the SSH/PTY path must still reach the sandbox; **unproven** that OpenShell 0.1.9 allows a broker to relay the interactive session without becoming a data-plane proxy | Broker DB or CRDs; backup/restore needed | New domain: broker down means no new attach; existing panes unaffected only if the PTY bypasses it (HYP-8) | Couples to OpenShell API stability (0.1.x) as well as Herdr |
| **D. Narrow upstream enhancement** | Upstream request(s), e.g. persisted plugin-pane entrypoint on restore (Boxers' proposal), a non-`PATH` resume target, or a resume-time hook. Text only here | Native, best long term | Lowest for us if accepted; unknown latency; we would carry a patch or wait | Neutral | n/a | Could replace some use of the resume command, but resume already works for us | Aligned with upstream if accepted. **Not needed for the validated path**, so no requirement uniquely needs it |
| **E. Plugin-owned lifecycle (Blaxel/Boxers model)** | Plugin creates/deletes sandboxes and holds the mapping | Best single-surface UX | High: plugin holds lifecycle logic and state | **Worst**: pod compromise already gives role `user`, but this makes create/delete the routine path, not a convention | Plugin state is a second source of truth beside the gateway | Mapping can disagree with gateway state | Contradicts proposed ADR-0002 decision 1 |
| **F. Fork or provider interface in Herdr** | Add a sandbox backend to Herdr | N/A | Highest: carry a fork of a fast-moving Rust codebase | Neutral | n/a | n/a | Breaks "immutable pinned upstream image" and the upgrade tests | **Rejected**: no requirement uniquely satisfied |

**Do-nothing control:** A is also the baseline against which B's benefit must be measured. EXP-009 can run entirely on A (its panes
are launched by the harness).

## 7. Ownership and lifecycle (PROP, extends proposed ADR-0002)

```mermaid
flowchart LR
  subgraph HP["Herdr pod (disposable client)"]
    H["Herdr server<br/>session.json, resume records"]
    P["Optional thin plugin<br/>actions, picker, keybinding"]
    A1["pane 1: hn-attach S1"]
    A2["pane 2: hn-attach S2"]
    H --- P
    P -- plugin pane open, cwd distinct --> A1
    P -- plugin pane open, cwd distinct --> A2
    A1 -- report-agent resume argv --> H
    A2 -- report-agent resume argv --> H
  end
  subgraph OS["OpenShell gateway (owner of sandboxes)"]
    G[("sandbox state,<br/>main_process_started_at_ms")]
    S1["Sandbox S1: agent main process + PVC"]
    S2["Sandbox S2: counter main process + PVC"]
    G --- S1
    G --- S2
  end
  O["Operator path or future controller<br/>create / delete / policy"] --> G
  A1 -- sandbox connect, get --> G
  A2 -- sandbox connect, get --> G
  X["Optional broker, Alt C (ADR-0002 alt F): holds gateway credential, allowlist"] -.-> G
  A1 -.-> X
```

| Concern | Owner | Source of truth | Survives Herdr restart/upgrade? |
|---|---|---|---|
| Agent process, conversation | OpenShell sandbox | Gateway state, sandbox PVC | Yes (DEM D1/D2, n=1) |
| Sandbox create/delete/stop/start | Operator path or future controller, **not** Herdr or the plugin | Gateway | Not affected |
| Pane-to-sandbox wiring | Herdr resume record `hn-attach <name> <started_ms>` | Herdr `session.json` on its state volume | Yes while the state volume survives; lost if it is lost (ADR-0002 failure-domain HYP) |
| Which sandboxes the operator may select | Optional plugin allowlist file, or broker (Alt C; ADR-0002 alt F) | File in `HERDR_PLUGIN_CONFIG_DIR` / broker | File: only if the Herdr volume survives |
| Authorization to attach | Gateway credential in the `hn-attach` child env | Gateway RBAC (role `user`: not least-privilege) | n/a |
| Display status | Herdr (static idle today) | Herdr | Reported again on reattach |

Failure domains the plugin must not widen: a plugin crash or removal must leave existing panes and resume records working; plugin
state loss must not affect reattach (the resume record is in Herdr's session, not in plugin state).

## 8. Recommendation (PROP, for owner review) and incremental MVP sequence

**No predetermined winner.** The evidence supports ordering the alternatives by how much each adds over a validated baseline:

1. **M0, keep A.** `hn-attach` remains the sole attach primitive and resume owner. EXP-009 runs on A, with two panes launched by
   the harness. A plugin is **not** on EXP-009's critical path (it would add an unvalidated launch mechanism to the thing under
   test).
2. **M1, thin plugin (Alt B), only if the owner wants the UX.** Smallest slice: one static action `attach-sandbox` and one
   keybinding; a picker pane listing sandboxes from read-only `openshell sandbox list` filtered by an owner-maintained allowlist
   file; the pane runs `hn-attach <name>` with a distinct `--cwd`; no create/delete code. Install by baking the plugin
   directory into the pinned image and `herdr plugin link`ing it at start (no GitHub fetch, no build step at runtime). Acceptance
   is an offline-first local Herdr 0.9.5 test (the `local/` harness) before any cluster use.
3. **M2, read-only diagnostics.** A `[[startup]]` hook that compares restored panes' resume records with the gateway list and
   reports mismatches (pure reporting: no repair, no create). Optional display metadata (HYP-5).
4. **M3, decide Alt C separately** and only against the least-privilege requirement: first an offline study of whether OpenShell
   0.1.9 can issue an attach-only credential or relay an interactive session (HYP-8). Alt D (upstream) only if a concrete defect in
   the validated path shows up that a plugin cannot work around.
5. **Never** (absent a new requirement and ADR): plugin-owned create/delete (E) and a Herdr fork (F).

Prerequisites: R1/M6 closure (EXP-009 E2) is independent of this study; owner review of ADR-0002; Herdr 0.9.5 remains the pinned
baseline, with 0.9.4 as the upgrade-test counterpart.

Risks: plugin v1 is labeled an "early interface"; plugin install semantics (GitHub clone and build commands) conflict with
immutable images; a plugin adds one more thing to the Herdr upgrade matrix; a plugin that launches panes could mask or break the
resume dedupe if cwd handling is wrong; sidebar status may still be misleading.

**Riskiest hypothesis and a minimal future experiment:** HYP-1 below (a pane opened by a plugin action registers the same resume
command and is restored, once, after clean and forced Herdr restart exactly as a hand-launched pane). Test offline in the `local/`
Podman harness with a stub `openshell`, at Herdr 0.9.5 and 0.9.4, reusing the existing 67-assertion suite plus a plugin-launch
variant. Nothing about it needs a cluster, credential or provider.

## 9. Open hypotheses

| ID | Hypothesis | Why it matters | Minimal test |
|---|---|---|---|
| HYP-1 | A plugin-opened pane running `hn-attach` registers and restores identically to a manually opened pane (clean stop, forced kill > 5 s, upgrade, rollback) | Core of Alt B | Local harness variant, 0.9.4 and 0.9.5 |
| HYP-2 | The `~1 s` SIGKILL registration loss seen in D0 matters more for a plugin that opens and immediately kills panes | Race in launch automation | Add a timing scenario |
| HYP-3 | A baked plugin can be `link`ed at container start, survives pod replacement, and no network or build tool is needed in the Herdr pod; the registry lives on a durable path | Immutable image rule | Inspect the harness's registry path and restart behavior |
| HYP-4 | Distinct `--cwd` per plugin-opened pane avoids resume dedupe collisions for two sandboxes | EXP-009 E-3 | Offline, with two stub sandboxes |
| HYP-5 | The static `idle` registration overrides screen-derived working/blocked state; `HERDR_AGENT` on the child or `report-metadata` would improve status without breaking resume | Status UX, and whether the sidebar misleads | `herdr agent explain` on a stub pane |
| HYP-6 | A `[[startup]]` hook runs in a headless server with no client and after a Herdr rolling upgrade | Diagnostics | Local harness |
| HYP-7 | Popups and overlays cannot hold a long-lived attach; the pane must be `split` or `tab` | Placement choice | Quick local check |
| HYP-8 | OpenShell 0.1.9 cannot restrict a gateway credential to attach-only, and a broker would have to proxy the PTY | Alt C feasibility | Offline OpenShell source review (extends E0) |
| HYP-9 | Upstream docs say resume waits for a client terminal size, while D0 Amendment 2 recorded typing without a client; which holds for two panes? Source now read (`app/agent_resume.rs:48-100,236-239`): resume is timer-driven, gated on `host_terminal_theme` or `allow_empty_theme`, staggered by `startup_per_agent_delay_ms` (default 100, `config/model.rs:279`), so concurrent `CreateSshSession` calls at restore are ~100 ms apart (instrument them). Residual: the two-pane live behaviour | EXP-009 timing | Recorded-only instrumentation in E2 (section 3.4 of the design) |
| HYP-10 | Boxers' spike predates awareness of `resume_argv`; the custom resume path could also restore Docker Sandboxes panes | Upstream value, not ours | None for us |

## 10. Proposed follow-up issues (text only; none created)

1. **Offline study: OpenShell attach-only authorization** (feeds ADR-0002 limitations and Alt C). Source-read OpenShell 0.1.9
   RBAC and `CreateSshSession` paths; report whether a narrower credential or a relay is possible; no live calls.
2. **Experiment: plugin-launch parity for `hn-attach`** (HYP-1, HYP-2, HYP-4, HYP-6, HYP-7). Offline/local Podman harness with a stub
   `openshell`, Herdr 0.9.4 and 0.9.5, a throwaway plugin kept under `experiments/`. Pass/fail against the existing suite.
3. **Study: status reporting for OpenShell-attached panes** (HYP-5). Read-only `agent explain` captures; propose a design only.
4. **Decision input: plugin delivery model** (HYP-3). Baked-and-linked versus `plugin install --ref <sha>`; effect on image
   immutability and supply chain.
5. **Upstream (owner decision, not to be filed by an agent):** if the plugin path proves worthwhile, a short written problem
   statement for a persisted plugin-pane entrypoint or documented restore behavior; only after items 1 to 2.

## 11. Implications

**For proposed ADR-0002 (changes recommended for owner review; do not edit accepted text):**
- Add a sentence under decision 3 that Herdr's resume command is a documented, source-verified Herdr feature (Herdr 0.9.2+;
  `agent_resume.rs`, `app/agent_resume.rs`) and that a **cold-restored plugin pane is a shell** (`launch_argv` is replayed only after a handoff), so a plugin cannot replace the resume
  registration.
- Add an explicit alternative "G. A Herdr plugin (thin, read-only) in front of `hn-attach`" and "H. A plugin that owns sandbox
  lifecycle (Blaxel/Boxers model)", rejected under decision 1; "I. Fork Herdr / provider interface", rejected (no such
  interface exists at 0.9.5); and "N. Narrow upstream enhancement" (local Alt D), not needed for the validated path.
- Under security limitations: a plugin runs in the Herdr pod with the same credential (no new boundary and no new isolation);
  Herdr does not sandbox plugins; plugin install runs build commands.
- Under non-goals and revisit: Herdr status for attached panes is static `idle` (P-11); consider tracking it as a known gap
  rather than a failure of the decision.
- State that ADR-0002 alt F (broker; Alt C here) is the only candidate for least-privilege attach and is orthogonal to Herdr integration.

**For EXP-009 (`docs/experiments/09-multi-sandbox.md`):**
- Keep the panes launched by the harness (Alt A); do **not** add a plugin to E1/E2. Record that the plugin question is a separate
  offline experiment (follow-up 2).
- E1 already requires distinct cwds for the two panes; cite `ReportedAgentResume::plan` (`agent_resume.rs:41`; key is source, agent, cwd and argv) as the
  source basis, say distinct cwd is belt-and-braces because argv already differs, and keep a check that the two resume records
  differ by argv and cwd and never match the other's.
- E-3 (cross-wiring) should record each pane's registered resume argv from Herdr's session state before and after each event, not
  only the process identity.
- Add a "recorded only" item: Herdr sidebar status of each pane (static `idle`), to settle HYP-5 without gating.
- Add Herdr 0.9.5 source-ref `2ecf19a9…` and `herdrdev/herdr` (not the redirected URL) to the version record.

**For #73/#74:** nothing in this study blocks the live design. The decision package should present Alt B as an optional UX step
after EXP-009, Alt C as a separate least-privilege decision, and Alts E and F as rejected.
