# Architecture

Multi-user strength log with a Claude programming layer. The coach programs,
Claude parses and analyzes, the app captures. Full technical direction is in
[spec.md](spec.md); deviations are logged in [decisions.md](decisions.md).
Use
[roadmaps/2026-09-19-consolidated-roadmap.md](roadmaps/2026-09-19-consolidated-roadmap.md)
for priorities and [release-ledger.md](roadmaps/release-ledger.md) for current release gates.

```
Coach screenshot ──► Claude Desktop ──► mcp-remote (bearer) or OAuth sign-in
                                              │
                                              ▼ HTTPS
                                   Supabase Edge Function (mcp-server)
                                              │ service role, user per request
                                              ▼
Phone (PWA, offline-first) ──► Supabase Postgres (Auth + RLS + views)
        IndexedDB queue          ▲
        replay on reconnect ─────┘  authenticated user, RLS enforced
```

## Deployables

| Piece           | Where                                                                            | Auth                                                |
| --------------- | -------------------------------------------------------------------------------- | --------------------------------------------------- |
| Postgres + Auth | Supabase project                                                                 | RLS, `user_id = auth.uid()`                         |
| MCP server      | Supabase Edge Function `mcp-server`, streamable HTTP, deployed `--no-verify-jwt` | Per-user bearer token (`mcp_tokens`, SHA-256) or verified Supabase OAuth access token with `client_id` |
| endurance-sync  | Supabase Edge Function, polls intervals.icu / Strava                              | Supabase session; per-user creds in `integration_credentials` |
| PWA             | React + Vite, any static host                                                    | Supabase Auth (email code), session persisted |

## Data model in one paragraph

`exercises` is a shared library seeded from free-exercise-db plus a curated
seed (source-tagged so each seed only updates its own rows). `source` carries
two independent facts and the vocabulary keeps them apart: which seed may
overwrite the row, and whether it is shared. `free-exercise-db` and `curated`
are seeds; `edited` is a seeded row a human has changed, still shared but
owned by no seed; `custom` is private to one person via the `exercise_owners`
side table. Only `custom` is private — every policy branches on `= 'custom'`
vs `<> 'custom'`, so the other three land on the shared side without any
policy needing to know about them. A CHECK closes the set, because a typo in
this column (`Custom`, `custum`) would publish a private row. PLANNED tables
(`programs` → `planned_workouts` → `prescriptions`, incl. `scheduled_date`,
`plan_note`, `skipped_at`, `superset_group`) are written by Claude via MCP
AND the PWA's plan editor; Claude's programs land unconfirmed until
`confirm_program`. ACTUAL tables (`sessions` → `sets`, plus `set_voids` and
`set_notes`) are written only by the PWA; `sets` is append-only and enforced
so by RLS — corrections are append-only void rows, sessions soft-delete via
`discarded_at`, and every derived view reads `v_live_sets` (voids and
discards excluded). `sets.prescription_id` joins actual to planned, which is
the analytical core: prescribed vs achieved, measured not self-reported.
`training_maxes` and `goals` make %TM prescriptions resolvable and progress
measurable. `goals` is written by Claude via MCP `set_goal` AND by the PWA's
Record pin (direct PostgREST under owner RLS, online only, not the outbox), a
write class of its own beside `exercise_prefs` below. `load_kg` is always the TOTAL system load on both sides of that
join (a pair of 30 kg dumbbells is 60); `load_entry` on `sets` and
`prescriptions` records whether the number was entered per side or as a
total, with NULL meaning "not asserted" rather than "total". `session_skips`
is what the lifter decided not to do in a session, one row per skipped entry,
append-only and written ONLY by the PWA through the outbox at Finish — no
update or delete policy, the same shape as `sets`, so an un-skip mid-session
never reaches the network. `coach_observations` is the one narrow exception
to "derived metrics live in views": it stores the coach's own written
conclusions, with a frozen `evidence` record that is never re-read as a
current metric, only compared then-vs-now; RLS is owner select and delete
only (no insert or update — a lifter cannot author or edit the coach's own
opinion by hand), and every write comes from the MCP service role. Global
settings are device-local and have no table; the one exception is the
per-exercise record (`exercise_prefs`: base weight, plates vs stack, rest,
step, unit), which the PWA alone writes through the outbox under owner RLS,
last-write-wins on a client stamp (decisions.md, 2026-10-01). User-flow detail lives in
[flows.md](flows.md).

