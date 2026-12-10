#!/usr/bin/env bash
# EXP-008 Stage D1 harness: offline tests. No cluster (KUBECONFIG=/dev/null), no gateway, no credential, no model.
# kubectl/openshell are stubs (tests/d1/stubs). Every case runs under `env -i`. Prints PASS n / FAIL n / SKIP n.
#   RUN_EXISTING=1   also re-run the Stage C and C4 suites this harness depends on (uses stage-c4/tests/run-all.sh)
#   KUBECONFORM=1    also validate the rendered manifests with kubeconform (it downloads public schemas: needs network)
set -uo pipefail
T=$(cd "$(dirname "$0")" && pwd); D=$(cd "$T/../.." && pwd); X=$(cd "$D/.." && pwd)
SC=$(mktemp -d); if [ "${KEEP_SC:-0}" = 1 ]; then echo "KEEP_SC: $SC"; else trap 'rm -rf "$SC"' EXIT; fi
# Directory holding a working `uv` (mise's uv shim fails under `env -i`; this workstation uses Homebrew's). Override with UV_BIN_DIR on other machines.
UVBIN=${UV_BIN_DIR:-/home/linuxbrew/.linuxbrew/bin}
PASS=0 FAIL=0 SKIP=0
# Per-run injection canary (#92): the IDP_CIDRS `$(touch ...)` payload targets a path inside $SC, never a fixed /tmp path, so an unrelated host file cannot fail the suite.
canary_absent() { [ ! -e "$1" ]; }
CAN=$SC/canary/x; mkdir -p "$SC/canary"; canary_absent "$CAN" || { echo "FAIL canary not absent before injection cases"; exit 1; }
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
# Throwaway TEST gateway inputs (test CA, server cert for the placeholder Service, metadata.json); keys stay in $SC.
GWFX=$SC/gwfx; env -i PATH="$UVBIN:/usr/bin:/bin" bash "$T/gwfixture.sh" "$GWFX" openshell.gateway-ns.svc.cluster.local exp008d-gw || { echo "FAIL gateway test fixture (openssl)"; exit 1; }
GWFX2=$SC/gwfx2; env -i PATH="$UVBIN:/usr/bin:/bin" bash "$T/gwfixture.sh" "$GWFX2" gw.gwns.svc.cluster.local gwx || { echo "FAIL gateway test fixture 2"; exit 1; }
newsim() { n=$((n + 1)); SIM=$SC/sim$n; HXD=$SC/hx$n; mkdir -p "$SIM" "$HXD/d1-gateway"; cp "$GWFX/in/metadata.json" "$GWFX/in/ca.crt" "$GWFX/in/server.crt" "$HXD/d1-gateway/"; echo uid-ks >"$SIM/ks-uid"; echo "https://openshell.gateway-ns.svc.cluster.local:8080" >"$SIM/endpoint"
  printf 'pid=100\nstart=4242\nnonce=abcd\nprocstart=4242\n' >"$SIM/ident"
  printf '%b' "$(hl start 'ppid=1 tty=pts0 pane=pw1')$(hl baseline 'started_time="1000" expected="1000" phase="Ready"')$(hl connect 'n=1')" >"$SIM/hnlog"; }
