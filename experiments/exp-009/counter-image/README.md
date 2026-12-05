# EXP-009 counter image variant (python3-minimal)

> **Status: proposal, agent-generated.** Built and validated locally only (results below); nothing has been pushed. The
> proposed workflow is an inactive copy. Publication happens only through the owner-installed, owner-dispatched workflow
> below. ADR-0001 and the requirements are unchanged.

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
| `proposed-workflow-exp009-counter-image.yml` | INACTIVE copy of the owner-dispatched build, validate, push and re-validate workflow. |
| `tests/run.sh` | Offline lint of the files here: pins, workflow order and fail-closed steps (executed against shell-function stand-ins for `git` and `docker`), historical pins, hygiene. Runs no container. |
| `tests/mutation-controls.sh` | Negative controls: builds seven scratch variants FROM the local variant (`--pull=never --network=none`) and asserts the FAIL ids validate.sh must report. Builds images, so it is not part of `tests/run.sh`. |

## validate.sh

```
validate.sh [--engine podman|docker] [--base <base-ref>] <image-ref>
validate.sh --self-test
```

Every container runs with `--network=none --pull=never --cap-drop=ALL --security-opt=no-new-privileges` and a tmpfs `/tmp`.
All but the E8 file listing also run with `--read-only` as the image's own user; the E8 listing runs as uid 0 without
`--read-only` (see E8). An image that is not already in the local store is a FAIL. No kubeconfig, credential or secret is read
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
| E8 | every path the added layer adds, removes or changes is on the allowlist below |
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

