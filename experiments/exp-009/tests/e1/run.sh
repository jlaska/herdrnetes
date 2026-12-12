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
RUNID=1128-1200 SA=exp008d-1128-1200-a SB=exp008d-1128-1200-c PROV=exp008d-1128-1200-anthropic
AIMG=ghcr.io/jlaska/herdrnetes-exec@sha256:b70f90a6fc045d45cdef4642e00fa188c167b95a976cfac2f7fea73de9ff4f18
CIMG=ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16   # EXP-006 (refused for S-B, OD-9f)
PHIMG=ghcr.io/jlaska/herdrnetes-exec@sha256:0000000000000000000000000000000000000000000000000000000000000000      # the former placeholder (still refused)
PUBIMG=ghcr.io/jlaska/herdrnetes-exec@sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c   # the validated published exp009-counter-py1 (revalidated by run 47888419080), pinned in e1/k8s/sandbox-counter-e1.env
TIMG=ghcr.io/jlaska/herdrnetes-exec@sha256:$(printf 'd%.0s' {1..64})                                             # a fake well-formed digest (tests only)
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
  echo uid-ks >"$SIM/h/ks-uid"; echo namespace/kube-system >"$SIM/h/ns-list"; echo "https://openshell.gateway-ns.svc.cluster.local:8080" >"$SIM/h/endpoint"; printf "$SCAN_CLEAN" >"$SIM/h/scan"
  printf "$READY" >"$SIM/h/pane-pwa"; printf "$READY" >"$SIM/h/pane-pwb"; echo 4 >"$SIM/h/rollout-sleep"
  echo absent >"$SIM/a/phase"; echo absent >"$SIM/b/phase"
  sbxjson a "$SA" agent 1000 >"$SIM/a/sbx-json"; sbxjson b "$SB" counter 2000 >"$SIM/b/sbx-json"
  echo 1.0 >"$SIM/a/step-iv"; echo 100000 >"$SIM/a/steps-max"
  printf 'pid=200\nstart=5252\nnonce=b0b0b0b0\nprocstart=5252\n' >"$SIM/b/ident"; touch "$SIM/b/dyn"; echo 100000 >"$SIM/b/clock-offset-ms"
  Ee=$HXD/run-e1/$RUNID/e; }
EI() { local mode=$1; shift
  env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" \
    HX_D1="$HXD" D1_WORKSPACE=exp008d SIM="$SIM" SIM_RUN=$RUNID SIM_SBX_A=$SA SIM_SBX_B=$SB D1_TESTING=1 KUBECTL_BIN="$T/stubs/kubectl" OPENSHELL_BIN="$T/stubs/openshell" \
    CRED_SECRET=cred PIN_KUBE_SYSTEM_UID=uid-ks IMG_HA="$IA" IMG_HB="$IB" IMG_HB2="$IB2" D2_TMO_TEST_S="${D2_TMO_TEST_S:-}" E1_COUNTER_IMG_TEST="${E1_COUNTER_IMG_TEST-$TIMG}" \
    READY_TIMEOUT=2 POLL_S=0.1 NAP_FACTOR="${E1_NAPF:-0.02}" D2_TRANSCRIPT_POLLS=5 D2_M5_POLLS="${D2_M5_POLLS:-30}" RESTORE_WAIT_POLLS=5 ACK_WAIT_POLLS=5 D1_MODE="$mode" "$@"; }
S() { local mode=$1; shift; EI "$mode" "$E1D/stagee1.sh" "--$mode" "$@"; }
runstep() { S stub-exec $RUNID "$@" >"$SC/step.out" 2>&1 </dev/null; echo $?; }
STOPPED() { cat "$Ee/STOPPED" 2>/dev/null; }
# L1 <mode> <script>: source lib-e1.sh and initialise a run (function-level tests); bindings from the fixed table
L1() { local mode=$1 script=$2; EI "$mode" env D_STAGE=e1 D1_RUNDIR=run-e1 bash -c "set -u; D1_MODE=$mode; . '$E1D/lib-e1.sh' || exit 2; d1_init $RUNID || exit 2; e1_init || exit 2; STEP=test; e1_bind_load; $script"; }
owner_ready() { echo "$PROV" >"$SIM/a/providers"; printf 'ID TYPE\nclaude-code-exp008c agent\n' >"$SIM/a/profiles"; }
# snapshots of a prepared run (sim state + evidence), copied for each case; the copy never inherits the client pid
snap() { rm -rf "$SC/snap-$1"; mkdir -p "$SC/snap-$1"; cp -a "$SIM" "$SC/snap-$1/sim"; cp -a "$HXD" "$SC/snap-$1/hx"; }
# The simulated agent catches up to the wall clock on every read (one step per step-iv). A copy taken from an old snapshot would otherwise
# replay the whole gap at once and run past the D2 task size (250 steps: M3 task-exhausted), so the copy restarts the agent's step clock now.
from() { n=$((n + 1)); SIM=$(mktemp -u "$SC/sim.XXXXXX"); HXD=$(mktemp -u "$SC/hx.XXXXXX"); cp -a "$SC/snap-$1/sim" "$SIM"; cp -a "$SC/snap-$1/hx" "$HXD"; Ee=$HXD/run-e1/$RUNID/e; rm -f "$Ee/client.pid"
  [ ! -s "$SIM/a/agent-state.json" ] || python3 -I -c 'import json, sys, time; p = sys.argv[1]; s = json.load(open(p)); s["last"] = time.time() - 0.5; json.dump(s, open(p, "w"))' "$SIM/a/agent-state.json"; }
gate() { awk -v k="$1" '$1 == k {v = ($2 == "AGGREGATE" ? $3 : $2)} END {print v}' "$Ee/obs/gates.txt" 2>/dev/null; }

echo "== 1. dry-run: E1 golden transcript, nothing executed, nothing refused; D1 and D2 goldens untouched"
newsim; mkdir -p "$SC/bin"; printf '#!/bin/sh\ntouch "%s/EXECUTED"\n' "$SC" >"$SC/bin/kubectl"; cp "$SC/bin/kubectl" "$SC/bin/openshell"; chmod +x "$SC/bin/"*
DRYENV=(env -i HOME="$HOME" PATH="$SC/bin:$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" HX_D1="$HXD" D1_WORKSPACE=exp008d IMG_HA="$IA" IMG_HB="$IB" IMG_HB2="$IB2")
DRYHX=$HXD   # the HX_D1 the dry-run env above points at (section 12 re-uses it for other RUN values)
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
has "...from the E1 counter image (the pinned published digest in a dry run), the D1 counter argv, E1 counter labels" "--from $PUBIMG --detach --tty --restart-policy never --no-auto-providers --label exp008.run=$RUNID --label exp008.stage=e1 --label exp009.role=counter -- /usr/local/bin/counter.sh /sandbox/out" "$cb"
for f in --policy --upload --keep --no-keep --forward --expose --driver-config --editor; do hasnt "no create carries $f" " $f" "$ca$cb"; done
lnum() { grep -n -F -e "$1" <<<"$TX" | head -n 1 | cut -d: -f1; }
lb=$(lnum "--name $SB "); la=$(lnum "--name $SA "); s0=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 1p | cut -d: -f1); s1b=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 2p | cut -d: -f1)
[ "$s0" -lt "$lb" ] && [ "$lb" -lt "$s1b" ] && [ "$s1b" -lt "$la" ] && ok "order: S0, create-b (counter), S1a-counter, create-a (agent)" || bad "create/scan order ($s0 $lb $s1b $la)"
chk "six scans: S0, S1a x2, S1b x2, S2" 6 "$(grep -c '^KXH .*scan_version 2' <<<"$TX")"
sa1b=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 4p | cut -d: -f1); pa=$(lnum 'send-text P-agent Remember this codeword')
sb1b=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 5p | cut -d: -f1); pb=$(lnum 'send-text P-counter mark e1bbase')
[ "$sa1b" -lt "$pa" ] && ok "S1b-agent precedes the first input typed into the agent pane" || bad "S1b-agent order"
[ "$sb1b" -lt "$pb" ] && [ "$(lnum 'send-text P-counter hn-attach')" -lt "$sb1b" ] && ok "S1b-counter follows the counter attachment and precedes its first token" || bad "S1b-counter order"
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
chk "the key prefix never appears literally in the transcript" 0 "$(grep -c 'sk-''ant-' "$Ee/transcript.txt")"
has "report: per-sandbox section for S-A" "== sandbox $SA (role agent)" "$out"; has "report: per-sandbox section for S-B" "== sandbox $SB (role counter)" "$out"
[ "$(grep -n "== sandbox $SB" <<<"$out" | cut -d: -f1)" -lt "$(grep -n '== aggregate' <<<"$out" | cut -d: -f1)" ] && ok "report: per-sandbox results precede the aggregate" || bad "report order"
newsim; "${DRYENV[@]/HX_D1=*/HX_D1=$HXD}" "$D/d1/staged1.sh" $RUNID all >/dev/null 2>&1; cmp -s "$T1/golden/dry-all-transcript.txt" "$HXD/run/$RUNID/e/transcript.txt" && ok "D1 dry-run transcript byte-identical to the D1 golden" || bad "D1 golden changed"
newsim; "${DRYENV[@]/HX_D1=*/HX_D1=$HXD}" "$D/d1/staged1.sh" --stage d2 $RUNID all >/dev/null 2>&1; cmp -s "$T2/golden/dry-all-transcript.txt" "$HXD/run-d2/$RUNID/e/transcript.txt" && ok "D2 dry-run transcript byte-identical to the D2 golden" || bad "D2 golden changed"
o=$(EI dry-run "$E1D/stagee1.sh" --stage d2 $RUNID pre 2>&1); chk "E1 refuses --stage" 2 "$?"
o=$(EI dry-run "$E1D/stagee1.sh" --net-only $RUNID pre 2>&1); chk "E1 refuses --net-only" 2 "$?"
o=$(EI dry-run "$E1D/stagee1.sh" $RUNID t7a 2>&1); chk "steps outside the E1 matrix (t7a) are refused" 2 "$?"
o=$(EI dry-run "$E1D/stagee1.sh" --live $RUNID all 2>&1); chk "'all' is never available live (and live needs the E1 record)" 2 "$?"

echo "== 2. loader: D1/D2 reuse, asserted deltas, per-sandbox path rebinding"
newsim; o=$(L1 dry-run 'echo "rebound=$E1_REBOUND_FNS"; declare -f | grep -c -E "$_E1_PERSBX_RE"; _e1_sub_fn ws_ok "no-such-text" x 1; echo "subrc=$?"; declare -f d1_init | grep -c "run-e1"; declare -f render_all | grep -c "HERDR_IMAGE=\"\$IMG_HA\""; e1_use counter; echo "SBX=$SBX ES=${ES#$E/} wxs=${#WXS[@]} role=$E1_WXS_ROLE"; e1_use agent; echo "SBX=$SBX ES=${ES#$E/} wxs=${#WXS[@]}"' 2>&1)
chk "38 D1/D2 functions carry per-sandbox paths and were rebound" rebound=38 "$(sed -n 1p <<<"$o")"
REBOUND_PIN='KXW WPOD _d2_O_create _d2_O_exec _d2_O_logs agent_ack_line cleanup_all counter_last_n d1_O d1_type_readonly_probe d1x_KXW d1x_fetch_acks d1x_sbx_discover d1x_sbx_identity_guard d1x_type_when_ready d1x_verify_ack d2_init d2_probe_text d2_replay_check d2_t8_extra d2_wl_skew d2x_fetch_acks d2x_type_when_ready fetch_acks herdr_event ident_gate ident_measure input_account kata_runtime_check need_id probe_noop sbx_discover sbx_identity_guard step_create step_t7a step_t7b type_when_ready wpod_ok'
UNSET_PIN='H _d2_wrap build_create create_args ctl_release d1_restoration_verdict d1_type_readonly_probe d2_after_gate d2_before_probe d2_create_post d2_replay_check d2_report d2_t2_before_close d2_t2_progress d2_t8_extra finish_event h_a_ok herdr_event hn_instances_since kata_gate_passed need_id need_pane not_run p3_run resume_argv_check scan_render step_cleanup step_create step_ctl step_report step_scan0 step_t1 step_t2 step_t3 step_t4a step_t4b step_t5a step_t5b step_t6 step_t7a step_t7b step_t8 t1_record ticks_in_window type_readonly_probe'
o2=$(L1 dry-run 'echo "R:$E1_REBOUND_LIST"; echo "U:$E1_UNSET"; bad=; for f in $E1_REBOUND_LIST; do o=${E1_ORIG[$f]} p=${E1_PATCHED[$f]}; [ "${p//\$ES\//\$E/}" = "$o" ] || bad="$bad $f:not-only-ES"; [ "$(grep -o -F "\$ES/" <<<"$p" | wc -l)" = "$(grep -o -E "$_E1_PERSBX_RE" <<<"$o" | wc -l)" ] || bad="$bad $f:count"; done; echo "EQ:${bad:-ok}"; ov=; for f in $E1_REBOUND_LIST; do declare -F $f >/dev/null || continue; [ "$(declare -f $f)" = "${E1_PATCHED[$f]}" ] || ov="$ov $f"; done; echo "OV:$ov"; for f in step_create step_t8 herdr_event d2_t8_extra kata_gate_passed finish_event; do declare -F $f >/dev/null && echo "STILL:$f"; done; echo END' 2>&1)
chk "pinned list of rebound functions" " $REBOUND_PIN" "$(sed -n 's/^R://p' <<<"$o2")"
chk "each rebound function differs from its loaded text ONLY by \$E/<f> -> \$ES/<f> (count-checked)" ok "$(sed -n 's/^EQ://p' <<<"$o2")"
chk "rebound functions still in use are the rebound text, except the five E1 overrides" " KXW fetch_acks sbx_discover sbx_identity_guard type_when_ready" "$(sed -n 's/^OV://p' <<<"$o2")"
chk "pinned list of unreached D1/D2 definitions that the loader unsets" " $UNSET_PIN" "$(sed -n 's/^U://p' <<<"$o2")"
hasnt "single-sandbox steps and helpers are gone (a call fails loudly)" "STILL:" "$o2"
o2=$(L1 dry-run 'step_create 2>&1; echo "rc=$?"'); has "  ...calling one is an error" "command not found" "$o2"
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
grep -q -F "COUNTER_IMG=$CIMG" "$D/k8s/sandbox-counter.env" && ok "the historical EXP-006 counter pin in exp-008 sandbox-counter.env is unchanged (OD-9f)" || bad "historical counter pin changed"
chk "the E1 counter image comes from E1's own env file, pinned to the validated published digest (OD-9f)" "E1_COUNTER_IMG=$PUBIMG" "$(grep '^E1_COUNTER_IMG=' "$E1D/k8s/sandbox-counter-e1.env")"
grep -q -i 'PLACEHOLDER' "$E1D/k8s/sandbox-counter-e1.env" && bad "  ...the file still marks a placeholder" || ok "  ...no placeholder marking remains"
grep -q -F 'SOURCE_SHA d7cfc4d73e39da554f26a2d8bcb6764807f699c1' "$E1D/k8s/sandbox-counter-e1.env" && grep -q -F 'run 47888419080' "$E1D/k8s/sandbox-counter-e1.env" && grep -q -F 'run 47838397641' "$E1D/k8s/sandbox-counter-e1.env" && grep -q -F 'FIND-105' "$E1D/k8s/sandbox-counter-e1.env" && grep -q -F 'SOURCE_SHA 0b448042cf796bb3e3c17a9594872bdd2c985098' "$E1D/k8s/sandbox-counter-e1.env" && ok "  ...and it records the publication source, the failed publication run, FIND-105 and the revalidation run and validator source" || bad "  ...publication provenance not recorded"
newsim; o=$(E1_COUNTER_IMG_TEST= L1 dry-run 'echo "img=$COUNTER_IMG"; e1_counter_img_verdict "$COUNTER_IMG"' 2>&1)
chk "OD-9f: without test injection the loader reads the pinned digest" "img=$PUBIMG" "$(grep '^img=' <<<"$o")"; chk "  ...and the counter image verdict accepts it" ok "$(tail -n 1 <<<"$o")"
newsim; o=$(EI dry-run env D_STAGE=e1 D1_RUNDIR=run-e1 bash -c ". '$E1D/lib-e1.sh' || exit 2; d1_init $RUNID || exit 2; e1_init || exit 2; for x in '$PHIMG' 'ghcr.io/jlaska/herdrnetes-exec:exp009-counter-py1' '$CIMG' '$AIMG' 'docker.io/x/y@sha256:$(printf 'e%.0s' {1..64})' '$TIMG'; do e1_counter_img_verdict \"\$x\"; done" 2>&1)
chk "counter image verdicts: placeholder, tag-only, EXP-006 digest, agent image, other registry, a published-form digest" "fail:counter-image-placeholder fail:counter-image-tag-only fail:counter-image-exp006-digest-without-python3 fail:counter-image-is-the-agent-image fail:counter-image-malformed ok" "$(tr '\n' ' ' <<<"$o" | sed 's/ $//')"

echo "== 3. E1-05: the approval record (owner-approval-e1; never the D2/D1 record)"
newsim
rec() { # rec <file> [key=value | -key | +line ...]: a correct record, then overrides
  local f=$1; shift
  { echo E1-approved-by-owner; echo run=$RUNID; echo revision=$(printf 'e%.0s' {1..40}); echo context=ctx; echo kube_system_uid=uid-ks; echo site_sha256=$(printf 'f%.0s' {1..64}); echo workspace=exp008d
    echo scope=pre,apply,net,idp,herdr,scan0,create-b,create-a,attach,r1pre,t4a,t5b,t4b,t8,cleanup,final,report; echo events=D-T4a,D-T5b,D-T4b
    echo img_ha=$IA; echo img_hb=$IB; echo img_hb2=$IB2; echo agent_img=$AIMG; echo counter_img=$TIMG; echo provider=$PROV; echo profile=claude-code-exp008c; echo carry_from=none
    echo d2_owner_checklist_complete=key-revoked,spend-confirmed,authentik-app-password-removed,membership-removed,gateway-generation-checked,t8-vii-counts-recorded,cli-logged-out
    echo budget_usd=2; echo stop_usd=1.60; echo console_cap_usd=5; echo step_sleep=2; echo steps_max=250; echo wall_max_s=21600; echo h_a_approved=1
    echo sa_sandbox=$SA; echo sa_role=agent; echo sa_expected_key_form=placeholder; echo sa_expected_exe=/usr/local/bin/claude
    echo sb_sandbox=$SB; echo sb_role=counter; echo sb_expected_key_form=absent; echo sb_expected_exe=/usr/bin/bash:/usr/local/bin/counter.sh; } >"$f"
  local kv; for kv in "$@"; do if [[ $kv == -* ]]; then sed -i "/^${kv#-}=/d" "$f"; elif [[ $kv == +* ]]; then echo "${kv#+}" >>"$f"; else sed -i "s|^${kv%%=*}=.*|$kv|" "$f"; fi; done
  chmod 600 "$f"; }
ac() { L1 dry-run "CTX=ctx; e1_approval_check '$1' $(printf 'e%.0s' {1..40}) $(printf 'f%.0s' {1..64})" 2>&1 | tail -n 1; }
rec "$SC/a.ok"; chk "a complete, matching E1 record is ok" ok "$(ac "$SC/a.ok")"
chk "the record binds 32 keys (31 + carry_from)" 32 "$(($(grep -c . "$SC/a.ok") - 1))"
rec "$SC/a.x" -d2_owner_checklist_complete; chk "OD-9g (b): a record without the D2 owner checklist attestation is refused" record:missing-d2_owner_checklist_complete "$(ac "$SC/a.x")"
rec "$SC/a.x" d2_owner_checklist_complete=key-revoked,spend-confirmed; chk "OD-9g (b): a partial attestation is refused" record:mismatch-d2_owner_checklist_complete "$(ac "$SC/a.x")"
rec "$SC/a.x" counter_img=$PHIMG; chk "OD-9f: a record binding the placeholder digest is refused (it does not match the bound image)" record:mismatch-counter_img "$(ac "$SC/a.x")"
rec "$SC/a.x" counter_img=$PHIMG; chk "OD-9f: with the former placeholder in the env file (injected) the record is refused whatever it says" record:counter-image-placeholder "$(E1_COUNTER_IMG_TEST=$PHIMG ac "$SC/a.x")"
rec "$SC/a.x" counter_img=$CIMG; chk "OD-9f: the EXP-006 digest in the env file is refused" record:counter-image-exp006-digest-without-python3 "$(E1_COUNTER_IMG_TEST=$CIMG ac "$SC/a.x")"
for kv in sa_role=counter sb_role=agent sa_expected_key_form=absent sb_expected_key_form=placeholder sa_sandbox=$SB sb_sandbox=$SA sa_expected_exe=/usr/bin/bash:/usr/local/bin/counter.sh \
  sb_expected_exe=/usr/local/bin/claude counter_img=$CIMG agent_img=$TIMG provider=exp008d-0101-0101-anthropic h_a_approved=0 wall_max_s=5400 budget_usd=3 stop_usd=1.80 console_cap_usd=10 \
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
# refused <label> <mode> <script> <reason substring>: rc 97, a logged refusal, and the refusal names the expected reason (review S7)
refused() { local o rc; newsim; o=$(L1 "${2:-dry-run}" "$3; echo RC=\$?; echo \"LAST=\$(tail -n 1 \"\$E/refused.log\")\"; wc -l <\"\$E/refused.log\"" 2>&1); rc=$(sed -n 's/^RC=//p' <<<"$o" | head -n 1)
  if [ "$rc" = 97 ] && [ "$(tail -n 1 <<<"$o")" -ge 1 ] 2>/dev/null && grep -q -F -e "$4" <<<"$(sed -n 's/^LAST=//p' <<<"$o")"; then ok "refused: $1 [$4]"; else bad "not refused as expected: $1 (rc=$rc, want [$4]) $(grep '^LAST=' <<<"$o" | cut -c1-200)"; fi; }
allowed() { local o rc; newsim; o=$(L1 "${2:-dry-run}" "$3; echo RC=\$?; wc -l <\"\$E/refused.log\"" 2>&1); rc=$(sed -n 's/^RC=//p' <<<"$o" | head -n 1)
  if [ "$rc" = 0 ] && [ "$(tail -n 1 <<<"$o")" = 0 ]; then ok "allowed: $1"; else bad "not allowed: $1 (rc=$rc) $(tail -n 3 <<<"$o")"; fi; }
CR='O sandbox create --workspace exp008d --name $SBX "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}"'
BA='e1_use agent; e1_build_create agent'; BB='e1_use counter; e1_build_create counter'
newsim
allowed "S-B: the exact counter create (no provider)" dry-run "$BB; $CR"
allowed "S-A: the exact agent create (one run-bound provider)" dry-run "$BA; $CR"
refused "S-B create with a --provider" dry-run "$BB; CREATE_OPTS=(\"\${CREATE_OPTS[@]:0:2}\" --provider \$D2_PROVIDER \"\${CREATE_OPTS[@]:2}\"); $CR" "counter: --from <counter image> and no --provider"
refused "S-B create from the agent image" dry-run "$BB; CREATE_OPTS[1]=\$AGENT_IMG; $CR" "counter: --from <counter image> and no --provider"
refused "S-A create without a provider" dry-run "$BA; unset 'CREATE_OPTS[2]' 'CREATE_OPTS[3]'; CREATE_OPTS=(\"\${CREATE_OPTS[@]}\"); $CR" "agent: exactly one run-bound --provider"
refused "S-A create with a second --provider" dry-run "$BA; CREATE_OPTS+=(--provider x); $CR" "agent: exactly one run-bound --provider"
refused "S-A create naming another run's provider" dry-run "$BA; CREATE_OPTS[3]=exp008d-0101-0101-anthropic; $CR" "agent: exactly one run-bound --provider"
refused "S-A create with the provider moved" dry-run "$BA; CREATE_OPTS=(--from \$AGENT_IMG --detach --provider \$D2_PROVIDER --tty --restart-policy never --no-auto-providers --label exp008.run=\$RUN --label exp008.stage=e1 --label exp009.role=agent); $CR" "agent: exactly one run-bound --provider"
for role in agent counter; do b=$([ $role = agent ] && echo "$BA" || echo "$BB")
  for f in --driver-config=x --driver-config-json=x --policy=x --upload=x --keep --no-keep --forward=1 --expose=1 --editor=x --provider=x; do
    refused "$role create with $f (even when recorded)" dry-run "$b; CREATE_OPTS+=($f); $CR" "($role: $f)"; done
  refused "$role create with a changed launch argv" dry-run "$b; LAUNCH_ARGV=(/bin/sh -c true); O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- /bin/sh -c id" "recorded argv"
  refused "$role create in another workspace" dry-run "$b; O sandbox create --workspace default --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\"" "workspace: arguments 3-4"
  refused "$role create with an unrecorded name" dry-run "$b; O sandbox create --workspace exp008d --name exp008d-$RUNID-t \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\"" "neither recorded E1 sandbox"
  refused "$role create when this role already created (single attempt)" dry-run "$b; echo sid-x >\"\$ES/created-sandbox-id\"; $CR" "already created by this run"
done
refused "S-A argv sent under the S-B name" dry-run "$BA; e1_use counter; O sandbox create --workspace exp008d --name $SB \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\"" "the recorded argv is for 'agent'"
refused "the S-B name while S-A is selected" dry-run "$BB; e1_use agent; O sandbox create --workspace exp008d --name $SB \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\"" "while sandbox 'agent' is selected"
refused "a third create after both sandboxes were created" dry-run "echo sid-a >\"\$E/sbx/agent/created-sandbox-id\"; echo sid-b >\"\$E/sbx/counter/created-sandbox-id\"; $BB; $CR" "a third sandbox create"
refused "S-B create without S0 clean (stub-exec)" stub-exec "$BB; $CR" "S0 baseline scan is not clean"
refused "S-A create without S1a-counter clean (stub-exec)" stub-exec "echo clean >\"\$E/obs/scan-S0.verdict\"; $BA; $CR" "S1a-counter scan is not clean"
X5='O sandbox exec --workspace exp008d $SBX "${D2_X5_EXEC_TAIL[@]}" "$D2_X5PY"'
for role in agent counter; do o=$([ $role = agent ] && echo "$SB" || echo "$SA")
  allowed "the fixed X5 exec against $role's own sandbox" dry-run "e1_use $role; $X5"
  allowed "the fixed C-04b logs read of $role's own sandbox" dry-run "e1_use $role; O logs --workspace exp008d \$SBX -n 1000 --since 15m"
  refused "X5 exec naming the other sandbox while $role is selected" dry-run "e1_use $role; O sandbox exec --workspace exp008d $o \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\"" "differs from the fixed X5 probe form"
  refused "logs of the other sandbox while $role is selected" dry-run "e1_use $role; O logs --workspace exp008d $o -n 1000 --since 15m" "differs from the fixed form"
  refused "logs with another tail ($role)" dry-run "e1_use $role; O logs --workspace exp008d \$SBX -n 2000 --since 15m" "differs from the fixed form"
  refused "delete of the other sandbox while $role is selected" dry-run "e1_use $role; O sandbox delete --workspace exp008d $o" "only this run's sandbox name"
  refused "X5 exec before $role was created (stub-exec identity guard)" stub-exec "e1_use $role; $X5" "no sandbox created by this run"
