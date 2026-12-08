#!/bin/bash
# One backup run on the Mac mini (ST-189). launchd calls this daily (install.sh);
# run it by hand for a first copy or a check:
#
#   scripts/backup/run.sh
#
# Settings that are not secret come from a file outside the checkout (the shape
# is scripts/backup/backup.env.example):
#
#   ~/Library/Application Support/strength-tracker/backup.env
#
# The two secrets come from the login Keychain (account $USER), read through a
# pipe, never argv, and passed to node in its environment only:
#
#   strength-tracker-backup-db-url       BACKUP_DB_URL (postgresql://...)
#   strength-tracker-backup-storage-key  BACKUP_STORAGE_KEY (unless BACKUP_STORAGE=skip)
#
# The settings file is parsed, not sourced: only the keys below are read, so a
# line in it can never run a command. Prints backup.mjs's JSON line, never a
# secret.
set -euo pipefail
set +x
umask 077
here="$(cd "$(dirname "$0")" && pwd)"
conf="${STRENGTH_BACKUP_ENV:-$HOME/Library/Application Support/strength-tracker/backup.env}"
security_bin=/usr/bin/security

fail() { printf '{"status":"error","error":"%s"}\n' "$1"; exit 1; }

[ -f "$conf" ] || fail "no settings file at $conf (copy scripts/backup/backup.env.example there)"
# Whoever can write this file chooses where the backup goes and which key it
# is encrypted to: it must be this user's alone.
case "$(uname)" in
  Darwin) owner="$(stat -f %Su "$conf")"; mode="$(stat -f %Lp "$conf")" ;;
  *) owner="$(stat -c %U "$conf")"; mode="$(stat -c %a "$conf")" ;;
esac
[ "$owner" = "$(id -un)" ] || fail "$conf is not owned by $(id -un)"
case "$mode" in *[2367]?|*?[2367]) fail "$conf is writable by others (chmod 600 it)" ;; esac

allowed=" BACKUP_DEST BACKUP_AGE_RECIPIENTS BACKUP_AGE_RECIPIENTS_FILE BACKUP_STORAGE_URL BACKUP_STORAGE PG_BINDIR PG_DOCKER_IMAGE AGE BACKUP_KEEP NODE "
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in ''|'#'*) continue ;; esac
  key="${line%%=*}"
  val="${line#*=}"
  case "$allowed" in *" $key "*) ;; *) fail "unknown setting $key in $conf" ;; esac
  # strip one pair of surrounding quotes; no expansion of any kind
  case "$val" in \"*\") val="${val:1:${#val}-2}" ;; \'*\') val="${val:1:${#val}-2}" ;; esac
  export "$key=$val"
done <"$conf"

account="${USER:-$(id -un)}"
secret() { "$security_bin" find-generic-password -a "$account" -s "$1" -w 2>/dev/null; }
missing() { fail "Keychain item $1 is missing or the login keychain is locked"; }
BACKUP_DB_URL="$(secret strength-tracker-backup-db-url)" || missing strength-tracker-backup-db-url
export BACKUP_DB_URL
if [ "${BACKUP_STORAGE:-}" != "skip" ]; then
  BACKUP_STORAGE_KEY="$(secret strength-tracker-backup-storage-key)" || missing strength-tracker-backup-storage-key
  export BACKUP_STORAGE_KEY
fi

node_bin="${NODE:-$(command -v node || echo /opt/homebrew/bin/node)}"
exec "$node_bin" "$here/backup.mjs"
