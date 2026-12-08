# Build plan

> **Historical** build log. Do not follow this document's phase numbers or
> "What's left" list. What to work on next is
> [`docs/roadmaps/2026-12-08-forward-plan.md`](roadmaps/2026-12-08-forward-plan.md);
> the docs index is [`docs/README.md`](README.md). (This banner used to point at
> [`2026-09-19-consolidated-roadmap.md`](roadmaps/2026-09-19-consolidated-roadmap.md),
> itself now historical; stop-release status lives in
> [`docs/roadmaps/release-ledger.md`](roadmaps/release-ledger.md).)

Status legend: [x] done, [~] in progress, [ ] not started.

## Phase 0: verify the spec (done)

- [x] Auth spike, by research instead of code. Result: static bearer via
      mcp-remote, OAuth not needed. See decisions.md.
- [x] Verify free-exercise-db (873 exercises, Unlicense, dist/exercises.json
      is live; NDJSON dist is not committed upstream, seed script transforms
      JSON itself).

## Phase 1: repo + database (done)

- [x] Git repo, folder structure, docs. Public on GitHub, CI green.
- [x] Migrations: schema, RLS (append-only via missing policies), views,
      app_config (timezone).
- [x] Seed script (`scripts/build-exercise-seed.mjs`) generating
      `supabase/seed/exercises.generated.sql` from upstream.
- [x] Supabase project created (us-west-1), migrations pushed, 873 exercises
      seeded, timezone set, owner user created.

## Phase 2: MCP server (deployed)

- [x] Edge function `mcp-server`: streamable HTTP, stateless per request.
- [x] Auth: constant-time bearer check against `MCP_SECRET`.
- [x] Read tools: search_exercises, get_lift_history, get_recent_sessions,
      get_goal_progress. Write tools: upsert_program (unconfirmed),
      confirm_program, set_training_max, set_goal.
- [x] Structured logging + MCP error results.
- [x] Deployed `--no-verify-jwt`, secrets set, mcp-remote entry added to
      Claude Desktop config (restart Claude Desktop to pick it up).
- [x] Later rounds added delete_program, add_exercise, update_exercise,
      delete_exercise: 12 tools. `upsert_program` now also carries
      `scheduled_date`, `superset_group` and `load_entry`.
- [x] Live smoke test: 401 unauthenticated, initialize, tools/list,
      search_exercises against seeded data.
- [ ] Conversational smoke test in Claude Desktop: set TMs, parse a coach
      screenshot, upsert + confirm a program, analyze the fake session
      (`scripts/fixtures/fake-session.sql`).

## Phase 3: PWA (built and hosted)

- [x] Vite + React + TS scaffold, PWA manifest, service worker.
- [x] Offline outbox: IndexedDB queue, client UUIDs, dead-lettering, replay
      on reconnect, sync status surfaced in UI.
- [x] Screens: Today, Set entry (steppers + number pad + rest strip + plate
      calculator), History (e1RM chart + weekly volume bars), End session.
- [x] Index-card redesign from the Claude Design prototype, verified in a
      live browser walkthrough.
- [x] Planning round: calendar week, plan editor, voids/discards, exercise
      library, supersets, per-set notes, open-session lifecycle.
- [x] Error tracking module (console + optional Sentry DSN).
- [x] Tests: 82 across outbox, units, e1rm, prefill, plates, Stepper,
      settings, data, format.
- [x] Hosting: every push to main publishes to GitHub Pages via the `deploy`
      workflow (the Supabase auth redirect allowlist is a dashboard step —
      see docs/setup.md).
- [ ] Email template with the OTP code needs custom SMTP or a paid plan
      (free tier restriction); until then sign in via the magic link, or
      paste the link into the installed app. Template is committed and
      config push is one command.

## Phase 3.5: adversarial review (done)

- [x] Five finder agents + verification pass over the whole repo; 20
      confirmed findings, all fixed (see decisions.md, review round entry).

## Phase 3.6: polish round (done)

Driven by five audit reports in `.audit/`. Owner decisions in `.audit/PLAN.md`.

