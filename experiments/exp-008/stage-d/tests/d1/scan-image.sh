#!/usr/bin/env bash
# EXP-008 D1 T8 closeout: offline smoke test of the v2 secret scan in the pinned Herdr image, with its own /bin/sh (dash).
# Credential-free, synthetic data only. No Kubernetes, no pull, no build, no push. The container runs with --network=none,
# --cap-drop=all, no-new-privileges, as uid 1000 (the D1 Herdr container user), a read-only rootfs and tmpfs /tmp. The scan
# is run the way KXH runs it: `exec <ctr> sh -c "$script"` next to a long-running PID 1, so the scanner is a non-PID-1 child.
#   usage: scan-image.sh <lib.sh of the revision under test> [image]
set -uo pipefail
LIB=${1:?lib.sh}; IMG=${2:-localhost/exp008d-herdr:hB-r1}
WANT_ID=sha256:e7a844eff3cfc3dc012b7b4e0e63674de3bb44117642185327c098d8abe01791   # config digest of ghcr H_B @sha256:86a908aa…85a6
PIN=dcc77e4e35e8f8c875f18ca885d49f4e0ad9437f
REPO=$(cd "$(dirname "$LIB")" && git rev-parse --show-toplevel)
SC=$(mktemp -d); CTR=t8scan-$$; trap 'podman rm -f -t 0 "$CTR" >/dev/null 2>&1; rm -rf "$SC"' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
chk() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
has() { if grep -q -F -e "$2" <<<"$3"; then ok "$1"; else bad "$1: [$2] not in output"; fi; }
val() { awk -v k="$1" '$1 == k {print $2; exit}' <<<"$2"; }
KP=sk; KP="$KP-ant-"; S1=FAKEFAKEFAKE0000; S2=ZmFrZXNpZw; S3=dGVzdA
FK="${KP}api03-$S1"; FJ="ey""JhbGciOiJub25lIn0.ey""J$S3.$S2"
leak() { grep -q -F -e "$S1" -e "$S2" -e "$S3" <<<"$1"; }
SCAN=$(env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c ". '$LIB' >/dev/null 2>&1; printf '%s' \"\${HXS[scan]}\"")
verdict() { env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c ". '$LIB' >/dev/null 2>&1; secret_scan_verdict '$1'"; }
OLD=$(git -C "$REPO" show "$PIN:experiments/exp-008/stage-d/d1/lib.sh" | sed -n "s/^  \[scan\]='\(.*\)'\$/\1/p")
X() { podman exec "$@"; }                                   # X [opts] <ctr> cmd...: like kubectl exec
SCANRUN() { X --user 1000 "$CTR" sh -c "$SCAN"; }           # the exact KXH form

