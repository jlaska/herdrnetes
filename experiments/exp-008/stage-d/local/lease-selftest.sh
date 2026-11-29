#!/usr/bin/env bash
# Self-test of lease.sh against synthetic captures wrapped at 27/40/57/80 columns. usage: lease-selftest.sh  (prints PASS/FAIL)
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/lease.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/lease-st.XXXXXX"); trap 'rm -rf "$T"' EXIT
p=0 f=0
RO='attached read-only; retry input after the owner disconnects'; OK='openshell: input enabled'
wrap() { printf '%s\n' "$1" | fold -w "$2" | sed 's/[ \t]*$//'; } # soft-wrap at col, right-trim like a capture
expect() { # <name> <want> files...
  n=$1 w=$2; shift 2; g=$(lease_classify "$@")
  if [ "$g" = "$w" ]; then p=$((p + 1)); else f=$((f + 1)); echo "FAIL $n: got $g want $w"; fi
}
for W in 27 40 57 80; do
  { echo '$ hn-attach exp008d-x'; wrap "$RO" $W; } >"$T/ro-$W"; expect "read-only wrapped@$W" read-only "$T/ro-$W"
  { echo '$ hn-attach exp008d-x'; wrap "$RO" $W; wrap "$OK" $W; echo 'STUB-ECHO:hi'; } >"$T/ok-$W"; expect "ro then enabled wrapped@$W" input-ready "$T/ok-$W"
  { wrap "$OK" $W; wrap "$RO" $W; } >"$T/re-$W"; expect "enabled then read-only again@$W" read-only "$T/re-$W"
  { wrap "$RO" $W | head -n 1; } >"$T/part-$W"; [ "$W" -lt 58 ] && expect "truncated read-only line@$W" uncertain "$T/part-$W"
done
printf '$ hn-attach x\nSTUB-BANNER connect#1\n' >"$T/none"; expect "no marker -> input-ready" input-ready "$T/none"
: >"$T/empty"; expect "empty -> uncertain" uncertain "$T/empty"; expect "missing file -> uncertain" uncertain "$T/nonexistent"
printf 'say: attached read-only; retry input\n' >"$T/p2"; expect "agent text quoting a partial marker mid-capture" uncertain "$T/p2"
wrap "$RO" 30 >"$T/a"; wrap "$OK" 30 >"$T/b"; expect "two captures concatenated oldest-first" input-ready "$T/a" "$T/b"; expect "reverse order" read-only "$T/b" "$T/a"
echo "lease-selftest: PASS $p / FAIL $f"; [ "$f" -eq 0 ]
