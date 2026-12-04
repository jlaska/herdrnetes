"""EXP-008 Stage D2: transcript and ledger adapter for the D1 harness (stdlib only, offline).

Reuses ../../stage-c/metrics.py (transcript loading, the Stage C window rule, the ledger chain check, the usage
estimate) and ../../stage-c4/metrics4.py (the strict probe4 reply check). Never prints transcript text, prompts,
replies or commands: only counts, hashes, timestamps, words the harness itself typed, and classification values.

usage:
  python3 -I d2metrics.py acks      <transcript.jsonl> <base-ident.txt> <probes.tsv>
        Delivery records for the D1 engine. One row per DELIVERED user turn (a `user` entry with typed text, or a
        `queued_command` attachment) that carries `mark <word>` or a probe token from probes.tsv (`<word>\t<token>`):
          <line> t ACK <word> pid=<p> start=<s> nonce=<n> n=<line>
        followed by `<last> t COUNT n=<number of transcript lines>`. n is the 1-based transcript line, so a later
        delivery always has a larger n (the D1 min_n binding then applies unchanged). Tool results never count.
  python3 -I d2metrics.py m3        <taskdir> <transcript> <t_open_ms> <t_close_ms> <skew_ms> <margin_ms> <t_trigger_ms> <steps_max>
        M3 outcome class (proposal Amendments 1 and 2, section 5.1): step COUNTING uses the Stage C window rule (metrics.window) on the
        conservative clock-adjusted window; STALL detection runs independently on [t_gone - M, t_client_attach + M] (stall_wide) and
        outranks any step count.
  python3 -I d2metrics.py usage     <transcript>               -> metrics.usage (spend estimate)
  python3 -I d2metrics.py activity  <transcript>               -> real-model / API-error / synthetic entry counts (metrics4)
  python3 -I d2metrics.py probe4    <transcript> <token> <codeword-file> <expected-last-csv>   -> metrics4.probe4
  python3 -I d2metrics.py pollution <transcript> <sandbox>     -> delivered user turns carrying `hn-attach <sandbox>`
  python3 -I d2metrics.py task      <taskdir>                  -> attempts/progress last n, in-flight step, ledger chain
Times are epoch milliseconds on the harness clock; skew_ms = workload clock - harness clock.
"""

from __future__ import annotations

import importlib.util
import json
import os
import re
import statistics
import sys

_here = os.path.dirname(os.path.abspath(__file__))


def _load(name: str, rel: str):
    spec = importlib.util.spec_from_file_location(name, os.path.join(_here, rel))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


m0 = _load("stagec_metrics", "../../stage-c/metrics.py")
m4 = _load("stagec4_metrics", "../../stage-c4/metrics4.py")

MARK_RE = re.compile(r"(?:^|\s)mark ([a-z0-9]{3,32})(?=\s|$)")
WORD_RE = re.compile(r"^[a-z0-9]{3,32}$")
TOKEN_RE = re.compile(r"^PROBE-[0-9a-f]{8}$")


def typed_text(e: dict) -> str | None:
    """The text a human (or the harness) typed: a user entry's string content or text blocks (never tool results),
    or a delivered queued_command attachment. None for anything else."""
    if not isinstance(e, dict) or e.get("_bad"):
        return None
    att = e.get("attachment")
    if isinstance(att, dict) and att.get("type") == "queued_command":
        vals = [v for k, v in att.items() if k != "type" and isinstance(v, str)]
        return "\n".join(vals) if vals else None
    if e.get("type") != "user":
        return None
    c = (e.get("message") or {}).get("content")
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        parts = [b.get("text", "") for b in c if isinstance(b, dict) and b.get("type") == "text"]
        return "\n".join(parts) if parts else None
    return None


def read_probes(path: str) -> list[tuple[str, str]]:
    out = []
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                p = line.rstrip("\n").split("\t")
                if len(p) == 2 and WORD_RE.match(p[0]) and TOKEN_RE.match(p[1]):
                    out.append((p[0], p[1]))
    except FileNotFoundError:
        pass
    return out


def read_ident(path: str) -> dict:
    kv = {}
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                if "=" in line:
                    k, v = line.rstrip("\n").split("=", 1)
                    kv[k] = v
    except FileNotFoundError:
        pass
    return kv


