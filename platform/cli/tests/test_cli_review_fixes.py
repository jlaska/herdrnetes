"""Review round 1 (PR #134): positive identity allowlist, TOCTOU recheck, sanitized output, stale-sandbox cleanup, labels."""

from __future__ import annotations

import hashlib
import json
from dataclasses import fields
from pathlib import Path

import pytest
from cli_world import PRINCIPAL_ARGV, Box, BranchFakeRepo, World, make_cfg, make_ctx
from hn import config
from hn.exitcodes import AT_RISK, GUARD, UNKNOWN, HnError, sanitize
from hn.herdrctl import parse_registrations
from hn.lifecycle import Context, _confirmed_gone, create, delete
from hn.main import EXTERNAL_HANDLERS, main
from hn.openshell import ParseError
from hn.repo import FakeRepo, ProbeResult, RepoState

NAME = "hn-repo-ab12c"
CLEAN = ProbeResult.ok(recorded_repos=("/r",), repos=(RepoState.pristine("/r", remote_verified=True),))


def world_with_box(**kw: object) -> World:
    w = World(**kw)  # type: ignore[arg-type]
    w.boxes[NAME] = Box()
    w.register("repo", NAME, 1000)
    return w


# ---- B1 positive allowlist
def test_identity_table_without_operator_principal_is_a_config_error() -> None:
    with pytest.raises(config.ConfigError, match="operator_principal"):
        make_cfg(identity={"herdr_principal": "herdr-svc", "principal_argv": list(PRINCIPAL_ARGV)})
    with pytest.raises(config.ConfigError, match="differ"):
        make_cfg(identity={"operator_principal": "x", "herdr_principal": "x", "principal_argv": ["w"]})


def test_guard_refuses_when_operator_principal_is_absent_from_config() -> None:
    ctx, w, rr = make_ctx(identity={})
    with pytest.raises(HnError) as e:
        create(ctx, BranchFakeRepo(), "repo")
    assert e.value.rc == GUARD and rr.mutating_count == 0


def test_guard_requires_an_exact_match_not_merely_not_herdr() -> None:
    for who in ("alice2", "Alice", "alice "):
        ctx, w, rr = make_ctx(World(principal=who.strip() if who.endswith(" ") else who))
        if who == "alice ":
            continue  # whitespace is stripped by design; the others must be refused
        with pytest.raises(HnError) as e:
            delete(ctx, FakeRepo(results={NAME: CLEAN}), NAME)
        assert e.value.rc == GUARD and rr.mutating_count == 0


# ---- NB1 TOCTOU
class Swap(FakeRepo):
    def __init__(self, world: World, field: str) -> None:
        super().__init__(results={NAME: CLEAN})
        self.world, self.field = world, field

    def probe(self, ctx: Context, name: str) -> ProbeResult:
        if self.field == "ms":
            self.world.boxes[NAME].ms = 5555
        else:
            self.world.boxes[NAME].phase = "Stopping"
        return super().probe(ctx, name)


@pytest.mark.parametrize("field", ["ms", "phase"])
def test_sandbox_replaced_after_probe_is_refused(field: str) -> None:
    w = world_with_box()
    ctx, _, rr = make_ctx(w)
    assert delete(ctx, Swap(w, field), NAME) == UNKNOWN
    assert not any("delete" in c or "close" in c for c in rr.calls) and NAME in w.boxes


def test_recheck_reads_state_again_just_before_delete() -> None:
    w = world_with_box()
    ctx, _, rr = make_ctx(w)
    assert delete(ctx, FakeRepo(results={NAME: CLEAN}), NAME) == 0
    kinds = [c[1:3] for c in rr.calls if c[0] == "openshell" and c != PRINCIPAL_ARGV]
    assert kinds[:3] == [("sandbox", "get"), ("sandbox", "get"), ("sandbox", "delete")]


# ---- NB2 sanitized output
def test_sanitize_strips_control_characters() -> None:
    assert sanitize("a\x1b[31mb\nc\x00d\x9be") == "a?[31mb?c?d?e"


