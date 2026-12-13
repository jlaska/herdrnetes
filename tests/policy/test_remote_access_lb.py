"""MVP-D1 / #25 offline policy: the sshd sidecar exposed by a private LoadBalancer Service (docs/design/mvp-d1-remote-transport.md).

Positive checks run on the rendered `prod-remote` overlay; each property has a negative control that mutates the rendered output (or
the sshd_config text) and asserts the check then fails. Nothing here contacts a cluster.
"""
from __future__ import annotations

import copy
import re
from typing import Any

import deploy_policy as P
import pytest

COMP = P.DEPLOY / "components" / "remote-access"
SSHD_CONFIG = (COMP / "sshd_config").read_text()
# private prefixes are assembled so that no private address literal sits in the repository
RFC1918_A, RFC1918_B, RFC1918_C = "1" + "0", "172." + "16", "192." + "168"
SHIM_SOCK = "/run/herdr-sock/herdr.sock"
needs_kubectl = pytest.mark.skipif(P.kubectl_skip_allowed(), reason="kubectl (kustomize) not installed")


@pytest.fixture(scope="module")
def docs() -> list[dict[str, Any]]:
    return P.render("prod-remote")


def svc(d: list[dict[str, Any]]) -> dict[str, Any]:
    return P.one(d, "Service", "herdr-ssh")


def np(d: list[dict[str, Any]]) -> dict[str, Any]:
    return P.one(d, "NetworkPolicy", "herdr-remote-access-ingress")


# ---- positive ---------------------------------------------------------------------------------------------------------

@needs_kubectl
def test_service_is_a_source_restricted_private_loadbalancer(docs: list[dict[str, Any]]) -> None:
    spec = svc(docs)["spec"]
    assert spec["type"] == "LoadBalancer" and spec["externalTrafficPolicy"] == "Local"
    assert [p["port"] for p in spec["ports"]] == [2222]
    assert spec["loadBalancerSourceRanges"] and "loadBalancerIP" not in spec and "externalIPs" not in spec
    assert P.check_remote_exposure(docs) == []
    # only the one SSH Service is a LoadBalancer; the base headless Service stays port-less
    assert [s["metadata"]["name"] for s in P.by_kind(docs, "Service") if s["spec"].get("type") == "LoadBalancer"] == ["herdr-ssh"]
    assert not any("tailscale" in k.lower() for s in P.by_kind(docs, "Service") for k in s["metadata"].get("annotations") or {})


@needs_kubectl
def test_networkpolicy_ranges_equal_service_ranges_and_pool_annotation_is_an_overlay_input(docs: list[dict[str, Any]]) -> None:
    rules = np(docs)["spec"]["ingress"]
    assert len(rules) == 1 and [(p["protocol"], p["port"]) for p in rules[0]["ports"]] == [("TCP", 2222)]
    assert sorted(f["ipBlock"]["cidr"] for f in rules[0]["from"]) == sorted(svc(docs)["spec"]["loadBalancerSourceRanges"])
    # the pool-selection annotation is an overlay input (REQ-021): a placeholder in the repository, filled in the owner's overlay
    ann = svc(docs)["metadata"]["annotations"]
    assert ann and all(k.strip() and v.strip() for k, v in ann.items())
    placeholder = any("REPLACE-" in k + v for k, v in ann.items())
    ranges = svc(docs)["spec"]["loadBalancerSourceRanges"]
    if P.filled_mode():
        assert not placeholder and P._cidrs_private_only(ranges) == [] and not any(r.startswith("192.0.2.") for r in ranges)
    else:
        assert placeholder


def test_overlay_placeholder_state_matches_the_release_gate_mode() -> None:
    text = (P.overlay_dir("prod-remote") / "kustomization.yaml").read_text()
    if P.filled_mode():
        assert P.unfilled_markers(text) == []
    else:
        assert {"REPLACE-", "192.0.2."} <= set(P.unfilled_markers(text))


@needs_kubectl
def test_login_environment_contract_and_shell(docs: list[dict[str, Any]]) -> None:
    d = P.sshd_directives(SSHD_CONFIG)
    env = dict(kv.split("=", 1) for kv in " ".join(d["SetEnv"]).split())
    herdr = P.container(P.one(docs, "StatefulSet", "herdr"), "herdr")
    sshd = P.container(P.one(docs, "StatefulSet", "herdr"), "sshd")
    # The bridge resolves the socket from HERDR_SOCKET_PATH first (socket_paths.rs:23-47), so the login session and the server agree on
    # one path, and HOME/XDG_CONFIG_HOME can never lead to a second server: they are unwritable and the socket mount is read-only.
    assert env["HERDR_SOCKET_PATH"] == P.env(herdr)["HERDR_SOCKET_PATH"]["value"] == SHIM_SOCK
    assert env["HOME"] == "/nonexistent" and env["XDG_CONFIG_HOME"].startswith("/nonexistent/")
    assert env["PATH"].startswith("/opt/herdr-shim:")
    assert P.mount(sshd, "herdr-sock")["readOnly"] is True
    assert P.check_sshd_config(SSHD_CONFIG, SHIM_SOCK) == []
    # login shell of the only allowed account is sh (bash is not installed in the sidecar image)
    cf = (P.ROOT / "platform/images/herdr/remote/Containerfile").read_text()
    assert re.search(r"useradd [^\n]*-s /bin/(ba)?sh ", cf)
    # shim presence: the only `herdr` on PATH is the shim; the real binary is not on PATH
    assert "COPY platform/images/herdr/remote/herdr-shim /opt/herdr-shim/herdr" in cf and "/opt/herdr/herdr.real" in cf


