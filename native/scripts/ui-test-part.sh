#!/usr/bin/env bash
# One part of the iPhone app's UI tests, for a run split over several machines:
#   native/scripts/ui-test-part.sh 1 4     the first of four parts
# Prints one -only-testing argument a line. The tests are read from the sources,
# every fourth one to each part, so a new test is always in exactly one of them.
set -euo pipefail
part=$1 parts=$2
dir="$(cd "$(dirname "$0")/.." && pwd)/UITests"
all=$(awk '
  match($0, /class [A-Za-z0-9_]+ *: *XCTestCase/) { split(substr($0, RSTART + 6), c, /[ :]/); name = c[1] }
  /^[ \t]*(@MainActor[ \t]+)?func test[A-Za-z0-9_]*\(\)/ { t = $0; sub(/.*func /, "", t); sub(/\(.*/, "", t); print "StrengthAppUITests/" name "/" t }
' "$dir"/*.swift)
written=$(grep -hE 'func test' "$dir"/*.swift | wc -l | tr -d ' ')
found=$(printf '%s\n' "$all" | sort -u | grep -c .)
if ((found == 0 || found != written)); then
  echo "ui-test-part: $found tests listed, $written written" >&2
  exit 1
fi
printf '%s\n' "$all" | awk -v part="$part" -v parts="$parts" '(NR - 1) % parts == part - 1 { print "-only-testing:" $0 }'
