"""The stdlib YAML reader used by the policy tests: it must be right, and must refuse what it does not understand."""
from __future__ import annotations

import miniyaml
import pytest


def test_mapping_sequence_same_indent_and_inline_maps() -> None:
    doc = miniyaml.load(
        "a:\n- b: 1\n  c: two\n- d\nx:\n  y:\n  - [\"ALL\"]\n  z: 'it''s'\n  q: \"s\\\"q\"\n  e: []\n  t: true # note\n"
    )
    assert doc == {"a": [{"b": 1, "c": "two"}, "d"], "x": {"y": [["ALL"]], "z": "it's", "q": 's"q', "e": [], "t": True}}


def test_block_and_multiline_scalars() -> None:
    doc = miniyaml.load("data:\n  f: |\n    one\n    two\n  g: |-\n    x\nk: v\ncmd:\n- a b\n  c d\n- e\n")
    assert doc["data"] == {"f": "one\ntwo\n", "g": "x"} and doc["k"] == "v" and doc["cmd"] == ["a b c d", "e"]


def test_documents_and_octal_looking_numbers() -> None:
    docs = miniyaml.load_all("a: 1\n---\nb: 0400\n---\nc: 256\n")
    assert docs == [{"a": 1}, {"b": "0400"}, {"c": 256}]


@pytest.mark.parametrize("bad", ["a: &x 1\n", "a: !tag 1\n", "a: 1\na: 2\n", "a:\n    b: 1\n  c: 2\n"])
def test_refuses_unsupported_or_malformed(bad: str) -> None:
    with pytest.raises(ValueError):
        miniyaml.load(bad)
