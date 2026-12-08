---
status: active
---

# Sync pull: the client contract

- **Branch:** `feat/sync-pull`
- **Date:** 2026-12-08
- **Tracking:** Linear ST-136. Decision: `docs/decisions.md`, 2026-12-08 (native sync engine is (B)).
- **Server:** `supabase/migrations/20261208010000_sync_changelog.sql`,
  `supabase/migrations/20261208010100_sync_pull.sql`.
- **Proofs:** `scripts/sync-pull.test.mjs` (parity, tombstones, paging, pings, retention, real
  concurrency), validate-db "ST-136", `scripts/view-perf.test.mjs` (budgets).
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
| `p_streams` | string[] or null | Pull only these streams (section 4). Null means all. |

It runs as the signed-in user, `SECURITY INVOKER`, so every row comes through RLS. It is
read-only, so a retry is always safe.

## 2. The response

```json
{
  "changes": [
    { "t": "sets", "k": "5f0c…", "r": { "id": "5f0c…", "user_id": "…", "load_kg": 100, "…": "…" } },
    { "t": "bodyweight_log", "k": "9a1e…", "r": null }
  ],
  "cursor": { "w": "1234567" },
  "done": true,
  "reset": false,
  "at": "2026-12-08T10:15:02.123+00:00"
}
```

- **`t`** is a table name from section 4.
- **`k`** is the row's key: one key column is its Postgres text value (a lower-case uuid, a
  `YYYY-MM-DD` date, digits). Several columns become a JSON array of text values, with Postgres'
  spacing, e.g. `["<uuid>", "2026-12-07", "garmin"]`. Store `k` beside the row (a `_k` column);
  never re-derive it.
- **`r`** is the whole row as PostgREST would return it (`to_jsonb`), minus columns that never ship
  (`coach_observations.evidence`). **`r: null` is a tombstone**: delete local row `k` of table `t`
  if you have it. A tombstone means "you may not see this row now". The row may be hard-deleted,
  discarded out of a filtered stream, moved to another owner, or never yours.
- **`done`**: `true` ends the round. The `cursor` in that response is your new watermark: persist
  it in the same local transaction as the page's changes. `false` means call again at once with the
  returned cursor.
- **`reset`**: `true` means your watermark is older than server retention (section 6). Delete every
  locally synced row for the streams you asked for, then pull again from `{}`. Never sent on a
  first pull.
- **`at`**: server time of this page. Keep the time of the last `done` page as "synced as of".

Changes inside a page are ordered by table, then key. Apply each page in one local transaction.
Treat each change as an upsert or a delete by `(t, k)`: applying a page twice is harmless.

## 3. Watermark semantics

The server keeps one entry per (user, table, key): the last transaction that touched that row.
The cursor's `w` is an `xid8` snapshot xmin, not a timestamp or a sequence. The client never reads
it as a number. This guarantees:

- **No missed rows.** Any transaction that committed after your round began is delivered next
  round, even if it started earlier than one you already saw. A naive "highest id seen" cursor
  missed 138 of 278 sets under 8 concurrent writers; this one missed 0.
- **Re-delivery happens.** A row can arrive in two rounds, or twice in one round. Upserts make it
  harmless.
- **Read-your-writes.** A pull started after `apply_mutation` returned includes that mutation's
  rows.
- **Small transactions stay whole.** A transaction's entries never split across pages, unless it
  touched more than 4x `p_limit` rows (a backfill or library re-seed). So a `client_mutations`
  ledger row arrives in the same page as the rows its mutation wrote.
- **Not a snapshot.** A round's pages are read at different moments, and the local store is
  consistent per row. "Empty" and "done" stay server-confirmed: a session is empty locally only if
  the last `done` is fresh and no pending or dead outbox item targets it (native spec §6).

**Interrupted rounds.** Persist each page's cursor with that page. After a crash, resume from the
last persisted cursor (mid-round or not). The paging test kills the device after each page,
writes, resumes, and reaches parity.

