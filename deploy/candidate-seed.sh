#!/bin/sh
# Save the candidate's current data as the synthetic seed that every later candidate starts from. Run once,
# after creating the smoke-test tenant and account on a running candidate (see README.md). Run as root:
#   sudo sh candidate-seed.sh
# Only the candidate's data folder is read: live data can never become the seed. The candidate is left stopped.

set -eu
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=deploy/lib.sh
. "$here/lib.sh"

require_root
load_config
lock_deploy

[ -d "$CANDIDATE_DATA" ] || die "there is no candidate data to save"
stop_unit "$CANDIDATE_UNIT" || die "candidate did not stop"
quiet rm -rf "$CANDIDATE_SEED.new" || die "seed: clean"
quiet cp -a "$CANDIDATE_DATA/." "$CANDIDATE_SEED.new/" || die "seed: copy"
files=$(find "$CANDIDATE_SEED.new" -type f | wc -l | tr -d ' ')
[ "$files" -gt 0 ] || die "seed: the candidate data is empty"
rm -rf "${CANDIDATE_SEED:?}"
quiet mv "$CANDIDATE_SEED.new" "$CANDIDATE_SEED" || die "seed: save"
say "OK      synthetic seed saved ($files files)"
