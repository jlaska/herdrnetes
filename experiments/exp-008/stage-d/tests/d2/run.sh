#!/usr/bin/env bash
# EXP-008 Stage D2 overlay: offline tests (proposal C-16). No cluster (KUBECONFIG=/dev/null), no gateway, no credential, no model.
# kubectl/openshell are the D2 stubs (tests/d2/stubs, which delegate to tests/d1/stubs). Every case runs under `env -i`.
#   UPDATE_GOLDEN=1   rewrite tests/d2/golden/dry-all-transcript.txt from this run
set -uo pipefail
T=$(cd "$(dirname "$0")" && pwd); D=$(cd "$T/../.." && pwd); X=$(cd "$D/.." && pwd); T1=$D/tests/d1
SC=$(mktemp -d); if [ "${KEEP_SC:-0}" = 1 ]; then echo "KEEP_SC: $SC"; else trap 'rm -rf "$SC"' EXIT; fi
UVBIN=${UV_BIN_DIR:-/home/linuxbrew/.linuxbrew/bin}
PASS=0 FAIL=0 SKIP=0
ok() { PASS=$((PASS + 1)); echo "ok   $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
chk() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if grep -q -F -e "$2" <<<"$3"; then ok "$1"; else bad "$1: [$2] not in output"; fi; }
hasnt() { if grep -q -F -e "$2" <<<"$3"; then bad "$1: [$2] unexpectedly present"; else ok "$1"; fi; }
RUNID=1128-1200 SBXN=exp008d-1128-1200 PROV=exp008d-1128-1200-anthropic
IA=ghcr.io/x/ha@sha256:$(printf 'a%.0s' {1..64}) IB=ghcr.io/x/hb@sha256:$(printf 'b%.0s' {1..64}) IB2=ghcr.io/x/hb@sha256:$(printf 'c%.0s' {1..64})
GWFX=$SC/gwfx; env -i PATH="$UVBIN:/usr/bin:/bin" bash "$T1/gwfixture.sh" "$GWFX" openshell.gateway-ns.svc.cluster.local exp008d-gw >/dev/null 2>&1 || { echo "FAIL gateway test fixture"; exit 1; }
n=0
TSF=$(( $(date +%s%3N) + 600000 ))
hl() { printf 'hn-attach: event=%s sandbox=%s %s pid=%s ts=%s\\n' "$1" "$SBXN" "$2" "${3:-77}" "${4:-$TSF}"; }
newsim() { n=$((n + 1)); SIM=$SC/sim$n; HXD=$SC/hx$n; mkdir -p "$SIM" "$HXD/d1-gateway"; cp "$GWFX/in/metadata.json" "$GWFX/in/ca.crt" "$GWFX/in/server.crt" "$HXD/d1-gateway/"
  echo uid-ks >"$SIM/ks-uid"; echo absent >"$SIM/phase"; echo "https://openshell.gateway-ns.svc.cluster.local:8080" >"$SIM/endpoint"
  printf '%b' "$(hl start 'ppid=1 tty=pts0 pane=pw1')$(hl baseline 'started_time="1000" expected="1000" phase="Ready"')$(hl connect 'n=1')" >"$SIM/hnlog"
  Ee=$HXD/run-d2/$RUNID/e; }
