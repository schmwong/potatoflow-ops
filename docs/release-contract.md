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
| `potatoflow-server-<version>.tar.gz` | The Node server as **built JavaScript** for **`linux/arm64`** (the target node; Node 24), its `migrations/*.sql` (timestamped, forward-only) and everything it needs to run. It carries **no raw TypeScript (`.ts`) or other application source**. The server uses only Node's own modules, so the archive carries **no third-party packages and no compiled add-on**. **Nothing is installed or built on the target**: the target verifies the checksum, unpacks, and starts it. No `npm install`, no install or `postinstall` script, no compiler, no network access to a package registry. A release that needs more says so here first |
| `SHA256SUMS` | One checksum line per asset. Scripts refuse to continue unless every checksum matches |

A release is built once on a build machine of another architecture and promoted unchanged (candidate, then
production). The target never rebuilds it. Scripts refuse a release whose `SHA256SUMS` does not match, before
unpacking anything. Each archive's files are at its top level, with no wrapping folder.

Releases are fetched from the private repository at run time with a read-only token. They are never
committed here and never uploaded as workflow artifacts.

## What the server promises

| Item | Contract |
|---|---|
| Health | `GET /healthz` on the loopback address returns `200` only when the server can read and write its databases, otherwise `503`. The uptime scripts depend on it. The proxy never answers a `503` from `/healthz` on the server's behalf; the proxy's maintenance answer is for `/api/` only |
| Data folder | The server is told its data folder through an environment variable, and keeps **every** database file under it. Backup, restore and candidate isolation depend on this |
| Binding | Loopback only. The port comes from the `PORT` environment variable. The live and candidate ports are repository variables, not written in files |
| Static files | The web build is served by the reverse proxy. Unknown paths that are not `/api/` get `200.html` (see the proxy section) |
| Migrations | The application applies its own migrations when it starts. **These scripts never run SQL themselves.** The candidate has its own **synthetic** database, never the live one or a copy of it; the live database is migrated only at promotion, after a backup |
| Stop | On `SIGTERM` the server stops accepting connections, **closes the open ones**, closes its database and exits with status 0. A request cut off this way is safe: the device sends it again with the same request number; a request that writes gets its saved answer, a read is answered again. The deploy script therefore stops the server only when no promotion step is writing, gives it a few seconds, and sends `SIGKILL` only if it has not exited |
| Weekly job | Started by the operating system's scheduler as a **separate process** on the same database file, never from a workflow. It is harmless to run twice at once but is **not exclusive**. The host therefore runs it under a single-instance lock (`flock` on a lock file; Linux `util-linux`, present on both supported systems), and **the promotion script takes the same lock** from before it stops the live server until the new one is healthy, so the job cannot start in the middle of a migration. A job that finds the lock taken exits quietly and tries again at its next scheduled time. Its day and time are read as `Asia/Singapore` (UTC+8) |
| Migration window | The server migrates **before it listens**, after copying the database and checking the copy. During that time the port refuses connections. While promotion runs, the proxy answers `/api/` with `503`, `Retry-After: 5`, `Cache-Control: no-store` and the fixed body `{ "error": { "code": "UNAVAILABLE", "message": "The service is busy. Please try again shortly." } }`, and keeps serving the static files (so a device that is open keeps working offline). Devices retry on their own back-off; `Retry-After` is a hint nothing reads yet, and a device that ignores it behaves correctly |

## What the reverse proxy must do for the browser app

The web build is static files served by the reverse proxy. The app is a progressive web app: a wrong header does
not break a page, it makes a release take a day to reach a device. The proxy serves everything over HTTPS only (a
service worker and sign-in keys need it).

| Path | Header | Why |
|---|---|---|
| `service-worker.js` (at the site root) | `Cache-Control: no-cache` | The browser must ask for it on every visit, or a release is not noticed for up to a day. Never a long cache time. Scope stays the site root; do not widen it |
| `manifest.json` | `Cache-Control: no-cache` | Same reason |
| `200.html` and `index.html` | `Cache-Control: no-cache` | They name the hashed files of this release |
| Files under `_app/immutable/` (hashed names) | `Cache-Control: public, max-age=31536000, immutable` | A file's name changes with its contents, so it can be kept for ever. *To be checked against the first real release.* |
| Any file ending in `.wasm` | `Content-Type: application/wasm` | The browser compiles it while it downloads only when the type is exactly this |
| A pre-compressed `.br` file | Serve it with `Content-Encoding: br` and the **type of the original file** (for a `.wasm.br`, `application/wasm`), plus `Vary: Accept-Encoding` | A wrong type on the compressed file looks like a broken app |
| Unknown paths that are not `/api/` | Serve `200.html` with status `200` | Single-page fallback |
| `/api/` | Pass to the server unchanged. **Do not cache. Do not rewrite its headers.** The server already sends `Cache-Control: no-store` and its own security headers | A cached or edited API answer corrupts sync |

