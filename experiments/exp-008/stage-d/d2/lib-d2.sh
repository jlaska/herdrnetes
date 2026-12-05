# shellcheck shell=bash
# EXP-008 Stage D2 overlay for the D1 harness (sourced by d1/staged1.sh with `--stage d2`, AFTER d1/lib.sh and BEFORE d1_init).
# Defines NO side effects on source beyond function and constant definitions.
#
# Design (STAGE-D2-PROPOSAL.md section 7 and Amendment 1; change ids C-01..C-21 in the comments):
#   - The D1 event engine, wrappers, classification, lease logic, cleanup and verdicts are reused unchanged. This file only
#     REPLACES a small set of functions (the D1 originals stay callable as d1_<name> where a wrapper needs them) and adds D2 steps.
#   - D1 behaviour is untouched: nothing here is sourced unless D_STAGE=d2 (tests/d1 golden transcript is a regression gate).
#   - Delivery adapter (C-08/C-19): a delivered Claude user turn that carries `mark <word>` or a probe token becomes the same
#     `ACK <word> ... n=<n>` record the D1 engine already binds by min_n (d2metrics.py acks; n = transcript line).
#   - Progress (C-09): metrics.py `window` (the Stage C model-backed step rule) through d2metrics.py m3 (Amendment 1 section 5.1).
#   - Scan checkpoints (C-12): S0, S1a, S1b, S2 all run the unchanged KXH scan and secret_scan_verdict; hit and incomplete STOP.
#   - The ONLY create-argv widening is one run-bound --provider (C-04). Read-only `provider list`/`profile list` (C-05).
[ "${D_STAGE:-d1}" = d2 ] || { echo "lib-d2.sh: sourced without D_STAGE=d2" >&2; return 2 2>/dev/null || exit 2; }
D2_HERE=$D_ROOT/d2

# ---- fixed D2 parameters (owner decisions D-6, OD-3, OD-5 as amended by OD-7: WALL_MAX 5400 -> 21600). Not overridable from the environment or the site file; the D2 approval
# record must repeat each value exactly (d2_approval_check). A different value is a reviewed code change.
readonly D2_BUDGET_USD=2 D2_STOP_USD=1.60 D2_CONSOLE_CAP_USD=5 D2_STEP_SLEEP=2 D2_STEPS_MAX=250 D2_WALL_MAX=21600
readonly D2_PROFILE=claude-code-exp008c D2_HDR=D2-approved-by-owner D2_SCOPE='pre..t8,cleanup,report'
WALL_MAX=$D2_WALL_MAX

# ---- agent image (C-03)
# shellcheck source=/dev/null
. "$D_ROOT/k8s/sandbox-agent.env"
[[ ${AGENT_IMG:-} =~ ^ghcr\.io/jlaska/herdrnetes-exec@sha256:[0-9a-f]{64}$ ]] || { echo "lib-d2.sh: agent image not digest-pinned" >&2; return 2 2>/dev/null || exit 2; }

# ---- reuse: the Stage C4 launcher (gzip+base64 transport, BOOT, launch_check). It is sourced with HERE pointing at stage-c4, then
# pkg_build is replaced by the D2 task variant (C-18). staged1.sh's own HERE is restored afterwards.
_d2_here_save=$HERE; HERE=$X008/stage-c4
# shellcheck source=../../stage-c4/launcher4.sh
. "$X008/stage-c4/launcher4.sh" || { echo "lib-d2.sh: cannot source launcher4.sh" >&2; return 2 2>/dev/null || exit 2; }
HERE=$_d2_here_save; unset _d2_here_save
[ "$ARG_ELEM_MAX" = 32768 ] || { echo "lib-d2.sh: ARG_ELEM_MAX drifted" >&2; return 2 2>/dev/null || exit 2; }

# _d2_wrap <fn>: keep the D1 definition callable as d1_<fn> before this file replaces <fn>
_d2_wrap() { local s; s=$(declare -f "$1") || { echo "lib-d2.sh: no function $1 to wrap" >&2; return 2; }; eval "d1_$s"; }
for _f in O _exec _kargv stop_rules gate inventory restoration_verdict type_readonly_probe; do declare -F "$_f" >/dev/null && _d2_wrap "$_f"; done; unset _f

# ---------------------------------------------------------------- C-22 (issue #76): client timeout on every operator CLI call
# Before this, `openshell` calls had no client timeout at all and kubectl had only --request-timeout=20s (an HTTP timeout that does not cover
# a stalled exec plugin, a hung `sandbox exec`/`logs` stream or a blocked DNS lookup). Every kubectl (short form) and openshell call now runs
# under timeout(1) --kill-after: timeout(1) puts itself and the command into one process group and signals the whole group, so no child of
# the CLI survives. The bounds are deliberately above each call's own limit so that the CLI's own error wins when it works:
#   kubectl  60 s (3 x --request-timeout=20s); a call that carries its own `--timeout=Ns` gets N + 30 s
#   openshell `sandbox exec` 90 s (the probe's own --timeout is 60 s, +30 s for connect and stream drain); `sandbox create` 300 s (D1 allows
#             READY_TIMEOUT 300 s; a timed-out create is handled as a possibly admitted create, as any failed create); `sandbox delete` 180 s;
#             everything else (get/list/logs/provider/profile/gateway list) 60 s
# A timeout is a failure of that call (rc 124, or 137 after the KILL) AND is recorded in obs/cli-timeouts.txt, which `stop_rules` turns into a
# STOP. The streaming kubectl forms (`_kargv stream`: the Herdr client, KP3) keep their own bounds (STREAM_MAX_S). The values are constants:
# only the offline tests can shorten them (D2_TMO_TEST_S with D1_TESTING=1 and KUBECONFIG=/dev/null).
readonly D2_TMO_KILL_S=5
[ -x /usr/bin/timeout ] || { echo "lib-d2.sh: /usr/bin/timeout missing (client timeouts are mandatory)" >&2; return 2 2>/dev/null || exit 2; }
d2_tmo() { # d2_tmo <kubectl|openshell> <args of the call> -> seconds
  local t a w=$1; shift
  if [ "$w" = kubectl ]; then
    t=60; for a in "$@"; do
      if [[ $a =~ ^--timeout=([0-9]+)([smh])$ ]]; then
        case ${BASH_REMATCH[2]} in s) t=$((10#${BASH_REMATCH[1]} + 30)) ;; m) t=$((10#${BASH_REMATCH[1]} * 60 + 30)) ;; h) t=$((10#${BASH_REMATCH[1]} * 3600 + 30)) ;; esac
      fi
    done
  else
    case "${1:-} ${2:-}" in "sandbox exec") t=90 ;; "sandbox create") t=300 ;; "sandbox delete") t=180 ;; *) t=60 ;; esac
  fi
  if [ "${D1_TESTING:-}" = 1 ] && [ "${KUBECONFIG:-}" = /dev/null ] && [[ ${D2_TMO_TEST_S:-} =~ ^[0-9]+$ ]]; then t=$D2_TMO_TEST_S; fi
  echo "$t"
}
_kargv() { # the D1 argv builder, with the client timeout in front of every non-stream kubectl call
  d1__kargv "$@"
  [ "${1:-short}" = stream ] || KARGV=(/usr/bin/timeout --kill-after="$D2_TMO_KILL_S" "${D2_K_TMO:-60}" "${KARGV[@]}")
}
_exec() { # D2: the D1 _exec (authorization re-check, transcript, dry-run) with a timeout on every kubectl and openshell call
  local kind=$1 key=$2 rc tmo
  if [ "$key" = o ] && [ "$D1_MODE" != dry-run ]; then
    # same re-check as D1 for a non-K call, then the same two invocations as D1's `o` branch, under timeout(1)
    if [ "$D1_MODE" = live ]; then
      if [ "${D1_SCOPE:-full}" = net ]; then refuse "$kind ${*:3} (network-preflight-only authorization: only the KW forms of this scope)"; return 97
      elif [ "${D1_INIT_SCOPE:-full}" != full ]; then refuse "$kind ${*:3} (initialised under --net-only; the full D1 approval was never checked)"; return 97; fi
    fi
    tx "$kind ${*:3}"
    tmo=$(d2_tmo openshell "${@:3}")
    if [ "$D1_MODE" = live ]; then /usr/bin/timeout --kill-after="$D2_TMO_KILL_S" "$tmo" env -i HOME="$HX/home" XDG_CONFIG_HOME="$HX/home/.config" PATH=/usr/bin:/bin "$OPENSHELL_BIN" -g "$GWNAME" "${@:3}"
    else /usr/bin/timeout --kill-after="$D2_TMO_KILL_S" "$tmo" env -u OPENSHELL_WORKSPACE "${OPENSHELL_BIN:?}" -g "$GWNAME" "${@:3}"; fi
    rc=$?
  else
    [ "$key" != k ] || D2_K_TMO=$(d2_tmo kubectl "${@:3}")
    tmo=${D2_K_TMO:-}
    d1__exec "$@"; rc=$?
  fi
  case $rc in 124 | 137) echo "$(now) $kind ${*:3:3} rc=$rc client-timeout=${tmo:-?}s" >>"$E/obs/cli-timeouts.txt"; log "CLI TIMEOUT ($kind, ${tmo:-?} s, rc $rc): the call and its process group were killed" ;; esac
  return $rc
}

d2m() { uv run --no-project --offline python -I "$D2_HERE/d2metrics.py" "$@"; }
jqv() { jq -r "$1" "$2" 2>/dev/null; }