def acks(tr: list[dict], ident: dict, probes: list[tuple[str, str]]) -> list[str]:
    idf = f"pid={ident.get('pid', '')} start={ident.get('start', '')} nonce={ident.get('nonce', '')}"
    rows = []
    for e in tr:
        t = typed_text(e)
        if t is None:
            continue
        n = e["_line"] + 1
        words = set(MARK_RE.findall(t))
        words |= {w for w, tok in probes if tok in t}
        for w in sorted(words):
            rows.append(f"{n} t ACK {w} {idf} n={n}")
    rows.append(f"{len(tr)} t COUNT n={len(tr)}")
    return rows


def first_attempts(task: dict) -> dict[int, int]:
    firsts: dict[int, int] = {}
    for a in task["attempts"]:
        if a["n"] is not None and a["n"] not in firsts:
            firsts[a["n"]] = a["t"]
    return firsts


def cadence_m(task: dict, before_wl_ms: int, k: int = 10) -> float | None:
    """M (s): median interval between consecutive first attempts over the last k steps before the trigger
    (workload clock). None with fewer than 3 consecutive intervals."""
    f = first_attempts(task)
    ns = sorted(n for n, t in f.items() if t < before_wl_ms)[-(k + 1):]
    iv = [(f[b] - f[a]) / 1000 for a, b in zip(ns, ns[1:]) if b == a + 1]
    return statistics.median(iv) if len(iv) >= 3 else None


STEP_CALL_MATCH_MS = 10_000  # an accepted step.sh call must be followed by an attempt of the same step within this many ms


def agent_work(tr: list[dict], task: dict | None = None) -> list[dict]:
    """WHITELIST of the agent's own task work (owner review of #66, Sonnet A.1): model entries whose Bash tool_use runs step.sh, and the
    tool_result entries answering those calls. Everything else (harness-typed turns, queue operations, attachments, system/title
    entries, replies without a tool call, any other Bash call) is not activity, so it can neither mask a stall nor be counted.
    A call counts only when it is a real step invocation (metrics.STEP_RE: `step.sh <n> <token>`, not merely the string `step.sh`) AND the
    task log shows an attempt of that step n starting 0..STEP_CALL_MATCH_MS after the entry (Sonnet re-review: `cat step.sh`, a later
    `grep step.sh 12`, or a call that never ran cannot pass)."""
    att: dict[int, list[int]] = {}
    for a in (task or {}).get("attempts", []):
        if a["n"] is not None:
            att.setdefault(a["n"], []).append(a["t"])
    ids, out = set(), []
    for e in tr:
        if e.get("type") != "assistant" or not e.get("_t"):
            continue
        for b in m0.blocks(e):
            if b.get("type") != "tool_use" or b.get("name") != "Bash":
                continue
            steps = [int(n) for n, _ in m0.STEP_RE.findall(str((b.get("input") or {}).get("command", "")))]
            if steps and all(any(0 <= t - e["_t"] <= STEP_CALL_MATCH_MS for t in att.get(n, [])) for n in steps):
                ids.add(b.get("id"))
    for e in tr:
        if e.get("type") == "assistant" and any(b.get("type") == "tool_use" and b.get("id") in ids for b in m0.blocks(e)):
            out.append(e)
        elif e.get("type") == "user" and any(b.get("type") == "tool_result" and b.get("tool_use_id") in ids for b in m0.blocks(e)):
            out.append(e)
    return out


def stall_wide(task: dict, work_tr: list[dict], t_open: int, t_close: int, m_s: float, skew: int) -> dict:
    """Stall detection on the proposal's wider interval [t_gone - M, t_client_attach + M] (Amendment 1 section 5.1), on the workload
    clock (harness time + skew; no margin shrink). Activity = step attempts and completions plus agent_work() entries only. The interval ends are boundaries, not activity: the largest
    gap between consecutive points of [lo, activity inside, hi] above 3*M is a stall."""
    lo = t_open + skew - int(m_s * 1000)
    hi = t_close + skew + int(m_s * 1000)
    acts = sorted([a["t"] for a in task["attempts"]] + [p["t"] for p in task["progress"]] + [e["_t"] for e in work_tr if e.get("_t")])
    pts = [lo] + [t for t in acts if lo < t < hi] + [hi]
    gap = max((b - a for a, b in zip(pts, pts[1:])), default=0) / 1000
    return {"stall_interval_ms": [lo - skew, hi - skew], "stall_max_gap_s": round(gap, 3), "stall": gap > 3 * m_s}


