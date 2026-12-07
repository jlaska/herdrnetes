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
    echo profile=claude-code-exp008c
    echo d2_owner_checklist_complete=key-revoked,spend-confirmed,authentik-app-password-removed,membership-removed,gateway-generation-checked,t8-vii-counts-recorded,cli-logged-out
    echo budget_usd=2; echo stop_usd=1.60; echo console_cap_usd=5; echo step_sleep=2; echo steps_max=250; echo wall_max_s=21600; echo h_a_approved=1
    echo "sa_sandbox=exp009e-$R-agent"; echo sa_role=agent; echo sa_expected_key_form=placeholder; echo sa_expected_exe=/usr/local/bin/claude
    echo "sb_sandbox=exp009e-$R-counter"; echo sb_role=counter; echo sb_expected_key_form=absent; echo sb_expected_exe=/usr/bin/bash:/usr/local/bin/counter.sh; } >"$f"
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
grep -q -x '  set -u; RUN=$PC_RUN; D1_MODE=live; STEP=pre; ARG=' "$P" && ok "it runs the harness start-up code in live mode (the live-only refusals apply)" || bad "not live mode"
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
  sb_role=agent sa_sandbox=exp009e-$R-counter sa_expected_exe=/usr/bin/bash:/usr/local/bin/counter.sh sb_expected_key_form=placeholder \
  context=other kube_system_uid=x img_ha=$IB img_hb2=$IA agent_img=$CIMG counter_img=$AIMG revision=$(printf '1%.0s' {1..40}) \
  site_sha256=$(printf '2%.0s' {1..64}) d2_owner_checklist_complete=key-revoked "provider=exp008d-0101-0101-anthropic" workspace=default; do
  rec "$kv"; chk "record mismatch ${kv%%=*} is refused" "approval-precheck: record:mismatch-${kv%%=*}" "$(pc $R)"
done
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
echo "precheck: PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" = 0 ]
