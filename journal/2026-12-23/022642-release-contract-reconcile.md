# Journal — Reconcile the release contract

**Date**: 2026-12-23
**Task**: Apply the maintainer's public-safe delta to `docs/release-contract.md`
**Branch**: docs/reconcile-release-contract
**Reporter**: Claude Code / Claude Sonnet 5.6
**Target environment**: n/a (documentation only)

## Summary

The draft release contract was brought in line with the maintainer's summary of the delta. The full delta guide is
not in this repository, so only the points in that summary were applied, and exact proxy header values are marked in
the contract as proposals. No script, workflow or server was changed.

## Changes

| File / area | Change | Why |
|-------------|--------|-----|
| `docs/release-contract.md` | `service-worker.js` added to the web build; server bundle is pre-built for `linux/arm64`, no install scripts on the target | Delta |
| `docs/release-contract.md` | New proxy section (cache, `application/wasm`, COOP/COEP) and staging host name section | Delta |
| `docs/release-contract.md` | `SIGTERM` closes immediately (replaces "finish in-flight requests"); proxy `503` migration window in the promote and rollback flow; weekly job under host `flock` | Delta |
| `docs/release-contract.md` | Open items added: immutable caching, weekly job details, health check during the migration window | Not settled by the delta |

## Decisions

- Header values are written as proposals, because the delta summary names the invariants but not the values.

## Verification

| Command | Log file | Result |
|---------|----------|--------|
| `sh scripts/check-public.sh` | `logs/2026-12-23-public-check-run1.log` | pass, no findings |
| `sh -n` on the leak scan, uptime scripts and git hooks | `logs/2026-12-23-sh-syntax-run1.log` | 6 passed, 0 failed |
| `shellcheck` | none | not run: not installed; no shell script changed |

## Constraints touched

Public repository: the contract holds placeholders only (no domain, address or secret). No hard stop touched.

## Outstanding Items

- Compare the contract with Part 2 of the delta guide, especially the header values.
- `uptime/health-check.sh` can restart the backend during a migration window longer than about three minutes. To be
  handled when the deploy scripts are written.

## Next Steps

1. Review the pull request from `docs/reconcile-release-contract`.
2. When the application's first release exists, compare it with `docs/release-contract.md`.
