# AGENTS.md

The shared rules for every coding agent here (Codex, Claude Code, Copilot CLI and cloud agent).
`CLAUDE.md` and `.github/copilot-instructions.md` import it and add only tool-specific notes. Read
all of it before editing. Each rule has caused a production bug once; its reasoning and incident
history are behind its pointer (`docs/rules/`, `docs/decisions.md`). Read that before relaxing,
rewording or working around a rule.

Strength log + Claude programming layer; multi-user, public repo. A coached lifter logs sets on
their phone; Claude reads the log via MCP, analyzes progress and parses coach screenshots into
programming. The coach programs, Claude parses and proposes, the app captures.

## Current direction

- **What to work on next:** `docs/roadmaps/2026-12-08-forward-plan.md`, in order, with Linear ids
  (team Strength Tracker, ST). Docs index: `docs/README.md`.
- **Target design:** native iPhone and Mac apps, local-first
  (`docs/superpowers/specs/2026-12-06-native-local-first-design.md`), and an adaptive strength +
  running training engine (`docs/superpowers/specs/2026-12-06-adaptive-training-design.md`).
- **The PWA is frozen to fixes** until native reaches parity. Strength never waits on endurance
  work.

## Before you start: inventory work already in flight

The same redesign was once built twice in one day because nobody looked at the remote branches (full
story: `docs/rules/process.md`). At the start of every piece of work, before planning:

1. `git fetch --depth=1000 origin` (cloud clones are shallow; counts lie otherwise).
2. `node scripts/work-inventory.mjs --topic "<feature words>" --paths <files>`
3. Search plans and specs on every branch:
   ```bash
   git grep -il "<topic>" $(git for-each-ref --format='%(refname)' refs/remotes/origin) -- docs
   ```
4. If anything active matches, stop and tell the user. Never start a parallel copy; if two exist,
   compare (correctness first) and pick one base.
5. Name the branch `feat/|fix/|docs/|chore/<topic>` and put it in the header of the plan or spec you
   write.

Bug and audit work starts at `docs/roadmaps/issue-register.md` and its JSON evidence; reopen the
same ID with new evidence rather than filing a duplicate. The register is the evidence record,
updated in the change that closes the Linear issue. Finishing includes cleanup: delete merged
branches and worktrees; tag an abandoned branch `archive/<branch>` before deleting it and close its
PR with what superseded it. Never commit `node_modules` or a symlink to an absolute path
(`.gitignore` says `node_modules` with no trailing slash on purpose).

## Layout

- `supabase/migrations/`: schema, RLS, views. Numbered SQL, append-only.
- `supabase/functions/`: Edge Functions (Deno): `mcp-server` (tools in `tools/`, shared code in
  `lib/`), `coach`, `push-alerts`, `endurance-sync`.
- `pwa/`: React + Vite PWA, offline-first, IndexedDB write queue.
- `scripts/`: seed generation, validation and dev utilities (Node).
- `vectors/`: shared test vectors for the native port.
- `docs/`: start at `docs/README.md`. `docs/decisions.md` logs every deviation from the original
  spec and why; `docs/deploy.md` is the release runbook. Plans and specs carry `status:` front
  matter; finished ones live in `docs/superpowers/archive/`.

## Hard rules

Format: the rule, then (→ rationale file § section; guarding test or check). "check" means
`scripts/check-invariants.mjs`; "validate-db" means `scripts/validate-db.mjs`.

### The training record (→ `docs/rules/record.md`)

- `sets`, `sessions`, `set_voids`, `set_notes` and `session_skips` are written only by the PWA. No
  MCP tool or Edge Function writes them; the one exception is the coach's memory extraction stamping
  its read markers (`*memory_extracted_at`, claim columns). (§ Who writes; check.)
- `sets` is append-only: no update or delete path, enforced by RLS. A correction is a `set_voids`
  insert plus a new row at the SAME `set_index` and `performed_at` (`pwa/src/lib/corrections.ts`);
  `isNoopCorrection` normalises undefined to null. (§ Append-only sets; validate-db, check.)
- A correction's void is HELD behind its replacement in the outbox (insert first, never reorder).
  `repairDeadLoadSets` is the one export-gated exception to "a constraint violation is not
  retryable"; its proof is `scripts/rehearse-queue-repair.mjs`. (§ Held voids.)
- `session_skips` is append-only, written at Finish through the outbox, read back as context for the
  next session, never as a ratio. (§ Session skips.)
