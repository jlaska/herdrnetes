#!/usr/bin/env bash
# EXP-009 counter image variant: offline lint of the Containerfile, the proposed workflow and validate.sh (agent-generated).
# No container engine, no network, no registry, no cluster, no credential. The workflow's source-pin steps are executed
# with `git` replaced by a shell function. Optional tools: shellcheck (else SKIP), pyyaml via uv offline or python3 (else
# SKIP). validate.sh --self-test makes no git call; the parser drift and missing-function FAILs are tested on scratch copies.
#   bash experiments/exp-009/counter-image/tests/run.sh
# Prints PASS n / FAIL n / SKIP n; exit 0 only when FAIL is 0.
# shellcheck disable=SC2016,SC2015,SC2126 # literal patterns in single quotes; `a && ok || bad` reporting as in the D1/D2 suites; grep -l | wc -l counts files
set -uo pipefail
export LC_ALL=C KUBECONFIG=/dev/null
T=$(cd "$(dirname "$0")" && pwd); D=$(cd "$T/.." && pwd); R=$(cd "$D/../../.." && pwd)
CF=$D/Containerfile WF=$D/proposed-workflow-exp009-counter-image.yml V=$D/validate.sh
SC=$(mktemp -d); trap 'rm -rf "$SC"' EXIT
PASS=0 FAIL=0 SKIP=0
ok() { PASS=$((PASS + 1)); echo "ok   $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
skip() { SKIP=$((SKIP + 1)); echo "SKIP $*"; }
chk() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$2] got [$3]"; fi; }
ins() { grep -v -E '^[[:space:]]*(#|$)' "$CF" | sed -E 's/[[:space:]].*//' | grep -E '^[A-Z]+$'; }   # instruction keywords, in order
DIGEST_RE='ghcr\.io/jlaska/herdrnetes-exec@sha256:[0-9a-f]{64}'

echo "-- Containerfile"
pin=$(sed -n 's/^COUNTER_IMG=//p' "$R/experiments/exp-008/stage-d/k8s/sandbox-counter.env")
base=$(sed -n 's/^ARG BASE_IMAGE=//p' "$CF")
chk "exactly one FROM, and it is FROM \${BASE_IMAGE}" "1 FROM \${BASE_IMAGE}" "$(grep -c '^FROM ' "$CF") $(grep '^FROM ' "$CF")"
chk "BASE_IMAGE is digest-pinned" 1 "$(grep -c -E "^ARG BASE_IMAGE=$DIGEST_RE\$" "$CF")"
chk "BASE_IMAGE equals the current counter pin (exp-008 stage-d sandbox-counter.env)" "$pin" "$base"
for a in PYTHON3_MINIMAL_VERSION PYTHON3_13_VERSION LIBEXPAT1_VERSION; do
  v=$(sed -n "s/^ARG $a=//p" "$CF")
  if [[ $v =~ ^([0-9]+:)?[0-9][A-Za-z0-9.+~]*-[A-Za-z0-9.+~]+$ ]]; then ok "$a is an exact Debian version ($v)"; else bad "$a is not an exact Debian version: [$v]"; fi
done
inst() { sed -n '/apt-get install -y --no-install-recommends/,/rm -rf \/var\/lib\/apt\/lists/p' "$CF"; }   # the install command's lines
chk "python3-minimal is installed at the pinned ARG" 1 "$(inst | grep -c -F '"python3-minimal=${PYTHON3_MINIMAL_VERSION}"')"
chk "python3.13-minimal and libpython3.13-minimal are installed at the pinned ARG" 2 "$(inst | grep -c -E '"(lib)?python3\.13-minimal=\$\{PYTHON3_13_VERSION\}"')"
chk "libexpat1 is installed at the pinned ARG" 1 "$(inst | grep -c -F '"libexpat1=${LIBEXPAT1_VERSION}"')"
chk "the install names exactly four packages" 4 "$(inst | grep -c -E '^      "[a-z0-9.+-]+=\$\{[A-Z0-9_]+\}"')"
chk "the RUN fails the build unless the added set is exactly the four pins" 1 "$(grep -c -F 'added packages are not exactly the pins' "$CF")"
lno() { grep -n -F -e "$1" "$CF" | head -n 1 | cut -d: -f1; }
lp=$(lno 'apt-cache policy python3-minimal'); li=$(lno 'apt-get install -y --no-install-recommends'); lr=$(lno 'rm -rf /var/lib/apt/lists/*'); lm=$(lno '>/usr/share/exp009-counter-manifest.txt')
if [ -n "$lp" ] && [ -n "$li" ] && [ -n "$lr" ] && [ -n "$lm" ] && [ "$lp" -lt "$li" ] && [ "$li" -lt "$lr" ] && [ "$lr" -lt "$lm" ]; then
  ok "apt-cache policy, then install, then apt lists cleared, then manifest written (lines $lp $li $lr $lm)"
else bad "apt-cache policy / install / lists cleared / manifest order (lines ${lp:-?} ${li:-?} ${lr:-?} ${lm:-?})"; fi
chk "the RUN fails the build when a base package changes" 1 "$(grep -c -F 'base packages changed or removed' "$CF")"
chk "instruction sequence: ARG FROM ARG ARG ARG ARG USER RUN LABEL USER" "ARG FROM ARG ARG ARG ARG USER RUN LABEL USER" "$(ins | tr '\n' ' ' | sed 's/ $//')"
chk "root only for the install: USER 0 before the RUN, USER 1000:1000 last" "USER 0|USER 1000:1000" "$(grep -E '^USER ' "$CF" | tr '\n' '|' | sed 's/|$//')"
chk "no ENTRYPOINT, CMD, COPY, ADD, ENV, SHELL, WORKDIR, VOLUME or EXPOSE (all inherited from the base)" 0 "$(ins | grep -c -E '^(ENTRYPOINT|CMD|COPY|ADD|ENV|SHELL|WORKDIR|VOLUME|EXPOSE)$')"

