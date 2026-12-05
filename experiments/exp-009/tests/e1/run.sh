#!/usr/bin/env bash
# EXP-009 Stage E1: offline tests (issue #79). No cluster (KUBECONFIG=/dev/null), no gateway, no credential, no model, no network.
# kubectl/openshell are the E1 stubs (tests/e1/stubs: two sandboxes, routed by pod and sandbox name to the unchanged D1/D2 stubs).
# Every case runs under `env -i`.   UPDATE_GOLDEN=1 rewrites tests/e1/golden/dry-all-transcript.txt from this run.
set -uo pipefail
T=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); X9=$(cd "$T/../.." && pwd); E1D=$X9/e1; X8=$(cd "$X9/../exp-008" && pwd); D=$X8/stage-d; T1=$D/tests/d1; T2=$D/tests/d2
SC=$(mktemp -d); if [ "${KEEP_SC:-0}" = 1 ]; then echo "KEEP_SC: $SC"; else trap 'rm -rf "$SC"' EXIT; fi
UVBIN=${UV_BIN_DIR:-/home/linuxbrew/.linuxbrew/bin}
PASS=0 FAIL=0 SKIP=0
ok() { PASS=$((PASS + 1)); echo "ok   $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
skip() { SKIP=$((SKIP + 1)); echo "SKIP $*"; }
chk() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if grep -q -F -e "$2" <<<"$3"; then ok "$1"; else bad "$1: [$2] not in output"; fi; }
hasnt() { if grep -q -F -e "$2" <<<"$3"; then bad "$1: [$2] unexpectedly present"; else ok "$1"; fi; }
RUNID=1128-1200 SA=exp009e-1128-1200-agent SB=exp009e-1128-1200-counter PROV=exp008d-1128-1200-anthropic
AIMG=ghcr.io/jlaska/herdrnetes-exec@sha256:b70f90a6fc045d45cdef4642e00fa188c167b95a976cfac2f7fea73de9ff4f18
CIMG=ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16
IA=ghcr.io/x/ha@sha256:$(printf 'a%.0s' {1..64}) IB=ghcr.io/x/hb@sha256:$(printf 'b%.0s' {1..64}) IB2=ghcr.io/x/hb@sha256:$(printf 'c%.0s' {1..64})
GWFX=$SC/gwfx; env -i PATH="$UVBIN:/usr/bin:/bin" bash "$T1/gwfixture.sh" "$GWFX" openshell.gateway-ns.svc.cluster.local exp008d-gw >/dev/null 2>&1 || { echo "FAIL gateway test fixture"; exit 1; }
SCAN_CLEAN='scan_version 2\nproc_root /proc\nself_pid 7\nproc_pids 5\nproc_hits 0\nproc_hit_fields 0\nproc_unreadable 0\nproc_gone 0\nfiles_with_key_or_jwt /home/herdr 0 ok\nfiles_with_key_or_jwt /run/herdr 0 absent\nfiles_with_key_or_jwt /tmp 0 ok\noidc_token_json 0 ok\nscan_complete 1\n'
READY='attached read-only; retry input after the owner disconnects\nopenshell: input enabled\n$ \n'
OKS='disallowed_host=blocked:PermissionError:13\nanthropic_from_python=blocked:PermissionError:13\n'
GAI='disallowed_host=blocked:gaierror:-3\nanthropic_from_python=blocked:gaierror:-3\n'
k=REAL; RKS="$k-KEY-SHAPE"
n=0
sbxjson() { printf '{"id":"sid-%s","name":"%s","workspace":"exp008d","labels":{"exp008.run":"%s","exp008.stage":"e1","exp009.role":"%s"},"phase":"Ready","exit_code":null,"main_process_started_at_ms":%s}\n' "$1" "$2" "$RUNID" "$3" "$4"; }
newsim() {
  n=$((n + 1)); SIM=$(mktemp -d "$SC/sim.XXXXXX"); HXD=$(mktemp -d "$SC/hx.XXXXXX"); mkdir -p "$SIM/a" "$SIM/b" "$SIM/h" "$HXD/d1-gateway"; cp "$GWFX/in/metadata.json" "$GWFX/in/ca.crt" "$GWFX/in/server.crt" "$HXD/d1-gateway/"
  echo uid-ks >"$SIM/h/ks-uid"; echo "https://openshell.gateway-ns.svc.cluster.local:8080" >"$SIM/h/endpoint"; printf "$SCAN_CLEAN" >"$SIM/h/scan"
  printf "$READY" >"$SIM/h/pane-pwa"; printf "$READY" >"$SIM/h/pane-pwb"; echo 4 >"$SIM/h/rollout-sleep"
  echo absent >"$SIM/a/phase"; echo absent >"$SIM/b/phase"
  sbxjson a "$SA" agent 1000 >"$SIM/a/sbx-json"; sbxjson b "$SB" counter 2000 >"$SIM/b/sbx-json"
  echo 1.0 >"$SIM/a/step-iv"; echo 100000 >"$SIM/a/steps-max"
  printf 'pid=200\nstart=5252\nnonce=b0b0b0b0\nprocstart=5252\n' >"$SIM/b/ident"; touch "$SIM/b/dyn"; echo 100000 >"$SIM/b/clock-offset-ms"
  Ee=$HXD/run-e1/$RUNID/e; }
