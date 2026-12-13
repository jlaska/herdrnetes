from __future__ import annotations

from pathlib import Path

import coupling_lint
import digest_pin_lint
import pytest

ROOT = Path(__file__).resolve().parents[2]
D = "a" * 64


def put(root: Path, rel: str, text: str) -> None:
    p = root / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text, encoding="utf-8")


def test_real_tree_is_clean() -> None:
    assert coupling_lint.scan(ROOT) == []
    assert digest_pin_lint.scan(ROOT) == []


@pytest.mark.parametrize("line", [
    "see experiments/exp-009/foo", "name = exp008d-x", "x = exp006", "E1_NAME=1", "RUN=1208-1500", "echo ${RUN}",
    "EXP008D", "Exp-009", "exp_009", "exp 009", "exp008", "experiment notes", "the Experiments dir", "stage-d/image",
    "STAGE-D", "x = exp008d", "exp-009a", "E1_X", "a RUN b",
])
def test_coupling_negative_controls(tmp_path: Path, line: str) -> None:
    put(tmp_path, "platform/x/a.sh", line + "\n")
    assert len(coupling_lint.scan(tmp_path)) == 1


def test_coupling_scans_deploy_and_tests(tmp_path: Path) -> None:
    put(tmp_path, "deploy/base/a.yaml", "ns: exp008d\n")
    put(tmp_path, "tests/t.py", "p = 'experiments/x'\n")
    assert len(coupling_lint.scan(tmp_path)) == 2


def test_coupling_allowlist(tmp_path: Path) -> None:
    put(tmp_path, "tests/fixtures/PROVENANCE.md", "experiments/exp-009/x exp008d\n")
    put(tmp_path, "platform/a.sh", "# provenance: copied from experiments/exp-008/stage-d/image/hn-attach @ abc1234\n")
    put(tmp_path, "tests/fixtures/other.md", "experiments/exp-009/x\n")  # only PROVENANCE.md is exempt
    assert [f.split(":")[0] for f in coupling_lint.scan(tmp_path)] == ["tests/fixtures/other.md"]


def test_coupling_word_boundary_and_ok(tmp_path: Path) -> None:
    put(tmp_path, "platform/a.txt", "RUNNING TRUNK run expiry exp1 expand E10\n")
    assert coupling_lint.scan(tmp_path) == []


def test_coupling_provenance_only_on_comment_only_lines(tmp_path: Path) -> None:
    put(tmp_path, "platform/a.sh", "  # provenance: from stage-d @ abc\nx=1  # provenance: exp008d\ncmd exp008d # provenance:\n")
    assert [f.split(":")[1] for f in coupling_lint.scan(tmp_path)] == ["2", "3"]


def test_coupling_containerfile_run_exempt_only_there(tmp_path: Path) -> None:
    put(tmp_path, "platform/images/x/Containerfile", "FROM scratch\nRUN apt-get update\n  RUN true\nCOPY a RUN\n")
    put(tmp_path, "platform/images/x/entry.sh", "RUN apt-get update\n")
    found = coupling_lint.scan(tmp_path)
    assert sorted(f.split(":")[:2] for f in found) == [["platform/images/x/Containerfile", "4"],
                                                         ["platform/images/x/entry.sh", "1"]]


def test_digest_good(tmp_path: Path) -> None:
    put(tmp_path, "platform/images/c/Containerfile", f"FROM docker.example.invalid/base@sha256:{D} AS build\nFROM build\nFROM scratch\n")
    put(tmp_path, "deploy/base/s.yaml", f"spec:\n  containers:\n    - image: r.example.invalid/a@sha256:{D}\n")
    assert digest_pin_lint.scan(tmp_path) == []


