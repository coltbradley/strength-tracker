# Audit B: shared Swift packages, Mac app, native sync design

Read-only. Pinned: origin/main d8fb384 (worktree `/private/tmp/claude-501/s/903824251642/scratchpad/audit-main`); PR #86 head 5da7641 (`feat/sync-pull`, open, CI green, not merged); PR #43 head b3145ce (draft, iPhone v0) read only for context. Spike tag `archive/spike/native-sync-server` 2473f2f.

Everything I ran was in scratch copies under `/private/tmp/claude-501/s/903824251642/scratchpad/` (`pr86/`, `ui-copy2/`, `bench/`). Nothing in the repo or production was touched.

## 1. Test results (CommandLineTools Swift 6.4, no Xcode)

Toolchain: `swift-driver 1.168.6, Apple Swift 6.4, arm64-apple-macosx26.0`, `xcode-select -p` = `/Library/Developer/CommandLineTools`. `xcodegen` is not installed and `/usr/bin/xcodebuild` is the CLT stub, so **the Mac app target (`native/Mac`) could not be generated or built**. Nothing about its Info.plist, entitlements, signing or linking is verified.

| Package | Command | Result |
| --- | --- | --- |
| StrengthCore | `swift build` | Build complete (23.7 s). One linker warning: search path `/Library/Developer/CommandLineTools/Developer/Library/Frameworks` not found. |
| StrengthCore | `swift test` | When it compiles: `Test run with 8 tests in 2 suites passed` (JSNumberTests 4, SharedVectorTests 4; replays all 28,410 vectors in 10 files; exit 0). |
| StrengthCore | `swift test`, repeated | **Intermittent environment failure.** About every other run (observed fail, pass, fail, pass; and pass, fail earlier) the test target does not compile: `external macro implementation type 'TestingMacros.SuiteDeclarationMacro' could not be found ... plugin for module 'TestingMacros' not found` (86 such errors, exit 1). Same source, same command. This is the CLT toolchain's macro plugin lookup, not the code. The README says the package was only tested on Linux; this is the first Apple-platform evidence and it is mixed. |
| StrengthUI | `swift build` (whole package) | **Fails**: `GarminScreen.swift:14-18 external macro implementation type 'SwiftUIMacros.StateMacro' could not be found for macro 'State()'; plugin for module 'SwiftUIMacros' not found`. The SwiftUI target needs Xcode's macro plugins. `swift test` on the package fails for the same reason (exit 1). |
| StrengthUI | `swift build --target X` | StrengthReads, StrengthPresentation, GarminDelivery each build. StrengthUI (SwiftUI) fails as above. |
| StrengthUI | `swift test` in a scratch copy with the SwiftUI target removed (`ui-copy2`, plus `scripts/` copied because Garmin tests read `../../scripts/garmin-workouts/examples`) | When it compiles: StrengthReadsTests 13 tests in 2 suites pass; StrengthPresentationTests 15 in 7 suites pass; GarminDeliveryTests 5 in 2 suites pass. **33/33 pass**, exit 0. The same TestingMacros flake hit 2 of 3 runs. Also, `swift test` on the native backend fails with `no such module 'Testing'`. |

So: 8 + 33 = 41 Swift tests pass on this machine when the toolchain cooperates; the SwiftUI layer (AnalysisScreens, GarminScreen, ReadView, the whole Mac target) is **unverified by any compiler I could run**. No CI workflow runs any Swift (finding B-8).

PR #86 (server half), run at 5da7641 against local Postgres 17.12 (Homebrew), after `node scripts/build-exercise-seed.mjs` and `npm ci`: `node --test scripts/sync-pull.test.mjs` = **20/20 pass** (17 on PGlite, 3 on a real cluster: RLS parity for three users, out-of-order commit, 8-writer stress), 4.1 s. It needs `LC_ALL=en_US.UTF-8` on macOS or the temp cluster fails to start (`postmaster became multithreaded during startup`). I started `view-perf.test.mjs` but stopped it (slow); its budgets are not verified by me.

## 2. Findings

Severity = impact x likelihood for this project (two real lifters, public repo, RLS is the boundary, native apps not yet shipped).

### Mac app and read contract

