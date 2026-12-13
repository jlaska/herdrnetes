"""Run the POSIX-sh hn-attach suite (platform/attach/tests/run.sh) under every available shell, plus static checks."""

from __future__ import annotations

import re
import shutil
import subprocess

import pytest
from helpers import ROOT

ATTACH = ROOT / "platform" / "attach"


def test_hn_attach_has_no_experiment_names_or_hard_coded_workspace() -> None:
    text = (ATTACH / "hn-attach").read_text()
    code = "\n".join(ln for ln in text.splitlines() if not ln.lstrip().startswith("#"))
    banned = "|".join(["exp" + r"00\d", "exp" + "008d", r"\b" + "RU" + "N" + r"\b", "E1" + "_"])
    assert not re.search(banned, code)
    assert "HN_WS" not in text and 'HN_ATTACH_PREFIX-hn' in text


def test_hn_attach_allowlist_matches_the_credential_contract() -> None:
    contract = (ROOT / "platform" / "contract" / "cred-file.md").read_text()
    m = re.search(r'^ALLOW="([^"]+)"', (ATTACH / "hn-attach").read_text(), re.M)
    assert m
    allow = set(m.group(1).split())
    for key in allow:
        assert key in contract
    # both directions: credcheck accepts exactly what hn-attach exports from the file (no silently ignored key)
    cc = re.search(r"^ALLOWED = \(([^)]*)\)", (ATTACH / "credcheck").read_text(), re.M | re.S)
    assert cc
    assert allow == set(re.findall(r'"([A-Z_]+)"', cc.group(1)))
    assert "OPENSHELL_GATEWAY_INSECURE" not in m.group(1)


@pytest.mark.skipif(shutil.which("bash") is None, reason="bash required")
def test_attach_shell_suite_passes() -> None:
    p = subprocess.run(["bash", str(ATTACH / "tests" / "run.sh")], capture_output=True, text=True, check=False, timeout=900)
    assert p.returncode == 0, p.stdout[-3000:] + p.stderr[-1000:]
    m = re.search(r"PASS (\d+) / FAIL (\d+)", p.stdout)
    assert m and int(m.group(1)) >= 150 and int(m.group(2)) == 0