echo "-- proposed workflow"
case $WF in */.github/*) bad "workflow copy must not be under .github/" ;; *) ok "workflow is an inactive copy outside .github/" ;; esac
grep -q 'owner installs it as' "$WF" && grep -q 'the owner dispatches it' "$WF" && grep -q 'agent token has no' "$WF" && ok "header: the owner installs and dispatches it; the agent token has no workflow scope" || bad "header text"
onb=$(awk '/^on:/ {f = 1; print; next} f && /^[^ #]/ {exit} f' "$WF")
chk "on: has exactly one trigger, workflow_dispatch" "workflow_dispatch" "$(grep -E '^  [A-Za-z_]+:' <<<"$onb" | sed -E 's/^  ([A-Za-z_]+):.*/\1/' | tr '\n' ' ' | sed 's/ $//')"
chk "no other trigger keyword anywhere at top level" 0 "$(grep -c -E '^(on|"on"|true): *\[|^  (push|pull_request|pull_request_target|schedule|workflow_run|repository_dispatch|workflow_call|release|issue_comment):' "$WF")"
PYY=
if command -v uv >/dev/null 2>&1 && uv run --no-project --offline --with pyyaml python -I -c 'import yaml' >/dev/null 2>&1; then PYY=(uv run --no-project --offline --with pyyaml python -I)
elif python3 -I -c 'import yaml' >/dev/null 2>&1; then PYY=(python3 -I); fi
if [ -n "${PYY[*]}" ]; then
  o=$("${PYY[@]}" -c 'import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
on = d.get(True, d.get("on"))
s = [x.get("name") or x.get("uses") for x in d["jobs"]["build"]["steps"]]
print("on=" + ",".join(sorted(on)) if isinstance(on, dict) else "on=" + repr(on))
print("perm=" + ",".join(k + ":" + v for k, v in sorted(d["permissions"].items())))
print("if=" + str(sum(1 for x in d["jobs"]["build"]["steps"] if "if" in x or "continue-on-error" in x)))
print("steps=" + "|".join(s))' "$WF" 2>&1)
  chk "pyyaml: the only trigger is workflow_dispatch" "on=workflow_dispatch" "$(grep '^on=' <<<"$o")"
  chk "pyyaml: permissions are contents:read, packages:write" "perm=contents:read,packages:write" "$(grep '^perm=' <<<"$o")"
  chk "pyyaml: no step has if: or continue-on-error" "if=0" "$(grep '^if=' <<<"$o")"
  STEPS=$(sed -n 's/^steps=//p' <<<"$o" | tr '|' '\n')
else skip "pyyaml not available offline (structural YAML checks)"; STEPS=$(sed -n 's/^      - name: //p; s/^      - uses: //p' "$WF"); fi
pos() { grep -n -x -F -e "$1" <<<"$STEPS" | head -n 1 | cut -d: -f1; }
ORDER=('Refuse a non-main dispatch or a placeholder SOURCE_SHA' 'actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1'
  'Verify the checkout is the pinned source commit on main' 'Verify the Containerfile base pin equals BASE_IMAGE'
  'Pull the base image (anonymous, by digest, before any login)' 'Build' 'Host Python for validate.sh' 'Validate (validate.sh)'
  'Refuse an existing tag (anonymous, before login)' 'Log in to GHCR (GITHUB_TOKEN)' 'Push and report digest'
  'Re-validate the published digest (empty local store, anonymous pull by digest)')
got=; for st in "${ORDER[@]}"; do got="$got $(pos "$st")"; done
chk "steps, in this exact order: main/placeholder refusal, checkout, verify on main, base pin, base pull, build, host python, validate, tag-free check, login, push, re-validate" \
  " 1 2 3 4 5 6 7 8 9 10 11 12|12" "$got|$(grep -c . <<<"$STEPS")"
chk "no always(), continue-on-error or if: anywhere" 0 "$(grep -c -E 'always\(\)|continue-on-error|^ +if:' "$WF")"
chk "the only secret is GITHUB_TOKEN" "secrets.GITHUB_TOKEN" "$(grep -o -E 'secrets\.[A-Za-z_]+' "$WF" | sort -u | tr '\n' ' ' | sed 's/ $//')"
chk "docker login appears once, in the login step, after validation" 1 "$(grep -c 'docker login' "$WF")"
chk "validate.sh runs three times: self-test, local build, published digest (all --engine docker --base \$BASE_IMAGE)" 3 "$(grep -c -E '^          bash "\$CONTEXT/validate.sh" (--self-test|--engine docker --base "\$BASE_IMAGE" ("\$IMAGE:\$TAG"|"\$ref"))$' "$WF")"
chk "checkout has fetch-depth: 0 and persist-credentials: false" 2 "$(grep -c -E '^          (fetch-depth: 0|persist-credentials: false)$' "$WF")"
chk "push target is ghcr.io/jlaska/herdrnetes-exec:exp009-counter-py1" "ghcr.io/jlaska/herdrnetes-exec exp009-counter-py1" "$(sed -n 's/^  IMAGE: //p' "$WF") $(sed -n 's/^  TAG: //p' "$WF")"
chk "workflow BASE_IMAGE equals the Containerfile pin" "$base" "$(sed -n 's/^  BASE_IMAGE: //p' "$WF")"
sha=$(sed -n 's/^  SOURCE_SHA: //p' "$WF")
if [[ $sha =~ ^[0-9a-f]{40}$ ]]; then skip "SOURCE_SHA is set ($sha): the placeholder check below uses a synthetic placeholder"; else ok "SOURCE_SHA is still a placeholder in this proposal ($sha)"; fi
# the step scripts themselves, executed with `git` and `docker` replaced by shell functions (no binary is executed)
step_run() { awk -v n="      - name: $1" '$0 == n {f = 1; next} f && /^        run: \|$/ {r = 1; next} r && /^          / {print substr($0, 11); next} r && /^ {0,8}[^ ]/ {exit} f && /^      - / {exit}' "$WF"; }
s0=$(step_run 'Refuse a non-main dispatch or a placeholder SOURCE_SHA'); s1=$(step_run 'Verify the checkout is the pinned source commit on main')
s2=$(step_run 'Refuse an existing tag (anonymous, before login)'); s3=$(step_run 'Push and report digest'); s4=$(step_run 'Re-validate the published digest (empty local store, anonymous pull by digest)')
H=0123456789abcdef0123456789abcdef01234567
# git: rev-parse HEAD -> FAKE_HEAD; fetch -> FAKE_FETCH rc; rev-parse --verify -> 0; merge-base --is-ancestor -> FAKE_ANC rc
GITSHIM='git() { case "$*" in "rev-parse HEAD") echo "$FAKE_HEAD" ;; fetch\ *) return "${FAKE_FETCH:-0}" ;; "rev-parse --verify --quiet refs/remotes/exp009/main") echo x ;;
  "merge-base --is-ancestor $SOURCE_SHA refs/remotes/exp009/main") return "${FAKE_ANC:-0}" ;; *) echo "git shim: unexpected git $*" >&2; return 99 ;; esac; }'
