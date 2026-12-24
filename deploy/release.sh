#!/bin/sh
# Checking and unpacking a release. Sourced after lib.sh, never run.
#
# A release folder holds potatoflow-web-<version>.tar.gz, potatoflow-server-<version>.tar.gz and SHA256SUMS,
# copied onto the server by whoever fetched them. No token is needed or used here. Nothing is unpacked until
# both archives match their checksums. Each archive's files are at its top level (no wrapping folder).

# Exactly one file in folder $1 matching $2.
one_file() {
  found=$(find "$1" -maxdepth 1 -type f -name "$2")
  [ -n "$found" ] && [ "$(printf '%s\n' "$found" | wc -l | tr -d ' ')" -eq 1 ] || return 1
  printf '%s\n' "$found"
}

# Is the file named $2 in folder $1 listed exactly once in SHA256SUMS, and does it match?
sum_matches() {
  line=$(awk -v name="$2" '$2 == name || $2 == "*" name' "$1/SHA256SUMS")
  [ -n "$line" ] && [ "$(printf '%s\n' "$line" | wc -l | tr -d ' ')" -eq 1 ] || return 1
  (cd "$1" && printf '%s\n' "$line" | sha256sum -c --quiet - >>"$LOG" 2>&1)
}

# Sets WEB_ARCHIVE, SERVER_ARCHIVE and VERSION.
verify_release() {
  [ -f "$1/SHA256SUMS" ] || return 1
  SERVER_ARCHIVE=$(one_file "$1" 'potatoflow-server-*.tar.gz') || return 1
  WEB_ARCHIVE=$(one_file "$1" 'potatoflow-web-*.tar.gz') || return 1
  VERSION=${SERVER_ARCHIVE##*/potatoflow-server-}
  VERSION=${VERSION%.tar.gz}
  case "$VERSION" in '' | *[!A-Za-z0-9._-]*) return 1 ;; esac
  [ "${WEB_ARCHIVE##*/}" = "potatoflow-web-$VERSION.tar.gz" ] || return 1
  sum_matches "$1" "${SERVER_ARCHIVE##*/}" && sum_matches "$1" "${WEB_ARCHIVE##*/}"
}

# Refuse an archive that could write outside its folder, or that breaks the contract: source, source maps,
# compiled add-ons or third-party packages (nothing is built or installed on this machine).
check_archive() {
  names=$(tar -tzf "$1" 2>>"$LOG") || return 1
  if printf '%s\n' "$names" | grep -qE '^/|(^|/)\.\.(/|$)'; then return 1; fi
  if printf '%s\n' "$names" | grep -qE '\.(ts|map|node)$|(^|/)node_modules(/|$)'; then return 1; fi
  if tar -tvzf "$1" 2>>"$LOG" | grep -q '^[lh]'; then return 1; fi
  return 0
}

# Unpack the verified release into slot $1, which must not be the live one.
unpack_slot() {
  remove_slot "$1" || return 1
  quiet mkdir -p "$ROOT/$1/server" "$ROOT/$1/web" &&
    quiet tar -xzf "$SERVER_ARCHIVE" -C "$ROOT/$1/server" --no-same-owner --no-same-permissions &&
    quiet tar -xzf "$WEB_ARCHIVE" -C "$ROOT/$1/web" --no-same-owner --no-same-permissions &&
    quiet chmod -R u=rwX,go=rX "$ROOT/$1" &&
    [ -f "$ROOT/$1/server/$SERVER_ENTRY" ] &&
    [ -f "$ROOT/$1/web/200.html" ] &&
    [ -f "$ROOT/$1/web/service-worker.js" ] &&
    printf '%s\n' "$VERSION" >"$ROOT/$1/VERSION"
}
