# D0 local Herdr evidence: retained set (agent-generated; local only)

Owner closeout review of #55 (item 1): keep the final sanitized run, plus compact summaries of the earlier runs.

| Run | In Git | What it is |
|---|---|---|
| `1128-230946/` | **all 164 files** | The lead's final run. It is the evidence for every claim in [../../README.md](../../README.md) "What D0 showed". |
| `1128-211203/` | `records.txt`, `binaries.txt` | Initial pass, before the review fixes ([../../reports/hn-attach.md](../../reports/hn-attach.md) P2 results). |
| `1128-213803/` | `records.txt`, `binaries.txt` | Re-run after the review fixes (M1-M4, m1-m6). |
| `1128-223024/` | `records.txt`, `binaries.txt` | Ignored-signal precondition check (third pass). The `sigign` record first appears here. |

The final run covers each scenario on Herdr 0.9.4 and 0.9.5:
- `restart-clean`: clean restart, headless restore typing;
- `sigkill-aged`: SIGKILL 8 s after registration, so the resume survives;
- `sigkill-young`: SIGKILL 1 s after registration, so the resume is lost. This is the debounce failure, recorded and not asserted;
- `identity`: a refused restore clears `agent_resume`;
- `seq-real`, `detach-release`;
- `lease`: the input-lease classification;
- `two-clients`;
- `0.9.4-then-0.9.5/cross` and `0.9.5-then-0.9.4/cross`: cross-version restore.

**The earlier runs differ from the final run only in two places** (`records.txt` diffs):
- 0.9.4/0.9.5 restore typing was logged as `~1s` in 211203/213803 and as `~0s` in 223024/230946;
- the `sigign` lines are absent before 223024.

Their file layout is identical to the final run. All four runs record the same `sigkill-young` loss (`reattach=NO starts=1 connects=1`) and the same Herdr binary digests.

**What is not in Git.** The remaining per-scenario captures of the three earlier runs (162 files each) and six never-committed debug runs (`1128-210451` ... `1128-220722`) are kept unchanged in an untracked archive on the owner's workstation. They are omitted as redundant: they are raw pane captures with the same layout as the final run.

Retained-set audit (2026-11-29), over every retained file:
- no absolute workstation paths, usernames, hostnames, IPs, emails, JWTs, keys or model transcripts;
- `token*` hits are the test markers `tokenAAA`/`tokenBBB`;
- `/dev/pts/N` and process ids appear; these are not identity.

The pre-publication redactions are in [REDACTIONS.md](REDACTIONS.md).
