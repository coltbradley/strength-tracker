#!/usr/bin/env bash
# The owner's one-time setup as one command (docs/roadmaps/2026-12-06-setup-checklist.md).
#
#   scripts/owner-setup.sh               walk every step, asking before each
#   scripts/owner-setup.sh --step 3      run one step
#   scripts/owner-setup.sh --dry-run     print what each step would do, change nothing
#   scripts/owner-setup.sh --status      report what is already done, change nothing
#   scripts/owner-setup.sh --step 6 --rotate   also replace the Garmin sweep secret
#
# It automates what a script can and stops only where a human must click. Every
# step is skippable and re-runnable: a step that is already done says so.
#
# Secrets: a secret only ever moves clipboard -> pipe -> destination. It is never
# put in a shell variable, echoed, logged, written to disk or typed at a prompt
# (so it never reaches shell history), and the clipboard is cleared afterwards,
# including when the script is interrupted. A secret this script puts on the
# clipboard is marked concealed and kept off other devices (copy_secret).
# Checks on a secret's shape read the clipboard through a pipe and print only
# pass or fail.
#
# The one exception is step 6, which MAKES a secret rather than moving one: the
# Garmin sweep secret is generated INSIDE Postgres by the statement that stores
# it in Vault, so it is never in SQL text (pg_stat_statements, a logged
# statement). That statement's result hands it back once; it is held in a
# local variable only and piped to `supabase secrets set` (printf is a
# builtin, so it is never in an argument list). It is never printed, exported
# or written to a file.
#
# macOS only (open, pbcopy, pbpaste, osascript, security). Written for the bash 3.2 that
# ships with macOS as well as a newer Homebrew bash.
#
# shellcheck disable=SC2329 # step_N is called by name from run_step
set -euo pipefail
set +x # never trace: a traced pipeline would print what it carries

REPO="coltbradley/strength-tracker"
PROJECT_REF="idjjdmtgchcpwqmtkoza"
PAGES_BUILD_JSON="https://coltbradley.github.io/strength-tracker/build.json"
DASH="https://supabase.com/dashboard"
VAULT_URL="$DASH/project/$PROJECT_REF/integrations/vault/secrets"
FUNCTION_SECRETS_URL="$DASH/project/$PROJECT_REF/functions/secrets"
DB_SETTINGS_URL="$DASH/project/$PROJECT_REF/database/settings"
TOKENS_URL="$DASH/account/tokens"
GARMIN_KEYCHAIN_SERVICE="strength-tracker-garmin-key"
GARMIN_KEY_LENGTH=133
APPLE_TEAM="N95CJYGNM7"
APPLE_BUNDLE="productions.graphite.strength"
APPLE_GROUP="group.productions.graphite.strength"

STEP_TITLES=(
  ""
  "Supabase deploy token and deploy (ST-2)"
  "Retire intervals.icu (ST-102)"
  "Garmin key into Supabase Vault (ST-94)"
  "Protect main (ST-66)"
  "Apple app ID, App Store Connect and APNs key (ST-86, optional)"
  "Connect Garmin: sweep secret, project URL, connection row (ST-96)"
)
LAST_STEP=6
GARMIN_VAULT_SECRET="garmin_personal_api_key"
SWEEP_VAULT_NAME="endurance_sweep_secret"
SWEEP_FN_SECRET="ENDURANCE_SWEEP_SECRET"

DRY_RUN=0
MODE=walk
ONLY_STEP=""
ROTATE=0
CLIPBOARD_HOLDS_SECRET=0

cd "$(dirname "$0")/.."

# ---------------------------------------------------------------- output ----

if [[ -t 1 ]]; then
  BOLD=$'\033[1m'; DIM=$'\033[2m'; RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; RESET=$'\033[0m'
else
  BOLD=""; DIM=""; RED=""; GREEN=""; YELLOW=""; RESET=""
fi

say() { printf '%s\n' "$*"; }
info() { printf '  %s\n' "$*"; }
ok() { printf '  %s%s%s\n' "$GREEN" "$*" "$RESET"; }
warn() { printf '  %s%s%s\n' "$YELLOW" "$*" "$RESET"; }
err() { printf '  %s%s%s\n' "$RED" "$*" "$RESET" >&2; }
dry() { printf '  %s[dry-run] %s%s\n' "$DIM" "$*" "$RESET"; }

usage() {
  sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
}

# ---------------------------------------------------------- interaction ----

# Reads from the terminal, not stdin, so nothing piped into the script can
# answer a question for the owner. In a dry run every question takes its
# default so the whole walkthrough prints without anyone at the keyboard.
ask() { # ask "question" default(y|n) -> 0 for yes
  local q=$1 def=$2 hint reply
  if [[ $def == y ]]; then hint="[Y/n]"; else hint="[y/N]"; fi
  if ((DRY_RUN)); then
    dry "ask: $q $hint -> ${def}"
    [[ $def == y ]]
    return
  fi
  read -r -p "  $q $hint " reply </dev/tty || reply=""
  reply=${reply:-$def}
  case $reply in [yY]*) return 0 ;; *) return 1 ;; esac
}

pause() { # pause "what to do before pressing Enter"
  if ((DRY_RUN)); then
    dry "wait for Enter: $1"
    return 0
  fi
  read -r -p "  $1 Press Enter when done. " _ </dev/tty || true
}

prompt_line() { # prompt_line "question" -> answer on stdout (never use for secrets)
  local answer
  read -r -p "  $1 " answer </dev/tty || answer=""
  printf '%s' "$answer"
}

