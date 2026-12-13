# Git credential delivery for sandboxes (decision record, #26)

**Status:** proposal for owner decision (MVP design section 5, decision 5). Offline text only: **no live step has been run or authorized.** Governs REQ-008 (scoped repository credential delivery, MVP-required) and supports REQ-016 (push-before-delete). Evidence labels: **SRC** = read in pinned upstream source or recorded in a repository report; **HYP** = untested hypothesis; **OBS** = observed in this repository's experiments.

## 1. Problem

A sandbox must clone, fetch and push one repository (hydration, [REQ-016](../requirements.md)) without the agent holding a credential that outlives the sandbox or reaches other repositories. The sandbox deletion rule (REQ-015) makes a working push credential load-bearing: the probe cannot be satisfied without it. Constraints: never in images, never in Git, never in argv, least privilege, expiry recorded (rule adopted in #102), revoked when the sandbox is deleted.

## 2. Options

| | (a) Per-sandbox OpenShell provider, token outside the sandbox | (b) Token readable by the agent (env or credential helper) | (c) GitHub App issuer (EXP-004) |
|---|---|---|---|
| Mechanism | `hn` creates provider `<sandbox>-g` from a single-repo fine-grained token (stdin); a git-host profile ([`git-github.yaml`](../../platform/profiles/git-github.yaml)) names github.com:443 and git; the sandbox holds only a placeholder and the proxy substitutes the real value on egress | Token placed in the sandbox environment or a `credential.helper` store; git reads it directly | Issuer mints a 1 h repository-scoped installation token; `hn` refreshes the provider (or the helper) |
| Agent can read the value | **No** (placeholder only) if HYP-1 holds. Agent children of a listed binary can still *use* it (SRC, EXP-008 D7) | **Yes** (env, process list, `git config`, helper output) | As the carrier: no (provider) or yes (helper) |
| Blast radius if leaked | One repository until expiry/revocation | Same, with the agent able to exfiltrate it | One repository, at most 1 h |
| Rotation/expiry | Manual; operator records expiry; max lifetime of the PAT | Same | Automatic |
| Maturity | **Unverified live**: substitution for git is HYP | Trivial, works anywhere | Issuer never ran against GitHub (OBS, EXP-004 FIND-057: a 16-check quick-check against a real GitHub App and two private test repos covered real scoping and revocation behaviour; the issuer code itself never ran against GitHub); needs an App, a private key and a refresh loop |
| Offline-testable here | Profile shape, argv, stdin-only handling | Yes | Fake API only (FIND-053/056) |

### 2.1 What is known about the proxy (SRC, from the EXP-008 Stage C records)

- A provider credential has exactly **one permitted placement** (here a named header); a placeholder in any other header is refused with 403 `credential_placement_mismatch` before any upstream write; a placeholder in a request body is refused with 403 `credential_placeholder_in_request_body` (FIND-092, **proposed**, from one Stage C run with one profile; `openshell-core/src/secrets.rs`, `openshell-supervisor-network/src/l7/relay.rs`). What was observed there is the inverse of the git question: the profile permitted `x-api-key` and the client also sent the placeholder as `Authorization: Bearer`, which was refused. Nothing was observed about `Authorization: Basic`, base64-wrapped values, or git; those are HYP.
- Substitution is endpoint-scoped, and binary matching admits descendants of a listed binary.
- The placeholder is revision-scoped (`openshell:resolve:env:v<rev>_<ENV>`), so profile edits change it.

### 2.2 Unknowns that decide (a) (all HYP, all need the live spike)

1. **HYP-1.** git sends `Authorization: Basic base64(user:token)`. A placeholder inside base64 is probably not resolvable by a header-level substitution. Candidate workaround: `http.extraheader = Authorization: Bearer <placeholder>` (GitHub accepts bearer tokens for HTTPS git as far as documented; unverified here) so the placeholder is a literal in the one permitted header.
2. **HYP-2.** The L7 `rest` enforcement admits git smart-HTTP requests (`GET info/refs?service=...`, `POST git-upload-pack`, `POST git-receive-pack`) and substitutes on each.
3. **HYP-3.** `git` and its helper `git-remote-https` match the profile `binaries` list.
4. Provider name length for `<sandbox>-g` (sandbox names are at most 19 characters, FIND-107); to be verified against the gateway by a fixture/dry call before any live use.
5. Whether `provider delete` of the per-sandbox provider revokes nothing on GitHub (it cannot): revocation of the token itself is a GitHub-side operator step (section 4).

## 3. Recommendation (proposal; owner decides)

**MVP default: (a)** with a long-lived, single-repository fine-grained token supplied by the operator, **expiry recorded**, provider to be created at `hn create` (planned, #26 / #143; **not implemented**: today `hn create` creates no git provider and only `hn delete` removes `<sandbox>-g`) and deleted at `hn delete`. **Fallback: (b)** with the exposure documented and accepted for that repository only, and only as an explicit operator opt-in: there is no automatic fallback to agent-readable raw credentials (MVP-D3, owner 2026-12-12) (token in a `credential.helper` that reads a mode-0600 file owned by the agent user is the weakest acceptable form; never in argv or the image). **Follow-up: (c)** to remove manual rotation. If the spike disproves HYP-1/2/3, the owner chooses between (b) for the MVP and holding the MVP's push path until (c) is proven.

Why: (a) is the only option that can keep the secret out of the agent's reach, which is REQ-008's intent; its failure mode (proxy refusal) is fail-closed (no push), and (b) remains available without redesign because `hn-hydrate` and `hn-probe` never touch credentials.

## 4. Handling rules (apply to every option)

- **Token source.** The operator supplies the token on stdin (or an interactive no-echo prompt). `hn` never accepts it as an argument, never logs it, never writes it to config. Config stores only `repos.<alias>.credential` (a reference name) and the recorded expiry date.
- **Scope.** One fine-grained PAT per repository (Contents: read/write; Metadata: read; nothing else), never the owner's classic token, never an SSH key or YubiKey-backed credential (AGENTS.md git policy).
- **Expiry.** The operator records `expires_at` when creating the provider (stored in the provider/profile description or a local registry, not secret); `hn status` warns before expiry (#102 rule; implementation belongs to workstream B/H). Creation is to be refused without an expiry no later than a configured maximum (planned with provider creation, #26 / #143; not implemented).
- **Revocation on delete.** `hn delete` deletes the per-sandbox provider `<sandbox>-g` after the sandbox (implemented; creation is not, see section 3); the operator also revokes the token on GitHub (listed in the delete cleanup list, exit 7 if the provider deletion fails). The provider deletion removes OpenShell's copy only.
- **Identity.** Commits use a GitHub noreply identity (`hn-hydrate` refuses any other address) and are unsigned (AGENTS.md; decision 10).
- **Sandbox side.** `hn-hydrate` writes no credential and sets no credential helper; authentication comes from the environment git inherits (the provider's placeholder env plus whichever `http.extraheader` the spike proves, supplied through git's `GIT_CONFIG_COUNT/KEY/VALUE` environment so nothing is persisted in `.git/config`). A test asserts no `extraheader` or credential section is ever written.
- **Probe.** `hn-probe --verify-remote` (exposed as `hn.repo.probe(..., verify_remote=True)`, intended for the delete path when a git credential is available, with a bounded timeout) uses the same credential path; without it `remote_verified=false` and local remote-tracking refs are trusted, so a stale ref can understate unpushed work. This residual is accepted for the offline default and recorded in the runbook.

## 5. Live spike (live; needs owner authorization; disposable repositories only)

Nothing below is authorized by this document. Preconditions: a running gateway, a throwaway sandbox from the agent image, two **disposable private test repositories** `spike-a` (target) and `spike-b` (must be unreachable), a fine-grained PAT scoped to `spike-a` only with a 1-day expiry, and the owner present for revocation.

1. **Lint and import (live).** `openshell -g <gw> provider profile lint -f platform/profiles/git-github.yaml`; import only after the owner approves the diff. Record the output; if `auth_style`/`header_name` are rejected, record the accepted placements for HYP-1.
2. **Provider create (live).** Create provider `<sandbox>-g` from the profile with the token on stdin (never argv; check `ps` and shell history for the value). Record the name-length result for HYP item 4.
3. **Create sandbox (live)** with `--provider <sandbox>-g`; confirm `GIT_TOKEN` in the agent environment is a placeholder (`openshell:resolve:env:...`) and that no real-token-shaped string exists in env or files (as the EXP-008 Stage C scan did).
4. **Clone (live).** Run `hn-hydrate` for `spike-a` with candidate header form 1 (bearer placeholder via `GIT_CONFIG_*`). Record the proxy decision log (placement mismatch? 403?). Try form 2 if form 1 fails. Stop after the two forms.
5. **Push (live).** Commit in the sandbox, `git push`; confirm the commit on GitHub. Negative: push to `spike-b` and clone `spike-b` must fail (fine-grained scope); a request to another host must be blocked by policy.
6. **Fresh-sandbox recovery (live).** Delete the sandbox through `hn delete` (probe must block before the push and allow after), create a second sandbox, hydrate, confirm the committed file is present (REQ-016).
7. **Leak check (live).** From inside the sandbox, as the agent user, attempt to read the real token (env, `/proc/*/environ`, `git config -l`, `.git/config`, credential helper output): record what is exposed. A placeholder-only result confirms the benefit of (a).
8. **Revocation (live).** `hn delete` removes the provider; the owner revokes the PAT on GitHub; confirm a push with the revoked token (from the operator workstation) fails.
9. Record findings with versions/digests and sanitized logs; a failed hypothesis is a valid result.

Stop rules: any real-token-shaped value readable by the agent under (a) is recorded and stops the (a) path; any access to `spike-b` stops the run; no retries beyond the two header forms.

## 6. Offline coverage delivered with this record

`hn-hydrate`/`hn-probe` and their real-git tests (`tests/repo/`); client argv tests; the proposed profile (not linted live); this record. Not covered offline: substitution, egress, push through the proxy, revocation (all live, section 5).
