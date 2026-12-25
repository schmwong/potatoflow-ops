#!/bin/sh
# Prove that a backup can be restored and opened. Run before the first real tenant, and again now and then:
#   sudo sh restore-drill.sh                 take a fresh backup (the live server is stopped while it is copied)
#   sudo sh restore-drill.sh <backup-name>   drill an existing backup; the live server is not touched
# The backup is restored into a scratch folder, the live release is started on it on the drill port, and its
# health is checked. The live data is never written. The scratch copy holds real data once tenants exist, so it
# is deleted when the drill ends, pass or fail. Needs what lib.sh needs.

set -eu
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=deploy/lib.sh
. "$here/lib.sh"

[ "$#" -le 1 ] || die "usage: restore-drill.sh [backup-name]"
backup=${1:-}
case "$backup" in *[!A-Za-z0-9._-]* | .*) die "drill: backup name" ;; esac

require_root
load_config
lock_deploy
require_no_maintenance

slot=$(live_slot)
[ -n "$slot" ] || die "drill: nothing is deployed yet"

restart_needed=0
on_exit() {
  if [ "$restart_needed" -eq 1 ]; then
    if start_unit "$LIVE_UNIT" && wait_healthy "$LIVE_UNIT" "$LIVE_PORT"; then
      maintenance_off
    else
      say "FAILED  the live server is not healthy: the maintenance window stays open, a person must act"
    fi
  fi
  stop_unit "$DRILL_UNIT" || true
  rm -rf "${DRILL_DATA:?}" "${DRILL_DATA:?}".restoring "$ETC/drill.role.env"
}
trap on_exit EXIT
trap 'exit 1' INT TERM

if [ -z "$backup" ]; then
  trap '' HUP PIPE
  lock_job
  restart_needed=1
  maintenance_on
  stop_unit "$LIVE_UNIT" || die "drill: live server did not stop"
  take_backup drill || die "drill: backup"
  backup=$BACKUP_NAME
  start_unit "$LIVE_UNIT" || die "drill: live server did not start"
  wait_healthy "$LIVE_UNIT" "$LIVE_PORT" || die "drill: live server not healthy after the backup"
  restart_needed=0
  maintenance_off
  unlock_job
  say "OK      backup taken, live server healthy again"
fi

stop_unit "$DRILL_UNIT" || die "drill: a previous drill server did not stop"
rm -rf "${DRILL_DATA:?}"
restore_into "$backup" "$DRILL_DATA" || die "drill: restore or checksum"
files=$(find "$DRILL_DATA" -type f | wc -l | tr -d ' ')
[ "$files" -gt 0 ] || die "drill: the backup is empty, so it proves nothing"
say "OK      restored and checksums match ($files files)"

write_role_env drill "$slot" "$DRILL_PORT" "$DRILL_DATA" || die "drill: settings"
start_unit "$DRILL_UNIT" || die "drill: start"
wait_healthy "$DRILL_UNIT" "$DRILL_PORT" || die "drill: the server is not healthy on the restored data"
say "OK      restore drill passed"
