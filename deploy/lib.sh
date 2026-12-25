#!/bin/sh
# shellcheck disable=SC2034 # most variables are used by the scripts that source this file
# Shared functions for the deploy scripts. Sourced, never run.
#
# Needs Linux with systemd, util-linux flock, curl, GNU coreutils and GNU tar. Installs and builds nothing.
# Output is status words and counts only, because a workflow log is world-readable. Command errors, which can
# hold paths and application messages, go to a log file that stays on the server.

ROOT="${POTATOFLOW_ROOT:-/opt/potatoflow}"
ETC="${POTATOFLOW_ETC:-/etc/potatoflow}"

SHARED="$ROOT/shared"
DATA="$SHARED/data"
CANDIDATE_DATA="$SHARED/candidate-data"
CANDIDATE_SEED="$SHARED/candidate-seed"
DRILL_DATA="$SHARED/drill-data"
BACKUPS="$SHARED/backups"
# Data folders set aside by a restore. Root only, like the backups.
REPLACED="$SHARED/replaced"
MAINTENANCE="$SHARED/maintenance"
LIVE_SLOT_FILE="$SHARED/live-slot"
DEPLOY_LOCK="$SHARED/deploy.lock"
JOB_LOCK="$SHARED/job.lock"
LOG="$SHARED/deploy.log"

SERVICE_USER=potatoflow
# A separate user, so the candidate cannot reach live data through live processes or by file permissions.
CANDIDATE_USER=potatoflow-candidate
LIVE_UNIT=potatoflow-backend.service
CANDIDATE_UNIT=potatoflow-candidate.service
DRILL_UNIT=potatoflow-drill.service

say() { printf '%s\n' "$*" 2>/dev/null || true; }
die() {
  say "FAILED  $*"
  exit 1
}
quiet() { "$@" >>"$LOG" 2>&1; }

require_root() { [ "$(id -u)" -eq 0 ] || die "run as root"; }

is_number() {
  case "$1" in '' | *[!0-9]*) return 1 ;; esac
  return 0
}