# docker manifest inspect -> prints FAKE_MI_OUT, returns FAKE_MI_RC
DOCKERSHIM='docker() { [ "$1 $2" = "manifest inspect" ] || return 99; printf "%s\n" "$FAKE_MI_OUT"; return "$FAKE_MI_RC"; }'
# sr <script> <SOURCE_SHA> <fake HEAD> [VAR=value...]: GITHUB_REF defaults to refs/heads/main
sr() { local sc=$1 sh=$2 hd=$3; shift 3
  (cd "$SC" && env -i PATH=/usr/bin:/bin GITHUB_REF=refs/heads/main GITHUB_SERVER_URL=https://github.invalid GITHUB_REPOSITORY=o/r IMAGE=i TAG=t \
    SOURCE_SHA="$sh" FAKE_HEAD="$hd" "$@" bash -c "$GITSHIM
$DOCKERSHIM
$sc" >/dev/null 2>&1); echo $?; }
[ -n "$s0" ] && [ -n "$s1" ] && [ -n "$s2" ] && [ -n "$s3" ] && [ -n "$s4" ] && ok "extracted the five step scripts under test" || bad "could not extract the step scripts"
chk "placeholder SOURCE_SHA fails the first step (fail closed)" 1 "$(sr "$s0" "$sha" "$H")"
chk "synthetic placeholder fails the first step" 1 "$(sr "$s0" REPLACE-WITH-REVIEWED-SQUASH-COMMIT-ON-MAIN "$H")"
chk "short or upper-case SHA fails the first step" "1 1" "$(sr "$s0" 0123456 "$H") $(sr "$s0" "${H^^}" "$H")"
chk "a 40-hex SOURCE_SHA dispatched from main passes the first step" 0 "$(sr "$s0" "$H" "$H")"
chk "a dispatch from another ref fails the first step" "1 1 1" "$(sr "$s0" "$H" "$H" GITHUB_REF=refs/heads/agent/x) $(sr "$s0" "$H" "$H" GITHUB_REF=refs/tags/v1) $(sr "$s0" "$H" "$H" GITHUB_REF=)"
chk "verify step: placeholder fails" 1 "$(sr "$s1" "$sha" "$H")"
chk "verify step: HEAD != SOURCE_SHA fails" 1 "$(sr "$s1" "$H" ffffffffffffffffffffffffffffffffffffffff)"
chk "verify step: SOURCE_SHA not on main fails" 1 "$(sr "$s1" "$H" "$H" FAKE_ANC=1)"
chk "verify step: main cannot be fetched fails" 1 "$(sr "$s1" "$H" "$H" FAKE_FETCH=128)"
chk "verify step: HEAD == SOURCE_SHA on main passes" 0 "$(sr "$s1" "$H" "$H")"
chk "tag check: an existing tag fails" 1 "$(sr "$s2" "$H" "$H" FAKE_MI_RC=0 FAKE_MI_OUT='{"schemaVersion":2}')"
chk "tag check: the registry's not-found passes" "0 0" "$(sr "$s2" "$H" "$H" FAKE_MI_RC=1 FAKE_MI_OUT='no such manifest: i:t') $(sr "$s2" "$H" "$H" FAKE_MI_RC=1 FAKE_MI_OUT='manifest unknown')"
chk "tag check: any other error fails closed" "1 1" "$(sr "$s2" "$H" "$H" FAKE_MI_RC=1 FAKE_MI_OUT='unauthorized: authentication required') $(sr "$s2" "$H" "$H" FAKE_MI_RC=1 FAKE_MI_OUT='')"
chk "push and re-validate steps run with set -euo pipefail" "set -euo pipefail|set -euo pipefail" "$(head -n 1 <<<"$s3")|$(head -n 1 <<<"$s4")"
chk "push step tees through pipefail and records the digest" 2 "$(grep -c -E '^docker push "\$IMAGE:\$TAG" \| tee |>"\$RUNNER_TEMP/digest"$' <<<"$s3")"
ln4() { grep -n -x -F -e "$1" <<<"$s4" | head -n 1 | cut -d: -f1; }
o4="$(ln4 'docker logout ghcr.io') $(ln4 'vid=$(cat "$RUNNER_TEMP/validated-id"); vlayers=$(cat "$RUNNER_TEMP/validated-layers")') $(ln4 'docker system prune -af') $(ln4 'docker builder prune -af') $(ln4 'docker pull "$BASE_IMAGE"') $(ln4 'docker pull "$ref" | tee "$RUNNER_TEMP/pull.log"') $(ln4 'bash "$CONTEXT/validate.sh" --engine docker --base "$BASE_IMAGE" "$ref"')"
if read -r a b c d e f g <<<"$o4" && [ -n "$g" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] && [ "$c" -lt "$d" ] && [ "$d" -lt "$e" ] && [ "$e" -lt "$f" ] && [ "$f" -lt "$g" ]; then
  ok "re-validate order: logout, recorded id/layers read, system and builder prune, base pull, digest pull, validate.sh ($o4)"
else bad "re-validate order (lines: $o4)"; fi
# the re-validate step, executed with docker and validate.sh stand-ins
RT=$SC/rt; mkdir -p "$RT/ctx"; printf 'sha256:%064d\n' 7 >"$RT/digest"; echo sha256:aaa >"$RT/validated-id"; echo '["sha256:l1"]' >"$RT/validated-layers"
printf 'printf "| PASS | stub |\\n" >"$VALIDATE_TABLE_FILE"; exit "${FAKE_VALIDATE_RC:-0}"\n' >"$RT/ctx/validate.sh"
DOCKERSHIM4='docker() { case "$1 $2" in "logout ghcr.io"|"system prune"|"builder prune") return 0 ;; "image rm") return 0 ;;
  "image ls") [ "${FAKE_LEFT:-0}" = 0 ] || echo leftover; return 0 ;;
  "image inspect") case "$*" in *".Id"*) echo "${FAKE_ID:-sha256:aaa}" ;; *RootFS*) echo "${FAKE_LAYERS:-[\"sha256:l1\"]}" ;; *) return "${FAKE_STILL:-1}" ;; esac ;;
  "pull "*) echo "x: Pull complete" ;; *) echo "docker shim: unexpected $*" >&2; return 99 ;; esac; }'
