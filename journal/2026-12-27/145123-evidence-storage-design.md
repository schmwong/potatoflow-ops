# Journal — Evidence and backup storage design

**Date**: 2026-12-27
**Task**: Write down where test evidence and off-site backups are to be stored
**Branch**: docs/evidence-storage
**Reporter**: operations session
**Target environment**: n/a (documentation and plain configuration)

## Summary

The owner approved a storage split and the list of files. The design is now under `infra/`. Nothing is implemented, and
no account, bucket or key was created.

## Changes

| File / area | Change | Why |
|-------------|--------|-----|
| `infra/test-artifacts/` | Runbook and bucket settings for E2E and DAST evidence | One private bucket per writer on Backblaze B2 |
| `infra/backups/` | Runbook and bucket settings for backups, the release mirror and the second copy | Kept apart from test data |
| `AGENTS.md` | Scope line for storage design | The session's scope now includes it |
| `docs/cross-repo-auth.md` | The "no credential reaches the server" rule limited to release pulls | Backups need write keys on the server |

## Decisions

- Test and DAST evidence on Backblaze B2; backups and the release mirror on Cloudflare R2; the newest backup also
  copied to B2. No test data goes to R2.
- B2 region: US West or US East. No Asian region is offered, and slower downloads are accepted.
- Backups are encrypted on the server before the first upload.
- Backups are not expired by age: seven fixed names on B2, with a 6-day object lock.
- No Terraform or OpenTofu. No ADR here: the evidence storage ADR is still being finalised by the owner.

## Verification

| Command | Log file | Result |
|---------|----------|--------|
| `sh scripts/check-public.sh` | `logs/2026-12-27-evidence-storage-run1.log` | no findings |
| JSON parse of both `buckets.json` | same | both parse |

Provider behaviour was read from documentation on 2026-12-27 and is not tested.

## Constraints touched

Public repository: no bucket names, endpoints, account identifiers or keys. No hard stop: nothing live and no cloud
resource.

## Outstanding Items

- Upload and encryption scripts, and a restore drill that fetches and decrypts.
- A period for `audit/` files.
- Whether to lock the R2 backup bucket, and the names of its settings.
- The release contract still says backups stay on the server; it changes when uploads exist.
- The root `README.md` does not list `infra/`.

## Next Steps

1. Review the branch `docs/evidence-storage`.
2. When the owner says so, create the accounts, buckets and keys by hand and check each key's capabilities.

## Update: separate accounts and cost guardrails

The owner finalised the separation before the pull request was opened. This adds to the decisions above.

- Three accounts, each with its own email address: B2 for test evidence, Cloudflare R2, and B2 for disaster recovery.
  Each B2 account is cardless and has its own free allowance, replacing the earlier shared 10 GB budget.
- Only application and database snapshots are copied between providers, and that copy is optional. Test evidence relies
  on summaries in the test-log repository and on running suites again.
- R2 has no hard spending cap: a $1 budget alert, short expiry of disposable objects and a size guard before upload.
- The object lock is 6 days on the 7-day rotation, to leave room for clock skew.

Not confirmed from documentation: that a cardless B2 account refuses uploads at 10 GB. Checks for this update are in
`logs/2026-12-27-evidence-storage-run2.log`.
