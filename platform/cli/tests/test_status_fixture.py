"""status against the replay stubs: argv shapes are accepted by the live-shape stub (it refuses unknown argv)."""
from __future__ import annotations

import shutil
from collections.abc import Sequence
from pathlib import Path

from helpers import FIXTURES, STUBS
from hn import status
from hn.lifecycle import Context
from hn.repo import FakeRepo
from hn.runner import FixtureRunner, Result
from test_status_support import CFG, MS, A, clean_probe, pod, session, sts


def fixtures(tmp: Path) -> Path:
    d = tmp / "fx"
    shutil.copytree(FIXTURES / "openshell", d / "openshell")
    (d / "openshell" / "sandbox-list.one.out").write_text(f"NAME PHASE\n{A} Ready\n")
    (d / "openshell" / "sandbox-list.one.rc").write_text("0\n")
    (d / "openshell" / "sandbox-list.one.err").write_text("")
    for verb, body in (("get-pod", pod()), ("get-statefulset", sts())):
        (d / "kubectl").mkdir(exist_ok=True)
        (d / "kubectl" / f"{verb}.default.out").write_text(body)
        (d / "kubectl" / f"{verb}.default.rc").write_text("0\n")
    return d


class Hybrid(FixtureRunner):
    """openshell/kubectl-get replayed by the stubs; `kubectl exec ... cat` served from memory (the stub has one
    fixture per verb, so it cannot serve several files)."""

    def __init__(self, fx: Path, files: dict[str, str]) -> None:
        super().__init__(str(STUBS), str(fx), scenarios="sandbox-list=one,sandbox-get=ready", log=str(fx / "log"))
        self.files = files
        self.stub_log = fx / "log"

    def run(self, argv: Sequence[str], *, timeout: float | None = None, stdin: str | None = None) -> Result:
        if "exec" in argv:
            self.calls.append(tuple(argv))
            body = self.files.get(" ".join(argv[-3:]) if argv[-3:] == ["herdr", "pane", "list"] else argv[-1])
            return Result(0, body, "") if body is not None else Result(1, "", "no such file")
        return super().run(argv, timeout=timeout, stdin=stdin)


def test_status_through_the_replay_stubs(tmp_path: Path) -> None:
    fx = fixtures(tmp_path)
    runner = Hybrid(fx, {status.HERDR_SESSION_PATH: session([(A, MS[A], A)]),
                         "herdr pane list": f'{{"result": {{"type": "pane_list", "panes": [{{"pane_id": "w2:p1", "label": "{A}"}}]}}}}',
                         f"{status.ATTACH_STATE_DIR}/{A}.json": '{"last_rc": null, "input_ready": true}'})
    doc = status.collect(Context(CFG, runner), repo=FakeRepo(results={A: clean_probe()}))
    assert doc["healthy"] is True and [r["name"] for r in doc["sandboxes"]] == [A]
    assert runner.mutating_count == 0
    log = runner.stub_log.read_text()
    assert "verdict=refused" not in log and "MUTATING=1" not in log and "verdict=replay" in log


def test_negative_control_stub_refuses_get_without_json_flag(tmp_path: Path) -> None:
    fx = fixtures(tmp_path)
    r = Hybrid(fx, {}).run(["openshell", "-g", "gw", "sandbox", "get", "--workspace", "ws", A])
    assert r.rc == 97
