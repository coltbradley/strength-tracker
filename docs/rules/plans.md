# Plans, programs, goals and day state

Rationale behind the one-line rules in `AGENTS.md`. Moved here verbatim from
AGENTS.md on 2026-12-07 (ST-73); the binding summary stays in AGENTS.md.

## Goals

- `goals` is written by BOTH the MCP `set_goal` tool (with `target_date`) and
  the PWA's Record pin (direct PostgREST, owner RLS, online only; an upsert on
  `(user_id, exercise_id)` that omits `target_date`, so a coach's date
  survives -/+). Progress is still only `v_goal_progress` over `v_live_sets`;
  the PWA never computes it beyond a display-only optimistic percentage. A
  goal blocks `delete_exercise` (FK, no cascade). Goal insert/update also
  require the exercise to be visible to the caller (20261001010000, same rule
  as `exercise_prefs`), and a queued goal write is skipped if the signed-in
  account changed since it was queued.

## Who writes plans, structure and sections

- Planned tables (`programs`/`planned_workouts`/`prescriptions`) are written
  by BOTH the MCP server (service role, program parsing) and the PWA (RLS
  owner policies, plan editor). The PWA can now CREATE a day too, not just
  edit one: `createPlannedWorkout` always sets `scheduled_date` (an undated
  day leaves the calendar entirely) and makes a confirmed program when none
  exists. A user-authored program is confirmed on creation; only what CLAUDE
  writes needs the separate confirm step. `planned_workouts.notes` is coach notes from
  the parse (the coach's OWN words, brief — parse caveats go in chat);
  `plan_note` is the user's own and the parse must not touch it.
  `prescriptions.superset_group` (1=A…) marks supersets; consecutive
  same-exercise prescriptions are a ramp and render as one grouped entry.
  `prescriptions.section` names a PART of the day. MAIN WORK is the null
  section and is rendered as a LABEL on each run of unsectioned blocks, never
  as a block of its own: `moveEntry` relies on an unsectioned exercise BEING
  its own block, which is what lets the arrows walk it through the whole day,
  and gathering main work into one block would confine it and silently change
  what those arrows do. The label appears only once the day has a named part —
  a day with one part needs no heading — and the plan editor and the session
  screen must apply the same rule, or the two describe different days.
  delete_program removes a plan (confirmed ones only with the explicit flag
  after user approval); logged sessions/sets always survive it.

## Claude-written programs land unconfirmed

- Programs written by Claude land unconfirmed (`confirmed_at IS NULL`) and
  require a separate `confirm_program` call after user approval in chat, or
  the lifter's yes on the app's confirm card, which confirms only at the
  `programs.revision` it showed (Plan locks below, #111).

## Plan locks

- Plan writes are locked, atomic and historical (20260924*, `docs/decisions.md`
  2026-09-24). Every plan mutation from the PWA (patch, section, reorder,
  delete, day-order swap) and MCP's whole-day replacement goes through a
  database function that locks the parent `planned_workouts` row first and
  lands or rolls back as one transaction. Starting a session takes the same
  lock. Once ANY session points at a day, that day's structure and
  prescriptions are locked for good, including after Finish or Discard:
  another phone may still hold sets for it in an offline outbox, so an ended or
  empty-looking session is not proof the day is unused. Once a set exists, the
  day's prescription list is immutable, which is what keeps `v_adherence` from
  rewriting history. `sessions.planned_workout_id` is immutable once set. Do not
  add a path that edits a plan row with bare PostgREST updates, and do not
  relax these triggers to make an edit "work"; edit a future day instead.
  The confirm decision is taken under a lock too (ST-191, #56). A function
  that changes a program's days on the user's behalf (the service role: the
  replacement, `repeat_planned_workout_atomic`, `write_program_atomic`'s phase
  append) takes the caller's `confirm_change`, locks the parent `programs` row
  BEFORE the day, re-reads `confirmed_at` there and refuses a confirmed
  program without the decision. A tool's own pre-check is a courtesy, not the
  gate: `update_planned_workout` once read `confirmed_at` at lookup, and an
  edit admitted against a draft could commit after a confirm and change a live
  calendar unapproved. A confirm is an UPDATE of the program row, whose lock
  conflicts with the edit's, so whichever commits second sees the other.
  `create_planned_workout_atomic` carries no decision, so its service-role
  branch cannot touch a confirmed program. An owner's own edit (the plan
  editor, `swap_planned_workout_order`, creating a day, their `mutations.*`
  wrappers; all require `auth.uid()` to be the owner) is its own approval.
  Lock order is program, then day, everywhere (`scripts/plan-confirm-race.test.mjs`).
  The phone's writes fit under it (ST-118): `log_set` takes its one
  prescription FOR KEY SHARE and no day; `skip_entries` takes the days in id
  order FOR KEY SHARE, then the prescriptions. A mutation that links a row to
  a prescription must lock it like this, not just look: a plain read misses a
  delete in flight, and the 23503 that follows is a final refusal.
  The confirm activates only what was reviewed (#111). `programs.revision`
  counts the changes made on the user's behalf: every function above that
  changes a program's days, rows or guardrail review (and
  `record_program_guardrail_review`) bumps it on the program row it locks;
  the replacement's program lock IS that bump, so two Claude edits to one
  program queue rather than run side by side. The confirm card reads the
  revision with the program, BEFORE the days, and its confirm is one UPDATE
  `... where confirmed_at is null and discarded_at is null and revision =
  <loaded>`: an edit that commits before it or while it waits leaves it zero
  rows, and the card reloads. Never compare in a separate read before the
  write (the card once did, and an edit landing in between was confirmed
  unseen). A new function that changes a draft on the user's behalf bumps
  the revision under its program lock; an owner-only edit that locks only the
  day must not (it would invert the lock order). MCP `confirm_program`
  carries no revision: the approval there is the chat summary
  (`docs/decisions.md`, 2026-12-09).
  Postgres refuses to discard a session that has sets (SQLSTATE 23514, which
  the outbox treats as a permanent rejection). A set that arrives from another
  device's outbox for a discarded, empty session restores that session before
  the append-only insert, under the same row lock, so the workout reappears in
  `v_live_sets` (`restore_session_for_late_set`). Clearing `discarded_at` here
  is deliberate: losing a real set is worse than resurrecting an empty session.

## Editing a program: update_planned_workout

- `update_planned_workout` edits ONE day of an existing program in place, and
  it is the correct tool for ANY change to a program that already exists:
  filling in an empty day, swapping an exercise, adding a superset, changing
  sets or loads. `upsert_program` writes a WHOLE program and refuses to touch a
  confirmed one, so it cannot edit at all — a model reaching for it to add a
  day can only write a SECOND program with the same name, which is exactly what
  left a real user with two live plans and four days on her calendar she never
  trained. Reserve `upsert_program` for a genuinely new program. The unit is
  the DAY, and its prescriptions are replaced entirely: order, supersets,
  sections and ramps are all adjacency between rows, so a per-row patch would
  let a caller tear a superset in half without ever naming it. An empty list is
  legal, because the wholesale rewrite could not restate a day with no
  prescriptions and silently dropped every empty day it touched. Since
  20260924 the replacement is one owner-scoped database function
  (`replace_planned_workout_prescriptions`), so it lands or rolls back whole.
  A day any session references is refused, matching the triggers that guard
  the same thing in Postgres (see the plan-lock rule below). Editing a day of a
  CONFIRMED program takes `confirm_change=true` after approval in chat and is
  live the moment it lands; there is no confirm step after it. The decision is
  passed into the replacement and checked there under the program lock (Plan
  locks above), so a program confirmed after the tool looked it up still
  needs it, and the result reports the state the edit landed in.

## Unresolved %TM and the other plan-writing doors

- A `load_pct_tm` prescription with NO current training max is WRITTEN, not
  refused (since 2026-09-05; `resolveTrainingMaxes` returns
  `{tms, unresolved_pct, note}` and every plan-writing tool reports
  `unresolved_pct`). The refusal was right for a %TM program someone trains
  tomorrow and wrong for a FIRST session, which is the calibration the TM would
  come from: a real coach wrote "60-75% of 1RM", the tool said no, and the model
  put the percentage in `prescriptions.notes` as prose with the load empty, so
  the 130 lb x 5 the session then produced had nothing to become.
  `v_resolved_prescriptions` yields a null load for these and both Today and
  the session screen already say "no TM set" beside the percentage. The
  post-session review proposes the TM; nothing invents one. `prescriptions.notes`
  is the coach's cue and only that — never parse commentary, a name, a date or
  an unresolved percentage. The third plan-writing door is
  `repeat_planned_workout`: same program, `day_index` max+1, last time's
  working loads by the ramp-preserving rule the app's saved-workout apply uses,
  entries in the order actually performed with ramps and sections kept whole,
  instruction-like set notes RETURNED as `notes_to_consider` and never copied.
  `find_similar_days` (Jaccard >= 0.6 over exercise ids) is called before
  `upsert_program` so the same screenshot does not become a second program.

## Day state: DONE

- A planned day is DONE only when its session has `ended_at`. An open session
  must never mark its day done — that showed RESUME and "Start again" at
  once and let an abandoned start count as training.

## Day state: DRAFT

- `v_plan_workouts` carries `exercise_count`, and a planned day with zero is a
  DRAFT, not a MISSED workout. "Plan a workout" creates the dated day and then
  opens its editor, so abandoning it there leaves a real, dated, empty day that
  accused someone of skipping a session nobody ever programmed. DRAFT sits
  ahead of every date check and behind DONE and SKIPPED: what actually happened
  outranks emptiness, but nothing that never existed should read as something
  you failed to do. The count rides on the row because Today loads prescriptions
  lazily and otherwise has no idea what any other cell in the week strip holds.

## Structure is adjacency

- Planned days have STRUCTURE beyond a flat list, and all of it is expressed
  as adjacency rather than as new tables. Consecutive prescriptions naming the
  same exercise are a RAMP; `superset_group` (1=A…4=D) pairs exercises to
  alternate; `section` is a heading ("Activations", "Abs") that consecutive
  rows share. A fourth way to say "these rows belong together" needs a
  decision entry, not a table. The unit of grouping and of reordering is the
  ENTRY (a ramp, a superset), never one row — moving or sectioning a single
  row tears those apart, which is a bug class this repo has already had.

## Weekly summary: two counts, never a ratio

- `v_weekly_summary` reports `planned_days` and `planned_days_done` as two
  counts and must never be divided into an adherence percentage, in SQL, in a
  tool, or in the UI. A week nobody planned has no adherence, and a ratio
  renders that as zero, which reads as total failure rather than as nothing
  having been asked. Draft days are not counted as owed at all.

## Templates

- A TEMPLATE is a planned day with no date (`is_template`), not a table. It
  can never carry a `scheduled_date` (checked), and every plan read goes
  through `v_plan_workouts`, which drops templates AND days whose program is
  discarded. Filter there, never at the call site: a filter you have to
  remember is one someone will forget.

## Training plans and phases

- `training_plans` / `plan_phases` (20260905060000) are the STRATEGY above
  programs: an objective over months in dated, ordered phases, each with a
  focus and a progression rule. Not goals (measured against sets), not memory
  (facts about the body); a decision about time. One live plan per user is a
  partial unique index on `superseded_at is null`; a revision is a NEW row and
  the old one is superseded, never deleted — neither table has a delete
  policy. Lands unconfirmed like programs. Phases may not share a day, enforced
  by an AFTER ROW trigger rather than the exclusion constraint it stands in for,
  because PGlite (the validation path) has no `btree_gist`. That trigger and
  the one-lead rule read other rows, so `plan_phases_lock_plan` locks the plan
  row first (20261222200000, ST-54): without it two owner writes at once each
  miss the other and both pass.
  An owner's UPDATE of phases takes the `training_plan:` athlete lock before any
  row (`plan_phases_writer_lock`, 20261222800100, #257), as replacing or
  confirming a plan does: athlete, phases, plan.
  A phase lies inside its plan's dates, a plan is
  not pulled in past its phases, and a superseded plan and its phases never
  change, for any role (20261222700200, ST-62); a phase already outside keeps
  every edit that does not touch its dates. `programs.phase_id`
  files a program under a phase, and `upsert_program` with a `phase_id` ADDS
  days to that phase's live program instead of minting one per screenshot (a
  confirmed one takes `confirm_change=true`, like editing a day). Replacing a
  CONFIRMED plan takes `confirm_change=true` too: `set_training_plan`
  supersedes the live plan the moment it is called, before the new one is
  confirmed, so without the gate one speculative call could take a lifter's strategy
  off the app. Written from MCP clients other than the coach (Claude Desktop,
  claude.ai, ChatGPT): `set_training_plan` and `confirm_training_plan` are OFF
  for the in-app coach at the connector. The coach READS the plan every turn
  through the context block's PLAN line (objective, current phase's focus,
  progression and id, next phase) and must fit each day it writes to the
  current phase, questioning a request that contradicts it. Strategy is set at
  a desk with time to think; tactics are set between sets. A phase change the
  coach proposes (`propose_phase_change`, an unconfirmed `phase_transitions`
  row) is capped like the other coach proposals: at most 6 wait per athlete
  against the live plan (`cap_open_proposals()`, #116). It freezes the gate
  evaluation of the phase it leaves, cites the ids it rests on and stores how
  it was made (#189; `coach-and-mcp.md` § Coach: proposal provenance).

## Block review evidence

`block_review_evidence` reads one run of a phase, or a window of at most 112
days, to the exact local day. It computes on read, applies nothing, names every
gap in `missing`, and gives no ratio. An unrated set is never easy; a withheld run
is counted, never measured. An `extend` stays in its run.

`block_reviews` freezes that document with the coach's explanation. Only
`file_block_review` writes one: it builds the evidence itself and refuses if it is
not what the coach read. A review applies nothing and is never confirmed; it names
proposals already waiting. The athlete reads or dismisses it, at most two wait
unread, and nothing edits or deletes one. (Decisions 2026-12-25; validate-db ST-52.)

`exercise_cost_labels` says what an exercise costs one athlete: local, systemic and
eccentric, each low, moderate or high, null meaning not said. It is words for a
conversation. No SQL, tool or screen turns one into a load, a recovery time, a
score or an order. A coach row is a proposal no read shows until the athlete
confirms it; a new label replaces the live one and nothing is deleted.

## One lead per block

- Phases of one plan that share a day are one BLOCK (a block runs one
  strength and one running phase concurrently), and a block has one lead.
  A phase's lead is its EFFECTIVE lead, `coalesce(block_lead,
  training_plans.lead)` (a draft: `season_proposals.lead`), and two different
  effective leads on phases that share a day are refused (#199,
  20261209130000; effective since 20261209230000, owner decision 2026-12-09)
  with 23P01, the SQLSTATE of the exclusion constraint the rule stands in for
  (PGlite has no `btree_gist`, as with the overlap rule). An unset
  `block_lead` takes the season's lead, so it conflicts beside a phase naming
  another; a phase with neither has no lead and never conflicts. The first
  version compared only non-null `block_lead`s, which let a named strength
  lead sit beside an unset running phase in an endurance season: two leads
  in one block. The approved frames read such a block as balanced (decision
  8, 2026-12-09); the server now refuses to create one, so the app explains
  it only for rows written before the rule.
- The rule lives once, in `block_lead_conflict(phases, season_lead)` (the
  one-argument form is dropped). The draft guard refuses a coach draft when
  it is written (`propose_season`, which also checks first and names the
  phases); `confirm_season_proposal` refuses an older draft under its plan
  lock before writing anything; the `plan_phases_one_lead_per_block` trigger
  covers every other path, the owner's RLS insert and update included; and
  `training_plans_one_lead_per_block` refuses a change of the season's lead
  that would give a phase inheriting it a second lead in its block.
  `set_training_plan` writes no `block_lead`, so its phases all inherit one
  lead. Phase transitions are not checked: a confirmed extend that leaves one
  block's strength phase beside the next block's running phase is the
  athlete's real state, and the balanced reading is the honest one.
- New writes only. Rows from before the rule are counted by the migration,
  listed by `CONFLICTING_PHASES_SQL` / `CONFLICTING_DRAFTS_SQL` in
  `scripts/validate-db.mjs` (on effective leads, `inherited` marking a pair
  that conflicts only through the season's lead), never rewritten, and stay
  editable in every column the rule does not read (the phase trigger fires on
  plan, dates and lead; the plan trigger on the plan's lead).
