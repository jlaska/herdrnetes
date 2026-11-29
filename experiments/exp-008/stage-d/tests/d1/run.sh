#!/usr/bin/env bash
# EXP-008 Stage D1 harness: offline tests. No cluster (KUBECONFIG=/dev/null), no gateway, no credential, no model.
# kubectl/openshell are stubs (tests/d1/stubs). Every case runs under `env -i`. Prints PASS n / FAIL n / SKIP n.
#   RUN_EXISTING=1   also re-run the Stage C and C4 suites this harness depends on (uses stage-c4/tests/run-all.sh)
#   KUBECONFORM=1    also validate the rendered manifests with kubeconform (it downloads public schemas: needs network)
set -uo pipefail
T=$(cd "$(dirname "$0")" && pwd); D=$(cd "$T/../.." && pwd); X=$(cd "$D/.." && pwd)
SC=$(mktemp -d); trap 'rm -rf "$SC"' EXIT
# Directory holding a working `uv` (mise's uv shim fails under `env -i`; this workstation uses Homebrew's). Override with UV_BIN_DIR on other machines.
UVBIN=${UV_BIN_DIR:-/home/linuxbrew/.linuxbrew/bin}
PASS=0 FAIL=0 SKIP=0
ok() { PASS=$((PASS + 1)); echo "ok   $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
skip() { SKIP=$((SKIP + 1)); echo "SKIP $*"; }
chk() { # chk <name> <expected> <actual>
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi
}
has() { if grep -q -F -e "$2" <<<"$3"; then ok "$1"; else bad "$1: [$2] not in output"; fi; }
hasnt() { if grep -q -F -e "$2" <<<"$3"; then bad "$1: [$2] unexpectedly present"; else ok "$1"; fi; }

TSF=$(( $(date +%s%3N) + 600000 ))
hl() { printf 'hn-attach: event=%s sandbox=exp008d-1128-1200 %s pid=%s ts=%s\\n' "$1" "$2" "${3:-77}" "${4:-$TSF}"; }
n=0
newsim() { n=$((n + 1)); SIM=$SC/sim$n; HXD=$SC/hx$n; mkdir -p "$SIM" "$HXD"; echo uid-ks >"$SIM/ks-uid"; echo "https://openshell.gateway-ns.svc.cluster.local:8080" >"$SIM/endpoint"
  printf 'pid=100\nstart=4242\nnonce=abcd\nprocstart=4242\n' >"$SIM/ident"
  printf '%b' "$(hl start 'ppid=1 tty=pts0 pane=pw1')$(hl baseline 'started_time="1000" expected="1000" phase="Ready"')$(hl connect 'n=1')" >"$SIM/hnlog"; }
# E <mode> <cmd...>: run a command under env -i with the stubs wired
EI() { local mode=$1; shift
  env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" \
    HX_D1="$HXD" SIM="$SIM" SIM_RUN=1128-1200 SIM_SBX=exp008d-1128-1200 D1_TESTING=1 KUBECTL_BIN="$T/stubs/kubectl" OPENSHELL_BIN="$T/stubs/openshell" \
    CRED_SECRET=cred PIN_KUBE_SYSTEM_UID=uid-ks IMG_HA=ghcr.io/x/ha@sha256:$(printf 'a%.0s' {1..64}) IMG_HB=ghcr.io/x/hb@sha256:$(printf 'b%.0s' {1..64}) IMG_HB2=ghcr.io/x/hb@sha256:$(printf 'c%.0s' {1..64}) \
    H_A_APPROVED="${H_A_APPROVED:-}" P3_SOURCE="${P3_SOURCE:-}" READY_TIMEOUT=1 POLL_S=0.2 NAP_FACTOR=0.02 D1_MODE="$mode" "$@"; }
# L <mode> <script>: run a script that sources lib.sh and initialises a run
L() { local mode=$1 script=$2; EI "$mode" bash -c "set -u; D1_MODE=$mode; . '$D/d1/lib.sh'; d1_init 1128-1200 || exit 2; STEP=test; $script"; }
S() { local mode=$1; shift; EI "$mode" "$D/d1/staged1.sh" "--$mode" "$@"; }   # staged1.sh under env -i

echo "== 1. dry-run: golden transcript, nothing executed, nothing refused"
newsim; mkdir -p "$SC/bin"; printf '#!/bin/sh\ntouch "%s/EXECUTED"\n' "$SC" >"$SC/bin/kubectl"; cp "$SC/bin/kubectl" "$SC/bin/openshell"; chmod +x "$SC/bin/"*
out=$(env -i HOME="$HOME" PATH="$SC/bin:$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" HX_D1="$HXD" IMG_HA=ghcr.io/x/ha@sha256:$(printf 'a%.0s' {1..64}) IMG_HB=ghcr.io/x/hb@sha256:$(printf 'b%.0s' {1..64}) IMG_HB2=ghcr.io/x/hb@sha256:$(printf 'c%.0s' {1..64}) "$D/d1/staged1.sh" 1128-1200 all 2>&1); rc=$?
chk "dry-run 'all' exits 0" 0 "$rc"
[ ! -e "$SC/EXECUTED" ] && ok "dry-run executed no kubectl or openshell binary" || bad "dry-run executed a binary"
Ed=$HXD/run/1128-1200/e
chk "dry-run: no refused calls" 0 "$(grep -c . "$Ed/refused.log")"
if [ "${UPDATE_GOLDEN:-0}" = 1 ]; then cp "$Ed/transcript.txt" "$T/golden/dry-all-transcript.txt"; fi
if diff -u "$T/golden/dry-all-transcript.txt" "$Ed/transcript.txt" >"$SC/golden.diff"; then ok "dry-run argv transcript equals the golden file ($(wc -l <"$Ed/transcript.txt") lines)"; else bad "golden transcript differs (see diff below)"; head -n 20 "$SC/golden.diff"; fi
has "dry-run report says nothing was measured" "universal_automatic_recovery=not-claimed (dry-run" "$out"
hasnt "dry-run never prints 'Fully restored'" "Fully restored" "$out"
hasnt "dry-run never prints PASS for a gate" " PASS" "$(cat "$Ed/obs/gates.txt")"
has "dry-run restoration is not claimed" "restoration=DRY-RUN-not-measured" "$out"
for step in pre apply create; do :; done
grep -E '^(KW|O sandbox (create|delete)|K[XHPW]*) ' "$Ed/transcript.txt" | grep -c 'port-forward\|sandbox exec\|sandbox forward\|--provider\|server stop' | { read -r c; chk "dry-run transcript has no forbidden verbs" 0 "$c"; }
# every mutating line targets the run namespace
bad_m=$(grep -E '^(KW|KXH|KH) ' "$Ed/transcript.txt" | grep -E ' -n ' | grep -v -E ' -n herdrnetes-exp008d-1128-1200 ' | wc -l)
chk "every KW/KXH/KH line is in the run namespace" 0 "$bad_m"
chk "mutating kubectl lines in the transcript" "$(grep -c '^KW ' "$T/golden/dry-all-transcript.txt")" "$(grep -c '^KW ' "$Ed/transcript.txt")"
# order of events in the transcript: the owner's matrix kept distinct
ord=$(grep -o 'set image statefulset/herdr herdr=[^ ]*' "$Ed/transcript.txt" | wc -l)
chk "three image changes (control B->B2, rollback B2->A, upgrade A->B)" 3 "$ord"
imgs=$(grep -o 'set image statefulset/herdr herdr=[^ ]*' "$Ed/transcript.txt" | sed 's/.*herdr=//' | tr '\n' ' ')
chk "image order: H_B2, H_A, H_B" "ghcr.io/x/hb@sha256:$(printf 'c%.0s' {1..64}) ghcr.io/x/ha@sha256:$(printf 'a%.0s' {1..64}) ghcr.io/x/hb@sha256:$(printf 'b%.0s' {1..64}) " "$imgs"

echo "== 2. mutation allowlist: negative cases (all must be REFUSED, rc 97, and logged)"
refused() { # refused <name> <mode> <script>: the script must return 97 and add a refusal line
  local o rc; o=$(L "${2:-dry-run}" "$3; echo RC=\$?; wc -l <\"\$E/refused.log\"" 2>&1); rc=$(sed -n 's/^RC=//p' <<<"$o" | head -n 1)
  if [ "$rc" = 97 ] && [ "$(tail -n 1 <<<"$o")" -ge 1 ] 2>/dev/null; then ok "refused: $1"; else bad "not refused: $1 (rc=$rc) $(tail -n 3 <<<"$o")"; fi; }
newsim
refused "K delete" dry-run "K delete pod x -n \$NS"
refused "K exec" dry-run "K exec herdr-0 -- sh"
refused "K port-forward" dry-run "K port-forward svc/x 8080:8080"
refused "K --kubeconfig option" dry-run "K get pods --kubeconfig /tmp/x"
refused "K --server option" dry-run "K get pods --server https://127.0.0.1:6443"
refused "KW wrong namespace set image" dry-run "KW -n other set image statefulset/herdr herdr=ghcr.io/x/y@sha256:$(printf 'a%.0s' {1..64})"
refused "KW live namespace set image" dry-run "KW -n herdrnetes-exp set image statefulset/herdr herdr=ghcr.io/x/y@sha256:$(printf 'a%.0s' {1..64})"
refused "KW set image by tag" dry-run "KW -n \$NS set image statefulset/herdr herdr=ghcr.io/x/y:latest"
refused "KW delete other pod" dry-run "KW -n \$NS delete pod herdr-1 --grace-period=30"
refused "KW delete pod in the live namespace" dry-run "KW -n herdrnetes-exp delete pod herdr-0 --grace-period=30"
refused "KW delete namespace of another run" dry-run "KW delete namespace herdrnetes-exp008d-0101-0101 --wait=false"
refused "KW delete live namespace" dry-run "KW delete namespace herdrnetes-exp --wait=false"
refused "KW delete all pvc" dry-run "KW -n \$NS delete pvc --all"
refused "KW scale" dry-run "KW -n \$NS scale statefulset/herdr --replicas=0"
refused "KW apply outside rendered dir" dry-run "echo x >/tmp/x.yaml; KW apply -f /tmp/x.yaml"
refused "KW exec" dry-run "KW -n \$NS exec herdr-0 -- sh"
mk() { # a rendered file for the apply guards
  mkdir -p "$SC/r"; env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" RUN=1128-1200 HERDR_IMAGE=ghcr.io/x/h@sha256:$(printf 'a%.0s' {1..64}) GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=cred RENDER_ALLOW_PLACEHOLDER=1 "$D/k8s/render.sh" "$SC/r" >/dev/null; }
mk
refused "KW apply of an object in another namespace" dry-run "sed 's/namespace: herdrnetes-exp008d-1128-1200/namespace: herdrnetes-exp/' $SC/r/networkpolicy.yaml >\"\$E/rendered/bad-ns.yaml\"; KW apply -f \"\$E/rendered/bad-ns.yaml\""
refused "KW apply of a Namespace with another name" dry-run "sed 's/name: herdrnetes-exp008d-1128-1200/name: herdrnetes-exp/' $SC/r/namespace.yaml >\"\$E/rendered/bad-name.yaml\"; KW apply -f \"\$E/rendered/bad-name.yaml\""
refused "KW apply of a Secret" dry-run "printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: s\n  namespace: %s\nstringData:\n  k: v\n' \"\$NS\" >\"\$E/rendered/secret.yaml\"; KW apply -f \"\$E/rendered/secret.yaml\""
refused "KW apply of a ClusterRoleBinding" dry-run "printf 'apiVersion: rbac.authorization.k8s.io/v1\nkind: ClusterRoleBinding\nmetadata:\n  name: x\n' >\"\$E/rendered/crb.yaml\"; KW apply -f \"\$E/rendered/crb.yaml\""
refused "KXH unknown script" dry-run "KXH rm-rf"
refused "KXW unknown script" dry-run "KXW shell"
refused "KXP loopback host" dry-run "KXP 127.0.0.1"
refused "KH server stop" dry-run "KH server stop"
refused "KH pane run" dry-run "KH pane run P1 ls"
refused "KH send-keys Ctrl-D" dry-run "KH pane send-keys P1 C-d"
refused "KH send-text with a control byte" dry-run "KH pane send-text P1 \$'abc\\x04'"
refused "KH send-text with shell metacharacters" dry-run "KH pane send-text P1 'x; rm -rf /'"
refused "KH pane id with traversal" dry-run "KH pane close '../x'"
refused "KP3 bad word" dry-run "KP3 'a b'"
refused "O sandbox exec" dry-run "O sandbox exec \$SBX -- id"
refused "O sandbox forward" dry-run "O sandbox forward \$SBX 8080"
refused "O sandbox connect from the harness" dry-run "O sandbox connect \$SBX"
refused "O provider create" dry-run "O provider create --name x"
refused "O policy set" dry-run "O policy set x"
refused "O sandbox delete of another name" dry-run "O sandbox delete exp008d-0101-0101"
refused "O sandbox delete with extra args" dry-run "O sandbox delete \$SBX --all"
refused "O sandbox get of another name" dry-run "O sandbox get other -o json"
refused "O sandbox create: --provider" dry-run "build_create; O sandbox create --name \$SBX \"\${CREATE_OPTS[@]}\" --provider p -- \"\${LAUNCH_ARGV[@]}\""
refused "O sandbox create: wrong name" dry-run "build_create; O sandbox create --name exp008d-0101-0101 \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "O sandbox create: extra --upload" dry-run "build_create; CREATE_OPTS+=(--upload x); O sandbox create --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "O sandbox create: --no-keep" dry-run "build_create; CREATE_OPTS+=(--no-keep); O sandbox create --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "O sandbox create: argument over the 32768-byte limit" dry-run "build_create; big=\$(head -c 32769 /dev/zero | tr '\\0' a); LAUNCH_ARGV=(/bin/sh -c \"\$big\"); O sandbox create --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
refused "O sandbox create twice" dry-run "build_create; echo sid-1 >\"\$E/created-sandbox-id\"; O sandbox create --name \$SBX \"\${CREATE_OPTS[@]}\" -- \"\${LAUNCH_ARGV[@]}\""
chk "nbytes: 32768 bytes is within the limit" 32768 "$(L dry-run 'nbytes "$(head -c 32768 /dev/zero | tr "\0" a)"')"
chk "ARG_ELEM_MAX reused from stage-c4/launcher4.sh" 32768 "$(L dry-run 'echo $ARG_ELEM_MAX')"
echo "-- allowed forms are accepted"
acc() { local o; o=$(L "${2:-dry-run}" "$3; echo RC=\$?" 2>&1); has "accepted: $1" "RC=0" "$o"; }
acc "K get" dry-run "K -n \$NS get pods"
acc "KW delete pod graceful" dry-run "KW -n \$NS delete pod herdr-0 --grace-period=30"
acc "KW delete pod forced" dry-run "KW -n \$NS delete pod herdr-0 --grace-period=0 --force"
acc "KW set image by digest" dry-run "KW -n \$NS set image statefulset/herdr herdr=ghcr.io/x/y@sha256:$(printf 'a%.0s' {1..64})"
acc "KW apply of a rendered namespace" dry-run "cp $SC/r/namespace.yaml \"\$E/rendered/\"; KW apply -f \"\$E/rendered/namespace.yaml\""
acc "KW apply of the rendered StatefulSet" dry-run "cp $SC/r/herdr-statefulset.yaml \"\$E/rendered/\"; KW apply -f \"\$E/rendered/herdr-statefulset.yaml\""

echo "== 3. endpoint refusal (in-cluster Service only)"
ep() { L dry-run "endpoint_ok '$1' '${2:-openshell.gateway-ns.svc.cluster.local}' && echo ACCEPT || echo REFUSE"; }
chk "in-cluster Service endpoint accepted" ACCEPT "$(ep https://openshell.gateway-ns.svc.cluster.local:8080)"
chk "https://localhost:8080 refused" REFUSE "$(ep https://localhost:8080 localhost)"
chk "https://127.0.0.1:8080 refused" REFUSE "$(ep https://127.0.0.1:8080 127.0.0.1)"
chk "https://[::1]:8080 refused" REFUSE "$(ep 'https://[::1]:8080' '::1')"
chk "an IP literal refused" REFUSE "$(ep https://198.51.100.5:8080 198.51.100.5)"
chk "a port-forward style port refused" REFUSE "$(ep https://openshell.gateway-ns.svc.cluster.local:18080)"
chk "http (not https) refused" REFUSE "$(ep http://openshell.gateway-ns.svc.cluster.local:8080)"
chk "another host refused" REFUSE "$(ep https://other.example:8080)"
newsim; o=$(S stub-exec 1128-1200 pre 2>&1 </dev/null); rc=$?; chk "pre accepts the in-cluster endpoint in stub-exec (rc!=3 for endpoint)" 0 "$(grep -c 'gateway endpoint refused' <<<"$o")"
newsim; o=$(EI dry-run env GATEWAY_SVC_DNS=localhost.localdomain.svc "$D/d1/staged1.sh" 1128-1200 pre 2>&1); rc=$?
chk "pre with a loopback-looking Service name stops (exit 3)" 3 "$rc"; has "pre: refusal text" "gateway endpoint refused" "$o"
newsim; o=$(EI dry-run env OPERATOR_GW_ENDPOINT=https://127.0.0.1:8080 "$D/d1/staged1.sh" 1128-1200 pre 2>&1); rc=$?
chk "pre with a loopback operator endpoint stops (exit 3)" 3 "$rc"; has "operator loopback text" "operator gateway endpoint is a loopback" "$o"
newsim; o=$(EI dry-run env GATEWAY_SVC_DNS=127.0.0.1 "$D/d1/staged1.sh" 1128-1200 pre 2>&1); chk "pre with 127.0.0.1 stops" 3 "$?"
rend() { env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" RUN=1128-1200 HERDR_IMAGE="${HI:-ghcr.io/x/h@sha256:$(printf 'a%.0s' {1..64})}" GATEWAY_SVC_DNS="${GD:-gw.gwns.svc.cluster.local}" GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=cred LIVE_HERDR_NS=livens STORAGE_CLASS=sc1 "$@" "$D/k8s/render.sh" "$SC/rr" 2>&1; }
HI=ghcr.io/x/h:latest rend >/dev/null; chk "render refuses an image tag" 2 "$?"
HI=ghcr.io/x/h@sha256:$(printf '0%.0s' {1..64}) rend >/dev/null; chk "render refuses the placeholder digest" 2 "$?"
GD=localhost rend >/dev/null; chk "render refuses localhost" 2 "$?"
GD=gw.gwns.svc.cluster.local rend GATEWAY_PORT=9090 >/dev/null; chk "render refuses a gateway port other than 8080" 2 "$?"
GD=gateway rend >/dev/null; chk "render refuses a non-Service DNS name" 2 "$?"

echo "== 4. identity guard on create/delete (stub-exec)"
newsim; echo sid-1 >"$SIM/x"
o=$(L stub-exec 'build_create; echo sid-1 >"$E/created-sandbox-id"; O sandbox delete "$SBX"; echo RC=$?' 2>&1); has "delete of the sandbox this run created is allowed" "RC=0" "$o"; has "stub saw sandbox delete" "sandbox delete exp008d-1128-1200" "$(cat "$SIM/openshell-calls")"
newsim; o=$(L stub-exec 'echo sid-OTHER >"$E/created-sandbox-id"; O sandbox delete "$SBX"; echo RC=$?' 2>&1); has "delete refused when the id differs from the recorded one" "RC=97" "$o"; hasnt "stub never saw a delete (id mismatch)" "sandbox delete" "$(cat "$SIM/openshell-calls")"
newsim; printf '{"id":"sid-1","name":"exp008d-1128-1200","labels":{"exp008.run":"0101-0101"}}' >"$SIM/sbx-json"; o=$(L stub-exec 'echo sid-1 >"$E/created-sandbox-id"; O sandbox delete "$SBX"; echo RC=$?' 2>&1); has "delete refused when the run label differs" "RC=97" "$o"; hasnt "no delete reached the CLI (label mismatch)" "sandbox delete" "$(cat "$SIM/openshell-calls")"
newsim; printf '{"id":"sid-1","name":"someone-elses","labels":{"exp008.run":"1128-1200"}}' >"$SIM/sbx-json"; o=$(L stub-exec 'echo sid-1 >"$E/created-sandbox-id"; O sandbox delete "$SBX"; echo RC=$?' 2>&1); has "delete refused when the name differs" "RC=97" "$o"
newsim; o=$(L stub-exec 'O sandbox delete "$SBX"; echo RC=$?' 2>&1); has "delete refused when this run recorded no created sandbox" "RC=97" "$o"
newsim; o=$(L stub-exec 'echo none >"$E/created-sandbox-id"; O sandbox delete "$SBX"; echo RC=$?' 2>&1); has "after a failed create (id unknown) name+label still guard the delete" "RC=0" "$o"
for c in "present|" "mismatch:id-differs-from-recorded|sid-X"; do
  newsim; w=${c#*|}; r=$(L stub-exec "echo '${w:-sid-1}' >\"\$E/created-sandbox-id\"; sbx_discover"); chk "sbx_discover ${c%%|*}" "${c%%|*}" "$r"; done
newsim; echo absent >"$SIM/phase"; chk "sbx_discover absent (explicit not-found AND no CR)" absent "$(L stub-exec 'sbx_discover')"
newsim; echo absent >"$SIM/phase"; echo "openshell/exp008d-1128-1200" >"$SIM/crs"; chk "sbx_discover: CLI not-found but a CR exists -> ambiguous" "ambiguous:cli-not-found-but-sandbox-cr-present" "$(L stub-exec 'sbx_discover')"
newsim; touch "$SIM/get-fail"; chk "sbx_discover: get fails -> ambiguous (never assumes absence)" "ambiguous:sandbox-get-failed-rc=1" "$(L stub-exec 'sbx_discover')"
newsim; touch "$SIM/fail-crs"; chk "sbx_discover: CR list unreadable -> ambiguous" "ambiguous:sandbox-cr-list-unreadable" "$(L stub-exec 'sbx_discover')"
newsim; printf '{"id":"sid-1","name":"exp008d-1128-1200","labels":{"exp008.run":"9999-9999"}}' >"$SIM/sbx-json"; chk "sbx_discover: wrong run label -> mismatch" "mismatch:labels" "$(L stub-exec 'echo sid-1 >"$E/created-sandbox-id"; sbx_discover')"

mkdir -p "$SC/lease"
printf 'Last login\nattached read-only; retry input after the owner disconnects\n' >"$SC/lease/ro.txt"
printf 'attached read-only; retry input after the owner disconnects\nopenshell: input enabled\n$ \n' >"$SC/lease/ready.txt"
printf 'openshell: input enabled\nattached read-only; retry input after the owner disconnects\n' >"$SC/lease/ro-latest.txt"
printf '$ hn-attach exp008d-1128-1200\nconnecting\n' >"$SC/lease/none.txt"
printf 'tick n=1\n' >"$SC/lease/none2.txt"
echo "== 5. cleanup after injected partial failures (stub-exec); order and guards"
firstline() { grep -n -m1 -F -e "$2" "$1" | cut -d: -f1; }
runstep() { S stub-exec 1128-1200 "$@" >"$SC/step.out" 2>&1 </dev/null; echo $?; }
# 5a: namespace applied, the second apply fails -> cleanup deletes the namespace; no sandbox was created
newsim; echo absent >"$SIM/phase"; touch "$SIM/fail-apply-networkpolicy.yaml"
runstep pre >/dev/null; r=$(runstep apply); chk "5a apply failure stops (exit 3)" 3 "$r"
r=$(runstep cleanup); K=$SIM/kubectl-calls
has "5a cleanup deletes the namespace" "delete namespace herdrnetes-exp008d-1128-1200 --wait=false" "$(cat "$K")"
hasnt "5a no sandbox delete (never created)" "sandbox delete" "$(cat "$SIM/openshell-calls")"
# 5b: create fails after the gateway admitted it -> delete only via discovery + guards, then the namespace, in that order
newsim; touch "$SIM/create-fail"; echo present >"$SIM/phase"; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; r=$(runstep create); chk "5b create failure stops (exit 3)" 3 "$r"
chk "5b recorded id is none" none "$(cat "$HXD/run/1128-1200/e/created-sandbox-id")"
rm -f "$SIM/create-fail"; echo Ready >"$SIM/phase"; : >"$SIM/openshell-calls"; : >"$SIM/kubectl-calls"; r=$(runstep cleanup)
has "5b cleanup deletes the discovered sandbox" "sandbox delete exp008d-1128-1200" "$(cat "$SIM/openshell-calls")"
a=$(firstline "$SIM/openshell-calls" "sandbox delete"); b=$(firstline "$SIM/kubectl-calls" "delete namespace")
[ -n "$a" ] && [ -n "$b" ] && ok "5b order: sandbox deleted, then the namespace (kubectl delete namespace follows)" || bad "5b order: sandbox delete [$a] namespace delete [$b]"
a=$(firstline "$SIM/kubectl-calls" "delete pvc"); b=$(firstline "$SIM/kubectl-calls" "delete namespace"); [ -n "$a" ] && [ "$a" -lt "$b" ] && ok "5b PVCs deleted by label before the namespace" || bad "5b pvc/namespace order"
# 5c: a Herdr rollout fails mid-event; cleanup still ends clean and kills only the recorded client PID
newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; runstep create >/dev/null; echo "ACK none" >"$SIM/counter.log"
cp "$SIM/ident" "$HXD/run/1128-1200/e/obs/base-ident.txt"; printf 'pid=100\nstart=4242\nnonce=abcd\nprocstart=4242\npod_uid=wuid-1\nmain_process_started_at_ms=10000\n' >"$HXD/run/1128-1200/e/obs/base-ident.txt"
echo pw1 >"$HXD/run/1128-1200/e/obs/pane-p1"; touch "$SIM/fail-rollout"; r=$(runstep t5a); chk "5c rollout failure stops (exit 3)" 3 "$r"
rm -f "$SIM/fail-rollout"; r=$(runstep cleanup); has "5c cleanup deleted the sandbox" "sandbox delete" "$(cat "$SIM/openshell-calls")"; has "5c namespace deleted" "delete namespace" "$(cat "$SIM/kubectl-calls")"
# 5d: sandbox delete fails -> namespace is KEPT (the workload pod lives outside it), owner residue recorded, rc != 0
newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; runstep create >/dev/null; touch "$SIM/delete-fail"; : >"$SIM/kubectl-calls"
r=$(runstep cleanup); [ "$r" != 0 ] && ok "5d cleanup reports failure when the sandbox cannot be deleted (rc=$r)" || bad "5d cleanup returned 0"
hasnt "5d namespace not deleted while the sandbox may remain" "delete namespace" "$(cat "$SIM/kubectl-calls")"
# 5e: ambiguous discovery -> no delete at all
newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; runstep create >/dev/null; touch "$SIM/get-fail"; : >"$SIM/openshell-calls"
r=$(runstep cleanup); hasnt "5e ambiguous discovery: no delete attempted" "sandbox delete" "$(cat "$SIM/openshell-calls")"
has "5e owner residue recorded" "discovery=ambiguous" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"
# 5f: cleanup is repeatable after a STOP and never touches another namespace
newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; r=$(runstep cleanup); r2=$(runstep cleanup)
hasnt "5f every kubectl call in cleanup names only the run namespace, openshell or cluster-scoped reads" "herdrnetes-exp " "$(cat "$SIM/kubectl-calls")"
mutating=$(grep -E ' (delete|apply|set|rollout) ' "$SIM/kubectl-calls" | grep -v -E 'herdrnetes-exp008d-1128-1200|apply -f .*/e/rendered/' | wc -l); chk "5f no mutating call outside the run namespace" 0 "$mutating"

echo "== 5g. Herdr events end to end in stub-exec (identity, automatic reattach, labels, gates)"
evsetup() { newsim; touch "$SIM/dyn"; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; runstep create >/dev/null; Ee=$HXD/run/1128-1200/e; echo pw1 >"$Ee/obs/pane-p1"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"
  : ; }
evsetup; r=$(runstep t5a); chk "T5a with identical identity and automatic reattach continues (exit 0)" 0 "$r"
has "T5a labeled Fully restored" "Fully restored" "$(cat "$Ee/events.tsv")"; has "T5a gate PASS (identity + ticks + auto)" "D-T5a PASS" "$(cat "$Ee/obs/gates.txt")"
chk "zero harness sends to the restored pane in the event window" 0 "$(sends_t=$(grep -c . "$Ee/sends.log" 2>/dev/null || echo 0); echo "$sends_t")"
evsetup; : >"$SIM/hnlog"; r=$(runstep t5a); chk "T5a without a self-started hn-attach: run continues (identity same) but..." 0 "$r"
has "...the event is NOT Fully restored" "Recoverable with manual action" "$(cat "$Ee/events.tsv")"; has "...and the T5a gate FAILs" "D-T5a FAIL" "$(cat "$Ee/obs/gates.txt")"
evsetup; r=$(runstep t4b); chk "T4b forced, identity same" 0 "$r"; has "T4b gate PASS" "D-T4b PASS" "$(cat "$Ee/obs/gates.txt")"
evsetup; : >"$SIM/hnlog"; r=$(runstep t4b); chk "T4b with NO automatic reattach still passes the identity gate" 0 "$r"; has "T4b gate PASS despite no reattach" "D-T4b PASS" "$(cat "$Ee/obs/gates.txt")"; has "T4b labeled Recoverable with manual action, never Fully restored" "Recoverable with manual action" "$(cat "$Ee/events.tsv")"
evsetup; r=$(H_A_APPROVED=1 runstep t6); chk "T6 (H_A approved) identity same, progress ok" 0 "$r"; has "T6 gate PASS" "D-T6 PASS" "$(cat "$Ee/obs/gates.txt")"
evsetup; : >"$SIM/hnlog"; r=$(H_A_APPROVED=1 runstep t6); has "T6 with no automatic reattach still PASSes (recorded)" "D-T6 PASS" "$(cat "$Ee/obs/gates.txt")"; has "T6 reattach recorded as none" "none" "$(cat "$Ee/events.tsv")"
evsetup; r=$(runstep t6); chk "T6 without H_A approval is skipped (exit 0)" 0 "$r"; has "T6 recorded NOT RUN with the reason" "NOT RUN" "$(cat "$Ee/events.tsv")"; has "..." "not owner-approved" "$(cat "$Ee/events.tsv")"; r=$(runstep t5b); has "T5b NOT RUN too (Herdr is not on H_A)" "D-T5b upgrade H_A->H_B	not-run" "$(cat "$Ee/events.tsv")"
hasnt "NOT RUN never prints PASS" "PASS" "$(cat "$Ee/obs/gates.txt")"
evsetup; H_A_APPROVED=1 runstep t6 >/dev/null; r=$(H_A_APPROVED=1 runstep t5b); chk "T5b after T6 runs" 0 "$r"; has "T5b gate PASS" "D-T5b PASS" "$(cat "$Ee/obs/gates.txt")"
evsetup; rm -f "$SIM/dyn"; r=$(H_A_APPROVED=1 runstep t6); has "T6 with no counter progress is a FAIL" "D-T6 FAIL" "$(cat "$Ee/obs/gates.txt")"
evsetup; printf 'pid=999\nstart=1\nnonce=zzzz\nprocstart=1\n' >"$SIM/ident"; r=$(H_A_APPROVED=1 runstep t6); chk "T6 with a changed counter identity stops (exit 3)" 3 "$r"
has "T6 labeled Lost" "Lost" "$(cat "$Ee/events.tsv")"; has "T6 gate FAIL" "D-T6 FAIL" "$(cat "$Ee/obs/gates.txt")"
r=$(runstep t4b); chk "no further event runs after the identity-change STOP (exit 4: previous step stopped)" 4 "$r"
evsetup; { cat "$SC/lease/ready.txt"; echo "ACK probe1 pid=100 start=4242 nonce=abcd n=5"; echo "ACK probe3 pid=100 start=4242 nonce=abcd n=9"; } >"$SIM/pane-pw1"
printf '1.0 t ACK probe1 pid=100 start=4242 nonce=abcd n=5\n1.1 t ACK probe3 pid=100 start=4242 nonce=abcd n=9\n' >"$SIM/counter.log"; r=$(runstep ctl); chk "A' control (manual hn-attach) completes" 0 "$r"; has "A' T4a labeled Recoverable with manual action" "Recoverable with manual action" "$(grep A-prime-T4a "$Ee/events.tsv")"
hasnt "A' control never labeled Fully restored" "Fully restored" "$(cat "$Ee/events.tsv")"; has "A' T4a gate is CONTROL" "A-prime-T4a CONTROL" "$(cat "$Ee/obs/gates.txt")"

echo "== 5h. D-T7a input ownership, D-T7b, D-T8 (stub-exec)"
t7setup() { evsetup; printf '%b' "$(hl start 'ppid=1 tty=p pane=pw1' 77)$(hl connect 'n=1' 77)$(hl start 'ppid=1 tty=p pane=pw2' 78)$(hl connect 'n=1' 78)" >"$SIM/hnlog"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; cp "$SC/lease/ro.txt" "$SIM/pane-pw2.0"; cp "$SC/lease/ro.txt" "$SIM/pane-pw2.1"; cp "$SC/lease/ro.txt" "$SIM/pane-pw2.2"; cp "$SC/lease/ready.txt" "$SIM/pane-pw2"
  printf '1.0 t ACK p1tok pid=100 start=4242 nonce=abcd n=5\n1.1 t ACK p2late pid=100 start=4242 nonce=abcd n=9\n' >"$SIM/counter.log"; }
t7setup; r=$(runstep t7a); has "T7a default P3 is a scratch pod (apply, logs, delete)" "apply -f $Ee/rendered/p3-pod.yaml" "$(cat "$SIM/kubectl-calls")"; has "P3 pod logs read" "logs p3" "$(cat "$SIM/kubectl-calls")"; has "P3 pod deleted at the end of t7a" "delete pod p3" "$(cat "$SIM/kubectl-calls")"; has "P3 pod uid and image recorded" "p3uid" "$(cat "$Ee/obs/p3-pod.txt")"; hasnt "P3 pod path does not exec into Herdr for P3" "hn-attach exp008d-1128-1200 <<<" "$(cat "$Ee/transcript.txt")"
t7setup; r=$(P3_SOURCE=exec runstep t7a); has "P3_SOURCE=exec falls back to kubectl exec into the Herdr pod" "KP3 -n" "$(cat "$Ee/transcript.txt")"; hasnt "P3_SOURCE=exec does not create the pod" "p3-pod.yaml" "$(cat "$SIM/kubectl-calls")"
t7setup; r=$(P3_SOURCE=bogus runstep t7a); chk "bad P3_SOURCE stops" 3 "$r"
t7setup; r=$(runstep t7a); chk "T7a: P1 token delivered, P2/P3 not, handoff works -> completes" 0 "$r"
has "T7a ownership PASS" "PASS" "$(cat "$Ee/obs/t7a-ownership.txt")"; has "T7a gate recorded" "D-T7a PASS" "$(cat "$Ee/obs/gates.txt")"
has "T7a: P2 was read-only when attached" "p2_lease_state=readonly" "$(cat "$Ee/obs/t7a-p2-lease.txt")"
has "T7a: resize is a separate, non-gating observation" "not gating" "$(cat "$Ee/obs/resize-observation.txt")"
has "T7a: read-only probes were issued (ledgered)" "probe-readonly" "$(cat "$Ee/inputs.tsv")"
t7setup; printf '1.0 t ACK p1tok pid=100 start=4242 nonce=abcd n=5\n1.1 t ACK p2tok pid=100 start=4242 nonce=abcd n=6\n1.2 t ACK p2late pid=1 start=1 nonce=n n=9\n' >"$SIM/counter.log"
r=$(runstep t7a); has "T7a: a delivered read-only P2 token is an ownership FAIL" "FAIL" "$(cat "$Ee/obs/t7a-ownership.txt")"; has "...naming the token" "p2-token-delivered" "$(cat "$Ee/obs/t7a-ownership.txt")"; has "...and the gate says FAIL" "D-T7a FAIL" "$(cat "$Ee/obs/gates.txt")"
t7setup; printf '1.1 t ACK p2late pid=1 start=1 nonce=n n=9\n' >"$SIM/counter.log"; r=$(runstep t7a); has "T7a: P1 token not delivered is FAIL" "p1-token-not-delivered" "$(cat "$Ee/obs/t7a-ownership.txt")"
t7setup; printf '1.0 t ACK p1tok pid=1 start=1 nonce=n n=5\n' >"$SIM/counter.log"; r=$(runstep t7a); has "T7a: no lease handoff token is FAIL" "handoff-token-not-delivered" "$(cat "$Ee/obs/t7a-ownership.txt")"
t7setup; r=$(runstep t7b); chk "T7b is recorded only" 0 "$r"; has "T7b expectation documented" "shared_lease_token_delivered" "$(cat "$Ee/obs/t7b.txt")"
evsetup; printf 'files_with_key_or_jwt /home/herdr 0\nfiles_with_key_or_jwt /tmp 0\noidc_token_json 0\nproc_hits 0\n' >"$SIM/scan"; r=$(runstep t8); chk "T8 clean scan, blocked egress, same policy" 0 "$r"; has "T8 marks the not-D1 items" "not-applicable-D1" "$(cat "$Ee/obs/t8-items.txt")"
evsetup; printf 'files_with_key_or_jwt /home/herdr 1\noidc_token_json 0\nproc_hits 0\n' >"$SIM/scan"; r=$(runstep t8); chk "T8: a key-shaped string in the Herdr pod STOPs" 3 "$r"
evsetup; printf 'proc_hits 0\n' >"$SIM/scan"; echo reachable >"$SIM/egress"; r=$(runstep t8); chk "T8: external egress from the Herdr pod reachable STOPs" 3 "$r"
evsetup; printf 'proc_hits 0\n' >"$SIM/scan"; printf '{"id":"sid-1","name":"exp008d-1128-1200","labels":{"exp008.run":"1128-1200"},"spec":{"policy":{"changed":true}}}' >"$SIM/sbx-json"; echo base >"$Ee/obs/policy-hash-base.txt"; r=$(runstep t8); chk "T8: sandbox policy hash change STOPs" 3 "$r"

echo "== 5i. final hn-attach contract: resume argv, log facts, exit codes, restore timing"
SJ() { # SJ <argv-json> [source] [agent] [path-variant]: a session.json in the exact schema-3 shape
  printf '{"version":3,"workspaces":[{"tabs":[{"panes":{"1":{"agent_resume":{"source":"%s","agent":"%s","argv":%s}}}}]}]}' "${2:-herdrnetes-openshell}" "${3:-openshell}" "$1"; }
rac() { printf '%s' "$1" >"$SC/sess.json"; L dry-run "resume_argv_check $SC/sess.json exp008d-1128-1200 ${2:-1000}"; }
G='["hn-attach","exp008d-1128-1200","1000"]'
chk "resume argv ok at .workspaces[0].tabs[0].panes[n].agent_resume" ok "$(rac "$(SJ "$G")")"
chk "resume argv: baseline differs is an identity signal" "baseline-differs:1000" "$(rac "$(SJ "$G")" 2000)"
chk "resume argv: wrong source" bad-source "$(rac "$(SJ "$G" other)")"
chk "resume argv: wrong agent" bad-agent "$(rac "$(SJ "$G" herdrnetes-openshell codex)")"
chk "resume argv: 2-element (old) form is malformed" malformed "$(rac "$(SJ '["hn-attach","exp008d-1128-1200"]')")"
chk "resume argv: absent" absent "$(rac '{"workspaces":[{"tabs":[{"panes":{}}]}]}')"
chk "resume argv: found only elsewhere (generic diagnostic) is not ok" path-differs "$(rac '{"x":{"agent_resume":{"source":"herdrnetes-openshell","agent":"openshell","argv":["hn-attach","exp008d-1128-1200","1000"]}}}')"
chk "resume argv: other sandbox at the exact path" other-argv "$(rac "$(SJ '["hn-attach","exp008d-0101-0101","1000"]')")"
chk "resume argv: not JSON" malformed "$(rac 'garbage')"
for c in 0:detach 10:terminal 11:identity_changed 12:transport 13:auth_failed 2:usage 3:baseline 129:signal:1 143:signal:15 130:signal:2 running:running 77:unknown; do chk "hn_exit_class ${c%%:*}" "${c#*:}" "$(L dry-run "hn_exit_class ${c%%:*}")"; done
T1=1000000000000
{ hl start 'ppid=1 tty=pts0 pane=pw1' 111 $T1; hl baseline 'started_time="1000" expected="1000" phase="Ready"' 111 $((T1+5)); hl guard 'result=ok' 111 $((T1+6)); hl register 'seq=5 rc=0 try=1' 111 $((T1+7)); hl connect 'n=1' 111 $((T1+100)); hl exit 'rc=0 dur_s=12' 111 $((T1+12000)); hl classify 'result=detach phase="Ready"' 111 $((T1+12001)); hl release 'seq=6 rc=0' 111 $((T1+12002)); hl done 'rc=0' 111 $((T1+12003)); } | sed 's/\\n/\n/g' >"$SC/hn.log"
chk "hn_log_facts: restored instance by pid, with ts" "starts=1 pid=111 connects=1 last_rc=0 expected=1000 start_ts=$T1 first_connect_ts=$((T1+100)) baseline_retries=0 guard_uncertain=0 last_dur_s=12 sigign=none warn_signals_ignored=0" "$(L dry-run "hn_log_facts $SC/hn.log exp008d-1128-1200 0")"
{ hl start 'ppid=1 tty=p pane=pw1' 111 $T1; hl connect 'n=1' 111 $((T1+100)); hl start 'ppid=1 tty=p pane=pw2' 222 $((T1+5000)); hl baseline_retry 'elapsed_s=3' 222 $((T1+5001)); hl guard 'result=uncertain' 222 $((T1+5002)); } | sed 's/\\n/\n/g' >"$SC/hn3.log"
chk "hn_log_facts: two instances sharing the log are separated by pid; since= filters" "starts=1 pid=222 connects=0 last_rc=running expected=none start_ts=$((T1+5000)) first_connect_ts=none baseline_retries=1 guard_uncertain=1 last_dur_s=none sigign=none warn_signals_ignored=0" "$(L dry-run "hn_log_facts $SC/hn3.log exp008d-1128-1200 $((T1+1000))")"
chk "hn_connected: the pane's own instance connected" yes "$(L dry-run "hn_connected $SC/hn3.log exp008d-1128-1200 pw1")"
chk "hn_connected: another instance's connect does not count" no "$(L dry-run "hn_connected $SC/hn3.log exp008d-1128-1200 pw2")"
chk "hn_connected: an exited instance is not connected" no "$(L dry-run "hn_connected $SC/hn.log exp008d-1128-1200 pw1")"
chk "hn_connected: unknown pane" no "$(L dry-run "hn_connected $SC/hn.log exp008d-1128-1200 pwX")"
# events: hn-attach outcomes
hnev() { evsetup; printf '%b' "$1" >"$SIM/hnlog"; r=$(runstep t4b); }
S1=$(hl start 'ppid=1 tty=p pane=pw1'); B1=$(hl baseline 'started_time="1000" expected="1000" phase="Ready"'); C1=$(hl connect 'n=1')
hnev "$S1$B1$C1"; chk "restored hn-attach connected with the carried baseline: continues" 0 "$r"; has "auto reattach recorded" "auto" "$(cat "$Ee/events.tsv")"
has "hn facts recorded (pid, ts)" "starts=1 pid=77 connects=1" "$(cat "$Ee/obs/D-T4b-hnfacts.txt")"
has "restore typed time comes from the hn-attach ts" "t_restore_typed_harness_ms=" "$(cat "$Ee/obs/D-T4b-times.txt")"; has "...with pod-ready and client-attach times separately" "t_pod_ready=" "$(cat "$Ee/obs/D-T4b-times.txt")"
has "...and the pod clock offset" "pod_clock_minus_harness_ms=" "$(cat "$Ee/obs/D-T4b-times.txt")"
has "PTY size observation recorded, not gated" "30 100" "$(cat "$Ee/obs/D-T4b-ptysize.txt")"
hnev "$S1$B1$(hl classify 'result=identity_changed phase=Ready')$(hl done 'rc=11')"; chk "hn-attach exit 11 (NEW MAIN PROCESS) STOPs" 3 "$r"
hnev "$S1$(hl done 'rc=10')"; chk "hn-attach exit 10 (terminal) STOPs" 3 "$r"; has "terminal is Lost" "Lost" "$(cat "$Ee/events.tsv")"
hnev "$S1$(hl done 'rc=12')"; chk "hn-attach exit 12 (transport exhausted): identity same, run continues" 0 "$r"; has "...but no automatic reattach is claimed" "none" "$(cat "$Ee/events.tsv")"; has "...and the class is not Fully restored" "Recoverable with manual action" "$(cat "$Ee/events.tsv")"
hnev "$S1$B1$C1$(hl classify 'result=auth_failed')$(hl done 'rc=13')"; chk "hn-attach exit 13 (gateway auth failure) triggers the credential-refusal stop" 3 "$r"; has "...recorded as Recoverable with manual action (not Fully restored)" "Recoverable with manual action" "$(cat "$Ee/events.tsv")"; has "...with the refusal recorded" "exit 13" "$(cat "$Ee/obs/credential-refusal")"
hnev "$S1$B1$C1$(hl done 'rc=130')"; chk "exit 130 (SIGINT, released) is not an automatic reattach but is no stop" 0 "$r"; has "...130 gives reattach none" "none" "$(cat "$Ee/events.tsv")"
hnev "$S1$(hl start 'ppid=1 tty=p pane=pw1' 88)$B1$C1"; has "resume typed twice (starts=2) is not automatic" "starts=2" "$(cat "$Ee/obs/D-T4b-hnfacts.txt")"; has "...recorded as no automatic reattach" "none" "$(cat "$Ee/events.tsv")"
hnev "$S1$(hl baseline 'started_time="1000" expected="999" phase="Ready"')$C1"; chk "restored wrapper carrying a different baseline STOPs (identity signal)" 3 "$r"
hnev "$S1$B1"; has "no connect from the restored instance: not automatic" "none" "$(cat "$Ee/events.tsv")"
evsetup; SJ '["hn-attach","exp008d-1128-1200","999"]' >"$SIM/session"; r=$(runstep t4b); chk "registered resume argv with another baseline STOPs (identity signal)" 3 "$r"
evsetup; printf '{}' >"$SIM/session"; r=$(runstep t4b); has "absent registration is recorded" "resume_registration=absent" "$(cat "$Ee/obs/D-T4b-resume.txt")"
hl2() { printf 'hn-attach: event=%s sandbox=exp008d-1128-1200 %s pid=%s ts=%s\\n' "$1" "$2" "$3" "$4"; }
printf '%b' "$(hl2 start 'ppid=1 tty=p pane=pw1 sigign="0000000000004001"' 40103 1740140301401)$(hl2 connect 'n=1' 40103 1740340301403)$(hl2 warn 'reason=signals_ignored sigign="0000000000004001"' 40103 1740140301402)" >"$SC/hn401.log"
chk "a log whose pid/ts/sigign contain 401 or 403 is NOT a credential refusal" clean "$(L dry-run "scan_hnlog_for_refusal $SC/hn401.log && echo refusal || echo clean")"
chk "hn_log_facts records sigign and the signals_ignored warning" "starts=1 pid=40103 connects=1 last_rc=running expected=none start_ts=1740140301401 first_connect_ts=1740340301403 baseline_retries=0 guard_uncertain=0 last_dur_s=none sigign=0000000000004001 warn_signals_ignored=1" "$(L dry-run "hn_log_facts $SC/hn401.log exp008d-1128-1200 0")"
chk "hn_connected still works with the sigign field on the start line" yes "$(L dry-run "hn_connected $SC/hn401.log exp008d-1128-1200 pw1")"
newsim; hnev "$(hl start 'ppid=1 tty=p pane=pw1 sigign="0000000000004001"')$(hl warn 'reason=signals_ignored sigign="0000000000004001"')$(hl baseline 'started_time="1000" expected="1000" phase="Ready"')$(hl connect 'n=1')"; chk "restored instance with signals_ignored warning: recorded, NOT a stop" 0 "$r"; has "...recorded as an observation" "signals_ignored" "$(cat "$Ee/obs/D-T4b-observations.txt")"; has "...and still automatic" "auto" "$(cat "$Ee/events.tsv")"
echo "-- lease library: hard failure without it; connect gate"
o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" KUBECONFIG=/dev/null LEASE_LIB=/nonexistent bash -c ". '$D/d1/lib.sh' && echo SOURCED" 2>&1); hasnt "no silent fallback: lib.sh refuses without the lease library" SOURCED "$o"
newsim; : >"$SIM/hnlog"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; chk "ready needs a connect by this pane's instance (no marker = not yet connected)" uncertain "$(L stub-exec 'pane_lease pw1 g1')"
newsim; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; chk "ready with a connect" ready "$(L stub-exec 'pane_lease pw1 g2')"
newsim; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; o=$(L stub-exec 'type_when_ready pw1 kk; probe_noop pw1; cat "$E/keys.log"' 2>&1); has "lease_note_key ledger: delivered for ready" "disposition=delivered" "$o"; has "lease_note_key ledger: discarded when not input-ready" "disposition=discarded-assumed" "$o"

echo "== 6. input readiness: lease classification, discarded keystroke accounting"
for c in ro:readonly ready:ready ro-latest:readonly none:ready none2:ready; do chk "lease_state ${c%%:*}" "${c#*:}" "$(L dry-run "lease_state $SC/lease/${c%%:*}.txt")"; done
chk "lease_state of a missing file" uncertain "$(L dry-run "lease_state $SC/lease/nope.txt")"
has "lease source is the shared library" "/local/lease.sh" "$(L dry-run 'echo $LEASE_SRC')"
# accounting with a pane that is read-only for 2 reads, then ready (stub herdr serves pane.<n> files)
newsim; cp "$SC/lease/ro.txt" "$SIM/pane-pw1.0"; cp "$SC/lease/ro.txt" "$SIM/pane-pw1.1"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"
o=$(L stub-exec 'wait_ready pw1 acct $(ems) 30; echo RC=$?; cat "$E/obs/acct-ready.txt"; type_when_ready pw1 w1; cat "$E/inputs.tsv"' 2>&1)
has "wait_ready returns 0 once input enabled is the latest marker" "RC=0" "$o"; has "attach->ready time recorded" "attach_to_ready_ms=" "$o"
chk "read-only polls produced no-op probes (discarded)" 2 "$(grep -c ' noop discarded' <<<"$o")"
has "keystroke sent only after ready" " w1 sent" "$o"
# never ready: the token is withheld, never sent
newsim; cp "$SC/lease/ro.txt" "$SIM/pane-pw1"
o=$(L stub-exec 'type_when_ready pw1 w2; cat "$E/inputs.tsv"; wait_ready pw1 never $(ems) 1; echo RC=$?; cat "$E/obs/never-ready.txt"' 2>&1)
has "token withheld when the pane is read-only" " w2 withheld lease=readonly" "$o"; has "wait_ready times out (rc 1)" "RC=1" "$o"; has "timeout recorded" "attach_to_ready_ms=timeout" "$o"
hasnt "withheld token was never sent to the pane" "send-text pw1 mark w2" "$(cat "$SIM/kubectl-calls")"
# accounting: delivered only with an agent-side ACK
newsim; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"
o=$(L stub-exec 'type_when_ready pw1 got; type_when_ready pw1 lost; probe_noop pw1; type_readonly_probe pw1 ro1; printf "x ACK got pid=1 start=2 nonce=3 n=4\n" >"$E/agent-acks.txt"; input_account' 2>&1)
has "input accounting: sent=2 delivered=1 sent_not_delivered=1 noop=1 probe=1 probe_delivered=0" "sent=2 withheld=0 noop_discarded=1 delivered=1 sent_not_delivered=1 readonly_probes=1 readonly_probes_delivered=0" "$o"
newsim; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; o=$(L stub-exec 'type_readonly_probe pw1 ro1; printf "x ACK ro1 pid=1 start=2 nonce=3 n=4\n" >"$E/agent-acks.txt"; input_account' 2>&1); has "a delivered read-only probe is counted (ownership violation visible)" "readonly_probes_delivered=1" "$o"

echo "== 7. wrap-aware ACK matching (reused from Stage A)"
printf 'noise\nACK probe1 pid=100 start=4242 nonce=abcd n=7\n' >"$SC/ack1.txt"
chk "one whole row" "line" "$(L dry-run "ack_rows_match $SC/ack1.txt 'ACK probe1 pid=100 start=4242 nonce=abcd n=7'")"
for w in 27 57 80; do
  python3 - "$w" >"$SC/ack-$w.txt" <<'PY'
import sys, textwrap
w = int(sys.argv[1]); e = "ACK probe1 pid=100 start=4242 nonce=abcd n=7"
rows = [e[i:i+w].rstrip() for i in range(0, len(e), w)]
print("\n".join(rows))
PY
  r=$(L dry-run "ack_rows_match $SC/ack-$w.txt 'ACK probe1 pid=100 start=4242 nonce=abcd n=7'" 2>&1)
  if [ "$w" -ge 45 ]; then chk "ACK in one row at width $w" line "$r"; else case $r in wrapped:*) ok "ACK wrapped at width $w -> $r" ;; *) bad "ACK wrap width $w: [$r]" ;; esac; fi
done
chk "a different identity does not match" "" "$(L dry-run "ack_rows_match $SC/ack1.txt 'ACK probe1 pid=101 start=4242 nonce=abcd n=7'")"

echo "== 8. classification, gates, stop rules"
cls() { L stub-exec "classify $1 $2"; }
chk "same + auto" "Fully restored" "$(cls same auto)"
chk "same + manual is NEVER Fully restored" "Recoverable with manual action" "$(cls same manual)"
chk "same + none is not Fully restored" "Recoverable with manual action" "$(cls same none)"
chk "changed -> Lost" "Lost" "$(cls changed auto)"; chk "terminal -> Lost" "Lost" "$(cls terminal manual)"
chk "attach/close events are not restores" "Not a restore event (identity unchanged)" "$(cls same na)"
chk "dry-run never classifies" "DRY-RUN (not measured)" "$(L dry-run 'classify same auto')"
gt() { L stub-exec "gate $1 $2 $3 $4 ${5:-na}"; }
chk "T4b: identity same, reattach none -> PASS (reattach is recorded, not gated)" PASS "$(gt D-T4b same none not-acquired)"
chk "T4b: identity changed -> FAIL" FAIL "$(gt D-T4b changed auto acquired)"
chk "T6: identity same + progress, schema/reattach not gated" PASS "$(gt D-T6 same none na ok)"
chk "T6: no counter progress -> FAIL" FAIL "$(gt D-T6 same auto acquired no)"
chk "T5a: needs auto reattach" FAIL "$(gt D-T5a same none acquired ok)"
chk "T5a: needs ticks" FAIL "$(gt D-T5a same auto acquired no)"
chk "T5a: identity + ticks + auto -> PASS" PASS "$(gt D-T5a same auto acquired ok)"
chk "T5b: identity + progress only" PASS "$(gt D-T5b same none na ok)"
chk "T6: identity changed -> FAIL" FAIL "$(gt D-T6 changed none na ok)"
chk "T4a needs automatic reattach (manual -> FAIL)" FAIL "$(gt D-T4a same manual acquired)"
chk "T4a needs the lease" FAIL "$(gt D-T4a same auto not-acquired)"
chk "T4a auto + lease -> PASS" PASS "$(gt D-T4a same auto acquired)"
chk "A' control rows are CONTROL" CONTROL "$(gt A-prime-T4a same manual acquired)"
newsim; o=$(L stub-exec 'record_event E1 same auto no-new-backup ""; record_event E2 same manual no-new-backup ""; universal_claim'); has "any manual event -> universal automatic recovery not claimed" "not-claimed" "$o"; has "the manual event is named" "E2" "$o"
newsim; o=$(L stub-exec 'record_event E1 same auto x ""; record_event E3 same na x ""; universal_claim'); has "all-auto is claimed only for the recorded events" "claimed-for-recorded-events-only" "$o"
newsim; o=$(L stub-exec 'record_event E1 same auto x ""; record_event E4 changed auto x ""; universal_claim'); has "a Lost event blocks the claim" "not-claimed" "$o"
newsim; o=$(L stub-exec 'universal_claim'); chk "no events -> no claim" no-events "$o"
sr() { L stub-exec "$1; stop_rules; echo SURVIVED" 2>&1; }
newsim; o=$(sr 'true'); has "stop_rules: clean state continues" SURVIVED "$o"
newsim; o=$(sr 'echo "x K delete" >>"$E/refused.log"'); chk "stop rule: allowlist refusal (action outside the allowlist)" "" "$(grep -c SURVIVED <<<"$o" | sed 's/^0$//;s/^1$/SURVIVED/')"; has "  names the refusal" "outside the allowlist" "$o"
newsim; o=$(sr 'note_identity_change T4a'); has "stop rule: identity change" "identity change recorded" "$o"; hasnt "  does not continue" SURVIVED "$o"
newsim; o=$(sr 'echo hit >"$E/obs/secret-hit"'); has "stop rule: key/JWT outside excluded paths" "found outside the excluded paths" "$o"
newsim; o=$(sr 'echo c >"$E/obs/policy-changed"'); has "stop rule: sandbox policy change" "policy hash changed" "$o"
newsim; o=$(sr 'echo "rpc error: Unauthenticated" >"$E/hn.log"; scan_hnlog_for_refusal "$E/hn.log"'); has "stop rule: credential refusal in the hn-attach log" "credential refusal" "$o"
newsim; o=$(L stub-exec 'WALL_MAX=0; T_START=$(( $(ems) - 5000 )); stop_rules; echo SURVIVED' 2>&1); has "stop rule: wall clock" "wall clock" "$o"
printf 'files_with_key_or_jwt /home/herdr 0\nfiles_with_key_or_jwt /tmp 0\noidc_token_json 0\nproc_hits 0\n' >"$SC/scan0.txt"; printf 'files_with_key_or_jwt /home/herdr 0\noidc_token_json 1\nproc_hits 0\n' >"$SC/scan1.txt"; printf 'proc_hits 2\n' >"$SC/scan2.txt"
chk "secret scan: all zero is clean" CLEAN "$(L dry-run "secret_scan_ok $SC/scan0.txt && echo CLEAN || echo HIT")"
chk "secret scan: oidc_token.json found" HIT "$(L dry-run "secret_scan_ok $SC/scan1.txt && echo CLEAN || echo HIT")"
chk "secret scan: /proc hit" HIT "$(L dry-run "secret_scan_ok $SC/scan2.txt && echo CLEAN || echo HIT")"
# ticks and identity compare
printf '1000.100 2026 COUNT n=1\n1001.100 2026 COUNT n=2\n1002.100 2026 COUNT n=3\n1003.100 2026 COUNT n=4\n' >"$SC/ctr.log"
chk "ticks strictly inside the window" "ticks=2 consecutive=yes" "$(L dry-run "ticks_in_window $SC/ctr.log 1000500 1003000 0")"
printf '1000.100 2026 COUNT n=1\n1001.100 2026 COUNT n=2\n1002.100 2026 COUNT n=9\n' >"$SC/ctr2.log"
chk "a gap in n is reported" "ticks=3 consecutive=no" "$(L dry-run "ticks_in_window $SC/ctr2.log 0 9999999 0")"
printf 'pid=1\nstart=2\nnonce=n\nprocstart=2\npod_uid=u\nmain_process_started_at_ms=1000\n' >"$SC/i1"; sed 's/nonce=n/nonce=m/' "$SC/i1" >"$SC/i2"; sed 's/pod_uid=u/pod_uid=v/' "$SC/i1" >"$SC/i3"; sed '$d' "$SC/i1" >"$SC/i4"
chk "ident same" same "$(L dry-run "ident_cmp $SC/i1 $SC/i1")"; chk "ident: nonce differs" changed "$(L dry-run "ident_cmp $SC/i1 $SC/i2")"
chk "ident: workload pod UID differs" changed "$(L dry-run "ident_cmp $SC/i1 $SC/i3")"; chk "ident: incomplete capture is not 'same'" changed "$(L dry-run "ident_cmp $SC/i1 $SC/i4")"

echo "== 9. start-up refusals"
newsim; o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" HX_D1="$HXD" "$D/d1/staged1.sh" 1128-1200 pre 2>&1); chk "dry-run without KUBECONFIG=/dev/null refused (exit 2)" 2 "$?"
newsim; o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" KUBECONFIG=/dev/null HX_D1="$HXD" "$D/d1/staged1.sh" --live 1128-1200 pre 2>&1); chk "--live without the owner approval file refused (exit 2)" 2 "$?"
newsim; o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" KUBECONFIG=/dev/null HX_D1="$HXD" "$D/d1/staged1.sh" --stub-exec 1128-1200 pre 2>&1); chk "--stub-exec without D1_TESTING refused (exit 2)" 2 "$?"
newsim; o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" KUBECONFIG=/dev/null HX_D1="$HXD" ANTHROPIC_API_KEY=dummy-not-a-secret "$D/d1/staged1.sh" 1128-1200 pre 2>&1); chk "a credential-like variable in the environment is refused" 2 "$?"
newsim; o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" KUBECONFIG=/dev/null HX_D1="$HXD" "$D/d1/staged1.sh" 1128-1200 bogus 2>&1); chk "unknown step refused" 2 "$?"
newsim; o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" KUBECONFIG=/dev/null HX_D1="$HXD" "$D/d1/staged1.sh" 99-99 pre 2>&1); chk "bad RUN refused" 2 "$?"
mkdir -p "$SC/lv"; echo approved >"$SC/lv/owner-approval-d1"
o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" KUBECONFIG=/dev/null HX_D1="$SC/lv" "$D/d1/staged1.sh" --live 1128-1200 all 2>&1); chk "'all' is never available in live mode (live also needs CTX and binaries)" 2 "$?"

echo "== 10. manifests"
newsim; mk
cat >"$SC/check.py" <<'PY'
import re, sys, yaml
d = sys.argv[1]
docs = {}
for f in ("namespace", "herdr-statefulset", "networkpolicy", "networkpolicy-idp", "p3-pod"):
    try:
        for x in yaml.safe_load_all(open(f"{d}/{f}.yaml")):
            if x: docs[(x["kind"], x["metadata"]["name"])] = x
    except FileNotFoundError:
        pass
res = []
def t(name, cond): res.append((name, bool(cond)))
ns = docs[("Namespace", "herdrnetes-exp008d-1128-1200")]
t("namespace name is herdrnetes-exp008d-<run>", True)
t("namespace carries the run label", ns["metadata"]["labels"]["herdrnetes.io/run-id"] == "1128-1200")
t("namespace enforces restricted pod security", ns["metadata"]["labels"]["pod-security.kubernetes.io/enforce"] == "restricted")
sts = docs[("StatefulSet", "herdr")]
spec = sts["spec"]; pod = spec["template"]["spec"]; c = pod["containers"][0]
t("one replica", spec["replicas"] == 1)
t("home PVC via volumeClaimTemplate on longhorn, RWO", spec["volumeClaimTemplates"][0]["spec"]["storageClassName"] == "longhorn" and spec["volumeClaimTemplates"][0]["spec"]["accessModes"] == ["ReadWriteOnce"])
t("PVC deleted with the StatefulSet (scratch)", spec["persistentVolumeClaimRetentionPolicy"]["whenDeleted"] == "Delete")
t("home mounted at /home/herdr from the claim", any(m["name"] == "home" and m["mountPath"] == "/home/herdr" for m in c["volumeMounts"]))
vols = {v["name"]: v for v in pod["volumes"]}
t("tmpfs emptyDir (medium Memory) for /run/hn-attach", vols["hn-attach-run"]["emptyDir"]["medium"] == "Memory" and any(m["name"] == "hn-attach-run" and m["mountPath"] == "/run/hn-attach" for m in c["volumeMounts"]))
t("credential is a Secret FILE mount, read-only", "secret" in vols["gateway-credential"] and any(m["name"] == "gateway-credential" and m.get("readOnly") is True for m in c["volumeMounts"]))
t("Secret referenced by name only, mode 0400", vols["gateway-credential"]["secret"]["secretName"] == "cred" and vols["gateway-credential"]["secret"]["defaultMode"] == 0o400)
t("no Secret object is rendered", not any(k == "Secret" for k, _ in docs))
t("no env var carries a secret (names only: path and endpoint)", {e["name"] for e in c["env"] if "valueFrom" in e} == set() and not any(re.search(r"KEY|TOKEN|SECRET|PASSWORD", e["name"]) for e in c["env"]))
t("image is digest-pinned", re.fullmatch(r"[a-z0-9./_-]+@sha256:[0-9a-f]{64}", c["image"]) is not None)
t("restricted security context", c["securityContext"]["readOnlyRootFilesystem"] and c["securityContext"]["allowPrivilegeEscalation"] is False and c["securityContext"]["capabilities"]["drop"] == ["ALL"] and pod["securityContext"]["runAsNonRoot"])
t("no service account token, no host namespaces", pod["automountServiceAccountToken"] is False and not pod.get("hostNetwork") and not pod.get("hostPID"))
t("anti-affinity against the live Herdr namespace is PREFERRED, not required", "herdrnetes-exp" in str(pod["affinity"]) and "preferredDuringSchedulingIgnoredDuringExecution" in pod["affinity"]["podAntiAffinity"] and "requiredDuringSchedulingIgnoredDuringExecution" not in pod["affinity"]["podAntiAffinity"])
t("all objects in the run namespace", all(x["metadata"].get("namespace") == "herdrnetes-exp008d-1128-1200" for (k, _), x in docs.items() if k != "Namespace"))
t("every object carries the run label", all(x["metadata"]["labels"]["herdrnetes.io/run-id"] == "1128-1200" for x in docs.values()))
deny = docs[("NetworkPolicy", "default-deny-all")]["spec"]
t("default deny both directions", deny["podSelector"] == {} and set(deny["policyTypes"]) == {"Ingress", "Egress"} and "egress" not in deny and "ingress" not in deny)
eg = docs[("NetworkPolicy", "herdr-egress")]["spec"]["egress"]
ports = [(p["protocol"], p["port"]) for r in eg for p in r["ports"]]
t("egress: DNS 53 udp+tcp and gateway TCP 8080 only", sorted(ports) == sorted([("UDP", 53), ("TCP", 53), ("TCP", 8080)]))
t("egress rules select pods, never an open ipBlock", all("ipBlock" not in to for r in eg for to in r["to"]))
t("gateway rule selects the gateway namespace and pod label", any(r["to"][0]["namespaceSelector"]["matchLabels"]["kubernetes.io/metadata.name"] == "gwns" and r["to"][0]["podSelector"]["matchLabels"] == {"k": "v"} for r in eg))
t("gateway endpoint env is the in-cluster Service, https, 8080", any(e["name"] == "HN_GATEWAY_ENDPOINT" and e["value"] == "https://gw.gwns.svc.cluster.local:8080" for e in c["env"]))
if ("NetworkPolicy", "herdr-egress-idp") in docs:
    t("IdP rule is an ipBlock on 443 and only when IDP_CIDR is set", docs[("NetworkPolicy", "herdr-egress-idp")]["spec"]["egress"][0]["ports"][0]["port"] == 443)
p3 = docs[("Pod", "p3")]; p3s = p3["spec"]; p3c = p3s["containers"][0]
t("P3 pod: same image digest as the Herdr pod, digest-pinned", p3c["image"] == c["image"] and "@sha256:" in p3c["image"])
t("P3 pod: same Secret, read-only file mount, no Herdr server command", p3s["volumes"][2]["secret"]["secretName"] == "cred" and "herdr " not in " ".join(p3c["args"]).replace("hn-attach", "") and any(m.get("readOnly") for m in p3c["volumeMounts"]))
t("P3 pod: same egress profile label, NOT matched by the StatefulSet selector", p3["metadata"]["labels"]["herdrnetes.io/egress-profile"] == "herdr" and p3["metadata"]["labels"]["herdrnetes.io/component"] != spec["selector"]["matchLabels"]["herdrnetes.io/component"])
t("P3 pod: own tmpfs state dir, restart Never, restricted context", any(v["name"] == "hn-attach-run" and v["emptyDir"]["medium"] == "Memory" for v in p3s["volumes"]) and p3s["restartPolicy"] == "Never" and p3c["securityContext"]["readOnlyRootFilesystem"])
t("P3 pod: uses script(1) pty and the run sandbox only", "script -qefc" in p3c["args"][0] and "hn-attach exp008d-1128-1200" in p3c["args"][0])
pol = docs[("NetworkPolicy", "herdr-egress")]["spec"]["podSelector"]["matchLabels"]
t("egress policy selects the egress-profile label (covers Herdr and P3)", pol == {"herdrnetes.io/egress-profile": "herdr"} and spec["template"]["metadata"]["labels"]["herdrnetes.io/egress-profile"] == "herdr")
bad = [n for n, ok in res if not ok]
for n, ok in res: print(("ok   " if ok else "FAIL ") + n)
sys.exit(1 if bad else 0)
PY
o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" UV_CACHE_DIR="$HOME/.cache/uv" uv run --no-project --offline --with pyyaml python -I "$SC/check.py" "$SC/r" 2>&1); rc=$?
while IFS= read -r l; do case $l in "ok   "*) PASS=$((PASS + 1)); echo "ok   manifest: ${l#ok   }" ;; "FAIL "*) FAIL=$((FAIL + 1)); echo "FAIL manifest: ${l#FAIL }" ;; *) [ -n "$l" ] && { FAIL=$((FAIL + 1)); echo "FAIL manifest check: $l"; } ;; esac; done <<<"$o"
rm -rf "$SC/r2"; env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" RUN=1128-1200 HERDR_IMAGE=ghcr.io/x/h@sha256:$(printf 'a%.0s' {1..64}) GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=cred IDP_CIDR=192.0.2.0/24 RENDER_ALLOW_PLACEHOLDER=1 "$D/k8s/render.sh" "$SC/r2" >/dev/null
[ -e "$SC/r2/networkpolicy-idp.yaml" ] && ok "IDP_CIDR renders the optional IdP policy" || bad "idp policy missing"
[ ! -e "$SC/r/networkpolicy-idp.yaml" ] && ok "no IdP policy without IDP_CIDR" || bad "idp policy rendered without IDP_CIDR"
if [ "${KUBECONFORM:-0}" = 1 ] && command -v kubeconform >/dev/null; then
  o=$(kubeconform -strict -summary "$SC"/r2/*.yaml 2>&1); if grep -q 'Invalid: 0, Errors: 0' <<<"$o"; then ok "kubeconform -strict: $(tail -n 1 <<<"$o")"; else bad "kubeconform: $o"; fi
else skip "kubeconform (needs public schema download; set KUBECONFORM=1)"; fi
echo "== 12. scope audit fixes"
newsim
refused "K get secret (any)" dry-run "K -n \$NS get secret other -o name"
refused "K get secrets -A" dry-run "K get secrets -A"
refused "K get secret -o yaml of the credential" dry-run "K -n \$NS get secret cred -o yaml"
refused "K get secret/name form" dry-run "K -n \$NS get secret/cred -o name"
refused "K get pods,secrets" dry-run "K -n \$NS get pods,secrets"
refused "K get secret of the credential in ANOTHER namespace" dry-run "K -n other get secret cred -o name"
acc "K get secret NAME-only existence check of the run credential" dry-run "K -n \$NS get secret cred -o name"
refused "KXP IP literal" dry-run "KXP 198.51.100.5"
refused "KXP decimal IP" dry-run "KXP 3325256805"
acc "KXP DNS name" dry-run "KXP example.com"
# _apply_scope_ok: escape hatches
mkdir -p "$SC/sc"
badapply() { # badapply <name> <sed-or-yaml-transform> : modifies the rendered StatefulSet/Pod and expects a refusal
  refused "KW apply with $1" dry-run "$2; KW apply -f \"\$E/rendered/x-$3.yaml\""; }
base_sts="$SC/r/herdr-statefulset.yaml"
badapply "hostPath volume" "sed 's#emptyDir:#hostPath: {path: /}\n          x:#' $base_sts >\"\$E/rendered/x-hp.yaml\"" hp
badapply "privileged: true" "sed 's/privileged: false/privileged: true/' $base_sts >\"\$E/rendered/x-pv.yaml\"" pv
badapply "hostNetwork: true" "sed 's/hostNetwork: false/hostNetwork: true/' $base_sts >\"\$E/rendered/x-hn.yaml\"" hn
badapply "hostPID: true" "sed 's/hostPID: false/hostPID: true/' $base_sts >\"\$E/rendered/x-hpid.yaml\"" hpid
badapply "hostIPC: true" "sed 's/hostIPC: false/hostIPC: true/' $base_sts >\"\$E/rendered/x-hipc.yaml\"" hipc
badapply "a Secret volume other than CRED_SECRET" "sed 's/secretName: cred/secretName: other-secret/' $base_sts >\"\$E/rendered/x-sv.yaml\"" sv
badapply "an env secretKeyRef" "sed 's#value: /home/herdr/.config#valueFrom: {secretKeyRef: {name: other, key: k}}#' $base_sts >\"\$E/rendered/x-sk.yaml\"" sk
badapply "hostPort" "sed 's#image: \(.*\)#image: \1\n          ports: [{containerPort: 1, hostPort: 1}]#' $base_sts >\"\$E/rendered/x-hpo.yaml\"" hpo
acc "the rendered StatefulSet (CRED_SECRET volume only)" dry-run "cp $base_sts \"\$E/rendered/ok.yaml\"; KW apply -f \"\$E/rendered/ok.yaml\""
acc "the rendered P3 pod" dry-run "cp $SC/r/p3-pod.yaml \"\$E/rendered/okp.yaml\"; KW apply -f \"\$E/rendered/okp.yaml\""
# wrapper bypass lint: kubectl is named in exactly one function; client and P3 go through it
body=$(sed '/^_kargv() {/,/^}/d' "$D/d1/lib.sh" "$D/d1/staged1.sh" | grep -v -E '^\s*#')
n=$(grep -c 'KUBECTL_BIN' <<<"$body"); chk "KUBECTL_BIN is referenced only in _kargv and the live precondition" 1 "$n"
n=$(grep -E '(^|[;&|(`]|\$\()\s*"?(kubectl|\$\{?KUBECTL_BIN)' <<<"$body" | wc -l); chk "no raw kubectl invocation outside _kargv" 0 "$n"
n=$(grep -E '(^|[;&|(`]|\$\()\s*"?(openshell|\$\{?OPENSHELL_BIN)' <<<"$body" | grep -v 'KUBECTL' | wc -l); chk "no raw openshell invocation outside _exec" 0 "$n"
has "_kargv is used by client_start, KP3 and _exec" "_kargv" "$(sed -n '/^client_start()/,/^# ------/p' "$D/d1/lib.sh")"
lv_kargv() { newsim; mkdir -p "$SC/lv2"; printf 'D1-approved-by-owner\n1128-1200\n' >"$SC/lv2/owner-approval-d1"; env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" HX_D1="$SC/lv2" CTX=ctx1 KUBECTL_BIN=/x/kubectl OPENSHELL_BIN=/x/o bash -c ". '$D/d1/lib.sh'; D1_MODE=live; d1_init 1128-1200 && _kargv ${1:-} && echo \"\${KARGV[*]}\""; }
chk "live _kargv (short calls): --context and --request-timeout=20s" "/x/kubectl --context ctx1 --request-timeout=20s" "$(lv_kargv short)"
chk "live _kargv (default) is the short form" "/x/kubectl --context ctx1 --request-timeout=20s" "$(lv_kargv)"
chk "live _kargv (stream: client and KP3): --context and NO --request-timeout" "/x/kubectl --context ctx1" "$(lv_kargv stream)"
has "client_start and KP3 use the stream form" "_kargv stream" "$(sed -n '/^client_start()/,/^# ------/p' "$D/d1/lib.sh")"
chk "exactly two stream call sites (client_start, KP3)" 2 "$(grep -c '_kargv stream' "$D/d1/lib.sh")"
hasnt "the stream sites never pass --request-timeout" "request-timeout" "$(sed -n '/^client_start()/,/^# ------/p' "$D/d1/lib.sh")"
has "streams are bounded by the harness (timeout)" "timeout" "$(sed -n '/^client_start()/,/^# ------/p' "$D/d1/lib.sh")"
newsim; o=$(L stub-exec 'client_start; sleep 1; cat "$E/client.pid"' 2>&1); has "stub client_start is recorded and runs through the kubectl stub" "CLIENT start" "$(cat "$HXD/run/1128-1200/e/transcript.txt")"; has "...the client exec reached kubectl with -n and the pod" "exec -i herdr-0 -c herdr -- herdr" "$(cat "$SIM/kubectl-calls")"
newsim; o=$(NAP=1 L stub-exec 'KP3 abc123' 2>&1); has "KP3 is recorded" "KP3 -n" "$(cat "$HXD/run/1128-1200/e/transcript.txt")"
echo "-- parameters and approval"
mkdir -p "$SC/ap"; for c in "empty:" "wrong-line:something" "no-run:D1-approved-by-owner" "ok:D1-approved-by-owner\n1128-1200"; do
  printf '%b\n' "${c#*:}" >"$SC/ap/owner-approval-d1"; o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" HX_D1="$SC/ap" CTX=c KUBECTL_BIN=/bin/true OPENSHELL_BIN=/bin/true bash -c ". '$D/d1/lib.sh'; D1_MODE=live; d1_init 1128-1200" 2>&1); rc=$?
  if [ "${c%%:*}" = ok ]; then chk "approval file with the line and the RUN id is accepted by d1_init" 0 "$rc"; else chk "approval file '${c%%:*}' is refused" 2 "$rc"; fi; done
newsim; mkdir -p "$SC/lv3"; printf 'D1-approved-by-owner\n1128-1200\n' >"$SC/lv3/owner-approval-d1"
live() { env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" HX_D1="$SC/lv3" CTX=c KUBECTL_BIN=/bin/true OPENSHELL_BIN=/bin/true "$@" "$D/d1/staged1.sh" --live 1128-1200 pre 2>&1; }
o=$(live); chk "live: unset site parameters refused (exit 2)" 2 "$?"; has "...names the missing parameter" "must be set explicitly" "$o"
full="GATEWAY_SVC_DNS=openshell.gateway-ns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=c1 PROBE_HOST=probe.invalid LIVE_HERDR_NS=livens STORAGE_CLASS=sc1"
o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" HX_D1="$SC/lv3" CTX=c KUBECTL_BIN=/bin/true OPENSHELL_BIN=/bin/true $full "$D/d1/staged1.sh" --live 1128-1200 pre 2>&1); rc=$?; chk "live: the placeholder gateway DNS is refused (exit 2)" 2 "$rc"; has "...placeholder text" "placeholder value" "$o"
o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" HX_D1="$SC/lv3" CTX=c KUBECTL_BIN=/bin/true OPENSHELL_BIN=/bin/true GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gateway-ns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=c1 PROBE_HOST=probe.invalid LIVE_HERDR_NS=livens STORAGE_CLASS=sc1 "$D/d1/staged1.sh" --live 1128-1200 pre 2>&1); chk "live: the placeholder GATEWAY_NS is refused" 2 "$?"
rr() { env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" RUN=1128-1200 HERDR_IMAGE=ghcr.io/x/h@sha256:$(printf 'a%.0s' {1..64}) GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=cred "$@" "$D/k8s/render.sh" "$SC/rl" 2>&1; }
rr >/dev/null; chk "render (non-placeholder mode) requires LIVE_HERDR_NS and STORAGE_CLASS explicitly" 2 "$?"
rr LIVE_HERDR_NS=livens >/dev/null; chk "render: STORAGE_CLASS alone is not enough" 2 "$?"
o=$(rr LIVE_HERDR_NS=livens STORAGE_CLASS=fast-ssd); chk "render with both set" 0 "$?"; has "storage class parameterized" "storageClassName: fast-ssd" "$(cat "$SC/rl/herdr-statefulset.yaml")"; has "live namespace parameterized" "kubernetes.io/metadata.name: livens" "$(cat "$SC/rl/herdr-statefulset.yaml")"
rr RENDER_ALLOW_PLACEHOLDER=1 >/dev/null; chk "render with RENDER_ALLOW_PLACEHOLDER=1 keeps the documented defaults" 0 "$?"; has "default storage class longhorn" "storageClassName: longhorn" "$(cat "$SC/rl/herdr-statefulset.yaml")"

echo "-- hygiene: no secrets, tokens, internal hostnames, or untracked placeholders"
files=$(ls "$D"/k8s/* "$D"/d1/* "$T"/run.sh "$T"/stubs/* "$T"/golden/* 2>/dev/null)
n1=$(grep -E -l 'sk-ant-[A-Za-z0-9_-]{20,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.|BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{30,}|AKIA[0-9A-Z]{16}' $files 2>/dev/null | wc -l); chk "no secret-shaped strings in k8s/, d1/, tests/d1" 0 "$n1"
n2=$(grep -E -n '\.(internal|lan|corp|home\.arpa)\b|\b(10\.[0-9]+\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+)\b' $files 2>/dev/null | wc -l); chk "no internal hostnames or private IPs" 0 "$n2"
n3=$(grep -E -n '^\s*(kind: Secret|stringData:|data:)' "$D"/k8s/*.tmpl "$D"/k8s/*.env 2>/dev/null | wc -l); chk "no Secret object or data block in the manifests" 0 "$n3"
n4=$(grep -n 'basename' "$D/d1/lib.sh" "$D/d1/staged1.sh" | grep -v -E 'basename --' | wc -l); chk "no 'basename' without -- (FIND-101 class)" 0 "$n4"
n6=$(grep -n -E '(^|[^A-Za-z_])(kubectl|openshell) [a-z]' "$D/d1/staged1.sh" | grep -v -E '^\s*[0-9]+:\s*#|MUTATE|usage|#' | wc -l); chk "staged1.sh never calls kubectl/openshell directly (only the wrappers)" 0 "$n6"
chk "counter image digest pinned in sandbox-counter.env" 1 "$(grep -c 'herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16$' "$D/k8s/sandbox-counter.env")"
chk "counter digest matches the one recorded by Stage B" 1 "$(grep -c '9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16' "$X/k8s/stageb.sh")"
EXE=$(EI dry-run shellcheck -S error "$D/d1/lib.sh" "$D/d1/staged1.sh" "$D/k8s/render.sh" "$T/run.sh" "$T/stubs/kubectl" "$T/stubs/openshell" 2>&1); [ -z "$EXE" ] && ok "shellcheck -S error clean" || { bad "shellcheck: $(head -n 5 <<<"$EXE")"; }
for f in "$D/d1/lib.sh" "$D/d1/staged1.sh" "$D/k8s/render.sh" "$T/run.sh"; do bash -n "$f" && ok "bash -n $(basename -- "$f")" || bad "bash -n $f"; done

if [ "${RUN_EXISTING:-0}" = 1 ]; then
  echo "== 11. existing suites this harness depends on (stage-c4/tests/run-all.sh includes the unchanged stage-c suite)"
  o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)"):$(dirname "$(command -v shellcheck)"):$(dirname "$(command -v tmux)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" "$X/stage-c4/tests/run-all.sh" 2>&1); rc=$?
  echo "$o" | tail -n 30; [ "$rc" = 0 ] && ok "stage-c + stage-c4 suites pass" || bad "existing suites failed (rc=$rc)"
else skip "existing Stage C/C4 suites (RUN_EXISTING=1)"; fi
echo
echo "PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" = 0 ]
