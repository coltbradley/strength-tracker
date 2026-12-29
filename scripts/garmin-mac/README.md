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
| `run.sh` | One pull (the default), `backfill [--since YYYY-MM-DD]`, or `routes [--after <activity id>]` (ST-178). Deno is limited to Garmin's host, the project host, `/usr/bin/security`, `/bin/ps` and the hostname (both for the lock), and its own lock directory. It has no read access to the checkout, so it cannot read any `.env` file there. |
| `fields.ts` | `run.sh fields`: three read-only requests to Garmin, none to our server. Prints the names of the fitness fields it gave and what each answer means, never a value. |
| `install.sh` | Installs the LaunchAgent: hourly at :07, at load, and once on wake for a missed hour. `--uninstall`, `--print`. |
| `pull.ts` | The entry point: the lock, the backfill loop and JSON-line logging. |
| `lock.ts` | One run at a time (below). `lock.test.ts` tests it, with real processes for crashes and signals. |
| `keychain.ts` | Keychain reads through a pipe and writes through `security -i` on stdin. No secret ever goes in argv. |

**An iPhone can do this instead** (decisions.md, 2026-12-28). One device pulls at a
time: setting Garmin up in the iPhone app ends this Mac's token, and its hourly run
then stops at our server with a 401, before it calls Garmin. Run `install.sh
--uninstall` to stop it trying. Finish a long `backfill` here before setting up the
phone. `register.sh` takes the pull back.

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
   When it finishes, refresh the planner's statistics on the tables it filled,
   in the SQL editor (or `supabase db query`):

   ```sql
   analyze public.activities, public.activity_laps, public.activity_streams, public.wellness_daily;
   ```

   Autovacuum would get there on its own, but until it does a bulk load can
   leave the planner with no statistics for these tables, and a plan chosen
   blind can be seconds instead of milliseconds. Without statistics the
   planner guesses that `v_live_activities` (`discarded_at is null and
   duplicate_of is null`) keeps almost no rows. The views that read
   `v_activity_model_eligibility` per activity used to re-aggregate it once
   per activity then (15 to 25 s instead of 0.1 to 0.6 s on the perf
   dataset, ST-139); since #140 they probe it per activity and stay under
   1 s without statistics. Since #175 `training_picture_today` probes it per
   activity too and reads in 1.6 s instead of 6.2 s (about 1 s with
   statistics). Other plans are better with statistics too. It is safe to run
   at any time.
5. `scripts/garmin-mac/install.sh` from the main checkout, not a worktree.
6. Once, after the endurance-sync deploy with route geometry (ST-178):
   `scripts/garmin-mac/run.sh routes`. It asks endurance-sync's `/mac`
   `routes` op for a page of held activities at a time (ten by default); the
   server derives each route from the stored file, so no file and no
   service-role key reaches this Mac, and Garmin is not called. Each page logs
   a `routes_page` line with its counts and `next`. Stopped part-way, it
   resumes with `run.sh routes --after <next>`, or from the start: a route
   that is current (same file, derivation version and privacy radius) is
   skipped without a download. New imports get their route at ingest, so run
   it again only after the privacy radius or the derivation version changes.
   It takes no lock, since it never calls Garmin and every write is an
   idempotent upsert.

## One run at a time

The hourly job, its run at wake, and a backfill started by hand (which takes
hours) can overlap. `lock.ts` lets one run through and logs the others. Ingest
is idempotent, so an overlap corrupts nothing, but it doubles the calls to
Garmin.

The lock is `~/Library/Application Support/strength-tracker/garmin-pull.lock`,
one JSON line: the holder's PID, host, start time, mode and a random token. The
holder refreshes the file's mtime every minute. That mtime is the heartbeat. A
run that finds the lock applies these rules in order:

1. The lock names this run's own PID. An earlier run died and this process got
   its PID, so this run takes the lock over.
2. `ps` finds no process with that PID: the holder crashed, was killed or lost
   power. This run takes the lock over at once, however fresh the heartbeat.
3. The PID is running but its process started after the lock was written: the
   PID was reused by another program. This run takes the lock over at once.
4. The PID is running and started before the lock: the lock is held, however
   long ago that run started, unless its heartbeat is clearly dead.
5. A lock that cannot be checked by PID (another host, unreadable content, or
   `ps` unavailable) is held unless its heartbeat is clearly dead.

A heartbeat is **clearly dead** when the mtime is more than 10 minutes old and
it does not move during a further 2-minute wait. The wait is for a Mac that
has just woken: launchd starts the missed hourly run at wake, when a live
backfill's mtime is as old as the sleep, and the backfill beats again within a
minute. A lock left by the version before ST-142 (`<pid> <time>`, no heartbeat)
is held while its PID is alive, and taken over once it is dead.

Takeovers are serialized by an flock on `garmin-pull.lock.guard`, a permanent
empty file, so two runs never both take the same dead lock. A run whose lock
was taken over (its heartbeat stopped for over 10 minutes) logs `lock_lost`,
and a backfill stops at its next pass. The lock is released when the run ends,
when it throws, and on Ctrl-C, `kill` (SIGTERM) or a closed terminal (SIGHUP).
After `kill -9` or a crash, the next run takes it over at once by rule 2.

Every decision is one JSON line. Under launchd it goes to
`~/Library/Logs/strength-tracker/garmin-pull.log`, and a run started by hand
prints it to its terminal:

- `skipped`: another run holds the lock. It names the holder (`pid`, `mode`,
  `started_at`), says what `ps` found, and gives the heartbeat age. Exit 0.
- `lock_taken_over`: `why` is `holder_dead`, `pid_reused` or `heartbeat_dead`,
  and the line names the previous holder.
- `interrupted`: a signal ended the run, and the lock was released.
- `lock_lost`, `backfill_stopped`: this run's lock was taken over.

A live holder blocks other runs indefinitely. That is deliberate, because a
first backfill runs for many hours. If `skipped` lines name the same
`started_at` for longer than a backfill should take, check that process
(`ps -p <pid>`) and stop it with `kill <pid>`. That releases the lock, and the
next backfill resumes from the saved progress.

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
`~/Library/Logs/strength-tracker/garmin-pull.log` (a run of `skipped` lines
means a live run holds the lock, see above; a `pull` line with status `skipped`
means Garmin rejected this key or asked us to wait, and `run.sh --force` tries
anyway) and
`launchctl print gui/$(id -u)/productions.graphite.strength.garmin-pull`.
`register.sh --status` shows the device, `pull_mode` and the last error,
read-only.

## Revoking

`register.sh --revoke` revokes every Garmin ingest token of the account,
deletes this Mac's copy from the Keychain, and sets `pull_mode` back to
`server`. Then run `install.sh --uninstall` and `supabase logout`.
