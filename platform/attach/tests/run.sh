#!/usr/bin/env bash
# provenance: ported from experiments/exp-008/stage-d/tests/hn-attach/run.sh @ 0b6d564 (generalized names and workspace)
# Offline tests for platform/attach/hn-attach with stub openshell + stub herdr (no network, no cluster, dummy credential only).
# Runs every scenario under each POSIX shell found: dash (DASH=/path or PATH) and `bash --posix`.
# Prints PASS n / FAIL n / SKIP n; exits non-zero on any FAIL.   usage: platform/attach/tests/run.sh [--fast]
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
HA=$(cd "$HERE/.." && pwd)/hn-attach
NAMES=$(cd "$HERE/../../contract" && pwd)/names.tsv
STUBS=$HERE/stubs
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/hn-attach-test.XXXXXX"); [ -n "${KEEP:-}" ] && echo "keeping $ROOT" || trap 'rm -rf "$ROOT"' EXIT
PASS=0 FAIL=0 SKIP=0
ok()   { PASS=$((PASS + 1)); [ -z "${V:-}" ] || echo "  ok   $1"; }
bad()  { FAIL=$((FAIL + 1)); echo "  FAIL [$SHNAME] $CUR: $1"; }
chk()  { if eval "$2"; then ok "$1"; else bad "$1 ($2)"; fi; }
SECRET=dummy-not-a-secret-4f9c1

# ---- Herdr's resume-argv validator, re-implemented as an oracle (herdr v0.9.5/v0.9.4 src/agent_resume.rs:56-89;
# MAX_RESUME_ARGS=64 and MAX_RESUME_ARGV_BYTES=8192 at lines 7-8; identical in both versions).
resume_valid() { # argv...
  [ "$#" -ge 1 ] && [ "$#" -le 64 ] || return 1
  tot=0; for a in "$@"; do tot=$((tot + $(printf %s "$a" | LC_ALL=C wc -c))); done; [ "$tot" -le 8192 ] || return 1
  for a in "$@"; do case $a in *"'"*) return 1;; esac; printf %s "$a" | LC_ALL=C grep -q '[[:cntrl:]]' && return 1; done
  case $1 in ''|-*|*[!A-Za-z0-9_.-]*) return 1;; esac
  return 0
}

setup() { # setup <scenario>; creates sandboxed dirs, default env, default scripts
  unset HN_ATTACH_RESET_AFTER_S HN_ATTACH_GET_TIMEOUT_S HN_ATTACH_LOGIN_RETRY_S HN_ATTACH_POLL_S   # prefix assignments to a function persist in POSIX shells
  CUR=$1; T=$ROOT/$SHNAME-$1; rm -rf "$T"; mkdir -p "$T/sim" "$T/state"
  export SIM=$T/sim OPENSHELL_BIN=$STUBS/openshell HERDR_BIN=$STUBS/herdr HERDR_PANE_ID=w1:p1
  export HN_ATTACH_CRED_FILE=$T/cred HN_ATTACH_STATE_DIR=$T/state HN_ATTACH_RETRY_TOTAL_S=3 HN_ATTACH_POLL_S=0 HN_ATTACH_POLL_INTERVAL_S=1
  export HN_ATTACH_SSH_CONFIG=$T/ssh_config; : >"$T/ssh_config"
  printf 'OPENSHELL_OIDC_CLIENT_SECRET=%s\nOPENSHELL_GATEWAY=gw-test\nOPENSHELL_WORKSPACE=herdrnetes\nOPENSHELL_GATEWAY_INSECURE=1\nPATH=/evil\nEVIL=1\nOPENSHELL_SYSTEM_GATEWAY_DIR=/ro/gw\n' "$SECRET" >"$T/cred"
  echo "1000 Ready null" >"$SIM/state-now"; unset OPENSHELL_GATEWAY_INSECURE
  : >"$SIM/herdr-calls"
}
runha() { # runha <sandbox> -> sets RC; out in $T/out, $T/err
  timeout 90 $SHCMD "$HA" "$@" </dev/null >"$T/out" 2>"$T/err"; RC=$?
}
calls() { grep -c "$1" "$2" 2>/dev/null || true; }
seqs() { sed -n 's/.* --seq \([0-9]*\).*/\1/p' "$SIM/herdr-calls"; }
seq_increasing() { prev=-1; for s in $(seqs); do [ "$s" -gt "$prev" ] || return 1; prev=$s; done; return 0; }
states() { printf '%s\n' "$@" >"$SIM/get-states"; }
modes() { printf '%s\n' "$@" >"$SIM/connect-seq"; }
released() { grep -q 'pane release-agent' "$SIM/herdr-calls"; }

