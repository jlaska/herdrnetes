"""Offline policy tests for the production overlay (rendered with `kubectl kustomize`). REQ-002, REQ-005, ADR-0002."""
from __future__ import annotations

import copy
import os
from typing import Any

import deploy_policy as P
import pytest

pytestmark = pytest.mark.skipif(P.kubectl_skip_allowed(), reason="kubectl (kustomize) not installed; manifests cannot be rendered")
CRED = (P.ROOT / "platform" / "contract" / "cred-file.md").read_text()


@pytest.fixture(scope="module")
def docs() -> list[dict[str, Any]]:
    return P.render("prod")


def fresh(docs: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return copy.deepcopy(docs)


def sts(docs: list[dict[str, Any]]) -> dict[str, Any]:
    return P.one(docs, "StatefulSet", "herdr")


ALL_CHECKS = [P.check_images, P.check_no_automount, P.check_pvc_retain, P.check_pod_hardening, P.check_network_policy,
              P.check_no_plaintext_secrets, lambda d: P.check_credential_mounts(d, CRED)]


def test_prod_overlay_passes_every_check(docs: list[dict[str, Any]]) -> None:
    for check in ALL_CHECKS:
        assert check(docs) == []
    assert P.check_namespace(docs, "herdrnetes") == []


def test_expected_resources_only(docs: list[dict[str, Any]]) -> None:
    kinds = sorted(d["kind"] for d in docs)
    assert kinds == sorted(["Namespace", "ServiceAccount", "ConfigMap", "Service", "StatefulSet", "SealedSecret", "NetworkPolicy", "NetworkPolicy"])


def test_namespace_is_an_overlay_value_not_baked_into_the_base() -> None:
    for p in (P.DEPLOY / "base").glob("*.yaml"):
        assert "namespace:" not in p.read_text().replace("namespaceSelector:", ""), p.name
    kust = (P.DEPLOY / "overlays" / "prod" / "kustomization.yaml").read_text()
    ns = [ln for ln in kust.splitlines() if ln.startswith("namespace:")]
    assert len(ns) == 1


def test_namespace_check_has_teeth(docs: list[dict[str, Any]]) -> None:
    assert P.check_namespace(docs, "other")
    bad = fresh(docs)
    P.one(bad, "Service")["metadata"]["namespace"] = "default"
    assert P.check_namespace(bad, "herdrnetes")
    assert P.check_namespace(docs, "exp-test") and P.check_namespace(docs, "default")


# ---- negative controls: each mutation must be caught ------------------------------------------------------------------

def test_neg_tag_or_latest_image(docs: list[dict[str, Any]]) -> None:
    for image in ("ghcr.io/x/y:latest", "ghcr.io/x/y:1.2", "ghcr.io/x/y:1.2@sha256:" + "a" * 64, "ghcr.io/x/y@sha256:abc"):
        bad = fresh(docs)
        P.container(sts(bad), "herdr")["image"] = image
        assert P.check_images(bad), image


def test_neg_automount_true(docs: list[dict[str, Any]]) -> None:
    bad = fresh(docs)
    P.pod_spec(sts(bad))["automountServiceAccountToken"] = True
    assert P.check_no_automount(bad)
    bad = fresh(docs)
    P.one(bad, "ServiceAccount")["automountServiceAccountToken"] = True
    assert P.check_no_automount(bad)
    bad = fresh(docs)
    del P.pod_spec(sts(bad))["automountServiceAccountToken"]
    assert P.check_no_automount(bad)


def test_neg_pvc_retention(docs: list[dict[str, Any]]) -> None:
    for key in ("whenDeleted", "whenScaled"):
        bad = fresh(docs)
        sts(bad)["spec"]["persistentVolumeClaimRetentionPolicy"][key] = "Delete"
        assert P.check_pvc_retain(bad)
    bad = fresh(docs)
    sts(bad)["spec"]["replicas"] = 2
    assert P.check_pvc_retain(bad)


def test_neg_egress_widening(docs: list[dict[str, Any]]) -> None:
    def np(d: list[dict[str, Any]]) -> dict[str, Any]:
        return P.one(d, "NetworkPolicy", "herdr-egress")

    bad = fresh(docs)
    np(bad)["spec"]["egress"].append({"to": [{"ipBlock": {"cidr": "0.0.0.0/0"}}], "ports": [{"protocol": "TCP", "port": 443}]})
    assert P.check_network_policy(bad)
    bad = fresh(docs)
    np(bad)["spec"]["egress"].append({"ports": [{"protocol": "TCP", "port": 22}]})  # no `to`: all destinations
    assert P.check_network_policy(bad)
    bad = fresh(docs)
    np(bad)["spec"]["egress"].append({"to": [{"podSelector": {}}]})
    assert P.check_network_policy(bad)
    bad = fresh(docs)
    np(bad)["spec"]["egress"].pop(2)  # IdP removed: set != {gateway, idp}
    assert P.check_network_policy(bad)
    bad = fresh(docs)
    np(bad)["spec"]["egress"][2]["to"][0]["ipBlock"]["cidr"] = "10.0.0.0/8"
    assert P.check_network_policy(bad)
    bad = fresh(docs)
    np(bad)["spec"]["egress"][2]["to"][0]["ipBlock"]["cidr"] = "192.0.2.0/24"  # a subnet is not a single IdP address
    assert P.check_network_policy(bad)
    bad = fresh(docs)
    np(bad)["spec"]["egress"][1]["ports"].append({"protocol": "TCP", "port": 22})
    assert P.check_network_policy(bad)
    bad = fresh(docs)
    P.one(bad, "NetworkPolicy", "default-deny-all")["spec"]["policyTypes"] = ["Ingress"]
    assert P.check_network_policy(bad)
    bad = fresh(docs)
    bad = [d for d in bad if d["metadata"].get("name") != "default-deny-all"]
    assert P.check_network_policy(bad)


def test_neg_secret_handling(docs: list[dict[str, Any]]) -> None:
    bad = fresh(docs)
    bad.append({"kind": "Secret", "metadata": {"name": "x"}, "data": {"k": "dg=="}})
    assert P.check_no_plaintext_secrets(bad)
    bad = fresh(docs)
    P.one(bad, "SealedSecret")["spec"]["encryptedData"]["env"] = "OPENSHELL_OIDC_CLIENT_SECRET=abc"
    assert P.check_no_plaintext_secrets(bad)
    for needle in ("-----BEGIN OPENSSH PRIVATE KEY-----", "tskey-auth-abc123", "ghp_" + "a" * 30, "10.1.2.3", "me@example.com", "x.tail1234.ts.net"):
        assert P.scan_text(f"value: {needle}"), needle
    assert P.scan_text("cidr: 192.0.2.10/32\nport: 8080") == []


def test_neg_credential_and_hardening(docs: list[dict[str, Any]]) -> None:
    bad = fresh(docs)
    P.mount(P.container(sts(bad), "herdr"), "gateway-credential")["readOnly"] = False
    assert P.check_credential_mounts(bad, CRED)
    bad = fresh(docs)
    P.container(sts(bad), "herdr")["env"].append({"name": "OPENSHELL_OIDC_CLIENT_SECRET", "value": "x"})
    assert P.check_credential_mounts(bad, CRED)
    bad = fresh(docs)
    [v for v in P.pod_spec(sts(bad))["volumes"] if v["name"] == "hn-attach-run"][0]["emptyDir"].pop("medium")
    assert P.check_credential_mounts(bad, CRED)
    for mutate in (
        lambda c: c["securityContext"].__setitem__("privileged", True),
        lambda c: c["securityContext"].__setitem__("readOnlyRootFilesystem", False),
        lambda c: c["securityContext"]["capabilities"].__setitem__("drop", []),
        lambda c: c["securityContext"].__setitem__("allowPrivilegeEscalation", True),
    ):
        bad = fresh(docs)
        mutate(P.container(sts(bad), "herdr"))
        assert P.check_pod_hardening(bad)
    bad = fresh(docs)
    P.pod_spec(sts(bad))["hostNetwork"] = True
    assert P.check_pod_hardening(bad)
    bad = fresh(docs)
    P.pod_spec(sts(bad))["volumes"].append({"name": "h", "hostPath": {"path": "/"}})
    assert P.check_pod_hardening(bad)


def test_no_secret_or_private_identifier_in_rendered_output() -> None:
    assert P.scan_text(P.render_text("prod")) == []


def test_kubectl_is_required_in_ci() -> None:
    if os.environ.get("CI") == "true":
        assert P.have_kubectl(), "CI=true but kubectl is missing: render tests must not be silently skipped"


@pytest.mark.parametrize("overlay", ["prod", "prod-remote"])
def test_release_gate_fails_while_placeholders_remain_and_passes_when_filled(overlay: str) -> None:
    """HN_REQUIRE_FILLED=1 gates both overlays and the lock; =prod gates prod and the Herdr image only."""
    mode = os.environ.get("HN_REQUIRE_FILLED", "")
    text = P.render_text(overlay)
    # the detector itself has teeth: every marker class is recognised, a filled value is not
    for sample in ("x: REPLACE-proxy", "cidr: 192.0.2.10/32", "@sha256:" + "0" * 63 + "1", "k: PLACEHOLDER-sealed-by-owner"):
        assert P.unfilled_markers(sample), sample
    assert P.unfilled_markers("cidr: 198.51.100.7/32 image@sha256:" + "ab" * 32) == []
    if mode == "1" or (mode == "prod" and overlay == "prod"):
        assert P.unfilled_markers(text) == [], "overlay still carries owner placeholders"
        lock = P.parse_lock()
        if mode == "prod":
            lock = {"images": {"herdr": lock["images"]["herdr"]}}
        assert P.lock_unfilled(lock) == []
    else:
        pytest.skip("release gate not requested (set HN_REQUIRE_FILLED=1 or =prod)")


def test_lock_detector_negative_control() -> None:
    lock = P.parse_lock()
    assert P.lock_unfilled(lock) or all(i["status"] == "published" for i in lock["images"].values())
    bad = {"images": {"x": {"status": "published", "digest": "sha256:" + "0" * 63 + "1"}}}
    assert P.lock_unfilled(bad)


def test_neg_pod_identity_and_fsgroup(docs: list[dict[str, Any]]) -> None:
    for key, val in (("runAsUser", 0), ("runAsGroup", 0), ("fsGroup", 2000), ("fsGroupChangePolicy", "Always")):
        bad = fresh(docs)
        P.pod_spec(sts(bad))["securityContext"][key] = val
        assert P.check_pod_hardening(bad), key
    bad = fresh(docs)
    P.pod_spec(sts(bad))["securityContext"].pop("fsGroup")
    assert P.check_pod_hardening(bad)


def test_every_rendered_pod_property_is_stable_across_two_renders() -> None:
    assert P.render_text("prod") == P.render_text("prod")
