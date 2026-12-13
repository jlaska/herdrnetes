"""Agent image validator: positive control on the real recipe, negative controls on mutated copies. Offline."""
from __future__ import annotations

import importlib.util
import os
import shutil
import stat
import subprocess
import sys
from pathlib import Path
from types import ModuleType

import pytest

ROOT = Path(__file__).resolve().parents[2]
VALIDATE = ROOT / "platform" / "images" / "agent" / "validate.py"
SCRIPT = ROOT / "platform" / "images" / "agent"


def load() -> ModuleType:
    spec = importlib.util.spec_from_file_location("agent_image_validate", VALIDATE)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    sys.modules["agent_image_validate"] = mod
    spec.loader.exec_module(mod)
    return mod


V = load()


@pytest.fixture
def tree(tmp_path: Path) -> Path:
    shutil.copytree(SCRIPT, tmp_path / "platform/images/agent", ignore=shutil.ignore_patterns("__pycache__"))
    (tmp_path / "platform/profiles").mkdir(parents=True)
    shutil.copy(ROOT / "platform/profiles/inference-claude.yaml", tmp_path / "platform/profiles/")
    return tmp_path


def mutate(tree: Path, rel: str, old: str, new: str) -> None:
    p = tree / rel
    t = p.read_text()
    assert old in t, f"{old!r} not in {rel}"
    p.write_text(t.replace(old, new, 1))


CF = "platform/images/agent/Containerfile"
VE = "platform/images/agent/versions.env"
MS = "platform/images/agent/claude-managed-settings.json"
PR = "platform/profiles/inference-claude.yaml"
HL = "platform/images/agent/hn-launch"


def errors(tree: Path, strict: bool = False) -> str:
    errs, _ = V.validate(tree, strict)
    return "\n".join(errs)


def test_real_recipe_passes_with_placeholder_warnings() -> None:
    errs, warns = V.validate(ROOT)
    assert errs == []
    assert any("base digest" in w for w in warns) and any("APT_SNAPSHOT" in w for w in warns)


def test_strict_refuses_placeholders() -> None:
    errs, _ = V.validate(ROOT, strict=True)
    assert errs and all(e.startswith("strict:") for e in errs)


def test_strict_passes_when_pinned(tree: Path) -> None:
    real = "a1" * 32
    mutate(tree, CF, "0" * 64, real)
    mutate(tree, VE, "sha256:" + "0" * 64, "sha256:" + real)
    mutate(tree, CF, "ARG APT_SNAPSHOT=00000000T000000Z\nARG CLAUDE_VERSION", "ARG APT_SNAPSHOT=20261201T000000Z\nARG CLAUDE_VERSION")
    mutate(tree, VE, "APT_SNAPSHOT=00000000T000000Z", "APT_SNAPSHOT=20261201T000000Z")
    assert errors(tree, strict=True) == ""


def test_cli_exit_codes(tree: Path) -> None:
    py = [sys.executable, "-I", str(VALIDATE)]
    assert subprocess.run([*py, str(tree)], capture_output=True).returncode == 0
    assert subprocess.run([*py, "--strict", str(tree)], capture_output=True).returncode == 1
    assert subprocess.run([*py, "--bogus"], capture_output=True).returncode == 2
    mutate(tree, CF, "chmod 1777 /tmp", "chmod 0777 /tmp")
    assert subprocess.run([*py, str(tree)], capture_output=True).returncode == 1