- `sessions`, `programs` and `planned_workouts` are soft-deleted (`discarded_at`); no delete policy
  except `pw_delete_template`, and RLS is the boundary, not the PWA. Prescriptions with logged sets
  refuse deletion by trigger. Postgres refuses to discard a session with sets (23514); a late set
  for a discarded empty session restores it (`restore_session_for_late_set`). (§ Soft delete; check,
  validate-db.)
- "Empty session" is a SERVER-confirmed zero. The overnight sweep may complete any open session but
  discard only this device's active one; a bootstrap that threw disables LOG rather than computing
  `set_index` 0. (§ Empty session.)
- `prescriptions.tracking` is reps, done or time; all three write a real `sets` row (seconds in
  `duration_seconds`, never in `reps`). Never add a second completion record or a `tracking` filter
  to volume/e1RM views. (§ Tracking.)
- `sets.rpe` is optional and its nulls are permanent: nothing may require it, average over nulls, or
  read absence as easy. Scale in `pwa/src/lib/rpe.ts`. (§ RPE.)
- Bodyweight has two homes (`sessions.bodyweight_kg`, `bodyweight_log`) and one read,
  `v_bodyweight`. `bodyweight_log` alone has update/delete policies. (§ Bodyweight.)
- Notes have four non-interchangeable homes: `planned_workouts.notes` (coach, from a parse) vs
  `plan_note` (user's), `prescriptions.notes`, `set_notes`, `exercise_notes`. (§ Four homes for
  notes.)

### Loads and units (→ `docs/rules/loads.md`)

- Units are kg in the database everywhere; conversion is client-side.
- `load_kg` is ALWAYS the total system load (two 30 kg dumbbells = 60). `load_entry` records how it
  was entered; NULL means unknown, never "total". Session screen and plan editor resolve per-hand
  identically. (§ load_kg.)
- `load_kg`, `load_entry`, `entered_load`, `entered_unit` are derived ONLY by `buildSetLoad` in
  `pwa/src/lib/setLoad.ts`, byte-identical to `supabase/functions/mcp-server/lib/setLoad.ts`. Every
  queued set passes `isAcceptedAuthoredLoad`. (§ One derivation; `scripts/load-integrity.test.mjs`
  incl. byte-identity, `scripts/vectors-trigger.test.mjs`.)
- A shown load that feeds a write is never rounded below what was typed (`toTypedDisplay`: kg two
  decimals, lb one); the write path never rounds. (§ Typed loads.)
- `pwa/src/lib/displayLoad.ts` is the ONE formatter: every load, total, e1RM, volume, goal,
  bodyweight and plate total goes through `formatLoad`. Typed shows as typed; converted shows at
  most one decimal; other-unit plan loads are staged on the step grid with the source quoted. A new
  load surface needs a case in the decimals sweeps (`Session.focus.test.tsx`,
  `History.decimals.test.tsx`). (§ Display precision.)
- Load presentation is a closed set of six modes (`pwa/src/lib/loadStyle.ts` x `loadEntry.ts`); it
  changes entry and the plate calculator, never `load_kg`. No `base_kg` column anywhere. (§ Load
  presentation modes.)
- Any change to load entry, units or load/bodyweight display must pass the live load-sync harness
  (below) before release.

### Live workout screen (→ `docs/rules/live-session.md`)

- Version D invariants, each with a test named for it: LAST SET claims only receipt-proven state; a
  correction is an independent draft; supersets are logged member by member (round maths only in
  `lib/sessionFocus.ts`); the rest tone fires once per rest; one dock editor, one RestTimer API,
  role colour tokens, type at least 11 px, controls at least 44 px. (§ Version D.)
