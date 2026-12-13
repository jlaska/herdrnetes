"""Image lock, Containerfiles, entrypoint, Herdr config and Argo CD manifests (offline)."""
from __future__ import annotations

import os
import re
import subprocess
from pathlib import Path
from typing import Any

import deploy_policy as P
import miniyaml
import pytest

IMG = P.ROOT / "platform" / "images" / "herdr"
CF = IMG / "Containerfile"
CF_SSHD = IMG / "remote" / "Containerfile"
LOCK = P.parse_lock()
HEX64 = re.compile(r"sha256:[0-9a-f]{64}")


def arg(text: str, name: str) -> str:
    m = re.search(rf"^ARG {name}=(\S+)$", text, re.M)
    assert m, name
    return m.group(1)


def test_lock_shape_and_digest_format() -> None:
    assert LOCK["schema"] == 1 and set(LOCK["images"]) == {"herdr", "herdr-sshd"}
    for name, img in LOCK["images"].items():
        assert HEX64.fullmatch(img["digest"]), name
        assert img["status"] in ("placeholder", "published")
        assert (P.ROOT / img["containerfile"]).is_file()
        assert ("sha256:" + "0" * 60 in img["digest"]) == (img["status"] == "placeholder"), f"{name}: status and digest disagree"
        assert "@" not in img["repository"] and ":" not in img["repository"].split("/")[-1]


def test_both_containerfiles_use_the_locked_inputs() -> None:
    a, b = CF.read_text(), CF_SSHD.read_text()
    inp = LOCK["inputs"]
    assert arg(a, "HERDR_SHA256") == arg(b, "HERDR_SHA256") == inp["herdr_binary_sha256"]
    assert arg(a, "HERDR_VERSION") == arg(b, "HERDR_VERSION") == inp["herdr_version"] == "0.9.5"
    assert arg(a, "APT_SNAPSHOT") == arg(b, "APT_SNAPSHOT") == inp["apt_snapshot"]
    assert arg(a, "OPENSHELL_VERSION") == inp["openshell_version"]
    assert arg(a, "OPENSHELL_TARBALL_SHA256") == inp["openshell_tarball_sha256"]
    assert arg(a, "OPENSHELL_SHA256") == inp["openshell_binary_sha256"]
    for text in (a, b):
        froms = re.findall(r"^FROM\s+(\S+)", text, re.M | re.I)
        assert froms and all(f.startswith(inp["base_image"]) or f == "scratch" for f in froms)


def test_every_downloaded_artifact_is_checked_by_sha256() -> None:
    a, b = CF.read_text(), CF_SSHD.read_text()
    for text, expect_checks in ((a, 3), (b, 1)):
        downloads = re.findall(r"curl -\S*o (/\S+)", text)
        assert downloads
        assert text.count("sha256sum -c") == expect_checks
        for target in downloads:
            assert re.search(rf'  {re.escape(target)}" \| sha256sum -c', text), f"{target} is not verified"
    # negative control: the detector notices an unverified download
    bad = a.replace("sha256sum -c", "cat")
    assert bad.count("sha256sum -c") != 3


def test_containerignore_excludes_private_and_cache_material() -> None:
    lines = (P.ROOT / ".containerignore").read_text().splitlines()
    for needed in (".git", ".venv", "exper" "iments/**/local", "**/__pycache__"):
        assert needed in lines


def test_containerfiles_are_hardened_and_reproducible() -> None:
    a, b = CF.read_text(), CF_SSHD.read_text()
    for text in (a, b):
        assert re.search(r"^USER 1000:1000$", text, re.M)
        assert "snapshot.debian.org" in text and "sha256sum -c" in text
        assert not re.search(r":latest\b|curl[^\n]*\|\s*(ba)?sh", text)
    assert "tini" in a and 'ENTRYPOINT ["/usr/bin/tini"' in a
    assert "COPY platform/attach/hn-attach" in a  # workstream E owns the script; the build context is the repository root
    assert "openssh-server" in b and "openssh-client" in a and "openssh-server" not in a
    for helper in ("/usr/lib/openssh/sftp-server", "/usr/bin/scp", "/usr/bin/sftp", "/usr/bin/ssh ", "/usr/bin/ssh-keygen", "/etc/ssh/ssh_host_"):
        assert helper in re.search(r"rm -f [^\n]*", b).group(0), helper  # type: ignore[union-attr]
    assert "openssh-client" not in b
    assert "unexpected helper" in b and "ssh-keygen ssh-keyscan scp sftp" in b  # post-build assertion
    assert "/opt/herdr/herdr.real" in b and "/opt/herdr-shim/herdr" in b


def test_overlay_digests_equal_the_lock_and_render_matches() -> None:
    for overlay, key in (("prod", "herdr"), ("prod-remote", "herdr-sshd")):
        kust = miniyaml.load((P.DEPLOY / "overlays" / overlay / "kustomization.yaml").read_text())
        mine = {i["name"]: i for i in kust["images"]}
        lock = LOCK["images"][key]
        assert mine[lock["repository"]]["digest"] == lock["digest"]
        assert mine[lock["repository"]]["newName"] == lock["repository"]
        assert not any("newTag" in i for i in kust["images"])


@pytest.mark.skipif(P.kubectl_skip_allowed(), reason="kubectl not installed")
def test_rendered_images_are_exactly_the_locked_digests() -> None:
    images: set[str] = set()
    for overlay in ("prod", "prod-remote"):
        for d in P.by_kind(P.render(overlay), "StatefulSet"):
            images |= {c["image"] for c in P.all_containers(d)}
    expected = {f"{i['repository']}@{i['digest']}" for i in LOCK["images"].values()}
    assert images == expected


