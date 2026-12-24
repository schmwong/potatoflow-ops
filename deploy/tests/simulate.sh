#!/bin/sh
# Runs the deploy and health scripts against stand-ins for systemctl, flock, curl and others, in a temporary
# folder, with made-up releases and data:  sh deploy/tests/simulate.sh
# It exercises the scripts' own logic (order, refusals, rollback). It proves nothing about systemd, real locking,
# the unit sandboxing or a real server.

set -u

repo=$(cd "$(dirname "$0")/../.." && pwd)
sim=$(mktemp -d) || exit 1
trap 'rm -rf "$sim"' EXIT

export SIM="$sim"
export POTATOFLOW_ROOT="$sim/opt"
export POTATOFLOW_ETC="$sim/etc"
export HEALTH_STATE_FILE="$sim/health.fails"
export HEALTH_MAINTENANCE_FLAG="$sim/opt/shared/maintenance"
export HEALTH_LOCK_FILE="$sim/opt/shared/job.lock"
export HEALTH_LIVE_SLOT_FILE="$sim/opt/shared/live-slot"
export HEALTH_BACKEND_URL="http://127.0.0.1:3000/healthz"
shared="$sim/opt/shared"

mkdir -p "$sim/bin" "$sim/etc" "$shared/data" "$shared/backups" "$sim/active"

stub() {
  { echo '#!/bin/sh'; cat; } >"$sim/bin/$1"
  chmod +x "$sim/bin/$1"
}
stub id <<'EOF'
echo 0
EOF
for name in chown sleep; do
  stub "$name" <<'EOF'
exit 0
EOF
done
# A "symlink" here is a file holding the target, so the check works where real links are not available.
stub ln <<'EOF'
printf '%s\n' "$2" >"$3"
EOF
stub flock <<'EOF'
# fd 8 is the deploy lock, fd 9 and any lock file are the job lock.
for last in "$@"; do :; done
case "$1" in
  -u) exit 0 ;;
  -n)
    if [ "$2" = 8 ]; then [ ! -e "$SIM/deploy-busy" ]; exit; fi
    [ ! -e "$SIM/job-busy" ] || exit 1
    [ "$2" = 9 ] && exit 0
    shift 2
    exec "$@"
    ;;
  -w) [ ! -e "$SIM/job-busy" ] ;;
esac
EOF
stub systemctl <<'EOF'
echo "$*" >>"$SIM/systemctl.log"
case "$1" in
  stop) rm -f "$SIM/active/$2" ;;
  restart)
    : >"$SIM/active/$2"
    # A release carrying "migrates" changes the data when it starts, like a migration.
    if [ "$2" = potatoflow-backend.service ] && [ -f "$POTATOFLOW_ETC/live.role.env" ]; then
      slot=$(sed -n 's/^SLOT=//p' "$POTATOFLOW_ETC/live.role.env")
      if [ -f "$POTATOFLOW_ROOT/$slot/server/migrates" ]; then
        echo migrated >"$POTATOFLOW_ROOT/shared/data/tenant.bin"
      fi
    fi
    ;;
  is-active) [ -e "$SIM/active/$3" ] ;;