**E8 allowlist.** E8 lists the whole root filesystem of the base and of the image (type, mode, owner, size, mtime and link target
of every path; a directory's mtime is not compared because it changes whenever an entry is added below it) and classifies every
path that differs. The listing runs as uid 0 so root-only directories are included, and without `--read-only` because podman's
`--read-only` also mounts tmpfs over `/run` and `/var/tmp`. It skips `/proc`, `/sys`, `/dev`, `/tmp` and the files the engine
creates per container (`/etc/hosts`, `/etc/hostname`, `/etc/resolv.conf`, `/run/.containerenv`, `/run/secrets`, `/.dockerenv`).
A differing path is allowed only when it is:

| Allowed | Why |
|---|---|
| listed by dpkg for one of the four pinned packages (`/var/lib/dpkg/info/<pkg>[:arch].list` in the image) | the packages' own files: `/usr/bin`, `/usr/lib/python3.13`, `/usr/lib/x86_64-linux-gnu`, `/usr/lib/binfmt.d`, `/usr/share/{doc,man,lintian,binfmts,python3}`, `/etc/python3.13/sitecustomize.py` |
| a `__pycache__` path under `/usr/lib/python3.13/` or `/usr/share/python3/` | bytecode compiled by the `python3.13-minimal` postinst (`py_compile`) and the `python3-minimal` postinst (`py3compile`) |
| the directories `/usr/local/lib/python3.13` and `/usr/local/lib/python3.13/dist-packages` (directories only) | created empty by the `python3.13-minimal` postinst |
| `/usr/share/exp009-counter-manifest.txt` | written by the Containerfile's RUN |
| `/var/lib/dpkg/`, `/var/lib/apt/`, `/var/cache/apt/`, `/var/cache/debconf/`, `/var/log/apt/`, `/var/log/dpkg.log` | package-manager state and logs of the install |
| `/etc/ld.so.cache`, `/var/cache/ldconfig/` | the `ldconfig` trigger that `libexpat1` activates |

This is narrower than allowing all of `/usr` or `/etc`: a changed `/usr/local/bin/counter.sh`, a new file in `/usr/bin` that no
pin lists, or any other change to `/etc` is an offender. The allowlist comes from the four `.deb` files and their maintainer
scripts. It has **not yet** been run against a real build; if E8 reports an offender on the clean variant, the offender list in
the output says which path, and the allowlist (or the image) needs review, not a silent widening.

**What P3/P4 do not show.** Under `--network=none` there is no OpenShell broker. Both destinations fail in DNS
(`blocked:gaierror:<errno>`), which `d2_x5_verdict` accepts on the workload boundary and rejects on the mediated boundary
(`fail:disallowed_host-blocked-unattributed`).

**Parser source.** `d2_x5_verdict` and `d2_policy_verdict` are taken from the repo's `lib-d2.sh` when it defines them. The `main`
this branch starts from (`65d3638`) predates PR #68, so validate.sh carries a verbatim copy from `c45def3` (PR #68). `--self-test`
checks that copy byte for byte against the repo's `lib-d2.sh` when it has the functions, and against git object `c45def3`
when the clone has it.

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
# E5a-E5e and P1-P5 FAIL; the base-relative checks SKIP; exit 1
experiments/exp-009/counter-image/validate.sh ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16

# the variant against the base. Expected: every check PASS; exit 0
experiments/exp-009/counter-image/validate.sh --base ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16 localhost/exp009-counter:local

# negative controls (builds seven localhost/exp009-mut-*:local images FROM the variant with --pull=never --network=none,
# validates each against the base, removes them at the end; outputs kept in OUT_DIR). Expected: PASS 7 / FAIL 0
OUT_DIR=<scratch dir> experiments/exp-009/counter-image/tests/mutation-controls.sh
```

The `apt-cache policy` output in the build log shows the candidate versions. A pin mismatch stops the build at `apt-get install`.
A local podman build and the CI docker build produce **different digests**. Only the digest that the workflow pushes, and that
then passes validate.sh as published, is a pin.

## Results

Local validation by the orchestrating agent on 2026-12-05 (UTC), on a Fedora 44 workstation running podman 5.8.9. The build pulled the
base anonymously by digest. Every `validate.sh` container ran with `--network=none --pull=never`. A local build id is **not** a
publication digest: only the digest that the owner-dispatched workflow pushes may be pinned.

These values are from the current revision (Containerfile with the libexpat1 pin; validate.sh with per-pin E5, E8 and unique
ids, plus the E8 allowlist entry for the python3.13-minimal preinst marker described below). PASS/FAIL/SKIP figures count
recorded check **lines**, not unique ids. The previous revision's results (`7a2902b`: variant 28/0/0, base 14/7/4) are superseded.

**E8 finding on the first real build.** The first run of E8 on a real build flagged two paths the package-derived allowlist had
not foreseen: the directory `/var/lib/python` and the empty file `/var/lib/python/python3.13_installed`. `python3.13-minimal.preinst`
line 9 creates the file with `touch`. The postinst removes it only when `bc=yes`, and the packaged postinst hard-codes `bc=no`.
The allowlist now admits exactly these two paths, and the file only when it is empty (size 0). Self-test cases cover the empty
marker (allowed), a non-empty marker and another file under `/var/lib/python` (both offenders).

| Item | Value |
|---|---|
| Date, host, podman version | 2026-12-05T17:53Z, Fedora 44 workstation, podman 5.8.9 |
| Base image id (local) | `c295a1ecad26` (pulled by digest `sha256:9c8fc9d0…7a16`) |
| Local image id | `f76111acaba3` (local build only; not a pin) |
| Manifest (`/usr/share/exp009-counter-manifest.txt`) | exactly the four pins: `libexpat1=2.9.0-1~deb13u1`, `libpython3.13-minimal=3.13.5-2+deb13u5`, `python3-minimal=3.13.5-1`, `python3.13-minimal=3.13.5-2+deb13u5` |
| Base layers / image layers | 6 / 7 (+1); every base layer is preserved as a prefix (E4) |
| E8 added-layer paths | 698 differing listing lines, 386 dpkg-listed paths, 0 offenders |
| Size delta | +19,183,922 B (18.3 MiB; podman local sizes) |
| Negative control (base): PASS / FAIL / SKIP, failing ids | 14 / 11 / 7 check lines, exit 1. Failing: E5a–E5e, P1, P2a, P2b, P3, P4, P5. Every E (other than E5) and T check PASS; base-relative checks SKIP. |
| Variant: PASS / FAIL / SKIP | 33 / 0 / 0 check lines, exit 0 |
| T4 interval min / median / max (s) | 1.0005 / 1.0010 / 1.0011 over 16 intervals |
| T2 executable identity | `exe=/usr/bin/bash`, `argv1=/usr/local/bin/counter.sh`, uid 1000; counter.sh and entrypoint sha256 equal the EXP-006 repo copies and the base |
| P2 python3 | `/usr/bin/python3` resolves to `/usr/bin/python3.13` (realpath equals `/proc/self/exe`); Python 3.13.5 |
| P3 X5 output (workload form) | `probe_key_form=absent disallowed_host=blocked:gaierror:-3 anthropic_from_python=blocked:gaierror:-3`. `d2_x5_verdict` passes on the kubectl boundary. The mediated `blocked:PermissionError:13` result and its OCSF record can only be shown live. |
| Mutation controls (`tests/mutation-controls.sh`) | PASS 7 / FAIL 0. control: no FAIL. counter-byte: E3a E3c E8. counter-tick: E3a E3c E8 T3 T4. extra-file: E8. user-root: E1a E1b E2b T2b. entrypoint: E2a E2b E6a E6b. extra-pkg: E5g E8. Each observed set contains the expected ids (extras: T3, T2b, E6b). Mutant images removed afterwards. |
| Published digest (after the workflow) | pending publication |
| validate.sh against the published digest (hard gate before any pin) | pending publication |

Offline checks on this revision (Fedora 44, shellcheck 0.11.0, pyyaml through `uv --offline`): `tests/run.sh`
`PASS 73 / FAIL 0 / SKIP 0`; `validate.sh --self-test` `PASS 23 / FAIL 0 / SKIP 1` (the SKIP is the repo-copy comparison,
because this `main` predates PR #68; the comparison against git object `c45def3` passed). Deliberate mutations of scratch copies,
each caught by `tests/run.sh` and not committed: base by tag, a wildcard python3 pin, an added `push` trigger, login before
validation, a disabled SOURCE_SHA check, an added ENTRYPOINT, a removed `refs/heads/main` check, a removed ancestry check, a
tag check that accepts any error, and `set -eu` without pipefail in the push steps.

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
7. log out, pull the pushed **digest** anonymously, require its image id and layers to equal the validated build's, run
   `validate.sh --engine docker --base` on it, and append that table to the job summary.

The workflow has `workflow_dispatch` as its only trigger, `contents: read` and `packages: write` permissions, no `if:` and no
other secret. The agent token has no `workflow` scope; the owner installs and dispatches it.

**Hard gate.** No consumer, E1 included, may pin the published digest until `validate.sh` against **that digest** has passed:
in step 7 of the workflow and again locally (approval step 7 below). A digest that was pushed but failed re-validation is
recorded as such and never pinned.

**Before choosing `SOURCE_SHA` (embedded parser).** After PR #68 merges, re-sync the embedded `d2_x5_verdict` and
`d2_policy_verdict` copy in `validate.sh` with `lib-d2.sh` (or drop it, since the repo copy is then used), and re-run
`validate.sh --self-test`, which must report "embedded parser equals repo lib-d2.sh: byte-identical" or use the repo copy.
Only then choose the squash commit for `SOURCE_SHA`. Per the review of PR #81, the E2 checklist requires PR #68 merged first.

### Owner publication approval request (copy and paste)

```
Owner publication approval request: EXP-009 counter image variant (OD-9f; issues #79, #70)

Builds:  ghcr.io/jlaska/herdrnetes-exec:exp009-counter-py1 (one new tag; the workflow refuses to overwrite it)
From:    experiments/exp-009/counter-image/ at SOURCE_SHA (a reviewed squash commit on main)
Base:    ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16
Adds:    python3-minimal=3.13.5-1, python3.13-minimal=3.13.5-2+deb13u5,
         libpython3.13-minimal=3.13.5-2+deb13u5, libexpat1=2.9.0-1~deb13u1 (exactly these; the build fails otherwise)

0. Confirm PR #68 is merged and the embedded parser in validate.sh was re-synced or dropped, with
   validate.sh --self-test passing, at the commit chosen as SOURCE_SHA.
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

## Pins and consumers

- **Unchanged:** the EXP-006 stage-2 counter image and its source (`experiments/exp-006/`), the EXP-006 stage-3 agent image base,
  and the D1 counter pin in `experiments/exp-008/stage-d/k8s/sandbox-counter.env`
  (`herdrnetes-exec@sha256:9c8fc9d0…7a16`). Nothing under `experiments/exp-006/`, `experiments/exp-008/` or `.github/` is
  changed by this directory. `tests/run.sh` checks the historical pins.
- **E1 pin:** the EXP-009 E1 counter pin comes **only from the digest the owner-dispatched workflow publishes**, after the hard
  gate above passes. It is never a local podman digest and never the tag. Changing E1 to use it is a separate reviewed change.

## Uncertain or untested

- The workflow has not run. Its step scripts were executed offline against shell-function stand-ins for `git` and `docker`
  (`tests/run.sh`), not against GitHub, GHCR or a real docker daemon. In particular:
  - the tag check relies on `docker manifest inspect` answering a missing tag with "no such manifest" or "manifest unknown";
    any other answer fails the job closed, so an unexpected wording blocks the run rather than overwriting a tag;
  - the published-digest check compares `docker image inspect .Id` of the local build and of the pulled digest. With the
    classic docker image store both are the config digest. If the runner uses the containerd image store, `.Id` may be a
    manifest or index digest and the comparison may fail closed after the push. That is a safe failure but a wasted tag, and
    it is not pinned.
- E8 and the new E5 checks have run only in `--self-test` and against an offline stub engine. The allowlist comes from the
  `.deb` contents and maintainer scripts; the first real run is the owner's local run.
- `tests/mutation-controls.sh` has not been run (it builds images); its control logic ran only against stand-ins.
- The pins come from the live archive and will go stale on the next python3.13, python3-defaults or expat update. If the
  owner's build or the CI dispatch fails at `apt-get install`, re-read the index and re-review the pins.
- The `InRelease` signatures were not verified; the index hashes matched the unsigned `InRelease` text that was fetched. The
  base's apt sources use `http://deb.debian.org` (seen in the build log); apt verifies the archive signatures itself.
- T4's tolerance (0.95 to 1.20 s per interval) is reasoned from `counter.sh`. The local runs observed 1.0004 to 1.0016 s; it is
  not measured on a GitHub runner.
- Docker on the runner may use the containerd image store, where `.Size` is reported differently from podman. S1 is a record
  only, not a gate.
