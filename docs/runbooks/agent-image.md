# Agent sandbox image and inference profile (runbook)

Agent-generated, offline. Issue [#120](https://github.com/jlaska/herdrnetes/issues/120) (carries the scope of closed #10, #17, #23, #27). Design of record: [mvp-platform.md](../design/mvp-platform.md) sections 3.5 and 4 C. Nothing here authorizes a live step; steps marked **(live; needs owner authorization)** are procedures only.

Files: `platform/images/agent/` (`Containerfile`, `versions.env`, `hn-launch`, `hn-git-credential`, `gitconfig`, `claude-managed-settings.json`, `claude-settings-seed.json`, `validate.py`), `platform/profiles/inference-claude.yaml`, `deploy/ci-proposed/agent-image.yml` (inactive; the owner installs it), `tests/policy/test_agent_image_*.py`.

## 1. What the image contains

Debian trixie-slim by digest, apt from one `snapshot.debian.org` timestamp, `git` and `ca-certificates` only (`awk`, `od`, `find`, `sort`, `sh` come from the base and are asserted at build time because `hn-probe` needs them), Claude Code (exact version, sha256-verified), the fixed user `sandbox` (uid/gid 1000, home `/sandbox`), `hn-launch`, `hn-git-credential`, and `hn-probe` / `hn-hydrate` copied from `platform/sandbox-scripts/` (owned by workstream G; this image never edits them). No `ENTRYPOINT` or `CMD`: the sandbox create command is `hn-launch`. Labels `io.herdrnetes.{agent-image,claude-code,codex,apt-snapshot}.version`. Manifest inside the image: `/usr/share/hn/agent-manifest.txt`.

**Placeholders (honest status).** Two values cannot be known offline and are explicit placeholders: the base digest (all zeros, accepted by `tools/digest_pin_lint.py`, refused by `validate.py --strict`) and `APT_SNAPSHOT` (`00000000T000000Z`; the build step refuses it). The Claude Code sha256 (version 2.1.323, linux-x64) is traced to committed earlier evidence (section 7), **not freshly measured here**; re-verify it on every bump. **Codex is not installed in this revision**: no exact version, URL and sha256 are known offline; a non-empty `CODEX_VERSION` fails the build until an install step with a verified sha256 exists (owner decision, section 6).

## 2. Decisions and traces

| Decision | Where | Trace |
| --- | --- | --- |
| Permission mode `default` (ask), bypass mode disabled, in **managed settings** (`/etc/claude-code/managed-settings.json`, image layer, not writable by the sandbox user, so not silently changed on the home volume) | `claude-managed-settings.json` | #23 / FIND-038: auto mode meant no approvals reached clients. Approvals now appear in the attached Herdr pane. The owner may choose differently; changing it is a PR to this file, never a per-launch flag. |
| `/tmp` mode `1777` (sticky) set at build and asserted | `Containerfile` | #23: `/tmp` was 2777 without sticky, Claude disabled cross-session messaging. A tmpfs/emptyDir mounted over `/tmp` replaces the image directory: the pod spec (workstream D) must request mode 1777 (surfaced to D). |
| Plugin catalogue fetch off: `strictKnownMarketplaces: []`, `DISABLE_AUTOUPDATER`, `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` | managed settings, `hn-launch` env | #17 / FIND-022 (runtime-cloned 19 MB catalogue). **HYP, not met:** `strictKnownMarketplaces` and the managed-settings path `/etc/claude-code/managed-settings.json` are taken from the agent's documented settings and were **not exercised against the pinned binary offline**; verification is a live check (section 5). Egress backstop: the provider profile allows only `api.anthropic.com:443`; the pod egress policy is #123. |
| Telemetry and error reporting off | managed settings env, `hn-launch`, profile (telemetry hosts dropped) | #17, Stage C profile review |
| Egress expectation | profile | Agent traffic: `api.anthropic.com:443` via the provider. Git remote: `github.com:443` (per-sandbox provider, workstream G). Nothing else (no catalogue, no telemetry, no package registry). |
| Transcript retention: `cleanupPeriodDays: 30` | managed settings + seed | #27. Transcripts live in `/sandbox/.claude/projects/*.jsonl` on the sandbox volume. Retention applies per sandbox; backups of the volume keep what they captured. |
| Deny rules: `Bash(git credential:*)`, `Bash(git credential *)`, `Bash(*GIT_TRACE*)`, `Bash(*GIT_CURL_VERBOSE*)`, `Bash(*hn-git-credential*)`, `Read` of git credential files, netrc and service-account secret paths | managed settings | #27 / FIND-046. These are defence in depth, **not a security boundary**: an agent can reach the same shell by other means. The real mitigation is that the sandbox never holds a real inference key (placeholder only) and the git token is short-lived and single-repo (G). |
| Redaction hooks (#27): **not built.** A hook sees tool output only after the agent has it, and transcript rewriting was not shown to be reliable (HYP); disposition: deferred, mitigations are the deny rules, placeholder-only credentials, short-lived single-repo git tokens and retention. | none | #27 |
| Environment scrub in `hn-launch`: `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN`, `CLAUDE_API_KEY` unset; `GIT_TRACE*` unset; `ANTHROPIC_API_KEY` must match `openshell:resolve:env:v<digits>_ANTHROPIC_API_KEY` (shape from committed Stage C evidence, section 7); anything else, or any value containing `sk-ant-`, is refused with exit 5 and never printed | `hn-launch` | #27 (FIND-040 other secrets in reach) |
| Git credential helper interface for #26: system `credential.helper = hn-git-credential`; prints username/password only for `https://github.com`, only from the env var named by `HN_GIT_CREDENTIAL_ENV` (default `HN_GIT_TOKEN`), never writes or logs; `store`/`erase` no-ops. Carries no credential material. With provider substitution that variable holds a placeholder. | `hn-git-credential`, `gitconfig` | #120 criterion; only an OpenShell placeholder (the shape `hn-launch` validates for `ANTHROPIC_API_KEY`) is printed; any other value (a raw token of any form) is refused unless `HN_GIT_ALLOW_RAW_TOKEN=1` (delivery option (b): the agent can read it; this weakens ADR-0002 / REQ-014 and is an explicit opt-in); G decides the delivery option (design 4 G) and may replace the helper |
| No signing in the image, no git identity (hn-hydrate sets the noreply identity per repository) | `gitconfig` | AGENTS.md policy |

### What transcripts record (#27 questions, status)

- **Expectation (not verified live):** Claude Code writes tool input and output into the transcript jsonl, so a command that prints a credential would be persisted. The deny rules above reduce the chance; the placeholder-only design reduces the impact. The check, with a **synthetic** token only, is a live step (section 5): run an allowed command that prints a synthetic token, grep the transcript.
- **Display to a browser client (Ovis, FIND-037):** unchanged by this image; verifying it needs the Ovis path, which is out of MVP (ADR-0002). Recorded as not evaluated.
- **Codex transcripts:** not evaluated (Codex not installed in this revision).

## 3. `hn-launch` contract (design 3.5)

`hn-launch [fresh|resume|refuse] [alias]`; with no argument the mode comes from state. Exit codes: 1 refuse (state), 2 usage or bad alias, 3 ready marker not seen within `HN_READY_TIMEOUT` (default 120 s), 4 agent binary missing, 5 credential form refused.

- **fresh** (no `/sandbox/.hn/agent-session`): wait for `/sandbox/.hn/ready` (regular file, not a symlink), then record `session`, `alias`, `agent` in `/sandbox/.hn/agent-session`, `cd /sandbox/work/<alias>`, `exec claude --session-id <uuid>`.
- **resume** (agent-session present): needs no marker. Validates the file, the work directory and that exactly one transcript `/sandbox/.claude/projects/*/<session>.jsonl` exists, then `exec claude --resume <session>`.
- **refuse**: partial or inconsistent state (corrupt file, missing transcript, alias mismatch, an explicit mode that contradicts the state): exit non-zero, agent not started, state untouched, **never** a fallback to fresh. Operator recovery is deliberate (inspect, then remove `agent-session` to start fresh).
- Alias rule (`hn-hydrate` writes the alias as the first line of `/sandbox/.hn/ready`; `hn-launch` reads it from there, decision for G): `^[a-z0-9][a-z0-9-]{0,31}$`. Source: argument, else `HN_REPO_ALIAS`, else the first line of the ready marker. **Interface for G:** `hn-hydrate` should write the alias as the first line of `/sandbox/.hn/ready` (an empty marker also works if `hn` passes the alias).
- Behaviour kept from the Stage C4 launcher: placeholder-only credential form, Bearer sources unset, `CLAUDE_CODE_RESUME_*` unset (plain resume). Reworked: no model-specific flags, no package bootstrap, state files simplified. `--bare`/`--tools` are not used (their interactive semantics were not re-measured).
- **Pod restart before the first prompt:** a pod killed after `agent-session` is written but before the agent writes a transcript refuses on restart (exit 1, "transcript ... missing"; fail closed). Recovery (operator): verify there is no transcript (`find /sandbox/.claude/projects -name '*.jsonl'` is empty or holds none for the recorded session) and the work tree is as expected (`hn repo status`), then remove `/sandbox/.hn/agent-session` and restart; `hn-launch` then starts fresh. `hn-launch` does not do this itself: it cannot prove that nothing was lost.
- **Launch flags (HYP):** the launch is flagless apart from `--session-id` / `--resume`: no `--tools`, `--model` or `--bare` (the earlier launcher's restrictions were for a synthetic task agent). `--bare` is omitted because no committed evidence shows it leaves managed settings in force. Unproven offline: resume under these flags, catalogue-fetch behaviour (#17) without `--bare`, and that managed settings are honoured (live checks in section 5).
- **`.claude.json` (HYP):** POSIX sh cannot merge JSON and the image has no jq or python. The file is left untouched when it already holds onboarding, this folder's trust and the current placeholder tail; otherwise it is overwritten, and any other keys (usage counters, tips history, project history, MCP or per-project settings) are lost. Transcripts are not affected.

## 4. Build, verify, publish

Build and verification (offline):

```
uv run pytest tests/policy -q
python3 -I platform/images/agent/validate.py            # placeholders are warnings
python3 -I platform/images/agent/validate.py --strict   # release gate: placeholders are errors
podman build -f platform/images/agent/Containerfile --build-arg APT_SNAPSHOT=<YYYYMMDDTHHMMSSZ> .
```

Publish (owner; not an agent step):

1. Choose and verify the apt snapshot timestamp and the base digest; set them in `Containerfile` and `versions.env` together (one PR; `validate.py --strict` must pass).
2. Install `deploy/ci-proposed/agent-image.yml` as `.github/workflows/agent-image.yml`; create the protected environment `agent-image-publish`.
3. Dispatch with `apt_snapshot` (and `publish=true` only when ready). The `build` job builds twice and requires equal image ids; `publish` pushes by digest after environment approval and never overwrites a tag.
4. Record the digest in `deploy/images.lock.yaml` (workstream D owns the file). Consumers pin the digest, never the tag.

Known gap: byte-reproducibility across builders is checked as equal image ids on one runner; cross-runner reproducibility is not claimed.

## 5. Compatibility check for upgrade and rollback (#10) and live criteria

Per bump of Claude Code (and Codex once installed), record the exact versions and what is restored, recoverable or lost, using disposable sandboxes **(live; needs owner authorization)**:

1. Image N: create a sandbox, hold a short conversation with a codeword, stop.
2. Upgrade: restart the same volume under image N+1; `hn-launch` must choose resume; ask for the codeword. Record: restored (transcript, codeword recall), recoverable, lost.
3. Rollback: restart the same volume under image N-1 (or N after N+1 wrote); repeat. Record the same.
4. Record the agent version, the `hn-launch` version label and, for Herdr integration, the hook version from the Herdr side.
5. **Codex:** the same three steps plus clean stop, SIGTERM and SIGKILL; blocked until Codex is installed (owner decision, section 6).

Other live checks (all **(live; needs owner authorization)**):

- Resume under the chosen flagless launch; catalogue-fetch (#17) without `--bare`; managed settings (permission mode, deny rules, `strictKnownMarketplaces`) honoured by the pinned binary: show by attempting a denied command and a catalogue fetch.
- Agent conversation resumes after a **sandbox pod restart**: measure that `hn-launch` chooses resume and the codeword is recalled; record time to a usable prompt.
- Catalogue fetch is really off: after a session with no plugins, `~/.claude/plugins/marketplaces/` stays empty and egress logs show only `api.anthropic.com`.
- Permission prompts reach the attached Herdr pane in the default mode.
- Synthetic-token transcript check (section 2).
- `/tmp` mode 1777 inside the running pod (volume mounts can override the image).

## 6. Owner decisions surfaced

1. Permission mode baseline `default` (ask) versus an auto mode for the trusted MVP.
2. Whether Codex is in scope for the MVP image; if yes, supply exact version, URL and sha256 (and a Codex deny-rule equivalent).
3. Base digest and apt snapshot timestamp; GHCR package name `herdrnetes-agent` and its visibility.
4. Install of the proposed workflow and creation of the `agent-image-publish` environment.
5. Transcript retention (30 days) and whether volume backups need their own limit.

## 7. Provenance (kept out of image-bound files)

- `hn-launch`: adapted from the Stage C4 launcher, `experiments/exp-008/stage-c4/task/launch.sh` (fresh/resume/refuse by state, placeholder-only credential form, Bearer sources unset, `CLAUDE_CODE_RESUME_*` unset, no fallback to fresh). The placeholder shape `openshell:resolve:env:v<n>_ANTHROPIC_API_KEY` is the documented shape used in `experiments/exp-008/stage-c4/tests/launch4-test.sh`.
- `inference-claude.yaml`: `experiments/exp-008/stage-c/task/profile-claude-code-exp008c.yaml` (a reviewed, narrowed copy of the upstream OpenShell `providers/claude-code.yaml`).
- Claude Code 2.1.323 and its sha256: `experiments/exp-006/k8s/stage3/RUNBOOK.md` line 28 (Image section; the build there verified the sha256) and the Stage C4 observation files under `experiments/exp-008/stage-c4/`. Traced, not freshly measured.
- Containerfile pin discipline: `experiments/exp-006/exec-image-agent/Containerfile` and `experiments/exp-009/counter-image/Containerfile`.
