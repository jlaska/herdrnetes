#!/usr/bin/env bash
# EXP-009 Stage E1 driver: two OpenShell sandboxes under one disposable Herdr (09-multi-sandbox.md; issue #79). Agent-generated.
# OFFLINE ONLY: dry-run is the default; stub-exec is tests only; --live is NOT authorized (it needs the owner's review of E1, live approval of
# the implemented allowlist and fresh live authorization, and then reads ONLY $HX/owner-approval-e1).
#
#   stagee1.sh [--dry-run|--stub-exec|--live] <RUN> <step> [arg]        RUN = MMDD-HHMM
#
# Steps, in this order (each single-attempt except cleanup and report):
#   pre apply net dns idp net verify herdr   the D1 steps, unchanged, except that the baseline Herdr image is H_A (design 3.2)
#   scan0      S0 (D2): before the owner creates the run's provider (OC-3b); the provider must not exist yet
#   create-b   S-B, role counter: the D1/EXP-006 counter image, NO provider; Kata gate, identity, PTY, python3 preflight, S1a-counter
#   create-a   S-A, role agent: the D2 agent image and task, exactly one run-bound --provider; same gates, S1a-agent
#   attach     one pane per sandbox (workspace root pane for S-A, a split for S-B); S1b per sandbox; a baseline token per pane
#   r1pre      R1-pre per sandbox (mediated X5 + C-04b logs + validated node-clock window + probe-window ledger), gating
#   t4a t5b t4b   the three events (design 3.2): D-T4a restart on H_A, D-T5b upgrade H_A -> H_B, D-T4b forced deletion on H_B
#   t8         D-T8 per sandbox, gating; S2 once
#   cleanup    both sandboxes (identity-guarded), PVC disappearance, namespace, inventory, the write-once original restoration verdict (D2)
#   final      after the OWNER's provider/profile deletion and BEFORE operator credential revocation and logout (it lists through the operator CLI):
#              the separate READ-ONLY final accounting (nothing is deleted)
#   report     per sandbox first, then the aggregate
#   all        (dry-run/stub-exec only) every step above in order
#
# MUTATION ALLOWLIST: the D1 kubectl forms (KW) unchanged; openshell: two role-bound creates (E1-07), exactly one per role, never a third;
# the D1 identity-guarded delete per recorded sandbox; read-only: get/list, the fixed X5 exec (C-04a) and fixed logs form (C-04b) per recorded
# sandbox, provider/profile listings (C-05); kubectl exec: fixed scripts only, each sandbox's own set against its own pod (E1-11).
set -uo pipefail
E1_DIR=$(cd "$(dirname "$(realpath "$0")")" && pwd)
D1_MODE=dry-run D1_SCOPE=full D_STAGE=e1 _m=0
while :; do
  case ${1:-} in
  --dry-run | --stub-exec | --live) [ "$_m" = 0 ] || { echo "only one mode option" >&2; exit 2; }; _m=1; D1_MODE=${1#--}; shift ;;
  --net-only | --stage) echo "stagee1.sh: $1 is not an E1 option (E1 runs its network preflight under the E1 approval)" >&2; exit 2 ;;
  *) break ;;
  esac