s4r() { : >"$RT/summary"; (cd "$SC" && env -i PATH=/usr/bin:/bin RUNNER_TEMP="$RT" CONTEXT="$RT/ctx" GITHUB_STEP_SUMMARY="$RT/summary" VALIDATE_TABLE_FILE="$RT/table" \
  IMAGE=i TAG=t BASE_IMAGE=b "$@" bash -c "$DOCKERSHIM4
$s4" >/dev/null 2>&1); echo "$?$(grep -q '^\*\*VALIDATED: ' "$RT/summary" && echo +VALIDATED)"; }
chk "re-validate step: clean store, equal id and layers, validate.sh passes -> exit 0 and VALIDATED appended" "0+VALIDATED" "$(s4r)"
chk "re-validate step: images left after the prune -> fails, no VALIDATED" 1 "$(s4r FAKE_LEFT=1)"
chk "re-validate step: the digest still local after the prune -> fails, no VALIDATED" 1 "$(s4r FAKE_STILL=0)"
chk "re-validate step: image id or layers differ -> fails, no VALIDATED" "1 1" "$(s4r FAKE_ID=sha256:bbb) $(s4r FAKE_LAYERS='["sha256:l2"]')"
chk "re-validate step: validate.sh fails on the digest -> fails, no VALIDATED" 1 "$(s4r FAKE_VALIDATE_RC=1)"
chk "summary is default-negative: DO NOT PIN in the push step, VALIDATED only in the re-validate step" "1 0 0 1" \
  "$(grep -c 'DO NOT PIN: published digest not yet validated' <<<"$s3") $(grep -c 'VALIDATED: ' <<<"$s3") $(grep -c 'DO NOT PIN' <<<"$s4") $(grep -c 'echo "\*\*VALIDATED: ' <<<"$s4")"


echo "-- validate.sh"
bash -n "$V" && ok "bash -n validate.sh" || bad "bash -n validate.sh"
bash -n "$T/run.sh" && ok "bash -n tests/run.sh" || bad "bash -n tests/run.sh"
if command -v shellcheck >/dev/null 2>&1; then
  o=$(shellcheck "$V" "$T/run.sh" "$T/mutation-controls.sh" 2>&1); [ -z "$o" ] && ok "shellcheck clean ($(shellcheck --version | sed -n 's/^version: //p'))" || bad "shellcheck: $(head -n 8 <<<"$o")"
else skip "shellcheck not on PATH"; fi
code=$(grep -v -E '^[[:space:]]*#' "$V")
chk "HARDEN has --network=none and --pull=never" 1 "$(grep -c -E '^HARDEN=\(--network=none --pull=never ' <<<"$code")"
chk "every container run uses HARDEN" "$(grep -c -E '"\$ENGINE" run ' <<<"$code")" "$(grep -E '"\$ENGINE" run ' <<<"$code" | grep -c -F '"${HARDEN[@]}"')"
chk "E8/E11 listings: create (--network=none --pull=never), export, rm; never started, no uid 0, no added capability" "1 1|0" \
  "$(grep -c -E '"\$ENGINE" create --name "\$c" --network=none --pull=never "\$1"' <<<"$code") $(grep -c -E '"\$ENGINE" export "\$c" \| "\$\{PYRUN\[@\]\}"' <<<"$code")|$(grep -c -E '"\$ENGINE" +start\b|--user 0|--cap-add|LISTFLAGS|LISTSH' <<<"$code")"
chk "dpkg database pins: 8 .list/.md5sums sha256 values + the conffile, 8 unhashed entries with targets, 4 excluded counts" "8 1 8 4" \
  "$(grep -c -E '^  \[/var/lib/dpkg/info/[a-z0-9.+:-]+\.(list|md5sums)\]=[0-9a-f]{64}$' "$V") $(grep -c -E '^  \[/etc/python3\.13/sitecustomize\.py\]=[0-9a-f]{64}$' "$V") $(sed -n "/^PIN_NOMD5='/,/'$/p" "$V" | grep -c -E $'\t(l\t[^\t-][^\t]*|f\t-|absent\t-)\t/') $(grep -o -E '\[[a-z0-9.+-]+\]=[0-9]+' <<<"$(grep '^declare -A PIN_EXCLUDED=' "$V")" | wc -l)"
chk "no engine pull, login, push, build or load" 0 "$(grep -c -E '"\$ENGINE" +(pull|login|push|build|load|import|tag)\b|(docker|podman) +(pull|login|push)\b' <<<"$code")"
chk "repo copies compared: exp-006 counter.sh and entrypoint.sh" 2 "$(grep -c -E 'sha256sum "\$EXP006/(counter|entrypoint)\.sh"' <<<"$code" | awk '{print $1 * 2}')"
o=$(env -i PATH="$PATH" HOME="${HOME:-/nonexistent}" bash "$V" --self-test 2>&1); r=$?
chk "validate.sh --self-test passes" 0 "$r"
[ "$r" = 0 ] || tail -n 25 <<<"$o"
# Scratch tree: a copy of validate.sh beside copies of lib-d2.sh (the real exp-008 file is never edited). validate.sh derives
# its repo root from its own location, so the scratch tree is the repo it sees.
ST=$SC/tree; mkdir -p "$ST/experiments/exp-009/counter-image" "$ST/experiments/exp-008/stage-d/d2"
cp "$V" "$ST/experiments/exp-009/counter-image/validate.sh"; SL=$ST/experiments/exp-008/stage-d/d2/lib-d2.sh; SV=$ST/experiments/exp-009/counter-image/validate.sh
LIB=$R/experiments/exp-008/stage-d/d2/lib-d2.sh
st() { env -i PATH="$PATH" HOME="${HOME:-/nonexistent}" bash "$SV" --self-test 2>&1; }
cp "$LIB" "$SL"; o=$(st); r=$?
chk "scratch copy of the unmodified lib-d2.sh: --self-test passes, drift pin PASS" "0 1" "$r $(grep -c '^PASS X0 D2 parser text equals the drift pin' <<<"$o")"
cp "$LIB" "$SL"; sed -i '/^d2_x5_verdict() {$/,/^}$/s/^  local f=\$1 path=\$2 rc=\$3 k kf v$/  local f=$1 path=$2 rc=$3 k kf v w/' "$SL"
chk "scratch lib-d2.sh differs from the real one (modified parser text)" 1 "$(cmp -s "$LIB" "$SL"; echo $?)"
o=$(st); r=$?
chk "modified parser text in a scratch lib-d2.sh: --self-test fails with the drift FAIL" "1 1" "$r $(grep -c '^FAIL X0 D2 parser text equals the drift pin: drift: re-review the parser and update the pin$' <<<"$o")"
LOADS='^FAIL X0 D2 parser loads: d2_x5_verdict, d2_policy_verdict, D2_PROBE_DESTS$'
DRIFT='^FAIL X0 D2 parser text equals the drift pin: drift: re-review the parser and update the pin$'
for fn in d2_x5_verdict d2_policy_verdict; do
  cp "$LIB" "$SL"; sed -i "s/^$fn() {\$/${fn}_renamed() {/" "$SL"
  o=$(st); r=$?
  chk "scratch lib-d2.sh without $fn: --self-test FAILs with the exact parser-load and drift-pin lines, no SKIP" "1 1 1 0" "$r $(grep -c "$LOADS" <<<"$o") $(grep -c "$DRIFT" <<<"$o") $(grep -c '^SKIP' <<<"$o")"
done
rm -f "$SL"; o=$(st); r=$?
chk "no scratch lib-d2.sh at all: --self-test FAILs X5 extraction, WXS form, parser load and drift pin" "1 1 1 1 1" "$r $(grep -c '^FAIL X0 X5 code extracted from lib-d2.sh: unexpected shape$' <<<"$o") $(grep -c '^FAIL X0 lib-d2.sh runs X5 as' <<<"$o") $(grep -c "$LOADS" <<<"$o") $(grep -c "$DRIFT" <<<"$o")"
# Image mode without a container engine: a stub `podman` answers only the python3 and X5 probes (the P block); every other
# check FAILs, which is expected here. Only the P2c/P3 lines are asserted.
mkdir -p "$SC/bin"; cat >"$SC/bin/podman" <<'STUB'
#!/bin/sh
case " $* " in
  *" run -i "*) cat >/dev/null ;;
  *"command -v python3"*) printf 'which=/usr/bin/python3\nreal=/usr/bin/python3.13\nexe=/usr/bin/python3.13\nversion=Python 3.13.5\n' ;;
  *"python3 -I -c"*) printf 'probe_key_form=absent\ndisallowed_host=blocked:gaierror:-3\nanthropic_from_python=blocked:gaierror:-3\n' ;;
