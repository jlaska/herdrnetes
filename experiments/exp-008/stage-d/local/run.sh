#!/usr/bin/env bash
# EXP-008 Stage D0, P2: hn-attach against a REAL local Herdr (0.9.5 and 0.9.4 release binaries, sha256-verified) with a
# stub `openshell` (simulated attached session + `sandbox get` state). No cluster, no gateway, no credential.
#   local/run.sh [--versions "0.9.5 0.9.4"] [--only <scenario>]      HN_P2_DL=<dir with herdr-<ver>> HN_P2_WORK=<dir>
# Isolation: every Herdr gets its own HOME/XDG_*/socket; only PIDs this script started are ever signalled (matched
# by recorded pid AND by our socket path in /proc/<pid>/environ). The user's own Herdr is never addressed.
# The API socket path must be < 108 bytes, so sockets live in a short /tmp/hnp2.* dir; everything else under WORK.
# Evidence (sanitized, text only): local/evidence/<timestamp>/<version>/<scenario>/ and records.txt.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); STAGE=$(cd "$HERE/.." && pwd)
. "$HERE/lease.sh"
unset SSH_AUTH_SOCK; umask 077
declare -A SHA=([0.9.5]=14d9e8bc8b4a9e0118d77c32266f76d461f09b40342eb23752960bd89f59929d [0.9.4]=493304fbefb0ed0ea0455f373b47f48d24e8774bc7974f4c916ad2e937675b23) # experiments/exp-002/image/build.sh:24-25
VERSIONS="0.9.5 0.9.4"; ONLY=
while [ $# -gt 0 ]; do case $1 in --versions) VERSIONS=$2; shift 2;; --only) ONLY=$2; shift 2;; *) echo "usage: run.sh [--versions V] [--only S]" >&2; exit 2;; esac; done
WORK=${HN_P2_WORK:-$(mktemp -d "${TMPDIR:-/tmp}/hn-p2.XXXXXX")}; mkdir -p "$WORK/dl"
SOCKD=$(mktemp -d /tmp/hnp2.XXXXXX); chmod 700 "$SOCKD"
TS=$(date +%m%d-%H%M%S); EV=$HERE/evidence/$TS; mkdir -p "$EV"
PASS=0 FAIL=0 SKIP=0 NRUN=0; MYPIDS=(); CLIENTS=()
san() { sed -e "s|$WORK|<WORK>|g" -e "s|$SOCKD|<SOCK>|g" -e "s|$HOME|<HOME>|g" -e "s|/tmp/claude-[0-9]*/[^ \"']*scratchpad|<SCRATCH>|g"; }
ok() { PASS=$((PASS + 1)); echo "  ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; }
chk() { if eval "$2"; then ok "$1"; else bad "$1  [$2]"; fi; }
rec() { echo "RECORD [$VER/$SCN] $*" | tee -a "$EV/records.txt"; }
wait_for() { local n=$1; shift; local i; for ((i = 0; i < n * 2; i++)); do "$@" && return 0; sleep 0.5; done; return 1; }

# ---------------------------------------------------------------- binaries
fetch() { # fetch <ver> -> $WORK/dl/herdr-<ver>, sha256-verified (download only if absent)
  local v=$1 f=$WORK/dl/herdr-$1
  if [ ! -f "$f" ]; then
    if [ -f "${HN_P2_DL:-/nonexistent}/herdr-$v" ]; then cp "$HN_P2_DL/herdr-$v" "$f"
    else curl -fsSLo "$f" "https://github.com/herdrdev/herdr/releases/download/v$v/herdr-linux-x86_64" || return 1; fi
  fi
  [ "$(sha256sum "$f" | cut -d' ' -f1)" = "${SHA[$v]}" ] || { echo "REFUSE: sha256 mismatch for herdr $v" >&2; return 1; }
  chmod 755 "$f"
}

# ---------------------------------------------------------------- one isolated Herdr environment
newrun() { # newrun <ver> <scenario>: fresh dirs, config, stub bin; sets R, SENV, SIM, SOCK
  VER=$1; SCN=$2; NRUN=$((NRUN + 1)); R=$WORK/$VER-$SCN; mkdir -p "$R"/{home,config/herdr,state,data,run,sim,hnstate,bin,work}; chmod 700 "$R/run"
  SOCK=$SOCKD/$NRUN.sock; SIM=$R/sim
  ln -sf "$WORK/dl/herdr-$VER" "$R/bin/herdr"; ln -sf "$STAGE/image/hn-attach" "$R/bin/hn-attach"; ln -sf "$STAGE/tests/hn-attach/stubs/openshell" "$R/bin/openshell"
  printf '#!/bin/sh\nexec /usr/bin/bash --noprofile --norc -i "$@"\n' >"$R/pane-shell"; chmod +x "$R/pane-shell"
  printf 'onboarding = false\n[update]\nversion_check = false\nmanifest_check = false\n[terminal]\ndefault_shell = "%s/pane-shell"\nshell_mode = "non_login"\n[session]\nresume_agents_on_restore = true\n' "$R" >"$R/config/herdr/config.toml"
  echo "1000 Ready null" >"$SIM/state-now"; echo "interactive" >"$SIM/connect-seq"
  SENV=("HERDR_SOCKET_PATH=$SOCK" "HOME=$R/home" "XDG_CONFIG_HOME=$R/config" "XDG_RUNTIME_DIR=$R/run" "XDG_STATE_HOME=$R/state" "XDG_DATA_HOME=$R/data"
        "PATH=$R/bin:/usr/bin:/bin" "TERM=xterm-256color" "LANG=C.UTF-8" "SIM=$SIM" "OPENSHELL_BIN=$R/bin/openshell" "HN_ATTACH_STATE_DIR=$R/hnstate"
        "HN_ATTACH_CRED_FILE=$R/cred" "HN_ATTACH_SSH_CONFIG=$R/none" "HN_ATTACH_POLL_S=0" "HN_ATTACH_RETRY_TOTAL_S=10")
  # Workspace only (PR #56): hn-attach refuses (rc 2, reason=workspace) without exactly one OPENSHELL_WORKSPACE=exp008d.
  # No secret and no OPENSHELL_GATEWAY, so os_run never attempts a login against the stub.
  printf 'OPENSHELL_WORKSPACE=exp008d\n' >"$R/cred"
  : >"$R/harness-calls"; SPID=
}
hx() { echo "$*" >>"$R/harness-calls"; timeout -k 3 30 env -i "${SENV[@]}" "$R/bin/herdr" "$@"; }
mine() { [ -r "/proc/$1/environ" ] && tr '\0' '\n' <"/proc/$1/environ" | grep -qx "HERDR_SOCKET_PATH=$SOCK"; }
start_server() {
  rm -f -- "$SOCK" "${SOCK%.sock}-client.sock"
  # The server is started with SIGHUP and SIGINT IGNORED on purpose (as under nohup): panes must still get default dispositions.
  ( trap '' HUP INT; exec setsid env -i "${SENV[@]}" "$R/bin/herdr" server >>"$R/server.log" 2>&1 </dev/null ) &
  SPID=$!; MYPIDS+=("$SPID")
  wait_for 15 test -S "$SOCK" || { echo "server did not start" >&2; return 1; }
  wait_for 5 mine "$SPID" && grep -q 'herdr' "/proc/$SPID/cmdline" 2>/dev/null || { echo "pid $SPID is not our server" >&2; return 1; }
}
alive() { [ -n "$1" ] && [ -d "/proc/$1" ] && ! grep -q '^State:.*Z' "/proc/$1/status" 2>/dev/null; }
stop_clean() { hx server stop >/dev/null 2>&1; wait_for 20 bash -c "! [ -d /proc/$SPID ] || grep -q '^State:.*Z' /proc/$SPID/status 2>/dev/null"; wait "$SPID" 2>/dev/null; return 0; }
kill9() { mine "$SPID" || { echo "REFUSE kill: $SPID is not ours" >&2; return 1; }; kill -KILL "$SPID"; wait "$SPID" 2>/dev/null; return 0; }
start_client() { # start_client <n> <rows> <cols>
  local n=$1; CLIENTS+=("$R/client$n")
  setsid uv run --no-project python -I "$HERE/client.py" "$R/client$n.pid" "$R/client$n.out" "$R/client$n.fifo" "$2" "$3" -- env -i "${SENV[@]}" "$R/bin/herdr" >/dev/null 2>&1 </dev/null &
  wait_for 15 test -s "$R/client$n.pid" || { echo "client $n did not start" >&2; return 1; }
}
client_keys() { printf 'send %s\n' "$2" >"$R/client$1.fifo"; } # client_keys <n> <text with \r for Enter>
stop_client() { local p; p=$(cut -d' ' -f1 "$R/client$1.pid" 2>/dev/null); [ -n "$p" ] && tr '\0' '\n' <"/proc/$p/environ" 2>/dev/null | grep -q . && kill -TERM "$p" 2>/dev/null; wait_for 8 bash -c "! [ -d /proc/${p:-0} ]"; rm -f "$R/client$1.pid"; }
cleanup() { # only PIDs this script started
  local c n
  for n in 1 2; do [ -s "$R/client$n.pid" ] && stop_client $n; done 2>/dev/null
  for p in "${MYPIDS[@]}"; do alive "$p" && ! grep -q "HERDR_SOCKET_PATH=$SOCKD" <(tr '\0' '\n' <"/proc/$p/environ" 2>/dev/null) || { alive "$p" && kill -KILL "$p" 2>/dev/null; }; done
  find "$SOCKD" -mindepth 1 -delete 2>/dev/null; rmdir "$SOCKD" 2>/dev/null
}
trap cleanup EXIT

# ---------------------------------------------------------------- observations
nstarts() { grep -c 'event=start ' "$R/hnstate/hn-attach.log" 2>/dev/null || echo 0; }
nconn() { cat "$SIM/conn-n" 2>/dev/null || echo 0; }
sigign_vals() { sed -n 's/.*event=start .* sigign=\([0-9a-f]*\) .*/\1/p' "$R/hnstate/hn-attach.log" | tr '\n' ' '; }
sigign_ok() { local v n=0; for v in $(sigign_vals); do n=$((n + 1)); [ $(( 0x$v & 0x4001 )) -eq 0 ] || return 1; done; [ "$n" -ge 2 ]; }
resume_json() { jq -c '[.. | objects | select(has("agent_resume")) | .agent_resume]' "$R/config/herdr/session.json" 2>/dev/null; }
sess_ver() { jq -c '.version' "$R/config/herdr/session.json" 2>/dev/null; }
has_resume() { [ "$(resume_json)" != "[]" ] && [ -n "$(resume_json)" ]; }
cap() { # cap <pane> <tag>: visible + recent-unwrapped (wrap-aware inputs for lease_classify and greps)
  hx pane read "$1" --source recent-unwrapped --lines 300 >"$R/cap-$2-unwrapped.txt" 2>&1
  hx pane read "$1" --source visible --lines 60 >"$R/cap-$2-visible.txt" 2>&1
}
pane_has() { cap "$1" t; grep -qF -- "$2" "$R/cap-t-unwrapped.txt" "$R/cap-t-visible.txt"; }
mkws() { hx workspace create --cwd "$1" --label "$2" --no-focus | jq -r '.result.root_pane.pane_id'; }
run_attach() { hx pane run "$1" "hn-attach $S" >/dev/null; wait_for 20 bash -c "[ \"\$(cat $SIM/conn-n 2>/dev/null || echo 0)\" -ge ${2:-1} ]"; }
save() { # save <name>... evidence files for this scenario
  local d=$EV/$VER/$SCN; mkdir -p "$d"
  { echo "# session.json version: $(sess_ver)"; echo "# agent_resume entries: $(resume_json)"; ls "$R/config/herdr/session-backups" 2>/dev/null | sed 's/^/# session-backups: /'; } | san >"$d/session-excerpt.txt"
  san <"$R/hnstate/hn-attach.log" >"$d/hn-attach.log" 2>/dev/null
  awk '{print $1, $2, $3}' "$R/harness-calls" | san >"$d/harness-calls.txt"
  cat "$SIM/conn-pids" 2>/dev/null | san >"$d/stub-connects.txt"
  for f in "$R"/cap-*.txt; do [ -f "$f" ] && san <"$f" | tail -n 40 >"$d/$(basename "$f")"; done
  [ -f "$R/server.log" ] && tail -n 5 "$R/server.log" | san >"$d/server-tail.txt"
}
S=exp008d-p2

# ---------------------------------------------------------------- scenarios
sc_restart_clean() { # a,b,d: registration in session.json; clean stop; no typing before a client; typed once after
  newrun "$1" restart-clean; start_server || return
  local p; p=$(mkws "$R/work" w1); wait_for 5 pane_has "$p" '$' 
  hx pane run "$p" "echo PRIOR-CMD-RAN >>prior-ran" >/dev/null; wait_for 10 test -s "$R/work/prior-ran"
  run_attach "$p" 1 || { bad "initial attach"; return; }
  chk "workspace: every stub openshell call carries --workspace exp008d" '[ -s "$SIM/os-calls" ] && ! grep -v -- "--workspace exp008d" "$SIM/os-calls" | grep -q .'
  sleep 7
  chk "a: session.json holds agent_resume [hn-attach $S 1000]" 'resume_json | grep -q "\"argv\":\[\"hn-attach\",\"$S\",\"1000\"\]"'
  cap "$p" pre; save; cp "$R/config/herdr/session.json" "$R/session-pre.json"
  stop_clean; chk "b: clean stop" '! alive "$SPID"'
  chk "b: the stub connect and hn-attach ended with the server (SIGHUP, not released)" 'wait_for 10 bash -c "! pgrep -f \"$R/bin/openshell\" >/dev/null"; grep -q "event=signal sandbox=$S name=HUP released=no" "$R/hnstate/hn-attach.log"'
  local mark; mark=$(wc -l <"$R/harness-calls")
  start_server || return; local t0=$SECONDS; wait_for 10 bash -c "[ \"\$(grep -c 'event=start ' $R/hnstate/hn-attach.log)\" -ge 2 ]"
  local pre=$(nstarts); rec "restart-clean: with NO client attached, hn-attach typed by restore: $([ "$pre" = 2 ] && echo "YES after ~$((SECONDS - t0))s (headless server restore; contradicts proposal 1.2 'restore needs a client')" || echo no)"
  sleep 3; start_client 1 40 120 || return
  chk "b: hn-attach is typed by restore and reattaches (2nd connect)" 'wait_for 25 bash -c "[ \"\$(cat $SIM/conn-n)\" -ge 2 ]"'
  sleep 5
  chk "b: hn-attach started exactly once more (typed once)" '[ "$(nstarts)" = 2 ] && [ "$(nconn)" = 2 ]'
  chk "b: zero harness send-text/send-keys/run to the restored pane" '[ "$(tail -n +$((mark + 1)) "$R/harness-calls" | grep -c "pane \(send\|run\)")" = 0 ]'
  chk "b: restored pane id/tty/ppid logged" 'tail -n 1 <(grep "event=start" "$R/hnstate/hn-attach.log") | grep -q "pane=$p"'
  chk "sigign: every hn-attach start in real Herdr panes (initial and restored) has SIGHUP and SIGTERM NOT ignored" 'sigign_ok'
  rec "sigign values logged in real panes: $(sigign_vals)"
  chk "d: prior shell command NOT re-run (1 line in prior-ran)" '[ "$(wc -l <"$R/work/prior-ran")" = 1 ]'
  cap "$p" post; chk "restored pane shows banner of 2nd connect" 'grep -q "STUB-BANNER connect#2" "$R/cap-post-unwrapped.txt"'
  save; rec "restart-clean: session.json version $(sess_ver), session-backups: $(ls "$R/config/herdr/session-backups" 2>/dev/null | wc -l) entries"
  stop_client 1; stop_clean
}
sc_sigkill() { # c: SIGKILL aged > 5 s (expected survive) / young (recorded)
  local age=$2 tag=$3; newrun "$1" "$tag"; start_server || return
  local p; p=$(mkws "$R/work" w1); wait_for 5 pane_has "$p" '$'; run_attach "$p" 1 || { bad "attach"; return; }
  sleep "$age"; resume_json >"$R/resume-at-kill.txt"
  kill9; sleep 1; local mark; mark=$(wc -l <"$R/harness-calls")
  rec "$tag: SIGKILL ${age}s after registration; session.json at kill: $(cat "$R/resume-at-kill.txt")"
  start_server || return; sleep 3; start_client 1 40 120
  wait_for 20 bash -c "[ \"\$(cat $SIM/conn-n)\" -ge 2 ]"; local re=$?; sleep 4
  if [ "$age" -ge 6 ]; then
    chk "c: SIGKILL aged ${age}s: session.json had the resume" 'grep -q "hn-attach" "$R/resume-at-kill.txt"'
    chk "c: after SIGKILL + restart + client: hn-attach typed once and reattached" '[ "$(nstarts)" = 2 ] && [ "$(nconn)" = 2 ] && [ "$(tail -n +$((mark + 1)) "$R/harness-calls" | grep -c "pane \(send\|run\)")" = 0 ]'
    chk "c: the SIGKILLed hn-attach was HUPed with the pty, not released" 'grep -q "name=HUP released=no" "$R/hnstate/hn-attach.log"'
  else
    rec "$tag: after restart+client: reattach=$([ $re = 0 ] && echo yes || echo NO) starts=$(nstarts) connects=$(nconn) (recorded, not asserted; expected loss of an un-debounced registration)"
  fi
  cap "$p" post; save; stop_client 1; stop_clean
}
sc_detach_release() { # e: genuine detach -> release with higher seq -> nothing typed after restart. Plus seq ordering vs real Herdr.
  newrun "$1" detach-release; start_server || return
  local p; p=$(mkws "$R/work" w1); wait_for 5 pane_has "$p" '$'; run_attach "$p" 1 || { bad attach; return; }
  sleep 7; chk "e: registered and saved before detach" 'has_resume'
  hx pane send-text "$p" "disconnect" >/dev/null; hx pane send-keys "$p" Enter >/dev/null
  chk "e: detach classified, released (rc logged), hn-attach exit 0" 'wait_for 15 grep -q "event=done sandbox=$S rc=0" "$R/hnstate/hn-attach.log"; grep -q "event=release sandbox=$S seq=[0-9]* rc=0" "$R/hnstate/hn-attach.log"'
  sleep 7; chk "e: session.json no longer holds the resume" '! has_resume'
  cap "$p" post; save; stop_clean; start_server || return; start_client 1 40 120; sleep 10
  chk "e: after restart + client NOTHING is typed (1 start, 1 connect)" '[ "$(nstarts)" = 1 ] && [ "$(nconn)" = 1 ]'
  save; stop_client 1; stop_clean
}
sc_seq_real() { # --seq semantics against the real server: release w/o seq ignored; with higher seq honored
  newrun "$1" seq-real; start_server || return
  echo hang >"$SIM/connect-seq"; local p; p=$(mkws "$R/work" w1); wait_for 5 pane_has "$p" '$'; run_attach "$p" 1 || { bad attach; return; }
  hx pane release-agent "$p" --source herdrnetes-openshell --agent openshell >/dev/null 2>&1; rec "release w/o --seq rc=$?"
  sleep 7; chk "seq: release WITHOUT --seq is ignored (resume still saved)" 'has_resume'
  hx pane release-agent "$p" --source herdrnetes-openshell --agent openshell --seq 1 >/dev/null 2>&1
  sleep 7; chk "seq: release with a LOWER seq (1) is ignored" 'has_resume'
  hx pane release-agent "$p" --source herdrnetes-openshell --agent openshell --seq 99999999999999999 >/dev/null 2>&1
  sleep 7; chk "seq: release with a HIGHER seq is honored (resume dropped)" '! has_resume'
  save; stop_clean
}
sc_identity() { # f
  newrun "$1" identity; start_server || return
  local p; p=$(mkws "$R/work" w1); wait_for 5 pane_has "$p" '$'; run_attach "$p" 1 || { bad attach; return; }
  sleep 7; stop_clean; echo "2000 Ready null" >"$SIM/state-now"
  start_server || return; start_client 1 40 120; wait_for 25 bash -c "grep -q 'event=done sandbox=$S rc=11' $R/hnstate/hn-attach.log"
  chk "f: restored hn-attach refuses: exit 11, NEW MAIN PROCESS, no 2nd connect" 'grep -q "event=done sandbox=$S rc=11" "$R/hnstate/hn-attach.log" && [ "$(nconn)" = 1 ]'
  cap "$p" post; chk "f: warning visible in the pane" 'grep -q "NEW MAIN PROCESS" "$R/cap-post-unwrapped.txt"'
  sleep 7; rec "identity: session.json agent_resume after the refusal: $(resume_json)"
  chk "f: resume released (not retyped on a further restart)" '! has_resume'
  save; stop_client 1; stop_clean
}
sc_lease() { # g: wrap-aware read-only vs input-ready, first keystroke discarded
  newrun "$1" lease; start_server || return; echo "interactive readonly" >"$SIM/connect-seq"
  start_client 1 30 50 || return
  local p; p=$(mkws "$R/work" w1); sleep 1; hx pane run "$p" "hn-attach $S" >/dev/null
  local st i; for i in $(seq 1 20); do cap "$p" l; st=$(lease_classify "$R/cap-l-unwrapped.txt"); [ "$st" = read-only ] && break; sleep 0.5; done
  chk "g: right after attach the matcher says read-only (narrow pane, wrapped marker)" '[ "$st" = read-only ]'
  chk "g: the marker really is wrapped in the visible capture (not on one row)" '! grep -qF "attached read-only; retry input after the owner disconnects" "$R/cap-l-visible.txt"'
  chk "g: matcher on the visible (wrapped) capture alone also says read-only" '[ "$(lease_classify "$R/cap-l-visible.txt")" = read-only ]'
  : >"$R/keys.ledger"; lease_note_key "$R/keys.ledger" "$st" first-key-k
  hx pane send-text "$p" "k" >/dev/null; hx pane send-keys "$p" Enter >/dev/null
  for i in $(seq 1 20); do cap "$p" l; st=$(lease_classify "$R/cap-l-unwrapped.txt"); [ "$st" = input-ready ] && break; sleep 0.5; done
  chk "g: after one keystroke the matcher says input-ready" '[ "$st" = input-ready ]'
  chk "g: that first keystroke was discarded by the stub (recorded, never counted)" 'grep -q "STUB-DISCARDED:k" "$R/cap-l-unwrapped.txt" && grep -q "disposition=discarded-assumed" "$R/keys.ledger"'
  lease_note_key "$R/keys.ledger" "$st" second-key; hx pane send-text "$p" "second" >/dev/null; hx pane send-keys "$p" Enter >/dev/null
  chk "g: the next input is delivered (STUB-ECHO:second)" 'wait_for 10 pane_has "$p" STUB-ECHO:second'
  cp "$R/keys.ledger" "$EV/$VER-lease-keys.ledger" 2>/dev/null; save; stop_client 1; stop_clean
}
sc_two_clients() { # h
  newrun "$1" two-clients; start_server || return
  local p; p=$(mkws "$R/work" w1); wait_for 5 pane_has "$p" '$'; start_client 1 40 120; start_client 2 36 100; sleep 2
  run_attach "$p" 1 || { bad attach; return; }
  client_keys 1 'tokenAAA\r'; sleep 1; client_keys 2 'tokenBBB\r'; sleep 2
  chk "h: client 1 typed token reaches the (stub) agent" 'pane_has "$p" STUB-ECHO:tokenAAA'
  chk "h: client 2 typed token ALSO reaches it (shared lease; no per-human write lock)" 'pane_has "$p" STUB-ECHO:tokenBBB'
  save; stop_client 2; stop_client 1; stop_clean
}
sc_cross() { # i: session written by $1 loaded by $2
  local a=$1 b=$2; newrun "$a" "cross-$a-to-$b"; start_server || return
  local p; p=$(mkws "$R/work" w1); wait_for 5 pane_has "$p" '$'; run_attach "$p" 1 || { bad attach; return; }
  sleep 7; chk "cross: $a wrote agent_resume" 'has_resume'; local v1; v1=$(sess_ver); stop_clean
  ls "$R/config/herdr/session-backups" 2>/dev/null >"$R/backups-before.txt"; cp "$R/config/herdr/session.json" "$R/session-from-$a.json"
  fetch "$b" || return; ln -sf "$WORK/dl/herdr-$b" "$R/bin/herdr"; VER=$a-then-$b; SCN=cross
  start_server || { rec "cross $a->$b: server FAILED to start: $(tail -n 3 "$R/server.log" | tr '\n' ' ')"; return; }
  start_client 1 40 120; wait_for 25 bash -c "[ \"\$(cat $SIM/conn-n)\" -ge 2 ]"; local re=$?; sleep 5
  local nb; nb=$(ls "$R/config/herdr/session-backups" 2>/dev/null | wc -l)
  rec "cross $a->$b: session schema version written=$v1 after-load=$(sess_ver); resume typed+reattached=$([ $re = 0 ] && echo yes || echo NO); session-backups entries before=$(wc -l <"$R/backups-before.txt") after=$nb; server log tail: $(tail -n 2 "$R/server.log" | tr '\n' ' ' | san)"
  cap "$p" post; mkdir -p "$EV/$VER"; diff <(jq -S . "$R/session-from-$a.json") <(jq -S . "$R/config/herdr/session.json") | head -30 | san >"$EV/$VER/session-diff.txt"; save
  stop_client 1; stop_clean
}

# ---------------------------------------------------------------- main
for v in $VERSIONS; do fetch "$v" || exit 3; done
echo "herdr binaries: $(for v in $VERSIONS; do echo -n "$v=${SHA[$v]} "; done)" | tee "$EV/binaries.txt"
for v in $VERSIONS; do
  echo "== Herdr $v"
  for s in restart_clean "sigkill 8 sigkill-aged" "sigkill 1 sigkill-young" detach_release seq_real identity lease two_clients; do
    set -- $s; [ -z "$ONLY" ] || [ "$ONLY" = "$1" ] || [ "$ONLY" = "${3:-$1}" ] || continue
    echo "-- $1"; if [ "$1" = sigkill ]; then sc_sigkill "$v" "$2" "$3"; else "sc_$1" "$v"; fi
  done
done
if [ -z "$ONLY" ] || [ "$ONLY" = cross ]; then set -- $VERSIONS; if [ $# -ge 2 ]; then echo "-- cross"; sc_cross "$2" "$1"; sc_cross "$1" "$2"; fi; fi
if grep -rIl -e "/tmp/claude" -e "$HOME" -e "scratchpad" "$EV" >/dev/null 2>&1; then bad "evidence contains an absolute workstation path: $(grep -rIl -e '/tmp/claude' -e "$HOME" -e scratchpad "$EV" | head -3 | tr '\n' ' ')"; else ok "evidence free of absolute workstation paths"; fi
echo "PASS $PASS / FAIL $FAIL / SKIP $SKIP   evidence: ${EV#$STAGE/}"
[ "$FAIL" -eq 0 ] && [ "$PASS" -gt 0 ]