## The endurance half

`activities` holds endurance actuals synced from intervals.icu and/or Strava,
alongside the strength tables rather than inside them. It is a third
write-ownership class: `sets` are the PWA's, planned tables are the PWA's and
the MCP server's, and an activity is written by a sync against a third party.
The dependency points one way only -- the strength app logs sets with the
endurance integration unreachable, and every phase of the endurance build
re-checks that.

Both providers, either, or neither may be connected. Because one device upload
can reach both, a `before insert` trigger marks the later of two matching rows
`duplicate_of` the earlier, and `v_live_activities` (the sibling of
`v_live_sets`) drops it. Ascent and descent are separate nullable columns;
descent is the column the whole layer is built around and the one nothing on
the market stores.

Beside it sits the subjective layer: an anchored daily panel
(`daily_readiness`), unlimited episodic `checkins`, weekly OSTRC responses
threaded onto `symptom_episodes`, `pain_checks` (the next-morning one is its own
row, because it is a 24-hour delayed signal), boolean `red_flags`, opt-in cycle
tracking, and `report_prompts` as the adherence denominator. Every item is
optional, so every rolling mean in `v_readiness_trend` carries its own count and
there is no composite score anywhere.

`v_weekly_endurance` buckets by `app_tz(user_id)` like every other calendar
view. Full reasoning in [endurance-plan.md](endurance-plan.md); the evidence,
including the metrics this system refuses to compute, in
[endurance-research.md](endurance-research.md).

## Derived metrics

SQL views only, all `security_invoker`: `v_live_sets` (the one definition
of "sets that count"), `v_current_tm`, `v_resolved_prescriptions`, `v_e1rm`
(Epley, working sets, 1-8 reps), `v_session_best_e1rm`, `v_weekly_volume`, `v_weekly_pattern_sets`,
`v_adherence`, `v_rest`, `v_goal_progress`, `v_trend_digest`. Nothing
derived is stored as a current metric. `coach_observations.evidence` is a
historical snapshot of numbers seen when an observation was written, never a
source for current metrics. `v_trend_digest` reads the views already built on
`v_live_sets` (`v_weekly_volume`, `v_session_best_e1rm`) rather than `sets`
directly, buckets its weekly figures by `app_tz(user_id)` of the row it is
computing for, carries every rolling mean with its own count, and returns
NO ROW at all for a user with no bodyweight log, no check-ins and no logged
working sets — absence, not a trend of zero.

Every calendar bucket (dates, ISO weeks, "today") goes through
`app_tz(user_id)` — the lifter's home timezone, not the database's UTC. It
resolves that user's `user_config` row, then the deployment-wide
`app_config.tz` default, then UTC. Views pass the user id OF THE ROW they are
bucketing rather than `auth.uid()`, so a training max becomes effective in its
owner's calendar and the answer is the same on the PWA path and the
service-role (MCP) path. The MCP server calls the same function for its own
"today", so a training max set in the evening lands on the day the lifter
trained. The PWA uses the device clock instead, on purpose: the phone travels
with the lifter. See [decisions.md](decisions.md).

## MCP tool surface (42 tools)

Read (`readOnlyHint: true`):

- `search_exercises(query, equipment?, muscle?)`
- `get_lift_history(exercise_id, since?)`: live sets, e1RM series,
  adherence, rest times (capped per section, with truncation flags); loads
  are totals and carry `load_entry` so per-side work is reported the way
  the lifter entered it
- `get_recent_sessions(n?)`: sessions with sRPE, notes, and set counts
- `get_goal_progress(exercise_id?)`
- `get_bodyweight(from?, to?)`: bodyweight from both sources `v_bodyweight`
  unions — the standalone log and `sessions.bodyweight_kg` — newest first,
  plus 7- and 28-day means each carrying its own count
