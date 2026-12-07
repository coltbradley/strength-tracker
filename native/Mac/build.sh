#!/usr/bin/env bash
# Build the Mac app from a clean checkout on a Mac with Xcode 16+ and
# XcodeGen (`brew install xcodegen`). Unsigned ("Sign to Run Locally"); no
# Apple account or secrets needed. Also runs the shared packages' tests.
set -euo pipefail
cd "$(dirname "$0")"

(cd ../StrengthCore && swift test)
(cd ../StrengthUI && swift test)

xcodegen generate
xcodebuild -project StrengthMac.xcodeproj -scheme StrengthMac -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build/xcode build
echo "Built: $(pwd)/.build/xcode/Build/Products/Debug/StrengthMac.app"
