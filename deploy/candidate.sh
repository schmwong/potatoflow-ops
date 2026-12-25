#!/bin/sh
# Start a release as the candidate, in the idle slot, on synthetic data. Run as root:
#   sudo sh candidate.sh <release-folder>
# The live server is not touched. Needs what lib.sh needs.

set -eu
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=deploy/lib.sh
. "$here/lib.sh"
# shellcheck source=deploy/release.sh
. "$here/release.sh"

if [ "$#" -ne 1 ] || [ ! -d "$1" ]; then die "usage: candidate.sh <release-folder>"; fi
release=$(cd "$1" && pwd)

require_root
load_config
lock_deploy
require_no_maintenance

# Everything is checked before the previous candidate is stopped.
verify_release "$release" || die "candidate: checksum or release files"
check_archive "$SERVER_ARCHIVE" || die "candidate: server archive breaks the contract"
check_archive "$WEB_ARCHIVE" || die "candidate: web archive breaks the contract"
say "OK      release verified"

slot=$(idle_slot)
stop_unit "$CANDIDATE_UNIT" || die "candidate: the previous candidate did not stop"

passed=0
# Contract: on any failure stop and delete the candidate, and keep the live slot.
on_exit() {
  [ "$passed" -eq 1 ] && return 0
  stop_unit "$CANDIDATE_UNIT" || true
  rm -f "$ROOT/candidate"
  remove_slot "$slot" || true
}
trap on_exit EXIT
trap 'exit 1' INT TERM

unpack_slot "$slot" || die "candidate: unpack or expected files"

# Every run starts from the saved synthetic seed, or from nothing when none has been saved yet.
rm -rf "${CANDIDATE_DATA:?}"
quiet mkdir -p "$CANDIDATE_DATA" || die "candidate: data folder"
if [ -d "$CANDIDATE_SEED" ]; then
  quiet cp -a "$CANDIDATE_SEED/." "$CANDIDATE_DATA/" || die "candidate: seed copy"
  say "OK      synthetic seed restored"
else
  say "NOTE    no synthetic seed saved yet, starting with empty data"
fi
quiet chown -R "$CANDIDATE_USER:$CANDIDATE_USER" "$CANDIDATE_DATA" || die "candidate: data owner"
quiet chmod 0700 "$CANDIDATE_DATA" || die "candidate: data mode"

write_role_env candidate "$slot" "$CANDIDATE_PORT" "$CANDIDATE_DATA" || die "candidate: settings"
point_link candidate "$slot" || die "candidate: link"
start_unit "$CANDIDATE_UNIT" || die "candidate: start"
wait_healthy "$CANDIDATE_UNIT" "$CANDIDATE_PORT" || die "candidate: not healthy"

date +%s >"$ROOT/$slot/HEALTHY"
passed=1
say "OK      candidate healthy"
