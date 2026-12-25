# PotatoFlow Ops

Public repository: deployment and uptime scripts, and the workflows that deliver a **built release** of the
PotatoFlow application to its server. **It contains no application source.** The private application repository
builds, tests and publishes a release; this repository downloads it with a read-only token, checks it and
installs it. Public repositories get free GitHub Actions minutes, which is why deployment runs here.

**Phase: MVP, foundation stage.** One OCI Always Free node for UAT. The uptime and deploy scripts exist and pass
on a throwaway arm64 runner, but have not run on the real server; the deploy workflows do not exist yet (they need the application's first release).

| Path | What |
|---|---|
| `uptime/` | Scripts that keep the single Always Free node from being reclaimed, and a health check. See `uptime/README.md` |
| `deploy/` | Blue-green slots: candidate, promotion, rollback, backup and restore drill. See `deploy/README.md` |
| `docs/release-contract.md` | What a release looks like and what the server promises (Draft) |
| `scripts/check-public.sh` | Leak scan, a managed copy from the workspace maintainer. Run it before committing |
| `AGENTS.md` | Rules for people and agents working here: this repo is public |
| `.github/workflows/` | Not written yet |

## Local folder and GitHub name

The GitHub repository is `potatoflow-ops`; the local folder is `ops/`, next to `app/` and `playwright-tests/`
inside the maintainer's `potatoflow/` workspace. Clone it with an explicit folder name:

```bash
git clone https://github.com/<owner>/potatoflow-ops.git ops
```

## What you need to work here

| Tool | Needed for | Windows | macOS | Linux |
|---|---|---|---|---|
| Git 2.24 or newer | everything | `winget install Git.Git` | `brew install git` | `apt install git` |
| POSIX shell | `scripts/check-public.sh`, the scripts in `uptime/` | Git Bash or WSL | built in | built in |
| Node 24 | `uptime/guard.mjs` (Node built-ins only, nothing to `npm install`) | `winget install OpenJS.NodeJS` or nvm-windows | `brew install node` or nvm | nvm or distro package |
| `shellcheck` (optional) | linting the shell scripts | `winget install koalaman.shellcheck` | `brew install shellcheck` | `apt install shellcheck` |

Only the Linux column has been exercised so far. Check each tool with `--version`. The scripts in `uptime/`
install onto a Linux server with systemd; they are not meant to run on Windows or macOS.

## Check before you commit

```bash
sh scripts/check-public.sh      # must print OK
sh -n uptime/health-check.sh uptime/install-uptime.sh deploy/*.sh deploy/tests/*.sh
shellcheck -x deploy/*.sh deploy/tests/*.sh uptime/*.sh
sh deploy/tests/simulate.sh
```
