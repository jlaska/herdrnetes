# Workstream E fixtures (platform/cli/tests/fixtures)

Local to the CLI tests; list for later promotion into `tests/fixtures` (workstream A owns that directory).

| Fixture | Source | Label |
| --- | --- | --- |
| `kubectl/exec-herdr-0.sessionids.out` | Derived from `tests/fixtures/herdr/session.default-and-named.json`: the `<ws-id>` placeholders replaced by `w1`/`w2` so the public pane ids (`w2:p1`, `w2:p2`) are derivable; registrations unchanged | STUB-DERIVED; the `<ws-id>:p<n>` public pane id form follows the pane ids recorded in the earlier live trial evidence (`w2:p1`), not live-captured for `session.json` |
| `kubectl/exec-herdr-0.sessionids.rc` | Constant 0 | STUB-DERIVED |
| `kubectl/exec-herdr-0.nosession.{out,err,rc}` | Models an unreadable session file (rc 1) | STUB-DERIVED |
| `openshell/sandbox-list.garbage.{out,rc}` | A listing with an error line instead of rows, to exercise fail-closed parsing | STUB-DERIVED |

No hostnames, addresses, tokens or user names appear in these files.
