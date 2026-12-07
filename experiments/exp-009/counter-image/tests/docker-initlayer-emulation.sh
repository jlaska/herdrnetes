#!/usr/bin/env bash
# EXP-009 counter image: regression control for the post-publication E8 failure of run 47838397641 (agent-generated).
#
#   tests/docker-initlayer-emulation.sh --image <ref> [--base <ref>] [--ref-dir <dir> | --ref-commit <sha>]
#     --image       the variant (for example the published digest), already in the local podman store
#     --base        the base by digest (default: ARG BASE_IMAGE of ../Containerfile), already local
#     --ref-dir     a tree holding the PRE-FIX validate.sh and the files it reads, at their repo paths
#                   (experiments/exp-009/counter-image/{validate.sh,Containerfile}, experiments/exp-006/exec-image/,
#                   experiments/exp-008/stage-d/d2/lib-d2.sh); default: `git archive` of --ref-commit
#     --ref-commit  the pre-fix commit (default d7cfc4d73e39da554f26a2d8bcb6764807f699c1, the published SOURCE_SHA)
#
# Why: GitHub runners use Docker, whose init layer (moby daemon/initlayer/setup_unix.go, v28.0.4) unlinks /etc/mtab and
# recreates it at every `docker create` as a symlink to /proc/mounts, with the create time as its mtime. podman does not; it
# exports the image's own /etc/mtab. This script runs validate.sh with ENGINE=docker against a `docker` shim that passes every
# command to podman except `export`, which it rewrites the way that init layer does: the /etc/mtab member is replaced by a
# symlink to /proc/mounts, owner 0:0, mode 0777, mtime set per created container. MODE=skew gives each create its own second
# (the published-digest run); MODE=same gives every create the same second (the pre-push run). It is an emulation of one
# engine behaviour, not Docker: the real engine is exercised only by the owner-dispatched revalidation workflow.
#
# Expected (each line is one check):
#   ref-skew   pre-fix validate.sh, skew: exit 1, FAIL ids exactly E8, offenders exactly "modified l /etc/mtab" (reproduces run
#              47838397641)
#   ref-same   pre-fix validate.sh, same second: exit 0, no FAIL (reproduces the pre-push 37/0/0)
#   fix-skew   fixed validate.sh, skew: exit 0, no FAIL, E8 records the engine-made /etc/mtab in both listings
#   fix-podman fixed validate.sh, plain podman (no shim): exit 0, no FAIL, E8 records no engine-made /etc/mtab
# No pull, push, login or network: every container runs with validate.sh's own --network=none --pull=never; the shim never
# starts a container itself. Prints one line per check and "PASS n / FAIL n"; exit 0 only when all pass.
set -uo pipefail
export LC_ALL=C KUBECONFIG=/dev/null
T=$(cd "$(dirname "$0")" && pwd); D=$(cd "$T/.." && pwd); R=$(cd "$D/../../.." && pwd)
IMAGE='' BASE=$(sed -n 's/^ARG BASE_IMAGE=//p' "$D/Containerfile") REFDIR='' REFCOMMIT=d7cfc4d73e39da554f26a2d8bcb6764807f699c1
usage() { sed -n '4,10p' "$0" | sed 's/^# *//' >&2; exit 2; }
while [ "$#" -gt 0 ]; do
  case $1 in
  --image) IMAGE=${2:?}; shift 2 ;;
  --base) BASE=${2:?}; shift 2 ;;
  --ref-dir) REFDIR=${2:?}; shift 2 ;;
  --ref-commit) REFCOMMIT=${2:?}; shift 2 ;;
  *) usage ;;
  esac
done
[ -n "$IMAGE" ] || usage
command -v podman >/dev/null 2>&1 || { echo "docker-initlayer-emulation.sh: podman not found" >&2; exit 2; }
for r in "$IMAGE" "$BASE"; do
  podman image exists "$r" || { echo "docker-initlayer-emulation.sh: $r is not in the local store (this script never pulls)" >&2; exit 2; }
done
SC=$(mktemp -d); trap 'rm -rf "$SC"' EXIT
if [ -z "$REFDIR" ]; then
  REFDIR=$SC/ref; mkdir -p "$REFDIR"
  git -C "$R" archive "$REFCOMMIT" experiments/exp-009/counter-image experiments/exp-006/exec-image experiments/exp-008/stage-d/d2/lib-d2.sh |
    tar -x -C "$REFDIR" || { echo "docker-initlayer-emulation.sh: cannot extract $REFCOMMIT" >&2; exit 2; }
fi
REFV=$REFDIR/experiments/exp-009/counter-image/validate.sh
[ -r "$REFV" ] || { echo "docker-initlayer-emulation.sh: no pre-fix validate.sh in $REFDIR" >&2; exit 2; }
grep -q '__exp009_engine_mtab' "$REFV" && { echo "docker-initlayer-emulation.sh: $REFV already has the fix" >&2; exit 2; }

# The export rewriter: tar in, tar out; /etc/mtab becomes a symlink to /proc/mounts (added if absent), as the init layer does.
cat >"$SC/initlayer.py" <<'PY'
import sys, tarfile
mtime = int(sys.argv[1])
def mtab():
    m = tarfile.TarInfo("etc/mtab"); m.type = tarfile.SYMTYPE; m.linkname = "/proc/mounts"
    m.mode, m.uid, m.gid, m.mtime = 0o777, 0, 0, mtime
    return m
