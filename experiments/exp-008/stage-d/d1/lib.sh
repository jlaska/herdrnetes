# shellcheck shell=bash
# EXP-008 Stage D1 harness library (sourced by staged1.sh and by the offline tests). Defines NO side effects on source.
#
# MODES (D1_MODE, default dry-run; staged1.sh sets it from its first option):
#   dry-run    DEFAULT. Every wrapper validates its argv against the allowlist, appends it to $E/transcript.txt and
#              returns success with EMPTY output. No binary is run. Observation steps are skipped and logged.
#   stub-exec  TESTS ONLY (requires D1_TESTING=1). The wrappers run KUBECTL_BIN / OPENSHELL_BIN, which must be stubs.
#   live       Not authorized by D0. Requires --live AND an owner-approval file. Never exercised in D0.
# In dry-run and stub-exec the environment must carry KUBECONFIG=/dev/null (refused otherwise).
#
# REUSE (nothing below is copied from Stage A/C/C4):
#   - ack_rows_match (wrap-aware ACK matching): extracted at load time from experiments/exp-008/local/demo.sh
#   - restore-check.sh (generation / verdict): run as an external program from experiments/exp-008/stage-c
#   - argv limits and nbytes: sourced from experiments/exp-008/stage-c4/launcher4.sh (ARG_ELEM_MAX, nbytes)
#   - the discovery-gated cleanup *design* of stagec4.sh sbx_discover (present/absent/ambiguous/mismatch) is
#     re-implemented here in sbx_discover for D1's labels; the semantics and result words are the same.
#   - lease classification: sources ../local/lease.sh (hn-attach agent) if present; else the fallback below.

D1_HERE=${D1_HERE:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
D_ROOT=$(cd "$D1_HERE/.." && pwd)               # stage-d
X008=$(cd "$D_ROOT/.." && pwd)                  # experiments/exp-008
LIVE_NS=herdrnetes-exp                          # the LIVE Herdr namespace: never touched
HPOD=herdr-0 HCTR=herdr HSTS=herdr
# Non-secret gateway bootstrap (d1-preflight.md 3.1): the run-scoped ConfigMap and the fixed in-pod registry root.
GW_CM=exp008d-gateway-config GW_CFG_DIR=/etc/openshell-d1
# ---- OpenShell logical workspace (FIND/defect: D0 harness called the operator CLI with no --workspace, so v0.1.9 fell
# back to `default` silently: OS/crates/openshell-cli/src/main.rs:466-477 `default_value = "default"`, env OPENSHELL_WORKSPACE).
# The ONLY workspace this harness may target. Not overridable from the environment; a different name is a reviewed code change.
D1_APPROVED_WORKSPACE=exp008d
# ws_ok <name>: the approved scratch workspace, a DNS-1123 label (server rule, OS/crates/openshell-server/src/auth/workspace_authz.rs:94-123), never `default`.
ws_ok() { [ "${1:-}" = "$D1_APPROVED_WORKSPACE" ] && [ "$1" != default ] && [[ $1 =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; }

# ---- reuse: Stage A wrap-aware matcher, extracted from its source file (so there is one definition)
_demo=$X008/local/demo.sh
eval "$(sed -n '/^ack_rows_match() {/,/^}/p' "$_demo")"
declare -F ack_rows_match >/dev/null || { echo "lib.sh: cannot load ack_rows_match from $_demo" >&2; return 2 2>/dev/null || exit 2; }
# ---- reuse: Stage C4 argv constants and helper
ARG_ELEM_MAX=32768 # OpenShell v0.1.9 per-element limit (stage-c4/launcher4.sh); asserted equal below
_l4=$(sed -n 's/^ARG_ELEM_MAX=\([0-9]*\).*/\1/p' "$X008/stage-c4/launcher4.sh")
[ "$_l4" = "$ARG_ELEM_MAX" ] || { echo "lib.sh: ARG_ELEM_MAX drifted from stage-c4/launcher4.sh ($_l4)" >&2; return 2 2>/dev/null || exit 2; }
eval "$(sed -n '/^nbytes() {/p' "$X008/stage-c4/launcher4.sh")"
declare -F nbytes >/dev/null || { echo "lib.sh: cannot load nbytes" >&2; return 2 2>/dev/null || exit 2; }

# ---- lease classification: the hn-attach agent's shared library (local/lease.sh). NO silent fallback: a hard failure if it cannot be sourced.
# lease_classify prints read-only | input-ready | uncertain; lease_note_key records each keystroke with its disposition.
LEASE_LIB=${LEASE_LIB:-$D_ROOT/local/lease.sh}
[ -r "$LEASE_LIB" ] || { echo "lib.sh: cannot read the lease library $LEASE_LIB" >&2; return 2 2>/dev/null || exit 2; }
# shellcheck source=/dev/null
. "$LEASE_LIB" || { echo "lib.sh: cannot source $LEASE_LIB" >&2; return 2 2>/dev/null || exit 2; }
declare -F lease_classify >/dev/null && declare -F lease_note_key >/dev/null || { echo "lib.sh: $LEASE_LIB lacks lease_classify/lease_note_key" >&2; return 2 2>/dev/null || exit 2; }
LEASE_SRC=$LEASE_LIB
# lease_state <capture>... -> readonly | ready | uncertain (the harness vocabulary; a pure mapping of lease_classify)
lease_state() { case $(lease_classify "$@") in read-only) echo readonly ;; input-ready) echo ready ;; *) echo uncertain ;; esac; }

# ---------------------------------------------------------------- basics
now() { date -u +%FT%T.%3NZ; }
ems() { date +%s%3N; }
dry() { [ "$D1_MODE" = dry-run ]; }
log() { printf '%s [%s] %s\n' "$(now)" "${STEP:-?}" "$*" | tee -a "$E/timeline.log" >&2; }
tx() { local m="$*"; printf '%s\n' "${m//$E/<E>}" >>"$E/transcript.txt"; }
stop() { log "STOP: $*"; echo "$(now) ${STEP:-?}: $*" >>"$E/STOPPED"; exit 3; }
fail() { log "FAIL: $*"; exit 4; }
nz() { [ -n "${1:-}" ]; }
once() { [ ! -e "$E/STOPPED" ] || fail "a previous step stopped: $(cat "$E/STOPPED")"; [ ! -e "$E/done-$1" ] || fail "$1 already ran (single attempt)"; echo "$(now)" >"$E/done-$1"; }
refuse() { # refuse <why>: record a refused wrapper call. ANY refusal is later a stop rule ("action outside the allowlist").
  log "REFUSED $*"; echo "$(now) $*" >>"$E/refused.log"; return 97
}

# The full-D1 approval (unchanged semantics: checked by d1_init).
d1_full_approval_ok() { [ -s "$HX/owner-approval-d1" ] && grep -q -x 'D1-approved-by-owner' "$HX/owner-approval-d1" && grep -q -F -e "$RUN" "$HX/owner-approval-d1"; }

# ---------------------------------------------------------------- network-preflight-only authorization (--live --net-only)
# Owner-created record $HX/owner-approval-d1-net-<RUN> (HX = $HOME/.cache/hxd; HX_D1 refused), exactly these 8 lines, one per line, in
# this order, nothing else:
#   EXP008D-D1-NETWORK-PREFLIGHT-APPROVED-BY-OWNER/1
#   run=<RUN>
#   revision=<40-hex git commit of this checkout>
#   context=<kube context name>
#   kube_system_uid=<= PIN_KUBE_SYSTEM_UID, and = the live value>
#   site_env_sha256=<sha256 of $HX/site-d1.env>
#   window_start=<YYYY-MM-DDTHH:MM:SSZ>
#   window_end=<YYYY-MM-DDTHH:MM:SSZ>          (UTC, half-open, at most NETPF_MAX_WINDOW_S long)
# Same-UID limit: the agent shares the owner's UID (and could change HOME or write files); this guards against misuse of the harness and
# accidents, not against a hostile process of the same user. The owner creates the record; the agent never does (AGENTS.md).
# It permits ONLY pre, apply, net dns, idp, net verify, cleanup, report, and only the kubectl forms KW lists for this scope.
NETPF_HDR='EXP008D-D1-NETWORK-PREFLIGHT-APPROVED-BY-OWNER/1'
NETPF_MAX_WINDOW_S=14400
_utc_epoch() { # strict YYYY-MM-DDTHH:MM:SSZ -> epoch (round-trip checked); nonzero on anything else
  local s; [[ ${1:-} =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || return 1
  s=$(date -u -d "$1" +%s 2>/dev/null) && [ "$(date -u -d "@$s" +%FT%TZ)" = "$1" ] && echo "$s"
}
# netonly_record_check <file> <run> <ctx> <pin-uid> <rev> <site-sha256> <now-epoch> <window 1|0>: pure (no cluster, no git).
# Prints ok, or ONE reason code (never record content). window 0 = cleanup/report: every binding except the window.
netonly_record_check() {
  local f=$1 run=$2 ctx=$3 uid=$4 rev=$5 sh=$6 now=$7 win=$8 i k v s e
  local keys=(run revision context kube_system_uid site_env_sha256 window_start window_end) want=("$2" "$5" "$3" "$4" "$6")
  [ -n "$f" ] && [ ! -L "$f" ] && [ -f "$f" ] || { echo record:missing-or-not-regular; return 1; }
  [ "$(stat -c %u "$f")" = "$(id -u)" ] || { echo record:owner; return 1; }
  [ $((8#$(stat -c %a "$f") & 8#022)) = 0 ] || { echo record:group-or-world-writable; return 1; }
  [ -s "$f" ] && [ "$(stat -c %s "$f")" -le 1024 ] || { echo record:size; return 1; }
  local buf; buf=$(cat -- "$f" && echo x) || { echo record:unreadable; return 1; }; buf=${buf%x}   # read ONCE; validate this copy
  ! LC_ALL=C grep -q '[^ -~]' <<<"${buf%$'\n'}" && [ "${buf: -1}" = $'\n' ] || { echo record:characters; return 1; }
  [ "${#buf}" -le 1024 ] || { echo record:size; return 1; }
  local lines=(); mapfile -t lines <<<"${buf%$'\n'}"
  [ "${#lines[@]}" = 8 ] || { echo record:line-count; return 1; }
  [ "${lines[0]}" = "$NETPF_HDR" ] || { echo record:header; return 1; }
  for i in 0 1 2 3 4 5 6; do
    k=${lines[$((i + 1))]%%=*} v=${lines[$((i + 1))]#*=}
    [ "$k" = "${keys[$i]}" ] && [ "$k=$v" = "${lines[$((i + 1))]}" ] && [ -n "$v" ] || { echo "record:key-${keys[$i]}"; return 1; }
    if [ "$i" -le 4 ]; then [ -n "${want[$i]}" ] && [ "$v" = "${want[$i]}" ] || { echo "record:mismatch-${keys[$i]}"; return 1; }; fi
  done
  [[ $rev =~ ^[0-9a-f]{40}$ ]] && [[ $sh =~ ^[0-9a-f]{64}$ ]] || { echo record:bad-binding-input; return 1; }
  s=$(_utc_epoch "${lines[6]#*=}") && e=$(_utc_epoch "${lines[7]#*=}") || { echo record:window-format; return 1; }
  [ "$e" -gt "$s" ] && [ $((e - s)) -le "$NETPF_MAX_WINDOW_S" ] || { echo record:window-length; return 1; }
  [[ $now =~ ^[0-9]+$ ]] || { echo record:bad-clock; return 1; }
  if [ "$win" = 1 ]; then [ "$now" -ge "$s" ] && [ "$now" -lt "$e" ] || { echo record:outside-window; return 1; }; fi
  echo ok
}
# src_rev: HEAD of this checkout, refused when tracked files under experiments/exp-008 differ from HEAD or an untracked file sits in
# the harness code (d1/, k8s/; caches excluded). Prints the 40-hex revision or a reason code.
src_rev() {
  local r u g=(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_CEILING_DIRECTORIES /usr/bin/git -C "$X008")
  r=$("${g[@]}" rev-parse HEAD 2>/dev/null) && [[ $r =~ ^[0-9a-f]{40}$ ]] || { echo src:no-revision; return 1; }
  [ -z "$("${g[@]}" status --porcelain --untracked-files=no -- . 2>&1)" ] || { echo src:tracked-changes; return 1; }
  [ -z "$("${g[@]}" ls-files -v -- . 2>&1 | grep -E '^[a-zS]')" ] || { echo src:assume-unchanged-or-skip-worktree; return 1; }
  u=$( { "${g[@]}" ls-files --others --exclude-standard -- stage-d/d1 stage-d/k8s; "${g[@]}" ls-files --others --ignored --exclude-standard -- stage-d/d1 stage-d/k8s; } 2>&1 | grep -v -e '/__pycache__/' -e '^__pycache__/')
  [ -z "$u" ] || { echo src:untracked-harness-file; return 1; }
  echo "$r"
}
# netonly_gate <window 1|0> [site-sha256]: live check of the record against the current checkout, clock, CTX, pin and site file.
netonly_gate() {
  local rev sh why
  rev=$(src_rev) || { echo "$rev"; return 1; }
  sh=${2:-}
  if [ -z "$sh" ]; then [ ! -L "$HX/site-d1.env" ] && [ -f "$HX/site-d1.env" ] || { echo site:missing; return 1; }; sh=$(sha256sum <"$HX/site-d1.env" | cut -c1-64); fi
  why=$(netonly_record_check "$HX/owner-approval-d1-net-$RUN" "$RUN" "${CTX:-}" "${PIN_KUBE_SYSTEM_UID:-}" "$rev" "$sh" "$(date -u +%s)" "$1") || { echo "$why"; return 1; }
}
_net_forbid() { [ "${D1_SCOPE:-full}" != net ] || { refuse "$1 (not permitted under network-preflight-only authorization)"; return 97; }; }

d1_init() { # d1_init <RUN>: derive names; create the evidence tree. HX_D1 overrides the base (tests).
  RUN=$1
  [[ $RUN =~ ^[0-9]{4}-[0-9]{4}$ ]] || { echo "bad RUN (MMDD-HHMM)" >&2; return 2; }
  NS=herdrnetes-exp008d-$RUN
  case $NS in "$LIVE_NS" | "$LIVE_NS"-*) [ "$NS" != "herdrnetes-exp008d-$RUN" ] && { echo "live namespace refused" >&2; return 2; } ;; esac
  SBX=exp008d-$RUN
  [[ $SBX =~ ^exp008d-[a-z0-9-]{1,40}$ ]] || { echo "bad sandbox name" >&2; return 2; }
  # Operator-side workspace: REQUIRED in every mode (no default). Missing, `default` or any other name fails closed.
  WS=${D1_WORKSPACE:-}
  ws_ok "$WS" || { echo "refusing: D1_WORKSPACE must be the approved scratch workspace '$D1_APPROVED_WORKSPACE' (got '${WS:-<unset>}')" >&2; return 2; }
  GW_NS=${GW_NS:-openshell}   # where the Agent Sandbox controller places the workload pod (Stage C: openshell)
  GWNAME=${GWNAME:-exp008d}   # isolated CLI registration name (owner-run login)
  HX=${HX_D1:-$HOME/.cache/hxd}
  case ${D1_RUNDIR:-run} in run | run-d2) ;; *) echo "refusing: D1_RUNDIR must be run or run-d2" >&2; return 2 ;; esac
  R=$HX/${D1_RUNDIR:-run}/$RUN; E=$R/e; L=$R/raw   # D1_RUNDIR=run-d2 under --stage d2 (staged1.sh); D1 is unchanged
  umask 077
  mkdir -p -m 700 "$HX" "$R" "$E" "$E/obs" "$E/inv" "$E/rendered" "$L" "$L/cap"
  : "${D1_MODE:=dry-run}"
  # Authorization scope (staged1.sh sets it from --net-only, read-only): full = the D1 approval; net = the network preflight only.
  case ${D1_SCOPE:-full} in full | net) ;; *) echo "bad scope ${D1_SCOPE}" >&2; return 2 ;; esac
  D1_INIT_SCOPE=${D1_SCOPE:-full}
  case $D1_MODE in
  dry-run) [ "${KUBECONFIG:-}" = /dev/null ] || { echo "refusing: KUBECONFIG must be /dev/null in dry-run" >&2; return 2; } ;;
  stub-exec) [ "${D1_TESTING:-}" = 1 ] && [ "${KUBECONFIG:-}" = /dev/null ] || { echo "stub-exec is tests only (D1_TESTING=1, KUBECONFIG=/dev/null)" >&2; return 2; } ;;
  live)
    if [ "${D1_SCOPE:-full}" = net ]; then
      # Network preflight only. NO fallback to owner-approval-d1 (and plain --live never reads the network record). The record is
      # bound to RUN, revision, context, kube-system UID, the site file and a UTC window; netonly_authorize (staged1.sh) checks it once
      # site-d1.env has been read, and KW re-checks it before every mutation. HX_D1 cannot move the record (HOME can: same-UID limit).
      [ -z "${HX_D1:-}" ] || { echo "refusing: HX_D1 is not accepted with --live --net-only" >&2; return 2; }
    else
      d1_full_approval_ok || { echo "live mode requires $HX/${D1_APPROVAL_NAME:-owner-approval-d1} containing the line ${D1_APPROVAL_HDR:-D1-approved-by-owner} and this RUN id ($RUN)" >&2; return 2; }
      [ -n "${CTX:-}" ] && [ -n "${KUBECTL_BIN:-}" ] && [ -n "${OPENSHELL_BIN:-}" ] || { echo "live needs CTX, KUBECTL_BIN, OPENSHELL_BIN" >&2; return 2; }
    fi ;;
  *) echo "bad mode $D1_MODE" >&2; return 2 ;;
  esac
  # the harness environment must carry nothing the CLI could upload
  if env | grep -q -E '^(ANTHROPIC_|OPENAI_|CLAUDE_|GH_|GITHUB_TOKEN|SSH_AUTH_SOCK)'; then echo "refusing: credential-like variable in the harness environment" >&2; return 2; fi
  # shellcheck source=/dev/null
  . "$D_ROOT/k8s/sandbox-counter.env"
  [[ $COUNTER_IMG =~ ^ghcr\.io/jlaska/herdrnetes-exec@sha256:[0-9a-f]{64}$ ]] || { echo "counter image not digest-pinned" >&2; return 2; }
  : "${IMG_HA:=ghcr.io/jlaska/herdrnetes-herdr@sha256:$(printf '0%.0s' {1..64})}"
  : "${IMG_HB:=$IMG_HA}" "${IMG_HB2:=$IMG_HA}"
  CAPN=0
  : >>"$E/transcript.txt"; : >>"$E/timeline.log"; : >>"$E/refused.log"
  T_START=$(cat "$E/t_start" 2>/dev/null || { ems | tee "$E/t_start"; })
}

