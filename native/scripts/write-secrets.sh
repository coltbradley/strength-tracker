#!/usr/bin/env bash
# Writes native/Config/Secrets.xcconfig (gitignored) with the PUBLIC Supabase
# URL and anon key the deployed PWA already ships in its bundle. Never the
# service-role key. Override with SUPABASE_URL / SUPABASE_ANON_KEY.
set -euo pipefail
cd "$(dirname "$0")/.."
url="${SUPABASE_URL:-}"; key="${SUPABASE_ANON_KEY:-}"
if [[ -z "$url" || -z "$key" ]]; then
  git fetch -q origin gh-pages --depth=1
  for f in $(git ls-tree -r --full-tree --name-only FETCH_HEAD | grep -E '^assets/.*\.js$'); do
    body=$(git show "FETCH_HEAD:$f")
    [[ -z "$url" ]] && url=$(grep -oE 'https://[a-z0-9]{20}\.supabase\.co' <<<"$body" | head -1 || true)
    [[ -z "$key" ]] && key=$(grep -oE 'eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}|sb_publishable_[A-Za-z0-9_-]+' <<<"$body" | head -1 || true)
  done
fi
[[ -n "$url" && -n "$key" ]] || { echo "could not find the public Supabase URL/anon key" >&2; exit 1; }
# Refuse anything but the anon role: the service-role key must never ship in an app.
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