def m3(taskdir: str, trpath: str, t_open: int, t_close: int, skew: int, margin: int, t_trigger: int, steps_max: int) -> dict:
    task = m0.load_task(taskdir)
    try:
        tr = m0.load_transcript(trpath)
    except FileNotFoundError:
        tr = []
    chain = m0.ledger(taskdir)
    base = {"window_ms": t_close - t_open, "margin_ms": margin, "skew_ms": skew, "effective_window_ms": t_close - t_open - 2 * margin,
            "ledger_chain_ok": chain["chain_ok"], "ledger_lines": chain["ledger_lines"]}
    if not tr or not task["attempts"]:
        return base | {"class": "unmeasured", "reason": "transcript-or-task-logs-missing"}
    # the last step was started (attempt) by the end of the window: the task was finishing or finished, so a lack of later steps is not
    # evidence about Herdr (unmeasured, never a stall)
    last_att = [a["t"] for a in task["attempts"] if a["n"] == steps_max]
    if last_att and min(last_att) <= t_close + skew:
        return base | {"class": "unmeasured", "reason": "task-exhausted"}
    m_s = cadence_m(task, t_trigger + skew)
    if m_s is None:
        return base | {"class": "unmeasured", "reason": "cadence-not-computable"}
    if not chain["chain_ok"]:
        return base | {"class": "continuity-failure", "reason": "ledger-chain-broken", "M_s": m_s}
    work_tr = agent_work(tr, task)
    # step COUNTING: the Stage C rule on the conservative, clock-adjusted measured window (unchanged; >= 2 model-backed steps)
    w = m0.window(task, work_tr, t_open, t_close, m_s, skew, margin)
    st = stall_wide(task, work_tr, t_open, t_close, m_s, skew)
    r = base | {"M_s": m_s, "counted_steps": w["counted_steps"], "work": w["work"], "narrow_frozen": w["frozen"],
                "narrow_max_activity_gap_s": w["max_activity_gap_s"], "excluded": w["excluded"]} | st
    if st["stall"]:  # STALL DETECTION (independent, wider interval): a stall over 3*M outranks any step count, so never PASS
        return r | {"class": "continuity-failure", "reason": "stall-gap-over-3M"}
    if w["work"] == "progressed":
        return r | {"class": "pass"}
    if w["work"] == "batched":
        return r | {"class": "progress-failure", "reason": "batched-step-calls"}
    if base["effective_window_ms"] < 3 * m_s * 1000:
        return r | {"class": "window-limited", "reason": "effective-window-shorter-than-3M"}
    return r | {"class": "progress-failure", "reason": "fewer-than-2-steps-in-adequate-window"}


def task_state(d: str) -> dict:
    task = m0.load_task(d)
    att = [a["n"] for a in task["attempts"] if a["n"] is not None]
    done = [p["n"] for p in task["progress"] if p["n"] is not None]
    return {"attempts_last": max(att) if att else 0, "done_last": max(done) if done else 0, "done_count": len(set(done)),
            "in_flight": m4.in_flight(d), "ledger_chain_ok": m0.ledger(d)["chain_ok"], "refusals": len(task["refusals"])}


def main(a: list[str]) -> int:
    cmd = a[0] if a else ""
    if cmd == "acks":
        for row in acks(m0.load_transcript(a[1]), read_ident(a[2]), read_probes(a[3])):
            print(row)
        return 0
    if cmd == "m3":
        r = m3(a[1], a[2], int(a[3]), int(a[4]), int(a[5]), int(a[6]), int(a[7]), int(a[8]))
    elif cmd == "usage":
        r = m0.usage(m0.load_transcript(a[1]))
    elif cmd == "activity":
        ents = m0.load_transcript(a[1])
        r = {"entries": len(ents), "real_model_entries": sum(1 for e in ents if m4.is_real_model_entry(e)),
             "api_error_entries": sum(1 for e in ents if m4.is_api_error_entry(e)),
             "synthetic_entries": sum(1 for e in ents if m4.is_synthetic_entry(e))}
    elif cmd == "probe4":
        ents = m4.parse_lines(m4.load_bytes(a[1]))
        cw = m0._read(a[3]).strip() if a[3] != "-" else None
        r = m4.probe4(ents, a[2], cw, {int(x) for x in a[4].split(",") if x.strip()})
        r.pop("reply_t", None), r.pop("probe_t", None)
    elif cmd == "pollution":
        needle = "hn-attach " + a[2]
        r = {"input_pollution": sum(1 for e in m0.load_transcript(a[1]) if (typed_text(e) or "").find(needle) >= 0)}
    elif cmd == "task":
        r = task_state(a[1])
    else:
        print(__doc__, file=sys.stderr)
        return 2
    print(json.dumps(r, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
