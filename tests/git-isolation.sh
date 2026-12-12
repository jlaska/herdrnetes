# Source this from any shell test harness (`. tests/git-isolation.sh`) BEFORE running git.
# Keeps tests away from the owner's git config, GPG agent, SSH agent and hooks (incident recorded on #29).
# Mirrors the root conftest.py; change both together.
for v in $(env | sed -n "s/^\(GIT_[A-Za-z0-9_]*\)=.*/\1/p"); do unset "$v"; done
unset GPG_TTY
GIT_CONFIG_GLOBAL=/dev/null; GIT_CONFIG_SYSTEM=/dev/null; GIT_CONFIG_NOSYSTEM=1
GIT_CONFIG_COUNT=6
GIT_CONFIG_KEY_0=commit.gpgsign;   GIT_CONFIG_VALUE_0=false
GIT_CONFIG_KEY_1=tag.gpgSign;      GIT_CONFIG_VALUE_1=false
GIT_CONFIG_KEY_2=gpg.program;      GIT_CONFIG_VALUE_2=/bin/false
GIT_CONFIG_KEY_3=user.name;        GIT_CONFIG_VALUE_3="hn test"
GIT_CONFIG_KEY_4=user.email;       GIT_CONFIG_VALUE_4=noreply@example.invalid
GIT_CONFIG_KEY_5=core.hooksPath;   GIT_CONFIG_VALUE_5=/dev/null
GIT_TERMINAL_PROMPT=0
GNUPGHOME=$(mktemp -d "${TMPDIR:-/tmp}/hn-gnupg.XXXXXX") && chmod 700 "$GNUPGHOME"
export GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_CONFIG_NOSYSTEM GIT_CONFIG_COUNT GIT_TERMINAL_PROMPT GNUPGHOME
export GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_1 GIT_CONFIG_VALUE_1 GIT_CONFIG_KEY_2 GIT_CONFIG_VALUE_2
export GIT_CONFIG_KEY_3 GIT_CONFIG_VALUE_3 GIT_CONFIG_KEY_4 GIT_CONFIG_VALUE_4 GIT_CONFIG_KEY_5 GIT_CONFIG_VALUE_5
unset SSH_AUTH_SOCK GPG_AGENT_INFO SSH_ASKPASS GIT_ASKPASS