scenarios() {
  S=hn-a1

  setup detach; modes "rc 0"; runha $S
  chk "detach: exit 0" '[ $RC -eq 0 ]'
  chk "detach: one register then one release" '[ "$(calls "pane report-agent" "$SIM/herdr-calls")" = 1 ] && [ "$(calls "pane release-agent" "$SIM/herdr-calls")" = 1 ]'
  chk "detach: register argv exact" 'grep -q -- "pane report-agent w1:p1 --source herdrnetes-openshell --agent openshell --state idle --seq [0-9]* -- hn-attach $S 1000\$" "$SIM/herdr-calls"'
  chk "detach: release argv exact" 'grep -q -- "pane release-agent w1:p1 --source herdrnetes-openshell --agent openshell --seq [0-9]*\$" "$SIM/herdr-calls"'
  chk "detach: seq strictly increasing (release > register)" 'seq_increasing && [ "$(seqs | wc -l)" = 2 ]'
  chk "detach: classify detach logged" 'grep -q "event=classify sandbox=$S result=detach" "$T/err"'
  chk "detach: log file mirrors stderr events" 'for e in start baseline register connect exit classify release done; do grep -q "event=$e " "$T/state/hn-attach.log" || exit 1; done'
  chk "detach: start logs ppid, tty, pane" 'grep -q "event=start sandbox=$S ppid=[0-9]* tty=.* pane=w1:p1" "$T/err"'
  chk "every log line carries pid=<n> ts=<epoch-ms>, ts non-decreasing, one pid per run" '! grep -qv " pid=[0-9][0-9]* ts=[0-9]\{13\}\$" "$T/state/hn-attach.log" && [ "$(sed -n "s/.* pid=\([0-9]*\) .*/\1/p" "$T/state/hn-attach.log" | sort -u | wc -l)" = 1 ] && [ "$(sed -n "s/.* ts=\([0-9]*\)\$/\1/p" "$T/state/hn-attach.log")" = "$(sed -n "s/.* ts=\([0-9]*\)\$/\1/p" "$T/state/hn-attach.log" | sort -n)" ]'
  chk "notice (#4445) printed before first connect" 'l1=$(grep -n "read-only. notice" "$T/err" | head -1 | cut -d: -f1); l2=$(grep -n "event=connect" "$T/err" | head -1 | cut -d: -f1); [ -n "$l1" ] && [ "$l1" -lt "$l2" ]'
  chk "resume argv (after --) valid per Herdr oracle" 'set -- $(sed -n "s/.* -- \(hn-attach .*\)\$/\1/p" "$SIM/herdr-calls" | head -1); resume_valid "$@" && [ "$#" = 3 ]'

  setup terminal-exitcode; modes "rc 0"; states "1000 Ready null" "1000 Ready null" "1000 Ready 0"; runha $S
  chk "terminal exit_code: exit 10, released, no reconnect" '[ $RC -eq 10 ] && released && [ "$(cat $SIM/conn-n)" = 1 ]'
  chk "terminal: #4949 operator hint and phase printed" 'grep -q "NVIDIA/OpenShell#4949" "$T/err" && grep -q "phase=Ready exit_code=0" "$T/err"'
  chk "terminal: seq increasing" 'seq_increasing'
  for ph in Completed Error Stopping Stopped Suspending Suspended Deleting; do
    setup "terminal-$ph"; modes "rc 0"; states "1000 Ready null" "1000 Ready null" "1000 $ph null"; runha $S
    chk "terminal phase $ph: exit 10 + release" '[ $RC -eq 10 ] && released && grep -q "result=terminal phase=$ph" "$T/err"'
  done
  setup terminal-lag; modes "rc 0"; states "1000 Ready null" "1000 Ready null" "1000 Ready null" "1000 Ready null" "1000 Completed 0"; HN_ATTACH_POLL_S=4 runha $S
  chk "terminal result lagging the exit is found by polling" '[ $RC -eq 10 ] && released'

  setup identity; modes "rc 0"; states "1000 Ready null" "1000 Ready null" "2000 Ready null"; runha $S
  chk "identity change after an attach: exit 11, loud NEW MAIN PROCESS, released, one connect" '[ $RC -eq 11 ] && released && grep -q "NEW MAIN PROCESS" "$T/err" && [ "$(cat $SIM/conn-n)" = 1 ]'
  setup identity-pre; modes "rc 0"; states "1000 Ready null" "2000 Ready null"; runha $S
  chk "m5: identity re-checked immediately before the FIRST connect: exit 11, zero connects" '[ $RC -eq 11 ] && released && [ ! -e "$SIM/conn-n" ]'
  setup identity-retry; modes "rc 255" "rc 0"; states "1000 Ready null" "1000 Ready null" "1000 Ready null" "2000 Ready null"; runha $S
  chk "identity re-checked before reattach: changed -> 11, never reconnects" '[ $RC -eq 11 ] && [ "$(cat $SIM/conn-n)" = 1 ] && released'

  setup transport-bound; modes "rc 255"; HN_ATTACH_RETRY_TOTAL_S=4 ; t0=$(date +%s); HN_ATTACH_RETRY_TOTAL_S=4 runha $S; el=$(( $(date +%s) - t0 ))
  chk "transport exhausted: exit 12, released" '[ $RC -eq 12 ] && released && grep -q "retries exhausted" "$T/err"'
  chk "transport: bounded (elapsed ${el}s within [4, 4+backoff slack 9])" '[ $el -ge 4 ] && [ $el -le 13 ]'
  chk "transport: several reconnects, retry events logged with elapsed_s" '[ "$(cat $SIM/conn-n)" -ge 2 ] && grep -q "event=retry sandbox=$S n=1 elapsed_s=" "$T/err"'
  chk "transport: release seq above register seq" 'seq_increasing'
  setup transport-recover; modes "rc 255" "rc 0"; runha $S
  chk "transport then clean detach: exit 0 after 2 connects" '[ $RC -eq 0 ] && [ "$(cat $SIM/conn-n)" = 2 ]'
  setup transport-notready; modes "rc 0"; echo "1000 Provisioning null" >"$SIM/state-now"; HN_ATTACH_RETRY_TOTAL_S=2 runha $S
  chk "exit 0 while phase is not Ready is transport, not detach" '[ $RC -eq 12 ] && grep -q "result=transport phase=Provisioning" "$T/err"'

  setup expect-match; modes "rc 0"; runha $S 1000
  chk "expected start matching the live identity: proceeds, register carries it" '[ $RC -eq 0 ] && grep -q -- "-- hn-attach $S 1000\$" "$SIM/herdr-calls"'
  setup expect-mismatch; modes "rc 0"; runha $S 999
  chk "restored run with replaced main process: exit 11 NEW MAIN PROCESS, released, never connects" '[ $RC -eq 11 ] && grep -q "NEW MAIN PROCESS" "$T/err" && released && [ ! -e "$SIM/conn-n" ] && seq_increasing'
  for bad in x 12a "-5" 99999999999999999999; do setup "badexp-$bad"; runha $S "$bad"; chk "bad expected start rejected: $bad" '[ $RC -eq 2 ] && [ ! -e "$SIM/os-calls" ]'; done

  setup baseline-fail; states fail; runha $S
  chk "baseline unavailable: exit 3, no register, no connect" '[ $RC -eq 3 ] && [ ! -s "$SIM/herdr-calls" ] && [ ! -e "$SIM/conn-n" ]'
  setup baseline-nostart; echo "0 Ready null" >"$SIM/state-now"; runha $S
  chk "baseline without started_time: exit 3" '[ $RC -eq 3 ]'
  setup baseline-terminal; echo "1000 Completed 0" >"$SIM/state-now"; runha $S
  chk "baseline already terminal: exit 10, nothing registered or released" '[ $RC -eq 10 ] && [ ! -s "$SIM/herdr-calls" ] && [ ! -e "$SIM/conn-n" ]'

  setup names; : >"$T/PWNED"; rm "$T/PWNED"
  nl='
'
  for n in "" foo -x -- --help hn- hn-A "hn-a b" "hn-a;touch $T/PWNED" "hn-a'b" 'hn-$(touch '"$T"'/PWNED)' \
      'hn-`touch '"$T"'/PWNED`' "hn-a${nl}b" "hn-$(printf 'a%.0s' $(seq 1 17))" "hn-../x" "hn-a/b" " hn-a" "hn-a "; do
    runha "$n"; chk "bad name rejected exit 2: $(printf %s "$n" | head -c 30 | tr '\n' ' ')" '[ $RC -eq 2 ] && [ ! -e "$SIM/os-calls" ] && [ ! -e "$T/PWNED" ] && [ ! -s "$SIM/herdr-calls" ]'
  done
  runha; chk "no args: exit 2" '[ $RC -eq 2 ]'; runha $S $S; chk "two args: exit 2" '[ $RC -eq 2 ]'
  setup names-ok; modes "rc 0"; runha "hn-$(printf 'a%.0s' $(seq 1 16))"; chk "19-char name (the gateway limit) accepted" '[ $RC -eq 0 ]'
  setup names-dashlead; modes "rc 0"; runha hn--x-; chk "dash inside name accepted and passed after --" '[ $RC -eq 0 ] && grep -q "^sandbox get --workspace herdrnetes -o json -- hn--x-\$" "$SIM/os-calls" && grep -q "^sandbox connect --workspace herdrnetes -- hn--x-\$" "$SIM/os-calls"'

  setup creds; modes "rc 0"; mkdir "$T/callerhome"; echo keep >"$T/callerhome/sentinel"
  export OPENSHELL_GATEWAY_INSECURE=1 SSH_AUTH_SOCK=/ambient/agent OPENSHELL_GATEWAY_ENDPOINT=https://ambient.invalid OPENSHELL_TLS_CA=/x OPENSHELL_SSH_LOG_LEVEL=DEBUG; oldhome=$HOME; export HOME=$T/callerhome; runha $S; export HOME=$oldhome
  unset OPENSHELL_GATEWAY_INSECURE SSH_AUTH_SOCK OPENSHELL_GATEWAY_ENDPOINT OPENSHELL_TLS_CA OPENSHELL_SSH_LOG_LEVEL
  chk "creds: secret reaches the openshell child env" 'grep -qx "OPENSHELL_OIDC_CLIENT_SECRET=$SECRET" "$SIM/child-env"'
  chk "creds: secret absent from argv records, herdr calls, stdout, stderr, log, state dir" '! grep -rq -- "$SECRET" "$SIM/os-calls" "$SIM/herdr-calls" "$T/out" "$T/err" "$T/state"'
  chk "creds: only allowlisted names exported (gateway, workspace, sysdir yes; PATH=/evil, EVIL, INSECURE, ENDPOINT no)" 'grep -qx "OPENSHELL_GATEWAY=gw-test" "$SIM/child-env" && grep -qx "OPENSHELL_WORKSPACE=herdrnetes" "$SIM/child-env" && grep -qx "OPENSHELL_SYSTEM_GATEWAY_DIR=/ro/gw" "$SIM/child-env" && ! grep -q "^EVIL=\|^PATH=/evil\|^OPENSHELL_GATEWAY_INSECURE\|^OPENSHELL_GATEWAY_ENDPOINT" "$SIM/child-env"'
  chk "creds: child HOME and XDG_CONFIG_HOME both under state dir (tmpfs)" 'grep -qx "HOME=$T/state/home" "$SIM/child-env" && grep -qx "XDG_CONFIG_HOME=$T/state/xdg" "$SIM/child-env"'
  chk "creds: ambient SSH_AUTH_SOCK not passed to child" '! grep -q "^SSH_AUTH_SOCK=" "$SIM/child-env"'
  chk "creds: ssh shim first in child PATH, ssh config path passed" 'grep -q "^PATH=$T/state/bin:" "$SIM/child-env" && grep -qx "HN_ATTACH_SSH_CONFIG=$T/ssh_config" "$SIM/child-env"'
  chk "creds: the hn-attach shell itself (parent of the stub, read via /proc) never holds the secret" '[ -s "$SIM/parent-env" ] && ! grep -q -- "$SECRET" "$SIM/parent-env" && ! grep -q "^OPENSHELL_OIDC_CLIENT_SECRET=" "$SIM/parent-env"'
  chk "creds: login ran once and is skipped once a token exists (calls=1 across get/guard/connect/polls)" '[ "$(wc -l <"$SIM/login-calls")" = 1 ]'
  chk "creds: ambient OPENSHELL_TLS_CA / OPENSHELL_SSH_LOG_LEVEL scrubbed from the child" '! grep -q "^OPENSHELL_TLS_CA=\|^OPENSHELL_SSH_LOG_LEVEL=" "$SIM/child-env"'

  chk "creds: caller HOME untouched (listing unchanged, sentinel intact)" '[ "$(ls -A "$T/callerhome")" = "sentinel" ] && [ "$(cat "$T/callerhome/sentinel")" = keep ]'
  # D1 gateway bootstrap layout (d1-preflight.md 3.1): the pod env, not the credential file, names the read-only system
  # gateway dir and the CA dir; a kubelet ConfigMap volume is emulated (..data indirection, items at fixed paths).
  setup d1bootstrap; modes "rc 0"
  printf 'OPENSHELL_OIDC_CLIENT_SECRET=%s\nOPENSHELL_GATEWAY=gw-test\nOPENSHELL_WORKSPACE=herdrnetes\n' "$SECRET" >"$T/cred"
  CM=$T/cm; mkdir -p "$CM/..2026_11_30/gateways/gw-test/mtls"; echo '{}' >"$CM/..2026_11_30/gateways/gw-test/metadata.json"; echo 'test-ca-pem' >"$CM/..2026_11_30/gateways/gw-test/mtls/ca.crt"
  ln -s ..2026_11_30 "$CM/..data"; ln -s ..data/gateways "$CM/gateways"
  export OPENSHELL_SYSTEM_GATEWAY_DIR=$CM HN_ATTACH_MTLS_DIR=$CM/gateways/gw-test/mtls; runha $S; unset OPENSHELL_SYSTEM_GATEWAY_DIR HN_ATTACH_MTLS_DIR
  chk "d1bootstrap: attach succeeds" '[ $RC -eq 0 ]'
  chk "d1bootstrap: env OPENSHELL_SYSTEM_GATEWAY_DIR reaches the openshell child unchanged" 'grep -qx "OPENSHELL_SYSTEM_GATEWAY_DIR=$CM" "$SIM/child-env"'
  chk "d1bootstrap: the tmpfs XDG gateways/<gw>/mtls is a symlink to the mounted CA dir and ca.crt resolves" '[ -L "$T/state/xdg/openshell/gateways/gw-test/mtls" ] && [ "$(readlink "$T/state/xdg/openshell/gateways/gw-test/mtls")" = "$CM/gateways/gw-test/mtls" ] && grep -qx test-ca-pem "$T/state/xdg/openshell/gateways/gw-test/mtls/ca.crt"'
  chk "d1bootstrap: no user metadata.json shadows the system registry, no client cert/key appears" '[ ! -e "$T/state/xdg/openshell/gateways/gw-test/metadata.json" ] && [ ! -e "$T/state/xdg/openshell/gateways/gw-test/mtls/tls.key" ] && [ ! -e "$T/state/xdg/openshell/gateways/gw-test/mtls/tls.crt" ]'
  chk "d1bootstrap: the gateway is selected from the credential file, TLS never disabled" 'grep -qx "OPENSHELL_GATEWAY=gw-test" "$SIM/child-env" && ! grep -q "^OPENSHELL_GATEWAY_INSECURE\|^OPENSHELL_GATEWAY_ENDPOINT" "$SIM/child-env"'
  chk "calls: only get / connect / gateway login (never ssh-config, create, delete, exec, forward ...)" '! grep -qv "^sandbox get --workspace herdrnetes -o json -- hn-\|^sandbox connect --workspace herdrnetes -- hn-\|^gateway login -- gw-test\$" "$SIM/os-calls" && ! grep -q "ssh-config" "$SIM/os-calls"'
  chk "calls: OIDC bootstrap uses gateway login (IdP only), once metadata/token absent" 'grep -q "^gateway login -- gw-test\$" "$SIM/os-calls"'

  # hardening: a relative or traversing mTLS dir and a path-like gateway name are ignored (no symlink is created)
  setup d1badmtls; modes "rc 0"
  printf 'OPENSHELL_OIDC_CLIENT_SECRET=%s\nOPENSHELL_GATEWAY=gw-test\nOPENSHELL_WORKSPACE=herdrnetes\n' "$SECRET" >"$T/cred"
  export HN_ATTACH_MTLS_DIR=relative/mtls; runha $S; unset HN_ATTACH_MTLS_DIR
  chk "hardening: a relative HN_ATTACH_MTLS_DIR is ignored and reported, no mtls symlink" '[ ! -e "$T/state/xdg/openshell/gateways/gw-test/mtls" ] && grep -q "must be absolute" "$T/err"'
  setup d1badgw; modes "rc 0"
  printf 'OPENSHELL_OIDC_CLIENT_SECRET=%s\nOPENSHELL_GATEWAY=../evil\nOPENSHELL_WORKSPACE=herdrnetes\n' "$SECRET" >"$T/cred"
  export HN_ATTACH_MTLS_DIR=/abs/mtls; runha $S; unset HN_ATTACH_MTLS_DIR
  chk "hardening: a gateway name with a path component is ignored and reported, nothing created outside the gateways dir" '[ ! -e "$T/state/xdg/openshell/evil" ] && [ ! -e "$T/state/xdg/openshell/gateways/../evil" ] && grep -q "invalid OPENSHELL_GATEWAY" "$T/err"'

  # ssh shim: forces -F and survives a hostile ~/.ssh/config because ssh never sees one without -F
  setup shim; mkdir -p "$T/real"; printf '#!/bin/sh\necho "$@" >"%s/ssh-argv"\n' "$T" >"$T/real/ssh"; chmod +x "$T/real/ssh"; modes "rc 0"; runha $S
  PATH="$T/state/bin:$T/real:$PATH" HN_ATTACH_SHIM_DIR=$T/state/bin HN_ATTACH_SSH_CONFIG=$T/ssh_config "$T/state/bin/ssh" -o X=1 -tt host cmd
  chk "ssh shim execs the real ssh with -F <config> first, then original args" '[ "$(cat $T/ssh-argv)" = "-F $T/ssh_config -o X=1 -tt host cmd" ]'

  setup seqbump; mkdir -p "$T/fk"; printf '#!/bin/sh\ncase "$*" in "+%%s%%3N") echo 5000;; *) exec /usr/bin/date "$@";; esac\n' >"$T/fk/date"; chmod +x "$T/fk/date"
  modes "rc 0"; PATH="$T/fk:$PATH" runha $S
  chk "seq bumped when clock does not advance (5000 then 5001)" '[ "$(seqs | tr "\n" " ")" = "5000 5001 " ]'

  setup nopane; modes "rc 0"; HERDR_PANE_ID= runha $S
  chk "outside Herdr (no pane id): works, no herdr calls" '[ $RC -eq 0 ] && [ ! -s "$SIM/herdr-calls" ]'
  setup herdr-fail; modes "rc 0"; echo 1 >"$SIM/herdr-rc"; runha $S
  chk "herdr register failure is logged, session still proceeds" '[ $RC -eq 0 ] && grep -q "event=register .*rc=1" "$T/err"'

  # The ignore is set inside timeout: GNU timeout 9.7 (Debian trixie, the image) resets an inherited SIG_IGN for HUP; 9.12 keeps it.
  setup sigign; modes "rc 0"; ( exec timeout 90 sh -c 'trap "" HUP; exec "$@"' sh $SHCMD "$HA" $S </dev/null >"$T/out" 2>"$T/err" ); RC=$?
  chk "signals ignored on entry: loud warning, warn event, sigign logged with the HUP bit, still runs (exit 0)" '[ $RC -eq 0 ] && grep -q "WARNING SIGHUP and/or SIGTERM are IGNORED" "$T/err" && grep -q "event=warn sandbox=$S reason=signals_ignored" "$T/err" && v=$(sed -n "s/.*event=start .* sigign=\([0-9a-f]*\) .*/\1/p" "$T/err") && [ -n "$v" ] && [ $(( 0x$v & 1 )) -eq 1 ]'
  # ---- review fixes (M1, M3, M4, m1-m6)
  setup m1-reset; modes "rc 255" "attach 3 255" "rc 255"; HN_ATTACH_RESET_AFTER_S=2 HN_ATTACH_RETRY_TOTAL_S=3 runha $S
  chk "M1: a connect that lasted > RESET_AFTER resets the retry budget (>=4 connects, then 12)" '[ $RC -eq 12 ] && [ "$(cat $SIM/conn-n)" -ge 4 ]'
  setup m1-noreset; modes "rc 255" "attach 3 255" "rc 255"; HN_ATTACH_RESET_AFTER_S=100 HN_ATTACH_RETRY_TOTAL_S=3 runha $S
  chk "M1: without the reset the same sequence exhausts after 2 connects" '[ $RC -eq 12 ] && [ "$(cat $SIM/conn-n)" = 2 ]'
  setup m3-retry; modes "rc 0"; states fail fail "1000 Ready null"; HN_ATTACH_RETRY_TOTAL_S=8 runha $S 1000
  chk "M3: restored run retries the baseline get within the budget, then attaches (exit 0)" '[ $RC -eq 0 ] && grep -q "event=baseline_retry" "$T/err" && grep -q "expected=1000" "$T/err"'
  setup m3-exhaust; states fail; HN_ATTACH_RETRY_TOTAL_S=2 runha $S 1000
  chk "M3: baseline retries exhausted: exit 3, hint prints the FULL resume command with the baseline, no bare form" '[ $RC -eq 3 ] && grep -q "run exactly:  hn-attach $S 1000 " "$T/err" && ! grep -q "hn-attach $S  *(keeps" "$T/err" && [ ! -e "$SIM/conn-n" ]'
  setup m3-manual; states fail; HN_ATTACH_RETRY_TOTAL_S=5 runha $S
  chk "M3: manual run (no baseline arg) fails fast: one get, exit 3" '[ $RC -eq 3 ] && [ "$(cat $SIM/get-n)" = 1 ]'
  setup m4-hang; echo hang >"$SIM/login-mode"; t0=$(date +%s); HN_ATTACH_GET_TIMEOUT_S=2 runha $S; el=$(( $(date +%s) - t0 ))
  chk "M4: hung IdP login is bounded by the timeout: exit 13 in ${el}s, one login attempt, nothing registered" '[ $RC -eq 13 ] && [ $el -le 9 ] && [ "$(wc -l <"$SIM/login-calls")" = 1 ] && [ ! -s "$SIM/herdr-calls" ] && grep -q "result=auth_failed" "$T/err"'
  setup m4-wrong; echo fail >"$SIM/login-mode"; runha $S; r1=$RC; runha $S
  chk "M4: wrong secret: exit 13 both times, and the second run within the stamp window does NOT hit the IdP again" '[ $r1 -eq 13 ] && [ $RC -eq 13 ] && [ "$(wc -l <"$SIM/login-calls")" = 1 ] && [ ! -e "$SIM/conn-n" ]'
  setup m4-token; modes "rc 0"; mkdir -p "$T/state/xdg/openshell/gateways/gw-test"; echo '{}' >"$T/state/xdg/openshell/gateways/gw-test/oidc_token.json"; runha $S
  chk "M4: login is skipped when oidc_token.json already exists" '[ $RC -eq 0 ] && [ ! -e "$SIM/login-calls" ]'
  setup m4-sigterm; echo hang >"$SIM/login-mode"; t0=$(date +%s)
  HN_ATTACH_GET_TIMEOUT_S=8 $SHCMD "$HA" $S </dev/null >"$T/out" 2>"$T/err" & hp=$!; sleep 1; kill -TERM $hp; wait $hp; RC=$?; el=$(( $(date +%s) - t0 ))
  chk "M4: SIGTERM during a hung login is honoured at once (143 in ${el}s, not after the login timeout)" '[ $RC -eq 143 ] && [ $el -le 4 ]'
  setup m1-restart; modes "rc 0"; states "1000 Ready null" "1000 Ready null" "0 Starting 1"; runha $S
  chk "m1: exit_code kept with phase Starting is a restart, not terminal: exit 11 NEW MAIN PROCESS" '[ $RC -eq 11 ] && grep -q "NEW MAIN PROCESS" "$T/err" && ! grep -q "has finished" "$T/err"'
  setup m1-nostart; modes "rc 0"; states "1000 Ready null" "0 Ready null"; HN_ATTACH_RETRY_TOTAL_S=2 runha $S
  chk "m1: no/zero started_time during the guard fails closed: never connects, exit 12" '[ $RC -eq 12 ] && [ ! -e "$SIM/conn-n" ] && grep -q "event=guard sandbox=$S result=uncertain" "$T/err"'
  setup m2-atomic; mkdir -p "$T/real"; printf '#!/bin/sh\nexit 0\n' >"$T/real/ssh"; chmod +x "$T/real/ssh"; modes "rc 0"; runha $S
  ( for i in 1 2 3 4 5 6; do $SHCMD "$HA" $S </dev/null >/dev/null 2>&1; done ) & bg=$!; fails=0
  for i in $(seq 1 300); do PATH="$T/state/bin:$T/real:$PATH" HN_ATTACH_SHIM_DIR=$T/state/bin HN_ATTACH_SSH_CONFIG=$T/ssh_config "$T/state/bin/ssh" x >/dev/null 2>&1 || fails=$((fails + 1)); done; wait $bg
  chk "m2: shim is replaced atomically: 0 of 300 shim execs failed while 6 hn-attach starts rewrote it" '[ $fails -eq 0 ]'
  setup m3-cred; modes "rc 0"; printf 'OPENSHELL_GATEWAY=gw-test\r\nOPENSHELL_WORKSPACE=herdrnetes\r\nOPENSHELL_GATEWAY OPENSHELL_WORKSPACE=bad\r\nOPENSHELL_GATEWAY="quoted"\r\n' >"$T/cred"; runha $S
  chk "m3: CR stripped from values; key with spaces and quoted value skipped; rc 0 in every shell" '[ $RC -eq 0 ] && grep -qx "OPENSHELL_GATEWAY=gw-test" "$SIM/child-env" && grep -qx "OPENSHELL_WORKSPACE=herdrnetes" "$SIM/child-env" && ! grep -q "OPENSHELL_GATEWAY OPENSHELL" "$SIM/child-env"'
  chk "m3: diagnostics name only the line numbers (3 and 4), never the content" 'grep -q "credential file line 3 ignored" "$T/err" && grep -q "credential file line 4 ignored" "$T/err" && ! grep -q "bad\\|\"quoted\"" "$T/err"'
  setup m6-retry; modes "rc 0"; echo 1 >"$SIM/herdr-failn"; runha $S
  chk "m6: report-agent failing once is retried with a higher seq and then registered/released" '[ $RC -eq 0 ] && [ "$(calls "pane report-agent" "$SIM/herdr-calls")" = 2 ] && released && seq_increasing'
  setup m6-fail; modes "rc 0"; echo 99 >"$SIM/herdr-failn"; runha $S
  chk "m6: registration that never succeeds warns and makes no release call" '[ $RC -eq 0 ] && grep -q "WARNING Herdr did not accept" "$T/err" && ! released'

  # signals under a real pty (job-control / foreground reasoning): see pty_run.py
  if [ -z "${FAST:-}" ]; then
  for sg in HUP TERM INT; do
    setup "signal-$sg"; modes "interactive"
    out=$(timeout 60 uv run --no-project python -I "$HERE/pty_run.py" $SHCMD -- "$HA" $S $sg 2>&1); prc=$?
    chk "pty SIG$sg: start event logs sigign with HUP and TERM clear, no warning" 'v=$(sed -n "s/.*event=start .* sigign=\([0-9a-f]*\) .*/\1/p" "$T/state/hn-attach.log" | head -1) && [ -n "$v" ] && [ $(( 0x$v & 0x4001 )) -eq 0 ] && ! grep -q "reason=signals_ignored" "$T/state/hn-attach.log"'
    chk "pty SIG$sg: $(echo "$out" | grep -c 'RESULT ok') checks ok, child stdin works, exit 128+N, child killed" '[ $prc -eq 0 ]'
    [ $prc -eq 0 ] || echo "$out" | sed 's/^/      /'
    if [ $sg = INT ]; then
      chk "pty SIGINT (user cancel): released, signal event released=yes" 'released && grep -q "event=signal sandbox=$S name=INT released=yes" "$T/state/hn-attach.log"'
    else
      chk "pty SIG$sg: NOT released, signal event logged released=no" '! released && grep -q "event=signal sandbox=$S name=$sg released=no" "$T/state/hn-attach.log" && [ "$(calls "pane report-agent" "$SIM/herdr-calls")" = 1 ]'
    fi
  done
  fi

  # ---- workspace selection (fail closed; v0.1.9 CLI otherwise falls back to `default` silently)
  setup ws-explicit; modes "rc 0"; runha $S
  chk "ws: get and connect pass --workspace explicitly (flag wins over env)" '[ $RC -eq 0 ] && grep -q "^sandbox get --workspace herdrnetes -o json -- $S\$" "$SIM/os-calls" && grep -q "^sandbox connect --workspace herdrnetes -- $S\$" "$SIM/os-calls" && ! grep -q "^sandbox \(get\|connect\) -- \|^sandbox get -o json" "$SIM/os-calls"'
  chk "ws: child env OPENSHELL_WORKSPACE is the validated value" 'grep -qx "OPENSHELL_WORKSPACE=herdrnetes" "$SIM/child-env"'
  for c in "missing|OPENSHELL_GATEWAY=gw-test" "default|OPENSHELL_WORKSPACE=default" "trailingdash|OPENSHELL_WORKSPACE=herdrnetes-" "empty|OPENSHELL_WORKSPACE=" "twice|OPENSHELL_WORKSPACE=herdrnetes\nOPENSHELL_WORKSPACE=herdrnetes" "upper|OPENSHELL_WORKSPACE=Herdrnetes" "dashlead|OPENSHELL_WORKSPACE=-herdrnetes" "quoted|OPENSHELL_WORKSPACE=\"herdrnetes\"" "space|OPENSHELL_WORKSPACE=herdr netes" "long|OPENSHELL_WORKSPACE=$(printf 'a%.0s' $(seq 1 64))"; do
    setup "ws-bad-${c%%|*}"; modes "rc 0"; printf "OPENSHELL_OIDC_CLIENT_SECRET=%s\n${c#*|}\n" "$SECRET" >"$T/cred"; runha $S
    chk "ws: ${c%%|*} workspace refused: exit 2, no openshell call, no Herdr registration" '[ $RC -eq 2 ] && [ ! -e "$SIM/os-calls" ] && [ ! -s "$SIM/herdr-calls" ] && grep -q "OPENSHELL_WORKSPACE must appear exactly once in the credential file, a DNS label other than .default." "$T/err"'
  done
  # ---- auth classification (FIND-113: a rejected cached token is auth_failed, not a transport error; shapes STUB-DERIVED)
  for a in unauth nocreds; do
    setup "auth-$a"; modes "rc 0"; states "$a"; runha $S
    chk "auth $a at baseline: exit 13, one get (no retry), nothing registered, no connect" '[ $RC -eq 13 ] && [ "$(cat $SIM/get-n)" = 1 ] && [ ! -s "$SIM/herdr-calls" ] && [ ! -e "$SIM/conn-n" ] && grep -q "result=auth_failed" "$T/err"'
    setup "auth-$a-restored"; modes "rc 0"; states "$a"; HN_ATTACH_RETRY_TOTAL_S=3 runha $S 1000
    chk "auth $a on a restored run: exit 13 at once, not retried within the budget" '[ $RC -eq 13 ] && [ "$(cat $SIM/get-n)" = 1 ]'
  done
  setup auth-mid; modes "rc 0"; states "1000 Ready null" "1000 Ready null" unauth; runha $S
  chk "auth failure while classifying after a connect: exit 13, released, one connect" '[ $RC -eq 13 ] && released && [ "$(cat $SIM/conn-n)" = 1 ]'
  setup auth-other; modes "rc 0"; states fail fail "1000 Ready null"; HN_ATTACH_RETRY_TOTAL_S=8 runha $S 1000
  chk "negative control: an ordinary transport error is still retried (not 13)" '[ $RC -eq 0 ] && grep -q "event=baseline_retry" "$T/err"'
  chk "auth: the stderr text is not echoed to the log or terminal" '! grep -qi "token rejected" "$T/err" "$T/state/hn-attach.log"'

  # ---- status file for `hn status`
  setup stfile; modes "rc 0"; runha $S
  chk "status file: valid, last_rc 0 and input_ready false after a clean detach" '[ "$(sed "s/, \"pid\".*/}/" "$T/state/$S.json")" = "{\"last_rc\": 0, \"input_ready\": false}" ]'
  chk "status file: input_ready true and last_rc null while connect runs" '[ "$(sed "s/, \"pid\".*/}/" "$SIM/state-at-connect")" = "{\"last_rc\": null, \"input_ready\": true}" ]'
  chk "status file: replaced atomically (no temp files left)" '[ -z "$(ls -A "$T/state" | grep "^\\.")" ]'
  chk "status file: pid and updated_at (epoch s) present" 'grep -Eq "\"pid\": [0-9]+, \"updated_at\": [0-9]{10}\}\$" "$T/state/$S.json"'
  setup stfile-reset; modes "rc 255" "rc 0"; runha $S
  chk "status file: input_ready is false whenever hn-attach is not in connect (every get after a connect sees false)" '[ -s "$SIM/state-at-get" ] && [ "$(cat $SIM/conn-n)" = 2 ] && ! grep -q "\"input_ready\": true" "$SIM/state-at-get"'
  setup stfile-term; modes "rc 0"; states "1000 Ready null" "1000 Ready null" "1000 Completed 0"; runha $S
  chk "status file: last_rc 10 after a terminal exit" '[ $RC -eq 10 ] && [ "$(sed "s/, \"pid\".*/}/" "$T/state/$S.json")" = "{\"last_rc\": 10, \"input_ready\": false}" ]'
  setup stfile-auth; states unauth; runha $S
  chk "status file: last_rc 13 surfaced for auth_failed" '[ "$(sed "s/, \"pid\".*/}/" "$T/state/$S.json")" = "{\"last_rc\": 13, \"input_ready\": false}" ]'
  setup stfile-id; modes "rc 0"; runha $S 999
  chk "status file: last_rc 11 after an identity mismatch" '[ "$(sed "s/, \"pid\".*/}/" "$T/state/$S.json")" = "{\"last_rc\": 11, \"input_ready\": false}" ]'

  # ---- generalization: workspace is whatever the validated credential file says; prefix configurable; names.tsv contract
  setup ws-other; modes "rc 0"; printf 'OPENSHELL_GATEWAY=gw-test\nOPENSHELL_WORKSPACE=team-a\n' >"$T/cred"; runha $S
  chk "ws: any valid DNS-label workspace from the credential file is used (nothing pinned)" '[ $RC -eq 0 ] && grep -q "^sandbox get --workspace team-a -o json -- $S\$" "$SIM/os-calls" && ! grep -q "herdrnetes" "$SIM/os-calls"'
  setup prefix-cfg; modes "rc 0"; HN_ATTACH_PREFIX=ab runha ab-x
  chk "prefix: HN_ATTACH_PREFIX=ab accepts ab-x" '[ $RC -eq 0 ] && grep -q -- "-- hn-attach ab-x 1000\$" "$SIM/herdr-calls"'
  setup prefix-cfg2; HN_ATTACH_PREFIX=ab runha hn-x
  chk "prefix: HN_ATTACH_PREFIX=ab refuses the default-prefix name hn-x (exit 2, no calls)" '[ $RC -eq 2 ] && [ ! -e "$SIM/os-calls" ]'
  for bp in "" "A" "a-b" 'a b' "a;b"; do setup "prefix-bad"; HN_ATTACH_PREFIX=$bp runha hn-x
    chk "prefix: invalid HN_ATTACH_PREFIX '$bp' fails closed" '[ $RC -eq 2 ] && [ ! -e "$SIM/os-calls" ]'; done
  # names.tsv (platform/contract): the attach_rule column is the single source of truth, shared with the Python CLI
  nl=$(grep -vc '^#' "$NAMES"); ntsv=0
  for i in $(seq 1 "$(wc -l <"$NAMES")"); do
    line=$(sed -n "${i}p" "$NAMES"); case $line in '#'*|'') continue;; esac
    nm=$(printf '%s' "$line" | cut -f1); rule=$(printf '%s' "$line" | cut -f2); nm=$(printf '%b' "$nm"; printf x); nm=${nm%x}
    setup "tsv-$i"; modes "rc 0"; runha "$nm"; ntsv=$((ntsv + 1))
    if [ "$rule" = valid ]; then chk "names.tsv line $i valid: $(printf %s "$nm" | head -c 25 | tr '\n' ' ')" '[ $RC -eq 0 ]'
    else chk "names.tsv line $i invalid: $(printf %s "$nm" | head -c 25 | tr '\n' ' ')" '[ $RC -eq 2 ] && [ ! -e "$SIM/os-calls" ] && [ ! -s "$SIM/herdr-calls" ]'; fi
  done
  CUR=names.tsv; chk "names.tsv: every contract row was exercised ($ntsv of $nl)" '[ "$ntsv" -eq "$nl" ] && [ "$ntsv" -ge 20 ]'

  setup ws-nocred; modes "rc 0"; rm -f "$T/cred"; runha $S
  chk "ws: no credential file -> refused (exit 2), never a default-workspace call" '[ $RC -eq 2 ] && [ ! -e "$SIM/os-calls" ]'
  setup ws-inh-conflict; modes "rc 0"; OPENSHELL_WORKSPACE=default; export OPENSHELL_WORKSPACE; runha $S; unset OPENSHELL_WORKSPACE
  chk "ws: inherited OPENSHELL_WORKSPACE that differs from the credential file -> exit 2, no call" '[ $RC -eq 2 ] && [ ! -e "$SIM/os-calls" ]'
  setup ws-inh-same; modes "rc 0"; OPENSHELL_WORKSPACE=herdrnetes; export OPENSHELL_WORKSPACE; runha $S; unset OPENSHELL_WORKSPACE
  chk "ws: inherited value equal to the credential file is accepted" '[ $RC -eq 0 ] && grep -q "^sandbox connect --workspace herdrnetes -- $S\$" "$SIM/os-calls"'
  setup ws-crlf; modes "rc 0"; printf 'OPENSHELL_GATEWAY=gw-test\r\nOPENSHELL_WORKSPACE=herdrnetes\r\n' >"$T/cred"; runha $S
  chk "ws: CRLF credential file still selects the workspace" '[ $RC -eq 0 ] && grep -q "^sandbox get --workspace herdrnetes -o json -- $S\$" "$SIM/os-calls"'

}

