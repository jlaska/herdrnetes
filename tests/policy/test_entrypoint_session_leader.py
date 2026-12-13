"""Herdr image entrypoint (#142): the server must be a session leader (getsid == getpid), receive SIGTERM from the
init process, and decide the container's exit. Runs the real entrypoint.sh against a fake `herdr` server; only the
absolute server path is rewritten to the stub. Linux only (/proc). The entrypoint is started as its own process-group
leader because that is how tini starts it, and that is exactly the case where a plain `exec setsid` would fork."""
from __future__ import annotations

import os
import signal
import subprocess
import sys
import time
from collections.abc import Iterator
from pathlib import Path

import pytest

IMG = Path(__file__).resolve().parents[2] / "platform" / "images" / "herdr"
SERVER_PATH = "/usr/local/bin/herdr server"
pytestmark = pytest.mark.skipif(not Path("/proc/self/stat").exists(), reason="needs /proc")

# The fake server is Python, not sh: a bash/sh script ignores SIGQUIT by itself, which would hide what was inherited.
STUB = r'''#!%(python)s -I
import os, signal, sys, time
d = os.path.dirname(os.path.abspath(__file__))

def put(name, text):
    with open(os.path.join(d, name), "w") as f:
        f.write(text)

stat = open("/proc/self/stat").read().rsplit(") ", 1)[1].split()   # state ppid pgrp session ...
sigign = [ln.split()[1] for ln in open("/proc/self/status") if ln.startswith("SigIgn:")][0]
put("sigign", sigign + "\n")
put("stdin", os.readlink("/proc/self/fd/0") + "\n")

def code():
    try:
        return int(open(os.path.join(d, "term_exit")).read())
    except FileNotFoundError:
        return 0

def on(name, status):
    def h(*_):
        with open(os.path.join(d, "signals"), "a") as f:
            f.write(name + "\n")
        os._exit(status())
    return h

signal.signal(signal.SIGTERM, on("TERM", code))
signal.signal(signal.SIGINT, on("INT", lambda: 0))
put("info.tmp", "pid=%%d ppid=%%s pgrp=%%s sid=%%s\n" %% (os.getpid(), stat[1], stat[2], stat[3]))
os.rename(os.path.join(d, "info.tmp"), os.path.join(d, "info"))
if os.path.exists(os.path.join(d, "exit_now")):
    sys.exit(int(open(os.path.join(d, "exit_now")).read()))
while True:
    time.sleep(0.05)
'''


def _default_signals() -> None:
    for sig in (signal.SIGINT, signal.SIGQUIT):
        signal.signal(sig, signal.SIG_DFL)