# E <mode> <cmd...>: run a command under env -i with the stubs wired
EI() { local mode=$1; shift
  env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" \
    HX_D1="$HXD" D1_WORKSPACE="${D1_WORKSPACE-exp008d}" SIM="$SIM" SIM_RUN=1128-1200 SIM_SBX=exp008d-1128-1200 D1_TESTING=1 KUBECTL_BIN="$T/stubs/kubectl" OPENSHELL_BIN="$T/stubs/openshell" \
    CRED_SECRET=cred PIN_KUBE_SYSTEM_UID=uid-ks IMG_HA=ghcr.io/x/ha@sha256:$(printf 'a%.0s' {1..64}) IMG_HB=ghcr.io/x/hb@sha256:$(printf 'b%.0s' {1..64}) IMG_HB2=ghcr.io/x/hb@sha256:$(printf 'c%.0s' {1..64}) \
    H_A_APPROVED="${H_A_APPROVED:-}" P3_SOURCE="${P3_SOURCE:-}" IDP_CIDR="${IDP_CIDR:-}" ${IDP_CIDRS+"IDP_CIDRS=$IDP_CIDRS"} ${IDP_CIDR_PRIVATE_OK+"IDP_CIDR_PRIVATE_OK=$IDP_CIDR_PRIVATE_OK"} D1_REQUIRE_NET="${D1_REQUIRE_NET:-}" READY_TIMEOUT=1 POLL_S=0.2 NAP_FACTOR=0.02 D1_MODE="$mode" "$@"; }
# L <mode> <script>: run a script that sources lib.sh and initialises a run
L() { local mode=$1 script=$2; EI "$mode" bash -c "set -u; D1_MODE=$mode; . '$D/d1/lib.sh'; d1_init 1128-1200 || exit 2; STEP=test; $script"; }
S() { local mode=$1; shift; EI "$mode" "$D/d1/staged1.sh" "--$mode" "$@"; }   # staged1.sh under env -i

echo "== 1. dry-run: golden transcript, nothing executed, nothing refused"
newsim; mkdir -p "$SC/bin"; printf '#!/bin/sh\ntouch "%s/EXECUTED"\n' "$SC" >"$SC/bin/kubectl"; cp "$SC/bin/kubectl" "$SC/bin/openshell"; chmod +x "$SC/bin/"*
out=$(env -i HOME="$HOME" PATH="$SC/bin:$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" HX_D1="$HXD" D1_WORKSPACE=exp008d IMG_HA=ghcr.io/x/ha@sha256:$(printf 'a%.0s' {1..64}) IMG_HB=ghcr.io/x/hb@sha256:$(printf 'b%.0s' {1..64}) IMG_HB2=ghcr.io/x/hb@sha256:$(printf 'c%.0s' {1..64}) "$D/d1/staged1.sh" 1128-1200 all 2>&1); rc=$?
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
  mkdir -p "$SC/r"; env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" RUN=1128-1200 HERDR_IMAGE=ghcr.io/x/h@sha256:$(printf 'a%.0s' {1..64}) GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=cred POD_GATEWAY_NAME=gwx RENDER_ALLOW_PLACEHOLDER=1 "$D/k8s/render.sh" "$SC/r" >/dev/null; }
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
rend() { env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" RUN=1128-1200 HERDR_IMAGE="${HI:-ghcr.io/x/h@sha256:$(printf 'a%.0s' {1..64})}" GATEWAY_SVC_DNS="${GD:-gw.gwns.svc.cluster.local}" GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=cred POD_GATEWAY_NAME=gwx LIVE_HERDR_NS=livens STORAGE_CLASS=sc1 "$@" "$D/k8s/render.sh" "$SC/rr" 2>&1; }
HI=ghcr.io/x/h:latest rend >/dev/null; chk "render refuses an image tag" 2 "$?"
HI=ghcr.io/x/h@sha256:$(printf '0%.0s' {1..64}) rend >/dev/null; chk "render refuses the placeholder digest" 2 "$?"
GD=localhost rend >/dev/null; chk "render refuses localhost" 2 "$?"
GD=gw.gwns.svc.cluster.local rend GATEWAY_PORT=9090 >/dev/null; chk "render refuses a gateway port other than 8080" 2 "$?"
GD=gateway rend >/dev/null; chk "render refuses a non-Service DNS name" 2 "$?"

echo "== 4. identity guard on create/delete (stub-exec)"
newsim; echo sid-1 >"$SIM/x"
o=$(L stub-exec 'build_create; echo sid-1 >"$E/created-sandbox-id"; O sandbox delete --workspace "$WS" "$SBX"; echo RC=$?' 2>&1); has "delete of the sandbox this run created is allowed" "RC=0" "$o"; has "stub saw sandbox delete" "sandbox delete --workspace exp008d exp008d-1128-1200" "$(cat "$SIM/openshell-calls")"
newsim; o=$(L stub-exec 'echo sid-OTHER >"$E/created-sandbox-id"; O sandbox delete --workspace "$WS" "$SBX"; echo RC=$?' 2>&1); has "delete refused when the id differs from the recorded one" "RC=97" "$o"; hasnt "stub never saw a delete (id mismatch)" "sandbox delete" "$(cat "$SIM/openshell-calls")"
newsim; printf '{"id":"sid-1","name":"exp008d-1128-1200","workspace":"exp008d","labels":{"exp008.run":"0101-0101"}}' >"$SIM/sbx-json"; o=$(L stub-exec 'echo sid-1 >"$E/created-sandbox-id"; O sandbox delete --workspace "$WS" "$SBX"; echo RC=$?' 2>&1); has "delete refused when the run label differs" "RC=97" "$o"; hasnt "no delete reached the CLI (label mismatch)" "sandbox delete" "$(cat "$SIM/openshell-calls")"
newsim; printf '{"id":"sid-1","name":"someone-elses","workspace":"exp008d","labels":{"exp008.run":"1128-1200"}}' >"$SIM/sbx-json"; o=$(L stub-exec 'echo sid-1 >"$E/created-sandbox-id"; O sandbox delete --workspace "$WS" "$SBX"; echo RC=$?' 2>&1); has "delete refused when the name differs" "RC=97" "$o"
newsim; o=$(L stub-exec 'O sandbox delete --workspace "$WS" "$SBX"; echo RC=$?' 2>&1); has "delete refused when this run recorded no created sandbox" "RC=97" "$o"
newsim; o=$(L stub-exec 'echo none >"$E/created-sandbox-id"; O sandbox delete --workspace "$WS" "$SBX"; echo RC=$?' 2>&1); has "after a failed create (id unknown) name+label still guard the delete" "RC=0" "$o"
for c in "present|" "mismatch:id-differs-from-recorded|sid-X"; do
  newsim; w=${c#*|}; r=$(L stub-exec "echo '${w:-sid-1}' >\"\$E/created-sandbox-id\"; sbx_discover"); chk "sbx_discover ${c%%|*}" "${c%%|*}" "$r"; done
newsim; echo absent >"$SIM/phase"; chk "sbx_discover absent (explicit not-found AND no CR)" absent "$(L stub-exec 'sbx_discover')"
newsim; echo absent >"$SIM/phase"; echo "openshell/exp008d-1128-1200" >"$SIM/crs"; chk "sbx_discover: CLI not-found but a CR exists -> ambiguous" "ambiguous:cli-not-found-but-sandbox-cr-present" "$(L stub-exec 'sbx_discover')"
newsim; touch "$SIM/get-fail"; chk "sbx_discover: get fails -> ambiguous (never assumes absence)" "ambiguous:sandbox-get-failed-rc=1" "$(L stub-exec 'sbx_discover')"
newsim; touch "$SIM/fail-crs"; chk "sbx_discover: CR list unreadable -> ambiguous" "ambiguous:sandbox-cr-list-unreadable" "$(L stub-exec 'sbx_discover')"
newsim; printf '{"id":"sid-1","name":"exp008d-1128-1200","workspace":"exp008d","labels":{"exp008.run":"9999-9999"}}' >"$SIM/sbx-json"; chk "sbx_discover: wrong run label -> mismatch" "mismatch:labels" "$(L stub-exec 'echo sid-1 >"$E/created-sandbox-id"; sbx_discover')"

echo "-- workspace targeting (operator side and Herdr side; no silent fallback to default)"
runstep() { S stub-exec 1128-1200 "$@" >"$SC/step.out" 2>&1 </dev/null; echo $?; }
for w in "" default exp008e EXP008D "exp008d " "-exp008d"; do
  newsim; o=$(D1_WORKSPACE="$w" L dry-run 'echo INIT-OK' 2>&1); rc=$?
  chk "d1_init refuses D1_WORKSPACE='$w' (exit 2)" 2 "$rc"; hasnt "...and nothing ran ('$w')" "INIT-OK" "$o"; done
newsim; o=$(D1_WORKSPACE=exp008d L dry-run 'echo "WS=$WS"' 2>&1); has "d1_init accepts exactly the approved workspace" "WS=exp008d" "$o"
newsim; o=$(EI dry-run env D1_APPROVED_WORKSPACE=other D1_WORKSPACE=other bash -c ". '$D/d1/lib.sh'; d1_init 1128-1200" 2>&1); chk "D1_APPROVED_WORKSPACE from the environment is ignored (other refused)" 2 "$?"
refused "O sandbox get without --workspace" dry-run 'O sandbox get "$SBX" -o json'
refused "O sandbox get --workspace default" dry-run 'O sandbox get --workspace default "$SBX" -o json'
refused "O sandbox get --workspace=exp008d (= form)" dry-run 'O sandbox get --workspace=exp008d "$SBX" -o json'
refused "O sandbox get: a second --workspace" dry-run 'O sandbox get --workspace "$WS" "$SBX" -o json --workspace default'
refused "O sandbox get: --workspace after the name" dry-run 'O sandbox get "$SBX" --workspace "$WS" -o json'
refused "O sandbox list without --workspace" dry-run 'O sandbox list'
refused "O sandbox list --all-workspaces" dry-run 'O sandbox list --workspace "$WS" --all-workspaces'
refused "O sandbox list --workspace default" dry-run 'O sandbox list --workspace default'
refused "O gateway list --workspace" dry-run 'O gateway list --workspace "$WS"'
refused "O sandbox create without --workspace" dry-run 'build_create; O sandbox create --name "$SBX" "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}"'
refused "O sandbox create --workspace default" dry-run 'build_create; O sandbox create --workspace default --name "$SBX" "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}"'
refused "O sandbox create: second --workspace in the opts" dry-run 'build_create; CREATE_OPTS+=(--workspace default); O sandbox create --workspace "$WS" --name "$SBX" "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}"'
refused "O sandbox delete without --workspace" dry-run 'echo sid-1 >"$E/created-sandbox-id"; O sandbox delete "$SBX"'
refused "O sandbox delete --workspace default" dry-run 'echo sid-1 >"$E/created-sandbox-id"; O sandbox delete --workspace default "$SBX"'
newsim; o=$(L dry-run 'build_create; O sandbox create --workspace "$WS" --name "$SBX" "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}"; echo RC=$?' 2>&1); has "create with exactly --workspace exp008d is accepted" "RC=0" "$o"
newsim; L stub-exec 'export OPENSHELL_WORKSPACE=default; build_create; O sandbox create --workspace "$WS" --name "$SBX" "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}"; sbx_json "$E/x.json"; O sandbox list --workspace "$WS"; echo sid-1 >"$E/created-sandbox-id"; O sandbox delete --workspace "$WS" "$SBX"; O gateway list' >/dev/null 2>&1
chk "stub-exec: every sandbox call carried --workspace exp008d at args 3-4" 0 "$(grep '^sandbox ' "$SIM/openshell-calls" | grep -vEc '^sandbox [a-z]+ --workspace exp008d( |$)')"
chk "stub-exec: 5 sandbox calls (create, get, list, guard get, delete)" 5 "$(grep -c '^sandbox ' "$SIM/openshell-calls")"
chk "stub-exec: an inherited OPENSHELL_WORKSPACE=default never reaches the operator CLI" 0 "$(grep -vc '^OPENSHELL_WORKSPACE=<unset>$' "$SIM/openshell-env")"
chk "stub-exec: no call reached another workspace (stub records none)" absent "$([ -e "$SIM/cross-workspace" ] && echo present || echo absent)"
newsim; echo default >"$SIM/ws-actual"; chk "sbx_discover: gateway reports another workspace -> mismatch:workspace" "mismatch:workspace" "$(L stub-exec 'echo sid-1 >"$E/created-sandbox-id"; sbx_discover')"
newsim; echo default >"$SIM/ws-actual"; o=$(L stub-exec 'echo sid-1 >"$E/created-sandbox-id"; O sandbox delete --workspace "$WS" "$SBX"; echo RC=$?' 2>&1); has "delete refused when the sandbox is reported in another workspace" "RC=97" "$o"; hasnt "...no delete reached the CLI (workspace mismatch)" "sandbox delete" "$(cat "$SIM/openshell-calls")"
newsim; echo default >"$SIM/ws-home"; echo "openshell/default--exp008d-1128-1200" >"$SIM/crs"; chk "sandbox only in another workspace: discovery is ambiguous (never absent)" "ambiguous:cli-not-found-but-sandbox-cr-present" "$(L stub-exec 'echo sid-1 >"$E/created-sandbox-id"; sbx_discover')"
chk "...the stub's cross-workspace recorder works (control for the 'absent' check above)" present "$([ -s "$SIM/cross-workspace" ] && echo present || echo absent)"
newsim; printf '{"id":"sid-1","name":"exp008d-1128-1200","labels":{"exp008.run":"1128-1200"}}' >"$SIM/sbx-json"; chk "sbx_discover: get JSON without a workspace -> mismatch:workspace" "mismatch:workspace" "$(L stub-exec 'echo sid-1 >"$E/created-sandbox-id"; sbx_discover')"
# cleanup refusal end to end: created in the run, but the gateway now reports it in `default` -> no delete
newsim; echo present >"$SIM/phase"; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; runstep create >/dev/null
echo default >"$SIM/ws-actual"; : >"$SIM/openshell-calls"; r=$(runstep cleanup)
hasnt "cleanup: never deletes a sandbox reported in another workspace" "sandbox delete" "$(cat "$SIM/openshell-calls")"
has "cleanup: discovery recorded the workspace mismatch" "reason=workspace" "$(cat "$HXD/run/1128-1200/e/obs/cleanup-discovery.txt")"
# create step: the get-after-create reports another workspace -> STOP
newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; echo default >"$SIM/ws-actual"; r=$(runstep create); chk "create: sandbox reported in another workspace STOPs (exit 3)" 3 "$r"; has "...names the workspace" "not reported in workspace exp008d" "$(cat "$SC/step.out")"
# site file cannot move the run to another workspace
newsim; printf 'D1_WORKSPACE=default\n' >"$HXD/site-d1.env"; o=$(S dry-run 1128-1200 pre 2>&1); chk "site-d1.env changing D1_WORKSPACE is refused (exit 2)" 2 "$?"; has "...with the reason" "D1_WORKSPACE changed" "$o"
# Herdr side (independent): the fixed in-pod script and its verdict
chk "credws script has the approved name substituted" "0 1" "$(L dry-run 'printf "%s %s" "$(grep -c "@WS@" <<<"${HXS[credws]}")" "$(grep -c "OPENSHELL_WORKSPACE=exp008d" <<<"${HXS[credws]}")"')"
CWS=$(L dry-run 'printf %s "${HXS[credws]}"'); mkdir -p "$SC/cws"
cws() { printf '%b' "$1" >"$SC/cws/env"; env -i PATH=/usr/bin:/bin HN_ATTACH_CRED_FILE="$SC/cws/env" ${2:+OPENSHELL_WORKSPACE=$2} sh -c "$CWS" | tr '\n' ' '; }
chk "credws: exactly one matching line, env unset" "cred_ws=match env_ws=unset " "$(cws 'OPENSHELL_OIDC_CLIENT_SECRET=s\nOPENSHELL_WORKSPACE=exp008d\n')"
chk "credws: missing line" "cred_ws=missing env_ws=unset " "$(cws 'OPENSHELL_OIDC_CLIENT_SECRET=s\n')"
chk "credws: two lines" "cred_ws=multiple env_ws=unset " "$(cws 'OPENSHELL_WORKSPACE=exp008d\nOPENSHELL_WORKSPACE=exp008d\n')"
chk "credws: other workspace" "cred_ws=mismatch env_ws=unset " "$(cws 'OPENSHELL_WORKSPACE=default\n')"
chk "credws: prefix is not a match" "cred_ws=mismatch env_ws=unset " "$(cws 'OPENSHELL_WORKSPACE=exp008d-x\n')"
chk "credws: container env conflicts" "cred_ws=match env_ws=mismatch " "$(cws 'OPENSHELL_WORKSPACE=exp008d\n' default)"
hasnt "credws: never prints the secret" "S3CR3T" "$(cws 'OPENSHELL_OIDC_CLIENT_SECRET=S3CR3T\nOPENSHELL_WORKSPACE=exp008d\n')"
cwv() { printf '%b' "$1" >"$SC/cws/out"; L dry-run "credws_ok '$SC/cws/out'" >/dev/null 2>&1; echo $?; }
chk "credws_ok: match+unset ok" 0 "$(cwv 'cred_ws=match\nenv_ws=unset\n')"; chk "credws_ok: match+match ok" 0 "$(cwv 'cred_ws=match\nenv_ws=match\n')"
for b in 'cred_ws=missing\nenv_ws=unset' 'cred_ws=multiple\nenv_ws=unset' 'cred_ws=mismatch\nenv_ws=unset' 'cred_ws=unreadable\nenv_ws=unset' 'cred_ws=match\nenv_ws=mismatch' ''; do
  chk "credws_ok refuses '$(printf %s "$b" | tr '\n' ' ')'" 1 "$(cwv "$b\n")"; done
newsim; printf 'cred_ws=missing\nenv_ws=unset\n' >"$SIM/credws"; runstep pre >/dev/null; runstep apply >/dev/null; r=$(runstep herdr); chk "herdr step: credential file without the workspace STOPs (exit 3)" 3 "$r"; has "...reason" "Herdr workspace preflight failed" "$(cat "$SC/step.out")"
newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; printf 'cred_ws=mismatch\nenv_ws=unset\n' >"$SIM/credws"; r=$(runstep create); chk "create: Herdr-side workspace re-check STOPs before the mutation" 3 "$r"; hasnt "...and no sandbox create reached the CLI" "sandbox create" "$(cat "$SIM/openshell-calls" 2>/dev/null)"
newsim; runstep pre >/dev/null; runstep apply >/dev/null; r=$(runstep herdr); chk "herdr step: matching workspace passes" 0 "$r"; has "...and is recorded" "ok workspace=exp008d env_ws=unset" "$(cat "$HXD/run/1128-1200/e/obs/cred-workspace.txt")"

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
has "5b cleanup deletes the discovered sandbox" "sandbox delete --workspace exp008d exp008d-1128-1200" "$(cat "$SIM/openshell-calls")"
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
hasnt "5d ...and no PVC delete call (PVCs kept with the namespace)" "delete pvc" "$(cat "$SIM/kubectl-calls")"
# 5e: ambiguous discovery -> no delete at all
newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; runstep create >/dev/null; touch "$SIM/get-fail"; : >"$SIM/openshell-calls"
r=$(runstep cleanup); hasnt "5e ambiguous discovery: no delete attempted" "sandbox delete" "$(cat "$SIM/openshell-calls")"
has "5e owner residue recorded" "discovery=ambiguous" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"
# 5g: create succeeds, then post-create verification fails (owner review of #56 item 2). No silent orphan, no loosened guard.
upto() { runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; }
newsim; upto; touch "$SIM/get-fail"; r=$(runstep create); chk "5g create ok + get fails: STOP (exit 3)" 3 "$r"
chk "5g creation persisted before the get: created-sandbox-id=none" none "$(cat "$HXD/run/1128-1200/e/created-sandbox-id" 2>/dev/null)"; chk "5g create-state=admitted-unverified" admitted-unverified "$(cat "$HXD/run/1128-1200/e/create-state" 2>/dev/null)"
has "5g STOP names the unverified create" "create-state=admitted-unverified" "$(cat "$HXD/run/1128-1200/e/STOPPED")"
: >"$SIM/openshell-calls"; r=$(runstep cleanup); [ "$r" != 0 ] && ok "5g cleanup (get still failing) reports incomplete (rc=$r)" || bad "5g cleanup returned 0 with an unverified create"
hasnt "5g ...and attempts no delete (ambiguous)" "sandbox delete" "$(cat "$SIM/openshell-calls")"; has "5g ...owner residue recorded" "discovery=ambiguous" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"
rm -f "$SIM/get-fail"; : >"$SIM/openshell-calls"; r=$(runstep cleanup); chk "5g cleanup after get recovers: rc 0" 0 "$r"
has "5g ...deletes through the unchanged guard (name+run label+workspace, id unknown)" "sandbox delete --workspace exp008d exp008d-1128-1200" "$(cat "$SIM/openshell-calls")"; chk "5g ...create-state=deleted" deleted "$(cat "$HXD/run/1128-1200/e/create-state")"
r=$(runstep cleanup); chk "5g a repeated cleanup after the confirmed delete is clean" 0 "$r"
newsim; upto; touch "$SIM/get-fail"; runstep create >/dev/null; echo absent >"$SIM/phase"; : >"$SIM/crs"; : >"$SIM/openshell-calls"; r=$(runstep cleanup)
[ "$r" != 0 ] && ok "5g' unverified create later not found: cleanup is NOT clean (rc=$r)" || bad "5g' unverified create reported as absent"
has "5g' ...owner inspection recorded" "create-state=admitted-unverified discovery=absent" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"; hasnt "5g' ...no delete" "sandbox delete" "$(cat "$SIM/openshell-calls")"
newsim; upto; echo default >"$SIM/ws-actual"; r=$(runstep create); chk "5h' create ok + get reports another workspace: STOP" 3 "$r"; chk "5h' creation persisted (none)" none "$(cat "$HXD/run/1128-1200/e/created-sandbox-id")"; chk "5h' create-state=admitted-unverified" admitted-unverified "$(cat "$HXD/run/1128-1200/e/create-state")"
: >"$SIM/openshell-calls"; r=$(runstep cleanup); [ "$r" != 0 ] && ok "5h' cleanup after wrong-workspace get is NOT clean (rc=$r)" || bad "5h' cleanup returned 0"
hasnt "5h' ...never deletes across workspaces" "sandbox delete" "$(cat "$SIM/openshell-calls")"; has "5h' ...mismatch recorded for the owner" "discovery=mismatch" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"
chk "5h' ...no call reached another workspace" absent "$([ -e "$SIM/cross-workspace" ] && echo present || echo absent)"
newsim; upto; runstep create >/dev/null; echo attempted >"$HXD/run/1128-1200/e/create-state"; rm -f "$HXD/run/1128-1200/e/created-sandbox-id"; echo absent >"$SIM/phase"; : >"$SIM/crs"; r=$(runstep cleanup)
[ "$r" != 0 ] && ok "5g'' run died while create was in flight (state attempted), sandbox not found: NOT clean (rc=$r)" || bad "5g'' attempted+absent reported clean"; has "5g'' ...owner inspection recorded" "create-state=attempted discovery=absent" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"
newsim; upto; runstep create >/dev/null; echo absent >"$SIM/phase"; : >"$SIM/crs"; echo verified >"$HXD/run/1128-1200/e/create-state"; touch "$SIM/reappear"; r=$(runstep cleanup)
[ "$r" != 0 ] && ok "5k first discovery absent but the sandbox appears during the wait: NOT clean (rc=$r)" || bad "5k late-appearing sandbox reported clean"
newsim; upto; printf '{"id":"sid-1","name":"exp008d-1128-1200","workspace":"exp008d","labels":{"exp008.run":"9999-9999"}}' >"$SIM/sbx-json"; r=$(runstep create); chk "5i create ok + get shows another run's label: STOP" 3 "$r"
: >"$SIM/openshell-calls"; r=$(runstep cleanup); hasnt "5i ...cleanup does not delete it" "sandbox delete" "$(cat "$SIM/openshell-calls")"; has "5i ...label mismatch for the owner" "discovery=mismatch" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"
newsim; upto; runstep create >/dev/null; chk "5j normal create: create-state=verified" verified "$(cat "$HXD/run/1128-1200/e/create-state")"; chk "5j ...recorded id is the gateway's" sid-1 "$(cat "$HXD/run/1128-1200/e/created-sandbox-id")"
# 5f: cleanup is repeatable after a STOP and never touches another namespace
newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; r=$(runstep cleanup); r2=$(runstep cleanup)
hasnt "5f every kubectl call in cleanup names only the run namespace, openshell or cluster-scoped reads" "herdrnetes-exp " "$(cat "$SIM/kubectl-calls")"
mutating=$(grep -E ' (delete|apply|set|rollout) ' "$SIM/kubectl-calls" | grep -v -E 'herdrnetes-exp008d-1128-1200|apply -f .*/e/rendered/' | wc -l); chk "5f no mutating call outside the run namespace" 0 "$mutating"
# 5l: run-labelled PVC deletion is nonblocking (RUN 1202-0727: a blocking `delete pvc` waited ~78 min on a CrashLoopBackOff pod that mounted the
# claim and that only the later namespace delete would remove). Exact form only, in both scopes; the namespace, sandbox and restoration guards are unchanged.
PVCOK='KW -n "$NS" delete pvc -l "herdrnetes.io/run-id=$RUN" --wait=false'
for sc in full net; do
  newsim; o=$(L dry-run "D1_SCOPE=$sc; $PVCOK; echo RC=\$?; grep -c . \"\$E/refused.log\"" 2>/dev/null)
  chk "5l $sc-scope KW accepts the exact nonblocking PVC delete" "RC=0 0" "$(tr '\n' ' ' <<<"$o" | sed 's/ $//')"
  refused "5l $sc-scope blocking PVC delete (no --wait=false)" dry-run "D1_SCOPE=$sc; KW -n \$NS delete pvc -l herdrnetes.io/run-id=\$RUN"
  refused "5l $sc-scope PVC delete --wait=true" dry-run "D1_SCOPE=$sc; KW -n \$NS delete pvc -l herdrnetes.io/run-id=\$RUN --wait=true"
  refused "5l $sc-scope PVC delete of another run's label" dry-run "D1_SCOPE=$sc; KW -n \$NS delete pvc -l herdrnetes.io/run-id=0101-0101 --wait=false"
  refused "5l $sc-scope PVC delete by a label prefix of the run" dry-run "D1_SCOPE=$sc; KW -n \$NS delete pvc -l herdrnetes.io/run-id=1128 --wait=false"
  refused "5l $sc-scope PVC delete --all --wait=false" dry-run "D1_SCOPE=$sc; KW -n \$NS delete pvc --all --wait=false"
  refused "5l $sc-scope PVC delete by name" dry-run "D1_SCOPE=$sc; KW -n \$NS delete pvc workspace-herdr-0 --wait=false"
  refused "5l $sc-scope PVC delete forced" dry-run "D1_SCOPE=$sc; KW -n \$NS delete pvc -l herdrnetes.io/run-id=\$RUN --wait=false --grace-period=0 --force"
  refused "5l $sc-scope PVC delete in the live namespace" dry-run "D1_SCOPE=$sc; KW -n herdrnetes-exp delete pvc -l herdrnetes.io/run-id=\$RUN --wait=false"
  refused "5l $sc-scope PVC delete in another run's namespace" dry-run "D1_SCOPE=$sc; KW -n herdrnetes-exp008d-0101-0101 delete pvc -l herdrnetes.io/run-id=\$RUN --wait=false"
  refused "5l $sc-scope PVC delete without a namespace" dry-run "D1_SCOPE=$sc; KW delete pvc -l herdrnetes.io/run-id=\$RUN --wait=false"
done
chk "5l golden transcript carries the nonblocking PVC delete" 1 "$(grep -c -x -F 'KW -n herdrnetes-exp008d-1128-1200 delete pvc -l herdrnetes.io/run-id=1128-1200 --wait=false' "$T/golden/dry-all-transcript.txt")"
chk "5l golden transcript has no blocking PVC delete" 0 "$(grep 'delete pvc' "$T/golden/dry-all-transcript.txt" | grep -c -v -- ' --wait=false$')"
# a crash-looping herdr-0 still mounts the claim: cleanup must not wait on it, and must still delete the (labelled) namespace that releases it
newsim; echo absent >"$SIM/phase"; upto; runstep create >/dev/null; touch "$SIM/pvc-mounted"; : >"$SIM/kubectl-calls"; t0=$(date +%s); r=$(runstep cleanup); t1=$(date +%s)
chk "5l cleanup with the PVC still mounted completes (rc 0)" 0 "$r"; [ $((t1 - t0)) -lt 60 ] && ok "5l ...without a long wait ($((t1 - t0)) s)" || bad "5l cleanup took $((t1 - t0)) s"
chk "5l ...no blocking PVC wait reached the cluster" absent "$([ -e "$SIM/pvc-blocking-wait" ] && echo present || echo absent)"
has "5l ...PVC delete issued nonblocking" "delete pvc -l herdrnetes.io/run-id=1128-1200 --wait=false" "$(cat "$SIM/kubectl-calls")"
chk "5l ...no other PVC delete form" 0 "$(grep 'delete pvc' "$SIM/kubectl-calls" | grep -c -v -- ' --wait=false$')"
a=$(firstline "$SIM/kubectl-calls" "delete pvc"); b=$(firstline "$SIM/kubectl-calls" "delete namespace"); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && ok "5l ...then the namespace, which removes the pod" || bad "5l pvc [$a] / namespace [$b] order"
chk "5l ...the pod that mounted the PVC is gone with the namespace" absent "$([ -e "$SIM/pvc-mounted" ] && echo present || echo absent)"
chk "5l ...nothing refused" "" "$(cat "$HXD/run/1128-1200/e/refused.log")"
has "5l ...restoration matches-pre when nothing is outstanding" "restoration=matches-pre" "$(cat "$HXD/run/1128-1200/e/obs/restoration.txt")"
# 5m ownership guard (PR #61): PVCs and the namespace are deleted only when sandbox discovery permits teardown AND the namespace carries this
# run's label. Every case below proves that NO PVC delete call reached the cluster, not merely that the namespace was kept.
# another run's label -> namespace, PVCs and pods kept; cleanup incomplete; the decision is made before any KW call (nothing refused)
newsim; echo absent >"$SIM/phase"; upto; runstep create >/dev/null; echo 0101-0101 >"$SIM/ns-label"; touch "$SIM/netcheck-exists"; : >"$SIM/kubectl-calls"; r=$(runstep cleanup)
[ "$r" != 0 ] && ok "5m namespace with another run's label: cleanup incomplete (rc=$r)" || bad "5m namespace label mismatch reported clean"
hasnt "5m ...namespace delete never reached the cluster" "delete namespace" "$(cat "$SIM/kubectl-calls")"
hasnt "5m ...no PVC delete call" "delete pvc" "$(cat "$SIM/kubectl-calls")"
hasnt "5m ...no pod delete call in a namespace this run does not own" "delete pod" "$(cat "$SIM/kubectl-calls")"
has "5m ...owner residue names the foreign label" "ownership=foreign:0101-0101" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"
chk "5m ...decided before any mutating call (nothing refused)" "" "$(cat "$HXD/run/1128-1200/e/refused.log")"
# missing run label -> kept, no PVC delete
newsim; echo absent >"$SIM/phase"; upto; runstep create >/dev/null; : >"$SIM/ns-label"; : >"$SIM/kubectl-calls"; r=$(runstep cleanup)
[ "$r" != 0 ] && ok "5m namespace without the run label: cleanup incomplete (rc=$r)" || bad "5m unlabelled namespace: rc=$r"
hasnt "5m ...unlabelled: namespace kept" "delete namespace" "$(cat "$SIM/kubectl-calls")"; hasnt "5m ...unlabelled: no PVC delete call" "delete pvc" "$(cat "$SIM/kubectl-calls")"
has "5m ...unlabelled: owner residue" "ownership=foreign:unlabelled" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"
# a failed namespace lookup (not NotFound) never authorizes a delete
newsim; echo absent >"$SIM/phase"; upto; runstep create >/dev/null; touch "$SIM/fail-ns-lookup"; : >"$SIM/kubectl-calls"; r=$(runstep cleanup)
[ "$r" != 0 ] && ok "5m namespace lookup failed: cleanup incomplete (rc=$r)" || bad "5m failed namespace lookup reported clean"
hasnt "5m ...lookup failed: namespace kept" "delete namespace" "$(cat "$SIM/kubectl-calls")"; hasnt "5m ...lookup failed: no PVC delete call" "delete pvc" "$(cat "$SIM/kubectl-calls")"
has "5m ...lookup failed: recorded as unknown, never absent" "ownership=unknown:namespace-lookup-failed" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"
# namespace already absent: repeated cleanup stays safe and clean
newsim; echo absent >"$SIM/phase"; upto; runstep create >/dev/null; r=$(runstep cleanup); chk "5m first cleanup: rc 0" 0 "$r"
: >"$SIM/kubectl-calls"; r=$(runstep cleanup); chk "5m repeated cleanup with the namespace gone: rc 0" 0 "$r"
hasnt "5m ...repeat: no PVC delete call" "delete pvc" "$(cat "$SIM/kubectl-calls")"; hasnt "5m ...repeat: no namespace delete call" "delete namespace" "$(cat "$SIM/kubectl-calls")"
has "5m ...repeat: absence logged" "run namespace not present" "$(cat "$SC/step.out" "$HXD/run/1128-1200/e/"*.log 2>/dev/null)"
# defense in depth unchanged: KW itself still refuses a namespace delete when the label is another run's
newsim; o=$(L stub-exec 'mkdir -p "$E/obs"; touch "$SIM/ns-exists"; echo 0101-0101 >"$SIM/ns-label"; KW delete namespace "$NS" --wait=false; echo RC=$?' 2>&1); has "5m KW still refuses a namespace delete with another run's label" "RC=97" "$o"
# ambiguous sandbox discovery keeps the namespace AND its PVCs (no PVC delete call)
newsim; upto; runstep create >/dev/null; touch "$SIM/get-fail" "$SIM/pvc-mounted"; : >"$SIM/kubectl-calls"; : >"$SIM/openshell-calls"; r=$(runstep cleanup)
[ "$r" != 0 ] && ok "5m ambiguous discovery: cleanup incomplete (rc=$r)" || bad "5m ambiguous discovery reported clean"
hasnt "5m ...namespace kept" "delete namespace" "$(cat "$SIM/kubectl-calls")"; hasnt "5m ...no sandbox delete" "sandbox delete" "$(cat "$SIM/openshell-calls")"
hasnt "5m ...ambiguous discovery: no PVC delete call" "delete pvc" "$(cat "$SIM/kubectl-calls")"
chk "5l ...and cleanup did not block on the mounted PVC" absent "$([ -e "$SIM/pvc-blocking-wait" ] && echo present || echo absent)"
has "5l ...restoration is not claimed clean" "restoration=NOT-CLEAN" "$(cat "$HXD/run/1128-1200/e/obs/restoration.txt")"
# a Longhorn PV still claimed by the run namespace after the bounded namespace wait is residue: never a clean restoration claim
newsim; echo absent >"$SIM/phase"; upto; runstep create >/dev/null; echo "pvc-0d1e herdrnetes-exp008d-1128-1200/workspace-herdr-0" >"$SIM/pvs"; r=$(runstep cleanup)
has "5l outstanding PV is listed as residue" "pv pvc-0d1e" "$(cat "$HXD/run/1128-1200/e/obs/residue.txt")"
has "5l ...restoration NOT-CLEAN (pvs inventory differs)" "restoration=NOT-CLEAN inventory:pvs providers:UNEXPECTED profiles:UNEXPECTED" "$(cat "$HXD/run/1128-1200/e/obs/restoration.txt")"
hasnt "5l ...never matches-pre" "matches-pre" "$(cat "$HXD/run/1128-1200/e/obs/restoration.txt")"
newsim; echo "pvc-0d1e herdrnetes-exp008d-1128-1200/workspace-herdr-0" >"$SIM/pvs"; upto; runstep create >/dev/null; r=$(runstep cleanup)
has "5l PV present at pre AND post, still claimed by the run namespace: residue keeps it NOT-CLEAN" "restoration=NOT-CLEAN" "$(cat "$HXD/run/1128-1200/e/obs/restoration.txt")"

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
# no attachment is connected before A'-T1 (the precondition added for RUN 1202-1636 FIND-B); the stub delivers typed input and models hn-attach (and the restarted Herdr pod starts with a fresh hn-attach log, as live)
evsetup; : >"$SIM/hnlog"; touch "$SIM/deliver" "$SIM/pod-tmpfs"; { cat "$SC/lease/ready.txt"; echo "ACK probe1 pid=100 start=4242 nonce=abcd n=5"; echo "ACK probe3 pid=100 start=4242 nonce=abcd n=9"; } >"$SIM/pane-pw1"
printf '1.0 t ACK probe1 pid=100 start=4242 nonce=abcd n=5\n1.1 t ACK probe3 pid=100 start=4242 nonce=abcd n=9\n' >"$SIM/counter.log"; r=$(runstep ctl); chk "A' control (manual hn-attach) completes" 0 "$r"; has "A' T4a labeled Recoverable with manual action" "Recoverable with manual action" "$(grep A-prime-T4a "$Ee/events.tsv")"
hasnt "A' control never labeled Fully restored" "Fully restored" "$(cat "$Ee/events.tsv")"; chk "A' T4a gate is CONTROL (exact line)" "A-prime-T4a CONTROL" "$(grep "^A-prime-T4a " "$Ee/obs/gates.txt")"


echo "== 5g2. RUN 1202-1636 regressions: ctl release, input ownership, attempt-bound delivery, D-T1 classification, A'-T4a manual accounting"
# ctlsetup: a fresh run after create, no attachment connected, the stub delivers typed input (ACK above every n served so far)
ctlsetup() { evsetup; : >"$SIM/hnlog"; touch "$SIM/deliver" "$SIM/pod-tmpfs"; }
# 1. ctl completes, releases its final pane (verified), and t1 can obtain input ownership
ctlsetup; r=$(runstep ctl); chk "R1 ctl completes with a verified release of the last control pane" 0 "$r"
has "R1 release verdict recorded" "verdict=released" "$(cat "$Ee/obs/A-prime-release.txt" 2>/dev/null)"
chk "R1 release: no attachment connected after the close (empty list)" "" "$(sed -n 's/^connected_after_close=//p' "$Ee/obs/A-prime-release.txt" 2>/dev/null)"
has "R1 release: identity unchanged across the close" "identity=same" "$(cat "$Ee/obs/A-prime-release.txt" 2>/dev/null)"
has "R1 release: the control pane close was accepted by Herdr" "pane=pw1 close=accepted" "$(cat "$Ee/obs/A-prime-release.txt" 2>/dev/null)"
r=$(runstep t1); chk "R1 t1 after a released ctl: probe delivered, exit 0" 0 "$r"
has "R1 D-T1 identity same, not a restore event" "D-T1	same	na	not-applicable	Not a restore event" "$(cat "$Ee/events.tsv")"
has "R1 D-T1 ready on the explicit input-enabled marker" "lease_basis=marker" "$(cat "$Ee/obs/D-T1-ready.txt" 2>/dev/null)"
chk "R1 A' evidence is not overwritten by D-T1 (event-scoped tags)" "yes yes" "$([ -s "$Ee/obs/A-prime-T1-ready.txt" ] && echo yes) $([ -s "$Ee/obs/D-T1-ready.txt" ] && echo yes)"
# 2. a retained competing attachment: the close does not release it -> STOP before t1; at lease level the pane is contested, never ready
ctlsetup; touch "$SIM/close-retains"; r=$(runstep ctl); chk "R2 ctl whose control attachment survives the close STOPs (exit 3)" 3 "$r"
has "R2 ...naming the still-connected attachment" "hn-attach still connected after closing" "$(cat "$Ee/STOPPED")"
r=$(runstep t1); chk "R2 t1 never runs after the release STOP (exit 4)" 4 "$r"; hasnt "R2 ...and records no D-T1 event" "D-T1" "$(cat "$Ee/events.tsv")"
evsetup; r=$(runstep t1); chk "R2 t1 with an attachment already connected STOPs before attaching (exit 3)" 3 "$r"
has "R2 ...input ownership cannot be established" "input ownership cannot be established" "$(cat "$Ee/STOPPED")"; hasnt "R2 ...no pane was created" "workspace create" "$(tail -n 5 "$SIM/kubectl-calls")"
newsim; printf '%b' "$(hl start 'ppid=1 tty=p pane=pw1' 77)$(hl connect 'n=1' 77)$(hl start 'ppid=1 tty=p pane=pw9' 78)$(hl connect 'n=1' 78)" >"$SIM/hnlog"; cp "$SC/lease/none2.txt" "$SIM/pane-pw1"
chk "R2 no marker + another connected attachment = contested (not ready)" contested "$(L stub-exec 'pane_lease pw1 c1')"
o=$(L stub-exec 'type_when_ready pw1 cx; cat "$E/inputs.tsv"; wait_ready pw1 cw $(ems) 1; echo RC=$?; cat "$E/obs/cw-ready.txt"' 2>&1)
has "R2 contested: token withheld" " cx withheld lease=contested" "$o"; has "R2 contested: wait_ready times out" "RC=1" "$o"; has "R2 ...recording the contested basis" "last=contested" "$o"
hasnt "R2 contested: nothing typed, not even a no-op" "send-" "$(cat "$SIM/kubectl-calls")"
# 3. no lease marker alone cannot cause a false successful delivery (uncontested no-marker readiness, input dropped; a stale same-word ACK exists)
newsim; touch "$SIM/dyn" "$SIM/deliver" "$SIM/drop-input"; cp "$SC/lease/none2.txt" "$SIM/pane-pw1"; printf '1.0 t ACK w9 pid=100 start=4242 nonce=abcd n=5\n' >"$SIM/counter.log"
W='echo wpod-1 >"$E/wpod"; echo sid-1 >"$E/sbx_id"; echo wuid-1 >"$E/wuid"; echo agent >"$E/wctr"; printf "pid=100\nstart=4242\nnonce=abcd\n" >"$E/obs/base-ident.txt";'
o=$(L stub-exec "$W"' type_when_ready pw1 w9; echo TW=$?; cat "$L/cap/tw-w9.lease"; fetch_acks; echo "D=[$(agent_ack_line w9 "$TW_AFTER_N")]"; input_account' 2>&1)
has "R3 uncontested no-marker attach is ready and the token is sent" "TW=0" "$o"; has "R3 ...on the uncontested-no-marker basis" "uncontested-no-marker" "$o"
has "R3 dropped input: delivery is NOT inferred from readiness" "D=[]" "$o"; has "R3 stale same-word ACK (n=5) is not delivery" "delivered=0 sent_not_delivered=1" "$o"
# 4. a delivered probe receives the correct NEW ACK (bound to the attempt)
newsim; touch "$SIM/dyn" "$SIM/deliver"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; printf '1.0 t ACK w4 pid=100 start=4242 nonce=abcd n=5\n' >"$SIM/counter.log"
o=$(L stub-exec "$W"' type_when_ready pw1 w4; echo AN=$TW_AFTER_N; fetch_acks; echo "D=[$(agent_ack_line w4 "$TW_AFTER_N")]"; agent_ack_line w4 "$TW_AFTER_N"; input_account' 2>&1)
an=$(sed -n 's/^AN=//p' <<<"$o"); ackn=$(sed -n 's/^ACK w4 .* n=\([0-9]*\)$/\1/p' <<<"$o" | tail -n 1)
has "R4 delivered probe: a bound ACK exists" "D=[ACK w4 pid=100 start=4242 nonce=abcd n=" "$o"; chk "R4 the verified ACK is the new one (n >= after_n), not the stale n=5" yes "$([ -n "$an" ] && [ -n "$ackn" ] && [ "$ackn" -ge "$an" ] && [ "$ackn" != 5 ] && echo yes)"
has "R4 accounting: delivered=1 bound" "delivered=1 sent_not_delivered=0" "$o"
# 5. an undelivered D-T1 probe STOPs with probe-not-delivered, never an invented identity change
ctlsetup; touch "$SIM/drop-input"; r=$(ACK_WAIT_POLLS=2 runstep t1); chk "R5 D-T1 probe not delivered STOPs (exit 3)" 3 "$r"
has "R5 ...classified Probe not delivered with identity same" "D-T1	same	na	not-applicable	Probe not delivered (identity unchanged)" "$(cat "$Ee/events.tsv")"
hasnt "R5 ...never Lost" "Lost" "$(cat "$Ee/events.tsv")"; chk "R5 ...no identity-change note" no "$([ -e "$Ee/obs/identity-changed" ] && echo yes || echo no)"
has "R5 ...STOP names the delivery failure" "probe not-delivered (identity unchanged)" "$(cat "$Ee/STOPPED")"
# 6. a genuine process-identity change is still Lost
ctlsetup; printf 'pid=999\nstart=1\nnonce=zzzz\nprocstart=1\n' >"$SIM/ident"; r=$(runstep t1); chk "R6 D-T1 with a changed counter identity STOPs (exit 3)" 3 "$r"
has "R6 ...labeled Lost with identity changed" "D-T1	changed	na	not-applicable	Lost" "$(cat "$Ee/events.tsv")"; chk "R6 ...identity change noted" yes "$([ -e "$Ee/obs/identity-changed" ] && echo yes)"
# 7. unmeasurable identity stays distinct from a confirmed change
ctlsetup; touch "$SIM/get-fail"; r=$(runstep t1); chk "R7 D-T1 with an unmeasurable identity STOPs (exit 3)" 3 "$r"
has "R7 ...classified Identity not measured" "D-T1	unmeasured	na	not-applicable	Identity not measured" "$(cat "$Ee/events.tsv")"
hasnt "R7 ...never Lost" "Lost" "$(cat "$Ee/events.tsv")"; chk "R7 ...no identity-change note" no "$([ -e "$Ee/obs/identity-changed" ] && echo yes || echo no)"
# 8. A'-T4a: send-text pane_not_found, no Enter, hn-attach started by Herdr's registered resume -> NOT credited as a manual restore
ctlsetup; touch "$SIM/fail-hnattach-text.3" "$SIM/resume-on-fail"; r=$(runstep ctl); chk "R8 ctl with an undelivered A'-T4a manual action completes (inconclusive is not a stop)" 0 "$r"
a4=$(grep '^A-prime-T4a	' "$Ee/events.tsv")
has "R8 A'-T4a reattach=manual-undelivered" "A-prime-T4a	same	manual-undelivered" "$a4"; has "R8 ...labeled Inconclusive control" "Inconclusive control (manual action not delivered)" "$a4"
hasnt "R8 ...never Recoverable with manual action" "Recoverable with manual action" "$a4"; hasnt "R8 ...never Fully restored" "Fully restored" "$a4"
has "R8 gate CONTROL-INCONCLUSIVE" "A-prime-T4a CONTROL-INCONCLUSIVE" "$(cat "$Ee/obs/gates.txt")"
has "R8 manual.log records the failed attempt" "manual-hn-attach-result failed:send-text:pane_not_found" "$(cat "$Ee/manual.log")"
chk "R8 no Enter followed the failed send-text (it is the last send)" "pw1 text hn-attach" "$(tail -n 1 "$Ee/sends.log" | cut -d" " -f2-4)"
has "R8 the registered-resume instance is recorded" "expected=1000" "$(cat "$Ee/obs/A-prime-T4a-manual.txt")"
ctlsetup; touch "$SIM/attach-registered"; r=$(runstep ctl); chk "R8b delivered manual action, but a registered-resume-form instance: ctl completes" 0 "$r"
has "R8b ...A'-T4a not attributable to the manual action" "A-prime-T4a	same	manual-unattributed" "$(cat "$Ee/events.tsv")"
ctlsetup; runstep ctl >/dev/null; has "R8c delivered and attributable manual action stays CONTROL (Recoverable with manual action)" "A-prime-T4a	same	manual	no-new-backup	Recoverable with manual action" "$(cat "$Ee/events.tsv")"; chk "R8c ...gate CONTROL (exact line)" "A-prime-T4a CONTROL" "$(grep "^A-prime-T4a " "$Ee/obs/gates.txt")"
# 9. D-T4a: zero manual actions and zero sends still required for automatic
evsetup; r=$(runstep t4a); chk "R9 D-T4a automatic restore completes" 0 "$r"; has "R9 D-T4a gate PASS" "D-T4a PASS" "$(cat "$Ee/obs/gates.txt")"
chk "R9 D-T4a: zero harness sends" 0 "$(grep -c . "$Ee/sends.log" 2>/dev/null || echo 0)"; chk "R9 D-T4a: zero manual actions" 0 "$(grep -c . "$Ee/manual.log" 2>/dev/null || echo 0)"
# 10. review follow-ups: unreadable inputs never count as "nothing connected" / "bound"; every delivery outcome has its own class
ctlsetup; touch "$SIM/fail-hnlog"; r=$(runstep t1); chk "R10 D-T1 with an unreadable hn-attach log STOPs before attaching (exit 3)" 3 "$r"
has "R10 ...ownership cannot be established" "hn-attach log is unreadable" "$(cat "$Ee/STOPPED")"; hasnt "R10 ...no pane created" "workspace create" "$(tail -n 5 "$SIM/kubectl-calls")"
ctlsetup; touch "$SIM/fail-counter-log"; r=$(runstep t1); chk "R11 D-T1 whose pre-send counter read fails STOPs (exit 3)" 3 "$r"
has "R11 ...classified Delivery not measured, never delivered or Lost" "D-T1	same	na	not-applicable	Delivery not measured (identity unchanged)" "$(cat "$Ee/events.tsv")"
has "R11 ...the send is recorded unbound (empty after_n)" "probe1 sent after_n=" "$(cat "$Ee/inputs.tsv")"
ctlsetup; touch "$SIM/ack-not-in-pane"; r=$(ACK_WAIT_POLLS=2 runstep t1); chk "R12 ACK in the counter log but never in the pane STOPs (exit 3)" 3 "$r"
has "R12 ...classified pane verification failed, identity unchanged" "D-T1	same	na	not-applicable	Probe delivered, pane verification failed (identity unchanged)" "$(cat "$Ee/events.tsv")"
ctlsetup; printf 'pid=999\nstart=1\nnonce=zzzz\nprocstart=1\n' >"$SIM/ident"; touch "$SIM/get-fail"; r=$(runstep t1); chk "R13 ACK identity differs while the capture fails: STOP (exit 3)" 3 "$r"
has "R13 ...still Lost (the counter's own ACK is identity evidence)" "D-T1	changed	na	not-applicable	Lost" "$(cat "$Ee/events.tsv")"
ctlsetup; touch "$SIM/drop-input"; r=$(ACK_WAIT_POLLS=2 runstep ctl); chk "R14 an undelivered A'-T1 probe STOPs ctl (exit 3)" 3 "$r"
has "R14 ...A'-T1 classified Probe not delivered (never Lost)" "A-prime-T1	same	na	not-applicable	Probe not delivered (identity unchanged)" "$(cat "$Ee/events.tsv")"

echo "== 5g3. PR #62 owner review: A' attribution fallback (R1) and the stale-ACK equality boundary (R2)"
# R1: only a positively attributed manual restore is CONTROL; nothing falls back to manual or none
ctlsetup; touch "$SIM/attach-fails.3"; r=$(runstep ctl); a4=$(grep '^A-prime-T4a	' "$Ee/events.tsv")
has "OR1 delivered manual action, NO instance started: A'-T4a inconclusive (manual-unattributed)" "A-prime-T4a	same	manual-unattributed" "$a4"
hasnt "OR1 ...never none" "	none	" "$a4"; hasnt "OR1 ...never Recoverable with manual action" "Recoverable with manual action" "$a4"
has "OR1 ...gate CONTROL-INCONCLUSIVE" "A-prime-T4a CONTROL-INCONCLUSIVE" "$(cat "$Ee/obs/gates.txt")"
chk "OR1 ...and the control-pane release cannot be verified (no instance of the pane in the log): STOP" 3 "$r"; has "OR1 ...named" "release unverifiable" "$(cat "$Ee/STOPPED")"
ctlsetup; touch "$SIM/attach-nobaseline.3"; r=$(runstep ctl); a4=$(grep '^A-prime-T4a	' "$Ee/events.tsv")
chk "OR2 unknown attribution (instance without a baseline line): ctl completes" 0 "$r"
has "OR2 ...A'-T4a inconclusive (manual-unattributed)" "A-prime-T4a	same	manual-unattributed" "$a4"; has "OR2 ...gate CONTROL-INCONCLUSIVE" "A-prime-T4a CONTROL-INCONCLUSIVE" "$(cat "$Ee/obs/gates.txt")"
has "OR2 ...attribution recorded as unknown" "expected=unknown connected=1 pane=pw1" "$(cat "$Ee/obs/A-prime-T4a-manual.txt")"
ctlsetup; r=$(runstep ctl); chk "OR3 valid manual control (delivered, harness-typed, connected in the control pane): ctl completes" 0 "$r"
has "OR3 ...A'-T4a manual, Recoverable with manual action" "A-prime-T4a	same	manual	no-new-backup	Recoverable with manual action" "$(cat "$Ee/events.tsv")"; chk "OR3 ...gate CONTROL (exact line)" "A-prime-T4a CONTROL" "$(grep "^A-prime-T4a " "$Ee/obs/gates.txt")"; hasnt "OR3 ...not inconclusive" "INCONCLUSIVE" "$(cat "$Ee/obs/gates.txt")"
chk "OR4 gate: anything but manual is CONTROL-INCONCLUSIVE (none, undelivered, unattributed)" "CONTROL-INCONCLUSIVE CONTROL-INCONCLUSIVE CONTROL-INCONCLUSIVE CONTROL" "$(L stub-exec 'echo $(gate A-prime-T4a same none acquired ok) $(gate A-prime-T4a same manual-undelivered acquired ok) $(gate A-prime-T4a same manual-unattributed acquired ok) $(gate A-prime-T4a same manual acquired ok)')"
# R2: ACK binding min_n = max(after_n, prior_ack_n + 1); the pinned counter ACKs with the CURRENT tick n
W2='echo wpod-1 >"$E/wpod"; echo sid-1 >"$E/sbx_id"; echo wuid-1 >"$E/wuid"; echo agent >"$E/wctr";'
newsim; touch "$SIM/dyn" "$SIM/deliver" "$SIM/drop-input"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; printf '1.0 t ACK q1 pid=100 start=4242 nonce=abcd n=5\n' >"$SIM/counter.log"
o=$(L stub-exec "$W2"' type_when_ready pw1 q1; fetch_acks; echo "B=[$(agent_ack_line q1 "$TW_MIN_N")]"; input_account' 2>&1)
has "OQ1 stale ACK with n < after_n is not delivery" "B=[]" "$o"; has "OQ1 ...accounting agrees" "delivered=0 sent_not_delivered=1" "$o"
newsim; touch "$SIM/deliver" "$SIM/drop-input"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; printf '1.0 t COUNT n=50\n1.1 t ACK q2 pid=100 start=4242 nonce=abcd n=50\n' >"$SIM/counter.log"
o=$(L stub-exec "$W2"' type_when_ready pw1 q2; fetch_acks; echo "B=[$(agent_ack_line q2 "$TW_MIN_N")] OLD=[$(agent_ack_line q2 "$TW_AFTER_N")]"; tail -n 1 "$E/inputs.tsv"; input_account' 2>&1)
has "OQ2 stale ACK with n == after_n is not delivery" "B=[]" "$o"; has "OQ2 ...(the former n >= after_n rule would have accepted it)" "OLD=[ACK q2 pid=100 start=4242 nonce=abcd n=50]" "$o"
has "OQ2 ...binding recorded" "sent after_n=50 prior_ack_n=50 min_n=51" "$o"; has "OQ2 ...accounting agrees" "delivered=0 sent_not_delivered=1" "$o"
newsim; touch "$SIM/deliver" "$SIM/ack-same-tick"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; printf '1.0 t COUNT n=50\n' >"$SIM/counter.log"
o=$(L stub-exec "$W2"' type_when_ready pw1 q3; fetch_acks; echo "B=[$(agent_ack_line q3 "$TW_MIN_N")]"; tail -n 1 "$E/inputs.tsv"; input_account' 2>&1)
has "OQ3 genuine new ACK in the same tick (n == after_n) IS delivery" "B=[ACK q3 pid=100 start=4242 nonce=abcd n=50]" "$o"; has "OQ3 ...min_n = after_n when no prior same-word ACK" "after_n=50 prior_ack_n=0 min_n=50" "$o"; has "OQ3 ...accounting agrees" "delivered=1 sent_not_delivered=0" "$o"
newsim; touch "$SIM/deliver"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; printf '1.0 t ACK q4 pid=100 start=4242 nonce=abcd n=40\n1.1 t COUNT n=50\n' >"$SIM/counter.log"
o=$(L stub-exec "$W2"' type_when_ready pw1 q4; fetch_acks; echo "B=[$(agent_ack_line q4 "$TW_MIN_N")]"; input_account' 2>&1)
has "OQ3b genuine new ACK after an older same-word ACK is delivery (the new n)" "B=[ACK q4 pid=100 start=4242 nonce=abcd n=51]" "$o"; has "OQ3b ...accounting agrees" "delivered=1 sent_not_delivered=0" "$o"
newsim; touch "$SIM/deliver" "$SIM/fail-counter-log"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"
o=$(L stub-exec "$W2"' type_when_ready pw1 q5; echo "MIN=[$TW_MIN_N]"; tail -n 1 "$E/inputs.tsv"; input_account' 2>&1)
has "OQ4 unreadable counter read: no binding" "MIN=[]" "$o"; has "OQ4 ...recorded empty" "after_n= prior_ack_n= min_n=" "$o"; has "OQ4 ...unbound, never delivered" "delivered=0 sent_not_delivered=1 readonly_probes=0 readonly_probes_delivered=0 unbound=1" "$o"
newsim; touch "$SIM/deliver"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"
o=$(L stub-exec "$W2"' type_when_ready pw1 q6; echo "MIN=[$TW_MIN_N]"; input_account' 2>&1)
has "OQ4b empty counter read: no binding (a running counter always has rows)" "MIN=[]" "$o"; has "OQ4b ...unbound, never delivered" "delivered=0 sent_not_delivered=1 readonly_probes=0 readonly_probes_delivered=0 unbound=1" "$o"
ctlsetup; touch "$SIM/ack-same-tick"; r=$(runstep t1); chk "OQ5 D-T1 with a same-tick ACK: delivered (exit 0)" 0 "$r"; runstep report >/dev/null
has "OQ5 ...report accounting agrees with verification" "delivered=1 sent_not_delivered=0" "$(cat "$Ee/obs/input-account.txt")"
ctlsetup; touch "$SIM/drop-input"; r=$(ACK_WAIT_POLLS=2 runstep t1); runstep report >/dev/null
has "OQ5b D-T1 not delivered: report accounting agrees with the event" "delivered=0 sent_not_delivered=1" "$(cat "$Ee/obs/input-account.txt")"
# R1 coverage (independent review): exit-class rewrite, unreadable log, another pane, mixed log
ctlsetup; touch "$SIM/restart-exited-instance"; r=$(runstep ctl); a4=$(grep '^A-prime-T4a	' "$Ee/events.tsv")
has "OR5 attributable manual instance present..." "expected=none connected=1 pane=pw1" "$(cat "$Ee/obs/A-prime-T4a-manual.txt")"
has "OR5 ...but the wrapper exit class ends the restore (rc=12): inconclusive, never none" "A-prime-T4a	same	manual-unattributed" "$a4"; chk "OR5 ...gate" "A-prime-T4a CONTROL-INCONCLUSIVE" "$(grep '^A-prime-T4a ' "$Ee/obs/gates.txt")"
ctlsetup; touch "$SIM/fail-hnlog-after-restart"; r=$(runstep ctl); a4=$(grep '^A-prime-T4a	' "$Ee/events.tsv")
has "OR6 unreadable hn-attach log after the restart: A'-T4a inconclusive" "A-prime-T4a	same	manual-unattributed" "$a4"; chk "OR6 ...and the release STOPs (unverifiable)" 3 "$r"
ctlsetup; echo pw7 >"$SIM/attach-pane.3"; r=$(runstep ctl); a4=$(grep '^A-prime-T4a	' "$Ee/events.tsv")
has "OR7 connected harness-typed instance in ANOTHER pane: not attributable" "A-prime-T4a	same	manual-unattributed" "$a4"; chk "OR7 ...gate" "A-prime-T4a CONTROL-INCONCLUSIVE" "$(grep '^A-prime-T4a ' "$Ee/obs/gates.txt")"
ctlsetup; touch "$SIM/resume-on-restart"; r=$(runstep ctl); a4=$(grep '^A-prime-T4a	' "$Ee/events.tsv")
chk "OR8 mixed log (registered resume + valid manual instance): ctl completes" 0 "$r"; has "OR8 ...not attributable" "A-prime-T4a	same	manual-unattributed" "$a4"; chk "OR8 ...gate" "A-prime-T4a CONTROL-INCONCLUSIVE" "$(grep '^A-prime-T4a ' "$Ee/obs/gates.txt")"
# R2 coverage: the prior_ack_n + 1 branch accepting a genuine ACK; a later same-word ACK never credits an earlier undelivered send
newsim; touch "$SIM/deliver"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"; printf '1.0 t COUNT n=50\n1.1 t ACK q8 pid=100 start=4242 nonce=abcd n=50\n' >"$SIM/counter.log"
o=$(L stub-exec "$W2"' type_when_ready pw1 q8; fetch_acks; echo "B=[$(agent_ack_line q8 "$TW_MIN_N")]"; tail -n 1 "$E/inputs.tsv"; input_account' 2>&1)
has "OQ3c prior same-word ACK at after_n: min_n = prior + 1 and the genuine new ACK (n=51) is delivery" "B=[ACK q8 pid=100 start=4242 nonce=abcd n=51]" "$o"; has "OQ3c ...binding" "after_n=50 prior_ack_n=50 min_n=51" "$o"; has "OQ3c ...accounting agrees" "delivered=1 sent_not_delivered=0" "$o"
newsim; touch "$SIM/dyn" "$SIM/deliver" "$SIM/drop-input"; cp "$SC/lease/ready.txt" "$SIM/pane-pw1"
o=$(L stub-exec "$W2"' type_when_ready pw1 q9; rm -f "$SIM/drop-input"; type_when_ready pw1 q9; fetch_acks; input_account' 2>&1)
has "OQ6 same word sent twice, only the second delivered: the later ACK does not credit the earlier send" "delivered=1 sent_not_delivered=1" "$o"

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
SCAN_CLEAN='scan_version 2\nproc_root /proc\nself_pid 7\nproc_pids 5\nproc_hits 0\nproc_hit_fields 0\nproc_unreadable 0\nproc_gone 0\nfiles_with_key_or_jwt /home/herdr 0 ok\nfiles_with_key_or_jwt /run/herdr 0 absent\nfiles_with_key_or_jwt /tmp 0 ok\noidc_token_json 0 ok\nscan_complete 1\n'   # a complete version-2 scan with nothing found
evsetup; printf "$SCAN_CLEAN" >"$SIM/scan"; r=$(runstep t8); chk "T8 clean scan, blocked egress, same policy" 0 "$r"; has "T8 marks the not-D1 items" "not-applicable-D1" "$(cat "$Ee/obs/t8-items.txt")"
evsetup; printf "${SCAN_CLEAN/\/home\/herdr 0 ok//home/herdr 1 ok}" >"$SIM/scan"; r=$(runstep t8); chk "T8: a key-shaped file in the Herdr pod STOPs" 3 "$r"; [ -e "$Ee/obs/secret-hit" ] && ok "  ...as a secret hit" || bad "  no obs/secret-hit"
evsetup; printf "${SCAN_CLEAN/proc_hits 0\\nproc_hit_fields 0/proc_hit pid=9 comm=ssh field=cmdline type=jwt\\nproc_hits 1\\nproc_hit_fields 1}" >"$SIM/scan"; r=$(runstep t8); chk "T8: a v2 /proc hit STOPs" 3 "$r"; [ -e "$Ee/obs/secret-hit" ] && ok "  ...as a secret hit (existing security STOP)" || bad "  no obs/secret-hit"; has "  ...the stop names the rule" "found outside the excluded paths" "$(cat "$SC/step.out")"
evsetup; printf 'files_with_key_or_jwt /home/herdr 0\nfiles_with_key_or_jwt /run/herdr 0\nfiles_with_key_or_jwt /tmp 0\noidc_token_json 0\nproc_hits 0\n' >"$SIM/scan"; r=$(runstep t8); chk "T8: a pinned (v1) all-zero scan is not clean: STOPs" 3 "$r"; [ -e "$Ee/obs/secret-scan-incomplete" ] && ok "  ...as incomplete, not as a hit" || bad "  no obs/secret-scan-incomplete"; [ ! -e "$Ee/obs/secret-hit" ] && ok "  ...and no secret hit is recorded" || bad "  secret-hit recorded for an incomplete scan"
evsetup; : >"$SIM/scan"; r=$(runstep t8); chk "T8: empty scan output STOPs as incomplete" 3 "$r"; has "  ...the stop says unmeasured, not clean" "isolation unmeasured, not clean" "$(cat "$SC/step.out")"
evsetup; printf "${SCAN_CLEAN/proc_unreadable 0/proc_unreadable pid=3 comm=x field=environ\\nproc_unreadable 1}" >"$SIM/scan"; r=$(runstep t8); chk "T8: an unreadable process field STOPs as incomplete" 3 "$r"; [ -e "$Ee/obs/secret-scan-incomplete" ] && ok "  ...recorded as incomplete" || bad "  not recorded as incomplete"
evsetup; printf "$SCAN_CLEAN" >"$SIM/scan"; echo 1 >"$SIM/scan-rc"; r=$(runstep t8); chk "T8: a complete-looking scan with a failed exec STOPs as incomplete" 3 "$r"; [ -e "$Ee/obs/secret-scan-incomplete" ] && ok "  ...recorded as incomplete (exec_rc)" || bad "  failed exec not recorded"
evsetup; printf "$SCAN_CLEAN" >"$SIM/scan"; echo reachable >"$SIM/egress"; r=$(runstep t8); chk "T8: external egress from the Herdr pod reachable STOPs" 3 "$r"
evsetup; printf "$SCAN_CLEAN" >"$SIM/scan"; printf '{"id":"sid-1","name":"exp008d-1128-1200","workspace":"exp008d","labels":{"exp008.run":"1128-1200"},"spec":{"policy":{"changed":true}}}' >"$SIM/sbx-json"; echo base >"$Ee/obs/policy-hash-base.txt"; r=$(runstep t8); chk "T8: sandbox policy hash change STOPs" 3 "$r"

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
# (the workload-pod context lets type_when_ready read the counter before each send: the after_n binding; RUN 1202-1636)
printf '1.0 t COUNT n=1\n' >"$SIM/counter.log"
o=$(L stub-exec 'echo wpod-1 >"$E/wpod"; echo sid-1 >"$E/sbx_id"; echo wuid-1 >"$E/wuid"; echo agent >"$E/wctr"; type_when_ready pw1 got; type_when_ready pw1 lost; probe_noop pw1; type_readonly_probe pw1 ro1; printf "x ACK got pid=1 start=2 nonce=3 n=4\n" >"$E/agent-acks.txt"; input_account' 2>&1)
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
newsim; o=$(sr 'echo x >"$E/obs/secret-scan-incomplete"'); has "stop rule: incomplete secret scan" "secret scan incomplete or ambiguous" "$o"; hasnt "  does not continue" SURVIVED "$o"
newsim; o=$(sr 'echo c >"$E/obs/policy-changed"'); has "stop rule: sandbox policy change" "policy hash changed" "$o"
newsim; o=$(sr 'echo "rpc error: Unauthenticated" >"$E/hn.log"; scan_hnlog_for_refusal "$E/hn.log"'); has "stop rule: credential refusal in the hn-attach log" "credential refusal" "$o"
newsim; o=$(L stub-exec 'WALL_MAX=0; T_START=$(( $(ems) - 5000 )); stop_rules; echo SURVIVED' 2>&1); has "stop rule: wall clock" "wall clock" "$o"
printf "$SCAN_CLEAN" >"$SC/scan0.txt"; printf "${SCAN_CLEAN/oidc_token_json 0 ok/oidc_token_json 1 ok}" >"$SC/scan1.txt"; printf 'proc_hits 2\n' >"$SC/scan2.txt"
chk "secret scan: complete v2, all zero is clean" clean "$(L dry-run "secret_scan_verdict $SC/scan0.txt")"
chk "secret scan: oidc_token.json found" hit "$(L dry-run "secret_scan_verdict $SC/scan1.txt")"
chk "secret scan: a /proc count alone is a hit" hit "$(L dry-run "secret_scan_verdict $SC/scan2.txt")"
echo "== 5h2. T8 secret-scan regression (tests/d1/scan.sh: root cause + v2 scanner)"
so=$(env -i HOME="$HOME" PATH="/usr/bin:/bin" bash "$T/scan.sh" 2>&1); src=$?
grep -E '^(FAIL|SKIP) ' <<<"$so"; sl=$(tail -n 1 <<<"$so")
[ "$src" = 0 ] && ok "scan.sh: $sl" || bad "scan.sh: $sl"
# ticks and identity compare
printf '1000.100 2026 COUNT n=1\n1001.100 2026 COUNT n=2\n1002.100 2026 COUNT n=3\n1003.100 2026 COUNT n=4\n' >"$SC/ctr.log"
chk "ticks strictly inside the window" "ticks=2 consecutive=yes" "$(L dry-run "ticks_in_window $SC/ctr.log 1000500 1003000 0")"
printf '1000.100 2026 COUNT n=1\n1001.100 2026 COUNT n=2\n1002.100 2026 COUNT n=9\n' >"$SC/ctr2.log"
chk "a gap in n is reported" "ticks=3 consecutive=no" "$(L dry-run "ticks_in_window $SC/ctr2.log 0 9999999 0")"
printf 'pid=1\nstart=2\nnonce=n\nprocstart=2\npod_uid=u\nmain_process_started_at_ms=1000\n' >"$SC/i1"; sed 's/nonce=n/nonce=m/' "$SC/i1" >"$SC/i2"; sed 's/pod_uid=u/pod_uid=v/' "$SC/i1" >"$SC/i3"; sed '$d' "$SC/i1" >"$SC/i4"
chk "ident same" same "$(L dry-run "ident_cmp $SC/i1 $SC/i1")"; chk "ident: nonce differs" changed "$(L dry-run "ident_cmp $SC/i1 $SC/i2")"
chk "ident: workload pod UID differs" changed "$(L dry-run "ident_cmp $SC/i1 $SC/i3")"; chk "ident: incomplete capture is not 'same'" changed "$(L dry-run "ident_cmp $SC/i1 $SC/i4")"

echo "== 9. start-up refusals"
newsim; o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" D1_WORKSPACE=exp008d HX_D1="$HXD" "$D/d1/staged1.sh" 1128-1200 pre 2>&1); chk "dry-run without KUBECONFIG=/dev/null refused (exit 2)" 2 "$?"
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
# RUN 1202-0727 regression: HN_ATTACH_STATE_DIR was the hn-attach-run emptyDir mount point itself (root-owned), so the
# entrypoint's chmod 0700 failed (EPERM) and herdr-0 crash-looped. It must be a strict child of that mount (UID-1000-created),
# and the harness's fixed hnlog script must read <that dir>/hn-attach.log (hn-attach writes $HN_ATTACH_STATE_DIR/hn-attach.log).
def state_child(ctr, vols):
    mp = [m["mountPath"] for m in ctr["volumeMounts"] if m["name"] == "hn-attach-run"]
    sd = [e["value"] for e in ctr["env"] if e["name"] == "HN_ATTACH_STATE_DIR"]
    ok = len(mp) == 1 and len(sd) == 1 and vols["hn-attach-run"]["emptyDir"].get("medium") == "Memory"
    return (sd[0] if ok and sd[0].startswith(mp[0].rstrip("/") + "/") and "/.." not in sd[0] else None)
sts_sd = state_child(c, vols)
t("Herdr pod: HN_ATTACH_STATE_DIR is a strict child of the tmpfs hn-attach-run mount, not its root", sts_sd == "/run/hn-attach/state")
t("P3 pod: HN_ATTACH_STATE_DIR is a strict child of its tmpfs hn-attach-run mount, not its root", sts_sd is not None and state_child(p3c, {v["name"]: v for v in p3s["volumes"]}) == sts_sd)
hnlog = re.search(r"^\s*\[hnlog\]='f=(\S+); if \[ -e \"\$f\" \]; then cat -- \"\$f\"; else echo hn-attach-log=absent; fi'$", open(sys.argv[2]).read(), re.M)
t("harness hnlog reads <HN_ATTACH_STATE_DIR>/hn-attach.log", hnlog is not None and sts_sd is not None and hnlog.group(1) == sts_sd + "/hn-attach.log")
bad = [n for n, ok in res if not ok]
for n, ok in res: print(("ok   " if ok else "FAIL ") + n)
sys.exit(1 if bad else 0)
PY
o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" UV_CACHE_DIR="$HOME/.cache/uv" uv run --no-project --offline --with pyyaml python -I "$SC/check.py" "$SC/r" "$D/d1/lib.sh" 2>&1); rc=$?
while IFS= read -r l; do case $l in "ok   "*) PASS=$((PASS + 1)); echo "ok   manifest: ${l#ok   }" ;; "FAIL "*) FAIL=$((FAIL + 1)); echo "FAIL manifest: ${l#FAIL }" ;; *) [ -n "$l" ] && { FAIL=$((FAIL + 1)); echo "FAIL manifest check: $l"; } ;; esac; done <<<"$o"
rm -rf "$SC/r2"; env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" RUN=1128-1200 HERDR_IMAGE=ghcr.io/x/h@sha256:$(printf 'a%.0s' {1..64}) GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=cred POD_GATEWAY_NAME=gwx IDP_CIDR=192.0.2.0/24 RENDER_ALLOW_PLACEHOLDER=1 "$D/k8s/render.sh" "$SC/r2" >/dev/null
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
n=$(grep -c 'KUBECTL_BIN' <<<"$body"); chk "KUBECTL_BIN is referenced only in _kargv and the live preconditions (d1_init; --net-only check, freeze, site-key allowlist)" 4 "$n"
n=$(grep 'KUBECTL_BIN' <<<"$body" | grep -c -E '^\s*(\[\[ \$\{KUBECTL_BIN:-\} = /\*|readonly CTX KUBECTL_BIN)'); chk "...the two --net-only references are the precondition and the freeze, not invocations" 2 "$n"
n=$(grep -E '(^|[;&|(`]|\$\()\s*"?(kubectl|\$\{?KUBECTL_BIN)' <<<"$body" | wc -l); chk "no raw kubectl invocation outside _kargv" 0 "$n"
n=$(grep -E '(^|[;&|(`]|\$\()\s*"?(openshell|\$\{?OPENSHELL_BIN)' <<<"$body" | grep -v 'KUBECTL' | wc -l); chk "no raw openshell invocation outside _exec" 0 "$n"
has "_kargv is used by client_start, KP3 and _exec" "_kargv" "$(sed -n '/^client_start()/,/^# ------/p' "$D/d1/lib.sh")"
lv_kargv() { newsim; mkdir -p "$SC/lv2"; printf 'D1-approved-by-owner\n1128-1200\n' >"$SC/lv2/owner-approval-d1"; env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" D1_WORKSPACE=exp008d HX_D1="$SC/lv2" CTX=ctx1 KUBECTL_BIN=/x/kubectl OPENSHELL_BIN=/x/o bash -c ". '$D/d1/lib.sh'; D1_MODE=live; d1_init 1128-1200 && _kargv ${1:-} && echo \"\${KARGV[*]}\""; }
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
  printf '%b\n' "${c#*:}" >"$SC/ap/owner-approval-d1"; o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" D1_WORKSPACE=exp008d HX_D1="$SC/ap" CTX=c KUBECTL_BIN=/bin/true OPENSHELL_BIN=/bin/true bash -c ". '$D/d1/lib.sh'; D1_MODE=live; d1_init 1128-1200" 2>&1); rc=$?
  if [ "${c%%:*}" = ok ]; then chk "approval file with the line and the RUN id is accepted by d1_init" 0 "$rc"; else chk "approval file '${c%%:*}' is refused" 2 "$rc"; fi; done
