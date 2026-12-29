# native/

The native iPhone and Mac apps (approved 2026-12-06). The design is
`docs/superpowers/specs/2026-12-06-native-local-first-design.md`; this
directory follows its section 3 ("Swift packages") and section 12 ("Moving
what exists to Swift").

Branch of origin: `feat/strengthcore-swift`.

## Layout

| Path | Package | Holds | State |
| --- | --- | --- | --- |
| `StrengthCore/` | `StrengthCore` | Domain types and the pure rules: load maths, display formatting, correction rules, round and rest maths, RPE scale, entries, sections, session order, load style, set receipts. Foundation only, no I/O, builds on Linux. | Built: 15 modules held to `/vectors` (`parity-ledger.md`) |
| `Packages/Sources/StrengthStore/` | `StrengthStore` | Local SQLite (GRDB): the per-account mutation log (pending, sending, acked, dead, held; never deleted), session writes and receipts, the per-exercise prefs (`ExercisePrefs`, synced as `set_exercise_pref`), the read cache, export. | Built, used by the iPhone app; builds and tests on Linux |
| `Packages/Sources/StrengthSync/` | `StrengthSync` | The upload worker on the mutation contract, `classify`/`deadKind`, reads, plan edits, open sessions, coach drafts; `Local/`, the app's side of the local store (ST-167). | Built, used by the iPhone app; builds and tests on Linux |
| `Packages/Sources/CoreBridge/` | `CoreBridge` | Re-exports StrengthCore to the app, plus the superset-round feed (`SupersetRounds`) and the session screen's load presentation (`LoadPresentation`: the PWA's `viewFor` and `loadPicture.ts` words). | Built |
| `StrengthStore/` | `StrengthStore` | `SyncedStore`: the account's synced rows and cursors in SQLite (GRDB), one file per account, and the local views screens read. Later: mutation log, overlay projection, export and repair. | Built: the store and its views. The iPhone app reads it behind a switch, off by default |
| `StrengthSync/` | `StrengthSync` | `SyncPull`: the pull engine over `sync_pull`. Later: the Realtime ping and the upload worker. | Built: the pull. The iPhone app runs it behind the same switch |
| `StrengthUI/` | `StrengthUI` | The read contract (`StrengthReads`), sign-in (`StrengthAuth`), pure view models (`StrengthPresentation`), the Garmin delivery seam (`GarminDelivery`), the iPhone's own Garmin sync (`GarminPull`) and SwiftUI screens (`StrengthUI`). | Started: Mac analysis screens |
| `Mac/` | | The macOS app target (XcodeGen, SwiftUI, no Catalyst). | Read-only on the signed-in account: Today, Program, Record (every session and activity, lift and session pages), Trends, runs and ski days, Season |
| `fixtures/` | | `sync-pull.json`, the real `sync_pull`'s recorded answers, and `local-views.json`, the real views' (both generated, never edited). | |
| app targets | | iPhone app, widgets, controls, Live Activity. | iPhone v0 built (`project.yml`, `App/`, `Widgets/`); TestFlight build 13 (ST-145), which predates the latest code here |
| `parity-ledger.md` | | Every TypeScript module and test file being moved, and its Swift status. | Per file; per-test rows not generated |

## StrengthCore

```
StrengthCore/
  Package.swift                 swift-tools 6.0, Swift 6 language mode
  Sources/StrengthCore/
    JSNumber.swift              JavaScript number semantics (Math.round, String(n), Math.min/max)
    ExactDecimal.swift          exact decimals, Postgres numeric rounding (setLoad.ts's Dec)
    Units.swift                 units.ts
    SetLoad.swift               setLoad.ts
    DisplayLoad.swift           displayLoad.ts
    LoadEntry.swift             loadEntry.ts
    Plates.swift                plates.ts
    Format.swift                format.ts (the load formatters)
    Corrections.swift           corrections.ts (isNoopCorrection)
    SessionFocus.swift          sessionFocus.ts (round and rest maths)
    E1rm.swift                  e1rm.ts
    Rpe.swift                   rpe.ts
    Sections.swift              sections.ts (a planned day's ramp/superset/section structure)
    Entries.swift               entries.ts (a session's exercises and which sets are theirs)
    SessionOrder.swift          sessionOrder.ts (today's order: blocks move, runs never join)
    LiftOrder.swift             what the phone does with it: done lifts keep their place, "Do later"
    LoadStyle.swift             loadStyle.ts (plates or pin stack)
    SetReceiptRules.swift       setReceipt.ts (what LAST SET may claim; renamed, see below)
  Tests/StrengthCoreTests/
    SharedVectorTests.swift     replays every file in /vectors
    VectorCodec.swift           the vector encoding (JSON + undefined/NaN/Infinity/-0 tags)
    VectorAdapters.swift        one adapter per vectored function, named as in registry.ts
    JSNumberTests.swift         the number-semantics edge cases by name
```

