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
  Every write that sets a row's identity (start, duration, FIT file id,
  fidelity) holds the per-athlete `activities_dedup` advisory lock BEFORE it
  locks any row, then matches: an insert through its triggers, a file attached
  to a held summary through `attach_activity_file` (20261222200200, ST-56). A
  bare UPDATE of those columns leaves one run live twice, and taking the lock
  from a ROW trigger on that update would deadlock with an insert. An owner's
  UPDATE takes the same lock from a STATEMENT trigger, before any row
  (`activities_writer_lock`, 20261222800000, #254). Service-role SQL that
  updates several activities (a new function, a backfill) has no `auth.uid()`
  and has to take it itself.
  `sport` is the one mapped column the owner may correct. A correction is
  `sport is distinct from canonical_sport(sport_raw)`, the only definition and
  never a column: it survives any new label from the source and moves with the
  canonical row (20261222400000). It cannot see an athlete agreeing with the
  source, and changing `canonical_sport` would make mapped rows look corrected,
  so such a migration has to re-map them.
  `name` is the owner's by the same rule: a rename is `name is distinct from
  source_name`, and `source_name` is what the source called it, set at import
  (20261228090000).
  Measurements that contradict each other (moving time above elapsed, average
  heart rate above maximum, distance in zero moving time) are WITHHELD as NULL
  by a trigger, never refused: a bad optional field must not cost the import.
  What the source said stays in `measurement_conflicts` (20261222200100,
  ST-57), which is evidence and never read as a metric. Impossible
  combinations only; an unlikely pace is stored as sent.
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
- **One lifecycle per connection (ST-48).** `v_integration_health.state` is
  derived, never stored, and the first that holds wins: disconnected, paused,
  needs_action, retrying, first_pull_pending, backfilling, stale, healthy.
  Triggers copy what the owner may know (enabled, pull mode, device expiry) into
  `integration_status`; nothing else reads the credentials row for a client.
  `complete_through` is the last moment up to which every activity is known to be
  in. A day after it may be missing runs, also while healthy: show a floor, never
  a zero. Scheduled pulls, the Mac's included, obey one rule (`scheduledSkip`): not
  again with a key Garmin rejected, not before its Retry-After. A pull a person
  asks for always tries. The coach reads the same through `coach_state.sources`, and
  may not say "no runs" where a field is `possibly_incomplete`. `/disconnect` is one transaction and is never budgeted.
- **One device pulls Garmin at a time, the last one set up (2026-12-28).** A Mac
  (`register.sh`) or an iPhone (`POST /phone`, `register_phone_ingest`) makes its
  token itself and registers only the SHA-256, which revokes every other device.
  A device writes only while `integration_credentials.pull_mode` names its own
  `kind`. The server fixes the kind, `pulled_by`, source, origin and fidelity;
  a device never states them. `/phone` acts for the verified session's user and
  connects nobody who has no connection row.
- **The Garmin key goes to Garmin and nowhere else.** Never to our server, a log,
  a report or a proxy, and no request is dressed up as another client. A refusal
  is said plainly. On the iPhone the key, bearer and token are one this-device-only
  Keychain item, gone at sign-out, on another account and on Disconnect, also
  offline.
- **The iPhone's run is a port, and `runGarmin` is the original.** A change to what
  `runGarmin` asks for or writes regenerates `native/fixtures/garmin-pull.json`
  (`phone_vectors.ts`) and changes `native/StrengthUI/Sources/GarminPull` with it.
  It never starts during a lifting session, and one that starts cancels it.

- Kilometres or miles is the device's own choice ("Distance" in the native apps)
  and changes words only: everything stored, read, synced or sent stays metric.
  Every distance, height, pace and speed is worded by `DistanceUnit`
  (`native/StrengthUI/Sources/StrengthPresentation/Distances.swift`) from the
  unrounded metric value; `DistanceSweepTests` fails on a unit written by hand.
  Anything kept or drawn off screen (a picture, a film) carries the unit in its
  key (`docs/decisions.md`, 2026-12-28).

## GPS routes (ST-178)

- `activity_routes` (20261209270000) holds one simplified route per canonical
  activity, as the owner decided in ST-177: owner-only by RLS, start and end
  trimmed for privacy, never sent to the coach or any model. It is DERIVED by
  endurance-sync (`route.ts`) from the raw file, which stays the source of
  truth; a row records the file's hash, the trim radius and the derivation
  version, and a change in any of them re-derives on the next route backfill.
  The service role writes it; no client policy or grant writes it.
- The trim drops every point within the athlete's radius
  (`user_config.route_privacy_radius_m`, default 200 m, never under 100 m) of
  the track's first or last point, wherever in the activity it falls, and
  breaks the line there. No row is stored when nothing is left: an empty route
  never exists, and a re-derivation that empties a row deletes it, since the
  old one shows more than the radius now allows.
- `segments` leaves out only what is finer than GPS noise (a metre);
  `light_segments` (20261228110000) is the same line with at most 500 points, of
  the points in `segments`, and is what a reader of many activities asks for. A
  leg's fractions are shares of `segments`, never of the light line.
- Never exposed beyond its owner: no view and no SQL function but
  `export_catalogue()` reads it (validate-db), no Edge Function but
  endurance-sync names it (`scripts/check-invariants.mjs` check 7), and it is
  in `sync.never_sync` (activity detail, and the iPhone's map of every run,
  fetch it on demand under RLS into the account's own cache). A new
  reader (a view, a tool, a stream, the coach's context) is a privacy decision
  that reopens ST-177; it is not a refactor.

## Ski days

- `ski` (20261227130000) is skiing or snowboarding DOWN, resort or backcountry.
  Cross-country, skate, roller, water and indoor skiing stay `other`.
  `canonicalSport` (parse.ts) and SQL `canonical_sport()` match line for line; the
  two tests hold the same list of labels.
- Never add `ski` to a list of running or on-foot sports. A ski day is in no
  running volume, ramp, plan match or hold (validate-db). Its session load counts
  as any other sport's does, from the athlete's own RPE.
- `activity_ski_legs` holds the day's runs, lifts and climbs, derived by `ski.ts` from the
  raw file in the same step as the route, legs first: a route that then fails is
  derived again with its legs. The watch's own ski runs win when the file has
  them (`split` messages) AND the height agrees: at least 30 m its own way, never
  30 m the other. Everywhere else a leg is a rise or a drop in the elevation. A
  rise slower than a lift is a `climb`. Top speed is ours, the middle of three
  records, never the watch's own.
- A leg lies on the STORED route by `start_fraction` and `end_fraction`, along
  the drawn length of its segments, gaps counting nothing. A ski route is derived
  at `SKI_ROUTE_VERSION`, any other at `ROUTE_VERSION`, and the two never share a
  number: that is how a corrected sport re-derives.
- Legs are private exactly as routes are: owner-only, `sync.never_sync`, named by
  no Edge Function but endurance-sync (check 7). `v_ski_legs` and `v_ski_days` are
  granted to the athlete's session and NOT to the service role, unlike the other
  activity views. No lift or run name is stored; the phone has the map.
- `v_ski_days.descent_m` is the watch's own figure when it has one. The runs'
  sum stands beside it, never in its place, and `descent_disagrees` says when the
  two are over 15% (and 100 m) apart. `ascent_m` is what was climbed, never
  ridden: the watch's figure only on a backcountry or touring day without a lift,
  else the climbs' sum; null is unknown or none found.

## Annotations, gear, continuity and debriefs

- `activity_annotations`, `gear` and `race_debriefs` (20261207100100,
  20261207100200, ST-111/112) are the athlete's word about an effort, so they
  are their own tables: `activities` stays the sync's, and nothing the athlete
  says can be overwritten by a re-sync. Fuelling is stored as TOTALS actually
  taken (g, mg, ml); per-hour rates are derived in the views from the
  activity's moving time, or its elapsed time when moving time is unknown (60 g
  over 3,600 elapsed seconds reads 60 g/h), or, for a race, its finish time.
  `hr_source` NULL means not said, never "wrist".
- A coach row is a PROPOSAL (the disruptions pattern): `proposed_by = 'coach'`,
  unconfirmed, invisible to every fact view (`v_activity_annotations`,
  `v_gear_mileage`, `v_race_debriefs`) until the athlete confirms it. Triggers
  refuse a confirmed row, a confirmation or a dismissal from anything but the
  owner's own session, so the service-role MCP server can only propose. A row's
  content is fixed once written; a revision is a new row, and confirming it
  supersedes the previous live one (one live row per activity or race; for an
  annotation, across every copy of the activity, via `activity_copies`).
  Every athlete write to either table takes a per-athlete advisory lock in a
  BEFORE STATEMENT trigger, before any row is locked, and the row guard takes
  it again before a supersede: a withdrawal and a confirmation cannot
  deadlock, and two confirmations at once serialize, the later one live,
  instead of the second failing the live index with a 23505 a queue would
  treat as final (debriefs since ST-185). A
  debrief is confirmed only while its event is still a past race, and
  `v_race_debriefs` hides one whose race was later moved forward. No delete
  policies. Waiting coach proposals are capped per athlete
  (`cap_open_proposals()`, #116): 10 annotations, 5 debriefs on races not
  discarded.
- An annotation attaches to the row it was written against and follows
  `duplicate_of` to the canonical copy; nothing is moved. That is the one reason
  `v_activity_annotations` and `v_activity_annotation_proposals`
  (`canonical_activity_id`) read `activities` (id and `duplicate_of` only); the
  race views follow `events.activity_id` the same way, so a race's laps come
  from the counted copy. The sync sends hidden copies for this reason, so a
  native reader of the synced `activities` leaves out rows with `duplicate_of`.
- Gear mileage is `initial_km` plus counted activities whose live annotation
  names it. `activities_without_distance` makes the total a floor. `retire_due`
  compares with the athlete's own `retire_at_km` only: there is no default
  shoe lifespan, because the figures are convention, not evidence.
- `v_weekly_continuity` (20261207100000, ST-110) is per local ISO week, empty
  weeks included: finished strength sessions and runs side by side, each with
  the athlete's optional minimum (`weekly_minimums`, append-only, athlete-only;
  the earliest row also covers earlier weeks). Status is `met`,
  `below_minimum`, `excused` (short, with a CONFIRMED disruption overlapping the
  week, the one-tap reason), `in_progress` or `no_minimum`. An excused or
  in-progress week pauses the streak; an unexplained short week breaks it. The
  ramp warning is week-over-week run distance and time above +30% (the novice
  rule). A week's `run_distance_m` is NULL (unknown) when any run in it has no
  distance, and so are the change and the warning measured against it.
  Counts only: no column or tool output divides one count by another.
- Origin policy: counts of runs reach the model whatever the source; the
  measurements do not. `get_weekly_continuity` withholds a week's run
  distance, time and ramp (and the next week's ramp) when it holds a run from
  an origin not cleared for the model, placing that run in a week by `app_tz`
  read fresh, never the isolate's cached zone, so it lands in the week SQL
  counted it in. The zone is read before and after the view; if it changed in
  between, the run is withheld in its week under both. `get_gear` withholds a
  distance built on
  one; `get_race_debriefs` withholds the file's lap splits, never the athlete's
  own debrief.
- Eligibility is per effort, the most restrictive origin over every copy
  (`v_activity_model_eligibility`), and a copy the athlete DISCARDED still
  counts. `discarded_at` is the athlete's to set; if discarding a hidden Garmin
  copy cleared the run, the athlete would hold a switch over a third party's
  terms, which `data_origin_overrides` (operator-written) exists to refuse.
  (ST-185, audit C-7; validate-db "ST-185 C-7".)
- A view or function that needs one activity's eligibility reads it through
  the view, in a LATERAL subquery with `OFFSET 0` (`left join lateral (select
  me.model_eligible from v_activity_model_eligibility me where me.activity_id
  = a.id and me.user_id = a.user_id offset 0) m on true`), never a plain join
  or an unfenced lateral, which the planner flattens into one. Without
  statistics on `activities` (a fresh backfill, before autovacuum's ANALYZE)
  a join re-aggregates the athlete's whole eligibility view once per
  activity: 7.5 to 44 s per read on the perf dataset, against 0.07 to 0.5 s
  fenced (#140, 20261209020000); 4.3 s against 7 ms for one statement of
  `training_picture_today` (#175, 20261209040000). `scripts/view-perf.test.mjs`
  finds every reader, views from `pg_depend` and functions from their bodies,
  and times it without statistics.
- A per-athlete value (a guardrail parameter, `app_tz`) is worked out once per
  athlete, on their first row, and spread with a window over `user_id`; never
  in a joined subquery or CTE grouped by `user_id`, which the planner, without
  statistics, re-aggregates once per row (#227, 20261222100000). The window
  keeps a `user_id` filter reaching the base table; a MATERIALIZED CTE does
  not.

## A running coach's plan (ST-53)

`external_plans` holds a human running coach's plan, one row per imported
revision, and `planned_efforts` its sessions. The plan is the coach's: warned
about, never refused, edited or moved.

- Both are fixed once written, by trigger. The server may write a draft; only the
  athlete's own session confirms, dismisses or withdraws. No tool may do those.
- One draft waits at a time. A correction is a new draft that supersedes it, and
  the coach never supersedes one the athlete wrote.
- Read `v_external_plan_sessions`, never `planned_efforts`: a row there may be a
  draft's, a replaced revision's or a withdrawn plan's. A new revision speaks from
  the later of its first day and the day it was confirmed when an earlier one
  covered those days. Withdrawing hides every session from that day on and keeps
  the past.
- `v_planned_run_matches` pairs a day's sessions with its runs, in order;
  `effort_matches` stores only the athlete's word, append-only, which wins (null:
  none of my runs). `v_weekly_planned_runs` is planned and done as two counts, never
  a ratio, and a session with no run is never called missed.
- `source_labels` (key, long, easy, recovery, race) come from the source's own
  words. None said means none stored.
- A coach's FIT workouts come in through `endurance-sync` `/plan-files`, which
  reads and stores nothing. The file has no day, so the athlete gives one and
  their session writes the draft (`import_external_plan`). What a file says that
  a session cannot hold is listed as unreadable, never guessed.
- `external_plan_warnings` is computed on read. `guardrail_check_program` treats a
  key, long or race session as a key run, so the lifting is what moves.
- Its text is another person's: one line, length-capped, shown as text.

(Decisions 2026-12-25; validate-db ST-53.)
- **`running_hold` in `training_picture_today` is the one answer to "is running
  held today"**: the verdict's own shape plus a `reason`, or null. The verdict
  names one row, so a hold can sit under another. A rule added to
  `blocks_running` is added there too. A missing key (an older answer) is
  unknown, not clear. (validate-db; decisions 2026-12-27.)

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
  does not provide. A referral cannot be acknowledged before it was made
  (20261222700000, ST-58); one dated before `reported_at` is a late entry and
  is allowed. The next-morning pain check is its own row with its own
  timestamp; it is a 24-hour delayed signal and cannot be a column on the run.
  An episode the COACH writes (`propose_injury_episode`, ST-108) is a
  PROPOSAL: `proposed_by = 'coach'`, `confirmed_at` null, invisible to
  `v_injury_state` / `v_symptom_episode_state` until the athlete confirms it,
  and a trigger refuses confirmation from anything but the owner's session.
  Never read `symptom_episodes` as facts without that filter. Pending coach
  proposals are capped per athlete in the database (`cap_open_proposals()`,
  ST-183: 10 injury, 10 disruption, 5 season drafts against the live plan;
  8 zone sets, TP-6; #116: 8 adaptation, stale ones included, 6 phase changes
  against the live plan, 10 annotation, 5 race debriefs on races not
  discarded), so injected text cannot flood the athlete with cards; raise a
  cap there, never by counting in a tool, and rebuild the function from its
  live definition, since every table's branch lives in that one body.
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
  the decision only; the plan changes through `update_planned_workout`. At
  most 8 wait per athlete (`cap_open_proposals()`, #116), a stale one
  counting until it is dismissed.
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
- **An event ask is one row** (ST-31, 20261224040000): its id is a hash of who and
  what it is about, so it is never asked twice and either side may create it. The
  first answer wins; a late answer is kept and reads as late, never refused.
  `v_prompt_counts` is six counts and is never divided.

## Legs and feel views (TP-4)

- `v_legs_weekly` (20261208150000) is a cross-side rollup on the EB-19
  allowlist: runs from `v_live_activities`, lower-body sets from
  `v_weekly_fractional_sets`. Distance, ascent and descent are sums of the
  KNOWN values with `runs_without_*` beside them; NULL only when every run's
  value is unknown, 0 only when there were no runs. The long run is held
  against the spike cap the engine would compute for its day (non-event runs,
  the athlete's effective parameters), and "usual" is `load.usual` over weeks
  whose every run's value is known.
- `v_wellness_signals` is one row per item (`resting_hr_bpm`,
  `hrv_overnight_ms`, `sleep_h`) and origin: a 7-day mean and its count
  against a 28-day band (mean +/- 0.5 SD, with its count). `position` is NULL
  until 6 weeks of history, 3 recent and 14 baseline nights. Signals are never
  combined, and origins never share a mean.
- Both are the athlete's complete reads. A coach read withholds a week's
  running measurements when `withheld_runs > 0`, its caps and bands when
  `basis_withheld_runs > 0`, and any wellness row whose `model_eligible` is
  false. The listening evidence (`mcp-server/lib/adaptation.ts`) reads
  `v_wellness_signals` that way, and raises the adaptive spec's section 9 flag
  (resting HR or HRV outside its band AND lower check-in energy) as a
  suggestion, never a gate.
- `guardrail_safety` (20261209050000, #132) feeds `illness.resting_hr` from
  `v_wellness_signals`: the newest resting-HR night that is `model_eligible`,
  `evaluable` and from today or yesterday in the athlete's zone, against its
  own origin's baseline (a typed night is never held against the watch's).
  Anything else is NULL, no flag. Eligible rows only, because its verdicts
  reach the model; the flag is a warn that only adds a verdict and never
  stops training (decisions.md 2026-12-08).

## Running intensity (TP-6)

- `zone_sets` (20261208161000) holds the athlete's running anchors: CS with
  D', AeT HR, LTHR, and CP with W' per power source. It is the disruptions
  proposal pattern: a coach (`propose_zone_set`) or engine (the nightly
  `propose_zone_set_candidates()`) row lands unconfirmed and is invisible to
  `v_zone_sets` until the athlete confirms it in their own session; a row's
  content is fixed; confirming supersedes the live anchor of that kind (and
  power source); nothing is deleted. There is NO confirm tool: no
  service-role caller can confirm, so an injected instruction cannot change an
  anchor. Numbers come from `zone_set_resolve` in SQL, never from the model,
  and `confidence` is a function of the method (spec 4.3).
- One power source per athlete (`athlete_training_prefs.power_source`). CP,
  power zones, power domains and the CP candidate use only that source; a CP
  from the other source is kept, `in_use = false`, and never converted.
  Confirming a CP chooses its source when none is chosen (an invoker trigger,
  20261229020000), never over a choice and never from a proposal. The candidate
  uses the chosen source, or the only one seen in 56 days; with two and no
  choice there is none.
- A critical power is only fitted (`cp_bests`) over efforts that were hard to the
  end, by the heart rate of their last minute. From firm ones it is `cp_floor`, a
  lower bound, low confidence, never proposed over a higher live value unless that
  is over 12 weeks old. From easy running there is none: fitting that gave a
  value 22% too low. `scripts/running-power.test.mjs` holds both to made-up runners.
- Power at a heart rate (`RunPower`) is worked out on the device from one source
  and one watch, chest strap only, and is only held against the athlete's own past.
- `v_run_domain_time`, `v_run_best_efforts` and `v_anchor_candidates`
  (20261208162000, 20261229020000) read streams of runs started in the last 56 days only,
  inside a per-run LATERAL, so a caller's user filter reaches the run before
  an array is unnested. Domain time resolves each boundary from the anchors
  of the run's own day (below) and names its basis; a run, a boundary or a sample that cannot be
  placed is `not_evaluable_s`, never moderate. Without a confirmed AeT the
  lower boundary is 0.90 x LTHR, labelled `lthr_default`.
- `activity_hr_zone_time(activity)` (20261222300000) is seconds per HR zone for
  one counted activity, from the zones of its own day; `zones_differ` says
  those of today have other edges. An interval over 15 s
  (`v_run_domain_time`'s limit; the stride when that is longer), or without a
  30-250 bpm reading, is `uncovered_s`, never the previous zone; the zones and it add up to the elapsed time. No service-role
  grant: it is not a coach or MCP read.
- **Zones over time** (20261229230000). A set counts from `zone_set_from`: its
  `starts_on`, else the day it was confirmed; the first of its kind counts for
  all runs before it too. `zone_set_on(user, anchor, source, day)` is the one
  place that picks the set of a day, and every time in zone goes through it,
  so confirming a new set never rewrites an old run. "The same runs by today's
  zones" is a view choice (`v_run_domain_time_zones.zones_of = 'now'`), never
  stored and never the default.
- The athlete's own edit is `set_zone_sets(sets, starts_on)`: new confirmed
  rows, idempotent by id, all or none, from their own session only. Methods
  `by_hand` and `max_hr` are low confidence and the engine never proposes
  them. `zone_floor` is where the zone below the anchor's edge starts, sent by
  the editor so that what was shown is what counts.
- A heart-rate edge is stored as the first beat of the next zone; every place
  that says, charts or proposes where a zone ends gives the last beat still in
  it (`HeartZone.top`; 151 is said as 150). Zone 4 ends at the threshold, said
  as it is. Coach tools take and give the same last beat.
- A suggestion is answered by `answer_zone_proposal(id, takes)`, never by a bare
  update: the same lock and the same check (`zone_sets_check`) as an edit. A
  change that would leave no heart-rate zones is refused with a sentence that
  says what to change; a start of a zone set by hand is kept. The editor sends
  only the thresholds the athlete moved, never an edge that was only filled in.
- The athlete's threshold heart rate is ours: `threshold_from_runs(user)` is the
  one function that says it, from their own races and 30-minute trials, and it
  reads no watch maker's threshold, zones, training effect or VO2 max. The
  watch's figure (`watch_estimate`) is a second opinion beside it
  (`threshold_opinions`); the two are never averaged, and the athlete picks.
- A change of zones is not a change of fitness. Whether the athlete got faster
  is said only by pace at one fixed heart rate (`HeldTrend`, one method, beside
  no other verdict), and only past twice its error and 1.5%.
- The `rr` stream (20261208160000) is beat-to-beat intervals in ms, one per
  heartbeat: NOT index-aligned with `time`; its clock is its own running sum.
  An invalid beat is NULL and keeps its place; beats are never decimated.
- A coach read of these withholds per effort as the other endurance reads do
  (`model_eligible`, `withheld_runs`); the MCP tools never return a zone set's
  `inputs`.

## REDs screening (TP-12)

- `screening_answers` (20261209010000) holds the athlete's REDs yes/no
  answers, one row per answer set of one opt-in group: `general` (four
  items) or `sensitive` (menstrual and libido, their own opt-in). The opt-ins
  are TP-6's two columns on `athlete_training_prefs`. NULL is "not answered".
  Nothing sums, counts, grades or stratifies the answers (IOC 2023: screen and
  refer, never stratify); a screen positive is a boolean per set. Read them
  only through `v_screening_answers` (live sets, opt-in on), never the table.
- Consent is the athlete's own act: an opt-in turned on, an answer written and
  a referral acknowledged are accepted only from the owner's session, so the
  MCP server and the coach can do none of them. Opting out withdraws that
  group's sets (stamps `withdrawn_at`); a withdrawn set is gone from every view,
  the Today verdict, the coach's safety field and every device (a sync
  tombstone). Withdrawal itself never deletes. The owner decided (decision 7,
  decisions.md 2026-12-09) that the athlete may then delete a withdrawn set:
  `screening_answers_delete_withdrawn` (20261209233000) is owner-only and
  limited to `withdrawn_at is not null`, so a live set is never deleted from a
  client and nobody else's is reachable. It is the table's one delete policy
  (check-invariants allowlists exactly that name). A delete is captured like
  any hard delete and reaches a device that missed the withdrawal as a
  tombstone; the stream's shape is unchanged, so no `sync.stream_changed`. The
  personal export includes withdrawn sets; a deleted one is gone from it.
- A yes refers ("Worth a word with a sports physician: {item}.") as row 2 of
  the Today verdict until the athlete acknowledges it; only the newest set of
  a group can refer. The answers never enter `guardrail_safety`: its `refer`
  blocks phase gates and its output reaches every MCP client and frozen
  phase-change snapshots, and a screening answer (the menstrual item is cycle
  data) never gates a rule.
- The in-app coach reads the full answers (owner decision D4) only through
  `coach_safety`, in its per-turn context block, which `record()` never
  stores. No MCP tool reads or writes them (`coachSurface.test.ts`;
  `scripts/check-invariants.mjs` check 6). The privacy sheet in
  `screening_catalogue()` says the answers reach the model provider with every
  coach message while opted in; change it in the same change as any new reader.

## Fuel capture (TP-10)

- The post-run fuel answer is ST-111's annotation: `carbs_g`, a TOTAL built
  by tapping the athlete's presets, and `gi_symptoms` (20261209100000), one
  optional tap, 0 none, 1 mild, 2 moderate, 3 severe. NULL is not reported,
  never zero or none; a reported 0 g (nothing taken) is an answer and reads
  0 g/h. The gut tap follows every annotation rule: it alone says something,
  it is fixed once written, and a coach row carrying it is a proposal.
- g/h is `v_activity_annotations.carbs_g_per_h` (carbs over moving hours,
  elapsed when moving is unknown) and nothing else: no table stores a rate.
  `v_fuel_history` reads it, never recomputes it, and holds no mean; a
  summary built on it (TP-11's gut-training median, the under-fuelling
  count) carries its own count and counts only reported runs.
- `v_fuel_history` decides which runs are asked: a counted run of more than
  90 minutes, or a race (a live race event on or before today linked to it).
  Its `prompt_status` is `answered` (a fuel answer the athlete confirmed,
  even if later revised or withdrawn), `skipped`, `asked`, `due` (within 7
  days and none of those) or `not_asked`. A coach proposal and a save with
  only gear or a note are not answers. The app asks once: a skip, or the ask
  itself, is a `report_prompts` row of kind `fuel` naming the run
  (`activity_id`, which only a fuel prompt has). It is not an event-driven
  ask, so `v_event_ask_today`'s one-a-day cap never counts it. Answers,
  skips and race links made on any copy of a run follow `duplicate_of` to
  the counted copy, the one reason the view reads `activities` (ST-77's
  allowlist).
- `model_eligible` on each row is the run's, through the fenced probe. A
  coach read withholds what the run's file measured (its duration and the
  rate built on it) when it is false, never the athlete's own totals and
  taps, as `get_race_debriefs` keeps the debrief and withholds the splits.
- Fuel presets are the second synced setting (`docs/rules/offline.md`).
- An athlete's client writes fuel through `log_run_fuel` (20261228100000,
  SECURITY INVOKER) and nothing else: it changes only the fuel fields named
  and keeps gear, HR source and note as they are when it runs. Never queue an
  insert into `activity_annotations` with "ignore duplicates": the guard
  retires the live row before the conflict is seen, so a replay leaves the
  run with no answer (validate-db, "run fuel: the trap").
- Counts per product are not stored on the server. The phone that wrote them
  keeps them in its own log; every other device has the totals.

## Fuel rules (TP-11)

- Every number is a catalogue parameter read through `guardrail_param`
  (20261209150000): the gut-training start, step and median length, the
  under-fuelling line, counts, run length and repeat window, and protein's
  g/kg band. The window before an A race, its 42.2 km and the 90 g/h ceiling
  are `ultra.fuelling`'s. Never write one as a literal in a reader.
- The gut-training target is an allowed action (`guardrail_allowed_actions`
  kind `fuel`): the model chooses `gut_training.next` or the hold beside a
  step up, never another g/h. It steps up only after a long run that
  reported both its carbohydrate and gut symptoms 0-1, holds after 2 or a
  blank, and steps down after 3. The race plan's g/h is the ceiling, else 90.
- The under-fuelling observation lives in `coach_observations`. It is never a
  gate. A trigger accepts a row citing `fuel.under_fuelling`, from the daily
  job or from `record_observation`, only when `fuel_under_fuelling` says
  `due`. That means at least 3 of the last 5 reported runs of 2 h or more are
  under 30 g/h, with one of them newer than the last observation and inside
  the repeat window, none outside the model's reach, and no other observation
  within that window. The trigger freezes the engine's count. A PERSONAL
  finding citing the rule is not the observation. Keep the throttle in that
  trigger, never in a tool.
- Model reads (`coach_fuel`, `fuel_under_fuelling`, `get_fuelling`) withhold
  g/h for a run the model may not read, and every figure built on one, while
  keeping the athlete's total and gut tap. An under-fuelling count with such a
  run in it is `withheld` and records nothing. `coach_state`'s `fuel` is
  `coach_fuel`, passed through whole: never recompute or unmask it there
  (#205).
- Protein is shown, never captured: `protein_target` is the band times the
  latest bodyweight (`v_bodyweight_model` for a model). `nutrition.no_tracking`
  refuses calorie counting, macro tracking, food diaries, meal photos and
  protein logging. validate-db fails on any table or column that captures
  intake, and on any base-table column that stores a rate.

## What a run says, and race readiness

- One definition for the phone and the agent: `run_statuses` (one run or the
  latest: `run_status`; for a model: `coach_run_statuses`). At most one headline
  and one line. Nothing is stored. A client words the `{m:}` and `{km:}` tokens
  and changes nothing else.
- A finding is said only when the race's lens asks about it, the run could test
  it, it clears the person's own spread (`stands_apart`), its data can be
  trusted, and it was not just said. The usual answer is the quiet one. Do not
  loosen a bar, or add a finding, without `node scripts/run-status-noise.mjs`:
  false claims of change stay under 1 run in 20 (`scripts/run-status.test.mjs`).
- Heart-rate findings need strap evidence: the athlete's `hr_source` of
  `chest_strap`, else beat intervals or left/right balance recorded. An average
  that looks right is not evidence. The app's `HeartSource` is the same rule
  (`vectors/server/heart_strap.json`).
- One verdict a run: "How it went" says only what the status left to say
  (`RunStatusLeft`), and calls nothing a change that the status found usual.
- A goal time lives in `events.goal_time_s` alone; "Goal: just finish" is the
  first line of `events.notes`. Never both.
- Like slope, held on and ground per heartbeat are defined once, in
  `run_efforts`, with vectors in `vectors/server/run_efforts.json`.
- `race_readiness` says what the race asks only from the race itself, its goal
  time or the athlete's plan, never inferred. No score, percentage or finish time.
  Its figures and On track's are the same (`vectors/server/race_build.json`).
- Decision and measured error rates: `docs/decisions.md` 2026-12-28 "What a run
  says, and where the person stands for the race".

## Weather of a run

- `activity_weather` is evidence from outside, written only by `endurance-sync`
  (`weather.ts`) and never deleted by it: what a weather service answered for the
  run's own hours, with its source, how far its grid point was and when it was
  asked. No row is "not known", never "mild". An outdoor run without a stored
  route has no place and gets no weather; a place is never guessed.
- **What leaves the server** is the middle of the stored route's box (its ends are
  already cut off) to 0.1 degree, and whole UTC days. No time of day, person,
  activity or app. No coordinate is logged, stored with the answer or reported, and an
  error never quotes a URL (`weather.test.ts`). Only `endurance-sync` names
  `activity_weather`, `area_forecast` and `weather_fetches` (check);
  everyone else reads `v_activity_conditions`, which has no place and no grid
  distance.
- A 429 or a failing service is left alone by every run of the sync until the time it
  gave, an hour at least (`weather_sources`). The next source is another service,
  never another way into the same one. Open-Meteo's data is CC BY 4.0: its name
  stands wherever its figures do.
- Weather is asked for after the sync has answered (`weatherAfter`). It may never
  delay a sync, fail one or be counted in its result.
- **There is one correction for heat**, `heat_slower(wbgt_c(...), heat_days)` in SQL.
  `v_activity_conditions.slower` carries it, and `run_efforts`, `run_statuses`, `race_readiness`
  and the app's `RunHeat.share` take it from there. Where no weather is known it is
  `heat_slower_by_watch`, on both sides (`vectors/server/run_heat.json`); without
  either it is unknown, never 0. Never write another, and never store a corrected
  figure.
- The published cost is off by half either way for one person. The app learns the
  athlete's own (`HeldTrend.ownHeat`) and starts from the published one; runs are
  only compared in SQL when their heat costs differ by 3 points at most.
- Ground per heartbeat is compared among runs whose heat is all known by the weather, or
  else all by the watch. Only when neither gives enough runs does a run of unknown heat
  count, as it was run, and then the words do not say the heat was allowed for.
- Hot days are days in the athlete's zone (`app_tz`), never UTC days. What a run is said
  to have been is judged by the zones of its own day (`zone_set_on`).
- Runs over 500 m higher or lower than those they would be held against are not
  compared. No correction is made for height.
- A line about conditions appears only when they mattered: 2% of pace for a run
  done, 3% or poor air (index over 100) for one to come. A cool day says nothing.
  Nor is the outlook shown once the run is done or while running is on hold (`RunOutlookLine.read`).

## What the watch works out

- `wellness_daily.vo2max_running` is Garmin's estimate on a day it made a new
  one. NULL is a day without one: never zero, never carried forward in SQL. It
  has the row's `origin`, so what may go to a model is `data_origin_policy`'s to
  say; no tool reads it today.
- It is read as a change over months, never as a level, a grade or a fitness
  age, and never put into a score. On the Running page it stands under speed at
  the same heart rate and says how it compares. It may never give an
  answer of its own that differs without saying which to go by.
- The watch's threshold heart rate enters only through
  `propose_watch_threshold` (service role): an unconfirmed `lthr` row, method
  `watch_estimate`, confidence low. It is not proposed while another waits, not
  within `zones.change_threshold` of the value in use or of one dismissed in the
  last 56 days, and not over a tested or hand-set value that is not stale. A waiting one
  is not shown to the coach.
- The pull asks for both last, in `runGarmin` and in `GarminRun` alike. A
  refusal, an unreadable answer or a failed write is kept in `integration_status`
  (`vo2max_ask_after`, `threshold_ask_after`) and in the result's `fitness`, and is
  never an error of the run. A server that does not name `vo2max_through` in its
  progress is not asked to store it.
- Our own VO2 max (`OwnVO2Max.swift`) takes nothing Garmin worked out. It is
  always a range, never called a test, needs a measured resting and highest
  heart rate, and takes its direction from the page's own answer. It never
  has a verdict of its own.
