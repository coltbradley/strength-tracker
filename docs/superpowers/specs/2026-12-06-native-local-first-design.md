---
status: active
---

# Native apps on a local-first, server-authoritative core

- **Branch:** `feat/native-local-first`
- **Date:** 2026-12-06 (revision 2: research and adversarial review folded in)
- **Status:** Approved 2026-12-06 (`docs/decisions.md`). Being built: StrengthCore
  (15 vectored modules), StrengthStore (the mutation log) and StrengthSync
  (the upload worker and online reads) in `native/Packages`, the iPhone app
  (`native/App`, on TestFlight) and the Mac app shell. Not built yet: the
  download engine, the overlay projection and local views. Current state:
  `native/README.md`.
- **Tracking:** Linear project "Native apps on a local-first core" (team ST).
- **Spike plan:** `docs/superpowers/archive/plans/2026-12-06-sync-spike.md`
- **Evidence:** four research and review passes on 2026-12-06 (competitor apps,
  sync engines, Apple platform, adversarial review against this repo). Their
  sources are listed at the end.

## 1. What "best in class" means here

The aim is the best strength log and coaching app available, not the smallest
change to the current one. The bar, from a survey of Hevy, Strong, Fitbod,
JuggernautAI, RP Hypertrophy, Boostcamp, TrainHeroic, Liftin', Gravl, SmartGym,
Reps & Sets, Massiv and Apple's own Fitness+ Gym Strength:

### Table stakes (every serious app in 2026 has these)

- **The wrist device is the athlete's Garmin, not an app we build.**
  - Planned runs reach the watch as structured workouts with real targets.
  - Recorded runs flow back automatically.
  - Strength sets are logged on the phone, which never loses them.
- **Live Activity and Dynamic Island** for rest and the current exercise.
- **Offline-first phone logging** with automatic backup and sync.
- **HealthKit:** write workouts, read bodyweight.
- **Logging basics:** supersets, set tags, plate and warm-up calculators, kg/lb,
  RPE, e1RM and PR charts, notes.
- **Platform reach:** widgets, App Intents and Siri.
- **Data portability:** CSV export, and import from Strong/Hevy exports.
- **An LLM link to your data.** Hevy ships Claude/ChatGPT connectors; we already
  have MCP.

### What users hate (and we must never do)

- Sets lost or reset on watch–phone desync.
- History lost after an update.
- Sync that deletes sets.
- Lock-in: Strong cannot re-import its own CSV.
- Rigid load models.
- Paywalled watch apps.
- "AI" that is only an algorithm.

### Where we win (the differentiators)

1. **A visible per-set receipt** (on this phone, sending, saved) and a
   zero-loss guarantee that holds under faults. No competitor shows this, and
   losing sets is the top complaint about every one of them.
2. **Append-only history with corrections as voids.** Sync can never silently
   rewrite the past.
3. **A real coach's program parsed from a screenshot,** with a human confirm
   step and diffs, then edited by an AI that reads the same log.
4. **A coach and an AI on the same data:** in-app coach plus MCP over plan, log,
   readiness and memory. TrainHeroic has the coach without AI; Fitbod has the
   AI without a coach.
5. **Loads quoted exactly as entered** (per side, typed unit), with ramps and
   warm-ups as real plan structure.
6. **Readiness as context the coach explains,** never a fake composite score.
7. **A hybrid intelligence tier.** Apple's on-device Foundation Models parse
   "5 at 225, felt like an 8" offline and summarise a session instantly; Claude
   does the coaching and programming.
8. **Parity across iPhone and Mac from native SwiftUI,** adopting new
   Apple features first.

Apple's Fitness+ Gym Strength (beta since 27.3) now generates plans but does not
log rep-level sets against a coach's program. That is our lane.

## 2. Decision

1. **Clients are native Apple apps from one SwiftUI codebase:** iPhone and Mac,
   plus widget, control and Live Activity extensions. **No Apple Watch app**
   (owner decision, 2026-12-06): athletes wear Garmin, so the wrist is reached
   through Garmin workouts (see `2026-12-06-adaptive-training-design.md`).
2. **Each device has a local SQLite database.** The UI never waits on the network.
3. **Downloads:** a sync engine streams each user's rows from Postgres into that
   database. Two candidates, both built in the spike before choosing: PowerSync (Sync
   Streams), or our own pull through PostgREST, which keeps RLS as the only
   boundary.
4. **Uploads: our own durable mutation log on the device,** not the engine's
   row-level CRUD queue. Each entry is a named, versioned mutation that the
   server validates in one transaction. Pending writes are shown through a local
   overlay (section 4). This keeps every guarantee the PWA outbox gives today:
   nothing refused is deleted, a stuck write never blocks downloads, and dead
   writes are exportable and repairable.
5. **Postgres remains the source of truth.** RLS, triggers, SQL views, MCP and
   the coach keep their roles.
6. **Web keeps only what must be web** (sign-in, the OAuth consent page MCP
   clients use, account and export) once the native apps reach parity. This
   depends on open question Q1 (does anyone need a non-Apple client?).

### Why each choice

- **SwiftUI** rather than React Native, Flutter or Kotlin Multiplatform.
  - Live Activities, controls and widgets must be Swift regardless.
  - The native apps (SmartGym, Reps & Sets) adopt new Apple features first;
    Hevy, on React Native, follows.
  - Multiplatform SwiftUI gives the Mac from the same code.
  - Desk already uses a shared Swift core package.
- **Server-authoritative,** not CRDTs. Our correctness lives in server rules:
  the authored-load trigger, plan locks, append-only RLS, owner scoping. CRDTs
  merge anything, and they suit shared rich text, not a one-writer-per-user
  training log. CloudKit-based options (SQLiteData, SwiftData + CloudKit) are
  also out:
  - the server cannot validate writes;
  - App Review 5.1.3(ii) bars personal health data in iCloud.
- **PowerSync for downloads.** It is the only surveyed option that has all of:
  - a GA native Swift SDK (a pure Swift + Rust core since v1.14);
  - Postgres/Supabase as the source of truth;
  - offline support;
  - per-user partial replication (Sync Streams, GA since 2026-05-14);
  - live streaming.

  The rest fall out:
  - **Zero:** TypeScript only, no offline writes.
  - **Electric:** no official Swift client.
  - **Ditto and Couchbase:** no Postgres path.
  - **Realm sync:** end of life.
  - **Convex:** no offline.
  - **Supabase:** says it will partner with sync engines rather than build one.
- **Our own upload path** because PowerSync's CRUD queue fails two of our rules:
  - a refused write is overwritten by the next checkpoint, deleting the only
    copy;
  - downloads wait until the upload queue drains, so one stuck write freezes
    every plan update.

  Owning the mutation log keeps those guarantees and keeps the engine
  replaceable for reads.
