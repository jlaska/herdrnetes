# ADR-0003: Agent start through a separate provisioner (amends ADR-0002 decision 1)

- **Status:** **Proposed** (agent-generated, 2026-12-12). **Not accepted.** It governs nothing until the owner accepts it, and acceptance grants no live permission. Offline design and implementation may proceed against this draft. Nothing here authorizes a deployment, a credential, or a cluster, gateway or policy change.
- **Date:** 2026-12-12
- **Decider:** owner. The owner chose option B for MVP-D2 and stated that the MVP user population is a single trusted operator ([#141](https://github.com/jlaska/herdrnetes/issues/141), 2026-12-12). This ADR turns that choice into a reviewable architecture decision; the ADR itself is not approved.
- **Amends:** [ADR-0002](ADR-0002-openshell-owned-execution.md) decision 1 only (who creates and deletes sandboxes). See "What this does not change".
- **Evidence:** [MVP-D2 evaluation](../design/mvp-d2-agent-start.md) (PR #150), [provisioner design](../design/mvp-provisioner.md), Herdr v0.9.5 source (commit `2ecf19a92fc3a7fff75b6ce3655ef04f4625ec01`), merged `platform/cli` (`hn`), `deploy/base`, `deploy/components/remote-access`, `platform/images/herdr`.
- **Requirements:** REQ-018 (transparent agent start), REQ-020 (safe cleanup), REQ-015, REQ-016, REQ-008, REQ-007, REQ-021; relates to REQ-014 (#116) and REQ-017 (credential lifecycle).

Labels: **DEM** demonstrated, **DECIDED** accepted by the owner, **SRC** source-verified at a pinned version (read, not run), **DOC** upstream documentation, **INF** inference, **HYP** hypothesis (untested), **P** proposal in this ADR.

## Context

REQ-018 requires that starting an agent is one user action (no `openshell` or `kubectl` command) that provisions an OpenShell sandbox, hydrates the repository, delivers the scoped credential, launches the agent and attaches a Herdr pane. ADR-0002 decision 1 says Herdr never creates, stops or deletes sandboxes, "by convention, not by enforcement", because the Herdr gateway identity holds role `user`.

Herdr 0.9.5 has no mechanism that runs on a `herdr --remote` client. Custom command keybindings, plugin actions and panes run in the Herdr server (the pod) as its user, and the client sends only an opaque command id (SRC; [MVP-D2 evaluation](../design/mvp-d2-agent-start.md) section 3: `src/client/shell/config.rs:237,325`, `src/app/custom_commands.rs:80-226`). A native one-key start therefore has to be run by something in the pod, and it needs a provisioning identity. The owner chose that over keeping provisioning on the operator workstation (option A').

This ADR answers: which identity holds create authority, how the Herdr trigger obtains a sandbox from it, and what limits the damage if the Herdr pod is compromised.

## Decision (P)

1. **A separate provisioner component holds create and delete authority for the start flow.** It is its own Deployment (not a Herdr sidecar) with its own OpenShell gateway identity and its own Kubernetes ServiceAccount. Herdr never creates or deletes a sandbox itself. The Herdr pod only asks the provisioner.
2. **Identity.** The provisioner has its own OIDC client at the gateway, distinct from the Herdr client and from the operator. OpenShell 0.1.9 has no create-only role, so the principal is mapped to the same workspace role `user` that Herdr uses (ADR-0002 decision 1, Security limitations). A stolen provisioner credential therefore has the same ceiling as a stolen Herdr credential today. The credential is mounted read-only as a file using the existing credential-file contract (`platform/contract/cred-file.md`), never in argv, and has the REQ-017 lifecycle (issuance, recorded expiry, rotation, expiry check, runbook).
3. **Request authentication.** The Herdr trigger calls the provisioner over TLS with a **projected ServiceAccount token** (audience `hn-provisioner`, short lifetime, bound to the Herdr pod), mounted only into the `herdr` container. The provisioner validates it with a Kubernetes `TokenReview` and checks that the subject is the Herdr ServiceAccount and the bound pod. A NetworkPolicy also allows ingress to the provisioner only from the Herdr pod. This authenticates the **Herdr pod, not the person** (P; HYP for cluster details). The audience is not the API server's, so the token gives the Herdr pod no Kubernetes API access and `automountServiceAccountToken: false` stays.
4. **Request authorization (P).** The only inputs are a repository **alias** from a configured allowlist and an optional validated branch name. The provisioner chooses the sandbox name (`hn-<slug>-<id5>`), image digest, providers and create flags from its own configuration through the existing create-form guard; a caller cannot supply flags, images, names or URLs. Limits: a maximum number of platform sandboxes (counted from the gateway, which is the authority), at most one start in flight, and a creation rate limit. Refusals are guard refusals (exit code 3 in the contract) with a reason.
5. **Repository token custody (P, MVP-D3).** The provisioner holds a **token store** of single-repository fine-grained tokens, one per alias, in a Secret mounted only into the provisioner pod. For each start it creates a per-sandbox OpenShell provider `<sandbox>-g` from the alias token over stdin, so the sandbox holds only a placeholder (HYP-1 of the credential-delivery record, still to be proven by the live spike). The token never enters the Herdr pod, any argv, any log or any response, and there is **no automatic fallback to an agent-readable raw credential**. A helper-based fallback is not implemented in the MVP provisioner; it would need an explicit per-alias owner opt-in recorded in this ADR.
6. **The pane side stays in Herdr.** The provisioner cannot reach Herdr, and the Herdr trigger never talks to the gateway for create. After the provisioner reports a sandbox ready, the in-pod trigger opens, renames and registers the pane through the local `herdr` CLI and socket (no ssh, no kubectl), then acknowledges. If pane registration fails, the trigger asks the provisioner to abort. `hn-attach` remains the sole attach primitive (ADR-0002 decisions 3 and 7) and still runs under Herdr's own credential.
7. **Failure and cleanup (REQ-018, REQ-020).** Every gateway mutation is preceded by a durable journal entry. A failed or aborted start removes exactly what that request created (never anything else) or reports the exact leftovers (exit 7). Retries are idempotent through a client-supplied key. A start that is never acknowledged is cleaned up after a bounded time by the same rules, or reported.
8. **Delete goes through the provisioner with deletion protection, without the override.** The in-Herdr path can delete a sandbox only if the REQ-015 protection probe says the work is safe. The `--discard-unpushed-work --confirm <name>` override (MVP-D5) is **not** reachable from the pod and stays with `hn` on the operator workstation (break-glass). The provisioner and `hn` share one implementation of the protection algorithm. This is an owner question (see below).
9. **Operator tooling remains.** `hn` on the operator workstation under the operator identity remains the break-glass and diagnostics path (list, status, sweep, override delete). It is not the day-to-day path and is not needed to start or delete an agent.
10. **Reuse, not rewrite.** The provisioner embeds the merged `hn` library (lifecycle, repo, openshell, naming, config, runner) behind a small HTTP layer. The library gets the seams in the [provisioner design](../design/mvp-provisioner.md) section 6 (a gateway-side start and remove that do not touch Herdr). The Herdr image gains only a small sh trigger, `curl` and `jq`.
11. **Packaging.** An optional kustomize component `deploy/components/provisioner/`, not part of the base (REQ-021). The base remains a Herdr with no create path; the component adds the Deployment, its policies and the Herdr StatefulSet patch.

## What this does not change

- ADR-0002 decisions 2 to 7: the agent owns the conversation, Herdr attachment is disposable (`hn-attach`, registered through Herdr's resume interface), credentials are OpenShell providers, per-sandbox PVC plus Git push is the workspace default, the main process is owned by OpenShell under Kata, `hn-attach` is the sole attach primitive. No Herdr fork, no `allow_driver_config`, no Herdr change.
- ADR-0002 decision 1 stays true in this sense: **Herdr** does not create, stop or delete sandboxes. What changes is that "an operator path or a future controller does that" becomes "the operator path or the provisioner does that".
- The Herdr gateway identity stays at role `user` (D4, accepted temporarily). This ADR does not claim to enforce "Herdr never creates"; REQ-014 (#116) remains Future.
- No Kubernetes API access for Herdr, and no change to the sshd sidecar verb allowlist (`status client|server --json`, `remote-client-bridge [--idle-timeout-v1]`), to the Herdr gateway credential file or to the gateway.
- No decision on multi-user operation (see below).

## Single-operator assumption

The owner stated that the MVP user population is a single trusted operator. The provisioner cannot tell users apart: every request comes from the Herdr pod. Anyone who can reach the Herdr pod through the remote-access SSH endpoint already has a shell as the Herdr user (the bridge is a shell in the Herdr container; the shim is not an authorization boundary, `platform/images/herdr/remote/herdr-shim` header), so they can already use the Herdr credential and call the provisioner. Attribution is one operator by assumption. Gateway audit shows the provisioner principal; the provisioner's request log shows request id, alias, sandbox name, outcome and calling pod. If a second user is ever admitted this ADR must be revisited (per-user identity at the provisioner, an approval step, per-user limits).

## Alternatives considered

| Alternative | Why not chosen |
|---|---|
| A / A'. `hn` on the operator workstation, started from a Local workspace or wrapper | The recommendation of the MVP-D2 evaluation; the owner chose B for a one-key start. Remains the break-glass path (decision 9). |
| C. `hn` in the Herdr pod under Herdr's identity (ADR-0002 Alternative E) | Reverses decision 1 in practice, puts repository tokens where every pane can read them, and no constraint is enforceable against a compromised Herdr. |
| Provisioner as a **sidecar in the Herdr pod** (unix socket on a shared volume) | Drops the network hop, TokenReview and NetworkPolicy, but shares the pod lifecycle: a Herdr restart or upgrade (the events ADR-0002 is built to survive) would kill a start in flight, and the credential and token store would share the pod's network namespace and node. A separate Deployment keeps start and cleanup independent of Herdr restarts. |
| Static shared secret instead of a projected token | A manually rotated secret held in Git or Sealed Secrets and in the Herdr pod; no audience binding, no automatic rotation. The projected token is readable by the same pane shells but expires in minutes. |
| NetworkPolicy alone | The sshd sidecar shares the Herdr pod's network namespace (and is now exposed through a LoadBalancer Service), so a pod-level rule cannot separate it from the `herdr` container. A token mounted only in `herdr` can. |
| Thin plugin (#115) as the trigger | Needs plugin registration state (`plugin link`) and a larger trust surface for no extra capability: a `[[keys.command]]` popup gives one action and alias input. The plugin proper (diagnostics) stays post-MVP. |
| Delete through the provisioner **with** the override | Makes the most destructive action reachable from a compromised Herdr. The override is rare and deliberate and the operator workstation can do it. |
| Delete only from the operator workstation | The sshd shim allows no API verbs, so a workstation `hn` cannot close Herdr panes without `kubectl exec`, which the day-to-day path must not need. |
| A Kubernetes controller or `agent-runner` (ADR-0002 Alternative C) | Larger build and review surface. The provisioner is the smallest component that holds create authority for one narrow flow. |

## Consequences

- **New components:** the provisioner (service, image, Deployment, ServiceAccount, TokenReview RBAC, NetworkPolicies, small state volume, token store), a second gateway credential, an in-Herdr sh trigger with `curl` and `jq` in the Herdr image, and a StatefulSet patch for the projected token. Specified in the design document.
- **Honest accounting:** compared with today, the number of create-capable gateway identities goes from one (Herdr, by convention) to **two** (Herdr and the provisioner) until REQ-014 is built. The provisioner is **not** a containment gain by itself. Before REQ-014 it adds: a constrained and audited default path, start and cleanup that survive a Herdr restart, and repository tokens kept out of the Herdr pod and out of agent reach. Its allowlist and limits are real controls for any caller that is not already fully compromised; they do not stop a compromised Herdr from using its own credential.
- **After REQ-014** removes create authority from Herdr, the provisioner is the only create path on the Herdr side. The attach-only broker (#116) and the provisioner are mirror-image components with **separate gateway identities**. They may share a base image and deployment pattern but must not be merged.
- **Repository tokens concentrate** in the provisioner. Compromise exposes all allowlisted single-repository tokens until expiry. Mitigations: one fine-grained token per repository, recorded short expiry, default-deny egress allowing only the gateway, the IdP and the API server.
- **Operations:** the provisioner credential and the token store join credential rotation and expiry checking (REQ-017); health and expiry are exposed through a status endpoint.
- **Failure behaviour (REQ-020):** a start is not tied to the client connection, so a dropped SSH session does not strand a half-created sandbox.
- **User experience:** the user attaches with `--remote-keybindings server` so the server's key binding exists (DOC `persistence-remote.mdx`; SRC `src/client/shell/config.rs:237,325`). With the default local keybindings no custom command is bound.

## Security limitations

- **Compromised Herdr pod (D4, accepted temporarily):** can use its own role-`user` credential as before and can call the provisioner for any allowlisted alias up to the limits. It cannot read repository tokens, choose names, images, flags or repositories, or delete with the override through the provisioner. It can still delete any sandbox through its own role-`user` credential (unchanged until REQ-014).
- **Compromised provisioner:** can create sandboxes for allowlisted aliases, delete sandboxes in the platform workspace, read the alias tokens and use its role-`user` credential beyond the API. Default-deny egress limits exfiltration.
- **Authentication is pod-level (P):** the sshd sidecar shares the Herdr network namespace. The token mount (only in `herdr`) separates it. Any process in the `herdr` container, including operator-opened pane shells, can read the token file and call the provisioner.
- **Not verified:** TokenReview and projected-token behaviour on the cluster; provider attach timing for placeholders (credential-delivery record HYP-1 to HYP-3); whether a custom-command popup works through the sshd bridge with server keybindings; OpenShell 0.1.10 CLI against the 0.1.9 gateway.

## Owner questions (before acceptance)

1. **Override reachability.** Is it acceptable that the `--discard-unpushed-work --confirm <name>` override is available only on the operator workstation (`hn`), not from the Herdr pod? (Recommended: yes. The alternative exposes the most destructive action to a compromised Herdr.)
2. **Token custody.** Is a provisioner-held token store (one single-repository token per allowlisted alias, recorded expiry) acceptable, versus tokens supplied per start by the operator?
3. **Second create-capable identity.** Is it acceptable that, until REQ-014, the provisioner is a second role-`user` identity (D4 extended to it)?
4. **Concurrency limits.** The default is at most 4 platform sandboxes and one start in flight (the D7 acceptance N is 2 plus a 3rd started and deleted). Adjust?
5. **TLS issuance.** The provisioner needs a server certificate and a CA the Herdr pod trusts; with no cert-manager assumed, the owner supplies them through the existing sealed-secret path. Acceptable?

## Revisit

- REQ-014 is built (Herdr no longer has create authority): the provisioner becomes the enforced boundary; consider per-sandbox attach scoping.
- A second user is admitted: per-user identity, approval or limits.
- OpenShell offers a narrower role than `user`: reduce the provisioner principal.
- The credential-delivery spike shows placeholders cannot be delivered after create: create the provider before the sandbox (an internal reorder; no API change).
- Starts in flight are lost on provisioner restart too often: persist more state.
