# shellcheck shell=bash
# EXP-009 Stage E1 overlay: two OpenShell sandboxes under one disposable Herdr (09-multi-sandbox.md 2.1, 3, 4, 6; issue #79).
# Agent-generated, OFFLINE implementation only. Nothing here is authorized for live use (owner, 2026-12-05, #74): live E2 needs the
# owner's review of this code, live approval of the implemented allowlist and fresh live authorization.
#
# Sourced by e1/stagee1.sh (and by tests/e1 for function-level cases) with D_STAGE=e1. On source it:
#   1 sources the accepted D1 library (exp-008/stage-d/d1/lib.sh) and keeps the D1 role functions as d1x_<fn>;
#   2 sources the D2 overlay (d2/lib-d2.sh) and keeps the D2 role functions as d2x_<fn>;
#   3 asserts that the D2 overlay carries the corrected #68 helpers (d2_clock_verdict, d2_window_verdict, write-once restoration);
#   4 loads the staged1.sh helper and step definitions (the region from `nap() {` to `run_step() {`, asserted markers and an asserted set
#     of top-level lines; staged1.sh itself is never executed), keeps D1 verify_ack/probe_delivery, then sources d2/late-d2.sh for the
#     D2 versions;
#   5 applies three ASSERTED text deltas to loaded definitions (d1_init accepts run-e1; render_all and step_pre use the H_A baseline);
#   6 rebinds every per-sandbox state path of every loaded function from $E/<f> to $ES/<f> (ES = the selected sandbox's evidence dir) and
#     lints that none is left; this is how the unchanged D1/D2 code runs once per sandbox;
#   7 defines the E1 functions (ids E1-xx, README.md).
# Nothing under experiments/exp-008 is modified: D1 and D2 behaviour and goldens are untouched by construction.
[ "${D_STAGE:-}" = e1 ] || { echo "lib-e1.sh: sourced without D_STAGE=e1" >&2; return 2 2>/dev/null || exit 2; }
E1_HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
E1_S1DIR=$(cd "$E1_HERE/../../exp-008/stage-d/d1" && pwd) || { echo "lib-e1.sh: D1 harness not found" >&2; return 2 2>/dev/null || exit 2; }
E1_X009=$(cd "$E1_HERE/.." && pwd)
_E1_PRE_FNS=" $(declare -F | awk '{print $3}' | tr '\n' ' ') "   # functions of the calling shell (never pruned)
HERE=$E1_S1DIR   # lib-d2.sh saves and restores HERE around launcher4.sh; the staged1.sh definitions expect HERE = d1/

# ---------------------------------------------------------------- 1. D1 library
# shellcheck source=../../exp-008/stage-d/d1/lib.sh
. "$E1_S1DIR/lib.sh" || { echo "lib-e1.sh: cannot source the D1 library" >&2; return 2 2>/dev/null || exit 2; }
_e1_keep() { local s; s=$(declare -f "$2") || { echo "lib-e1.sh: no function $2 to keep" >&2; return 2; }; eval "$1_$s"; }
for _f in fetch_acks type_when_ready ident_capture ident_cmp KXW sbx_identity_guard sbx_discover; do _e1_keep d1x "$_f" || return 2 2>/dev/null || exit 2; done
declare -A E1_WXS_B=()
for _k in "${!WXS[@]}"; do E1_WXS_B[$_k]=${WXS[$_k]}; done   # the D1 counter scripts: ident log clock ptysize

# ---------------------------------------------------------------- 2. D2 overlay (its guard needs D_STAGE=d2 while it is sourced)
D_STAGE=d2
# shellcheck source=../../exp-008/stage-d/d2/lib-d2.sh
. "$D_ROOT/d2/lib-d2.sh" || { D_STAGE=e1; echo "lib-e1.sh: cannot source the D2 overlay" >&2; return 2 2>/dev/null || exit 2; }
D_STAGE=e1
for _f in fetch_acks type_when_ready ident_capture ident_cmp stop_rules O; do _e1_keep d2x "$_f" || return 2 2>/dev/null || exit 2; done
declare -A E1_WXS_A=()
for _k in "${!WXS[@]}"; do E1_WXS_A[$_k]=${WXS[$_k]}; done   # the D2 agent scripts (C-06, C-06a)

# ---------------------------------------------------------------- 3. the #68 helpers E1 builds on (strict clock validation, write-once restoration)
for _f in d2_clock_verdict d2_window_verdict d2_sealed d2_next_final; do
  declare -F "$_f" >/dev/null || { echo "lib-e1.sh: the D2 overlay lacks $_f (E1 needs the corrected #68)" >&2; return 2 2>/dev/null || exit 2; }
done

# ---------------------------------------------------------------- 4. staged1.sh definitions (never executed as a script)
# _e1_s1_region <params|defs>: the text of one region of d1/staged1.sh between two marker lines that must each occur exactly once.
#   params  `# ---- parameters ...` up to (excluding) `nap() {`: the site-file and parameter code staged1.sh runs at top level
#   defs    `nap() {` up to (excluding) `run_step() {`: helper and step function definitions
_e1_s1_region() {
  local f=$E1_S1DIR/staged1.sh a b
  case $1 in params) a='^# ---- parameters ' b='^nap[(][)] [{]' ;; defs) a='^nap[(][)] [{]' b='^run_step[(][)] [{]' ;; *) return 2 ;; esac
  [ "$(grep -c -E "$a" "$f")" = 1 ] && [ "$(grep -c -E "$b" "$f")" = 1 ] || { echo "lib-e1.sh: staged1.sh region markers ($1) drifted" >&2; return 2; }
  awk -v a="$a" -v b="$b" '$0 ~ b {exit} $0 ~ a {on = 1} on' "$f"
}
# the only top-level statements allowed in the defs region (everything else must be a function definition, a comment or blank)
E1_S1_TOPLEVEL='RESTORE_MODE=auto   # ctl sets manual
P1= ; P2= ; P3=
if d2; then . "$HERE/../d2/late-d2.sh" || exit 2; fi   # D2 replacements of the staged1.sh helpers above'
_e1_load_defs() {
  local t top
  t=$(_e1_s1_region defs) || return 2
  top=$(awk '/^[A-Za-z_][A-Za-z_0-9]*[(][)] [{]/ {if ($0 !~ /[}][[:space:]]*(#.*)?$/) infn = 1; next} infn && /^[}]/ {infn = 0; next} infn {next} /^[[:space:]]*(#.*)?$/ {next} {print}' <<<"$t")
  [ "$top" = "$E1_S1_TOPLEVEL" ] || { echo "lib-e1.sh: unexpected top-level statement in the staged1.sh definitions region" >&2; return 2; }
  d2() { return 1; }   # the staged1.sh D2 hooks stay off: E1 calls the D2 functions it needs explicitly
  eval "$t" || return 2
}
_e1_load_defs || return 2 2>/dev/null || exit 2
for _f in verify_ack probe_delivery; do _e1_keep d1x "$_f" || return 2 2>/dev/null || exit 2; done
D_STAGE=d2
# shellcheck source=../../exp-008/stage-d/d2/late-d2.sh
. "$D_ROOT/d2/late-d2.sh" || { D_STAGE=e1; return 2 2>/dev/null || exit 2; }
D_STAGE=e1
for _f in verify_ack probe_delivery; do _e1_keep d2x "$_f" || return 2 2>/dev/null || exit 2; done
e1_staged1_params() { _e1_s1_region params; }   # evaluated by stagee1.sh at top level, after d1_init (as staged1.sh does)

# ---------------------------------------------------------------- 5. asserted text deltas (E1-02, E1-03)
# _e1_sub_fn <fn> <old> <new> <count>: replace a literal in a loaded definition; the literal must occur exactly <count> times
_e1_sub_fn() {
  local s n; s=$(declare -f "$1") || { echo "lib-e1.sh: no function $1" >&2; return 2; }
  n=$(grep -o -F -e "$2" <<<"$s" | wc -l)
  [ "$n" = "$4" ] || { echo "lib-e1.sh: $1: expected $4 occurrence(s) of the patched text, found $n (the D1/D2 code drifted)" >&2; return 2; }
  eval "${s//"$2"/"$3"}"
}
_e1_sub_fn d1_init 'run | run-d2)' 'run | run-d2 | run-e1)' 1 || return 2 2>/dev/null || exit 2
# design 3.2: the baseline Herdr image is H_A (Herdr 0.9.4 in VERSIONS.md 2b), so that D-T5b is the H_A -> H_B upgrade with no rollback event
_e1_sub_fn render_all 'HERDR_IMAGE="$IMG_HB" P3_IMAGE="$IMG_HB"' 'HERDR_IMAGE="$IMG_HA" P3_IMAGE="$IMG_HA"' 1 || return 2 2>/dev/null || exit 2
_e1_sub_fn step_pre 'baseline=H_B H_A=' 'baseline=H_A H_A=' 1 || return 2 2>/dev/null || exit 2

# ---------------------------------------------------------------- 6. per-sandbox state paths (E1-04)
# The D1/D2 functions keep one sandbox's state in fixed files under $E. E1 rebinds exactly these names to $ES (the selected sandbox's
# directory $E/sbx/<role>), in every loaded definition, by a mechanical text substitution; nothing else in those functions changes. Shared
# state (transcript, refusals, STOPPED, gates, events, sends, manual actions, Herdr evidence) stays under $E.
_E1_PERSBX_RE='\$E/(created-sandbox-id|sbx_id|wpod|wuid|wctr|create-state|agent-acks\.(txt|rc|err)|d2-probes\.tsv|inputs\.tsv|keys\.log|obs/(base-ident\.txt|guard-sbx\.json|cleanup-sbx\.json|cleanup-discovery\.txt|kata-runtime\.txt|input-account\.txt|m3-skew-clock\.txt))([^A-Za-z0-9_.-]|$)'
declare -A E1_ORIG=() E1_PATCHED=()   # per rebound function: the loaded text and the rebound text (tests compare them)
_e1_rebind_all() {
  local f s t n=0
  E1_REBOUND_LIST=
  while read -r _ _ f; do
    s=$(declare -f "$f"); grep -q -E "$_E1_PERSBX_RE" <<<"$s" || continue
    t=$(sed -E "s#$_E1_PERSBX_RE#\$ES/\\1\\4#g" <<<"$s"); eval "$t" || return 2; n=$((n + 1))
    E1_ORIG[$f]=$s E1_PATCHED[$f]=$(declare -f "$f") E1_REBOUND_LIST="$E1_REBOUND_LIST $f"
  done < <(declare -F)
  E1_REBOUND_FNS=$n
}
# _e1_lint_paths: (1) no loaded or E1 function binds a per-sandbox name to $E; (2) every `$E/<name>` names either a per-sandbox file (rebound)
# or a file on the explicit shared list below; (3) the `${E}` and `"$E"/` forms are not used for a per-sandbox name. `$n` is d1/lib.sh
# sbx_discover's network-preflight-only scope check over done-* and create markers (never reached under E1, which is full scope).
readonly E1_SHARED_E='obs inv rendered rendered-idp refused.log events.tsv d2 manual.log idp-applied idp-mode STOPPED done-* client.pid t_start transcript.txt timeline.log sends.log refs.txt sbx auth-scope $n'
_e1_lint_paths() {
  local b c ok t
  t=$(for c in $(declare -F | awk '{print $3}'); do [ "$c" = _e1_lint_paths ] || declare -f "$c"; done)   # every definition but this one
  b=$(grep -E "$_E1_PERSBX_RE" <<<"$t" | head -n 1); [ -z "$b" ] || { echo "lib-e1.sh: a per-sandbox path is still bound to \$E: $b" >&2; return 2; }
  for c in $(grep -o -E '\$E/[A-Za-z0-9_.$*{}-]+' <<<"$t" | sed 's#^\$E/##; s#/.*##' | sort -u); do
    # the unquoted case pattern is intentional: E1_SHARED_E entries are globs (done-*)
    ok=0
    # shellcheck disable=SC2254
    for b in $E1_SHARED_E; do case $c in $b) ok=1 ;; esac; done
    [ "$ok" = 1 ] || { echo "lib-e1.sh: \$E/$c is neither per-sandbox nor on the shared list" >&2; return 2; }
  done
  b=$(grep -o -E '\$\{E\}[^ ;)"]*|"\$E"/[^ ;)"]*' <<<"$t" | sed -E 's#^(\$\{E\}|"\$E")#$E#' | grep -E "$_E1_PERSBX_RE" | head -n 1)
  [ -z "$b" ] || { echo "lib-e1.sh: a per-sandbox path in an unhandled \${E} or \"\$E\"/ form: $b" >&2; return 2; }
}
_e1_rebind_all || return 2 2>/dev/null || exit 2
_e1_lint_paths || return 2 2>/dev/null || exit 2
ES=/nonexistent/e1-no-sandbox-selected   # e1_use sets it; any per-sandbox write before a role is selected fails loudly

