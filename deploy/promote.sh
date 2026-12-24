#!/bin/sh
# HARD STOP (AGENTS.md): promotes the candidate to live. Run only with the owner's confirmation. As root:
#   sudo sh promote.sh <version>
# <version> must be the one the healthy candidate runs, so that what was tested is what goes live.
#
# Order: take the job lock, open the maintenance window, stop the live server, back up, start the new release on
# the live port (it migrates, then listens), check health, switch the static files, close the window. Any failure
# restores the backup (if the new server was started) and the previous release. If that fails too, the window
# stays open for a person. Needs what lib.sh needs.

set -eu
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=deploy/lib.sh
. "$here/lib.sh"

[ "$#" -eq 1 ] || die "usage: promote.sh <version>"
version=$1
case "$version" in '' | *[!A-Za-z0-9._-]*) die "promote: version" ;; esac

require_root
load_config
lock_deploy
require_no_maintenance

previous=$(live_slot)
slot=$(idle_slot)
if [ ! -f "$ROOT/$slot/HEALTHY" ] || [ "$(cat "$ROOT/$slot/VERSION" 2>/dev/null)" != "$version" ]; then
  die "promote: this version is not a healthy candidate"
fi
stop_unit "$CANDIDATE_UNIT" || die "promote: candidate did not stop"

# A dropped connection must not abandon a migration half way.
trap '' HUP PIPE

lock_job

phase=before
rollback() {
  stop_unit "$LIVE_UNIT" || return 1
  if [ "$phase" = started ]; then
    # The new server may have migrated the data. The window was open, so no client writes are lost.
    restore_into "$BACKUP_NAME" "$DATA" || return 1
    say "OK      data restored from the backup"
  fi
  if [ -z "$previous" ]; then
    rm -f "$ETC/live.role.env"
    return 1
  fi
  write_role_env live "$previous" "$LIVE_PORT" "$DATA" &&
    start_unit "$LIVE_UNIT" &&
    wait_healthy "$LIVE_UNIT" "$LIVE_PORT"
}
on_exit() {
  [ "$phase" = promoted ] && return 0
  if rollback; then
    maintenance_off
    say "OK      rolled back, the previous release is live"
  else
    say "FAILED  rollback incomplete: the maintenance window stays open, a person must act"
  fi
}
trap on_exit EXIT
trap 'exit 1' INT TERM

maintenance_on
stop_unit "$LIVE_UNIT" || die "promote: live server did not stop"
phase=stopped
say "OK      maintenance window open, live server stopped"

quiet mkdir -p "$DATA" || die "promote: data folder"
take_backup "$version" || die "promote: backup"
say "OK      backup verified"

write_role_env live "$slot" "$LIVE_PORT" "$DATA" || die "promote: settings"
quiet chown -R "$SERVICE_USER:$SERVICE_USER" "$DATA" || die "promote: data owner"
phase=started
start_unit "$LIVE_UNIT" || die "promote: start"
wait_healthy "$LIVE_UNIT" "$LIVE_PORT" || die "promote: new release not healthy"

point_link live "$slot" || die "promote: link"
printf '%s\n' "$slot" >"$LIVE_SLOT_FILE"
phase=promoted
maintenance_off
unlock_job
rm -f "$ROOT/candidate" "$ROOT/$slot/HEALTHY"
say "OK      promoted"
prune_backups || say "NOTE    old backups were not pruned"
