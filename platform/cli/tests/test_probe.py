from __future__ import annotations

import dataclasses
import json
from typing import Any

import pytest
from helpers import CONTRACT
from hn.errors import ParseError
from hn.repo import ProbeResult, RepoState, parse_probe

P = "/sandbox/work/a"


def good_doc(**top: Any) -> dict[str, Any]:
    d: dict[str, Any] = {
        "schema_version": 1, "complete": True, "git_available": True, "recorded_repos": [P], "unmanaged_files": 0,
        "repos": [{"path": P, "branch": "main", "dirty": False, "untracked": 0, "ignored": 0, "unpushed": 0,
                   "has_remote": True, "remote_verified": False, "stash": 0, "in_progress": False}],
    }
    d.update(top)
    return d


def test_baseline_clean() -> None:
    assert ProbeResult.ok(repos=(RepoState.pristine(P),), recorded_repos=(P,)).clean
    assert parse_probe(json.dumps(good_doc())).clean


def test_no_fail_open_defaults() -> None:
    with pytest.raises(TypeError):
        ProbeResult()  # type: ignore[call-arg]
    with pytest.raises(TypeError):
        RepoState("/a")  # type: ignore[call-arg]


@pytest.mark.parametrize("kw", [
    {"dirty": True}, {"untracked": 1}, {"unpushed": 1}, {"unpushed": None}, {"stash": 1}, {"in_progress": True},
    {"has_remote": False}, {"error": "boom"}, {"branch": None, "unpushed": 2},
])
def test_each_repo_field_refuses(kw: dict[str, Any]) -> None:
    assert not ProbeResult.ok(repos=(RepoState.pristine(P, **kw),)).clean


def test_untracked_only_is_at_risk() -> None:
    r = RepoState.pristine(P, untracked=3)
    assert not r.safe and not ProbeResult.ok(repos=(r,)).clean


def test_detached_head_without_unique_commits_is_clean() -> None:
    assert ProbeResult.ok(repos=(RepoState.pristine(P, branch=None),)).clean


def test_remote_verified_false_does_not_make_unknown_unpushed_safe() -> None:
    assert not ProbeResult.ok(repos=(RepoState.pristine(P, unpushed=None, remote_verified=False),)).clean


@pytest.mark.parametrize("kw", [
    {"complete": False}, {"git_available": False}, {"schema_version": 2}, {"schema_version": 0},
])
def test_each_top_field_refuses(kw: dict[str, Any]) -> None:
    ok = ProbeResult.ok(repos=(RepoState.pristine(P),))
    assert not dataclasses.replace(ok, **kw).clean


def test_recorded_repo_must_be_found_with_normalised_paths() -> None:
    assert not ProbeResult.ok(recorded_repos=(P,)).clean
    assert ProbeResult.ok(repos=(RepoState.pristine(P),), recorded_repos=(P + "/",)).clean
    assert ProbeResult.ok(repos=(RepoState.pristine(P + "/"),), recorded_repos=(P,)).clean
    assert not ProbeResult.ok(repos=(RepoState.pristine(P),), recorded_repos=("/sandbox/work/b",)).clean


@pytest.mark.parametrize("key", ["schema_version", "complete", "git_available", "recorded_repos", "unmanaged_files", "repos"])
def test_parse_missing_top_key(key: str) -> None:
    d = good_doc()
    del d[key]
    with pytest.raises(ParseError):
        parse_probe(json.dumps(d))


@pytest.mark.parametrize("key", ["path", "branch", "dirty", "untracked", "ignored", "unpushed", "has_remote",
                                 "remote_verified", "stash", "in_progress"])
def test_parse_missing_repo_key(key: str) -> None:
    d = good_doc()
    del d["repos"][0][key]
    with pytest.raises(ParseError):
        parse_probe(json.dumps(d))


@pytest.mark.parametrize(("path", "value"), [
    ("schema_version", True), ("schema_version", 2), ("schema_version", "1"), ("complete", 1), ("complete", "true"),
    ("git_available", 0), ("unmanaged_files", True), ("unmanaged_files", -1), ("recorded_repos", "x"),
    ("recorded_repos", [1]), ("repos", {}), ("extra", 1),
])
def test_parse_mistyped_top(path: str, value: Any) -> None:
    with pytest.raises(ParseError):
        parse_probe(json.dumps(good_doc(**{path: value})))


@pytest.mark.parametrize(("key", "value"), [
    ("dirty", 1), ("untracked", True), ("untracked", -1), ("untracked", 1.0), ("unpushed", True), ("unpushed", "0"),
    ("stash", True), ("in_progress", "no"), ("has_remote", None), ("remote_verified", 0), ("path", ""), ("branch", ""),
    ("error", 5), ("extra", 1), ("ignored", True),
])
def test_parse_mistyped_repo(key: str, value: Any) -> None:
    d = good_doc()
    d["repos"][0][key] = value
    with pytest.raises(ParseError):
        parse_probe(json.dumps(d))


@pytest.mark.parametrize("text", ["", "[]", "null", "not json", "{}"])
def test_parse_garbage(text: str) -> None:
    with pytest.raises(ParseError):
        parse_probe(text)


def test_parse_unknown_unpushed_null_is_not_clean() -> None:
    d = good_doc()
    d["repos"][0]["unpushed"] = None
    pr = parse_probe(json.dumps(d))
    assert pr.repos[0].unpushed is None and not pr.clean


def test_schema_required_keys_match_parser() -> None:
    schema = json.loads((CONTRACT / "probe-schema.json").read_text())
    assert list(schema["properties"])[0] == "schema_version"
    assert set(schema["required"]) == set(good_doc())
    item = schema["properties"]["repos"]["items"]
    assert set(item["required"]) == set(good_doc()["repos"][0])
    assert schema["additionalProperties"] is False and item["additionalProperties"] is False


def test_parse_rejects_duplicate_keys_and_nan() -> None:
    dup = json.dumps(good_doc()).replace('"complete": true', '"complete": true, "complete": false', 1)
    with pytest.raises(ParseError, match="duplicate"):
        parse_probe(dup)
    dup2 = json.dumps(good_doc()).replace('"stash": 0', '"stash": 0, "stash": 5', 1)
    with pytest.raises(ParseError, match="duplicate"):
        parse_probe(dup2)
    for const in ("NaN", "Infinity", "-Infinity"):
        with pytest.raises(ParseError):
            parse_probe(json.dumps(good_doc()).replace('"unmanaged_files": 0', f'"unmanaged_files": {const}'))
