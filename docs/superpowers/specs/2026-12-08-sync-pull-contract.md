---
status: active
---

# Sync pull: the client contract

- **Branch:** `feat/sync-pull`
- **Date:** 2026-12-08
- **Tracking:** Linear ST-136; audit fixes B-10 to B-14 in ST-164. Decision: `docs/decisions.md`,
  2026-12-08 (native sync engine is (B)).
- **Server:** `supabase/migrations/20261208010000_sync_changelog.sql`,
  `supabase/migrations/20261208010100_sync_pull.sql`; the `activities` filter:
  `supabase/migrations/20261223000000_sync_hidden_duplicates.sql`.
- **Proofs:** `scripts/sync-pull.test.mjs` (parity, tombstones, paging, pings, retention, real
  concurrency, and the B-10/B-11/B-12/B-14 cases), validate-db "ST-136", `scripts/view-perf.test.mjs`
  (budgets).
- **Reader:** the Swift `StrengthSync` pull that backs the iPhone and Mac local store.

Writes are out of scope: they stay on `apply_mutation` (`mutations.apply`). This document is only
how the device reads.

## 1. The call

```
POST {SUPABASE_URL}/rest/v1/rpc/sync_pull
Authorization: Bearer <user access token>
apikey: <anon key>
Content-Type: application/json

{ "p_cursor": {}, "p_limit": 1000, "p_streams": null }
```

| Field | Type | Meaning |
| --- | --- | --- |
| `p_cursor` | object | `{}` for an initial sync; otherwise the `cursor` from the last response, sent back unchanged. Opaque: never build or edit one. |
| `p_limit` | int | Entries per page, clamped to 1..5000. Default 1000. |
| `p_streams` | string[] or null | Pull only these streams (section 4). Null means all. An empty list, or a null entry, is refused (`22023`): it would select nothing, answer `done` and move the watermark past the group's changes. |

It runs as the signed-in user, `SECURITY INVOKER`, so every row comes through RLS. It is
read-only, so a retry is always safe.

## 2. The response

```json
{
  "changes": [
    { "t": "sets", "k": "5f0c…", "r": { "id": "5f0c…", "user_id": "…", "load_kg": 100, "…": "…" } },
    { "t": "bodyweight_log", "k": "9a1e…", "r": null }
  ],
  "cursor": { "e": "3f2a…", "v": 8, "w": "1234567" },
  "done": true,
  "reset": false,
  "at": "2026-12-08T10:15:02.123+00:00"
}
```

A reset page has no changes, `"cursor": {}`, `"done": false`, `"reset": true` and one more field,
`"reset_reason"`: `"epoch"`, `"schema"` or `"retention"` (section 6). The client's action is the
same for all three; the reason is for logs.

- **`t`** is a table name from section 4.
- **`k`** is the row's key: one key column is its Postgres text value (a lower-case uuid, a
  `YYYY-MM-DD` date, digits). Several columns become a JSON array of text values, with Postgres'
  spacing, e.g. `["<uuid>", "2026-12-07", "garmin"]`. Store `k` beside the row (a `_k` column);
  never re-derive it.
- **`r`** is the whole row as PostgREST would return it (`to_jsonb`), minus columns that never ship
  (`coach_observations.evidence`). Keep columns you do not know (store `r` whole, or ignore them):
  a server change that needs every device to re-read a stream bumps its schema version, and the
  pull then answers `reset` (section 6). Never require a column to be present.
- **`r: null` is a tombstone**: delete local row `k` of table `t` if you have it. A tombstone means
  "you may not see this row now". The row may be hard-deleted, discarded out of a filtered stream,
  moved to another owner, or never yours.
- **`done`**: `true` ends the round. The `cursor` in that response is your new watermark: persist
  it in the same local transaction as the page's changes. `false` means call again at once with the
  returned cursor.
- **`reset`**: `true` means your cursor cannot continue (section 6): it is from another server
  epoch, from before a schema bump of a stream it covers, or older than server retention. Delete
  every locally synced row for the streams you asked for, then pull again from `{}`. (Equivalent:
  pull from `{}` into the existing store, and when that round is `done`, delete that group's rows it
  did not deliver.) Pending and dead outbox items are not synced rows: keep them.
- **`at`**: server time of this page. Keep the time of the last `done` page as "synced as of".

Changes inside a page are ordered by table, then key. Apply each page in one local transaction.
Treat each change as an upsert or a delete by `(t, k)`: applying a page twice is harmless.

## 3. Watermark semantics

