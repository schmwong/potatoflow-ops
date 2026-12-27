# Test and DAST evidence storage

**Status: design only.** No account, bucket or key exists, and nothing reads [`buckets.json`](buckets.json). A person
creates accounts, buckets and keys by hand when the owner says so. No Terraform or OpenTofu.

## Where things go

| Data | Where |
|---|---|
| E2E test bundles | Backblaze B2, the `e2e` bucket |
| DAST bundles | Backblaze B2, the `dast` bucket |
| Database and app backups, release mirror | Cloudflare R2, see [`../backups/README.md`](../backups/README.md) |

**No cross-backups.** Raw E2E and DAST bundles, and test logs, are copied nowhere else: not to R2 and not to the
disaster recovery account. What lasts is the summaries committed to the test-log repository. If a raw trace has expired
or B2 is down, run the suite again. That gives new evidence, not the lost trace.

This repository's own workflows upload nothing: `AGENTS.md` keeps traces, logs, reports and bundles on the runner.
The writers are jobs in the repositories that run the tests.

## Accounts

Each storage domain has its **own account, registered with its own email address**. The addresses are never written here.

| Account | Holds | Payment method |
|---|---|---|
| Backblaze B2, test evidence | the `e2e` and `dast` buckets | none: strictly cardless |
| Cloudflare R2 | application and database backups, release mirror | a subscription checkout; expect to add a card |
| Backblaze B2, disaster recovery | the optional copy of the newest backup | none: strictly cardless |

## Buckets

- One private bucket per writer. Neither writer can reach the other's bucket.
- Region: **US West or US East**, chosen when the B2 account is created. It cannot be changed later. Slower trace
  downloads are accepted.
- Names: 6 to 63 lowercase letters, digits and hyphens, unique across all of B2. The real names are settings, never
  written here.
- Layout: `raw/` for traces and other raw output, `audit/` for reports kept longer.

| Bucket | `raw/` hidden after | Deleted after hiding |
|---|---|---|
| `e2e` | 7 days | 1 day |
| `dast` | 14 days | 1 day |

B2 keeps every version of a file until a rule or a person removes it, so expiry needs both steps. Rules run once a
day, so removal is about a day or two later than the number suggests.

**Add no bucket-wide rule.** Where rules overlap, the smallest value wins, which would cut the audit period short.
`audit/` has no rule yet: it is kept until the owner chooses a period, and it counts against the storage allowance.

Raw traces can hold session tokens, request headers and sign-in secrets. Test with synthetic data only, keep `raw/`
short, and put only cleaned reports in `audit/`.

## Keys

| Key | Holder | May | Limited to |
|---|---|---|---|
| `e2e` writer | the E2E job | write files | the `e2e` bucket |
| `e2e` reader | whoever reads results | list and read files | the `e2e` bucket |
| `dast` writer | the DAST job | write files | the `dast` bucket |
| `dast` reader | whoever reads results | list and read files | the `dast` bucket |

- **Check each new key's capability list.** The console's "Write Only" choice may grant more than writing. A writer
  must not have `deleteFiles`, `bypassGovernance` or `writeFileRetentions`. If the console cannot do that, create the
  key with the B2 command line or API and name the capabilities.
- A writer can still hide a file or upload a new version over it. It cannot permanently delete a version itself.
- Never use the account's master key.
- Settings for this account: `PF_B2_ENDPOINT` and `PF_B2_REGION`, then `PF_B2_E2E_BUCKET`, `PF_B2_E2E_KEY_ID` and
  `PF_B2_E2E_APPLICATION_KEY`, and the same three starting `PF_B2_DAST_`. Readers use their own key pair.

## B2 caveats

- **`ListBuckets`:** a key limited to one bucket needs `listAllBucketNames` for the S3 call, and that shows every
  bucket name in the account. Do not grant it. Give tools the bucket name and keep them from listing buckets.
- The S3 endpoint has the form `s3.<region>.backblazeb2.com`. Confirm it in the console.
- Not supported: object ACLs, IAM roles, object tagging, website settings, browser POST uploads.
- Temporary credentials and lifecycle setup over S3 are not documented. Set rules in the console or with B2's own API.
- Not tested: whether the intended upload tool works with a key that can only write.

## Cost guardrail

- The account stays **strictly cardless**, so there is no card to charge. The intent is that use stays within the free
  10 GB. It holds test evidence only, so test traffic cannot crowd out backups.
- Backblaze's documentation does not say what a cardless account does at the limit. **Test that uploads are refused**
  before relying on it, and set a storage data cap with alerts.
- A refused upload must fail the job visibly. `audit/` files never expire yet, so they will fill the allowance in time.

## Setting up (not yet)

1. Create the account with its own email address and no payment method, in the chosen region.
2. Create the two buckets, private.
3. Add the lifecycle rules above.
4. Create the four keys and check their capabilities.
5. Store the writer keys as Actions secrets in the repository whose job writes, the names and endpoint as variables.
6. Upload a test file with each writer, read it with the reader, and confirm the writer cannot delete it.

## Rotating a key

Give keys an expiry of 90 days (B2 allows under 1000).

1. Create a new key with the same bucket limit and capabilities.
2. Update the secret where it is used.
3. Run one upload or read with the new key.
4. Delete the old key.
5. Note the date, never the value.

An expired key makes uploads fail, so a failed upload must be visible to someone.

## Moving to another S3-compatible provider

1. Scripts take endpoint, region, bucket and keys from settings. No provider name is built in.
2. Check that the new provider matches: private buckets, keys limited to one bucket, write without delete, expiry by
   prefix, versioning, and object lock for the backup copy.
3. Check the region, the free allowance and the cost of reading data out.
4. Create buckets and keys, then add the rules.
5. Copy the objects and verify their checksums.
6. Switch the writers, then the readers.
7. For backups, run a restore drill from the new provider.
8. Revoke the old keys, and delete the old data once its retention has passed.
