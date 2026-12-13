"""Policy checks over rendered manifests (pure functions: documents in, list of finding strings out)."""
from __future__ import annotations

import ipaddress
import os
import re
import shutil
import subprocess
from pathlib import Path
from typing import Any

import miniyaml

ROOT = Path(__file__).resolve().parents[2]
DEPLOY = ROOT / "deploy"
DIGEST_REF = re.compile(r"^[a-z0-9][a-z0-9._-]*(?::[0-9]+)?(?:/[a-z0-9._-]+)+@sha256:[0-9a-f]{64}$")
PLACEHOLDER_DIGEST = re.compile(r"sha256:0{60}")
DOC_NET = ipaddress.ip_network("192.0.2.0/24")
Doc = dict[str, Any]


def have_kubectl() -> bool:
    return shutil.which("kubectl") is not None


def kubectl_skip_allowed() -> bool:
    """A missing kubectl may skip render tests locally, but never in CI (CI=true), where it is an error."""
    return not have_kubectl() and os.environ.get("CI") != "true"


def render(overlay: str) -> list[Doc]:
    r = subprocess.run(["kubectl", "kustomize", str(DEPLOY / "overlays" / overlay)], capture_output=True, text=True, check=False)
    if r.returncode != 0:
        raise RuntimeError(f"kubectl kustomize {overlay} failed: {r.stderr}")
    return [d for d in miniyaml.load_all(r.stdout) if isinstance(d, dict)]


def render_base() -> list[Doc]:
    """Render deploy/base alone: it must stay a renderable, identifier-free skeleton (REQ-021)."""
    r = subprocess.run(["kubectl", "kustomize", str(DEPLOY / "base")], capture_output=True, text=True, check=False)
    if r.returncode != 0:
        raise RuntimeError(f"kubectl kustomize base failed: {r.stderr}")
    return [d for d in miniyaml.load_all(r.stdout) if isinstance(d, dict)]


def render_base_text() -> str:
    return subprocess.run(["kubectl", "kustomize", str(DEPLOY / "base")], capture_output=True, text=True, check=True).stdout


def flatten(doc: Any, prefix: str = "") -> dict[str, Any]:
    """Flatten a document to {path: leaf}. List items are keyed by their `name` (or `key`) field when they have one, so a
    path is stable under reordering and names the item, not its position; unnamed items use their index."""
    out: dict[str, Any] = {}
    if isinstance(doc, dict):
        for k, v in doc.items():
            out.update(flatten(v, f"{prefix}.{k}" if prefix else str(k)))
    elif isinstance(doc, list):
        for i, v in enumerate(doc):
            ident = str(v.get("name") or (v.get("metadata") or {}).get("name") or v.get("key") or i) if isinstance(v, dict) else str(i)
            out.update(flatten(v, f"{prefix}[{ident}]"))
    else:
        out[prefix] = doc
    return out


