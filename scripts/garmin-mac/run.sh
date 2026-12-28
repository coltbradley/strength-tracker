#!/bin/bash
# Run the Mac Garmin pull with endurance-sync's import map and lockfile and
# the narrowest Deno permissions it needs. launchd calls this hourly and at
# load; run it by hand for a backfill:
#
#   scripts/garmin-mac/run.sh                 one pull
#   scripts/garmin-mac/run.sh --force         one pull, even with a key Garmin
#                                             rejected or before its Retry-After
#   scripts/garmin-mac/run.sh backfill        all the history Garmin lists
#   scripts/garmin-mac/run.sh routes          GPS routes for held activities (ST-178)
#   scripts/garmin-mac/run.sh fields          which fitness fields Garmin gives this key (names, never values)
#
# Prints JSON lines only (counts and errors), never a secret. Under launchd
# they go to ~/Library/Logs/strength-tracker/garmin-pull.log; by hand, to the
# terminal. A run that finds another one holding the lock prints one
# "skipped" line and exits 0 (lock.ts).
#
# /bin/ps and the hostname are for the lock: ps tells a live lock holder from
# a dead one by PID (Deno.kill(pid, 0) needs unrestricted --allow-run), and
# the hostname is written into the lock.
set -euo pipefail
set +x
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
fn="$repo/supabase/functions/endurance-sync"
deno="${DENO:-$(command -v deno || echo /opt/homebrew/bin/deno)}"
host="${STRENGTH_FUNCTION_URL:-https://idjjdmtgchcpwqmtkoza.supabase.co/functions/v1/endurance-sync}"
host="${host#*://}"; host="${host%%/*}"
exec "$deno" run \
  --config "$fn/deno.json" --lock "$fn/deno.lock" \
  --allow-net="personal.connectapi.garmin.com,$host" \
  --allow-run=/usr/bin/security,/bin/ps \
  --allow-sys=hostname \
  --allow-env=HOME,USER,STRENGTH_FUNCTION_URL \
  --allow-read="$HOME/Library/Application Support/strength-tracker" \
  --allow-write="$HOME/Library/Application Support/strength-tracker" \
  "$here/pull.ts" "$@"
