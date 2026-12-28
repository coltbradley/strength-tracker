#!/usr/bin/env bash
# Generate the project and build/test from the CLI.
#   scripts/build.sh            build for the simulator
#   scripts/build.sh test       package tests + XCUITest smoke on a simulator
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f Config/Secrets.xcconfig ]] || ./scripts/write-secrets.sh
xcodegen generate --quiet
SIM="${SIM:-iPhone 17}"
case "${1:-build}" in
  build)
    xcodebuild -project StrengthApp.xcodeproj -scheme StrengthApp -destination "platform=iOS Simulator,name=$SIM" \
      -derivedDataPath build/DerivedData build | xcbeautify 2>/dev/null || true ;;
  test)
    (cd Packages && swift test)
    xcodebuild -project StrengthApp.xcodeproj -scheme StrengthApp -destination "platform=iOS Simulator,name=$SIM" \
      -derivedDataPath build/DerivedData test ;;
esac
