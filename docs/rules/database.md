# Database: views, functions, migrations

Rationale behind the one-line rules in `AGENTS.md`. Moved here verbatim from
AGENTS.md on 2026-12-07 (ST-73); the binding summary stays in AGENTS.md.

## PostgREST bulk inserts

- A PostgREST BULK insert fills a row's missing key with NULL, not with the
  column default: the array is inserted with the union of every row's keys.
  So a row builder must emit every defaulted column on EVERY row
  (`prescriptionRows` writes `set_type` and `tracking` explicitly), or one row
  that says 'warmup' turns eight rows that said nothing into eight NULLs in a
  NOT NULL column. That was three 500s on a real "Lower + Activation" day.
  Omitting a key to "let the default apply" is only true for a single row.

## SECURITY DEFINER

- No SECURITY DEFINER function in `public` is callable by `anon` or
  `authenticated`: `validate-db` asserts it against an EMPTY allowlist, and
  adding to it needs a decision entry. The history triggers
  (`refuse_rewriting_used_training_max`, `refuse_orphaning_logged_sets`) are
  definer functions with a pinned `search_path` and execute revoked, because an
  invoker cannot read `auth.users` (decisions.md 2026-10-01). A view rewrite
  starts from `pg_get_viewdef` of the replayed chain, never an old migration.

## Explicit grants

- A migration that creates a table, view or callable function in `public`
  grants it by name, to `authenticated`, `service_role` or both. Never rely on
  default privileges: Supabase stopped granting new tables and views from
  2026-10-30, and an object with no grant answers 42501 to the apps, the MCP
  server and the sync, although every older harness here passes. Dropping and
  re-creating an object loses its grants too.
  Grant only what is used (`select` for a view), and only after RLS is enabled
  or the view is `security_invoker`. A table with no policy is service-role
  only: `revoke all ... from anon, authenticated`. Say so explicitly, because
  on a project with the old defaults leaving it out still grants it. The same
  goes for `anon`, which gets nothing.
  `scripts/explicit-grants.test.mjs` runs the chain with and without the old
  defaults and fails on any difference (`docs/decisions.md`, 2026-12-22 "Every
  client grant is written down").

## Derived metrics and coach observations

- Derived metrics (e1RM, volume, adherence, rest) live in SQL views only,
  never stored. Views are `security_invoker` so RLS applies, and every
  set-derived view reads `v_live_sets` (voids and discards excluded) — never
  `sets` directly.
  `coach_observations` (20260917010000) is the one exception, and a narrow
  one: `evidence` is a JSONB snapshot of the numbers the coach saw when it
  wrote the observation, frozen so a later check-back can compare THEN
  against NOW. No view, chart or MCP tool may read `evidence` as a current
  metric — it is a memory of a metric, not one — and `v_trend_digest`
  (`security_invoker`, over `v_bodyweight`/`v_e1rm`/`v_weekly_volume`/
  `checkins`) stays the only live read, computed at read time like every
  other derived view, so `get_trends` and the context block's TRENDS line
  never disagree with what the log actually says right now. Writes to
  `coach_observations` come only from the MCP service role
  (`record_observation`/`resolve_observation`); RLS is owner SELECT and
  DELETE only, no update — resolving one supersedes or closes it with a new
  row's `outcome`/`status`, it never rewrites the old one's `observation` in
  place. It is deletable, unlike the training record, for the same reason
  `coach_memory` is: an opinion that stopped applying makes every future
  answer worse.
- Proposal provenance and adaptation outcomes (TP-9, decisions.md
  2026-12-09) are snapshots of the same kind:
  - `adaptation_proposals`' provenance columns (the training state's
    SHA-256, prompt version, model, the allowed actions it was checked
    against, the evidence ids it cites, `check_back_on`) are written by the
    server at insert and pinned by the table's guard.
  - `adaptation_outcomes` holds one frozen measurement per confirmed
    adaptation: counts, means with their n, positions against a band. It is
    append-only. Owner select; the daily `evaluate_adaptation_outcomes()`
    job (pg_cron, as the scheduler) is the one writer. A trigger refuses any
    update, and any delete that is not an account deletion cascading.
  - Nothing reads an outcome as today's numbers.
    `adaptation_outcome_measures()` is the live computation, and only the
    job calls it.

## Guarded extensions, pg_cron and push-alerts

- A migration that needs an extension PGlite does not have is GUARDED, not
  forked. `scripts/validate-db.mjs` replays the whole chain in PGlite, so a bare
  `create extension pg_cron` fails the gate. `20260907060000` asks
  `pg_available_extensions` first, which is a catalog view PGlite does have, so
  one body of SQL is a no-op there and a real install on Supabase and the two
  cannot drift. Prompt delivery is `pg_cron` every five minutes calling
  `run_alert_sweep()`, which uses `pg_net` to POST `push-alerts/sweep` with
  credentials read from VAULT at run time -- never a migration literal, because
  this repository is public. Missing Vault rows make it do nothing and say so,
  rather than firing unauthenticated requests forever. `push-alerts` is
  deployed with the gateway's JWT check OFF (`verify_jwt = false`,
  `--no-verify-jwt`): the cron caller has no Supabase JWT, user routes
  authenticate through `auth.getUser`, and `/sweep` checks `x-sweep-secret`.
  `rest_alerts.kind`
  separates a rest (delivered by `POST /schedule`, which holds a worker open and
  refuses anything longer than it can survive) from a prompt (`POST /arm` writes
  the row, the sweep delivers it); the one-live-alert rule and the service
  worker's notification `tag` are both PER KIND, or a check-in prompt cancels a
  rest timer and replaces its notification. The sweep is idempotent and drops
  anything more than six hours stale. If the cron is removed nothing breaks:
  `pwa/src/lib/prompts.ts` decides WHEN to ask and is pure, so the app still
  asks in-app on foreground; only asking while the app is CLOSED is lost.

- `push_subscriptions` holds browsers and iPhones (`platform`, ST-162). An
  iPhone's endpoint must be an Apple device URL (check constraint), and
  `alerts_allowed = false` means registered but not shown, so nothing is sent.
  Without the three `APNS_*` function secrets iPhones are skipped and browsers
  are served as before. Never log a token or an endpoint.

## Native sync: the recorded pull

- The Swift pull engine's tests replay `native/fixtures/sync-pull.json`, which is
  `sync_pull`'s real answers over the whole migration chain (ST-167). A migration
  that changes what a synced table or the pull returns makes it stale, and
  `scripts/sync-pull-fixtures.test.mjs` fails until `node
  scripts/build-sync-pull-fixtures.mjs` records it again. Commit the new file, and
  run the `native/StrengthSync` tests (they build on Linux). A new STREAM also
  needs a place in `StreamGroup.all`. Never edit the recording by hand.

## Direct writes are watched until M5

- Every table `authenticated` may write has a statement trigger,
  `aa_direct_write`, that logs the write to `rollout.direct_writes` by table,
  verb and build, and can refuse a build older than a set minimum (off today).
  A migration that grants `authenticated` a write on a new table ends with
  `select rollout.watch_direct_writes('public.<table>')`; validate-db fails
  without it. The trigger reads the role that runs the statement, so mutations,
  MCP and cascades never fire it. (ST-118; decisions 2026-12-24.)
