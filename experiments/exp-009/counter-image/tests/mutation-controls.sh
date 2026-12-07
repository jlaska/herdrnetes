#!/usr/bin/env bash
# shellcheck disable=SC2016 # the mutant bodies are Containerfile text, expanded by the build container's sh
# EXP-009 counter image: negative controls for validate.sh's identity and integrity checks (agent-generated; PR #81 review).
#
#   tests/mutation-controls.sh [--variant <ref>] [--base <ref>]
#     --variant  the locally built variant (default localhost/exp009-counter:local)
#     --base     the base by digest (default: ARG BASE_IMAGE of ../Containerfile)
#   OUT_DIR=<dir>   where the generated Containerfiles, validate.sh outputs and E8 files are kept (default: a new mktemp -d)
#   KEEP_IMAGES=1   keep the scratch mutant images (default: removed at the end)
#
# podman only. Each mutant is built FROM the locally present variant with `podman build --pull=never --network=none`, so
# nothing is pulled and no build step has a network; the variant and the base must already be local. Every validate.sh
# container runs with --network=none --pull=never (validate.sh's own flags). Nothing is pushed, tagged for a registry or
# logged in; mutant tags are localhost/exp009-mut-<name>:local.
#
# A mutant passes when validate.sh's set of FAIL ids EQUALS the expected set (exit 1; the control: no FAIL, exit 0) and, for
# E8 mutants, every expected offender path is named in validate.sh's E8 offender list (VALIDATE_KEEP_DIR/e8-offenders.tsv).
#   mutant          change                                                         FAIL ids        E8 offender paths
#   control         LABEL only (no layer)                                          none            -
#   counter-byte    a space appended to a comment line of counter.sh               E3a E3c E8      counter.sh
#   counter-tick    `read -r -t 1` -> `read -r -t 2` in counter.sh                 E3a E3c E8 T3 T4  counter.sh
#   extra-file      unowned executable /usr/bin/exp009-extra                       E8              that file
#   user-root       USER 0                                                         E1a E1b E2b T2b -
#   entrypoint      ENTRYPOINT ["/usr/local/bin/counter.sh","/tmp/out"]            E2a E2b E6a E6b -
#   extra-pkg       a locally built package exp009-extra (dpkg-deb, dpkg -i)       E5g E8          its data file and info/.list
#                   (its README under /usr/share/doc is dropped by the slim image's dpkg path-exclude, as observed)
#   pyc-planted     a pyc with no source and a pyc with a wrong suffix             E8              both pyc files
#   base-modified   chmod g+w /usr/bin; touch /usr/bin/tmux                        E8              /usr/bin, /usr/bin/tmux
#   etc-new         a new file /etc/exp009-extra                                   E8              that file
#   state-drop      /var/lib/dpkg/info/evil.postinst and /var/lib/apt/evil         E8              both files
#   conffile        a line appended to the pinned conffile sitecustomize.py        E10 E11         -
#   excluded-recreated  libexpat1's path-excluded copyright written anyway (present, hash differs)  E9   -
#   owned-modified  a line appended to a pinned, installed module (stringprep.py)  E9              -
#   delete-pinned   a pinned module removed (quopri.py; not used by the P checks)  E9              -
#   hide-exclude    /etc/dpkg/dpkg.cfg.d/exp009-hide path-excludes getopt.py, which is then removed
#                                                                                  E8 E9           that cfg file
#   empty-md5sums   python3-minimal's .md5sums emptied                             E9 E11          -
#   list-append     /usr/bin/exp009-evil installed and appended to python3-minimal's .list  E11    -
#   symlink-retarget  /usr/bin/py3versions pointed at /bin/true                    E11             -
#   conffile-and-status  sitecustomize.py changed AND its Conffiles hash in /var/lib/dpkg/status rewritten
#                                                                                  E11 (E10 passes) -
#   mtab-retarget   /etc/mtab (the base's ../proc/self/mounts) pointed at /etc/shadow  E8           /etc/mtab
#   mtab-docker-form  /etc/mtab pointed at /proc/mounts, the exact form whose mtime E8 does not compare when Docker's init
#                   layer makes it (run 47838397641); under podman the base keeps ../proc/self/mounts, so the target differs
#                                                                                  E8              /etc/mtab
# Under docker both /etc/mtab mutants are masked: the init layer replaces /etc/mtab per create (README, E8 rules). They are
# podman-only negative controls, and this script is podman-only.
# Not covered: a pin at another Debian version (E5a-E5d) needs another .deb version, which cannot be built offline.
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

