#!/usr/bin/env bash
# EXP-009 counter image: negative controls for validate.sh's identity and integrity checks (agent-generated; review item 5).
#
#   tests/mutation-controls.sh [--variant <ref>] [--base <ref>]
#     --variant  the locally built variant (default localhost/exp009-counter:local)
#     --base     the base by digest (default: ARG BASE_IMAGE of ../Containerfile)
#   OUT_DIR=<dir>   where the generated Containerfiles and validate.sh outputs are kept (default: a new mktemp -d)
#   KEEP_IMAGES=1   keep the scratch mutant images (default: removed at the end)
#
# podman only. Each mutant is built FROM the locally present variant with `podman build --pull=never --network=none`, so
# nothing is pulled and no build step has a network; the variant and the base must already be local. Every validate.sh
# container runs with --network=none --pull=never (validate.sh's own flags). Nothing is pushed, tagged for a registry or
# logged in; mutant tags are localhost/exp009-mut-<name>:local.
#
# Mutants and the FAIL ids each must produce (a mutant passes this control when validate.sh exits 1 and every listed id
# FAILs; the control mutant must exit 0 with no FAIL). Other ids may FAIL as well; the full list is recorded.
#   control      LABEL only (no layer)                                   -> exit 0, no FAIL (the scaffold itself is clean)
#   counter-byte one byte appended to a comment line of counter.sh      -> E3a E3c E8
#   counter-tick `read -r -t 1` -> `read -r -t 2` in counter.sh          -> E3a E3c E8 T4
#   extra-file   an unowned executable /usr/bin/exp009-extra             -> E8
#   user-root    USER 0                                                  -> E1a E1b E2b
#   entrypoint   ENTRYPOINT ["/usr/local/bin/counter.sh","/tmp/out"]     -> E2a E2b E6a
#   extra-pkg    a locally built package exp009-extra (dpkg-deb, dpkg -i; no network) -> E5g E8
# Prints one line per mutant and "PASS n / FAIL n"; exit 0 only when every mutant behaves as listed.
set -uo pipefail
export LC_ALL=C KUBECONFIG=/dev/null
T=$(cd "$(dirname "$0")" && pwd); D=$(cd "$T/.." && pwd)
V=$D/validate.sh
VARIANT=localhost/exp009-counter:local
BASE=$(sed -n 's/^ARG BASE_IMAGE=//p' "$D/Containerfile")
while [ "$#" -gt 0 ]; do
  case $1 in
  --variant) VARIANT=${2:?}; shift 2 ;;
  --base) BASE=${2:?}; shift 2 ;;
  *) sed -n '3,6p' "$0" | sed 's/^# *//' >&2; exit 2 ;;
  esac
done
command -v podman >/dev/null 2>&1 || { echo "mutation-controls.sh: podman not found" >&2; exit 2; }
for r in "$VARIANT" "$BASE"; do
  podman image exists "$r" || { echo "mutation-controls.sh: $r is not in the local store (this script never pulls)" >&2; exit 2; }
done
OUT=${OUT_DIR:-$(mktemp -d)}; mkdir -p "$OUT"
echo "mutation-controls.sh: variant $VARIANT; base $BASE; outputs in $OUT; $(podman --version)"

declare -A BODY EXPECT
NAMES='control counter-byte counter-tick extra-file user-root entrypoint extra-pkg'
BODY[control]='LABEL io.herdrnetes.exp009.mutation=control'
BODY[counter-byte]='USER 0
RUN sed -i "2s/\$/ /" /usr/local/bin/counter.sh
USER 1000:1000'
BODY[counter-tick]='USER 0
RUN sed -i "s/read -r -t 1 chunk/read -r -t 2 chunk/" /usr/local/bin/counter.sh && grep -q "read -r -t 2 chunk" /usr/local/bin/counter.sh
USER 1000:1000'
BODY[extra-file]='USER 0
RUN printf "#!/bin/sh\nexit 0\n" >/usr/bin/exp009-extra && chmod 0755 /usr/bin/exp009-extra
USER 1000:1000'
BODY[user-root]='USER 0'
BODY[entrypoint]='ENTRYPOINT ["/usr/local/bin/counter.sh","/tmp/out"]'
# shellcheck disable=SC2016 # Containerfile text; expanded by the build container's sh
BODY[extra-pkg]='USER 0
RUN set -eu; d=/tmp/exp009-extra; mkdir -p "$d/DEBIAN" "$d/usr/share/doc/exp009-extra"; \
    printf "Package: exp009-extra\nVersion: 1.0\nArchitecture: all\nMaintainer: mutation control <none@invalid>\nDescription: EXP-009 mutation control\n" >"$d/DEBIAN/control"; \
    echo x >"$d/usr/share/doc/exp009-extra/README"; dpkg-deb --build "$d" /tmp/exp009-extra.deb; dpkg -i /tmp/exp009-extra.deb; rm -rf "$d" /tmp/exp009-extra.deb
USER 1000:1000'
EXPECT[control]=''
EXPECT[counter-byte]='E3a E3c E8'
EXPECT[counter-tick]='E3a E3c E8 T4'
EXPECT[extra-file]='E8'
EXPECT[user-root]='E1a E1b E2b'
EXPECT[entrypoint]='E2a E2b E6a'
EXPECT[extra-pkg]='E5g E8'

PASS=0 FAIL=0 BUILT=()
cleanup() { [ "${KEEP_IMAGES:-0}" = 1 ] || for i in "${BUILT[@]}"; do podman rmi -f "$i" >/dev/null 2>&1; done; }
trap cleanup EXIT
for n in $NAMES; do
  ctx=$OUT/$n; mkdir -p "$ctx"; tag=localhost/exp009-mut-$n:local
  printf 'FROM %s\n%s\n' "$VARIANT" "${BODY[$n]}" >"$ctx/Containerfile"
  if ! podman build --pull=never --network=none -f "$ctx/Containerfile" -t "$tag" "$ctx" >"$ctx/build.log" 2>&1; then
    FAIL=$((FAIL + 1)); echo "FAIL $n: build failed (see $ctx/build.log)"; continue
  fi
  BUILT+=("$tag")
  bash "$V" --engine podman --base "$BASE" "$tag" >"$ctx/validate.txt" 2>&1; rc=$?
  fails=$(sed -n 's/^FAIL \([A-Z][0-9a-z]*\) .*/\1/p' "$ctx/validate.txt" | sort -u | tr '\n' ' ' | sed 's/ $//')
  miss=
  for id in ${EXPECT[$n]}; do grep -q -w -e "$id" <<<"$fails" || miss="$miss $id"; done
  if [ -z "${EXPECT[$n]}" ]; then ok=$([ "$rc" = 0 ] && [ -z "$fails" ] && echo y); else ok=$([ "$rc" = 1 ] && [ -z "$miss" ] && echo y); fi
  if [ "$ok" = y ]; then PASS=$((PASS + 1)); r=PASS; else FAIL=$((FAIL + 1)); r=FAIL; fi
  echo "$r $n: validate.sh rc=$rc; expected FAIL ids [${EXPECT[$n]:-none}]; observed FAIL ids [${fails:-none}]${miss:+; missing$miss}; $(tail -n 1 "$ctx/validate.txt")"
done
echo
echo "PASS $PASS / FAIL $FAIL"
[ "$FAIL" = 0 ]
