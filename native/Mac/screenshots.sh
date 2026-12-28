#!/bin/bash
# Opens the built Mac app on its made-up data, once per pane, and takes a
# picture of the screen. An app that has died by then fails; a picture that
# cannot be taken does not.
# Usage: screenshots.sh <path to StrengthMac.app> <folder>
set -euo pipefail
# By its name: a debug build has runnable libraries beside it.
binary="$1/Contents/MacOS/$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$1/Contents/Info.plist")"
mkdir -p "$2"
for pane in today program record trends runs season; do
  "$binary" -sample-data YES -pane "$pane" -ApplePersistenceIgnoreState YES >"$2/$pane.log" 2>&1 &
  app=$!
  sleep 9
  if ! kill -0 "$app" 2>/dev/null; then
    echo "::error::the Mac app stopped on its $pane pane"
    tail -40 "$2/$pane.log"
    exit 1
  fi
  osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $app) to true" 2>/dev/null || true
  sleep 1
  screencapture -x "$2/$pane.png" || echo "::warning::no picture of $pane"
  kill "$app"
  wait "$app" 2>/dev/null || true
done