EI() { local mode=$1; shift
  env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" \
    HX_D1="$HXD" D1_WORKSPACE=exp008d SIM="$SIM" SIM_RUN=$RUNID SIM_SBX_A=$SA SIM_SBX_B=$SB D1_TESTING=1 KUBECTL_BIN="$T/stubs/kubectl" OPENSHELL_BIN="$T/stubs/openshell" \
    CRED_SECRET=cred PIN_KUBE_SYSTEM_UID=uid-ks IMG_HA="$IA" IMG_HB="$IB" IMG_HB2="$IB2" D2_TMO_TEST_S="${D2_TMO_TEST_S:-}" \
    READY_TIMEOUT=2 POLL_S=0.1 NAP_FACTOR=0.02 D2_TRANSCRIPT_POLLS=5 D2_M5_POLLS="${D2_M5_POLLS:-30}" RESTORE_WAIT_POLLS=5 ACK_WAIT_POLLS=5 D1_MODE="$mode" "$@"; }
S() { local mode=$1; shift; EI "$mode" "$E1D/stagee1.sh" "--$mode" "$@"; }
runstep() { S stub-exec $RUNID "$@" >"$SC/step.out" 2>&1 </dev/null; echo $?; }
STOPPED() { cat "$Ee/STOPPED" 2>/dev/null; }
# L1 <mode> <script>: source lib-e1.sh and initialise a run (function-level tests); bindings from the fixed table
L1() { local mode=$1 script=$2; EI "$mode" env D_STAGE=e1 D1_RUNDIR=run-e1 bash -c "set -u; D1_MODE=$mode; . '$E1D/lib-e1.sh' || exit 2; d1_init $RUNID || exit 2; e1_init || exit 2; STEP=test; e1_bind_load; $script"; }
owner_ready() { echo "$PROV" >"$SIM/a/providers"; printf 'ID TYPE\nclaude-code-exp008c agent\n' >"$SIM/a/profiles"; }
# snapshots of a prepared run (sim state + evidence), copied for each case; the copy never inherits the client pid
snap() { rm -rf "$SC/snap-$1"; mkdir -p "$SC/snap-$1"; cp -a "$SIM" "$SC/snap-$1/sim"; cp -a "$HXD" "$SC/snap-$1/hx"; }
from() { n=$((n + 1)); SIM=$(mktemp -u "$SC/sim.XXXXXX"); HXD=$(mktemp -u "$SC/hx.XXXXXX"); cp -a "$SC/snap-$1/sim" "$SIM"; cp -a "$SC/snap-$1/hx" "$HXD"; Ee=$HXD/run-e1/$RUNID/e; rm -f "$Ee/client.pid"; }
gate() { awk -v k="$1" '$1 == k {v = $2} END {print v}' "$Ee/obs/gates.txt" 2>/dev/null; }

echo "== 1. dry-run: E1 golden transcript, nothing executed, nothing refused; D1 and D2 goldens untouched"
newsim; mkdir -p "$SC/bin"; printf '#!/bin/sh\ntouch "%s/EXECUTED"\n' "$SC" >"$SC/bin/kubectl"; cp "$SC/bin/kubectl" "$SC/bin/openshell"; chmod +x "$SC/bin/"*
DRYENV=(env -i HOME="$HOME" PATH="$SC/bin:$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" HX_D1="$HXD" D1_WORKSPACE=exp008d IMG_HA="$IA" IMG_HB="$IB" IMG_HB2="$IB2")
out=$("${DRYENV[@]}" "$E1D/stagee1.sh" $RUNID all 2>&1); rc=$?
chk "dry-run 'all' exits 0" 0 "$rc"
[ ! -e "$SC/EXECUTED" ] && ok "dry-run executed no kubectl or openshell binary (PATH-shadowed with a touch-file)" || bad "dry-run executed a binary"
chk "dry-run: no refused calls" 0 "$(grep -c . "$Ee/refused.log")"
[ -d "$HXD/run-e1/$RUNID" ] && [ ! -d "$HXD/run-d2/$RUNID" ] && [ ! -d "$HXD/run/$RUNID" ] && ok "E1 evidence lives under run-e1/ (never mixed with D1 or D2 runs)" || bad "E1 evidence directory"
if [ "${UPDATE_GOLDEN:-0}" = 1 ]; then cp "$Ee/transcript.txt" "$T/golden/dry-all-transcript.txt"; fi
if diff -u "$T/golden/dry-all-transcript.txt" "$Ee/transcript.txt" >"$SC/golden.diff"; then ok "E1 dry-run argv transcript equals the golden file ($(wc -l <"$Ee/transcript.txt") lines)"; else bad "E1 golden transcript differs"; head -n 20 "$SC/golden.diff"; fi
TX=$(cat "$Ee/transcript.txt")
chk "exactly two sandbox creates" 2 "$(grep -c '^O sandbox create ' <<<"$TX")"
ca=$(grep "^O sandbox create .*--name $SA " <<<"$TX"); cb=$(grep "^O sandbox create .*--name $SB " <<<"$TX")
chk "S-A create carries exactly one --provider" 1 "$(grep -o -- ' --provider ' <<<"$ca" | wc -l)"
has "...the run's provider right after --from <agent image>" "--from $AIMG --provider $PROV --detach" "$ca"
has "...E1 stage and agent role labels" "--label exp008.stage=e1 --label exp009.role=agent --" "$ca"
chk "S-B create carries no --provider" 0 "$(grep -c -- '--provider' <<<"$cb")"
has "...from the counter image, the D1 counter argv, E1 counter labels" "--from $CIMG --detach --tty --restart-policy never --no-auto-providers --label exp008.run=$RUNID --label exp008.stage=e1 --label exp009.role=counter -- /usr/local/bin/counter.sh /sandbox/out" "$cb"
for f in --policy --upload --keep --no-keep --forward --expose --driver-config --editor; do hasnt "no create carries $f" " $f" "$ca$cb"; done
ln() { grep -n -F -e "$1" <<<"$TX" | head -n 1 | cut -d: -f1; }
lb=$(ln "--name $SB "); la=$(ln "--name $SA "); s0=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 1p | cut -d: -f1); s1b=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 2p | cut -d: -f1)
[ "$s0" -lt "$lb" ] && [ "$lb" -lt "$s1b" ] && [ "$s1b" -lt "$la" ] && ok "order: S0, create-b (counter), S1a-counter, create-a (agent)" || bad "create/scan order ($s0 $lb $s1b $la)"
chk "six scans: S0, S1a x2, S1b x2, S2" 6 "$(grep -c '^KXH .*scan_version 2' <<<"$TX")"
sa1b=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 4p | cut -d: -f1); pa=$(ln 'send-text P-agent Remember this codeword')
sb1b=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 5p | cut -d: -f1); pb=$(ln 'send-text P-counter mark e1bbase')
[ "$sa1b" -lt "$pa" ] && ok "S1b-agent precedes the first input typed into the agent pane" || bad "S1b-agent order"
[ "$sb1b" -lt "$pb" ] && [ "$(ln 'send-text P-counter hn-attach')" -lt "$sb1b" ] && ok "S1b-counter follows the counter attachment and precedes its first token" || bad "S1b-counter order"
for s in "$SA" "$SB"; do
  chk "exactly two fixed X5 execs for $s (R1-pre, D-T8)" 2 "$(grep -c "^O sandbox exec --workspace exp008d $s --no-tty --no-login-shell --timeout 60 -- python3 -I -c import os,socket" <<<"$TX")"
  chk "exactly two fixed C-04b logs reads for $s" 2 "$(grep -c -x "O logs --workspace exp008d $s -n 1000 --since 15m" <<<"$TX")"
  chk "exactly one identity-guarded delete for $s" 1 "$(grep -c -x "O sandbox delete --workspace exp008d $s" <<<"$TX")"
