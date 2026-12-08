#!/usr/bin/env bash
# Applies the auth config (code-only sign-in email + AgentMail SMTP) to the
# linked Supabase project. Needs SMTP_USER and SMTP_PASS in .env.local:
#   SMTP_USER=<inbox>@agentmail.to   # a DEDICATED inbox for this app
#   SMTP_PASS=<an AgentMail API key, Dashboard -> API Keys>
#
# SMTP_USER is also the From address: AgentMail requires the sender to match the
# inbox it authenticates as. Use an inbox created for this app rather than an
# existing one, so a login code never arrives from a research alias and this
# app's deliverability is its own.
#
# The app is invite-only (ST-169, #93), and this push is the one path from this
# repo that writes the hosted auth config. Before anything is sent it refuses:
#   - a supabase/config.toml that does not pin `[auth] enable_signup = false`,
#     or that sets enable_signup anywhere else (a [remotes.*] override, a dotted
#     or inline key, an env() value);
#   - anonymous sign-ins switched on (they make accounts too);
#   - the Email provider switched off ([auth.email] enabled = false), which
#     stops every sign-in rather than closing sign-up;
#   - a config.json / config.jsonc beside it, which the CLI could read instead;
#   - a Supabase CLI older than 3: 2.x pushed its own default for every key the
#     file leaves out (enable_signup true, enable_confirmations false), 3.x
#     pushes only what the file declares.
# scripts/push-auth-config.test.mjs proves each refusal with a stub CLI.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=supabase/config.toml

# Prints one line per problem; prints nothing when the config keeps sign-up off.
signup_problems() {
  local file=$1
  if [[ ! -f "$file" ]]; then
    echo "$file is missing"
    return
  fi
  local other
  for other in supabase/config.json supabase/config.jsonc; do
    if [[ -e "$other" ]]; then echo "$other exists; keep the config in $file only"; fi
  done
  # POSIX awk (BSD awk, mawk and gawk alike). Fail closed: any line that names
  # enable_signup and is not exactly `enable_signup = false` inside [auth] is a
  # problem, whatever TOML form it takes.
  awk '
    /^[ \t]*(#.*)?$/ { next }
    /^[ \t]*\[/ {
      table = $0
      sub(/#.*/, "", table)
      gsub(/[ \t"]/, "", table)
      gsub(/\[/, "", table)
      gsub(/\]/, "", table)
      next
    }
    /enable_signup/ {
      if (table == "auth" && $0 ~ /^[ \t]*enable_signup[ \t]*=[ \t]*false[ \t]*(#.*)?$/) pinned++
      else printf "line %d sets enable_signup outside [auth] or to something other than false: %s\n", NR, $0
      next
    }
    /enable_anonymous_sign_ins/ && $0 !~ /^[ \t]*enable_anonymous_sign_ins[ \t]*=[ \t]*false[ \t]*(#.*)?$/ {
      printf "line %d: anonymous sign-ins make accounts; keep enable_anonymous_sign_ins false: %s\n", NR, $0
      next
    }
    ((table == "auth.email" || table ~ /\.auth\.email$/) && $0 ~ /^[ \t]*enabled[ \t]*=/ || $0 ~ /email\.enabled[ \t]*=/) && $0 !~ /=[ \t]*true[ \t]*(#.*)?$/ {
      printf "line %d turns the Email provider off, which stops every sign-in: %s\n", NR, $0
      next
    }
    END {
      if (pinned != 1) print "[auth] must set enable_signup = false exactly once (found " pinned + 0 ")"
    }
  ' "$file"
}

problems=$(signup_problems "$CONFIG")
if [[ -n "$problems" ]]; then
  echo "refusing to push: this could re-open sign-up on the hosted project (#93)" >&2
  printf '  %s\n' "$problems" >&2
  exit 1
fi

cli_version=$(supabase --version 2>/dev/null | head -n 1 || true)
if [[ ! "$cli_version" =~ ^v?([0-9]+)\. ]] || (( BASH_REMATCH[1] < 3 )); then
  echo "refusing to push: Supabase CLI 3 or later required (found '${cli_version:-none}');" >&2
  echo "  2.x pushes its defaults for every key config.toml leaves out" >&2
  exit 1
fi

if [[ ! -f .env.local ]]; then
  echo "missing .env.local (see comment at the top of this script)" >&2
  exit 1
fi
set -a
# shellcheck disable=SC1091 # gitignored, created by the owner
source .env.local
set +a
: "${SMTP_USER:?add SMTP_USER to .env.local}"
: "${SMTP_PASS:?add SMTP_PASS to .env.local}"
exec supabase config push --yes