open_url() {
  if ((DRY_RUN)); then
    dry "open $1"
  else
    info "Opening $1"
    open "$1"
  fi
}

# ------------------------------------------------------------ clipboard ----

clear_clipboard() {
  if ((DRY_RUN)); then
    dry "clear the clipboard"
  else
    pbcopy </dev/null
  fi
  CLIPBOARD_HOLDS_SECRET=0
}

on_exit() {
  if ((CLIPBOARD_HOLDS_SECRET && !DRY_RUN)); then
    pbcopy </dev/null || true
    printf '\n  Clipboard cleared.\n' >&2
  fi
}
trap on_exit EXIT
trap 'exit 130' INT TERM

# What copy_secret runs (JavaScript for Automation, stock macOS: no Xcode, no
# Swift). It reads the value from stdin, so the value is never in argv.
# shellcheck disable=SC2016 # $ is the JXA ObjC bridge, not a shell expansion
COPY_SECRET_JXA='ObjC.import("AppKit");
const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
const text = $.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding);
const pb = $.NSPasteboard.generalPasteboard;
pb.prepareForNewContentsWithOptions($.NSPasteboardContentsCurrentHostOnly);
if (text.isNil() ||
    !pb.setStringForType(text, "public.utf8-plain-text") ||
    !pb.setStringForType($(""), "org.nspasteboard.ConcealedType") ||
    !pb.setStringForType($(""), "org.nspasteboard.TransientType")) {
  throw new Error("could not write the clipboard");
}
"";'

# copy_secret < value: put a SECRET on the clipboard (pbcopy is for anything
# else). The entry is marked org.nspasteboard.ConcealedType and TransientType,
# the nspasteboard.org markers password managers set, so clipboard managers
# and history tools that honour them neither show nor keep it; and it is
# current-host-only, so Universal Clipboard does not carry it to the owner's
# other devices. Paste (Cmd-V) and pbpaste read it as usual.
copy_secret() {
  /usr/bin/osascript -l JavaScript -e "$COPY_SECRET_JXA" >/dev/null
}

clipboard_matches() { # clipboard_matches ERE -> 0 if the whole clipboard matches
  pbpaste | tr -d '\r\n' | grep -Eq "$1"
}

clipboard_length() {
  pbpaste | wc -c | tr -d ' '
}

# --------------------------------------------------------------- github ----

need() {
  local missing=0 tool
  for tool in "$@"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      err "missing: $tool"
      missing=1
    fi
  done
  return $missing
}

gh_ready() {
  if ! gh auth status >/dev/null 2>&1; then
    err "gh is not signed in. Run: gh auth login"
    return 1
  fi
}

main_sha() {
  git ls-remote origin refs/heads/main 2>/dev/null | cut -f1
}

served_sha() {
  curl -fsS --max-time 15 "$PAGES_BUILD_JSON?owner-setup=$(date +%s)" 2>/dev/null | jq -r '.sha // empty' 2>/dev/null || true
}

latest_deploy_id() {
  gh run list --repo "$REPO" --workflow deploy.yml --limit 1 --json databaseId -q '.[0].databaseId // empty' 2>/dev/null || true
}

failed_steps() { # failed_steps RUN_ID -> one "job / step" per line
  # shellcheck disable=SC2016 # $j is a jq variable
  gh run view "$1" --repo "$REPO" --json jobs \
    -q '.jobs[] | select(.conclusion=="failure") | .name as $j | .steps[] | select(.conclusion=="failure") | "\($j) / \(.name)"' 2>/dev/null || true
}

ruleset_id() { # prints the id if present; fails if the list could not be read
  local ids
  ids=$(gh api "repos/$REPO/rulesets" --jq '.[] | select(.name=="Protect main") | .id' 2>/dev/null) || return 1
  printf '%s' "${ids%%$'\n'*}"
}

# ================================================================ steps ======
# Each step returns 0 done, 1 failed, 2 skipped.

save_secret_from_clipboard() { # save_secret_from_clipboard NAME
  if ((DRY_RUN)); then
    dry "pbpaste | gh secret set $1 --repo $REPO"
    clear_clipboard
    return 0
  fi
  if pbpaste | tr -d '\r\n' | gh secret set "$1" --repo "$REPO" >/dev/null; then
    clear_clipboard
    # Prove it landed: GitHub must now report an update time within 5 minutes.
    local updated now age
    updated=$(gh secret list --repo "$REPO" --json name,updatedAt -q ".[] | select(.name==\"$1\") | .updatedAt" 2>/dev/null || true)
    now=$(date -u +%s)
    age=$(( now - $(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "${updated:-1970-01-01T00:00:00Z}" +%s 2>/dev/null || echo 0) ))
    if [[ -z $updated ]] || ((age > 300)); then
      err "GitHub still reports $1 as updated at ${updated:-never}; the save did not take."
      return 1
    fi
    ok "Saved $1 (GitHub shows it updated at $updated) and cleared the clipboard."
  else
    clear_clipboard
    err "gh secret set $1 failed. The clipboard has been cleared."
    return 1
  fi
}

copy_supabase_token() {
  open_url "$TOKENS_URL"
  info "Click 'Generate new token', name it github-deploy-$(date +%Y-%m), and copy it."
  info "Do not paste it anywhere: this script reads it from the clipboard."
  local tries=0
  while :; do
    pause "Copy the new token."
    CLIPBOARD_HOLDS_SECRET=1
    if ((DRY_RUN)); then
      dry "check the clipboard looks like a Supabase token (sbp_...)"
      return 0
    fi
    if clipboard_matches '^sbp_[A-Za-z0-9_]{20,}$'; then
      ok "Clipboard holds something shaped like a Supabase token."
      return 0
    fi
    clear_clipboard
    tries=$((tries + 1))
    warn "The clipboard does not look like a Supabase token (it should start with sbp_). Cleared it."
    if ((tries >= 3)) || ! ask "Try copying it again?" y; then
      return 1
    fi
  done
}

