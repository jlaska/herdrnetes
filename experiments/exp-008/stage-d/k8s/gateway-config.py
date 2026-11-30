"""EXP-008 Stage D1: validate the owner's NON-SECRET gateway inputs and render the run-scoped ConfigMap.

Offline. Touches no cluster. Never prints file contents (reasons are codes; values are never echoed).

Inputs (owner-supplied, local, outside the repository; default $HX/d1-gateway/):
  metadata.json   the OpenShell gateway registration as the D1 Herdr pod must see it (OPENSHELL_SYSTEM_GATEWAY_DIR layout,
                  OS/crates/openshell-bootstrap/src/metadata.rs GatewayMetadata): auth_mode "oidc", gateway_endpoint = the
                  in-cluster Service (https://<svc dns>:8080), issuer / client id / audience / scopes (including "groups").
  ca.crt          the PUBLIC CA certificate that signs the gateway's server certificate (PEM, CERTIFICATE blocks only).
  server.crt      optional (required when --require-server-cert): the gateway's PUBLIC server certificate, used only to
                  verify the chain and that it covers the Service DNS name. Never packaged.
Any other file in the directory is refused (private keys, tokens and client certificates never belong there).

  gateway-config.py --src DIR --gateway NAME --endpoint URL --issuer URL --client-id ID --audience AUD
                    --ns NS --run RUN --out FILE.yaml --record FILE [--require-server-cert]
Exit 0 = valid and rendered; 2 = refused (one reason code per line on stderr).
"""
import argparse
import base64
import hashlib
import binascii
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
import urllib.parse

CM_NAME = "exp008d-gateway-config"
MAX_BYTES = 65536
ALLOWED_FILES = {"metadata.json", "ca.crt", "server.crt"}
# GatewayMetadata fields (v0.1.9) that a D1 OIDC gateway registration may carry. Everything else is refused: remote/SSH,
# edge (Cloudflare) and VM fields have no place in the D1 pod, and an unknown key could carry anything.
REQUIRED = {"name": str, "gateway_endpoint": str, "is_remote": bool, "gateway_port": int, "auth_mode": str,
            "oidc_issuer": str, "oidc_client_id": str, "oidc_audience": str, "oidc_scopes": str}
OPTIONAL = {}
SUSPICIOUS_KEY = re.compile(r"secret|token|passw|private|refresh|api[_-]?key|credential|cert|tls|key$", re.I)
JWT = re.compile(r"eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.")
PEM_BLOCK = re.compile(r"-----BEGIN ([A-Z0-9 ]+)-----\r?\n(.*?)\r?\n-----END \1-----", re.S)
GW_NAME = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9._-]{0,62}$")
SCOPE = re.compile(r"^[A-Za-z0-9:._/-]{1,64}$")
SECRETISH = (b"PRIVATE KEY", b"client_secret", b"access_token", b"refresh_token", b"OPENSHELL_OIDC_CLIENT_SECRET")


def refuse(errs):
    for e in errs:
        print(f"gateway-config: refused: {e}", file=sys.stderr)
    sys.exit(2)


def read_file(path, errs, name):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        errs.append(f"{name}:missing")
        return None
    except OSError:
        errs.append(f"{name}:not-a-regular-file")
        return None
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            errs.append(f"{name}:not-a-regular-file")
            return None
        if st.st_mode & 0o002:
            errs.append(f"{name}:world-writable")
            return None
        if st.st_mode & 0o020:
            errs.append(f"{name}:group-writable")
            return None
        if st.st_uid != os.geteuid():
            errs.append(f"{name}:not-owned-by-the-invoking-user")
            return None
        b = os.read(fd, MAX_BYTES + 1)
    finally:
        os.close(fd)
    if len(b) == 0:
        errs.append(f"{name}:empty")
        return None
    if len(b) > MAX_BYTES:
        errs.append(f"{name}:too-large")
        return None
    if b.startswith(b"\xef\xbb\xbf") or b"\x00" in b:
        errs.append(f"{name}:bom-or-nul-byte")
        return None
    for s in SECRETISH:
        if s in b:
            errs.append(f"{name}:credential-material")
            return None
    if JWT.search(b.decode("latin-1")):
        errs.append(f"{name}:credential-material(jwt)")
        return None
    try:
        b.decode("utf-8")
    except UnicodeDecodeError:
        errs.append(f"{name}:not-utf8")
        return None
    return b


def pem_certs(b, name, errs):
    """CERTIFICATE blocks only, nothing but whitespace outside them. Returns the DER blobs."""
    t = b.decode("utf-8")
    ders, pos = [], 0
    for m in PEM_BLOCK.finditer(t):
        if t[pos:m.start()].strip():
            errs.append(f"{name}:non-pem-content")
            return []
        pos = m.end()
        if m.group(1) != "CERTIFICATE":
            errs.append(f"{name}:pem-block-not-certificate")
            return []
        try:
            ders.append(base64.b64decode("".join(m.group(2).split()), validate=True))
        except (binascii.Error, ValueError):
            errs.append(f"{name}:bad-base64")
            return []
    if t[pos:].strip():
        errs.append(f"{name}:non-pem-content")
        return []
    if "-----BEGIN" in t[pos:] or not ders:
        errs.append(f"{name}:no-certificate")
        return []
    if len(ders) > 8:
        errs.append(f"{name}:too-many-certificates")
        return []
    return ders


