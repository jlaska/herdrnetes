#!/usr/bin/env bash
# EXP-009 E2: OWNER-RUN, OFFLINE pre-check of the E2 startup gates (checklist step B5), BEFORE the owner posts the E2 authorization and before
# any `stagee1.sh --live` step. Agent-generated (#70). It grants nothing and runs no step: no kubectl, openshell, network or credential use.
# It prints only `approval-precheck: ok` or ONE reason code, never a record or site-file value.
#
#   owner-approval-precheck-e1.sh <RUN>        RUN = MMDD-HHMM, the RUN the record binds
#
# Run it in the SAME shell environment you will use for the live steps (the harness takes CTX, KUBECTL_BIN, OPENSHELL_BIN and D1_WORKSPACE
# from the environment at start-up and refuses credential-like variables such as SSH_AUTH_SOCK, ANTHROPIC_*, CLAUDE_*, GH_*), from the
# checkout at the commit the authorization will name (<COMMIT>). Re-run it after any change to the environment, the
# site file, the approval record or HEAD.
#
# Why: under the E2 authorization's global STOP rule a refusal ends the RUN. `stagee1.sh --live` refuses at start-up, before any step, when
# the environment, the site file or the approval record does not satisfy the live gates. This script runs the harness's OWN start-up code in
# live mode, up to and including `e1_approval_gate`, and stops there, with stagee1.sh's shell options, readonly declarations, exports and
# positional parameters in stagee1.sh's order (a site file is sourced in the same shell state as live):
#   lib-e1.sh load; d1_init (live: record header and RUN line, CTX/KUBECTL_BIN/OPENSHELL_BIN set, workspace, credential-like variables);
#   e1_init (live: KUBECTL_BIN and OPENSHELL_BIN absolute paths to regular executable files); the staged1.sh parameter region (site file sourced
#   exactly as live; live-only refusals of unset or placeholder site parameters and of placeholder Herdr digests); the same executable check on
#   the values after the site file; the OD-7 WALL_MAX check (only a site file can change it); e1_approval_gate (revision = HEAD of this checkout and the revision rule,
#   site sha256, context, kube-system pin, images, provider, profile, spend, per-sandbox bindings, D2 checklist attestation).
# Isolation: these functions run no command against a cluster or gateway; in addition the copy runs with KUBECONFIG=/dev/null and a fresh
# 0700 temp HX (holding only same-owner `cp -p -P` copies of the site file and the record, so no operator CLI session), which is removed on
# exit. Nothing under the real $HX is written. Note: like the live harness, it SOURCES the site file.
# Not checked (measured live by `pre` and later steps): the live kube-system UID, cluster reachability, the clean baseline of the workspace,
# the operator CLI session, KUBECTL_BIN/OPENSHELL_BIN versions and hashes, STOPPED or done-* markers left in the real run tree by an
# earlier attempt (the copy starts from a fresh temp tree), and everything after start-up.
# ---- end of usage
set -uo pipefail
RUN=${1:-}
[[ $RUN =~ ^[0-9]{4}-[0-9]{4}$ ]] || { sed -n '2,/^# ---- end of usage/p' "$0" | sed '$d'; exit 2; }
REAL_HX=$HOME/.cache/hxd
E1D=$(cd "$(dirname "$(realpath "$0")")/.." && pwd)   # experiments/exp-009/e1
# per-step inputs and an HX override in the owner's shell would make the live start-up differ: report them (never their values)
[ -z "${IDP_CIDR+x}" ] || { echo "approval-precheck: env:idp_cidr-set (accepted only on the idp step; unset it)"; exit 2; }
[ -z "${IDP_CIDRS+x}" ] || { echo "approval-precheck: env:idp_cidrs-set (accepted only on the idp step; unset it)"; exit 2; }
[ -z "${HX_D1+x}" ] || { echo "approval-precheck: env:hx_d1-set (live E2 uses \$HOME/.cache/hxd; unset it)"; exit 2; }
for f in site-d1.env owner-approval-e1; do
  [ ! -L "$REAL_HX/$f" ] && [ -f "$REAL_HX/$f" ] || { echo "approval-precheck: file:$f-missing-or-not-regular"; exit 2; }
  [ "$(stat -c %u -- "$REAL_HX/$f")" = "$(id -u)" ] || { echo "approval-precheck: file:$f-not-owned-by-you"; exit 2; }
