#!/bin/sh
# HARD STOP (AGENTS.md): changes a live server. Run only with the owner's confirmation, from a checkout:
#   sudo sh deploy/install-deploy.sh
# Creates the slot layout, the two service users, the units and the config file, and installs the health check that
# respects a maintenance window. Safe to run again. Starts no server and installs no packages: the machine must
# already be Linux arm64 with systemd, Node 24, util-linux flock, curl, GNU tar and coreutils. No compiler or
# build tool is needed or used. Does not set up the reverse proxy.

set -eu
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=deploy/lib.sh
. "$here/lib.sh"

SYSTEMD_DIR="${POTATOFLOW_SYSTEMD_DIR:-/etc/systemd/system}"
OPS_DIR="$ROOT/ops"

require_root
[ "$(uname -s)" = Linux ] || die "Linux is required"
[ "$(uname -m)" = aarch64 ] || die "linux/arm64 is required"
for tool in node flock curl tar sha256sum systemctl systemd-analyze useradd; do
  command -v "$tool" >/dev/null 2>&1 || die "missing tool: $tool"
done
case "$(node --version)" in v24.*) ;; *) die "Node 24 is required" ;; esac

for user in "$SERVICE_USER" "$CANDIDATE_USER"; do
  id "$user" >/dev/null 2>&1 || useradd --system --user-group --no-create-home --shell /usr/sbin/nologin "$user"
done

mkdir -p "$ROOT/blue" "$ROOT/green" "$DATA" "$CANDIDATE_DATA" "$BACKUPS" "$REPLACED" "$OPS_DIR/deploy" "$ETC"
chmod 0755 "$ROOT" "$ROOT/blue" "$ROOT/green" "$SHARED"
chmod 0700 "$BACKUPS" "$REPLACED" "$DATA" "$CANDIDATE_DATA"
chown "$SERVICE_USER:$SERVICE_USER" "$DATA"
chown "$CANDIDATE_USER:$CANDIDATE_USER" "$CANDIDATE_DATA"
touch "$DEPLOY_LOCK" "$JOB_LOCK" "$LOG"
chmod 0600 "$DEPLOY_LOCK" "$LOG"
chmod 0660 "$JOB_LOCK"
chown "$SERVICE_USER:$SERVICE_USER" "$JOB_LOCK"

if [ ! -e "$ETC/deploy.conf" ]; then
  install -m 0600 "$here/deploy.conf.example" "$ETC/deploy.conf"
  say "NOTE    fill in deploy.conf, then run this again"
  exit 0
fi
load_config

install -m 0755 "$here/lib.sh" "$here/release.sh" "$here/candidate.sh" "$here/candidate-stop.sh" \
  "$here/candidate-seed.sh" "$here/promote.sh" "$here/restore-drill.sh" "$here/restore.sh" "$OPS_DIR/deploy/"
# The gated health check goes in with the deploy scripts, so they are never installed without it.
install -m 0755 "$here/../uptime/health-check.sh" "$OPS_DIR/"

for unit in backend candidate drill weekly; do
  install -m 0644 "$here/systemd/potatoflow-$unit.service" "$SYSTEMD_DIR/"
done

# The health check asks the live port.
mkdir -p "$SYSTEMD_DIR/potatoflow-health.service.d"
printf '[Service]\nEnvironment=HEALTH_BACKEND_URL=http://127.0.0.1:%s/healthz\n' "$LIVE_PORT" \
  >"$SYSTEMD_DIR/potatoflow-health.service.d/live-port.conf"

timer="$SYSTEMD_DIR/potatoflow-weekly.timer"
if [ -n "$WEEKLY_JOB_ENTRY" ] && [ -n "$WEEKLY_JOB_SCHEDULE" ]; then
  calendar="$WEEKLY_JOB_SCHEDULE Asia/Singapore"
  systemd-analyze calendar "$calendar" >/dev/null 2>&1 || die "config: systemd does not accept WEEKLY_JOB_SCHEDULE"
  printf '[Unit]\nDescription=PotatoFlow weekly job, Asia/Singapore time\n\n[Timer]\nOnCalendar=%s\nPersistent=true\n\n[Install]\nWantedBy=timers.target\n' \
    "$calendar" >"$timer"
  systemctl daemon-reload
  systemctl enable --now potatoflow-weekly.timer
else
  if [ -e "$timer" ]; then
    systemctl disable --now potatoflow-weekly.timer
    rm -f "$timer"
  fi
  systemctl daemon-reload
  say "NOTE    weekly job not configured, no timer"
fi
systemctl enable potatoflow-backend.service

# A changed weekly job or start file reaches the live settings now; the server takes it at its next start.
slot=$(live_slot)
if [ -n "$slot" ]; then write_role_env live "$slot" "$LIVE_PORT" "$DATA"; fi

say "OK      installed"
