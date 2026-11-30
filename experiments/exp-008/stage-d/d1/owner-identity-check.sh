#!/usr/bin/env bash
# EXP-008 Stage D: OWNER-ONLY identity and isolation check for the dedicated run principal (SECURITY-PREREQS O-6, O-7, O-11).
# Agent-generated. Agents must NOT run this: it uses the principal's client secret and contacts the IdP and the gateway.
#
# Run it yourself, in your own interactive terminal, after creating the IdP client (O-5):
#     experiments/exp-008/stage-d/d1/owner-identity-check.sh
#
# What it does, in three phases, inside ONE private temporary root (mode 0700) reused by every openshell call:
#   SETUP      `openshell gateway add` writes the registration and obtains a client-credentials token. This contacts the
#              IdP only, not the gateway. The secret is read without echo from the terminal into a shell variable.
#              It is exported only to that one process's environment (never argv, a file or shell history), then unset.
#   READ-ONLY  `whoami` and read-only probes against the gateway, using the cached token, with NO secret in the
#              environment. No create, add, delete, exec, connect or member change is ever issued.
#   CLEANUP    on any exit (including Ctrl-C), the temporary root, which holds the token cache and the metadata, is
#              deleted. The IdP token is not revoked; it expires after its lifetime (printed).
#
# The postable output replaces the subject (also in server hints) with <sa-subject>, URLs/UUIDs with placeholders and
# the names you typed with <scratch>, <other>, <S>, <X>; audience, issuer and client id appear only as match booleans.
# Redaction is string-based for the values above: read it before posting. Failures never print IdP or gateway error text
# (which can echo credentials): only a fixed category from an allowlist, the rc and the phase. Raw stderr stays in the
# 0700 temporary root and is deleted at exit. The binary/issuer confirmation goes to the terminal only.
# The tty requirement is a convenience, not a control against a same-UID agent: run it with no agent active.
#
# Non-secret parameters are prompted for (and echoed) unless already set in the environment:
#   OC_ENDPOINT OC_ISSUER OC_CLIENT_ID OC_AUDIENCE OC_SCOPES OC_SCRATCH_WS OC_SCRATCH_SANDBOX OC_OTHER_WS OC_OTHER_SANDBOX
#   OC_ROLES_CLAIM (dotted claim path, default groups = the recorded gateway roles_claim), OC_WORKSPACE_PROBES (yes|no, see O-7)
#   OC_NEGCTL_VERIFIED (yes only after you, as admin, verified OC_OTHER_SANDBOX exists in OC_OTHER_WS; otherwise R4 is INCONCLUSIVE)
#   OC_USER_ROLE / OC_ADMIN_ROLE (not prompted; defaults "OpenShell Users" / "OpenShell Admins" = the recorded gateway roles)
#   OC_SHOW_SUBJECT=1 also prints the real subject to the terminal (marked LOCAL ONLY) for the D-T8 audit filter
#   OPENSHELL_BIN (default: openshell on PATH)
set -uo pipefail
set +x; unset BASH_ENV ENV   # never trace (the export line would print the secret); no startup files in children
umask 077
# Script-private names; clear and un-export any inherited copies (an exported HNOC_SECRET would reach every child).
unset HNOC_SECRET HNOC_H HNOC_X HNOC_ROOT HNOC_SUBJECT 2>/dev/null

# ---- guards
if [ "${OC_TEST:-0}" = 1 ]; then
  # offline tests only: stub binary, no terminal. Refused unless the test sentinel environment is present.
  [ "${KUBECONFIG:-}" = /dev/null ] && [ -n "${OPENSHELL_BIN:-}" ] || { echo "OC_TEST is for the offline tests only" >&2; exit 2; }
  TTY=/dev/stdin TTY_OUT=${OC_TTY_OUT:-/dev/null}   # the terminal-only lines go to a test file, not the postable output
else
  [ -t 0 ] && [ -t 2 ] && [ -r /dev/tty ] || { echo "refusing: run this yourself in an interactive terminal (owner-only)" >&2; exit 2; }
  TTY=/dev/tty TTY_OUT=/dev/tty
fi
OS_BIN=${OPENSHELL_BIN:-$(command -v openshell || true)}
[ -n "$OS_BIN" ] && [ -x "$OS_BIN" ] || { echo "openshell not found (set OPENSHELL_BIN)" >&2; exit 2; }
GW=d4check