Each Swift module is a caseless `enum` used as a namespace, named after the
TypeScript module (two exceptions, because the iPhone app imports both
StrengthCore and its own types: `setReceipt.ts` is `SetReceiptRules`, and
entries' `ExtraExercise` is `SessionExtra`) (`SetLoad.buildSetLoad`, `DisplayLoad.formatLoad`,
`Plates.split`). Functions keep their TypeScript names so the registry in
`pwa/src/lib/vectors/registry.ts` reads across.

### The rules this package is held to

- **The vectors are the spec.** `vectors/*.json` is generated from the
  TypeScript and never edited here (`vectors/README.md`). The Swift suite
  reads every file unmodified and runs every vector; a function with no
  adapter fails, it is not skipped. A vector that looks wrong is reported,
  not changed.
- **JavaScript semantics, not Swift defaults.** The rules round with
  `Math.round` (halves toward +Infinity, `-0` kept), print with `String(n)`,
  and compare strings by UTF-16 code unit. `JSNumber` implements those
  definitions; outside it, nothing in `Sources` rounds with `.rounded()`,
  prints with `"\(double)"`, takes `min`/`max` of doubles, or matches with
  Swift `Regex` (whose word boundaries are not JavaScript's; see
  `LoadEntry.isUnilateralName`).
- **Exact decimals where the TypeScript uses them.** `buildSetLoad`,
  `isAcceptedAuthoredLoad`, `provenanceForTotal` and the repair use
  `ExactDecimal`: unbounded decimal digits, half-away-from-zero rounding, the
  same arithmetic as the database's `validate_entered_load_consistency`
  trigger. Never compute a stored total with floating-point maths.
- **The load and display hard rules in `AGENTS.md` apply unchanged.**
  `load_kg` is always the total; a typed number is shown as typed; a
  converted one at one decimal through `DisplayLoad.formatLoad`.

## Running the tests

Swift Testing, which ships with the Swift 6 toolchain (Xcode 16 or later on
macOS; the swift.org toolchain on Linux).

```bash
cd native/StrengthCore && swift test
```

CI runs every package here on macOS through `.github/workflows/swift.yml`
(ST-146), only when `native/`, `vectors/` or a vectored TypeScript module
changes. Each package goes through `native/scripts/swift-test.sh`, which is
`swift test` plus one retry for the Swift Testing macro-plugin flake and
nothing else; run it locally to reproduce CI exactly.

The suite finds `/vectors` from its own source path. To point it elsewhere
(a CI checkout layout, or a mutated copy when checking that the suite
catches a divergence):

```bash
STRENGTHCORE_VECTORS_DIR=/path/to/vectors swift test
```

Without a local toolchain, the official Docker image works (mount the
repository root so `/vectors` is reachable):

```bash
docker run --rm -v "$PWD":/repo -w /repo/native/StrengthCore swift:6.0-noble swift test
```

If a build fails with "PCH was compiled with module cache path", the
`.build` directory came from a different mount path: delete
`native/StrengthCore/.build` and rerun.

### When a vector fails

The failure prints the function, the vector's index and tag, the input, and
the expected and actual canonical text. Fix the Swift. If the TypeScript
itself is what should change, that is a behaviour change: regenerate the
vectors (`npm --prefix pwa run vectors`) with a `docs/decisions.md` entry, as
`vectors/README.md` requires, and change both implementations in the same
change.

## The iPhone app (accelerated M4)

The first native client: strength logging on a durable on-device mutation log.
Why it looks the way it does: `docs/decisions.md` 2026-12-07 and
`docs/superpowers/specs/2026-12-06-native-local-first-design.md` §§3, 4, 7, 8.

