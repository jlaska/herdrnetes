# Template: MVP acceptance live-run authorization record (#145)

*Agent-generated (Claude Code); offline. A human-checked template, not a machine grammar. It grants nothing until the owner signs a filled copy as an unedited comment on #145. Do not use the `AUTHORIZE smoke ...` line: that grammar is verified by `tests/smoke/smokelib.py` and authorizes only the smoke suite. Do not add an equivalent machine-checked line here unless a verifier is written and tested.*

Used by [acceptance.md](acceptance.md) step S01. AGENTS.md: live, cluster, gateway, credential and provider work needs explicit owner authorization for the specific scope and run. A merged runbook, issue or this template is not authorization.

## Authorization record (copy, fill, owner signs)

```text
ACCEPTANCE RUN AUTHORIZATION (issue #145)
Signed by: owner (a human comment; the author must be the owner account; no agent footer; unedited)
PUBLIC FIELDS (the #145 comment): role names, image digests, revision sha, run window, STOP rules, caps, the not-authorized list, the SHA-256 and private ID of the private filled copy.
PRIVATE FIELDS (private copy only, never in the comment): <remote-target>, hostnames, addresses, namespace and gateway names if identifying, repository URLs if private, principals, credential details.
Run window (UTC): <start> to <end>
Revision under test: <commit sha of the acceptance revision>; image digests: <herdr digest>, <agent digest>, <transport digest if any>

SCOPE
  Namespace (Herdr): <namespace>
  Gateway: <gateway name>
  Gateway workspace (never "default"): <workspace>
  Remote transport target: <remote-target> (PRIVATE copy only); client: <which client machine>
  Herdr image: from <from-digest> to <to-digest>; rollback target <rollback-target-digest> (= from). Restore bump to <to-digest> after the rollback (S48): <allowed / not allowed>. The only GitOps change authorized is the Herdr digest bump and its revert.
  Repositories (disposable only): <repo-1 for the workflow>, <repo-2 unrelated, expected denied>
  Agents: steady state N = 2 in one Herdr workspace; peak concurrency 3 only during runbook step S24 (the third agent started and deleted, MVP-D7). No larger N.
  Start path: <ADR-0003 accepted on <date> / owner-recorded alternative>

SPEND CAP
  Model inference: <amount and unit>; stop at 80 percent and ask.
  Other metered resources: <registry, storage, nodes>; <cap>
  No spend cap, no run: an empty or unlimited cap is not an authorization.

STOP RULES (halt, record, report; no repair outside scope)
  - any credential within 24 h of expiry (#102) or an unexpected credential prompt
  - any action that would touch a namespace, gateway workspace, repository or sandbox outside the scope above
  - a cross-wired pane, or an agent lost without being deleted by a step
  - deletion protection bypassed unexpectedly, or a delete that touches another agent
  - a secret or private identifier appears in output that would be published
  - spend cap reached; or the run window ends
  - any fallback to an agent-readable raw credential (MVP-D3), or a credential value seen in the Herdr pod or a sandbox environment
  - any step needing the break-glass path (record and stop; the owner decides)

OPERATIONAL TIMEOUTS AND RETRIES (not artificial deadlines; they bound a single operation)
  Per-command timeout: <n> s; attach/reconnect timeout: <n> s; start-to-ready timeout: <n> s
  Retries: <n> per step, each recorded as a separate attempt; no silent retries

CARRIED CREDENTIALS (#102: no live run within 24 h of any expiry; the run window end plus 24 h must be before every expiry)
  | Credential | Issued | Expires (UTC) | Checked by | Result |
  | gateway identity (OIDC client) | <date> | <date> | python3 platform/attach/credcheck meta <private-credential-meta-copy> (the committed file is empty and gives rc 12 = no run) | rc <n> |
  | per-sandbox Git token (single repo) | <date> | <date> | provider record (no value) | <ok> |
  | inference provider credential | <date> | <date> | owner statement | <ok> |
  | client SSH key or certificate | <date> | <date> | owner statement | <ok> |
  | this authorization comment | <date> | 72 h after posting (agent-proposed default; owner may set another) | age check | <ok> |
  credcheck covers the gateway identity only; the other four rows are owner statements. credcheck rc must be 0. rc 20 means rotate first. rc 21 or 22 means no run.

EXPLICITLY NOT AUTHORIZED
  - any step outside docs/runbooks/acceptance.md as written; any other namespace, gateway workspace or repository
  - installing, stopping or updating Herdr from a client; bulk deletion of any kind (MVP-D9); peak concurrency above 3, or more than 2 agents outside step S24
  - any use of `pods/exec` other than the read-only OV4 command (`sh -c 'env | cut -d= -f1'` in the Herdr pod); this is the only exec authorized in scope
  - changing gateway security policy, RBAC, RuntimeClass, controller or GitOps source other than the runbook's own upgrade and rollback steps
  - Tailscale or any overlay transport; automatic fallback to agent-readable raw credentials (MVP-D3)
  - publishing raw logs, hostnames, addresses, tokens, principals or other private identifiers
  - merging, closing issues, or checking off the Definition of MVP done (the owner does that after accepting evidence)

SANITIZATION PLAN (see below) acknowledged: <yes>
Owner signature: <owner account>, <UTC time>
```

