#!/usr/bin/env bash
# EXP-008 Stage D1 T8 closeout: secret-scan regression (offline only). No cluster, no credential, no model, and no real
# process environment is read: every real-/proc case runs in a fresh unprivileged user+PID+mount namespace (unshare) under
# `env -i`, with a tmpfs over /tmp, so /proc and /tmp hold only this test's own processes and files. The synthetic
# secret-shaped values are assembled at run time from fragments (this file contains neither pattern literally) and are
# never printed: the output is checked for their sentinel substrings.
#   Part A reproduces the RUN 1203-0956 defect with the pinned scan script (git object $PIN, extracted verbatim).
#   Part B proves the version-2 scan in lib.sh: no self-match, genuine matches found, field and type kept apart,
#   metadata only, unreadable input reported, and secret_scan_verdict never calling an incomplete scan clean.
# Prints PASS n / FAIL n / SKIP n; exit 0 only when FAIL is 0.
set -uo pipefail
T=$(cd "$(dirname "$0")" && pwd); D=$(cd "$T/../.." && pwd)
PIN=dcc77e4e35e8f8c875f18ca885d49f4e0ad9437f
SC=$(mktemp -d); if [ "${KEEP_SC:-0}" = 1 ]; then echo "KEEP_SC: $SC"; else trap 'chmod -R u+rwx "$SC" 2>/dev/null; rm -rf "$SC"' EXIT; fi
PASS=0 FAIL=0 SKIP=0
ok() { PASS=$((PASS + 1)); echo "ok   $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
skip() { SKIP=$((SKIP + 1)); echo "SKIP $*"; }
chk() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if grep -q -F -e "$2" <<<"$3"; then ok "$1"; else bad "$1: [$2] not in output"; fi; }
hasnt() { if grep -q -F -e "$2" <<<"$3"; then bad "$1: [$2] unexpectedly present"; else ok "$1"; fi; }
val() { awk -v k="$1" '$1 == k {print $2; exit}' <<<"$2"; }   # val <key> <output>: the count on line "<key> <n>"

# ---- patterns and synthetic values, assembled at run time (never literal in this file)
KP=sk; KP="$KP-ant-"; CC='[A-Za-z0-9_-]'; JP="ey""J$CC+[.]$CC+[.]$CC+"
S1=FAKEFAKEFAKE0000; S2=ZmFrZXNpZw; S3=dGVzdA                 # sentinels: must never appear in any scan output
FK="${KP}api03-$S1"                                            # key-prefix shaped, synthetic
FJ="ey""JhbGciOiJub25lIn0.ey""J$S3.$S2"                       # JWT shaped ({"alg":"none"}.{"sub"…}.sig), synthetic
printf '%s' "$FK" >"$SC/fk"; printf '%s' "$FJ" >"$SC/fj"
leak() { grep -q -F -e "$S1" -e "$S2" -e "$S3" <<<"$1"; }
printf '%s\n' "$KP" >"$SC/kp.pat"; printf '%s\n' "$JP" >"$SC/jp.pat"   # the test process itself is never scanned
haskey() { grep -qF -f "$SC/kp.pat" <<<"$1"; }
hasjwt() { grep -qE -f "$SC/jp.pat" <<<"$1"; }

# ---- scripts: v2 from lib.sh as sourced; the pinned script and verdict from git (verbatim)
NEWLIVE=$(env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c ". '$D/d1/lib.sh' >/dev/null 2>&1; printf '%s' \"\${HXS[scan]}\"")
render() { env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c ". '$D/d1/lib.sh' >/dev/null 2>&1; scan_render '$1' '$2'"; }
verdict() { env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c ". '$D/d1/lib.sh' >/dev/null 2>&1; secret_scan_verdict '$1' ${2:+'$2'}"; }
OLDLIB=$(git -C "$D" show "$PIN:experiments/exp-008/stage-d/d1/lib.sh" 2>/dev/null) || OLDLIB=
OLD=$(sed -n "s/^  \[scan\]='\(.*\)'\$/\1/p" <<<"$OLDLIB")
OLDOK=$(grep '^secret_scan_ok()' <<<"$OLDLIB")