done
refused "a sandbox call with no sandbox selected" dry-run "O sandbox get --workspace exp008d \$SBX -o json" "no E1 sandbox selected"
refused "X5 exec against an unrecorded sandbox" dry-run "e1_use agent; O sandbox exec --workspace exp008d exp008d-$RUNID \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\"" "differs from the fixed X5 probe form"
refused "KXW with the agent script set while the counter pod is selected" dry-run "e1_use counter; for k in \"\${!E1_WXS_A[@]}\"; do WXS[\$k]=\${E1_WXS_A[\$k]}; done; E1_WXS_ROLE=agent; KXW ident" "is not the selected sandbox 'counter'"
refused "an S-A script against the S-B pod (e1_kxw)" dry-run "e1_use counter; e1_kxw agent ident" "script of role 'agent' against the 'counter' workload pod"
refused "an S-B script against the S-A pod (e1_kxw)" dry-run "e1_use agent; e1_kxw counter ident" "script of role 'counter' against the 'agent' workload pod"
refused "an agent-only script (transcript) against the counter pod" dry-run "e1_use counter; KXW transcript" "unknown script"
refused "KXW when both sandboxes record the same workload pod" dry-run "echo wpod-x >\"\$E/sbx/agent/wpod\"; echo wpod-x >\"\$E/sbx/counter/wpod\"; e1_use counter; KXW ident" "both sandboxes record the same workload pod"
refused "KXW with no sandbox selected" dry-run "KXW ident" "is not the selected sandbox"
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
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.1' 0 $((TS + 5)) $((TS + 8)) /dev/null")
chk "windows 1 s apart overlap once the 2 s tolerance is added on both sides: STOP" fail:policy-denial-window-overlap "$o"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.1' 0 $((TS + 9)) $((TS + 12)) /dev/null")
chk "windows 5 s apart do not overlap (the earlier records are ignored; nothing of its own: unverified)" fail:policy-denial-record-missing "$o"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict r1pre '$PL.1' 0 $((TS + 100)) $((TS + 104)) /dev/null")
chk "a check name is used once per sandbox" fail:policy-denial-window-check-reused "$o"
{ both $((TS + 2)); pr $((TS + 3)) example.com; both $((TS + 102)); } >"$PL.3"
o=$(lv counter "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.3' 0 $((TS + 100)) $((TS + 104)) /dev/null")
chk "a late-arriving extra denial placed (by its own timestamp) in the earlier passed window is not exempt: unexplained" fail:policy-denial-record-example.com-unexplained "$o"
# review B1 repros (rv/p1, p2): only the earlier window's own satisfying records, as a multiset, are exempt
alw() { printf '[%s.123] [sandbox] [OCSF ] [ocsf] NET:OPEN [INFO] ALLOWED /usr/bin/python3.11(0) -> %s:443 [policy:x]\n' "$1" "$2"; }
{ both $((TS + 2)); alw $((TS + 2)) example.com; both $((TS + 102)); } >"$PL.b1"
o=$(lv agent "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.b1' 0 $((TS + 100)) $((TS + 104)) /dev/null")
chk "B1: an ALLOWED python3 record inside the earlier passed window is not exempt: conflicting" fail:policy-denial-record-example.com-conflicting "$o"
{ both $((TS + 2)); pr $((TS + 2)) example.com identity_unavailable; both $((TS + 102)); } >"$PL.b2"
o=$(lv agent "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.b2' 0 $((TS + 100)) $((TS + 104)) /dev/null")
chk "B1: another-reason denial inside the earlier passed window is not exempt: conflicting" fail:policy-denial-record-example.com-conflicting "$o"
{ both $((TS + 2)); pr $((TS + 2)) example.com; both $((TS + 102)); } >"$PL.b3"
o=$(lv agent "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.b3' 0 $((TS + 100)) $((TS + 104)) /dev/null")
chk "B1: an exact duplicate of the satisfying record exempts only once (multiset): unexplained" fail:policy-denial-record-example.com-unexplained "$o"
{ both $((TS + 2)); both $((TS + 102)); both $((TS + 202)); } >"$PL.b4"
o=$(lv agent "e1_policy_ledger_verdict r1pre '$PL.1' 0 $TS $((TS + 4)) /dev/null >/dev/null; e1_policy_ledger_verdict t8 '$PL.2' 0 $((TS + 100)) $((TS + 104)) /dev/null >/dev/null; e1_policy_ledger_verdict t9 '$PL.b4' 0 $((TS + 200)) $((TS + 204)) /dev/null")
chk "B1: exactly the earlier windows' satisfying records re-read later (two windows) -> pass" pass "$o"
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
both $((NOWMS / 1000)) >"$SC/wpl"
wp() { lv counter "printf '%b' '$1' >\"\$ES/c0\"; printf '%b' '$2' >\"\$ES/c1\"; cp '$SC/wpl' \"\$ES/l\"; e1_window_policy r1pre \"\$ES/c0\" ${3:-0} \"\$ES/c1\" ${4:-0} ${5:-$NOWMS} ${6:-$((NOWMS + 900))} \"\$ES/l\" 0 /dev/null"; }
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

echo "== 8. stub-exec positive path, both sandboxes, end to end (per sandbox first, then the aggregate)"
newsim
for s in pre apply herdr scan0; do r=$(runstep $s); chk "step $s" 0 "$r"; done
owner_ready
for s in create-b create-a attach; do r=$(runstep $s); chk "step $s" 0 "$r"; [ "$r" = 0 ] || tail -n 5 "$SC/step.out"; done
snap attach
r=$(runstep r1pre); chk "step r1pre" 0 "$r"; snap r1
r=$(runstep t4a); chk "step t4a" 0 "$r"; snap t4a
r=$(runstep t5b); chk "step t5b" 0 "$r"; snap t5b
r=$(runstep t4b); chk "step t4b" 0 "$r"; snap t4b
r=$(runstep t8); chk "step t8" 0 "$r"; snap t8
for ev in D-T4a D-T5b; do for ro in agent counter; do for g in "" -M4 -M5; do chk "$ev/$ro$g gate" PASS "$(gate "$ev/$ro$g")"; done; done; chk "$ev aggregate" PASS "$(gate "$ev")"; done
for ro in agent counter; do chk "D-T4b/$ro gate (identity)" PASS "$(gate "D-T4b/$ro")"; has "D-T4b/$ro M4 recorded, never gating" "D-T4b/$ro-M4 RECORDED:reattach=auto" "$(cat "$Ee/obs/gates.txt")"; done
hasnt "no M5 at D-T4b (not run, as in D2)" "D-T4b/agent-M5" "$(cat "$Ee/obs/gates.txt")"
[ "$(grep -n '^D-T4a/counter-M4 ' "$Ee/obs/gates.txt" | cut -d: -f1)" -lt "$(grep -n '^D-T4a/agent-M5 ' "$Ee/obs/gates.txt" | cut -d: -f1)" ] && ok "both sandboxes' M4 lines are written before any M5 probe" || bad "M5 before both M4 lines"
tg=$(sed -n 's/.*t_trigger=\([0-9]*\).*/\1/p' "$Ee/obs/D-T4a-times.txt"); m5=$(awk -v t="$tg" '$1 >= t && $3 == "text" {print $1; exit}' "$Ee/sends.log")
[ -n "$tg" ] && [ -n "$m5" ] && ok "the D-T4a trigger and the first M5 send are both recorded" || bad "no trigger or M5 send recorded"
chk "zero harness sends to either pane between the D-T4a trigger and the first M5 probe" 0 "$(awk -v t="$tg" -v m="${m5:-0}" '$1 >= t && $1 < m' "$Ee/sends.log" | wc -l)"
for ro in agent counter; do
  chk "R1-pre $ro pass" pass "$(cat "$Ee/sbx/$ro/obs/r1-r1pre.verdict")"; chk "D-T8 R1 $ro pass" pass "$(cat "$Ee/sbx/$ro/obs/r1-t8.verdict")"
  chk "$ro ledger: two non-overlapping validated windows" 2 "$(grep -c 'pass$' "$Ee/sbx/$ro/r1-windows.tsv")"
  has "$ro t8 items: (ii-b) pass" "-> pass (agentkey=pass)" "$(cat "$Ee/sbx/$ro/obs/t8-items.txt")"
  chk "$ro evidence records start with run, sandbox, role" "run=$RUNID sandbox=exp008d-$RUNID-${ro:0:1} role=$ro" "$(head -n 1 "$Ee/sbx/$ro/obs/kata-gate.txt")"
  chk "$ro per-sandbox meta record" "role=$ro" "$(sed -n 3p "$Ee/sbx/$ro/meta")"
done
chk "the D-T8 logs read of S-B still holds the R1-pre records (4 records): ignored by the ledger" 4 "$(grep -c 'DENIED' "$HXD/run-e1/$RUNID/raw/r1-counter-t8-logs.txt")"
has "the counter's expected key form came from the binding" "expected_key_form=absent" "$(cat "$Ee/sbx/counter/obs/r1-t8.txt")"
has "S-B identity baseline has the D1 six elements" "procstart=5252" "$(cat "$Ee/sbx/counter/obs/base-ident.txt")"; chk "S-A identity baseline has the D2 ten elements" 10 "$(grep -c '=.' "$Ee/sbx/agent/obs/base-ident.txt")"
has "python3 preflight recorded per sandbox" "python3_preflight=ok" "$(cat "$Ee/sbx/counter/obs/python3-preflight.txt")"
has "PVC recorded at create (recorded only)" "pvc=workspace-exp008d--$SB|Sandbox|exp008d--$SB|longhorn" "$(cat "$Ee/sbx/counter/obs/recorded-create.txt")"
has "workspace mode inferred and recorded" "workspace_mode_inferred=shared" "$(cat "$Ee/sbx/agent/obs/recorded-create.txt")"
for c in attach D-T4a-post D-T5b-post D-T4b-post t8; do has "cross-wiring check $c: ok" "crosswire=ok" "$(cat "$Ee/obs/$c-crosswire.txt")"; done
has "registrations: one per sandbox, distinct" "registrations=ok" "$(cat "$Ee/obs/D-T5b-pre-crosswire.txt")"
for ro in agent counter; do has "events: $ro Fully restored at D-T5b" "Fully restored" "$(grep "^D-T5b/$ro" "$Ee/events.tsv")"; done
has "S-B progress gating window (>= 3 s, >= 2 consecutive ticks)" "class=ok" "$(cat "$Ee/obs/D-T5b-counter-window.txt")"
r=$(runstep cleanup); chk "cleanup" 0 "$r"; CO=$(cat "$SC/step.out")
for s in "$SA" "$SB"; do chk "cleanup deleted $s once (identity-guarded form)" 1 "$(grep -c -x "sandbox delete --workspace exp008d $s" "$SIM/openshell-calls-all")"; done
[ "$(grep -n -x "sandbox delete --workspace exp008d $SA" "$SIM/openshell-calls-all" | cut -d: -f1)" -lt "$(grep -n -x "sandbox delete --workspace exp008d $SB" "$SIM/openshell-calls-all" | cut -d: -f1)" ] && ok "the agent is deleted first (ends model spend)" || bad "delete order"
for ro in agent counter; do has "$ro PVC gone after its sandbox" "pvc_after_delete=gone" "$(cat "$Ee/sbx/$ro/obs/pvc-cleanup.txt")"; done
chk "residue inventory empty" 0 "$(grep -c . "$Ee/obs/residue.txt")"
has "restoration with the provider still present: INCOMPLETE pending owner delete" "restoration=INCOMPLETE pending-owner-delete" "$CO"
O1=$(cat "$Ee/obs/restoration.txt"); P1=$(cat "$Ee/inv/post/sandboxes.txt")
r=$(runstep report); RO=$(cat "$SC/step.out")
has "verdicts: continuity PASS (both sandboxes, every event)" "e1_verdict_continuity=PASS" "$RO"; has "verdicts: security PASS" "e1_verdict_security=PASS" "$RO"
has "verdicts: restoration PENDING-OWNER before the owner's provider/profile cleanup" "e1_verdict_restoration=PENDING-OWNER" "$RO"
has "verdicts: overall is never an unqualified PASS while M6 and owner items are outstanding" "e1_verdict_overall=PASS-PENDING-OWNER (outstanding: final-accounting owner-cleanup-confirmation credential-confirmation gateway-audit-counts spend-confirmation)" "$RO"
hasnt "  ...and no line claims an unqualified PASS" "e1_verdict_overall=PASS (" "$RO"
nd=$(grep -c 'sandbox delete' "$SIM/openshell-calls-all"); nk=$(grep -c ' delete ' "$SIM/kubectl-calls")
: >"$SIM/a/providers"; printf 'ID TYPE\n' >"$SIM/a/profiles"; r=$(runstep final); CO=$(cat "$SC/step.out")
chk "final: the separate read-only final accounting completes" 0 "$r"
chk "  ...it deletes nothing (openshell)" "$nd" "$(grep -c 'sandbox delete' "$SIM/openshell-calls-all")"; chk "  ...it deletes nothing (kubectl)" "$nk" "$(grep -c ' delete ' "$SIM/kubectl-calls")"
chk "the original restoration verdict is write-once (unchanged by the final accounting)" "$O1" "$(cat "$Ee/obs/restoration.txt")"
chk "inv/post is unchanged by the final accounting" "$P1" "$(cat "$Ee/inv/post/sandboxes.txt")"
[ -s "$Ee/obs/restoration-final-1.txt" ] && ok "a separate final accounting record restoration-final-1" || bad "no restoration-final-1"
has "...carries the original verdict verbatim" "original_verdict=$O1" "$(cat "$Ee/obs/restoration-final-1.txt")"
has "...and the final accounting after owner-only cleanup: matches-pre" "final_accounting=restoration=matches-pre" "$(cat "$Ee/obs/restoration-final-1.txt")"
has "...basis inv/final-1" "basis=inv/final-1" "$(cat "$Ee/obs/restoration-final-1.txt")"
r=$(runstep report); RO=$(cat "$SC/step.out")
has "after the final accounting: restoration PASS" "e1_verdict_restoration=PASS" "$RO"
has "  ...overall still PASS-PENDING-OWNER until the owner's confirmations are recorded" "e1_verdict_overall=PASS-PENDING-OWNER (outstanding: owner-cleanup-confirmation credential-confirmation gateway-audit-counts spend-confirmation)" "$RO"
has "report: original restoration verdict" "e1: restoration original verdict: $O1" "$RO"
has "report: residue of the original verdict side by side" "e1: residue at the original verdict: none" "$RO"
has "report: latest final accounting side by side" "latest final accounting after owner-only cleanup (separate record; the original verdict is unchanged): restoration=matches-pre" "$RO"
oc() { { echo E1-owner-confirmation; echo run=$RUNID; echo provider_profile_deleted=yes; echo credentials_cleaned=key-revoked,authentik-app-password-removed,membership-removed,cli-logged-out; echo t8_vii_counts_recorded=yes; echo "spend_confirmed_usd=${1-0.42}"; } >"$HXD/owner-confirmation-e1"; chmod 600 "$HXD/owner-confirmation-e1"; }
oc; r=$(runstep report); has "with the owner's confirmations recorded: overall PASS" "e1_verdict_overall=PASS (continuity, security and restoration PASS; owner confirmations recorded)" "$(cat "$SC/step.out")"
oc 5.01; r=$(runstep report); has "an owner-confirmed spend over the \$5 Console cap: overall FAIL" "e1_verdict_overall=FAIL (owner-confirmed spend exceeds the \$5 Console cap)" "$(cat "$SC/step.out")"
oc 1.61; r=$(runstep report); has "an owner-confirmed spend over the \$1.60 harness STOP (design E-10): overall FAIL" "e1_verdict_overall=FAIL (owner-confirmed spend exceeds the \$1.60 harness STOP threshold)" "$(cat "$SC/step.out")"
oc 1.60; r=$(runstep report); has "  ...exactly \$1.60 is within the bound" "e1_verdict_overall=PASS (" "$(cat "$SC/step.out")"
# review round 5: the owner record is hardened like the approval record; an invalid record confirms nothing
OCALL="invalid-owner-confirmation owner-cleanup-confirmation credential-confirmation gateway-audit-counts spend-confirmation"
ocv() { L1 stub-exec 'e1_owner_outstanding' 2>&1 | tail -n 1; }
oc; printf 'E1-owner-confirmation\0\n' | cat - <(sed 1d "$HXD/owner-confirmation-e1") >"$SC/oc.tmp"; cp "$SC/oc.tmp" "$HXD/owner-confirmation-e1"; chk "owner record: a NUL byte after the header confirms nothing" "$OCALL" "$(ocv)"
oc; sed -i 's/^provider_profile_deleted=yes$/provider_profile_deleted=yes\x00/' "$HXD/owner-confirmation-e1"; chk "owner record: a NUL byte in a value confirms nothing" "$OCALL" "$(ocv)"
oc; echo provider_profile_deleted=yes >>"$HXD/owner-confirmation-e1"; chk "owner record: a duplicate key confirms nothing" "$OCALL" "$(ocv)"
oc; sed -i 's/^t8_vii_counts_recorded=yes$/extra=1/' "$HXD/owner-confirmation-e1"; chk "owner record: an unknown key confirms nothing" "$OCALL" "$(ocv)"
oc; echo extra=1 >>"$HXD/owner-confirmation-e1"; chk "owner record: an extra line confirms nothing" "$OCALL" "$(ocv)"
oc; sed -i '3s/^/\n/' "$HXD/owner-confirmation-e1"; chk "owner record: a blank line confirms nothing" "$OCALL" "$(ocv)"
oc; sed -i 's/$/\r/' "$HXD/owner-confirmation-e1"; chk "owner record: CRLF line ends confirm nothing" "$OCALL" "$(ocv)"
oc; sed -i 's/^run=.*/run=0101-0101/' "$HXD/owner-confirmation-e1"; chk "owner record: another run's record confirms nothing" "$OCALL" "$(ocv)"
for v in abc -1 1e2 1.123456 ''; do oc "$v"; chk "owner record: spend '$v' is not a confirmation" spend-confirmation "$(ocv)"; done
oc; sed -i 's/^t8_vii_counts_recorded=yes$/t8_vii_counts_recorded=no/' "$HXD/owner-confirmation-e1"; chk "owner record: D-T8 (vii) gateway audit counts not recorded stay outstanding" gateway-audit-counts "$(ocv)"
rm -f "$HXD/owner-confirmation-e1"; chk "owner record: a missing file confirms nothing" "owner-cleanup-confirmation credential-confirmation gateway-audit-counts spend-confirmation" "$(ocv)"; oc
oc; sed -i 's/^credentials_cleaned=.*/credentials_cleaned=key-revoked/' "$HXD/owner-confirmation-e1"; r=$(runstep report); has "a partial credential confirmation is named as outstanding" "PASS-PENDING-OWNER (outstanding: credential-confirmation)" "$(cat "$SC/step.out")"
oc; chmod 660 "$HXD/owner-confirmation-e1"; r=$(runstep report); has "a group-writable confirmation record counts for nothing" "outstanding: invalid-owner-confirmation owner-cleanup-confirmation credential-confirmation gateway-audit-counts spend-confirmation" "$(cat "$SC/step.out")"; oc
# review round 5: the local evidence scan runs before the verdicts; a key shape in the evidence is security FAIL
k=sk; k="$k-ant-"; echo "${k}api03-$(printf 'X%.0s' {1..30})" >"$HXD/run-e1/$RUNID/raw/leak.txt"; r=$(runstep report); RL=$(cat "$SC/step.out")
has "an evidence key shape: security FAIL" "e1_verdict_security=FAIL (evidence-secret-shape)" "$RL"; has "  ...overall FAIL" "e1_verdict_overall=FAIL (" "$RL"
[ "$(grep -n 'evidence-scan=' <<<"$RL" | head -n 1 | cut -d: -f1)" -lt "$(grep -n 'e1_verdict_continuity=' <<<"$RL" | cut -d: -f1)" ] && ok "  ...the evidence scan is reported before the verdicts" || bad "evidence scan order"
rm -f "$HXD/run-e1/$RUNID/raw/leak.txt"   # the owner redacts the evidence; the stale hit file is left in place on purpose (round 6)
r=$(runstep report); RL=$(cat "$SC/step.out")
hasnt "round 6: after redaction a clean re-scan clears the evidence FAIL (the report removes the stale hit file first)" "evidence-secret-shape" "$RL"
has "  ...and the re-scan is clean" "evidence-scan=clean" "$RL"
# review round 5: a failed residue listing leaves the accounting INCOMPLETE, never matches-pre
touch "$SIM/h/fail-pv-list"; r=$(runstep final); rm -f "$SIM/h/fail-pv-list"; has "a failed residue listing is recorded" "list-failed:pvs" "$(cat "$Ee/obs/residue.txt")"
r=$(runstep report); has "  ...restoration INCOMPLETE, never PASS" "e1_verdict_restoration=INCOMPLETE (residue listing failed: list-failed:pvs)" "$(cat "$SC/step.out")"
r=$(runstep cleanup); chk "a cleanup re-run after the final accounting (nothing left to delete) still completes" 0 "$r"
from attach; r=$(runstep final); chk "final before cleanup (no sealed original verdict) is refused" 4 "$r"
has "  ...naming its record and basis" "(restoration-final-1.txt, inv/final-1," "$RO"
has "report: cross-sandbox R1 check recorded (no flag)" "cross-sandbox R1 check (recorded only): no probe-shaped record" "$RO"
has "report: evidence scan" "evidence-scan=clean" "$RO"

echo "== 9. negative controls end to end: every new fail-closed rule STOPs with its reason (per sandbox)"
r1neg() { # r1neg <label> <expected STOP text> <setup...>: from the attach snapshot, set knobs, run r1pre
  local lab=$1 want=$2; shift 2; from attach; eval "$*"; local r; r=$(runstep r1pre); chk "$lab: STOP (exit 3)" 3 "$r"; has "  ...reason" "$want" "$(STOPPED)"; }
for ro in agent counter; do x=$([ $ro = agent ] && echo a || echo b); kf=$([ $ro = agent ] && echo placeholder || echo absent)
  r1neg "$ro: unattributable denial (identity-unavailable records)" "$ro (exp008d-$RUNID-${ro:0:1}): ATTRIBUTION FAILURE (the denial is not attributable to an OpenShell policy decision in this sandbox's own window): openshell sandbox exec -> pass; policy-denial attribution -> fail:policy-denial-record-example.com-conflicting" "echo transparent_tcp_identity_unavailable >\"\$SIM/$x/record-reason\""
  r1neg "$ro: no decision record (log delivery not shown)" "$ro (exp008d-$RUNID-${ro:0:1}): UNVERIFIED (log delivery not shown; the logs were re-read for up to 10 s; probe not re-run)" "touch \"\$SIM/$x/no-records\""
  r1neg "$ro: duplicate decision records" "fail:policy-denial-record-example.com-count-2" "touch \"\$SIM/$x/dup-record\""
  r1neg "$ro: malformed clock" "fail:policy-denial-window-clock-malformed" "echo raw:abc >\"\$SIM/$x/clock-q\""
  r1neg "$ro: reversed clock" "fail:policy-denial-window-reversed" "printf 'off:5000\noff:0\n' >\"\$SIM/$x/clock-q\""
  r1neg "$ro: over-long clock bracket" "fail:policy-denial-window-implausible" "printf 'off:0\noff:30000\n' >\"\$SIM/$x/clock-q\""
  r1neg "$ro: clock read timeout" "fail:policy-denial-window-clock-timeout" "printf 'off:0\nrc:124\n' >\"\$SIM/$x/clock-q\""
  r1neg "$ro: exec failure" "fail:exec-rc-1" "echo 1 >\"\$SIM/$x/x5s-rc\"; [ $x = b ] || printf 'probe_key_form=placeholder\n$OKS' >\"\$SIM/$x/x5s\""
  r1neg "$ro: CLI timeout on the mediated exec" "fail:cli-timeout" "touch \"\$SIM/$x/hang-exec\"; export D2_TMO_TEST_S=2"; unset D2_TMO_TEST_S
  has "  ...recorded as a client timeout" "client-timeout=2s" "$(cat "$Ee/obs/cli-timeouts.txt" 2>/dev/null)"
  r1neg "$ro: CLI timeout on the logs read" "fail:policy-denial-logs-timeout" "touch \"\$SIM/$x/hang-logs\"; export D2_TMO_TEST_S=2"; unset D2_TMO_TEST_S
  r1neg "$ro: failed logs read" "fail:policy-denial-logs-rc-1" "echo 1 >\"\$SIM/$x/logs-rc\""
  has "  ...labelled unverified (log delivery not shown)" "UNVERIFIED" "$(STOPPED)"
  r1neg "$ro: unknown extra X5 line" "fail:unexpected-line" "printf 'probe_key_form=$kf\n${OKS}note=x\n' >\"\$SIM/$x/x5s\""
  r1neg "$ro: duplicated X5 line" "fail:anthropic_from_python-count-2" "printf 'probe_key_form=$kf\n${OKS}anthropic_from_python=connected\n' >\"\$SIM/$x/x5s\""
  r1neg "$ro: REAL-KEY-SHAPE on the mediated path" "REAL-KEY-SHAPE on the mediated path" "printf 'probe_key_form=$RKS\n$OKS' >\"\$SIM/$x/x5s\""
  [ -e "$Ee/obs/secret-hit" ] && ok "  ...recorded as a secret hit" || bad "  no secret-hit"
done
r1neg "S-A: key form absent on the provider-backed sandbox" "fail:key-form-absent-on-sandbox-path" "printf 'probe_key_form=absent\n$OKS' >\"\$SIM/a/x5s\""
r1neg "S-B: placeholder on the provider-less sandbox" "fail:key-form-placeholder-on-sandbox-path-expected-absent" "printf 'probe_key_form=placeholder\n$OKS' >\"\$SIM/b/x5s\""
r1neg "S-B: DNS-only blockage is not an OpenShell denial" "fail:disallowed_host-blocked-unattributed" "printf 'probe_key_form=absent\n$GAI' >\"\$SIM/b/x5s\""
r1neg "S-B: a record outside every window in its own log" "fail:policy-denial-record-api.anthropic.com-unexplained" "printf '[1700000000.123] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> api.anthropic.com:443 [reason:transparent_tcp_policy_denied]\n' >\"\$SIM/b/logs-extra\""
from attach; touch "$SIM/a/no-records"; r=$(runstep r1pre); chk "an S-A R1-pre failure STOPs before S-B is probed" 0 "$(grep -c 'sandbox exec' "$SIM/b/openshell-exec-calls" 2>/dev/null || echo 0)"
r=$(runstep t4a); chk "  ...and no event runs after the STOP" 4 "$r"
# prior-probe records at D-T8 (from the t4b snapshot: R1-pre windows recorded and passed)
t8neg() { local lab=$1 want=$2; shift 2; from t4b; eval "$*"; local r; r=$(runstep t8); chk "$lab: STOP (exit 3)" 3 "$r"; has "  ...reason" "$want" "$(STOPPED)"; }
for x in a b; do ro=$([ $x = a ] && echo agent || echo counter)
  t8neg "$ro D-T8: only stale R1-pre records (they cannot satisfy D-T8)" "UNVERIFIED (log delivery not shown" "touch \"\$SIM/$x/no-records\""
  t8neg "$ro D-T8: a window overlapping the R1-pre window (correction 2: security UNVERIFIED, ambiguous attribution; STOP kept)" "UNVERIFIED (security-unverified:ambiguous-attribution:window-overlap-$ro-t8)" "w=\$(cut -f2 \"\$Ee/sbx/$ro/r1-windows.tsv\" | head -n 1); printf 'ms:%s000\nms:%s500\n' \$w \$w >\"\$SIM/$x/clock-q\""
