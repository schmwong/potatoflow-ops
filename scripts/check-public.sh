#!/bin/sh
# Managed copy. Master: potatoflow/shared/scripts/ (edit there, then run ./sync-shared.sh).
#
# Leak scan for a PUBLIC repository. Run from the repo root:
#
#   sh scripts/check-public.sh            every file (the same as --all)
#   sh scripts/check-public.sh --all      every tracked file, plus untracked files git does not ignore
#   sh scripts/check-public.sh --staged   only the files staged for the commit (what the pre-commit hook runs)
#
# Exit 0 = nothing found, 1 = findings (printed as FILE:LINE: reason, never the matched text, so the
# scan does not copy a secret into a log), 2 = bad usage. --staged scans the staged content (the index), and
# it scans EVERY file instead when this script or a hook is staged, so a changed rule is always tried on the
# whole repository. Run --all in CI and before a release: it also catches a leak that an older commit carries.
#
# It flags:
#   - file types that carry source, data or secrets (.map .wasm .svelte .rs databases, keys, state, archives)
#   - private keys, GitHub tokens, cloud resource identifiers, public IPv4 addresses
#   - names of, or relative paths to, the private repositories
#   - database schema statements (a schema is design detail)
#   - workflow rules: upload-artifact, pull_request_target, set -x, printenv
#   - files over 1 MB
# A match is a reason to look, not proof. It cannot see history already pushed, nor judge prose.
#
# Speed: one git grep per pattern (11 in all) and one pass for the sizes, not a process per file and pattern.
# On Windows Git Bash a process is slow to start, so the old per-file loop took tens of minutes. Outside git
# it falls back to find and grep. POSIX sh plus awk, grep, xargs, stat (or wc), mktemp.

set -u

self="scripts/check-public.sh"
found=0
mode=all

usage() { echo "usage: sh scripts/check-public.sh [--all | --staged]" >&2; }

if [ "$#" -gt 1 ]; then usage; exit 2; fi
case "${1:-}" in
  "" | --all) mode=all ;;
  --staged)   mode=staged ;;
  -h | --help) usage; exit 0 ;;
  *) usage; exit 2 ;;
esac

report() { printf 'FOUND   %s\n' "$1"; found=$((found + 1)); }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-public.XXXXXX") || { echo "BLOCKED could not make a temporary folder" >&2; exit 2; }
trap 'rm -rf "$tmp"' EXIT INT TERM HUP

in_git=0
if [ -d .git ] || [ -f .git ]; then in_git=1; fi

# ---- 0. Which files: files.z (NUL separated) and files.txt (one per line) -------------------------------------
staged_filter=""
if [ "$mode" = staged ] && [ "$in_git" -eq 1 ]; then
  git diff --cached --name-only --diff-filter=ACMR -z > "$tmp/files.z" 2>/dev/null
  tr '\0' '\n' < "$tmp/files.z" > "$tmp/files.txt"
  if [ ! -s "$tmp/files.txt" ]; then echo "OK      nothing is staged"; exit 0; fi
  # A changed rule or hook must be tried on the whole repository, not only on the files of this commit.
  if grep -qxE 'scripts/check-public\.sh|\.githooks/.*' "$tmp/files.txt"; then
    echo "NOTE    this script or a hook is staged: scanning every file"
    mode=all
  else
    staged_filter="$tmp/files.txt"
  fi
fi

if [ -z "$staged_filter" ]; then
  if [ "$in_git" -eq 1 ]; then
    git ls-files -co --exclude-standard -z > "$tmp/files.z" 2>/dev/null
  else
    find . -type f -not -path './node_modules/*' -not -path './logs/*' -not -path './.git/*' -print 2>/dev/null \
      | sed 's#^\./##' | tr '\n' '\0' > "$tmp/files.z"
  fi
  tr '\0' '\n' < "$tmp/files.z" > "$tmp/files.txt"
fi

