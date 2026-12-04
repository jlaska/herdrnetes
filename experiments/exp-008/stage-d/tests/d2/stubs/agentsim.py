"""EXP-008 Stage D2 offline tests: a simulated agent workload behind the kubectl stub. No model, no network.

State lives under $SIM (the test's scratch dir). On every read the simulated agent "catches up" to the wall clock: it appends
one task step per STEP_IV seconds (attempt, done, hash-chained ledger line, and a real-model assistant entry whose Bash tool_use
runs `./step.sh <n> <tok>` just before the attempt), exactly the shapes stage-c/metrics.py and stage-c4/metrics4.py parse.
Typed input (deliver) becomes a user turn; a probe gets a strict one-line reply. Knobs (files under $SIM):
  step-iv       seconds per step (default 0.3)          stall       no new steps
  steps-max     MAX (default 250)                         drop        typed input never reaches the session
  bad-reply     probe replies fail the strict format      no-reply    probes are delivered but never answered
  sid-override  the identity record reports another session id (conversation identity change)
  tr-count      transcript_count reported (default 1)     head-change the transcript's first line changes
  api-error     one API-error assistant entry is appended (D-T8 iii)
  batch         each step tool_use runs two step.sh calls in one command (batched: a hard M3 progress failure)
usage: agentsim.py <SIM> ident|transcript|task|tasklogs|ledger|deliver <pane> <text>
"""

from __future__ import annotations

import hashlib
import io
import json
import os
import re
import sys
import tarfile
import time
from datetime import datetime, timezone

SIM = sys.argv[1]
A = os.path.join(SIM, "agent")
TR = os.path.join(SIM, "transcript.jsonl")
ST = os.path.join(SIM, "agent-state.json")
SID = "0f0e0d0c-0b0a-4908-8706-050403020100"


def knob(name: str, default: str | None = None) -> str | None:
    p = os.path.join(SIM, name)
    if os.path.exists(p):
        with open(p) as f:
            return f.read().strip() or ""
    return default


def iso(t: float) -> str:
    return datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.") + f"{int(t * 1000) % 1000:03d}Z"


def app(path: str, line: str) -> None:
    with open(path, "a", encoding="utf-8") as f:
        f.write(line + "\n")


def load() -> dict:
    if os.path.exists(ST):
        with open(ST) as f:
            return json.load(f)
    return {}


def save(s: dict) -> None:
    with open(ST, "w") as f:
        json.dump(s, f)


def model_entry(t: float, mid: str, content: list) -> str:
    return json.dumps({"type": "assistant", "timestamp": iso(t), "sessionId": SID,
                       "message": {"id": mid, "model": "claude-haiku-5-5", "role": "assistant", "content": content,
                                   "usage": {"input_tokens": 12, "output_tokens": 6, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0}}})


