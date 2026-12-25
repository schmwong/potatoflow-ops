# Journal — Deploy and watchdog scripts

**Date**: 2026-12-25
**Task**: Draft the blue-green deploy, backup and restore scripts and gate the health check
**Branch**: feat/deploy-scripts
**Reporter**: operations session
**Target environment**: Linux arm64 with systemd and Node 24 (not yet run there)

## Summary

The deploy scripts were written against the release contract and the accepted ADR, and the health check now stays
out of a maintenance window. They have only been run in a simulation on a development machine without Linux.
Nothing was run on any server.

## Changes

| File / area | Change | Why |
|-------------|--------|-----|
| `deploy/` | Candidate, promotion, rollback, seed, backup, restore and drill scripts, units, config example, installer, README | The contract's deploy flow |
| `uptime/health-check.sh` | Pauses during a window, reports a stale window, restarts only under the job lock | It could restart the server during a migration |
| `deploy/tests/simulate.sh` | Simulation of the scripts against stand-in commands | No Linux available here |
| `docs/release-contract.md` | Data folder variable, archive layout, schedule time zone, lock order, open items | What the scripts rely on |
| `README.md`, `uptime/README.md` | Point to `deploy/` | Keep them true |

## Decisions

- ADR: `docs/adr/2026-12-25/013508-blue-green-slots-and-maintenance-window.md` (Proposed)
- Nothing about the application was guessed: its start file, data folder variable and weekly job are server settings.

## Verification

| Command | Log file | Result |
|---------|----------|--------|
| `sh deploy/tests/simulate.sh` | `logs/2026-12-25-deploy-sim-run5.log` | 77 passed, 0 failed |
| `shellcheck -x` on `deploy/` and `uptime/` scripts | none, no output | clean |
| `shellcheck` on the older scripts, before this work | none | 2 warnings in the managed pre-push hook, not edited |

The simulation found one real bug before it passed: a first promotion would have stopped on the missing live-slot
file. `shellcheck` 0.12.0 was installed on the development machine with the owner's approval.

## Constraints touched

Hard stop 3: promotion, restore and install scripts were written at the owner's request and not run. Public
repository: no ports, addresses, names or secrets are committed.

## Outstanding Items

- Never run on Linux: systemd units, sandboxing, file permissions, real `flock`, the timer's time zone.
- Reverse proxy and deploy workflows are not written.
- The managed `pre-push` hook fails `shellcheck` with two warnings; its master copy is elsewhere.
- Application-side answers are listed under open items in `docs/release-contract.md`.

## Next Steps

1. Review the draft pull request from `feat/deploy-scripts`.
2. On a Linux arm64 test machine, with the owner's confirmation: install, run a candidate, promote, then
   `sudo sh restore-drill.sh`.
3. Write the reverse proxy configuration and the deploy workflows.

## Update: design approved, arm64 test pass

The owner approved the design choices (ports by role, a separate candidate user, the data folder requirement, the
early lock, and a window that stays open after a failed first deployment or rollback). The ADR stays Proposed until
reviewed. The pull request is not to be merged yet. The owner chose a GitHub arm64 runner for the test pass and
approved that exception to the runner rule in `AGENTS.md`.

| File / area | Change |
|-------------|--------|
| `deploy/tests/arm64-pass.sh`, `.github/workflows/arm64-test.yml` | Real pass with a stand-in server, run by pushing an `arm64-test-*` tag |
| `deploy/` scripts and tests | Cleared info notes from the runner's older `shellcheck` |
| Contract, `deploy/README.md`, ADR | Result recorded; what is still unproven listed |

| Run | Result |
|-----|--------|
| `arm64-test-1` | failed at lint (info notes only); the pass did not run |
| `arm64-test-2` | lint clean, simulation 77 passed, real pass 47 passed, 0 failed |

Local log: `logs/2026-12-25-deploy-sim-run7.log`.
The tags `arm64-test-1` and `arm64-test-2` were deleted from GitHub after the results were recorded.

Still unproven or open: install, promotion and restore drill on the real server and with the real application, and
how a test runner completes the normal sign-in. The older notes about never having run on Linux are superseded by
this update.


## Update: decision accepted, merge approved

The owner accepted the ADR and asked for the pull request to be squash-merged. At the owner's request, workflows from
fork pull requests now need approval for all external contributors. This replaces the earlier notes that the ADR was
Proposed and that the pull request was not to be merged. What is unproven or open stays as listed above.
