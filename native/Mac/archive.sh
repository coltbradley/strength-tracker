#!/usr/bin/env bash
# Archive a signed Release build of the Mac app (ST-168). Two channels:
#
#   BUILD_NUMBER=2 native/Mac/archive.sh
#       Developer ID: signs with the team's "Developer ID Application"
#       certificate already in the login keychain, hardened runtime, secure
#       timestamp. No provisioning profile, no App Store Connect, no account
#       changes. Leaves .build/export/StrengthMac.app and a zip of it, signed
#       but NOT notarized: it runs on this Mac; on another Mac Gatekeeper
#       refuses it until it is notarized.
#
#   BUILD_NUMBER=2 NOTARY_PROFILE=strength-notary native/Mac/archive.sh notarize
#       The same, then notarizes and staples, so it opens on any Mac. Needs a
#       notarytool keychain profile, made once by the owner:
#         xcrun notarytool store-credentials strength-notary \
#           --apple-id <apple id> --team-id N95CJYGNM7   (prompts for an app-specific password)
#
#   BUILD_NUMBER=2 native/Mac/archive.sh testflight
#       TestFlight for Mac (native/README.md recommends it): automatic signing
#       with -allowProvisioningUpdates, which registers the Mac bundle id and
#       its profiles through the Apple ID signed in to Xcode, then uploads to
#       App Store Connect. Needs the Mac app record in App Store Connect and an
#       app icon first (native/README.md, "Distributing the Mac app").
set -euo pipefail
cd "$(dirname "$0")"
TEAM="${TEAM:-N95CJYGNM7}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
MODE="${1:-developer-id}"
xcodegen generate --quiet
rm -rf .build/StrengthMac.xcarchive .build/export
mkdir -p .build

if [[ "$MODE" == "testflight" ]]; then
  xcodebuild -project StrengthMac.xcodeproj -scheme StrengthMac -configuration Release \
    -destination 'generic/platform=macOS' -archivePath .build/StrengthMac.xcarchive \
    -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER" archive
  cat > .build/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
  xcodebuild -exportArchive -archivePath .build/StrengthMac.xcarchive -exportPath .build/export \
    -exportOptionsPlist .build/ExportOptions.plist -allowProvisioningUpdates
  echo "build $BUILD_NUMBER: uploaded to App Store Connect"
  exit 0
fi

xcodebuild -project StrengthMac.xcodeproj -scheme StrengthMac -configuration Release \
  -destination 'generic/platform=macOS' -archivePath .build/StrengthMac.xcarchive \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
  ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS=--timestamp CURRENT_PROJECT_VERSION="$BUILD_NUMBER" archive
cat > .build/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath .build/StrengthMac.xcarchive -exportPath .build/export \
  -exportOptionsPlist .build/ExportOptions.plist
APP=.build/export/StrengthMac.app
codesign --verify --deep --strict --verbose=2 "$APP"
ZIP=".build/export/StrengthMac-$BUILD_NUMBER.zip"
ditto -c -k --keepParent "$APP" "$ZIP"

if [[ "$MODE" == "notarize" ]]; then
  : "${NOTARY_PROFILE:?set NOTARY_PROFILE to a notarytool keychain profile (xcrun notarytool store-credentials)}"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$ZIP" && ditto -c -k --keepParent "$APP" "$ZIP"
  spctl --assess --type execute --verbose=2 "$APP"
fi
echo "build $BUILD_NUMBER: $(pwd)/$ZIP ($MODE)"
