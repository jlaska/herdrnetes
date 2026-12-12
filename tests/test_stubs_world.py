"""The stateful stub world (tests/stubs/_world.py): state across calls, template substitution, refusals (#138)."""
from __future__ import annotations

import json
import os
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUBS, FIXTURES = ROOT / "tests" / "stubs", ROOT / "tests" / "fixtures"
A, B = "hn-a-ab12c", "hn-b-q7r8s"


def world(tmp: Path) -> tuple[dict[str, str], Path]:
    state = tmp / "w.json"
    state.write_text(json.dumps({"counter": 0, "sandboxes": {}, "workspaces": [], "faults": []}), encoding="utf-8")
    env = {"PATH": os.environ["PATH"], "HN_STUB_FIXTURES": str(FIXTURES), "HN_STUB_STATE": str(state),
           "HN_STUB_LOG": str(tmp / "log"), "HN_STUB_SCENARIO": "default"}
    return env, state


def call(env: dict[str, str], tool: str, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run([str(STUBS / tool), *args], env=env, capture_output=True, text=True, check=False)


def create(env: dict[str, str], name: str) -> subprocess.CompletedProcess[str]:
    return call(env, "openshell", "sandbox", "create", "--workspace", "ws", "--name", name, "--from", "img@sha256:" + "0" * 64, "--", "hn-launch")


def test_negative_plain_list_without_state_or_scenario_is_still_refused() -> None:
    env = {"PATH": os.environ["PATH"], "HN_STUB_FIXTURES": str(FIXTURES), "HN_STUB_SCENARIO": "default"}
    assert call(env, "openshell", "sandbox", "list", "--workspace", "ws").returncode == 97


def test_create_get_list_delete_are_remembered(tmp_path: Path) -> None:
    env, state = world(tmp_path)
    assert call(env, "openshell", "sandbox", "list", "--workspace", "ws").stdout == ""  # empty: no state, no rows
    assert create(env, A).returncode == 0 and create(env, B).returncode == 0
    assert call(env, "openshell", "sandbox", "list", "--workspace", "ws").stdout.split() == ["NAME", "PHASE", A, "Ready", B, "Ready"]
    ga = json.loads(call(env, "openshell", "sandbox", "get", "--workspace", "ws", "-o", "json", "--", A).stdout)
    gb = json.loads(call(env, "openshell", "sandbox", "get", "--workspace", "ws", "-o", "json", B).stdout)
    assert (ga["name"], gb["name"]) == (A, B) and ga["main_process_started_at_ms"] != gb["main_process_started_at_ms"]
    assert call(env, "openshell", "sandbox", "delete", "--workspace", "ws", A).returncode == 0
    assert list(json.loads(state.read_text())["sandboxes"]) == [B]
    gone = call(env, "openshell", "sandbox", "get", "--workspace", "ws", "-o", "json", "--", A)
    assert gone.returncode == 1 and f"sandbox {A} not found" in gone.stderr


def test_negative_a_refused_call_records_nothing(tmp_path: Path) -> None:
    env, state = world(tmp_path)
    r = call(env, "openshell", "sandbox", "create", "--workspace", "ws", "--name", "not-an-hn-name")
    assert r.returncode == 97 and json.loads(state.read_text())["sandboxes"] == {}
    assert create(env, A).returncode == 0
    dup = create(env, A)  # a second create of the same name is the gateway's "already exists", not a replay of success
    assert dup.returncode == 1 and "already exists" in dup.stderr and json.loads(state.read_text())["counter"] == 1


def test_negative_exec_names_the_sandbox_not_the_remote_command(tmp_path: Path) -> None:
    env, _ = world(tmp_path)
    r = call(env, "openshell", "-g", "gw", "sandbox", "exec", "--workspace", "ws", A, "--no-tty", "--", "hn-probe")
    assert r.returncode == 1 and f"sandbox {A} not found" in r.stderr  # unknown sandbox: never answered as `hn-probe`
    create(env, A)
    ok = call(env, "openshell", "-g", "gw", "sandbox", "exec", "--workspace", "ws", A, "--no-tty", "--", "hn-probe")
    assert ok.returncode == 0 and json.loads(ok.stdout)["repos"][0]["dirty"] is False


def test_herdr_panes_build_a_session_with_registrations(tmp_path: Path) -> None:
    env, _ = world(tmp_path)
    k = ["kubectl", "-n", "hns", "exec", "herdr-0", "-c", "herdr", "--"]
    ws = call(env, *k, "herdr", "workspace", "create", "--label", "smoke", "--no-focus")
    pane = json.loads(ws.stdout)["result"]["root_pane"]["pane_id"]
    assert pane == "w2:p1"
    create(env, A)
    for step in (("rename", pane, A), ("send-text", pane, f"hn-attach {A} 1796952701000"), ("send-keys", pane, "Enter")):
        assert call(env, *k, "herdr", "pane", *step).returncode == 0
    sess = json.loads(call(env, *k, "cat", "/home/herdr/.config/herdr/session.json").stdout)
    named = sess["workspaces"][1]
    assert named["custom_name"] == "smoke"
    (p,) = named["tabs"][0]["panes"].values()
    assert p["label"] == A and p["agent_resume"]["argv"] == ["hn-attach", A, "1796952701000"]
    assert call(env, *k, "herdr", "pane", "rename", "w9:p9", "x").returncode == 1  # unknown pane


def test_attach_state_is_keyed_by_registered_sandbox_and_paths_are_exact(tmp_path: Path) -> None:
    env, _ = world(tmp_path)
    k = ["kubectl", "-n", "hns", "exec", "herdr-0", "-c", "herdr", "--"]
    st = f"/run/hn-attach/{A}.json"
    assert call(env, *k, "cat", st).returncode == 1  # not registered: no file
    pane = json.loads(call(env, *k, "herdr", "workspace", "create", "--label", "s", "--no-focus").stdout)["result"]["root_pane"]["pane_id"]
    create(env, A)
    call(env, *k, "herdr", "pane", "send-text", pane, f"hn-attach {A} 5")
    assert call(env, *k, "cat", st).returncode == 0
    assert call(env, *k, "cat", f"/run/hn-attach/{B}.json").returncode == 1
    assert call(env, *k, "cat", "/tmp/other.log").returncode == 97 and call(env, *k, "cat", "/x/session.json").returncode == 97