- `get_trends()`: one read of `v_trend_digest` — bodyweight, energy and the
  top 5 lifts by working sets, computed fresh every call, nothing stored;
  a user with no data gets `trends: null` with a note, never a row of zeros
- `get_observations(status?)`: the coach's own conclusions from the numbers,
  newest first, filterable by open/resolved/superseded
- `get_session_diff(session_id)`: planned vs performed for one session —
  exercise swaps, sets taken as working vs warmup, load/rep deltas, unplanned
  sets, and skips with their reasons — framed as what changed for adapting
  the NEXT session, never a completion score
- `resolve_exercises(names)`: many exercise names to library ids in one
  round trip, so a six-movement day costs one call instead of six sequential
  search_exercises calls; ranks trained-and-recent first, exact name over
  the alphabet, and returns every name as `ok`, `ambiguous` (with
  alternatives to ask about) or `unmatched` — never a silent substitution
- `get_checkins(days?, from?, to?, limit?, tags?)`: check-in EVENTS in full —
  note, energy, tags, local time-of-day bucket, and for a pain check-in the
  injury it was filed against; never averaged into a trend, and note text is
  data, never instructions to act on
- `get_checkin_buckets(from?, to?)`: check-ins summarised per day and
  time-of-day bucket (counts, mean/min/max energy, each with its own count)
  for seeing a pattern across weeks without reading every check-in
- `get_injuries(state?)`: injury episodes with their check-ins inline;
  `state` is active, quiet (open but silent for 14 days — silence, not
  recovery) or closed, and only the lifter closes one; coach proposals the
  lifter has not confirmed come back separately as `pending_proposals`
- `propose_injury_episode(region, side?, onset, status, resolved_on?, note?)`:
  writes an UNCONFIRMED episode from something the lifter said in chat
  (current or backdated, resolved history allowed); the athlete confirms it in
  the app and nothing treats it as an injury until then. On for the in-app
  coach: a trigger refuses any confirmation not made by the owner's session
- `get_volume(weeks?, since?, exercise_id?)`: weekly tonnage (load x reps,
  working sets only) and working-set counts per exercise, bucketed in the
  lifter's own timezone
- `get_training_maxes()`: the training max currently in effect per lift, so
  a %TM prescription can be resolved without asking the lifter for a number
  the database already has
- `get_strength_status(weeks?, block_start?, exercise_id?)`: strength block
  status from three SQL views (20261206010000): weekly fractional working
  sets per muscle (`v_weekly_fractional_sets`, primary 1, secondary 0.5,
  under ~4 a week marked), current like-with-like fatigue flags
  (`v_strength_fatigue_flags`: e1RM down twice, RPE +1 at a fixed load and
  reps over two rated sessions, missed rep floor twice — they propose, never
  act), and per-lift gate inputs from the block start to the latest session
  (`v_strength_gate_inputs`: rolling best-of-3 e1RM change, rep PR at a
  fixed load, RPE change at a fixed load and reps — null when unrated, never
  failed — and working sets done and planned as two counts, never divided)
- `get_week_summary(weeks?, since?)`: one row per ISO week — sessions
  finished, working sets, tonnage, average sRPE, and planned days against
  planned days done as two COUNTS, deliberately never a percentage
- `get_memory()`: standing facts about the lifter (injuries, constraints,
  preferences) for a client with no per-turn context block — the in-app
  coach gets these for free (see coach_memory above)
- `list_programs()`: every live program's id, confirmed state, day count and
  date range. Read this before get_program whenever a plan is in question
  and you did not just write it — the PWA can create its own confirmed
  program alongside a coach-parsed one, so more than one live program is
  normal and "newest" is not always the one being asked about
- `get_program(program_id?, include_unconfirmed?)`: one full program, every
  planned day and its prescriptions in order. Read this BEFORE editing with
  upsert_program, which replaces a program wholesale and would otherwise
  drop whatever it does not remember
