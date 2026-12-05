#!/usr/bin/env bash
# EXP-009 counter image variant: offline lint of the Containerfile, the proposed workflow and validate.sh (agent-generated).
# No container engine, no network, no registry, no cluster, no credential. The workflow's source-pin steps are executed
# with `git` replaced by a shell function. Optional tools: shellcheck (else SKIP), pyyaml via uv offline or python3 (else
# SKIP). validate.sh --self-test makes one read-only `git show`; VALIDATE_GIT=<wrapper> replaces `git`.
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
for a in PYTHON3_MINIMAL_VERSION PYTHON3_13_VERSION; do
  v=$(sed -n "s/^ARG $a=//p" "$CF")
  if [[ $v =~ ^([0-9]+:)?[0-9][A-Za-z0-9.+~]*-[A-Za-z0-9.+~]+$ ]]; then ok "$a is an exact Debian version ($v)"; else bad "$a is not an exact Debian version: [$v]"; fi
done
chk "python3-minimal is installed at the pinned ARG" 1 "$(grep -c -F '"python3-minimal=${PYTHON3_MINIMAL_VERSION}"' "$CF")"
chk "python3.13-minimal and libpython3.13-minimal are installed at the pinned ARG" 2 "$(grep -c -E '"(lib)?python3\.13-minimal=\$\{PYTHON3_13_VERSION\}"' "$CF")"
lno() { grep -n -F -e "$1" "$CF" | head -n 1 | cut -d: -f1; }
lp=$(lno 'apt-cache policy python3-minimal'); li=$(lno 'apt-get install -y --no-install-recommends'); lr=$(lno 'rm -rf /var/lib/apt/lists/*'); lm=$(lno '>/usr/share/exp009-counter-manifest.txt')
if [ -n "$lp" ] && [ -n "$li" ] && [ -n "$lr" ] && [ -n "$lm" ] && [ "$lp" -lt "$li" ] && [ "$li" -lt "$lr" ] && [ "$lr" -lt "$lm" ]; then
  ok "apt-cache policy, then install, then apt lists cleared, then manifest written (lines $lp $li $lr $lm)"
else bad "apt-cache policy / install / lists cleared / manifest order (lines ${lp:-?} ${li:-?} ${lr:-?} ${lm:-?})"; fi
chk "the RUN fails the build when a base package changes" 1 "$(grep -c -F 'base packages changed or removed' "$CF")"
chk "instruction sequence: ARG FROM ARG ARG ARG USER RUN LABEL USER" "ARG FROM ARG ARG ARG USER RUN LABEL USER" "$(ins | tr '\n' ' ' | sed 's/ $//')"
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
p0=$(pos 'Refuse a placeholder SOURCE_SHA'); pc=$(pos 'actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1'); pv=$(pos 'Verify the checkout is the pinned source commit')
pb=$(pos 'Build'); pva=$(pos 'Validate (validate.sh)'); pl=$(pos 'Log in to GHCR (GITHUB_TOKEN)'); pp=$(pos 'Push and report digest')
if [ -n "$p0$pc$pv$pb$pva$pl$pp" ] && [ "${p0:-99}" = 1 ] && [ "${pc:-0}" -gt "${p0:-99}" ] && [ "${pv:-0}" -gt "${pc:-99}" ] && [ "${pb:-0}" -gt "${pv:-99}" ] \
  && [ "${pva:-0}" -gt "${pb:-99}" ] && [ "${pl:-0}" -gt "${pva:-99}" ] && [ "${pp:-0}" -gt "${pl:-99}" ] && [ "$pp" = "$(grep -c . <<<"$STEPS")" ]; then
  ok "step order: placeholder refusal, checkout, source verify, ..., build, validate, then login, then push (last)"
