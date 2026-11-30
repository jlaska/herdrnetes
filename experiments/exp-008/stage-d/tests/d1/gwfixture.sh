#!/usr/bin/env bash
# Offline TEST fixture for the D1 gateway bootstrap inputs: a throwaway self-signed test CA, a server certificate for the
# placeholder Service name, and a matching metadata.json. Nothing here is a real gateway, issuer or certificate.
#   gwfixture.sh <outdir> [service-dns] [gateway-name]
# Writes <outdir>/in/{metadata.json,ca.crt,server.crt}. The throwaway private keys stay in <outdir>/keys (the caller's
# temp dir, removed with it); they are never placed in <outdir>/in and never committed.
set -euo pipefail
o=${1:?outdir}; svc=${2:-gw.gwns.svc.cluster.local}; gw=${3:-gwx}
mkdir -p "$o/keys" "$o/in"; chmod 700 "$o/keys"
cd "$o/keys"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout ca.key -out ../in/ca.crt -days 2 \
  -subj /CN=exp008d-test-ca -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout srv.key -out srv.csr -subj /CN=exp008d-test-gw 2>/dev/null
printf 'subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' "$svc" >ext
openssl x509 -req -in srv.csr -CA ../in/ca.crt -CAkey ca.key -CAcreateserial -out ../in/server.crt -days 2 -extfile ext 2>/dev/null
# a leaf (non-CA) certificate, for the "CA file is not a CA" negative case
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout leaf.key -out leaf.crt -days 2 \
  -subj /CN=exp008d-test-leaf -addext basicConstraints=critical,CA:FALSE 2>/dev/null
printf '{"name":"%s","gateway_endpoint":"https://%s:8080","is_remote":true,"gateway_port":8080,"auth_mode":"oidc","oidc_issuer":"https://idp.example.invalid/application/o/openshell/","oidc_client_id":"openshell-cli","oidc_audience":"openshell","oidc_scopes":"openid groups"}\n' "$gw" "$svc" >../in/metadata.json
chmod 644 ../in/*