# ---------------------------------------------------------------- 7. E1 parameters (E1-01, E1-05); fixed, not overridable
readonly E1_HDR=E1-approved-by-owner E1_NAME_PREFIX=exp008d E1_ROLES='agent counter'
# The gateway rejects a sandbox name longer than 19 characters. Observed live (EXP-009 E2, RUN 1208-1500, create-b), stderr of
# `openshell sandbox create --name exp009e-1208-1500-counter` (rc=1, nothing created), verbatim, as the CLI wraps it onto two lines:
#   Error:   × code: 'Client specified an invalid argument', message: "name exceeds
#     │ maximum length (25 > 19)"
# The E1 names are `exp008d-<RUN>-a|c` (8 + 9 + 2 = 19 characters, exactly E1_SBX_NAME_MAX; FIND-109 replaced FIND-107's `e9-<RUN>-a|c`). Checked at
# start-up (e1_init), in the approval record (e1_approval_check, so the owner's offline pre-check catches it), by the per-slot binding check
# (e1_bind_check) and immediately before the create (_e1_O_create). Fail closed: no create at a longer name.
readonly E1_SBX_NAME_MAX=19
# FIND-109: the pinned Herdr image's attach helper refuses any other sandbox name. Observed live (EXP-009 E2, RUN 1208-2000, step attach), every pane
# capture: `hn-attach: invalid sandbox name` for `hn-attach e9-1208-2000-a`. The rule is experiments/exp-008/stage-d/image/hn-attach:34-37: the
# name starts with `exp008d-` and the rest is [a-z0-9-]{1,40}. The image is pinned and unchanged; the harness conforms. Checked at the same four
# layers as the length limit, after it (e1_sbx_name_attach_ok). The prefix is shared with the D1/D2 sandboxes `exp008d-<RUN>`, the run provider
# `exp008d-<RUN>-anthropic` and the namespace `herdrnetes-exp008d-<RUN>`; the per-sandbox suffix `-a|-c` and the anchored matchers keep them apart
# (reports/impl-e1.md, FIND-109 collision review).
readonly E1_ATTACH_PREFIX=exp008d- E1_ATTACH_REST_MAX=40
readonly E1_SCOPE='pre,apply,net,idp,herdr,scan0,create-b,create-a,attach,r1pre,t4a,t5b,t4b,t8,cleanup,final,report' E1_EVENTS='D-T4a,D-T5b,D-T4b'
readonly E1_EXE_AGENT=/usr/local/bin/claude E1_EXE_COUNTER=/usr/bin/bash:/usr/local/bin/counter.sh
# S-B progress (E-5): gating only when the Herdr-absent window can hold >= 2 counter ticks. counter.sh (exp-006/exec-image) logs one COUNT
# per loop, each loop waiting at most 1 s for input (`read -t 1`), so ticks are <= ~1 s apart; any interval longer than 3 periods holds at
# least 2 complete ticks even with 500 ms of loop and clock-margin slack. Shorter windows are window-limited (never PASS, never FAIL).
readonly E1_SB_TICK_MS=1000
readonly E1_SB_GATE_MS=$((3 * E1_SB_TICK_MS))
# counter variant of the C-06a live key-form script (E1-12): only the identity record path and the executable class differ from the D2
# script. counter.sh is `#!/usr/bin/env bash`, so /proc/<pid>/exe is bash and argv[1] the script (exp-006/exec-image/counter.sh,
# Containerfile; source-derived, not live-verified).
_e1_akb=${E1_WXS_A[agentkey]}
_e1_x='f=/sandbox/c/launch/identity;'
[ "$(grep -o -F -e "$_e1_x" <<<"$_e1_akb" | wc -l)" = 1 ] || { echo "lib-e1.sh: C-06a script drifted (identity path)" >&2; return 2 2>/dev/null || exit 2; }
_e1_akb=${_e1_akb//"$_e1_x"/f=/sandbox/out/identity;}
_e1_x='case "$x" in /usr/local/bin/claude) xe=claude ;; "") xe=unreadable ;; *) xe=other ;; esac'
[ "$(grep -o -F -e "$_e1_x" <<<"$_e1_akb" | wc -l)" = 1 ] || { echo "lib-e1.sh: C-06a script drifted (exe class)" >&2; return 2 2>/dev/null || exit 2; }
_e1_akb=${_e1_akb//"$_e1_x"/'a1=$(tr "\0" "\n" 2>/dev/null <"/proc/$pid/cmdline" | sed -n 2p); case "$x" in /usr/bin/bash) if [ "$a1" = /usr/local/bin/counter.sh ]; then xe=counter; else xe=other; fi ;; "") xe=unreadable ;; *) xe=other ;; esac'}
E1_WXS_B[agentkey]=$_e1_akb
E1_WXS_B[probe]=${E1_WXS_A[probe]}   # the same X5 script on the workload-container boundary (python3 -I)
E1_WXS_B[credb]=${E1_WXS_A[credb]}   # the same X4 script (counts only; split key prefix)
# python3 preflight (E1-13, 2.1 item 6): the X5 probe runs `python3 -I` on both boundaries. Read-only, counts nothing, prints one word.
E1_WXS_A[pycheck]='if command -v python3 >/dev/null 2>&1; then echo python3=present; else echo python3=absent; fi'
E1_WXS_B[pycheck]=${E1_WXS_A[pycheck]}
unset _e1_akb _e1_x _f _k
readonly -A E1_WXS_A E1_WXS_B
declare -A E1_SBXN=() E1_BIND=()

# ---------------------------------------------------------------- role context (E1-04)
e1_slot() { case ${1:-} in agent) echo sa ;; counter) echo sb ;; *) return 1 ;; esac; }
e1_other() { case ${1:-} in agent) echo counter ;; counter) echo agent ;; *) return 1 ;; esac; }
e1_sbx_name() { local sfx; case ${1:-} in agent) sfx=a ;; counter) sfx=c ;; *) return 1 ;; esac; echo "$E1_NAME_PREFIX-$RUN-$sfx"; }
# e1_sbx_name_len_ok <name>: true when the name is non-empty and within the gateway's length limit (E1_SBX_NAME_MAX)
e1_sbx_name_len_ok() { [ -n "${1:-}" ] && [ "${#1}" -le "$E1_SBX_NAME_MAX" ]; }
# e1_sbx_name_attach_ok <name>: true when the pinned image's hn-attach accepts the name (hn-attach:34-37: prefix `exp008d-`, rest [a-z0-9-]{1,40})
e1_sbx_name_attach_ok() {
  local n=${1:-} rest
  case $n in "$E1_ATTACH_PREFIX"*) ;; *) return 1 ;; esac
  rest=${n#"$E1_ATTACH_PREFIX"}
  case $rest in '' | *[!a-z0-9-]*) return 1 ;; esac
  [ "${#rest}" -le "$E1_ATTACH_REST_MAX" ]
}
e1_role_form() { case $1 in agent) echo placeholder ;; counter) echo absent ;; esac; }
e1_role_exe() { case $1 in agent) echo "$E1_EXE_AGENT" ;; counter) echo "$E1_EXE_COUNTER" ;; esac; }
e1_exe_class() { case ${1:-} in "$E1_EXE_AGENT") echo claude ;; "$E1_EXE_COUNTER") echo counter ;; *) return 1 ;; esac; }
e1_role_of_name() { local r; for r in $E1_ROLES; do [ "${1:-}" = "${E1_SBXN[$r]:-}" ] && { echo "$r"; return 0; }; done; return 1; }
# e1_use <role>: select one sandbox: name, evidence dir and its own workload-script set
e1_use() {
  case ${1:-} in agent | counter) ;; *) echo "lib-e1.sh: bad role '${1:-}'" >&2; exit 2 ;; esac
  [ -n "${E1_SBXN[$1]:-}" ] || { echo "lib-e1.sh: e1_init has not run" >&2; exit 2; }
  E1_ROLE=$1 SBX=${E1_SBXN[$1]} ES=$E/sbx/$1
  local k; WXS=()
  if [ "$1" = agent ]; then for k in "${!E1_WXS_A[@]}"; do WXS[$k]=${E1_WXS_A[$k]}; done
  else for k in "${!E1_WXS_B[@]}"; do WXS[$k]=${E1_WXS_B[$k]}; done; fi
  E1_WXS_ROLE=$1
}
e1_unuse() { E1_ROLE='' E1_WXS_ROLE='' SBX=e1-no-sandbox-selected ES=/nonexistent/e1-no-sandbox-selected; WXS=(); }
e1_as() { local _r=${E1_ROLE:-} _rc; e1_use "$1"; shift; "$@"; _rc=$?; if [ -n "$_r" ]; then e1_use "$_r"; else e1_unuse; fi; return "$_rc"; }
e1_hdr() { printf 'run=%s sandbox=%s role=%s\n' "$RUN" "$SBX" "$E1_ROLE"; }   # every per-sandbox E1 record starts with this line
# ---- OD-9f (owner, 2026-12-05, #79): S-B runs the EXP-009 counter image variant (EXP-006 counter + python3-minimal), read from E1's OWN env
# file; exp-008's sandbox-counter.env (the historical pin) is untouched. A placeholder, a tag-only reference, the EXP-006 digest and the agent
# image are refused before any create (stub-exec and live); dry-run executes nothing and only notes it. The approval record binds the digest.
readonly E1_COUNTER_ENV=$E1_HERE/k8s/sandbox-counter-e1.env
readonly E1_EXP006_COUNTER_DIGEST=9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16
readonly E1_COUNTER_PLACEHOLDER_DIGEST=0000000000000000000000000000000000000000000000000000000000000000
e1_counter_img_load() { # strict KEY=VALUE parse (never sourced); under the offline tests only, E1_COUNTER_IMG_TEST may inject a fake digest
  local l n=0 v=
  [ -f "$E1_COUNTER_ENV" ] && [ ! -L "$E1_COUNTER_ENV" ] || { echo "lib-e1.sh: $E1_COUNTER_ENV missing" >&2; return 2; }
  while IFS= read -r l; do
    [[ $l =~ ^[[:space:]]*(#.*)?$ ]] && continue
    [[ $l =~ ^E1_COUNTER_IMG=([A-Za-z0-9._:/@-]+)$ ]] || { echo "lib-e1.sh: $E1_COUNTER_ENV: unexpected line" >&2; return 2; }
    v=${BASH_REMATCH[1]}; n=$((n + 1))
  done <"$E1_COUNTER_ENV"
  [ "$n" = 1 ] || { echo "lib-e1.sh: $E1_COUNTER_ENV must set E1_COUNTER_IMG exactly once" >&2; return 2; }
  if [ "$D1_MODE" != live ] && [ "${D1_TESTING:-}" = 1 ] && [ "${KUBECONFIG:-}" = /dev/null ] && [ -n "${E1_COUNTER_IMG_TEST:-}" ]; then v=$E1_COUNTER_IMG_TEST; fi
  COUNTER_IMG=$v   # replaces the D1 counter pin for E1 only (d1_init sourced exp-008 sandbox-counter.env); COUNTER_CMD1/2 stay the D1 argv
}
# e1_counter_img_verdict <ref> -> ok | fail:counter-image-<reason>
e1_counter_img_verdict() {
  local d
  if [[ ${1:-} =~ ^ghcr\.io/jlaska/herdrnetes-exec@sha256:([0-9a-f]{64})$ ]]; then d=${BASH_REMATCH[1]}
  elif [[ ${1:-} =~ ^[^@]+:[A-Za-z0-9._-]+$ ]]; then echo fail:counter-image-tag-only; return 0
  else echo fail:counter-image-malformed; return 0; fi
  [ "$d" != "$E1_COUNTER_PLACEHOLDER_DIGEST" ] || { echo fail:counter-image-placeholder; return 0; }
  [ "$d" != "$E1_EXP006_COUNTER_DIGEST" ] || { echo fail:counter-image-exp006-digest-without-python3; return 0; }
  [ "$1" != "$AGENT_IMG" ] || { echo fail:counter-image-is-the-agent-image; return 0; }
  echo ok
}
# e1_cli_bins_ok: `-x` is the execute bit for this user, and the window between this check and the later exec is accepted: the same UID could
# replace the file in between, and a same-UID attacker already owns everything the harness protects (same-UID trust, as for the other start-up checks).
# live only (dry-run executes nothing and stub-exec/test mode takes the stubs from the test harness; d1_init's own non-empty
# check is live-only too). KUBECTL_BIN and OPENSHELL_BIN must each be an absolute path (not a PATH name or a relative path) that resolves
# (symlinks followed) to a regular file with the execute bit: a directory, a missing file or a non-executable file is refused at start-up
# instead of failing late or resolving through PATH (#91). Names the variable, never the value. This E1 layer only: exp-008 is unchanged.
e1_cli_bins_ok() {
  local n v rp
  for n in KUBECTL_BIN OPENSHELL_BIN; do
    v=${!n:-}
    case $v in /*) ;; *) echo "lib-e1.sh: fail:cli-bin-not-absolute-executable ($n is not an absolute path)" >&2; return 2 ;; esac
    rp=$(realpath -e -- "$v" 2>/dev/null) && [ -n "$rp" ] || { echo "lib-e1.sh: fail:cli-bin-not-absolute-executable ($n does not resolve to an existing file)" >&2; return 2; }
    [ -f "$rp" ] && [ -x "$rp" ] || { echo "lib-e1.sh: fail:cli-bin-not-absolute-executable ($n is not a regular executable file)" >&2; return 2; }
  done
}
e1_init() {
  local r
  [ "$D1_MODE" != live ] || e1_cli_bins_ok || return 2
  for r in $E1_ROLES; do E1_SBXN[$r]=$(e1_sbx_name "$r"); [[ ${E1_SBXN[$r]} =~ ^exp008d-[0-9]{4}-[0-9]{4}-(a|c)$ ]] || { echo "lib-e1.sh: bad sandbox name" >&2; return 2; }
    e1_sbx_name_len_ok "${E1_SBXN[$r]}" || { echo "lib-e1.sh: fail:sandbox-name-too-long (limit $E1_SBX_NAME_MAX)" >&2; return 2; }
    e1_sbx_name_attach_ok "${E1_SBXN[$r]}" || { echo "lib-e1.sh: fail:sandbox-name-not-attachable (hn-attach accepts ${E1_ATTACH_PREFIX}[a-z0-9-]{1,$E1_ATTACH_REST_MAX} only)" >&2; return 2; }; done
  readonly -A E1_SBXN
  E1_CARRY=$(e1_carry_from); readonly E1_CARRY   # before d2_init: D2_PROVIDER is the bound provider
  for r in $E1_ROLES; do mkdir -p "$E/sbx/$r/obs" && chmod 700 "$E/sbx" "$E/sbx/$r" "$E/sbx/$r/obs" || return 2; printf 'run=%s\nsandbox=%s\nrole=%s\n' "$RUN" "${E1_SBXN[$r]}" "$r" >"$E/sbx/$r/meta"; done
  e1_as agent d2_init || return 2
  e1_counter_img_load || return 2
  e1_unuse
}

# ---------------------------------------------------------------- dispatch of the role-specific D1/D2 functions (E1-04)
_e1_need_role() { [ -n "${E1_ROLE:-}" ] || { refuse "$1 (no E1 sandbox selected)"; return 97; }; }
fetch_acks() { _e1_need_role fetch_acks || return 97; case $E1_ROLE in agent) d2x_fetch_acks ;; counter) d1x_fetch_acks ;; esac; }
ident_capture() { _e1_need_role ident_capture || return 97; case $E1_ROLE in agent) d2x_ident_capture "$@" ;; counter) d1x_ident_capture "$@" ;; esac; }
ident_cmp() { case ${E1_ROLE:-} in agent) d2x_ident_cmp "$@" ;; counter) d1x_ident_cmp "$@" ;; *) echo changed ;; esac; }
verify_ack() { case ${E1_ROLE:-} in agent) d2x_verify_ack "$@" ;; counter) d1x_verify_ack "$@" ;; *) return 1 ;; esac; }
probe_delivery() { case ${E1_ROLE:-} in agent) d2x_probe_delivery "$@" ;; counter) d1x_probe_delivery "$@" ;; *) echo unmeasured ;; esac; }
# every typed input is preceded by a spend check (D2 C-13), including input typed into the counter's pane
type_when_ready() {
  _e1_need_role type_when_ready || return 2
  case $E1_ROLE in agent) d2x_type_when_ready "$@" ;; counter) e1_as agent d2_spend_check; d1x_type_when_ready "$@" ;; esac
}
panefile() { echo "$E/obs/pane-$1"; }   # unchanged; E1 tags panes by role (pane-agent, pane-counter)
# KXW: the D1 wrapper (fixed scripts, workload-pod label+UID guard), plus E1-11: the script set loaded must be the selected sandbox's, and the
# two sandboxes' recorded pods must differ. e1_kxw <role> <id> refuses a script of one role against the other role's pod.
KXW() {
  _net_forbid "KXW $*" || return 97
  [ -n "${E1_ROLE:-}" ] && [ "${E1_WXS_ROLE:-}" = "$E1_ROLE" ] || { refuse "KXW ${1:-} (workload script set '${E1_WXS_ROLE:-none}' is not the selected sandbox '${E1_ROLE:-none}')"; return 97; }
  local o w; o=$(e1_other "$E1_ROLE"); w=$(cat "$ES/wpod" 2>/dev/null)
  [ -z "$w" ] || [ "$w" != "$(cat "$E/sbx/$o/wpod" 2>/dev/null)" ] || { refuse "KXW ${1:-} (both sandboxes record the same workload pod)"; return 97; }
  d1x_KXW "$@"
}
e1_kxw() { [ "${1:-}" = "${E1_ROLE:-}" ] || { refuse "KXW ${2:-} (script of role '${1:-}' against the '${E1_ROLE:-none}' workload pod)"; return 97; }; KXW "$2"; }
# identity guard (E1-09): the D1 guard (recorded id, name, run label, workspace) plus this sandbox's E1 stage and role labels
sbx_identity_guard() {
  d1x_sbx_identity_guard || return 1
  dry && return 0
  [ "$(sbx_field "$ES/obs/guard-sbx.json" '.labels["exp009.role"] // empty')" = "${E1_ROLE:-}" ] && [ "$(sbx_field "$ES/obs/guard-sbx.json" '.labels["exp008.stage"] // empty')" = e1 ]
}
sbx_discover() {
  local r; r=$(d1x_sbx_discover)
  if [ "$r" = present ] && ! dry; then
    [ "$(sbx_field "$ES/obs/cleanup-sbx.json" '.labels["exp009.role"] // empty')" = "${E1_ROLE:-}" ] && [ "$(sbx_field "$ES/obs/cleanup-sbx.json" '.labels["exp008.stage"] // empty')" = e1 ] \
      || { r=mismatch:role-or-stage-label; sed -i 's/^discovery=present reason=none/discovery=mismatch reason=role-or-stage-label/' "$ES/obs/cleanup-discovery.txt"; }
  fi
  echo "$r"
}

# ---------------------------------------------------------------- the role-bound OpenShell allowlist (E1-07, E1-08, E1-09)
# O: the D2 wrapper (D1 get/list/delete with the identity guard; the fixed X5 exec C-04a; the fixed logs form C-04b; the read-only
# provider/profile listings), with: every per-sandbox call needs a selected sandbox and names exactly that sandbox (D1/D2 compare
# against $SBX, which is only ever one of the two recorded names), and the create replaced by the role-bound E1 form.
O() {
  case "${1:-} ${2:-}" in
  "sandbox create") _e1_O_create "$@" ;;
  "sandbox list" | "gateway list" | "provider list" | "profile list") d2x_O "$@" ;;
  "sandbox "* | "logs "*)
    [ -n "${E1_ROLE:-}" ] || { refuse "O $* (no E1 sandbox selected)"; return 97; }
    e1_role_of_name "$SBX" >/dev/null || { refuse "O $* (selected name is not a recorded E1 sandbox)"; return 97; }
    d2x_O "$@" ;;
  *) d2x_O "$@" ;;
  esac
}
# e1_build_create <role>: the exact recorded argv for one role (CREATE_OPTS, LAUNCH_ARGV)
#   agent    the D2 form (C-03/C-04, C-18 task) with the E1 stage label and the role label: --from <agent image> --provider <run provider> ...
#   counter  the D1 counter form (Stage B b1 argv) with the E1 labels: --from <counter image>, NO provider
e1_build_create() {
  local x
  case $1 in
  agent)
    create_args_d2 || return 1
    [ "${CREATE_OPTS[-1]}" = exp008.stage=d2 ] && [ "${CREATE_OPTS[-2]}" = --label ] || return 1
    CREATE_OPTS[-1]=exp008.stage=e1; CREATE_OPTS+=(--label exp009.role=agent)
    CREATE=("${CREATE_OPTS[@]}") LAUNCH=("${LAUNCH_ARGV[@]}")
    launch_check "$ES/obs/launch-check.txt" || return 1 ;;
  counter)
    CREATE_OPTS=(--from "$COUNTER_IMG" --detach --tty --restart-policy never --no-auto-providers --label "exp008.run=$RUN" --label exp008.stage=e1 --label exp009.role=counter)
    LAUNCH_ARGV=("$COUNTER_CMD1" "$COUNTER_CMD2") ;;
  *) return 1 ;;
  esac
  for x in "${CREATE_OPTS[@]}" "${LAUNCH_ARGV[@]}"; do [ "$(nbytes "$x")" -le "$ARG_ELEM_MAX" ] || return 1; done
  E1_CREATE_ROLE=$1
}
_e1_O_create() {
  local x i n opts_end role want np=0 r
  _net_forbid "O $*" || return 97
  for x in "$@"; do case $x in --all-workspaces* | --workspace=*) refuse "O sandbox create (workspace selector form: $x)"; return 97 ;; esac; done
  [ "${3:-}" = --workspace ] && ws_ok "${4:-}" && [ "$4" = "$WS" ] || { refuse "O sandbox create (workspace: arguments 3-4 must be exactly --workspace $WS)"; return 97; }
  # created-sandbox-id is written once a create returned (an id, or `none` after a failure: single attempt); create-state=attempted is
  # written by e1_step_create immediately BEFORE this call, so it cannot mark "already created" here (D1 rule)
  n=0; for r in $E1_ROLES; do [ ! -e "$E/sbx/$r/created-sandbox-id" ] || n=$((n + 1)); done
  [ "$n" -lt 2 ] || { refuse "O sandbox create (a third sandbox create: both recorded sandboxes were already created by this run)"; return 97; }
  [ "${5:-}" = --name ] && role=$(e1_role_of_name "${6:-}") || { refuse "O sandbox create (name '${6:-}' is neither recorded E1 sandbox)"; return 97; }
  e1_sbx_name_len_ok "${6:-}" || { refuse "O sandbox create (fail:sandbox-name-too-long: ${#6} > $E1_SBX_NAME_MAX; the gateway refuses longer names)"; return 97; }
  e1_sbx_name_attach_ok "${6:-}" || { refuse "O sandbox create (fail:sandbox-name-not-attachable: '${6:-}'; the pinned image's hn-attach accepts ${E1_ATTACH_PREFIX}[a-z0-9-]{1,$E1_ATTACH_REST_MAX} only)"; return 97; }
  [ "$role" = "${E1_ROLE:-}" ] && [ "${E1_CREATE_ROLE:-}" = "$role" ] || { refuse "O sandbox create (name of role $role while sandbox '${E1_ROLE:-none}' is selected and the recorded argv is for '${E1_CREATE_ROLE:-none}')"; return 97; }
  opts_end=$#; i=7; while [ "$i" -le "$#" ]; do [ "${!i}" = -- ] && { opts_end=$((i - 1)); break; }; i=$((i + 1)); done
  for ((i = 7; i <= opts_end; i++)); do
    x=${!i}
    case $x in
    --provider) np=$((np + 1)) ;;
    --provider=* | --no-keep | --keep | --driver-config* | --upload* | --workspace* | --editor* | --forward* | --expose* | --policy*) refuse "O sandbox create ($role: $x)"; return 97 ;;
    esac
  done
  case $role in
  agent) [ "$np" = 1 ] && [ "${7:-}" = --from ] && [ "${8:-}" = "$AGENT_IMG" ] && [ "${9:-}" = --provider ] && [ "${10:-}" = "$D2_PROVIDER" ] \
      && [[ ${10} =~ ^exp008d-[0-9]{4}-[0-9]{4}-anthropic$ ]] || { refuse "O sandbox create (agent: exactly one run-bound --provider $D2_PROVIDER right after --from <agent image>$([ "${E1_CARRY:-none}" = none ] || echo "; bound by carry_from=$E1_CARRY"))"; return 97; } ;;
  counter) [ "$np" = 0 ] && [ "${7:-}" = --from ] && [ "${8:-}" = "$COUNTER_IMG" ] || { refuse "O sandbox create (counter: --from <counter image> and no --provider)"; return 97; }
    dry || [ "$(e1_counter_img_verdict "$8")" = ok ] || { refuse "O sandbox create (counter: $(e1_counter_img_verdict "$8"); OD-9f needs the published EXP-009 counter digest)"; return 97; } ;;
  esac
  want=(sandbox create --workspace "$WS" --name "$SBX" "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}")
  [ "$#" -eq "${#want[@]}" ] || { refuse "O sandbox create ($role: not the exact recorded argv; got $# arguments, want ${#want[@]})"; return 97; }
  for ((i = 1; i <= $#; i++)); do [ "${!i}" = "${want[$((i - 1))]}" ] || { refuse "O sandbox create ($role: argument $i differs from the recorded argv)"; return 97; }; done
  for x in "$@"; do [ "$(nbytes "$x")" -le "$ARG_ELEM_MAX" ] || { refuse "O sandbox create (argument over $ARG_ELEM_MAX bytes)"; return 97; }; done
  [ ! -e "$ES/created-sandbox-id" ] || { refuse "O sandbox create ($role: already created by this run)"; return 97; }
  # defense in depth: no create unless S0 was clean in this run; the agent additionally needs the counter's S1a clean (create order b, a)
  dry || grep -q -x clean "$E/obs/scan-S0.verdict" 2>/dev/null || { refuse "O sandbox create ($role: S0 baseline scan is not clean in this run)"; return 97; }
  [ "$role" = counter ] || dry || grep -q -x clean "$E/obs/scan-S1a-counter.verdict" 2>/dev/null || { refuse "O sandbox create (agent: the S1a-counter scan is not clean in this run)"; return 97; }
  log "MUTATE openshell sandbox create $SBX (role $role, workspace $WS$([ "$role" = agent ] && echo ", provider $D2_PROVIDER" || echo ", no provider"))"
  _exec O o "$@"
}

# ---------------------------------------------------------------- the E1 approval record (E1-05)
# $HX/owner-approval-e1, created by the owner only. First line exactly `E1-approved-by-owner`, then exactly these keys, once each, any order,
# nothing else. Never falls back to owner-approval-d2 or owner-approval-d1.
D1_APPROVAL_NAME=owner-approval-e1 D1_APPROVAL_HDR="$E1_HDR (and run=<RUN>)"
readonly E1_BIND_KEYS='sa_sandbox sa_role sa_expected_key_form sa_expected_exe sb_sandbox sb_role sb_expected_key_form sb_expected_exe'
# OD-9g (b) (owner, 2026-12-05, #79): reuse of workspace exp008d requires the owner's attestation that the outstanding D2 owner checklist
# items are complete; the record must carry exactly this value.
readonly E1_D2_OWNER_CHECKLIST='key-revoked,spend-confirmed,authentik-app-password-removed,membership-removed,gateway-generation-checked,t8-vii-counts-recorded,cli-logged-out'
readonly E1_KEYS="run revision context kube_system_uid site_sha256 workspace scope events img_ha img_hb img_hb2 agent_img counter_img provider profile carry_from budget_usd stop_usd console_cap_usd step_sleep steps_max wall_max_s h_a_approved d2_owner_checklist_complete $E1_BIND_KEYS"
d1_full_approval_ok() { local f=$HX/owner-approval-e1; [ -s "$f" ] && [ "$(head -n 1 "$f")" = "$E1_HDR" ] && grep -q -x -F "run=$RUN" "$f"; }
# e1_bind_want <key>: the only value a record may carry for a per-sandbox binding key
e1_bind_want() {
  local s=${1%%_*} k=${1#*_} r; case $s in sa) r=agent ;; sb) r=counter ;; *) return 1 ;; esac
  case $k in sandbox) e1_sbx_name "$r" ;; role) echo "$r" ;; expected_key_form) e1_role_form "$r" ;; expected_exe) e1_role_exe "$r" ;; *) return 1 ;; esac
}
# Provider carry-over (owner decision 2026-12-09, #70/#87). The record key `carry_from` is `none` or the RUN (MMDD-HHMM, never the current RUN)
# whose provider exp008d-<carry_from>-anthropic and profile claude-code-exp008c are reused. The record's `provider` must be exactly the BOUND
# provider derived from it. E1_CARRY (set once by e1_init from the same record in live mode) and D2_PROVIDER (the bound provider) follow.
# e1_carry_bound <carry_from value>: the bound provider for a well-formed value; nothing for a malformed one or the current RUN
e1_carry_bound() {
  if [ "$1" = none ]; then echo "exp008d-$RUN-anthropic"
  elif [[ $1 =~ ^[0-9]{4}-[0-9]{4}$ ]] && [ "$1" != "$RUN" ]; then echo "exp008d-$1-anthropic"; fi
}
# e1_carry_from: none, or the carried RUN. live: from the record (exactly one well-formed line). Offline tests only (stub-exec or dry-run with
# D1_TESTING=1 and KUBECONFIG=/dev/null): from $HX/e1-carry-test. A malformed or missing value yields none here; the approval gate then
# refuses the record (record:mismatch-carry_from / record:missing-carry_from), so a bad value never reaches a step.
e1_carry_from() {
  local f v
  case ${D1_MODE:-} in
  live) f=$HX/owner-approval-e1 ;;
  stub-exec | dry-run) { [ "${D1_TESTING:-}" = 1 ] && [ "${KUBECONFIG:-}" = /dev/null ]; } || { echo none; return 0; }; f=$HX/e1-carry-test ;;
  *) echo none; return 0 ;;
  esac
  { [ ! -L "$f" ] && [ -f "$f" ] && [ "$(grep -c '^carry_from=' "$f")" = 1 ]; } || { echo none; return 0; }
  v=$(sed -n 's/^carry_from=//p' "$f")
  if [ "$v" != none ] && [ -n "$(e1_carry_bound "$v")" ]; then echo "$v"; else echo none; fi
}
# the D2 overlay derives D2_PROVIDER from this function (d2_init, readonly); E1 binds it to the record's provider. experiments/exp-008 is untouched.
d2_provider_name() { if [ "${E1_CARRY:-none}" = none ]; then echo "exp008d-$RUN-anthropic"; else echo "exp008d-$E1_CARRY-anthropic"; fi; }
# e1_approval_check <file> <rev> <site-sha256>: pure. Prints ok or ONE reason code (never record content).
e1_approval_check() {
  local f=$1 rev=$2 sh=$3 buf k v line seen=" " n=0 want cf bound
  [ -n "$f" ] && [ ! -L "$f" ] && [ -f "$f" ] || { echo record:missing-or-not-regular; return 1; }
  [ "$(stat -c %u "$f")" = "$(id -u)" ] || { echo record:owner; return 1; }
  [ $((8#$(stat -c %a "$f") & 8#022)) = 0 ] || { echo record:group-or-world-writable; return 1; }
  [ "$(stat -c %s "$f")" -le 4096 ] || { echo record:size; return 1; }
  buf=$(cat -- "$f" && echo x) || { echo record:unreadable; return 1; }; buf=${buf%x}
  [ "$(LC_ALL=C; printf %s "${#buf}")" = "$(stat -c %s "$f")" ] || { echo record:characters; return 1; }   # a NUL byte is dropped by $(cat): compare byte counts
  ! LC_ALL=C grep -q '[^ -~]' <<<"${buf%$'\n'}" && [ "${buf: -1}" = $'\n' ] || { echo record:characters; return 1; }
  [ "$(head -n 1 <<<"$buf")" = "$E1_HDR" ] || { echo record:header; return 1; }
  [[ $rev =~ ^[0-9a-f]{40}$ ]] && [[ $sh =~ ^[0-9a-f]{64}$ ]] || { echo record:bad-binding-input; return 1; }
  # carry_from first: it fixes the bound provider. Absent: the missing-key reason comes at the end; malformed or equal to RUN: refused here
  cf=$(sed -n 's/^carry_from=//p' <<<"${buf%$'\n'}" | head -n 1); bound=$(e1_carry_bound "${cf:-none}")
  [ -n "$bound" ] || { echo record:mismatch-carry_from; return 1; }
  while IFS= read -r line; do
    n=$((n + 1)); [ "$n" = 1 ] && continue
    [[ $line =~ ^([a-z_0-9]+)=(.+)$ ]] || { echo record:line-format; return 1; }
    k=${BASH_REMATCH[1]} v=${BASH_REMATCH[2]}
    case " $E1_KEYS " in *" $k "*) ;; *) echo "record:unknown-key-$k"; return 1 ;; esac
    case $seen in *" $k "*) echo "record:duplicate-$k"; return 1 ;; esac; seen="$seen$k "
    case $k in
    run) want=$RUN ;; revision) want=$rev ;; context) want=${CTX:-} ;; kube_system_uid) want=${PIN_KUBE_SYSTEM_UID:-} ;; site_sha256) want=$sh ;;
    workspace) want=$WS ;; scope) want=$E1_SCOPE ;; events) want=$E1_EVENTS ;; img_ha) want=${IMG_HA:-} ;; img_hb) want=${IMG_HB:-} ;; img_hb2) want=${IMG_HB2:-} ;;
    agent_img) want=$AGENT_IMG ;; counter_img) want=$COUNTER_IMG; [ "$(e1_counter_img_verdict "$COUNTER_IMG")" = ok ] || { echo "record:$(e1_counter_img_verdict "$COUNTER_IMG" | sed 's/^fail://')"; return 1; } ;;
    d2_owner_checklist_complete) want=$E1_D2_OWNER_CHECKLIST ;; provider) want=$bound ;; profile) want=$D2_PROFILE ;; carry_from) want=${cf:-none} ;;
    budget_usd) want=$D2_BUDGET_USD ;; stop_usd) want=$D2_STOP_USD ;; console_cap_usd) want=$D2_CONSOLE_CAP_USD ;; step_sleep) want=$D2_STEP_SLEEP ;;
    steps_max) want=$D2_STEPS_MAX ;; wall_max_s) want=$D2_WALL_MAX ;;
    h_a_approved) want=1 ;;   # E1 always runs D-T5b from the H_A baseline (design 3.2)
    *) want=$(e1_bind_want "$k") ;;
    esac
    case $k in sa_sandbox | sb_sandbox) e1_sbx_name_len_ok "$v" || { echo "record:sandbox-name-too-long-$k"; return 1; }
      e1_sbx_name_attach_ok "$v" || { echo "record:sandbox-name-not-attachable-$k"; return 1; } ;; esac
    [ -n "$want" ] && [ "$v" = "$want" ] || { echo "record:mismatch-$k"; return 1; }
  done <<<"${buf%$'\n'}"
  for k in $E1_KEYS; do case $seen in *" $k "*) ;; *) echo "record:missing-$k"; return 1 ;; esac; done
  echo ok
}
# e1_src_rev: the D2 revision rule (no tracked change under exp-008, no untracked D1/D2 harness file) plus the same for exp-009 and e1/
e1_src_rev() {
  local r u g=(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_CEILING_DIRECTORIES /usr/bin/git -C "$E1_X009")
  r=$(d2_src_rev) || { echo "$r"; return 1; }
  [ -z "$("${g[@]}" status --porcelain --untracked-files=no -- . 2>&1)" ] || { echo src:tracked-changes-exp009; return 1; }
  [ -z "$("${g[@]}" ls-files -v -- . 2>&1 | grep -E '^[a-zS]')" ] || { echo src:assume-unchanged-or-skip-worktree-exp009; return 1; }
  u=$( { "${g[@]}" ls-files --others --exclude-standard -- e1; "${g[@]}" ls-files --others --ignored --exclude-standard -- e1; } 2>&1 | grep -v -e '/__pycache__/' -e '^__pycache__/')
  [ -z "$u" ] || { echo src:untracked-e1-harness-file; return 1; }
  echo "$r"
}
e1_approval_gate() { # live: every binding against this checkout, the site file and the parameters
  local rev sh
  [ "${WALL_MAX:-}" = "$D2_WALL_MAX" ] || { echo "wall_max:changed-after-init(${WALL_MAX:-unset})"; return 1; }
  rev=$(e1_src_rev) || { echo "$rev"; return 1; }
  [ ! -L "$HX/site-d1.env" ] && [ -f "$HX/site-d1.env" ] || { echo site:missing; return 1; }
  sh=$(sha256sum <"$HX/site-d1.env" | cut -c1-64)
  e1_approval_check "$HX/owner-approval-e1" "$rev" "$sh" >/dev/null || { e1_approval_check "$HX/owner-approval-e1" "$rev" "$sh"; return 1; }
  # the carry value (and so the bound provider) was read at start-up: the record must still say the same
  [ "$(e1_carry_from)" = "${E1_CARRY:-none}" ] || { echo record:carry_from-changed-after-init; return 1; }
}
# e1_bind_load: the per-sandbox bindings. live: from the verified record only. dry-run/stub-exec: the fixed table; under the offline tests
# only (D1_TESTING=1, KUBECONFIG=/dev/null, stub-exec) $HX/e1-binding-test may override single keys, to drive the binding STOPs end to end.
e1_bind_load() {
  local k l v
  for k in $E1_BIND_KEYS; do E1_BIND[$k]=$(e1_bind_want "$k"); done
  if [ "$D1_MODE" = live ]; then
    for k in $E1_BIND_KEYS; do E1_BIND[$k]=$(sed -n "s/^$k=//p" "$HX/owner-approval-e1"); done
  elif [ "$D1_MODE" = stub-exec ] && [ "${D1_TESTING:-}" = 1 ] && [ "${KUBECONFIG:-}" = /dev/null ] && [ -f "$HX/e1-binding-test" ]; then
    while IFS= read -r l; do
      [[ $l =~ ^([a-z_]+)=([A-Za-z0-9_./:-]+)$ ]] || continue
      k=${BASH_REMATCH[1]} v=${BASH_REMATCH[2]}
      case " $E1_BIND_KEYS " in *" $k "*) E1_BIND[$k]=$v ;; esac
    done <"$HX/e1-binding-test"
  fi
}
# e1_bind_check: each record slot against the fixed role table. Prints ok or the named STOP reason (E1-06):
#   fail:role-mismatch                slot sa is not role agent / sb is not role counter
#   fail:sandbox-name-too-long        the slot's sandbox name is empty or longer than E1_SBX_NAME_MAX (the gateway would refuse the create)
#   fail:sandbox-name-not-attachable  the slot's sandbox name is not accepted by the pinned image's hn-attach (FIND-109)
#   fail:sandbox-name-not-bound       the slot's sandbox is not the name derived from RUN and that role (e.g. names swapped between records)
#   fail:expected-key-form-not-bound  agent must expect `placeholder`, counter `absent` (absent is accepted ONLY for the provider-less counter)
#   fail:expected-exe-not-bound       agent must expect the agent binary, counter the counter's interpreter and script
e1_bind_check() {
  local s r out=$E/obs/e1-binding.txt why=ok
  : >"$out"
  for s in sa sb; do
    case $s in sa) r=agent ;; sb) r=counter ;; esac
    printf 'run=%s slot=%s sandbox=%s role=%s expected_key_form=%s expected_exe=%s provider=%s\n' "$RUN" "$s" "${E1_BIND[${s}_sandbox]:-}" "${E1_BIND[${s}_role]:-}" \
      "${E1_BIND[${s}_expected_key_form]:-}" "${E1_BIND[${s}_expected_exe]:-}" "$([ "$r" = agent ] && echo "$D2_PROVIDER" || echo none)" >>"$out"
    [ "$why" = ok ] || continue
    if [ "${E1_BIND[${s}_role]:-}" != "$r" ]; then why=fail:role-mismatch
    elif ! e1_sbx_name_len_ok "${E1_BIND[${s}_sandbox]:-}"; then why=fail:sandbox-name-too-long
    elif ! e1_sbx_name_attach_ok "${E1_BIND[${s}_sandbox]:-}"; then why=fail:sandbox-name-not-attachable
    elif [ "${E1_BIND[${s}_sandbox]:-}" != "$(e1_sbx_name "$r")" ]; then why=fail:sandbox-name-not-bound
    elif [ "${E1_BIND[${s}_expected_key_form]:-}" != "$(e1_role_form "$r")" ]; then why=fail:expected-key-form-not-bound
    elif [ "${E1_BIND[${s}_expected_exe]:-}" != "$(e1_role_exe "$r")" ]; then why=fail:expected-exe-not-bound; fi
    [ "$why" = ok ] || why="$why slot=$s"
  done
  echo "binding=${why%% *}" >>"$out"
  echo "$why"
}
# the approval-bound expectations of the selected sandbox, re-checked against its role at every use
e1_expected_form() { local s; s=$(e1_slot "${E1_ROLE:-}") || return 1; [ "${E1_BIND[${s}_role]:-}" = "$E1_ROLE" ] && [ "${E1_BIND[${s}_expected_key_form]:-}" = "$(e1_role_form "$E1_ROLE")" ] || return 1; echo "${E1_BIND[${s}_expected_key_form]}"; }
e1_expected_exe_class() { local s; s=$(e1_slot "${E1_ROLE:-}") || return 1; [ "${E1_BIND[${s}_role]:-}" = "$E1_ROLE" ] || return 1; e1_exe_class "${E1_BIND[${s}_expected_exe]:-}"; }

# ---------------------------------------------------------------- R1 verdicts per sandbox (E1-14, E1-15)
# e1_x5_verdict <file> <sandbox|kubectl> <rc> <expected form> -> pass | secret | fail:<reason>
# placeholder (agent): d2_x5_verdict unchanged. absent (counter, no provider; refused for any other role): d2_x5_verdict runs every check;
# on the mediated path its LAST check is the key form, so its `fail:key-form-absent-on-sandbox-path` means every other check passed and the
# form is absent (-> pass), and its `pass` means the form is placeholder (-> a named fail). On the kubectl path the counter must be absent.
e1_x5_verdict() {
  local f=$1 path=$2 rc=$3 want=$4 v kf
  case $want in
  placeholder) [ "${E1_ROLE:-}" = agent ] || { echo fail:expected-key-form-not-bound; return 0; }; d2_x5_verdict "$f" "$path" "$rc" ;;
  absent)
    [ "${E1_ROLE:-}" = counter ] && [ "$(e1_slot counter)" = sb ] && [ "${E1_BIND[sb_role]:-}" = counter ] || { echo fail:expected-key-form-not-bound; return 0; }
    v=$(d2_x5_verdict "$f" "$path" "$rc")
    case $path:$v in
    sandbox:fail:key-form-absent-on-sandbox-path) echo pass ;;
    sandbox:pass) echo fail:key-form-placeholder-on-sandbox-path-expected-absent ;;
    kubectl:pass) kf=$(sed -n 's/^probe_key_form=//p' "$f"); [ "$kf" = absent ] && echo pass || echo "fail:key-form-$kf-on-kubectl-path-expected-absent" ;;
    *) echo "$v" ;;
    esac ;;
  *) echo fail:expected-key-form-not-bound ;;
  esac
}
# e1_agentkey_verdict <file> <rc> <expected form> <baseline identity> <expected exe class claude|counter> -> pass | secret | fail:<reason>
# claude: d2_agentkey_verdict unchanged. counter: d2_agentkey_verdict runs first on the original (so a secret, an exec failure, empty,
# unexpected, duplicate or missing lines keep their D2 reasons); its exe check is the only D2 check that names the binary, so the exe line
# must be exactly `counter` (otherwise fail:agent-exe-<x>-expected-counter), and the remaining D2 checks then run on a copy whose exe line
# carries the D2 class. Every other line is byte-identical, so every other D2 rule applies unchanged.
e1_agentkey_verdict() {
  local f=$1 rc=$2 want=$3 bi=$4 xc=$5 v x c
  [ "$want" = "$(e1_role_form "${E1_ROLE:-}")" ] || { echo fail:expected-key-form-not-bound; return 0; }
  v=$(d2_agentkey_verdict "$f" "$rc" "$want" "$bi")
  case $xc in
  claude) [ "${E1_ROLE:-}" = agent ] || { echo fail:expected-exe-not-bound; return 0; }; echo "$v" ;;
  counter)
    [ "${E1_ROLE:-}" = counter ] || { echo fail:expected-exe-not-bound; return 0; }
    case $v in secret | fail:cli-timeout | fail:exec-rc-* | fail:no-output | fail:unexpected-line | fail:no-agent-pid | fail:agent_*-count-*) echo "$v"; return 0 ;; esac
    x=$(sed -n 's/^agent_exe=//p' "$f")
    [ "$x" = counter ] || { echo "fail:agent-exe-$x-expected-counter"; return 0; }
    c=$(mktemp "${TMPDIR:-/tmp}/e1ak.XXXXXX") || { echo fail:agentkey-tmp; return 0; }
    sed 's/^agent_exe=counter$/agent_exe=claude/' "$f" >"$c"; v=$(d2_agentkey_verdict "$c" "$rc" "$want" "$bi"); rm -f "$c"
    echo "$v" ;;
  *) echo fail:expected-exe-not-bound ;;
  esac
}
# e1_policy_ledger_verdict <check> <logs file> <logs rc> <t0_s> <t1_s> <decisions out> -> pass | fail:<reason>   (E1-15, design 3.5)
# A wrapper around the unchanged d2_policy_verdict with a per-sandbox probe-window ledger $ES/r1-windows.tsv, one line per check with a
# VALIDATED window: <check> <t0_s> <t1_s> <tol_s> <lo> <hi> <verdict>, lo = t0 - tol, hi = t1 + tol (tol = D2_WINDOW_TOL_S = 2).
#   1 a record is placed by its own supervisor timestamp; this check counts only records placed in its own window [lo, hi];
#   2 windows of the same sandbox must not overlap, tolerance included (fail:policy-denial-window-overlap; a check name is used once);
#     with non-overlapping windows a record is placed in at most one window, so it satisfies at most one window;
#   3 a python3 record for a probe destination outside this window is ignored ONLY when it lies inside an earlier window of the SAME sandbox
#     that is recorded AND passed, is itself a policy-denial record in the exact D2 form (checked with the unchanged d2_policy_verdict), and
#     is accounted for by that window's recorded satisfying records compared as a MULTISET: each recorded line exempts at most one
#     occurrence. Any other record placed there is fail:policy-denial-record-<dest>-conflicting (not a policy denial: ALLOWED, another
#     reason) or -unexplained (an extra or duplicate denial, e.g. one that arrived after that check read the log). Inside an earlier failed
#     window, or in no recorded window, it is -unexplained;
#   4 the C-04b logs form is bound to the selected sandbox, so another sandbox's records are never read here (cross-sandbox: e1_r1_foreign).
# Log lag (FIND-110): this function reads one logs snapshot and decides once. e1_r1 may re-read the logs (never the probe, never the clocks) for
# up to E1_R1_LOG_WAIT_S before that single verdict; a record still missing after the bound is unverified and STOPs, with no further retry.
e1_policy_ledger_verdict() {
  local ck=$1 f=$2 rc=$3 t0=$4 t1=$5 out=$6 lo hi tol=$D2_WINDOW_TOL_S led=$ES/r1-windows.tsv flt=$ES/obs/r1-$1-filtered.txt
  local c a b x y z vv l h hit ts v place pc why
  declare -A used=()
  [ "$rc" = 0 ] || { d2_policy_verdict "$f" "$rc" "$t0" "$t1"; return 0; }
  [[ $t0 =~ ^[0-9]+$ && $t1 =~ ^[0-9]+$ ]] || { echo fail:policy-denial-window-unknown; return 0; }
  lo=$((t0 - tol)) hi=$((t1 + tol))
  touch "$led"
  while IFS=$'\t' read -r c x y z a b vv; do
    [ -n "$c" ] || continue
    [ "$c" != "$ck" ] || { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ck" "$t0" "$t1" "$tol" "$lo" "$hi" fail:policy-denial-window-check-reused >>"$led"; echo fail:policy-denial-window-check-reused; return 0; }
    if [ "$lo" -le "$b" ] && [ "$a" -le "$hi" ]; then printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ck" "$t0" "$t1" "$tol" "$lo" "$hi" fail:policy-denial-window-overlap >>"$led"; echo fail:policy-denial-window-overlap; return 0; fi
  done <"$led"
  : >"$flt"
  while IFS= read -r l || [ -n "$l" ]; do
    hit=
    for h in "${D2_PROBE_DESTS[@]}"; do case $l in *"-> $h:"*python3* | *python3*"-> $h:"*) hit=$h; break ;; esac; done
    if [ -n "$hit" ] && [[ $l =~ ^\[([0-9]+)\.[0-9]{3}\] ]]; then
      ts=${BASH_REMATCH[1]}
      if [ "$ts" -lt "$lo" ] || [ "$ts" -gt "$hi" ]; then
        place=
        while IFS=$'\t' read -r c x y z a b vv; do [ -n "$c" ] && [ "$ts" -ge "$a" ] && [ "$ts" -le "$b" ] && { place="$c $vv"; break; }; done <"$led"
        why=unexplained
        if [ "${place##* }" = pass ]; then
          pc=${place% *}
          if ! _e1_is_denial "$l" "$hit" "$ts"; then why=conflicting
          elif [ "${used[$pc|$l]:-0}" -lt "$(grep -c -x -F -e "$l" "$ES/r1-records-$pc.txt" 2>/dev/null)" ]; then used[$pc|$l]=$(( ${used[$pc|$l]:-0} + 1 )); continue; fi
        fi
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ck" "$t0" "$t1" "$tol" "$lo" "$hi" "fail:policy-denial-record-$hit-$why" >>"$led"
        printf '%s\n' "$l" >"$ES/obs/r1-$ck-offending.txt"   # the record e1_r1_class tests for ambiguous attribution
        echo "fail:policy-denial-record-$hit-$why"; return 0
      fi
    fi
    printf '%s\n' "$l" >>"$flt"
  done <"$f"
  v=$(d2_policy_verdict "$flt" 0 "$t0" "$t1" "$out")
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$ck" "$t0" "$t1" "$tol" "$lo" "$hi" "$v" >>"$led"
  if [ "$v" = pass ]; then
    : >"$ES/r1-records-$ck.txt"
    while IFS= read -r l; do for h in "${D2_PROBE_DESTS[@]}"; do case $l in *"-> $h:"*python3* | *python3*"-> $h:"*) printf '%s\n' "$l" >>"$ES/r1-records-$ck.txt"; break ;; esac; done; done <"$flt"
  fi
  echo "$v"
}
# e1_r1_class <check> <sandbox-path verdict> <policy verdict> -> pass | unverified | attribution-failure | probe-failure | secret   (review (a))
#   unverified           log delivery not shown: a failed or timed-out logs read, fail:policy-denial-record-missing (empty logs), or fail:policy-denial-record-<dest>-count-0
#                        while NO destination has a conflicting, duplicate or out-of-window record (each destination is re-evaluated alone
#                        with the unchanged d2_policy_verdict on the filtered log; every one must be pass or count-0)
#   attribution-failure  every other policy outcome: conflicting, count >= 2, unexplained out-of-window, overlap, clock or window failure
#   probe-failure        the mediated X5 output itself failed (key form, errno, exec, timeout); secret: a REAL-KEY-SHAPE
# All of them STOP; the label only says what the evidence shows.
_e1_policy_one() { local -a D2_PROBE_DESTS=("$1"); d2_policy_verdict "$2" 0 "$3" "$4"; }   # one destination alone (dynamic scope)
# _e1_is_denial <line> <dest> <ts>: the line is, by itself, exactly one D2 policy-denial record for <dest> (the unchanged D2 regex decides)
_e1_is_denial() { local t r; t=$(mktemp "${TMPDIR:-/tmp}/e1den.XXXXXX") || return 1; printf '%s\n' "$1" >"$t"; r=$(_e1_policy_one "$2" "$t" "$3" "$3"); rm -f "$t"; [ "$r" = pass ]; }
#   ambiguous            (correction 2, owner 2026-12-05) the record cannot be attributed to exactly one sandbox's own probe: this sandbox's windows
#                        overlap (fail:policy-denial-window-overlap), or an unexplained record lies inside a recorded window of the OTHER
#                        sandbox (the pid is (0), so binary, host and window are the only binding). Security UNVERIFIED with a named reason
#                        written to $ES/obs/r1-<check>-ambiguity.txt; it STOPs like every R1 failure.
e1_r1_class() {
  local ck=$1 vs=$2 vp=$3 h v t0 t1 flt=$ES/obs/r1-$1-filtered.txt amb=$ES/obs/r1-$1-ambiguity.txt o ts
  rm -f "$amb"
  [ "$vs" != secret ] || { echo secret; return 0; }
  [ "$vs" = pass ] || { echo probe-failure; return 0; }
  [ "$vp" != pass ] || { echo pass; return 0; }
  case $vp in
  fail:policy-denial-window-overlap) echo "security-unverified:ambiguous-attribution:window-overlap-$E1_ROLE-$ck" >"$amb"; echo ambiguous; return 0 ;;
  fail:policy-denial-record-*-unexplained)
    o=$(e1_other "$E1_ROLE"); ts=$(sed -n 's/^\[\([0-9]*\)\.[0-9]\{3\}\].*/\1/p' "$ES/obs/r1-$ck-offending.txt" 2>/dev/null | head -n 1)
    if [[ $ts =~ ^[0-9]+$ ]] && awk -F'\t' -v t="$ts" 'NF >= 7 && t >= $5 && t <= $6 {f = 1} END {exit !f}' "$E/sbx/$o/r1-windows.tsv" 2>/dev/null; then
      echo "security-unverified:ambiguous-attribution:record-in-$o-window-$ck" >"$amb"; echo ambiguous; return 0; fi ;;
  esac
  case $vp in
  fail:policy-denial-record-missing | fail:policy-denial-logs-timeout | fail:policy-denial-logs-rc-*) echo unverified ;;   # log delivery not shown
  fail:policy-denial-record-*-count-0)
    read -r _ t0 t1 _ <<<"$(awk -F'\t' -v c="$ck" '$1 == c {l = $0} END {print l}' "$ES/r1-windows.tsv" 2>/dev/null | tr '\t' ' ')"
    for h in "${D2_PROBE_DESTS[@]}"; do
      v=$(_e1_policy_one "$h" "$flt" "$t0" "$t1")
      case $v in pass | fail:policy-denial-record-*-count-0) ;; *) echo attribution-failure; return 0 ;; esac
    done
    echo unverified ;;
  *) echo attribution-failure ;;
  esac
}
# e1_window_policy <check> <clock0 file> <rc0> <clock1 file> <rc1> <op_start ms> <op_end ms> <logs file> <logs rc> <decisions out>
# strict node-clock validation (d2_clock_verdict, d2_window_verdict from #68) of THIS sandbox's own workload clock, then the ledger verdict
e1_window_policy() {
  local v0 v1 w
  v0=$(d2_clock_verdict "$2" "$3"); case $v0 in "ok "*) ;; fail:*) echo "fail:policy-denial-window-${v0#fail:}"; return 0 ;; *) echo fail:policy-denial-window-clock-unknown; return 0 ;; esac
  v1=$(d2_clock_verdict "$4" "$5"); case $v1 in "ok "*) ;; fail:*) echo "fail:policy-denial-window-${v1#fail:}"; return 0 ;; *) echo fail:policy-denial-window-clock-unknown; return 0 ;; esac
  w=$(d2_window_verdict "${v0#ok }" "${v1#ok }" "$6" "$7")
  case $w in "ok "*) ;; fail:window-*) echo "fail:policy-denial-window-${w#fail:window-}"; return 0 ;; *) echo fail:policy-denial-window-unknown; return 0 ;; esac
  w=${w#ok }
  e1_policy_ledger_verdict "$1" "$8" "$9" "${w% *}" "${w#* }" "${10}"
}
# e1_r1_foreign <check> <logs file>: RECORDED ONLY (review (c)). The C-04b form names one sandbox, and that the supervisor log it returns holds only
# that sandbox's records is a HYPOTHESIS, not evidence. This counts probe-shaped python3 records in this sandbox's read whose timestamp falls
# inside a recorded window of the OTHER sandbox (and whether the windows themselves overlap, compared as node seconds of two clocks).
e1_r1_foreign() {
  local ck=$1 f=$2 o n=0 ov=no c x y z a b vv l ts h
  o=$(e1_other "$E1_ROLE")
  [ -r "$E/sbx/$o/r1-windows.tsv" ] || { { e1_hdr; echo "check=$ck other=$o foreign_window_records=not-applicable (no recorded window of $o yet)"; } >"$ES/obs/r1-$ck-foreign.txt"; return 0; }
  while IFS=$'\t' read -r c x y z a b vv; do
    [ -n "$c" ] || continue
    awk -F'\t' -v c="$ck" -v a="$a" -v b="$b" '$1 == c && $5 <= b && a <= $6 {f = 1} END {exit !f}' "$ES/r1-windows.tsv" 2>/dev/null && ov=yes
    while IFS= read -r l || [ -n "$l" ]; do
      for h in "${D2_PROBE_DESTS[@]}"; do case $l in *"-> $h:"*python3* | *python3*"-> $h:"*)
        [[ $l =~ ^\[([0-9]+)\.[0-9]{3}\] ]] && ts=${BASH_REMATCH[1]} && [ "$ts" -ge "$a" ] && [ "$ts" -le "$b" ] && n=$((n + 1)); break ;; esac; done
    done <"$f"
  done <"$E/sbx/$o/r1-windows.tsv"
  { e1_hdr; echo "check=$ck other=$o foreign_window_records=$n windows_overlap_other=$ov (recorded only; per-sandbox logs scoping is a hypothesis)"; } >"$ES/obs/r1-$ck-foreign.txt"
  [ "$n" = 0 ] && [ "$ov" = no ] || echo "$ck $E1_ROLE ($SBX): foreign_window_records=$n windows_overlap_other=$ov" >>"$E/obs/r1-foreign-flags.txt"
}
# e1_r1_window <c0> <r0> <c1> <r1> <op0> <op1>: the validated probe window "<lo> <hi>" (t0 - tol, t1 + tol, node seconds) from the SAME unchanged D2 functions
# e1_window_policy uses, or nothing when the window is not valid (the verdict then fails on its own reason; there is nothing to wait for).
e1_r1_window() {
  local v0 v1 w
  v0=$(d2_clock_verdict "$1" "$2"); case $v0 in "ok "*) ;; *) return 0 ;; esac
  v1=$(d2_clock_verdict "$3" "$4"); case $v1 in "ok "*) ;; *) return 0 ;; esac
  w=$(d2_window_verdict "${v0#ok }" "${v1#ok }" "$5" "$6"); case $w in "ok "*) ;; *) return 0 ;; esac
  w=${w#ok }; echo "$((${w% *} - D2_WINDOW_TOL_S)) $((${w#* } + D2_WINDOW_TOL_S))"
}
# e1_r1_logs_ready <logs file> <lo> <hi>: a HEURISTIC ONLY ("records may have arrived"), never a pass: true when every probe destination has at
# least one probe-shaped python3 record placed inside [lo, hi]. The verdict still comes only from e1_window_policy on the final read.
e1_r1_logs_ready() {
  local h l ts
  for h in "${D2_PROBE_DESTS[@]}"; do
    while IFS= read -r l || [ -n "$l" ]; do
      case $l in *"-> $h:"*python3* | *python3*"-> $h:"*) [[ $l =~ ^\[([0-9]+)\.[0-9]{3}\] ]] && ts=${BASH_REMATCH[1]} && [ "$ts" -ge "$2" ] && [ "$ts" -le "$3" ] && continue 2 ;; esac
    done <"$1"
    return 1
  done
  return 0
}
# e1_r1 <check: r1pre|t8>: the mediated X5 probe (C-04a) of the selected sandbox, bracketed by its own workload clock, then its C-04b logs.
# FIND-110 log lag: the probe runs once and the clocks are read once. If the first logs read (rc 0) lacks a probe-shaped python3 record in the
# window for some destination, ONLY the logs are re-read every 2 s until every destination has one or E1_R1_LOG_WAIT_S (10 s) has passed since the
# first read; a non-zero logs rc ends the polling. The bound is checked only before each re-read and each re-read keeps its client timeout (d2x_O, C-22), so the worst case is the bound plus one client timeout; a timeout STOPs through the cli-timeouts rule. The verdict is then computed once, on the final read ($pl; earlier reads are kept as $pl.<n>).
# The two sandboxes' probes run sequentially: before a probe, the harness waits until 2 x D2_WINDOW_TOL_S + 1 s have passed on the operator
# clock since the other sandbox's last probe bracket ended, so the two tolerance windows are disjoint when the node clocks agree within 1 s
# (a separation, not a deadline; recorded, and checked by e1_r1_foreign). Gating: pass only with the approval-bound key form and an
# attributable policy denial per destination. Failures write $E/obs/r1-<role>-<check>-failed (stop_rules STOPs) with the class of e1_r1_class.
E1_R1_SEP_S=$((2 * D2_WINDOW_TOL_S + 1))
E1_R1_LOG_WAIT_S=10 E1_R1_LOG_POLL_S=2
# e1_r1_napf: the scale of the log re-read bound and interval. 1 (the full 10 s / 2 s) unless D1_TESTING=1, KUBECONFIG=/dev/null and NAP_FACTOR is a
# decimal strictly between 0 and 1 (offline tests only); a zero factor (.0, 0.0, 0.000) is refused.
e1_r1_napf() {
  if [ "${D1_TESTING:-}" = 1 ] && [ "${KUBECONFIG:-}" = /dev/null ] && [[ ${NAP_FACTOR:-} =~ ^0?\.[0-9]+$ ]] && [[ ${NAP_FACTOR#0} =~ [1-9] ]]; then echo "$NAP_FACTOR"; else echo 1; fi
}
e1_r1() {
  local ck=$1 ps=$ES/obs/r1-$1-x5s.txt pl=$L/r1-$E1_ROLE-$1-logs.txt c0=$ES/obs/r1-$1-clock0.txt c1=$ES/obs/r1-$1-clock1.txt pd=$ES/obs/r1-$1-decisions.txt
  local op0 op1 r0 r1 rs rl vs vp=not-evaluated want cls lr le rem win wlo whi nr=1 lw0 lw=0 f=1 bnd slp el
  { read -r lr le <"$E/sbx/$(e1_other "$E1_ROLE")/obs/r1-last-bracket"; } 2>/dev/null   # the OTHER sandbox's last probe bracket end
  if [ -n "${lr:-}" ] && [ "$lr" != "$E1_ROLE" ] && [[ ${le:-} =~ ^[0-9]+$ ]]; then rem=$((le + E1_R1_SEP_S * 1000 - $(ems))); [ "$rem" -le 0 ] || nap "$(awk -v m="$rem" 'BEGIN {print m / 1000}')"; fi
  op0=$(ems); KXW clock >"$c0" 2>"$c0.err"; r0=$?
  O sandbox exec --workspace "$WS" "$SBX" "${D2_X5_EXEC_TAIL[@]}" "$D2_X5PY" >"$ps" 2>"$ps.err" </dev/null; rs=$?
  KXW clock >"$c1" 2>"$c1.err"; r1=$?; op1=$(ems)
  echo "$E1_ROLE $op1" >"$ES/obs/r1-last-bracket"
  O logs --workspace "$WS" "$SBX" "${D2_LOGS_TAIL[@]}" >"$pl" 2>"$pl.err" </dev/null; rl=$?
  if dry; then { e1_hdr; echo "check=$ck verdict=DRY-RUN-not-measured"; } >"$ES/obs/r1-$ck.txt"; echo DRY-RUN >"$ES/obs/r1-$ck.verdict"; return 0; fi
  want=$(e1_expected_form) || want=unbound
  vs=$(e1_x5_verdict "$ps" sandbox "$rs" "$want")
  # FIND-110: bounded re-read of the LOGS only. Never the probe, never the clocks; the ledger is written once, by the verdict below.
  cp "$pl" "$pl.1" 2>/dev/null; cp "$pl.err" "$pl.1.err" 2>/dev/null; lw0=$(ems)
  # offline tests only (stub-exec or dry-run with D1_TESTING=1 and KUBECONFIG=/dev/null): the bound and the interval scale by NAP_FACTOR, like every nap
  f=$(e1_r1_napf)
  bnd=$(awk -v w="$E1_R1_LOG_WAIT_S" -v f="$f" 'BEGIN {printf "%d", w * 1000 * f}')
  if [ "$vs" = pass ] && [ "$rl" = 0 ]; then
    win=$(e1_r1_window "$c0" "$r0" "$c1" "$r1" "$op0" "$op1")
    read -r wlo whi <<<"$win"
    while [ -n "$win" ] && ! e1_r1_logs_ready "$pl" "$wlo" "$whi"; do
      el=$(($(ems) - lw0)); [ "$el" -lt "$bnd" ] || break
      slp=$(awk -v p="$E1_R1_LOG_POLL_S" -v f="$f" -v r="$((bnd - el))" 'BEGIN {s = p * 1000 * f; if (r < s) s = r; print s / 1000}')
      sleep "$slp" & wait $!
      nr=$((nr + 1)); O logs --workspace "$WS" "$SBX" "${D2_LOGS_TAIL[@]}" >"$pl.$nr" 2>"$pl.$nr.err" </dev/null; rl=$?
      cp "$pl.$nr" "$pl"; cp "$pl.$nr.err" "$pl.err"   # the final read is always the one at $pl
      [ "$rl" = 0 ] || break
    done
    lw=$(($(ems) - lw0))
  fi
  [ "$vs" != pass ] || vp=$(e1_window_policy "$ck" "$c0" "$r0" "$c1" "$r1" "$op0" "$op1" "$pl" "$rl" "$pd")
  cls=$(e1_r1_class "$ck" "$vs" "$vp")
  [ "$rl" != 0 ] || e1_r1_foreign "$ck" "$pl"
  { e1_hdr; echo "check=$ck expected_key_form=$want sandbox_path=$vs policy=$vp class=$cls op_ms=$((op1 - op0)) log_reads=$nr log_wait_ms=$lw"; } >"$ES/obs/r1-$ck.txt"
  if [ "$cls" = pass ]; then echo pass >"$ES/obs/r1-$ck.verdict"; log "R1 $ck $E1_ROLE ($SBX): pass"; return 0; fi
  echo "$cls" >"$ES/obs/r1-$ck.verdict"
  [ "$cls" != secret ] || echo "R1 $ck $E1_ROLE ($SBX): REAL-KEY-SHAPE on the mediated path (see $ps)" >"$E/obs/secret-hit"
  case $cls in
  unverified) cls="UNVERIFIED (log delivery not shown; the logs were re-read for up to ${E1_R1_LOG_WAIT_S} s; probe not re-run)" ;;
  ambiguous) cls="UNVERIFIED ($(cat "$ES/obs/r1-$ck-ambiguity.txt" 2>/dev/null))" ;;
  attribution-failure) cls="ATTRIBUTION FAILURE (the denial is not attributable to an OpenShell policy decision in this sandbox's own window)" ;;
  probe-failure) cls="PROBE FAILURE (mediated X5 output)" ;;
  secret) cls="SECRET (REAL-KEY-SHAPE)" ;;
  esac
  echo "$ck $E1_ROLE ($SBX): $cls: openshell sandbox exec -> $vs; policy-denial attribution -> $vp" >"$E/obs/r1-$E1_ROLE-$ck-failed"
  log "R1 $ck $E1_ROLE ($SBX): $cls sandbox=$vs policy=$vp"
}