- **The runner-up gets an equal hearing, not just a fallback:** roll our own
  downloads through PostgREST.
  - A per-user change log fed by triggers, with an `xid8`/snapshot-xmin
    watermark (commit order is not timestamp order, so `updated_at` and
    bigserial cursors miss rows).
  - Tombstones for hard deletes.
  - Supabase Realtime **Broadcast** as the change ping (Postgres Changes does not
    scale).
  - Upload side unchanged.
  - **Its advantage:** RLS stays the **only** read boundary. There is no
    replication slot, no second service and no RLS-bypassing filter layer.
  - **Its cost:** we own checkpoint consistency and gap recovery.
  - The spike **builds** a minimal version (S12), and the decision weighs
    security surface and operations, not only speed. For a small, mostly
    append-only dataset it may well win.

## 3. Architecture

```
 Device (iPhone / Mac)        
 ┌───────────────────────────────────────────────────────────────┐
 │ StrengthUI ── reads ──► local views = synced ∪ overlay        │
 │     │                         ▲            ▲                  │
 │     │ mutate                  │            │ project           │
 │     ▼                         │            │                  │
 │  mutation log (local only, durable) ───────┘                  │
 │     │ upload (ours)            synced tables ◄── sync engine  │
 └─────┼──────────────────────────────────────────────▲──────────┘
       ▼                                              │ streams
  Supabase: mutations schema (app_mutator, RLS,       │
            triggers, ledger) ─────► Postgres ──── replication
                                        │
                     MCP server, coach, SQL views
```

### Swift packages

| Package | Holds |
| --- | --- |
| `StrengthCore` | Domain types, mutation catalogue and upcasters, load maths (`buildSetLoad`, `isAcceptedAuthoredLoad`, `solveTypedLoad`, `stageLoad`, `loadableDefault`), display formatting (`formatLoad`, `toTypedDisplay`, `formatAuthoredLoad`), correction rules (`isNoopCorrection`), round and rest maths (`sessionFocus`), RPE scale. Pure, no I/O. |
| `StrengthStore` | Local SQLite schema (GRDB), mutation log, overlay projection, local views, per-account database files, export and repair. |
| `StrengthSync` | Download engine adapter (PowerSync or our own) and the upload worker. Swappable. |
| `StrengthUI` | SwiftUI screens shared by iPhone and Mac. |
| Targets | iPhone app, Mac app, widgets, controls, Live Activity. |

### Two live implementations, one truth

From M2 to M8 the TypeScript and Swift implementations both run.
Every pure rule in `StrengthCore` is held to **shared test vectors**:
- the vectors are generated from the TypeScript implementation and committed as
  JSON;
- both implementations' suites run them;
- the load vectors are also checked against the real trigger in PGlite, as
  `scripts/load-integrity.test.mjs` does today.

That covers load maths, staging, display precision (including the decimals
sweeps), no-op correction detection, set-index allocation and round/rest maths.
A divergence fails CI on both sides.

## 4. Writes: the mutation log and overlay

### Local model

- **`mutation_log`** (local only, never synced) holds every write the device
  makes: `mutation_id`, `name`, `version`, `args`, `created_at`, `state`
  (`pending`, `sending`, `acked`, `held`, `dead`), `attempts`,
  `last_error {code, status, message}`, `depends_on [mutation_id]` and
  `owner_id`.
- **Overlay projection.**
  - Each unconfirmed mutation projects its effect into overlay tables: rows it
    creates (a set, a void, a note) and field values it changes (a session
    patch, a pref, a bodyweight edit or delete), keyed by the same client UUIDs.
  - Local views apply the overlay on top of the synced rows.
- **Watermark: the synced ledger.**
  - The `client_mutations` ledger rows for the last 30 days sync down in their
    own stream.
  - A mutation's overlay is dropped when **its ledger row arrives**.
  - The ledger row commits in the same transaction as the data, and sync
    checkpoints are transactionally consistent, so its arrival proves the data
    arrived.
  - This works for inserts, updates and deletes alike, needs no paid "custom
    write checkpoint" feature (Team/Enterprise only), and delivers a `rejected`
    result to a device that lost the HTTP response.
- **The engine's own upload queue stays permanently empty.**
  - Synced tables are read-only locally (raw tables with a refusing trigger),
    and the engine's upload hook asserts the queue is empty.
  - Pending engine writes would pause downloads, which is the freeze this design
    exists to avoid.
- **Separate files.**
  - The mutation log lives in its own GRDB database file (WAL,
    `synchronous=FULL`, set per connection).
  - The sync engine owns another file, and local views join the two with
    `ATTACH`.
  - Downloads never touch the log.
- **File protection.**
  - The log and the extension snapshot use
    `completeUntilFirstUserAuthentication`, so a Lock Screen "Log set" intent
    can write while the phone is locked.
  - The default `complete` protection would make that write fail or get the
    app killed.
- **Durability.** A set is safe the moment its `log_set` is committed to the
  log. The receipt shows "On this phone".

### Upload worker

- Uploads in order, one mutation per request. Results:
  - `accepted` or `duplicate` → `acked`. The receipt becomes **"Saved"**: the
    server acknowledged that exact UUID, which is the existing rule. A separate,
    quieter state covers "saved, not yet back through sync", so a sync-service
    outage never makes accepted sets look unsent.
  - `retry` (network, 5xx, auth refresh that threw, missing parent that is
    itself still pending) → backoff with a cap. It never becomes dead by
    itself.
  - `rejected(code)` → `dead`. **The entry stays in the log** with its payload,
    stays visible in the queue sheet, is included in export, and is never
    deleted by a checkpoint.
  - `unsupported(code)` (version too old or too new, unknown name, or a
    mutation switched off server-side) → `held`, never `dead`, and never a
    direct table write: the PWA's direct-write fallback is not ported. It is
    retried under the same id on app update, on foreground and on a capped
    backoff, and is shown with what will fix it. Reasoning:
    `docs/rules/offline.md`, "unsupported: the PWA falls back, native holds"
    (ST-184).
- **Dependencies.**
  - A mutation whose `depends_on` parent is dead becomes `dead`
    (`parent_dead`) instead of retrying forever.
  - Independent mutations behind a dead one keep flowing: the queue is ordered
    per dependency chain, not globally.
- **Downloads keep flowing** no matter what the upload queue holds. A dead or
  held head item never freezes plan updates. That is a spike exit criterion.
- **Identity.** Each account has its own database file, so a mutation can only
  be uploaded under the account that made it. An unknown or expired session
  holds the queue and does not sign out. "We could not reach the server" is
  never "no".
