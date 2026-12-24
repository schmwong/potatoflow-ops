# deploy/: blue-green slots on the single server

**Phase: MVP, foundation stage.** Scripts for `linux/arm64` with systemd and Node 24, written against
`../docs/release-contract.md`. **They have never run on the real server or with the real application**, which has no
release yet. Running them on a server is a hard stop in `../AGENTS.md`: the owner confirms first.

The target needs no compiler or build tool, and these scripts install no packages. Besides Node 24 they use
util-linux `flock`, `curl`, GNU `tar` and coreutils; the installer stops if one is missing.

## Layout

| Path on the server | What |
|---|---|
| `/opt/potatoflow/blue`, `/opt/potatoflow/green` | The two slots, each with `server/` and `web/` |
| `/opt/potatoflow/live`, `/opt/potatoflow/candidate` | Links to a slot. The reverse proxy serves static files through them |
| `/opt/potatoflow/shared/data` | Live data. Only the live server, the weekly job and the scripts touch it |
| `/opt/potatoflow/shared/backups` | Backups, each a copy of the whole data folder with checksums. Root only |
| `/opt/potatoflow/shared/candidate-data`, `candidate-seed` | The candidate's synthetic data, and the saved state it starts from |
| `/opt/potatoflow/shared/replaced` | Data folders set aside by a restore. Root only. Delete once checked |
| `/opt/potatoflow/shared/maintenance` | Exists only during a maintenance window |
| `/etc/potatoflow/` | `deploy.conf`, the application's settings (`live.app.env`, `candidate.app.env`) and generated `*.role.env` files |

A slot is just a place: ports belong to the role. The live server always listens on the live port, whichever slot
it runs from, so the proxy and the health check never change address.

## Scripts (run as root, from `/opt/potatoflow/ops/deploy`)

| Command | Does |
|---|---|
| `candidate.sh <release-folder>` | Verifies `SHA256SUMS`, checks the archives, unpacks into the idle slot and starts it on synthetic data. Deletes it again if anything fails |
| `candidate-stop.sh [--delete]` | Stops the candidate (for a workflow's `always` step). `--delete` after failed tests |
| `candidate-seed.sh` | Saves the candidate's data as the seed |
| `promote.sh <version>` | **Hard stop.** Makes the healthy candidate live, with backup and rollback |
| `restore-drill.sh [backup]` | Restores a backup into a scratch folder and starts a server on it |
| `restore.sh <backup> --replace-live-data` | **Hard stop.** Puts a backup back as the live data |

`install-deploy.sh` (**hard stop**) is run from a checkout and copies these onto the server. The release folder
holds the two archives and `SHA256SUMS`, copied there by whoever fetched them: no token reaches the server.

Scripts print status words and counts only, so that their output is safe in a public workflow log. Command errors
go to `shared/deploy.log` and the server's own messages to the journal, both on the server.

## Before first use (manual steps)

1. Run `uptime/install-uptime.sh`, then `sudo sh deploy/install-deploy.sh`.
2. Fill in `/etc/potatoflow/deploy.conf` (ports, start file, data folder variable) and run the installer again.
3. Put the application's settings in `/etc/potatoflow/live.app.env` and `candidate.app.env`, root only. Give the
   candidate its own secrets, never the live ones.
4. Set up the reverse proxy (below). These scripts do not.
5. Create the smoke-test account and save the seed (below).
6. After the first promotion, and **before the first real tenant**, run `restore-drill.sh`.

## What the reverse proxy must do

Headers and types are in the release contract. For the slots:

- Live origin: static files from `/opt/potatoflow/live/web`, `/api/` to the live port.
- Candidate origin: static files from `/opt/potatoflow/candidate/web`, `/api/` to the candidate port.
- While `/opt/potatoflow/shared/maintenance` exists, answer the **live** `/api/` with the contract's `503`.
- Follow the links on each request, so that a promotion needs no reload.

## Promotion and rollback

`promote.sh` takes the job lock, opens the window, stops the live server, backs up, starts the new release (it
migrates, then listens), checks `/healthz`, switches the `live` link and closes the window.

If the new release fails, the backup is restored and the previous release is started. No client write is lost,
because the window was open throughout. If the rollback fails too, **the window stays open** and a person has to
act: fix the cause, or use `restore.sh`. Delete `shared/maintenance` by hand only after the live server is healthy
(or, after a failed first deployment, when there is nothing to serve).

## Health check during a window

`uptime/health-check.sh` checks and restarts nothing while the window is open, and reports a failure if it stays
open for more than 30 minutes (`HEALTH_MAINTENANCE_MAX_SECONDS`). Outside a window it restarts only while holding
the job lock, so it cannot race a promotion. While the weekly job holds the lock, a restart waits.

## Restore drill

`restore-drill.sh` without a name stops the live server while it copies the data (a short window), then restores
the copy elsewhere, verifies checksums, starts the live release on it and checks `/healthz`. The scratch copy is
deleted whether the drill passes or fails. With a backup name, the live server is not touched.

A passing drill shows that the files come back intact and the server can open them. It does not show that the
contents are complete or correct. Backups stay on this machine, so they do not survive losing it.

## Smoke-test account and its secret

The candidate holds synthetic data only. Its unit runs as a separate user and cannot read live data or backups.

1. Run `candidate.sh` on a release. With no seed saved, it starts with empty data.
2. At the candidate's origin, create one smoke-test tenant and account through the application's normal first-time
   setup, with made-up names only. **The exact steps come from the application and are not known yet.**
3. Run `candidate-seed.sh`. Every later candidate starts from this state.
4. Store the sign-in secret as an Actions secret in the repository that runs the smoke tests. Never pass it as a
   `workflow_dispatch` input (inputs are not masked), and never put it in this repository, a log or a journal. This
   repository's workflows never handle it.
5. To rotate it, or after a release changes how sign-in data is stored, repeat these steps.

## Weekly job schedule

The day and time in `WEEKLY_JOB_SCHEDULE` are **Asia/Singapore (UTC+8)**, whatever the server's clock zone; the
installer adds the zone to the timer and asks systemd to check it. The job runs under the same lock as promotion,
never during a window, and exits quietly if the lock is busy. Backup names and `deploy.log` use UTC.

## Testing

```sh
sh deploy/tests/simulate.sh
```

It runs the real scripts against stand-ins for `systemctl`, `flock`, `curl` and others. It covers order, refusals
and rollback, but not systemd, real locking, file permissions or the units' sandboxing.

Those are covered by `tests/arm64-pass.sh`, on a **disposable** Linux arm64 machine with a stand-in server. It changes
the machine and refuses to run where an install already exists. To run it on a GitHub arm64 runner, push a tag:

```sh
git tag arm64-test-<n>
git push origin arm64-test-<n>
```

Passed on 2026-12-25 on `ubuntu-24.04-arm`: 47 of 47.

## Still unproven or open

- Install, promotion and restore drill on the real server, including Oracle Linux (with SELinux) if that is used.
- Anything with the real application: its start file, migrations, database files, weekly job and first-time setup.
- How a public test runner completes the normal sign-in with a stored secret.
- The reverse proxy, a reboot in the middle of things, the weekly timer actually firing, and the stale-window report.
