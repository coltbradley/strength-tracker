# Owner setup checklist, 2026-12-06

Where the steps stand (2026-12-29, from Linear). The steps keep their numbers
because `scripts/owner-setup.sh` uses them.

| Step | State |
| --- | --- |
| 1. Production deploys (ST-2) | Done. Kept for replacing the token |
| 2. Retire intervals.icu (ST-102) | Closed 2026-12-07, nothing to do |
| 3. Garmin key into Vault (ST-94) | Open in Linear, with the Starter application in step 7 |
| 4. Protect `main` (ST-66) | Done: the ruleset is applied, without required checks |
| 5. Apple (ST-86) | Done. Check the three `APNS_*` secrets if iPhones get no alerts |
| 6. Garmin on the Mac mini (ST-96) | Built. The history backfill is still open in Linear (ST-144) |


## Run `scripts/owner-setup.sh`

From the repo on the Mac:

```bash
scripts/owner-setup.sh --status    # what is already done (changes nothing)
scripts/owner-setup.sh --dry-run   # what each step would do (changes nothing)
scripts/owner-setup.sh             # walk steps 1-6, asking before each
scripts/owner-setup.sh --step 3    # run one step
scripts/owner-setup.sh --step 6    # connect Garmin (after step 3 and the deploy)
```

It does everything below that a script can: it opens each page, waits while you
click, saves the deploy token from the clipboard with `gh secret set`, runs and
watches the deploy (offering the database-password reset if `db push` fails),
checks `build.json` against `main`, copies the Garmin key from the Keychain and
checks it is 133 characters, and applies the ruleset unless it already exists.
Secrets only move clipboard to destination; they are never echoed, logged or
written to disk, and the clipboard is cleared afterwards, including on Ctrl-C.
Every step can be skipped and re-run, and it ends with a done / skipped / failed
summary. Step 6 (connect Garmin) needs `supabase login` once; see section 6.
Supabase Vault, the SQL editor, intervals.icu and Apple have no API it
can use, so those stay clicks.

## Manual steps (fallback)

If the script cannot run, these are the same steps by hand, in order, each with
exact commands. Never paste a secret into a chat, an issue or a commit. Each
step says what to tell the agent afterwards so it can verify. The ordered plan
is `2026-12-08-forward-plan.md`.

## 1. Production deploys (ST-2): done, use this if the token stops working

The deploy's Supabase token was invalid, and a new one fixed it. If a deploy
fails at sign-in again, repeat these steps.

1. Open https://supabase.com/dashboard/account/tokens and click
   **Generate new token**. Name it `github-deploy-<year>-<month>`, then copy it.
2. Save it as the GitHub secret straight from the clipboard, then clear the
   clipboard:

   ```bash
   pbpaste | gh secret set SUPABASE_ACCESS_TOKEN --repo coltbradley/strength-tracker && pbcopy </dev/null && echo saved
   ```
3. Re-run the deploy and watch it:

   ```bash
   gh workflow run deploy.yml --repo coltbradley/strength-tracker --ref main && sleep 5 && gh run watch --repo coltbradley/strength-tracker $(gh run list --repo coltbradley/strength-tracker --workflow deploy.yml --limit 1 --json databaseId -q '.[0].databaseId')
   ```
4. If it now fails at the database step, the database password secret (also
   from 2026-09-12) is stale too:
   - reset it under **Project Settings → Database → Reset database password**;
   - copy the new password;
   - save it:

   ```bash
   pbpaste | gh secret set SUPABASE_DB_PASSWORD --repo coltbradley/strength-tracker && pbcopy </dev/null
   ```

   Then repeat step 3.
5. Tell the agent "deploy ran". It checks that `build.json` names `main` and
   that the Edge Functions are current.

## 2. Retire intervals.icu (ST-102): before 2026-12-31

Its new API terms take effect on 2026-12-31 (`docs/decisions.md`, 2026-12-06).
Closed 2026-12-07: the owner chose not to keep the intervals.icu history and
production holds no intervals.icu credential, so nothing below remains to do
(`scripts/owner-setup.sh` step 2). The steps are kept as the record.

1. **Export first.** intervals.icu holds the only copy of your 2026 scale
   weight, wellness and ground-contact history. In intervals.icu, under
   **Settings**, export your activities and your wellness data (CSV), and save
   both to `~/Downloads/intervals-export/`. Tell the agent "intervals exported"
   and it will check whether the Garmin backfill covers the same period and
   keep the export for import (ST-109). Revoking the key does not delete
   anything in intervals.icu itself.
2. In intervals.icu go to **Settings → Developer Settings** and regenerate or
   delete the API key. That kills the old key wherever it is stored.