- **Repair.** The `repairDeadLoadSets` path (23514 load mismatch only, owner
  only, fresh export first, all-or-nothing, typed weight restored only when
  `solveTypedLoad` proves it) ports to Swift with
  `scripts/rehearse-queue-repair.mjs` as its proof. The classify-vs-deadKind
  split (what the worker does now vs what Retry may promise) is kept.

### The envelope and server side

```json
{ "mutation_id": "uuid", "name": "log_set", "version": 1,
  "client": { "platform": "ios", "build": "1.0 (42)" },
  "issued_at": "…", "args": { } }
```

- **Execution.** One function per mutation name, one mutation per request (no
  batching).
- **The grants problem and its fix.**
  - An invoker function cannot write once table write grants are revoked from
    `authenticated`, which section "Closing the old doors" requires.
  - A plain definer function in `public` would break the empty definer
    allowlist.
  - So mutation functions live in a **non-public `mutations` schema** and are
    owned by a dedicated `NOLOGIN` role (`app_mutator`). That role has table
    privileges, is **not** BYPASSRLS, and does **not** own the tables, so RLS
    still applies inside every mutation.
  - `auth.uid()` still resolves from the request's JWT setting.
  - Every existing trigger (authored load, plan locks, late-set restore,
    history guards) fires as before.
  - `validate-db` asserts the role's exact privileges and that the `public`
    definer allowlist stays empty.
  - This needs a `docs/decisions.md` entry. It amends the definer rule rather
    than weakening it.
- **`client_mutations` ledger.**
  - Primary key `(user_id, mutation_id)`, with an owner INSERT policy.
  - Stores **final** results only (`accepted`, `rejected`); `retry` is never
    cached.
  - A result holds ids and status, never a health value (ST-118): it outlives
    the row it describes.
  - A delete of a row that is gone is `accepted` with `deleted: false`, the
    same answer for an absent row and another account's (ST-152). The client
    orders a delete behind its own insert with `dependsOn`.
  - A rejection caused by a server bug that is later fixed can be cleared by an
    operator migration so a replay succeeds.
- **Versioning.**
  - The server publishes, per mutation name, the oldest version it accepts.
  - The server keeps an implementation, or a server-side upcaster, for **every**
    version from that minimum up, with a PGlite test per accepted version, so
    old builds keep working until the minimum moves.
  - A client holding older entries **upcasts** them in `StrengthCore`. Old
    entries are never dropped.
  - A client too old to upcast holds them and asks for an update.
  - The minimum version is raised only after the matching build is on
    TestFlight or the App Store.

### Closing the old doors

"An old app can never write into a newer schema" is only true once tables stop
accepting direct writes. M2 and M5 therefore end with:

1. **The PWA writes only through mutations.** That covers every path listed in
   section 5, including `sync.ts` and `push.ts`.
2. **A legacy drain.**
   - A statement trigger counts direct-table writes made outside `app_mutator`,
     by role and table.
   - The old paths close at a **dated cutoff**, announced in the app, once the
     count has stayed under a set threshold. A long-abandoned device can never
     hold the door open forever.
   - Before the cutoff, the PWA flushes its old-shape queue through an upcaster
     into mutations.
3. **Revoke** `INSERT`/`UPDATE`/`DELETE` on the training tables from
   `authenticated` in a migration, and assert the revocation in `validate-db`.
   PostgREST stops being a write path for any token holder.

### `correct_set`

The pair (replacement plus void) becomes one transaction, which removes the
"Correction waiting to send" window.

**Lineage.**
- Add a nullable `sets.replaces_set_id` (an additive migration).
- `correct_set` locks the target row and rejects if a void already exists from
  a different mutation.
- Today a second device's void is a silent no-op (`set_voids.set_id` is the
  key, `on conflict do nothing`) while its replacement still inserts, leaving
  two live replacements. Lineage is what makes "already corrected" detectable.

The edge cases:

- **The original has never been sent.** Correcting a set whose `log_set` entry
  has never left the device compacts that entry in place (same id, same
  `set_index`, `performed_at`, rest and prescription). No void is needed.
  - An entry that is `sending` is never compacted.
  - Instead a `correct_set` is appended that depends on it.
- **The original is dead.** A correction targets the dead entry's payload
  through the repair path, never by voiding a row that does not exist (the
  `set_voids.set_id` foreign key would refuse it).
- **The target is already voided** (corrected on another device). Rejected with
  `already_corrected`; the app shows both versions and lets the lifter choose.
  Never two live replacements at one `set_index`.
- **Kept unchanged:** same `set_index`, `performed_at`, rest and prescription;
  only load, reps, type and RPE change; `isNoopCorrection` normalises undefined
  to null. Witness rows and their tests get an explicit replacement in the
  receipt model.

This needs its own `docs/decisions.md` entry.

### Online-only in v1

Plan edits (create, edit, delete, reorder, templates, prescriptions) and goal
pins stay **online-only** RPCs, as goals are today.
- **Why:** plan locks refuse edits to any day a session references. An edit
  queued offline would be refused after the lifter left the screen, which is the
  failure the load rule exists to prevent.
- **Later:** offline plan editing waits for a designed conflict and rebase
  experience.

## 5. Mutation catalogue v1

The catalogue is **generated** from the code, not written from memory. Spike
task S0 greps every `.from(...).insert|upsert|update|delete`, every `.rpc(...)`
and every outbox `table:` in `pwa/src` and `supabase/functions/coach` into a
checked-in inventory, and CI fails if a write path appears that the catalogue
lacks. Known today:

| Group | Mutations | Mode |
| --- | --- | --- |
| Session | `start_session`, `patch_session` (bodyweight, notes, LWW), `finish_session`, `discard_session`, `skip_entries` | queued |
| Sets | `log_set`, `correct_set`, `void_set`, `set_set_note` | queued |
| Body | `log_bodyweight`, `edit_bodyweight`, `delete_bodyweight`, `check_in`, `record_session_rpe`, `record_pain_check`, `open_symptom_episode`, `update_symptom_episode`, `report_symptom`, `answer_prompt`, cycle context and events | queued |
| Training (adaptive spec §12) | `annotate_activity`, `upload_activity_file`, `record_disruption`, `set_constraints`, `set_event`, `override_guardrail`, `match_effort`, `confirm_delivery_on_watch` | queued |
| Training decisions | `confirm_season`, `confirm_phase_transition`, `confirm_zone_set` | online |
| Prefs | `set_exercise_pref` (client `updated_at`, LWW, tombstone clear), `set_exercise_note` | queued |
| Memory | `delete_coach_memory`, `delete_observation` | queued |
| Plan | `create_planned_workout`, `update_planned_workout` (incl. `plan_note`), `delete_planned_workout` (soft), `apply_plan_edit`, `delete_prescription`, `swap_day_order`, templates save/apply/delete, `confirm_program` (ST-65) | online |
| Goals and TMs | `pin_goal`, `remove_goal`, `set_training_max`, `clear_training_max` | online |
| Library | `add_custom_exercise` | online |
| Devices | `register_push_device` (APNs and Web Push), `revoke_push_device`, `schedule_alert` | online |
| Feedback | `submit_feedback` (client idempotency key, BE-043) | queued |

