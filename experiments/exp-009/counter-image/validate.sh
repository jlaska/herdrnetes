#!/usr/bin/env bash
# EXP-009 counter image variant: offline validation of a LOCALLY PRESENT image (OD-9f; agent-generated, proposed).
#
#   validate.sh [--engine podman|docker] [--base <base-ref>] <image-ref>
#   validate.sh --self-test          # no container engine: checks the extractors, the D2 parser and the log analyser
#                                      (the parser is loaded from the repo lib-d2.sh and compared with a sha256 drift pin)
#
# It never pulls, never logs in and never pushes: every container is created or started with --network=none and --pull=never,
# and an image that is not already in the local store is a FAIL. Containers that run have no capabilities, no-new-privileges,
# a tmpfs /tmp, a read-only root and the image's own user. E8 and E11 run no image code (create, export, host-side reader).
# No kubeconfig, credential or secret is read or mounted. Check ids are unique; a PASS/FAIL/SKIP count is a count of check lines.
#
# Checks (PASS/FAIL per check, INFO lines are records only; exit 1 on any FAIL, 2 on a usage error):
#   E  executable identity: counter.sh and the entrypoint equal the repo copies (experiments/exp-006/exec-image) and the
#      base; while counter.sh runs, /proc/<pid>/exe is /usr/bin/bash and argv[1] /usr/local/bin/counter.sh (the E1 S-B
#      identity rule, E1_EXE_COUNTER); the image user is 1000:1000; entrypoint and cmd equal the base's; users, base
#      layers and base package versions unchanged; the added packages are exactly the four Containerfile pins and equal
#      the in-image manifest; every path the added layer touches is on the E8 allowlist (layer_offenders) and ld.so.cache
#      gained only libexpat (E8b); the pins' files match dpkg's md5sums (E9) and their conffiles are unmodified (E10).
#      E8 and E11 run no image code: the image is created (never started) and exported, and the tar is read on the host
#      (TARLIST_PY). E11 pins the sha256 of each pin's dpkg .list and .md5sums and the exact .list entries without a hash.
#      VALIDATE_KEEP_DIR=<dir> keeps the E8 listings, the differing paths and the offenders there for review.
#   T  tick behaviour over about 15 s of counter.log: COUNT n=1,2,3,... with no gap, tick intervals within the stated
#      tolerance (min/median/max reported), identity file written, `mark <word>` acknowledged with the identity values.
#   P  probe prerequisites: python3 resolves to /usr/bin/python3; its real path and /proc/self/exe match the binary field
#      of the D2 OCSF decision record; the exact X5 probe code from lib-d2.sh, run in both forms S-B uses, gives output
#      the D2 parser accepts on the workload (kubectl) boundary; the E1 python3 preflight prints python3=present.
#      Under --network=none the destinations fail in DNS (gaierror), NOT with OpenShell's blocked:PermissionError:13.
#      The mediated (OpenShell) boundary is not exercised by this script.
#   S  size delta against --base (record only).
# With no --base the base-relative checks are SKIP. Run against the base itself as a negative control: the E and T checks
# pass and the python3 checks FAIL.
set -uo pipefail
export LC_ALL=C KUBECONFIG=/dev/null

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
EXP006=$REPO/experiments/exp-006/exec-image
LIBD2=$REPO/experiments/exp-008/stage-d/d2/lib-d2.sh
CONTAINERFILE=$HERE/Containerfile

EXPECT_ENTRYPOINT='["/usr/bin/tini","--","/usr/local/bin/exp006-entrypoint"]'
EXPECT_USER=1000:1000
COUNTER=/usr/local/bin/counter.sh
ENTRY=/usr/local/bin/exp006-entrypoint
MANIFEST=/usr/share/exp009-counter-manifest.txt
EXPECT_EXE=/usr/bin/bash          # E1_EXE_COUNTER=/usr/bin/bash:/usr/local/bin/counter.sh (exp-009 E1 lib-e1.sh)
EXPECT_PY=/usr/bin/python3        # what `python3` resolves to on the image PATH (Debian)
# OCSF binary field accepted by d2_policy_verdict: `[^\ ]*/python3[0-9.]*\(<pid>\)`; Stage C observed /usr/bin/python3.13(0).
OCSF_BIN_RE='^[^ ]*/python3[0-9.]*$'
# E1 python3 preflight (lib-e1.sh E1_WXS_A[pycheck], same for S-B), verbatim
PYCHECK='if command -v python3 >/dev/null 2>&1; then echo python3=present; else echo python3=absent; fi'

# Tick tolerance. counter.sh waits `read -t 1` per loop and does only shell builtins otherwise, so with no input an interval is
# 1 s plus a few ms. Below 0.95 s means the loop is not waiting (for example stdin at EOF makes `read` return at once);
# above 1.20 s allows scheduler jitter on a shared runner and stays well inside the E1 S-B gate's slack (E1_SB_TICK_MS=1000,
# 3 periods per gate window). The one interval that ends right after the `mark` input is shorter by design and is reported
# separately. At least 13 ticks must be in the ~15 s read window.
INT_MIN=0.95 INT_MAX=1.20 MED_MIN=0.99 MED_MAX=1.05 MIN_TICKS=13
LOG_WINDOW_S=16 MARK_AFTER_S=4
# Bounds with a reason: one container run is bounded by 60 s, the same as the D2 X5 exec (--timeout 60), which covers the
# probe's two 15 s connect timeouts; the counter's identity file must appear within 40 polls x 0.25 s of the run starting
# (it is written before the first tick).
RUN_TIMEOUT_S=60 IDENT_POLLS=40

# ---------------------------------------------------------------- D2 parser (EXP-008 Stage D2, PR #68)
# d2_x5_verdict and d2_policy_verdict are loaded only from the repo's lib-d2.sh (no embedded copy). A lib-d2.sh that lacks
# either function is a FAIL, never a SKIP. D2_PARSER_SHA256 is a drift pin: the sha256 of exactly the text repo_parser prints
# (D2_PROBE_DESTS, D2_WINDOW_TOL_S without `readonly`, then both functions). Taken from lib-d2.sh at main commit
# c42bfe6c0ea055777050de8abd0316580b030f67 (PR #68 squash). --self-test fails when the text differs; re-review the parser
# against its use here and then update the pin.
D2_PARSER_SHA256=26c9557886fb0f64278a457286e046de0ffbfbd6fb91ec0f60363bafd184495a
D2_PARSER_PIN_COMMIT=c42bfe6c0ea055777050de8abd0316580b030f67

PASS=0 FAIL=0 SKIP=0
TABLE=()
rec() { # rec <PASS|FAIL|SKIP|INFO> <id> <name> <detail>
  case $1 in PASS) PASS=$((PASS + 1)) ;; FAIL) FAIL=$((FAIL + 1)) ;; SKIP) SKIP=$((SKIP + 1)) ;; esac
  printf '%-4s %s %s: %s\n' "$1" "$2" "$3" "$4"
  TABLE+=("| $1 | $2 | $3 | ${4//|/\\|} |")
}
ok_if() { # ok_if <id> <name> <detail> <test...>
  local id=$1 n=$2 d=$3; shift 3
  if "$@"; then rec PASS "$id" "$n" "$d"; else rec FAIL "$id" "$n" "$d"; fi
}
yn() { if "$@"; then echo y; else echo n; fi; }
usage() { sed -n '4,5p' "$0" | sed 's/^# *//' >&2; exit 2; }

repo_parser() { # the parser text from the repo lib-d2.sh, normalized; empty (so a FAIL) when either function is missing
  [ -r "$LIBD2" ] || return 0
  grep -q '^d2_x5_verdict() {$' "$LIBD2" && grep -q '^d2_policy_verdict() {$' "$LIBD2" || return 0
  grep '^D2_PROBE_DESTS=' "$LIBD2"
  grep '^readonly D2_WINDOW_TOL_S=' "$LIBD2" | sed 's/^readonly //'
  sed -n '/^d2_x5_verdict() {$/,/^}$/p' "$LIBD2"
  sed -n '/^d2_policy_verdict() {$/,/^}$/p' "$LIBD2"
}
PARSER_SRC="repo lib-d2.sh"
load_parser() {
  local t
  t=$(repo_parser)
  [ -n "$t" ] || return 1
  eval "$t"
  declare -F d2_x5_verdict >/dev/null && declare -F d2_policy_verdict >/dev/null && [ "${#D2_PROBE_DESTS[@]}" = 2 ]
}
parser_pin_ok() { [ "$(repo_parser | sha256sum | cut -d' ' -f1)" = "$D2_PARSER_SHA256" ]; }
PARSER_ERR=
parser_ready() { # image mode: the parser may be used only when it loads AND its text equals the drift pin (as --self-test requires)
  PARSER_ERR=
  load_parser || { PARSER_ERR="D2 parser not loadable from lib-d2.sh (file or a function missing)"; return 1; }
  parser_pin_ok || { PARSER_ERR="drift: re-review the parser and update the pin"; return 1; }
}

x5_code() { # the X5 probe code, verbatim from lib-d2.sh (`_D2_X5PY='...'`; the code itself contains no single quote)
  awk -v q="'" '
    f == 0 && index($0, "_D2_X5PY=" q) == 1 { f = 1; $0 = substr($0, 11) }
    f == 1 { if (substr($0, length($0)) == q) { print substr($0, 1, length($0) - 1); exit } print }' "$LIBD2" 2>/dev/null
}
x5_form_ok() { # lib-d2.sh runs it as WXS[probe]="python3 -I -c '$_D2_X5PY'" (the workload boundary, through sh -c)
  # shellcheck disable=SC2016 # literal text of lib-d2.sh
  grep -q -x -F 'WXS[probe]="python3 -I -c '"'"'$_D2_X5PY'"'"'"' "$LIBD2"
}
x5_code_ok() { # 8 lines, starts with the import, no single quote, both destinations
  [ "$(printf '%s\n' "$1" | wc -l)" = 8 ] && [ "$(printf '%s\n' "$1" | head -n 1)" = 'import os,socket' ] \
    && ! grep -q "'" <<<"$1" && grep -q '"example.com"' <<<"$1" && grep -q '"api.anthropic.com"' <<<"$1"
}

