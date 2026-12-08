# C: database layer audit (supabase/migrations, origin/main d8fb384)

Scope: 119 migrations, 59 since 20261001, 37 since 20261206. Read-only. Probes in `/private/tmp/claude-501/s/903824251642/scratchpad/audit/probes/` (PGlite, migrations replayed unmodified, harness grants as validate-db).

Register check: `docs/roadmaps/issue-register.json` has `as_of: 2026-10-03`, so nothing from the December work is registered. Nearest prior items are cited per finding.

## Result of `node scripts/validate-db.mjs`

Exit 0, "all checks passed", 434 `ok` lines, no FAIL. Output kept at `probes/validate.out`.

## Findings

### C-1 Sets, prescriptions, training maxes and exercise notes accept another user's private (custom) exercise id

- Severity: medium (cross-user integrity and a small disclosure; needs a hostile signed-in account and a guessable slug; open sign-up). Confidence: high for the DB behaviour, medium for the name disclosure.
- Location: RLS insert policies `sets_insert`, `tm_insert`, `rx_insert`, `exercise_notes_insert`, `session_skips_insert` (only pin `user_id`), and `mutations.log_set_v1` (`supabase/migrations/20261207070100_record_mutations.sql`, the `insert into public.sets` after a session/prescription check, no exercise visibility check). Compare `goals`, `exercise_prefs`, `events`, `adaptation_proposals` policies, which do check `exists (select 1 from exercises e where e.id = ...)` under RLS.
- Failure mode: the FK `sets.exercise_id -> exercises(id)` is checked as table owner, so RLS visibility is bypassed. Custom exercise ids are slugs derived from the name (`manage_exercises.ts:170`), so they are guessable.
- Consequences: (1) existence oracle: inserting with a guessed slug succeeds if the victim has it, 23503 if not (BE-033 shows the project already treats custom-slug existence as sensitive). (2) The victim cannot delete their exercise: `delete from exercises` fails 23503 on the attacker's referencing row. (3) The attacker's own sets now name the victim's exercise; `mcp-server/tools/get_recent_sessions.ts:186` and `lib/lastTime.ts:270` read `exercises(id,name)` through the service-role client with no owner filter, so the attacker's coach context receives the victim's private exercise name (inference from code, not run).
- Evidence (probe `p1.mjs`, `p2.mjs`): as U1, `apply_mutation(log_set, exercise_id='u2_secret')` returned `accepted`; direct inserts into `sets`, `training_maxes`, `prescriptions`, `exercise_notes` returned success; `exercise_prefs` correctly returned 42501; U1 `select from exercises where id='u2_secret'` returned 0 rows; service-role delete of the exercise failed `23503 ... training_maxes_exercise_id_fkey`.
- Registered: no. Related: BE-033 (slug collision disclosure, completed), 20261001010000 (goals/prefs visibility, same rule applied to two tables only).
- Verification: `node probes/p2.mjs`. Fix shape is a visibility check in a `before insert` trigger or policy on the five tables plus `log_set_v1`, same as `exercise_prefs`.

### C-2 After M5, a missing `app_mutator` grant becomes a permanent, ledgered rejection

- Severity: medium (latent today, data-loss class once M5 lands; likelihood is real given 60 PRs by parallel agents adding triggers and tables). Confidence: high (probed).
- Location: `mutations.is_server_fault` (`20261207070000_mutation_args_hash.sql`) excludes SQLSTATE 42501 ("the policy judging the caller"), but "permission denied for table X" is also 42501. `mutations.apply` then writes the rejection to `client_mutations` and replays it forever.
- Today it is masked: `app_mutator` inherits `authenticated`, which still holds direct write grants. After the M5 revoke, any mutation path that touches a table `app_mutator` lacks a direct grant on (a new trigger reading a new table, a new column-level use) is cached as `rejected/42501` for that mutation id.
- Evidence (probe `p4.mjs`): with `authenticated` and `app_mutator` both stripped of insert on `set_voids`, `void_set` returned `rejected 42501 "permission denied for table set_voids"`. After re-granting, the same mutation id returned the same rejection with `replayed: true`. The decisions doc says a bug-caused rejection needs an operator migration to clear.
- The M5-readiness test in `scripts/validate-db.mjs:7447` covers only the happy path of the 20 mutations and only revokes insert/update/delete, so a trigger-read grant added by a later PR is caught only if that path is in the list.
- Registered: no. Related: ST-88 M5, ST-118.
- Fix shape: treat 42501 with message prefix `permission denied` as a server fault (retry, not ledgered); keep RLS "new row violates row-level security" as final.

