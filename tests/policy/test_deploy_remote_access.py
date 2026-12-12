"""Policy tests for the remote-access component (docs/research/remote-access-options.md section 7, offline subset)."""
from __future__ import annotations

import copy
import os
import re
import shutil
import subprocess
from pathlib import Path
from typing import Any

import deploy_policy as P
import miniyaml
import pytest

COMP = P.DEPLOY / "components" / "remote-access"
SHIM = P.ROOT / "platform" / "images" / "herdr" / "remote" / "herdr-shim"
SSHD_CONFIG = (COMP / "sshd_config").read_text()
SHIM_SOCK = re.search(r"^SOCK=(\S+) # shim:socket-path$", SHIM.read_text(), re.M).group(1)  # type: ignore[union-attr]

needs_kubectl = pytest.mark.skipif(P.kubectl_skip_allowed(), reason="kubectl (kustomize) not installed")


@pytest.fixture(scope="module")
def docs() -> list[dict[str, Any]]:
    return P.render("prod-remote")


def fresh(docs: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return copy.deepcopy(docs)


def sts(d: list[dict[str, Any]]) -> dict[str, Any]:
    return P.one(d, "StatefulSet", "herdr")


@needs_kubectl
def test_component_invariants_hold_and_base_checks_still_pass(docs: list[dict[str, Any]]) -> None:
    assert P.check_remote_access(docs) == []
    for check in (P.check_images, P.check_no_automount, P.check_pvc_retain, P.check_pod_hardening, P.check_network_policy,
                  P.check_no_plaintext_secrets):
        assert check(docs) == [], check.__name__
    assert P.check_namespace(docs, "herdrnetes") == []
    assert P.scan_text(P.render_text("prod-remote")) == []


def test_the_default_overlay_does_not_include_the_component() -> None:
    kust = (P.DEPLOY / "overlays" / "prod" / "kustomization.yaml").read_text()
    assert "components" not in kust and "remote-access" not in kust
    assert "kind: Component" in (COMP / "kustomization.yaml").read_text()


@needs_kubectl
def test_prod_render_has_no_ssh_surface() -> None:
    d = P.render("prod")
    assert [x["metadata"]["name"] for x in P.by_kind(d, "Service")] == ["herdr"]
    assert "sshd" not in [c["name"] for c in P.all_containers(sts(d))]
    assert not P.by_kind(d, "NetworkPolicy")[0]["spec"].get("ingress")


@needs_kubectl
def test_socket_path_agrees_between_pod_sshd_config_and_shim(docs: list[dict[str, Any]]) -> None:
    herdr = P.container(sts(docs), "herdr")
    assert P.env(herdr)["HERDR_SOCKET_PATH"]["value"] == SHIM_SOCK == "/run/herdr-sock/herdr.sock"
    assert P.check_sshd_config(SSHD_CONFIG, SHIM_SOCK) == []


@needs_kubectl
def test_sshd_config_is_carried_into_the_rendered_configmap(docs: list[dict[str, Any]]) -> None:
    cms = [d for d in P.by_kind(docs, "ConfigMap") if d["metadata"]["name"].startswith("herdr-sshd-config-")]
    assert len(cms) == 1, "the sshd ConfigMap must carry a content hash so a config change rolls the pod"
    cm = cms[0]
    assert P.mount(P.container(sts(docs), "sshd"), "sshd-config") is not None
    vol = [v for v in P.pod_spec(sts(docs))["volumes"] if v["name"] == "sshd-config"][0]
    assert vol["configMap"]["name"] == cm["metadata"]["name"]
    assert cm["data"]["sshd_config"].strip() == SSHD_CONFIG.strip()
    assert P.mount(P.container(sts(docs), "sshd"), "sshd-config")["readOnly"] is True


def test_no_name_suffix_hash_opt_out_anywhere() -> None:
    for p in (P.DEPLOY).rglob("kustomization.yaml"):
        assert "disableNameSuffixHash" not in p.read_text(), p


@needs_kubectl
def test_sidecar_and_server_images_share_the_herdr_binary_digest() -> None:
    a = (P.ROOT / "platform/images/herdr/Containerfile").read_text()
    b = (P.ROOT / "platform/images/herdr/remote/Containerfile").read_text()
    sha = re.search(r"^ARG HERDR_SHA256=(\S+)$", a, re.M).group(1)  # type: ignore[union-attr]
    assert f"ARG HERDR_SHA256={sha}" in b
    assert P.parse_lock()["inputs"]["herdr_binary_sha256"] == sha


# ---- negative controls ------------------------------------------------------------------------------------------------

@needs_kubectl
@pytest.mark.parametrize("name,mutate", [
    ("rw socket mount in sidecar", lambda s: P.mount(P.container(s, "sshd"), "herdr-sock").pop("readOnly")),
    ("socket not tmpfs", lambda s: [v for v in P.pod_spec(s)["volumes"] if v["name"] == "herdr-sock"][0]["emptyDir"].pop("medium")),
    ("home PVC mounted in sidecar", lambda s: P.container(s, "sshd")["volumeMounts"].append({"name": "home", "mountPath": "/home/herdr"})),
    ("credential mounted in sidecar", lambda s: P.container(s, "sshd")["volumeMounts"].append(
        {"name": "gateway-credential", "mountPath": "/c", "readOnly": True})),
    ("host key Secret mounted in sidecar", lambda s: P.container(s, "sshd")["volumeMounts"].append(
        {"name": "sshd-secrets", "mountPath": "/k", "readOnly": True})),
    ("sidecar gets gateway env", lambda s: P.container(s, "sshd")["env"].append({"name": "HN_ATTACH_CRED_FILE", "value": "/x"})),
    ("extra port", lambda s: P.container(s, "sshd")["ports"].append({"name": "x", "containerPort": 8080})),
    ("sidecar root", lambda s: P.container(s, "sshd")["securityContext"].__setitem__("runAsUser", 0)),
    ("sidecar writable rootfs", lambda s: P.container(s, "sshd")["securityContext"].__setitem__("readOnlyRootFilesystem", False)),
    ("sidecar privileged", lambda s: P.container(s, "sshd")["securityContext"].__setitem__("privileged", True)),
    ("HERDR_SOCKET_PATH missing in herdr", lambda s: P.container(s, "herdr")["env"].remove(P.env(P.container(s, "herdr"))["HERDR_SOCKET_PATH"])),
    ("socket path outside mount", lambda s: P.env(P.container(s, "herdr"))["HERDR_SOCKET_PATH"].__setitem__("value", "/tmp/h.sock")),
    ("fsGroup policy missing", lambda s: P.pod_spec(s)["securityContext"].pop("fsGroupChangePolicy")),
    ("init copy without 0600", lambda s: P.container(s, "sshd-keys").__setitem__("command", ["/bin/sh", "-c", "cp a b"])),
    ("keys not on tmpfs", lambda s: [v for v in P.pod_spec(s)["volumes"] if v["name"] == "sshd-keys"][0]["emptyDir"].pop("medium")),
    ("sidecar mounts a PVC volume", lambda s: (P.pod_spec(s)["volumes"].append({"name": "pv", "persistentVolumeClaim": {"claimName": "c"}}),
                                               P.container(s, "sshd")["volumeMounts"].append({"name": "pv", "mountPath": "/p"}))),
])
def test_neg_component_mutations_are_caught(docs: list[dict[str, Any]], name: str, mutate: Any) -> None:
    bad = fresh(docs)
    mutate(sts(bad))
    assert P.check_remote_access(bad), name


@needs_kubectl
def test_neg_service_and_network_exposure(docs: list[dict[str, Any]]) -> None:
    for mutate in (
        lambda d: P.one(d, "Service", "herdr-ssh")["spec"].__setitem__("type", "LoadBalancer"),
        lambda d: P.one(d, "Service", "herdr-ssh")["spec"]["ports"].append({"name": "x", "port": 22}),
        lambda d: P.one(d, "NetworkPolicy", "herdr-remote-access-ingress")["spec"]["ingress"][0]["from"][0].pop("podSelector"),
        lambda d: P.one(d, "NetworkPolicy", "herdr-remote-access-ingress")["spec"]["ingress"][0]["ports"].append({"protocol": "TCP", "port": 22}),
        lambda d: P.one(d, "NetworkPolicy", "herdr-remote-access-ingress")["spec"]["ingress"].append({"ports": [{"protocol": "TCP", "port": 2222}]}),
        lambda d: P.one(d, "NetworkPolicy", "herdr-remote-access-ingress")["spec"]["ingress"][0].__setitem__("from", [{"ipBlock": {"cidr": "192.0.2.0/24"}}]),
        lambda d: d.append({"kind": "Ingress", "metadata": {"name": "i"}}),
        lambda d: d.append({"kind": "CustomResourceDefinition", "metadata": {"name": "c"}}),
        lambda d: d.append({"kind": "ClusterRoleBinding", "metadata": {"name": "r"}}),
        lambda d: P.one(d, "SealedSecret", "herdr-ssh")["spec"]["encryptedData"].update({"extra": "PLACEHOLDER"}),
    ):
        bad = fresh(docs)
        mutate(bad)
        assert P.check_remote_access(bad)
    bad = fresh(docs)
    P.one(bad, "SealedSecret", "herdr-ssh")["spec"]["encryptedData"]["authorized_keys"] = "ssh-ed25519 AAAAC3Nza me"
    assert P.check_no_plaintext_secrets(bad)


@pytest.mark.parametrize("name,edit", [
    ("forwarding", lambda t: t.replace("DisableForwarding yes", "DisableForwarding no")),
    ("tcp-only forwarding fix", lambda t: t.replace("DisableForwarding yes\n", "AllowTcpForwarding no\n")),
    ("permit open", lambda t: t.replace("PermitOpen none", "PermitOpen any")),
    ("userrc", lambda t: t.replace("PermitUserRC no", "PermitUserRC yes")),
    ("password", lambda t: t.replace("PasswordAuthentication no", "PasswordAuthentication yes")),
    ("root", lambda t: t.replace("PermitRootLogin no", "PermitRootLogin yes")),
    ("subsystem", lambda t: t + "Subsystem sftp /usr/lib/openssh/sftp-server\n"),
    ("forcecommand", lambda t: t + "ForceCommand /bin/true\n"),
    ("path without shim first", lambda t: t.replace("PATH=/opt/herdr-shim:/usr/bin:/bin", "PATH=/usr/bin:/bin:/opt/herdr-shim")),
    ("writable home", lambda t: t.replace("HOME=/nonexistent", "HOME=/tmp")),
    ("acceptenv", lambda t: t + "AcceptEnv *\n"),
    ("tty", lambda t: t.replace("PermitTTY no", "PermitTTY yes")),
    ("strictmodes silently changed", lambda t: t.replace("StrictModes no", "StrictModes yes")),
    ("two users", lambda t: t.replace("AllowUsers herdr", "AllowUsers herdr root")),
    ("socket mismatch", lambda t: t.replace("HERDR_SOCKET_PATH=/run/herdr-sock/herdr.sock", "HERDR_SOCKET_PATH=/tmp/s")),
])
def test_neg_sshd_config_mutations_are_caught(name: str, edit: Any) -> None:
    assert P.check_sshd_config(edit(SSHD_CONFIG), SHIM_SOCK), name


def test_sshd_config_positive_control_and_local_syntax_check(tmp_path: Path) -> None:
    assert P.check_sshd_config(SSHD_CONFIG, SHIM_SOCK) == []
    sshd, keygen = shutil.which("sshd") or "/usr/sbin/sshd", shutil.which("ssh-keygen")
    if not (os.path.exists(sshd) and keygen):
        pytest.skip("sshd or ssh-keygen not installed")
    key = tmp_path / "host_key"
    subprocess.run([keygen, "-q", "-t", "ed25519", "-N", "", "-f", str(key)], check=True)
    (tmp_path / "authorized_keys").write_text((tmp_path / "host_key.pub").read_text())
    text = SSHD_CONFIG.replace("/run/sshd-keys/keys/ssh_host_ed25519_key", str(key))
    text = text.replace("/run/sshd-keys/keys/authorized_keys", str(tmp_path / "authorized_keys")).replace("/run/sshd/sshd.pid", str(tmp_path / "pid"))
    cfg = tmp_path / "sshd_config"
    cfg.write_text(text)
    r = subprocess.run([sshd, "-t", "-f", str(cfg)], capture_output=True, text=True, check=False)
    if "Missing privilege separation directory" in r.stderr:
        pytest.skip("sshd privilege-separation directory missing on this host")
    assert r.returncode == 0, r.stderr
    # negative control: a broken directive must fail the same check
    cfg.write_text(text + "DisableForwarding maybe\n")
    assert subprocess.run([sshd, "-t", "-f", str(cfg)], capture_output=True, text=True, check=False).returncode != 0


def test_shim_unit_tests_run_from_the_default_suite() -> None:
    import sys

    r = subprocess.run([sys.executable, "-m", "pytest", "-q", "-p", "no:cacheprovider", str(SHIM.parent)], capture_output=True, text=True,
                       cwd=P.ROOT, check=False)
    assert r.returncode == 0, r.stdout[-2000:]
    assert miniyaml  # imported for the shared test path