def openssl(args, inp=None):
    try:
        r = subprocess.run(["openssl", *args], input=inp, capture_output=True, timeout=20)
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return 127, b""
    return r.returncode, r.stdout


def canonical_pem(ders, name, errs):
    """Each certificate must re-encode to exactly its input DER (no trailing bytes after the certificate, which
    `openssl x509 -inform DER` would otherwise ignore). Returns the canonical PEM that is packaged and hashed."""
    out = []
    for i, der in enumerate(ders):
        rc, re_der = openssl(["x509", "-inform", "DER", "-outform", "DER"], der)
        if rc == 127:
            errs.append(f"{name}:openssl-unavailable")
            return None
        if rc != 0:
            errs.append(f"{name}:cert{i}:unparsable")
            return None
        if re_der != der:
            errs.append(f"{name}:cert{i}:trailing-or-non-canonical-bytes")
            return None
        b64 = base64.b64encode(der).decode("ascii")
        out.append("-----BEGIN CERTIFICATE-----\n" + "\n".join(b64[j:j + 64] for j in range(0, len(b64), 64)) + "\n-----END CERTIFICATE-----\n")
    return "".join(out).encode("ascii")


def check_ca(ders, errs):
    for i, der in enumerate(ders):
        rc, out = openssl(["x509", "-inform", "DER", "-noout", "-ext", "basicConstraints"], der)
        if rc == 127:
            errs.append("ca.crt:openssl-unavailable")
            return
        if rc != 0:
            errs.append(f"ca.crt:cert{i}:unparsable")
            return
        if not re.search(rb"CA:TRUE", out):
            errs.append(f"ca.crt:cert{i}:not-a-ca")
            return
        rc, _ = openssl(["x509", "-inform", "DER", "-noout", "-checkend", "0"], der)
        if rc != 0:
            errs.append(f"ca.crt:cert{i}:expired")
            return


def check_server(server_b, ca_b, host, errs):
    ders = pem_certs(server_b, "server.crt", errs)
    if errs or canonical_pem(ders, "server.crt", errs) is None:
        return
    with tempfile.TemporaryDirectory() as d:
        ca, srv = os.path.join(d, "ca.pem"), os.path.join(d, "srv.pem")
        open(ca, "wb").write(ca_b)
        open(srv, "wb").write(server_b)
        rc, _ = openssl(["verify", "-purpose", "sslserver", "-CAfile", ca, srv])
        if rc != 0:
            errs.append("server.crt:not-signed-by-ca.crt")
            return
        rc, out = openssl(["x509", "-inform", "DER", "-noout", "-checkhost", host], ders[0])
        if rc != 0 or b"does match" not in out or b"NOT match" in out:
            errs.append("server.crt:does-not-cover-the-service-dns-name")
        rc, _ = openssl(["x509", "-inform", "DER", "-noout", "-checkend", "0"], ders[0])
        if rc != 0:
            errs.append("server.crt:expired")


def check_issuer(u, errs):
    p = urllib.parse.urlsplit(u)
    if p.scheme != "https" or not p.hostname or p.username or p.password or p.query or p.fragment:
        errs.append("metadata.oidc_issuer:not-a-plain-https-url")
        return None
    h = p.hostname
    if h == "localhost" or h.endswith(".localhost") or re.fullmatch(r"[0-9.]+", h) or ":" in h:
        errs.append("metadata.oidc_issuer:host-is-loopback-or-ip-literal")
        return None
    try:
        port = p.port
    except ValueError:
        port = -1
    if port not in (None, 443):
        errs.append("metadata.oidc_issuer:port-not-443(the D1 IdP policy allows 443 only)")
        return None
    return h


def check_metadata(b, a, errs):
    def no_dups(pairs):
        keys = [k for k, _ in pairs]
        if len(keys) != len(set(keys)):
            raise ValueError("duplicate key")
        return dict(pairs)
    try:
        m = json.loads(b.decode("utf-8"), object_pairs_hook=no_dups)
    except ValueError:
        errs.append("metadata.json:malformed-json")
        return None
    if not isinstance(m, dict):
        errs.append("metadata.json:not-an-object")
        return None
    for k in m:
        if k not in REQUIRED and k not in OPTIONAL:
            errs.append("metadata.json:unexpected-field" + ("(credential-shaped)" if SUSPICIOUS_KEY.search(k) else ""))
            return None
    for k, t in REQUIRED.items():
        if k not in m:
            errs.append(f"metadata.{k}:missing")
        elif type(m[k]) is not t:
            errs.append(f"metadata.{k}:wrong-type")
    if errs:
        return None
    if m["name"] != a.gateway:
        errs.append("metadata.name:does-not-match-the-gateway-name")
    if m["gateway_endpoint"] != a.endpoint:
        errs.append("metadata.gateway_endpoint:not-the-in-cluster-service-endpoint")
    if m["auth_mode"] != "oidc":
        errs.append("metadata.auth_mode:not-oidc")
    if m["gateway_port"] != 8080:   # D1: the in-cluster gateway Service port, the only one herdr-egress allows
        errs.append("metadata.gateway_port:not-8080")
    host = check_issuer(m["oidc_issuer"], errs)
    if m["oidc_issuer"] != a.issuer:
        errs.append("metadata.oidc_issuer:does-not-match-the-expected-issuer")
    if m["oidc_client_id"] != a.client_id:
        errs.append("metadata.oidc_client_id:does-not-match-the-expected-client-id")
    if m["oidc_audience"] != a.audience:
        errs.append("metadata.oidc_audience:does-not-match-the-expected-audience")
    scopes = m["oidc_scopes"].split()
    if not scopes or not all(SCOPE.fullmatch(s) for s in scopes):
        errs.append("metadata.oidc_scopes:malformed")
    elif "groups" not in scopes:
        errs.append("metadata.oidc_scopes:groups-not-requested")
    return host