## Public record and private copy

The signed record is a public #145 comment, but the scope needs private values. The owner fills the whole record in a private copy, records its SHA-256 and a private ID, and posts a public comment that carries the public fields above plus that hash and ID. The run is authorized for the private copy with that hash. Runbook step S01 records the hash. A private copy that changes later needs a new signature.

## Preflight check before signing (agent or owner)

1. Run `python3 platform/attach/credcheck meta <private-credential-meta-copy>` and record the rc and expiry dates in the table above. Block on rc 21, 22 and 12.
2. Confirm the run window end plus 24 h is before every carried credential expiry.
3. Confirm every blocker of #145 is closed and the revision under test is the merged `main` commit.
4. Confirm the `<placeholders>` are filled in the private copy only. The public comment may use role names and the digest values, not hostnames, addresses or principals.

## Sanitization plan

**Published** (committed or attached to #145 or the PR, after sanitization):
- the sanitized evidence records `ACC-<nn>-<slug>`: step id, UTC times, command with placeholders, rc, short excerpt, result;
- image digests, commit sha, exit codes, counts, per-agent comparison results (same or different), role names;
- the filled authorization with namespace, gateway and workspace names only if the owner confirms they are non-identifying, otherwise placeholders.

**Stays private** (in `<private-evidence-dir>`, never committed or attached): raw terminal transcripts and logs, remote-target addresses and hostnames, node and pod addresses, principal and account identifiers, repository URLs if private, token or key material and their fingerprints, screenshots with identifiers, the unsanitized authorization copy.

**Sanitization steps:**
1. Replace identifiers with the repository placeholders (`<private-ip>`, `<pod-ip-N>`, `<remote-target>`, `<namespace>`). Never invent a realistic value.
2. Strip control characters and secrets from excerpts. Keep excerpts to the lines that show the rc or the comparison.
3. Copy only the sanitized records into the publication candidate directory.
4. Scan: `python3 scripts/scan-private-identifiers.py` (committed files) and, for attachments, `python3 scripts/scan-private-identifiers.py --root <candidate-git-root>` or a grep with the same patterns. Exit 0 required. A hit means redact, not allowlist. The allowlist `scripts/private-identifiers-allowlist.txt` takes only genuinely invented synthetic values, with an exact path and a reason.
5. A second reader (not the author of the records) reviews the candidate for anything the scanner cannot see (names, org identifiers, request ids).
6. Record the scan result in `ACC-60-publication-scan`. If it cannot be confirmed clean, nothing is published and the step is `FAIL`.
