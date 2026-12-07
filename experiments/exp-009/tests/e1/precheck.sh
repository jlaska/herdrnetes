#!/usr/bin/env bash
# Offline tests for e1/owner/owner-approval-precheck-e1.sh (agent-generated; no network, no cluster, no credential).
# Uses a synthetic HOME (so $HOME/.cache/hxd is a fixture) and the committed HEAD of THIS checkout as the record revision: the positive case
# needs a clean checkout under exp-008 and exp-009 (the harness revision rule) and is reported SKIP otherwise.
set -uo pipefail
T=$(cd "$(dirname "$(realpath "$0")")" && pwd)
P=$(cd "$T/../../e1/owner" && pwd)/owner-approval-precheck-e1.sh
ROOT=$(cd "$T/../../../.." && pwd)
PASS=0 FAIL=0 SKIP=0
ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; }
skip() { SKIP=$((SKIP + 1)); echo "skip $1"; }
chk() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (want '$2', got '$3')"; fi; }
SC=$(mktemp -d "${TMPDIR:-/tmp}/e1-precheck-test.XXXXXX"); trap 'rm -rf -- "$SC"' EXIT
FH=$SC/home H=$SC/home/.cache/hxd TD=$SC/tmp
mkdir -p "$H" "$TD"; chmod 700 "$H"
R=1208-1500
IA=ghcr.io/jlaska/herdrnetes-herdr@sha256:10f5f46bc1073dcceb9cc589a7156c4ea28442ca7571ff8b400f161c05ef0e51
IB=ghcr.io/jlaska/herdrnetes-herdr@sha256:86a908aac3b7edfceb70b07a3aa39aba2ce932201eca472d176f89d4f69985a6
IB2=ghcr.io/jlaska/herdrnetes-herdr@sha256:6fe2af925e8420c0fcbe25fe5e14e28590c28b6c6b6c92558baf7f2bb9ef66c3
AIMG=$(sed -n 's/^AGENT_IMG=//p' "$ROOT/experiments/exp-008/stage-d/k8s/sandbox-agent.env")
CIMG=$(sed -n 's/^E1_COUNTER_IMG=//p' "$ROOT/experiments/exp-009/e1/k8s/sandbox-counter-e1.env")
HEAD=$(git -C "$ROOT" rev-parse HEAD)
site() {
  cat >"$H/site-d1.env" <<EOF
CTX=ctx-test
KUBECTL_BIN=/usr/bin/true
OPENSHELL_BIN=/usr/bin/true
PIN_KUBE_SYSTEM_UID=uid-test
D1_WORKSPACE=exp008d
IMG_HA=$IA
IMG_HB=$IB
IMG_HB2=$IB2
GATEWAY_NS=gw-ns
GATEWAY_SVC_DNS=gw.gw-ns.svc.cluster.local
GATEWAY_POD_LABEL_KEY=app
GATEWAY_POD_LABEL_VALUE=gw
POD_GATEWAY_NAME=gw
OIDC_EXPECT_ISSUER=https://idp.example.invalid/app/
OIDC_EXPECT_CLIENT_ID=cid
OIDC_EXPECT_AUDIENCE=aud
CRED_SECRET=cred
PROBE_HOST=example.invalid
LIVE_HERDR_NS=herdr
STORAGE_CLASS=sc
EOF
  chmod 600 "$H/site-d1.env"; }
rec() { # rec [key=value ...]: the record E2 needs for this fixture, then overrides
  local f=$H/owner-approval-e1 kv
  { echo E1-approved-by-owner; echo "run=$R"; echo "revision=$HEAD"; echo context=ctx-test; echo kube_system_uid=uid-test
    echo "site_sha256=$(sha256sum <"$H/site-d1.env" | cut -c1-64)"; echo workspace=exp008d
    echo scope=pre,apply,net,idp,herdr,scan0,create-b,create-a,attach,r1pre,t4a,t5b,t4b,t8,cleanup,final,report; echo events=D-T4a,D-T5b,D-T4b
    echo "img_ha=$IA"; echo "img_hb=$IB"; echo "img_hb2=$IB2"; echo "agent_img=$AIMG"; echo "counter_img=$CIMG"; echo "provider=exp008d-$R-anthropic"
    echo profile=claude-code-exp008c
    echo d2_owner_checklist_complete=key-revoked,spend-confirmed,authentik-app-password-removed,membership-removed,gateway-generation-checked,t8-vii-counts-recorded,cli-logged-out
    echo budget_usd=2; echo stop_usd=1.60; echo console_cap_usd=5; echo step_sleep=2; echo steps_max=250; echo wall_max_s=21600; echo h_a_approved=1
    echo "sa_sandbox=exp009e-$R-agent"; echo sa_role=agent; echo sa_expected_key_form=placeholder; echo sa_expected_exe=/usr/local/bin/claude
    echo "sb_sandbox=exp009e-$R-counter"; echo sb_role=counter; echo sb_expected_key_form=absent; echo sb_expected_exe=/usr/bin/bash:/usr/local/bin/counter.sh; } >"$f"
  for kv in "$@"; do sed -i "s|^${kv%%=*}=.*|$kv|" "$f"; done
  chmod 600 "$f"; }