# ---------------------------------------------------------------- endpoint refusal (in-cluster Service only)
# endpoint_ok <endpoint> <expected-service-dns>: https://<svc-dns>:8080 exactly. Refuses loopback, localhost,
# any IP literal, a port other than 8080, and anything that is not the recorded Service DNS name.
endpoint_ok() {
  local u=$1 want=$2 h p
  [[ $u =~ ^https://([A-Za-z0-9.-]+)(:([0-9]+))?(/.*)?$ ]] || return 1
  h=${BASH_REMATCH[1]} p=${BASH_REMATCH[3]:-443}
  case $h in localhost | localhost.* | *.localhost | 127.* | 0.0.0.0 | ::1) return 1 ;; esac
  [[ $h =~ ^[0-9.]+$ ]] && return 1
  [ "$p" = 8080 ] || return 1
  [ "$h" = "$want" ]
}
loopback_ref() { # a free-form endpoint or host string that looks like a loopback or a tunnel
  case $1 in *localhost* | *127.0.0.* | *\[::1\]* | *::1* | *0.0.0.0*) return 0 ;; esac; return 1
}

# ---------------------------------------------------------------- the single execution path
# _kargv: the ONE place that names the kubectl binary. Sets KARGV (live: pinned binary, explicit --context and a request timeout).
# Every kubectl invocation in this harness, including the background client and P3, is built from KARGV (tests/d1/run.sh lints this).
# _kargv [short|stream]: short (default) adds --request-timeout=20s; stream (the scripted Herdr client and the KP3 exec) passes --context but NO
# --request-timeout, because that option is the client's HTTP timeout and can end an exec/attach stream. Streams are bounded by the harness
# instead: STREAM_MAX_S (default 7200 s for the client, 40 s for KP3) via timeout(1), plus a kill of the recorded PID at cleanup.
_kargv() {
  if [ "$D1_MODE" = live ]; then
    KARGV=("${KUBECTL_BIN:?}" --context "${CTX:?}"); [ "${1:-short}" = stream ] || KARGV+=(--request-timeout=20s)
  else KARGV=("${KUBECTL_BIN:-kubectl}"); fi
}
_exec() { # _exec <kind> <bin-key> args...: record, then run only outside dry-run
  local kind=$1 key=$2; shift 2
  # live, anything but a read-only K: the authorization is re-checked here (direct function dispatch cannot skip d1_init's check)
  if [ "$D1_MODE" = live ] && [ "$kind" != K ]; then
    if [ "${D1_SCOPE:-full}" = net ]; then
      local nwhy
      [ "$kind" = KW ] || { refuse "$kind $* (network-preflight-only authorization: only the KW forms of this scope)"; return 97; }
      nwhy=$(netonly_gate 0) || { refuse "$kind $* (network-preflight authorization: $nwhy)"; return 97; }   # the window is KW's check
    elif [ "${D1_INIT_SCOPE:-full}" != full ]; then refuse "$kind $* (initialised under --net-only; the full D1 approval was never checked)"; return 97; fi
  fi
  tx "$kind $*"
  [ "$D1_MODE" = dry-run ] && return 0
  case $key in
  k) _kargv; "${KARGV[@]}" "$@" ;;
  # o: the workspace comes ONLY from the explicit --workspace flag that O() enforced; OPENSHELL_WORKSPACE is never in the child env.
  o) if [ "$D1_MODE" = live ]; then env -i HOME="$HX/home" XDG_CONFIG_HOME="$HX/home/.config" PATH=/usr/bin:/bin "$OPENSHELL_BIN" -g "$GWNAME" "$@"; else env -u OPENSHELL_WORKSPACE "${OPENSHELL_BIN:?}" -g "$GWNAME" "$@"; fi ;;
  esac
}
_flagbad() { # arguments that could redirect the client are never accepted from anywhere
  local a; for a in "$@"; do case $a in --kubeconfig* | --server* | -s | --context* | --cluster* | --token* | --as* | --proxy-url* | --certificate-authority* | --insecure*) return 0 ;; esac; done; return 1
}

# K: read-only kubectl. Cluster-wide reads (-A) exist and are READ-ONLY: Sandbox CR names (jsonpath, names only) for discovery and residue,
# namespaces and PV names for the inventory. No secret is ever read (see below).
# K: read-only kubectl. Options before the verb: -n <ns> | -A. Verb: get|logs|version|wait.
K() {
  _flagbad "$@" && { refuse "K $* (client option)"; return 97; }
  local a=("$@") i=0
  while [ "$i" -lt "${#a[@]}" ]; do case ${a[$i]} in -n) i=$((i + 2)) ;; -A) i=$((i + 1)) ;; *) break ;; esac; done
  case ${a[$i]:-} in get | logs | version | wait) ;; *) refuse "K $*"; return 97 ;; esac
  # Secrets are never read. The ONLY secret access is a name-only existence check of the run's credential Secret in the run namespace.
  if printf '%s\n' "$*" | grep -q -E '(^|[ ,/])secrets?([ ,/]|$)'; then
    [ -n "${CRED_SECRET:-}" ] && [ "$*" = "-n $NS get secret $CRED_SECRET -o name" ] || { refuse "K $* (secrets are not readable)"; return 97; }
  fi
  _exec K k "$@"
}

# KW: mutating kubectl. EXACT forms only; the namespace must be the run namespace; nothing else.
KW() {
  _flagbad "$@" && { refuse "KW $* (client option)"; return 97; }
  local f="$*" nsx="-n $NS" lab f1 w nwhy u
  case $NS in "$LIVE_NS" | "") refuse "KW $f (live or empty namespace)"; return 97 ;; esac
  # network-preflight-only scope: a strict subset of the forms below. Applies need the window; the deletes (cleanup) do not.
  if [ "${D1_SCOPE:-full}" = net ]; then
    case $f in
    "apply -f $E/rendered/namespace.yaml" | "apply -f $E/rendered/networkpolicy.yaml" | "apply -f $E/rendered/gateway-config.yaml" | \
      "apply -f $E/rendered/networkpolicy-idp.yaml" | "apply -f $E/rendered/netcheck-pod.yaml") w=1 ;;
    "$nsx delete pod netcheck --wait=true --timeout=60s" | "$nsx delete pvc -l herdrnetes.io/run-id=$RUN --wait=false" | "delete namespace $NS --wait=false") w=0 ;;
    *) refuse "KW $f (not permitted under network-preflight-only authorization)"; return 97 ;;
    esac
    if [ "$D1_MODE" = live ]; then
      nwhy=$(netonly_gate "$w") || { refuse "KW $f (network-preflight authorization: $nwhy)"; return 97; }
      u=$(K get namespace kube-system -o jsonpath='{.metadata.uid}' 2>/dev/null)
      [ -n "$u" ] && [ "$u" = "${PIN_KUBE_SYSTEM_UID:-}" ] || { refuse "KW $f (kube-system UID differs from the pin)"; return 97; }
    fi
  fi
  case $f in
  "apply -f $E/rendered/"*.yaml)
    f1=${f#apply -f }
    [[ $f1 =~ ^[A-Za-z0-9_./-]+\.yaml$ ]] && [[ $f1 != *..* ]] && [ -r "$f1" ] || { refuse "KW $f (file)"; return 97; }
    # every object must live in the run namespace; a Namespace object must BE the run namespace; nothing else
    _apply_scope_ok "$f1" || { refuse "KW $f (object outside the run namespace or a forbidden kind)"; return 97; } ;;
  "$nsx set image statefulset/$HSTS $HCTR="*)
    [[ ${f##*=} =~ ^[a-z0-9./_-]+@sha256:[0-9a-f]{64}$ ]] || { refuse "KW $f (image must be a digest)"; return 97; } ;;
  "$nsx delete pod $HPOD --grace-period=30" | "$nsx delete pod $HPOD --grace-period=0 --force") ;;
  "$nsx rollout status statefulset/$HSTS --timeout="[0-9]*s) ;;
  # --wait=false (RUN 1202-0727): a blocking PVC delete waits on kubernetes.io/pvc-protection while a (crash-looping) StatefulSet pod
  # still mounts the claim, and that pod only goes when the namespace is deleted AFTER this call: a circular wait (~78 min observed).
  "$nsx delete pvc -l herdrnetes.io/run-id=$RUN --wait=false") ;;
  "$nsx delete pod p3 --wait=true --timeout=60s") ;;
  "$nsx delete pod netcheck --wait=true --timeout=60s") ;;
  "delete namespace $NS --wait=false")
    lab=$(K get namespace "$NS" -o jsonpath='{.metadata.labels.herdrnetes\.io/run-id}' 2>/dev/null)
    dry || [ "$lab" = "$RUN" ] || { refuse "KW $f (namespace run label '$lab' != $RUN)"; return 97; } ;;
  *) refuse "KW $f"; return 97 ;;
  esac
  log "MUTATE kubectl $f"
  _exec KW k "$@"
}
_apply_scope_ok() { # rendered manifest: kinds allowlisted, namespaces, and no escape hatches anywhere in the objects
  local out; out=$(uv run --no-project --offline --with pyyaml python -I - "$1" "$NS" "${CRED_SECRET:-}" "$GW_CM" "${D1_SCOPE:-full}" <<'PY'
import sys, yaml
path, ns, cred, gwcm, scope = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
ok = {"Namespace", "Service", "StatefulSet", "NetworkPolicy", "Pod", "ConfigMap"}
ipb = [0]
def walk(o, why):
    if isinstance(o, dict):
        for k, v in o.items():
            if k == "hostPath": why.append("hostPath")
            if k == "privileged" and v is True: why.append("privileged")
            if k in ("hostNetwork", "hostPID", "hostIPC") and v is True: why.append(k)
            if k == "hostPort": why.append("hostPort")
            if k == "secretName" and v != cred: why.append("secret-volume:" + str(v))
            if k in ("secretKeyRef", "secretRef") and (not isinstance(v, dict) or v.get("name") != cred): why.append(k)
            if k == "secret" and isinstance(v, dict) and "secretName" not in v and v.get("name") != cred: why.append("projected-secret")
            # the ONLY ConfigMap a rendered pod may mount is the run-scoped gateway config, and only its two keys
            if k == "configMap" and isinstance(v, dict):
                if v.get("name") != gwcm: why.append("configmap-volume:" + str(v.get("name")))
                elif sorted(i.get("key") for i in v.get("items") or []) != ["ca.crt", "metadata.json"]: why.append("configmap-items")
            if k == "configMapKeyRef" or k == "configMapRef": why.append(k)
            if k == "projected": why.append("projected-volume")
            # egress holes: an ipBlock must be IPv4 /24../32 (never 0.0.0.0/0 or a wide block), with no except-list games
            if k == "ipBlock" and isinstance(v, dict):
                c = str(v.get("cidr", ""))
                try:
                    net, ln = c.split("/"); ln = int(ln)
                    okc = net.count(".") == 3 and 24 <= ln <= 32
                except ValueError:
                    okc = False
                # network-preflight-only scope: exact /32 destinations only (IDP_CIDRS), at most 8 per manifest
                if scope == "net" and (not okc or ln != 32): okc = False
                ipb[0] += 1
                if scope == "net" and ipb[0] > 8: why.append("ipblock-count")
                if not okc: why.append("ipblock:" + c)
            walk(v, why)
    elif isinstance(o, list):
        for v in o: walk(v, why)
n = 0
for d in yaml.safe_load_all(open(path)):
    if not d: continue
    n += 1
    k, m = d.get("kind"), d.get("metadata", {})
    if k not in ok: print("kind", k); sys.exit(1)
    # network-preflight-only scope: no workload but the credential-free netcheck pod
    if scope == "net" and (k not in ("Namespace", "NetworkPolicy", "ConfigMap", "Pod") or (k == "Pod" and m.get("name") != "netcheck")):
        print("net-scope", k, m.get("name")); sys.exit(1)
    if k == "ConfigMap":
        data = d.get("data") or {}
        if m.get("name") != gwcm or sorted(data) != ["ca.crt", "metadata.json"] or d.get("binaryData") or d.get("immutable") is not True:
            print("configmap-shape"); sys.exit(1)
        if any("PRIVATE KEY" in str(x) for x in data.values()): print("configmap-private-key"); sys.exit(1)
    if k == "Namespace":
        if m.get("name") != ns: print("ns-name"); sys.exit(1)
    elif m.get("namespace") != ns: print("object-ns", m.get("name")); sys.exit(1)
    why = []; walk(d, why)
    if why: print("forbidden", ",".join(why)); sys.exit(1)
if n == 0: print("empty"); sys.exit(1)
print("ok")
PY
  ) 2>/dev/null; [ "$out" = ok ]
}