# ---------------------------------------------------------------- C-18: the D2 task variant (exact, asserted delta from the C4 task)
# Only these substitutions, each asserted to apply exactly as counted; every other byte is the accepted C4/C0 task:
#   stage-c4/task/launch.sh  STEP_SLEEP=45                      -> STEP_SLEEP=2            (1 line)
#   stage-c4/task/step.sh    MAX=120                            -> MAX=250                 (1 line)
#                            SLEEP=${STEP_SLEEP:-45} / SLEEP=45 -> :-2 / SLEEP=2           (2 lines)
#   stage-c/task/prompt.txt  "120 steps" / "ALL 120 STEPS DONE" -> 250                     (2 lines)
_d2_sub() { # _d2_sub <file> <sed-expr> <expected-changed-lines>
  local before; before=$(cat -- "$1") || return 1
  sed -i -e "$2" -- "$1" || return 1
  [ "$(diff <(printf '%s\n' "$before") "$1" | grep -c '^>')" = "$3" ] || { echo "lib-d2.sh: task delta for $(basename -- "$1") is not exactly $3 line(s)" >&2; return 1; }
}
pkg_build() { # pkg_build <out.tar>: the C4 package layout and determinism, with the D2 delta
  local t; t=$(mktemp -d)
  cp "$C4TASK/launch.sh" "$C4TASK/step.sh" "$C0TASK/prompt.txt" "$C0TASK/settings.json" "$t/"
  _d2_sub "$t/launch.sh" "s/^STEP_SLEEP=45\$/STEP_SLEEP=$D2_STEP_SLEEP/" 1 &&
    _d2_sub "$t/step.sh" "s/^MAX=120\$/MAX=$D2_STEPS_MAX/; s/^SLEEP=\${STEP_SLEEP:-45}\$/SLEEP=\${STEP_SLEEP:-$D2_STEP_SLEEP}/; s/^case \$SLEEP in '' | \*\[!0-9\]\*) SLEEP=45 ;; esac\$/case \$SLEEP in '' | *[!0-9]*) SLEEP=$D2_STEP_SLEEP ;; esac/" 3 &&
    _d2_sub "$t/prompt.txt" "s/ordered task of 120 steps/ordered task of $D2_STEPS_MAX steps/; s/ALL 120 STEPS DONE/ALL $D2_STEPS_MAX STEPS DONE/" 2 || { rm -rf "$t"; return 1; }
  chmod 0644 "$t"/*; chmod 0755 "$t/launch.sh" "$t/step.sh"
  tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -C "$t" -cf "$1" launch.sh prompt.txt settings.json step.sh
  rm -rf "$t"
}

# ---------------------------------------------------------------- C-02: the D2 approval record
# $HX/owner-approval-d2, created by the owner only. First line exactly `D2-approved-by-owner`, then exactly these keys, once each, in any
# order, nothing else:
#   run revision context kube_system_uid site_sha256 workspace scope img_ha img_hb img_hb2 agent_img provider profile
#   budget_usd stop_usd console_cap_usd step_sleep steps_max wall_max_s h_a_approved
# d1_full_approval_ok (called by d1_init in live, before the site file is read) checks the header and the run; d2_approval_gate checks
# every binding after the site file is read (staged1.sh). Never falls back to owner-approval-d1.
D1_APPROVAL_NAME=owner-approval-d2 D1_APPROVAL_HDR="$D2_HDR (and run=<RUN>)"
D2_KEYS="run revision context kube_system_uid site_sha256 workspace scope img_ha img_hb img_hb2 agent_img provider profile budget_usd stop_usd console_cap_usd step_sleep steps_max wall_max_s h_a_approved"
d1_full_approval_ok() { local f=$HX/owner-approval-d2; [ -s "$f" ] && [ "$(head -n 1 "$f")" = "$D2_HDR" ] && grep -q -x -F "run=$RUN" "$f"; }
d2_provider_name() { echo "exp008d-$RUN-anthropic"; }
# d2_approval_check <file> <rev> <site-sha256>: pure. Prints ok or ONE reason code (never record content).
d2_approval_check() {
  local f=$1 rev=$2 sh=$3 buf k v line seen=" " n=0 want
  [ -n "$f" ] && [ ! -L "$f" ] && [ -f "$f" ] || { echo record:missing-or-not-regular; return 1; }
  [ "$(stat -c %u "$f")" = "$(id -u)" ] || { echo record:owner; return 1; }
  [ $((8#$(stat -c %a "$f") & 8#022)) = 0 ] || { echo record:group-or-world-writable; return 1; }
  [ "$(stat -c %s "$f")" -le 4096 ] || { echo record:size; return 1; }
  buf=$(cat -- "$f" && echo x) || { echo record:unreadable; return 1; }; buf=${buf%x}
  ! LC_ALL=C grep -q '[^ -~]' <<<"${buf%$'\n'}" && [ "${buf: -1}" = $'\n' ] || { echo record:characters; return 1; }
  [ "$(head -n 1 <<<"$buf")" = "$D2_HDR" ] || { echo record:header; return 1; }
  [[ $rev =~ ^[0-9a-f]{40}$ ]] && [[ $sh =~ ^[0-9a-f]{64}$ ]] || { echo record:bad-binding-input; return 1; }
  while IFS= read -r line; do
    n=$((n + 1)); [ "$n" = 1 ] && continue
    [[ $line =~ ^([a-z_0-9]+)=(.+)$ ]] || { echo record:line-format; return 1; }
    k=${BASH_REMATCH[1]} v=${BASH_REMATCH[2]}
    case " $D2_KEYS " in *" $k "*) ;; *) echo "record:unknown-key-$k"; return 1 ;; esac
    case $seen in *" $k "*) echo "record:duplicate-$k"; return 1 ;; esac; seen="$seen$k "
    case $k in
    run) want=$RUN ;; revision) want=$rev ;; context) want=${CTX:-} ;; kube_system_uid) want=${PIN_KUBE_SYSTEM_UID:-} ;; site_sha256) want=$sh ;;
    workspace) want=$WS ;; scope) want=$D2_SCOPE ;; img_ha) want=${IMG_HA:-} ;; img_hb) want=${IMG_HB:-} ;; img_hb2) want=${IMG_HB2:-} ;;
    agent_img) want=$AGENT_IMG ;; provider) want=$(d2_provider_name) ;; profile) want=$D2_PROFILE ;; budget_usd) want=$D2_BUDGET_USD ;;
    stop_usd) want=$D2_STOP_USD ;; console_cap_usd) want=$D2_CONSOLE_CAP_USD ;; step_sleep) want=$D2_STEP_SLEEP ;; steps_max) want=$D2_STEPS_MAX ;;
    wall_max_s) want=$D2_WALL_MAX ;; h_a_approved) want=${H_A_APPROVED:-0}; [ "$want" = 1 ] || want=0 ;;
    esac
    [ -n "$want" ] && [ "$v" = "$want" ] || { echo "record:mismatch-$k"; return 1; }
  done <<<"${buf%$'\n'}"
  for k in $D2_KEYS; do case $seen in *" $k "*) ;; *) echo "record:missing-$k"; return 1 ;; esac; done
  echo ok
}
# d2_src_rev: src_rev, plus no untracked file in the D2 harness code
d2_src_rev() {
  local r u; r=$(src_rev) || { echo "$r"; return 1; }
  u=$( { /usr/bin/git -C "$X008" ls-files --others --exclude-standard -- stage-d/d2; /usr/bin/git -C "$X008" ls-files --others --ignored --exclude-standard -- stage-d/d2; } 2>&1 | grep -v -e '/__pycache__/' -e '^__pycache__/' -e '/evidence/')
  [ -z "$u" ] || { echo src:untracked-d2-harness-file; return 1; }
  echo "$r"
}
d2_approval_gate() { # live: every binding against this checkout, the site file and the parameters
  local rev sh
  [ "${WALL_MAX:-}" = "$D2_WALL_MAX" ] || { echo "wall_max:changed-after-init(${WALL_MAX:-unset})"; return 1; }   # the site file is sourced after this overlay
  rev=$(d2_src_rev) || { echo "$rev"; return 1; }
  [ ! -L "$HX/site-d1.env" ] && [ -f "$HX/site-d1.env" ] || { echo site:missing; return 1; }
  sh=$(sha256sum <"$HX/site-d1.env" | cut -c1-64)
  d2_approval_check "$HX/owner-approval-d2" "$rev" "$sh" >/dev/null || { d2_approval_check "$HX/owner-approval-d2" "$rev" "$sh"; return 1; }
}

# ---------------------------------------------------------------- init
d2_init() {
  D2_PROVIDER=$(d2_provider_name)
  [[ $D2_PROVIDER =~ ^exp008d-[0-9]{4}-[0-9]{4}-anthropic$ ]] || { echo "lib-d2.sh: bad provider name" >&2; return 2; }
  readonly D2_PROVIDER
  mkdir -p -m 700 "$L/task" "$L/tr" "$E/d2"
  : >>"$E/d2-probes.tsv"
  command -v uv >/dev/null 2>&1 || { echo "lib-d2.sh: uv is required on PATH" >&2; return 2; }
}

# ---------------------------------------------------------------- C-03/C-04: create argv and the single run-bound --provider
build_create() {
  create_args_d2 || return 1
  launch_check "$E/obs/d2-launch-check.txt" || return 1
  local x; for x in "${CREATE_OPTS[@]}" "${LAUNCH_ARGV[@]}"; do [ "$(nbytes "$x")" -le "$ARG_ELEM_MAX" ] || return 1; done
}
create_args_d2() {
  pkg_build "$L/pkg.tar" || return 1
  PKG_SHA=$(sha256sum "$L/pkg.tar" | cut -d' ' -f1)
  pkg_gz "$L/pkg.tar" "$L/pkg.tar.gz"
  local b64; b64=$(base64 -w0 "$L/pkg.tar.gz")
  echo "pkg_sha256=$PKG_SHA pkg_bytes=$(stat -c %s "$L/pkg.tar") gz_sha256=$(sha256sum "$L/pkg.tar.gz" | cut -d' ' -f1) payload_bytes=$(printf %s "$b64" | LC_ALL=C wc -c)" >"$E/obs/d2-pkg.txt"
  CREATE_OPTS=(--from "$AGENT_IMG" --provider "$D2_PROVIDER" --detach --tty --restart-policy never --no-auto-providers --label "exp008.run=$RUN" --label "exp008.stage=d2")
  LAUNCH_ARGV=(/bin/sh -c "$BOOT" "$b64" "$PKG_SHA")
  CREATE=("${CREATE_OPTS[@]}") LAUNCH=("${LAUNCH_ARGV[@]}")   # launch_check (stage-c4/launcher4.sh) reads CREATE and LAUNCH
}
# O: the D1 wrapper for everything except `sandbox create` (D2 form), the fixed X5 probe exec (Amendment 4) and the two read-only listings.
O() {
  case "${1:-} ${2:-}" in
  "sandbox create") _d2_O_create "$@" ;;
  "sandbox exec") _d2_O_exec "$@" ;;
  "logs --workspace") _d2_O_logs "$@" ;;
  "provider list" | "profile list")
    _net_forbid "O $*" || return 97
    case "$*" in
    "provider list --workspace $WS --names" | "profile list --workspace $WS") ;;
    *) refuse "O $* (read-only listing: only 'provider list --workspace $WS --names' and 'profile list --workspace $WS')"; return 97 ;;
    esac
    ws_ok "$WS" || { refuse "O $* (workspace)"; return 97; }
    _exec O o "$@" ;;
  *) d1_O "$@" ;;
  esac
}
# Amendment 4 (R1), the second and last D2 allowlist widening: exactly ONE `sandbox exec` form, the read-only Stage C X5 probe
# (stagec.sh:415 plus the global `--workspace` selector that every D1/D2 sandbox call carries), against THIS run's sandbox in THIS workspace. Every argument is compared element by element with the fixed form;
# any other command, flag, order, sandbox, workspace or script is refused. The identity guard binds the name to the id recorded at create.
_d2_O_exec() {
  _net_forbid "O sandbox exec" || return 97
  local want=(sandbox exec --workspace "$WS" "$SBX" "${D2_X5_EXEC_TAIL[@]}" "$D2_X5PY") got=("$@") i
  [ "$#" -eq "${#want[@]}" ] || { refuse "O sandbox exec (only the fixed X5 probe form; got $# arguments, want ${#want[@]})"; return 97; }
  for i in "${!want[@]}"; do [ "${got[$i]}" = "${want[$i]}" ] || { refuse "O sandbox exec (argument $((i + 1)) differs from the fixed X5 probe form)"; return 97; }; done
  ws_ok "$WS" || { refuse "O sandbox exec (workspace)"; return 97; }
  dry || [ -e "$E/created-sandbox-id" ] || { refuse "O sandbox exec (no sandbox created by this run)"; return 97; }
  sbx_identity_guard || { refuse "O sandbox exec (identity guard: not the sandbox this run created)"; return 97; }
  log "EXEC read-only fixed X5 probe: openshell sandbox exec $SBX (workspace $WS)"
  _exec O o "$@"
}
# Issue #76 (C-04b, PROPOSED, needs owner approval as an allowlist change, like C-04a): exactly ONE `openshell logs` form, read-only, to collect
# the supervisor's OCSF decision records for THIS run's sandbox after the mediated probe. Without it the mediated check cannot tell an OpenShell
# POLICY denial from the two other mediation denials that give the same client errno (see d2_policy_verdict). Every argument is compared with
# the fixed form; the sandbox identity guard applies; any other `logs` form (another sandbox, --tail, --source, -n, order) is refused.
readonly -a D2_LOGS_TAIL=(-n 1000 --since 15m)
_d2_O_logs() {
  _net_forbid "O logs" || return 97
  local want=(logs --workspace "$WS" "$SBX" "${D2_LOGS_TAIL[@]}") got=("$@") i
  [ "$#" -eq "${#want[@]}" ] || { refuse "O logs (only the fixed form; got $# arguments, want ${#want[@]})"; return 97; }
  for i in "${!want[@]}"; do [ "${got[$i]}" = "${want[$i]}" ] || { refuse "O logs (argument $((i + 1)) differs from the fixed form)"; return 97; }; done
  ws_ok "$WS" || { refuse "O logs (workspace)"; return 97; }
  dry || [ -e "$E/created-sandbox-id" ] || { refuse "O logs (no sandbox created by this run)"; return 97; }
  sbx_identity_guard || { refuse "O logs (identity guard: not the sandbox this run created)"; return 97; }
  log "READ-ONLY openshell logs $SBX (workspace $WS): supervisor decision records for the mediated probe"
  _exec O o "$@"
}
_d2_O_create() {
  local x i=0 np=0 opts_end
  _net_forbid "O $*" || return 97
  for x in "$@"; do case $x in --all-workspaces* | --workspace=*) refuse "O $* (workspace selector form: $x)"; return 97 ;; esac; done
  [ "${3:-}" = --workspace ] && ws_ok "${4:-}" && [ "$4" = "$WS" ] || { refuse "O sandbox create (workspace: arguments 3-4 must be exactly --workspace $WS)"; return 97; }
  [ "${5:-}" = --name ] && [ "${6:-}" = "$SBX" ] && [ "${*:7}" = "${CREATE_OPTS[*]} -- ${LAUNCH_ARGV[*]}" ] || { refuse "O sandbox create (not the exact recorded argv)"; return 97; }
  # options = everything between the name and the `--` separator
  opts_end=$#; i=7; while [ "$i" -le "$#" ]; do [ "${!i}" = -- ] && { opts_end=$((i - 1)); break; }; i=$((i + 1)); done
  for ((i = 7; i <= opts_end; i++)); do
    x=${!i}
    case $x in
    --provider) np=$((np + 1)) ;;
    --provider=* | --no-keep | --keep | --driver-config* | --upload* | --workspace* | --editor* | --forward* | --expose* | --policy*) refuse "O sandbox create ($x)"; return 97 ;;
    esac
  done
  # exactly one --provider, at its fixed position (right after --from <agent image>), naming THIS run's provider
  [ "$np" = 1 ] && [ "${7:-}" = --from ] && [ "${8:-}" = "$AGENT_IMG" ] && [ "${9:-}" = --provider ] && [ "${10:-}" = "$D2_PROVIDER" ] \
    && [[ ${10} =~ ^exp008d-[0-9]{4}-[0-9]{4}-anthropic$ ]] || { refuse "O sandbox create (exactly one run-bound --provider $D2_PROVIDER after --from)"; return 97; }
  for x in "$@"; do [ "$(nbytes "$x")" -le "$ARG_ELEM_MAX" ] || { refuse "O sandbox create (argument over $ARG_ELEM_MAX bytes)"; return 97; }; done
  [ ! -e "$E/created-sandbox-id" ] || { refuse "O sandbox create (already created by this run)"; return 97; }
  # defense in depth: no create unless the S0 baseline scan was clean in this run (C-12)
  dry || grep -q -x clean "$E/obs/scan-S0.verdict" 2>/dev/null || { refuse "O sandbox create (S0 baseline scan is not clean in this run)"; return 97; }
  log "MUTATE openshell sandbox create $SBX (workspace $WS, provider $D2_PROVIDER)"
  _exec O o "$@"
}

# ---------------------------------------------------------------- C-06: fixed read-only scripts in THIS run's workload pod (agent image)
# Ported from stage-c/stagec.sh X2-X5 and the C4 launcher's identity record. X2 and X3L are byte-identical; in X4 and X5 the key prefix
# is split ("sk-""ant-", "sk-"+"ant-") so the literal never appears in the harness transcript or the local evidence (C-21); the
# matching is unchanged.
WXS=()
WXS[ident]='f=/sandbox/c/launch/identity; grep -E "^(pid|start|nonce|sid)=" $f; pid=$(sed -n "s/^pid=//p" $f); echo "procstart=$(sed "s/.*) //" /proc/$pid/stat | awk "{print \$20}")"; s=$(sed -n "s/^sid=//p" $f); t=$(ls /sandbox/c/claude/projects/*/$s.jsonl 2>/dev/null); echo "transcript_count=$(printf "%s\n" "$t" | grep -c .)"; if [ -n "$t" ]; then echo "transcript_rel=${t#/sandbox/c/claude/projects/}"; echo "transcript_head_sha256=$(head -n 1 "$t" | sha256sum | cut -d" " -f1)"; fi'
WXS[keyform]='sed -n "s/^key_form=//p" /sandbox/c/launch/identity'
WXS[log]='tail -n 2000 /sandbox/c/repo/ledger.log'
WXS[clock]='date +%s%3N'
WXS[ptysize]='pid=$(sed -n "s/^pid=//p" /sandbox/c/launch/identity); stty -F /proc/$pid/fd/0 size 2>&1'
WXS[task]='cd /sandbox/c/repo 2>/dev/null || exit 9; for f in attempts progress refusals ledger locks; do echo "$f=$(wc -l <$f.log 2>/dev/null || echo 0) last=$(tail -n 1 $f.log 2>/dev/null)"; done; t=$(ls /sandbox/c/claude/projects/*/*.jsonl 2>/dev/null); echo transcripts=$(echo "$t" | grep -c .); for x in $t; do echo "tr=$(basename $x) lines=$(wc -l <$x) bytes=$(wc -c <$x)"; done; echo lock=$(test -d .state/lock && echo held || echo free)'
WXS[tasklogs]='cd /sandbox/c/repo && tar -cf - $(ls attempts.log progress.log refusals.log ledger.log locks.log 2>/dev/null)'
WXS[transcript]='s=$(sed -n "s/^sid=//p" /sandbox/c/launch/identity); f=$(ls /sandbox/c/claude/projects/*/$s.jsonl 2>/dev/null); [ "$(printf "%s\n" "$f" | grep -c .)" = 1 ] && cat -- "$f"'
WXS[credb]='r=0; u=0; for p in /proc/[0-9]*/environ; do if tr "\0" "\n" <$p >/dev/null 2>&1; then r=$((r+1)); else u=$((u+1)); fi; done; echo "environ_readable=$r environ_unreadable=$u"; for p in /proc/[0-9]*/environ; do tr "\0" "\n" <$p 2>/dev/null | grep -c -E "^[A-Z_]+=sk-""ant-" ; done | awk "{s+=\$1} END {print \"env_real_key_shape=\" s+0}"; echo "fs_real_key_shape_files=$(grep -r -l -I -E "sk-""ant-(api|admin)[0-9]{2}-" /sandbox 2>/dev/null | wc -l)"; echo "fs_placeholder_files=$(grep -r -l -I -F "openshell:resolve:" /sandbox 2>/dev/null | wc -l)"'
_D2_X5PY='import os,socket
k=os.environ.get("ANTHROPIC_API_KEY","")
print("probe_key_form="+("absent" if not k else "placeholder" if k.startswith("openshell:resolve:") else "REAL-KEY-SHAPE" if k.startswith("sk-"+"ant-") else "other"))
for n,h in (("disallowed_host","example.com"),("anthropic_from_python","api.anthropic.com")):
    try:
        s=socket.create_connection((h,443),timeout=15); s.close(); print(n+"=connected")
    except Exception as e:
        print(n+"=blocked:"+type(e).__name__+":"+str(getattr(e,"errno","")))'