3. In the Supabase SQL editor for project `idjjdmtgchcpwqmtkoza`, remove the
   stored copy:

   ```sql
   delete from public.integration_credentials where provider = 'intervals_icu';
   ```
4. Tell the agent "intervals key gone". It disables the provider in
   `endurance-sync` and updates the register.

## 3. Garmin key into Supabase Vault (ST-94)

The key is 133 characters. Paste it, don't type it, and never use a hidden
password prompt (it truncates at 128).

1. Copy the key from the Keychain:

   ```bash
   security find-generic-password -a "$USER" -s strength-tracker-garmin-key -w | tr -d '\n' | pbcopy
   ```
2. In the Supabase dashboard go to **Integrations → Vault → Add new secret**:
   - name `garmin_personal_api_key`;
   - paste the value;
   - description "Garmin Personal API key, owner, expires <date shown in Garmin>".
3. Clear the clipboard: `pbcopy </dev/null`.
4. Tell the agent "garmin key in vault". The data-foundation work (ST-96) reads
   it from Vault, from the server only.

## 4. Protect `main` (ST-66)

The draft ruleset in `.github/rulesets/main.json` requires three CI checks.
CI is unreliable, so apply it **without** the required checks. It still
requires pull requests and blocks force-pushes and branch deletion. Admins can
still bypass it when merging a PR.

```bash
cd ~/code/strength-tracker && jq 'del(.rules[] | select(.type=="required_status_checks"))' .github/rulesets/main.json > /tmp/ruleset.json && gh api -X POST repos/coltbradley/strength-tracker/rulesets --input /tmp/ruleset.json --jq '.id' && rm /tmp/ruleset.json
```

Or tell the agent "apply the ruleset" and it runs that.

## 5. Apple, before the first TestFlight build (ST-86)

Team `N95CJYGNM7` and its signing certificates are already on the Mac mini.

1. **Register the app ID.** https://developer.apple.com/account/resources/identifiers
   → **+** → App IDs → App:
   - bundle ID `productions.graphite.strength`;
   - enable **HealthKit**, **Push Notifications** and **App Groups**.

   Then add App Group `group.productions.graphite.strength`.
   The widgets are their own app ID, `productions.graphite.strength.rest`: enable
   **App Groups** there too, with the same group.
2. **Create the App Store Connect record.** https://appstoreconnect.apple.com →
   Apps → **+** → New App:
   - platforms iOS and macOS;
   - bundle ID as above;
   - SKU `strength-tracker`.
3. **Create the push key.** https://developer.apple.com/account/resources/authkeys
   → **+** → Apple Push Notifications service. Download the `.p8` (it can be
   downloaded only once). Note its Key ID. In Supabase, Edge Functions →
   Secrets (not Vault: `push-alerts` reads its environment), add:
   - `APNS_AUTH_KEY`: the `.p8` contents;
   - `APNS_KEY_ID`;
   - `APNS_TEAM_ID` = `N95CJYGNM7`.

   Until all three are set, iPhones get no server alerts and browsers are
   unaffected.

   Then delete the downloaded file.
4. Tell the agent "apple set up".

## 6. Connect Garmin (ST-96): after steps 1 and 3

`scripts/owner-setup.sh --step 6` (add `--rotate` to replace the sweep secret).
It needs `supabase login` once and `openssl`; it asks for your app sign-in email
(default: your git email) and the Garmin key's expiry date (default: a year from
today). It generates the sweep secret locally, sets it as the Edge Function secret
`ENDURANCE_SWEEP_SECRET` and as Vault `endurance_sweep_secret` without printing
it, sets Vault `project_url` if missing, upserts your `integration_credentials`
row, then triggers the sweep and reports `last_success_at` / `last_error`.
Re-running is safe: secrets that exist in both places are left alone. By hand,
see "Endurance sync changed" in `docs/deploy.md`.

### 6b. Pull Garmin from the Mac mini (ST-96)

Garmin refuses the key from Supabase's servers (HTTP 500) and accepts it from the
Mac, so the owner's pull runs there (`scripts/garmin-mac/README.md`, decisions.md
2026-12-07). Once the `/mac` endpoint and its migration are deployed:

```bash
scripts/garmin-mac/register.sh        # once: device token -> Keychain, its hash -> Supabase, pull_mode = mac
scripts/garmin-mac/run.sh             # one pull now
scripts/garmin-mac/run.sh backfill    # all the history Garmin lists (hours)
scripts/garmin-mac/install.sh         # hourly + at wake, from the main checkout
```

## 7. Later

- **Garmin Starter tier** (ST-94): apply about a month before automatic workout
  push or a second Garmin athlete is needed. It needs a public website and a
  privacy policy, and Anthropic must be declared as an AI service.
- **PR #16 owner decisions** (`needs-colt` in P-ST-62): decide alongside phone
  acceptance.