MCP and the coach keep their own server-side write paths. MCP still never
writes `sets`, `sessions`, `set_voids` or `set_notes`.

## 6. Reads

### Sync streams

| Stream | Tables | Filter |
| --- | --- | --- |
| `my_training` | `sessions`, `sets`, `set_voids`, `set_notes`, `session_skips` | `user_id = auth.user_id()`, full history |
| `my_plan` | `training_plans`, `plan_phases`, `programs`, `planned_workouts`, `prescriptions`, `training_maxes`, `goals` | owner, discarded rows included |
| `my_body` | `bodyweight_log`, `checkins`, symptom and pain tables, red flags, opt-in cycle tables (`daily_readiness` and `readiness_fields` were dropped in 20260916000000) | owner |
| `my_endurance` | `activities` (via `v_live_activities` rules), laps, `wellness_daily`, `benchmark_efforts`, `zone_sets`, `planned_efforts`, `workout_deliveries`, `events`, `athlete_constraints`, `disruptions`, `phase_transitions`; samples on demand, not synced | owner, filtered by `data_origin_policy` |
| `my_prefs` | `exercise_prefs`, `exercise_notes`, `coach_memory`, `coach_observations` (columns selected so `evidence` never ships) | owner |
| `my_config` | `user_config` (timezone and the rest), `app_config` | owner plus global |
| `my_mutations` | `client_mutations`, last 30 days (the overlay watermark) | owner |
| `library` | seeded `exercises` (`source <> 'custom'`), plus custom rows the caller owns via `exercise_owners` | global plus parameter query |

**Never synced:** `coach_usage` (holds prompt and response text),
`mcp_tokens`, `integration_credentials`, `push_config`, `rest_alerts`, and the
raw `activities` table (reads go through `v_live_activities`, if endurance ever
reaches the app).

**Hard deletes** (templates through `pw_delete_template`, prescriptions with no
sets, unreferenced custom exercises, bodyweight rows, memory rows):
- the replication engine carries them as deletes;
- the runner-up design needs tombstones.

Either way, the parity test covers a deleted row disappearing from the device.

**This is a second authorization boundary.** The replication role bypasses RLS,
so these filters are the only thing keeping one person's data off another's
phone, the same class of risk as the MCP service role. Required before any real
data syncs:

