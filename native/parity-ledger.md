# Test parity ledger

Spec: `docs/superpowers/specs/2026-12-06-native-local-first-design.md`
section 12, "Tests". Branch of origin: `feat/strengthcore-swift`.

The ledger tracks every TypeScript module and test that moves to Swift. Its
final form is one row per TypeScript test case, generated from the test
names, each closed as one of:

- `ported -> <Swift test name>`
- `vectorised` (its inputs are recorded in `/vectors` and replayed by
  `SharedVectorTests`)
- `scenario` (becomes a named native scenario)
- `obsolete (<reason>)`

A module is done only when all of its rows are closed. The ledger is
**per file**: the per-test rows are not generated yet (open item 1 below).

## Status values

| Status | Meaning |
| --- | --- |
| **vectors pass** | Every vector for this module's vectored functions passes in Swift (`swift test`). |
| **partial** | Some functions ported and vectored; others listed as open. |
| **not started** | Nothing in Swift yet. |

## Modules ported (StrengthCore)

The first ten files (28,410 vectors) passed on Swift 6.0.3, Linux, 2026-12-07. ST-161 (2026-12-08) added `sections`, `entries`, `sessionOrder`, `loadStyle` and `setReceipt`: 13,751 more, 15 files in all.

| TS module | Swift | Vectors (fns: count) | TS test file(s), approx. cases | Status | Open in this module |
| --- | --- | --- | --- | --- | --- |
| `pwa/src/lib/units.ts` | `Units.swift` | 3,498: kgToLb 308, lbToKg 305, toDisplay 751, toTypedDisplay 800, stagedDisplayLoad 329, fromDisplay 302, toStoredKg 702, constants 1 | `units.test.ts` (7) | partial | `stepKg`, `stepKgFor` read settings: `DeviceSettings.stepKg` and `LoadPresentation` answer them, not vectored. |
| `pwa/src/lib/setLoad.ts` | `SetLoad.swift`, `ExactDecimal.swift` | 7,380: buildSetLoad 2,502, isAcceptedAuthoredLoad 1,526, solveTypedLoad 1,111, typedFromDraft 602, shownLoadValue 506, provenanceForTotal 504, repairAuthoredLoad 315, typedLoadCandidates 313, constants 1 | `setLoad.test.ts` (21); `scripts/load-integrity.test.mjs`; `scripts/vectors-trigger.test.mjs` | vectors pass | `assertAcceptedAuthoredLoad` is ported but only exercised through `buildSetLoad`. `isAcceptedAuthoredLoad` takes `load_kg` as a number only; the TS also accepts a numeric string (no vector uses one). The PGlite trigger check runs on the TS side only; a Swift-side property run against the trigger is open. |
| `pwa/src/lib/displayLoad.ts` | `DisplayLoad.swift` | 9,155: formatLoad 3,674, loadableDefault 2,199, convertedLoadValue 1,413, stageLoad 508, formatPlanRef 505, formatSetLoad 403, formatTyped 153, formatLoadWithUnit 150, displayLoadNumber 150 | `displayLoad.test.ts` (20); decimals sweeps in `Session.focus.test.tsx`, `History.decimals.test.tsx` (vectored as `decimals-sweep`) | vectors pass | none |
| `pwa/src/lib/loadEntry.ts` | `LoadEntry.swift` | 1,037: offersLoadEntry 294, resolveLoadEntry 293, defaultLoadEntry 219, totalKg 112, enteredKg 112, isBodyweightEquipment 7 | `loadEntry.test.ts` (18) | partial | `getLoadEntryOverride` reads the per-exercise pref (settings). |
| `pwa/src/lib/plates.ts` | `Plates.swift` | 1,673: split 1,055, plateDisplayValue 618 | `plates.test.ts` (19), `plates.property.test.ts` (14) | vectors pass | none |
| `pwa/src/lib/corrections.ts` | `Corrections.swift` | 411: isNoopCorrection 411 | `corrections.test.ts` (12) | partial | `correctedSet` mints a UUID; port with the mutation catalogue, with the id passed in so it can be vectored. |
| `pwa/src/lib/sessionFocus.ts` | `SessionFocus.swift` | 3,330: supersetRoundView 2,713, circuitPlacement 403, roundPlacement 163, memberFinished 32, transitionPresentation 16, pinnedOverviewEntryKey 3 | `sessionFocus.test.ts` (34) | partial | `supersetGroupEntries`, `twoMemberSuperset`, `focusEntryKey`, `remainingProgress`, `isFocusEligible`, `railState` take `ExerciseEntry[]` and callbacks: port after `entries.ts`, and vector with the predicates as data. |
| `pwa/src/lib/e1rm.ts` | `E1rm.swift` | 933: epleyE1rm 525, qualifiesForE1rm 408 | `e1rm.test.ts` (2) | vectors pass | none |
| `pwa/src/lib/rpe.ts` | `Rpe.swift` | 1: constants | `rpe.test.ts` (4) | vectors pass | none |
| `pwa/src/lib/format.ts` | `Format.swift` | 992: formatPlate 343, formatStoredTwin 332, formatAuthoredLoad 317 | `format.test.ts` (33) | partial | Not ported: `workoutName`, `formatRepRange`, `rxHasNoTm`, `rxLoadKg`, `formatRxTarget`, `formatRxSetLine` (need the resolved-prescription type), `formatClock`, and the date formatters (locale and time zone: decide how they are vectored first). |
| `pwa/src/lib/sections.ts` | `Sections.swift` | 1,624: moveEntry 373, moveBlock 300, sectionUnit 273, entryBand 216, blockBand 209, supersetRunIssues 59, planEntries 59, planBlocks 59, canonicalRowIds 59, sectionRank 11, normalizeSection 6 | `sections.test.ts` | vectors pass | Ported on the iPhone branch (#43) and brought to `main` unchanged by ST-161; its vectors regenerate byte-identical here. `blockRowIds`, `entryOf`, `reorderBlocks`, `entryKeys`, `reorderEntries` not vectored. |
| `pwa/src/lib/entries.ts` | `Entries.swift` | 3,758: bracketFor 1,600, supersetPartner 424, entryMet 320, workingSets/warmupSets/targetSets/plannedExerciseId/setsForEntry/progressSets 160 each, bracketKind 159, isOrphanSet 126, groupRamps 52, buildEntries 52, supersetInfo 52, isLocalBracket 8, supersetLetter 5 | `entries.test.ts` (55) | vectors pass | Generic over the row and set types (`EntryRow`, `EntrySet`), so the app keeps its own. `ExtraExercise` is `SessionExtra` in Swift. The iPhone session screen builds its entries, sets, targets and brackets with it (ST-149). |
| `pwa/src/lib/sessionOrder.ts` | `SessionOrder.swift` | 6,450: moveSessionEntry 3,388, blockMoveIndex 1,788, sessionEntryMoveIndex 968, reconcileEntryOrder 204, orderedEntryBlocks 102 | `sessionOrder.test.ts` (16) | vectors pass | none |
| `pwa/src/lib/loadStyle.ts` | `LoadStyle.swift` | 1,088: resolveLoadStyle 308, offersLoadStyleSwitch 308, offersLoadStyle 236, defaultLoadStyle 236 | `loadStyle.test.ts` (13) | vectors pass | The override round-trip through settings is not vectored (settings). |
| `pwa/src/lib/settings.ts` | `DeviceSettings.swift` | 1,136: read 1136 | `settings.test.ts` | partial | Every device setting's default, parser and limits are vectored; the envelope, its v1 migration, bar repair and inventories are in `DeviceSettingsTests.swift`. Not ported: `exercisePrefs` (StrengthStore's `ExercisePrefStore`), the cross-tab and owner-held writes (one process here), `bugButtonPos`, `firstRunDismissed`. |
| `pwa/src/lib/fuzzy.ts` | `Fuzzy.swift` | 1,978: score 1,520, rank 458 | `fuzzy.test.ts` | vectors pass | The exercise picker and the duplicate check on a new exercise (ST-156). |
| `pwa/src/lib/setReceipt.ts` | `SetReceiptRules.swift` | 831: projectSetReceipt 412, setQueueHeld 410, correctionWaiting 9 | `setReceipt.test.ts` (17) | vectors pass | Named `SetReceiptRules` (StrengthStore on the iPhone branch has a `SetReceipt`). Takes the PWA outbox's view of a queued write (`ReceiptQueueEntry`); the iPhone's log-backed receipt is not yet built on it. |