- Session-local choices (`sessionPrefs`: this session's unit and order) never sync and never become
  account prefs; `ExercisePref.loadUnit` is reserved. A live session is bound to its first owner;
  writes under a different live identity are refused. (§ Session-local choices.)

### Plans, programs and goals (→ `docs/rules/plans.md`)

- Planned tables are written by the PWA (owner RLS) and the MCP server (service role).
  Claude-written programs land unconfirmed and need a separate `confirm_program` after approval in
  chat; user-authored ones are confirmed on creation. (§ Who writes plans; § Claude-written
  programs.)
- Every plan mutation goes through a locking, atomic database function. Once any session points at a
  day, its structure and prescriptions are locked for good; `sessions.planned_workout_id` is
  immutable. Never bypass with bare PostgREST updates or relax the triggers. An edit on the user's
  behalf passes `confirm_change` into that function, which checks it under the program lock (program,
  then day). Each such change bumps `programs.revision` under that lock, and the app's draft confirm
  compares it in its own UPDATE, never in a read before. (§ Plan locks; validate-db,
  `scripts/plan-confirm-race.test.mjs`.)
- Structure is adjacency: a ramp (same exercise consecutively), `superset_group`, `section`. The
  unit of grouping and reordering is the ENTRY, never one row. Main work is the null section,
  rendered as a label in both the plan editor and the session screen. A fourth grouping mechanism
  needs a decision entry. (§ Structure; § Who writes plans.)
- `update_planned_workout` is the tool for ANY change to an existing program (whole-day replacement,
  empty list legal); `upsert_program` is only for a new one. `find_similar_days` runs before it. (§
  Editing a program.)
- A `load_pct_tm` prescription with no training max is written with a null load, never refused or
  turned into prose. `prescriptions.notes` is only the coach's cue. (§ Unresolved %TM.)
- A day is DONE only when its session has `ended_at`; a day with zero exercises is a DRAFT, never
  MISSED. (§ Day state.)
- `v_weekly_summary` reports two counts and must never be divided into an adherence ratio, in SQL, a
  tool or the UI. (§ Weekly summary; validate-db.)
- A template is a dateless planned day; every plan read goes through `v_plan_workouts`. (§
  Templates.)
- `goals` is written by MCP `set_goal` and the PWA's pin (an upsert that omits `target_date`);
  progress is only `v_goal_progress`; the exercise must be visible to the caller. (§ Goals.)
- `training_plans` / `plan_phases` are strategy above programs: one live plan per user, revisions
  supersede, nothing deleted; replacing a confirmed plan needs `confirm_change=true`. Phases that
  share a day are one block, with one effective lead, `coalesce(block_lead, training_plans.lead)`.
  (§ Training plans; § One lead per block; validate-db.)

### Database (→ `docs/rules/database.md`)

- Migrations are append-only once merged: add a new numbered file, never edit or delete one.
  (check.)
- Derived metrics (e1RM, volume, adherence, rest) live in `security_invoker` SQL views only, never
  stored, and set-derived views read `v_live_sets`, never `sets` (endurance: `v_live_activities`).
  `coach_observations.evidence`, a proposal's provenance and `adaptation_outcomes` (append-only,
  written by the check-back job) are frozen snapshots, never a current metric. (§ Derived metrics;
  validate-db.)
- No SECURITY DEFINER function in `public` is callable by `anon` or `authenticated`; widening the
  empty allowlist needs a decision entry. A view rewrite starts from `pg_get_viewdef`. (§ SECURITY
  DEFINER; validate-db DB-13.)
- A PostgREST bulk insert fills missing keys with NULL, not the default: row builders emit every
  defaulted column on every row. (§ Bulk inserts.)
- Native sync reads: every public table is in `sync.tables` (through `sync.register`) or
  `sync.never_sync`, decided in the migration that adds it. `sync.changes` holds keys, never row
  data, and the pull is SECURITY INVOKER: RLS is its only read boundary. A migration that changes a
  synced table's columns or registration ends with `sync.stream_changed(stream, repull, reason)`;
  after any database restore, run `sync.rebase`. (→
  `docs/superpowers/specs/2026-12-08-sync-pull-contract.md` §6, §9; validate-db,
  `scripts/sync-pull.test.mjs`.)
- A migration needing an extension PGlite lacks is guarded via `pg_available_extensions`, not
  forked. Secrets come from Vault at run time, never a migration literal. Prompt delivery is
  `pg_cron` -> `push-alerts` (`verify_jwt = false`, `/sweep` checks `x-sweep-secret`); alert kinds
  and notification tags are per kind. (§ Guarded extensions.)

### Exercise library (→ `docs/rules/exercises.md`)

- `source` is closed: free-exercise-db, curated, edited, custom. Only 'custom' is private; branch on
  `= 'custom'`. Ownership lives only in `exercise_owners`; `exercises` never gains a per-viewer
  column (sole carve-out: `updated_at`/`updated_by`, an audit trail nothing branches on). Every MCP
  read of `exercises` scopes by owner (`requireExercise`). `delete_exercise` removes only
  unreferenced custom rows. Every insert/update policy on a table referencing `exercises` requires
  the exercise visible to the writer; the FK alone is an oracle. (§ Library sources; validate-db.)