@pytest.mark.parametrize(("rel", "old", "new", "msg"), [
    (CF, "debian:trixie-slim@sha256:" + "0" * 64, "debian:trixie-slim", "not pinned by @sha256"),
    (CF, "debian:trixie-slim@sha256:" + "0" * 64, "debian:latest", ":latest"),
    (CF, "ARG CLAUDE_VERSION=2.1.323\nARG CLAUDE_SHA256=604d", "ARG CLAUDE_VERSION=2.1.324\nARG CLAUDE_SHA256=604d", "differs from versions.env"),
    (CF, "ARG CLAUDE_SHA256=604d29a6869409106b6a1110bdadcc8b72e8654a5a865d23258f938a696e348e\nARG CODEX_VERSION=\nadd", "ARG CLAUDE_SHA256=abc\nARG CODEX_VERSION=\nadd", "64"),
    (CF, "sha256sum -c -", "true", "sha256sum -c"),
    (CF, "chmod 1777 /tmp", "chmod 0777 /tmp", "sticky"),
    (CF, "useradd -u", "useradd -o -u", "uid/gid"),
    (CF, "COPY platform/sandbox-scripts/hn-probe /usr/local/bin/hn-probe", "", "hn-probe"),
    (CF, "COPY platform/sandbox-scripts/hn-hydrate /usr/local/bin/hn-hydrate", "", "hn-hydrate"),
    (CF, "COPY platform/images/agent/hn-launch /usr/local/bin/hn-launch", "", "hn-launch"),
    (CF, "git ca-certificates;", "ca-certificates;", "git is not installed"),
    (CF, "for b in git sh awk", "for b in awk", "binary git"),
    (CF, "USER ${SANDBOX_UID}:${SANDBOX_GID}", "USER root", "root"),
    (CF, "USER ${SANDBOX_UID}:${SANDBOX_GID}", "USER 1000:1000", "fixed non-root uid"),
    (CF, "for b in git sh awk od", "for b in git sh od", "awk"),
    (CF, "od find sort grep sed wc tr hn-launch", "od sort grep sed wc tr hn-launch", "find"),
    (CF, "sort grep sed wc tr hn-launch", "sort sed wc tr hn-launch", "grep"),  # hn-probe needs grep, sed, wc, tr
    (CF, "sort grep sed wc tr hn-launch", "sort grep wc tr hn-launch", "sed"),
    (CF, "# No ENTRYPOINT or CMD", 'ENTRYPOINT ["x"]\n# No ENTRYPOINT or CMD', "ENTRYPOINT"),
    (CF, 'io.herdrnetes.codex.version="${CODEX_VERSION}" \\\n', "", "codex.version"),
    (CF, "APT_SNAPSHOT is unset or the placeholder", "something else", "refuses an unset"),
    (CF, "snapshot.debian.org/archive/debian/", "deb.debian.org/debian/", "snapshot"),
    (CF, "ENV HOME=/sandbox", "ENV ANTHROPIC_API_KEY=sk-ant-" + "x" * 20, "secret"),
    (CF, "ENV HOME=/sandbox", "ENV MY_TOKEN=abcdef", "credential-like"),
    (CF, "ENV HOME=/sandbox", "# provenance-less mention of exp" + "008d", "lab-specific"),
    (VE, "CLAUDE_SHA256=604d", "CLAUDE_SHA256=zzzz", "CLAUDE_SHA256"),
    (VE, "BASE_DIGEST=sha256:" + "0" * 64, "BASE_DIGEST=latest", "BASE_DIGEST"),
    (VE, "CODEX_VERSION=\n", "CODEX_VERSION=0.1.0\n", "CODEX_SHA256"),
    (MS, '"defaultMode": "default"', '"defaultMode": "bypassPermissions"', "defaultMode"),
    (MS, '"disableBypassPermissionsMode": "disable"', '"disableBypassPermissionsMode": "x"', "bypass"),
    (MS, '"Bash(git credential:*)",', "", "git credential"),
    (MS, '"Bash(*GIT_TRACE*)",', "", "GIT_TRACE"),
    (MS, '"Read(~/.git-credentials)",', "", "git credential files"),
    (MS, '"DISABLE_TELEMETRY": "1"', '"DISABLE_TELEMETRY": "0"', "DISABLE_TELEMETRY"),
    (MS, '"cleanupPeriodDays": 30', '"cleanupPeriodDays": 100000', "cleanupPeriodDays"),
    (MS, '"strictKnownMarketplaces": []', '"strictKnownMarketplaces": [{"x": 1}]', "strictKnownMarketplaces"),
    (MS, "{", "{{", "not valid JSON"),
    (PR, "[ANTHROPIC_API_KEY]", "[ANTHROPIC_API_KEY, CLAUDE_API_KEY]", "one credential env var"),
    (PR, "host: api.anthropic.com", "host: example.invalid", "api.anthropic.com"),
    (PR, "header_name: x-api-key", "header_name: authorization", "x-api-key"),
    (PR, "binaries: [/usr/local/bin/claude]", "binaries: [/usr/local/bin/claude, /bin/sh]", "binaries"),
    (PR, "    required: true", "    required: true\n    value: sk-ant-" + "x" * 20, "secret"),
    (HL, 'say "starting agent mode=$MODE alias=$ALIAS"', 'say "starting $ANTHROPIC_API_KEY"', "credential variable"),
])
def test_negative_controls(tree: Path, rel: str, old: str, new: str, msg: str) -> None:
    mutate(tree, rel, old, new)
    out = errors(tree)
    assert msg in out, out


def test_missing_files_reported(tree: Path) -> None:
    (tree / "platform/images/agent/hn-launch").unlink()
    assert "missing" in errors(tree)
    (tree / PR).unlink()
    assert "missing" in errors(tree)


def test_non_executable_launcher_reported(tree: Path) -> None:
    p = tree / HL
    p.chmod(p.stat().st_mode & ~(stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH))
    assert "not executable" in errors(tree)


def test_secret_in_extra_file_reported(tree: Path) -> None:
    (tree / "platform/images/agent/extra.txt").write_text("token=ghp_" + "A" * 30 + "\n")
    assert "github token" in errors(tree)


def test_provenance_comment_is_exempt(tree: Path) -> None:
    (tree / "platform/images/agent/note.txt").write_text("# provenance: learned from experi" + "ments/x\n")
    assert errors(tree) == ""