def test_hostile_probe_text_never_reaches_the_terminal_raw(capsys: pytest.CaptureFixture[str]) -> None:
    evil = "/r\x1b]0;pwn\x07\nINJECTED"
    probe = ProbeResult.ok(recorded_repos=(evil,), repos=(RepoState.pristine(evil, error="x\x1b[2Jy"),))
    w = world_with_box()
    ctx, _, rr = make_ctx(w)
    assert delete(ctx, FakeRepo(results={NAME: probe}), NAME) == UNKNOWN
    err = capsys.readouterr().err
    assert "\x1b" not in err and "\x07" not in err and "\nINJECTED" not in err and "INJECTED" in err


def test_hostile_gateway_stderr_is_sanitized_through_main(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr = make_ctx(World(list_rc=1))
    w_err = "\x1b[31mboom"
    rr.handler = lambda a: __import__("hn.runner", fromlist=["Result"]).Result(1, "", w_err)
    assert main(["list"], ctx=ctx, repo=BranchFakeRepo()) == 6
    assert "\x1b" not in capsys.readouterr().err


def test_registration_with_a_hostile_sandbox_name_is_refused_by_the_parser() -> None:
    d = json.loads(World().session())
    d["workspaces"].append({"id": "w9", "custom_name": "x", "public_pane_numbers": {"1": 1}, "tabs": [{"panes": {"1": {
        "agent_resume": {"source": "herdrnetes-openshell", "agent": "openshell",
                         "argv": ["hn-attach", "hn-x\x1b[2J", "5"]}}}}]})
    with pytest.raises(ParseError):
        parse_registrations(json.dumps(d))


# ---- NB3 defence in depth
class _LyingClean(ProbeResult):
    @property
    def clean(self) -> bool:  # a buggy or hostile `clean`
        return True


def LyingClean(**kw: object) -> ProbeResult:  # noqa: N802 - constructor-style helper over the fail-closed dataclass
    base = ProbeResult.ok()
    return _LyingClean(**{f.name: kw.get(f.name, getattr(base, f.name)) for f in fields(ProbeResult)})  # type: ignore[arg-type]


@pytest.mark.parametrize(("probe", "rcode"), [
    (LyingClean(complete=False), UNKNOWN),
    (LyingClean(recorded_repos=("/gone",), repos=()), UNKNOWN),
    (LyingClean(git_available=False), UNKNOWN),
    (LyingClean(recorded_repos=("/r",), repos=(RepoState.pristine("/r", dirty=True),)), AT_RISK),
    (LyingClean(recorded_repos=("/r",), repos=(RepoState.pristine("/r", unpushed=1),)), AT_RISK),
])
def test_delete_recomputes_risk_instead_of_trusting_clean(probe: ProbeResult, rcode: int) -> None:
    assert probe.clean is True
    w = world_with_box()
    ctx, _, rr = make_ctx(w)
    assert delete(ctx, FakeRepo(results={NAME: probe}), NAME) == rcode
    assert NAME in w.boxes and rr.mutating_count == 0


# ---- NB4 canonical audit hash
def test_audit_hash_is_over_sorted_key_canonical_json(tmp_path: Path) -> None:
    probe = ProbeResult.ok(recorded_repos=("/r",), repos=(RepoState.pristine("/r", unpushed=2),))
    w = world_with_box()
    ctx, _, rr = make_ctx(w)
    ctx = Context(ctx.cfg, ctx.runner, ctx.sleep, ctx.monotonic, ctx.now, audit_path=str(tmp_path / "a.log"))
    assert delete(ctx, FakeRepo(results={NAME: probe}), NAME, discard=True, confirm=NAME) == 0
    from dataclasses import asdict
    canon = json.dumps(asdict(probe), sort_keys=True, separators=(",", ":"))
    assert hashlib.sha256(canon.encode()).hexdigest() in (tmp_path / "a.log").read_text()


# ---- NB5 sandbox already gone
def test_missing_sandbox_cleans_stale_pane_and_provider_without_discard(capsys: pytest.CaptureFixture[str]) -> None:
    w = World()
    w.register("repo", NAME, 1000)  # registration only: the gateway has no such sandbox
    ctx, _, rr = make_ctx(w)
    assert delete(ctx, FakeRepo(), NAME) == 0
    assert not any(c[1:3] == ("sandbox", "delete") for c in rr.calls)
    assert ("openshell", "provider", "delete", "--workspace", "herdrnetes", f"{NAME}-g") in rr.calls
    assert not w.workspaces["repo"] and "no longer exists" in capsys.readouterr().out


def test_transport_error_is_not_mistaken_for_a_missing_sandbox() -> None:
    w = world_with_box()
    w.boxes[NAME].get_fails = True
    ctx, _, rr = make_ctx(w)
    assert delete(ctx, FakeRepo(), NAME) == UNKNOWN and rr.mutating_count == 0


# ---- NB7
@pytest.mark.parametrize("bad", [{"pod": "herdr-0; x"}, {"namespace": "NS"}, {"pod": "-oops"}])
def test_kubectl_mode_validates_pod_and_namespace(bad: dict[str, str]) -> None:
    with pytest.raises((config.ConfigError, HnError)):  # refused at config load (foundation) or by hn create
        ctx, w, rr = make_ctx(herdr={"access": "kubectl", **bad})
        create(ctx, BranchFakeRepo(), "repo")
        raise AssertionError("unsafe herdr.pod/namespace accepted")


# ---- orchestrator decisions
def test_pane_label_is_the_sandbox_name_and_alias_is_the_workspace_title() -> None:
    ctx, w, rr = make_ctx()
    repo = BranchFakeRepo()
    assert create(ctx, repo, "repo") == 0
    assert list(w.workspaces) == ["repo"]
    pane = w.workspaces["repo"][0]
    assert pane.registered is not None and w.labels[pane.ref] == pane.registered[0]
    assert repo.branches == [None]  # hydrate always gets the branch keyword


def test_external_handler_hook_is_the_only_wiring_point() -> None:
    ctx, w, rr = make_ctx()
    assert main(["status"], ctx=ctx, repo=BranchFakeRepo()) == 2
    EXTERNAL_HANDLERS["status"] = lambda c, ns: 0
    try:
        assert main(["status"], ctx=ctx, repo=BranchFakeRepo()) == 0
    finally:
        del EXTERNAL_HANDLERS["status"]


# ---- round 2: N1 not-found fast path must name this sandbox AND be confirmed absent from a successful list
@pytest.mark.parametrize("text", [
    "Error: workspace not found",
    "Error: gateway gw not found",
    'Error: status: NotFound, message: workspace "x" not found',
    "Error: certificate not found",
    "openshell: command not found",
    'Error: status: NotFound, message: sandbox "hn-other-aaaaa" not found',  # a different sandbox
])
def test_other_not_found_texts_never_take_the_stale_path(text: str) -> None:
    w = World(get_err=text)
    w.register("repo", NAME, 1000)  # box absent -> get fails with `text`
    ctx, _, rr = make_ctx(w)
    assert delete(ctx, FakeRepo(), NAME) == UNKNOWN
    assert rr.mutating_count == 0 and w.workspaces["repo"]


@pytest.mark.parametrize(("stderr", "expected"), [
    ('Error: status: NotFound, message: sandbox "hn-abc" not found', True),          # positive control: exact name
    ('Error: status: NotFound, message: sandbox "xhn-abc" not found', False),        # name embedded after a prefix
    ('Error: status: NotFound, message: sandbox "hn-abc-2" not found', False),       # name followed by a suffix
    ('Error: status: NotFound, message: sandbox "hn-abc_x" not found', False),
])
def test_confirmed_gone_requires_the_exact_name_boundary(stderr: str, expected: bool) -> None:
    ctx, _, rr = make_ctx(World())  # `sandbox list` succeeds and lacks every name
    assert _confirmed_gone(ctx, "hn-abc", stderr) is expected
    listed = [c for c in rr.calls if c[1:3] == ("sandbox", "list")]
    assert len(listed) == (1 if expected else 0)  # a non-matching error never even reaches the list confirmation


def test_not_found_but_still_listed_is_refused() -> None:
    w = World(list_text=f"NAME PHASE\n{NAME} Ready\n")
    w.register("repo", NAME, 1000)
    ctx, _, rr = make_ctx(w)
    assert delete(ctx, FakeRepo(), NAME) == UNKNOWN and rr.mutating_count == 0


def test_not_found_with_failed_or_garbled_list_is_refused() -> None:
    for kw in ({"list_rc": 1}, {"list_text": "Error: boom\n"}):
        w = World(**kw)  # type: ignore[arg-type]
        w.register("repo", NAME, 1000)
        ctx, _, rr = make_ctx(w)
        assert delete(ctx, FakeRepo(), NAME) == UNKNOWN and rr.mutating_count == 0


def test_confirmed_missing_sandbox_still_cleans_up() -> None:
    w = World()
    w.register("repo", NAME, 1000)
    ctx, _, rr = make_ctx(w)
    assert delete(ctx, FakeRepo(), NAME) == 0
    assert any(c[1:4] == ("sandbox", "list", "--workspace") for c in rr.calls)  # absence confirmed in the same workspace


# ---- probe causes
def test_untracked_files_block_and_unknown_unpushed_is_unknown() -> None:
    w = world_with_box()
    ctx, _, rr = make_ctx(w)
    p = ProbeResult.ok(recorded_repos=("/r",), repos=(RepoState.pristine("/r", untracked=2),))
    assert delete(ctx, FakeRepo(results={NAME: LyingClean(recorded_repos=p.recorded_repos, repos=p.repos)}), NAME) == AT_RISK
    q = LyingClean(recorded_repos=("/r",), repos=(RepoState.pristine("/r", unpushed=None),))  # type: ignore[arg-type]
    assert delete(ctx, FakeRepo(results={NAME: q}), NAME) == UNKNOWN
    assert NAME in w.boxes and rr.mutating_count == 0


# ---- pane rename failure
def test_pane_rename_failure_lists_the_half_created_pane(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr = make_ctx(World(herdr_fail={"pane rename"}))
    assert create(ctx, BranchFakeRepo(), "repo") == 7
    err = capsys.readouterr().err
    assert "herdr pane close w2:p1" in err and "hn delete hn-repo-" in err


# ---- NB11
def test_workspace_mismatch_with_visible_credential_file_warns(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    cred = tmp_path / "env"
    cred.write_text("OPENSHELL_WORKSPACE=other\n")
    ctx, w, rr = make_ctx(gateway={"name": "gw", "workspace": "herdrnetes", "credential_file": str(cred)})
    assert create(ctx, BranchFakeRepo(), "repo") == 0
    assert "WARNING" in capsys.readouterr().err
    cred.write_text("OPENSHELL_WORKSPACE=herdrnetes\n")
    create(ctx, BranchFakeRepo(), "repo")
    assert "WARNING" not in capsys.readouterr().err
    ctx2, _, _ = make_ctx(gateway={"name": "gw", "workspace": "herdrnetes", "credential_file": str(tmp_path / "absent")})
    create(ctx2, BranchFakeRepo(), "repo")  # invisible file: silently skipped
    assert "WARNING" not in capsys.readouterr().err


def test_unknown_untracked_count_is_unknown_not_clean() -> None:
    w = world_with_box()
    ctx, _, rr = make_ctx(w)
    q = LyingClean(recorded_repos=("/r",), repos=(RepoState.pristine("/r", untracked=None),))  # type: ignore[arg-type]
    assert delete(ctx, FakeRepo(results={NAME: q}), NAME) == UNKNOWN
    assert NAME in w.boxes and rr.mutating_count == 0