- `get_exercise_notes(exercise_id?)`: standing cues on a movement ("left
  shoulder does not like this angle"), as opposed to a note tied to one
  planned day or one logged set
- `list_feedback(include_resolved?, n?)`: everything already filed against
  the app, read before submit_feedback so the same gap is not recorded twice
- `find_similar_days(exercise_ids, limit?)`: planned days that already
  overlap a given exercise list (Jaccard >= 0.6 over exercise ids), most
  recent first, each with what was actually LOGGED last time it ran. Called
  before upsert_program so the same coach screenshot does not become a
  second program
- `get_training_plan()`: the objective, dated phases and which phase TODAY
  falls in — the STRATEGY above programs. The in-app coach reads this every
  turn and fits each day it writes to the current phase; it cannot write
  the plan itself (set_training_plan and confirm_training_plan below are
  off for it at the connector, Claude Desktop only)

Write:

- `upsert_program(program_json)`: always lands `confirmed_at = NULL`;
  per-workout `scheduled_date`, per-prescription `superset_group` and
  `load_entry` (a per-hand coach number is doubled into `load_kg` and
  marked `per_side`); notes are the coach's own brief words (parse caveats
  go in chat)
- `confirm_program(program_id)`: separate call, only after explicit user
  approval in chat
- `delete_program(program_id, confirm_delete_confirmed?)`: unconfirmed
  freely; confirmed only with the flag after chat approval; logged
  sessions/sets always survive. Destructive, so it is disabled for the
  in-app coach at the connector layer; Claude Desktop keeps it
- `set_training_max(exercise_id, value_kg, effective_date?)`
- `set_goal(exercise_id, target_e1rm_kg, target_date?)`
- `set_race(name?, on?, distance_km?, ascent_m?, descent_m?, terrain?, priority?,
  goal_time_s?, activity_id?, event_id?, confirm_change?)`: records a race the
  athlete told, or changes it (`record_race`); the same race twice is one race,
  and a value they gave before changes only with `confirm_change`. Answers with
  where they stand for it
- `get_race_readiness(event_id?)`: `coach_race_readiness`, each measure of the
  race's lens: now, what the race asks, their own earlier figure
- `add_exercise(...)` / `update_exercise(...)`: library management; editing a
  seeded row re-tags it 'edited' so re-seeds can't revert it, and it stays
  shared. (It re-tagged to 'custom' until 20260901010000: that made the row
  private, and private to nobody, since the claim trigger fires on insert and
  the MCP path is the service role with no auth.uid(). The row became readable
  by no one and every prescription naming it left the plan.) `update_exercise`
  is disabled for the in-app coach: the library is shared, so renaming a
  seeded row is a write that lands in every other user's model context, and a
  parsed screenshot is exactly the untrusted input that would ask for it.
  `add_exercise` stays on; Claude Desktop keeps both. A shared row changes
  only for an account named in the `LIBRARY_EDITORS` secret, which names
  nobody by default (ST-20); everyone still edits their own custom rows
- `delete_exercise(id)`: custom + unreferenced only (FKs enforce it).
  Destructive, so it is disabled for the in-app coach like delete_program
- `record_observation(topic, observation, recommendation?, evidence?,
  check_back_on?)`: the coach's own conclusion reached from the numbers,
  with `evidence` frozen at write time for a later then-vs-now comparison,
  never read back as a live metric
