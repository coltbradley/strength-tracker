---
status: active
---

# Native sync client, stage 1: the local store and the pull engine (ST-167)

- **Branch:** `feat/native-sync-store`, from `origin/main` at `feeda83d`.
- **Contract:** `docs/superpowers/specs/2026-12-08-sync-pull-contract.md`.
  Decision (B): `docs/decisions.md`, 2026-12-08.
- **Inventory (2026-12-22):** `work-inventory --topic "sync store pull native"
  --paths native/` matches #240 and #43, whose `native/Packages` holds the
  mutation log, the upload worker and a fetch-and-cache read. Its README says
  "Not yet: the download engine (sync pull, ST-167)". No branch has a pull client.
- **Order:** the forward plan puts ST-167 after #240. This stage is packages only,
  so it does not wait for it and touches none of its files.

## This stage

| Part | Where |
| --- | --- |
| One SQLite file per account; rows, cursors, "synced as of"; additive schema | `native/StrengthStore` (`SyncedStore`) |
| The pull: groups, pages, tombstones, resets, resume, retries, coalesced calls | `native/StrengthSync` (`SyncPull`) |
| A few typed reads: sessions, live sets, an exercise's name | `SyncedStore/Reads.swift` |
| The real `sync_pull`'s answers, recorded, with a check that they are current | `scripts/build-sync-pull-fixtures.mjs`, `scripts/sync-pull-fixtures.test.mjs` |
| macOS CI | `.github/workflows/swift.yml` |

## Where each contract rule is tested

| Rule | Test |
| --- | --- |
| Request shape, opaque cursor (1) | `theRequestIsTheContracts`, `theCursorGoesBackAsItCame` |
| Upsert, tombstone, key as given, unknown columns and tables (2) | `ApplyTests`, `everyRecordedPassEndsAsTheServerHasIt` |
| Page and cursor in one transaction (2) | `aPageThatFailsAnywhereLeavesNothing` |
| Interrupted rounds (3) | `aPullCutAnywhereResumes`: every request, cut five ways |
| Late commits, re-delivery, compaction (3) | `aLongLifeEndsAsTheServerHasIt`, 60 seeds |
| Ledger first; what a pass proves (3) | `theGroupsCoverEveryStreamOnce`, `aResumedRoundIsFollowedByOneThatBeganInThisPass` |
| A cursor per group and stream list (4) | `aChangedStreamListStartsAgain`, `theGroupsCoverEveryStreamOnce` |
| One more round per burst of pings (5) | `callsDuringAPassBecomeOneMorePass` |
| Epoch, schema, retention resets (6) | the recording has all three; `RereadTests` |
| Errors (7) | `AnswerTests` |

## Stage 2: the local views (branch `feat/native-local-views`)

Item 4 below, packages only. Inventory (2026-12-22): no other branch has one.

| Part | Where |
| --- | --- |
| 16 views over the synced rows, and following an answer | `native/StrengthStore`: `LocalViews.swift`, `LocalReads.swift`, `ViewRows.swift` |
| The real views' answers on a set clock, with a check that they are current | `scripts/build-local-views-fixtures.mjs`, `scripts/local-views-fixtures.test.mjs` |
| Parity, and each rule broken in turn | `LocalViewsTests` |

Not ported, with the reason: `docs/decisions.md`, 2026-12-22, "Local views".

## Stage 3: hidden duplicates (branch `feat/sync-duplicate-links`)

The three views stage 2 left out, and what they needed from the server.
Inventory (2026-12-22): no other branch touches the pull or the local views.

| Part | Where |
| --- | --- |
| The pull sends hidden copies, and every device re-pulls the stream once | `20261223000000_sync_hidden_duplicates.sql` |
| Each move of a link reaches a device that had it; one that synced before gets them | `scripts/sync-pull.test.mjs`, "hidden duplicate" |
| The three views, recorded and broken like the rest | `LocalViews.swift`, `LocalViewsTests` |

The options and the choice: `docs/decisions.md`, 2026-12-22, "The sync sends
hidden duplicates".

## Left for later stages of ST-167

The iPhone's share of 2, 3, 5 and 6 is built behind a switch:
[`2026-12-27-phone-local-store.md`](2026-12-27-phone-local-store.md).

1. **Measure on a phone.** Decision (B) is to be revisited with numbers if the
   client's cost is high. Only Linux is measured.
2. **After #240 merges:** wire both apps; settle the module names with
   `native/Packages`; replace `AccountCache` and `ReadCache`. Sign-out must call
   `PullEngine.stop()`, then `LocalStore.erase()`.
3. **Overlay:** the mutation log's pending writes over these rows, dropped only
   after a pass that `isWhole`, for ledger rows held before its data rounds began.
4. **Local views:** done (stages 2 and 3).
5. **The Realtime ping,** and pulls on launch, foreground, reconnect, upload and a
   slow timer. `pull()` already coalesces.
6. **"Empty" as server-confirmed:** freshness from `GroupState.syncedAt` plus no
   pending or dead write.
7. **Trimming the local ledger** to 30 days (optional in the contract).
