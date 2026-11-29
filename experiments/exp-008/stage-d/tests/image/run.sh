#!/usr/bin/env bash
# Offline checks for the EXP-008 Stage D0 Herdr images (hA, hB, hB2).
#
#   tests/image/run.sh            # uses images tagged by build.sh (builds missing ones;
#                                 # a build needs network; every container run uses --network=none)
#   REBUILD_CHECK=1 tests/image/run.sh   # also build each variant a second time (label r2) and compare
#
# Containers run with --network=none; the only mounts are tmpfs scratch.
# Prints "PASS n / FAIL n / SKIP n" and exits non-zero on any FAIL.
set -uo pipefail
export KUBECONFIG=/dev/null
HERE=$(cd "$(dirname "$0")" && pwd)
IMGDIR=$(cd "$HERE/../../image" && pwd)
export OUT_DIR=${OUT_DIR:-${TMPDIR:-/tmp}/exp008d-image-build}
mkdir -p "$OUT_DIR"
pass=0 fail=0 skip=0
ok()   { pass=$((pass+1)); echo "PASS $*"; }
bad()  { fail=$((fail+1)); echo "FAIL $*"; }
skp()  { skip=$((skip+1)); echo "SKIP $*"; }
chk()  { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

HERDR_SHA_094=493304fbefb0ed0ea0455f373b47f48d24e8774bc7974f4c916ad2e937675b23
HERDR_SHA_095=14d9e8bc8b4a9e0118d77c32266f76d461f09b40342eb23752960bd89f59929d
OS_SHA=2db8e54f63feebe9f994efaf6004bbd45c55bc70ea455eda42fe82a0ea7c7e69
RUN=(podman run --rm --network=none --pull=never)

declare -A VER=([hA]=0.9.4 [hB]=0.9.5 [hB2]=0.9.5)
declare -A SHA=([hA]=$HERDR_SHA_094 [hB]=$HERDR_SHA_095 [hB2]=$HERDR_SHA_095)
label=${IMG_LABEL:-r1}
for v in hA hB hB2; do
  tag=localhost/exp008d-herdr:$v-$label
  if ! podman image exists "$tag"; then
    "$IMGDIR/build.sh" "$v" "$label" >/dev/null 2>&1 || { bad "$v build"; continue; }
  fi
done

for v in hA hB hB2; do
  tag=localhost/exp008d-herdr:$v-$label
  podman image exists "$tag" || { bad "$v image missing"; continue; }
  x() { "${RUN[@]}" --entrypoint "$1" "$tag" "${@:2}"; }

  [ "$(x sha256sum /usr/local/bin/herdr | cut -d' ' -f1)" = "${SHA[$v]}" ] && ok "$v herdr sha256 ${SHA[$v]:0:8}" || bad "$v herdr sha256"
  x /usr/local/bin/herdr --version 2>&1 | grep -q "${VER[$v]}" && ok "$v herdr --version ${VER[$v]}" || bad "$v herdr --version"
  [ "$(x sha256sum /usr/local/bin/openshell | cut -d' ' -f1)" = "$OS_SHA" ] && ok "$v openshell sha256 ${OS_SHA:0:8}" || bad "$v openshell sha256"
  [ "$(x /usr/local/bin/openshell --version 2>&1)" = "openshell 0.1.9" ] && ok "$v openshell --version == 0.1.9 (network none)" || bad "$v openshell --version ($(x /usr/local/bin/openshell --version 2>&1 | head -1))"
  x test -x /usr/local/bin/hn-attach && ok "$v hn-attach executable at /usr/local/bin" || bad "$v hn-attach missing/not executable"
  if x grep -q PLACEHOLDER /usr/local/bin/hn-attach; then bad "$v hn-attach is a PLACEHOLDER stub"; else ok "$v hn-attach is not a placeholder"; fi
  x head -1 /usr/local/bin/hn-attach | grep -qx '#!/bin/sh' && ok "$v hn-attach shebang /bin/sh" || bad "$v hn-attach shebang"
  [ "$(x sh -c 'grep -v "^[[:space:]]*#" /etc/hn-attach/ssh_config | grep -c "[^[:space:]]"')" = 0 ] && ok "$v ssh_config has no directives" || bad "$v ssh_config not empty"
  c=$(x cat /etc/herdrnetes/config.toml)
  grep -q '^\[session\]' <<<"$c" && grep -q '^resume_agents_on_restore = true' <<<"$c" && ok "$v config session.resume_agents_on_restore = true" || bad "$v config resume key"
  awk '/^\[experimental\]/{f=1;next} /^\[/{f=0} f&&/^pane_history = false/{ok=1} END{exit !ok}' <<<"$c" && ok "$v config experimental.pane_history = false" || bad "$v config pane_history"
  [ "$(podman image inspect --format '{{.Config.User}}' "$tag")" = "1000:1000" ] && [ "$(x id -u)" = 1000 ] && ok "$v runs as non-root 1000" || bad "$v user"
  # No agent/API material
  n=$(x sh -c 'for c in claude codex node npm git python3; do command -v $c; done; ls -d /opt/claude /home/herdr/.claude /home/herdr/.codex 2>/dev/null' | wc -l)
  [ "$n" = 0 ] && ok "$v no claude/codex/node/git/python3 or agent dirs" || bad "$v unexpected agent tooling ($n)"
  hits=$(x sh -c 'grep -rIlE "sk-ant-|ANTHROPIC_API_KEY|OPENAI_API_KEY|CLAUDE_CODE_OAUTH" /etc /usr/local /home /opt /root 2>/dev/null' | wc -l)
  [ "$hits" = 0 ] && ok "$v no API key names/material in /etc /usr/local /home /opt" || bad "$v key-like strings in image files ($hits)"
  podman image inspect --format '{{json .Config.Env}}' "$tag" | grep -qiE 'KEY|TOKEN|SECRET|PASS' && bad "$v image ENV has secret-like name" || ok "$v image ENV has no secret-like name"
  # Entrypoint: static allowlist and dynamic dry run with dummy secrets in the pod env
  ep=$(x cat /usr/local/bin/herdr-entrypoint)
  alist=$(sed -n '/^env_args=(/,/^)/p; /^for var in HERDR_SOCKET_PATH/p' <<<"$ep")
  grep -qiE 'SECRET|TOKEN|API_KEY|PASSWORD|OIDC|ANTHROPIC|OPENAI|CLAUDE|CODEX' <<<"$alist" && bad "$v entrypoint allowlist names a secret" || ok "$v entrypoint allowlist has no secret names"
  out=$("${RUN[@]}" --tmpfs /home/herdr:rw,mode=1777 \
        -e HN_ENTRYPOINT_DRYRUN=1 -e ANTHROPIC_API_KEY=dummy-not-a-secret -e OPENSHELL_OIDC_CLIENT_SECRET=dummy-not-a-secret \
        -e CLAUDE_CODE_OAUTH_TOKEN=dummy-not-a-secret -e HN_ATTACH_CRED_FILE=/var/run/hn-attach/credential/env \
        --entrypoint /usr/local/bin/herdr-entrypoint "$tag" 2>&1)
  grep -q 'dummy-not-a-secret' <<<"$out" && bad "$v dry run leaked a dummy secret value" || ok "$v dry run output has no secret value"
  grep -E '^ENV (ANTHROPIC|OPENSHELL_OIDC|CLAUDE|OPENAI)' <<<"$out" >/dev/null && bad "$v dry run passes secret var names" || ok "$v dry run passes no secret vars"
  grep -qx 'ENV HN_ATTACH_CRED_FILE' <<<"$out" && grep -qx 'ENV HN_ATTACH_STATE_DIR' <<<"$out" && ok "$v dry run passes credential PATH variable only" || bad "$v dry run path vars"
  awk '/^\[server\]/{f=1;next} /^\[/{f=0} f&&/^headless_cols = 120/{a=1} f&&/^headless_rows = 40/{b=1} END{exit !(a&&b)}' <<<"$c" && ok "$v config server.headless 120x40 pinned" || bad "$v config headless size"
  out2=$("${RUN[@]}" --tmpfs /home/herdr:rw,mode=1777 -e HN_ENTRYPOINT_DRYRUN=1 -e OPENSHELL_GATEWAY=gw1 -e OPENSHELL_WORKSPACE=ws1 \
        -e OPENSHELL_SYSTEM_GATEWAY_DIR=/etc/hn-attach/gw -e OPENSHELL_OIDC_CLIENT_SECRET=dummy-not-a-secret -e HN_ATTACH_POLL_S=10 \
        --entrypoint /usr/local/bin/herdr-entrypoint "$tag" 2>&1)
  for n in OPENSHELL_GATEWAY OPENSHELL_WORKSPACE OPENSHELL_SYSTEM_GATEWAY_DIR HN_ATTACH_POLL_S; do grep -qx "ENV $n" <<<"$out2" || bad "$v dry run lacks $n"; done
  grep -q 'OIDC_CLIENT_SECRET\|dummy-not-a-secret' <<<"$out2" && bad "$v OIDC secret reached server env" || ok "$v OIDC secret never in server env; gateway name/path vars pass"
  # hn-attach defaults match image paths
  x sh -c 'grep -q "HN_ATTACH_SSH_CONFIG:-/etc/hn-attach/ssh_config" /usr/local/bin/hn-attach && grep -q "HN_ATTACH_STATE_DIR:-/run/hn-attach" /usr/local/bin/hn-attach && grep -q "HN_ATTACH_CRED_FILE:-/var/run/hn-attach/credential/env" /usr/local/bin/hn-attach && test -f /etc/hn-attach/ssh_config && test -d /run/hn-attach' && ok "$v hn-attach default paths exist in image" || bad "$v hn-attach default paths"
  # tmpfs dirs 0700
  perm=$("${RUN[@]}" --tmpfs /home/herdr:rw,mode=1777 \
        -e HN_ENTRYPOINT_DRYRUN=1 --entrypoint sh "$tag" -c '/usr/local/bin/herdr-entrypoint >/dev/null 2>&1; stat -c %a /run/hn-attach /run/herdr/state /run/herdr/cache' 2>&1 | tr '\n' ' ')
  [ "$perm" = "700 700 700 " ] && ok "$v runtime dirs 0700" || bad "$v runtime dir perms '$perm'"
done

# --- cross-variant structure ---
i() { podman image inspect --format "$2" "localhost/exp008d-herdr:$1-$label"; }
cfg() { podman image inspect --format '{{json .Config}}' "localhost/exp008d-herdr:$1-$label" | jq -cS 'del(.Labels)'; }
if podman image exists localhost/exp008d-herdr:hB-$label && podman image exists localhost/exp008d-herdr:hB2-$label; then
  [ "$(i hB '{{json .RootFS.Layers}}')" = "$(i hB2 '{{json .RootFS.Layers}}')" ] && ok "hB vs hB2 identical layer diff-ids" || bad "hB vs hB2 layers differ"
  [ "$(cfg hB)" = "$(cfg hB2)" ] && ok "hB vs hB2 identical config except labels" || bad "hB vs hB2 config differs beyond labels"
  [ "$(i hB '{{.Id}}')" != "$(i hB2 '{{.Id}}')" ] && [ "$(i hB '{{.Digest}}')" != "$(i hB2 '{{.Digest}}')" ] && ok "hB vs hB2 image id and digest differ" || bad "hB/hB2 digests equal"
  d=$(diff <(podman image inspect --format '{{range $k,$v := .Config.Labels}}{{$k}}={{$v}}{{"\n"}}{{end}}' localhost/exp008d-herdr:hB-$label | sort) \
           <(podman image inspect --format '{{range $k,$v := .Config.Labels}}{{$k}}={{$v}}{{"\n"}}{{end}}' localhost/exp008d-herdr:hB2-$label | sort) | grep -c '^[<>]')
  [ "$d" = 2 ] && ok "hB vs hB2 differ in exactly one label" || bad "hB/hB2 label diff count $d"
fi
if podman image exists localhost/exp008d-herdr:hA-$label && podman image exists localhost/exp008d-herdr:hB-$label; then
  nd=$(diff <(podman image inspect --format '{{range .RootFS.Layers}}{{.}}{{"\n"}}{{end}}' localhost/exp008d-herdr:hA-$label) \
            <(podman image inspect --format '{{range .RootFS.Layers}}{{.}}{{"\n"}}{{end}}' localhost/exp008d-herdr:hB-$label) | grep -c '^<')
  # herdr COPY layer + the later manifest-writing layer (and its descendants) differ; layers before herdr COPY are shared
  [ "$nd" -ge 1 ] && [ "$nd" -le 12 ] && ok "hA vs hB: $nd differing layers (herdr copy onward only)" || bad "hA vs hB layer diff count $nd"
fi
# Reproducibility
if [ "${REBUILD_CHECK:-0}" = 1 ]; then
  for v in hA hB hB2; do
    "$IMGDIR/build.sh" "$v" r2 >/dev/null 2>&1 || { bad "$v rebuild"; continue; }
    if [ "$(cat "$OUT_DIR/$v-r1/hn-attach-sha256" 2>/dev/null)" != "$(cat "$OUT_DIR/$v-r2/hn-attach-sha256")" ]; then
      skp "$v rebuild comparison: hn-attach input changed between r1 and r2 (not a reproducibility result)"; continue
    fi
    [ "$(podman image inspect --format '{{.Digest}} {{.Id}}' localhost/exp008d-herdr:$v-r1)" = "$(podman image inspect --format '{{.Digest}} {{.Id}}' localhost/exp008d-herdr:$v-r2)" ] \
      && ok "$v rebuild is bit-identical (digest and id)" || bad "$v rebuild differs"
  done
else
  skp "rebuild reproducibility (set REBUILD_CHECK=1)"
fi
echo "PASS $pass / FAIL $fail / SKIP $skip"
[ "$fail" = 0 ]