- [x] A1 CSS foundation: theme.css folded into styles.css behind
      `@layer`, ink/type/spacing tokens, ~185 dead lines removed, WCAG AA
      contrast throughout, accent → #bd5410, Chivo self-hosted + precached.
- [x] A2 Correctness: DONE requires `ended_at`, discard-empty requires a
      server-confirmed zero, one Start gate, cache invalidation on finish,
      PDT chart labels, keyset-paginated `getLastActuals`.
- [x] A3 Settings: typed registry, versioned envelope + v0→v1 migration,
      inventories, per-exercise prefs, export, reset, outbox-aware sign out.
- [x] B1 Session screen: staged values, last-time reference, per-exercise
      rest and increments, per-side logging UI.
- [x] B2 Sheet primitive: `role="dialog"`, focus trap, ESC, scroll and
      keyboard inset; one shared exercise picker replacing three copies.
- [x] C1 Responsive + consolidation: breakpoints, row/button family
      collapse, touch targets, `min-width: 0` sweep. (Class-prefix rename
      declined after measuring — see the commit body for 018239b.)
- [x] C2 Features: training max UI, adherence readback, session duration,
      tonnage and bodyweight. (Prescription notes and export landed early, in
      A2/A3. PR detection not done.)
- [x] C3 Migration + docs: per-side `load_entry` on `sets` and
      `prescriptions` (migration `20260827160000_per_side_load.sql`,
      validated in PGlite), decisions.md, flows.md, CLAUDE.md, this plan.

## Phase 3.7: multi-user (done)

Migration `20260827180000_multi_user.sql` plus the client half. See
decisions.md for the reasoning and docs/setup.md for the runbook.

- [x] Per-user MCP identity: `mcp_tokens` (SHA-256 digests), per-request `Db`,
      `scripts/issue-mcp-token.mjs`. Legacy `MCP_SECRET`/`OWNER_USER_ID` still
      work so an existing client config survives the deploy.
- [x] Per-user timezone: `app_tz(user_id)`, views bucket by the row owner's
      zone, `app_config.tz` demoted to the deployment default.
- [x] Custom exercises are owned (`exercise_owners` + claim trigger); the
      seeded library stays shared. MCP reads scope by owner in code because
      the service role bypasses RLS.
- [x] Outbox items carry their owner; another user's writes are held, never
      replayed or dropped. Device cache is claimed per user and cleared on
      change.
- [x] Client interop: CORS + preflight, unauthenticated `/health`, `x-api-key`
      accepted, RFC 9110 `WWW-Authenticate` on 401, 503 (not 401) when the
      token store is unreachable. Pinned by `lib/protocol.test.ts`.
- [ ] OAuth authorization server, for clients that refuse static API keys.
      Deliberately not built — see decisions.md.

## Phase 3.8: in-app plan authoring (done)

Reverses the "in-app routine editor" non-goal — see decisions.md. No migration:
the RLS write policies for `programs` / `planned_workouts` / `prescriptions`
already existed.

- [x] Create a planned day from the calendar ("Plan this day" on an empty
      date, "Plan a workout" when there is no program at all). Dated by
      construction; creates the first program itself when none exists.
- [x] Adding an exercise opens its editor on the new row, so sets/reps/load
      are set in the same gesture rather than hunted for afterwards.
- [x] Reorder exercises within a day; rename a day.
- [x] Ramp rows are marked in the editor, so it agrees with Today's grouped
      rendering instead of silently disagreeing.
- [x] An undated day says it is off the calendar.

## Phase 4: first real use (happened 2026-09-01 to 09-03)

- [ ] Log training maxes via Claude (set_training_max).
- [x] Build a program through the coach chat, upsert + confirm. Note this was
      NOT the pasted-screenshot flow the spec imagined: the second user asked
      the in-app coach to design her days from scratch. Self-coached-with-Claude
      is a second persona the spec never named.
- [x] Log real gym sessions on the phone. Three complete sessions, 41 sets,
      every set linked to a prescription, zero voids.
- [ ] Review adherence output with Claude.

