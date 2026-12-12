# Fixture provenance

Every fixture is copied or derived from already-committed public material. Sources are cited as `path @ commit` (last commit that touched the file when this index was written, base `4466eb7`). Observation labels: DEM observed live (recorded in the cited source), STUB-DERIVED taken from an offline harness stub and **not** live-verified (replace on the first authorized live capture).

Sanitization applied everywhere: experiment names replaced by product names. Sandbox names `exp008d-<run>-a` / `exp008d-<run>-c` became `hn-repo-ab12c` / `hn-docs-q7r8s`; the gateway workspace name `exp008d` became the placeholder `herdrnetes`; provider/profile name became `hn-anthropic`; the run-bound name in the name-limit message is not echoed by the gateway, so none appears. No hostnames, addresses, tokens or user names are present. Offline replay stubs read these files via `HN_STUB_FIXTURES` (`<tool>/<verb>.<scenario>.{out,err,rc[,args]}`).

| Fixture | Source | Label | Notes |
| --- | --- | --- | --- |
| `openshell/sandbox-create.name-too-long.{out,err,rc}` | `experiments/exp-009/tests/e1/stubs/openshell` @ a945397 (the wrapped two-line rendering) and the verbatim message recorded in `experiments/exp-009/e1/lib-e1.sh` @ d2feff0 (FIND-107) | DEM | Counts `(25 > 19)` as in the recorded live message; rc 1, nothing created. |
| `openshell/sandbox-get.ready.*` | `experiments/exp-008/stage-d/tests/hn-attach/stubs/openshell` @ ef87895, shape documented in `experiments/exp-008/stage-d/image/hn-attach` @ aef81a4 (2-space-indented keys `main_process_started_at_ms`, `phase`, `exit_code`) | DEM shape, STUB-DERIVED values | Requires args `-o json` (`.args`). `main_process_started_at_ms` value copied from the Herdr session fixture. |
| `openshell/sandbox-get.error.*` | as `sandbox-get.ready`, `phase` set to `Error` | STUB-DERIVED | Models the Error phase (workload lost, FIND-090); phase string not live-captured here. |
| `openshell/sandbox-list.two.*`, `sandbox-list.empty.*` | `experiments/exp-008/stage-d/tests/d1/stubs/openshell-owner` (`NAME PHASE` header, `<name> Ready` rows) and the name-per-line form of `.../d1/stubs/openshell` | STUB-DERIVED | Not live-verified. The parser accepts an optional `NAME` header and takes the first field as the name; unrelated lines (`Error:`, `Warning:`) are rejected. |
| `openshell/profile-list.nonempty.*` | `experiments/exp-009/tests/e1/run.sh` @ d2feff0 (`f114_hdr`, `f114_row`), FIND-114 | DEM | Header `NAME TYPE CATEGORY SOURCE SCOPE`; row name replaced. |
| `openshell/profile-list.empty.*` | `experiments/exp-009/reports/final-report.md` (FIND-114: the live listing prints `No profiles found.` when empty) | DEM | Single line. |
| `herdr/session.default-and-named.json` | `experiments/exp-009/tests/e1/fixtures/session-shape-1210-1920.json` @ 065950a (FIND-111) | DEM | Default workspace first, named workspace second; the `hn-attach` registrations are in the named workspace, not `workspaces[0]`. Source already contained placeholders `<ws-id>` and `<cwd>`; the registered `started_ms` values are kept. |

Scanner: `scripts/scan-private-identifiers.py` was not on `main` when this index was written (PR #128 adds it); run it on this directory when it lands. The coupling lint (`tools/coupling_lint.py`) exempts only this file.
