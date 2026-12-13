<!-- Agent-authored PRs: the first body line must be `*Agent-generated (Claude Code).*` and the title must end with "(agent-generated; offline)" or "(agent-generated; live-verified)". -->
*Agent-generated (Claude Code).* <!-- delete this line for a human-authored PR -->

Refs #<issue>  <!-- never Closes/Fixes: the owner closes issues -->

## Summary

## Offline or live
- [ ] Offline only (no cluster, gateway, credential, registry or model spend), or
- [ ] Live step performed under the owner authorization record: <link>

## Acceptance criteria addressed
<!-- one line per criterion with evidence (test name or file:line); list what remains (live or blocked) -->

## Checklist
- [ ] Stubs and fixtures compared with the live shape or pinned source; provenance recorded in `tests/fixtures/PROVENANCE.md` (state DEM, SOURCE-DERIVED or STUB-DERIVED and what is unverified)
- [ ] `tools/check.sh` result: <pytest counts; private-identifier scan line>
- [ ] Publication scan clean: no tokens, keys, hostnames, addresses or private identifiers in the diff or this description
- [ ] No ADR, requirement or safety control weakened; no `.github/workflows/` change by an agent

🤖 Generated with [Claude Code](https://claude.com/claude-code) <!-- agent PRs only -->
