"""Policy: no plaintext secret material under deploy/; SealedSecret templates stay value-free (#119).

scan(root) is exercised against the real tree and, as negative controls, against synthetic trees
that contain each forbidden pattern (built from fragments so this file holds no secret-shaped text).
Multi-document YAML is split on `---`; the Secret data checks apply per document kind, so a
ConfigMap with `data:` is fine.
"""
from __future__ import annotations

import re
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
PEM = re.compile(r"-----BEGIN [A-Z ]*(PRIVATE KEY|CERTIFICATE|SSH)")
JWT = re.compile(r"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.")
TOKENS = re.compile(r"\b(ghp_|gho_|ghs_|ghu_|github_pat_|glpat-|sk-ant-|sk-[A-Za-z0-9]{20}|xox[bpa]-|AKIA[0-9A-Z]{12})")
URL_CRED = re.compile(r"[a-z][a-z0-9+.-]*://[^/\s:@'\"]+:[^/\s@'\"]+@")
DOCKERCFG = re.compile(r"dockerconfigjson|\"auths\"\s*:", re.I)
BLOB = re.compile(r"[A-Za-z0-9+/_-]{40,}={0,2}")
DIGEST = re.compile(r"sha256:[0-9a-f]{64}")
_HEX = re.compile(r"[0-9a-f]{40,128}")
_WORD = re.compile(r"[a-z][a-z0-9]*|[0-9]+")  # lowercase words: random base64 almost never splits this way
_CAMEL = re.compile(r"[A-Za-z][a-z0-9]*(?:[A-Z][a-z0-9]*)*|[0-9]+")  # allowed for a minority of segments (matchLabels)
_PATH_WORDS = frozenset({"run", "etc", "usr", "var", "home", "opt", "tmp", "bin", "lib", "spec", "sbin", "dev", "proc", "mnt",
                         "platform", "deploy", "images", "sshd", "keys", "herdr", "herdrnetes", "ghcr", "build", "key", "ed25519"})


def _benign_blob(tok: str) -> bool:
    """Not a secret: a pure hex digest (git SHA, sha256), or a path-like identifier of 3+ short lowercase words.

    "Path-like" means a leading `/`, or at least one segment from a small dictionary of path words; all-lowercase
    segments alone are not enough. A randomized negative control (below) keeps this honest.
    """
    if _HEX.fullmatch(tok):
        return True
    segs = [x for x in re.split(r"[/_-]+", tok) if x]
    if len(segs) < 3 or not all(len(x) <= 24 and _CAMEL.fullmatch(x) for x in segs):
        return False
    lower = sum(1 for x in segs if _WORD.fullmatch(x))
    if lower * 2 < len(segs):  # at least half of the segments are plain lowercase words or numbers
        return False
    return tok.startswith("/") or any(x in _PATH_WORDS for x in segs)
ASSIGN = re.compile(r"^\s*(?:-\s*)?OPENSHELL_OIDC_CLIENT_SECRET\s*[=:]\s*\S+")
KIND = re.compile(r"""^kind:\s*["']?([A-Za-z]+)["']?\s*(?:#.*)?$""", re.M)
PLAIN_SECRET = re.compile(r"""(?<![A-Za-z])kind["']?\s*:\s*["']?Secret["']?(?![A-Za-z])""")
SECRETGEN = re.compile(r"^\s*secretGenerator:", re.M)
ENVNAME = re.compile(r"""^(\s*)-\s*name:\s*["']?[A-Za-z0-9_.-]*(SECRET|TOKEN|PASSWORD|PASSWD|KEY|CREDENTIAL)[A-Za-z0-9_.-]*["']?\s*$""", re.I)
VALUE = re.compile(r"""^\s*value:\s*(?![\s"']*$)\S""")
PLACEHOLDER = re.compile(r"^REPLACE_WITH_[A-Z_]+$")
GENERATOR_FILES = re.compile(r"^\s*(literals|envs|files):", re.M)


def is_template(rel: str) -> bool:
    return "/sealed-secrets/" in f"/{rel}" and rel.endswith(".template.yaml")


def split_docs(text: str) -> list[tuple[int, str]]:
    """(first line number, text) per YAML document."""
    docs: list[tuple[int, str]] = []
    start = 1
    buf: list[str] = []
    for n, line in enumerate(text.split("\n"), 1):
        if re.match(r"^---\s*$", line):
            docs.append((start, "\n".join(buf)))
            start, buf = n + 1, []
        else:
            buf.append(line)
    docs.append((start, "\n".join(buf)))
    return docs


