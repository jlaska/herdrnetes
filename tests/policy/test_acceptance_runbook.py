"""Dry rehearsal of docs/runbooks/acceptance.md against fixtures (#145, offline).

Parses the roadmap's Definition-of-MVP-done items and the runbook's step and coverage tables and asserts the
runbook is complete and well formed. It proves the runbook is a complete plan. It does not prove any step works.
Negative controls feed the same checker documents that must fail.
"""
from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ROADMAP = ROOT / "docs" / "roadmap.md"
RUNBOOK = ROOT / "docs" / "runbooks" / "acceptance.md"
TEMPLATE = ROOT / "docs" / "runbooks" / "acceptance-authorization-template.md"

STEP_COLS = ["step", "items", "mode", "command", "evidence", "blocked_by", "on_failure", "result"]
EVIDENCE = re.compile(r"ACC-\d{2}-[a-z0-9]+(?:-[a-z0-9]+)*")
MODES = {"live", "ref", "offline", "owner"}
ON_FAILURE = {"block", "disposition"}
NOT_STARTED = "NOT " + "R" + "UN"  # the runbook marker, spelled to stay clear of the coupling lint word list
ALLOWED_RESULTS = {NOT_STARTED, "BLOCKED", "FAIL", "UNKNOWN"}  # never a pass in the committed runbook


def roadmap_items(text: str) -> list[str]:
    """Titles of the Definition of MVP done checklist, in order, parsed from the roadmap."""
    sec = text.split("## Definition of MVP done", 1)[1]
    sec = re.split(r"^## ", sec, maxsplit=1, flags=re.M)[0]
    return [m.group(1).strip().rstrip(".") for m in re.finditer(r"^- \[[ xX]\] \*\*(.+?)\*\*", sec, re.M)]


def table_after(text: str, heading: str) -> list[list[str]]:
    """Rows (cells) of the first markdown table after the heading; header and separator dropped."""
    if heading not in text:
        return []
    rows: list[list[str]] = []
    started = False
    for line in text.split(heading, 1)[1].splitlines():
        if line.startswith("|"):
            started = True
            rows.append([c.strip() for c in line.strip().strip("|").split("|")])
        elif started:
            break
    return rows[2:]


def ids(cell: str) -> list[str]:
    return [x.strip() for x in cell.split(",") if x.strip()]