- `exercises.name` is untrusted cross-user input: 80 characters, single-line, no control or
  invisible characters. `images` holds upstream paths, never URLs. (§ Library sources; § Images.)

### Offline, identity and device state (→ `docs/rules/offline.md`)

- All client writes carry client-generated UUIDs; replay is idempotent (`on conflict do nothing`).
  (§ Idempotent client writes.)
- Every queued write carries its user id; the flusher HOLDS another user's or an unknown identity's
  items, never drops or replays them. (§ Queued writes.)
- A 401 whose refresh threw stays retryable; a null session with a retryable error is not a sign-out
  (`persistedSession.ts` is identity, never authorization). (§ A 401; § Null session.)
- A cached read distinguishes "no answer" (offline) from "answered no" (reported, shown as couldn't
  refresh); `throwIf` keeps the code. The device cache belongs to one user via a localStorage
  marker. (§ Cached reads; § Device cache.)
- Calendar days are per user (`app_tz(user_id)` of the row); the PWA's day must keep up with the
  clock (`useLocalToday`). (§ Calendar days.)
- App updates never lose device data: IndexedDB versions are additive, the service worker is
  `registerType: "prompt"` and applies only when no session is open; `navigator.storage.persist()`
  at startup. (§ App updates; § Persistent storage.)
- The queue is visible (`OutboxSheet`); `classify()` and `deadKind()` answer different questions and
  stay separate. Sign-out copy matches what sign-out does. (§ Visible queue; § Sign-out copy.)
- Settings are device-local, with two synced exceptions: per-exercise `ExercisePref` through
  `exercise_prefs` (outbox, last-write-wins, presentation only), and the athlete's `fuel_presets`
  (fixed rows, retired never deleted). (§ Settings.)

### MCP server and coach (→ `docs/rules/coach-and-mcp.md`)

- The MCP server runs as the service role with no `auth.uid()`: the token IS the identity, every
  tool filters and stamps `db.ownerId`, and the `Db` handle is built per request, never cached at
  module scope. OAuth tokens must carry `client_id`. (§ MCP identity.)
- The in-app coach uses the existing MCP server as its tool surface through a reviewed allowlist
  at the connector (`supabase/functions/coach/lib/disabledTools.ts`): a new tool stays off for it
  until listed there with a reason. `delete_program`, `delete_exercise`, `update_exercise`,
  `set_training_plan`, `confirm_training_plan`, `confirm_program`, `forget` and `update_memory`
  stay OFF, and destructive/shared-row tools also refuse ephemeral tokens in code. (§ Coach:
  disabled tools.)
- The coach mints a short-lived token per turn and revokes it in `finally`. Quota is reserved before
  any tokens are spent; `record()` errors are read and reported; a turn is recorded against its
  client `turn_id` whether or not the client still listens (malformed 400, reused 409, oversized
  413). Model output renders to elements, never `dangerouslySetInnerHTML`; uploads are JSON-encoded.
  (§ Coach: turns; § Coach: uploads.)
- `coach_usage` stores prompt and response text unless `COACH_LOG_CONTENT=off`. The
  memory-extraction pass runs after `record()` and before the stream closes, never fails the turn,
  and bills its own `kind = 'extraction'` row (the daily message cap counts only `'turn'`). (§
  Coach: coach_usage; § Coach: memory extraction.)
- Coach access is two gates: `COACH_ALLOWED_USERS` (unset means 503) and `coach_access` (no row
  means on; a failed read is 503, never 403). (§ Who gets the in-app coach.)
- `coach_memory` reaches the coach through the per-turn context block; a Haiku pass after the turn
  writes it from the lifter's message only. The context block carries this week as names only. (§
  coach_memory; § Context block.)
- `resolve_exercises` wraps `search_exercises`' matcher; never a second matcher. (§
  resolve_exercises.)

### Endurance and wellbeing (→ `docs/rules/endurance-and-wellbeing.md`)

- `activities` are written by neither the PWA nor MCP but by the sync; the endurance half may never
  become a dependency of the strength half. Reads go through `v_live_activities`.
  `ascent_m`/`descent_m` NULL means unknown, never flat. Duplicate matching lives in SQL.
  `integration_credentials` is service-role only. (§ Activities.)
- Subjective capture is three cadences in three tables; every item optional, every rolling mean
  carries its count, no composite readiness score ever. Coach-proposed injury episodes stay
  invisible until the athlete confirms. Custom readiness items may never gate a rule. OSTRC is
  scored per instrument version and escalates on persistence; red flags are separate booleans. Cycle
  data is opt-in, never inferred, never gates a rule. (§ Subjective capture.)