esac
EOF
stub curl <<'EOF'
for url in "$@"; do :; done
port=${url#http://127.0.0.1:}
port=${port%%/*}
case "$port" in
  3000) role=live unit=potatoflow-backend.service ;;
  3001) role=candidate unit=potatoflow-candidate.service ;;
  *) role=drill unit=potatoflow-drill.service ;;
esac
[ -e "$SIM/active/$unit" ] || exit 7
[ ! -e "$SIM/down-$role" ] || exit 22
slot=$(sed -n 's/^SLOT=//p' "$POTATOFLOW_ETC/$role.role.env" 2>/dev/null)
[ -z "$slot" ] || [ ! -e "$POTATOFLOW_ROOT/$slot/server/broken" ] || exit 22
exit 0
EOF
PATH="$sim/bin:$PATH"
export PATH

cat >"$sim/etc/deploy.conf" <<'EOF'
LIVE_PORT=3000
CANDIDATE_PORT=3001
DRILL_PORT=3002
SERVER_ENTRY=main.js
DATA_DIR_VARIABLE=EXAMPLE_DATA_DIR
HEALTH_WAIT_SECONDS=4
LOCK_WAIT_SECONDS=1
KEEP_BACKUPS=3
EOF

# make_release <version> [extra server file]
make_release() {
  out="$sim/releases/$1"
  mkdir -p "$out/server" "$out/web"
  echo "// $1" >"$out/server/main.js"
  [ -z "${2:-}" ] || : >"$out/server/$2"
  : >"$out/web/200.html"
  : >"$out/web/service-worker.js"
  (cd "$out/server" && tar -czf "../potatoflow-server-$1.tar.gz" .)
  (cd "$out/web" && tar -czf "../potatoflow-web-$1.tar.gz" .)
  rm -rf "$out/server" "$out/web"
  (cd "$out" && sha256sum potatoflow-*.tar.gz >SHA256SUMS)
}

passed=0
failed=0
ok() { passed=$((passed + 1)); }
no() {
  failed=$((failed + 1))
  echo "FAIL    $1"
}
check() { # check <name> <command...>
  name=$1
  shift
  if "$@" >"$sim/last" 2>&1; then
    ok
  else
    no "$name"
    tail -n 5 "$sim/last"
    tail -n 5 "$shared/deploy.log" 2>/dev/null
  fi
}
refuse() {
  name=$1
  shift
  if "$@" >"$sim/last" 2>&1; then no "$name"; else ok; fi
  said=$(cat "$sim/last")
}
# A refusal must be for the stated reason: looks at the output of the last refused command.
# shellcheck disable=SC2016 # the inner shell expands its own arguments
because() { check "reason: $1" sh -c 'printf "%s" "$2" | grep -q -- "$1"' sh "$1" "$said"; }
run() {
  script=$1
  shift
  sh "$repo/deploy/$script" "$@"
}
live() { cat "$shared/live-slot" 2>/dev/null; }
data() { cat "$shared/data/tenant.bin" 2>/dev/null; }
role() { sed -n "s/^$2=//p" "$sim/etc/$1.role.env"; }

make_release v1.0.0-rc.1
make_release v1.0.0-rc.2 broken
make_release v1.0.0-rc.3 migrates
: >"$sim/releases/v1.0.0-rc.3/marker"
make_release v1.0.0-rc.4 source.ts
make_release v1.0.0-rc.5
echo tampered >>"$sim/releases/v1.0.0-rc.5/potatoflow-web-v1.0.0-rc.5.tar.gz"

# Refusals before anything is touched
refuse "tampered archive is refused" run candidate.sh "$sim/releases/v1.0.0-rc.5"
because "checksum or release files"
refuse "nothing unpacked after a refusal" test -e "$sim/opt/blue/server"
refuse "raw TypeScript is refused" run candidate.sh "$sim/releases/v1.0.0-rc.4"
because "server archive breaks the contract"

# First release
check "candidate starts" run candidate.sh "$sim/releases/v1.0.0-rc.1"
check "candidate data is not live data" test "$(role candidate EXAMPLE_DATA_DIR)" = "$shared/candidate-data"
refuse "promoting another version is refused" run promote.sh v9.9.9
because "not a healthy candidate"
check "candidate stop keeps the slot" run candidate-stop.sh
echo original >"$shared/data/tenant.bin"
check "first promotion" run promote.sh v1.0.0-rc.1
check "live slot is blue" test "$(live)" = blue
check "static link follows" test "$(cat "$sim/opt/live")" = blue
refuse "window closed after promotion" test -e "$shared/maintenance"

# Synthetic seed
check "candidate on the other slot" run candidate.sh "$sim/releases/v1.0.0-rc.1"
echo synthetic >"$shared/candidate-data/smoke.bin"
check "seed saved" run candidate-seed.sh
check "next candidate restores the seed" run candidate.sh "$sim/releases/v1.0.0-rc.1"
check "seed content is there" grep -q synthetic "$shared/candidate-data/smoke.bin"

# An unhealthy candidate is deleted; live is untouched
refuse "unhealthy candidate fails" run candidate.sh "$sim/releases/v1.0.0-rc.2"
because "candidate: not healthy"
refuse "failed candidate slot is deleted" test -e "$sim/opt/green"
check "live slot unchanged" test "$(live)" = blue

# Promotion that fails after migrating: rollback restores the data
check "migrating candidate starts" run candidate.sh "$sim/releases/v1.0.0-rc.3"
: >"$sim/opt/green/server/broken"
refuse "failing promotion reports failure" run promote.sh v1.0.0-rc.3
because "rolled back, the previous release is live"
check "rollback restored the data" test "$(data)" = original
check "rollback kept the old slot" test "$(live)" = blue
check "live role back to the old slot" test "$(role live SLOT)" = blue
check "old server running again" test -e "$sim/active/potatoflow-backend.service"
refuse "window closed after rollback" test -e "$shared/maintenance"

# A rollback that cannot succeed leaves the window open
check "candidate again" run candidate.sh "$sim/releases/v1.0.0-rc.3"
: >"$sim/down-live"
refuse "promotion fails when nothing is healthy" run promote.sh v1.0.0-rc.3
because "rollback incomplete"
check "window stays open" test -e "$shared/maintenance"
refuse "no promotion while the window is open" run promote.sh v1.0.0-rc.3
because "maintenance window is already open"
rm -f "$sim/down-live"

# Manual restore is the way out
backup=$(find "$shared/backups" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
backup=${backup##*/}
refuse "restore needs the explicit flag" run restore.sh "$backup"
because "usage: restore.sh"
check "restore succeeds" run restore.sh "$backup" --replace-live-data
check "restored data is the original" test "$(data)" = original
refuse "restore closes the window" test -e "$shared/maintenance"

# A busy weekly job blocks promotion before anything stops
check "candidate for the lock test" run candidate.sh "$sim/releases/v1.0.0-rc.1"
: >"$sim/job-busy"
refuse "promotion waits for the job lock" run promote.sh v1.0.0-rc.1
because "job lock stayed busy"
check "server untouched while the job runs" test -e "$sim/active/potatoflow-backend.service"
rm -f "$sim/job-busy"

# Restore drill
check "drill passes" run restore-drill.sh
check "drill left live data alone" test "$(data)" = original
refuse "drill copy removed" test -e "$shared/drill-data"
: >"$sim/down-drill"
refuse "drill fails when the restored server is unhealthy" run restore-drill.sh
because "not healthy on the restored data"
refuse "failed drill copy removed" test -e "$shared/drill-data"
refuse "failed drill leaves no window" test -e "$shared/maintenance"
rm -f "$sim/down-drill"
damaged=$(find "$shared/backups" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
echo damage >>"$damaged/data/tenant.bin"
refuse "drill rejects a damaged backup" run restore-drill.sh "${damaged##*/}"
because "restore or checksum"
refuse "restore rejects a damaged backup" run restore.sh "${damaged##*/}" --replace-live-data
because "missing or damaged"
check "live data untouched by a damaged backup" test "$(data)" = original

# Old backups are pruned
check "candidate for pruning" run candidate.sh "$sim/releases/v1.0.0-rc.1"
check "promotion prunes" run promote.sh v1.0.0-rc.1
check "three backups kept" test "$(find "$shared/backups" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" -eq 3

# Deleting "the candidate" after a promotion must not delete the previous release
check "delete with no candidate" run candidate-stop.sh --delete
check "both slots still there" test -d "$sim/opt/green/server" -a -d "$sim/opt/blue/server"

# Set-aside data is kept where only root can read
# shellcheck disable=SC2016 # the inner shell expands its own arguments
check "replaced data is set aside" sh -c 'ls "$1" | grep -q "^data-"' sh "$shared/replaced"
# shellcheck disable=SC2016 # the inner shell expands its own arguments
refuse "nothing set aside next to the live data" sh -c 'ls "$1" | grep -q "^data[.]"' sh "$shared"

# Installer, against stand-ins: files laid out, live port for the health check, Singapore time for the job
export POTATOFLOW_SYSTEMD_DIR="$sim/systemd"
mkdir -p "$sim/systemd"
stub uname <<'EOF'
case "$1" in -s) echo Linux ;; -m) echo aarch64 ;; esac
EOF
stub node <<'EOF'
echo v24.0.0
EOF
for name in useradd systemd-analyze; do
  stub "$name" <<'EOF'