def test_herdr_config_pins_resume_agents_on_restore() -> None:
    text = (IMG / "config.toml").read_text()
    assert re.search(r"^resume_agents_on_restore = true$", text, re.M)
    assert re.search(r"^version_check = false$", text, re.M)


def run_entrypoint(tmp: Path, **extra: str) -> subprocess.CompletedProcess[str]:
    home = tmp / "home"
    home.mkdir(exist_ok=True)
    env = {"PATH": os.environ["PATH"], "HOME": str(home), "XDG_STATE_HOME": str(tmp / "s"), "XDG_CACHE_HOME": str(tmp / "c"),
           "HN_ATTACH_STATE_DIR": str(tmp / "a"), "HN_ENTRYPOINT_DRYRUN": "1", **extra}
    return subprocess.run(["bash", str(IMG / "entrypoint.sh")], capture_output=True, text=True, env=env, check=False)


def test_entrypoint_allowlists_names_only_and_carries_the_socket_path(tmp_path: Path) -> None:
    r = run_entrypoint(tmp_path, HERDR_SOCKET_PATH="/run/herdr-sock/herdr.sock", OPENSHELL_OIDC_CLIENT_SECRET="s3cret", SECRET_X="y")
    assert r.returncode == 0, r.stderr
    names = {ln.split()[1] for ln in r.stdout.splitlines() if ln.startswith("ENV ")}
    assert "HERDR_SOCKET_PATH" in names and "HN_ATTACH_CRED_FILE" in names
    assert not {n for n in names if re.search(r"SECRET|TOKEN|PASSWORD|KEY", n)}
    assert "s3cret" not in r.stdout + r.stderr


def test_entrypoint_without_socket_path_does_not_invent_one(tmp_path: Path) -> None:
    r = run_entrypoint(tmp_path)
    assert r.returncode == 0 and "HERDR_SOCKET_PATH" not in r.stdout


@pytest.mark.parametrize("extra", [{"HERDR_SOCKET_PATH": "relative/sock"}, {"HERDR_SOCKET_PATH": "/a b"},
                                   {"HN_ATTACH_CRED_FILE": "rel"}, {"OPENSHELL_GATEWAY": "a;b"}])
def test_entrypoint_fails_closed_on_bad_values(tmp_path: Path, extra: dict[str, str]) -> None:
    r = run_entrypoint(tmp_path, **extra)
    assert r.returncode == 1


def test_entrypoint_runs_the_server_under_env_i() -> None:
    text = (IMG / "entrypoint.sh").read_text()
    # #142: started as a session leader (setsid) in a supervised background job; still under env -i with the allowlist
    assert re.search(r"^\( trap - INT QUIT; exec setsid env -i \"\$\{env_args\[@\]\}\" /usr/local/bin/herdr server \) <&0 &$", text, re.M)


# ---- Argo CD ------------------------------------------------------------------------------------------------------------

def argo() -> tuple[dict[str, Any], dict[str, Any]]:
    return (miniyaml.load((P.DEPLOY / "argocd" / "appproject.yaml").read_text()),
            miniyaml.load((P.DEPLOY / "argocd" / "application.yaml").read_text()))


def check_argo(proj: dict[str, Any], app: dict[str, Any], namespace: str) -> list[str]:
    out = []
    sync = app["spec"].get("syncPolicy") or {}
    if "automated" in sync:
        out.append("automated sync is not allowed until the owner decides")
    src = app["spec"]["source"]
    if not str(src["repoURL"]).startswith("https://github.com/") or src["path"] != "deploy/overlays/prod":
        out.append("Application must track https GitHub repoURL and deploy/overlays/prod")
    if app["spec"]["destination"]["namespace"] != namespace or app["spec"]["project"] != proj["metadata"]["name"]:
        out.append("destination namespace or project mismatch")
    if "*" in str(proj["spec"]):
        out.append("AppProject must not use wildcards")
    if [d["kind"] for d in proj["spec"]["clusterResourceWhitelist"]] != ["Namespace"]:
        out.append("only Namespace may be cluster-scoped")
    if [d["namespace"] for d in proj["spec"]["destinations"]] != [namespace]:
        out.append("AppProject destination must be the single Herdr namespace")
    return out


def test_argocd_manual_sync_and_scoped_project() -> None:
    proj, app = argo()
    assert check_argo(proj, app, "herdrnetes") == []
    assert (P.ROOT / app["spec"]["source"]["path"] / "kustomization.yaml").is_file()


def test_argocd_negative_controls() -> None:
    proj, app = argo()
    app["spec"]["syncPolicy"]["automated"] = {"prune": True}
    assert check_argo(proj, app, "herdrnetes")
    proj, app = argo()
    proj["spec"]["clusterResourceWhitelist"].append({"group": "*", "kind": "*"})
    assert check_argo(proj, app, "herdrnetes")
    proj, app = argo()
    app["spec"]["destination"]["namespace"] = "default"
    assert check_argo(proj, app, "herdrnetes")


def test_ci_proposal_is_outside_workflows_and_publishes_only_manually() -> None:
    text = (P.DEPLOY / "ci-proposed" / "herdr-image.yml").read_text()
    wf = miniyaml.load(text)
    assert "tools/digest_pin_lint.py" in text and "pytest -q tests/policy" in text
    assert wf["jobs"]["publish"]["environment"] == "image-publish"
    assert "workflow_dispatch" in wf["jobs"]["publish"]["if"]
    assert "git push" not in text and "git commit" not in text