The server keeps one entry per (user, table, key), stamped by the last transaction that touched
that row (never moved back to an older xid).
The cursor's `w` is an `xid8` snapshot xmin, not a timestamp or a sequence. The client never reads
it as a number. This guarantees:

- **No missed rows.** Any transaction that committed after your round began is delivered next
  round, even if it started earlier than one you already saw. A naive "highest id seen" cursor
  missed 138 of 278 sets under 8 concurrent writers; this one missed 0.
- **Re-delivery happens.** A row can arrive in two rounds, or twice in one round. Upserts make it
  harmless.
- **Read-your-writes, per round.** A round that begins after a transaction committed ends (`done`)
  with that transaction's rows, or later versions of them. So a round started after
  `apply_mutation` returned includes that mutation's rows. This holds under concurrent writers
  because compaction only moves an entry forward: a transaction with an older xid that rewrites the
  row later keeps the newer txid, so the entry never jumps behind a round's scan (proved on a real
  server in `scripts/sync-pull.test.mjs`, "B-10: a round that begins after a mutation committed").
- **Entries that share a txid stay on one page**, within one call and one `p_streams` list,
  unless there are more than 4x `p_limit` of them (a backfill or library re-seed). This is NOT a
  promise that a mutation's ledger row and its data arrive together: see "Ledger rows and
  overlays" below.
- **Not a snapshot.** A round's pages are read at different moments, and the local store is
  consistent per row. "Empty" and "done" stay server-confirmed: a session is empty locally only if
  the last `done` is fresh and no pending or dead outbox item targets it (native spec §6).

**Ledger rows and overlays (B-10).** A `client_mutations` row proves that its mutation's data is in
the local store only at the END of a pull round, never on the page it arrives in. Two things
separate a ledger row from its data:

1. **Compaction.** The log keeps one entry per row, stamped by the last transaction that touched it.
   If a later write (another device, a second mutation) touches a row the mutation wrote, that row's
   entry moves forward to the later transaction, so it pages after the ledger row and can land on a
   later page. `scripts/sync-pull.test.mjs` shows it with `p_limit = 1`: ledger row on one page, the
   session on the next.
2. **Separate stream groups.** `my_mutations` has its own cursor. A mutation that commits after the
   data group's round and before the ledger group's round arrives as a ledger row with no data.

The rule, for dropping the outbox overlay of an accepted mutation:

- **One group** (`p_streams: null`): drop it when the round that delivered its ledger row, or any
  later round, is `done`.
- **Several groups:** a sync pass pulls `my_mutations` FIRST, to `done`, then every data group to
  `done`. At the end of the pass, drop the overlays whose ledger row was in the local store before
  the data rounds began. A ledger row that arrives later waits for the next pass.
- Never drop an overlay per page, and never because a ledger row arrived in a pass whose data rounds
  had already started. Until the overlay goes, show the overlaid value: "LAST SET" and "Synced"
  claim only what a done round proved.

Why this works: a ledger row is written last in its mutation's transaction and never changes, so
when a round delivers it, the mutation's data entries are visible at the same or later positions and
the same round reaches them before `done`. With separate groups, a ledger row in the store was
committed before the data rounds began, and read-your-writes per round does the rest.
The upload receipt from `apply_mutation` is the same evidence, so a client may use it instead of
the ledger row, on the same condition: it arrived before the data rounds began.

**Ledger retention (ST-185).** The server deletes ledger rows older than 400 days
(`public.purge_client_mutations`, daily). Each deletion reaches the device as a tombstone for that
`client_mutations` key, like any delete.

- A tombstone is not an arrival. It deletes the local ledger row and nothing else: it does not ack a
  mutation, does not drop an overlay, and never brings back an overlay already dropped. Overlay drop
  and `acked` are one-way; deleting a ledger row locally (this tombstone, or the device's own 30-day
  trim) changes neither.
- A mutation still unacknowledged whose ledger row was purged before the device saw it (a lost
  response, then more than 400 days without a successful send) keeps its overlay. Send it again
  under the same id: the server finds no ledger row, runs it again, and answers `accepted` with
  `replayed: false` and nothing created or changed (every queued mutation is idempotent by its
  client ids and field stamps), and ledgers it afresh. That receipt, or the fresh row's arrival,
  drops the overlay by the rule above.
- Past the window the server can no longer refuse the same id with other args
  (`mutation_id_reused`); a client never reuses an id for other bytes.

`scripts/sync-pull.test.mjs` ("ST-185 (C-6)") runs both cases. Reasoning:
`docs/decisions.md` 2026-12-08, "Low database findings C-5 to C-7 (ST-185)".

