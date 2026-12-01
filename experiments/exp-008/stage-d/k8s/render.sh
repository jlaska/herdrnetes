#!/usr/bin/env bash
# Render the Stage D scratch manifests from the *.tmpl files. Offline; touches no cluster.
#   render.sh <outdir>      (parameters from the environment)
# Required: RUN (MMDD-HHMM), HERDR_IMAGE (name@sha256:<64 hex>), GATEWAY_SVC_DNS (in-cluster Service DNS name),
#           GATEWAY_NS, GATEWAY_POD_LABEL_KEY, GATEWAY_POD_LABEL_VALUE, CRED_SECRET (a Secret NAME)
# P3 pod (D-T7a, P3_SOURCE=pod): P3_IMAGE (default HERDR_IMAGE; name@sha256 only), P3_WORD (default p3tok); the sandbox is exp008d-<RUN>.
# LIVE_HERDR_NS (namespace of the live Herdr, for the preferred anti-affinity) and STORAGE_CLASS (persistent home PVC): defaults herdrnetes-exp / longhorn
#           in dry-run/test (RENDER_ALLOW_PLACEHOLDER=1); they MUST be set explicitly otherwise (live).
# Optional: HOME_PVC_SIZE (default 1Gi), GATEWAY_PORT (default 8080); networkpolicy-idp.yaml (TCP 443 only) from EITHER
#           IDP_CIDR (legacy: one IPv4 /24../32) OR IDP_CIDRS (an exact set: comma-separated IPv4 /32s, 1..8, no duplicates,
#           no spaces); both set is refused. The harness (staged1.sh idp) checks public ranges and the pod-side DNS match first.
# Gateway bootstrap (d1-preflight.md 3.1): POD_GATEWAY_NAME (required: the gateway name the pods use; it names the
#           ConfigMap item paths gateways/<name>/...). With GW_CFG_SRC (the owner's local input directory, never in this
#           repository) also: OIDC_EXPECT_ISSUER, OIDC_EXPECT_CLIENT_ID, OIDC_EXPECT_AUDIENCE, PROBE_HOST; then
#           k8s/gateway-config.py validates the inputs and writes gateway-config.yaml (the run-scoped ConfigMap) plus
#           gateway-config.txt (hashes and booleans only), and netcheck-pod.yaml (the bounded network preflight) is rendered.
#           GW_REQUIRE_SERVER_CERT=1 (live) requires the public server.crt check.
# RENDER_ALLOW_PLACEHOLDER=1 permits an all-zero digest (dry-run and tests only).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
out=${1:?usage: render.sh <outdir>}
rm -f -- "$out/networkpolicy-idp.yaml"   # before ANY validation: a refused input never leaves an earlier IdP policy behind
req() { [ -n "${!1:-}" ] || { echo "render: $1 is required" >&2; exit 2; }; }
for v in RUN HERDR_IMAGE GATEWAY_SVC_DNS GATEWAY_NS GATEWAY_POD_LABEL_KEY GATEWAY_POD_LABEL_VALUE CRED_SECRET POD_GATEWAY_NAME; do req "$v"; done
[[ $POD_GATEWAY_NAME =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,62}$ ]] || { echo "render: bad POD_GATEWAY_NAME" >&2; exit 2; }
if [ "${RENDER_ALLOW_PLACEHOLDER:-0}" = 1 ]; then LIVE_HERDR_NS=${LIVE_HERDR_NS:-herdrnetes-exp}; STORAGE_CLASS=${STORAGE_CLASS:-longhorn}; fi
req LIVE_HERDR_NS; req STORAGE_CLASS
[[ $LIVE_HERDR_NS =~ ^[a-z0-9-]{1,63}$ && $STORAGE_CLASS =~ ^[a-z0-9.-]{1,63}$ ]] || { echo "render: bad LIVE_HERDR_NS or STORAGE_CLASS" >&2; exit 2; }
HOME_PVC_SIZE=${HOME_PVC_SIZE:-1Gi}; GATEWAY_PORT=${GATEWAY_PORT:-8080}
[[ $RUN =~ ^[0-9]{4}-[0-9]{4}$ ]] || { echo "render: bad RUN" >&2; exit 2; }
[[ $HERDR_IMAGE =~ ^[a-z0-9./_-]+@sha256:[0-9a-f]{64}$ ]] || { echo "render: HERDR_IMAGE must be name@sha256:<64 hex> (no tags)" >&2; exit 2; }
if [[ $HERDR_IMAGE =~ @sha256:0{64}$ ]] && [ "${RENDER_ALLOW_PLACEHOLDER:-0}" != 1 ]; then echo "render: placeholder digest refused" >&2; exit 2; fi
[[ $GATEWAY_SVC_DNS =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]] || { echo "render: bad GATEWAY_SVC_DNS" >&2; exit 2; }
case $GATEWAY_SVC_DNS in localhost* | 127.* | *.localhost | ::1 | 0.0.0.0) echo "render: loopback gateway endpoint refused" >&2; exit 2 ;; esac
[[ $GATEWAY_SVC_DNS == *.*.svc* ]] || { echo "render: GATEWAY_SVC_DNS must be <service>.<namespace>.svc[...]" >&2; exit 2; }
[[ $GATEWAY_PORT == 8080 ]] || { echo "render: gateway port must be 8080 (policy allows only 8080)" >&2; exit 2; }
[[ $GATEWAY_NS =~ ^[a-z0-9-]{1,63}$ && $CRED_SECRET =~ ^[a-z0-9.-]{1,63}$ && $HOME_PVC_SIZE =~ ^[0-9]+(Mi|Gi)$ ]] || { echo "render: bad parameter" >&2; exit 2; }
[[ $GATEWAY_POD_LABEL_KEY =~ ^[A-Za-z0-9./_-]{1,63}$ && $GATEWAY_POD_LABEL_VALUE =~ ^[A-Za-z0-9._-]{1,63}$ ]] || { echo "render: bad label" >&2; exit 2; }
[ -z "${IDP_CIDR:-}" ] || { [[ $IDP_CIDR =~ ^[0-9.]+/[0-9]{1,2}$ ]] && [ "${IDP_CIDR#*/}" -ge 24 ] && [ "${IDP_CIDR#*/}" -le 32 ]; } || { echo "render: bad IDP_CIDR (IPv4, /24../32 only)" >&2; exit 2; }
# IdP peers: built ONLY from values that matched a digits/dots/slash regex, so nothing user-supplied reaches the YAML unchecked.
IDP_PEERS=
if [ -n "${IDP_CIDR:-}" ] && [ -n "${IDP_CIDRS:-}" ]; then echo "render: IDP_CIDR and IDP_CIDRS are mutually exclusive" >&2; exit 2; fi
if [ -n "${IDP_CIDR:-}" ]; then IDP_PEERS="        - ipBlock:
            cidr: $IDP_CIDR"
