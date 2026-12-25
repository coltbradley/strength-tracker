#!/usr/bin/env bash
# Writes native/Config/Secrets.xcconfig (gitignored) with the PUBLIC Supabase
# URL and anon key. Never the service-role key. They come from SUPABASE_URL and
# SUPABASE_ANON_KEY when both are set, otherwise from the GitHub repository
# variables the web deploy also reads (VITE_SUPABASE_URL, VITE_SUPABASE_ANON_KEY),
# which needs a signed-in `gh`. Never from the deployed web app (ST-174).
set -euo pipefail
cd "$(dirname "$0")/.."
url="${SUPABASE_URL:-}"; key="${SUPABASE_ANON_KEY:-}"
if [[ -z "$url" && -z "$key" ]]; then
  url=$(gh variable get VITE_SUPABASE_URL || true)
  key=$(gh variable get VITE_SUPABASE_ANON_KEY || true)
fi
[[ -n "$url" && -n "$key" ]] || { echo "no Supabase URL/anon key: set both SUPABASE_URL and SUPABASE_ANON_KEY, or sign in with gh auth login" >&2; exit 1; }
# Refuse anything but the anon role: the service-role key must never ship in an app.
if [[ "$key" == sb_secret_* ]]; then echo "refusing a secret key" >&2; exit 1; fi
if [[ "$key" == eyJ* ]]; then
  role=$(python3 -c 'import sys,base64,json; p=sys.argv[1].split(".")[1]; p+="="*(-len(p)%4); print(json.loads(base64.urlsafe_b64decode(p)).get("role",""))' "$key")
  [[ "$role" == "anon" ]] || { echo "refusing a key whose role is '$role', not anon" >&2; exit 1; }
fi
# xcconfig treats // as a comment; split the scheme.
host="${url#https://}"
# Crash reporting (ST-159): SENTRY_DSN from the environment, empty = off.
# xcconfig reads // as a comment, so the scheme's slashes are split with $().
dsn="${SENTRY_DSN:-}"
dsn="${dsn/:\/\//:/\$()/}"
cat > Config/Secrets.xcconfig <<CFG
SUPABASE_HOST = $host
SUPABASE_ANON_KEY = $key
SENTRY_DSN = $dsn
CFG
echo "wrote Config/Secrets.xcconfig for $host"