**Cross-origin isolation headers are not required and should not be added.** The application needs neither
`Cross-Origin-Opener-Policy` nor `Cross-Origin-Embedder-Policy`. If the proxy adds them anyway, the application keeps
working while everything it loads comes from its own origin, which is true today. A release that loads anything from
another origin will say so here first.

**No Content-Security-Policy is part of this contract yet.** The application's core module needs
`'wasm-unsafe-eval'` in `script-src`; a policy without it stops the app. A security-headers decision is scheduled;
add no policy before this file describes it.

## Host names

- Each environment has **one stable DNS name that serves HTTPS**; **staging is `staging.<domain>`**, never a raw IP
  address. The production name is chosen separately.
- The browser ties a device's local data, the service worker and sign-in keys to the **origin** (the name). Moving an
  environment to another name makes every signed-in device lose its local data and sign in again. A name is therefore
  chosen before the first tenant signs in and is not changed afterwards.
- Sign-in with passkeys needs a domain name as its identifier; browsers refuse an IP address. The application is built
  once and holds no environment-specific value, so the page's own host name is the only per-environment identity.
- Names are repository variables. They are never written in files, logs, journals or workflow output.
- The candidate slot is reached on its own port behind the same proxy; the smoke tests of the candidate are a
  different origin from the live one and must not be expected to share a device's data or sign-in.

## What this repository does with a release

```
candidate: download -> verify checksums -> start beside the live slot on the candidate port,
           on synthetic data only -> check /healthz
test:      dispatch the Playwright smoke workflow against the candidate, then poll its result
           (one run, no callbacks between repositories)
promote:   (only if the tests passed) take the weekly-job lock -> proxy answers /api/ with 503
           (static files stay up) -> stop the live server -> back up -> start the new release on the
           live port (it migrates, then listens) -> check /healthz -> switch the static files ->
           end the 503 -> release the lock
rollback:  (on any failure) stop and delete the candidate; keep the live slot. If promotion had
           already migrated the live data, restore the backup (writes since the backup are lost, which is
           why migrations are written expand-then-contract). Keep the 503 until the live slot is healthy
```

**Candidate data is synthetic only.** The candidate never reads the live database or a copy of it. The smoke tests
use a dedicated synthetic smoke-test tenant and account and sign in the normal way. They need no development-only
test endpoints.

Status words posted back to the application commit: `staging/verified` (candidate passed) and
`production/deployed`. Counts and status words only, never test or server output.

## Open items

- **Unproven: install, promotion and restore drill on the real server with the real application.** They passed on a
  throwaway Ubuntu arm64 runner with a stand-in server (2026-12-25). `deploy/restore-drill.sh` has still to pass on
  the server before the first real tenant: migrations get no trial run on live data, so restore is the safety net.
- **Open: test runner sign-in.** How a public test runner completes the application's normal sign-in with a stored
  secret.
- **Smoke-test account.** The operations side is described in `deploy/README.md` (a saved synthetic seed; the
  sign-in secret held by the repository that runs the tests). Open on the application side: how the tenant and
  account are created.
- **Install step:** this file requires a server asset that is complete as shipped. The application side still has to
  show that its packaging does this, and align its own documents.
- **Runtime configuration:** the application has to name the server's start file, the data folder variable, its
  other settings and secrets, and any first-time setup.
- **Tenant databases:** the backup copies the whole data folder. Open: what happens if one database fails to
  migrate. The weekly job row speaks of a single file.
- The server package layout and the exact asset names (application side).
- The weekly job's start file, day and time (application side).
- **What is already built:** in particular whether the server copies and checks the database before migrating, as
  stated above, or this is only planned.
- **Reverse proxy:** not written. It must serve the slots and honour the maintenance window as `deploy/README.md`
  says.
- **Deploy workflows:** not written. Until then the scripts are run by hand on the server.
- **Off-machine backups:** backups stay on the server, so they do not survive losing it.
- **A graceful drain** (stop accepting, let requests finish up to a limit, then close) is an application change, not
  built. Until it is, the cut-off behaviour above is the contract.
- **An application-side lease** for the weekly job (a row the job must hold) would replace the host lock. Not built,
  not promised.
- **A cross-origin server address** (the app can hold an ordered list of server addresses) would need CORS and
  cross-origin policy rules on the proxy and would change the isolation advice above. Not built.
- **A security-headers decision** (a Content-Security-Policy and frame rules for the web files) is scheduled in the
  application repository.
- How the public test runner presents a client certificate to the staging host (mutual TLS) and which
  secrets that needs.
- Whether `workflow_dispatch` polling needs more than one token; expected: one token with Actions write on the
  Playwright repository, one with Contents read on the application repository, one with Commit statuses write
  on the application repository.
- Nothing in this file creates cloud resources or changes a live server by itself; promotion stays behind the
  existing hard stops. OpenTofu, OIDC and Ansible are deferred (see `AGENTS.md`, "Hard stops").
