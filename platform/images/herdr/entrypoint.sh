#!/bin/bash
# Herdr pod entrypoint (runs under tini as uid 1000).
# provenance: re-derived from experiments/exp-008/stage-d/image/entrypoint.sh
#
# Every variable the server sees reaches every pane and agent, so NO secret value is
# allowed in it. The gateway credential is a read-only FILE; only its non-secret PATH
# is passed (HN_ATTACH_CRED_FILE) and hn-attach reads the file itself.
set -euo pipefail
umask 077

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

log "exec herdr server"
exec env -i "${env_args[@]}" /usr/local/bin/herdr server
