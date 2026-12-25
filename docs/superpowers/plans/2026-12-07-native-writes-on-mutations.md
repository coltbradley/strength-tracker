---
status: active
---

# Native session and set writes onto `apply_mutation` (ST-88, after PR #66)

- **Branch:** `claude/native-iphone-v0-b453d2` (draft PR #43) wrote this plan;
  the work lands on the same branch as its own commits, or on
  `feat/native-mutation-transport` if #43 has merged first.
- **Contract:** `supabase/migrations/20261207010000` (dispatcher, ledger),
  `20261207010100` (session mutations), `20261207070000` (args hash),
  `20261207070100` (record mutations), `20261207070200` (plan wrappers);
  client reference `pwa/src/lib/mutations.ts`, `mutationOps.ts`,
  `mutationTransport.ts`; rollback `docs/deploy.md` ("A bad mutation").
- **Already done:** the plan editor sends `apply_plan_edit`, `swap_day_order`
  and `create_planned_workout` envelopes (commit 8591e5c), replayed through
  `apply_mutation` in PGlite.

## Progress

Steps 1 to 4 are built (`MutationEnvelopes`, `MutationContractTransport`,
the `wire_id` column, the Settings kill switch, and the replay including an
M5 run with every public table's write grants revoked). Step 5, the device
check against production, is what remains; then this plan moves to the
archive.

## Where the queued writes stand

The native log already has what the contract needs: every row carries a
durable `mutation_id` (UUID, minted at append, never re-minted on resend) and
a `version`. `PostgRESTTransport` sends them as direct PostgREST writes today.
The move changes the WIRE only, as the PWA's did: same log, same order, same
dependencies (the void held behind its replacement), same `classify` /
`deadKind`.

| Local name | Server mutation | Args (STRICT keys) | Notes |
|---|---|---|---|
| `insert_session` | `start_session` | `session_id`, `started_at`, `planned_workout_id?` | `SessionInsert.id` becomes `session_id` |
| `log_set` | `log_set` | the `SetRow` as it is (`id`, `session_id`, `exercise_id`, `set_index`, `load_kg`, `reps`, `performed_at` + optional `prescription_id`, `set_type`, `rest_seconds_actual`, `load_entry`, `entered_load`, `entered_unit`, `rpe`, `duration_seconds`) | `accepted` with `data.prescription_dropped` must update the local row's `prescription_id` to null, as the PWA's onLanded does |
| `void_set` | `void_set` | `set_id`, `replacement_set_id?` | send `replacement_set_id` for a correction: the server then refuses the void (`retry/parent_missing`) until the replacement is there, the held-void rule enforced server-side too |
| `set_note` | `set_set_note` | `set_id`, `note`, `updated_at` | `SetNoteUpsert` already stamps `updated_at` |
| `patch_session` | `finish_session` (has `ended_at`), `discard_session` (only `discarded_at`), else `patch_session` | `session_id`, `patch`, `field_timestamps`, `precondition: "none"` for finish/discard | the per-field stamps are the row's `created_at`, as today; a mixed discard is not guessed, it stays direct |
| `insert_session_skip` | `skip_entries` | `session_id`, `skips: [{id, exercise_id, scope, prescription_id?, reason?}]` | one skip per envelope, as the PWA sends |
| `insert_checkin`, `insert_symptom_episode`, `close_symptom_episode` | none yet | | stay direct (M5 plan, "Outbox, no mutation yet") |

Keep the local names. A table in the transport maps them (the PWA's
`opToMutation`), so no upcaster for rows already in a log is needed. A future
local rename would need one.

## Steps

1. **Pure mapping, tested.** `MutationEnvelopes.envelope(for: Mutation,
   client:)` in StrengthSync returns the envelope or nil (no mutation: direct).
   Args are absent rather than null when unset, except where the server's
   column wants an explicit null (`prescription_id` on a set may be null).
   Unit tests per row of the table above, plus a drift-checked fixture
   (`native/fixtures/write-mutations.json`) derived from the existing
   `write-payloads.json` queue.
2. **Answer handling in `PostgRESTTransport.perform`.** Turn the dispatcher's
   answer into the `TransportError` the worker already classifies, exactly
   as `mutationTransport.ts` does:
   - `accepted` (also `replayed: true`): acked.
   - `rejected(code)`: dead, with PostgREST's status for that SQLSTATE
     (`statusForRejection`: 23514 400, 23503/23505 409, 42501 403, named
     codes 422, server faults 500 and 'unknown').
   - `rejected(mutation_id_reused)`: dead, 'blocked'; Retry re-mints the id.
   - `retry(parent_missing)`: dead, 'blocked'; Retry once the parent lands.
     For a correction's void this is the normal wait; it should stay pending
     rather than dead while its replacement is pending in this log (check
     the dependency first).
   - `retry(server fault)`: dead, 'unknown'. `retry(other)`: retryable.
   - `unsupported` or PGRST202: HELD under the same wire id, never dead and
     never the direct write (`docs/rules/offline.md`; this step first said
     direct, as the PWA does).
   - A 200 whose body says `rejected` is NOT an ack (the README's warning).
   - The answer's `mutation_id` must be the one sent.
3. **Kill switch.** Server side it already works (delete the
   `mutation_versions` row: `unsupported`, held). Add the
   per-device switch: a Settings toggle, off by default, that sends direct.
   The demo and `-uitest` transports are unaffected.
4. **Replay.** Point `scripts/native-payload-replay.test.mjs` at
   `apply_mutation` for every mapped write, keeping the direct path for the
   three unmapped ones. Keep the existing assertions (idempotent second
   replay, the outcome table) and add: the second replay comes back
   `replayed: true` from the ledger; a void sent before its replacement is
   `retry/parent_missing` and lands after; a reused id is
   `mutation_id_reused`.
5. **Device check.** Log a session on TestFlight with the flag on, then
   confirm the `client_mutations` ledger holds every write
   (`platform = 'ios'`), and that killing `log_set` server-side holds the next
   set ("Waiting" in the queue sheet) until the row is back.

## What must not change

- A set shows as logged only after its `log_set` row commits locally; "Saved"
  needs `accepted` (or `replayed`) for that exact `mutation_id`.
- The void stays queued behind its replacement; never reorder.
- Another identity's rows are held, never sent, under either wire.
- Sign-out never deletes the log.

## Verification

```bash
cd native/Packages && swift test
node --test scripts/native-payload-replay.test.mjs
native/scripts/build.sh test
node scripts/validate-db.mjs
```
