# Backups and the second-provider copy

**Status: design only.** No account, bucket or key exists, no script uploads or encrypts anything, and nothing reads
[`buckets.json`](buckets.json). Today `deploy/` keeps backups on the server only. A person creates accounts, buckets and
keys by hand when the owner says so. No Terraform or OpenTofu.

## Where things go

| Data | Where | Who writes |
|---|---|---|
| Database and app backups | Cloudflare R2, its own bucket | the server |
| Release mirror | Cloudflare R2, its own bucket | the application side |
| Copy of the newest backup, for disaster recovery | Backblaze B2, the backup bucket | the server |

- The release mirror's `PF_R2_*` settings are **strictly separate**: no backup key uses them, and no key reaches both
  R2 buckets. See [the release pull](../../docs/cross-repo-auth.md).
- No test or DAST data goes to R2. Test evidence is in [`../test-artifacts/README.md`](../test-artifacts/README.md).

## Encryption

A backup is encrypted **on the server, before it is first uploaded**, so R2 and B2 hold only ciphertext. The server
holds only the public key. The private key is kept off the server and off both providers: without it no backup can be
restored, so keep a second copy of it somewhere safe. The tool is not chosen; it must run on the target with a shell
and Node built-ins only.

## The R2 to B2 copy

- Selective: **the newest backup only**, daily. Not the history, not the release mirror, not test data.
- It runs on the server, never on a GitHub runner, and is the same encrypted file that goes to R2.
- A failed copy is reported; it never blocks or removes the R2 backup.

## Keeping a fixed number, without expiring by age

A rule that expires backups by age would empty the bucket if uploads stopped, which is when backups matter most.
Instead, the B2 bucket holds **seven fixed names**, one per weekday.

- Uploading to a name hides the version before it. The only lifecycle rule deletes a version one day after it is
  hidden. Nothing is hidden by age, so the last seven copies stay if uploads stop.
- The writer needs no permission to list or delete.
- **Object Lock** is on, with a default retention of 7 days. Every version is kept at least 7 days from its upload,
  even if a stolen writer key overwrites it; the oldest ones can then go within a day. Set the lock when the bucket is
  created; it cannot be turned off later. The writer gets no capability that can change or bypass retention.

R2 keeps the same count. Its keys are limited to a bucket only and cannot be write-only, so the server's R2 key can
also read and delete backups; consider an R2 bucket lock.

## Keys

| Key | Holder | May |
|---|---|---|
| R2 backup writer | the server | read and write objects in the R2 backup bucket |
| B2 backup writer | the server | write files in the B2 backup bucket, nothing else |
| B2 backup reader | kept off the server, used to restore | list and read files |

Each key is limited to its one bucket. Check a new B2 key's capability list: the console's "Write Only" choice may grant
more than writing. B2 settings start `PF_B2_DR_`. Names for the R2 backup settings are not decided. Rotation, the
`ListBuckets` caveat and moving to another provider are in
[the test evidence runbook](../test-artifacts/README.md); they apply here too.

## Storage allowance

Keep the B2 copy within about 5 GB of the 10 GB free allowance, which test evidence shares. Because of the lock and
the one-day delay, expect about eight versions to be stored, so **one encrypted backup should stay under about
600 MB**. Set a storage cap and alerts. R2 has its own allowance.

## Restore

Extend the restore drill (`deploy/restore-drill.sh`) to fetch the newest copy from each provider, decrypt it on a
machine that holds the private key, check `SHA256SUMS`, and restore it into the drill folder. A backup that has not
been restored is not proven.

## Open items

- The upload and encryption scripts, and how the drill decrypts.
- Whether the server sends the local file to both providers, as above, or reads it back from R2. Sending it twice needs
  no extra read key.
- The R2 backup setting names, and whether to lock the R2 backup bucket.
- Confirm that B2 default retention and overwriting by a write-only key behave as described. None of this is tested.