# ---- namespace runner: NSRUN <script-file> <mode> -> scan output. mode: none | decoy (one process: key in environ, JWT in argv)
cat >"$SC/w.sh" <<'EOF'
s=$(cat "$1"); fk=$(cat "$3/fk"); fj=$(cat "$3/fj")
mount -t tmpfs tmpfs /tmp || { echo "w: tmpfs mount failed"; exit 9; }
if [ "$2" = decoy ]; then
  # one process: the key-shaped value in its initial environ, the JWT-shaped value in its argv; its sleep child inherits neither
  env -i "X_TOKEN=$fk" sh -c 'unset X_TOKEN; sleep 30; :' decoy "--token=$fj" & dp=$!
  i=0; until tr '\0' ' ' <"/proc/$dp/cmdline" 2>/dev/null | grep -q ' decoy ' || [ $i -ge 200 ]; do i=$((i + 1)); sleep 0.01; done
  echo "decoy_pid $dp"
fi
unset fk fj
sh -c "$s"; echo "scan_rc $?"
[ "$2" = decoy ] && kill "$dp" 2>/dev/null
exit 0
EOF
NSOK=0; if env -i HOME="$HOME" PATH=/usr/bin:/bin unshare --user --map-root-user --pid --fork --mount-proc sh -c 'mount -t tmpfs tmpfs /tmp && test -d /proc/1' 2>/dev/null; then NSOK=1; fi
NSRUN() { env -i HOME="$HOME" PATH=/usr/bin:/bin unshare --user --map-root-user --pid --fork --mount-proc sh "$SC/w.sh" "$1" "$2" "$SC" 2>&1; }

echo "== A. root cause: the pinned RUN 1203-0956 scan ($PIN)"
if [ -z "$OLD" ]; then skip "pinned scan script not available (git object $PIN missing)"
else
  haskey "$OLD" && ok "A0 the pinned scan script contains the literal key prefix in its own text" || bad "A0 key prefix not literal in the pinned script"
  hasjwt "$OLD" && bad "A0b the pinned script text matches the JWT pattern" || ok "A0b the pinned script text does NOT match the JWT pattern (eyJ is followed by '[')"
  if [ "$NSOK" = 1 ]; then
    printf '%s' "$OLD" >"$SC/old.sh"
    o=$(NSRUN "$SC/old.sh" none); chk "A1 empty namespace, no secret anywhere: pinned scan reports proc_hits 1 (self-match)" 1 "$(val proc_hits "$o")"
    chk "A1b ...its file scans are all 0 (the hit is /proc only)" "0 0 0" "$(awk '$1 == "files_with_key_or_jwt" {printf "%s%s", s, $3; s = " "}' <<<"$o")"
    printf '%s' "${OLD//"$KP|"/}" >"$SC/old-jwt.sh"
    printf '%s' "${OLD//'|eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+'/}" >"$SC/old-key.sh"
    haskey "$(cat "$SC/old-jwt.sh")" && bad "A2 JWT-only variant still has the key prefix" || :
    o=$(NSRUN "$SC/old-jwt.sh" none); chk "A2 same scan with the key-prefix alternative removed (JWT only): proc_hits 0" 0 "$(val proc_hits "$o")"
    o=$(NSRUN "$SC/old-key.sh" none); chk "A3 same scan with the JWT alternative removed (key prefix only): proc_hits 1" 1 "$(val proc_hits "$o")"
    o=$(NSRUN "$SC/old.sh" decoy); chk "A4 one synthetic process with a JWT-shaped argv AND a key-shaped environ: proc_hits 3 (1 self + 2 FILES of 1 process)" 3 "$(val proc_hits "$o")"
    leak "$o" && bad "A4b pinned scan output leaked a value" || ok "A4b pinned scan output carries no value (counts only)"
  else skip "A1-A4 need an unprivileged user+PID namespace (unshare); not available here"; fi
  # A5: an unreadable environ is silently counted as no hit (the pinned loop discards the read error): fixture by path substitution
  if [ "$(id -u)" != 0 ]; then
    F=$SC/oldfx; mkdir -p "$F/200"; printf 'sleep\0' >"$F/200/cmdline"; printf 'X=%s\0' "$FK" >"$F/200/environ"; chmod 000 "$F/200/environ"
    o=$(env -i HOME="$HOME" PATH=/usr/bin:/bin sh -c "${OLD//\/proc\//$F/}" 2>&1); chk "A5 pinned scan: an unreadable environ holding a key-shaped value reports proc_hits 0 (silent clean)" 0 "$(val proc_hits "$o")"
  else skip "A5 needs a non-root user (root reads mode-000 files)"; fi
  : >"$SC/empty.txt"
  r=$(env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c "$OLDOK; secret_scan_ok '$SC/empty.txt' && echo CLEAN || echo HIT"); chk "A6 pinned secret_scan_ok: EMPTY output (failed exec) is CLEAN" CLEAN "$r"