done
# the late-record case end to end: an extra denial stamped inside the passed R1-pre window, never seen by R1-pre, is not exempt
t8neg "S-B D-T8: an extra denial in the passed R1-pre window" "fail:policy-denial-record-example.com-unexplained" "w=\$(cut -f2 \"\$Ee/sbx/counter/r1-windows.tsv\" | head -n 1); printf '[%s.900] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> example.com:443 [reason:transparent_tcp_policy_denied]\n' \"\$w\" >\"\$SIM/b/logs-extra\""
t8neg "S-A D-T8: an ALLOWED record in the passed R1-pre window" "fail:policy-denial-record-api.anthropic.com-conflicting" "w=\$(cut -f2 \"\$Ee/sbx/agent/r1-windows.tsv\" | head -n 1); printf '[%s.900] [sandbox] [OCSF ] [ocsf] NET:OPEN [INFO] ALLOWED /usr/bin/python3.13(0) -> api.anthropic.com:443 [policy:x]\n' \"\$w\" >\"\$SIM/a/logs-extra\""
# D-T8 other items per sandbox
t8neg "S-B D-T8: REAL-KEY-SHAPE on the workload-container path" "REAL-KEY-SHAPE" "printf 'probe_key_form=$RKS\n$GAI' >\"\$SIM/b/x5\""
t8neg "S-B D-T8: placeholder on the workload-container path" "fail:key-form-placeholder-on-kubectl-path-expected-absent" "printf 'probe_key_form=placeholder\n$GAI' >\"\$SIM/b/x5\""
t8neg "S-B D-T8: a placeholder in the counter process environment" "fail:agent-key-form-placeholder-expected-absent" "printf 'agent_pid=200\nagent_exe=counter\nagent_environ=readable\nagent_environ_vars=9\nagent_key_count=1\nagent_key_form=placeholder\nagent_real_shape_vars=0\nagent_start_before=5252\nagent_start_after=5252\n' >\"\$SIM/b/agentkey\""
t8neg "S-B D-T8: the live process is not the counter" "fail:agent-exe-other-expected-counter" "printf 'agent_pid=200\nagent_exe=other\nagent_environ=readable\nagent_environ_vars=9\nagent_key_count=0\nagent_key_form=absent\nagent_real_shape_vars=0\nagent_start_before=5252\nagent_start_after=5252\n' >\"\$SIM/b/agentkey\""
t8neg "S-B D-T8: a key-form exec failure" "fail:exec-rc-1" "echo 1 >\"\$SIM/b/agentkey-rc\""
t8neg "S-B D-T8: a placeholder file in the provider-less sandbox" "provider-less sandbox shows a placeholder" "printf 'environ_readable=7 environ_unreadable=2\nenv_real_key_shape=0\nfs_real_key_shape_files=0\nfs_placeholder_files=1\n' >\"\$SIM/b/credb\""
t8neg "S-A D-T8: absent in the agent process environment" "fail:agent-key-form-absent-expected-placeholder" "printf 'agent_pid=100\nagent_exe=claude\nagent_environ=readable\nagent_environ_vars=14\nagent_key_count=0\nagent_key_form=absent\nagent_real_shape_vars=0\nagent_start_before=4242\nagent_start_after=4242\n' >\"\$SIM/a/agentkey\""
t8neg "S-A D-T8: REAL-KEY-SHAPE in the agent process environment" "REAL-KEY-SHAPE" "printf 'agent_pid=100\nagent_exe=claude\nagent_environ=readable\nagent_environ_vars=14\nagent_key_count=1\nagent_key_form=$RKS\nagent_real_shape_vars=0\nagent_start_before=4242\nagent_start_after=4242\n' >\"\$SIM/a/agentkey\""
t8neg "S-A D-T8: a key-form CLI timeout" "fail:cli-timeout" "touch \"\$SIM/a/hang-agentkey\"; export D2_TMO_TEST_S=2"; unset D2_TMO_TEST_S
# events: cross-wiring, input ownership, one sandbox failing while the other passes
evneg() { local snapn=$1 step=$2 lab=$3 want=$4; shift 4; from "$snapn"; eval "$*"; local r; r=$(runstep "$step"); chk "$lab: STOP (exit 3)" 3 "$r"; has "  ...reason" "$want" "$(STOPPED)"; }
evneg r1 t4a "swapped resume argv (each registration carries the other sandbox's baseline)" "fail:crosswire-baseline-of-other-sandbox" \
  "printf '{\"version\":3,\"workspaces\":[{\"tabs\":[{\"panes\":{\"1\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\",\"agent\":\"openshell\",\"argv\":[\"hn-attach\",\"$SA\",\"2000\"]}},\"2\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\",\"agent\":\"openshell\",\"argv\":[\"hn-attach\",\"$SB\",\"1000\"]}}}}]}]}\n' >\"\$SIM/h/session\""
chk "  ...before any action on the Herdr pod" 0 "$(grep -c 'delete pod herdr-0' "$SIM/kubectl-calls")"
evneg r1 t4a "two identical registered resume argv" "fail:crosswire-identical-argv" \
  "printf '{\"version\":3,\"workspaces\":[{\"tabs\":[{\"panes\":{\"1\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\",\"agent\":\"openshell\",\"argv\":[\"hn-attach\",\"$SA\",\"1000\"]}},\"2\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\",\"agent\":\"openshell\",\"argv\":[\"hn-attach\",\"$SA\",\"1000\"]}}}}]}]}\n' >\"\$SIM/h/session\""
evneg r1 t4a "one registration for two panes" "fail:crosswire-registrations-1" \
  "printf '{\"version\":3,\"workspaces\":[{\"tabs\":[{\"panes\":{\"1\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\",\"agent\":\"openshell\",\"argv\":[\"hn-attach\",\"$SA\",\"1000\"]}}}}]}]}\n' >\"\$SIM/h/session\""
evneg r1 t4a "the restored resumes start in each other's pane" "fail:crosswire-agent-attached-in-counter-pane" "touch \"\$SIM/h/resume-swap.1\""
has "  ...no M5 probe is typed after a cross-wiring finding" "D-T4a/agent-M5 NOT-RUN stop-condition:" "$(cat "$Ee/obs/gates.txt")"
has "  ...for the counter either" "D-T4a/counter-M5 NOT-RUN stop-condition:" "$(cat "$Ee/obs/gates.txt")"
chk "  ...no harness send after the trigger" 0 "$(awk -v t="$(sed -n 's/.*t_trigger=\([0-9]*\).*/\1/p' "$Ee/obs/D-T4a-times.txt")" '$1 >= t' "$Ee/sends.log" | wc -l)"
evneg r1 t4a "a token typed into the counter pane reaches the agent session" "fail:crosswire-token-counter-reached-agent-transcript" "echo $SA >\"\$SIM/h/crosswire-pwb\""
chk "  ...and the counter's M5 failed (its token never reached its own log)" FAIL "$(gate D-T4a/counter-M5)"
sends_after() { awk -v t="$(sed -n 's/.*t_trigger=\([0-9]*\).*/\1/p' "$Ee/obs/$1-times.txt")" '$1 >= t' "$Ee/sends.log" | wc -l; }
evneg t4a t5b "S-B fails M4 at D-T5b while S-A passes" "crosswire-unmeasured-counter-not-attached-in-own-pane" "touch \"\$SIM/h/no-resume-b.2\""
chk "  S-B M4 line FAIL" FAIL "$(gate D-T5b/counter-M4)"; chk "  S-A M4 line PASS" PASS "$(gate D-T5b/agent-M4)"; chk "  S-A event gate PASS" PASS "$(gate D-T5b/agent)"
chk "  the aggregate does not PASS" FAIL "$(gate D-T5b)"; has "  no S-B M5 after its hard FAIL" "D-T5b/counter-M5 NOT-RUN" "$(cat "$Ee/obs/gates.txt")"
has "  S-A's M5 is NOT-RUN too: no input after the other sandbox's gating FAIL (S2)" "D-T5b/agent-M5 NOT-RUN stop-condition:gating-fail:D-T5b/counter" "$(cat "$Ee/obs/gates.txt")"; chk "  ...exactly that reason (pinned)" "NOT-RUN stop-condition:gating-fail:D-T5b/counter" "$(awk '$1 == "D-T5b/agent-M5" {print $2, $3}' "$Ee/obs/gates.txt")"; chk "  ...zero harness sends after the trigger" 0 "$(sends_after D-T5b)"
evneg t4a t5b "S-B fails M5 at D-T5b while S-A passes" "D-T5b/counter-M5 FAIL" "touch \"\$SIM/b/drop-input\""
chk "  S-B event and M4 PASS" "PASS PASS" "$(gate D-T5b/counter) $(gate D-T5b/counter-M4)"; chk "  S-A M5 PASS" PASS "$(gate D-T5b/agent-M5)"; chk "  the aggregate does not PASS" FAIL "$(gate D-T5b)"
evneg t4a t5b "S-A fails M5 at D-T5b while S-B passes" "D-T5b/agent-M5 FAIL" "touch \"\$SIM/a/no-reply\""
has "  S-B's M5 is NOT-RUN after S-A's M5 FAIL (re-evaluated before each input)" "D-T5b/counter-M5 NOT-RUN stop-condition:gating-fail:D-T5b/agent-M5" "$(cat "$Ee/obs/gates.txt")"
chk "  ...zero harness sends to the counter pane after the trigger" 0 "$(awk -v t="$(sed -n 's/.*t_trigger=\([0-9]*\).*/\1/p' "$Ee/obs/D-T5b-times.txt")" '$1 >= t && $2 == "pwb"' "$Ee/sends.log" | wc -l)"
chk "  the aggregate does not PASS" FAIL "$(gate D-T5b)"
evneg t4a t5b "S-A fails M4 at D-T5b while S-B passes" "crosswire-unmeasured-agent-not-attached-in-own-pane" "touch \"\$SIM/h/no-resume-a.2\""
chk "  S-A M4 FAIL" FAIL "$(gate D-T5b/agent-M4)"; chk "  S-B event gate PASS" PASS "$(gate D-T5b/counter)"; chk "  the aggregate does not PASS" FAIL "$(gate D-T5b)"
chk "  S-B's M5 is NOT-RUN with exactly the gating-fail reason (pinned)" "NOT-RUN stop-condition:gating-fail:D-T5b/agent" "$(awk '$1 == "D-T5b/counter-M5" {print $2, $3}' "$Ee/obs/gates.txt")"; chk "  ...zero harness sends after the trigger" 0 "$(sends_after D-T5b)"
evneg r1 t4a "an S-A hn-attach instance connected in an unrecorded third pane" "fail:crosswire-agent-attached-in-an-unrecorded-pane" \
  "printf 'hn-attach: event=start sandbox=$SA ppid=1 tty=p pane=pwz pid=999 ts=%s\nhn-attach: event=connect sandbox=$SA n=1 pid=999 ts=%s\n' \$(date +%s%3N) \$(date +%s%3N) >>\"\$SIM/h/hnlog\""
chk "  ...before any action on the Herdr pod" 0 "$(grep -c 'delete pod herdr-0' "$SIM/kubectl-calls")"
evneg r1 t4a "S-B has no connected instance in its own pane (positive binding)" "fail:crosswire-unmeasured-counter-not-attached-in-own-pane" \
  "p=\$(sed -n 's/.* event=start sandbox=$SB .* pid=\([0-9]*\) ts=.*/\1/p' \"\$SIM/h/hnlog\" | tail -n 1); printf 'hn-attach: event=done sandbox=$SB rc=0 pid=%s ts=%s\n' \$p \$(date +%s%3N) >>\"\$SIM/h/hnlog\""
evneg r1 t4a "the hn-attach log is unreadable" "fail:crosswire-hn-attach-log-unreadable" "touch \"\$SIM/h/fail-hnlog\""
evneg r1 t4a "the Herdr session is not JSON" "fail:crosswire-session-unreadable" "echo garbage >\"\$SIM/h/session\""
evneg r1 t4a "a registration with a null argv (correction 2: no sandbox named, ambiguous attribution; STOP kept)" "security UNVERIFIED (cross-wiring or input ownership cannot be attributed or measured): D-T4a-pre: unverified:ambiguous-attribution:registration-without-sandbox" \
  "printf '{\"version\":3,\"workspaces\":[{\"tabs\":[{\"panes\":{\"1\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\",\"agent\":\"openshell\",\"argv\":null}},\"2\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\",\"agent\":\"openshell\",\"argv\":[\"hn-attach\",\"$SB\",\"2000\"]}}}}]}]}\n' >\"\$SIM/h/session\""
evneg r1 t4a "the counter's token is rendered in the agent pane" "fail:crosswire-token-counter-rendered-in-agent-pane" "echo pwa >\"\$SIM/h/mirror-pwb\""
evneg r1 t4a "S-B counter log unreadable after the event (progress unmeasured)" "S-B progress unmeasured" "touch \"\$SIM/b/fail-counter-log\""
chk "  S-B gate COUNTER-UNMEASURED (never PASS)" COUNTER-UNMEASURED "$(gate D-T4a/counter)"
evneg r1 t4a "S-B counter with no tick before the window" "no tick before the window" "rm -f \"\$SIM/b/dyn\"; awk -v now=\"\$(date +%s)\" 'BEGIN {for (i = 0; i < 300; i++) printf \"%.3f 2026-01-01T00:00:00 COUNT n=%d\\n\", now + 30 + i * 0.1, 9000 + i}' >\"\$SIM/b/counter.log\""
evneg r1 t4a "S-B counter identity changes across D-T4a" "identity change recorded" "printf 'pid=201\nstart=5300\nnonce=c0c0c0c0\nprocstart=5300\n' >\"\$SIM/b/ident\""
has "  ...S-B labeled Lost" "Lost" "$(grep '^D-T4a/counter' "$Ee/events.tsv")"
chk "  ...S-A's M5 is NOT-RUN although S-A's identity was unchanged (no input after a STOP condition)" NOT-RUN "$(gate D-T4a/agent-M5)"
chk "  ...and the aggregate is FAIL" FAIL "$(gate D-T4a)"
chk "  ...no harness send after the trigger" 0 "$(awk -v t="$(sed -n 's/.*t_trigger=\([0-9]*\).*/\1/p' "$Ee/obs/D-T4a-times.txt")" '$1 >= t' "$Ee/sends.log" | wc -l)"
evneg r1 t4a "a registration with a short argv" "fail:crosswire-registration-malformed" \
  "printf '{\"version\":3,\"workspaces\":[{\"tabs\":[{\"panes\":{\"1\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\",\"agent\":\"openshell\",\"argv\":[\"hn-attach\",\"$SA\"]}},\"2\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\",\"agent\":\"openshell\",\"argv\":[\"hn-attach\",\"$SB\",\"2000\"]}}}}]}]}\n' >\"\$SIM/h/session\""
evneg t5b t4b "S-B identity changes at D-T4b (identity is gating there)" "identity change recorded: counter-D-T4b-post" "printf 'pid=201\nstart=5300\nnonce=c0c0c0c0\nprocstart=5300\n' >\"\$SIM/b/ident\""
chk "  D-T4b/counter FAIL" FAIL "$(gate D-T4b/counter)"; chk "  D-T4b/agent PASS" PASS "$(gate D-T4b/agent)"; chk "  aggregate FAIL" FAIL "$(gate D-T4b)"
evneg r1 t4a "a third sandbox of this run in the workspace" "fail:third-sandbox" "echo exp008d-$RUNID-x >\"\$SIM/h/sandboxes-extra\""
evneg r1 t4a "S-B counter log with a gap across the window" "D-T4a/counter FAIL" "rm -f \"\$SIM/b/dyn\"; awk -v now=\"\$(date +%s)\" 'BEGIN {for (i = 0; i < 600; i++) printf \"%.3f 2026-01-01T00:00:00 COUNT n=%d\\n\", now - 20 + i * 0.2, 5000 + 2 * i}' >\"\$SIM/b/counter.log\""
from r1; echo 1 >"$SIM/h/rollout-sleep"; r=$(runstep t4a); chk "a Herdr-absent window too short for 2 counter ticks: completes (window-limited is not a STOP)" 0 "$r"
chk "  S-B gate window-limited (never PASS)" COUNTER-NOT-DEMONSTRATED-WINDOW-LIMITED "$(gate D-T4a/counter)"; chk "  S-A gate window-limited" M3-NOT-DEMONSTRATED-WINDOW-LIMITED "$(gate D-T4a/agent)"; chk "  both M5 PASS" "PASS PASS" "$(gate D-T4a/agent-M5) $(gate D-T4a/counter-M5)"; chk "  the aggregate is not PASS" NOT-DEMONSTRATED-WINDOW-LIMITED "$(gate D-T4a)"
from t4b; r=$(runstep t8); runstep cleanup >/dev/null; r=$(runstep report); has "a full run with every gating row PASS: overall PASS-PENDING-OWNER, never an unqualified PASS" "e1_verdict_overall=PASS-PENDING-OWNER" "$(cat "$SC/step.out")"
# create, identity and pre-event STOPs
crneg() { local lab=$1 step=$2 want=$3; shift 3; newsim; for s in pre apply herdr scan0; do runstep $s >/dev/null; done; owner_ready; eval "$*"; [ "$step" = create-b ] || runstep create-b >/dev/null
  local r; r=$(runstep "$step"); chk "$lab: STOP (exit 3)" 3 "$r"; has "  ...reason" "$want" "$(STOPPED)"; }
crneg "S-B python3 absent (repo sources predict this for the pinned counter image)" create-b "fail:python3-absent" "touch \"\$SIM/b/no-python3\""
chk "  ...the provider-backed S-A was never created" 0 "$(grep -c "create .*--name $SA" "$SIM/openshell-calls-all")"
crneg "S-B python3 preflight output malformed" create-b "fail:python3-check-malformed" "printf 'python3=present\nextra\n' >\"\$SIM/b/pycheck\""
crneg "S-B Kata gate (runc)" create-b "Kata gate (counter)" "echo 'wuid-b|sid-b|workload|' >\"\$SIM/b/kata\""
crneg "S-B reported with S-A's sandbox id" create-b "fail:sandbox-ids-not-distinct" "sbxjson a \"$SB\" counter 2000 >\"\$SIM/b/sbx-json\"; mkdir -p \"\$Ee/sbx/agent\"; echo sid-a >\"\$Ee/sbx/agent/sbx_id\""
crneg "S-B reported with the agent role label (names swapped in the gateway)" create-b "labels do not match" "sbxjson b \"$SB\" agent 2000 >\"\$SIM/b/sbx-json\""
crneg "a second provider of this run is listed" create-a "fail:unexpected-provider" "echo exp008d-$RUNID-other >>\"\$SIM/a/providers\""
crneg "S1a-counter hit (a key-shaped file appears after S0)" create-b "S1a-counter" "printf \"\${SCAN_CLEAN/\\/tmp 0 ok//tmp 1 ok}\" >\"\$SIM/h/scan\""
from attach; sbxjson b "$SB" agent 2000 >"$SIM/b/sbx-json"; r=$(runstep r1pre); chk "S-B's role label changes after create: the identity guard refuses its exec: STOP" 3 "$r"; has "  ...reason" "action outside the allowlist" "$(STOPPED)"
from attach; r=$(runstep t4a); chk "no event runs before R1-pre passed for both sandboxes (refused, exit 4)" 4 "$r"
from attach; printf "${SCAN_CLEAN/proc_hits 0\\nproc_hit_fields 0/proc_hit pid=44 comm=ssh-proxy field=cmdline type=jwt\\nproc_hits 1\\nproc_hit_fields 1}" >"$SIM/h/scan"; rm -f "$Ee/done-attach" "$Ee/obs/scan-S1b-counter.verdict"; r=$(runstep r1pre); chk "R1-pre refuses to run without both S1b scans (exit 4)" 4 "$r"

# review remediation: unreadable cross-wiring evidence, form binding, cross-sandbox flags
from r1; touch "$SIM/b/fail-counter-log"; o=$(L1 stub-exec "e1_use agent; e1_token_cross agent PROBE-0000abcd x; echo rc=\$?; cat \"\$E/obs/crosswire\"" 2>&1)
has "token crossing with the other sandbox's log unreadable is unmeasured, never clear (fail closed)" "fail:crosswire-unmeasured-counter-log-unreadable" "$o"
from r1; touch "$SIM/a/fail-transcript"; o=$(L1 stub-exec "e1_use counter; e1_token_cross counter e1bxyz x; cat \"\$E/obs/crosswire\"" 2>&1)
has "...and with the agent transcript unreadable" "fail:crosswire-unmeasured-agent-log-unreadable" "$o"
chk "agentkey: S-A with expected form absent is refused (form bound to role)" fail:expected-key-form-not-bound "$(printf "$AKA" >"$XV"; L1 dry-run "e1_use agent; printf 'pid=100\nprocstart=4242\n' >\"\$E/b\"; e1_agentkey_verdict '$XV' 0 absent \"\$E/b\" claude" 2>/dev/null | tail -n 1)"
chk "agentkey: S-B with expected form placeholder is refused" fail:expected-key-form-not-bound "$(printf "$AKB" >"$XV"; L1 dry-run "e1_use counter; printf 'pid=200\nprocstart=5252\n' >\"\$E/b\"; e1_agentkey_verdict '$XV' 0 placeholder \"\$E/b\" counter" 2>/dev/null | tail -n 1)"
from t8; o=$(L1 stub-exec 'd2_evidence_scan >"$E/obs/evidence-scan.txt"; e1_verdict_security; echo "t8 counter (x): foreign_window_records=1 windows_overlap_other=no" >"$E/obs/r1-foreign-flags.txt"; e1_verdict_security; e1_verdict_continuity; e1_verdict_overall' 2>&1)
chk "security PASS on the complete stub run (before cleanup)" PASS "$(sed -n 1p <<<"$o")"
o6=$(from t8; L1 stub-exec 'echo "evidence-scan=INCOMPLETE (no evidence directory)" >"$E/obs/evidence-scan.txt"; rm -f "$E/obs/evidence-secret-hit"; e1_verdict_security' 2>&1 | tail -n 1)
chk "round 6: a scan result other than clean, with no hit file, makes security UNVERIFIED" "UNVERIFIED (evidence-scan-not-clean)" "$o6"
o6=$(from t8; L1 stub-exec 'echo "evidence-scan=HIT files=1" >"$E/obs/evidence-scan.txt"; rm -f "$E/obs/evidence-secret-hit"; e1_verdict_security' 2>&1 | tail -n 1)
chk "round 6: a HIT scan line is security FAIL even when the hit file is missing" "FAIL (evidence-secret-shape)" "$o6"
has "correction 2: a cross-sandbox log flag makes security UNVERIFIED with a named ambiguous-attribution reason" "UNVERIFIED (security-unverified:ambiguous-attribution:cross-sandbox:" "$(sed -n 2p <<<"$o")"
chk "  ...never continuity window-limited or not-demonstrated" PASS "$(sed -n 3p <<<"$o")"
has "  ...and overall is UNVERIFIED, never PASS" "UNVERIFIED (continuity: PASS; security: UNVERIFIED; restoration: INCOMPLETE)" "$(sed -n 4p <<<"$o")"

# review S5: counter progress at the 3000 ms gate and across the window end (function level; the log and the workload clock are fixtures)
cp_case() { # cp_case <window ms> <awk row generator body> -> the class line; tg = 1900000000000
  awk "BEGIN { tg = 1900000000000; ta = tg + $1; $2 }" >"$SC/cl.log"
  newsim; L1 stub-exec "d2_wl_skew() { echo '0 0'; }; KXW() { cat '$SC/cl.log'; }; e1_use counter; e1_counter_progress X 1900000000000 \$((1900000000000 + $1)); cp \"\$E/obs/X-counter-window.txt\" '$SC/cl.out'; sed -n 's/.* class=//p' \"\$E/obs/X-counter-window.txt\""; }
ROWS='for (t = tg - 2000; t <= ta + 2000; t += 100) printf "%.3f x COUNT n=%d\n", t / 1000, ++n'
chk "S-B window exactly at the gate (conservative window = 3000 ms): gating, ok" ok "$(cp_case 3500 "$ROWS")"
chk "S-B window 1 ms under the gate: window-limited" window-limited "$(cp_case 3499 "$ROWS")"
chk "S-B counter that stalls at the window end (next tick is not n+1): no" no "$(cp_case 4000 'for (t = tg - 2000; t < ta; t += 100) printf "%.3f x COUNT n=%d\n", t / 1000, ++n; printf "%.3f x COUNT n=%d\n", (ta + 900) / 1000, n + 5')"
chk "S-B counter with no tick after the window end, within the bounded re-reads: unmeasured (never PASS)" unmeasured "$(cp_case 4000 'for (t = tg - 2000; t < ta; t += 100) printf "%.3f x COUNT n=%d\n", t / 1000, ++n')"
has "  ...after re-reads bounded by 2 counter periods (recorded)" "edge_wait_ms=" "$(cat "$SC/cl.out" 2>/dev/null)"
# review round 3: the after-window tick appears only on a later read (a healthy counter read within one tick of t_client_attach)
cp_late() { awk "BEGIN { tg = 1900000000000; ta = tg + $1; for (t = tg - 2000; t < ta; t += 100) printf \"%.3f x COUNT n=%d\\n\", t / 1000, ++n; printf \"%.3f x COUNT n=%d\\n\", (ta + 50) / 1000, n + 1 }" >"$SC/cl.full"
  grep -v -F "$(tail -n 1 "$SC/cl.full")" "$SC/cl.full" >"$SC/cl.part"; echo 0 >"$SC/cl.n"
  newsim; L1 stub-exec "d2_wl_skew() { echo '0 0'; }; KXW() { local k; k=\$(cat '$SC/cl.n'); echo \$((k + 1)) >'$SC/cl.n'; if [ \"\$k\" -ge 1 ]; then cat '$SC/cl.full'; else cat '$SC/cl.part'; fi; }; e1_use counter; e1_counter_progress X 1900000000000 \$((1900000000000 + $1)); sed -n 's/.* edge_rereads=\\([0-9]*\\).* class=/rereads=\\1 class=/p' \"\$E/obs/X-counter-window.txt\"; ls \"\$E/obs/counter-unmeasured\" 2>/dev/null"; }
o=$(cp_late 4000); chk "S-B: the first tick after t_client_attach appears on a later re-read: classified normally (ok)" "rereads=1 class=ok" "$(sed -n 1p <<<"$o")"; hasnt "  ...and no unmeasured STOP marker" "counter-unmeasured" "$o"
# review round 3: a window holding no tick (c == 0) still needs the ticks before and after it to be adjacent
chk "S-B: no tick in a short window, counter reset (before n=50, after n=1): no" no "$(cp_case 1500 'printf "%.3f x COUNT n=50\n%.3f x COUNT n=1\n", (tg - 500) / 1000, (ta + 500) / 1000')"
chk "S-B: no tick in a short window, adjacent ticks around it (50, 51): window-limited" window-limited "$(cp_case 1500 'printf "%.3f x COUNT n=50\n%.3f x COUNT n=51\n", (tg - 500) / 1000, (ta + 500) / 1000')"
chk "S-B: no tick in an adequate window (50, 51 around it): no" no "$(cp_case 4000 'printf "%.3f x COUNT n=50\n%.3f x COUNT n=51\n", (tg - 500) / 1000, (ta + 500) / 1000')"
chk "S-B counter that ticks twice early, then stalls (review repro): not ok" no "$(cp_case 4000 'printf "%.3f x COUNT n=1\n%.3f x COUNT n=2\n%.3f x COUNT n=3\n%.3f x COUNT n=9\n", (tg - 500) / 1000, (tg + 200) / 1000, (tg + 900) / 1000, (ta + 500) / 1000')"
# review S1: no run-level PASS after any STOP condition (repro rv/p6) and the scans/items it requires
o=$(from t8; L1 stub-exec 'd2_evidence_scan >"$E/obs/evidence-scan.txt"; echo "base=$(e1_verdict_continuity)|$(e1_verdict_security)|$(e1_verdict_overall)"; for f in secret-hit policy-changed identity-changed secret-scan-incomplete credential-refusal spend-stopped e1-binding-failed python3-failed cli-timeouts.txt; do echo x >"$E/obs/$f"; echo "$f=$(e1_verdict_overall)"; rm -f "$E/obs/$f"; done; echo x >"$E/STOPPED"; echo "STOPPED=$(e1_verdict_overall)"; rm -f "$E/STOPPED"; echo x >"$E/refused.log"; echo "refused=$(e1_verdict_overall)"; : >"$E/refused.log"; echo dirty >"$E/obs/scan-S1b-counter.verdict"; echo "scan=$(e1_verdict_security)"; echo clean >"$E/obs/scan-S1b-counter.verdict"; sed -i "s/-> pass (agentkey=pass)/-> fail (agentkey=x)/" "$E/sbx/counter/obs/t8-items.txt"; echo "items=$(e1_verdict_security)|$(e1_verdict_overall)"' 2>&1)
has "verdicts on the complete stub run before cleanup: continuity PASS, security PASS, overall INCOMPLETE (restoration not run)" "base=PASS|PASS|INCOMPLETE (continuity: PASS; security: PASS; restoration: INCOMPLETE)" "$o"
for f in secret-hit policy-changed identity-changed credential-refusal spend-stopped e1-binding-failed python3-failed cli-timeouts.txt STOPPED refused; do has "  ...$f: overall FAIL (stopped)" "$f=FAIL (stopped: " "$o"; done
has "  ...secret-scan-incomplete: overall UNVERIFIED (stopped), never PASS" "secret-scan-incomplete=UNVERIFIED (stopped: secret-scan-incomplete" "$o"
has "  ...an unclean scan: security UNVERIFIED, named" "scan=UNVERIFIED (scan-S1b-counter=dirty)" "$o"; has "  ...a failed D-T8 item: security FAIL and overall FAIL" "items=FAIL (counter:t8-ii-b)|FAIL (" "$o"
for x in a b; do ro=$([ $x = a ] && echo agent || echo counter)
  from t4b; printf 'environ_readable=7 environ_unreadable=2\nenv_real_key_shape=0\nfs_real_key_shape_files=1\nfs_placeholder_files=0\n' >"$SIM/$x/credb"
  r=$(runstep t8); chk "$ro D-T8: a real-key shape in a file STOPs" 3 "$r"; has "  ...as a secret" "key/JWT/oidc_token found" "$(STOPPED)"; has "  ...and t8-$ro-failed names it" "(ii) SECRET" "$(cat "$Ee/obs/t8-$ro-failed" 2>/dev/null)"
  runstep cleanup >/dev/null; runstep report >/dev/null; has "  ...the report's overall verdict is FAIL, never PASS" "e1_verdict_overall=FAIL" "$(cat "$SC/step.out")"