| Path | What |
| --- | --- |
| `project.yml` | XcodeGen spec. `StrengthApp.xcodeproj` is generated and gitignored. |
| `Packages/` | SwiftPM: `StrengthStore` (mutation log, read cache, session writes, receipts), `StrengthSync` (upload worker, `MutationTransport`, PostgREST writes, `StrengthSync` reads), `CoreBridge` (StrengthCore under the app's call-site names; the temporary shim it replaced is gone). |
| `App/` | SwiftUI app: sign-in, Today, Session, Fix last, Finish, History, queue, settings. |
| `Widgets/`, `Shared/` | Rest timer Live Activity; the widgets Next workout, This week, Next race, Last night and Last route; the controls Workout and Check in. A widget only draws a small file from the app group: `GlanceSnapshot` (`App/Sources/GlanceKeeper.swift` writes it) or a `GlanceSheet` (`App/Sources/ShelfKeeper.swift`). What they say is in StrengthPresentation, with tests. |
| `UITests/` | XCUITest smoke: log a set offline, fix it, finish. |
| `scripts/` | `write-secrets.sh`, `build.sh`, `archive.sh`, `check-release.sh`, `make-icon.swift`. |

### Build and test

```bash
brew install xcodegen
native/scripts/write-secrets.sh        # public Supabase URL + anon key, from the environment or the repo variables (gh)
cd native/Packages && swift test       # store, worker, wire (the vectors run in StrengthCore)
native/scripts/build.sh test           # also the XCUITest smoke on a simulator
```

**CI builds this app** and runs its UI tests on a simulator (the `iphone-app`
job in `.github/workflows/swift.yml`), with a placeholder server and key. It
does not sign it, run it on a device, or reach a real account.

`native/Packages` also builds and tests on Linux (Swift 6.2; needs
`libsqlite3-dev`). Four tests fail there and pass on macOS: the two
`BackupExclusionTests` (iCloud backup is an Apple file attribute) and
`writePayloadFixtureIsCurrent` / `writeMutationFixtureIsCurrent`
(`NSDictionary` equality differs; regenerate with
`UPDATE_NATIVE_FIXTURES=1` and compare the JSON instead). SwiftPM on Linux also
rewrites `Package.resolved` without the Apple-only pins: do not commit that.

### TestFlight

```bash
BUILD_NUMBER=14 native/scripts/archive.sh upload
```

The latest build on TestFlight is 13 (0.1.0, `bde1fca9`; ST-145). Every upload needs a
higher `BUILD_NUMBER` than the last one App Store Connect accepted.

Uses Xcode automatic signing with the Apple ID signed in to Xcode (team
`N95CJYGNM7`). With an App Store Connect API key, set `ASC_KEY_ID`,
`ASC_ISSUER_ID` and `ASC_KEY_PATH` first. Without `upload` it stops at a signed
`build/export/StrengthApp.ipa`.

### Rules that are easy to break here

- A set is shown as logged only after its `log_set` row commits to the log.
  Receipts claim only what is proven; "Saved" needs the server's answer for
  that exact UUID.
- A correction is a replacement plus a void of the original in one
  transaction, the void depending on the replacement. Never reorder them.
- The log file belongs to one account. The worker sends nothing unless the
  live identity is that account; unknown identity holds.
- Sign-out never deletes the log.
- Every set passes `isAcceptedAuthoredLoad` before it is appended;
  `load_kg` is always the total, derived only by `buildSetLoad`.
- The plan editor (`DayEditorView`, `StrengthSync/PlanEdits.swift`) is online
  only and never PATCHes a prescription: every change is one `apply_mutation`
  envelope (`apply_plan_edit`, `swap_day_order`, `create_planned_workout`
  with the kept operation id as its mutation id). `unsupported` or a missing
  `apply_mutation` is HELD, never sent to the locking RPC directly: the edit
  goes into the mutation log as `held` under its own mutation id and the
  worker asks again (below). Adds are one bulk insert with every column (no
  mutation yet, as in the PWA). It edits ENTRIES in BLOCKS (`StrengthCore.Sections`,
  held to `vectors/sections.json`), never rows. Its calls are replayed against
  the real schema from `native/fixtures/plan-edits.json`.
- Confirming a coach draft (`CoachDrafts.swift`) is one UPDATE filtered on the
  `programs.revision` the card loaded (#111). Never a read and compare first:
  that is the race. The attestation tick belongs to that revision too.
- The overnight sweep (`SupabaseOpenSessions`) is online only and writes with a
  precondition. `unsupported` or no `apply_mutation` throws and the session
  stays open for the next run; it is never patched directly instead.

### Writes go through `apply_mutation`

Every queued session and set write is one envelope to `apply_mutation`
(`MutationContractTransport`, mapping in `StrengthStore/MutationEnvelopes.swift`,
mirroring `pwa/src/lib/mutationOps.ts` and `mutationTransport.ts`):
`insert_session` -> `start_session`, `log_set`, `void_set` (with
`replacement_set_id` for a correction), `set_note` -> `set_set_note`,
`patch_session` -> `finish_session` / `discard_session` / `patch_session`,
`insert_session_skip` -> `skip_entries`, and a weigh-in's `log_bodyweight`,
`edit_bodyweight` and `delete_bodyweight` (an edit or removal of a queued
weigh-in waits behind it), and a pain's 0 to 10, `record_pain_check`. Check-ins, symptom episodes, plan adds and a draft's
confirm or discard are still sent direct: the server has had mutations for them
since 2026-12-24 (ST-151), and this app has yet to move over; training maxes (Settings) are set online, as the PWA sets
them, until `training_maxes` has one. Rules:

- A row's `mutation_id` never changes (other rows' `depends_on` name it); the
  envelope goes under `wire_id`, rotated by Retry and by the prescription
  repair, as the PWA rotates its `mutation_id`.
- `parent_missing`, `mutation_id_reused` and server-fault SQLSTATEs are dead
  but retryable (`classify` / `deadKind`); `retry` with any other code is
  never a no.
- `unsupported` (too old, too new, unknown, switched off) or no
  `apply_mutation` is HELD, never dead and never a direct write
  (`docs/rules/offline.md`, "unsupported: the PWA falls back, native holds"):
  the row stays in the log as `held` with its code and, when sent,
  `min_version` / `max_version`; the queue sheet shows it with what will fix
  it (an app update for `version_too_old`, the server otherwise) and the
  export carries it. It is asked again under the SAME wire id on launch (how
  an app update arrives), on foreground and on a capped backoff (1 min to
  1 h). Writes that do not depend on it keep flowing; its dependants wait.
  Settings still has the per-device switch that sends queued writes direct
  (plan edits never); the server's kill switch is deleting the
  `mutation_versions` row (`docs/deploy.md`), which on native means "wait".
- `native/fixtures/write-mutations.json` is replayed through the dispatcher,
  including with every public table's write grants revoked (M5).

### Look and feel (build 3)

- Colours, type sizes, spacing and radii come from `pwa/src/styles.css`:
  `node native/scripts/generate-tokens.mjs` writes
  `StrengthUI/Sources/StrengthStyle/Tokens.generated.swift`, and `--check` fails if it is stale.
  Screens use `Theme` roles only, never a literal colour.
- Type is the PWA's self-hosted Chivo and Chivo Mono (variable fonts, SIL OFL),
  converted from `pwa/public/fonts/*.woff2` to TTF into `App/Resources/Fonts`.
- The app icon is option C "Stride" (`Icon/c-stride`); `python3
  Icon/make_icons.py --install=c-stride` renders it into the asset catalogue.
- `-demo` runs the PWA demo's day offline with a transport that acknowledges
  writes; `-uitest` never acknowledges; `-login` shows the sign-in screen.
- With `-demo` or `-uitest`: `-coach-ask` starts with the coach notice not yet
  answered; `-memory offline`, `readonly` or `empty` chooses how the coach's memory page
  behaves; `-plan-draft` adds a running plan waiting to be checked; `-upload-offline`
  makes the first activity file find no connection (`DEMO_FILES` in the environment names the
  files "Choose files" takes); `-dark` and `-light` set the theme.
  `TEST_RUNNER_SCREENSHOT_DIR=<dir> xcodebuild … test` saves the walkthrough
  screenshots (light and dark) from `UITests/WalkthroughScreenshots.swift`.

## StrengthStore and StrengthSync

Branch of origin: `feat/native-sync-store` (ST-167, first stage). Plan, and what
is left: `docs/superpowers/plans/2026-12-22-native-sync-store.md`. The contract
they implement: `docs/superpowers/specs/2026-12-08-sync-pull-contract.md`.

```
StrengthStore/Sources/SyncedStore/
  LocalStore.swift      the account's file, its schema, applying a page
  StreamGroup.swift     the groups in pull order, a cursor's position, "synced as of"
  PullPage.swift        one answer, checked before any of it is used
  Reads.swift           sessions, sets, "synced as of", one row
  LocalReads.swift      what a screen reads, from one moment; following an answer
  LocalViews.swift      the server's views, asked of the synced rows
  ViewRows.swift        their rows
  OwnWrites.swift       which of this device's writes the rows hold, or are behind
  RecordReads.swift     plain rows a history needs beside the views
StrengthSync/Sources/SyncPull/
  PullEngine.swift      groups, rounds, resets, retries, one more pass per ping
  PullRequest.swift     the request, and what each kind of answer means
Packages/Sources/StrengthSync/Local/   (the iPhone app)
  LocalKeeper.swift     opens and erases it as accounts and the switch change
  LocalSync.swift       when a pull runs, and what it proves about unsent work
  LocalLink.swift       writes that skip the upload log
  LocalAnswers.swift    a week, the history, a session, the log laid over them
```

- **In the iPhone app it is a trial:** Settings, Sync, off by default. Off, or with
  a store that cannot answer, every screen reads the server as before. The rules:
  `docs/superpowers/plans/2026-12-27-phone-local-store.md`.

- **The modules are `SyncedStore` and `SyncPull`,** not the package names. The
  iPhone branch (#240) already has modules called StrengthStore (its mutation
  log) and StrengthSync (its upload worker), and an app cannot link two modules
  with one name.
- **A page and its cursor are one transaction.** Killed anywhere, the device
  goes on from the last page it really has.
- **Rows are kept as the server's text,** whole, under the server's table name
  and key. Unknown columns and tables are kept too. A number keeps its digits.
- **A missing `r` is not a null `r`.** Null deletes the row; missing makes the
  page unreadable, and nothing of it is used.
- **A reset never blanks a screen.** The old rows stay readable, as of their own
  time, until the re-read is done; then what it did not deliver goes.
- **One file per account, with the owner written inside.** Only a uuid names a
  file; a token of another account is not sent; a page holding another account's
  row is refused whole.
- **No answer, 401 and a refusal are three failures** (`PullFailure`). None of
  them ends a session or deletes a row. One group refused does not stop the
  others.
- **`PullResult.isWhole`** is what the overlay must wait for (contract section
  3): the ledger group finished, then every group finished a round that began in
  this pass.
- **Migrations are additive,** and `SchemaTests` pins v1 to v3.
- **A local view is the server's view or it is not here.** `LocalViewsTests`
  compares every column of every row with what the real view answered the same
  account, a second before and after its midnight in four cases, and breaks each
  rule in turn to prove the comparison notices. Derived metrics stay RPCs. Which
  views, and which are left out: `docs/decisions.md`, 2026-12-22.
- **The day is the account's,** from the synced zone. One this device does not
  know throws; no other zone stands in for it.
- **`LocalStore.read` is one moment, `updates` follows it.** An answer is as
  fresh and as whole as its groups (`state(of:)`).

```bash
native/scripts/swift-test.sh native/StrengthStore
native/scripts/swift-test.sh native/StrengthSync
node scripts/build-sync-pull-fixtures.mjs            # record again, after a migration changed a synced table
node --test scripts/sync-pull-fixtures.test.mjs      # is the recording current?
node scripts/build-local-views-fixtures.mjs          # the views' answers: after a migration changed one of them
node --test scripts/local-views-fixtures.test.mjs
```

## StrengthUI and the Mac app

Branch of origin: `feat/mac-app-shell` (ST-91). Decision:
`docs/decisions.md` 2026-12-07, "The Mac app shell reads through
`AnalysisReads`".

```
StrengthUI/
  Package.swift                     depends on ../StrengthCore
  Sources/StrengthReads/            Foundation only, builds on Linux
    Cached.swift                    Cached, StaleReason, ReadCacheStore
    AccountCache.swift              the Mac's saved reads on disk, one account at a time
    AnalysisReads.swift             the Mac's read protocol
    Rows.swift                      server rows (sessions, v_session_set_counts,
                                    v_session_best_e1rm, training_plans,
                                    plan_phases, v_phase_state, v_plan_workouts)
    PostgRESTAnalysisReads.swift    PostgREST with the user's token (RLS scopes it)
    PostgRESTAccountReads.swift     the account's time zone (app_tz)
    EnduranceReads.swift            the endurance and wellness protocol and rows
    PostgRESTEnduranceReads.swift   v_live_activities, v_weekly_endurance, laps,
                                    streams, routes, notes, HR zone time, wellness,
                                    bodyweight
    TrainingPicture.swift           `training_picture_today`'s answer
    TrainingWeekReads.swift         the Today and Week protocol and rows
    PostgRESTTrainingWeekReads.swift
                                    that function, then the week's planned days,
                                    sessions, activities, loads, counts and sums
    RunningPlan.swift PostgRESTRunningPlanReads.swift FixtureRunningPlanReads.swift
                                    a running coach's plan: the read, the five named
                                    mutations, the workout-file upload (ST-53)
    FixtureReads.swift FixtureEnduranceReads.swift FixtureTrainingWeekReads.swift
                                    made-up data for previews and the shell
    TrainingTrendsReads.swift PostgRESTTrainingTrendsReads.swift
    FixtureTrainingTrendsReads.swift
                                    the Trends page, one read per card
    RecordReads.swift PostgRESTRecordReads.swift FixtureRecordReads.swift
                                    one lift, one past session, and each session's lifts
    PhaseGates.swift PhaseTransitions.swift
                                    a phase's exit conditions, what the server says of
                                    them, and the recorded moves (phase_transitions)
    AthleteZones.swift RunningZonesReads.swift PostgRESTRunningZonesReads.swift
    FixtureRunningZonesReads.swift
                                    zone_set_zones, v_zone_sets, v_zone_set_proposals
  Sources/StrengthAuth/             Foundation only, builds on Linux
    AuthAPI.swift                   the four Supabase Auth calls, and what each answer means
    AccountSession.swift            who is signed in, the one refresh, sign-out, the cache's owner
    SecretStore.swift               the kept session: the Keychain, or a fake in tests
    SignInRules.swift               the typed code, the resend wait, the build's configuration
  Sources/StrengthPresentation/     pure view models, builds on Linux
    Season.swift LiftTrends.swift Freshness.swift Dates.swift
    LiftPage.swift SessionPage.swift RecordPages.swift
                                    a lift's page and a past session's, on every device
    PictureWindow.swift             moving around the trail map on the Mac
    RecordTimeline.swift DeskPlaces.swift
                                    the Mac's one list of everything done, and its way around
    RecordList.swift RecordChoice.swift
                                    the iPhone's: workouts, runs and ski days by week, and its filters
    Endurance.swift Wellness.swift  the Mac's activity list, one activity, the wellness tiles
    AccountDay.swift                today and the windows around it, in the account's zone
    TrainingDays.swift Today.swift Week.swift
                                    lifts and runs per day, in the lead's order
    BothSides.swift SideBySide.swift
                                    "Lifting and running", and when a difference is said
    WeekReview.swift                "Your week": one page over the reads above
    PlanWeek.swift PlanImport.swift the plan on Program and Today, and its import
    TrendsPage.swift LoadTrend.swift LegsTrend.swift StrengthPanel.swift
    RunIntensityTrend.swift FeelTrend.swift
                                    the Trends cards, and their order from the block's lead
    SeasonDetail.swift PhaseConditions.swift
                                    each phase, its conditions in words, moves, proposals
    RunningZones.swift              thresholds, the zones they give, waiting proposals
  Sources/GarminDelivery/           the USB delivery seam (contract only)
  Sources/GarminPull/               the iPhone's Garmin sync, held to runGarmin by fixtures/garmin-pull.json
  Sources/StrengthUI/               SwiftUI screens (#if canImport(SwiftUI))
Mac/
  project.yml                       XcodeGen: macOS 14 app, sandboxed, unsigned by default
  Sources/StrengthMacApp.swift      the app, its menu bar, settings (load unit)
  Sources/Desk.swift                the window: sidebar, kept panes, back and forward (`DeskPlaces`)
  Sources/Panes.swift               what each pane holds, and the pages opened on one
  Sources/Plan/                     the Program pane
  Sources/Maps/                     the trail map, the 3D view and the playhead under the pointer; what
                                    makes and draws them is App/Sources', listed in project.yml
  Sources/MacAccount.swift          configuration, session and reads; what each state shows
  Sources/SignInView.swift          email, then the six-digit code
  Sources/AccountWindow.swift       waits for the account's zone, turns the day over
  build.sh                          swift test both packages, then xcodebuild
```

Rules this code is held to:

- **Derived numbers come from the server's views.** Best e1RM is
  `v_session_best_e1rm`, set counts are `v_session_set_counts`, the current
  phase is `v_phase_state`. The Mac groups and orders them; it does not
  recompute or store them. A phase whose dates contain today is not "current"
  unless the server says so.
- **Loads print through StrengthCore.** `DisplayLoad.formatLoadWithUnit` for
  every label; charts plot `DisplayLoad.convertedLoadValue`, the same number.
- **Day state:** done only with an ended session; zero exercises is a draft,
  never "not done"; days are listed, never turned into a ratio.
- **The iPhone's Record is one list** (`App/Sources/RecordView.swift`): the workouts, read there, and the
  runs, ski days and the rest, read by `RecordRuns.swift`. `RecordList` merges, filters, searches and
  sums them off the main thread, and stops where the shorter side has been read to.
- **Endurance is its own protocol** (`EnduranceReads`), so no strength screen
  can come to need it. Unknown is worded, never printed as zero; an unrated run
  is "unrated"; week totals are `v_weekly_endurance`, with what they leave out.
- **Today and Week follow the server's day and lead** (`TrainingWeekReads`).
  The account's day is `as_of`, never the device's. The side that does not lead
  still has its card. Today shows the planned run too; Week says that it does
  not yet.
- **A running coach's plan** (ST-53) is laid out in the iPhone app's
  `RunningPlanViews.swift` and `PlanImport.swift`. Each screen reads it in a task
  of its own, so lifting never waits for it. Its FIT and ZIP files also arrive from
  Files or Mail and wait while a workout is on screen. Screens get the account's
  reads from `RunReads.source(for:)`, never by opening the cache themselves:
  opening it again ends every earlier reader.
  `native/fixtures/running-plan-mutations.json` holds the mutation bodies: the
  Swift tests check the app sends them and
  `scripts/native-payload-replay.test.mjs` applies them to the real schema.
- **A run or ski day from a file** (`App/Sources/ActivityFiles.swift`): picked on
  Record or shared to the app. `IncomingFile` tells it from a coach's planned
  workout by its contents, never its name alone. `ActivityUploads` keeps it in a
  folder of the account that added it until endurance-sync's `/upload` has
  answered, and sends it only with that account's token. It shares nothing with the
  workout log: queued sets go first, and nothing is sent while a workout is running.
- **The iPhone's offline trail map** opens from a run or by itself from Record
  when a region is listed (`App/Sources/RunMap.swift`, `MapTools.swift`). It can
  colour a run by steepness (`StrengthPresentation/RunGrade.swift`) and show where
  the phone is. A tap leaves only the map, and an open map alone turns with the
  phone (`App/Sources/OpenMap.swift`, `MapRotation.swift`; decided in
  `StrengthPresentation/OpenMap.swift`). From Record it shows every run on one map
  (`App/Sources/AllRunsMap.swift`), softer where run once; shared ground is counted
  in `StrengthPresentation/TrailUse.swift`.
- **Elsewhere a route is a plain line.** No map tiles are fetched: a tile
  request tells the map's provider where the athlete runs.
- **Wellness signals stay apart**, each with its count. No composite, and no
  colour or word says a night was good or bad.
- **Each Trends card has its own read** (`TrainingTrendsReads`), so a refused
  running view never empties a strength card. Rated and estimated load are two
  figures, never one sum; a week with no known value is marked "?", never zero.
- **A phase's conditions are the server's answer** (`evaluate_phase_gates`), one
  state each, never a percentage or a count of how many are met. One that
  can't be checked says so and is never shown as failed. Only current phases
  are checked; a past move shows what was recorded with it.
- **A proposal is labelled and changes nothing.** A waiting phase move is not
  listed as a move, and a waiting threshold sets no zones. Neither screen can
  confirm or decline one.
- **Offline is not refused.** No response serves the cache as offline; an
  answered error or an unreadable body serves it as "couldn't refresh".
- **Saved reads belong to one account** (`AccountCache`, ST-166). One owner
  marker, and everything is deleted when it changes, routes and wellness
  included; a read still in flight for the previous account cannot save into
  the new one's. Cache keys therefore name the read and its window, never an
  instant and never an owner. Requests bypass `URLSession.shared`, whose URL
  cache would be a second copy that no account owns.
- **"Today" is the account's** (`app_tz`), never the Mac's. With no answer and
  nothing saved, the window says so instead of guessing.
- **A read is whole or it is the saved one.** History and trends page to the
  end, ids go 50 to a request, and one failed page fails the read.
- **Garmin receipts claim only what was proven**, word for word the receipts
  of `scripts/garmin-workouts/deliver.mjs`. `NotBuiltDelivery` never claims a
  copy. `RunWorkout` is checked against that script's examples.

Tests (Linux or macOS):

```bash
(cd native/StrengthUI && swift test)
docker run --rm -v "$PWD":/repo -w /repo/native/StrengthUI swift:6.0-noble swift test
```

The Mac app itself needs Xcode 16+ and XcodeGen on a Mac:

```bash
native/Mac/build.sh        # both packages' tests, then an unsigned Debug build
open native/Mac/.build/xcode/Build/Products/Debug/StrengthMac.app
```

`native/Mac/StrengthMac.xcodeproj`, `Info.plist` and `StrengthMac.entitlements`
are generated from `native/Mac/project.yml` (`xcodegen generate`) and
gitignored. CI builds the same target unsigned on every change under
`native/**` (`.github/workflows/swift.yml`, step "Mac app", with XcodeGen
2.49.0 pinned by version and sha256).

### Signing in on the Mac

ST-165. The same invite-only email code as the iPhone and the PWA: an email
without an account is told to ask for an invite, never given one.

```bash
cp native/Mac/Config/Secrets.example.xcconfig native/Mac/Config/Secrets.xcconfig
# set SUPABASE_HOST (no https://) and SUPABASE_ANON_KEY (the publishable key)
native/Mac/build.sh
open native/Mac/.build/xcode/Build/Products/Debug/StrengthMac.app
```

- **No configuration, no guess.** Without the two values the app builds (CI
  does) and says it has no server. It refuses a secret or service_role key.
- **Signed out shows the sign-in screen, never sample data.** Sample data needs
  a debug build: `open …/StrengthMac.app --args -sample-data`.
- **Only the server ends a session.** A refresh with no answer is offline; a
  5xx, a 429 or an unknown code is "couldn't refresh". Both keep the session
  and serve the saved reads. A refused refresh token signs out.
- **One refresh at a time.** A refresh token works once, so concurrent reads
  wait for the same one, and it is saved before the next use.
- **A token goes only to its own account's reads**, so a screen left over from
  another account gets nothing.
- **Sign-out** (Settings) deletes the Keychain item and the saved reads, works
  offline, and says so if the Keychain refuses.
- **The Keychain item is in the login keychain**, because the data protection
  keychain refuses an app with no team signature. A locally built app gets a
  new signature with each build, so macOS may ask to allow access again.
- **Read-only.** The only POSTs are to the sign-in server.

To unify when the iPhone's sign-in (#240) lands: `NoAccount` and the
clock-skew rule exist in both, `Config/Secrets.xcconfig` is one file per app
with the same names (`write-secrets.sh` writes only the iPhone's), and one of
supabase-swift or `StrengthAuth` should own sign-in for both.

### Crash and error reporting

ST-159. Sentry, the same project as the Edge Functions (ST-143):
- `native/CrashReporting/CrashReporting.swift` binds it. That one file is
  compiled into each app.
- `StrengthUI`'s `ErrorReports` target decides what an event may contain, and
  is tested.

**What goes up:**
- crashes;
- a write the server refused for good: its name, code and status only;
- a read the server refused: its name, status and code only. Offline is not
  reported, and a read's query, ids and dates never go up.

**What never goes up:** no user, no breadcrumbs, no screenshots, no view
hierarchy, no request data. Crash text is scrubbed with the server's rule
(audit D-7).

**The DSN:** `SENTRY_DSN` in the gitignored `Secrets.xcconfig` (see
`Config/Secrets.example.xcconfig`; write the scheme as `https:/$()/`, because
xcconfig reads `//` as a comment). Empty means reporting is a no-op, and the
SDK is never started.

### Signing and distributing the Mac app

ST-168. Two channels, both in `native/Mac/archive.sh`:

| | Developer ID, notarized, direct download | TestFlight for Mac (recommended) |
| --- | --- | --- |
| Signs with | the team's Developer ID Application certificate (already in this Mac's keychain) | cloud-managed Apple Distribution, as the iPhone builds already do |
| Owner setup | a notarytool keychain profile (Apple ID + app-specific password), once | a Mac app record in App Store Connect for `productions.graphite.strength.mac`, and a Mac app icon |
| Getting it to the second user | send the zip; every update is a new download | the same TestFlight testers as the iPhone app; updates install themselves |
| Limits | no auto-update; anyone with the file can run it (sign-in is still invite-only) | builds expire after 90 days; an external tester needs Beta App Review once |

**Recommendation: TestFlight for Mac.** For two invited people who already get
the iPhone app through TestFlight, one channel, one tester list and automatic
updates beat mailing a zip. Signing already works on this Mac with no new
credentials, and nothing has to be notarized. A Developer ID build is the
fallback, and is what exists today (below): it needs no App Store Connect
record, so it is the quickest way to run a signed Mac build.

```bash
BUILD_NUMBER=1 native/Mac/archive.sh                     # Developer ID, signed, NOT notarized
BUILD_NUMBER=1 NOTARY_PROFILE=strength-notary native/Mac/archive.sh notarize
BUILD_NUMBER=1 native/Mac/archive.sh testflight          # automatic signing, uploads
```

Owner steps for TestFlight for Mac:

1. App Store Connect → Apps → New App → **macOS**, bundle ID
   `productions.graphite.strength.mac`. Register the bundle ID first in
   Certificates, IDs & Profiles if it is not listed.
2. The Mac app icon is in place (`native/Mac/Assets.xcassets`, from the
   iPhone's Stride artwork by `native/Mac/make-icon.swift`).
3. `BUILD_NUMBER=1 native/Mac/archive.sh testflight` on a Mac signed in to
   Xcode with the team's Apple ID. Then add the testers to the Mac build in
   TestFlight.

Owner steps for a notarized Developer ID build instead:

1. Once: `xcrun notarytool store-credentials strength-notary --apple-id <apple id> --team-id N95CJYGNM7`.
   It prompts for an app-specific password from appleid.apple.com.
2. `BUILD_NUMBER=1 NOTARY_PROFILE=strength-notary native/Mac/archive.sh notarize`,
   then send `.build/export/StrengthMac-1.zip`.

What is not built yet: confirming or declining a proposal, planned runs, planned loads, the plan editor (read-only for
now), and Garmin delivery itself (a Swift port of `fit-workout.mjs` plus MTP,
which will also need the `com.apple.security.device.usb` entitlement).

Skiing: `SkiDay`, `SkiLegs`, `SkiNames`, `SkiDifficulty` and `SkiStyle` in
StrengthPresentation decide everything; `App/Sources/SkiGround.swift` puts it on the
map. `ski.pmtiles` is optional per region. `node scripts/map-pack/demo-ski.mjs`
regenerates the made-up demo day and map. A region with
`ski.pmtiles` needs `skiSigns` in `regions.json`. Ski data shows with `SkiCredit`.
The day's figures are `v_ski_days` (`SkiTotals`); a server without it gets the app's own sums.
The season page is `SkiSeasonScreen`, opened from Record (the Mac: Endurance) when there is a ski day;
`SkiSeason` and `SkiMostSkied` decide its figures and names.

Races: `RaceScreen` opens from the Races card on Season, from a run's page and, where the next race
is named, from the week. `RacePage` decides what it says and `RaceDraft` what is saved
(`RaceWrites`, `events` only). `RaceSlots.swift` holds the places other work fills.

Map looks: Standard, Park poster, Ink and Sunlight (`MapLook`), generated by
`scripts/map-pack/style.mjs` into `App/Map/topo-*.json`. `MapLook.file` and `isDark` are the
flat map's; the 3D view and its film use `SceneLook`, where Sunlight is Standard.

`StrengthPresentation/Terrain/` decides everything the 3D run view and its film show;
`App/Sources/SceneRenderer.swift` draws it with Metal and `FilmExporter.swift` makes the
film. After changing `native/shaders/scene.wgsl`, run `native/scripts/shaders.sh`;
`node --test scripts/scene-shaders.test.mjs` checks the result. The Metal source ships
in `App/Shaders` and is compiled on first use. `-short-film` (debug builds) makes a 3 s
film for the UI test. `-demo -demo-city` (debug builds) adds a made-up run through San Francisco
and fetches its map from the map servers, to try a city by hand. The tests on real heights run on a Mac; on Linux set
`TERRAIN_RGBA` to a folder of unpacked tiles.
