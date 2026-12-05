#!/usr/bin/env bash
# EXP-009 E1/E2: OWNER-RUN ONLY, in the owner's own terminal, and only under a separate E2 RUN authorization (owner step OC-3b). Agents never
# run this file (it handles the dedicated API key). Derived from ../../../exp-008/stage-d/d2/owner/owner-provider-d2.sh; the key handling is
# byte-for-byte unchanged (pinned by tests/e1/run.sh). Differences, and nothing else: this header; the S0 gate reads the E1 evidence tree
# $HX/run-e1/<RUN>/e/ (not the D2 tree) and additionally requires obs/baseline-check.txt to read `baseline=clean` (OD-9g a); the prompt names the
# dedicated EXP-009 E2 key; HERE reaches experiments/exp-008 for the unchanged Stage C profile (from exp-009/e1/owner it is ../../../exp-008).
# The provider name (exp008d-<RUN>-anthropic) and profile (claude-code-exp008c) are the ones the E1 harness expects (lib-e1.sh).
#
# Every call targets the OpenShell workspace exp008d explicitly (--workspace), through the D1 operator CLI registration exp008d and its isolated
#   owner-provider-e1.sh <RUN> list             names only: providers and profiles in workspace exp008d (run before and after)
#   owner-provider-e1.sh <RUN> profile-import   lint + import the Stage C profile into workspace exp008d
#   owner-provider-e1.sh <RUN> create           read the key with `read -rs`; create provider exp008d-<RUN>-anthropic (ONLY after S0 is clean)
#   owner-provider-e1.sh <RUN> delete           delete the provider, then the profile (after the harness cleanup; then revoke the key)
#
# Key handling (Stage C proposal 5.1 MUST-2, unchanged): the key is typed or pasted at a hidden prompt, held in one shell variable, exported
# only inside a subshell whose environment has been cleared, and read by the CLI from its own environment (`--credential ANTHROPIC_API_KEY`).
# It is never in any argv, file or history. While that one CLI process runs, the same UID can read its /proc/<pid>/environ (FIND-055).
set -euo pipefail
RUN=${1:-}; CMD=${2:-}
[[ $RUN =~ ^[0-9]{4}-[0-9]{4}$ ]] || { sed -n '2,16p' "$0"; exit 2; }
HX=$HOME/.cache/hxd
CLI_SHA=2db8e54f63feebe9f994efaf6004bbd45c55bc70ea455eda42fe82a0ea7c7e69
GW=exp008d WS=exp008d PROV=exp008d-$RUN-anthropic PROF=claude-code-exp008c
HERE=$(cd "$(dirname "$(realpath "$0")")/../../../exp-008" && pwd)   # experiments/exp-008
CLI=$(sed -n 's/^OPENSHELL_BIN=\(\/[A-Za-z0-9._/-]*\)$/\1/p' "$HX/site-d1.env" 2>/dev/null | head -n 1)
[ -n "$CLI" ] && [ -x "$CLI" ] || { echo "OPENSHELL_BIN (absolute path) not found in $HX/site-d1.env" >&2; exit 1; }
[ "$(sha256sum "$CLI" | cut -d' ' -f1)" = "$CLI_SHA" ] || { echo "CLI sha256 mismatch" >&2; exit 1; }
clean_cli() { # the isolated operator CLI with a cleared environment; ANTHROPIC_API_KEY survives only when KEEP_KEY=1
  ( for v in $(compgen -e); do [ "$v" = ANTHROPIC_API_KEY ] && [ "${KEEP_KEY:-}" = 1 ] && continue; unset "$v"; done
    export HOME="$HX/home" XDG_CONFIG_HOME="$HX/home/.config" PATH=/usr/bin:/bin TERM=xterm-256color
    exec "$CLI" -g "$GW" "$@" )
}
case $CMD in
list) echo "## providers ($WS)"; clean_cli provider list --workspace "$WS" --names; echo "## profiles ($WS)"; clean_cli profile list --workspace "$WS" ;;
profile-import)
  clean_cli provider profile lint --workspace "$WS" -f "$HERE/stage-c/task/profile-claude-code-exp008c.yaml"
  clean_cli provider profile import --workspace "$WS" -f "$HERE/stage-c/task/profile-claude-code-exp008c.yaml"
  ;;
create)
  V=$HX/run-e1/$RUN/e/obs/scan-S0.verdict; B=$HX/run-e1/$RUN/e/obs/baseline-check.txt
  [ "$(cat "$V" 2>/dev/null)" = clean ] || { echo "refusing: the S0 baseline scan of RUN $RUN is not clean ($V); run the harness 'scan0' step first" >&2; exit 1; }
  grep -q -x 'baseline=clean' "$B" 2>/dev/null || { echo "refusing: the OD-9g clean-baseline verification of RUN $RUN is not recorded as baseline=clean ($B); run the harness 'pre' step first" >&2; exit 1; }
  IFS= read -r -s -p "Paste the dedicated EXP-009 E2 API key (input hidden): " K; echo
  [[ $K =~ ^sk-ant-[A-Za-z0-9_-]{20,}$ ]] || { unset K; echo "does not look like an Anthropic API key; nothing done" >&2; exit 1; }
  ( export ANTHROPIC_API_KEY="$K"; unset K; KEEP_KEY=1
    clean_cli provider create --workspace "$WS" --name "$PROV" --type "$PROF" --credential ANTHROPIC_API_KEY ) || { unset K; exit 1; }
  unset K; echo "provider $PROV created in workspace $WS (value not shown)"
  ;;
delete)
  clean_cli provider delete --workspace "$WS" "$PROV" || echo "provider delete failed (record it)"
  clean_cli profile delete --workspace "$WS" "$PROF" || echo "profile delete failed (record it; a sandbox-attached provider blocks it)"
  ;;
*) sed -n '2,16p' "$0"; exit 2 ;;
esac
