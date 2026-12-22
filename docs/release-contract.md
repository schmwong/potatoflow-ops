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
| `potatoflow-web-<version>.tar.gz` | The static browser build: `index.html`, `200.html` (the single-page fallback), `service-worker.js` (that name, not `sw.js`), `manifest.json`, `_app/`, and pre-compressed `.br` files. No source maps |
| `potatoflow-server-<version>.tar.gz` | The Node server, pre-built for `linux/arm64` with its production dependencies, plus `migrations/*.sql` (timestamped, forward-only). See "Server bundle" |
| `SHA256SUMS` | One checksum line per asset. Scripts refuse to continue unless every checksum matches |

Releases are fetched from the private repository at run time with a read-only token. They are never
committed here and never uploaded as workflow artifacts.

## Server bundle

The server asset is ready to run on the target (`linux/arm64`, Node 24) once unpacked. Any native dependency is
already built for that platform. These scripts do **not** install, compile or run package lifecycle scripts on the
server.

## What the server promises

| Item | Contract |
|---|---|
| Health | `GET /healthz` on the loopback address returns `200` only when the server can read and write its databases, otherwise `503`. The uptime scripts depend on it |
| Binding | Loopback only. The port comes from the `PORT` environment variable. The live and candidate ports are repository variables, not written in files |
| Static files | The web build is served by the reverse proxy. Unknown paths map to `200.html` |
| Migrations | The application applies its own migrations (a command the application will provide). **These scripts never run SQL themselves.** The candidate runs against a **copy** of the live database; the live database is migrated only at promotion, after a backup |
| Stop | Closes immediately on `SIGTERM`. There is **no server-side drain**: requests in flight are cut off |

## What the reverse proxy must serve

The header values here are this repository's **proposals** for meeting each requirement; check them against the
first release.

| File or type | Invariant |
|---|---|
| `service-worker.js` | Revalidated on every request (`Cache-Control: no-cache`), never cached as immutable, so an update is picked up |
| `manifest.json` | Revalidated on every request (`Cache-Control: no-cache`) |
| `200.html` | Revalidated on every request (`Cache-Control: no-cache`), including when it is served for an unknown path |
| `.wasm` files | `Content-Type: application/wasm`, also when the pre-compressed `.br` copy is sent |
| Cross-origin isolation | `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Embedder-Policy: require-corp`. Anything the pages load must be compatible with both |

## Staging host name

Staging is reached by name, as `staging.<domain>`, **never by a raw IP address**: the application's passkey
relying-party ID (RP ID) has to be a domain name. The domain is configuration and is not written in this repository.

## What this repository does with a release

```
candidate: download -> verify checksums -> start beside the live slot on the candidate port,
           on a copy of the live data -> check /healthz
test:      dispatch the Playwright smoke workflow against the candidate, then poll its result
           (one run, no callbacks between repositories)
promote:   (only if the tests passed) proxy answers 503 -> stop the live server -> back up ->
           migrate live data -> start the new release -> check /healthz -> switch the proxy, end the 503
rollback:  (on any failure) stop and delete the candidate; keep the live slot. If promotion had
           already migrated the live data, restore the backup (writes since the backup are lost, which is
           why migrations are written expand-then-contract). Keep the 503 until the live slot is healthy
```

**The proxy owns the migration window.** The server does not drain and does not serve a maintenance response, so
the proxy answers `503` from before the live server is stopped until the new (or restored) one passes `/healthz`.

**Weekly job.** A weekly job runs on the server. The host, not the application, runs it under `flock` so that two
runs never overlap.

Status words posted back to the application commit: `staging/verified` (candidate passed) and
`production/deployed`. Counts and status words only, never test or server output.

## Open items

- The server package layout, the migration command and the exact asset names (application side).
- Whether hashed files under `_app/` may be cached as immutable (application side).
- The weekly job's command and schedule, and whether promotion must take the same lock (application side).
- The uptime health check restarts the backend after three failed runs, one a minute, so it could start the server
  during a long migration window. The deploy scripts must pause it, or make it respect the window.
- How the public test runner presents a client certificate to the staging host (mutual TLS) and which
  secrets that needs.
- Whether `workflow_dispatch` polling needs more than one token; expected: one token with Actions write on the
  Playwright repository, one with Contents read on the application repository, one with Commit statuses write
  on the application repository.
- Nothing in this file creates cloud resources. OpenTofu, OIDC and Ansible are deferred (see `AGENTS.md`, "Hard
  stops").
