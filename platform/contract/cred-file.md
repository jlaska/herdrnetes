# Credential file contract (hn-attach)

Owned by workstream A; consumers: hn-attach (platform/attach), deploy (Secret mount), credential rotation runbook. Design section 4 B.

- Format: `KEY=VALUE`, one per line, values unquoted, no command substitution, no `export`, no comments in value position.
- Allowlist: `hn-attach` ignores and reports unknown keys at runtime (never exported). The deployed file is additionally validated by `credcheck`, which rejects unknown keys, duplicate keys, missing required keys (`OPENSHELL_OIDC_CLIENT_SECRET`, `OPENSHELL_GATEWAY`, `OPENSHELL_WORKSPACE`), quoted or non-printable-ASCII values, and group/world-accessible modes. Keys:
  `OPENSHELL_OIDC_CLIENT_SECRET`, `OPENSHELL_GATEWAY`, `OPENSHELL_WORKSPACE`, `OPENSHELL_SYSTEM_GATEWAY_DIR`; optional `HN_ATTACH_MTLS_DIR`. The set is identical in `credcheck` (`ALLOWED`) and `hn-attach` (`ALLOW`); a test checks both directions and `hn doctor` flags any drift (a key accepted by `credcheck` but ignored by `hn-attach` would be silently dropped).
- `OPENSHELL_WORKSPACE` must not be `default`.
- Location: mounted read-only at `/var/run/hn-attach/credential/env`; hn-attach copies nothing to persistent storage (tmpfs state only).
- Expiry is recorded in a non-secret companion `credential-meta` kept in Git: issue date, expiry date, rotation owner role. Dates only; no identifiers, no values.
- A failed login returns `hn-attach` exit 13 (`auth_failed`); no silent retry. `hn-attach` also maps `Unauthenticated` at `sandbox get` to rc 13 (orchestrator decision, FIND-113).
- Secret values never appear in argv, logs, fixtures or this repository.
