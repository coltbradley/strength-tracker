---
status: active
---

# endurance-sync hardening: provider deadlines, checked bookkeeping, bounded requests and window

- **Branch:** `fix/endurance-sync-hardening` (from `origin/main` at `d03bf05`).
- **Linear / register:** ST-43 / BE-076, ST-44 / BE-077, ST-45 / BE-078,
  ST-46 / BE-079 (`docs/roadmaps/issue-register.json`; the per-item stubs are
  `docs/superpowers/plans/2026-10-03-feedback-backend.md#be-076` to `#be-079`).
  The owner gave the go on 2026-12-09; this file is the scoped spec each stub
  asked for.
- **Builds on, does not redo:** #163 (a malformed 200 is an error; 90-day list
  windows; the page cap is reported and resumable), #165 and #166 (file-less
  and non-FIT activities are counted, not failures), #193 / ST-141 (the
  per-athlete daily request and byte budget in `budget.ts`, charged before any
  body is read; `/mac` and `/sweep` exempt).
- **Scope:** `supabase/functions/endurance-sync/` (`garmin.ts`, `ingest.ts`,
  `handler.ts`, `store.ts`, `mac.ts`, tests and `test_helpers.ts`) and
  `scripts/garmin-mac/pull.ts`. No migration: the one new write (the run claim)
  is a conditional update of an existing column.

The Garmin Personal API is the only provider since 2026-12-06 (intervals.icu
and Strava were removed), so "another provider" in the register's wording now
means the run's other stages and, in the hourly sweep, the other athletes'
connections.

## ST-43 / BE-076: provider reads get deadlines, and one hang blocks nothing else

Today every Garmin request has a 30 s timeout and the wellness stage stops
starting requests after 60 s, but the activity stage (up to 20 list pages and
25 downloads) and the weight stage have no overall bound, a wellness request in
flight can run 30 s past its budget, and the sweep runs athletes one after
another, so one athlete's hanging Garmin holds every later athlete.

- **Per request:** 30 s, unchanged (`garmin.ts` `TIMEOUT_MS`).
- **Per stage:** each stage's Garmin work runs under a deadline that aborts the
  request in flight when it passes (an `AbortSignal` combined with the
  per-request timeout, also for the 401 re-mint):

  | | server default | Mac hourly pull | Mac backfill pass |
  |---|---|---|---|
  | whole run (`runBudgetMs`) | 120 s | 15 min | 150 min |
  | activity listing and downloads (`activityBudgetMs`) | 40 s | 10 min | 60 min |
  | wellness (`wellnessBudgetMs`, existing) | 60 s | 60 s | 45 min |
  | weight (`weightBudgetMs`) | 15 s | 2 min | 15 min |

  A stage's deadline is the smaller of its own budget and what is left of the
  run's. 120 s keeps a server run inside the 150 s edge worker limit with room
  for the bookkeeping writes after it. The initial token exchange runs under
  the run deadline as well as its own 30 s timeout.
