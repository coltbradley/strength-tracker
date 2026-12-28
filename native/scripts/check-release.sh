#!/usr/bin/env bash
# Refuse a Release app that still holds the demo harness (ST-174, audit A-13).
#   scripts/check-release.sh path/to/StrengthApp.app
# archive.sh runs it on every archive. The markers are type names and one long
# literal: Swift stores short strings such as "-demo" inside the code, where
# `strings` cannot see them.
set -euo pipefail
app="${1:?usage: check-release.sh path/to/StrengthApp.app}"
bin="$app/StrengthApp"
[[ -f "$bin" ]] || { echo "no app binary at $bin" >&2; exit 1; }
text=$(strings -a "$bin")
# A name every build has: without it the scan itself is not working.
grep -q CoachView <<<"$text" || { echo "cannot read type names in $bin, so nothing was checked" >&2; exit 1; }
found=0
for marker in demo@example.com DemoReads DemoAckTransport OfflineTransport \
  FixtureCoach FixtureDrafts FixtureProposals FixturePlans FixtureRecords; do
  if grep -q "$marker" <<<"$text"; then echo "demo harness in the Release app: $marker" >&2; found=1; fi
done
[[ $found == 0 ]] || exit 1
echo "no demo harness in $app"
