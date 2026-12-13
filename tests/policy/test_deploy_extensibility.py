"""REQ-021 deployment extensibility (#123): the base is an identifier-free, transport-free skeleton, every environment-specific
value is supplied by an overlay, and the set of those values is a documented register."""
from __future__ import annotations

import copy
import importlib.util
import re
from typing import Any

import deploy_policy as P
import pytest

pytestmark = pytest.mark.skipif(P.kubectl_skip_allowed(), reason="kubectl (kustomize) not installed; manifests cannot be rendered")
RUNBOOK = (P.ROOT / "docs" / "runbooks" / "deploy.md").read_text()
SECTION = RUNBOOK[RUNBOOK.index("## Extension points (REQ-021)"):] if "## Extension points (REQ-021)" in RUNBOOK else ""


@pytest.fixture(scope="module")
def base() -> list[dict[str, Any]]:
    return P.render_base()


@pytest.fixture(scope="module")
def base_text() -> str:
    return P.render_base_text()


@pytest.fixture(scope="module")
def prod() -> list[dict[str, Any]]:
    return P.render("prod")


def test_base_renders_alone_with_the_expected_skeleton(base: list[dict[str, Any]]) -> None:
    assert sorted(d["kind"] for d in base) == ["NetworkPolicy", "NetworkPolicy", "Service", "ServiceAccount", "StatefulSet"]
    assert P.check_images(base) == [] or all("sha256:" + "0" * 64 in str(c["image"]) for c in P.all_containers(P.one(base, "StatefulSet")))
    for check in (P.check_no_automount, P.check_pvc_retain, P.check_pod_hardening):
        assert check(base) == []


def test_base_carries_no_cluster_identifiers(base_text: str) -> None:
    assert P.check_base_identifier_free(base_text) == []
    # the shared private-identifier scanner patterns (scripts/scan-private-identifiers.py) find nothing either
    spec = importlib.util.spec_from_file_location("scan_private_identifiers", P.ROOT / "scripts" / "scan-private-identifiers.py")
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    for name, rx in mod.PATTERNS.items():
        assert not rx.search(base_text), name


def test_base_has_no_namespace_storage_class_or_egress_topology(base: list[dict[str, Any]], base_text: str) -> None:
    assert P.check_base_namespace_free(base) == []
    assert "storageClassName" not in base_text
    eg = P.one(base, "NetworkPolicy", "herdr-egress")
    classes, problems = P.egress_classes(eg)
    assert classes == {"dns"} and problems == []


def test_identifier_check_negative_controls(base_text: str) -> None:
    for bad in ("image: ghcr.io/example/app@sha256:" + "0" * 64, "cidr: 192.0.2.10/32", "host: corp." + "internal", "storage: foo.ts" + ".net", "api: evil-k8s" + ".io",
                "image: registry.example.invalid/a@sha256:" + "ab" * 32, "x: user@example.com", "cidr: 8.8.8.8/32", "ns: gw.example.com"):
        assert P.check_base_identifier_free(base_text + "\n" + bad), bad
    docs_ns = P.render_base()
    docs_ns[0]["metadata"]["namespace"] = "herdrnetes"
    assert P.check_base_namespace_free(docs_ns) and P.check_base_namespace_free(P.render_base()) == []
    assert P.check_base_identifier_free(base_text + "\nname: REPLACE-gateway\nimage: registry.example.invalid/a@sha256:" + "0" * 64) == []


def test_base_has_no_remote_access_transport(base: list[dict[str, Any]], base_text: str) -> None:
    assert P.check_base_no_transport(base, base_text) == []


def test_transport_check_negative_controls(base: list[dict[str, Any]], base_text: str) -> None:
    def bad(mutate: Any, extra: str = "") -> list[str]:
        d = copy.deepcopy(base)
        mutate(d)
        return P.check_base_no_transport(d, base_text + extra)

    assert bad(lambda d: P.one(d, "Service")["spec"].update(type="LoadBalancer"))
    assert bad(lambda d: P.one(d, "Service")["spec"].update(type="NodePort"))
    assert bad(lambda d: P.one(d, "Service")["spec"].update(ports=[{"port": 22}]))
    assert bad(lambda d: P.one(d, "Service")["spec"].pop("clusterIP"))
    assert bad(lambda d: P.one(d, "Service")["metadata"].update(annotations={"tailscale.com/expose": "true"}))
    assert bad(lambda d: P.container(P.one(d, "StatefulSet"), "herdr").update(ports=[{"containerPort": 2222}]))
    assert bad(lambda d: P.pod_spec(P.one(d, "StatefulSet"))["containers"].append({"name": "sshd", "image": "x"}))
    assert bad(lambda d: d.append({"kind": "Ingress", "metadata": {"name": "x"}, "spec": {}}))
    assert bad(lambda d: P.one(d, "NetworkPolicy", "herdr-egress")["spec"].update(ingress=[{"ports": [{"port": 2222}]}]))
    assert bad(lambda d: None, "\n# sshd sidecar")


