# #142 rehearsal: Herdr server as session leader (local Podman, offline)

*Agent-generated (Claude Code). Owner authorization for "the isolated local Podman rehearsal" recorded 2026-12-12. No cluster, gateway, credential, registry push or live operation. Not a live result: the native remote attach (no `detached_server_daemon` prompt) is verified only in #25.*

## Scope and setup

- Herdr 0.9.5 (release artifact pinned by SHA-256 in `platform/images/herdr/Containerfile`: `14d9e8bc8b4a9e0118d77c32266f76d461f09b40342eb23752960bd89f59929d`); OpenShell CLI 0.1.9; base `debian:trixie-slim@sha256:7378260c0a098d27ac206225db5e7d92b8c7c84ea7afccc86eeb513756bbd392`; apt snapshot 20261104T212339Z; tini from that snapshot; util-linux 2.41.5 (`setsid`).
- Podman 5.8.9, rootless, this workstation. Build used the network (public base image and release artifacts); every run used `--network none`, no volumes, no environment variables beyond the image defaults, no mounts. Containers and images were named `hn142-rehearsal-*` and removed at the end.
- Upstream rule under test: Herdr v0.9.5 (`2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01`) `src/platform/mod.rs:312` and `src/api/server.rs:73` treat the server as detached unless `getsid(0) == getpid()`.
- Two images from the same build context, built with `podman build -f platform/images/herdr/Containerfile -t localhost/hn142-rehearsal-<label> .` at the repository root:

| Label | Entrypoint | Image ID | Manifest digest (local build; not pushed, not stable across rebuilds) |
| --- | --- | --- | --- |
| baseline | `main` (`exec env -i ... herdr server`) | `62402d13c1721946bd156e40a724ff23ee3c6366f2f6d59d184b60cca90220c4` | `sha256:fefef2800436dcb00f1f4280a6e4297b9da9a741433ede034fc64728534259b0` |
| new | this change (`setsid` supervised background job) | `ed0dc3c6d3d5ea592fe9933eb1465a7684fb2e68e1d5bc69a59316b14959e0da` | `sha256:5455010b1f518496b1c7452b447fe127cdffeb6208198a9cff6c2194f844d7e8` |

These are local rehearsal digests, not the published image digest that `deploy/images.lock.yaml` records; the owner publishes the real image after merge.

## Why `exec setsid` is not enough

tini starts the entrypoint as a process-group leader. `setsid(1)` forks when it is a group leader (setsid(2) would fail with EPERM): the parent returns at once, so under tini the container would exit while the server runs on as an orphan. `setsid --wait` keeps the parent, but the parent does not forward SIGTERM to the child. The entrypoint therefore starts the server as a background job: bash puts it in the script's process group (no job control), so it is not a group leader, `setsid` calls setsid(2) and execs in place without forking, and the server keeps the job's pid. The script stays as a small supervisor that forwards TERM/INT/HUP to that pid and exits with its status.

## Procedure (per image)

Commands used (`$N` is the container name, `$IMG` the image; scripts were kept in the session scratch directory, outside the repository):

```
podman run -d --name $N --network none $IMG
podman exec $N sh -c '<read /proc/<pid>/stat: pid ppid pgrp session, and cmdline, for every process>'
podman exec $N herdr workspace create --label hn142        # give Herdr state to persist
podman stop -t 30 $N ; podman inspect -f '{{.State.ExitCode}}' $N
podman cp $N:/home/herdr/.config/herdr <scratch>/<label>-cfg   # session.json and herdr-server.log
podman exec $N kill -TERM|-KILL <server pid>               # kill the server only, then watch the container state
```

## Observations

### 1. Session leader (`getsid == getpid`)

Process table, fields from `/proc/<pid>/stat` (pid, ppid, process group, session):

```
[baseline]
pid=1  ppid=0 pgrp=1  sid=1   /usr/bin/tini -- /usr/local/bin/herdr-entrypoint
pid=2  ppid=1 pgrp=2  sid=1   /usr/local/bin/herdr server
NOT session leader pid=2 sid=1            <- FAIL: Herdr would show detached_server_daemon

[new]
pid=1  ppid=0 pgrp=1  sid=1   /usr/bin/tini -- /usr/local/bin/herdr-entrypoint
pid=2  ppid=1 pgrp=2  sid=1   /bin/bash /usr/local/bin/herdr-entrypoint
pid=15 ppid=2 pgrp=15 sid=15  /usr/local/bin/herdr server
SESSION LEADER pid=15 sid=15              <- PASS
```

The new server's pid is 15, not 3, only because the entrypoint prologue forked short-lived `date`/`mkdir`/`chmod` subshells first; the server is a direct child of the entrypoint shell (ppid=2), not of tini. The server process is the one Herdr logs (`herdr starting ... pid=15`).

