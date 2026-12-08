#!/usr/bin/env bash
# Schedule the database backup on the Mac mini with launchd (ST-189; the
# choice of launchd over a GitHub Actions schedule is in docs/decisions.md).
#
#   scripts/backup/install.sh              install or refresh the LaunchAgent
#   scripts/backup/install.sh --uninstall  remove it (backups already taken stay)
#   scripts/backup/install.sh --print      print the plist, change nothing
#
# Runs scripts/backup/run.sh from THIS checkout daily at 03:41 local time.
# launchd runs a missed calendar interval once when the Mac wakes, so a night
# the Mac slept through is caught up in the morning. Output is appended to
# ~/Library/Logs/strength-tracker/backup.log (JSON lines; no secrets).
#
# Install from the main checkout, not a worktree that will be removed.
# Before installing: scripts/backup/README.md, "Set up the Mac mini".
set -euo pipefail
set +x

LABEL="productions.graphite.strength.backup"
here="$(cd "$(dirname "$0")" && pwd)"
plist="$HOME/Library/LaunchAgents/$LABEL.plist"
logdir="$HOME/Library/Logs/strength-tracker"
conf="$HOME/Library/Application Support/strength-tracker/backup.env"
domain="gui/$(id -u)"
node_bin="$(command -v node || echo /opt/homebrew/bin/node)"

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
    <key>NODE</key><string>$node_bin</string>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
  </dict>
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>3</integer><key>Minute</key><integer>41</integer></dict>
  <key>RunAtLoad</key><false/>
  <key>ProcessType</key><string>Background</string>
  <key>LowPriorityIO</key><true/>
  <key>StandardOutPath</key><string>$logdir/backup.log</string>
  <key>StandardErrorPath</key><string>$logdir/backup.log</string>
</dict>
</plist>
PLIST
}

case "${1:-}" in
  --print) render; exit 0 ;;
  --uninstall)
    launchctl bootout "$domain/$LABEL" 2>/dev/null || true
    rm -f "$plist"
    echo "  Removed $LABEL. Backups already taken are untouched."
    exit 0
    ;;
  "") ;;
  *) echo "unknown argument $1" >&2; exit 1 ;;
esac

case "$here" in
  */.claude/worktrees/*|*/.worktrees/*) echo "  Refusing: $here is a worktree. Install from the main checkout." >&2; exit 1 ;;
esac
[ -f "$conf" ] || { echo "  Refusing: no $conf yet (scripts/backup/README.md, step 4)." >&2; exit 1; }
command -v age >/dev/null || { echo "  Refusing: age is not installed (brew install age)." >&2; exit 1; }
mkdir -p "$logdir" "$(dirname "$plist")"
render >"$plist"
plutil -lint "$plist" >/dev/null
launchctl bootout "$domain/$LABEL" 2>/dev/null || true
launchctl bootstrap "$domain" "$plist"
echo "  Installed $LABEL: daily at 03:41 and once on wake for a missed night. Log: $logdir/backup.log"
echo "  First copy now: $here/run.sh"
echo "  Status: launchctl print $domain/$LABEL | grep -E 'state|last exit'"
