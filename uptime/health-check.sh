#!/bin/sh
# Health check, run every minute by potatoflow-health.timer.
#
# Failing checks are counted. Only after HEALTH_FAILS_BEFORE_RESTART consecutive failures is the backend
# restarted (hysteresis: one dropped request must not cause a restart). Every run logs one line to journald.
#
# During a maintenance window (the flag file a promotion, restore or drill creates) nothing is checked or
# restarted: the server is stopped or migrating on purpose. A window open for too long is reported as a failure,
# still without a restart. A restart happens only while holding the job lock, so it cannot race a promotion.
# Needs util-linux flock when the deploy layout is installed.
#
# CONTRACT (to be honoured by the backend, not yet written): GET /healthz on the loopback port returns
# HTTP 200 only when the process can read and write its tenant databases.

set -u

BACKEND_URL="${HEALTH_BACKEND_URL:-http://127.0.0.1:3000/healthz}"
BACKEND_UNIT="${HEALTH_BACKEND_UNIT:-potatoflow-backend.service}"
FAILS_BEFORE_RESTART="${HEALTH_FAILS_BEFORE_RESTART:-3}"
DISK_PATH="${HEALTH_DISK_PATH:-/}"
DISK_MAX_PERCENT="${HEALTH_DISK_MAX_PERCENT:-85}"
STATE_FILE="${HEALTH_STATE_FILE:-/run/potatoflow-health.fails}"
MAINTENANCE_FLAG="${HEALTH_MAINTENANCE_FLAG:-/opt/potatoflow/shared/maintenance}"
MAINTENANCE_MAX_SECONDS="${HEALTH_MAINTENANCE_MAX_SECONDS:-1800}"
LOCK_FILE="${HEALTH_LOCK_FILE:-/opt/potatoflow/shared/job.lock}"
LIVE_SLOT_FILE="${HEALTH_LIVE_SLOT_FILE:-/opt/potatoflow/shared/live-slot}"

if [ -e "$MAINTENANCE_FLAG" ]; then
  rm -f "$STATE_FILE"
  opened=$(cat "$MAINTENANCE_FLAG" 2>/dev/null)
  case "$opened" in '' | *[!0-9]*) opened=0 ;; esac
  if [ $(($(date +%s) - opened)) -gt "$MAINTENANCE_MAX_SECONDS" ]; then
    echo "health FAIL maintenance window open too long, a person must check"
    exit 1
  fi
  echo "health paused: maintenance window"
  exit 0
fi

problems=""

# With the deploy layout installed but nothing promoted yet there is no backend to check.
if [ -d "${LIVE_SLOT_FILE%/*}" ] && [ ! -s "$LIVE_SLOT_FILE" ]; then
  echo "health backend not deployed yet"
elif ! curl --silent --show-error --fail --max-time 5 --output /dev/null "$BACKEND_URL"; then
  problems="$problems backend-unhealthy"
fi

disk_used=$(df -P "$DISK_PATH" | awk 'NR==2 { gsub("%", "", $5); print $5 }')
if [ -n "$disk_used" ] && [ "$disk_used" -ge "$DISK_MAX_PERCENT" ]; then
  problems="$problems disk-${disk_used}%-full"
fi

if [ -z "$problems" ]; then
  echo "health ok"
  rm -f "$STATE_FILE"
  exit 0
fi

fails=$(cat "$STATE_FILE" 2>/dev/null || echo 0)
fails=$((fails + 1))
echo "$fails" > "$STATE_FILE"
echo "health FAIL ($fails of $FAILS_BEFORE_RESTART before restart):$problems"

# Restart only for a backend problem; a full disk needs a human (or the backup job), not a restart.
case "$problems" in
  *backend-unhealthy*)
    if [ "$fails" -ge "$FAILS_BEFORE_RESTART" ]; then
      echo "health restarting $BACKEND_UNIT"
      if [ -e "$LOCK_FILE" ]; then
        # The flag is checked again under the lock: a window may have opened since the check above.
        # shellcheck disable=SC2016 # $1 and $2 belong to the inner shell
        flock -n "$LOCK_FILE" sh -c '[ ! -e "$1" ] && systemctl restart "$2"' sh "$MAINTENANCE_FLAG" "$BACKEND_UNIT" &&
          rm -f "$STATE_FILE" || echo "health restart not done: lock busy, window open or restart failed"
      else
        systemctl restart "$BACKEND_UNIT" && rm -f "$STATE_FILE"
      fi
    fi
    ;;
esac
exit 1
