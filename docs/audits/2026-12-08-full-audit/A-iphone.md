# A-iphone: native iPhone app audit

Branch `claude/native-iphone-v0-b453d2` (draft PR #43), HEAD b3145ce, worktree
`/private/tmp/claude-501/s/903824251642/scratchpad/audit-iphone`. Main compared at d8fb384.
Read-only audit. The only writes were `.build/` directories that `swift build` / `swift test`
created inside the audit worktrees, plus `git merge-tree --write-tree` (adds loose objects to
the shared object DB, moves no ref).

Size: 89 Swift files, 15,808 lines (App 5.0k, Packages, StrengthCore, StrengthUI, Mac, Widgets).

## 1. Feature inventory vs the PWA

Status: exists / partial / missing. Anchors are under `native/` on the branch.

| Capability                                                                                                    | Status               | Anchor and note                                                                                                                                                                                                                                                                                                     |
| ------------------------------------------------------------------------------------------------------------- | -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Sign-in                                                                                                       | exists               | `App/Sources/LoginView.swift`, `AppModel.swift:226-235`. Email OTP only, `shouldCreateUser: true`. Tokens in Keychain (supabase-swift default `KeychainLocalStorage`, AfterFirstUnlock; checked in `.build/checkouts/supabase-swift/Sources/Auth/Storage/AuthLocalStorage.swift:44`, `Internal/Keychain.swift:86`). |
| Sign-out with honest copy                                                                                     | exists               | `HistoryAndSettings.swift:285-293`, matches spec section 7 text. Never deletes the log.                                                                                                                                                                                                                             |
| Today / week strip / start                                                                                    | exists               | `TodayView.swift`. Resume card, Start without a plan, Go.                                                                                                                                                                                                                                                           |
| Live session (Focus + List, one dock)                                                                         | exists               | `SessionView.swift`, `SessionModel.swift`.                                                                                                                                                                                                                                                                          |
| Receipts (On this phone / Sending / Saved / Correction waiting / Needs review / Held)                         | exists               | `SessionWrites.swift:14-41, 236-249`. Matches the AGENTS "receipt-proven" rule. Header chip neutral until known (`StrengthApp.swift` SyncChip).                                                                                                                                                                     |
| Corrections / Fix last                                                                                        | exists               | `SessionWrites.correct` (`:106-135`): replacement keeps set_index/performed_at, void depends on replacement, one transaction. UI `SessionView.swift:689-760`.                                                                                                                                                       |
| Supersets / ramps                                                                                             | partial              | Adjacency model exists (`buildEntries`, `supersetPosition`), but the round maths is re-implemented in the app, not taken from `StrengthCore.SessionFocus` (A-5).                                                                                                                                                    |
| Rest timer + notification + Live Activity                                                                     | exists               | `RestController.swift`, `Widgets/RestLiveActivity.swift`. One local notification per rest keyed by startedAt id; cancelled on stop.                                                                                                                                                                                 |
| Notes                                                                                                         | exists               | Note on last set (`SessionModel.saveNote`, `set_set_note`). No exercise_notes.                                                                                                                                                                                                                                      |
| Skips                                                                                                         | exists               | `SessionModel.skip`, written at Finish (`SessionWrites.finish`).                                                                                                                                                                                                                                                    |
| Finish + session RPE                                                                                          | exists               | `EndView` (`SessionView.swift:763-820`).                                                                                                                                                                                                                                                                            |
| Discard session / orphan card / overnight sweep                                                               | missing              | No code (grep for discard/orphan/sweep/reconcil in `App/` finds only coach-draft discard). See A-6.                                                                                                                                                                                                                 |
| History                                                                                                       | partial              | `HistoryView`, `SessionDetailView`. `recentSessions` capped at 60 (`Reads.swift:~306`), no paging.                                                                                                                                                                                                                  |
| Program / plan editor                                                                                         | exists (online only) | `ProgramView.swift`, `DayEditorView.swift`, `StrengthSync/PlanEdits.swift` through `apply_mutation`. Templates, swap order, create day.                                                                                                                                                                             |
| Coach draft confirm/discard                                                                                   | exists               | `ProgramView.swift:221-330`.                                                                                                                                                                                                                                                                                        |
| Coach chat                                                                                                    | exists, no consent   | `CoachView.swift`, `StrengthSync/Coach.swift`. SSE, attachments, recovery of cut-off turns. Plain text only (no markdown). No third-party-AI consent (A-3).                                                                                                                                                         |
| Check-ins and injury episodes                                                                                 | exists               | `CheckInSheet.swift`, `StrengthStore/Injuries.swift`. Direct PostgREST writes, no mutation yet (A-10).                                                                                                                                                                                                              |
| Bodyweight (weigh-in, log, HealthKit)                                                                         | missing              | grep for bodyweight/HealthKit in `App/` and `Packages/Sources`: only `patchOnly` set name in `MutationEnvelopes.swift:19`.                                                                                                                                                                                          |
| Exercise prefs (plates vs stack, bar, step, rest, unit per exercise)                                          | missing              | Not read or written (PR body says so). Bar and plates hard-coded: `SessionModel.swift:530-533`.                                                                                                                                                                                                                     |
| Training max sheet                                                                                            | missing              | No Swift reference.                                                                                                                                                                                                                                                                                                 |
| Exercise demo sheet, new custom exercise, calendar sheet, rate-session card, report-a-problem, connected apps | missing              | No Swift reference (PWA components of the same names exist).                                                                                                                                                                                                                                                        |
| Plate picture / LOAD NEXT                                                                                     | exists               | `LoadPicture.swift` (device-default inventory only).                                                                                                                                                                                                                                                                |
| Settings                                                                                                      | partial              | Unit, default rest, mutation-contract kill switch, version (`HistoryAndSettings.swift:249-296`). No plate/bar inventory, no load steps, no theme, no account deletion.                                                                                                                                              |
| Offline queue visibility                                                                                      | exists               | `QueueView` (`HistoryAndSettings.swift:154-247`): counts, per-row state/age/error, Retry limited by `deadKind`, Export.                                                                                                                                                                                             |
| Offline reads                                                                                                 | partial              | Fetch-and-cache per account (`ReadCache.swift`, `Reads.swift cached()`), "offline" vs "couldn't refresh" kept apart. Not local-first sync: the chosen engine (B, decision 2026-12-08) is not built, so a plan never opened online is unavailable offline.                                                           |
| Widgets / App Intents / Control Center / APNs / HealthKit                                                     | missing              | Only the rest Live Activity. No App Group use.                                                                                                                                                                                                                                                                      |
| Mac app                                                                                                       | stub                 | `native/Mac`, fixtures only.                                                                                                                                                                                                                                                                                        |

## 2. Architecture vs the spec

What matches the spec (section 4, 7):

- Write path: every write is appended to a per-account GRDB SQLite file before it is shown as logged
  (`MutationLog.swift:132-229`, `synchronous=FULL`, WAL, `completeUntilFirstUserAuthentication`).
  Rows never deleted. A correction is one transaction.
- Upload worker (`UploadWorker.swift`): ordered, dependency-aware, dead rows do not stall independent
  writes, children of dead parents die, identity re-checked before every send, unknown identity holds,
  a refresh that throws stays retryable. `classify` and `deadKind` are ports of `outbox.ts`
  (`Classify.swift`).
- Wire: each row becomes one `apply_mutation` envelope (`MutationContractTransport.swift`,
  `MutationEnvelopes.swift`), with the old direct write as the kill-switch fallback, taken only if the
  signed-in account still owns the log (`:106-113`). `wire_id` rotates on Retry.
- Identity: one log + one cache file per owner id (`AppModel.open` `:155-184`). Switching account
  closes the worker and opens another file; the previous owner's rows stay in their file and are never
  sent under the new token. Sign-out never deletes. A live session is bound to the account object it was
  built with (`SessionModel.identityMatches`, `:130`, enforced at LOG `:286`).
- Token storage: Keychain via supabase-swift; refresh failure semantics: only `sessionMissing` is "no"
  (`PostgRESTTransport.swift:68-75`); supabase-swift itself emits `.signedOut` on an invalidated session
  (`Auth/Internal/APIClient.swift:143`).
- Money rule: `buildSetLoad` / `isAcceptedAuthoredLoad` run through the vectored `StrengthCore` before
  append (`SessionWrites.validate`, `SessionModel.log` `:305`). Typed pair carried so a quoted
  conversion never becomes the stored number (`Draft.typedForWrite`).

Where it departs from the spec or the AGENTS invariants: findings A-5 to A-13.

## 3. Build and release

- Toolchain here: Swift 6.4 (CommandLineTools only, `xcode-select -p` = `/Library/Developer/CommandLineTools`),
  `xcodebuild` is the stub, no `xcodegen`, no `fastlane`.
- Results (exact):
  - `native/StrengthCore`: `swift build` Build complete (18 s). `swift test`: 8 tests in 2 suites passed,
    including the vector replay "Test replay with 11 test cases passed" (28,410 vectors per `parity-ledger.md`).
  - `native/Packages`: `swift build` Build complete (33 s). `swift test` PASSED on the 3rd of 3 consecutive
    attempts (and on the earlier 2nd attempt), with 56 + 20 + 1 = 77 tests passing
    (StrengthSync 56, StrengthStore 20, CoreBridge 1). The other attempts failed with
    `external macro implementation type 'TestingMacros.TestDeclarationMacro' could not be found ... plugin for
module 'TestingMacros' not found` in `CoreBridgeTests.swift:6`. The failure is intermittent with the
    CLT-only toolchain (inference: Swift Testing macro plugin resolution without Xcode), not a product bug.
  - `native/StrengthUI`: `swift build` FAILS here: `GarminScreen.swift:14: external macro implementation type
'SwiftUIMacros.StateMacro' could not be found ... plugin for module 'SwiftUIMacros' not found`. SwiftUI
    macros need Xcode. Its tests (28 `@Test`) could not run. Same for the App, Widgets, Mac and UITests targets.
- Needs Xcode (cannot run on this machine): XcodeGen project generation (`native/project.yml`), the app and
  widget targets, `native/scripts/build.sh test` (XCUITest on a simulator), `native/scripts/archive.sh`
  (`xcodebuild archive` + `-exportArchive`, Apple ID signed into Xcode, team `N95CJYGNM7`, optional ASC API key
  via `ASC_KEY_ID/ASC_ISSUER_ID/ASC_KEY_PATH`). TestFlight upload is a manual local script; no fastlane, no
  CI job, no Xcode Cloud config.
- CI: no workflow builds or tests Swift (`grep 'swift test\|macos\|xcodebuild' .github/workflows/*.yml` finds
  nothing on main or the branch). Native tests run only on the author's Mac. `scripts/native-payload-replay.test.mjs`
  (node, on the branch) replays payload fixtures into PGlite and is in the branch's ci.yml test list.
- `scripts/write-secrets.sh:12-18` gets the Supabase URL and anon key by `git fetch origin gh-pages` and
  grepping minified JS bundles (guard: refuses a non-anon role). Works, but it is coupled to the deployed PWA
  bundle layout (A-14).

## 4. App Store readiness

| Item                                                             | Status                         | Evidence                                                                                                                                                                                                                                                                                                                                                           |
| ---------------------------------------------------------------- | ------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| In-app account deletion (5.1.1(v))                               | missing                        | Decision exists (`docs/decisions.md:4229`, delete through `auth.users` cascade after an export). No endpoint, no UI: Account section is email + Sign out only (`HistoryAndSettings.swift:265-268`). Also no local wipe path: the log is never deleted by design.                                                                                                   |
| `PrivacyInfo.xcprivacy`                                          | missing                        | `find native -name '*.xcprivacy'` empty. App uses UserDefaults (`AppModel.swift:320`, `RestController.swift:27`, `AppModel.swift:350`), a required-reason API (CA92.1).                                                                                                                                                                                            |
| Third-party AI disclosure and consent (5.1.2(i))                 | missing                        | No consent screen anywhere; `grep -i consent\|anthropic` in Swift finds nothing. Coach sheet opens straight from the header (`StrengthApp.swift` AppHeader). Sends turn text plus images/PDFs/CSVs (`Coach.swift:CoachAttachment`). Spec section 8 requires a first-use consent.                                                                                   |
| Health-adjacent data                                             | partial                        | Injury, pain and check-in text are written (`CheckInSheet.swift`, `Injuries.swift`) and reach the coach. No HealthKit use, so no HealthKit entitlement or usage strings needed yet. Local files are in Application Support with no `isExcludedFromBackup`, so they ride iCloud backup. Operator-readable coach text (`COACH_LOG_CONTENT`) needs the privacy label. |
| Privacy policy URL, support URL, App Store metadata, screenshots | missing in repo                | Setup checklist item 7 already says a privacy policy and Anthropic declaration are needed. `UITests/WalkthroughScreenshots.swift` exists as a screenshot generator (dev builds only).                                                                                                                                                                              |
| Notification and background modes                                | partial                        | Local notifications only (`RestController.swift:91-106`); permission requested at first Start. `NSSupportsLiveActivities` set. No `UIBackgroundModes`, no BGTask, no APNs. `.timeSensitive` is used without the time-sensitive entitlement (A-11).                                                                                                                 |
| Crash reporting                                                  | missing                        | No Sentry or other SDK in Swift. Sentry DSN is unset server-side too (forward plan item 6). Only `print` at `AppModel.swift:174`.                                                                                                                                                                                                                                  |
| Sign-in method                                                   | present, reviewer path missing | Email OTP only (no third-party login, so no 4.8 issue). App Review needs a working demo login; a code mailed to an address the reviewer cannot read does not give one (A-17).                                                                                                                                                                                      |
| Export compliance                                                | present                        | `ITSAppUsesNonExemptEncryption = false` (`Info.plist`).                                                                                                                                                                                                                                                                                                            |
| Device family / orientation                                      | present                        | iPhone only, portrait only (`project.yml`).                                                                                                                                                                                                                                                                                                                        |

## 5. Merge risk

- Branch is 47 commits behind main (merge-base 00d90ed; main d8fb384). Main changed 69 files since, almost all
  migrations, edge functions, docs and `scripts/garmin-mac`. The mutation contract migrations the native app
  targets (`20261207010000`, `...070000`, `...070100`, `...070200`) are unchanged since the merge base.
- `git merge-tree --write-tree` of main with the branch: one textual conflict, `docs/decisions.md`
  (AGENTS.md and `native/README.md` auto-merge). GitHub reports PR #43 as `CONFLICTING` / `DIRTY`.
- Semantic risk: main changed `native/StrengthUI` (`PostgRESTAnalysisReads.swift`, `Dates.swift`, `Freshness.swift`,
  `ReadView.swift`, `WorkoutDelivery.swift`, 9 files, +131/-12). `StrengthStore` depends on the `StrengthReads`
  product from that package. The branch does not touch `native/StrengthUI`, so it should compose, but that
  merged tree was not built here (could not write a worktree; Xcode needed for the app anyway).
- PR #43 checks: "migrations + views + RLS (PGlite)" FAILURE (stale base), deno SUCCESS, pwa SUCCESS. No review.
  PR body is stale (says 34 package tests; there are 77).
- Tests that exist: StrengthCore vector replay (28k vectors); Packages 77 tests: worker (identity mid-pass,
  holding, dead/parent-dead, refresh semantics, skew), transport/envelope mapping, fixture replays of
  `native/fixtures/*.json`, log receipts, plan edits, coach stream/drafts/attachments; StrengthUI 28 tests (not run
  here); 3 XCUITest files (offline log/fix/finish, plan editor, screenshot walkthrough). No unit tests for
  `SessionModel` (drafts, superset rounds, rest) and none for the SwiftUI views.

## Findings

### A-1 No in-app account deletion

- Location: `native/App/Sources/HistoryAndSettings.swift:265-268`; decision `docs/decisions.md:4229`.
- Failure mode: App Store review rejects an app with account creation but no deletion (5.1.1(v)). `shouldCreateUser: true`
  (`AppModel.swift:228`) means the app creates accounts.
- Consequence: gate 3 is blocked. Also needs a server function (cascade through `auth.users`), an export-first
  step, and a local-file wipe (the log is "never deleted").
- Evidence: Account section has only "Signed in" and "Sign out"; no delete route in `supabase/` or `pwa/src`
  (`grep delete_account|deleteAccount` finds nothing).
- Severity: critical for gate 3 (certain rejection), n/a for gates 1-2. Confidence: high.
- Verify: open Settings > Account on a build; try to find a deletion path; grep as above.

### A-2 No privacy manifest, required-reason API in use

- Location: no `PrivacyInfo.xcprivacy` under `native/`; UserDefaults at `AppModel.swift:320-326, 350-357`, `RestController.swift:27, 85`.
- Failure mode: App Store Connect flags ITMS-91053 for undeclared required-reason API use, and the privacy
  nutrition label has nothing to derive from.
- Evidence: `find native -name '*.xcprivacy'` returns nothing. Not verified: whether GRDB/supabase-swift resources ship their own manifests when built by Xcode.
- Severity: high for gate 3 (rejection or warning mail, about half a day to fix). Confidence: high for the app manifest being absent, medium for the SDK side.
- Verify: `xcodebuild archive`, then Xcode "Generate Privacy Report" on the archive.

### A-3 Coach sends data to Anthropic with no consent or disclosure

- Location: `App/Sources/CoachView.swift:50-130` (composer, attachments), `StrengthApp.swift` AppHeader Coach button, `StrengthSync/Coach.swift`.
- Failure mode: first tap of Coach sends the user's message and files (photos, PDFs, CSVs) to the coach edge
  function, which calls Anthropic and stores prompt and response text unless `COACH_LOG_CONTENT=off`. App Review
  5.1.2(i) requires explicit consent before sharing personal data with third-party AI; spec section 8 lists a
  first-use consent screen. Injury and check-in text feeds the server-built context.
- Evidence: no consent view exists; the Coach button opens `CoachView` directly.
- Severity: high for gate 3 (rejection, and a privacy-policy exposure for health-adjacent data). Confidence: high.
- Verify: fresh install, sign in, tap Coach, observe no disclosure.

### A-4 No crash or error reporting in the app

- Location: whole app; `AppModel.swift:174` is `print(...)`.
- Failure mode: a crash or a write refusal on the real lifter's phone is invisible to the operator. PWA reports through `errors.ts` (Sentry optional). `onFallback` fallbacks to direct writes (a signal M5 needs, ST-118) are only printed.
- Severity: medium (impact: blind debugging during acceptance; likelihood: certain). Confidence: high.
- Verify: grep for Sentry/OSLog/MetricKit in `native/`.

### A-5 Superset round maths is re-implemented and ignores skipped members

- Location: `SessionModel.swift:216-224` (`supersetPosition`), `:338-348` (rest/advance), `:197-199` (`isFinished`). `StrengthCore/Sources/StrengthCore/SessionFocus.swift` (`roundPlacement`, `memberFinished`, `circuitPlacement`) has zero call sites: `grep -rn 'roundPlacement|supersetRoundView|circuitPlacement|memberFinished' App Packages/Sources` returns nothing.
- Failure mode: AGENTS rule "A skipped member counts as finished ... rest starts only after the round's last member ... The round maths lives in `lib/sessionFocus.ts` only." `supersetPosition.isLast` is purely positional. If the last member of a round is skipped (`skips[e.id].scope == .exercise`), logging the previous member has `isLast == false`, so no rest starts and the dock advances to the skipped entry instead of back to the round start (`advanceWithinSuperset`). Inference from reading the code, not executed.
- Consequence: wrong rest/advance behaviour in a superset with a skipped member; also a second copy of the round rules that will drift from the vectored Swift/TS ones.
- Severity: medium (breaks a stated invariant, limited to supersets with a skip). Confidence: medium.
- Verify: UITest or SessionModel unit test: A1/A2 superset, skip A2, log A1, assert rest started and openEntryId returns to A1. Replace `supersetPosition` with `SessionFocus.roundPlacement`.

### A-6 No discard, orphan handling or overnight sweep; an accidental Start can only be "finished"

- Location: `AppModel.swift:247-260` (startSession), `SessionView.swift:64-66` (menu: Home / Finish / Add exercise), `EndView` `:763-820`.
- Failure mode: starting a workout by mistake, or starting and abandoning, leaves an open session; the only terminal action is End session, which writes `ended_at`. Per AGENTS, a planned day is DONE only when its session has `ended_at`, so an empty finished session marks the planned day done and appears in history. `activeSession != nil` also blocks starting another workout until it is finished. The PWA has Discard in `End.tsx` and a reconcile sweep (`pwa/src/lib/data.ts`, `Today.tsx`); spec section 7 describes the sweep rules.
- Severity: high for gate 2 (data-integrity pollution of history and plan adherence on the daily driver; likelihood moderate, every misstart). Confidence: high on absence (grep), medium on exact consequence.
- Verify: start a workout with no sets, tap Finish; check the planned day and History. Grep `discard` in `App/Sources`.

### A-7 Identity check and token read are not atomic (same pattern as the PWA)

- Location: `UploadWorker.swift:125-131` checks `identityMatches()`, then `transport.send` obtains the token later (`HTTP.swift:66`, `auth.session.accessToken`).
- Failure mode: if the auth session flips between the two, account A's queued write goes out with B's token and is stamped as B (sets are append-only). Window is milliseconds; the transport does not compare the JWT `sub` to `m.ownerId`.
- Evidence: PWA has the same structure (`pwa/src/lib/outbox.ts:535-567`, `mutationTransport.ts:112`), so this is parity, not regression. Test `anAccountSwitchMidPassSendsNothingMore` covers the between-sends case only.
- Severity: low (impact high, likelihood very low). Confidence: medium (inference).
- Verify: add a transport check that decodes the bearer's `sub` against `m.ownerId` and refuses on mismatch.

### A-8 Session cover can stay up blank after a server-side sign-out

- Location: `AppModel.swift:202-206` (`close()` does not nil `presentedSession`), `StrengthApp.swift:67-71` (`if let account = model.account` renders nothing).
- Failure mode: if auth emits `.signedOut` while a session is presented (revoked or deleted session), `phase` becomes `.signedOut` but the full-screen cover stays presented with empty content over the login screen.
- Severity: low-medium (rare; user is stuck until relaunch, nothing lost since the log is durable). Confidence: medium (read, not run).
- Verify: UITest with a forced signedOut event during a session.

### A-9 Full mutation-log export written to the temp directory on every queue change

- Location: `HistoryAndSettings.swift:240-245`.
- Failure mode: `QueueView.reload` writes `strength-changes.json` (every row including acked, check-in and injury payloads) to `temporaryDirectory` whenever the sheet appears or the log changes; default file protection, not cleaned.
- Severity: low. Confidence: high.
- Verify: open the queue sheet and list `NSTemporaryDirectory()`.

### A-10 Check-ins, symptom episodes and plan adds are still direct table writes

- Location: `MutationEnvelopes.swift:63-64`, `PostgRESTTransport.swift:54-62`, README "Adds are one bulk insert".
- Failure mode: the forward plan's M5 step revokes public table write grants. When that lands, native check-ins and injury episodes (and plan adds) are refused with 42501 and go dead. The PWA has the same open items, so this is a shared dependency on server mutations for those records.
- Severity: medium for gate 2/3 sequencing (blocks closing the old doors, not today's use). Confidence: high.
- Verify: replay `native/fixtures/write-mutations.json` with grants revoked (the repo's M5 harness) after adding check-in cases.

### A-11 Time-sensitive notification without the entitlement

- Location: `RestController.swift:100`; `App/StrengthApp.entitlements` has only the app-group key.
- Failure mode: `interruptionLevel = .timeSensitive` needs `com.apple.developer.usernotifications.time-sensitive`; without it iOS delivers at normal level (silent downgrade, so Focus modes can suppress the end-of-rest alert). Inference from Apple's documented requirement.
- Severity: low. Confidence: medium.
- Verify: Focus on, finish a rest on a device build.

### A-12 Uploads have no background grace and no background mode

- Location: `SessionModel.swift:336, 422, 452, 494` (`Task { flush }`), `PostgRESTTransport.swift:26` (`URLSession.shared`), no `beginBackgroundTask`.
- Failure mode: log a set and lock the phone immediately; if the flush has not finished, iOS suspends it and the set stays "On this phone" until the next foreground. Nothing is lost (durable log), but the server, the coach and the PWA see a stale log between sessions. Inference.
- Severity: low-medium. Confidence: medium.
- Verify: log a set, lock instantly with the network up, check the server row a minute later.

### A-13 Test/demo harness compiled into the release app

- Location: `AppModel.swift:69-90` (`-uitest`, `-demo`, `-login` arguments), `App/Sources/Fixtures.swift` in the app target sources (`project.yml`).
- Failure mode: not reachable by an ordinary user (launch arguments), but demo plan data and a no-auth account path ship in the binary and are a review-notes question.
- Severity: low. Confidence: high.
- Verify: `strings` on the archived binary for "demo@example.com".

### A-14 Release pipeline is manual, Xcode-bound, and has no Swift CI

- Location: `native/scripts/archive.sh`, `build.sh`, `write-secrets.sh:12-18`; `.github/workflows/*` (no Swift job).
- Failure mode: nothing verifies that native builds or its 77+28+28k tests pass before merge. Builds happen on one Mac with a signed-in Apple ID. A regression in `native/StrengthUI` on main (which the iPhone depends on) would not be caught. The URL/anon key is scraped from the deployed PWA's minified bundle.
- Severity: medium for gate 1 (a draft merging with no CI signal is the exact condition the repo's "CI is unreliable" note warns about). Confidence: high.
- Verify: read the workflows; add a `macos-15` job running `swift test` in `native/StrengthCore`, `native/Packages`, `native/StrengthUI` and `xcodebuild build-for-testing`.

### A-15 Feature gaps that matter for daily use

- Location: see section 1. Specifically: no exercise prefs (`bar_kg`, plates vs stack, steps), plate inventory hard-coded (`SessionModel.swift:530-533`, bar 20 kg / 45 lb), no bodyweight, no training max, History capped at 60 sessions, coach output unformatted plain text (`CoachView.swift:219-224`, `Text(verbatim:)`).
- Failure mode: a lifter with a non-default bar or machine-stack exercises sees wrong plate pictures and stages loads on the wrong grid. The load stored is still correct (typed value is the source), so the gap is presentational. Bodyweight and training max have no native entry at all.
- Severity: medium for gate 2. Confidence: high.
- Verify: compare against `pwa/src/components/SettingsSheet.tsx`, `TrainingMaxSheet.tsx`, `BodyweightRow.tsx`.

### A-16 Health-adjacent local data is iCloud-backed-up

- Location: `MutationLog.swift:139-155`, `ReadCache.swift:14-20` (Application Support, no `isExcludedFromBackup`). `grep ExcludedFromBackup` finds nothing.
- Failure mode: injury/pain check-ins and the coach thread (`coach_thread` kv) sit in files that default into iCloud Backup. Spec section 10 says "no health data in iCloud". Backups are encrypted but still Apple-side copies.
- Severity: low-medium. Confidence: medium (the policy intent is the spec's; the mechanism is standard iOS behaviour).
- Verify: `URLResourceValues.isExcludedFromBackup` on the data directory.

### A-17 Reviewer sign-in path and open sign-up

- Location: `AppModel.swift:226-235`, `LoginView.swift`.
- Failure mode: App Review needs credentials that work. Email OTP via a real mailbox gives them none; `shouldCreateUser: true` lets any email create an account on a public store listing, which then hits the coach door (`COACH_ALLOWED_USERS`, AGENTS) and the Anthropic key budget. Inference: no demo-account mechanism exists in the repo.
- Severity: medium for gate 3. Confidence: medium.
- Verify: check Supabase auth settings and the coach door env on production (not touched here).

### A-18 Test tooling flake (environment, not product)

- With CLT-only Swift 6.4, `swift test` in `native/Packages` failed on 3 of 5 attempts with the `TestingMacros` plugin not found, then passed. Anyone trying to gate on `swift test` here needs retry or real Xcode.

## Checks that came back clean

- Per-account files: `oneDatabaseFilePerAccount`, `survivesReopeningTheFile` tests pass; log filename keyed by owner (`MutationLog.swift:142`).
- Foreign or unknown identity holds and sends nothing (`unknownOrOtherIdentityHoldsAndSendsNothing`, `UploadWorker.swift:93-96`).
- Void is never sent before its replacement; correction keeps set_index and performed_at (`correctionKeepsThePlaceAndHoldsTheVoidBehindTheReplacement` passes).
- Receipts claim only proven state; `Held` needs unsent writes; the chip is neutral until a flush asked the server (`StrengthApp.swift` SyncChip, `UploadStatus.known`).
- Load integrity: every set passes `isAcceptedAuthoredLoad` before append (`SessionWrites.validate`); `load_kg` derived only by `buildSetLoad`; vectors (28,410) pass in Swift. No `* 0.45359237` or raw `toFixed` equivalents in `App/Sources` (spot check of the load paths in `SessionModel`).
- 401/refresh semantics: only `sessionMissing` is a "no"; library emits `.signedOut` on invalidated sessions.
- Rest notification: one per rest (id from startedAt), removed on stop/new set.
- Coach output is rendered as plain `Text(verbatim:)`, no auto-links, no HTML path.
- API key never in the app; anon key only (`write-secrets.sh` refuses non-anon JWT role).
- Sign-out copy matches behaviour (pending + dead count, log kept).

## Could not check

- Anything needing Xcode or a simulator: app/widget/Mac targets, XCUITests, `StrengthUI` build and tests, signing, archive, Privacy Report, entitlement validation.
- The merged tree (main + branch) build.
- Production behaviour with the real account (the forward plan's pending device test); Supabase auth settings; TestFlight build number actually uploaded (README says 3, forward plan says 9).
- Whether GRDB / supabase-swift ship their own privacy manifests inside the built archive.
- Sentry/Anthropic data flows beyond reading the client side.

## 6. Estimates (rough engineer-days, agent-assisted solo developer, excludes Colt's own test time)

Gate 1, merge #43 to main: about 2 to 3 days.

- Merge main (one doc conflict) and rebuild on Xcode, re-run all suites: 0.5 to 1.
- Add a macOS CI job (or at least `swift test` on StrengthCore/Packages/StrengthUI): 0.5 to 1.
- Fix A-6 (discard) and A-5 (use StrengthCore round maths) so the PR does not merge two known invariant gaps: 1 to 1.5.
- Blocking non-code item: Colt's real-account run (forward plan action 2): sign in, log a session, Fix last, Finish, coach once. Repo-wise #43 can merge as soon as that passes and the above land.

Gate 2, native replaces the PWA as daily driver for the one lifter: about 8 to 12 days after gate 1.

- Session lifecycle: discard, orphan card, overnight sweep per spec section 7 (2 to 3).
- Exercise prefs read/write (sync through the outbox), plate/bar inventory settings, per-exercise load style (2 to 3).
- Bodyweight entry and log, training max sheet, exercise demo/new exercise, rate-session card, history paging (3 to 4).
- Local-first reads (sync engine B) so a basement gym never needs an online first open (3 to 5, the biggest item; may be deferred if the lifter always opens the day online first).
- Background upload grace (A-12), time-sensitive entitlement (A-11), crash reporting (A-4) (1).
- Check-ins/episodes onto mutations before M5 (1 to 2, needs a server mutation first).
- Plus PWA parity soak: spec says four weeks with zero lost sets (calendar time, not effort).

Gate 3, public App Store: about 8 to 12 days beyond gate 2, plus 1 to 2 weeks of review calendar.

- Account deletion: server function + export-first flow + local wipe + copy (2 to 3).
- Privacy manifest, privacy nutrition label, privacy policy, support page (1 to 1.5).
- Third-party AI consent screen and coach-data disclosure (1).
- Reviewer demo path, signup gating and coach quota policy for strangers (1 to 2).
- Crash reporting with DSN, iCloud-backup exclusion, entitlements cleanup, remove test harness from Release (1 to 1.5).
- App Store metadata, screenshots, age rating, review notes, TestFlight external beta (1 to 2).
- Decision items for Colt: whether a public listing is wanted before the Garmin/endurance work lands, and the open-signup cost model.