**Interrupted rounds.** Persist each page's cursor with that page. After a crash, resume from the
last persisted cursor (mid-round or not). A resumed data round began before this pass read the
ledger, so its `done` proves nothing for the overlay rule above: run one more full round of that
group before dropping an overlay (`PullEngine` does). The paging test kills the device after each page,
writes, resumes, and reaches parity.

## 4. Streams

A stream is a priority group. In every pass, pull `my_mutations` first (it is small; section 3,
"Ledger rows and overlays"), then `my_config` + `my_plan` for a first screen, then the rest. **Keep
one cursor per group you pull separately**, and always pull a group with the same `p_streams` list:
the cursor's schema version covers exactly the streams it was issued for.

| Stream | Tables | Notes |
| --- | --- | --- |
| `my_config` | `user_config`, `app_config`*, `mutation_versions`*, `data_origin_policy`*, `data_origin_overrides`, `integration_status`, `athlete_training_prefs` | * global rows |
| `my_plan` | `training_plans`, `plan_phases`, `phase_transitions`, `season_proposals`, `adaptation_proposals`, `adaptation_outcomes`, `guardrail_overrides`, `weekly_minimums`, `events`, `athlete_constraints`, `disruptions`, `programs`, `planned_workouts`, `prescriptions`, `training_maxes`, `goals` | discarded rows included; coach proposals included (the app shows and confirms them) |
| `my_training` | `sessions`, `sets`, `set_voids`, `set_notes`, `session_skips` | full history |
| `my_body` | `bodyweight_log`, `checkins`, `symptom_episodes`, `symptom_reports`, `pain_checks`, `red_flags`, `cycle_context`, `cycle_events`, `wellness_daily`, `screening_answers` (only `withdrawn_at is null`) | a withdrawn screening answer set arrives as a tombstone (TP-12), and so does one its owner then deletes (decision 7, 2026-12-09) |
| `my_prefs` | `exercise_prefs`, `exercise_notes`, `coach_memory`, `coach_observations` (no `evidence`) | |
| `my_mutations` | `client_mutations` | the server keeps 400 days of ledger and purges older rows, which arrive as tombstones (section 3, "Ledger retention"); the device may drop rows older than 30 days locally |
| `my_endurance` | `activities` (hidden duplicates included; only `discarded_at is null or duplicate_of is not null`), `activity_laps`, `activity_annotations`, `gear`, `race_plans`, `race_debriefs`, `fuel_presets` (TP-10, retired ones included), `zone_sets` (proposals included) | a discard arrives as a tombstone; a duplicate mark, a new canonical row and an un-hide arrive as the row with its new `duplicate_of` ("Hidden duplicates", below) |
| `library` | `exercises` | seeded/curated/edited rows for everyone; a custom row only for its owner |

**Hidden duplicates (20261223000000).** The pull sends an activity that is a
copy of another, with the id of the one that counts in `duplicate_of`. A client
that lists, counts or sums activities must leave out every row whose
`duplicate_of` is not null, as `v_live_activities` does. It keeps those rows
because a note (`activity_annotations.activity_id`) or a race
(`events.activity_id`) may name the copy: follow `duplicate_of` once, never
twice. A name with no activity row here was discarded, once `my_endurance` has
finished a round; before that it is not known. Reasoning: `docs/decisions.md`,
2026-12-22, "The sync sends hidden duplicates".

`events`, `athlete_constraints`, `disruptions` and `phase_transitions` are in `my_plan`, not
`my_endurance` as spec §6 listed them. Both halves read them, and the strength app must work
without ever pulling `my_endurance`.

