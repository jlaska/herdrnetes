from __future__ import annotations

import pytest
from helpers import CONTRACT
from hn import naming


def rows() -> list[tuple[str, bool, bool]]:
    out = []
    for line in (CONTRACT / "names.tsv").read_text(encoding="utf-8").splitlines():
        if line.startswith("#") or not line.strip("\n"):
            continue
        name, attach, scheme, _reason = line.split("\t")
        out.append((name.replace("\\n", "\n"), attach == "valid", scheme == "valid"))
    return out


def test_names_tsv_has_both_outcomes() -> None:
    r = rows()
    assert len(r) >= 20 and any(a for _, a, _ in r) and any(not a for _, a, _ in r)


@pytest.mark.parametrize(("name", "attach", "scheme"), rows())
def test_names_tsv_row(name: str, attach: bool, scheme: bool) -> None:
    assert naming.is_valid_attach_name(name) is attach
    assert naming.is_scheme_name(name) is scheme
    if attach:
        assert naming.validate(name) == name
    else:
        with pytest.raises(naming.NamingError):
            naming.validate(name)


def test_generate_scheme_and_length() -> None:
    n = naming.generate("A very Long Alias!!")
    assert naming.is_scheme_name(n) and len(n) <= 19 and n.startswith("hn-averylon-")


def test_generate_retries_on_collision() -> None:
    ids = iter(["aaaaa", "aaaaa", "bbbbb"])
    n = naming.generate("repo", existing={"hn-repo-aaaaa"}, rand=lambda: next(ids))
    assert n == "hn-repo-bbbbb"


def test_generate_gives_up() -> None:
    with pytest.raises(naming.NamingError):
        naming.generate("repo", existing={"hn-repo-aaaaa"}, rand=lambda: "aaaaa", attempts=3)


def test_slugify_rejects_empty() -> None:
    with pytest.raises(naming.NamingError):
        naming.slugify("---")