- **What a deadline does:** a Garmin request cut off by it is a retryable
  `GarminDeadlineError` ("Garmin did not answer the activity list within the
  activity stage's 40 s deadline."), handled like any retryable Garmin failure:
  that stage stops, its pending start is kept, nothing newer is held ahead of
  it, and the next stage still runs. A deadline that passes between requests
  (the stage was slow on our side, not waiting on Garmin) is not a failure: the
  activities not yet downloaded count as `deferred` and the next run resumes
  from them, as the download cap already does; wellness keeps its existing "a
  budget stop is not a failure".
- **The sweep:** athletes run concurrently, at most 4 at once (a pool, so a
  hung athlete holds one slot, not a batch). Each athlete's run is bounded by
  the run deadline, has its own result, and one athlete's throw or hang never
  reaches another's. Results stay keyed and ordered by athlete.
- **Pacing and backoff, unchanged:** within one athlete's run requests stay
  sequential; the 401 renewal, which statuses are retryable, and the Mac's 60 s
  between failed passes are as before. Concurrency is only across athletes,
  each on their own key.
- **Residual:** more than 4 server-pulled athletes whose Garmin all hang at once
  could outlast one worker; the later ones are reached by the next hourly
  sweep. Today the server sweep pulls no one (the owner's connection is
  `pull_mode = 'mac'`).

## ST-44 / BE-077: every bookkeeping write is checked

`store.ts` already throws on a failed write. The gaps are in the callers: the
sweep's `writeStatus(...).catch(() => {})`, and in `runGarmin` a failed status
write either escaped the run (the first `last_attempt_at` write, the pre-listing
`activities_pending_from` save, the outcome write: a /poll answered 500 with
the run's counts lost, and a Mac backfill crashed) or was reported as a data
failure of whichever stage it sat in. The token cache save and drop escaped the
same way.

- **One checked path.** Every `integration_status` write in a run, and the token
  cache save and drop, goes through one helper that never throws: a failure is
  recorded in `bookkeeping_errors` (reported to Sentry when it is ours) and the
  stages carry on, since every import is idempotent.
- **Repair.** The fields of a status write that failed are re-sent with the
  run's outcome write, so a transient failure mid-run is caught up in the same
  run. A field written again later in the run is dropped from the repair.
- **Outcome.** A new run status, `partial`: every data stage succeeded, at least
  one bookkeeping write failed. `retryable: true`; `status_saved` says whether
  the outcome write (carrying the repair) landed. A partial run never writes
  `last_success_at`: it writes `last_error` ("status bookkeeping failed ...; the
  data this run fetched is saved and the next run repeats the bookkeeping"),
  so `v_integration_health` shows it failing until a clean run. /poll and
  /backfill answer **503** for `partial`, with the counts of what was saved. A
  failed run keeps `failed` and lists its bookkeeping errors beside its errors.
- **The sweep's own catch** checks its status write: a failure is captured,
  logged in the sweep line and returned as `status_saved: false`.
- **Retry does not duplicate.** The retry is simply the next run: activities by
  `(user, source, external_id)`, wellness by `(user, day, source)` upsert, scale
  readings by sample id; a token the cache failed to keep is minted again.
- **Mac:** `pull.ts` treats `partial` like a retryable failure (still pending,
  wait 60 s, pass again) instead of ending the backfill.

## ST-45 / BE-078: known routes, bounded and validated bodies

- **Routes:** POST `/sweep`, `/poll`, `/backfill`, `/upload`, `/mac`,
  `/mac/file` (GET `/health` in `index.ts`). Any other path is **404** whatever
  the method; a known route with another method stays 405. A POST to the
  function root no longer runs a poll.
- **Bodies:** `/upload` (25 MB plus 64 KiB of multipart framing), `/mac` (2 MiB)
  and `/mac/file` (25 MB) were already bounded; `/sweep` never reads its body.
  `/poll` and `/backfill` now read at most **4 KiB**: a declared
  `Content-Length` over it is 413 before a byte is read, a streamed body over
  it is 413. An empty body is no options (a bodyless poll and the documented
  `-d '{}'` backfill both work, whatever the content type). Anything else must
  be a UTF-8 JSON object: malformed is **400**. `/poll` takes no fields;
  `/backfill` takes only `since`. All of it runs after the ST-141 charge (as
  that change ordered it) and before the run claim or any Garmin request.

## ST-46 / BE-079: the backfill window, and repeats

- **Window:** `since`, when present, is a `YYYY-MM-DD` day or an ISO 8601
  instant with a zone, at most 40 characters, a real calendar day, and its UTC
  day within **400 days back** (`FLOOR_DAYS`, the server's existing reach)
  **through tomorrow** (a local day can run ahead of UTC; the same bound as the
  `/mac` validators). Outside it is **400** naming the earliest and latest day
  and pointing older history at the Mac backfill; it is no longer silently
  clamped. Inside the earliest day, the start is clamped to the instant 400
  days back, as `runGarmin`'s floor already does. No `since` is the 400-day
  default, as `docs/setup.md` documents.
- **Mac backfill:** `run.sh backfill --since` must now be a real day between
  2000-01-01 (the `/mac` routes' earliest) and tomorrow; the backfill itself is
  unchanged and still bounded by its pass count and per-pass limits.
- **Frequency, what ST-141 already covers:** at most 200 requests per athlete
  per local day across /poll, /backfill and /upload (and 256 MiB of uploads),
  charged atomically before any body is read; `/mac` and `/sweep` exempt.
- **What overlap dedup already covers:** a repeat after a finished run lists
  the 48 h overlap and downloads nothing already held; a repeated wellness
  backfill keeps its checkpoint. A sequential repeat costs about ten Garmin
  requests.
- **What was missing:** *synchronized* repeats. N requests at once start N runs
  that each mint a token (when none is cached), list, and download the same
  activities not yet held: dedup stops duplicate rows, not duplicate Garmin
  calls, so a burst inside the daily budget could still reach Garmin's rate
  limit for the account (and with it the hourly sweep), and concurrent runs
  race their checkpoint writes (`wellness_through` could move backwards). Added:
  **one server run per athlete at a time.** Before a run starts, an atomic claim
  sets `integration_status.last_attempt_at` only if the last attempt is older
  than the **150 s lease** (the 120 s run budget plus the bookkeeping after
  it). One conditional `UPDATE` serialises on the row, so of N simultaneous
  requests exactly one runs; the rest get **429** with `Retry-After` (seconds
  left on the lease) and `result.status = "busy"`, and Garmin is not called.
  The sweep claims too (a busy athlete is skipped that hour); the Mac pull is
  unaffected (its own lock, `lock.ts`, and a `mac_pull` answer before any
  claim). No migration: a missing status row is created first with
  `on conflict do nothing`.

## Added in review: the sweep stops asking with a key Garmin rejected

Found while specifying ST-48 (`docs/superpowers/specs/2026-12-09-endurance-provider-lifecycle.md`,
PR #214): `store.ts` `garminUsers` selects every enabled server connection
whatever its last error, so the hourly sweep calls Garmin forever with a key
Garmin refuses. This takes the narrow part of that spec's retry policy ("the
schedule skips the connection until its key fingerprint changes or the
athlete taps Try again"), and nothing else of the lifecycle.

- **Only a refused key counts:** HTTP 401 or 403 at the token exchange
  (`GarminKeyRejected`), not a refused bearer on a data call (a fresh mint can
  cure that) and not a transient failure.
- **The mark:** the refused run's outcome write carries
  `last_result.credential_rejected = { at, http_status, key_tag, note }`. The
  status row is owner-readable, so it holds a 16-hex tag of the key
  (`rejectedKeyTag`: SHA-256 domain-separated from the token cache's
  fingerprint), never the key or that fingerprint.
- **The skip:** the sweep (`syncGarmin` with `scheduled`) reads the configured
  key from Vault (a database read, not a Garmin call) and, while its tag
  matches the mark, returns `skipped` without claiming a run or calling
  Garmin, and writes `sweep_skipped_at` into the mark, so the skip is visible
  in `integration_status.last_result` every hour and `last_error` still says
  why. A changed key (a new Vault value or secret name) runs at once.
- **Retry stays possible:** `/poll`, `/backfill` and the Mac pull never pass
  `scheduled`. Any run that gets past the key exchange writes a new
  `last_result` and clears the mark; a run refused again re-marks it.
- No migration. ST-48's P1 can move the mark into its lifecycle state.

## Tests

`supabase/functions/endurance-sync/hardening.test.ts` (new), fixtures and
mocks only, no network:

- BE-076: a hanging activity list fails the run retryably within the activity
  deadline, keeps the pending start, and wellness and weight still land; a
  wellness request in flight is cut off at the stage deadline; a deadline that
  passes between downloads defers the rest without an error; a sweep with one
  athlete whose Garmin never answers returns the other athlete's result, and
  that result is written before the hung run ends.
- BE-077: a failed `last_attempt_at` write does not stop the run and its field
  is repaired in the outcome write; every status write failing gives `partial`
  with the counts saved, `status_saved: false` and HTTP 503; a failed outcome
  write never stamps `last_success_at`; the retry re-imports nothing (one
  activity, same wellness and weight rows) and ends `ok`; a failed token cache
  save is partial and the next run mints again; the sweep's failed status write
  is reported, not swallowed; the Mac backfill keeps passing after a partial.
- BE-078: unknown POST paths and the function root are 404 and resolve no user;
  oversized (declared and streamed) is 413, malformed JSON, a non-object, a
  field /poll does not take or an unknown /backfill field is 400, each before
  any Garmin call or status write; a bodyless poll and `-d '{}'` backfill run.
- BE-079: a `since` older than 400 days, in the future, not a real day or not a
  date is 400 before any Garmin call; the earliest day and an ISO instant are
  accepted; ten simultaneous polls start one run (one token, one listing) and
  nine get 429 with `Retry-After`; after the lease another run starts;
  `supabaseStore.claimRun` is an insert-if-missing and one conditional update,
  and a database error never claims; the sweep skips a busy athlete; the Mac
  backfill refuses an out-of-range `--since` and its path still completes.
- Rejected key: the sweep marks a key refused at the token exchange, skips it
  an hour later without a Garmin call and records the skip; a manual /poll
  still asks, and once Garmin takes the key it clears the mark and the sweep
  runs again; a changed key runs at once; a 503 at the token exchange is never
  marked; the Mac's `runGarmin` path keeps trying.
- `sync.test.ts` "handler: backfill is clamped to 400 days" becomes "handler:
  backfill reaches 400 days; an older since is refused, not clamped (BE-079)".

Register: BE-076 to BE-079 move to `completed_code` (the register has no
`partial` status) with live acceptance pending, each with an operator channel
in `scripts/acceptance/manifest.mjs`; ledger row A-157 is `fixed with test`.

Commands (run in the foreground, `nice -n 19 taskpolicy -b`):

```bash
cd supabase/functions/endurance-sync && deno check index.ts && deno test --allow-env --allow-read
cd scripts/garmin-mac && deno check --config ../../supabase/functions/endurance-sync/deno.json pull.ts \
  && deno test --allow-read --allow-write --allow-run --allow-sys=hostname lock.test.ts
node scripts/build-exercise-seed.mjs && node scripts/check-invariants.mjs --base origin/main
node scripts/write-inventory.mjs --check
node scripts/validate-issue-register.mjs && node scripts/check-release-ledger.mjs
```