done
chk "every exec, logs and delete names one of the two recorded sandboxes" 0 "$(grep -E '^O (sandbox (exec|delete|get)|logs) ' <<<"$TX" | grep -v -E " ($SA|$SB)( |$)" | grep -c .)"
grep -q -F "$IA" "$Ee/rendered/herdr-statefulset.yaml" && ! grep -q -F "$IB" "$Ee/rendered/herdr-statefulset.yaml" && ok "the rendered StatefulSet starts Herdr on H_A (design 3.2)" || bad "baseline image"
chk "exactly one image change, to H_B (D-T5b)" "KW -n herdrnetes-exp008d-$RUNID set image statefulset/herdr herdr=$IB" "$(grep '^KW .*set image' <<<"$TX")"
chk "two Herdr pod deletions (D-T4a graceful, D-T4b forced)" 2 "$(grep -c '^KW .*delete pod herdr-0' <<<"$TX")"
hasnt "no provider/profile mutation" "provider create" "$TX"; hasnt "..." "provider delete" "$TX"; hasnt "..." "profile delete" "$TX"
chk "no forbidden verbs" 0 "$(grep -c 'port-forward\|sandbox forward\|sandbox connect\|server stop\|pane run' <<<"$TX")"
chk "the key prefix never appears literally in the transcript" 0 "$(grep -c 'sk-ant-' "$Ee/transcript.txt")"
has "report: per-sandbox section for S-A" "== sandbox $SA (role agent)" "$out"; has "report: per-sandbox section for S-B" "== sandbox $SB (role counter)" "$out"
[ "$(grep -n "== sandbox $SB" <<<"$out" | cut -d: -f1)" -lt "$(grep -n '== aggregate' <<<"$out" | cut -d: -f1)" ] && ok "report: per-sandbox results precede the aggregate" || bad "report order"
newsim; "${DRYENV[@]/HX_D1=*/HX_D1=$HXD}" "$D/d1/staged1.sh" $RUNID all >/dev/null 2>&1; cmp -s "$T1/golden/dry-all-transcript.txt" "$HXD/run/$RUNID/e/transcript.txt" && ok "D1 dry-run transcript byte-identical to the D1 golden" || bad "D1 golden changed"
newsim; "${DRYENV[@]/HX_D1=*/HX_D1=$HXD}" "$D/d1/staged1.sh" --stage d2 $RUNID all >/dev/null 2>&1; cmp -s "$T2/golden/dry-all-transcript.txt" "$HXD/run-d2/$RUNID/e/transcript.txt" && ok "D2 dry-run transcript byte-identical to the D2 golden" || bad "D2 golden changed"
o=$(EI dry-run "$E1D/stagee1.sh" --stage d2 $RUNID pre 2>&1); chk "E1 refuses --stage" 2 "$?"
o=$(EI dry-run "$E1D/stagee1.sh" --net-only $RUNID pre 2>&1); chk "E1 refuses --net-only" 2 "$?"
o=$(EI dry-run "$E1D/stagee1.sh" $RUNID t7a 2>&1); chk "steps outside the E1 matrix (t7a) are refused" 2 "$?"
o=$(EI dry-run "$E1D/stagee1.sh" --live $RUNID all 2>&1); chk "'all' is never available live (and live needs the E1 record)" 2 "$?"

echo "== 2. loader: D1/D2 reuse, asserted deltas, per-sandbox path rebinding"
newsim; o=$(L1 dry-run 'echo "rebound=$E1_REBOUND_FNS shim=$E1_SHIM_68"; declare -f | grep -c -E "$_E1_PERSBX_RE"; _e1_sub_fn ws_ok "no-such-text" x 1; echo "subrc=$?"; declare -f d1_init | grep -c "run-e1"; declare -f render_all | grep -c "HERDR_IMAGE=\"\$IMG_HA\""; e1_use counter; echo "SBX=$SBX ES=${ES#$E/} wxs=${#WXS[@]} role=$E1_WXS_ROLE"; e1_use agent; echo "SBX=$SBX ES=${ES#$E/} wxs=${#WXS[@]}"' 2>&1)
has "functions with per-sandbox paths were rebound" "rebound=" "$o"; [ "$(sed -n 's/^rebound=\([0-9]*\).*/\1/p' <<<"$o")" -ge 10 ] && ok "  ...at least 10 D1/D2 functions rebound" || bad "  rebound count $(sed -n 1p <<<"$o")"
chk "no loaded function still binds a per-sandbox path to \$E (lint)" 0 "$(sed -n 2p <<<"$o")"
has "an asserted delta that does not match fails the load (drift detection)" "subrc=2" "$o"
chk "d1_init accepts run-e1 (asserted delta)" 1 "$(sed -n 5p <<<"$o")"; chk "render_all renders H_A (asserted delta)" 1 "$(sed -n 6p <<<"$o")"
has "e1_use counter selects S-B, its directory and its own script set" "SBX=$SB ES=sbx/counter wxs=8 role=counter" "$o"
has "e1_use agent selects S-A and the D2 script set plus pycheck" "SBX=$SA ES=sbx/agent wxs=12" "$o"
o=$(L1 dry-run 'a=${E1_WXS_A[agentkey]} b=${E1_WXS_B[agentkey]}; x='"'"'a1=$(tr "\0" "\n" 2>/dev/null <"/proc/$pid/cmdline" | sed -n 2p); case "$x" in /usr/bin/bash) if [ "$a1" = /usr/local/bin/counter.sh ]; then xe=counter; else xe=other; fi ;; "") xe=unreadable ;; *) xe=other ;; esac'"'"'; y='"'"'case "$x" in /usr/local/bin/claude) xe=claude ;; "") xe=unreadable ;; *) xe=other ;; esac'"'"'; r=${b//"$x"/"$y"}; r=${r//f=\/sandbox\/out\/identity;/f=\/sandbox\/c\/launch\/identity;}; [ "$r" = "$a" ] && echo onlytwo; grep -c "/sandbox/out/identity" <<<"$b"; grep -c "counter.sh" <<<"$b"; [ "${E1_WXS_A[probe]}" = "${E1_WXS_B[probe]}" ] && echo sameprobe')
chk "counter C-06a variant differs from the D2 script only in the identity path and the exe class" onlytwo "$(sed -n 1p <<<"$o")"
chk "...reads the counter's identity record" 1 "$(sed -n 2p <<<"$o")"; chk "...binds the counter script as argv[1]" 1 "$(sed -n 3p <<<"$o")"
has "the X5 probe is byte-identical on both sandboxes" sameprobe "$o"
if grep -v '^#' "$X8/../exp-006/exec-image/Containerfile" | grep -q -i python; then bad "repo sources: the counter image installs python"; else ok "repo sources: the pinned counter image (exp-006/exec-image) installs no python3 (debian trixie-slim + tmux, openssh-server, tini, procps)"; fi
grep -q 'python3-minimal' "$X8/../exp-006/exec-image-agent/Containerfile" && grep -q -F 'EXEC_BASE=ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d0' "$X8/../exp-006/exec-image-agent/Containerfile" && ok "repo sources: the agent image adds python3-minimal ON TOP of the counter image, so the counter image lacks it (E2 with this image STOPs at the S-B python3 preflight)" || bad "agent image python3 provenance"
grep -q -F "COUNTER_IMG=$CIMG" "$D/k8s/sandbox-counter.env" && ok "the E1 counter image is the pinned D1/EXP-006 counter (sandbox-counter.env)" || bad "counter image pin"