HNOC_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/hn-owner-check.XXXXXX") || exit 2
HNOC_H=$HNOC_ROOT/home HNOC_X=$HNOC_ROOT/xdg
HNOC_SECRET=
cleanup() {
  HNOC_SECRET=; unset HNOC_SECRET
  rm -rf -- "$HNOC_ROOT"
  if [ -e "$HNOC_ROOT" ]; then echo "CLEANUP: FAILED to remove the temporary root; delete it yourself" >&2; else echo "cleanup: temporary HOME/XDG (registration + token cache) removed"; fi
}
trap cleanup EXIT
trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP; trap 'exit 131' QUIT
mkdir -m 700 "$HNOC_H" "$HNOC_X" || exit 2

# os <with-secret 0|1> args...: run openshell with an environment reduced to PATH plus the isolated HOME/XDG.
# Exported variables are unset in a subshell (no `env -i VAR=value` argv, so the secret never appears in ps).
os() {
  local ws=$1; shift
  (
    while read -r v; do [ "$v" = PATH ] || unset "$v" 2>/dev/null; done < <(compgen -e)
    export HOME="$HNOC_H" XDG_CONFIG_HOME="$HNOC_X" OPENSHELL_NO_BROWSER=1 NO_GRAPHICS=1 LANG=C.UTF-8
    if [ "$ws" = 1 ]; then export OPENSHELL_OIDC_CLIENT_SECRET="$HNOC_SECRET"; fi
    exec "$OS_BIN" "$@"
  ) </dev/null
}
ask() { # ask <VAR> <prompt> [default]: non-secret parameter, echoed
  local v=$1 p=$2 d=${3:-} a
  if [ -n "${!v+x}" ]; then return 0; fi   # set (even empty) in the environment: no prompt
  printf '%s%s: ' "$p" "${d:+ [$d]}" >&2; IFS= read -r a <"$TTY" || a=
  printf -v "$v" '%s' "${a:-$d}"
}

echo "== EXP-008 D owner identity check (owner-only; read-only against the gateway)"
ver=$("$OS_BIN" --version 2>/dev/null </dev/null | head -n 1)
ver=$(printf '%s' "$ver" | tr -cd '0-9A-Za-z. -' | cut -c1-40)
case $ver in "openshell 0.1.9") echo "openshell: 0.1.9" ;; *) echo "refusing: openshell '${ver:-<unknown>}' is not the pinned 0.1.9" >&2; exit 2 ;; esac
sum=$(sha256sum -- "$OS_BIN" 2>/dev/null | cut -d' ' -f1)
[ "$sum" = 2db8e54f63feebe9f994efaf6004bbd45c55bc70ea455eda42fe82a0ea7c7e69 ] && echo "openshell binary: pinned linux-musl build" || echo "openshell binary: not the pinned linux-musl build (fine on another platform; version checked above)"