def yaml_manifest(a, meta_b, ca_b):
    # JSON is valid YAML: every value is emitted as a JSON string, so no content can change the document structure.
    labels = {"herdrnetes.io/experiment": "exp-008", "herdrnetes.io/run-id": a.run,
              "herdrnetes.io/component": "gateway-config", "herdrnetes.io/disposable": "true"}
    obj = {"apiVersion": "v1", "kind": "ConfigMap", "immutable": True,
           "metadata": {"name": CM_NAME, "namespace": a.ns, "labels": labels},
           "data": {"metadata.json": meta_b.decode("utf-8"), "ca.crt": ca_b.decode("utf-8")}}
    return "# EXP-008 Stage D1 run-scoped gateway metadata + CA (non-secret). Rendered from owner inputs; never committed.\n" + json.dumps(obj, indent=2) + "\n"


def main():
    p = argparse.ArgumentParser()
    for o in ("src", "gateway", "endpoint", "issuer", "client-id", "audience", "ns", "run", "out", "record"):
        p.add_argument("--" + o, required=True)
    p.add_argument("--require-server-cert", action="store_true")
    a = p.parse_args()
    errs = []
    if not GW_NAME.fullmatch(a.gateway) or a.gateway in (".", ".."):
        refuse(["gateway-name:invalid"])
    if not re.fullmatch(r"herdrnetes-exp008d-[0-9]{4}-[0-9]{4}", a.ns) or not re.fullmatch(r"[0-9]{4}-[0-9]{4}", a.run) or not a.ns.endswith(a.run):
        refuse(["namespace-or-run:invalid"])
    if not os.path.isdir(a.src):
        refuse(["input-directory:missing"])
    extra = sorted(set(os.listdir(a.src)) - ALLOWED_FILES)
    if extra:
        cred = any(re.search(r"key|token|secret|tls\.|client|\.p12|\.pfx|env", x, re.I) for x in extra)
        refuse([f"input-directory:unexpected-files(count={len(extra)}{',credential-shaped' if cred else ''})"])
    meta_b = read_file(os.path.join(a.src, "metadata.json"), errs, "metadata.json")
    ca_b = read_file(os.path.join(a.src, "ca.crt"), errs, "ca.crt")
    srv_path = os.path.join(a.src, "server.crt")
    srv_b = read_file(srv_path, errs, "server.crt") if os.path.lexists(srv_path) else None
    if errs:
        refuse(errs)
    host = check_metadata(meta_b, a, errs)
    ders = pem_certs(ca_b, "ca.crt", errs)
    ca_canon = canonical_pem(ders, "ca.crt", errs) if ders else None
    if ca_canon:
        check_ca(ders, errs)
    svc = urllib.parse.urlsplit(a.endpoint).hostname or ""
    if srv_b is not None and not errs:
        check_server(srv_b, ca_canon, svc, errs)
    elif srv_b is None and a.require_server_cert:
        errs.append("server.crt:missing(required)")
    if errs:
        refuse(errs)

    rec = {
        "metadata_sha256": hashlib.sha256(meta_b).hexdigest(),
        "ca_sha256": hashlib.sha256(ca_canon).hexdigest(),   # of the canonical PEM actually packaged
        "ca_certificates": str(len(ders)),
        "server_cert": "verified-chain-and-service-name" if srv_b is not None else "not-supplied",
        "auth_mode": "oidc", "scopes_include_groups": "yes", "endpoint": "in-cluster-service",
        "issuer": "expected", "client_id": "expected", "audience": "expected", "gateway_name": "expected",
    }
    with open(a.out, "w") as f:
        f.write(yaml_manifest(a, meta_b, ca_canon))
    with open(a.record, "w") as f:
        for k, v in rec.items():
            f.write(f"{k}={v}\n")
    # The IdP host is needed by the bounded network check; written separately (an internal name, local only).
    with open(a.record + ".idp-host", "w") as f:
        f.write(host + "\n")
    print("gateway-config: ok")


if __name__ == "__main__":
    main()