@pytest.mark.parametrize(("rel", "text"), [
    ("platform/images/c/Containerfile", "FROM debian:trixie-slim\n"),
    ("platform/images/c/Containerfile", "FROM r.example.invalid/a@sha256:abc\n"),
    ("platform/images/c/Dockerfile", "FROM r.example.invalid/a:latest\n"),
    ("deploy/base/s.yaml", "    image: r.example.invalid/a:1.2\n"),
    ("deploy/base/s.yaml", "    - image: r.example.invalid/a:latest\n"),
    ("deploy/overlays/k.yaml", "images:\n  - name: a\n    newTag: v1\n"),
])
def test_digest_negative_controls(tmp_path: Path, rel: str, text: str) -> None:
    put(tmp_path, rel, text)
    assert digest_pin_lint.scan(tmp_path) != []


def test_digest_extended_forms(tmp_path: Path) -> None:
    put(tmp_path, "deploy/a.yaml.tmpl", f"image: r.example.invalid/a@sha256:{D}\n")
    put(tmp_path, "deploy/b.yaml", f"c: {{image: r.example.invalid/a@sha256:{D}}}\nd:\n  image: >-\n    r.example.invalid/b@sha256:{D}\n")
    put(tmp_path, "deploy/k.yaml", f"images:\n  - name: a\n    newName: r.example.invalid/a\n    digest: sha256:{D}\n")
    put(tmp_path, "platform/images/c/Containerfile",
        f"ARG BASE=docker.example.invalid/base@sha256:{D}\nFROM ${{BASE}}\nFROM $BASE AS b\nFROM b  # @sha256:{D}\n")
    assert digest_pin_lint.scan(tmp_path) == []


@pytest.mark.parametrize(("rel", "text"), [
    ("deploy/a.yaml.tmpl", "image: r.example.invalid/a:1.2\n"),
    ("deploy/b.yaml", "c: {image: r.example.invalid/a:1.2}\n"),
    ("deploy/b.yaml", "d:\n  image: >-\n    r.example.invalid/b:1\n"),
    ("deploy/b.yaml", f"image: r.example.invalid/a  # @sha256:{D}\n"),
    ("deploy/b.yaml", "image:\n"),
    ("deploy/b.yaml", "image: 'r.example.invalid/a:latest'\n"),
    ("platform/images/c/Containerfile", "ARG BASE=debian:trixie\nFROM ${BASE}\n"),
    ("platform/images/c/Containerfile", "FROM ${UNDECLARED}\n"),
    ("platform/images/c/Containerfile", f"FROM debian:trixie  # @sha256:{D}\n"),
])
def test_digest_extended_negative_controls(tmp_path: Path, rel: str, text: str) -> None:
    put(tmp_path, rel, text)
    assert digest_pin_lint.scan(tmp_path) != []


def test_digest_latest_outside_from(tmp_path: Path) -> None:
    put(tmp_path, "platform/images/c/Containerfile", "FROM scratch\nENV IMG=r.example.invalid/x:latest\n")
    assert any(":latest" in f for f in digest_pin_lint.scan(tmp_path))
    put(tmp_path, "deploy/a.yaml", "note: use r.example.invalid/x:latest\n")
    assert any("a.yaml" in f and ":latest" in f for f in digest_pin_lint.scan(tmp_path))


def test_cli_exit_codes(tmp_path: Path) -> None:
    put(tmp_path, "platform/a.sh", "exp008d\n")
    assert coupling_lint.main([str(tmp_path)]) == 1
    assert coupling_lint.main([str(ROOT)]) == 0
    assert digest_pin_lint.main(["a", "b"]) == 2


def test_digest_image_key_anchor(tmp_path: Path) -> None:
    """`image:` inside an identifier or a command (`agent-image:build1`, `podman image inspect`) is not a YAML key."""
    put(tmp_path, "deploy/ci/w.yml",
        "run: podman build -t localhost/agent-image:build1 . && podman image inspect localhost/agent-image:build2\n")
    assert digest_pin_lint.scan(tmp_path) == []
    # positive controls: the real key forms are still checked
    for text in ("image: r.example.invalid/a:1\n", "  - image: r.example.invalid/a:1\n", "c: {image: r.example.invalid/a:1}\n",
                 "c: {x: 1, image: r.example.invalid/a:1}\n"):
        put(tmp_path, "deploy/ci/w.yml", text)
        assert digest_pin_lint.scan(tmp_path) != [], text
