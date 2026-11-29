#!/usr/bin/env bash
# Render the Stage D scratch manifests from the *.tmpl files. Offline; touches no cluster.
#   render.sh <outdir>      (parameters from the environment)
# Required: RUN (MMDD-HHMM), HERDR_IMAGE (name@sha256:<64 hex>), GATEWAY_SVC_DNS (in-cluster Service DNS name),
#           GATEWAY_NS, GATEWAY_POD_LABEL_KEY, GATEWAY_POD_LABEL_VALUE, CRED_SECRET (a Secret NAME)
# P3 pod (D-T7a, P3_SOURCE=pod): P3_IMAGE (default HERDR_IMAGE; name@sha256 only), P3_WORD (default p3tok); the sandbox is exp008d-<RUN>.
# LIVE_HERDR_NS (namespace of the live Herdr, for the preferred anti-affinity) and STORAGE_CLASS (persistent home PVC): defaults herdrnetes-exp / longhorn
#           in dry-run/test (RENDER_ALLOW_PLACEHOLDER=1); they MUST be set explicitly otherwise (live).
# Optional: HOME_PVC_SIZE (default 1Gi), GATEWAY_PORT (default 8080), IDP_CIDR (adds networkpolicy-idp.yaml)
# RENDER_ALLOW_PLACEHOLDER=1 permits an all-zero digest (dry-run and tests only).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
out=${1:?usage: render.sh <outdir>}
req() { [ -n "${!1:-}" ] || { echo "render: $1 is required" >&2; exit 2; }; }
for v in RUN HERDR_IMAGE GATEWAY_SVC_DNS GATEWAY_NS GATEWAY_POD_LABEL_KEY GATEWAY_POD_LABEL_VALUE CRED_SECRET; do req "$v"; done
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
[ -z "${IDP_CIDR:-}" ] || [[ $IDP_CIDR =~ ^[0-9.]+/[0-9]{1,2}$ ]] || { echo "render: bad IDP_CIDR" >&2; exit 2; }
P3_IMAGE=${P3_IMAGE:-$HERDR_IMAGE}; P3_WORD=${P3_WORD:-p3tok}; SBX=exp008d-$RUN
[[ $P3_IMAGE =~ ^[a-z0-9./_-]+@sha256:[0-9a-f]{64}$ && $P3_WORD =~ ^[a-z0-9]{3,32}$ ]] || { echo "render: bad P3 parameter" >&2; exit 2; }
export P3_IMAGE P3_WORD SBX LIVE_HERDR_NS STORAGE_CLASS
export RUN HERDR_IMAGE GATEWAY_NS GATEWAY_POD_LABEL_KEY GATEWAY_POD_LABEL_VALUE CRED_SECRET HOME_PVC_SIZE IDP_CIDR
export GATEWAY_ENDPOINT="https://${GATEWAY_SVC_DNS}:${GATEWAY_PORT}"
mkdir -p "$out"
vars='${LIVE_HERDR_NS} ${STORAGE_CLASS} ${P3_IMAGE} ${P3_WORD} ${SBX} ${RUN} ${HERDR_IMAGE} ${GATEWAY_NS} ${GATEWAY_POD_LABEL_KEY} ${GATEWAY_POD_LABEL_VALUE} ${CRED_SECRET} ${HOME_PVC_SIZE} ${IDP_CIDR} ${GATEWAY_ENDPOINT}'
for t in namespace herdr-statefulset networkpolicy p3-pod; do envsubst "$vars" <"$HERE/$t.yaml.tmpl" >"$out/$t.yaml"; done
rm -f "$out/networkpolicy-idp.yaml"
[ -z "${IDP_CIDR:-}" ] || envsubst "$vars" <"$HERE/networkpolicy-idp.yaml.tmpl" >"$out/networkpolicy-idp.yaml"
grep -l '\${' "$out"/*.yaml 2>/dev/null && { echo "render: unsubstituted variable" >&2; exit 2; }
echo "rendered: $(ls "$out" | tr '\n' ' ')"