# analyse_log <counter.log> <word> <pid> <start> <nonce> -> key=value lines (verdicts are taken from them)
analyse_log() {
  local f=$1 w=$2 pid=$3 st=$4 nc=$5 iv
  awk -v w="$w" -v pid="$pid" -v st="$st" -v nc="$nc" '
    /^[0-9]+\.[0-9]+ [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9] COUNT n=[0-9]+$/ {
      n = substr($4, 3) + 0; cnt++; if (cnt == 1) first = n; else if (n != last + 1) gap++
      t[n] = $1 + 0; last = n; next }
    $3 == "ACK" {
      acks++
      if ($0 ~ /^[0-9]+\.[0-9]+ [0-9T:-]+ ACK [^ ]+ pid=[0-9]+ start=[0-9]+ nonce=[0-9a-f]+ n=[0-9]+$/ && $4 == w \
          && $5 == "pid=" pid && $6 == "start=" st && $7 == "nonce=" nc) { ackok++; ackn = substr($8, 3) + 0 }
      next }
    { bad++ }
    END {
      printf "count_lines=%d\nfirst_n=%s\nlast_n=%s\ngaps=%d\nmalformed=%d\nacks=%d\nacks_matching=%d\nack_n=%s\n", cnt, first, last, gap, bad, acks, ackok, ackn
      for (i = first + 1; i <= last; i++) if ((i in t) && ((i - 1) in t)) {
        d = t[i] - t[i - 1]
        if (ackok == 1 && i == ackn + 1) printf "mark_interval=%.4f\n", d; else printf "iv %.4f\n", d
      }
    }' "$f" >"$f.an"
  grep -v '^iv ' "$f.an"
  iv=$(sed -n 's/^iv //p' "$f.an" | sort -g)
  if [ -n "$iv" ]; then
    printf 'intervals=%s\n' "$(grep -c . <<<"$iv")"
    printf 'iv_min=%s\niv_max=%s\n' "$(head -n 1 <<<"$iv")" "$(tail -n 1 <<<"$iv")"
    printf 'iv_median=%s\n' "$(awk '{a[NR] = $1} END {if (NR % 2) print a[(NR + 1) / 2]; else printf "%.4f\n", (a[NR / 2] + a[NR / 2 + 1]) / 2}' <<<"$iv")"
    printf 'iv_out_of_tolerance=%s\n' "$(awk -v lo="$INT_MIN" -v hi="$INT_MAX" '$1 < lo || $1 > hi {c++} END {print c + 0}' <<<"$iv")"
  else
    printf 'intervals=0\n'
  fi
}
kv() { sed -n "s/^$1=//p" <<<"$2" | head -n 1; }
fge() { awk -v a="$1" -v b="$2" 'BEGIN {exit !(a + 0 >= b + 0)}'; }   # float a >= b
fle() { awk -v a="$1" -v b="$2" 'BEGIN {exit !(a + 0 <= b + 0)}'; }
tick_verdict() { # tick_verdict <analysis> -> pass | fail:<reason>
  local a=$1
  [ "$(kv malformed "$a")" = 0 ] || { echo "fail:malformed-lines-$(kv malformed "$a")"; return; }
  [ "$(kv first_n "$a")" = 1 ] || { echo "fail:first-n-$(kv first_n "$a")"; return; }
  [ "$(kv gaps "$a")" = 0 ] || { echo "fail:gaps-$(kv gaps "$a")"; return; }
  [ "$(kv count_lines "$a")" -ge "$MIN_TICKS" ] 2>/dev/null || { echo "fail:ticks-$(kv count_lines "$a")-below-$MIN_TICKS"; return; }
  echo pass
}
interval_verdict() {
  local a=$1 med
  [ "$(kv intervals "$a")" -ge $((MIN_TICKS - 2)) ] 2>/dev/null || { echo fail:too-few-intervals; return; }
  [ "$(kv iv_out_of_tolerance "$a")" = 0 ] || { echo "fail:$(kv iv_out_of_tolerance "$a")-intervals-outside-$INT_MIN-$INT_MAX"; return; }
  med=$(kv iv_median "$a")
  if ! { fge "$med" "$MED_MIN" && fle "$med" "$MED_MAX"; }; then echo "fail:median-$med-outside-$MED_MIN-$MED_MAX"; return; fi
  echo pass
}
ack_verdict() {
  local a=$1
  [ "$(kv acks "$a")" = 1 ] && [ "$(kv acks_matching "$a")" = 1 ] || { echo "fail:acks-$(kv acks "$a")-matching-$(kv acks_matching "$a")"; return; }
  echo pass
}
ocsf_records() { # ocsf_records <binary path> <epoch> -> one synthetic DENIED record per D2 probe destination (shape of d2_policy_verdict)
  local h
  for h in "${D2_PROBE_DESTS[@]}"; do
    printf '[%s.123] [sandbox] [OCSF ] [ocsf] NET:OPEN [MED] DENIED %s(4242) -> %s:443 [reason:transparent_tcp_policy_denied]\n' "$2" "$1" "$h"
  done
}

# ---------------------------------------------------------------- E8 and E11: listings from `export`, no image code
# The image is never started for E8 or E11. `$ENGINE create` makes a container that is never run, `$ENGINE export` streams its
# root filesystem as a tar, and TARLIST_PY (host Python, standard library only, run with -I) reads that stream. It prints one
# tab-separated row per path: type, mode, uid:gid, size, mtime (whole seconds), link target, path. Directories print "-" for
# size, mtime and target: a directory's mtime changes whenever an entry is added below it, so it is not compared; an added or
# removed directory, or one whose type, mode or owner changed, is. Types: f regular file (a tar hard link is reported as f with
# the size of the file it links to, so the row does not depend on which name the tar stored first), l symlink (size 0, target
# in field 6), d directory, c/b/p device or fifo. Tabs, newlines and backslashes in names are escaped as \t, \n and \\.
# Left out, as the engine adds or mounts them per container: /proc, /sys, /dev, /run/secrets (and below), /etc/hosts,
# /etc/hostname, /etc/resolv.conf, /run/.containerenv, /.dockerenv. Unlike the old runtime listing, /tmp is included (a
# never-started container has no tmpfs there). One engine-made row is kept but printed without its mtime: Docker's init
# layer (moby daemon/initlayer, v28.0.4) unlinks /etc/mtab and recreates it per `create` as a symlink to /proc/mounts, with
# the create time as its mtime, so a base and an image created in different seconds differed only there (publication run
# 47838397641, 2026-12-07). Exactly a symlink /etc/mtab whose target is exactly /proc/mounts prints "-" as its mtime and a
# `__exp009_engine_mtab` line; its type, mode, owner and target are still compared. Any other /etc/mtab (for example the
# image's own ../proc/self/mounts, as podman exports it) is printed and compared in full. Under Docker the image's own
# /etc/mtab is therefore not visible to E8 at all (the engine replaces it); podman's export shows it. It also prints, as `__exp009_*` lines: the sha256 of each pin's .list and
# .md5sums (E11), the lines of each pin's .list (the dpkg-owned set used by E8), each pin's non-directory .list entries that
# have no .md5sums entry with their type (E11), and `__exp009_tar_ok <members>` only after the whole stream was read.
# A truncated or unreadable stream exits non-zero and has no tar_ok line; either fails E8/E11.
IFS= read -r -d '' TARLIST_PY <<'PY' || true
import hashlib, os, resource, sys, tarfile
# Bounds for untrusted input. The address-space limit is set here, in the reader itself, so it applies the same way whether
# it was started by uv or by python3 (an outer `ulimit -v` would also constrain uv's own process).
MAX_AS = int(os.environ.get("TARLIST_MAX_AS", 1 << 30))          # 1 GiB address space for this process
MAX_MEMBER = int(os.environ.get("TARLIST_MAX_MEMBER", 16 << 20))  # largest member whose data is read (wanted files)
MAX_HDR = int(os.environ.get("TARLIST_MAX_HDR", 64 << 10))        # largest GNU longname/longlink or pax header block
MAX_NAME = 4096                                                    # longest member name or link target
MAX_MEMBERS = 500000                                               # most members in one export
soft, hard = resource.getrlimit(resource.RLIMIT_AS)
lim = MAX_AS if hard == resource.RLIM_INFINITY else min(MAX_AS, hard)
resource.setrlimit(resource.RLIMIT_AS, (lim, hard))
class Capped(tarfile.TarInfo):  # refuse oversized extended headers before tarfile reads them into memory
    def _proc_gnulong(self, tf):
        if self.size > MAX_HDR:
            sys.exit("tarlist: GNU long name/link header of %d bytes (cap %d)" % (self.size, MAX_HDR))
        return super()._proc_gnulong(tf)
    def _proc_pax(self, tf):
        if self.size > MAX_HDR:
            sys.exit("tarlist: pax header of %d bytes (cap %d)" % (self.size, MAX_HDR))
        return super()._proc_pax(tf)
args = sys.argv[1:]
pins = [a for a in args if not a.startswith("+")]
want = {a[1:]: "extra" for a in args if a.startswith("+")}  # +<path>: an extra file to hash (E11)
for p in pins:
    for nm in (p, p + ":amd64"):
        for sfx in (".list", ".md5sums"):
            want["/var/lib/dpkg/info/" + nm + sfx] = p
skip_exact = {"/etc/hosts", "/etc/hostname", "/etc/resolv.conf", "/run/.containerenv", "/.dockerenv"}
skip_tree = ("/proc", "/sys", "/dev", "/run/secrets")
def norm(name):
    while name.startswith("./"):
        name = name[2:]
    name = name.strip("/")
    return "/" if name in ("", ".") else "/" + name
def esc(s):
    return s.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n")
class Counted:  # counts the bytes read, so that a stream cut short inside a member is detected (tarfile's stream mode
    def __init__(self, f):  # treats a short read there as the end of the archive)
        self.f, self.n = f, 0
    def read(self, k=-1):
        b = self.f.read(k)
        self.n += len(b)
        return b
src = Counted(sys.stdin.buffer)
out = sys.stdout
types, sizes, links, data, n, engine_mtab = {}, {}, {}, {}, 0, 0
with tarfile.open(fileobj=src, mode="r|", tarinfo=Capped) as tf:
    for m in tf:
        tf.members = []  # stream mode would otherwise keep every TarInfo
        if len(m.name) > MAX_NAME or len(m.linkname) > MAX_NAME:
            sys.exit("tarlist: member name or link target longer than %d" % MAX_NAME)
        if n >= MAX_MEMBERS:
            sys.exit("tarlist: more than %d members" % MAX_MEMBERS)
        path = norm(m.name)
        if path in skip_exact or any(path == t or path.startswith(t + "/") for t in skip_tree):
            continue
        n += 1
        mode, own = format(m.mode & 0o7777, "o"), "%d:%d" % (m.uid, m.gid)
        if m.isdir():
            types[path] = "d"
            out.write("d\t%s\t%s\t-\t-\t-\t%s\n" % (mode, own, esc(path)))
            continue
        if m.isreg():
            t, size, link = "f", m.size, ""
            sizes[path] = m.size
            if path in want:
                if m.size > MAX_MEMBER:
                    sys.exit("tarlist: wanted member %s is %d bytes (cap %d)" % (path, m.size, MAX_MEMBER))
                data[path] = tf.extractfile(m).read()
        elif m.islnk():
            t, size, link = "f", sizes.get(norm(m.linkname), -1), ""
            if path in want:
                data[path] = None
        elif m.issym():
            t, size, link = "l", 0, m.linkname
            links[path] = m.linkname
            if path in want:
                data[path] = None
            if path == "/etc/mtab" and m.linkname == "/proc/mounts":  # Docker init layer, made per create (see above)
                engine_mtab = 1
                types[path] = t
                out.write("l\t%s\t%s\t0\t-\t%s\t%s\n" % (mode, own, esc(link), esc(path)))
                continue
        else:
            t = "c" if m.ischr() else "b" if m.isblk() else "p" if m.isfifo() else "?"
            size, link = 0, ""
        types[path] = t
        out.write("%s\t%s\t%s\t%d\t%d\t%s\t%s\n" % (t, mode, own, size, int(m.mtime), esc(link), esc(path)))
    end = tf.offset
while src.read(65536):
    pass
if src.n < end + 1024:  # the last member's data plus the two zero blocks that end every tar written by the engines
    sys.exit("tarlist: stream ended early (%d bytes read, %d needed)" % (src.n, end + 1024))
for path in sorted(want):
    if path in data:
        d = data[path]
        out.write("__exp009_hash %s\t%s\n" % (path, "not-a-regular-file" if d is None else hashlib.sha256(d).hexdigest()))
for p in pins:
    lst = [data.get("/var/lib/dpkg/info/%s%s.list" % (p, a)) for a in ("", ":amd64")]
    md5 = [data.get("/var/lib/dpkg/info/%s%s.md5sums" % (p, a)) for a in ("", ":amd64")]
    lst = [x for x in lst if x is not None]
    md5 = [x for x in md5 if x is not None]
    if len(lst) != 1 or len(md5) != 1:
        out.write("__exp009_nomd5 %s\tdb-files-missing-or-ambiguous\t-\t-\n" % p)
        continue
    entries = lst[0].decode("utf-8", "surrogateescape").splitlines()
    for e in entries:
        out.write("__exp009_owned %s\n" % esc(e))
    hashed = {"/" + ln.split("  ", 1)[1] for ln in md5[0].decode("utf-8", "surrogateescape").splitlines() if "  " in ln}
    for e in entries:
        if e in ("/.", "") or e in hashed or types.get(e) == "d":
            continue
        out.write("__exp009_nomd5 %s\t%s\t%s\t%s\n" % (p, types.get(e, "absent"), esc(links.get(e, "-")), esc(e)))
