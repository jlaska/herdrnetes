# MVP platform design

Status: Design of record for MVP implementation; orchestrator-adopted defaults; owner decisions listed in section 5. Agent-generated; offline; grants no live authority.

Governing documents: [ADR-0002](../decisions/ADR-0002-openshell-owned-execution.md) (target architecture), [requirements](../requirements.md) (REQ-015 operator lifecycle and deletion protection, REQ-016 repository hydration and retention with push-before-delete, REQ-017 gateway operations), [architecture](../architecture.md). Tracking epic [#126](https://github.com/jlaska/herdrnetes/issues/126); Wave 0 is delivered under [#113](https://github.com/jlaska/herdrnetes/issues/113) (live-shape fixtures, stub fidelity) and the skeleton of [#121](https://github.com/jlaska/herdrnetes/issues/121) (platform CLI). Other workstream issues: #112, #114, #118-#123, #25, #26.

Inputs read: AGENTS.md, ADR-0002, architecture, requirements, roadmap, EXP-009 final report; issues #126, #119-#123, #25, #26, #112-#114, #118, #122; harness survey of `experiments/exp-008/stage-d/{image,k8s}` and `experiments/exp-009/{e1,counter-image,tests}`. Labels: DEM observed, SRC source-read, HYP, P proposal.

## 0. What the harnesses proved (the interfaces the product must talk to)

| Interface | Observed shape (DEM unless noted) | Source |
|---|---|---|
| OpenShell CLI 0.1.9 | `sandbox create --workspace W --name N --from <image@digest> [--provider P] -- <argv>`; `sandbox get -o json` (2-space-indent keys `main_process_started_at_ms`, `phase`, `exit_code`); `sandbox connect`; `sandbox list`; `sandbox delete`; `provider list`, `profile list` (header row when non-empty, `No profiles found.` when empty; FIND-114); `gateway login` (OIDC client credentials) | exp-008 stage-d `image/hn-attach`; exp-009 `e1/lib-e1.sh` |
| Gateway limits | sandbox name max **19** chars (FIND-107); CLI silently falls back to workspace `default` unless `--workspace` is passed (hn-attach passes it on every call) | lib-e1.sh:131-146; hn-attach `ws_select` |
| `hn-attach S [start-ms]` | registers `herdr pane report-agent ... -- hn-attach S BASE` (Herdr resume interface), retries 120 s, exit 10/11/12/13 contract, credential allowlist file, tmpfs state, ssh shim | `stage-d/image/hn-attach` (283 lines of POSIX sh) |
| hn-attach name rule | `exp008d-[a-z0-9-]{1,40}` hard-coded, workspace `exp008d` hard-coded (FIND-109) | hn-attach lines ~38-45, `HN_WS` |
| Herdr `session.json` | default workspace 0 plus named workspaces; registrations are not in `.workspaces[0]` (FIND-111) | `exp-009/tests/e1/fixtures/session-shape-1210-1920.json` |
| Herdr image | Debian trixie-slim by digest, apt snapshot pin, Herdr + OpenShell by sha256, tini, uid 1000, `env -i` entrypoint, no python3/git/node | `stage-d/image/{Containerfile,entrypoint.sh,config.toml}` |
| Herdr StatefulSet | 1 replica, home PVC, tmpfs `/run/hn-attach`, read-only credential Secret file, default-deny NetworkPolicy + IdP allow, `automountServiceAccountToken: false` | `stage-d/k8s/*.tmpl` (templated by `RUN`) |
| Agent launcher/provider | C4 launcher: fresh/resume/refuse modes, `claude --resume`; placeholder key only; provider profile `claude-code-*` (one credential env var, one endpoint, one binary, `x-api-key`) | `stage-c4/task/launch.sh`, `stage-c/task/profile-*.yaml` |
| Native remote | `herdr --remote T` = `ssh -T T "exec herdr remote-client-bridge"` + local client; no switch to disable install/stop/update (FIND-023/026); socket perms are the only access control (FIND-025); bridge starts a server if none listens (FIND-027) | issue #25 |

**Must NOT be carried over:** workspace `exp008d`, `exp008d-`/`e9-` name prefixes, `RUN` ids and `${RUN}` namespaces, `E1_*` approval/verdict/STOP machinery (write-once evidence, carry chains,
scan verdict files), `D2_PROVIDER` run-bound provider names, per-run Secret provisioning by owner scripts, `herdrnetes.io/disposable` labels and `whenDeleted: Delete` PVC policy, counter-image
only validators, templates rendered by `render.sh` from `RUN`. **Carry over by re-implementation (copy-then-rework, with a provenance comment naming the source file and commit):**
the hn-attach state machine, credential allowlist and exit codes, the Containerfile pin discipline, the NetworkPolicy shape, the C4 launcher modes, the provider profile shape, parser logic for the
live-shape fixtures.

## 1. Repository layout (product code outside `experiments/`)

```text
platform/
  cli/                      # `hn` operator CLI (Python, uv project)  [workstream E; sub-packages for G, H]
    pyproject.toml uv.lock
    src/hn/{main,config,runner,openshell,herdrctl,naming,lifecycle,status,sweep}.py
    src/hn/repo/            # G: hydrate, credential delivery, push-safety probe client
    tests/                  # unit + fixture-replay tests
  attach/hn-attach          # POSIX sh pane wrapper, generalized (E, with its own tests/)
  sandbox-scripts/          # POSIX sh + git only, run INSIDE sandboxes (G): hn-probe, hn-hydrate
  images/
    herdr/{Containerfile,entrypoint.sh,config.toml,...}   # D
    agent/{Containerfile,hn-launch,settings.json,...}     # C
  profiles/                 # OpenShell provider profiles (C: inference; G: git host)
  contract/                 # shared specs: names.tsv, exit-codes.md, probe-schema.json, status-schema.json, cred-file.md (owned by A, edited by PR with both consumers' sign-off)
deploy/
  base/                     # kustomize: namespace, StatefulSet, Service, NetworkPolicies, PVC, ConfigMap   [D]
  overlays/prod/            # image digests (kustomize `images:` with digest), sealed-secret refs          [D]
  components/remote-access/ # optional kustomize component                                              [F]
  argocd/                   # Application manifests (AppProject, Application)                           [D]
  ci-proposed/              # workflow files the agent token cannot install (no `workflow` scope); owner installs [D, others append]
tests/
  fixtures/                 # sanitized live-shape fixtures + provenance index                           [A]
  stubs/                    # shared openshell/kubectl/herdr/git stubs driven by fixtures               [A]
  smoke/                    # #122 smoke suite (offline fixture mode + live mode)                        [H]
  policy/                   # manifest/NetworkPolicy/digest-pin offline tests                           [D]
tools/                      # publication scan, digest-pin lint, experiment-coupling lint              [A]
docs/runbooks/              # credential rotation, upgrade, rollback, delete-override, gateway ops     [per workstream]
experiments/                # frozen
```

**Keeping experiments frozen (P).** (1) CI/test lint in `tools/`: nothing under `platform/`, `deploy/`, `tests/` may reference `experiments/` paths or match `exp00[0-9]|exp008d|E1_|RUN\b` (allowlist for
provenance comments only). (2) Experiment dirs get no further edits except evidence correction by owner decision; harness-fixture capture is by copy into `tests/fixtures/` with a
`PROVENANCE.md` row per file (source RUN, sanitization applied). (3) Product tests never execute an experiment script. (4) `docs/experiments/` index gets one pointer line "superseded for product use by platform/".

## 2. Language and tooling for the CLI

| Option | For | Against |
|---|---|---|
| POSIX sh | proven in hn-attach; zero deps; ships anywhere | `hn` needs JSON (`sandbox get`, `session.json`, probe output), argument validation, state tables, exit-code matrices; sh JSON parsing via `sed` is exactly the stub-fidelity risk of FIND-111/114; hard to unit-test |
| Go | single static binary; strong types | new toolchain/CI/supply chain; no existing harness assets; slower fixture iteration; the product has no performance need; not what the owner's environment mandates |
| Python 3.12+ via uv, stdlib only (argparse, subprocess, json, tomllib, dataclasses) | JSON native; fixtures replay trivially (`Runner` returns recorded stdout/rc); owner mandates uv; existing harness already uses Python for metrics; pytest in dev group only | needs a Python on the operator workstation (fine: uv) |

**Recommendation (P): Python via uv, stdlib at runtime, pytest/ruff/mypy as dev dependencies; keep two POSIX-sh components where Python cannot go:** `hn-attach` (runs in the Herdr pane, image has no
python3 and must stay minimal, behaviour already DEM) and `sandbox-scripts/hn-probe`/`hn-hydrate` (run in sandboxes that only guarantee git and sh). `hn` runs on the **operator workstation**
(operator OIDC identity); it is not shipped in the Herdr image (Herdr never creates/deletes sandboxes, ADR-0002 d1). Distribution: `uv tool install ./platform/cli` or a pinned `uvx --from git+...@<sha>`;
no PyPI publication in the MVP. Testability design: every external call goes through one `Runner` (argv list in, `(rc, stdout, stderr)` out) so tests inject fixture-backed runners and assert the **exact
argv list** and the **count of mutating calls** (#118 requires zero for dry-run). Parsers (`sandbox get/list`, `profile list`, `session.json`, probe output) each have a fixture test plus a
negative-control test with a deliberately wrong stub that must be rejected (#113).

## 3. CLI command surface (`hn`)

**Config** `~/.config/herdrnetes/config.toml` (override `--config`/`HN_CONFIG`); no secrets in it:
```toml
[gateway]   name = "..."; workspace = "..."          # workspace must not be `default`; passed as --workspace on every call
[naming]    prefix = "hn"                             # see 3.1
[herdr]     access = "remote|kubectl"; target = "..."; namespace = "..."; pod = "herdr-0"   # how to reach Herdr's CLI for pane registration
[images]    agent = "registry/path@sha256:..."        # digest-only; tags refused
[providers] inference = "<provider name>"             # provisioned by the owner; hn only binds, never creates secrets
[repos.<alias>] url = "https://github.com/owner/repo"; default_branch = "main"; credential = "<provider profile id>"
[create]    allowed_flags = ["--workspace","--name","--from","--provider"]   # anything else refused unless added here (#121 negative test)
[delete]    scan_roots = ["/sandbox"]; probe_timeout_s = 60
[identity]  operator_principal = "..."                # expected principal; hn refuses mutating verbs under any other (3.4)
```
**Identity.** Mutating verbs run as the human operator's OIDC session. They refuse to run if the active principal equals the Herdr client principal (`herdr_principal`, config) or cannot
be determined (fail closed). Herdr's role-`user` identity is accepted residual risk (DoD; REQ-014 Future) and `hn` documents it rather than claiming enforcement.

### 3.1 Sandbox naming (P)
Gateway limit 19 (FIND-107); `hn-attach` rule is generalized to `^<prefix>-[a-z0-9-]{1,<19-len(prefix)-1>}$` read from config/`contract/names.tsv`. Scheme: **`hn-<slug>-<id>`**, slug =
alias lowercased, `[a-z0-9]` only, truncated to 8; id = 5 chars from `[a-z0-9]` (random, retried against `sandbox list` on collision) -> max 3+8+1+5 = 17 chars (2 spare). The name carries no run id;
role/repo metadata lives in Herdr workspace/pane titles and in a labels file in the sandbox, not in the name. `contract/names.tsv` is the single list of valid/invalid names; hn (Python) passes it now, and the hn-attach (sh) consumer is pending workstream E.

### 3.2 Commands and mapping
| Command | Behaviour | OpenShell/K8s/Herdr calls |
|---|---|---|
| `hn create <repo-alias> [--branch B] [--name-hint H]` | validate config/allowlist; pick name; `sandbox create --workspace W --name N --from <agent@digest> --provider <inference> [--provider <git-cred>] -- hn-launch`; wait phase Ready (bounded); run `hn-hydrate` via exec (repo clone, writes ready marker, 3.5); read `main_process_started_at_ms`; open Herdr pane `hn-attach N <ms>` (dedupe: one pane per sandbox name; one Herdr workspace per repo alias) | `openshell sandbox create/get/exec`, `provider` bind; `herdr workspace/pane` via config `herdr.access` |
| `hn list [--json]` | join `sandbox list` with Herdr registrations (parsed from `session.json` across **all** workspaces) | `sandbox list -o json`, herdr state read |
| `hn attach <name>` | (re)open a pane running `hn-attach N <ms>` if none registered; refuse if the sandbox identity differs from registration (exit 11 semantics) | `sandbox get`, herdr pane ops |
| `hn delete <name> [--discard-unpushed-work --confirm <name>]` | identity guard, protection probe (3.3), then `sandbox delete`, delete per-sandbox git provider, release Herdr pane | `sandbox exec` (probe), `sandbox delete`, `provider delete`, herdr pane close |
| `hn status [--json]` | #114: per sandbox phase, registration, `reattach=auto`, lease/input-ready, cross-wire check, last hn-attach rc (13 `auth_failed` surfaced), dirty/unpushed summary; exit 0 only if all healthy | gateway reads + herdr state |
| `hn sweep --dry-run` (no non-dry-run in MVP except `--delete <name>` which is `hn delete`) | list gateway sandboxes/PVC-bearing objects/providers carrying the platform prefix, flag orphans (no registration, or registration without sandbox); never mutates (test asserts 0 mutating `Runner` calls) | read-only calls only |
| `hn repo hydrate <name>` / `hn repo status <name>` | idempotent re-hydration (e.g. after resume) and the 3.3 probe as a read-only report | `sandbox exec` |
Exit codes (contract/exit-codes.md): 0 ok; 2 usage/config; 3 identity/guard refusal; 4 deletion protection refused (work at risk); 5 unknown state (fail closed); 6 gateway/auth failure; 7 partial failure (cleanup list printed); 13 passthrough only for hn-attach.

### 3.3 Deletion-protection algorithm (P; fails closed)
Provenance of the rules: refusing on dirty tree, untracked files, unpushed commits and unknown state, and the `--discard-unpushed-work` override, are owner-specified (REQ-015); stash and in-progress merge/rebase refusal and the `--confirm <name>` requirement are orchestrator defaults. Untracked files count as at risk (the probe reports `untracked`; any non-zero value refuses). A detached HEAD's unique commits count as unpushed.

Probe `hn-probe` (POSIX sh + git, in the agent image, run by `sandbox exec`, read-only; every git command runs as `git -c core.fsmonitor=false -c core.hooksPath=/dev/null --no-optional-locks ...` because the repositories are agent-controlled and their configuration must not run code. Accepted residual: repo-configured clean filters (`filter.*.clean` + .gitattributes) can still run during `git status`; git has no global disable, and the probe is an unprivileged, no-credential process inside the sandbox. The classifier treats `git status` as read-only only with both `-c core.fsmonitor=false` and `--no-optional-locks`, and `hn-probe` as read-only only with the flags `--scan-root`, `--state-dir`, `--max-depth`, `--verify-remote`, `--remote-timeout`; emits one JSON document matching `contract/probe-schema.json`, `schema_version` first):
1. Discover repos: `find <scan_roots> -maxdepth 4 -name .git` (dir or file for worktrees), plus the hydrated repo recorded in `/sandbox/.hn/repos`. Missing recorded repo path = `unknown`.
2. Per repo: `git status --porcelain=v2 --branch --untracked-files=all` (dirty = any staged/unstaged/untracked line; ignored files excluded, listed by count only); `git stash list` (non-empty = at risk); in-progress merge/rebase/cherry-pick markers (at risk).
3. Unpushed: `git for-each-ref refs/heads` and `git rev-list --count --branches --not --remotes` per branch; any commit not reachable from a remote-tracking ref = unpushed; branches with no upstream and non-trivial commits = unpushed. Optionally (when the git credential works) `git ls-remote --heads` to confirm the remote has the sha; otherwise record `remote_verified=false` (the local tracking refs only prove what the last fetch/push saw) and treat **never-pushed or no-remote** repos as unpushed.
4. Non-repo data under scan roots beyond an allowlist (caches, agent transcripts excluded by name) is reported as `unmanaged_files` but does not block (warn).
Decision (Python, pure function over the parsed JSON): `clean` only if every repo is clean, pushed, no stash/in-progress op, and the probe finished with `complete=true`. **Any of the following is "unknown" and refuses (rc 5) exactly like at-risk (rc 4):** sandbox phase not Ready/exec unreachable, probe timeout, non-zero or unparseable output, `schema_version` mismatch, git missing, zero repos found when `/sandbox/.hn/repos` lists one, any repo with `error`. Only `--discard-unpushed-work --confirm <exact name>` overrides; it prints what will be lost (per-repo summary), appends a local audit line (timestamp, name, probe verdict, hash of probe JSON; no repo contents), and still runs the identity guard. A sandbox in `Error` (workload lost, FIND-090) cannot be probed: refused with the override hint, because the work may be on the PVC and is operator-recoverable only; message states this.
Offline tests: dirty tree, untracked-only, unpushed commit, stash, detached HEAD, no remote, probe truncated, git missing, phase Error, wrong name confirm, override accepted, override without confirm refused; each against probe-output fixtures plus a real-git-repo test (tmp repos built with `git` in the test, so probe logic is tested against genuine git, not a stub).

### 3.4 Create-form guard
`hn` builds the create argv itself from config; user input never becomes a raw flag. `--driver-config*`, `--upload`, `--policy`, `--expose`, `--forward`, `--editor` are refused unless config allows (#121, #112 out of scope: `allow_driver_config`).

### 3.5 Agent launch and hydration contract
Agent image's `hn-launch` (adapted from C4 launcher: modes fresh/resume/refuse) is the sandbox main process. In `fresh` mode it waits (bounded, e.g. 120 s, then exits nonzero) for the ready marker
`/sandbox/.hn/ready` that `hn-hydrate` writes after cloning to `/sandbox/work/<alias>`, then execs the agent with that cwd. In `resume` mode it needs no marker. This lets the main process exist at create
(gateway semantics) while the repo credential is delivered afterwards.

## 4. Workstreams: boundaries, interfaces, offline vs live

Common rule: each workstream owns disjoint paths (below); shared files (`contract/`, `tests/fixtures/`) change only by PR that names every consumer. Offline = buildable/testable now; Live = needs
explicit owner authorization (nothing here grants it). The roadmap's "Depends on" for #121/#123/#118/#114/#122 gate the **live** criteria; offline implementation can start against contracts (see 6).

### A. Repo hygiene and fixtures (#113, #38; R0)
- **Owns:** `tests/fixtures/`, `tests/stubs/`, `tools/`, `platform/contract/` (specs, names.tsv), PR template line, `AGENTS.md` checklist line (owner-visible doc edit).
- **Outputs:** sanitized fixtures from private evidence read privately (name limit message, `hn-attach` name rule, `session.json` default+named workspace, `profile list` header vs empty, `logs` timing with a one-read miss, `sandbox list` columns, `sandbox get -o json`, pane ids); provenance index; stub binaries that **replay fixtures** and refuse unknown argv; publication scanner (0 findings); experiment-coupling lint; digest-pin lint; negative-control (wrong stub rejected).
- **Contracts:** stubs take `HN_STUB_FIXTURES` dir and log every invocation to `HN_STUB_LOG` (argv per line, `MUTATING=1` marker) -> the zero-mutation assertions in E/H use it. Fixture file names are an API: `openshell/<verb>.<scenario>.{out,err,rc}`.
- **Offline:** all. **Live:** none (no new captures). **Depends:** none. First to land.

### B. Credential lifecycle (#119)
- **Owns:** `docs/runbooks/credential-rotation.md`, `platform/attach/credcheck` (expiry-check script; a thin sh/py tool), `deploy/base/sealed-secrets/README.md` + SealedSecret *templates without values*, `tests/policy/cred_*`.
- **Contract with E (hn-attach):** credential file is `KEY=VALUE`, allowlist `OPENSHELL_OIDC_CLIENT_SECRET OPENSHELL_GATEWAY OPENSHELL_WORKSPACE OPENSHELL_SYSTEM_GATEWAY_DIR` (+ optional `HN_ATTACH_MTLS_DIR`), values unquoted; expiry recorded in a **non-secret** companion `credential-meta` (issued, expires, rotation owner) kept in Git (public repo: dates only, no identifiers). Exit 13 means `auth_failed`, no silent retry. With D: Secret mounted read-only at `/var/run/hn-attach/credential/env`.
- **Offline:** runbook, expiry-check with lead time >= 7 d (or half-life for credentials < 14 d), negative test for rc 13 (stub `gateway login` failing) in E's hn-attach suite using A's stubs. **Live:** rotation rehearsal on a disposable credential (owner). **Depends:** none (A's stubs for the negative test).

### C. Agent image and provider profile (#120, folds #10 #17 #23 #27)
- **Owns:** `platform/images/agent/`, `platform/profiles/inference-*.yaml`, `docs/runbooks/agent-image.md`, `deploy/ci-proposed/agent-image.yml`, `tests/policy/agent_image_*`.
- **Outputs:** Containerfile (digest-pinned base, apt snapshot, exact Claude Code/Codex versions with sha256), settings seed (permission mode decision, plugin-catalogue fetch off, telemetry off), `hn-launch`, `hn-probe` and `hn-hydrate` **installed from G's `platform/sandbox-scripts/`** (C copies them at build; G owns content), `/tmp` sticky bit, transcript retention notes (#27), manifest file listing versions/sha256; validator script; provider profile (one credential, one endpoint, `x-api-key`, binaries path).
- **Contracts:** image must contain `git`, `sh`, `hn-launch`, `hn-probe`, `hn-hydrate`, uid/gid fixed, `/sandbox` writable; label `io.herdrnetes.*.version`; **digest lock** `deploy/images.lock.yaml` (D owns file, C/D PR the digests after the owner publishes).
- **Offline:** build recipe, validator, `hn-launch` mode tests (fresh/resume/refuse with a fake agent), profile lint against the pinned profile schema (SRC). **Live:** (live) resume-after-pod-restart measurement, Codex resume check. Image publication = owner. **Depends:** G for the two scripts' final content (stub interface first).

### D. GitOps deployment (#123; also owns Herdr image)
- **Owns:** `deploy/base`, `deploy/overlays`, `deploy/argocd`, `deploy/images.lock.yaml`, `platform/images/herdr/`, `tests/policy/`, `deploy/ci-proposed/` (digest-pin check, manifest tests).
- **Outputs:** Herdr image (re-derived from stage-d Containerfile without `exp008d` strings; includes generalized `hn-attach` from E at build; Herdr config pins `resume_agents_on_restore = true`); StatefulSet (1 replica, home PVC with **Retain** policy, tmpfs state, read-only credential Secret mount, no SA token, security context as in stage-d); default-deny NetworkPolicy allowing only gateway Service and IdP; Argo CD Application (auto-sync off or manual until owner decides); kustomize with `images:` digest pins.
- **Contracts:** extension point for F: `deploy/components/remote-access/` is a kustomize component adding a sidecar/Service; D's base exposes `herdr-run` emptyDir for the socket if F needs a shared socket (decided jointly before F implements). Namespace/gateway endpoint are overlay variables, not template env.
- **Offline:** manifests + policy tests (offline YAML assertions: no tag, no `latest`, egress set equals {gateway, IdP}, automount false, PVC retention), `kubectl kustomize` render check, CI proposal. **Live:** Argo sync, drift check, egress negative test. **Depends:** B (secret shape), C (agent digest not needed by Herdr itself), E (hn-attach script version).

### E. Platform CLI and hn-attach (#121, #118)
- **Owns:** `platform/cli/` (except `src/hn/repo/`, `src/hn/status.py` and `smoke` owned by H/G, merged by file ownership below), `platform/attach/hn-attach` and its tests, `docs/runbooks/cli.md`.
- **Order inside E:** (1) `runner.py`, `naming.py`, `config.py`, `openshell.py` parsers and `lifecycle.py` skeleton, with `contract/` specs agreed with A; (2) hn-attach generalization (name rule from `names.tsv`, workspace from validated credential file, no `exp008d`; keep all exit codes and tests ported from `stage-d/tests/hn-attach`); (3) create/list/attach/delete/sweep.
- **Contracts:** imports `hn.repo.hydrate(ctx, name, alias)` and `hn.repo.probe(ctx, name) -> ProbeResult` (G implements; E codes against the interface and a fake); `hn.status.collect(ctx)` (H); `Runner` is the only subprocess seam (every module takes it as a parameter).
- **Offline:** everything; tests use A's stubs/fixtures, positive and negative (#121, #118 criteria). **Live:** happy path in a disposable namespace, Herdr restart, reattach. **Depends:** A (fixtures), contracts with G/H; live also C, D.

### F. Native remote access (#25; R3)
- **Owns:** `docs/research/remote-access-options.md` (or `docs/experiments`-style evaluation doc), later `deploy/components/remote-access/`, `platform/images/herdr/remote/` (shim only, via D), `tests/policy/remote_*`.
- **Stage 1 offline (the only authorized-now work):** pinned-source resolution of FIND-026 (can `--remote` be prevented from install/stop/update; is a remote-side `herdr` shim on `PATH` that only forwards `remote-client-bridge` sufficient), options table per the issue (Tailscale SSH on a sidecar/operator-managed proxy, independent SSH gateway, sshd sidecar, TCP/SSH ingress): host and command path, how it reaches `herdr-client.sock`, host-key/user auth, persisted SSH state, GitOps change, attack surface, restart/upgrade impact. Recommendation, kustomize component draft and policy tests; a **bridge-while-server-down guard** (FIND-027) as a wrapper.
- **Contract with E:** `herdr.access = "remote"` makes `hn` run pane operations over the same private path (`ssh <target> herdr ...`), with `kubectl exec` as the documented fallback; the SSH identity is user-level, not Kubernetes credentials. **Live:** all of it (needs ownership of Tailscale/ingress/SSH identities and StatefulSet change). **Depends:** D (a StatefulSet to extend).

### G. Repository hydration and scoped Git credentials (#112, #26, folds #31/#34; REQ-016)
- **Owns:** `platform/sandbox-scripts/{hn-hydrate,hn-probe}`, `platform/cli/src/hn/repo/`, `platform/profiles/git-*.yaml`, `docs/runbooks/repo-and-git-credentials.md`, `docs/design/git-credential-delivery.md` (decision record, text only), `tests/repo/` (real-git tmp repo tests).
- **Outputs:** hydrate (shallow-safe `git clone` into `/sandbox/work/<alias>`, branch checkout, git identity config with a noreply address from config (never owner address; agent commits unsigned per AGENTS.md policy), ready marker, idempotent re-run), probe (3.3), `hn repo` subcommands, delivery design.
- **Git credential delivery options (P, decision in section 5):** (a) **per-sandbox OpenShell provider** holding a single-repo fine-grained token, with a git-host profile (endpoint github.com:443, `git` binary) so the real value never enters the sandbox (needs a live spike: does the proxy substitute for git's Basic/`http.extraheader` forms? HYP, #26); (b) token injected as env/credential helper in the sandbox (value readable by the agent: weakest; only as an explicit operator opt-in, never an automatic fallback, MVP-D3 owner 2026-12-12); (c) GitHub App issuer (EXP-004) minting 1 h repo-scoped tokens, `hn` refreshing the provider. MVP default: (a) with a long-lived single-repo token (expiry recorded per #102), with (c) the follow-up. Provider is to be created (planned, #26 / #143, not implemented; `hn delete` already removes `<sandbox>-g`) and deleted by `hn` (per-sandbox, named `<sandbox>-g` within provider name limits to be verified by fixture), token supplied by the operator at create via stdin/prompt, never argv.
- **Offline:** hydrate/probe scripts, tests against real git, delivery decision doc, profile lint. **Live:** credential spike (egress, substitution, push, revocation), end-to-end hydrate->commit->push->fresh-sandbox recovery. **Depends:** none to start; E calls its interface; C installs its scripts.

### H. Observability, smoke, rollback (#114, #122, #110, #16)
- **Owns:** `platform/cli/src/hn/status.py`, `tests/smoke/`, `docs/runbooks/{smoke,upgrade,rollback}.md`, `contract/status-schema.json`.
- **Outputs:** status collector and exit-code table (0 healthy; non-zero on missing registration or cross-wired pane with a named row; rc 13 surfaced); smoke suite (create two sandboxes, restart Herdr, reattach, no cross-wiring, input usable, egress denied, audit counts by principal; per-sandbox pass/fail; image-upgrade reattach check) in **fixture mode** (A's stubs, runs in CI) and **live mode** (same steps, real `hn`); document "what it proves versus EXP-009"; per-image-bump checklist; rollback procedure with sandboxes attached (result recorded, owner disposition).
- **Contract:** consumes only `hn` public CLI + `--json` (status schema), plus A's stubs; no direct OpenShell calls except in the audit-count step behind the same `Runner`. **Offline:** fixture mode, status tests, runbooks. **Live:** smoke run after first deployment; upgrade/rollback; audit counts. **Depends:** A, E (CLI surface); live also D.

### Cross-workstream matrix (who calls whom)
`E -> G (hydrate, probe)`, `E -> H (status)`, `C <- G (script content)`, `D <- E (hn-attach file)`, `D <- B (secret shape)`, `F -> D/E (component, access mode)`, `H -> E/A`, `A -> all (fixtures, lint)`.

## 5. Decisions

Orchestrator defaults (2026-12-12) are adopted for implementation; each is reversible and the owner may override. Items marked **owner decision** remain open.

| # | Decision | Status |
|---|---|---|
| 1 | `hn` runs on the operator workstation; Herdr-side operations via the #25 private SSH path once built, `kubectl exec` fallback until then (operator-only). In-pod `hn` rejected (puts create/delete authority next to Herdr, contrary to ADR-0002 decision 1). | orchestrator default 2026-12-12, reversible, owner may override |
| 2 | Python via uv for `hn` (stdlib at runtime); POSIX sh retained for `hn-attach` and in-sandbox scripts. | orchestrator default 2026-12-12, reversible, owner may override |
| 3 | Name prefix `hn`; scheme `hn-<slug8>-<id5>`. Gateway workspace and Kubernetes namespace are configuration or overlay values with **no default baked into code**; examples use the placeholder `herdrnetes`. Never `exp008d`, never `default`. | orchestrator default 2026-12-12, reversible, owner may override |
| 4 | Retention path: per-sandbox PVC plus Git push plus push-before-delete (Option A, ADR-0002 decision 5); no `allow_driver_config` in the MVP (#112). | orchestrator default 2026-12-12, reversible, owner may override |
| 5 | Git credential mechanism: default (a), a per-sandbox provider holding a single-repo fine-grained token with an expiry recorded per #102. Pending one owner-authorized live spike proving proxy substitution for git; fallback is credential-helper delivery with the exposure documented, as an explicit operator opt-in only: no automatic fallback to agent-readable raw credentials (MVP-D3, owner 2026-12-12). Provider creation is not implemented (#26 / #143). Alternatives: GitHub App issuer (EXP-004), agent-readable env token. | **owner decision** (default (a) pending a live spike) |
| 6 | Delete override. **Owner-specified (REQ-015):** deletion is refused for uncommitted changes, untracked files, unpushed commits and undeterminable state (fail closed), and discarding requires the explicit `--discard-unpushed-work` flag. **Orchestrator defaults (for owner confirmation):** stashes and in-progress merge/rebase also refuse; the override additionally needs `--confirm <exact name>`; unknown or unprobeable state is refused unless the same override; a local audit line is sufficient. | owner-specified core; orchestrator default 2026-12-12 for the rest, reversible, owner may override |
| 7 | Remote access transport (#25): **decided (owner, 2026-12-12, MVP-D1, #140):** an sshd sidecar in the Herdr pod (optional `deploy/components/remote-access/` component; the base carries no transport), exposed by a Service on the cluster's existing private load-balancer pool; clients are LAN-only and the owner states the pool is private (owner-stated, not verified from this repository); no Tailscale or overlay dependency. Record: [mvp-d1-remote-transport.md](mvp-d1-remote-transport.md). History: this row earlier read "evaluate Tailscale SSH to a sidecar first with a `herdr` PATH shim" (an agent proposal pending the owner decision, superseded). The sidecar verb allow-list is owned by ADR-0003's design (MVP-D2 option B). Live work is #25 and needs separate owner authorization. | **owner decision** recorded 2026-12-12 |
| 8 | Herdr identity stays role `user` and node-wide `ptrace_scope=1` stays for the MVP. | already in the Definition of MVP done; **owner confirms** |
| 9 | Workflow files from `deploy/ci-proposed/` and image publication are installed and performed by the owner (the agent token has no `workflow` scope); Argo sync is manual for the first deployment. | **owner decision** |
| 10 | Agent git identity for sandbox commits: the existing GitHub noreply identity, unsigned, commits marked agent-generated in trailers; a dedicated agent identity is planned. | orchestrator default 2026-12-12, reversible, owner may override |
| 11 | Dependency relaxation: the roadmap's "Depends on" for #121, #123, #118, #114, #122 gate **live** acceptance only; offline implementation proceeds against `platform/contract/` and fakes. | orchestrator default 2026-12-12, reversible, owner may override |

## 6. Sequencing (maximize parallel offline work)

**Wave 0 (serial, short; 1 agent):** A lands `contract/` skeletons (names.tsv, exit codes, probe and status JSON schemas, cred-file spec), `tests/stubs` replay mechanism, the coupling lint, and the first fixtures (name limit, `sandbox get/list`, `profile list` both forms, `session.json`). E lands `Runner` + `naming` + `config` skeleton and the `ProbeResult`/`hydrate` interfaces with fakes. This unblocks every stream; budget it as the only critical serial step.

**Wave 1 (parallel, disjoint paths, all offline):**
- A: remaining fixtures, negative control, publication scan, PR checklist.
- B: rotation runbook, expiry check, rc-13 test.
- C: agent Containerfile, `hn-launch` mode tests, validator, profile, settings seed.
- D: Herdr image (generalized), base manifests, NetworkPolicy, kustomize, digest-pin lint and policy tests, Argo manifests.
- E: hn-attach generalization with ported tests; `create/list/attach/delete/sweep` against fixtures.
- F: option evaluation and FIND-026 source resolution (research doc only).
- G: `hn-probe`/`hn-hydrate` with real-git tests; delivery decision doc; `hn repo`.
- H: status collector and schema, smoke suite in fixture mode, runbooks.

**Wave 2 (integration, offline):** wire G into E's delete/create; wire C's image to include G's scripts; D picks up E's final hn-attach; fixture-mode smoke runs end-to-end in CI; independent review per `evidence-closeout`; sanitized-publication scan; owner reviews and squash-merges. F's component draft after D's base merges.

**Wave 3 (owner-gated live; nothing starts without authorization):** publish images (owner) -> deploy via Argo to a non-experiment namespace (#123 live) -> credential rotation rehearsal (#119) -> `hn` happy path in a disposable namespace (#121) -> git credential spike and end-to-end Git workflow with fresh-sandbox recovery (#26/#112) -> smoke suite and image-upgrade reattach (#122) -> remote access stage (#25) -> rollback result (#110). Each step needs its own authorization record; record credential expiry before each (#102 rule: none within 24 h of expiry).

**Conflict controls:** one agent per workstream; branch per workstream `agent/mvp-<letter>-<topic>`; shared-file edits (`contract/`, fixtures, `deploy/images.lock.yaml`) are single-owner (A, A, D) and others propose via PR comment or a small PR targeting A/D's paths; CI lint fails if a PR touches paths outside its workstream's owned list (optional `tools/ownership.toml`).
