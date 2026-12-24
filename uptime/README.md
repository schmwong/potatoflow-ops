# uptime/ — keeping the UAT node up

Scripts for the single OCI Always Free node (decision recorded in the private app repo). They contain no secrets and
nothing tenant-specific. The backend side of the health contract (`GET /healthz` on 127.0.0.1:3000, 200 or 503)
is implemented by the application (see `../docs/release-contract.md`). The backend units, backup and the restore drill are in
`../deploy/`. Not yet written here: provisioning and the reverse proxy.

## What is here

| File | Purpose |
|---|---|
| `guard.mjs` | Keeps the instance from looking idle. `memory` holds a share of RAM; `cpu` burns idle-priority CPU for a while; `status` prints local numbers. Plain Node, no dependencies |
| `systemd/potatoflow-guard-memory.service` | Runs `guard.mjs memory` all the time. Killed first if memory runs short |
| `systemd/potatoflow-guard-cpu.service` + `.timer` | A 10-minute CPU burst every hour at idle priority, so the backend always wins the CPU |
| `health-check.sh` + `systemd/potatoflow-health.*` | Every minute: backend `GET /healthz` and disk space. Restarts the backend only after 3 failures in a row. Pauses during a maintenance window (see `../deploy/README.md`) |
| `install-uptime.sh` | Copies the above to `/opt/potatoflow/ops` and `/etc/systemd/system`, then enables them. Run as root, safe to repeat |

## Why

Oracle may reclaim an Always Free instance when, over 7 days, the 95th-percentile CPU, network and (A1 only)
memory utilisation are all under 20%. A lightly used business app does exactly that. The owner has decided
**not** to move to Pay As You Go (budget is $0), so this guard is the only protection; a rebuild from the
nightly snapshot is the fallback.

Defaults: hold 30% of RAM (leaving at least 1 GiB free) and burst 10 minutes in every hour. My reading is that
one metric over 20% is enough, and the guard drives two. **This is not confirmed by Oracle.** After installing,
check the instance's own Monitoring graphs (CPU utilisation and memory utilisation) over a few days and tune the
settings below if the 95th percentile is not clearly above 20%.

## Install (on the instance, Oracle Linux or Ubuntu with systemd and Node)

```
cd uptime
sudo ./install-uptime.sh
systemctl list-timers 'potatoflow-*'
node /opt/potatoflow/ops/guard.mjs status
```

## Settings

Edit the `Environment=` lines in the unit files (then `sudo systemctl daemon-reload` and restart), or add a
drop-in with `sudo systemctl edit <unit>`.

| Variable | Default | Meaning |
|---|---|---|
| `GUARD_MEMORY_PERCENT` | 30 | Share of total RAM to hold |
| `GUARD_MEMORY_RESERVE_MIB` | 1024 | Always leave this much available for real services |
| `GUARD_CPU_BURST_SECONDS` | 600 | Length of each CPU burst |
| `GUARD_CPU_THREADS` | all CPUs | Threads used by a burst |
| `HEALTH_BACKEND_URL` | `http://127.0.0.1:3000/healthz` | Backend health endpoint (the backend must return 200 only if it can read and write its databases) |
| `HEALTH_BACKEND_UNIT` | `potatoflow-backend.service` | Unit restarted after repeated failures |
| `HEALTH_FAILS_BEFORE_RESTART` | 3 | Consecutive failed minutes before a restart |
| `HEALTH_DISK_MAX_PERCENT` | 85 | Disk fullness that counts as a failure (needs a human, not a restart) |
| `HEALTH_MAINTENANCE_MAX_SECONDS` | 1800 | A maintenance window open longer than this counts as a failure |

## Not covered by these scripts

- **The Oracle account itself.** Accounts idle for 30 days or more may be deemed abandoned and suspended (OCI
  FAQ). Log in to the console at least monthly.
- **Network utilisation.** Not driven by the guard.
- **Whether Oracle accepts synthetic load.** Not verified.

## Test locally (no install)

```
node uptime/guard.mjs status
GUARD_CPU_BURST_SECONDS=2 node uptime/guard.mjs cpu
GUARD_MEMORY_PERCENT=2 timeout 4 node uptime/guard.mjs memory
sh -n uptime/health-check.sh
```
