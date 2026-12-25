# Run releases in two slots behind role ports, with a maintenance window flag and a saved synthetic seed

**Status**: Accepted

## Context

One server runs the live release and tries each candidate beside it. The release contract fixes the order of a
promotion but not how the server is laid out, how the health check and the weekly job stay out of the way, or how
the candidate gets the synthetic account that ADR
`docs/adr/2026-12-23/110350-synthetic-candidate-data-and-built-releases.md` requires.

Alternatives not chosen:

- Fixed ports per slot: the proxy and the health check would have to change address at every promotion.
- Pausing the health timer for a promotion: a script that dies would leave the check switched off unnoticed.
- One user for the live server and the candidate: the candidate could reach live data through the live processes.
- Test-only endpoints to seed the candidate: ruled out by the earlier ADR.

## Decision

- Two slots, `blue` and `green`. The live and candidate **ports belong to the role**; links name the slot.
- A flag file marks a maintenance window. The proxy answers `/api/` with `503` while it exists, the health check
  pauses, and the weekly job does not start. It stays open after a failed first deployment or a failed rollback,
  until a person clears it.
- One job lock is shared by promotion, restore, drill, the weekly job and health restarts, and is taken **before**
  the live server is stopped. A second lock allows one deploy operation at a time.
- The application is told its data folder through an environment variable and keeps every database file under it.
- The candidate runs as its own user, on a copy of a seed saved from a first manual provisioning.
- A backup is a checked copy of the whole data folder, taken with the server stopped.
- The weekly job's schedule is read as `Asia/Singapore` (UTC+8).

## Consequences

- The proxy has to follow the links and honour the flag; it is not written yet.
- A forgotten window keeps the API closed. The health check reports it after 30 minutes but does not clear it.
- Copying the whole folder is simple and needs no database tool, but the window grows with the data.
- Backups stay on the server, so losing the server loses them.
- The seed has to be made again if a release changes how sign-in data is stored.
- Exercised on a throwaway arm64 runner with a stand-in server; not yet on the real server or with the
  application.