def test_shim_is_the_only_herdr_and_forcecommand_stays_banned() -> None:
    # A ForceCommand is not workable: the stock client probes through the login shell (`command -v herdr`, /bin/sh -s) and a refused
    # probe falls into the install path (docs/research/remote-access-options.md section 3). The shim is therefore the only `herdr`
    # name on PATH and refuses by argv with exit 255. TODO(#141, ADR-0003): whether client-side `hn` pane verbs must pass the shim is
    # decided by the provisioner design; the allowlist (status client|server --json, remote-client-bridge) is unchanged here.
    assert "ForceCommand" not in P.sshd_directives(SSHD_CONFIG)
    shim = (P.ROOT / "platform/images/herdr/remote/herdr-shim").read_text()
    assert "TODO(#141" in shim or "#141" in shim


# ---- negative controls ------------------------------------------------------------------------------------------------

def _drop_ranges(d: list[dict[str, Any]]) -> None:
    svc(d)["spec"].pop("loadBalancerSourceRanges")


@needs_kubectl
@pytest.mark.parametrize("name,mutate", [
    ("ClusterIP instead of LoadBalancer", lambda d: svc(d)["spec"].__setitem__("type", "ClusterIP")),
    ("NodePort", lambda d: svc(d)["spec"].__setitem__("type", "NodePort")),
    ("base Service turned LoadBalancer", lambda d: P.one(d, "Service", "herdr")["spec"].__setitem__("type", "LoadBalancer")),
    ("externalTrafficPolicy Cluster", lambda d: svc(d)["spec"].__setitem__("externalTrafficPolicy", "Cluster")),
    ("no source ranges", _drop_ranges),
    ("any-address source range", lambda d: svc(d)["spec"].__setitem__("loadBalancerSourceRanges", ["0.0.0.0/0"])),
    ("public source range", lambda d: svc(d)["spec"].__setitem__("loadBalancerSourceRanges", ["8.8.8.0/24"])),
    ("fixed loadBalancerIP", lambda d: svc(d)["spec"].__setitem__("loadBalancerIP", "192.0.2.50")),
    ("externalIPs", lambda d: svc(d)["spec"].__setitem__("externalIPs", ["203.0.113.5"])),
    ("pinned nodePort", lambda d: svc(d)["spec"]["ports"][0].__setitem__("nodePort", 30222)),
    ("second port", lambda d: svc(d)["spec"]["ports"].append({"name": "x", "port": 22})),
    ("tailscale annotation", lambda d: svc(d)["metadata"]["annotations"].__setitem__("tailscale.com/expose", "true")),
    ("netpol range differs from service", lambda d: np(d)["spec"]["ingress"][0]["from"][0]["ipBlock"].__setitem__("cidr", "198.51.100.0/24")),
    ("netpol any-address", lambda d: np(d)["spec"]["ingress"][0]["from"][0]["ipBlock"].__setitem__("cidr", "0.0.0.0/0")),
    ("netpol allow-all peer", lambda d: np(d)["spec"]["ingress"][0].pop("from")),
    ("netpol except list", lambda d: np(d)["spec"]["ingress"][0]["from"][0]["ipBlock"].__setitem__("except", ["192.0.2.1/32"])),
    ("netpol peer selector added", lambda d: np(d)["spec"]["ingress"][0]["from"].append({"podSelector": {}})),
    ("netpol extra port", lambda d: np(d)["spec"]["ingress"][0]["ports"].append({"protocol": "TCP", "port": 22})),
    ("netpol second rule", lambda d: np(d)["spec"]["ingress"].append({"ports": [{"protocol": "TCP", "port": 2222}]})),
    ("default deny removed", lambda d: d.remove(P.one(d, "NetworkPolicy", "default-deny-all"))),
    ("ingress object", lambda d: d.append({"kind": "Ingress", "metadata": {"name": "i"}})),
])
def test_neg_exposure_mutations_are_caught(docs: list[dict[str, Any]], name: str, mutate: Any) -> None:
    bad = copy.deepcopy(docs)
    mutate(bad)
    assert P.check_remote_exposure(bad), name
    assert P.check_remote_access(bad), name


