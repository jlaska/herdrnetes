# EXP-009 E1 offline implementation report (agent-generated)

**Offline only.** Nothing was run against a cluster, gateway, credential or model. These are stub results, not live evidence; no
requirement or ADR changes. Issue [#79](https://github.com/jlaska/herdrnetes/issues/79); design `docs/experiments/09-multi-sandbox.md`.

## Base

- Built on #68 (hardened D2, `c45def3`: strict node-clock validation `d2_clock_verdict`/`d2_window_verdict`, write-once restoration verdict
  and `restoration-final-<k>`). E1 calls these D2 functions; it does not copy them.
- Files: `e1/stagee1.sh`, `e1/lib-e1.sh`, `e1/README.md`, `tests/e1/run.sh`, `tests/e1/stubs/{kubectl,openshell}`,
  `tests/e1/golden/dry-all-transcript.txt`. **No file under `experiments/exp-008` is modified.**

## Environment

Fedora Linux 7.3.6 (x86_64), GNU bash 5.3.9, GNU coreutils `timeout` 9.12, jq 1.8.2, Python 3.13.16 (system, stubs only), uv 0.13.6
(Homebrew; `d2metrics.py` and the YAML scope check run through `uv run --offline`), shellcheck 0.11.0.

## Commands

All suites run under `env -i` with `KUBECONFIG=/dev/null` and the Homebrew uv on PATH (the mise uv shim fails under `env -i`):

```
cd experiments/exp-009
env -i HOME=$HOME PATH=/home/linuxbrew/.linuxbrew/bin:/usr/bin:/bin KUBECONFIG=/dev/null bash tests/e1/run.sh
cd ../exp-008/stage-d
env -i HOME=$HOME PATH=/home/linuxbrew/.linuxbrew/bin:<shellcheck dir>:/usr/bin:/bin KUBECONFIG=/dev/null bash tests/d2/run.sh
env -i ... bash tests/d1/run.sh
env -i ... bash tests/d1/scan.sh
```

## Results

| Suite | Result | Note |
|---|---|---|
| E1 (`tests/e1/run.sh`) | PASS 541 / FAIL 0 / SKIP 0 | new; about 9 minutes; the E1 golden is the dry-run transcript of this revision |
| D2 (`tests/d2/run.sh`) | PASS 685 / FAIL 0 / SKIP 0 | at `c45def3` + E1; the D2 golden is byte-identical to `b984e8b` |
| D1 (`tests/d1/run.sh`) | PASS 1739 / FAIL 0 / SKIP 2 | the two SKIPs are opt-in (kubeconform schema download, existing Stage C/C4 suites); D1 golden byte-identical |
| Scanner (`tests/d1/scan.sh`) | PASS 80 / FAIL 0 / SKIP 0 | |

Baseline before any change (at `b984e8b`): D2 575/0/0, D1 1739/0/2, scan 80/0/0.

## What the E1 suite covers

1. Dry-run golden (`stagee1.sh all`), with kubectl and openshell PATH-shadowed by a touch-file binary: nothing executed, nothing refused;
   transcript shape (two creates, provider placement, order S0, create-b, S1a-counter, create-a; S1b before each pane's first input; two
   fixed X5 execs, two C-04b reads and one delete per sandbox; H_A baseline; one image change to H_B); D1 and D2 dry-run goldens unchanged.
2. Loader: asserted deltas, drift detection, path-rebinding lint, per-role script sets, the counter C-06a variant equals the D2 script except
   the two asserted substitutions; repo-source checks for python3 in the counter image.
3. Approval record: every key mismatch, missing/duplicate/unknown keys, D2 header, permissions; live never accepts owner-approval-d2/-d1 and
   refuses an unbound record before any client call.
4. Binding mismatches as named STOPs end to end, before any create.
5. The role-bound allowlist (creates, exec/logs/delete per sandbox, workload-script role binding).
6. Per-sandbox R1 verdicts and replay of the Stage C 1125-2153/1126-1017, C4 1127-2105 and D2 1204-0645 fixtures.
7. Ledger and window: own window, overlap, reuse, stale records that would invalidate or satisfy, late record in a passed window, record
   in a failed window, unexplained record, per-sandbox scoping, unverified vs attribution-failure classes, every clock/window reason.
8. The stub-exec positive path for both sandboxes through cleanup, the write-once original verdict and `restoration-final-1`, and the report.
9. Negative controls end to end, each with the STOP reason asserted, per sandbox where it applies.
10. Cleanup: surviving PVC, role-label mismatch at discovery, failed delete, cleanup after an R1-pre STOP.

## Not covered here

Anything live: real `openshell logs` delivery and line format for a second sandbox, `sandbox list` output format (the third-sandbox check
greps names), Herdr `session.json` with two panes (the stub follows the D1 schema; `cwd` is recorded only), the counter's `/proc/<pid>/exe`
under Kata (source-derived), the default PVC's owner naming, workspace mode and `allowDriverConfig` (no approved read form), CreateSshSession
counts (owner-gated gateway audit). The optional S-B nonce-file continuity check of the design (3.4) is not implemented.

## Independent review (agent, read-only; owner review still required)

A separate reviewer read `lib-e1.sh`, `stagee1.sh` and the tests. No high-severity fail-open was found. Confirmed findings, all remediated
and re-tested:

1. Input after a STOP condition: an M5 probe could be typed into one pane after the other sandbox's identity changed. Now no M5 input is
   typed after any recorded STOP condition (`e1_input_blocked`; lines `NOT-RUN stop-condition:<f>`); tests assert no send after the trigger.
2. Token-crossing and pane-binding checks passed on unreadable evidence. They now fail closed (`fail:crosswire-unmeasured-*`).
3. A cross-sandbox log flag did not affect the run-level result. It now keeps run-level PASS from being established.
4. `e1_agentkey_verdict` did not bind the expected key form to the role. It now refuses a mismatch (`fail:expected-key-form-not-bound`).
5. A failed or timed-out logs read was labelled an attribution failure. It is now labelled unverified.
6. The counter's unmeasured progress used the S-A label. It now uses `COUNTER-UNMEASURED`, and the window-limited label is checked per role.
7. A surviving default PVC did not make cleanup incomplete. It now does, without keeping the run namespace (the PVC is in the gateway namespace).
8. A short or malformed registration and an unreadable baseline passed the registration-pair check. Both now fail closed.
9. S-B progress: the skew is validated, and a window with no preceding tick is unmeasured.
10. The revision rule no longer exempts untracked `evidence/` paths under `e1/`.

Not changed: the `refused()` test helper asserts rc 97 and a logged refusal, not the reason text (the end-to-end STOP tests assert reasons).
