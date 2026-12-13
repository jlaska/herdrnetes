#!/bin/bash
# Herdr pod entrypoint (runs under tini as uid 1000).
# provenance: re-derived from experiments/exp-008/stage-d/image/entrypoint.sh
#
# Every variable the server sees reaches every pane and agent, so NO secret value is
# allowed in it. The gateway credential is a read-only FILE; only its non-secret PATH
# is passed (HN_ATTACH_CRED_FILE) and hn-attach reads the file itself.
set -euo pipefail
umask 077

# Signal handling (see the end of this file): a signal that arrives before the server exists is held and
# delivered to it right after it starts, instead of killing this script with nothing to stop.
server_pid=
early_signal=
forward_signal() {
  if [ -n "$server_pid" ]; then kill -s "$1" "$server_pid" 2>/dev/null || true; else early_signal=$1; fi
}
trap 'forward_signal TERM' TERM
trap 'forward_signal INT' INT
trap 'forward_signal HUP' HUP

log() { printf '%s herdr-entrypoint: %s\n' "$(date -u +%FT%T.%3NZ)" "$*" >&2; }

: "${HOME:=/home/herdr}"
: "${XDG_CONFIG_HOME:=$HOME/.config}"
: "${XDG_STATE_HOME:=/run/herdr/state}"
: "${XDG_CACHE_HOME:=/run/herdr/cache}"
: "${HERDR_CONFIG_PATH:=/etc/herdrnetes/config.toml}"
: "${HN_ATTACH_STATE_DIR:=/run/hn-attach}"
: "${HN_ATTACH_CRED_FILE:=/var/run/hn-attach/credential/env}"
: "${HN_ATTACH_SSH_CONFIG:=/etc/hn-attach/ssh_config}"
export HOME XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME HERDR_CONFIG_PATH

