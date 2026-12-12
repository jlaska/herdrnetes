"""The proposed agent-image workflow publishes nothing without the owner, and uses only reviewed pins. Offline text checks."""
from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WF = (ROOT / "deploy" / "ci-proposed" / "agent-image.yml").read_text()


def job(name: str) -> str:
    m = re.search(rf"^  {name}:\n(.*?)(?=^  \w[\w-]*:\n|\Z)", WF, re.S | re.M)
    assert m, name
    return m.group(1)


def test_only_pr_and_manual_triggers() -> None:
    on = WF.split("\non:\n", 1)[1].split("\npermissions:", 1)[0]
    assert "pull_request:" in on and "workflow_dispatch:" in on
    for bad in ("push:", "schedule:", "pull_request_target:", "workflow_run:"):
        assert bad not in on


def test_default_token_is_read_only_and_only_publish_writes() -> None:
    top = WF.split("\npermissions:\n", 1)[1].split("\n\n", 1)[0]
    assert "contents: read" in top and "packages" not in top
    assert "packages: write" not in job("validate") + job("build")
    assert "packages: write" in job("publish")


def test_publish_is_gated() -> None:
    p = job("publish")
    assert "environment: agent-image-publish" in p and "inputs.publish" in p and "needs: build" in p
    assert "tag exists; never overwritten" in p and ":latest" not in WF


def test_build_gate_is_strict_and_reproducibility_checked() -> None:
    b = job("build")
    assert "validate.py --strict" in b and "not reproducible" in b and "refs/heads/main" in b
    assert "docker push" not in b and "podman push" not in b and "login" not in b


def test_actions_pinned_by_sha() -> None:
    for line in re.findall(r"uses:\s*(\S+)", WF):
        assert re.search(r"@[0-9a-f]{40}$", line), line


def test_token_only_in_the_push_step() -> None:
    assert WF.count("secrets.GITHUB_TOKEN") == 1
    push = WF.split("- name: Push by digest", 1)[1]
    assert "secrets.GITHUB_TOKEN" in push
    assert "secrets.GITHUB_TOKEN" not in WF.split("- name: Push by digest", 1)[0]
