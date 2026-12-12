"""Configuration (TOML, no secrets). No workspace or namespace default is baked into code."""

from __future__ import annotations

import os
import re
import tomllib
from collections.abc import Mapping, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .naming import PREFIX

DEFAULT_CONFIG_PATH = "~/.config/herdrnetes/config.toml"
DIGEST_RE = re.compile(r"[^\s@:]+(?::\d+)?(?:/[^\s@:]+)*@sha256:[0-9a-f]{64}")
DEFAULT_ALLOWED_FLAGS = ("--workspace", "--name", "--from", "--provider")
# refused unless [create] allow_driver_config = true (#121, #112)
FORBIDDEN_FLAGS = ("--driver-config", "--upload", "--policy", "--expose", "--forward", "--editor")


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


def check_digest(image: str, where: str = "image") -> str:
    if not DIGEST_RE.fullmatch(image):
        raise ConfigError(f"{where}: image must be pinned by digest (name@sha256:<64 hex>), got {image!r}")
    return image


def parse(data: Mapping[str, Any]) -> Config:
    gw = _table(data, "gateway")
    workspace = _str(gw, "workspace", "gateway", True)
    gateway_name = _str(gw, "name", "gateway", True)
    assert workspace is not None and gateway_name is not None
    if workspace == "default":
        raise ConfigError("gateway.workspace must not be 'default' (the CLI silently falls back to it)")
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
        if any(f == b or f.startswith(b + "-") or f.startswith(b + "=") for b in FORBIDDEN_FLAGS) and not allow_dc:
            raise ConfigError(f"create.allowed_flags: {f} requires create.allow_driver_config = true")
    repos: dict[str, RepoConfig] = {}
    for alias, rt in _table(data, "repos").items():
        if not isinstance(rt, dict):
            raise ConfigError(f"repos.{alias} must be a table")
        url = _str(rt, "url", f"repos.{alias}", True)
        assert url is not None
        if not url.startswith("https://"):
            raise ConfigError(f"repos.{alias}.url must be https://")
        repos[alias] = RepoConfig(url, _str(rt, "default_branch", f"repos.{alias}") or "main",
                                  _str(rt, "credential", f"repos.{alias}"))
    delete = _table(data, "delete")
    roots = delete.get("scan_roots", ["/sandbox"])
    if not isinstance(roots, list) or not all(isinstance(r, str) and r.startswith("/") for r in roots):
        raise ConfigError("delete.scan_roots must be a list of absolute paths")
    timeout = delete.get("probe_timeout_s", 60)
    if not isinstance(timeout, int) or isinstance(timeout, bool) or timeout <= 0:
        raise ConfigError("delete.probe_timeout_s must be a positive integer")
    ident = _table(data, "identity")
    return Config(
        gateway_name=gateway_name, workspace=workspace, prefix=prefix, herdr_access=access,
        herdr_target=_str(herdr, "target", "herdr"), herdr_namespace=_str(herdr, "namespace", "herdr"),
        herdr_pod=_str(herdr, "pod", "herdr") or "herdr-0", agent_image=agent,
        inference_provider=_str(providers, "inference", "providers"), repos=repos,
        allowed_flags=tuple(flags_raw), allow_driver_config=allow_dc, scan_roots=tuple(roots),
        probe_timeout_s=timeout, operator_principal=_str(ident, "operator_principal", "identity"),
        herdr_principal=_str(ident, "herdr_principal", "identity"),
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
    """Refuse any create flag not in cfg.allowed_flags (the create-form guard, design 3.4)."""
    allowed = set(cfg.allowed_flags)
    for a in argv:
        if a == "--":
            return
        if a.startswith("--"):
            flag = a.split("=", 1)[0]
            if flag not in allowed:
                raise ConfigError(f"create flag {flag} is not allowed by config")