if engine_mtab:
    out.write("__exp009_engine_mtab /proc/mounts\n")
out.write("__exp009_tar_ok %d\n" % n)
PY
# pyrun_init: host Python for TARLIST_PY (uv if it starts a Python, else python3; each probed with `-c pass`; standard
# library only, isolated mode -I), and the
# program written to $W/tarlist.py. PYRUN stays empty when neither exists, which fails E8 and E11.
pyrun_init() {
  PYRUN=()
  if command -v uv >/dev/null 2>&1 && uv run --no-project --offline python -I -c pass >/dev/null 2>&1; then
    PYRUN=(uv run --no-project --offline python -I)
  elif command -v python3 >/dev/null 2>&1 && python3 -I -c pass >/dev/null 2>&1; then PYRUN=(python3 -I); fi
  printf '%s' "$TARLIST_PY" >"$W/tarlist.py"
}
# layer_offenders <base listing> <image listing> <owned paths> <ld.so.cache ok: 1|0> -> one "<kind>\t<type>\t<path>" line
# per offender (kind: added, removed, modified, malformed). Paths are compared row by row (all seven fields). Rules:
#   - malformed: any row of either listing without exactly 7 fields;
#   - removed: every path present in the base and absent from the image;
#   - modified (present in both, any field different): allowed only for the exact package-manager state files below and,
#     when the separate ldconfig check passed, /etc/ld.so.cache. A base file or directory that a pin's dpkg list also names
#     (for example /usr/bin) is NOT allowed to change;
#   - added (image only), allowed when it is:
#       * listed by dpkg for one of the four pins (/var/lib/dpkg/info/<pin>[:arch].list in the image);
#       * a directory named __pycache__ under /usr/lib/python3.13/ or /usr/share/python3/ (postinst py_compile, py3compile);
#       * a file <dir>/__pycache__/<name>.cpython-313[.opt-1|.opt-2].pyc under those roots whose source <dir>/<name>.py is
#         dpkg-listed by a pin or exists unchanged in both listings;
#       * the directories /usr/local/lib/python3.13 and /usr/local/lib/python3.13/dist-packages (python3.13-minimal postinst);
#       * the directory /var/lib/python and the EMPTY file /var/lib/python/python3.13_installed (python3.13-minimal preinst
#         `touch`es it; the postinst removes it only when bc=yes, which the packaged postinst hard-codes to no; observed on
#         the first real build, 2026-12-05);
#       * /usr/share/exp009-counter-manifest.txt (the Containerfile's RUN);
#       * an exact package-manager state file below, or /var/lib/dpkg/info/<pin>[:amd64].<ext> for the dpkg control files.
#   Package-manager state (added or modified), exactly the names the first real build changed (observed 2026-12-05 in the
#   saved E8 listing): /var/lib/dpkg/{status,status-old,lock,triggers/Lock}, /var/lib/apt/extended_states,
#   /var/cache/ldconfig/aux-cache, /var/log/dpkg.log, /var/log/apt/{history.log,term.log,eipp.log.xz}. A later build that
#   also touches, say, /var/lib/dpkg/lock-frontend or a debconf .dat file gets that name back only after review.
# Anything else is an offender and is named, so a path the real build touches that this list did not foresee shows up
# explicitly and is reviewed, never absorbed by a prefix.
PINS_RE='^(python3-minimal|python3\.13-minimal|libpython3\.13-minimal|libexpat1)(:amd64)?\.(list|md5sums|postinst|preinst|prerm|postrm|triggers|shlibs|symbols|conffiles)$'
layer_offenders() {
  # PINS_RE goes through ENVIRON: awk -v would process its backslash escapes
  PINSRE=$PINS_RE awk -F'\t' -v ldok="${4:-0}" '
    BEGIN { pinsre = ENVIRON["PINSRE"] }
    FILENAME == ARGV[1] { own[$0] = 1; next }
    FILENAME == ARGV[2] || FILENAME == ARGV[3] {
      if (NF != 7) { print "malformed\t?\t" $0; next }
      if (FILENAME == ARGV[2]) b[$7] = $0; else i[$7] = $0
      next }
    function state(p) { # exactly the state files the real build was observed to change (r7, 2026-12-05)
      if (p == "/var/lib/dpkg/status" || p == "/var/lib/dpkg/status-old" || p == "/var/lib/dpkg/lock" || p == "/var/lib/dpkg/triggers/Lock") return 1
      if (p == "/var/lib/apt/extended_states" || p == "/var/cache/ldconfig/aux-cache") return 1
      if (p == "/var/log/dpkg.log" || p == "/var/log/apt/history.log" || p == "/var/log/apt/term.log" || p == "/var/log/apt/eipp.log.xz") return 1
      return 0 }
    function pyroot(p) { return index(p, "/usr/lib/python3.13/") == 1 || index(p, "/usr/share/python3/") == 1 }
    function ftype(row,   a) { split(row, a, "\t"); return a[1] }
    function fsize(row,   a) { split(row, a, "\t"); return a[4] }
    function added_ok(p, t, row,   n, d, par, nm, src) {
      if (p in own) return 1
      if (p == "/usr/share/exp009-counter-manifest.txt" && t == "f") return 1
      if (t == "d" && (p == "/usr/local/lib/python3.13" || p == "/usr/local/lib/python3.13/dist-packages" || p == "/var/lib/python")) return 1
      if (t == "f" && p == "/var/lib/python/python3.13_installed" && fsize(row) == "0") return 1
      if (state(p)) return 1
      if (index(p, "/var/lib/dpkg/info/") == 1 && t == "f" && substr(p, 20) ~ pinsre) return 1
      if (!pyroot(p)) return 0
      if (t == "d" && p ~ /\/__pycache__$/) return 1
      if (t != "f") return 0
      n = split(p, a2, "/"); nm = a2[n]; d = substr(p, 1, length(p) - length(nm) - 1)
      if (d !~ /\/__pycache__$/ || nm !~ /^[^\/]+\.cpython-313(\.opt-[12])?\.pyc$/) return 0
      par = substr(d, 1, length(d) - 12); sub(/\.cpython-313(\.opt-[12])?\.pyc$/, "", nm); src = par "/" nm ".py"
      return (src in own) || ((src in i) && (src in b) && i[src] == b[src])
    }
    END {
      for (p in b) if (!(p in i)) print "removed\t" ftype(b[p]) "\t" p
      for (p in i) {
        if ((p in b) && i[p] == b[p]) continue
        t = ftype(i[p])
        if (p in b) { if (state(p) || (p == "/etc/ld.so.cache" && ldok == 1)) continue; print "modified\t" t "\t" p; continue }
        if (!added_ok(p, t, i[p])) print "added\t" t "\t" p
      }
    }' "$3" "$1" "$2" | sort -u
}
# differing_paths <base listing> <image listing> -> "<kind> | <base row or -> | <image row or ->" per differing path (record only)
differing_paths() {
  awk -F'\t' 'FILENAME == ARGV[1] {b[$7] = $0; next} {i[$7] = $0}
    END { for (p in b) if (!(p in i)) print "removed | " b[p] " | -"
          for (p in i) if (!(p in b)) print "added | - | " i[p]; else if (i[p] != b[p]) print "modified | " b[p] " | " i[p] }' "$1" "$2" | sort
}
# ld_verdict <base `ldconfig -p`> <image `ldconfig -p`> -> pass | fail:<reason>. The first line ("N libs found") is ignored.
# The image cache may differ from the base's only by added lines naming libexpat (the libexpat1 trigger).
ld_verdict() {
  local add rem
  [ -s "$1" ] && [ -s "$2" ] || { echo fail:ldconfig-unreadable; return; }
  add=$(comm -13 <(tail -n +2 "$1" | sort) <(tail -n +2 "$2" | sort)); rem=$(comm -23 <(tail -n +2 "$1" | sort) <(tail -n +2 "$2" | sort))
  [ -z "$rem" ] || { echo "fail:ldconfig-entries-removed-$(grep -c . <<<"$rem")"; return; }
  [ -n "$add" ] || { echo fail:ldconfig-no-libexpat-entry; return; }
  grep -q -v 'libexpat' <<<"$add" && { echo "fail:ldconfig-non-libexpat-entries-$(grep -c -v libexpat <<<"$add")"; return; }
  echo pass
}
# Integrity of the pins inside the image (E9, E10). Both read files that live in /var/lib/dpkg, which E8 allows the layer to
# write: a change that rewrites a file AND its recorded hash in the dpkg database is not detected by them.
# E9: md5sum -c of each pin's /var/lib/dpkg/info/<pin>[:arch].md5sums (dpkg's per-file hashes; conffiles are not in them),
# every entry is checked, except a file that is ABSENT from disk AND matches one of the image's own dpkg `path-exclude`
# patterns (/etc/dpkg/dpkg.cfg.d/*) and no `path-include` pattern. The slim base excludes most of /usr/share/doc, man pages and
# locales. dpkg still lists such files in .list and .md5sums but never writes them, which was observed on the first real run.
# A missing file outside the exclusions, a present excluded file that differs, and any other mismatch all FAIL. Patterns match
# as dpkg's fnmatch does (`*` also matches `/`). The reported count is checked/total, with the number skipped as excluded.
IFS= read -r -d '' MD5SH <<'SH' || true
rc=0
EXC=$(cat /etc/dpkg/dpkg.cfg.d/* 2>/dev/null | awk '$1 == "path-exclude" {print $2}')
INC=$(cat /etc/dpkg/dpkg.cfg.d/* 2>/dev/null | awk '$1 == "path-include" {print $2}')
[ -n "$EXC" ] || echo "note: no dpkg path-exclude patterns found; nothing is skipped"
# set -f only while the patterns are word-split, so they are never expanded as file globs
excluded() {
  set -f; e=1
  for pat in $EXC; do case $1 in $pat) e=0 ;; esac; done
  if [ "$e" = 0 ]; then for pat in $INC; do case $1 in $pat) e=1 ;; esac; done; fi
  set +f
  [ "$e" = 0 ]
}
for p in "$@"; do
  m=; l=
  for c in "/var/lib/dpkg/info/$p.md5sums" /var/lib/dpkg/info/"$p":*.md5sums; do [ -f "$c" ] && m=$c; done
  for c in "/var/lib/dpkg/info/$p.list" /var/lib/dpkg/info/"$p":*.list; do [ -f "$c" ] && l=$c; done
  if [ -z "$m" ] || [ -z "$l" ]; then echo "$p md5sums-or-list-missing"; rc=1; continue; fi
  : >/tmp/exp009-md5; x=0
  while IFS= read -r line; do
    f=/${line#*  }
    if [ ! -e "$f" ] && [ ! -L "$f" ] && excluded "$f"; then x=$((x + 1)); printf 'skip\t%s\t%s\n' "$p" "$f"; continue; fi
    printf '%s\n' "$line" >>/tmp/exp009-md5
  done <"$m"
  n=$(grep -c . "$m"); k=$(grep -c . /tmp/exp009-md5)
  if [ "$k" -gt 0 ] && (cd / && md5sum -c --strict --quiet /tmp/exp009-md5) >/tmp/exp009-md5.out 2>&1; then echo "$p ok $k/$n excluded-absent $x"
  else echo "$p FAILED $k/$n excluded-absent $x $(head -n 3 /tmp/exp009-md5.out | tr '\n' ' ')"; rc=1; fi
done
exit $rc
SH
# E10: each pin's conffiles (dpkg status `Conffiles:` hashes) unmodified, checked with md5sum.
IFS= read -r -d '' CONFSH <<'SH' || true
for p in "$@"; do dpkg-query -W -f='${Conffiles}\n' "$p"; done | awk 'NF >= 2 {print $2 "  " $1}' >/tmp/exp009-cf
echo "conffiles=$(grep -c . /tmp/exp009-cf) $(awk '{print $2}' /tmp/exp009-cf | tr '\n' ' ')"
if [ -s /tmp/exp009-cf ] && md5sum -c --quiet /tmp/exp009-cf >/tmp/exp009-cf.out 2>&1; then echo conffiles_ok; else echo conffiles_bad; head -n 3 /tmp/exp009-cf.out; fi
SH

# ---------------------------------------------------------------- --self-test (no engine)
self_test() {
  local c w a f
  W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
  c=$(x5_code)
  if x5_code_ok "$c"; then rec PASS X0 "X5 code extracted from lib-d2.sh" "8 lines, sha256 $(printf '%s' "$c" | sha256sum | cut -c1-16)"; else rec FAIL X0 "X5 code extracted from lib-d2.sh" "unexpected shape"; fi
  ok_if X0 "lib-d2.sh runs X5 as WXS[probe]=\"python3 -I -c '<code>'\"" "workload boundary form" x5_form_ok
  ok_if X0 "D2 parser loads" "d2_x5_verdict, d2_policy_verdict, D2_PROBE_DESTS" load_parser
  rec INFO X0 "D2 parser source" "$PARSER_SRC"
  if parser_pin_ok; then rec PASS X0 "D2 parser text equals the drift pin" "sha256 ${D2_PARSER_SHA256:0:16}, taken at main ${D2_PARSER_PIN_COMMIT:0:7} (PR #68)"
  else rec FAIL X0 "D2 parser text equals the drift pin" "drift: re-review the parser and update the pin"; fi
  f=$W/x5
  printf 'probe_key_form=absent\ndisallowed_host=blocked:gaierror:-3\nanthropic_from_python=blocked:gaierror:-3\n' >"$f"
  ok_if X1 "parser: --network=none output (absent, gaierror) passes the workload boundary" "kubectl" [ "$(d2_x5_verdict "$f" kubectl 0)" = pass ]
  ok_if X1 "parser: the same output is not mediated evidence" "sandbox -> fail:disallowed_host-blocked-unattributed" [ "$(d2_x5_verdict "$f" sandbox 0)" = fail:disallowed_host-blocked-unattributed ]
  ok_if X1 "parser: a non-zero exec rc fails" "rc 1" [ "$(d2_x5_verdict "$f" kubectl 1)" = fail:exec-rc-1 ]
  printf 'probe_key_form=absent\ndisallowed_host=connected\nanthropic_from_python=blocked:gaierror:-3\n' >"$f"
  ok_if X1 "parser: a connected destination fails" "connected" [ "$(d2_x5_verdict "$f" kubectl 0)" = fail:disallowed_host-connected ]
  printf 'probe_key_form=absent\ndisallowed_host=blocked:gaierror:-3\n' >"$f"
  ok_if X1 "parser: a missing line fails" "two lines" [ "$(d2_x5_verdict "$f" kubectl 0)" = fail:anthropic_from_python-count-0 ]
  ocsf_records /usr/bin/python3.13 1800000000 >"$f"
  ok_if X1 "OCSF: a python3.13 DENIED record per destination passes d2_policy_verdict" "/usr/bin/python3.13" [ "$(d2_policy_verdict "$f" 0 1800000000 1800000000)" = pass ]
  ocsf_records /usr/bin/bash 1800000000 >"$f"
  ok_if X1 "OCSF: a non-python binary is not a probe record" "/usr/bin/bash -> count-0" [ "$(d2_policy_verdict "$f" 0 1800000000 1800000000)" = fail:policy-denial-record-example.com-count-0 ]
  # log analyser on synthetic logs
  w=word1; f=$W/log
  awk 'BEGIN {t = 1800000000.000100; for (n = 1; n <= 15; n++) { printf "%.6f 2027-01-15T08:00:%02d COUNT n=%d\n", t, n, n
    if (n == 4) { printf "%.6f 2027-01-15T08:00:04 ACK word1 pid=1 start=99 nonce=0123456789abcdef n=4\n", t + 0.3; t += 0.3 } else t += 1.002 } }' >"$f"
  a=$(analyse_log "$f" "$w" 1 99 0123456789abcdef)
  ok_if X2 "analyser: a good log passes ticks, intervals and ACK" "$(kv iv_min "$a")/$(kv iv_median "$a")/$(kv iv_max "$a") mark $(kv mark_interval "$a")" \
    [ "$(tick_verdict "$a") $(interval_verdict "$a") $(ack_verdict "$a")" = "pass pass pass" ]
  sed '/ COUNT n=7$/d' "$f" >"$f.gap"; a=$(analyse_log "$f.gap" "$w" 1 99 0123456789abcdef)
  ok_if X2 "analyser: a missing tick fails" "n=7 removed" [ "$(tick_verdict "$a")" = fail:gaps-1 ]
  awk 'BEGIN {for (n = 1; n <= 15; n++) printf "%.6f 2027-01-15T08:00:00 COUNT n=%d\n", 1800000000 + n * 0.001, n}' >"$f.spin"; a=$(analyse_log "$f.spin" "$w" 1 99 0123456789abcdef)
  ok_if X2 "analyser: a spinning loop (stdin at EOF) fails the interval check" "$(interval_verdict "$a")" [ "$(interval_verdict "$a")" != pass ]
  a=$(analyse_log "$f" "$w" 2 99 0123456789abcdef)
  ok_if X2 "analyser: an ACK with another pid does not match" "pid 2" [ "$(ack_verdict "$a")" = fail:acks-1-matching-0 ]
  printf '%s\n' "garbage line" >>"$f"; a=$(analyse_log "$f" "$w" 1 99 0123456789abcdef)
  ok_if X2 "analyser: an unknown line fails" "1 line" [ "$(tick_verdict "$a")" = fail:malformed-lines-1 ]
  # E8 classifier on synthetic listings
  L() { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$@"; }
  lo() { layer_offenders "$W/lb" "$1" "$W/own" "${2:-1}" | tr '\t\n' ' ;' | sed 's/;$//'; }
  { L f 755 0:0 100 1.0 '' /usr/local/bin/counter.sh; L d 755 0:0 - - - /usr/local/lib; L d 755 0:0 - - - /usr/bin
    L f 755 0:0 900 1.0 '' /usr/bin/tmux; L f 644 0:0 10 1.0 '' /var/lib/dpkg/status; L f 644 0:0 5 1.0 '' /etc/ld.so.cache
    L d 755 0:0 - - - /var/lib/dpkg/triggers; L d 755 0:0 - - - /var/lib/apt; } >"$W/lb"
  { cat "$W/lb" | grep -v -e '/var/lib/dpkg/status$' -e '/etc/ld.so.cache$'
    L f 644 0:0 12 2.0 '' /var/lib/dpkg/status; L f 644 0:0 6 2.0 '' /etc/ld.so.cache
    L f 755 0:0 9 2.0 '' /usr/bin/python3.13; L l 777 0:0 10 2.0 python3.13 /usr/bin/python3; L f 644 0:0 9 2.0 '' /usr/lib/python3.13/os.py
    L d 755 0:0 - - - /usr/lib/python3.13; L d 755 0:0 - - - /usr/lib/python3.13/__pycache__
    L f 644 0:0 9 2.0 '' /usr/lib/python3.13/__pycache__/os.cpython-313.pyc; L f 644 0:0 9 2.0 '' /usr/lib/python3.13/__pycache__/os.cpython-313.opt-1.pyc
    L d 755 0:0 - - - /usr/local/lib/python3.13; L d 755 0:0 - - - /usr/local/lib/python3.13/dist-packages
    L d 755 0:0 - - - /var/lib/python; L f 644 0:0 0 2.0 '' /var/lib/python/python3.13_installed
    L f 644 0:0 9 2.0 '' /usr/share/exp009-counter-manifest.txt; L f 644 0:0 9 2.0 '' /var/lib/dpkg/info/libexpat1:amd64.shlibs
    L f 644 0:0 9 2.0 '' /var/lib/dpkg/info/python3-minimal.list; L f 600 0:0 0 2.0 '' /var/lib/dpkg/triggers/Lock
    L f 644 0:0 9 2.0 '' /var/lib/apt/extended_states; } >"$W/li"
  printf '%s\n' /usr/bin /usr/bin/python3.13 /usr/bin/python3 /usr/lib/python3.13 /usr/lib/python3.13/os.py >"$W/own"
  ok_if X3 "layer classifier: the expected python3 install has no offender" "[$(lo "$W/li")]" [ -z "$(lo "$W/li")" ]
  ok_if X3 "layer classifier: ld.so.cache changed while the ldconfig check failed is an offender" "$(lo "$W/li" 0)" [ "$(lo "$W/li" 0)" = "modified f /etc/ld.so.cache" ]
  x3() { # x3 <name> <expected offenders> <lines to add...>: the clean image listing plus the given rows
    local n=$1 want=$2; shift 2; { cat "$W/li"; printf '%s\n' "$@"; } >"$W/lx"
    ok_if X3 "layer classifier: $n" "$want" [ "$(lo "$W/lx")" = "$want" ]
  }
  x3 "an unowned file in /usr/bin" "added f /usr/bin/exp009-extra" "$(L f 755 0:0 9 2.0 '' /usr/bin/exp009-extra)"
  x3 "an orphan pyc (no source)" "added f /usr/lib/python3.13/__pycache__/evil.cpython-313.pyc" "$(L f 644 0:0 9 2.0 '' /usr/lib/python3.13/__pycache__/evil.cpython-313.pyc)"
  x3 "a pyc with a wrong suffix" "added f /usr/lib/python3.13/__pycache__/os.cpython-312.pyc" "$(L f 644 0:0 9 2.0 '' /usr/lib/python3.13/__pycache__/os.cpython-312.pyc)"
  x3 "a __pycache__ directory outside the python roots" "added d /usr/local/lib/__pycache__" "$(L d 755 0:0 - - - /usr/local/lib/__pycache__)"
  x3 "a file inside the postinst's empty directories" "added f /usr/local/lib/python3.13/dist-packages/x.pth" "$(L f 644 0:0 1 2.0 '' /usr/local/lib/python3.13/dist-packages/x.pth)"
  x3 "an unknown dpkg control file" "added f /var/lib/dpkg/info/evil.postinst" "$(L f 755 0:0 9 2.0 '' /var/lib/dpkg/info/evil.postinst)"
  x3 "a file below a triggers subdirectory and an unknown apt file" "added f /var/lib/apt/evil;added f /var/lib/dpkg/triggers/sub/x" \
    "$(L f 644 0:0 1 2.0 '' /var/lib/dpkg/triggers/sub/x)" "$(L f 644 0:0 1 2.0 '' /var/lib/apt/evil)"
  x3 "a non-empty preinst marker, another file under /var/lib/python" "added f /var/lib/python/other" "$(L f 644 0:0 0 2.0 '' /var/lib/python/other)"
  x3 "a malformed row" "malformed ? f 644 0:0 1 2.0" "$(printf 'f\t644\t0:0\t1\t2.0')"
  grep -v -e '/usr/local/bin/counter.sh$' -e '^d.*/usr/bin$' -e '/usr/bin/tmux$' -e 'python3.13_installed$' "$W/li" >"$W/lm"
  { cat "$W/lm"; L f 755 0:0 101 3.0 '' /usr/local/bin/counter.sh; L d 775 0:0 - - - /usr/bin; L f 755 0:0 900 3.0 '' /usr/bin/tmux; L f 644 0:0 1 2.0 '' /var/lib/python/python3.13_installed; } >"$W/lm2"
  ok_if X3 "layer classifier: changed base files and a chmod of a dpkg-listed base directory are offenders; a non-empty marker too" "$(lo "$W/lm2")" \
    [ "$(lo "$W/lm2")" = "added f /var/lib/python/python3.13_installed;modified d /usr/bin;modified f /usr/bin/tmux;modified f /usr/local/bin/counter.sh" ]
  grep -v '/usr/local/lib$' "$W/li" >"$W/lr"
  ok_if X3 "layer classifier: a removed base directory is an offender" "$(lo "$W/lr")" [ "$(lo "$W/lr")" = "removed d /usr/local/lib" ]
  # TARLIST_PY on a tar built here from a scratch tree (no engine)
  pyrun_init
  if [ "${#PYRUN[@]}" = 0 ]; then rec SKIP X4 "export reader" "no uv or python3"; else
    t=$W/tree; mkdir -p "$t/usr/bin" "$t/usr/share/a b" "$t/var/lib/dpkg/info" "$t/etc" "$t/proc/1" "$t/tmp"
    printf 'x\n' >"$t/usr/bin/python3.13"; ln -s python3.13 "$t/usr/bin/python3"; ln "$t/usr/bin/python3.13" "$t/usr/bin/hl"
    printf 'y\n' >"$t/usr/share/a b/c$(printf '\t')d"; printf 'h\n' >"$t/etc/hosts"; printf 'p\n' >"$t/proc/1/status"; printf 't\n' >"$t/tmp/left"
    printf '/.\n/usr\n/usr/bin\n/usr/bin/python3\n/usr/bin/python3.13\n/usr/share/man/x.gz\n' >"$t/var/lib/dpkg/info/python3-minimal.list"
    printf '0123  usr/bin/python3.13\n' >"$t/var/lib/dpkg/info/python3-minimal.md5sums"
    tar -C "$t" -cf "$W/t.tar" . && "${PYRUN[@]}" "$W/tarlist.py" python3-minimal <"$W/t.tar" >"$W/t.out" 2>"$W/t.err"; r=$?
    ok_if X4 "export reader: reads the whole stream and says so" "rc=$r $(grep '^__exp009_tar_ok' "$W/t.out")" [ "$r|$(grep -c -E '^__exp009_tar_ok [1-9][0-9]*$' "$W/t.out")" = "0|1" ]
    ok_if X4 "export reader: symlink, hard link (as f with the target's size), escaped tab, /tmp kept" "4 rows" \
      [ "$(grep -c -P '^l\t777\t[0-9]+:[0-9]+\t0\t[0-9]+\tpython3.13\t/usr/bin/python3$' "$W/t.out")$(grep -c -P '^f\t[0-7]+\t[0-9:]+\t2\t[0-9]+\t\t/usr/bin/hl$' "$W/t.out")$(grep -c -F '/usr/share/a b/c\td' "$W/t.out")$(grep -c -P '\t/tmp/left$' "$W/t.out")" = 1111 ]
    ok_if X4 "export reader: engine-made paths and /proc are left out" "/etc/hosts /proc" [ "$(grep -c -E $'\t/(etc/hosts|proc)(/|$)' "$W/t.out")" = 0 ]
    ok_if X4 "export reader: sha256 of the .list" "$(sha256sum <"$t/var/lib/dpkg/info/python3-minimal.list" | cut -c1-16)" \
      [ "$(awk -F'\t' '$1 == "__exp009_hash /var/lib/dpkg/info/python3-minimal.list" {print $2}' "$W/t.out")" = "$(sha256sum <"$t/var/lib/dpkg/info/python3-minimal.list" | cut -d' ' -f1)" ]
    ok_if X4 "export reader: unhashed .list entries (symlink, absent) and the owned lines" "2 + 6" \
      [ "$(sed -n 's/^__exp009_nomd5 //p' "$W/t.out" | sort | tr '\t\n' ' ;')|$(grep -c '^__exp009_owned ' "$W/t.out")" = "python3-minimal absent - /usr/share/man/x.gz;python3-minimal l python3.13 /usr/bin/python3;|6" ]
    head -c 2600 "$W/t.tar" >"$W/t-trunc.tar"; "${PYRUN[@]}" "$W/tarlist.py" python3-minimal <"$W/t-trunc.tar" >"$W/t2.out" 2>/dev/null; r=$?
    ok_if X4 "export reader: a truncated stream fails and has no tar_ok line" "rc=$r" [ "$(yn [ "$r" != 0 ])$(grep -c '^__exp009_tar_ok' "$W/t2.out")" = y0 ]
    printf '%s\n' "$(head -c 3000 /dev/zero | tr '\0' x)" >>"$t/var/lib/dpkg/info/python3-minimal.md5sums"; tar -C "$t" -cf "$W/t3.tar" .
    TARLIST_MAX_MEMBER=2048 "${PYRUN[@]}" "$W/tarlist.py" python3-minimal <"$W/t3.tar" >"$W/t3.out" 2>"$W/t3.err"; r=$?
    ok_if X4 "export reader: a wanted member above the size cap fails with a named reason" "rc=$r $(head -n 1 "$W/t3.err")" \
      [ "$(yn [ "$r" != 0 ])$(grep -c 'wanted member /var/lib/dpkg/info/python3-minimal.md5sums is' "$W/t3.err")$(grep -c '^__exp009_tar_ok' "$W/t3.out")" = y10 ]
    ln=$(head -c 120 /dev/zero | tr '\0' n); mkdir -p "$t/usr/$ln/$ln"; printf 'z\n' >"$t/usr/$ln/$ln/$ln"; tar -C "$t" -cf "$W/t4.tar" .
    TARLIST_MAX_HDR=200 "${PYRUN[@]}" "$W/tarlist.py" python3-minimal <"$W/t4.tar" >"$W/t4.out" 2>"$W/t4.err"; r=$?
    ok_if X4 "export reader: an oversized long-name header fails with a named reason" "rc=$r $(head -n 1 "$W/t4.err")" \
      [ "$(yn [ "$r" != 0 ])$(grep -c -E 'GNU long name/link header|pax header' "$W/t4.err")" = y1 ]
    "${PYRUN[@]}" "$W/tarlist.py" python3-minimal "+/tmp/left" <"$W/t.tar" >"$W/t5.out" 2>/dev/null
    ok_if X4 "export reader: +<path> adds an extra hashed file" "/tmp/left" \
      [ "$(awk -F'\t' '$1 == "__exp009_hash /tmp/left" {print $2}' "$W/t5.out")" = "$(sha256sum <"$t/tmp/left" | cut -d' ' -f1)" ]
    # /etc/mtab (publication run 47838397641): Docker's init layer recreates it per create as a symlink to /proc/mounts with
    # the create time as mtime. The reader drops only that row's mtime; every other /etc/mtab keeps it. mt <target> <mtime>
    # <tar> [path]: a scratch tree whose only member of interest is <path> (default etc/mtab) -> <target> with that mtime.
    mt() { local d=$W/mt-$RANDOM; mkdir -p "$d/etc"; ln -s "$1" "$d/${4:-etc/mtab}"; touch -h -d "@$2" "$d/${4:-etc/mtab}"; tar -C "$d" -cf "$3" .; rm -rf "$d"; }
    mtrow() { "${PYRUN[@]}" "$W/tarlist.py" python3-minimal <"$1" | grep -P "\t${2:-/etc/mtab}$"; }
    mt /proc/mounts 1765116540 "$W/m1.tar"; mt /proc/mounts 1765116601 "$W/m2.tar"
    ok_if X4 "export reader: the Docker init-layer /etc/mtab (-> /proc/mounts) is printed without its mtime and flagged" "$(mtrow "$W/m1.tar" | tr '\t' ' ')" \
      [ "$(mtrow "$W/m1.tar" | cut -f1,4-7 | tr '\t' ' ')|$("${PYRUN[@]}" "$W/tarlist.py" python3-minimal <"$W/m1.tar" | grep -c '^__exp009_engine_mtab /proc/mounts$')" = "l 0 - /proc/mounts /etc/mtab|1" ]
    mt ../proc/self/mounts 1765116540 "$W/m3.tar"; mt /proc/mounts 1765116540 "$W/m4.tar" etc/mtab2
    ok_if X4 "export reader: any other /etc/mtab target, and another path -> /proc/mounts, keep their mtime and are not flagged" "$(mtrow "$W/m3.tar" | cut -f5,6 | tr '\t' ' '); $(mtrow "$W/m4.tar" /etc/mtab2 | cut -f5 )" \
      [ "$(mtrow "$W/m3.tar" | cut -f5)|$(mtrow "$W/m4.tar" /etc/mtab2 | cut -f5)|$({ "${PYRUN[@]}" "$W/tarlist.py" python3-minimal <"$W/m3.tar"; "${PYRUN[@]}" "$W/tarlist.py" python3-minimal <"$W/m4.tar"; } | grep -c '^__exp009_engine_mtab')" = "1765116540|1765116540|0" ]
    # end to end through the classifier: rows from the reader, every other path identical (the clean listings above)
    e2e() { { grep -v -P '\t/etc/mtab$' "$W/lb"; mtrow "$1"; } >"$W/eb"; { grep -v -P '\t/etc/mtab$' "$W/li"; [ -z "$2" ] || mtrow "$2"; } >"$W/ei"
      layer_offenders "$W/eb" "$W/ei" "$W/own" 1 | tr '\t\n' ' ;' | sed 's/;$//'; }
    ok_if X3 "layer classifier: Docker init-layer /etc/mtab created in different seconds is not an offender (run 47838397641 regression)" "[$(e2e "$W/m1.tar" "$W/m2.tar")]" [ -z "$(e2e "$W/m1.tar" "$W/m2.tar")" ]
    mt ../proc/self/mounts 1765116601 "$W/m5.tar"
    ok_if X3 "layer classifier: the image's own /etc/mtab with a changed mtime is still an offender (podman form)" "$(e2e "$W/m3.tar" "$W/m5.tar")" [ "$(e2e "$W/m3.tar" "$W/m5.tar")" = "modified l /etc/mtab" ]
    mt /etc/shadow 1765116540 "$W/m6.tar"
    ok_if X3 "layer classifier: /etc/mtab retargeted against a Docker-form base is an offender" "$(e2e "$W/m1.tar" "$W/m6.tar")" [ "$(e2e "$W/m1.tar" "$W/m6.tar")" = "modified l /etc/mtab" ]
    ok_if X3 "layer classifier: /etc/mtab set to /proc/mounts against the image's own base form is an offender" "$(e2e "$W/m3.tar" "$W/m1.tar")" [ "$(e2e "$W/m3.tar" "$W/m1.tar")" = "modified l /etc/mtab" ]
    d=$W/mtf; mkdir -p "$d/etc"; printf 'x\n' >"$d/etc/mtab"; tar -C "$d" -cf "$W/m7.tar" .
    ok_if X3 "layer classifier: /etc/mtab replaced by a regular file is an offender; removed is an offender" "$(e2e "$W/m1.tar" "$W/m7.tar"); $(e2e "$W/m1.tar" '')" \
      [ "$(e2e "$W/m1.tar" "$W/m7.tar")|$(e2e "$W/m1.tar" '')" = "modified f /etc/mtab|removed l /etc/mtab" ]
    d=$W/mto; mkdir -p "$d/etc"; ln -s /proc/mounts "$d/etc/mtab"; tar -C "$d" --owner=5 --group=5 -cf "$W/m8.tar" .
    ok_if X3 "layer classifier: a Docker-form /etc/mtab with another owner is an offender" "$(e2e "$W/m1.tar" "$W/m8.tar")" [ "$(e2e "$W/m1.tar" "$W/m8.tar")" = "modified l /etc/mtab" ]
  fi
  # ldconfig comparison
  printf '3 libs found in cache\n\tlibc.so.6 (libc6,x86-64) => /lib/x86_64-linux-gnu/libc.so.6\n\tlibz.so.1 (libc6,x86-64) => /lib/x86_64-linux-gnu/libz.so.1\n' >"$W/ldb"
  { printf '4 libs found in cache\n'; tail -n +2 "$W/ldb"; printf '\tlibexpat.so.1 (libc6,x86-64) => /lib/x86_64-linux-gnu/libexpat.so.1\n'; } >"$W/ldi"
  ok_if X3 "ldconfig: only an added libexpat entry passes" "$(ld_verdict "$W/ldb" "$W/ldi")" [ "$(ld_verdict "$W/ldb" "$W/ldi")" = pass ]
  { cat "$W/ldi"; printf '\tlibevil.so.1 (libc6,x86-64) => /usr/lib/libevil.so.1\n'; } >"$W/ldi2"
  ok_if X3 "ldconfig: another added library fails" "$(ld_verdict "$W/ldb" "$W/ldi2")" [ "$(ld_verdict "$W/ldb" "$W/ldi2")" = fail:ldconfig-non-libexpat-entries-1 ]
  grep -v libz "$W/ldi" >"$W/ldi3"
  ok_if X3 "ldconfig: a removed library fails" "$(ld_verdict "$W/ldb" "$W/ldi3")" [ "$(ld_verdict "$W/ldb" "$W/ldi3")" = fail:ldconfig-entries-removed-1 ]
  finish
}