else bad "step order (refuse=$p0 checkout=$pc verify=$pv build=$pb validate=$pva login=$pl push=$pp)"; fi
chk "no always(), continue-on-error or if: anywhere" 0 "$(grep -c -E 'always\(\)|continue-on-error|^ +if:' "$WF")"
chk "the only secret is GITHUB_TOKEN" "secrets.GITHUB_TOKEN" "$(grep -o -E 'secrets\.[A-Za-z_]+' "$WF" | sort -u | tr '\n' ' ' | sed 's/ $//')"
chk "docker login appears once, in the login step, after validation" 1 "$(grep -c 'docker login' "$WF")"
chk "validate step runs the self-test and validate.sh --engine docker --base \$BASE_IMAGE \$IMAGE:\$TAG" 2 "$(grep -c -E '^          bash "\$CONTEXT/validate.sh" (--self-test|--engine docker --base "\$BASE_IMAGE" "\$IMAGE:\$TAG")$' "$WF")"
chk "push target is ghcr.io/jlaska/herdrnetes-exec:exp009-counter-py1" "ghcr.io/jlaska/herdrnetes-exec exp009-counter-py1" "$(sed -n 's/^  IMAGE: //p' "$WF") $(sed -n 's/^  TAG: //p' "$WF")"
chk "workflow BASE_IMAGE equals the Containerfile pin" "$base" "$(sed -n 's/^  BASE_IMAGE: //p' "$WF")"
sha=$(sed -n 's/^  SOURCE_SHA: //p' "$WF")
if [[ $sha =~ ^[0-9a-f]{40}$ ]]; then skip "SOURCE_SHA is set ($sha): the placeholder check below uses a synthetic placeholder"; else ok "SOURCE_SHA is still a placeholder in this proposal ($sha)"; fi
# the step scripts themselves, executed with a git shim (no real git)
step_run() { awk -v n="      - name: $1" '$0 == n {f = 1; next} f && /^        run: \|$/ {r = 1; next} r && /^          / {print substr($0, 11); next} r && /^ {0,8}[^ ]/ {exit} f && /^      - / {exit}' "$WF"; }
s0=$(step_run 'Refuse a placeholder SOURCE_SHA'); s1=$(step_run 'Verify the checkout is the pinned source commit')
H=0123456789abcdef0123456789abcdef01234567
# sr <script> <SOURCE_SHA> <fake HEAD>: run a step script with `git` replaced by a shell function (no git binary is executed)
GITSHIM='git() { if [ "$*" = "rev-parse HEAD" ]; then echo "$FAKE_HEAD"; else echo "git shim: unexpected git $*" >&2; return 99; fi; }'
sr() { (cd "$SC" && env -i PATH=/usr/bin:/bin SOURCE_SHA="$2" FAKE_HEAD="$3" bash -c "$GITSHIM
$1" >/dev/null 2>&1); echo $?; }
[ -n "$s0" ] && [ -n "$s1" ] && ok "extracted the two source-pin step scripts" || bad "could not extract the source-pin step scripts"
chk "placeholder SOURCE_SHA fails the first step (fail closed)" 1 "$(sr "$s0" "$sha" "$H")"
chk "synthetic placeholder fails the first step" 1 "$(sr "$s0" REPLACE-WITH-REVIEWED-SQUASH-COMMIT-ON-MAIN "$H")"
chk "short or upper-case SHA fails the first step" "1 1" "$(sr "$s0" 0123456 "$H") $(sr "$s0" "${H^^}" "$H")"
chk "a 40-hex SOURCE_SHA passes the first step" 0 "$(sr "$s0" "$H" "$H")"
chk "verify step: placeholder fails" 1 "$(sr "$s1" "$sha" "$H")"
chk "verify step: HEAD != SOURCE_SHA fails" 1 "$(sr "$s1" "$H" ffffffffffffffffffffffffffffffffffffffff)"
chk "verify step: HEAD == SOURCE_SHA passes" 0 "$(sr "$s1" "$H" "$H")"

echo "-- validate.sh"
bash -n "$V" && ok "bash -n validate.sh" || bad "bash -n validate.sh"
bash -n "$T/run.sh" && ok "bash -n tests/run.sh" || bad "bash -n tests/run.sh"
if command -v shellcheck >/dev/null 2>&1; then
  o=$(shellcheck "$V" "$T/run.sh" 2>&1); [ -z "$o" ] && ok "shellcheck clean ($(shellcheck --version | sed -n 's/^version: //p'))" || bad "shellcheck: $(head -n 8 <<<"$o")"
else skip "shellcheck not on PATH"; fi
code=$(grep -v -E '^[[:space:]]*#' "$V")
chk "HARDEN has --network=none and --pull=never" 1 "$(grep -c -E '^HARDEN=\(--network=none --pull=never ' <<<"$code")"
chk "every container run uses HARDEN" "$(grep -c -E '"\$ENGINE" run ' <<<"$code")" "$(grep -E '"\$ENGINE" run ' <<<"$code" | grep -c -F '"${HARDEN[@]}"')"
chk "no engine pull, login, push, build or load" 0 "$(grep -c -E '"\$ENGINE" +(pull|login|push|build|load|import|tag)\b|(docker|podman) +(pull|login|push)\b' <<<"$code")"
chk "repo copies compared: exp-006 counter.sh and entrypoint.sh" 2 "$(grep -c -E 'sha256sum "\$EXP006/(counter|entrypoint)\.sh"' <<<"$code" | awk '{print $1 * 2}')"
o=$(env -i PATH="$PATH" HOME="${HOME:-/nonexistent}" VALIDATE_GIT="${VALIDATE_GIT:-git}" bash "$V" --self-test 2>&1); r=$?
chk "validate.sh --self-test passes" 0 "$r"
[ "$r" = 0 ] || tail -n 25 <<<"$o"
chk "validate.sh refuses to run without an image" 2 "$(bash "$V" >/dev/null 2>&1; echo $?)"

echo "-- historical pins unchanged"
chk "D1 counter pin (sandbox-counter.env)" 1 "$(grep -c -x 'COUNTER_IMG=ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16' "$R/experiments/exp-008/stage-d/k8s/sandbox-counter.env")"
chk "exp006 stage-3 agent image base (exec-image-agent EXEC_BASE)" 1 "$(grep -c -x 'ARG EXEC_BASE=ghcr.io/jlaska/herdrnetes-exec@sha256:9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16' "$R/experiments/exp-006/exec-image-agent/Containerfile")"
chk "exp006 stage-2 counter image installs no python (unchanged source)" 0 "$(grep -v '^#' "$R/experiments/exp-006/exec-image/Containerfile" | grep -c -i python)"
chk "no file in this directory names a new herdrnetes-exec digest" 0 "$(grep -r -h -o -E 'herdrnetes-exec@sha256:[0-9a-f]{64}' "$D" | grep -c -v 9c8fc9d00aada8c910e93325bd1c465a6eea9af28a6de77eba4fa066e91d7a16)"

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
echo
echo "PASS $PASS / FAIL $FAIL / SKIP $SKIP"
[ "$FAIL" = 0 ]