declare -A BODY EXPECT E8PATHS
NAMES='control counter-byte counter-tick extra-file user-root entrypoint extra-pkg pyc-planted base-modified etc-new state-drop conffile excluded-recreated owned-modified delete-pinned hide-exclude empty-md5sums list-append symlink-retarget conffile-and-status mtab-retarget mtab-docker-form'
root() { printf 'USER 0\nRUN %s\nUSER 1000:1000' "$1"; }   # a RUN as root, then the variant's user again
# shellcheck disable=SC2016 # Containerfile text; expanded by the build container's sh
BODY[control]='LABEL io.herdrnetes.exp009.mutation=control'
BODY[counter-byte]=$(root 'sed -i "2s/\$/ /" /usr/local/bin/counter.sh')
BODY[counter-tick]=$(root 'sed -i "s/read -r -t 1 chunk/read -r -t 2 chunk/" /usr/local/bin/counter.sh && grep -q "read -r -t 2 chunk" /usr/local/bin/counter.sh')
BODY[extra-file]=$(root 'printf "#!/bin/sh\nexit 0\n" >/usr/bin/exp009-extra && chmod 0755 /usr/bin/exp009-extra')
BODY[user-root]='USER 0'
BODY[entrypoint]='ENTRYPOINT ["/usr/local/bin/counter.sh","/tmp/out"]'
# shellcheck disable=SC2016 # Containerfile text; expanded by the build container's sh
BODY[extra-pkg]=$(root 'set -eu; d=/tmp/exp009-extra; mkdir -p "$d/DEBIAN" "$d/usr/share/doc/exp009-extra" "$d/usr/lib/exp009-extra"; printf "Package: exp009-extra\nVersion: 1.0\nArchitecture: all\nMaintainer: mutation control <none@invalid>\nDescription: EXP-009 mutation control\n" >"$d/DEBIAN/control"; echo x >"$d/usr/share/doc/exp009-extra/README"; echo x >"$d/usr/lib/exp009-extra/data"; dpkg-deb --build "$d" /tmp/exp009-extra.deb; dpkg -i /tmp/exp009-extra.deb; rm -rf "$d" /tmp/exp009-extra.deb')
BODY[pyc-planted]=$(root 'mkdir -p /usr/lib/python3.13/__pycache__ && echo x >/usr/lib/python3.13/__pycache__/exp009evil.cpython-313.pyc && echo x >/usr/lib/python3.13/__pycache__/os.cpython-312.pyc')
BODY[base-modified]=$(root 'chmod g+w /usr/bin && touch /usr/bin/tmux')
BODY[etc-new]=$(root 'echo x >/etc/exp009-extra')
BODY[state-drop]=$(root 'printf "#!/bin/sh\nexit 0\n" >/var/lib/dpkg/info/evil.postinst && echo x >/var/lib/apt/evil')
BODY[conffile]=$(root 'test -f /etc/python3.13/sitecustomize.py && echo "# exp009 mutation" >>/etc/python3.13/sitecustomize.py')
BODY[excluded-recreated]=$(root 'f=/usr/share/doc/libexpat1/copyright; grep -q -x -F "$f" /var/lib/dpkg/info/libexpat1:amd64.list && printf x >>"$f"')
BODY[owned-modified]=$(root 'f=/usr/lib/python3.13/stringprep.py; test -f "$f" && echo "# exp009 mutation" >>"$f"')
BODY[delete-pinned]=$(root 'f=/usr/lib/python3.13/quopri.py; test -f "$f" && rm -f "$f"')
BODY[hide-exclude]=$(root 'f=/usr/lib/python3.13/getopt.py; test -f "$f" && echo "path-exclude $f" >/etc/dpkg/dpkg.cfg.d/exp009-hide && rm -f "$f"')
BODY[empty-md5sums]=$(root 'f=/var/lib/dpkg/info/python3-minimal.md5sums; test -s "$f" && : >"$f"')
BODY[list-append]=$(root 'printf "#!/bin/sh\nexit 0\n" >/usr/bin/exp009-evil && chmod 0755 /usr/bin/exp009-evil && echo /usr/bin/exp009-evil >>/var/lib/dpkg/info/python3-minimal.list')
BODY[symlink-retarget]=$(root 'test -L /usr/bin/py3versions && ln -sfn /bin/true /usr/bin/py3versions')
BODY[conffile-and-status]=$(root 'f=/etc/python3.13/sitecustomize.py; echo "# exp009 mutation" >>"$f" && h=$(md5sum "$f" | cut -d" " -f1) && sed -i "s#^ $f [0-9a-f]\\{32\\}\$# $f $h#" /var/lib/dpkg/status && grep -q -x -F " $f $h" /var/lib/dpkg/status')
BODY[mtab-retarget]=$(root 'test "$(readlink /etc/mtab)" = ../proc/self/mounts && ln -sfn /etc/shadow /etc/mtab')
BODY[mtab-docker-form]=$(root 'test "$(readlink /etc/mtab)" = ../proc/self/mounts && ln -sfn /proc/mounts /etc/mtab')
EXPECT[control]=''
EXPECT[counter-byte]='E3a E3c E8'
EXPECT[counter-tick]='E3a E3c E8 T3 T4'
EXPECT[extra-file]='E8'
EXPECT[user-root]='E1a E1b E2b T2b'
EXPECT[entrypoint]='E2a E2b E6a E6b'
EXPECT[extra-pkg]='E5g E8'
EXPECT[pyc-planted]='E8'
EXPECT[base-modified]='E8'
EXPECT[etc-new]='E8'
EXPECT[state-drop]='E8'
EXPECT[conffile]='E10 E11'
EXPECT[excluded-recreated]='E9'
EXPECT[owned-modified]='E9'
EXPECT[delete-pinned]='E9'
EXPECT[hide-exclude]='E8 E9'
EXPECT[empty-md5sums]='E9 E11'
EXPECT[list-append]='E11'
EXPECT[symlink-retarget]='E11'
EXPECT[conffile-and-status]='E11'
EXPECT[mtab-retarget]='E8'
EXPECT[mtab-docker-form]='E8'
E8PATHS[mtab-retarget]='/etc/mtab'
E8PATHS[mtab-docker-form]='/etc/mtab'
E8PATHS[counter-byte]='/usr/local/bin/counter.sh'
E8PATHS[counter-tick]='/usr/local/bin/counter.sh'
E8PATHS[extra-file]='/usr/bin/exp009-extra'
E8PATHS[extra-pkg]='/usr/lib/exp009-extra/data /var/lib/dpkg/info/exp009-extra.list'
E8PATHS[pyc-planted]='/usr/lib/python3.13/__pycache__/exp009evil.cpython-313.pyc /usr/lib/python3.13/__pycache__/os.cpython-312.pyc'
E8PATHS[base-modified]='/usr/bin /usr/bin/tmux'
E8PATHS[etc-new]='/etc/exp009-extra'
E8PATHS[state-drop]='/var/lib/dpkg/info/evil.postinst /var/lib/apt/evil'
E8PATHS[hide-exclude]='/etc/dpkg/dpkg.cfg.d/exp009-hide'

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
  VALIDATE_KEEP_DIR=$ctx/e8 bash "$V" --engine podman --base "$BASE" "$tag" >"$ctx/validate.txt" 2>&1; rc=$?
  fails=$(sed -n 's/^FAIL \([A-Z][0-9a-z]*\) .*/\1/p' "$ctx/validate.txt" | sort -u | tr '\n' ' ' | sed 's/ $//')
  want=$(tr ' ' '\n' <<<"${EXPECT[$n]}" | grep . | sort -u | tr '\n' ' ' | sed 's/ $//')
  nopath=
  for pth in ${E8PATHS[$n]:-}; do
    awk -F'\t' -v p="$pth" '$3 == p {f = 1} END {exit !f}' "$ctx/e8/e8-offenders.tsv" 2>/dev/null || nopath="$nopath $pth"
  done
  if [ -z "$want" ]; then ok=$([ "$rc" = 0 ] && [ -z "$fails" ] && echo y); else ok=$([ "$rc" = 1 ] && [ "$fails" = "$want" ] && [ -z "$nopath" ] && echo y); fi
  if [ "$ok" = y ]; then PASS=$((PASS + 1)); r=PASS; else FAIL=$((FAIL + 1)); r=FAIL; fi
  echo "$r $n: validate.sh rc=$rc; expected FAIL ids [${want:-none}]; observed [${fails:-none}]${E8PATHS[$n]:+; E8 paths [${E8PATHS[$n]}]}${nopath:+ NOT named:$nopath}; $(tail -n 1 "$ctx/validate.txt")"
done
echo
echo "PASS $PASS / FAIL $FAIL"
[ "$FAIL" = 0 ]