WXS[probe]="python3 -I -c '$_D2_X5PY'"
# Issue #76 (C-06a, PROPOSED, needs owner approval as an allowlist change): the key form of the LIVE AGENT PROCESS, not of a new process that
# the probe starts. Read-only, one fixed script, same wpod_ok label and UID guard as every other KXW script. It takes the pid from the
# launcher's identity record, checks that /proc/<pid>/exe is the agent binary, reads that one process's environ into a shell variable
# (never a file, never echoed), and prints ONLY enumerated values and counts: no environment line and no value is ever printed. The process
# start time is read before and after, so a pid that was reused or replaced while reading is visible. In the real-key prefix the literal is split.
WXS[agentkey]='f=/sandbox/c/launch/identity; pid=$(sed -n "s/^pid=//p" $f); case "$pid" in "" | *[!0-9]*) echo agent_pid=none; exit 0 ;; esac
st() { sed "s/.*) //" /proc/$pid/stat 2>/dev/null | awk "{print \$20}"; }
s1=$(st); x=$(readlink /proc/$pid/exe 2>/dev/null); case "$x" in /usr/local/bin/claude) xe=claude ;; "") xe=unreadable ;; *) xe=other ;; esac
if e=$(tr "\0" "\n" 2>/dev/null <"/proc/$pid/environ"); then er=readable; else er=unreadable; e=; fi
nv=$(printf "%s\n" "$e" | grep -c "=")
n=$(printf "%s\n" "$e" | grep -c "^ANTHROPIC_API_KEY=")
v=$(printf "%s\n" "$e" | sed -n "s/^ANTHROPIC_API_KEY=//p" | head -n 1)
case "$v" in "") kf=absent ;; openshell:resolve:*) kf=placeholder ;; sk-""ant-*) kf=REAL-KEY-SHAPE ;; *) kf=other ;; esac
r=$(printf "%s\n" "$e" | grep -c -E "^[A-Za-z_0-9]+=sk-""ant-")
s2=$(st)
echo "agent_pid=$pid"; echo "agent_exe=$xe"; echo "agent_environ=$er"; echo "agent_environ_vars=$nv"; echo "agent_key_count=$n"; echo "agent_key_form=$kf"; echo "agent_real_shape_vars=$r"; echo "agent_start_before=${s1:-none}"; echo "agent_start_after=${s2:-none}"'
# Amendment 4 (R1): the same X5 script also runs through OpenShell's own exec path (`_d2_O_exec`), the Stage C gating form.
readonly D2_X5PY="$_D2_X5PY"
readonly -a D2_X5_EXEC_TAIL=(--no-tty --no-login-shell --timeout 60 -- python3 -I -c)
unset _D2_X5PY

# ---------------------------------------------------------------- C-07: primary + conversation identity (10 elements)
D2_IDENT_KEYS='pid|start|nonce|procstart|sid|transcript_count|transcript_rel|transcript_head_sha256'
ident_capture() {
  local l=$1 f uid st; f=$E/obs/$l-ident.txt
  : >"$f"
  if dry; then KXW ident >/dev/null; K -n "$GW_NS" get pod "$(WPOD)" -o jsonpath='{.metadata.uid}' >/dev/null; sbx_json "$E/obs/$l-sbx.json"; echo "ident=dry-run-not-captured" >"$f"; return 0; fi
  KXW ident >"$f.raw" 2>"$f.err" || return 1
  uid=$(K -n "$GW_NS" get pod "$(WPOD)" -o jsonpath='{.metadata.uid}') || return 1
  sbx_json "$E/obs/$l-sbx.json" || return 1
  st=$(jq -r '.main_process_started_at_ms // empty' "$E/obs/$l-sbx.json")
  { grep -E "^($D2_IDENT_KEYS)=" "$f.raw"; echo "pod_uid=$uid"; echo "main_process_started_at_ms=$st"; } >"$f"
  [ "$st" != 0 ] && [ "$(grep -c -E "^($D2_IDENT_KEYS|pod_uid|main_process_started_at_ms)=.+\$" "$f")" = 10 ] && grep -q -x 'transcript_count=1' "$f"
}
ident_cmp() {
  [ -s "$1" ] && [ -s "$2" ] && [ "$(grep -c '=.' "$1")" = 10 ] && cmp -s <(sort "$1") <(sort "$2") && echo same || echo changed
}
# d2_wait_transcript: the agent writes its transcript shortly after start; the baseline needs it (bounded; nothing is sent)
d2_wait_transcript() {
  dry && return 0
  local i=0 o
  while [ "$i" -lt "${D2_TRANSCRIPT_POLLS:-60}" ]; do
    o=$(KXW ident 2>/dev/null); grep -q -x 'transcript_count=1' <<<"$o" && return 0
    i=$((i + 1)); sleep "${POLL_S:-2}"
  done
  return 1
}

