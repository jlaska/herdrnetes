# Evidence redactions (lead, 2026-11-28, before first commit)

Four `restart-clean/cap-pre-visible.txt` captures had the absolute workstation scratch directory on lines 1 and 2:
- `1128-211203/0.9.4/restart-clean/cap-pre-visible.txt`
- `1128-211203/0.9.5/restart-clean/cap-pre-visible.txt`
- `1128-213803/0.9.4/restart-clean/cap-pre-visible.txt`
- `1128-213803/0.9.5/restart-clean/cap-pre-visible.txt`

The path appears because the pane echoed a test command, and in these captures it wraps across both lines. It included a
local username.

- **What changed:** the path is replaced with `<scratch-dir>`, and the random temp suffix with `hn-p2.<id>`.
- **What did not change:** no other content.
- **Why this is allowed:** these files had never been committed, so this is a pre-publication redaction, not an edit of
  recorded evidence.

**Closeout note (2026-11-29).** The four redacted captures listed above belong to runs whose per-scenario captures are no longer in Git (see [README.md](README.md)). The redacted copies are kept unchanged in the workstation archive. This note does not alter the redaction record.
