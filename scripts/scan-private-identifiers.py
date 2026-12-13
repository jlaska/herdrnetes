#!/usr/bin/env python3
"""Scan git-tracked files for private-range addresses and internal hostnames.

Exit 0 when every hit is allowlisted (reviewed synthetic); exit 1 on unreviewed hits.
Usage: scan-private-identifiers.py [--root DIR] [--allowlist FILE] [--self-test]

Allowlist (scripts/private-identifiers-allowlist.txt): lines of
"exact-repo-relative-path<TAB>value<TAB>reason". Semantics: per file AND per value;
paths are exact (glob characters are rejected). Matching is case-insensitive.
Placeholder convention for sanitized real identifiers: <private-ip>, <pod-ip-N>
(existing <ip> is acceptable); never put real values in the allowlist.
The scanner and the allowlist are excluded by exact repo-relative path. Stdlib only.
"""
import os
import re
import subprocess
import sys
import tempfile

SELF = "scripts/scan-private-identifiers.py"
ALLOW_REL = "scripts/private-identifiers-allowlist.txt"
PATTERNS = {
    "ipv4-private": re.compile(r"(?<![0-9.])(10(?:\.\d{1,3}){3}|172\.(?:1[6-9]|2\d|3[01])(?:\.\d{1,3}){2}|192\.168(?:\.\d{1,3}){2}|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])(?:\.\d{1,3}){2})(?![0-9])"),
    "ipv6-ula-or-linklocal": re.compile(r"(?<![0-9a-f:])(f[cd][0-9a-f]{2}:[0-9a-f:]{2,}|fe[89ab][0-9a-f]:[0-9a-f:]{2,})", re.I),
    "internal-host": re.compile(r"\b((?:[a-z0-9-]+\.)+(?:ts\.net|lan|internal|home|corp|local|localdomain|intranet))(?![a-z0-9-])", re.I),
}

def load_allow(path):
    out = set()
    if os.path.exists(path):
        for ln in open(path, encoding="utf-8"):
            if ln.strip() and not ln.startswith("#"):
                p = ln.rstrip("\n").split("\t")
                if len(p) < 3 or re.search(r"[*?\[\]]", p[0]):
                    raise SystemExit(f"bad allowlist line (need exact path, value, reason): {ln!r}")
                out.add((p[0], p[1].lower()))
    return out

def files(root):
    r = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True)
    if r.returncode != 0:
        raise SystemExit("git ls-files failed: " + r.stderr.decode(errors="replace"))
    return [f for f in r.stdout.decode().split("\0") if f]

def scan(root, allow_path):
    allow = load_allow(allow_path)
    hits, skipped = [], []
    for rel in files(root):
        if rel in (SELF, ALLOW_REL):
            continue
        try:
            text = open(os.path.join(root, rel), encoding="utf-8").read()
        except (OSError, UnicodeDecodeError) as e:
            skipped.append((rel, type(e).__name__))
            continue
        for n, line in enumerate(text.splitlines(), 1):
            for kind, rx in PATTERNS.items():
                for m in rx.finditer(line):
                    v = m.group(1)
                    if v.lower().endswith(".cluster.local"):
                        continue  # default Kubernetes service DNS suffix, not an identifier
                    if (rel, v.lower()) not in allow:
                        hits.append((rel, n, kind, v))
    return hits, skipped

def _mk(d, files_):
    subprocess.run(["git", "init", "-q", d], check=True)
    for name, body in files_.items():
        p = os.path.join(d, name)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        open(p, "w").write(body)
    subprocess.run(["git", "-C", d, "add", "-A"], check=True)

def self_test():
    here = os.path.dirname(os.path.abspath(__file__))
    repo = os.path.dirname(here)
    with tempfile.TemporaryDirectory() as d:
        _mk(d, {"ok.txt": "synthetic 192.0.2.5 and 10.1.2.3 ok\n",
                ALLOW_REL: "ok.txt\t10.1.2.3\tsynthetic test literal\n"})
        al = os.path.join(d, ALLOW_REL)
        assert scan(d, al)[0] == [], "allowlisted synthetic must pass"
    cases = {"cidr 10.9.8.7/24": "10.9.8.7", "UPPER Box.TS.NET x": "Box.TS.NET",
             "ula fd12:3456::1": "fd12:3456::1", "ll fe80::1": "fe80::1",
             "https://h1.lan.:8080/x https://h2.corp:99": "h2.corp",
             "mdns printer.local.": "printer.local", "x a.localdomain y": "a.localdomain",
             "a.intranet": "a.intranet", "172.20.1.1": "172.20.1.1", "100.100.1.1": "100.100.1.1"}
    for text, want in cases.items():
        with tempfile.TemporaryDirectory() as d:
            _mk(d, {"bad.txt": text + "\n"})
            got = {h[3] for h in scan(d, os.path.join(d, ALLOW_REL))[0]}
            assert want in got, (text, got)
    with tempfile.TemporaryDirectory() as d:  # allowlist is per-path, exact
        _mk(d, {"ok.txt": "10.1.2.3\n", "sub/ok.txt": "10.1.2.3\n",
                ALLOW_REL: "ok.txt\t10.1.2.3\tr\n"})
        assert [h[0] for h in scan(d, os.path.join(d, ALLOW_REL))[0]] == ["sub/ok.txt"]
        open(os.path.join(d, ALLOW_REL), "w").write("*.txt\t10.1.2.3\tr\n")
        try:
            scan(d, os.path.join(d, ALLOW_REL))
            raise AssertionError("glob accepted")
        except SystemExit:
            pass
    with tempfile.TemporaryDirectory() as d:  # unreadable/non-UTF8 counted
        _mk(d, {"b.bin": ""})
        open(os.path.join(d, "b.bin"), "wb").write(b"\xff\xfe\x00")
        assert scan(d, os.path.join(d, ALLOW_REL))[1] == [("b.bin", "UnicodeDecodeError")]
    rc = main(["--root", repo])
    assert rc == 0, "full scan of this repo must exit 0"
    print("scan-private-identifiers: self-test PASS")

def main(a):
    if "--self-test" in a:
        return self_test()
    here = os.path.dirname(os.path.abspath(__file__))
    root = a[a.index("--root") + 1] if "--root" in a else os.path.dirname(here)
    al = a[a.index("--allowlist") + 1] if "--allowlist" in a else os.path.join(root, ALLOW_REL)
    hits, skipped = scan(root, al)
    for rel, n, kind, v in hits:
        print(f"UNREVIEWED {kind}: {rel}:{n}: {v}")
    for rel, why in skipped:
        print(f"WARNING skipped {rel} ({why})", file=sys.stderr)
    print(f"scan-private-identifiers: {len(hits)} unreviewed hit(s), {len(skipped)} skipped file(s)")
    return 1 if hits else 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