[ -s "$tmp/files.txt" ] || { echo "OK      no files to scan"; exit 0; }

# ---- 1. File types and sizes -----------------------------------------------------------------------------------
# sizes: "<bytes> <path>" per file, in list order. Staged: the size of the staged blob. Otherwise the file on
# disk (a file git lists but that is gone, or is not a regular file, is skipped, as before).
sizes() {
  if [ -n "$staged_filter" ]; then
    sed 's/^/:/' "$tmp/files.txt" | git cat-file --batch-check='%(objectsize)' 2>/dev/null \
      | paste -d' ' - "$tmp/files.txt"
  elif stat -L -c '%s' . >/dev/null 2>&1; then
    xargs -0 stat -L -c '%s %n' < "$tmp/files.z" 2>/dev/null          # GNU stat
  elif stat -L -f '%z' . >/dev/null 2>&1; then
    xargs -0 stat -L -f '%z %N' < "$tmp/files.z" 2>/dev/null          # BSD stat (macOS)
  else
    xargs -0 wc -c < "$tmp/files.z" 2>/dev/null | grep -v ' total$'  # no stat: wc, dropping its total line
  fi
}

sizes | while IFS= read -r line; do
  line=${line#"${line%%[![:space:]]*}"}                                # wc pads the size with spaces
  size=${line%% *}; f=${line#* }
  [ -n "$staged_filter" ] || [ -f "$f" ] || continue
  case "$f" in
    *.map|*.wasm|*.svelte|*.rs|*.sqlite|*.sqlite3|*.db|*.pem|*.key|*.p12|*.pfx|*.tfstate|*.tfstate.*|\
    *.tar|*.tar.gz|*.tgz|*.tar.br|*.zip|*.br|.env|.env.*)
      case "$f" in .env.example) ;; *) echo "FILETYPE $f"; ;; esac ;;
  esac
  case "$size" in '' | *[!0-9]*) continue ;; esac
  [ "$size" -gt 1048576 ] && echo "BIGFILE $f"
done > "$tmp/stage1"
while IFS= read -r line; do
  kind=${line%% *}; path=${line#* }
  case "$kind" in
    FILETYPE) report "$path: file type that must not be in a public repo" ;;
    BIGFILE)  report "$path: larger than 1 MB (built output or data?)" ;;
  esac
done < "$tmp/stage1"

# ---- 2. Content patterns ---------------------------------------------------------------------------------------
# scan <label> <regex> [only-paths-matching-this-pathspec] [ip]
#
# The same files are skipped as before: this script, package-lock.json and the picture and font files. Binary
# files are skipped (git grep -I, as grep -I was). Output is FILE:LINE: label, never the matched text.
#
# awk, shared by every pattern: reads FILE:LINE:TEXT, keeps only FILE and LINE (put in file-list order by the
# sort after it), and with -v sf=<list> drops any
# file that is not in the list (the staged files). With ip=1 (the IPv4 pattern) a hit is kept only when TEXT
# holds an address that is not loopback, 0.0.0.0, a documentation range or version-like (an octet over 255, or
# a first octet of 0): the regex cannot tell a version string from an address. The text is never printed.
awk_prog='
BEGIN {
  if (sf != "") while ((getline x < sf) > 0) keep[x] = 1
  while ((getline x < fl) > 0) rank[x] = ++r          # the order of the file list, so output order is stable
}
{
  i = index($0, ":"); if (i == 0) next
  path = substr($0, 1, i - 1); rest = substr($0, i + 1)
  j = index(rest, ":"); if (j == 0) next
  n = substr(rest, 1, j - 1); text = substr(rest, j + 1)
  if (sf != "" && !(path in keep)) next
  if (ip) {
    ok = 0
    while (match(text, /[0-9][0-9]?[0-9]?\.[0-9][0-9]?[0-9]?\.[0-9][0-9]?[0-9]?\.[0-9][0-9]?[0-9]?/)) {
      a = substr(text, RSTART, RLENGTH); text = substr(text, RSTART + RLENGTH)
      if (a ~ /^(127\.0\.0\.1|0\.0\.0\.0|192\.0\.2\.[0-9]+|198\.51\.100\.[0-9]+|203\.0\.113\.[0-9]+)$/) continue
      split(a, o, ".")
      if (o[1] + 0 <= 255 && o[2] + 0 <= 255 && o[3] + 0 <= 255 && o[4] + 0 <= 255 && !(o[1] + 0 == 0)) { ok = 1; break }
    }
    if (!ok) next
  }
  print rank[path] + 0 ":" path ":" n ": " label
}'