copy_db_password() {
  open_url "$DB_SETTINGS_URL"
  info "Under 'Database password' click 'Reset database password', generate one and copy it."
  pause "Copy the new database password."
  CLIPBOARD_HOLDS_SECRET=1
  if ((DRY_RUN)); then
    dry "check the clipboard is a single non-empty line"
    return 0
  fi
  if ! clipboard_matches '^[^[:space:]]{8,}$'; then
    clear_clipboard
    err "The clipboard does not look like a password (empty, short or has spaces). Cleared it."
    return 1
  fi
}

run_deploy() { # run_deploy -> 0 pass, 1 other failure, 3 failed at the database step
  if ((DRY_RUN)); then
    dry "gh workflow run deploy.yml --repo $REPO --ref main"
    dry "wait for the new run to appear, then gh run watch <id> --exit-status"
    dry "on failure: read the error text; invalid token -> stop; password auth failure -> offer the password reset"
    return 0
  fi
  local before id="" waited=0
  before=$(latest_deploy_id)
  if ! gh workflow run deploy.yml --repo "$REPO" --ref main; then
    err "Could not start the deploy workflow."
    return 1
  fi
  info "Waiting for the run to start..."
  while ((waited < 90)); do
    sleep 3
    waited=$((waited + 3))
    id=$(latest_deploy_id)
    if [[ -n $id && $id != "$before" ]]; then break; fi
    id=""
  done
  if [[ -z $id ]]; then
    err "No new deploy run appeared after 90 s. Check https://github.com/$REPO/actions"
    return 1
  fi
  info "Run $id: https://github.com/$REPO/actions/runs/$id"
  if gh run watch "$id" --repo "$REPO" --exit-status --interval 10; then
    ok "Deploy run $id passed."
    return 0
  fi
  local failed
  failed=$(failed_steps "$id")
  err "Deploy run $id failed at:"
  printf '    %s\n' "${failed:-(could not read the failed step)}" >&2
  # Diagnose from the error text, not the step name: `supabase link` fails on a
  # bad access token and on a bad database password alike.
  local log
  log=$(gh run view "$id" --repo "$REPO" --log-failed 2>/dev/null || true)
  if printf '%s' "$log" | grep -qi 'invalid access token'; then
    return 4
  fi
  if printf '%s' "$log" | grep -qiE 'password authentication failed|SASL|invalid password'; then
    return 3
  fi
  return 1
}

check_served_build() {
  if ((DRY_RUN)); then
    dry "fetch $PAGES_BUILD_JSON and compare .sha with origin/main"
    return 0
  fi
  local want got attempt
  want=$(main_sha)
  if [[ -z $want ]]; then
    want=$(git rev-parse origin/main 2>/dev/null || true)
  fi
  for attempt in 1 2 3 4 5 6 7 8; do
    got=$(served_sha)
    if [[ -n $want && $got == "$want" ]]; then
      ok "build.json names main ($want)."
      return 0
    fi
    ((attempt < 8)) && sleep 15
  done
  err "build.json names ${got:-nothing}, main is ${want:-unknown}."
  return 1
}

step_1() {
  need gh jq pbcopy pbpaste open curl git || return 1
  ((DRY_RUN)) || gh_ready || return 1

  if ask "Generate and save a new SUPABASE_ACCESS_TOKEN? (No = keep the current one and just deploy)" y; then
    copy_supabase_token || return 1
    save_secret_from_clipboard SUPABASE_ACCESS_TOKEN || return 1
  fi

  local rc password_resets=0
  while :; do
    rc=0
    run_deploy || rc=$?
    ((rc == 0)) && break
    if ((rc == 4)); then
      err "Supabase says the access token is invalid. The database password is not the problem."
      info "Re-run: scripts/owner-setup.sh --step 1, generate a NEW token, copy the whole sbp_... value."
      return 1
    fi
    if ((rc == 3 && password_resets == 0)); then
      warn "Supabase rejected the database password. SUPABASE_DB_PASSWORD (from 2026-09-12) is stale."
      if ask "Reset the database password and save it as SUPABASE_DB_PASSWORD?" y; then
        password_resets=1
        copy_db_password || return 1
        save_secret_from_clipboard SUPABASE_DB_PASSWORD || return 1
        info "Re-running the deploy."
        continue
      fi
    fi
    return 1
  done

  check_served_build || return 1
  info "Tell the agent: \"deploy ran\"."
}

step_2() {
  # ST-102 closed 2026-12-07: the owner chose not to keep intervals.icu history,
  # and production stores no intervals.icu credential (integration_credentials
  # is empty), so nothing has to happen here before the 2026-12-31 terms change.
  ok "Nothing to do: intervals.icu is retired (ST-102 closed). No export, no stored key."
  info "Optional: revoke the key at https://intervals.icu/settings (Developer Settings)"
  info "only if your separate intervals-icu-mcp server no longer needs it."
  return 0
}

