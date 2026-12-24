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