echo "== 3. E1-05: the approval record (owner-approval-e1; never the D2/D1 record)"
newsim
rec() { # rec <file> [key=value | -key | +line ...]: a correct record, then overrides
  local f=$1; shift
  { echo E1-approved-by-owner; echo run=$RUNID; echo revision=$(printf 'e%.0s' {1..40}); echo context=ctx; echo kube_system_uid=uid-ks; echo site_sha256=$(printf 'f%.0s' {1..64}); echo workspace=exp008d
    echo scope=pre,apply,net,idp,herdr,scan0,create-b,create-a,attach,r1pre,t4a,t5b,t4b,t8,cleanup,report; echo events=D-T4a,D-T5b,D-T4b
    echo img_ha=$IA; echo img_hb=$IB; echo img_hb2=$IB2; echo agent_img=$AIMG; echo counter_img=$CIMG; echo provider=$PROV; echo profile=claude-code-exp008c
    echo budget_usd=2; echo stop_usd=1.60; echo console_cap_usd=5; echo step_sleep=2; echo steps_max=250; echo wall_max_s=21600; echo h_a_approved=1
    echo sa_sandbox=$SA; echo sa_role=agent; echo sa_expected_key_form=placeholder; echo sa_expected_exe=/usr/local/bin/claude
    echo sb_sandbox=$SB; echo sb_role=counter; echo sb_expected_key_form=absent; echo sb_expected_exe=/usr/bin/bash:/usr/local/bin/counter.sh; } >"$f"
  local kv; for kv in "$@"; do if [[ $kv == -* ]]; then sed -i "/^${kv#-}=/d" "$f"; elif [[ $kv == +* ]]; then echo "${kv#+}" >>"$f"; else sed -i "s|^${kv%%=*}=.*|$kv|" "$f"; fi; done
  chmod 600 "$f"; }
ac() { L1 dry-run "CTX=ctx; e1_approval_check '$1' $(printf 'e%.0s' {1..40}) $(printf 'f%.0s' {1..64})" 2>&1 | tail -n 1; }
rec "$SC/a.ok"; chk "a complete, matching E1 record is ok" ok "$(ac "$SC/a.ok")"
chk "the record binds 30 keys" 30 "$(($(grep -c . "$SC/a.ok") - 1))"
for kv in sa_role=counter sb_role=agent sa_expected_key_form=absent sb_expected_key_form=placeholder sa_sandbox=$SB sb_sandbox=$SA sa_expected_exe=/usr/bin/bash:/usr/local/bin/counter.sh \
  sb_expected_exe=/usr/local/bin/claude counter_img=$AIMG agent_img=$CIMG provider=exp008d-0101-0101-anthropic h_a_approved=0 wall_max_s=5400 budget_usd=3 stop_usd=1.80 console_cap_usd=10 \
  events=D-T4a,D-T5a,D-T4b scope=pre..t8,cleanup,report workspace=default run=0101-0101 img_hb=$IA revision=$(printf '1%.0s' {1..40}) site_sha256=$(printf '2%.0s' {1..64}) context=other kube_system_uid=x profile=other step_sleep=45 steps_max=120 img_ha=$IB img_hb2=$IA; do
  rec "$SC/a.x" "$kv"; chk "record mismatch ${kv%%=*}=${kv#*=} is refused" "record:mismatch-${kv%%=*}" "$(ac "$SC/a.x")"; done
