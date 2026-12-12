#!/usr/bin/env python3
"""Scan tracked files for private-range addresses and internal hostnames.

Exit 0 when every hit is allowlisted (reviewed synthetic); exit 1 otherwise.
Allowlist: scripts/private-identifiers-allowlist.txt, lines "path-glob<TAB>value<TAB>reason".
Usage: scan-private-identifiers.py [--root DIR] [--allowlist FILE] [--self-test]
Stdlib only. Offline.
"""
import fnmatch, os, re, subprocess, sys, tempfile

PATTERNS = {
    "ipv4-private": re.compile(r"(?<![0-9.])(10(?:\.\d{1,3}){3}|172\.(?:1[6-9]|2\d|3[01])(?:\.\d{1,3}){2}|192\.168(?:\.\d{1,3}){2}|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])(?:\.\d{1,3}){2})(?![0-9])"),
    "ipv6-ula": re.compile(r"(?<![0-9a-fA-F:])(f[cd][0-9a-f]{2}:[0-9a-f:]{2,})", re.I),
    "internal-host": re.compile(r"\b((?:[a-z0-9-]+\.)+(?:ts\.net|lan|internal|home|corp))\b", re.I),
}

def load_allow(path):
    out = []
    if os.path.exists(path):
        for ln in open(path, encoding="utf-8"):
            if ln.strip() and not ln.startswith("#"):
                p = ln.rstrip("\n").split("\t")
                if len(p) >= 2:
                    out.append((p[0], p[1]))
    return out

def files(root):
    try:
        r = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True, check=True)
        return [f for f in r.stdout.decode().split("\0") if f]
    except Exception:
        return [os.path.relpath(os.path.join(d, f), root) for d, _, fs in os.walk(root) for f in fs]

def scan(root, allow_path):
    allow = load_allow(allow_path)
    hits = []
    for rel in files(root):
        if rel.endswith("private-identifiers-allowlist.txt"):
            continue
        try:
            text = open(os.path.join(root, rel), encoding="utf-8").read()
        except Exception:
            continue
        for n, line in enumerate(text.splitlines(), 1):
            for kind, rx in PATTERNS.items():
                for m in rx.finditer(line):
                    v = m.group(1)
                    if any(fnmatch.fnmatch(rel, g) and v == val for g, val in allow):
                        continue
                    hits.append((rel, n, kind, v))
    return hits

def self_test():
    with tempfile.TemporaryDirectory() as d:
        open(os.path.join(d, "ok.txt"), "w").write("synthetic 192.0.2.5 and 10.1.2.3 ok\n")
        al = os.path.join(d, "private-identifiers-allowlist.txt")
        open(al, "w").write("ok.txt\t10.1.2.3\tsynthetic test literal\n")
        assert scan(d, al) == [], "allowlisted synthetic must pass"
        open(os.path.join(d, "bad.txt"), "w").write("host 10.9.8.7 box.corp-x.ts.net\n")
        got = {h[3] for h in scan(d, al)}
        assert got == {"10.9.8.7", "box.corp-x.ts.net"}, got
        open(os.path.join(d, "bad.txt"), "w").write("see 10.1.2.3 here\n")
        assert [h[0] for h in scan(d, al)] == ["bad.txt"], "allowlist is per-path"
    print("scan-private-identifiers: self-test PASS")

def main(a):
    if "--self-test" in a:
        return self_test()
    here = os.path.dirname(os.path.abspath(__file__))
    root = a[a.index("--root") + 1] if "--root" in a else os.path.dirname(here)
    al = a[a.index("--allowlist") + 1] if "--allowlist" in a else os.path.join(here, "private-identifiers-allowlist.txt")
    hits = scan(root, al)
    for rel, n, kind, v in hits:
        print(f"UNREVIEWED {kind}: {rel}:{n}: {v}")
    print(f"scan-private-identifiers: {len(hits)} unreviewed hit(s)")
    return 1 if hits else 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]) or 0)
