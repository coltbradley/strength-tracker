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
| `Packages/Sources/StrengthStore/` | `StrengthStore` | Local SQLite (GRDB): the per-account mutation log (pending, sending, acked, dead, held; never deleted), session writes and receipts, the per-exercise prefs (`ExercisePrefs`, synced as `set_exercise_pref`), the read cache, export. | Built, used by the iPhone app; builds and tests on Linux. Not yet: overlay projection and local views (spec §4) |
| `Packages/Sources/StrengthSync/` | `StrengthSync` | The upload worker on the mutation contract, `classify`/`deadKind`, reads, plan edits, open sessions, coach drafts. | Built, used by the iPhone app; builds and tests on Linux. Not yet: the download engine (sync pull, ST-167) |
| `Packages/Sources/CoreBridge/` | `CoreBridge` | Re-exports StrengthCore to the app, plus the superset-round feed (`SupersetRounds`) and the session screen's load presentation (`LoadPresentation`: the PWA's `viewFor` and `loadPicture.ts` words). | Built |
| `StrengthUI/` | `StrengthUI` | The read contract (`StrengthReads`), pure view models (`StrengthPresentation`), the Garmin delivery seam (`GarminDelivery`) and SwiftUI screens (`StrengthUI`). | Started: Mac analysis screens |
| `Mac/` | | The macOS app target (XcodeGen, SwiftUI, no Catalyst). | Shell: history, trends, season, Garmin placeholder |
| app targets | | iPhone app, widgets, controls, Live Activity. | iPhone v0 built (`project.yml`, `App/`, `Widgets/`); TestFlight build 11, which predates the latest code here |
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
| `Widgets/`, `Shared/` | Rest timer Live Activity. |
| `UITests/` | XCUITest smoke: log a set offline, fix it, finish. |
| `scripts/` | `write-secrets.sh`, `build.sh`, `archive.sh`, `make-icon.swift`. |

### Build and test

```bash
brew install xcodegen
native/scripts/write-secrets.sh        # public Supabase URL + anon key from the deployed PWA
cd native/Packages && swift test       # store, worker, wire (the vectors run in StrengthCore)
native/scripts/build.sh test           # also the XCUITest smoke on a simulator
```

**CI does not build this app.** `.github/workflows/swift.yml` tests the three
packages and builds the Mac app; nothing there compiles `App/`, `Widgets/` or
`UITests/`. A change to those is checked only by `native/scripts/build.sh` on
a Mac, so run it before merging one.

`native/Packages` also builds and tests on Linux (Swift 6.2; needs
`libsqlite3-dev`). Four tests fail there and pass on macOS: the two
`BackupExclusionTests` (iCloud backup is an Apple file attribute) and
`writePayloadFixtureIsCurrent` / `writeMutationFixtureIsCurrent`
(`NSDictionary` equality differs; regenerate with
`UPDATE_NATIVE_FIXTURES=1` and compare the JSON instead). SwiftPM on Linux also
rewrites `Package.resolved` without the Apple-only pins: do not commit that.

### TestFlight

```bash
BUILD_NUMBER=12 native/scripts/archive.sh upload
```

The latest build on TestFlight is 11 (2026-12-08). Every upload needs a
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
weigh-in waits behind it). Check-ins and symptom episodes have no mutation yet
and stay direct; training maxes (Settings) are set online, as the PWA sets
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
  `App/Sources/Tokens.generated.swift`, and `--check` fails if it is stale.
  Screens use `Theme` roles only, never a literal colour.
- Type is the PWA's self-hosted Chivo and Chivo Mono (variable fonts, SIL OFL),
  converted from `pwa/public/fonts/*.woff2` to TTF into `App/Resources/Fonts`.
- The app icon is option C "Stride" (`Icon/c-stride`); `python3
  Icon/make_icons.py --install=c-stride` renders it into the asset catalogue.
- `-demo` runs the PWA demo's day offline with a transport that acknowledges
  writes; `-uitest` never acknowledges; `-login` shows the sign-in screen.
  `TEST_RUNNER_SCREENSHOT_DIR=<dir> xcodebuild … test` saves the walkthrough
  screenshots (light and dark) from `UITests/WalkthroughScreenshots.swift`.

## StrengthUI and the Mac app

Branch of origin: `feat/mac-app-shell` (ST-91). Decision:
`docs/decisions.md` 2026-12-07, "The Mac app shell reads through
`AnalysisReads`".

```
StrengthUI/
  Package.swift                     depends on ../StrengthCore
  Sources/StrengthReads/            Foundation only, builds on Linux
    Cached.swift                    Cached, StaleReason, ReadCacheStore
    AnalysisReads.swift             the Mac's read protocol
    Rows.swift                      server rows (sessions, v_session_set_counts,
                                    v_session_best_e1rm, training_plans,
                                    plan_phases, v_phase_state, v_plan_workouts)
    PostgRESTAnalysisReads.swift    PostgREST with the user's token (RLS scopes it)
    FixtureReads.swift              made-up data for previews and the shell
  Sources/StrengthPresentation/     pure view models, builds on Linux
    History.swift Season.swift LiftTrends.swift Freshness.swift Dates.swift
  Sources/GarminDelivery/           the USB delivery seam (contract only)
  Sources/StrengthUI/               SwiftUI screens (#if canImport(SwiftUI))
Mac/
  project.yml                       XcodeGen: macOS 14 app, sandboxed, unsigned by default
  Sources/StrengthMacApp.swift      window, sidebar, settings (load unit)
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
- **Offline is not refused.** No response serves the cache as offline; an
  answered error or an unreadable body serves it as "couldn't refresh".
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

What is not built yet: sign-in on the Mac (it shows fixtures, labelled), the
user's `app_tz` (the Mac's zone stands in), the plan editor (read-only for
now), and Garmin delivery itself (a Swift port of `fit-workout.mjs` plus MTP,
which will also need the `com.apple.security.device.usb` entitlement).