elif [ -n "${IDP_CIDRS:-}" ]; then
  [[ $IDP_CIDRS =~ ^[0-9./,]{1,256}$ && $IDP_CIDRS != ,* && $IDP_CIDRS != *, && $IDP_CIDRS != *,,* ]] || { echo "render: bad IDP_CIDRS (comma-separated IPv4 /32s only)" >&2; exit 2; }
  IFS=, read -r -a _idps <<<"$IDP_CIDRS"
  [ "${#_idps[@]}" -ge 1 ] && [ "${#_idps[@]}" -le 8 ] || { echo "render: IDP_CIDRS must hold 1..8 entries" >&2; exit 2; }
  _o=255; _seen=,
  for _c in "${_idps[@]}"; do
    [[ $_c =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})/32$ ]] && (( 10#${BASH_REMATCH[1]} <= _o && 10#${BASH_REMATCH[2]} <= _o && 10#${BASH_REMATCH[3]} <= _o && 10#${BASH_REMATCH[4]} <= _o )) \
      || { echo "render: bad IDP_CIDRS entry (IPv4 /32 only)" >&2; exit 2; }
    [[ $_seen != *",$_c,"* ]] || { echo "render: duplicate IDP_CIDRS entry" >&2; exit 2; }
    _seen="$_seen$_c,"
    IDP_PEERS="$IDP_PEERS${IDP_PEERS:+
}        - ipBlock:
            cidr: $_c"
  done
fi
P3_IMAGE=${P3_IMAGE:-$HERDR_IMAGE}; P3_WORD=${P3_WORD:-p3tok}; SBX=exp008d-$RUN
[[ $P3_IMAGE =~ ^[a-z0-9./_-]+@sha256:[0-9a-f]{64}$ && $P3_WORD =~ ^[a-z0-9]{3,32}$ ]] || { echo "render: bad P3 parameter" >&2; exit 2; }
export P3_IMAGE P3_WORD SBX LIVE_HERDR_NS STORAGE_CLASS POD_GATEWAY_NAME GATEWAY_SVC_DNS
export RUN HERDR_IMAGE GATEWAY_NS GATEWAY_POD_LABEL_KEY GATEWAY_POD_LABEL_VALUE CRED_SECRET HOME_PVC_SIZE IDP_CIDR IDP_PEERS
export GATEWAY_ENDPOINT="https://${GATEWAY_SVC_DNS}:${GATEWAY_PORT}"
mkdir -p "$out"
vars='${POD_GATEWAY_NAME} ${GATEWAY_SVC_DNS} ${IDP_HOST} ${PROBE_HOST} ${LIVE_HERDR_NS} ${STORAGE_CLASS} ${P3_IMAGE} ${P3_WORD} ${SBX} ${RUN} ${HERDR_IMAGE} ${GATEWAY_NS} ${GATEWAY_POD_LABEL_KEY} ${GATEWAY_POD_LABEL_VALUE} ${CRED_SECRET} ${HOME_PVC_SIZE} ${IDP_CIDR} ${IDP_PEERS} ${GATEWAY_ENDPOINT}'
for t in namespace herdr-statefulset networkpolicy p3-pod; do envsubst "$vars" <"$HERE/$t.yaml.tmpl" >"$out/$t.yaml"; done
rm -f "$out/networkpolicy-idp.yaml" "$out/gateway-config.yaml" "$out/gateway-config.txt" "$out/gateway-config.txt.idp-host" "$out/netcheck-pod.yaml"
if [ -n "${GW_CFG_SRC:-}" ]; then
  for v in OIDC_EXPECT_ISSUER OIDC_EXPECT_CLIENT_ID OIDC_EXPECT_AUDIENCE PROBE_HOST; do req "$v"; done
  [[ $PROBE_HOST =~ ^[A-Za-z0-9.-]{1,100}$ && ! $PROBE_HOST =~ ^[0-9.]+$ ]] || { echo "render: bad PROBE_HOST (a DNS name)" >&2; exit 2; }
  srv=(); [ "${GW_REQUIRE_SERVER_CERT:-0}" = 1 ] && srv=(--require-server-cert)
  uv run --no-project --offline python -I "$HERE/gateway-config.py" --src "$GW_CFG_SRC" --gateway "$POD_GATEWAY_NAME" --endpoint "$GATEWAY_ENDPOINT" \
    --issuer "$OIDC_EXPECT_ISSUER" --client-id "$OIDC_EXPECT_CLIENT_ID" --audience "$OIDC_EXPECT_AUDIENCE" --ns "herdrnetes-exp008d-$RUN" --run "$RUN" \
    --out "$out/gateway-config.yaml" --record "$out/gateway-config.txt" "${srv[@]}" >/dev/null || { rm -f "$out/gateway-config.yaml"; echo "render: gateway inputs refused" >&2; exit 2; }
  IDP_HOST=$(cat "$out/gateway-config.txt.idp-host"); export IDP_HOST PROBE_HOST
  [[ $IDP_HOST =~ ^[A-Za-z0-9.-]{1,253}$ ]] || { echo "render: bad IdP host derived from the issuer" >&2; exit 2; }
  envsubst "$vars" <"$HERE/netcheck-pod.yaml.tmpl" >"$out/netcheck-pod.yaml"
fi
[ -z "$IDP_PEERS" ] || envsubst "$vars" <"$HERE/networkpolicy-idp.yaml.tmpl" >"$out/networkpolicy-idp.yaml"
grep -l '\${' "$out"/*.yaml 2>/dev/null && { echo "render: unsubstituted variable" >&2; exit 2; }
echo "rendered: $(ls "$out" | tr '\n' ' ')"