**B-1. The Mac app cannot show real data: no sign-in, hardcoded fixtures.** high (blocker for "usable"), confidence high.
- `native/Mac/Sources/StrengthMacApp.swift:21` `MacRootView(reads: FixtureReads(), usingFixtures: true, delivery: NotBuiltDelivery())`. No auth client, token source, config (URL, anon key), or on-disk `ReadCacheStore` exists. `PostgRESTAnalysisReads` is complete and unit-tested with a stub transport but is never constructed by the app. The header comment and `native/README.md` ("What is not built yet") say the same.
- Consequence: every screen shows "Sample data" until sign-in lands. This is the known state, not a regression.
- Verify: read the file; no other source in `native/Mac/Sources`.

**B-2. Lift-trends offline cache can never hit; cache keys grow without bound.** medium, confidence high (by reading; not executed).
- `StrengthMacApp.swift:105` passes `since: Self.iso(now.addingTimeInterval(-26 * 7 * 86_400))` where `now = Date()` is taken on every `detail` evaluation (line ~97) and `iso` is second-precision (`:116`). `PostgRESTAnalysisReads.swift:81` keys the cache `"mac:trends:\(since)"`.
- Failure: each refresh uses a different key. When the network is down, `cached()` looks up a key that was never written, returns nil, and the screen says "Nothing to show" instead of "Offline. Showing what was saved ...". On a persistent cache, every fetch adds a new row.
- Fix shape: key on a day-rounded window (or on `limit`-style stable inputs), or pass a stable window start (local date) instead of an instant.
- Verify: unit test with two `liftTrends(since:)` calls one second apart against a failing transport after a good one.