fi

echo "== B1. v2 scan: static invariants"
[ -n "$NEWLIVE" ] && ok "B1 lib.sh renders HXS[scan]" || bad "B1 HXS[scan] empty"
haskey "$NEWLIVE" && bad "B1a v2 script text contains the key prefix" || ok "B1a v2 script text does not match the key-prefix pattern"
hasjwt "$NEWLIVE" && bad "B1b v2 script text matches the JWT pattern" || ok "B1b v2 script text does not match the JWT pattern"
for f in "$D/d1/lib.sh" "$D/d1/staged1.sh" "$T/stubs/kubectl" "$T/golden/dry-all-transcript.txt" "$0"; do
  c=$(cat "$f"); { haskey "$c" || hasjwt "$c"; } && bad "B1c $(basename -- "$f") contains a key- or JWT-shaped literal" || ok "B1c $(basename -- "$f") contains no key- or JWT-shaped literal"; done
has "B1d v2 scans /proc before the file scan" "proc_pids" "${NEWLIVE%%files_with_key_or_jwt*}"
chk "B1e v2 live render targets /proc and the three D-T8 directories" "P=/proc;|for q in /home/herdr /run/herdr /tmp;" "$(grep -o -E '^P=/proc;' <<<"$NEWLIVE")|$(grep -o -E 'for q in [^;]*;' <<<"$NEWLIVE")"
hasnt "B1f v2 never exports a variable (nothing reaches a child environ)" "export" "$NEWLIVE"

echo "== B2. v2 scan in an isolated PID namespace (real /proc)"
if [ "$NSOK" = 1 ]; then
  printf '%s' "$NEWLIVE" >"$SC/new.sh"
  o=$(NSRUN "$SC/new.sh" none); printf '%s\n' "$o" | grep -v '^scan_rc' >"$SC/n0.txt"
  chk "B2a no secret anywhere: proc_hits 0 (no self-match, no helper match)" 0 "$(val proc_hits "$o")"
  chk "B2b ...no proc_hit lines" 0 "$(grep -c '^proc_hit ' <<<"$o")"
  pp=$(val proc_pids "$o"); [ "${pp:-0}" -ge 2 ] && ok "B2c ...examined the wrapper and the scanning shell itself ($pp PIDs)" || bad "B2c proc_pids=$pp"
  chk "B2d ...nothing unreadable, nothing gone" "0 0" "$(val proc_unreadable "$o") $(val proc_gone "$o")"
  chk "B2e ...verdict clean" clean "$(verdict "$SC/n0.txt")"
  o=$(NSRUN "$SC/new.sh" decoy); printf '%s\n' "$o" | grep -v -E '^(scan_rc|decoy_pid)' >"$SC/n1.txt"; dp=$(val decoy_pid "$o")
  chk "B2f one synthetic process: proc_hits 1 (a process count)" 1 "$(val proc_hits "$o")"
  chk "B2g ...proc_hit_fields 2" 2 "$(val proc_hit_fields "$o")"
  has "B2h ...key prefix found in environ, attributed to the decoy PID" "proc_hit pid=$dp comm=sh field=environ type=key_prefix" "$o"
  has "B2i ...JWT found in cmdline, attributed to the decoy PID" "proc_hit pid=$dp comm=sh field=cmdline type=jwt" "$o"
  hasnt "B2j ...no cross-typed line (JWT in environ)" "field=environ type=jwt" "$o"
  hasnt "B2k ...no cross-typed line (key in cmdline)" "field=cmdline type=key_prefix" "$o"
  chk "B2l ...no hit on any other PID" 0 "$(grep '^proc_hit ' <<<"$o" | grep -v -c "pid=$dp ")"
  leak "$o" && bad "B2m v2 output leaked a value" || ok "B2m v2 output carries no value (sentinels absent)"
  chk "B2n ...verdict hit (the existing security STOP)" hit "$(verdict "$SC/n1.txt")"