### 2. SIGTERM to the container: graceful shutdown under tini

`podman stop -t 30` (SIGTERM to tini, tini forwards it to the entrypoint, the entrypoint forwards it to the server). Both images, after creating one workspace:

```
[baseline] stop_seconds=0.35 exit_code=0   files: herdr-server.log, session.json (766 bytes), session-snapshots/
[new]      stop_seconds=0.32 exit_code=0   files: herdr-server.log, session.json (766 bytes), session-snapshots/
```

Herdr log excerpt, identical in both runs apart from the pid (2 vs 15):

```
INFO herdr::server::headless::lifecycle: server shutdown initiated reason=SIGTERM
INFO herdr::server::headless::lifecycle: completing server shutdown
INFO herdr::persist::writer: preserved session recovery copy event="persist.backup" ... outcome="ok"
INFO herdr::logging: session saved event="persist.save" subsystem="persist" outcome="ok" path=/home/herdr/.config/herdr/session.json workspaces=1
INFO herdr::server::headless: headless server exiting
INFO herdr::logging: herdr exiting event="app.shutdown" subsystem="server" outcome="completed" pid=15
```

The saved `session.json` contains workspace `w1` with the custom name `hn142`. The new entrypoint logged `herdr server exited with status 0`. The stop took well under the 30 s grace period, so no SIGKILL was involved. (A server with no workspace instead writes `persist.clear`; the workspace was created so that "state saved" is observable.)

### 3. Container exits when the server exits

Only the server pid was signalled (`podman exec $N kill -<SIG> <server pid>`); the container's state and exit code were read afterwards:

```
[baseline] kill -TERM pid 2  : state=exited exit_code=0
[baseline] kill -KILL pid 2  : state=exited exit_code=137
[new]      kill -TERM pid 15 : state=exited exit_code=0      (log: herdr server exited with status 0)
[new]      kill -KILL pid 15 : state=exited exit_code=137    (log: herdr server exited with status 137)
```

In every case the container left the running state within the poll window (0.5 s steps, 10 tries); with the new entrypoint the shell exits with the server's status (128+signal for a signalled server), tini exits with the entrypoint's status, and the container's pid namespace ends, so no process remains. The baseline already satisfied this because the server was the entrypoint itself; the change preserves it.

## Review finding F1 (signal dispositions and stdin) and the fix

An independent review found that the first version (`setsid env -i ... herdr server &`) is wrong in one respect: a background job of a non-job-control bash starts with SIGINT and SIGQUIT ignored (`SigIgn` 0x6) and stdin from `/dev/null`. Ignored dispositions survive exec, so the server and anything it spawns outside a pty would inherit them, and the entrypoint's INT forwarding would do nothing. The rehearsal above did not check this (it recorded only session ids and exit status), so its process-chain results stand but did not cover it.

Fix: `( trap - INT QUIT; exec setsid env -i "${env_args[@]}" /usr/local/bin/herdr server ) <&0 &` (the subshell execs, so the pid is preserved). Offline tests: the fake server (a Python script, because a sh/bash script ignores SIGQUIT by itself) asserts the INT and QUIT bits of `SigIgn` are clear and stdin is inherited (a pipe, not `/dev/null`); both tests fail against the first version. Re-check of the real image after the fix (a rebuilt local image, removed afterwards; `--network none`, detached, so container stdin is `/dev/null` by design here):

```
server pid=15 SigIgn: 0000000000001000 sid=15 stdin=/dev/null     (0x1000 = SIGPIPE, ignored by the Rust runtime; INT and QUIT clear)
podman stop -t 30: exit_code=0, entrypoint log "herdr server exited with status 0"
```

Related minor fixes: the exit status of a server that exits right after a trapped signal is no longer replaced by 128+signal (a final `wait` after the loop returns the reaped status; tested over 40 iterations); a signal that reaches Herdr before it installs its handlers takes the default action and ends it (acceptable at pod start, documented in the entrypoint).

## Verdicts

| Criterion | Baseline entrypoint | New entrypoint |
| --- | --- | --- |
| Server is a session leader | FAIL (sid=1, pid=2) | PASS (sid=pid=15) |
| SIGTERM to container: state saved, exit status recorded | PASS (status 0) | PASS (status 0) |
| Container exits when the server exits | PASS | PASS |

## Not covered

- Pane shells, agents and a real attach: only an idle server plus one workspace was exercised. Orphans of pane processes are reaped by tini as before (no change to tini usage).
- A client attach through any transport: tracked in #25 (live).
- The local image is built from `main` plus this change; Kubernetes pod behaviour (readiness probe, `terminationGracePeriodSeconds`) is unchanged and was not exercised here.
- Offline test with a fake server: `tests/policy/test_entrypoint_session_leader.py`.