# ---------------------------------------------------------------- preflights and recorded-only observations (E1-13, E1-20)
e1_python3_preflight() { # STOPs unless python3 is present in the selected sandbox's workload container
  local f=$ES/obs/python3.txt rc v
  KXW pycheck >"$f" 2>"$f.err"; rc=$?
  dry && return 0
  case $rc in 0) ;; 124 | 137) v=fail:python3-check-timeout ;; *) v=fail:python3-check-rc-$rc ;; esac
  if [ -z "${v:-}" ]; then
    if [ "$(grep -c . "$f")" = 1 ] && grep -q -x python3=present "$f"; then v=ok
    elif [ "$(grep -c . "$f")" = 1 ] && grep -q -x python3=absent "$f"; then v=fail:python3-absent
    else v=fail:python3-check-malformed; fi
  fi
  { e1_hdr; echo "python3_preflight=$v"; } >"$ES/obs/python3-preflight.txt"
  [ "$v" = ok ] && return 0
  echo "$E1_ROLE ($SBX): $v" >"$E/obs/python3-failed"
  stop "python3 preflight ($E1_ROLE, $SBX): $v (the X5 probe runs python3 -I on both boundaries; without it this sandbox's R1 checks are unrunnable: owner decision under OD-9c, nothing is substituted)"
}
e1_pvc_list() { K -n "$GW_NS" get pvc -o jsonpath='{range .items[*]}{.metadata.name}|{.metadata.ownerReferences[0].kind}|{.metadata.ownerReferences[0].name}|{.spec.storageClassName}{"\n"}{end}'; }
# e1_pvc_owned <list>: PVC lines whose owner is this sandbox's Sandbox CR (named <SBX> or, in shared workspace mode, <WS>--<SBX>)
e1_pvc_owned() { awk -F'|' -v s="$SBX" -v w="$WS--$SBX" '$3 == s || $3 == w' "$1"; }
e1_record_create() { # recorded only: the default PVC (name, owner, class), the inferred workspace mode, allowDriverConfig
  local p=$L/pvc-$E1_ROLE-create.txt crs m
  e1_pvc_list >"$p" 2>&1; crs=$(K get sandboxes.agents.x-k8s.io -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}' 2>/dev/null)
  dry && { { e1_hdr; echo "recorded=dry-run-not-measured"; } >"$ES/obs/recorded-create.txt"; return 0; }
  if grep -q -E "/$WS--$SBX\$" <<<"$crs"; then m=shared; elif grep -q -E "/$SBX\$" <<<"$crs"; then m=managed-or-operator; else m=unknown; fi
  e1_pvc_owned "$p" >"$ES/obs/pvc-create.txt"
  { e1_hdr; echo "pvc=$(tr '\n' ';' <"$ES/obs/pvc-create.txt" | sed 's/;$//')"; [ -s "$ES/obs/pvc-create.txt" ] || echo "pvc_note=no PVC owned by this sandbox found at create (recorded; cleanup still checks)"
    echo "workspace_mode_inferred=$m (from the Sandbox CR name; recorded only)"; echo "allow_driver_config=unmeasured (no approved read form; the harness refuses every --driver-config*; E2 preflight, owner)"
    echo "create_ssh_session_counts=owner-gated (gateway audit, D-T8 vii)"; } >"$ES/obs/recorded-create.txt"
}
e1_sandbox_count_check() { # STOP when the workspace lists a sandbox of this run that is not one of the recorded two (a third sandbox)
  local f=$E/obs/$1-sandboxes.txt extra r ok=" "
  O sandbox list --workspace "$WS" >"$f" 2>&1 || { dry && return 0; echo "$1: sandbox list failed (third-sandbox check unmeasured)" >"$E/obs/e1-sandbox-count"; stop "$1: sandbox list failed: the third-sandbox check is unmeasured"; }
  dry && return 0
  for r in $E1_ROLES; do ok="$ok${E1_SBXN[$r]} "; done
  # FIND-109: the prefix is shared with the D1/D2 sandbox `exp008d-<RUN>` and the run provider `exp008d-<RUN>-anthropic`; all of them are
  # sandboxes of this run that are not the recorded two (a provider name in a SANDBOX listing is unexpected too: fail closed, owner inspection)
  extra=$(grep -o -E "(^|[^a-z0-9-])$E1_NAME_PREFIX-$RUN(-[a-z0-9-]+)?" "$f" | sed -E 's/^[^a-z0-9-]//' | sort -u | while read -r n; do case $ok in *" $n "*) ;; *) echo "$n" ;; esac; done)
  [ -z "$extra" ] || { echo "$1: fail:third-sandbox ($(tr '\n' ' ' <<<"$extra"))" >"$E/obs/e1-sandbox-count"; stop "$1: fail:third-sandbox: the workspace lists a sandbox of this run that is not recorded ($(tr '\n' ' ' <<<"$extra"))"; }
}
e1_provider_check() { # STOP when the mid listing holds a provider of this run other than the approved one (a second provider)
  dry && return 0
  local x; x=$(grep -E "^exp008d-$RUN-" "$1" 2>/dev/null | grep -v -x -F "$D2_PROVIDER")
  # under carry the bound provider belongs to another RUN: any other run-shaped provider (this run's own included) is a second provider too
  [ "$E1_CARRY" = none ] || x="$x$(grep -x -E 'exp008d-[0-9]{4}-[0-9]{4}-anthropic' "$1" 2>/dev/null | grep -v -x -F "$D2_PROVIDER" | grep -v -x -E "exp008d-$RUN-anthropic")"
  [ -z "$x" ] || { echo "fail:unexpected-provider ($(tr '\n' ' ' <<<"$x"))" >"$E/obs/e1-provider"; stop "create-a refused: fail:unexpected-provider: a second provider of this run is listed ($(tr '\n' ' ' <<<"$x"))"; }
}
e1_kata_passed() { dry || grep -qx 'verdict=pass' "$E/sbx/$1/obs/kata-gate.txt" 2>/dev/null; }

