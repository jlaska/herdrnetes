# EXP-009 counter image variant (python3-minimal)

> **Status: proposal, agent-generated, offline only.** Nothing here has been built, pulled, pushed or run against a container
> engine, registry or cluster. The proposed workflow is an inactive copy. Publication happens only through the owner-installed,
> owner-dispatched workflow below. ADR-0001 and the requirements are unchanged.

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
procps only. This is a source-derived observation; it is also what E1's offline suite asserts.

## Design

`Containerfile` is the base image, referenced by digest, plus exactly one filesystem-changing instruction:

```
ARG BASE_IMAGE=<counter image by digest>
FROM ${BASE_IMAGE}
ARG ... (pins)
USER 0
RUN  record base dpkg set; apt-get update; apt-cache policy ...; apt-get install <exact pins>;
     rm -rf /var/lib/apt/lists/*; FAIL if any base package changed or disappeared;
     write /usr/share/exp009-counter-manifest.txt (the ADDED packages only)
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
| Resolved by apt, not pinned | Any dependency the base does not already satisfy. From the index this is expected to be at most `libexpat1` `2.9.0-1~deb13u1` (same version in trixie and trixie-security); `zlib1g`, `libc6` and `libssl3t64` are expected to be satisfied by the base. **Unverified until built**: the manifest records what was actually added. |
| Index read | 2026-12-05 16:45 UTC over HTTPS. Each `Packages.xz` sha256 matched the `SHA256` list of its suite's `InRelease`; the `InRelease` OpenPGP signature was **not** verified. Release dates: trixie 13.8 2026-11-21 09:15:44 UTC, trixie-updates 2026-12-05 14:14:26 UTC, trixie-security 2026-12-05 15:23:53 UTC. |
| Index URLs | `https://deb.debian.org/debian/dists/trixie/main/binary-amd64/Packages.xz`, `https://deb.debian.org/debian/dists/trixie-updates/main/binary-amd64/Packages.xz`, `https://security.debian.org/debian-security/dists/trixie-security/main/binary-amd64/Packages.xz` |
| Push target | `ghcr.io/jlaska/herdrnetes-exec:exp009-counter-py1` (tag is a label only; consumers pin the digest) |
| Workflow actions | `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1` (v7.0.1), the pin the EXP-006 workflows use |

python3-minimal alone would let a python3.13 point release change the interpreter that the X5 probe runs, so the two python3.13
packages are pinned as well. A stale pin fails the build: re-verify against the index, re-review, and do not float to latest.

## Files

| File | Role |
|---|---|
| `Containerfile` | The variant (above). |
| `validate.sh` | Offline validation of a locally present image (below). Never pulls, logs in or pushes. |
| `proposed-workflow-exp009-counter-image.yml` | INACTIVE copy of the owner-dispatched build, validate and push workflow. |
| `tests/run.sh` | Offline lint of the three files above, the source-pin fail-closed behaviour, historical pins and publication hygiene. |

## validate.sh

```
validate.sh [--engine podman|docker] [--base <base-ref>] <image-ref>
validate.sh --self-test
```

Every container runs with `--network=none --pull=never --read-only --cap-drop=ALL --security-opt=no-new-privileges` and a tmpfs
`/tmp`. An image that is not already in the local store is a FAIL. No kubeconfig, credential or secret is read or mounted.
Each run is bounded by 60 s, the same bound as the D2 X5 exec (`--timeout 60`), which covers the probe's two 15 s connect
timeouts. Output is one PASS/FAIL/SKIP/INFO line per check; exit 1 on any FAIL.