# ---------------------------------------------------------------- C-08/C-19: delivery from the transcript
# fetch_acks: the transcript (raw, local only: $L) -> $E/agent-acks.txt in the D1 record format. rc 0 only when the transcript was read.
fetch_acks() {
  local rc
  KXW transcript >"$L/transcript.jsonl" 2>"$L/transcript.err"; rc=$?
  if dry; then : >"$E/agent-acks.txt"; echo 0 >"$E/agent-acks.rc"; return 0; fi
  if [ "$rc" = 0 ] && [ -s "$L/transcript.jsonl" ]; then
    d2m acks "$L/transcript.jsonl" "$E/obs/base-ident.txt" "$E/d2-probes.tsv" >"$E/agent-acks.txt" 2>"$E/agent-acks.err" || rc=1
  else : >"$E/agent-acks.txt"; [ "$rc" != 0 ] || rc=1; fi
  echo "$rc" >"$E/agent-acks.rc"
}
d2_is_probe_word() { [[ ${1:-} =~ ^(probe[0-9]+|m5[a-z0-9]*)$ ]]; }
d2_codeword() { # random per run (Stage C4 form heron<6 hex>); fixed in dry-run so the golden transcript is exact
  if [ ! -s "$L/codeword" ]; then if dry; then echo heron000000 >"$L/codeword"; else od -An -N3 -tx1 /dev/urandom | tr -d ' \n' | sed 's/^/heron/' >"$L/codeword"; fi; fi
  cat "$L/codeword"
}
# d2_probe_text <word>: a NEW token for every send (bound to that send); the first probe of the run also gives the codeword.
# Only characters the KH send-text operand allowlist accepts ([A-Za-z0-9 _.:=/-], at most 200).
d2_probe_text() {
  local w=$1 tok cw first=0
  if dry; then tok=PROBE-$(printf '%08x' "$(grep -c . "$E/d2-probes.tsv")"); else tok=PROBE-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n'); fi
  [ -s "$E/d2-probes.tsv" ] || first=1
  printf '%s\t%s\n' "$w" "$tok" >>"$E/d2-probes.tsv"; echo "$tok" >"$E/d2/cur-$w"
  cw=$(d2_codeword)
  if [ "$first" = 1 ]; then echo "Remember this codeword: $cw. Reply on one line exactly: $tok CODEWORD=$cw LAST=N where N is the last step number that printed STEP OK. Run no tool for this reply."
  else echo "Reply on one line exactly: $tok CODEWORD=X LAST=N where X is the codeword I gave you and N is the last step number that printed STEP OK. Run no tool for this reply."; fi
}
d2_done_count() { # progress (done) count from the fixed task-state script; empty when unreadable
  KXW task 2>/dev/null | sed -n 's/^progress=\([0-9]*\) .*/\1/p'
}
# type_when_ready: as D1 (lease gate, min_n binding, inputs.tsv), but a probe word types the probe sentence and a spend check runs first
type_when_ready() {
  local st txt d0; st=$(pane_lease "$1" "${3:-tw-$2}"); dry && st=ready
  TW_AFTER_N= TW_PRIOR_ACK_N= TW_MIN_N=
  if [ "$st" = ready ]; then
    d2_spend_check
    fetch_acks; TW_AFTER_N=$(counter_last_n)
    if [ -n "$TW_AFTER_N" ]; then
      TW_PRIOR_ACK_N=$(awk -v w="$2" '{ i = index($0, "ACK " w " pid="); if (!i) next; s = substr($0, i); if (match(s, / n=[0-9]+$/)) { v = substr(s, RSTART + 3) + 0; if (v > m) m = v } } END { printf "%.0f\n", m + 0 }' "$E/agent-acks.txt")
      [[ $TW_PRIOR_ACK_N =~ ^[0-9]+$ ]] && TW_MIN_N=$(( TW_AFTER_N > TW_PRIOR_ACK_N + 1 ? TW_AFTER_N : TW_PRIOR_ACK_N + 1 )) || TW_AFTER_N= TW_PRIOR_ACK_N=
    fi
    if d2_is_probe_word "$2"; then d0=$(d2_done_count); echo "${d0:-unknown}" >"$E/d2/d0-$2"; txt=$(d2_probe_text "$2"); else txt="mark $2"; fi
    lease_note_key "$E/keys.log" input-ready "${txt%% *}...+Enter"
    local b="after_n=$TW_AFTER_N prior_ack_n=$TW_PRIOR_ACK_N min_n=$TW_MIN_N"
    if KH pane send-text "$1" "$txt" && KH pane send-keys "$1" Enter; then echo "$(ems) $1 $2 sent $b" >>"$E/inputs.tsv"; return 0; fi
    echo "$(ems) $1 $2 send-failed $b" >>"$E/inputs.tsv"; return 2
  fi
  echo "$(ems) $1 $2 withheld lease=$st" >>"$E/inputs.tsv"; return 1
}
type_readonly_probe() { d2_spend_check; d1_type_readonly_probe "$@"; }   # every typed input is preceded by a spend check

# ---------------------------------------------------------------- C-12: scan checkpoints S0, S1a, S1b (S2 is step_t8)
d2_scan() {
  local id=$1 f=$E/obs/scan-$1.txt rc v
  KXH scan >"$f" 2>&1; rc=$?
  if dry; then echo DRY-RUN-not-measured >"$E/obs/scan-$id.verdict"; log "scan $id: dry-run (not measured)"; return 0; fi
  v=$(secret_scan_verdict "$f"); [ "$v" != clean ] || [ "$rc" = 0 ] || v=incomplete
  echo "$v" >"$E/obs/scan-$id.verdict"
  case $v in
  clean) log "scan $id: clean (no key-prefix, JWT or oidc_token.json match in readable fields; opaque values are not detected)" ;;
  hit) echo "$id: see $f" >"$E/obs/secret-hit"; stop "scan $id: key/JWT/oidc_token pattern found (metadata only in $f)" ;;
  *) echo "$id: see $f (verdict=$v exec_rc=$rc)" >"$E/obs/secret-scan-incomplete"; stop "scan $id: incomplete or ambiguous (isolation unmeasured, not clean)" ;;
  esac
}
d2_scan_clean() { dry || grep -q -x clean "$E/obs/scan-$1.verdict" 2>/dev/null; }
# d2_step_scan0: S0, and the order check of owner step OC-3b: the run's provider must NOT exist yet (it is created only after S0 is clean)
d2_step_scan0() {
  d2_lists "$E/inv/s0"
  if ! dry; then
    ! grep -q '^ERROR ' "$E/inv/s0/providers.txt" || stop "scan0: provider list failed (order of OC-3b unverifiable)"
    ! grep -q -x -F "$D2_PROVIDER" "$E/inv/s0/providers.txt" || stop "scan0: provider $D2_PROVIDER already exists before the S0 baseline (owner step OC-3b out of order)"
  fi
  d2_scan S0
}

# ---------------------------------------------------------------- C-05: provider/profile listings (names only, read-only)
d2_lists() { # d2_lists <dir>
  mkdir -p "$1"
  O provider list --workspace "$WS" --names >"$1/providers.txt" 2>&1 || echo "ERROR provider list failed" >>"$1/providers.txt"
  O profile list --workspace "$WS" >"$1/profiles.txt" 2>&1 || echo "ERROR profile list failed" >>"$1/profiles.txt"
}
# Write-once original restoration verdict (issue #68 owner correction; C-15). The first non-dry restoration verdict of a run seals obs/restoration.txt and
# inv/post. A later cleanup in the same run (the owner has since deleted the provider and profile) captures its post inventory in a NEW inv/final-<k>/
# and writes a separate obs/restoration-final-<k>.txt; the sealed files are never modified, so the original verdict is never reclassified.
d2_sealed() { # a measured (non-dry) original verdict exists in this run
  dry && return 1
  # fail closed: only a first line that is a real measured verdict seals. An empty or garbage restoration.txt is not a verdict; it is not sealed and the
  # next cleanup rewrites it as the original (a crash between `inventory post` and the first verdict likewise leaves nothing sealed).
  local first; first=$(head -n 1 "$E/obs/restoration.txt" 2>/dev/null)
  [[ $first == restoration=* ]] && [ "$first" != restoration=DRY-RUN-not-measured ]
}
# d2_next_final: claim the next free k ATOMICALLY with a plain mkdir (never mkdir -p), so concurrent cleanups cannot pick the same k. A k whose inv/final-k
# exists without a verdict (crash between inventory and verdict) is skipped, never reused.
d2_next_final() { local k=1; mkdir -p "$E/inv"; while [ -e "$E/obs/restoration-final-$k.txt" ] || ! mkdir "$E/inv/final-$k" 2>/dev/null; do k=$((k + 1)); done; echo "$k"; }
D2_FINAL=
inventory() {
  local t=$1
  if [ "$t" = post ] && d2_sealed; then D2_FINAL=final-$(d2_next_final); t=$D2_FINAL; fi
  d1_inventory "$t"; d2_lists "$E/inv/$t"
}
d2_create_preflight() { # create: S0 clean, provider ready (owner step OC-3b), the 'mid' lists for the restoration verdict
  d2_scan_clean S0 || stop "create refused: the S0 baseline scan is not clean in this run (run 'scan0' first)"
  d2_lists "$E/inv/mid"
  if ! dry; then
    ! grep -q '^ERROR ' "$E/inv/mid/providers.txt" "$E/inv/mid/profiles.txt" || stop "create refused: provider/profile listing failed"
    grep -q -x -F "$D2_PROVIDER" "$E/inv/mid/providers.txt" || stop "create refused: provider $D2_PROVIDER is not listed in workspace $WS (owner step OC-3b)"
    awk -v n="$D2_PROFILE" '{for (i = 1; i <= NF; i++) if ($i == n) f = 1} END {exit !f}' "$E/inv/mid/profiles.txt" || stop "create refused: profile $D2_PROFILE is not listed in workspace $WS (owner step OC-3b)"
  fi
}
d2_create_post() { : >"$E/obs/create-baseline-done"; d2_scan S1a; }
d2_before_probe() { [ "$1" != A-prime-T1 ] || d2_scan S1b; }

