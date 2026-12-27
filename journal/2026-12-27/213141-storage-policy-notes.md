# Journal — Policy and compliance notes for storage

**Date**: 2026-12-27
**Task**: Record what Backblaze's published policies mean for the planned storage
**Branch**: docs/storage-policy-notes
**Reporter**: operations session
**Target environment**: n/a (documentation)

## Summary

The owner supplied copies of four Backblaze documents (terms, acceptable use, service level, payments). All four were
read in full and summarised in a new "Policy & Compliance Notes" section. The copies are not in this repository. No
account, bucket or key was created.

## Changes

| File / area | Change | Why |
|-------------|--------|-----|
| `infra/test-artifacts/README.md` | New notes section; setup waits on the open question and turns on MFA | One place for both B2 accounts |
| `infra/backups/README.md` | Link to the notes, one open item, free allowance marked unverified, source-of-truth line | The optional second copy uses B2 |

## Findings

- No one-free-account limit appears in the terms or the acceptable use policy. The policy's ban on circumventing
  storage limits or pricing could still be read to cover a second account opened for its free allowance.
- **Open:** the acceptable use policy names "storage of data not associated with active user devices" as outside the
  intended design. Read literally it could cover CI test bundles and database snapshots.
- The 10 GB cardless cap is not addressed by any of the four documents. It stays unverified.
- Multi-factor authentication is required. Service credits cannot be moved between accounts, and are worth nothing on
  an account that pays nothing.

## Verification

| Command | Log file | Result |
|---------|----------|--------|
| `sh scripts/check-public.sh`, link and attribution checks | `logs/2026-12-27-storage-policy-notes-run1.log` | no findings |

Nothing was checked against live pages or a console.

## Constraints touched

Public repository: paraphrase only, apart from one short quotation; no names, endpoints or account identifiers. No hard
stop.

## Next Steps

1. Ask Backblaze in writing whether this use of B2 is allowed, before creating either account.
2. Check the free allowance and cardless behaviour in the live documentation and console.
3. Review the branch `docs/storage-policy-notes`.

## Update: owner review

The owner asked for the open question to stay as written, and will confirm with Backblaze Support if needed before
creating the second account.

## Update: two corrections

Corrected the note's description of the policy rules around the quoted restriction (only some concern Computer Backup)
and marked the free allowance in `infra/backups/buckets.json` as unverified. Checks are in
`logs/2026-12-27-storage-policy-notes-run2.log`.
