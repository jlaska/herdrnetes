# hn-attach (P0 + P2) report, EXP-008 Stage D0 (agent-generated; offline/local only; nothing committed)

> **Closeout note (2026-11-29, owner review of #55):** this report is kept as written.
> - The per-scenario captures of `1128-211203`, `1128-213803` and `1128-223024` are no longer in Git. Only their `records.txt` and `binaries.txt` are kept.
> - The complete evidence is the final run `local/evidence/1128-230946/`. The index is [local/evidence/README.md](../local/evidence/README.md).
> - The test counts below are intermediate. The final counts are in [../README.md](../README.md).

Files (all under experiments/exp-008/stage-d/):
- image/hn-attach (POSIX sh, ~175 lines)
- tests/hn-attach/{run.sh,pty_run.py,stubs/openshell,stubs/herdr}
- local/{run.sh,client.py,lease.sh,lease-selftest.sh}, local/evidence/1128-211203/ (648 KB, text, sanitized)

## Interface (deviations from the brief contract in bold)
`hn-attach <sandbox> [<expected-start-ms>]`. Exit codes, env names, log events as in the brief.
- **Resume argv is `hn-attach <S> <started_ms>`, not `hn-attach <S>`.** Reason: the baseline lives in the process; after a
  pod replacement (tmpfs lost) a restored `hn-attach S` would take a NEW baseline and silently adopt a replaced main
  process. Carrying the baseline in the resume argv keeps it stateless, off the PVC, and valid under Herdr's validator
  (bare command + digits). Manual `hn-attach S` still takes a fresh baseline.
- A restored run holds no registration in the new server, so on identity-mismatch/terminal-at-start it registers once and
  releases with a higher seq (otherwise the saved resume is retyped on every restart; observed, fixed, tested).
- Extra optional env: HN_ATTACH_POLL_S (10), HN_ATTACH_POLL_INTERVAL_S (1), HN_ATTACH_GET_TIMEOUT_S (20), HN_ATTACH_MTLS_DIR.
- Credential allowlist (top of script): OPENSHELL_OIDC_CLIENT_SECRET, OPENSHELL_GATEWAY, OPENSHELL_WORKSPACE,
  OPENSHELL_SYSTEM_GATEWAY_DIR. Cred file is parsed line by line, never sourced. Ambient OPENSHELL_GATEWAY_INSECURE /
  _ENDPOINT / SSH_AUTH_SOCK / SSH_ASKPASS are unset in the child. OPENSHELL_NO_BROWSER=1 is set.
- openshell calls made: `sandbox get -o json -- S`, `sandbox connect -- S`, `gateway login -- GW` (only if the secret is set and
  no oidc_token.json exists in the tmpfs; contacts the IdP only, not the gateway). Never ssh-config/create/delete/exec/forward.

## Source-derived facts (OpenShell v0.1.9, Herdr 0.9.5 and 0.9.4)
- `sandbox get -o json` (main.rs:1661, run.rs:3314-3347 sandbox_detail_to_json): pretty JSON; top-level keys at 2-space indent:
  `phase` (string: Provisioning|Ready|Error|Deleting|Stopping|Stopped|Starting|Completed|Suspending|Suspended|Unknown),
  `exit_code` (number|null), `main_process_started_at_ms` (ms; 0 when unset). Parsed with anchored sed; no jq needed.
- ssh: connect spawns `ssh` from PATH with only `-o` options (forward.rs:955-971, ssh.rs:215-293), no `-F`. OpenSSH reads
  ~/.ssh/config from the passwd home, NOT $HOME, so HOME alone does NOT isolate it. Mechanism chosen: a PATH shim `ssh`
  (written to the tmpfs state dir) that execs the real ssh with `-F <HN_ATTACH_SSH_CONFIG>` (also disables /etc/ssh/ssh_config).
  Tested with a fake real ssh. Not tested against the real OpenShell binary (no gateway).
- Gateway metadata: needed for every command unless --gateway-endpoint (which bypasses auth metadata, so not used).
  Chosen: read-only metadata dir via OPENSHELL_SYSTEM_GATEWAY_DIR (paths.rs:11-40, metadata.rs:214 resolves user then system)
  holding gateways/<name>/metadata.json (auth_mode oidc, issuer, client id, audience); token cache in
  $XDG_CONFIG_HOME/openshell/gateways/<name>/oidc_token.json, acquired by `gateway login` (client credentials when
  OPENSHELL_OIDC_CLIENT_SECRET is set, gateway.rs:1190-1230). HOME and XDG_CONFIG_HOME both point into the tmpfs state dir.
  UNVERIFIED offline: that `gateway login` on a system-dir-only gateway writes the token into the user dir (code reading says so).
  Renewal re-runs the grant (oidc_auth.rs:535-560) so the secret stays in the child env: it is in /proc/<pid>/environ of
  openshell, ssh and ssh-proxy (accepted, not hidden).
- Herdr CLI (src/cli/pane.rs:1159-1480; identical in 0.9.4 and 0.9.5): `pane report-agent <pane> --source ID --agent LABEL
  --state S [--seq N] -- <argv...>` (split on the first `--`); `pane release-agent <pane> --source ID --agent LABEL [--seq N]`.
  seq is u64, per pane terminal state and per source, strictly greater than the last accepted (terminal/state.rs:1942-1950);
  absent seq is accepted only if no seq was ever recorded. Verified against real servers (seq_real below).
  Only 0.9.4 vs 0.9.5 source differences on these paths: codex special-casing (agent_resume.rs:167, terminal/state.rs:736,1663).

## Tests
- tests/hn-attach/run.sh: **PASS 167 / FAIL 0 / SKIP 0** (dash 0.5.13.6 from the Fedora RPM, signature-verified, extracted to scratch,
  DASH=<path>; and `bash --posix`). Dash is not installed on this workstation: without DASH the dash half SKIPs.
  Covers every 1.3 row, seq monotonic incl. a clock-stall bump (5000 then 5001), release suppressed on HUP/TERM/INT under a real
  pty (stdin passthrough to the background child verified), identity change (also across a retry and at restored start),
  all 7 terminal phases + lagging terminal result, detach, retry bound/timing, malformed/injection names, credential
  containment, HOME+XDG under state dir, ssh-config never invoked, resume argv vs Herdr validator oracle (agent_resume.rs:56-89, consts :7-8).
- Job control: non-job-control sh runs a foreground child with traps deferred, so the child runs in the background (`wait`),
  with stdin handed over via fd 3 (async commands otherwise get /dev/null). Same process group, so it keeps the tty.
  POSIX says an async child ignores SIGINT/SIGQUIT in this mode (raw-mode ssh does not rely on them). Not verified: how the
  real `openshell connect` reacts to SIGTERM from the wrapper (it catches TERM and should end ssh); a pane close HUPs the whole session anyway.
- local/lease-selftest.sh: PASS 21 / FAIL 0 (27/40/57/80-column wraps).
- local/run.sh: **PASS 62 / FAIL 0** (both versions + cross), ~12 min.

## P2 results (Herdr 0.9.5 sha256 14d9e8bc...9929d, 0.9.4 sha256 493304fb...75b23, both match experiments/exp-002/image/build.sh; isolated HOME/XDG/socket)
Evidence: local/evidence/1128-211203/<version>/<scenario>/ plus records.txt.
- a. PASS both versions: session.json (schema version 3) holds `agent_resume {"source":"herdrnetes-openshell","agent":"openshell","argv":["hn-attach","exp008d-p2","1000"]}`.
- b. **FINDING (contradicts proposal 1.2):** a restarted headless server types the resume ~0-1 s after start with NO client
  attached (pane spawned at 120x40 headless size, 750 ms = PENDING_AGENT_RESUME_THEME_WAIT), in both versions. Root cause not
  traced past app/state.rs new_pane_area headless fallback. So "no typing before a client attaches" is NOT true; D-T4a/D1 must
  not assert it (assert exactly-once and zero harness sends instead). Those hold: hn-attach typed exactly once, reattached
  (2nd stub connect), zero harness send-text/send-keys/run, same pane id, prior shell command not replayed (d).
  Implication: the sandbox PTY size is set from the headless 120x40 until a client resizes it.
- c. aged 8 s SIGKILL: resume survives, retyped once, reattached (both versions); the killed hn-attach got SIGHUP with the pty and did not release.
  SIGKILL 1 s after registration: resume lost, no reattach (both versions; recorded: starts=1).
- d. PASS both. e. PASS both: genuine detach released (rc 0), session.json cleared, nothing typed after restart.
- seq against the real server (both versions): release without --seq ignored; with lower seq ignored; with higher seq honored.
- f. PASS both: restored hn-attach exit 11, NEW MAIN PROCESS visible in the pane, no 2nd connect, saved resume cleared.
- g. PASS both: lease.sh classified wrapped read-only (30x50 pane; marker wrapped) -> keystroke -> input-ready; first keystroke recorded discarded.
  **lease.sh is a shared library for the D1 harness (source it; lease_classify, lease_note_key).**
- h. PASS both (stub level): two clients both delivered tokens to the same pane (shared lease).
- i. Same a-c on 0.9.4 pass. Cross 0.9.4->0.9.5 and 0.9.5->0.9.4: resume survives, typed and reattached; schema version 3 both ways;
  no session-backups/ entries created; session.json diff recorded (evidence cross/session-diff.txt). No schema difference observed.

## Open issues / unverified
- Real openshell/ssh behavior (SIGTERM propagation, gateway login on system-dir metadata, 60 s connect recovery interplay) needs D1.
- Idle-prompt safety net not isolated from explicit release in test (e); seq_real isolates release semantics instead.
- Evidence paths sanitized; socket dir is /tmp/hnp2.* (sun_path limit), removed on exit.

## Review fixes (reports/review-sonnet.md), second pass
hn-attach sha256 (final): see the lead reply; 253 lines. Earlier evidence dir `local/evidence/1128-211203` is unchanged; the re-run is `local/evidence/1128-213803`.
Contract changes: exit 13 = gateway auth failure (released if registered); SIGINT now releases (exit 130), HUP/TERM still do not;
log lines end with `pid=<hn-attach pid> ts=<epoch-ms>`; new events `baseline_retry`, `guard result=uncertain`, `classify result=auth_failed`;
new env HN_ATTACH_RESET_AFTER_S (30), HN_ATTACH_LOGIN_RETRY_S (60). Every attach (first included) is preceded by a `guard` get.
- M1 retry budget reset after a connect longer than RESET_AFTER (tests: reset vs no-reset).
- M3 a restored run (argv baseline) retries the baseline get for RETRY_TOTAL; a manual run fails fast (nobody waits 120 s on a typo;
  a restore runs 0-1 s after server start, unattended). Exhaustion prints `hn-attach <S> <baseline>`; no bare form after a restore.
- M4 `gateway login` bounded by `timeout`, failure stamped (no IdP hit per poll), exit 13; get/login run in the background + wait so
  SIGTERM during a hung login is honoured at once (tested: 143 in <4 s). Orphan `timeout` ends by its own bound.
- m1 Starting/Provisioning with exit_code set = restart, not terminal -> exit 11; missing/zero started time at any guard = uncertain (never attaches).
- m2 shim written to temp + mv (0/300 failures under 6 concurrent rewrites). m3 CR stripped, exact allowlisted key, quoted/space keys skipped,
  one-time diagnostic with line numbers only. m4 INT releases. m5 guard immediately before the first connect. m6 REG=1 only on success, one retry, warning.
- Nits: env scrub of OPENSHELL_TLS_*/SSH_LOG_LEVEL; comment mentions the session token in ssh argv; stale PHASE fixed (reset per get).
- Disagreement: "skip the 10 s poll on a clean detach when the first get says Ready". Kept the full window: rc 0 is also what a finished
  main process returns (`code.max(0)`), and the terminal result lags, so a Ready first get cannot tell detach from a just-finished main
  (M-lag test). The window is tunable (HN_ATTACH_POLL_S).
- Test hardening: parent-of-stub /proc environ has no secret; caller HOME sentinel intact; login once and skipped when a token exists; login
  hang/timeout; wrong secret stamp; test-env leakage of prefix assignments in POSIX shells fixed.
- Counts: tests/hn-attach/run.sh PASS 207 / FAIL 0 / SKIP 0 (dash 0.5.13.6 + bash --posix); lease-selftest PASS 21 / FAIL 0; local/run.sh PASS 62 / FAIL 0 (both Herdr versions + cross).
- Exact agent_resume location in session.json (schema version 3, 0.9.4 and 0.9.5): `.workspaces[0].tabs[0].panes["1"].agent_resume`
  (`panes` is an object keyed by the pane number; path from `jq 'path(..|select(type=="object" and has("agent_resume")))'`), value
  `{"source":"herdrnetes-openshell","agent":"openshell","argv":["hn-attach","<S>","<started_ms>"]}`.

## Third pass: ignored-signal precondition (lead request)
- hn-attach reads SigIgn from /proc/$$/status, logs `sigign=<hex>` on the start event, and if SIGHUP (bit 0) or SIGTERM (bit 14) is
  ignored prints a loud warning and logs `event=warn reason=signals_ignored`; it still runs. Reason: a shell cannot trap a signal that
  was ignored on entry, so a Herdr shutdown would go unnoticed.
- tests/hn-attach/pty_run.py resets HUP/INT/TERM to SIG_DFL in the forked child (a real Herdr pane starts with defaults; the suite must not
  depend on how it was launched, e.g. under nohup). A separate test starts hn-attach with HUP ignored and asserts warning + warn event +
  sigign HUP bit; the pty tests assert the default case logs HUP/TERM clear and no warning. Chosen over a fail-at-start check because the
  suite then passes in any launcher and the ignored case stays covered.
- local/run.sh starts the Herdr server itself with HUP and INT ignored (as under nohup) and asserts every hn-attach start in real panes
  (initial and restored) has HUP/TERM not ignored. Observed on both versions: see evidence/1128-223024/records.txt.
- Evidence path leak: cause was the pane echoing `echo ... >>$SIM/prior-ran`; the command is now relative (pane cwd) and run.sh fails
  if any absolute workstation path is found in the new evidence dir.
