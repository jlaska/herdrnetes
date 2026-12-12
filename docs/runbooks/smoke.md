# Runbook: smoke suite and per-image-bump checklist

Agent-generated; offline. Implements #122. What it proves and does not prove: `tests/smoke/PROVES.md`. Live steps are marked and need an explicit owner authorization record for the specific run; nothing in this repository grants it.

## Offline (fixture mode)

```text
uv run pytest -q tests/smoke
uv run python tests/smoke/run_smoke.py --mode fixture [--json]
```

Exit of `run_smoke.py`: 0 pass, 1 a step failed, 2 usage, 3 live refused, 4 blocked. Until the `hn` commands exist the fixture run is blocked (reported, not passed).

## Per-image-bump checklist

Run after every change to the Herdr image digest, agent image digest, or OpenShell/Herdr version pin.

1. [ ] Digest pins and lints pass in CI (`tools/digest_pin_lint.py`, `tools/coupling_lint.py`).
2. [ ] Fixture-mode smoke passes in CI.
3. [ ] (live; needs owner authorization) Record the owner authorization record reference and the credential expiry (no run within 24 h of expiry).
4. [ ] (live) With two sandboxes attached, run the suite; both sandboxes pass every per-sandbox check.
5. [ ] (live) For a Herdr image bump follow `upgrade.md`; the suite's upgrade step needs `HN_SMOKE_EXPECT_HERDR_DIGEST`.
6. [ ] (live) Attach the per-sandbox result JSON (sanitized; no hostnames or principals beyond role names) to the PR or issue.
7. [ ] If a check fails: do not promote; follow `rollback.md`; record the result and owner disposition.

## Live mode

(live; needs owner authorization)

```text
export HN_SMOKE_LIVE_AUTHORIZATION=<GitHub issue/PR/comment URL or path of the owner record>
export HN_SMOKE_NAMESPACE=... HN_SMOKE_GATEWAY=... HN_SMOKE_WORKSPACE=... HN_SMOKE_ALIAS=...
export HN_SMOKE_OPERATOR_PRINCIPAL=... HN_SMOKE_HERDR_PRINCIPAL=...
export HN_SMOKE_EGRESS_URL=<https URL the policy must deny>
export HN_SMOKE_AUDIT_CMD='<command printing {"principal":..,"verb":..} per line>'
export HN_SMOKE_EXPECT_HERDR_DIGEST=sha256:<new Herdr digest>   # after the owner's GitOps bump
uv run python tests/smoke/run_smoke.py --mode live --json
# or: HN_SMOKE_MODE=live uv run pytest -q tests/smoke/test_smoke_live.py -s
```

Refused (exit 3) without the authorization variable naming a record. Smoke sandboxes use the platform naming scheme and are real: the deletion-protection step leaves one dirty sandbox that the operator removes afterwards with the documented override (`hn delete <name> --discard-unpushed-work --confirm <name>`), recorded in the evidence.
