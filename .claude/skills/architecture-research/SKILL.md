---
name: architecture-research
description: Research upstream capabilities at pinned versions, compare integration/storage/execution alternatives, and develop proposed architecture decisions without live deployment.
---

# Architecture research

- Read the issue, current requirements, accepted ADRs, relevant experiments and proposed ADRs. Identify the decision being informed and its evidence gaps.
- Inspect authoritative docs and implementation at the actual pinned versions/digests. Record references and relevant source paths; distinguish pinned support, newer support, proposals and unsupported assumptions. Use existing experiment evidence rather than repeating tests without justification.
- Compare the smallest viable solution with materially different alternatives. Prefer existing upstream APIs and unmodified software; justify any new controller, service, fork or gateway permission by a concrete requirement.
- Assess lifecycle ownership and identities, user experience, security and credential blast radius, persistence, failure recovery, upgrade compatibility, concurrency, scheduling/storage semantics, operational burden and incremental MVP delivery as applicable.
- Produce a capability/alternatives matrix, explicit component responsibilities and tradeoffs, recommended sequence, hypotheses/limitations and minimal follow-up validation. Label every claim as observed, source-verified, inferred or untested.
- Coordinate with other research and experiment owners; reconcile conclusions against pinned compatibility, security and acceptance criteria. Independent review challenges claims and the necessity of proposed components.
- Write proposed ADRs only; specify implications for existing decisions without silently superseding them. Offline research does not authorize policy changes, plugin implementation, live experiments or new services.