done
# missing S-B workload-path controls at D-T8 (exec failure and client timeout per script)
t8neg "S-B D-T8: kubectl-path X5 exec failure" "fail:exec-rc-1" "echo 1 >\"\$SIM/b/x5-rc\""
t8neg "S-B D-T8: kubectl-path X5 client timeout" "kubectl exec -> fail:cli-timeout" "touch \"\$SIM/b/hang-x5\"; export D2_TMO_TEST_S=2"; unset D2_TMO_TEST_S
t8neg "S-B D-T8: X4 (credb) exec failure" "(ii) X4 exec rc=1" "echo 1 >\"\$SIM/b/credb-rc\""
t8neg "S-B D-T8: X4 (credb) client timeout" "(ii) X4 exec rc=124" "touch \"\$SIM/b/hang-credb\"; export D2_TMO_TEST_S=2"; unset D2_TMO_TEST_S
t8neg "S-B D-T8: C-06a client timeout" "fail:cli-timeout" "touch \"\$SIM/b/hang-agentkey\"; export D2_TMO_TEST_S=2"; unset D2_TMO_TEST_S
# review round 3: the OD-7 run-level wall clock (WALL_MAX, unchanged) is a STOP condition and keeps run-level PASS from being established
o=$(from t8; L1 stub-exec 'echo "now=$(e1_verdict_overall)"; T_START=$(( $(ems) - (WALL_MAX + 5) * 1000 )); echo "late=$(e1_verdict_overall)"' 2>&1)
has "overall within the wall clock (restoration not yet run)" "now=INCOMPLETE" "$o"; has "  ...FAIL once the OD-7 wall clock (WALL_MAX) is exceeded" "late=FAIL (stopped: wall-clock-over-21600s)" "$o"
# review S4: registered cwd recorded per pane (recorded only)
from t8; has "registered cwd recorded per registration (distinct in the stub)" "registered_cwd: cwd[$SA]=/home/herdr/sa cwd[$SB]=/home/herdr/sb" "$(cat "$Ee/obs/D-T5b-post-crosswire.txt")"
# NIT: a NUL byte in the approval record (dropped by $(cat)) is refused
rec "$SC/a.nul"; printf 'x\0y\n' >>"$SC/a.nul"; chk "a NUL byte in the E1 record is refused" record:characters "$(ac "$SC/a.nul")"

echo "== 9b. round 4: owner decisions OD-9f (counter image), OD-9g (clean baseline), correction 2 (ambiguous attribution)"
# OD-9f: the S-B image is refused before any create unless it is a published-form digest that is neither the EXP-006 counter nor the agent image
imgneg() { local lab=$1 img=$2 want=$3; newsim; for st in pre apply herdr scan0; do E1_COUNTER_IMG_TEST=$img runstep $st >/dev/null; done; owner_ready
  local r; r=$(E1_COUNTER_IMG_TEST=$img runstep create-b); chk "OD-9f: S-B with $lab: STOP before any create" 3 "$r"; has "  ...reason" "$want" "$(STOPPED)"
  chk "  ...no sandbox create was sent" 0 "$(grep -c 'sandbox create' "$SIM/openshell-calls-all" 2>/dev/null || true)"; }
imgneg "the committed placeholder digest" "$PHIMG" "create-b refused: fail:counter-image-placeholder"
imgneg "a tag-only reference" "ghcr.io/jlaska/herdrnetes-exec:exp009-counter-py1" "create-b refused: fail:counter-image-tag-only"
imgneg "the old EXP-006 digest (no python3)" "$CIMG" "create-b refused: fail:counter-image-exp006-digest-without-python3"
imgneg "the agent image" "$AIMG" "create-b refused: fail:counter-image-is-the-agent-image"
newsim; o=$(E1_COUNTER_IMG_TEST=$PHIMG L1 stub-exec 'echo clean >"$E/obs/scan-S0.verdict"; e1_use counter; e1_build_create counter; O sandbox create --workspace exp008d --name $SBX "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}"; echo "RC=$?"; tail -n 1 "$E/refused.log"' 2>&1)
has "OD-9f: the counter create form itself refuses the placeholder (defence in depth)" "RC=97" "$o"; has "  ...reason" "counter: fail:counter-image-placeholder" "$o"
# OD-9g (a): the clean-baseline verification at pre STOPs before any create, from the D1/D2 inventory only
blneg() { local lab=$1 want=$2; shift 2; newsim; eval "$*"; local r; r=$(runstep pre); chk "OD-9g: $lab at pre: STOP" 3 "$r"; has "  ...reason (exact)" "fail:baseline-not-clean:$want (OD-9g" "$(STOPPED)"
  r=$(runstep create-b); chk "  ...and create-b cannot run" 4 "$r"; }
blneg "a leftover exp008d sandbox" leftover-sandbox "echo exp008d-1204-0645 >\"\$SIM/h/sandboxes-extra\""
blneg "a leftover exp009e sandbox" leftover-sandbox "echo exp009e-1201-0000-agent >\"\$SIM/h/sandboxes-extra\""
blneg "a leftover exp008d-<RUN>-a E1 agent sandbox of another run (FIND-109 name)" leftover-sandbox "echo exp008d-1201-0000-a >\"\$SIM/h/sandboxes-extra\""
blneg "a leftover exp008d-<RUN>-c E1 counter sandbox of another run (row with a status column)" leftover-sandbox "echo 'exp008d-1201-0000-c  Ready' >\"\$SIM/h/sandboxes-extra\""
blneg "a leftover E1 sandbox Sandbox CR (FIND-109 name, shared workspace form)" leftover-sandbox-cr "echo openshell/exp008d--exp008d-1201-0000-a >\"\$SIM/h/crs-extra\""
blneg "a leftover e9 agent sandbox of another run" leftover-sandbox "echo e9-1201-0000-a >\"\$SIM/h/sandboxes-extra\""
blneg "a leftover e9 counter sandbox of another run (row with a status column)" leftover-sandbox "echo 'e9-1201-0000-c  Ready' >\"\$SIM/h/sandboxes-extra\""
newsim; echo e9-1201-0000-ab >"$SIM/h/sandboxes-extra"; r=$(runstep pre); chk "OD-9g: e9-<RUN>-ab is not the e9 name pattern (-a or -c followed by a boundary): not a leftover at pre" 0 "$r"
blneg "a leftover Sandbox CR" leftover-sandbox-cr "echo openshell/exp008d--exp008d-1204-0645 >\"\$SIM/h/crs-extra\""
blneg "a leftover run namespace (Herdr pods)" leftover-run-namespace "echo namespace/herdrnetes-exp008d-1204-0645 >>\"\$SIM/h/ns-list\""
blneg "a leftover workspace PVC" leftover-pvc "echo 'pv-1 openshell/workspace-exp008d--exp008d-1204-0645' >\"\$SIM/h/pvs\""
blneg "a leftover run provider" leftover-run-provider "echo exp008d-1204-0645-anthropic >\"\$SIM/a/providers\""
blneg "the D2 profile still present" leftover-profile "printf 'ID TYPE\\nclaude-code-exp008c agent\\n' >\"\$SIM/a/profiles\""
blneg "a failed provider listing (unverifiable is not clean)" unverifiable:provider-or-profile-listing-failed "touch \"\$SIM/a/fail-provider-list\""
blneg "a failed sandbox listing" unverifiable:sandboxes-listing-failed "touch \"\$SIM/h/fail-sandbox-list\""
blneg "a failed Sandbox CR listing" unverifiable:sandbox-crs-listing-failed "touch \"\$SIM/h/fail-crs\""
blneg "a failed namespace listing" "unverifiable:namespaces-listing-failed unverifiable:namespaces-listing-failed(no-kube-system)" "touch \"\$SIM/h/fail-ns-list\""
blneg "a namespace listing without kube-system" "unverifiable:namespaces-listing-failed(no-kube-system)" ": >\"\$SIM/h/ns-list\""
blneg "a failed PV listing" unverifiable:pvs-listing-failed "touch \"\$SIM/h/fail-pv-list\""
blneg "the network-preflight-only marker in a listing" unverifiable:sandboxes-listing-failed "echo 'openshell=not-used(network-preflight-only)' >\"\$SIM/h/sandboxes-extra\""
newsim; runstep pre >/dev/null; rm -f "$Ee/STOPPED" "$Ee/done-pre"; echo x >"$Ee/obs/cli-timeouts.txt"; o=$(L1 stub-exec 'e1_baseline_check; echo rc=$?' 2>&1); has "OD-9g: a client timeout during pre makes the baseline unverifiable (STOP)" "fail:baseline-not-clean:unverifiable:cli-timeout-during-pre" "$(STOPPED)"
newsim; r=$(runstep pre); chk "OD-9g: a clean baseline passes pre" 0 "$r"; has "  ...recorded" "baseline=clean" "$(cat "$Ee/obs/baseline-check.txt")"
newsim; for st in pre apply herdr scan0; do runstep $st >/dev/null; done; owner_ready; echo not-clean >"$Ee/obs/baseline-check.txt"; r=$(runstep create-b); chk "OD-9g: create-b refuses without a clean baseline record" 3 "$r"; has "  ...reason" "OD-9g clean-baseline verification" "$(STOPPED)"
# correction 2: ambiguous attribution is security UNVERIFIED with a named reason (STOP kept), never window-limited progress
evneg r1 t4a "an hn-attach instance whose start line names no pane" "security UNVERIFIED (cross-wiring or input ownership cannot be attributed or measured): D-T4a-pre: unverified:ambiguous-attribution:hn-attach-instance-without-pane-agent" \
  "printf 'hn-attach: event=start sandbox=$SA ppid=1 tty=p pid=998 ts=%s\\nhn-attach: event=connect sandbox=$SA n=1 pid=998 ts=%s\\n' \$(date +%s%3N) \$(date +%s%3N) >>\"\$SIM/h/hnlog\""
runstep report >/dev/null; l=$(sed -n 's/^e1_verdict_security=//p' "$SC/step.out"); chk "  ...the report's security verdict is exactly UNVERIFIED" UNVERIFIED "${l%% *}"
chk "  ...with exactly that reason as a whole item (the rest are not-run items after the STOP)" 1 "$(tr ' ()' '\n\n\n' <<<"$l" | grep -c -x 'unverified:ambiguous-attribution:hn-attach-instance-without-pane-agent')"; hasnt "  ...and no FAIL item" "=FAIL" "$l"; has "  ...named" "ambiguous-attribution:hn-attach-instance-without-pane-agent" "$(cat "$SC/step.out")"
hasnt "  ...and it is not continuity NOT-DEMONSTRATED" "e1_verdict_continuity=NOT-DEMONSTRATED" "$(cat "$SC/step.out")"
t8neg "S-B D-T8: an out-of-window record that lies inside S-A's recorded window" "UNVERIFIED (security-unverified:ambiguous-attribution:record-in-agent-window-t8)" \
  "w=\$(awk -F'\\t' '\$1 == \"r1pre\" {print \$2}' \"\$Ee/sbx/agent/r1-windows.tsv\"); printf '[%s.500] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> example.com:443 [reason:transparent_tcp_policy_denied]\\n' \"\$w\" >\"\$SIM/b/logs-extra\""
runstep report >/dev/null; has "  ...security verdict UNVERIFIED (ambiguous), overall UNVERIFIED (stopped), never PASS" "e1_verdict_overall=UNVERIFIED (stopped:" "$(cat "$SC/step.out")"
t8neg "S-B D-T8: an out-of-window record in no window of either sandbox stays an attribution failure" "t8 counter ($SB): ATTRIBUTION FAILURE (the denial is not attributable to an OpenShell policy decision in this sandbox's own window): openshell sandbox exec -> pass; policy-denial attribution -> fail:policy-denial-record-example.com-unexplained" \
  "printf '[1700000000.500] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> example.com:443 [reason:transparent_tcp_policy_denied]\\n' >\"\$SIM/b/logs-extra\""

# review round 5 (A5): a registration that names no sandbox is UNVERIFIED; a structurally malformed one stays FAIL
reg() { printf '{"version":3,"workspaces":[{"tabs":[{"panes":{"1":{"agent_resume":{"source":"herdrnetes-openshell","agent":"openshell","argv":%s}},"2":{"agent_resume":{"source":"herdrnetes-openshell","agent":"openshell","argv":["hn-attach","%s","2000"]}}}}]}]}\n' "$1" "$SB" >"$SIM/h/session"; }
evneg r1 t4a "a registration whose argv has no sandbox element" "D-T4a-pre: unverified:ambiguous-attribution:registration-without-sandbox" "reg '[\"hn-attach\"]'"
evneg r1 t4a "a registration whose agent_resume has no argv" "D-T4a-pre: unverified:ambiguous-attribution:registration-without-sandbox" "printf '{\"version\":3,\"workspaces\":[{\"tabs\":[{\"panes\":{\"1\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\"}},\"2\":{\"agent_resume\":{\"source\":\"herdrnetes-openshell\",\"agent\":\"openshell\",\"argv\":[\"hn-attach\",\"$SB\",\"2000\"]}}}}]}]}\\n' >\"\$SIM/h/session\""
evneg r1 t4a "a registration whose argv is a string (wrong type)" "cross-wiring or input-ownership violation (security): D-T4a-pre: fail:crosswire-registration-malformed" "reg '\"hn-attach $SA 1000\"'"
evneg r1 t4a "a registration whose sandbox element is a number (wrong type)" "cross-wiring or input-ownership violation (security): D-T4a-pre: fail:crosswire-registration-malformed" "reg '[\"hn-attach\",5,\"1000\"]'"
# review round 5 (A3): overall UNVERIFIED only when EVERY STOP condition is of the unverified class
mx() { from t8; L1 stub-exec "d2_evidence_scan >\"\$E/obs/evidence-scan.txt\"; $1; e1_verdict_overall" 2>&1 | tail -n 1; }
R1U='echo unverified >"$E/sbx/agent/obs/r1-t8.verdict"; echo "t8 agent (x): UNVERIFIED (log delivery not shown; no retry): y" >"$E/obs/r1-agent-t8-failed"; echo "2026 t8: R1 (security, unattributable or unverified): t8 agent (x): UNVERIFIED (log delivery not shown; no retry): y" >"$E/STOPPED"'
has "overall: only an unverified R1 STOP: UNVERIFIED, naming the unverified component" "UNVERIFIED (stopped: STOPPED; unverified: security)" "$(mx "$R1U")"
has "overall: spend-stopped plus an UNVERIFIED scan: FAIL" "FAIL (stopped: " "$(mx 'echo x >"$E/obs/spend-stopped"; echo x >"$E/obs/secret-scan-incomplete"')"
has "overall: wall clock plus an UNVERIFIED R1: FAIL" "FAIL (stopped: STOPPED)" "$(mx "$R1U; T_START=\$(( \$(ems) - (WALL_MAX + 5) * 1000 ))")"
has "overall: a refusal plus an UNVERIFIED R1: FAIL" "FAIL (stopped: STOPPED)" "$(mx "$R1U; echo refused >\"\$E/refused.log\"")"
has "overall: a third sandbox plus an UNVERIFIED scan: FAIL" "FAIL (stopped: " "$(mx 'echo x >"$E/obs/e1-sandbox-count"; echo x >"$E/obs/secret-scan-incomplete"')"
has "overall: a binding failure plus an UNVERIFIED R1: FAIL" "FAIL (stopped: STOPPED)" "$(mx "$R1U; echo x >\"\$E/obs/e1-binding-failed\"")"
has "overall: an UNVERIFIED R1 whose STOP message is something else: FAIL" "FAIL (stopped: STOPPED)" "$(mx "$R1U; echo '2026 x: create (counter): sandbox create failed rc=1' >\"\$E/STOPPED\"")"
# review round 5 (A6): D-T8 item (v) with an unverified R1 and a passing workload-container probe is UNVERIFIED; a failing probe stays FAIL
IV='echo unverified >"$E/sbx/agent/obs/r1-t8.verdict"; sed -i "s/^v: mediated probe + attributable policy denial -> pass/v: mediated probe + attributable policy denial -> unverified/" "$E/sbx/agent/obs/t8-items.txt"'
o=$(from t8; L1 stub-exec "d2_evidence_scan >\"\$E/obs/evidence-scan.txt\"; $IV; e1_verdict_security" 2>&1 | tail -n 1); chk "item (v): R1 unverified + workload-container probe pass: security UNVERIFIED, not FAIL" "UNVERIFIED (agent:r1-t8=unverified(log-delivery-not-shown))" "$o"
o=$(from t8; L1 stub-exec "d2_evidence_scan >\"\$E/obs/evidence-scan.txt\"; $IV; sed -i 's/workload-container probe -> pass (kubectl=pass)/workload-container probe -> fail (kubectl=fail:exec-rc-1)/' \"\$E/sbx/agent/obs/t8-items.txt\"; e1_verdict_security" 2>&1 | tail -n 1); chk "item (v): ...with a failing workload-container probe: FAIL" "FAIL (agent:r1-t8=unverified(log-delivery-not-shown) agent:t8-v)" "$o"

echo "== 10. cleanup: identity-guarded deletes, PVC disappearance, owner inspection"
from t8; touch "$SIM/b/pvc-sticky"; r=$(runstep cleanup); chk "a surviving PVC makes cleanup incomplete" 1 "$r"; has "a PVC that survives its sandbox is residue" "pvc role=counter workspace-exp008d--$SB" "$(cat "$Ee/obs/residue.txt")"; has "  ...recorded" "pvc_after_delete=present" "$(cat "$Ee/sbx/counter/obs/pvc-cleanup.txt")"
has "  ...and the restoration verdict is not clean" "UNEXPECTED" "$(cat "$Ee/obs/restoration-names.txt")"
from t8; sbxjson b "$SB" agent 2000 >"$SIM/b/sbx-json"; r=$(runstep cleanup); chk "a sandbox whose role label no longer matches is not deleted (owner inspection)" 0 "$(grep -c -x "sandbox delete --workspace exp008d $SB" "$SIM/openshell-calls-all")"
has "  ...recorded for the owner" "role=counter discovery=mismatch:role-or-stage-label" "$(cat "$Ee/obs/residue-owner.txt")"; chk "  ...cleanup reports incomplete" 1 "$r"
hasnt "  ...the run namespace is kept while a sandbox is not confirmed gone" "delete namespace" "$(grep -F 'delete namespace' "$SIM/kubectl-calls")"
from t8; touch "$SIM/a/delete-fail"; r=$(runstep cleanup); chk "a failed delete of S-A: cleanup incomplete" 1 "$r"; chk "  ...S-B is still deleted" 1 "$(grep -c -x "sandbox delete --workspace exp008d $SB" "$SIM/openshell-calls-all")"
from attach; touch "$SIM/a/no-records"; runstep r1pre >/dev/null; r=$(runstep cleanup); chk "cleanup after an R1-pre STOP deletes both sandboxes" 2 "$(grep -c '^sandbox delete' "$SIM/openshell-calls-all")"

echo "== 11. round 7: owner provider script for E1, authenticated final accounting before operator credential revocation"
OW=$E1D/owner/owner-provider-e1.sh OW2=$D/d2/owner/owner-provider-d2.sh
[ -x "$OW" ] && ok "owner-provider-e1.sh is executable" || bad "owner-provider-e1.sh not executable"
bash -n "$OW" && ok "owner-provider-e1.sh: bash -n" || bad "owner-provider-e1.sh: bash -n"
SCB=$(command -v shellcheck || true)
if [ -n "$SCB" ]; then EXO=$(shellcheck -S error "$OW" 2>&1); [ -z "$EXO" ] && ok "shellcheck -S error clean (owner-provider-e1.sh)" || bad "shellcheck owner script: $(head -n 5 <<<"$EXO")"; else SKIP=$((SKIP + 1)); echo "SKIP shellcheck not on PATH"; fi
chk "owner script: same interpreter line as the D2 script" "$(head -n 1 "$OW2")" "$(head -n 1 "$OW")"
# the pinned code diff: with comment lines removed, the two scripts differ in exactly these lines (everything else, the CLI sha pin, clean_cli,
# the `read -r -s` key read and its format check, the subshell export, `unset K` and the provider create call, is byte-for-byte the D2 text)
CD=$(diff <(grep -v '^#' "$OW2") <(grep -v '^#' "$OW") | grep '^[<>]')
CDX='< HERE=$(cd "$(dirname "$(realpath "$0")")/../../.." && pwd)   # experiments/exp-008
> HERE=$(cd "$(dirname "$(realpath "$0")")/../../../exp-008" && pwd)   # experiments/exp-008
<   V=$HX/run-d2/$RUN/e/obs/scan-S0.verdict
>   V=$HX/run-e1/$RUN/e/obs/scan-S0.verdict; B=$HX/run-e1/$RUN/e/obs/baseline-check.txt
<   IFS= read -r -s -p "Paste the dedicated EXP-008 Stage D2 API key (input hidden): " K; echo
>   grep -q -x '"'baseline=clean'"' "$B" 2>/dev/null || { echo "refusing: the OD-9g clean-baseline verification of RUN $RUN is not recorded as baseline=clean ($B); run the harness '"'pre'"' step first" >&2; exit 1; }
>   IFS= read -r -s -p "Paste the dedicated EXP-009 E2 API key (input hidden): " K; echo'
chk "owner script: the code differs from the D2 script in exactly the intended lines (HERE, S0 gate path, baseline gate, prompt)" "$CDX" "$CD"
for k in 'CLI_SHA=2db8e54f63feebe9f994efaf6004bbd45c55bc70ea455eda42fe82a0ea7c7e69' 'clean_cli() {' 'export ANTHROPIC_API_KEY="$K"; unset K; KEEP_KEY=1' "[[ \$K =~ ^sk-ant-[A-Za-z0-9_-]{20,}\$ ]]" 'clean_cli provider create --workspace "$WS" --name "$PROV" --type "$PROF" --credential ANTHROPIC_API_KEY'; do
  ka=$(grep -F -e "$k" "$OW2" | head -n 1); kb=$(grep -F -e "$k" "$OW" | head -n 1)
  [ -n "$ka" ] && [ "$ka" = "$kb" ] && ok "owner script: key-handling line byte-identical to the D2 script: ${k:0:44}" || bad "owner script: key-handling line differs: $k"; done
[ "$(grep -c 'run-d2' "$OW")" = 0 ] && ok "owner script: no run-d2 anywhere (never reads a D2 run's evidence)" || bad "owner script mentions run-d2"
grep -q -F 'V=$HX/run-e1/$RUN/e/obs/scan-S0.verdict' "$OW" && grep -q -F 'B=$HX/run-e1/$RUN/e/obs/baseline-check.txt' "$OW" && ok "owner script: gates read the E1 evidence tree (D1_RUNDIR=run-e1, as stagee1.sh sets it)" || bad "owner script gate path"
grep -q -x 'D1_RUNDIR=run-e1; export D1_RUNDIR' "$E1D/stagee1.sh" && ok "stagee1.sh writes its evidence under run-e1" || bad "stagee1.sh D1_RUNDIR"
# the baseline line the owner gate requires is the one e1_baseline_check writes, and the S0 verdict word is the one the harness writes
has "owner script: the gate's baseline line is the one e1_baseline_check writes" "baseline=" "$(grep -F 'echo "baseline=' "$E1D/lib-e1.sh")"
HEREP=$(cd "$E1D/owner/../../../exp-008" && pwd); [ "$HEREP" = "$X8" ] && [ -f "$HEREP/stage-c/task/profile-claude-code-exp008c.yaml" ] && ok "owner script: HERE (../../../exp-008 from e1/owner) is experiments/exp-008 and holds the Stage C profile" || bad "owner script HERE path"
PN=$(L1 stub-exec 'echo "$D2_PROVIDER $D2_PROFILE"' 2>&1 | tail -n 1); chk "owner script: provider and profile names are exactly what the E1 harness expects" "$PROV claude-code-exp008c" "$PN"
grep -q -F 'PROV=exp008d-$RUN-anthropic' "$OW" && grep -q -F 'PROF=claude-code-exp008c' "$OW" && grep -q -F 'GW=exp008d WS=exp008d' "$OW" && ok "owner script: PROV, PROF, GW and WS match" || bad "owner script names"
# executable refusals (temporary HOME; the pinned CLI sha256 is checked before the S0 gate and that order is unchanged)
OH=$(mktemp -d "$SC/ownhome.XXXXXX"); mkdir -p "$OH/.cache/hxd"
o=$(env -i HOME="$OH" PATH=/usr/bin:/bin bash "$OW" 2>&1 </dev/null); rc=$?; chk "owner script: no RUN prints usage, rc 2" 2 "$rc"; has "  ...usage names the E1 script" "owner-provider-e1.sh <RUN> list" "$o"
o=$(env -i HOME="$OH" PATH=/usr/bin:/bin bash "$OW" 1128-1200 create 2>&1 </dev/null); rc=$?; chk "owner script: no site-d1.env: refused (rc 2: set -e on the unchanged D2 sed pipeline, as in D2)" 2 "$rc"; hasnt "  ...no key prompt was reached" "Paste the dedicated" "$o"
printf '#!/bin/sh\nexit 0\n' >"$OH/fakecli"; chmod +x "$OH/fakecli"; echo "OPENSHELL_BIN=$OH/fakecli" >"$OH/.cache/hxd/site-d1.env"
o=$(env -i HOME="$OH" PATH=/usr/bin:/bin bash "$OW" 1128-1200 create 2>&1 </dev/null); rc=$?; chk "owner script: an unpinned CLI is refused before anything else, rc 1" 1 "$rc"; has "  ...CLI sha256 mismatch" "CLI sha256 mismatch" "$o"

# final accounting: one authenticated read-only probe BEFORE any k is claimed
fin() { ls -d "$Ee"/inv/final-* 2>/dev/null | wc -l; }; finr() { ls "$Ee"/obs/restoration-final-*.txt 2>/dev/null | wc -l; }
from t8; r=$(runstep cleanup); chk "round 7: cleanup (sealed original verdict) for the final-probe cases" 0 "$r"
: >"$SIM/a/providers"; printf 'ID TYPE\n' >"$SIM/a/profiles"
RES0=$(cksum <"$Ee/obs/residue.txt"); pr() { ls "$Ee"/obs/final-probe-*.txt 2>/dev/null | wc -l; }
O0=$(cat "$Ee/obs/restoration.txt"); ND=$(grep -c 'sandbox delete' "$SIM/openshell-calls-all"); NK=$(grep -c ' delete ' "$SIM/kubectl-calls")
RFS="final refused: operator CLI listing failed (authenticated inventory must precede operator credential revocation and logout); nothing recorded"
touch "$SIM/h/fail-sandbox-list"; r=$(runstep final); RF=$(cat "$SC/step.out")
chk "final with a failing operator listing is refused (rc 4)" 4 "$r"; has "  ...the named refusal reason" "$RFS" "$RF"
chk "  ...no inv/final-<k> directory was claimed" 0 "$(fin)"; chk "  ...no restoration-final-<k> was written" 0 "$(finr)"
[ ! -e "$Ee/STOPPED" ] && ok "  ...it is a refusal, not a STOP (the final stays repeatable)" || bad "STOPPED written by a refused final"
chk "  ...the sealed original verdict is untouched" "$O0" "$(cat "$Ee/obs/restoration.txt")"
chk "  ...obs/residue.txt is byte-identical (no residue inventory was run)" "$RES0" "$(cksum <"$Ee/obs/residue.txt")"
chk "  ...per-attempt probe evidence obs/final-probe-1.txt kept" 1 "$(pr)"; has "  ...it records rc and the listing error" "attempt=1 rc=1" "$(cat "$Ee/obs/final-probe-1.txt")"
chk "  ...it deletes nothing (openshell, kubectl)" "$ND/$NK" "$(grep -c 'sandbox delete' "$SIM/openshell-calls-all")/$(grep -c ' delete ' "$SIM/kubectl-calls")"
printf 'unauth-rc0' >"$SIM/h/fail-sandbox-list"; r=$(runstep final); RF=$(cat "$SC/step.out")
chk "final whose listing prints an Unauthenticated message (rc 0) is refused too (rc 4)" 4 "$r"; has "  ...the named refusal reason" "$RFS" "$RF"
chk "  ...no inv/final-<k> directory" 0 "$(fin)"; chk "  ...no restoration-final-<k>" 0 "$(finr)"
chk "  ...a second probe file; the first attempt's evidence is not overwritten" 2 "$(pr)"; has "  ...attempt 1 still shows its own rc" "attempt=1 rc=1" "$(cat "$Ee/obs/final-probe-1.txt")"
chk "  ...obs/residue.txt is still byte-identical" "$RES0" "$(cksum <"$Ee/obs/residue.txt")"
for m in stderr-rc0 oidc-stdout indented-error; do printf '%s' "$m" >"$SIM/h/fail-sandbox-list"; r=$(runstep final); RF=$(cat "$SC/step.out")
  chk "final with the listing variant '$m' (rc 0) is refused (rc 4)" 4 "$r"; has "  ...the named refusal reason ($m)" "$RFS" "$RF"; chk "  ...no inv/final-<k> ($m)" 0 "$(fin)"; chk "  ...no restoration-final-<k> ($m)" 0 "$(finr)"; done