def flatten_docs(docs: list[Doc]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for d in docs:
        out.update(flatten(d, f"{d['kind']}/{d['metadata']['name']}"))
    return out


def render_text(overlay: str) -> str:
    return subprocess.run(["kubectl", "kustomize", str(DEPLOY / "overlays" / overlay)], capture_output=True, text=True, check=True).stdout


def by_kind(docs: list[Doc], kind: str) -> list[Doc]:
    return [d for d in docs if d.get("kind") == kind]


def one(docs: list[Doc], kind: str, name: str | None = None) -> Doc:
    found = [d for d in by_kind(docs, kind) if name is None or d["metadata"]["name"] == name]
    assert len(found) == 1, f"expected exactly one {kind} {name}, found {len(found)}"
    return found[0]


def pod_spec(sts: Doc) -> Doc:
    return sts["spec"]["template"]["spec"]  # type: ignore[no-any-return]


def all_containers(sts: Doc) -> list[Doc]:
    ps = pod_spec(sts)
    return list(ps.get("initContainers") or []) + list(ps.get("containers") or [])


def container(sts: Doc, name: str) -> Doc:
    for c in all_containers(sts):
        if c["name"] == name:
            return c
    raise AssertionError(f"no container {name}")


def mount(c: Doc, name: str) -> Doc | None:
    for m in c.get("volumeMounts") or []:
        if m["name"] == name:
            return m  # type: ignore[no-any-return]
    return None


def env(c: Doc) -> dict[str, Any]:
    return {e["name"]: e for e in c.get("env") or []}


# ---- individual checks ----------------------------------------------------------------------------------------------

def check_images(docs: list[Doc]) -> list[str]:
    out = []
    for d in by_kind(docs, "StatefulSet"):
        for c in all_containers(d):
            img = str(c.get("image", ""))
            if "@sha256:" not in img:
                out.append(f"{c['name']}: image {img} is not pinned by digest")
            elif not DIGEST_REF.match(img):
                out.append(f"{c['name']}: image {img} is not <repo>@sha256:<64 hex> (no tag allowed)")
            if re.search(r":latest\b", img):
                out.append(f"{c['name']}: latest tag")
    return out


def check_no_automount(docs: list[Doc]) -> list[str]:
    out = []
    for d in by_kind(docs, "StatefulSet"):
        if pod_spec(d).get("automountServiceAccountToken") is not False:
            out.append("StatefulSet pod must set automountServiceAccountToken: false")
        if any(v.get("projected") for v in pod_spec(d).get("volumes") or []):
            out.append("projected volume (service-account token) present")
    for d in by_kind(docs, "ServiceAccount"):
        if d.get("automountServiceAccountToken") is not False:
            out.append(f"ServiceAccount {d['metadata']['name']} must set automountServiceAccountToken: false")
    return out


def check_pvc_retain(docs: list[Doc]) -> list[str]:
    out = []
    for d in by_kind(docs, "StatefulSet"):
        pol = d["spec"].get("persistentVolumeClaimRetentionPolicy") or {}
        for k in ("whenDeleted", "whenScaled"):
            if pol.get(k) != "Retain":
                out.append(f"persistentVolumeClaimRetentionPolicy.{k} must be Retain, got {pol.get(k)!r}")
        if d["spec"].get("replicas") != 1:
            out.append("replicas must be 1")
        if not [t for t in d["spec"].get("volumeClaimTemplates") or [] if t["metadata"]["name"] == "home"]:
            out.append("home volumeClaimTemplate missing")
    return out


def check_pod_hardening(docs: list[Doc]) -> list[str]:
    out = []
    for d in by_kind(docs, "StatefulSet"):
        ps = pod_spec(d)
        for flag in ("hostNetwork", "hostPID", "hostIPC"):
            if ps.get(flag):
                out.append(f"{flag} must not be set")
        psc = ps.get("securityContext") or {}
        if psc.get("runAsNonRoot") is not True or psc.get("seccompProfile", {}).get("type") != "RuntimeDefault":
            out.append("pod securityContext must set runAsNonRoot and seccomp RuntimeDefault")
        if psc.get("runAsUser") != 1000 or psc.get("runAsGroup") != 1000:
            out.append("pod securityContext must set runAsUser and runAsGroup 1000")
        if psc.get("fsGroup") != 1000 or psc.get("fsGroupChangePolicy") != "OnRootMismatch":
            out.append("pod securityContext must set fsGroup 1000 and fsGroupChangePolicy OnRootMismatch")
        for v in ps.get("volumes") or []:
            if "hostPath" in v:
                out.append(f"hostPath volume {v['name']}")
        for c in all_containers(d):
            sc = c.get("securityContext") or {}
            if sc.get("privileged") or sc.get("allowPrivilegeEscalation") is not False:
                out.append(f"{c['name']}: privileged or allowPrivilegeEscalation not false")
            if sc.get("readOnlyRootFilesystem") is not True:
                out.append(f"{c['name']}: readOnlyRootFilesystem must be true")
            if sc.get("capabilities", {}).get("drop") != ["ALL"] or sc.get("capabilities", {}).get("add"):
                out.append(f"{c['name']}: capabilities must drop ALL and add none")
            if sc.get("runAsNonRoot") is not True:
                out.append(f"{c['name']}: runAsNonRoot must be true")
    return out


def egress_classes(np: Doc) -> tuple[set[str], list[str]]:
    """Classify the egress rules of herdr-egress: dns, gateway (namespace+pod selectors), idp (ipBlock)."""
    classes: set[str] = set()
    problems: list[str] = []
    for rule in np["spec"].get("egress") or []:
        peers = rule.get("to") or []
        if not peers:
            problems.append("egress rule without `to` allows all destinations")
            continue
        for p in peers:
            ports = {(x.get("protocol"), x.get("port")) for x in rule.get("ports") or []}
            if "ipBlock" in p:
                net = ipaddress.ip_network(p["ipBlock"]["cidr"], strict=False)
                if net.prefixlen != 32 or p["ipBlock"].get("except"):
                    problems.append(f"IdP ipBlock {net} must be a single /32 address without except")
                if ports != {("TCP", 443)}:
                    problems.append(f"IdP rule ports must be TCP/443 only, got {sorted(ports, key=str)}")
                classes.add("idp")
            elif "namespaceSelector" in p and "podSelector" in p:
                labels = p["podSelector"].get("matchLabels") or {}
                ns = p["namespaceSelector"].get("matchLabels") or {}
                if ns.get("kubernetes.io/metadata.name") == "kube-system" and labels.get("k8s-app") == "kube-dns":
                    if ports != {("UDP", 53), ("TCP", 53)}:
                        problems.append("DNS rule must allow only port 53")
                    classes.add("dns")
                else:
                    if not labels or not ns:
                        problems.append("gateway rule needs both namespace and pod labels")
                    if ports != {("TCP", 8080)}:
                        problems.append(f"gateway rule ports must be TCP/8080 only, got {sorted(ports, key=str)}")
                    classes.add("gateway")
            else:
                problems.append(f"unsupported egress peer {sorted(p)}")
    return classes, problems


def check_network_policy(docs: list[Doc]) -> list[str]:
    out = []
    nps = {d["metadata"]["name"]: d for d in by_kind(docs, "NetworkPolicy")}
    deny = nps.get("default-deny-all")
    if deny is None:
        return ["default-deny-all missing"]
    if deny["spec"].get("podSelector") != {} or set(deny["spec"].get("policyTypes") or []) != {"Ingress", "Egress"}:
        out.append("default-deny-all must select all pods and deny Ingress and Egress")
    if deny["spec"].get("ingress") or deny["spec"].get("egress"):
        out.append("default-deny-all must have no allow rules")
    eg = nps.get("herdr-egress")
    if eg is None:
        return [*out, "herdr-egress missing"]
    classes, problems = egress_classes(eg)
    out += problems
    if classes - {"dns"} != {"gateway", "idp"}:
        out.append(f"egress destinations must be exactly {{gateway, idp}} (plus DNS), got {sorted(classes)}")
    if "dns" not in classes:
        out.append("DNS egress rule missing")
    if set(eg["spec"].get("policyTypes") or []) != {"Egress"}:
        out.append("herdr-egress must only be an Egress policy")
    for name, np in nps.items():
        if name not in ("default-deny-all", "herdr-egress", "herdr-remote-access-ingress"):
            out.append(f"unexpected NetworkPolicy {name}")
        if np["spec"].get("egress") and name != "herdr-egress":
            out.append(f"{name}: egress allowed outside herdr-egress")
    return out


def check_credential_mounts(docs: list[Doc], cred_contract: str) -> list[str]:
    out = []
    sts = one(docs, "StatefulSet", "herdr")
    c = container(sts, "herdr")
    m = mount(c, "gateway-credential")
    if not m or m.get("readOnly") is not True or m["mountPath"] != "/var/run/hn-attach/credential":
        out.append("credential Secret must be mounted read-only at /var/run/hn-attach/credential")
    if "/var/run/hn-attach/credential/env" not in cred_contract:
        out.append("credential contract no longer names /var/run/hn-attach/credential/env")
    if env(c).get("HN_ATTACH_CRED_FILE", {}).get("value") != "/var/run/hn-attach/credential/env":
        out.append("HN_ATTACH_CRED_FILE must be the credential contract path")
    vol = {v["name"]: v for v in pod_spec(sts)["volumes"]}
    if "secret" not in vol.get("gateway-credential", {}):
        out.append("gateway-credential must be a Secret volume")
    t = vol.get("hn-attach-run", {}).get("emptyDir", {})
    mt = mount(c, "hn-attach-run")
    if t.get("medium") != "Memory" or not mt or mt["mountPath"] != "/run/hn-attach":
        out.append("/run/hn-attach must be a tmpfs (emptyDir medium Memory)")
    for e in c.get("env") or []:
        if "valueFrom" in e:
            out.append(f"env {e['name']} must not come from a Secret/ConfigMap reference")
        if re.search(r"SECRET|TOKEN|PASSWORD|PRIVATE", e["name"]):
            out.append(f"env {e['name']} looks like a secret")
    return out


SECRET_PATTERNS = [
    (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY"), "private key header"),
    (re.compile(r"tskey-[A-Za-z0-9-]+"), "tailscale key"),
    (re.compile(r"\bgh[pousr]_[A-Za-z0-9]{20,}"), "github token"),
    (re.compile(r"github_pat_[A-Za-z0-9_]{20,}"), "github token"),
    (re.compile(r"\bAKIA[0-9A-Z]{16}\b"), "aws key id"),
    (re.compile(r"\.ts\.net\b"), "tailnet name"),
    (re.compile(r"\b[\w.+-]+@[\w-]+\.[\w.-]+\b"), "email address"),
]
IPV4 = re.compile(r"(?<![\d.])(\d{1,3}(?:\.\d{1,3}){3})(?![\d.])")


def scan_text(text: str) -> list[str]:
    out = [f"{why}" for rx, why in SECRET_PATTERNS if rx.search(text)]
    for m in IPV4.finditer(text):
        try:
            ip = ipaddress.ip_address(m.group(1))
        except ValueError:
            continue
        if ip in DOC_NET or ip.is_unspecified:
            continue
        out.append(f"IP literal {m.group(1)} (only the documentation range is allowed)")
    return out


def check_no_plaintext_secrets(docs: list[Doc]) -> list[str]:
    out = []
    for d in docs:
        if d.get("kind") == "Secret":
            out.append(f"plaintext Secret {d['metadata']['name']} is not allowed (use SealedSecret)")
        if d.get("kind") == "SealedSecret":
            for k, v in (d["spec"].get("encryptedData") or {}).items():
                ok = str(v).startswith("PLACEHOLDER") or (len(str(v)) > 200 and re.fullmatch(r"[A-Za-z0-9+/=]+", str(v)))
                if not ok:
                    out.append(f"SealedSecret {d['metadata']['name']}.{k} is neither a placeholder nor sealed ciphertext")
            if d["spec"].get("template", {}).get("data") or d["spec"].get("template", {}).get("stringData"):
                out.append("SealedSecret template carries plaintext data")
    return out


def check_namespace(docs: list[Doc], expected: str) -> list[str]:
    out = []
    ns = one(docs, "Namespace")
    if ns["metadata"]["name"] != expected:
        out.append(f"Namespace {ns['metadata']['name']} != overlay namespace {expected}")
    if re.search(r"exp|default|kube-", expected) and expected != "default":
        out.append(f"namespace {expected} looks like a scratch or system name")
    if expected == "default":
        out.append("namespace must not be default")
    for d in docs:
        if d["kind"] != "Namespace" and d["metadata"].get("namespace") != expected:
            out.append(f"{d['kind']}/{d['metadata']['name']} namespace {d['metadata'].get('namespace')!r} != {expected}")
    labels = ns["metadata"].get("labels") or {}
    if labels.get("pod-security.kubernetes.io/enforce") != "restricted":
        out.append("namespace must enforce the restricted Pod Security level")
    return out


# ---- remote-access component -----------------------------------------------------------------------------------------

def check_remote_access(docs: list[Doc]) -> list[str]:
    out: list[str] = check_pod_hardening(docs) + check_no_automount(docs)
    sts = one(docs, "StatefulSet", "herdr")
    ps = pod_spec(sts)
    names = [c["name"] for c in ps["containers"]]
    if sorted(names) != ["herdr", "sshd"]:
        return [f"containers must be herdr and sshd, got {names}"]
    herdr, sshd = container(sts, "herdr"), container(sts, "sshd")
    vols = {v["name"]: v for v in ps["volumes"]}
    psc = ps.get("securityContext") or {}
    if psc.get("fsGroup") != 1000 or psc.get("fsGroupChangePolicy") != "OnRootMismatch":
        out.append("pod needs fsGroup 1000 and fsGroupChangePolicy OnRootMismatch")
    sock = vols.get("herdr-sock", {}).get("emptyDir", {})
    if sock.get("medium") != "Memory":
        out.append("herdr-sock must be a tmpfs emptyDir")
    hm = mount(herdr, "herdr-sock")
    if not hm or hm.get("readOnly"):
        out.append("herdr container must mount herdr-sock read-write")
    sm = mount(sshd, "herdr-sock")
    if not sm or sm.get("readOnly") is not True:
        out.append("sshd sidecar must mount herdr-sock READ-ONLY")
    sock_path = env(herdr).get("HERDR_SOCKET_PATH", {}).get("value")
    if not sock_path or not sock_path.startswith((hm or {}).get("mountPath", "/nonexistent") + "/"):
        out.append("HERDR_SOCKET_PATH must be set in the herdr container inside the socket mount")
    for forbidden in ("home", "gateway-credential", "gateway-config", "hn-attach-run", "run", "tmp"):
        if mount(sshd, forbidden) and forbidden != "tmp":
            out.append(f"sshd sidecar must not mount {forbidden}")
    for m in sshd.get("volumeMounts") or []:
        v = vols.get(m["name"], {})
        if "persistentVolumeClaim" in v or v.get("secret", {}).get("secretName") == "hn-attach-credential":
            out.append(f"sshd sidecar mounts forbidden volume {m['name']}")
        if "secret" in v:
            out.append(f"sshd sidecar must not mount Secret {m['name']} (only the init container does)")
    if any("HN_" in e or "OPENSHELL" in e for e in env(sshd)):
        out.append("sshd sidecar must not receive gateway/hn-attach variables")
    if [p["containerPort"] for p in sshd.get("ports") or []] != [2222] or any(p["containerPort"] != 2222 for p in herdr.get("ports") or []):
        out.append("only port 2222 may be added (sshd container)")
    init = [c for c in ps.get("initContainers") or []]
    if [c["name"] for c in init] != ["sshd-keys"]:
        out.append("exactly one init container sshd-keys expected")
    else:
        cmd = " ".join(init[0]["command"])
        if "chmod 0600" not in cmd or "0700" not in cmd:
            out.append("init container must copy keys to tmpfs with 0600/0700")
        im = mount(init[0], "sshd-keys")
        if not im or vols["sshd-keys"]["emptyDir"].get("medium") != "Memory":
            out.append("host key must be copied to a tmpfs emptyDir")
        sec = mount(init[0], "sshd-secrets")
        if not sec or sec.get("readOnly") is not True:
            out.append("init container must mount the SSH Secret read-only")
    for c in (sshd, *init):
        sc = c.get("securityContext") or {}
        if sc.get("runAsUser") != 1000 or sc.get("runAsGroup") != 1000:
            out.append(f"{c['name']}: must run as uid/gid 1000")
    svc = one(docs, "Service", "herdr-ssh")
    ports = svc["spec"].get("ports") or []
    if svc["spec"].get("type") != "ClusterIP" or [p["port"] for p in ports] != [2222]:
        out.append("herdr-ssh must be a ClusterIP Service exposing only 2222")
    for s in by_kind(docs, "Service"):
        if s["spec"].get("type") in ("NodePort", "LoadBalancer"):
            out.append(f"Service {s['metadata']['name']} type {s['spec']['type']} is not allowed")
    if by_kind(docs, "Ingress"):
        out.append("Ingress is not allowed")
    nps = {d["metadata"]["name"]: d for d in by_kind(docs, "NetworkPolicy")}
    ing = nps.get("herdr-remote-access-ingress")
    if not ing or "default-deny-all" not in nps:
        out.append("ingress allow policy and the base default-deny must both exist")
    else:
        rules = ing["spec"].get("ingress") or []
        ok = len(rules) == 1 and len(rules[0].get("from") or []) == 1
        ok = ok and {(p["protocol"], p["port"]) for p in rules[0].get("ports") or []} == {("TCP", 2222)}
        peer = rules[0]["from"][0] if ok else {}
        ok = ok and "namespaceSelector" in peer and "podSelector" in peer and "ipBlock" not in peer
        if not ok or ing["spec"].get("egress"):
            out.append("exactly one ingress allow (TCP/2222 from the proxy pods by namespace+pod selector) is required")
    # SSH secret placeholder and no operator install
    ss = one(docs, "SealedSecret", "herdr-ssh")
    if set(ss["spec"]["encryptedData"]) != {"ssh_host_ed25519_key", "authorized_keys"}:
        out.append("herdr-ssh must hold exactly ssh_host_ed25519_key and authorized_keys")
    for d in docs:
        if d["kind"] in ("CustomResourceDefinition", "Connector", "ProxyClass", "ProxyGroup", "Subscription", "HelmRelease"):
            out.append(f"{d['kind']}: no operator or CRD may be installed by this component")
        if d["kind"] in ("Role", "ClusterRole", "RoleBinding", "ClusterRoleBinding"):
            out.append(f"{d['kind']}: no RBAC may be added")
    return out


SSHD_REQUIRED = {
    "Port": "2222", "PasswordAuthentication": "no", "KbdInteractiveAuthentication": "no", "AuthenticationMethods": "publickey",
    "AllowUsers": "herdr", "DisableForwarding": "yes", "PermitOpen": "none", "PermitUserRC": "no", "PermitUserEnvironment": "no",
    "PermitRootLogin": "no", "PermitTTY": "no", "StrictModes": "no", "GatewayPorts": "no", "UsePAM": "no", "LogLevel": "VERBOSE", "MaxSessions": "4",
}


def sshd_directives(text: str) -> dict[str, list[str]]:
    out: dict[str, list[str]] = {}
    for line in text.splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            k, _, v = line.partition(" ")
            out.setdefault(k, []).append(v.strip())
    return out


def check_sshd_config(text: str, shim_sock: str) -> list[str]:
    d = sshd_directives(text)
    out = []
    for k, v in SSHD_REQUIRED.items():
        if d.get(k) != [v]:
            out.append(f"sshd_config {k} must be {v!r}, got {d.get(k)}")
    for banned in ("Subsystem", "ForceCommand", "ChrootDirectory"):
        if banned in d:
            out.append(f"sshd_config must not set {banned}")
    if d.get("PermitTunnel") not in (None, ["no"]):
        out.append("PermitTunnel must be no")
    setenv = " ".join(d.get("SetEnv") or [])
    if not re.search(r"\bPATH=/opt/herdr-shim:/usr/bin:/bin\b", setenv):
        out.append("SetEnv PATH must put the shim directory first")
    if not re.search(r"\bHOME=/nonexistent\b", setenv) or not re.search(r"\bXDG_CONFIG_HOME=/nonexistent/", setenv):
        out.append("SetEnv must point HOME and XDG_CONFIG_HOME at unwritable paths")
    if f"HERDR_SOCKET_PATH={shim_sock}" not in setenv:
        out.append("SetEnv HERDR_SOCKET_PATH must equal the socket path pinned in the shim")
    if any(v for v in d.get("AcceptEnv") or [] if v):
        out.append("AcceptEnv must be empty")
    return out


def parse_lock() -> dict[str, Any]:
    return miniyaml.load((DEPLOY / "images.lock.yaml").read_text())  # type: ignore[no-any-return]


UNFILLED = re.compile(r"REPLACE-|192\.0\.2\.|sha256:0{60}|PLACEHOLDER")


def unfilled_markers(text: str) -> list[str]:
    return sorted(set(UNFILLED.findall(text)))


def lock_unfilled(lock: dict[str, Any]) -> list[str]:
    out = []
    for name, img in lock["images"].items():
        if img["status"] != "published" or "sha256:" + "0" * 60 in img["digest"]:
            out.append(f"images.lock.yaml: {name} is still a placeholder")
    return out


# ---- REQ-021: identifier-free base, no transport in the base, environment values register ------------------------------

BASE_PLACEHOLDER = re.compile(r"REPLACE-[A-Za-z0-9-]+|[a-z0-9.-]+\.invalid\b|sha256:0{64}|\b192\.0\.2\.\d{1,3}(?:/\d+)?")


def check_base_identifier_free(text: str) -> list[str]:
    """The rendered base may only carry documented placeholder forms: REPLACE-* tokens, `.invalid` hosts, an all-zero digest."""
    out = scan_text(text)
    for m in re.finditer(r"\b(?:[a-z0-9-]+\.)+(?:io|com|org|net|dev|local|lan|internal|svc)\b", text):
        if not BASE_PLACEHOLDER.fullmatch(m.group(0)) and not any(m.group(0) == s or m.group(0).endswith("." + s) for s in ("kubernetes.io", "k8s.io", "herdrnetes.io")):
            out.append(f"hostname-like value {m.group(0)!r} is not a documented placeholder")
    for m in IPV4.finditer(text):
        out.append(f"IP literal {m.group(1)} in the base (environment topology belongs in an overlay)")
    for m in re.finditer(r"(?:ghcr\.io|quay\.io|docker\.io|registry\.[a-z0-9.-]+)/[^\s@:]+", text):
        if ".invalid/" not in m.group(0):
            out.append(f"real-looking registry reference {m.group(0)!r}")
    for m in re.finditer(r"sha256:([0-9a-f]{64})", text):
        if set(m.group(1)) != {"0"}:
            out.append("non-placeholder digest in the base")
    return out


def check_base_namespace_free(docs: list[Doc]) -> list[str]:
    return [f"{d['kind']}/{d['metadata']['name']} sets a namespace in the base" for d in docs if "namespace" in d["metadata"]]


def check_base_no_transport(docs: list[Doc], text: str) -> list[str]:
    """Remote access is an optional component; the base carries no transport surface."""
    out = []
    if re.search(r"sshd|\bssh\b|tailscale|tailnet|\b2222\b", text, re.I):
        out.append("ssh, sshd, tailscale or port 2222 mentioned in the base render")
    for d in docs:
        if d["kind"] in ("Ingress", "Route", "Gateway", "HTTPRoute", "TCPRoute"):
            out.append(f"{d['kind']} in the base")
        if d["kind"] == "Service":
            sp = d["spec"]
            if sp.get("type") not in (None, "ClusterIP") or sp.get("clusterIP") != "None" or sp.get("ports"):
                out.append(f"Service {d['metadata']['name']} must be headless with no ports")
        if any("tailscale" in str(k) for k in (d["metadata"].get("annotations") or {})):
            out.append(f"{d['kind']}/{d['metadata']['name']} carries a tailscale annotation")
        if d["kind"] == "StatefulSet":
            for c in all_containers(d):
                if c.get("ports"):
                    out.append(f"container {c['name']} declares ports")
            if [c["name"] for c in all_containers(d)] != ["herdr"]:
                out.append("base pod must hold only the herdr container")
        if d["kind"] == "NetworkPolicy" and (d["spec"].get("ingress") or []):
            out.append(f"NetworkPolicy {d['metadata']['name']} allows ingress in the base")
    return out


# Register of every environment-specific input an overlay supplies (docs/runbooks/deploy.md "Extension points (REQ-021)").
# name -> regex over flattened paths (see flatten()) in which the prod render differs from the base render.
ENV_VALUE_REGISTER: dict[str, re.Pattern[str]] = {
    "namespace": re.compile(r"^(?:Namespace/[^.]+\..*|[A-Za-z]+/[^.]+\.metadata\.namespace)$"),
    "image-repository-and-digest": re.compile(r"^StatefulSet/herdr\.spec\.template\.spec\.containers\[herdr\]\.image$"),
    "storage-class": re.compile(r"^StatefulSet/herdr\.spec\.volumeClaimTemplates\[home\]\.spec\.storageClassName$"),
    "gateway-egress": re.compile(r"^NetworkPolicy/herdr-egress\.spec\.egress\[1\]\..*$"),
    "idp-egress": re.compile(r"^NetworkPolicy/herdr-egress\.spec\.egress\[2\]\..*$"),
    "gateway-registry": re.compile(
        r"^(?:ConfigMap/herdr-gateway-config-[a-z0-9]+\..*"
        r"|StatefulSet/herdr\.spec\.template\.spec\.volumes\[gateway-config\]\.configMap\..*"
        r"|StatefulSet/herdr\.spec\.template\.spec\.containers\[herdr\]\.env\[HN_ATTACH_MTLS_DIR\]\..*)$"),
    "gateway-credential": re.compile(r"^SealedSecret/hn-attach-credential\..*$"),
}


def values_diff(base: list[Doc], overlay: list[Doc]) -> set[str]:
    b, o = flatten_docs(base), flatten_docs(overlay)
    return {k for k in set(b) | set(o) if b.get(k, "<absent>") != o.get(k, "<absent>")}


def classify_values(paths: set[str]) -> tuple[dict[str, set[str]], set[str]]:
    """Map differing paths to register entries; the second result is the paths no entry documents."""
    hit: dict[str, set[str]] = {n: set() for n in ENV_VALUE_REGISTER}
    unknown: set[str] = set()
    for p in paths:
        names = [n for n, rx in ENV_VALUE_REGISTER.items() if rx.match(p)]  # first entry wins (namespace is listed first)
        if names:
            hit[names[0]].add(p)
        else:
            unknown.add(p)
    return hit, unknown