# ---- values register -----------------------------------------------------------------------------------------------------

def test_prod_differs_from_base_only_by_documented_environment_values(base: list[dict[str, Any]], prod: list[dict[str, Any]]) -> None:
    hit, unknown = P.classify_values(P.values_diff(base, prod))
    assert unknown == set(), f"undocumented environment-specific fields: {sorted(unknown)}"
    assert [n for n, paths in hit.items() if not paths] == [], "register entry no overlay sets (stale)"


def test_values_register_negative_controls(base: list[dict[str, Any]], prod: list[dict[str, Any]]) -> None:
    """Adding an environment value without documenting it must fail."""
    def unknown_after(mutate: Any) -> set[str]:
        d = copy.deepcopy(prod)
        mutate(d)
        return P.classify_values(P.values_diff(base, d))[1]

    assert unknown_after(lambda d: P.one(d, "StatefulSet")["spec"].update(replicas=2))
    assert unknown_after(lambda d: P.one(d, "StatefulSet")["metadata"]["labels"].update(team="x"))
    assert unknown_after(lambda d: P.container(P.one(d, "StatefulSet"), "herdr")["env"].append({"name": "NEW_ENV_VALUE", "value": "x"}))
    assert unknown_after(lambda d: P.one(d, "NetworkPolicy", "herdr-egress")["spec"]["egress"].append({"to": [{"ipBlock": {"cidr": "192.0.2.9/32"}}]}))
    assert unknown_after(lambda d: P.one(d, "StatefulSet")["spec"]["volumeClaimTemplates"][0]["spec"]["resources"]["requests"].update(storage="1Gi"))
    # and the control that the unmutated render is clean
    assert unknown_after(lambda d: None) == set()


def test_pvc_template_restated_by_the_overlay_equals_the_base_defaults(base: list[dict[str, Any]], prod: list[dict[str, Any]]) -> None:
    def tmpl(d: list[dict[str, Any]]) -> dict[str, Any]:
        return {k: v for k, v in P.one(d, "StatefulSet")["spec"]["volumeClaimTemplates"][0]["spec"].items() if k != "storageClassName"}

    assert tmpl(base) == tmpl(prod) and tmpl(prod)


def test_overlay_patches_address_resources_by_name_not_list_index() -> None:
    idx = re.compile(r"^\s*path:\s*\S*/\d+(?:/|\s*$)", re.M)
    for f in (P.DEPLOY / "overlays" / "prod").glob("*.y*ml"):
        assert not idx.search(f.read_text()), f"{f.name}: list-index patch path"
    assert idx.search("      - op: replace\n        path: /spec/egress/1/ports/0/port\n")  # negative control
    assert not idx.search("- op: add\n  path: /spec/egress/-\n")


def test_prod_still_passes_the_security_checks_and_keeps_gateway_idp_semantics(prod: list[dict[str, Any]]) -> None:
    for check in (P.check_images, P.check_no_automount, P.check_pvc_retain, P.check_pod_hardening, P.check_network_policy, P.check_no_plaintext_secrets):
        assert check(prod) == []
    classes, problems = P.egress_classes(P.one(prod, "NetworkPolicy", "herdr-egress"))
    assert classes == {"dns", "gateway", "idp"} and problems == []


# ---- documentation -------------------------------------------------------------------------------------------------------

def test_every_register_entry_and_component_is_documented_in_the_runbook() -> None:
    assert SECTION, "docs/runbooks/deploy.md has no 'Extension points (REQ-021)' section"
    for name in P.ENV_VALUE_REGISTER:
        assert f"`{name}`" in SECTION, f"register entry {name} not documented"
    for needle in ("remote-access", "#147", "#141", "ADR-0003", "digest", "Argo CD", "new environment"):
        assert needle in SECTION, needle
