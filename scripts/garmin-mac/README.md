# Garmin pull on the Mac mini

Garmin's Personal API refuses the owner's key from Supabase's servers and
accepts it from this Mac, so the owner's pull runs here (decisions.md,
2026-12-07). The Mac runs endurance-sync's own `runGarmin`. It reads the
Garmin key and the cached 24-hour bearer from the Keychain, and it sends
everything bound for the database to endurance-sync's `/mac` routes, which
parse, validate and write.

| File | What it does |
| --- | --- |
| `register.sh` | One time: makes a device token, stores it in the Keychain and its sha256 in Supabase, and sets the connection's `pull_mode` to `mac`. `--status` and `--revoke` too. |
| `run.sh` | One pull (the default) or `backfill [--since YYYY-MM-DD]`. Deno is limited to Garmin's host, the project host, `/usr/bin/security` and its own lock directory. It has no read access to the checkout, so it cannot read any `.env` file there. |
| `install.sh` | Installs the LaunchAgent: hourly at :07, at load, and once on wake for a missed hour. `--uninstall`, `--print`. |
| `pull.ts` | The entry point: a lock, the backfill loop and JSON-line logging. |
| `keychain.ts` | Keychain reads through a pipe and writes through `security -i` on stdin. No secret ever goes in argv. |

## Order

1. The migration `20261207090000_garmin_mac_pull.sql` and the endurance-sync
   deploy with `/mac` are live (merge to `main`).
2. `scripts/garmin-mac/register.sh` needs `supabase login` and the Garmin key
   already in the Keychain item `strength-tracker-garmin-key`. **`supabase login`
   gives this Mac project-admin access** (it can run any SQL in production). So
   run `supabase logout` on the Mac mini as soon as registration is done. The
   hourly pull needs only the ingest token. Log in again only to register,
   rotate, revoke or run `--status`.
3. `scripts/garmin-mac/run.sh`. It prints one JSON line, and
   `"status":"ok"` means a pull landed.
4. `scripts/garmin-mac/run.sh backfill`. This takes hours: two Garmin calls per
   day of wellness, plus one download per activity. It resumes if stopped.
5. `scripts/garmin-mac/install.sh` from the main checkout, not a worktree.

## Keychain items (account `$USER`)

- `strength-tracker-garmin-key`: the Personal API key (owner-setup step 3).
- `strength-tracker-garmin-ingest-token`: this device's ingest token. It expires
  after a year, and registering again rotates it. Each registration revokes every
  earlier device token of the account, so there is only ever one live Mac.
- `strength-tracker-garmin-bearer`: the cached Garmin JWT, safe to delete.

The login keychain must be unlocked, so the Mac stays logged in. A
LaunchAgent runs only in a logged-in session.

## Health

The app's `v_integration_health` shows the Mac's last run, with
`pulled_by = 'mac'`. `stale` means no successful pull for a day: check
`~/Library/Logs/strength-tracker/garmin-pull.log` and
`launchctl print gui/$(id -u)/productions.graphite.strength.garmin-pull`.
`register.sh --status` shows the device, `pull_mode` and the last error,
read-only.

## Revoking

`register.sh --revoke` revokes every Garmin ingest token of the account,
deletes this Mac's copy from the Keychain, and sets `pull_mode` back to
`server`. Then run `install.sh --uninstall` and `supabase logout`.
