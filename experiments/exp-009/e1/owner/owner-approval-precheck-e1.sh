#!/usr/bin/env bash
# EXP-009 E2: OWNER-RUN, OFFLINE pre-check of the approval record $HX/owner-approval-e1 (checklist step B5), BEFORE the owner posts the E2
# authorization and before any `--live` step. Agent-generated (#79/#70). It grants nothing and contacts nothing: no kubectl, no openshell,
# no network, no credential. It never prints record or site-file content, only `approval-precheck: ok` or ONE harness reason code.
#
#   owner-approval-precheck-e1.sh <RUN>        RUN = MMDD-HHMM, the RUN the record binds
#
# Why: under the E2 authorization's global STOP rule a refusal ends the RUN, and the live gate (stagee1.sh --live, any step) refuses a record
# that does not bind this checkout, the site file and the run parameters. This script runs the SAME gate function, `e1_approval_gate` from
# lib-e1.sh, in dry-run mode, so that a typo is found offline.
#
# How: copies $HX/site-d1.env and $HX/owner-approval-e1 (cp -p: same bytes, owner and mode) into a fresh 0700 temp HX, loads lib-e1.sh and
# the site parameters exactly as stagee1.sh does (d1_init, e1_init, the staged1.sh parameter region), then calls e1_approval_gate. The run's
# evidence tree is created only inside the temp HX, which is removed on exit; nothing under the real $HX is written.
#
# Same as live: revision (HEAD of THIS checkout, which must be clean under exp-008 and exp-009, the harness revision rule), site sha256,
# context, kube-system pin, workspace, Herdr/agent/counter digests, provider, profile, spend and OD-7 parameters, the per-sandbox bindings and
# the D2 checklist attestation. Not checked here (live only): the live kube-system UID and everything else `pre` measures. Run it from the
# checkout and at the commit the authorization will name (<COMMIT>); re-run it after any change to the site file, the record or HEAD.
set -uo pipefail
RUN=${1:-}
[[ $RUN =~ ^[0-9]{4}-[0-9]{4}$ ]] || { sed -n '2,19p' "$0"; exit 2; }
REAL_HX=$HOME/.cache/hxd
E1D=$(cd "$(dirname "$(realpath "$0")")/.." && pwd)   # experiments/exp-009/e1
for f in site-d1.env owner-approval-e1; do
  [ ! -L "$REAL_HX/$f" ] && [ -f "$REAL_HX/$f" ] || { echo "approval-precheck: $REAL_HX/$f missing or not a regular file" >&2; exit 2; }
done
T=$(mktemp -d "${TMPDIR:-/tmp}/e1-precheck.XXXXXX") || exit 2
trap 'rm -rf -- "$T"' EXIT
chmod 700 "$T" && mkdir -m 700 "$T/hx" && cp -p -- "$REAL_HX/site-d1.env" "$REAL_HX/owner-approval-e1" "$T/hx/" || { echo "approval-precheck: cannot stage copies" >&2; exit 2; }
# shellcheck disable=SC2016  # expanded by the inner bash
# The owner's own environment (PATH with uv, as for the live harness), minus every test hook and per-step input; KUBECONFIG=/dev/null.
out=$(env -u D1_TESTING -u E1_COUNTER_IMG_TEST -u D2_TMO_TEST_S -u SIM -u IDP_CIDR -u IDP_CIDRS -u D1_MODE -u STEP -u ARG \
  KUBECONFIG=/dev/null HX_D1="$T/hx" D1_WORKSPACE=exp008d D_STAGE=e1 D1_RUNDIR=run-e1 D1_SCOPE=full RUN="$RUN" E1D="$E1D" bash -c '
  set -u; D1_MODE=dry-run; STEP=pre; ARG=
  . "$E1D/lib-e1.sh" >/dev/null 2>&1 || { echo lib:load-failed; exit 2; }
  d1_init "$RUN" >/dev/null 2>&1 || { echo init:d1-failed; exit 2; }
  e1_init >/dev/null 2>&1 || { echo init:e1-failed; exit 2; }
  _p=$(e1_staged1_params) || { echo params:region-failed; exit 2; }
  eval "$_p" >/dev/null 2>&1 || { echo params:site-file-refused; exit 2; }
  why=$(e1_approval_gate) && { echo ok; exit 0; }
  echo "${why:-gate:failed-without-reason}"; exit 1' 2>/dev/null </dev/null)
rc=$?
out=$(tail -n 1 <<<"$out")
if [ -z "$out" ]; then out="exited-without-reason-rc-$rc"; elif ! [[ $out =~ ^[a-z0-9_:.,()-]+$ ]]; then out=unprintable-reason; fi
echo "approval-precheck: $out"
[ "$rc" = 0 ] && [ "$out" = ok ] && exit 0
exit 1