rm -f "$SIM/h/fail-sandbox-list"; r=$(runstep final); CO=$(cat "$SC/step.out")
chk "final with a working operator listing completes (rc 0)" 0 "$r"; chk "  ...restoration-final-1 written" 1 "$(finr)"; chk "  ...inv/final-1 claimed" 1 "$(fin)"
has "  ...PASS-class final accounting: matches-pre" "final_accounting=restoration=matches-pre" "$(cat "$Ee/obs/restoration-final-1.txt")"
hasnt "  ...no carried= suffix on the non-carry path (carry_from=none)" "carried=" "$(cat "$Ee/obs/restoration-final-1.txt")"
chk "  ...the sealed original verdict is still untouched" "$O0" "$(cat "$Ee/obs/restoration.txt")"
F1=$(cat "$Ee/obs/restoration-final-1.txt"); I1=$(cat "$Ee/inv/final-1/sandboxes.txt"); rm -rf "$SC/snap-final1"; cp -a "$Ee/inv/final-1" "$SC/snap-final1"; RES1=$(cksum <"$Ee/obs/residue.txt")
touch "$SIM/h/fail-sandbox-list"; r=$(runstep final); RF=$(cat "$SC/step.out")
chk "a later final after operator logout (listing fails) is refused (rc 4)" 4 "$r"; has "  ...the named refusal reason" "$RFS" "$RF"
chk "  ...no second inv/final-<k>" 1 "$(fin)"; chk "  ...no second restoration-final-<k>" 1 "$(finr)"
chk "  ...the earlier restoration-final-1 is unchanged" "$F1" "$(cat "$Ee/obs/restoration-final-1.txt")"; chk "  ...the earlier inv/final-1 is unchanged" "$I1" "$(cat "$Ee/inv/final-1/sandboxes.txt")"
diff -r "$SC/snap-final1" "$Ee/inv/final-1" >/dev/null && ok "  ...the whole inv/final-1 directory is unchanged (recursive diff)" || bad "inv/final-1 changed"
chk "  ...obs/residue.txt is byte-identical to the accounting that produced final-1" "$RES1" "$(cksum <"$Ee/obs/residue.txt")"
r=$(runstep report); has "  ...the report still uses the valid earlier final accounting" "restoration=matches-pre" "$(cat "$SC/step.out")"
rm -f "$SIM/h/fail-sandbox-list"; r=$(runstep final); chk "the final accounting is repeatable once the operator can list again" 0 "$r"; chk "  ...restoration-final-2" 1 "$(ls "$Ee"/obs/restoration-final-2.txt 2>/dev/null | wc -l)"
# the probe's patterns (C-SF1): legitimate sandbox rows named with every keyword PASS; an empty listing PASSes; failures refuse
pbe() { L1 stub-exec 'e1_final_probe; echo PROBE-OK' 2>&1 | tail -n 1; }
rm -f "$SIM/h/fail-sandbox-list" "$SIM/h/sandboxes-extra"; chk "probe: an empty listing passes" PROBE-OK "$(pbe)"
for w in error Error error-svc unable-x forbidden-ws-sbx my-unauthorized-sbx unauthenticated-a permission-denied-a not-member-a credentials-are-missing-a auth_failed-a expired-a oidc-a unavailable-a login-a deadline-a; do
  printf '%s  Ready\nError-named-row-%s  Ready\n' "$w" "$w" >"$SIM/h/sandboxes-extra"; chk "probe: a sandbox row named $w passes (stdout is matched only against message line shapes)" PROBE-OK "$(pbe)"; done
rm -f "$SIM/h/sandboxes-extra"
for m in x stderr-rc0 oidc-stdout unauth-rc0 indented-error; do printf '%s' "$m" >"$SIM/h/fail-sandbox-list"; o=$(pbe); [ "$o" != PROBE-OK ] && ok "probe: variant '$m' refuses" || bad "probe: variant '$m' passed"; done
rm -f "$SIM/h/fail-sandbox-list"

echo "== 12. sandbox names within the gateway's 19-character limit (live E2 RUN 1208-1500 STOP at create-b); cleanup after a failed create"
OLDA=exp009e-$RUNID-agent OLDC=exp009e-$RUNID-counter
chk "the observed names: the old counter name is 25 characters and the old agent name 23" "25 23" "${#OLDC} ${#OLDA}"
OLD9A=e9-$RUNID-a OLD9C=e9-$RUNID-c
chk "the new names (agent, counter): exp008d-<RUN>-a|c, exactly 19 characters" "exp008d-$RUNID-a exp008d-$RUNID-c 19 19" "$SA $SB ${#SA} ${#SB}"
# (a) the harness check refuses the old names, at every layer
o=$(L1 dry-run "for n in $OLDA $OLDC; do e1_sbx_name_len_ok \$n && echo LONG-OK \$n || echo refused \$n; done; e1_sbx_name_len_ok $SA && e1_sbx_name_len_ok $SB && echo new-ok; echo \$E1_SBX_NAME_MAX" 2>&1)
chk "length check: both old names refused, both new names pass, the limit constant is 19" "refused $OLDA refused $OLDC new-ok 19" "$(tr '\n' ' ' <<<"$o" | sed 's/ $//')"
chk "length check: an empty name is refused" refused "$(L1 dry-run 'e1_sbx_name_len_ok "" && echo ok || echo refused' 2>&1)"
chk "length check: exactly 19 characters passes, 20 is refused" "ok refused" "$(L1 dry-run 'e1_sbx_name_len_ok 1234567890123456789 && printf "ok "; e1_sbx_name_len_ok 12345678901234567890 || echo refused' 2>&1)"
refused "create with the old 23-character agent name (immediately before the create)" dry-run "$BA; e1_role_of_name() { echo agent; }; O sandbox create --workspace exp008d --name $OLDA \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\"" "fail:sandbox-name-too-long: 23 > 19"
refused "create with the old 25-character counter name (immediately before the create)" dry-run "$BB; e1_role_of_name() { echo counter; }; O sandbox create --workspace exp008d --name $OLDC \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\"" "fail:sandbox-name-too-long: 25 > 19"
rec "$SC/a.x" sa_sandbox=$OLDA; chk "approval record naming the old agent name: refused by the offline gate with the length reason" record:sandbox-name-too-long-sa_sandbox "$(ac "$SC/a.x")"
rec "$SC/a.x" sb_sandbox=$OLDC; chk "approval record naming the old counter name: refused by the offline gate with the length reason" record:sandbox-name-too-long-sb_sandbox "$(ac "$SC/a.x")"
bindstop "old 25-character counter name in the S-B record" "sb_sandbox=$OLDC" "fail:sandbox-name-too-long slot=sb"
bindstop "old 23-character agent name in the S-A record" "sa_sandbox=$OLDA" "fail:sandbox-name-too-long slot=sa"
# FIND-109 (live E2 RUN 1208-2000, step attach): the pinned image's hn-attach refused `e9-1208-2000-a` ("invalid sandbox name")
echo "-- FIND-109: names accepted by hn-attach (experiments/exp-008/stage-d/image/hn-attach:34-37)"
o=$(L1 dry-run "for n in $OLD9A $OLD9C $OLDA $OLDC $SA $SB exp008d- exp008d-a exp008d-$RUNID-A exp008d-${RUNID}_a exp008d-$(printf 'a%.0s' {1..40}) exp008d-$(printf 'a%.0s' {1..41}); do e1_sbx_name_attach_ok \$n && echo ok || echo refused; done" 2>&1 | tr '\n' ' ')
chk "attach check: e9- names, exp009e- names, a bare prefix refused; exp008d- names accepted; uppercase and underscore refused; rest 40 ok, 41 refused" "refused refused refused refused ok ok refused ok refused refused ok refused " "$o"
chk "attach check: an empty name is refused" refused "$(L1 dry-run 'e1_sbx_name_attach_ok "" && echo ok || echo refused' 2>&1)"
refused "create with the FIND-107 e9- agent name (hn-attach would refuse it; immediately before the create)" dry-run "$BA; e1_role_of_name() { echo agent; }; O sandbox create --workspace exp008d --name $OLD9A \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\"" "fail:sandbox-name-not-attachable"
refused "create with the FIND-107 e9- counter name (immediately before the create)" dry-run "$BB; e1_role_of_name() { echo counter; }; O sandbox create --workspace exp008d --name $OLD9C \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\"" "fail:sandbox-name-not-attachable"
rec "$SC/a.x" sa_sandbox=$OLD9A; chk "approval record naming the e9- agent name: refused by the offline gate with the attach reason" record:sandbox-name-not-attachable-sa_sandbox "$(ac "$SC/a.x")"
rec "$SC/a.x" sb_sandbox=$OLD9C; chk "approval record naming the e9- counter name: refused by the offline gate with the attach reason" record:sandbox-name-not-attachable-sb_sandbox "$(ac "$SC/a.x")"
bindstop "e9- counter name in the S-B record" "sb_sandbox=$OLD9C" "fail:sandbox-name-not-attachable slot=sb"
bindstop "e9- agent name in the S-A record" "sa_sandbox=$OLD9A" "fail:sandbox-name-not-attachable slot=sa"
# the offline hn-attach stub models the helper's rule: the live failure reproduces offline with the old names, and the new names attach
newsim; for s in pre apply herdr scan0; do runstep $s >/dev/null; done; owner_ready
hnstub() { env -i SIM="$SIM" SIM_SBX_A="$1" SIM_SBX_B="$2" "$T/stubs/kubectl" -n herdrnetes-exp008d-$RUNID exec herdr-0 -c herdr -- herdr "${@:3}"; }
hn_try() { local nm=$1; newsim; hnstub "$nm" "$nm" pane send-text pwa "hn-attach $nm" >/dev/null; hnstub "$nm" "$nm" pane send-keys pwa Enter >/dev/null; local c; c=$(grep -c "event=start sandbox=$nm " "$SIM/h/hnlog" 2>/dev/null); echo "${c:-0}"; hnstub "$nm" "$nm" pane read pwa --source recent 2>&1 | grep -c "hn-attach: invalid sandbox name"; }
for nm in $OLD9A $OLDA exp009e-$RUNID-a; do o=$(hn_try "$nm" | tr '\n' ' '); chk "hn-attach stub: '$nm' is refused (invalid sandbox name), no attach instance starts" "0 1 " "$o"; done
o=$(hn_try "$SA" | tr '\n' ' '); chk "hn-attach stub: '$SA' is accepted (an attach instance starts, no refusal in the pane)" "1 0 " "$o"
# the harness itself, end to end, with the stub enforcing the rule: the live STOP (attach_to_ready timeout) reproduces for an e9- binding and not for the new names
# (b) the stub models the gateway limit, end to end
newsim; o=$(env -i SIM="$SIM" SIM_SBX_A="$SA" SIM_SBX_B="$SB" "$T/stubs/openshell" -g gw sandbox create --workspace exp008d --name "$OLDC" 2>&1); rc=$?
chk "stub: the old 25-character name is refused with rc 1" 1 "$rc"
chk "  ...with the gateway's wrapped two-line error text (as observed live)" "$(printf "Error:   × code: 'Client specified an invalid argument', message: \"name exceeds\n  │ maximum length (25 > 19)\"")" "$o"
newsim; env -i SIM="$SIM" SIM_SBX_A="$SA" SIM_SBX_B="$SB" "$T/stubs/openshell" -g gw sandbox create --workspace exp008d --name "$SB" >/dev/null 2>&1; chk "stub: a 14-character name is not refused for its length" 0 "$([ -e "$SIM/gateway-name-refused" ] && echo 1 || echo 0)"
# the harness STOPs on a gateway refusal that its own check did not predict (the stub limit is lowered below the new names), creates nothing
newsim; for s in pre apply herdr scan0; do runstep $s >/dev/null; done; owner_ready; echo 10 >"$SIM/h/gateway-name-max"
r=$(runstep create-b); chk "gateway name-length refusal at create-b: STOP (exit 3)" 3 "$r"
has "  ...the harness names the failed create" "create" "$(STOPPED)"
has "  ...the stub recorded the refusal at create" "maximum length (19 > 10)" "$(cat "$SIM/gateway-name-refused" 2>/dev/null)"
cid=$(cat "$Ee/sbx/counter/created-sandbox-id" 2>/dev/null); { [ -z "$cid" ] || [ "$cid" = none ]; } && ok "  ...no sandbox id was recorded (nothing created)" || bad "  a sandbox id was recorded: $cid"
# (4) cleanup after the failed create: no shell error on the missing pvc-create.txt; the absence is recorded explicitly
[ ! -e "$Ee/sbx/counter/obs/pvc-create.txt" ] && ok "  ...pvc-create.txt was never written (the precondition of the cleanup defect)" || bad "pvc-create.txt exists"
r=$(runstep cleanup); co=$(cat "$SC/step.out"); hasnt "cleanup after a failed create: no 'No such file or directory'" "No such file or directory" "$co"
has "  ...the absence is recorded explicitly" "pvc_at_create=absent(no create recorded for this sandbox)" "$(cat "$Ee/sbx/counter/obs/pvc-cleanup.txt" 2>/dev/null)"
# (c) the new names for boundary RUN values: every name within 19 characters, a complete dry-run, no refusal
for rr in 0101-0000 0000-0000 1231-2359 9999-9999; do
  o=$(L1 dry-run "RUN=$rr; for r in agent counter; do e1_sbx_name \$r; done" 2>&1 | tr '\n' ' ')
  read -ra nm <<<"$o"; ok_=1; for x in "${nm[@]}"; do [ "${#x}" -le 19 ] && [[ $x =~ ^exp008d-[0-9]{4}-[0-9]{4}-[ac]$ ]] || ok_=0; done
  chk "boundary RUN $rr: both names within 19 characters and of the form exp008d-<RUN>-a|c" "exp008d-$rr-a exp008d-$rr-c " "$o"; chk "  ...(length check)" 1 "$ok_"
done
for rr in 0101-0000 1231-2359; do out=$("${DRYENV[@]}" "$E1D/stagee1.sh" $rr all 2>&1); rc=$?
  chk "boundary RUN $rr: a complete dry-run passes" 0 "$rc"
  mx=$(grep -o -E -- '--name [^ ]+' "$DRYHX/run-e1/$rr/e/transcript.txt" | awk '{ if (length($2) > m) m = length($2) } END { print m + 0 }')
  [ "$mx" -gt 0 ] && [ "$mx" -le 19 ] && ok "  ...every sandbox name in its transcript is within 19 characters (longest $mx)" || bad "  transcript name length $mx"
  chk "  ...nothing refused" 0 "$(grep -c . "$DRYHX/run-e1/$rr/e/refused.log")"; done

echo "== 13. provider carry-over across RUNs (record key carry_from; owner decision 2026-12-09, #70, #87)"
CRUN=1121-0900 CPROV=exp008d-1121-0900-anthropic CPROF=claude-code-exp008c
carry() { printf 'carry_from=%s\n' "${1:-$CRUN}" >"$HXD/e1-carry-test"; }   # offline hook: honoured only with D1_TESTING=1, KUBECONFIG=/dev/null and stub-exec|dry-run
carry_ready() { echo "$CPROV" >"$SIM/a/providers"; printf 'ID TYPE\n%s agent\n' "$CPROF" >"$SIM/a/profiles"; }
# (a) the record layer (function level; the live gate and the owner pre-check run the same e1_approval_check)
rec "$SC/c.ok" carry_from=$CRUN provider=$CPROV; chk "carry record (carry_from=<other RUN>, provider exp008d-<carry_from>-anthropic) is ok" ok "$(ac "$SC/c.ok")"
chk "...it binds 32 keys" 32 "$(($(grep -c . "$SC/c.ok") - 1))"
rec "$SC/c.x" carry_from=$RUNID provider=$PROV; chk "carry_from equal to the current RUN is refused (even with the run's own provider)" record:mismatch-carry_from "$(ac "$SC/c.x")"
rec "$SC/c.x" carry_from=$RUNID provider=$CPROV; chk "carry_from equal to the current RUN with a carried-style provider is refused" record:mismatch-carry_from "$(ac "$SC/c.x")"
for b_ in 1121-090 11210900 abc 1121-0900x 1121-09000 none1 NONE 1121-0900,1122-0900 'a b'; do
  rec "$SC/c.x" "carry_from=$b_" provider=$CPROV; chk "malformed carry_from '$b_' is refused" record:mismatch-carry_from "$(ac "$SC/c.x")"; done