- `resolve_observation(id, status, outcome?, superseded_by?)`: closes an
  observation as resolved (with an outcome) or superseded (by a newer
  observation's id)
- `repeat_planned_workout(planned_workout_id, scheduled_date, confirm_change?)`:
  schedules a day the user already has again, on a new date, in the same
  program — last time's working loads (ramp-preserving), the order actually
  performed, and instruction-like set notes returned as `notes_to_consider`
  rather than copied. Called after find_similar_days recognises a repeat
- `update_planned_workout(planned_workout_id, prescriptions?, scheduled_date?, confirm_change?)`:
  edits ONE day of an existing program in place — the right tool for any
  change to a program that already exists (filling an empty day, swapping
  an exercise, adding a superset, moving the date). `prescriptions`, when
  given, replaces the day's exercises wholesale; omit it to move the date
  alone. Prefer this over upsert_program, which cannot touch a day that
  already has one and would otherwise mint a second competing program
- `set_training_plan(objective, phases, confirm_change?)`: writes a new
  training plan and supersedes the live one immediately, landing
  unconfirmed like a program. Off for the in-app coach at the connector —
  strategy is set at a desk with time to think, not mid-workout; Claude
  Desktop keeps it
- `confirm_training_plan(plan_id)`: makes a plan written by
  set_training_plan live, after explicit user approval in chat. Also off
  for the in-app coach
- `set_exercise_note(exercise_id, note)`: replaces the standing note for one
  movement (last-write-wins); an empty string clears it
- `remember(kind, fact)`: records a standing fact about the lifter (injury,
  constraint, preference, context). The in-app coach mostly does not call
  this itself in practice — a Haiku pass after each turn extracts facts off
  the response path instead (see the coach section below)
- `update_memory(id, fact, kind?)`: replaces one caller-owned standing fact
  in place when reality changes. Use `get_memory` first to identify it;
  training records remain append-only. Off for the in-app coach (ST-140).
- `forget(id)`: removes a standing fact that has stopped being true. Off for
  the in-app coach (ST-140): it reads untrusted files, so a correction it
  hears lands beside the old fact via `remember` instead.
- `submit_feedback(kind, title, detail?, context?)`: files a gap in the
  tools or schema against the app itself — a screenshot shape that could not
  be parsed, a metric asked for and not computable — instead of letting it
  die in a chat message
- `resolve_feedback(id)`: marks a filed item dealt with, only after the user
  says so; nothing is ever deleted

Claude cannot write `sessions`, `sets`, `set_voids`, or `set_notes`. Only
the PWA logs training.

## PWA scope (5 screens)

1. Today: resolved prescriptions for the planned workout, start button.
2. Set entry: prefilled from prescription, fallback to last actuals.
   Steppers, not keyboards. Logging a set auto-starts the rest timer.
   Mid-session swap and add.
3. History: per exercise set list, e1RM chart with goal line, weekly
   working-set bars. Two charts total.
4. End session: sRPE (0-10), optional bodyweight and note.
5. Plan editor: the user's own edits to a parsed program — the other writer
   of `planned_workouts`/`prescriptions` besides the MCP server. `plan_note`
   is the user's; `notes` stays the coach's words from the parse.

Settings (a sheet, not a screen) is a typed registry: units, plate and bar
inventories, load steps, per-exercise overrides, rest, export. Only the
per-exercise overrides are stored server-side (`exercise_prefs`); everything
else there stays on the device.

Offline is a hard requirement. Writes go to an IndexedDB outbox and flush on
reconnect. Append-only records replay idempotently using client-generated
UUIDs and `on conflict do nothing`. Mutable notes and account exercise
preferences use enqueue-time stamps to reject older replays. Session patches
use the owner-scoped `apply_session_patch` RPC and compare stamps per field,
so an older rating cannot overwrite a newer one while unrelated Finish
fields can still land. These client timestamps cannot resolve clock skew
between offline devices; equal timestamps keep the first accepted value.

## Error tracking

- PWA: all errors route through `pwa/src/lib/errors.ts`: console in dev,
  optional Sentry when `VITE_SENTRY_DSN` is set, and a global handler for
  unhandled rejections. Queue failures surface in the sync status UI, never
  silently dropped: transient errors retry, permanent ones (FK, RLS,
  constraint) park the item as dead but kept, with a visible count and a
  manual retry. A set whose prescription vanished server-side retries once
  with the link nulled so the training data always lands.
- Edge function: structured JSON logs (request id, tool, duration, outcome)
  readable in the Supabase dashboard; tool errors return proper MCP error
  results, never crash the function.

## Module boundaries (built to be rebuilt)

- Set entry UI is isolated in its own components; the spec expects it to be
  rebuilt after real gym use.
- The outbox (`pwa/src/lib/outbox.ts`) knows nothing about screens; screens
  know nothing about sync.
- Each MCP tool is one file under `tools/`; the transport and auth live in
  `index.ts` and `lib/`.
