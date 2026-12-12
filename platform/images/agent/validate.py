#!/usr/bin/env python3
"""Static validator for the agent image recipe (stdlib only; offline; no build, no network).

usage: validate.py [--strict] [ROOT]      ROOT defaults to the repository root.

Asserts: digest-pinned base, apt snapshot pin, exact agent version with sha256 and a verifying build step,
required binaries and installs, fixed uid/gid, /sandbox writable, /tmp sticky bit, labels, settings baseline
(permission mode, telemetry off, catalogue lockdown, credential deny rules), inference profile shape, and that
no secret or experiment-specific name is baked in. Placeholders (all-zero base digest, zero apt snapshot) are
WARNINGS by default and ERRORS under --strict, the release gate used by CI before an owner publishes.
Exit 0 clean, 1 findings, 2 usage.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

AGENT_DIR = "platform/images/agent"
PROFILE = "platform/profiles/inference-claude.yaml"
DIGEST = re.compile(r"@sha256:([0-9a-f]{64})\b")
HEX64 = re.compile(r"^[0-9a-f]{64}$")
SNAP = re.compile(r"^\d{8}T\d{6}Z$")
SECRET_PATTERNS = {
    "anthropic key": re.compile(r"sk-ant-[A-Za-z0-9_-]{8,}"),
    "github token": re.compile(r"\b(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}"),
    "aws key id": re.compile(r"\bAKIA[0-9A-Z]{16}\b"),
    "private key": re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    "bearer literal": re.compile(r"(?i)authorization:\s*bearer\s+[A-Za-z0-9._-]{16,}"),
}
# assembled from parts so this file does not itself contain the forbidden tokens
_EXP = "ex" + "p"
FORBIDDEN_NAMES = re.compile(
    "|".join([_EXP + "00[0-9]", _EXP + "008d", r"\bE1" + "_", r"\bR" + r"UN-?\d", "experi" + "ments/"])
)
SECRETY_ASSIGN = re.compile(r"(?i)^\s*(?:ENV|ARG)\s+\w*(?:KEY|TOKEN|SECRET|PASSWORD)\w*\s*=\s*\S+")
REQUIRED_DENY = ("Bash(git credential:*)", "Bash(*GIT_TRACE*)")
REQUIRED_BINARIES = ("git", "sh", "hn-launch", "hn-probe", "hn-hydrate", "claude")
REQUIRED_LABELS = ("io.herdrnetes.agent-image.version", "io.herdrnetes.claude-code.version",
                   "io.herdrnetes.codex.version")


def parse_env(text: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in text.splitlines():
        if line.strip() and not line.lstrip().startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def join_continuations(text: str) -> list[str]:
    lines: list[str] = []
    buf = ""
    for raw in text.splitlines():
        if raw.lstrip().startswith("#") and not buf:
            lines.append(raw)
            continue
        if raw.rstrip().endswith("\\"):
            buf += raw.rstrip()[:-1] + " "
        else:
            lines.append(buf + raw)
            buf = ""
    if buf:
        lines.append(buf)
    return lines


def validate_containerfile(text: str, env: dict[str, str]) -> tuple[list[str], list[str]]:
    errs: list[str] = []
    warns: list[str] = []
    lines = join_continuations(text)
    instr = [ln for ln in lines if ln.strip() and not ln.lstrip().startswith("#")]
    body = "\n".join(instr)

    stages: set[str] = set()
    froms = 0
    for ln in instr:
        m = re.match(r"(?i)^\s*FROM\s+(?:--\S+\s+)*(\S+)(?:\s+AS\s+(\S+))?\s*$", ln)
        if not m:
            continue
        froms += 1
        img, alias = m.group(1), m.group(2)
        if img not in stages:
            d = DIGEST.search(img)
            if not d:
                errs.append(f"Containerfile: FROM {img} is not pinned by @sha256 digest")
            elif set(d.group(1)) == {"0"}:
                warns.append("Containerfile: base digest is the all-zero placeholder")
            if ":latest" in img:
                errs.append("Containerfile: :latest is not allowed")
        if alias:
            stages.add(alias)
    if froms == 0:
        errs.append("Containerfile: no FROM")

    arg_list = [(m.group(1), m.group(2)) for m in re.finditer(r"(?im)^\s*ARG\s+(\w+)=(\S*)\s*$", body)]
    args = dict(arg_list)
    for key in ("AGENT_IMAGE_VERSION", "CLAUDE_VERSION", "CLAUDE_SHA256", "SANDBOX_UID", "SANDBOX_GID", "APT_SNAPSHOT"):
        if key not in args:
            errs.append(f"Containerfile: ARG {key} has no default")
    for key, val in arg_list:  # every stage's declaration, not only the last
        if key in env and val != env[key]:
            errs.append(f"Containerfile: ARG {key} default differs from versions.env")
        if key == "CLAUDE_SHA256" and not HEX64.match(val):
            errs.append("Containerfile: CLAUDE_SHA256 is not 64 lowercase hex")
        if key == "CLAUDE_VERSION" and not re.match(r"^\d+\.\d+\.\d+$", val):
            errs.append("Containerfile: CLAUDE_VERSION is not an exact x.y.z version")
    if "sha256sum -c" not in body:
        errs.append("Containerfile: no sha256sum -c verification of the agent binary")
    if not re.search(r"(?i)\bADD\s+https://\S*\$\{CLAUDE_VERSION\}\S*", body):
        errs.append("Containerfile: agent binary is not fetched from a version-pinned URL")
    if args.get("CODEX_VERSION") not in (None, "") and not HEX64.match(env.get("CODEX_SHA256", "")):
        errs.append("Containerfile: Codex version set without a sha256 in versions.env")

    snap = args.get("APT_SNAPSHOT", "")
    if "snapshot.debian.org/archive/debian/" not in body:
        errs.append("Containerfile: apt is not pinned to a snapshot.debian.org timestamp")
    if "APT_SNAPSHOT is unset or the placeholder" not in body:
        errs.append("Containerfile: no build step that refuses an unset or placeholder APT_SNAPSHOT")
    if not SNAP.match(snap):
        errs.append("Containerfile: APT_SNAPSHOT is not YYYYMMDDTHHMMSSZ")
    elif snap.startswith("00000000T"):
        warns.append("Containerfile: APT_SNAPSHOT is the placeholder (the build refuses it)")

    for b in REQUIRED_BINARIES:
        if not re.search(rf"command -v|for b in [^;]*\b{re.escape(b)}\b", body) or b not in body:
            errs.append(f"Containerfile: required binary {b} is not asserted")
    if not re.search(r"for b in [^;]*\bgit\b[^;]*\bsh\b", body):
        errs.append("Containerfile: no command -v loop asserting git and sh")
    if not re.search(r"apt-get install[^&;]*\bgit\b", body):
        errs.append("Containerfile: git is not installed")
    for name in ("hn-launch", "hn-probe", "hn-hydrate"):
        if not re.search(rf"(?i)^\s*COPY\s+\S+\s+/usr/local/bin/{name}\s*$", body, re.M):
            errs.append(f"Containerfile: no COPY of {name} to /usr/local/bin")
    if "platform/sandbox-scripts/hn-probe" not in body or "platform/sandbox-scripts/hn-hydrate" not in body:
        errs.append("Containerfile: hn-probe and hn-hydrate must come from platform/sandbox-scripts/")

    if not re.search(r"useradd\s+-u\s+\"?\$\{SANDBOX_UID\}", body) or not re.search(r"groupadd\s+-g\s+\"?\$\{SANDBOX_GID\}", body):
        errs.append("Containerfile: fixed uid/gid not created")
    if not re.search(r"chown -R \"\$\{SANDBOX_UID\}:\$\{SANDBOX_GID\}\" /sandbox", body):
        errs.append("Containerfile: /sandbox is not made writable for the sandbox uid")
    if not re.search(r"chmod 1777 /tmp", body):
        errs.append("Containerfile: /tmp sticky bit (1777) is not set")
    if not re.search(r"(?im)^\s*USER\s+1000:1000\s*$", body) and not re.search(r"(?im)^\s*USER\s+\$\{?SANDBOX_UID", body):
        errs.append("Containerfile: final USER is not the fixed non-root uid")
    last_user = [ln for ln in instr if re.match(r"(?i)^\s*USER\s", ln)]
    if last_user and re.match(r"(?i)^\s*USER\s+(0|root)\s*$", last_user[-1]):
        errs.append("Containerfile: the image ends as root")
    if re.search(r"(?im)^\s*(ENTRYPOINT|CMD)\b", body):
        errs.append("Containerfile: ENTRYPOINT/CMD set; the sandbox create command is hn-launch")
    for lab in REQUIRED_LABELS:
        if lab not in body:
            errs.append(f"Containerfile: label {lab} missing")

    for ln in instr:
        if SECRETY_ASSIGN.match(ln) and "SHA256" not in ln:
            errs.append(f"Containerfile: credential-like ENV/ARG with a value: {ln.strip()[:40]}")
    if re.search(r":latest\b", body):
        errs.append("Containerfile: :latest is not allowed")
    return errs, warns


def validate_settings(text: str) -> list[str]:
    errs: list[str] = []
    try:
        d = json.loads(text)
    except ValueError:
        return ["managed settings: not valid JSON"]
    perms = d.get("permissions", {})
    if perms.get("defaultMode") not in ("default", "plan"):
        errs.append("managed settings: defaultMode must be 'default' or 'plan' (no auto or bypass)")
    if perms.get("disableBypassPermissionsMode") != "disable":
        errs.append("managed settings: bypass permissions mode is not disabled")
    deny = perms.get("deny", [])
    for r in REQUIRED_DENY:
        if r not in deny:
            errs.append(f"managed settings: deny rule {r} missing")
    if not any(r.startswith("Read(") and "git-credentials" in r for r in deny):
        errs.append("managed settings: no Read deny rule for git credential files")
    env = d.get("env", {})
    for v in ("DISABLE_TELEMETRY", "DISABLE_ERROR_REPORTING", "DISABLE_AUTOUPDATER", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"):
        if env.get(v) != "1":
            errs.append(f"managed settings: env {v} is not '1'")
    days = d.get("cleanupPeriodDays")
    if not isinstance(days, int) or isinstance(days, bool) or not 1 <= days <= 90:
        errs.append("managed settings: cleanupPeriodDays must be an integer in 1..90 (transcript retention)")
    if d.get("strictKnownMarketplaces") != []:
        errs.append("managed settings: strictKnownMarketplaces must be [] (catalogue fetch locked down)")
    return errs


def validate_profile(text: str) -> list[str]:
    errs: list[str] = []
    live = [ln for ln in text.splitlines() if ln.strip() and not ln.lstrip().startswith("#")]
    body = "\n".join(live)
    env_vars = re.findall(r"env_vars:\s*\[([^\]]*)\]", body)
    if len(env_vars) != 1 or [x.strip() for x in env_vars[0].split(",")] != ["ANTHROPIC_API_KEY"]:
        errs.append("profile: exactly one credential env var, ANTHROPIC_API_KEY, is required")
    if len(re.findall(r"^\s*-\s*name:", body, re.M)) != 1:
        errs.append("profile: exactly one credential is required")
    if len(re.findall(r"^\s*-?\s*host:", body, re.M)) != 1 or not re.search(r"host:\s*api\.anthropic\.com\b", body):
        errs.append("profile: exactly one endpoint, api.anthropic.com, is required")
    if not re.search(r"port:\s*443\b", body):
        errs.append("profile: endpoint port must be 443")
    if not re.search(r"auth_style:\s*header", body) or not re.search(r"header_name:\s*x-api-key\b", body):
        errs.append("profile: credential must be sent as the x-api-key header")
    if not re.search(r"^binaries:\s*\[/usr/local/bin/claude\]\s*$", body, re.M):
        errs.append("profile: binaries must be exactly [/usr/local/bin/claude]")
    if re.search(r"(?i)\b(value|secret|token|key)\s*:\s*['\"]?\S{12,}", body.replace("api_key", "")):
        errs.append("profile: looks like it carries a credential value")
    return errs


def scan_secrets(rel: str, text: str) -> list[str]:
    errs: list[str] = []
    for n, line in enumerate(text.splitlines(), 1):
        for name, pat in SECRET_PATTERNS.items():
            if pat.search(line):
                errs.append(f"{rel}:{n}: {name} pattern (secret baked in)")
        if FORBIDDEN_NAMES.search(line) and not re.search(r"(?:#|//)\s*provenance:", line):
            errs.append(f"{rel}:{n}: experiment-specific name")
    return errs


def validate_launch(text: str) -> list[str]:
    errs: list[str] = []
    if not text.startswith("#!/bin/sh"):
        errs.append("hn-launch: not a POSIX sh script")
    for n, line in enumerate(text.splitlines(), 1):
        s = line.strip()
        if re.match(r"(echo|printf|say)\b", s) and re.search(r"\$\{?(ANTHROPIC|CLAUDE_CODE_OAUTH|CLAUDE_API)", s) and "| tail" not in s:
            errs.append(f"hn-launch:{n}: expands a credential variable in an output command")
    for tok in ("fresh", "resume", "refuse", "/sandbox/.hn/ready", "HN_READY_TIMEOUT", "--resume"):
        if tok not in text:
            errs.append(f"hn-launch: missing {tok}")
    return errs


def validate(root: Path, strict: bool = False) -> tuple[list[str], list[str]]:
    errs: list[str] = []
    warns: list[str] = []
    d = root / AGENT_DIR
    needed = ("Containerfile", "hn-launch", "hn-git-credential", "gitconfig", "claude-managed-settings.json",
              "claude-settings-seed.json", "versions.env")
    for f in needed:
        if not (d / f).is_file():
            errs.append(f"missing {AGENT_DIR}/{f}")
    if errs:
        return errs, warns
    env = parse_env((d / "versions.env").read_text())
    e, w = validate_containerfile((d / "Containerfile").read_text(), env)
    errs += e
    warns += w
    if not HEX64.match(env.get("CLAUDE_SHA256", "")):
        errs.append("versions.env: CLAUDE_SHA256 is not 64 lowercase hex")
    if env.get("CODEX_VERSION") and not HEX64.match(env.get("CODEX_SHA256", "")):
        errs.append("versions.env: CODEX_VERSION set without CODEX_SHA256")
    if not re.match(r"^sha256:[0-9a-f]{64}$", env.get("BASE_DIGEST", "")):
        errs.append("versions.env: BASE_DIGEST is not sha256:<64 hex>")
    elif set(env["BASE_DIGEST"][7:]) == {"0"}:
        warns.append("versions.env: BASE_DIGEST is the all-zero placeholder")
    if env.get("APT_SNAPSHOT", "").startswith("00000000T"):
        warns.append("versions.env: APT_SNAPSHOT is the placeholder")
    errs += validate_settings((d / "claude-managed-settings.json").read_text())
    errs += validate_launch((d / "hn-launch").read_text())
    for f in ("hn-launch", "hn-git-credential"):
        if not (d / f).stat().st_mode & 0o111:
            errs.append(f"{AGENT_DIR}/{f} is not executable")
    p = root / PROFILE
    if p.is_file():
        errs += validate_profile(p.read_text())
        errs += scan_secrets(PROFILE, p.read_text())
    else:
        errs.append(f"missing {PROFILE}")
    for f in sorted(d.iterdir()):
        if f.is_file() and f.name != "validate.py":
            errs += scan_secrets(f"{AGENT_DIR}/{f.name}", f.read_text())
    if strict:
        errs += [f"strict: {w}" for w in warns]
        warns = []
    return errs, warns


def main(argv: list[str]) -> int:
    strict = "--strict" in argv
    rest = [a for a in argv if a != "--strict"]
    if len(rest) > 1 or any(a.startswith("-") for a in rest):
        print("usage: validate.py [--strict] [ROOT]", file=sys.stderr)
        return 2
    root = Path(rest[0]) if rest else Path(__file__).resolve().parents[3]
    errs, warns = validate(root, strict)
    for w in warns:
        print(f"warning: {w}")
    for e in errs:
        print(f"error: {e}")
    print(f"agent-image-validate: {len(errs)} error(s), {len(warns)} warning(s)" + (" (strict)" if strict else ""))
    return 1 if errs else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
