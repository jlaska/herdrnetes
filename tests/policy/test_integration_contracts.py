"""Cross-workstream contracts checked in one place (integration): the paths and names that one workstream assumes
about another must agree. Each assertion names both sides, so a drift fails here instead of at the first live run."""
from __future__ import annotations

import re
import sys
from pathlib import Path

import pytest
from hn import config, status

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "platform" / "images" / "agent"))
import validate  # noqa: E402  (the agent-image validator, workstream C)


def text(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def sts_env(name: str) -> str:
    m = re.search(rf"- name: {name}\n\s+value: (\S+)", text("deploy/base/statefulset.yaml"))
    assert m, f"{name} not set in the StatefulSet"
    return m.group(1)


def test_attach_state_dir_agrees_between_deploy_cli_and_attach() -> None:
    assert sts_env("HN_ATTACH_STATE_DIR") == status.ATTACH_STATE_DIR  # D's env == where hn status reads <sandbox>.json
    assert re.search(r'STATE=\$\{HN_ATTACH_STATE_DIR:-' + re.escape(status.ATTACH_STATE_DIR) + r"\}", text("platform/attach/hn-attach"))
    assert '"$STATE/$S.json"' in text("platform/attach/hn-attach")  # E writes <state>/<sandbox>.json


def test_credential_secret_name_path_and_key_agree() -> None:
    sts = text("deploy/base/statefulset.yaml")
    tmpl = text("deploy/base/sealed-secrets/hn-attach-credential.sealedsecret.template.yaml")
    overlay = text("deploy/overlays/prod/sealedsecret-credential.yaml")
    secret = re.search(r"secretName: (\S+)", sts)
    assert secret and secret.group(1) == "hn-attach-credential"
    assert re.search(r"^  name: hn-attach-credential$", tmpl, re.M) and re.search(r"^  name: hn-attach-credential$", overlay, re.M)
    path = sts_env("HN_ATTACH_CRED_FILE")
    assert path == "/var/run/hn-attach/credential/env"  # volume mountPath + key `env`
    assert "mountPath: /var/run/hn-attach/credential" in sts
    assert re.search(r"^\s+env: ", tmpl, re.M) and re.search(r"^\s+env: ", overlay, re.M)
    assert f"CRED=${{HN_ATTACH_CRED_FILE:-{path}}}" in text("platform/attach/hn-attach")


def test_herdr_session_and_log_paths_agree_with_the_image_home() -> None:
    assert status.HERDR_SESSION_PATH == config.DEFAULT_SESSION_PATH == "/home/herdr/.config/herdr/session.json"
    home, xdg = sts_env("HOME"), sts_env("XDG_CONFIG_HOME")
    assert xdg == f"{home}/.config" and status.HERDR_SESSION_PATH.startswith(f"{xdg}/herdr/")
    assert status.HERDR_SERVER_LOG_PATH == f"{xdg}/herdr/herdr-server.log"
    assert "/home/herdr" in text("platform/images/herdr/Containerfile")  # uid-1000 home created by the image


def test_herdr_socket_path_reaches_pane_shells() -> None:
    assert "HERDR_SOCKET_PATH" in text("deploy/components/remote-access/patch-statefulset.yaml")
    assert re.search(r"for var in HERDR_SOCKET_PATH", text("platform/images/herdr/entrypoint.sh"))


def test_herdr_image_copies_the_attach_script_it_runs() -> None:
    assert re.search(r"^COPY platform/attach/hn-attach /usr/local/bin/hn-attach$", text("platform/images/herdr/Containerfile"), re.M)
    assert (ROOT / "platform/attach/hn-attach").is_file()


@pytest.mark.parametrize("tool", ["awk", "od", "find", "sort", "grep", "sed"])
def test_agent_image_has_what_hn_probe_calls(tool: str) -> None:
    assert re.search(rf"\b{tool}\b", text("platform/sandbox-scripts/hn-probe"))  # control: the probe really uses it
    assert tool in validate.REQUIRED_BINARIES


def test_hydrate_marker_first_line_is_what_hn_launch_reads() -> None:
    assert r"printf 'alias=%s\npath=%s\n'" in text("platform/sandbox-scripts/hn-hydrate")
    assert "alias=*) MARK=${MARK#alias=}" in text("platform/images/agent/hn-launch")
