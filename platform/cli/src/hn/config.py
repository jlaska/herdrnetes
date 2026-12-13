"""Configuration (TOML, no secrets). No workspace or namespace default is baked into code."""

from __future__ import annotations

import os
import re
import tomllib
import urllib.parse
from collections.abc import Mapping, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .naming import PREFIX

DEFAULT_CONFIG_PATH = "~/.config/herdrnetes/config.toml"
DIGEST_RE = re.compile(r"[^\s@]+@sha256:[0-9a-f]{64}")
ALIAS_RE = re.compile(r"[a-z0-9][a-z0-9-]{0,31}")  # matches hn-launch valid_alias and hn-hydrate
IDENT_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
TARGET_RE = re.compile(r"(?:[A-Za-z0-9._-]+@)?[A-Za-z0-9][A-Za-z0-9._-]*")
DEFAULT_SESSION_PATH = "/home/herdr/.config/herdr/session.json"  # assumed location; verify on the first live run
DEFAULT_AUDIT_LOG = "~/.local/state/herdrnetes/delete-audit.log"
DEFAULT_ALLOWED_FLAGS = ("--workspace", "--name", "--from", "--provider")
# refused unless [create] allow_driver_config = true (#121, #112)
FORBIDDEN_FLAGS = ("--driver-config", "--upload", "--policy", "--expose", "--forward", "--editor")
# allowed_flags may only name flags from this set (exact match: no abbreviations, no suffix forms)
KNOWN_CREATE_FLAGS = frozenset(DEFAULT_ALLOWED_FLAGS) | frozenset(FORBIDDEN_FLAGS)


class ConfigError(ValueError):
    pass


@dataclass(frozen=True)
class RepoConfig:
    url: str
    default_branch: str = "main"
    credential: str | None = None


@dataclass(frozen=True)
class Config:
    gateway_name: str
    workspace: str
    prefix: str = PREFIX
    herdr_access: str = "kubectl"
    herdr_target: str | None = None
    herdr_namespace: str | None = None
    herdr_pod: str = "herdr-0"
    agent_image: str | None = None
    inference_provider: str | None = None
    repos: Mapping[str, RepoConfig] = field(default_factory=dict)
    allowed_flags: tuple[str, ...] = DEFAULT_ALLOWED_FLAGS
    allow_driver_config: bool = False
    scan_roots: tuple[str, ...] = ("/sandbox",)
    probe_timeout_s: int = 60
    operator_principal: str | None = None
    herdr_principal: str | None = None
    principal_argv: tuple[str, ...] = ()
    herdr_session_path: str = DEFAULT_SESSION_PATH
    ready_timeout_s: int = 300
    ready_poll_s: int = 2
    audit_log: str = DEFAULT_AUDIT_LOG
    git_user_name: str | None = None  # [git] identity for hn-hydrate; the email must be a GitHub noreply address
    git_user_email: str | None = None
    credential_file: str | None = None  # optional: the hn-attach credential file, if visible to hn (workspace cross-check)


NOREPLY_RE = re.compile(r"(?:[0-9]+\+)?[A-Za-z0-9][A-Za-z0-9-]*@users\.noreply\.github\.com")
_GIT_NAME_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9 ._-]{0,63}")


def _table(d: Mapping[str, Any], key: str) -> Mapping[str, Any]:
    v = d.get(key, {})
    if not isinstance(v, dict):
        raise ConfigError(f"[{key}] must be a table")
    return v


def _str(t: Mapping[str, Any], key: str, where: str, required: bool = False) -> str | None:
    v = t.get(key)
    if v is None:
        if required:
            raise ConfigError(f"{where}.{key} is required")
        return None
    if not isinstance(v, str) or not v:
        raise ConfigError(f"{where}.{key} must be a non-empty string")
    return v


def check_ident(value: str, where: str, pattern: re.Pattern[str] = IDENT_RE) -> str:
    if pattern.fullmatch(value) is None:
        raise ConfigError(f"{where}: {value!r} is not a valid identifier ({pattern.pattern})")
    return value