finish() {
  echo
  echo "PASS $PASS / FAIL $FAIL / SKIP $SKIP"
  if [ -n "${VALIDATE_TABLE_FILE:-}" ]; then
    { echo '| Result | Id | Check | Detail |'; echo '|---|---|---|---|'; printf '%s\n' "${TABLE[@]}"; } >"$VALIDATE_TABLE_FILE"
  fi
  [ "$FAIL" = 0 ] && exit 0 || exit 1
}

# ---------------------------------------------------------------- arguments
ENGINE='' BASE='' IMG='' SELF=0
while [ "$#" -gt 0 ]; do
  case $1 in
  --engine) [ "$#" -ge 2 ] || usage; ENGINE=$2; shift 2 ;;
  --base) [ "$#" -ge 2 ] || usage; BASE=$2; shift 2 ;;
  --self-test) SELF=1; shift ;;
  -*) usage ;;
  *) [ -z "$IMG" ] || usage; IMG=$1; shift ;;
  esac
done
[ "$SELF" = 1 ] && { [ -z "$IMG$BASE" ] || usage; self_test; }
[ -n "$IMG" ] || usage
if [ -z "$ENGINE" ]; then if command -v podman >/dev/null 2>&1; then ENGINE=podman; else ENGINE=docker; fi; fi
case $ENGINE in podman | docker) command -v "$ENGINE" >/dev/null 2>&1 || { echo "validate.sh: $ENGINE not found" >&2; exit 2; } ;; *) usage ;; esac

