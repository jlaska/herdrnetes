# EXP-008 Stage D0 — image and version record (agent-generated; local builds only)

Status: D0 evidence. Nothing here is accepted, deployed or rolled out. The three §2a images were **published by the owner on 2026-11-30
(D-5 authorization, issue #39)** and verified read-only by the agent (§2b). No other image was pushed; no rollout is authorized.
Labels: [S] verified from source, [O] observed locally in this D0 run, [M] to be measured locally (P2 agent), [D1] D1-only.

## 1. Pinned inputs

| Input | Value |
|---|---|
| Base image | `docker.io/library/debian:trixie-slim@sha256:7378260c0a098d27ac206225db5e7d92b8c7c84ea7afccc86eeb513756bbd392` (config id `596c6d80…b19bc`, created 2026-11-04T21:23:39Z; same pin as EXP-002) |
| Debian packages | `snapshot.debian.org` archive `20261104T212339Z` (the timestamp the base image itself records in `/etc/apt/sources.list.d/debian.sources`); 96 packages, listed in `/usr/share/herdrnetes/manifest.txt` in each image. EXP-002 used the live mirror (not reproducible). |
| Herdr 0.9.5 asset | `herdr-linux-x86_64` sha256 `14d9e8bc8b4a9e0118d77c32266f76d461f09b40342eb23752960bd89f59929d` (same as EXP-002 `build.sh`; re-downloaded and re-hashed in D0) [O] |
| Herdr 0.9.4 asset | sha256 `493304fbefb0ed0ea0455f373b47f48d24e8774bc7974f4c916ad2e937675b23` (same as EXP-002 `build.sh`; re-downloaded and re-hashed in D0) [O]. The upstream release publishes no hash for it. |
| Herdr 0.9.4 source tarball | sha256 `ef44377e496ef674e72ce4084bb9cc5f0f52601a5688fa1708b4414fc88cb0b7` **observed** (no upstream-published hash to compare); 0.9.5 source tarball `a2486b09…4252de` matches the proposal |
| OpenShell CLI 0.1.9 | tarball `openshell-x86_64-unknown-linux-musl.tar.gz` sha256 `3856ac7b6b2e33d6c8ab72a1036444156516e7303da85a9b13f661a2aa63bd2d` (matches `experiments/exp-008/local/README.md:498`); inner `openshell` sha256 `2db8e54f63feebe9f994efaf6004bbd45c55bc70ea455eda42fe82a0ea7c7e69` (matches `local/demo.sh:42`). URL `https://github.com/NVIDIA/OpenShell/releases/download/v0.1.9/openshell-x86_64-unknown-linux-musl.tar.gz`. Both hashes are checked inside the Containerfile build. [O] |
| FIND-079 attestation | **Not repeated.** `gh attestation verify --owner NVIDIA` needs a GitHub API credential (`gh auth login`/`GH_TOKEN`); D0 forbids using credentials for this and an unauthenticated run stops at "To get started … gh auth login". The recorded FIND-079 result (signer `release-publish.yml@refs/heads/main`, run 44149201744) stands at its documented scope; the D0 evidence here is the tarball and inner-binary checksum match only. |
| `hn-attach` | Copied from `image/hn-attach` (other agent's file, still changing during D0). Build records its sha256 in `<out>/<variant>-<label>/hn-attach-sha256`. Value in the table below: `7058636fece941528620476c6ea4df2ba1eda518be6c9d7a659b916352369bcb`. |
| Tools | podman 5.8.9, buildah 1.43.5, Fedora 44 host, `--platform linux/amd64`, OCI format, `--no-cache` |

## 2. Variants and results (local builds; table is for the hn-attach input above)

| Variant | Herdr | Manifest digest (OCI, local) | Image id (config digest) |
|---|---|---|---|
| H_A | 0.9.4 | `sha256:ec6cbba5a57e88eaa1ae37fbca556d0c0f4475741e18bb266a8b4a64028a2f7d` | `8b4555d16e732b09ec14eaef20825a7ffe6c2c72e8f9264d2ae94328b59ab951` |
| H_B | 0.9.5 | `sha256:7f298c90d5fddac877f4592189b3b3c5d5e9cc9dda4ea5ac35af1e3347e6af78` | `909b5d35661d14111d15a8058f652519ea595876afd0e957eb457c36479d0698` |
| H_B2 (digest-only control) | 0.9.5 | `sha256:62f337e8c65e20dd76d399bc32aed810c2e10bfd84fce51bf8c4277ea8d6bf09` | `e7030d232dac31d9b8b3ed6a5ad226b03b0f3ce80f04bf125ad6ee928c2acc60` |

Each variant was built twice from scratch (`--no-cache`, fresh staged context, labels `r1` and `r2`): **manifest digest and image id are identical between r1 and r2 for all three** [O]. These are local digests; a registry push, CI (different podman/buildah) or a changed `hn-attach` yields different values, so D1 must pin the digest actually pushed by the owner.

Reproducibility mechanics: pinned base, apt snapshot, `SOURCE_DATE_EPOCH=1793827419` with `--source-date-epoch --rewrite-timestamp`, apt/dpkg logs and ldconfig cache removed, context mtimes normalised. An earlier attempt (previous hn-attach revision) showed a mismatch for H_B2 r1/r2 (layers 12 and 13); the cause was `hn-attach` being edited by its owner between the two builds (context copies had different sha256), not non-determinism. `build.sh` now records the input sha256, and the rebuild test reports SKIP instead of FAIL when the input changed.

**Proofs** (all in `tests/image/run.sh`, 71 PASS / 0 FAIL / 1 SKIP without `REBUILD_CHECK`; with `REBUILD_CHECK=1` the full summary line is `PASS 74 / FAIL 0 / SKIP 0` (both lines captured on the final hn-attach)):
- Binary sha256 inside each image equals the pinned value; `herdr --version` prints `herdr 0.9.4` / `herdr 0.9.5`; `openshell --version` is `openshell 0.1.9` (run with `--network=none`).
- H_B vs H_B2: all 13 layer diff-ids identical (so the root filesystem is byte-identical); the `Config` (entrypoint, user, env, workdir) is identical; the only difference is the label `io.herdrnetes.exp008d.digest-control` (`none` vs `control-b2`), hence different image id and manifest digest.
- H_A vs H_B: layers 3 (the `herdr` COPY) and 13 (the manifest layer holding `herdr_sha256`) differ; the other 11 layers are identical.

## 2a. Pre-D1 rebuild with the corrected `hn-attach` (PR #56; supersedes §2 for D1)

§1's `hn-attach` row and the §2 table are **historical D0 evidence**: they were built from `hn-attach` sha256 `7058636f…369bcb`
(261 lines), before the workspace-targeting correction. The images for D1 must contain the corrected file, sha256
`b4ecc6afd3aec93c07398fa0d39c71b97083582406a2ec2936c307bf1a8a4bd1` (283 lines, PR #56).

Rebuilt locally on 2026-11-29 with `image/build.sh <variant> r1|r2` (`--no-cache`), using the same pinned inputs as §1. Nothing was
pushed at the time (D-5 was then pending; published 2026-11-30, §2b).

| Variant | Herdr | Manifest digest (OCI, local; r1 = r2) | Image id (r1 = r2) |
|---|---|---|---|
| H_A | 0.9.4 | `sha256:a65506ba87a81c5114a8a77c658daba7f23902315f9b5c021f6de576015b60a3` | `a9832adeda9095390e8b338ba2514a2ffa2b390842a8aca51e4187476d226b79` |
| H_B | 0.9.5 | `sha256:a54508637e1e5d5efd01075771063acf06ccb4daf52715056e2146fed0ef63ae` | `e7a844eff3cfc3dc012b7b4e0e63674de3bb44117642185327c098d8abe01791` |
| H_B2 (digest-only control) | 0.9.5 | `sha256:13203f5aed0a97f054dc8ab83741efa0867ec3127575bb2d124cc82eda47e81b` | `7f11b6d1f815ec92db7f0b76c2994483a69caed2ad65f83dfc4a8260e434be1a` |

[O] r1 = r2 for all three. Each image has 13 layers. The `hn-attach` inside each image equals the repo file. Checked inside each
image with `--network=none`, the herdr and openshell binaries match the §1 sha256 pins and print `herdr 0.9.4` / `0.9.5` /
`0.9.5` and `openshell 0.1.9`. `tests/image/run.sh` with `REBUILD_CHECK=1`: `PASS 74 / FAIL 0 / SKIP 0`. As in §2, a pushed
image yields different digests; D1 must pin the digest the owner actually pushes (now recorded in §2b).

Runtime shell check: in H_B, `/bin/sh` is dash 0.5.12-12 and coreutils is 9.7. Running `tests/hn-attach/run.sh` inside H_B with
`DASH=/usr/bin/dash` gave `PASS 247 / FAIL 2` before the test fix. Both failures were the `sigign` scenario (dash and
`bash --posix`). The cause is in the test harness: GNU `timeout` 9.7 resets an inherited `SIG_IGN` for SIGHUP. Observed in H_B,
`trap '' HUP` gives `SigIgn …01` directly and `…00` under `timeout`; the host's coreutils 9.12 keeps it. The test now sets the
ignore inside `timeout`. Re-run on 2026-11-29 in H_B (image id `e7a844ef…`, unchanged because no image input changed after `8f891e7`):
`podman run --rm --network=none --cap-drop=all --security-opt no-new-privileges --read-only --tmpfs /tmp -e DASH=/usr/bin/dash
-v <stage-d>:/w:ro localhost/exp008d-herdr:hB-r1 /w/tests/hn-attach/run.sh --fast`, with no kubeconfig and no secrets mounted.
Result: `PASS 231 / FAIL 0 / SKIP 0` across dash and `bash --posix`, including `sigign` in both shells. `--fast` leaves out the 18
pty-signal checks (3 signals × 3 checks × 2 shells), because they need `uv`/python and the image deliberately has neither. They
ran on the host instead (bash --posix: `PASS 128 / FAIL 0 / SKIP 1`; dash is not installed on the host).

## 2b. Published registry digests (D-5, 2026-11-30; authoritative for D1)

The owner pushed the three §2a images (`podman push --format oci`, owner terminal, d1-preflight.md §2.3) to the existing public
repository `ghcr.io/jlaska/herdrnetes-herdr` on 2026-11-30 (authorization and owner-reported digests: issue #39). **These registry
manifest digests are authoritative.** The §2/§2a local manifest digests are not pullable and must not be used in any manifest.

| Variant | Herdr | Tag (label only) | Registry manifest digest (authoritative) | Config digest = local image id |
|---|---|---|---|---|
| H_A | 0.9.4 | `exp008d-h094-hn283-r2` | `sha256:10f5f46bc1073dcceb9cc589a7156c4ea28442ca7571ff8b400f161c05ef0e51` | `a9832adeda9095390e8b338ba2514a2ffa2b390842a8aca51e4187476d226b79` |
| H_B | 0.9.5 | `exp008d-h095-hn283-r2` | `sha256:86a908aac3b7edfceb70b07a3aa39aba2ce932201eca472d176f89d4f69985a6` | `e7a844eff3cfc3dc012b7b4e0e63674de3bb44117642185327c098d8abe01791` |
| H_B2 (digest-only control) | 0.9.5 | `exp008d-h095-hn283-ctl-r2` | `sha256:6fe2af925e8420c0fcbe25fe5e14e28590c28b6c6b6c92558baf7f2bb9ef66c3` | `7f11b6d1f815ec92db7f0b76c2994483a69caed2ad65f83dfc4a8260e434be1a` |

D1 references (`IMG_HA`, `IMG_HB`, `IMG_HB2`; d1/PROTOCOL.md §2 item 2):

```
ghcr.io/jlaska/herdrnetes-herdr@sha256:10f5f46bc1073dcceb9cc589a7156c4ea28442ca7571ff8b400f161c05ef0e51   # H_A
ghcr.io/jlaska/herdrnetes-herdr@sha256:86a908aac3b7edfceb70b07a3aa39aba2ce932201eca472d176f89d4f69985a6   # H_B (baseline)
ghcr.io/jlaska/herdrnetes-herdr@sha256:6fe2af925e8420c0fcbe25fe5e14e28590c28b6c6b6c92558baf7f2bb9ef66c3   # H_B2
```

**Agent verification [O], 2026-11-30, anonymous and read-only** (`skopeo` 1.22.3 with `--no-creds` / `--src-no-creds`; no login,
no credential, no container executed):

- Each tag and each `@sha256:` reference resolves anonymously; `sha256sum` of the raw manifest equals the owner-reported digest
  for all three. Manifests are OCI (`application/vnd.oci.image.manifest.v1+json`) with 13 `tar+gzip` layers.
- The config digest of each manifest, and `sha256sum` of the fetched config blob, equal the §2a local image ids.
- The 13 `rootfs.diff_ids` of each published config equal the local images' layer diff-ids. Blobs were copied with
  `skopeo copy --src-no-creds docker://…@<digest> dir:<scratch>`; every blob's sha256 equals its manifest digest, and the sha256 of each
  decompressed layer equals its diff-id.
- Why the manifest digest changed (expected, d1-preflight.md §2.3 INF): the local manifest references uncompressed
  `application/vnd.oci.image.layer.v1.tar` layers (local H_B manifest sha256 = `a5450863…` as in §2a); the push gzip-compressed them,
  so the layer descriptors, and therefore the manifest digest, differ. Config and diff-ids are byte-identical.
- **H_B vs H_B2:** all 13 compressed layer digests and all 13 diff-ids identical. The configs differ only in the label
  `io.herdrnetes.exp008d.digest-control` (`none` / `control-b2`) and the matching build-arg text in 5 `history.created_by` entries;
  the manifests differ only in the config descriptor. Distinct config digest and manifest digest, identical filesystem.
- **H_A vs H_B:** 11 shared layers; layers 3 (the `herdr` binary) and 13 (manifest layer) differ, as in §2. Labels
  `io.herdrnetes.herdr.version` 0.9.4 / 0.9.5 / 0.9.5, `io.herdrnetes.openshell.version` 0.1.9 for all three.
- **Image content, from the published blobs (files extracted with `tar -xzO` and hashed, never executed):**
  `/usr/local/bin/hn-attach` sha256 `b4ecc6afd3aec93c07398fa0d39c71b97083582406a2ec2936c307bf1a8a4bd1` in all three (mode 0755; present in
  layers 12 and 13, identical), equal to `image/hn-attach` at `main` `0b6d564`. `/usr/local/bin/herdr` (layer 3) sha256 `493304fb…5b23`
  (H_A) and `14d9e8bc…929d` (H_B), the §1 pins. `/usr/share/herdrnetes/manifest.txt` records the same herdr, openshell
  (`2db8e54f…7c69`) and hn-attach hashes. `podman run` of the published images was **not** used; the in-image `--version` output and
  runtime behaviour remain as observed locally on the identical layers (§2a) and in D1.
- **Existing tags unchanged:** `exp002-h095-c311`, `exp002-h094-c311`, `exp002-h080-c311` and `exp002-h095-c325` resolve to the digests
  recorded in `experiments/exp-002/evidence/images/*.digest`. The repository now lists exactly those four plus the three `exp008d-*` tags;
  no `latest`.

Tags are mutable labels; every consumer pins `name@sha256:`. A re-push to an `exp008d-*` tag would not change these digests, and the D1
harness never resolves a tag.

## 3. Image content decisions (Containerfile versus EXP-002)

| Change | Reason |
|---|---|
| Removed Claude Code, Codex CLI and the node stage | The agent runs in the OpenShell sandbox, not in the Herdr pod (proposal 1.1, 4.1). Smaller attack surface; no model credential or agent state can exist in the image. Image 152 MB versus 847 MB for the EXP-002 image. |
| Removed python3 and git | python3 was needed only for Herdr's Claude/Codex hooks (FIND-007); git is not needed by `hn-attach`. **Risk [M]:** Herdr's sidebar git status and any other `git` use are absent, which is a behavioural difference from EXP-002 that the local P2 run should confirm is harmless. |
| Removed hook reconciliation and `~/.claude`, `~/.codex` seeding from the entrypoint | Nothing to reconcile. |
| Added `openshell` 0.1.9, `hn-attach`, empty `/etc/hn-attach/ssh_config` | Proposal section 5. |
| Added apt snapshot pin | Package-level reproducibility. |
| Final hn-attach reconciliation: hn-attach defaults (`/etc/hn-attach/ssh_config`, `/run/hn-attach`, `/var/run/hn-attach/credential/env`) match the image paths (tested). hn-attach builds its own `ssh` PATH shim in the tmpfs state dir (`ssh -F $HN_ATTACH_SSH_CONFIG`), which needs only the image's `/usr/bin/ssh`. The entrypoint additionally passes non-secret `OPENSHELL_GATEWAY`/`OPENSHELL_WORKSPACE` (simple names), `OPENSHELL_SYSTEM_GATEWAY_DIR` (path) and numeric `HN_ATTACH_POLL_S`/`POLL_INTERVAL_S`/`GET_TIMEOUT_S`/`RESET_AFTER_S`/`LOGIN_RETRY_S`; `OPENSHELL_OIDC_CLIENT_SECRET` is never passed (tested with a dummy value). |
| Entrypoint: only non-secret path variables (`HN_ATTACH_STATE_DIR`, `HN_ATTACH_CRED_FILE`, `HN_ATTACH_SSH_CONFIG`, optional `HN_ATTACH_MTLS_DIR`, `HN_ATTACH_RETRY_TOTAL_S`, `HERDR_SOCKET_PATH`, `TZ`) pass the `env -i` allowlist; no API key, OIDC secret or token is passed, not even by name; `umask 077`; state/cache/hn-attach dirs created `0700` | FIND-011, proposal 4.2. `HN_ENTRYPOINT_DRYRUN=1` prints variable names only, for tests. |
| `config.toml`: `[server] headless_cols = 120`, `headless_rows = 40` pinned explicitly (same as the default, `model.rs:1046-1048`, identical in both versions) | D0 observed that a restarted headless server types the saved resume without a client, at the headless size, so the sandbox PTY starts at 120x40. Pinned, not changed, so a default change cannot silently alter measured behaviour; the proposal's 1.2 statement that nothing is typed before a client attaches is contradicted by this observation. |
| `config.toml`: explicit `[session] resume_agents_on_restore = true`, `[experimental] pane_history = false` | Key names verified: `SessionConfig.resume_agents_on_restore` at `src/config/model.rs:266-281` (default `true` at :278) and `ExperimentalConfig.pane_history` at :1083, **identical in v0.9.4 and v0.9.5** (`src/config/` has no diff between the tags). |

## 4. Version compatibility from source (v0.9.4 vs v0.9.5)

`diff -r` of the two source trees (tarballs above) changes only: Cargo version/lock, CHANGELOG, Claude detection manifests, integration hook assets and version constants, `src/integration/*`, `src/agent_resume.rs` (one match arm), `src/app/actions.rs` (a removed Codex test), `src/terminal/state.rs` (removed Codex-only guards), `src/remote/attach.rs` (Windows PowerShell), `src/client/shell/input.rs` (prefix-key text input), and a vendored `portable-pty` Windows patch. **No differences** in `src/persist/`, `src/cli/`, `src/config/`, `src/server/`, `src/app/agent_resume.rs`, `src/pane.rs`, `src/app/mod.rs`. The 0.9.5 CHANGELOG describes it as "a hotfix release for v0.9.4".

| Question | Finding (line numbers are v0.9.5; identical in v0.9.4 unless stated) |
|---|---|
| `pane report-agent` / `release-agent` CLI | Unchanged. `src/cli/pane.rs:1159` (report-agent usage, `[--seq N] … [-- <resume-command...>]`), `:1418` (release-agent usage, `[--seq N]`). Both binaries print the same usage text, observed inside the images [O]. |
| `--seq` semantics | Unchanged. `accept_hook_report` (`src/terminal/state.rs:1742`, v0.9.4 about 19 lines later) accepts only a newer seq per source; `release_agent_with_mutation` (:1812-1827) calls it, so a release without a higher `--seq` is ignored after a seq-stamped registration. |
| Resume argv validation | Unchanged. `src/agent_resume.rs:56-89`: non-empty, at most 64 args and 8 KiB, no control characters, no apostrophes, command is a plain name (`[A-Za-z0-9_.-]`, no `/`, no leading `-`). The only change in that file is that `herdr:codex`/`codex` becomes a reserved native state source (`:167`, test `:410`), which concerns `herdr:`-prefixed official sources, not `hn-attach`'s own source. |
| Restore typing gate | Unchanged. Pending resumes need a non-zero client terminal area: `src/app/agent_resume.rs:98-103`, started from `src/server/headless/client_views.rs:521-536`. A headless server with no attached client types nothing, in both versions. |
| `resume_agents_on_restore` default | `true` in both (`src/config/model.rs:278`). Set explicitly in this image's config. |
| `session.json` schema | `SNAPSHOT_VERSION = 3` in both (`src/persist/snapshot.rs:12`). `persist/` is byte-identical between the tags, so a 0.9.4 file loads in 0.9.5 and a 0.9.5 file loads in 0.9.4 by construction [S]. A file with a version above the binary's supported version is rejected and ignored, not migrated (`snapshot.rs:485-493`, `src/persist/io.rs:116-124`); that case cannot arise between these two tags. |
| Backups | `src/persist/writer.rs:122-123`: an existing session file is copied to `session-backups/` (keep 3) before it is first overwritten (`:23`, `protect_unloaded`); same in both. |
| 0.9.4 source versus 0.9.4 binary | Checkable only by version string: `Cargo.toml` says `0.9.4` and the release binary prints `herdr 0.9.4` [O]. There is no upstream hash or reproducible-build record, so the binary is "the upstream release asset with the hash above", not provably built from this source. Same for 0.9.5. The brew 0.9.5 binary on the workstation (`32f81aa0…affc66`) is a **different** binary from the release asset (`14d9e8bc…929d`); D0 and D1 use the release asset. |

## 5. D-5 matrix

| Item | Control (H_B → H_B2, digest-only) | Upgrade/rollback (H_A ↔ H_B) |
|---|---|---|
| Binary hash identical/pinned | [O] identical (same sha256, identical rootfs layers) | [O] 0.9.4 `493304fb…`, 0.9.5 `14d9e8bc…` match pinned values |
| Self-reported resume support (`report-agent -- <argv>`, `--seq`) | n/a | [S]+[O] both binaries print identical usage; code unchanged |
| `resume_agents_on_restore` honoured | [S] | [S] same default and key |
| State schema compatibility (forward) | [S] same binary | [S] v3 both; persist code identical |
| State schema compatibility (rollback) | [S] same binary | [S] same; a loaded 0.9.5 file is v3, which 0.9.4 accepts. **No incompatibility found; it must still be measured, not assumed.** |
| Local behavioural round trip: restore with hn-attach resume under H_A and H_B | [O] host-run, same binary both sides (restart scenarios) | [O] 2026-11-30, D1 `hn-attach` `b4ecc6af…`, binaries extracted from hA-r2/hB-r2: 0.9.4→0.9.5 and 0.9.5→0.9.4 schema 3→3, resume typed and reattached, no session-backups (`local/evidence/1130-114605/`, PASS 67/0/0). In-image runs remain [D1] |
| Real pod replacement, PVC, kubelet, Longhorn, gateway | [D1] control: replace the pod with the H_B2 digest, measure restore with an attached client | [D1] only if D1 is authorized: H_A → H_B → H_A |
| Keep failures distinct | A control failure is a container-lifecycle failure (image replacement, PVC remount, SIGTERM save) | An upgrade failure is Herdr-version-specific; record schema/parse errors from `persist.restore` log events separately (`unsupported_version`, `parse_error`) and never fold them into the control result |

Verdict: nothing found in source or in the images blocks running the 0.9.4 → 0.9.5 upgrade and 0.9.5 → 0.9.4 rollback in D1 after the control, subject to the [M] local round trip. This verdict is a hypothesis from source, not a measured result.

## 6. Commands

```
export OUT_DIR=<scratch> KUBECONFIG=/dev/null
experiments/exp-008/stage-d/image/build.sh hA|hB|hB2 [r1|r2]     # local podman build, no push
REBUILD_CHECK=1 experiments/exp-008/stage-d/tests/image/run.sh     # offline tests; containers use --network=none
```
