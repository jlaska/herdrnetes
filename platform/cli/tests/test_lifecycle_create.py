"""hn create and hn attach against the in-memory world (#121): positive paths, refusals, partial failures."""

from __future__ import annotations

from dataclasses import dataclass, field

import pytest
from cli_world import World, make_cfg, make_ctx
from helpers import fx
from hn import config, naming
from hn.exitcodes import GATEWAY, GUARD, PARTIAL, UNKNOWN, USAGE, HnError
from hn.lifecycle import Context, attach, build_create_argv, create
from hn.repo import FakeRepo


@dataclass
class BranchRepo(FakeRepo):
    branches: list[str | None] = field(default_factory=list)

    def hydrate(self, ctx: Context, name: str, alias: str, branch: str | None = None) -> None:  # type: ignore[override]
        super().hydrate(ctx, name, alias)
        self.branches.append(branch)


class BoomRepo(FakeRepo):
    def hydrate(self, ctx: Context, name: str, alias: str) -> None:
        raise RuntimeError("clone failed")


def creates(rr) -> list[tuple[str, ...]]:  # type: ignore[no-untyped-def]
    return [c for c in rr.calls if c[:3] == ("openshell", "sandbox", "create")]


def test_create_happy_path_order_and_argv(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr = make_ctx()
    repo = FakeRepo()
    assert create(ctx, repo, "repo") == 0
    (c,) = creates(rr)
    name = c[c.index("--name") + 1]
    assert naming.is_scheme_name(name) and name.startswith("hn-repo-")
    assert list(c) == build_create_argv(ctx.cfg, name, ["hn-anthropic"], ["hn-launch"])
    assert c[-2:] == ("--", "hn-launch") and c[3:5] == ("--workspace", "herdrnetes")
    assert repo.hydrated == [(name, "repo")]
    # hydration happens after Ready and before the pane is registered; the baseline is the post-hydration start time
    kinds = [x[1:3] if x[0] == "openshell" else ("who",) if x[0] == "whoami-stub" else ("herdr",) for x in rr.calls]
    assert kinds.index(("sandbox", "create")) < kinds.index(("sandbox", "get")) < kinds.index(("herdr",))
    assert w.workspaces["repo"][0].registered == (name, 2000)
    assert f"created {name}" in capsys.readouterr().out


def test_create_identity_guard_runs_before_any_other_call() -> None:
    ctx, w, rr = make_ctx()
    assert create(ctx, FakeRepo(), "repo") == 0
    assert rr.calls[0] == ("whoami-stub",)


@pytest.mark.parametrize("who_rc,who,why", [(0, "herdr-svc", "herdr principal"), (0, "mallory", "not the operator"),
                                              (1, "", "unknown (command failed)"), (0, "", "unknown (empty)")])
def test_create_refuses_wrong_or_unknown_identity(who_rc: int, who: str, why: str) -> None:
    ctx, w, rr = make_ctx(World(principal=who, principal_rc=who_rc))
    with pytest.raises(HnError) as e:
        create(ctx, FakeRepo(), "repo")
    assert e.value.rc == GUARD, why
    assert rr.mutating_count == 0


def test_create_refuses_when_identity_is_not_configured() -> None:
    ctx, w, rr = make_ctx(identity={})
    with pytest.raises(HnError) as e:
        create(ctx, FakeRepo(), "repo")
    assert e.value.rc == GUARD and "principal_argv" in e.value.message and rr.mutating_count == 0


def test_create_unknown_alias_and_bad_branch_are_usage_errors() -> None:
    ctx, w, rr = make_ctx()
    for kw in ({"alias": "nope"}, {"alias": "repo", "branch": "--evil"}, {"alias": "repo", "branch": "a b"}):
        with pytest.raises(HnError) as e:
            create(ctx, FakeRepo(), **kw)
        assert e.value.rc == USAGE
    assert rr.calls == []


def test_create_refuses_unlisted_create_form_unless_configured() -> None:
    # config narrows the allowlist: --provider is no longer permitted, so the argv the CLI builds is refused
    ctx, w, rr = make_ctx(create={"allowed_flags": ["--workspace", "--name", "--from"], "ready_timeout_s": 5})
    with pytest.raises(HnError) as e:
        create(ctx, FakeRepo(), "repo")
    assert e.value.rc == GUARD and "--provider" in e.value.message
    assert rr.mutating_count == 0
    # and a forbidden flag cannot be allowlisted without the explicit switch
    with pytest.raises(config.ConfigError):
        make_cfg(create={"allowed_flags": ["--workspace", "--name", "--from", "--upload"]})


def test_create_never_forwards_user_text_as_a_flag() -> None:
    ctx, w, rr = make_ctx()
    assert create(ctx, FakeRepo(), "repo", name_hint="--driver-config x") == 0
    (c,) = creates(rr)
    assert c[c.index("--name") + 1].startswith("hn-driverco-")  # slugified to [a-z0-9]{<=8}
    assert not any(a.startswith("--driver") for a in c)


def test_create_name_collision_is_retried() -> None:
    ctx, w, rr = make_ctx(World(create_collisions=1))
    assert create(ctx, FakeRepo(), "repo") == 0
    assert len(creates(rr)) == 2


def test_create_name_collision_exhausted_is_a_gateway_error() -> None:
    ctx, w, rr = make_ctx(World(create_collisions=9))
    with pytest.raises(HnError) as e:
        create(ctx, FakeRepo(), "repo")
    assert e.value.rc == GATEWAY and len(creates(rr)) == 3


def test_create_gateway_name_limit_message_is_a_guard_refusal() -> None:
    ctx, w, rr = make_ctx(World(create_err=fx("openshell", "sandbox-create", "name-too-long", "err")))
    with pytest.raises(HnError) as e:
        create(ctx, FakeRepo(), "repo")
    assert e.value.rc == GUARD and "25 > 19" in e.value.message


def test_create_other_gateway_failure_is_rc6() -> None:
    ctx, w, rr = make_ctx(World(create_err="Error: unauthenticated"))
    with pytest.raises(HnError) as e:
        create(ctx, FakeRepo(), "repo")
    assert e.value.rc == GATEWAY


def test_create_waits_for_ready_then_continues() -> None:
    ctx, w, rr = make_ctx(World(created_not_ready=3))
    assert create(ctx, FakeRepo(), "repo") == 0
    gets = [c for c in rr.calls if c[:3] == ("openshell", "sandbox", "get")]
    assert len(gets) >= 4


def test_create_ready_wait_is_bounded_and_reports_partial(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr = make_ctx(World(created_not_ready=10_000))
    repo = FakeRepo()
    assert create(ctx, repo, "repo") == PARTIAL
    cap = capsys.readouterr().err
    assert "not Ready within 10s" in cap and "cleanup" in cap and "hn delete hn-repo-" in cap
    assert repo.hydrated == [] and not w.workspaces


def test_create_error_phase_is_partial_and_not_hydrated() -> None:
    world = World()
    ctx, w, rr = make_ctx(world)
    orig = world._openshell

    def create_then_error(a: list[str]):  # type: ignore[no-untyped-def]
        r = orig(a)
        if a[:2] == ["sandbox", "create"]:
            world.boxes[a[a.index("--name") + 1]].phase = "Error"
        return r

    world._openshell = create_then_error  # type: ignore[method-assign]
    repo = FakeRepo()
    assert create(ctx, repo, "repo") == PARTIAL and repo.hydrated == []


def test_create_hydrate_failure_is_partial_with_cleanup(capsys: pytest.CaptureFixture[str]) -> None:
    ctx, w, rr = make_ctx()
    assert create(ctx, BoomRepo(), "repo") == PARTIAL
    err = capsys.readouterr().err
    assert "clone failed" in err and "hn delete" in err and not w.workspaces


def test_create_unimplemented_hydrate_is_partial_not_a_traceback() -> None:
    from hn import repo as real_repo
    ctx, w, rr = make_ctx()
    assert create(ctx, real_repo, "repo") == PARTIAL  # type: ignore[arg-type]


def test_create_pane_registration_failure_is_partial() -> None:
    ctx, w, rr = make_ctx(World(herdr_fail={"workspace create"}))
    assert create(ctx, FakeRepo(), "repo") == PARTIAL


def test_create_one_workspace_per_alias_and_one_pane_per_sandbox() -> None:
    ctx, w, rr = make_ctx()
    assert create(ctx, FakeRepo(), "repo") == 0 and create(ctx, FakeRepo(), "repo") == 0
    assert list(w.workspaces) == ["repo"] and len(w.workspaces["repo"]) == 2
    assert sum(1 for c in rr.calls if "split" in c) == 1 and sum(1 for c in rr.calls if "create" in c and "workspace" in c) == 1
    names = {p.registered[0] for p in w.workspaces["repo"] if p.registered}
    assert len(names) == 2


def test_create_branch_is_passed_to_hydrate() -> None:
    ctx, w, rr = make_ctx()
    repo = BranchRepo()
    assert create(ctx, repo, "repo", branch="feature/x") == 0 and repo.branches == ["feature/x"]


def test_create_over_ssh_uses_argv_with_quoted_tokens_only() -> None:
    ctx, w, rr = make_ctx(herdr={"access": "remote", "target": "herdr-host"})
    assert create(ctx, FakeRepo(), "repo") == 0
    ssh = [c for c in rr.calls if c[0] == "ssh"]
    assert ssh and all(c[1:5] == ("-T", "-o", "BatchMode=yes", "herdr-host") for c in ssh)
    send = next(c for c in ssh if "send-text" in " ".join(c))
    assert send[-1].startswith("'hn-attach hn-repo-") and not any(c[0] == "kubectl" for c in rr.calls)


def test_remote_access_without_target_is_a_usage_error() -> None:
    ctx, w, rr = make_ctx(herdr={"access": "remote"})
    with pytest.raises(HnError) as e:
        create(ctx, FakeRepo(), "repo")
    assert e.value.rc == USAGE and rr.calls == []


# ---------------------------------------------------------------- attach

def _registered_world(ms: int = 1000) -> World:
    w = World()
    w.boxes["hn-repo-ab12c"] = __import__("cli_world").Box(ms=1000)
    if ms:
        w.register("repo", "hn-repo-ab12c", ms)
    return w


def test_attach_opens_a_pane_when_none_is_registered() -> None:
    ctx, w, rr = make_ctx(_registered_world(ms=0))
    assert attach(ctx, "hn-repo-ab12c") == 0
    assert w.workspaces["repo"][0].registered == ("hn-repo-ab12c", 1000)


def test_attach_is_idempotent_when_registered_and_identity_matches() -> None:
    ctx, w, rr = make_ctx(_registered_world())
    assert attach(ctx, "hn-repo-ab12c") == 0
    assert rr.mutating_count == 0


def test_attach_refuses_identity_mismatch() -> None:
    ctx, w, rr = make_ctx(_registered_world(ms=999))
    with pytest.raises(HnError) as e:
        attach(ctx, "hn-repo-ab12c")
    assert e.value.rc == GUARD and "identity mismatch" in e.value.message and "exit 11" in e.value.message
    assert rr.mutating_count == 0


@pytest.mark.parametrize("name", ["", "foo", "hn-", "hn-UP", "hn-a;b", "hn-12345678901234567", "xyz-repo-ab12c"])
def test_attach_refuses_invalid_names_without_calls(name: str) -> None:
    ctx, w, rr = make_ctx()
    with pytest.raises(HnError) as e:
        attach(ctx, name)
    assert e.value.rc == GUARD and rr.calls == []


def test_attach_refuses_sandbox_not_ready_or_unreadable() -> None:
    w = _registered_world(ms=0)
    w.boxes["hn-repo-ab12c"].phase = "Error"
    ctx, _, rr = make_ctx(w)
    with pytest.raises(HnError) as e:
        attach(ctx, "hn-repo-ab12c")
    assert e.value.rc == UNKNOWN and rr.mutating_count == 0
    ctx2, _, rr2 = make_ctx(World())
    with pytest.raises(HnError) as e2:
        attach(ctx2, "hn-repo-ab12c")
    assert e2.value.rc == UNKNOWN