- REDs screening answers are opt-in yes/no items, never scored, written only from the athlete's
  session, read only through `v_screening_answers` and, for the coach, `coach_safety`; withdrawal
  stamps `withdrawn_at`, and only the owner may then delete a withdrawn set (its one delete
  policy). (§ REDs screening; validate-db, check.)
- Activity annotations, gear, race debriefs and running anchors (`zone_sets`) are the athlete's own
  tables, never columns on `activities`; a coach or engine row is a proposal hidden from fact views
  until the athlete confirms it (no tool can), and a revision supersedes. `v_weekly_continuity` is
  counts per week, never a ratio. (§ Annotations, gear, continuity and debriefs; § Running
  intensity; validate-db.)

## Security boundaries

- The MCP server bypasses RLS: a missed `db.ownerId` filter is a cross-user data leak, not a crash.
- The PWA is not a trust boundary; Postgres RLS and triggers are. Any invariant that matters is
  enforced there (`docs/security.md`).
- Text one user writes that another user's coach reads (`exercises.name`) is untrusted input; do not
  relax its constraints.
- Secrets live in GitHub Actions secrets, Supabase Vault or gitignored `.env` files, never in a
  migration, committed config or example. Tests point at closed ports and fixtures, never real
  credentials.

Not to be changed casually (security or data-loss decisions, reasons in `docs/rules/process.md`):
RLS policies (above all removed DELETE policies), the coach's tool allowlist, CI and deploy workflow
ordering and flags (read their inline comments first).

## Working rules

- **Scope:** build what was asked. No unrelated refactors or renames; incidental findings go to
  "Delegating" below.
- **Testing:** cover every change with the commands for the area it touches; add or update tests
  with behaviour changes; never leave a red test.
- **Secrets:** never read, print, commit or hardcode a real one; use placeholders; if a command
  needs one you lack, say so.
- **Dependencies:** prefer existing tooling; update the lockfile with the manifest.
- **Migrations:** new numbered file; run `node scripts/validate-db.mjs` and `node
  scripts/check-selects.mjs` after any schema change.
- **Generated files:** `supabase/seed/exercises.generated.sql` and the PWA build output are
  generated; change the generator.
- **Destructive operations:** no hard deletes of user data, dropped columns still read, force-pushes
  or history rewrites without an explicit ask.
- **Conventions:** TypeScript strict; small swappable modules; never swallow errors (PWA reports via
  `pwa/src/lib/errors.ts`); one stylesheet, `pwa/src/styles.css`, with the theme boundary at the
  token layer, light and dark in one token block, no colour literals in components; text clears WCAG
  AA in both themes (`styles.contrast.test.ts`, `styles.palette.test.ts`); `pwa/src/lib/theme.ts`
  and the inline script in `pwa/index.html` share the settings storage key; fonts self-hosted
  (`pwa/public/fonts`), never a webfont import. (→ `docs/rules/conventions.md`.)

## Operations

- **CI is unreliable** (dropped push events, Actions billing). Run the local commands below; a green
  or missing CI run is not evidence on its own.
- **Deploys:** two paths run on every push to `main`, whichever is first: the Supabase GitHub
  integration (migrations and the `supabase/config.toml` functions, no checks) and
  `.github/workflows/deploy.yml` (backend checks, then `db push`, all four Edge Functions, then the
  PWA; Supabase CLI pinned 3.5.0, which needs `db push --remote` and `--yes` on every hosted
  change). Pushing `main` deploys to production: work on a branch and open a PR. Runbook:
  `docs/deploy.md`.
- **Node 22** (`.nvmrc`) for the PWA tests and scripts.

## Commands

```bash
node scripts/work-inventory.mjs --topic "<feature>" --paths <files>  # before any work
supabase start && supabase db reset                 # local stack (needs Docker)
supabase functions serve mcp-server --env-file supabase/functions/.env
cd pwa && npm install && npm run dev
cd pwa && npm run typecheck   # tsc -b --force; `tsc --noEmit` checks nothing here
node scripts/build-exercise-seed.mjs                # regenerate the exercise seed
node scripts/issue-mcp-token.mjs --user <uuid> --label "Who · which client"
```

### Tests, by area

`.github/workflows/ci.yml` is the source of truth; these are its commands. Native packages:
`.github/workflows/swift.yml` (macOS, only when `native/`, `vectors/` or a vectored module changes).