**Never synced** (`sync.never_sync`, with reasons): `coach_usage`, `mcp_tokens`,
`integration_credentials`, `integration_tokens`, `ingest_devices`, `push_config`,
`push_subscriptions`, `push_subscription_revocations`, `rest_alerts`, `rest_alert_deliveries`,
`report_prompts`, `coach_access`, `feedback`, `plan_creation_receipts`, `exercise_owners`
(routing only), `valid_time_zones`, `activity_streams` (samples: fetch on demand),
`activity_routes` (GPS geometry, ST-178: fetch on demand), `activity_ski_legs` (placed on it: the same), `endurance_sync_usage`,
`activity_weather` (read through `v_activity_conditions`), `area_forecast` (read through
`run_outlook`, stale within a day), `weather_fetches` and `weather_sources` (the sync's own queue).

A new public table fails validate-db until it is registered or listed as never-sync, so this list
cannot silently go stale.

### Views

Views are never synced. A screen either ports a view locally or calls it and caches the result
with its `at` time. The spec §6 table stands. The views added since then:

| View | Treatment |
| --- | --- |
| `v_live_activities`, `v_activity_annotations`, `v_race_debriefs`, `v_cycle_screen` | local port (row filters over synced tables) |
| `v_phase_state`, `v_phase_transition_proposals`, `v_disruptions`, `v_disruption_proposals`, `v_activity_annotation_proposals`, `v_race_debrief_proposals`, `v_injury_proposals`, `v_adaptation_proposals`, `v_active_adaptations`, `v_active_guardrail_overrides` | local port: proposal and "current" filters over synced rows, held to parity vectors |
| guardrail evaluation (`v_strength_gate_inputs`, `v_strength_fatigue_flags`, `v_training_gaps`, `v_wellbeing_signals`, `v_weekly_continuity`, `v_weekly_session_load`, `v_endurance_session_load`, `v_strength_session_load`, `v_gear_mileage`, `v_race_lap_splits`, `v_strength_benchmarks`, capacity views) | RPC and cache with "as of": derived metrics stay in SQL |

`v_activity_annotations`, `v_activity_annotation_proposals` and
`v_race_debriefs` are not plain row filters: each follows `duplicate_of` from a
hidden copy to the activity that counts ("Hidden duplicates", above).

## 5. The ping

After a write commits, the server sends one Realtime Broadcast per affected user per
transaction. The ping carries no data.

- **Channel:** private. Topic `sync:<own user uuid>`; `sync:library` for global changes (library,
  `app_config`, `mutation_versions`, `data_origin_policy`).
- **Event:** `changed`. **Payload:** `{}`; Realtime may add an `id`. Ignore the payload.
- **Auth:** subscribe with the user's access token, `config: { private: true }`. The RLS policy
  `sync_ping_receive` on `realtime.messages` admits only your own topic and `sync:library`.
- **On a ping:** start a pull round for every stream group, coalescing pings that arrive while a
  round is running into one more round.
- **Pings are hints, not the source of truth.** One can be lost: Realtime down, socket asleep,
  app suspended. Also pull on launch, on foreground, on reconnect, after every `apply_mutation`,
  and on a slow timer while open. A Realtime failure never fails a write
  (`realtime.send` downgrades its errors to warnings).

## 6. Epoch, schema version, retention and reset

A cursor carries everything the server needs to know whether the device can continue from it. All
three checks run on every call except `{}`, and all three answer the same `reset` (section 2).

**Epoch** (`reset_reason: "epoch"`). The watermark is an `xid8`, which means something only on the
database timeline that issued it. After a restore, point-in-time recovery or a move to another
cluster, transaction ids rewind or restart, and a device's watermark would filter out every new write
(`txid < w`) without any error. So the cursor carries the server epoch, a digest of:

- the cluster's system identifier (changes with a new cluster: a dump restored into a new project,
  `pg_upgrade`);
- its WAL timeline (changes with point-in-time recovery and with failover);
- `sync.epoch`, a uuid that only `sync.rebase` changes. The restore runbook runs it after any
  restore (section 9). It is the only signal for a restore that keeps the cluster and the timeline (a
  disk snapshot, a dump restored into the same project), because the row is restored with the data.

The pull also answers `epoch` to a cursor whose xids are above anything the server has issued, which
only a rewind produces (skipped on a read replica, where replay can lag). That catches an unrebased
restore only until new writes carry the server past the device's watermark; the test "a restore
that rewinds xids ... stalls a device silently until sync.rebase" shows both halves. A cursor from
before epochs existed has none, and resets once.

**Schema version** (`"schema"`). Each stream has a version (`sync.streams`), and the cursor carries
the sum over the streams it covers. A server change that alters rows without writing change entries
(a column added with a default, a column retyped, a narrower stream filter) bumps the version of
the streams it touches, and only cursors covering those streams reset. A group that does not cover
the bumped stream continues.

**Retention** (`"retention"`). Entries for rows you can still see are kept forever, so a pull from
`{}` is always complete. A tombstone entry is pruned once it is 90 days old (`sync.prune`, daily via
`pg_cron`). The server records the highest pruned transaction (the horizon):

- An incremental round (`w > 0`) resets if the horizon is at or above `w`: it may have missed a
  delete. In practice only a device offline for more than 90 days resets; one that already saw those
  tombstones does not.