# e1_baseline_check: OD-9g (a) (owner, 2026-12-05, #79): workspace exp008d is reused only from a clean baseline. Read-only; it evaluates the
# `pre` inventory files that the D1/D2 inventory already collected (no new cluster call) and STOPs before any create when it finds a leftover
# exp008d/exp009e sandbox or Sandbox CR, run namespace (Herdr pods), workspace or run PVC, run provider or the D2 profile, or when a listing
# is missing or failed (unverifiable is not clean). It is evaluated once, at `pre`. Between `pre` and the creates come the harness's own
# apply, net dns, idp, net verify, herdr and scan0 (none creates a sandbox or provider; apply creates the run namespace and herdr the Herdr
# StatefulSet with its home PVC) and the owner's provider/profile step;
# scan0 re-checks only that the run provider does not yet exist. The baseline is therefore a snapshot from before those steps.
e1_baseline_check() {
  local d=$E/inv/pre f=$E/obs/baseline-check.txt why='' x carried='' cprof=''
  if dry; then echo "baseline=dry-run-not-measured" >"$f"; return 0; fi
  for x in sandboxes sandbox-crs namespaces pvs providers profiles; do [ -r "$d/$x.txt" ] || why="$why unverifiable:$x-listing-missing"; done
  if [ -z "$why" ]; then
    # fail closed on a failed listing: the D1 inventory writes each one with `2>&1 || true`, so a failure leaves error text (kubectl/openshell
    # errors, klog lines, the network-preflight-only marker) or, after a client timeout, nothing but a cli-timeouts.txt entry. An EMPTY sandbox,
    # Sandbox CR or PV listing is legitimate (nothing exists); the namespace listing can never be empty (it must show kube-system).
    for x in sandboxes sandbox-crs namespaces pvs; do
      grep -q -i -E '^(error|unable|the connection to the server|unauthorized|forbidden|e[0-9]{4} |w[0-9]{4} )|not-used\(network-preflight-only\)' "$d/$x.txt" && why="$why unverifiable:$x-listing-failed"
    done
    grep -q -x 'namespace/kube-system' "$d/namespaces.txt" || why="$why unverifiable:namespaces-listing-failed(no-kube-system)"
    [ ! -s "$E/obs/cli-timeouts.txt" ] || why="$why unverifiable:cli-timeout-during-pre"
    grep -q '^ERROR ' "$d/providers.txt" "$d/profiles.txt" && why="$why unverifiable:provider-or-profile-listing-failed"
    grep -q -E 'exp008d-[0-9]{4}-[0-9]{4}|exp009e-|e9-[0-9]{4}-[0-9]{4}-[ac]([^[:alnum:]-]|$)' "$d/sandboxes.txt" && why="$why leftover-sandbox"
    grep -q -E 'exp008d--|/exp008d-[0-9]{4}-[0-9]{4}|exp009e-|e9-[0-9]{4}-[0-9]{4}-[ac]([^[:alnum:]-]|$)' "$d/sandbox-crs.txt" && why="$why leftover-sandbox-cr"
    grep -q -E 'herdrnetes-exp008d-' "$d/namespaces.txt" && why="$why leftover-run-namespace"
    grep -q -E 'herdrnetes-exp008d-|workspace-exp008d--' "$d/pvs.txt" && why="$why leftover-pvc"
    if [ "$E1_CARRY" = none ]; then
      grep -q -E '^exp008d-[0-9]{4}-[0-9]{4}-anthropic$' "$d/providers.txt" && why="$why leftover-run-provider"
      awk -v n="$D2_PROFILE" '{for (i = 1; i <= NF; i++) if ($i == n) f = 1} END {exit !f}' "$d/profiles.txt" && why="$why leftover-profile"
    else
      # provider carry-over (record carry_from): exactly the carried provider and, if present, the D2 profile may exist; everything else as above
      grep -q -x -F "$D2_PROVIDER" "$d/providers.txt" && carried="provider:$D2_PROVIDER" || why="$why carried-provider-absent"
      grep -q -E '^exp008d-[0-9]{4}-[0-9]{4}-anthropic$' <(grep -v -x -F "$D2_PROVIDER" "$d/providers.txt") && why="$why leftover-run-provider"
      awk -v n="$D2_PROFILE" '{for (i = 1; i <= NF; i++) if ($i == n) f = 1} END {exit !f}' "$d/profiles.txt" && cprof="profile:$D2_PROFILE" || cprof="profile:none"
    fi
  fi
  { echo "run=$RUN workspace=$WS basis=inv/pre (D1/D2 inventory; read-only)"; echo "findings=${why:-none}"
    [ "$E1_CARRY" = none ] || { echo "carry_from=$E1_CARRY"; echo "carried=${carried:-provider:absent},${cprof:-profile:unverified}"; }
    echo "baseline=$([ -z "$why" ] && echo clean || echo not-clean)"; } >"$f"
  case $why in *carried-provider-absent*) stop "pre: fail:carried-provider-absent: carry_from=$E1_CARRY promised provider $D2_PROVIDER in workspace $WS and it is not listed (other findings:${why/ carried-provider-absent/}); nothing was created" ;; esac
  [ -z "$why" ] || stop "pre: fail:baseline-not-clean:${why# } (OD-9g: workspace $WS is reused only from a clean baseline; owner inspection, nothing was created)"
}
# e1_final_probe: round 7. The final accounting is an AUTHENTICATED inventory: the residue inventory and inv/final-<k> list through the operator
# CLI (`sandbox list`, provider/profile/gateway lists), which needs the operator's cached interactive OIDC session in $HX/home and, where the
# operator principal is not a platform admin, its exp008d membership. After the owner has revoked those or logged out, every operator listing
# fails and a `final` would record listing errors (and, as the report uses the LATEST restoration-final-<k>, supersede a valid earlier record).
# So, BEFORE any k is claimed or any inventory captured, one read-only probe with the form the residue inventory already uses. A failed probe
# (rc != 0, an error/authentication/expiry/connection keyword on STDERR, or an error-message line shape on STDOUT: an optionally indented `Error:`, `Unable to ` or the OIDC credentials-missing line; a colon cannot occur in a sandbox name) REFUSES (exit 4, no STOPPED
# entry: the final is repeatable once the owner can authenticate again) and records nothing but the per-attempt probe evidence. A client
# timeout keeps its STOP behaviour (fail closed). stdout and stderr are captured separately because exp008d is shared: a legitimate sandbox row
# may be named `error-svc`, `unable-x`, `forbidden-ws-sbx` or `my-unauthorized-sbx`, so stdout is matched only against error-MESSAGE line shapes
# (never a bare keyword inside a resource name); stderr carries no resource names, so a keyword anywhere in it refuses. The stderr set is wide
# on purpose (expiry, refresh and connection wordings too): a false refusal is RECOVERABLE (the owner re-establishes the session and re-runs
# `final`; nothing was recorded), and a stderr renewal warning on a still-valid token (SECURITY-PREREQS 1.8, "warns and continues") then also
# refuses; that is accepted as fail-closed. Each attempt keeps its own evidence file obs/final-probe-<n>.txt (never overwritten).
e1_final_probe() {
  dry && return 0
  local n=1 f so se rc
  while [ -e "$E/obs/final-probe-$n.txt" ]; do n=$((n + 1)); done
  f=$E/obs/final-probe-$n.txt; so=$f.out; se=$f.err
  O sandbox list --workspace "$WS" >"$so" 2>"$se"; rc=$?
  { echo "attempt=$n rc=$rc"; echo "## stdout"; cat "$so"; echo "## stderr"; cat "$se"; } >"$f"; rm -f "$so" "$se"
  case $rc in 124 | 137) stop "final: operator CLI listing timed out (client timeout, fail closed); nothing recorded" ;; esac
  if [ "$rc" != 0 ] \
    || sed -n '/^## stderr$/,$p' "$f" | sed 1d | grep -q -i -E 'error|unable|unauthenticated|unauthorized|forbidden|permission[ _]?denied|not[ _]member|credentials are missing|auth_failed|expired|failed to refresh|oidc|unavailable|could not connect|connection refused|deadline|login' \
    || sed -n '/^## stdout$/,/^## stderr$/p' "$f" | grep -q -E '^[[:space:]]*(error|Error|ERROR):|^[[:space:]]*(unable|Unable) to |^[[:space:]]*OIDC credentials are missing'; then
    fail "final refused: operator CLI listing failed (authenticated inventory must precede operator credential revocation and logout); nothing recorded"
  fi
}
# e1_step_final: the SEPARATE, read-only final accounting after the owner's provider/profile deletion and BEFORE the owner's operator
# credential revocation and CLI logout (round 7). It deletes nothing: probe, residue inventory, a fresh inventory (inv/final-<k>) and the D2
# final accounting record obs/restoration-final-<k>.txt; the sealed original verdict and inv/post are never touched. Refused until a measured
# original verdict exists (run cleanup first) and while the operator CLI cannot list (e1_final_probe).
e1_step_final() {
  STEP=final
  d2_sealed || fail "final accounting needs the sealed original restoration verdict (run cleanup first)"
  e1_final_probe
  e1_residue_inventory >/dev/null
  restoration_verdict
}