echo "== 0. image identity and shell"
id=$(podman image inspect "$IMG" --format '{{.Id}}'); id=sha256:${id#sha256:}; chk "local image id equals the published H_B config digest" "$WANT_ID" "$id"
podman run -d --name "$CTR" --network=none --cap-drop=all --security-opt no-new-privileges --user 1000:1000 --read-only --tmpfs /tmp:rw,mode=1777 \
  --entrypoint /bin/sh "$IMG" -c 'exec sleep 3600' >/dev/null || { echo "cannot start container"; exit 2; }
echo "info: $(X "$CTR" sh -c 'echo sh=$(readlink -f /bin/sh) uid=$(id -u); dpkg-query -W -f "\${Package}=\${Version} " dash grep coreutils findutils 2>/dev/null')"
chk "/bin/sh is dash" /usr/bin/dash "$(X "$CTR" readlink -f /bin/sh)"
echo "info: PID 1 = $(X "$CTR" sh -c 'tr "\0" " " </proc/1/cmdline')"

echo "== 1. pinned (dcc77e4) scan under dash: self-match reproduced"
o=$(X --user 1000 "$CTR" sh -c "$OLD"); chk "pinned scan, no secret anywhere: proc_hits 1" 1 "$(val proc_hits "$o")"

echo "== 2. v2 clean baseline"
o=$(SCANRUN); rc=$?; printf '%s\n' "$o" >"$SC/b.txt"; echo "$o" | sed 's/^/     | /'
chk "exec rc 0" 0 "$rc"; chk "proc_hits 0 (no self-match under dash)" 0 "$(val proc_hits "$o")"
chk "no unreadable field, scan_complete" "0 1" "$(val proc_unreadable "$o") $(val scan_complete "$o")"
chk "no scan_error" 0 "$(grep -c '^scan_error' <<<"$o")"
chk "verdict clean" clean "$(verdict "$SC/b.txt")"

echo "== 3. synthetic detection (key in environ, JWT in argv, JWT in a /tmp file)"
X -d --user 1000 "$CTR" env -i "X_TOKEN=$FK" sh -c 'unset X_TOKEN; sleep 600; :' decoy "--token=$FJ"
for _ in $(seq 50); do dp=$(X "$CTR" sh -c 'for d in /proc/[0-9]*; do tr "\0" " " <$d/cmdline 2>/dev/null | grep -q " decoy " && echo ${d#/proc/}; done' | head -n 1); [ -n "$dp" ] && break; sleep 0.1; done
X -i --user 1000 "$CTR" sh -c 'cat >/tmp/note.txt' <<<"note $FJ"
o=$(SCANRUN); printf '%s\n' "$o" >"$SC/d.txt"; echo "$o" | grep -E '^(proc_hit|proc_hits|proc_hit_fields|files_with)' | sed 's/^/     | /'
has "key prefix in environ of the decoy" "proc_hit pid=$dp comm=sh field=environ type=key_prefix" "$o"
has "JWT in cmdline of the decoy" "proc_hit pid=$dp comm=sh field=cmdline type=jwt" "$o"
chk "exactly one process, two fields" "1 2" "$(val proc_hits "$o") $(val proc_hit_fields "$o")"
chk "/tmp file counted" "1 ok" "$(awk '$1 == "files_with_key_or_jwt" && $2 == "/tmp" {print $3, $4}' <<<"$o")"
leak "$o" && bad "output leaked a synthetic value" || ok "no synthetic value in the output"
chk "verdict hit" hit "$(verdict "$SC/d.txt")"
X --user 1000 "$CTR" sh -c "kill $dp; rm -f /tmp/note.txt" >/dev/null 2>&1

echo "== 4. fail-closed"
X -d --user 0 "$CTR" env -i "Y=1" sleep 600     # another UID: its environ is not readable by uid 1000
sleep 0.3
o=$(SCANRUN); printf '%s\n' "$o" >"$SC/f1.txt"
has "other-UID process: environ reported unreadable" "field=environ" "$(grep '^proc_unreadable pid=' <<<"$o")"
chk "...verdict incomplete (never clean)" incomplete "$(verdict "$SC/f1.txt")"
X --user 0 "$CTR" sh -c 'pkill -u 0 -x sleep; :' >/dev/null 2>&1; sleep 0.3
X --user 0 "$CTR" sh -c 'echo x >/tmp/rootonly; chmod 600 /tmp/rootonly'
o=$(SCANRUN); printf '%s\n' "$o" >"$SC/f2.txt"
chk "unreadable file in /tmp: file-scan error" "0 error" "$(awk '$1 == "files_with_key_or_jwt" && $2 == "/tmp" {print $3, $4}' <<<"$o")"
chk "...verdict incomplete" incomplete "$(verdict "$SC/f2.txt")"
X -i --user 1000 "$CTR" sh -c 'cat >/tmp/k.txt' <<<"x $FK"
o=$(SCANRUN); printf '%s\n' "$o" >"$SC/f3.txt"
chk "key file next to the unreadable file: hit is not downgraded" hit "$(verdict "$SC/f3.txt")"
X --user 0 "$CTR" rm -f /tmp/rootonly /tmp/k.txt
o=$(X --user 1000 "$CTR" sh -c "$SCAN; exit 0" | head -n 8); printf '%s\n' "$o" >"$SC/f4.txt"
chk "truncated output: verdict incomplete" incomplete "$(verdict "$SC/f4.txt")"
o=$(X --user 1000 "$CTR" sh -c 'exit 7'); printf '%s' "$o" >"$SC/f5.txt"
chk "failed exec with empty output: verdict incomplete" incomplete "$(verdict "$SC/f5.txt")"
o=$(X --user 1000 --env PATH=/nonexistent "$CTR" /bin/sh -c "$SCAN" 2>&1); printf '%s\n' "$o" >"$SC/f6.txt"
chk "tools missing from PATH: verdict incomplete" incomplete "$(verdict "$SC/f6.txt")"
o=$(SCANRUN); printf '%s\n' "$o" >"$SC/e.txt"; chk "baseline clean again after cleanup" clean "$(verdict "$SC/e.txt")"

echo; echo "PASS $PASS / FAIL $FAIL"; [ "$FAIL" = 0 ]
