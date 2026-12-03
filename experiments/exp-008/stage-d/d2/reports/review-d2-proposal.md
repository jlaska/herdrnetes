# Review record: STAGE-D2-PROPOSAL.md (agent-generated, 2026-12-03)

Orchestrator: Opus. Every check was offline and read-only. There were no cluster, credential or model operations.

## 1. Haiku bounded checks

**1a. Offline test baseline on `main` `16d61ea`** (`KUBECONFIG=/dev/null`; no tracked file changed afterwards):

| Suite | Result | Skips |
|---|---|---|
| `tests/d1/scan.sh` | PASS 80 / FAIL 0 / SKIP 0 | — |
| `tests/d1/run.sh` | PASS 1739 / FAIL 0 / SKIP 2 | kubeconform; `RUN_EXISTING` Stage C/C4 |
| `tests/hn-attach/run.sh` | PASS 133 / FAIL 0 / SKIP 1 | dash not installed; the `bash --posix` variant ran |
| `tests/image/run.sh` | PASS 71 / FAIL 0 / SKIP 1 | rebuild check |

**1b. Stage C/C4 interface inventory** (file:line facts used in proposal §3 and §7):
- agent image `herdrnetes-exec@sha256:b70f90a6…4f18`;
- the C4 launcher creates with `--provider` and gzip transport;
- `ARG_ELEM_MAX=32768` and `PAYLOAD_BUDGET=24576`;
- ledger format and `metrics.py ledger`;
- `usage` rate card and `spend_check`;
- SID file and transcript uniqueness;
- the `probe4` reply format;
- fixed scripts X1–X10;
- `restore-check.sh` subcommands;
- the owner-only `owner-provider.sh`.

It surfaced the step-sleep values (20 s and 45 s) that led to R-1 and OD-3.

## 2. Independent Sonnet protocol and security review

The reviewer was given the files and the owner's constraints, not the orchestrator's conclusions.

| Finding | Severity | Disposition |
|---|---|---|
| OD-3(b) would not run on the reused task: `MAX=120`, the prompt hard-codes 120, the C4 C0 gate requires `sleep=45`, and the payload is hashed | HIGH | **Fixed.** New C-18 (D2 task variant). `MAX=250`. The 400-step figure was removed from the recommendation |
| The task spends from `create`. The draft wrongly said "no model spend before S1b", and steps could run out before the matrix ends | HIGH | **Fixed.** S1b, OD-1 and R-2 wording corrected. R-1b added, plus the "task exhausted → M3 unmeasured, STOP" rule |
| The M3 cadence is borderline even at 2 s, because of the round trip per step | HIGH | **Fixed.** Feasibility is labelled HYP and untested. The harness measures M during A′ and records the predicted feasibility; the gate is unchanged. (c) is recorded as a non-gating field |
| A′/t7/P3 typed text can become Claude user turns | MEDIUM | **Fixed.** New C-19 (transcript-judged tokens, an `input_pollution` field, excluded from M3/M5) |
| The M5 freeze point is inside `finish_event`, after `record_event` and the gate | MEDIUM | **Fixed.** C-11 reworded |
| Missing `profile list`, t7 and report accounting | MEDIUM | **Fixed.** C-05 now includes `profile list`; C-19 and C-20 added |
| Dangling link to this file | MEDIUM | **Fixed.** This file now exists |
| The spend rule lacked the C4 `not-yet-locatable` grace; no worked estimate | LOW | **Fixed.** C-13 copies the grace rule. §6 now has a worked estimate with stated HYP assumptions |
| Transcript and ledger evidence handling in a public repo | LOW | **Fixed.** New C-21 (local 0700 archive, counts only, local evidence scan as a STOP-class finding) |

**Confirmed by the reviewer (no change):**
- no attachment exists in the Herdr pod at the end of `create`, and the S1a/S1b split is a faithful reading;
- S0/S1/S2 are fail-closed and need no allowlist change;
- C-04 is the only widening of the create argv, and nothing widens the allowlist for positive controls;
- the D-6 numbers are exact;
- the smoke-test README classifies the 3 first-run failures correctly against `run1-to-run2.diff`;
- no secret, internal hostname or private path is in the new files.

## 3. Not done

- No implementation of C-01…C-21.
- No live run.
- No independent review of an implementation, because none exists yet.