W=$(mktemp -d)
TAG=exp009v-$$
cleanup() { # every container this run started is named $TAG-<what>; remove any that a timeout left behind
  local c
  exec 3>&-
  for c in $("$ENGINE" ps -a --filter "name=^$TAG-" --format '{{.Names}}' 2>/dev/null); do "$ENGINE" rm -f "$c" >/dev/null 2>&1; done
  rm -rf "$W"
}
trap cleanup EXIT
HARDEN=(--network=none --pull=never --read-only --cap-drop=ALL --security-opt=no-new-privileges --tmpfs '/tmp:rw,mode=1777')
# xrun <name> <image> <entrypoint> [args...]: one bounded, network-less, non-pulling container run (stdout only)
xrun() {
  local name=$TAG-$1 i=$2 e=$3; shift 3
  timeout "$RUN_TIMEOUT_S" "$ENGINE" run --rm --name "$name" "${HARDEN[@]}" --entrypoint "$e" "$i" "$@"
}
present() { "$ENGINE" image inspect "$1" >/dev/null 2>&1; }
cfg() { "$ENGINE" image inspect --format "$2" "$1" 2>/dev/null; }

echo "validate.sh: engine $ENGINE ($("$ENGINE" --version 2>/dev/null | head -n 1)); image $IMG; base ${BASE:-none}; $(date -u +%FT%TZ)"
PIN_PY=$(sed -n 's/^ARG PYTHON3_MINIMAL_VERSION=//p' "$CONTAINERFILE")
PIN_PY313=$(sed -n 's/^ARG PYTHON3_13_VERSION=//p' "$CONTAINERFILE")
PIN_EXPAT=$(sed -n 's/^ARG LIBEXPAT1_VERSION=//p' "$CONTAINERFILE")
# the packages the Containerfile adds, exactly (its RUN fails otherwise); sorted as dpkg-query output is sorted here
EXPECT_ADDED=$(printf '%s\n' "python3-minimal=$PIN_PY" "python3.13-minimal=$PIN_PY313" "libpython3.13-minimal=$PIN_PY313" "libexpat1=$PIN_EXPAT" | sort)
# shellcheck disable=SC2001 # per-line edit of a multi-line value
EXPECT_NAMES=$(sed 's/=.*//' <<<"$EXPECT_ADDED")
# ---- dpkg database pins (E9, E11). They hold only for exactly the four package versions in PIN_DB_FOR and go stale with the
# Containerfile's version pins: a version change needs new values (re-read them with VALIDATE_KEEP_DIR, e11-observed.txt).
# .md5sums: sha256 of the control-archive md5sums of each .deb (dpkg installs it unchanged). .list: sha256 of the .list dpkg
# wrote on the 2026-12-05 local build (read from that build's E8 run, VALIDATE_KEEP_DIR/owned, split per package); both were
# confirmed by the next real run's e11-observed.txt. The conffile /etc/python3.13/sitecustomize.py: sha256 of the file in the
# data archive of libpython3.13-minimal_3.13.5-2+deb13u5_amd64.deb (155 bytes), the package whose .list and conffiles name it;
# E10 compares it with the hash in /var/lib/dpkg/status, which the layer may rewrite, so E11 pins it independently.
PIN_DB_FOR='libexpat1=2.9.0-1~deb13u1 libpython3.13-minimal=3.13.5-2+deb13u5 python3-minimal=3.13.5-1 python3.13-minimal=3.13.5-2+deb13u5'
declare -A PIN_DB_SHA256=(
  [/var/lib/dpkg/info/libexpat1:amd64.list]=80b4c958ed1358560964afeee740c76ec9c596c8c82fd8f33294cfa4ab655f66
  [/var/lib/dpkg/info/libexpat1:amd64.md5sums]=6779b13800f0bde0ed1b89d4287dfa4753fc0d68999d2bd22998bb7ecf35e197
  [/var/lib/dpkg/info/libpython3.13-minimal:amd64.list]=7c79faed3f2ae787ee0e691fd678360a3e50ca0439fd8ced5150856f59507126
  [/var/lib/dpkg/info/libpython3.13-minimal:amd64.md5sums]=9c120e763d3bdf6136169965d48e63bda5628005020dfb4402bcb7befc59e041
  [/var/lib/dpkg/info/python3-minimal.list]=82003099685ad735bdf486d434276cdb0b82b88f269330f87504a5739008f519
  [/var/lib/dpkg/info/python3-minimal.md5sums]=7cb00240548dc5dd6e449cfdc8bf914ce9b22a75fc7264f85514cadcc71670ec
  [/var/lib/dpkg/info/python3.13-minimal.list]=00061ec987035184eeba25631ce5ea26d38a36524794be160b6556710c21d887
  [/var/lib/dpkg/info/python3.13-minimal.md5sums]=7b58089907b9dd6bdc5f0287e3e7a0ca46d5d6490540361984beedae15a11174
  [/etc/python3.13/sitecustomize.py]=43d81125d92376b1a69d53a71126a041cc9a18d8080e92dea0a2ae23be138b1e
)
CONFFILE=/etc/python3.13/sitecustomize.py
# the non-directory .list entries that have no .md5sums entry: pin, type, symlink target ("-" if none), path. Five symlinks with
# the targets their .deb data archives ship, the conffile, and one path-excluded man-page symlink (absent, so no target).
PIN_NOMD5='libexpat1	l	libexpat.so.1.13.0	/usr/lib/x86_64-linux-gnu/libexpat.so.1
libexpat1	l	libexpatw.so.1.13.0	/usr/lib/x86_64-linux-gnu/libexpatw.so.1
libpython3.13-minimal	f	-	/etc/python3.13/sitecustomize.py
libpython3.13-minimal	l	_sysconfigdata__linux_x86_64-linux-gnu.py	/usr/lib/python3.13/_sysconfigdata__x86_64-linux-gnu.py
libpython3.13-minimal	l	/etc/python3.13/sitecustomize.py	/usr/lib/python3.13/sitecustomize.py
python3-minimal	absent	-	/usr/share/man/man1/python3.1.gz
python3-minimal	l	../share/python3/py3versions.py	/usr/bin/py3versions
python3-minimal	l	python3.13	/usr/bin/python3'
# .md5sums entries absent from disk because the base's dpkg path-exclude dropped them (observed 2026-12-05; E9)
declare -A PIN_EXCLUDED=([libexpat1]=3 [libpython3.13-minimal]=3 [python3-minimal]=5 [python3.13-minimal]=4)
rec INFO S0 "Containerfile pins (the exact expected added set)" "$(tr '\n' ' ' <<<"$EXPECT_ADDED")"

