#!/bin/sh
# Health check, run every minute by potatoflow-health.timer.
#
# Failing checks are counted. Only after HEALTH_FAILS_BEFORE_RESTART consecutive failures is the backend
# restarted (hysteresis: one dropped request must not cause a restart). Every run logs one line to journald.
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

problems=""

if ! curl --silent --show-error --fail --max-time 5 --output /dev/null "$BACKEND_URL"; then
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
      systemctl restart "$BACKEND_UNIT" && rm -f "$STATE_FILE"
    fi
    ;;
esac
exit 1