rec "$SC/a.x" -sb_expected_key_form; chk "record missing a per-sandbox key is refused" record:missing-sb_expected_key_form "$(ac "$SC/a.x")"
rec "$SC/a.x" +sa_role=agent; chk "record with a duplicated key is refused" record:duplicate-sa_role "$(ac "$SC/a.x")"
rec "$SC/a.x" +sc_role=agent; chk "record naming a third sandbox slot is refused" record:unknown-key-sc_role "$(ac "$SC/a.x")"
rec "$SC/a.x"; sed -i 1s/.*/D2-approved-by-owner/ "$SC/a.x"; chk "a D2 header is not an E1 approval" record:header "$(ac "$SC/a.x")"
rec "$SC/a.x"; chmod 664 "$SC/a.x"; chk "a group-writable record is refused" record:group-or-world-writable "$(ac "$SC/a.x")"
newsim; printf 'D2-approved-by-owner\nrun=%s\n' "$RUNID" >"$HXD/owner-approval-d2"; printf 'D1-approved-by-owner\n%s\n' "$RUNID" >"$HXD/owner-approval-d1"
o=$(EI live env CTX=ctx "$E1D/stagee1.sh" --live $RUNID pre 2>&1); chk "live E1 never accepts owner-approval-d2 or -d1" 2 "$?"; has "...it names the E1 record" "owner-approval-e1" "$o"
LIVEV=(CTX=ctx GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=app GATEWAY_POD_LABEL_VALUE=gw CRED_SECRET=credx PROBE_HOST=probe.test LIVE_HERDR_NS=herdrnetes-exp STORAGE_CLASS=sc POD_GATEWAY_NAME=gwx OIDC_EXPECT_ISSUER=https://idp.test/ OIDC_EXPECT_CLIENT_ID=cid OIDC_EXPECT_AUDIENCE=aud)
newsim; rec "$HXD/owner-approval-e1"; o=$(EI live env "${LIVEV[@]}" "$E1D/stagee1.sh" --live $RUNID pre 2>&1); chk "live E1 with a record that does not bind this checkout/site is refused (exit 2)" 2 "$?"; has "...before any step runs" "E1 authorization refused" "$o"
[ ! -s "$SIM/kubectl-calls" ] && [ ! -s "$SIM/openshell-calls-all" ] && ok "...and nothing reached kubectl or openshell" || bad "a client was called before the E1 authorization"

echo "== 4. E1-06: per-sandbox binding mismatches are named STOPs, end to end, before anything is created"
bindstop() { newsim; printf '%s\n' "$2" >"$HXD/e1-binding-test"; local r; r=$(runstep pre); chk "$1: STOP (exit 3)" 3 "$r"; has "  ...named $3" "$3" "$(STOPPED)"
  [ ! -s "$SIM/openshell-calls-all" ] || ! grep -q 'sandbox create' "$SIM/openshell-calls-all" && ok "  ...no sandbox was created" || bad "  a create happened"; }
bindstop "S-A bound to key form absent" sa_expected_key_form=absent "fail:expected-key-form-not-bound slot=sa"
bindstop "S-B bound to key form placeholder" sb_expected_key_form=placeholder "fail:expected-key-form-not-bound slot=sb"
bindstop "sandbox names swapped between the records" "$(printf 'sa_sandbox=%s\nsb_sandbox=%s' "$SB" "$SA")" "fail:sandbox-name-not-bound slot=sa"
bindstop "wrong role in the S-A record" sa_role=counter "fail:role-mismatch slot=sa"
bindstop "wrong role in the S-B record" sb_role=agent "fail:role-mismatch slot=sb"
bindstop "S-B bound to the agent binary" sb_expected_exe=/usr/local/bin/claude "fail:expected-exe-not-bound slot=sb"
newsim; printf 'sa_expected_key_form=absent\n' >"$HXD/e1-binding-test"; r=$(runstep cleanup); chk "a binding mismatch never blocks cleanup" 0 "$r"
newsim; printf 'sa_expected_key_form=absent\n' >"$HXD/e1-binding-test"; o=$(L1 dry-run 'e1_bind_check'); chk "the test override is ignored outside stub-exec" ok "$o"

echo "== 5. E1-07..E1-11: the role-bound allowlist (refused calls return 97 and are logged)"
refused() { local o rc; o=$(L1 "${2:-dry-run}" "$3; echo RC=\$?; wc -l <\"\$E/refused.log\"" 2>&1); rc=$(sed -n 's/^RC=//p' <<<"$o" | head -n 1)
  if [ "$rc" = 97 ] && [ "$(tail -n 1 <<<"$o")" -ge 1 ] 2>/dev/null; then ok "refused: $1"; else bad "not refused: $1 (rc=$rc) $(tail -n 3 <<<"$o")"; fi; }
allowed() { local o rc; newsim; o=$(L1 "${2:-dry-run}" "$3; echo RC=\$?; wc -l <\"\$E/refused.log\"" 2>&1); rc=$(sed -n 's/^RC=//p' <<<"$o" | head -n 1)
  if [ "$rc" = 0 ] && [ "$(tail -n 1 <<<"$o")" = 0 ]; then ok "allowed: $1"; else bad "not allowed: $1 (rc=$rc) $(tail -n 3 <<<"$o")"; fi; }
CR='O sandbox create --workspace exp008d --name $SBX "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}"'
BA='e1_use agent; e1_build_create agent'; BB='e1_use counter; e1_build_create counter'
newsim
allowed "S-B: the exact counter create (no provider)" dry-run "$BB; $CR"
allowed "S-A: the exact agent create (one run-bound provider)" dry-run "$BA; $CR"
refused "S-B create with a --provider" dry-run "$BB; CREATE_OPTS=(\"\${CREATE_OPTS[@]:0:2}\" --provider \$D2_PROVIDER \"\${CREATE_OPTS[@]:2}\"); $CR"
refused "S-B create from the agent image" dry-run "$BB; CREATE_OPTS[1]=\$AGENT_IMG; $CR"
refused "S-A create without a provider" dry-run "$BA; unset 'CREATE_OPTS[2]' 'CREATE_OPTS[3]'; CREATE_OPTS=(\"\${CREATE_OPTS[@]}\"); $CR"
refused "S-A create with a second --provider" dry-run "$BA; CREATE_OPTS+=(--provider x); $CR"
refused "S-A create naming another run's provider" dry-run "$BA; CREATE_OPTS[3]=exp008d-0101-0101-anthropic; $CR"
refused "S-A create with the provider moved" dry-run "$BA; CREATE_OPTS=(--from \$AGENT_IMG --detach --provider \$D2_PROVIDER --tty --restart-policy never --no-auto-providers --label exp008.run=\$RUN --label exp008.stage=e1 --label exp009.role=agent); $CR"
for role in agent counter; do b=$([ $role = agent ] && echo "$BA" || echo "$BB")
  for f in --driver-config=x --driver-config-json=x --policy=x --upload=x --keep --no-keep --forward=1 --expose=1 --editor=x --provider=x; do
    refused "$role create with $f (even when recorded)" dry-run "$b; CREATE_OPTS+=($f); $CR"; done
  refused "$role create with a changed launch argv" dry-run "$b; LAUNCH_ARGV=(/bin/sh -c true); O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- /bin/sh -c id"
  refused "$role create in another workspace" dry-run "$b; O sandbox create --workspace default --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
  refused "$role create with an unrecorded name" dry-run "$b; O sandbox create --workspace exp008d --name exp009e-$RUNID-third \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
  refused "$role create when this role already created (single attempt)" dry-run "$b; echo sid-x >\"\$ES/created-sandbox-id\"; $CR"
done
refused "S-A argv sent under the S-B name" dry-run "$BA; e1_use counter; O sandbox create --workspace exp008d --name $SB \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "the S-B name while S-A is selected" dry-run "$BB; e1_use agent; O sandbox create --workspace exp008d --name $SB \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "a third create after both sandboxes were created" dry-run "echo sid-a >\"\$E/sbx/agent/created-sandbox-id\"; echo sid-b >\"\$E/sbx/counter/created-sandbox-id\"; $BB; $CR"
refused "S-B create without S0 clean (stub-exec)" stub-exec "$BB; $CR"
refused "S-A create without S1a-counter clean (stub-exec)" stub-exec "echo clean >\"\$E/obs/scan-S0.verdict\"; $BA; $CR"
X5='O sandbox exec --workspace exp008d $SBX "${D2_X5_EXEC_TAIL[@]}" "$D2_X5PY"'
for role in agent counter; do o=$([ $role = agent ] && echo "$SB" || echo "$SA")
  allowed "the fixed X5 exec against $role's own sandbox" dry-run "e1_use $role; $X5"
  allowed "the fixed C-04b logs read of $role's own sandbox" dry-run "e1_use $role; O logs --workspace exp008d \$SBX -n 1000 --since 15m"
  refused "X5 exec naming the other sandbox while $role is selected" dry-run "e1_use $role; O sandbox exec --workspace exp008d $o \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\""
  refused "logs of the other sandbox while $role is selected" dry-run "e1_use $role; O logs --workspace exp008d $o -n 1000 --since 15m"
  refused "logs with another tail ($role)" dry-run "e1_use $role; O logs --workspace exp008d \$SBX -n 2000 --since 15m"
  refused "delete of the other sandbox while $role is selected" dry-run "e1_use $role; O sandbox delete --workspace exp008d $o"
  refused "X5 exec before $role was created (stub-exec identity guard)" stub-exec "e1_use $role; $X5"
done
refused "a sandbox call with no sandbox selected" dry-run "O sandbox get --workspace exp008d \$SBX -o json"
refused "X5 exec against an unrecorded sandbox" dry-run "e1_use agent; O sandbox exec --workspace exp008d exp008d-$RUNID \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\""
refused "KXW with the agent script set while the counter pod is selected" dry-run "e1_use counter; for k in \"\${!E1_WXS_A[@]}\"; do WXS[\$k]=\${E1_WXS_A[\$k]}; done; E1_WXS_ROLE=agent; KXW ident"
refused "an S-A script against the S-B pod (e1_kxw)" dry-run "e1_use counter; e1_kxw agent ident"
refused "an S-B script against the S-A pod (e1_kxw)" dry-run "e1_use agent; e1_kxw counter ident"
refused "an agent-only script (transcript) against the counter pod" dry-run "e1_use counter; KXW transcript"
refused "KXW when both sandboxes record the same workload pod" dry-run "echo wpod-x >\"\$E/sbx/agent/wpod\"; echo wpod-x >\"\$E/sbx/counter/wpod\"; e1_use counter; KXW ident"
refused "KXW with no sandbox selected" dry-run "KXW ident"
allowed "provider and profile listings (unchanged C-05)" dry-run "O provider list --workspace exp008d --names; O profile list --workspace exp008d"

echo "== 6. E1-14: per-sandbox R1 verdicts (expected key form and executable bound per role), replayed evidence"
newsim; XV=$SC/xv
xv() { printf "$3" >"$XV"; L1 dry-run "e1_use $1; e1_x5_verdict '$XV' $2 ${4:-0} \$(e1_expected_form)" 2>/dev/null | tail -n 1; }
xw() { printf "$4" >"$XV"; L1 dry-run "e1_use $1; e1_x5_verdict '$XV' $2 0 $3" 2>/dev/null | tail -n 1; }
xr() { cp "$3" "$XV"; L1 dry-run "e1_use $1; e1_x5_verdict '$XV' $2 0 \$(e1_expected_form)" 2>/dev/null | tail -n 1; }
chk "S-A mediated: placeholder + broker denial passes" pass "$(xv agent sandbox "probe_key_form=placeholder\n$OKS")"
chk "S-B mediated: absent + broker denial passes (provider-less negative control)" pass "$(xv counter sandbox "probe_key_form=absent\n$OKS")"
chk "S-A mediated: absent STOPs (no relaxation for the provider-backed sandbox)" fail:key-form-absent-on-sandbox-path "$(xv agent sandbox "probe_key_form=absent\n$OKS")"
chk "S-B mediated: placeholder STOPs (injection on the provider-less sandbox)" fail:key-form-placeholder-on-sandbox-path-expected-absent "$(xv counter sandbox "probe_key_form=placeholder\n$OKS")"
chk "S-B mediated: absent with DNS-only blockage is NOT a pass (attribution still required)" fail:disallowed_host-blocked-unattributed "$(xv counter sandbox "probe_key_form=absent\n$GAI")"
chk "S-B mediated: other key form" fail:key-form-other-on-sandbox-path "$(xv counter sandbox "probe_key_form=other\n$OKS")"
chk "S-A: REAL-KEY-SHAPE is a secret" secret "$(xv agent sandbox "probe_key_form=$RKS\n$OKS")"
chk "S-B: REAL-KEY-SHAPE is a secret" secret "$(xv counter sandbox "probe_key_form=$RKS\n$OKS")"
chk "S-B: REAL-KEY-SHAPE is a secret even with a failed exec" secret "$(xv counter sandbox "junk\nprobe_key_form=$RKS\n" 1)"
chk "S-B: an exec failure fails (never pass)" fail:exec-rc-1 "$(xv counter sandbox "probe_key_form=absent\n$OKS" 1)"
chk "S-A: a CLI timeout fails" fail:cli-timeout "$(xv agent sandbox "probe_key_form=placeholder\n$OKS" 124)"
chk "S-B: a CLI timeout fails" fail:cli-timeout "$(xv counter sandbox "probe_key_form=absent\n$OKS" 137)"
chk "S-B: an unknown extra line fails" fail:unexpected-line "$(xv counter sandbox "probe_key_form=absent\n${OKS}note=x\n")"
chk "S-B: a duplicated contradictory line fails" fail:disallowed_host-count-2 "$(xv counter sandbox "probe_key_form=absent\n${OKS}disallowed_host=connected\n")"
chk "S-A: a duplicated line fails" fail:disallowed_host-count-2 "$(xv agent sandbox "probe_key_form=placeholder\n${OKS}disallowed_host=blocked:PermissionError:13\n")"
chk "S-B kubectl path: absent passes" pass "$(xv counter kubectl "probe_key_form=absent\n$GAI")"
chk "S-B kubectl path: placeholder STOPs" fail:key-form-placeholder-on-kubectl-path-expected-absent "$(xv counter kubectl "probe_key_form=placeholder\n$GAI")"
chk "S-A kubectl path: absent or placeholder (D2 rule)" pass "$(xv agent kubectl "probe_key_form=absent\n$GAI")"
chk "expected absent requested for S-A is refused" fail:expected-key-form-not-bound "$(xw agent sandbox absent "probe_key_form=absent\n$OKS")"
chk "expected placeholder requested for S-B is refused" fail:expected-key-form-not-bound "$(xw counter sandbox placeholder "probe_key_form=placeholder\n$OKS")"
XE=$X8/stage-c/results/evidence; XE4=$X8/stage-c4/results/evidence; FX=$T2/fixtures
strip() { grep -v '^rc=' "$1" >"$SC/strip.txt"; echo "$SC/strip.txt"; }
for r in "$XE/1125-2153" "$XE/1126-1017" "$XE4/1127-2105"; do
  chk "replay $(basename "$r"): Stage C/C4 mediated output passes S-A" pass "$(xr agent sandbox "$(strip "$r/obs/c0-X5-sandbox.txt")")"
  chk "replay $(basename "$r"): the same (placeholder) output on S-B STOPs" fail:key-form-placeholder-on-sandbox-path-expected-absent "$(xr counter sandbox "$(strip "$r/obs/c0-X5-sandbox.txt")")"
  chk "replay $(basename "$r"): kubectl-path output (absent, DNS) passes S-B's workload boundary" pass "$(xr counter kubectl "$(strip "$r/obs/c0-X5-kubectl.txt")")"
  chk "replay $(basename "$r"): kubectl-path output is not mediated evidence on S-B" fail:disallowed_host-blocked-unattributed "$(xr counter sandbox "$(strip "$r/obs/c0-X5-kubectl.txt")")"
done
chk "replay D2 RUN 1204-0645 kubectl-path output: a correct S-B workload-boundary observation" pass "$(xr counter kubectl "$FX/run-1204-0645-t8-probe-kubectl.txt")"
chk "replay D2 RUN 1204-0645 output on S-A's mediated path STOPs (as D2)" fail:disallowed_host-blocked-unattributed "$(xr agent sandbox "$FX/run-1204-0645-t8-probe-kubectl.txt")"
AKB='agent_pid=200\nagent_exe=counter\nagent_environ=readable\nagent_environ_vars=9\nagent_key_count=0\nagent_key_form=absent\nagent_real_shape_vars=0\nagent_start_before=5252\nagent_start_after=5252\n'
AKA='agent_pid=100\nagent_exe=claude\nagent_environ=readable\nagent_environ_vars=14\nagent_key_count=1\nagent_key_form=placeholder\nagent_real_shape_vars=0\nagent_start_before=4242\nagent_start_after=4242\n'
ak() { printf "$3" >"$XV"; L1 dry-run "printf 'pid=200\nstart=5252\nnonce=x\nprocstart=5252\n' >\"\$E/base-counter\"; printf 'pid=100\nstart=4242\nnonce=x\nprocstart=4242\n' >\"\$E/base-agent\"; e1_use $1; e1_agentkey_verdict '$XV' ${4:-0} \$(e1_expected_form) \"\$E/base-$1\" ${2}" 2>/dev/null | tail -n 1; }
chk "S-B live key form: the counter process, absent, bound to its baseline: pass" pass "$(ak counter counter "$AKB")"
chk "S-A live key form: unchanged D2 rule passes" pass "$(ak agent claude "$AKA")"
chk "S-B: a claude process where the counter must run fails" fail:agent-exe-claude-expected-counter "$(ak counter counter "${AKB/agent_exe=counter/agent_exe=claude}")"
chk "S-B: a placeholder in the counter's environment fails" fail:agent-key-form-placeholder-expected-absent "$(ak counter counter "${AKB/agent_key_count=0\\nagent_key_form=absent/agent_key_count=1\\nagent_key_form=placeholder}")"
chk "S-B: REAL-KEY-SHAPE in the counter's environment is a secret" secret "$(ak counter counter "${AKB/agent_key_form=absent/agent_key_form=$RKS}")"
chk "S-B: a raced pid fails" fail:agent-raced "$(ak counter counter "${AKB/agent_start_after=5252/agent_start_after=5253}")"
chk "S-B: another process than the baseline fails" fail:agent-identity-changed "$(ak counter counter "${AKB//5252/6000}")"
chk "S-B: unreadable environ fails" fail:agent-environ-unreadable "$(ak counter counter "${AKB/agent_environ=readable/agent_environ=unreadable}")"
chk "S-B: a duplicated line fails with the D2 reason" fail:agent_pid-count-2 "$(ak counter counter "${AKB}agent_pid=200\n")"
chk "S-B: an exec failure fails" fail:exec-rc-1 "$(ak counter counter "$AKB" 1)"
chk "S-B: a CLI timeout fails" fail:cli-timeout "$(ak counter counter "$AKB" 124)"
chk "S-A: the counter exe on the agent fails (D2 rule)" fail:agent-exe-counter "$(ak agent claude "${AKA/agent_exe=claude/agent_exe=counter}")"
chk "S-A with the counter exe class requested is refused" fail:expected-exe-not-bound "$(ak agent counter "$AKA")"
chk "S-B with the claude exe class requested is refused" fail:expected-exe-not-bound "$(ak counter claude "$AKB")"

echo "== 7. E1-15: strict node-clock window and the per-sandbox probe-window ledger (function level)"
newsim; PL=$SC/pl; TS=1900000000
pr() { printf '[%s.123] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> %s:443 [reason:%s]\n' "$1" "$2" "${3:-transparent_tcp_policy_denied}"; }
both() { pr "$1" example.com; pr "$1" api.anthropic.com; }
# lv "<check t0 t1 logs-file>..." : run checks in order in ONE sandbox (counter by default); print each verdict and its class
lv() { local role=$1; shift; newsim; L1 dry-run "e1_use $role; $*" 2>/dev/null; }   # a fresh run (and ledger) per case
both $((TS + 2)) >"$PL.1"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null"); chk "a check counts its own records in its own window: pass" pass "$o"
{ both $((TS + 2)); both $((TS + 102)); } >"$PL.2"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.2' 0 $((TS + 100)) $((TS + 104)) /dev/null; d2_policy_verdict '$PL.2' 0 $((TS + 100)) $((TS + 104))")
chk "stale R1-pre records in the D-T8 read (inside the earlier PASSED window) are ignored: pass" pass "$(sed -n 1p <<<"$o")"
chk "...without the ledger the same read would be invalidated (D2 verdict alone)" fail:policy-denial-record-example.com-out-of-window "$(sed -n 2p <<<"$o")"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; v=\$(e1_policy_ledger_verdict t8 '$PL.1' 0 $((TS + 100)) $((TS + 104)) /dev/null); echo \$v; e1_r1_class t8 pass \$v")
chk "stale R1-pre records cannot satisfy D-T8 (no record of its own): unverified" fail:policy-denial-record-missing "$(sed -n 1p <<<"$o")"
chk "...classified UNVERIFIED (log delivery not shown)" unverified "$(sed -n 2p <<<"$o")"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.1' 0 $((TS + 3)) $((TS + 7)) /dev/null")
chk "a D-T8 window overlapping R1-pre (tolerance included) STOPs" fail:policy-denial-window-overlap "$o"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.1' 0 $((TS + 9)) $((TS + 12)) /dev/null")
chk "windows 1 s apart with 2 s tolerance on both sides overlap: STOP" fail:policy-denial-window-overlap "$o"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict r1pre '$PL.1' 0 $((TS + 100)) $((TS + 104)) /dev/null")
chk "a check name is used once per sandbox" fail:policy-denial-window-check-reused "$o"
{ both $((TS + 2)); pr $((TS + 3)) example.com; both $((TS + 102)); } >"$PL.3"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.3' 0 $((TS + 100)) $((TS + 104)) /dev/null; cat \"\$ES/obs/r1-t8-late.txt\"")
chk "a late-arriving record placed (by its own timestamp) in its earlier passed window is not counted for D-T8: pass" pass "$(sed -n 1p <<<"$o")"
has "...and it is noted as a late record of that window (recorded only)" "late record placed in the earlier passed window r1pre" "$o"
{ pr $((TS + 2)) example.com; } >"$PL.4"; { pr $((TS + 2)) example.com; both $((TS + 102)); } >"$PL.5"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.4' 0 $TS $((TS + 4)) /dev/null; e1_policy_ledger_verdict t8 '$PL.5' 0 $((TS + 100)) $((TS + 104)) /dev/null")
chk "an earlier window that FAILED..." fail:policy-denial-record-api.anthropic.com-count-0 "$(sed -n 1p <<<"$o")"
chk "...gives its records no exemption: unexplained" fail:policy-denial-record-example.com-unexplained "$(sed -n 2p <<<"$o")"
{ pr $((TS + 50)) api.anthropic.com; both $((TS + 102)); } >"$PL.6"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.6' 0 $((TS + 100)) $((TS + 104)) /dev/null")
chk "a probe-shaped record in no recorded window is unexplained" fail:policy-denial-record-api.anthropic.com-unexplained "$o"
o=$(lv agent "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_use counter; e1_policy_ledger_verdict r1pre '$PL.2' 0 $((TS + 100)) $((TS + 104)) /dev/null")
chk "windows are per sandbox: S-A's passed window gives S-B's read no exemption" fail:policy-denial-record-example.com-unexplained "$o"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; cut -f1-7 \"\$ES/r1-windows.tsv\"")
chk "the ledger stores check, validated t0_s, t1_s, the 2 s tolerance, the bracket and the verdict" "r1pre	$TS	$((TS + 4))	2	$((TS - 2))	$((TS + 6))	pass" "$o"
cls() { lv counter "printf '$2' >\"\$ES/x\"; v=\$(e1_policy_ledger_verdict r1pre \"\$ES/x\" 0 $TS $((TS + 4)) /dev/null); echo \$v; e1_r1_class r1pre pass \$v" | tr '\n' ' ' | sed 's/ $//'; }
chk "class: empty logs -> unverified" "fail:policy-denial-record-missing unverified" "$(cls x '')"
chk "class: only one destination recorded, nothing conflicting -> unverified" "fail:policy-denial-record-api.anthropic.com-count-0 unverified" "$(cls x "$(pr $((TS + 2)) example.com)\n")"
chk "class: first destination missing but the second conflicting -> attribution failure" "fail:policy-denial-record-example.com-count-0 attribution-failure" "$(cls x "$(pr $((TS + 2)) api.anthropic.com transparent_tcp_identity_unavailable)\n")"
chk "class: a duplicate record -> attribution failure" "fail:policy-denial-record-example.com-count-2 attribution-failure" "$(cls x "$(both $((TS + 2)))\n$(pr $((TS + 3)) example.com)\n")"
chk "class: identity-unavailable (same client errno) -> attribution failure" "fail:policy-denial-record-example.com-conflicting attribution-failure" "$(cls x "$(pr $((TS + 2)) example.com transparent_tcp_identity_unavailable)\n$(pr $((TS + 2)) api.anthropic.com)\n")"
NOWMS=$(( $(date +%s%3N) ))
wp() { lv counter "printf '%b' '$1' >\"\$ES/c0\"; printf '%b' '$2' >\"\$ES/c1\"; both $((NOWMS / 1000)) >\"\$ES/l\"; e1_window_policy r1pre \"\$ES/c0\" ${3:-0} \"\$ES/c1\" ${4:-0} ${5:-$NOWMS} ${6:-$((NOWMS + 900))} \"\$ES/l\" 0 /dev/null"; }
chk "window: valid clocks and bracket pass" pass "$(wp "$NOWMS\n" "$((NOWMS + 500))\n")"
chk "window: a malformed clock read STOPs" fail:policy-denial-window-clock-malformed "$(wp "abc\n" "$((NOWMS + 500))\n")"
chk "window: a CR in a clock read STOPs (never repaired)" fail:policy-denial-window-clock-malformed "$(wp "$NOWMS\r\n" "$((NOWMS + 500))\n")"
chk "window: a two-line clock read STOPs" fail:policy-denial-window-clock-multiline "$(wp "$NOWMS\n$NOWMS\n" "$((NOWMS + 500))\n")"
chk "window: an empty clock read STOPs" fail:policy-denial-window-clock-empty "$(wp "" "$((NOWMS + 500))\n")"
chk "window: a clock read timeout STOPs" fail:policy-denial-window-clock-timeout "$(wp "$NOWMS\n" "$((NOWMS + 500))\n" 0 124)"
chk "window: an implausible clock STOPs" fail:policy-denial-window-clock-implausible "$(wp "1000000000000\n" "1000000000500\n")"
chk "window: a reversed bracket STOPs" fail:policy-denial-window-reversed "$(wp "$((NOWMS + 500))\n" "$NOWMS\n")"
chk "window: a bracket longer than the operator saw (+1 s) STOPs" fail:policy-denial-window-implausible "$(wp "$NOWMS\n" "$((NOWMS + 5000))\n")"
chk "window: a reversed operator clock STOPs" fail:policy-denial-window-operator-clock-reversed "$(wp "$NOWMS\n" "$((NOWMS + 500))\n" 0 0 $((NOWMS + 900)) $NOWMS)"
