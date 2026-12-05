#!/bin/sh
# Agent Git wrapper (AGENTS.md "Agent Git policy"; issue #29, FIND-055). Every agent Git command goes through this script.
#
# It enforces, per command and without changing any global Git configuration:
#   - SSH_AUTH_SOCK (and GIT_SSH_COMMAND/GIT_SSH) unset, and the SSH transport disabled (protocol.ssh.allow=never), so no
#     Git operation can reach the owner's SSH/GPG agent or hardware key, even when a remote is configured as SSH;
#   - no signing (commit.gpgsign=false, tag.gpgsign=false);
#   - HTTPS credentials from gh only (credential.helper reset, then `gh auth git-credential`);
#   - the GitHub noreply identity (refuses a non-noreply AGENT_GIT_EMAIL);
#   - for network subcommands (fetch, pull, push, ls-remote, clone, remote update): the target must be an explicit
#     https://github.com/ URL. A named remote (e.g. `origin`) is refused even when it is HTTPS, so a remote that is SSH in
#     one checkout and HTTPS in another can never be used by mistake.
#
# Usage:  scripts/agent-git.sh --self-test        mechanical verification; run at the start of every agent session
#         scripts/agent-git.sh <git arguments>     e.g. scripts/agent-git.sh push https://github.com/OWNER/REPO.git HEAD:refs/heads/agent/x
# AGENT_GIT_PRINT=1 prints the final command instead of running it (tests).
set -eu
unset SSH_AUTH_SOCK GIT_SSH_COMMAND GIT_SSH SSH_AGENT_PID
NAME=${AGENT_GIT_NAME:-James Laska}
EMAIL=${AGENT_GIT_EMAIL:-1051173+jlaska@users.noreply.github.com}
die() { echo "agent-git: REFUSED: $*" >&2; exit 3; }
case $EMAIL in *@users.noreply.github.com) ;; *) die "identity $EMAIL is not a GitHub noreply address" ;; esac

run() {
  if [ "${AGENT_GIT_PRINT:-0}" = 1 ]; then printf '%s\n' "git $*"; return 0; fi
  exec git -c protocol.ssh.allow=never -c protocol.ext.allow=never -c core.sshCommand=false \
    -c commit.gpgsign=false -c tag.gpgsign=false -c push.gpgSign=false \
    -c credential.helper= -c 'credential.helper=!gh auth git-credential' \
    -c user.name="$NAME" -c user.email="$EMAIL" "$@"
}

if [ "${1:-}" = --self-test ]; then
  fail=0
  chk() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
  chk "SSH_AUTH_SOCK is unset for Git" unset "$(env | grep -q '^SSH_AUTH_SOCK=' && echo set || echo unset)"
  # protocol.ssh.allow=never refuses before any ssh process starts: no network, no agent contact
  out=$(git -c protocol.ssh.allow=never -c core.sshCommand=false ls-remote git@github.com:example/none.git 2>&1 || true)
  chk "SSH transport refused before contacting any agent" yes "$(printf '%s' "$out" | grep -q "transport 'ssh' not allowed" && echo yes || echo no)"
  chk "named remote refused for a network command" 3 "$(AGENT_GIT_PRINT=1 "$0" fetch origin >/dev/null 2>&1 && echo 0 || echo $?)"
  chk "SSH URL refused for push" 3 "$(AGENT_GIT_PRINT=1 "$0" push git@github.com:example/none.git x >/dev/null 2>&1 && echo 0 || echo $?)"
  chk "explicit HTTPS GitHub URL accepted" 0 "$(AGENT_GIT_PRINT=1 "$0" push https://github.com/example/none.git HEAD:refs/heads/agent/x >/dev/null 2>&1 && echo 0 || echo $?)"
  chk "non-noreply identity refused" 3 "$(AGENT_GIT_EMAIL=someone@example.com AGENT_GIT_PRINT=1 "$0" status >/dev/null 2>&1 && echo 0 || echo $?)"
  chk "commit signing disabled through the wrapper" false "$("$0" config --get commit.gpgsign 2>/dev/null)"
  chk "noreply identity through the wrapper" yes "$("$0" config --get user.email 2>/dev/null | grep -q '@users.noreply.github.com$' && echo yes || echo no)"
  chk "SSH_AUTH_SOCK absent inside a command run by the wrapper" 0 "$(SSH_AUTH_SOCK=/nonexistent "$0" -c alias.e='!env' e 2>/dev/null | grep -c '^SSH_AUTH_SOCK=')"
  if [ "$fail" != 0 ]; then echo "agent-git: self-test FAIL" >&2; exit 1; fi
  echo "agent-git: self-test PASS"
  exit 0
fi

# network subcommands: the first non-option argument after the subcommand must be an explicit https://github.com/ URL
sub=${1:-}
case $sub in
fetch | pull | push | ls-remote | clone)
  target=
  shift_args=$*
  for a in $shift_args; do
    case $a in "$sub" | -*) continue ;; *) target=$a; break ;; esac
  done
  [ -n "$target" ] || die "$sub needs an explicit https://github.com/ URL (named remotes and defaults are refused)"
  case $target in https://github.com/*) ;; *) die "$sub target '$target' is not an explicit https://github.com/ URL" ;; esac
  ;;
remote) case ${2:-} in update | prune | show) die "git remote ${2:-} uses named remotes; use an explicit https://github.com/ URL" ;; esac ;;
submodule) die "submodule operations may use configured (SSH) URLs" ;;
esac
run "$@"