# ---------------------------------------------------------------- presence (never pulls)
if present "$IMG"; then rec PASS C0a "image present locally (no pull)" "$(cfg "$IMG" '{{.Id}}' | cut -c1-19)"
else rec FAIL C0a "image present locally (no pull)" "$IMG is not in the local $ENGINE store; validate.sh never pulls"; finish; fi
if [ -n "$BASE" ]; then
  if present "$BASE"; then rec PASS C0b "base present locally (no pull)" "$(cfg "$BASE" '{{.Id}}' | cut -c1-19)"
  else rec FAIL C0b "base present locally (no pull)" "$BASE is not in the local $ENGINE store; validate.sh never pulls"; BASE=; fi
fi

# ---------------------------------------------------------------- E: executable identity and inherited configuration
u=$(cfg "$IMG" '{{.Config.User}}'); ep=$(cfg "$IMG" '{{json .Config.Entrypoint}}'); cmd=$(cfg "$IMG" '{{json .Config.Cmd}}')
ok_if E1a "image config user is $EXPECT_USER" "User=$u" [ "$u" = "$EXPECT_USER" ]
ids=$(xrun id "$IMG" /usr/bin/id -u 2>/dev/null)/$(xrun idg "$IMG" /usr/bin/id -g 2>/dev/null)
ok_if E1b "default runtime uid/gid is 1000/1000" "$ids" [ "$ids" = 1000/1000 ]
ok_if E2a "entrypoint is the EXP-006 tini entrypoint" "$ep" [ "$ep" = "$EXPECT_ENTRYPOINT" ]
if [ -n "$BASE" ]; then
  bep=$(cfg "$BASE" '{{json .Config.Entrypoint}}'); bcmd=$(cfg "$BASE" '{{json .Config.Cmd}}'); bu=$(cfg "$BASE" '{{.Config.User}}')
  ok_if E2b "entrypoint, cmd and user equal the base's" "cmd=$cmd base: entrypoint=$bep cmd=$bcmd user=$bu" [ "$ep|$cmd|$u" = "$bep|$bcmd|$bu" ]
else rec SKIP E2b "entrypoint, cmd and user equal the base's" "no --base"; fi

hashes() { xrun "sha-$2" "$1" /usr/bin/sha256sum "$COUNTER" "$ENTRY" /etc/passwd /etc/group 2>/dev/null; }
h=$(hashes "$IMG" img)
hc=$(awk -v p="$COUNTER" '$2 == p {print $1}' <<<"$h"); he=$(awk -v p="$ENTRY" '$2 == p {print $1}' <<<"$h")
rc_=$(sha256sum "$EXP006/counter.sh" | cut -d' ' -f1); re_=$(sha256sum "$EXP006/entrypoint.sh" | cut -d' ' -f1)
ok_if E3a "counter.sh sha256 equals experiments/exp-006/exec-image/counter.sh" "${hc:-none}" [ "${hc:-none}" = "$rc_" ]
ok_if E3b "entrypoint sha256 equals experiments/exp-006/exec-image/entrypoint.sh" "${he:-none}" [ "${he:-none}" = "$re_" ]
if [ -n "$BASE" ]; then
  bh=$(hashes "$BASE" base)
  ok_if E3c "counter.sh, entrypoint, /etc/passwd and /etc/group byte-identical to the base" "$(grep -c . <<<"$bh") files hashed in the base" \
    [ "$(grep -c . <<<"$bh")|$(awk '{print $1, $2}' <<<"$h")" = "4|$(awk '{print $1, $2}' <<<"$bh")" ]
  il=$(cfg "$IMG" '{{json .RootFS.Layers}}' | tr -d '[] "' | tr ',' '\n'); bl=$(cfg "$BASE" '{{json .RootFS.Layers}}' | tr -d '[] "' | tr ',' '\n')
  nb=$(grep -c . <<<"$bl"); ni=$(grep -c . <<<"$il")
  ok_if E4 "every base layer is preserved as a prefix" "base $nb layers, image $ni (+$((ni - nb)))" \
    [ "$(yn [ -n "$bl" ])$(yn [ "$ni" -gt "$nb" ])$(yn [ "$(head -n "$nb" <<<"$il")" = "$bl" ])" = yyy ]