else skip "B2 needs an unprivileged user+PID namespace (unshare); not available here"; fi

echo "== B3. v2 scan against a synthetic /proc and directory fixture"
X=$SC/fx; P=$X/proc; mkdir -p "$P/100" "$P/101" "$P/102" "$P/12ab" "$P/self" "$X/h/sub" "$X/t"
printf 'bash\n' >"$P/100/comm"; printf 'ssh\0-o\0ProxyCommand=x --token %s\0' "$FJ" >"$P/100/cmdline"; printf 'HOME=/h\0A_KEY=%s\0' "$FK" >"$P/100/environ"
printf '%s\n' "${KP}xx" >"$P/101/comm"; printf 'evil\0' >"$P/101/cmdline"; printf 'T=%s\0' "$FJ" >"$P/101/environ"
printf 'w\x1b[31m.x/y\n' >"$P/102/comm"; printf 'w\0%s\0' "$FK" >"$P/102/cmdline"; printf 'PATH=/bin\0' >"$P/102/environ"
for z in 12ab self; do printf 'X=%s\0' "$FK" >"$P/$z/environ"; printf 'x\0' >"$P/$z/cmdline"; done
printf 'note %s\n' "$FJ" >"$X/h/sub/a.txt"; printf 'clean\n' >"$X/h/b.txt"; printf '{}' >"$X/t/oidc_token.json"
DIRS="$X/h $X/absent $X/t"
render "$P" "$DIRS" >"$SC/fx.sh"; o=$(env -i HOME="$HOME" PATH=/usr/bin:/bin sh "$SC/fx.sh" 2>&1); printf '%s\n' "$o" >"$SC/fx.txt"
chk "B3a fixture: proc_pids counts numeric PID dirs only (12ab, self skipped)" 3 "$(val proc_pids "$o")"
has "B3b key prefix in environ" "proc_hit pid=100 comm=bash field=environ type=key_prefix" "$o"
has "B3c JWT in cmdline" "proc_hit pid=100 comm=bash field=cmdline type=jwt" "$o"
chk "B3d proc_hits counts processes (3), proc_hit_fields counts fields (4)" "3 4" "$(val proc_hits "$o") $(val proc_hit_fields "$o")"
has "B3e a secret-shaped comm is redacted" "proc_hit pid=101 comm=redacted field=environ type=jwt" "$o"
chk "B3f files: one JWT-shaped file in the first dir, absent dir reported, no error" "1 ok|0 absent|0 ok" "$(awk '$1 == "files_with_key_or_jwt" {printf "%s%s %s", s, $3, $4; s = "|"}' <<<"$o")"
chk "B3g oidc_token.json counted" "1 ok" "$(awk '$1 == "oidc_token_json" {print $2, $3}' <<<"$o")"
leak "$o" && bad "B3h fixture output leaked a value" || ok "B3h fixture output carries no value"
hasnt "B3i no file name is printed" "a.txt" "$o"
chk "B3j verdict hit" hit "$(verdict "$SC/fx.txt" "$DIRS")"
# comm sanitization: escape bytes, '/' and newline are stripped (render 102 directly)
has "B3k comm keeps only [A-Za-z0-9._-] (escape, '[', '/' stripped)" "proc_hit pid=102 comm=w31m.xy field=cmdline type=key_prefix" "$o"
if [ "$(id -u)" != 0 ]; then
  Y=$SC/fy; mkdir -p "$Y/proc/300" "$Y/h"; printf 'x\n' >"$Y/proc/300/comm"; printf 'x\0' >"$Y/proc/300/cmdline"; printf 'X=%s\0' "$FK" >"$Y/proc/300/environ"; chmod 000 "$Y/proc/300/environ"
  render "$Y/proc" "$Y/h" >"$SC/fy.sh"; o=$(env -i HOME="$HOME" PATH=/usr/bin:/bin sh "$SC/fy.sh" 2>&1); printf '%s\n' "$o" >"$SC/fy.txt"
  has "B3l an unreadable environ is reported explicitly" "proc_unreadable pid=300 comm=x field=environ" "$o"
  chk "B3m ...and the verdict is incomplete, not clean" incomplete "$(verdict "$SC/fy.txt" "$Y/h")"
  leak "$o" && bad "B3n leaked" || ok "B3n unreadable case carries no value"
  chmod 700 "$Y/h"; printf 'x\n' >"$Y/h/f"; chmod 000 "$Y/h/f"; chmod 644 "$Y/proc/300/environ"; printf 'x\0' >"$Y/proc/300/environ"
  o=$(env -i HOME="$HOME" PATH=/usr/bin:/bin sh "$SC/fy.sh" 2>&1); printf '%s\n' "$o" >"$SC/fy2.txt"
  chk "B3o an unreadable file in a scanned directory is a file-scan error" "files_with_key_or_jwt $Y/h 0 error" "$(grep '^files_with_key_or_jwt' <<<"$o")"
  chk "B3p ...verdict incomplete" incomplete "$(verdict "$SC/fy2.txt" "$Y/h")"
