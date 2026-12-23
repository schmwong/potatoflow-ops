# Journal — Reconcile the release contract

**Date**: 2026-12-23
**Task**: Apply the maintainer's public-safe delta to `docs/release-contract.md`
**Branch**: docs/release-contract-update
**Reporter**: operations session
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

1. Review the pull request from `docs/release-contract-update`.
2. When the application's first release exists, compare it with `docs/release-contract.md`.

## Update: full Part 2 text applied

The maintainer supplied the full Part 2 text, which **replaces the earlier summary-based wording** above, including
the header values that were marked as proposals.

| Area of `docs/release-contract.md` | Change |
|------------------------------------|--------|
| Server asset | No third-party packages or compiled add-on; nothing installed or built on the target |
| Proxy rules | Exact cache and type rules, `.br` with `Vary: Accept-Encoding`, `/api/` pass-through |
| Isolation and CSP | COOP/COEP proposal removed: not required. No Content-Security-Policy in the contract yet |
| Host names | One stable HTTPS name per environment; `staging.<domain>`; passkey and origin notes |
| Stop, weekly job, migration window, health | Replaced or added as given; promotion takes the job's lock; `503` body and `Retry-After: 5` on `/api/` only |
| Open items | Drain, weekly-job lease, cross-origin address and security headers added |

Reconciled beyond the given text: the server migrates when it starts, so the separate "migration command" was removed
from the migrations row, the promote flow and the open items.

The health check open item is now stated more strongly: the port refuses connections during a migration, so a
restart could interrupt it. `uptime/health-check.sh` was not changed.

| Command | Log file | Result |
|---------|----------|--------|
| `sh scripts/check-public.sh` | `logs/2026-12-23-public-check-run3.log` | pass, no findings |
| `sh -n` on the leak scan, uptime scripts and git hooks | `logs/2026-12-23-sh-syntax-run2.log` | 6 passed, 0 failed |

The comparison with Part 2 listed under Outstanding Items is done.

## Update: clean branch, repository rule and open items

| File / area | Change | Why |
|-------------|--------|-----|
| Branch and pull request | Work recommitted on `docs/release-contract-update` from `main`; the earlier pull request is closed and its branch deleted. No force-push | The earlier commit messages and Reporter field did not follow the owner's rules |
| `AGENTS.md` | New hard rule: no AI attribution in anything written for this repository | The rule was missing here |
| `.github/pull_request_template.md` | New minimal template with a checklist | Puts the rules in front of each pull request |
| `docs/release-contract.md` | Open items added | Gaps found when the contract was compared with the maintainer's documents |

The new pull request is a draft and is **not to be merged** until the first two open items are settled: the
candidate's data and sign-in for smoke tests, and whether the server asset holds built JavaScript only. The other
new open items (install step, runtime configuration, tenant databases, schedule time zone, what is already built)
are for a follow-up pass.

| Command | Log file | Result |
|---------|----------|--------|
| `sh scripts/check-public.sh` | `logs/2026-12-23-public-check-run4.log` | pass, no findings |
| `sh -n` on the leak scan, uptime scripts and git hooks | `logs/2026-12-23-sh-syntax-run3.log` | 6 passed, 0 failed |

## Update: candidate data and release format settled

The owner settled both points that held the pull request.

| File / area | Change | Why |
|-------------|--------|-----|
| `docs/release-contract.md` | Candidate runs on synthetic data only, with a dedicated smoke-test tenant and account and normal sign-in; "copy of live data" wording removed | Owner decision |
| `docs/release-contract.md` | Server asset is built JavaScript, no raw `.ts`; still nothing installed or built on the target | Owner decision |
| `docs/release-contract.md` | The two "to settle" open items removed; the remaining gaps stay open for the next app and deploy pass | Owner decision |

ADR: `docs/adr/2026-12-23/110350-synthetic-candidate-data-and-built-releases.md`

One effect to watch: a migration is no longer tried on a copy of live data before promotion, so backup and restore
are the safety net.

| Command | Log file | Result |
|---------|----------|--------|
| `sh scripts/check-public.sh` | `logs/2026-12-23-public-check-run5.log` | pass, no findings |
| `sh -n` on the leak scan, uptime scripts and git hooks | `logs/2026-12-23-sh-syntax-run4.log` | 6 passed, 0 failed |

Next step: the owner marks the pull request ready for review and merges it.


## Update: decision accepted, merge requested

The owner accepted the ADR and asked for the pull request to be marked ready and merged.

| File / area | Change |
|-------------|--------|
| `docs/adr/2026-12-23/110350-synthetic-candidate-data-and-built-releases.md` | Status set to Accepted |
| `docs/release-contract.md` | Two open items marked for the deploy-script pull request: restore test, smoke-test account |

| Command | Log file | Result |
|---------|----------|--------|
| `sh scripts/check-public.sh` | `logs/2026-12-23-public-check-run6.log` | pass, no findings |
| `sh -n` on the leak scan, uptime scripts and git hooks | `logs/2026-12-23-sh-syntax-run5.log` | 6 passed, 0 failed |

### Next steps for the deploy-script pull request

1. Start from the open items in `docs/release-contract.md`.
2. Try a restore of a backup before the first real tenant.
3. Settle how the smoke-test account is created and how its sign-in secret reaches the test runner.
4. Pause the health check, or make it respect the migration window.