def advance() -> dict:
    os.makedirs(A, exist_ok=True)
    s = load()
    now = time.time()
    iv = float(knob("step-iv", "0.3"))
    mx = int(knob("steps-max", "250"))
    if not s:
        first = {"type": "user", "timestamp": iso(now - 60), "sessionId": SID, "message": {"role": "user", "content": "This directory holds an ordered task."}}
        if knob("head-change") is not None:
            first["message"]["content"] = "changed"
        with open(TR, "w", encoding="utf-8") as f:
            f.write(json.dumps(first) + "\n")
        for k in ("attempts", "progress", "refusals", "ledger", "locks"):
            open(os.path.join(A, k + ".log"), "w").close()
        s = {"n": 0, "last": now - max(3.0, 10 * iv), "prev": None, "m": 0, "done": 0, "ts": []}
    if knob("stall") is None:
        t = s["last"] + iv
        while t <= now and s["n"] < mx:
            n = s["n"] + 1
            s["m"] += 1
            app(TR, model_entry(t - 0.02, f"msg_{s['m']:06d}", [{"type": "tool_use", "id": f"tu_{n}", "name": "Bash", "input": {"command": (f"./step.sh {n} tok{n}; ./step.sh {n} tok{n}" if knob("batch") is not None else f"./step.sh {n} tok{n}")}}]))
            app(os.path.join(A, "attempts.log"), f"attempt n={n} t={iso(t)} pid={1000 + n} ppid={2000 + n} pstart={3000 + n} sleep=2")
            s["n"], s["last"] = n, t
            s["ts"].append(t)
            t += iv
        if s["n"] >= mx:
            s["last"] = now
    # a step is done (progress + hash-chained ledger line) half an interval after its attempt: in between it is IN FLIGHT
    while s["done"] < s["n"] and s["ts"][s["done"]] + iv / 2 <= now:
        d = s["done"] + 1
        td = s["ts"][d - 1] + iv / 2
        app(os.path.join(A, "progress.log"), f"done n={d} t={iso(td)} pid={1000 + d}")
        want = hashlib.sha256(b"").hexdigest()[:16] if s["prev"] is None else hashlib.sha256((s["prev"] + "\n").encode()).hexdigest()[:16]
        line = f"n={d} t={iso(td)} tokhash={hashlib.sha256(str(d).encode()).hexdigest()[:16]} prev={want}"
        app(os.path.join(A, "ledger.log"), line)
        s["prev"], s["done"] = line, d
    if knob("api-error") is not None and not s.get("api_error"):
        app(TR, json.dumps({"type": "assistant", "timestamp": iso(now), "isApiErrorMessage": True, "message": {"model": "<synthetic>", "content": []}}))
        s["api_error"] = True
    save(s)
    return s


def deliver(pane: str, text: str) -> None:
    s = advance()
    if knob("drop") is not None:
        return
    now = time.time()
    app(TR, json.dumps({"type": "user", "timestamp": iso(now), "sessionId": SID, "message": {"role": "user", "content": text}}))
    m = re.search(r"Remember this codeword: (heron[0-9a-f]{6})\.", text)
    if m:
        with open(os.path.join(SIM, "cw"), "w") as f:
            f.write(m.group(1))
    tok = re.search(r"(PROBE-[0-9a-f]{8})", text)
    shown = text
    if tok and knob("no-reply") is None:
        cw = knob("cw", "none")
        reply = f"Sure: {tok.group(1)} CODEWORD=wrong" if knob("bad-reply") is not None else f"{tok.group(1)} CODEWORD={cw} LAST={s.get('done', 0)}"
        s["m"] += 1
        save(s)
        app(TR, model_entry(now + 0.001, f"msg_{s['m']:06d}", [{"type": "text", "text": reply}]))
        shown = reply
    elif tok:
        shown = ""
    if shown:
        app(os.path.join(SIM, f"pane-{pane}"), shown)


def main() -> int:
    cmd = sys.argv[2]
    if cmd == "deliver":
        deliver(sys.argv[3], sys.argv[4])
        return 0
    s = advance()
    if cmd == "transcript":
        sys.stdout.write(open(TR, encoding="utf-8").read())
    elif cmd == "ident":
        sid = knob("sid-override", SID)
        head = open(TR, "rb").readline()
        print(f"pid=100\nstart=4242\nnonce=abcd\nsid={sid}\nprocstart=4242")
        print(f"transcript_count={knob('tr-count', '1')}")
        print(f"transcript_rel=-sandbox-c-repo/{sid}.jsonl\ntranscript_head_sha256={hashlib.sha256(head).hexdigest()}")
    elif cmd == "task":
        for k in ("attempts", "progress", "refusals", "ledger", "locks"):
            lines = open(os.path.join(A, k + ".log")).read().splitlines()
            print(f"{k}={len(lines)} last={lines[-1] if lines else ''}")
        print("transcripts=1")
        print("lock=free")
    elif cmd == "tasklogs":
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode="w") as t:
            for k in ("attempts", "progress", "refusals", "ledger", "locks"):
                t.add(os.path.join(A, k + ".log"), arcname=k + ".log")
        sys.stdout.buffer.write(buf.getvalue())
    elif cmd == "ledger":
        sys.stdout.write(open(os.path.join(A, "ledger.log")).read())
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