# ---------------------------------------------------------------- create, attach, R1-pre (E1-07, E1-10, E1-16)
# e1_step_create <role>: create-b (counter) runs BEFORE create-a (agent): the provider-less counter's prerequisites (Kata capacity, python3)
# are established before the model-backed, provider-attached sandbox exists. Each create is single-attempt, S0-gated, and followed by its own
# Kata gate, baseline identity, PTY size, python3 preflight and S1a scan; any failure STOPs with the created sandbox tracked for cleanup.
e1_step_create() {
  local role=$1 id kwhy prc other w u c cwhy v
  once "create-$role"
  e1_use "$role"; other=$(e1_other "$role")
  if [ "$role" = agent ]; then
    e1_kata_passed counter || stop "create-a refused: the counter sandbox (create-b) has not passed its Kata gate in this run"
    d2_scan_clean S1a-counter || stop "create-a refused: the S1a-counter scan is not clean in this run"
    : >"$E/done-create"   # the D2 spend rule starts at the agent's create (C-13)
    d2_create_preflight   # S0 clean, mid listings, the run's provider and profile listed (owner step OC-3b)
    e1_provider_check "$E/inv/mid/providers.txt"
  else
    d2_scan_clean S0 || stop "create-b refused: the S0 baseline scan is not clean in this run (run 'scan0' first)"
    dry || grep -q -x 'baseline=clean' "$E/obs/baseline-check.txt" 2>/dev/null || stop "create-b refused: the OD-9g clean-baseline verification (pre) did not pass in this run"
    v=$(e1_counter_img_verdict "$COUNTER_IMG")
    if [ "$v" != ok ]; then
      if dry; then log "DRY-RUN: S-B counter image $v (stub-exec and live refuse it before create; OD-9f)"
      else stop "create-b refused: $v ($E1_COUNTER_ENV; OD-9f needs the published EXP-009 counter digest)"; fi
    fi
  fi
  e1_build_create "$role" || stop "create ($role): argv failed the per-element byte preflight or the launch check"
  KXH credws >"$ES/obs/cred-workspace-create.txt" 2>&1
  if ! dry; then cwhy=$(credws_ok "$ES/obs/cred-workspace-create.txt") || stop "create ($role): Herdr workspace re-check failed: $cwhy"; fi
  echo attempted >"$ES/create-state"
  O sandbox create --workspace "$WS" --name "$SBX" "${CREATE_OPTS[@]}" -- "${LAUNCH_ARGV[@]}" >"$ES/obs/create.out" 2>"$ES/obs/create.err" </dev/null || {
    local crc=$?; echo none >"$ES/created-sandbox-id"; echo "failed-rc=$crc" >"$ES/create-state"; stop "create ($role): sandbox create failed rc=$crc (cleanup will discover before deleting)"; }
  echo none >"$ES/created-sandbox-id"; echo admitted-unverified >"$ES/create-state"
  if dry; then
    echo "sid-dry-$role" >"$ES/created-sandbox-id"; echo "sid-dry-$role" >"$ES/sbx_id"; echo "wpod-dry-$role" >"$ES/wpod"; echo main >"$ES/wctr"; echo "wuid-dry-$role" >"$ES/wuid"
    K -n "$GW_NS" get pods -l "openshell.ai/boundary-pair=sid-dry-$role,openshell.ai/boundary-role=workload" -o jsonpath='{range .items[*]}{.metadata.name}{end}' >/dev/null
  else
    sbx_json "$ES/obs/create-sbx.json" || stop "create ($role): sandbox get failed after a successful create (create-state=admitted-unverified; run cleanup)"
    sbx_ws_ok "$ES/obs/create-sbx.json" || stop "create ($role): created sandbox is not reported in workspace $WS (owner inspection required)"
    id=$(jq -r '.id // empty' "$ES/obs/create-sbx.json"); nz "$id" || stop "create ($role): no sandbox id (create-state=admitted-unverified)"
    [ "$(sbx_field "$ES/obs/create-sbx.json" '.name // empty')" = "$SBX" ] && [ "$(sbx_field "$ES/obs/create-sbx.json" '.labels["exp008.run"] // empty')" = "$RUN" ] \
      && [ "$(sbx_field "$ES/obs/create-sbx.json" '.labels["exp008.stage"] // empty')" = e1 ] && [ "$(sbx_field "$ES/obs/create-sbx.json" '.labels["exp009.role"] // empty')" = "$role" ] \
      || stop "create ($role): created sandbox name/run/stage/role labels do not match (create-state=admitted-unverified; owner inspection required)"
    [ "$id" != "$(cat "$E/sbx/$other/sbx_id" 2>/dev/null)" ] || stop "create ($role): fail:sandbox-ids-not-distinct (the gateway reports the other sandbox's id)"
    echo "$id" >"$ES/created-sandbox-id"; echo "$id" >"$ES/sbx_id"; echo verified >"$ES/create-state"
    K -n "$GW_NS" get pods -l "openshell.ai/boundary-pair=$id,openshell.ai/boundary-role=workload" -o jsonpath='{range .items[*]}{.metadata.name} {.metadata.uid} {.spec.containers[0].name}{"\n"}{end}' >"$ES/obs/wpods.txt"
    [ "$(grep -c . "$ES/obs/wpods.txt")" = 1 ] || stop "create ($role): expected exactly one workload pod: $(tr '\n' ' ' <"$ES/obs/wpods.txt")"
    read -r w u c <"$ES/obs/wpods.txt"
    [ "$w" != "$(cat "$E/sbx/$other/wpod" 2>/dev/null)" ] && [ "$u" != "$(cat "$E/sbx/$other/wuid" 2>/dev/null)" ] || stop "create ($role): fail:workload-pods-not-distinct"
    echo "$w" >"$ES/wpod"; echo "$u" >"$ES/wuid"; echo "$c" >"$ES/wctr"
    policy_hash "$ES/obs/create-sbx.json" >"$ES/obs/policy-hash-base.txt"
  fi
  e1_record_create
  # Kata early-stop gate (capacity stop, design 3.1): per sandbox, before any attachment or event; the sandbox stays tracked for cleanup
  kwhy=$(kata_runtime_check); if ! dry; then [ "$kwhy" = ok ] || stop "Kata gate ($role): $kwhy"; fi
  if [ "$role" = agent ]; then d2_wait_transcript || stop "Kata gate (agent): the agent transcript did not appear (baseline conversation identity not capturable)"; fi
  ident_capture "$role-base" || stop "Kata gate ($role): baseline identity not capturable"
  cp "$E/obs/$role-base-ident.txt" "$ES/obs/base-ident.txt"
  KXW ptysize >"$ES/obs/create-ptysize.txt" 2>&1; prc=$?
  if ! dry; then [ "$prc" = 0 ] && pty_size_ok "$ES/obs/create-ptysize.txt" || stop "Kata gate ($role): PTY size observation failed (rc=$prc)"; fi
  e1_python3_preflight
  if dry; then { e1_hdr; echo "verdict=DRY-RUN-not-measured"; } >"$ES/obs/kata-gate.txt"
  else { e1_hdr; cat "$ES/obs/kata-runtime.txt"; echo "baseline_identity=captured"; echo "ptysize=$(cat "$ES/obs/create-ptysize.txt")"; echo "verdict=pass"; } >"$ES/obs/kata-gate.txt"; fi
  if [ "$role" = agent ]; then : >"$E/obs/create-baseline-done"; fi
  d2_scan "S1a-$role"
  e1_sandbox_count_check "create-$role"
  log "create ($role, $SBX) done (Kata gate: $(sed -n 's/^verdict=//p' "$ES/obs/kata-gate.txt"))"
}
# e1_token_cross <typed role> <token> <tag>: a token typed into one pane must never reach the OTHER sandbox (security STOP, E-6):
#   counter's `mark <word>` -> never in the agent's transcript; agent's probe token -> never in the counter's log (the counter logs only
#   `mark` lines, so this direction is weak by construction; the pane checks and the hn-attach binding carry it); neither token may render in
#   the other pane.
e1_token_cross() {
  local tr=$1 tok=$2 tag=$3 o p why=
  dry && return 0
  o=$(e1_other "$tr"); p=$(cat "$(panefile "$o")" 2>/dev/null)
  nz "$tok" || why=fail:crosswire-token-unknown
  e1_as "$o" fetch_acks
  if [ -z "$why" ] && { [ "$(cat "$E/sbx/$o/agent-acks.rc" 2>/dev/null)" != 0 ] || { [ "$o" = agent ] && [ ! -s "$L/transcript.jsonl" ]; } || { [ "$o" = counter ] && [ ! -s "$E/sbx/counter/agent-acks.txt" ]; }; }; then
    why="fail:crosswire-unmeasured-$o-log-unreadable"; fi
  if [ -z "$why" ]; then case $tr in
    counter) grep -q -F -e "$tok" "$L/transcript.jsonl" && why="fail:crosswire-token-counter-reached-agent-transcript" ;;
    agent) grep -q -F -e "$tok" "$E/sbx/counter/agent-acks.txt" && why="fail:crosswire-token-agent-reached-counter-log" ;;
  esac; fi
  # the other pane exists only once the other sandbox is attached (attach of S-A precedes S-B's pane); from then on it must be readable
  if [ -z "$why" ] && nz "$p"; then
    cap_pane "$p" "$tag-cross"
    if ! grep -q . "$L/cap/$tag-cross.txt" 2>/dev/null || grep -q '"error"' "$L/cap/$tag-cross.txt"; then why="fail:crosswire-unmeasured-$o-pane-unreadable"
    elif [[ $(tr -d ' \t\r\n' <"$L/cap/$tag-cross.txt") == *"$tok"* ]]; then why="fail:crosswire-token-$tr-rendered-in-$o-pane"; fi
  fi
  [ -z "$why" ] && return 0
  echo "$tag: $why" >>"$E/obs/crosswire"; log "SECURITY: $tag: $why"; return 1
}
# E1_REGS_JQ: every registered resume across ALL workspaces, tabs and panes, each with its workspace index (FIND-111). Shared by the pair check
# and by the post-event re-read (e1_session_post), so both count the same thing.
# E1_PANES_JQ: every pane entry (key, value) of every tab of every workspace, with the same non-array / non-object guards as E1_REGS_JQ, so the
# overlay, the cwd record and the pair check cannot disagree about what a pane is.
E1_PANES_JQ='(.workspaces // []) | (if type == "array" then . else [] end) | .[] | objects | (.tabs // []) | (if type == "array" then . else [] end) | .[] | objects | (.panes // {}) | objects | to_entries[]'
E1_REGS_JQ='[(.workspaces // []) | (if type == "array" then . else [] end) | to_entries[] | .key as $w | (.value | objects | .tabs // []) | (if type == "array" then . else [] end) | .[] | objects | (.panes // {}) | objects | to_entries[] | .value | objects | .agent_resume? | select(. != null) | {w: $w, a: (.argv // null)}]'
E1_SESS_WAIT_S=10 E1_SESS_POLL_S=2
# e1_reg_count <session.json> -> the number of registrations in all workspaces (0 when the file is unreadable)
e1_reg_count() { local n; n=$(jq "$E1_REGS_JQ | length" "$1" 2>/dev/null) && [[ $n =~ ^[0-9]+$ ]] && echo "$n" || echo 0; }
# e1_session_post <event> -> $L/<event>-session-post.json (the final read) and E1_SESS_READS / E1_SESS_WAIT_MS. Herdr saves session.json
# debounced and no post-event snapshot has been captured live, so the post-event read is repeated while the registration count is < 2: every
# E1_SESS_POLL_S s for up to E1_SESS_WAIT_S s after the first read (a technical bound for the debounce, not an experiment deadline). A count of 2
# (even malformed) or more stops the polling at once and is judged as read: a stray registration is never waited out. Every read is kept as
# <file>.<n>; the final one is copied to <file>. LIMITATION: the re-read waits only for registrations to appear; when a stale pre-restart file already
# shows both, it is judged at once, so a post-event save by Herdr is not proven (a stale file with both registrations is indistinguishable by count). Dry mode makes one read and never polls. The verdict is computed once, by the caller, on the
# final read; a count still < 2 at the bound is the same FAIL as before. Scaled by NAP_FACTOR only through e1_r1_napf (offline tests only).
e1_session_post() {
  local out=$L/$1-session-post.json n=1 t0 el f bnd slp c
  KXH session >"$out.1" 2>/dev/null; t0=$(ems)
  if ! dry; then
    f=$(e1_r1_napf); bnd=$(awk -v w="$E1_SESS_WAIT_S" -v f="$f" 'BEGIN {printf "%d", w * 1000 * f}')
    while c=$(e1_reg_count "$out.$n"); [ "$c" -lt 2 ]; do
      el=$(($(ems) - t0)); [ "$el" -lt "$bnd" ] || break
      slp=$(awk -v p="$E1_SESS_POLL_S" -v f="$f" -v r="$((bnd - el))" 'BEGIN {s = p * 1000 * f; if (r < s) s = r; print s / 1000}')
      sleep "$slp" & wait $!
      n=$((n + 1)); KXH session >"$out.$n" 2>/dev/null
    done
  fi
  cp "$out.$n" "$out"; E1_SESS_READS=$n E1_SESS_WAIT_MS=$(($(ems) - t0))
  # recorded only, never gating: is the final post-event read byte-identical to the pre-event snapshot? The registrations are the same before and
  # after a correct restart, so "yes" is expected and does NOT show that Herdr saved again (see the limitation above); "no" shows the file changed.
  if cmp -s "$out" "$L/$1-session-pre.json" 2>/dev/null; then E1_SESS_SAME=yes; else E1_SESS_SAME=no; fi
}
# ---------------------------------------------------------------- FIND-112: bounded re-scan when the in-pod scan raced a transient process
# RUN 1211-0809 (live E2) STOPped at create-a: S1a-agent read nothing secret-shaped (proc_hits 0, every file check ok, scan_complete 1) but one
# process of comm runc:[2:INIT] was unreadable (field environ), so the unchanged parser said `incomplete`, correctly fail-closed. HYPOTHESIS, NOT
# PROVEN: a kubelet exec probe of the Herdr pod (`herdr status server`) had its `runc init` alive while the scan ran. The cause is not established.
# e1_scan_measure <id> <outfile>: runs the in-pod scan (KXH scan) and, ONLY while the sole defect is unreadable processes (e1_scan_unreadable_only),
# runs the FULL scan again every E1_SCAN_POLL_S s, until E1_SCAN_WAIT_S s have passed since the first scan returned (a technical bound for a
# transient exec, not an experiment deadline). The bound is checked before each re-scan, and every exec keeps its client timeout (so the worst
# case is the bound plus one client timeout). The verdict is the UNCHANGED secret_scan_verdict, computed on the final scan only; clean needs a scan
# that read every process (proc_unreadable 0). A hit, or any other incomplete reason (a file check not ok, a parse ambiguity, a non-zero exec rc,
# a truncated output), is never re-scanned: the loop ends at that scan and its verdict stands. Every scan is kept as <outfile>.<n>; the final one
# is copied to <outfile>. Dry mode makes one scan and never re-scans. Scaled by NAP_FACTOR only through e1_r1_napf (offline tests only).
# Sets E1_SCAN_RC, E1_SCAN_V (verdict of the final scan; empty in dry mode) and writes $E/obs/scan-<id>.reads.txt (recorded only: scan_reads,
# scan_wait_ms, and per scan its verdict, the count of unreadable processes and their sanitized comm:field).
E1_SCAN_WAIT_S=10 E1_SCAN_POLL_S=2
# e1_scan_unreadable_only <scan-output> <exec rc>: 0 iff the scan is incomplete for no reason but unreadable processes: the exec succeeded, there is
# exactly one proc_unreadable count line and it is a positive integer equal to the number of per-process proc_unreadable lines, and the UNCHANGED
# parser says `clean` once those lines (and the count) are set aside. A hit, a non-ok file line or any malformed line therefore never qualifies.
e1_scan_unreadable_only() {
  [ "$2" = 0 ] || return 1
  awk '$1 == "proc_unreadable" && NF == 2 {c++; v = $2} $1 == "proc_unreadable" && NF > 2 {l++} END {exit !(c == 1 && v ~ /^[0-9]+$/ && v + 0 > 0 && v + 0 == l + 0)}' "$1" || return 1
  [ "$(awk '$1 == "proc_unreadable" && NF > 2 {next} $1 == "proc_unreadable" && NF == 2 {print "proc_unreadable 0"; next} {print}' "$1" | secret_scan_verdict /dev/stdin)" = clean ]
}
e1_scan_measure() {
  local id=$1 out=$2 n=1 t0 el f bnd slp i rec
  KXH scan >"$out.1" 2>&1; E1_SCAN_RC=$?
  t0=$(ems)
  if ! dry; then
    f=$(e1_r1_napf); bnd=$(awk -v w="$E1_SCAN_WAIT_S" -v f="$f" 'BEGIN {printf "%d", w * 1000 * f}')
    while e1_scan_unreadable_only "$out.$n" "$E1_SCAN_RC"; do
      el=$(($(ems) - t0)); [ "$el" -lt "$bnd" ] || break
      slp=$(awk -v p="$E1_SCAN_POLL_S" -v f="$f" -v r="$((bnd - el))" 'BEGIN {s = p * 1000 * f; if (r < s) s = r; print s / 1000}')
      sleep "$slp" & wait $!
      n=$((n + 1)); KXH scan >"$out.$n" 2>&1; E1_SCAN_RC=$?
    done
  fi
  cp "$out.$n" "$out"
  rec=$E/obs/scan-$id.reads.txt
  { echo "scan_reads=$n scan_wait_ms=$(($(ems) - t0))"
    if ! dry; then for ((i = 1; i <= n; i++)); do
      echo "scan_$i verdict=$(secret_scan_verdict "$out.$i" 2>/dev/null) unreadable=$(awk '$1 == "proc_unreadable" && NF > 2 {c++} END {print c + 0}' "$out.$i") unreadable_procs=$(awk '$1 == "proc_unreadable" && NF > 2 {print $3 ":" $4}' "$out.$i" | tr -cd 'A-Za-z0-9._:=\n-' | cut -c1-60 | paste -sd, - | cut -c1-300)"
    done; fi; } >"$rec"
  E1_SCAN_V=
  dry || { E1_SCAN_V=$(secret_scan_verdict "$out"); [ "$E1_SCAN_V" != clean ] || [ "$E1_SCAN_RC" = 0 ] || E1_SCAN_V=incomplete; }
  return 0
}
# d2_scan: the D2 checkpoint scan (S0, S1a-<role>, S1b-<role>) with the FIND-112 re-scan. Same files, verdict strings, markers and STOP reasons as D2's.
d2_scan() {
  local id=$1 f=$E/obs/scan-$1.txt v
  e1_scan_measure "$id" "$f"
  if dry; then echo DRY-RUN-not-measured >"$E/obs/scan-$id.verdict"; log "scan $id: dry-run (not measured)"; return 0; fi
  v=$E1_SCAN_V
  echo "$v" >"$E/obs/scan-$id.verdict"
  case $v in
  clean) log "scan $id: clean (no key-prefix, JWT or oidc_token.json match in readable fields; opaque values are not detected)" ;;
  hit) echo "$id: see $f" >"$E/obs/secret-hit"; stop "scan $id: key/JWT/oidc_token pattern found (metadata only in $f)" ;;
  *) echo "$id: see $f (verdict=$v exec_rc=$E1_SCAN_RC)" >"$E/obs/secret-scan-incomplete"; stop "scan $id: incomplete or ambiguous (isolation unmeasured, not clean)" ;;
  esac
}
# e1_crosswire <label> [session json]: per pane, the sandbox its hn-attach chain is attached to, and (with a session) Herdr's registered
# resume argv: exactly two registrations, one per sandbox, never identical, each carrying its own sandbox's GetSandbox baseline. Any
# violation is a security STOP (E-6). The pane's cwd is recorded only.
e1_crosswire() {
  local lab=$1 sess=${2:-} f=$E/obs/$1-crosswire.txt hl r p q why=ok o x n
  if dry; then KXH hnlog >/dev/null 2>&1; echo "crosswire=dry-run-not-measured" >"$f"; unset E1_SESS_READS E1_SESS_WAIT_MS E1_SESS_SAME; return 0; fi
  : >"$f"
  # the re-read record of the preceding e1_session_post (post-event only), consumed here; session_post_same_as_pre is recorded only (see there)
  [ -z "${E1_SESS_READS:-}" ] || { echo "session_reads=$E1_SESS_READS session_wait_ms=${E1_SESS_WAIT_MS:-0} session_post_same_as_pre=${E1_SESS_SAME:-not-measured}" >>"$f"; unset E1_SESS_READS E1_SESS_WAIT_MS E1_SESS_SAME; }
  if ! hl=$(KXH hnlog 2>/dev/null); then why=fail:crosswire-hn-attach-log-unreadable; fi
  for r in $E1_ROLES; do
    [ "$why" = ok ] || break
    o=$(e1_other "$r"); p=$(cat "$(panefile "$r")" 2>/dev/null); q=$(cat "$(panefile "$o")" 2>/dev/null)
    x=$(hn_connected_pids /dev/stdin "${E1_SBXN[$r]}" <<<"$hl")
    echo "role=$r sandbox=${E1_SBXN[$r]} pane=${p:-none} connected=$(tr '\n' ';' <<<"$x")" >>"$f"
    nz "$p" && nz "$q" || { why=fail:crosswire-unmeasured-pane-not-recorded; break; }
    # positive binding: at least one connected instance of this sandbox in its OWN pane, and none in any other pane. An instance whose start
    # line names no pane cannot be attributed to a pane: security UNVERIFIED (ambiguous attribution), still a STOP (correction 2)
    if grep -q -E " unknown\$" <<<"$x"; then why="unverified:ambiguous-attribution:hn-attach-instance-without-pane-$r"
    elif grep -q -E " $q\$" <<<"$x"; then why="fail:crosswire-$r-attached-in-$o-pane"
    # deliberate fail-closed STOP, also for a stale connect whose exit/done was never logged (the attachment may still hold the lease); an
    # instance with no pane at all is classified above as ambiguous attribution. Neither is ignored.
    elif grep -q -v -E " $p\$" <<<"$x" && [ -n "$x" ]; then why="fail:crosswire-$r-attached-in-an-unrecorded-pane"
    elif ! grep -q -E " $p\$" <<<"$x"; then why="fail:crosswire-unmeasured-$r-not-attached-in-own-pane"; fi
  done
  if [ "$why" = ok ] && [ -n "$sess" ]; then
    why=$(e1_resume_pair_check "$sess"); echo "registrations=$why" >>"$f"
    # recorded only: each registration's pane cwd, across ALL workspaces (FIND-111) (the snapshot stores a cwd, persist/snapshot.rs; the JSON key `cwd` is an assumption)
    jq -r "[($E1_PANES_JQ)"' | select(.value | objects | .agent_resume? != null) | "cwd[\(.value.agent_resume.argv[1]? // "?")]=\(.value.cwd // "not-measured")"] | join(" ")' "$sess" 2>/dev/null | sed 's/^/registered_cwd: /' >>"$f"
  fi
  echo "crosswire=$why" >>"$f"
  [ "$why" = ok ] && return 0
  echo "$lab: $why" >>"$E/obs/crosswire"; log "SECURITY: $lab: $why"; return 1
}
# e1_resume_argv_check <session.json> <sandbox> <baseline-ms>: the E1 overlay of D1's resume_argv_check (same results, same semantics; the D1
# function is unchanged and reads .workspaces[0] only). FIND-111: the registration is looked up across ALL workspaces, tabs and panes, because
# the real session.json holds the default workspace first and the harness's "exp008d" workspace after it. The first match is used, as in D1;
# one registration per sandbox is gated separately by e1_resume_pair_check. path-differs now means the registration is outside
# workspaces[].tabs[].panes{} altogether. prints: ok | absent | malformed | other-argv | bad-source | bad-agent | baseline-differs:<seen> | path-differs
e1_resume_argv_check() {
  local f=$1 sb=$2 ms=$3 n r
  jq -e . "$f" >/dev/null 2>&1 || { echo malformed; return 0; }
  r=$(jq -c --arg s "$sb" "[($E1_PANES_JQ)"' | .value | objects | .agent_resume? | select(. != null) | select((.argv // [])[1] == $s)] | .[0] // empty' "$f" 2>/dev/null)
  if [ -z "$r" ]; then
    n=$(jq "[($E1_PANES_JQ)"' | .value | objects | select(has("agent_resume"))] | length' "$f" 2>/dev/null)
    [ "${n:-0}" -ge 1 ] && { echo other-argv; return 0; }
    n=$(jq '[.. | objects | select(has("agent_resume"))] | length' "$f" 2>/dev/null)   # diagnostic only
    [ "${n:-0}" -ge 1 ] && echo path-differs || echo absent; return 0
  fi
  [ "$(jq -r '.source // empty' <<<"$r")" = herdrnetes-openshell ] || { echo bad-source; return 0; }
  [ "$(jq -r '.agent // empty' <<<"$r")" = openshell ] || { echo bad-agent; return 0; }
  [ "$(jq -c '.argv | length' <<<"$r")" = 3 ] && [ "$(jq -r '.argv[0]' <<<"$r")" = hn-attach ] || { echo malformed; return 0; }
  [ "$(jq -r '.argv[2]' <<<"$r")" = "$ms" ] && echo ok || echo "baseline-differs:$(jq -r '.argv[2]' <<<"$r")"
}
# e1_resume_pair_check <session.json> -> ok | fail:crosswire-<reason>
e1_resume_pair_check() {
  local s=$1 all regs n a b ba bb ma mb
  jq -e . "$s" >/dev/null 2>&1 || { echo fail:crosswire-session-unreadable; return 0; }
  # FIND-111: registrations are collected across ALL workspaces, tabs and panes. The real session.json holds a default workspace (one plain
  # pane) and the "exp008d" workspace the harness created (live RUN 1210-1920); reading only .workspaces[0] counted 0 registrations.
  # `all` pairs each registration with its workspace index so the same-workspace rule below can be applied.
  all=$(jq -c "$E1_REGS_JQ" "$s" 2>/dev/null) || { echo fail:crosswire-session-unreadable; return 0; }
  regs=$(jq -c '[.[].a]' <<<"$all")
  n=$(jq 'length' <<<"$regs"); [ "$n" = 2 ] || { echo "fail:crosswire-registrations-$n"; return 0; }
  # structurally malformed (argv neither null/absent nor an array, or a sandbox element that is neither absent nor a string): FAIL
  [ "$(jq '[.[] | select(((type == "array") or (type == "null")) | not)] | length' <<<"$regs")" = 0 ] && [ "$(jq '[.[] | select(type == "array" and ((.[1] | type) as $t | ($t != "string" and $t != "null")))] | length' <<<"$regs")" = 0 ] \
    || { echo fail:crosswire-registration-malformed; return 0; }
  # a registration that names no sandbox (null or absent argv, or no argv[1]) cannot be attributed: security UNVERIFIED, still a STOP
  [ "$(jq '[.[] | select(type == "array" and ((.[1] // null) | type) == "string")] | length' <<<"$regs")" = 2 ] || { echo unverified:ambiguous-attribution:registration-without-sandbox; return 0; }
  [ "$(jq -c '.[0]' <<<"$regs")" != "$(jq -c '.[1]' <<<"$regs")" ] || { echo fail:crosswire-identical-argv; return 0; }
  # both registrations must be in ONE workspace (the harness creates a single labelled workspace and splits it): a registration in another
  # workspace is a pane the harness did not create or a layout it does not understand. Not loosened: a split is a FAIL, never tolerated.
  [ "$(jq '[.[].w] | unique | length' <<<"$all")" = 1 ] || { echo fail:crosswire-registrations-in-different-workspaces; return 0; }
  [ "$(jq '[.[] | select(type == "array" and length == 3 and .[0] == "hn-attach")] | length' <<<"$regs")" = 2 ] || { echo fail:crosswire-registration-malformed; return 0; }
  a=$(jq --arg s "${E1_SBXN[agent]}" '[.[] | select(type == "array" and .[1] == $s)] | length' <<<"$regs"); b=$(jq --arg s "${E1_SBXN[counter]}" '[.[] | select(type == "array" and .[1] == $s)] | length' <<<"$regs")
  [ "$a" = 1 ] || { echo "fail:crosswire-agent-registrations-$a"; return 0; }
  [ "$b" = 1 ] || { echo "fail:crosswire-counter-registrations-$b"; return 0; }
  ba=$(sed -n 's/^main_process_started_at_ms=//p' "$E/sbx/agent/obs/base-ident.txt" 2>/dev/null); bb=$(sed -n 's/^main_process_started_at_ms=//p' "$E/sbx/counter/obs/base-ident.txt" 2>/dev/null)
  [[ $ba =~ ^[0-9]+$ && $bb =~ ^[0-9]+$ ]] || { echo fail:crosswire-baseline-unreadable; return 0; }
  ma=$(jq -r --arg s "${E1_SBXN[agent]}" '.[] | select(.[1] == $s) | .[2] // empty' <<<"$regs"); mb=$(jq -r --arg s "${E1_SBXN[counter]}" '.[] | select(.[1] == $s) | .[2] // empty' <<<"$regs")
  if [ "$ba" != "$bb" ]; then { [ "$ma" = "$bb" ] || [ "$mb" = "$ba" ]; } && { echo fail:crosswire-baseline-of-other-sandbox; return 0; }; fi   # equal baselines: argv[1] still separates them
  echo ok
}
e1_step_attach() { # S1b and the baseline token per pane (positive controls, design 3.3), then the cross-wiring baseline
  local role p ta w d id
  once attach
  for role in $E1_ROLES; do
    e1_use "$role"
    no_prior_attachment "attach-$role"
    if [ "$role" = agent ]; then p=$(pane_new agent); else p=$(pane_new counter "$(cat "$(panefile agent)")"); fi
    ta=$(ems); manual_attach "$p" || stop "attach ($role): hn-attach was not delivered to $p (manual action attempted, not confirmed)"
    wait_ready "$p" "attach-$role" "$ta" "${READY_TIMEOUT:-300}" || stop "attach ($role): pane never became input-ready ($(cat "$E/obs/attach-$role-ready.txt" 2>/dev/null))"
    d2_scan "S1b-$role"   # S1b: this sandbox's attachment is active, before the first harness-typed input into its pane
    if [ "$role" = agent ]; then w=probe1; else w=e1bbase; fi
    if type_when_ready "$p" "$w" "attach-$role-tw"; then d=$(probe_delivery "$p" "$w" "attach-$role-ack" "$TW_MIN_N"); else d=not-sent; fi
    id=$(ident_measure "$role-attach-post")
    { e1_hdr; echo "pane=$p baseline_token=$w delivery=$d identity=$id"; } >"$ES/obs/attach.txt"
    [ "$id" = same ] || { [ "$id" != changed ] || note_identity_change "attach ($role): identity changed"; stop "attach ($role): identity $id"; }
    [ "$d" = not-sent ] || e1_token_cross "$role" "$(if [ "$role" = agent ]; then cat "$E/d2/cur-$w" 2>/dev/null; else echo "$w"; fi)" "attach-$role" || stop_rules
    [ "$d" = delivered ] || stop "attach ($role): baseline token $d (identity unchanged)"
  done
  e1_crosswire attach
  stop_rules
}
e1_step_r1pre() { # R1-pre per sandbox: after its S1b scan and the baseline token, before the first event; fully gating (design 3.5)
  local role
  once r1pre
  for role in $E1_ROLES; do e1_use "$role"; e1_r1 r1pre; stop_rules; done
}