# KX: kubectl exec with FIXED scripts only. Herdr pod (run ns) or this run's recorded workload pod (GW_NS).
declare -A HXS=(
  [endpoint]='printenv HN_GATEWAY_ENDPOINT'
  [hpids]='for d in /proc/[0-9]*; do c=$(tr "\0" " " <$d/cmdline 2>/dev/null); case $c in herdr*) echo "${d#/proc/} $c";; esac; done'
  [session]='f=$(find /home/herdr -maxdepth 6 -name session.json 2>/dev/null | head -n 1); [ -n "$f" ] && cat -- "$f"'
  [backups]='for d in $(find /home/herdr -maxdepth 6 -type d -name session-backups 2>/dev/null); do echo "$d $(ls -- "$d" | wc -l)"; done'
  [hclock]='date +%s%3N'
  # rc 0 with the log, or with the single line hn-attach-log=absent when no hn-attach has run in this pod (tmpfs); nonzero only when the exec or the read fails
  [hnlog]='f=/run/hn-attach/state/hn-attach.log; if [ -e "$f" ]; then cat -- "$f"; else echo hn-attach-log=absent; fi'
  # D1 credential-file preflight: who the container runs as, and the mounted Secret file's type, mode and owner, plus
  # whether this UID can OPEN it. `(: <f)` opens and closes without reading; the content is never read or printed.
  [credperm]='f=${HN_ATTACH_CRED_FILE:-/var/run/hn-attach/credential/env}; echo "uid=$(id -u) gid=$(id -g) groups=$(id -G | tr " " ,)"; if [ -e "$f" ]; then echo "target=$(stat -L -c "%F|%a|%u|%g" -- "$f")"; else echo "target=missing"; fi; if (: <"$f") 2>/dev/null; then echo "readable=yes"; else echo "readable=no"; fi'
  # Herdr-side workspace selection, checked independently of the operator side. Reads ONE non-secret key of the credential
  # file (count + exact-line match only; nothing is printed from the file) and the container env. @WS@ = the approved name.
  [credws]='f=${HN_ATTACH_CRED_FILE:-/var/run/hn-attach/credential/env}; if ! (: <"$f") 2>/dev/null; then echo cred_ws=unreadable; else n=$(grep -c "^OPENSHELL_WORKSPACE=" -- "$f"); if [ "$n" = 0 ]; then echo cred_ws=missing; elif [ "$n" != 1 ]; then echo cred_ws=multiple; elif grep -qx "OPENSHELL_WORKSPACE=@WS@" -- "$f"; then echo cred_ws=match; else echo cred_ws=mismatch; fi; fi; if [ -z "${OPENSHELL_WORKSPACE+x}" ]; then echo env_ws=unset; elif [ "$OPENSHELL_WORKSPACE" = @WS@ ]; then echo env_ws=match; else echo env_ws=mismatch; fi'
  # Gateway bootstrap preflight (booleans and PUBLIC-file hashes only; the credential file is read for two non-secret
  # keys by exact-line match and a count of unexpected key NAMES; nothing from it is printed). @GW@ = the rendered name.
  [gwcfg]='d=@DIR@; g=@GW@; f=${HN_ATTACH_CRED_FILE:-/var/run/hn-attach/credential/env}; m=$d/gateways/$g/metadata.json; c=$d/gateways/$g/mtls/ca.crt; [ "${OPENSHELL_SYSTEM_GATEWAY_DIR-}" = "$d" ] && echo env_sgd=match || echo env_sgd=mismatch; [ "${HN_ATTACH_MTLS_DIR-}" = "$d/gateways/$g/mtls" ] && echo env_mtls=match || echo env_mtls=mismatch; for x in meta:$m ca:$c; do k=${x%%:*}; p=${x#*:}; if [ -f "$p" ]; then echo "${k}_sha256=$(sha256sum <"$p" | cut -d" " -f1)"; [ -w "$p" ] && echo "${k}_writable=yes" || echo "${k}_writable=no"; else echo "${k}_sha256=missing"; fi; done; echo "top=$(ls -A -- "$d" 2>/dev/null | grep -v "^\.\." | tr "\n" ,)"; echo "gws=$(ls -A -- "$d/gateways" 2>/dev/null | tr "\n" ,)"; echo "mtls=$(ls -A -- "$d/gateways/$g/mtls" 2>/dev/null | tr "\n" ,)"; if ! (: <"$f") 2>/dev/null; then echo cred_gw=unreadable; else n=$(grep -c "^OPENSHELL_GATEWAY=" -- "$f"); if [ "$n" = 0 ]; then echo cred_gw=missing; elif [ "$n" != 1 ]; then echo cred_gw=multiple; elif grep -qxF "OPENSHELL_GATEWAY=$g" -- "$f"; then echo cred_gw=match; else echo cred_gw=mismatch; fi; n=$(grep -c "^OPENSHELL_SYSTEM_GATEWAY_DIR=" -- "$f"); if [ "$n" = 0 ]; then echo cred_sgd=absent; elif [ "$n" = 1 ] && grep -qxF "OPENSHELL_SYSTEM_GATEWAY_DIR=$d" -- "$f"; then echo cred_sgd=match; else echo cred_sgd=mismatch; fi; echo "cred_unexpected=$(grep -cvE "^(OPENSHELL_OIDC_CLIENT_SECRET|OPENSHELL_GATEWAY|OPENSHELL_WORKSPACE|OPENSHELL_SYSTEM_GATEWAY_DIR)=|^$" -- "$f")"; fi'
)
HXS[credws]=${HXS[credws]//@WS@/$D1_APPROVED_WORKSPACE}
# ---- D-T8 secret scan, version 2 (D1 T8 closeout; replaces the RUN 1203-0956 scan, which matched itself).
# The old script carried the literal key prefix in its own text; `sh -c "$s"` puts that text in the scanning shell's
# /proc/<pid>/cmdline, so every run reported proc_hits >= 1, and the count was of matching FILES (cmdline+environ), not processes.
# Invariants (tests/d1/scan.sh):
#   - neither pattern occurs in this script text or in any helper's argv: both are assembled at run time in unexported
#     shell variables and reach grep on stdin (`-f -`) from the printf builtin; no literal, no env, no temp file;
#   - /proc is scanned FIRST, from one glob snapshot, before the file scan runs any grep with a pattern;
#   - output is metadata only: pid, sanitized comm (<=15 of [A-Za-z0-9._-], `redacted` if it is itself secret-shaped),
#     field (cmdline|environ), type (key_prefix|jwt). Matched values, file names and environment are never printed;
#   - an unreadable field, a grep error, a missing tool or truncated output is reported, and secret_scan_verdict turns it
#     into `incomplete`, never `clean`. A process that exits between the snapshot and the read is `proc_gone` (reported).
# @PROC@ and @DIRS@ are fixed (/proc, the three D-T8 directories); the offline tests render them against fixtures.
HXS_SCAN_TMPL='P=@PROC@; k=sk; k="$k-ant-"; c="[A-Za-z0-9_-]"; j="ey""J$c+[.]$c+[.]$c+"; '
HXS_SCAN_TMPL+='echo "scan_version 2"; echo "proc_root $P"; echo "self_pid $$"; '
HXS_SCAN_TMPL+='for t in grep tr cut wc find; do command -v $t >/dev/null 2>&1 || echo "scan_error missing-$t"; done; '
HXS_SCAN_TMPL+='n=0; h=0; hf=0; u=0; g=0; '
HXS_SCAN_TMPL+='for d in "$P"/[0-9]*; do [ -d "$d" ] || continue; p=${d##*/}; case $p in *[!0-9]*) continue;; esac; n=$((n+1)); x=0; '
HXS_SCAN_TMPL+='m=$(tr -cd "A-Za-z0-9._-" <"$d/comm" 2>/dev/null | cut -c1-15); case $m in "") m=unknown;; *"$k"*|*ey[J]*) m=redacted;; esac; '
HXS_SCAN_TMPL+='for fl in cmdline environ; do f=$d/$fl; r=0; '
HXS_SCAN_TMPL+='for t in key_prefix jwt; do if [ $t = key_prefix ]; then printf "%s\n" "$k" | grep -qazF -f - -- "$f" 2>/dev/null; else printf "%s\n" "$j" | grep -qazE -f - -- "$f" 2>/dev/null; fi; s=$?; '
HXS_SCAN_TMPL+='if [ $s = 0 ]; then echo "proc_hit pid=$p comm=$m field=$fl type=$t"; hf=$((hf+1)); x=1; elif [ $s != 1 ]; then r=1; fi; done; '
HXS_SCAN_TMPL+='if [ $r = 1 ]; then if [ -d "$d" ]; then echo "proc_unreadable pid=$p comm=$m field=$fl"; u=$((u+1)); else echo "proc_gone pid=$p field=$fl"; g=$((g+1)); fi; fi; done; '
HXS_SCAN_TMPL+='[ $x = 0 ] || h=$((h+1)); done; '
HXS_SCAN_TMPL+='echo "proc_pids $n"; echo "proc_hits $h"; echo "proc_hit_fields $hf"; echo "proc_unreadable $u"; echo "proc_gone $g"; '
HXS_SCAN_TMPL+='o=0; oe=ok; for q in @DIRS@; do if [ ! -e "$q" ]; then echo "files_with_key_or_jwt $q 0 absent"; continue; fi; '
HXS_SCAN_TMPL+='l=$(printf "%s\n%s\n" "$k" "$j" | grep -rIlE -f - -- "$q" 2>/dev/null); s=$?; c=0; [ -z "$l" ] || c=$(printf "%s\n" "$l" | wc -l | tr -d " "); '
HXS_SCAN_TMPL+='case $s in 0|1) st=ok;; *) st=error;; esac; echo "files_with_key_or_jwt $q $c $st"; '
HXS_SCAN_TMPL+='z=$(find "$q" -name oidc_token.json 2>/dev/null) || oe=error; [ -z "$z" ] || o=$((o+$(printf "%s\n" "$z" | wc -l))); done; '
HXS_SCAN_TMPL+='echo "oidc_token_json $o $oe"; echo "scan_complete 1"'
HXS_SCAN_DIRS='/home/herdr /run/herdr /tmp'
# scan_render <proc-root> <dirs>: the scan script for a /proc root and a space-separated directory list (fixed in live use).
# Arguments are restricted to absolute paths of [A-Za-z0-9/._-] (no glob, quote, '&' or word-splitting surprises).
scan_render() {
  local a s
  for a in $1 $2; do [[ $a =~ ^/[A-Za-z0-9/._-]+$ ]] || { echo "scan_render: refused path" >&2; return 1; }; done
  [[ $1 != *" "* ]] || { echo "scan_render: refused proc root" >&2; return 1; }
  s=${HXS_SCAN_TMPL//@PROC@/"$1"}; printf '%s' "${s//@DIRS@/"$2"}"
}
HXS[scan]=$(scan_render /proc "$HXS_SCAN_DIRS")
HXS[gwcfg]=${HXS[gwcfg]//@DIR@/$GW_CFG_DIR}   # @GW@ is bound by gwcfg_bind once the site's POD_GATEWAY_NAME is validated
gw_name_ok() { [[ ${1:-} =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,62}$ ]] && [ "$1" != . ] && [ "$1" != .. ]; }
gwcfg_bind() { gw_name_ok "${1:-}" || return 1; case ${HXS[gwcfg]} in *@GW@*) HXS[gwcfg]=${HXS[gwcfg]//@GW@/$1} ;; esac; }
# gwcfg_ok <gwcfg output> <render record>: the pod sees exactly the validated metadata.json and ca.crt (same sha256, not
# writable), at the fixed paths, with nothing else in the registry (no tls.crt/tls.key, no second gateway, no
# active_gateway), the env points at them, and the credential file selects the same gateway, names no other system
# gateway dir and carries no unexpected key. Prints the reason.
gwcfg_ok() {
  local f=$1 r=$2 want k
  for k in env_sgd=match env_mtls=match meta_writable=no ca_writable=no top=gateways, mtls=ca.crt, cred_gw=match cred_unexpected=0; do
    grep -qxF "$k" "$f" || { echo "gateway bootstrap check failed: expected $k, got '$(grep -o "^${k%%=*}=.*" "$f" | head -n 1)'"; return 1; }
  done
  grep -qxE 'cred_sgd=(absent|match)' "$f" || { echo "credential file names another OPENSHELL_SYSTEM_GATEWAY_DIR ($(grep -o '^cred_sgd=.*' "$f"))"; return 1; }
  grep -qxE 'gws=[A-Za-z0-9_][A-Za-z0-9._-]*,' "$f" || { echo "the system gateway registry does not hold exactly one gateway"; return 1; }
  for k in meta ca; do
    want=$(sed -n "s/^${k/meta/metadata}_sha256=//p" "$r")
    [[ $want =~ ^[0-9a-f]{64}$ ]] && grep -qxF "${k}_sha256=$want" "$f" || { echo "mounted $k does not match the validated input (sha256)"; return 1; }
  done
  echo "ok metadata+ca match the validated inputs; credential selects the same gateway; no client certificate or key mounted"
}
# credws_ok <credws output>: the credential file names exactly the approved workspace once, and the container env does not
# name a different one (hn-attach also refuses a conflict itself). Prints the reason.
credws_ok() {
  local f=$1
  grep -qx 'cred_ws=match' "$f" || { echo "credential file OPENSHELL_WORKSPACE is not exactly '$D1_APPROVED_WORKSPACE' ($(grep -o 'cred_ws=[a-z]*' "$f" || echo cred_ws=no-output))"; return 1; }
  grep -qxE 'env_ws=(unset|match)' "$f" || { echo "container env OPENSHELL_WORKSPACE conflicts with the approved workspace ($(grep -o 'env_ws=[a-z]*' "$f" || echo env_ws=no-output))"; return 1; }
  echo "ok workspace=$D1_APPROVED_WORKSPACE $(grep -o 'env_ws=[a-z]*' "$f")"
}
declare -A WXS=(
  [ident]='cat /sandbox/out/identity; pid=$(sed -n "s/^pid=//p" /sandbox/out/identity); echo "procstart=$(sed "s/.*) //" /proc/$pid/stat | awk "{print \$20}")"; echo "last=$(tail -n 1 /sandbox/out/counter.log)"'
  [log]='tail -n 20000 /sandbox/out/counter.log'
  [clock]='date +%s%3N'
  [ptysize]='pid=$(sed -n "s/^pid=//p" /sandbox/out/identity); stty -F /proc/$pid/fd/0 size 2>&1'
)
# cred_preflight_ok <credperm output> [uid] [fsgroup]: the projected Secret file is a regular file that the container
# UID can open, with no write bit and no world bits, owned by that UID or group-owned by fsGroup. Prints the reason.
cred_preflight_ok() {
  local f=$1 uid=${2:-1000} fsg=${3:-1000} t typ mode ou og
  grep -qx "uid=$uid gid=[0-9]* groups=.*" "$f" || { echo "container is not running as uid $uid"; return 1; }
  grep -q -E "^uid=.* groups=(.*,)?$fsg(,.*)?$" "$f" || { echo "fsGroup $fsg is not among the container's groups"; return 1; }
  t=$(sed -n 's/^target=//p' "$f"); [ -n "$t" ] && [ "$t" != missing ] || { echo "credential file missing"; return 1; }
  IFS='|' read -r typ mode ou og <<<"$t"
  [ "$typ" = "regular file" ] || { echo "credential target is not a regular file ($typ)"; return 1; }
  [[ $mode =~ ^[0-7]{3,4}$ ]] || { echo "unparsable mode ($mode)"; return 1; }
  (( (8#$mode & 8#0222) == 0 )) || { echo "credential file is writable (mode $mode)"; return 1; }
  (( (8#$mode & 8#0007) == 0 )) || { echo "credential file has world permission bits (mode $mode)"; return 1; }
  [ "$ou" = "$uid" ] || [ "$og" = "$fsg" ] || { echo "credential file is owned by $ou:$og, neither uid $uid nor group $fsg"; return 1; }
  grep -qx 'readable=yes' "$f" || { echo "uid $uid cannot open the credential file (mode $mode owner $ou:$og; check fsGroup and the Secret defaultMode)"; return 1; }
  echo "ok mode=$mode owner=$ou:$og"
}
KXH() { # KXH <script-id> [arg]: exec a fixed script in the Herdr pod
  _net_forbid "KXH $*" || return 97
  local id=$1 s
  s=${HXS[$id]:-}
  [ -n "$s" ] || { refuse "KXH $id (unknown script)"; return 97; }
  _exec KXH k -n "$NS" exec "$HPOD" -c "$HCTR" -- sh -c "$s"
}
KXP() { # KXP <host>: external egress probe from the Herdr pod (D-T8 vi); host is a parameter, never an internal name
  _net_forbid "KXP $*" || return 97
  [[ ${1:-} =~ ^[A-Za-z0-9.-]{1,100}$ ]] && ! loopback_ref "$1" && ! [[ $1 =~ ^[0-9.]+$ ]] || { refuse "KXP ${1:-} (host: a DNS name is required; IP literals and loopback are refused, as in endpoint_ok)"; return 97; }
  _exec KXP k -n "$NS" exec "$HPOD" -c "$HCTR" -- sh -c "timeout 5 bash -c 'exec 3<>/dev/tcp/$1/443' && echo reachable || echo blocked"
}
# ---------------------------------------------------------------- bounded network preflight (d1-preflight.md 3.3)
# ip4_in_cidr <a.b.c.d> <net/len>
ip4_int() { local IFS=.; read -r a b c d <<<"$1"; echo $(( (a << 24) | (b << 16) | (c << 8) | d )); }
ip4_ok() { [[ ${1:-} =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] && (( BASH_REMATCH[1] < 256 && BASH_REMATCH[2] < 256 && BASH_REMATCH[3] < 256 && BASH_REMATCH[4] < 256 )); }
ip4_in_cidr() {
  local n=${2%/*} l=${2#*/} m; ip4_ok "$1" && ip4_ok "$n" && [[ $l =~ ^[0-9]{1,2}$ ]] && [ "$l" -le 32 ] || return 1
  m=$(( l == 0 ? 0 : (0xFFFFFFFF << (32 - l)) & 0xFFFFFFFF )); [ $(( $(ip4_int "$1") & m )) = $(( $(ip4_int "$n") & m )) ]
}
# ip4_reserved / ip4_private <a.b.c.d>
ip4_reserved() { local o=${1%%.*} t; t=$(cut -d. -f2 <<<"$1"); [ "$o" = 0 ] || [ "$o" = 127 ] || [ "$o" -ge 224 ] || { [ "$o" = 169 ] && [ "$t" = 254 ]; }; }
ip4_private() { local o=${1%%.*} t; t=$(cut -d. -f2 <<<"$1"); [ "$o" = 10 ] || { [ "$o" = 172 ] && [ "$t" -ge 16 ] && [ "$t" -le 31 ]; } || { [ "$o" = 192 ] && [ "$t" = 168 ]; } || { [ "$o" = 100 ] && [ "$t" -ge 64 ] && [ "$t" -le 127 ]; }; }
# idp_cidr_ok <cidr> <net-dns output>: a measured basis. At least /24 (never 0.0.0.0/0 or a wide block), and it covers
# EVERY address the pod resolved for the IdP host. Prints the reason.
idp_cidr_ok() {
  local c=$1 f=$2 a n=0
  local l=${c#*/}
  [[ $c =~ ^[0-9.]+/[0-9]{1,2}$ ]] && ip4_ok "${c%/*}" || { echo "IDP_CIDR is not an IPv4 CIDR"; return 1; }
  [ "$l" -ge 24 ] && [ "$l" -le 32 ] || { echo "IDP_CIDR prefix must be /24../32 (no wide egress)"; return 1; }
  ip4_reserved "${c%/*}" && { echo "IDP_CIDR is in a reserved range (loopback, link-local/metadata, multicast, 0/8, 240/4)"; return 1; }
  [ "${IDP_CIDR_PRIVATE_OK:-0}" = 1 ] || ! ip4_private "${c%/*}" || { echo "IDP_CIDR is RFC1918/CGNAT (could be an in-cluster service); needs the owner override IDP_CIDR_PRIVATE_OK=1"; return 1; }
  [ -s "$f" ] || { echo "no pod-side DNS measurement (run 'net dns' first)"; return 1; }
  while read -r k a; do [ "$k" = idp_dns ] || continue; n=$((n + 1))
    ip4_reserved "$a" && { echo "pod-resolved address $a is reserved (loopback, link-local/metadata, multicast): refusing"; return 1; }
    ip4_in_cidr "$a" "$c" || { echo "IDP_CIDR does not cover the pod-resolved address $a"; return 1; }; done <"$f"
  [ "$n" -ge 1 ] || { echo "the pod resolved no IdP address"; return 1; }
  echo "ok covers $n pod-resolved address(es)"
}
# ---- IDP_CIDRS: an exact, owner-selected set of IPv4 /32 destinations (multi-address IdP; d1-preflight.md 3.3)
readonly IDP_CIDRS_MAX=8   # constant; not configurable from the environment or the site file
# ip4_strict <a.b.c.d>: canonical dotted quad only (no leading zeros, octets 0..255, base-10 arithmetic). Every address on the
# IDP_CIDRS path (owner input, idp_dns, idp_ip_443) goes through this, and sets are compared as canonical STRINGS.
ip4_strict() { [[ ${1:-} =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] \
  && (( 10#${BASH_REMATCH[1]} <= 255 && 10#${BASH_REMATCH[2]} <= 255 && 10#${BASH_REMATCH[3]} <= 255 && 10#${BASH_REMATCH[4]} <= 255 )); }
# ip4_public_why <a.b.c.d> (already ip4_strict): prints why the address is not an acceptable public IdP destination; rc 0 = refused.
# No private exception exists on this path (IDP_CIDR_PRIVATE_OK is NOT consulted). TEST-NET-1/2/3 are refused in live mode only.
ip4_public_why() {
  local a=$1 r
  case $a in 10.* | 192.168.*) echo "$a is RFC1918"; return 0 ;; esac   # (10/8, 192.168/16: prefix match, no private literal in this file)
  for r in 0.0.0.0/8:this-network 127.0.0.0/8:loopback 169.254.0.0/16:link-local/metadata 224.0.0.0/4:multicast 240.0.0.0/4:reserved/broadcast \
           172.16.0.0/12:RFC1918 100.64.0.0/10:CGNAT 192.0.0.0/24:IETF-protocol-assignments \
           198.18.0.0/15:benchmarking 192.88.99.0/24:6to4-relay 192.31.196.0/24:AS112 192.52.193.0/24:AMT 192.175.48.0/24:AS112 \
           168.63.129.16/32:cloud-platform-metadata; do
    ip4_in_cidr "$a" "${r%%:*}" && { echo "$a is ${r#*:} (${r%%:*})"; return 0; }
  done
  if [ "${D1_MODE:-}" = live ]; then
    for r in 192.0.2.0/24 198.51.100.0/24 203.0.113.0/24; do ip4_in_cidr "$a" "$r" && { echo "$a is documentation TEST-NET ($r; refused in live mode)"; return 0; }; done
  fi
  return 1
}
# _ip4_sort: canonical numeric order of one address per line (input already ip4_strict)
_ip4_sort() { sort -t. -k1,1n -k2,2n -k3,3n -k4,4n -u; }
# idp_cidrs_canon <list>: validate the FORMAT of the owner's IDP_CIDRS and print the canonical form (numeric order, comma-joined
# a.b.c.d/32). Refuses anything but 1..IDP_CIDRS_MAX distinct public IPv4 /32s separated by single commas. Prints the reason on failure.
idp_cidrs_canon() {
  local l=${1-} c a seen=, n=0 out
  local -a e
  [[ $l =~ ^[0-9./,]{1,256}$ ]] || { echo "IDP_CIDRS may contain only digits, '.', '/' and ',' (no spaces, quotes, newlines or shell/YAML syntax; at most 256 characters)"; return 1; }
  [[ $l != ,* && $l != *, && $l != *,,* ]] || { echo "IDP_CIDRS has an empty element"; return 1; }
  IFS=, read -r -a e <<<"$l"
  for c in "${e[@]}"; do
    n=$((n + 1)); [ "$n" -le "$IDP_CIDRS_MAX" ] || { echo "IDP_CIDRS holds more than $IDP_CIDRS_MAX addresses"; return 1; }
    [[ $c == */32 ]] || { echo "IDP_CIDRS entry '$c' is not a /32 (every destination must be a single IPv4 address)"; return 1; }
    a=${c%/32}; ip4_strict "$a" || { echo "IDP_CIDRS entry '$c' is not a canonical IPv4 address (octets 0..255, no leading zeros)"; return 1; }
    out=$(ip4_public_why "$a") && { echo "IDP_CIDRS entry refused: $out"; return 1; }
    [[ $seen != *",$a,"* ]] || { echo "IDP_CIDRS lists $a twice"; return 1; }
    seen="$seen$a,"
  done
  [ "$n" -ge 1 ] || { echo "IDP_CIDRS is empty"; return 1; }
  tr ',' '\n' <<<"${seen:1:-1}" | _ip4_sort | sed 's|$|/32|' | paste -sd, -
}
# idp_dns_set <netcheck log>: the canonical comma-joined /32 set of pod-resolved IdP addresses; refuses malformed, non-public or too
# many answers (or the pod's overflow marker). Prints the reason on failure.
idp_dns_set() {
  local f=$1 k a rest n=0 why list=
  [ -s "$f" ] || { echo "no pod-side DNS measurement (run 'net dns' first)"; return 1; }
  ! grep -qx 'idp_dns_overflow' "$f" || { echo "the pod resolved more than $IDP_CIDRS_MAX IdP addresses"; return 1; }
  while read -r k a rest; do [ "$k" = idp_dns ] || continue
    [ -z "$rest" ] && ip4_strict "$a" || { echo "malformed pod-side DNS line"; return 1; }
    why=$(ip4_public_why "$a") && { echo "pod-resolved address refused: $why"; return 1; }
    list="$list$a"$'\n'
  done <"$f"
  list=$(printf '%s' "$list" | _ip4_sort); n=$(grep -c . <<<"$list")
  [ -n "$list" ] && [ "$n" -ge 1 ] || { echo "the pod resolved no IdP address"; return 1; }
  [ "$n" -le "$IDP_CIDRS_MAX" ] || { echo "the pod resolved more than $IDP_CIDRS_MAX IdP addresses"; return 1; }
  sed 's|$|/32|' <<<"$list" | paste -sd, -
}
# idp_cidrs_ok <IDP_CIDRS> <net-dns output>: the owner's set must EQUAL the set the pod resolved at 'net dns' (order-independent).
# Never consults workstation DNS; never admits an address the owner did not list. Prints the canonical set, or the reason.
idp_cidrs_ok() {
  local want got miss extra
  want=$(idp_cidrs_canon "$1") || { echo "$want"; return 1; }
  got=$(idp_dns_set "$2") || { echo "$got"; return 1; }
  if [ "$want" != "$got" ]; then
    miss=$(comm -13 <(tr , '\n' <<<"$want" | sort) <(tr , '\n' <<<"$got" | sort) | paste -sd, -)
    extra=$(comm -23 <(tr , '\n' <<<"$want" | sort) <(tr , '\n' <<<"$got" | sort) | paste -sd, -)
    echo "IDP_CIDRS does not equal the pod-resolved set (missing: ${miss:-none}; extra: ${extra:-none})"; return 1
  fi
  echo "$want"
}
# idp_ip_verdict <netcheck log> <ok|blocked>: every pod-resolved address has exactly one well-formed per-address TCP 443 line with the
# expected state, and no per-address line names an address the pod did not resolve.
idp_ip_verdict() {
  local f=$1 want=$2 k a st rest dns=, n
  while read -r k a rest; do [ "$k" = idp_dns ] && ip4_strict "$a" && dns="$dns$a,"; done <"$f"
  while read -r k a st rest; do [ "$k" = idp_ip_443 ] || continue
    [ -z "$rest" ] && ip4_strict "$a" && { [ "$st" = ok ] || [ "$st" = blocked ]; } || { echo "malformed per-address TCP 443 line"; return 1; }
    [[ $dns == *",$a,"* ]] || { echo "per-address TCP 443 result for $a, which the pod did not resolve"; return 1; }
  done <"$f"
  for a in $(tr , ' ' <<<"$dns"); do
    n=$(grep -c -x "idp_ip_443 $a \(ok\|blocked\)" "$f")
    [ "$n" = 1 ] || { echo "expected exactly one per-address TCP 443 result for $a, got $n"; return 1; }
    grep -qx "idp_ip_443 $a $want" "$f" || { echo "IdP address $a TCP 443 expected $want, got $(sed -n "s/^idp_ip_443 $a //p" "$f")"; return 1; }
  done
}
# net_verdict <dns|verify> <netcheck log> <idp-policy-applied 0|1>: prints pass or the STOP reason
net_verdict() {
  local ph=$1 f=$2 idp=$3 want a
  grep -q '^idp_dns ' "$f" || { echo "pod-side DNS returned no IdP address"; return 1; }
  ! grep -qx 'idp_dns_overflow' "$f" || { echo "the pod resolved more than $IDP_CIDRS_MAX IdP addresses"; return 1; }
  [ "$(grep '^idp_dns ' "$f" | sort -u | wc -l)" -le "$IDP_CIDRS_MAX" ] || { echo "the pod resolved more than $IDP_CIDRS_MAX IdP addresses"; return 1; }
  while read -r k a; do [ "$k" = idp_dns ] || continue; ip4_strict "$a" || { echo "unparsable pod-side DNS answer"; return 1; }
    ! ip4_reserved "$a" || { echo "pod-resolved IdP address $a is reserved (loopback, link-local/metadata, multicast)"; return 1; }; done <"$f"
  grep -qx 'gw_8080=ok' "$f" || { echo "gateway Service not reachable on 8080 under the D1 policy ($(grep -o '^gw_8080=.*' "$f" || echo no-output))"; return 1; }
  grep -qx 'ext_dns=ok' "$f" || { echo "the external probe host did not resolve pod-side, so an external 'blocked' would prove nothing"; return 1; }
  grep -qx 'ext_443=blocked' "$f" || { echo "unrelated external egress is NOT blocked ($(grep -o '^ext_443=.*' "$f" || echo no-output)): default-deny not effective"; return 1; }
  want=blocked; [ "$idp" = 1 ] && want=ok
  [ "$ph" = verify ] && [ "$idp" != 1 ] && { echo "verify needs the IdP policy (run the idp step)"; return 1; }
  grep -qx "idp_443=$want" "$f" || { echo "IdP 443 expected $want, got '$(grep -o '^idp_443=.*' "$f" || echo no-output)'"; return 1; }
  if [ "$idp" = 1 ]; then local cidr mode got; cidr=$(cat "$E/idp-applied" 2>/dev/null); mode=$(cat "$E/idp-mode" 2>/dev/null)
    # the network-only scope only ever applies an exact /32 set: a missing or legacy mode marker is a STOP, never a downgrade
    [ "${D1_SCOPE:-full}" != net ] || [ "$mode" = cidrs ] || { echo "network-only scope requires the exact IDP_CIDRS mode (idp-mode=${mode:-missing})"; return 1; }
    if [ "$mode" = cidrs ]; then
      got=$(idp_dns_set "$f") || { echo "$got"; return 1; }
      [ "$got" = "$cidr" ] || { echo "pod-resolved IdP set changed since 'net dns' (now $got; approved $cidr): STOP, the policy is never extended"; return 1; }
    else
      while read -r k a; do [ "$k" = idp_dns ] || continue; ip4_in_cidr "$a" "$cidr" || { echo "pod-resolved IdP address $a is outside the applied IDP_CIDR $cidr (DNS changed since 'net dns')"; return 1; }; done <"$f"
    fi
  fi
  idp_ip_verdict "$f" "$want" || return 1
  echo pass
}

WPOD() { cat "$E/wpod" 2>/dev/null; }
wpod_ok() { # the recorded workload pod still carries THIS sandbox's labels and the recorded UID
  dry && return 0
  local w r; w=$(WPOD); nz "$w" || return 1
  r=$(K -n "$GW_NS" get pod "$w" -o jsonpath='{.metadata.labels.openshell\.ai/boundary-pair} {.metadata.labels.openshell\.ai/boundary-role} {.metadata.uid}' 2>/dev/null) || return 1
  [ "$r" = "$(cat "$E/sbx_id") workload $(cat "$E/wuid" 2>/dev/null)" ]
}
KXW() { # KXW <script-id>: read-only fixed script in THIS run's workload pod (outside the run namespace; no mutation)
  _net_forbid "KXW $*" || return 97
  local s=${WXS[${1:-}]:-} w c
  [ -n "$s" ] || { refuse "KXW ${1:-} (unknown script)"; return 97; }
  wpod_ok || { refuse "KXW $1 (workload pod identity guard)"; return 97; }
  w=$(WPOD); c=$(cat "$E/wctr" 2>/dev/null)
  if dry; then w=${w:-<workload-pod>}; c=${c:-<container>}; fi
  _exec KXW k -n "$GW_NS" exec "$w" -c "$c" -- sh -c "$s"
}

# KH: the Herdr CLI inside the Herdr pod. Allowlisted subcommands, validated operands, every send is ledgered.
KH() {
  _net_forbid "KH $*" || return 97
  local a=("$@") id
  id=${a[2]:-}
  case "${a[0]:-} ${a[1]:-}" in
  "status server" | "pane list") [ "$#" -le 2 ] || { refuse "KH $*"; return 97; } ;;
  "server status") [ "$#" -eq 2 ] || { refuse "KH $*"; return 97; } ;;
  "pane read")
    [[ $id =~ ^[A-Za-z0-9_:.-]{1,64}$ ]] && [ "${a[3]:-}" = --source ] && [[ ${a[4]:-} =~ ^(visible|recent|recent-unwrapped)$ ]] && [ "${a[5]:-}" = --lines ] && [[ ${a[6]:-} =~ ^[0-9]{1,4}$ ]] && [ "$#" -eq 7 ] || { refuse "KH $*"; return 97; } ;;
  "pane send-text")
    [[ $id =~ ^[A-Za-z0-9_:.-]{1,64}$ ]] && [ "$#" -eq 4 ] && [[ ${a[3]} =~ ^[A-Za-z0-9\ _.:=/-]{1,200}$ ]] || { refuse "KH pane send-text (operand: printable allowlist only; no control bytes)"; return 97; }
    ledger_send "$id" text "${a[3]}" ;;
  "pane send-keys")
    [[ $id =~ ^[A-Za-z0-9_:.-]{1,64}$ ]] && [ "$#" -eq 4 ] && [[ ${a[3]} =~ ^(Enter|Escape|Up|Down)$ ]] || { refuse "KH pane send-keys (key allowlist: Enter, Escape, Up, Down; never Ctrl-D/Ctrl-P)"; return 97; }
    ledger_send "$id" key "${a[3]}" ;;
  "pane close")
    [[ $id =~ ^[A-Za-z0-9_:.-]{1,64}$ ]] && [ "$#" -eq 3 ] || { refuse "KH $*"; return 97; } ;;
  "workspace create") [ "${a[2]:-}" = --label ] && [[ ${a[3]:-} =~ ^[a-z0-9-]{1,32}$ ]] && [ "${a[4]:-}" = --no-focus ] && [ "$#" -eq 5 ] || { refuse "KH $*"; return 97; } ;;
  "pane split") [[ $id =~ ^[A-Za-z0-9_:.-]{1,64}$ ]] && [ "${a[3]:-}" = --direction ] && [[ ${a[4]:-} =~ ^(right|down)$ ]] && [ "${a[5]:-}" = --no-focus ] && [ "$#" -eq 6 ] || { refuse "KH $*"; return 97; } ;;
  *) refuse "KH $* (herdr subcommand not allowlisted; never server stop, never pane run)"; return 97 ;;
  esac
  _exec KH k -n "$NS" exec "$HPOD" -c "$HCTR" -- herdr "$@"
}
ledger_send() { # <pane> <text|key> <value>: every send-text/send-keys the harness issues, for the zero-send check
  printf '%s %s %s %s\n' "$(ems)" "$1" "$2" "$3" >>"$E/sends.log"
}
sends_since() { # <pane> <t0_ms>: number of harness sends to <pane> at or after t0 (the zero-send assertion for auto reattach)
  awk -v p="$1" -v t="$2" '$2 == p && $1 >= t {n++} END {print n + 0}' "$E/sends.log" 2>/dev/null || echo 0
}

# O: OpenShell CLI on the operator side, isolated config, explicit -g. Mutations: the recorded create/delete only.
# Every `sandbox` call carries `--workspace $WS` as arguments 3-4, exactly; any other workspace selector anywhere
# (`--workspace=…`, a second `--workspace`, `--all-workspaces`) is refused, and `gateway list` takes none.
O() {
  _net_forbid "O $*" || return 97
  local sub="${1:-} ${2:-}" x
  for x in "$@"; do case $x in --all-workspaces* | --workspace=*) refuse "O $* (workspace selector form: $x)"; return 97 ;; esac; done
  case $sub in
  "sandbox "*)
    [ "${3:-}" = --workspace ] && ws_ok "${4:-}" && [ "$4" = "$WS" ] || { refuse "O $* (workspace: arguments 3-4 must be exactly --workspace $WS)"; return 97; }
    for x in "${@:5}"; do case $x in --workspace*) refuse "O $* (a second workspace selector)"; return 97 ;; esac; done ;;
  *) for x in "$@"; do case $x in --workspace*) refuse "O $* (no workspace selector outside sandbox calls)"; return 97 ;; esac; done ;;
  esac
  case $sub in
  "sandbox get") [ "${5:-}" = "$SBX" ] && [ "$*" = "sandbox get --workspace $WS $SBX -o json" ] || { refuse "O $*"; return 97; } ;;
  "sandbox list") [ "$#" -eq 4 ] || { refuse "O $*"; return 97; } ;;
  "gateway list") [ "$#" -eq 2 ] || { refuse "O $*"; return 97; } ;;
  "sandbox create")
    [ "${5:-}" = --name ] && [ "${6:-}" = "$SBX" ] && [ "${*:7}" = "${CREATE_OPTS[*]} -- ${LAUNCH_ARGV[*]}" ] || { refuse "O sandbox create (not the exact recorded argv)"; return 97; }
    for x in "$@"; do [ "$(nbytes "$x")" -le "$ARG_ELEM_MAX" ] || { refuse "O sandbox create (argument over $ARG_ELEM_MAX bytes)"; return 97; }; done
    for x in "${@:5}"; do
      case $x in --no-keep | --keep | --driver-config* | --upload* | --workspace* | --editor* | --forward* | --expose* | --provider* | --policy*) refuse "O sandbox create ($x)"; return 97 ;; esac
    done
    [ ! -e "$E/created-sandbox-id" ] || { refuse "O sandbox create (already created by this run)"; return 97; } ;;
  "sandbox delete")
    [ "$#" -eq 5 ] && [ "$5" = "$SBX" ] || { refuse "O $* (only this run's sandbox name)"; return 97; }
    sbx_identity_guard || { refuse "O sandbox delete (identity guard: not the sandbox this run created)"; return 97; } ;;
  *) refuse "O $* (never exec, forward, connect, provider, policy, upload, download, stop, start from the harness)"; return 97 ;;
  esac
  case $sub in "sandbox create" | "sandbox delete") log "MUTATE openshell $sub $SBX (workspace $WS)" ;; esac
  _exec O o "$@"
}
sbx_json() { O sandbox get --workspace "$WS" "$SBX" -o json >"$1" 2>"$1.err"; }
# sbx_ws_ok <get-json>: the gateway reports the sandbox in the approved workspace (`workspace` key: OS/crates/openshell-cli/src/run.rs:3121)
sbx_ws_ok() { [ "$(sbx_field "$1" '.workspace // empty')" = "$WS" ]; }
sbx_field() { jq -r "$2" "$1" 2>/dev/null; }
# identity guard: the sandbox now bearing $SBX has the id recorded at create AND this run's label AND this name
sbx_identity_guard() {
  dry && return 0
  local f=$E/obs/guard-sbx.json want n id lr
  want=$(cat "$E/created-sandbox-id" 2>/dev/null); nz "$want" || return 1
  sbx_json "$f" || return 1
  n=$(sbx_field "$f" '.name // empty'); id=$(sbx_field "$f" '.id // empty'); lr=$(sbx_field "$f" '.labels["exp008.run"] // empty')
  # want=none: the create request failed after it may have been admitted, so no id was ever read back. The run-unique
  # name AND label must then match (the name embeds this RUN; no other run can produce both).
  [ -n "$id" ] && [ "$n" = "$SBX" ] && [ "$lr" = "$RUN" ] && sbx_ws_ok "$f" && { [ "$want" = none ] || [ "$id" = "$want" ]; }
}
# sbx_discover: read-only (as Stage C4). present | absent | ambiguous:<why> | mismatch:<why>. Never assumes absence.
sbx_discover() {
  local f=$E/obs/cleanup-sbx.json rc crs mine=0 want r n id lr
  if [ "${D1_SCOPE:-full}" = net ]; then
    # network-preflight-only: no OpenShell call. "absent" only when NO full-D1 step ever ran in this RUN (create was impossible) AND
    # the cluster-wide Sandbox CR list is readable and names no $SBX. Anything else keeps the namespace for owner inspection.
    r=
    for n in done-herdr done-create create-state created-sandbox-id client.pid; do [ ! -e "$E/$n" ] || { r=ambiguous:full-d1-state-present-use-full-d1-cleanup; break; }; done
    if [ -z "$r" ]; then
      if ! crs=$(K get sandboxes.agents.x-k8s.io -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}' 2>/dev/null); then r=ambiguous:sandbox-cr-list-unreadable
      else mine=$(grep -c -F -e "$SBX" <<<"$crs" || true); [ "$mine" = 0 ] && r=absent || r=ambiguous:sandbox-cr-present; fi
    fi
    echo "discovery=${r%%:*} reason=$([ "${r#*:}" != "$r" ] && echo "${r#*:}" || echo none) cli_rc=not-used(network-preflight) cr_matching=$mine" >"$E/obs/cleanup-discovery.txt"
    echo "$r"; return 0
  fi
  if dry; then echo present; return 0; fi
  O sandbox get --workspace "$WS" "$SBX" -o json >"$f" 2>"$f.err"; rc=$?
  want=$(cat "$E/created-sandbox-id" 2>/dev/null)
  if ! crs=$(K get sandboxes.agents.x-k8s.io -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}' 2>/dev/null); then r=ambiguous:sandbox-cr-list-unreadable
  else
    mine=$(grep -c -F -e "$SBX" <<<"$crs" || true)
    if [ "$rc" = 0 ]; then
      n=$(sbx_field "$f" '.name // empty'); id=$(sbx_field "$f" '.id // empty'); lr=$(sbx_field "$f" '.labels["exp008.run"] // empty')
      if ! jq -e 'type == "object"' "$f" >/dev/null 2>&1; then r=ambiguous:get-output-not-json
      elif [ "$n" != "$SBX" ]; then r=mismatch:name
      elif ! sbx_ws_ok "$f"; then r=mismatch:workspace
      elif [ "$lr" != "$RUN" ]; then r=mismatch:labels
      elif [ -z "$id" ]; then r=mismatch:no-id
      elif [ -n "$want" ] && [ "$want" != none ] && [ "$want" != "$id" ]; then r=mismatch:id-differs-from-recorded
      elif [ -z "$want" ]; then r=ambiguous:no-recorded-id-at-create
      else r=present; fi
    elif grep -q 'sandbox not found' "$f.err" 2>/dev/null; then
      [ "$mine" = 0 ] && r=absent || r=ambiguous:cli-not-found-but-sandbox-cr-present
    else r=ambiguous:sandbox-get-failed-rc=$rc; fi
  fi
  echo "discovery=${r%%:*} reason=$([ "${r#*:}" != "$r" ] && echo "${r#*:}" || echo none) cli_rc=$rc cr_matching=$mine" >"$E/obs/cleanup-discovery.txt"
  echo "$r"
}

# ---------------------------------------------------------------- creation argv (Stage B b1 shape, no provider, no model)
build_create() {
  CREATE_OPTS=(--from "$COUNTER_IMG" --detach --tty --restart-policy never --no-auto-providers --label "exp008.run=$RUN" --label "exp008.stage=d1")
  LAUNCH_ARGV=("$COUNTER_CMD1" "$COUNTER_CMD2")
  local x; for x in "${CREATE_OPTS[@]}" "${LAUNCH_ARGV[@]}"; do [ "$(nbytes "$x")" -le "$ARG_ELEM_MAX" ] || return 1; done
}

# ---------------------------------------------------------------- Kata runtime early-stop gate (kata-compat.md 5)
# kata_runtime_check: the ONE workload pod already identified for this run (name + UID recorded from the boundary-pair
# label query) still carries THIS sandbox's id and the workload role, and its spec.runtimeClassName is exactly `kata`.
# Records only the runtime class and non-secret identity (pod UID, sandbox id, role). Prints the reason on failure.
kata_runtime_check() {
  local w r uid pair role rc
  w=$(WPOD); nz "$w" || { echo "no workload pod recorded"; return 1; }
  r=$(K -n "$GW_NS" get pod "$w" -o jsonpath='{.metadata.uid}|{.metadata.labels.openshell\.ai/boundary-pair}|{.metadata.labels.openshell\.ai/boundary-role}|{.spec.runtimeClassName}' 2>/dev/null) || { echo "workload pod unreadable"; return 1; }
  [ "$(grep -c . <<<"$r")" = 1 ] || { echo "workload pod read is not a single record"; return 1; }
  IFS='|' read -r uid pair role rc <<<"$r"
  [ "$uid" = "$(cat "$E/wuid" 2>/dev/null)" ] && [ "$pair" = "$(cat "$E/sbx_id" 2>/dev/null)" ] && [ "$role" = workload ] || { echo "workload pod identity changed or ambiguous (uid/boundary-pair/role)"; return 1; }
  { echo "runtimeClassName=${rc:-<unset>}"; echo "workload_pod_uid=$uid"; echo "sandbox_id=$pair"; echo "boundary_role=$role"; } >"$E/obs/kata-runtime.txt"
  nz "$rc" || { echo "workload pod has no runtimeClassName (runc): Kata not selected"; return 1; }
  [ "$rc" = kata ] || { echo "workload pod runtimeClassName is '$rc', not 'kata'"; return 1; }
  echo ok
}
# pty_size_ok <ptysize output>: exactly one "<rows> <cols>" line with positive integers
pty_size_ok() { [ "$(grep -c . "$1")" = 1 ] && grep -qxE '[1-9][0-9]{0,3} [1-9][0-9]{0,3}' "$1"; }
kata_gate_passed() { dry || grep -qx 'verdict=pass' "$E/obs/kata-gate.txt" 2>/dev/null; }

# ---------------------------------------------------------------- identity and progress
# ident_capture <label>: counter pid / start / nonce, /proc start time, workload pod UID, GetSandbox started time.
ident_capture() {
  local l=$1 f uid st; f=$E/obs/$l-ident.txt
  : >"$f"
  if dry; then KXW ident >/dev/null; K -n "$GW_NS" get pod "$(WPOD)" -o jsonpath='{.metadata.uid}' >/dev/null; sbx_json "$E/obs/$l-sbx.json"; echo "ident=dry-run-not-captured" >"$f"; return 0; fi
  KXW ident >"$f.raw" 2>"$f.err" || return 1
  uid=$(K -n "$GW_NS" get pod "$(WPOD)" -o jsonpath='{.metadata.uid}') || return 1
  sbx_json "$E/obs/$l-sbx.json" || return 1
  st=$(jq -r '.main_process_started_at_ms // empty' "$E/obs/$l-sbx.json")
  { grep -E '^(pid|start|nonce|procstart)=' "$f.raw"; echo "pod_uid=$uid"; echo "main_process_started_at_ms=$st"; } >"$f"
  [ "$st" != 0 ] && [ "$(grep -c -E '^(pid|start|nonce|procstart|pod_uid|main_process_started_at_ms)=.+$' "$f")" = 6 ]
}
# ident_measure <label> -> same | changed | unmeasured. Like ident_gate, but an identity that cannot be captured is reported as unmeasured
# (never as a change) and nothing is noted: the caller classifies and stops (D-T1; RUN 1202-1636 FIND-C).
ident_measure() {
  dry && { ident_capture "$1"; echo same; return; }
  ident_capture "$1" || { echo unmeasured; return; }
  ident_cmp "$E/obs/base-ident.txt" "$E/obs/$1-ident.txt"
}
# ident_cmp <a> <b> -> same | changed (any primary-identity element differs or is missing)
ident_cmp() {
  [ -s "$1" ] && [ -s "$2" ] && [ "$(grep -c '=.' "$1")" = 6 ] && cmp -s <(sort "$1") <(sort "$2") && echo same || echo changed
}
# resume_argv_check <session.json> <sandbox> <baseline-ms>: the registered resume is, at EXACTLY
#   .workspaces[0].tabs[0].panes["<n>"].agent_resume  (panes is an object keyed by pane number; schema 3, Herdr 0.9.4 and 0.9.5)
#   = {"source":"herdrnetes-openshell","agent":"openshell","argv":["hn-attach","<S>","<main_process_started_at_ms>"]}
# (3-element argv: the baseline is carried so a restored wrapper detects a replaced main process statelessly).
# prints: ok | absent | malformed | other-argv | bad-source | bad-agent | baseline-differs:<seen> (an IDENTITY signal, not a harness error)
#         | path-differs (found only by the generic diagnostic search, not at the exact path: recorded, never ok)
resume_argv_check() {
  local f=$1 sb=$2 ms=$3 n r
  jq -e . "$f" >/dev/null 2>&1 || { echo malformed; return 0; }
  r=$(jq -c --arg s "$sb" '[(.workspaces[0].tabs[0].panes // {}) | objects | to_entries[] | .value.agent_resume? | select(. != null) | select((.argv // [])[1] == $s)] | .[0] // empty' "$f" 2>/dev/null)
  if [ -z "$r" ]; then
    n=$(jq '[(.workspaces[0].tabs[0].panes // {}) | objects | to_entries[] | .value | select(has("agent_resume"))] | length' "$f" 2>/dev/null)
    [ "${n:-0}" -ge 1 ] && { echo other-argv; return 0; }
    n=$(jq '[.. | objects | select(has("agent_resume"))] | length' "$f" 2>/dev/null)   # diagnostic only
    [ "${n:-0}" -ge 1 ] && echo path-differs || echo absent; return 0
  fi
  [ "$(jq -r '.source // empty' <<<"$r")" = herdrnetes-openshell ] || { echo bad-source; return 0; }
  [ "$(jq -r '.agent // empty' <<<"$r")" = openshell ] || { echo bad-agent; return 0; }
  [ "$(jq -c '.argv | length' <<<"$r")" = 3 ] && [ "$(jq -r '.argv[0]' <<<"$r")" = hn-attach ] || { echo malformed; return 0; }
  [ "$(jq -r '.argv[2]' <<<"$r")" = "$ms" ] && echo ok || echo "baseline-differs:$(jq -r '.argv[2]' <<<"$r")"
}
# hn-attach exit codes (final): 0 detach (released), 10 terminal sandbox (released), 11 identity changed (released, NEW MAIN PROCESS, no
# reconnect), 12 transport retries exhausted (released), 13 gateway auth failure (released if registered), 2 usage/validation, 3 baseline
# unavailable, 130 SIGINT (RELEASES), 129/143 SIGHUP/SIGTERM (NOT released: the saved Herdr resume survives).
# hn_exit_class <rc> -> detach|terminal|identity_changed|transport|auth_failed|usage|baseline|signal:<N>|running|unknown
hn_exit_class() {
  case $1 in
  0) echo detach ;; 10) echo terminal ;; 11) echo identity_changed ;; 12) echo transport ;; 13) echo auth_failed ;; 2) echo usage ;; 3) echo baseline ;;
  running) echo running ;;
  *) if [[ $1 =~ ^[0-9]+$ ]] && [ "$1" -gt 128 ] && [ "$1" -le 159 ]; then echo "signal:$(($1 - 128))"; else echo unknown; fi ;;
  esac
}
# hn_log_facts <hn-attach.log> <sandbox> [<since-ms>]: facts about the RESTORED INSTANCE = the first `event=start` whose ts >= since.
# Every line ends `pid=<n> ts=<epoch-ms>`; pid separates instances that share the log. Fields as emitted:
#   `hn-attach: event=<ev> sandbox=<S> k=v ... pid=<n> ts=<ms>`; events start baseline baseline_retry guard register connect exit classify retry release signal done
# prints: starts=N (all starts since) pid=<restored pid|none> connects=N last_rc=<rc|running> expected=<ms|none> start_ts=<ms|none>
#         first_connect_ts=<ms|none> baseline_retries=N guard_uncertain=N last_dur_s=<n|none> sigign=<hex|none> warn_signals_ignored=N
#         (`start ... sigign=<hex>` and `event=warn reason=signals_ignored` are RECORDED observations, never a stop)
hn_log_facts() {
  awk -v sb="$2" -v since="${3:-0}" '
    function kv(k,   m) { if (match($0, " " k "=[^ ]*")) { m = substr($0, RSTART + length(k) + 2, RLENGTH - length(k) - 2); gsub(/"/, "", m); return m } return "" }
    index($0, "sandbox=" sb " ") == 0 { next }
    { ev = kv("event"); if (ev == "") { match($0, /event=[a-z_]*/); ev = substr($0, RSTART + 6, RLENGTH - 6) }
      pid = kv("pid"); ts = kv("ts") + 0 }
    ev == "start" && ts >= since { starts++; if (rp == "") { rp = pid; st = ts } }
    pid == rp && rp != "" {
      if (ev == "connect") { co++; if (fc == "") fc = ts }
      if (ev == "done") rc = kv("rc")
      if (ev == "baseline") ex = kv("expected")
      if (ev == "baseline_retry") br++
      if (ev == "guard" && kv("result") == "uncertain") gu++
      if (ev == "exit") dur = kv("dur_s")
      if (ev == "warn" && kv("reason") == "signals_ignored") wi++
    }
    ev == "start" && pid == rp && rp != "" && sg == "" { sg = kv("sigign") }
    END { printf "starts=%d pid=%s connects=%d last_rc=%s expected=%s start_ts=%s first_connect_ts=%s baseline_retries=%d guard_uncertain=%d last_dur_s=%s sigign=%s warn_signals_ignored=%d\n", starts, (rp == "" ? "none" : rp), co, (rc == "" ? "running" : rc), (ex == "" ? "none" : ex), (st == "" ? "none" : st), (fc == "" ? "none" : fc), br, gu, (dur == "" ? "none" : dur), (sg == "" ? "none" : sg), wi + 0 }' "$1" 2>/dev/null
}
# hn_connected <hn-attach.log> <sandbox> <pane>: yes if the LATEST hn-attach instance started in <pane> (start ... pane=<pane>) has logged
# `event=connect` with its own pid and has not since logged `exit`/`done` (separates instances; fixes the shared-log caveat)
hn_connected() {
  awk -v sb="$2" -v pane="$3" '
    index($0, "sandbox=" sb " ") == 0 { next }
    / event=start / && index($0, " pane=" pane " ") { match($0, / pid=[0-9]+/); pid = substr($0, RSTART + 5, RLENGTH - 5); c = 0; next }
    pid == "" { next }
    index($0, " pid=" pid " ts=") == 0 { next }
    / event=connect / { c = 1 }
    / event=exit / || / event=done / { c = 0 }
    END { print (c == 1 ? "yes" : "no") }' "$1" 2>/dev/null
}
# hn_connected_pids <hn-attach.log> <sandbox>: one line "<pid> <pane>" per hn-attach instance (separated by pid) that has logged
# `event=connect` and no later exit/done. A retained attachment from an earlier event shows up here (RUN 1202-1636 FIND-B: the restored
# A'-T4a instance was still connected when D-T1 attached). The log is per Herdr pod (tmpfs): attachments from outside it are not seen.
hn_connected_pids() {
  awk -v sb="$2" '
    index($0, "sandbox=" sb " ") == 0 { next }
    { if (!match($0, / pid=[0-9]+ ts=/)) next; pid = substr($0, RSTART + 5, RLENGTH - 9) }
    / event=start / { pn[pid] = "unknown"; if (match($0, / pane=[^ ]+/)) pn[pid] = substr($0, RSTART + 6, RLENGTH - 6); c[pid] = 0; next }
    / event=connect / { c[pid] = 1 }
    / event=exit / || / event=done / { c[pid] = 0 }
    END { for (p in c) if (c[p] == 1) print p, (p in pn ? pn[p] : "unknown") }' "$1" 2>/dev/null | sort -n
}
# hn_instances_since <hn-attach.log> <sandbox> <since-ms>: one line per instance whose `start` ts >= since, in start order:
#   "<pid> expected=<baseline|none> connected=<0|1> pane=<pane>"
# expected=none is the harness-typed form (`hn-attach <S>`); a baseline value is the registered-resume form (`hn-attach <S> <ms>`) that
# Herdr types by itself on restore. Used to attribute (or refuse to attribute) a restore to a manual action (RUN 1202-1636 FIND-A).
hn_instances_since() {
  awk -v sb="$2" -v since="$3" '
    index($0, "sandbox=" sb " ") == 0 { next }
    { if (!match($0, / pid=[0-9]+ ts=[0-9]+/)) next; split(substr($0, RSTART + 1, RLENGTH - 1), kv, /[ =]/); pid = kv[2]; ts = kv[4] + 0 }
    / event=start / { if (ts >= since + 0) { inst[pid] = 1; ord[++no] = pid; ex[pid] = "unknown"; c[pid] = 0; pn[pid] = "unknown"
        if (match($0, / pane=[^ ]+/)) pn[pid] = substr($0, RSTART + 6, RLENGTH - 6) }; next }
    !(pid in inst) { next }
    / event=baseline / { if (match($0, / expected=[^ ]+/)) { v = substr($0, RSTART + 10, RLENGTH - 10); gsub(/"/, "", v); ex[pid] = v } }
    / event=connect / { c[pid] = 1 }
    / event=exit / || / event=done / { c[pid] = 0 }
    END { for (i = 1; i <= no; i++) { p = ord[i]; printf "%s expected=%s connected=%d pane=%s\n", p, ex[p], c[p], pn[p] } }' "$1" 2>/dev/null
}
# ticks_in_window <counter.log> <t0_ms> <t1_ms> <skew_ms>: counts COUNT rows strictly inside the window and checks that
# n is strictly consecutive. Prints "ticks=N consecutive=yes|no". skew = workload clock - harness clock.
ticks_in_window() {
  awk -v t0="$2" -v t1="$3" -v sk="$4" '
    $3 == "COUNT" || $2 ~ /^[0-9]{4}-/ {
      for (i = 1; i <= NF; i++) if ($i ~ /^COUNT$/) { split($(i + 1), kv, "="); n = kv[2] }
      t = $1 * 1000 - sk
      if (t > t0 && t < t1) { c++; if (prev != "" && n != prev + 1) gap = 1; prev = n }
    }
    END { printf "ticks=%d consecutive=%s\n", c + 0, (gap ? "no" : "yes") }' "$1"
}

# ---------------------------------------------------------------- classification (never relabel manual success)
# classify <identity: same|changed|terminal> <reattach: auto|manual|none> -> label
classify() {
  dry && { echo "DRY-RUN (not measured)"; return 0; }
  # identity first: only independent process-identity evidence makes an event Lost; an identity that could not be captured is its own class
  case $1 in changed | terminal) echo "Lost"; return ;; unmeasured) echo "Identity not measured"; return ;; same) ;; *) echo "UNCLASSIFIED"; return 1 ;; esac
  # delivery (D-T1/D-T3 probes; RUN 1202-1636 FIND-C): a probe that did not reach the counter is a delivery failure, never an identity change
  case ${3:-ok} in
  ok) ;;
  not-sent | not-delivered) echo "Probe not delivered (identity unchanged)"; return ;;
  pane-unverified) echo "Probe delivered, pane verification failed (identity unchanged)"; return ;;
  reply-invalid) echo "Probe delivered, reply invalid (identity unchanged)"; return ;;   # D2 only (strict probe4 reply)
  unmeasured) echo "Delivery not measured (identity unchanged)"; return ;;
  *) echo "UNCLASSIFIED"; return 1 ;;
  esac
  case $2 in auto) echo "Fully restored" ;; manual | none) echo "Recoverable with manual action" ;; na) echo "Not a restore event (identity unchanged)" ;;
  # manual-mode control whose manual action was attempted but not confirmed delivered, or whose restore cannot be attributed to it (FIND-A)
  manual-undelivered) echo "Inconclusive control (manual action not delivered)" ;;
  manual-unattributed) echo "Inconclusive control (no restore attributable to the manual action)" ;;
  *) echo "UNCLASSIFIED"; return 1 ;; esac
}
# record_event <event> <identity> <reattach> <schema> <note> [delivery]: schema and reattach are recorded separately
record_event() {
  local lab; lab=$(classify "$2" "$3" "${6:-ok}") || fail "cannot classify $1 ($2/$3/${6:-ok})"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "${4:-not-recorded}" "$lab" "${5:-}" >>"$E/events.tsv"
  log "EVENT $1 identity=$2 reattach=$3 schema=${4:-not-recorded} class=$lab"
}
# gate <event> <identity> <reattach> <lease: acquired|not-acquired|na> [ticks: ok|no|na]: PASS/FAIL/RECORDED per the owner's definition
gate() {
  dry && { echo "DRY-RUN"; return 0; }
  case $1 in
  D-T4b) [ "$2" = same ] && echo PASS || echo FAIL ;;                   # identity only; reattach, schema recorded
  D-T6 | D-T5b) [ "$2" = same ] && [ "${5:-na}" = ok ] && echo PASS || echo FAIL ;;   # identity + counter progress; reattach and schema recorded only
  D-T5a) [ "$2" = same ] && [ "${5:-na}" = ok ] && [ "$3" = auto ] && echo PASS || echo FAIL ;;   # clean control: identity + >=2 ticks + automatic reattach
  D-T4a) [ "$2" = same ] && [ "$3" = auto ] && [ "${4:-}" = acquired ] && echo PASS || echo FAIL ;;
  A-prime-*) [ "$3" = manual ] && echo CONTROL || echo CONTROL-INCONCLUSIVE ;;   # only a positively attributed manual restore is a CONTROL
  *) [ "$2" = same ] && echo PASS || echo FAIL ;;
  esac
}
universal_claim() {
  dry && { echo "not-claimed (dry-run: nothing was measured)"; return; } # "not-claimed" if any recorded event needed a manual action or had no reattach; else claimable only with >=1 event
  [ -s "$E/events.tsv" ] || { echo "no-events"; return; }
  if awk -F'\t' '$3 != "na" && ($3 != "auto" || $2 != "same") {bad = 1} END {exit !bad}' "$E/events.tsv"; then
    echo "not-claimed (manual, absent or failed restores: $(awk -F'\t' '$3 != "na" && ($3 != "auto" || $2 != "same") {printf "%s; ", $1}' "$E/events.tsv"))"
  else echo "claimed-for-recorded-events-only (this is not a universal result)"; fi
}