done
readonly D1_MODE D1_SCOPE; export D1_MODE D1_SCOPE D_STAGE   # D_STAGE is made readonly after lib-e1.sh (it sources the D2 files under d2)
D1_RUNDIR=run-e1; export D1_RUNDIR
[ "$#" -ge 2 ] || { echo "usage: stagee1.sh [--dry-run|--stub-exec|--live] <RUN> <step> [arg]" >&2; exit 2; }
RUN=$1 STEP=$2 ARG=${3:-}
case $STEP in net:*) ARG=${STEP#net:}; STEP=net ;; esac
[[ $ARG =~ ^[A-Za-z0-9_-]{0,32}$ ]] || { echo "bad arg" >&2; exit 2; }
case $STEP in cleanup | final | report) unset IDP_CIDRS ;; esac
if [ -n "${IDP_CIDRS+x}" ] && [ "$STEP" != idp ]; then echo "refusing: IDP_CIDRS is accepted only on the 'idp' step (got step '$STEP')" >&2; exit 2; fi
if [ -n "${IDP_CIDRS+x}" ] && [ -n "${IDP_CIDR:-}" ]; then echo "refusing: IDP_CIDR and IDP_CIDRS are mutually exclusive" >&2; exit 2; fi
# shellcheck source=lib-e1.sh
. "$E1_DIR/lib-e1.sh" || exit 2
[ "$D_STAGE" = e1 ] || exit 2
readonly D_STAGE
d1_init "$RUN" || exit 2
e1_init || exit 2
export STEP
# the staged1.sh parameter code (site file, placeholder refusals, defaults), evaluated exactly as staged1.sh runs it (asserted region)
_p=$(e1_staged1_params) || exit 2
eval "$_p" || exit 2
unset _p
# the site file is sourced after e1_init and may set KUBECTL_BIN/OPENSHELL_BIN: the values that will actually run are checked again (live only)
[ "$D1_MODE" != live ] || e1_cli_bins_ok || exit 2
[ "$WALL_MAX" = "$D2_WALL_MAX" ] || { echo "refusing: WALL_MAX changed after init ($WALL_MAX); the OD-7 run-level control is $D2_WALL_MAX s" >&2; exit 2; }
if [ "$D1_MODE" = live ]; then _why=$(e1_approval_gate) || { echo "E1 authorization refused: $_why ($HX/owner-approval-e1)" >&2; exit 2; }; fi
e1_bind_load
_why=$(e1_bind_check)
if [ "$_why" != ok ]; then
  echo "$_why" >"$E/obs/e1-binding-failed"
  case $STEP in cleanup | final | report) echo "E1 binding: $_why (recorded; $STEP still runs)" >&2 ;; *) stop "E1 binding: $_why (approval-bound role, sandbox, expected key form and executable per sandbox)" ;; esac
fi
unset _why

e1_run_step() {
  STEP=$1
  case $1 in cleanup | final | report) ;; *) [ ! -e "$E/STOPPED" ] || fail "a previous step stopped: $(cat "$E/STOPPED")" ;; esac
  case $1 in
  create-a) e1_kata_passed counter || fail "run create-b first (the provider-less counter is created first)" ;;
  attach) e1_kata_passed counter && e1_kata_passed agent || fail "both sandboxes must have passed their Kata gate (create-b, create-a)" ;;
  r1pre) [ -e "$E/done-attach" ] && d2_scan_clean S1b-agent && d2_scan_clean S1b-counter || fail "attach (with clean S1b scans for both sandboxes) has not completed" ;;
  t4a | t5b | t4b | t8)
    e1_kata_passed counter && e1_kata_passed agent && d2_scan_clean S1b-agent && d2_scan_clean S1b-counter || fail "both Kata gates and both S1b scans must be clean"
    dry || { grep -q -x pass "$E/sbx/agent/obs/r1-r1pre.verdict" 2>/dev/null && grep -q -x pass "$E/sbx/counter/obs/r1-r1pre.verdict" 2>/dev/null; } || fail "R1-pre has not passed for both sandboxes" ;;
  esac
  case $1 in t5b) [ -e "$E/done-t4a" ] || fail "run t4a first" ;; t4b) [ -e "$E/done-t5b" ] || fail "run t5b first (D-T4b acts on H_B)" ;; t8) [ -e "$E/done-t4b" ] || fail "run t4b first" ;; esac
  case $1 in
  pre) step_pre; e1_baseline_check ;; apply) step_apply ;; net) step_net ;; idp) step_idp ;; herdr) step_herdr ;;
  scan0) once scan0; e1_step_scan0 ;;
  create-b) e1_step_create counter ;; create-a) e1_step_create agent ;;
  attach) e1_step_attach ;; r1pre) e1_step_r1pre ;;
  t4a) once t4a; e1_event D-T4a graceful ;;
  t5b) once t5b; e1_event D-T5b image "$IMG_HB" ;;
  t4b) once t4b; e1_event D-T4b forced ;;
  t8) e1_step_t8 ;; cleanup) e1_step_cleanup ;; final) e1_step_final ;; report) e1_step_report ;;
  *) echo "unknown E1 step $1" >&2; exit 2 ;;
  esac
}
if [ "$STEP" = all ]; then
  [ "$D1_MODE" != live ] || { echo "'all' is not available in live mode" >&2; exit 2; }
  for s in pre apply net:dns idp net:verify herdr scan0 create-b create-a attach r1pre t4a t5b t4b t8 cleanup report; do
    case $s in net:*) ARG=${s#net:}; e1_run_step net ;; *) e1_run_step "$s" ;; esac
  done
else e1_run_step "$STEP"; fi