def scan_doc(rel: str, first: int, doc: str, out: list[str]) -> None:
    m = KIND.search(doc)
    kind = m.group(1) if m else ""
    sealed_real = kind == "SealedSecret" and not is_template(rel)
    if kind == "Secret" or PLAIN_SECRET.search(doc):
        out.append(f"{rel}:{first}: plain kind: Secret under deploy/ (use a SealedSecret)")
    if SECRETGEN.search(doc):
        out.append(f"{rel}:{first}: secretGenerator (generates plaintext Secrets)")
    in_enc, enc_indent = False, 0
    lines = doc.split("\n")
    for i, line in enumerate(lines):
        n = first + i
        stripped = line.strip()
        indent = len(line) - len(line.lstrip())
        if in_enc and stripped and indent <= enc_indent:
            in_enc = False
        if re.match(r"^\s*encryptedData:\s*$", line):
            in_enc, enc_indent = True, indent
            continue
        if kind in ("Secret", "SealedSecret") and re.match(r"^\s*(data|stringData):", line):
            out.append(f"{rel}:{n}: inline {kind} data")
        if in_enc and (sealed_real or not stripped or stripped.startswith("#")):
            continue  # ciphertext of a real SealedSecret is public-safe by design
        if in_enc and is_template(rel):
            val = stripped.split(":", 1)[1].strip() if ":" in stripped else stripped
            if not PLACEHOLDER.match(val):
                out.append(f"{rel}:{n}: template encryptedData is not a REPLACE_WITH_* placeholder")
            continue
        if stripped.startswith("#"):
            continue
        for name, rx in (("PEM material", PEM), ("JWT", JWT), ("token pattern", TOKENS),
                         ("URL with embedded credentials", URL_CRED), ("docker config credentials", DOCKERCFG),
                         ("credential value assignment", ASSIGN)):
            if rx.search(line):
                out.append(f"{rel}:{n}: {name}")
        if any(not _benign_blob(m.group(0)) for m in BLOB.finditer(DIGEST.sub("", line))):
            out.append(f"{rel}:{n}: long base64-like blob")
        e = ENVNAME.match(line)
        if e:  # `- name: SOME_TOKEN` followed by a literal `value:` in the same list item
            for nxt in lines[i + 1:i + 4]:
                if not nxt.strip():
                    continue
                if len(nxt) - len(nxt.lstrip()) <= len(e.group(1)) and nxt.lstrip().startswith("-"):
                    break
                if VALUE.match(nxt):
                    out.append(f"{rel}:{n}: secret-named env var with a literal value")
                    break
        if GENERATOR_FILES.match(line) and kind == "Kustomization" and SECRETGEN.search(doc):
            out.append(f"{rel}:{n}: secretGenerator source")


def scan(root: Path) -> list[str]:
    out: list[str] = []
    base = root / "deploy"
    if not base.is_dir():
        return out
    for p in sorted(base.rglob("*")):
        if not p.is_file() or ".git" in p.relative_to(base).parts:
            continue
        rel = p.relative_to(root).as_posix()
        try:
            text = p.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            out.append(f"{rel}: binary file under deploy/")
            continue
        for first, doc in split_docs(text):
            scan_doc(rel, first, doc, out)
    return out


def test_real_tree_is_clean() -> None:
    assert scan(ROOT) == []


