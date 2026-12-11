#!/usr/bin/env bash
# Offline tests for e1/owner/owner-approval-precheck-e1.sh (agent-generated; no network, no cluster, no credential).
# A synthetic HOME (so $HOME/.cache/hxd is a fixture), stub kubectl/openshell that only touch a canary file, and the committed HEAD of THIS
# checkout as the record revision: the cases that expect `ok` need a clean checkout under exp-008 and exp-009 (the harness revision rule)
# and are reported SKIP otherwise.
set -uo pipefail
T=$(cd "$(dirname "$(realpath "$0")")" && pwd)
P=$(cd "$T/../../e1/owner" && pwd)/owner-approval-precheck-e1.sh
ROOT=$(cd "$T/../../../.." && pwd)
PASS=0 FAIL=0 SKIP=0
ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; }
skip() { SKIP=$((SKIP + 1)); echo "skip $1"; }
chk() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (want '$2', got '$3')"; fi; }
UVDIR=$(dirname "$(command -v uv)") || { echo "uv not on PATH" >&2; exit 2; }
SC=$(mktemp -d "${TMPDIR:-/tmp}/e1-precheck-test.XXXXXX"); trap 'rm -rf -- "$SC"' EXIT
FH=$SC/home H=$SC/home/.cache/hxd TD=$SC/tmp CAN=$SC/canary
mkdir -p "$H" "$TD" "$SC/bin"; chmod 700 "$H"
for b in kubectl openshell; do printf '#!/bin/sh\necho "%s $*" >>"%s"\nexit 1\n' "$b" "$CAN" >"$SC/bin/$b"; chmod +x "$SC/bin/$b"; done
R=1208-1500
IA=ghcr.io/jlaska/herdrnetes-herdr@sha256:10f5f46bc1073dcceb9cc589a7156c4ea28442ca7571ff8b400f161c05ef0e51
IB=ghcr.io/jlaska/herdrnetes-herdr@sha256:86a908aac3b7edfceb70b07a3aa39aba2ce932201eca472d176f89d4f69985a6
IB2=ghcr.io/jlaska/herdrnetes-herdr@sha256:6fe2af925e8420c0fcbe25fe5e14e28590c28b6c6b6c92558baf7f2bb9ef66c3
Z=ghcr.io/jlaska/herdrnetes-herdr@sha256:$(printf '0%.0s' {1..64})
AIMG=$(sed -n 's/^AGENT_IMG=//p' "$ROOT/experiments/exp-008/stage-d/k8s/sandbox-agent.env")
CIMG=$(sed -n 's/^E1_COUNTER_IMG=//p' "$ROOT/experiments/exp-009/e1/k8s/sandbox-counter-e1.env")
HEAD=$(git -C "$ROOT" rev-parse HEAD)
site() { # site [KEY=value | -KEY ...]: a live-shaped site file (non-placeholder fixture values), then overrides
  local kv
  cat >"$H/site-d1.env" <<EOF
CTX=ctx-test
KUBECTL_BIN=$SC/bin/kubectl
OPENSHELL_BIN=$SC/bin/openshell
PIN_KUBE_SYSTEM_UID=uid-test
D1_WORKSPACE=exp008d
IMG_HA=$IA
IMG_HB=$IB
IMG_HB2=$IB2
GATEWAY_NS=gw-test
GATEWAY_SVC_DNS=gw.gw-test.svc.cluster.local
GATEWAY_POD_LABEL_KEY=app
GATEWAY_POD_LABEL_VALUE=gw
POD_GATEWAY_NAME=gw-test
OIDC_EXPECT_ISSUER=https://idp.test/app/
OIDC_EXPECT_CLIENT_ID=cid
OIDC_EXPECT_AUDIENCE=aud
CRED_SECRET=cred-test
PROBE_HOST=probe.test
LIVE_HERDR_NS=herdr-test
STORAGE_CLASS=sc-test
EOF
  for kv in "$@"; do if [[ $kv == -* ]]; then sed -i "/^${kv#-}=/d" "$H/site-d1.env"; else sed -i "s|^${kv%%=*}=.*|$kv|" "$H/site-d1.env"; fi; done
  chmod 600 "$H/site-d1.env"; }