## 4. Streams

A stream is a priority group. Pull `my_config` + `my_plan` first for a first screen, then the rest.
**Keep one cursor per group you pull separately**, and always pull a group with the same
`p_streams` list.

| Stream | Tables | Notes |
| --- | --- | --- |
| `my_config` | `user_config`, `app_config`*, `mutation_versions`*, `data_origin_policy`*, `data_origin_overrides`, `integration_status` | * global rows |
| `my_plan` | `training_plans`, `plan_phases`, `phase_transitions`, `season_proposals`, `adaptation_proposals`, `guardrail_overrides`, `weekly_minimums`, `events`, `athlete_constraints`, `disruptions`, `programs`, `planned_workouts`, `prescriptions`, `training_maxes`, `goals` | discarded rows included; coach proposals included (the app shows and confirms them) |
| `my_training` | `sessions`, `sets`, `set_voids`, `set_notes`, `session_skips` | full history |
| `my_body` | `bodyweight_log`, `checkins`, `symptom_episodes`, `symptom_reports`, `pain_checks`, `red_flags`, `cycle_context`, `cycle_events`, `wellness_daily` | |
| `my_prefs` | `exercise_prefs`, `exercise_notes`, `coach_memory`, `coach_observations` (no `evidence`) | |
| `my_mutations` | `client_mutations` | full ledger; the device may drop rows older than 30 days locally |
| `my_endurance` | `activities` (only `discarded_at is null and duplicate_of is null`, as `v_live_activities`), `activity_laps`, `activity_annotations`, `gear`, `race_plans`, `race_debriefs` | a discard or duplicate mark arrives as a tombstone |
| `library` | `exercises` | seeded/curated/edited rows for everyone; a custom row only for its owner |

`events`, `athlete_constraints`, `disruptions` and `phase_transitions` are in `my_plan`, not
`my_endurance` as spec §6 listed them. Both halves read them, and the strength app must work
without ever pulling `my_endurance`.

**Never synced** (`sync.never_sync`, with reasons): `coach_usage`, `mcp_tokens`,
`integration_credentials`, `integration_tokens`, `ingest_devices`, `push_config`,
`push_subscriptions`, `push_subscription_revocations`, `rest_alerts`, `rest_alert_deliveries`,
`report_prompts`, `coach_access`, `feedback`, `plan_creation_receipts`, `exercise_owners`
(routing only), `valid_time_zones`, `activity_streams` (samples: fetch on demand).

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

## 6. Retention and reset

Entries for rows you can still see are kept forever, so a pull from `{}` is always complete. A
tombstone entry is pruned once it is 90 days old (`sync.prune`, daily via `pg_cron`). The server
records the highest pruned transaction. A cursor at or below it may have missed a delete, so its
pull returns `reset: true` (section 2). In practice only a device offline for more than 90 days
resets. A device that already saw those tombstones does not.

## 7. Errors

| SQLSTATE (PostgREST `code`) | When | Client action |
| --- | --- | --- |
| `28000` | no signed-in user | refresh the session; a retry with a valid token is safe |
| `22023` | malformed cursor, not an object, or unknown stream | a bug: drop the cursor for that group and pull from `{}` |
| `42501` | the token's role cannot execute it (anon) | sign in |
| 5xx, network | transient | retry with the same cursor, with backoff |

## 8. Cost (measured)

- PGlite, view-perf dataset (3 years, ~30k sets for the user): the initial sync and the
  caught-up round are reported by `scripts/view-perf.test.mjs`. The caught-up round that follows
  each ping is budgeted like every read RPC. The capture triggers add a budgeted ≤ 3 ms (PGlite)
  to a set insert and to a prescription insert.
- Postgres 16, spike: 30k-set initial sync in 1.7–1.85 s, 2.1 MB gzip at 1000 per page; first
  screen (config and plan) in 221 ms.
- The Swift apply loop has not been measured. ST-136's exit criteria measure it on a real device.
