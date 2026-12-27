# Cross-repo access: pulling a release

**Status: Draft. Not implemented.** The application publishes no release yet, and no workflow here fetches one.
What a release contains is in [the release contract](release-contract.md).

This repository is public, so this file covers only what it needs to fetch a release. It holds no setting values.

## Where a release comes from

| Order | Source | Access from this repository |
|---|---|---|
| Primary | The GitHub Release on the application repository: both archives and `SHA256SUMS` | A short-lived GitHub App installation token, **Contents: read** on that one repository |
| Backup | A copy of the same three files in Cloudflare R2 | Read-only R2 credentials, held in settings whose names start with `PF_R2_` |

PotatoFlow stays at its four repositories. There is **no separate releases repository**.

That has a cost: GitHub cannot narrow Contents: read to release files, so the same token can read the application
repository's contents. The App's private key is therefore handled as **source access**.

## Handling the credentials

- The App is used only by this repository. Its private key and the R2 credentials are Actions secrets, never written
  to a file, a log or a journal.
- A job mints its own token, limited to the one repository and to Contents: read. The token is revoked when the job
  ends and is never passed to another job.
- Third-party actions that see a credential are pinned by full-length commit hash.
- Workflows run only on `workflow_dispatch` or a tag push, as `../AGENTS.md` requires. The application repository is
  never checked out.
- **For a release pull, no token or release mirror credential reaches the server.** The job copies the three verified
  files there. Backups are different: the server needs write keys of its own, never `PF_R2_*`. See
  [the backup design](../infra/backups/README.md).
- The private key does not expire by itself. Replace it on a schedule, and at once if it may have been exposed.

`../AGENTS.md` still describes fine-grained personal access tokens. It changes when this is implemented.

## Fetch and verify: fail closed

1. Ask for one named version from the primary source.
2. Use the backup **only for a confirmed upstream outage**: GitHub answers with an HTTP 5xx status, or the request
   to it times out. Nothing else counts. A local DNS error, a TLS or certificate failure, a refused sign-in (401 or
   403), a missing release (404) or a failed check stops the run.
3. Take all three files from the same source. Never mix them.
4. Before anything is used, check that:
   - `SHA256SUMS` is there, with exactly one server archive and one web archive of the same version;
   - that version is the one asked for;
   - each archive is listed exactly once and matches;
   - no archive contains what `deploy/release.sh` refuses (paths that leave the folder, links, source, source maps,
     compiled add-ons or third-party packages).

If any check fails, nothing is unpacked, no slot changes and the live release keeps serving.

`deploy/release.sh` already does these checks on the server, except comparing with the version asked for. That is
part of the fetch step, which is not written.

## Before a slot switch

The reverse proxy (Caddy) is to serve the blue and green slots through links named for their role.

1. `deploy/candidate.sh` verifies the files, unpacks them into the idle slot and requires `/healthz` to pass.
2. `deploy/promote.sh` accepts only a version that passed as a candidate.
3. The live link moves only after the new release is healthy on the live port.

See `../deploy/README.md`.

## Open items

- The fetch workflow and the Caddy configuration are not written.
- Who writes the R2 copy, when, and how the files are laid out there.
- The full names of the `PF_R2_` settings.
- A checksum shows that files arrived whole, not who published them. A signature or attestation is not part of this
  contract yet.
- Posting status words and starting the smoke tests need their own access, not covered here.

## See also

The application repository's cross-repo auth guide.
