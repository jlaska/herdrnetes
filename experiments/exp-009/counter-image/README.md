# EXP-009 counter image variant (python3-minimal)

> **Status (2026-12-07): published and revalidated; pinned in E1 by #80, pending owner review and merge of #80.** Agent-generated. The owner-dispatched
> publication run 47838397641 pushed `exp009-counter-py1` -> `sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c`,
> and its post-push validation failed (E8, FIND-105). Its **DO NOT PIN** verdict stands. Under the owner's one-time recovery path A,
> the read-only revalidation run 47888419080 reported **REVALIDATED** (37/0/0), and the agent's local podman gate gave 37/0/0
> (see "Revalidation run 47888419080"). Both installed workflows are disabled. ADR-0001 and the requirements are unchanged.

## Why

Owner decision **OD-9f** (issues [#79](https://github.com/jlaska/herdrnetes/issues/79) and
[#70](https://github.com/jlaska/herdrnetes/issues/70)) asks for "a minimal EXP-009 counter image variant adding python3-minimal.
Preserve the counter script and behavior. Follow the existing immutable image build and digest-pinning workflow without changing
historical experiment pins."

The EXP-009 E1 harness runs two python3 commands in the counter sandbox (S-B):

- the Stage C **X5 probe**, `python3 -I -c '<code>'` (`experiments/exp-008/stage-d/d2/lib-d2.sh`, `WXS[probe]`), on the workload
  boundary through `sh -c` and on the OpenShell-mediated boundary as `sandbox exec ... -- python3 -I -c <code>`;
- the **python3 preflight** (`E1_WXS_B[pycheck]`), `command -v python3`, which STOPs the run when python3 is absent.

The current counter image has no python3: `experiments/exp-006/exec-image/Containerfile` installs tmux, openssh-server, tini and
procps only. The negative control below confirms this on the published base.

## Design

`Containerfile` is the base image, referenced by digest, plus exactly one filesystem-changing instruction:

```
ARG BASE_IMAGE=<counter image by digest>
FROM ${BASE_IMAGE}
ARG ... (four package pins)
USER 0
RUN  record base dpkg set; apt-get update; apt-cache policy ...; apt-get install <exactly the four pins>;
     rm -rf /var/lib/apt/lists/*; FAIL if any base package changed or disappeared;
     FAIL unless the added set is exactly the four pins; write /usr/share/exp009-counter-manifest.txt (the added packages)
LABEL (description and base reference)
USER 1000:1000
```

There is no `COPY`, `ADD`, `ENTRYPOINT`, `CMD`, `ENV`, `EXPOSE` or `WORKDIR`. Everything else is inherited unchanged:
`/usr/local/bin/counter.sh`, `/usr/local/bin/exp006-entrypoint`, tini, the `herdr` user (uid/gid 1000, `/etc/passwd`,
`/etc/group`), the tmux/sshd/procps packages, every base layer and the entrypoint `["/usr/bin/tini","--","/usr/local/bin/exp006-entrypoint"]`.
The image config does change in the labels (`org.opencontainers.image.description`, `io.herdrnetes.exp009.counter-image.base`),
so the image id and digest are new, as they must be.

`apt-get update` reads the live Debian archive, the same model as the EXP-006 images. The pins make a drifted archive fail the
build instead of silently producing different binaries. The published digest, not this file, is what consumers pin.

## Pins

| Input | Value |
|---|---|
| Base image | `ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16`: tag `exp006-s1`, build source `35369c2`, owner-dispatched CI run 45033107115, package PUBLIC (`experiments/exp-006/k8s/RUNBOOK.md`). It is the D1 counter pin (`experiments/exp-008/stage-d/k8s/sandbox-counter.env`) and the base of the EXP-006 stage-3 agent image. |
| `python3-minimal` | `3.13.5-1`, suite trixie (source `python3-defaults`). trixie-updates and trixie-security carry none. Same version as the 2026-11-22 pin in `experiments/exp-006/exec-image-agent/Containerfile`. |
| `python3.13-minimal` | `3.13.5-2+deb13u5`, suite trixie; the interpreter `/usr/bin/python3.13`. Not in trixie-security. |
| `libpython3.13-minimal` | `3.13.5-2+deb13u5`, suite trixie; `python3.13-minimal` depends on exactly this version. |
| `libexpat1` | `2.9.0-1~deb13u1`, suites trixie and trixie-security (same version; same `.deb` sha256 `feff8747…6832` in both indexes). `python3.13-minimal` depends on `libexpat1 (>= 2.6.0)`; the base has none, and the first local build added exactly this version. Now pinned. |
| Exact added set | The four pins above and nothing else: the Containerfile's RUN fails otherwise, and validate.sh E5g checks it again against the base. |
| Index read | 2026-12-05 16:45 UTC, re-read 17:38 UTC (unchanged), over HTTPS. Each `Packages.xz` sha256 matched the `SHA256` list of its suite's `InRelease`; the `InRelease` OpenPGP signature was **not** verified. Release dates: trixie 13.8 2026-11-21 09:15:44 UTC, trixie-updates 2026-12-05 14:14:26 UTC, trixie-security 2026-12-05 15:23:53 UTC. |
| Index URLs | `https://deb.debian.org/debian/dists/trixie/main/binary-amd64/Packages.xz`, `https://deb.debian.org/debian/dists/trixie-updates/main/binary-amd64/Packages.xz`, `https://security.debian.org/debian-security/dists/trixie-security/main/binary-amd64/Packages.xz` |
| Push target | `ghcr.io/jlaska/herdrnetes-exec:exp009-counter-py1`. The workflow refuses to push when this tag already exists, so it is written at most once; consumers still pin the digest, never the tag. |
| Workflow actions | `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1` (v7.0.1), the pin the EXP-006 workflows use |

python3-minimal alone would let a python3.13 point release change the interpreter that the X5 probe runs, so the python3.13
packages and libexpat1 are pinned as well. A stale pin fails the build: re-verify against the index, re-review, and do not float
to latest. The E8 allowlist below was derived from the four `.deb` files of these exact versions (file lists and maintainer
scripts, downloaded from `deb.debian.org/debian/pool/main/` and checked against the index sha256 on 2026-12-05; not committed).

## Files

| File | Role |
|---|---|
| `Containerfile` | The variant (above). |
| `validate.sh` | Offline validation of a locally present image (below). Never pulls, logs in or pushes. |
| `proposed-workflow-exp009-counter-image.yml` | INACTIVE copy of the owner-dispatched build, validate, push and re-validate workflow. The owner's installed copy, `.github/workflows/exp009-counter-image.yml`, differs only on the `SOURCE_SHA` line and is disabled after run 47838397641. |
| `tests/run.sh` | Offline lint of the files here: pins, workflow order and fail-closed steps (executed against shell-function stand-ins for `git` and `docker`), historical pins, hygiene. Runs no container. |
| `tests/mutation-controls.sh` | Negative controls: builds twenty-two scratch variants FROM the local variant (`--pull=never --network=none`) and asserts the exact FAIL id set validate.sh must report and, for E8, the offender paths it must name. Builds images, so it is not part of `tests/run.sh`. |
| `tests/docker-initlayer-emulation.sh` | Regression control for run 47838397641: runs the pre-fix and the fixed validate.sh with `--engine docker` against a shim that emulates Docker's init-layer `/etc/mtab` over podman (see "Publication run 47838397641"). Needs the images locally; not part of `tests/run.sh`. |
| `proposed-workflow-exp009-counter-revalidate.yml` | INACTIVE copy of a proposed read-only workflow that re-validates the existing published digest with the fixed validate.sh on real Docker. It builds, logs in and pushes nothing. The owner's installed copy, `.github/workflows/exp009-counter-revalidate.yml` (`SOURCE_SHA` `0b44804`), differs only on that line, ran once under path A (run 47888419080) and is disabled. |

## validate.sh

```
validate.sh [--engine podman|docker] [--base <base-ref>] <image-ref>
validate.sh --self-test
```

Every container that runs runs with `--network=none --pull=never --read-only --cap-drop=ALL --security-opt=no-new-privileges`,
a tmpfs `/tmp` and the image's own user. E8 and E11 run no image code at all: they `create` a container (never started,
`--network=none --pull=never`), `export` its root filesystem and read the tar on the host with a short Python program
(standard library only, `-I`; through `uv run --no-project --offline` when that starts a Python, else `python3`; each
candidate is probed with `-c pass`). The reader caps its own address space at 1 GiB, the data it reads per wanted member at
16 MiB, GNU long-name and pax headers at 64 KiB, names and link targets at 4096 bytes and the member count at 500000, and
fails with a named reason above any of them. An image that is not already in the local store is a FAIL. No kubeconfig, credential or secret is read
or mounted. Each run is bounded by 60 s, the same bound as the D2 X5 exec (`--timeout 60`), which covers the probe's two 15 s
connect timeouts. Output is one PASS/FAIL/SKIP/INFO line per check, every check id is unique, and the PASS/FAIL/SKIP totals
count check lines; exit 1 on any FAIL.

| Id | Check |
|---|---|
| C0a, C0b | image, and `--base`, present locally |
| E1a | config user `1000:1000` |
| E1b | runtime `id -u`/`id -g` 1000/1000 |
| E2a | entrypoint is the EXP-006 tini entrypoint |
| E2b | entrypoint, cmd and user equal the base's |
| E3a, E3b | sha256 of `/usr/local/bin/counter.sh` and `/usr/local/bin/exp006-entrypoint` equal `experiments/exp-006/exec-image/counter.sh` and `entrypoint.sh` |
| E3c | those two plus `/etc/passwd`, `/etc/group` equal the base's |
| E4 | every base layer diff-id is preserved as a prefix of the image's layers |
| E5a–E5d | each of the four pins is installed (dpkg) at its Containerfile version and listed in the manifest |
| E5e | the manifest lists exactly the four pins |
| E5f | no base package changed or removed |
| E5g | the packages added on top of the base are exactly the four pins and equal the manifest |
| E6a, E6b | the default entrypoint (tini, exp006-entrypoint) fails closed without the SSH Secret, with the same rc and message as the base |
| E7 | image `Env` is present (non-empty) and names no key, token or secret |
| E8b | `ldconfig -p` of the image differs from the base's only by added `libexpat` entries (gates the `/etc/ld.so.cache` change in E8) |
| E8 | every path the added layer adds, removes or changes is allowed by the rules below; both exports must be read to the end |
| E9 | `md5sum -c --strict` of each pin's files against its dpkg `.md5sums`. A file is skipped only if it is absent from disk AND matches the image's own dpkg `path-exclude` patterns and no `path-include` pattern; every skipped path must lie under `/usr/share/{doc,man,info,locale,lintian}/`, and the number skipped per pin must equal the pinned count (libexpat1 3, libpython3.13-minimal 3, python3-minimal 5, python3.13-minimal 4). Skipped paths are saved as `e9-skipped.tsv` |
| E10 | each pin's conffiles (dpkg status `Conffiles:` hashes, at least `/etc/python3.13/sitecustomize.py`) are unmodified |
| E11 | from the export (no image code): the sha256 of each pin's `.list` and `.md5sums` and of the conffile `/etc/python3.13/sitecustomize.py` equals the pinned value, and the non-directory `.list` entries without a `.md5sums` line are exactly the eight pinned ones with their types and symlink targets (five symlinks, the conffile, one path-excluded man-page symlink). Observed values are saved as `e11-observed.txt` |
| T1 | `counter.sh /tmp/out` (the S-B argv form) writes `identity`: pid, start equal to the live `/proc/<pid>/stat` starttime, 16-hex nonce |
| T2a | while it runs, `/proc/<pid>/exe` is `/usr/bin/bash` and argv[1] is `/usr/local/bin/counter.sh` (E1 `E1_EXE_COUNTER`) |
| T2b | the counter process uid is 1000 |
| T3 | over about 15 s (`LOG_WINDOW_S=16`), `COUNT n=` is 1, 2, 3, ... with no gap and at least 13 ticks; any other line fails |
| T4 | every tick interval within 0.95 to 1.20 s and the median within 0.99 to 1.05 s; min, median and max reported. The interval that ends just after the `mark` input is shorter by design and is reported separately |
| T5 | `mark <word>` on stdin produces exactly one `ACK <word> pid= start= nonce= n=` line carrying the identity values |
| P1 | `command -v python3` under `sh` is `/usr/bin/python3` |
| P2a | `readlink -f` of it and `/proc/self/exe` of a running `python3 -I` are equal and match the binary field that `d2_policy_verdict` accepts (`[^ ]*/python3[0-9.]*`; Stage C observed `/usr/bin/python3.13(0)`) |
| P2c (INFO) | shape only: synthetic DENIED records built with that path, parsed by `d2_policy_verdict`. The records are made by the script, so this shows only that the path fits the parser's pattern |
| P2b | `python3 --version` matches the python3.13 pin |
| P3 | the X5 code, extracted verbatim from `lib-d2.sh` at run time, run as `sh -c "python3 -I -c '<code>'"`: `d2_x5_verdict` on the workload (kubectl) boundary is `pass`. The mediated-boundary verdict is INFO (P3m) |
| P4 | the same code in the argv form `python3 -I -c <code>` (how `openshell sandbox exec` passes it) is well formed by the same rules |
| P5 | the E1 preflight script prints exactly `python3=present` |
| S1 | size delta against `--base` (INFO) |

**E8 rules.** E8 lists the whole root filesystem of the base and of the image from their exports (type, mode, owner, size,
mtime in whole seconds and link target of every path; a directory's mtime is not compared because it changes whenever an
entry is added below it; a tar hard link is listed as a regular file with its target's size) and compares them path by path.
It leaves out `/proc`, `/sys`, `/dev`, `/run/secrets` and the files an engine adds per container (`/etc/hosts`,
`/etc/hostname`, `/etc/resolv.conf`, `/run/.containerenv`, `/.dockerenv`); `/tmp` is now included. The skip is symmetric (the
same paths are left out of both listings), so it is a coverage limit: a layer that adds or changes something below `/proc`,
`/sys`, `/dev` or `/run/secrets`, or one of those five files, is not seen by E8. **`/etc/mtab` (since run 47838397641):**
Docker's init layer unlinks `/etc/mtab` and recreates it at every `create` as a symlink to `/proc/mounts`, with the create
time as its mtime. The listing therefore prints exactly a symlink `/etc/mtab` -> `/proc/mounts` with `-` in place of its
mtime, and E8 records whether each export had it. Its type, mode, owner and target are still compared, and any other
`/etc/mtab` row is compared in full, mtime included. Under Docker the image's own `/etc/mtab` never reaches the export, so E8
cannot see a layer that changes it. That is an engine limit that predates this fix. Under podman, which exports the image's own
`../proc/self/mounts`, E8 compares it in full (mutants `mtab-retarget` and `mtab-docker-form`), so the agent-side podman gate
covers it. A failed create or export,
a stream that ends before the last member's data and the end-of-archive blocks, or any row without exactly seven fields fails
E8. The dpkg-owned set comes from the same export (each pin's `.list`), and E11 pins those `.list` files.

| Differing path | Allowed only when |
|---|---|
| removed (in the base, not in the image) | never |
| modified (in both, any field differs) | it is one of the exact package-manager state files below, or `/etc/ld.so.cache` with E8b passing. A pre-existing base path is never allowed to change because a pin's dpkg list names it (a chmod of `/usr/bin` is an offender) |
| added (image only) | it is dpkg-listed by one of the four pins; or a `__pycache__` directory under `/usr/lib/python3.13/` or `/usr/share/python3/`; or a file `<dir>/__pycache__/<name>.cpython-313[.opt-1\|.opt-2].pyc` under those roots whose source `<dir>/<name>.py` is dpkg-listed by a pin or exists unchanged in both listings (postinst `py_compile` and `py3compile`); or the directories `/usr/local/lib/python3.13` and `.../dist-packages` (python3.13-minimal postinst); or the directory `/var/lib/python` and the **empty** file `/var/lib/python/python3.13_installed` (python3.13-minimal preinst, observed on the first real build); or `/usr/share/exp009-counter-manifest.txt`; or an exact state file below; or `/var/lib/dpkg/info/<pin>[:amd64].{list,md5sums,postinst,preinst,prerm,postrm,triggers,shlibs,symbols,conffiles}` |

Exact package-manager state files (added or modified), the names the real build was observed to change (the saved E8 listing
of the 2026-12-05 run, `e8-differing.txt`): `/var/lib/dpkg/{status,status-old,lock,triggers/Lock}`,
`/var/lib/apt/extended_states`, `/var/cache/ldconfig/aux-cache`, `/var/log/dpkg.log`,
`/var/log/apt/{history.log,term.log,eipp.log.xz}`. The run also changed `/etc/ld.so.cache` (gated by E8b) and added the pins'
own files. Names that were allowed before but not observed (`lock-frontend`, `info/format`, `archives/lock`, `pkgcache.bin`,
`srcpkgcache.bin`, the debconf `.dat` files, any other `triggers/` file) are now offenders; a later build that touches one
of them gets it back only by exact name after review. `VALIDATE_KEEP_DIR=<dir>` saves both listings, `e8-differing.txt`,
`e8-offenders.tsv`, the two `ldconfig -p` outputs, `e9-skipped.tsv` and `e11-observed.txt`.

**Integrity (E9, E10, E11) and its limits.** E9 and E10 check the pins' files against the hashes dpkg recorded, and E11 pins
those records and the files no hash covers, from the export: a layer that appends a path to a pin's `.list` (which E8 would
otherwise accept as dpkg-owned), rewrites a `.md5sums`, retargets one of the five symlinks, or changes the conffile together
with its hash in `/var/lib/dpkg/status` changes a pinned value. The `.list`/`.md5sums` values and the symlink targets hold only
for exactly these four package versions and go stale with the version pins; refresh them from `e11-observed.txt` of a
reviewed build. The conffile value is the sha256 of `/etc/python3.13/sitecustomize.py` in the data archive of
`libpython3.13-minimal_3.13.5-2+deb13u5_amd64.deb` (155 bytes; the package whose `.list` and `conffiles` name it), so it does
not depend on the built image. Remaining limits: E9 and E10 run `md5sum` and `dpkg-query` inside the image (image code), and
E8b trusts the image's own `ldconfig -p`.

**E8 listing method.** An earlier revision listed the filesystem by running `find` inside the image as uid 0, which needed
`DAC_READ_SEARCH` for apt's `_apt`-owned 0700 `archives/partial`. That ran image code with a capability that also allows
`open_by_handle_at`, and a modified image could have printed a false listing. The export method runs no image code and needs
no capability.

**What P3/P4 do not show.** Under `--network=none` there is no OpenShell broker. Both destinations fail in DNS
(`blocked:gaierror:<errno>`), which `d2_x5_verdict` accepts on the workload boundary and rejects on the mediated boundary
(`fail:disallowed_host-blocked-unattributed`).

**Parser source.** `d2_x5_verdict` and `d2_policy_verdict` are loaded **only** from the repo's `lib-d2.sh`
(`experiments/exp-008/stage-d/d2/lib-d2.sh`); validate.sh has no embedded copy and makes no git call. If that file is missing or
lacks either function, `--self-test` FAILs "D2 parser loads" and "D2 parser text equals the drift pin" (with no `lib-d2.sh` at all, also the
X5 extraction and the WXS form checks), and the image run FAILs P3 (and P2c when python3 is found); nothing is skipped. Image mode
enforces the same drift pin before it uses the parser (`parser_ready`: load, then pin), so P2c and P3 FAIL with
"parser unusable: drift: re-review the parser and update the pin" for a modified parser, with no need to run `--self-test` first. A drift pin,
`D2_PARSER_SHA256`, is the sha256 of exactly the text validate.sh extracts (`D2_PROBE_DESTS`, `D2_WINDOW_TOL_S` without
`readonly`, then both functions), taken from `lib-d2.sh` at main commit `c42bfe6c0ea055777050de8abd0316580b030f67` (the PR #68
squash). `--self-test` reports `PASS X0 D2 parser text equals the drift pin` when equal and `FAIL ... drift: re-review the parser
and update the pin` otherwise. A later change to those functions therefore needs a re-review here and a pin update. (Before the
2026-12-05 reconciliation, validate.sh carried a verbatim copy from the PR #68 branch head `c45def3`; see Results.)

**Tolerance rationale.** `counter.sh` waits `read -t 1` per loop and otherwise runs only shell builtins, so an idle interval is
1 s plus a few ms. Below 0.95 s means the loop is not waiting; for example, stdin at EOF makes `read` return at once and the
counter spins. validate.sh therefore holds stdin open through a FIFO for the whole window. The 1.20 s ceiling allows scheduler
jitter on a shared runner and stays inside the E1 S-B gate's 3-period window.

### Not verified offline (by validate.sh or anything here)

- How `python3` resolves through the **sandbox's own exec PATH** under `openshell sandbox exec` (P1 checks the image's
  default PATH under `sh`, as `kubectl exec ... sh -c` uses it).
- The **PID and session context under OpenShell exec**. validate.sh runs `counter.sh` as PID 1 of a plain container; in S-B
  it runs under the OpenShell supervisor, with a different PID, parent and session.
- The **mediated result** `blocked:PermissionError:13` from OpenShell's broker, and the **OCSF decision record** with its binary
  field as OpenShell actually writes it for this image (P2a/P2c check only the path's shape).
- The **Kata/OpenShell spawn** of this image: sandbox creation, the runtime class, and the image pull by the cluster.

## Local build and validation (the owner's next step)

From the repository root. The build pulls the public base by digest (podman's default `--pull=missing`); validate.sh never pulls.

```
podman build -f experiments/exp-009/counter-image/Containerfile -t localhost/exp009-counter:local experiments/exp-009/counter-image

# negative control: the base itself, no --base. Expected: E1a-E3b, E6a, E7 and T1-T5 PASS;
# E5a-E5e, E9 (no pin md5sums), E10 (no pin conffiles), E11 (no pin dpkg files) and P1-P5 FAIL; the base-relative checks SKIP; exit 1
experiments/exp-009/counter-image/validate.sh ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16

# the variant against the base. Expected: every check PASS; exit 0
VALIDATE_KEEP_DIR=<scratch dir>/e8 experiments/exp-009/counter-image/validate.sh --base ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16 localhost/exp009-counter:local

# negative controls (builds twenty-two localhost/exp009-mut-*:local images FROM the variant with --pull=never --network=none,
# validates each against the base, removes them at the end; outputs and E8 files kept in OUT_DIR). Expected: PASS 22 / FAIL 0
OUT_DIR=<scratch dir> experiments/exp-009/counter-image/tests/mutation-controls.sh
```

The `apt-cache policy` output in the build log shows the candidate versions. A pin mismatch stops the build at `apt-get install`.
A local podman build and the CI docker build produce **different digests**. Only the digest that the workflow pushes, and that
then passes validate.sh as published, is a pin.

## Results

Local validation by the orchestrating agent on 2026-12-05 (UTC), on a Fedora 44 workstation running podman 5.8.9. The build pulled the
base anonymously by digest. Every `validate.sh` container ran with `--network=none --pull=never`. A local build id is **not** a
publication digest: only the digest that the owner-dispatched workflow pushes may be pinned.

These values are from the current revision (`897f76d` onward). The Containerfile is unchanged since `f05d8d7`. E8 and E11 use
the `create` + `export` listing (no image code), and E11 pins the conffile's sha256 and the symlink targets. PASS/FAIL/SKIP
figures count recorded check **lines**, not unique ids. Earlier results are superseded:
- `7a2902b`: variant 28/0/0, base 14/7/4;
- `f05d8d7`: variant 33/0/0, base 14/11/7, 7 mutants;
- `1ab9ebb`: variant 36/0/0, base 14/13/8, 13 mutants;
- `7ce47ba`: variant 37/0/0, base 14/14/8, 18 mutants.

**Real-run fixes to the exact E8 and E9 (2026-12-05).** Their first run on the real build failed the clean variant for two
validator reasons. Neither was an image problem.
- E8: `find` could not enter `/var/cache/apt/archives/partial` (owner `_apt`, mode 0700), because the listing runs as uid 0
  with all capabilities dropped. E8 failed closed on find's non-zero status, as designed. The listing run then added back only
  `DAC_READ_SEARCH`; with that, find exited 0 in both listings and there were 0 offenders. (The next revision replaced this
  listing with `export`, see "E8 listing method".)
  None of the derived state-file names had to be added.
- E9: dpkg keeps path-excluded files in a package's `.list` and `.md5sums` but never writes them. The earlier assumption that
  they drop out of `.list` was wrong, so `md5sum -c` failed on missing `/usr/share/doc` files. E9 now skips a file only when
  it is absent from disk AND matches one of the image's own `path-exclude` patterns and no `path-include` pattern. It reports
  `excluded-absent <n>` per pin. A missing file outside the exclusions still FAILs.

**E8 finding on the first real build.** The first run of E8 on a real build flagged two paths the package-derived allowlist had
not foreseen: the directory `/var/lib/python` and the empty file `/var/lib/python/python3.13_installed`. `python3.13-minimal.preinst`
line 9 creates the file with `touch`. The postinst removes it only when `bc=yes`, and the packaged postinst hard-codes `bc=no`.
The allowlist now admits exactly these two paths, and the file only when it is empty (size 0). Self-test cases cover the empty
marker (allowed), a non-empty marker and another file under `/var/lib/python` (both offenders).

| Item | Value |
|---|---|
| Date, host, podman version | 2026-12-05T18:55Z (validation) and 18:5xZ (mutants), Fedora 44 workstation, podman 5.8.9 |
| Base image id (local) | `c295a1ecad26` (pulled by digest `sha256:9c8fc9d0…7a16`) |
| Local image id | `f76111acaba3` (local build only; not a pin) |
| Manifest (`/usr/share/exp009-counter-manifest.txt`) | exactly the four pins: `libexpat1=2.9.0-1~deb13u1`, `libpython3.13-minimal=3.13.5-2+deb13u5`, `python3-minimal=3.13.5-1`, `python3.13-minimal=3.13.5-2+deb13u5` |
| Base layers / image layers | 6 / 7 (+1); every base layer is preserved as a prefix (E4) |
| E8 added-layer paths | `create` + `export` listings read on the host (no image code): base 4371, image 5047 paths; 687 differing paths, 0 offenders |
| E11 dpkg database pins | sha256 of the eight `.list`/`.md5sums` files and of `/etc/python3.13/sitecustomize.py` (9 files), and the exact 8 unhashed `.list` entries with their symlink targets, match the pins |
| E8b, E9, E10 | ldconfig differs only by `libexpat.so.1` and `libexpatw.so.1`. md5sums: libexpat1 3/6, libpython3.13-minimal 289/292, python3-minimal 10/15, python3.13-minimal 4/8 checked and OK; the remaining 3, 3, 5 and 4 are absent `path-exclude`d docs. Conffile `/etc/python3.13/sitecustomize.py` unmodified. |
| Size delta | +19,183,922 B (18.3 MiB; podman local sizes) |
| Negative control (base): PASS / FAIL / SKIP, failing ids | 14 / 14 / 8 check lines, exit 1. Failing: E5a–E5e, E9, E10, E11 (no pins installed), P1, P2a, P2b, P3, P4, P5. Every other E check and every T check PASS; base-relative checks SKIP. |
| Variant: PASS / FAIL / SKIP | 37 / 0 / 0 check lines, exit 0 |
| T4 interval min / median / max (s) | 1.0008 / 1.0011 / 1.0016 over 16 intervals |
| T2 executable identity | `exe=/usr/bin/bash`, `argv1=/usr/local/bin/counter.sh`, uid 1000; counter.sh and entrypoint sha256 equal the EXP-006 repo copies and the base |
| P2 python3 | `/usr/bin/python3` resolves to `/usr/bin/python3.13` (realpath equals `/proc/self/exe`); Python 3.13.5 |
| P3 X5 output (workload form) | `probe_key_form=absent disallowed_host=blocked:gaierror:-3 anthropic_from_python=blocked:gaierror:-3`. `d2_x5_verdict` passes on the kubectl boundary. The mediated `blocked:PermissionError:13` result and its OCSF record can only be shown live. |
| Mutation controls (`tests/mutation-controls.sh`) | PASS 20 / FAIL 0, and no mutant image or container left. Each mutant's FAIL ids equal the expected set exactly, and every E8 mutant's offenders equal the expected paths: control (none); counter-byte (E3a E3c E8: `/usr/local/bin/counter.sh`); counter-tick (E3a E3c E8 T3 T4); extra-file (E8: `/usr/bin/exp009-extra`); user-root (E1a E1b E2b T2b); entrypoint (E2a E2b E6a E6b); extra-pkg (E5g E8); pyc-planted (E8: orphan and wrong-version pyc); base-modified (E8: `/usr/bin`, `/usr/bin/tmux`); etc-new (E8: `/etc/exp009-extra`); state-drop (E8: `/var/lib/dpkg/info/evil.postinst`, `/var/lib/apt/evil`); conffile (E10 E11); excluded-recreated (E9); owned-modified (E9: a real installed `.py`); delete-pinned (E9); hide-exclude (E8 `/etc/dpkg/dpkg.cfg.d/exp009-hide`, E9); empty-md5sums (E9 E11); list-append (E11); symlink-retarget (E11: `/usr/bin/py3versions` repointed); conffile-and-status (E11 only: sitecustomize.py changed and its dpkg `status` hash rewritten, so E10 passes). |
| Published digest (after the workflow) | `herdrnetes-exec` digest `sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c` (tag `exp009-counter-py1`, run 47838397641, 2026-12-07). **Not validated, not pinned** |
| validate.sh against the published digest (hard gate before any pin) | Workflow step 7: **FAIL**, PASS 36 / FAIL 1 / SKIP 0 (E8: `modified l /etc/mtab`). The verdict stays DO NOT PIN. See "Publication run 47838397641" |

Offline checks on the current revision (Fedora 44, shellcheck 0.11.0, pyyaml through `uv --offline`): `tests/run.sh`
`PASS 79 / FAIL 0 / SKIP 0`; `validate.sh --self-test` `PASS 41 / FAIL 0 / SKIP 1`, including the export reader on a tar built from a
scratch tree (symlink with its target, hard link, escaped tab, left-out paths, `.list` sha256, an extra hashed file, unhashed
entries, a stream cut short, a wanted member above the size cap and an oversized long-name header). The SKIP is the repo-copy
parser comparison, because this `main` predates PR #68; the comparison against git object `c45def3` passed). Deliberate mutations of scratch copies,
each caught by `tests/run.sh` and not committed: base by tag, a wildcard python3 pin, an added `push` trigger, login before
validation, a disabled SOURCE_SHA check, an added ENTRYPOINT, a removed `refs/heads/main` check, a removed ancestry check, a
tag check that accepts any error, and `set -eu` without pipefail in the push steps. The re-validate step is also executed
against `docker` and `validate.sh` stand-ins: it ends with VALIDATED only when the store is empty after the prune, the id and
layers match and validate.sh passes.

**Parser reconciliation with merged PR #68 (2026-12-05, agent-generated; the owner still reviews it).** The rounds above ran with an
embedded copy of the parser and are kept as history. After PR #68 was squash-merged (`c42bfe6`), the embedded copy and its git-object
comparison were removed and the parser is loaded only from the repo's `lib-d2.sh` (see "Parser source").
- Facts checked first: the embedded copy was byte-identical to the extracted functions in the repo's `lib-d2.sh` at `c42bfe6`
  (`--self-test` PASS), and to git object `c45def3` (PASS). The whole `lib-d2.sh` at `c45def3` equals the file at `c42bfe6`
  (same sha256 `39b223e8...ad9`), so the squash changed none of these functions. `c45def3` is not an ancestor of main, so the
  git-object check could only SKIP in a fresh clone of main.
- Drift pin: `D2_PARSER_SHA256=26c9557886fb0f64278a457286e046de0ffbfbd6fb91ec0f60363bafd184495a`, from `lib-d2.sh` at `c42bfe6`.
- Check changes (ids stable): the X0 checks "embedded parser equals repo lib-d2.sh" and "... equals git object c45def3" are replaced
  by one, "D2 parser text equals the drift pin". The X0 "D2 parser source" INFO remains ("repo lib-d2.sh"). The "D2 parser loads"
  check now FAILs when a function is missing (before, the embedded copy would have been used silently). Image-mode ids are unchanged.
- Counts: `validate.sh --self-test` `PASS 41 / FAIL 0 / SKIP 0` (this worktree before the change: 42 / 0 / 0, i.e. two comparisons
  replaced by one pin check; in this round's `main` clone the git-object check would have been a SKIP). `tests/run.sh` `PASS 86 / FAIL 0 / SKIP 0`
  (was 79; +7: unmodified scratch lib-d2.sh passes with the pin PASS; scratch copy really differs; modified parser text gives the
  drift FAIL; missing `d2_x5_verdict` and missing `d2_policy_verdict` each FAIL on parser load and pin with no SKIP; no embedded
  copy, git-object comparison or `VALIDATE_GIT` remains; the pin is a sha256 naming the `c42bfe6` commit). `VALIDATE_GIT` is gone
  from `tests/run.sh`. The scratch tests copy validate.sh and lib-d2.sh into a temporary tree; the real exp-008 file is not edited.
- Local validation of `localhost/exp009-counter:local` (image id `f76111acaba3`, unchanged Containerfile) against the local EXP-006
  base digest image, no pull: variant `PASS 37 / FAIL 0 / SKIP 0`, exit 0; base negative control (no `--base`) `PASS 14 / FAIL 14 / SKIP 8`, exit 1,
  failing ids as before (E5a-E5e, E9, E10, E11, P1, P2a, P2b, P3, P4, P5). `tests/mutation-controls.sh` was not re-run in that commit; it was re-run after the review fixes below (PASS 20 / FAIL 0).
- Review fixes the same day (SF1, SF2). SF1: image mode did not enforce the pin; a loosened `d2_x5_verdict` in the checkout (for
  example `echo pass`) would still let P3 and P4 PASS on a manual run. P2c and P3 now require `parser_ready` (load and pin). On a
  modified parser they FAIL "parser unusable: drift: re-review the parser and update the pin"; with a function or the file missing
  they FAIL "parser unusable: D2 parser not loadable ..." (P3 names the X5 extraction when that is what failed). P2c is a new
  FAIL id, raised only when python3 is found and the parser is unusable; with an intact parser the check lines are unchanged.
  SF2: `tests/run.sh` asserts the exact FAIL lines for the missing-function and missing-file cases, and exercises image mode
  without a container engine through a stub `podman` that answers only the python3 and X5 probes (the other checks FAIL there, and
  only the P2c and P3 lines are asserted): intact parser (P2c INFO, P3 PASS), loosened parser, missing `d2_policy_verdict`, no
  `lib-d2.sh`. Removing the guard from P3 makes the loosened-parser test fail (checked). `tests/run.sh` `PASS 92 / FAIL 0 / SKIP 0`
  (79 originally, 86 after the first reconciliation commit); `--self-test` 41 / 0 / 0; variant 37 / 0 / 0; base negative control
  14 / 14 / 8 with the same failing ids. `tests/mutation-controls.sh` (run after the guard was added, since image-mode P checks changed): `PASS 20 / FAIL 0`, each mutant's FAIL ids unchanged.
- The proposed workflow is unchanged: it checks out `SOURCE_SHA`, runs `validate.sh --self-test` and validate.sh on the images, and
  needs `experiments/exp-008/stage-d/d2/lib-d2.sh` (present on main since `c42bfe6`). Nothing there referenced the removed pin.

## Publication (owner-operated)

Model: the EXP-006 workflows (`experiments/exp-006/exec-image/proposed-workflow-exp006-exec-image.yml`). The workflow's steps,
in order:

1. refuse any dispatch ref but `refs/heads/main`, and a `SOURCE_SHA` that is not 40-hex (the placeholder fails here);
2. check out `SOURCE_SHA` with full history, verify HEAD equals it, fetch `main` anonymously and require
   `git merge-base --is-ancestor "$SOURCE_SHA" <main>`;
3. verify that the Containerfile's base pin equals `BASE_IMAGE`, and pull the public base anonymously by digest;
4. build, then run `validate.sh --self-test` and `validate.sh --engine docker --base` on the build, and record its image id and layers;
5. check anonymously that `exp009-counter-py1` does not exist yet (any answer other than the registry's not-found fails);
6. log in to GHCR with `GITHUB_TOKEN`, push the tag (`set -o pipefail`), and write the digest to the job summary, marked
   "not yet validated as published";
7. log out; remove the local tag, the built image and the base, then `docker system prune -af` and `docker builder prune -af`,
   and fail unless the local image store is empty; pull the base and the pushed **digest** anonymously, so that every layer
   comes from the registry; require its image id and layers to equal the values recorded from the validated build before the
   prune; run `validate.sh --engine docker --base` on it; append that table and the `VALIDATED` line to the job summary.

The job summary is default-negative: the push step writes "DO NOT PIN: published digest not yet validated", and only a
successful step 7 appends "VALIDATED: `<digest>` ... Safe to pin after owner review". A failure anywhere in step 7 leaves the
summary at DO NOT PIN.

The workflow has `workflow_dispatch` as its only trigger, `contents: read` and `packages: write` permissions, no `if:` and no
other secret. The agent token has no `workflow` scope; the owner installs and dispatches it.

**Hard gate.** No consumer, E1 included, may pin the published digest until `validate.sh` against **that digest** has passed:
in step 7 of the workflow and again locally (approval step 7 below). A digest that was pushed but failed re-validation is
recorded as such and never pinned.

**Before choosing `SOURCE_SHA` (parser).** PR #68 is merged (`c42bfe6`) and the embedded parser copy has been dropped (2026-12-05,
see Results): validate.sh loads the parser from the repo's `lib-d2.sh` and checks it against the drift pin. At the commit chosen
as `SOURCE_SHA`, `validate.sh --self-test` must pass, including `PASS X0 D2 parser text equals the drift pin`. If a later change
to `lib-d2.sh` makes it FAIL, the parser must be re-reviewed and the pin updated before that commit is used.

### Owner publication approval request (copy and paste)

```
Owner publication approval request: EXP-009 counter image variant (OD-9f; issues #79, #70)

Builds:  ghcr.io/jlaska/herdrnetes-exec:exp009-counter-py1 (one new tag; the workflow refuses to overwrite it)
From:    experiments/exp-009/counter-image/ at SOURCE_SHA (a reviewed squash commit on main)
Base:    ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16
Adds:    python3-minimal=3.13.5-1, python3.13-minimal=3.13.5-2+deb13u5,
         libpython3.13-minimal=3.13.5-2+deb13u5, libexpat1=2.9.0-1~deb13u1 (exactly these; the build fails otherwise)

0. PR #68 is merged (c42bfe6) and the embedded parser copy was dropped by the EXP-009 parser reconciliation change (2026-12-05;
   your review of SOURCE_SHA covers it). Confirm validate.sh --self-test passes, including "D2 parser text equals the drift
   pin", at the commit chosen as SOURCE_SHA.
1. Install experiments/exp-009/counter-image/proposed-workflow-exp009-counter-image.yml as
   .github/workflows/exp009-counter-image.yml in an owner-operated commit.
2. In the installed copy, set SOURCE_SHA to the reviewed squash commit on main (full 40-hex id). The installed
   file must equal the proposed file except that one line; this must print nothing:
     diff <(grep -v '^  SOURCE_SHA: ' experiments/exp-009/counter-image/proposed-workflow-exp009-counter-image.yml) \
          <(grep -v '^  SOURCE_SHA: ' .github/workflows/exp009-counter-image.yml)
3. Dispatch exp009-counter-image (workflow_dispatch) on main.
4. Set or confirm the GHCR package herdrnetes-exec visibility PUBLIC in its package settings, as for exp006.
5. Record from the job summary: source SHA, workflow commit, run id, the digest
   ghcr.io/jlaska/herdrnetes-exec@sha256:<digest>, the manifest, and both validate.sh tables
   (local build, and published digest re-validated).
6. Disable or remove the workflow after the run (gh workflow disable exp009-counter-image, or an owner commit
   that deletes .github/workflows/exp009-counter-image.yml).
7. Pull the published digest and the base, then run (must exit 0 before any pin):
   experiments/exp-009/counter-image/validate.sh \
     --base ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16 \
     ghcr.io/jlaska/herdrnetes-exec@sha256:<digest>

This approval does NOT authorize: E1 consuming the image; any consumer pin change (sandbox-counter.env, E1 or any
other); any other tag or package; any visibility change other than setting herdrnetes-exec PUBLIC; any live,
cluster or sandbox run. Each of those needs its own reviewed change.

Decision: approve / decline: ________   SOURCE_SHA: ________________________________________   Date: ________
```

## Publication run 47838397641 (2026-12-07): post-publication E8 failure

*Agent-generated, offline analysis. The run's verdict is preserved: **DO NOT PIN**. Nothing here re-validates, pins or
republishes the digest.*

**Observed (owner-dispatched run, workflow `exp009-counter-image` installed at `95c695e`, `SOURCE_SHA` `d7cfc4d`, job 146695309268,
Docker 28.0.4, runner image ubuntu-24.04 20261129.29.1):**
- Build, `validate.sh --self-test` (41/0/0) and `validate.sh --engine docker --base` on the local build: **PASS 37 / FAIL 0 / SKIP 0**
  (E8: 687 differing paths, offenders 0). Validated image id `sha256:00b36b64738b354a8355891bce8f6f0e409ed27db5e982dbcd9a0b8bedb36ac3`.
- Tag check (free), login, push: `exp009-counter-py1` -> `sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c`.
- Step 7, after an emptied store and anonymous pulls by digest: the image id and layers equal the validated build's. validate.sh
  on the digest: **PASS 36 / FAIL 1 / SKIP 0**. The only failure is E8, 688 differing paths, `offenders 1: modified l /etc/mtab`.
  The job failed and the summary stayed at DO NOT PIN, as designed.

**Root cause (FIND-105, proposed; validator defect, not an image defect).** E8 lists each `docker create`d (never started)
container's `docker export` and compares every non-directory row, symlink mtime included. Docker's init layer
(`daemon/initlayer/setup_unix.go` at moby `v28.0.4`, commit `3bfe60f8c91f`) runs at each `create`. It unlinks `/etc/mtab` and
recreates it as a symlink to `/proc/mounts`, so its mtime is that container's create time. validate.sh creates the image's
container, exports and reads it, then creates the base's, so the two rows differ whenever those creates fall in different seconds.
The pre-push run's two creates fell in the same second (687 differing paths); the post-push run's did not (688). The skip list
already left out the init layer's other paths (`/.dockerenv`, `/etc/hosts`, `/etc/hostname`, `/etc/resolv.conf`, `/dev`, `/proc`,
`/sys`), but not `/etc/mtab`.

Evidence, gathered read-only and anonymously (empty registry auth) on 2026-12-07:

| Check | Result |
|---|---|
| Manifest of the published digest (crane 0.22.1) | config digest `sha256:00b36b64…6ac3` = the validated build's image id; 7 layers, the first 6 equal to the base manifest's 6 layers |
| Every layer blob, listed with `tar -tvz` | `/etc/mtab` occurs once, in base layer 2 (`3ae54f526e55`): `etc/mtab -> ../proc/self/mounts`, 2026-11-22 09:29. The added layer `bf271f31f67e` has no `/etc/mtab` entry and no whiteout for it |
| podman 5.8.9 `create` + `export` of base and published digest | both `etc/mtab -> ../proc/self/mounts`, the layer's own row (podman does not rewrite it) |
| moby `v28.0.4` source | `"/etc/mtab": "/proc/mounts"` in `initlayer.Setup`, unlink then `os.Symlink` per container |
| `tests/docker-initlayer-emulation.sh` on the published digest (podman store, Docker init layer emulated) | pre-fix validate.sh (`d7cfc4d`) with creates in different seconds: **36 / 1 / 0, E8 `modified l /etc/mtab`** (the run reproduced); same second: 37 / 0 / 0 (the pre-push result reproduced); fixed validate.sh: 37 / 0 / 0 in both the emulation and plain podman. PASS 4 / FAIL 0 |

The image is byte-identical to the build that passed 37/0/0. E8's one offender is per-container engine state that is in no image
layer.

**Correction (this change; validate.sh only, minimal).** The export reader prints exactly one row without its mtime: a symlink
`/etc/mtab` whose target is exactly `/proc/mounts`. It also emits `__exp009_engine_mtab`, and E8's detail records
`engine-made /etc/mtab -> /proc/mounts (mtime not compared): base=y|n image=y|n`. Nothing else changes. The row keeps type, mode,
owner and target, and is still compared. Any other `/etc/mtab` row, including the image's own `../proc/self/mounts`, keeps its
mtime. No allowlist entry or skip was added. E8's other guarantees are unchanged; the limit under Docker (the engine hides the
image's own `/etc/mtab`) predates this fix and is now stated in "E8 rules".

Regression and negative controls:
- `--self-test` (now 49 checks; was 41): the reader drops the mtime only for the Docker form and flags it; `/etc/mtab ->
  ../proc/self/mounts` and another path -> `/proc/mounts` keep their mtime and are not flagged; end to end through the classifier,
  Docker-form rows from different seconds give no offender (the run 47838397641 regression). These are still offenders: the image's
  own `/etc/mtab` with a changed mtime; a retarget against a Docker-form base; `/proc/mounts` against the image's own form; a regular
  file; removal; another owner. With the reader fix reverted on a scratch copy, exactly the two positive checks FAIL (the classifier
  check names `modified l /etc/mtab`), and the six negatives still pass.
- `tests/mutation-controls.sh`: new podman mutants `mtab-retarget` (`/etc/mtab` -> `/etc/shadow`) and `mtab-docker-form`
  (`/etc/mtab` -> `/proc/mounts`, the very form whose mtime is not compared) must FAIL exactly E8 naming `/etc/mtab`.
- `tests/docker-initlayer-emulation.sh` (above).

**Verification of this change (agent, 2026-12-07, Fedora 44, podman 5.8.9, shellcheck 0.11.0; offline except the anonymous pulls
above):** `validate.sh --self-test` PASS 49 / FAIL 0 / SKIP 0; `tests/run.sh` PASS 119 / FAIL 0 / SKIP 0 (it now also lints the
proposed revalidation workflow, with 21 deliberate scratch mutations of it, each caught); `tests/mutation-controls.sh --variant
<published digest>` PASS 22 / FAIL 0, no mutant image or container left; `tests/docker-initlayer-emulation.sh` PASS 4 / FAIL 0;
the fixed validate.sh on the published digest under plain podman PASS 37 / FAIL 0 / SKIP 0. An independent review found no
blocker. Its two SHOULD-FIX findings are addressed: the gating added-layer step, and the scope of the skew evidence. None of this
is a re-validation under the publication rules. It is pre-review evidence, to be repeated at the merged commit.

**Recovery: can the existing digest be revalidated?** The README's rule ("a digest that was pushed but failed re-validation is
recorded as such and never pinned"; "a retry needs a new tag in a reviewed change") stays in force until the owner decides
otherwise. The rule protects against changing a validator until a bad image passes. Here the failing check's input is shown to
be engine state outside the image, and the digest is content-addressed and identical to what passed. Two paths, both owner
decisions:

- **A (recommended): revalidate digest `sha256:1887e03a…a57c` through a separately reviewed procedure.** (1) The owner
  reviews and squash-merges this correction. (2) The owner explicitly approves revalidation of this one digest as an exception
  to the rule above, citing FIND-105. (3) The owner installs `proposed-workflow-exp009-counter-revalidate.yml` with `SOURCE_SHA`
  set to that squash commit and dispatches it. It is read-only: `contents: read`, no login, no push, no build. It pulls both
  digests anonymously, requires the image id `00b36b64…6ac3`, and reads the added layer from `docker save` on the host. It fails if that layer has an
  `etc/mtab` member, a whiteout of it or an opaque whiteout of `etc/`, which covers the path Docker's E8 cannot see. It records
  the real engine's `/etc/mtab` rows for two base creates 2 s apart and runs the fixed validate.sh, which must give 37/0/0. Only
  then does the summary say REVALIDATED. validate.sh's own two creates may or may not fall in different seconds on the runner, so
  the skew case is shown on the real engine by the evidence step and by the emulation, not forced inside validate.sh. The layer
  gate was exercised locally on `podman save --format docker-archive`: it passes the published digest and fails a retarget
  mutant (`etc/mtab`) and a removal mutant (`etc/.wh.mtab`), both 7-layer builds FROM the base. Docker's own `save` format has
  not run it. The owner then disables it. (4) The agent
  runs the local podman gate at the merged commit, which must give 37/0/0. (5) The pin goes into #80 in a reviewed commit. No
  new image is published, and E8's guarantees on the real Docker engine are exercised.
- **B: a new tag** (for example `exp009-counter-py2`) built by the publication workflow with the corrected `SOURCE_SHA` and a
  reviewed `TAG` change. It needs a new publication approval and produces a different, not yet validated digest (the build is
  not reproducible bit for bit). The `apt` pins may also have gone stale against the live archive by then. `exp009-counter-py1`
  then stays as a recorded failed tag.

Either way the tag `exp009-counter-py1` is never overwritten. Its digest is not pinned until a gate passes on it. The
installed `exp009-counter-image` workflow should be disabled (approval step 6). A re-dispatch would stop at the tag check,
before login, because the tag now exists.

## Revalidation run 47873397314 (2026-12-07): stopped before any pull (workflow defect)

*Agent-generated, offline analysis. Nothing was pulled, validated, pinned or published by this run. Its verdict stays **DO NOT
PIN**, and run 47838397641's DO NOT PIN verdict is unchanged.*

**Owner decision (2026-12-07, recovery path A):** "Recovery path A is approved for the existing immutable image digest. Preserve
the original failed run and its DO NOT PIN verdict. This is a one-time authorization to revalidate the artifact using the corrected
validator, not a waiver of any validation gate." It covers `sha256:1887e03a…a57c` only. Owner instructions:
https://github.com/jlaska/herdrnetes/issues/79#issuecomment-7488784742.

**Observed (owner-installed at `ebb6a8b`, which equals the proposed file at `39061b9` except `SOURCE_SHA` `39061b9`; owner-dispatched
on `main`; job 146818661540; runner image ubuntu-24.04 20261129.29.1):** the source-pin, base-pin, default-verdict and host-Python steps
passed, and the prune emptied the local store. The next step, "Pull the base and the published digest", failed its first
precondition, `$RUNNER_TEMP/empty-docker-config is not empty`, before its first `docker pull`. Every later step was skipped. No image
was pulled, no image code ran, and the summary stayed at DO NOT PIN.

**Cause (workflow defect, not an image or validator defect).** The config step exported the pull config (`DOCKER_CONFIG`) before
running `docker system prune -af` and `docker builder prune -af`. On this runner, `docker builder prune` is forwarded to the buildx
plugin (Docker-Buildx 0.39.1, Docker 28.0.4, per the runner image readme). buildx keeps its own state under
`$DOCKER_CONFIG/buildx` (`util/confutil/config.go` `NewConfig`). Its store (`store/store.go` `New`) creates `instances/`, `defaults/`
and `activity/` there, and `Txn` creates `.lock`. Neither prune writes `config.json` or any credential. This is a source reading
(buildx `v0.39.1`, docker/cli `v28.0.4`); the run's log does not list the directory, so the exact entries were not observed. The
emptiness check failed closed, as designed. The build workflow (run 47838397641) never set `DOCKER_CONFIG`, so it did not meet this.

**Correction (this change; workflow and tests only; validate.sh is unchanged from `39061b9`).** The prune runs with a separate, empty,
throwaway config, `$RUNNER_TEMP/prune-docker-config`, and the step prints the names (never the content) of what the prune left
there. Only then does the step create the pull config with `mkdir` (which fails if the directory exists), check it is empty and write it to
`GITHUB_ENV`. No docker command runs with the pull config before the pull step, and that step still requires the directory to be empty.
No check is removed or relaxed. Tests (`tests/run.sh`, now PASS 129 / FAIL 0 / SKIP 0):
- a lint assertion `prune-config` (the throwaway config is exported before both prunes; the pull config is named only after them and is
  never exported; exactly two `DOCKER_CONFIG=` assignments) with five mutations, and `config-fresh` (the throwaway config is unset
  before the pull config is made; both directories are made with `mkdir`, never `-p`) with two, each caught;
- an executed regression: the config step and the pull step's preconditions, run with a docker stand-in that writes
  `buildx/.lock` into `$DOCKER_CONFIG` on a prune. The fixed step passes and records the two buildx rows. The `39061b9` step fails with
  `is not empty`, as the run did.

The same change fixes a test defect: `tests/run.sh`'s "exactly one docker save" check passed its expected value as an unquoted
`1|1`, so the shell piped `chk` into a command `1` and the check never ran (it printed `$3: unbound variable` and `1: command not found`,
which the totals did not count). Quoted, it now runs and passes. The 119 total reported for `39061b9` therefore did not include it.

**Next:** the owner reviews and squash-merges this change, then reinstalls the revalidation workflow with `SOURCE_SHA` set to its squash
commit (the installed file must again equal the proposed file except that line) and dispatches it once more under the same path A
authorization. Nothing else in path A changes: the digest, `EXPECT_ID`, the added-layer gate, the fixed validate.sh, REVALIDATED, and the
agent's local podman gate.

## Revalidation run 47888419080 (2026-12-07): REVALIDATED

*Agent-generated record of an owner-dispatched run and an agent-side gate. Run 47838397641's **DO NOT PIN** verdict and run
47873397314's stop are preserved as they are; neither is re-run, deleted or reclassified. This run validates the digest under the
owner's one-time path A authorization (quoted above). It waives no gate.*

**Run (read-only; `gh run view --log`).** Workflow `exp009-counter-revalidate`, owner-installed at `98ad5aa`, whose file equals
`proposed-workflow-exp009-counter-revalidate.yml` at `0b44804` (#83's squash commit) except line 40, `SOURCE_SHA:
0b448042cf796bb3e3c17a9594872bdd2c985098`. It was dispatched on `main` (`workflow_dispatch`), as job 146871725839 on runner image
ubuntu-24.04 20261129.29.1 with Docker 28.0.4. `validate.sh` at `0b44804` is byte-identical to `39061b9` (#82). Every step succeeded:

| Step | Observed |
|---|---|
| Throwaway prune config | left `buildx/{.lock,activity,defaults,instances}` (names only), as #83 predicted from the buildx source; the pull config was then made fresh and empty |
| Anonymous pulls by digest | base `9c8fc9d0…7a16` and `1887e03a…a57c`, 7 layers |
| Image id | `sha256:00b36b64738b354a8355891bce8f6f0e409ed27db5e982dbcd9a0b8bedb36ac3` (= `EXPECT_ID`, the id that passed before the push) |
| Added-layer gate (`docker save`, read on the host) | `69ea4cba…`: no `etc/mtab` member, no whiteout of it, no opaque whiteout of `etc/` |
| `/etc/mtab` evidence | two base creates and one image create: each `etc/mtab -> /proc/mounts`, the Docker init-layer form |
| `validate.sh --engine docker --base <EXP-006 digest> <digest>` | **PASS 37 / FAIL 0 / SKIP 0**; E8: 687 differing paths, `engine-made /etc/mtab -> /proc/mounts (mtime not compared): base=y image=y`, offenders 0 |
| Summary | `REVALIDATED: ghcr.io/jlaska/herdrnetes-exec@sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c` |

Both `exp009-counter-image` and `exp009-counter-revalidate` were `disabled_manually` afterwards.

**Agent local podman gate (2026-12-07T18:18Z, Fedora 44, podman 5.8.9, skopeo; anonymous, empty `--authfile`).** In a clean detached
checkout at `0b448042cf796bb3e3c17a9594872bdd2c985098` (0 changed files; `validate.sh` identical to `39061b9`):
- the tag `exp009-counter-py1` resolves to `sha256:1887e03a…a57c`, so it has not been overwritten;
- the raw manifest bytes hash to that digest, and the config is `sha256:00b36b64…6ac3` with 7 layers;
- after the pulls by digest, the podman image id is `00b36b64…6ac3`;
- `validate.sh --base ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d0…7a16 ghcr.io/jlaska/herdrnetes-exec@sha256:1887e03a…a57c`
  gives **PASS 37 / FAIL 0 / SKIP 0**, exit 0. E8 reports `engine-made /etc/mtab -> /proc/mounts (mtime not compared): base=n image=n`.
  Podman keeps the layer's own `../proc/self/mounts`, so the image's own `/etc/mtab` is compared here in full, mtime included. That
  covers the one path Docker's E8 cannot see.

**FIND-105 (final record): validator defect, not an image defect.** E8 compared the mtime of Docker's per-container, init-layer
`/etc/mtab -> /proc/mounts` symlink. That mtime is the `docker create` time, which is engine state outside every image layer, so
creates in different seconds produced a false offender (run 47838397641: 36/1/0). Status, by evidence:
- **Reproduced:** emulated with the pre-fix validator (`tests/docker-initlayer-emulation.sh`).
- **Corrected:** #82 (`39061b9`). Only that exact row's mtime is no longer compared. Its type, mode, owner and target still are.
- **Observed on the real engine:** run 47888419080, where Docker 28.0.4 created the Docker form for both containers
  (`base=y image=y`) and E8 found 0 offenders. This is one run on one engine version.
- **Image's own `/etc/mtab` covered:** the added-layer gate on Docker, and the full comparison under podman (the agent gate above).
- **Scope and limits:** the correction exempts only the mtime of the exact Docker form. Another engine or version that rewrites
  another path is designed to fail closed as a named E8 offender; no run has shown that case (see "Uncertain or untested").

Historical verdicts are unchanged: 47838397641 failed, and correctly so under the validator of the time. The rule ("a digest that
was pushed but failed re-validation is ... never pinned") was set aside only by the owner's explicit, one-time path A exception for
this one digest. It still applies to every other digest.

**Pin.** The digest is pinned in `experiments/exp-009/e1/k8s/sandbox-counter-e1.env` by #80, in a reviewed commit, and comes into
force only when the owner merges #80. Live use still needs separate E2 authorization.

## Pins and consumers

- **Unchanged:** the EXP-006 stage-2 counter image and its source (`experiments/exp-006/`), the EXP-006 stage-3 agent image base,
  and the D1 counter pin in `experiments/exp-008/stage-d/k8s/sandbox-counter.env`
  (`herdrnetes-exec@sha256:9c8fc9d0…7a16`). Nothing under `experiments/exp-006/`, `experiments/exp-008/` or `.github/` is
  changed by this directory. `tests/run.sh` checks the historical pins.
- **E1 pin:** the EXP-009 E1 counter pin comes **only from the digest the owner-dispatched workflow publishes**, after the hard
  gate above passes. It is never a local podman digest and never the tag. #80 pins `sha256:1887e03a…a57c` in
  `experiments/exp-009/e1/k8s/sandbox-counter-e1.env` (see "Revalidation run 47888419080").

## Uncertain or untested

- *Historical: this whole bullet, including its sub-bullets, was written before any run.* Since then, the publication run
  (47838397641) exercised the tag check, the push and the `.Id` comparison on a real runner, and the revalidation run (47888419080)
  exercised the anonymous pulls, the `.Id` check and the `docker save` layer gate (see the three run sections above). Original
  text: the workflow has not run. Its step scripts were executed offline against shell-function stand-ins for `git` and `docker`
  (`tests/run.sh`), not against GitHub, GHCR or a real docker daemon. In particular:
  - the tag check relies on `docker manifest inspect` answering a missing tag with "no such manifest" or "manifest unknown";
    any other answer fails the job closed, so an unexpected wording blocks the run rather than overwriting a tag;
  - the published-digest check compares `docker image inspect .Id` of the local build and of the pulled digest. With the
    classic docker image store both are the config digest. If the runner uses the containerd image store, `.Id` may be a
    manifest or index digest and the comparison may fail closed after the push. That is a safe failure but a wasted tag, and
    it is not pinned.
- E11's `.list` hashes come from one local podman build (the saved E8 `owned` file of 2026-12-05, split per package) and the
  `.md5sums` hashes from the four `.deb` control archives. dpkg writes `.list` deterministically for the same `.deb` and dpkg
  version, so the CI docker build is expected to match; if it does not, E11 fails before any push.
- Engine-made paths in `export`: podman 5.8.9 showed none outside the skip list (2026-12-05). Docker 28.0.4 on the runner showed one,
  `/etc/mtab` (run 47838397641, FIND-105). Real Docker 28.0.4 ran the fix in run 47888419080 (37/0/0, `base=y image=y`, offenders 0).
  Another engine version could add another such path. It would fail closed as a
  named E8 offender.
- The reader's header caps override CPython's private `TarInfo._proc_gnulong` and `_proc_pax` (present in 3.8 to 3.13). If
  a future Python renames them, the overrides are silently unused and only the 1 GiB address-space limit and the name, member
  and data caps remain.
- The two new mutants (`symlink-retarget`, `conffile-and-status`) and the changed expectation for `conffile` (now E10 E11)
  have not been built.
- E9's exclusion matching uses shell `case` patterns, where `*` also matches `/`. That is the same as dpkg's fnmatch
  without `FNM_PATHNAME`. A file that is excluded but present on disk is still checked.
- A pin at a different version (E5a–E5d) cannot be built offline and has no mutant.
- The workflow's prune and pull: on a runner with the containerd image store, `docker system prune -af` and the `.Id`
  comparison may behave differently; any difference fails closed after the push and leaves the summary at DO NOT PIN.
- The pins come from the live archive and will go stale on the next python3.13, python3-defaults or expat update. If the
  owner's build or the CI dispatch fails at `apt-get install`, re-read the index and re-review the pins.
- The `InRelease` signatures were not verified; the index hashes matched the unsigned `InRelease` text that was fetched. The
  base's apt sources use `http://deb.debian.org` (seen in the build log); apt verifies the archive signatures itself.
- T4's tolerance (0.95 to 1.20 s per interval) is reasoned from `counter.sh`. The local runs observed 1.0004 to 1.0016 s; it is
  not measured on a GitHub runner.
- Docker on the runner may use the containerd image store, where `.Size` is reported differently from podman. S1 is a record
  only, not a gate.