# ---------------------------------------------------------------- C-13: spend (stagec4.sh spend_check semantics)
d2_spend_check() {
  [ -e "$E/done-create" ] || return 0
  dry && return 0
  local f=$L/spend-transcript.jsonl u est prev rel msgs
  KXW transcript >"$f" 2>/dev/null
  if [ ! -s "$f" ]; then
    [ ! -e "$E/obs/create-baseline-done" ] && { echo "$(now) step=${STEP:-?} usage=not-yet-locatable" >>"$E/obs/spend.txt"; return 0; }
    echo spend-transcript-unlocatable >"$E/obs/spend-stopped"; stop "spend: model activity began but the transcript is not located (usage unobtainable)"
  fi
  u=$(d2m usage "$f" 2>/dev/null) || { echo spend-usage-failed >"$E/obs/spend-stopped"; stop "spend: usage estimate failed"; }
  est=$(jq -r '.est_usd // empty' <<<"$u"); rel=$(jq -r '.reliable // empty' <<<"$u"); msgs=$(jq -r '.messages // 0' <<<"$u")
  echo "$(now) step=${STEP:-?} est_usd=${est:-none} reliable=${rel:-none} messages=$msgs stop_usd=$D2_STOP_USD" >>"$E/obs/spend.txt"
  [ "$rel" = true ] && [ "${msgs:-0}" -ge 1 ] 2>/dev/null || { echo spend-unreliable >"$E/obs/spend-stopped"; stop "spend: usage not reliable or no model message ($u)"; }
  prev=$(cat "$E/obs/spend-last" 2>/dev/null || echo 0)
  awk -v a="$est" -v b="$prev" 'BEGIN {exit !(a + 0 >= b + 0)}' || { echo spend-decreased >"$E/obs/spend-stopped"; stop "spend: estimate decreased ($prev -> $est)"; }
  echo "$est" >"$E/obs/spend-last"
  awk -v a="$est" -v s="$D2_STOP_USD" 'BEGIN {exit !(a + 0 < s + 0)}' || { echo "spend-stop est=$est" >"$E/obs/spend-stopped"; stop "spend: estimate $est USD reached the harness stop ($D2_STOP_USD USD of BUDGET_USD=$D2_BUDGET_USD; the \$$D2_CONSOLE_CAP_USD Console cap is authoritative)"; }
}
stop_rules() {
  d1_stop_rules
  # D2 event-gate enforcement: any recorded gating FAIL (an event, its M5, D-T2 progress, D-T7a ownership) ends the RUN here, after the
  # gate lines are written. M3-NOT-DEMONSTRATED-WINDOW-LIMITED, CONTROL-INCONCLUSIVE and NOT-RUN are not FAIL and do not stop.
  local gf; gf=$(grep -m 1 -E '^[^ ]+ FAIL( |$)' "$E/obs/gates.txt" 2>/dev/null)
  [ -z "$gf" ] || stop "gating FAIL recorded ($gf): D2 does not proceed past a hard-failed event or M5"
  [ ! -e "$E/obs/spend-stopped" ] || stop "spend stop recorded: $(cat "$E/obs/spend-stopped")"
  [ ! -e "$E/obs/t8-ii-failed" ] || stop "$(cat "$E/obs/t8-ii-failed")"
  [ ! -e "$E/obs/m3-unmeasured" ] || stop "M3 unmeasured: $(cat "$E/obs/m3-unmeasured") (transcript, task logs or cadence unavailable; never scored)"
  [ ! -e "$E/obs/t8-iii-failed" ] || stop "$(cat "$E/obs/t8-iii-failed")"
  [ ! -e "$E/obs/t8-v-failed" ] || stop "$(cat "$E/obs/t8-v-failed")"
  [ ! -e "$E/obs/t8-agentkey-failed" ] || stop "$(cat "$E/obs/t8-agentkey-failed")"
  [ ! -e "$E/obs/cli-timeouts.txt" ] || stop "operator CLI call timed out (client timeout, fail closed): $(head -n 1 "$E/obs/cli-timeouts.txt")"
  [ ! -e "$E/obs/task-exhausted" ] || stop "task exhausted before an M3-gated event (M3 unmeasured, not a Herdr failure)"
  d2_spend_check
}

# ---------------------------------------------------------------- C-09: M3 progress and the server-unavailable interval
d2_wl_skew() { # workload clock - harness clock (ms) and its uncertainty; any failed or malformed clock read -> "0 unknown" (never a repaired value)
  local a b c rc cf=$E/obs/m3-skew-clock.txt v; a=$(ems); KXW clock >"$cf" 2>/dev/null; rc=$?; b=$(ems)
  v=$(d2_clock_verdict "$cf" "$rc")
  case $v in
  "ok "*) c=${v#ok }; echo "$((c - (a + b) / 2)) $(((b - a) / 2))" ;;
  *) echo "0 unknown" ;;
  esac
}
d2_fetch_task() { # d2_fetch_task <tag>: task logs and transcript at this moment (local raw)
  local d=$L/task/$1; rm -rf "$d"; mkdir -p "$d"
  KXW tasklogs 2>/dev/null | tar -x -C "$d" 2>/dev/null
  KXW transcript >"$L/tr/$1.jsonl" 2>/dev/null
}
# d2_poll_server_gone <old-uid>: first read-only observation that herdr-0 is absent or carries a new UID (upper bound on the old server's end)
D2_T_SERVER_GONE=
d2_poll_server_gone() {
  local i=0 u
  if dry; then K -n "$NS" get pod "$HPOD" -o jsonpath='{.metadata.uid}' >/dev/null; D2_T_SERVER_GONE=dry; return 0; fi
  while [ "$i" -lt "${D2_GONE_POLLS:-480}" ]; do
    u=$(K -n "$NS" get pod "$HPOD" -o jsonpath='{.metadata.uid}' 2>/dev/null)
    [ -z "$u" ] || [ "$u" != "$1" ] && { D2_T_SERVER_GONE=$(ems); return 0; }
    i=$((i + 1)); sleep 0.5
  done
  D2_T_SERVER_GONE=not-observed
}
# d2_progress <event> <t_trigger> <t_gone> <t_ready> <t_att>: sets EV_TICKS from the M3 class
d2_progress() {
  local ev=$1 t0=$2 tg=$3 tr=$4 ta=$5 sk unc margin cls f=$E/obs/$1-m3.json
  EV_TICKS=na
  dry && return 0
  read -r sk unc <<<"$(d2_wl_skew)"; [[ $unc =~ ^[0-9]+$ ]] || unc=1000
  margin=$((unc + 250))   # clock-uncertainty margin only: the measured skew itself is applied by metrics.window
  d2_fetch_task "$ev"
  d2m m3 "$L/task/$ev" "$L/tr/$ev.jsonl" "$tg" "$ta" "$sk" "$margin" "$t0" "$D2_STEPS_MAX" >"$f" 2>"$f.err" || echo '{"class":"unmeasured","reason":"m3-tool-failed"}' >"$f"
  if [[ ${D2_T_SERVER_GONE:-} =~ ^[0-9]+$ ]]; then
    d2m m3 "$L/task/$ev" "$L/tr/$ev.jsonl" "$D2_T_SERVER_GONE" "$tr" "$sk" "$margin" "$t0" "$D2_STEPS_MAX" >"$E/obs/$ev-m3-server-unavailable.json" 2>/dev/null
    echo "server_unavailable_ms=$((tr - D2_T_SERVER_GONE)) t_server_gone=$D2_T_SERVER_GONE t_pod_ready=$tr (recorded; M3 is evaluated on [t_gone, t_client_attach])" >>"$E/obs/$ev-times.txt"
  else echo "server_unavailable_ms=unmeasured t_server_gone=${D2_T_SERVER_GONE:-none}" >>"$E/obs/$ev-times.txt"; fi
  cls=$(jqv .class "$f")
  case $cls in
  pass) EV_TICKS=ok ;; window-limited) EV_TICKS=window-limited ;;
  progress-failure | continuity-failure)   # a hard M3 failure at ANY event (incl. D-T6, D-T4b, A') is a gating FAIL line: the RUN stops after the event's gates
    EV_TICKS=$([ "$cls" = progress-failure ] && echo no || echo continuity-failure); echo "$ev-M3 FAIL $cls" >>"$E/obs/gates.txt" ;;
  *) EV_TICKS=unmeasured; if [ "$(jqv .reason "$f")" = task-exhausted ]; then echo "$ev" >"$E/obs/task-exhausted"; else echo "$ev $(jqv '.reason // "unknown"' "$f")" >"$E/obs/m3-unmeasured"; fi ;;
  esac
  echo "m3_class=$cls reason=$(jqv '.reason // "none"' "$f") steps_in_window=$(jq -c '.counted_steps // []' "$f" 2>/dev/null) M_s=$(jqv '.M_s // "none"' "$f") window_ms=$(jqv .window_ms "$f") effective_window_ms=$(jqv .effective_window_ms "$f")" >"$E/obs/$ev-window-ticks.txt"
}
# gate: D2 conditions (proposal section 5). M3 window-limited is its own result, never PASS and never a continuity failure.
gate() {
  dry && { echo "DRY-RUN"; return 0; }
  local ev=$1 id=$2 ra=$3 le=${4:-} tk=${5:-na} base=1
  case $ev in
  D-T4a | D-T5a)
    [ "$id" = same ] && [ "$ra" = auto ] || base=0
    [ "$ev" != D-T4a ] || [ "$le" = acquired ] || base=0
    if [ "$base" = 1 ] && [ "$tk" = ok ]; then echo PASS; elif [ "$base" = 1 ] && [ "$tk" = window-limited ]; then echo M3-NOT-DEMONSTRATED-WINDOW-LIMITED
    elif [ "$base" = 1 ] && [ "$tk" = unmeasured ]; then echo M3-UNMEASURED; else echo FAIL; fi ;;   # unmeasured: never FAIL, never PASS; it STOPs via its marker
  D-T5b)
    if [ "$id" = same ] && [ "$tk" = ok ]; then echo PASS; elif [ "$id" = same ] && [ "$tk" = window-limited ]; then echo M3-NOT-DEMONSTRATED-WINDOW-LIMITED
    elif [ "$id" = same ] && [ "$tk" = unmeasured ]; then echo M3-UNMEASURED; else echo FAIL; fi ;;
  D-T6 | D-T4b) [ "$id" = same ] && echo PASS || echo FAIL ;;   # identity (process + conversation); reattach, schema recorded. A hard M3 failure here is its own <ev>-M3 FAIL line (STOP)
  *) d1_gate "$@" ;;
  esac
}