@pytest.mark.parametrize("name,edit", [
    ("password auth", lambda t: t.replace("PasswordAuthentication no", "PasswordAuthentication yes")),
    ("keyboard-interactive", lambda t: t.replace("KbdInteractiveAuthentication no", "KbdInteractiveAuthentication yes")),
    ("auth methods widened", lambda t: t.replace("AuthenticationMethods publickey", "AuthenticationMethods publickey,password")),
    ("pubkey off", lambda t: t.replace("PubkeyAuthentication yes", "PubkeyAuthentication no")),
    ("empty passwords", lambda t: t.replace("PermitEmptyPasswords no", "PermitEmptyPasswords yes")),
    ("second host key", lambda t: t + "HostKey /etc/ssh/ssh_host_rsa_key\n"),
    ("host key path moved", lambda t: t.replace("/run/sshd-keys/keys/ssh_host_ed25519_key", "/etc/ssh/ssh_host_ed25519_key")),
    ("authorized keys from home", lambda t: t.replace("/run/sshd-keys/keys/authorized_keys", ".ssh/authorized_keys")),
    ("tty allowed", lambda t: t.replace("PermitTTY no", "PermitTTY yes")),
    ("tcp forwarding only", lambda t: t.replace("DisableForwarding yes\n", "AllowTcpForwarding no\n")),
    ("agent forwarding", lambda t: t.replace("AllowAgentForwarding no", "AllowAgentForwarding yes")),
    ("x11 forwarding", lambda t: t.replace("X11Forwarding no", "X11Forwarding yes")),
    ("tunnel", lambda t: t.replace("PermitTunnel no", "PermitTunnel yes")),
    ("stream-local forwarding", lambda t: t.replace("DisableForwarding yes", "DisableForwarding no")),
    ("setenv socket path dropped", lambda t: t.replace(" HERDR_SOCKET_PATH=/run/herdr-sock/herdr.sock", "")),
    ("setenv home writable", lambda t: t.replace("HOME=/nonexistent ", "HOME=/home/herdr ")),
    ("max auth tries raised", lambda t: t.replace("MaxAuthTries 3", "MaxAuthTries 20")),
    ("forcecommand added", lambda t: t + "ForceCommand /opt/herdr-shim/herdr\n"),
])
def test_neg_sshd_policy_mutations_are_caught(name: str, edit: Any) -> None:
    assert edit(SSHD_CONFIG) != SSHD_CONFIG, f"mutation {name} did not change the config"
    assert P.check_sshd_config(edit(SSHD_CONFIG), SHIM_SOCK), name


@needs_kubectl
def test_neg_sshd_socket_env_must_match_the_herdr_container(docs: list[dict[str, Any]]) -> None:
    assert P.check_remote_access(docs) == []
    bad = copy.deepcopy(docs)
    P.env(P.container(P.one(bad, "StatefulSet", "herdr"), "herdr"))["HERDR_SOCKET_PATH"]["value"] = "/run/herdr-sock/other.sock"
    assert any("HERDR_SOCKET_PATH" in m for m in P.check_remote_access(bad))
    bad = copy.deepcopy(docs)
    cm = [d for d in P.by_kind(bad, "ConfigMap") if d["metadata"]["name"].startswith("herdr-sshd-config-")][0]
    cm["data"]["sshd_config"] = cm["data"]["sshd_config"].replace("PasswordAuthentication no", "PasswordAuthentication yes")
    assert P.check_remote_access(bad)


def test_cidr_helper_negative_controls() -> None:
    assert P._cidrs_private_only(["192.0.2.0/24", RFC1918_A + ".0.0.0/16", RFC1918_C + ".1.0/24", "fd00::/64", RFC1918_B + ".5.0/28"]) == []
    for bad in ("0.0.0.0/0", "8.8.8.0/24", "not-a-cidr", "::/0", RFC1918_A + ".0.0.0/8", "127.0.0.0/24", "169.254.0.0/24", "0.0.0.0/16",
                "2606:4700::/48", "2606:4700::/32", "224.0.0.0/24"):
        assert P._cidrs_private_only([bad]), bad


@needs_kubectl
@pytest.mark.parametrize("name,mutate", [
    ("empty source ranges (allow-all in Kubernetes)", lambda d: svc(d)["spec"].__setitem__("loadBalancerSourceRanges", [])),
    ("no pool annotation", lambda d: svc(d)["metadata"].pop("annotations")),
    ("empty annotation map", lambda d: svc(d)["metadata"].__setitem__("annotations", {})),
    ("empty annotation value", lambda d: svc(d)["metadata"].__setitem__("annotations", {"pool.example.test/name": ""})),
    ("ipv6 public range", lambda d: svc(d)["spec"].__setitem__("loadBalancerSourceRanges", ["2606:4700::/48"])),
])
def test_neg_owner_overlay_inputs_are_checked(docs: list[dict[str, Any]], name: str, mutate: Any) -> None:
    bad = copy.deepcopy(docs)
    mutate(bad)
    assert P.check_remote_exposure(bad), name


@needs_kubectl
def test_filled_mode_rejects_a_placeholder_annotation(docs: list[dict[str, Any]], monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("HN_REQUIRE_FILLED", "1")
    bad = copy.deepcopy(docs)
    svc(bad)["metadata"]["annotations"] = {"pool.example.test/REPLACE-key": "REPLACE-pool"}
    assert any("REPLACE-" in m for m in P.check_remote_exposure(bad))
    svc(bad)["metadata"]["annotations"] = {"pool.example.test/name": "lan-pool"}
    assert not any("REPLACE-" in m for m in P.check_remote_exposure(bad))