newsim; mkdir -p "$SC/lv3"; printf 'D1-approved-by-owner\n1128-1200\n' >"$SC/lv3/owner-approval-d1"
live() { env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" D1_WORKSPACE=exp008d HX_D1="$SC/lv3" CTX=c KUBECTL_BIN=/bin/true OPENSHELL_BIN=/bin/true "$@" "$D/d1/staged1.sh" --live 1128-1200 pre 2>&1; }
o=$(live); chk "live: unset site parameters refused (exit 2)" 2 "$?"; has "...names the missing parameter" "must be set explicitly" "$o"
full="GATEWAY_SVC_DNS=openshell.gateway-ns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=c1 PROBE_HOST=probe.invalid LIVE_HERDR_NS=livens STORAGE_CLASS=sc1 POD_GATEWAY_NAME=gwx OIDC_EXPECT_ISSUER=https://idp.test.example/o/ OIDC_EXPECT_CLIENT_ID=cid OIDC_EXPECT_AUDIENCE=aud"
o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" D1_WORKSPACE=exp008d HX_D1="$SC/lv3" CTX=c KUBECTL_BIN=/bin/true OPENSHELL_BIN=/bin/true $full "$D/d1/staged1.sh" --live 1128-1200 pre 2>&1); rc=$?; chk "live: the placeholder gateway DNS is refused (exit 2)" 2 "$rc"; has "...placeholder text" "placeholder value" "$o"
o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" D1_WORKSPACE=exp008d HX_D1="$SC/lv3" CTX=c KUBECTL_BIN=/bin/true OPENSHELL_BIN=/bin/true GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gateway-ns POD_GATEWAY_NAME=gwx OIDC_EXPECT_ISSUER=https://idp.test.example/o/ OIDC_EXPECT_CLIENT_ID=cid OIDC_EXPECT_AUDIENCE=aud GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=c1 PROBE_HOST=probe.invalid LIVE_HERDR_NS=livens STORAGE_CLASS=sc1 "$D/d1/staged1.sh" --live 1128-1200 pre 2>&1); chk "live: the placeholder GATEWAY_NS is refused" 2 "$?"
rr() { env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" RUN=1128-1200 HERDR_IMAGE=ghcr.io/x/h@sha256:$(printf 'a%.0s' {1..64}) GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=cred POD_GATEWAY_NAME=gwx "$@" "$D/k8s/render.sh" "$SC/rl" 2>&1; }
rr >/dev/null; chk "render (non-placeholder mode) requires LIVE_HERDR_NS and STORAGE_CLASS explicitly" 2 "$?"
rr LIVE_HERDR_NS=livens >/dev/null; chk "render: STORAGE_CLASS alone is not enough" 2 "$?"
o=$(rr LIVE_HERDR_NS=livens STORAGE_CLASS=fast-ssd); chk "render with both set" 0 "$?"; has "storage class parameterized" "storageClassName: fast-ssd" "$(cat "$SC/rl/herdr-statefulset.yaml")"; has "live namespace parameterized" "kubernetes.io/metadata.name: livens" "$(cat "$SC/rl/herdr-statefulset.yaml")"
rr RENDER_ALLOW_PLACEHOLDER=1 >/dev/null; chk "render with RENDER_ALLOW_PLACEHOLDER=1 keeps the documented defaults" 0 "$?"; has "default storage class longhorn" "storageClassName: longhorn" "$(cat "$SC/rl/herdr-statefulset.yaml")"

echo "== 13. D1 credential-file preflight (owner review #55 item 3; parser and harness wiring only, no cluster)"
cp_case() { printf '%b' "$2" >"$SC/cp-$1.txt"; L dry-run "cred_preflight_ok '$SC/cp-$1.txt' 1000 1000"; }
o=$(cp_case ok 'uid=1000 gid=1000 groups=1000\ntarget=regular file|440|0|1000\nreadable=yes\n'); chk "preflight: 0440 root:fsGroup, readable -> ok" 0 "$?"; has "...records mode and owner" "ok mode=440 owner=0:1000" "$o"
cp_case own 'uid=1000 gid=1000 groups=1000\ntarget=regular file|400|1000|1000\nreadable=yes\n' >/dev/null; chk "preflight: 0400 owned by uid 1000 -> ok" 0 "$?"
o=$(cp_case unread 'uid=1000 gid=1000 groups=1000\ntarget=regular file|400|0|1000\nreadable=no\n'); chk "preflight: 0400 root-owned, not openable -> refused" 1 "$?"; has "...names fsGroup/defaultMode" "check fsGroup and the Secret defaultMode" "$o"
o=$(cp_case world 'uid=1000 gid=1000 groups=1000\ntarget=regular file|444|0|1000\nreadable=yes\n'); chk "preflight: world-readable -> refused" 1 "$?"; has "...world bits" "world permission bits" "$o"
o=$(cp_case wr 'uid=1000 gid=1000 groups=1000\ntarget=regular file|640|0|1000\nreadable=yes\n'); chk "preflight: writable -> refused" 1 "$?"
o=$(cp_case root 'uid=0 gid=0 groups=0\ntarget=regular file|440|0|1000\nreadable=yes\n'); chk "preflight: container running as root -> refused" 1 "$?"
o=$(cp_case nofsg 'uid=1000 gid=1000 groups=1000,5\ntarget=regular file|440|0|1000\nreadable=yes\n'); chk "preflight: groups list containing 1000 with others -> ok" 0 "$?"
o=$(cp_case nog 'uid=1000 gid=2000 groups=2000\ntarget=regular file|440|0|1000\nreadable=yes\n'); chk "preflight: fsGroup not applied -> refused" 1 "$?"
o=$(cp_case miss 'uid=1000 gid=1000 groups=1000\ntarget=missing\nreadable=no\n'); chk "preflight: missing file -> refused" 1 "$?"
o=$(cp_case other 'uid=1000 gid=1000 groups=1000\ntarget=regular file|440|0|0\nreadable=yes\n'); chk "preflight: root:root 0440 -> refused (neither uid nor fsGroup)" 1 "$?"
o=$(cp_case dir 'uid=1000 gid=1000 groups=1000\ntarget=directory|550|0|1000\nreadable=yes\n'); chk "preflight: a directory -> refused" 1 "$?"
s_cp=$(grep -c 'credperm\|readable=yes' "$Ed/transcript.txt"); chk "dry-run transcript runs the preflight once, in the herdr step" 1 "$s_cp"
hasnt "the preflight script never reads the file content (no cat/head/source of the credential)" "cat -- \"\$f\"" "$(grep -F 'readable=yes' "$D/d1/lib.sh")"
n=$((n + 1000)); newsim; S stub-exec 1128-1200 pre >/dev/null 2>&1 </dev/null; S stub-exec 1128-1200 apply >/dev/null 2>&1 </dev/null   # fresh sim index (subshell newsim calls do not advance n)
printf 'uid=1000 gid=1000 groups=1000\ntarget=regular file|400|0|1000\nreadable=no\n' >"$SIM/credperm"
o=$(S stub-exec 1128-1200 herdr 2>&1 </dev/null); rc=$?; chk "stub-exec herdr step stops (exit 3) on an unreadable credential file" 3 "$rc" || true; [ "$rc" = 3 ] || tail -n 4 <<<"$o"; has "...with the preflight reason" "credential file preflight failed" "$o"
n=$((n + 1)); newsim; S stub-exec 1128-1200 pre >/dev/null 2>&1 </dev/null; S stub-exec 1128-1200 apply >/dev/null 2>&1 </dev/null
o=$(S stub-exec 1128-1200 herdr 2>&1 </dev/null); chk "stub-exec herdr step passes the preflight on 0440 root:1000" 0 "$?"; has "...and records it" "ok mode=440 owner=0:1000" "$(cat "$HXD/run/1128-1200/e/obs/cred-preflight.txt" 2>/dev/null)"
r=$(cat "$SC/rl/herdr-statefulset.yaml" 2>/dev/null)
has "rendered StatefulSet: runAsUser 1000" "runAsUser: 1000" "$r"; has "rendered StatefulSet: fsGroup 1000" "fsGroup: 1000" "$r"; has "rendered StatefulSet: Secret defaultMode 0400" "defaultMode: 0400" "$r"

echo "== 14. owner-only identity check script (owner review #55 item 2; stub openshell, no IdP, no gateway)"
OCS=$D/d1/owner-identity-check.sh
oc() { # oc <sim> [extra env...]: run the owner script under env -i with the stub, parameters from env, the secret on stdin
  local sim=$1; shift; mkdir -p "$sim"
  printf 'yes\nS3cr3t-value-xyz\n' | env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" TMPDIR="$sim" OC_SIM="$sim" OC_TEST=1 \
    OPENSHELL_BIN="$T/stubs/openshell-owner" OC_ENDPOINT=https://gw.test:8080 OC_ISSUER=https://idp.test/realms/r OC_CLIENT_ID=cid-x OC_AUDIENCE=aud-x \
    OC_SCOPES="sandbox:read sandbox:write config:read" OC_SCRATCH_WS=scratch-ws OC_SCRATCH_SANDBOX=sbx-1 OC_OTHER_WS=default OC_OTHER_SANDBOX=sbx-2 \
    OC_ROLES_CLAIM=realm_access.roles OC_WORKSPACE_PROBES=yes OC_NEGCTL_VERIFIED=yes OC_TTY_OUT="$sim/tty.out" "$@" "$OCS" 2>&1; }
o=$(printf 'x\n' | env -i PATH=/usr/bin:/bin OPENSHELL_BIN=/bin/true "$OCS" 2>&1); chk "owner script refuses without a terminal (agent guard)" 2 "$?"
o=$(printf 'x\n' | env -i PATH=/usr/bin:/bin OC_TEST=1 OPENSHELL_BIN=/bin/true "$OCS" 2>&1); chk "OC_TEST is refused outside the test sentinel (KUBECONFIG=/dev/null)" 2 "$?"
O1=$SC/oc1; o=$(oc "$O1"); chk "owner script (RBAC-like stub) exits 0" 0 "$?"
nc=$(cat "$O1/n"); chk "openshell calls: 1 setup + whoami + 4 required + 2 optional probes" 8 "$nc"
chk "secret never appears in any argv" 0 "$(cat "$O1"/argv.* | grep -c 'S3cr3t')"
chk "secret is in the environment of exactly one call (gateway add)" 1 "$(grep -l 'OPENSHELL_OIDC_CLIENT_SECRET=S3cr3t-value-xyz' "$O1"/env.* | wc -l)"
has "...and that call is the setup" "gateway add" "$(cat "$O1/argv.1")"
chk "every call uses the same isolated HOME" 1 "$(grep -h '^HOME=' "$O1"/env.* | sort -u | wc -l)"
chk "every call uses the same isolated XDG_CONFIG_HOME" 1 "$(grep -h '^XDG_CONFIG_HOME=' "$O1"/env.* | sort -u | wc -l)"
chk "HOME is not the caller's HOME" 0 "$(grep -c -x "HOME=$HOME" "$O1/env.1")"
chk "caller env is not inherited (only PATH, HOME, XDG_CONFIG_HOME, OPENSHELL_NO_BROWSER, NO_GRAPHICS, LANG, secret on setup; PWD/SHLVL/_ from bash)" 0 "$(cat "$O1"/env.* | cut -d= -f1 | sort -u | grep -v -x -E 'PATH|HOME|XDG_CONFIG_HOME|OPENSHELL_NO_BROWSER|NO_GRAPHICS|LANG|OPENSHELL_OIDC_CLIENT_SECRET|PWD|SHLVL|_|OLDPWD' | wc -l)"
chk "no create/add-member/delete/exec/connect issued" 0 "$(cat "$O1"/argv.* | grep -c -E 'create|member add|delete|exec|connect|forward')"
hasnt "output: no secret" "S3cr3t" "$o"; hasnt "output: no subject (non-UUID, incl. the server's --subject hint)" "svc-principal" "$o"; hasnt "output: no endpoint" "gw.test" "$o"; hasnt "output: no issuer" "idp.test" "$o"
hasnt "output: no workspace name" "scratch-ws" "$o"; hasnt "output: no sandbox name" "sbx-" "$o"; hasnt "output: no JWT" "eyJ" "$o"
has "whoami subject redacted" '"subject": "<sa-subject>"' "$o"
has "claims: audience match reported as a boolean" '"aud_contains_gateway_audience": true' "$o"; has "claims: lifetime" '"lifetime_s": 300' "$o"; has "claims: roles at the claim path" '"roles_at_claim_path": ["openshell-user"]' "$o"
has "token cache mode reported" "token cache: present, mode 600" "$o"
O11=$SC/oc11; mkdir -p "$O11"; echo '["OpenShell Users"]' >"$O11/groups"; o=$(oc "$O11" OC_ROLES_CLAIM=groups OC_CLIENT_ID=aud-x)
has "groups claim: user role present" '"has_user_role": true' "$o"; has "groups claim: admin role absent" '"has_admin_role": false' "$o"; has "groups claim: exactly the user role" '"roles_exactly_user_role": true' "$o"
has "groups claim: string aud equal to the audience is a match" '"aud_contains_gateway_audience": true' "$o"; has "hashed sub reported as hex64 (not a UUID)" '"sub_shape": "hex64"' "$o"; hasnt "...and the 64-hex subject is never printed" "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "$o"
O12=$SC/oc12; mkdir -p "$O12"; echo '["OpenShell Users", "OpenShell Admins"]' >"$O12/groups"; o=$(oc "$O12" OC_ROLES_CLAIM=groups OC_CLIENT_ID=aud-x)
has "groups claim: an admin group is flagged" '"has_admin_role": true' "$o"; has "...and the role set is not exactly user" '"roles_exactly_user_role": false' "$o"
has "owner script defaults: roles claim groups (recorded B1)" 'roles_claim; recorded B1 value: groups)" groups' "$(cat "$OCS")"
has "owner script defaults: scopes include groups (Authentik emits the claim only for that scope)" '"openid groups sandbox:read sandbox:write config:read"' "$(cat "$OCS")"
has "R1 scratch list as expected" "R1   required" "$o"; has "R3: PermissionDenied not-a-member is the expected list denial" "as expected (PermissionDenied: not a member" "$o"; has "R4: masked NotFound for an existing <X>" "as expected (masked NotFound" "$o"
has "owner is shown what receives the secret (terminal only), then asked to confirm" "About to send the principal's secret" "$(cat "$O1/tty.out")"
hasnt "...and that confirmation is not in the postable output" "About to send" "$o"
O10=$SC/oc10; mkdir -p "$O10"; touch "$O10/rolehint"; o=$(oc "$O10"); has "a denial's error text is withheld (fixed category only)" "error text withheld by design" "$o"; hasnt "...no --subject hint text at all" "member add" "$o"; hasnt "...no subject in that output" "svc-principal" "$o"; has "...and the insufficient role is INCONCLUSIVE/UNEXPECTED, not as expected" "MISSING_ROLE" "$o"
has "W1 workspace list without workspace:read is INCONCLUSIVE, not an isolation result" "INCONCLUSIVE: the token lacks the scope" "$o"
has "cleanup reported" "cleanup: temporary HOME/XDG (registration + token cache) removed" "$o"
chk "temporary root removed" 0 "$(find "$O1" -maxdepth 1 -name 'hn-owner-check.*' | wc -l)"
O2=$SC/oc2; mkdir -p "$O2"; touch "$O2/authonly"; o=$(oc "$O2"); has "auth-only-like gateway: other workspace readable is flagged" "UNEXPECTED SUCCESS" "$o"
O3=$SC/oc3; mkdir -p "$O3"; touch "$O3/noscope"; o=$(oc "$O3"); has "missing sandbox:read on the scratch probe is an UNEXPECTED FAILURE / INCONCLUSIVE, never 'as expected'" "INCONCLUSIVE: the token lacks the scope" "$o"
O5=$SC/oc5; o=$(oc "$O5" OC_OTHER_SANDBOX=); has "R4 with a random absent sandbox name is INCONCLUSIVE (a member would also get NotFound)" "INCONCLUSIVE: <X> is a random absent name" "$o"
O6=$SC/oc6; o=$(oc "$O6" OC_ISSUER=http://idp.test/realms/r); chk "a non-https issuer is refused before the secret prompt" 2 "$?"; chk "...and openshell is never called" 0 "$(cat "$O6/n" 2>/dev/null || echo 0)"
O7=$SC/oc7; mkdir -p "$O7"; o=$(printf 'no\nS3cr3t-value-xyz\n' | env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" KUBECONFIG=/dev/null TMPDIR="$O7" OC_TEST=1 OPENSHELL_BIN="$T/stubs/openshell-owner" OC_ENDPOINT=https://gw.test:8080 OC_ISSUER=https://idp.test/r OC_CLIENT_ID=c OC_AUDIENCE=a OC_SCOPES=s OC_SCRATCH_WS=w1 OC_SCRATCH_SANDBOX= OC_OTHER_WS=default OC_OTHER_SANDBOX=x OC_ROLES_CLAIM=r OC_NEGCTL_VERIFIED=no OC_WORKSPACE_PROBES=no "$OCS" 2>&1); chk "no typed 'yes' -> nothing done (exit 2)" 2 "$?"; chk "...and openshell is never called" 0 "$(cat "$O7/n" 2>/dev/null || echo 0)"
O8=$SC/oc8; mkdir -p "$O8"; touch "$O8/authfail"; o=$(oc "$O8"); chk "a failed grant (gateway add rc 0, no token) exits 1" 1 "$?"; has "...and shows only the fixed category" "phase=SETUP rc=0 class=AUTH_REJECTED" "$o"; hasnt "...never the IdP's text" "invalid_client" "$o"; hasnt "...without the secret" "S3cr3t" "$o"
O9=$SC/oc9; o=$(oc "$O9" HNOC_SECRET=leak SECRET=leak2); chk "pre-set HNOC_SECRET/SECRET in the caller env do not break the run" 0 "$?"; chk "...and are not passed to openshell" 0 "$(cat "$O9"/env.* | grep -c -E '^(HNOC_SECRET|SECRET)=')"
echo "-- secret-bearing failure text never reaches the postable output (owner review of #56 item 1)"
leakfree() { # leakfree <label> <output>: no secret, Basic credential, JWT, raw IdP/gateway text
  local b; b=$(printf 'svc:%s' S3cr3t-value-xyz | base64 -w0)
  hasnt "$1: no secret" "S3cr3t" "$2"; hasnt "$1: no Basic credential" "$b" "$2"; hasnt "$1: no JWT" "eyJ" "$2"; hasnt "$1: no <jwt> placeholder either (text not echoed at all)" "<jwt>" "$2"
  hasnt "$1: no raw error text" "error_description" "$2"; hasnt "$1: no raw gateway text" "status: " "$2"; hasnt "$1: no tonic code text" "code: '" "$2"; hasnt "$1: no gateway hint" "platform admin" "$2"; }
O13=$SC/oc13; mkdir -p "$O13"; touch "$O13/leak-add"; o=$(oc "$O13"); chk "login failure (rc 1) exits 1" 1 "$?"; has "...category, rc and phase only" "setup failed: phase=SETUP rc=1 class=AUTH_REJECTED" "$o"; leakfree "login rc1" "$o"; chk "...temporary root (raw stderr) removed" 0 "$(find "$O13" -maxdepth 1 -name 'hn-owner-check.*' | wc -l)"
O14=$SC/oc14; mkdir -p "$O14"; touch "$O14/leak-add0"; o=$(oc "$O14"); chk "login failure (rc 0, no token) exits 1" 1 "$?"; has "...category only" "token cache: ABSENT (gateway add exits 0 even when the grant fails): phase=SETUP rc=0 class=AUTH_REJECTED" "$o"; leakfree "login rc0" "$o"
O15=$SC/oc15; mkdir -p "$O15"; touch "$O15/leak-who"; o=$(oc "$O15"); has "whoami failure: category only" "whoami failed: phase=READ-ONLY rc=1 class=UNAUTHENTICATED" "$o"; leakfree "whoami" "$o"
O16=$SC/oc16; mkdir -p "$O16"; touch "$O16/leak-probe"; o=$(oc "$O16"); has "probe failure: an unknown scope word is not echoed" "MISSING_SCOPE(unlisted)" "$o"; leakfree "probe" "$o"; hasnt "...and no probe line is 'as expected' for R1" "R1   required  sandbox list --workspace <scratch>  rc=1   OK" "$o"
O17=$SC/oc17; mkdir -p "$O17"; touch "$O17/leak-other"; o=$(oc "$O17"); leakfree "R3/R4/W2 other-workspace failures" "$o"; has "...R3 is INCONCLUSIVE, never 'as expected'" "R3   required" "$o"; hasnt "...no other-workspace probe counted as the expected denial" "as expected (PermissionDenied" "$o"
O18=$SC/oc18; mkdir -p "$O18"; touch "$O18/hostile-who"; o=$(oc "$O18"); leakfree "whoami hostile success fields" "$o"; hasnt "...no issuer URL from identity_provider" "idp.test" "$o"; has "...hostile fields withheld" "<withheld>" "$o"; has "...plain role kept" "OpenShell Users" "$o"
O19=$SC/oc19; mkdir -p "$O19"; echo '["OpenShell Users", {"nested": "S3cr3t-value-xyz"}]' >"$O19/groups"; o=$(oc "$O19" OC_ROLES_CLAIM=groups OC_CLIENT_ID=aud-x); leakfree "claims with a nested roles value" "$o"; has "...nested value withheld" '"roles_at_claim_path": ["OpenShell Users", "<withheld>"]' "$o"
echo "-- R3/R4/W2 denial formats of the pinned 0.1.9 CLI (owner run 2026-11-30: R3/R4/W2 rc=1 OTHER)"
row() { grep -E "^$1 " <<<"$2"; }
chk "every openshell call gets NO_GRAPHICS=1 (unwrapped miette output)" "$(cat "$O1/n")" "$(grep -l -x 'NO_GRAPHICS=1' "$O1"/env.* | wc -l)"
O20=$SC/oc20; mkdir -p "$O20"; touch "$O20/wsread"; o=$(oc "$O20"); leakfree "real-format denials" "$o"
has "R3 real format: NOT_MEMBER" "NOT_MEMBER" "$(row R3 "$o")"; has "R3 real format: as expected" "as expected (PermissionDenied: not a member" "$(row R3 "$o")"
has "W2 real format: NOT_MEMBER, as expected" "as expected (PermissionDenied: not a member" "$(row W2 "$o")"
has "R4 real format: NOT_FOUND" "NOT_FOUND" "$(row R4 "$o")"; has "R4 with owner attestation: as expected" "as expected (masked NotFound; owner verified" "$(row R4 "$o")"
has "W1 listing: scratch present, other hidden" "<scratch> present=yes, <other> present=no" "$o"
O21=$SC/oc21; mkdir -p "$O21"; touch "$O21/wsread"; o=$(oc "$O21" OC_NEGCTL_VERIFIED=no); has "R4 masked NotFound WITHOUT attestation stays INCONCLUSIVE" "INCONCLUSIVE: masked NotFound, but <X> was not independently verified" "$(row R4 "$o")"
hasnt "...and is never 'as expected'" "as expected" "$(row R4 "$o")"; o=$(oc "$SC/oc21b" OC_NEGCTL_VERIFIED=); hasnt "R4: empty attestation is not yes" "as expected" "$(row R4 "$o")"
nonexp() { # nonexp <label> <knob> [env...]: R3, R4 and W2 must all be INCONCLUSIVE and never 'as expected'
  local d=$SC/oc-$2 k=$2 x; shift 2; mkdir -p "$d"; touch "$d/wsread" "$d/$k"; x=$(oc "$d" "$@"); leakfree "$k" "$x"
  for r in R3 R4 W2; do hasnt "$k: $r never 'as expected'" "as expected" "$(row $r "$x")"; has "$k: $r INCONCLUSIVE" "INCONCLUSIVE" "$(row $r "$x")"; done; LAST=$x; }
nonexp legacy legacy; has "legacy 'status: PermissionDenied' text is OTHER (not produced by the pinned binary)" "OTHER" "$(row R3 "$LAST")"
nonexp graphical graphical; has "wrapped graphical output is OTHER_WRAPPED" "OTHER_WRAPPED" "$(row R3 "$LAST")"
nonexp unauth unauth; has "Unauthenticated on the denial probes is UNAUTHENTICATED" "UNAUTHENTICATED" "$(row R4 "$LAST")"
d=$SC/oc-wrongws; mkdir -p "$d"; touch "$d/wsread" "$d/wrongws"; o=$(oc "$d"); has "a not-a-member denial naming another workspace is not NOT_MEMBER" "NOT_MEMBER(unexpected-workspace)" "$(row R3 "$o")"; has "...INCONCLUSIVE" "INCONCLUSIVE" "$(row R3 "$o")"
d=$SC/oc-nfnear; mkdir -p "$d"; touch "$d/wsread" "$d/nf-near"; o=$(oc "$d"); has "a NotFound with any other message is OTHER" "OTHER" "$(row R4 "$o")"; hasnt "...never 'as expected'" "as expected" "$(row R4 "$o")"
O4=$SC/oc4; o=$(oc "$O4" OC_WORKSPACE_PROBES=no); has "optional probes are skipped by default" "W1/W2 optional workspace:read probes: NOT RUN" "$o"; chk "...6 calls without them" 6 "$(cat "$O4/n")"

echo "== 15. gateway bootstrap: metadata + CA ConfigMap (d1-preflight.md 3.1), bounded network preflight, Kata early-stop gate"
echo "-- 15a. input validation and rendering (k8s/gateway-config.py through render.sh; throwaway test CA only)"
GWX=$SC/gwin; gwreset() { rm -rf "$GWX"; mkdir -p "$GWX"; cp "$GWFX2/in/metadata.json" "$GWFX2/in/ca.crt" "$GWFX2/in/server.crt" "$GWX/"; chmod 644 "$GWX"/*; }
gr() { rm -rf "$SC/rg"; env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" UV_CACHE_DIR="$HOME/.cache/uv" RUN=1128-1200 HERDR_IMAGE=ghcr.io/x/h@sha256:$(printf 'a%.0s' {1..64}) GATEWAY_SVC_DNS=gw.gwns.svc.cluster.local GATEWAY_NS=gwns GATEWAY_POD_LABEL_KEY=k GATEWAY_POD_LABEL_VALUE=v CRED_SECRET=cred POD_GATEWAY_NAME=gwx RENDER_ALLOW_PLACEHOLDER=1 GW_CFG_SRC="$GWX" OIDC_EXPECT_ISSUER=https://idp.example.invalid/application/o/openshell/ OIDC_EXPECT_CLIENT_ID=openshell-cli OIDC_EXPECT_AUDIENCE=openshell PROBE_HOST=example.com GW_REQUIRE_SERVER_CERT=1 "$@" "$D/k8s/render.sh" "$SC/rg" 2>&1; }
meta() { env -i PATH="$UVBIN:/usr/bin:/bin" UV_CACHE_DIR="$HOME/.cache/uv" uv run --no-project --offline python -I -c "import json,sys; m=json.load(open(sys.argv[1])); exec(sys.argv[2]); json.dump(m, open(sys.argv[1],'w'))" "$GWX/metadata.json" "$1"; }
refuses() { # refuses <name> <expected-code>: render must exit 2 with that reason, write no ConfigMap, and echo no input content
  local o rc; o=$(gr); rc=$?
  if [ "$rc" = 2 ] && grep -qF -- "$2" <<<"$o" && [ ! -e "$SC/rg/gateway-config.yaml" ] && ! grep -qE 'idp\.example\.invalid|openshell-cli|BEGIN|eyJ' <<<"$o"; then ok "gateway inputs refused: $1 ($2)"; else bad "gateway inputs not refused as expected: $1 (rc=$rc) $(head -n 3 <<<"$o")"; fi; }
gwreset; o=$(gr); chk "valid owner inputs render (exit 0)" 0 "$?"
G=$SC/rg/gateway-config.yaml
[ -s "$G" ] && [ -s "$SC/rg/netcheck-pod.yaml" ] && ok "gateway-config.yaml and netcheck-pod.yaml rendered" || bad "gateway-config/netcheck not rendered"
chk "record: server certificate chain and Service name verified" 1 "$(grep -cx 'server_cert=verified-chain-and-service-name' "$SC/rg/gateway-config.txt")"
chk "record: metadata sha256 equals the input" "metadata_sha256=$(sha256sum <"$GWX/metadata.json" | cut -d' ' -f1)" "$(grep '^metadata_sha256=' "$SC/rg/gateway-config.txt")"
chk "record carries no issuer, client id or certificate text" 0 "$(grep -cE 'idp\.example|openshell-cli|BEGIN' "$SC/rg/gateway-config.txt")"
cat >"$SC/cm.py" <<'PY'
import json, sys, yaml
d = sys.argv[1]
cm = yaml.safe_load(open(f"{d}/gateway-config.yaml"))
res = []
def t(n, c): res.append((n, bool(c)))
t("ConfigMap kind, fixed name, run namespace, immutable", cm["kind"] == "ConfigMap" and cm["metadata"]["name"] == "exp008d-gateway-config" and cm["metadata"]["namespace"] == "herdrnetes-exp008d-1128-1200" and cm["immutable"] is True)
t("ConfigMap carries the run label and is disposable", cm["metadata"]["labels"]["herdrnetes.io/run-id"] == "1128-1200" and cm["metadata"]["labels"]["herdrnetes.io/disposable"] == "true")
t("exactly two keys: metadata.json and ca.crt (no server.crt, no key, no token)", sorted(cm["data"]) == ["ca.crt", "metadata.json"] and "binaryData" not in cm)
import hashlib
rec = dict(l.strip().split("=", 1) for l in open(f"{d}/gateway-config.txt") if "=" in l)
t("metadata equals the validated input byte for byte; ca.crt is the canonical re-encoded PEM whose sha256 is recorded", cm["data"]["metadata.json"] == open(sys.argv[2] + "/metadata.json").read() and hashlib.sha256(cm["data"]["ca.crt"].encode()).hexdigest() == rec["ca_sha256"] and cm["data"]["ca.crt"].count("BEGIN CERTIFICATE") == 1)
t("no private key, JWT or client secret anywhere in the rendered YAML", not any(s in open(f"{d}/{f}").read() for f in ("gateway-config.yaml", "herdr-statefulset.yaml", "p3-pod.yaml", "netcheck-pod.yaml") for s in ("PRIVATE KEY", "eyJ", "client_secret", "OPENSHELL_OIDC_CLIENT_SECRET=")))
for f, kind in (("herdr-statefulset.yaml", "StatefulSet"), ("p3-pod.yaml", "Pod")):
    for x in yaml.safe_load_all(open(f"{d}/{f}")):
        if not x or x["kind"] != kind: continue
        pod = x["spec"]["template"]["spec"] if kind == "StatefulSet" else x["spec"]
        c = pod["containers"][0]; env = {e["name"]: e.get("value") for e in c["env"]}
        vols = {v["name"]: v for v in pod["volumes"]}; mnt = {m["name"]: m for m in c["volumeMounts"]}
        cmv = vols.get("gateway-config", {}).get("configMap", {})
        t(f"{f}: mounts the run ConfigMap read-only at /etc/openshell-d1", mnt.get("gateway-config", {}).get("mountPath") == "/etc/openshell-d1" and mnt["gateway-config"].get("readOnly") is True and cmv.get("name") == "exp008d-gateway-config" and cmv.get("optional") is False)
        t(f"{f}: items at gateways/<gw>/metadata.json and gateways/<gw>/mtls/ca.crt only", sorted((i["key"], i["path"]) for i in cmv.get("items", [])) == [("ca.crt", "gateways/gwx/mtls/ca.crt"), ("metadata.json", "gateways/gwx/metadata.json")])
        t(f"{f}: OPENSHELL_SYSTEM_GATEWAY_DIR and HN_ATTACH_MTLS_DIR point at the mount", env.get("OPENSHELL_SYSTEM_GATEWAY_DIR") == "/etc/openshell-d1" and env.get("HN_ATTACH_MTLS_DIR") == "/etc/openshell-d1/gateways/gwx/mtls")
        t(f"{f}: no insecure-TLS or endpoint override env, no openshell-client-tls, no other Secret", not any(k in env for k in ("OPENSHELL_GATEWAY_INSECURE", "OPENSHELL_GATEWAY_ENDPOINT", "OPENSHELL_TLS_KEY", "OPENSHELL_TLS_CERT")) and "openshell-client-tls" not in json.dumps(x) and [v["secret"]["secretName"] for v in pod["volumes"] if "secret" in v] == ["cred"])
nc = yaml.safe_load(open(f"{d}/netcheck-pod.yaml")); ns = nc["spec"]; ncc = ns["containers"][0]
t("netcheck: run namespace, egress-profile herdr (same policies), not a StatefulSet member", nc["metadata"]["namespace"] == "herdrnetes-exp008d-1128-1200" and nc["metadata"]["labels"]["herdrnetes.io/egress-profile"] == "herdr" and nc["metadata"]["labels"]["herdrnetes.io/component"] == "netcheck")
t("netcheck: no volumes, no Secret, no ConfigMap, no env, no service-account token", "volumes" not in ns and "env" not in ncc and "volumeMounts" not in ncc and ns["automountServiceAccountToken"] is False)
t("netcheck: restartPolicy Never and a 60 s activeDeadlineSeconds", ns["restartPolicy"] == "Never" and ns["activeDeadlineSeconds"] == 60)
t("netcheck: same digest-pinned image, restricted context", "@sha256:" in ncc["image"] and ncc["securityContext"]["readOnlyRootFilesystem"] and ncc["securityContext"]["capabilities"]["drop"] == ["ALL"])
a = ncc["args"][0]
t("netcheck: probes the issuer host (DNS + 443), the gateway Service 8080 and the external probe host, each with timeout 5, external host resolved first", "getent ahostsv4 idp.example.invalid" in a and "/dev/tcp/idp.example.invalid/443" in a and "/dev/tcp/gw.gwns.svc.cluster.local/8080" in a and "/dev/tcp/example.com/443" in a and a.count("timeout 5") == 5 and "getent ahostsv4 example.com" in a)
for n, ok in res: print(("ok   " if ok else "FAIL ") + n)
PY
o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin" UV_CACHE_DIR="$HOME/.cache/uv" uv run --no-project --offline --with pyyaml python -I "$SC/cm.py" "$SC/rg" "$GWX" 2>&1)
while IFS= read -r l; do case $l in "ok   "*) ok "manifest: ${l#ok   }" ;; "FAIL "*) bad "manifest: ${l#FAIL }" ;; *) [ -n "$l" ] && bad "cm check: $l" ;; esac; done <<<"$o"
gwreset; rm "$GWX/metadata.json"; refuses "missing metadata" "metadata.json:missing"
gwreset; echo '{"name": "gwx",' >"$GWX/metadata.json"; refuses "malformed metadata" "metadata.json:malformed-json"
gwreset; echo '[1,2]' >"$GWX/metadata.json"; refuses "metadata not an object" "metadata.json:not-an-object"
gwreset; meta 'm["oidc_issuer"]="https://other.example.invalid/application/o/openshell/"'; refuses "wrong issuer" "metadata.oidc_issuer:does-not-match-the-expected-issuer"
gwreset; meta 'm["oidc_audience"]="other"'; refuses "wrong audience" "metadata.oidc_audience:does-not-match-the-expected-audience"
gwreset; meta 'm["oidc_client_id"]="other-client"'; refuses "wrong client id" "metadata.oidc_client_id:does-not-match-the-expected-client-id"
gwreset; meta 'm["oidc_scopes"]="openid profile"'; refuses "groups scope not requested" "metadata.oidc_scopes:groups-not-requested"
gwreset; meta 'm["auth_mode"]="mtls"'; refuses "auth mode not oidc" "metadata.auth_mode:not-oidc"
gwreset; meta 'm["gateway_endpoint"]="https://127.0.0.1:8080"'; refuses "loopback endpoint (gateway selection)" "metadata.gateway_endpoint:not-the-in-cluster-service-endpoint"
gwreset; meta 'm["name"]="other-gw"'; refuses "gateway name differs (gateway selection)" "metadata.name:does-not-match-the-gateway-name"
chk "gateway_port=8080 (fixture) is what the valid render used" 8080 "$(env -i PATH="$UVBIN:/usr/bin:/bin" UV_CACHE_DIR="$HOME/.cache/uv" uv run --no-project --offline python -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["gateway_port"])' "$GWFX2/in/metadata.json")"
gwreset; meta 'm["gateway_port"]=8080'; o=$(gr); chk "gateway_port=8080 with otherwise valid inputs renders (exit 0)" 0 "$?"
gwreset; meta 'm["gateway_port"]=443'; refuses "gateway_port=443" "metadata.gateway_port:not-8080"
gwreset; meta 'm["gateway_port"]=8443'; refuses "gateway_port=8443" "metadata.gateway_port:not-8080"
gwreset; meta 'm["gateway_port"]=0'; refuses "gateway_port=0" "metadata.gateway_port:not-8080"
gwreset; meta 'del m["gateway_port"]'; refuses "gateway_port missing" "metadata.gateway_port:missing"
gwreset; meta 'm["gateway_port"]="8080"'; refuses "gateway_port as a string" "metadata.gateway_port:wrong-type"
gwreset; meta 'm["gateway_port"]=8080.0'; refuses "gateway_port as a float" "metadata.gateway_port:wrong-type"
gwreset; meta 'm["gateway_port"]=True'; refuses "gateway_port as a boolean" "metadata.gateway_port:wrong-type"
gwreset; meta 'm["gateway_port"]=None'; refuses "gateway_port null" "metadata.gateway_port:wrong-type"
gwreset; sed -i 's/"gateway_port": *8080/"gateway_port": 80 80/' "$GWX/metadata.json"; refuses "gateway_port malformed JSON" "metadata.json:malformed-json"
gwreset; meta 'del m["oidc_audience"]'; refuses "required field missing" "metadata.oidc_audience:missing"
gwreset; meta 'm["is_remote"]="yes"'; refuses "wrong field type" "metadata.is_remote:wrong-type"
gwreset; meta 'm["oidc_client_secret"]="x"'; refuses "unexpected credential field (client secret)" "metadata.json:credential-material"
gwreset; meta 'm["refresh_tok"]="x"'; refuses "unexpected credential-shaped field" "metadata.json:unexpected-field(credential-shaped)"
gwreset; meta 'm["remote_host"]="user@host"'; refuses "unexpected non-credential field (SSH remote)" "metadata.json:unexpected-field"
gwreset; meta 'm["oidc_scopes"]="openid groups "+"eyJ"+"hbGciOiJIUzI1NiJ9."+"eyJzdWIiOiJ4In0.x"'; refuses "cached token (JWT) in a value" "metadata.json:credential-material(jwt)"
gwreset; meta 'm["oidc_issuer"]="http://idp.example.invalid/application/o/openshell/"'; refuses "non-https issuer" "metadata.oidc_issuer:not-a-plain-https-url"
gwreset; rm "$GWX/ca.crt"; refuses "missing CA certificate" "ca.crt:missing"
gwreset; printf -- '-----BEGIN CERTIFICATE-----\nbm90IGEgY2VydA==\n-----END CERTIFICATE-----\n' >"$GWX/ca.crt"; refuses "invalid CA certificate" "ca.crt:cert0:unparsable"
gwreset; echo 'just text' >"$GWX/ca.crt"; refuses "CA file without PEM" "ca.crt:non-pem-content"
gwreset; cp "$GWFX2/keys/leaf.crt" "$GWX/ca.crt"; refuses "CA file holds a leaf certificate" "ca.crt:cert0:not-a-ca"
gwreset; cat "$GWFX2/keys/srv.key" >>"$GWX/ca.crt"; refuses "private key appended to the CA file" "ca.crt:credential-material"
gwreset; cp "$GWFX2/keys/srv.key" "$GWX/tls.key"; refuses "client key file in the input directory" "input-directory:unexpected-files(count=1,credential-shaped)"
gwreset; echo '{"access_token":"x"}' >"$GWX/oidc_token.json"; refuses "cached token file in the input directory" "credential-shaped"
gwreset; printf 'OPENSHELL_OIDC_CLIENT_SECRET=x\n' >>"$GWX/metadata.json"; refuses "client secret line in the metadata file" "metadata.json:credential-material"
gwreset; cp "$GWFX/in/server.crt" "$GWX/server.crt"; refuses "server certificate not signed by the CA / wrong Service name" "server.crt:not-signed-by-ca.crt"
gwreset; rm "$GWX/server.crt"; refuses "server.crt required in live mode" "server.crt:missing(required)"
gwreset; rm "$GWX/server.crt"; o=$(gr GW_REQUIRE_SERVER_CERT=0); chk "server.crt optional outside live (exit 0)" 0 "$?"; chk "...recorded as not supplied" 1 "$(grep -cx 'server_cert=not-supplied' "$SC/rg/gateway-config.txt")"
gwreset; chmod 666 "$GWX/metadata.json"; refuses "world-writable input" "metadata.json:world-writable"
gwreset; ln -sf /etc/hostname "$GWX/ca.crt"; refuses "symlinked input" "ca.crt:not-a-regular-file"
gwreset; env -i PATH="$UVBIN:/usr/bin:/bin" UV_CACHE_DIR="$HOME/.cache/uv" uv run --no-project --offline python -I -c "import base64,re,sys; t=open(sys.argv[1]).read(); b=base64.b64decode(''.join(re.search(r'-----BEGIN CERTIFICATE-----(.*?)-----END', t, re.S).group(1).split()))+b'APPENDED-BYTES'; e=base64.b64encode(b).decode(); open(sys.argv[1],'w').write('-----BEGIN CERTIFICATE-----\\n'+chr(10).join(e[i:i+64] for i in range(0,len(e),64))+'\\n-----END CERTIFICATE-----\\n')" "$GWX/ca.crt"; refuses "bytes appended inside the CA certificate's DER" "ca.crt:cert0:trailing-or-non-canonical-bytes"
gwreset; chmod 664 "$GWX/metadata.json"; refuses "group-writable input" "metadata.json:group-writable"
gwreset; printf '\xef\xbb\xbf' | cat - "$GWX/metadata.json" >"$GWX/m2" && mv "$GWX/m2" "$GWX/metadata.json" && chmod 644 "$GWX/metadata.json"; refuses "metadata with a BOM" "metadata.json:bom-or-nul-byte"
gwreset; sed -i 's/^{/{"auth_mode":"mtls",/' "$GWX/metadata.json"; refuses "duplicate key in metadata" "metadata.json:malformed-json"
gwreset; meta 'm["oidc_issuer"]="https://idp.example.invalid:8443/application/o/openshell/"'; refuses "issuer on a non-443 port" "metadata.oidc_issuer:port-not-443"
gwreset; meta 'm["oidc_issuer"]="https://[::1]/x/"'; refuses "issuer is an IPv6 literal" "metadata.oidc_issuer:host-is-loopback-or-ip-literal"
gwreset; o=$(gr IDP_CIDR=0.0.0.0/0); chk "render refuses IDP_CIDR=0.0.0.0/0" 2 "$?"
gwreset; o=$(gr IDP_CIDR=192.0.0.0/16); chk "render refuses a wide IDP_CIDR (/16)" 2 "$?"
gwreset; o=$(gr POD_GATEWAY_NAME=../x); chk "render refuses a path-like gateway name" 2 "$?"
gwreset; o=$(gr OIDC_EXPECT_AUDIENCE=); chk "render refuses missing expected audience" 2 "$?"

echo "-- 15b. apply scope: only the run ConfigMap, only its two keys"
gwreset; gr >/dev/null
okapply() { local o; o=$(L dry-run "cp '$1' \"\$E/rendered/x.yaml\"; KW apply -f \"\$E/rendered/x.yaml\"; echo RC=\$?" 2>&1); has "$2" "RC=0" "$o"; }
okapply "$SC/rg/gateway-config.yaml" "KW apply of the rendered gateway ConfigMap is allowed"
okapply "$SC/rg/netcheck-pod.yaml" "KW apply of the rendered netcheck pod is allowed"
newsim
cmmut() { env -i PATH="$UVBIN:/usr/bin:/bin" UV_CACHE_DIR="$HOME/.cache/uv" uv run --no-project --offline python -I -c "import json,sys; o=json.loads(''.join(l for l in open(sys.argv[1]) if not l.startswith('#'))); exec(sys.argv[2]); print(json.dumps(o))" "$SC/rg/gateway-config.yaml" "$1" >"$SC/cm-bad.yaml"; [ -s "$SC/cm-bad.yaml" ] || bad "cmmut produced nothing"; }
cmmut 'o["data"]["tls.key"]="x"'; refused "ConfigMap with an extra key" dry-run "cp '$SC/cm-bad.yaml' \"\$E/rendered/cm-bad.yaml\"; KW apply -f \"\$E/rendered/cm-bad.yaml\""
cmmut 'o["metadata"]["name"]="other"'; refused "ConfigMap with another name" dry-run "cp '$SC/cm-bad.yaml' \"\$E/rendered/cm-bad.yaml\"; KW apply -f \"\$E/rendered/cm-bad.yaml\""
cmmut 'o["metadata"]["namespace"]="herdrnetes-exp"'; refused "ConfigMap in the live namespace" dry-run "cp '$SC/cm-bad.yaml' \"\$E/rendered/cm-bad.yaml\"; KW apply -f \"\$E/rendered/cm-bad.yaml\""
cmmut 'o["data"]["ca.crt"]+="-----BEGIN "+"PRIVATE"+" KEY-----"'; refused "ConfigMap carrying a private key" dry-run "cp '$SC/cm-bad.yaml' \"\$E/rendered/cm-bad.yaml\"; KW apply -f \"\$E/rendered/cm-bad.yaml\""
cmmut 'o.pop("immutable")'; refused "mutable ConfigMap" dry-run "cp '$SC/cm-bad.yaml' \"\$E/rendered/cm-bad.yaml\"; KW apply -f \"\$E/rendered/cm-bad.yaml\""
refused "a pod mounting another ConfigMap" dry-run "sed 's/name: exp008d-gateway-config/name: openshell-client-tls/' '$SC/rg/p3-pod.yaml' >\"\$E/rendered/p3-bad.yaml\"; KW apply -f \"\$E/rendered/p3-bad.yaml\""
refused "a pod projecting an extra ConfigMap key" dry-run "sed 's|- key: ca.crt|- key: tls.key|' '$SC/rg/herdr-statefulset.yaml' >\"\$E/rendered/sts-bad.yaml\"; KW apply -f \"\$E/rendered/sts-bad.yaml\""
refused "KW apply of an empty manifest" dry-run ": >\"\$E/rendered/empty.yaml\"; KW apply -f \"\$E/rendered/empty.yaml\""
refused "a NetworkPolicy opening 0.0.0.0/0" dry-run "printf 'apiVersion: networking.k8s.io/v1\\nkind: NetworkPolicy\\nmetadata: {name: x, namespace: herdrnetes-exp008d-1128-1200}\\nspec: {podSelector: {}, egress: [{to: [{ipBlock: {cidr: 0.0.0.0/0}}]}]}\\n' >\"\$E/rendered/np-bad.yaml\"; KW apply -f \"\$E/rendered/np-bad.yaml\""
refused "a NetworkPolicy with a /16 ipBlock" dry-run "printf 'apiVersion: networking.k8s.io/v1\\nkind: NetworkPolicy\\nmetadata: {name: x, namespace: herdrnetes-exp008d-1128-1200}\\nspec: {podSelector: {}, egress: [{to: [{ipBlock: {cidr: 192.0.0.0/16}}]}]}\\n' >\"\$E/rendered/np-bad.yaml\"; KW apply -f \"\$E/rendered/np-bad.yaml\""
refused "KW apply path with .." dry-run "mkdir -p \"\$E/rendered/sub\"; cp '$SC/rg/netcheck-pod.yaml' \"\$E/rendered/x.yaml\"; KW apply -f \"\$E/rendered/sub/../x.yaml\""
refused "KW delete of another pod name than netcheck/p3" dry-run "KW -n \$NS delete pod netcheck2 --wait=true --timeout=60s"

echo "-- 15c. harness wiring (stub-exec): pre/apply/herdr gateway checks"
newsim; rm "$HXD/d1-gateway/metadata.json"; r=$(runstep pre); chk "pre STOPs when the owner's metadata.json is missing" 3 "$r"; has "...reason is a code" "metadata.json:missing" "$(cat "$SC/step.out")"
newsim; o=$(IDP_CIDR=192.0.2.0/24 S stub-exec 1128-1200 pre 2>&1); chk "pre refuses an up-front IDP_CIDR (must be measured pod-side)" 3 "$?"
newsim; runstep pre >/dev/null; runstep apply >/dev/null; has "apply applies the gateway ConfigMap" "apply -f $HXD/run/1128-1200/e/rendered/gateway-config.yaml" "$(cat "$SIM/kubectl-calls")"
chk "obs keeps the validation record (hashes and booleans)" 1 "$(grep -c '^ca_sha256=' "$HXD/run/1128-1200/e/obs/gateway-config.txt")"
rm -f "$SIM/cm-exists"; r=$(runstep herdr); chk "herdr STOPs when the ConfigMap is missing" 3 "$r"; has "...names it" "ConfigMap exp008d-gateway-config is not present" "$(cat "$SC/step.out")"; hasnt "...before the StatefulSet is applied" "herdr-statefulset.yaml" "$(cat "$SIM/kubectl-calls")"
newsim; runstep pre >/dev/null; runstep apply >/dev/null; r=$(runstep herdr); chk "herdr passes with the validated metadata + CA mounted" 0 "$r"; has "...recorded" "ok metadata+ca match the validated inputs" "$(cat "$HXD/run/1128-1200/e/obs/gateway-bootstrap.txt")"
gwbad() { # gwbad <name> <sed expression on the default gwcfg output> <expected reason>
  newsim; runstep pre >/dev/null; runstep apply >/dev/null
  EI stub-exec bash -c "'$T/stubs/kubectl' -n x exec herdr-0 -- sh -c env_sgd=" | sed "$2" >"$SIM/gwcfg.new"; mv "$SIM/gwcfg.new" "$SIM/gwcfg"
  r=$(runstep herdr); chk "herdr STOPs: $1" 3 "$r"; has "...$1: reason" "$3" "$(cat "$SC/step.out")"; }
gwbad "metadata not at the expected mount path" 's/^meta_sha256=.*/meta_sha256=missing/' "mounted meta does not match"
gwbad "CA not at the expected mount path" 's/^ca_sha256=.*/ca_sha256=missing/' "mounted ca does not match"
gwbad "mounted metadata differs from the validated input" 's/^meta_sha256=./meta_sha256=0/' "mounted meta does not match"
gwbad "HN_ATTACH_MTLS_DIR points elsewhere" 's/^env_mtls=.*/env_mtls=mismatch/' "expected env_mtls=match"
gwbad "OPENSHELL_SYSTEM_GATEWAY_DIR points elsewhere" 's/^env_sgd=.*/env_sgd=mismatch/' "expected env_sgd=match"
gwbad "a client key next to the CA" 's/^mtls=.*/mtls=ca.crt,tls.key,/' "expected mtls=ca.crt,"
gwbad "metadata writable in the pod" 's/^meta_writable=.*/meta_writable=yes/' "expected meta_writable=no"
gwbad "credential selects another gateway" 's/^cred_gw=.*/cred_gw=mismatch/' "expected cred_gw=match"
gwbad "credential has no gateway" 's/^cred_gw=.*/cred_gw=missing/' "expected cred_gw=match"
gwbad "credential names another system gateway dir" 's/^cred_sgd=.*/cred_sgd=mismatch/' "names another OPENSHELL_SYSTEM_GATEWAY_DIR"
gwbad "credential carries an unexpected key (e.g. OPENSHELL_GATEWAY_INSECURE)" 's/^cred_unexpected=.*/cred_unexpected=1/' "expected cred_unexpected=0"
gwbad "a second gateway in the registry" 's/^gws=.*/gws=a,b,/' "does not hold exactly one gateway"
gwbad "an active_gateway file in the registry root" 's/^top=.*/top=active_gateway,gateways,/' "expected top=gateways,"
gwbad "no output (exec failed)" 'd' "gateway bootstrap check failed"

echo "-- 15d. bounded network preflight (stub-exec; no pod is ever created by these tests)"
newsim; runstep pre >/dev/null; runstep apply >/dev/null
r=$(runstep net:dns); chk "net dns passes (pod DNS answer, gateway ok, IdP and external blocked)" 0 "$r"
chk "net dns: pod-resolved address recorded" "idp_dns 192.0.2.10" "$(grep '^idp_dns' "$HXD/run/1128-1200/e/obs/net-dns.txt")"
a=$(firstline "$SIM/kubectl-calls" "apply -f $HXD/run/1128-1200/e/rendered/netcheck-pod.yaml"); b=$(firstline "$SIM/kubectl-calls" "logs netcheck"); c=$(firstline "$SIM/kubectl-calls" "delete pod netcheck")
[ -n "$a" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && ok "net: apply, then logs, then delete" || bad "net order [$a $b $c]"
[ ! -e "$SIM/netcheck-exists" ] && ok "net: the netcheck pod is gone afterwards" || bad "netcheck pod left behind"
r=$(runstep net:dns); chk "net dns is single-attempt" 4 "$r"
r=$(runstep net:verify); chk "net verify before the idp step is refused" 4 "$r"
r=$(IDP_CIDR=192.0.2.0/24 runstep idp); chk "idp applies a /24 covering the measured address" 0 "$r"; has "...the IdP policy was applied" "networkpolicy-idp.yaml" "$(cat "$SIM/kubectl-calls")"
r=$(runstep net:verify); chk "net verify passes (IdP 443 now ok, external still blocked)" 0 "$r"
r=$(D1_REQUIRE_NET=1 runstep herdr); chk "herdr with the network gate required passes after net verify" 0 "$r"
newsim; runstep pre >/dev/null; runstep apply >/dev/null; r=$(D1_REQUIRE_NET=1 runstep herdr); chk "herdr STOPs when the network gate is required and net verify has not passed" 3 "$r"
for c in "0.0.0.0/0|prefix must be" "192.0.0.0/16|prefix must be" "198.51.100.0/24|does not cover" "192.0.2.10/33|prefix must be" "192.0.2/24|not an IPv4 CIDR" "192.0.2.10/32|ok"; do
  newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep net:dns >/dev/null; r=$(IDP_CIDR=${c%%|*} runstep idp)
  if [ "${c#*|}" = ok ]; then chk "idp accepts ${c%%|*} (exactly the pod-resolved address)" 0 "$r"; else chk "idp refuses IDP_CIDR=${c%%|*}" 3 "$r"; has "...reason (${c%%|*})" "${c#*|}" "$(cat "$SC/step.out")"; hasnt "...and applies nothing (${c%%|*})" "networkpolicy-idp" "$(cat "$SIM/kubectl-calls")"; fi; done
netbad() { newsim; runstep pre >/dev/null; runstep apply >/dev/null; printf '%b' "$2" >"$SIM/netlog"; r=$(runstep net:dns); chk "net dns STOPs: $1" 3 "$r"; has "...$1: reason" "$3" "$(cat "$SC/step.out")"; [ ! -e "$SIM/netcheck-exists" ] && ok "...$1: pod deleted before the verdict" || bad "...$1: pod left"; }
netbad "external probe host unresolvable (a 'blocked' would prove nothing)" 'idp_dns 192.0.2.10\nidp_443=blocked\ngw_8080=ok\next_dns=none\next_443=blocked\n' "did not resolve pod-side"
netbad "pod-resolved IdP address is link-local/metadata" 'idp_dns 169.254.169.254\nidp_443=blocked\ngw_8080=ok\next_dns=ok\next_443=blocked\n' "is reserved"
netbad "external egress not blocked" 'idp_dns 192.0.2.10\nidp_443=blocked\ngw_8080=ok\next_dns=ok\next_443=UNEXPECTED\n' "NOT blocked"
netbad "gateway unreachable" 'idp_dns 192.0.2.10\nidp_443=blocked\ngw_8080=blocked\next_dns=ok\next_443=blocked\n' "gateway Service not reachable"
netbad "IdP reachable before its policy (default-deny not effective)" 'idp_dns 192.0.2.10\nidp_443=ok\ngw_8080=ok\next_dns=ok\next_443=blocked\n' "IdP 443 expected blocked"
netbad "pod DNS returns nothing" 'idp_dns_none\nidp_443=blocked\ngw_8080=ok\next_dns=ok\next_443=blocked\n' "returned no IdP address"
netbad "no output at all (pod failed or timed out)" '' "returned no IdP address"
newsim; runstep pre >/dev/null; runstep apply >/dev/null; touch "$SIM/netcheck-exists"; : >"$SIM/kubectl-calls"; r=$(runstep net:dns); chk "net STOPs if a netcheck pod already exists" 3 "$r"; hasnt "...and applies nothing" "netcheck-pod.yaml" "$(cat "$SIM/kubectl-calls")"
newsim; echo absent >"$SIM/phase"; runstep pre >/dev/null; runstep apply >/dev/null; touch "$SIM/fail-delete-netcheck"; r=$(runstep net:dns); chk "net STOPs when the pod cannot be deleted" 3 "$r"
rm -f "$SIM/fail-delete-netcheck"; : >"$SIM/kubectl-calls"; runstep cleanup >/dev/null; has "cleanup deletes a leftover netcheck pod" "delete pod netcheck --wait=true --timeout=60s" "$(cat "$SIM/kubectl-calls")"
a=$(firstline "$SIM/kubectl-calls" "delete pod netcheck"); b=$(firstline "$SIM/kubectl-calls" "delete namespace"); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && ok "...before the namespace" || bad "netcheck/namespace cleanup order [$a $b]"
newsim; runstep pre >/dev/null; runstep apply >/dev/null; touch "$SIM/netcheck-sticky"; r=$(runstep net:dns); chk "net STOPs when the pod is still present after delete" 3 "$r"; has "...reason" "still present" "$(cat "$SC/step.out")"
r=$(L dry-run 'printf "idp_dns 169.254.169.254\n" >"$E/nd.txt"; idp_cidr_ok 169.254.169.254/32 "$E/nd.txt"' 2>&1); has "unit: idp_cidr_ok refuses a reserved (metadata) range (defence in depth behind net dns)" "reserved range" "$r"
newsim; runstep pre >/dev/null; runstep apply >/dev/null; printf 'idp_dns 100.64.0.20\nidp_443=blocked\nidp_ip_443 100.64.0.20 blocked\ngw_8080=ok\next_dns=ok\next_443=blocked\n' >"$SIM/netlog"; runstep net:dns >/dev/null; r=$(IDP_CIDR=100.64.0.20/32 runstep idp); chk "idp refuses an RFC1918 address without the owner override" 3 "$r"; has "...reason" "IDP_CIDR_PRIVATE_OK=1" "$(cat "$SC/step.out")"
newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep net:dns >/dev/null; IDP_CIDR=192.0.2.0/24 runstep idp >/dev/null; printf 'idp_dns 192.0.2.10\nidp_dns 198.51.100.7\nidp_443=ok\ngw_8080=ok\next_dns=ok\next_443=blocked\n' >"$SIM/netlog"; r=$(runstep net:verify); chk "net verify STOPs when DNS now returns an address outside the applied IDP_CIDR" 3 "$r"; has "...reason" "outside the applied IDP_CIDR" "$(cat "$SC/step.out")"
echo "-- 15e. multi-address IdP egress: IDP_CIDRS, an exact owner-selected set of public /32s equal to the pod-resolved set (TEST-NET only)"
NA=192.0.2.10 NB=198.51.100.7 NC=203.0.113.9
P10=$((5 + 5)) P192=$((96 * 2)).$((84 * 2))   # RFC1918 probes built at run time (the hygiene check forbids private literals in this file)
nl2() { local s=$1 l="" x; for x in "${@:2}"; do l="${l}idp_dns $x\n"; done; l="${l}idp_443=$s\n"; for x in "${@:2}"; do l="${l}idp_ip_443 $x $s\n"; done; printf '%b' "${l}gw_8080=ok\next_dns=ok\next_443=blocked\n"; }
mdns() { newsim; runstep pre >/dev/null; runstep apply >/dev/null; nl2 blocked "$@" >"$SIM/netlog"; runstep net:dns >/dev/null; }
idpf() { echo "$HXD/run/1128-1200/e/$1"; }
echo "-- positive: one /32, two separated /32s in either order, per-address verification"
newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep net:dns >/dev/null
r=$(IDP_CIDRS=$NA/32 runstep idp); chk "IDP_CIDRS: a single /32 equal to the pod-resolved address is applied" 0 "$r"
chk "...evidence records the canonical approved set" "approved=$NA/32" "$(grep '^approved=' "$(idpf obs/idp-cidrs.txt)")"
r=$(runstep net:verify); chk "...net verify passes (the address reachable on 443, external still blocked)" 0 "$r"; has "...verify log says TCP only" "not TLS or OIDC" "$(cat "$SC/step.out")"
for ord in "$NA/32,$NB/32" "$NB/32,$NA/32"; do
  mdns "$NA" "$NB"; r=$(IDP_CIDRS=$ord runstep idp); chk "IDP_CIDRS=$ord (two separated /32s) accepted" 0 "$r"
  chk "...canonical, order-independent set recorded" "$NA/32,$NB/32" "$(cat "$(idpf idp-applied)")"
  chk "...mode recorded" cidrs "$(cat "$(idpf idp-mode)")"
  has "...basis hash recorded" "basis=obs/net-dns.txt sha256=" "$(cat "$(idpf obs/idp-cidrs.txt)")"; has "...exact match recorded" "match=exact" "$(cat "$(idpf obs/idp-cidrs.txt)")"
done
NP=$(idpf rendered/networkpolicy-idp.yaml)
chk "rendered IdP policy: exactly the approved destinations, as /32 ipBlocks in canonical order" "$NA/32 $NB/32" "$(sed -n 's/^ *cidr: //p' "$NP" | tr '\n' ' ' | sed 's/ $//')"
chk "...one egress rule, one 'to' list" 1 "$(grep -c -- '- to:' "$NP")"
chk "...only TCP 443" "protocol: TCP port: 443" "$(grep -E '^\s+(- )?(protocol|port):' "$NP" | sed 's/^ *- *//;s/^ *//' | tr '\n' ' ' | sed 's/ $//')"
chk "...no except/namespaceSelector/podSelector peer, no 0.0.0.0" 0 "$(grep -c -E 'except|namespaceSelector|0\.0\.0\.0' "$NP")"
chk "...same policy name, run namespace and pod selector" 3 "$(grep -c -E '^  name: herdr-egress-idp$|^  namespace: herdrnetes-exp008d-1128-1200$|^      herdrnetes.io/egress-profile: herdr$' "$NP")"
nl2 ok "$NA" "$NB" >"$SIM/netlog"; r=$(runstep net:verify); chk "net verify passes with both addresses individually reachable" 0 "$r"
chk "...verdict recorded" pass "$(cat "$(idpf obs/net-verify.verdict)")"
echo "-- refused IDP_CIDRS at idp (pod resolved $NA and $NB): STOP before any render or apply"
for c in "$NA/32|missing: $NB/32" "$NA/32,$NB/32,$NC/32|extra: $NC/32" "$NA/32,$NA/32,$NB/32|twice" "$NA/32,,$NB/32|empty element" ",$NA/32,$NB/32|empty element" \
         "$NA/32,$NB/32,|empty element" "|only digits" "192.0.2.0/24,$NB/32|not a /32" "0.0.0.0/0|not a /32" "192.0.0.0/16|not a /32" "198.51.100.0/24|not a /32" \
         "$NA/31,$NB/32|not a /32" "$NA,$NB/32|not a /32" "192.0.2.256/32,$NB/32|not a canonical" "192.0.2.010/32,$NB/32|not a canonical" "192.0.2/32,$NB/32|not a canonical" \
         "2001:db8::1/128|only digits" "$P10.1.2.3/32|RFC1918" "172.16.5.4/32|RFC1918" "$P192.1.1/32|RFC1918" "100.64.0.20/32|CGNAT" "127.0.0.1/32|loopback" \
         "169.254.169.254/32|link-local" "224.0.0.1/32|multicast" "255.255.255.255/32|reserved" "198.18.0.1/32|benchmarking" "192.0.0.170/32|IETF" \
         "$NA/32, $NB/32|only digits" "$NA/32,$NB/32 |only digits" "$NA/32;id|only digits" "\$(touch $CAN)|only digits" "'$NA/32'|only digits" \
         "{cidr: 0.0.0.0/0}|only digits" "$NA/32,$NB/32\n        - ipBlock:|only digits" \
         "203.0.113.1/32,203.0.113.2/32,203.0.113.3/32,203.0.113.4/32,203.0.113.5/32,203.0.113.6/32,203.0.113.7/32,203.0.113.8/32,203.0.113.9/32|more than 8"; do
  v=$(printf '%b' "${c%%|*}"); mdns "$NA" "$NB"; : >"$SIM/kubectl-calls"; r=$(IDP_CIDRS=$v runstep idp)
  chk "idp refuses IDP_CIDRS=$(head -c 60 <<<"${c%%|*}")" 3 "$r"; has "...reason ($(head -c 30 <<<"${c%%|*}"))" "${c#*|}" "$(cat "$SC/step.out")"
  [ ! -e "$(idpf done-idp)" ] && [ ! -e "$(idpf rendered-idp/networkpolicy-idp.yaml)" ] && [ ! -e "$(idpf idp-applied)" ] && ! grep -q networkpolicy-idp "$SIM/kubectl-calls" \
    && ok "...nothing rendered, applied or recorded as applied" || bad "...IdP policy rendered/applied for ${c%%|*}"
done
canary_absent "$CAN" || bad "shell syntax in IDP_CIDRS was executed"
# Mutation control: the same assertion function must FAIL against a canary created deliberately (as if the payload had run); separate path, not $CAN.
CANM=$SC/canary-mut/x; mkdir -p "$SC/canary-mut"; touch "$CANM"; canary_absent "$CANM" && bad "canary mutation control: an existing canary was not detected" || ok "canary mutation control: the absence check detects an executed payload"
r=$(runstep net:verify); chk "after a refused idp the RUN is stopped: net verify refused" 4 "$r"
: >"$SIM/kubectl-calls"; r=$(runstep cleanup); [ "$r" != 2 ] && [ "$r" != 4 ] && ok "...cleanup still runs after the STOP (rc $r; full scope keeps the namespace on ambiguous sandbox discovery, as before)" || bad "...cleanup refused after the STOP (rc $r)"; has "...cleanup inventoried the run" "get namespace" "$(cat "$SIM/kubectl-calls")"
mdns 100.64.0.20; r=$(IDP_CIDR_PRIVATE_OK=1 IDP_CIDRS=100.64.0.20/32 runstep idp); chk "IDP_CIDR_PRIVATE_OK does not open a private exception on the IDP_CIDRS path" 3 "$r"; has "...reason" "CGNAT" "$(cat "$SC/step.out")"
mdns 203.0.113.1 203.0.113.2 203.0.113.3 203.0.113.4 203.0.113.5 203.0.113.6 203.0.113.7 203.0.113.8 203.0.113.9 2>/dev/null; chk "net dns STOPs when the pod resolves more than 8 addresses" pass-not "$(grep -qx pass "$(idpf obs/net-dns.verdict)" && echo pass || echo pass-not)"
echo "-- input placement: IDP_CIDRS only in the environment, only on idp, never with IDP_CIDR (exit 2, nothing executed)"
for s in pre apply net:dns net:verify all herdr; do
  newsim; r=$(IDP_CIDRS=$NA/32 runstep "$s"); chk "IDP_CIDRS refused at '$s'" 2 "$r"; [ ! -e "$SIM/kubectl-calls" ] && ok "...$s: no kubectl call" || bad "...$s: kubectl called"; done
newsim; r=$(IDP_CIDRS='' runstep pre); chk "an empty IDP_CIDRS is refused at pre too (presence, not value)" 2 "$r"
mdns "$NA"; : >"$SIM/kubectl-calls"; r=$(IDP_CIDR=192.0.2.0/24 IDP_CIDRS=$NA/32 runstep idp); chk "IDP_CIDR together with IDP_CIDRS refused" 2 "$r"; hasnt "...nothing applied" "networkpolicy-idp" "$(cat "$SIM/kubectl-calls")"
newsim; printf 'IDP_CIDRS=%s/32\n' "$NA" >"$HXD/site-d1.env"; r=$(runstep pre); chk "full scope: IDP_CIDRS in site-d1.env refused" 2 "$r"; has "...reason" "site-d1.env must not set IDP_CIDRS" "$(cat "$SC/step.out")"
mdns "$NA"; printf 'IDP_CIDRS=%s/32\n' "$NA" >"$HXD/site-d1.env"; : >"$SIM/kubectl-calls"; r=$(runstep idp); chk "full scope: IDP_CIDRS from site-d1.env refused at idp" 2 "$r"; hasnt "...nothing applied" "networkpolicy-idp" "$(cat "$SIM/kubectl-calls")"
mdns "$NA"; r=$(IDP_CIDRS=$NA/32 runstep idp) >/dev/null; : >"$SIM/kubectl-calls"; r=$(IDP_CIDRS=$NA/32 runstep cleanup); [ "$r" != 2 ] && ! grep -q 'refusing: IDP_CIDRS' "$SC/step.out" && ok "a leftover IDP_CIDRS never blocks cleanup (rc $r)" || bad "cleanup refused with a leftover IDP_CIDRS (rc $r)"
echo "-- net verify after an IDP_CIDRS policy: per-address results, DNS drift and egress guards"
vbad() { mdns "$NA" "$NB"; IDP_CIDRS=$NA/32,$NB/32 runstep idp >/dev/null; printf '%b' "$2" >"$SIM/netlog"; r=$(runstep net:verify); chk "net verify STOPs: $1" 3 "$r"; has "...$1: reason" "$3" "$(cat "$SC/step.out")"
  [ ! -e "$SIM/netcheck-exists" ] && ok "...$1: pod deleted before the verdict" || bad "...$1: pod left"; }
G='gw_8080=ok\next_dns=ok\next_443=blocked\n'
vbad "a new DNS answer at verify" "idp_dns $NA\nidp_dns $NB\nidp_dns $NC\nidp_443=ok\nidp_ip_443 $NA ok\nidp_ip_443 $NB ok\nidp_ip_443 $NC ok\n$G" "changed since 'net dns'"
vbad "an address dropped from DNS at verify" "idp_dns $NA\nidp_443=ok\nidp_ip_443 $NA ok\n$G" "changed since 'net dns'"
vbad "a replaced address at verify" "idp_dns $NA\nidp_dns $NC\nidp_443=ok\nidp_ip_443 $NA ok\nidp_ip_443 $NC ok\n$G" "changed since 'net dns'"
vbad "one address reachable, one blocked" "idp_dns $NA\nidp_dns $NB\nidp_443=ok\nidp_ip_443 $NA ok\nidp_ip_443 $NB blocked\n$G" "$NB TCP 443 expected ok"
vbad "a per-address result missing" "idp_dns $NA\nidp_dns $NB\nidp_443=ok\nidp_ip_443 $NA ok\n$G" "exactly one per-address TCP 443 result for $NB"
vbad "a duplicated per-address result" "idp_dns $NA\nidp_dns $NB\nidp_443=ok\nidp_ip_443 $NA ok\nidp_ip_443 $NB ok\nidp_ip_443 $NB blocked\n$G" "exactly one per-address TCP 443 result for $NB"
vbad "a per-address result for an unresolved address" "idp_dns $NA\nidp_dns $NB\nidp_443=ok\nidp_ip_443 $NA ok\nidp_ip_443 $NB ok\nidp_ip_443 $NC ok\n$G" "which the pod did not resolve"
vbad "a malformed per-address line" "idp_dns $NA\nidp_dns $NB\nidp_443=ok\nidp_ip_443 $NA ok\nidp_ip_443 $NB maybe\n$G" "malformed per-address"
vbad "a non-canonical (leading-zero) address" "idp_dns $NA\nidp_dns 198.051.100.7\nidp_443=ok\nidp_ip_443 $NA ok\nidp_ip_443 198.051.100.7 ok\n$G" "unparsable pod-side DNS answer"
vbad "the pod overflow marker" "idp_dns $NA\nidp_dns $NB\nidp_dns_overflow\nidp_443=ok\nidp_ip_443 $NA ok\nidp_ip_443 $NB ok\n$G" "more than 8"
vbad "unrelated external 443 reachable" "idp_dns $NA\nidp_dns $NB\nidp_443=ok\nidp_ip_443 $NA ok\nidp_ip_443 $NB ok\ngw_8080=ok\next_dns=ok\next_443=UNEXPECTED\n" "NOT blocked"
vbad "gateway 8080 unreachable" "idp_dns $NA\nidp_dns $NB\nidp_443=ok\nidp_ip_443 $NA ok\nidp_ip_443 $NB ok\ngw_8080=blocked\next_dns=ok\next_443=blocked\n" "gateway Service not reachable"
netbad "one IdP address reachable before its policy" "idp_dns $NA\nidp_dns $NB\nidp_443=blocked\nidp_ip_443 $NA blocked\nidp_ip_443 $NB ok\n$G" "$NB TCP 443 expected blocked"
netbad "a per-address result missing before the policy" "idp_dns $NA\nidp_dns $NB\nidp_443=blocked\nidp_ip_443 $NA blocked\n$G" "exactly one per-address TCP 443 result for $NB"
echo "-- unit: canonical form, strict parsing, live-only TEST-NET refusal"
chk "unit: numeric (not lexical) canonical order" "192.0.2.9/32,$NA/32,$NB/32" "$(L dry-run "idp_cidrs_canon $NB/32,$NA/32,192.0.2.9/32" 2>&1)"
r=$(L dry-run 'ip4_strict 010.0.0.1 && echo yes || echo no; ip4_strict 08.0.0.1 && echo yes || echo no; ip4_strict 8.0.0.1 && echo yes || echo no' 2>&1); chk "unit: ip4_strict refuses leading zeros (no octal), accepts canonical" "no no yes" "$(tr '\n' ' ' <<<"$r" | sed 's/ $//')"
has "unit: TEST-NET refused in live mode" "documentation TEST-NET" "$(L stub-exec "D1_MODE=live; idp_cidrs_canon $NA/32" 2>&1)"
chk "unit: TEST-NET accepted outside live mode" "$NA/32" "$(L stub-exec "idp_cidrs_canon $NA/32" 2>&1)"
has "unit: cloud metadata address refused" "cloud-platform-metadata" "$(L stub-exec "idp_cidrs_canon 168.63.129.16/32" 2>&1)"
NT=$(cat "$D/k8s/netcheck-pod.yaml.tmpl")
for w in 'for x in $a; do i=$((i+1)); if [ $i -gt 8 ]; then echo idp_dns_overflow; break; fi' 'if [[ $x =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then (timeout 3 bash -c "exec 3<>/dev/tcp/$x/443"' \
         'echo "idp_ip_443 $x ok" || echo "idp_ip_443 $x blocked") & fi; done; wait;' '  activeDeadlineSeconds: 60' '  automountServiceAccountToken: false'; do
  has "netcheck template: $(head -c 60 <<<"$w")" "$w" "$NT"; done
chk "unit: ip4_in_cidr inside" 0 "$(L dry-run 'ip4_in_cidr 192.0.2.77 192.0.2.0/24; echo $?' 2>/dev/null)"
chk "unit: ip4_in_cidr outside" 1 "$(L dry-run 'ip4_in_cidr 192.0.3.1 192.0.2.0/24; echo $?' 2>/dev/null)"
chk "unit: ip4_ok rejects 256" 1 "$(L dry-run 'ip4_ok 192.0.2.256; echo $?' 2>/dev/null)"

echo "-- 15e. Kata early-stop gate after create (kata-compat.md 5)"
kprep() { newsim; runstep pre >/dev/null; runstep apply >/dev/null; runstep herdr >/dev/null; }
kprep; r=$(runstep create); chk "Kata selected: create passes (exit 0)" 0 "$r"
KG=$HXD/run/1128-1200/e/obs/kata-gate.txt
for k in runtimeClassName=kata workload_pod_uid=wuid-1 sandbox_id=sid-1 boundary_role=workload baseline_identity=captured "ptysize=30 100" verdict=pass; do chk "kata-gate.txt: $k" 1 "$(grep -cxF "$k" "$KG")"; done
chk "kata-gate.txt records nothing else (non-secret identity only)" 7 "$(grep -c . "$KG")"
r=$(runstep t1); [ "$r" != 4 ] || ! grep -q 'Kata gate has not passed' "$SC/step.out" && ok "t1 is not blocked once the gate passed" || bad "t1 blocked after a passing gate"
katabad() { # katabad <name> <setup> <reason>
  kprep; eval "$2"; : >"$SIM/openshell-calls"; r=$(runstep create); chk "Kata gate STOPs: $1" 3 "$r"; has "...$1: reason" "$3" "$(cat "$SC/step.out")"
  chk "...$1: sandbox still tracked (verified id recorded)" sid-1 "$(cat "$HXD/run/1128-1200/e/created-sandbox-id")"
  r=$(runstep ctl); chk "...$1: ctl does not run" 4 "$r"
  : >"$SIM/kubectl-calls"; : >"$SIM/openshell-calls"; r=$(runstep cleanup); chk "...$1: cleanup rc 0" 0 "$r"
  has "...$1: cleanup deletes the sandbox through the guard" "sandbox delete --workspace exp008d exp008d-1128-1200" "$(cat "$SIM/openshell-calls")"
  hasnt "...$1: no workload pod is ever deleted directly" "-n openshell delete" "$(cat "$SIM/kubectl-calls")"
  chk "...$1: create-state=deleted" deleted "$(cat "$HXD/run/1128-1200/e/create-state")"; }
katabad "wrong RuntimeClass" 'echo "wuid-1|sid-1|workload|gvisor" >"$SIM/kata"' "runtimeClassName is 'gvisor', not 'kata'"
katabad "missing RuntimeClass (runc)" 'echo "wuid-1|sid-1|workload|" >"$SIM/kata"' "has no runtimeClassName"
katabad "workload pod UID changed" 'echo "wuid-OTHER|sid-1|workload|kata" >"$SIM/kata"' "identity changed or ambiguous"
katabad "workload pod belongs to another sandbox" 'echo "wuid-1|sid-OTHER|workload|kata" >"$SIM/kata"' "identity changed or ambiguous"
katabad "pod is the supervisor, not the workload" 'echo "wuid-1|sid-1|supervisor|kata" >"$SIM/kata"' "identity changed or ambiguous"
katabad "workload pod unreadable" 'touch "$SIM/fail-kata-read"' "workload pod unreadable"
katabad "two workload pods (ambiguous identity)" 'printf "wpod-1 wuid-1 main\nwpod-2 wuid-2 main\n" >"$SIM/wpods"' "expected exactly one workload pod"
katabad "PTY size observation fails" 'touch "$SIM/fail-ptysize"' "PTY size observation failed"
katabad "PTY size output malformed" 'echo "0 0" >"$SIM/ptysize"' "PTY size observation failed"
katabad "baseline identity not capturable" 'printf "pid=100\n" >"$SIM/ident"' "baseline identity not capturable"
kprep; echo "wuid-1|sid-1|workload|gvisor" >"$SIM/kata"; runstep create >/dev/null; chk "kata wrong-class: runtime evidence recorded" "runtimeClassName=gvisor" "$(grep '^runtimeClassName' "$HXD/run/1128-1200/e/obs/kata-runtime.txt")"
kprep; runstep create >/dev/null; rm -f "$HXD/run/1128-1200/e/obs/kata-gate.txt"; r=$(runstep t1); chk "no step after create runs without a passing gate record" 4 "$r"; has "...reason" "Kata gate has not passed" "$(cat "$SC/step.out")"
kprep; touch "$SIM/fail-kata-read"; touch "$SIM/get-fail"; runstep create >/dev/null; : >"$SIM/openshell-calls"; runstep cleanup >/dev/null
hasnt "gate failure + ambiguous discovery: nothing deleted" "sandbox delete" "$(cat "$SIM/openshell-calls")"; has "...owner residue recorded" "discovery=ambiguous" "$(cat "$HXD/run/1128-1200/e/obs/residue-owner.txt")"
chk "dry-run: Kata gate marked not measured" "verdict=DRY-RUN-not-measured" "$(cat "$SC/hx1/run/1128-1200/e/obs/kata-gate.txt")"

echo "-- 15f. image compatibility without a rebuild (committed entrypoint.sh, host bash; no container is run)"
EP=$(mktemp -d "$SC/ep.XXXX"); o=$(env -i PATH=/usr/bin:/bin HOME="$EP/home" HN_ENTRYPOINT_DRYRUN=1 HERDR_CONFIG_PATH="$EP/cfg.toml" XDG_STATE_HOME="$EP/st" XDG_CACHE_HOME="$EP/ca" HN_ATTACH_STATE_DIR="$EP/run" OPENSHELL_SYSTEM_GATEWAY_DIR=/etc/openshell-d1 HN_ATTACH_MTLS_DIR=/etc/openshell-d1/gateways/gwx/mtls bash -c "mkdir -p '$EP/home'; bash '$D/image/entrypoint.sh'" 2>&1)
has "entrypoint passes OPENSHELL_SYSTEM_GATEWAY_DIR to the Herdr server env" "ENV OPENSHELL_SYSTEM_GATEWAY_DIR" "$o"; has "entrypoint passes HN_ATTACH_MTLS_DIR to the Herdr server env" "ENV HN_ATTACH_MTLS_DIR" "$o"
chk "image inputs unchanged by this PR: hn-attach sha256 (b4ecc6af..., in all three D-5 images)" b4ecc6afd3aec93c07398fa0d39c71b97083582406a2ec2936c307bf1a8a4bd1 "$(sha256sum <"$D/image/hn-attach" | cut -d' ' -f1)"


echo "== 16. network-preflight-only authorization (--net-only): cannot escalate to herdr, create, ctl or any D-T step"
NR=1128-1200
nrun() { local mode=$1; shift; EI "$mode" "$D/d1/staged1.sh" "--$mode" --net-only "$@" >"$SC/step.out" 2>&1 </dev/null; echo $?; }
echo "-- dispatch: every non-preflight step and argument form exits 2 before any side effect"
for s in herdr create ctl t1 t2 t3 t4a t5a t6 t5b t7a t7b t4b t8 all bogus net "net:bogus" "net:"; do
  for m in dry-run stub-exec; do
    newsim; r=$(nrun "$m" "$NR" "$s"); chk "--$m --net-only $s refused (exit 2)" 2 "$r"
    [ ! -e "$SIM/kubectl-calls" ] && [ ! -e "$SIM/openshell-calls" ] && [ ! -s "$HXD/run/$NR/e/transcript.txt" ] && ok "...$m $s: nothing executed or recorded" || bad "...$m $s: a call was made"
  done
done
newsim; r=$(nrun stub-exec "$NR" net verify extra); chk "--net-only: extra positional words do not widen the step (net verify still needs apply first)" 4 "$r"
newsim; r=$(nrun stub-exec "$NR" pre x); chk "--net-only: pre with an argument refused" 2 "$r"
newsim; r=$(EI stub-exec "$D/d1/staged1.sh" --net-only --net-only --stub-exec "$NR" pre >/dev/null 2>&1; echo $?); chk "--net-only twice refused" 2 "$r"
newsim; r=$(EI stub-exec "$D/d1/staged1.sh" --stub-exec --live --net-only "$NR" pre >/dev/null 2>&1; echo $?); chk "two mode options refused" 2 "$r"
newsim; r=$(EI stub-exec "$D/d1/staged1.sh" --stub-exec "$NR" --net-only pre >/dev/null 2>&1; echo $?); chk "--net-only after RUN is not an option (refused, no full-scope run)" 2 "$r"
newsim; r=$(EI stub-exec "$D/d1/staged1.sh" --net-only --stub-exec "$NR" pre >/dev/null 2>&1; echo $?); chk "--net-only before the mode option works" 0 "$r"

echo "-- stub-exec end to end under --net-only: no OpenShell call, only the preflight kubectl forms, cleanup without a login"
newsim; for s in pre apply net:dns idp net:verify; do r=$(nrun stub-exec "$NR" "$s"); chk "--net-only $s passes" 0 "$r"; done
r=$(nrun stub-exec "$NR" herdr); chk "--net-only herdr after a passed preflight still refused" 2 "$r"
r=$(nrun stub-exec "$NR" create); chk "--net-only create after a passed preflight still refused" 2 "$r"
r=$(nrun stub-exec "$NR" cleanup); chk "--net-only cleanup completes" 0 "$r"
r=$(nrun stub-exec "$NR" report); chk "--net-only report runs" 0 "$r"
[ ! -e "$SIM/openshell-calls" ] && ok "no openshell invocation in the whole --net-only run" || bad "openshell was called: $(head -3 "$SIM/openshell-calls")"
kc=$(cat "$SIM/kubectl-calls")
has "cleanup deleted the run namespace (sandbox discovery kubectl-only)" "delete namespace herdrnetes-exp008d-$NR" "$kc"
for w in "statefulset.yaml" "exec " "set image" "rollout" "herdr-statefulset" "p3-pod" "delete pod herdr" "get secret"; do hasnt "...no '$w' in any kubectl call" "$w" "$kc"; done
chk "only the 5 preflight manifests were applied" "gateway-config.yaml namespace.yaml netcheck-pod.yaml networkpolicy-idp.yaml networkpolicy.yaml" "$(grep -o 'apply -f [^ ]*' <<<"$kc" | sed 's|.*/||' | sort -u | tr '\n' ' ' | sed 's/ $//')"
E16=$HXD/run/$NR/e
chk "inventory records OpenShell as not used" "openshell=not-used(network-preflight-only)" "$(cat "$E16/inv/pre/sandboxes.txt")"
has "discovery evidence: kubectl-only" "cli_rc=not-used(network-preflight)" "$(cat "$E16/obs/cleanup-discovery.txt")"
chk "auth-scope records each permitted --net-only invocation (pre apply dns idp verify cleanup report; refused steps exit before init)" 7 "$(grep -c 'scope=net' "$E16/auth-scope")"
chk "nothing refused inside the permitted flow (refused.log empty)" "" "$(cat "$E16/refused.log")"
echo "-- --net-only + IDP_CIDRS: the exact /32 set is the only IdP input; legacy IDP_CIDR refused"
for s in pre idp; do newsim; r=$(IDP_CIDR=192.0.2.0/24 nrun stub-exec "$NR" "$s"); chk "--net-only refuses the legacy IDP_CIDR at $s (exit 2)" 2 "$r"; [ ! -e "$SIM/kubectl-calls" ] && ok "...$s: nothing executed" || bad "...$s: kubectl called"; done
newsim; E16=$HXD/run/$NR/e; for s in pre apply; do nrun stub-exec "$NR" "$s" >/dev/null; done; nl2 blocked "$NA" "$NB" >"$SIM/netlog"; r=$(nrun stub-exec "$NR" net dns); chk "--net-only net dns with two pod-resolved addresses passes" 0 "$r"
r=$(IDP_CIDRS=$NB/32,$NA/32 nrun stub-exec "$NR" idp); chk "--net-only idp with the exact two-address set" 0 "$r"; chk "...mode cidrs" cidrs "$(cat "$E16/idp-mode")"
chk "...render.sh received the CANONICAL set despite the readonly freeze (order A,B from input B,A)" "$NA/32 $NB/32" "$(sed -n 's/^ *cidr: //p' "$E16/rendered/networkpolicy-idp.yaml" | tr '\n' ' ' | sed 's/ $//')"
hasnt "...no readonly-variable error in the render log" "readonly" "$(cat "$E16/obs/render.txt")"
nl2 ok "$NA" "$NB" >"$SIM/netlog"; cp "$E16/idp-mode" "$SC/idp-mode.bak"; echo cidr >"$E16/idp-mode"; r=$(nrun stub-exec "$NR" net verify); chk "--net-only verify STOPs if the mode marker is not cidrs (never a legacy downgrade)" 3 "$r"; has "...reason" "requires the exact IDP_CIDRS mode" "$(cat "$SC/step.out")"
newsim; E16=$HXD/run/$NR/e; for s in pre apply; do nrun stub-exec "$NR" "$s" >/dev/null; done; nl2 blocked "$NA" "$NB" >"$SIM/netlog"; nrun stub-exec "$NR" net dns >/dev/null; IDP_CIDRS=$NA/32,$NB/32 nrun stub-exec "$NR" idp >/dev/null
nl2 ok "$NA" "$NB" >"$SIM/netlog"; r=$(nrun stub-exec "$NR" net verify); chk "--net-only verify passes: both approved addresses reachable, gateway ok, external blocked" 0 "$r"
r=$(nrun stub-exec "$NR" cleanup); chk "...cleanup completes" 0 "$r"; [ ! -e "$SIM/openshell-calls" ] && ok "...still no openshell call" || bad "...openshell called"
newsim; E16=$HXD/run/$NR/e; for s in pre apply; do nrun stub-exec "$NR" "$s" >/dev/null; done; nl2 blocked "$NA" "$NB" >"$SIM/netlog"; nrun stub-exec "$NR" net dns >/dev/null; : >"$SIM/kubectl-calls"
r=$(IDP_CIDRS=$NA/32 nrun stub-exec "$NR" idp); chk "--net-only idp with a subset of the pod-resolved set STOPs" 3 "$r"; hasnt "...nothing applied" "networkpolicy-idp" "$(cat "$SIM/kubectl-calls")"
r=$(IDP_CIDRS=$NA/32,$NB/32 nrun stub-exec "$NR" idp); chk "...and the RUN cannot retry idp (single attempt after a STOP)" 4 "$r"
r=$(nrun stub-exec "$NR" cleanup); chk "...cleanup after the STOP completes" 0 "$r"
newsim; for s in pre apply; do nrun stub-exec "$NR" "$s" >/dev/null; done; : >"$SIM/kubectl-calls"; r=$(IDP_CIDRS=$NA/32 IDP_CIDR=192.0.2.0/24 nrun stub-exec "$NR" cleanup); chk "--net-only cleanup ignores leftover IDP_CIDRS/IDP_CIDR (rc 0)" 0 "$r"; has "...namespace deleted" "delete namespace herdrnetes-exp008d-$NR" "$(cat "$SIM/kubectl-calls")"
echo "-- cleanup keeps the namespace when it cannot prove that no sandbox exists"
for c in "cr-present:printf 'openshell/exp008d-$NR\n' >\"\$SIM/crs\"" "cr-unreadable:touch \"\$SIM/fail-crs\"" "full-d1-state:touch \"\$E16/done-create\""; do
  newsim; E16=$HXD/run/$NR/e; for s in pre apply; do nrun stub-exec "$NR" "$s" >/dev/null; done; eval "${c#*:}"; : >"$SIM/kubectl-calls"
  r=$(nrun stub-exec "$NR" cleanup); chk "cleanup ${c%%:*}: incomplete (rc 1, owner inspection)" 1 "$r"; hasnt "...${c%%:*}: namespace kept" "delete namespace" "$(cat "$SIM/kubectl-calls")"
  hasnt "...${c%%:*}: no PVC delete call" "delete pvc" "$(cat "$SIM/kubectl-calls")"
  [ ! -e "$SIM/openshell-calls" ] && ok "...${c%%:*}: still no openshell call" || bad "...${c%%:*}: openshell called"
done
echo "-- a later full-D1 herdr step in the same RUN collects the OpenShell pre-lists first"
newsim; E16=$HXD/run/$NR/e; for s in pre apply net:dns idp net:verify; do nrun stub-exec "$NR" "$s" >/dev/null; done
S stub-exec "$NR" herdr >"$SC/step.out" 2>&1 </dev/null
[ -s "$E16/inv/pre/openshell-backfill.txt" ] && ok "backfill recorded" || bad "no backfill at herdr"
hasnt "...inv/pre/sandboxes.txt no longer the not-used marker" "not-used(network-preflight-only)" "$(cat "$E16/inv/pre/sandboxes.txt")"
has "...collected through the guarded O wrapper" "sandbox list --workspace exp008d" "$(cat "$SIM/openshell-calls" 2>/dev/null)"

echo "-- wrappers refuse under the network scope even when called directly"
wr() { L stub-exec "D1_SCOPE=net; mkdir -p \"\$E/rendered\"; $1; echo rc=\$?; cat \"\$E/refused.log\"" 2>&1; }
for c in "O sandbox list --workspace exp008d" "O gateway list" "KXH endpoint" "KXP probe.invalid" "KXW ident" "KP3 abc123" "client_start" \
         "KW -n \$NS set image statefulset/herdr herdr=ghcr.io/x/h@sha256:$(printf 'a%.0s' {1..64})" "KW -n \$NS delete pod herdr-0 --grace-period=30" \
         "KW -n \$NS rollout status statefulset/herdr --timeout=5s" "KW -n \$NS delete pod p3 --wait=true --timeout=60s" \
         "touch \$E/rendered/herdr-statefulset.yaml; KW apply -f \$E/rendered/herdr-statefulset.yaml" "touch \$E/rendered/p3-pod.yaml; KW apply -f \$E/rendered/p3-pod.yaml" \
         "touch \$E/rendered/extra.yaml; KW apply -f \$E/rendered/extra.yaml"; do
  newsim; o=$(wr "$c"); has "net scope refuses: ${c##*; }" "rc=97" "$o"; has "...reason names the scope" "network-preflight-only" "$o"
  [ ! -e "$SIM/openshell-calls" ] && ! grep -q -E 'set image|exec |rollout|herdr-0|p3' "$SIM/kubectl-calls" 2>/dev/null && ok "...not executed" || bad "...executed: ${c##*; }"
done
sts="apiVersion: apps/v1\nkind: StatefulSet\nmetadata:\n  name: herdr\n  namespace: herdrnetes-exp008d-$NR\nspec: {}\n"
pod="apiVersion: v1\nkind: Pod\nmetadata:\n  name: NAME\n  namespace: herdrnetes-exp008d-$NR\nspec:\n  containers:\n  - name: c\n    image: ghcr.io/x/h@sha256:$(printf 'b%.0s' {1..64})\n"
newsim; o=$(wr "printf '$sts' >\$E/rendered/netcheck-pod.yaml; KW apply -f \$E/rendered/netcheck-pod.yaml"); has "a StatefulSet renamed to netcheck-pod.yaml is refused by the kind check" "rc=97" "$o"
newsim; o=$(wr "printf '${pod//NAME/herdr}' >\$E/rendered/netcheck-pod.yaml; KW apply -f \$E/rendered/netcheck-pod.yaml"); has "a Pod not named netcheck is refused" "rc=97" "$o"
newsim; o=$(wr "printf '${pod//NAME/netcheck}' >\$E/rendered/netcheck-pod.yaml; KW apply -f \$E/rendered/netcheck-pod.yaml"); has "the netcheck Pod itself is accepted (positive control)" "rc=0" "$o"
npol() { local l="apiVersion: networking.k8s.io/v1\nkind: NetworkPolicy\nmetadata:\n  name: herdr-egress-idp\n  namespace: herdrnetes-exp008d-$NR\nspec:\n  podSelector: {}\n  policyTypes: [Egress]\n  egress:\n  - to:\n" c; for c in "$@"; do l="$l    - ipBlock:\n        cidr: $c\n"; done; printf '%s' "$l    ports:\n    - {protocol: TCP, port: 443}\n"; }
newsim; o=$(wr "printf '$(npol 192.0.2.10/32 198.51.100.7/32)' >\$E/rendered/networkpolicy-idp.yaml; KW apply -f \$E/rendered/networkpolicy-idp.yaml"); has "net scope KW guard: an IdP policy with two /32 ipBlocks is accepted" "rc=0" "$o"
newsim; o=$(wr "printf '$(npol 192.0.2.0/24)' >\$E/rendered/networkpolicy-idp.yaml; KW apply -f \$E/rendered/networkpolicy-idp.yaml"); has "net scope KW guard: a /24 ipBlock is refused (exact /32 only)" "rc=97" "$o"
newsim; o=$(wr "printf '$(npol 192.0.2.10/32 198.51.100.0/25)' >\$E/rendered/networkpolicy-idp.yaml; KW apply -f \$E/rendered/networkpolicy-idp.yaml"); has "net scope KW guard: one wider peer among /32s is refused" "rc=97" "$o"
newsim; o=$(wr "printf '$(npol 203.0.113.1/32 203.0.113.2/32 203.0.113.3/32 203.0.113.4/32 203.0.113.5/32 203.0.113.6/32 203.0.113.7/32 203.0.113.8/32 203.0.113.9/32)' >\$E/rendered/networkpolicy-idp.yaml; KW apply -f \$E/rendered/networkpolicy-idp.yaml"); has "net scope KW guard: more than 8 ipBlocks refused" "rc=97" "$o"
o=$(L stub-exec "mkdir -p \"\$E/rendered\"; printf '$(npol 192.0.2.0/24)' >\$E/rendered/networkpolicy-idp.yaml; KW apply -f \$E/rendered/networkpolicy-idp.yaml; echo rc=\$?" 2>&1); has "full scope still accepts a legacy /24 IdP ipBlock (full-D1 semantics unchanged)" "rc=0" "$o"
o=$(L stub-exec "mkdir -p \"\$E/rendered\"; printf '$sts' >\$E/rendered/x.yaml; KW apply -f \$E/rendered/x.yaml; echo rc=\$?" 2>&1); has "full scope still accepts a run-namespace StatefulSet (full-D1 semantics unchanged)" "rc=0" "$o"

echo "-- site-d1.env under --net-only is PARSED (allowlisted KEY=value), never sourced: no code, no scope/step/guard changes"
for c in "D1_SCOPE=full" "D1_MODE=live" "STEP=herdr" "RUN=0101-0101" "E=/nonexistent" "KW() { echo PWNED; }" "date() { echo 0; }" "CTX=\$(touch \$SIM/PWNED)" 'CTX="c1"' "CTX=a;touch x" "export CTX=c1" \
         "IDP_CIDR=203.0.113.0/24" "IDP_CIDRS=203.0.113.9/32" "IDP_CIDR_PRIVATE_OK=1" "GW_CFG_SRC=/tmp" "LEASE_LIB=/dev/null" "PATH=/tmp" "CTX=c1 # ok\nCTX=c2" \
         "CTX=a\x1b[31m" "CTX=a\x01" "CTX=a\xc2\xa0b" "CTX=a\tb" "CTX=a#b"; do
  newsim; printf '%b\n' "$c" >"$HXD/site-d1.env"; r=$(nrun stub-exec "$NR" pre); chk "site line refused: $(head -c 40 <<<"$c" | tr '\n' ' ')" 2 "$r"
  [ ! -e "$SIM/kubectl-calls" ] && [ ! -e "$SIM/PWNED" ] && ok "...nothing executed" || bad "...something ran for: $c"
done
newsim; printf '# IDP_CIDR is measured pod-side; never set here\n\n   # indented comment\nPROBE_HOST=probe-site.invalid   # trailing comment\n' >"$HXD/site-d1.env"; r=$(nrun stub-exec "$NR" pre); chk "comments, blank lines and an allowlisted key are accepted" 0 "$r"
has "...the parsed value is used (netcheck renders the site PROBE_HOST)" "probe-site.invalid" "$(cat "$HXD/run/$NR/e/rendered/netcheck-pod.yaml")"
newsim; ln -s /dev/null "$HXD/site-d1.env"; r=$(nrun stub-exec "$NR" pre); chk "a symlinked site file is refused under --net-only" 2 "$r"
newsim; printf 'KW() { echo PWNED; }\n' >"$HXD/site-d1.env"; r=$(EI stub-exec "$D/d1/staged1.sh" --stub-exec "$NR" pre >"$SC/step.out" 2>&1; echo $?); chk "full scope (unchanged): the site file is still sourced as before" 0 "$r"

echo "-- the approval record (pure check: no cluster, no git, fabricated inputs)"
RV=$(printf '1%.0s' {1..40}); SH=$(printf '2%.0s' {1..64}); WS0=2026-12-01T14:00:00Z; WE0=2026-12-01T16:00:00Z; NOW=$(date -u -d 2026-12-01T15:00:00Z +%s)
mkrec() { # mkrec <file> [key=value overrides...]: the 8-line record, mode 0600
  local f=$1 run=$NR rev=$RV ctx=c1 uid=u1 sh=$SH ws=$WS0 we=$WE0 kv; shift
  for kv in "$@"; do case $kv in run=*) run=${kv#*=} ;; rev=*) rev=${kv#*=} ;; ctx=*) ctx=${kv#*=} ;; uid=*) uid=${kv#*=} ;; sh=*) sh=${kv#*=} ;; ws=*) ws=${kv#*=} ;; we=*) we=${kv#*=} ;; esac; done
  printf 'EXP008D-D1-NETWORK-PREFLIGHT-APPROVED-BY-OWNER/1\nrun=%s\nrevision=%s\ncontext=%s\nkube_system_uid=%s\nsite_env_sha256=%s\nwindow_start=%s\nwindow_end=%s\n' "$run" "$rev" "$ctx" "$uid" "$sh" "$ws" "$we" >"$f"; chmod 600 "$f"
}
RC=$SC/rec; mkdir -p "$RC"
rc_chk() { # rc_chk <name> <expected-code> <file> [now] [window]
  local o; o=$(L dry-run "netonly_record_check '$3' $NR c1 u1 $RV $SH ${4:-$NOW} ${5:-1}" 2>&1); chk "record: $1" "$2" "$o"; }
mkrec "$RC/ok"; rc_chk "valid record accepted" ok "$RC/ok"
rc_chk "missing" record:missing-or-not-regular "$RC/none"
ln -s "$RC/ok" "$RC/link"; rc_chk "symlink refused" record:missing-or-not-regular "$RC/link"
mkrec "$RC/gw"; chmod 664 "$RC/gw"; rc_chk "group-writable refused" record:group-or-world-writable "$RC/gw"
mkrec "$RC/ro"; chmod 400 "$RC/ro"; rc_chk "mode 0400 accepted" ok "$RC/ro"
: >"$RC/empty"; chmod 600 "$RC/empty"; rc_chk "empty refused" record:size "$RC/empty"
{ cat "$RC/ok"; head -c 1100 /dev/zero | tr '\0' a; echo; } >"$RC/big"; chmod 600 "$RC/big"; rc_chk "over 1 KiB refused" record:size "$RC/big"
sed 's/^run=/run=\r/' "$RC/ok" >"$RC/cr"; chmod 600 "$RC/cr"; rc_chk "carriage return refused" record:characters "$RC/cr"
head -c -1 "$RC/ok" >"$RC/nonl"; chmod 600 "$RC/nonl"; rc_chk "missing final newline refused" record:characters "$RC/nonl"
{ cat "$RC/ok"; echo '# note'; } >"$RC/cmt"; chmod 600 "$RC/cmt"; rc_chk "comment line refused" record:line-count "$RC/cmt"
{ cat "$RC/ok"; echo; } >"$RC/blank"; chmod 600 "$RC/blank"; rc_chk "blank line refused" record:line-count "$RC/blank"
sed '1s/.*/D1-approved-by-owner/' "$RC/ok" >"$RC/hdr"; chmod 600 "$RC/hdr"; rc_chk "the full-D1 approval line is not a network record" record:header "$RC/hdr"
awk 'NR==2{a=$0;next} NR==3{print;print a;next} 1' "$RC/ok" >"$RC/order"; chmod 600 "$RC/order"; rc_chk "keys out of order refused" record:key-run "$RC/order"
sed '4s/.*/run='"$NR"'/' "$RC/ok" >"$RC/dup"; chmod 600 "$RC/dup"; rc_chk "duplicate key refused" record:key-context "$RC/dup"
mkrec "$RC/sub" run=11128-12001; rc_chk "substring RUN refused (exact match only)" record:mismatch-run "$RC/sub"
mkrec "$RC/other" run=1129-0900; rc_chk "another RUN's record refused" record:mismatch-run "$RC/other"
mkrec "$RC/rev" rev="$(printf '3%.0s' {1..40})"; rc_chk "other revision refused" record:mismatch-revision "$RC/rev"
mkrec "$RC/ctx" ctx=c2; rc_chk "other context refused" record:mismatch-context "$RC/ctx"
mkrec "$RC/uid" uid=u2; rc_chk "other kube-system UID refused" record:mismatch-kube_system_uid "$RC/uid"
mkrec "$RC/sh" sh="$(printf '4%.0s' {1..64})"; rc_chk "changed site file refused" record:mismatch-site_env_sha256 "$RC/sh"
mkrec "$RC/ectx" ctx=; rc_chk "empty context refused" record:key-context "$RC/ectx"
rc_chk "before the window refused" record:outside-window "$RC/ok" "$(date -u -d 2026-12-01T13:59:59Z +%s)"
rc_chk "at window_end refused (half-open window)" record:outside-window "$RC/ok" "$(date -u -d 2026-12-01T16:00:00Z +%s)"
rc_chk "window start accepted" ok "$RC/ok" "$(date -u -d 2026-12-01T14:00:00Z +%s)"
rc_chk "cleanup/report: an expired window is still accepted (window 0)" ok "$RC/ok" "$(date -u -d 2026-12-02T09:00:00Z +%s)" 0
mkrec "$RC/w5" we=2026-12-01T19:00:01Z; rc_chk "window over 4 h refused" record:window-length "$RC/w5"
mkrec "$RC/wrev" ws=2026-12-01T16:00:00Z we=2026-12-01T14:00:00Z; rc_chk "start after end refused" record:window-length "$RC/wrev"
for wv in 2026-12-01T14:00:00 "2026-12-01 14:00:00Z" 2026-02-30T14:00:00Z 2026-12-01T14:00:00+00:00 "now"; do mkrec "$RC/wf" "ws=$wv"; rc_chk "window format '$wv' refused" record:window-format "$RC/wf"; done
rc_chk "a non-numeric clock refused" record:bad-clock "$RC/ok" x

echo "-- src_rev: the revision binding refuses a modified or extended checkout"
GR=$SC/gitrepo; mkdir -p "$GR/stage-d/d1" "$GR/stage-d/k8s"; echo a >"$GR/stage-d/d1/f"; echo b >"$GR/stage-d/k8s/t.tmpl"
git -C "$GR" init -q && git -C "$GR" add -A && git -C "$GR" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m t
sr() { L dry-run "X008='$GR'; src_rev" 2>&1; }
chk "src_rev on a clean checkout prints HEAD" "$(git -C "$GR" rev-parse HEAD)" "$(sr)"
mkdir -p "$GR/stage-d/d1/__pycache__"; echo x >"$GR/stage-d/d1/__pycache__/c.pyc"; chk "src_rev ignores __pycache__" "$(git -C "$GR" rev-parse HEAD)" "$(sr)"
echo x >"$GR/stage-d/k8s/extra.tmpl"; chk "src_rev refuses an untracked harness file" src:untracked-harness-file "$(sr)"; rm "$GR/stage-d/k8s/extra.tmpl"
echo c >>"$GR/stage-d/d1/f"; chk "src_rev refuses a modified tracked file" src:tracked-changes "$(sr)"

echo "-- live --net-only refusals (no cluster: they all stop before any kubectl call)"
LH=$SC/lhome; LX=$LH/.cache/hxd; mkdir -p "$LX/d1-gateway"; cp "$GWFX2/in/metadata.json" "$GWFX2/in/ca.crt" "$GWFX2/in/server.crt" "$LX/d1-gateway/"
printf 'CTX=c1\nPIN_KUBE_SYSTEM_UID=u1\nGATEWAY_SVC_DNS=gw.gwns.svc.cluster.local\nGATEWAY_NS=gwns\nGATEWAY_POD_LABEL_KEY=k\nGATEWAY_POD_LABEL_VALUE=v\nCRED_SECRET=c1\nPROBE_HOST=probe.invalid\nLIVE_HERDR_NS=livens\nSTORAGE_CLASS=sc1\nPOD_GATEWAY_NAME=gwx\nOIDC_EXPECT_ISSUER=https://idp.example.invalid/application/o/openshell/\nOIDC_EXPECT_CLIENT_ID=openshell-cli\nOIDC_EXPECT_AUDIENCE=openshell\nKUBECTL_BIN=/bin/true\nIMG_HA=ghcr.io/x/ha@sha256:%s\nIMG_HB=ghcr.io/x/hb@sha256:%s\nIMG_HB2=ghcr.io/x/hc@sha256:%s\n' "$(printf 'a%.0s' {1..64})" "$(printf 'b%.0s' {1..64})" "$(printf 'c%.0s' {1..64})" >"$LX/site-d1.env"
# the fixture issuer is a placeholder (.invalid), which live refuses: use a test issuer that the fixture metadata does not carry only where the record is the subject
sed -i 's|^OIDC_EXPECT_ISSUER=.*|OIDC_EXPECT_ISSUER=https://idp.test.example/o/|' "$LX/site-d1.env"
lvn() { env -i HOME="$LH" PATH="$UVBIN:/usr/bin:/bin" D1_WORKSPACE=exp008d KUBECTL_BIN=/bin/true "$@" 2>&1; }
o=$(lvn "$D/d1/staged1.sh" --live --net-only "$NR" pre); r=$?; chk "live --net-only with no network record refused (exit 2)" 2 "$r"; has "...names the network record" "owner-approval-d1-net-$NR" "$o"
printf 'D1-approved-by-owner\n%s\n' "$NR" >"$LX/owner-approval-d1"
o=$(lvn "$D/d1/staged1.sh" --live --net-only "$NR" pre); r=$?; chk "live --net-only does NOT fall back to owner-approval-d1" 2 "$r"; hasnt "...and did not reach the cluster step" "kube-system UID" "$o"
rm -f "$LX/owner-approval-d1"
SITESHA=$(sha256sum <"$LX/site-d1.env" | cut -c1-64); NWS=$(date -u -d '-30 min' +%FT%TZ); NWE=$(date -u -d '+60 min' +%FT%TZ)
HEADREV=$(git -C "$X" rev-parse HEAD)
printf 'EXP008D-D1-NETWORK-PREFLIGHT-APPROVED-BY-OWNER/1\nrun=%s\nrevision=%s\ncontext=c1\nkube_system_uid=u1\nsite_env_sha256=%s\nwindow_start=%s\nwindow_end=%s\n' "$NR" "$HEADREV" "$SITESHA" "$NWS" "$NWE" >"$LX/owner-approval-d1-net-$NR"; chmod 600 "$LX/owner-approval-d1-net-$NR"
o=$(lvn "$D/d1/staged1.sh" --live "$NR" pre); r=$?; chk "plain --live never accepts the network record (exit 2)" 2 "$r"; has "...asks for the full D1 approval" "owner-approval-d1 containing" "$o"
for s in herdr create ctl t1 t8 all; do o=$(lvn "$D/d1/staged1.sh" --live --net-only "$NR" "$s"); chk "live --net-only $s refused even with a valid record" 2 "$?"; done
o=$(lvn HX_D1="$SC/elsewhere" "$D/d1/staged1.sh" --live --net-only "$NR" pre); chk "live --net-only refuses HX_D1 (record location is fixed)" 2 "$?"
o=$(lvn LEASE_LIB=/dev/null "$D/d1/staged1.sh" --live --net-only "$NR" pre); chk "live --net-only refuses LEASE_LIB from the environment" 2 "$?"
o=$(lvn KUBECTL_BIN=/usr/bin/false CTX=other "$D/d1/staged1.sh" --live --net-only "$NR" herdr); chk "live --net-only: refused step regardless of environment" 2 "$?"
cp "$LX/site-d1.env" "$SC/site.bak"; sed -i 's|^KUBECTL_BIN=.*|KUBECTL_BIN=kubectl|' "$LX/site-d1.env"; o=$(lvn "$D/d1/staged1.sh" --live --net-only "$NR" pre); chk "live --net-only needs an absolute KUBECTL_BIN" 2 "$?"; has "...reason" "absolute" "$o"
sed -i '/^PROBE_HOST=/d' "$LX/site-d1.env"; o=$(lvn PROBE_HOST=env.invalid "$D/d1/staged1.sh" --live --net-only "$NR" pre); chk "live --net-only ignores site parameters from the environment (PROBE_HOST missing from the file)" 2 "$?"; has "...reason" "PROBE_HOST must be set in" "$o"; cp "$SC/site.bak" "$LX/site-d1.env"
if [ -z "$(git -C "$X" status --porcelain --untracked-files=no -- . 2>&1)" ]; then
  o=$(lvn "$D/d1/staged1.sh" --live --net-only "$NR" pre); r=$?; chk "valid record: authorization passes; pre then STOPs at the kube-system pin (exit 3, /bin/true kubectl)" 3 "$r"; has "...the pin, not the authorization, stopped it" "kube-system UID does not match" "$o"
  rm -rf "$LX/run"; o=$(lvn CTX=c2 "$D/d1/staged1.sh" --live --net-only "$NR" pre); r=$?; chk "valid record, different CTX in the environment: the site file's CTX wins and still matches (exit 3)" 3 "$r"
  rm -rf "$LX/run"; sed -i 's/^PROBE_HOST=probe.invalid$/PROBE_HOST=probe2.invalid/' "$LX/site-d1.env"; o=$(lvn "$D/d1/staged1.sh" --live --net-only "$NR" pre); r=$?; chk "edited site file (hash no longer bound) refused" 2 "$r"; has "...reason" "site_env_sha256" "$o"; sed -i 's/^PROBE_HOST=probe2.invalid$/PROBE_HOST=probe.invalid/' "$LX/site-d1.env"
  rm -rf "$LX/run"; mkrec "$LX/owner-approval-d1-net-$NR" rev="$HEADREV" sh="$SITESHA" ws="$(date -u -d '-3 hour' +%FT%TZ)" we="$(date -u -d '-1 hour' +%FT%TZ)"; sed -i 's/^context=.*/context=c1/;s/^kube_system_uid=.*/kube_system_uid=u1/' "$LX/owner-approval-d1-net-$NR"
  o=$(lvn "$D/d1/staged1.sh" --live --net-only "$NR" pre); r=$?; chk "expired window: pre refused" 2 "$r"; has "...reason" "outside-window" "$o"
  o=$(lvn "$D/d1/staged1.sh" --live --net-only "$NR" cleanup); r=$?; [ "$r" != 2 ] && ok "expired window: cleanup still passes the authorization (rc $r)" || bad "cleanup refused after the window: $o"
  # live gates exercised with mutations, against the kubectl stub (no cluster)
  LS=$SC/lsim; mkdir -p "$LS"; echo u1 >"$LS/ks-uid"; sed -i 's|"oidc_issuer": *"[^"]*"|"oidc_issuer":"https://idp.test.example/o/"|' "$LX/d1-gateway/metadata.json"
  sed -i "s|^KUBECTL_BIN=.*|KUBECTL_BIN=$T/stubs/kubectl|" "$LX/site-d1.env"; SITESHA=$(sha256sum <"$LX/site-d1.env" | cut -c1-64)
  lrec() { mkrec "$LX/owner-approval-d1-net-$NR" rev="$HEADREV" sh="$SITESHA" ws="$1" we="$2"; }
  lst() { env -i HOME="$LH" PATH="$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)")" UV_CACHE_DIR="$HOME/.cache/uv" UV_PYTHON_INSTALL_DIR="$HOME/.local/share/uv/python" D1_WORKSPACE=exp008d ${IDP_CIDRS+"IDP_CIDRS=$IDP_CIDRS"} SIM="$LS" SIM_RUN="$NR" SIM_SBX="exp008d-$NR" POLL_S=0.2 "$D/d1/staged1.sh" --live --net-only "$NR" "$@" >"$SC/step.out" 2>&1 </dev/null; echo $?; }
  rm -rf "$LX/run"; lrec "$(date -u -d '-30 min' +%FT%TZ)" "$(date -u -d '+60 min' +%FT%TZ)"
  r=$(lst pre); chk "live+stub --net-only pre passes" 0 "$r"; r=$(lst apply); chk "live+stub --net-only apply passes (KW gate: record, window, live UID)" 0 "$r"; chk "...no STOP or refusal in apply" "" "$(grep -o -E '(STOP|REFUSED).*' "$SC/step.out" | head -3)"
  has "...--context from the bound site file" "--context c1" "$(cat "$LS/kubectl-calls")"
  echo u2 >"$LS/ks-uid"; : >"$LS/kubectl-calls"; r=$(lst net dns); chk "live+stub: kube-system UID changed mid-run -> the KW gate refuses the netcheck apply (STOP)" 3 "$r"; hasnt "...netcheck not applied" "netcheck-pod.yaml" "$(cat "$LS/kubectl-calls")"
  echo u1 >"$LS/ks-uid"; lrec "$(date -u -d '-3 hour' +%FT%TZ)" "$(date -u -d '-1 hour' +%FT%TZ)"
  : >"$LS/kubectl-calls"; r=$(lst cleanup); chk "live+stub: cleanup after the window and after a STOP completes" 0 "$r"; has "...run namespace deleted" "delete namespace herdrnetes-exp008d-$NR" "$(cat "$LS/kubectl-calls")"
  [ ! -e "$LS/openshell-calls" ] && ok "live+stub: no openshell call" || bad "live+stub: openshell called"
  # IDP_CIDRS under live: a fresh RUN state on a fresh stub cluster (the record still binds this RUN, revision and site file)
  LS0=$LS; LS=$SC/lsim2; mkdir -p "$LS"; echo u1 >"$LS/ks-uid"; rm -rf "$LX/run"; lrec "$(date -u -d '-30 min' +%FT%TZ)" "$(date -u -d '+60 min' +%FT%TZ)"
  r=$(lst pre); chk "live+stub IDP_CIDRS RUN: pre passes" 0 "$r"; r=$(lst apply); chk "live+stub IDP_CIDRS RUN: apply passes" 0 "$r"; r=$(lst net dns); chk "live+stub IDP_CIDRS RUN: net dns passes" 0 "$r"
  : >"$LS/kubectl-calls"; r=$(lst idp); chk "live+stub: idp without IDP_CIDRS refused (no placeholder in live)" 4 "$r"; hasnt "...nothing applied" "networkpolicy-idp" "$(cat "$LS/kubectl-calls")"
  r=$(IDP_CIDRS=192.0.2.10/32 lst idp); chk "live+stub: a TEST-NET IDP_CIDRS is refused in live mode (STOP)" 3 "$r"; has "...reason" "documentation TEST-NET" "$(cat "$SC/step.out")"; hasnt "...nothing applied" "networkpolicy-idp" "$(cat "$LS/kubectl-calls")"
  lrec "$(date -u -d '-3 hour' +%FT%TZ)" "$(date -u -d '-1 hour' +%FT%TZ)"; : >"$LS/kubectl-calls"; r=$(lst cleanup); chk "live+stub: cleanup after the IDP_CIDRS STOP and after the window completes" 0 "$r"; has "...run namespace deleted" "delete namespace herdrnetes-exp008d-$NR" "$(cat "$LS/kubectl-calls")"
  LS=$LS0
  rm -f "$LX/owner-approval-d1-net-$NR"; r=$(lst cleanup); chk "live+stub: cleanup without any record refused" 2 "$r"
else
  skip "live --net-only positive chain (needs a checkout with no tracked changes: the record binds HEAD)"
fi
echo "-- hygiene: no secrets, tokens, internal hostnames, or untracked placeholders"
files=$(ls "$D"/k8s/* "$D"/d1/* "$T"/run.sh "$T"/stubs/* "$T"/golden/* 2>/dev/null)
n1=$(grep -E -l 'sk-ant-[A-Za-z0-9_-]{20,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.|BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{30,}|AKIA[0-9A-Z]{16}' $files 2>/dev/null | wc -l); chk "no secret-shaped strings in k8s/, d1/, tests/d1" 0 "$n1"
n2=$(grep -E -n '\.(internal|lan|corp|home\.arpa)\b|\b(10\.[0-9]+\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+)\b' $files 2>/dev/null | wc -l); chk "no internal hostnames or private IPs" 0 "$n2"
n3=$(grep -E -n '^\s*(kind: Secret|stringData:|data:)' "$D"/k8s/*.tmpl "$D"/k8s/*.env 2>/dev/null | wc -l); chk "no Secret object or data block in the manifests" 0 "$n3"
n4=$(grep -n 'basename' "$D/d1/lib.sh" "$D/d1/staged1.sh" | grep -v -E 'basename --' | wc -l); chk "no 'basename' without -- (FIND-101 class)" 0 "$n4"
n6=$(grep -n -E '(^|[^A-Za-z_])(kubectl|openshell) [a-z]' "$D/d1/staged1.sh" | grep -v -E '^\s*[0-9]+:\s*#|MUTATE|usage|#' | wc -l); chk "staged1.sh never calls kubectl/openshell directly (only the wrappers)" 0 "$n6"
chk "counter image digest pinned in sandbox-counter.env" 1 "$(grep -c 'herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16$' "$D/k8s/sandbox-counter.env")"
chk "counter digest matches the one recorded by Stage B" 1 "$(grep -c '9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16' "$X/k8s/stageb.sh")"
SCB=$(command -v shellcheck || true); [ -n "$SCB" ] || bad "shellcheck is not on PATH (required)"
EXE=$(PATH="$PATH:$(dirname -- "${SCB:-/nonexistent/x}")" EI dry-run env PATH="$UVBIN:/usr/bin:/bin:$(dirname -- "${SCB:-/nonexistent/x}")" shellcheck -S error "$D/d1/lib.sh" "$D/d1/staged1.sh" "$D/d1/owner-identity-check.sh" "$D/k8s/render.sh" "$T/run.sh" "$T/scan.sh" "$T/stubs/kubectl" "$T/stubs/openshell" "$T/stubs/openshell-owner" "$T/gwfixture.sh" 2>&1); [ -z "$EXE" ] && ok "shellcheck -S error clean" || { bad "shellcheck: $(head -n 5 <<<"$EXE")"; }
for f in "$D/d1/lib.sh" "$D/d1/staged1.sh" "$D/d1/owner-identity-check.sh" "$D/k8s/render.sh" "$T/run.sh"; do bash -n "$f" && ok "bash -n $(basename -- "$f")" || bad "bash -n $f"; done

if [ "${RUN_EXISTING:-0}" = 1 ]; then
  echo "== 11. existing suites this harness depends on (stage-c4/tests/run-all.sh includes the unchanged stage-c suite)"
  o=$(env -i HOME="$HOME" PATH="$UVBIN:/usr/bin:/bin:$(dirname "$(command -v jq)"):$(dirname "$(command -v shellcheck)"):$(dirname "$(command -v tmux)")" KUBECONFIG=/dev/null UV_CACHE_DIR="$HOME/.cache/uv" "$X/stage-c4/tests/run-all.sh" 2>&1); rc=$?
  echo "$o" | tail -n 30; [ "$rc" = 0 ] && ok "stage-c + stage-c4 suites pass" || bad "existing suites failed (rc=$rc)"
else skip "existing Stage C/C4 suites (RUN_EXISTING=1)"; fi
echo
echo "PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" = 0 ]