ask OC_ENDPOINT "Gateway endpoint (https://...)"
ask OC_ISSUER "OIDC issuer URL"
ask OC_CLIENT_ID "Principal's IdP client id"
ask OC_AUDIENCE "Gateway audience"
ask OC_SCOPES "Scopes to request (Authentik emits the groups claim only for scope groups; unknown scopes are dropped)" "openid groups sandbox:read sandbox:write config:read"
ask OC_SCRATCH_WS "Scratch workspace name"
ask OC_SCRATCH_SANDBOX "An existing sandbox in the scratch workspace (empty: skip the get probe)"
ask OC_OTHER_WS "A workspace the principal must NOT reach" default
ask OC_OTHER_SANDBOX "An existing sandbox name in that workspace (empty: use a random name)"
ask OC_ROLES_CLAIM "Roles claim path (gateway roles_claim; recorded B1 value: groups)" groups
ask OC_NEGCTL_VERIFIED "Did you, as admin, verify just before this run that that sandbox exists in that workspace? yes/no (R4 stays INCONCLUSIVE otherwise)" no
ask OC_WORKSPACE_PROBES "Run the optional workspace:read probes? yes only if scopes_claim is unset or workspace:read is granted" no
for v in OC_ENDPOINT OC_ISSUER OC_CLIENT_ID OC_AUDIENCE OC_SCRATCH_WS OC_OTHER_WS; do [ -n "${!v}" ] || { echo "missing $v" >&2; exit 2; }; done
RANDOM_X=0; [ -n "$OC_OTHER_SANDBOX" ] || { OC_OTHER_SANDBOX=hn-absent-$RANDOM$RANDOM; RANDOM_X=1; }
[ "$OC_SCRATCH_WS" != "$OC_OTHER_WS" ] || { echo "scratch and other workspace must differ" >&2; exit 2; }
case $OC_ISSUER in https://?*) ;; *) echo "refusing: the issuer must be https:// (the secret is sent to its token endpoint)" >&2; exit 2 ;; esac
case $OC_ENDPOINT in https://?*) ;; *) echo "refusing: the gateway endpoint must be https://" >&2; exit 2 ;; esac
hostof() { local h=${1#https://}; printf '%s' "${h%%/*}"; }
OS_ABS=$(readlink -f -- "$OS_BIN")
{ # shown on the terminal only (never in the postable output): exactly what will receive the secret
  echo "About to send the principal's secret, via this binary, to this issuer's token endpoint:"
  echo "  openshell: $OS_ABS  sha256=$sum"
  echo "  issuer host: $(hostof "$OC_ISSUER")   gateway host: $(hostof "$OC_ENDPOINT")   client id: $OC_CLIENT_ID"
  [ "$sum" = 2db8e54f63feebe9f994efaf6004bbd45c55bc70ea455eda42fe82a0ea7c7e69 ] || echo "  WARNING: openshell is NOT the pinned linux-musl build; continue only if you installed this binary yourself"
} >"$TTY_OUT"
printf 'Type yes to continue: ' >>"$TTY_OUT"; IFS= read -r ok <"$TTY" || ok=; [ "$ok" = yes ] || { echo "not confirmed; nothing done" >&2; exit 2; }

redact() { # replace every owner-typed value in stdin with a placeholder
  local s; s=$(cat)
  local pair
  for pair in "$OC_ENDPOINT|<endpoint>" "$OC_ISSUER|<issuer>" "$OC_AUDIENCE|<audience>" "$OC_CLIENT_ID|<client-id>" \
    "${OC_SCRATCH_SANDBOX:-hn-unset-sbx}|<S>" "$OC_OTHER_SANDBOX|<X>" "$OC_SCRATCH_WS|<scratch>" "$OC_OTHER_WS|<other>"; do
    s=${s//"${pair%|*}"/"${pair##*|}"}
  done
  [ -z "${HNOC_SUBJECT:-}" ] || s=${s//"$HNOC_SUBJECT"/<sa-subject>}
  printf '%s\n' "$s" | sed -E "s/--subject +('[^']*'|[^ ]+)/--subject <sa-subject>/g" | sed -E 's/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/<uuid>/g; s#https?://[^ "]+#<url>#g; s/eyJ[A-Za-z0-9_.-]+/<jwt>/g'
}
# Error output policy (owner review of #56, item 1): the functions below return ONLY fixed words from these allowlists.
# Nothing derived from an error message is ever printed, except a scope name that exactly matches the known list.
KNOWN_SCOPES=" openid groups sandbox:read sandbox:write config:read config:write workspace:read workspace:write provider:read provider:write "
# Error formats (evidence, owner review of #56 R3/R4/W2 = OTHER, 2026-11-30): the pinned 0.1.9 CLI returns gateway errors via
# miette `into_diagnostic()` of a tonic 0.14.6 Status, whose Display is `code: '<Code description>', message: "<msg>"`
# (descriptions are prose, e.g. "The caller does not have permission to execute the specified operation"; the tokens
# `PermissionDenied`/`NotFound` never appear). miette's default graphical handler also wraps at 80 columns with `│`
# prefixes, even into a file; os() sets NO_GRAPHICS=1 (honoured by the pinned binary, observed) for one unwrapped
# `Error: ...` line. Server messages: openshell-server auth/workspace_authz.rs:170 (not a member), :190 (workspace role),
# auth/authz.rs:111,152 (role, scope), grpc/sandbox.rs:217-218 (GetSandbox masks PermissionDenied as NotFound).
# Only these exact line shapes are recognised; anything else is OTHER (=> INCONCLUSIVE), never an isolation result.
E_PD="Error: code: 'The caller does not have permission to execute the specified operation', message: \""
E_NF="Error: code: 'Some requested entity was not found', message: \"sandbox not found\""
E_UA="code: 'The request does not have valid authentication credentials'"
line_starts() { awk -v p="$2" 'index($0, p) == 1 { f = 1 } END { exit !f }' "$1"; }
classify() { # classify <stderr> [expected-workspace] -> MISSING_SCOPE(<known>|unlisted) MISSING_ROLE NOT_FOUND NOT_MEMBER
  #            NOT_MEMBER(unexpected-workspace) UNAUTHENTICATED OTHER_WRAPPED OTHER   (fixed words only)
  local f=$1 ws=${2:-} sc
  if grep -q -x -F -- "$E_NF" "$f"; then echo NOT_FOUND
  elif [ -n "$ws" ] && line_starts "$f" "${E_PD}not a member of workspace '$ws'; ask a platform admin to run: "; then echo NOT_MEMBER
  elif line_starts "$f" "${E_PD}not a member of workspace '"; then echo "NOT_MEMBER(unexpected-workspace)"
  elif line_starts "$f" "${E_PD}scope '"; then
    sc=$(grep -m 1 -F -- "${E_PD}scope '" "$f" | sed -n "s/^.*message: \"scope '\([^']*\)' required\"\$/\1/p")
    case $KNOWN_SCOPES in *" $sc "*) [ -n "$sc" ] && echo "MISSING_SCOPE($sc)" || echo "MISSING_SCOPE(unlisted)" ;; *) echo "MISSING_SCOPE(unlisted)" ;; esac
  elif line_starts "$f" "${E_PD}role '" || line_starts "$f" "${E_PD}workspace role '"; then echo MISSING_ROLE
  elif grep -q -F -- "$E_UA" "$f" || grep -q -F 'OIDC credentials are missing' "$f"; then echo UNAUTHENTICATED
  elif grep -q -F '│' "$f"; then echo OTHER_WRAPPED
  else echo OTHER; fi
}
setup_class() { # gateway add stderr -> AUTH_REJECTED SCOPE_REJECTED NETWORK TLS OTHER
  local f=$1
  if grep -q -i -E 'invalid_scope' "$f"; then echo SCOPE_REJECTED
  elif grep -q -i -E 'invalid_client|invalid_grant|unauthorized_client|access_denied|authentication failed|\b(401|403)\b' "$f"; then echo AUTH_REJECTED
  elif grep -q -i -E 'certificate|tls|ssl' "$f"; then echo TLS
  elif grep -q -i -E 'connect|resolve|dns|timed out|timeout|unreachable|refused' "$f"; then echo NETWORK
  else echo OTHER; fi
}
withheld() { echo "     (error text withheld by design; raw outputs stay only in the private temporary root, removed at exit)"; }
# Successful-response fields are shape-checked too (independent review): only short plain words are printed, anything else
# becomes "<withheld>". Used by the claims and whoami summaries (python, via SAFE_PY).
SAFE_PY='import re
def safe(v):
    if isinstance(v, list): return [safe(x) for x in v][:16]
    if v is None or isinstance(v, bool): return v
    if isinstance(v, str) and re.fullmatch(r"[A-Za-z0-9 _:.-]{1,64}", v) and not v.startswith("eyJ"): return v
    return "<withheld>"
'

# ---- SETUP (IdP only)
echo
echo "-- SETUP: register gateway '$GW' in the temporary root and obtain a token (contacts the IdP only)"
printf 'Principal client secret (not echoed): ' >&2; IFS= read -rs HNOC_SECRET <"$TTY" || HNOC_SECRET=; echo >&2
[ -n "$HNOC_SECRET" ] || { echo "empty secret; nothing done" >&2; exit 2; }
os 1 gateway add "$OC_ENDPOINT" --name "$GW" --oidc-issuer "$OC_ISSUER" --oidc-client-id "$OC_CLIENT_ID" \
  --oidc-audience "$OC_AUDIENCE" --oidc-scopes "$OC_SCOPES" >"$HNOC_ROOT/add.out" 2>"$HNOC_ROOT/add.err"; rc=$?
HNOC_SECRET=; unset HNOC_SECRET
T_GRANT=$(date +%s)
echo "gateway add rc=$rc"
if [ "$rc" != 0 ]; then echo "setup failed: phase=SETUP rc=$rc class=$(setup_class "$HNOC_ROOT/add.err")"; withheld; exit 1; fi
TOK=$HNOC_X/openshell/gateways/$GW/oidc_token.json
if [ -f "$TOK" ]; then echo "token cache: present, mode $(stat -c %a -- "$TOK"), dir mode $(stat -c %a -- "${TOK%/*}")"
else echo "token cache: ABSENT (gateway add exits 0 even when the grant fails): phase=SETUP rc=$rc class=$(setup_class "$HNOC_ROOT/add.err")"; withheld; exit 1; fi

echo "-- token claims (names, shapes and match results only; O-11)"
uv run --no-project --quiet python -I - "$TOK" "$OC_AUDIENCE" "$OC_CLIENT_ID" "$OC_ISSUER" "$OC_ROLES_CLAIM" "${OC_USER_ROLE:-OpenShell Users}" "${OC_ADMIN_ROLE:-OpenShell Admins}" "$SAFE_PY" 2>"$HNOC_ROOT/claims.err" <<'PY' || echo "claims: could not decode (uv/python unavailable or not a JWT)"
import base64, json, sys
tok, aud_want, cid, iss_want, roles_path, user_role, admin_role = sys.argv[1:8]
at = json.load(open(tok)).get("access_token", "")
p = at.split(".")[1]; c = json.loads(base64.urlsafe_b64decode(p + "=" * (-len(p) % 4)))
aud = c.get("aud"); auds = aud if isinstance(aud, list) else [aud]
r = c
for k in roles_path.split("."):
    r = r.get(k) if isinstance(r, dict) else None
exec(sys.argv[8])
print(json.dumps({
    "aud_contains_gateway_audience": aud_want in auds,
    "azp_equals_client_id": c.get("azp") == cid,
    "iss_equals_issuer": c.get("iss") == iss_want,
    "lifetime_s": (c["exp"] - c["iat"]) if "exp" in c and "iat" in c else None,
    "roles_at_claim_path": safe(r),
    "has_user_role": isinstance(r, list) and user_role in r,
    "has_admin_role": isinstance(r, list) and admin_role in r,
    "roles_exactly_user_role": r == [user_role],
    "scope": safe(c.get("scope")),
    "sub_present": bool(c.get("sub")),
    "sub_is_uuid": len(str(c.get("sub", ""))) == 36,
    "sub_shape": ("uuid" if len(str(c.get("sub", ""))) == 36 else "hex64" if len(str(c.get("sub", ""))) == 64 and all(ch in "0123456789abcdef" for ch in str(c.get("sub", ""))) else "other"),
    "refresh_token_in_cache": "refresh_token" in json.load(open(tok)),
}))
PY

# ---- READ-ONLY gateway calls (no secret in the environment from here on)
echo
echo "-- READ-ONLY: whoami (GetCurrentUser: bearer only, no role or scope required)"
os 0 -g "$GW" whoami --output json >"$HNOC_ROOT/who.json" 2>"$HNOC_ROOT/who.err"; rc=$?
echo "whoami rc=$rc"
if [ "$rc" = 0 ]; then
  HNOC_SUBJECT=$(uv run --no-project --quiet python -I -c 'import json,sys;print(json.load(open(sys.argv[1])).get("subject") or "")' "$HNOC_ROOT/who.json" 2>/dev/null)
  uv run --no-project --quiet python -I -c 'import json,sys;exec(sys.argv[2]);w=json.load(open(sys.argv[1]));print(json.dumps({"subject":"<sa-subject>" if w.get("subject") else "<empty>","identity_provider":safe(w.get("identity_provider")),"roles":safe(w.get("roles")),"scopes":safe(w.get("scopes")),"display_name_empty":not w.get("display_name")}))' "$HNOC_ROOT/who.json" "$SAFE_PY" 2>"$HNOC_ROOT/who.py.err" | redact || echo "whoami: output not decodable (class=OTHER)"
  if [ "${OC_SHOW_SUBJECT:-0}" = 1 ]; then # for your D-T8 audit filter (SECURITY-PREREQS section 5 step 1); goes to the terminal only
    printf 'LOCAL ONLY, DO NOT POST: subject=%s\n' "$HNOC_SUBJECT" >"$TTY_OUT"
  fi
else echo "whoami failed: phase=READ-ONLY rc=$rc class=$(classify "$HNOC_ROOT/who.err")"; withheld; fi

probe() { # probe <id> <expect ok|denied> <required-or-optional> args...
  local id=$1 want=$2 kind=$3 rc cls verdict; shift 3
  os 0 -g "$GW" "$@" >"$HNOC_ROOT/$id.out" 2>"$HNOC_ROOT/$id.err"; rc=$?
  if [ "$rc" = 0 ]; then cls=OK; else cls=$(classify "$HNOC_ROOT/$id.err" "$OC_OTHER_WS"); fi
  case $want:$cls in
  ok:OK) verdict="as expected" ;;
  denied-list:NOT_MEMBER) verdict="as expected (PermissionDenied: not a member; valid only if R1 passed and <other> exists per O-4)" ;;
  denied-get:NOT_FOUND) if [ "$RANDOM_X" = 1 ]; then verdict="INCONCLUSIVE: <X> is a random absent name; a member would also get NotFound"; elif [ "$OC_NEGCTL_VERIFIED" != yes ]; then verdict="INCONCLUSIVE: masked NotFound, but <X> was not independently verified to exist in <other>"; else verdict="as expected (masked NotFound; owner verified <X> exists in <other>; valid only if R2 passed)"; fi ;;
  denied-*:OK) verdict="UNEXPECTED SUCCESS: the principal reached a workspace it must not (B1/B3 fail; D1 stays BLOCKED)" ;;
  *:MISSING_SCOPE*) verdict="INCONCLUSIVE: the token lacks the scope this RPC needs; says nothing about workspace isolation" ;;
  ok:*) verdict="UNEXPECTED FAILURE (class shown; error text withheld)" ;;
  *) verdict="INCONCLUSIVE: not the exact denial this RPC gives a non-member" ;;
  esac
  printf '%-4s %-9s %-46s rc=%-3s %-28s %s\n' "$id" "$kind" "$(printf '%s ' "$@" | redact)" "$rc" "$cls" "$verdict"
  [ "$cls" = OK ] || [ "$cls" = NOT_FOUND ] || [ "$cls" = NOT_MEMBER ] || withheld
  return 0
}
echo
echo "-- READ-ONLY probes (O-7). Required probes use only sandbox:read and config:read."
probe R1 ok required sandbox list --workspace "$OC_SCRATCH_WS"
if [ -n "$OC_SCRATCH_SANDBOX" ]; then probe R2 ok required sandbox get "$OC_SCRATCH_SANDBOX" --workspace "$OC_SCRATCH_WS"; else echo "R2   required  sandbox get <S> --workspace <scratch>: NOT RUN (no scratch sandbox given; B5b stays open)"; fi
probe R3 denied-list required sandbox list --workspace "$OC_OTHER_WS"
probe R4 denied-get required sandbox get "$OC_OTHER_SANDBOX" --workspace "$OC_OTHER_WS"
if [ "$OC_WORKSPACE_PROBES" = yes ]; then
  probe W1 ok optional workspace list
  [ -s "$HNOC_ROOT/W1.out" ] && echo "     W1 listing: <scratch> present=$(grep -q -w -F -- "$OC_SCRATCH_WS" "$HNOC_ROOT/W1.out" && echo yes || echo no), <other> present=$(grep -q -w -F -- "$OC_OTHER_WS" "$HNOC_ROOT/W1.out" && echo yes || echo no), non-empty lines=$(grep -c . "$HNOC_ROOT/W1.out")"
  probe W2 denied-list optional workspace member list --workspace "$OC_OTHER_WS"
else
  echo "W1/W2 optional workspace:read probes: NOT RUN (they need scope workspace:read when scopes_claim is set)"
fi
echo
echo "elapsed since the token grant: $(( $(date +%s) - T_GRANT )) s (compare with lifetime_s; an expired token shows as UNAUTHENTICATED/INCONCLUSIVE)"
echo "Post everything above. Nothing was created, changed or deleted on the gateway."
