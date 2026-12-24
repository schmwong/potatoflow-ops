#!/bin/sh
# Real test pass on a DISPOSABLE Linux arm64 machine with systemd: installs the uptime and deploy scripts, then
# runs candidate, seed, promotion, rollback, health gating, weekly job, restore drill and restore against a
# stand-in server with made-up data. It changes the machine it runs on and does not clean up, so never run it on
# a server you keep:
#   sudo sh deploy/tests/arm64-pass.sh --disposable-machine
# Needs Node 24 as "node" on the system PATH. Prints status words and counts only.

set -u

[ "${1:-}" = --disposable-machine ] || {
  echo "usage: arm64-pass.sh --disposable-machine"
  exit 2
}
[ "$(id -u)" -eq 0 ] || {
  echo "FAILED  run as root"
  exit 1
}
[ "$(uname -s) $(uname -m)" = "Linux aarch64" ] || {
  echo "FAILED  Linux arm64 is required"
  exit 1
}
# A machine that already has the layout may be a real server.
if [ -e /opt/potatoflow ] || [ -e /etc/potatoflow ]; then
  echo "FAILED  this machine already has a PotatoFlow install, refusing"
  exit 1
fi

repo=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d) || exit 1
shared=/opt/potatoflow/shared
scripts=/opt/potatoflow/ops/deploy
passed=0
failed=0
said=''

# Failure output can name paths, so they are masked.
masked() { sed -E 's#(/[A-Za-z0-9_.@-]+)+/?#<path>#g'; }
diagnose() {
  printf '%s\n' "$said" | tail -n 6 | masked
  tail -n 6 "$shared/deploy.log" 2>/dev/null | masked
  for unit in backend candidate drill weekly health; do
    printf '%s: ' "$unit"
    systemctl show "potatoflow-$unit.service" -p ActiveState -p Result -p ExecMainStatus 2>/dev/null | tr '\n' ' '
    echo
  done
}
ok() {
  passed=$((passed + 1))
  echo "PASS    $1"
}
no() {
  failed=$((failed + 1))
  echo "FAIL    $1"
  diagnose
}
check() {
  name=$1
  shift
  if said=$("$@" 2>&1); then ok "$name"; else no "$name"; fi
}
refuse() {
  name=$1
  shift
  if said=$("$@" 2>&1); then no "$name"; else ok "$name"; fi
}
run() {
  script=$1
  shift
  sh "$scripts/$script" "$@"
}
healthy() { curl -sf -o /dev/null --max-time 5 "http://127.0.0.1:$1/healthz"; }
active() { systemctl is-active --quiet "$1"; }
data() { cat "$shared/data/tenant.bin" 2>/dev/null; }
health_thrice() {
  for _ in 1 2 3; do
    systemctl start potatoflow-health.service 2>/dev/null || true
  done
}

# Stand-in server and weekly job --------------------------------------------------------------------------------

mkdir -p "$work/src"
cat >"$work/src/main.js" <<'EOF'
const fs = require("node:fs");
const http = require("node:http");
const path = require("node:path");

const dir = process.env.EXAMPLE_DATA_DIR;
const onLiveData = dir === "/opt/potatoflow/shared/data";
const marked = (name) => fs.existsSync(path.join(__dirname, name));

// What can this process reach? Written where the test can read it.
const reach = (target) => {
  try {
    fs.readdirSync(target);
    return "readable";
  } catch {
    return "blocked";
  }
};
const targets = ["/opt/potatoflow/shared/data", "/opt/potatoflow/shared/backups", "/etc/potatoflow"];
fs.writeFileSync(path.join(dir, "reach.txt"), targets.map(reach).join(" "));

// A release marked "fail-live" passes as a candidate, then changes the data and fails on live data.
if (onLiveData && marked("fail-live")) fs.writeFileSync(path.join(dir, "tenant.bin"), "migrated\n");

const server = http.createServer((req, res) => {
  let good = !(onLiveData && marked("fail-live")) && !fs.existsSync(path.join(dir, "fail-all"));
  try {
    fs.accessSync(dir, fs.constants.W_OK);
  } catch {
    good = false;
  }
  res.writeHead(req.url === "/healthz" && good ? 200 : 503).end();
});
server.listen(Number(process.env.PORT), "127.0.0.1");
process.on("SIGTERM", () => {
  server.close(() => process.exit(0));
  server.closeAllConnections();
});
EOF
cat >"$work/src/weekly.js" <<'EOF'
const fs = require("node:fs");
const path = require("node:path");
fs.writeFileSync(path.join(process.env.EXAMPLE_DATA_DIR, "weekly.txt"), "ran\n");
EOF

# make_release <version> [marker file]
make_release() {
  out="$work/$1"
  mkdir -p "$out/server" "$out/web"
  cp "$work/src/main.js" "$work/src/weekly.js" "$out/server/"
  [ -z "${2:-}" ] || : >"$out/server/$2"
  echo "<p>$1</p>" >"$out/web/200.html"
  : >"$out/web/service-worker.js"
  (cd "$out/server" && tar -czf "../potatoflow-server-$1.tar.gz" .)
  (cd "$out/web" && tar -czf "../potatoflow-web-$1.tar.gz" .)
  rm -rf "$out/server" "$out/web"
  (cd "$out" && sha256sum potatoflow-*.tar.gz >SHA256SUMS)
}
make_release v1.0.0-rc.1
make_release v1.0.0-rc.2 fail-live

# Install -------------------------------------------------------------------------------------------------------