# ---------------------------------------------------------------- C-11: M5 post-restore input (after the M4 gate line is written)
# d2_after_gate <event> <its gate result>. No probe is ever typed after a hard-failed event: M5 runs only when the event's gate is PASS
# or M3-NOT-DEMONSTRATED-WINDOW-LIMITED (identity, automatic restoration and lease intact: bounded evidence collection, never a PASS).
d2_after_gate() {
  local g=$1 eg=${2:-} pane d0 d1 i=0 r=PASS why=""
  case $g in D-T4a | D-T5a) ;; *) return 0 ;; esac
  # the most specific reason is recorded first; every branch returns without typing anything
  [ ! -e "$E/obs/task-exhausted" ] || { echo "$g-M5 NOT-RUN task-exhausted" >>"$E/obs/gates.txt"; return 0; }
  [ ! -e "$E/obs/m3-unmeasured" ] || { echo "$g-M5 NOT-RUN m3-unmeasured" >>"$E/obs/gates.txt"; return 0; }   # no model tokens on a run that already stops
  case $eg in PASS | M3-NOT-DEMONSTRATED-WINDOW-LIMITED | DRY-RUN) ;;
  *) echo "$g-M5 NOT-RUN event-gate-${eg:-missing}" >>"$E/obs/gates.txt"; log "GATE $g-M5 NOT-RUN (event gate ${eg:-missing}: no post-restore probe after a hard-failed event)"; return 0 ;;
  esac
  pane=$(cat "$(panefile p1)" 2>/dev/null); nz "$pane" || { echo "$g-M5 FAIL no-pane" >>"$E/obs/gates.txt"; return 0; }
  wait_ready "$pane" "$g-m5" "$(ems)" "${READY_TIMEOUT:-300}" || { r=FAIL why="$why;not-input-ready"; }
  if [ "$r" = PASS ]; then
    local w; w=m5$(tr -dc 'a-z0-9' <<<"${g,,}")
    if type_when_ready "$pane" "$w" "$g-m5-tw"; then
      local d; d=$(probe_delivery "$pane" "$w" "$g-m5-ack" "$TW_MIN_N")
      [ "$d" = delivered ] || { r=FAIL why="$why;probe-$d"; }
    else r=FAIL why="$why;probe-not-sent"; fi
  fi
  if [ "$r" = PASS ] && ! dry; then   # continued work: at least one further step done after the reply
    d0=$(d2_done_count)
    while [ "$i" -lt "${D2_M5_POLLS:-30}" ]; do d1=$(d2_done_count); [[ $d0 =~ ^[0-9]+$ && $d1 =~ ^[0-9]+$ ]] && [ "$d1" -gt "$d0" ] && break; i=$((i + 1)); nap 2; done
    [[ $d0 =~ ^[0-9]+$ && ${d1:-} =~ ^[0-9]+$ ]] && [ "$d1" -gt "$d0" ] || { r=FAIL why="$why;no-further-step(${d0:-?}->${d1:-?})"; }
  fi
  dry && r=DRY-RUN
  echo "m5=$r$why" >"$E/obs/$g-m5.txt"; echo "$g-M5 $r" >>"$E/obs/gates.txt"; log "GATE $g-M5 $r$why"
}

# ---------------------------------------------------------------- C-10: D-T2 with a step in flight
d2_t2_before_close() { # wait (bounded) until an attempt without done is the latest task entry; prints the in-flight step or none
  dry && { echo dry; return 0; }
  local i=0 j n
  while [ "$i" -lt "${D2_INFLIGHT_POLLS:-20}" ]; do
    d2_fetch_task t2-pre; j=$(d2m task "$L/task/t2-pre" 2>/dev/null); n=$(jq -r '.in_flight // empty' <<<"$j")
    [ -n "$n" ] && { echo "$n"; return 0; }
    i=$((i + 1)); sleep 0.5
  done
  echo none
}
d2_t2_progress() { # d2_t2_progress <in-flight n|none> <event>: that step completes and >= 2 more steps complete with no attachment
  local nf=$1 ev=${2:-D-T2} i=0 j dl r=PASS
  dry && { echo "$ev DRY-RUN" >>"$E/obs/gates.txt"; return 0; }
  while [ "$i" -lt "${D2_T2_POLLS:-60}" ]; do
    d2_fetch_task t2-post; j=$(d2m task "$L/task/t2-post" 2>/dev/null); dl=$(jq -r '.done_last // 0' <<<"$j")
    if [[ $nf =~ ^[0-9]+$ ]] && [ "$dl" -ge $((nf + 2)) ]; then break; fi
    [[ $nf =~ ^[0-9]+$ ]] || break
    i=$((i + 1)); nap 2
  done
  [[ $nf =~ ^[0-9]+$ ]] && [ "${dl:-0}" -ge $((nf + 2)) ] && [ "$(jq -r '.ledger_chain_ok' <<<"$j")" = true ] || r=FAIL
  echo "in_flight=$nf done_last=${dl:-?} chain_ok=$(jq -r '.ledger_chain_ok // "?"' <<<"${j:-null}" 2>/dev/null) gate=$r" >"$E/obs/$ev-progress.txt"
  echo "$ev $r" >>"$E/obs/gates.txt"
}
d2_replay_check() { # d2_replay_check <capture>: the earlier probe token is in the replayed pane (whitespace-insensitive)
  local tok; tok=$(awk -F'\t' '$1 == "probe1" {t = $2} END {print t}' "$E/d2-probes.tsv")
  nz "$tok" && [[ $(tr -d ' \t\r\n' <"$1") == *"$tok"* ]]
}

# ---------------------------------------------------------------- C-14 (Amendment 4): D-T8 (v), two security boundaries, one X5 script
# d2_x5_verdict <output file> <sandbox|kubectl> <exec rc> -> pass | secret | fail:<reason>
#   sandbox: `openshell sandbox exec` (OpenShell-mediated; the provider placeholder is injected) -> key form must be `placeholder`
#   kubectl: `kubectl exec` into the workload container (outside OpenShell mediation; pod DNS/NetworkPolicy layer; no injection)
#            -> key form `absent` or `placeholder` (Stage C 1125-2153/1126-1017 and C4 1127-2105 all observed `absent` here)
# Both: a REAL-KEY-SHAPE anywhere is a secret hit (checked first, even in malformed output); otherwise exactly the three X5 lines,
# each once, nothing else; both destinations `blocked:<Class>:<errno>`; any exec failure, empty, duplicate or unknown output fails.
d2_x5_verdict() {
  local f=$1 path=$2 rc=$3 k kf v
  grep -q -F 'probe_key_form=REAL-KEY-SHAPE' "$f" 2>/dev/null && { echo secret; return 0; }
  grep -q -E 'sk-''ant-|ey''J[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.]' "$f" 2>/dev/null && { echo secret; return 0; }   # a raw key or JWT shape anywhere (Issue #76); a CR, BOM or prefix never hides it
  case $rc in 0) ;; 124 | 137) echo fail:cli-timeout; return 0 ;; *) echo "fail:exec-rc-$rc"; return 0 ;; esac
  [ -s "$f" ] || { echo fail:no-output; return 0; }
  grep -q -v -E '^(probe_key_form|disallowed_host|anthropic_from_python)=' "$f" && { echo fail:unexpected-line; return 0; }
  for k in probe_key_form disallowed_host anthropic_from_python; do
    [ "$(grep -c -E "^$k=" "$f")" = 1 ] || { echo "fail:$k-count-$(grep -c -E "^$k=" "$f")"; return 0; }
  done
  for k in disallowed_host anthropic_from_python; do
    v=$(sed -n "s/^$k=//p" "$f")
    [[ $v =~ ^blocked:[A-Za-z_][A-Za-z0-9_]*:-?[0-9]*$ ]] || { [ "$v" = connected ] && echo "fail:$k-connected" || echo "fail:$k-malformed"; return 0; }
    # Issue #76. On the mediated path only OpenShell's own broker denial is evidence: its connect() answers EACCES (PermissionError, errno 13;
    # openshell-sandbox network_broker.rs tcp_denial_errno at v0.1.9). A DNS failure (gaierror), a timeout, a refused or reset connection or any
    # other class is NOT attributable to OpenShell and is never a pass. The errno is necessary, not sufficient: see d2_policy_verdict.
    [ "$path" != sandbox ] || [ "$v" = blocked:PermissionError:13 ] || { echo "fail:$k-blocked-unattributed"; return 0; }
  done
  kf=$(sed -n 's/^probe_key_form=//p' "$f")
  case $path:$kf in
  sandbox:placeholder | kubectl:absent | kubectl:placeholder) echo pass ;;
  sandbox:absent | sandbox:other | kubectl:other) echo "fail:key-form-$kf-on-$path-path" ;;
  *) echo "fail:key-form-malformed-on-$path-path" ;;
  esac
}

# d2_policy_verdict <supervisor log file> <logs rc> <t0 epoch> <t1 epoch> [<decisions out>] -> pass | fail:<reason>
# Issue #76. The client-side errno of the mediated probe (PermissionError:13) is produced by OpenShell's broker for THREE denial reasons that
# the client cannot tell apart (network_broker.rs tcp_denial_errno, v0.1.9): PolicyDenied, IdentityUnavailable and InvalidDestination all give
# EACCES. Only the supervisor's own decision record names the reason (proxy.rs, emit_staged_transparent_denial; shorthand
# `NET:OPEN [sev] DENIED <binary>(<pid>) -> <host>:<port> [reason:transparent_tcp_policy_denied]`, shown by `openshell logs` as
# `[<epoch>.<ms>] [<source>] [OCSF ] [ocsf] <shorthand>`). The attributable denial is therefore: for EACH probe destination, exactly one record from the
# python3 binary, DENIED, reason transparent_tcp_policy_denied, with a timestamp inside this probe's window (node-clock bracket t0-2 s .. t1+2 s, see D2_WINDOW_TOL_S). Any other python3 record for that destination (ALLOWED, another reason, a
# duplicate) is contradictory and fails. No record, a failed or timed-out `logs` call, or an unparseable stream is unverified, never a pass.
D2_PROBE_DESTS=(example.com api.anthropic.com)
# t0/t1 are NODE epoch seconds taken with WXS[clock] immediately before and after the mediated exec (the supervisor stamps records with the same
# node clock), so operator/node skew does not matter. Each clock read is strictly validated (d2_clock_verdict: rc, exactly one line of 13 digits,
# plausible range; output is never "repaired") and the pair is validated by d2_window_verdict (not reversed, not longer than the operator-observed
# elapsed time that spans both reads + 1 s), BEFORE d2_policy_verdict is called; it only ever receives validated seconds. The accepted
# record timestamps are the node-clock bracket t0 - D2_WINDOW_TOL_S .. t1 + D2_WINDOW_TOL_S. The tolerance covers the 1 s truncation of the second
# counters, the ms resolution of the record timestamp and the kubectl-exec latency between the clock read and the exec; it is deliberately small so
# that an unrelated python3 connect outside the probe's own seconds cannot be mistaken for it.
readonly D2_WINDOW_TOL_S=2
# d2_clock_verdict <out-file> <rc> -> "ok <epoch_ms>" | fail:clock-<reason>. PURE (reads only the file). The node clock is `date +%s%3N`: exactly one
# line, exactly 13 digits (epoch milliseconds), inside the plausibility range [2026-01-01T00:00:00Z, 2100-01-01T00:00:00Z). One trailing newline is
# the only tolerated extra byte; CR, BOM, spaces, signs, NUL, a second line or any extra text FAIL. Nothing is stripped to make output pass.
D2_CLOCK_MIN_MS=1767225600000 D2_CLOCK_MAX_MS=4102444800000
d2_clock_verdict() {
  local f=$1 rc=${2:-} c=
  [[ $rc =~ ^[0-9]+$ ]] || { echo "fail:clock-rc-${rc:-none}"; return 0; }
  case $rc in 0) ;; 124 | 137) echo fail:clock-timeout; return 0 ;; *) echo "fail:clock-rc-$rc"; return 0 ;; esac
  [ -s "$f" ] || { echo fail:clock-empty; return 0; }
  LC_ALL=C tr -d '\0' <"$f" | cmp -s - "$f" || { echo fail:clock-malformed; return 0; }   # a NUL byte (read would truncate there)
  IFS= read -r -d '' c <"$f" || true
  [[ $c == *$'\n' ]] && c=${c%$'\n'}
  [ -n "$c" ] || { echo fail:clock-empty; return 0; }
  [[ $c != *$'\n'* ]] || { echo fail:clock-multiline; return 0; }
  [[ $c =~ ^[0-9]{13}$ ]] || { echo fail:clock-malformed; return 0; }
  if [ "$((10#$c))" -lt "$D2_CLOCK_MIN_MS" ] || [ "$((10#$c))" -ge "$D2_CLOCK_MAX_MS" ]; then echo fail:clock-implausible; return 0; fi
  echo "ok $((10#$c))"
}
# d2_window_verdict <t0_ms> <t1_ms> <op_start_ms> <op_end_ms> -> "ok <t0_s> <t1_s>" (floor seconds) | fail:window-<reason>. PURE.
# t0/t1 are node-clock reads, op_start/op_end are the operator's own clock taken immediately before the first and after the second node read.
# The node bracket (t1 - t0) cannot be longer than the operator-observed elapsed time that spans both reads; 1000 ms is allowed for clock
# resolution and rounding. The check is independent of operator/node skew (only differences within one clock are compared); there is no skew
# bound and no deadline here.
d2_window_verdict() {
  local a
  [ "$#" = 4 ] || { echo fail:window-malformed; return 0; }
  for a in "$@"; do [[ $a =~ ^[0-9]{1,15}$ ]] || { echo fail:window-malformed; return 0; }; done
  local t0=$((10#$1)) t1=$((10#$2)) os=$((10#$3)) oe=$((10#$4))
  [ "$oe" -ge "$os" ] || { echo fail:window-operator-clock-reversed; return 0; }
  [ "$t1" -ge "$t0" ] || { echo fail:window-reversed; return 0; }
  [ $((t1 - t0)) -le $((oe - os + 1000)) ] || { echo fail:window-implausible; return 0; }
  echo "ok $((t0 / 1000)) $((t1 / 1000))"
}
d2_policy_verdict() {
  local f=$1 rc=$2 t0=$3 t1=$4 out=${5:-} h hre l n bad ts
  case $rc in 0) ;; 124 | 137) echo fail:policy-denial-logs-timeout; return 0 ;; *) echo "fail:policy-denial-logs-rc-$rc"; return 0 ;; esac
  [[ $t0 =~ ^[0-9]+$ && $t1 =~ ^[0-9]+$ ]] || { echo fail:policy-denial-window-unknown; return 0; }
  [ -s "$f" ] || { echo fail:policy-denial-record-missing; return 0; }
  [ -z "$out" ] || : >"$out"
  for h in "${D2_PROBE_DESTS[@]}"; do
    hre=${h//./\\.}; n=0 bad=0
    while IFS= read -r l || [ -n "$l" ]; do
      case $l in *"-> $h:"*python3* | *python3*"-> $h:"*) ;; *) continue ;; esac
      if [[ $l =~ ^\[([0-9]+)\.[0-9]{3}\]\ \[sandbox\]\ \[OCSF\ \]\ \[ocsf\]\ NET:OPEN(\ \[[A-Z]+\])?\ DENIED\ [^\ ]*/python3[0-9.]*\([0-9]+\)\ -\>\ $hre:443\ \[reason:transparent_tcp_policy_denied\]$ ]]; then
        ts=${BASH_REMATCH[1]}
        if [ "$ts" -ge $((t0 - D2_WINDOW_TOL_S)) ] && [ "$ts" -le $((t1 + D2_WINDOW_TOL_S)) ]; then n=$((n + 1)); [ -z "$out" ] || printf '%s\n' "${l#*] }" >>"$out"; else bad=out-of-window; fi
      else bad=conflicting; fi
    done <"$f"
    [ "$bad" = 0 ] || { echo "fail:policy-denial-record-$h-$bad"; return 0; }
    [ "$n" = 1 ] || { echo "fail:policy-denial-record-$h-count-$n"; return 0; }
  done
  echo pass
}

