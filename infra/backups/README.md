# Backups and the second-provider copy

**Status: design only.** No account, bucket or key exists, no script uploads or encrypts anything, and nothing reads
[`buckets.json`](buckets.json). Today `deploy/` keeps backups on the server only. A person creates accounts, buckets and
keys by hand when the owner says so. No Terraform or OpenTofu.

This folder is the source for these runbooks. Status notes kept elsewhere should link here and summarise, not copy them.

## Where things go

| Data | Where | Who writes |
|---|---|---|
| Database and app backups | Cloudflare R2, its own bucket | the server |
| Release mirror | Cloudflare R2, its own bucket | the application side |
| Optional copy of the newest backup, for disaster recovery | Backblaze B2, a separate account | the server |

- The release mirror's `PF_R2_*` settings are **strictly separate**: no backup key uses them, and no key reaches both
  R2 buckets. See [the release pull](../../docs/cross-repo-auth.md).
- R2 and the disaster recovery copy are in separate accounts, both separate from test evidence, each registered with its
  own email address. See [the accounts table](../test-artifacts/README.md#accounts).
- No test or DAST data goes to R2 or to the disaster recovery account.

## Encryption

A backup is encrypted **on the server, before it is first uploaded**, so R2 and B2 hold only ciphertext. The server
holds only the public key. The private key is kept off the server and off both providers: without it no backup can be
restored, so keep a second copy of it somewhere safe. The tool is not chosen; it must run on the target with a shell
and Node built-ins only.

## The optional R2 to B2 copy

- **Only application and database snapshots** are copied between providers. Not the release mirror, test logs or raw
  E2E and DAST bundles.
- The newest snapshot only, daily. Not the history.
- It runs on the server, never on a GitHub runner, and is the same encrypted file that goes to R2.
- A failed copy is reported; it never blocks or removes the R2 backup.

## Keeping a fixed number, without expiring by age

A rule that expires backups by age would empty the bucket if uploads stopped, which is when backups matter most.
Instead, the B2 bucket holds **seven fixed names**, one per weekday.

- Uploading to a name hides the version before it. The only lifecycle rule deletes a version one day after it is
  hidden. Nothing is hidden by age, so the last seven copies stay if uploads stop.
- The writer needs no permission to list or delete.
- **Object Lock** is on, with a default retention of **6 days** on a 7-day rotation. Every version is kept at least
  6 days from its upload, even if a stolen writer key overwrites it; the oldest ones can then go within a day. Set the
  lock when the bucket is created; it cannot be turned off later. The writer gets no capability that can change or
  bypass retention.

**Why 6 days and not 7:** next week's upload to the same name can arrive a little less than seven full days later,
through clock skew or an early or delayed run. The spare day means the old copy is already unlocked. It matters most on
R2, where a bucket lock refuses an overwrite outright; B2 accepts the upload as a new version.

R2 keeps the same count. Its keys are limited to a bucket only and cannot be write-only, so the server's R2 key can
also read and delete backups. Consider an R2 bucket lock, also 6 days; a second upload to the same name within that
time would then be refused.

## Keys

| Key | Holder | May |
|---|---|---|
| R2 backup writer | the server | read and write objects in the R2 backup bucket |
| B2 backup writer | the server | write files in the B2 backup bucket, nothing else |
| B2 backup reader | kept off the server, used to restore | list and read files |

Each key is limited to its one bucket. Check a new B2 key's capability list: the console's "Write Only" choice may grant
more than writing. This account's settings, including its own endpoint and region, start `PF_B2_DR_`. Its region is
also US West or US East. Names for the R2 backup settings are not decided. Rotation, the
`ListBuckets` caveat and moving to another provider are in
[the test evidence runbook](../test-artifacts/README.md); they apply here too.

## Cost guardrails

**B2 disaster recovery account:** strictly cardless. The plan counts on its own free 10 GB, which is not verified.
Expect about eight versions to be stored, so keep one encrypted backup under 1 GB. Set a storage data cap too: the
documentation does not say that a cardless account refuses uploads at the limit, so test it. Before creating the
account, read the [policy and compliance notes](../test-artifacts/README.md#policy--compliance-notes): one open question
there covers this copy.

**Cloudflare R2 has no hard spending cap.** It relies on all three of these:

1. A **$1 budget alert**. It only notifies; it does not pause or limit use.
2. **Lifecycle expiry of only two things**, after 1 day: unfinished multipart uploads and objects under `tmp/`. Never
   backups: the seven backup names keep their fixed count instead. Prune old releases in the mirror by count.
3. A **size guard before every upload**, in the script: refuse a file over 1 GB, or one that would take the backup
   bucket past 7 GB or the release mirror past 2 GB, counting the file it replaces as removed.

These limits are starting values. The B2 writer cannot list, so its guard checks the file size only. A refused upload is
reported loudly, or off-site backups stop without anyone noticing.

## Restore

Extend the restore drill (`deploy/restore-drill.sh`) to fetch the newest copy from each provider, decrypt it on a
machine that holds the private key, check `SHA256SUMS`, and restore it into the drill folder. A backup that has not
been restored is not proven.

## Open items

- The upload and encryption scripts, and how the drill decrypts.
- Whether the server sends the local file to both providers, as above, or reads it back from R2. Sending it twice needs
  no extra read key.
- The R2 backup setting names, and whether to lock the R2 backup bucket.
- A written answer from Backblaze on whether this use of B2 is allowed under its Acceptable Use Policy.
- Test what a cardless B2 account does at 10 GB, and that the R2 budget alert accepts $1 and arrives.
- Confirm that B2 default retention and overwriting by a write-only key behave as described. None of this is tested.