check "uptime install" sh "$repo/uptime/install-uptime.sh"
# The timers are stopped so that each health run below is deliberate.
systemctl disable --now potatoflow-health.timer potatoflow-guard-cpu.timer potatoflow-guard-memory.service >/dev/null 2>&1
check "deploy install writes the config" sh "$repo/deploy/install-deploy.sh"
cat >>/etc/potatoflow/deploy.conf <<'EOF'
LIVE_PORT=3000
CANDIDATE_PORT=3001
DRILL_PORT=3002
SERVER_ENTRY=main.js
DATA_DIR_VARIABLE=EXAMPLE_DATA_DIR
WEEKLY_JOB_ENTRY=weekly.js
WEEKLY_JOB_SCHEDULE="Mon *-*-* 03:00:00"
HEALTH_WAIT_SECONDS=30
LOCK_WAIT_SECONDS=5
EOF
check "deploy install" sh "$repo/deploy/install-deploy.sh"
check "weekly timer is on" active potatoflow-weekly.timer
# 03:00 on Monday in Singapore is 19:00 on Sunday in UTC.
# shellcheck disable=SC2016 # the inner shell expands its own arguments
check "timer time zone" sh -c 'TZ=UTC systemd-analyze calendar "Mon *-*-* 03:00:00 Asia/Singapore" | grep -q "19:00:00 UTC"'

# Candidate and first promotion ---------------------------------------------------------------------------------

check "candidate starts" run candidate.sh "$work/v1.0.0-rc.1"
check "candidate answers" healthy 3001
check "candidate runs as its own user" test "$(systemctl show potatoflow-candidate.service -p User --value)" = potatoflow-candidate
check "candidate cannot reach data, backups or config" grep -qx "blocked blocked blocked" "$shared/candidate-data/reach.txt"
check "candidate stops" run candidate-stop.sh
echo original >"$shared/data/tenant.bin"
check "first promotion" run promote.sh v1.0.0-rc.1
check "live answers" healthy 3000
check "static link points at a slot" test -f /opt/potatoflow/live/web/200.html
check "live cannot reach backups or config" grep -qx "readable blocked blocked" "$shared/data/reach.txt"
refuse "window closed" test -e "$shared/maintenance"

# Synthetic seed ------------------------------------------------------------------------------------------------

check "candidate for the seed" run candidate.sh "$work/v1.0.0-rc.1"
echo synthetic >"$shared/candidate-data/smoke.bin"
chown potatoflow-candidate:potatoflow-candidate "$shared/candidate-data/smoke.bin"
check "seed saved" run candidate-seed.sh
check "candidate restores the seed" run candidate.sh "$work/v1.0.0-rc.1"
check "seed content is there" grep -q synthetic "$shared/candidate-data/smoke.bin"

# Rollback ------------------------------------------------------------------------------------------------------

check "failing release passes as candidate" run candidate.sh "$work/v1.0.0-rc.2"
refuse "its promotion fails" run promote.sh v1.0.0-rc.2
# shellcheck disable=SC2016 # the inner shell expands its own arguments
check "reason is a rollback" sh -c 'printf "%s" "$1" | grep -q "rolled back"' sh "$said"
check "data restored" test "$(data)" = original
check "previous release answers" healthy 3000
refuse "window closed after rollback" test -e "$shared/maintenance"

# Health check gating -------------------------------------------------------------------------------------------

systemctl stop potatoflow-backend.service
check "stop is a clean exit" test "$(systemctl show potatoflow-backend.service -p Result --value)" = success
date +%s >"$shared/maintenance"
health_thrice
refuse "no restart during a window" active potatoflow-backend.service
rm -f "$shared/maintenance"
flock "$shared/job.lock" sleep 60 &
holder=$!
sleep 1
health_thrice
refuse "no restart while the job lock is held" active potatoflow-backend.service
kill "$holder" 2>/dev/null
pkill -f '^sleep 60' 2>/dev/null || true
sleep 1
health_thrice
sleep 2
check "restart once the lock is free" active potatoflow-backend.service

# Weekly job ----------------------------------------------------------------------------------------------------

rm -f "$shared/data/weekly.txt"
check "weekly job starts" systemctl start potatoflow-weekly.service
check "weekly job ran" test -f "$shared/data/weekly.txt"
rm -f "$shared/data/weekly.txt"
flock "$shared/job.lock" sleep 45 &
holder=$!
sleep 1
check "weekly job exits quietly when the lock is busy" systemctl start potatoflow-weekly.service
refuse "it did not run" test -f "$shared/data/weekly.txt"
kill "$holder" 2>/dev/null
pkill -f '^sleep 45' 2>/dev/null || true
sleep 1

# Restore drill and restore -------------------------------------------------------------------------------------

check "restore drill" run restore-drill.sh
check "live answers after the drill" healthy 3000
check "drill left live data alone" test "$(data)" = original
refuse "drill copy removed" test -e "$shared/drill-data"
backup=$(find "$shared/backups" -mindepth 1 -maxdepth 1 -type d | sort | tail -n 1)
backup=${backup##*/}
echo changed >"$shared/data/tenant.bin"
check "restore" run restore.sh "$backup" --replace-live-data
check "restored data" test "$(data)" = original
check "restored server answers" healthy 3000

# Sticky window when the rollback fails -------------------------------------------------------------------------

: >"$shared/data/fail-all"
check "candidate before the failed rollback" run candidate.sh "$work/v1.0.0-rc.1"
refuse "promotion fails when nothing is healthy" run promote.sh v1.0.0-rc.1
check "window stays open" test -e "$shared/maintenance"
refuse "no promotion while it is open" run promote.sh v1.0.0-rc.1
check "restore is the way out" run restore.sh "$backup" --replace-live-data
refuse "window closed by the restore" test -e "$shared/maintenance"
check "live answers again" healthy 3000

echo "arm64 pass: $passed passed, $failed failed"
[ "$failed" -eq 0 ]