exit 0
EOF
done
check "install" run install-deploy.sh
check "health asks the live port" grep -q ':3000/healthz' "$sim/systemd/potatoflow-health.service.d/live-port.conf"
check "gated health check installed" grep -q "maintenance window" "$sim/opt/ops/health-check.sh"
refuse "no weekly timer without a schedule" test -e "$sim/systemd/potatoflow-weekly.timer"
cat >>"$sim/etc/deploy.conf" <<'EOF'
WEEKLY_JOB_ENTRY=weekly.js
WEEKLY_JOB_SCHEDULE="Mon *-*-* 03:00:00"
EOF
check "install again with a weekly job" run install-deploy.sh
check "timer is in Singapore time" grep -q "OnCalendar=Mon .* Asia/Singapore" "$sim/systemd/potatoflow-weekly.timer"
check "live settings name the weekly job" test "$(role live WEEKLY_JOB_ENTRY)" = weekly.js

# Health check
health() { sh "$repo/uptime/health-check.sh"; }
: >"$sim/down-live"
date +%s >"$shared/maintenance"
: >"$sim/systemctl.log"
check "health is paused in a window" health
# shellcheck disable=SC2016 # the inner shell expands its own arguments
check "health says paused" sh -c 'sh "$1" | grep -q paused' sh "$repo/uptime/health-check.sh"
echo 1 >"$shared/maintenance"
refuse "a stale window is a failure" health
refuse "no restart during any window" grep -q restart "$sim/systemctl.log"
rm -f "$shared/maintenance"
: >"$sim/job-busy"
health >/dev/null 2>&1
health >/dev/null 2>&1
health >/dev/null 2>&1
refuse "no restart while the job lock is held" grep -q restart "$sim/systemctl.log"
rm -f "$sim/job-busy"
health >/dev/null 2>&1
check "restart once the lock is free" grep -q "restart potatoflow-backend.service" "$sim/systemctl.log"

echo "simulation: $passed passed, $failed failed"
[ "$failed" -eq 0 ]