rec() { # rec [key=value ...]: the record E2 needs for this fixture, then overrides
  local f=$H/owner-approval-e1 kv
  rm -f -- "$f"
  { echo E1-approved-by-owner; echo "run=$R"; echo "revision=$HEAD"; echo context=ctx-test; echo kube_system_uid=uid-test
    echo "site_sha256=$(sha256sum <"$H/site-d1.env" | cut -c1-64)"; echo workspace=exp008d
    echo scope=pre,apply,net,idp,herdr,scan0,create-b,create-a,attach,r1pre,t4a,t5b,t4b,t8,cleanup,final,report; echo events=D-T4a,D-T5b,D-T4b
    echo "img_ha=$(sed -n 's/^IMG_HA=//p' "$H/site-d1.env")"; echo "img_hb=$(sed -n 's/^IMG_HB=//p' "$H/site-d1.env")"; echo "img_hb2=$(sed -n 's/^IMG_HB2=//p' "$H/site-d1.env")"
    echo "agent_img=$AIMG"; echo "counter_img=$CIMG"; echo "provider=exp008d-$R-anthropic"
    echo profile=claude-code-exp008c; echo carry_from=none
    echo d2_owner_checklist_complete=key-revoked,spend-confirmed,authentik-app-password-removed,membership-removed,gateway-generation-checked,t8-vii-counts-recorded,cli-logged-out
    echo budget_usd=2; echo stop_usd=1.60; echo console_cap_usd=5; echo step_sleep=2; echo steps_max=250; echo wall_max_s=21600; echo h_a_approved=1
    echo "sa_sandbox=exp008d-$R-a"; echo sa_role=agent; echo sa_expected_key_form=placeholder; echo sa_expected_exe=/usr/local/bin/claude
    echo "sb_sandbox=exp008d-$R-c"; echo sb_role=counter; echo sb_expected_key_form=absent; echo sb_expected_exe=/usr/bin/bash:/usr/local/bin/counter.sh; } >"$f"
  for kv in "$@"; do sed -i "s|^${kv%%=*}=.*|$kv|" "$f"; done
  chmod 600 "$f"; }
# the live operator environment: CTX, KUBECTL_BIN, OPENSHELL_BIN and D1_WORKSPACE exported, nothing credential-like (env -i)
LIVEENV=(CTX=ctx-test KUBECTL_BIN="$SC/bin/kubectl" OPENSHELL_BIN="$SC/bin/openshell" D1_WORKSPACE=exp008d)
pcx() { env -i HOME="$FH" PATH="$UVDIR:/usr/bin:/bin" TMPDIR="$TD" "$@"; }
pc() { pcx "${LIVEENV[@]}" "$P" "$@" 2>&1 | tail -n 1; }
pcrc() { pcx "${LIVEENV[@]}" "$P" "$@" >/dev/null 2>&1; echo $?; }
pce() { local r=$1; shift; pcx "$@" "$P" "$r" 2>&1 | tail -n 1; }   # pce <RUN> <env assignments...>: a different environment

echo "== owner-approval-precheck-e1.sh"
grep -q -F 'w=$(e1_approval_gate' "$P" && ok "it calls the live gate function e1_approval_gate itself (no re-implementation)" || bad "gate function not called"
grep -q -x '  D1_MODE=live D1_SCOPE=full D_STAGE=e1' "$P" && ok "it runs the harness start-up code in live mode (the live-only refusals apply)" || bad "not live mode"
# start-up fidelity (static): the shell options, readonly declarations and exports of stagee1.sh's start-up (up to e1_bind_load), in order,
# equal those of the pre-check's mirrored block
E1D=$ROOT/experiments/exp-009/e1
# statements: set -/+, readonly/export/declare/typeset (with flags), shopt, umask, trap; at line start or after ; && || { then do else
sseq() { grep -oE '(^|;|&&|\|\||\{|then|do|else)[[:space:]]*(set [-+][a-z]+( [a-z]+)?|(readonly|export|declare|typeset)( -[a-zA-Z]+)*( [A-Za-z_][A-Za-z_0-9]*)+|shopt -[su]( [a-z_]+)+|umask [0-7]+|trap [^;]*)' \
  | sed -E 's/^(;|&&|\|\||\{|then|do|else)?[[:space:]]*//'; }