### C-3 `view-perf` dataset has no rows for any December table, so the new views are timed on empty tables

- Severity: medium-low (the ST-107 regression class could recur unseen). Confidence: high on the gap, inference on impact.
- Location: `scripts/view-perf.mjs` seed (`grep "insert into"`) inserts into activities but not `activity_laps`, `activity_streams`, `wellness_daily`, `events`, `disruptions`, `adaptation_proposals`, `activity_annotations`, `gear`, `race_debriefs`, `weekly_minimums`, `phase_transitions`, `guardrail_overrides`, `season_proposals`. Affected views include `v_race_lap_splits`, `v_weekly_continuity`, `v_gear_mileage`, `v_race_debriefs`, `v_phase_state`, listening views, and the guardrail functions.
- My own probe (`perf1.mjs`, 700 activities, 1000 wellness days, 9k laps, one user plus noise) timed all 58 views: all under 110 ms after `analyze`. Without `analyze`, `v_endurance_session_load`, `v_training_gaps`, `v_weekly_session_load` took about 3.2 s (nested loop from `v_activity_model_eligibility`'s `m.id = c.id OR m.duplicate_of = c.id` join with no statistics). With `analyze`: 18 ms. In production autovacuum normally supplies stats, but right after a Garmin backfill (a bulk insert) the plan can flip until autoanalyze runs. Inference.
- Registered: no. Related: ST-107.

### C-4 Low: stranded or endless-retry paths for idempotent deletes and voids

- Severity: low. Confidence: medium (read from code and comments; PWA outbox behaviour not run).
- `delete_bodyweight_v1`, `edit_bodyweight_v1`, `void_set_v1` raise `MRTRY parent_missing` when the row is not found. A delete of a weigh-in already deleted on the other device (or never landed) is never accepted, so it cannot reach a terminal state. The code comments say the PWA turns it into a dead "blocked" item needing manual Retry. A duplicate delete or void under a new mutation id should be `created:false`/accepted.
- Location: `20261207070100_record_mutations.sql` (`delete_bodyweight_v1`, `void_set_v1`).

### C-5 Low: concurrent confirmed race debriefs for one event: second writer gets 23505, not a supersede

- Severity: low. Confidence: medium (concurrency reasoned from code; PGlite is single-connection so not run).
- `guard_race_debrief` has no athlete advisory lock, unlike `guard_activity_annotation` which added one for the same shape. Two devices confirming concurrently: each trigger's supersede `update` misses the other's uncommitted row, then `idx_race_debriefs_live` fails the second insert with unique_violation. Failing is safe (no two live rows), but a constraint violation is "not retryable" in the outbox taxonomy, so a queued debrief write would die. Applies only if debriefs go through the outbox.
- Location: `20261207100200_race_debriefs.sql`.

### C-6 Low: `client_mutations` has no retention

- Severity: low. One row per set/mutation per user, forever, with `result` and `client` jsonb. The spec mentions a 30-day stream but nothing purges. Index `(user_id, created_at desc)` keeps reads fast; growth is roughly 10k rows per active user-year. Confidence: high.

### C-7 Low: `v_activity_model_eligibility` counts discarded duplicate copies

- `bool_and(origin_model_eligible(...))` runs over `activities m` joined without `m.discarded_at is null`, so a duplicate copy the athlete discarded still marks the canonical activity not model-eligible. Possibly intended (conservative). Confidence: medium. Location: `20261207080200_listening_origin_eligibility.sql`.

## Migration-order hazard (task 4)

- No timestamp collisions among 119 files.
- Merge-order (first-parent) vs filename order differs for the December work: #45 (04xxxx) merged before #46 (01xxxx) and #49 (03xxxx); #58 (05xxxx) before #51 (02xxxx); #72 (080200) after #75 (090000) and others.
- Probe `cmp.mjs` replayed all 119 migrations in per-merge arrival order (each PR as its own deploy, filename order within a PR) versus filename order, then diffed columns, constraints, indexes, policies, function bodies+ACLs, view definitions, triggers, grants and `mutation_versions`: zero differences, no failures. Both orders end in the identical schema.
- Policy semantics: replayed `20261207051000_rls_initplan_select_auth_uid.sql`, `054000`, `054100` against their predecessors; after normalising `(select auth.uid())`, zero policy changes (no dropped or weakened policy).
- No already-merged migration was edited in a later merge (first-parent touch count is 1 for every file since 20261002).
- Not checkable: data-dependent behaviour on production rows in arrival order (backfills in 020100, 020300, 095000, symptom_episodes confirm) because PGlite starts empty. I read the backfills: `020100` re-ranks and fills before it adds NOT NULL / canonical-sport checks, and `095000` carries owner sport corrections only onto rows whose sport is still the mapped value.

## Clean checks

- RLS enabled on every public table. RLS-on with zero policies (service-only) is exactly: ingest_devices, integration_credentials, integration_tokens, mcp_tokens, push_config, push_subscription_revocations, rest_alert_deliveries.
- Every INSERT policy pins `user_id = (select auth.uid())` (only `exercises_insert_custom` differs, pre-existing, claimed by trigger). Every owner SELECT policy filters on the row's `user_id`. The only `using (true)` reads are config tables: app_config, data_origin_policy, mutation_versions, valid_time_zones.
- No update/delete policy on sets, set_voids, session_skips, guardrail_overrides, weekly_minimums, phase_transitions, events, activity_annotations (update limited to confirm/dismiss/supersede by guard trigger), race_debriefs, season_proposals (update only via guard). New delete policy only on `athlete_constraints` (documented as preference).
- All new FKs to owner rows are composite `(id, user_id)`. Exception: `adaptation_proposals.disruption_id` is single-column but `guard_adaptation_proposal` checks owner. No FK lacks a covering index; every `user_id` table has a `user_id`-led index.
- Functions: SECURITY DEFINER in `public` all have pinned search_path and are not executable by anon/authenticated (only the vault/crypto/cron helpers and two history triggers). All invoker functions have a pinned search_path. No anon-executable volatile function. Overloads: only `app_tz`. Service-only functions (`write_program_atomic`, `repeat_planned_workout_atomic`, `record_program_guardrail_review`) are not executable by authenticated.
- `mutations` schema: all 16 `*_v1` and helpers owned by `app_mutator` (NOLOGIN, not superuser, no BYPASSRLS), `revoke from public`, not executable by anon/authenticated; only `mutations.apply` and `public.apply_mutation` are. Direct `authenticated` call of `mutations.log_set_v1` returned 42501; direct insert into `client_mutations` returned 42501.
- Ownership in mutations (probe `p1.mjs`, `p3.mjs`): start_session on another user's planned day returns `planned_workout_not_found`; every plan wrapper, `replace_planned_workout_prescriptions`, `create_planned_workout_atomic`, `confirm_season_proposal`, `guardrail_*` for another user return 42501 and write nothing. Replay of the same id returns `replayed:true`; same id with different args returns `mutation_id_reused`; unknown arg `user_id` returns `invalid_args`. Insert of another account's set id returns `set_id_taken` (UUID existence oracle only).
- Views: all 61 are `security_invoker`; no materialized views; only `v_live_sets` reads `sets`/`set_voids`; the views that read `activities` directly (model eligibility, annotations, debriefs, lap splits) do so only to resolve duplicate copies and join `v_live_activities` for the canonical row; only `v_coach_spend_clock` uses `auth.uid()`; no view uses `current_date` or a UTC day without `app_tz(row user_id)`. No composite score column.
- Guard triggers (`season_proposals`, `adaptation_proposals`, `disruptions`, `race_debriefs`, `activity_annotations`, `weekly_minimums`, `guardrail_overrides`) all refuse athlete-only acts when `auth.uid()` is null (service role cannot confirm for the athlete) and freeze content columns on update.
- The `mutations.apply` ledger insert and the mutation's writes are one transaction; error path rolls back to a savepoint before the rejection row; per-(user, mutation_id) advisory xact lock serialises concurrent deliveries.

## Not checked

- Production state, `supabase db push --include-all` behaviour against the real remote history, pg_cron/pg_net/Vault (guarded no-ops in PGlite).
- Real-concurrency behaviour (PGlite is one connection): lock ordering and deadlocks between `guard_*` triggers, annotation/supersede races, two-device `apply_mutation` races beyond the advisory lock logic.
- Guardrail rule arithmetic (`gr_*`, 1068 + 801 lines) and strength views numerics: I verified access control, grants and structure, not the clinical/training logic.
- Edge-function readers of these tables (other auditor); the PWA outbox's handling of `retry`/`parent_missing` (read only from migration comments).
- Hosted `authenticated` default table grants (Supabase gives ALL incl. TRUNCATE; not reachable through PostgREST, so not a finding).