esac
exit 0
STUB
chmod +x "$SC/bin/podman"
im() { env -i PATH="$SC/bin:$PATH" HOME="${HOME:-/nonexistent}" timeout 120 bash "$SV" --engine podman localhost/stub 2>&1; }
cp "$LIB" "$SL"; o=$(im)
chk "image mode (stub engine), unmodified scratch lib-d2.sh: P2c INFO and P3 PASS, no parser FAIL" "1 1 0" "$(grep -c '^INFO P2c ' <<<"$o") $(grep -c '^PASS P3 ' <<<"$o") $(grep -c 'parser unusable' <<<"$o")"
cp "$LIB" "$SL"; sed -i '/^d2_x5_verdict() {$/,/^}$/s/^  local f=\$1 path=\$2 rc=\$3 k kf v$/&\n  echo pass; return 0/' "$SL"
chk "scratch lib-d2.sh has a loosened d2_x5_verdict (echo pass)" 1 "$(grep -c '^  echo pass; return 0$' "$SL")"
o=$(im)
chk "image mode, loosened parser: P2c and P3 FAIL naming the drift, no P3 PASS" "1 1 0" "$(grep -c '^FAIL P2c synthetic DENIED records parsed by d2_policy_verdict: parser unusable: drift: re-review the parser and update the pin$' <<<"$o") $(grep -c '^FAIL P3 X5 probe code from lib-d2.sh: parser unusable: drift: re-review the parser and update the pin$' <<<"$o") $(grep -c '^PASS P3 ' <<<"$o")"
cp "$LIB" "$SL"; sed -i "s/^d2_policy_verdict() {\$/d2_policy_verdict_renamed() {/" "$SL"
o=$(im)
chk "image mode, d2_policy_verdict missing: P2c and P3 FAIL naming the missing function, no P3 PASS" "1 1 0" "$(grep -c '^FAIL P2c synthetic DENIED records parsed by d2_policy_verdict: parser unusable: D2 parser not loadable from lib-d2.sh (file or a function missing)$' <<<"$o") $(grep -c '^FAIL P3 X5 probe code from lib-d2.sh: parser unusable: D2 parser not loadable from lib-d2.sh (file or a function missing)$' <<<"$o") $(grep -c '^PASS P3 ' <<<"$o")"
rm -f "$SL"; o=$(im)
chk "image mode, no lib-d2.sh: P3 FAILs on the X5 extraction" 1 "$(grep -c '^FAIL P3 X5 probe code from lib-d2.sh: X5 code extraction from lib-d2.sh failed$' <<<"$o")"
cp "$LIB" "$SL"
chk "no embedded parser copy, git-object comparison or VALIDATE_GIT remains in validate.sh" 0 "$(grep -c -E 'EMBED_D2_PARSER|D2PARSER|VALIDATE_GIT|c45def3|git -C|git show' "$V")"
chk "drift pin is a sha256 and names the PR #68 squash commit" "1 1" "$(grep -c -E '^D2_PARSER_SHA256=[0-9a-f]{64}$' "$V") $(grep -c -E '^D2_PARSER_PIN_COMMIT=c42bfe6c0ea055777050de8abd0316580b030f67$' "$V")"
chk "validate.sh refuses to run without an image" 2 "$(bash "$V" >/dev/null 2>&1; echo $?)"
chk "image check ids are unique: every ok_if id outside the self-test (X*) occurs once" "" "$(grep -o -E 'ok_if "?[A-WYZ][0-9]+[a-z]?\b' <<<"$code" | awk '{print $2}' | tr -d '"' | sort | uniq -d | tr '\n' ' ')"

echo "-- tests/mutation-controls.sh (not run here: it builds images)"
M=$T/mutation-controls.sh; mc=$(grep -v -E '^[[:space:]]*#' "$M")
bash -n "$M" && ok "bash -n mutation-controls.sh" || bad "bash -n mutation-controls.sh"
chk "every build is podman build --pull=never --network=none" "$(grep -c -E '(podman|docker) build' <<<"$mc")" "$(grep -c -E 'podman build --pull=never --network=none ' <<<"$mc")"
chk "no pull, push, login or run outside validate.sh" 0 "$(grep -c -E '(podman|docker) +(pull|push|login|run)\b' <<<"$mc")"
chk "mutants build FROM the local variant only" 1 "$(grep -c -F "printf 'FROM %s\n%s\n' \"\$VARIANT\"" <<<"$mc")"
chk "twenty-two mutants, the control expecting no FAIL" "control counter-byte counter-tick extra-file user-root entrypoint extra-pkg pyc-planted base-modified etc-new state-drop conffile excluded-recreated owned-modified delete-pinned hide-exclude empty-md5sums list-append symlink-retarget conffile-and-status mtab-retarget mtab-docker-form|" "$(sed -n "s/^NAMES='\(.*\)'$/\1/p" "$M")|$(sed -n "s/^EXPECT\[control\]='\(.*\)'$/\1/p" "$M")"

echo "-- historical pins unchanged"
chk "D1 counter pin (sandbox-counter.env)" 1 "$(grep -c -x 'COUNTER_IMG=ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16' "$R/experiments/exp-008/stage-d/k8s/sandbox-counter.env")"
chk "exp006 stage-3 agent image base (exec-image-agent EXEC_BASE)" 1 "$(grep -c -x 'ARG EXEC_BASE=ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16' "$R/experiments/exp-006/exec-image-agent/Containerfile")"
chk "exp006 stage-2 counter image installs no python (unchanged source)" 0 "$(grep -v '^#' "$R/experiments/exp-006/exec-image/Containerfile" | grep -c -i python)"
# Besides the EXP-006 base, only the digest pinned for E1 (e1/k8s/sandbox-counter-e1.env, revalidated by run 47888419080 and recorded verbatim
# in README.md) may be named; any other herdrnetes-exec digest in this directory still fails.
PINNED_E1=$(sed -n 's/^E1_COUNTER_IMG=ghcr\.io\/jlaska\/herdrnetes-exec@sha256:\([0-9a-f]\{64\}\)$/\1/p' "$R/experiments/exp-009/e1/k8s/sandbox-counter-e1.env")
chk "the E1 pin is a full digest (read for the next check)" 64 "${#PINNED_E1}"
chk "no file in this directory names a new herdrnetes-exec digest (other than the base and the E1 pin)" 0 "$(grep -r -h -o -E 'herdrnetes-exec@sha256:[0-9a-f]{64}' "$D" | grep -v -e 9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16 -e "${PINNED_E1:-no-pin}" | wc -l | tr -d ' ')"

