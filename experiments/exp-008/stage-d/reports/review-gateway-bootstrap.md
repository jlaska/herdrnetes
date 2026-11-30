# EXP-008 Stage D: review of the D1 gateway-bootstrap / network-preflight / Kata-gate change

Agent-generated, 2026-11-30. Tracking: issue #39. Not approved. Independent reviews of the first implementation commit (`e35c85a`);
dispositions by the Opus orchestrator. All verification offline (`KUBECONFIG=/dev/null`); no cluster, registry write or credential.

## Sonnet: security and lifecycle (no BLOCKING findings)

| # | Severity | Finding | Disposition |
|---|---|---|---|
| 1 | SHOULD-FIX | `ca.crt`: bytes appended inside a CERTIFICATE block's DER are ignored by `openssl x509 -inform DER` and would ship verbatim | **Fixed.** Each certificate must re-encode to exactly its DER; the ConfigMap carries the canonical PEM, which is what is hashed and checked in the pod. Test: "bytes appended inside the CA certificate's DER" |
| 2 | SHOULD-FIX | `idp_cidr_ok` accepts any pod-resolved address (metadata, loopback, in-cluster) | **Fixed.** Reserved answers STOP `net dns`, and `idp_cidr_ok` refuses them too; RFC1918/CGNAT needs the owner override `IDP_CIDR_PRIVATE_OK=1` |
| 3 | SHOULD-FIX | Nothing checks `ipBlock` at apply time; `render.sh` accepts /0 | **Fixed.** The KW apply guard refuses any `ipBlock` that is not IPv4 /24..32; `render.sh` enforces /24..32 |
| 4 | SHOULD-FIX | `ext_443=blocked` is also printed when the probe host does not resolve | **Fixed.** `ext_dns=ok` is required |
| 5 | SHOULD-FIX | `net verify` does not re-check the answers against the applied CIDR | **Fixed** |
| 6 | SHOULD-FIX | `read_file` does lstat then open, with an unbounded read | **Fixed.** `O_NOFOLLOW` + `fstat` + bounded read; group-writable or foreign-owned inputs are refused |
| N | NIT | BOM/NUL/UTF-16, duplicate keys, all-hex hostnames classed as IPs, non-443 issuer, `..` in apply path | **Fixed** (each tested) |
| N | NIT | `gwcfg` runs after the StatefulSet (and Secret) is applied | Accepted. The check precedes `client_start` and every attach; a mismatch STOPs and cleanup removes the namespace |
| N | NIT | The `net verify` precondition is enforced only in live mode | Accepted. Covered by `D1_REQUIRE_NET=1` tests |
| N | NIT | IdP addresses in `obs/net-*.txt` may be private | They stay in `$HX`. If ever archived, redact them under the existing evidence rule |

## Haiku: manifests, rendering, coverage

- Every one of the 18 required failure-injection cases has at least one named test. None is missing.
- The Herdr and P3 pods mount and set environment identically; no reference to `openshell-client-tls` exists; netcheck carries no volume, env or Secret.
- Note (pre-existing, unverified): the credential mount `/var/run/hn-attach/credential` may nest inside the `/run/hn-attach` emptyDir if
  `/var/run` is a symlink to `/run` in the image. Recorded as a check for the first live pod (the `credperm` preflight would STOP if the file
  is not visible). No change.

## Final offline results (head of the PR)

`tests/d1/run.sh` PASS 1008 / FAIL 0 / SKIP 2 after the owner-review correction round (`gateway_port` must be 8080; TLS/OIDC verification stages clarified; was 997 at `9d69835`) (kubeconform needs network; RUN_EXISTING is run separately). `tests/hn-attach/run.sh` PASS 133 / FAIL 0 /
SKIP 1 (dash is not installed on the host; bash --posix ran). `stage-c4/tests/run-all.sh` (which includes stage-c): rc 0. `tests/image/run.sh`
was **not run**: it starts containers, and the session's permission policy declined container runs. The image inputs are unchanged
(no diff under `image/`; `hn-attach` sha256 `b4ecc6af…` is asserted).
