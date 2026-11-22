# Release contract: what this repository expects from the application

**Status: Draft.** The application does not produce a release yet. Nothing below is implemented on the
application side; this file says what the deploy scripts will be written against. When the application's first
release exists, compare it with this file and change whichever is wrong. This repo's agent knows the
application only through this file.

## What a release is

A GitHub release of the private application repository, tagged `vMAJOR.MINOR.PATCH-rc.N` (release candidate)
or `vMAJOR.MINOR.PATCH` (production). **The same files are promoted from candidate to production; nothing is
rebuilt.** A release has exactly these assets (names are proposals):

| Asset | Contents |
|---|---|
| `potatoflow-web-<version>.tar.gz` | The static browser build: `index.html`, `200.html` (the single-page fallback), `_app/`, `manifest.json`, and pre-compressed `.br` files. No source maps |
| `potatoflow-server-<version>.tar.gz` | The packaged Node server and its production dependencies, plus `migrations/*.sql` (timestamped, forward-only) |
| `SHA256SUMS` | One checksum line per asset. Scripts refuse to continue unless every checksum matches |

Releases are fetched from the private repository at run time with a read-only token. They are never
committed here and never uploaded as workflow artifacts.

## What the server promises

| Item | Contract |
|---|---|
| Health | `GET /healthz` on the loopback address returns `200` only when the server can read and write its databases, otherwise `503`. The uptime scripts depend on it |
| Binding | Loopback only. The port comes from the `PORT` environment variable. The live and candidate ports are repository variables, not written in files |
| Static files | The web build is served by the reverse proxy. Unknown paths map to `200.html` |
| Migrations | The application applies its own migrations (a command the application will provide). **These scripts never run SQL themselves.** The candidate runs against a **copy** of the live database; the live database is migrated only at promotion, after a backup |
| Stop | Responds to `SIGTERM` by finishing in-flight requests, then exiting |

## What this repository does with a release

```
candidate: download -> verify checksums -> start beside the live slot on the candidate port,
           on a copy of the live data -> check /healthz
test:      dispatch the Playwright smoke workflow against the candidate, then poll its result
           (one run, no callbacks between repositories)
promote:   (only if the tests passed) back up, migrate live data, switch the proxy, check /healthz
rollback:  (on any failure) stop and delete the candidate; keep the live slot. If promotion had
           already migrated the live data, restore the backup (writes since the backup are lost, which is
           why migrations are written expand-then-contract)
```

Status words posted back to the application commit: `staging/verified` (candidate passed) and
`production/deployed`. Counts and status words only, never test or server output.

## Open items

- The server package format, the migration command and the exact asset names (application side).
- How the public test runner presents a client certificate to the staging host (mutual TLS) and which
  secrets that needs.
- Whether `workflow_dispatch` polling needs more than one token; expected: one token with Actions write on the
  Playwright repository, one with Contents read on the application repository, one with Commit statuses write
  on the application repository.
- Nothing in this file creates cloud resources. OpenTofu, OIDC and Ansible are deferred (see `AGENTS.md`, "Hard
  stops").
