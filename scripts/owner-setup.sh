#!/usr/bin/env bash
# The owner's one-time setup as one command (docs/roadmaps/2026-12-06-setup-checklist.md).
#
#   scripts/owner-setup.sh               walk every step, asking before each
#   scripts/owner-setup.sh --step 3      run one step
#   scripts/owner-setup.sh --dry-run     print what each step would do, change nothing
#   scripts/owner-setup.sh --status      report what is already done, change nothing
#
# It automates what a script can and stops only where a human must click. Every
# step is skippable and re-runnable: a step that is already done says so.
#
# Secrets: a secret only ever moves clipboard -> pipe -> destination. It is never
# put in a shell variable, echoed, logged, written to disk or typed at a prompt
# (so it never reaches shell history), and the clipboard is cleared afterwards,
# including when the script is interrupted. Checks on a secret's shape read the
# clipboard through a pipe and print only pass or fail.
#
# macOS only (open, pbcopy, pbpaste, security). Written for the bash 3.2 that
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
SQL_URL="$DASH/project/$PROJECT_REF/sql/new"
DB_SETTINGS_URL="$DASH/project/$PROJECT_REF/database/settings"
TOKENS_URL="$DASH/account/tokens"
INTERVALS_EXPORT_DIR="$HOME/Downloads/intervals-export"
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
)
LAST_STEP=5

DRY_RUN=0
MODE=walk
ONLY_STEP=""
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
  sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'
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
  need open pbcopy || return 1
  info "intervals.icu holds the only copy of 2026 scale weight, wellness and ground-contact history."
  info "Export it BEFORE revoking the key. Revoking deletes nothing in intervals.icu itself."
  if ((DRY_RUN)); then
    dry "mkdir -p $INTERVALS_EXPORT_DIR && open it in Finder"
  else
    mkdir -p "$INTERVALS_EXPORT_DIR" || return 1
    open "$INTERVALS_EXPORT_DIR"
  fi
  open_url "https://intervals.icu/settings"
  info "Under Settings, export activities and wellness (CSV) into $INTERVALS_EXPORT_DIR"
  while :; do
    pause "Save the export files into $INTERVALS_EXPORT_DIR."
    if ((DRY_RUN)); then
      dry "check $INTERVALS_EXPORT_DIR is not empty"
      break
    fi
    if [[ -n $(find "$INTERVALS_EXPORT_DIR" -type f ! -name '.DS_Store' -print -quit 2>/dev/null) ]]; then
      ok "Export folder has: $(find "$INTERVALS_EXPORT_DIR" -type f ! -name '.DS_Store' | wc -l | tr -d ' ') file(s)."
      break
    fi
    warn "$INTERVALS_EXPORT_DIR is empty."
    ask "Check again?" y || { warn "Not revoking anything without an export."; return 2; }
  done

  open_url "https://intervals.icu/settings"
  info "Scroll to 'Developer Settings' and regenerate or delete the API key."
  pause "Revoke the intervals.icu API key."

  local sql="delete from public.integration_credentials where provider = 'intervals_icu';"
  if ((DRY_RUN)); then
    dry "copy to clipboard: $sql"
  else
    printf '%s\n' "$sql" | pbcopy
  fi
  info "SQL (now on the clipboard):"
  info "  $sql"
  open_url "$SQL_URL"
  pause "Paste the SQL into the editor and click Run."
  if ask "Did it report the delete succeeded?" y; then
    info "Tell the agent: \"intervals exported\" and \"intervals key gone\"."
    return 0
  fi
  return 1
}

step_3() {
  need security pbcopy pbpaste open || return 1
  if ((DRY_RUN)); then
    dry "security find-generic-password -a \"\$USER\" -s $GARMIN_KEYCHAIN_SERVICE -w | tr -d '\\n' | pbcopy"
    dry "check the clipboard is $GARMIN_KEY_LENGTH characters"
  else
    if ! security find-generic-password -a "$USER" -s "$GARMIN_KEYCHAIN_SERVICE" >/dev/null 2>&1; then
      err "No Keychain item with service $GARMIN_KEYCHAIN_SERVICE for account $USER."
      return 1
    fi
    CLIPBOARD_HOLDS_SECRET=1
    if ! security find-generic-password -a "$USER" -s "$GARMIN_KEYCHAIN_SERVICE" -w | tr -d '\n' | pbcopy; then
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
  need open pbcopy || return 1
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
    dry "check it holds a PRIVATE KEY block, then pbcopy < file"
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
    pbcopy <"$p8"
    ok "Key file contents are on the clipboard."
  fi
  key_id=$(basename "$p8" .p8)
  key_id=${key_id#AuthKey_}

  open_url "$VAULT_URL"
  info "Add three secrets:"
  info "  apns_auth_key  paste (Cmd-V)"
  info "  apns_key_id    $key_id"
  info "  apns_team_id   $APPLE_TEAM"
  pause "Save all three in Vault."
  clear_clipboard
  ok "Clipboard cleared."

  if ask "Delete $p8 now? It is in Vault and Apple will not issue it again." y; then
    if ((DRY_RUN)); then
      dry "rm $p8"
    else
      rm -f -- "$p8" && ok "Deleted $p8."
    fi
  else
    warn "Kept $p8. Delete it once you have confirmed Vault has it."
  fi
  info "Tell the agent: \"apple set up\"."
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
  if [[ -n $(find "$INTERVALS_EXPORT_DIR" -type f ! -name '.DS_Store' -print -quit 2>/dev/null) ]]; then
    ok "export folder has files: $INTERVALS_EXPORT_DIR"
  else
    warn "no export in $INTERVALS_EXPORT_DIR"
  fi
  info "key revoked / row deleted: not checkable from here (Supabase SQL editor)"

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
  info "app ID, App Store Connect record and Vault entries: not checkable from here"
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
    --step)
      shift
      [[ ${1:-} =~ ^[1-5]$ ]] || { err "--step takes 1 to $LAST_STEP"; exit 64; }
      ONLY_STEP=$1
      ;;
    --step=*)
      ONLY_STEP=${1#--step=}
      [[ $ONLY_STEP =~ ^[1-5]$ ]] || { err "--step takes 1 to $LAST_STEP"; exit 64; }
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
  err "This script is for macOS (open, pbcopy, security)."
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
