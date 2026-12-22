# native/

The native iPhone and Mac apps (approved 2026-12-06). The design is
`docs/superpowers/specs/2026-12-06-native-local-first-design.md`; this
directory follows its section 3 ("Swift packages") and section 12 ("Moving
what exists to Swift").

Branch of origin: `feat/strengthcore-swift`.

## Layout

| Path | Package | Holds | State |
| --- | --- | --- | --- |
| `StrengthCore/` | `StrengthCore` | Domain types and the pure rules: load maths, display formatting, correction rules, round and rest maths, RPE scale. Foundation only, no I/O, builds on Linux. | Started (this directory) |
| `StrengthStore/` | `StrengthStore` | `SyncedStore`: the account's synced rows and cursors in SQLite (GRDB), one file per account, and the first local reads. Later: mutation log, overlay projection, the screens' local views, export and repair. | Started: the store, not used by an app yet |
| `StrengthSync/` | `StrengthSync` | `SyncPull`: the pull engine over `sync_pull`. Later: the Realtime ping and the upload worker. | Started: the pull, not used by an app yet |
| `StrengthUI/` | `StrengthUI` | The read contract (`StrengthReads`), sign-in (`StrengthAuth`), pure view models (`StrengthPresentation`), the Garmin delivery seam (`GarminDelivery`) and SwiftUI screens (`StrengthUI`). | Started: Mac analysis screens |
| `Mac/` | | The macOS app target (XcodeGen, SwiftUI, no Catalyst). | Read-only on the signed-in account: today, week, history, endurance, zones, body, trends, season; Garmin placeholder |
| `fixtures/` | | `sync-pull.json`, the real `sync_pull`'s recorded answers, and `local-views.json`, the real views' (both generated, never edited). | |
| app targets | | iPhone app, widgets, controls, Live Activity. | iPhone v0 in draft PR #43 |
| `parity-ledger.md` | | Every TypeScript module and test file being moved, and its Swift status. | Stub |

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
StrengthSync/Sources/SyncPull/
  PullEngine.swift      groups, rounds, resets, retries, one more pass per ping
  PullRequest.swift     the request, and what each kind of answer means
```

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
- **Migrations are additive,** and `SchemaTests` pins v1 and v2.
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
    FixtureReads.swift FixtureEnduranceReads.swift FixtureTrainingWeekReads.swift
                                    made-up data for previews and the shell
    TrainingTrendsReads.swift PostgRESTTrainingTrendsReads.swift
    FixtureTrainingTrendsReads.swift
                                    the Trends page, one read per card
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
    History.swift Season.swift LiftTrends.swift Freshness.swift Dates.swift
    Endurance.swift Wellness.swift  the activity list, one activity, the wellness tiles
    AccountDay.swift                today and the windows around it, in the account's zone
    TrainingDays.swift Today.swift Week.swift
                                    lifts and runs per day, in the lead's order
    TrendsPage.swift LoadTrend.swift LegsTrend.swift StrengthPanel.swift
    RunIntensityTrend.swift FeelTrend.swift
                                    the Trends cards, and their order from the block's lead
    SeasonDetail.swift PhaseConditions.swift
                                    each phase, its conditions in words, moves, proposals
    RunningZones.swift              thresholds, the zones they give, waiting proposals
  Sources/GarminDelivery/           the USB delivery seam (contract only)
  Sources/StrengthUI/               SwiftUI screens (#if canImport(SwiftUI))
Mac/
  project.yml                       XcodeGen: macOS 14 app, sandboxed, unsigned by default
  Sources/StrengthMacApp.swift      window, sidebar, settings (load unit)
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
- **Endurance is its own protocol** (`EnduranceReads`), so no strength screen
  can come to need it. Unknown is worded, never printed as zero; an unrated run
  is "unrated"; week totals are `v_weekly_endurance`, with what they leave out.
- **Today and Week follow the server's day and lead** (`TrainingWeekReads`).
  The account's day is `as_of`, never the device's. The side that does not lead
  still has its card. Planned runs have no table, so they are unknown, not none.
- **A route is drawn as a plain line.** No map tiles are fetched: a tile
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