step_3() {
  need security osascript pbcopy pbpaste open || return 1
  if ((DRY_RUN)); then
    dry "security find-generic-password -a \"\$USER\" -s $GARMIN_KEYCHAIN_SERVICE -w | tr -d '\\n' | copy_secret   (concealed)"
    dry "check the clipboard is $GARMIN_KEY_LENGTH characters"
  else
    if ! security find-generic-password -a "$USER" -s "$GARMIN_KEYCHAIN_SERVICE" >/dev/null 2>&1; then
      err "No Keychain item with service $GARMIN_KEYCHAIN_SERVICE for account $USER."
      return 1
    fi
    CLIPBOARD_HOLDS_SECRET=1
    if ! security find-generic-password -a "$USER" -s "$GARMIN_KEYCHAIN_SERVICE" -w | tr -d '\n' | copy_secret; then
      clear_clipboard
      err "Could not read the key from the Keychain."
      return 1
    fi
    local len
    len=$(clipboard_length)
    if [[ $len != "$GARMIN_KEY_LENGTH" ]]; then
      clear_clipboard
      err "The Keychain value is $len characters, expected $GARMIN_KEY_LENGTH. Cleared the clipboard."
      return 1
    fi
    ok "Garmin key is on the clipboard ($len characters)."
  fi
  open_url "$VAULT_URL"
  info "Click 'Add new secret':"
  info "  name         garmin_personal_api_key"
  info "  secret       paste (Cmd-V). Do not type it."
  info "  description  Garmin Personal API key, owner, expires <date shown in Garmin>"
  pause "Save the secret in Vault."
  clear_clipboard
  ok "Clipboard cleared."
  info "Tell the agent: \"garmin key in vault\"."
}

step_4() {
  need gh jq || return 1
  local file=.github/rulesets/main.json body existing
  [[ -f $file ]] || { err "missing $file"; return 1; }
  body=$(jq 'del(.rules[] | select(.type=="required_status_checks"))' "$file")
  info "Ruleset rules to apply: $(printf '%s' "$body" | jq -r '[.rules[].type] | join(", ")')"
  if ((DRY_RUN)); then
    dry "gh api repos/$REPO/rulesets: skip if a ruleset named 'Protect main' exists"
    dry "jq 'del(.rules[] | select(.type==\"required_status_checks\"))' $file | gh api -X POST repos/$REPO/rulesets --input -"
    return 0
  fi
  gh_ready || return 1
  if ! existing=$(ruleset_id); then
    err "Could not list the repository's rulesets (need admin on $REPO)."
    return 1
  fi
  if [[ -n $existing ]]; then
    ok "'Protect main' already exists (ruleset $existing). Nothing to do."
    return 0
  fi
  local id
  if id=$(printf '%s' "$body" | gh api -X POST "repos/$REPO/rulesets" --input - --jq '.id'); then
    ok "Applied 'Protect main' (ruleset $id): PRs required, no force-push, no deletion."
    return 0
  fi
  err "Applying the ruleset failed."
  return 1
}