scan() {
  label=$1; regex=$2; only=${3:-}; ip=${4:-0}
  if [ "$in_git" -eq 1 ]; then
    set -- ":(exclude)$self" ':(exclude)package-lock.json' ':(exclude)*.png' ':(exclude)*.jpg' \
      ':(exclude)*.jpeg' ':(exclude)*.gif' ':(exclude)*.ico' ':(exclude)*.woff' ':(exclude)*.woff2'
    [ -z "$only" ] || set -- "$only" "$@"
    if [ -n "$staged_filter" ]; then where=--cached; else where=--untracked; fi
    git -c core.quotePath=false grep $where -nIE -e "$regex" -- "$@" 2>/dev/null
  else
    # outside git: the same skips, chosen in the shell (no process per file), then grep in batches
    while IFS= read -r f; do
      [ "$f" != "$self" ] || continue
      if [ -n "$only" ]; then case "$f" in $only) ;; *) continue ;; esac; fi
      case "$f" in package-lock.json|*.png|*.jpg|*.jpeg|*.gif|*.ico|*.woff|*.woff2) continue ;; esac
      [ -f "$f" ] && printf '%s\0' "$f"
    done < "$tmp/files.txt" | xargs -0 grep -HnIE -e "$regex" 2>/dev/null
  fi | awk -v label="$label" -v sf="$staged_filter" -v ip="$ip" -v fl="$tmp/files.txt" "$awk_prog" \
    | sort -s -t: -k1,1n | cut -d: -f2-
}

{
  scan "private key block" '-----BEGIN [A-Z ]*PRIVATE KEY-----'
  scan "GitHub token" '(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}'
  scan "cloud resource identifier (ocid)" 'ocid1\.[a-z]+\.'
  scan "IPv4 address (only loopback, 0.0.0.0 and documentation ranges are allowed)" \
    '(^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}([^0-9.]|$)' '' 1
  scan "name of a private repository" 'potatoflow-(app|workspace|test-logs)'
  scan "path into a sibling private repository" '(^|[^A-Za-z0-9_.-])\.\./(app|test-logs)([^A-Za-z0-9_-]|$)'
  scan "database schema statement" 'CREATE[[:space:]]+(TABLE|TRIGGER|VIEW|UNIQUE[[:space:]]+INDEX)'
  scan "workflow uses upload-artifact" 'actions/upload-artifact' '.github/workflows/*'
  scan "workflow uses pull_request_target" 'pull_request_target' '.github/workflows/*'
  scan "shell tracing (set -x)" 'set[[:space:]]+-[a-z]*x' '.github/workflows/*'
  scan "dumps the environment" '(^|[^A-Za-z_])(printenv|env[[:space:]]*\|)' '.github/workflows/*'
} > "$tmp/out"

if [ -s "$tmp/out" ]; then
  while IFS= read -r l; do printf 'FOUND   %s\n' "$l"; done < "$tmp/out"
  found=$((found + $(grep -c . "$tmp/out")))
fi

if [ "$found" -gt 0 ]; then
  echo "BLOCKED $found finding(s). This repository is public: remove or move them, do not commit around this check."
  exit 1
fi
echo "OK      public-repo scan found nothing"
exit 0