| Id | Check |
|---|---|
| C0 | image (and `--base`) present locally |
| E1 | config user `1000:1000`; runtime `id -u`/`id -g` 1000/1000 |
| E2 | entrypoint is the EXP-006 tini entrypoint; entrypoint, cmd and user equal the base's |
| E3 | sha256 of `/usr/local/bin/counter.sh` and `/usr/local/bin/exp006-entrypoint` equal `experiments/exp-006/exec-image/counter.sh` and `entrypoint.sh`; those two plus `/etc/passwd`, `/etc/group` equal the base's |
| E4 | every base layer diff-id is preserved as a prefix of the image's layers |
| E5 | `python3-minimal` installed at the Containerfile pin and listed in the manifest; no base package changed or removed; added packages equal the manifest |
| E6 | the default entrypoint (tini, exp006-entrypoint) fails closed without the SSH Secret, with the same rc and message as the base |
| E7 | image `Env` names no key, token or secret |
| T1 | `counter.sh /tmp/out` (the S-B argv form) writes `identity`: pid, start equal to the live `/proc/<pid>/stat` starttime, 16-hex nonce |
| T2 | while it runs, `/proc/<pid>/exe` is `/usr/bin/bash`, argv[1] is `/usr/local/bin/counter.sh` (E1 `E1_EXE_COUNTER`), the process uid is 1000 |
| T3 | over about 15 s (`LOG_WINDOW_S=16`), `COUNT n=` is 1, 2, 3, ... with no gap and at least 13 ticks; any other line fails |
| T4 | every tick interval within 0.95 to 1.20 s and the median within 0.99 to 1.05 s; min, median and max reported. The interval that ends just after the `mark` input is shorter by design and is reported separately |
| T5 | `mark <word>` on stdin produces exactly one `ACK <word> pid= start= nonce= n=` line carrying the identity values |
| P1 | `command -v python3` under `sh` is `/usr/bin/python3` |
| P2 | `readlink -f` of it and `/proc/self/exe` of a running `python3 -I` are equal and match the binary field that `d2_policy_verdict` accepts (`[^ ]*/python3[0-9.]*`; Stage C observed `/usr/bin/python3.13(0)`); synthetic DENIED records carrying that path pass `d2_policy_verdict`. `python3 --version` matches the python3.13 pin |
| P3 | the X5 code, extracted verbatim from `lib-d2.sh` at run time, run as `sh -c "python3 -I -c '<code>'"`: `d2_x5_verdict` on the workload (kubectl) boundary is `pass`. The mediated-boundary verdict is printed as INFO |
| P4 | the same code in the argv form `python3 -I -c <code>` (how `openshell sandbox exec` passes it) is well formed by the same rules |
| P5 | the E1 preflight script prints exactly `python3=present` |
| S1 | size delta against `--base` (INFO) |

**What P3/P4 do not show.** Under `--network=none` there is no OpenShell broker. Both destinations fail in DNS
(`blocked:gaierror:<errno>`), which `d2_x5_verdict` accepts on the workload boundary and rejects on the mediated boundary
(`fail:disallowed_host-blocked-unattributed`). `blocked:PermissionError:13` and its OCSF decision record come only from
OpenShell's broker in a live sandbox; validate.sh does not and cannot test them. P2 shows only that the binary path the
supervisor would record has the shape the D2 parser accepts.

**Parser source.** `d2_x5_verdict` and `d2_policy_verdict` are taken from the repo's `lib-d2.sh` when it defines them. The `main`
this branch starts from (`65d3638`) predates PR #68, so validate.sh carries a verbatim copy from `c45def3` (PR #68). `--self-test`
checks that copy byte for byte against the repo's `lib-d2.sh` when it has the functions, and against git object `c45def3`
when the clone has it.

**Tolerance rationale.** `counter.sh` waits `read -t 1` per loop and otherwise runs only shell builtins, so an idle interval is
1 s plus a few ms. Below 0.95 s means the loop is not waiting; for example, stdin at EOF makes `read` return at once and the
counter spins. validate.sh therefore holds stdin open through a FIFO for the whole window. The 1.20 s ceiling allows scheduler
jitter on a shared runner and stays inside the E1 S-B gate's 3-period window.

## Local build and validation (the owner's next step)