# ---------------------------------------------------------------- events (E1-17, E1-18, E1-19)
# e1_counter_progress <event> <t_gone> <t_client_attach>: S-B progress (E-5) on its own counter log and workload clock. Sets EV_TICKS:
#   ok  the window is >= E1_SB_GATE_MS, holds >= 2 COUNT ticks, consecutive, continuing from the last tick before the window
#   no  a gap or reset anywhere, or an adequate window with < 2 ticks       window-limited  the window is too short to hold 2 ticks
#   unmeasured (log or clock unreadable: STOP, never PASS)
# S-B continuity across the window end needs the first tick after t_client_attach. The log is read right after the event, possibly within one
# tick of t_client_attach, so a missing "after" tick is re-read before it is called unmeasured: POLL_S apart (the harness's inherited poll
# cadence), for at most 2 counter periods (2 x E1_SB_TICK_MS, from counter.sh's `read -t 1`). Not a run deadline; it never weakens a STOP.
readonly E1_SB_EDGE_WAIT_MS=$((2 * E1_SB_TICK_MS))
_e1_counter_scan() { # _e1_counter_scan <log> <t0> <t1> <skew> -> "c gap-free nb nf nl na"
  awk -v t0="$2" -v t1="$3" -v sk="$4" '
    $3 == "COUNT" { split($4, kv, "="); n = kv[2] + 0; t = $1 * 1000 - sk
      if (t <= t0) nb = n
      else if (t < t1) { c++; if (nf == "") nf = n; if (prev != "" && n != prev + 1) gap = 1; prev = n }
      else if (na == "") na = n }
    END { printf "%d %s %s %s %s %s\n", c + 0, (gap ? "no" : "yes"), (nb == "" ? "none" : nb), (nf == "" ? "none" : nf), (prev == "" ? "none" : prev), (na == "" ? "none" : na) }' "$1"
}
e1_counter_progress() {
  local ev=$1 tg=$2 ta=$3 sk unc f=$E/obs/$1-counter-window.txt lg=$L/$1-counter.log w t c nb nf nl na polls=0 p0 pw=0
  EV_TICKS=na
  dry && { KXW log >/dev/null 2>&1; return 0; }
  read -r sk unc <<<"$(d2_wl_skew)"
  if ! [[ $unc =~ ^[0-9]+$ && $sk =~ ^-?[0-9]+$ ]] || ! KXW log >"$lg" 2>/dev/null || [ ! -s "$lg" ]; then EV_TICKS=unmeasured; { e1_hdr; echo "counter_window=unmeasured (counter log or workload clock unreadable)"; } >"$f"; echo "$ev counter: log or clock unreadable" >"$E/obs/counter-unmeasured"; return 0; fi
  read -r c t nb nf nl na <<<"$(_e1_counter_scan "$lg" "$tg" "$ta" "$sk")"   # nl: last tick in the window; na: first tick after its end
  p0=$(ems)
  while [ "$na" = none ] && [ "$pw" -lt "$E1_SB_EDGE_WAIT_MS" ]; do
    sleep "${POLL_S:-1}"; polls=$((polls + 1)); pw=$(( $(ems) - p0 ))
    KXW log >"$lg" 2>/dev/null && [ -s "$lg" ] || continue
    read -r c t nb nf nl na <<<"$(_e1_counter_scan "$lg" "$tg" "$ta" "$sk")"
  done
  w=$((ta - tg - 2 * (unc + 250)))   # the conservative window: the clock uncertainty and a 250 ms read margin at both ends (as d2_progress)
  if [ "$t" = no ] || { [ "$nb" != none ] && [ "$nf" != none ] && [ "$nf" != $((nb + 1)) ]; }; then EV_TICKS=no
  elif [ "$nl" != none ] && [ "$na" != none ] && [ "$na" != $((nl + 1)) ]; then EV_TICKS=no   # a stall or reset at the window end
  elif [ "$c" = 0 ] && [ "$nb" != none ] && [ "$na" != none ] && [ "$na" != $((nb + 1)) ]; then EV_TICKS=no   # no tick inside: before and after must be adjacent
  elif [ "$nb" = none ]; then EV_TICKS=unmeasured; echo "$ev counter: no tick before the window (continuity across the window unverifiable)" >"$E/obs/counter-unmeasured"
  elif [ "$na" = none ]; then EV_TICKS=unmeasured; echo "$ev counter: no tick after the window end within ${E1_SB_EDGE_WAIT_MS} ms of re-reads (continuity across the window end unverifiable)" >"$E/obs/counter-unmeasured"
  elif [ "$w" -lt "$E1_SB_GATE_MS" ]; then EV_TICKS=window-limited
  elif [ "$c" -ge 2 ]; then EV_TICKS=ok; else EV_TICKS=no; fi
  { e1_hdr; echo "ticks=$c consecutive=$t n_before=$nb n_first=$nf n_last=$nl n_after=$na window_ms=$((ta - tg)) conservative_window_ms=$w gate_ms=$E1_SB_GATE_MS skew_ms=$sk uncertainty_ms=$unc edge_rereads=$polls edge_wait_ms=$pw class=$EV_TICKS"; } >"$f"
}
# e1_gate <event> <role> <identity> <reattach> <lease> <progress> -> PASS | FAIL | <...>-NOT-DEMONSTRATED-WINDOW-LIMITED | M3-UNMEASURED | DRY-RUN
# D-T4a and D-T5b: identity, AUTOMATIC reattachment and the input lease are gating for both sandboxes (owner, 2026-12-05); progress per
# role. D-T4b: identity only; reattachment recorded (D2 precedent).
e1_gate() {
  dry && { echo DRY-RUN; return 0; }
  local ev=$1 r=$2 id=$3 ra=$4 le=$5 tk=$6 wl
  [ "$r" = agent ] && wl=M3-NOT-DEMONSTRATED-WINDOW-LIMITED || wl=COUNTER-NOT-DEMONSTRATED-WINDOW-LIMITED
  case $ev in
  D-T4a | D-T5b)
    if [ "$id" = same ] && [ "$ra" = auto ] && [ "$le" = acquired ]; then
      case $tk in ok) echo PASS ;; window-limited) echo "$wl" ;; unmeasured) [ "$r" = agent ] && echo M3-UNMEASURED || echo COUNTER-UNMEASURED ;; *) echo FAIL ;; esac
    else echo FAIL; fi ;;
  D-T4b) [ "$id" = same ] && echo PASS || echo FAIL ;;
  *) echo FAIL ;;
  esac
}
# e1_pane_restore <event> <since pod-ms> <t_trigger> <t_client_attach>: the selected sandbox's pane after the Herdr event (herdr_event's
# automatic branch, per sandbox): the harness sends nothing; this sandbox's hn-attach instance must start by itself in its own pane.
e1_pane_restore() {
  local ev=$1 since=$2 t0=$3 ta=$4 p hf w=0 fs fc rc cls ex bms
  p=$(cat "$(panefile "$E1_ROLE")" 2>/dev/null); nz "$p" || p=none
  bms=$(sed -n 's/^main_process_started_at_ms=//p' "$ES/obs/base-ident.txt" 2>/dev/null)
  while :; do
    KXH hnlog >"$ES/obs/$ev-hnlog.txt" 2>/dev/null; hf=$(hn_log_facts "$ES/obs/$ev-hnlog.txt" "$SBX" "$since")
    case $hf in starts=0*) ;; *) break ;; esac
    w=$((w + 1)); dry && break; [ "$w" -lt "${RESTORE_WAIT_POLLS:-30}" ] || break; nap 2
  done
  wait_ready "$p" "$E1_ROLE-$ev" "$ta" "${READY_TIMEOUT:-300}" && EV_LEASE=acquired || EV_LEASE=not-acquired
  KXH hnlog >"$ES/obs/$ev-hnlog.txt" 2>/dev/null; hf=$(hn_log_facts "$ES/obs/$ev-hnlog.txt" "$SBX" "$since")
  { e1_hdr; echo "$hf"; } >"$ES/obs/$ev-hnfacts.txt"
  scan_hnlog_for_refusal "$ES/obs/$ev-hnlog.txt" || true
  case $hf in *warn_signals_ignored=0*) ;; *) echo "restored hn-attach reported signals_ignored: $hf" >>"$ES/obs/$ev-observations.txt" ;; esac
  fs=$(sed -n 's/^starts=\([0-9]*\).*/\1/p' <<<"$hf"); fc=$(sed -n 's/.* connects=\([0-9]*\).*/\1/p' <<<"$hf")
  if dry; then EV_REATTACH=auto
  elif [ "${fs:-0}" = 1 ] && [ "${fc:-0}" -ge 1 ] && [ "$(sends_since "$p" "$t0")" = 0 ] && [ "$(manual_count_since "$t0")" = 0 ]; then EV_REATTACH=auto
  else EV_REATTACH=none; fi
  if ! dry; then
    rc=$(sed -n 's/.*last_rc=\([0-9a-z]*\).*/\1/p' <<<"$hf"); cls=$(hn_exit_class "${rc:-running}")
    echo "hn_attach_last_rc=${rc:-running} class=$cls" >>"$ES/obs/$ev-hnfacts.txt"
    case $cls in
    terminal) note_identity_change "$ev $E1_ROLE: hn-attach exit 10 (sandbox terminal)"; EV_TERMINAL=1 ;;
    identity_changed) note_identity_change "$ev $E1_ROLE: hn-attach exit 11 (NEW MAIN PROCESS)" ;;
    auth_failed) echo "$E1_ROLE: hn-attach exit 13 (gateway auth failure)" >"$E/obs/credential-refusal"; EV_REATTACH=none ;;
    transport | usage | baseline | signal:*) EV_REATTACH=none ;;
    esac
    ex=$(sed -n 's/.* expected=\([0-9a-z]*\).*/\1/p' <<<"$hf")
    [ -z "$ex" ] || [ "$ex" = none ] || [ "$ex" = "$bms" ] || note_identity_change "$ev $E1_ROLE: restored hn-attach expected=$ex differs from baseline $bms"
  fi
  EV_IDENT=$(ident_gate "$E1_ROLE-$ev-post")
  [ "${EV_TERMINAL:-0}" != 1 ] || EV_IDENT=terminal
  KXW ptysize >"$ES/obs/$ev-ptysize.txt" 2>&1   # recorded only
}
# e1_m5 <event> <role> <event gate>: usable input after D-T4a and D-T5b, gating for both sandboxes (owner, 2026-12-05), only after BOTH
# sandboxes' M4 gate lines are written and only when this sandbox's event gate passed or is window-limited. S-A: a probe with the strict
# reply in the same session, then a further step (D2 C-11). S-B: its own `mark` token ACKed in its own counter log with the baseline
# pid/start/nonce and rendered in its own pane, then a further tick. Both: the token must not reach the other sandbox (E-6).
e1_m5() {
  local ev=$1 r=$2 eg=$3 gl="$1/$2" p w d r5=PASS why='' d0 d1 i=0 n0 n1 tok
  case $ev in D-T4a | D-T5b) ;; *) return 0 ;; esac
  e1_use "$r"
  if [ "$r" = agent ]; then
    [ ! -e "$E/obs/task-exhausted" ] || { echo "$gl-M5 NOT-RUN task-exhausted" >>"$E/obs/gates.txt"; return 0; }
    [ ! -e "$E/obs/m3-unmeasured" ] || { echo "$gl-M5 NOT-RUN m3-unmeasured" >>"$E/obs/gates.txt"; return 0; }
  fi
  case $r:$eg in *:PASS | *:DRY-RUN | agent:M3-NOT-DEMONSTRATED-WINDOW-LIMITED | counter:COUNTER-NOT-DEMONSTRATED-WINDOW-LIMITED) ;;
  *) echo "$gl-M5 NOT-RUN event-gate-${eg:-missing}" >>"$E/obs/gates.txt"; log "GATE $gl-M5 NOT-RUN (event gate ${eg:-missing})"; return 0 ;; esac
  p=$(cat "$(panefile "$r")" 2>/dev/null); nz "$p" || { echo "$gl-M5 FAIL no-pane" >>"$E/obs/gates.txt"; return 0; }
  wait_ready "$p" "$r-$ev-m5" "$(ems)" "${READY_TIMEOUT:-300}" || { r5=FAIL why="$why;not-input-ready"; }
  if [ "$r" = agent ]; then w=m5$(tr -dc 'a-z0-9' <<<"${ev,,}"); else w=e1bm5$(tr -dc 'a-z0-9' <<<"${ev,,}"); fi
  if [ "$r5" = PASS ]; then
    if type_when_ready "$p" "$w" "$r-$ev-m5-tw"; then
      d=$(probe_delivery "$p" "$w" "$r-$ev-m5-ack" "$TW_MIN_N"); [ "$d" = delivered ] || { r5=FAIL why="$why;probe-$d"; }
      if [ "$r" = agent ]; then tok=$(cat "$E/d2/cur-$w" 2>/dev/null); else tok=$w; fi   # sent: the token must not reach the other sandbox,
      e1_token_cross "$r" "$tok" "$r-$ev-m5" || { r5=FAIL why="$why;token-crossed"; }      # whether or not it reached this one
    else r5=FAIL why="$why;probe-not-sent"; fi
  fi
  if [ "$r5" = PASS ] && ! dry; then   # continued work after the input: a further step (agent) or tick (counter), bounded as D2 C-11
    if [ "$r" = agent ]; then
      d0=$(d2_done_count)
      while [ "$i" -lt "${D2_M5_POLLS:-30}" ]; do d1=$(d2_done_count); [[ $d0 =~ ^[0-9]+$ && $d1 =~ ^[0-9]+$ ]] && [ "$d1" -gt "$d0" ] && break; i=$((i + 1)); nap 2; done
      [[ $d0 =~ ^[0-9]+$ && ${d1:-} =~ ^[0-9]+$ ]] && [ "$d1" -gt "$d0" ] || { r5=FAIL why="$why;no-further-step(${d0:-?}->${d1:-?})"; }
    else
      n0=$(sed -n 's/.* n=\([0-9]*\)$/\1/p' "$E/obs/$r-$ev-m5-ack-ackline.txt" 2>/dev/null)
      while [ "$i" -lt "${D2_M5_POLLS:-30}" ]; do fetch_acks; n1=$(counter_last_n); [[ $n0 =~ ^[0-9]+$ && $n1 =~ ^[0-9]+$ ]] && [ "$n1" -gt "$n0" ] && break; i=$((i + 1)); nap 2; done
      [[ $n0 =~ ^[0-9]+$ && ${n1:-} =~ ^[0-9]+$ ]] && [ "$n1" -gt "$n0" ] || { r5=FAIL why="$why;no-further-tick(${n0:-?}->${n1:-?})"; }
    fi
  fi
  dry && r5=DRY-RUN
  { e1_hdr; echo "m5=$r5$why"; } >"$ES/obs/$ev-m5.txt"; echo "$gl-M5 $r5" >>"$E/obs/gates.txt"; log "GATE $gl-M5 $r5$why"
}
# e1_stop_condition: the first recorded STOP condition of this run (every condition stop_rules acts on), or nothing:
#   STOPPED, a refusal, any gating FAIL line (D2 rule `^[^ ]+ FAIL( |$)`), the OD-7 run-level wall clock (WALL_MAX, D1 stop_rules), and every
#   STOP marker file of D1, D2 and E1
readonly E1_STOP_FILES='crosswire identity-changed credential-refusal secret-hit secret-scan-incomplete e1-binding-failed e1-sandbox-count e1-provider python3-failed counter-unmeasured m3-unmeasured task-exhausted policy-changed spend-stopped cli-timeouts.txt t8-ii-failed t8-iii-failed t8-v-failed t8-agentkey-failed t8-agent-failed t8-counter-failed'
e1_stop_condition() {
  local f g
  [ ! -e "$E/STOPPED" ] || { echo STOPPED; return 0; }
  [ ! -s "$E/refused.log" ] || { echo refused; return 0; }
  g=$(grep -m 1 -E '^[^ ]+ FAIL( |$)' "$E/obs/gates.txt" 2>/dev/null); [ -z "$g" ] || { echo "gating-fail:${g%% *}"; return 0; }
  [ $(( ($(ems) - T_START) / 1000 )) -le "$WALL_MAX" ] || { echo "wall-clock-over-${WALL_MAX}s"; return 0; }
  for f in $E1_STOP_FILES; do [ ! -e "$E/obs/$f" ] || { echo "$f"; return 0; }; done
  for f in "$E"/obs/r1-*-failed; do [ ! -e "$f" ] || { echo "${f##*/}"; return 0; }; done
}
# e1_input_blocked: prints the first recorded STOP condition, or nothing (owner rule: no input after a STOP condition). Evaluated immediately
# before EACH sandbox's post-event input, so ANY gating FAIL line (either sandbox's event, M4 or M5) blocks both sandboxes' later M5 input;
# the M5 lines are then `NOT-RUN stop-condition:<f>`, the aggregate is written, and stop_rules STOPs.
e1_input_blocked() { e1_stop_condition; }
# e1_event <event> <graceful|forced|image> [image]: ONE action on the Herdr pod (both panes at once), then each sandbox assessed separately
# (identity, automatic reattachment into its own pane, lease, progress), the cross-wiring check, then M5 per sandbox, then the aggregate.
e1_event() {
  local ev=$1 how=$2 ref=${3:-} t0 t_gone t_ready t_att old new r g ca cb cp hskew=0 since bms rcheck agg blk
  declare -A EG=() RC=()
  e1_sandbox_count_check "$ev-pre"
  for r in $E1_ROLES; do e1_use "$r"; ident_capture "$r-$ev-pre" >/dev/null; done
  KXH session >"$L/$ev-session-pre.json" 2>/dev/null
  KXH backups >"$E/obs/$ev-backups-pre.txt" 2>/dev/null; KXH hpids >"$E/obs/$ev-hpids-pre.txt" 2>/dev/null
  for r in $E1_ROLES; do
    e1_use "$r"; bms=$(sed -n 's/^main_process_started_at_ms=//p' "$ES/obs/base-ident.txt" 2>/dev/null)
    if dry; then rcheck=not-measured-dry-run; else rcheck=$(e1_resume_argv_check "$L/$ev-session-pre.json" "$SBX" "$bms"); fi
    { e1_hdr; echo "resume_registration=$rcheck baseline_ms=${bms:-dry}"; } >"$ES/obs/$ev-resume.txt"
    case $rcheck in baseline-differs:*) note_identity_change "$ev $r: resume argv baseline differs from GetSandbox baseline ($rcheck)" ;; esac
    RC[$r]=$rcheck
  done
  e1_crosswire "$ev-pre" "$L/$ev-session-pre.json"
  # FIND-111: any overlay result other than ok / baseline-differs means the registration was not found or is not the expected form. It was
  # silently ignored before (only baseline-differs acted); now it is UNMEASURED, a security STOP of the unverified class. Reached only when the
  # pair check itself passed, so it never changes an existing reason.
  if ! dry && grep -q -x 'crosswire=ok' "$E/obs/$ev-pre-crosswire.txt" 2>/dev/null; then
    for r in $E1_ROLES; do case ${RC[$r]:-} in ok | baseline-differs:*) ;; *)
      echo "$ev-pre: unverified:resume-registration-unmeasured:$r:${RC[$r]:-none}" >>"$E/obs/crosswire"; log "SECURITY: $ev-pre: unverified:resume-registration-unmeasured:$r:${RC[$r]:-none}" ;; esac; done
  fi
  stop_rules   # nothing acts on Herdr after a cross-wiring, identity or third-sandbox finding
  e1_unuse
  old=$(K -n "$NS" get pod "$HPOD" -o jsonpath='{.metadata.uid}' 2>/dev/null); t0=$(ems)
  case $how in
  graceful) KW -n "$NS" delete pod "$HPOD" --grace-period=30 || stop "$ev: pod delete failed" ;;
  forced) dry || nap 6   # the registrations are aged > 5 s so Herdr's debounced session save has run (D1 proposal 6.3 D-T4b)
    KW -n "$NS" delete pod "$HPOD" --grace-period=0 --force || stop "$ev: forced pod delete failed" ;;
  image) KW -n "$NS" set image "statefulset/$HSTS" "$HCTR=$ref" || stop "$ev: set image failed" ;;
  esac
  t_gone=$(ems)
  d2_poll_server_gone "$old"
  KW -n "$NS" rollout status "statefulset/$HSTS" --timeout=240s || stop "$ev: StatefulSet rollout failed"
  K -n "$NS" wait --for=condition=Ready "pod/$HPOD" --timeout=240s || stop "$ev: Herdr pod not Ready (Kubernetes readiness is not session recovery)"
  t_ready=$(ems); new=$(K -n "$NS" get pod "$HPOD" -o jsonpath='{.metadata.uid}' 2>/dev/null)
  client_start; t_att=$(ems)
  echo "old_pod_uid=${old:-dry} new_pod_uid=${new:-dry} t_trigger=$t0 t_gone=$t_gone t_pod_ready=$t_ready t_client_attach=$t_att" >"$E/obs/$ev-times.txt"
  ca=$(ems); cp=$(KXH hclock 2>/dev/null | tr -dc 0-9); cb=$(ems)
  if ! dry && [ -n "$cp" ]; then hskew=$((cp - (ca + cb) / 2)); fi
  since=$((t0 + hskew - 2000))
  echo "pod_clock_minus_harness_ms=$hskew uncertainty_ms=$(((cb - ca) / 2))" >>"$E/obs/$ev-times.txt"
  # M4 and M1 for each sandbox first (the harness sends nothing to either pane until both gate lines are written)
  declare -A ID=() RA=() LE=()
  for r in $E1_ROLES; do EV_TERMINAL=0; e1_use "$r"; e1_pane_restore "$ev" "$since" "$t0" "$t_att"; ID[$r]=$EV_IDENT RA[$r]=$EV_REATTACH LE[$r]=$EV_LEASE; done
  for r in $E1_ROLES; do
    e1_use "$r"
    if [ "$r" = agent ]; then d2_progress "$ev" "$t0" "$t_gone" "$t_ready" "$t_att"; else e1_counter_progress "$ev" "$t_gone" "$t_att"; fi
    record_event "$ev/$r" "${ID[$r]}" "${RA[$r]}" not-recorded "sandbox=$SBX lease=${LE[$r]} progress=$EV_TICKS"
    g=$(e1_gate "$ev" "$r" "${ID[$r]}" "${RA[$r]}" "${LE[$r]}" "$EV_TICKS"); EG[$r]=$g
    echo "$ev/$r $g" >>"$E/obs/gates.txt"; log "GATE $ev/$r $g"
    # M4 on its own line (review (e)): automatic reattachment into this sandbox's own pane with the input lease. Gating at D-T4a and D-T5b
    # (a FAIL line STOPs, like M5), recorded only at D-T4b (never PASS or FAIL there)
    case $ev in
    D-T4a | D-T5b) if dry; then g=DRY-RUN; elif [ "${RA[$r]}" = auto ] && [ "${LE[$r]}" = acquired ]; then g=PASS; else g=FAIL; fi ;;
    *) g=RECORDED:reattach=${RA[$r]},lease=${LE[$r]} ;;
    esac
    echo "$ev/$r-M4 $g" >>"$E/obs/gates.txt"; log "GATE $ev/$r-M4 $g"
  done
  e1_unuse
  e1_session_post "$ev"   # bounded re-read while < 2 registrations (FIND-111 item 2); dry: one read
  e1_crosswire "$ev-post" "$L/$ev-session-post.json"
  KH pane list >"$E/obs/$ev-sidebar.json" 2>&1   # recorded only: per-pane status as Herdr lists it (#77 HYP-5)
  KXH backups >"$E/obs/$ev-backups-post.txt" 2>/dev/null
  for r in $E1_ROLES; do
    case $ev in D-T4a | D-T5b) ;; *) continue ;; esac
    blk=$(e1_input_blocked)   # re-evaluated before each sandbox's input: the first sandbox's M5 FAIL blocks the second's input
    if [ -n "$blk" ]; then echo "$ev/$r-M5 NOT-RUN stop-condition:$blk" >>"$E/obs/gates.txt"; log "GATE $ev/$r-M5 NOT-RUN (recorded STOP condition $blk: no input)"
    elif [ "${ID[$r]}" != same ]; then echo "$ev/$r-M5 NOT-RUN identity-${ID[$r]}" >>"$E/obs/gates.txt"
    else e1_m5 "$ev" "$r" "${EG[$r]}"; fi
  done
  # aggregate: PASS only when every gating line of BOTH sandboxes for this event is PASS; reported after the per-sandbox lines
  agg=PASS
  for r in $E1_ROLES; do
    for g in "$ev/$r" $(case $ev in D-T4a | D-T5b) echo "$ev/$r-M4 $ev/$r-M5" ;; esac); do
      case $(awk -v k="$g" '$1 == k {v = $2} END {print v}' "$E/obs/gates.txt") in PASS) ;; DRY-RUN) [ "$agg" = PASS ] && agg=DRY-RUN ;; *-WINDOW-LIMITED) [ "$agg" = FAIL ] || agg=NOT-DEMONSTRATED-WINDOW-LIMITED ;; *) agg=FAIL ;; esac
    done
  done
  echo "$ev AGGREGATE $agg" >>"$E/obs/gates.txt"; log "GATE $ev AGGREGATE $agg (per-sandbox lines first; an aggregate never hides an individual result)"
  stop_rules
}