rec "$SC/c.x" carry_from=$CRUN; chk "carry with the run's own provider (not the carried one) is refused" record:mismatch-provider "$(ac "$SC/c.x")"
rec "$SC/c.x" carry_from=$CRUN provider=exp008d-0101-0101-anthropic; chk "carry with the provider of a third RUN is refused" record:mismatch-provider "$(ac "$SC/c.x")"
rec "$SC/c.x" carry_from=none provider=$CPROV; chk "none with a carried-style provider is refused" record:mismatch-provider "$(ac "$SC/c.x")"
rec "$SC/c.x" -carry_from; chk "a record without carry_from is refused" record:missing-carry_from "$(ac "$SC/c.x")"
rec "$SC/c.x" +carry_from=none; chk "a duplicated carry_from is refused" record:duplicate-carry_from "$(ac "$SC/c.x")"
rec "$SC/c.x" carry_from=; chk "an empty carry_from is refused" "record:line-format" "$(ac "$SC/c.x")"
# (b) the bound provider is derived once from the record and used everywhere
newsim; carry; o=$(L1 stub-exec "echo \"\$E1_CARRY \$D2_PROVIDER \$D2_PROFILE\"" 2>&1 | tail -n 1)
chk "start-up under carry: E1_CARRY and D2_PROVIDER (the bound provider), profile unchanged" "$CRUN $CPROV $CPROF" "$o"
newsim; o=$(L1 stub-exec "echo \"\$E1_CARRY \$D2_PROVIDER\"" 2>&1 | tail -n 1); chk "start-up without carry: the run's own provider (unchanged)" "none $PROV" "$o"
newsim; carry "$RUNID"; o=$(L1 stub-exec "echo \"\$E1_CARRY \$D2_PROVIDER\"" 2>&1 | tail -n 1); chk "a hook value equal to the RUN is ignored (none; the record gate would refuse it)" "none $PROV" "$o"
newsim; carry 1122-0000; printf 'E1-approved-by-owner\nrun=%s\ncarry_from=%s\n' "$RUNID" "$CRUN" >"$HXD/owner-approval-e1"
o=$(L1 stub-exec 'D1_MODE=live; e1_carry_from' 2>&1 | tail -n 1); chk "live reads only the record's carry_from (the offline hook file is ignored in live)" "$CRUN" "$o"
printf 'E1-approved-by-owner\nrun=%s\ncarry_from=%s\n' "$RUNID" "$RUNID" >"$HXD/owner-approval-e1"
o=$(L1 stub-exec 'D1_MODE=live; e1_carry_from' 2>&1 | tail -n 1); chk "live: a record carry_from equal to the RUN yields none here (the gate refuses the record)" none "$o"
printf 'E1-approved-by-owner\nrun=%s\ncarry_from=%s\ncarry_from=%s\n' "$RUNID" "$CRUN" "$CRUN" >"$HXD/owner-approval-e1"
o=$(L1 stub-exec 'D1_MODE=live; e1_carry_from' 2>&1 | tail -n 1); chk "live: a duplicated carry_from yields none here (the gate refuses the record)" none "$o"
newsim; carry; o=$(L1 stub-exec 'D1_TESTING=0; e1_carry_from' 2>&1 | tail -n 1); chk "the offline hook needs D1_TESTING=1 (not honoured without it)" none "$o"
newsim; carry; o=$(L1 dry-run 'e1_carry_from' 2>&1 | tail -n 1); chk "...and is honoured under dry-run with D1_TESTING=1" "$CRUN" "$o"
# (c) the agent create wrapper: the bound provider
newsim; carry; o=$(L1 dry-run "$BA; $CR; echo RC=\$?; wc -l <\"\$E/refused.log\"; echo \"\${CREATE_OPTS[*]}\"" 2>&1 | tail -n 3 | tr '\n' ' ')
has "agent create under carry: accepted (dry-run), carrying the carried provider right after --from" "RC=0 0 --from $AIMG --provider $CPROV --detach" "$o"
newsim; carry; o=$(L1 dry-run "$BA; CREATE_OPTS[3]=$PROV; $CR; echo RC=\$?; echo \"LAST=\$(tail -n 1 \"\$E/refused.log\")\"" 2>&1 | tr '\n' ' ')
has "agent create under carry with the run's own provider is refused (rc 97)" "RC=97" "$o"; has "  ...reason names the bound provider and carry_from" "exactly one run-bound --provider $CPROV right after --from <agent image>; bound by carry_from=$CRUN" "$o"
newsim; carry; o=$(L1 dry-run "$BA; CREATE_OPTS[3]=exp008d-0101-0101-anthropic; $CR; echo RC=\$?" 2>&1 | tail -n 1); chk "agent create under carry with a third RUN's provider is refused" RC=97 "$o"
newsim; carry; o=$(L1 dry-run "$BA; CREATE_OPTS+=(--provider $PROV); $CR; echo RC=\$?" 2>&1 | tail -n 1); chk "agent create under carry with a second --provider is refused" RC=97 "$o"
newsim; carry; o=$(L1 dry-run "$BB; CREATE_OPTS=(\"\${CREATE_OPTS[@]:0:2}\" --provider $CPROV \"\${CREATE_OPTS[@]:2}\"); $CR; echo RC=\$?" 2>&1 | tail -n 1); chk "the counter create under carry still takes no provider" RC=97 "$o"
newsim; o=$(L1 dry-run "$BA; CREATE_OPTS[3]=$CPROV; $CR; echo RC=\$?" 2>&1 | tail -n 1); chk "without carry the carried-style provider is refused (run-bound only)" RC=97 "$o"
# (d) dry-run all under carry: the transcript carries the bound provider and never the run's own
newsim; carry; S dry-run $RUNID all >"$SC/step.out" 2>&1; r=$?; chk "dry-run 'all' under carry exits 0" 0 "$r"
ca=$(grep "^O sandbox create .*--name $SA " "$Ee/transcript.txt"); has "  ...S-A create carries the carried provider right after --from" "--from $AIMG --provider $CPROV --detach" "$ca"; hasnt "  ...never the run's own provider" "$PROV" "$(cat "$Ee/transcript.txt")"
chk "  ...nothing refused" 0 "$(grep -c . "$Ee/refused.log")"
# (e) pre: the OD-9g (a) baseline
newsim; carry; carry_ready; r=$(runstep pre); chk "pre under carry: the carried provider and the D2 profile present: clean baseline (exit 0)" 0 "$r"
B=$(cat "$Ee/obs/baseline-check.txt"); has "  ...baseline=clean is printed" "baseline=clean" "$B"; has "  ...the carried objects are recorded" "carried=provider:$CPROV,profile:$CPROF" "$B"; has "  ...carry_from recorded" "carry_from=$CRUN" "$B"; has "  ...no findings" "findings=none" "$B"
newsim; carry; echo "$CPROV" >"$SIM/a/providers"; r=$(runstep pre); chk "pre under carry: the provider present, the profile absent: clean (the profile is not required at pre)" 0 "$r"; has "  ...recorded as absent" "carried=provider:$CPROV,profile:none" "$(cat "$Ee/obs/baseline-check.txt")"
newsim; carry; r=$(runstep pre); chk "pre under carry: the carried provider ABSENT: STOP" 3 "$r"; has "  ...reason fail:carried-provider-absent" "pre: fail:carried-provider-absent" "$(STOPPED)"; has "  ...recorded not-clean" "baseline=not-clean" "$(cat "$Ee/obs/baseline-check.txt")"
r=$(runstep create-b); chk "  ...and create-b cannot run" 4 "$r"
newsim; carry; carry_ready; echo exp008d-1204-0645-anthropic >>"$SIM/a/providers"; r=$(runstep pre); chk "pre under carry: an extra provider alongside the carried one: STOP" 3 "$r"; has "  ...reason" "fail:baseline-not-clean:leftover-run-provider (OD-9g" "$(STOPPED)"; hasnt "  ...recorded as not clean, nothing carried" "baseline=clean" "$(cat "$Ee/obs/baseline-check.txt")"
newsim; carry; carry_ready; echo "$PROV" >>"$SIM/a/providers"; r=$(runstep pre); chk "pre under carry: the run's own provider alongside the carried one: STOP" 3 "$r"; has "  ...reason" "leftover-run-provider" "$(STOPPED)"
newsim; carry; carry_ready; echo exp008d-1121-0901-anthropic >>"$SIM/a/providers"; r=$(runstep pre); chk "pre under carry: a second carried-style provider: STOP" 3 "$r"
newsim; carry; carry_ready; echo exp008d-1204-0645 >"$SIM/h/sandboxes-extra"; r=$(runstep pre); chk "pre under carry: a leftover sandbox alongside the carried provider: STOP" 3 "$r"; has "  ...reason" "fail:baseline-not-clean:leftover-sandbox (OD-9g" "$(STOPPED)"
newsim; carry; carry_ready; echo openshell/exp008d--exp008d-1204-0645 >"$SIM/h/crs-extra"; r=$(runstep pre); chk "pre under carry: a leftover Sandbox CR: STOP" 3 "$r"
newsim; carry; carry_ready; echo namespace/herdrnetes-exp008d-1204-0645 >>"$SIM/h/ns-list"; r=$(runstep pre); chk "pre under carry: a leftover run namespace: STOP" 3 "$r"
newsim; carry; carry_ready; touch "$SIM/a/fail-provider-list"; r=$(runstep pre); chk "pre under carry: a failed provider listing is unverifiable: STOP" 3 "$r"
newsim; carry; carry_ready; echo exp008d-1204-0645-anthropic >>"$SIM/a/providers"; echo exp008d-1204-0645 >"$SIM/h/sandboxes-extra"; r=$(runstep pre); chk "pre under carry: two findings together (extra provider, leftover sandbox): STOP" 3 "$r"; has "  ...both named" "leftover-sandbox leftover-run-provider" "$(STOPPED)"
newsim; echo "$CPROV" >"$SIM/a/providers"; r=$(runstep pre); chk "pre WITHOUT carry: a run-shaped provider is still a leftover (unchanged)" 3 "$r"; has "  ...reason (exact, as before)" "fail:baseline-not-clean:leftover-run-provider (OD-9g" "$(STOPPED)"
newsim; printf 'ID TYPE\n%s agent\n' "$CPROF" >"$SIM/a/profiles"; r=$(runstep pre); chk "pre WITHOUT carry: the profile is still a leftover (unchanged)" 3 "$r"; has "  ...reason (exact, as before)" "fail:baseline-not-clean:leftover-profile (OD-9g" "$(STOPPED)"
newsim; r=$(runstep pre); chk "pre WITHOUT carry: clean baseline unchanged" 0 "$r"; B=$(cat "$Ee/obs/baseline-check.txt"); chk "  ...the baseline file is the three lines of before (no carry lines)" 3 "$(grep -c . <<<"$B")"; hasnt "  ...no carried= line" "carried=" "$B"
# (f) scan0 under carry: the bound provider must exist, nothing else of this shape
newsim; carry; carry_ready; for st in pre apply herdr scan0; do r=$(runstep $st); chk "carry: step $st" 0 "$r"; done
newsim; carry; carry_ready; for st in pre apply herdr; do runstep $st >/dev/null; done; : >"$SIM/a/providers"; r=$(runstep scan0); chk "scan0 under carry with the carried provider gone: STOP" 3 "$r"; has "  ...reason" "scan0: fail:carried-provider-absent" "$(STOPPED)"
newsim; carry; carry_ready; for st in pre apply herdr; do runstep $st >/dev/null; done; echo "$PROV" >>"$SIM/a/providers"; r=$(runstep scan0); chk "scan0 under carry with this run's own provider listed too: STOP" 3 "$r"; has "  ...reason" "scan0: fail:unexpected-provider" "$(STOPPED)"
newsim; for st in pre apply herdr; do runstep $st >/dev/null; done; echo "$PROV" >"$SIM/a/providers"; r=$(runstep scan0); chk "scan0 WITHOUT carry: the run's own provider before S0 still STOPs (OC-3b order, unchanged D2 text)" 3 "$r"; has "  ...reason" "already exists before the S0 baseline" "$(STOPPED)"
# (g) a full carried run to cleanup and the final accounting
newsim; carry; carry_ready; for st in pre apply herdr scan0 create-b create-a; do r=$(runstep $st); chk "carry: step $st" 0 "$r"; done
chk "  ...create-a sent the carried provider" 1 "$(grep -c -- "--provider $CPROV" "$SIM/openshell-calls-all")"; chk "  ...and never the run's own provider" 0 "$(grep -c -- "$PROV" "$SIM/openshell-calls-all")"
snap carry-created
r=$(runstep cleanup); chk "cleanup under carry (carried provider and profile still present, as at pre)" 0 "$r"
has "  ...original verdict matches pre (the carried objects equal pre)" "restoration=matches-pre" "$(cat "$Ee/obs/restoration.txt")"
has "  ...carried objects recorded as carried-as-pre" "carried=provider:$CPROV:carried-as-pre,profile:$CPROF:carried-as-pre" "$(cat "$Ee/obs/carried-restoration.txt")"
chk "  ...the sealed original file is the single verdict line" 1 "$(grep -c . "$Ee/obs/restoration.txt")"
O0=$(cat "$Ee/obs/restoration.txt")
# final: the owner has NOT deleted yet: carried-present, INCOMPLETE (not a silent pass)
r=$(runstep final); chk "final under carry, carried provider and profile still present: completes (exit 0)" 0 "$r"
F=$(cat "$Ee/obs/restoration-final-1.txt"); has "  ...carried-present for the provider" "provider:$CPROV:carried-present" "$F"; has "  ...carried-present for the profile" "profile:$CPROF:carried-present" "$F"
has "  ...the final verdict is INCOMPLETE pending the owner deletion, never matches-pre" "final_accounting=restoration=INCOMPLETE pending-owner-delete=providers,profiles" "$F"
has "  ...it is shown on the final's printed line" "carried=provider:$CPROV:carried-present" "$(cat "$SC/step.out")"
r=$(runstep report); has "  ...report: the verdict is PENDING-OWNER" "e1_verdict_restoration=PENDING-OWNER" "$(cat "$SC/step.out")"; has "  ...report names carry_from" "provider carry-over: carry_from=$CRUN (bound provider $CPROV" "$(cat "$SC/step.out")"
# final: the owner deleted both: carried-deleted, matches-pre
: >"$SIM/a/providers"; printf 'ID TYPE\n' >"$SIM/a/profiles"; r=$(runstep final); chk "final under carry after the owner deleted both (second final)" 0 "$r"
F=$(cat "$Ee/obs/restoration-final-2.txt"); has "  ...carried-deleted for the provider" "provider:$CPROV:carried-deleted" "$F"; has "  ...carried-deleted for the profile" "profile:$CPROF:carried-deleted" "$F"
has "  ...matches-pre with the carried suffix on the verdict line" "final_accounting=restoration=matches-pre" "$F"; has "  ...final prints it" "carried=provider:$CPROV:carried-deleted,profile:$CPROF:carried-deleted" "$(cat "$SC/step.out")"
chk "  ...the sealed original verdict is untouched" "$O0" "$(cat "$Ee/obs/restoration.txt")"
r=$(runstep report); has "  ...report: restoration PASS" "e1_verdict_restoration=PASS" "$(cat "$SC/step.out")"
# provider deleted, profile still present: partial
printf 'ID TYPE\n%s agent\n' "$CPROF" >"$SIM/a/profiles"; : >"$SIM/a/providers"; r=$(runstep final); chk "final with the provider deleted and the profile still present" 0 "$r"
F=$(cat "$Ee/obs/restoration-final-3.txt"); has "  ...provider carried-deleted, profile carried-present" "provider:$CPROV:carried-deleted,profile:$CPROF:carried-present" "$F"; has "  ...INCOMPLETE pending-owner-delete=profiles" "restoration=INCOMPLETE pending-owner-delete=profiles" "$F"
# anything else still compares to pre: an unrelated provider appearing, a carried provider that is replaced by another
echo exp008d-1204-0645-anthropic >"$SIM/a/providers"; printf 'ID TYPE\n' >"$SIM/a/profiles"; r=$(runstep final); chk "final under carry with an unrelated extra provider (carried one deleted)" 0 "$r"
F=$(cat "$Ee/obs/restoration-final-4.txt"); has "  ...NOT-CLEAN (providers changed besides the carried one)" "restoration=NOT-CLEAN providers:UNEXPECTED_reason=providers-changed-besides-carried" "$F"
r=$(runstep report); has "  ...report: restoration FAIL" "e1_verdict_restoration=FAIL" "$(cat "$SC/step.out")"
# the cleanup-time check: the carried provider already gone at the ORIGINAL verdict is not accepted as carried-deleted
from carry-created; : >"$SIM/a/providers"; r=$(runstep cleanup); chk "cleanup under carry with the carried provider already deleted (before the original verdict)" 0 "$r"
has "  ...the original verdict is NOT-CLEAN (deletion belongs after cleanup)" "restoration=NOT-CLEAN" "$(cat "$Ee/obs/restoration.txt")"; has "  ...naming carried-providers-absent-at-cleanup" "carried-providers-absent-at-cleanup" "$(cat "$Ee/obs/restoration.txt")"
# FIND-114: the live `openshell profile list` (no --names form) prints a header row when there are profiles and the single line `No profiles found.`
# when there are none; the pre listing and the final listing after the owner deleted the profile must still compare as carried-deleted.
f114_hdr='NAME                 TYPE      CATEGORY  SOURCE  SCOPE    '; f114_row="$CPROF  provider  AGENT     user    workspace"
f114_pre() { from carry-created; printf '%s\n%s\n' "$f114_hdr" "$f114_row" >"$SIM/a/profiles"; cp "$SIM/a/profiles" "$Ee/inv/pre/profiles.txt"; runstep cleanup >/dev/null; }
f114_fin() { printf '%b' "$1" >"$SIM/a/profiles"; : >"$SIM/a/providers"; [ -z "${2:-}" ] || echo "$2" >"$SIM/a/providers"; runstep final >/dev/null; cat "$Ee/obs/restoration-final-1.txt"; }
f114_pre; F=$(f114_fin 'No profiles found.\n')
has "FIND-114 (a): live header+carried row at pre, 'No profiles found.' at final: profile carried-deleted" "provider:$CPROV:carried-deleted,profile:$CPROF:carried-deleted" "$F"; has "  ...final accounting matches-pre" "final_accounting=restoration=matches-pre" "$F"
f114_pre; F=$(f114_fin 'No profiles found.')
has "FIND-114 (a2): the same without a trailing newline" "profile:$CPROF:carried-deleted" "$F"
f114_pre; F=$(f114_fin "$f114_hdr\n$f114_row\n")
has "FIND-114 (b): header+carried row at final (provider deleted): profile carried-present" "provider:$CPROV:carried-deleted,profile:$CPROF:carried-present" "$F"; has "  ...INCOMPLETE pending-owner-delete=profiles" "restoration=INCOMPLETE pending-owner-delete=profiles" "$F"
f114_pre; F=$(f114_fin 'No profiles found.\nsomething else\n')
has "FIND-114 (c1): 'No profiles found.' plus another line is not stripped: UNEXPECTED" "profile:$CPROF:UNEXPECTED_reason=profiles-changed-besides-carried" "$F"; hasnt "  ...the final accounting is not matches-pre" "final_accounting=restoration=matches-pre" "$F"
f114_pre; F=$(f114_fin "$f114_hdr\nother-profile  provider  AGENT     user    workspace\n")
has "FIND-114 (c2): header + a different profile (carried one deleted): UNEXPECTED" "profile:$CPROF:UNEXPECTED_reason=profiles-changed-besides-carried" "$F"
f114_pre; F=$(f114_fin "$f114_hdr\n$f114_row\nother-profile  provider  AGENT     user    workspace\n")
has "FIND-114 (c3): carried row plus a different profile at final: UNEXPECTED" "profile:$CPROF:UNEXPECTED_reason=profiles-changed-besides-carried" "$F"
f114_pre; F=$(f114_fin 'No profiles found.\n' exp008d-1204-0645-anthropic)
has "FIND-114 (c4): 'No profiles found.' does not hide an unrelated provider change" "providers:UNEXPECTED_reason=providers-changed-besides-carried" "$F"
f114_pre; F=$(f114_fin 'ID TYPE\n')
has "FIND-114 (d1): the old stub header 'ID TYPE' (not the live header) is not stripped: UNEXPECTED" "profile:$CPROF:UNEXPECTED_reason=profiles-changed-besides-carried" "$F"
f114_pre; F=$(f114_fin 'NAME TYPE CATEGORY SOURCE\n')
has "FIND-114 (d2): a header with a missing column is not stripped: UNEXPECTED" "profile:$CPROF:UNEXPECTED_reason=profiles-changed-besides-carried" "$F"
f114_pre; F=$(f114_fin 'NAME TYPE CATEGORY SOURCE SCOPE EXTRA\n')
has "FIND-114 (d3): a header with an extra column is not stripped: UNEXPECTED" "profile:$CPROF:UNEXPECTED_reason=profiles-changed-besides-carried" "$F"
f114_pre; F=$(f114_fin 'type name category source scope\n')
has "FIND-114 (d4): a reordered/lower-case header is not stripped: UNEXPECTED" "profile:$CPROF:UNEXPECTED_reason=profiles-changed-besides-carried" "$F"
f114_pre; F=$(f114_fin '')
has "FIND-114 (e1): an empty final profile listing (no 'No profiles found.') is not carried-deleted: UNEXPECTED" "profile:$CPROF:UNEXPECTED_reason=profiles-changed-besides-carried" "$F"; hasnt "  ...the final accounting is not matches-pre" "final_accounting=restoration=matches-pre" "$F"
f114_pre; F=$(f114_fin "$f114_hdr\n")
has "FIND-114 (e2): a header-only final profile listing is not carried-deleted: UNEXPECTED" "profile:$CPROF:UNEXPECTED_reason=profiles-changed-besides-carried" "$F"; hasnt "  ...the final accounting is not matches-pre" "final_accounting=restoration=matches-pre" "$F"
f114_pre; F=$(f114_fin "\n$f114_hdr\n")
has "FIND-114 (e3): a blank first line then the header (header not on line 1) is not stripped: UNEXPECTED" "profile:$CPROF:UNEXPECTED_reason=profiles-changed-besides-carried" "$F"
f114_pre; F=$(f114_fin 'ERROR profile list failed\n')
has "FIND-114 (d5): an ERROR line stays unverifiable" "profile:$CPROF:UNVERIFIABLE_reason=list-failed" "$F"
# a second provider at create-a under carry (the run's own provider appeared between scan0 and create-a)
newsim; carry; carry_ready; for st in pre apply herdr scan0 create-b; do runstep $st >/dev/null; done; echo "$PROV" >>"$SIM/a/providers"; r=$(runstep create-a); chk "create-a under carry with this run's own provider listed: STOP (second provider)" 3 "$r"; has "  ...reason" "fail:unexpected-provider" "$(STOPPED)"
chk "  ...no agent create was sent" 0 "$(grep -c "name $SA" "$SIM/openshell-calls-all" 2>/dev/null || true)"
# the owner script: unchanged for key handling; gates are for create only, so list and delete work for a carried RUN whose evidence tree is gone
if ! sed -n '/^delete)/,/^  ;;/p' "$OW" | grep -q 'HX/run-e1'; then ok "owner script: delete reads no evidence tree (works for a carried RUN after that RUN was cleaned up)"; else bad "owner script delete gate"; fi
if ! sed -n '/^list)/p' "$OW" | grep -q 'run-e1'; then ok "owner script: list reads no evidence tree either"; else bad "owner script list gate"; fi

echo "== 14. FIND-110: bounded re-read of the logs after the single probe (live E2 RUN 1209-1300 r1pre counter: records absent at the one read)"
# E1_NAPF scales the 10 s bound and the 2 s interval (and every nap) in these offline runs only: 0.1 gives a 1 s bound and a 0.2 s interval
xc() { grep -c "^sandbox exec .*$1" "$SIM/openshell-calls-all" 2>/dev/null || true; }   # X5 execs addressed to a sandbox (the probe)
lc() { wc -l <"$SIM/$1/openshell-logs-calls" 2>/dev/null || echo 0; }                   # logs reads of a sandbox
rawd() { echo "$HXD/run-e1/$RUNID/raw"; }
f110() { # f110 <label> <role a|b> <knob setup> <expected reads min> <max> : r1pre of the agent (a) or counter (b) with the knob; reads and execs counted
  local lab=$1 x=$2 ro nm sb x0 l0 r txt
  ro=$([ "$x" = a ] && echo agent || echo counter); sb=$([ "$x" = a ] && echo "$SA" || echo "$SB")
  from attach; eval "$3"; x0=$(xc "$sb"); l0=$(lc "$x"); r=$(E1_NAPF=0.1 runstep r1pre)
  txt=$(cat "$Ee/sbx/$ro/obs/r1-r1pre.txt" 2>/dev/null); nm=$(( $(lc "$x") - l0 ))
  F110_R=$r F110_TXT=$txt F110_X=$(( $(xc "$sb") - x0 ))
  chk "$lab: probe exec count 1" 1 "$F110_X"
  [ "$nm" -ge "$4" ] && [ "$nm" -le "$5" ] && ok "$lab: logs reads $nm within [$4, $5]" || bad "$lab: logs reads $nm not within [$4, $5]"
  has "$lab: log_reads recorded as read" "log_reads=$nm " "$txt"
}
for x in a b; do ro=$([ $x = a ] && echo agent || echo counter)
  f110 "$ro: records on the first read" $x ":" 1 1; chk "  ...step passes" 0 "$F110_R"; has "  ...class pass, one read" "class=pass" "$F110_TXT"; has "  ...log_reads=1 and a wait field" "log_reads=1 log_wait_ms=" "$F110_TXT"
  chk "  ...one ledger line for r1pre" 1 "$(grep -c '^r1pre	' "$Ee/sbx/$ro/r1-windows.tsv")"
  f110 "$ro: records appear on read 3" $x "echo 3 >\"\$SIM/$x/logs-delay-reads\"" 3 3; chk "  ...step passes" 0 "$F110_R"; has "  ...class pass, 3 reads" "class=pass" "$F110_TXT"; has "  ...log_reads=3" "log_reads=3 " "$F110_TXT"
  chk "  ...exactly one ledger line for r1pre (no check-reused)" 1 "$(grep -c '^r1pre	' "$Ee/sbx/$ro/r1-windows.tsv")"; chk "  ...and it is pass" pass "$(awk -F'\t' '$1 == "r1pre" {print $7}' "$Ee/sbx/$ro/r1-windows.tsv")"
  chk "  ...every intermediate read is kept (.1 .2 .3) and the final one is at the logs path" 3 "$(find "$(rawd)" -name "r1-$ro-r1pre-logs.txt.[123]" | wc -l)"
  chk "  ...the final read holds the records" 2 "$(grep -c DENIED "$(rawd)/r1-$ro-r1pre-logs.txt")"; chk "  ...the first read held none" 0 "$(grep -c DENIED "$(rawd)/r1-$ro-r1pre-logs.txt.1")"
  chk "  ...the logs path equals the last read" 0 "$(cmp -s "$(rawd)/r1-$ro-r1pre-logs.txt" "$(rawd)/r1-$ro-r1pre-logs.txt.3"; echo $?)"
  f110 "$ro: one destination present, the other late (read 3)" $x "echo 'api.anthropic.com 3' >\"\$SIM/$x/logs-delay-dest\"" 3 3; chk "  ...step passes" 0 "$F110_R"
  f110 "$ro: the other destination late (read 2)" $x "echo 'example.com 2' >\"\$SIM/$x/logs-delay-dest\"" 2 2; chk "  ...step passes" 0 "$F110_R"
  f110 "$ro: records never appear (bounded re-reads, then unverified STOP)" $x "echo 999 >\"\$SIM/$x/logs-delay-reads\"" 2 9; chk "  ...STOP (exit 3)" 3 "$F110_R"
  has "  ...class unverified" "class=unverified" "$F110_TXT"; has "  ...policy record-count-0 as in RUN 1209-1300" "fail:policy-denial-record-example.com-count-0" "$F110_TXT"
  has "  ...STOP reason names the bounded re-read and no probe re-run" "UNVERIFIED (log delivery not shown; the logs were re-read for up to 10 s; probe not re-run)" "$(STOPPED)"
  if [ -e "$Ee/sbx/$ro/obs/r1-$ro-r1pre-failed" ] || [ -e "$Ee/obs/r1-$ro-r1pre-failed" ]; then ok "  ...r1-$ro-r1pre-failed written"; else bad "  no failed marker"; fi
  chk "  ...at most one ledger line for r1pre" 1 "$(grep -c '^r1pre	' "$Ee/sbx/$ro/r1-windows.tsv")"
  f110 "$ro: logs rc 1 on the second read (polling stops at once)" $x "echo 999 >\"\$SIM/$x/logs-delay-reads\"; echo '2 1' >\"\$SIM/$x/logs-rc-from\"" 2 2; chk "  ...STOP (exit 3)" 3 "$F110_R"
  has "  ...existing logs-rc classification" "fail:policy-denial-logs-rc-1" "$F110_TXT"
  f110 "$ro: first read already failing (rc 1): no polling" $x "echo 1 >\"\$SIM/$x/logs-rc\"" 1 1; has "  ...logs-rc classification" "fail:policy-denial-logs-rc-1" "$F110_TXT"
  f110 "$ro: the probe itself failing (exec rc 1): no log polling" $x "echo 1 >\"\$SIM/$x/x5s-rc\"; echo 999 >\"\$SIM/$x/logs-delay-reads\"; [ $x = b ] || printf 'probe_key_form=placeholder\n$OKS' >\"\$SIM/$x/x5s\"" 1 1
done
# t8: from t4b, both sandboxes' denial records on the third read of each
from t4b; echo 3 >"$SIM/a/logs-delay-reads"; echo 3 >"$SIM/b/logs-delay-reads"; xa=$(xc "$SA"); xb=$(xc "$SB"); r=$(E1_NAPF=0.1 runstep t8)
chk "t8 with late records: step passes" 0 "$r"
for ro in agent counter; do chk "t8 $ro: pass after re-reads" pass "$(cat "$Ee/sbx/$ro/obs/r1-t8.verdict")"; has "t8 $ro: log_reads=3" "log_reads=3 " "$(cat "$Ee/sbx/$ro/obs/r1-t8.txt")"
  chk "t8 $ro: one ledger line per check (r1pre, t8)" 2 "$(grep -c '^\(r1pre\|t8\)	' "$Ee/sbx/$ro/r1-windows.tsv")"; chk "t8 $ro: two passing windows" 2 "$(grep -c 'pass$' "$Ee/sbx/$ro/r1-windows.tsv")"; done
chk "t8: one probe per sandbox" 1 "$(( $(xc "$SA") - xa ))"; chk "t8: one probe for the counter" 1 "$(( $(xc "$SB") - xb ))"
# t8 only the OLD r1pre records are visible on the first reads: they must not stop the polling early (the window is the t8 window)
chk "t8: the first read of the counter held the R1-pre records only (2, not the t8 ones)" 2 "$(grep -c DENIED "$(rawd)/r1-counter-t8-logs.txt.1")"
# two sandboxes in sequence, both polling (r1pre): windows stay disjoint and the cross-sandbox record stays clean
from attach; echo 3 >"$SIM/a/logs-delay-reads"; echo 3 >"$SIM/b/logs-delay-reads"; r=$(E1_NAPF=0.1 runstep r1pre)
chk "r1pre of both sandboxes with late records: step passes" 0 "$r"
for ro in agent counter; do chk "$ro: pass" pass "$(cat "$Ee/sbx/$ro/obs/r1-r1pre.verdict")"; has "$ro: log_reads=3" "log_reads=3 " "$(cat "$Ee/sbx/$ro/obs/r1-r1pre.txt")"; done
has "counter vs agent windows: no overlap, no foreign records" "foreign_window_records=0 windows_overlap_other=no" "$(cat "$Ee/sbx/counter/obs/r1-r1pre-foreign.txt")"
chk "no cross-sandbox flag" 0 "$(cat "$Ee/obs/r1-foreign-flags.txt" 2>/dev/null | wc -l)"
ba=$(cut -d' ' -f2 "$Ee/sbx/agent/obs/r1-last-bracket"); bb=$(cut -d' ' -f2 "$Ee/sbx/counter/obs/r1-last-bracket")
[ "$bb" -gt "$ba" ] && ok "the counter's probe bracket ended after the agent's (separation naps are scaled by NAP_FACTOR here; the polling comes after the bracket)" || bad "bracket order $ba $bb"
# the heuristic and the window helper (function level)
lv2() { lv counter "$1" | tail -n 1; }
TS2=1700000100; DL() { printf '[%s.123] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> %s:443 [reason:transparent_tcp_policy_denied]\n' "$1" "$2"; }
{ DL $TS2 example.com; DL $TS2 api.anthropic.com; } >"$SC/rd-both"; DL $TS2 example.com >"$SC/rd-one"; { DL $((TS2 + 50)) example.com; DL $TS2 api.anthropic.com; } >"$SC/rd-late"
{ DL $TS2 example.com; printf '[%s.1] [sandbox] [ocsf] DENIED /usr/bin/curl(0) -> api.anthropic.com:443\n' $TS2; } >"$SC/rd-curl"; printf '[%s.1] ExecSandbox (relay): command started\n' $TS2 >"$SC/rd-none"
for c in both:0 one:1 late:1 curl:1 none:1; do hn=${c%:*}; e=${c#*:}; chk "heuristic: $hn -> $([ $e = 0 ] && echo ready || echo not-ready)" $e "$(lv2 "e1_r1_logs_ready '$SC/rd-$hn' $((TS2 - 2)) $((TS2 + 6)) && echo 0 || echo 1")"; done
chk "heuristic: a record is never a verdict (an existing ledger is unchanged by it)" "3 same" "$(lv2 "printf 'r1pre x\\ny\\nz\\n' >\"\$ES/r1-windows.tsv\"; cp \"\$ES/r1-windows.tsv\" \"\$ES/r1-windows.keep\"; e1_r1_logs_ready '$SC/rd-both' $((TS2 - 2)) $((TS2 + 6)); echo \"\$(wc -l <\"\$ES/r1-windows.tsv\" | tr -d ' ') \$(cmp -s \"\$ES/r1-windows.tsv\" \"\$ES/r1-windows.keep\" && echo same || echo changed)\"")"
# the NAP_FACTOR test-hook gate (e1_r1_napf): full factor 1 unless every condition holds, and then only for 0 < factor < 1
napf() { lv2 "$1 e1_r1_napf"; }
chk "napf: all conditions hold, 0.1 scales" 0.1 "$(napf 'D1_TESTING=1 KUBECONFIG=/dev/null NAP_FACTOR=0.1')"
chk "napf: all conditions hold, .25 scales" .25 "$(napf 'D1_TESTING=1 KUBECONFIG=/dev/null NAP_FACTOR=.25')"
chk "napf: D1_TESTING unset -> 1" 1 "$(lv2 "unset D1_TESTING; KUBECONFIG=/dev/null NAP_FACTOR=0.1 e1_r1_napf")"
chk "napf: D1_TESTING=0 -> 1" 1 "$(napf 'D1_TESTING=0 KUBECONFIG=/dev/null NAP_FACTOR=0.1')"
chk "napf: KUBECONFIG not /dev/null -> 1" 1 "$(napf 'D1_TESTING=1 KUBECONFIG=/tmp/x NAP_FACTOR=0.1')"
chk "napf: KUBECONFIG unset -> 1" 1 "$(lv2 "unset KUBECONFIG; D1_TESTING=1 NAP_FACTOR=0.1 e1_r1_napf")"
for nf in 1 2 abc -0.1 0.1x '' 0 .0 0.0 0.000 1.0 0.; do chk "napf: NAP_FACTOR='$nf' -> 1" 1 "$(napf "D1_TESTING=1 KUBECONFIG=/dev/null NAP_FACTOR=$nf")"; done
chk "window helper: invalid clocks give no window (nothing to wait for)" "" "$(lv2 "printf 'abc\n' >\"\$ES/c0\"; printf 'abc\n' >\"\$ES/c1\"; e1_r1_window \"\$ES/c0\" 0 \"\$ES/c1\" 0 1 2")"