What that first real use exposed is audited in
[superpowers/archive/plans/2026-09-04-gaps-roadmap.md](superpowers/archive/plans/2026-09-04-gaps-roadmap.md)
and sequenced in
[superpowers/archive/plans/2026-09-04-sequenced-plan.md](superpowers/archive/plans/2026-09-04-sequenced-plan.md),
which is the plan of record. Highlights: dumbbell prescriptions prefill at half
(the plan editor never wrote `load_entry`), the coach clones a confirmed program
instead of editing it because `upsert_program` cannot touch one, and the rest
timer cannot get attention on a locked iPhone.

## Phase 5: measuring the coach

- [x] A replay eval for the coach (`scripts/coach-eval/`): real MCP server,
      real transcripts, end-state checks. Two drivers, one of which needs no
      API key.
- [x] Run 1, seven cases, subagent driver
      ([write-up](superpowers/archive/plans/2026-09-04-coach-eval-run1.md)). Settled
      that the program clone and the lost empty day are structural, and that
      the memory misses are the prompt rather than the model.
- [ ] Run 2, API driver, to verify the move to `opus-low` against `sonnet-low`.
      About $2. A verification, not a blocker.

## Phase 6: the 2026-09-06 round (shipped)

Two parallel rounds had forked; this merged them and deployed the result.

- [x] Merge: 14 local commits (RPE, session history, the week in one query,
      memory extraction, per-model coach pricing) against 28 on origin (the
      plan layer, rest alerts, find_similar_days, %TM without a TM).
- [x] Seven migrations (20260906*) applied to production, and the migration
      ledger realigned — `apply_migration` stamps its own clock, which would
      have made the next `db push` re-run DDL that had already landed.
- [x] `mcp-server` and `coach` deployed FROM SOURCE, retiring the pinned-bundle
      shim; `deploy/mcp-server-bundle` is now unreferenced and deletable.
- [x] 5b Bodyweight without a session: a row on Today reading `v_bodyweight`.
- [x] 5c sRPE from Today for 24 hours, through a one-column patch that cannot
      blank the session's note.
- [x] The three CI deploy settings (`SUPABASE_ACCESS_TOKEN`,
      `SUPABASE_DB_PASSWORD`, `SUPABASE_PROJECT_REF`), set 2026-09-12. A push
      to main now deploys schema, functions and PWA in that order.

## Phase 7: the endurance layer (E0 and E1 shipped)

Researched 2026-09-06 in six parallel lanes. The strength log grows an endurance
half and a planning engine above both, on the `training_plans` / `plan_phases`
tier that already exists.

- Evidence base, including what this system refuses to compute and why:
  [endurance-research.md](endurance-research.md).
- Phased build with gates: [endurance-plan.md](endurance-plan.md).
  - [x] **E0 activities land** (2026-09-07): `activities`, cross-source dedup,
        `endurance-sync` against intervals.icu and/or Strava, both/either/neither.
  - [x] **E1 subjective capture** (2026-09-07): the three-tap morning panel,
        weekly OSTRC on episodes, pain checks, red flags, opt-in cycle
        tracking, prompt scheduling on pg_cron, app badging.
  - [ ] E2 state estimation · E3 target and constraints · E4 endurance days on
        the calendar · E5 the block generator · E6 adaptation · E7 deep session
        data · E8 the coach learns the layer · E9 evals and deploy.
- Reasoning and the decisions taken: the endurance entry in
  [decisions.md](decisions.md).

The invariant across every phase is that the strength app keeps working,
unchanged, at every commit, and that the endurance half never becomes a
dependency of the strength half.

## Phase 8: the 2026-09-12 round (shipped)

- [x] Bug reports are durable: written to `feedback` first, Sentry as a mirror
      ([observability plan](superpowers/archive/plans/2026-09-12-observability-recovery-plan.md)).
- [x] Coach refusal telemetry can no longer fail invisibly.
- [x] Coach plan writes tell Today to refresh; rest alerts gain a test route.
- [x] Production readiness audit
      ([record](superpowers/archive/plans/2026-09-12-production-readiness-audit.md)).