- **A CI parity test.** For two users plus a third user's custom exercise, the
  rows each stream delivers must equal what RLS lets that user `SELECT`,
  including discarded rows and the `exercises`/`exercise_owners` rule (another
  user's custom exercise is invisible, never "forbidden").
- **Stream definitions live in the repo,** reviewed like migrations, with a
  decisions entry.
- **Replication slot safety.** Set `max_slot_wal_keep_size` (or confirm the
  Supabase equivalent), alert on slot lag, and list the published tables
  explicitly. A stalled consumer must never fill the disk under the database
  the phones write to.

### Views: port, or RPC and cache

PowerSync replicates tables, not views. Every view the app reads is classified,
and each local port gets a CI parity test against PGlite fixtures:

| View | Treatment | Why |
| --- | --- | --- |
| `v_live_sets` | local port | Core of every screen; must work offline. |
| `v_plan_workouts` (DONE > SKIPPED > DRAFT > date checks, `exercise_count`) | local port | Today screen offline. |
| `v_resolved_prescriptions` (%TM resolution by `effective_date`, `app_tz`) | local port | Staging a %TM load offline. The timezone comes from the synced `user_config`/`app_config` row, computed with the same rules. |
| `v_session_set_counts` | local port | Session cards. |
| `v_bodyweight` (two homes, one read) | local port | Trend offline. |
| e1RM and PR detection for the set just logged | local, display-only port held to parity vectors | Table stakes: "new PR" must show mid-session offline. The rule forbids *storing* derived metrics, not computing them; SQL stays the authority and nothing local is written back. |
| `v_goal_progress`, `v_e1rm` history, `v_weekly_volume`, `v_weekly_summary`, `v_adherence`, `v_trend_digest`, `v_checkin_buckets`, `v_injury_state`, `v_symptom_episode_state`, `v_coach_spend_*` | RPC and cache with an "as of" time | Derived metrics stay in SQL. Shown offline with their timestamp. |

### "Empty" and "done" stay server-confirmed

- **A session is empty only if** the synced checkpoint is fresh (the engine
  reports it caught up within N minutes) **and** no pending or dead local
  mutation targets it. A synced zero alone is not proof.
- **A day is DONE only when** its session has `ended_at`; an open session never
  marks its day done.

## 7. Identity, time and settings

- **One database file per account,** named by user id. Account switching opens
  another file and never stamps one person's writes as another's. A live session
  stays bound to the first owner it knew.
- **Sign-out** never deletes a non-empty mutation log. The copy says exactly
  this:
  > "N changes have not reached the server yet. They stay on this device and
  > send when you sign back in as {name}. Export them first if you are handing
  > this device on."
- **Tokens live in the Keychain.** A 401 whose refresh threw is retryable; only
  a refresh that answered "no" is a sign-out.
- **Day boundaries:**
  - The device calendar is recomputed on scene activation, at midnight and on
    `significantTimeChangeNotification`.
  - Reconciliation stands down while a live session is open, so a 23:50 start
    is never auto-completed under someone still lifting.
- **Overnight sweep:**
  - may *complete* any open session;
  - may *discard* only the session this device holds the active pointer for,
    and only if empty by the rule above;
  - leaves a foreign session that looks empty open, for the orphan card.
- **Settings stay device-local** (no `user_settings` table), except
  `exercise_prefs`. The Mac and iPhone each keep their own device settings, as
  the PWA does today.
- **The coach.** The `coach_access` read treats an uncertain answer as ON, and a
  failed read is a 503, never a 403.

## 8. Native experience

| Area | Design |
| --- | --- |
| **Workout session** | `HKWorkoutSession` + `HKLiveWorkoutBuilder` on iPhone (since iOS 26) for strength sessions, type `.traditionalStrengthTraining`. Keeps the app alive between sets, collects heart rate and energy. Session RPE written as `workoutEffortScore`. HealthKit is an export: the local log is the record. Finish while unlocked or retry, because `finishWorkout()` can return nil when locked on 26.4+. |
| **Rest timer** | Live Activity using `Text(timerInterval:countsDown:)`, so it ticks without updates. `LiveActivityIntent` buttons ("Log set", "+30 s") work straight from the Lock Screen. Appears on the Dynamic Island (portrait and landscape in 27), the Watch Smart Stack (`.supplementalActivityFamilies([.small])`), CarPlay and the Mac menu bar. Local notification at the end; fires once per rest, never for "End rest now". |
| **Set ordering** | Decided by time, not index. `sets` has no unique constraint on `set_index` (`schema.sql:115`), so the server already accepts a second device's index. Display order is `performed_at`, then a new additive `received_at` (server time, the tie-break for clock skew between devices), then id. `set_index` stays as recorded. ST-25 (BE-112) remains for the correction-ordinal question it raises. |
| **Voice logging** | `SpeechAnalyzer`/`SpeechTranscriber` on iPhone and Mac (not watchOS) → Foundation Models guided generation into a `@Generable SetEntry` → validated by `isAcceptedAuthoredLoad` and the RPE bounds before it reaches the log. Fully offline; always handles "model unavailable". |
| **Intelligence tier** | One `LanguageModelSession` abstraction. The on-device model for parsing and instant summaries (read `contextSize` at runtime; the model changes with OS updates, so keep an evaluation suite). Claude for coaching through the existing coach function and server-minted tokens, never an API key in the app. A first-use consent screen for sending data to a third-party AI (App Review 5.1.2(i)). |
| **App Intents** | Log a set, start rest, start today's workout. Siri intent schemas, the Action button, Control Center controls, interactive widgets, covered by `AppIntentsTesting`. |
| **Push** | APNs for prompts and coach replies: a device token table, per-kind collapse ids (replacing today's notification `tag`), keys in Vault. Web Push stays for whatever web surface remains. |
| **Extensions** | Widgets, controls and the Live Activity read a **read-only snapshot** written by the app to the App Group, never the live database. That avoids cross-process WAL contention and the 0xdead10cc kill for holding a file lock while suspended. Only the app process runs sync. |
| **Mac** | Same screens, with planning and history first-class: a big-screen plan editor, Swift Charts, the coach thread. |
| **Coach output** | Rendered with an explicit link policy (no automatic links from model output, or links only to an allowlist), the native equivalent of "never `dangerouslySetInnerHTML`". |
| **Import and export** | Import from Strong and Hevy CSV, mapped through `resolve_exercises`. Export everything (server record plus the local mutation log) in an open format we can re-import. |
| **Design** | System bars, tab bars and sheets carry Liquid Glass; dense set tables stay solid. Role tokens move to an asset catalogue plus a `Theme` type: AA contrast in both themes, Dynamic Type, VoiceOver, Reduce Transparency, targets at least 44 pt. |

### Bodyweight from HealthKit

HealthKit weight is **imported through `log_bodyweight`** with provenance
(`source: 'healthkit'`, sample UUID as the idempotency key), after consent.
`v_bodyweight` remains the one read, and there is never a third home.

## 9. Testing and gates

- **`StrengthCore`:** Swift Testing, plus the shared vectors (section 3).
- **Mutations:** PGlite replay of the full migration chain plus every mutation
  function. Covers replay, out-of-order, wrong owner, parent dead, already
  corrected and old-version upcasting. `validate-db` asserts revoked table
  grants and an empty SECURITY DEFINER allowlist.
- **Streams:** the CI parity test against RLS (section 6).
- **Fault-injection suite,** run against a local `supabase start` plus the sync
  service. Covers:
  - offline for a day;
  - app killed mid-upload;
  - account switch with a pending log;
  - a dead head item while the coach edits the plan;
  - the replication slot stopped for an hour;
  - token expiry offline;
  - two devices correcting one set;
  - a Lock Screen "Log set" intent on a locked phone (file protection);
  - phone and Mac sessions rotating refresh tokens without signing each other
    out;
  - the sync service down while uploads are accepted ("Saved" still shows).

  Exit: zero lost sets, zero cross-user rows, downloads never frozen.
- **The live load-sync harness** (`pwa/e2e/live-load-sync.mjs`) is ported to
  drive the native client (XCUITest) in lb and kg and replay the captured
  mutations into PGlite.
- **UI:** XCUITest for the session flow; snapshot tests for both themes and
  Dynamic Type sizes.
- **Lessons from real use (feedback audit, 2026-12-06):**
  - **Performance budget.** Every SQL view and RPC the app reads has a budget,
    asserted on a production-shaped dataset. A "validation" migration made 11
    views time out in production (ST-107), and PGlite on tiny data could not
    see it.
  - **Session state as vectors.** Which superset member is active, whether rest
    is real, whether a skipped warm-up stays skipped, and the LAST SET receipt
    are specified as shared vectors, not left to UI judgement. They were 15 of
    43 app reports.
  - **Size-class acceptance.** The session screen and dock are accepted at
    compact height, in landscape, and with a Live Activity showing. Layout under
    rest, scroll and landscape produced 9 reports.
  - **Load display.** The decimals and plate sweeps run as vectors from day one
    (5 reports across three builds).

## 10. Delivery

- **Apple setup:** an Apple Developer Program team, bundle ids, an App Group,
  and HealthKit, push and Live Activity entitlements.
- **Builds:** on the Mac mini or Xcode Cloud, shipped to the lifters through
  TestFlight.
- **Deploys:** pushing `main` still deploys the server, and deploy must run the
  backend checks itself (ST-66). Mutation minimum versions rise only after the
  matching build ships.
- **App Review:**
  - HealthKit used for fitness and integrated with Health;
  - no health data in iCloud;
  - no HealthKit data for ads;
  - third-party AI disclosure and consent (5.1.2(i));
  - **in-app account deletion (5.1.1(v)).** None exists today. It collides with
    "append-only, never hard-deleted", so it needs a decision: delete through
    the `auth.users` cascade (or a defined anonymisation), with copy that says
    exactly what is removed;
  - the privacy label discloses that the operator can read coach conversation
    text unless `COACH_LOG_CONTENT=off`;
  - sign-in stays email OTP. Adding any third-party login brings Sign in with
    Apple (4.8).

## 11. Build order

### What already exists and carries over

Most of the system is reused; only the PWA client is rebuilt.

| Built today | Its role in the new design |
| --- | --- |
| 82 migrations: schema, RLS, triggers (authored load, plan locks, late-set restore, history guards), SQL views | The server, unchanged. Mutations are thin functions over it. |
| MCP server, in-app coach, memory extraction, push-alerts | Unchanged, except push gains APNs and the server rest timer retires. |
| `validate-db` and `check-selects` (PGlite) | Extended with the mutation functions, the revoked grants and the stream parity test. |
| `load-integrity.test.mjs`, `rehearse-queue-repair.mjs` | The proof for the Swift load port and the repair path. |
| `pwa/e2e/live-load-sync.mjs` | The release gate, re-pointed at the native client. |
| PWA pure libs (`setLoad`, `displayLoad`, `corrections`, `sessionFocus`, `loadEntry`, `plates`, `rpe`) | The source of the shared test vectors; specification by example for `StrengthCore`. |
| PWA outbox semantics (`classify`/`deadKind`, held vs dead, receipts) | The design of the native mutation log. |
| The issue register and 212 fixes (PR #16) | Behaviour both clients must preserve; the acceptance kit becomes the native acceptance kit. |
| The PWA itself | Stays the production client until native reaches parity, so it keeps getting correctness fixes. |

### Rules for the transition

- **The PWA is frozen for new UI.** It gets:
  - correctness and data-integrity fixes;
  - its move onto mutations;
  - ST-65 (confirm a coach draft), because users need it now and the server
    half is reused.

  Refactors of screens that native replaces (ST-70 splitting `Session.tsx`, the
  bundle budget ST-33/ST-81, the icon polish ST-7) are deferred, not done twice.
- **Product decisions are made once for both clients.** The pending
  `needs-colt` decisions (substitution credit, future start, template warm-ups,
  bodyweight and energy, actuals counting) are implemented server-side or in
  `StrengthCore` vectors, not as PWA-only behaviour.
- **Engine-agnostic work starts before the spike ends.** The mutation contract,
  shared vectors and write inventory are needed whichever engine wins, and they
  fix today's version-skew risk on their own.

### Milestones in order

Tracks marked ∥ run in parallel.

| # | Milestone | Work | Depends on | Exit gate |
| --- | --- | --- | --- | --- |
| M0 | **Production is safe** | Rotate the token and deploy PR #16 (ST-2). Deploy runs backend CI (ST-66, ST-23). Acceptance kit (ST-76), then acceptance ST-3–6, data-integrity items first. | Colt rotates the token | `build.json` names `main`; Edge Functions current; integrity acceptance recorded. |
| M1 ∥ | **Decided** | Approve this spec (ST-83); platforms (ST-84); sync hosting (ST-85); set ordering (ST-25). Also the decisions this design depends on: lockscreen privacy (ST-22, governs Live Activity content), retention (ST-24, ST-21, govern APNs and the coach), archive contract (ST-11, governs export), session lifecycle writes (ST-26, resolved by mutations). | — | Each recorded in `docs/decisions.md`. |
| M2 ∥ | **Contract foundation** (engine-agnostic) | The steps below run in order. | M1 approval; M0 for anything deployed | See the list below. |
| M3 ∥ | **Spike** | S1–S10, S12 (sync plan). Local only. | ST-83, ST-85 | Go/no-go decision entry. |
| M4 | **iPhone session on TestFlight** | `StrengthCore`, `StrengthStore` (mutation log, overlay, receipts), `StrengthSync`, session screen, Live Activity, local notifications, HealthKit, APNs (ST-89). | M2 session mutations, M3 go, Apple team (ST-86) | Fault suite and load-sync harness on native; two lifters train four weeks with zero lost or rejected sets; PWA and native side by side. |
| M5 | **Old doors closed** | After the PWA has shipped mutations for four weeks with zero direct writes: revoke table write grants, asserted in `validate-db` (ST-88 exit). | M2 shipped plus four weeks | Grants revoked; legacy telemetry zero. |
| M6 | **Endurance in the app** | The native endurance surfaces: Today with runs, run detail, phase timeline, zones, delivery receipts (adaptive training spec E-G). Server-side endurance work (E-A to E-F) runs in parallel from M2 on. The Watch app was dropped by owner decision on 2026-12-06. | M4, endurance E-E | Every endurance screen has its native form. |
| M7 | **Native parity** | Planning, history, coach, import and export (ST-78), voice logging, App Intents, widgets, Mac (ST-91). Product features waiting on a client land here natively: planned-not-done (ST-80), connect-an-assistant (ST-79, also on the web account page). | M4 | Every PWA training screen has a native equal. |
| M8 | **Web shrinks** | Keep sign-in, OAuth consent, account and export (ST-92, if ST-84 allows). Rewrite AGENTS.md around the surviving invariants. | M7, ST-84 | Web reduced; old paths removed. |

**M2, the contract foundation, in order:**

1. Shared test vectors generated from the PWA pure libs (spike S11); CI runs
   them on the TypeScript side immediately.
2. Write inventory plus a CI check for new direct writes (spike S0).
3. Make AGENTS.md small enough to steer agents building this (ST-73, ST-74), and
   turn the highest-risk prose rules into checks that will also guard Swift
   (ST-77).
4. The `client_mutations` ledger and the first mutations: the session
   lifecycle, which also closes ST-26, BE-121/ST-61 and BE-099/ST-54; then
   `log_set`, `correct_set`, `void_set`, `set_set_note`; then the rest of the
   catalogue.
5. The PWA outbox calls mutations; direct-write telemetry starts.
6. `confirm_program` as a mutation plus the minimal PWA button (ST-65).
7. The live load-sync harness on a schedule (ST-72).
8. The coach context block built server-side from a small live-state payload
   (section 12), shipped to the PWA first.
9. The port starts:
   - `StrengthCore` modules behind the vectors;
   - the copy extracted into a String Catalog;
   - tokens generated into an asset catalogue;
   - the test parity ledger.

   None of this needs the app UI or the engine choice.

**M2 exit:** every PWA write is a mutation, deployed, and the old-client skew
risk is closed by mutation versions.

**Adaptive training** (`2026-12-06-adaptive-training-design.md`, P-ST-66) runs
its server-side steps from M2 onward, and its app surfaces land in M6. This
amends the earlier "deferred until after M4". The remaining deferred gates
(P-ST-63) stay deferred. The rule that endurance may never become a
dependency of strength applies to the native app too: M4 never waits on any
training-engine milestone.

## 12. Moving what exists to Swift

There are about 19,000 lines of PWA logic, 24,000 lines of screens and
components, 8,900 lines of CSS, and 1,986 test cases in 159 files. The approach
is to **move the knowledge, not translate the code**: each kind of asset gets
the method that preserves what it learned.

### One implementation or two

The pure rules (load maths and the rest) will exist in TypeScript and Swift
until M8. The alternatives were weighed:

| Option | Verdict |
| --- | --- |
| **Swift port held to shared vectors** | **Chosen.** The TypeScript copies retire with the PWA training client, so two implementations is a bounded transition, not a permanent state. Each language gets its idiomatic code, and the vectors make divergence fail CI. |
| Rust core with Swift and WASM bindings | One implementation forever, but a third toolchain for a few thousand lines of arithmetic. Reconsider only if ST-84 adds Android, where a shared core (Rust or Kotlin Multiplatform) starts paying for itself. |
| Run the TypeScript in JavaScriptCore | Avoids the port, but puts a JS runtime in every target including the extensions, and makes the hottest path hard to debug. Rejected. |
| Move the rules server-side | Breaks offline logging, which is the point. Rejected for the logging path. Right for the coach context block (below). |

### Each asset, and how it moves

| Asset | Lines | Method |
| --- | --- | --- |
| **Pure domain rules:** `setLoad`, `displayLoad`, `units`, `loadEntry`, `loadStyle`, `plates`, `loadPicture`, `corrections`, `sessionFocus`, `sessionOrder`, `sections`, `entries`, `rpe`, `e1rm`, `prefill`, `templateLoads`, `setLine`, `prescriptionCopy`, `restCue`, `record`, `calendar`, `format`, `fuzzy`, `setReceipt`, `finishedProof`, `discardOutcome`, `skips`, `trainingScene`, `checkinWeek`, `review`, `planChanges`, `coachChanges` | ~4,500 | **Port to `StrengthCore`**, test-first: (1) a recorder captures every input and output the module's existing tests exercise, plus property-generated cases, as JSON vectors; (2) the Swift module is written until every vector passes; (3) a fresh reviewer reads the TypeScript and Swift side by side. Ported in dependency order: units → setLoad → displayLoad → loadEntry/loadStyle/plates/loadPicture → entries/sections/sessionOrder → sessionFocus/restCue → corrections/setReceipt/finishedProof → prefill/templateLoads → calendar/format/record/e1rm → the rest. |
| **Sync, storage and identity:** `outbox`, `db`, `data`, `sync`, `exercisePrefsSync`, `persistedSession`, `currentUser`, `sessionPrefs`, `export`, `errors` | ~8,000 | **Redesign** to sections 4–7, never translate. The value moves as behaviour: each existing test (notably `outbox.test.ts`'s 90 cases, `data.test.ts`, `exercisePrefsSync.test.ts`) becomes a named scenario in the native suite or is marked obsolete with the reason. |
| **Settings registry** (`settings.ts`) | 1,766 | Port the schema (keys, defaults, bounds, migrations) to a Swift `Settings` type. Device values move with the lifter (below). |
| **Coach context block** (`coachContext.ts`) | 784 | **Move server-side** in M2. The coach function builds the block from the database, so the escaping and separator rules live once. The client sends only a small live-state payload (the current session, entry and the sets not yet uploaded). Both clients get it for free, and the injection-safety rules have one home. |
| **Platform workarounds:** `sw.ts`, `swUpdate`, `push` (Web Push), `theme` pre-paint, `persist()`, the midnight-clock hooks | ~1,000 | **Dropped.** Each one's invariant is re-homed in section 13 (for example "never reload mid-set" becomes the App Store update model plus mutation versions). |
| **Screens and components** | ~24,000 | **Redesigned in SwiftUI**, not transliterated. The inputs are: the screen's behaviour (its component tests as scenarios), the Version D and training-scene specs in `docs/superpowers/specs/`, the accessibility floors, and screenshots of the current PWA as the starting reference. Native idioms (sheets, Liquid Glass bars, the Digital Crown) replace web ones where they are better. |
| **Copy** (every sentence a lifter reads) | — | **Extracted** by script from the TSX into a String Catalog (`Localizable.xcstrings`) with keys and source locations, so wording that was argued over (receipts, sign-out, held writes, "Correction waiting to send") is reused exactly, and changed only on purpose. |
| **Design tokens** (`styles.css` `:root` and the dark block) | ~300 | **Generated** by script into an asset catalogue and a `Theme` type. `styles.contrast.test.ts` and `styles.palette.test.ts` become Swift tests over the same pairs and thresholds. |
| **Tests** (1,986 cases) | — | A **test parity ledger**, generated from the TypeScript test names, the way the issue register tracks fixes. Each row is `ported → Swift test name`, `vectorised`, `scenario`, or `obsolete (reason)`. A module is done only when its rows are closed. |
| **Hard rules, decisions, issue register** | — | Carried as is. Each AGENTS.md rule gets a native test named for it (the "each invariant has a test named for it" convention continues), and section 13 maps old homes to new ones. |

### Moving the lifters' devices

The server record is already shared, and `exercise_prefs` syncs. What lives
only on the PWA device:

- **Unsent writes.** The PWA's "Move to the iPhone app" flow flushes the queue
  first and refuses to finish while anything is held or dead. Dead items go
  through the existing export, and the native app can import that file through
  upcasters into its mutation log, so nothing is stranded.
- **Device settings** (plates, bars, units, load steps, rest defaults). The same
  flow hands them over as a small payload on a universal link (or a file), and
  the native app imports them. They stay device-local, as the rule requires.
- **Session-local choices** (`sessionPrefs`) are not moved. An open session is
  finished or continued in the PWA.

### Who does the porting

Agents do the porting, under the same discipline that made the PWA trustworthy:
- one module per change;
- vectors or scenarios first;
- a fresh reviewer per module;
- no module merges with open parity-ledger rows.

S11 in the spike produces the vector recorder, so the port can start inside M2,
before any app UI exists.

## 13. What the hard rules become

| Rule today | New home |
| --- | --- |
| Sets append-only; corrections are voids | Unchanged on the server. `correct_set` is atomic (section 4). |
| One `buildSetLoad`, mirror of the trigger | Swift port plus shared vectors plus the PGlite trigger check. |
| Outbox is the only copy; dead items visible and exportable; repair path | Mutation log: dead entries kept, exported, repairable. |
| Classify vs deadKind | Kept: what the worker does vs what Retry may promise. |
| Held, never dropped; unknown identity holds | Per-account files; the queue holds on unknown identity. |
| A 401 whose refresh threw is retryable | Kept in the upload worker. |
| Empty session is server-confirmed; sweep rules | Section 6 and section 7. |
| `useLocalToday`; stand down during a live session | Section 7. |
| Display precision, typed loads shown as typed | `StrengthCore` formatting plus the decimals sweeps as shared vectors. |
| Session-local choices are not account prefs | `sessionPrefs` stays local per owner and session; never synced. |
| Settings device-local except `exercise_prefs` | Kept. |
| Rest tone and notification fire once per rest | Live Activity plus a local notification, keyed by rest start. |
| Superset rules (in-round gap not a rest, rest after the last member) | `StrengthCore` round maths plus shared vectors. |
| IndexedDB additive, `persist()`, SW `prompt` | Retired with the PWA training client; SQLite migrations additive. |
| `push-alerts /schedule` server rest timer | Retired; prompts move to APNs. |
| Derived metrics only in SQL views | Kept as "never stored". Filtering views are ported with parity tests. Live e1RM/PR is a display-only local port held to vectors. Everything else is RPC and cache. |
| No SECURITY DEFINER callable in `public` | Kept. Mutations are definer functions in a non-public schema owned by a non-owner, non-BYPASSRLS role, asserted in `validate-db` (decision entry). |
| MCP never writes `sets`/`sessions`/`set_voids`/`set_notes` | Unchanged. |
| Coach output rendered to elements | Native link policy. |
| `coach_access` uncertain is ON | Kept. |

## 14. Open questions (decide in M1)

**Decided 2026-12-06:** Q1 (iPhone and Mac only) and Q3 (account deletion
deletes everything after offering an export).


1. **Platforms.** Do both lifters use iPhone, and does anyone (now, or through
   open sign-up) need Android or a non-Apple desktop? This decides whether the
   web stays a full client or shrinks.
2. **Sync hosting.**
   - The options, if PowerSync wins the spike: PowerSync Cloud (Pro from
     $49/month) or self-hosted Open Edition.
   - The Open Edition needs MongoDB or Postgres for bucket storage.
   - **Licence (confirmed):** the server is FSL, converting to Apache 2.0 after
     two years; the client SDKs are Apache/MIT.
   - Health data, a public repo and multi-user accounts weigh toward
     self-hosting.
   - The runner-up needs no hosting at all.
3. **Account deletion** (App Review 5.1.1(v)) against the append-only record.
4. **Pricing and access.** The coach's Anthropic spend and the sync service's
   cost per user, if sign-up opens.

## 15. Risks

- **The PowerSync Swift SDK is young:**
  - rewritten in May 2026;
  - a regression shipped (fixed in 1.16.4);
  - the GRDB integration is alpha;
  - App Group support is experimental.

  Mitigation: we use it only for downloads, behind `StrengthSync`, and keep the
  runner-up path costed.
- **The sync filters are a second authorization boundary.** Mitigation: the
  parity test, repo-reviewed streams, and self-hosting.
- **Two implementations of the pure rules for months.** Mitigation: shared
  vectors in CI on both sides.
- **Apple platform bugs:**
  - iPhone workout sessions when locked;
  - the on-device model's context is 4K or 8K depending on source;
  - the on-device model changes with each OS.

  Mitigation: HealthKit is an export, read `contextSize` at runtime, keep an
  evaluation suite.
- **Scope.** This is a multi-quarter build. The phases are ordered so that each
  one leaves production better and the PWA keeps working until native reaches
  parity.

## Sources

Sync engines:
- [PowerSync feature status](https://docs.powersync.com/resources/feature-status.md)
- [PowerSync Swift SDK](https://docs.powersync.com/client-sdks/reference/swift.md)
- [Sync Streams GA](https://releases.powersync.com/announcements/ann_7UgfQuNwRmpQk)
- [Handling write validation errors](https://docs.powersync.com/handling-writes/handling-write-validation-errors)
- [Raw tables](https://docs.powersync.com/client-sdks/advanced/raw-tables.md)
- [Supported SQL](https://docs.powersync.com/sync/supported-sql)
- [Supabase guide](https://docs.powersync.com/integrations/supabase/guide.md)
- [Pricing](https://powersync.com/pricing.md)
- [Changelog, May 2026](https://powersync.com/blog/powersync-changelog-may-2026)
- [Changelog, June–July 2026](https://powersync.com/blog/powersync-changelog-june-july-2026)
- [powersync-swift](https://github.com/powersync-ja/powersync-swift)
- [Zero status](https://zero.rocicorp.dev/docs/status)
- [Electric client development](https://electric.ax/docs/guides/client-development)
- [Atlas Device Sync deprecation](https://www.mongodb.com/docs/atlas/device-sdks/deprecation.md)
- [SQLiteData 1.0](https://forums.swift.org/t/sqlitedata-1-0-an-alternative-to-swiftdata-with-cloudkit-sync-and-sharing/82211)
- [Convex Swift](https://docs.convex.dev/client/swift/overview)
- [Supabase Realtime benchmarks](https://supabase.com/docs/guides/realtime/benchmarks)
- [Supabase is acquiring Turso](https://supabase.com/blog/supabase-is-acquiring-turso.md)

Apple platform:
- [WWDC25: workouts on iPhone](https://developer.apple.com/videos/play/wwdc2025/322/)
- [Running workout sessions](https://developer.apple.com/documentation/healthkit/running-workout-sessions)
- [`finishWorkout()` locked bug](https://developer.apple.com/forums/thread/825838)
- [Workout effort score](https://developer.apple.com/forums/thread/764884)
- [WWDC26: workout zones](https://developer.apple.com/videos/play/wwdc2026/207/)
- [WWDC26: Live Activities](https://developer.apple.com/videos/play/wwdc2026/223/)
- [WWDC26: Foundation Models](https://developer.apple.com/videos/play/wwdc2026/241/)
- [Foundation Models context size](https://developer.apple.com/forums/thread/833642)
- [WWDC26: SwiftData](https://developer.apple.com/videos/play/wwdc2026/274/)
- [WWDC25: SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/)
- [Enabling double tap](https://developer.apple.com/documentation/watchos-apps/enabling-double-tap)
- [What's new in watchOS](https://developer.apple.com/watchos/whats-new)
- [WWDC26 iOS guide](https://developer.apple.com/wwdc26/guides/ios/)
- [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
- [Fitness+ Gym Strength](https://9to5mac.com/2026/11/03/apple-announces-fitness-gym-strength-program-with-personalized-workout-plans/)

Competitors:
- [Hevy (App Store)](https://apps.apple.com/app/id1458862350)
- [How we built Hevy](https://www.hevyapp.com/how-we-built-hevy/)
- [Strong (App Store)](https://apps.apple.com/app/strong/id464254577)
- [Fitbod reviews (Trustpilot)](https://www.trustpilot.com/review/fitbod.me)
- [Liftin' (App Store)](https://apps.apple.com/app/id1445041669)
- [Massiv: logging with the phone out of range](https://the5krunner.com/2026/10/16/massiv-keeps-logging-gym-sets-when-the-phone-is-out-of-range/)
- [SmartGym and Apple Intelligence](https://9to5mac.com/2025/09/15/smart-gym-apple-intelligence-ios-26/)
- [Reps & Sets new features](https://www.cultofmac.com/news/strength-training-app-reps-and-sets-new-features)
- [JuggernautAI review](https://garagegymreviews.com/juggernautai-review)
- [Strong scorecard](https://unitq.com/unitq-scorecards/strongworkouttracker)
