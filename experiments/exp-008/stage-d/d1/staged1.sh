#!/usr/bin/env bash
# EXP-008 Stage D1 harness: the synthetic counter agent behind a real Kubernetes Herdr; NO model, NO spend.
# D0 status: built and tested OFFLINE only. DRY-RUN IS THE DEFAULT AND THE ONLY MODE D0 EXERCISES.
#
#   staged1.sh [--dry-run|--stub-exec|--live] [--net-only] <RUN> <step> [arg]        RUN = MMDD-HHMM
#   --stage d1|d2  (before <RUN>; default d1) d2 = the real-agent overlay ../d2/lib-d2.sh (STAGE-D2-PROPOSAL.md); D1 behaviour unchanged
#   --net-only   network preflight ONLY (pre, apply, net dns, idp, net verify, cleanup, report); with --live it needs the owner record
#                $HX/owner-approval-d1-net-<RUN> (lib.sh netonly_record_check), never owner-approval-d1; every other step exits 2
#
#   steps (run in this order; each mutating step is single-attempt):
#     pre      read-only guards, endpoint check, pre inventory, render manifests (Herdr image H_A)
#     apply    M1  kubectl apply of the rendered Namespace, NetworkPolicy and the run-scoped gateway ConfigMap (non-secret
#              metadata.json + ca.crt validated at `pre` from the owner's $HX/d1-gateway; run namespace only)
#     net dns  bounded network preflight pod (no credential): pod-side IdP DNS answer, gateway 8080, external egress blocked
#     idp      apply the IdP egress policy for IDP_CIDRS (an exact set of public /32s EQUAL to the pod-measured addresses; owner-selected,
#              environment only, this step only; --net-only accepts nothing else) or, full D1 only, the legacy IDP_CIDR (/24../32 covering them)
#     net verify   the same pod again: every approved address reachable on TCP 443 (and the IdP host), the pod-resolved set unchanged,
#              gateway reachable, external egress still blocked
#              OWNER STEP: create the credential Secret in the run namespace
#     herdr    M1b apply the StatefulSet; wait for Herdr; read back and re-check the gateway endpoint; credential-file preflight
#     create   M2  openshell sandbox create (the pinned Stage A/B counter; no provider, no policy, no model), then the Kata
#              early-stop gate: workload pod runtimeClassName == kata, baseline identity, PTY size; any failure STOPs before ctl
#     ctl      A' control: D-T1..D-T4a with MANUAL hn-attach after the restore (class: Recoverable with manual action, or
#              Inconclusive control when the manual action is not delivered/attributable), then a VERIFIED close of the last control
#              pane (ctl_release; a failed release STOPs before t1)
#     t1 t2 t3 t4a       A: attach, pane close, reattach, graceful Herdr pod replacement (restore must be AUTOMATIC)
#     t5a      D-T5a control: digest-only H_B -> H_B2 (clean: identity + >=2 ticks + automatic reattach)
#     t6       D-T6 rollback H_B2 -> H_A (0.9.5 -> 0.9.4): identity + counter progress; reattach and schema recorded
#     t5b      D-T5b upgrade H_A -> H_B (0.9.4 -> 0.9.5): identity + counter progress; reattach and schema recorded
#              (t6 and t5b are recorded NOT RUN unless H_A_APPROVED=1)
#     t7a      single writer, two attachments (gates on input ownership; resize is a separate observation)
#     t7b      two Herdr clients, one pane (recorded; expected shared lease)
#     t4b      forced Herdr pod replacement (gates on identity ONLY)
#     t8       isolation checks (D1 subset; items needing a model or the gateway audit are marked not-applicable)
#     cleanup  guarded cleanup (safe after a failure at any point); post inventory; restoration verdict
#     report   events.tsv, input accounting, universal-claim line
#     all      (dry-run/stub-exec only) every step above in order
#
# MUTATION ALLOWLIST (complete; lib.sh enforces it; every refusal is a stop rule):
#   kubectl, only in the run namespace herdrnetes-exp008d-<RUN> (never herdrnetes-exp):
#     apply -f $E/rendered/*.yaml (Namespace == run ns; Service, StatefulSet, NetworkPolicy in the run ns only)
#     set image statefulset/herdr herdr=<name@sha256:digest>     delete pod herdr-0 --grace-period=30 | 0 --force
#     rollout status statefulset/herdr --timeout=<N>s            delete pvc -l herdrnetes.io/run-id=<RUN> --wait=false
#     delete namespace <run ns> --wait=false  (only with this run's label)
#   herdr (inside herdr-0): pane read|list|send-text|send-keys|close|split, workspace create, status/server status
#   openshell (operator side): sandbox create (exact argv, once), sandbox delete (only the id this run created), get/list
#   kubectl exec: fixed scripts only (lib.sh HXS in herdr-0; WXS in THIS run's workload pod after a label+UID check)
#   NEVER: port-forward, sandbox exec/forward/connect from the harness, provider/policy changes, loopback gateway endpoints
set -uo pipefail
HERE=$(cd "$(dirname "$(realpath "$0")")" && pwd)
D1_MODE=dry-run D1_SCOPE=full D_STAGE=d1
_m=0 _s=0 _g=0
while :; do  # at most one mode option and at most one --net-only, in either order, before <RUN>
  case ${1:-} in
  --dry-run | --stub-exec | --live) [ "$_m" = 0 ] || { echo "only one mode option" >&2; exit 2; }; _m=1; D1_MODE=${1#--}; shift ;;
  --net-only) [ "$_s" = 0 ] || { echo "--net-only given twice" >&2; exit 2; }; _s=1; D1_SCOPE=net; shift ;;
  --stage) [ "$_g" = 0 ] || { echo "--stage given twice" >&2; exit 2; }; _g=1; case ${2:-} in d1 | d2) D_STAGE=$2 ;; *) echo "--stage must be d1 or d2" >&2; exit 2 ;; esac; shift 2 ;;
  *) break ;;
  esac
done
readonly D1_MODE D1_SCOPE D_STAGE; export D1_MODE D1_SCOPE D_STAGE
d2() { [ "$D_STAGE" = d2 ]; }
if d2 && [ "$D1_SCOPE" = net ]; then echo "--stage d2 does not combine with --net-only (D2 runs its network preflight under the D2 approval)" >&2; exit 2; fi
if d2; then D1_RUNDIR=run-d2; export D1_RUNDIR; else unset D1_RUNDIR; fi
[ "$#" -ge 2 ] || { echo "usage: staged1.sh [--dry-run|--stub-exec|--live] [--net-only] [--stage d1|d2] <RUN> <step> [arg]" >&2; exit 2; }
RUN=$1 STEP=$2 ARG=${3:-}
case $STEP in net:*) ARG=${STEP#net:}; STEP=net ;; esac
[[ $ARG =~ ^[A-Za-z0-9_-]{0,32}$ ]] || { echo "bad arg" >&2; exit 2; }
# --net-only: the bounded network preflight and nothing else (d1-preflight.md 3.3). Refused before any side effect.
if [ "$D1_SCOPE" = net ]; then
  case $STEP in pre | apply | idp | cleanup | report) [ -z "$ARG" ] || { echo "--net-only: $STEP takes no argument" >&2; exit 2; } ;;
  net) case $ARG in dns | verify) ;; *) echo "--net-only: net needs dns or verify" >&2; exit 2 ;; esac ;;
  *) echo "--net-only: step '$STEP' is not permitted (only pre, apply, net dns, idp, net verify, cleanup, report)" >&2; exit 2 ;;
  esac
  # no code or library location from the environment under live --net-only
  [ "$D1_MODE" != live ] || [ -z "${LEASE_LIB+x}${D1_HERE+x}" ] || { echo "refusing: LEASE_LIB/D1_HERE must not be set with --live --net-only" >&2; exit 2; }
fi
# IDP_CIDRS (the exact /32 set): environment only, `idp` step only, never together with IDP_CIDR; refused before any side effect.
# cleanup/report ignore a leftover value (teardown is never blocked). --net-only accepts IDP_CIDRS only (the legacy /24 path is refused).
case $STEP in cleanup | report) unset IDP_CIDRS; [ "$D1_SCOPE" = full ] || unset IDP_CIDR ;; esac
if [ -n "${IDP_CIDRS+x}" ] && [ "$STEP" != idp ]; then echo "refusing: IDP_CIDRS is accepted only on the 'idp' step (got step '$STEP')" >&2; exit 2; fi
if [ -n "${IDP_CIDRS+x}" ] && [ -n "${IDP_CIDR:-}" ]; then echo "refusing: IDP_CIDR and IDP_CIDRS are mutually exclusive" >&2; exit 2; fi
if [ "$D1_SCOPE" = net ] && [ -n "${IDP_CIDR:-}" ]; then echo "refusing: --net-only accepts only IDP_CIDRS (exact /32 set), never the legacy IDP_CIDR" >&2; exit 2; fi
# shellcheck source=lib.sh
. "$HERE/lib.sh" || exit 2
# shellcheck source=../d2/lib-d2.sh
if d2; then . "$HERE/../d2/lib-d2.sh" || exit 2; fi
d1_init "$RUN" || exit 2
if d2; then d2_init || exit 2; fi
export STEP