# ---- oracle self-test (shell independent)
SHNAME=oracle; CUR=oracle
chk "oracle accepts [hn-attach hn-x]" 'resume_valid hn-attach hn-x'
chk "oracle rejects path command"          '! resume_valid /usr/local/bin/hn-attach x'
chk "oracle rejects leading dash"          '! resume_valid -hn x'
chk "oracle rejects apostrophe"            "! resume_valid hn-attach \"a'b\""
chk "oracle rejects control char"          '! resume_valid hn-attach "$(printf "a\001b")"'
chk "oracle rejects 65 args"               '! resume_valid $(seq 1 65 | sed s/^/a/)'
chk "oracle rejects >8192 bytes"           '! resume_valid hn-attach "$(head -c 8200 /dev/zero | tr "\0" a)"'

[ "${1:-}" = --fast ] && FAST=1
DASH=${DASH:-$(command -v dash || true)}
for spec in "dash:$DASH" "bash-posix:bash --posix"; do
  SHNAME=${spec%%:*}; SHCMD=${spec#*:}
  if [ -z "$SHCMD" ] || ! command -v ${SHCMD%% *} >/dev/null 2>&1; then SKIP=$((SKIP + 1)); echo "SKIP: $SHNAME not available"; continue; fi
  echo "== shell: $SHNAME ($SHCMD)"; scenarios
done
echo "PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" -eq 0 ] && [ "$PASS" -gt 0 ]