# ---------------------------------------------------------------- git credential helper interface
HELPER = SCRIPT / "hn-git-credential"


PLACEHOLDER = "openshell:resolve:" + "env:v1_GIT_TOKEN"


def helper(stdin: str, *args: str, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    e = {"PATH": os.environ["PATH"], **(env or {})}
    return subprocess.run(["sh", str(HELPER), *args], input=stdin, env=e, capture_output=True, text=True)


def test_helper_prints_only_for_github_https_with_env() -> None:
    ph = PLACEHOLDER
    r = helper("protocol=https\nhost=github.com\n\n", "get", env={"HN_GIT_TOKEN": ph})
    assert r.stdout == f"username=x-access-token\npassword={ph}\n" and r.returncode == 0


@pytest.mark.parametrize("stdin", ["protocol=https\nhost=example.org\n\n", "protocol=http\nhost=github.com\n\n", "\n"])
def test_helper_silent_for_other_hosts(stdin: str) -> None:
    assert helper(stdin, "get", env={"HN_GIT_TOKEN": PLACEHOLDER}).stdout == ""


def test_helper_silent_without_variable_and_noop_for_store_erase() -> None:
    gh = "protocol=https\nhost=github.com\n\n"
    assert helper(gh, "get").stdout == ""
    for op in ("store", "erase", ""):
        r = helper(gh + "password=leak\n", op, env={"HN_GIT_TOKEN": "x"})
        assert r.stdout == "" and r.returncode == 0


def test_helper_rejects_hostile_variable_name() -> None:
    r = helper("protocol=https\nhost=github.com\n\n", "get", env={"HN_GIT_CREDENTIAL_ENV": "X;touch /nonexistent-hn", "HN_GIT_TOKEN": PLACEHOLDER})
    assert r.stdout == ""


def test_gitconfig_has_no_credential_material() -> None:
    text = (SCRIPT / "gitconfig").read_text()
    assert "helper = /usr/local/bin/hn-git-credential" in text
    assert "password" not in text.lower() and "token" not in text.lower() and "@" not in text


def test_helper_refuses_raw_github_tokens_without_opt_in() -> None:
    gh = "protocol=https\nhost=github.com\n\n"
    for raw in ("ghp_" + "A" * 36, "github_pat_" + "A" * 30, "ghs_" + "A" * 36, "gho_x", "ghu_x", "ghr_x"):
        assert helper(gh, "get", env={"HN_GIT_TOKEN": raw}).stdout == ""
        assert helper(gh, "get", env={"HN_GIT_TOKEN": raw, "HN_GIT_ALLOW_RAW_TOKEN": "0"}).stdout == ""
        r = helper(gh, "get", env={"HN_GIT_TOKEN": raw, "HN_GIT_ALLOW_RAW_TOKEN": "1"})
        assert r.stdout == f"username=x-access-token\npassword={raw}\n"


def test_helper_allowlist_refuses_every_non_placeholder_without_opt_in() -> None:
    gh = "protocol=https\nhost=github.com\n\n"
    for raw in ("a" * 40, "arbitrary string", "x", "openshell:resolve:" + "env:vX_A", "openshell:resolve:" + "env:v1", "openshell:resolve:" + "env:v1_A b"):
        assert helper(gh, "get", env={"HN_GIT_TOKEN": raw}).stdout == ""
        assert helper(gh, "get", env={"HN_GIT_TOKEN": raw, "HN_GIT_ALLOW_RAW_TOKEN": "0"}).stdout == ""
        r = helper(gh, "get", env={"HN_GIT_TOKEN": raw, "HN_GIT_ALLOW_RAW_TOKEN": "1"})
        assert r.stdout == f"username=x-access-token\npassword={raw}\n"


def test_helper_never_prints_a_value_with_a_line_break_even_with_opt_in() -> None:
    gh = "protocol=https\nhost=github.com\n\n"
    for raw in (PLACEHOLDER + "\npassword=evil", "tok\npassword=evil", "tok\r", PLACEHOLDER + "\n"):
        for opt in ({}, {"HN_GIT_ALLOW_RAW_TOKEN": "1"}):
            assert helper(gh, "get", env={"HN_GIT_TOKEN": raw, **opt}).stdout == ""


def test_helper_placeholder_name_must_be_an_upper_case_env_name() -> None:
    gh = "protocol=https\nhost=github.com\n\n"
    pp = "openshell:resolve:" + "env:v1_"
    for bad in (pp + "_", pp + "git_token", pp + "1X", pp + "A.B", pp + "A-B"):
        assert helper(gh, "get", env={"HN_GIT_TOKEN": bad}).stdout == "", bad
    for good in (pp + "GIT_TOKEN", pp + "GITHUB_TOKEN", pp + "X"):
        assert helper(gh, "get", env={"HN_GIT_TOKEN": good}).stdout == f"username=x-access-token\npassword={good}\n"
