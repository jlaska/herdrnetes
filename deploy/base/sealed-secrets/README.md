# Sealed secrets (credential lifecycle, #119)

Templates only. This directory holds no values and no ciphertext. It is not referenced by any
kustomization; workstream D's overlay includes the real SealedSecret.

- `herdr-gateway-credential.sealedsecret.template.yaml`: shape of the single Secret that carries the
  Herdr gateway credential file (key `env`, `KEY=VALUE` lines per `platform/contract/cred-file.md`).
- Sealing mechanism: Bitnami Sealed Secrets is the **proposed** default (design 4 B names SealedSecret).
  The owner may choose another mechanism (external secrets operator, SOPS); the runbook steps that
  stay the same are: file mode 0400, mounted read-only at `/var/run/hn-attach/credential/env`, expiry
  recorded in `deploy/credential-meta.yaml`. Owner decision, see the runbook.
- Sealing happens on the owner's workstation against the cluster's sealing certificate. The plaintext
  file never enters Git, a PR, a log or an agent session. Only ciphertext may be committed, and only
  in the overlay.
- Strict scope: the ciphertext is bound to the Secret name and namespace; changing either requires
  re-sealing.
- Policy tests (`tests/policy/test_cred_no_plaintext.py`) fail on plaintext secret material anywhere
  under `deploy/` and on any template placeholder that looks like real ciphertext.

Procedure: `docs/runbooks/credential-rotation.md`.