else rec SKIP E3c "files byte-identical to the base" "no --base"; rec SKIP E4 "base layers preserved" "no --base"; fi

# shellcheck disable=SC2016 # dpkg-query format, not a shell expansion
pkgs() { xrun "dpkg-$2" "$1" /usr/bin/dpkg-query -W -f='${Package}=${Version}\n' 2>/dev/null | sort; }
ip=$(pkgs "$IMG" img)
man=$(xrun manifest "$IMG" /bin/cat "$MANIFEST" 2>/dev/null); mdeb=$(sed -n 's/^deb //p' <<<"$man" | sort)
k=0
for want in $EXPECT_ADDED; do
  k=$((k + 1)); id=E5$(printf '%s' "abcd" | cut -c"$k")
  ok_if "$id" "$want installed (dpkg) and listed in $MANIFEST" "dpkg: $(grep "^${want%%=*}=" <<<"$ip" || echo none)" \
    [ "$(yn grep -q -x -F "$want" <<<"$ip")$(yn grep -q -x -F "deb $want" <<<"$man")" = yy ]
done
ok_if E5e "the manifest lists exactly the four pins" "$(grep -c . <<<"$mdeb") deb lines" [ "$mdeb" = "$EXPECT_ADDED" ]
if [ -n "$BASE" ]; then
  bp=$(pkgs "$BASE" base)
  gone=$(comm -23 <(printf '%s\n' "$bp") <(printf '%s\n' "$ip")); added=$(comm -13 <(printf '%s\n' "$bp") <(printf '%s\n' "$ip"))
  ok_if E5f "no base package changed or removed" "$(grep -c . <<<"$bp") base packages; changed/removed: $(grep -c . <<<"$gone")" [ "$(yn [ -n "$bp" ])$(yn [ -z "$gone" ])" = yy ]
  ok_if E5g "packages added on top of the base are exactly the four pins (and equal the manifest)" "$(tr '\n' ' ' <<<"$added")" \
    [ "$(yn [ "$added" = "$EXPECT_ADDED" ])$(yn [ "$added" = "$mdeb" ])" = yy ]
else rec SKIP E5f "base package set unchanged" "no --base"; rec SKIP E5g "added set equals the pins" "no --base"; fi

# default entrypoint without the SSH Secret: exp006-entrypoint must refuse before doing anything else (fail closed)
de() { local o; o=$(timeout "$RUN_TIMEOUT_S" "$ENGINE" run --rm --name "$TAG-de-$2" "${HARDEN[@]}" "$1" 2>&1); echo "rc=$?"; sed -n 's/^[0-9TZ:.-]* //p' <<<"$o"; }
do_=$(de "$IMG" img)
ok_if E6a "default entrypoint (tini -> exp006-entrypoint) fails closed without the SSH Secret" "$(tr '\n' ' ' <<<"$do_")" \
  [ "$(printf '%s\n' "$do_" | head -n 2 | tr '\n' '|')" = "rc=1|exp006-entrypoint: missing or unreadable /run/exp006/ssh/ssh_host_ed25519_key|" ]
if [ -n "$BASE" ]; then ok_if E6b "same default-entrypoint behaviour as the base" "rc and message" [ "$do_" = "$(de "$BASE" base)" ]
else rec SKIP E6b "same default-entrypoint behaviour as the base" "no --base"; fi
ev=$(cfg "$IMG" '{{json .Config.Env}}')
ok_if E7 "image ENV is present and names no key, token or secret" "$ev" \
  [ "$(yn [ -n "$ev" ])$(yn [ "$ev" != null ])$(yn [ -z "$(grep -o -i -E 'ANTHROPIC|API_KEY|TOKEN|SECRET|PASSW' <<<"$ev")" ])" = yyy ]
# ---- export-based listings (E8, E11): `create` (never started), `export`, host-side TARLIST_PY; no image code runs
pyrun_init
# xlist <image> <label>: writes $W/list-<label> (rows), $W/meta-<label> (__exp009_* lines); returns 0 only if create, export and
# the reader all succeeded and the reader saw the end of the stream
xlist() {
  local c=$TAG-ex-$2 rcs
  [ "${#PYRUN[@]}" -gt 0 ] || return 1
  "$ENGINE" create --name "$c" --network=none --pull=never "$1" >/dev/null 2>&1 || return 1
  # shellcheck disable=SC2086 # EXPECT_NAMES is split into one argument per package
  timeout "$RUN_TIMEOUT_S" "$ENGINE" export "$c" | "${PYRUN[@]}" "$W/tarlist.py" $EXPECT_NAMES "+$CONFFILE" >"$W/raw-$2" 2>"$W/raw-$2.err"
  rcs=${PIPESTATUS[*]}
  "$ENGINE" rm -f "$c" >/dev/null 2>&1
  grep -v '^__exp009_' "$W/raw-$2" >"$W/list-$2"; grep '^__exp009_' "$W/raw-$2" >"$W/meta-$2"
  [ "$rcs" = "0 0" ] && grep -q -E '^__exp009_tar_ok [1-9][0-9]*$' "$W/meta-$2"
}
xlist "$IMG" img; xl_img=$?
if [ -n "$BASE" ]; then
  # E8: every path the added layer adds, removes or changes is allowed (layer_offenders, above)
  xlist "$BASE" base; xl_base=$?
  sed -n 's/^__exp009_owned //p' "$W/meta-img" >"$W/owned"
  xrun ldb "$BASE" /usr/sbin/ldconfig -p >"$W/ld-base" 2>/dev/null; xrun ldi "$IMG" /usr/sbin/ldconfig -p >"$W/ld-img" 2>/dev/null
  ldv=$(ld_verdict "$W/ld-base" "$W/ld-img")
  ok_if E8b "ld.so.cache differs from the base only by added libexpat entries (ldconfig -p)" "$ldv; $(comm -13 <(tail -n +2 "$W/ld-base" | sort) <(tail -n +2 "$W/ld-img" | sort) | sed 's/^[[:space:]]*//' | tr '\n' ';')" [ "$ldv" = pass ]
  ldok=0; [ "$ldv" = pass ] && ldok=1
  nlb=$(wc -l <"$W/list-base"); nli=$(wc -l <"$W/list-img"); nown=$(wc -l <"$W/owned")
  differing_paths "$W/list-base" "$W/list-img" >"$W/e8-differing.txt"
  layer_offenders "$W/list-base" "$W/list-img" "$W/owned" "$ldok" >"$W/e8-offenders.tsv"
  nch=$(wc -l <"$W/e8-differing.txt"); noff=$(wc -l <"$W/e8-offenders.tsv")
  # record only: whether the engine replaced /etc/mtab (Docker init layer; its mtime is not compared, its other fields are)
  emt="engine-made /etc/mtab -> /proc/mounts (mtime not compared): base=$(yn grep -q '^__exp009_engine_mtab ' "$W/meta-base") image=$(yn grep -q '^__exp009_engine_mtab ' "$W/meta-img")"
  if [ -n "${VALIDATE_KEEP_DIR:-}" ] && mkdir -p "$VALIDATE_KEEP_DIR"; then
    cp "$W/list-base" "$W/list-img" "$W/owned" "$W/e8-differing.txt" "$W/e8-offenders.tsv" "$W/ld-base" "$W/ld-img" "$VALIDATE_KEEP_DIR/" 2>/dev/null
  fi
  xerr=$(cat "$W/raw-base.err" "$W/raw-img.err" 2>/dev/null | head -n 2 | tr '\n' ';')
  # shellcheck disable=SC2016 # awk program
  sane=$(yn [ "$xl_base$xl_img" = 00 ])$(yn [ "$nlb" -gt 1000 ])$(yn [ "$nli" -gt "$nlb" ])$(yn [ "$nown" -gt 100 ])$(yn awk -F'\t' '$7 == "/usr/local/bin/counter.sh" {f = 1} END {exit !f}' "$W/list-img")
  ok_if E8 "every path the added layer touches is allowed (dpkg-listed and new, pyc with its source, named state files; nothing pre-existing changed)" \
    "export listings (no image code): base $nlb, image $nli paths (export+read ok: base=$([ "$xl_base" = 0 ] && echo y || echo n) image=$([ "$xl_img" = 0 ] && echo y || echo n)${xerr:+; $xerr}); $nch differing paths; $nown dpkg-listed paths; $emt; offenders $noff$( [ "$noff" = 0 ] || printf ': %s' "$(head -n 12 "$W/e8-offenders.tsv" | tr '\t\n' ' ;')")${VALIDATE_KEEP_DIR:+; listings and offenders saved in $VALIDATE_KEEP_DIR}" \
    [ "$sane|$noff" = "yyyyy|0" ]
else rec SKIP E8b "ld.so.cache comparison" "no --base"; rec SKIP E8 "added-layer path allowlist" "no --base"; fi

# E9: in-image md5sum -c --strict; skipped (excluded-absent) paths are returned, checked against the doc/man/info/locale/lintian
# trees and counted per pin against the pinned counts
# shellcheck disable=SC2086 # EXPECT_NAMES is split into one argument per package
md5o=$(xrun md5 "$IMG" /bin/sh -c "$MD5SH" sh $EXPECT_NAMES 2>&1); r=$?
skips=$(awk -F'\t' '$1 == "skip"' <<<"$md5o")
md5s=$(grep -v "^skip$(printf '\t')" <<<"$md5o")
badskip=$(awk -F'\t' '$1 == "skip" && $3 !~ /^\/usr\/share\/(doc|man|info|locale|lintian)\//' <<<"$md5o" | cut -f3 | tr '\n' ' ')
cnt=; for p in $EXPECT_NAMES; do
  got=$(sed -n "s/^$p ok [0-9]*\/[0-9]* excluded-absent \([0-9]*\)\$/\1/p" <<<"$md5s")
  [ "${got:-none}" = "${PIN_EXCLUDED[$p]}" ] || cnt="$cnt $p:${got:-none}!=${PIN_EXCLUDED[$p]}"
done
if [ -n "${VALIDATE_KEEP_DIR:-}" ] && mkdir -p "$VALIDATE_KEEP_DIR"; then printf '%s\n' "$skips" >"$VALIDATE_KEEP_DIR/e9-skipped.tsv"; fi
ok_if E9 "md5sum -c --strict of the four pins' files; skipped only when absent AND path-excluded, only under /usr/share/{doc,man,info,locale,lintian}/, pinned counts per pin (limit: hashes in /var/lib/dpkg; E11 pins them)" \
  "rc=$r $(tr '\n' ';' <<<"$md5s")${badskip:+ skipped outside the doc trees: $badskip}${cnt:+ excluded counts:$cnt}" \
  [ "$r|$(grep -c -E '^[a-z0-9.+-]+ ok [1-9][0-9]*/[1-9][0-9]* excluded-absent [0-9]+$' <<<"$md5s")|$badskip|$cnt" = "0|4||" ]