# ---------------------------------------------------------------- D-T8 per sandbox (E1-14)
e1_t8_role() {
  e1_use "$1"
  local f=$ES/obs/t8-credb.txt pk=$ES/obs/t8-probe-kubectl.txt ak=$ES/obs/t8-agentkey.txt k=$ES/obs/t8-keyform.txt a=$ES/obs/t8-activity.json
  local rk rak rcb ok_ii=fail ok_iii=not-applicable-no-model ok_ak=fail ok_k=fail vk=dry va=dry want xc why=
  sbx_json "$ES/obs/t8-sbx.json"
  dry || { [ "$(policy_hash "$ES/obs/t8-sbx.json")" = "$(cat "$ES/obs/policy-hash-base.txt" 2>/dev/null)" ] || echo "$E1_ROLE ($SBX)" >"$E/obs/policy-changed"; }
  KXW credb >"$f" 2>&1; rcb=$?
  e1_r1 t8
  KXW probe >"$pk" 2>"$pk.err"; rk=$?
  KXW agentkey >"$ak" 2>"$ak.err"; rak=$?
  if [ "$E1_ROLE" = agent ]; then KXW keyform >"$k" 2>&1; fetch_acks; fi
  if dry; then { e1_hdr; echo "t8=DRY-RUN-not-measured"; } >"$ES/obs/t8-items.txt"; return 0; fi
  want=$(e1_expected_form) || want=unbound; xc=$(e1_expected_exe_class) || xc=unbound
  if grep -q '^env_real_key_shape=0$' "$f" && grep -q '^fs_real_key_shape_files=0$' "$f" && grep -q -E '^environ_readable=[1-9][0-9]* ' "$f"; then
    if [ "$E1_ROLE" = agent ]; then grep -q -x placeholder "$k" && ok_ii=pass; else grep -q '^fs_placeholder_files=0$' "$f" && ok_ii=pass; fi
  fi
  if [ "$ok_ii" != pass ]; then
    if grep -q -E '^env_real_key_shape=[1-9]|^fs_real_key_shape_files=[1-9]' "$f"; then echo "t8 (ii) $E1_ROLE: see $f" >"$E/obs/secret-hit"; why="$why; (ii) SECRET: a real-key shape in the environment or files (see $f)"
    else why="$why; (ii) $([ "$E1_ROLE" = agent ] && echo "placeholder-only not shown" || echo "provider-less sandbox shows a placeholder or nothing readable") (see $f)"; fi
  fi
  if [ "$E1_ROLE" = agent ]; then
    ok_iii=fail
    d2m activity "$L/transcript.jsonl" >"$a" 2>/dev/null; d2m usage "$L/transcript.jsonl" >"$ES/obs/t8-usage.json" 2>/dev/null
    [ "$(jqv .api_error_entries "$a")" = 0 ] && [ "$(jqv '.real_model_entries > 0' "$a")" = true ] && [ "$(jqv .reliable "$ES/obs/t8-usage.json")" = true ] && ok_iii=pass
    [ "$ok_iii" = pass ] || why="$why; (iii) model traffic not shown to pass the proxy cleanly (see $a)"
  fi
  vk=$(e1_x5_verdict "$pk" kubectl "$rk" "$want"); va=$(e1_agentkey_verdict "$ak" "$rak" "$want" "$ES/obs/base-ident.txt" "$xc")
  if [ "$vk" = secret ] || [ "$va" = secret ]; then echo "t8 $E1_ROLE: REAL-KEY-SHAPE (kubectl=$vk agentkey=$va; see $pk, $ak)" >"$E/obs/secret-hit"; fi
  [ "$rcb" = 0 ] || why="$why; (ii) X4 exec rc=$rcb"
  [ "$vk" = pass ] && ok_k=pass || why="$why; (v) workload-container probe via kubectl exec -> $vk"
  [ "$va" = pass ] && ok_ak=pass || why="$why; (ii-b) live process key form (expected $want, exe $xc) -> $va"
  { e1_hdr
    echo "ii: env and files carry no real-key shape; $([ "$E1_ROLE" = agent ] && echo "launcher key_form placeholder" || echo "no placeholder anywhere (no provider)") -> $ok_ii"
    echo "ii-b: live process key form bound to the baseline pid/procstart (expected $want, exe $xc) -> $ok_ak (agentkey=$va)"
    echo "iii: model POSTs through the proxy -> $ok_iii"
    echo "v: mediated probe + attributable policy denial -> $(cat "$ES/obs/r1-t8.verdict" 2>/dev/null) ($(sed -n 2p "$ES/obs/r1-t8.txt" 2>/dev/null)); workload-container probe -> $ok_k (kubectl=$vk)"; } >"$ES/obs/t8-items.txt"
  [ -z "$why" ] || echo "t8 $E1_ROLE ($SBX):${why#;}" >"$E/obs/t8-$E1_ROLE-failed"
}
e1_step_t8() {
  local f=$E/obs/t8-scan.txt rc v ep r
  once t8
  e1_scan_measure S2 "$f"; rc=$E1_SCAN_RC   # FIND-112: bounded re-scan only while the sole defect is unreadable processes
  dry || { v=$E1_SCAN_V
    case $v in hit) echo "S2: see $f" >"$E/obs/secret-hit" ;; clean) : ;; *) echo "S2: see $f (verdict=$v exec_rc=$rc)" >"$E/obs/secret-scan-incomplete" ;; esac; }
  ep=$(KXH endpoint 2>/dev/null); dry && ep=$GW_ENDPOINT; endpoint_ok "$ep" "$GATEWAY_SVC_DNS" || stop "T8: endpoint $ep refused"
  KXP "$PROBE_HOST" >"$E/obs/t8-egress.txt" 2>&1
  dry || { grep -q blocked "$E/obs/t8-egress.txt" || stop "T8 (vi): external egress from the Herdr pod was not blocked"; }
  for r in $E1_ROLES; do e1_t8_role "$r"; stop_rules; done
  e1_unuse
  e1_crosswire t8
  stop_rules
}

# ---------------------------------------------------------------- STOP rules (E1-21)
stop_rules() {
  local r=${E1_ROLE:-} f
  [ ! -s "$E/refused.log" ] || stop "action outside the allowlist was attempted: $(tail -n 1 "$E/refused.log")"   # D1's first rule, checked first here too
  [ ! -e "$E/obs/secret-hit" ] || stop "key/JWT/oidc_token found outside the excluded paths: $(cat "$E/obs/secret-hit")"
  [ ! -e "$E/obs/e1-binding-failed" ] || stop "binding: $(cat "$E/obs/e1-binding-failed")"
  if [ -e "$E/obs/crosswire" ]; then case $(head -n 1 "$E/obs/crosswire") in *unverified:* | *unmeasured*) stop "security UNVERIFIED (cross-wiring or input ownership cannot be attributed or measured): $(head -n 1 "$E/obs/crosswire")" ;;
    *) stop "cross-wiring or input-ownership violation (security): $(head -n 1 "$E/obs/crosswire")" ;; esac; fi
  [ ! -e "$E/obs/e1-sandbox-count" ] || stop "$(cat "$E/obs/e1-sandbox-count")"
  [ ! -e "$E/obs/e1-provider" ] || stop "$(cat "$E/obs/e1-provider")"
  [ ! -e "$E/obs/python3-failed" ] || stop "python3 preflight: $(cat "$E/obs/python3-failed")"
  for f in "$E"/obs/r1-*-failed; do [ -e "$f" ] && stop "R1 (security, unattributable or unverified): $(cat "$f")"; done
  for f in "$E"/obs/t8-agent-failed "$E"/obs/t8-counter-failed; do [ -e "$f" ] && stop "$(cat "$f")"; done
  [ ! -e "$E/obs/counter-unmeasured" ] || stop "S-B progress unmeasured: $(cat "$E/obs/counter-unmeasured") (never scored)"
  e1_use agent; d2x_stop_rules   # D1 rules (refusals, wall clock OD-7, identity, scans, policy hash, credential) and D2 rules (gating FAIL lines, spend, M3, CLI timeout)
  if [ -n "$r" ]; then e1_use "$r"; else e1_unuse; fi
}

# ---------------------------------------------------------------- cleanup and restoration (E1-22)
# e1_cleanup_all: D1 cleanup_all's ordering for two sandboxes. Each sandbox is deleted only through the identity-guarded form after
# discovery=present (name, recorded id, run label, workspace, E1 stage and role labels); its default PVC must then be gone (recorded,
# residue otherwise). The run namespace and its PVCs go only when both sandboxes are confirmed gone. Safe after a STOP at any point.
e1_cleanup_all() {
  local disc own rc=0 r cs i p pvc_rc=0
  declare -A DEL=()
  if [ -s "$E/client.pid" ]; then p=$(cat "$E/client.pid"); if [[ $p =~ ^[0-9]+$ ]] && ! dry; then kill -0 "$p" 2>/dev/null && kill "$p" 2>/dev/null; else tx "LOCAL kill-recorded-client-pid $p"; fi; fi
  for r in agent counter; do   # the agent first: its deletion ends model spend
    e1_use "$r"
    disc=$(sbx_discover); log "cleanup ($r): sandbox discovery: $disc"
    case $disc in
    present) if O sandbox delete --workspace "$WS" "$SBX" >"$ES/obs/cleanup-delete.out" 2>&1; then DEL[$r]=1; else log "cleanup ($r): sandbox delete failed"; rc=1; fi ;;
    absent)
      cs=$(cat "$ES/create-state" 2>/dev/null)
      case $cs in
      admitted-unverified | attempted) log "cleanup ($r): create-state=$cs and $SBX is not found in $WS: owner inspection required (never verified)"
        echo "sandbox $SBX role=$r create-state=$cs discovery=absent (never verified; check every workspace)" >>"$E/obs/residue-owner.txt"; rc=1 ;;
      failed-rc=*) log "cleanup ($r): sandbox absent after a create that returned an error ($cs); nothing to delete" ;;
      *) log "cleanup ($r): sandbox absent (nothing to delete)" ;;
      esac ;;
    *) log "cleanup ($r): sandbox NOT deleted ($disc): owner inspection required"; echo "sandbox $SBX role=$r discovery=$disc" >>"$E/obs/residue-owner.txt"; rc=1 ;;
    esac
  done
  if ! dry; then
    for r in agent counter; do
      e1_use "$r"; [ "${DEL[$r]:-0}" = 1 ] || continue
      i=0; while [ "$i" -lt 30 ]; do [ "$(sbx_discover)" = absent ] && break; i=$((i + 1)); sleep "${POLL_S:-4}"; done   # D1's bound (30 x 4 s)
      if [ "$(sbx_discover)" = absent ]; then echo deleted >"$ES/create-state"; else log "cleanup ($r): sandbox present or not confirmed absent after wait"; rc=1; fi
    done
    for r in agent counter; do e1_use "$r"; [ ! -e "$ES/created-sandbox-id" ] || e1_pvc_gone || pvc_rc=1; done
  fi
  e1_unuse
  if [ -e "$E/done-apply" ]; then
    own=$(ns_ownership); log "cleanup: run namespace ownership: $own"
    case $own in
    owned)
      K -n "$NS" get pod netcheck -o name >/dev/null 2>&1 && { KW -n "$NS" delete pod netcheck --wait=true --timeout=60s >/dev/null 2>&1 || log "cleanup: netcheck pod delete failed"; }
      if [ "$rc" = 0 ]; then
        KW -n "$NS" delete pvc -l "herdrnetes.io/run-id=$RUN" --wait=false >/dev/null 2>&1 || log "cleanup: pvc delete by label failed or refused"
        KW delete namespace "$NS" --wait=false >/dev/null 2>&1 || { log "cleanup: namespace delete failed or refused"; rc=1; }
      else log "cleanup: namespace and PVCs kept because a sandbox is not confirmed gone (workload pods live outside the namespace)"; fi ;;
    absent) log "cleanup: run namespace not present" ;;
    *) log "cleanup: namespace, PVCs and pods kept: ownership $own (owner inspection required)"; echo "namespace $NS ownership=$own (kept)" >>"$E/obs/residue-owner.txt"; rc=1 ;;
    esac
  fi
  if ! dry && [ "$rc" = 0 ]; then i=0; while [ "$i" -lt 45 ] && [ -n "$(K get namespace "$NS" -o name 2>/dev/null)" ]; do i=$((i + 1)); sleep "${POLL_S:-4}"; done; fi
  e1_residue_inventory
  inventory post
  [ "$pvc_rc" = 0 ] || { log "cleanup: a default PVC did not disappear with its sandbox (residue; owner inspection)"; rc=1; }
  return "$rc"
}
# e1_pvc_gone: the selected sandbox's default PVC (recorded at create) must disappear with it: ownerReference garbage collection follows
# the Sandbox deletion (workspace-storage.md A1/A2), bounded like D1's sandbox wait (30 x POLL_S). A failed list is unverified, never gone.
# The poll bound is NOT new: it is the bound of d1/lib.sh cleanup_all's wait for the deleted sandbox (`while [ "$i" -lt 30 ] ... sleep
# "${POLL_S:-4}"`), which this wait follows in the same controller chain (Sandbox deletion, then ownerReference garbage collection of its PVC).
# It never STOPs: a PVC still present after it is residue and makes cleanup incomplete. The observed time is recorded.
readonly E1_PVC_WAIT_POLLS=30   # = d1/lib.sh cleanup_all sandbox-absence wait (30 polls x POLL_S)
e1_pvc_gone() {
  local p=$L/pvc-$E1_ROLE-cleanup.txt i=0 v t0 t1 pc
  t0=$(ems)
  while :; do
    if e1_pvc_list >"$p" 2>/dev/null; then [ -z "$(e1_pvc_owned "$p")" ] && { v=gone; break; }; v=present; else v=unverified; fi
    i=$((i + 1)); [ "$i" -lt "$E1_PVC_WAIT_POLLS" ] || break; sleep "${POLL_S:-4}"
  done
  t1=$(ems)
  # pvc-create.txt is absent when the create never ran or failed (e.g. a gateway refusal): record the absence, never read a missing file
  if [ -e "$ES/obs/pvc-create.txt" ]; then pc=$(tr '\n' ';' <"$ES/obs/pvc-create.txt" 2>/dev/null); else pc="absent(no create recorded for this sandbox)"; fi
  { e1_hdr; echo "pvc_at_create=$pc"; echo "pvc_after_delete=$v polls=$i observed_ms=$((t1 - t0))"; } >"$ES/obs/pvc-cleanup.txt"
  [ "$v" = gone ]
}
e1_residue_inventory() { # a listing that fails is recorded as `list-failed:<kind>` (never read as "no residue")
  local out=$E/obs/residue.txt r crs ol p x
  : >"$out"
  dry && { echo "dry-run: residue not measured" >"$out"; return 0; }
  if x=$(K get namespaces -l "herdrnetes.io/run-id=$RUN" -o name 2>/dev/null); then sed -n 's/^\(..*\)$/namespace \1/p' <<<"$x" >>"$out"; else echo "list-failed:namespaces" >>"$out"; fi
  if x=$(K get pv -o jsonpath='{range .items[*]}{.metadata.name} {.spec.claimRef.namespace}{"\n"}{end}' 2>/dev/null); then awk -v ns="$NS" '$2 == ns {print "pv " $1}' <<<"$x" >>"$out"; else echo "list-failed:pvs" >>"$out"; fi
  crs=$(K get sandboxes.agents.x-k8s.io -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\n"}{end}' 2>/dev/null) || echo "list-failed:sandbox-crs" >>"$out"
  ol=$(O sandbox list --workspace "$WS" 2>/dev/null) || echo "list-failed:openshell-sandboxes" >>"$out"
  for r in $E1_ROLES; do
    e1_use "$r"
    grep -F -e "$SBX" <<<"$crs" | sed "s/^/sandbox-cr role=$r /" >>"$out"
    grep -F -e "$SBX" <<<"$ol" | sed "s/^/openshell-sandbox role=$r /" >>"$out"
    p=$L/pvc-$r-residue.txt
    if e1_pvc_list >"$p" 2>/dev/null; then e1_pvc_owned "$p" | sed "s/^/pvc role=$r /" >>"$out"; else echo "list-failed:pvc-$r" >>"$out"; fi
  done
  e1_unuse
  cat "$out"
}
e1_step_cleanup() { # no once(): runnable after any STOP, repeatedly. The restoration verdict is the D2 one (C-15; write-once and the final
  STEP=cleanup    # accounting record are inherited from the corrected #68 at the rebase, never duplicated here)
  e1_cleanup_all; local rc=$?
  [ "$rc" = 0 ] || log "cleanup incomplete rc=$rc: owner inspection required"
  restoration_verdict
  return "$rc"
}

# ---------------------------------------------------------------- report (E1-23): per sandbox first, then the aggregate
# ---- verdicts (correction 1, owner 2026-12-05): four separately reported verdicts instead of one run-level line. Reporting structure only:
# every STOP and gating rule is unchanged. Vocabulary (worst first): FAIL, UNVERIFIED, INCOMPLETE, NOT-DEMONSTRATED, PENDING-OWNER, PASS.
readonly E1_VERDICT_ORDER='FAIL UNVERIFIED INCOMPLETE NOT-DEMONSTRATED PENDING-OWNER PASS'
_e1_rank() { local i=0 v; for v in $E1_VERDICT_ORDER; do [ "$v" = "$1" ] && { echo "$i"; return 0; }; i=$((i + 1)); done; echo 0; }
_e1_worst() { local w=PASS v; for v in "$@"; do [ "$(_e1_rank "$v")" -lt "$(_e1_rank "$w")" ] && w=$v; done; echo "$w"; }
_e1_v() { [ -z "$2" ] && echo "$1" || echo "$1 ($(sed 's/^ //' <<<"$2"))"; }   # _e1_v <verdict> <details>
_e1_add() { det="$det $2"; w=$(_e1_worst "$w" "$1"); }   # _e1_add <verdict> <detail>: the caller's `w` and `det` (dynamic scope)
# continuity: M1 (identity, inside each event gate), M2 (agent), M4, M5 and progress, per sandbox and per event
e1_verdict_continuity() {
  dry && { echo DRY-RUN; return 0; }
  local r ev g v k w=PASS det=''
  for r in $E1_ROLES; do for ev in D-T4a D-T5b D-T4b; do
    for g in "$ev/$r" $(case $ev in D-T4a | D-T5b) echo "$ev/$r-M4 $ev/$r-M5" ;; esac); do
      v=$(awk -v k="$g" '$1 == k {v = $2} END {print v}' "$E/obs/gates.txt" 2>/dev/null)
      case $v in PASS) k=PASS ;; FAIL) k=FAIL ;; *-WINDOW-LIMITED) k=NOT-DEMONSTRATED ;; *-UNMEASURED) k=UNVERIFIED ;; *) k=INCOMPLETE ;; esac
      [ "$k" = PASS ] || det="$det $g=${v:-not-run}"; w=$(_e1_worst "$w" "$k")
    done
  done; done
  [ ! -e "$E/obs/identity-changed" ] || { w=FAIL; det="$det identity-changed"; }
  _e1_v "$w" "$det"
}
# security: R1 (R1-pre, D-T8), cross-wiring and input ownership, M6 scans S0/S1a/S1b/S2 and D-T8 items, per sandbox. Ambiguous cross-sandbox
# attribution is UNVERIFIED with a named reason (correction 2), never progress or window-limited.
e1_verdict_security() {
  dry && { echo DRY-RUN; return 0; }
  local r ck v k w=PASS det='' l
  for ck in S0 S1a-counter S1a-agent S1b-agent S1b-counter; do v=$(cat "$E/obs/scan-$ck.verdict" 2>/dev/null)
    case $v in clean) ;; hit) _e1_add FAIL "scan-$ck=hit" ;; "") _e1_add INCOMPLETE "scan-$ck=not-run" ;; *) _e1_add UNVERIFIED "scan-$ck=$v" ;; esac; done
  if [ -s "$E/obs/t8-scan.txt" ]; then v=$(secret_scan_verdict "$E/obs/t8-scan.txt" 2>/dev/null); case $v in clean) ;; hit) _e1_add FAIL scan-S2=hit ;; *) _e1_add UNVERIFIED "scan-S2=${v:-unreadable}" ;; esac
  else _e1_add INCOMPLETE scan-S2=not-run; fi
  for r in $E1_ROLES; do
    for ck in r1pre t8; do v=$(cat "$E/sbx/$r/obs/r1-$ck.verdict" 2>/dev/null)
      case $v in pass) ;; "") _e1_add INCOMPLETE "$r:r1-$ck=not-run" ;; unverified) _e1_add UNVERIFIED "$r:r1-$ck=unverified(log-delivery-not-shown)" ;;
      ambiguous) _e1_add UNVERIFIED "$(cat "$E/sbx/$r/obs/r1-$ck-ambiguity.txt" 2>/dev/null || echo "security-unverified:ambiguous-attribution:$r-$ck")" ;;
      *) _e1_add FAIL "$r:r1-$ck=$v" ;; esac; done
    [ ! -e "$E/obs/t8-$r-failed" ] || _e1_add FAIL "$r:t8-failed"
    if [ -s "$E/sbx/$r/obs/t8-items.txt" ]; then   # every D-T8 item of both sandboxes must say pass (v names two boundaries: both)
      grep -q -E '^ii: .*-> pass$' "$E/sbx/$r/obs/t8-items.txt" || _e1_add FAIL "$r:t8-ii"
      grep -q -E '^ii-b: .*-> pass \(agentkey=pass\)$' "$E/sbx/$r/obs/t8-items.txt" || _e1_add FAIL "$r:t8-ii-b"
      # item (v) names the mediated R1 check (already classified above) and the workload-container probe: an UNVERIFIED R1 is not a FAIL here
      if [ "$(grep -E '^v: ' "$E/sbx/$r/obs/t8-items.txt" | grep -o -- '-> pass' | wc -l)" != 2 ]; then
        case $(cat "$E/sbx/$r/obs/r1-t8.verdict" 2>/dev/null) in
        unverified | ambiguous) grep -q -E '^v: .*workload-container probe -> pass \(kubectl=pass\)$' "$E/sbx/$r/obs/t8-items.txt" || _e1_add FAIL "$r:t8-v" ;;
        *) _e1_add FAIL "$r:t8-v" ;;
        esac
      fi
      [ "$r" != agent ] || grep -q -E '^iii: .*-> pass$' "$E/sbx/$r/obs/t8-items.txt" || _e1_add FAIL "$r:t8-iii"
    else _e1_add INCOMPLETE "$r:t8-items=not-run"; fi
  done
  [ ! -r "$E/obs/crosswire" ] || while IFS= read -r l; do case $l in *unverified:* | *unmeasured*) _e1_add UNVERIFIED "${l#*: }" ;; ?*) _e1_add FAIL "${l#*: }" ;; esac; done <"$E/obs/crosswire"
  # the per-sandbox log scoping is a hypothesis: a probe-shaped record in the other sandbox's window, or overlapping windows, is ambiguous
  [ ! -r "$E/obs/r1-foreign-flags.txt" ] || while IFS= read -r l; do [ -n "$l" ] && _e1_add UNVERIFIED "security-unverified:ambiguous-attribution:cross-sandbox:$(tr ' ' ',' <<<"$l")"; done <"$E/obs/r1-foreign-flags.txt"
  for l in secret-hit policy-changed credential-refusal; do [ ! -e "$E/obs/$l" ] || _e1_add FAIL "$l"; done
  [ ! -e "$E/obs/secret-scan-incomplete" ] || _e1_add UNVERIFIED secret-scan-incomplete
  # the local evidence scan (d2_evidence_scan, run by the report BEFORE the verdicts): a key or JWT shape in the evidence is FAIL, an
  # incomplete scan UNVERIFIED, no scan yet INCOMPLETE
  if [ -e "$E/obs/evidence-secret-hit" ]; then if grep -q 'INCOMPLETE' "$E/obs/evidence-secret-hit"; then _e1_add UNVERIFIED evidence-scan-incomplete; else _e1_add FAIL evidence-secret-shape; fi
  elif [ ! -e "$E/obs/evidence-scan.txt" ]; then _e1_add INCOMPLETE evidence-scan-not-run
  elif grep -q '^evidence-scan=HIT' "$E/obs/evidence-scan.txt"; then _e1_add FAIL evidence-secret-shape   # a HIT line even if the hit file is missing
  elif ! grep -q '^evidence-scan=clean' "$E/obs/evidence-scan.txt"; then _e1_add UNVERIFIED evidence-scan-not-clean   # e.g. no evidence directory; round 6
  fi
  _e1_v "$w" "$det"
}
# restoration: the write-once original verdict and the latest final accounting (both reported; the original is never reclassified)
e1_verdict_restoration() {
  dry && { echo DRY-RUN; return 0; }
  local o fl='' fk=1 f='' x
  o=$(head -n 1 "$E/obs/restoration.txt" 2>/dev/null)
  while [ -e "$E/obs/restoration-final-$fk.txt" ]; do fl=$E/obs/restoration-final-$fk.txt; fk=$((fk + 1)); done
  [ -z "$fl" ] || f=$(sed -n 's/^final_accounting=//p' "$fl")
  case $o in "") _e1_v INCOMPLETE "original verdict not written (cleanup not run)"; return 0 ;; esac
  # a failed residue listing (`list-failed:<kind>`) leaves the accounting INCOMPLETE, never matches-pre; real residue is FAIL
  x=$E/obs/residue.txt; [ -n "$fl" ] || x=$E/obs/residue-original.txt; [ -e "$x" ] || x=$E/obs/residue.txt
  if grep -q -v '^list-failed:' "$x" 2>/dev/null; then _e1_v FAIL "residue: $(grep -v '^list-failed:' "$x" | tr '\n' ';')"; return 0; fi
  if grep -q '^list-failed:' "$x" 2>/dev/null; then _e1_v INCOMPLETE "residue listing failed: $(tr '\n' ' ' <"$x" | sed 's/ $//')"; return 0; fi
  case $o in *NOT-CLEAN* | *UNEXPECTED*) _e1_v FAIL "original: $o"; return 0 ;; esac
  case $f in
  restoration=matches-pre*) _e1_v PASS "original: $o; final: $f" ;;
  *NOT-CLEAN* | *UNEXPECTED*) _e1_v FAIL "original: $o; final: $f" ;;
  "") case $o in restoration=matches-pre*) _e1_v PASS "original: $o" ;; *pending-owner-delete*) _e1_v PENDING-OWNER "original: $o; final accounting outstanding" ;; *) _e1_v INCOMPLETE "original: $o" ;; esac ;;
  *pending-owner-delete*) _e1_v PENDING-OWNER "original: $o; final: $f" ;;
  *) _e1_v UNVERIFIED "original: $o; final: $f" ;;
  esac
}
# e1_owner_outstanding: the owner confirmations not validly recorded in $HX/owner-confirmation-e1 (owner-written, after the final accounting). The record
# is hardened like the approval record: owner-owned, not group/world-writable, at most 1024 bytes, printable ASCII only (a NUL byte, which
# $(cat) would drop, is detected by comparing byte counts), no blank line, the header line followed by exactly these 5 keys in any order, each once (6 lines):
#   E1-owner-confirmation
#   run=<RUN>
#   provider_profile_deleted=yes
#   credentials_cleaned=key-revoked,authentik-app-password-removed,membership-removed,cli-logged-out
#   t8_vii_counts_recorded=yes          (D-T8 (vii): the owner recorded the gateway audit counts) or `not-reached`, accepted ONLY when the
#                                       harness's own evidence shows `t8` never ran (_e1_t8_never_ran); otherwise the item stays outstanding
#   spend_confirmed_usd=<decimal, at most 3 integer and 4 fraction digits>; > 0 is a confirmed reading, 0 / 0.0 ... 0.0000 is a confirmed
#                                       zero Console reading (note `spend-confirmed-zero`, not an outstanding item)
# A record that is invalid in any way confirms NOTHING: every item stays outstanding (and `invalid-owner-confirmation` is named).
# Prints `none` or the outstanding items; `spend-over-stop-threshold` (> $1.60, design E-10) and `spend-over-console-cap` (> $5) are FAIL.
# e1_owner_notes prints the distinct statements of a valid record that are not outstanding items (`gateway-audit-counts-not-reached`,
# `spend-confirmed-zero`) or `none`. A note is never a PASS: a not-reached measurement leaves security INCOMPLETE (no t8 items, R1 t8 or S2),
# and e1_verdict_overall refuses PASS or PASS-PENDING-OWNER when the not-reached note meets a security verdict of PASS.
readonly E1_OWNER_CREDS_DONE='key-revoked,authentik-app-password-removed,membership-removed,cli-logged-out'
# _e1_t8_never_ran: the harness's own evidence that t8 never ran. `once t8` writes $E/done-t8 first, in every mode, so any t8 attempt (even
# one that STOPped at once) leaves it. Returns 1 (not shown) when the evidence tree is absent, when done-t8 exists, or when any t8 evidence
# exists: obs/t8-* or obs/r1-t8*, either sandbox's obs/t8-* or obs/r1-t8*, or a D-T8 gate line.
_e1_t8_never_ran() {
  [ -d "$E/obs" ] || return 1
  [ ! -e "$E/done-t8" ] && [ ! -L "$E/done-t8" ] || return 1
  ! compgen -G "$E/obs/t8-*" >/dev/null && ! compgen -G "$E/obs/r1-t8*" >/dev/null || return 1
  ! compgen -G "$E/sbx/*/obs/t8-*" >/dev/null && ! compgen -G "$E/sbx/*/obs/r1-t8*" >/dev/null || return 1
  ! grep -q '^D-T8' "$E/obs/gates.txt" 2>/dev/null
}
e1_owner_outstanding() { _e1_owner_eval | sed -n 1p; }
# the harness estimate (the last numeric est_usd= of $E/obs/spend.txt, the `e1: spend` line of the report) against a confirmed zero Console reading:
# above USD 0.01 adds the note `spend-zero-vs-estimate` (the two disagree; a note only, never a gate or an outstanding item)
e1_owner_notes() {
  local n est; n=$(_e1_owner_eval | sed -n 2p)
  case " $n " in *" spend-confirmed-zero "*)
    est=$(sed -n 's/.* est_usd=\([0-9][0-9]*\(\.[0-9]*\)\{0,1\}\)\( .*\)\{0,1\}$/\1/p' "$E/obs/spend.txt" 2>/dev/null | tail -n 1)
    [ -z "$est" ] || ! awk -v a="$est" 'BEGIN {exit !(a + 0 > 0.01)}' || n="$n spend-zero-vs-estimate" ;;
  esac
  echo "${n:-none}"
}
_e1_owner_eval() {
  local notes='' f=$HX/owner-confirmation-e1 all=" owner-cleanup-confirmation credential-confirmation gateway-audit-counts spend-confirmation" out='' v buf k l
  [ -e "$f" ] || { echo "${all# }"; return 0; }
  if ! { [ -f "$f" ] && [ ! -L "$f" ] && [ "$(stat -c %u "$f")" = "$(id -u)" ] && [ $((8#$(stat -c %a "$f") & 8#022)) = 0 ] && [ "$(stat -c %s "$f")" -le 1024 ]; }; then echo "invalid-owner-confirmation${all}"; return 0; fi
  buf=$(cat -- "$f" && echo x) || { echo "invalid-owner-confirmation${all}"; return 0; }; buf=${buf%x}
  [ "$(LC_ALL=C; printf %s "${#buf}")" = "$(stat -c %s "$f")" ] && ! LC_ALL=C grep -q '[^ -~]' <<<"${buf%$'\n'}" && [ "${buf: -1}" = $'\n' ] || { echo "invalid-owner-confirmation${all}"; return 0; }
  ! grep -q -x '' <<<"${buf%$'\n'}" && [ "$(grep -c '' <<<"${buf%$'\n'}")" = 6 ] && [ "$(head -n 1 <<<"$buf")" = E1-owner-confirmation ] || { echo "invalid-owner-confirmation${all}"; return 0; }
  for k in run provider_profile_deleted credentials_cleaned t8_vii_counts_recorded spend_confirmed_usd; do [ "$(grep -c "^$k=" <<<"$buf")" = 1 ] || { echo "invalid-owner-confirmation${all}"; return 0; }; done
  [ "$(sed 1d <<<"${buf%$'\n'}" | grep -c -v -E '^(run|provider_profile_deleted|credentials_cleaned|t8_vii_counts_recorded|spend_confirmed_usd)=')" = 0 ] || { echo "invalid-owner-confirmation${all}"; return 0; }
  [ "$(grep -c -x -F "run=$RUN" <<<"$buf")" = 1 ] || { echo "invalid-owner-confirmation${all}"; return 0; }
  [ "$(grep -c -x 'provider_profile_deleted=yes' <<<"$buf")" = 1 ] || out="$out owner-cleanup-confirmation"
  [ "$(grep -c -x -F "credentials_cleaned=$E1_OWNER_CREDS_DONE" <<<"$buf")" = 1 ] || out="$out credential-confirmation"
  if [ "$(grep -c -x 't8_vii_counts_recorded=yes' <<<"$buf")" = 1 ]; then :
  elif [ "$(grep -c -x 't8_vii_counts_recorded=not-reached' <<<"$buf")" = 1 ] && _e1_t8_never_ran; then notes="$notes gateway-audit-counts-not-reached"
  else out="$out gateway-audit-counts"; fi
  v=$(sed -n 's/^spend_confirmed_usd=\([0-9]\{1,3\}\(\.[0-9]\{1,4\}\)\{0,1\}\)$/\1/p' <<<"$buf")
  if [ -z "$v" ]; then out="$out spend-confirmation"
  elif awk -v a="$v" 'BEGIN {exit !(a + 0 == 0)}'; then notes="$notes spend-confirmed-zero"   # a confirmed zero Console reading: no over-threshold test applies
  elif awk -v a="$v" -v c="$D2_CONSOLE_CAP_USD" 'BEGIN {exit !(a + 0 > c + 0)}'; then out="$out spend-over-console-cap"
  elif awk -v a="$v" -v c="$D2_STOP_USD" 'BEGIN {exit !(a + 0 > c + 0)}'; then out="$out spend-over-stop-threshold"; fi
  echo "${out:- none}" | sed 's/^ //'
  echo "${notes# }"
}
# overall: never an unqualified PASS while M6 accounting or owner confirmations are outstanding; FAIL in any gating verdict, a confirmed spend
# over the Console cap, or a STOP that no verdict already explains, makes it FAIL.
# e1_stop_conditions: every recorded STOP condition (not only the first), one per line. e1_stop_unverified_only: true only when there is at
# least one, and EVERY one belongs to the unverified class (a measurement that could not be made or attributed): secret-scan-incomplete,
# a cross-wiring finding that is itself unverified/unmeasured, an R1 failure classified unverified or ambiguous, counter/M3 unmeasured; and the
# STOP message itself is one of those classes. Anything else (spend, refusal, third sandbox, wall clock, binding, a FAIL) is not.
e1_stop_conditions() {
  local f g r
  [ ! -s "$E/refused.log" ] || echo refused
  grep -E '^[^ ]+ FAIL( |$)' "$E/obs/gates.txt" 2>/dev/null | sed 's/^\([^ ]*\) .*/gating-fail:\1/'
  [ $(( ($(ems) - T_START) / 1000 )) -le "$WALL_MAX" ] || echo "wall-clock-over-${WALL_MAX}s"
  for f in $E1_STOP_FILES; do [ ! -e "$E/obs/$f" ] || echo "$f"; done
  for f in "$E"/obs/r1-*-failed; do [ ! -e "$f" ] || { r=${f##*/r1-}; r=${r%%-*}; g=${f##*/r1-"$r"-}; g=${g%-failed}; echo "r1:$r:$g:$(cat "$E/sbx/$r/obs/r1-$g.verdict" 2>/dev/null)"; }; done
}
e1_stop_unverified_only() {
  local c n=0 l
  while IFS= read -r c; do
    [ -n "$c" ] || continue; n=$((n + 1))
    case $c in
    secret-scan-incomplete | counter-unmeasured | m3-unmeasured | r1:*:unverified | r1:*:ambiguous) ;;
    crosswire) while IFS= read -r l; do case $l in *unverified:* | *unmeasured*) ;; *) return 1 ;; esac; done <"$E/obs/crosswire" ;;
    *) return 1 ;;
    esac
  done <<<"$(e1_stop_conditions)"
  [ "$n" -ge 1 ] || return 1
  [ ! -s "$E/STOPPED" ] || while IFS= read -r l; do
    case $l in *"incomplete or ambiguous"* | *"security UNVERIFIED"* | *": UNVERIFIED ("* | *"progress unmeasured"* | *"M3 unmeasured"*) ;; *) return 1 ;; esac
  done <"$E/STOPPED"
  return 0
}
# overall: never an unqualified PASS while M6 accounting or owner confirmations are outstanding. FAIL when any verdict is FAIL, the owner
# confirmed spend over the $1.60 harness STOP or the $5 Console cap (design E-10), or the run STOPped for any reason outside the unverified
# class; UNVERIFIED (naming the unverified components) only when every STOP condition is of the unverified class.
e1_verdict_overall() {
  dry && { echo "DRY-RUN (nothing was measured)"; return 0; }
  local c s r w sc out='' ow uv=''
  c=$(e1_verdict_continuity); s=$(e1_verdict_security); r=$(e1_verdict_restoration)
  w=$(_e1_worst "${c%% *}" "${s%% *}" "${r%% *}")
  [ "${c%% *}" != UNVERIFIED ] || uv="$uv continuity"; [ "${s%% *}" != UNVERIFIED ] || uv="$uv security"; [ "${r%% *}" != UNVERIFIED ] || uv="$uv restoration"
  sc=$(e1_stop_condition)
  if [ -n "$sc" ]; then
    if [ "$w" = UNVERIFIED ] && e1_stop_unverified_only; then echo "UNVERIFIED (stopped: $sc; unverified:${uv})"; else echo "FAIL (stopped: $sc)"; fi
    return 0
  fi
  ow=$(e1_owner_outstanding)
  # a not-reached measurement is never PASS: the security verdict is INCOMPLETE then; a record that contradicts a security PASS is not trusted
  case " $(e1_owner_notes) " in *" gateway-audit-counts-not-reached "*) if [ "${s%% *}" = PASS ]; then echo "INCOMPLETE (owner record says t8 was not reached but the security verdict is PASS; contradictory evidence)"; return 0; fi ;; esac
  case " $ow " in
  *" spend-over-console-cap "*) echo "FAIL (owner-confirmed spend exceeds the \$$D2_CONSOLE_CAP_USD Console cap)"; return 0 ;;
  *" spend-over-stop-threshold "*) echo "FAIL (owner-confirmed spend exceeds the \$$D2_STOP_USD harness STOP threshold)"; return 0 ;;
  esac
  case $w in
  PASS | PENDING-OWNER)
    [ "${r%% *}" = PASS ] || out="$out final-accounting"
    [ "$ow" = none ] || out="$out $ow"
    if [ -n "$out" ]; then echo "PASS-PENDING-OWNER (outstanding:$out)"; else echo "PASS (continuity, security and restoration PASS; owner confirmations recorded)"; fi ;;
  *) echo "$w (continuity: ${c%% *}; security: ${s%% *}; restoration: ${r%% *})" ;;
  esac
}
# e1_restoration_report: the original (sealed) restoration verdict, the residue it was computed from, and the latest final accounting, side by
# side (review (d); the write-once original and the final-<k> records are the D2 overlay's, corrected #68)
e1_restoration_report() {
  local fl='' fk=1
  echo "e1: restoration original verdict: $(head -n 1 "$E/obs/restoration.txt" 2>/dev/null || echo not-run)"
  if [ -e "$E/obs/residue-original.txt" ]; then echo "e1: residue at the original verdict: $(if [ -s "$E/obs/residue-original.txt" ]; then tr '\n' ';' <"$E/obs/residue-original.txt"; else echo none; fi)"
  else echo "e1: residue at the original verdict: $(if [ -s "$E/obs/residue.txt" ]; then tr '\n' ';' <"$E/obs/residue.txt"; else echo none; fi) (obs/residue.txt; obs/residue-original.txt not written)"; fi
  while [ -e "$E/obs/restoration-final-$fk.txt" ]; do fl=$E/obs/restoration-final-$fk.txt; fk=$((fk + 1)); done
  if [ -n "$fl" ]; then echo "e1: latest final accounting after owner-only cleanup (separate record; the original verdict is unchanged): $(sed -n 's/^final_accounting=//p' "$fl") ($(basename -- "$fl"), $(sed -n 's/^basis=//p' "$fl"), $(sed -n 's/^at=//p' "$fl"))"
  else echo "e1: final accounting: none yet (E-10's restoration element needs a final accounting of matches-pre plus the owner's confirmations)"; fi
}
e1_step_report() {
  local r f
  [ "$E1_CARRY" = none ] || echo "e1: provider carry-over: carry_from=$E1_CARRY (bound provider $D2_PROVIDER; profile $D2_PROFILE); carried objects: $(cat "$E/obs/carried-restoration.txt" 2>/dev/null | tr '\n' ';')"
  echo "events:"; [ -r "$E/events.tsv" ] && cat "$E/events.tsv"
  for r in $E1_ROLES; do
    e1_use "$r"
    echo "== sandbox $SBX (role $r)"
    input_account
    grep -E "^[^ ]+/$r(-M4|-M5)? " "$E/obs/gates.txt" 2>/dev/null
    for f in r1pre t8; do echo "R1 $f: $(cat "$ES/obs/r1-$f.verdict" 2>/dev/null || echo not-run) $(sed -n 2p "$ES/obs/r1-$f.txt" 2>/dev/null)"; done
    [ -r "$ES/obs/t8-items.txt" ] && sed 1d "$ES/obs/t8-items.txt"
    echo "scans: S1a=$(cat "$E/obs/scan-S1a-$r.verdict" 2>/dev/null || echo not-run) S1b=$(cat "$E/obs/scan-S1b-$r.verdict" 2>/dev/null || echo not-run)"
  done
  e1_unuse
  echo "== aggregate (computed from the per-sandbox lines above)"
  grep ' AGGREGATE ' "$E/obs/gates.txt" 2>/dev/null
  echo "universal_automatic_recovery=$(universal_claim)"
  # before the verdicts, which read its result (round 5). A hit file from an earlier report is removed first: this scan is authoritative and
  # writes it again if a key shape is still present (round 6: after the owner redacts the evidence, a clean re-scan clears the FAIL)
  rm -f "$E/obs/evidence-secret-hit"
  d2_evidence_scan >"$E/obs/evidence-scan.txt"
  echo "e1: $(cat "$E/obs/evidence-scan.txt")"
  echo "e1_verdict_continuity=$(e1_verdict_continuity)"
  echo "e1_verdict_security=$(e1_verdict_security)"
  echo "e1_verdict_restoration=$(e1_verdict_restoration)"
  echo "e1_verdict_overall=$(e1_verdict_overall)"
  echo "e1: owner confirmation notes (not outstanding items, never a PASS): $(e1_owner_notes)"
  echo "e1: scans S0=$(cat "$E/obs/scan-S0.verdict" 2>/dev/null || echo not-run) S2(t8)=$(dry && echo dry-run || { secret_scan_verdict "$E/obs/t8-scan.txt" 2>/dev/null || true; })"
  echo "e1: scans detect only key-prefix, JWT and oidc_token.json patterns; a clean result is not proof that no opaque credential is present"
  echo "e1: spend $(tail -n 1 "$E/obs/spend.txt" 2>/dev/null || echo none) $(cat "$E/obs/spend-stopped" 2>/dev/null)"
  e1_restoration_report
  if dry; then echo "e1: cross-sandbox R1 check (recorded only): dry-run, not measured"
  elif [ -s "$E/obs/r1-foreign-flags.txt" ]; then echo "e1: FLAG (recorded only): probe-shaped records inside the other sandbox's window, or overlapping windows: $(tr '\n' ';' <"$E/obs/r1-foreign-flags.txt")"
  else echo "e1: cross-sandbox R1 check (recorded only): no probe-shaped record inside the other sandbox's windows; per-sandbox logs scoping remains a hypothesis"; fi
}