**B-3. Read cache is not owner-scoped in the key; protection depends on a per-account store that does not exist for the Mac.** medium, confidence medium.
- `Cached.swift:29-35` `ReadCacheStore` has `put/get` by string key only; the only implementation on main is `InMemoryReadCache`. Keys (`PostgRESTAnalysisReads.swift:63,81,106,125`) carry no user id. The iPhone v0 (PR #43 `ReadCache(directory:ownerId:)`) isolates by file name `cache-<ownerId>.sqlite`, which the comment at `Cached.swift:29-31` relies on.
- Failure: if the Mac wires one cache file (or a shared in-memory instance across a sign-out/sign-in), account B is served account A's training history as "Offline" after a failed fetch. Also `get()` swallows the "not signed in" refusal and serves cache (`:176-179`, `:199-212`), so a signed-out app shows the last user's data.
- Consequence: cross-user data display on a shared Mac. Not an RLS bypass (data came from the earlier user's own session), but violates spec section 7 "one database file per account".
- Verify: when sign-in is added, add a test that switching `ownerId` never serves the other's key.

**B-4. "Today", week grouping and the calendar window use the Mac's zone, not `app_tz`; nothing refreshes at midnight.** medium, confidence high.
- `StrengthMacApp.swift:72` `private var timeZone: TimeZone { .current }` with the comment saying `app_tz` should replace it; `:96-97` derive `today` and the calendar range from it. The server's `v_phase_state` computes `today` in `app_tz(user)` (migration `20261207030100_phase_transitions.sql:291`), and AGENTS.md says the PWA uses the device clock but views use `app_tz`.
- `ReadView.swift:51` `.task(id: reload)` only re-runs on the manual refresh command, so a window left open past midnight keeps yesterday's "today" badge and calendar range. Spec section 7 requires a recompute at midnight and on significant time change.
- Consequence: a day badge ("Today" / "Not done") off by one near midnight or when the Mac's zone differs from the profile; "Current phase" from the server and "Today" from the Mac can disagree.
- Verify: set the Mac zone to a different zone from `user_config.tz` and compare with `v_plan_workouts`.

**B-5. History: possible oversized request URL, a hard 200-session cap, no paging.** low-medium, confidence low-medium (URL limit is unverified).
- `AnalysisScreens.swift:27` fixes `history(limit: 200)`. `PostgRESTAnalysisReads.swift:69-71` sends one `session_id=in.("<uuid>",...)` filter; `inList` (`:155-158`) quotes each id and `queryValueAllowed` percent-encodes the quotes, so each id costs about 42 bytes: 200 ids is about 8.6 KB in the request line. Common gateway request-line limits are 8 KB (inference, not tested against Supabase's gateway).
- Consequence: History could fail with 414 once a user has 190+ sessions in the page, and then shows the stale cache with "Couldn't refresh". Independently, a lifter with more than 200 sessions cannot see older history; there is no "load more" and no session detail (rows show only counts).
- Fix shape: page by `started_at` keyset in chunks of 50, or read counts with `session_id=in` batches of 50, or a view joining counts.
- Verify: real account with 200 sessions, or a stubbed length assertion on `request(...).url`.

**B-6. An unfinished session shows "In progress" forever.** low, confidence high.
- `History.swift:48` `isOpen: s.endedAt == nil`. The PWA's overnight sweep may complete orphan sessions; the Mac has no sweep and does not need one, but it also does not say "stale" for a session started weeks ago.
- Consequence: cosmetic; misleading, not wrong data.

**B-7. Native packages have no CI.** medium, confidence high.
- `grep -l 'swift\|native/' .github/workflows/*.yml` returns nothing. `parity-ledger.md` open item 2 says "Not wired in this change". The vectors in `/vectors` are "the spec", but a change to `pwa/src/lib` that regenerates them is not checked against Swift by any automated job, and the 41 tests above run only when someone runs them.
- Consequence: silent divergence between the TypeScript and Swift rules is the exact risk the spec section 3 says CI must fail on. Also `native/Mac/build.sh` was never run in CI, so "the Mac target builds" has no evidence anywhere.
- Fix shape: a macOS runner job for StrengthCore/StrengthUI tests (and one Linux job with the swift:6.0 image, which the README already describes).

**B-8. Docs lag the draft PR: StrengthStore and StrengthSync are "Not started" on main but exist in PR #43.** low, confidence high.
- `native/README.md` layout table. PR #43 (`claude/native-iphone-v0-b453d2`, 100 files, +15,269) has `StrengthStore` (GRDB `MutationLog`, `ReadCache`, payloads, session writes) and `StrengthSync` (`UploadWorker`, `PostgRESTTransport`, `Classify`, plans, coach, fetch-and-cache `Reads`). It is a **fetch-and-cache** client, not the local-first synced-table store of the spec, and does not call `sync_pull`. This matters for planning: the mutation log and upload worker are largely done; the synced local store, overlay projection, local views and the pull apply loop are not started anywhere.

### StrengthCore fidelity

**B-9. `JSNumber.parse` is looser than `Number(s)` in a few spellings.** low, confidence medium.
- `JSNumber.swift:~90-102` trims with `.whitespacesAndNewlines` (includes U+0085, excludes U+FEFF, the reverse of ECMAScript's `StrWhiteSpace`) and then `Double(t)`, which accepts hex-float forms such as `0x1.8p1` and a trailing `.`; `Number("0x1.8p1")` is `NaN`. The doc comment admits it is not a general parser.
- Its only caller is `DisplayLoad.swift:63`, parsing `formatLoad`'s own output, so there is no reachable divergence today. Keep it from growing callers.

No other deviation found (see clean checks).

### Sync design, server half (PR #86)

Verdict first: the central concurrency design is correct. See the reasoning in "Clean checks". The findings below are design gaps and operational risks, not a failure of the watermark.

**B-10. The ledger-row-as-overlay-watermark guarantee does not hold under the documented client usage.** medium, confidence high (demonstrated).
- Spec section 4: "its arrival proves the data arrived ... sync checkpoints are transactionally consistent". The PR's contract section 3 repeats: "a `client_mutations` ledger row arrives in the same page as the rows its mutation wrote" and section 4 says "Keep one cursor per group you pull separately", with `client_mutations` in its own stream `my_mutations`. Two ways it fails:
  1. Separate stream groups: a `my_mutations` pull returns the ledger row while `my_training` has not been pulled.
  2. Compaction: `sync.changes` keeps one entry per row. If a later transaction touches the same row (another device, a second mutation), that row's entry moves to the later txid while the ledger entry stays, so the two sort onto different pages when the page boundary falls between (`sync_pull.sql:123-138` extends only within one txid). CodeRabbit raised this on the PR as well.
- Evidence (my run on PG17, scratch DB, user A; baseline cursor then one transaction M = `update sessions` + `insert client_mutations`, then another update to the same session):
  ```
  --- all streams, p_limit=1
  page 1 [ 'client_mutations' ] done=false
  page 2 [ 'sessions' ] done=false
  --- separate stream groups: my_mutations first
  my_mutations group: [ 'client_mutations' ] done=true
  my_training group: [ 'sessions' ] done=true
  ```
  (script `/private/tmp/claude-501/s/903824251642/scratchpad/bench/splitdemo.mjs`).
- Consequence: a client that drops an overlay when the ledger row arrives will, for one page or one group round, show the lifter's own accepted edit as gone (LAST SET, a correction, a plan change) until the data lands. It heals; it is not data loss. It breaks the "never claim state we cannot prove" posture of the receipts.
- Fix shape (inference): pull `my_mutations` first, then the data groups, and drop an overlay only at the end of a round (a `done: true` page), never per page; or drop only when the synced row for that exact key exists locally. Write this rule into the contract and give the Swift engine a test for it. Contract section 3's "small transactions stay whole" should say "within one page call and one stream list".
- Verify: rerun the script above; add a Swift scenario test once StrengthSync exists.

**B-11. No schema-version or epoch in the pull contract.** medium, confidence medium (inferred from the contract and migration text).
- Two gaps. (a) Schema change: a later migration that adds a column with a default writes no `sync.changes` entry, because no row is touched; local rows keep NULL while the server returns the default for the same rows. A migration that backfills with `update` does produce entries (the no-op filter compares whole rows). The contract (`2026-12-08-sync-pull-contract.md`, section 2) says `r` is `to_jsonb(t)` and says nothing about unknown columns, dropped or renamed columns, or a forced re-pull on schema bump. (b) Restore: the cursor is a bare `xid8`. After a logical restore, `pg_upgrade`-less migration to a new cluster, or PITR to an earlier point, transaction ids restart or rewind while devices hold watermarks (and `sync.changes.txid` values) from the old timeline. New writes get xids below the device's `w`, `txid >= w` filters them out, and the device silently stops receiving changes (no error, no reset). Neither the contract nor the horizon covers this.
- Consequence: silent staleness after an operator action that is plausible in the project's life (database restore after an incident; a new Supabase project).
- Fix shape: put a server epoch in the cursor (e.g. `pg_control_system().system_identifier` plus a `sync.epoch` uuid regenerated by restore tooling and by migrations that need a re-pull), and answer `reset` on mismatch; add `schema_version` to the response so the client can reset a stream.
- Verify: in a scratch cluster, dump/restore the database, run writes, and pull with a pre-restore cursor.

**B-12. Resumed first round is exempt from the retention check.** low, confidence high on the mechanism, low on likelihood.
- `sync_pull.sql:101` and `:159` test `v_w > 0 and v_w <= v_hz`; a first round carries `w = 0` through all continuation cursors, so it never resets. If a device pauses mid-initial-sync, a row it already stored is hard-deleted, and the tombstone is pruned (90 days) before it resumes, it keeps a ghost row forever. Requires more than 90 days between a paused initial sync and its resume. Also raised by CodeRabbit. Fix: stamp the first round's snapshot in the cursor and check it.

**B-13. Write-path cost on hosted Supabase is unmeasured, and there is no off switch.** low (today's scale), confidence medium.
- My measurement on local Postgres 17.12, `fsync=on`, no Realtime schema, 1,500 single-row `sets` inserts per arm, trigger `zz_sync_ins` disabled vs enabled: 0.109 vs 0.131 ms and 0.096 vs 0.123 ms per insert (+0.022 to +0.027 ms, +20 to +29%). Bulk insert of 2,000 sets in one statement: 46.3 vs 64.6 ms (+40%). The PR's own budget is "<= 3 ms on PGlite".
- Not measured by anyone: `realtime.send` (an extra insert into `realtime.messages` per write transaction per recipient, inside the writer's transaction), contention on `sync.change_seq`, and index churn on `sync.changes` (three indexes; hot rows such as `user_config` are non-HOT updated on each touch). Disabling the client pull does not stop the triggers (`CodeRabbit security review`), and there is no documented rollback. The spike listed "benchmark trigger overhead during bulk import" as open item 4; it is still open.
- Consequence: existing PWA and MCP writers start paying on merge. At two users the absolute cost is negligible.
- Verify: `supabase start` locally with Realtime, repeat the benchmark (`/private/tmp/claude-501/s/903824251642/scratchpad/bench/trigbench.mjs` has the harness).

**B-14. Cursor tamper and misuse affect only the caller; one footgun.** low, confidence high.
- `sync_pull.sql:83-89` parses `w`, `nw`, `t`, `s` from client JSON with a catch-all `22023`. A client can set any watermark; it only changes what that user's own pull returns, because the recipient filter is `c.user_id = v_me or v_all` (`:111,:116`) and rows come back through RLS (invoker). A mis-routed entry yields a tombstone (test 13). Footgun: `p_streams => '{}'` is accepted (no unknown stream), selects no tables, and returns `done: true` with an advanced `w`. A client that commits that watermark for a group would skip that group's changes. Self-inflicted; add `cardinality(p_streams) > 0`.

**B-15. Contract and test-portability drift.** low, confidence high.
- The decision entry (2026-12-08) says the concurrency proof "uses a throwaway Postgres 16 cluster built from the runner's preinstalled binaries"; `ci.yml` actually uses a `services: postgres:16` container with `SYNC_PG_URL`. The local fallback needs `LC_ALL` on macOS (see section 1). Neither affects correctness.

### Native sync, general

**B-16. The Swift half of the chosen design is unmeasured; the decision itself says to revisit "with numbers".** medium, confidence high.
- The spike's performance figures are server-side, same host, no network: 30k-set user, initial sync 1.7 to 1.85 s on PG16, 2.1 MB gzip, first screen 221 ms. The Swift apply loop (GRDB writes of about 43,500 rows, JSON decoding of 23.7 MB, local view maintenance), Realtime delivery on a real Supabase project, and the 8-second `statement_timeout` for `authenticated` on large pages (inference: not tested) are all unmeasured. `docs/decisions.md` 2026-12-07/08 and `FINDINGS.md` both call this out. Nothing here argues against (B); it is the largest remaining uncertainty.

## 3. Mac app: what exists, what is real

Screens in `native/StrengthUI/Sources/StrengthUI/` and `Mac/Sources/StrengthMacApp.swift` (4 panes): History (sessions grouped by Monday-start week, counts, duration, session RPE), Lift trends (Swift Charts per exercise from `v_session_best_e1rm`, 26-week window, unit-aware), Season (live plan lanes strength/running over `plan_phases`, current phase from `v_phase_state`, plus a Table of planned days with state DONE/SKIPPED/DRAFT/TODAY/PLANNED/NOT DONE), Garmin (placeholder, `NotBuiltDelivery`). Settings: load unit only. A "Refresh" menu command.

| Piece | Fixtures or real |
| --- | --- |
| All four panes in the shipped app | Fixtures (`FixtureReads`, labelled "Sample data") |
| `PostgRESTAnalysisReads` | Real HTTP code, unit-tested with a stub transport; never instantiated by the app |
| Presentation models (`History`, `LiftTrends`, `Season`, `Dates`, `Freshness`) | Real logic, 15 passing tests, Linux-safe |
| Garmin delivery | Contract only; the Swift port of `fit-workout.mjs` and MTP is not started |

The read contract `AnalysisReads` (`history(limit:)`, `liftTrends(since:)`, `season()`, `calendar(from:to:)`, each returning `Cached<T>?`) is a coherent seam and the right one: the iPhone's `StrengthSync` is meant to share it. What must become real for a first real-data build:
1. Sign-in (supabase-swift `AuthClient`, Keychain storage, refresh; a 401 whose refresh threw stays retryable) and an `accessToken` closure for `PostgRESTAnalysisReads`; URL and anon key through an xcconfig (PR #43 already has `Secrets.example.xcconfig`).
2. A persistent, per-account `ReadCacheStore` (PR #43's GRDB `ReadCache` already conforms), file-protected as in the spec.
3. `app_tz` read from `user_config` (a PostgREST select, or the synced row later) and a midnight/significant-time-change refresh (B-4).
4. Fix B-2 (stable trend window), B-5 (paging and URL size).
5. Build and sign on a machine with Xcode (the Mac mini): XcodeGen project generation, sandbox entitlements (`network.client` is already declared), first run against a real account.
6. For "daily" use beyond read-only analysis (spec section 8: plan editor, coach thread): a plan editor needs the unported `entries`, `sections`, `sessionOrder`, `planChanges`, `prescriptionCopy`, `loadStyle`; plan edits and mutations already exist as `PlanEdits`/`MutationContractTransport` in PR #43; a session detail drill-down (sets, voids, notes) is absent; coach, bodyweight, check-ins and goals screens are absent.

Auth is the only hard blocker; owner-scoped caching and `app_tz` follow from it.

## 4. Sync design soundness (server half)

### Change ordering and the visibility gap

- Order: `sync.changes (user_id, tbl, pk) primary key`, columns `txid xid8` (the writing transaction, `pg_current_xact_id()`) and `seq bigint` (`nextval('sync.change_seq')`, tie-break). Keyset is `(txid, seq)` on `changes_cursor (user_id, txid, seq)`. Neither a timestamp nor a sequence is the cursor.
- The gap: commit order is not xid order. The pull records `nw = pg_snapshot_xmin(pg_current_snapshot())` at round start (a separate statement before the page scan, `sync_pull.sql:84`), pages `txid >= w`, and hands back `nw` as the next `w` only when the round is done. Reasoned check: every transaction not visible to the round's scans was in flight at the start snapshot (so xid >= xmin) or started later (xid >= xmax >= xmin); xids are assigned at first write and `pg_current_xact_id()` is the top-level xid, so subtransactions cannot lower it. Compaction can move an entry's txid backward when a lower-xid transaction records after a higher-xid one committed, but such a transaction's xid is still >= `nw`, so the next round (from `nw`) reads it. The out-of-order test and the 8-writer stress test (0 missed vs a naive cursor missing 87 to 146 in the spike) exercise this on a real server.
- Read-your-writes: a pull started after `apply_mutation` returns sees its committed entries.
- Cost of the design: the watermark is held back by any long-running write transaction (only transactions with an assigned xid hold xmin), which means re-delivery, not loss. Re-delivery is idempotent by contract.
- Residual: restore or timeline change (B-11), page boundary versus compaction (B-10).

### Deletes, voids, soft deletes, plan locks, visibility

- Hard delete: the entry outlives the row; the pull reads the row through RLS, finds none, returns `r: null`. Verified by tests 4 and 17 (and parity runs on PG).
- Cascades and `on delete set null` updates: statement-level triggers fire for RI actions, so cascaded deletes and nulled FKs are captured (inference from PostgreSQL behavior; test 4 covers explicit deletes, validate-db covers trigger presence).
- Voids and discards: `set_voids` and `sessions.discarded_at` are ordinary rows in `my_training`, shipped with the discarded rows included; the client must apply `v_live_sets` semantics locally (spike finding, still open client work). Only `activities` has a stream filter (`discarded_at is null and duplicate_of is null`); a row failing the filter is a tombstone.
- Plan-lock and history triggers: they reject writes server-side; rows that did change are captured as updates. A pull never touches those rules.
- RLS visibility change without a row change: only the `exercises` case matters (custom exercise ownership). `exercise_owners` carries its own capture triggers (`cap_exercise_owners`) that route the exercise key to the old and new owner, so a move arrives as a tombstone for one and a row for the other. A shared (non-custom) exercise goes to `sync.everyone()`; another user's custom exercise is never routed to the caller and would read as a tombstone through RLS anyway.
- Another user's data: `sync.pull` is `SECURITY INVOKER`; recipient filter is `c.user_id in (auth.uid(), everyone)`; `sync.changes` has RLS (own plus everyone, select only); validate-db asserts no definer in `sync` or `public.sync_pull` is executable by anon or authenticated and that `sync.changes` columns are exactly `user_id,tbl,pk,txid,seq,changed_at`. A routing bug leaks at most a key.

### Prune horizon and old clients

- `sync.prune(90 days)` deletes only entries whose row is no longer visible to the recipient (hard-deleted, filtered out, moved, owner gone) and older than 90 days, plus entries for unregistered tables; live rows keep their entries forever, so a pull from `{}` is always complete. It raises `sync.horizon.pruned_through` to the highest deleted txid in the same transaction. A cursor with `0 < w <= pruned_through` gets `reset: true` and an empty cursor; the check is made before and after the scan to cover a prune committing mid-call. The scheduled job exists only when `pg_cron` is present. Client response on reset is documented (clear the streams asked for, pull from `{}`). Exception: B-12.
- The log grows with row count, not with time; one backfill entry per existing row at migration time.

### Cursor format and tamper resistance

Plain JSON `{w, nw, t, s}` with decimal strings; opaque by convention only, not signed. Safe because nothing the cursor says can widen what the caller may read (B-14).

### Coverage

The registry has 47 synced tables in 8 streams plus `exercise_owners` as routing-only; 17 tables are `never_sync` with a reason. validate-db fails if a `public` table is in neither, so new tables cannot slip in. Tables named in the native spec section 6 or in decisions that do not exist in any migration yet (`benchmark_efforts`, `zone_sets`, `planned_efforts`, `workout_deliveries`, `fuel_presets`, `athlete_training_prefs`, `adaptation_outcomes`) will each need registration in the migration that creates them; the check enforces that. `daily_readiness` and `readiness_fields` were dropped as the spec says. Views are not synced (local port or RPC and cache), consistent with spec section 6.

### Tests and CI wiring

`scripts/sync-pull.test.mjs` (20 tests: parity vs RLS, incremental deletes/ownership moves/library edits, no-op update, resumable paging after every page, small-transaction grouping, stream filters, read-only transaction, anon refusal, change-log RLS, mis-routing, deliberately broken filter must fail, pings, retention/reset, key encoding, and three real-Postgres concurrency tests), plus validate-db "ST-136" catalog checks and parity on its own dataset, plus view-perf probes. `ci.yml` adds a `postgres:16` service and a dedicated step with `SYNC_PG_URL`; under `CI=true` the concurrency tests fail rather than skip. Gaps: no test for restore/epoch, schema evolution, the receipt/data split across a page boundary, or a paused-then-resumed first round older than the horizon; no Realtime delivery test (shimmed); no hosted-Supabase run.

### Compared with what the spike measured

Same design, productionised: statement triggers with transition tables instead of row triggers (cheaper for bulk), JSON-array composite keys instead of `|`-joined, `changed_at` plus retention (the spike left it open), manifest-checked classification. The spike's open items: Swift half (still open), Realtime ping on a real stack (still open), retention (now built), trigger overhead under load (partly: my local numbers in B-13; hosted still open).

## 5. StrengthCore fidelity and the parity ledger

Greps over `native/StrengthCore/Sources` (clean checks):
- `.rounded()` without arguments: none. The only `.rounded(...)` uses are `x.rounded(.down/.up)` inside `JSNumber.floor/ceil/round` and `ExactDecimal.rounded(_ places:)` (a custom method, half away from zero as Postgres `numeric`).
- `"\(double)"` or `.description` of a Double outside `JSNumber`: none. All number printing goes through `JSNumber.string`. `Double.description` is used once inside `JSNumber.shortestDigits` (permitted, documented).
- Swift `Regex`/`NSRegularExpression`: none; `LoadEntry.isUnilateralName` is hand-matched.
- `min`/`max` of doubles: `JSNumber.min/max` everywhere; the two `Swift.min/max` uses in `SessionFocus.swift:142,145` are on integers.
- `lowercased()` in `LoadEntry.swift:23,31,95` before `jsStringEquals` (UTF-16 comparison): same result as `toLowerCase()` for the ASCII equipment names it matches.
- Force-unwrap `Double(text)!` at `ExactDecimal.swift:101` builds from digits it formatted itself; cannot fail for finite inputs (inference).
- StrengthUI presentation code formats loads only through `DisplayLoad` (`LiftTrends.swift:31-49`).

Vector replay: 28,410 vectors in 10 files, all pass when the target compiles. File and function sets are cross-checked by a test ("every vector file has a Swift module and vice versa"), and the README says an adapter-less function fails rather than skips.

Ledger share (from `native/parity-ledger.md` and `pwa/src/lib/*.ts` line counts of the 32 modules the spec lists, 5,130 lines): 10 modules touched, 1,824 TS lines (about 36 percent by lines). Of those, 5 are complete ("vectors pass": setLoad 468, displayLoad 214, plates 183, e1rm 23, rpe 65 = 953 lines, about 19 percent) and 5 are partial (units, loadEntry, corrections, sessionFocus, format). 22 modules are not started, including everything the plan editor and session screen sit on (`entries` 583, `sections` 402, `sessionOrder` 229, `loadStyle`, `loadPicture`, `prefill`, `templateLoads`, `setLine`, `restCue`, `record` 364, `calendar`, `setReceipt`, `finishedProof`, `planChanges`, `coachChanges`). The 1,766-line settings registry and the per-test ledger rows (about 184 cases for the ten modules) are not done. The Mac's current read-only screens need almost none of the unported logic; the Mac plan editor and the iPhone session need most of it.

## 6. Clean checks

- Watermark design is correct for out-of-order commit (reasoning above, and 3/3 real-Postgres tests pass locally).
- RLS remains the only read boundary: the pull is invoker, the log holds keys only, a mis-routed entry degrades to a tombstone (test 13), the manifest and trigger set are validated.
- Every public table is classified; the registry equals the harness manifest (test 1, validate-db).
- `sync.changes` is read-only to clients and exposes only the caller's and global entries.
- No SECURITY DEFINER function in `sync` or `public.sync_pull` is executable by `anon` or `authenticated` (validate-db).
- StrengthCore: no `.rounded()`, `"\(double)"`, Swift Regex or raw `min/max` of doubles in Sources.
- Columns the Mac reads exist: `training_plans.lead`, `plan_phases.modality/kind/sessions_per_week`, `v_phase_state` fields, `v_session_best_e1rm`, `v_session_set_counts` (checked against migrations).
- DayState precedence (DONE > SKIPPED > DRAFT > date) matches AGENTS.md; no adherence ratio computed.

## 7. Could not check

- Any compile or run of the Mac app target, the SwiftUI screens, XcodeGen output, entitlements or signing (no Xcode, no XcodeGen).
- Supabase Realtime delivery of the ping, `realtime.send` cost, statement timeouts, gateway URL limits (B-5) on a real project.
- Swift apply-loop cost and `StrengthStore`/`StrengthSync` correctness (PR #43 read only by file list and two files; not built or tested).
- `view-perf.test.mjs` budgets (stopped before completion).
- Restore/epoch behavior (B-11 is reasoned, not reproduced), schema-evolution behavior (reasoned).
- Behavior on Postgres 15 or 17 variants of Supabase's hosted images beyond local 17.12 and the CI 16 service.

## 8. Estimates (agent-assisted engineer-days, one person driving agents with review)

Assumptions: the server pull merges as is; PR #43's mutation log, upload worker and plan-edit transport are reused; a Mac with Xcode is available for builds; real-device and real-Supabase checks are included.

**A. Swift client half of sync plus local store** (StrengthStore local-first read side, StrengthSync pull): about 27 days (range 20 to 35).
- GRDB schema for the 47 synced tables with `_k` key columns and refusing triggers, generated from `sync.tables`/migrations: 4
- Pull engine: per-group cursors, page apply in one transaction, tombstones, reset, backoff, 401 semantics, Realtime private-channel ping, foreground/timer/after-mutation triggers, coalescing: 5
- Overlay projection from the mutation log, ledger-driven overlay drop with the B-10 rule, separate DB files plus `ATTACH`, per-account files, file protection: 6
- Local views ported with parity vectors (`v_live_sets`, `v_plan_workouts`, `v_resolved_prescriptions`, `v_session_set_counts`, `v_bodyweight`, e1RM/PR display port): 6
- Scenario tests ported from the 90-case outbox suite plus fault suite, load-sync harness on native: 4
- Real-device measurement, Realtime on a real project, fixes: 2

**B. Mac app usable daily with real data.**
- Read-only analysis as it exists today (History, Trends, Season) on real data: about 5 days (range 4 to 7): sign-in and Keychain, config, disk cache, `app_tz`, B-2/B-3/B-5 fixes, first Xcode build, signing and notarization on the Mac mini, a macOS CI job, a pass on real accounts.
- "Daily driver" as the spec's section 8 describes (planning first-class: plan editor with the unported entries/sections/ordering logic, session detail and records, coach thread, bodyweight and check-ins, goals, Garmin delivery if wanted): add about 25 days (range 20 to 35), more if it must work offline from the local store in A rather than read-through PostgREST.
- If the Mac stays read-through (no local store): total about 30 days. If it shares the local store: A + B-read-only + plan editor etc. is about 55 to 60 days, with the shared work done once for the iPhone.

## 9. Recommended next steps (short)

1. Merge #86 after: documenting the B-10 client rule (ledger first, drop overlays only at round end) and softening the contract's "same page" claim; adding an epoch and `schema_version` (B-11); rejecting an empty `p_streams`; stamping the first round (B-12).
2. Add a macOS and a Linux Swift job to CI (B-7) so the vectors guard both sides.
3. Mac: wire sign-in, a per-account disk cache, `app_tz`; fix B-2 and B-5 before the first real-account run.
4. Run the Swift apply loop against a real 30k-set account on a device before building the overlay and local views on top of it.
