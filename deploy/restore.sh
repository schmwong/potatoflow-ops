#!/bin/sh
# HARD STOP (AGENTS.md): replaces the LIVE data with a backup. Everything written since that backup is lost.
# Run only with the owner's confirmation. As root:
#   sudo sh restore.sh <backup-name> --replace-live-data
# The replaced data folder is set aside next to it, not deleted. Needs what lib.sh needs.

set -eu
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=deploy/lib.sh
. "$here/lib.sh"

if [ "$#" -ne 2 ] || [ "$2" != --replace-live-data ]; then die "usage: restore.sh <backup-name> --replace-live-data"; fi
backup=$1
case "$backup" in '' | *[!A-Za-z0-9._-]* | .*) die "restore: backup name" ;; esac

require_root
load_config
lock_deploy
# No check for an open window: this is also the way out of a failed rollback.

slot=$(live_slot)
[ -n "$slot" ] || die "restore: nothing is deployed yet"

if [ ! -f "$BACKUPS/$backup/SHA256SUMS" ] ||
  ! check_sums "$BACKUPS/$backup/data" "$BACKUPS/$backup/SHA256SUMS"; then
  die "restore: the backup is missing or damaged; nothing was changed"
fi

trap '' HUP PIPE
lock_job
maintenance_on
stop_unit "$LIVE_UNIT" || die "restore: live server did not stop; the maintenance window stays open"
restore_into "$backup" "$DATA" || die "restore: failed; the maintenance window stays open"
write_role_env live "$slot" "$LIVE_PORT" "$DATA" || die "restore: settings"
start_unit "$LIVE_UNIT" || die "restore: start; the maintenance window stays open"
wait_healthy "$LIVE_UNIT" "$LIVE_PORT" || die "restore: not healthy; the maintenance window stays open"
point_link live "$slot" || die "restore: link"
maintenance_off
say "OK      live data restored and healthy"
