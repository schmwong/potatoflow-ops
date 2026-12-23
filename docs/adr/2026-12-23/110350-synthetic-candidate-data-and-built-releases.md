# Use synthetic data on the candidate and ship only built code in releases

**Status**: Proposed

## Context

A release candidate is started on the server and smoke-tested from a public repository, where workflow logs are
world-readable. The draft release contract had the candidate run on a copy of the live data. It also did not say
whether the server asset holds built code or source.

Alternatives not chosen:

- A copy of live data on the candidate: puts real tenant data in the path of a public test run.
- Development-only test endpoints for seeding or sign-in: the candidate would have to run differently from
  production.
- TypeScript source in the server asset, run directly by Node: brings application source onto public runners.

## Decision

- The candidate runs on synthetic data only, never the live database or a copy of it.
- Smoke tests use a dedicated synthetic tenant and account and sign in the normal way.
- The server asset holds built JavaScript for `linux/arm64`, with no raw TypeScript. Nothing is installed or built
  on the target.

The wording that the deploy scripts are written against is in `docs/release-contract.md`.

## Consequences

- No real tenant data or application source is needed by the candidate test path.
- A migration no longer gets a trial run on live data: it first meets that data at promotion, so the backup and
  restore steps are the safety net and need to be exercised.
- The smoke-test account has to be created on the candidate, and its sign-in held as a secret. How is open.
- The application side has to produce a built, complete server asset.