find_p8() {
  local found=() f
  for f in "$HOME"/Downloads/AuthKey_*.p8; do
    [[ -f $f ]] && found+=("$f")
  done
  if ((${#found[@]} == 1)); then
    printf '%s' "${found[0]}"
  fi
}

step_5() {
  need open osascript pbcopy || return 1
  info "Team $APPLE_TEAM. Its signing certificates are already on the Mac mini."

  open_url "https://developer.apple.com/account/resources/identifiers/list"
  info "+ -> App IDs -> App. Bundle ID $APPLE_BUNDLE."
  info "Enable HealthKit, Push Notifications and App Groups."
  info "Then add App Group $APPLE_GROUP."
  pause "Register the app ID and the App Group."

  open_url "https://appstoreconnect.apple.com/apps"
  info "Apps -> + -> New App. Platforms iOS and macOS, bundle ID $APPLE_BUNDLE, SKU strength-tracker."
  pause "Create the App Store Connect record."

  open_url "https://developer.apple.com/account/resources/authkeys/list"
  info "+ -> Apple Push Notifications service. Download the .p8 (it downloads only once) and note its Key ID."
  pause "Download the APNs key."

  local p8 guess key_id
  if ((DRY_RUN)); then
    dry "ask for the .p8 path (default: the one ~/Downloads/AuthKey_*.p8)"
    dry "check it holds a PRIVATE KEY block, then copy_secret < file   (concealed)"
    p8="$HOME/Downloads/AuthKey_XXXXXXXXXX.p8"
  else
    guess=$(find_p8)
    p8=$(prompt_line "Path to the .p8${guess:+ [$guess]}:")
    p8=${p8:-$guess}
    p8=${p8/#\~/$HOME}
    if [[ -z $p8 || ! -f $p8 ]]; then
      err "No file at '${p8}'."
      return 1
    fi
    if ! grep -q -- '-----BEGIN PRIVATE KEY-----' "$p8"; then
      err "$p8 does not hold a private key block."
      return 1
    fi
    CLIPBOARD_HOLDS_SECRET=1
    if ! copy_secret <"$p8"; then
      clear_clipboard
      err "Could not put the key on the clipboard."
      return 1
    fi
    ok "Key file contents are on the clipboard."
  fi
  key_id=$(basename "$p8" .p8)
  key_id=${key_id#AuthKey_}

  open_url "$FUNCTION_SECRETS_URL"
  info "Add three Edge Function secrets (push-alerts reads them by these names):"
  info "  APNS_AUTH_KEY  paste (Cmd-V)"
  info "  APNS_KEY_ID    $key_id"
  info "  APNS_TEAM_ID   $APPLE_TEAM"
  pause "Save all three."
  clear_clipboard
  ok "Clipboard cleared."

  if ask "Delete $p8 now? It is saved in Supabase and Apple will not issue it again." y; then
    if ((DRY_RUN)); then
      dry "rm $p8"
    else
      rm -f -- "$p8" && ok "Deleted $p8."
    fi
  else
    warn "Kept $p8. Delete it once you have confirmed Supabase has it."
  fi
  info "Tell the agent: \"apple set up\"."
}

# ---- step 6 helpers: production SQL through the Supabase CLI ----------------
# `supabase db query --remote=<ref>` runs as the postgres role over the
# management API, so it needs `supabase login` and no database password. SQL
# goes in on stdin (--file /dev/stdin), so nothing in it is ever an argument.

sb_ready() {
  need supabase || return 1
  if ! supabase projects list >/dev/null 2>&1; then
    err "The Supabase CLI is not signed in. Run: supabase login"
    return 1
  fi
}

db_read() { # db_read "sql" -> output on stdout; fails on any error
  local out rc=0
  out=$(printf '%s\n' "$1" | supabase db query --remote="$PROJECT_REF" --read-only --file /dev/stdin 2>&1) || rc=$?
  if ((rc != 0)) || printf '%s' "$out" | grep -q '"_tag":"Error"'; then
    err "Database read failed: $(printf '%s' "$out" | head -c 300)"
    return 1
  fi
  printf '%s' "$out"
}

db_write() { # db_write "what it does"  (SQL on stdin; output is never shown)
  local rc=0
  # --yes: CLI 3.x refuses hosted changes without it (or blocks on a prompt).
  supabase db query --remote="$PROJECT_REF" --yes --file /dev/stdin >/dev/null 2>&1 || rc=$?
  if ((rc != 0)); then
    err "Database write failed ($1). Its output is withheld because it may quote the SQL."
    return 1
  fi
}

garmin_vault_names() { # which of the three Vault names exist, one "N:<name>" per line
  db_read "select 'N:' || name from vault.secrets where name in ('$GARMIN_VAULT_SECRET', '$SWEEP_VAULT_NAME', 'project_url')"
}

fn_secret_present() { # 0 present, 1 absent, 2 could not list (names only, never values)
  local out
  out=$(supabase secrets list --remote="$PROJECT_REF" 2>&1) || return 2
  printf '%s' "$out" | grep -q "$SWEEP_FN_SECRET"
}

# The one statement that makes the sweep secret (no secret in it, by design).
# Postgres generates the value (two random UUIDs, 244 random bits, the
# integration_encryption_key recipe below), stores it in Vault (update if the
# name exists, else create) and returns it once as "V:<64 hex>:<updated>:<created>".
sweep_secret_sql() {
  printf '%s\n' \
    "with s as (select replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '') as v)," \
    "upd as (select vault.update_secret(x.id, s.v) from vault.secrets x, s where x.name = '$SWEEP_VAULT_NAME')," \
    "ins as (select vault.create_secret(s.v, '$SWEEP_VAULT_NAME', 'Shared secret for the hourly endurance-sync /sweep call (owner-setup step 6)') from s" \
    "         where not exists (select 1 from vault.secrets where name = '$SWEEP_VAULT_NAME'))" \
    "select 'V:' || s.v || ':' || (select count(*) from upd) || ':' || (select count(*) from ins) as r from s;"
}

# Generate once, inside Postgres, and print nothing (audit D-11). The value is
# made by the statement that stores it in Vault and comes back only in that
# statement's result, so it is never in SQL text: not in pg_stat_statements,
# not in a server log line that quotes a statement, not in argv. (Production's
# Vault will not decrypt for the CLI's query role, so it cannot be read back
# later; this result is the one chance.) Then it is piped to `supabase secrets
# set` (printf is a builtin). Never printed, exported or written to a file.
set_sweep_secret() {
  local out rc=0 value
  # --yes: CLI 3.x refuses hosted changes without it (or blocks on a prompt).
  out=$(sweep_secret_sql | supabase db query --remote="$PROJECT_REF" --yes --file /dev/stdin 2>&1) || rc=$?
  value=$(printf '%s' "$out" | grep -oE 'V:[0-9a-f]{64}:(1:0|0:1)' | head -n 1 | cut -c3-66) || true
  if ((rc != 0)) || [[ ! $value =~ ^[0-9a-f]{64}$ ]]; then
    value=""
    # The SQL holds no secret, so the error is shown, with any long hex run
    # (the value, should a result have come back after all) masked.
    err "Could not make Vault $SWEEP_VAULT_NAME: $(printf '%s' "$out" | sed -E 's/[0-9a-f]{32,}/<withheld>/g' | head -c 300)"
    out=""
    err "Re-run this step: it regenerates both."
    return 1
  fi
  out=""
  ok "Made Vault $SWEEP_VAULT_NAME inside the database."
  if ! printf '%s=%s\n' "$SWEEP_FN_SECRET" "$value" |
    supabase secrets set --remote="$PROJECT_REF" --yes --env-file /dev/stdin >/dev/null 2>&1; then
    value=""
    err "supabase secrets set $SWEEP_FN_SECRET failed. Re-run this step: it regenerates both."
    return 1
  fi
  value=""
  ok "Set the Edge Function secret $SWEEP_FN_SECRET to the same value."
}

garmin_default_expiry() {
  date -v+1y +%Y-%m-%d 2>/dev/null || date -d '+1 year' +%Y-%m-%d
}

step_6_dry() {
  dry "supabase projects list   (proves 'supabase login' was done)"
  dry "read-only SQL: which of $GARMIN_VAULT_SECRET, $SWEEP_VAULT_NAME, project_url exist in vault.secrets"
  dry "supabase secrets list --remote=$PROJECT_REF   (names only: is $SWEEP_FN_SECRET set)"
  dry "if both sweep secrets exist: leave alone (unless --rotate); otherwise:"
  dry "  SQL on stdin (no secret in it): Postgres generates the value, create_secret / update_secret"
  dry "    $SWEEP_VAULT_NAME, and returns it once; value=<that result>   local variable, never printed"
  dry "  printf '$SWEEP_FN_SECRET=%s\\n' \"\$value\" | supabase secrets set --remote=$PROJECT_REF --yes --env-file /dev/stdin"
  dry "if project_url is missing: vault.create_secret('https://$PROJECT_REF.supabase.co', 'project_url')"
  dry "ask: sign-in email [$(git config user.email 2>/dev/null || echo you@example.com)]; key expiry [$(garmin_default_expiry)]"
  dry "SQL: find the user in auth.users by email; skip if the garmin row is already enabled with that expiry, else upsert"
  dry "  integration_credentials (provider garmin, vault_secret $GARMIN_VAULT_SECRET, enabled, key_expires_at)"
  dry "verify (names and flags only): Vault names, function secret, credentials row; select run_endurance_sweep();"
  dry "  wait, then read v_integration_health for that user: last_success_at, last_error, failing"
}

# garmin_verify USER_ID: names and flags only, never a secret value.
garmin_verify() {
  local uid=$1 names n row health="" tries=0 rc=0
  names=$(garmin_vault_names) || return 1
  for n in "$GARMIN_VAULT_SECRET" "$SWEEP_VAULT_NAME" project_url; do
    if printf '%s' "$names" | grep -q "N:$n"; then
      ok "Vault has $n."
    else
      err "Vault is missing $n."
      return 1
    fi
  done
  fn_secret_present || rc=$?
  if ((rc != 0)); then
    err "Edge Function secret $SWEEP_FN_SECRET is not set (or could not be listed)."
    return 1
  fi
  ok "Edge Function secret $SWEEP_FN_SECRET is set."
  row=$(db_read "select 'C:' || enabled::text from integration_credentials where user_id = '$uid' and provider = 'garmin'") || return 1
  if ! printf '%s' "$row" | grep -q 'C:true'; then
    err "The Garmin connection row is missing or disabled."
    return 1
  fi
  ok "integration_credentials has the Garmin row, enabled."

  info "Triggering the sweep now (the hourly one runs at minute 17): select run_endurance_sweep()"
  printf '%s\n' "select run_endurance_sweep();" | db_write "run_endurance_sweep()" || return 1
  info "Waiting for the first pull, up to about 90 s (it fetches 30 days of wellness)..."
  while ((tries < 9)); do
    sleep 10
    tries=$((tries + 1))
    health=$(db_read "select 'H:last_success_at ' || coalesce(last_success_at::text, 'never') || ' | last_error ' || coalesce(last_error, 'none') || ' | failing ' || failing::text from v_integration_health where user_id = '$uid' and provider = 'garmin'") || return 1
    health=$(printf '%s' "$health" | grep -Eo 'H:[^"}]*' | head -1 || true)
    health=${health#H:}
    # Done when it has succeeded or has recorded an error; otherwise keep waiting.
    if [[ -n $health && ( $health != "last_success_at never | last_error none"* ) ]]; then
      break
    fi
  done
  if [[ -z $health ]]; then
    warn "No integration_status row yet (the function may not be deployed, or the sweep is still running)."
    info "Check later: select * from v_integration_health;   in the Supabase SQL editor,"
    info "or run: scripts/owner-setup.sh --status"
    return 0
  fi
  info "$health"
  if [[ $health == *"failing true"* ]]; then
    warn "The pull is failing; last_error above says what Garmin or the function answered."
    return 1
  fi
  if [[ $health == "last_success_at never"* ]]; then
    warn "No success recorded yet. Re-run --status in a few minutes."
    return 0
  fi
  ok "Garmin sync is connected."
}

step_6() {
  need git || return 1
  if ((DRY_RUN)); then
    step_6_dry
    return 0
  fi
  sb_ready || return 1

  # 1. The Garmin key must already be in Vault (step 3). It is never read here.
  local names
  names=$(garmin_vault_names) || return 1
  if ! printf '%s' "$names" | grep -q "N:$GARMIN_VAULT_SECRET"; then
    err "Vault has no $GARMIN_VAULT_SECRET. Run: scripts/owner-setup.sh --step 3"
    return 1
  fi
  ok "Vault has $GARMIN_VAULT_SECRET (not read)."

  # 2. The sweep secret lives in two places that must match. Both present: leave
  #    alone. Anything else, or --rotate: write a fresh value to both.
  local in_vault=0 in_fn=0 fn_rc=0
  printf '%s' "$names" | grep -q "N:$SWEEP_VAULT_NAME" && in_vault=1
  fn_secret_present || fn_rc=$?
  if ((fn_rc == 2)); then
    err "Could not list the Edge Function secrets."
    return 1
  fi
  ((fn_rc == 0)) && in_fn=1
  if ((in_vault && in_fn && !ROTATE)); then
    ok "$SWEEP_FN_SECRET and Vault $SWEEP_VAULT_NAME both exist. Left alone (--rotate replaces them)."
  else
    if ((in_vault != in_fn)); then
      warn "Only one of $SWEEP_FN_SECRET / Vault $SWEEP_VAULT_NAME exists, so they cannot be known to match. Rewriting both."
    fi
    set_sweep_secret || return 1
  fi

  # 3. project_url is not secret.
  if printf '%s' "$names" | grep -q "N:project_url"; then
    ok "Vault project_url already set."
  else
    printf '%s\n' "select vault.create_secret('https://$PROJECT_REF.supabase.co', 'project_url', 'Project base URL for the pg_cron sweeps (owner-setup step 6)');" |
      db_write "Vault project_url" || return 1
    ok "Set Vault project_url to https://$PROJECT_REF.supabase.co."
  fi

  # 4. The connection row.
  local email expiry default_email user_id existing
  default_email=$(git config user.email 2>/dev/null || true)
  email=$(prompt_line "Your sign-in email for the app${default_email:+ [$default_email]}:")
  email=${email:-$default_email}
  if [[ ! $email =~ ^[^\'\"\;\\[:space:]]+@[^\'\"\;\\[:space:]]+$ ]]; then
    err "That does not look like an email address."
    return 1
  fi
  expiry=$(prompt_line "Garmin key expiry date, YYYY-MM-DD [$(garmin_default_expiry)]:")
  expiry=${expiry:-$(garmin_default_expiry)}
  if [[ ! $expiry =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    err "Expiry must be YYYY-MM-DD."
    return 1
  fi
  user_id=$(db_read "select 'U:' || id from auth.users where lower(email) = lower('$email')") || return 1
  user_id=$(printf '%s' "$user_id" | grep -Eo 'U:[0-9a-f-]{36}' | head -1 || true)
  user_id=${user_id#U:}
  if [[ -z $user_id ]]; then
    err "No user with sign-in email $email. Sign in to the app once with it, then re-run."
    return 1
  fi
  ok "Found the account for $email."
  # integration_credentials rows are encrypted with Vault
  # integration_encryption_key (20260921030000). It is only ever read inside
  # Postgres, so it is generated there and never leaves the database. Created
  # once; never rotated here (rotating would orphan every encrypted row).
  printf '%s\n' \
    "do \$\$ begin" \
    "  if not exists (select 1 from vault.secrets where name = 'integration_encryption_key') then" \
    "    perform vault.create_secret(replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), 'integration_encryption_key', 'Key for integration_credentials.secret_enc (owner-setup step 6)');" \
    "  end if;" \
    "end \$\$;" | db_write "Vault integration_encryption_key" || return 1
  ok "Vault integration_encryption_key is present (generated inside the database if it was missing)."
  existing=$(db_read "select 'C:' || enabled::text || ':' || coalesce(key_expires_at::date::text, '') from integration_credentials where user_id = '$user_id' and provider = 'garmin'") || return 1
  existing=$(printf '%s' "$existing" | grep -Eo 'C:(true|false):[0-9-]*' | head -1 || true)
  if [[ $existing == "C:true:$expiry" ]]; then
    ok "The Garmin connection row already exists, enabled, key expiring $expiry. Left alone."
  else
    if [[ -n $existing ]]; then
      info "A Garmin row exists (${existing#C:}); it will be set to enabled, key expiring $expiry."
    fi
    printf '%s\n' \
      "insert into integration_credentials (user_id, provider, secret_enc, enabled, key_expires_at)" \
      "values ('$user_id', 'garmin'," \
      "        encrypt_integration_secret('{\"vault_secret\": \"$GARMIN_VAULT_SECRET\"}')," \
      "        true, '$expiry')" \
      "on conflict (user_id, provider) do update" \
      "  set secret_enc = excluded.secret_enc, enabled = true, key_expires_at = excluded.key_expires_at;" |
      db_write "integration_credentials garmin row" || return 1
    ok "Upserted the Garmin connection row (enabled, key expires $expiry)."
  fi

  garmin_verify "$user_id"
}

garmin_status() {
  if ! command -v supabase >/dev/null 2>&1 || ! supabase projects list >/dev/null 2>&1; then
    warn "supabase CLI missing or not signed in (supabase login): cannot check the sweep, Vault or the connection"
    return 0
  fi
  local names n out rc=0
  if names=$(garmin_vault_names 2>/dev/null); then
    for n in "$GARMIN_VAULT_SECRET" "$SWEEP_VAULT_NAME" project_url; do
      if printf '%s' "$names" | grep -q "N:$n"; then ok "Vault has $n"; else warn "Vault is missing $n"; fi
    done
  else
    warn "could not read the Vault names"
  fi
  fn_secret_present || rc=$?
  if ((rc == 0)); then ok "Edge Function secret $SWEEP_FN_SECRET is set"; else warn "Edge Function secret $SWEEP_FN_SECRET is not set (or could not be listed)"; fi
  if out=$(db_read "select 'H:' || count(*) || ' connection(s), ' || count(*) filter (where enabled) || ' enabled' from integration_credentials where provider = 'garmin'" 2>/dev/null); then
    info "garmin connection rows: $(printf '%s' "$out" | grep -Eo 'H:[^"}]*' | head -1 | sed 's/^H://')"
  fi
  if out=$(db_read "select 'H:last_success_at ' || coalesce(last_success_at::text, 'never') || ' | last_error ' || coalesce(last_error, 'none') || ' | failing ' || failing::text from v_integration_health where provider = 'garmin'" 2>/dev/null); then
    out=$(printf '%s' "$out" | grep -Eo 'H:[^"}]*' | sed 's/^H:/  /' || true)
    if [[ -n $out ]]; then info "${out#  }"; else info "no integration_status row yet"; fi
  fi
}

# =============================================================== status =====

status() {
  need gh jq git curl || exit 1
  gh_ready || exit 1
  say "${BOLD}Owner setup status${RESET}"

  say ""
  say "1. Deploy (ST-2)"
  local secrets
  secrets=$(gh secret list --repo "$REPO" --json name,updatedAt 2>/dev/null || echo '[]')
  local name when
  for name in SUPABASE_ACCESS_TOKEN SUPABASE_DB_PASSWORD; do
    when=$(printf '%s' "$secrets" | jq -r --arg n "$name" '.[] | select(.name==$n) | .updatedAt')
    info "$name updated ${when:-never (not set)}"
  done
  local run
  run=$(gh run list --repo "$REPO" --workflow deploy.yml --limit 1 \
    --json databaseId,status,conclusion,createdAt,event,headSha 2>/dev/null || echo '[]')
  if [[ $(printf '%s' "$run" | jq 'length') == 0 ]]; then
    info "last deploy run: none found"
  else
    info "last deploy run: $(printf '%s' "$run" | jq -r '.[0] | "\(.databaseId) \(.status)/\(.conclusion // "-") \(.event) at \(.createdAt), sha \(.headSha[0:12])"')"
  fi
  local want got
  want=$(main_sha)
  got=$(served_sha)
  if [[ -n $want && $got == "$want" ]]; then
    ok "build.json sha matches main (${want:0:12})"
  else
    warn "build.json sha ${got:-unreadable} does not match main ${want:-unknown}"
  fi

  say ""
  say "2. intervals.icu (ST-102)"
  ok "retired (ST-102 closed 2026-12-07): no export wanted, no stored key in production"

  say ""
  say "3. Garmin key (ST-94)"
  if security find-generic-password -a "$USER" -s "$GARMIN_KEYCHAIN_SERVICE" >/dev/null 2>&1; then
    info "Keychain item $GARMIN_KEYCHAIN_SERVICE present"
  else
    warn "Keychain item $GARMIN_KEYCHAIN_SERVICE missing"
  fi
  info "in Vault: not checkable from here (Supabase Vault page)"

  say ""
  say "4. Protect main (ST-66)"
  local rs
  if ! rs=$(ruleset_id); then
    warn "could not list rulesets"
  elif [[ -n $rs ]]; then
    ok "ruleset 'Protect main' present ($rs)"
  else
    warn "ruleset 'Protect main' not applied"
  fi

  say ""
  say "5. Apple (ST-86)"
  local p8
  p8=$(find_p8)
  if [[ -n $p8 ]]; then warn "an APNs key file is still in Downloads: $p8"; else info "no AuthKey_*.p8 left in ~/Downloads"; fi
  info "app ID, App Store Connect record and APNs secrets: not checkable from here"

  say ""
  say "6. Connect Garmin (ST-96)"
  garmin_status
}

# ================================================================= main =====

run_step() {
  local n=$1 rc=0 def=y
  ((n == 5)) && def=n
  say ""
  say "${BOLD}Step $n. ${STEP_TITLES[$n]}${RESET}"
  if [[ -z $ONLY_STEP ]] && ! ask "Run this step?" "$def"; then
    RESULTS[n]=skipped
    return 0
  fi
  "step_$n" || rc=$?
  case $rc in
    0) if ((DRY_RUN)); then RESULTS[n]="preview"; else RESULTS[n]="done"; fi ;;
    2) RESULTS[n]="skipped" ;;
    *) RESULTS[n]="failed" ;;
  esac
}

summary() {
  local n r colour
  say ""
  say "${BOLD}Summary${RESET}$( ((DRY_RUN)) && printf ' (dry run: nothing was changed)')"
  for ((n = 1; n <= LAST_STEP; n++)); do
    r=${RESULTS[n]:-}
    [[ -z $r ]] && continue
    case $r in done) colour=$GREEN ;; failed) colour=$RED ;; *) colour=$YELLOW ;; esac
    printf '  %s%-8s%s %d. %s\n' "$colour" "$r" "$RESET" "$n" "${STEP_TITLES[$n]}"
  done
}

while (($#)); do
  case $1 in
    --dry-run) DRY_RUN=1 ;;
    --status) MODE=status ;;
    --rotate) ROTATE=1 ;;
    --step)
      shift
      [[ ${1:-} =~ ^[1-6]$ ]] || { err "--step takes 1 to $LAST_STEP"; exit 64; }
      ONLY_STEP=$1
      ;;
    --step=*)
      ONLY_STEP=${1#--step=}
      [[ $ONLY_STEP =~ ^[1-6]$ ]] || { err "--step takes 1 to $LAST_STEP"; exit 64; }
      ;;
    -h | --help) usage; exit 0 ;;
    *) err "unknown argument: $1"; usage >&2; exit 64 ;;
  esac
  shift
done

if [[ $MODE == status ]]; then
  status
  exit 0
fi

if [[ $(uname -s) != Darwin ]]; then
  err "This script is for macOS (open, pbcopy, osascript, security)."
  exit 1
fi

RESULTS=()
say "${BOLD}Strength tracker: owner setup${RESET}$( ((DRY_RUN)) && printf ' (dry run)')"
say "Each step can be skipped and re-run. Secrets go clipboard -> destination and the clipboard is cleared."

if [[ -n $ONLY_STEP ]]; then
  run_step "$ONLY_STEP"
else
  for ((s = 1; s <= LAST_STEP; s++)); do
    run_step "$s"
  done
fi
summary

for r in ${RESULTS[@]+"${RESULTS[@]}"}; do
  [[ $r == failed ]] && exit 1
done
exit 0
