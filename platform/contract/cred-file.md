# Credential file contract (hn-attach)

Owned by workstream A; consumers: hn-attach (platform/attach), deploy (Secret mount), credential rotation runbook. Design section 4 B.

- Format: `KEY=VALUE`, one per line, values unquoted, no command substitution, no `export`, no comments in value position.
- Allowlist (any other key is ignored and reported, never exported):
  `OPENSHELL_OIDC_CLIENT_SECRET`, `OPENSHELL_GATEWAY`, `OPENSHELL_WORKSPACE`, `OPENSHELL_SYSTEM_GATEWAY_DIR`; optional `HN_ATTACH_MTLS_DIR`.
- `OPENSHELL_WORKSPACE` must not be `default`.
- Location: mounted read-only at `/var/run/hn-attach/credential/env`; hn-attach copies nothing to persistent storage (tmpfs state only).
- Expiry is recorded in a non-secret companion `credential-meta` kept in Git: issue date, expiry date, rotation owner role. Dates only; no identifiers, no values.
- A failed login returns `hn-attach` exit 13 (`auth_failed`); no silent retry.
- Secret values never appear in argv, logs, fixtures or this repository.