```bash
# database, migrations, RLS, views (PGlite, no Docker)
node --test scripts/build-exercise-seed.test.mjs
node scripts/build-exercise-seed.mjs
npm --prefix scripts ci
node scripts/validate-db.mjs
node scripts/check-selects.mjs
npm --prefix scripts/coach-eval ci && node --test scripts/coach-eval/stack.test.mjs scripts/coach-eval/fetch-turns.test.mjs
node --test scripts/view-perf.test.mjs scripts/advisor-lints.test.mjs
node --test scripts/sync-pull.test.mjs   # on its own: beside view-perf it skews the timed budgets
node --test scripts/release-ledger.test.mjs scripts/strength-mcp-relay.test.mjs scripts/strength-tunnel-config.test.mjs scripts/strength-tunnel-supervisor.test.mjs scripts/check-pwa-env.test.mjs scripts/check-deploy-contract.test.mjs scripts/work-inventory.test.mjs scripts/load-integrity.test.mjs scripts/rehearse-queue-repair.test.mjs scripts/vectors-trigger.test.mjs scripts/guardrail-vectors.test.mjs scripts/check-invariants.test.mjs scripts/garmin-workouts/fit-workout.test.mjs scripts/garmin-workouts/deliver.test.mjs scripts/garmin-workouts/fit-course.test.mjs scripts/garmin-workouts/maps.test.mjs
node --test scripts/plan-confirm-race.test.mjs   # throwaway Postgres (initdb, pg_ctl); skips locally without them
node scripts/check-release-ledger.mjs
node --test scripts/export/personal-export.test.mjs scripts/backup/backup.test.mjs
node scripts/check-invariants.mjs --base origin/main

# edge functions and the Mac Garmin pull (Deno)
cd supabase/functions/mcp-server && deno check index.ts && deno test --allow-env --allow-net
cd supabase/functions/coach && deno check index.ts && deno test --allow-env
cd supabase/functions/push-alerts && deno check index.ts && deno test --allow-env
cd supabase/functions/endurance-sync && deno check index.ts && deno test --allow-env --allow-read
cd scripts/garmin-mac && deno check --config ../../supabase/functions/endurance-sync/deno.json pull.ts && deno test --allow-read --allow-write --allow-run --allow-sys=hostname lock.test.ts

# pwa (Node 22)
cd pwa && npm ci && npm run build && npm test -- --run

# native packages (macOS, Xcode; retries only the TestingMacros flake)
native/scripts/swift-test.sh native/StrengthCore
native/scripts/swift-test.sh native/StrengthUI
```

`LOAD_PROPERTY_CASES=20000 node --test scripts/load-integrity.test.mjs` runs a longer load-integrity
pass. Run the tests for what you touched; run the whole matrix for cross-cutting changes (schema,
shared `lib/`, CI).

Pre-release gate, not CI (Chromium, about 12 minutes), required before a release or any change to
load entry, units or load/bodyweight display; it must exit 0 with no `--allow` flags
(`docs/live-load-sync-e2e.md`):

```bash
npm --prefix pwa ci && npm --prefix scripts ci && (cd pwa && npx playwright install chromium)
node pwa/e2e/live-load-sync.mjs --label release --out /tmp/live-e2e
```

## Delegating incidental work

Stay on the task. If you find a separate problem (bug, missing test, debt, doc gap) that the task
does not need:

1. **If it blocks the task**, fix the minimum and mention it in your summary.
2. **Otherwise open a GitHub issue** with: Problem (paths and lines), Desired behavior, Relevant
   context (files, invariants, links into this file or `docs/decisions.md`), Acceptance criteria,
   Constraints (what it must not break), Verification steps (exact commands from "Tests, by area").
3. **Label it `copilot-ready`** only if it qualifies; otherwise leave it for a human to triage.

`copilot-ready` means all of: unambiguous (one reasonable reading of "done"); bounded (a small,
identifiable set of files); objectively verifiable (a test, typecheck or lint confirms it); low
blast radius (cannot affect other users' data, security boundaries or production in a
hard-to-reverse way); needs no product or architecture decision.

Never `copilot-ready`: security-sensitive changes (RLS, MCP auth, tokens, identity resolution);
schema redesigns or migrations that change existing data shapes; major multi-module refactors;
ambiguous product/UX behaviour; any destructive operation (deletes, drops, history rewrites,
revoking access).