pc() { HOME="$FH" TMPDIR="$TD" "$P" "$@" 2>&1 | tail -n 1; }
pcrc() { HOME="$FH" TMPDIR="$TD" "$P" "$@" >/dev/null 2>&1; echo $?; }

echo "== owner-approval-precheck-e1.sh"
[ "$(grep -c -E '\b(kubectl|openshell|curl|wget|skopeo|podman|docker) ' "$P" | tr -d ' ')" = 0 ] && ok "the script invokes no cluster, gateway, network or registry client" || bad "the script names a cluster/network client"
grep -q -F 'why=$(e1_approval_gate)' "$P" && ok "it calls the live gate function e1_approval_gate itself (no re-implementation)" || bad "gate function not called"
chk "a bad RUN prints the usage and exits 2" 2 "$(pcrc 12-08)"
site
chk "a missing record is refused before anything runs" 2 "$(pcrc $R)"
rec
clean=1
[ -z "$(git -C "$ROOT" status --porcelain --untracked-files=no -- experiments/exp-008 experiments/exp-009)" ] || clean=0
if [ "$clean" = 1 ]; then
  chk "a complete record binding this checkout, the site file and RUN is ok" "approval-precheck: ok" "$(pc $R)"
  chk "...exit 0" 0 "$(pcrc $R)"
else
  skip "positive case (the checkout has tracked changes under experiments/exp-008 or exp-009; the revision rule refuses it, as live would)"
  chk "a dirty checkout is refused with the harness revision code" "approval-precheck: src:tracked-changes" "$(pc $R | sed 's/-exp009$//')"
fi
for kv in stop_usd=1.80 wall_max_s=5400 sa_role=counter sb_expected_key_form=placeholder context=other kube_system_uid=x counter_img=$AIMG \
  revision=$(printf '1%.0s' {1..40}) site_sha256=$(printf '2%.0s' {1..64}) d2_owner_checklist_complete=key-revoked "provider=exp008d-0101-0101-anthropic"; do
  rec "$kv"; chk "record mismatch ${kv%%=*} is refused with the live reason code" "approval-precheck: record:mismatch-${kv%%=*}" "$(pc $R)"
done
rec; chk "a record for another RUN is refused (run mismatch)" "approval-precheck: record:mismatch-run" "$(pc 1208-1501)"
rec; sed -i '/^h_a_approved=/d' "$H/owner-approval-e1"; chk "a record missing a key is refused" "approval-precheck: record:missing-h_a_approved" "$(pc $R)"
rec; chmod 620 "$H/owner-approval-e1"; chk "a group-writable record is refused (cp -p keeps the mode)" "approval-precheck: record:group-or-world-writable" "$(pc $R)"
rec; site; echo "# edited after the record" >>"$H/site-d1.env"; chk "a site file changed after the record was written is refused (site sha)" "approval-precheck: record:mismatch-site_sha256" "$(pc $R)"
site; rec; chk "exit 1 on a refused record" 1 "$(rec stop_usd=1.80; pcrc $R)"
rec
before=$(cd "$H" && find . -printf '%p %m %s %T@\n' | sort | sha256sum)
pc $R >/dev/null; pc 1208-1501 >/dev/null
after=$(cd "$H" && find . -printf '%p %m %s %T@\n' | sort | sha256sum)
chk "nothing under the real HX is created or changed (no run-e1 tree)" "$before" "$after"
chk "the temp HX is removed on exit" 0 "$(find "$TD" -mindepth 1 | wc -l | tr -d ' ')"
out=$(HOME="$FH" TMPDIR="$TD" "$P" $R 2>&1); [[ $out != *ctx-test* && $out != *uid-test* && $out != *gw-ns* ]] && ok "no record or site-file value is printed" || bad "a value leaked into the output"
echo "precheck: PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" = 0 ]