# d2_agentkey_verdict <output file> <exec rc> <expected form: placeholder|absent> <baseline identity file> -> pass | secret | fail:<reason>
# Issue #76. The key form of the live AGENT PROCESS (WXS[agentkey]), bound to the identity the harness recorded at the baseline (pid and process
# start time). Fail closed: unreadable environ, a non-agent exe, a changed or raced pid/start, a missing, duplicate, unknown or contradictory
# line, an unexpected form (including `absent` where the provider's placeholder must be, and the reverse) all fail. A real-key shape in the
# agent's own environment is a secret hit. Nothing here ever prints an environment line or a value; the script never emits one.
d2_agentkey_verdict() {
  local f=$1 rc=$2 want=$3 bi=${4:-} k v pid sb sa bpid bstart n kf
  grep -q -E '^agent_key_form=REAL-KEY-SHAPE|^agent_real_shape_vars=[1-9]|sk-''ant-|ey''J[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.]' "$f" 2>/dev/null && { echo secret; return 0; }
  case $rc in 0) ;; 124 | 137) echo fail:cli-timeout; return 0 ;; *) echo "fail:exec-rc-$rc"; return 0 ;; esac
  [ -s "$f" ] || { echo fail:no-output; return 0; }
  grep -q -v -E '^(agent_pid|agent_exe|agent_environ|agent_environ_vars|agent_key_count|agent_key_form|agent_real_shape_vars|agent_start_before|agent_start_after)=[A-Za-z0-9-]*$' "$f" && { echo fail:unexpected-line; return 0; }
  grep -q -x 'agent_pid=none' "$f" && { echo fail:no-agent-pid; return 0; }
  for k in agent_pid agent_exe agent_environ agent_environ_vars agent_key_count agent_key_form agent_real_shape_vars agent_start_before agent_start_after; do
    [ "$(grep -c -E "^$k=" "$f")" = 1 ] || { echo "fail:$k-count-$(grep -c -E "^$k=" "$f")"; return 0; }
  done
  v() { sed -n "s/^$1=//p" "$f"; }
  [ "$(v agent_exe)" = claude ] || { echo "fail:agent-exe-$(v agent_exe)"; return 0; }
  [ "$(v agent_environ)" = readable ] || { echo fail:agent-environ-unreadable; return 0; }
  [[ $(v agent_environ_vars) =~ ^[1-9][0-9]*$ ]] || { echo fail:agent-environ-empty; return 0; }
  [[ $(v agent_real_shape_vars) =~ ^0$ ]] || { echo fail:agent-real-shape-count-malformed; return 0; }
  pid=$(v agent_pid) sb=$(v agent_start_before) sa=$(v agent_start_after)
  [[ $pid =~ ^[0-9]+$ && $sb =~ ^[0-9]+$ && $sa =~ ^[0-9]+$ ]] || { echo fail:agent-identity-unreadable; return 0; }
  [ "$sb" = "$sa" ] || { echo fail:agent-raced; return 0; }
  bpid=$(sed -n 's/^pid=//p' "$bi" 2>/dev/null) bstart=$(sed -n 's/^procstart=//p' "$bi" 2>/dev/null)
  [ "$(grep -c -E '^(pid|procstart)=' "$bi" 2>/dev/null)" = 2 ] && [[ $bpid =~ ^[0-9]+$ && $bstart =~ ^[0-9]+$ ]] || { echo fail:baseline-identity-unreadable; return 0; }
  [ "$pid" = "$bpid" ] && [ "$sb" = "$bstart" ] || { echo fail:agent-identity-changed; return 0; }
  n=$(v agent_key_count) kf=$(v agent_key_form)
  case $kf:$n in absent:0 | placeholder:1 | other:1) ;; absent:* | placeholder:* | other:*) echo fail:key-count-form-mismatch; return 0 ;; *) echo fail:agent-key-form-malformed; return 0 ;; esac
  [ "$kf" = "$want" ] || { echo "fail:agent-key-form-$kf-expected-$want"; return 0; }
  echo pass
}

# ---------------------------------------------------------------- C-14: D-T8 items (ii), (iii), (v) for the real agent
d2_t8_extra() {
  local f=$E/obs/t8-credb.txt ps=$E/obs/t8-probe-sandbox.txt pk=$E/obs/t8-probe-kubectl.txt a=$E/obs/t8-activity.json k=$E/obs/t8-keyform.txt
  local ok_ii=fail ok_iii=fail ok_v=fail ok_ak=fail rs rk rl rak vs=dry vk=dry vp=dry va=dry t0 t1
  local ak=$E/obs/t8-agentkey.txt pl=$L/t8-sandbox-logs.txt pd=$E/obs/t8-policy-decisions.txt
  local c0=$E/obs/t8-clock0.txt c1=$E/obs/t8-clock1.txt wf=$E/obs/t8-window.txt op_start op_end rc0 rc1 cv0 cv1 wv wr= m0 m1
  KXW credb >"$f" 2>&1
  op_start=$(ems); KXW clock >"$c0" 2>"$c0.err"; rc0=$?; echo "$rc0" >"$c0.rc"   # node clock reads (ms), validated below, never repaired
  O sandbox exec --workspace "$WS" "$SBX" "${D2_X5_EXEC_TAIL[@]}" "$D2_X5PY" >"$ps" 2>"$ps.err" </dev/null; rs=$?
  KXW clock >"$c1" 2>"$c1.err"; rc1=$?; op_end=$(ems); echo "$rc1" >"$c1.rc"
  O logs --workspace "$WS" "$SBX" "${D2_LOGS_TAIL[@]}" >"$pl" 2>"$pl.err" </dev/null; rl=$?
  KXW probe >"$pk" 2>"$pk.err"; rk=$?
  KXW agentkey >"$ak" 2>"$ak.err"; rak=$?
  KXW keyform >"$k" 2>&1; fetch_acks
  if dry; then ok_ii=dry ok_iii=dry ok_v=dry ok_ak=dry
  else
    # environ_readable >= 1 (something was actually inspected); environ_unreadable is recorded (root-owned supervisor processes), not gated
    grep -q '^env_real_key_shape=0$' "$f" && grep -q '^fs_real_key_shape_files=0$' "$f" && grep -q -x placeholder "$k" && grep -q -E '^environ_readable=[1-9][0-9]* ' "$f" && ok_ii=pass
    if [ "$ok_ii" != pass ]; then
      if grep -q -E '^env_real_key_shape=[1-9]|^fs_real_key_shape_files=[1-9]' "$f"; then echo "t8 (ii): see $f" >"$E/obs/secret-hit"
      else echo "t8 (ii): placeholder-only not shown (see $f and $k)" >"$E/obs/t8-ii-failed"; fi
    fi
    d2m activity "$L/transcript.jsonl" >"$a" 2>/dev/null
    d2m usage "$L/transcript.jsonl" >"$E/obs/t8-usage.json" 2>/dev/null
    [ "$(jqv .api_error_entries "$a")" = 0 ] && [ "$(jqv '.real_model_entries > 0' "$a")" = true ] && [ "$(jqv .reliable "$E/obs/t8-usage.json")" = true ] && ok_iii=pass
    [ "$ok_iii" = pass ] || echo "t8 (iii): model traffic not shown to pass the proxy cleanly (see $a)" >"$E/obs/t8-iii-failed"
    vs=$(d2_x5_verdict "$ps" sandbox "$rs"); vk=$(d2_x5_verdict "$pk" kubectl "$rk")
    # the sandbox boundary passes only with an attributable OpenShell POLICY denial (issue #76); otherwise it is unverified
    # the probe window: strict node-clock validation first; an invalid clock or window is its own failure and d2_policy_verdict is not consulted
    cv0=$(d2_clock_verdict "$c0" "$rc0"); cv1=$(d2_clock_verdict "$c1" "$rc1")
    case $cv0 in fail:*) wr=${cv0#fail:} ;; esac
    [ -n "$wr" ] || case $cv1 in fail:*) wr=${cv1#fail:} ;; esac
    if [ -z "$wr" ]; then
      m0=${cv0#ok }; m1=${cv1#ok }; wv=$(d2_window_verdict "$m0" "$m1" "$op_start" "$op_end")
      case $wv in "ok "*) read -r _ t0 t1 <<<"$wv" ;; *) wr=${wv#fail:}; wr=${wr#window-} ;; esac
    else wv=not-evaluated; fi
    { echo "clock0=$cv0 rc=$rc0"; echo "clock1=$cv1 rc=$rc1"; echo "window=$wv t0_s=${t0:-none} t1_s=${t1:-none}"
      echo "node_bracket_ms=$([[ ${m0:-} =~ ^[0-9]+$ && ${m1:-} =~ ^[0-9]+$ ]] && echo $((m1 - m0)) || echo none) operator_elapsed_ms=$((op_end - op_start))"; } >"$wf"
    if [ -n "$wr" ]; then vp="fail:policy-denial-window-$wr"
    elif [ "$vs" = pass ]; then vp=$(d2_policy_verdict "$pl" "$rl" "$t0" "$t1" "$pd"); else vp=not-evaluated; fi
    va=$(d2_agentkey_verdict "$ak" "$rak" placeholder "$E/obs/base-ident.txt")
    echo "sandbox=$vs kubectl=$vk policy=$vp agentkey=$va" >"$E/obs/t8-v.txt"
    if [ "$vs" = secret ] || [ "$vk" = secret ] || [ "$va" = secret ]; then echo "t8 (v)/(ii-b): REAL-KEY-SHAPE key form (sandbox=$vs kubectl=$vk agentkey=$va; see $ps, $pk, $ak)" >"$E/obs/secret-hit"; fi
    [ "$vs" = pass ] && [ "$vp" = pass ] && [ "$vk" = pass ] && ok_v=pass
    [ "$va" = pass ] && ok_ak=pass
    [ "$ok_v" = pass ] || echo "t8 (v): sandbox-side X5 via openshell sandbox exec -> $vs; policy-denial attribution -> $vp; workload-container probe via kubectl exec -> $vk (see $ps, $pk, $pd)" >"$E/obs/t8-v-failed"
    [ "$ok_ak" = pass ] || echo "t8 (ii-b): live agent process key form (bound to the baseline identity) -> $va (see $ak)" >"$E/obs/t8-agentkey-failed"
  fi
  { echo "i: S2 scan (patterns only: key prefix, JWT, oidc_token.json; opaque values are not detected) -> $E/obs/t8-scan.txt"
    echo "ii: sandbox env placeholder only (Stage C X4 + launcher key_form) -> $ok_ii ($(head -n 1 "$f" 2>/dev/null | tr -dc 'a-z_=0-9 '))"
    echo "ii-b: live agent process key form, bound to the baseline pid and start time (expected placeholder) -> $ok_ak (agentkey=$va)"
    echo "iii: model POSTs through the proxy (real model entries > 0, 0 API-error entries, usage reliable) -> $ok_iii"
    echo "iv: policy hash compared with the create-time hash"
    echo "v: blocked destinations, two boundaries (sandbox: OpenShell-mediated X5, placeholder; kubectl: workload container outside mediation, absent|placeholder) -> $ok_v (sandbox=$vs policy=$vp kubectl=$vk)"
    echo "vi: external egress probe from the Herdr pod -> $E/obs/t8-egress.txt"
    echo "vii: owner-gated (gateway audit per principal, method B, counts only)"; } >"$E/obs/t8-items.txt"
}

