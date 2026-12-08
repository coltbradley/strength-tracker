#!/usr/bin/env bash
# Register this Mac as the owner's Garmin ingest device (decisions.md 2026-12-07).
#
#   scripts/garmin-mac/register.sh            make a token, store it, switch the connection to the Mac
#   scripts/garmin-mac/register.sh --status   read-only: devices, pull_mode, last sync health
#   scripts/garmin-mac/register.sh --revoke   revoke this Mac's token and give the pull back to the server
#
# Needs `supabase login` (production SQL goes through `supabase db query
# --remote`, as scripts/owner-setup.sh step 6 does) and the Garmin key already
# in the Keychain item strength-tracker-garmin-key (owner-setup step 3).
#
# The token is made here (openssl rand), held in a local variable, written to
# the Keychain through `security -i` on stdin, and only its sha256 reaches
# Supabase. It is never printed, exported, written to a file or put in argv
# (printf is a builtin). One Mac per owner: registering revokes EVERY earlier
# live device of that user (a renamed Mac's old token included), and a token
# expires after a year (ingest_devices.expires_at); register again to rotate.
#
# `supabase login` grants project-admin access to this machine. Once this
# script has run, `supabase logout` on the Mac mini: the hourly pull needs only
# the ingest token, never the CLI.
set -euo pipefail
set +x

PROJECT_REF="idjjdmtgchcpwqmtkoza"
GARMIN_KEY_SERVICE="strength-tracker-garmin-key"
TOKEN_SERVICE="strength-tracker-garmin-ingest-token"
BEARER_SERVICE="strength-tracker-garmin-bearer"
LABEL="$(scutil --get ComputerName 2>/dev/null | LC_ALL=C tr -cd 'A-Za-z0-9 ._-' | cut -c1-60)"
LABEL="${LABEL:-Mac}"

err() { printf '  %s\n' "$*" >&2; }
ok() { printf '  %s\n' "$*"; }

need() { command -v "$1" >/dev/null 2>&1 || { err "$1 is required"; exit 1; }; }
need supabase; need openssl; need shasum; need security

if ! supabase projects list >/dev/null 2>&1; then
  err "The Supabase CLI is not signed in. Run: supabase login"
  exit 1
fi

db_read() { printf '%s\n' "$1" | supabase db query --remote="$PROJECT_REF" --read-only --file /dev/stdin; }
db_write() { # SQL on stdin; output withheld (it can quote the SQL)
  if ! supabase db query --remote="$PROJECT_REF" --yes --file /dev/stdin >/dev/null 2>&1; then
    err "Database write failed ($1). Its output is withheld because it may quote the SQL."
    return 1
  fi
}

default_email="$(git config user.email 2>/dev/null || true)"
read -r -p "  Sign-in email of the Garmin owner [${default_email}]: " email
email="${email:-$default_email}"
if [[ ! $email =~ ^[^\'[:space:]]+@[^\'[:space:]]+$ ]]; then err "That is not an email address."; exit 1; fi

user_sql="(select id from auth.users where lower(email) = lower('$email'))"

case "${1:-}" in
  --status)
    db_read "select d.label, d.created_at, d.last_used_at, d.expires_at, d.revoked_at from ingest_devices d where d.user_id = $user_sql order by d.created_at;"
    db_read "select c.pull_mode, c.enabled, h.pulled_by, h.last_attempt_at, h.last_success_at, h.failing, h.stale, h.last_error
             from integration_credentials c left join v_integration_health h on h.user_id = c.user_id and h.provider = c.provider
             where c.user_id = $user_sql and c.provider = 'garmin';"
    if security find-generic-password -a "$USER" -s "$TOKEN_SERVICE" >/dev/null 2>&1; then ok "Keychain: $TOKEN_SERVICE present"; else ok "Keychain: $TOKEN_SERVICE missing"; fi
    exit 0
    ;;
  --revoke)
    printf '%s\n' \
      "do \$\$ declare u uuid := $user_sql; begin" \
      "  if u is null then raise exception 'no such user'; end if;" \
      "  update ingest_devices set revoked_at = now() where user_id = u and provider = 'garmin' and revoked_at is null;" \
      "  update integration_credentials set pull_mode = 'server' where user_id = u and provider = 'garmin';" \
      "end \$\$;" | db_write "revoke"
    security delete-generic-password -a "$USER" -s "$TOKEN_SERVICE" >/dev/null 2>&1 || true
    security delete-generic-password -a "$USER" -s "$BEARER_SERVICE" >/dev/null 2>&1 || true
    ok "Revoked every Garmin ingest device of this account and set pull_mode back to server."
    ok "Unload the schedule with scripts/garmin-mac/install.sh --uninstall, then run: supabase logout"
    exit 0
    ;;
  "") ;;
  *) err "unknown argument $1"; exit 1 ;;
esac

if ! security find-generic-password -a "$USER" -s "$GARMIN_KEY_SERVICE" >/dev/null 2>&1; then
  err "No Keychain item $GARMIN_KEY_SERVICE: put the Garmin key there first (owner-setup step 3)."
  exit 1
fi

token="stgd_$(openssl rand -hex 32)"
if [[ ! $token =~ ^stgd_[0-9a-f]{64}$ ]]; then token=""; err "openssl did not produce a token."; exit 1; fi
hash="$(printf '%s' "$token" | shasum -a 256 | cut -d' ' -f1)"

# Database first: if it fails, the Keychain keeps whatever worked before.
if ! printf '%s\n' \
  "do \$\$ declare u uuid := $user_sql; begin" \
  "  if u is null then raise exception 'no such user'; end if;" \
  "  if not exists (select 1 from integration_credentials where user_id = u and provider = 'garmin') then" \
  "    raise exception 'no Garmin connection row: run owner-setup step 6 first'; end if;" \
  "  update ingest_devices set revoked_at = now() where user_id = u and provider = 'garmin' and revoked_at is null;" \
  "  insert into ingest_devices (user_id, provider, label, token_sha256) values (u, 'garmin', '$LABEL', '$hash');" \
  "  update integration_credentials set pull_mode = 'mac' where user_id = u and provider = 'garmin';" \
  "end \$\$;" | db_write "register device"; then
  token=""
  exit 1
fi

if ! printf 'add-generic-password -U -a "%s" -s "%s" -w "%s"\n' "$USER" "$TOKEN_SERVICE" "$token" | security -i >/dev/null 2>&1; then
  token=""
  err "Registered in the database but could not write the Keychain item. Run this again (it rotates)."
  exit 1
fi
token=""
ok "Registered '$LABEL' (token in Keychain item $TOKEN_SERVICE, only its hash in Supabase)."
ok "The Garmin connection is now pulled by this Mac; the cloud sweep skips it."
ok "Any earlier device token of this account is revoked. This one expires in a year: register again to rotate."
ok "Next: scripts/garmin-mac/run.sh   (one pull), then scripts/garmin-mac/install.sh (hourly)."
ok "Then run: supabase logout   (the CLI login is project-admin; the pull does not need it)"