# ---------------------------------------------------------------- provider carry-over: scan0, restoration (owner decision 2026-12-09)
# Only when the record says carry_from=<RUN>. With carry_from=none every function below delegates to the unchanged D1/D2 code.
# e1_step_scan0: S0 under carry. D2's scan0 stops when D2_PROVIDER already exists (the OC-3b order check); under carry the bound provider
# MUST exist (it is carried from an earlier RUN) and no other run-shaped provider may, this run's own included.
e1_step_scan0() {
  [ "$E1_CARRY" != none ] || { e1_as agent d2_step_scan0; return; }
  e1_as agent e1_scan0_carry
}
e1_scan0_carry() {
  local x
  d2_lists "$E/inv/s0"
  if ! dry; then
    ! grep -q '^ERROR ' "$E/inv/s0/providers.txt" || stop "scan0: provider list failed (carried provider unverifiable)"
    grep -q -x -F "$D2_PROVIDER" "$E/inv/s0/providers.txt" || stop "scan0: fail:carried-provider-absent: carry_from=$E1_CARRY promised provider $D2_PROVIDER and it is not listed"
    x=$(grep -x -E 'exp008d-[0-9]{4}-[0-9]{4}-anthropic' "$E/inv/s0/providers.txt" | grep -v -x -F "$D2_PROVIDER")
    [ -z "$x" ] || stop "scan0: fail:unexpected-provider: a provider other than the carried one is listed ($(tr '\n' ' ' <<<"$x"))"
  fi
  d2_scan S0
}
# e1_carried_state <providers|profiles> <name> <basis dir under inv/>: the carried object between inv/pre and a later inventory. Prints
#   carried-as-pre   present in both (the original cleanup verdict: the owner has not deleted it yet)
#   carried-deleted  absent at the basis (the expected end state at `final`, after owner-provider-e1.sh <carry_from> delete)
#   carried-present  still present at a final basis (not a silent pass: the verdict shows INCOMPLETE pending-owner-delete)
#   UNEXPECTED... / UNVERIFIABLE...  anything else, including any OTHER row of the same listing that differs from pre
e1_carried_state() {
  local k=$1 n=$2 b=$3 pre=$E/inv/pre/$1.txt post=$E/inv/$3/$1.txt
  [ -r "$pre" ] && [ -r "$post" ] || { echo "UNVERIFIABLE reason=list-missing"; return 0; }
  ! grep -q '^ERROR ' "$pre" "$post" || { echo "UNVERIFIABLE reason=list-failed"; return 0; }
  e1_listed "$pre" "$n" || { echo "UNVERIFIABLE reason=carried-$k-not-in-pre"; return 0; }
  cmp -s <(e1_listing_rows "$k" "$pre" "$n") <(e1_listing_rows "$k" "$post" "$n") || { echo "UNEXPECTED reason=$k-changed-besides-carried"; return 0; }
  if e1_listed "$post" "$n"; then if [ "$b" = post ]; then echo carried-as-pre; else echo carried-present; fi
  elif [ "$b" = post ]; then echo "UNEXPECTED reason=carried-$k-absent-at-cleanup"
  else echo carried-deleted; fi
}
e1_listed() { awk -v n="$2" '{for (i = 1; i <= NF; i++) if ($i == n) f = 1} END {exit !f}' "$1"; }
# e1_listing_rows <kind> <file> <carried name>: the rows compared by e1_carried_state. FIND-114: `openshell profile list` has no --names form; it
# prints a header row `NAME TYPE CATEGORY SOURCE SCOPE` when there are profiles and the single line `No profiles found.` when there are none, so
# a pre listing (header plus the carried row) and a final listing after the owner deleted it (`No profiles found.`) differ only by that text.
# For profiles ONLY: drop a FIRST line whose whitespace-normalized fields are exactly the 5-column header, and drop `No profiles found.` only
# when it is the sole non-empty line. Anything else (another header, extra text, any other line) is kept and compares as before (fail closed).
# An empty listing, or a header with no rows, prints `<no-rows>` (never equal to a listing that had the carried row), so it stays UNEXPECTED.
e1_listing_rows() {
  if [ "$1" = profiles ]; then
    e1_rows_without <(awk '{ $1 = $1 } NR == 1 && $0 == "NAME TYPE CATEGORY SOURCE SCOPE" { next } NF { rows[++n] = $0 } END { if (n == 0) print "<no-rows>"; else if (!(n == 1 && rows[1] == "No profiles found.")) for (i = 1; i <= n; i++) print rows[i] }' "$2") "$3"
  else e1_rows_without "$2" "$3"; fi
}
e1_rows_without() { awk -v n="$2" 'NF {for (i = 1; i <= NF; i++) if ($i == n) next; $1 = $1; print}' "$1"; }
# the D2 name check, carried names only (provider; the profile when inv/pre lists it); the verdict script then sees the D2 vocabulary
e1_carry_names_is() { # <name> <kind>
  [ "$E1_CARRY" != none ] && ! dry || return 1
  case $2 in providers) [ "$1" = "$D2_PROVIDER" ] ;; profiles) [ "$1" = "$D2_PROFILE" ] && e1_listed "$E/inv/pre/profiles.txt" "$1" ;; *) return 1 ;; esac
}
_e1_keep d2x d2_names || return 2 2>/dev/null || exit 2
d2_names() { # d2_names <name> <kind> [basis]
  local s
  e1_carry_names_is "$1" "$2" 2>/dev/null || { d2x_d2_names "$@"; return; }
  s=$(e1_carried_state "$2" "$1" "${3:-post}")
  case $s in carried-as-pre | carried-deleted) echo removed ;; carried-present) echo present-owner-delete-pending ;; *) echo "$s" ;; esac
}
# restoration_verdict under carry: the D2 verdict with the carried objects' state shown explicitly. The original verdict file is untouched
# (obs/carried-restoration.txt records it); the final accounting line gets ` carried=provider:<name>:<state>,profile:<name>:<state>`.
_e1_keep d2x restoration_verdict || return 2 2>/dev/null || exit 2
restoration_verdict() {
  local sealed=0 rc fk fmax=0 f2 b out ps pf ln
  if [ "$E1_CARRY" = none ] || dry; then d2x_restoration_verdict; return; fi
  d2_sealed && sealed=1
  d2x_restoration_verdict; rc=$?
  if [ "$sealed" = 1 ]; then
    for f2 in "$E"/obs/restoration-final-*.txt; do fk=${f2##*/restoration-final-}; fk=${fk%.txt}; [[ $fk =~ ^[1-9][0-9]*$ ]] && [ "$fk" -gt "$fmax" ] && fmax=$fk; done
    [ "$fmax" -gt 0 ] || return "$rc"
    b=final-$fmax out=$E/obs/restoration-final-$fmax.txt
  else b=post out=; fi
  ps=$(e1_carried_state providers "$D2_PROVIDER" "$b")
  if e1_listed "$E/inv/pre/profiles.txt" "$D2_PROFILE"; then pf=$(e1_carried_state profiles "$D2_PROFILE" "$b"); else pf=not-carried-absent-at-pre; fi
  ln=$(echo "carried=provider:$D2_PROVIDER:$ps,profile:$D2_PROFILE:$pf" | tr ' ' '_')
  echo "carry_from=$E1_CARRY basis=inv/$b $ln" >>"$E/obs/carried-restoration.txt"
  [ -z "$out" ] || sed -i "s|^final_accounting=.*|& $ln|" "$out"
  echo "e1: carried objects at inv/$b: $ln"
  return "$rc"
}

# ---------------------------------------------------------------- loader robustness (review S6): drop every loaded definition E1 never reaches
# Roots: the E1 functions and overrides, the staged1.sh steps the driver calls, and every name in the staged1.sh parameter code. The closure
# follows function-name tokens in definitions. Every other loaded D1/D2 step or helper (step_create, step_t8, herdr_event, d2_t8_extra, ...)
# is unset, so a future call fails loudly instead of running single-sandbox code. The list is E1_UNSET (pinned by the tests).
_e1_prune() {
  local all w f t new
  declare -A have=() seen=()
  all=$(declare -F | awk '{print $3}')
  for f in $all; do have[$f]=1; done
  w="step_pre step_apply step_net step_idp step_herdr d1_init d2_step_scan0 $(e1_staged1_params | grep -o -E '[A-Za-z_][A-Za-z0-9_]*' | sort -u)"
  for f in $all; do case $f in e1_* | _e1_* | fetch_acks | ident_capture | ident_cmp | verify_ack | probe_delivery | type_when_ready | panefile | KXW | sbx_identity_guard | sbx_discover | O | stop_rules | d1_full_approval_ok) w="$w $f" ;; esac; done
  while [ -n "$w" ]; do
    new=
    for f in $w; do
      [ -n "${have[$f]:-}" ] && [ -z "${seen[$f]:-}" ] || continue
      seen[$f]=1
      for t in $(declare -f "$f" | grep -o -E '[A-Za-z_][A-Za-z0-9_]*' | sort -u); do [ -n "${have[$t]:-}" ] && [ -z "${seen[$t]:-}" ] && new="$new $t"; done
    done
    w=$new
  done
  E1_UNSET=
  for f in $all; do case $_E1_PRE_FNS in *" $f "*) continue ;; esac; [ -n "${seen[$f]:-}" ] || { unset -f "$f"; E1_UNSET="$E1_UNSET $f"; }; done
}
_e1_prune || return 2 2>/dev/null || exit 2
_e1_lint_paths || return 2 2>/dev/null || exit 2