SQ_S=$(sed -n '/^set -uo pipefail$/,/^e1_bind_load$/p' "$E1D/stagee1.sh" | sseq)
SQ_P=$(sed -n '/# >>> stagee1.sh start-up/,/# <<< stagee1.sh start-up/p' "$P" | sed 's/^  //' | sseq)
chk "stagee1.sh start-up has the expected option/readonly/export sequence" "set -uo pipefail|readonly D1_MODE D1_SCOPE|export D1_MODE D1_SCOPE D_STAGE|export D1_RUNDIR|readonly D_STAGE|export STEP" "$(paste -sd'|' <<<"$SQ_S")"
chk "the pre-check mirrors that sequence in the same order" "$SQ_S" "$SQ_P"
chk "a bad RUN prints the usage and exits 2" 2 "$(pcrc 12-08)"
site
chk "a missing record is refused before anything runs" "approval-precheck: file:owner-approval-e1-missing-or-not-regular" "$(pc $R)"
rec
clean=1
[ -z "$(git -C "$ROOT" status --porcelain --untracked-files=no -- experiments/exp-008 experiments/exp-009)" ] || clean=0
if [ "$clean" = 1 ]; then
  chk "a complete record binding this checkout, the site file, the environment and RUN is ok" "approval-precheck: ok" "$(pc $R)"
  chk "...exit 0" 0 "$(pcrc $R)"
  chk "test hooks in the owner's environment are ignored (same verdict as live)" "approval-precheck: ok" \
    "$(pce $R "${LIVEENV[@]}" D1_TESTING=1 E1_COUNTER_IMG_TEST="$AIMG" SIM=/nonexistent D1_MODE=dry-run STEP=t8)"
else
  skip "positive cases (the checkout has tracked changes under experiments/exp-008 or exp-009; the revision rule refuses it, as live would)"
  chk "a dirty checkout is refused with the harness revision code" "approval-precheck: src:tracked-changes" "$(pc $R | sed 's/-exp009$//')"
fi
echo "-- record bindings (the live reason code)"
for kv in stop_usd=1.80 budget_usd=3 wall_max_s=5400 h_a_approved=0 scope=pre..t8,cleanup,report events=D-T4a,D-T5a,D-T4b sa_role=counter \
  sb_role=agent sa_sandbox=exp008d-$R-c sa_expected_exe=/usr/bin/bash:/usr/local/bin/counter.sh sb_expected_key_form=placeholder \
  context=other kube_system_uid=x img_ha=$IB img_hb2=$IA agent_img=$CIMG counter_img=$AIMG revision=$(printf '1%.0s' {1..40}) \
  site_sha256=$(printf '2%.0s' {1..64}) d2_owner_checklist_complete=key-revoked "provider=exp008d-0101-0101-anthropic" workspace=default; do
  rec "$kv"; chk "record mismatch ${kv%%=*} is refused" "approval-precheck: record:mismatch-${kv%%=*}" "$(pc $R)"
done
echo "-- provider carry-over (record key carry_from; owner decision 2026-12-09)"
CR_=1121-0900
if [ "$clean" = 1 ]; then
  rec carry_from=$CR_ "provider=exp008d-$CR_-anthropic"; chk "carry_from=<other RUN> with provider exp008d-<carry_from>-anthropic is ok (live start-up, bound provider)" "approval-precheck: ok" "$(pc $R)"
fi
rec carry_from=$R "provider=exp008d-$R-anthropic"; chk "carry_from equal to the RUN is refused" "approval-precheck: record:mismatch-carry_from" "$(pc $R)"
rec carry_from=$R "provider=exp008d-$CR_-anthropic"; chk "carry_from equal to the RUN with a carried-style provider is refused" "approval-precheck: record:mismatch-carry_from" "$(pc $R)"
for bad_ in 1121-090 11210900 abc 1121-0900x " 1121-0900" NONE 1121-0900,1122-0900 none1; do
  rec "carry_from=$bad_"; chk "malformed carry_from '$bad_' is refused" "approval-precheck: record:mismatch-carry_from" "$(pc $R)"; done