# Path-valued variables only: absolute, no whitespace/control characters.
for var in HN_ATTACH_STATE_DIR HN_ATTACH_CRED_FILE HN_ATTACH_SSH_CONFIG HERDR_CONFIG_PATH; do
  if [[ "${!var}" != /* || "${!var}" == *[[:space:][:cntrl:]]* ]]; then
    log "$var must be an absolute path without whitespace"; exit 1
  fi
done

log "start $(head -3 /usr/share/herdrnetes/manifest.txt 2>/dev/null | tr '\n' ' ')"

if [ ! -w "$HOME" ]; then
  log "HOME $HOME is not writable (is the home volume mounted?)"
  exit 1
fi
# tmpfs-backed runtime dirs are 0700; the persistent home gets only herdr's config dir.
mkdir -p "$XDG_CONFIG_HOME/herdr"
for d in "$XDG_STATE_HOME" "$XDG_CACHE_HOME" "$HN_ATTACH_STATE_DIR"; do
  mkdir -p "$d"
  chmod 0700 "$d"
done

# Allowlisted server environment. Secrets are NOT passed (not even by name).
env_args=(
  "HOME=$HOME" "USER=herdr" "LOGNAME=herdr" "SHELL=/usr/local/bin/pane-shell"
  "PATH=/usr/local/bin:/usr/bin:/bin" "LANG=${LANG:-C.UTF-8}" "TERM=xterm-256color"
  "XDG_CONFIG_HOME=$XDG_CONFIG_HOME" "XDG_STATE_HOME=$XDG_STATE_HOME" "XDG_CACHE_HOME=$XDG_CACHE_HOME"
  "TMPDIR=${TMPDIR:-/tmp}" "HERDR_CONFIG_PATH=$HERDR_CONFIG_PATH"
  "HN_ATTACH_STATE_DIR=$HN_ATTACH_STATE_DIR" "HN_ATTACH_CRED_FILE=$HN_ATTACH_CRED_FILE"
  "HN_ATTACH_SSH_CONFIG=$HN_ATTACH_SSH_CONFIG"
)
# HERDR_SOCKET_PATH (set by the remote-access component) must reach every pane shell, otherwise a bare
# `herdr` in a pane would not find the moved socket and would start a second server.
for var in HERDR_SOCKET_PATH TZ; do
  if [ -n "${!var:-}" ]; then
    env_args+=("$var=${!var}")
  fi
done
if [ -n "${HERDR_SOCKET_PATH:-}" ] && [[ "$HERDR_SOCKET_PATH" != /* || "$HERDR_SOCKET_PATH" == *[[:space:][:cntrl:]]* ]]; then
  log "HERDR_SOCKET_PATH must be an absolute path without whitespace"; exit 1
fi
# Optional non-secret path of the gateway mTLS directory (hn-attach symlinks it into its tmpfs config).
if [ -n "${HN_ATTACH_MTLS_DIR:-}" ]; then
  if [[ "$HN_ATTACH_MTLS_DIR" != /* || "$HN_ATTACH_MTLS_DIR" == *[[:space:][:cntrl:]]* ]]; then
    log "HN_ATTACH_MTLS_DIR must be an absolute path without whitespace"; exit 1
  fi
  env_args+=("HN_ATTACH_MTLS_DIR=$HN_ATTACH_MTLS_DIR")
fi
for var in HN_ATTACH_RETRY_TOTAL_S HN_ATTACH_POLL_S HN_ATTACH_POLL_INTERVAL_S HN_ATTACH_GET_TIMEOUT_S HN_ATTACH_RESET_AFTER_S HN_ATTACH_LOGIN_RETRY_S; do
  case "${!var:-}" in
    ''|*[!0-9]*) ;;
    *) env_args+=("$var=${!var}") ;;
  esac
done
# Non-secret gateway selection (names and a read-only metadata directory path).
# The OIDC client secret is NEVER here: hn-attach reads it from the credential file.
case "${OPENSHELL_GATEWAY:-}${OPENSHELL_WORKSPACE:-}" in
  *[!A-Za-z0-9._-]*) log "OPENSHELL_GATEWAY/OPENSHELL_WORKSPACE must be simple names"; exit 1 ;;
esac
for var in OPENSHELL_GATEWAY OPENSHELL_WORKSPACE; do
  [ -z "${!var:-}" ] || env_args+=("$var=${!var}")
done
if [ -n "${OPENSHELL_SYSTEM_GATEWAY_DIR:-}" ]; then
  if [[ "$OPENSHELL_SYSTEM_GATEWAY_DIR" != /* || "$OPENSHELL_SYSTEM_GATEWAY_DIR" == *[[:space:][:cntrl:]]* ]]; then
    log "OPENSHELL_SYSTEM_GATEWAY_DIR must be an absolute path without whitespace"; exit 1
  fi
  env_args+=("OPENSHELL_SYSTEM_GATEWAY_DIR=$OPENSHELL_SYSTEM_GATEWAY_DIR")
fi

if [ "${HN_ENTRYPOINT_DRYRUN:-}" = 1 ]; then
  # Test hook: print the NAMES of the server environment, never values.
  for kv in "${env_args[@]}"; do printf 'ENV %s\n' "${kv%%=*}"; done
  exit 0
fi

# Session leader (#142). Herdr shows a `detached_server_daemon` restart prompt to a remote client unless the
# server is a session leader (upstream check: getsid(0) == getpid(), herdr v0.9.5 src/platform/mod.rs and
# src/api/server.rs). tini starts this script as a process-group leader, and setsid(1) would then fork
# (parent exits at once; with --wait the parent does not forward SIGTERM). So the server is started as a
# BACKGROUND job instead: bash gives it this script's process group (no job control), it is not a group
# leader, and setsid(1) calls setsid(2) and execs in place with no fork. The server therefore keeps the pid
# of the background job and is its own session leader. This shell stays as the supervisor:
#   - it forwards SIGTERM/SIGINT/SIGHUP from tini to the server (tini signals only this script, no -g);
#   - it exits with the server's exit status, so the container exits exactly when the server exits;
#   - tini (pid 1) still reaps any orphaned pane descendants.
# A later component (for example an sshd, #140/#25) may be started above as another setsid'd background
# job; keep the server last, with `wait` on it as the only thing that decides this script's exit status.
# Two things a plain `cmd &` would get wrong in a non-job-control shell: it starts the job with SIGINT and SIGQUIT
# IGNORED (dispositions survive exec, so the server and its children would inherit them and INT forwarding would
# do nothing) and with stdin from /dev/null. The subshell resets INT/QUIT and `<&0` keeps this script's stdin;
# the subshell execs, so $! is still the server's pid.
# A signal that reaches the server before Herdr installs its own handlers takes the default action and ends it
# (acceptable at pod start: the container then exits with 128+n, as for any early SIGTERM).
log "exec herdr server (session leader)"
( trap - INT QUIT; exec setsid env -i "${env_args[@]}" /usr/local/bin/herdr server ) <&0 &
server_pid=$!
# A signal that arrived before the pid was known is delivered now.
[ -z "$early_signal" ] || forward_signal "$early_signal"
# `wait` returns early (status > 128) when a trapped signal arrives; repeat while the server is alive. The final
# `wait` returns the status of the already reaped server (bash keeps it), even if the server exited right after
# a trapped signal, so a graceful non-zero or zero status is never replaced by 128+signal of the trap.
while kill -0 "$server_pid" 2>/dev/null; do
  wait "$server_pid" || true
done
status=0
wait "$server_pid" || status=$?
log "herdr server exited with status $status"
exit "$status"
