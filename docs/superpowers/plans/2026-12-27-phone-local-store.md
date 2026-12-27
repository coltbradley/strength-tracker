---
status: active
---

# The iPhone app on the local store (ST-167)

- **Branch:** `feat/phone-local-store`, from `claude/serene-goldberg-hu1h6x` (PR #295) at `a156efed`.
- **Before it:** [`2026-12-22-native-sync-store.md`](2026-12-22-native-sync-store.md), whose
  "Left for later stages" this takes up. Contract:
  [`2026-12-08-sync-pull-contract.md`](../specs/2026-12-08-sync-pull-contract.md).
- **Inventory (2026-12-27):** `work-inventory --topic "local store sync pull phone"` finds nothing
  active. No remote branch imports `SyncedStore` or `SyncPull` in an app or in `native/Packages`.

## What was left, from the code

| Part | State at `a156efed` |
| --- | --- |
| `SyncedStore`, `SyncPull` | Built and tested. No app links them |
| Running a pull | Nothing calls `PullEngine.pull()` |
| The overlay | Not written. `SessionWrites.liveSets` and `SessionHistory.merged` lay the log over a server READ, and know nothing of a pass |
| Screens | Each fetches and caches for itself (`SupabaseReads`, `RecordService`) |
| Writes that skip the log | Plan edits, draft answers, training maxes, a new exercise, the overnight sweep, a coach turn. Nothing says the store is behind them |

## Steps, one commit each

1. **The pull runs.** Packages linked; `LocalSync` pulls on open, foreground, drained upload and
   network return. It never asks for a page while a workout is open. The switch is read here, so
   nothing runs until it is on.
2. **The overlay.** `LocalSync` answers from one moment of the store with the log laid over it.
3. **Screens:** Record and a past session; Today and the week strip; Program.
4. **The switch in Settings,** off by default.

## Rules

- **The log is the only truth for unsent work.** A mutation's overlay goes only when it was
  acknowledged before a pass began and that pass `isWhole`. Its id is then kept in the store file
  (`settled`), so it goes with the rows when the file goes.
- **A write that skips the log marks its group `behind`,** on disk, before it is sent and again
  after. A later pass clears the mark. Until then the screen reads as it does today.
  A new exercise marks nothing: a day that uses it does not add up until it is here, and a missing
  name is asked for.
- **While a workout holds a pull back,** the other screens read the server if the phone is online.
- **The store answers or it does not.** Not when a group it needs has never finished, is being
  re-read, is part way through a round, is behind, or was refused; nor when a planned day's rows do
  not add up. The screen then takes today's path, whole.
- **The workout screen does not read the store.** `SessionModel` keeps its server read, so a
  bootstrap that failed still disables LOG.
- **No metric is worked out here.** e1RMs, goals and a lift's records stay server views, cached.
- **Off means no copy:** switching off, signing out or another account's sign-in deletes the file.

## Status

Steps 1 to 4 are built. `LocalKeeper`, `LocalSync`, `LocalLink` and `LocalAnswers` in
`native/Packages` are tested on Linux: a kill at every request of a pull, account changes while a
store opens, resets, offline, a correction in flight, duplicate delivery, and random long lives. The
app's own files have only been parsed, and their logic type-checked outside the app.

## Left after this

1. Use it on a phone with the switch on: first pull, battery, a week of workouts. Then default on.
2. The Realtime ping and a slow timer.
3. The workout screen's plan and "last time" from the store; its sets only with a decision on the
   bootstrap rule.
4. The Mac app. Trimming the ledger. Removing the old path.