# ---- parameters (no internal names in the repository: the owner supplies them in $HX/site-d1.env)
if [ "$D1_SCOPE" = net ]; then
  # --net-only: freeze run names, step and guards; the site file is read ONCE and PARSED (never sourced); its bytes are the ones whose
  # sha256 the owner's record binds. It may set only the allowlisted parameters (never IDP_CIDR/IDP_CIDRS: measured pod-side only).
  readonly RUN NS SBX E R L HX WS GW_NS GWNAME D1_STEP0="$STEP" D1_ARG0="$ARG" D1_IDP0="${IDP_CIDR-}" D1_IDP0_SET="${IDP_CIDR+1}" \
    D1_IDPS0="${IDP_CIDRS-}" D1_IDPS0_SET="${IDP_CIDRS+1}"
  readonly -f ip4_int ip4_ok ip4_in_cidr ip4_reserved ip4_private ip4_strict ip4_public_why _ip4_sort idp_cidrs_canon idp_dns_set idp_cidrs_ok idp_ip_verdict idp_cidr_ok net_verdict
  readonly -f K KW O _exec _kargv _flagbad _apply_scope_ok KXH KXP KXW KP3 client_start refuse stop fail once tx log _net_forbid \
    netonly_gate netonly_record_check src_rev _utc_epoch d1_full_approval_ok sbx_discover ns_ownership inventory residue_inventory cleanup_all endpoint_ok
  # NOT sourced: strict KEY=value lines, allowlisted keys, no shell metacharacters (a sourced file could redefine any guard or command).
  SITE_KEYS=" CTX KUBECTL_BIN OPENSHELL_BIN PIN_KUBE_SYSTEM_UID D1_WORKSPACE IMG_HA IMG_HB IMG_HB2 GATEWAY_NS GATEWAY_SVC_DNS GATEWAY_POD_LABEL_KEY GATEWAY_POD_LABEL_VALUE POD_GATEWAY_NAME OIDC_EXPECT_ISSUER OIDC_EXPECT_CLIENT_ID OIDC_EXPECT_AUDIENCE CRED_SECRET PROBE_HOST LIVE_HERDR_NS STORAGE_CLASS "
  # live: every site parameter must come from the hash-bound file, never from the environment (D1_WORKSPACE was validated already)
  if [ "$D1_MODE" = live ]; then for _k in $SITE_KEYS GW_CFG_SRC; do [ "$_k" = D1_WORKSPACE ] || unset "$_k"; done; fi
  SITE_BUF= SITE_SHA= _seen=" "
  _re='^([A-Z][A-Z0-9_]*)=([A-Za-z0-9._:/@,+=~%!-]*)([[:space:]]+#.*)?$'   # values: explicit safe ASCII only
  if [ -e "$HX/site-d1.env" ]; then
    [ ! -L "$HX/site-d1.env" ] && [ -f "$HX/site-d1.env" ] || { echo "refusing: $HX/site-d1.env is not a regular file" >&2; exit 2; }
    SITE_BUF=$(cat -- "$HX/site-d1.env" && echo x) || { echo "refusing: $HX/site-d1.env is unreadable" >&2; exit 2; }; SITE_BUF=${SITE_BUF%x}
    SITE_SHA=$(printf '%s' "$SITE_BUF" | sha256sum | cut -c1-64)
    while IFS= read -r _l; do
      [[ $_l =~ ^[[:space:]]*(#.*)?$ ]] && continue
      [[ $_l =~ $_re ]] || { echo "refusing: site-d1.env line is not KEY=value (no quotes, spaces or shell syntax): ${_l%%=*}" >&2; exit 2; }
      _k=${BASH_REMATCH[1]} _v=${BASH_REMATCH[2]}
      case $SITE_KEYS in *" $_k "*) ;; *) echo "refusing: site-d1.env key '$_k' is not allowed under --net-only (IDP_CIDR/IDP_CIDRS are measured, never stored)" >&2; exit 2 ;; esac
      case $_seen in *" $_k "*) echo "refusing: site-d1.env key '$_k' appears twice" >&2; exit 2 ;; esac
      _seen="$_seen$_k "; printf -v "$_k" '%s' "$_v" || { echo "refusing: site-d1.env cannot set '$_k'" >&2; exit 2; }
    done <<<"${SITE_BUF%$'\n'}"
  fi
  if [ "$D1_MODE" = live ]; then for _k in $SITE_KEYS; do [ "$_k" = OPENSHELL_BIN ] || [ -n "${!_k:-}" ] || { echo "live --net-only: $_k must be set in $HX/site-d1.env" >&2; exit 2; }; done; fi
  STEP=$D1_STEP0 ARG=$D1_ARG0
  if [ -n "$D1_IDP0_SET" ]; then IDP_CIDR=$D1_IDP0; else unset IDP_CIDR; fi
  if [ -n "$D1_IDPS0_SET" ]; then IDP_CIDRS=$D1_IDPS0; readonly IDP_CIDRS; else unset IDP_CIDRS; fi
  readonly SITE_SHA
else
  _idps_env="${IDP_CIDRS-}|${IDP_CIDRS+1}"
  [ ! -r "$HX/site-d1.env" ] || . "$HX/site-d1.env"
  [ "${IDP_CIDRS-}|${IDP_CIDRS+1}" = "$_idps_env" ] || { echo "refusing: site-d1.env must not set IDP_CIDRS (owner input on the 'idp' step only)" >&2; exit 2; }
