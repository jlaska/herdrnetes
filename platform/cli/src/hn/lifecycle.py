"""Lifecycle skeleton: create-argv construction and the shared Context. Real flows land in Wave 1."""

from __future__ import annotations

from dataclasses import dataclass

from .config import Config, check_create_argv, check_ident
from .naming import validate
from .runner import Runner


@dataclass(frozen=True)
class Context:
    cfg: Config
    runner: Runner


def build_create_argv(cfg: Config, name: str, providers: list[str]) -> list[str]:
    """Build the `openshell sandbox create` argv from config only; user input never becomes a raw flag."""
    if cfg.agent_image is None:
        raise ValueError("images.agent is not configured")
    validate(name)
    argv = ["openshell", "sandbox", "create", "--workspace", cfg.workspace, "--name", name, "--from", cfg.agent_image]
    for p in providers:
        check_ident(p, "provider")
        argv += ["--provider", p]
    check_create_argv(cfg, argv)
    return argv