echo "-- hygiene (publication scan)"
mapfile -t files < <(find "$D" -type f ! -path '*/__pycache__/*' | sort)
# the D2/D1 hygiene patterns (tests/d2/run.sh, tests/d1/run.sh) plus a few more token shapes; host-path fragments are split so
# that this file does not match itself
n1=$(grep -E -l 'sk-ant-[A-Za-z0-9_-]{20,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.|BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{10,}' "${files[@]}" 2>/dev/null | wc -l)
chk "no secret-shaped strings" 0 "$n1"
n2=$(grep -E -n '\.(internal|lan|corp|home\.arpa)\b|\b(10\.[0-9]+\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]+\.[0-9]+)\b' "${files[@]}" 2>/dev/null | wc -l)
chk "no internal hostnames or private IPs" 0 "$n2"
hp="/ho""me/|/Use""rs/|/tmp/cla""ude|/var/ho""me/|/ro""ot/"
chk "no absolute host paths" 0 "$(grep -E -n "$hp" "${files[@]}" 2>/dev/null | wc -l)"
echo "-- docker init-layer emulation script"
bash -n "$T/docker-initlayer-emulation.sh" && ok "docker-initlayer-emulation.sh parses (bash -n)" || bad "docker-initlayer-emulation.sh does not parse"
echo "-- proposed revalidation workflow"
RV=$D/proposed-workflow-exp009-counter-revalidate.yml
PD=sha256:1887e03a35d4d5189600bb14e9358c0a8adfd2a53fc1f153026f1a3d1b19a57c EI=sha256:00b36b64738b354a8355891bce8f6f0e409ed27db5e982dbcd9a0b8bedb36ac3
CKO=actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
# rvl <file>: prints the names of failed assertions (empty when the file passes every lint)
rvl() { local f=$1 o fails=() a b
  nf() { fails+=("$1"); }
  case $f in */.github/*) nf under-github ;; esac
  grep -q 'owner installs it as' "$f" && grep -q 'the owner dispatches it' "$f" && grep -q 'agent token has no' "$f" && grep -q 'INACTIVE COPY' "$f" && grep -q 'Agent-generated' "$f" || nf header
  [ "$(awk '/^on:/ {f = 1; print; next} f && /^[^ #]/ {exit} f' "$f" | grep -E '^  [A-Za-z_]+:' | sed -E 's/^  ([A-Za-z_]+):.*/\1/' | tr '\n' ' ')" = "workflow_dispatch " ] || nf trigger
  [ "$(grep -c -E '^  (push|pull_request|pull_request_target|schedule|workflow_run|repository_dispatch|workflow_call|release|issue_comment):' "$f")" = 0 ] || nf other-trigger
  [ "$(grep -c -E '^ *packages:' "$f")" = 0 ] || nf packages-key
  if [ -n "${PYY[*]}" ]; then
    o=$("${PYY[@]}" -c 'import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
print("perm=" + ",".join(k + ":" + v for k, v in sorted(d["permissions"].items())))
print("jobperm=" + str("permissions" in d["jobs"]["revalidate"]))
print("if=" + str(sum(1 for x in d["jobs"]["revalidate"]["steps"] if "if" in x or "continue-on-error" in x)))' "$f" 2>&1)
    [ "$(grep '^perm=' <<<"$o")" = "perm=contents:read" ] || nf permissions
    [ "$(grep '^jobperm=' <<<"$o")" = "jobperm=False" ] || nf job-permissions
    [ "$(grep '^if=' <<<"$o")" = "if=0" ] || nf if-or-coe
  fi
  [ "$(grep -c -E 'docker login|docker push|docker tag|docker build( |$)|secrets\.|GITHUB_TOKEN|GH_TOKEN|docker logout' "$f")" = 0 ] || nf forbidden-text
  [ "$(sed -n 's/^  PUBLISHED_DIGEST: //p' "$f")" = "$PD" ] || nf published-digest
  [ "$(sed -n 's/^  EXPECT_ID: //p' "$f")" = "$EI" ] || nf expect-id
  [ "$(sed -n 's/^  BASE_IMAGE: //p' "$f")" = "$(sed -n 's/^  BASE_IMAGE: //p' "$WF")" ] || nf base-image
  [ "$(sed -n 's/^  SOURCE_SHA: //p' "$f")" = REPLACE-WITH-REVIEWED-SQUASH-COMMIT-ON-MAIN ] || nf source-sha-placeholder
  [ "$(grep -c -E '^      - uses: ' "$f") $(grep -c -x -F "      - uses: $CKO # v7.0.1" "$f")" = "1 1" ] || nf checkout-pin
  [ "$(grep -c -E '^          (fetch-depth: 0|persist-credentials: false)$' "$f")" = 2 ] || nf checkout-opts
  [ "$(grep -c -E 'always\(\)|continue-on-error|^ +if:' "$f")" = 0 ] || nf if-text
  a=$(grep -n -F 'bash "$CONTEXT/validate.sh" --engine docker --base "$BASE_IMAGE" "$IMAGE@$PUBLISHED_DIGEST"' "$f" | cut -d: -f1 | tr '\n' ' ')
  [ "$(wc -w <<<"$a")" = 1 ] || nf validate-once
  b=$(grep -n -F '[ "$id" = "$EXPECT_ID" ]' "$f" | cut -d: -f1 | head -n 1)
  [ -n "$a" ] && [ -n "$b" ] && [ "${a% }" -gt "$b" ] || nf validate-after-id-check
  [ "$(grep -c -F 'bash "$CONTEXT/validate.sh" --self-test' "$f")" = 1 ] || nf self-test
  [ "$(grep -c -E '^\*\*REVALIDATED|echo "\*\*REVALIDATED: ' "$f")" = 1 ] || nf revalidated-once
  b=$(grep -n -E 'echo "\*\*REVALIDATED: ' "$f" | cut -d: -f1)
  [ -n "$a" ] && [ -n "$b" ] && [ "$b" -gt "${a% }" ] || nf revalidated-after-validate
  [ "$(awk -v v="${a% }" 'NR > v && /^      - name: / {c++} END {print c + 0}' "$f")" = 1 ] || nf revalidated-own-step
  [ "$(grep -c -F 'DO NOT PIN: published digest not yet re-validated' "$f")" = 1 ] || nf default-negative
  b=$(grep -n -F 'DO NOT PIN' "$f" | cut -d: -f1 | head -n 1); [ -n "$b" ] && [ -n "$a" ] && [ "$b" -lt "${a% }" ] || nf default-negative-early
  [ "$(grep -c -F 'echo "DOCKER_CONFIG=$cfg" >>"$GITHUB_ENV"' "$f")" = 1 ] && [ "$(grep -c -F 'cfg="$RUNNER_TEMP/empty-docker-config"' "$f")" = 1 ] && grep -q -F '[ -z "$(ls -A "$DOCKER_CONFIG")" ]' "$f" || nf docker-config
  [ "$(grep -c -E '^          docker pull "(\$BASE_IMAGE|\$IMAGE@\$PUBLISHED_DIGEST)"' "$f")" = 2 ] || nf pulls
  # run 47873397314: the prune must not run with the pull config. It runs with its own throwaway config, exported once,
  # and the pull config is created (and the pull config path named) only after both prunes; no export of the pull config.
  a=$(grep -n -x -F '          export DOCKER_CONFIG="$prune_cfg"' "$f" | cut -d: -f1 | tr '\n' ' ')
  b=$(grep -n -x -F '          docker system prune -af' "$f" | cut -d: -f1 | tr '\n' ' '); o=$(grep -n -x -F '          docker builder prune -af' "$f" | cut -d: -f1 | tr '\n' ' ')
  c=$(grep -n -x -F '          cfg="$RUNNER_TEMP/empty-docker-config"' "$f" | cut -d: -f1 | tr '\n' ' ')
  [ "$(wc -w <<<"$a$b$o$c")" = 4 ] && [ "${a% }" -lt "${b% }" ] && [ "${b% }" -lt "${o% }" ] && [ "${o% }" -lt "${c% }" ] \
    && [ "$(grep -c -x -F '          prune_cfg="$RUNNER_TEMP/prune-docker-config"' "$f")" = 1 ] \
    && [ "$(grep -c -E 'export DOCKER_CONFIG="?\$(cfg|\{cfg\}|RUNNER_TEMP/empty-docker-config)' "$f")" = 0 ] \
    && [ "$(grep -c -F 'DOCKER_CONFIG=' "$f")" = 2 ] || nf prune-config
  # the throwaway config is dropped before the pull config is made; both directories are made fresh (mkdir without -p)
  u=$(grep -n -x -F '          unset DOCKER_CONFIG' "$f" | cut -d: -f1 | tr '\n' ' ')
  [ "$(wc -w <<<"$u")" = 1 ] && [ -n "$o" ] && [ -n "$c" ] && [ "${o% }" -lt "${u% }" ] && [ "${u% }" -lt "${c% }" ] \
    && [ "$(grep -c -x -F -e '          mkdir "$cfg"' -e '          mkdir "$prune_cfg"' "$f")" = 2 ] && [ "$(grep -c -E 'mkdir -p "?\$(prune_)?cfg' "$f")" = 0 ] || nf config-fresh
  [ "$(grep -c -E '^ +docker pull ' "$f")" = 2 ] || nf pulls-only-two
  [ "$(grep -c -E '^ +docker (start|run|exec|load|import|commit) ' "$f")" = 0 ] || nf runs-image-code
  [ "$(grep -c -E 'timeout-minutes: [0-9]+$' "$f")" = 1 ] || nf timeout
  printf '%s ' "${fails[@]}"; }
r=$(rvl "$RV"); chk "revalidation workflow passes every lint" "" "${r% }"
# deliberate mutations of scratch copies: each must be caught by the named assertion
rvm() { local name=$1 want=$2 expr=$3; cp "$RV" "$SC/rv.yml"; sed -i "$expr" "$SC/rv.yml"; cmp -s "$RV" "$SC/rv.yml" && { bad "mutation $name did not change the copy"; return; }
  r=$(rvl "$SC/rv.yml"); case " $r" in *" $want "*) ok "mutation caught ($name -> $want)" ;; *) bad "mutation $name not caught as $want: [${r% }]" ;; esac; }
rvm "docker push added" forbidden-text 's|^          docker pull "\$BASE_IMAGE"$|&\n          docker push "$IMAGE@$PUBLISHED_DIGEST"|'
rvm "docker login added" forbidden-text 's|^          docker pull "\$BASE_IMAGE"$|          docker login ghcr.io\n&|'
rvm "docker tag added" forbidden-text 's|^          docker pull "\$BASE_IMAGE"$|&\n          docker tag a b|'
rvm "docker build added" forbidden-text 's|^          docker pull "\$BASE_IMAGE"$|&\n          docker build .|'
rvm "secrets reference added" forbidden-text 's|^          WORKFLOW_COMMIT: .*|&\n          X: ${{ secrets.X }}|'
rvm "packages: write added" packages-key 's|^  contents: read$|&\n  packages: write|'
rvm "packages: write added" permissions 's|^  contents: read$|&\n  packages: write|'
rvm "contents: write" permissions 's|^  contents: read$|  contents: write|'
rvm "different PUBLISHED_DIGEST" published-digest 's|^\(  PUBLISHED_DIGEST: sha256:1887\)e|\1f|'
rvm "different EXPECT_ID" expect-id 's|^\(  EXPECT_ID: sha256:00b3\)6|\17|'
rvm "tag instead of digest" published-digest 's|^  PUBLISHED_DIGEST: .*|  PUBLISHED_DIGEST: exp009-counter-py1|'
rvm "different BASE_IMAGE" base-image 's|^\(  BASE_IMAGE: .*@sha256:9c8f\)c|\1d|'
rvm "SOURCE_SHA set" source-sha-placeholder 's|^  SOURCE_SHA: .*|  SOURCE_SHA: 0123456789abcdef0123456789abcdef01234567|'
rvm "extra trigger" other-trigger 's|^  workflow_dispatch: {}$|&\n  push:|'
rvm "checkout unpinned" checkout-pin 's|checkout@3d3c[0-9a-f]*|checkout@v7|'
rvm "extra if:" if-or-coe 's|^      - name: Host Python for validate.sh$|&\n        if: always()|'
rvm "validate before id check" validate-after-id-check 's|\[ "\$id" = "\$EXPECT_ID" \]|[ "$id" = "$EXPECT_ID" ] # moved|;/^          bash "\$CONTEXT\/validate.sh" --engine docker/d;s|^      - name: Pull the base and the published digest.*|      - name: Early validate\n        run: bash "$CONTEXT/validate.sh" --engine docker --base "$BASE_IMAGE" "$IMAGE@$PUBLISHED_DIGEST"\n&|'
rvm "REVALIDATED written early" revalidated-after-validate 's|^            echo "\*\*REVALIDATED: .*||;s|^            echo "### EXP-009 counter image re-validation"$|&\n            echo "**REVALIDATED: x**"|'
rvm "DOCKER_CONFIG not exported" docker-config 's|^          echo "DOCKER_CONFIG=\$cfg" >>"\$GITHUB_ENV"$|          true|'
rvm "prune with the pull config (run 47873397314 form)" prune-config 's|^          export DOCKER_CONFIG="\$prune_cfg"$|          export DOCKER_CONFIG="$RUNNER_TEMP/empty-docker-config"|'
rvm "pull config exported before the prune" prune-config 's|^          export DOCKER_CONFIG="\$prune_cfg"$|&\n          export DOCKER_CONFIG="$cfg"|'
rvm "pull config created before the prune" prune-config '/^          cfg="\$RUNNER_TEMP\/empty-docker-config"$/d;s|^          prune_cfg="\$RUNNER_TEMP/prune-docker-config"$|          cfg="$RUNNER_TEMP/empty-docker-config"\n&|'
rvm "prune with the runner default config" prune-config '/^          export DOCKER_CONFIG="\$prune_cfg"$/d'
rvm "extra DOCKER_CONFIG= assignment" prune-config 's|^          docker builder prune -af$|&\n          DOCKER_CONFIG=$RUNNER_TEMP/x docker image ls|'
rvm "unset of the throwaway config removed" config-fresh '/^          unset DOCKER_CONFIG$/d'
rvm "pull config made with mkdir -p" config-fresh 's|^          mkdir "\$cfg"$|          mkdir -p "$cfg"|'
rvm "extra pull" pulls-only-two 's|^          docker pull "\$BASE_IMAGE"$|&\n          docker pull "$BASE_IMAGE"|'
rvm "image code run" runs-image-code 's|^          docker pull "\$BASE_IMAGE"$|&\n          docker run --rm "$BASE_IMAGE" true|'
# the evidence step: records only, runs no image code, content never fails it, command errors do
ev=$(awk '$0 == "      - name: Record the /etc/mtab listing of base and image containers (evidence only)" {f = 1; next} f && /^        run: \|$/ {r = 1; next} r && /^          / {print substr($0, 11); next} r {exit}' "$RV")
chk "evidence step: set -euo pipefail, create-only (no start/run), three creates, rm at the end" "set -euo pipefail 0 3 1" "$(head -n 1 <<<"$ev") $(grep -c -E 'docker (start|run|exec)' <<<"$ev") $(grep -c -E '^ *docker create ' <<<"$ev") $(grep -c -E '^docker rm mtab-base-1' <<<"$ev")"
# run it with a docker/tar stand-in: an mtab listing that differs, or none at all, passes; a failing docker create fails
EVD='docker() { case "$1" in create) return "${FAKE_CREATE_RC:-0}" ;; export) echo tarball ;; rm) return 0 ;; *) return 99 ;; esac; }
tar() { cat >/dev/null; printf "%s" "${FAKE_TAR:-}"; }
sleep() { :; }'
evr() { (cd "$SC" && env -i PATH=/usr/bin:/bin BASE_IMAGE=b IMAGE=i PUBLISHED_DIGEST=d "$@" bash -c "$EVD
$ev" >/dev/null 2>&1); echo $?; }
chk "evidence step: passes with an mtab line, with no mtab line, and fails when docker create fails" "0 0 1" "$(evr FAKE_TAR='lrwxrwxrwx 0/0 0 2026-01-01 00:00 etc/mtab -> /proc/mounts
') $(evr) $(evr FAKE_CREATE_RC=1)"

RW=$D/proposed-workflow-exp009-counter-revalidate.yml
rl() { grep -n -F -e "$1" "$RW" | head -n 1 | cut -d: -f1; }
gl=$(rl '      - name: Require that the added layer does not touch /etc/mtab (docker save, read on the host)'); il=$(rl '      - name: Require the pulled image id and record its layers'); vl=$(rl '      - name: Validate the published digest (validate.sh)')
if [ -n "$gl" ] && [ -n "$il" ] && [ -n "$vl" ] && [ "$il" -lt "$gl" ] && [ "$gl" -lt "$vl" ]; then ok "revalidation: the added-layer /etc/mtab gate runs after the id check and before validate.sh"; else bad "revalidation: added-layer gate order (${il:-?} ${gl:-?} ${vl:-?})"; fi
chk "revalidation: exactly one docker save, of the pinned digest into RUNNER_TEMP (reads layers; runs no image code)" "1|1" "$(grep -c -E '^ +docker save ' "$RW")|$(grep -c -x -F '          docker save "$IMAGE@$PUBLISHED_DIGEST" -o "$RUNNER_TEMP/image.tar"' "$RW")"
chk "revalidation: the layer gate rejects etc/mtab, its whiteout and an opaque whiteout of etc/, and requires 7 layers" 2 "$(grep -c -F -e 'if n in ("etc/mtab", "etc/.wh.mtab", "etc/.wh..wh..opq"):' -e 'if len(layers) != 7:' "$RW")"

# run 47873397314 regression, executed: the config step, then the pull step's preconditions, with a docker stand-in that
# (like buildx) writes client state into $DOCKER_CONFIG on a prune. The pull step stops before its first pull either way.
# The 39061b9 form (the pull config exported before the prune) must fail exactly as the run did; the fixed step must pass.
stepbody() { awk -v n="      - name: $2" '$0 == n {f = 1; next} f && /^        run: \|$/ {r = 1; next} r && /^          / {print substr($0, 11); next} r && /^ *$/ {print ""; next} r {exit}' "$1"; }
DKR='docker() { case "$1 $2" in "system prune"|"builder prune") [ -n "${DOCKER_CONFIG:-}" ] && mkdir -p "$DOCKER_CONFIG/buildx" && : >"$DOCKER_CONFIG/buildx/.lock" ; [ -n "${DOCKER_CONFIG:-}" ] || : >"$HOME/default-config-touched"; return 0 ;; "image ls") return 0 ;; "pull "*) echo pulled; return 0 ;; *) return 99 ;; esac; }'
cfgrun() { local wf=$1 t; t=$(mktemp -d "$SC/cfg.XXXXXX"); mkdir "$t/rt" "$t/hm"; : >"$t/env"
  (cd "$t" && env -i PATH=/usr/bin:/bin HOME="$t/hm" RUNNER_TEMP="$t/rt" GITHUB_ENV="$t/env" bash -c "$DKR
$(stepbody "$wf" 'Empty Docker config and empty local image store')" >"$t/cfg.out" 2>&1) || { echo "cfg-fail"; return; }
  [ ! -e "$t/hm/default-config-touched" ] || { echo "default-config-used"; return; }
  local dc; dc=$(sed -n 's/^DOCKER_CONFIG=//p' "$t/env")
  pre=$(stepbody "$wf" 'Pull the base and the published digest (anonymous, by digest)' | sed '/^docker pull /,$d')
  (cd "$t" && env -i PATH=/usr/bin:/bin HOME="$t/hm" RUNNER_TEMP="$t/rt" DOCKER_CONFIG="$dc" bash -c "$DKR
$pre" >"$t/pull.out" 2>&1) && echo "pull-preconditions-pass $(grep -c -E '^d buildx|^f buildx/\.lock' "$t/cfg.out")" || echo "pull-preconditions-fail $(grep -c 'is not empty' "$t/pull.out")"; }
chk "run 47873397314 regression: fixed step -> pull preconditions pass; the prune's buildx state is recorded by name (2 rows)" "pull-preconditions-pass 2" "$(cfgrun "$RV")"
if git -C "$R" cat-file -e 39061b9c2aed1fad2a3726265a11f16625503971 2>/dev/null; then
  git -C "$R" show 39061b9c2aed1fad2a3726265a11f16625503971:experiments/exp-009/counter-image/proposed-workflow-exp009-counter-revalidate.yml >"$SC/rv-39061b9.yml"
  chk "run 47873397314 regression: the 39061b9 step fails the pull precondition 'is not empty', as the run did" "pull-preconditions-fail 1" "$(cfgrun "$SC/rv-39061b9.yml")"
else skip "run 47873397314 regression on the 39061b9 workflow: commit not in this clone"; fi
echo
echo "PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" = 0 ]