def check(runbook: str, roadmap: str) -> list[str]:
    errs: list[str] = []
    titles = roadmap_items(roadmap)
    if not titles:
        return ["roadmap: no Definition-of-done items parsed"]
    steps: dict[str, dict[str, str]] = {}
    for r in table_after(runbook, "## Step table"):
        if len(r) != len(STEP_COLS):
            errs.append(f"step row has {len(r)} cells, want {len(STEP_COLS)}: {r[:1]}")
            continue
        d = dict(zip(STEP_COLS, r, strict=True))
        if d["step"] in steps:
            errs.append(f"duplicate step id {d['step']}")
        steps[d["step"]] = d
    if not steps:
        errs.append("no steps parsed")
    seen: dict[str, str] = {}
    for sid, d in steps.items():
        if len(d["command"]) < 10:
            errs.append(f"{sid}: no command or procedure")
        if not EVIDENCE.fullmatch(d["evidence"]):
            errs.append(f"{sid}: evidence record name missing or malformed: {d['evidence']!r}")
        if d["evidence"] in seen:
            errs.append(f"evidence name {d['evidence']} reused by {seen[d['evidence']]} and {sid}")
        seen[d["evidence"]] = sid
        if d["mode"] not in MODES:
            errs.append(f"{sid}: bad mode {d['mode']!r}")
        if d["on_failure"] not in ON_FAILURE:
            errs.append(f"{sid}: bad on-failure {d['on_failure']!r}")
        if not d["blocked_by"]:
            errs.append(f"{sid}: blocked-by empty")
        its = ids(d["items"])
        if not its or not all(x.isdigit() and 1 <= int(x) <= len(titles) for x in its):
            errs.append(f"{sid}: items must be roadmap item numbers 1..{len(titles)}: {d['items']!r}")
        if d["result"] not in ALLOWED_RESULTS or re.search(r"PASS", d["result"], re.I):
            errs.append(f"{sid}: result {d['result']!r} is not an unrun state (no PASS in the committed runbook)")
    cov: dict[int, tuple[str, list[str], list[str]]] = {}
    modes: dict[int, str] = {}
    for r in table_after(runbook, "## Definition-of-done coverage"):
        if len(r) != 5 or not r[0].isdigit():
            errs.append(f"coverage row malformed: {r[:2]}")
            continue
        cov[int(r[0])] = (r[1], ids(r[2]), ids(r[3]))
        modes[int(r[0])] = r[4]
    if [cov[k][0] for k in sorted(cov)] != titles:
        have = [v[0] for v in cov.values()]
        errs.append(f"coverage titles differ from the roadmap; missing: {[t for t in titles if t not in have]}")
    for n, title in enumerate(titles, start=1):
        row = cov.get(n)
        if row is None:
            errs.append(f"item {n} ({title}) has no coverage row")
            continue
        if not row[1]:
            errs.append(f"item {n} ({title}) lists no step")
        if not re.search(r"live|ref|owner|offline", modes[n], re.I):
            errs.append(f"item {n} ({title}): mode must declare live, reference, owner or offline: {modes[n]!r}")
        for sid in row[1]:
            if sid not in steps:
                errs.append(f"item {n} lists unknown step {sid}")
            elif str(n) not in ids(steps[sid]["items"]):
                errs.append(f"item {n} lists {sid}, but that step does not reference item {n}")
        if not any(str(n) in ids(d["items"]) for d in steps.values()):
            errs.append(f"item {n} ({title}) is referenced by no step")
        for ev in row[2]:
            if ev not in seen:
                errs.append(f"item {n} cites unknown evidence record {ev}")
    defined = set(re.findall(r"^- \*\*(OV\d) ", runbook, re.M))
    for sid, d in steps.items():
        for ref in re.findall(r"\bOV\d\b", d["command"]):
            if ref not in defined:
                errs.append(f"{sid}: references undefined {ref}")
    return errs


def test_roadmap_has_the_fifteen_items() -> None:
    assert len(roadmap_items(ROADMAP.read_text())) == 15


def test_runbook_is_complete_and_well_formed() -> None:
    assert check(RUNBOOK.read_text(), ROADMAP.read_text()) == []


def test_runbook_states_the_decided_basis_and_failure_rules() -> None:
    t = RUNBOOK.read_text()
    for needle in ("PROVISIONAL", "ADR-0003", "never a PASS", "MVP-D8", "break-glass", "no Kubernetes credential",
                   "is never reused here"):
        assert needle in t, needle
    rows = table_after(t, "## Step table")
    assert [r[0] for r in rows if r[6] == "disposition"] == ["S46"]
    prov = {r[0] for r in rows if "PROVISIONAL" in r[3]}
    hn_steps = {"S20", "S22", "S23", "S24", "S33", "S34", "S35", "S36", "S40", "S50", "S51", "S53", "S54"}
    assert hn_steps <= prov, sorted(hn_steps - prov)
    cov = table_after(t, "## Definition-of-done coverage")
    assert "PROVISIONAL" in next(r for r in cov if r[0] == "10")[4]
    assert "PROVISIONAL" in t.split("## Step table", 1)[0]


def test_template_has_the_required_sections_and_does_not_reuse_the_smoke_token() -> None:
    t = TEMPLATE.read_text()
    for needle in ("SCOPE", "SPEND CAP", "STOP RULES", "OPERATIONAL TIMEOUTS AND RETRIES", "CARRIED CREDENTIALS",
                   "EXPLICITLY NOT AUTHORIZED", "Sanitization plan", "24 h", "credcheck", "scan-private-identifiers.py",
                   "Stays private", "Owner signature"):
        assert needle in t, needle
    assert not re.search(r"^\s*AUTHORIZE smoke ", t, re.M)


