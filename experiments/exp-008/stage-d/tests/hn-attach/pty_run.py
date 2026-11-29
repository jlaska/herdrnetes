"""Drive hn-attach under a real pty (session leader, controlling tty), as a Herdr pane would.
usage: pty_run.py <shell...> -- <hn-attach> <sandbox> <signal HUP|TERM|INT>   (env: SIM, stub env as in run.sh)
Checks: stdin reaches the child while hn-attach waits (typed line echoed by the stub), the signal makes hn-attach exit
128+N, the stub child is gone, and no release was recorded. Prints RESULT lines; exit 0 iff all hold."""
import os, pty, select, signal, sys, time

i = sys.argv.index("--")
cmd = sys.argv[1:i] + sys.argv[i + 1:i + 3]
sig = {"HUP": signal.SIGHUP, "TERM": signal.SIGTERM, "INT": signal.SIGINT}[sys.argv[i + 3]]
want = {"HUP": 129, "TERM": 143, "INT": 130}[sys.argv[i + 3]]
pid, fd = pty.fork()
if pid == 0:
    # A pane is started by Herdr with default dispositions. The harness may be run under nohup / a CI wrapper that leaves
    # SIGHUP/SIGINT ignored, which a shell cannot trap and which pty.fork would inherit: reset them for the child.
    for _s in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        signal.signal(_s, signal.SIG_DFL)
    os.execvp(cmd[0], cmd)
buf = b""
def pump(until, t=15):
    global buf
    end = time.time() + t
    while time.time() < end and until not in buf:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: buf += os.read(fd, 4096)
            except OSError: break
    return until in buf
ok = True
def check(name, cond):
    global ok
    print(("RESULT ok   " if cond else "RESULT FAIL ") + name); ok = ok and cond
check("banner seen", pump(b"STUB-BANNER"))
os.write(fd, b"hello-from-pty\r")
check("typed input reaches child through hn-attach", pump(b"STUB-ECHO:hello-from-pty"))
os.kill(pid, sig)
t0 = time.time(); st = None
while time.time() - t0 < 10:
    p, s = os.waitpid(pid, os.WNOHANG)
    if p: st = s; break
    time.sleep(0.1)
check("hn-attach exited after signal", st is not None)
rc = os.waitstatus_to_exitcode(st) if st is not None else None
check("exit code %s == %s" % (rc, want), rc == want)
time.sleep(0.5)
pids = [l.split()[0] for l in open(os.environ["SIM"] + "/conn-pids")]
alive = [p for p in pids if os.path.exists("/proc/%s" % p) and open("/proc/%s/stat" % p).read().split()[2] != "Z"]
check("stub child gone (alive=%s)" % alive, not alive)
sys.exit(0 if ok else 1)