- A first round (`w = 0`, B-12) holds only what it has stored since it began. It resets if a prune
  that ran after the round began removed an entry at or above the round's start snapshot: a row it
  stored may have been deleted and lost its tombstone. The cursor records the horizon the round
  began under (`h`) for this. A first round paused while a prune removed only older tombstones
  continues.
- A pull from `{}` never resets for retention.

## 7. Errors

| SQLSTATE (PostgREST `code`) | When | Client action |
| --- | --- | --- |
| `28000` | no signed-in user | refresh the session; a retry with a valid token is safe |
| `22023` | malformed cursor, not an object, unknown stream, or an empty `p_streams` (or one with a null entry) | a bug: drop the cursor for that group and pull from `{}` |
| `42501` | the token's role cannot execute it (anon) | sign in |
| 5xx, network | transient | retry with the same cursor, with backoff |

## 8. Cost (measured)

- PGlite, view-perf dataset (3 years, ~30k sets for the user): the initial sync and the
  caught-up round are reported by `scripts/view-perf.test.mjs`. The caught-up round that follows
  each ping is budgeted like every read RPC. The capture triggers add a budgeted ≤ 3 ms (PGlite)
  to a set insert and to a prescription insert.
- Postgres 16, spike: 30k-set initial sync in 1.7–1.85 s, 2.1 MB gzip at 1000 per page; first
  screen (config and plan) in 221 ms.
- Capture on the write path (B-13), local Postgres 16.15, `fsync=on`, one single-row `sets` insert
  per transaction as `authenticated` under RLS, 1,500 per arm, three runs: +0.09 to +0.14 ms on a
  0.74–0.86 ms insert (+11 to +18%); +0.16 to +0.21 ms (+20 to +26%) with a stand-in
  `realtime.send` that inserts one `realtime.messages` row per transaction. A 2,000-row statement:
  +3 to +29% (noisy, 15 per arm). The hosted number, with the real `realtime.send`, can only be
  measured after deploy.
- The Swift apply loop has not been measured. ST-136's exit criteria measure it on a real device.

## 9. Server obligations

What keeps the guarantees above true as the server changes. validate-db enforces the first two.

- **A new public table** is registered (`sync.register`) or listed in `sync.never_sync`, in the
  migration that adds it.
- **A migration that changes what a stream returns** ends with
  `select sync.stream_changed('<stream>', <repull>, '<why>')`: a column added, dropped, renamed or
  retyped on a synced table, a table registered, a filter or exclusion changed. `repull = true` bumps
  the stream's version, so every device re-pulls it; use it when existing rows changed without a
  change entry (a column added with a default, a retype, a narrower filter, a dropped column the
  client should forget). `repull = false` only records the new shape; use it when an incremental pull
  already delivers the change (a newly registered table is backfilled; a nullable column with no
  default reads as absent; a backfill done with `UPDATE` writes entries). validate-db fails while a
  stream's live shape differs from the recorded one.
- **Migration dates and apply order.** Deploy pushes with `--include-all`, so a migration dated
  after the sync migrations but merged before them applies before them in production and after
  them on a fresh database. Its change is already in production's initial registry, so its decision
  is `repull = false`, recorded in a migration dated after it
  (`20261208135000_sync_shapes_after_main.sql` does this for `guardrail_overrides.basis`). Until
  the sync migrations merge, merging `main` into their branch can need that file extended. After
  they merge, a migration dated before the newest sync migration runs before it on a fresh
  database, where the shape that migration records can hide the change: date new migrations after
  it.
- **A key column retyped, or a key changed** (columns added, removed or reordered): call
  `sync.register` for that table again before `sync.stream_changed(..., true, ...)`. The pull's
  fetch and visibility SQL are generated at registration with the key's types baked in, and a
  version bump does not regenerate them: a `uuid` key retyped to `text` would still be compared
  as `uuid[]`. If the key's text encoding changes too, rewrite that table's `sync.changes` keys in
  the same migration (`delete` its entries, then `sync.backfill`) so no entry keeps the old form.
- **After any restore** of the database (a backup, point-in-time recovery, a dump into a new or the
  same project), run `select sync.rebase('<what was restored, and when>')` before devices reconnect
  (`docs/deploy.md`, Rollback). It rebuilds the change log from the tables in the current timeline's
  xids, resets the horizon and starts a new epoch, so every device resets once. Writes acknowledged
  after the restore point are gone from the server, and a device's reset drops them from its synced
  store too; its outbox (unacknowledged writes) replays as usual.