- [x] CI deploys the Supabase half (see Phase 6).
- [x] Session focus deck
      ([spec](superpowers/archive/specs/2026-09-12-session-focus-deck-design.md),
      [plan](superpowers/archive/plans/2026-09-12-session-focus-deck-implementation.md),
      [redesign](superpowers/archive/specs/2026-09-12-focus-mode-and-checkin-redesign.md)):
      the first version reused the accordion's editor and looked unchanged, so
      it was rebuilt as a minimal one-exercise screen (name, load, bar, reps,
      rest, LOG SET; everything else behind one ••• sheet) and made the
      default. Reviews before each merge fixed a correction that could save
      another exercise's numbers, double-counted superset rest, warmup
      carry-over, unequal superset targets, a lost tap target, and a bodyweight
      set that could log a hidden 20 kg. Screens in
      `design-log/2026-09-12-focus-mode/`.
- [x] Passive check-in: free text, Sore/Hurt/Tired/Stressed/Great chips and
      optional energy, any time, no daily prompt; `get_checkins` MCP tool;
      notes feed the Haiku memory pass through a claimed, single-flight route
      (migration `20260908000000`).
- [x] ChatGPT access through an OpenAI Secure MCP Tunnel: a Keychain-backed
      loopback relay and LaunchAgent supervisor (setup.md, "ChatGPT through a
      Secure MCP Tunnel"). Code merged; the tunnel, runtime key and ChatGPT
      app are interactive account steps nobody has done yet. The relay first
      shipped answering CORS with `*`, which would have let any web page on
      the Mac use the bearer; fixed before merge.
- [x] Post-deploy review of the round's first three commits: a coach plan edit
      blanked open Today cards, undated days had contradictory copy, and a
      failed bug report toasted twice. Fixed.
- [x] Claude Desktop and Claude Code MCP connections verified live against
      production; Claude Code setup documented.

## What's left, in order

> Superseded. Current work is Phase 1 of
> [`docs/roadmaps/2026-09-19-consolidated-roadmap.md`](roadmaps/2026-09-19-consolidated-roadmap.md).
> Phase 0 of that roadmap merged 2026-09-21 (PR #8). The numbered list
> below is a historical operator checklist from before that roadmap; do
> not treat item 7 (E2) as next.

1. Use focus mode and the check-in on a real workout: a barbell ramp, a
   dumbbell pair, a superset round, a bodyweight movement, and correcting a
   set from the ••• sheet. Then write a check-in with a note and confirm a
   standing fact (an injury, say) appears in the coach's memory.
2. Connect ChatGPT if wanted: the account steps in setup.md. Check tunnel
   eligibility on your OpenAI account first; OpenAI does not state which plans
   get it.
3. Configure the prompt sweep (`SWEEP_SECRET` plus two Vault rows,
   docs/deploy.md step 2). The daily prompt is now off by default, so this
   only matters for the weekly symptom prompt sent while the app is closed.
4. Verify push on a real phone (docs/deploy.md, "What needs a phone").
5. Confirm `JAVASCRIPT-REACT-3` does not recur on a production plan read, then
   resolve it in Sentry (observability plan, Task 4).
6. Transactional plan copies: one Postgres RPC for duplicate/template/first-day
   creates, so a timeout cannot leave an empty day or an empty confirmed
   program (readiness audit).
7. E2 state estimation, the next endurance phase ([endurance-plan.md](endurance-plan.md)).
8. Backlog with no deadline: browser end-to-end tests, code-splitting the
   713 KB main chunk after profiling a cold phone load, the 97
   `auth_rls_initplan` advisor findings, coach eval run 2, and the Claude
   Desktop conversational smoke test from Phase 2.

## Out of scope (per spec)

Social, nutrition, running data, RIR, per-set subjective ratings.

Set EDITING remains out of scope in the sense the spec meant it: no row in
`sets` is ever mutated. A mid-session correction is a void plus a replacement
at the same index (`pwa/src/lib/corrections.ts`), which is the append-only
rule, not an exception to it. Per-set RPE is proposed for reversal in the
roadmap's Phase 2 with an eval to back it.

Considered in the polish round and declined for now (see `.audit/PLAN.md`
and feature-gaps G1/G2/G6): time-based sets (planks, carries), e1RM for
bodyweight plus added load, per-set RPE. Also standing: streaks, badges,
month grids, mid-session reorder, "pause".