def check_https_url(url: str, where: str) -> str:
    try:
        u = urllib.parse.urlsplit(url)
        host, user, pw = u.hostname, u.username, u.password
    except ValueError as e:
        raise ConfigError(f"{where}: not a valid URL: {e}") from e
    if (u.scheme != "https" or not host or user is not None or pw is not None or "@" in u.netloc
            or any(c.isspace() or ord(c) < 32 for c in url)):
        raise ConfigError(f"{where}: must be an https:// URL without credentials, got {url!r}")
    return url


def check_digest(image: str, where: str = "image") -> str:
    if not DIGEST_RE.fullmatch(image):
        raise ConfigError(f"{where}: image must be pinned by digest (name@sha256:<64 hex>), got {image!r}")
    return image


def parse(data: Mapping[str, Any]) -> Config:
    gw = _table(data, "gateway")
    workspace = _str(gw, "workspace", "gateway", True)
    gateway_name = _str(gw, "name", "gateway", True)
    assert workspace is not None and gateway_name is not None
    if workspace.strip().lower() == "default":
        raise ConfigError("gateway.workspace must not be 'default' (the CLI silently falls back to it)")
    check_ident(workspace, "gateway.workspace")
    check_ident(gateway_name, "gateway.name")
    naming = _table(data, "naming")
    prefix = _str(naming, "prefix", "naming") or PREFIX
    if prefix != PREFIX:
        raise ConfigError(f"naming.prefix must be {PREFIX!r} in this version")
    herdr = _table(data, "herdr")
    access = _str(herdr, "access", "herdr") or "kubectl"
    if access not in ("remote", "kubectl"):
        raise ConfigError("herdr.access must be 'remote' or 'kubectl'")
    images = _table(data, "images")
    agent = _str(images, "agent", "images")
    if agent is not None:
        check_digest(agent, "images.agent")
    providers = _table(data, "providers")
    create = _table(data, "create")
    allow_dc = create.get("allow_driver_config", False)
    if not isinstance(allow_dc, bool):
        raise ConfigError("create.allow_driver_config must be a boolean")
    flags_raw = create.get("allowed_flags", list(DEFAULT_ALLOWED_FLAGS))
    if not isinstance(flags_raw, list) or not all(isinstance(f, str) and f.startswith("--") for f in flags_raw):
        raise ConfigError("create.allowed_flags must be a list of long flags")
    for f in flags_raw:
        if f not in KNOWN_CREATE_FLAGS:
            raise ConfigError(f"create.allowed_flags: unknown create flag {f!r}")
        if f in FORBIDDEN_FLAGS and not allow_dc:
            raise ConfigError(f"create.allowed_flags: {f} requires create.allow_driver_config = true")
    repos: dict[str, RepoConfig] = {}
    for alias, rt in _table(data, "repos").items():
        if not isinstance(rt, dict):
            raise ConfigError(f"repos.{alias} must be a table")
        url = _str(rt, "url", f"repos.{alias}", True)
        assert url is not None
        check_ident(alias, f"repos.{alias}", ALIAS_RE)
        check_https_url(url, f"repos.{alias}.url")
        cred = _str(rt, "credential", f"repos.{alias}")
        if cred is not None:
            check_ident(cred, f"repos.{alias}.credential")
        repos[alias] = RepoConfig(url, _str(rt, "default_branch", f"repos.{alias}") or "main", cred)
    delete = _table(data, "delete")
    roots = delete.get("scan_roots", ["/sandbox"])
    if not isinstance(roots, list) or not all(isinstance(r, str) and r.startswith("/") for r in roots):
        raise ConfigError("delete.scan_roots must be a list of absolute paths")
    timeout = delete.get("probe_timeout_s", 60)
    if not isinstance(timeout, int) or isinstance(timeout, bool) or timeout <= 0:
        raise ConfigError("delete.probe_timeout_s must be a positive integer")
    ident = _table(data, "identity")
    h_target, h_ns, h_pod = _str(herdr, "target", "herdr"), _str(herdr, "namespace", "herdr"), _str(herdr, "pod", "herdr")
    inference = _str(providers, "inference", "providers")
    if h_target is not None:
        check_ident(h_target, "herdr.target", TARGET_RE)
    if h_ns is not None:
        check_ident(h_ns, "herdr.namespace")
    if h_pod is not None:
        check_ident(h_pod, "herdr.pod")
    if inference is not None:
        check_ident(inference, "providers.inference")
    if ident and not _str(ident, "operator_principal", "identity"):
        raise ConfigError("identity.operator_principal is required when [identity] is present (positive allowlist)")
    if ident.get("operator_principal") and ident.get("operator_principal") == ident.get("herdr_principal"):
        raise ConfigError("identity.operator_principal must differ from identity.herdr_principal")
    pargv = ident.get("principal_argv", [])
    if not isinstance(pargv, list) or not all(isinstance(a, str) and a for a in pargv):
        raise ConfigError("identity.principal_argv must be a list of non-empty strings")
    sess = _str(herdr, "session_path", "herdr") or DEFAULT_SESSION_PATH
    if not sess.startswith("/") or not re.fullmatch(r"[A-Za-z0-9_./-]+", sess):
        raise ConfigError("herdr.session_path must be an absolute path of [A-Za-z0-9_./-]")
    git = _table(data, "git")
    unknown_git = sorted(set(git) - {"user_name", "user_email"})
    if unknown_git:
        raise ConfigError(f"[git]: unknown key(s) {', '.join(unknown_git)}")
    g_name, g_email = _str(git, "user_name", "git"), _str(git, "user_email", "git")
    if (g_name is None) != (g_email is None):
        raise ConfigError("[git] user_name and user_email must be set together")
    if g_name is not None and not _GIT_NAME_RE.fullmatch(g_name):
        raise ConfigError("git.user_name must be 1-64 characters of letters, digits, space, '.', '_' or '-'")
    if g_email is not None and not NOREPLY_RE.fullmatch(g_email):
        raise ConfigError("git.user_email must be a GitHub noreply address (<id>+<login>@users.noreply.github.com)")
    audit = _str(delete, "audit_log", "delete") or DEFAULT_AUDIT_LOG
    rt = create.get("ready_timeout_s", 300)
    rp = create.get("ready_poll_s", 2)
    for key, val in (("ready_timeout_s", rt), ("ready_poll_s", rp)):
        if not isinstance(val, int) or isinstance(val, bool) or val <= 0:
            raise ConfigError(f"create.{key} must be a positive integer")
    return Config(
        gateway_name=gateway_name, workspace=workspace, prefix=prefix, herdr_access=access,
        herdr_target=h_target, herdr_namespace=h_ns,
        herdr_pod=h_pod or "herdr-0", agent_image=agent,
        inference_provider=inference, repos=repos,
        allowed_flags=tuple(flags_raw), allow_driver_config=allow_dc, scan_roots=tuple(roots),
        probe_timeout_s=timeout, operator_principal=_str(ident, "operator_principal", "identity"),
        herdr_principal=_str(ident, "herdr_principal", "identity"),
        git_user_name=g_name, git_user_email=g_email,
        credential_file=_str(gw, "credential_file", "gateway"), principal_argv=tuple(pargv), herdr_session_path=sess, ready_timeout_s=rt, ready_poll_s=rp, audit_log=audit,
    )


def load(path: str | os.PathLike[str] | None = None, env: Mapping[str, str] | None = None) -> Config:
    e = os.environ if env is None else env
    p = Path(os.path.expanduser(str(path or e.get("HN_CONFIG") or DEFAULT_CONFIG_PATH)))
    try:
        with p.open("rb") as f:
            data = tomllib.load(f)
    except FileNotFoundError as ex:
        raise ConfigError(f"config file not found: {p}") from ex
    except tomllib.TOMLDecodeError as ex:
        raise ConfigError(f"config file {p} is not valid TOML: {ex}") from ex
    return parse(data)


def check_create_argv(cfg: Config, argv: Sequence[str]) -> None:
    """Refuse any option token not in cfg.allowed_flags (the create-form guard, design 3.4).

    Every token starting with `-` before `--` must be an allowed long flag (`--flag` or `--flag=value`);
    short flags and anything unknown are refused. Values that start with `-` are refused too.
    """
    allowed = set(cfg.allowed_flags)
    for a in argv:
        if a == "--":
            return
        if a.startswith("-"):
            flag = a.split("=", 1)[0]
            if flag not in allowed:
                raise ConfigError(f"create flag {flag} is not allowed by config")