Approximate case counts are `it(`/`test(` lines and undercount `.each` tables.

## Beyond StrengthCore (`native/Packages`)

The write path is ported module by module into `StrengthStore` and
`StrengthSync` and tested there (`native/scripts/swift-test.sh
native/Packages`); none of it is vectored yet.

| TS module | Swift | Status |
| --- | --- | --- |
| `pwa/src/lib/outbox.ts` (`classify`, `deadKind`) | `StrengthSync/Classify.swift` | ported, tested; adds `hold` for `unsupported` |
| `pwa/src/lib/mutationOps.ts` | `StrengthStore/MutationEnvelopes.swift` | ported, tested against `native/fixtures/write-mutations.json` |
| `pwa/src/lib/mutationTransport.ts` | `StrengthSync/MutationContractTransport.swift` | ported, tested; deliberately differs: `unsupported` is held, never a direct write (`docs/rules/offline.md`) |
| `pwa/src/lib/markdown.ts`, `components/Markdown.tsx` | `StrengthSync/CoachMarkdown.swift`, `App/Sources/CoachReply.swift` | ported, tested; native also reads tables, http(s) links (host shown) and every heading level |
| `pwa/src/lib/coachDrafts.ts` | `StrengthSync/CoachDrafts.swift` | ported, tested: the confirm compares `programs.revision` in its own UPDATE (#111). |
| `pwa/src/lib/coachConsent.ts`, `components/CoachConsentSheet.tsx`, `CoachConsentSetting.tsx` | `StrengthSync/CoachConsent.swift`, `App/Sources/CoachNoticeView.swift` | ported, tested; words and version held together by `scripts/coach-notice.test.mjs`; the answer is changed in Coach, not in Settings |
| none (native only, #94) | `StrengthSync/CoachMemory.swift`, `App/Sources/CoachMemoryView.swift` | what the coach remembers: read, corrected and deleted online, tested |
| `pwa/src/lib/data.ts` (`syncOpenSessions`, plan edits) | `StrengthSync/OpenSessions.swift`, `SupabaseOpenSessions.swift`, `PlanEdits.swift` | ported, tested; `unsupported` never goes direct |
| `pwa/src/screens/Login.tsx` (`noAccount`) | `StrengthSync/NoAccount.swift` | ported, tested |
| the outbox flusher | `StrengthSync/UploadWorker.swift`, `StrengthStore/MutationLog.swift` | ported, tested |

## Modules not started

From the spec's section 12 table, in its dependency order. None is in
StrengthCore yet; where the iPhone app carries its own version, the note says so.

| TS module(s) | Notes |
| --- | --- |
| `loadPicture` | Next after plates in the spec's order. Not vectored yet. The iPhone's words are in `CoreBridge/LoadPresentation.swift`. |
| `restCue` | With `sessionFocus`. |
| `finishedProof` | LAST SET receipts: the spec asks for these as session-state vectors. |
| `prefill`, `templateLoads` | `prefill` without a planned load is `CoreBridge/Prefill.swift` (ST-157), tested there. Not vectored. |
| `calendar`, `record` | `record`'s list order, search, log overlay and goal steps are in `StrengthSync/Records.swift` (ST-155), tested there. Not vectored. |
| `setLine`, `prescriptionCopy`, `discardOutcome`, `skips`, `trainingScene`, `checkinWeek`, `review`, `planChanges`, `coachChanges` | |
| set-index allocation | Inline in `Session.tsx`; extract to a pure function, then vector it (vectors/README.md). |

## Open items

1. Generate per-test rows from the TypeScript test names (`*.test.ts` for
   the ten modules above, about 184 cases) and close each one. The vectors
   tagged `test` already carry these tests' inputs; the rows record that
   per test.
2. Done: `.github/workflows/swift.yml` runs the three packages (vectors
   included) and the unsigned Mac build on macOS whenever `native/`,
   `vectors/` or a vectored module changes.
3. A fresh reviewer reads each TypeScript module and its Swift port side by
   side (spec section 12, "Who does the porting").
4. Done: built and tested on Apple platforms (Xcode 26.6, macOS 26) locally
   and in that workflow.