From the repository root. The build pulls the public base by digest (podman's default `--pull=missing`); validate.sh never pulls.

```
podman build -f experiments/exp-009/counter-image/Containerfile -t localhost/exp009-counter:local experiments/exp-009/counter-image

# negative control: the base itself, no --base. Expected: E1, E2, E3 (repo copies), E6, E7 and T1-T5 PASS;
# E5 and P1-P5 FAIL; the base-relative checks SKIP; exit 1
experiments/exp-009/counter-image/validate.sh ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16

# the variant against the base. Expected: every check PASS; exit 0
experiments/exp-009/counter-image/validate.sh --base ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16 localhost/exp009-counter:local
```

The `apt-cache policy` output in the build log shows the candidate versions. A pin mismatch stops the build at `apt-get install`.
A local podman build and the CI docker build produce **different digests**. Only the digest that the workflow pushes is a pin.

## Results

Local validation by the orchestrating agent on 2026-12-05 (UTC), on a Fedora 44 workstation running podman 5.8.9. The build pulled the
base anonymously by digest. Every `validate.sh` container ran with `--network=none --pull=never`. A local build id is **not** a
publication digest: only the digest that the owner-dispatched workflow pushes may be pinned.

| Item | Value |
|---|---|
| Date, host, podman version | 2026-12-05T17:33Z, Fedora 44 workstation, podman 5.8.9 |
| Base image id (local) | `c295a1ecad26` (pulled by digest `sha256:9c8fc9d0…1a16`) |
| Local image id | `fd826a7334c8` (local build only; not a pin) |
| Manifest (`/usr/share/exp009-counter-manifest.txt`) | `libexpat1=2.9.0-1~deb13u1` (pulled dependency, unpinned), `libpython3.13-minimal=3.13.5-2+deb13u5`, `python3-minimal=3.13.5-1`, `python3.13-minimal=3.13.5-2+deb13u5` |
| Base layers / image layers | 6 / 7 (+1); every base layer is preserved as a prefix |
| Size delta | +19,183,335 B (18.3 MiB; podman local sizes) |
| Negative control (base): PASS / FAIL / SKIP, failing ids | 14 / 7 / 4, exit 1. Failing: E5 (no python3-minimal), P1, P2 (twice), P3, P4 (rc 127), P5 (`python3=absent`). E, T1–T5 PASS. |
| Variant: PASS / FAIL / SKIP | 28 / 0 / 0, exit 0 |
| T4 interval min / median / max (s) | 1.0004 / 1.0010 / 1.0015 over 16 intervals (base: 1.0004 / 1.0010 / 1.0016) |
| T2 executable identity | `exe=/usr/bin/bash`, `argv1=/usr/local/bin/counter.sh`, uid 1000; counter.sh and entrypoint sha256 equal the EXP-006 repo copies and the base |
| P2 python3 | `/usr/bin/python3` resolves to `/usr/bin/python3.13` (realpath equals `/proc/self/exe`); Python 3.13.5; synthetic OCSF records with this path pass `d2_policy_verdict` |
| P3 X5 output (workload form) | `probe_key_form=absent disallowed_host=blocked:gaierror:-3 anthropic_from_python=blocked:gaierror:-3`. `d2_x5_verdict` passes on the kubectl boundary. On the mediated boundary it gives `fail:disallowed_host-blocked-unattributed`, as expected without an OpenShell broker. The mediated `blocked:PermissionError:13` result and its OCSF record can only be shown live. |
| Published digest (after the workflow) | pending publication |
| validate.sh against the published digest | pending publication |

Offline lint on this commit (`tests/run.sh`, Fedora 44, shellcheck 0.11.0, pyyaml through `uv --offline`): `PASS 51 / FAIL 0 / SKIP 0`.
`validate.sh --self-test`: `PASS 16 / FAIL 0 / SKIP 1`. The SKIP is the repo-copy comparison, because this `main` predates
PR #68; the comparison against git object `c45def3` passed. `yamllint -d relaxed` on the workflow reports only line-length
warnings, as for the EXP-006 workflows. Six deliberate mutations, each caught by the lint, were run on scratch copies and are
not committed: base by tag, a wildcard python3 pin, an added `push` trigger, login before validation, a disabled SOURCE_SHA
check, and an added ENTRYPOINT. `validate.sh` was then run against the base and the local build (results above).

## Publication (owner-operated)

Model: the EXP-006 workflows (`experiments/exp-006/exec-image/proposed-workflow-exp006-exec-image.yml`). The workflow runs in this
order: refuse a placeholder `SOURCE_SHA`, check out `SOURCE_SHA` and verify HEAD, verify that the Containerfile's base pin
equals `BASE_IMAGE`, pull the public base anonymously, build, run `validate.sh --self-test` and
`validate.sh --engine docker --base`, and only then log in to GHCR with `GITHUB_TOKEN`, push `exp009-counter-py1` and print the
digest and the validation table in the job summary. The workflow has `workflow_dispatch` as its only trigger,
`contents: read` and `packages: write` permissions, and no other secret. The agent token has no `workflow` scope; the owner
installs and dispatches it.

### Owner publication approval request (copy and paste)

```
Owner publication approval request: EXP-009 counter image variant (OD-9f; issues #79, #70)

Scope: one new tag, ghcr.io/jlaska/herdrnetes-exec:exp009-counter-py1, built from experiments/exp-009/counter-image/
at a reviewed commit on main. No existing tag or digest changes. No consumer pin changes in this step.

1. Install experiments/exp-009/counter-image/proposed-workflow-exp009-counter-image.yml as
   .github/workflows/exp009-counter-image.yml in an owner-operated commit.
2. In the installed copy, set SOURCE_SHA to the reviewed squash commit on main that contains
   experiments/exp-009/counter-image/ (full 40-hex id; the placeholder fails the job).
3. Dispatch exp009-counter-image (workflow_dispatch) on main.
4. Set or confirm the GHCR package herdrnetes-exec visibility PUBLIC in its package settings, as for exp006.
5. Record from the job summary: source SHA, workflow commit, run id, and the digest
   ghcr.io/jlaska/herdrnetes-exec@sha256:<digest>, plus the manifest and the validate.sh table.
6. Pull the published digest and the base, then run:
   experiments/exp-009/counter-image/validate.sh \
     --base ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16 \
     ghcr.io/jlaska/herdrnetes-exec@sha256:<digest>

Decision: approve / decline: ________   Date: ________
```

## Pins and consumers

- **Unchanged:** the EXP-006 stage-2 counter image and its source (`experiments/exp-006/`), the EXP-006 stage-3 agent image base,
  and the D1 counter pin in `experiments/exp-008/stage-d/k8s/sandbox-counter.env`
  (`herdrnetes-exec@sha256:9c8fc9d0…7a16`). Nothing under `experiments/exp-006/`, `experiments/exp-008/` or `.github/` is
  changed by this directory. `tests/run.sh` checks the historical pins.
- **E1 pin:** the EXP-009 E1 counter pin comes **only from the digest the owner-dispatched workflow publishes** (step 5), after
  step 6 passes. It is never a local podman digest and never the tag. Changing E1 to use it is a separate reviewed change.

## Uncertain or untested

- `validate.sh` has never run against a real image. Its logic ran only in `--self-test` and against an offline stub engine in
  scratch, which is not committed. The first real run is the owner's local run above.
- The exact set of packages apt adds (expected: the three pins plus possibly `libexpat1`) and the size delta are unknown until
  the build. The RUN fails if apt would change any base package.
- The pins come from the live archive and will go stale on the next python3.13 or python3-defaults update. If the owner's build
  or the CI dispatch fails at `apt-get install`, re-read the index and re-review the pins.
- The `InRelease` signatures were not verified; the index hashes matched the unsigned `InRelease` text that was fetched.
- T4's tolerance (0.95 to 1.20 s per interval) is reasoned from `counter.sh`, not measured on this host or on a GitHub runner.
- Docker on the runner may use the containerd image store, where `.Size` is reported differently from podman. S1 is a record
  only, not a gate.
- P2 assumes the OCSF binary field is the process's executable path. Stage C's live records (`/usr/bin/python3.13(0)`, run
  1126-1017, on the EXP-006 stage-3 image with the same python3-minimal version) support this, but it is not re-observed here.
