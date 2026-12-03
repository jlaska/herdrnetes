# H_B image smoke test of the version-2 T8 secret scan (2026-12-03, offline)

Agent-generated record. **The owner accepted the 23/0 result on 2026-12-03** (D2 preparation instruction). Evidence label: **OBS**,
offline, local container only. No Kubernetes, registry pull, image build, push, credential or model call.

## What was tested

| Item | Value |
|---|---|
| Scanner under test | `experiments/exp-008/stage-d/d1/lib.sh` at `e2444f4` (the PR #64 head). Its blob `9132bf0d1a64…` is byte-identical to `lib.sh` on `main` `16d61ea` (checked with `git rev-parse <rev>:<path>`) |
| Image | `localhost/exp008d-herdr:hB-r1`, local image id `sha256:e7a844eff3cfc3dc012b7b4e0e63674de3bb44117642185327c098d8abe01791`. That is the config digest of the published H_B, `ghcr.io/jlaska/herdrnetes-herdr@sha256:86a908aa…85a6` (Herdr 0.9.5; VERSIONS.md §2b) |
| In-image tools | `/bin/sh` → `/usr/bin/dash`; dash 0.5.12-12, grep 3.11-4, coreutils 9.7-3, findutils 4.10.0-3 |
| Container | `podman run --network=none --cap-drop=all --security-opt no-new-privileges --user 1000:1000 --read-only --tmpfs /tmp`, PID 1 `sleep 3600` |
| Invocation form | `podman exec --user 1000 <ctr> sh -c "$HXS_scan"`, the same shape as the harness's `KXH scan` (`kubectl exec … -- sh -c "$s"`), so the scanner is a non-PID-1 child, as in the pod |
| Synthetic values | Key- and JWT-shaped strings assembled at run time from fragments (`sk` + `-ant-` + `api03-FAKE…`; `ey`+`J…`). Neither literal pattern appears in the script text. No real credential exists anywhere in the test |
| Script | [`../../../tests/d1/scan-image.sh`](../../../tests/d1/scan-image.sh) (final, corrected). Usage: `scan-image.sh <lib.sh> [image]` |

## Files

| File | What it is |
|---|---|
| `scan-image-run1.sh` | The script exactly as it ran the **first** time (reconstructed from the session record and cross-checked by reversing the correction; both reconstructions are byte-identical) |
| `run1-output.txt` | First run: **PASS 20 / FAIL 3** |
| `run1-to-run2.diff` | The complete correction between the two runs: 3 lines, all in the test script |
| `run2-output.txt` | Second run, corrected script: **PASS 23 / FAIL 0** (the accepted result) |

Sanitization: local paths are replaced with `<scratch>`, `<worktree@e2444f4>` and `<repo>`. The 64-hex IDs that podman prints for each
detached `exec -d` are replaced with `<podman-detached-exec-id>`. The `/home/herdr` paths in the output are container paths. Nothing else
was changed. The scan prints metadata only, and section 3 of each run asserts that no synthetic value appears in its output.

## Test-development history: the 3 first-run failures were test-script defects, not scanner failures

The scanner (`lib.sh`) was the same in both runs. Only the test script changed.

| # | First-run FAIL | Cause (test script) | Correction | Why it is not a scanner failure |
|---|---|---|---|---|
| 1 | `local image id equals the published H_B config digest: expected [sha256:e7a8…] got [e7a8…]` | `podman image inspect --format '{{.Id}}'` prints the id without the `sha256:` prefix, so the comparison was against a differently formatted string | Normalize: `id=sha256:${id#sha256:}` | Identity check of the image only. The digests were equal in the first run, as the FAIL line itself shows |
| 2 | `/tmp file counted: expected [1 ok] got [0 ok]` | `podman exec` without `-i` does not forward stdin, so `sh -c 'cat >/tmp/note.txt' <<<"note $JWT"` created an **empty** file. The scanner correctly counted 0 files with a JWT | `podman exec -i` | The scanner reported the true file content. The same run's process checks (key in environ, JWT in argv) passed |
| 3 | `key file next to the unreadable file: hit is not downgraded: expected [hit] got [incomplete]` | Same stdin defect: `/tmp/k.txt` was empty, so the only `/tmp` finding was the deliberately unreadable root-owned file. `incomplete` was the correct verdict for that input | `podman exec -i` (same fix) | With the key actually written, the verdict is `hit` (run 2), which is the hit-outranks-incomplete rule of PR #64 |

## What run 2 shows (OBS, this image, offline)

1. The pinned `dcc77e4` scan self-matches under the image's dash: `proc_hits 1` with no secret anywhere (reproduces the RUN 1203-0956 cause in the real image).
2. The v2 baseline is clean under dash: `proc_pids 2`, `proc_hits 0`, `proc_unreadable 0`, all three directories `ok`, `scan_complete 1`, verdict `clean`.
3. Detection: a synthetic decoy process is attributed to its own PID with `field=environ type=key_prefix` and `field=cmdline type=jwt`
   (`proc_hits 1`, `proc_hit_fields 2`). A JWT in a `/tmp` file is counted. No synthetic value is printed. Verdict `hit`.
4. Fail-closed: another UID's process (environ unreadable to uid 1000) gives `incomplete`. So do an unreadable file, truncated output, a
   failed exec with empty output, and missing tools. A key file next to an unreadable file stays `hit`. After cleanup, the baseline is `clean` again.

## Limits

- A local podman container, not the Kubernetes pod. Not covered: the pod's real process set (tini, the Herdr server, pane shells,
  `hn-attach`, `openshell`, `ssh`, `ssh-proxy`), the mounted Secret and ConfigMap, and the Kata/kubelet environment.
- **Whether every process in the live Herdr pod has an `environ` readable by uid 1000 is not established.** If one does not, D2's first scan
  returns `incomplete` and stops the run. That outcome is intended (fail-closed), and it is why the D2 proposal scans before any provider exists.
- One run of the corrected script. Not a reliability claim.