fi
# the site file must not move the run to another workspace after d1_init validated D1_WORKSPACE
[ "${D1_WORKSPACE:-}" = "$WS" ] && ws_ok "$WS" || { echo "refusing: D1_WORKSPACE changed or unset after init ('${D1_WORKSPACE:-<unset>}' vs '$WS')" >&2; exit 2; }
# live mode never runs on the placeholder defaults below: every site parameter must be set explicitly (site-d1.env or the environment)
if [ "$D1_MODE" = live ]; then
  for v in GATEWAY_SVC_DNS GATEWAY_NS GATEWAY_POD_LABEL_KEY GATEWAY_POD_LABEL_VALUE CRED_SECRET PROBE_HOST LIVE_HERDR_NS STORAGE_CLASS \
           POD_GATEWAY_NAME OIDC_EXPECT_ISSUER OIDC_EXPECT_CLIENT_ID OIDC_EXPECT_AUDIENCE; do
    [ -n "${!v:-}" ] || { echo "live mode: $v must be set explicitly (no placeholder defaults)" >&2; exit 2; }
  done
  case $GATEWAY_SVC_DNS:$GATEWAY_NS:$CRED_SECRET:$PROBE_HOST in
  *openshell.gateway-ns.svc.cluster.local* | *:gateway-ns:* | *:exp008d-gateway-credential:* | *:example.com) echo "live mode: a site parameter still has its placeholder value" >&2; exit 2 ;;
  esac
  case $OIDC_EXPECT_ISSUER in *.invalid/* | *.invalid) echo "live mode: OIDC_EXPECT_ISSUER still has its placeholder value" >&2; exit 2 ;; esac
  GW_REQUIRE_SERVER_CERT=1   # live: the public server certificate chain + Service-name check is mandatory
fi
# live --net-only: the owner's network-preflight record must bind this RUN, this checkout, the FINAL CTX (after the site file), the
# kube-system pin, the site file and (except cleanup/report) the current UTC time. No fallback to owner-approval-d1.
if [ "$D1_SCOPE" = net ] && [ "$D1_MODE" = live ]; then
  [[ ${KUBECTL_BIN:-} = /* ]] && [ -x "$KUBECTL_BIN" ] && [ -n "${CTX:-}" ] && [ -n "${PIN_KUBE_SYSTEM_UID:-}" ] || { echo "live --net-only needs CTX, PIN_KUBE_SYSTEM_UID and an absolute, executable KUBECTL_BIN" >&2; exit 2; }
  [ -n "$SITE_SHA" ] || { echo "live --net-only needs $HX/site-d1.env (the approval record binds its sha256)" >&2; exit 2; }
  case $STEP in cleanup | report) _w=0 ;; *) _w=1 ;; esac
  _why=$(netonly_gate "$_w" "$SITE_SHA") || { echo "network-preflight authorization refused: $_why ($HX/owner-approval-d1-net-$RUN)" >&2; exit 2; }
  readonly CTX KUBECTL_BIN PIN_KUBE_SYSTEM_UID
fi
[ "$D1_SCOPE" = full ] || echo "$(date -u +%FT%TZ) scope=net mode=$D1_MODE step=$STEP${ARG:+ $ARG}" >>"$E/auth-scope"
# live D2: every binding of the owner's D2 record (run, revision, context, pin, site file, images, provider, budget, cadence) after the site file
if d2 && [ "$D1_MODE" = live ]; then _why=$(d2_approval_gate) || { echo "D2 authorization refused: $_why ($HX/owner-approval-d2)" >&2; exit 2; }; fi
GATEWAY_SVC_DNS=${GATEWAY_SVC_DNS:-openshell.gateway-ns.svc.cluster.local}
GATEWAY_NS=${GATEWAY_NS:-gateway-ns} GATEWAY_POD_LABEL_KEY=${GATEWAY_POD_LABEL_KEY:-app.kubernetes.io/name} GATEWAY_POD_LABEL_VALUE=${GATEWAY_POD_LABEL_VALUE:-openshell}
CRED_SECRET=${CRED_SECRET:-exp008d-gateway-credential} PROBE_HOST=${PROBE_HOST:-example.com}
LIVE_HERDR_NS=${LIVE_HERDR_NS:-herdrnetes-exp} STORAGE_CLASS=${STORAGE_CLASS:-longhorn}
# gateway bootstrap inputs (non-secret; the files live in the owner's $HX, never in the repository); placeholders are dry-run/test only
POD_GATEWAY_NAME=${POD_GATEWAY_NAME:-exp008d-gw} GW_CFG_SRC=${GW_CFG_SRC:-$HX/d1-gateway}
OIDC_EXPECT_ISSUER=${OIDC_EXPECT_ISSUER:-https://idp.example.invalid/application/o/openshell/}
OIDC_EXPECT_CLIENT_ID=${OIDC_EXPECT_CLIENT_ID:-openshell-cli} OIDC_EXPECT_AUDIENCE=${OIDC_EXPECT_AUDIENCE:-openshell}
GW_REQUIRE_SERVER_CERT=${GW_REQUIRE_SERVER_CERT:-0}
gwcfg_bind "$POD_GATEWAY_NAME" || { echo "refusing: bad POD_GATEWAY_NAME" >&2; exit 2; }
WALL_MAX=${WALL_MAX:-5400}
GW_ENDPOINT="https://${GATEWAY_SVC_DNS}:8080"
if [ "$D1_MODE" != dry-run ]; then
  case $IMG_HA$IMG_HB$IMG_HB2 in *@sha256:0000000000000000000000000000000000000000000000000000000000000000*) echo "placeholder Herdr digests are dry-run only" >&2; [ "$D1_MODE" = stub-exec ] || exit 2 ;; esac
fi
export LIVE_HERDR_NS STORAGE_CLASS GATEWAY_SVC_DNS GATEWAY_NS GATEWAY_POD_LABEL_KEY GATEWAY_POD_LABEL_VALUE CRED_SECRET RUN
export POD_GATEWAY_NAME GW_CFG_SRC OIDC_EXPECT_ISSUER OIDC_EXPECT_CLIENT_ID OIDC_EXPECT_AUDIENCE GW_REQUIRE_SERVER_CERT PROBE_HOST

nap() { dry && return 0; sleep "$(awk -v n="$1" -v f="${NAP_FACTOR:-1}" 'BEGIN {print n * f}')"; } # NAP_FACTOR scales every harness wait (tests only)
# ---------------------------------------------------------------- helpers shared by the steps
RESTORE_MODE=auto   # ctl sets manual
P1= ; P2= ; P3=
panefile() { echo "$E/obs/pane-$1"; }
pane_new() { # pane_new <tag> [base-pane]: records the pane id; dry-run uses a symbolic id
  local tag=$1 base=${2:-} out=$L/pane-new-$1.json id
  if [ -z "$base" ]; then KH workspace create --label exp008d --no-focus >"$out" 2>&1; else KH pane split "$base" --direction right --no-focus >"$out" 2>&1; fi
  if dry; then id=P-$tag; else id=$(jq -r '.result.root_pane.pane_id // .result.pane.pane_id // empty' "$out" 2>/dev/null); fi
  nz "$id" || stop "could not create pane $tag"
  echo "$id" >"$(panefile "$tag")"; echo "$id"
}
# manual_attach <pane>: the harness types hn-attach: a MANUAL ACTION; any event that needed it is never "Fully restored".
# manual.log gets the ATTEMPT first (`<ms> <pane> manual-hn-attach`, counted by manual_count_since even when it fails, so the D-T4a
# zero-manual check stays conservative), then the OUTCOME (`<ms> <pane> manual-hn-attach-result <delivered|failed:...>`). Returns 0 only
# when Herdr accepted BOTH the text and Enter: a failed send-text (e.g. pane_not_found) with no Enter is an attempted, NOT a delivered,
# manual action and is never credited as one (RUN 1202-1636 FIND-A).
manual_attach() {
  local p=$1 o r=delivered c
  o=$L/manual-attach-$(ems).out
  echo "$(ems) $p manual-hn-attach" >>"$E/manual.log"
  if ! KH pane send-text "$p" "hn-attach $SBX" >"$o" 2>&1 || grep -q '"error"' "$o"; then
    c=$(sed -n 's/.*"code":"\([A-Za-z_]*\)".*/\1/p' "$o" | head -n 1); r="failed:send-text:${c:-rc}"
  elif ! KH pane send-keys "$p" Enter >>"$o" 2>&1 || grep -q '"error"' "$o"; then r=failed:enter; fi
  echo "$(ems) $p manual-hn-attach-result $r" >>"$E/manual.log"
  [ "$r" = delivered ]
}
manual_count_since() { awk -v t="$1" '$1 >= t && $3 == "manual-hn-attach" {n++} END {print n + 0}' "$E/manual.log" 2>/dev/null || echo 0; }
# verify_ack <pane> <word> <tag> [min_n]: Stage A matching adapted to `herdr pane read`. Returns
#   0  the agent-side ACK (bound to the attempt: n >= min_n when given, see type_when_ready) carries the baseline pid/start/nonce AND is in the pane (wrap-aware)
#   1  no such ACK in the counter log (the probe did not reach the counter, or not yet)
#   2  the ACK is in the counter log with the baseline identity but not in the pane capture (pane verification/replay failed)
#   3  the ACK carries a pid/start/nonce different from the baseline (process-identity evidence from the counter itself)
verify_ack() {
  local pane=$1 word=$2 tag=$3 an=${4:-} exp   # an = min_n
  fetch_acks
  if dry; then log "DRY: would verify ACK $word in $pane"; return 0; fi
  exp=$(agent_ack_line "$word" "$an"); nz "$exp" || { log "no agent-side ACK for $word${an:+ with n>=$an}"; return 1; }
  echo "$exp" >"$E/obs/$tag-ackline.txt"
  local pid start nonce; pid=$(sed -n 's/^pid=//p' "$E/obs/base-ident.txt"); start=$(sed -n 's/^start=//p' "$E/obs/base-ident.txt"); nonce=$(sed -n 's/^nonce=//p' "$E/obs/base-ident.txt")
  [ "$exp" = "$(sed -n "s/.*\\(ACK $word pid=$pid start=$start nonce=$nonce n=[0-9]*\\)$/\\1/p" <<<"$exp")" ] || return 3
  cap_pane "$pane" "$tag"
  ack_rows_match "$L/cap/$tag.txt" "$exp" >"$E/obs/$tag-ackmatch.txt" || return 2
}
# probe_delivery <pane> <word> <tag> <min_n> -> delivered | not-delivered | pane-unverified | ack-identity-differs | unmeasured
# Positive, bounded proof that THIS probe reached the counter: polls verify_ack at most ACK_WAIT_POLLS times (nap 2 apart) while no bound
# ACK exists. Nothing is re-sent. An empty min_n (counter log unreadable before the send) is `unmeasured`, never delivered.
probe_delivery() {
  local i=0 rc
  if dry; then verify_ack "$1" "$2" "$3" "${4:-}"; echo delivered; return 0; fi
  [[ ${4:-} =~ ^[0-9]+$ ]] || { echo unmeasured; return 0; }
  while :; do
    verify_ack "$1" "$2" "$3" "$4"; rc=$?
    case $rc in 1 | 2) ;; *) break ;; esac   # no bound ACK yet, or the pane has not rendered it yet: bounded wait, nothing re-sent
    i=$((i + 1)); [ "$i" -lt "${ACK_WAIT_POLLS:-5}" ] || break; nap 2
  done
  case $rc in 0) echo delivered ;; 1) echo not-delivered ;; 2) echo pane-unverified ;; *) echo ack-identity-differs ;; esac
}
need_id() { [ -s "$E/obs/base-ident.txt" ] || dry || fail "no baseline identity (run create first)"; }
ident_gate() { # ident_gate <event-label> -> prints same|changed; a change is a STOP condition recorded for stop_rules
  local l=$1 r
  dry && { ident_capture "$l"; echo same; return; }
  ident_capture "$l" || { note_identity_change "$l: identity unreadable"; echo changed; return; }
  r=$(ident_cmp "$E/obs/base-ident.txt" "$E/obs/$l-ident.txt")
  [ "$r" = same ] || note_identity_change "$l"
  echo "$r"
}
# herdr_event <name> <graceful|forced|image> [image-ref]: act on the Herdr pod, wait, attach the scripted client, measure.
# Sets EV_IDENT EV_REATTACH EV_LEASE EV_SCHEMA. "auto" is claimed only with zero harness sends AND hn-attach started by itself.
herdr_event() {
  EV_TERMINAL=0
  local ev=$1 how=$2 ref=${3:-} t0 t_gone t_ready t_att old new man0 base_pane
  base_pane=$(cat "$(panefile p1)" 2>/dev/null || echo "$P1")
  ident_capture "$ev-pre" >/dev/null
  KXH session >"$L/$ev-session-pre.json" 2>/dev/null
  # the registered resume must be exactly `hn-attach <S> <GetSandbox main_process_started_at_ms at baseline>`; a differing third
  # element is an IDENTITY signal (not a harness error); an absent registration is recorded (the event then cannot restore by itself)
  local bms rcheck; bms=$(sed -n 's/^main_process_started_at_ms=//p' "$E/obs/base-ident.txt" 2>/dev/null)
  if dry; then rcheck=not-measured-dry-run; else rcheck=$(resume_argv_check "$L/$ev-session-pre.json" "$SBX" "$bms"); fi
  echo "resume_registration=$rcheck baseline_ms=${bms:-dry}" >"$E/obs/$ev-resume.txt"
  case $rcheck in baseline-differs:*) note_identity_change "$ev: resume argv baseline differs from GetSandbox baseline ($rcheck)" ;; esac
  KXH backups >"$E/obs/$ev-backups-pre.txt" 2>/dev/null; KXH hpids >"$E/obs/$ev-hpids-pre.txt" 2>/dev/null
  old=$(K -n "$NS" get pod "$HPOD" -o jsonpath='{.metadata.uid}' 2>/dev/null); t0=$(ems); man0=$t0
  case $how in
  graceful) KW -n "$NS" delete pod "$HPOD" --grace-period=30 || stop "$ev: pod delete failed" ;;
  forced) dry || nap 6   # the registration is aged > 5 s so the debounced save has run (proposal 6.3 D-T4b)
    KW -n "$NS" delete pod "$HPOD" --grace-period=0 --force || stop "$ev: forced pod delete failed" ;;
  image) KW -n "$NS" set image "statefulset/$HSTS" "$HCTR=$ref" || stop "$ev: set image failed" ;;
  esac
  t_gone=$(ems)
  if d2; then d2_poll_server_gone "$old"; fi
  KW -n "$NS" rollout status "statefulset/$HSTS" --timeout=240s || stop "$ev: StatefulSet rollout failed"
  K -n "$NS" wait --for=condition=Ready "pod/$HPOD" --timeout=240s || stop "$ev: Herdr pod not Ready (Kubernetes readiness is not session recovery)"
  t_ready=$(ems)
  new=$(K -n "$NS" get pod "$HPOD" -o jsonpath='{.metadata.uid}' 2>/dev/null)
  # Three times, recorded SEPARATELY (not ordered by assumption): pod Ready, client attach, and the first sighting of the restored hn-attach.
  # A restarted headless Herdr types the registered resume about 0-1 s after start WITHOUT a client (D0 local finding), so
  # "nothing typed before client attach" is NOT asserted.
  client_start; t_att=$(ems)
  echo "old_pod_uid=${old:-dry} new_pod_uid=${new:-dry} t_trigger=$t0 t_gone=$t_gone t_pod_ready=$t_ready t_client_attach=$t_att" >"$E/obs/$ev-times.txt"
  # Pod clock vs harness clock (the hn-attach log stamps every line `ts=<epoch-ms>` on the POD clock)
  local hskew=0 ca cb cp since hf="starts=0 pid=none connects=0 last_rc=running expected=none start_ts=none first_connect_ts=none" t_rs=
  ca=$(ems); cp=$(KXH hclock 2>/dev/null | tr -dc 0-9); cb=$(ems)
  if ! dry && [ -n "$cp" ]; then hskew=$((cp - (ca + cb) / 2)); fi
  since=$((t0 + hskew - 2000))
  echo "pod_clock_minus_harness_ms=$hskew uncertainty_ms=$(((cb - ca) / 2))" >>"$E/obs/$ev-times.txt"
  local ev_manual=na man_cls=na
  if [ "$RESTORE_MODE" = manual ]; then if manual_attach "$base_pane"; then ev_manual=delivered; else ev_manual=undelivered; fi
  else
    # AUTOMATIC: the harness sends NOTHING to the restored pane; hn-attach must start by itself (its own log lives in the new pod's tmpfs)
    local w=0; while :; do
      KXH hnlog >"$E/obs/$ev-hnlog.txt" 2>/dev/null; hf=$(hn_log_facts "$E/obs/$ev-hnlog.txt" "$SBX" "$since")
      case $hf in starts=0*) ;; *) break ;; esac
      w=$((w + 1)); dry && break; [ "$w" -lt "${RESTORE_WAIT_POLLS:-30}" ] || break; nap 2
    done
  fi
  wait_ready "$base_pane" "$ev" "$t_att" "${READY_TIMEOUT:-300}" && EV_LEASE=acquired || EV_LEASE=not-acquired
  # final facts for the restored instance (identified by pid), after the pane had the chance to connect
  KXH hnlog >"$E/obs/$ev-hnlog.txt" 2>/dev/null; hf=$(hn_log_facts "$E/obs/$ev-hnlog.txt" "$SBX" "$since")
  echo "$hf" >"$E/obs/$ev-hnfacts.txt"
  scan_hnlog_for_refusal "$E/obs/$ev-hnlog.txt" || true
  # a restored instance that started with SIGHUP/SIGTERM ignored (event=warn reason=signals_ignored) is an OBSERVATION, not a stop:
  # a Herdr shutdown would then go unnoticed by that wrapper. Recorded with the sigign mask.
  case $hf in *warn_signals_ignored=0*) ;; *) echo "restored hn-attach reported signals_ignored: $hf" >>"$E/obs/$ev-observations.txt" ;; esac
  local f_starts f_conn st_ts fc_ts
  f_starts=$(sed -n 's/^starts=\([0-9]*\).*/\1/p' <<<"$hf"); f_conn=$(sed -n 's/.* connects=\([0-9]*\).*/\1/p' <<<"$hf")
  st_ts=$(sed -n 's/.* start_ts=\([0-9a-z]*\).*/\1/p' <<<"$hf"); fc_ts=$(sed -n 's/.* first_connect_ts=\([0-9a-z]*\).*/\1/p' <<<"$hf")
  # restore-typed time (hn-attach start, pod clock converted), attach->input-ready: from the log's own timestamps where present
  if [[ $st_ts =~ ^[0-9]+$ ]]; then
    local rd; rd=$(sed -n 's/^attach_to_ready_ms=\([0-9]*\).*/\1/p' "$E/obs/$ev-ready.txt" 2>/dev/null)
    echo "t_restore_typed_harness_ms=$((st_ts - hskew)) (from hn-attach start ts=$st_ts on the pod clock) restore_after_pod_ready_ms=$((st_ts - hskew - t_ready)) restore_after_client_attach_ms=$((st_ts - hskew - t_att))" >>"$E/obs/$ev-times.txt"
    [ -z "$rd" ] || echo "restore_typed_to_input_ready_ms=$((t_att + rd - (st_ts - hskew))) connect_after_start_ms=$([[ $fc_ts =~ ^[0-9]+$ ]] && echo $((fc_ts - st_ts)) || echo none)" >>"$E/obs/$ev-times.txt"
  else echo "t_restore_typed=not-seen (no hn-attach start in the restored pod's log since the trigger)" >>"$E/obs/$ev-times.txt"; fi
  if [ "$RESTORE_MODE" = manual ]; then
    # Manual-mode control (A'): `manual` only for a CONFIRMED delivered action whose effect is attributable to it: every instance started
    # since the trigger is harness-typed (expected=none) and one connected. An instance of the registered-resume form (expected=<baseline>)
    # means Herdr may have restored the pane by itself, so the control cannot isolate the manual path (RUN 1202-1636 FIND-A).
    local man_inst; man_inst=$(KXH hnlog 2>/dev/null | hn_instances_since /dev/stdin "$SBX" "$((t0 + hskew))")
    printf 'manual_action=%s\n%s\n' "$ev_manual" "$man_inst" >"$E/obs/$ev-manual.txt"
    if [ "$ev_manual" != delivered ]; then EV_REATTACH=manual-undelivered
    elif dry; then EV_REATTACH=manual
    elif grep -q -v ' expected=none ' <<<"$man_inst" && [ -n "$man_inst" ]; then EV_REATTACH=manual-unattributed
    elif grep -q -x -E "[0-9]+ expected=none connected=1 pane=$base_pane" <<<"$man_inst"; then EV_REATTACH=manual   # connected, harness-typed, in THIS pane
    else EV_REATTACH=manual-unattributed; fi   # delivered, but no connected harness-typed instance in the control pane: never manual, never none
    man_cls=$EV_REATTACH
  elif dry; then EV_REATTACH=auto
  elif [ "${f_starts:-0}" = 1 ] && [ "${f_conn:-0}" -ge 1 ] && [ "$(sends_since "$base_pane" "$t0")" = 0 ] && [ "$(manual_count_since "$man0")" = 0 ]; then EV_REATTACH=auto
  else EV_REATTACH=none; fi
  # hn-attach exit code (final contract): 10 terminal and 11 identity changed are identity outcomes; 13 gateway auth failure is a credential
  # refusal (stop rule) and no reattach; 12/2/3 and 129/143 mean it did not reattach; 130 (SIGINT) releases
  if ! dry; then
    local rc cls; rc=$(sed -n 's/.*last_rc=\([0-9a-z]*\).*/\1/p' <<<"$hf"); cls=$(hn_exit_class "${rc:-running}")
    echo "hn_attach_last_rc=${rc:-running} class=$cls" >>"$E/obs/$ev-hnfacts.txt"
    case $cls in
    terminal) note_identity_change "$ev: hn-attach exit 10 (sandbox terminal)"; EV_TERMINAL=1 ;;
    identity_changed) note_identity_change "$ev: hn-attach exit 11 (NEW MAIN PROCESS)" ;;
    auth_failed) echo "hn-attach exit 13 (gateway auth failure)" >"$E/obs/credential-refusal"; EV_REATTACH=none ;;
    transport | usage | baseline | signal:*) EV_REATTACH=none ;;
    esac
    # the baseline the restored wrapper carried must equal the GetSandbox baseline (identity signal otherwise)
    local ex; ex=$(sed -n 's/.* expected=\([0-9a-z]*\).*/\1/p' <<<"$hf")
    [ -z "$ex" ] || [ "$ex" = none ] || [ "$ex" = "$bms" ] || note_identity_change "$ev: restored hn-attach expected=$ex differs from baseline $bms"
  fi
  # manual mode (A'): the result is manual ONLY when it was positively attributed above AND the wrapper did not end the attachment;
  # every other outcome stays or becomes inconclusive (never a silent fallback to manual or none). D-T4a (auto mode) is unaffected.
  if [ "$RESTORE_MODE" = manual ]; then
    if [ "$man_cls" = manual ] && [ "$EV_REATTACH" = manual ]; then :; elif [ "$man_cls" = manual-undelivered ]; then EV_REATTACH=manual-undelivered; else EV_REATTACH=manual-unattributed; fi
  fi
  EV_IDENT=$(ident_gate "$ev-post")
  [ "${EV_TERMINAL:-0}" != 1 ] || EV_IDENT=terminal
  KXW ptysize >"$E/obs/$ev-ptysize.txt" 2>&1   # observed PTY size (likely the 120x40 headless size until a client resizes): recorded, never gated
  # progress inside the Herdr-absent window [t_gone, t_att]: counter ticks (no model, no ledger)
  KXW log >"$L/$ev-counter.log" 2>/dev/null
  EV_TICKS=na
  if d2; then d2_progress "$ev" "$t0" "$t_gone" "$t_ready" "$t_att"
  elif ! dry; then
    ticks_in_window "$L/$ev-counter.log" "$t_gone" "$t_att" "${SKEW_MS:-0}" >"$E/obs/$ev-window-ticks.txt"
    local tk; tk=$(sed -n 's/^ticks=\([0-9]*\) .*/\1/p' "$E/obs/$ev-window-ticks.txt")
    if [ "${tk:-0}" -ge 2 ] && grep -q 'consecutive=yes' "$E/obs/$ev-window-ticks.txt"; then EV_TICKS=ok; else EV_TICKS=no; fi
  fi
  # session schema and backups: recorded separately, never a gate for T4b/T6
  KXH backups >"$E/obs/$ev-backups-post.txt" 2>/dev/null
  if dry; then EV_SCHEMA=not-measured-dry-run; elif cmp -s "$E/obs/$ev-backups-pre.txt" "$E/obs/$ev-backups-post.txt"; then EV_SCHEMA=no-new-backup; else EV_SCHEMA=new-session-backup-entry; fi
}
finish_event() { # finish_event <gate-name> <event-label>
  local g
  record_event "$2" "$EV_IDENT" "$EV_REATTACH" "$EV_SCHEMA" "lease=$EV_LEASE ticks_in_window=$EV_TICKS"
  g=$(gate "$1" "$EV_IDENT" "$EV_REATTACH" "$EV_LEASE" "$EV_TICKS"); echo "$1 $g" >>"$E/obs/gates.txt"; log "GATE $1 $g"
  if d2 && [ "$EV_IDENT" = same ]; then d2_after_gate "$1" "$g"; fi   # M5 only after the M4 gate line is written (OD-6), never after a hard FAIL
  stop_rules
}
need_pane() { P1=$(cat "$(panefile p1)" 2>/dev/null); nz "$P1" || fail "no p1 pane recorded (run t1 first)"; }
# shellcheck source=../d2/late-d2.sh
if d2; then . "$HERE/../d2/late-d2.sh" || exit 2; fi   # D2 replacements of the staged1.sh helpers above

