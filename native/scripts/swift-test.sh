#!/usr/bin/env bash
# Run `swift test` in one native package, as CI does (.github/workflows/swift.yml).
#
#   native/scripts/swift-test.sh native/StrengthCore
#
# Retries ONCE, and only for the Swift Testing macro-plugin flake (audit A-18:
# "external macro implementation type 'TestingMacros...' could not be found",
# seen intermittently on 3 of 5 runs with a Command Line Tools toolchain). That
# failure happens while compiling the test target, before any test runs, so a
# retry cannot hide a failing test. Any other failure exits with swift's status
# straight away.
set -uo pipefail

pkg="${1:?usage: native/scripts/swift-test.sh <package-dir>}"
log="$(mktemp)"
trap 'rm -f "$log"' EXIT

run() {
  (cd "$pkg" && swift test) 2>&1 | tee "$log"
  return "${PIPESTATUS[0]}"
}

run && exit 0
status=$?

if grep -Eq "external macro implementation type 'TestingMacros\.[A-Za-z]+' could not be found" "$log"; then
  msg="swift test in $pkg hit the TestingMacros plugin flake (audit A-18); retrying once"
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::warning::$msg"; else echo "$msg" >&2; fi
  run
  exit $?
fi

exit "$status"