done
T=$(mktemp -d "${TMPDIR:-/tmp}/e1-precheck.XXXXXX") || exit 2
trap 'rm -rf -- "$T"' EXIT
trap 'exit 130' INT TERM HUP   # a signal ends the script; the EXIT trap then removes the temp HX
chmod 700 "$T" || exit 2
mkdir -m 700 "$T/hx" || exit 2
cp -p -P -- "$REAL_HX/site-d1.env" "$REAL_HX/owner-approval-e1" "$T/hx/" || { echo "approval-precheck: file:cannot-stage-copies"; exit 2; }
# The owner's environment (as for the live harness) minus the test hooks, which live never honours. HX_D1 points the harness at the temp
# copy and KUBECONFIG=/dev/null is an extra guard (no step runs): these two exports are the only intended differences from stagee1.sh's
# start-up state. The inner script takes its inputs as positional parameters (no extra exported names) and then sets them to stagee1.sh's.
# shellcheck disable=SC2016  # the inner script is expanded by the inner bash
out=$(env -u D1_TESTING -u E1_COUNTER_IMG_TEST -u D2_TMO_TEST_S -u SIM KUBECONFIG=/dev/null HX_D1="$T/hx" bash -c '
  E1_DIR=$1 PC_ERR=$3; set -- "$2" pre   # stagee1.sh <RUN> pre: its positional parameters while lib-e1.sh is sourced
  # map a start-up refusal (stderr) to a fixed code; key names only, never values
  why() {
    local m; m=$(cat "$PC_ERR" 2>/dev/null)
    case $m in
    *"credential-like variable"*) echo env:credential-like-variable-set ;;
    *"live needs CTX, KUBECTL_BIN, OPENSHELL_BIN"*) echo env:ctx-kubectl_bin-openshell_bin-must-be-exported ;;
    *"fail:cli-bin-not-absolute-executable"*) echo env:kubectl_bin-openshell_bin-must-be-absolute-executable-files ;;
    *"D1_WORKSPACE"*) echo env:d1_workspace-must-be-exported-as-exp008d ;;
    *"live mode requires"*) echo record:header-or-run-line ;;
    *"live mode: "*" must be set explicitly"*) m=${m#*live mode: }; m=${m%% *}; [[ $m =~ ^[A-Z_0-9]+$ ]] || m=key; echo "site:$m-unset" ;;
    *"still has its placeholder value"*) echo site:placeholder-value ;;
    *"placeholder Herdr digests"*) echo site:placeholder-herdr-digests ;;
    *"must not set IDP_CIDRS"*) echo site:sets-idp_cidrs ;;
    *"bad POD_GATEWAY_NAME"*) echo site:bad-pod_gateway_name ;;
    *"uv is required"*) echo env:uv-not-on-path ;;
    *) echo "$1" ;;
    esac; }
  # harness code may `exit` (the parameter region does): the EXIT trap still reports the stage that refused
  PC_STAGE=lib:load-failed PC_DONE=
  pc_exit() { [ -n "$PC_DONE" ] || why "$PC_STAGE"; }
  trap pc_exit EXIT
  # >>> stagee1.sh start-up, statement for statement and in its order (shell options, readonly declarations, exports; tests/e1/precheck.sh
  # compares the sequence and the resulting state). Only the --live mode and the pre step are fixed here; output is redirected for why().
  set -uo pipefail
  D1_MODE=live D1_SCOPE=full D_STAGE=e1
  readonly D1_MODE D1_SCOPE; export D1_MODE D1_SCOPE D_STAGE
  D1_RUNDIR=run-e1; export D1_RUNDIR
  RUN=$1 STEP=$2 ARG=
  . "$E1_DIR/lib-e1.sh" >/dev/null 2>"$PC_ERR" || exit 2
  PC_STAGE=lib:d_stage-changed; [ "$D_STAGE" = e1 ] || exit 2
  readonly D_STAGE
  PC_STAGE=init:d1-refused; d1_init "$RUN" >/dev/null 2>"$PC_ERR" || exit 2
  PC_STAGE=init:e1-refused; e1_init >/dev/null 2>"$PC_ERR" || exit 2
  export STEP
  PC_STAGE=params:region-failed; _p=$(e1_staged1_params 2>"$PC_ERR") || exit 2
  PC_STAGE=params:site-file-refused; eval "$_p" >/dev/null 2>"$PC_ERR" </dev/null || exit 2
  unset _p
  PC_STAGE=init:cli-bins-refused; e1_cli_bins_ok >/dev/null 2>"$PC_ERR" || exit 2   # the site file may have set them (live: stagee1.sh checks again after the parameter region)
  PC_DONE=1
  [ "$WALL_MAX" = "$D2_WALL_MAX" ] || { echo env:wall_max-changed-after-init; exit 2; }
  # <<< stagee1.sh start-up (its live branch continues with e1_approval_gate, below)
  # stagee1.sh then runs e1_bind_load/e1_bind_check; after an ok gate they cannot refuse (the gate already requires every sa_/sb_ key to equal
  # the same e1_bind_want values that e1_bind_check compares against), so they are not repeated here
  w=$(e1_approval_gate 2>/dev/null) && { echo ok; exit 0; }
  echo "${w:-gate:refused-without-reason}"; exit 1' precheck "$E1D" "$RUN" "$T/err" 2>/dev/null </dev/null)
rc=$?
out=$(tail -n 1 <<<"$out")
if [ -z "$out" ]; then out="exited-without-reason-rc-$rc"; elif ! [[ $out =~ ^[A-Za-z0-9_:.,()-]+$ ]]; then out=unprintable-reason; fi
echo "approval-precheck: $out"
[ "$rc" = 0 ] && [ "$out" = ok ] && exit 0
exit 1