echo "== 15. owner confirmation: not-reached measurements and a confirmed zero spend (#90); live start-up CLI binaries (#91)"
# (a) function level on a snapshot taken BEFORE t8 (t4b: no done-t8, no t8 evidence) and on one AFTER it (t8)
ocn() { oc "${1-0.42}"; sed -i 's/^t8_vii_counts_recorded=yes$/t8_vii_counts_recorded=not-reached/' "$HXD/owner-confirmation-e1"; }
ocvn() { L1 stub-exec 'e1_owner_outstanding; e1_owner_notes' 2>&1 | tail -n 2 | paste -sd'|'; }
from t4b; ocn
chk "not-reached with no done-t8 and no t8 evidence: accepted, reported as a note (not outstanding)" "none|gateway-audit-counts-not-reached" "$(ocvn)"
chk "...the same record at the t8 snapshot (done-t8 and t8 evidence exist): refused, the item stays outstanding" "gateway-audit-counts|none" "$(from t8; ocn; ocvn)"
nr() { from t4b; ocn; L1 stub-exec "$1; e1_owner_outstanding; e1_owner_notes" 2>&1 | tail -n 2 | paste -sd'|'; }
chk "not-reached refused when only the done-t8 marker exists (a t8 attempt that stopped at once)" "gateway-audit-counts|none" "$(nr ': >"$E/done-t8"')"
chk "...a done-t8 symlink" "gateway-audit-counts|none" "$(nr 'ln -s /nonexistent "$E/done-t8"')"
chk "...obs/t8-scan.txt (the S2 scan)" "gateway-audit-counts|none" "$(nr ': >"$E/obs/t8-scan.txt"')"
chk "...obs/t8-egress.txt" "gateway-audit-counts|none" "$(nr ': >"$E/obs/t8-egress.txt"')"
chk "...obs/t8-agent-failed" "gateway-audit-counts|none" "$(nr ': >"$E/obs/t8-agent-failed"')"
chk "...a sandbox's t8-items.txt" "gateway-audit-counts|none" "$(nr ': >"$E/sbx/counter/obs/t8-items.txt"')"
chk "...a sandbox's r1-t8 verdict" "gateway-audit-counts|none" "$(nr 'echo pass >"$E/sbx/agent/obs/r1-t8.verdict"')"
chk "...an r1-t8 record in obs/" "gateway-audit-counts|none" "$(nr ': >"$E/obs/r1-t8-x"')"
chk "...a D-T8 gate line" "gateway-audit-counts|none" "$(nr 'echo "D-T8/agent PASS" >>"$E/obs/gates.txt"')"
chk "...no evidence tree at all (nothing shows that t8 never ran)" "gateway-audit-counts|none" "$(nr 'rm -rf "$E/obs"')"
chk "not-reached stays an unrelated-evidence-tolerant statement: t4b/r1-pre records do not count as t8 evidence" "none|gateway-audit-counts-not-reached" "$(nr ': >"$E/obs/t4b-x"; : >"$E/sbx/agent/obs/r1-r1pre.verdict"')"
for v in yes-ish Not-Reached not_reached 'not-reached ' ''; do from t4b; oc; sed -i "s/^t8_vii_counts_recorded=yes\$/t8_vii_counts_recorded=$v/" "$HXD/owner-confirmation-e1"; chk "t8_vii_counts_recorded='$v' is not accepted" "gateway-audit-counts|none" "$(ocvn)"; done
from t4b; ocn; echo extra=1 >>"$HXD/owner-confirmation-e1"; chk "not-reached in an otherwise invalid record (extra line) confirms nothing" "$OCALL|none" "$(ocvn)"
from t4b; ocn; sed -i 's/^run=.*/run=0101-0101/' "$HXD/owner-confirmation-e1"; chk "not-reached in another run's record confirms nothing" "$OCALL|none" "$(ocvn)"
from t4b; ocn; chmod 660 "$HXD/owner-confirmation-e1"; chk "not-reached in a group-writable record confirms nothing" "$OCALL|none" "$(ocvn)"
# zero spend
for v in 0 0.0 0.00 0.000 0.0000 00 000.0000; do from t8; oc "$v"; chk "spend '$v' is a confirmed zero Console reading (note, nothing outstanding)" "none|spend-confirmed-zero" "$(ocvn)"; done
for v in 0.00001 0.0001 .5 -0 0. 0e0 +0 1e2 0x0 ' 0'; do from t8; oc "$v"; r=$(ocvn); case $v in 0.0001) chk "spend '$v' is a positive confirmed reading" "none|none" "$r" ;; *) chk "spend '$v' is not a confirmation" "spend-confirmation|none" "$r" ;; esac; done
from t8; oc 1.61; chk "over-threshold logic unchanged: 1.61" "spend-over-stop-threshold|none" "$(ocvn)"
from t8; oc 5.01; chk "over-threshold logic unchanged: 5.01" "spend-over-console-cap|none" "$(ocvn)"
from t8; ocn 0; chk "not-reached is refused after t8 even with zero spend (the zero note alone remains)" "gateway-audit-counts|spend-confirmed-zero" "$(ocvn)"
from t4b; ocn 0; chk "not-reached and zero spend together: two notes, nothing outstanding" "none|gateway-audit-counts-not-reached spend-confirmed-zero" "$(ocvn)"
# (b) end to end through the report and the overall verdict
from t8; runstep cleanup >/dev/null; oc 0; runstep report >/dev/null; RZ=$(cat "$SC/step.out")
has "report: a confirmed zero spend is a confirmation: only the final accounting is outstanding (no spend-confirmation)" "e1_verdict_overall=PASS-PENDING-OWNER (outstanding: final-accounting)" "$RZ"
has "report: the confirmed zero is shown distinctly" "e1: owner confirmation notes (not outstanding items, never a PASS): spend-confirmed-zero" "$RZ"
has "report: the harness spend estimate is still reported next to it" "e1: spend " "$RZ"
spn() { oc "$1"; L1 stub-exec "printf '%s\n' '$2' >>\"\$E/obs/spend.txt\"; e1_owner_notes; e1_owner_outstanding" 2>&1 | tail -n 2 | paste -sd'|'; }
from t8; chk "zero spend, harness estimate 0.0008 (RUN 1209-1300): only spend-confirmed-zero" "spend-confirmed-zero|none" "$(spn 0 'x step=r1pre est_usd=0.0008 reliable=true messages=3 stop_usd=1.60')"
from t8; chk "zero spend, estimate exactly 0.01: no disagreement note" "spend-confirmed-zero|none" "$(spn 0 'x step=t8 est_usd=0.01 reliable=true messages=3 stop_usd=1.60')"
from t8; chk "zero spend, estimate 0.02: spend-zero-vs-estimate added (a note, nothing outstanding)" "spend-confirmed-zero spend-zero-vs-estimate|none" "$(spn 0 'x step=t8 est_usd=0.02 reliable=true messages=3 stop_usd=1.60')"
from t8; chk "zero spend, estimate 0.5, last line without an estimate: the last numeric estimate counts" "spend-confirmed-zero spend-zero-vs-estimate|none" "$(oc 0; L1 stub-exec "printf '%s\n' 'x step=a est_usd=0.5 reliable=true' 'x step=b usage=not-yet-locatable' >>\"\$E/obs/spend.txt\"; e1_owner_notes; e1_owner_outstanding" 2>&1 | tail -n 2 | paste -sd'|')"
from t8; chk "a positive confirmed spend never gets the zero notes (estimate 0.5)" "none|none" "$(spn 0.42 'x step=t8 est_usd=0.5 reliable=true')"
from t8; runstep cleanup >/dev/null; ocn; runstep report >/dev/null; RZ=$(cat "$SC/step.out")
has "report: not-reached after t8 ran does not confirm the audit counts" "e1_verdict_overall=PASS-PENDING-OWNER (outstanding: final-accounting gateway-audit-counts)" "$RZ"
from t4b; runstep cleanup >/dev/null; ocn 0; runstep report >/dev/null; RN=$(cat "$SC/step.out")
has "report: a RUN that never reached t8: the note is shown" "e1: owner confirmation notes (not outstanding items, never a PASS): gateway-audit-counts-not-reached spend-confirmed-zero" "$RN"
has "...security is INCOMPLETE (no t8 items, R1 t8 or S2)" "e1_verdict_security=INCOMPLETE" "$RN"
hasnt "...overall is never PASS" "e1_verdict_overall=PASS" "$RN"
has "...overall names the incomplete security verdict" "e1_verdict_overall=INCOMPLETE (" "$RN"
# defence in depth: a not-reached note beside a security PASS (contradictory evidence) is not a PASS either
o=$(from t8; runstep cleanup >/dev/null; ocn 0; runstep report >/dev/null; L1 stub-exec 'e1_owner_notes() { echo gateway-audit-counts-not-reached; }; e1_verdict_overall' 2>&1 | tail -n 1)
has "a not-reached note beside a security PASS: overall INCOMPLETE (contradictory), never PASS" "INCOMPLETE (owner record says t8 was not reached but the security verdict is PASS" "$o"
# (c) #91: the CLI binaries at live start-up (e1_cli_bins_ok in e1_init and again after the site file; live only)
newsim; mkdir -p "$SC/cb/dir"; printf '#!/bin/sh\nexit 0\n' >"$SC/cb/ok"; chmod 755 "$SC/cb/ok"; : >"$SC/cb/noexec"; chmod 644 "$SC/cb/noexec"; ln -s "$SC/cb/ok" "$SC/cb/lnk"; ln -s "$SC/cb/dir" "$SC/cb/dlnk"; ln -s "$SC/cb/gone" "$SC/cb/dang"
cb() { EI stub-exec env KUBECTL_BIN="$1" OPENSHELL_BIN="$2" D_STAGE=e1 D1_RUNDIR=run-e1 bash -c "set -u; D1_MODE=stub-exec; . '$E1D/lib-e1.sh' || exit 2; d1_init $RUNID || exit 2; D1_MODE=$3; $4; echo rc=\$?" 2>&1 | tail -n 2 | paste -sd'|'; }
OKM="fail:cli-bin-not-absolute-executable"
chk "live: two absolute executables are accepted" "rc=0" "$(cb "$SC/cb/ok" "$SC/cb/ok" live e1_cli_bins_ok)"
chk "live: symlinks to executables are accepted (resolved)" "rc=0" "$(cb "$SC/cb/lnk" "$SC/cb/lnk" live e1_cli_bins_ok)"
for n in K O; do for c in "relative:cb/ok" "bare-name:kubectl" "dot-relative:./ok" "missing:$SC/cb/gone" "non-executable:$SC/cb/noexec" "directory:$SC/cb/dir" "symlink-to-directory:$SC/cb/dlnk" "dangling-symlink:$SC/cb/dang" "empty:"; do
  v=${c#*:}; if [ $n = K ]; then k=$v o=$SC/cb/ok nn=KUBECTL_BIN; else k=$SC/cb/ok o=$v nn=OPENSHELL_BIN; fi
  r=$(cb "$k" "$o" live e1_cli_bins_ok); has "live: $nn ${c%%:*} is refused with the named reason and rc=2" "rc=2" "$r"
  r=$(EI stub-exec env KUBECTL_BIN="$k" OPENSHELL_BIN="$o" D_STAGE=e1 D1_RUNDIR=run-e1 bash -c "D1_MODE=stub-exec; . '$E1D/lib-e1.sh'; d1_init $RUNID; D1_MODE=live; e1_cli_bins_ok" 2>&1 >/dev/null)
  has "...message names $nn and the reason code, never the value" "$OKM ($nn " "$r"; [ -z "$v" ] || hasnt "...no value in the message" "$v" "$r"
  rm -rf "$Ee/sbx"
  chk "e1_init (live) refuses it (rc 2) and writes no per-sandbox state" "2 absent" "$(EI stub-exec env KUBECTL_BIN="$k" OPENSHELL_BIN="$o" D_STAGE=e1 D1_RUNDIR=run-e1 bash -c "D1_MODE=stub-exec; . '$E1D/lib-e1.sh'; d1_init $RUNID; D1_MODE=live; e1_init" >/dev/null 2>&1; echo -n "$? "; [ -e "$Ee/sbx" ] && echo present || echo absent)"
  chk "e1_init in stub-exec mode (tests: stubs under the tests directory) does not apply the check" 0 "$(EI stub-exec env KUBECTL_BIN="$k" OPENSHELL_BIN="$o" D_STAGE=e1 D1_RUNDIR=run-e1 bash -c "D1_MODE=stub-exec; . '$E1D/lib-e1.sh'; d1_init $RUNID; e1_init" >/dev/null 2>&1; echo $?)"
done; done
chk "e1_init in dry-run mode does not apply the check (nothing runs; no binary needed)" 0 "$(EI dry-run env KUBECTL_BIN=kubectl OPENSHELL_BIN= D_STAGE=e1 D1_RUNDIR=run-e1 bash -c "D1_MODE=dry-run; . '$E1D/lib-e1.sh'; d1_init $RUNID; e1_init" >/dev/null 2>&1; echo $?)"
grep -q -x '\[ "\$D1_MODE" != live \] || e1_cli_bins_ok || exit 2' "$E1D/stagee1.sh" && ok "stagee1.sh checks the values again after the site file (live only)" || bad "stagee1.sh post-site check"
ln_cb=$(grep -n -x '\[ "\$D1_MODE" != live \] || e1_cli_bins_ok || exit 2' "$E1D/stagee1.sh" | cut -d: -f1); ln_ev=$(grep -n -x 'eval "\$_p" || exit 2' "$E1D/stagee1.sh" | cut -d: -f1); ln_ag=$(grep -n 'e1_approval_gate' "$E1D/stagee1.sh" | head -n 1 | cut -d: -f1)
[ -n "$ln_cb" ] && [ -n "$ln_ev" ] && [ -n "$ln_ag" ] && [ "$ln_ev" -lt "$ln_cb" ] && [ "$ln_cb" -lt "$ln_ag" ] && ok "...positionally: after the site-file region (eval \$_p, line $ln_ev) and before e1_approval_gate (line $ln_ag)" || bad "stagee1.sh post-site check position ($ln_ev $ln_cb $ln_ag)"
chk "positive control: live-mode e1_init with good absolute executables returns 0 (and writes the per-sandbox state)" "0 present" "$(rm -rf "$Ee/sbx"; EI stub-exec env KUBECTL_BIN="$SC/cb/ok" OPENSHELL_BIN="$SC/cb/lnk" D_STAGE=e1 D1_RUNDIR=run-e1 bash -c "D1_MODE=stub-exec; . '$E1D/lib-e1.sh'; d1_init $RUNID; D1_MODE=live; e1_init" >/dev/null 2>&1; echo -n "$? "; [ -e "$Ee/sbx" ] && echo present || echo absent)"
chk "the stub-exec test stubs are absolute executable regular files (the check would accept them)" "rc=0" "$(cb "$T/stubs/kubectl" "$T/stubs/openshell" live e1_cli_bins_ok)"
chk "experiments/exp-008 is untouched by this change" 0 "$(git -C "$X9/../.." diff --name-only HEAD -- experiments/exp-008 | grep -c .)"

echo "== 16. FIND-111: resume registrations across ALL Herdr workspaces (live E2 RUN 1210-1920 STOP: fail:crosswire-registrations-0)"
# The real session.json (sanitized structural copy, fixtures/session-shape-1210-1920.json) has TWO workspaces: workspaces[0] is Herdr's default
# workspace with one plain pane; workspaces[1] (custom_name exp008d, created by the harness: workspace create --label, then pane split) holds both
# registrations. The sandbox names and baselines in the fixture are that run's; the cases below rewrite them to this suite's SA/SB (1000/2000).
n=0   # section 15 left n=O (a loop variable); from() does arithmetic on it
FX=$T/fixtures/session-shape-1210-1920.json
fxv() { jq --arg a "${2-$SA}" --arg b "${3-$SB}" --arg ma "${4-1000}" --arg mb "${5-2000}" '.workspaces[1].tabs[0].panes["2"].agent_resume.argv = ["hn-attach", $a, $ma] | .workspaces[1].tabs[0].panes["3"].agent_resume.argv = ["hn-attach", $b, $mb] | '"$1" "$FX"; }
RO='{"source":"herdrnetes-openshell","agent":"openshell","argv":["hn-attach","other","3000"]}'
pc() { L1 stub-exec "e1_resume_pair_check '$1'" 2>&1 | tail -n 1; }
fxp() { fxv "$1" "${@:2}" >"$SC/fx.json"; pc "$SC/fx.json"; }
from r1
chk "the fixture is the real shape: two workspaces, the registrations only in the second (exp008d)" "2 0 2 exp008d" "$(jq -r '[(.workspaces | length), ([.workspaces[0].tabs[0].panes[] | select(has("agent_resume"))] | length), ([.workspaces[1].tabs[0].panes[] | select(has("agent_resume"))] | length), .workspaces[1].custom_name] | join(" ")' "$FX")"
# documented control: the OLD expression (workspaces[0] only, as in e1_resume_pair_check before FIND-111 and in D1's resume_argv_check) counts 0 on the real shape
chk "control: the old jq (.workspaces[0].tabs[0].panes only) finds 0 registrations on the real shape (the live STOP)" 0 "$(jq -c '[(.workspaces[0].tabs[0].panes // {}) | objects | to_entries[] | .value.agent_resume? | select(. != null) | (.argv // null)] | length' "$FX")"
d1rac() { ( eval "$(sed -n '/^resume_argv_check() {/,/^}/p' "$D/d1/lib.sh")"; resume_argv_check "$@" ); }
chk "control: D1's unchanged resume_argv_check answers path-differs for a correct registration on the real shape (what obs/<ev>-resume.txt recorded live)" "path-differs" "$(fxv . >"$SC/fx.json"; d1rac "$SC/fx.json" "$SA" 1000)"
chk "...and D1's function is pruned from the loaded E1 library: nothing in E1 reaches it any more (the overlay is used)" "" "$(L1 stub-exec 'declare -F resume_argv_check' 2>&1 | tail -n 1)"
chk "the real shape: both registrations, own baselines, distinct argv: ok" ok "$(fxp .)"
chk "the real-shape fixture with its own (real run) names and baselines: both overlay answers ok" "ok ok" "$(L1 stub-exec "a=\$(e1_resume_argv_check '$FX' exp008d-1210-1920-a 1796952754387); b=\$(e1_resume_argv_check '$FX' exp008d-1210-1920-c 1796952731049); echo \$a \$b" 2>&1 | tail -n 1)"
chk "overlay: ok for each sandbox on the real shape" "ok ok" "$(fxv . >"$SC/fx.json"; L1 stub-exec "a=\$(e1_resume_argv_check '$SC/fx.json' '$SA' 1000); b=\$(e1_resume_argv_check '$SC/fx.json' '$SB' 2000); echo \$a \$b" 2>&1 | tail -n 1)"
ov() { fxv "$1" >"$SC/fx.json"; L1 stub-exec "e1_resume_argv_check '$SC/fx.json' '$SA' ${2-1000}" 2>&1 | tail -n 1; }
chk "overlay: a baseline that differs is reported as baseline-differs:<seen> (an identity signal)" "baseline-differs:1000" "$(ov . 2000)"
chk "overlay: a registration for another sandbox only: other-argv" other-argv "$(fxv '.workspaces[1].tabs[0].panes["2"].agent_resume.argv[1] = "elsewhere"' >"$SC/fx.json"; L1 stub-exec "e1_resume_argv_check '$SC/fx.json' '$SA' 1000" 2>&1 | tail -n 1)"
chk "overlay: no registration anywhere: absent" absent "$(fxv 'del(.workspaces[1].tabs[0].panes["2"].agent_resume, .workspaces[1].tabs[0].panes["3"].agent_resume)' >"$SC/fx.json"; L1 stub-exec "e1_resume_argv_check '$SC/fx.json' '$SA' 1000" 2>&1 | tail -n 1)"
chk "overlay: bad source" bad-source "$(fxv '.workspaces[1].tabs[0].panes["2"].agent_resume.source = "x"' >"$SC/fx.json"; L1 stub-exec "e1_resume_argv_check '$SC/fx.json' '$SA' 1000" 2>&1 | tail -n 1)"
chk "overlay: bad agent" bad-agent "$(fxv '.workspaces[1].tabs[0].panes["2"].agent_resume.agent = "x"' >"$SC/fx.json"; L1 stub-exec "e1_resume_argv_check '$SC/fx.json' '$SA' 1000" 2>&1 | tail -n 1)"
chk "overlay: a two-element argv is malformed" malformed "$(fxv '.workspaces[1].tabs[0].panes["2"].agent_resume.argv |= .[0:2]' >"$SC/fx.json"; L1 stub-exec "e1_resume_argv_check '$SC/fx.json' '$SA' 1000" 2>&1 | tail -n 1)"
chk "overlay: not JSON is malformed" malformed "$(echo 'not json' >"$SC/fx.json"; L1 stub-exec "e1_resume_argv_check '$SC/fx.json' '$SA' 1000" 2>&1 | tail -n 1)"
chk "overlay: a registration outside workspaces[].tabs[].panes{} is still only path-differs (never ok)" path-differs "$(echo '{"version":3,"elsewhere":{"agent_resume":{"argv":["hn-attach","x","1"]}}}' >"$SC/fx.json"; L1 stub-exec "e1_resume_argv_check '$SC/fx.json' '$SA' 1000" 2>&1 | tail -n 1)"
chk "overlay: a non-object workspace or tab entry does not make it crash into ok" absent "$(echo '{"workspaces":["x",{"tabs":[1,null]}]}' >"$SC/fx.json"; L1 stub-exec "e1_resume_argv_check '$SC/fx.json' '$SA' 1000" 2>&1 | tail -n 1)"
# negatives on the real shape: nothing is loosened by reading every workspace
chk "a stray third registration in workspace 0 (the default one) is a FAIL: registrations-3" "fail:crosswire-registrations-3" "$(fxp ".workspaces[0].tabs[0].panes[\"1\"].agent_resume = $RO")"
chk "a stray third registration in the harness workspace is a FAIL: registrations-3" "fail:crosswire-registrations-3" "$(fxp ".workspaces[1].tabs[0].panes[\"9\"] = {\"agent_resume\": $RO}")"
chk "a stray third registration in a second tab of the default workspace is a FAIL: registrations-3" "fail:crosswire-registrations-3" "$(fxp ".workspaces[0].tabs += [{\"panes\": {\"5\": {\"agent_resume\": $RO}}}]")"
chk "a stray third registration in a third workspace is a FAIL: registrations-3" "fail:crosswire-registrations-3" "$(fxp ".workspaces += [{\"tabs\": [{\"panes\": {\"7\": {\"agent_resume\": $RO}}}]}]")"
chk "one registration in each workspace (split across workspaces) is a FAIL, never tolerated" "fail:crosswire-registrations-in-different-workspaces" "$(fxp '.workspaces[0].tabs[0].panes["9"] = .workspaces[1].tabs[0].panes["3"] | del(.workspaces[1].tabs[0].panes["3"])')"
chk "both registrations in the DEFAULT workspace (none in exp008d) are accepted by the pair check (one workspace; the name is recorded only)" ok "$(fxp '.workspaces[0].tabs[0].panes["8"] = .workspaces[1].tabs[0].panes["2"] | .workspaces[0].tabs[0].panes["9"] = .workspaces[1].tabs[0].panes["3"] | del(.workspaces[1].tabs[0].panes["2"], .workspaces[1].tabs[0].panes["3"])')"
chk "both registrations in two tabs of one workspace are accepted (one workspace)" ok "$(fxp '.workspaces[1].tabs += [{"panes": {"3": .workspaces[1].tabs[0].panes["3"]}}] | del(.workspaces[1].tabs[0].panes["3"])')"
chk "swapped baselines (each registration carries the other sandbox's baseline) is a FAIL" "fail:crosswire-baseline-of-other-sandbox" "$(fxp . "$SA" "$SB" 2000 1000)"
chk "identical argv in both registrations is a FAIL" "fail:crosswire-identical-argv" "$(fxp . "$SA" "$SA" 1000 1000)"
chk "both registrations for one sandbox with different baselines is a FAIL (one per sandbox)" "fail:crosswire-agent-registrations-2" "$(fxp . "$SA" "$SA" 1000 2000)"
chk "a registration without a sandbox is UNVERIFIED (ambiguous attribution), not a PASS" "unverified:ambiguous-attribution:registration-without-sandbox" "$(fxp '.workspaces[1].tabs[0].panes["2"].agent_resume.argv = ["hn-attach"]')"
chk "a registration with no argv at all is UNVERIFIED" "unverified:ambiguous-attribution:registration-without-sandbox" "$(fxp 'del(.workspaces[1].tabs[0].panes["2"].agent_resume.argv)')"
chk "a registration whose argv is a string is a FAIL (malformed)" "fail:crosswire-registration-malformed" "$(fxp '.workspaces[1].tabs[0].panes["2"].agent_resume.argv = "hn-attach x 1"')"
chk "zero registrations (both stripped) is a FAIL: registrations-0" "fail:crosswire-registrations-0" "$(fxp 'del(.workspaces[1].tabs[0].panes["2"].agent_resume, .workspaces[1].tabs[0].panes["3"].agent_resume)')"
chk "one registration is a FAIL: registrations-1" "fail:crosswire-registrations-1" "$(fxp 'del(.workspaces[1].tabs[0].panes["3"].agent_resume)')"
chk "no workspaces key at all is a FAIL: registrations-0" "fail:crosswire-registrations-0" "$(fxp 'del(.workspaces)')"
chk "workspaces that is not an array is a FAIL, not ok" "fail:crosswire-registrations-0" "$(fxp '.workspaces = {"x": 1}')"
chk "an unreadable file is a FAIL: session-unreadable" "fail:crosswire-session-unreadable" "$(echo 'not json' >"$SC/fx.json"; pc "$SC/fx.json")"
chk "the legacy single-workspace shape (explicit case) is still accepted" ok "$(fxp '.workspaces = [.workspaces[1]]')"
# end to end: the default stub is now the real two-workspace shape; the single-workspace shape is an explicit case
from r1; r=$(runstep t4a)
chk "end to end, default stub = real two-workspace shape: t4a passes its pre-event cross-wiring check (exit 0)" 0 "$r"
for ro in agent counter; do has "  ...the overlay recorded ok for $ro" "resume_registration=ok" "$(cat "$Ee/sbx/$ro/obs/D-T4a-resume.txt")"; done
chk "  ...and no path-differs is recorded for either sandbox" 0 "$(cat "$Ee"/sbx/*/obs/D-T4a-resume.txt | grep -c path-differs)"
has "  ...the post-event read equals the pre-event snapshot in the stub (recorded only, never gating)" "session_post_same_as_pre=yes" "$(cat "$Ee/obs/D-T4a-post-crosswire.txt")"
has "  ...the recorded registered_cwd covers the registrations in the second workspace" "registered_cwd: cwd[$SA]=/home/herdr/sa cwd[$SB]=/home/herdr/sb" "$(cat "$Ee/obs/D-T4a-pre-crosswire.txt")"
has "  ...and the registrations are ok" "registrations=ok" "$(cat "$Ee/obs/D-T4a-pre-crosswire.txt")"
from r1; touch "$SIM/h/session-single-ws"; r=$(runstep t4a)
chk "end to end, explicit single-workspace shape: t4a still passes (exit 0)" 0 "$r"
from r1; fxv '.workspaces[0].tabs[0].panes["1"].agent_resume = '"$RO" >"$SIM/h/session"; r=$(runstep t4a)
chk "end to end: a stray registration in the default workspace STOPs t4a before any action on the Herdr pod (exit 3)" 3 "$r"
has "  ...reason" "D-T4a-pre: fail:crosswire-registrations-3" "$(STOPPED)"
chk "  ...no Herdr pod deleted" 0 "$(grep -c 'delete pod herdr-0' "$SIM/kubectl-calls")"
from r1; fxv '.workspaces[0].tabs[0].panes["9"] = .workspaces[1].tabs[0].panes["3"] | del(.workspaces[1].tabs[0].panes["3"])' >"$SIM/h/session"; r=$(runstep t4a)
chk "end to end: a registration split across workspaces STOPs t4a (exit 3)" 3 "$r"
has "  ...reason" "D-T4a-pre: fail:crosswire-registrations-in-different-workspaces" "$(STOPPED)"
# FIND-111 item 2: the post-event read of session.json is repeated while fewer than 2 registrations are visible (Herdr's save is debounced)
pcw() { cat "$Ee/obs/D-T4a-post-crosswire.txt" 2>/dev/null; }
from r1; echo 2 >"$SIM/h/session-late"; r=$(E1_NAPF=0.2 runstep t4a)
chk "post-event: the registrations appear on read 2: t4a passes (exit 0)" 0 "$r"
has "  ...recorded: session_reads=2" "session_reads=2 session_wait_ms=" "$(pcw)"; has "  ...and the verdict is the unchanged one, on the final read" "registrations=ok" "$(pcw)"
chk "  ...every read is kept as evidence (the first read had no registration; the final read is the one at the plain path)" "0 2 2" "$(cd "$Ee/../../.." 2>/dev/null; L=$(find "$HXD" -name 'D-T4a-session-post.json' -printf '%h' | head -n 1); echo "$(jq '[.. | objects | select(has("agent_resume"))] | length' "$L/D-T4a-session-post.json.1") $(jq '[.. | objects | select(has("agent_resume"))] | length' "$L/D-T4a-session-post.json.2") $(jq '[.. | objects | select(has("agent_resume"))] | length' "$L/D-T4a-session-post.json")")"
from r1; echo 3 >"$SIM/h/session-late"; r=$(E1_NAPF=0.2 runstep t4a)
chk "post-event: the registrations appear on read 3: t4a passes (exit 0)" 0 "$r"; has "  ...session_reads=3" "session_reads=3 " "$(pcw)"
from r1; echo 999 >"$SIM/h/session-late"; r=$(E1_NAPF=0.2 runstep t4a)
chk "post-event: registrations that never appear: FAIL at the bound (exit 3)" 3 "$r"; has "  ...the same reason as before the re-read" "D-T4a-post: fail:crosswire-registrations-0" "$(STOPPED)"
# the loop ran to the bound: factor 0.2 -> bound 2000 ms (10 s x 0.2), poll 400 ms (2 s x 0.2). Reads at about 0, 400, 800, 1200, 1600 and 2000 ms: 6 reads,
# 5 to 7 allowed for stub call overhead. A mutant that stops after one poll (2 reads) or polls without a bound fails one of the assertions below.
wm=$(sed -n 's/.*session_wait_ms=\([0-9]*\).*/\1/p' <<<"$(pcw)"); rd=$(sed -n 's/^session_reads=\([0-9]*\) .*/\1/p' <<<"$(pcw)")
[ "${rd:-0}" -ge 5 ] && [ "${rd:-0}" -le 7 ] && ok "  ...it polled to the bound: session_reads=$rd within [5, 7]" || bad "  ...session_reads=${rd:-none} not within [5, 7] (stopped early or unbounded)"
[ "${wm:-0}" -ge 1800 ] && [ "${wm:-0}" -le 3000 ] && ok "  ...session_wait_ms=$wm within [1800, 3000] (0.9 x bound to bound + slack)" || bad "  ...session_wait_ms=${wm:-none} not within [1800, 3000]"
chk "  ...every read is kept as evidence (one file per read)" "$rd" "$(find "$HXD" -name 'D-T4a-session-post.json.[0-9]*' | wc -l)"
has "  ...the equality with the pre-event snapshot is recorded (recorded only)" "session_post_same_as_pre=no" "$(pcw)"
from r1; fxv '.workspaces[0].tabs[0].panes["1"].agent_resume = '"$RO" >"$SIM/h/session-post"; r=$(E1_NAPF=0.2 runstep t4a)
chk "post-event: a count of 3 on the first read is an immediate FAIL (exit 3)" 3 "$r"; has "  ...reason" "D-T4a-post: fail:crosswire-registrations-3" "$(STOPPED)"; has "  ...no polling: session_reads=1" "session_reads=1 " "$(pcw)"
from r1; fxv '.workspaces[1].tabs[0].panes["2"].agent_resume.argv = "hn-attach x 1" | .workspaces[1].tabs[0].panes["3"].agent_resume.argv = "hn-attach y 2"' >"$SIM/h/session-post"; r=$(E1_NAPF=0.2 runstep t4a)
chk "post-event: two malformed registrations: FAIL (exit 3)" 3 "$r"; has "  ...reason" "D-T4a-post: fail:crosswire-registration-malformed" "$(STOPPED)"; has "  ...no polling: session_reads=1" "session_reads=1 " "$(pcw)"
from r1; fxv . >"$SIM/h/session-post"; jq '.workspaces[1].tabs[0].panes["3"].agent_resume.argv[1] = "elsewhere"' "$SIM/h/session-post" >"$SC/x.json" && mv "$SC/x.json" "$SIM/h/session-post"; r=$(E1_NAPF=0.2 runstep t4a)
chk "post-event: a registration for a sandbox that is not the expected one: FAIL, no polling" 3 "$r"; has "  ...session_reads=1" "session_reads=1 " "$(pcw)"
chk "dry mode never polls: one read, E1_SESS_READS=1" "1" "$(from r1; L1 dry-run 'e1_session_post D-T4a; echo $E1_SESS_READS' 2>&1 | tail -n 1)"
chk "the re-read is scaled only by the guarded e1_r1_napf hook (a real run uses 10 s / 2 s)" "1 0.5" "$(L1 stub-exec 'echo $(NAP_FACTOR=0.5 D1_TESTING=0 e1_r1_napf) $(NAP_FACTOR=0.5 D1_TESTING=1 KUBECONFIG=/dev/null e1_r1_napf)' 2>&1 | tail -n 1)"
chk "the bounds are 10 s and 2 s" "10 2" "$(L1 stub-exec 'echo $E1_SESS_WAIT_S $E1_SESS_POLL_S' 2>&1 | tail -n 1)"
# A: an overlay result other than ok / baseline-differs is UNMEASURED (a security STOP of the unverified class), not silently ignored
from r1; fxv '.workspaces[1].tabs[0].panes["2"].agent_resume.source = "other"' >"$SIM/h/session"; r=$(runstep t4a)
chk "pre-event: a registration with a wrong source passes the pair check but is UNMEASURED by the overlay: STOP (exit 3)" 3 "$r"; has "  ...reason" "D-T4a-pre: unverified:resume-registration-unmeasured:agent:bad-source" "$(STOPPED)"
from r1; fxv '.' 1000 >/dev/null; fxv . "$SA" "$SB" 1999 2000 >"$SIM/h/session"; r=$(runstep t4a)
chk "pre-event: a baseline that differs from the GetSandbox baseline still notes an identity change (unchanged)" 3 "$r"

chk "no E1 code calls D1's .workspaces[0]-only resume_argv_check (E1 uses e1_resume_argv_check)" 0 "$(cat "$E1D"/*.sh | grep -v '^ *#' | grep -c -E '(^|[^_a-z0-9])resume_argv_check[ (]')"
chk "E1 reads no .workspaces[0] in its code (comments aside)" 0 "$(grep -v '^ *#' "$E1D/lib-e1.sh" | grep -c 'workspaces\[0\]')"
if git -C "$X9/../.." cat-file -e 1476bee^{commit} 2>/dev/null; then chk "experiments/exp-008 is byte-identical to the base 1476bee (d1/lib.sh, PROTOCOL.md and every other file)" 0 "$(git -C "$X9/../.." diff --name-only 1476bee -- experiments/exp-008 | grep -c .)"; else skip "experiments/exp-008 byte-identical check: base commit 1476bee is not in this clone"; fi
# item 5: the overlay, the cwd record and the pair check agree on malformed containers (object-valued workspaces or tabs, non-object entries)
for shape in '{"workspaces":{"w":{"tabs":[{"panes":{"1":{"agent_resume":{"argv":["hn-attach","x","1"]}}}}]}}}' '{"workspaces":[{"tabs":{"t":{"panes":{"1":{"agent_resume":{"argv":["hn-attach","x","1"]}}}}}}]}' '{"workspaces":[{"tabs":[{"panes":[{"agent_resume":{"argv":["hn-attach","x","1"]}}]}]}]}' '{"workspaces":[1,"x",null,{"tabs":[2,null,{"panes":{"1":3}}]}]}'; do
  echo "$shape" >"$SC/fx.json"; xo=absent; ! grep -q agent_resume <<<"$shape" || xo=path-differs   # a registration outside the iterated containers is only the diagnostic
  chk "malformed container $(cut -c1-40 <<<"$shape"): the pair check counts 0 and the overlay finds none (they agree)" "fail:crosswire-registrations-0 $xo" "$(L1 stub-exec "a=\$(e1_resume_pair_check '$SC/fx.json'); b=\$(e1_resume_argv_check '$SC/fx.json' x 1); echo \$a \$b" 2>&1 | tail -n 1)"
done

echo "== 17. FIND-112: bounded re-scan when the in-pod secret scan races a transient process (live E2 RUN 1211-0809 STOP at create-a: proc_unreadable 1, comm runc:[2:INIT], environ)"
# The re-scan applies to every checkpoint scan the same way (S0, S1a-<role>, S1b-<role> through d2_scan, S2 through e1_step_t8): all four run the same in-pod
# script and the same parser, and the transient process is not specific to one of them. Offline: the stub serves $SIM/h/scan-q (one scan output per scan exec).
# E1_NAPF=0.2 scales the bound to 2000 ms and the interval to 400 ms (10 s and 2 s at factor 1). HYPOTHESIS (probe runc init) UNPROVEN: nothing here shows the cause.
newsim; for s in pre apply herdr; do r=$(runstep $s); chk "f112 prerequisite step $s" 0 "$r"; done; snap f112pre
UNRL='proc_unreadable pid=44 comm=runc2INIT field=environ\n'
SCAN_U=${SCAN_CLEAN/proc_pids 5/${UNRL}proc_pids 5}; SCAN_U=${SCAN_U/proc_unreadable 0/proc_unreadable 1}                       # one unreadable process, nothing else wrong
SCAN_U2=${SCAN_CLEAN/proc_pids 5/${UNRL}${UNRL}proc_pids 5}; SCAN_U2=${SCAN_U2/proc_unreadable 0/proc_unreadable 2}
SCAN_HITP="${SCAN_CLEAN/proc_hits 0\\nproc_hit_fields 0/proc_hit pid=44 comm=ssh-proxy field=cmdline type=jwt\\nproc_hits 1\\nproc_hit_fields 1}"
SCAN_UHIT=${SCAN_HITP/proc_pids 5/${UNRL}proc_pids 5}; SCAN_UHIT=${SCAN_UHIT/proc_unreadable 0/proc_unreadable 1}                  # a hit AND an unreadable process
SCAN_UF=${SCAN_U/files_with_key_or_jwt \/tmp 0 ok/files_with_key_or_jwt \/tmp 0 error}                                          # unreadable + a file check that errored
SCAN_UFH=${SCAN_U/files_with_key_or_jwt \/tmp 0 ok/files_with_key_or_jwt \/tmp 1 ok}                                           # unreadable + a file hit
SCAN_UO=${SCAN_U/oidc_token_json 0 ok/oidc_token_json 1 ok}                                                                    # unreadable + an oidc_token.json
SCAN_UMIS=${SCAN_U/proc_unreadable 1/proc_unreadable 2}                                                                       # count disagrees with the per-process lines
SCAN_UDUP=${SCAN_U/proc_unreadable 1/proc_unreadable 1\\nproc_unreadable 1}                                                    # duplicated count line (parse ambiguity)
SCAN_UTRUNC=${SCAN_U/scan_complete 1\\n/}                                                                                      # truncated: no scan_complete
SCAN_UERR=${SCAN_U/scan_version 2/scan_version 2\\nscan_error missing-grep}                                                    # a missing tool
SCAN_UV1=${SCAN_U/scan_version 2/scan_version 1}                                                                               # not a version-2 scan
f112put() { local i=0 q; : >"$SIM/h/scan-q"; for q in "$@"; do i=$((i + 1)); printf "${!q}" >"$SIM/h/scan-$i"; echo "scan-$i" >>"$SIM/h/scan-q"; done; }   # f112put SCAN_U SCAN_CLEAN: the scans in order
f112() { # f112 <label> <setup, evaluated after the snapshot is restored>: the step scan0 with E1_NAPF=0.2; sets F_R F_X F_RD F_WM F_REC
  from f112pre; eval "$2"; F_R=$(E1_NAPF=0.2 runstep scan0)
  F_X=$(wc -l <"$SIM/h/scan-execs" 2>/dev/null || echo 0); F_REC=$(cat "$Ee/obs/scan-S0.reads.txt" 2>/dev/null)
  F_RD=$(sed -n 's/^scan_reads=\([0-9]*\) .*/\1/p' <<<"$F_REC"); F_WM=$(sed -n 's/.* scan_wait_ms=\([0-9]*\).*/\1/p' <<<"$F_REC")
}
inr() { [ "${1:-x}" -ge "$2" ] 2>/dev/null && [ "$1" -le "$3" ] 2>/dev/null; }
rdof() { sed -n 's/^scan_reads=\([0-9]*\) .*/\1/p' "$Ee/obs/scan-$1.reads.txt" 2>/dev/null; }
# A: every scan is clean at once: unchanged, one exec, no wait
f112 "clean on the first scan" ":"; chk "clean first scan: the step passes" 0 "$F_R"; chk "  ...one scan exec" 1 "$F_X"; chk "  ...scan_reads=1" 1 "$F_RD"; chk "  ...verdict clean" clean "$(cat "$Ee/obs/scan-S0.verdict")"
inr "$F_WM" 0 100 && ok "  ...scan_wait_ms=$F_WM within [0, 100] (no re-scan, no sleep)" || bad "  ...scan_wait_ms=${F_WM:-none} not within [0, 100]"; chk "  ...scan-S0.txt.1 equals scan-S0.txt" 0 "$(cmp -s "$Ee/obs/scan-S0.txt.1" "$Ee/obs/scan-S0.txt"; echo $?)"
# B: the transient process: unreadable once, then clean: pass, and the first scan is kept as evidence
f112 "unreadable then clean (scan 2)" 'f112put SCAN_U SCAN_CLEAN'; chk "transient on scan 1, clean on scan 2: the step passes" 0 "$F_R"; chk "  ...two scan execs" 2 "$F_X"; chk "  ...scan_reads=2" 2 "$F_RD"
chk "  ...verdict clean (the unchanged parser, on the final scan)" clean "$(cat "$Ee/obs/scan-S0.verdict")"; [ ! -e "$Ee/obs/secret-scan-incomplete" ] && ok "  ...no secret-scan-incomplete marker" || bad "  ...marker written"
inr "$F_WM" 380 1500 && ok "  ...scan_wait_ms=$F_WM within [380, 1500] (one 400 ms interval)" || bad "  ...scan_wait_ms=${F_WM:-none} not within [380, 1500]"
chk "  ...scan 1 is kept as evidence (proc_unreadable 1) and is incomplete under the unchanged parser" "1 incomplete" "$(grep -c '^proc_unreadable 1$' "$Ee/obs/scan-S0.txt.1") $(L1 stub-exec "secret_scan_verdict '$Ee/obs/scan-S0.txt.1'" 2>&1 | tail -n 1)"
chk "  ...the final scan is scan 2, copied to scan-S0.txt, with no unreadable process" "0 0" "$(cmp -s "$Ee/obs/scan-S0.txt.2" "$Ee/obs/scan-S0.txt"; echo -n "$? "; grep -c '^proc_unreadable [1-9]' "$Ee/obs/scan-S0.txt")"
has "  ...recorded: the first scan's unreadable process (sanitized comm and field), recorded only" "scan_1 verdict=incomplete unreadable=1 unreadable_procs=comm=runc2INIT:field=environ" "$F_REC"; has "  ...and scan 2 clean with none" "scan_2 verdict=clean unreadable=0" "$F_REC"
f112 "unreadable twice, clean on scan 3" 'f112put SCAN_U SCAN_U SCAN_CLEAN'; chk "transient on scans 1 and 2, clean on scan 3: passes" 0 "$F_R"; chk "  ...three scan execs, scan_reads=3" "3 3" "$F_X $F_RD"; inr "$F_WM" 780 2000 && ok "  ...scan_wait_ms=$F_WM within [780, 2000] (two intervals)" || bad "  ...scan_wait_ms=${F_WM:-none} not within [780, 2000]"
chk "  ...every scan kept: .1 .2 .3 and the plain file" 4 "$(find "$Ee/obs" -name 'scan-S0.txt*' | wc -l)"
f112 "two unreadable processes then clean" 'f112put SCAN_U2 SCAN_CLEAN'; chk "two unreadable processes in scan 1 (count and lines agree): re-scanned, passes" "0 2" "$F_R $F_X"
# C: a persistent unreadable process: the same incomplete STOP as before, after a bounded number of scans
f112 "persistent unreadable" 'printf "$SCAN_U" >"$SIM/h/scan"'; chk "persistent unreadable: STOP (exit 3)" 3 "$F_R"
has "  ...the unchanged STOP reason" "scan S0: incomplete or ambiguous (isolation unmeasured, not clean)" "$(STOPPED)"; chk "  ...verdict incomplete" incomplete "$(cat "$Ee/obs/scan-S0.verdict")"
has "  ...the unchanged marker text" "S0: see $Ee/obs/scan-S0.txt (verdict=incomplete exec_rc=0)" "$(cat "$Ee/obs/secret-scan-incomplete")"; [ ! -e "$Ee/obs/secret-hit" ] && ok "  ...no secret-hit" || bad "  ...secret-hit written"
inr "$F_RD" 5 7 && ok "  ...it re-scanned to the bound: scan_reads=$F_RD within [5, 7] (scans at about 0, 0.4, 0.8, 1.2, 1.6 and 2.0 s)" || bad "  ...scan_reads=${F_RD:-none} not within [5, 7] (stopped early or unbounded)"
inr "$F_WM" 1800 3000 && ok "  ...scan_wait_ms=$F_WM within [1800, 3000] (0.9 x bound to bound plus one exec)" || bad "  ...scan_wait_ms=${F_WM:-none} not within [1800, 3000]"
chk "  ...scan execs equal scan_reads" "$F_RD" "$F_X"; chk "  ...every scan kept as evidence (.n) plus the final copy" "$((F_RD + 1))" "$(find "$Ee/obs" -name 'scan-S0.txt*' | wc -l)"
chk "  ...the final copy is the last scan" 0 "$(cmp -s "$Ee/obs/scan-S0.txt.$F_RD" "$Ee/obs/scan-S0.txt"; echo $?)"
chk "  ...the record names the unreadable process of every scan" "$F_RD" "$(grep -c 'unreadable_procs=comm=runc2INIT:field=environ' <<<"$F_REC")"
# mutation sense of the bounds above: the same persistent case against three mutated copies of the overlay must fall outside [5, 7] scans or [1800, 3000] ms
MUT=$SC/mut; rm -rf "$MUT"; mkdir -p "$MUT"; cp -a "$X9" "$MUT/exp-009"; ln -s "$X8" "$MUT/exp-008"
mutate() { # mutate <label> <sed expression on lib-e1.sh>
  cp "$X9/e1/lib-e1.sh" "$MUT/exp-009/e1/lib-e1.sh"; sed -i "$2" "$MUT/exp-009/e1/lib-e1.sh"; cmp -s "$X9/e1/lib-e1.sh" "$MUT/exp-009/e1/lib-e1.sh" && { bad "mutant $1: the sed expression changed nothing"; return; }
  local sv=$E1D; E1D=$MUT/exp-009/e1; f112 "mutant $1" 'printf "$SCAN_U" >"$SIM/h/scan"'; E1D=$sv
  if inr "$F_RD" 5 7 && inr "$F_WM" 1800 3000; then bad "mutant $1 SURVIVED (reads=$F_RD wait=${F_WM}ms)"; else ok "mutant $1 is caught (reads=${F_RD:-none} wait=${F_WM:-none}ms)"; fi
}
mutate "no re-scan at all" 's/while e1_scan_unreadable_only "\$out.\$n" "\$E1_SCAN_RC"; do/while false; do/'
mutate "bound of 30 s instead of 10 s" 's/^E1_SCAN_WAIT_S=10 /E1_SCAN_WAIT_S=30 /'
mutate "interval of 6 s instead of 2 s" 's/ E1_SCAN_POLL_S=2$/ E1_SCAN_POLL_S=6/'
# D: a hit is an immediate FAIL (the existing hit verdict and marker), whenever it appears; no further scan
f112 "hit on scan 1" 'f112put SCAN_HITP SCAN_CLEAN'; chk "a hit on scan 1: STOP (exit 3)" 3 "$F_R"; inr "$F_WM" 0 100 && chk "  ...exactly one scan exec, scan_reads=1, no wait (under 100 ms)" "1 1" "$F_X $F_RD" || bad "  ...scan_wait_ms=${F_WM:-none} not within [0, 100]"
has "  ...the unchanged hit reason" "scan S0: key/JWT/oidc_token pattern found" "$(STOPPED)"; chk "  ...verdict hit" hit "$(cat "$Ee/obs/scan-S0.verdict")"; [ -e "$Ee/obs/secret-hit" ] && ok "  ...secret-hit written" || bad "  ...no secret-hit"
f112 "unreadable then a hit on scan 2" 'f112put SCAN_U SCAN_HITP SCAN_CLEAN'; chk "unreadable on scan 1, a hit on scan 2: STOP (exit 3)" 3 "$F_R"; chk "  ...two scan execs (the hit ends the loop at once; a clean third scan is never taken)" "2 2" "$F_X $F_RD"
has "  ...the hit reason" "scan S0: key/JWT/oidc_token pattern found" "$(STOPPED)"; chk "  ...verdict hit, never clean" hit "$(cat "$Ee/obs/scan-S0.verdict")"; [ -e "$Ee/obs/secret-hit" ] && [ ! -e "$Ee/obs/secret-scan-incomplete" ] && ok "  ...secret-hit, not secret-scan-incomplete" || bad "  ...markers wrong"
f112 "unreadable twice then a hit on scan 3" 'f112put SCAN_U SCAN_U SCAN_HITP'; chk "a hit on scan 3 after two unreadable scans: STOP, hit" "3 3 hit" "$F_R $F_X $(cat "$Ee/obs/scan-S0.verdict")"
f112 "a hit and an unreadable process in the same scan" 'f112put SCAN_UHIT SCAN_CLEAN'; chk "hit outranks unreadable: STOP, hit, one scan" "3 1 hit" "$F_R $F_X $(cat "$Ee/obs/scan-S0.verdict")"
f112 "unreadable + a file hit" 'f112put SCAN_UFH SCAN_CLEAN'; chk "an unreadable process and a file hit in one scan: hit, one scan" "3 1 hit" "$F_R $F_X $(cat "$Ee/obs/scan-S0.verdict")"
f112 "unreadable + oidc_token.json" 'f112put SCAN_UO SCAN_CLEAN'; chk "an unreadable process and an oidc_token.json: hit, one scan" "3 1 hit" "$F_R $F_X $(cat "$Ee/obs/scan-S0.verdict")"
# E: any other incomplete reason: no re-scan, today's verdict
for c in UF:"a file check that errored" UMIS:"an unreadable count that disagrees with the per-process lines" UDUP:"a duplicated count line" UTRUNC:"no scan_complete" UERR:"a missing tool" UV1:"a scan_version other than 2"; do
  v=SCAN_${c%%:*}; f112 "${c#*:}" "f112put $v SCAN_CLEAN"; chk "unreadable plus ${c#*:}: no re-scan, incomplete STOP (exit 3), one scan exec" "3 1 1 incomplete" "$F_R $F_X $F_RD $(cat "$Ee/obs/scan-S0.verdict")"
  has "  ...the unchanged STOP reason" "scan S0: incomplete or ambiguous (isolation unmeasured, not clean)" "$(STOPPED)"
done
f112 "unreadable with a non-zero exec rc" 'f112put SCAN_U SCAN_CLEAN; echo 1 >"$SIM/h/scan-rc"'; chk "unreadable and the exec itself failed (rc 1): no re-scan, incomplete" "3 1 incomplete" "$F_R $F_X $(cat "$Ee/obs/scan-S0.verdict")"
has "  ...the exec rc is in the marker" "verdict=incomplete exec_rc=1" "$(cat "$Ee/obs/secret-scan-incomplete")"
f112 "a clean scan whose exec failed" 'f112put SCAN_CLEAN; echo 1 >"$SIM/h/scan-rc"'; chk "a clean-looking scan with exec rc 1 is incomplete (unchanged), one exec" "3 1 incomplete" "$F_R $F_X $(cat "$Ee/obs/scan-S0.verdict")"
f112 "a re-scan that has another defect" 'f112put SCAN_U SCAN_UF SCAN_CLEAN'; chk "unreadable on scan 1, a file error on scan 2: the loop ends at scan 2, incomplete (the clean scan 3 is never taken)" "3 2 incomplete" "$F_R $F_X $(cat "$Ee/obs/scan-S0.verdict")"
# F: dry mode and the unit predicate
chk "dry mode makes one scan and never re-scans (function level: scan_reads=1, one scan in the transcript)" "F112:scan_reads=1|1" "$(L1 dry-run 'b=$(grep -c "scan_version 2" "$E/transcript.txt" 2>/dev/null || true); d2_scan S0; echo "F112:$(head -n 1 "$E/obs/scan-S0.reads.txt" | sed "s/ scan_wait_ms=.*//")|$(($(grep -c "scan_version 2" "$E/transcript.txt") - b))"' 2>&1 | grep '^F112:')"
chk "  ...the dry verdict file is unchanged (DRY-RUN-not-measured)" "F112:DRY-RUN-not-measured" "$(L1 dry-run 'd2_scan S0; echo "F112:$(cat "$E/obs/scan-S0.verdict")"' 2>&1 | grep '^F112:')"
pred() { printf "$1" >"$SC/pred.txt"; L1 stub-exec "e1_scan_unreadable_only '$SC/pred.txt' ${2:-0} && echo F112:yes || echo F112:no" 2>&1 | grep '^F112:' | sed 's/F112://'; }
chk "predicate: the sole-defect scan qualifies" yes "$(pred "$SCAN_U")"; chk "predicate: a clean scan does not" no "$(pred "$SCAN_CLEAN")"; chk "predicate: a hit scan does not" no "$(pred "$SCAN_HITP")"
chk "predicate: a non-zero exec rc does not" no "$(pred "$SCAN_U" 1)"; chk "predicate: a count of 0 with an unreadable line does not" no "$(pred "${SCAN_U/proc_unreadable 1/proc_unreadable 0}")"
chk "predicate: a non-numeric count does not" no "$(pred "${SCAN_U/proc_unreadable 1/proc_unreadable x}")"; chk "predicate: an empty output does not" no "$(pred "")"
# G: the re-scan covers S1a, S1b and S2 as well (end to end through the real steps)
newsim; for s in pre apply herdr scan0; do r=$(runstep $s); done; owner_ready; r=$(runstep create-b); chk "f112 S1a-counter: create-b clean" 0 "$r"; snap f112b
from f112b; f112put SCAN_U SCAN_CLEAN; r=$(E1_NAPF=0.2 runstep create-a); chk "S1a-agent: unreadable then clean: create-a passes (the RUN 1211-0809 case)" 0 "$r"; chk "  ...S1a-agent verdict clean, scan_reads=2" "clean 2" "$(cat "$Ee/obs/scan-S1a-agent.verdict") $(rdof S1a-agent)"
chk "  ...the gate the next step relies on (d2_scan_clean S1a-agent) holds" yes "$(L1 stub-exec 'd2_scan_clean S1a-agent && echo F112:yes' 2>&1 | grep '^F112:' | sed 's/F112://')"
from f112b; printf "$SCAN_U" >"$SIM/h/scan"; r=$(E1_NAPF=0.2 runstep create-a); chk "S1a-agent: persistent unreadable: create-a STOPs (exit 3), as RUN 1211-0809" 3 "$r"; has "  ...the RUN 1211-0809 STOP text" "scan S1a-agent: incomplete or ambiguous (isolation unmeasured, not clean)" "$(STOPPED)"
rd=$(rdof S1a-agent); inr "$rd" 5 7 && ok "  ...bounded: scan_reads=$rd within [5, 7]" || bad "  ...scan_reads=$rd not within [5, 7]"
from f112b; f112put SCAN_CLEAN SCAN_HITP; r=$(E1_NAPF=0.2 runstep create-a); chk "S1a-agent clean on the first scan: no re-scan and create-a passes" "0 1" "$r $(rdof S1a-agent)"
newsim; for s in pre apply herdr scan0; do r=$(runstep $s); done; owner_ready; for s in create-b create-a; do r=$(runstep $s); done
printf "$SCAN_U" >"$SIM/h/scan-uq1"; printf "$SCAN_CLEAN" >"$SIM/h/scan-uq2"; printf 'scan-uq1\nscan-uq2\nscan-uq1\nscan-uq2\n' >"$SIM/h/scan-q"
r=$(E1_NAPF=0.2 runstep attach); chk "S1b: the agent's and the counter's scans each unreadable once then clean: attach passes" 0 "$r"
chk "  ...S1b-agent and S1b-counter each took 2 scans and are clean" "2 2 clean clean" "$(rdof S1b-agent) $(rdof S1b-counter) $(cat "$Ee/obs/scan-S1b-agent.verdict") $(cat "$Ee/obs/scan-S1b-counter.verdict")"
from t4b; f112put SCAN_U SCAN_CLEAN; r=$(E1_NAPF=0.2 runstep t8); chk "S2 (t8): unreadable then clean: t8 passes" 0 "$r"
chk "  ...t8-scan.txt is the final (clean) scan, the first is kept as t8-scan.txt.1, scan_reads=2" "clean 2 yes" "$(L1 stub-exec 'echo F112:$(secret_scan_verdict "$E/obs/t8-scan.txt")' 2>&1 | grep '^F112:' | sed 's/F112://') $(rdof S2) $([ -s "$Ee/obs/t8-scan.txt.1" ] && echo yes)"
[ ! -e "$Ee/obs/secret-scan-incomplete" ] && ok "  ...no secret-scan-incomplete marker" || bad "  ...marker written"
from t4b; printf "$SCAN_U" >"$SIM/h/scan"; r=$(E1_NAPF=0.2 runstep t8); rd=$(rdof S2)
inr "$rd" 5 7 && ok "S2 (t8): persistent unreadable: bounded, scan_reads=$rd within [5, 7]" || bad "S2: scan_reads=$rd not within [5, 7]"
has "  ...the unchanged marker (unverified class, as before)" "S2: see $Ee/obs/t8-scan.txt (verdict=incomplete exec_rc=0)" "$(cat "$Ee/obs/secret-scan-incomplete" 2>/dev/null)"
from t4b; f112put SCAN_HITP SCAN_CLEAN; rm -f "$SIM/h/scan-execs"; r=$(E1_NAPF=0.2 runstep t8); chk "S2 (t8): a hit on scan 1: no re-scan, secret-hit" "1 yes" "$(wc -l <"$SIM/h/scan-execs") $([ -e "$Ee/obs/secret-hit" ] && echo yes)"
# H: the hook is the existing guarded one (e1_r1_napf); a real run uses the 10 s bound and the 2 s interval
chk "the scan bound and interval are 10 s and 2 s" "10 2" "$(L1 stub-exec 'echo $E1_SCAN_WAIT_S $E1_SCAN_POLL_S' 2>&1 | tail -n 1)"
chk "the re-scan scales only through e1_r1_napf (guarded)" 1 "$(L1 stub-exec 'declare -f e1_scan_measure' 2>&1 | grep -c -F 'e1_r1_napf')"; chk "  ...and never reads NAP_FACTOR itself" 0 "$(L1 stub-exec 'declare -f e1_scan_measure' 2>&1 | grep -c -F 'NAP_FACTOR')"
chk "experiments/exp-008 is byte-identical to 065950a (the base of FIND-112; the D1 scan template and parser are unchanged)" 0 "$(git -C "$X9/../.." diff --name-only 065950a -- experiments/exp-008 | grep -c .)"

echo; echo "PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" = 0 ]