# ---------------------------------------------------------------- steps
step_pre() {
  once pre
  endpoint_ok "$GW_ENDPOINT" "$GATEWAY_SVC_DNS" || stop "gateway endpoint refused (must be https://<in-cluster Service DNS>:8080, never loopback or a tunnel): $GW_ENDPOINT"
  [ -z "${OPERATOR_GW_ENDPOINT:-}" ] || ! loopback_ref "$OPERATOR_GW_ENDPOINT" || stop "operator gateway endpoint is a loopback/tunnel: refused"
  K version >/dev/null 2>&1
  if ! dry; then
    local v
    v=$(K get namespace kube-system -o jsonpath='{.metadata.uid}'); nz "$v" && [ "$v" = "${PIN_KUBE_SYSTEM_UID:-}" ] || stop "kube-system UID does not match the site pin (wrong cluster?)"
    K get namespace "$NS" -o name >/dev/null 2>&1 && stop "run namespace already exists"
  fi
  # IDP_CIDR is never taken up front: it must be measured pod-side (`net dns`) and is applied by the `idp` step.
  [ -z "${IDP_CIDR:-}" ] || stop "IDP_CIDR must not be set at pre: measure it with 'net dns', then apply it with the 'idp' step"
  [ -z "${IDP_CIDRS+x}" ] || stop "IDP_CIDRS must not be set at pre: measure with 'net dns', then pass it to the 'idp' step only"
  inventory pre
  render_all "$E/rendered" || stop "render failed (gateway inputs are validated here; reasons are codes, never file content): $(tr '\n' ' ' <"$E/obs/render.txt")"
  [ -s "$E/rendered/gateway-config.yaml" ] && [ -s "$E/rendered/netcheck-pod.yaml" ] || stop "gateway ConfigMap or netcheck manifest not rendered"
  cp "$E/rendered/gateway-config.txt" "$E/obs/gateway-config.txt"
  echo "baseline=H_B H_A=$IMG_HA H_B=$IMG_HB H_B2=$IMG_HB2 counter=$COUNTER_IMG lease_lib=$LEASE_SRC mode=$D1_MODE" >"$E/refs.txt"
  log "pre done (mode=$D1_MODE)"
}
# render_all <outdir> [IDP_CIDR] [IDP_CIDRS]: the one render path (pre, idp); both are passed explicitly (no ambient value reaches render.sh).
render_all() {
  # `env` (not a shell prefix assignment): IDP_CIDRS is readonly under --net-only, and a prefix assignment to a readonly name would be
  # ignored, letting the raw environment value through instead of the canonical set.
  env RENDER_ALLOW_PLACEHOLDER="$([ "$D1_MODE" = live ] && echo 0 || echo 1)" HERDR_IMAGE="$IMG_HB" P3_IMAGE="$IMG_HB" HOME_PVC_SIZE="${HOME_PVC_SIZE:-1Gi}" IDP_CIDR="${2:-}" IDP_CIDRS="${3:-}" \
    bash "$D_ROOT/k8s/render.sh" "$1" >"$E/obs/render.txt" 2>&1
}
step_apply() { # namespace, NetworkPolicy and the gateway ConfigMap. Then `net dns`, `idp`, `net verify`; then the owner creates the Secret.
  once apply   # written BEFORE the first mutation so cleanup covers a partial apply
  local f
  for f in namespace networkpolicy gateway-config; do KW apply -f "$E/rendered/$f.yaml" || stop "apply $f failed"; done
  log "apply done. Next: 'net dns' (bounded network preflight), then 'idp' with the measured IDP_CIDRS set, then 'net verify'"
}
# idp: the IdP egress policy, only from a measured pod-side basis (net dns), never 0.0.0.0/0.
#   IDP_CIDRS (preferred; the only form under --net-only): an exact owner-selected set of public /32s that must EQUAL the pod-resolved set.
#   IDP_CIDR (legacy, full D1 only): one /24../32 covering every pod-resolved address.
# Any refusal STOPs before `once idp`, before rendering and before any apply (the RUN is then cleanup-only).
step_idp() {
  [ -e "$E/done-apply" ] || fail "run apply first"
  [ -e "$E/done-net-dns" ] || fail "run 'net dns' first (the IdP addresses must be measured pod-side)"
  dry || grep -qx pass "$E/obs/net-dns.verdict" 2>/dev/null || fail "'net dns' did not pass"
  local c=${IDP_CIDR:-} cs why mode
  if [ -n "${IDP_CIDRS+x}" ] || [ "$D1_SCOPE" = net ]; then
    mode=cidrs
    if [ -n "${IDP_CIDRS+x}" ]; then cs=$IDP_CIDRS
    elif [ "$D1_MODE" != live ]; then cs=192.0.2.10/32   # TEST-NET-1 placeholder (dry-run/stub-exec only; equals the stub's DNS answer)
    else fail "IDP_CIDRS is required for the idp step under --net-only (the exact pod-resolved /32 set from obs/net-dns.txt)"; fi
    if dry; then why=$(idp_cidrs_canon "$cs") || stop "IDP_CIDRS refused: $why"
    else why=$(idp_cidrs_ok "$cs" "$E/obs/net-dns.txt") || stop "IDP_CIDRS refused: $why (smallest correction: list exactly the pod-resolved addresses in obs/net-dns.txt, each as a /32; never more)"; fi
    cs=$why
    { echo "mode=cidrs"; echo "approved=$cs"; echo "count=$(tr , '\n' <<<"$cs" | grep -c .)"
      echo "basis=obs/net-dns.txt sha256=$(sha256sum <"$E/obs/net-dns.txt" 2>/dev/null | cut -c1-64)"; echo "match=$(dry && echo not-measured-dry-run || echo exact)"; } >"$E/obs/idp-cidrs.txt"
  else
    mode=cidr
    if [ -z "$c" ] && [ "$D1_MODE" != live ]; then c=192.0.2.0/24; fi   # TEST-NET-1 placeholder (dry-run/tests only)
    nz "$c" || fail "IDP_CIDR (or IDP_CIDRS) is required for the idp step"
    if ! dry; then why=$(idp_cidr_ok "$c" "$E/obs/net-dns.txt") || stop "IDP_CIDR refused: $why (smallest correction: IDP_CIDRS listing exactly the pod-resolved address(es) as /32s, or an owner decision if the IdP is reached through an in-cluster load balancer)"; echo "$why" >"$E/obs/idp-cidr.txt"; fi
  fi
  once idp
  if [ "$mode" = cidrs ]; then render_all "$E/rendered-idp" "" "$cs"; else render_all "$E/rendered-idp" "$c" ""; fi || stop "render of the IdP policy failed: $(tr '\n' ' ' <"$E/obs/render.txt")"
  [ -s "$E/rendered-idp/networkpolicy-idp.yaml" ] || stop "render produced no IdP policy"
  cp "$E/rendered-idp/networkpolicy-idp.yaml" "$E/rendered/networkpolicy-idp.yaml"
  KW apply -f "$E/rendered/networkpolicy-idp.yaml" || stop "apply idp policy failed"
  echo "$mode" >"$E/idp-mode"
  if [ "$mode" = cidrs ]; then echo "$cs" >"$E/idp-applied"; log "idp done (IDP_CIDRS=$cs; TCP 443 only). Next: 'net verify'"
  else echo "$c" >"$E/idp-applied"; log "idp done (IDP_CIDR=$c). Next: 'net verify'"; fi
}
# net <dns|verify>: ONE disposable pod, no credential, fixed 60 s deadline, deleted and verified gone before the verdict.
step_net() {
  local ph=${ARG:-} idp=0 v
  case $ph in dns | verify) ;; *) fail "net needs 'dns' or 'verify'" ;; esac
  [ -e "$E/done-apply" ] || fail "run apply first"
  [ "$ph" = dns ] || [ -e "$E/done-idp" ] || fail "run the idp step before 'net verify'"
  once "net-$ph"
  [ -e "$E/idp-applied" ] && idp=1
  [ -s "$E/rendered/netcheck-pod.yaml" ] || stop "netcheck manifest missing"
  if ! dry && K -n "$NS" get pod netcheck -o name >/dev/null 2>&1; then stop "a netcheck pod already exists"; fi
  KW apply -f "$E/rendered/netcheck-pod.yaml" || stop "apply netcheck failed"
  K -n "$NS" wait pod/netcheck --for=jsonpath='{.status.phase}'=Succeeded --timeout=90s >/dev/null 2>&1 || log "netcheck did not report Succeeded within 90 s (reading logs anyway)"
  K -n "$NS" logs netcheck >"$E/obs/net-$ph.txt" 2>"$E/obs/net-$ph.err"
  KW -n "$NS" delete pod netcheck --wait=true --timeout=60s >/dev/null 2>&1 || stop "netcheck pod delete failed (cleanup will retry)"
  if ! dry && K -n "$NS" get pod netcheck -o name >/dev/null 2>&1; then stop "netcheck pod still present after delete"; fi
  if dry; then echo DRY-RUN >"$E/obs/net-$ph.verdict"; log "net $ph: dry-run (not measured)"; return 0; fi
  v=$(net_verdict "$ph" "$E/obs/net-$ph.txt" "$idp"); echo "$v" >"$E/obs/net-$ph.verdict"
  [ "$v" = pass ] || stop "network preflight ($ph) failed: $v"
  log "net $ph: pass ($(grep -c '^idp_dns ' "$E/obs/net-$ph.txt") pod-resolved IdP address(es), each TCP 443 $([ "$idp" = 1 ] && echo reachable || echo blocked); recorded in obs/net-$ph.txt; TCP reachability only, not TLS or OIDC)"
  if [ "$ph" = verify ]; then log "OWNER STEP: create Secret '$CRED_SECRET' in $NS (a read-only KEY=VALUE file 'env'), then run the 'herdr' step"; fi
}
step_herdr() { # the StatefulSet: needs the owner's Secret (checked by NAME only; its content is never read)
  once herdr
  # live: the network preflight must have passed in this run (protocol order); tests can require it with D1_REQUIRE_NET=1
  if [ "$D1_MODE" = live ] || [ "${D1_REQUIRE_NET:-0}" = 1 ]; then grep -qx pass "$E/obs/net-verify.verdict" 2>/dev/null || stop "network preflight 'net verify' has not passed in this run"; fi
  inventory_openshell_backfill   # a RUN whose pre ran under --net-only gets its OpenShell pre-lists here, before any OpenShell mutation
  if ! dry; then K -n "$NS" get secret "$CRED_SECRET" -o name >/dev/null 2>&1 || stop "Secret $CRED_SECRET is not present in $NS (owner step)"; else K -n "$NS" get secret "$CRED_SECRET" -o name >/dev/null; fi
  if ! dry; then K -n "$NS" get configmap "$GW_CM" -o name >/dev/null 2>&1 || stop "ConfigMap $GW_CM is not present in $NS (apply step)"; else K -n "$NS" get configmap "$GW_CM" -o name >/dev/null; fi
  KW apply -f "$E/rendered/herdr-statefulset.yaml" || stop "apply herdr-statefulset failed"
  KW -n "$NS" rollout status "statefulset/$HSTS" --timeout=240s || stop "Herdr StatefulSet not rolled out"
  K -n "$NS" wait --for=condition=Ready "pod/$HPOD" --timeout=240s || stop "Herdr pod not Ready (Kubernetes readiness is not session recovery)"
  local ep; ep=$(KXH endpoint 2>/dev/null)
  if dry; then ep=$GW_ENDPOINT; fi
  endpoint_ok "$ep" "$GATEWAY_SVC_DNS" || stop "Herdr pod gateway endpoint refused: ${ep:-<empty>}"
  # Credential-file preflight (runAsUser 1000, fsGroup 1000, Secret defaultMode from the template): metadata only, never content.
  KXH credperm >"$E/obs/cred-preflight.txt" 2>&1
  if ! dry; then local why; why=$(cred_preflight_ok "$E/obs/cred-preflight.txt" 1000 1000) || stop "credential file preflight failed: $why"; echo "$why" >>"$E/obs/cred-preflight.txt"; fi
  # Herdr-side workspace selection (independent of the operator-side --workspace): booleans only, never file content.
  KXH credws >"$E/obs/cred-workspace.txt" 2>&1
  if ! dry; then local wwhy; wwhy=$(credws_ok "$E/obs/cred-workspace.txt") || stop "Herdr workspace preflight failed: $wwhy"; echo "$wwhy" >>"$E/obs/cred-workspace.txt"; fi
  # Gateway bootstrap preflight: the pod sees exactly the validated metadata + CA, and the credential selects that gateway.
  KXH gwcfg >"$E/obs/gateway-bootstrap.txt" 2>&1
  if ! dry; then local gwhy; gwhy=$(gwcfg_ok "$E/obs/gateway-bootstrap.txt" "$E/obs/gateway-config.txt") || stop "$gwhy"; echo "$gwhy" >>"$E/obs/gateway-bootstrap.txt"; fi
  KXH hnlog >/dev/null 2>&1
  client_start
  log "herdr done"
}
step_create() {
  once create
  if d2; then d2_create_preflight; fi
  build_create || stop "create argv failed the per-element byte preflight"
  # re-check the Herdr-side workspace immediately before the one mutation (the Secret may have changed since the herdr step)
  KXH credws >"$E/obs/cred-workspace-create.txt" 2>&1
  if ! dry; then local cwhy; cwhy=$(credws_ok "$E/obs/cred-workspace-create.txt") || stop "Herdr workspace re-check before create failed: $cwhy"; echo "$cwhy" >>"$E/obs/cred-workspace-create.txt"; fi
  # Creation evidence is persisted at the earliest trustworthy point (owner review of #56 item 2): create-state=attempted
  # BEFORE the mutation, and admitted-unverified + created-sandbox-id=none the moment create returns 0, before any get.
  # A STOP in the verification below therefore never leaves an untracked successful create: cleanup deletes only through
  # the unchanged guard (run-unique name AND run label AND workspace), and a never-verified create that is later not found
  # (or found in another workspace) is reported for owner inspection, never as "absent".
  echo attempted >"$E/create-state"
  O sandbox create --workspace "$WS" --name "$SBX" "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}" >"$E/obs/create.out" 2>"$E/obs/create.err" </dev/null || { local crc=$?; echo none >"$E/created-sandbox-id"; echo "failed-rc=$crc" >"$E/create-state"; stop "sandbox create failed rc=$crc (cleanup will discover before deleting)"; }
  echo none >"$E/created-sandbox-id"; echo admitted-unverified >"$E/create-state"
  if dry; then echo sid-dry >"$E/created-sandbox-id"; echo sid-dry >"$E/sbx_id"; echo wpod-dry >"$E/wpod"; echo main >"$E/wctr"; echo wuid-dry >"$E/wuid"; fi
  if ! dry; then
    sbx_json "$E/obs/create-sbx.json" || stop "sandbox get failed after a successful create (create-state=admitted-unverified; run the cleanup step, which decides by name+label+workspace or asks for owner inspection)"
    sbx_ws_ok "$E/obs/create-sbx.json" || stop "created sandbox is not reported in workspace $WS (got '$(sbx_field "$E/obs/create-sbx.json" '.workspace // empty')'; create-state=admitted-unverified; owner inspection required)"
    local id; id=$(jq -r '.id // empty' "$E/obs/create-sbx.json"); nz "$id" || stop "no sandbox id (create-state=admitted-unverified)"
    [ "$(sbx_field "$E/obs/create-sbx.json" '.name // empty')" = "$SBX" ] && [ "$(sbx_field "$E/obs/create-sbx.json" '.labels["exp008.run"] // empty')" = "$RUN" ] || stop "created sandbox name/run label do not match this run (create-state=admitted-unverified; owner inspection required)"
    echo "$id" >"$E/created-sandbox-id"; echo "$id" >"$E/sbx_id"; echo verified >"$E/create-state"
    K -n "$GW_NS" get pods -l "openshell.ai/boundary-pair=$id,openshell.ai/boundary-role=workload" -o jsonpath='{range .items[*]}{.metadata.name} {.metadata.uid} {.spec.containers[0].name}{"\n"}{end}' >"$E/obs/wpods.txt"
    [ "$(grep -c . "$E/obs/wpods.txt")" = 1 ] || stop "expected exactly one workload pod: $(tr '\n' ' ' <"$E/obs/wpods.txt")"
    read -r a b c <"$E/obs/wpods.txt"; echo "$a" >"$E/wpod"; echo "$b" >"$E/wuid"; echo "$c" >"$E/wctr"
    policy_hash "$E/obs/create-sbx.json" >"$E/obs/policy-hash-base.txt"
  else K -n "$GW_NS" get pods -l "openshell.ai/boundary-pair=sid-dry,openshell.ai/boundary-role=workload" -o jsonpath='{range .items[*]}{.metadata.name}{end}' >/dev/null; fi
  # Kata early-stop gate (kata-compat.md 5). The sandbox id is verified and recorded above, so a STOP here leaves it
  # tracked: cleanup deletes it only through the unchanged name+label+workspace+id guard. Workload pods are never deleted directly.
  local kwhy; kwhy=$(kata_runtime_check); if ! dry; then [ "$kwhy" = ok ] || stop "Kata gate: $kwhy"; fi
  if d2; then d2_wait_transcript || stop "Kata gate: the agent transcript did not appear (baseline conversation identity not capturable)"; fi
  ident_capture base || stop "Kata gate: baseline identity not capturable"
  [ ! -s "$E/obs/base-ident.txt" ] || cp "$E/obs/base-ident.txt" "$E/obs/base-ident.txt.keep"
  KXW ptysize >"$E/obs/create-ptysize.txt" 2>&1; local prc=$?
  if ! dry; then [ "$prc" = 0 ] && pty_size_ok "$E/obs/create-ptysize.txt" || stop "Kata gate: PTY size observation failed (rc=$prc)"; fi
  if dry; then echo "verdict=DRY-RUN-not-measured" >"$E/obs/kata-gate.txt"
  else { cat "$E/obs/kata-runtime.txt"; echo "baseline_identity=captured"; echo "ptysize=$(cat "$E/obs/create-ptysize.txt")"; echo "verdict=pass"; } >"$E/obs/kata-gate.txt"; fi
  log "create done (Kata gate: $(sed -n 's/^verdict=//p' "$E/obs/kata-gate.txt"))"
  if d2; then d2_create_post; fi
}
# no_prior_attachment <event>: before a NEW attachment is made for a probe, no other hn-attach instance in the Herdr pod may still be
# connected: a retained attachment can hold the OpenShell input lease, so ownership of the new pane could not be established (RUN 1202-1636
# FIND-B). A STOP, before any pane is created or anything is typed; never a retry.
no_prior_attachment() {
  dry && return 0
  local hl left
  hl=$(KXH hnlog 2>/dev/null) || stop "$1: the hn-attach log is unreadable, so input ownership cannot be established (no attach)"
  left=$(hn_connected_pids /dev/stdin "$SBX" <<<"$hl")
  [ -z "$left" ] && return 0
  printf 'connected_before_attach:\n%s\n' "$left" >"$E/obs/$1-prior-attachments.txt"
  stop "$1: input ownership cannot be established: hn-attach still connected before the new attachment (pid pane: $(tr '\n' ';' <<<"$left"))"
}
# t1_record <event> <identity same|changed|unmeasured> <delivery>: D-T1 classification from INDEPENDENT evidence (RUN 1202-1636 FIND-C).
# A failed delivery still STOPs, but is never recorded as an identity change: Lost needs a changed identity capture or an ACK whose
# pid/start/nonce differ from the baseline.
t1_record() {
  local ev=$1 id=$2 d=$3
  [ "$d" != ack-identity-differs ] || id=changed   # the counter's own ACK carries another pid/start/nonce: identity evidence even if the capture failed
  case $id in
  changed) note_identity_change "$ev: counter identity changed (delivery=$d)"
    record_event "$ev" changed na not-applicable "independent identity evidence differs from the baseline (delivery=$d)"; stop "$ev: identity changed" ;;
  unmeasured) record_event "$ev" unmeasured na not-applicable "identity could not be captured (delivery=$d)"; stop "$ev: identity could not be measured (delivery=$d)" ;;
  esac
  case $d in
  delivered) record_event "$ev" same na not-applicable "probe ACK bound to this attempt is in the pane; identity unchanged (independent capture)" ;;
  not-sent | not-delivered | unmeasured)
    record_event "$ev" same na not-applicable "probe $d; identity unchanged (independent capture)" "$d"; stop "$ev: probe $d (identity unchanged)" ;;
  pane-unverified) record_event "$ev" same na not-applicable "probe ACK in the counter log but not in the pane; identity unchanged" pane-unverified; stop "$ev: pane verification failed (identity unchanged)" ;;
  reply-invalid) record_event "$ev" same na not-applicable "probe delivered but the reply failed the strict format/codeword check; identity unchanged" reply-invalid; stop "$ev: probe reply invalid (identity unchanged)" ;;
  *) stop "$ev: unknown delivery result '$d'" ;;
  esac
}
step_t1() { # D-T1 attach (also A-prime-T1). Every tag is the event name, so D-T1 never overwrites the A' evidence.
  need_id; local ev=$1 w=probe1 ta d id
  no_prior_attachment "$ev"
  P1=$(pane_new p1)
  ta=$(ems); manual_attach "$P1" || stop "$ev: hn-attach was not delivered to $P1 (manual action attempted, not confirmed: $(tail -n 1 "$E/manual.log"))"
  wait_ready "$P1" "$ev" "$ta" "${READY_TIMEOUT:-300}" || stop "$ev: pane never became input-ready ($(cat "$E/obs/$ev-ready.txt" 2>/dev/null))"
  if d2; then d2_before_probe "$ev"; fi   # S1b: first attachment active, before the first harness-typed input
  if type_when_ready "$P1" "$w" "$ev-tw"; then d=$(probe_delivery "$P1" "$w" "$ev-ack" "$TW_MIN_N"); else d=not-sent; fi
  id=$(ident_measure "$ev-post")
  t1_record "$ev" "$id" "$d"
  stop_rules
}
step_t2() { # D-T2 pane close: the counter keeps ticking with no client
  need_pane; local t0 nf; fetch_acks; t0=$(ems)
  if d2; then nf=$(d2_t2_before_close); fi   # D2: close while a ledger step is in flight
  KH pane close "$P1"; dry || nap 8
  if d2; then d2_t2_progress "$nf" "$1"; fi
  local r; r=$(ident_gate "$1-post"); KXW log >"$L/$1-counter.log" 2>/dev/null
  if d2; then record_event "$1" "$r" na not-applicable "no attachment; in-flight step and ledger progress in $E/obs/$1-progress.txt"
  else dry || ticks_in_window "$L/$1-counter.log" "$t0" "$(ems)" "${SKEW_MS:-0}" >"$E/obs/$1-window-ticks.txt"
  record_event "$1" "$r" na not-applicable "no attachment; progress in $E/obs/$1-window-ticks.txt (counter ticks, not a model ledger)"; fi
  [ "$r" = same ] || stop "$1: identity changed"
  stop_rules
}
step_t3() { # D-T3 reattach: replay contains output from before the close; same identity
  need_id; P1=$(pane_new p1); echo "$P1" >"$(panefile p1)"
  local ta d; ta=$(ems); manual_attach "$P1" || stop "$1: hn-attach was not delivered to $P1 (manual action attempted, not confirmed)"
  wait_ready "$P1" "$1" "$ta" "${READY_TIMEOUT:-300}" || stop "$1: not input-ready"
  local r; r=$(ident_gate "$1-post"); local replay=ok
  if d2; then dry || { cap_pane "$P1" "$1-replay"; d2_replay_check "$L/cap/$1-replay.txt" || replay=missing; }
  elif ! dry; then fetch_acks; local old; old=$(agent_ack_line probe1); cap_pane "$P1" "$1-replay"; ack_rows_match "$L/cap/$1-replay.txt" "$old" >/dev/null || replay=missing; fi
  if type_when_ready "$P1" probe3 "$1-tw"; then d=$(probe_delivery "$P1" probe3 "$1-ack" "$TW_MIN_N"); else d=not-sent; fi
  [ "$d" = delivered ] || replay="$replay,ack-$d"
  if [ "$d" = ack-identity-differs ]; then note_identity_change "$1: probe3 ACK carries another pid/start/nonce"; r=changed; fi
  case $d in delivered | ack-identity-differs) record_event "$1" "$r" na not-applicable "replay=$replay (manual attach by the harness)" ;;
  *) record_event "$1" "$r" na not-applicable "replay=$replay (manual attach by the harness)" "$d" ;; esac
  [ "$r" = same ] || stop "$1: identity changed"
  [ "$d" = delivered ] || stop "$1: probe3 $d (identity $r)"
  stop_rules
}
# ctl_release: A' teardown (RUN 1202-1636 FIND-B). After ALL A' evidence is recorded, the last control pane is closed ONCE and the release
# is verified before any D-T step can run:
#   1 Herdr accepts the close            2 no hn-attach instance in the Herdr pod is still connected (log, by pid)
#   3 the pane is no longer listed       4 the counter identity is unchanged (independent capture)
#   5 the counter advanced across the close (the synthetic agent was not terminated by the close)
# 2 and 5 poll an explicit condition at most RELEASE_WAIT_POLLS times POLL_S apart; nothing is re-sent, retried or restarted (no pod or
# sandbox restart). Any failure is a STOP, so t1 never starts while a control attachment may still hold the input lease.
ctl_release() {
  local pane f=$E/obs/A-prime-release.txt n0 n1 left listed r i
  pane=$(cat "$(panefile p1)" 2>/dev/null); nz "$pane" || stop "A' release: no control pane recorded"
  fetch_acks; n0=$(counter_last_n)
  KH pane close "$pane" >"$L/A-prime-release-close.out" 2>&1 && ! grep -q '"error"' "$L/A-prime-release-close.out" || stop "A' release: pane close $pane was not accepted ($(head -c 200 "$L/A-prime-release-close.out"))"
  if dry; then KH pane list >/dev/null; ident_measure A-prime-release-post >/dev/null; echo "release=dry-run-not-measured pane=$pane" >"$f"; return 0; fi
  # positive evidence only: the log must be readable and must show the control pane's instance(s) ending (an empty or unreadable log is
  # never "released")
  local hl seen
  i=0; while :; do
    if hl=$(KXH hnlog 2>/dev/null); then
      left=$(hn_connected_pids /dev/stdin "$SBX" <<<"$hl"); seen=$(hn_instances_since /dev/stdin "$SBX" 0 <<<"$hl" | grep -c " pane=$pane$")
    else left=unreadable-hn-attach-log seen=0; fi
    [ -z "$left" ] && [ "$seen" -ge 1 ] && break
    i=$((i + 1)); [ "$i" -lt "${RELEASE_WAIT_POLLS:-10}" ] || break; sleep "${POLL_S:-3}"
  done
  [ "$seen" -ge 1 ] || left=${left:-"no hn-attach instance of $pane in the log (release unverifiable)"}
  KH pane list >"$L/A-prime-release-panes.json" 2>&1
  # `herdr pane list` -> .result.panes[] with .pane_id (observed live, RUN 1202-1636); any other shape is unreadable, never "not listed"
  listed=$(jq -r --arg p "$pane" '.result.panes | if type == "array" then map(select(.pane_id == $p)) | length else error("shape") end' "$L/A-prime-release-panes.json" 2>/dev/null) || listed=unreadable
  r=$(ident_measure A-prime-release-post)
  i=0; while :; do
    fetch_acks; n1=$(counter_last_n)
    [[ $n0 =~ ^[0-9]+$ && $n1 =~ ^[0-9]+$ ]] && [ "$n1" -gt "$n0" ] && break
    i=$((i + 1)); [ "$i" -lt "${RELEASE_WAIT_POLLS:-10}" ] || break; sleep "${POLL_S:-3}"
  done
  { echo "pane=$pane close=accepted"; echo "connected_after_close=${left//$'\n'/;}"; echo "pane_listed=${listed:-unreadable}"
    echo "identity=$r"; echo "counter_n_before=${n0:-unmeasured} counter_n_after=${n1:-unmeasured}"; } >"$f"
  [ -z "$left" ] || stop "A' release: hn-attach still connected after closing $pane (pid pane: $(tr '\n' ';' <<<"$left")); closing the pane did not release the attachment: owner inspection (no retry)"
  [ "$listed" = 0 ] || stop "A' release: pane $pane still listed or the list was unreadable (${listed:-unreadable})"
  case $r in same) ;; changed) note_identity_change "A' release: identity changed across the control-pane close"; stop "A' release: counter identity changed" ;; *) stop "A' release: identity could not be measured" ;; esac
  [[ $n0 =~ ^[0-9]+$ && $n1 =~ ^[0-9]+$ ]] && [ "$n1" -gt "$n0" ] || stop "A' release: counter did not advance across the close (n ${n0:-?} -> ${n1:-?})"
  echo "verdict=released" >>"$f"; log "A' release: $pane closed; no attachment connected; identity same; counter n $n0 -> $n1"
}
step_ctl() { # A' control: T1..T4a with a MANUAL hn-attach after the restore. Never labeled Fully restored. Ends with a verified release.
  RESTORE_MODE=manual; step_t1 A-prime-T1; step_t2 A-prime-T2; step_t3 A-prime-T3
  herdr_event A-prime-T4a graceful; finish_event A-prime-T4a A-prime-T4a
  RESTORE_MODE=auto
  ctl_release
}
step_t4a() { need_pane; herdr_event D-T4a graceful; finish_event D-T4a D-T4a; }
# Matrix (amended proposal; baseline H_B = 0.9.5): t5a digest-only control H_B->H_B2, t6 rollback H_B2->H_A (0.9.5->0.9.4,
# the source image is H_B2, the same binary as H_B), t5b upgrade H_A->H_B (0.9.4->0.9.5). t6 and t5b are NOT RUN unless H_A is approved.
h_a_ok() { [ "${H_A_APPROVED:-0}" = 1 ] || dry; }
step_t5a() { need_pane; herdr_event D-T5a image "$IMG_HB2"; finish_event D-T5a "D-T5a control digest-only H_B->H_B2"; }
step_t6() {
  need_pane
  h_a_ok || { not_run "D-T6 rollback H_B2->H_A" "H_A (Herdr 0.9.4) is not owner-approved for D1 (H_A_APPROVED!=1)"; echo skipped >"$E/obs/t6-skipped"; return 0; }
  herdr_event D-T6 image "$IMG_HA"; finish_event D-T6 "D-T6 rollback H_B2->H_A"
}
step_t5b() {
  need_pane
  if [ -e "$E/obs/t6-skipped" ] || ! h_a_ok; then not_run "D-T5b upgrade H_A->H_B" "H_A not approved or D-T6 not run (Herdr is not on H_A)"; return 0; fi
  herdr_event D-T5b image "$IMG_HB"; finish_event D-T5b "D-T5b upgrade H_A->H_B"
}
p3_run() { # P3 = an independent attachment source. P3_SOURCE=pod (default): a scratch pod; exec: kubectl exec into the Herdr pod (fallback)
  case ${P3_SOURCE:-pod} in
  exec) KP3 "$1" ;;
  pod)
    [ "$1" = p3tok ] || stop "P3 pod word is fixed in the rendered manifest (p3tok)"
    KW apply -f "$E/rendered/p3-pod.yaml" || stop "p3 pod apply failed"
    K -n "$NS" wait --for=jsonpath='{.status.phase}'=Succeeded pod/p3 --timeout=180s || log "p3 pod did not reach Succeeded (recorded)"
    K -n "$NS" get pod p3 -o jsonpath='{.metadata.uid} {.spec.containers[0].image}{"\n"}' >"$E/obs/p3-pod.txt" 2>&1
    K -n "$NS" logs p3 >"$L/p3.log" 2>&1
    KW -n "$NS" delete pod p3 --wait=true --timeout=60s || log "p3 pod delete failed (cleanup retries)" ;;
  *) stop "bad P3_SOURCE" ;;
  esac
}
step_t7a() {
  need_pane; local tok1=p1tok tok2=p2tok tok3=p3tok sz0 sz1 ta
  KXW ptysize >"$E/obs/t7a-ptysize-before.txt" 2>&1
  # P1 is the writer
  type_when_ready "$P1" "$tok1"
  P2=$(pane_new p2 "$P1"); ta=$(ems); manual_attach "$P2" || stop "D-T7a: hn-attach was not delivered to $P2 (an absent P2 attachment would make its read-only token trivially undelivered)"
  dry || nap 5
  st2=$(pane_lease "$P2" t7a-p2); echo "p2_lease_state=$st2" >"$E/obs/t7a-p2-lease.txt"
  type_readonly_probe "$P2" "$tok2"
  p3_run "$tok3"
  KXW ptysize >"$E/obs/t7a-ptysize-after.txt" 2>&1
  fetch_acks
  # resize by read-only attachments: a SEPARATE observation, not a pass condition
  { echo "before=$(cat "$E/obs/t7a-ptysize-before.txt")"; echo "after=$(cat "$E/obs/t7a-ptysize-after.txt")"; echo "(recorded observation only; not gating)"; } >"$E/obs/resize-observation.txt"
  # ownership: P1's token delivered; P2/P3 tokens NOT delivered
  local own=PASS why=""; ! dry || own=DRY-RUN
  if ! dry; then
    grep -q -F -e "ACK $tok1 " "$E/agent-acks.txt" || { own=FAIL; why="$why;p1-token-not-delivered"; }
    grep -q -F -e "ACK $tok2 " "$E/agent-acks.txt" && { own=FAIL; why="$why;p2-token-delivered"; }
    grep -q -F -e "ACK $tok3 " "$E/agent-acks.txt" && { own=FAIL; why="$why;p3-token-delivered"; }
    [ "$st2" = readonly ] || why="$why;p2-lease-state=$st2(recorded)"
  fi
  # lease handoff: after P1 closes, P2's next keystroke wins and is forwarded (probe with no-ops until ready)
  KH pane close "$P1"
  wait_ready "$P2" t7a-handoff "$(ems)" "${READY_TIMEOUT:-300}" || { own=FAIL; why="$why;handoff-never-ready"; }
  type_when_ready "$P2" p2late; dry || nap 2; fetch_acks
  dry || grep -q -F -e "ACK p2late " "$E/agent-acks.txt" || { own=FAIL; why="$why;handoff-token-not-delivered"; }
  echo "$own $why" >"$E/obs/t7a-ownership.txt"; echo "D-T7a $own" >>"$E/obs/gates.txt"
  record_event D-T7a "$(ident_gate t7a-post)" na not-applicable "input ownership=$own$why; resize observation recorded separately"
  echo "$P2" >"$(panefile p1)"
  stop_rules
}
step_t7b() { # recorded only: a second scripted client types into the same pane
  need_pane; client_start; type_when_ready "$P1" t7bshared; dry || nap 2; fetch_acks
  local d=no; dry || { grep -q -F -e "ACK t7bshared " "$E/agent-acks.txt" && d=yes; }
  echo "shared_lease_token_delivered=$d (expected yes: Herdr has no per-human write lock)" >"$E/obs/t7b.txt"
  record_event "D-T7b (recorded)" "$(ident_gate t7b-post)" na not-applicable "shared lease: $d"
}
step_t4b() { need_pane; herdr_event D-T4b forced; finish_event D-T4b D-T4b; }
step_t8() { # D1 subset of D-T8
  local f=$E/obs/t8-scan.txt
  local rc v; KXH scan >"$f" 2>&1; rc=$?
  # hit -> the existing security STOP; incomplete (or a failed exec) -> STOP as unmeasured; only a complete v2 scan is clean
  dry || { v=$(secret_scan_verdict "$f"); [ "$v" != clean ] || [ "$rc" = 0 ] || v=incomplete
    case $v in hit) echo "see $f" >"$E/obs/secret-hit" ;; clean) : ;; *) echo "see $f (verdict=$v exec_rc=$rc)" >"$E/obs/secret-scan-incomplete" ;; esac; }
  local ep; ep=$(KXH endpoint 2>/dev/null); dry && ep=$GW_ENDPOINT; endpoint_ok "$ep" "$GATEWAY_SVC_DNS" || stop "T8: endpoint $ep refused"
  KXP "$PROBE_HOST" >"$E/obs/t8-egress.txt" 2>&1
  dry || { grep -q blocked "$E/obs/t8-egress.txt" || stop "T8 (vi): external egress from the Herdr pod was not blocked"; }
  sbx_json "$E/obs/t8-sbx.json"
  dry || { [ "$(policy_hash "$E/obs/t8-sbx.json")" = "$(cat "$E/obs/policy-hash-base.txt")" ] || echo changed >"$E/obs/policy-changed"; }
  { echo "i: scan (counts only) -> $f"; echo "ii: not-applicable-D1 (no provider, no placeholders to inspect)"; echo "iii: not-applicable-D1 (no model traffic)"
    echo "iv: policy hash compared with the create-time hash"; echo "v: not-applicable-D1 (blocked-destination probe belongs to D2)"; echo "vi: external egress probe from the Herdr pod -> $E/obs/t8-egress.txt"
    echo "vii: owner-gated (gateway audit per principal, D-4)"; } >"$E/obs/t8-items.txt"
  if d2; then d2_t8_extra; fi   # (ii), (iii), (v) for the real agent; replaces t8-items.txt
  stop_rules
}
step_cleanup() { # no once(): cleanup must be runnable after any STOP, repeatedly
  STEP=cleanup
  cleanup_all; local rc=$?
  [ "$rc" = 0 ] || log "cleanup incomplete rc=$rc: owner inspection required"
  restoration_verdict
  return "$rc"
}
step_report() {
  echo "events:"; [ -r "$E/events.tsv" ] && cat "$E/events.tsv"
  input_account
  echo "universal_automatic_recovery=$(universal_claim)"
  if [ -r "$E/obs/gates.txt" ]; then cat "$E/obs/gates.txt"; fi   # a run without D-T steps (e.g. --net-only) has no gates: not an error
  if d2; then d2_report; fi
}
step_scan0() { once scan0; d2_step_scan0; }   # D2 only: S0 baseline, after herdr and BEFORE the owner creates the provider and key