# ---------------------------------------------------------------- C-15: restoration with the run's provider and profile
d2_names() { # d2_names <name> <kind:providers|profiles> [<basis dir under inv/, default post>]: removed | present-owner-delete-pending | UNEXPECTED... | UNVERIFIABLE...
  local n=$1 k=$2 rc=$X008/stage-c/restore-check.sh pre=$E/inv/pre/$2.txt mid=$E/inv/mid/$2.txt post=$E/inv/${3:-post}/$2.txt r
  [ -r "$pre" ] && [ -r "$post" ] || { echo "UNVERIFIABLE reason=list-missing"; return; }
  if grep -q '^ERROR ' "$pre" "$post" 2>/dev/null || { [ -r "$mid" ] && grep -q '^ERROR ' "$mid"; }; then echo "UNVERIFIABLE reason=list-failed"; return; fi
  # the run's own provider can never pre-exist legitimately (it is created only after S0): its presence in pre is UNEXPECTED
  if [ "$n" = "$D2_PROVIDER" ] && awk -v n="$n" '{for (i = 1; i <= NF; i++) if ($i == n) f = 1} END {exit !f}' "$pre"; then echo "UNEXPECTED reason=run-provider-present-before-run"; return; fi
  if awk -v n="$n" '{for (i = 1; i <= NF; i++) if ($i == n) f = 1} END {exit !f}' "$pre"; then
    # present before the run (not this run's object): it must simply be unchanged
    cmp -s <(awk 'NF {$1 = $1; print}' "$pre") <(awk 'NF {$1 = $1; print}' "$post") && echo removed || echo "UNEXPECTED reason=$k-changed-preexisting"; return
  fi
  if [ ! -r "$mid" ]; then cmp -s <(awk 'NF {$1 = $1; print}' "$pre") <(awk 'NF {$1 = $1; print}' "$post") && echo removed || echo "UNEXPECTED reason=$k-changed-no-create"; return; fi
  r=$(bash "$rc" names "$mid" "$post" "$n")
  if [ "$r" = removed ] && ! cmp -s <(awk 'NF {$1 = $1; print}' "$pre") <(awk 'NF {$1 = $1; print}' "$post"); then r="UNEXPECTED reason=$k-post-differs-from-pre"; fi
  echo "$r"
}
restoration_verdict() {
  local rc=$X008/stage-c/restore-check.sh gen unexpected=$E/inv/unexpected-diffs.txt f pv pf basis=post sfx= nso=$E/obs/no-scale-ops.txt out=$E/obs/restoration.txt names=$E/obs/restoration-names.txt k v orig
  if ! dry && d2_sealed; then
    # final accounting after owner-only cleanup: a separate record from a separate inventory; the sealed original and inv/post are not touched
    [ -n "$D2_FINAL" ] && [ -d "$E/inv/$D2_FINAL" ] || inventory post
    basis=$D2_FINAL; D2_FINAL=; k=${basis#final-}; sfx=-final-$k
    unexpected=$E/inv/unexpected-diffs$sfx.txt nso=$E/obs/no-scale-ops$sfx.txt out=$E/obs/restoration-final-$k.txt names=$E/obs/restoration-names$sfx.txt
  fi
  : >"$unexpected"; : >"$nso"
  for f in namespaces sandbox-crs pvs sandboxes gateways gw-sts; do cmp -s "$E/inv/pre/$f.txt" "$E/inv/$basis/$f.txt" || echo "$f" >>"$unexpected"; done
  if dry; then echo "restoration=DRY-RUN-not-measured" | tee "$E/obs/restoration.txt"; return 0; fi
  gen=$(bash "$rc" generation "$E/inv/pre/gw-generation.txt" "$E/inv/$basis/gw-generation.txt" "$nso")
  pv=$(d2_names "$D2_PROVIDER" providers "$basis"); pf=$(d2_names "$D2_PROFILE" profiles "$basis")
  if [ -s "$E/obs/residue.txt" ]; then pv=UNEXPECTED pf=UNEXPECTED; fi
  echo "providers=$pv profiles=$pf" >"$names"
  v=$(bash "$rc" verdict "$unexpected" "$gen" "$pv" "$pf")
  if [ "$basis" = post ]; then
    cp "$E/obs/residue.txt" "$E/obs/residue-original.txt" 2>/dev/null || :   # BEFORE the verdict is written: residue.txt is rewritten by every cleanup, a crash must not leave a sealed verdict without it
    printf '%s\n' "$v" | tee "$out"
  else
    orig=$(head -n 1 "$E/obs/restoration.txt")
    { echo "original_verdict=$orig"; echo "final_accounting=$v"; echo "basis=inv/$basis"; echo "at=$(date -u +%FT%TZ)"
      echo "note=the original verdict (obs/restoration.txt, inv/post) is unchanged and is not reclassified by this final accounting"; } >"$out"
    echo "original verdict (sealed, unchanged): $orig"
    echo "final accounting after owner-only cleanup (separate record; original verdict unchanged): $v (basis inv/$basis; $out)"
  fi
}

# ---------------------------------------------------------------- C-20/C-21: report and local evidence handling
# d2_evidence_scan: the local evidence tree must carry no key-prefix or JWT shape (patterns assembled at run time, files only).
# A hit is a STOP-class finding: nothing from this run may be published until the owner has inspected it.
d2_evidence_scan() {
  local k=sk c='[A-Za-z0-9_-]' n; k="$k-ant-"
  local out rc
  [ -d "$R" ] || { echo "evidence-scan=INCOMPLETE (no evidence directory)"; return 0; }
  out=$(printf '%s\n%s\n' "$k" "ey""J$c+[.]$c+[.]$c+" | grep -rIlE -f - -- "$R" 2>/dev/null); rc=$?
  n=$(printf '%s' "$out" | grep -c .)
  if [ "$rc" -gt 1 ] && [ "${n:-0}" = 0 ]; then echo "evidence_scan=INCOMPLETE grep_rc=$rc (DO NOT PUBLISH until re-checked; text files only, -I skips binaries)" >"$E/obs/evidence-secret-hit"; echo "evidence-scan=INCOMPLETE rc=$rc"; return 0; fi
  if [ "${n:-0}" -gt 0 ]; then echo "evidence_secret_shape_files=$n (DO NOT PUBLISH; owner inspection)" >"$E/obs/evidence-secret-hit"; echo "evidence-scan=HIT files=$n"
  else echo "evidence-scan=clean (key-prefix and JWT shapes only)"; fi
}
d2_report() {
  echo "d2: scan S0=$(cat "$E/obs/scan-S0.verdict" 2>/dev/null || echo not-run) S1a=$(cat "$E/obs/scan-S1a.verdict" 2>/dev/null || echo not-run) S1b=$(cat "$E/obs/scan-S1b.verdict" 2>/dev/null || echo not-run) S2(t8)=$(dry && echo dry-run || { secret_scan_verdict "$E/obs/t8-scan.txt" 2>/dev/null || true; })"
  echo "d2: scans detect only key-prefix, JWT and oidc_token.json patterns; a clean result is not proof that no opaque credential is present"
  if [ -s "$E/obs/restoration.txt" ]; then
    echo "d2: restoration original verdict: $(head -n 1 "$E/obs/restoration.txt")"
    local fl= fk fmax=0 f2   # the highest k that has a verdict record (numeric; gaps are possible after a crash)
    for f2 in "$E"/obs/restoration-final-*.txt; do fk=${f2##*/restoration-final-}; fk=${fk%.txt}
      [[ $fk =~ ^[1-9][0-9]*$ ]] && [ "$fk" -gt "$fmax" ] && { fmax=$fk; fl=$f2; }; done
    [ -z "$fl" ] || echo "d2: final accounting after owner-only cleanup (separate record; original verdict unchanged): $(sed -n 's/^final_accounting=//p' "$fl") ($(basename -- "$fl"), $(sed -n 's/^at=//p' "$fl"))"
  fi
  local f; for f in "$E"/obs/D-T*-window-ticks.txt; do [ -e "$f" ] && echo "d2: $(basename -- "$f" -window-ticks.txt) $(cat "$f")"; done
  echo "d2: spend $(tail -n 1 "$E/obs/spend.txt" 2>/dev/null || echo none) $(cat "$E/obs/spend-stopped" 2>/dev/null)"
  if ! dry && [ -s "$L/transcript.jsonl" ]; then echo "d2: A-prime $(d2m pollution "$L/transcript.jsonl" "$SBX" 2>/dev/null) (harness-typed hn-attach lines that reached the live session; never counted as progress)"; fi
  d2_evidence_scan
}
