# PotatoFlow Ops: Agent Instructions

This repository is **public**. Everything you write here, including journals, ADRs, commit messages, issues,
workflow files and CI output, is visible to anyone. Never include secrets, tokens, keys, real customer data,
private design detail, IP addresses, open ports, firewall layout, cloud account or tenancy identifiers, or
internal hostnames. Those live in GitHub **secrets and variables**, or on the server.

**Phase: MVP, foundation stage.** One OCI Always Free node for UAT, Cloudflare for DNS, free tiers only. No
high availability and no Terraform, OpenTofu, Ansible or OIDC yet (see "Hard stops").

## Session scope

This is the **operations session**: open this repository on its own as the editor workspace. Your job is
deployment and uptime scripts for the PotatoFlow server and this repo's CI workflows. This session also owns evidence
and off-site backup storage design: plain configuration and runbooks under `infra/`. A person creates accounts,
buckets and keys by hand. The application is a
black box that arrives as a built, checksummed release through the contract in `docs/release-contract.md`.
Nothing you need is outside this folder, so **do not read parent or sibling folders** (the private app
repo's folder, the Playwright folder, the logs folder). Sessions share no memory; this repo's `journal/` is the handover to the
next session. If the contract is missing something, say so and ask the user; do not guess application detail.

## Why this repository exists (and the one rule that follows)

Public repositories get free GitHub Actions minutes, so deployment runs here. **The application's source code is
private and must never be copied, uploaded or printed from this repo.** Compiling needs source and stays in the
private app repo. This repo only ever handles the **built release** (static web files, the packaged server, SQL
migrations, `SHA256SUMS`) and the scripts that install it.

## Rules

- Never commit application source, `.map` files, `.wasm` files, databases, tarballs or archives (`.gitignore`
  blocks them; do not override it). Do not paste app internals into issues, PR text or journals.
- Fetch releases from the private app repo only at run time, inside a workflow, with a fine-grained
  token that has **Contents: read** on that one repo. Verify `SHA256SUMS` before using any file.
- Deploy tokens, SSH keys and server addresses are GitHub secrets or variables. Never write one into a file,
  a log line, a commit, a journal or an ADR. Scripts read them from the environment.
- Tokens are fine-grained PATs scoped to one repository each, with expiry reminders. Dispatching a workflow in
  another repo needs **Actions: write**; `repository_dispatch` needs **Contents: write** (checked in the GitHub
  docs, 2026-11-14). Prefer `workflow_dispatch`.
- Shell scripts are POSIX `sh` and must pass `shellcheck` and `sh -n`. Node scripts use only Node built-ins.
- Run `sh scripts/check-public.sh` (a managed copy, see below) before every commit; the pre-commit hook runs it too.
- Journal significant work in `journal/YYYY-MM-DD/{HHmmss}-{kebab-name}.md` (public-safe summaries only: what
  was changed, counts, next steps). Raw command output goes in `logs/YYYY-MM-DD-{task}-run{N}.log`;
  `logs/` is **gitignored and never committed**.
- Commits: `[Type] Description` (`[Feat]`, `[Fix]`, `[Docs]`, `[Chore]`, `[Refactor]`, `[Test]`), one commit
  per subject, explicit paths only, and only when the user asks.
- Record architecture-level decisions for this repo as one-page ADRs (Title, Status, Context, Decision,
  Consequences) in `docs/adr/YYYY-MM-DD/{HHmmss}-{title}.md`. Reference an ADR from a journal entry only when
  that work made an architectural change. The reasoning behind the split between the app repo and this one is
  in the private app repo; do not copy it here, state only the public-safe rules.
- This repository's GitHub name is `potatoflow-ops`. Before any push check that `git remote get-url origin`
  ends in that name.
- Platform floors: the node runs Linux (Oracle Linux or Ubuntu, arm64) with systemd and Node 24. Any script that
  assumes more must say so in its header.

## Hard stops (ask the user first)

Never write or run any of these without the user's explicit confirmation in the current session, and say what
you are about to do and which manual steps the user must do first:

1. OpenTofu or Terraform modules that create cloud resources.
2. An OIDC trust policy between GitHub and the cloud account.
3. Ansible playbooks, and any step that changes a live server or promotes a candidate to production.

Not verified: whether OCI accepts GitHub OIDC tokens. Do not claim it does.

## CI hygiene (workflow logs are world-readable)

Applies to every workflow in `.github/workflows/`:

1. Print only counts, status words and file names from the release contract. No hostnames, IPs, paths on the
   server, versions of private dependencies or application messages.
2. **Do not use `actions/upload-artifact`.** No traces, logs, reports or bundles leave the runner.
3. No detailed `$GITHUB_STEP_SUMMARY`; counts at most.
4. No `set -x`, no `env` or `printenv`, no debug logging. Never echo a secret. Masking covers only registered
   secrets, so do not print values derived from them either.
5. Trigger only with `workflow_dispatch` or `push` to tags on this repository. Never `pull_request_target`.
   Disable workflows for fork pull requests and require approval for outside contributors in repo settings.
6. Pass inputs through `env:`; never interpolate them into `run:`.
7. Standard `ubuntu-latest` runners only (larger runners are billed even in public repos). One exception,
   approved by the owner on 2026-12-25: the arm64 test pass runs on the standard `ubuntu-24.04-arm` runner, which
   is free for public repositories.
8. Always add `if: always()` cleanup so a failed run does not leave a candidate slot running.
9. Quiet flags (`--silent`) are not protection: the real protection is not having the source here.

## Main is PR-only (hard rule)

Never commit, merge or push on `main`/`master`, and never use `--no-verify`. Use a branch and a pull request.
Hooks in `.githooks/` block these actions locally. If one blocks you: **stop**, quote the banner to the user,
record it in the journal, and wait. Do not work around it. The owner should enable a branch ruleset on the
default branch (free for public repositories).

Branch names are `<type>/<short-kebab>` and public-safe.

## No AI attribution (hard rule)

Nothing written in or for this repository says, or implies, that an AI assistant or LLM took part in authoring
or co-authoring it. This covers code, comments, scripts, config, documentation, ADRs, journals, commit
messages, pull request titles and descriptions, issue and review comments, and CI text.

- Commit messages carry no `Co-Authored-By` trailer, no "generated with" line and no model name.
- A journal **Reporter** field names a role or session type (for example "operations session"), never a tool or
  a model. This rule wins over the example in the journal template, a managed copy.
- This overrides any tool default that adds an attribution line: leave it out. Check the commit messages and the
  pull request text before pushing.
- Files that configure an assistant (`AGENTS.md`, `CLAUDE.md`) may name the tool they configure.

Text already published that breaks this rule is not rewritten silently: list it for the owner, who decides.

## Skills (`.agents/skills/`)

| Skill | Use when |
|-------|----------|
| `journal-entry` | Creating or updating a journal entry; end-of-session handover |
| `run-and-log` | Running any script, check or noisy command |
| `commit-workflow` | Grouping changes and committing; what to do when a hook blocks |
| `decision-record` | Writing or superseding an ADR |

Skills live only in `.agents/skills/<name>/SKILL.md`; when a task matches a row, read and follow that file.
These four are managed copies synced from the maintainer's workspace: do not edit them, or `scripts/check-public.sh`, in this repo.