def test_sealed_secret_template_exists_and_is_value_free() -> None:
    d = ROOT / "deploy" / "base" / "sealed-secrets"
    text = (d / "herdr-gateway-credential.sealedsecret.template.yaml").read_text()
    assert "kind: SealedSecret" in text and "env: REPLACE_WITH_KUBESEAL_OUTPUT" in text
    assert not list(d.glob("kustomization*")), "templates must not be wired into a kustomization"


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
    "blob with slashes": "x: " + "Zm9vYmFy/QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo/MDEyMzQ1Njc4OQ" + "\n",
    "plain secret": "apiVersion: v1\nkind: Secret\nmetadata:\n  name: x\n",
    "plain secret with comment": "kind: Secret # note\n",
    "plain secret double-quoted": 'kind: "Secret"\n',
    "plain secret single-quoted": "kind: 'Secret'\n",
    "plain secret in 2nd doc": "kind: ConfigMap\n---\nkind: Secret\n",
    "secret as list item": "kind: List\nitems:\n  - apiVersion: v1\n    kind: Secret\n",
    "secret as dash kind": "items:\n- kind: Secret\n",
    "secret json": '{"apiVersion": "v1", "kind": "Secret", "data": {}}\n',
    "secret json single-line items": '{"items": [{"kind":"Secret"}]}\n',
    "inline data": "kind: Secret\ndata:\n  env: QUJD\n",
    "inline sealed data": "kind: SealedSecret\nstringData:\n  env: x\n",
    "assignment": "OPENSHELL_OIDC_CLIENT_SECRET=abc123\n",
    "assignment list marker": "args:\n  - OPENSHELL_OIDC_CLIENT_SECRET=abc123\n",
    "assignment yaml": "  OPENSHELL_OIDC_CLIENT_SECRET: abc123\n",
    "secretGenerator literals": "secretGenerator:\n  - name: s\n    literals:\n      - a=b\n",
    "secretGenerator envs": "secretGenerator:\n  - name: s\n    envs:\n      - .env\n",
    "secretGenerator files": "secretGenerator:\n  - name: s\n    files:\n      - env\n",
    "env token literal": "env:\n  - name: API_TOKEN\n    value: abc\n",
    "env password quoted literal": 'env:\n  - name: DB_PASSWORD\n    value: "abc"\n',
    "env key literal": "env:\n  - name: SIGNING_KEY\n    value: abc\n",
    "dockerconfigjson": "type: kubernetes.io/dockerconfigjson\n",
    "docker auths": '{"auths": {"r.example": {}}}\n',
    "url credentials": "url: https://user:hunter2@git.example/x.git\n",
}


@pytest.mark.parametrize("name", sorted(CASES))
def test_forbidden_pattern_detected(tmp_path: Path, name: str) -> None:
    assert scan(tree(tmp_path, "base/x.yaml", CASES[name])), name


def test_hidden_directories_under_deploy_are_scanned(tmp_path: Path) -> None:
    assert scan(tree(tmp_path, ".venv/lib/x.yaml", CASES["blob"]))
    assert scan(tree(tmp_path, "node_modules/x.yaml", CASES["blob"]))


OK_CASES = {
    "path, git sha and hyphenated image name": "run: chmod 0600 /run/sshd-keys/keys/ssh_host_ed25519_key\nu: a@" + "3d3c42e5" * 5 + "\nt: ghcr.io/org/some-long-image-name-herdr-sshd:build\n",
    "digest and comment": f"image: reg.example/x@sha256:{'a' * 64}\n# {BLOB40}\n",
    "configmap data": "apiVersion: v1\nkind: ConfigMap\ndata:\n  config.toml: |\n    a = 1\n",
    "configmap in multidoc with sealed": "kind: ConfigMap\ndata:\n  a: b\n---\nkind: SealedSecret\nspec:\n  encryptedData:\n    env: x\n",
    "env from secret ref": "env:\n  - name: API_TOKEN\n    valueFrom:\n      secretKeyRef:\n        name: s\n        key: k\n",
    "env non-secret literal": "env:\n  - name: LOG_LEVEL\n    value: info\n",
    "secret-named env then non-secret literal": "env:\n  - name: API_TOKEN\n    valueFrom:\n      secretKeyRef: {name: s, key: k}\n  - name: LOG_LEVEL\n    value: info\n",
    "configMapGenerator": "configMapGenerator:\n  - name: c\n    literals:\n      - a=b\n",
    "kind SealedSecret json": '{"kind": "SealedSecret"}\n',
    "kind SecretStore-like": "kind: SecretStore\n",
    "url without credentials": "url: https://git.example/x.git\n",
}


@pytest.mark.parametrize("name", sorted(OK_CASES))
def test_no_false_positive(tmp_path: Path, name: str) -> None:
    assert scan(tree(tmp_path, "base/x.yaml", OK_CASES[name])) == [], name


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


def test_random_tokens_are_always_flagged(tmp_path: Path) -> None:
    """The path/digest relaxation must not let random secrets through (seeded, repeated)."""
    import random
    import secrets as _s
    rng = random.Random(1234)
    flagged = 0
    for _ in range(300):
        n = rng.choice([30, 36, 48, 64])
        tok = _s.token_urlsafe(n)
        if rng.random() < 0.5:  # sprinkle path-like separators, as base64 and path-ish secrets both do
            tok = "/".join(tok[i:i + rng.randint(3, 12)] for i in range(0, len(tok), 8))
        if len(tok) < 40:
            continue
        flagged += bool(scan(tree(tmp_path, f"overlays/p/r{flagged}.yaml", f"x: {tok}\n")))
        assert not _benign_blob(max(re.findall(r"[A-Za-z0-9+/_-]{40,}", tok), key=len, default="")), tok
    assert flagged >= 100