else skip "B3l-B3p need a non-root user"; fi
Z=$SC/fz; mkdir -p "$Z/proc" "$Z/h"; render "$Z/proc" "$Z/h" >"$SC/fz.sh"; o=$(env -i HOME="$HOME" PATH=/usr/bin:/bin sh "$SC/fz.sh" 2>&1); printf '%s\n' "$o" >"$SC/fz.txt"
chk "B3q no PID visible: proc_pids 0 and verdict incomplete" "0 incomplete" "$(val proc_pids "$o") $(verdict "$SC/fz.txt" "$Z/h")"

echo "== B4. secret_scan_verdict (synthetic outputs)"
CL='scan_version 2\nproc_root /proc\nself_pid 7\nproc_pids 5\nproc_hits 0\nproc_hit_fields 0\nproc_unreadable 0\nproc_gone 0\nfiles_with_key_or_jwt /home/herdr 0 ok\nfiles_with_key_or_jwt /run/herdr 0 absent\nfiles_with_key_or_jwt /tmp 0 ok\noidc_token_json 0 ok\nscan_complete 1\n'
V() { printf "$1" >"$SC/v.txt"; verdict "$SC/v.txt"; }   # V <printf-format>
chk "B4a complete clean v2 scan -> clean" clean "$(V "$CL")"
chk "B4b empty output (failed exec) -> incomplete" incomplete "$(V '')"
chk "B4c pinned (v1) all-zero format -> incomplete" incomplete "$(V 'files_with_key_or_jwt /home/herdr 0\nfiles_with_key_or_jwt /run/herdr 0\nfiles_with_key_or_jwt /tmp 0\noidc_token_json 0\nproc_hits 0\n')"
chk "B4d truncated (no scan_complete) -> incomplete" incomplete "$(V "${CL%scan_complete 1\\n}")"
chk "B4e proc hit -> hit" hit "$(V "${CL/proc_hits 0\\nproc_hit_fields 0/proc_hit pid=9 comm=ssh field=cmdline type=jwt\\nproc_hits 1\\nproc_hit_fields 1}")"
chk "B4f a proc_hit line with proc_hits 0 -> hit (never hidden by the count)" hit "$(V "${CL/proc_root/proc_hit pid=9 comm=ssh field=cmdline type=jwt\\nproc_root}")"
chk "B4g file count -> hit" hit "$(V "${CL/\/home\/herdr 0 ok//home/herdr 2 ok}")"
chk "B4h oidc_token.json -> hit" hit "$(V "${CL/oidc_token_json 0 ok/oidc_token_json 1 ok}")"
chk "B4i file-scan error -> incomplete" incomplete "$(V "${CL/\/tmp 0 ok//tmp 0 error}")"
chk "B4j a directory missing from the output -> incomplete" incomplete "$(V "${CL/files_with_key_or_jwt \/tmp 0 ok\\n/}")"
chk "B4k find error -> incomplete" incomplete "$(V "${CL/oidc_token_json 0 ok/oidc_token_json 0 error}")"
chk "B4l unreadable field -> incomplete" incomplete "$(V "${CL/proc_unreadable 0/proc_unreadable pid=3 comm=x field=environ\\nproc_unreadable 1}")"
chk "B4m missing tool -> incomplete" incomplete "$(V "${CL/self_pid 7/self_pid 7\\nscan_error missing-grep}")"
chk "B4n proc_pids 0 -> incomplete" incomplete "$(V "${CL/proc_pids 5/proc_pids 0}")"
chk "B4o hit lines disagree with proc_hit_fields -> hit (still) " hit "$(V "${CL/proc_hits 0\\nproc_hit_fields 0/proc_hit pid=9 comm=s field=cmdline type=jwt\\nproc_hits 1\\nproc_hit_fields 3}")"
chk "B4p hit plus unreadable -> hit (a match outranks incomplete)" hit "$(V "${CL/proc_unreadable 0/proc_hit pid=9 comm=s field=environ type=key_prefix\\nproc_unreadable 1}")"
chk "B4q proc_gone alone stays clean (reported, not a defect)" clean "$(V "${CL/proc_gone 0/proc_gone pid=4 field=cmdline\\nproc_gone 1}")"
chk "B4s a file hit with a grep error in the same directory -> hit (not downgraded)" hit "$(V "${CL/\/tmp 0 ok//tmp 1 error}")"
chk "B4t non-integer proc_hits -> incomplete" incomplete "$(V "${CL/proc_hits 0/proc_hits abc}")"
chk "B4u duplicated count line -> incomplete" incomplete "$(V "${CL/proc_hits 0/proc_hits 2\\nproc_hits 0}")"
chk "B4v per-process proc_unreadable line with count 0 -> incomplete" incomplete "$(V "${CL/proc_unreadable 0/proc_unreadable pid=3 comm=x field=environ\\nproc_unreadable 0}")"
chk "B4w scan_version 2.0 -> incomplete" incomplete "$(V "${CL/scan_version 2/scan_version 2.0}")"
chk "B4x duplicated directory line -> incomplete" incomplete "$(V "${CL/oidc_token_json/files_with_key_or_jwt /tmp 0 ok\\noidc_token_json}")"
r=$(env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c ". '$D/d1/lib.sh' >/dev/null 2>&1; scan_render '/proc' '/tmp /a*b' >/dev/null 2>&1 && echo rendered || echo refused"); chk "B4y scan_render refuses a glob in a directory" refused "$r"
r=$(env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c ". '$D/d1/lib.sh' >/dev/null 2>&1; scan_render '/proc&x' '/tmp' >/dev/null 2>&1 && echo rendered || echo refused"); chk "B4z scan_render refuses '&' in the proc root" refused "$r"
if [ "$(id -u)" != 0 ]; then
  W=$SC/fw; mkdir -p "$W/proc/400" "$W/d"; printf 'x\n' >"$W/proc/400/comm"; printf 'x\0' >"$W/proc/400/cmdline"; printf 'x\0' >"$W/proc/400/environ"
  printf 'note %s\n' "$FK" >"$W/d/k.txt"; printf 'x\n' >"$W/d/locked"; chmod 000 "$W/d/locked"
  render "$W/proc" "$W/d" >"$SC/fw.sh"; o=$(env -i HOME="$HOME" PATH=/usr/bin:/bin sh "$SC/fw.sh" 2>&1); printf '%s\n' "$o" >"$SC/fw.txt"
  chk "B5a real scan: key file next to an unreadable file -> '1 error' line" "files_with_key_or_jwt $W/d 1 error" "$(grep '^files_with_key_or_jwt' <<<"$o")"
  chk "B5b ...and the verdict is hit (security STOP), not incomplete" hit "$(verdict "$SC/fw.txt" "$W/d")"
else skip "B5 needs a non-root user"; fi
chk "B4r exit codes: clean 0, hit 1, incomplete 2" "0 1 2" "$(printf "$CL" >"$SC/v0.txt"; verdict "$SC/v0.txt" >/dev/null; a=$?; printf "${CL/oidc_token_json 0 ok/oidc_token_json 1 ok}" >"$SC/v1.txt"; verdict "$SC/v1.txt" >/dev/null; b=$?; : >"$SC/v2.txt"; verdict "$SC/v2.txt" >/dev/null; echo "$a $b $?")"

echo
echo "PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" = 0 ]