class Rig:
    def __init__(self, tmp: Path) -> None:
        self.tmp = tmp
        self.stub_dir = tmp / "stub"
        self.stub_dir.mkdir()
        stub = self.stub_dir / "herdr"
        stub.write_text(STUB % {"python": sys.executable})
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

    def start(self, stdin: int = subprocess.DEVNULL) -> subprocess.Popen[str]:
        self.proc = subprocess.Popen(["bash", str(self.entry)], env=self.env, start_new_session=True,  # own group leader, like under tini
                                     preexec_fn=_default_signals,  # a runner may ignore INT/QUIT; tini starts the script with defaults
                                     stdin=stdin, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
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


@pytest.mark.parametrize("term_exit", [0, 7])
def test_sigterm_reaches_the_server_and_its_exit_status_propagates(rig: Rig, term_exit: int) -> None:
    (rig.stub_dir / "term_exit").write_text(str(term_exit))
    proc = rig.start()
    pid = rig.info()["pid"]
    proc.send_signal(signal.SIGTERM)  # what tini forwards on `podman stop` / pod deletion
    assert proc.wait(timeout=30) == term_exit
    assert (rig.stub_dir / "signals").read_text().split() == ["TERM"]
    assert not alive(pid)


def test_sigint_and_sigquit_are_not_inherited_as_ignored(rig: Rig) -> None:
    # A bare `cmd &` in a non-interactive shell starts the job with SIGINT/SIGQUIT ignored; that survives exec.
    rig.start()
    rig.info()
    sigign = int((rig.stub_dir / "sigign").read_text().strip(), 16)
    assert not sigign & (1 << (signal.SIGINT - 1)), "server inherited SIGINT ignored"
    assert not sigign & (1 << (signal.SIGQUIT - 1)), "server inherited SIGQUIT ignored"


def test_sigint_is_forwarded_to_the_server(rig: Rig) -> None:
    proc = rig.start()
    rig.info()
    proc.send_signal(signal.SIGINT)
    assert proc.wait(timeout=30) == 0
    assert (rig.stub_dir / "signals").read_text().split() == ["INT"]


def test_stdin_is_inherited_not_replaced_by_dev_null(rig: Rig) -> None:
    r, w = os.pipe()
    try:
        proc = rig.start(stdin=r)
        rig.info()
        assert (rig.stub_dir / "stdin").read_text().startswith("pipe:")
        proc.send_signal(signal.SIGTERM)
        proc.wait(timeout=30)
    finally:
        os.close(r)
        os.close(w)


def test_repeated_signals_still_exit_with_the_server_status(rig: Rig) -> None:
    (rig.stub_dir / "term_exit").write_text("7")
    proc = rig.start()
    pid = rig.info()["pid"]
    for sig in (signal.SIGTERM, signal.SIGTERM, signal.SIGHUP):
        try:
            proc.send_signal(sig)
        except ProcessLookupError:
            break
    assert proc.wait(timeout=30) in (7, 128 + signal.SIGHUP)  # HUP may reach a stub that has no HUP trap
    assert not alive(pid)


def test_early_signal_is_held_and_delivered_once_the_server_exists(rig: Rig) -> None:
    # A `date` stub on PATH blocks the prologue (log() calls it), after the traps are installed and before the
    # server exists; the signal is sent there, then the prologue is released.
    (rig.stub_dir / "term_exit").write_text("7")
    bindir = rig.tmp / "bin"
    bindir.mkdir()
    slow = bindir / "date"
    slow.write_text(f'#!/bin/sh\ntouch "{rig.tmp}/in_prologue"\nwhile [ ! -f "{rig.tmp}/release" ]; do sleep 0.02; done\nexec /usr/bin/env -i /bin/date "$@"\n')
    slow.chmod(0o755)
    rig.env["PATH"] = f"{bindir}:{rig.env['PATH']}"
    proc = rig.start()
    deadline = time.monotonic() + 30
    while not (rig.tmp / "in_prologue").exists():
        assert time.monotonic() < deadline and proc.poll() is None
        time.sleep(0.02)
    assert not (rig.stub_dir / "info").exists()  # no server yet
    proc.send_signal(signal.SIGTERM)
    (rig.tmp / "release").write_text("")
    # Held, then delivered to the server once it existed: 7 if the stub had its trap, 143 if TERM arrived before
    # the stub installed it (default action, documented in the entrypoint). Never lost: the server must end.
    assert proc.wait(timeout=30) in (7, 128 + signal.SIGTERM)
    info = rig.stub_dir / "info"  # absent when TERM killed the stub before it started
    if info.exists():
        assert not alive(int(dict(kv.split("=") for kv in info.read_text().split())["pid"]))


def test_status_is_not_lost_when_the_server_exits_right_after_a_trapped_signal(tmp_path: Path) -> None:
    for n in range(40):
        d = tmp_path / f"i{n}"
        d.mkdir()
        r = Rig(d)
        try:
            (r.stub_dir / "term_exit").write_text("7")
            proc = r.start()
            r.info()
            proc.send_signal(signal.SIGTERM)
            assert proc.wait(timeout=30) == 7, f"status lost on iteration {n}"
        finally:
            r.cleanup()


def test_container_exits_when_the_server_exits(rig: Rig) -> None:
    (rig.stub_dir / "exit_now").write_text("3")
    proc = rig.start()
    assert proc.wait(timeout=30) == 3
    assert not alive(rig.info()["pid"])


def test_server_killed_by_a_signal_is_reported_as_128_plus_n(rig: Rig) -> None:
    proc = rig.start()
    os.kill(rig.info()["pid"], signal.SIGKILL)  # the server only, not the entrypoint
    assert proc.wait(timeout=30) == 128 + signal.SIGKILL
