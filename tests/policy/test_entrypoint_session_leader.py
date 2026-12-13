"""Herdr image entrypoint (#142): the server must be a session leader (getsid == getpid), receive SIGTERM from the
init process, and decide the container's exit. Runs the real entrypoint.sh against a fake `herdr` server; only the
absolute server path is rewritten to the stub. Linux only (/proc). The entrypoint is started as its own process-group
leader because that is how tini starts it, and that is exactly the case where a plain `exec setsid` would fork."""
from __future__ import annotations

import os
import signal
import subprocess
import time
from collections.abc import Iterator
from pathlib import Path

import pytest

IMG = Path(__file__).resolve().parents[2] / "platform" / "images" / "herdr"
SERVER_PATH = "/usr/local/bin/herdr server"
pytestmark = pytest.mark.skipif(not Path("/proc/self/stat").exists(), reason="needs /proc")

STUB = r"""#!/bin/sh
d=$(dirname "$0")
stat=$(cat /proc/$$/stat)
rest=${stat#*) }            # fields after "(comm)": state ppid pgrp session ...
set -- $rest
printf 'pid=%s ppid=%s pgrp=%s sid=%s\n' "$$" "$2" "$3" "$4" >"$d/info.tmp"
mv "$d/info.tmp" "$d/info"
trap 'echo TERM >>"$d/signals"; exit "$(cat "$d/term_exit" 2>/dev/null || echo 0)"' TERM
trap 'echo INT >>"$d/signals"; exit 0' INT
[ -f "$d/exit_now" ] && exit "$(cat "$d/exit_now")"
while :; do sleep 0.05; done
"""


class Rig:
    def __init__(self, tmp: Path) -> None:
        self.tmp = tmp
        self.stub_dir = tmp / "stub"
        self.stub_dir.mkdir()
        stub = self.stub_dir / "herdr"
        stub.write_text(STUB)
        stub.chmod(0o755)
        script = (IMG / "entrypoint.sh").read_text()
        assert SERVER_PATH in script, "entrypoint no longer starts /usr/local/bin/herdr server"
        self.entry = tmp / "entrypoint.sh"
        self.entry.write_text(script.replace(SERVER_PATH, f"{stub} server"))
        home = tmp / "home"
        home.mkdir()
        self.env = {"PATH": os.environ["PATH"], "HOME": str(home), "XDG_STATE_HOME": str(tmp / "s"),
                    "XDG_CACHE_HOME": str(tmp / "c"), "HN_ATTACH_STATE_DIR": str(tmp / "a")}
        self.proc: subprocess.Popen[str] | None = None

    def start(self) -> subprocess.Popen[str]:
        self.proc = subprocess.Popen(["bash", str(self.entry)], env=self.env, start_new_session=True,  # own group leader, like under tini
                                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        return self.proc

    def info(self) -> dict[str, int]:
        f = self.stub_dir / "info"
        deadline = time.monotonic() + 30  # the stub writes this as its first action; bound only protects a hung test
        while not f.exists():
            assert self.proc is not None and self.proc.poll() is None, "entrypoint exited before the server started"
            assert time.monotonic() < deadline, "server stub never started"
            time.sleep(0.02)
        return {k: int(v) for k, v in (kv.split("=") for kv in f.read_text().split())}

    def cleanup(self) -> None:
        f = self.stub_dir / "info"
        if f.exists():
            try:
                os.kill(self.info()["pid"], signal.SIGKILL)
            except (ProcessLookupError, AssertionError):
                pass
        if self.proc is not None:
            if self.proc.poll() is None:
                os.killpg(self.proc.pid, signal.SIGKILL)
            self.proc.wait()
            if self.proc.stderr:
                self.proc.stderr.close()


@pytest.fixture
def rig(tmp_path: Path) -> Iterator[Rig]:
    r = Rig(tmp_path)
    try:
        yield r
    finally:
        r.cleanup()


def alive(pid: int) -> bool:
    try:
        stat = Path(f"/proc/{pid}/stat").read_text()
    except FileNotFoundError:
        return False
    return stat.rsplit(") ", 1)[1][0] != "Z"  # a zombie has exited


def test_server_is_a_session_leader_below_the_entrypoint(rig: Rig) -> None:
    proc = rig.start()
    i = rig.info()
    assert i["sid"] == i["pid"], "getsid(0) != getpid(): Herdr would show detached_server_daemon"
    assert i["pgrp"] == i["pid"]
    assert i["ppid"] == proc.pid  # the entrypoint (tini's child) stays the supervisor
    assert os.getsid(proc.pid) != i["sid"]  # the entrypoint itself is NOT in the server's session
    assert alive(proc.pid) and alive(i["pid"])


def test_sigterm_reaches_the_server_and_its_exit_status_propagates(rig: Rig) -> None:
    (rig.stub_dir / "term_exit").write_text("7")
    proc = rig.start()
    pid = rig.info()["pid"]
    proc.send_signal(signal.SIGTERM)  # what tini forwards on `podman stop` / pod deletion
    assert proc.wait(timeout=30) == 7
    assert (rig.stub_dir / "signals").read_text().split() == ["TERM"]
    assert not alive(pid)


def test_graceful_shutdown_status_zero(rig: Rig) -> None:
    proc = rig.start()
    pid = rig.info()["pid"]
    proc.send_signal(signal.SIGTERM)
    assert proc.wait(timeout=30) == 0
    assert not alive(pid)


def test_container_exits_when_the_server_exits(rig: Rig) -> None:
    (rig.stub_dir / "exit_now").write_text("3")
    proc = rig.start()
    assert proc.wait(timeout=30) == 3
    assert not alive(rig.info()["pid"])


def test_server_killed_by_a_signal_is_reported_as_128_plus_n(rig: Rig) -> None:
    proc = rig.start()
    os.kill(rig.info()["pid"], signal.SIGKILL)  # the server only, not the entrypoint
    assert proc.wait(timeout=30) == 128 + signal.SIGKILL