# A file path relative to the unpacked server folder.
is_entry() {
  case "$1" in '' | /* | *..* | *[!A-Za-z0-9._/-]*) return 1 ;; esac
  return 0
}

load_config() {
  conf="$ETC/deploy.conf"
  [ -r "$conf" ] || die "config missing"
  LIVE_PORT='' CANDIDATE_PORT='' DRILL_PORT=''
  SERVER_ENTRY='' DATA_DIR_VARIABLE=''
  WEEKLY_JOB_ENTRY='' WEEKLY_JOB_SCHEDULE=''
  HEALTH_WAIT_SECONDS=300 LOCK_WAIT_SECONDS=900 KEEP_BACKUPS=7
  # shellcheck source=/dev/null
  . "$conf"

  for value in "$LIVE_PORT" "$CANDIDATE_PORT" "$DRILL_PORT"; do
    is_number "$value" || die "config: the three ports must be numbers"
  done
  if [ "$LIVE_PORT" = "$CANDIDATE_PORT" ] || [ "$LIVE_PORT" = "$DRILL_PORT" ] || [ "$CANDIDATE_PORT" = "$DRILL_PORT" ]; then
    die "config: the three ports must differ"
  fi
  is_entry "$SERVER_ENTRY" || die "config: SERVER_ENTRY"
  [ -z "$WEEKLY_JOB_ENTRY" ] || is_entry "$WEEKLY_JOB_ENTRY" || die "config: WEEKLY_JOB_ENTRY"
  case "$DATA_DIR_VARIABLE" in
    '' | [0-9]* | *[!A-Z0-9_]* | PORT | SLOT | PATH | SERVER_ENTRY) die "config: DATA_DIR_VARIABLE" ;;
  esac
  for value in "$HEALTH_WAIT_SECONDS" "$LOCK_WAIT_SECONDS" "$KEEP_BACKUPS"; do
    is_number "$value" || die "config: a waiting time or backup count is not a number"
  done
  [ "$KEEP_BACKUPS" -ge 1 ] || die "config: KEEP_BACKUPS must be at least 1"
}

# Slots ------------------------------------------------------------------------------------------------------

live_slot() {
  # No file before the first promotion: that must not end a script running with "set -e".
  slot=$(cat "$LIVE_SLOT_FILE" 2>/dev/null) || slot=''
  case "$slot" in blue | green) printf '%s\n' "$slot" ;; esac
}

idle_slot() {
  case "$(live_slot)" in blue) echo green ;; *) echo blue ;; esac
}

# Delete one slot. Refuses anything but a slot name, and the live slot.
remove_slot() {
  case "$1" in blue | green) ;; *) return 1 ;; esac
  [ "$1" != "$(live_slot)" ] || return 1
  rm -rf "${ROOT:?}/$1"
}

# What the unit of a role (live, candidate, drill) runs: slot, port and data folder.
write_role_env() {
  file="$ETC/$1.role.env"
  (
    umask 077
    {
      printf 'SLOT=%s\n' "$2"
      printf 'PORT=%s\n' "$3"
      printf '%s=%s\n' "$DATA_DIR_VARIABLE" "$4"
      printf 'SERVER_ENTRY=%s\n' "$SERVER_ENTRY"
      if [ -n "$WEEKLY_JOB_ENTRY" ]; then printf 'WEEKLY_JOB_ENTRY=%s\n' "$WEEKLY_JOB_ENTRY"; fi
    } >"$file.new"
  ) && mv -f "$file.new" "$file"
}

# Atomically point $ROOT/<name> at a slot. The reverse proxy serves static files through these links.
point_link() {
  ln -sfn "$2" "$ROOT/$1.new" && mv -Tf "$ROOT/$1.new" "$ROOT/$1"
}

# Locks and the maintenance window ---------------------------------------------------------------------------

# Only one deploy operation at a time.
lock_deploy() {
  exec 8>>"$DEPLOY_LOCK" || die "cannot open the deploy lock"
  flock -n 8 || die "another deploy operation is running"
}

# The lock the weekly job runs under. Held for as long as the live data may be copied or migrated.
lock_job() {
  exec 9>>"$JOB_LOCK" || die "cannot open the job lock"
  flock -w "$LOCK_WAIT_SECONDS" 9 || die "the job lock stayed busy"
}
unlock_job() { flock -u 9; }

# While this file exists the reverse proxy answers /api/ with 503 and the health check does not restart.
maintenance_on() { date +%s >"$MAINTENANCE" && chmod 0644 "$MAINTENANCE"; }
maintenance_off() { rm -f "$MAINTENANCE"; }
require_no_maintenance() {
  [ ! -e "$MAINTENANCE" ] || die "a maintenance window is already open: check the server first"
}

# Units ------------------------------------------------------------------------------------------------------

start_unit() {
  quiet systemctl reset-failed "$1" || true
  quiet systemctl restart "$1"
}

stop_unit() {
  quiet systemctl stop "$1" || true
  ! systemctl is-active --quiet "$1"
}

# The server migrates before it listens, so this can take a while. Gives up at once if the unit has exited.
wait_healthy() {
  waited=0
  while [ "$waited" -lt "$HEALTH_WAIT_SECONDS" ]; do
    systemctl is-active --quiet "$1" || return 1
    if curl -sf -o /dev/null --max-time 5 "http://127.0.0.1:$2/healthz"; then return 0; fi
    sleep 2
    waited=$((waited + 2))
  done
  return 1
}

# Backup and restore -----------------------------------------------------------------------------------------

# Do the files under folder $1 match the checksum list $2 (absolute path), with none missing or extra?
check_sums() {
  files=$(find "$1" -type f | wc -l | tr -d ' ')
  lines=$(wc -l <"$2" | tr -d ' ')
  [ "$files" -eq "$lines" ] || return 1
  [ "$files" -eq 0 ] || (cd "$1" && sha256sum -c --quiet "$2" >>"$LOG" 2>&1)
}

# Copy the whole data folder, so every database file in it is covered.
# Call only with the server stopped and the job lock held. Sets BACKUP_NAME.
take_backup() {
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  BACKUP_NAME="$stamp-$1"
  count=1
  while [ -e "$BACKUPS/$BACKUP_NAME" ]; do
    count=$((count + 1))
    BACKUP_NAME="$stamp-$1-$count"
  done
  dir="$BACKUPS/$BACKUP_NAME"
  quiet rm -rf "$dir.partial" &&
    quiet mkdir -p "$dir.partial/data" &&
    quiet cp -a "$DATA/." "$dir.partial/data/" &&
    (cd "$DATA" && find . -type f -exec sha256sum {} +) >"$dir.partial/SHA256SUMS" &&
    check_sums "$dir.partial/data" "$dir.partial/SHA256SUMS" &&
    quiet mv "$dir.partial" "$dir"
}

# Replace folder $2 with backup $1. The backup is verified before anything is touched, and the folder being
# replaced is set aside in $REPLACED, not deleted.
restore_into() {
  src="$BACKUPS/$1"
  [ -f "$src/SHA256SUMS" ] && [ -d "$src/data" ] || return 1
  check_sums "$src/data" "$src/SHA256SUMS" || return 1
  quiet rm -rf "$2.restoring" &&
    quiet mkdir -p "$2.restoring" &&
    quiet cp -a "$src/data/." "$2.restoring/" &&
    check_sums "$2.restoring" "$src/SHA256SUMS" || return 1
  if [ -e "$2" ]; then
    quiet mkdir -p "$REPLACED" && quiet chmod 0700 "$REPLACED" &&
      quiet mv "$2" "$REPLACED/${2##*/}-$(date -u +%Y%m%dT%H%M%SZ)-$$" || return 1
  fi
  quiet mv "$2.restoring" "$2" &&
    quiet chown -R "$SERVICE_USER:$SERVICE_USER" "$2" &&
    quiet chmod 0700 "$2"
}

prune_backups() {
  find "$BACKUPS" -mindepth 1 -maxdepth 1 -type d ! -name '*.partial' | sort | head -n "-$KEEP_BACKUPS" |
    while IFS= read -r old; do
      rm -rf "$old"
    done
}