rec carry_from=$CR_; chk "carry_from=<RUN> with the run's own provider is refused" "approval-precheck: record:mismatch-provider" "$(pc $R)"
rec carry_from=none "provider=exp008d-$CR_-anthropic"; chk "carry_from=none with a carried-style provider is refused" "approval-precheck: record:mismatch-provider" "$(pc $R)"
rec carry_from=$CR_ "provider=exp008d-0101-0101-anthropic"; chk "carry with a provider of a third RUN is refused" "approval-precheck: record:mismatch-provider" "$(pc $R)"
rec; sed -i '/^carry_from=/d' "$H/owner-approval-e1"; chk "a record without carry_from is refused (32 keys are required)" "approval-precheck: record:missing-carry_from" "$(pc $R)"
rec; echo carry_from=none >>"$H/owner-approval-e1"; chk "a duplicated carry_from is refused" "approval-precheck: record:duplicate-carry_from" "$(pc $R)"
rec
# live E2 RUN 1208-1500: the gateway refused the 25- and 23-character names; the offline pre-check names the length, not a generic mismatch
rec "sb_sandbox=exp009e-$R-counter"; chk "an over-long (25-character) counter sandbox name is refused with the length reason" "approval-precheck: record:sandbox-name-too-long-sb_sandbox" "$(pc $R)"
rec "sa_sandbox=exp009e-$R-agent"; chk "an over-long (23-character) agent sandbox name is refused with the length reason" "approval-precheck: record:sandbox-name-too-long-sa_sandbox" "$(pc $R)"
# FIND-109 (live E2 RUN 1208-2000): names that fit the gateway but that the pinned image's hn-attach refuses (hn-attach:34-37) are refused offline
rec "sa_sandbox=e9-$R-a"; chk "the FIND-107 agent name e9-<RUN>-a (hn-attach refuses it) is refused with the attach reason" "approval-precheck: record:sandbox-name-not-attachable-sa_sandbox" "$(pc $R)"
rec "sb_sandbox=e9-$R-c"; chk "the FIND-107 counter name e9-<RUN>-c (hn-attach refuses it) is refused with the attach reason" "approval-precheck: record:sandbox-name-not-attachable-sb_sandbox" "$(pc $R)"
rec "sa_sandbox=exp009e-$R-a"; chk "a 19-character exp009e- name (within the gateway limit, no exp008d- prefix) is refused with the attach reason" "approval-precheck: record:sandbox-name-not-attachable-sa_sandbox" "$(pc $R)"
rec "sb_sandbox=exp008d-$R-C"; chk "a 19-character name with an uppercase character is refused with the attach reason" "approval-precheck: record:sandbox-name-not-attachable-sb_sandbox" "$(pc $R)"
rec "sb_sandbox=exp008d-${R}_c"; chk "a 19-character name with an underscore is refused with the attach reason" "approval-precheck: record:sandbox-name-not-attachable-sb_sandbox" "$(pc $R)"
rec "sa_sandbox=exp008d-$R-a1"; chk "a 20-character valid-charset name is refused by length first" "approval-precheck: record:sandbox-name-too-long-sa_sandbox" "$(pc $R)"
rec; sed -i '/^h_a_approved=/d' "$H/owner-approval-e1"; chk "a record missing a key is refused" "approval-precheck: record:missing-h_a_approved" "$(pc $R)"
rec; echo h_a_approved=1 >>"$H/owner-approval-e1"; chk "a duplicated key is refused" "approval-precheck: record:duplicate-h_a_approved" "$(pc $R)"
rec; echo sc_role=agent >>"$H/owner-approval-e1"; chk "an unknown key (third sandbox slot) is refused" "approval-precheck: record:unknown-key-sc_role" "$(pc $R)"
rec; sed -i 's/$/\r/' "$H/owner-approval-e1"; chk "a CRLF record is refused" "approval-precheck: record:header-or-run-line" "$(pc $R)"
rec; chmod 620 "$H/owner-approval-e1"; chk "a group-writable record is refused (cp -p keeps the mode)" "approval-precheck: record:group-or-world-writable" "$(pc $R)"
rec; chk "a record for another RUN is refused at start-up (live d1_init)" "approval-precheck: record:header-or-run-line" "$(pc 1208-1501)"
rec; mv "$H/owner-approval-e1" "$SC/rec.real"; ln -s "$SC/rec.real" "$H/owner-approval-e1"
chk "a symlinked record is refused" "approval-precheck: file:owner-approval-e1-missing-or-not-regular" "$(pc $R)"; rm -f "$H/owner-approval-e1"
echo "-- live-only start-up refusals (the reviewer's false-ok class)"
site -CRED_SECRET; rec; chk "an unset site parameter is refused as live refuses it" "approval-precheck: site:CRED_SECRET-unset" "$(pc $R)"
site -OIDC_EXPECT_ISSUER; rec; chk "...also for OIDC_EXPECT_ISSUER" "approval-precheck: site:OIDC_EXPECT_ISSUER-unset" "$(pc $R)"
site CRED_SECRET=exp008d-gateway-credential; rec; chk "the placeholder CRED_SECRET is refused" "approval-precheck: site:placeholder-value" "$(pc $R)"
site PROBE_HOST=example.com; rec; chk "the placeholder PROBE_HOST is refused" "approval-precheck: site:placeholder-value" "$(pc $R)"
site OIDC_EXPECT_ISSUER=https://idp.example.invalid/application/o/openshell/; rec; chk "the placeholder OIDC issuer is refused" "approval-precheck: site:placeholder-value" "$(pc $R)"
site IMG_HA=$Z IMG_HB=$Z IMG_HB2=$Z; rec; chk "placeholder (all-zero) Herdr digests are refused even when the record binds them" "approval-precheck: site:placeholder-herdr-digests" "$(pc $R)"
site; rec
chk "CTX/KUBECTL_BIN/OPENSHELL_BIN not exported is refused (live reads them before the site file)" "approval-precheck: env:ctx-kubectl_bin-openshell_bin-must-be-exported" \
  "$(pce $R D1_WORKSPACE=exp008d)"
