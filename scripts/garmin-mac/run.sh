#!/bin/bash
# Run the Mac Garmin pull with endurance-sync's import map and lockfile and
# the narrowest Deno permissions it needs. launchd calls this hourly and at
# load; run it by hand for a backfill:
#
#   scripts/garmin-mac/run.sh                 one pull
#   scripts/garmin-mac/run.sh backfill        all the history Garmin lists
#
# Prints JSON lines only (counts and errors), never a secret.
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
  --allow-run=/usr/bin/security \
  --allow-env=HOME,USER,STRENGTH_FUNCTION_URL \
  --allow-read="$repo,$HOME/Library/Application Support/strength-tracker" \
  --allow-write="$HOME/Library/Application Support/strength-tracker" \
  "$here/pull.ts" "$@"
