#!/usr/bin/env bash
# Schedule the Mac Garmin pull with launchd (decisions.md 2026-12-07).
#
#   scripts/garmin-mac/install.sh              install or refresh the LaunchAgent
#   scripts/garmin-mac/install.sh --uninstall  remove it
#   scripts/garmin-mac/install.sh --print      print the plist, change nothing
#
# Runs scripts/garmin-mac/run.sh from THIS checkout hourly (at :07) and at
# load. launchd runs a missed calendar interval once when the Mac wakes, which
# is the "at wake" run. Output is appended to
# ~/Library/Logs/strength-tracker/garmin-pull.log (JSON lines; no secrets).
#
# Install from the main checkout, not a worktree that will be removed.
set -euo pipefail
set +x

LABEL="productions.graphite.strength.garmin-pull"
here="$(cd "$(dirname "$0")" && pwd)"
plist="$HOME/Library/LaunchAgents/$LABEL.plist"
logdir="$HOME/Library/Logs/strength-tracker"
domain="gui/$(id -u)"
deno_bin="$(command -v deno || echo /opt/homebrew/bin/deno)"

render() {
  cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$here/run.sh</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>DENO</key><string>$deno_bin</string>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
  </dict>
  <key>StartCalendarInterval</key>
  <dict><key>Minute</key><integer>7</integer></dict>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Background</string>
  <key>LowPriorityIO</key><true/>
  <key>StandardOutPath</key><string>$logdir/garmin-pull.log</string>
  <key>StandardErrorPath</key><string>$logdir/garmin-pull.log</string>
</dict>
</plist>
PLIST
}

case "${1:-}" in
  --print) render; exit 0 ;;
  --uninstall)
    launchctl bootout "$domain/$LABEL" 2>/dev/null || true
    rm -f "$plist"
    echo "  Removed $LABEL."
    exit 0
    ;;
  "") ;;
  *) echo "unknown argument $1" >&2; exit 1 ;;
esac

case "$here" in
  */.claude/worktrees/*) echo "  Refusing: $here is a worktree. Install from the main checkout." >&2; exit 1 ;;
esac
mkdir -p "$logdir" "$(dirname "$plist")"
render >"$plist"
plutil -lint "$plist" >/dev/null
launchctl bootout "$domain/$LABEL" 2>/dev/null || true
launchctl bootstrap "$domain" "$plist"
echo "  Installed $LABEL: hourly at :07 and at load. Log: $logdir/garmin-pull.log"
echo "  Status: launchctl print $domain/$LABEL | grep -E 'state|last exit'"