seen = False
with tarfile.open(fileobj=sys.stdin.buffer, mode="r|") as src, tarfile.open(fileobj=sys.stdout.buffer, mode="w|", format=tarfile.PAX_FORMAT) as dst:
    for m in src:
        src.members = []
        if m.name.lstrip("./").rstrip("/") == "etc/mtab":
            if not seen:
                dst.addfile(mtab()); seen = True
            continue
        dst.addfile(m, src.extractfile(m) if m.isreg() else None)
    if not seen:
        dst.addfile(mtab())
PY
mkdir -p "$SC/bin" "$SC/state"
PY3=$(command -v python3) PODMAN=$(command -v podman)
cat >"$SC/bin/docker" <<SH
#!/usr/bin/env bash
# docker shim (emulates only the Docker init layer's /etc/mtab; everything else is podman)
set -uo pipefail
case \${1:-} in
--version) echo "Docker init-layer emulation over \$("$PODMAN" --version)"; exit 0 ;;
create)
  n=''; prev=''; for a in "\$@"; do [ "\$prev" = --name ] && n=\$a; case \$a in --name=*) n=\${a#--name=} ;; esac; prev=\$a; done
  if [ "\${EMU_MODE:-skew}" = same ]; then t=1765116540; else
    k=\$(cat "$SC/state/count" 2>/dev/null || echo 0); k=\$((k + 1)); echo "\$k" >"$SC/state/count"; t=\$((1765116540 + 61 * k)); fi
  [ -n "\$n" ] && echo "\$t" >"$SC/state/mtime-\$n"
  exec "$PODMAN" "\$@" ;;
export)
  t=\$(cat "$SC/state/mtime-\$2" 2>/dev/null) || { echo "docker shim: no create time for \$2" >&2; exit 1; }
  "$PODMAN" export "\$2" | "$PY3" -I "$SC/initlayer.py" "\$t"; exit \$? ;;
*) exec "$PODMAN" "\$@" ;;
esac
SH
chmod +x "$SC/bin/docker"

PASS=0 FAIL=0
run() { # run <label> <validate.sh> <engine> <mode> -> $SC/<label>.txt, $SC/<label>-e8/
  local l=$1 v=$2 e=$3 m=$4
  if [ "$e" = docker ]; then
    EMU_MODE=$m VALIDATE_KEEP_DIR=$SC/$l-e8 PATH="$SC/bin:$PATH" bash "$v" --engine docker --base "$BASE" "$IMAGE" >"$SC/$l.txt" 2>&1
  else
    VALIDATE_KEEP_DIR=$SC/$l-e8 bash "$v" --engine podman --base "$BASE" "$IMAGE" >"$SC/$l.txt" 2>&1
  fi
}
fails() { sed -n 's/^FAIL \([A-Z][0-9a-z]*\) .*/\1/p' "$SC/$1.txt" | sort -u | tr '\n' ' ' | sed 's/ $//'; }
offs() { tr '\t' ' ' <"$SC/$1-e8/e8-offenders.tsv" 2>/dev/null | tr '\n' ';' | sed 's/;$//'; }
e8() { grep -E '^(PASS|FAIL) E8 ' "$SC/$1.txt" | sed -E 's/.*(engine-made [^;]*);.*/\1/' | grep 'engine-made' || echo -; }
check() { # check <label> <rc> <want rc> <want fails> <want offenders> [<want e8 note>]
  local l=$1 rc=$2 ok=y; local f; f=$(fails "$l"); local o; o=$(offs "$l")
  [ "$rc" = "$3" ] && [ "$f" = "$4" ] && [ "$o" = "$5" ] || ok=n
  [ -z "${6:-}" ] || [ "$(e8 "$l")" = "$6" ] || ok=n
  if [ "$ok" = y ]; then PASS=$((PASS + 1)); r=PASS; else FAIL=$((FAIL + 1)); r=FAIL; fi
  echo "$r $l: rc=$rc (want $3); FAIL ids [${f:-none}] (want [${4:-none}]); offenders [${o:-none}] (want [${5:-none}])${6:+; E8 note [$(e8 "$l")]}; $(tail -n 1 "$SC/$l.txt")"
}
echo "docker-initlayer-emulation.sh: image $IMAGE; base $BASE; pre-fix validate.sh from ${REFDIR}; $(podman --version)"
run ref-skew "$REFV" docker skew; check ref-skew $? 1 E8 "modified l /etc/mtab"
run ref-same "$REFV" docker same; check ref-same $? 0 "" ""
run fix-skew "$D/validate.sh" docker skew; check fix-skew $? 0 "" "" "engine-made /etc/mtab -> /proc/mounts (mtime not compared): base=y image=y"
run fix-podman "$D/validate.sh" podman -; check fix-podman $? 0 "" "" "engine-made /etc/mtab -> /proc/mounts (mtime not compared): base=n image=n"
echo
echo "PASS $PASS / FAIL $FAIL"
[ "$FAIL" = 0 ]