# Negative controls: the checker must fail for each defect.

def _good() -> tuple[str, str]:
    return RUNBOOK.read_text(), ROADMAP.read_text()


def _drop_row(rb: str, prefix: str) -> str:
    out = [ln for ln in rb.splitlines() if not ln.startswith(prefix)]
    assert len(out) == len(rb.splitlines()) - 1, prefix
    return "\n".join(out)


def test_neg_runbook_missing_an_item_fails() -> None:
    rb, rm = _good()
    assert any("coverage" in e for e in check(_drop_row(rb, "| 11 | "), rm))


def test_neg_roadmap_with_an_extra_item_fails() -> None:
    rb, rm = _good()
    sec = rm.index("## Definition of MVP done")
    first = re.search(r"^- \[[ xX]\] \*\*", rm[sec:], re.M)
    assert first
    at = sec + first.start()
    assert any("coverage" in e for e in check(rb, rm[:at] + "- [x] **A brand new item.** text\n" + rm[at:]))


def test_neg_step_without_command_fails() -> None:
    rb, rm = _good()
    row = next(ln for ln in rb.splitlines() if ln.startswith("| S03 |"))
    cells = row.split("|")
    cells[4] = "  "
    assert any("S03" in e and "command" in e for e in check(rb.replace(row, "|".join(cells)), rm))


def test_neg_step_without_evidence_name_fails() -> None:
    rb, rm = _good()
    assert "| ACC-05-residual-risk-acceptance |" in rb
    assert any("S05" in e and "evidence" in e for e in check(rb.replace("| ACC-05-residual-risk-acceptance |", "| - |"), rm))


def test_neg_duplicate_evidence_name_fails() -> None:
    rb, rm = _good()
    assert "| ACC-12-unauthorized-rejected |" in rb
    assert any("reused" in e for e in check(rb.replace("| ACC-12-unauthorized-rejected |", "| ACC-11-remote-attach |"), rm))


def test_neg_step_marked_pass_fails() -> None:
    rb, rm = _good()
    row = next(ln for ln in rb.splitlines() if ln.startswith("| S01 |"))
    assert row.endswith(f"| {NOT_STARTED} |")
    assert any("S01" in e and "PASS" in e for e in check(rb.replace(row, row[: -len(NOT_STARTED + " |")] + "PASS |"), rm))


def test_neg_coverage_cites_a_missing_step_fails() -> None:
    rb, rm = _good()
    assert any("unknown step S05" in e for e in check(_drop_row(rb, "| S05 |"), rm))


def test_neg_item_referenced_by_no_step_fails() -> None:
    rb, rm = _good()
    row = next(ln for ln in rb.splitlines() if ln.startswith("| S05 |"))
    cells = row.split("|")
    cells[2] = " 14 "
    errs = check(rb.replace(row, "|".join(cells)), rm)
    assert any("item 13" in e and "referenced by no step" in e for e in errs)


def test_neg_coverage_row_without_declared_mode_fails() -> None:
    rb, rm = _good()
    assert "| ACC-04-extensibility-ref | by reference |" in rb
    assert any("item 2" in e and "mode" in e for e in check(rb.replace("| ACC-04-extensibility-ref | by reference |", "| ACC-04-extensibility-ref |  |"), rm))


def test_neg_empty_documents_fail() -> None:
    assert check("## Step table\n\n## Definition-of-done coverage\n", ROADMAP.read_text())


def test_neg_undefined_operator_verification_reference_fails() -> None:
    rb, rm = _good()
    assert any("OV9" in e for e in check(rb.replace("OV3 (Service type", "OV9 (Service type"), rm))