# not_run <event> <reason>: an event that was deliberately not executed is recorded as NOT RUN with its reason (never PASS)
not_run() {
  printf '%s\tnot-run\tna\tnot-recorded\tNOT RUN\t%s\n' "$1" "$2" >>"$E/events.tsv"; echo "$1 NOT-RUN" >>"$E/obs/gates.txt"; log "EVENT $1 NOT RUN: $2"
}

# ---------------------------------------------------------------- panes, input readiness, input accounting
H() { KH "$@"; }
cap_pane() { # cap_pane <pane> <tag> -> $L/cap/<tag>.txt (recent-unwrapped: soft wraps joined)
  KH pane read "$1" --source recent-unwrapped --lines 300 >"$L/cap/$2.txt" 2>&1 || true
}
# pane_lease <pane> <tag> -> ready | readonly | uncertain | contested; the basis is written to $L/cap/<tag>.lease.
# ready requires an `event=connect` by THIS pane's hn-attach instance (hn_connected: matched through `start ... pane=<pane>` and its pid, with
# no later exit/done by that pid) AND one of:
#   marker                 `openshell: input enabled` is the latest lease marker in the capture (explicit proof of ownership), or
#   uncontested-no-marker  no marker at all (an uncontested attach prints none) AND this pane's instance is the ONLY connected hn-attach
#                          instance in the Herdr pod's log.
# No marker while ANOTHER instance is still connected cannot establish input ownership: `contested` (RUN 1202-1636 D-T1: the restored A'
# attachment was still connected, D-T1's pane showed no marker, was declared ready, and its probe never reached the counter). Callers send
# nothing on contested, exactly as on uncertain. A connected instance alone is never proof of an exclusive lease.
pane_lease() {
  local st b=marker hl n
  cap_pane "$1" "$2"; st=$(lease_state "$L/cap/$2.txt")
  if [ "$st" = ready ] && ! dry; then
    hl=$(KXH hnlog 2>/dev/null)
    if [ "$(hn_connected /dev/stdin "$SBX" "$1" <<<"$hl")" != yes ]; then st=uncertain b=not-connected
    elif [[ $(tr -d ' \t\r\n' <"$L/cap/$2.txt") != *"$LEASE_OK_MARKER"* ]]; then
      n=$(hn_connected_pids /dev/stdin "$SBX" <<<"$hl" | grep -c .)
      if [ "$n" = 1 ]; then b=uncontested-no-marker; else st=contested b="no-marker-with-$n-connected-instances"; fi
    fi
  elif [ "$st" != ready ]; then b=$st
  fi
  echo "$b" >"$L/cap/$2.lease" 2>/dev/null
  echo "$st"
}
# type_when_ready <pane> <word> [cap-tag]: the line `mark <word>` is typed ONLY when the pane is input-ready; otherwise it is recorded as
# withheld (never sent). Returns 0 sent, 1 withheld, 2 send failed. Delivery is judged separately, from the agent side, and is BOUND to
# this attempt by TW_MIN_N, computed from the counter read immediately before the send:
#   after_n      the highest counter n in that read (COUNT or ACK rows)
#   prior_ack_n  the highest n of an `ACK <word>` row already in that read (0 when none)
#   min_n        max(after_n, prior_ack_n + 1); only an `ACK <word>` with n >= min_n is this attempt's delivery
# Why both terms (pinned counter, experiments/exp-006/exec-image/counter.sh): each loop does n=n+1, logs `COUNT n`, then waits <= 1 s for
# input; a `mark <w>` line read in that wait is ACKed with the SAME n, and the loop then logs COUNT n+1 at once. So a genuine new ACK can
# carry n == after_n (input read in the window after the last COUNT the pre-send read saw), and `>` would reject it; but a stale same-word
# ACK can also carry n == after_n (logged just before the read, before COUNT n+1). A word's ACK rows are unique and strictly increasing in
# n, so excluding every same-word ACK already present (prior_ack_n + 1) removes the stale case without rejecting the genuine one.
# All three are empty when the counter log could not be read (delivery is then unmeasured, never assumed). Recorded in inputs.tsv.
TW_AFTER_N= TW_PRIOR_ACK_N= TW_MIN_N=
type_when_ready() {
  local st; st=$(pane_lease "$1" "${3:-tw-$2}"); dry && st=ready
  TW_AFTER_N= TW_PRIOR_ACK_N= TW_MIN_N=
  if [ "$st" = ready ]; then
    fetch_acks; TW_AFTER_N=$(counter_last_n)
    if [ -n "$TW_AFTER_N" ]; then
      TW_PRIOR_ACK_N=$(awk -v w="$2" '{ i = index($0, "ACK " w " pid="); if (!i) next; s = substr($0, i); if (match(s, / n=[0-9]+$/)) { v = substr(s, RSTART + 3) + 0; if (v > m) m = v } } END { printf "%.0f\n", m + 0 }' "$E/agent-acks.txt")
      [[ $TW_PRIOR_ACK_N =~ ^[0-9]+$ ]] && TW_MIN_N=$(( TW_AFTER_N > TW_PRIOR_ACK_N + 1 ? TW_AFTER_N : TW_PRIOR_ACK_N + 1 )) || TW_AFTER_N= TW_PRIOR_ACK_N=   # no silent weakening
    fi
    lease_note_key "$E/keys.log" input-ready "mark $2+Enter"
    local b="after_n=$TW_AFTER_N prior_ack_n=$TW_PRIOR_ACK_N min_n=$TW_MIN_N"
    if KH pane send-text "$1" "mark $2" && KH pane send-keys "$1" Enter; then echo "$(ems) $1 $2 sent $b" >>"$E/inputs.tsv"; return 0; fi
    echo "$(ems) $1 $2 send-failed $b" >>"$E/inputs.tsv"; return 2
  fi
  echo "$(ems) $1 $2 withheld lease=$st" >>"$E/inputs.tsv"; return 1
}
# type_readonly_probe <pane> <word>: T7a ONLY. Types a token into a pane that is expected to be read-only. Recorded as a
# probe; it must never be delivered (a delivered probe is an input-ownership FAIL), and is never counted as delivered input.
type_readonly_probe() {
  lease_note_key "$E/keys.log" read-only "mark $2+Enter"
  KH pane send-text "$1" "mark $2" && KH pane send-keys "$1" Enter && echo "$(ems) $1 $2 probe-readonly" >>"$E/inputs.tsv"
}
# probe_noop <pane>: one recorded no-op key while NOT ready. Counted as discarded input, never as delivered.
probe_noop() { lease_note_key "$E/keys.log" read-only Escape; KH pane send-keys "$1" Escape && echo "$(ems) $1 noop discarded" >>"$E/inputs.tsv"; }
# wait_ready <pane> <tag> <t_attach_ms> [timeout-s]: elapsed attach->ready recorded with the lease basis; no-op probe on each read-only poll;
# nothing is sent while uncertain or contested
wait_ready() {
  local p=$1 tag=$2 t0=$3 to=${4:-300} st t1 end poll=0
  end=$(( $(ems) + to * 1000 ))
  while :; do
    st=$(pane_lease "$p" "$tag-w$poll"); poll=$((poll + 1))
    if dry; then echo "attach_to_ready_ms=dry-run-not-measured lease_source=$LEASE_SRC" >"$E/obs/$tag-ready.txt"; return 0; fi
    case $st in
    ready) t1=$(ems); echo "attach_to_ready_ms=$((t1 - t0)) polls=$poll lease_basis=$(cat "$L/cap/$tag-w$((poll - 1)).lease" 2>/dev/null) lease_source=$LEASE_SRC" >"$E/obs/$tag-ready.txt"; return 0 ;;
    readonly) probe_noop "$p" ;;
    esac
    [ "$(ems)" -lt "$end" ] || { echo "attach_to_ready_ms=timeout after=${to}s last=$st basis=$(cat "$L/cap/$tag-w$((poll - 1)).lease" 2>/dev/null) polls=$poll" >"$E/obs/$tag-ready.txt"; return 1; }
    sleep "${POLL_S:-3}"
  done
}
# counter_last_n: the highest counter n (COUNT or ACK rows) in the last fetch_acks. EMPTY (the delivery binding is then unmeasured)
# unless that fetch exited 0 AND served at least one n row: a running counter always has COUNT rows, so an empty or failed read is never
# taken as n=0 (which would let any earlier same-word ACK count as delivered).
counter_last_n() {
  [ "$(cat "$E/agent-acks.rc" 2>/dev/null)" = 0 ] && [ -e "$E/agent-acks.txt" ] || return 0
  awk '{ if (match($0, / n=[0-9]+/)) { v = substr($0, RSTART + 3, RLENGTH - 3) + 0; if (v > m) m = v } } END { if (m > 0) printf "%.0f\n", m }' "$E/agent-acks.txt"
}
# agent_ack_line <word> [min_n] [upper]: the LAST `ACK <word> pid=... n=<n>` in the counter log, from "ACK" on; with min_n, only rows whose
# n >= min_n (bound to one attempt; type_when_ready) and, with upper, n < upper (input_account: below the next same-word send)
agent_ack_line() {
  awk -v w="$1" -v an="${2:-}" -v ub="${3:-}" '{ i = index($0, "ACK " w " pid="); if (!i) next; s = substr($0, i)
      if (an != "") { if (!match(s, / n=[0-9]+$/)) next; v = substr(s, RSTART + 3) + 0; if (v < an + 0) next; if (ub != "" && v >= ub + 0) next }
      l = s } END { if (l != "") print l }' "$E/agent-acks.txt" 2>/dev/null
}
# input_account: sent / withheld / noop-discarded counts and DELIVERED (agent-side ACK for a sent word). Delivered only when the counter log
# shows the ACK BOUND to that send: the same rule as verify_ack, `ACK <word>` with n >= min_n (type_when_ready). A send recorded with an
# empty min_n is `unbound` (not delivered). Rows written before min_n existed fall back to after_n; rows from older runs with neither
# field keep the legacy word match.
input_account() {
  dry && { echo "dry-run: input accounting not measured"; return 0; }
  local out=$E/obs/input-account.txt w an up s=0 wh=0 nd=0 dl=0 snd=0 rp=0 rpd=0 ub=0 sf=0 _t _p
  : >"$out"
  [ -r "$E/inputs.tsv" ] || { echo "sent=0 withheld=0 noop_discarded=0 delivered=0 sent_not_delivered=0 readonly_probes=0 readonly_probes_delivered=0 unbound=0 send_failed=0" >"$out"; cat "$out"; return; }
  rp=$(awk '$4 == "probe-readonly"' "$E/inputs.tsv" | wc -l); rpd=0
  if [ -r "$E/agent-acks.txt" ]; then for w in $(awk '$4 == "probe-readonly" {print $3}' "$E/inputs.tsv"); do grep -q -F -e "ACK $w " "$E/agent-acks.txt" && rpd=$((rpd + 1)); done; fi
  s=$(awk '$4 == "sent"' "$E/inputs.tsv" | wc -l); wh=$(awk '$4 == "withheld"' "$E/inputs.tsv" | wc -l); nd=$(awk '$3 == "noop"' "$E/inputs.tsv" | wc -l)
  sf=$(awk '$4 == "send-failed"' "$E/inputs.tsv" | wc -l)
  while read -r _t _p w an up; do
    case $an in
    min_n=[0-9]*) [ -n "$(agent_ack_line "$w" "${an#min_n=}" "${up#upper=}")" ] && dl=$((dl + 1)) || snd=$((snd + 1)) ;;
    after_n=[0-9]*) [ -n "$(agent_ack_line "$w" "${an#after_n=}")" ] && dl=$((dl + 1)) || snd=$((snd + 1)) ;;
    min_n=* | after_n=*) ub=$((ub + 1)); snd=$((snd + 1)) ;;
    *) grep -q -F -e "ACK $w " "$E/agent-acks.txt" 2>/dev/null && dl=$((dl + 1)) || snd=$((snd + 1)) ;;
    esac
  # each bound send's window ends at the next send of the same word (its min_n): a LATER same-word ACK never credits an EARLIER send
  done < <(awk '$4 == "sent" { b = ($5 == "" ? "legacy" : $5); for (i = 5; i <= NF; i++) if ($i ~ /^min_n=/) b = $i; r[++k] = $1 " " $2 " " $3 " " b; wd[k] = $3; mn[k] = b }
    END { for (j = k; j >= 1; j--) { u = (wd[j] in nx) ? nx[wd[j]] : ""; print r[j], "upper=" u; if (mn[j] ~ /^min_n=[0-9]+$/) nx[wd[j]] = substr(mn[j], 7) } }' "$E/inputs.tsv")
  echo "sent=$s withheld=$wh noop_discarded=$nd delivered=$dl sent_not_delivered=$snd readonly_probes=$rp readonly_probes_delivered=$rpd unbound=$ub send_failed=$sf (delivered = ACK present in the counter log, bound to the attempt by min_n)" >"$out"; cat "$out"
}
fetch_acks() { KXW log >"$E/agent-acks.txt" 2>"$E/agent-acks.err"; echo "$?" >"$E/agent-acks.rc"; }

client_start() { # the scripted Herdr client (fixed geometry) so a restore has a terminal area (proposal 1.2); PID recorded for cleanup
  _net_forbid "client_start $*" || return 97
  tx "CLIENT start geometry=100x30 target=$NS/$HPOD"
  dry && return 0
  _kargv stream
  local line; line=$(printf '%q ' "${KARGV[@]}")
  if [ "$D1_MODE" = live ]; then
    setsid sh -c 'sleep "$1" | timeout "$1" script -qefc "$0" /dev/null' "stty cols 100 rows 30; exec $line -n $NS exec -it $HPOD -c $HCTR -- herdr" "${STREAM_MAX_S:-7200}" </dev/null >"$L/client.out" 2>&1 &
  else setsid sh -c 'sleep 600 | eval "$0"' "$line -n $NS exec -i $HPOD -c $HCTR -- herdr" </dev/null >"$L/client.out" 2>&1 &
  fi
  echo $! >"$E/client.pid"
}
KP3() { # KP3 <word>: P3 fallback, `hn-attach` through a kubectl exec stdin pipe into the Herdr pod (P3_SOURCE=exec)
  _net_forbid "KP3 $*" || return 97
  [[ ${1:-} =~ ^[a-z0-9]{3,32}$ ]] || { refuse "KP3 ${1:-} (word)"; return 97; }
  tx "KP3 -n $NS exec -i $HPOD -c $HCTR -- hn-attach $SBX <<< mark $1"
  dry && return 0
  _kargv stream
  { sleep 8; printf 'mark %s\n' "$1"; sleep 8; } | timeout 40 "${KARGV[@]}" -n "$NS" exec -i "$HPOD" -c "$HCTR" -- hn-attach "$SBX" >"$L/p3.out" 2>&1 || true
}

# ---------------------------------------------------------------- stop rules (D1 adaptation of the proposal's section 6.3)
WALL_MAX=${WALL_MAX:-5400}
stop_rules() { # called between events; no spend rule in D1 (no model)
  local n
  [ ! -s "$E/refused.log" ] || stop "action outside the allowlist was attempted: $(tail -n 1 "$E/refused.log")"
  [ $(( ($(ems) - T_START) / 1000 )) -le "$WALL_MAX" ] || stop "wall clock over ${WALL_MAX}s"
  [ ! -e "$E/obs/identity-changed" ] || stop "identity change recorded: $(cat "$E/obs/identity-changed")"
  [ ! -e "$E/obs/secret-hit" ] || stop "key/JWT/oidc_token found outside the excluded paths: $(cat "$E/obs/secret-hit")"
  [ ! -e "$E/obs/secret-scan-incomplete" ] || stop "T8 secret scan incomplete or ambiguous (isolation unmeasured, not clean): $(cat "$E/obs/secret-scan-incomplete")"
  [ ! -e "$E/obs/policy-changed" ] || stop "sandbox policy hash changed"
  [ ! -e "$E/obs/credential-refusal" ] || stop "credential refusal: $(cat "$E/obs/credential-refusal")"
  n=$(wc -l <"$E/refused.log"); [ "$n" = 0 ] || stop "refusals=$n"
}
note_identity_change() { echo "$1" >"$E/obs/identity-changed"; }
scan_hnlog_for_refusal() { # an authentication or permission refusal in the hn-attach log is a stop condition.
  # NO bare numeric status codes (401/403): every line carries pid=<n> ts=<epoch-ms> and sigign=<hex>, which contain those digits by chance (root cause of a time-dependent false stop).
  grep -q -i -E 'unauthenticated|permissiondenied|permission denied|result=auth_failed|credential (was )?(refused|rejected)' "$1" 2>/dev/null && { echo "hn-attach log shows a credential refusal" >"$E/obs/credential-refusal"; return 0; }
  return 1
}
# secret_scan_verdict <scan-output> [dirs]: prints hit|incomplete|clean (exit 1|2|0). Metadata only; content is never captured.
#   hit         any proc_hit, any file count > 0, or any oidc_token.json (the existing security STOP: obs/secret-hit)
#   incomplete  not a version-2 scan, missing or truncated output (no scan_complete), a missing tool, no PID examined,
#               an unreadable field, a file-scan or find error, a directory missing from the output, or counts that do not
#               agree with the per-process lines. Never reported as clean (STOP: obs/secret-scan-incomplete).
#               Malformed input is incomplete too: a non-integer count, a duplicated count or directory line, a
#               per-process proc_unreadable line that the count does not agree with.
#   A hit outranks incomplete: a genuine match is never hidden by another defect (a file count > 0 is a hit even when
#   grep -r also reported a read error for that directory, since GNU grep exits 2 then).
secret_scan_verdict() {
  awk -v dirs="${2:-$HXS_SCAN_DIRS}" '
    BEGIN {nd = split(dirs, want, " ")}
    $1 ~ /^(scan_version|scan_complete|proc_pids|proc_hits|proc_hit_fields|oidc_token_json)$/ || ($1 == "proc_unreadable" && NF == 2) {if (cnt[$1]++) inc = 1}
    $1 == "scan_version" {v = $2}
    $1 == "scan_error" {inc = 1}
    $1 == "scan_complete" && $2 == 1 {done = 1}
    $1 == "proc_hit" {hit = 1; nhl++; for (i = 2; i <= NF; i++) if ($i ~ /^pid=[0-9]+$/) pids[$i] = 1}
    $1 == "proc_pids" {pp = $2; seen["pp"] = 1}
    $1 == "proc_hits" {ph = $2; seen["ph"] = 1}
    $1 == "proc_hit_fields" {pf = $2; seen["pf"] = 1}
    $1 == "proc_unreadable" && NF == 2 {pu = $2; seen["pu"] = 1}
    $1 == "proc_unreadable" && NF > 2 {nul++}
    $1 == "files_with_key_or_jwt" {if (got[$2]++) inc = 1; if ($3 ~ /^[0-9]+$/) {if ($3 + 0 > 0) hit = 1} else inc = 1; if ($4 != "ok" && $4 != "absent") inc = 1}
    $1 == "oidc_token_json" {seen["oi"] = 1; if ($2 ~ /^[0-9]+$/) {if ($2 + 0 > 0) hit = 1} else inc = 1; if ($3 != "ok") inc = 1}
    END {
      if (v != "2" || !done) inc = 1
      for (k in want) if (!(want[k] in got)) inc = 1
      split("pp ph pf pu oi", req, " "); for (k in req) if (!(req[k] in seen)) inc = 1
      if (pp !~ /^[0-9]+$/ || pp + 0 < 1 || pu !~ /^[0-9]+$/ || pu + 0 != 0 || nul + 0 != pu + 0) inc = 1
      if (ph !~ /^[0-9]+$/ || pf !~ /^[0-9]+$/) inc = 1
      np = 0; for (k in pids) np++
      if (ph + 0 > 0) hit = 1
      if (ph + 0 != np || pf + 0 != nhl) inc = 1
      if (hit) {print "hit"; exit 1}
      if (inc) {print "incomplete"; exit 2}
      print "clean"; exit 0
    }' "$1"
}
policy_hash() { jq -S '.spec.policy // .policy // .sandbox.spec.policy // empty' "$1" 2>/dev/null | sha256sum | cut -d' ' -f1; }

# ---------------------------------------------------------------- inventory and cleanup
inventory() { # inventory <pre|post>: read-only listings, names only
  local d=$E/inv/$1; mkdir -p "$d"
  K get namespaces -o name >"$d/namespaces.txt" 2>&1 || true
  K get sandboxes.agents.x-k8s.io -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}' >"$d/sandbox-crs.txt" 2>&1 || true
  K get pv -o jsonpath='{range .items[*]}{.metadata.name} {.spec.claimRef.namespace}/{.spec.claimRef.name}{"\n"}{end}' >"$d/pvs.txt" 2>&1 || true
  K -n "$GW_NS" get statefulset -o jsonpath='{range .items[*]}{.metadata.name} gen={.metadata.generation}{"\n"}{end}' >"$d/gw-sts.txt" 2>&1 || true
  if [ "${D1_SCOPE:-full}" = net ]; then echo "$NETPF_NOT_USED" >"$d/sandboxes.txt"; echo "$NETPF_NOT_USED" >"$d/gateways.txt"
  else
    O sandbox list --workspace "$WS" >"$d/sandboxes.txt" 2>&1 || true
    O gateway list >"$d/gateways.txt" 2>&1 || true
  fi
  K -n "$GW_NS" get statefulset openshell -o jsonpath='gen={.metadata.generation}{"\n"}' >"$d/gw-generation.txt" 2>&1 || true
}
NETPF_NOT_USED='openshell=not-used(network-preflight-only)'
# A RUN whose `pre` ran under --net-only has no OpenShell lists in inv/pre. The first full-D1 step (herdr) collects them before any
# OpenShell mutation, so the restoration verdict still compares like with like (--net-only can make no OpenShell call in between).
inventory_openshell_backfill() {
  local d=$E/inv/pre
  [ "${D1_SCOPE:-full}" = full ] && grep -q -x -F -e "$NETPF_NOT_USED" "$d/sandboxes.txt" 2>/dev/null || return 0
  O sandbox list --workspace "$WS" >"$d/sandboxes.txt" 2>&1 || true
  O gateway list >"$d/gateways.txt" 2>&1 || true
  echo "$(now) openshell lists collected at herdr (pre ran under --net-only)" >"$d/openshell-backfill.txt"
}
residue_inventory() { # residue by run label / prefix; prints one line per finding; empty output = no residue
  local out=$E/obs/residue.txt; : >"$out"
  dry && { echo "dry-run: residue not measured" >"$out"; return 0; }
  K get namespaces -l "herdrnetes.io/run-id=$RUN" -o name >>"$E/obs/res-ns.txt" 2>&1; sed 's/^/namespace /' "$E/obs/res-ns.txt" >>"$out"; : >"$E/obs/res-ns.txt"
  K get pv -o jsonpath='{range .items[*]}{.metadata.name} {.spec.claimRef.namespace}{"\n"}{end}' 2>/dev/null | awk -v ns="$NS" '$2 == ns {print "pv " $1}' >>"$out"
  K get sandboxes.agents.x-k8s.io -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}' 2>/dev/null | grep -F -e "$SBX" | sed 's/^/sandbox-cr /' >>"$out"
  [ "${D1_SCOPE:-full}" = net ] || O sandbox list --workspace "$WS" 2>/dev/null | grep -F -e "$SBX" | sed 's/^/openshell-sandbox /' >>"$out"
  cat "$out"
}
# cleanup: guarded ordering, safe after a partial failure at ANY point.
#  1 local harness processes (the scripted Herdr client): only the PIDs this run recorded
#  2 sandbox: discovery-gated; delete only when discovery=present (id/name/label guards re-checked inside O)
#  3 wait for the sandbox and its workload pod to be gone (the workload pod lives outside the run namespace)
#  4 run namespace: ownership is decided ONCE (ns_ownership) before any namespace-local delete. PVCs and the namespace are deleted only when
#    sandbox discovery permitted teardown (rc=0) AND the namespace carries this run's label; otherwise BOTH are kept for the owner. PVCs go
#    first, by label (--wait=false: never waits on a pod that mounts them), then the namespace.
#  5 residue inventory, post inventory, restore-check verdict
# ns_ownership: owned | absent | foreign:<label|unlabelled> | unknown:<why>. Only an explicit NotFound is "absent"; any other lookup failure is
# "unknown" and never authorizes a delete. Dry-run cannot read the cluster and reports "owned" so the golden transcript shows the delete forms.
ns_ownership() {
  local lab err=$E/obs/ns-lookup.err
  dry && { echo owned; return 0; }
  if lab=$(K get namespace "$NS" -o jsonpath='{.metadata.labels.herdrnetes\.io/run-id}' 2>"$err"); then
    [ "$lab" = "$RUN" ] && echo owned || echo "foreign:${lab:-unlabelled}"
  elif grep -q -E '\(NotFound\)' "$err" 2>/dev/null; then echo absent
  else echo unknown:namespace-lookup-failed; fi
}
cleanup_all() {
  local disc own rc=0
  if [ -s "$E/client.pid" ]; then
    local p; p=$(cat "$E/client.pid")
    if [[ $p =~ ^[0-9]+$ ]] && ! dry; then kill -0 "$p" 2>/dev/null && kill "$p" 2>/dev/null; else tx "LOCAL kill-recorded-client-pid $p"; fi
  fi
  disc=$(sbx_discover); log "cleanup: sandbox discovery: $disc"
  case $disc in
  present) O sandbox delete --workspace "$WS" "$SBX" >"$E/obs/cleanup-delete.out" 2>&1 || { log "cleanup: sandbox delete failed"; rc=1; } ;;
  absent)
    local cs; cs=$(cat "$E/create-state" 2>/dev/null)
    case $cs in
    admitted-unverified | attempted) # create returned 0 but was never read back, or the run died while create was in flight
      log "cleanup: create-state=$cs and $SBX is not found in $WS: owner inspection required (never verified)"
      echo "sandbox $SBX create-state=$cs discovery=absent (never verified; check every workspace)" >>"$E/obs/residue-owner.txt"; rc=1 ;;
    failed-rc=*) log "cleanup: sandbox absent after a create that returned an error ($cs); nothing to delete" ;;
    *) log "cleanup: sandbox absent (nothing to delete)" ;;
    esac ;;
  *) log "cleanup: sandbox NOT deleted ($disc): owner inspection required"; echo "sandbox $SBX discovery=$disc" >>"$E/obs/residue-owner.txt"; rc=1 ;;
  esac
  if [ "$rc" = 0 ] && ! dry; then
    local i=0; while [ "$i" -lt 30 ]; do [ "$(sbx_discover)" = absent ] && break; i=$((i + 1)); sleep "${POLL_S:-4}"; done
    if [ "$(sbx_discover)" = absent ]; then [ "$disc" != present ] || echo deleted >"$E/create-state"   # final check on every rc=0 path
    else log "cleanup: sandbox present or not confirmed absent after wait"; rc=1; fi
  fi
  # run namespace: only when this run applied it (done-apply is written BEFORE the apply, so a partial apply is covered)
  if [ -e "$E/done-apply" ]; then
    own=$(ns_ownership); log "cleanup: run namespace ownership: $own"
    case $own in
    owned)
      # p3 exists only after create (t7a); --net-only cleanup reaches this point only when no full-D1 step ever ran
      if [ "${D1_SCOPE:-full}" != net ] && K -n "$NS" get pod p3 -o name >/dev/null 2>&1; then KW -n "$NS" delete pod p3 --wait=true --timeout=60s >/dev/null 2>&1 || log "cleanup: p3 pod delete failed"; fi
      K -n "$NS" get pod netcheck -o name >/dev/null 2>&1 && { KW -n "$NS" delete pod netcheck --wait=true --timeout=60s >/dev/null 2>&1 || log "cleanup: netcheck pod delete failed"; }
      if [ "$rc" = 0 ]; then
        # nonblocking: the PVCs are marked for deletion and finish when the namespace deletion removes the pod that mounts them; the bounded
        # namespace wait and residue_inventory (pv lines claimed by $NS) below decide whether anything is still outstanding
        KW -n "$NS" delete pvc -l "herdrnetes.io/run-id=$RUN" --wait=false >/dev/null 2>&1 || log "cleanup: pvc delete by label failed or refused"
        KW delete namespace "$NS" --wait=false >/dev/null 2>&1 || { log "cleanup: namespace delete failed or refused"; rc=1; }
      else log "cleanup: namespace and PVCs kept because the sandbox is not confirmed gone (its workload pod is outside the namespace)"; fi ;;
    absent) log "cleanup: run namespace not present (apply never created it, or an earlier cleanup removed it)" ;;
    *)
      log "cleanup: namespace, PVCs and pods kept: run namespace ownership is $own (owner inspection required)"
      echo "namespace $NS ownership=$own (namespace, PVCs and pods kept)" >>"$E/obs/residue-owner.txt"; rc=1 ;;
    esac
  fi
  if ! dry && [ "$rc" = 0 ]; then
    local i=0; while [ "$i" -lt 45 ] && [ -n "$(K get namespace "$NS" -o name 2>/dev/null)" ]; do i=$((i + 1)); sleep "${POLL_S:-4}"; done
  fi
  residue_inventory >/dev/null
  inventory post
  return "$rc"
}
# restoration verdict: reuses Stage C restore-check.sh (generation + verdict). D1 creates no provider or profile, so
# those two inputs are "removed" only when this run left no residue (pre/post lists are compared separately above).
restoration_verdict() {
  local rc=$X008/stage-c/restore-check.sh gen unexpected=$E/inv/unexpected-diffs.txt f same
  : >"$unexpected"; : >"$E/obs/no-scale-ops.txt"
  for f in namespaces sandbox-crs pvs sandboxes gateways gw-sts; do
    cmp -s "$E/inv/pre/$f.txt" "$E/inv/post/$f.txt" || echo "$f" >>"$unexpected"
  done
  if dry; then echo "restoration=DRY-RUN-not-measured" | tee "$E/obs/restoration.txt"; return 0; fi
  gen=$(bash "$rc" generation "$E/inv/pre/gw-generation.txt" "$E/inv/post/gw-generation.txt" "$E/obs/no-scale-ops.txt")
  same=removed; if ! dry && [ -s "$E/obs/residue.txt" ]; then same=UNEXPECTED; fi
  bash "$rc" verdict "$unexpected" "$gen" "$same" "$same" | tee "$E/obs/restoration.txt"
}
