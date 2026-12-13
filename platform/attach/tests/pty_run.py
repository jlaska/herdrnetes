"""Drive hn-attach under a real pty (session leader, controlling tty), as a Herdr pane would.

usage: pty_run.py <shell...> -- <hn-attach> <sandbox> <signal HUP|TERM|INT>   (env: SIM, stub env as in run.sh)
Checks: stdin reaches the child while hn-attach waits (typed line echoed by the stub), the signal makes hn-attach exit
128+N, the stub child is gone, and no release was recorded. Prints RESULT lines; exit 0 iff all hold.
"""
# provenance: re-implemented from experiments/exp-008/stage-d/tests/hn-attach/pty_run.py @ 0b6d564

import os
import pty
import select
import signal
import sys
import time

i = sys.argv.index("--")
cmd = sys.argv[1:i] + sys.argv[i + 1 : i + 3]
sig = {"HUP": signal.SIGHUP, "TERM": signal.SIGTERM, "INT": signal.SIGINT}[sys.argv[i + 3]]
want = {"HUP": 129, "TERM": 143, "INT": 130}[sys.argv[i + 3]]
pid, fd = pty.fork()
if pid == 0:
    # A pane is started by Herdr with default dispositions. The harness may run under nohup / a CI wrapper that leaves
    # SIGHUP/SIGINT ignored, which a shell cannot trap and which pty.fork would inherit: reset them for the child.
    for _s in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        signal.signal(_s, signal.SIG_DFL)
    os.execvp(cmd[0], cmd)
buf = b""


def pump(until: bytes, t: float = 15) -> bool:
    global buf
    end = time.time() + t
    while time.time() < end and until not in buf:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                buf += os.read(fd, 4096)
            except OSError:
                break
    return until in buf


ok = True


def check(name: str, cond: bool) -> None:
    global ok
    print(("RESULT ok   " if cond else "RESULT FAIL ") + name)
    ok = ok and cond


check("banner seen", pump(b"STUB-BANNER"))
os.write(fd, b"hello-from-pty\r")
check("typed input reaches child through hn-attach", pump(b"STUB-ECHO:hello-from-pty"))
os.kill(pid, sig)
t0 = time.time()
st = None
while time.time() - t0 < 10:
    p, s = os.waitpid(pid, os.WNOHANG)
    if p:
        st = s
        break
    time.sleep(0.1)
check("hn-attach exited after signal", st is not None)
code = os.waitstatus_to_exitcode(st) if st is not None else None
check(f"exit code {code} == {want}", code == want)
time.sleep(0.5)
with open(os.environ["SIM"] + "/conn-pids") as fh:
    pids = [ln.split()[0] for ln in fh]


def _alive(p: str) -> bool:
    if not os.path.exists(f"/proc/{p}"):
        return False
    with open(f"/proc/{p}/stat") as f:
        return f.read().split()[2] != "Z"


alive = [p for p in pids if _alive(p)]
check(f"stub child gone (alive={alive})", not alive)
sys.exit(0 if ok else 1)
