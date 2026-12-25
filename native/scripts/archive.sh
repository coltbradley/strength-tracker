#!/usr/bin/env bash
# Archive a signed Release build and export it for App Store Connect.
#   BUILD_NUMBER=7 scripts/archive.sh          -> build/StrengthApp.xcarchive + build/export/StrengthApp.ipa
#   BUILD_NUMBER=7 scripts/archive.sh upload   -> also uploads to TestFlight
# Signing is Xcode automatic signing (team N95CJYGNM7); -allowProvisioningUpdates
# lets xcodebuild create the distribution certificate and profiles through the
# Apple ID signed in to Xcode. Upload uses that same account, or an App Store
# Connect API key if ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_PATH are set.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f Config/Secrets.xcconfig ]] || ./scripts/write-secrets.sh
xcodegen generate --quiet
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
BUILD_DATE="$(date -u +%F)"  # the app warns before TestFlight's 90 days are up (ST-190)
AUTH=()
if [[ -n "${ASC_KEY_ID:-}" ]]; then
  AUTH=(-authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" -authenticationKeyPath "$ASC_KEY_PATH")
fi
rm -rf build/StrengthApp.xcarchive build/export
xcodebuild -project StrengthApp.xcodeproj -scheme StrengthApp -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/StrengthApp.xcarchive \
  -allowProvisioningUpdates "${AUTH[@]}" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" BUILD_DATE="$BUILD_DATE" archive
APP=build/StrengthApp.xcarchive/Products/Applications/StrengthApp.app
./scripts/check-release.sh "$APP"
[[ "$(plutil -extract BuildDate raw "$APP/Info.plist")" == "$BUILD_DATE" ]] || { echo "the app carries no build date, so it could not warn before it expires" >&2; exit 1; }
DEST=export
[[ "${1:-}" == "upload" ]] && DEST=upload
cat > build/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$DEST</string>
  <key>teamID</key><string>N95CJYGNM7</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><false/>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath build/StrengthApp.xcarchive -exportPath build/export \
  -exportOptionsPlist build/ExportOptions.plist -allowProvisioningUpdates "${AUTH[@]}"
echo "build $BUILD_NUMBER: $DEST done"
