"""Policy: no plaintext secret material under deploy/; SealedSecret templates stay value-free (#119).

scan(root) is exercised against the real tree and, as negative controls, against synthetic trees
that contain each forbidden pattern (built from fragments so this file holds no secret-shaped text).
"""
from __future__ import annotations

import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
SKIP_PARTS = {".git", ".venv", "__pycache__", "node_modules"}
PEM = re.compile(r"-----BEGIN [A-Z ]*(PRIVATE KEY|CERTIFICATE|SSH)")
JWT = re.compile(r"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.")
TOKENS = re.compile(r"\b(ghp_|gho_|ghs_|github_pat_|glpat-|sk-ant-|sk-[A-Za-z0-9]{20}|xox[bp]-|AKIA[0-9A-Z]{12})")
BLOB = re.compile(r"[A-Za-z0-9+/_-]{40,}={0,2}")
DIGEST = re.compile(r"sha256:[0-9a-f]{64}")
SECRET_KEY_LINE = re.compile(r"^\s*OPENSHELL_OIDC_CLIENT_SECRET\s*[=:]\s*(\S+)")
PLACEHOLDER = re.compile(r"^REPLACE_WITH_[A-Z_]+$")


def is_template(rel: str) -> bool:
    return "/sealed-secrets/" in f"/{rel}" and rel.endswith(".template.yaml")


def scan(root: Path) -> list[str]:
    out: list[str] = []
    base = root / "deploy"
    if not base.is_dir():
        return out
    for p in sorted(base.rglob("*")):
        if not p.is_file() or SKIP_PARTS & set(p.parts):
            continue
        rel = p.relative_to(root).as_posix()
        try:
            text = p.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            out.append(f"{rel}: binary file under deploy/")
            continue
        is_sealed = bool(re.search(r"^kind:\s*SealedSecret\s*$", text, re.M))
        in_enc, enc_indent = False, 0
        data_block = False
        for n, line in enumerate(text.splitlines(), 1):
            stripped = line.strip()
            indent = len(line) - len(line.lstrip())
            if in_enc and stripped and indent <= enc_indent:
                in_enc = False
            if re.match(r"^\s*encryptedData:\s*$", line):
                in_enc, enc_indent = True, indent
                continue
            # ciphertext of a real SealedSecret (outside templates) is public-safe by design
            if in_enc and is_sealed and not is_template(rel):
                continue
            if re.match(r"^kind:\s*Secret\s*$", line):
                out.append(f"{rel}:{n}: plain kind: Secret under deploy/ (use a SealedSecret)")
            if re.match(r"^\s*(data|stringData):\s*\S", line):
                out.append(f"{rel}:{n}: inline Secret data")
            data_block = data_block or bool(re.match(r"^\s*(data|stringData):\s*$", line))
            if stripped.startswith("#"):
                continue
            for name, rx in (("PEM material", PEM), ("JWT", JWT), ("token pattern", TOKENS)):
                if rx.search(line):
                    out.append(f"{rel}:{n}: {name}")
            m = SECRET_KEY_LINE.match(line)
            if m:
                out.append(f"{rel}:{n}: credential value assignment")
            scrubbed = DIGEST.sub("", line)
            if in_enc and is_template(rel):
                val = stripped.split(":", 1)[1].strip() if ":" in stripped else stripped
                if not PLACEHOLDER.match(val):
                    out.append(f"{rel}:{n}: template encryptedData is not a REPLACE_WITH_* placeholder")
            elif BLOB.search(scrubbed):
                out.append(f"{rel}:{n}: long base64-like blob")
        if data_block:
            out.append(f"{rel}: data/stringData block")
    return out


def test_real_tree_is_clean() -> None:
    assert scan(ROOT) == []


def test_sealed_secret_template_exists_and_is_value_free() -> None:
    t = ROOT / "deploy" / "base" / "sealed-secrets" / "herdr-gateway-credential.sealedsecret.template.yaml"
    text = t.read_text()
    assert "kind: SealedSecret" in text and "env: REPLACE_WITH_KUBESEAL_OUTPUT" in text
    assert not list((ROOT / "deploy" / "base" / "sealed-secrets").glob("kustomization*")), \
        "templates must not be wired into a kustomization"


# ---- negative controls --------------------------------------------------------------------------

def tree(tmp_path: Path, rel: str, text: str) -> Path:
    f = tmp_path / "deploy" / rel
    f.parent.mkdir(parents=True, exist_ok=True)
    f.write_text(text)
    return tmp_path


BLOB40 = "QUJD" * 12
CASES = {
    "pem": "key: |\n  " + "-----BEGIN " + "PRIVATE KEY-----\n",
    "jwt": "tok: " + "eyJ" + "hbGciOiJIUzI1NiJ9" + "." + "eyJzdWIiOiIxMjM0" + ".sig\n",
    "gh token": "t: " + "ghp" + "_" + "a" * 36 + "\n",
    "anthropic key": "t: " + "sk-" + "ant-" + "a" * 30 + "\n",
    "aws key": "t: " + "AKIA" + "ABCDEFGHIJKLMNOP\n",
    "blob": f"x: {BLOB40}\n",
    "plain secret": "apiVersion: v1\nkind: Secret\nmetadata:\n  name: x\n",
    "inline data": "data:\n  env: QUJD\n",
    "assignment": "OPENSHELL_OIDC_CLIENT_SECRET=abc123\n",
}


@pytest.mark.parametrize("name", sorted(CASES))
def test_forbidden_pattern_detected(tmp_path: Path, name: str) -> None:
    assert scan(tree(tmp_path, "base/x.yaml", CASES[name])), name


def test_digest_and_comments_are_not_false_positives(tmp_path: Path) -> None:
    text = f"image: reg.example/x@sha256:{'a' * 64}\n# {BLOB40}\n"
    assert scan(tree(tmp_path, "base/x.yaml", text)) == []


def tpl(value: str) -> str:
    return ("apiVersion: bitnami.com/v1alpha1\nkind: SealedSecret\nspec:\n  encryptedData:\n"
            f"    env: {value}\n  template:\n    type: Opaque\n")


def test_template_with_placeholder_ok_with_realistic_ciphertext_rejected(tmp_path: Path) -> None:
    rel = "base/sealed-secrets/a.sealedsecret.template.yaml"
    assert scan(tree(tmp_path, rel, tpl("REPLACE_WITH_KUBESEAL_OUTPUT"))) == []
    assert scan(tree(tmp_path, rel, tpl("Ag" + BLOB40 * 5))), "ciphertext-looking value in a template"
    assert scan(tree(tmp_path, rel, tpl("changeme"))), "non-placeholder in a template"
    assert scan(tree(tmp_path, rel, tpl("''"))), "empty-looking value in a template"


def test_real_sealed_secret_ciphertext_allowed_outside_templates_only(tmp_path: Path) -> None:
    assert scan(tree(tmp_path, "overlays/prod/cred.yaml", tpl("Ag" + BLOB40 * 5))) == []
    assert scan(tree(tmp_path, "overlays/prod/other.yaml", "x: " + "Ag" + BLOB40 * 5 + "\n")), \
        "ciphertext is tolerated only inside a SealedSecret's encryptedData"