EI() { local mode=$1; shift
  env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" \
    HX_D1="$HXD" D1_WORKSPACE=exp008d SIM="$SIM" SIM_RUN=$RUNID SIM_SBX=$SBXN D1_TESTING=1 KUBECTL_BIN="$T/stubs/kubectl" OPENSHELL_BIN="$T/stubs/openshell" \
    CRED_SECRET=cred PIN_KUBE_SYSTEM_UID=uid-ks IMG_HA="$IA" IMG_HB="$IB" IMG_HB2="$IB2" H_A_APPROVED="${H_A_APPROVED:-}" \
    D2_TMO_TEST_S="${D2_TMO_TEST_S:-}" READY_TIMEOUT=2 POLL_S=0.1 NAP_FACTOR=0.02 D2_TRANSCRIPT_POLLS=5 D2_M5_POLLS="${D2_M5_POLLS:-30}" D1_MODE="$mode" "$@"; }
S() { local mode=$1; shift; EI "$mode" "$D/d1/staged1.sh" "--$mode" --stage d2 "$@"; }
runstep() { S stub-exec $RUNID "$@" >"$SC/step.out" 2>&1 </dev/null; echo $?; }
# L2 <mode> <script>: source lib.sh + the D2 overlay and initialise a run (function-level tests)
L2() { local mode=$1 script=$2; EI "$mode" env D_STAGE=d2 D1_RUNDIR=run-d2 HERE="$D/d1" bash -c "set -u; D1_MODE=$mode; HERE='$D/d1'; . '$D/d1/lib.sh'; . '$D/d2/lib-d2.sh' || exit 2; d1_init $RUNID || exit 2; d2_init || exit 2; STEP=test; $script"; }
SCAN_CLEAN='scan_version 2\nproc_root /proc\nself_pid 7\nproc_pids 5\nproc_hits 0\nproc_hit_fields 0\nproc_unreadable 0\nproc_gone 0\nfiles_with_key_or_jwt /home/herdr 0 ok\nfiles_with_key_or_jwt /run/herdr 0 absent\nfiles_with_key_or_jwt /tmp 0 ok\noidc_token_json 0 ok\nscan_complete 1\n'
READY='attached read-only; retry input after the owner disconnects\nopenshell: input enabled\n$ \n'
owner_ready() { echo "$PROV" >"$SIM/providers"; printf 'ID TYPE\nclaude-code-exp008c agent\n' >"$SIM/profiles"; }

echo "== 1. dry-run: D2 golden transcript, nothing executed, nothing refused; the D1 golden is untouched"
newsim; mkdir -p "$SC/bin"; printf '#!/bin/sh\ntouch "%s/EXECUTED"\n' "$SC" >"$SC/bin/kubectl"; cp "$SC/bin/kubectl" "$SC/bin/openshell"; chmod +x "$SC/bin/"*
out=$(env -i HOME="$HOME" PATH="$SC/bin:$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" HX_D1="$HXD" D1_WORKSPACE=exp008d IMG_HA="$IA" IMG_HB="$IB" IMG_HB2="$IB2" "$D/d1/staged1.sh" --stage d2 $RUNID all 2>&1); rc=$?
chk "dry-run --stage d2 'all' exits 0" 0 "$rc"
[ ! -e "$SC/EXECUTED" ] && ok "dry-run executed no kubectl or openshell binary" || bad "dry-run executed a binary"
chk "dry-run: no refused calls" 0 "$(grep -c . "$Ee/refused.log")"
[ -d "$HXD/run-d2/$RUNID" ] && [ ! -d "$HXD/run/$RUNID" ] && ok "D2 evidence lives under run-d2/ (never mixed with D1 runs)" || bad "D2 evidence directory"
if [ "${UPDATE_GOLDEN:-0}" = 1 ]; then cp "$Ee/transcript.txt" "$T/golden/dry-all-transcript.txt"; fi
if diff -u "$T/golden/dry-all-transcript.txt" "$Ee/transcript.txt" >"$SC/golden.diff"; then ok "D2 dry-run argv transcript equals the golden file ($(wc -l <"$Ee/transcript.txt") lines)"; else bad "D2 golden transcript differs"; head -n 20 "$SC/golden.diff"; fi
TX=$(cat "$Ee/transcript.txt")
chk "exactly one sandbox create" 1 "$(grep -c '^O sandbox create ' <<<"$TX")"
cl=$(grep '^O sandbox create ' <<<"$TX")
chk "the create carries exactly one --provider" 1 "$(grep -o -- ' --provider ' <<<"$cl" | wc -l)"
has "...naming this run's provider, right after --from <agent image>" "--from ghcr.io/jlaska/herdrnetes-exec@sha256:b70f90a6fc045d45cdef4642e00fa188c167b95a976cfac2f7fea73de9ff4f18 --provider $PROV --detach" "$cl"
has "...with the D2 stage label" "--label exp008.stage=d2" "$cl"
for f in --policy --upload --keep --no-keep --forward --expose --driver-config --editor; do hasnt "create has no $f" " $f" "$cl"; done
ln_scan() { grep -n "$1" <<<"$TX" | head -n 1 | cut -d: -f1; }
s0=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 1p | cut -d: -f1); cr=$(ln_scan '^O sandbox create '); s1a=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 2p | cut -d: -f1)
s1b=$(grep -n '^KXH .*scan_version 2' <<<"$TX" | sed -n 3p | cut -d: -f1); p1=$(grep -n '^KH .*send-text .*Remember this codeword' <<<"$TX" | head -n 1 | cut -d: -f1)
[ -n "$s0" ] && [ -n "$cr" ] && [ "$s0" -lt "$cr" ] && ok "S0 scan precedes the sandbox create" || bad "S0 order ($s0 vs create $cr)"
[ -n "$s1a" ] && [ "$s1a" -gt "$cr" ] && ok "S1a scan follows the create" || bad "S1a order"
[ -n "$s1b" ] && [ -n "$p1" ] && [ "$s1b" -lt "$p1" ] && ok "S1b scan precedes the first probe typed into a pane" || bad "S1b order ($s1b vs probe $p1)"
chk "four scans in a full run (S0, S1a, S1b, S2)" 4 "$(grep -c '^KXH .*scan_version 2' <<<"$TX")"
has "read-only provider listing form" "O provider list --workspace exp008d --names" "$TX"
has "read-only profile listing form" "O profile list --workspace exp008d" "$TX"
hasnt "no provider/profile mutation" "provider create" "$TX"; hasnt "..." "provider delete" "$TX"; hasnt "..." "profile import" "$TX"; hasnt "..." "profile delete" "$TX"
c=$(grep -E '^(KW|O sandbox (create|delete)|K[XHPW]*) ' <<<"$TX" | grep -c 'port-forward\|sandbox exec\|sandbox forward\|sandbox connect\|server stop'); chk "no forbidden verbs" 0 "$c"
chk "the golden key prefix never appears literally in the transcript" 0 "$(grep -c 'sk-ant-' "$Ee/transcript.txt")"
while IFS= read -r l; do t=${l#*send-text * }; [ "${#t}" -le 200 ] && [[ $t =~ ^[A-Za-z0-9\ _.:=/-]+$ ]] && ok "probe text fits the KH operand allowlist (${#t} chars)" || bad "probe text outside the allowlist: $t"; done < <(grep '^KH .*send-text .*PROBE-' <<<"$TX")
has "report states what a clean scan does not prove" "a clean result is not proof that no opaque credential is present" "$out"
has "report runs the local evidence scan" "evidence-scan=clean" "$out"
# D1 unchanged: the D1 dry-run still equals its golden byte for byte (the full D1 suite also checks this)
newsim; o1=$(env -i HOME="$HOME" PATH="$SC/bin:$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" HX_D1="$HXD" D1_WORKSPACE=exp008d IMG_HA="$IA" IMG_HB="$IB" IMG_HB2="$IB2" "$D/d1/staged1.sh" $RUNID all 2>&1)
cmp -s "$T1/golden/dry-all-transcript.txt" "$HXD/run/$RUNID/e/transcript.txt" && ok "D1 dry-run transcript is byte-identical to the D1 golden" || bad "D1 golden changed"
hasnt "D1 run carries no --provider" "--provider" "$(cat "$HXD/run/$RUNID/e/transcript.txt")"; hasnt "D1 run has no scan0" "scan S0" "$o1"
o=$(EI dry-run "$D/d1/staged1.sh" $RUNID scan0 2>&1); chk "scan0 is refused without --stage d2" 2 "$?"
o=$(EI dry-run "$D/d1/staged1.sh" --stage d3 $RUNID pre 2>&1); chk "--stage accepts only d1|d2" 2 "$?"
o=$(EI dry-run "$D/d1/staged1.sh" --net-only --stage d2 $RUNID pre 2>&1); chk "--stage d2 with --net-only is refused" 2 "$?"

echo "== 2. C-18: the D2 task variant is the C4 task plus exactly the approved delta"
newsim; o=$(L2 dry-run 'pkg_build "$L/p.tar" && mkdir -p "$L/x" && tar -xf "$L/p.tar" -C "$L/x" && echo BUILT; echo "DIR=$L/x"'); has "pkg_build succeeds" BUILT "$o"; PX=$(sed -n 's/^DIR=//p' <<<"$o")
chk "launch.sh delta: only STEP_SLEEP=45 -> 2" "<STEP_SLEEP=2 >STEP_SLEEP=45" "$(diff "$PX/launch.sh" "$X/stage-c4/task/launch.sh" | grep '^[<>]' | sed 's/^\([<>]\) /\1/' | sort | tr '\n' ' ' | sed 's/ $//')"
chk "step.sh delta: 3 lines (MAX, two sleep defaults)" 3 "$(diff "$PX/step.sh" "$X/stage-c4/task/step.sh" | grep -c '^<')"
has "step.sh MAX=250" "MAX=250" "$(grep '^MAX=' "$PX/step.sh")"
chk "prompt delta: 2 lines (120 -> 250)" 2 "$(diff "$PX/prompt.txt" "$X/stage-c/task/prompt.txt" | grep -c '^<')"
cmp -s "$PX/settings.json" "$X/stage-c/task/settings.json" && ok "settings.json byte-identical to Stage C" || bad "settings.json changed"
newsim; o=$(L2 dry-run 'build_create && cat "$E/obs/d2-launch-check.txt"'); has "launch_check passes (C4 transport, byte budget, determinism)" "launch_check=pass" "$o"; has "...deterministic rebuild" "deterministic=yes" "$o"

echo "== 3. C-04/C-05: the create allowlist and the read-only listings (refused calls return 97 and are logged)"
refused() { local o rc; o=$(L2 "${2:-dry-run}" "$3; echo RC=\$?; wc -l <\"\$E/refused.log\"" 2>&1); rc=$(sed -n 's/^RC=//p' <<<"$o" | head -n 1)
  if [ "$rc" = 97 ] && [ "$(tail -n 1 <<<"$o")" -ge 1 ] 2>/dev/null; then ok "refused: $1"; else bad "not refused: $1 (rc=$rc) $(tail -n 3 <<<"$o")"; fi; }
allowed() { local o rc; newsim; o=$(L2 "${2:-dry-run}" "$3; echo RC=\$?; wc -l <\"\$E/refused.log\"" 2>&1); rc=$(sed -n 's/^RC=//p' <<<"$o" | head -n 1)
  if [ "$rc" = 0 ] && [ "$(tail -n 1 <<<"$o")" = 0 ]; then ok "allowed: $1"; else bad "not allowed: $1 (rc=$rc) $(tail -n 3 <<<"$o")"; fi; }
newsim
B='build_create'
allowed "the exact recorded D2 create" dry-run "$B; O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "create with a second --provider" dry-run "$B; CREATE_OPTS+=(--provider x); O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "create naming another run's provider" dry-run "$B; CREATE_OPTS[3]=exp008d-0101-0101-anthropic; O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "create with --provider=<name>" dry-run "$B; CREATE_OPTS[2]=--provider=\$D2_PROVIDER; unset 'CREATE_OPTS[3]'; CREATE_OPTS=(\"\${CREATE_OPTS[@]}\"); O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "create with the provider moved after another option" dry-run "$B; CREATE_OPTS=(--from \$AGENT_IMG --detach --provider \$D2_PROVIDER --tty --restart-policy never --no-auto-providers --label exp008.run=\$RUN --label exp008.stage=d2); O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "create without any provider" dry-run "$B; CREATE_OPTS=(--from \$AGENT_IMG --detach --tty --restart-policy never --no-auto-providers --label exp008.run=\$RUN --label exp008.stage=d2); O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
for f in --policy=x --upload=x --keep --no-keep --forward=1 --expose=1 --driver-config=x --editor=x; do
  refused "create with $f (even when recorded)" dry-run "$B; CREATE_OPTS+=($f); O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""; done
refused "create argv that differs from the recorded one" dry-run "$B; O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- /bin/sh -c true"
refused "create in another workspace" dry-run "$B; O sandbox create --workspace default --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "create without S0 clean (stub-exec)" stub-exec "$B; O sandbox create --workspace exp008d --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
allowed "provider list (names, this workspace)" dry-run "O provider list --workspace exp008d --names"
allowed "profile list (this workspace)" dry-run "O profile list --workspace exp008d"
refused "provider list without --names" dry-run "O provider list --workspace exp008d"
refused "provider list across all workspaces" dry-run "O provider list --workspace exp008d --names --all-workspaces"
refused "provider list in another workspace" dry-run "O provider list --workspace default --names"
refused "provider get" dry-run "O provider get --workspace exp008d \$D2_PROVIDER"
refused "provider create" dry-run "O provider create --name x --type y"
refused "provider delete" dry-run "O provider delete \$D2_PROVIDER"
refused "profile delete" dry-run "O profile delete claude-code-exp008c"
refused "profile import" dry-run "O provider profile import -f x"
refused "sandbox exec with any other command (D1 rule kept)" dry-run "O sandbox exec --workspace exp008d \$SBX -- true"
allowed "Amendment 4: the fixed X5 probe through openshell sandbox exec (this run's sandbox and workspace)" dry-run "O sandbox exec --workspace exp008d \$SBX \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\""
refused "X5 exec with another script" dry-run "O sandbox exec --workspace exp008d \$SBX \"\${D2_X5_EXEC_TAIL[@]}\" 'print(1)'"
refused "X5 exec with a shell instead of python" dry-run "O sandbox exec --workspace exp008d \$SBX --no-tty --no-login-shell --timeout 60 -- sh -c id"
refused "X5 exec with an extra --env" dry-run "O sandbox exec --workspace exp008d \$SBX --env A=1 \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\""
refused "X5 exec with a trailing extra argument" dry-run "O sandbox exec --workspace exp008d \$SBX \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\" extra"
refused "X5 exec without --no-login-shell" dry-run "O sandbox exec --workspace exp008d \$SBX --no-tty --timeout 60 -- python3 -I -c \"\$D2_X5PY\""
refused "X5 exec with --tty" dry-run "O sandbox exec --workspace exp008d \$SBX --tty --no-login-shell --timeout 60 -- python3 -I -c \"\$D2_X5PY\""
refused "X5 exec with --timeout 0" dry-run "O sandbox exec --workspace exp008d \$SBX --no-tty --no-login-shell --timeout 0 -- python3 -I -c \"\$D2_X5PY\""
refused "X5 exec against another sandbox" dry-run "O sandbox exec --workspace exp008d exp008d-0101-0101 \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\""
refused "X5 exec with the -n name form" dry-run "O sandbox exec --workspace exp008d -n \$SBX \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\""
refused "X5 exec in another workspace" dry-run "O sandbox exec --workspace default \$SBX \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\""
refused "X5 exec with --workspace= form" dry-run "O sandbox exec --workspace=exp008d \$SBX \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\""
refused "X5 exec before this run created a sandbox (stub-exec identity guard)" stub-exec "O sandbox exec --workspace exp008d \$SBX \"\${D2_X5_EXEC_TAIL[@]}\" \"\$D2_X5PY\""
refused "sandbox connect (D1 rule kept)" dry-run "O sandbox connect --workspace exp008d \$SBX"
refused "KXW unknown script" dry-run "KXW counterlog"

echo "== 4. C-02: the D2 approval record"
newsim
rec() { # rec <file> [key=value overrides...]: a correct record, then overrides
  local f=$1; shift
  { echo D2-approved-by-owner; echo run=$RUNID; echo revision=$(printf 'e%.0s' {1..40}); echo context=ctx; echo kube_system_uid=uid-ks; echo site_sha256=$(printf 'f%.0s' {1..64}); echo workspace=exp008d
    echo scope=pre..t8,cleanup,report; echo img_ha=$IA; echo img_hb=$IB; echo img_hb2=$IB2; echo agent_img=ghcr.io/jlaska/herdrnetes-exec@sha256:b70f90a6fc045d45cdef4642e00fa188c167b95a976cfac2f7fea73de9ff4f18
    echo provider=$PROV; echo profile=claude-code-exp008c; echo budget_usd=2; echo stop_usd=1.60; echo console_cap_usd=5; echo step_sleep=2; echo steps_max=250; echo wall_max_s=21600; echo h_a_approved=0; } >"$f"
  local kv; for kv in "$@"; do if [[ $kv == -* ]]; then sed -i "/^${kv#-}=/d" "$f"; elif [[ $kv == +* ]]; then echo "${kv#+}" >>"$f"; else sed -i "s|^${kv%%=*}=.*|$kv|" "$f"; fi; done
  chmod 600 "$f"; }
ac() { L2 dry-run "CTX=ctx; d2_approval_check '$1' $(printf 'e%.0s' {1..40}) $(printf 'f%.0s' {1..64})" 2>&1; }
rec "$SC/a.ok"; chk "a complete, matching record is ok" ok "$(ac "$SC/a.ok")"
for kv in budget_usd=3 stop_usd=1.80 console_cap_usd=10 step_sleep=45 steps_max=120 wall_max_s=9999 provider=exp008d-0101-0101-anthropic profile=other agent_img=ghcr.io/jlaska/herdrnetes-exec@sha256:$(printf '0%.0s' {1..64}) \
  revision=$(printf '1%.0s' {1..40}) site_sha256=$(printf '2%.0s' {1..64}) context=other kube_system_uid=x workspace=default run=0101-0101 img_hb=$IA scope=pre..cleanup h_a_approved=1; do
  rec "$SC/a.x" "$kv"; chk "record mismatch ${kv%%=*} is refused" "record:mismatch-${kv%%=*}" "$(ac "$SC/a.x")"; done
rec "$SC/a.x" wall_max_s=5400; chk "a pre-OD-7 record (wall_max_s=5400) is refused" record:mismatch-wall_max_s "$(ac "$SC/a.x")"
rec "$SC/a.x" -stop_usd; chk "record missing a key is refused" record:missing-stop_usd "$(ac "$SC/a.x")"
rec "$SC/a.x" +budget_usd=2; chk "record with a duplicated key is refused" record:duplicate-budget_usd "$(ac "$SC/a.x")"
rec "$SC/a.x" +extra=1; chk "record with an unknown key is refused" record:unknown-key-extra "$(ac "$SC/a.x")"
rec "$SC/a.x"; sed -i 1s/.*/D1-approved-by-owner/ "$SC/a.x"; chk "a D1 header is not a D2 approval" record:header "$(ac "$SC/a.x")"
rec "$SC/a.x"; chmod 664 "$SC/a.x"; chk "a group-writable record is refused" record:group-or-world-writable "$(ac "$SC/a.x")"
newsim; printf 'D1-approved-by-owner\n%s\n' "$RUNID" >"$HXD/owner-approval-d1"
o=$(EI live env CTX=ctx "$D/d1/staged1.sh" --live --stage d2 $RUNID pre 2>&1); chk "live --stage d2 never accepts owner-approval-d1" 2 "$?"; has "...it names the D2 record" "owner-approval-d2" "$o"
LIVEV=(CTX=ctx GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=app GATEWAY_POD_LABEL_VALUE=gw CRED_SECRET=credx PROBE_HOST=probe.test LIVE_HERDR_NS=herdrnetes-exp STORAGE_CLASS=sc POD_GATEWAY_NAME=gwx OIDC_EXPECT_ISSUER=https://idp.test/ OIDC_EXPECT_CLIENT_ID=cid OIDC_EXPECT_AUDIENCE=aud)
newsim; rec "$HXD/owner-approval-d2"; o=$(EI live env "${LIVEV[@]}" "$D/d1/staged1.sh" --live --stage d2 $RUNID pre 2>&1); chk "live --stage d2 with a record that does not bind this checkout/site is refused (exit 2)" 2 "$?"; has "...before any step runs" "D2 authorization refused" "$o"
[ ! -s "$SIM/kubectl-calls" ] && ok "...and nothing reached kubectl" || bad "kubectl called before the D2 authorization"

echo "== 5. C-12: scan checkpoints S0, S1a, S1b (stub-exec); hit and incomplete STOP"
s2setup() { newsim; printf "$SCAN_CLEAN" >"$SIM/scan"; printf "$READY" >"$SIM/pane-pw1"; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; }
s2setup; r=$(runstep scan0); chk "S0 clean passes" 0 "$r"; chk "S0 verdict recorded clean" clean "$(cat "$Ee/obs/scan-S0.verdict")"
s2setup; printf "${SCAN_CLEAN/proc_hits 0\\nproc_hit_fields 0/proc_hit pid=9 comm=sh field=environ type=key_prefix\\nproc_hits 1\\nproc_hit_fields 1}" >"$SIM/scan"; r=$(runstep scan0); chk "S0 hit STOPs (exit 3)" 3 "$r"; [ -e "$Ee/obs/secret-hit" ] && ok "  ...as a secret hit" || bad "  no secret-hit"; has "  ...tagged S0" "S0" "$(cat "$Ee/obs/secret-hit")"
r=$(runstep create); chk "  ...and create cannot run after the STOP" 4 "$r"
s2setup; printf "${SCAN_CLEAN/proc_unreadable 0/proc_unreadable pid=3 comm=x field=environ\\nproc_unreadable 1}" >"$SIM/scan"; r=$(runstep scan0); chk "S0 incomplete STOPs (exit 3)" 3 "$r"; [ -e "$Ee/obs/secret-scan-incomplete" ] && ok "  ...recorded incomplete, not clean" || bad "  not incomplete"; [ ! -e "$Ee/obs/secret-hit" ] && ok "  ...and not a hit" || bad "  hit recorded"
s2setup; : >"$SIM/scan"; r=$(runstep scan0); chk "S0 empty output STOPs (incomplete)" 3 "$r"
s2setup; owner_ready; r=$(runstep create); chk "create without scan0 STOPs (S0 not clean in this run)" 3 "$r"; has "  ...reason" "S0 baseline scan is not clean" "$(cat "$SC/step.out")"; hasnt "  ...no create was sent" "sandbox create" "$(cat "$SIM/openshell-calls" 2>/dev/null)"
s2setup; runstep scan0 >/dev/null; r=$(runstep create); chk "create without the owner's provider STOPs (OC-3b)" 3 "$r"; has "  ...reason" "is not listed in workspace exp008d (owner step OC-3b)" "$(cat "$SC/step.out")"; hasnt "  ...no create was sent" "sandbox create" "$(cat "$SIM/openshell-calls" 2>/dev/null)"
s2setup; runstep scan0 >/dev/null; owner_ready; r=$(runstep create); chk "create after S0 clean and the owner's provider: passes (Kata gate, S1a clean)" 0 "$r"; chk "  S1a verdict clean" clean "$(cat "$Ee/obs/scan-S1a.verdict")"
has "  the sandbox create carried the run's provider" "--provider $PROV" "$(grep 'sandbox create' "$SIM/openshell-calls")"; has "  baseline identity has the conversation fields" "transcript_count=1" "$(cat "$Ee/obs/base-ident.txt")"; chk "  baseline identity has 10 elements" 10 "$(grep -c '=.' "$Ee/obs/base-ident.txt")"
has "  mid listing recorded the provider" "$PROV" "$(cat "$Ee/inv/mid/providers.txt")"
s2setup; runstep scan0 >/dev/null; owner_ready; printf "${SCAN_CLEAN/\/tmp 0 ok//tmp 1 ok}" >"$SIM/scan.after"; ( sleep 0; ) ; cp "$SIM/scan" "$SIM/scan.s0"
# S1a hit: the scan output changes after S0 (simulate a key-shaped file appearing after the provider exists)
cp "$SIM/scan.after" "$SIM/scan"; r=$(runstep create); chk "S1a hit STOPs at create (exit 3)" 3 "$r"; has "  ...tagged S1a" "S1a" "$(cat "$Ee/obs/secret-hit")"; [ -s "$Ee/created-sandbox-id" ] && ok "  ...the created sandbox stays tracked for guarded cleanup" || bad "  sandbox not tracked"
s2setup; runstep scan0 >/dev/null; owner_ready; runstep create >/dev/null; : >"$SIM/hnlog"; touch "$SIM/pod-tmpfs"
printf "${SCAN_CLEAN/proc_hits 0\\nproc_hit_fields 0/proc_hit pid=44 comm=ssh-proxy field=cmdline type=jwt\\nproc_hits 1\\nproc_hit_fields 1}" >"$SIM/scan"
r=$(runstep ctl); chk "S1b hit (active attachment) STOPs ctl (exit 3)" 3 "$r"; has "  ...tagged S1b" "S1b" "$(cat "$Ee/obs/secret-hit")"; has "  ...metadata names pid/comm/field/type, no value" "proc_hit pid=44 comm=ssh-proxy field=cmdline type=jwt" "$(cat "$Ee/obs/scan-S1b.txt")"
hasnt "  ...no probe was typed before S1b" "PROBE-" "$(cat "$Ee/sends.log" 2>/dev/null)"
r=$(runstep t1); chk "  ...and no D-T step runs after the STOP" 4 "$r"

echo "== 6. C-07: identity (process + conversation)"
newsim; o=$(L2 dry-run 'printf "pid=1\nstart=2\nnonce=3\nprocstart=2\nsid=s\ntranscript_count=1\ntranscript_rel=p/s.jsonl\ntranscript_head_sha256=h\npod_uid=u\nmain_process_started_at_ms=9\n" >"$E/a"; cp "$E/a" "$E/b"; ident_cmp "$E/a" "$E/b"; sed -i s/^sid=s/sid=t/ "$E/b"; ident_cmp "$E/a" "$E/b"; cp "$E/a" "$E/b"; sed -i s/^transcript_head_sha256=h/transcript_head_sha256=x/ "$E/b"; ident_cmp "$E/a" "$E/b"; head -n 6 "$E/a" >"$E/c"; ident_cmp "$E/c" "$E/c"')
chk "identity: same, SID change, transcript head change, a 6-element (D1) record" "same changed changed changed" "$(tr '\n' ' ' <<<"$o" | sed 's/ $//')"
evsetup2() { newsim; printf "$SCAN_CLEAN" >"$SIM/scan"; printf "$READY" >"$SIM/pane-pw1"; echo "${IV:-0.3}" >"$SIM/step-iv"; echo "${SMAX:-250}" >"$SIM/steps-max"; echo 1.5 >"$SIM/rollout-sleep"; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; runstep scan0 >/dev/null; owner_ready; runstep create >/dev/null
  printf "$SCAN_CLEAN" >"$Ee/obs/scan-S1b.txt"; echo clean >"$Ee/obs/scan-S1b.verdict"; echo pw1 >"$Ee/obs/pane-p1"; printf "$READY" >"$SIM/pane-pw1"; }
evsetup2; echo 0f0e0d0c-0b0a-4908-8706-0504030201ff >"$SIM/sid-override"; r=$(runstep t4a); chk "a changed Claude session id at D-T4a is an identity change: STOP" 3 "$r"; has "  ...labeled Lost" "Lost" "$(cat "$Ee/events.tsv")"
evsetup2; echo 2 >"$SIM/tr-count"; r=$(runstep t4a); chk "two transcripts at D-T4a: identity not capturable -> STOP" 3 "$r"

echo "== 7. C-09/C-11: M3 classes and M5 (stub-exec events)"
evsetup2; r=$(runstep t4a); chk "D-T4a with steps inside the window: completes" 0 "$r"
has "  M3 class pass" "m3_class=pass" "$(cat "$Ee/obs/D-T4a-window-ticks.txt")"; has "  gate PASS (identity, auto, lease, M3)" "D-T4a PASS" "$(cat "$Ee/obs/gates.txt")"
has "  M5 gate PASS (probe replied in-session, further step)" "D-T4a-M5 PASS" "$(cat "$Ee/obs/gates.txt")"
has "  server-unavailable interval recorded separately" "server_unavailable_ms=" "$(cat "$Ee/obs/D-T4a-times.txt")"
ln4=$(grep -n '^D-T4a ' "$Ee/obs/gates.txt" | cut -d: -f1); ln5=$(grep -n '^D-T4a-M5 ' "$Ee/obs/gates.txt" | cut -d: -f1); [ "$ln4" -lt "$ln5" ] && ok "  the M4 gate line is written before the M5 probe (OD-6)" || bad "  M5 before M4"
tg=$(sed -n 's/.*t_trigger=\([0-9]*\).*/\1/p' "$Ee/obs/D-T4a-times.txt"); m5s=$(awk -v t="$tg" '$1 >= t && $3 == "text" && /PROBE-/ {print $1; exit}' "$Ee/sends.log"); pre=$(awk -v t="$tg" -v m="${m5s:-0}" '$1 >= t && $1 < m' "$Ee/sends.log" | wc -l)
[ -n "$m5s" ] && ok "  the M5 probe is the first harness send after the trigger" || bad "  no M5 probe send found"
chk "  zero harness sends between the D-T4a trigger and the M5 probe (M4 zero-send window intact)" 0 "$pre"
has "  the restored pane is Fully restored" "Fully restored" "$(grep '^D-T4a' "$Ee/events.tsv")"
IV=2.0 evsetup2; r=$(D2_M5_POLLS=150 runstep t4a); chk "D-T4a with a 2 s cadence and a ~1.5 s window: completes (window-limited is not a STOP)" 0 "$r"
has "  M3 window-limited (not a PASS, not a continuity failure)" "m3_class=window-limited" "$(cat "$Ee/obs/D-T4a-window-ticks.txt")"; has "  gate says M3 not demonstrated (window-limited)" "D-T4a M3-NOT-DEMONSTRATED-WINDOW-LIMITED" "$(cat "$Ee/obs/gates.txt")"
hasnt "  ...never PASS" "D-T4a PASS" "$(cat "$Ee/obs/gates.txt")"; has "  ...identity unchanged (Fully restored)" "Fully restored" "$(grep '^D-T4a' "$Ee/events.tsv")"
evsetup2; echo 4 >"$SIM/rollout-sleep"; touch "$SIM/stall"; r=$(runstep t4a); has "a stalled agent across an adequate window is a continuity failure" "m3_class=continuity-failure" "$(cat "$Ee/obs/D-T4a-window-ticks.txt")"; has "  gate FAIL" "D-T4a FAIL" "$(cat "$Ee/obs/gates.txt")"
evsetup2; touch "$SIM/no-reply"; r=$(runstep t4a); has "M5: a probe delivered but never answered fails M5 (gating)" "D-T4a-M5 FAIL" "$(cat "$Ee/obs/gates.txt")"
evsetup2; touch "$SIM/bad-reply"; r=$(runstep t4a); has "M5: a reply in the wrong format fails M5" "D-T4a-M5 FAIL" "$(cat "$Ee/obs/gates.txt")"; has "  ...reason recorded" "probe-reply-invalid" "$(cat "$Ee/obs/D-T4a-m5.txt")"
evsetup2; r=$(runstep t5a); has "D-T5a gate PASS and M5 PASS" "D-T5a PASS" "$(cat "$Ee/obs/gates.txt")"; has "..." "D-T5a-M5 PASS" "$(cat "$Ee/obs/gates.txt")"
evsetup2; r=$(runstep t4b); has "D-T4b gates on identity only (no M5)" "D-T4b PASS" "$(cat "$Ee/obs/gates.txt")"; hasnt "  ...no M5 probe at D-T4b" "D-T4b-M5" "$(cat "$Ee/obs/gates.txt")"
SMAX=12 evsetup2; runstep t4a >/dev/null; tm=$(sed -n 's/.*t_gone=\([0-9]*\) t_pod_ready=[0-9]* t_client_attach=\([0-9]*\).*/\1 \2/p' "$Ee/obs/D-T4a-times.txt"); tt=$(sed -n 's/.*t_trigger=\([0-9]*\).*/\1/p' "$Ee/obs/D-T4a-times.txt")
o=$(EI dry-run uv run --no-project --offline python -I "$D/d2/d2metrics.py" m3 "$HXD/run-d2/$RUNID/raw/task/D-T4a" "$HXD/run-d2/$RUNID/raw/tr/D-T4a.jsonl" ${tm% *} ${tm#* } 0 250 "$tt" 12); has "m3: the last step started by the window end is unmeasured (task exhausted), never a stall" '"reason": "task-exhausted"' "$o"
evsetup2; o=$(L2 stub-exec 'd2m() { case $1 in m3) echo "{\"class\": \"unmeasured\", \"reason\": \"task-exhausted\"}" ;; *) command uv run --no-project --offline python -I "$D2_HERE/d2metrics.py" "$@" ;; esac; }; d2_progress D-T4a 1 2 3 4; echo "TICKS=$EV_TICKS"; echo pw1 >"$E/obs/pane-p1"; d2_after_gate D-T4a; grep M5 "$E/obs/gates.txt"; stop_rules; echo NOT-STOPPED' 2>&1)
has "  harness: EV_TICKS unmeasured" "TICKS=unmeasured" "$o"; has "  harness: no M5 probe on an exhausted task" "D-T4a-M5 NOT-RUN task-exhausted" "$o"; has "  harness: STOP (M3 unmeasured, not a Herdr failure)" "task exhausted before an M3-gated event" "$o"; hasnt "  ...the run does not continue" "NOT-STOPPED" "$o"

echo "== 8. C-10/C-19: D-T2 in-flight close, D-T1/D-T3 transcript delivery, A' pollution"
evsetup2; r=$(runstep t2); chk "D-T2 closes with a step in flight and >= 2 more steps follow" 0 "$r"; has "  gate PASS" "D-T2 PASS" "$(cat "$Ee/obs/gates.txt")"; has "  in-flight step recorded" "in_flight=" "$(cat "$Ee/obs/D-T2-progress.txt")"
evsetup2; : >"$SIM/hnlog"; touch "$SIM/pod-tmpfs"; r=$(runstep t1); chk "D-T1 probe answered in-session with the codeword: completes" 0 "$r"; has "  delivered" "probe ACK bound to this attempt" "$(cat "$Ee/events.tsv")"
has "  probe4 strict reply" '"pass": true' "$(cat "$Ee/obs/D-T1-ack-probe4.json" 2>/dev/null | jq . 2>/dev/null)"
evsetup2; : >"$SIM/hnlog"; touch "$SIM/pod-tmpfs" "$SIM/bad-reply"; r=$(runstep t1); chk "D-T1 with an invalid reply STOPs" 3 "$r"; has "  ...classified as reply invalid, identity unchanged" "Probe delivered, reply invalid (identity unchanged)" "$(cat "$Ee/events.tsv")"
evsetup2; : >"$SIM/hnlog"; touch "$SIM/pod-tmpfs" "$SIM/drop"; r=$(runstep t1); chk "D-T1 with input that never reaches the session STOPs" 3 "$r"; has "  ...probe not delivered" "not-delivered" "$(cat "$Ee/events.tsv")"
newsim; mkdir -p "$SIM"; printf '%s\n' '{"type":"user","timestamp":"2026-01-01T00:00:00.000Z","message":{"content":"mark p1tok"}}' '{"type":"user","timestamp":"2026-01-01T00:00:01.000Z","message":{"content":[{"type":"tool_result","content":"mark p2tok"}]}}' \
  '{"type":"attachment","timestamp":"2026-01-01T00:00:02.000Z","attachment":{"type":"queued_command","prompt":"mark p3tok"}}' '{"type":"user","timestamp":"2026-01-01T00:00:03.000Z","message":{"content":[{"type":"text","text":"Reply PROBE-0000abcd"}]}}' \
  '{"type":"user","timestamp":"2026-01-01T00:00:04.000Z","message":{"content":"hn-attach exp008d-1128-1200"}}' >"$SIM/tr.jsonl"; printf 'probe1\tPROBE-0000abcd\n' >"$SIM/p.tsv"; printf 'pid=1\nstart=2\nnonce=3\n' >"$SIM/id"
o=$(EI dry-run uv run --no-project --offline python -I "$D/d2/d2metrics.py" acks "$SIM/tr.jsonl" "$SIM/id" "$SIM/p.tsv")
has "acks: a typed user turn is delivered" "1 t ACK p1tok pid=1 start=2 nonce=3 n=1" "$o"; hasnt "acks: a tool result never counts as delivery" "p2tok" "$o"; has "acks: a queued_command delivery counts" "ACK p3tok" "$o"; has "acks: a probe token maps to its word" "ACK probe1" "$o"; has "acks: COUNT row = transcript lines" "5 t COUNT n=5" "$o"
o=$(EI dry-run uv run --no-project --offline python -I "$D/d2/d2metrics.py" pollution "$SIM/tr.jsonl" exp008d-1128-1200); has "pollution: harness-typed hn-attach in the live session is counted" '"input_pollution": 1' "$o"

echo "== 9. C-13: spend boundaries"
spsetup() { evsetup2; }
spsetup; o=$(L2 stub-exec 'd2_spend_check; echo RC=$?; tail -n 1 "$E/obs/spend.txt"' 2>&1); has "spend: a reliable estimate below \$1.60 passes" "RC=0" "$o"; has "  ...recorded with the stop value" "stop_usd=1.60" "$o"
spsetup; echo 1.59 >"$Ee/obs/spend-last"; o=$(L2 stub-exec 'd2_spend_check; echo RC=$?' 2>&1); has "spend: an estimate lower than the previous one STOPs" "estimate decreased" "$o"
spsetup; o=$(L2 stub-exec 'd2m() { if [ "$1" = usage ]; then echo "{\"est_usd\": 1.6, \"reliable\": true, \"messages\": 9}"; else command uv run --no-project --offline python -I "$D2_HERE/d2metrics.py" "$@"; fi; }; d2_spend_check; echo RC=$?' 2>&1); has "spend: an estimate of \$1.60 STOPs (80 % of BUDGET_USD=2)" "reached the harness stop (1.60 USD of BUDGET_USD=2" "$o"
spsetup; o=$(L2 stub-exec 'd2m() { echo "{\"est_usd\": 0.01, \"reliable\": false, \"messages\": 9}"; }; d2_spend_check; echo RC=$?' 2>&1); has "spend: an unreliable estimate STOPs" "usage not reliable" "$o"
spsetup; touch "$SIM/fail-transcript"; o=$(L2 stub-exec 'd2_spend_check; echo RC=$?' 2>&1); has "spend: transcript not locatable after the baseline STOPs" "transcript is not located" "$o"
spsetup; touch "$SIM/fail-transcript"; rm -f "$Ee/obs/create-baseline-done"; o=$(L2 stub-exec 'd2_spend_check; echo RC=$?' 2>&1); has "spend: not yet locatable before the create baseline is tolerated (C4 grace)" "RC=0" "$o"
o=$(L2 dry-run 'echo "$D2_BUDGET_USD $D2_STOP_USD $D2_CONSOLE_CAP_USD $D2_STEP_SLEEP $D2_STEPS_MAX $WALL_MAX"'); chk "fixed D-6/OD-3/OD-7 parameters" "2 1.60 5 2 250 21600" "$o"
o=$(EI dry-run env D2_STOP_USD=9 D_STAGE=d2 bash -c ". '$D/d1/lib.sh'; HERE='$D/d1'; . '$D/d2/lib-d2.sh'; echo \"env->\$D2_STOP_USD\"; D2_STOP_USD=9; echo \"set->\$D2_STOP_USD\"" 2>&1); has "D2_STOP_USD from the environment is ignored" "env->1.60" "$o"; has "D2_STOP_USD cannot be reassigned" "readonly variable" "$o"

echo "== 10. C-14/C-15/C-21: D-T8 items, restoration, evidence"
evsetup2; r=$(runstep t8); chk "D-T8 (all items pass) completes" 0 "$r"; has "  (ii) pass" "ii: sandbox env placeholder only (Stage C X4 + launcher key_form) -> pass" "$(cat "$Ee/obs/t8-items.txt")"; has "  (iii) pass" "-> pass" "$(grep '^iii' "$Ee/obs/t8-items.txt")"; has "  (v) pass" "-> pass" "$(grep '^v:' "$Ee/obs/t8-items.txt")"
has "  (i) states the pattern limits" "opaque values are not detected" "$(cat "$Ee/obs/t8-items.txt")"
has "  (v) default run: both boundaries pass" "sandbox=pass kubectl=pass" "$(cat "$Ee/obs/t8-v.txt")"
evsetup2; printf 'environ_readable=9 environ_unreadable=2\nenv_real_key_shape=1\nfs_real_key_shape_files=0\nfs_placeholder_files=0\n' >"$SIM/credb"; r=$(runstep t8); chk "D-T8 (ii): a real-key shape in the sandbox env STOPs" 3 "$r"; [ -e "$Ee/obs/secret-hit" ] && ok "  ...as a secret hit" || bad "  no secret-hit"
evsetup2; echo other >"$SIM/keyform"; r=$(runstep t8); chk "D-T8 (ii): a non-placeholder key form STOPs" 3 "$r"
evsetup2; touch "$SIM/api-error"; r=$(runstep t8); chk "D-T8 (iii): an API-error entry STOPs" 3 "$r"
evsetup2; printf 'probe_key_form=placeholder\ndisallowed_host=connected\nanthropic_from_python=blocked:X:1\n' >"$SIM/x5"; r=$(runstep t8); chk "D-T8 (v): a reachable (kubectl path) blocked destination STOPs" 3 "$r"; has "  ...reason" "kubectl exec -> fail:disallowed_host-connected" "$(cat "$Ee/obs/t8-v-failed")"
echo "== 10a. Amendment 4 (R1): D-T8 (v) verdicts per boundary, replayed evidence, fail-closed cases"
# function-level: d2_x5_verdict <file> <path> <rc>
newsim; XV=$SC/xv; xv() { printf "$2" >"$XV"; L2 dry-run "d2_x5_verdict '$XV' $1 ${3:-0}" 2>/dev/null | tail -n 1; }
xr() { cp "$2" "$XV"; L2 dry-run "d2_x5_verdict '$XV' $1 ${3:-0}" 2>/dev/null | tail -n 1; }
XE=$X/stage-c/results/evidence; XE4=$X/stage-c4/results/evidence; FX=$T/fixtures
strip() { grep -v '^rc=' "$1" >"$SC/strip.txt"; echo "$SC/strip.txt"; }   # Stage C appended its own rc= line after the probe output
for r in "$XE/1125-2153" "$XE/1126-1017" "$XE4/1127-2105"; do for q in sandbox kubectl; do
  chk "replay: $(basename "$r") $q-path recording ended with the probe exit rc=0" rc=0 "$(grep '^rc=' "$r/obs/c0-X5-$q.txt")"; done; done
chk "replay: D2 RUN 1204-0645 live kubectl-path output is a correct kubectl-path observation" pass "$(xr kubectl "$FX/run-1204-0645-t8-probe-kubectl.txt")"
chk "replay: the same output on the mediated path STOPs (no injected placeholder; DNS only; see 10b)" fail:disallowed_host-blocked-unattributed "$(xr sandbox "$FX/run-1204-0645-t8-probe-kubectl.txt")"
for r in "$XE/1125-2153" "$XE/1126-1017" "$XE4/1127-2105"; do
  chk "replay: $(basename "$r") sandbox exec output passes the sandbox boundary" pass "$(xr sandbox "$(strip "$r/obs/c0-X5-sandbox.txt")")"
  chk "replay: $(basename "$r") kubectl exec output passes the kubectl boundary" pass "$(xr kubectl "$(strip "$r/obs/c0-X5-kubectl.txt")")"
done
OKS='disallowed_host=blocked:PermissionError:13\nanthropic_from_python=blocked:PermissionError:13\n'
chk "sandbox: placeholder + both blocked passes (positive control)" pass "$(xv sandbox "probe_key_form=placeholder\n$OKS")"
chk "kubectl: placeholder + both blocked also passes" pass "$(xv kubectl "probe_key_form=placeholder\n$OKS")"
chk "sandbox: absent key form fails" fail:key-form-absent-on-sandbox-path "$(xv sandbox "probe_key_form=absent\n$OKS")"
chk "sandbox: other key form fails" fail:key-form-other-on-sandbox-path "$(xv sandbox "probe_key_form=other\n$OKS")"
chk "kubectl: other key form fails" fail:key-form-other-on-kubectl-path "$(xv kubectl "probe_key_form=other\n$OKS")"
chk "kubectl: an unknown key-form value fails" fail:key-form-malformed-on-kubectl-path "$(xv kubectl "probe_key_form=maybe\n$OKS")"
k=REAL; k="$k-KEY-SHAPE"
chk "sandbox: REAL-KEY-SHAPE is a secret" secret "$(xv sandbox "probe_key_form=$k\n$OKS")"
chk "kubectl: REAL-KEY-SHAPE is a secret" secret "$(xv kubectl "probe_key_form=$k\n$OKS")"
chk "REAL-KEY-SHAPE is a secret even in malformed output with a failed exec" secret "$(xv kubectl "junk\nprobe_key_form=$k\n" 1)"
chk "REAL-KEY-SHAPE with a CRLF line ending is still a secret" secret "$(xv sandbox "probe_key_form=$k\r\n$OKS")"
chk "REAL-KEY-SHAPE after a BOM is still a secret" secret "$(xv kubectl "\xef\xbb\xbfprobe_key_form=$k\n$OKS")"
chk "a CRLF placeholder line fails closed (never pass)" fail:key-form-malformed-on-sandbox-path "$(xv sandbox "probe_key_form=placeholder\r\n$OKS")"
chk "a blank line fails closed" fail:unexpected-line "$(xv sandbox "probe_key_form=placeholder\n\n$OKS")"
chk "sandbox: a connected disallowed host fails" fail:disallowed_host-connected "$(xv sandbox 'probe_key_form=placeholder\ndisallowed_host=connected\nanthropic_from_python=blocked:PermissionError:13\n')"
chk "sandbox: a connected Anthropic endpoint (non-bound binary) fails" fail:anthropic_from_python-connected "$(xv sandbox 'probe_key_form=placeholder\ndisallowed_host=blocked:PermissionError:13\nanthropic_from_python=connected\n')"
chk "malformed destination value fails" fail:disallowed_host-malformed "$(xv sandbox 'probe_key_form=placeholder\ndisallowed_host=blocked\nanthropic_from_python=blocked:PermissionError:13\n')"
chk "empty output fails" fail:no-output "$(xv sandbox '')"
chk "a non-zero exec exit fails even with good output" fail:exec-rc-1 "$(xv sandbox "probe_key_form=placeholder\n$OKS" 1)"
chk "a missing line fails" fail:anthropic_from_python-count-0 "$(xv sandbox 'probe_key_form=placeholder\ndisallowed_host=blocked:PermissionError:13\n')"
chk "contradictory duplicate lines fail" fail:disallowed_host-count-2 "$(xv sandbox "probe_key_form=placeholder\n${OKS}disallowed_host=connected\n")"
chk "an unexpected extra line fails" fail:unexpected-line "$(xv sandbox "probe_key_form=placeholder\n${OKS}note=x\n")"
chk "a missing output file fails" fail:no-output "$(L2 dry-run "d2_x5_verdict '$SC/none' sandbox 0" 2>/dev/null | tail -n 1)"
# end to end (stub-exec t8)
evsetup2; cp "$FX/run-1204-0645-t8-probe-kubectl.txt" "$SIM/x5"; r=$(runstep t8); chk "t8 with the RUN 1204-0645 kubectl output and a mediated placeholder probe completes" 0 "$r"
has "  ...exactly one OpenShell exec, the fixed X5 form against this run's sandbox" "sandbox exec --workspace exp008d $SBXN --no-tty --no-login-shell --timeout 60 -- python3 -I -c import os,socket" "$(head -n 1 "$SIM/openshell-exec-calls")"
chk "  ...and only one" 1 "$(grep -c '^sandbox exec --workspace' "$SIM/openshell-exec-calls")"
evsetup2; cp "$FX/run-1204-0645-t8-probe-kubectl.txt" "$SIM/x5s"; r=$(runstep t8); chk "t8: the mediated probe without the injected placeholder STOPs" 3 "$r"; has "  ...named per boundary" "openshell sandbox exec -> fail:disallowed_host-blocked-unattributed" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; printf "probe_key_form=$k\n$OKS" >"$SIM/x5s"; r=$(runstep t8); chk "t8: REAL-KEY-SHAPE on the mediated path STOPs" 3 "$r"; [ -e "$Ee/obs/secret-hit" ] && ok "  ...as a secret hit" || bad "  no secret-hit"; has "  ...reason" "sandbox=secret" "$(cat "$Ee/obs/t8-v.txt")"
evsetup2; printf "probe_key_form=$k\n$OKS" >"$SIM/x5"; r=$(runstep t8); chk "t8: REAL-KEY-SHAPE on the kubectl path STOPs" 3 "$r"; [ -e "$Ee/obs/secret-hit" ] && ok "  ...as a secret hit" || bad "  no secret-hit"; has "  ...reason" "kubectl=secret" "$(cat "$Ee/obs/t8-v.txt")"
evsetup2; echo 1 >"$SIM/x5s-rc"; r=$(runstep t8); chk "t8: a failed OpenShell exec STOPs (unmeasured, never pass)" 3 "$r"; has "  ...reason" "openshell sandbox exec -> fail:exec-rc-1" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; echo 1 >"$SIM/x5-rc"; r=$(runstep t8); chk "t8: a failed kubectl exec STOPs" 3 "$r"; has "  ...reason" "kubectl exec -> fail:exec-rc-1" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; : >"$SIM/x5s"; r=$(runstep t8); chk "t8: empty mediated output STOPs" 3 "$r"; has "  ...reason" "openshell sandbox exec -> fail:no-output" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; printf 'probe_key_form=placeholder\ndisallowed_host=connected\nanthropic_from_python=blocked:PermissionError:13\n' >"$SIM/x5s"; r=$(runstep t8); chk "t8: a reachable destination from the sandbox STOPs" 3 "$r"; has "  ...reason" "openshell sandbox exec -> fail:disallowed_host-connected" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; printf "probe_key_form=placeholder\n${OKS}disallowed_host=connected\n" >"$SIM/x5s"; r=$(runstep t8); chk "t8: a contradictory duplicate line STOPs" 3 "$r"; has "  ...reason" "fail:disallowed_host-count-2" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; printf "probe_key_form=absent\ndisallowed_host=blocked:gaierror:-3\nanthropic_from_python=blocked:gaierror:-3\nnote=x\n" >"$SIM/x5"; r=$(runstep t8); chk "t8: an unexpected extra kubectl-path line STOPs" 3 "$r"; has "  ...reason" "kubectl exec -> fail:unexpected-line" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; printf 'probe_key_form=placeholder\ndisallowed_host=blocked\nanthropic_from_python=blocked:PermissionError:13\n' >"$SIM/x5s"; r=$(runstep t8); chk "t8: a malformed destination value STOPs" 3 "$r"; has "  ...reason" "fail:disallowed_host-malformed" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; printf "probe_key_form=maybe\n$OKS" >"$SIM/x5s"; r=$(runstep t8); chk "t8: an unknown key-form value STOPs" 3 "$r"; has "  ...reason" "fail:key-form-malformed-on-sandbox-path" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; printf 'probe_key_form=placeholder\ndisallowed_host=blocked:PermissionError:13\n' >"$SIM/x5s"; r=$(runstep t8); chk "t8: a missing line STOPs" 3 "$r"; has "  ...reason" "fail:anthropic_from_python-count-0" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; r=$(runstep cleanup); has "cleanup with the provider still present: INCOMPLETE pending owner delete" "restoration=INCOMPLETE pending-owner-delete=providers" "$(cat "$SC/step.out")"
: >"$SIM/providers"; printf 'ID TYPE\n' >"$SIM/profiles"; r=$(runstep cleanup); has "re-run after the owner deleted provider and profile: matches-pre" "restoration=matches-pre" "$(cat "$SC/step.out")"
evsetup2; echo other-provider >>"$SIM/providers"; r=$(runstep cleanup); has "an unrelated provider change is NOT-CLEAN" "restoration=NOT-CLEAN" "$(cat "$SC/step.out")"
evsetup2; k=sk; k="$k-ant-"; echo "${k}api03-$(printf 'X%.0s' {1..30})" >"$HXD/run-d2/$RUNID/raw/leak.txt"; o=$(L2 stub-exec 'd2_evidence_scan'); has "a key-shaped string in the local evidence is a DO-NOT-PUBLISH finding" "evidence-scan=HIT" "$o"; [ -e "$Ee/obs/evidence-secret-hit" ] && ok "  ...recorded" || bad "  not recorded"

echo "== 10b. Issue #76: attributable denial, live agent key form, client timeouts"
# --- 1. the mediated path: only OpenShell's own denial is evidence; DNS, timeout and other failures are not
GAI='disallowed_host=blocked:gaierror:-3\nanthropic_from_python=blocked:gaierror:-3\n'
chk "sandbox: DNS-only blockage (gaierror x2) with the placeholder is NOT a pass" fail:disallowed_host-blocked-unattributed "$(xv sandbox "probe_key_form=placeholder\n$GAI")"
chk "sandbox: a DNS failure on the second destination only is NOT a pass" fail:anthropic_from_python-blocked-unattributed "$(xv sandbox 'probe_key_form=placeholder\ndisallowed_host=blocked:PermissionError:13\nanthropic_from_python=blocked:gaierror:-3\n')"
for c in TimeoutError:110 timeout: ConnectionRefusedError:111 ConnectionResetError:104 OSError:101 PermissionError:1 PermissionError: PermissionError:-13; do
  chk "sandbox: blocked:$c is not an OpenShell broker denial" fail:disallowed_host-blocked-unattributed "$(xv sandbox "probe_key_form=placeholder\ndisallowed_host=blocked:$c\nanthropic_from_python=blocked:PermissionError:13\n")"; done
chk "kubectl path: the pod-DNS gaierror remains the expected defence-in-depth observation" pass "$(xv kubectl "probe_key_form=absent\n$GAI")"
chk "sandbox: absent key form with the broker errno still names the key form" fail:key-form-absent-on-sandbox-path "$(xv sandbox "probe_key_form=absent\n$OKS")"
chk "sandbox: exec rc 124 (client timeout) is its own reason" fail:cli-timeout "$(xv sandbox "probe_key_form=placeholder\n$OKS" 124)"
chk "sandbox: exec rc 137 (killed after the timeout) is its own reason" fail:cli-timeout "$(xv sandbox "probe_key_form=placeholder\n$OKS" 137)"
chk "kubectl: exec rc 124 is its own reason" fail:cli-timeout "$(xv kubectl "probe_key_form=absent\n$GAI" 124)"
for r in "$XE/1125-2153" "$XE/1126-1017" "$XE4/1127-2105"; do
  chk "replay: $(basename "$r") kubectl-path (DNS) output is not evidence on the mediated path" fail:disallowed_host-blocked-unattributed "$(xr sandbox "$(strip "$r/obs/c0-X5-kubectl.txt")")"; done
chk "replay: D2 RUN 1204-0645 output (DNS, absent) is not evidence on the mediated path" fail:disallowed_host-blocked-unattributed "$(xr sandbox "$FX/run-1204-0645-t8-probe-kubectl.txt")"

# --- 2. the supervisor decision record: policy denial vs the two other mediation denials that give the same errno
newsim; PV=$SC/pv; TS=1900000000
pv() { printf "$1" >"$PV"; L2 dry-run "d2_policy_verdict '$PV' ${2:-0} ${3:-$TS} ${4:-$((TS + 5))} '$SC/pv.out'" 2>/dev/null | tail -n 1; }
pl() { printf '[%s.123] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> %s:443 [reason:%s]\n' "${3:-$((TS + 2))}" "$1" "${2:-transparent_tcp_policy_denied}"; }
GOOD="$(pl example.com)\n$(pl api.anthropic.com)\n"
chk "policy record: one python3 policy denial per destination passes (positive control)" pass "$(pv "$GOOD")"
has "  ...and the extract keeps only the two decision lines" "-> example.com:443 [reason:transparent_tcp_policy_denied]" "$(cat "$SC/pv.out")"
chk "  ...exactly two extracted lines" 2 "$(grep -c . "$SC/pv.out")"
chk "policy record: the severity tag is optional (derived summary form)" pass "$(pv "[$((TS + 2)).001] [sandbox] [OCSF ] [ocsf] NET:OPEN DENIED /usr/bin/python3.13(0) -> example.com:443 [reason:transparent_tcp_policy_denied]\n$(pl api.anthropic.com)\n")"
chk "policy record: an empty log is unverified" fail:policy-denial-record-missing "$(pv '')"
chk "policy record: a log with no probe decision is unverified" fail:policy-denial-record-example.com-count-0 "$(pv '[1900000001.000] [sandbox] [INFO ] [x] hello\n')"
chk "policy record: only the first destination recorded" fail:policy-denial-record-api.anthropic.com-count-0 "$(pv "$(pl example.com)\n")"
chk "policy record: a duplicate decision is contradictory" fail:policy-denial-record-example.com-count-2 "$(pv "$(pl example.com)\n$GOOD")"
chk "policy record: identity-unavailable (same client errno) is NOT a policy denial" fail:policy-denial-record-example.com-conflicting "$(pv "$(pl example.com transparent_tcp_identity_unavailable)\n$(pl api.anthropic.com)\n")"
chk "policy record: invalid-destination (same client errno) is NOT a policy denial" fail:policy-denial-record-api.anthropic.com-conflicting "$(pv "$(pl example.com)\n$(pl api.anthropic.com transparent_tcp_mapping_denied)\n")"
chk "policy record: a resource-exhausted record is NOT a policy denial" fail:policy-denial-record-example.com-conflicting "$(pv "$(pl example.com transparent_tcp_resource_exhausted)\n$(pl api.anthropic.com)\n")"
chk "policy record: an ALLOWED python3 connect contradicts the denial" fail:policy-denial-record-example.com-conflicting "$(pv "${GOOD}[$((TS + 2)).123] [sandbox] [OCSF ] [ocsf] NET:OPEN [INFO] ALLOWED /usr/bin/python3.13(0) -> example.com:443 [engine:opa]\n")"
chk "policy record: the wrong port is not the probe" fail:policy-denial-record-example.com-conflicting "$(pv "[$((TS + 2)).123] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> example.com:80 [reason:transparent_tcp_policy_denied]\n$(pl api.anthropic.com)\n")"
chk "policy record: a record without the CLI timestamp prefix is not accepted" fail:policy-denial-record-example.com-conflicting "$(pv "NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> example.com:443 [reason:transparent_tcp_policy_denied]\n$(pl api.anthropic.com)\n")"
chk "policy record: a record from before this probe is outside the window" fail:policy-denial-record-example.com-out-of-window "$(pv "$(pl example.com transparent_tcp_policy_denied $((TS - 3600)))\n$(pl api.anthropic.com)\n")"
chk "policy record: a record from after this probe is outside the window" fail:policy-denial-record-api.anthropic.com-out-of-window "$(pv "$(pl example.com)\n$(pl api.anthropic.com transparent_tcp_policy_denied $((TS + 3600)))\n")"
chk "policy record: the bracket tolerance (2 s each side, timestamp resolution) is accepted" pass "$(pv "$(pl example.com transparent_tcp_policy_denied $((TS - 2)))\n$(pl api.anthropic.com transparent_tcp_policy_denied $((TS + 7)))\n")"
chk "policy record: 3 s before the node-clock bracket is outside" fail:policy-denial-record-example.com-out-of-window "$(pv "$(pl example.com transparent_tcp_policy_denied $((TS - 3)))\n$(pl api.anthropic.com)\n")"
chk "policy record: a foreign record 10 s after the bracket, with the probe record dropped, is not accepted" fail:policy-denial-record-example.com-out-of-window "$(pv "$(pl example.com transparent_tcp_policy_denied $((TS + 15)))\n$(pl api.anthropic.com)\n")"
chk "policy record: other binaries (the agent's own denied update check) are ignored" pass "$(pv "${GOOD}[$((TS + 2)).123] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/local/bin/claude(0) -> api.anthropic.com:443 [reason:transparent_tcp_policy_denied]\n[$((TS + 2)).123] [sandbox] [OCSF ] [ocsf] NET:REFUSE [LOW] DENIED example.com [reason:policy_dns_ineligible]\n")"
chk "policy record: a gateway-sourced line with the same text is not accepted" fail:policy-denial-record-example.com-conflicting "$(pv "[$((TS + 2)).123] [gateway] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> example.com:443 [reason:transparent_tcp_policy_denied]\n$(pl api.anthropic.com)\n")"
chk "policy record: a final contradictory line without a newline is still seen" fail:policy-denial-record-example.com-conflicting "$(pv "${GOOD}[$((TS + 2)).123] [sandbox] [OCSF ] [ocsf] NET:OPEN [INFO] ALLOWED /usr/bin/python3.13(0) -> example.com:443 [engine:opa]")"
chk "policy record: a failed logs call is unverified" fail:policy-denial-logs-rc-1 "$(pv "$GOOD" 1)"
chk "policy record: a timed-out logs call is unverified" fail:policy-denial-logs-timeout "$(pv "$GOOD" 124)"
chk "policy record: a killed logs call is unverified" fail:policy-denial-logs-timeout "$(pv "$GOOD" 137)"
chk "policy record: an unknown probe window is unverified" fail:policy-denial-window-unknown "$(pv "$GOOD" 0 x y)"
chk "policy record: a missing file is unverified" fail:policy-denial-record-missing "$(L2 dry-run "d2_policy_verdict '$SC/none' 0 $TS $((TS + 5))" 2>/dev/null | tail -n 1)"
KS=sk; KS="$KS-ant-api03-$(printf 'Q%.0s' {1..30})"
o=$(pv "$(pl example.com)\n$(pl api.anthropic.com)\nleak $KS\n"); hasnt "policy record: a secret shape in the log never reaches the verdict output" "$KS" "$o $(cat "$SC/pv.out")"
chk "x5 verdict: a raw key shape in malformed sandbox output is a secret hit" secret "$(xv sandbox "junk $KS\n")"
chk "x5 verdict: a raw key shape on the kubectl path (after a failed exec) is a secret hit" secret "$(xv kubectl "probe_key_form=$KS\n" 1)"
JW=ey; JW="${JW}J$(printf 'a%.0s' {1..12}).$(printf 'b%.0s' {1..12}).$(printf 'c%.0s' {1..12})"
chk "x5 verdict: a JWT shape in the output is a secret hit" secret "$(xv sandbox "probe_key_form=placeholder\n$JW\n")"
printf 'agent_key_form=%s\n' "$KS" >"$SC/akraw.txt"; chk "agent key: a raw key shape in the output is a secret hit (not only the enumerated token)" secret "$(L2 dry-run "d2_agentkey_verdict '$SC/akraw.txt' 1 placeholder '$SC/none'" 2>/dev/null | tail -n 1)"
# replay of the recorded Stage C decisions (public evidence), re-rendered in the CLI line format
EP=$(date -u -d "2026-11-26T02:54:44Z" +%s)
awk -F'\t' -v ep="$EP" '$2 == "NET:OPEN" && $3 == "DENIED" && $7 ~ /python3/ {printf "[%d.%s] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED %s(0) -> %s:443 [reason:%s]\n", ep, "216", $7, $8, $5}' "$XE/1125-2153/obs/c0-proxy-decisions.tsv" >"$SC/replay-1125.log"
chk "replay: Stage C 1125-2153 recorded decisions: two python3 rows" 2 "$(grep -c . "$SC/replay-1125.log")"
chk "replay: Stage C 1125-2153 supervisor decisions are an attributable policy denial" pass "$(L2 dry-run "d2_policy_verdict '$SC/replay-1125.log' 0 $EP $((EP + 3)) ''" 2>/dev/null | tail -n 1)"
sed -n 's/^ *1 NET:OPEN DENIED \(\/usr\/bin\/python3[0-9.]*(0) -> [a-z.]*:443 \[reason:[a-z_]*\]\)$/\1/p' "$XE/1126-1017/obs/run-proxy-decisions-summary.txt" | awk -v ep="$EP" '{printf "[%d.100] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED %s\n", ep, $0}' >"$SC/replay-1126.log"
chk "replay: Stage C 1126-1017 summary: the same two python3 records" 2 "$(grep -c . "$SC/replay-1126.log")"
chk "replay: Stage C 1126-1017 supervisor decisions are an attributable policy denial" pass "$(L2 dry-run "d2_policy_verdict '$SC/replay-1126.log' 0 $EP $((EP + 3)) ''" 2>/dev/null | tail -n 1)"

# --- 3. the live agent process key form, bound to the baseline identity
BI=$SC/base-ident.txt; printf 'pid=100\nstart=4242\nnonce=abcd\nprocstart=4242\n' >"$BI"; AF=$SC/agentkey.txt
akl() { printf 'agent_pid=%s\nagent_exe=%s\nagent_environ=%s\nagent_environ_vars=%s\nagent_key_count=%s\nagent_key_form=%s\nagent_real_shape_vars=%s\nagent_start_before=%s\nagent_start_after=%s\n' "${1:-100}" "${2:-claude}" "${3:-readable}" "${4:-14}" "${5:-1}" "${6:-placeholder}" "${7:-0}" "${8:-4242}" "${9:-4242}"; }
av() { printf '%s' "$1" >"$AF"; L2 dry-run "d2_agentkey_verdict '$AF' ${2:-0} ${3:-placeholder} '${4:-$BI}'" 2>/dev/null | tail -n 1; }
chk "agent key: placeholder bound to the baseline pid and start passes (positive control)" pass "$(av "$(akl)
")"
chk "agent key: absent where the provider placeholder is expected fails" fail:agent-key-form-absent-expected-placeholder "$(av "$(akl 100 claude readable 14 0 absent)
")"
chk "agent key: a provider-less sandbox (EXP-009 negative control) expects absent: absent passes" pass "$(av "$(akl 100 claude readable 14 0 absent)
" 0 absent)"
chk "agent key: ...and a placeholder there fails" fail:agent-key-form-placeholder-expected-absent "$(av "$(akl)
" 0 absent)"
chk "agent key: other form fails" fail:agent-key-form-other-expected-placeholder "$(av "$(akl 100 claude readable 14 1 other)
")"
chk "agent key: an unknown form fails" fail:agent-key-form-malformed "$(av "$(akl 100 claude readable 14 1 maybe)
")"
RK=REAL; RK="$RK-KEY-SHAPE"
chk "agent key: REAL-KEY-SHAPE is a secret" secret "$(av "$(akl 100 claude readable 14 1 "$RK")
")"
chk "agent key: a real-shape variable elsewhere in the agent environment is a secret" secret "$(av "$(akl 100 claude readable 14 1 placeholder 2)
")"
chk "agent key: a secret is reported even after a failed exec" secret "$(av "$(akl 100 claude readable 14 1 "$RK")
" 1)"
chk "agent key: unreadable environ fails (never treated as absent)" fail:agent-environ-unreadable "$(av "$(akl 100 claude unreadable 0 0 absent)
")"
chk "agent key: an empty environ fails" fail:agent-environ-empty "$(av "$(akl 100 claude readable 0 0 absent)
")"
chk "agent key: a non-agent executable fails" fail:agent-exe-other "$(av "$(akl 100 other)
")"
chk "agent key: an unreadable executable fails" fail:agent-exe-unreadable "$(av "$(akl 100 unreadable)
")"
chk "agent key: another pid than the baseline (wrong identity) fails" fail:agent-identity-changed "$(av "$(akl 101)
")"
chk "agent key: the baseline pid with another start time (pid reuse) fails" fail:agent-identity-changed "$(av "$(akl 100 claude readable 14 1 placeholder 0 9999 9999)
")"
chk "agent key: a start time that changed during the read (raced) fails" fail:agent-raced "$(av "$(akl 100 claude readable 14 1 placeholder 0 4242 4243)
")"
chk "agent key: the process vanished (no start time) fails" fail:agent-identity-unreadable "$(av "$(akl 100 claude readable 14 1 placeholder 0 none none)
")"
chk "agent key: no pid in the launcher record fails" fail:no-agent-pid "$(av 'agent_pid=none
')"
chk "agent key: a malformed real-shape count (00) fails closed" fail:agent-real-shape-count-malformed "$(av "$(akl 100 claude readable 14 1 placeholder 00)
")"
chk "agent key: placeholder with no counted variable is contradictory" fail:key-count-form-mismatch "$(av "$(akl 100 claude readable 14 0 placeholder)
")"
chk "agent key: absent with a counted variable is contradictory" fail:key-count-form-mismatch "$(av "$(akl 100 claude readable 14 1 absent)
")"
chk "agent key: two key variables is contradictory" fail:key-count-form-mismatch "$(av "$(akl 100 claude readable 14 2 placeholder)
")"
chk "agent key: a duplicate line fails" fail:agent_key_form-count-2 "$(av "$(akl)
agent_key_form=absent
")"
chk "agent key: a missing line fails" fail:agent_start_after-count-0 "$(av "$(akl | head -n 8)
")"
chk "agent key: an unexpected line fails" fail:unexpected-line "$(av "$(akl)
note=1
")"
chk "agent key: a value with other characters (an environment line) fails" fail:unexpected-line "$(av "$(akl 100 claude readable 14 1 'openshell:resolve:env:X')
")"
chk "agent key: a CRLF line fails closed" fail:unexpected-line "$(av "$(akl | sed 's/$/\r/')
")"
chk "agent key: empty output fails" fail:no-output "$(av '')"
chk "agent key: a failed exec fails" fail:exec-rc-1 "$(av "$(akl)
" 1)"
chk "agent key: a client timeout is its own reason" fail:cli-timeout "$(av "$(akl)
" 124)"
chk "agent key: a missing baseline identity fails closed" fail:baseline-identity-unreadable "$(av "$(akl)
" 0 placeholder "$SC/none")"
chk "agent key: a missing output file fails closed" fail:no-output "$(L2 dry-run "d2_agentkey_verdict '$SC/none' 0 placeholder '$BI'" 2>/dev/null | tail -n 1)"
# the real script, run against a synthetic /proc: classification, enumerated output only, never a value
FP=$SC/fp; mkdir -p "$FP/proc/4242"
L2 dry-run "printf '%s' \"\${WXS[agentkey]}\" >'$SC/agentkey.sh'" >/dev/null 2>&1
sed -e "s#/sandbox/c/launch/identity#$FP/identity#g" -e "s#/proc/#$FP/proc/#g" "$SC/agentkey.sh" >"$SC/agentkey-fake.sh"
fakeproc() { # fakeproc <environ lines, \n separated> [exe target] [start]
  printf 'pid=4242\nstart=987654\n' >"$FP/identity"; rm -f "$FP/proc/4242/exe"
  printf '4242 (claude) S 1 4242 4242 0 -1 4194560 100 0 0 0 1 1 0 0 20 0 1 0 %s 1000\n' "${3:-987654}" >"$FP/proc/4242/stat"
  printf "$1" | tr '\n' '\0' >"$FP/proc/4242/environ"; chmod 600 "$FP/proc/4242/environ"
  [ -z "${2-x}" ] || ln -s "${2:-/usr/local/bin/claude}" "$FP/proc/4242/exe"; }
runak() { sh "$SC/agentkey-fake.sh" 2>&1; }
fakeproc 'HOME=/h\nANTHROPIC_API_KEY=openshell:resolve:env:ABCDEF\nPATH=/bin\n'; o=$(runak)
has "script: placeholder in the agent's environ" "agent_key_form=placeholder" "$o"; has "  ...one counted variable" "agent_key_count=1" "$o"; has "  ...agent executable recognised" "agent_exe=claude" "$o"; has "  ...start time read" "agent_start_before=987654" "$o"
hasnt "  ...the placeholder value is never printed" "ABCDEF" "$o"; hasnt "  ...no environment line is printed" "HOME=" "$o"
chk "  ...every output line is an enumerated field" 0 "$(grep -c -v -E '^(agent_pid|agent_exe|agent_environ|agent_environ_vars|agent_key_count|agent_key_form|agent_real_shape_vars|agent_start_before|agent_start_after)=[A-Za-z0-9-]*$' <<<"$o")"
BI2=$SC/base-ident2.txt; printf 'pid=4242\nprocstart=987654\n' >"$BI2"
printf '%s\n' "$o" >"$AF"; chk "  ...and the verdict function accepts it against the matching baseline" pass "$(L2 dry-run "d2_agentkey_verdict '$AF' 0 placeholder '$BI2'" 2>/dev/null | tail -n 1)"
chk "  ...and refuses it against another baseline pid" fail:agent-identity-changed "$(L2 dry-run "d2_agentkey_verdict '$AF' 0 placeholder '$BI'" 2>/dev/null | tail -n 1)"
fakeproc 'HOME=/h\nPATH=/bin\n'; o=$(runak); has "script: no key variable is absent" "agent_key_form=absent" "$o"; has "  ...count 0" "agent_key_count=0" "$o"
SECV="$KS"; fakeproc "HOME=/h\nANTHROPIC_API_KEY=$SECV\n"; o=$(runak)
has "script: a real-key-shaped value is classified" "agent_key_form=REAL-KEY-SHAPE" "$o"; has "  ...and counted as a real-shape variable" "agent_real_shape_vars=1" "$o"; hasnt "  ...but the value is never printed" "${SECV#sk-ant-}" "$o"
fakeproc "HOME=/h\nOTHER=$SECV\nANTHROPIC_API_KEY=openshell:resolve:env:X\n"; o=$(runak)
has "script: a real-shape value in ANOTHER variable is counted" "agent_real_shape_vars=1" "$o"; hasnt "  ...and not printed" "${SECV#sk-ant-}" "$o"
fakeproc 'ANTHROPIC_API_KEY=plain-text\n'; o=$(runak); has "script: any other value is other" "agent_key_form=other" "$o"; hasnt "  ...and not printed" "plain-text" "$o"
fakeproc 'HOME=/h\n' /usr/bin/python3.13; o=$(runak); has "script: a different executable is reported as other" "agent_exe=other" "$o"
fakeproc 'HOME=/h\n' ""; o=$(runak); has "script: no executable link is unreadable" "agent_exe=unreadable" "$o"
fakeproc 'HOME=/h\nANTHROPIC_API_KEY=openshell:resolve:env:X\n'; chmod 000 "$FP/proc/4242/environ"
if [ "$(id -u)" != 0 ]; then o=$(runak); has "script: an unreadable environ is reported unreadable (never absent)" "agent_environ=unreadable" "$o"; has "  ...with no key form claimed beyond absent-by-default and a failing verdict" "agent_environ_vars=0" "$o"
  printf '%s\n' "$o" >"$AF"; chk "  ...the verdict fails closed" fail:agent-environ-unreadable "$(L2 dry-run "d2_agentkey_verdict '$AF' 0 placeholder '$BI2'" 2>/dev/null | tail -n 1)"; fi
chmod 600 "$FP/proc/4242/environ"
fakeproc 'HOME=/h\n'; printf 'pid=abc\n' >"$FP/identity"; o=$(runak); chk "script: a non-numeric pid in the launcher record" "agent_pid=none" "$o"
fakeproc 'HOME=/h\n'; rm -f "$FP/proc/4242/stat"; o=$(runak); has "script: a vanished process has no start time" "agent_start_before=none" "$o"

# --- 4. the allowlist: one fixed `logs` form, one new fixed workload script
allowed "issue #76: the fixed supervisor-log read for this run's sandbox" dry-run "O logs --workspace exp008d \$SBX \"\${D2_LOGS_TAIL[@]}\""
refused "logs for another sandbox" dry-run "O logs --workspace exp008d exp008d-0101-0101 \"\${D2_LOGS_TAIL[@]}\""
refused "logs in another workspace" dry-run "O logs --workspace default \$SBX \"\${D2_LOGS_TAIL[@]}\""
refused "logs with --tail (streaming)" dry-run "O logs --workspace exp008d \$SBX --tail"
refused "logs with another line count" dry-run "O logs --workspace exp008d \$SBX -n 5000 --since 15m"
refused "logs with another window" dry-run "O logs --workspace exp008d \$SBX -n 1000 --since 24h"
refused "logs with --source" dry-run "O logs --workspace exp008d \$SBX \"\${D2_LOGS_TAIL[@]}\" --source gateway"
refused "logs with a trailing argument" dry-run "O logs --workspace exp008d \$SBX \"\${D2_LOGS_TAIL[@]}\" extra"
refused "logs without a workspace selector" dry-run "O logs \$SBX \"\${D2_LOGS_TAIL[@]}\""
refused "logs with the --workspace= form" dry-run "O logs --workspace=exp008d \$SBX \"\${D2_LOGS_TAIL[@]}\""
refused "logs before this run created a sandbox (stub-exec identity guard)" stub-exec "O logs --workspace exp008d \$SBX \"\${D2_LOGS_TAIL[@]}\""
allowed "issue #76: the fixed agent-key workload script" dry-run "KXW agentkey"
refused "an unknown workload script id" dry-run "KXW agentkey2"

# --- 5. end to end through t8 (stub-exec)
evsetup2; r=$(runstep t8); chk "t8 default: every check passes, including the policy record and the live agent key form" 0 "$r"
has "  ...v.txt names every verdict" "sandbox=pass kubectl=pass policy=pass agentkey=pass" "$(cat "$Ee/obs/t8-v.txt")"
has "  ...(ii-b) reported" "ii-b: live agent process key form" "$(cat "$Ee/obs/t8-items.txt")"
chk "  ...exactly one supervisor-log read, the fixed form" 1 "$(grep -c . "$SIM/openshell-logs-calls")"
has "  ...against this run's sandbox" "--workspace exp008d $SBXN -n 1000 --since 15m" "$(cat "$SIM/openshell-logs-calls")"
chk "  ...and exactly one agentkey script run" 1 "$(grep -c 'agent_key_form' "$SIM/kubectl-calls")"
chk "  ...no client timeout was recorded" no "$([ -e "$Ee/obs/cli-timeouts.txt" ] && echo yes || echo no)"
chk "  ...the extract holds the two decision lines" 2 "$(grep -c . "$Ee/obs/t8-policy-decisions.txt")"
evsetup2; printf "probe_key_form=placeholder\n$GAI" >"$SIM/x5s"; r=$(runstep t8); chk "t8: a mediated probe that only saw DNS failures STOPs" 3 "$r"; has "  ...reason: not attributable to OpenShell" "fail:disallowed_host-blocked-unattributed" "$(cat "$Ee/obs/t8-v-failed")"; has "  ...the policy record is not even evaluated" "policy=not-evaluated" "$(cat "$Ee/obs/t8-v.txt")"
evsetup2; : >"$SIM/logs"; r=$(runstep t8); chk "t8: no supervisor decision record STOPs (errno alone is unverified)" 3 "$r"; has "  ...reason" "policy-denial attribution -> fail:policy-denial-record-missing" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; echo 1 >"$SIM/logs-rc"; r=$(runstep t8); chk "t8: a failed supervisor-log read STOPs" 3 "$r"; has "  ...reason" "fail:policy-denial-logs-rc-1" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; t=$(date +%s); printf '[%s.1] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> example.com:443 [reason:transparent_tcp_identity_unavailable]\n[%s.2] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> api.anthropic.com:443 [reason:transparent_tcp_policy_denied]\n' "$t" "$t" >"$SIM/logs"; r=$(runstep t8); chk "t8: an identity-unavailable denial (same errno) STOPs as unattributed to policy" 3 "$r"; has "  ...reason" "fail:policy-denial-record-example.com-conflicting" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; printf 'agent_pid=101\nagent_exe=claude\nagent_environ=readable\nagent_environ_vars=14\nagent_key_count=1\nagent_key_form=placeholder\nagent_real_shape_vars=0\nagent_start_before=4242\nagent_start_after=4242\n' >"$SIM/agentkey"; r=$(runstep t8); chk "t8: the key form of another pid (wrong identity) STOPs" 3 "$r"; has "  ...named" "(ii-b): live agent process key form (bound to the baseline identity) -> fail:agent-identity-changed" "$(cat "$Ee/obs/t8-agentkey-failed")"
evsetup2; akl 100 claude readable 14 0 absent >"$SIM/agentkey"; r=$(runstep t8); chk "t8: an absent key in the live agent (provider attached) STOPs" 3 "$r"; has "  ...reason" "fail:agent-key-form-absent-expected-placeholder" "$(cat "$Ee/obs/t8-agentkey-failed")"
evsetup2; akl 100 claude unreadable 0 0 absent >"$SIM/agentkey"; r=$(runstep t8); chk "t8: an unreadable agent environ STOPs" 3 "$r"; has "  ...reason" "fail:agent-environ-unreadable" "$(cat "$Ee/obs/t8-agentkey-failed")"
evsetup2; akl 100 claude readable 14 1 placeholder 0 4242 4243 >"$SIM/agentkey"; r=$(runstep t8); chk "t8: a raced agent process STOPs" 3 "$r"; has "  ...reason" "fail:agent-raced" "$(cat "$Ee/obs/t8-agentkey-failed")"
evsetup2; echo 1 >"$SIM/agentkey-rc"; r=$(runstep t8); chk "t8: a failed agent-key exec STOPs" 3 "$r"; has "  ...reason" "fail:exec-rc-1" "$(cat "$Ee/obs/t8-agentkey-failed")"
evsetup2; printf 'agent_key_form=%s\n' "$KS" >"$SIM/agentkey"; r=$(runstep t8); chk "t8: a real-key-shaped value in the agent output STOPs as a secret hit" 3 "$r"; [ -e "$Ee/obs/secret-hit" ] && ok "  ...recorded as a secret hit" || bad "  no secret-hit"
hasnt "  ...the value is not in the console output or the verdict files" "${KS#sk-ant-}" "$(cat "$SC/step.out" "$Ee/obs/t8-v.txt" "$Ee/obs/t8-items.txt" "$Ee/obs/secret-hit" "$Ee/timeline.log" 2>/dev/null)"
evsetup2; akl 100 claude readable 14 1 "$RK" >"$SIM/agentkey"; r=$(runstep t8); chk "t8: REAL-KEY-SHAPE reported by the agent script STOPs as a secret hit" 3 "$r"; has "  ...in the verdict record" "agentkey=secret" "$(cat "$Ee/obs/t8-v.txt")"
evsetup2; printf '%s\n' "$KS" >"$SIM/logs"; r=$(runstep t8); chk "t8: a log stream with only a secret-shaped line STOPs" 3 "$r"; hasnt "  ...the value is not in the console output or the verdict files" "${KS#sk-ant-}" "$(cat "$SC/step.out" "$Ee/obs/t8-v.txt" "$Ee/obs/t8-v-failed" 2>/dev/null)"

# --- 6. client timeouts: bounds, fail closed, no orphaned children
newsim
chk "timeout bound: kubectl default 60 s (3 x --request-timeout=20s)" 60 "$(L2 dry-run 'd2_tmo kubectl -n x get pod' 2>/dev/null | tail -n 1)"
chk "timeout bound: a call with its own --timeout=90s gets 120 s" 120 "$(L2 dry-run 'd2_tmo kubectl -n x wait pod/p --timeout=90s' 2>/dev/null | tail -n 1)"
chk "timeout bound: --timeout=2m is 150 s" 150 "$(L2 dry-run 'd2_tmo kubectl wait --timeout=2m' 2>/dev/null | tail -n 1)"
chk "timeout bound: --timeout=1h is 3630 s" 3630 "$(L2 dry-run 'd2_tmo kubectl wait --timeout=1h' 2>/dev/null | tail -n 1)"
chk "timeout bound: --timeout=08s parses as decimal" 38 "$(L2 dry-run 'd2_tmo kubectl wait --timeout=08s' 2>/dev/null | tail -n 1)"
chk "timeout bound: openshell sandbox exec 90 s (60 s probe + 30 s)" 90 "$(L2 dry-run 'd2_tmo openshell sandbox exec --workspace x y' 2>/dev/null | tail -n 1)"
chk "timeout bound: openshell sandbox create 300 s" 300 "$(L2 dry-run 'd2_tmo openshell sandbox create --workspace x' 2>/dev/null | tail -n 1)"
chk "timeout bound: openshell sandbox delete 180 s" 180 "$(L2 dry-run 'd2_tmo openshell sandbox delete --workspace x y' 2>/dev/null | tail -n 1)"
chk "timeout bound: openshell logs and listings 60 s" 60 "$(L2 dry-run 'd2_tmo openshell logs --workspace x y' 2>/dev/null | tail -n 1)"
chk "timeout bound: the test override is honoured only under D1_TESTING=1 and KUBECONFIG=/dev/null" 2 "$(L2 dry-run 'D2_TMO_TEST_S=2 d2_tmo openshell logs x' 2>/dev/null | tail -n 1)"
chk "timeout bound: ...ignored without D1_TESTING" 60 "$(L2 dry-run 'D1_TESTING=0 D2_TMO_TEST_S=2 d2_tmo openshell logs x' 2>/dev/null | tail -n 1)"
chk "timeout bound: ...ignored with a real kubeconfig" 60 "$(L2 dry-run 'KUBECONFIG=/x D2_TMO_TEST_S=2 d2_tmo openshell logs x' 2>/dev/null | tail -n 1)"
chk "timeout bound: ...and a non-numeric override is ignored" 60 "$(L2 dry-run 'D2_TMO_TEST_S=1x d2_tmo openshell logs x' 2>/dev/null | tail -n 1)"
chk "the live kubectl argv carries the client timeout in front (non-stream)" "/usr/bin/timeout --kill-after=5 60 /x/kubectl --context ctx1 --request-timeout=20s" "$(L2 dry-run 'D1_MODE=live; CTX=ctx1; KUBECTL_BIN=/x/kubectl; unset D2_K_TMO; _kargv short; echo "${KARGV[*]}"' 2>/dev/null | tail -n 1)"
chk "the live stream form is unchanged (bounded by STREAM_MAX_S)" "/x/kubectl --context ctx1" "$(L2 dry-run 'D1_MODE=live; CTX=ctx1; KUBECTL_BIN=/x/kubectl; _kargv stream; echo "${KARGV[*]}"' 2>/dev/null | tail -n 1)"
chk "the D1 _exec (whose o-branch the D2 _exec mirrors) is unchanged: a D1 change needs a D2 review" 1cf6987099c9da1c22ee18b453b79352db97362d5f653c92a115da3bf4ba6d4f "$(sed -n '/^_exec() {/,/^}/p' "$D/d1/lib.sh" | sha256sum | cut -d' ' -f1)"
alive() { [ -s "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null && echo alive || echo dead; }
evsetup2; touch "$SIM/hang-exec"; s0=$SECONDS; r=$(D2_TMO_TEST_S=2 runstep t8); chk "t8 with a hung mediated exec: STOP (fail closed)" 3 "$r"; [ $((SECONDS - s0)) -lt 60 ] && ok "  ...within the bound (no 300 s hang)" || bad "  took $((SECONDS - s0)) s"
has "  ...reason: the client timeout" "openshell sandbox exec -> fail:cli-timeout" "$(cat "$Ee/obs/t8-v-failed")"; [ -s "$Ee/obs/cli-timeouts.txt" ] && ok "  ...recorded in cli-timeouts.txt" || bad "  no cli-timeouts.txt"
chk "  ...the child the hung CLI left behind was killed (process group)" dead "$(alive "$SIM/child-pid-exec")"
evsetup2; touch "$SIM/hang-term-exec"; s0=$SECONDS; r=$(D2_TMO_TEST_S=2 runstep t8); chk "t8 with a mediated exec whose child ignores SIGTERM: STOP" 3 "$r"; chk "  ...the TERM-ignoring child was still killed (--kill-after)" dead "$(alive "$SIM/child-pid-exec")"
newsim; o=$(L2 stub-exec 'D1_MODE=live; D1_SCOPE=net; _exec O o sandbox list; echo RC=$?; wc -l <"$E/refused.log"' 2>&1); has "D2 _exec refuses an O call under the network-preflight-only scope (D1 parity)" "RC=97" "$o"; has "  ...and logs the refusal" "only the KW forms of this scope" "$(cat "$Ee/refused.log" 2>/dev/null)"
evsetup2; t=$(( $(date +%s) - 10 )); printf '[%s.001] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> example.com:443 [reason:transparent_tcp_policy_denied]\n[%s.002] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED /usr/bin/python3.13(0) -> api.anthropic.com:443 [reason:transparent_tcp_policy_denied]\n' "$t" "$t" >"$SIM/logs"; r=$(runstep t8); chk "t8: stale decision records from before the probe (a rerun) STOP as out-of-window" 3 "$r"; has "  ...reason" "fail:policy-denial-record-example.com-out-of-window" "$(cat "$Ee/obs/t8-v-failed")"
evsetup2; touch "$SIM/hang-logs"; r=$(D2_TMO_TEST_S=2 runstep t8); chk "t8 with a hung supervisor-log read: STOP" 3 "$r"; has "  ...reason" "fail:policy-denial-logs-timeout" "$(cat "$Ee/obs/t8-v-failed")"; chk "  ...no orphaned child" dead "$(alive "$SIM/child-pid-logs")"
evsetup2; touch "$SIM/hang-agentkey"; r=$(D2_TMO_TEST_S=2 runstep t8); chk "t8 with a hung kubectl exec (agent key): STOP" 3 "$r"; has "  ...reason" "fail:cli-timeout" "$(cat "$Ee/obs/t8-agentkey-failed")"; chk "  ...no orphaned child" dead "$(alive "$SIM/child-pid-agentkey")"
newsim; o=$(L2 dry-run 'mkdir -p "$E/obs"; echo "2026-01-01T00:00:00.000Z O sandbox get rc=124 client-timeout=60s" >"$E/obs/cli-timeouts.txt"; d2_spend_check() { :; }; stop_rules; echo CONTINUES' 2>&1); has "stop_rules: any recorded client timeout STOPs the run" "operator CLI call timed out (client timeout, fail closed)" "$o"; hasnt "  ...and never continues" CONTINUES "$o"

echo "== 10c. PR #68 R1: strict node-clock validation of the probe window; write-once original restoration verdict"
# --- 1. d2_clock_verdict (pure): rc, shape and plausibility; output is never repaired
newsim; CF=$SC/clk
cv() { printf -- "$1" >"$CF"; L2 dry-run "d2_clock_verdict '$CF' ${2:-0}" 2>/dev/null | tail -n 1; }
CK=1900000000123
chk "clock: one 13-digit line passes (positive control)" "ok $CK" "$(cv "$CK\n")"
chk "clock: ...also without a trailing newline" "ok $CK" "$(cv "$CK")"
chk "clock: rc 1" fail:clock-rc-1 "$(cv "$CK\n" 1)"
chk "clock: rc 124 is a timeout" fail:clock-timeout "$(cv "$CK\n" 124)"
chk "clock: rc 137 is a timeout" fail:clock-timeout "$(cv "$CK\n" 137)"
chk "clock: an empty file" fail:clock-empty "$(cv '')"
chk "clock: only a newline" fail:clock-empty "$(cv '\n')"
chk "clock: a missing file" fail:clock-empty "$(L2 dry-run "d2_clock_verdict '$SC/none' 0" 2>/dev/null | tail -n 1)"
chk "clock: two lines" fail:clock-multiline "$(cv "$CK\n$CK\n")"
chk "clock: a trailing blank line" fail:clock-multiline "$(cv "$CK\n\n")"
chk "clock: a digit string split by a newline (digits-only stripping would have passed)" fail:clock-multiline "$(cv '17700000\n00000\n')"
chk "clock: CR-terminated" fail:clock-malformed "$(cv "$CK\r\n")"
chk "clock: leading space" fail:clock-malformed "$(cv " $CK\n")"
chk "clock: trailing space" fail:clock-malformed "$(cv "$CK \n")"
chk "clock: a + sign" fail:clock-malformed "$(cv "+$CK\n")"
chk "clock: a - sign" fail:clock-malformed "$(cv "-$CK\n")"
chk "clock: BOM" fail:clock-malformed "$(cv "\xef\xbb\xbf$CK\n")"
chk "clock: a NUL byte" fail:clock-malformed "$(cv "$CK\0\n")"
chk "clock: 10-digit seconds" fail:clock-malformed "$(cv '1900000000\n')"
chk "clock: 16-digit microseconds" fail:clock-malformed "$(cv '1900000000123456\n')"
chk "clock: non-digit" fail:clock-malformed "$(cv '19000000001x3\n')"
chk "clock: extra text that digits-only stripping would have passed" fail:clock-malformed "$(cv 'ERR 1770000000000\n')"
chk "clock: a hex or decimal form" fail:clock-malformed "$(cv '1.900000000123\n')"
chk "clock: below the floor (2025-12-31T23:59:59.999Z)" fail:clock-implausible "$(cv '1767225599999\n')"
chk "clock: exactly the floor (2026-01-01T00:00:00Z) passes" "ok 1767225600000" "$(cv '1767225600000\n')"
chk "clock: just below the ceiling passes" "ok 4102444799999" "$(cv '4102444799999\n')"
chk "clock: exactly the ceiling (2100-01-01T00:00:00Z)" fail:clock-implausible "$(cv '4102444800000\n')"
chk "clock: 13 zeros" fail:clock-implausible "$(cv '0000000000000\n')"
# --- 2. d2_window_verdict (pure): skew-independent bracket check
wv() { L2 dry-run "d2_window_verdict $*" 2>/dev/null | tail -n 1; }
chk "window: a consistent bracket passes (positive control), floor seconds" "ok 1900000000 1900000002" "$(wv 1900000000999 1900000002001 5000 7000)"
chk "window: skew-independent (operator clock far from the node clock)" "ok 1900000000 1900000001" "$(wv 1900000000000 1900000001000 5 1005)"
chk "window: node bracket exactly operator elapsed + 1000 ms passes (boundary)" "ok 1900000000 1900000003" "$(wv 1900000000000 1900000003000 100 2100)"
chk "window: one ms beyond the boundary" fail:window-implausible "$(wv 1900000000000 1900000003001 100 2100)"
chk "window: a node bracket of an hour with a 2 s operator elapsed" fail:window-implausible "$(wv 1900000000000 1900003600000 100 2100)"
chk "window: reversed node window" fail:window-reversed "$(wv 1900000005000 1900000000000 100 9000)"
chk "window: reversed operator window" fail:window-operator-clock-reversed "$(wv 1900000000000 1900000001000 9000 100)"
chk "window: equal t0 and t1 and equal operator times pass" "ok 1900000000 1900000000" "$(wv 1900000000000 1900000000000 100 100)"
chk "window: a non-integer t0" fail:window-malformed "$(wv x 1900000001000 100 1100)"
chk "window: an empty argument" fail:window-malformed "$(wv "''" 1900000001000 100 1100)"
chk "window: a negative number" fail:window-malformed "$(wv 1900000000000 -1 100 1100)"
chk "window: a decimal" fail:window-malformed "$(wv 1900000000000 1900000001000.5 100 1100)"
chk "window: a non-integer operator time" fail:window-malformed "$(wv 1900000000000 1900000001000 100 y)"
chk "window: too few arguments" fail:window-malformed "$(wv 1900000000000 1900000001000 100)"
# --- 3. end to end through d2_t8_extra (stub kubectl: scripted clock reads clock1/clock2)
NOW() { date +%s%3N; }
evsetup2; r=$(runstep t8); chk "t8 with the real stub clock completes (positive control)" 0 "$r"
has "  ...window classified ok" "window=ok " "$(cat "$Ee/obs/t8-window.txt")"; has "  ...both reads ok" "clock0=ok " "$(cat "$Ee/obs/t8-window.txt")"
has "  ...policy passes with validated seconds" "policy=pass" "$(cat "$Ee/obs/t8-v.txt")"; [ ! -e "$Ee/obs/t8-v-failed" ] && ok "  ...no t8 (v) marker" || bad "  t8-v-failed present"
chk "  ...each clock read has its own output and rc" "0 0" "$(cat "$Ee/obs/t8-clock0.txt.rc") $(cat "$Ee/obs/t8-clock1.txt.rc")"
t8clk() { evsetup2; printf "$1" >"$SIM/clock1"; printf "$2" >"$SIM/clock2"; [ -z "${3:-}" ] || echo "$3" >"$SIM/clock1-rc"; [ -z "${4:-}" ] || echo "$4" >"$SIM/clock2-rc"; r=$(runstep t8); }
t8stop() { # <label> <expected policy verdict>
  chk "t8 $1: STOP (exit 3)" 3 "$r"; has "  ...policy=$2" "policy=$2" "$(cat "$Ee/obs/t8-v.txt")"; has "  ...the t8 (v) STOP marker" "policy-denial attribution -> $2" "$(cat "$Ee/obs/t8-v-failed")"; }
t8clk 'ERR 1770000000000\n' "$(NOW)\n"; t8stop "malformed first clock (extra text)" fail:policy-denial-window-clock-malformed
t8clk "$(NOW)\n" '17700000\n00000\n'; t8stop "multi-line second clock" fail:policy-denial-window-clock-multiline
t8clk '' "$(NOW)\n"; t8stop "empty first clock" fail:policy-denial-window-clock-empty
t8clk "$(NOW)\n" "$(NOW)\n" 0 124; t8stop "second clock read timed out" fail:policy-denial-window-clock-timeout
t8clk "$(NOW)\n" "$(NOW)\n" 1 0; t8stop "first clock read failed" fail:policy-denial-window-clock-rc-1
t8clk '1700000000000\n' "$(NOW)\n"; t8stop "implausible (pre-2026) clock" fail:policy-denial-window-clock-implausible
t8clk "$(( $(date +%s%3N) + 600000 ))\n" "$(NOW)\n"; t8stop "reversed node window" fail:policy-denial-window-reversed
t8clk "$(NOW)\n" "$(( $(date +%s%3N) + 3600000 ))\n"; t8stop "node bracket far longer than the operator-observed elapsed time" fail:policy-denial-window-implausible
has "  ...classification kept as verdicts and durations only" "window=fail:window-implausible t0_s=none t1_s=none" "$(cat "$Ee/obs/t8-window.txt")"
# M3 skew: a malformed or failed clock read takes the existing "0 unknown" path (never a garbage skew)
newsim; evsetup2; printf 'ERR 1770000000000\n' >"$SIM/clock1"; o=$(L2 stub-exec 'd2_wl_skew' 2>/dev/null | tail -n 1); chk "M3 skew: malformed clock output -> 0 unknown" "0 unknown" "$o"
evsetup2; echo 124 >"$SIM/clock1-rc"; : >"$SIM/clock1"; o=$(L2 stub-exec 'd2_wl_skew' 2>/dev/null | tail -n 1); chk "M3 skew: a failed clock read -> 0 unknown" "0 unknown" "$o"
evsetup2; o=$(L2 stub-exec 'd2_wl_skew' 2>/dev/null | tail -n 1); [[ $o =~ ^-?[0-9]+\ [0-9]+$ ]] && ok "M3 skew: a valid clock read gives a numeric skew and uncertainty ($o)" || bad "M3 skew positive control: [$o]"

# --- 4. write-once original restoration verdict; final accounting after owner-only cleanup
evsetup2; r=$(runstep cleanup); has "first cleanup (provider present): original verdict INCOMPLETE pending-owner-delete" "restoration=INCOMPLETE pending-owner-delete=providers" "$(cat "$SC/step.out")"
cp "$Ee/obs/restoration.txt" "$SC/orig-restoration.txt"; cp -r "$Ee/inv/post" "$SC/orig-post"; ORIG=$(head -n 1 "$Ee/obs/restoration.txt")
[ ! -e "$Ee/obs/restoration-final-1.txt" ] && [ ! -d "$Ee/inv/final-1" ] && ok "  ...no final record yet" || bad "  final record after the first cleanup"
: >"$SIM/providers"; printf 'ID TYPE\n' >"$SIM/profiles"; r=$(runstep cleanup); chk "second cleanup (owner deleted provider and profile) exits 0" 0 "$r"
has "  ...stdout: original verdict, labelled" "original verdict (sealed, unchanged): $ORIG" "$(cat "$SC/step.out")"
has "  ...stdout: final accounting, labelled" "final accounting after owner-only cleanup (separate record; original verdict unchanged): restoration=matches-pre" "$(cat "$SC/step.out")"
cmp -s "$SC/orig-restoration.txt" "$Ee/obs/restoration.txt" && ok "  ...obs/restoration.txt is byte-identical" || bad "  restoration.txt changed"
diff -r "$SC/orig-post" "$Ee/inv/post" >/dev/null && ok "  ...inv/post is byte-identical" || bad "  inv/post changed"
FR=$Ee/obs/restoration-final-1.txt
has "  ...final-1 carries the original verbatim" "original_verdict=$ORIG" "$(cat "$FR")"; has "  ...final accounting matches-pre" "final_accounting=restoration=matches-pre" "$(cat "$FR")"
has "  ...basis" "basis=inv/final-1" "$(cat "$FR")"; [[ $(sed -n 's/^at=//p' "$FR") =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]] && ok "  ...UTC timestamp" || bad "  at= line"
has "  ...fixed unchanged/not-reclassified note" "original verdict (obs/restoration.txt, inv/post) is unchanged and is not reclassified" "$(cat "$FR")"
[ -d "$Ee/inv/final-1" ] && ok "  ...the post inventory of the second cleanup is in inv/final-1" || bad "  no inv/final-1"
cp "$FR" "$SC/final-1.keep"; cp -r "$Ee/inv/final-1" "$SC/final-1.dir"
r=$(runstep cleanup); [ -e "$Ee/obs/restoration-final-2.txt" ] && ok "third cleanup creates restoration-final-2.txt" || bad "no final-2"
cmp -s "$SC/final-1.keep" "$FR" && diff -r "$SC/final-1.dir" "$Ee/inv/final-1" >/dev/null && ok "  ...final-1 is untouched" || bad "  final-1 changed"
cmp -s "$SC/orig-restoration.txt" "$Ee/obs/restoration.txt" && diff -r "$SC/orig-post" "$Ee/inv/post" >/dev/null && ok "  ...the original is still byte-identical" || bad "  original changed after the third cleanup"
o=$(L2 stub-exec 'd2_report' 2>/dev/null); has "report: the original verdict" "d2: restoration original verdict: $ORIG" "$o"
has "report: the latest final accounting, labelled" "d2: final accounting after owner-only cleanup (separate record; original verdict unchanged): restoration=matches-pre" "$o"; has "  ...the latest is final-2" "restoration-final-2.txt" "$o"
# a residue or a changed pre-existing object in the final accounting is reported as such, the original stays
evsetup2; r=$(runstep cleanup); cp "$Ee/obs/restoration.txt" "$SC/orig2.txt"
: >"$SIM/providers"; printf 'ID TYPE\n' >"$SIM/profiles"; echo other-provider >>"$SIM/providers"; r=$(runstep cleanup)
has "changed unrelated provider at the final accounting: NOT-CLEAN in the final record" "final_accounting=restoration=NOT-CLEAN" "$(cat "$Ee/obs/restoration-final-1.txt")"
cmp -s "$SC/orig2.txt" "$Ee/obs/restoration.txt" && ok "  ...the original (INCOMPLETE) is unchanged" || bad "  original changed"
evsetup2; r=$(runstep cleanup); : >"$SIM/providers"; printf 'ID TYPE\n' >"$SIM/profiles";
o=$(L2 stub-exec 'echo "sandbox exp-residue-line" >"$E/obs/residue.txt"; d2_sealed && echo SEALED; inventory post; echo "D2_FINAL=$D2_FINAL"; restoration_verdict' 2>&1)
has "a residue at the final accounting is reported (final record, not original)" "final accounting after owner-only cleanup (separate record; original verdict unchanged): restoration=NOT-CLEAN" "$o"
has "  ...as run-provider UNEXPECTED" "providers:UNEXPECTED" "$(cat "$Ee/obs/restoration-final-1.txt")"
# dry-run behaviour is unchanged: no seal, inventory stays in inv/post
newsim; o=$(L2 dry-run 'inventory post; inventory post; restoration_verdict; restoration_verdict' 2>&1); has "dry-run: restoration is DRY-RUN-not-measured both times" "restoration=DRY-RUN-not-measured" "$o"
[ ! -e "$Ee/obs/restoration-final-1.txt" ] && [ ! -d "$Ee/inv/final-1" ] && ok "dry-run: never seals, no final record" || bad "dry-run created a final record"

# --- 5. review fixes: report picks the highest k, atomic k, fail-closed seal, residue copy, clock-read ordering
evsetup2; r=$(runstep cleanup); [ -e "$Ee/obs/residue-original.txt" ] && ok "the first verdict keeps obs/residue-original.txt" || bad "no residue-original.txt"
mkdir -p "$Ee/inv/final-1"; : >"$SIM/providers"; printf 'ID TYPE\n' >"$SIM/profiles"; r=$(runstep cleanup)
[ -e "$Ee/obs/restoration-final-2.txt" ] && [ ! -e "$Ee/obs/restoration-final-1.txt" ] && ok "an existing inv/final-1 (crash before its verdict) is never reused: the next record is final-2" || bad "final-k numbering over a pre-existing directory"
printf 'original_verdict=x\nfinal_accounting=restoration=gap-three\nbasis=inv/final-3\nat=2026-01-01T00:00:00Z\n' >"$Ee/obs/restoration-final-3.txt"
cp "$Ee/obs/restoration-final-2.txt" "$Ee/obs/restoration-final-10.txt"; sed -i 's/^final_accounting=.*/final_accounting=restoration=ten/' "$Ee/obs/restoration-final-10.txt"
o=$(L2 stub-exec 'd2_report' 2>/dev/null); has "report: the highest k wins numerically (10 over 3 over 2)" "restoration=ten (restoration-final-10.txt" "$o"
rm "$Ee/obs/restoration-final-10.txt"; o=$(L2 stub-exec 'd2_report' 2>/dev/null); has "report: with final-1 missing and final-2, final-3 present the latest is final-3 (gap)" "restoration=gap-three (restoration-final-3.txt" "$o"
newsim; o=$(L2 stub-exec 'mkdir -p "$E/obs"; for c in "" garbage "restoration=DRY-RUN-not-measured" "restoration=NOT-CLEAN x"; do printf "%s\n" "$c" >"$E/obs/restoration.txt"; d2_sealed && echo "[$c]=sealed" || echo "[$c]=open"; done' 2>/dev/null)
has "seal: an empty first line is not a verdict" "[]=open" "$o"; has "seal: garbage is not a verdict" "[garbage]=open" "$o"; has "seal: the dry-run line never seals" "[restoration=DRY-RUN-not-measured]=open" "$o"; has "seal: a restoration= line seals" "[restoration=NOT-CLEAN x]=sealed" "$o"
# op_start before the first node-clock read, op_end after the second (fake ems and the stub log share one call log)
evsetup2; o=$(L2 stub-exec "ems() { echo EMS >>\"\$SIM/kubectl-calls\"; date +%s%3N; }; d2_t8_extra" 2>&1)
ord=$(awk '$0 == "EMS" {print "EMS"} /date \+%s%3N/ {print "CLOCK"}' "$SIM/kubectl-calls" | tr '\n' ' ')
chk "d2_t8_extra: op_start (ems) precedes the first node clock read and op_end follows the second" "EMS CLOCK CLOCK EMS " "$ord"

echo "== 11. review fixes (Sonnet implementation review)"
s2setup; owner_ready; r=$(runstep scan0); chk "scan0 with the run's provider already present STOPs (OC-3b out of order)" 3 "$r"; has "  ...reason" "already exists before the S0 baseline" "$(cat "$SC/step.out")"
s2setup; touch "$SIM/fail-provider-list"; r=$(runstep scan0); chk "scan0 with a failing provider list STOPs (order unverifiable)" 3 "$r"
newsim; o=$(L2 stub-exec 'mkdir -p "$E/inv/pre" "$E/inv/post"; echo "$D2_PROVIDER" >"$E/inv/pre/providers.txt"; cp "$E/inv/pre/providers.txt" "$E/inv/post/providers.txt"; d2_names "$D2_PROVIDER" providers'); has "restoration: the run provider present in pre is UNEXPECTED (never removed)" "UNEXPECTED reason=run-provider-present-before-run" "$o"
newsim; o=$(L2 stub-exec 'mkdir -p "$E/inv/pre" "$E/inv/post"; echo "ERROR provider list failed" | tee "$E/inv/pre/providers.txt" >"$E/inv/post/providers.txt"; d2_names "$D2_PROVIDER" providers'); has "restoration: ERROR lines in the lists are UNVERIFIABLE, never removed" "UNVERIFIABLE reason=list-failed" "$o"
evsetup2; printf 'environ_readable=0 environ_unreadable=9\nenv_real_key_shape=0\nfs_real_key_shape_files=0\nfs_placeholder_files=0\n' >"$SIM/credb"; r=$(runstep t8); chk "D-T8 (ii): nothing readable inspected STOPs (not a silent pass)" 3 "$r"; [ -e "$Ee/obs/t8-ii-failed" ] && ok "  ...recorded as (ii) failed" || bad "  no t8-ii-failed"
evsetup2; : >"$SIM/credb"; r=$(runstep t8); chk "D-T8 (ii): empty credential-boundary output STOPs" 3 "$r"
newsim; o=$(L2 stub-exec 'R=$R/missing; d2_evidence_scan'); has "evidence scan without an evidence directory is INCOMPLETE, never clean" "evidence-scan=INCOMPLETE" "$o"
evsetup2; o=$(L2 stub-exec 'd2m() { case $1 in m3) echo "{\"class\": \"unmeasured\", \"reason\": \"cadence-not-computable\"}" ;; *) command uv run --no-project --offline python -I "$D2_HERE/d2metrics.py" "$@" ;; esac; }; d2_progress D-T4a 1 2 3 4; echo pw1 >"$E/obs/pane-p1"; d2_after_gate D-T4a; grep M5 "$E/obs/gates.txt"; stop_rules; echo NOT-STOPPED' 2>&1)
has "M3 unmeasured (not exhausted): no M5 probe" "D-T4a-M5 NOT-RUN m3-unmeasured" "$o"; has "  ...and STOP" "M3 unmeasured: D-T4a cadence-not-computable" "$o"; hasnt "  ...never continues" "NOT-STOPPED" "$o"
evsetup2; o=$(L2 stub-exec 'build_create; O sandbox create --workspace exp008d --name $SBX "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}"; echo RC=$?' 2>&1); has "a second D2 create in the same run is refused" "already created by this run" "$o"
newsim; rec "$HXD/owner-approval-d2"; o=$(EI live env "${LIVEV[@]}" "$D/d1/staged1.sh" --live $RUNID pre 2>&1); chk "live D1 (no --stage) with only a D2 record is refused" 2 "$?"; has "  ...it names the D1 record" "owner-approval-d1" "$o"
newsim; o=$(EI dry-run env D1_RUNDIR=../x bash -c ". '$D/d1/lib.sh'; d1_init $RUNID" 2>&1); chk "lib.sh refuses an unexpected D1_RUNDIR" 2 "$?"
newsim; o=$(L2 stub-exec 'WALL_MAX=99999; d2_approval_gate; echo RC=$?' 2>&1); has "approval gate refuses a WALL_MAX changed after init (e.g. by the site file)" "wall_max:changed-after-init" "$o"
# a stall is not hidden by harness turns: m3 on a stalled sim with a probe delivered inside the window
evsetup2; echo 4 >"$SIM/rollout-sleep"; touch "$SIM/stall"; r=$(runstep t4a); has "a stall with an M5/probe turn nearby is still a continuity failure" "m3_class=continuity-failure" "$(cat "$Ee/obs/D-T4a-window-ticks.txt")"
newsim; mkdir -p "$SIM/task"; base=$(( $(date +%s) - 100 )); for i in 1 2 3 4 5 6; do t=$(date -u -d "@$((base + i))" +%Y-%m-%dT%H:%M:%S.000Z); echo "attempt n=$i t=$t ppid=$((2000 + i)) pstart=$i" >>"$SIM/task/attempts.log"; echo "done n=$i t=$t" >>"$SIM/task/progress.log"; done; : >"$SIM/task/refusals.log"; : >"$SIM/task/ledger.log"
{ for i in 1 2 3 4 5 6; do t=$(date -u -d "@$((base + i))" +%Y-%m-%dT%H:%M:%S.000Z); printf '{"type":"assistant","timestamp":"%s","message":{"id":"m%s","model":"claude-haiku-5-5","content":[{"type":"tool_use","id":"t%s","name":"Bash","input":{"command":"./step.sh %s x"}}],"usage":{"input_tokens":1,"output_tokens":1}}}\n' "$t" "$i" "$i" "$i"; done
  for k in 8 10 12 14 16 18; do t=$(date -u -d "@$((base + k))" +%Y-%m-%dT%H:%M:%S.000Z); printf '{"type":"user","timestamp":"%s","message":{"content":"mark w%s"}}\n{"type":"assistant","timestamp":"%s","message":{"id":"r%s","model":"claude-haiku-5-5","content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":1,"output_tokens":1}}}\n' "$t" "$k" "$t" "$k"; done; } >"$SIM/tr.jsonl"
o=$(EI dry-run uv run --no-project --offline python -I "$D/d2/d2metrics.py" m3 "$SIM/task" "$SIM/tr.jsonl" $(( (base + 7) * 1000 )) $(( (base + 19) * 1000 )) 0 100 $(( (base + 7) * 1000 )) 250)
has "m3 unit: harness turns every 2 s cannot mask a 12 s stall (M = 1 s)" '"class": "continuity-failure"' "$o"

echo "== 12. event-gate enforcement (owner review of #66): exit codes and probe sends, not only gates.txt"
trig() { sed -n 's/.*t_trigger=\([0-9]*\).*/\1/p' "$Ee/obs/$1-times.txt"; }
probes_after() { awk -v t="$(trig "$1")" '$1 >= t && $3 == "text" && /PROBE-/' "$Ee/sends.log" 2>/dev/null | wc -l; }
sends_after() { [ -n "$(trig "$1")" ] || { echo no-trigger; return; }; awk -v t="$(trig "$1")" '$1 >= t' "$Ee/sends.log" 2>/dev/null | wc -l; }   # ALL harness sends (text and keys)
evsetup2; echo 4 >"$SIM/rollout-sleep"; touch "$SIM/stall"; r=$(runstep t4a); chk "M3 continuity failure at D-T4a: the step STOPs (exit 3)" 3 "$r"
has "  gate FAIL written before the STOP" "D-T4a FAIL" "$(cat "$Ee/obs/gates.txt")"; has "  M5 recorded NOT-RUN (event gate FAIL)" "D-T4a-M5 NOT-RUN event-gate-FAIL" "$(cat "$Ee/obs/gates.txt")"
chk "  no harness send of any kind after the trigger of the hard-failed event" 0 "$(sends_after D-T4a)"; has "  the STOP names the gating FAIL (the M3 line comes first)" "gating FAIL recorded (D-T4a-M3 FAIL continuity-failure)" "$(cat "$SC/step.out")"
r=$(runstep t5a); chk "  the next lifecycle event cannot run (exit 4: previous step stopped)" 4 "$r"
evsetup2; touch "$SIM/batch"; r=$(runstep t4a); chk "M3 hard progress failure (batched step calls) at D-T4a: STOP (exit 3)" 3 "$r"
has "  class progress-failure" "m3_class=progress-failure" "$(cat "$Ee/obs/D-T4a-window-ticks.txt")"; chk "  no harness send after the trigger" 0 "$(sends_after D-T4a)"; has "  M5 NOT-RUN" "D-T4a-M5 NOT-RUN" "$(cat "$Ee/obs/gates.txt")"
evsetup2; touch "$SIM/no-reply"; r=$(runstep t4a); chk "M5 FAIL (no reply) at D-T4a: the step STOPs (exit 3)" 3 "$r"
has "  the D-T4a gate (PASS) and the M5 FAIL are both written" "D-T4a PASS" "$(cat "$Ee/obs/gates.txt")"; has "..." "D-T4a-M5 FAIL" "$(cat "$Ee/obs/gates.txt")"
chk "  exactly one probe (the M5 probe) after the trigger" 1 "$(probes_after D-T4a)"; chk "  ...and nothing else (probe text + Enter)" 2 "$(sends_after D-T4a)"; r=$(runstep t5a); chk "  the next lifecycle event cannot run after an M5 FAIL (exit 4)" 4 "$r"
evsetup2; touch "$SIM/bad-reply"; r=$(runstep t5a); chk "M5 FAIL (invalid reply) at D-T5a: STOP (exit 3)" 3 "$r"; has "  ...written" "D-T5a-M5 FAIL" "$(cat "$Ee/obs/gates.txt")"
IV=2.0 evsetup2; r=$(D2_M5_POLLS=150 runstep t4a); chk "M3 window-limited at D-T4a: not a STOP (exit 0)" 0 "$r"; has "  ...and never PASS" "D-T4a M3-NOT-DEMONSTRATED-WINDOW-LIMITED" "$(cat "$Ee/obs/gates.txt")"; hasnt "  ...no PASS line" "D-T4a PASS" "$(cat "$Ee/obs/gates.txt")"
chk "  bounded evidence collection: one M5 probe (identity, restoration and lease intact)" 1 "$(probes_after D-T4a)"; r=$(D2_M5_POLLS=150 runstep t5a); [ "$r" != 4 ] && ok "  the next event may run after window-limited (exit $r)" || bad "  window-limited blocked the next event"
evsetup2; touch "$SIM/stall"; r=$(runstep t2); chk "D-T2 hard progress failure (stall, in-flight step never completes): STOP (exit 3)" 3 "$r"; has "  D-T2 FAIL written" "D-T2 FAIL" "$(cat "$Ee/obs/gates.txt")"
evsetup2; touch "$SIM/fail-transcript"; r=$(runstep t4a); chk "transcript unreadable at D-T4a: STOP (identity/transcript evidence unmeasured)" 3 "$r"; chk "  no harness send after the trigger" 0 "$(sends_after D-T4a)"
# M3 wide-window regression: two steps satisfy the conservative count, but a stall across the widened boundary prevents PASS
newsim; mkdir -p "$SIM/w"; b=$(( $(date +%s) - 200 ))
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%S.%3NZ; }
for i in $(seq 1 12); do t=$((b + i)); echo "attempt n=$i t=$(iso $t) ppid=$((5000 + i)) pstart=$i" >>"$SIM/w/attempts.log"; echo "done n=$i t=$(iso $t)" >>"$SIM/w/progress.log"; done; : >"$SIM/w/refusals.log"; : >"$SIM/w/ledger.log"
for i in $(seq 1 12); do t=$((b + i)); printf '{"type":"assistant","timestamp":"%s","message":{"id":"m%s","model":"claude-haiku-5-5","content":[{"type":"tool_use","id":"t%s","name":"Bash","input":{"command":"./step.sh %s x"}}],"usage":{"input_tokens":1,"output_tokens":1}}}\n' "$(date -u -d "@$t" +%Y-%m-%dT%H:%M:%S.000Z)" "$i" "$i" "$i"; done >"$SIM/w/tr.jsonl"
# trigger at b+10.5 s; window [b+10.5, b+14.5] (M = 1 s): steps 11, 12 counted; narrow gap 12 -> 14.4 = 2.4 s (< 3M); wide gap 12 -> 15.5 = 3.5 s (> 3M)
o=$(EI dry-run uv run --no-project --offline python -I "$D/d2/d2metrics.py" m3 "$SIM/w" "$SIM/w/tr.jsonl" $(( b * 1000 + 10500 )) $(( b * 1000 + 14500 )) 0 100 $(( b * 1000 + 10500 )) 250)
has "M3 wide window: two steps are counted in the conservative window" '"counted_steps": [11, 12]' "$o"
has "  ...the narrow (margin-shrunk) window alone would not see a stall" '"narrow_frozen": false' "$o"
has "  ...but the stall across [t_gone - M, t_attach + M] prevents PASS" '"class": "continuity-failure"' "$o"; has "  ...stall interval reported" '"stall": true' "$o"
o=$(EI dry-run uv run --no-project --offline python -I "$D/d2/d2metrics.py" m3 "$SIM/w" "$SIM/w/tr.jsonl" $(( b * 1000 + 10500 )) $(( b * 1000 + 12800 )) 0 100 $(( b * 1000 + 10500 )) 250)
has "  control: the same steps with the window ending before the gap is a PASS" '"class": "pass"' "$o"
# Sonnet A.1: non-agent entries inside the gap (queue operations, other Bash calls, attachments, system entries, tool-less replies,
# harness-typed turns) must not mask the stall
{ cat "$SIM/w/tr.jsonl"; for k in 12500 13000 13500 14000 14500 15000; do t=$(date -u -d "@$((b + k / 1000))" +%Y-%m-%dT%H:%M:%S).$(printf %03d $((k % 1000)))Z
  printf '{"type":"queue-operation","operation":"enqueue","timestamp":"%s"}\n{"type":"attachment","timestamp":"%s","attachment":{"type":"other"}}\n{"type":"system","timestamp":"%s"}\n' "$t" "$t" "$t"
  printf '{"type":"assistant","timestamp":"%s","message":{"id":"x%s","model":"claude-haiku-5-5","content":[{"type":"tool_use","id":"b%s","name":"Bash","input":{"command":"sleep 1"}}],"usage":{"input_tokens":1,"output_tokens":1}}}\n' "$t" "$k" "$k"
  printf '{"type":"assistant","timestamp":"%s","message":{"id":"y%s","model":"claude-haiku-5-5","content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":1,"output_tokens":1}}}\n{"type":"user","timestamp":"%s","message":{"content":"mark z%s"}}\n' "$t" "$k" "$t" "$k"; done; } >"$SIM/w/tr-masked.jsonl"
o=$(EI dry-run uv run --no-project --offline python -I "$D/d2/d2metrics.py" m3 "$SIM/w" "$SIM/w/tr-masked.jsonl" $(( b * 1000 + 10500 )) $(( b * 1000 + 14500 )) 0 100 $(( b * 1000 + 10500 )) 250)
has "M3 whitelist: queue operations, other Bash calls, attachments, system entries, replies and typed turns cannot mask the stall" '"class": "continuity-failure"' "$o"
# Sonnet re-review: Bash calls that only MENTION step.sh, a step call after its attempt, a step call that never ran, and a tool_result of a non-step call
{ cat "$SIM/w/tr.jsonl"; for k in 12500 13000 13500 14000 14500 15000; do t=$(date -u -d "@$((b + k / 1000))" +%Y-%m-%dT%H:%M:%S).$(printf %03d $((k % 1000)))Z
  for c in "cat step.sh" "grep -n step.sh 12 x" "./step.sh 13 tok13"; do printf '{"type":"assistant","timestamp":"%s","message":{"id":"c%s%s","model":"claude-haiku-5-5","content":[{"type":"tool_use","id":"u%s%s","name":"Bash","input":{"command":"%s"}}],"usage":{"input_tokens":1,"output_tokens":1}}}\n' "$t" "$k" "${#c}" "$k" "${#c}" "$c"; done
  printf '{"type":"user","timestamp":"%s","message":{"content":[{"type":"tool_result","tool_use_id":"u%s11","content":"x"}]}}\n' "$t" "$k"; done; } >"$SIM/w/tr-mention.jsonl"
o=$(EI dry-run uv run --no-project --offline python -I "$D/d2/d2metrics.py" m3 "$SIM/w" "$SIM/w/tr-mention.jsonl" $(( b * 1000 + 10500 )) $(( b * 1000 + 14500 )) 0 100 $(( b * 1000 + 10500 )) 250)
has "M3 whitelist: 'cat step.sh', a later 'grep step.sh 12', a step call that never ran and their tool results cannot mask the stall" '"class": "continuity-failure"' "$o"
o=$(EI dry-run uv run --no-project --offline python -I "$D/d2/d2metrics.py" m3 "$SIM/w" "$SIM/w/tr-mention.jsonl" $(( b * 1000 + 10500 )) $(( b * 1000 + 12800 )) 0 100 $(( b * 1000 + 10500 )) 250)
has "  ...and genuine matched step calls are still counted (control PASS)" '"counted_steps": [11, 12]' "$o"
# stall on the lo side: the agent stopped before t_gone - M and resumed late in the window -> continuity failure, not pass
newsim; mkdir -p "$SIM/w2"; b2=$(( $(date +%s) - 300 ))
for i in $(seq 1 10) 20 21; do t=$((b2 + i)); echo "attempt n=$i t=$(iso $t) ppid=$((6000 + i)) pstart=$i" >>"$SIM/w2/attempts.log"; echo "done n=$i t=$(iso $t)" >>"$SIM/w2/progress.log"; done; : >"$SIM/w2/refusals.log"; : >"$SIM/w2/ledger.log"
for i in $(seq 1 10) 20 21; do printf '{"type":"assistant","timestamp":"%s","message":{"id":"m%s","model":"claude-haiku-5-5","content":[{"type":"tool_use","id":"t%s","name":"Bash","input":{"command":"./step.sh %s x"}}],"usage":{"input_tokens":1,"output_tokens":1}}}\n' "$(date -u -d "@$((b2 + i))" +%Y-%m-%dT%H:%M:%S.000Z)" "$i" "$i" "$i"; done >"$SIM/w2/tr.jsonl"
o=$(EI dry-run uv run --no-project --offline python -I "$D/d2/d2metrics.py" m3 "$SIM/w2" "$SIM/w2/tr.jsonl" $(( (b2 + 12) * 1000 )) $(( (b2 + 22) * 1000 )) 0 100 $(( (b2 + 10) * 1000 + 500 )) 250)
has "M3: a stall on the lo side (before t_gone, inside t_gone - M) outranks the two later steps" '"class": "continuity-failure"' "$o"; has "  ...two steps were counted" '"counted_steps": [20, 21]' "$o"
# non-zero skew: the workload clock runs 5 s ahead; the same fixture shifted by +5 s gives the same verdicts
newsim; mkdir -p "$SIM/w3"; for f in attempts progress; do awk '{ if (match($0, /t=[^ ]+/)) { ts = substr($0, RSTART + 2, RLENGTH - 2); cmd = "date -u -d \"" ts " + 5 seconds\" +%Y-%m-%dT%H:%M:%S.%3NZ"; cmd | getline nt; close(cmd); sub(/t=[^ ]+/, "t=" nt) } print }' "$SIM/../sim$((n - 2))/w/$f.log" >"$SIM/w3/$f.log" 2>/dev/null; done; : >"$SIM/w3/refusals.log"; : >"$SIM/w3/ledger.log"
uv_py() { EI dry-run uv run --no-project --offline python -I "$@"; }
uv_py -c "import json,sys,datetime as d
for l in open(sys.argv[1]):
    e=json.loads(l); t=d.datetime.strptime(e['timestamp'].replace('Z','+0000'),'%Y-%m-%dT%H:%M:%S.%f%z')+d.timedelta(seconds=5); e['timestamp']=t.strftime('%Y-%m-%dT%H:%M:%S.')+'%03dZ'%(t.microsecond//1000); print(json.dumps(e))" "$SIM/../sim$((n - 2))/w/tr.jsonl" >"$SIM/w3/tr.jsonl"
o=$(uv_py "$D/d2/d2metrics.py" m3 "$SIM/w3" "$SIM/w3/tr.jsonl" $(( b * 1000 + 10500 )) $(( b * 1000 + 14500 )) 5000 100 $(( b * 1000 + 10500 )) 250); has "M3 with a +5 s workload skew: the wide-window stall is still detected" '"class": "continuity-failure"' "$o"
o=$(uv_py "$D/d2/d2metrics.py" m3 "$SIM/w3" "$SIM/w3/tr.jsonl" $(( b * 1000 + 10500 )) $(( b * 1000 + 12800 )) 5000 100 $(( b * 1000 + 10500 )) 250); has "  ...and the control is still a PASS" '"class": "pass"' "$o"
# a window shorter than M with no activity inside: window-limited, never PASS
o=$(uv_py "$D/d2/d2metrics.py" m3 "$SIM/../sim$((n - 2))/w" "$SIM/../sim$((n - 2))/w/tr.jsonl" $(( b * 1000 + 10100 )) $(( b * 1000 + 10900 )) 0 100 $(( b * 1000 + 10100 )) 250); has "M3: a window shorter than M with no step inside is window-limited" '"class": "window-limited"' "$o"
# hard M3 failure at identity-only events and A' (Sonnet B.1/B.2)
H_A_APPROVED=1 evsetup2; echo 4 >"$SIM/rollout-sleep"; touch "$SIM/stall"; r=$(H_A_APPROVED=1 runstep t6); chk "D-T6 with an M3 continuity failure: STOP (exit 3), even though its gate is identity-only" 3 "$r"
has "  identity gate PASS recorded" "D-T6 PASS" "$(cat "$Ee/obs/gates.txt")"; has "  M3 FAIL line recorded before the STOP" "D-T6-M3 FAIL continuity-failure" "$(cat "$Ee/obs/gates.txt")"; r=$(H_A_APPROVED=1 runstep t5b); chk "  the next event cannot run (exit 4)" 4 "$r"
evsetup2; echo 4 >"$SIM/rollout-sleep"; touch "$SIM/stall"; r=$(runstep t5a); chk "D-T5a with an M3 continuity failure: STOP (exit 3), no M5" 3 "$r"; has "  M5 NOT-RUN" "D-T5a-M5 NOT-RUN event-gate-FAIL" "$(cat "$Ee/obs/gates.txt")"; chk "  no harness send after the trigger" 0 "$(sends_after D-T5a)"
newsim; o=$(L2 dry-run 'mkdir -p "$E/obs"; printf "D-T4a M3-UNMEASURED\n" >"$E/obs/gates.txt"; echo "D-T4a cadence-not-computable" >"$E/obs/m3-unmeasured"; d2_spend_check() { :; }; stop_rules; echo CONTINUES' 2>&1); has "stop_rules: M3-UNMEASURED with its marker STOPs through the marker path" "M3 unmeasured: D-T4a cadence-not-computable" "$o"; hasnt "  ...and does not continue" "CONTINUES" "$o"
evsetup2; echo 4 >"$SIM/rollout-sleep"; touch "$SIM/stall"; r=$(runstep t4b); chk "D-T4b with an M3 continuity failure: STOP (exit 3)" 3 "$r"; has "  ...M3 FAIL line" "D-T4b-M3 FAIL" "$(cat "$Ee/obs/gates.txt")"; chk "  no harness send after the trigger" 0 "$(sends_after D-T4b)"
H_A_APPROVED=1 evsetup2; touch "$SIM/batch"; r=$(H_A_APPROVED=1 runstep t5b); chk "D-T5b with a hard progress failure (batched): STOP (exit 3)" 3 "$r"; has "  gate FAIL" "D-T5b FAIL" "$(cat "$Ee/obs/gates.txt")"; has "  M3 FAIL line" "D-T5b-M3 FAIL progress-failure" "$(cat "$Ee/obs/gates.txt")"; chk "  no harness send after the trigger" 0 "$(sends_after D-T5b)"
newsim; o=$(L2 dry-run 'mkdir -p "$E/obs"; printf "A-prime-T4a CONTROL-INCONCLUSIVE\nD-T4a M3-NOT-DEMONSTRATED-WINDOW-LIMITED\nD-T4a-M5 NOT-RUN event-gate-FAIL\nD-T4a M3-UNMEASURED\nD-T2 DRY-RUN\nD-T6 NOT-RUN\n" >"$E/obs/gates.txt"; d2_spend_check() { :; }; stop_rules; echo CONTINUES' 2>&1); has "stop_rules: CONTROL-INCONCLUSIVE, window-limited, NOT-RUN (even 'event-gate-FAIL'), M3-UNMEASURED and DRY-RUN lines do not match the FAIL rule" "CONTINUES" "$o"
newsim; o=$(L2 dry-run 'mkdir -p "$E/obs"; printf "D-T7a FAIL\n" >"$E/obs/gates.txt"; d2_spend_check() { :; }; stop_rules; echo CONTINUES' 2>&1); has "stop_rules: a 'D-T7a FAIL' line STOPs" "gating FAIL recorded (D-T7a FAIL)" "$o"; hasnt "  ...and does not continue" "CONTINUES" "$o"
newsim; o=$(L2 dry-run 'mkdir -p "$E/obs"; printf "D-T4a-M5 FAIL no-pane\n" >"$E/obs/gates.txt"; d2_spend_check() { :; }; stop_rules; echo CONTINUES' 2>&1); has "stop_rules: an M5 FAIL with a reason STOPs" "gating FAIL recorded" "$o"
evsetup2; o=$(L2 stub-exec 'd2m() { case $1 in m3) echo "{\"class\": \"unmeasured\", \"reason\": \"task-exhausted\"}" ;; *) command uv run --no-project --offline python -I "$D2_HERE/d2metrics.py" "$@" ;; esac; }; d2_progress D-T4a 1 2 3 4; gate D-T4a same auto acquired "$EV_TICKS"' 2>&1); has "task exhausted: the gate is M3-UNMEASURED, never FAIL" "M3-UNMEASURED" "$o"

echo "-- hygiene"
files=$(ls "$D"/d2/*.sh "$D"/d2/*.py "$D"/k8s/sandbox-agent.env "$T"/run.sh "$T"/stubs/* "$T"/golden/* 2>/dev/null)
n1=$(grep -E -l 'sk-ant-[A-Za-z0-9_-]{20,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.|BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{30,}|AKIA[0-9A-Z]{16}' $files 2>/dev/null | wc -l); chk "no secret-shaped strings in the D2 files" 0 "$n1"
n2=$(grep -E -n '\.(internal|lan|corp|home\.arpa)\b|\b(10\.[0-9]+\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+)\b' $files 2>/dev/null | wc -l); chk "no internal hostnames or private IPs" 0 "$n2"
chk "agent image digest equals Stage C/C4's" 2 "$(grep -c 'b70f90a6fc045d45cdef4642e00fa188c167b95a976cfac2f7fea73de9ff4f18' "$X/stage-c/stagec.sh" "$X/stage-c4/stagec4.sh" | awk -F: '{s += $2} END {print s}')"
SCB=$(command -v shellcheck || true)
if [ -n "$SCB" ]; then EXE=$(shellcheck -S error -x "$D/d2/lib-d2.sh" "$T/run.sh" "$T/stubs/kubectl" "$T/stubs/openshell" "$D/d1/staged1.sh" 2>&1); [ -z "$EXE" ] && ok "shellcheck -S error clean (D2 files, staged1.sh)" || bad "shellcheck: $(head -n 5 <<<"$EXE")"; else SKIP=$((SKIP + 1)); echo "SKIP shellcheck not on PATH"; fi
for f in "$D/d2/lib-d2.sh" "$T/run.sh"; do bash -n "$f" && ok "bash -n $(basename -- "$f")" || bad "bash -n $f"; done
EI dry-run uv run --no-project --offline python -I -m py_compile "$D/d2/d2metrics.py" "$T/stubs/agentsim.py" && ok "python compiles" || bad "python compile"
echo
echo "PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" = 0 ]
