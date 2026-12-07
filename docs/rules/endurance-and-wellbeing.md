# Endurance actuals and subjective capture

Rationale behind the one-line rules in `AGENTS.md`. Moved here verbatim from
AGENTS.md on 2026-12-07 (ST-73); the binding summary stays in AGENTS.md.

## Activities

- `activities` (20260907030000) are endurance actuals and a THIRD
  write-ownership class. `sets` are written by the PWA and nothing else; planned
  tables by the PWA and the MCP server; an activity by NEITHER, because it
  arrives from a sync against a third party the user does not control. The rule
  that falls out and that every endurance phase re-checks: the endurance half
  may never become a dependency of the strength half. Strength data is the only
  copy of itself and is written by a phone in a basement; endurance data can be
  re-fetched. No delete policy (soft delete is `discarded_at`, the idiom of
  `sessions`/`programs`/`planned_workouts`), and every endurance-derived read
  goes through `v_live_activities` -- never `activities` -- for the same reason
  set-derived views read `v_live_sets`.
  `ascent_m` and `descent_m` are SEPARATE and nullable, and that is the point of
  the table: no platform surveyed stores elevation LOSS, descent is what
  produces ~40% knee-extensor strength loss at the finish of a mountain ultra,
  and it is what the eccentric block is dosed against. NULL means unknown, never
  flat: a treadmill has no vert rather than zero vert, and zero on a track
  session is a real measurement. Strava's activity list carries gain only, so a
  Strava-only deployment has null descent and cannot dose that block; the sync
  reports `inserted_with_descent` so this is found at E0 rather than at E5.
  Two sources may be connected at once, and one Garmin upload reaching both is
  TWO rows for one effort. A `before insert` trigger marks the later arrival
  `duplicate_of` the earlier and `v_live_activities` drops it; both rows stay,
  because each holds its own source's detail. The matcher is deliberately
  conservative (different source, same sport case-insensitively, within two
  minutes, durations within 60 s or 5%) because the failure modes are not
  symmetrical: a missed duplicate double-counts a week and is visible, a wrong
  match hides a real training day and is not. The rule lives in SQL, not in the
  sync, so a third provider cannot forget it.
  Measurements belong to the sync and annotations to the owner. Postgres has no
  per-column update policy, so a trigger pins it: a user may set
  `perceived_rpe`, `rpe_recorded_at`, `name`, `planned_workout_id` and
  `discarded_at`, and nothing else. `perceived_rpe` without `rpe_recorded_at` is
  an RPE that cannot be trusted -- session-RPE's validity depends on being
  collected about 30 minutes post, so the timestamp is part of the measurement.
  `integration_credentials` is service-role only (RLS on, NO policies, the
  `push_config` pattern), and a missing row means that provider is simply not
  connected: both, either or neither is supported and the app works in all four
  cases.

## Subjective capture

