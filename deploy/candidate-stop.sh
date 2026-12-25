#!/bin/sh
# Stop the candidate. Safe to run at any time, so a workflow can call it in an "always" step. Run as root:
#   sudo sh candidate-stop.sh             stop it, keep its files so that it can still be promoted
#   sudo sh candidate-stop.sh --delete    stop it and delete its slot (after failed smoke tests)

set -eu
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=deploy/lib.sh
. "$here/lib.sh"

case "${1:-}" in '' | --delete) ;; *) die "usage: candidate-stop.sh [--delete]" ;; esac

require_root
load_config
lock_deploy

stop_unit "$CANDIDATE_UNIT" || die "candidate did not stop"
if [ "${1:-}" = --delete ]; then
  # After a promotion the idle slot holds the previous release, not a candidate: keep it.
  if [ -e "$ROOT/candidate" ]; then
    rm -f "$ROOT/candidate"
    remove_slot "$(idle_slot)" || die "could not delete the candidate slot"
    say "OK      candidate stopped and deleted"
  else
    say "OK      there is no candidate to delete"
  fi
else
  say "OK      candidate stopped"
fi
