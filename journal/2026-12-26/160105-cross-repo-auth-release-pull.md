# Journal — Cross-repo access for the release pull

**Date**: 2026-12-26
**Task**: Write down how this repository pulls a release from the application repository
**Branch**: docs/cross-repo-auth
**Reporter**: operations session
**Target environment**: n/a (documentation)

## Summary

The owner asked for a public-safe draft of the release-pull contract. It is in `docs/cross-repo-auth.md`. Nothing
described there is implemented.

## Changes

| File / area | Change | Why |
|-------------|--------|-----|
| `docs/cross-repo-auth.md` | New: primary and backup sources, credential handling, fail-closed checks, slot switch order | One place for this repository's side |

## Decisions

- Releases stay on the application repository, with a copy in Cloudflare R2 as backup. No separate releases
  repository. The token that reads releases can therefore read repository contents, and its key is handled as such.
- The backup is used only for a confirmed upstream outage (HTTP 5xx or a timeout). A local DNS error, a TLS or
  certificate failure, 401, 403, 404 or a failed check stops the run. The owner narrowed this from "unreachable or
  server error".
- No ADR was written or changed, as the owner asked for ADRs to be left alone.

## Verification

| Command | Log file | Result |
|---------|----------|--------|
| `sh scripts/check-public.sh` | `logs/2026-12-26-cross-repo-auth-run1.log` | no findings |

## Constraints touched

Public repository: the private repository is referred to by role only, and no setting values are written. No hard
stop: nothing live, no cloud resource, no workflow or secret changed.

## Outstanding Items

- `AGENTS.md` still describes fine-grained personal access tokens.
- The release contract does not mention the R2 backup, and nothing links to the new file yet.
- There is no status file in this repository, so none was updated.

## Next Steps

1. Review the pull request from `docs/cross-repo-auth`.
2. Settle who writes the R2 copy and the full names of the `PF_R2_` settings.
3. Write the fetch workflow and the Caddy configuration.
