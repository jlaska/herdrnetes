"""Sandbox naming: scheme hn-<slug<=8>-<id5>; attach rule ^hn-[a-z0-9-]{1,16}$ (<= 19 chars)."""

from __future__ import annotations

import re
import secrets
from collections.abc import Callable, Collection

PREFIX = "hn"
GATEWAY_NAME_MAX = 19  # FIND-107
SLUG_MAX = 8
ID_LEN = 5
_ALPHABET = "abcdefghijklmnopqrstuvwxyz0123456789"

ATTACH_RE = re.compile(rf"{PREFIX}-[a-z0-9-]{{1,{GATEWAY_NAME_MAX - len(PREFIX) - 1}}}")
SCHEME_RE = re.compile(rf"{PREFIX}-[a-z0-9]{{1,{SLUG_MAX}}}-[a-z0-9]{{{ID_LEN}}}")


class NamingError(ValueError):
    pass


def is_valid_attach_name(name: str) -> bool:
    """The generalized hn-attach rule (also the gateway limit). fullmatch: no trailing newline."""
    return ATTACH_RE.fullmatch(name) is not None


def is_scheme_name(name: str) -> bool:
    return SCHEME_RE.fullmatch(name) is not None


def validate(name: str) -> str:
    if not is_valid_attach_name(name):
        raise NamingError(f"invalid sandbox name {name!r}: must match {ATTACH_RE.pattern} (max {GATEWAY_NAME_MAX} chars)")
    return name


def slugify(alias: str) -> str:
    slug = re.sub(r"[^a-z0-9]", "", alias.lower())[:SLUG_MAX]
    if not slug:
        raise NamingError(f"alias {alias!r} has no [a-z0-9] characters")
    return slug


def generate(alias: str, existing: Collection[str] = (), rand: Callable[[], str] | None = None,
             attempts: int = 20) -> str:
    """hn-<slug>-<id5>, retried against `existing` (sandbox list) on collision."""
    slug = slugify(alias)
    pick = rand or (lambda: "".join(secrets.choice(_ALPHABET) for _ in range(ID_LEN)))
    for _ in range(attempts):
        name = f"{PREFIX}-{slug}-{pick()}"
        if name not in existing:
            return validate(name)
    raise NamingError("could not find an unused sandbox name")