# shellcheck disable=SC2086 # EXPECT_NAMES is split into one argument per package
cfo=$(xrun conf "$IMG" /bin/sh -c "$CONFSH" sh $EXPECT_NAMES 2>&1)
ok_if E10 "the pins' conffiles are unmodified (dpkg Conffiles hashes; same limit as E9)" "$(tr '\n' ';' <<<"$cfo")" \
  [ "$(yn grep -q -x conffiles_ok <<<"$cfo")$(yn grep -q -F ' /etc/python3.13/sitecustomize.py ' <<<"$cfo ")" = yy ]
# E11: the pins' dpkg database files, from the export (no image code): E8 trusts the .list files (the dpkg-owned set) and E9
# the .md5sums files, and both live in /var/lib/dpkg, which the layer writes; pinning their sha256 closes that loop.
obs=$(grep -E '^__exp009_(hash|nomd5) ' "$W/meta-img" 2>/dev/null)
if [ -n "${VALIDATE_KEEP_DIR:-}" ] && mkdir -p "$VALIDATE_KEEP_DIR"; then printf '%s\n' "$obs" >"$VALIDATE_KEEP_DIR/e11-observed.txt"; fi
e11=
[ "$(tr '\n' ' ' <<<"$EXPECT_ADDED" | sed 's/ $//')" = "$PIN_DB_FOR" ] || e11="$e11 constants-are-for-other-versions"
[ "$xl_img" = 0 ] || e11="$e11 export-listing-failed"
nh=$(grep -c '^__exp009_hash ' <<<"$obs")
[ "$nh" = "${#PIN_DB_SHA256[@]}" ] || e11="$e11 db-files-$nh-expected-${#PIN_DB_SHA256[@]}"
for f in "${!PIN_DB_SHA256[@]}"; do
  got=$(awk -F'\t' -v k="__exp009_hash $f" '$1 == k {print $2}' <<<"$obs")
  [ "$got" = "${PIN_DB_SHA256[$f]}" ] || e11="$e11 ${f##*/}:${got:-missing}"
done
nm=$(sed -n 's/^__exp009_nomd5 //p' <<<"$obs" | sort)
[ "$nm" = "$(sort <<<"$PIN_NOMD5")" ] || e11="$e11 unhashed-list-entries-differ($(comm -3 <(sort <<<"$PIN_NOMD5") <(printf '%s\n' "$nm") | tr '\t\n' ' ;'))"
ok_if E11 "sha256 of each pin's .list and .md5sums and of the conffile, and the exact unhashed .list entries with their symlink targets, match the pins (from the export, no image code)" \
  "${#PIN_DB_SHA256[@]} files, $(grep -c . <<<"$PIN_NOMD5") unhashed entries${e11:+; mismatch:$e11}" [ -z "$e11" ]

# ---------------------------------------------------------------- T: counter.sh as S-B runs it (`counter.sh <outdir>`), stdin held open
WORD=exp009v$$
mkfifo "$W/in"
cname=$TAG-counter
timeout $((LOG_WINDOW_S + RUN_TIMEOUT_S)) "$ENGINE" run -i --rm --name "$cname" "${HARDEN[@]}" --entrypoint "$COUNTER" "$IMG" /tmp/out <"$W/in" >"$W/counter.stdout" 2>&1 &
exec 3>"$W/in"   # the write end stays open, so counter.sh never sees EOF while it is measured
i=0
until "$ENGINE" exec "$cname" test -s /tmp/out/identity >/dev/null 2>&1 || [ "$i" -ge "$IDENT_POLLS" ]; do i=$((i + 1)); sleep 0.25; done
# shellcheck disable=SC2016 # expanded by the container's sh
PROCSH='f=/tmp/out/identity; cat $f; p=$(sed -n "s/^pid=//p" $f); echo "exe=$(readlink /proc/$p/exe 2>/dev/null)"
echo "argv1=$(tr "\0" "\n" </proc/$p/cmdline 2>/dev/null | sed -n 2p)"; echo "argv2=$(tr "\0" "\n" </proc/$p/cmdline 2>/dev/null | sed -n 3p)"
echo "procstart=$(sed "s/.*) //" /proc/$p/stat 2>/dev/null | awk "{print \$20}")"; echo "puid=$(awk "/^Uid:/ {print \$2}" /proc/$p/status 2>/dev/null)"'
pr=$("$ENGINE" exec "$cname" /bin/sh -c "$PROCSH" 2>/dev/null)
pid=$(kv pid "$pr") st=$(kv start "$pr") nonce=$(kv nonce "$pr")
if [[ $pid =~ ^[0-9]+$ && $st =~ ^[0-9]+$ && $nonce =~ ^[0-9a-f]{16}$ ]] && [ "$(kv procstart "$pr")" = "$st" ]; then
  rec PASS T1 "identity file written (pid, start = /proc starttime, 16-hex nonce)" "pid=$pid start=$st nonce=$nonce (after $i polls)"
else rec FAIL T1 "identity file written (pid, start = /proc starttime, 16-hex nonce)" "$(tr '\n' ' ' <<<"$pr")"; fi
ok_if T2a "/proc/<pid>/exe is $EXPECT_EXE and argv[1] is $COUNTER (E1 S-B identity rule)" "exe=$(kv exe "$pr") argv1=$(kv argv1 "$pr") argv2=$(kv argv2 "$pr")" \
  [ "$(kv exe "$pr")|$(kv argv1 "$pr")|$(kv argv2 "$pr")" = "$EXPECT_EXE|$COUNTER|/tmp/out" ]
ok_if T2b "counter process runs as uid 1000" "uid=$(kv puid "$pr")" [ "$(kv puid "$pr")" = 1000 ]
sleep "$MARK_AFTER_S"
printf 'mark %s\n' "$WORD" >&3
sleep $((LOG_WINDOW_S - MARK_AFTER_S))
"$ENGINE" exec "$cname" cat /tmp/out/counter.log >"$W/counter.log" 2>/dev/null
"$ENGINE" rm -f "$cname" >/dev/null 2>&1
exec 3>&-
wait 2>/dev/null
a=$(analyse_log "$W/counter.log" "$WORD" "$pid" "$st" "$nonce")
tv=$(tick_verdict "$a"); iv=$(interval_verdict "$a"); av=$(ack_verdict "$a")
ok_if T3 "COUNT n consecutive from 1 over ~${LOG_WINDOW_S} s" "$tv: n=$(kv first_n "$a")..$(kv last_n "$a"), $(kv count_lines "$a") ticks, gaps $(kv gaps "$a"), other lines $(kv malformed "$a")" [ "$tv" = pass ]
ok_if T4 "tick interval within ${INT_MIN}-${INT_MAX} s, median ${MED_MIN}-${MED_MAX} s" \
  "$iv: min $(kv iv_min "$a") / median $(kv iv_median "$a") / max $(kv iv_max "$a") s over $(kv intervals "$a") intervals; interval after the mark input $(kv mark_interval "$a") s (excluded)" [ "$iv" = pass ]
ok_if T5 "\`mark $WORD\` produces one ACK carrying the identity" "$av: ACK n=$(kv ack_n "$a"); stdout ACK lines $(grep -c "^ACK $WORD " "$W/counter.stdout")" [ "$av" = pass ]

# ---------------------------------------------------------------- P: probe prerequisites
# shellcheck disable=SC2016 # expanded by the container's sh
py=$(xrun py "$IMG" /bin/sh -c 'p=$(command -v python3) || p=; echo "which=$p"; echo "real=$( [ -n "$p" ] && readlink -f "$p")"; echo "exe=$( [ -n "$p" ] && python3 -I -c "import os;print(os.readlink(\"/proc/self/exe\"))")"; echo "version=$( [ -n "$p" ] && python3 --version 2>&1)"' 2>/dev/null)
ok_if P1 "python3 resolves to $EXPECT_PY on the image PATH (sh, as the X5 and preflight scripts run it)" "which=$(kv which "$py")" [ "$(kv which "$py")" = "$EXPECT_PY" ]
real=$(kv real "$py") exe=$(kv exe "$py")
ok_if P2a "realpath and /proc/self/exe of python3 are equal and match the D2 OCSF binary field ($OCSF_BIN_RE)" "real=${real:-none} exe=${exe:-none}" \
  [ "$(yn [ -n "$exe" ])$(yn [ "$real" = "$exe" ])$(yn grep -q -E "$OCSF_BIN_RE" <<<"$exe")" = yyy ]
if [ -n "$exe" ] && ! parser_ready; then rec FAIL P2c "synthetic DENIED records parsed by d2_policy_verdict" "parser unusable: $PARSER_ERR"
elif [ -n "$exe" ]; then
  ocsf_records "$exe" 1800000000 >"$W/ocsf"
  rec INFO P2c "shape only: synthetic DENIED records built with this path, parsed by d2_policy_verdict" "$(d2_policy_verdict "$W/ocsf" 0 1800000000 1800000000) (the records are made here, so this shows the path fits the parser's pattern, not that OpenShell records it)"
fi
pv=${PIN_PY313%%-*}
ok_if P2b "python3 --version matches the python3.13-minimal pin" "$(kv version "$py") (pin $PIN_PY313)" [ "$(kv version "$py")" = "Python $pv" ]
code=$(x5_code)
if x5_code_ok "$code" && x5_form_ok && parser_ready; then
  rec INFO P3i "X5 code and parser" "lib-d2.sh X5 code sha256 $(printf '%s' "$code" | sha256sum | cut -c1-16); parser: $PARSER_SRC"
  xrun x5w "$IMG" /bin/sh -c "python3 -I -c '$code'" >"$W/x5w" 2>"$W/x5w.err"; r=$?
  vk=$(d2_x5_verdict "$W/x5w" kubectl "$r"); vs=$(d2_x5_verdict "$W/x5w" sandbox "$r")
  ok_if P3 "X5 probe, workload form (sh -c \"python3 -I -c '<code>'\"), accepted by d2_x5_verdict on the kubectl boundary" "rc=$r verdict=$vk output: $(tr '\n' ' ' <"$W/x5w")" [ "$vk" = pass ]
  rec INFO P3m "same output on the mediated (sandbox) boundary" "$vs. Expected here: --network=none has no OpenShell broker, so both destinations fail in DNS (gaierror), not blocked:PermissionError:13; the mediated result and its OCSF record are NOT tested by this script"
  xrun x5a "$IMG" python3 -I -c "$code" >"$W/x5a" 2>"$W/x5a.err"; r=$?
  va=$(d2_x5_verdict "$W/x5a" kubectl "$r")
  ok_if P4 "X5 probe, argv form (python3 -I -c <code>, as \`openshell sandbox exec -- python3 -I -c\` passes it), well formed" "rc=$r verdict(kubectl rules)=$va output: $(tr '\n' ' ' <"$W/x5a")" [ "$va" = pass ]
else
  if ! x5_code_ok "$code"; then why="X5 code extraction from lib-d2.sh failed"; elif ! x5_form_ok; then why="WXS[probe] form not found in lib-d2.sh"; else why="parser unusable: $PARSER_ERR"; fi
  rec FAIL P3 "X5 probe code from lib-d2.sh" "$why"
fi
pc=$(xrun pycheck "$IMG" /bin/sh -c "$PYCHECK" 2>/dev/null); r=$?
ok_if P5 "E1 python3 preflight (E1_WXS_B[pycheck]) prints exactly python3=present" "rc=$r output: $(tr '\n' ' ' <<<"$pc")" [ "$r|$pc" = "0|python3=present" ]

# ---------------------------------------------------------------- S: size
if [ -n "$BASE" ]; then
  si=$(cfg "$IMG" '{{.Size}}'); sb=$(cfg "$BASE" '{{.Size}}')
  if [[ $si =~ ^[0-9]+$ && $sb =~ ^[0-9]+$ ]]; then rec INFO S1 "size delta against the base" "image $si B, base $sb B, delta $((si - sb)) B ($(awk -v d=$((si - sb)) 'BEGIN {printf "%.1f", d / 1048576}') MiB; $ENGINE local sizes)"
  else rec INFO S1 "size delta against the base" "size not reported (image ${si:-?}, base ${sb:-?})"; fi
fi
finish