- Subjective capture (20260907040000) is THREE CADENCES IN THREE TABLES, and
  they are deliberately not one table with a `kind` column: they measure
  different things on different clocks and merging them gives a pleasant UI over
  uninterpretable data. `daily_readiness` is ONE ANCHORED ROW PER LOCAL DATE and
  is the row that trends; `checkins` is unlimited per day and is never averaged
  into that trend, or the baseline would depend on how often somebody happened
  to tap; `symptom_reports` is weekly and threaded onto a `symptom_episodes` row,
  because the only question worth asking about an achilles is whether it is
  better or worse than three weeks ago and unlinked rows cannot answer it.
  EVERY ITEM IS OPTIONAL and a half-filled row is a real row. That forces the
  views: `avg()` skips nulls, so every rolling mean carries its own COUNT
  (`fatigue_7d_n`, not `days_of_history`) and `answered_items` separates a panel
  somebody opened and skipped from a day they never opened. There is NO
  composite readiness score anywhere, ever: subjective and objective recovery
  measures do not correlate, so a composite merges signals that move
  independently and hides which one moved.
  The three-question panel (sleep, fatigue, soreness) used to be the whole
  sheet; it is now a collapsed "Sleep, fatigue, soreness" disclosure inside
  `CheckInSheet`, closed by default, behind a SPONTANEOUS check-in that leads
  instead — one text box ("How are you feeling?"), five mood chips (Sore,
  Hurt, Tired, Stressed, Great) that append their word into the box and
  remove it on a second tap, and an optional 1-5 energy. "Check in" writes one
  `checkins` row (kind 'spontaneous') through the outbox the moment any of
  text/chip/energy is present; the readiness scales, once opened, still
  autosave with no Save button exactly as before, still merge onto today's
  row, and are still one tap away behind "Anything else?". A once-a-day thing
  should not be what somebody meets every time they want to say something,
  which is also why the daily readiness PROMPT (prompts.ts, unchanged
  otherwise) now ships with `dailyEnabled: false`: the always-visible "Check
  in" button replaced the reason to nag for it, and "not today" is still
  RECORDED (`report_prompts`, the adherence denominator) for anyone who
  re-enables it. `checkins.memory_extracted_at` (20260908000000) tracks which
  notes the coach function's out-of-band checkin-memory route has already
  read for standing facts, and `coach_memory.source` admits 'checkin'
  alongside 'coach' and 'extracted' for what it finds.
  OSTRC severity is derived in a view and scored PER `instrument` version, so a
  scoring correction is a CREATE OR REPLACE and never a backfill over data
  nobody can re-collect. Escalation is on PERSISTENCE, not intensity: for one
  athlete the smallest detectable change (~35) exceeds the minimal important
  change (18.5), so a week-to-week delta is mostly noise and three consecutive
  weeks in one region is the signal. Red flags are separate BOOLEANS and any
  single one refers, because a score invites a threshold the clinical literature
  does not provide. The next-morning pain check is its own row with its own
  timestamp; it is a 24-hour delayed signal and cannot be a column on the run.
  An episode the COACH writes (`propose_injury_episode`, ST-108) is a
  PROPOSAL: `proposed_by = 'coach'`, `confirmed_at` null, invisible to
  `v_injury_state` / `v_symptom_episode_state` until the athlete confirms it,
  and a trigger refuses confirmation from anything but the owner's session.
  Never read `symptom_episodes` as facts without that filter.
  `cycle_context` / `cycle_events` are OPT-IN and nothing anywhere infers a
  cycle from anything else. Phase is never computed and may not gate a rule (its
  performance effects are small and contested); absent menstruation screens and
  REFERS, because that is a primary IOC REDs indicator and the red-flag path was
  otherwise referring on a criterion nobody could record. `status` exists so
  screening can tell "no period because continuous contraception" from "no
  period, and that is new", which are clinically opposite and identical without
  it. Both tables are DELETABLE, unlike the training record.
  `readiness_fields` lets somebody add their own items, and the line is drawn at
  what a value may DO rather than whether it may exist: a custom item is
  context and a chart, and may NEVER gate a rule, because an unvalidated item
  cannot carry a decision. Same discipline as the research doc's tags.

## Listening and adaptation (ST-100)

- `adaptation_proposals` (20261207080000) follows the ST-108 proposal shape:
  coach rows land unconfirmed, only the owner's session confirms or
  dismisses, decided rows are fixed, nothing is deleted. Confirming records
  the decision only; the plan changes through `update_planned_workout`.
- Evidence is server-built from owner-scoped views and frozen into the row.
  The model never writes evidence. Never recompute a frozen snapshot.
- Guardrails come from ST-97 through `GuardrailEngine`
  (`supabase/functions/mcp-server/lib/adaptation.ts`). Until then every
  proposal is `not_evaluated`. Do not put CONVENTION bands into a CHECK.
- Listening views (20261207080100) keep every input optional: session load is
  NULL without an RPE, counts travel with means, energy compares only within
  a bucket and only when `evaluable`, and `v_event_ask_today` caps event asks
  at one a day. Strength and running gaps are reported side by side. Session load is one view
  per side (`v_strength_session_load`, `v_endurance_session_load`); only the
  weekly rollup and the gaps view read both, and strength views never read an
  endurance one (EB-19).