chk "D1_WORKSPACE not exported is refused" "approval-precheck: env:d1_workspace-must-be-exported-as-exp008d" "$(pce $R CTX=ctx-test KUBECTL_BIN="$SC/bin/kubectl" OPENSHELL_BIN="$SC/bin/openshell")"
# #91: KUBECTL_BIN and OPENSHELL_BIN must be absolute paths to regular executable files (live start-up, e1_cli_bins_ok)
BINC="approval-precheck: env:kubectl_bin-openshell_bin-must-be-absolute-executable-files"
mkdir -p "$SC/binx/dir"; : >"$SC/binx/noexec"; chmod 600 "$SC/binx/noexec"; ln -s "$SC/bin/kubectl" "$SC/binx/lnk"; ln -s "$SC/binx/dir" "$SC/binx/dirlnk"; ln -s "$SC/binx/missing" "$SC/binx/dangling"
for n in KUBECTL_BIN OPENSHELL_BIN; do
  [ "$n" = KUBECTL_BIN ] && o=OPENSHELL_BIN || o=KUBECTL_BIN
  for c in "relative:bin/kubectl" "bare-name:kubectl" "dot-relative:./kubectl" "missing:$SC/binx/missing" "non-executable:$SC/binx/noexec" "directory:$SC/binx/dir" "symlink-to-directory:$SC/binx/dirlnk" "dangling-symlink:$SC/binx/dangling"; do
    chk "$n ${c%%:*} is refused with a named env code" "$BINC" "$(pce $R CTX=ctx-test D1_WORKSPACE=exp008d "$o=$SC/bin/${o%_BIN}" "$n=${c#*:}")"
  done
done
chk "...the other variable is checked too (both bad)" "$BINC" "$(pce $R CTX=ctx-test D1_WORKSPACE=exp008d KUBECTL_BIN=kubectl OPENSHELL_BIN=openshell)"
chk "the refusal prints neither variable's value" 0 "$(pce $R CTX=ctx-test D1_WORKSPACE=exp008d KUBECTL_BIN=SECRETISH-bare OPENSHELL_BIN="$SC/bin/openshell" | grep -c SECRETISH)"
# the site file is sourced after e1_init and can replace the values: the check runs again on what will actually run
for c in "relative:bin/kubectl" "missing:$SC/binx/missing" "directory:$SC/binx/dir"; do
  site "KUBECTL_BIN=${c#*:}"; rec; chk "a site file KUBECTL_BIN ${c%%:*} is refused after the site file" "$BINC" "$(pc $R)"
  site "OPENSHELL_BIN=${c#*:}"; rec; chk "a site file OPENSHELL_BIN ${c%%:*} is refused after the site file" "$BINC" "$(pc $R)"
done
site; rec
if [ "$clean" = 1 ]; then
  site "KUBECTL_BIN=$SC/binx/lnk"; rec; chk "a symlink to an executable file is accepted (resolved)" "approval-precheck: ok" "$(pc $R)"
  site; rec
fi
chk "a leftover IDP_CIDRS export is reported, not unset (live pre would refuse it)" "approval-precheck: env:idp_cidrs-set (accepted only on the idp step; unset it)" "$(pce $R "${LIVEENV[@]}" IDP_CIDRS=192.0.2.1/32)"
chk "a leftover IDP_CIDR export is reported" "approval-precheck: env:idp_cidr-set (accepted only on the idp step; unset it)" "$(pce $R "${LIVEENV[@]}" IDP_CIDR=192.0.2.0/24)"
chk "an HX_D1 export is reported (live would use that directory)" "approval-precheck: env:hx_d1-set (live E2 uses \$HOME/.cache/hxd; unset it)" "$(pce $R "${LIVEENV[@]}" HX_D1=/nonexistent)"
chk "SSH_AUTH_SOCK in the environment is refused" "approval-precheck: env:credential-like-variable-set" "$(pce $R "${LIVEENV[@]}" SSH_AUTH_SOCK=/nonexistent)"
chk "ANTHROPIC_* in the environment is refused" "approval-precheck: env:credential-like-variable-set" "$(pce $R "${LIVEENV[@]}" ANTHROPIC_BASE_URL=x)"
chk "WALL_MAX in the environment is overridden by the D2 overlay, as live (still ok on a clean checkout)" "$( [ "$clean" = 1 ] && echo "approval-precheck: ok" || echo skip)" \
  "$( [ "$clean" = 1 ] && pce $R "${LIVEENV[@]}" WALL_MAX=5400 || echo skip)"
site; echo WALL_MAX=5400 >>"$H/site-d1.env"; rec; chk "a site file that sets WALL_MAX other than 21600 is refused (OD-7)" "approval-precheck: env:wall_max-changed-after-init" "$(pc $R)"
site; echo "# edited after the record" >>"$H/site-d1.env"; chk "a site file changed after the record was written is refused (site sha)" "approval-precheck: record:mismatch-site_sha256" "$(pc $R)"
site; rec; chk "exit 1 on a refused record" 1 "$(rec stop_usd=1.80; pcrc $R)"
echo "-- isolation"
site; rec
pc $R >/dev/null; pc 1208-1501 >/dev/null; rec stop_usd=1.80; pc $R >/dev/null; rec
chk "nothing under the real HX is created by any run (no run-e1 tree)" 0 "$(find "$H" -name 'run-e1' | wc -l | tr -d ' ')"
chk "kubectl and openshell (site-file binaries, stubs) were never invoked" 0 "$( [ -e "$CAN" ] && wc -l <"$CAN" | tr -d ' ' || echo 0)"
chk "the temp HX is removed on exit (success and refusal paths)" 0 "$(find "$TD" -mindepth 1 | wc -l | tr -d ' ')"
out=$(pcx "${LIVEENV[@]}" "$P" $R 2>&1; rec stop_usd=1.80; pcx "${LIVEENV[@]}" "$P" $R 2>&1); rec
leak=0; for v in ctx-test uid-test gw-test cred-test probe.test idp.test herdr-test "$HEAD" sha256:; do [[ $out != *"$v"* ]] || leak=1; done
chk "no record, site-file or environment value is printed" 0 "$leak"
echo "-- start-up fidelity: the same refusals as stagee1.sh --live (stub binaries, separate synthetic HOME; no step runs)"
FH2=$SC/home2 H2=$SC/home2/.cache/hxd TD2=$SC/tmp2
st() { # st: copy the fixture into a second HOME and run stagee1.sh --live <R> pre; prints the exit code (output in $SC/st.out)
  rm -rf -- "$FH2" "$TD2"; mkdir -p "$H2" "$TD2"; chmod 700 "$H2"; cp -p -- "$H/site-d1.env" "$H/owner-approval-e1" "$H2/"
  env -i HOME="$FH2" PATH="$UVDIR:/usr/bin:/bin" TMPDIR="$TD2" KUBECONFIG=/dev/null "${LIVEENV[@]}" "$E1D/stagee1.sh" --live $R pre >"$SC/st.out" 2>&1 </dev/null; echo $?; }
probe() { # probe <dump>: append to the site file a probe that records the shell state the site file is sourced in, then refuses (exit 3)
  cat >>"$H/site-d1.env" <<EOF
{ echo "opts=\$SHELLOPTS"; for _v in D1_MODE D1_SCOPE D_STAGE D1_RUNDIR STEP ARG RUN E1_DIR; do declare -p "\$_v" 2>&1; done; echo "args=\$#:\$*"; export -p | sed -n 's/^declare -[a-zA-Z]* \([A-Za-z_][A-Za-z_0-9]*\).*/\1/p' | grep -v -x -e HX_D1 -e SHLVL -e OLDPWD -e PWD | sort; echo ro:; readonly -p | sed -n 's/^declare -[a-zA-Z]* \([A-Za-z_][A-Za-z_0-9]*\).*/\1/p' | sort; echo fn:; declare -F | sed 's/^declare -[a-z]* //' | grep -v -x -e why -e pc_exit | sort; echo sh:; shopt -p; umask; } >"$1"; exit 3
EOF
}
site; probe "$SC/state.stagee1"; rec; chk "stagee1.sh refuses on the probe site file (exit 3, at the parameter region)" 3 "$(st)"
cp -p -- "$H2/site-d1.env" "$H/site-d1.env"; sed -i "s|$SC/state.stagee1|$SC/state.precheck|" "$H/site-d1.env"; rec
chk "...and so does the pre-check (same stage)" "approval-precheck: params:site-file-refused" "$(pc $R)"
chk "the site file sees the same shell options, start-up variables, positional parameters, exported and readonly names, functions (minus the pre-check's why/pc_exit), shopt and umask" \
  "$(cat "$SC/state.stagee1" 2>/dev/null)" "$(cat "$SC/state.precheck" 2>/dev/null)"
grep -q -x 'opts=.*pipefail.*' "$SC/state.precheck" && grep -q '^declare -rx D1_MODE="live"$' "$SC/state.precheck" && grep -q '^declare -rx D_STAGE="e1"$' "$SC/state.precheck" \
  && grep -q '^declare -rx D1_SCOPE="full"$' "$SC/state.precheck" && grep -q '^declare -x STEP="pre"$' "$SC/state.precheck" \
  && ok "...including pipefail, readonly+exported D1_MODE/D1_SCOPE/D_STAGE and exported STEP" || bad "probe state lacks the stagee1 attributes"
for ov in D1_MODE=dry-run D1_SCOPE=net D_STAGE=d1; do
  site CRED_SECRET=exp008d-gateway-credential; echo "$ov" >>"$H/site-d1.env"; rec
  chk "site file sets ${ov%%=*} (readonly in stagee1) with a placeholder CRED_SECRET: stagee1.sh refuses (exit 2)" 2 "$(st)"
  grep -q 'still has its placeholder value' "$SC/st.out" && ok "...at the live placeholder check" || bad "...stagee1 refused elsewhere: $(grep -o 'refus[a-z]*: [a-z ]*' "$SC/st.out" | head -n 1)"
  chk "...the pre-check gives the same refusal (no false ok)" "approval-precheck: site:placeholder-value" "$(pc $R)"
done
chk "no stub binary was invoked by any stagee1.sh or pre-check run" 0 "$( [ -e "$CAN" ] && wc -l <"$CAN" | tr -d ' ' || echo 0)"
echo "precheck: PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" = 0 ]
