"""Scripted terminal client for the local Herdr harness: runs `herdr` (the TUI client) on a pty of fixed geometry.
usage: client.py <pidfile> <outfile> <fifo> <rows> <cols> -- <cmd...>
- Sets the pty window size BEFORE exec, so the client reports a non-zero terminal area (Herdr only starts deferred
  resume commands once a client has reported one: src/app/agent_resume.rs:98-103).
- Appends everything the client draws to <outfile> (drained, so it never blocks).
- Lines written to <fifo> are keystrokes to send:  `send <text>` (text sent verbatim, "\\r" -> Enter, "\\x1b" -> Esc).
- Exits when the child exits or on SIGTERM/SIGHUP (then hangs the child up). Writes its own pid to <pidfile>."""
import fcntl, os, pty, select, signal, struct, sys, termios

pidfile, outfile, fifo, rows, cols = sys.argv[1:6]
cmd = sys.argv[sys.argv.index("--") + 1:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(cmd[0], cmd)
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", int(rows), int(cols), 0, 0))
os.kill(pid, signal.SIGWINCH)
open(pidfile, "w").write("%d %d\n" % (os.getpid(), pid))
stop = []
for s in (signal.SIGTERM, signal.SIGHUP):
    signal.signal(s, lambda *_: stop.append(1))
try: os.mkfifo(fifo)
except FileExistsError: pass
ff = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)  # RDWR: no EOF spin when a writer closes
out = open(outfile, "ab", buffering=0)
buf = b""
while not stop:
    r, _, _ = select.select([fd, ff], [], [], 0.3)
    if fd in r:
        try: d = os.read(fd, 65536)
        except OSError: break
        if not d: break
        out.write(d)
    if ff in r:
        d = os.read(ff, 4096)
        buf += d
        while b"\n" in buf:
            line, buf = buf.split(b"\n", 1)
            if line.startswith(b"send "):
                os.write(fd, line[5:].decode().encode().decode("unicode_escape").encode("latin-1"))
    p, _ = os.waitpid(pid, os.WNOHANG)
    if p: break
try: os.kill(pid, signal.SIGHUP)
except ProcessLookupError: pass