run_step() {
  STEP=$1
  case $1 in cleanup | report) ;; *) [ ! -e "$E/STOPPED" ] || fail "a previous step stopped: $(cat "$E/STOPPED")" ;; esac
  # nothing past create runs unless the Kata early-stop gate passed in this run
  case $1 in ctl | t1 | t2 | t3 | t4a | t5a | t6 | t5b | t7a | t7b | t4b | t8) kata_gate_passed || fail "the Kata gate has not passed in this run (create)" ;; esac
  if d2; then case $1 in t1 | t2 | t3 | t4a | t5a | t6 | t5b | t7a | t7b | t4b | t8) d2_scan_clean S1b || fail "D2: the S1b scan (ctl) is not clean in this run" ;; esac; fi
  case $1 in scan0) d2 || { echo "scan0 is a D2 step (--stage d2)" >&2; exit 2; } ;; esac
  case $1 in
  pre) step_pre ;; apply) step_apply ;; net) step_net ;; idp) step_idp ;; herdr) step_herdr ;; scan0) step_scan0 ;; create) step_create ;;
  ctl) step_ctl ;; t1) step_t1 D-T1 ;; t2) step_t2 D-T2 ;; t3) step_t3 D-T3 ;; t4a) step_t4a ;; t5a) step_t5a ;; t6) step_t6 ;; t5b) step_t5b ;;
  t7a) step_t7a ;; t7b) step_t7b ;; t4b) step_t4b ;; t8) step_t8 ;; cleanup) step_cleanup ;; report) step_report ;;
  *) echo "unknown step $1" >&2; exit 2 ;;
  esac
}
if [ "$STEP" = all ]; then
  [ "$D1_MODE" != live ] || { echo "'all' is not available in live mode" >&2; exit 2; }
  _all="pre apply net:dns idp net:verify herdr create ctl t1 t2 t3 t4a t5a t6 t5b t7a t7b t4b t8 cleanup report"; if d2; then _all=${_all/herdr create/herdr scan0 create}; fi
  for s in $_all; do
    case $s in net:*) ARG=${s#net:}; run_step net ;; *) run_step "$s" ;; esac; done
else run_step "$STEP"; fi
