---
status: active
---

# M5 grant revoke and the legacy drain (ST-88, after M2 step 5)

- **Branch:** `feat/pwa-on-mutations` wrote this plan; the work below goes on
  its own branches (`feat/m5-revoke-writes`, `feat/legacy-drain`), one PR each.
- **Spec:** `docs/superpowers/specs/2026-12-06-native-local-first-design.md`,
  section 4 ("The grants problem and its fix") and section 11, milestone M5.
- **State when written:** every training-record and plan write the PWA makes
  has a mutation (migrations `20261207010100`, `20261207070100`,
  `20261207070200`), validate-db proves each one succeeds with every
  `authenticated` table write revoked, and the outbox sends through
  `apply_mutation` behind `mutationsEnabled()` (default on). Nothing is
  revoked yet and the direct write is still the fallback.

Two things are deliberately NOT done yet, because each is one-way in practice:
revoking `authenticated`'s table writes (M5) and draining what old clients
still hold. This plan is the order to do them in and the evidence each step
needs before the next.

## What still writes directly today

From `docs/superpowers/specs/native-write-inventory.json` (regenerate before
starting; it is the list to empty):

| Path | Tables | Status |
|---|---|---|
| Outbox, mutation exists | sessions, sets, set_voids, set_notes, session_skips, bodyweight_log, exercise_prefs | sent as mutations; direct only on fallback |
| Outbox, mutation since ST-151 (20261224010000) | checkins, symptom_episodes (insert, close) | sent as mutations; direct only on fallback. iPhone: still direct |
| Outbox, no mutation yet | feedback, pain_checks, report_prompts, daily_readiness | direct |
| Online, mutation exists, PWA not switched | `apply_plan_edit_with_delete`, `swap_planned_workout_order`, `create_planned_workout_atomic`, reconciliation `apply_session_patch` (complete, discard), bodyweight edit and delete | direct RPC or table write |
| Online, mutation since ST-151 | prescriptions insert (`add_prescriptions`), programs confirm and discard of a draft (`confirm_program_draft`, `discard_program_draft`) | sent as mutations (`onlineMutation.ts`); direct only on fallback. iPhone: still direct |
| Online, no mutation yet | adaptation_proposals update, coach_consent upsert, planned_workouts update, goals, training_maxes, exercises (custom), coach_observations delete, planned_workouts template delete, symptom_episodes update (injury proposals) | direct |

## Step 1: finish the catalogue (no grant change)

1. Mutations for the "no mutation yet" rows above, same pattern: strict args,
   `auth.uid()`, pinned search_path, direct grants to `app_mutator` only for
   what each touches (validate-db's `MUTATOR_TABLE_GRANTS` pins the list),
   idempotent replay, args hash. Subjective capture keeps its rules
   (`docs/rules/endurance-and-wellbeing.md`): every item optional, no
   composite score, coach proposals invisible until confirmed.
2. Switch the PWA's online calls (`data.ts`) to `apply_mutation` through
   `sendMutation` (`pwa/src/lib/onlineMutation.ts`, ST-151) with the same
   fallback the transport uses (`unsupported` or PGRST202 -> direct), so a
   build can ship ahead of its migrations.
3. Decide `correct_set` (an atomic void plus replacement with
   `sets.replaces_set_id` lineage) or record that the pair of `log_set` +
   `void_set(replacement_set_id)` is the final shape. Today the server refuses
   a correction's void until its replacement is on the server, which is the
   held-void rule enforced server-side, not only in the client's queue order.
4. Extend the M5-readiness test to the new mutations (it already revokes
   writes on every public table).

**Exit:** `node scripts/write-inventory.mjs --check` lists no PWA path that
writes a table or calls a SECURITY INVOKER RPC outside `apply_mutation`,
except the fallbacks inside `sync.ts`.

## Step 2: measure the fallback before removing it

The direct path is still live for two reasons: an old build that does not
know mutations, and a new build whose mutation fell back. Revoking breaks both.

1. Done (ST-118, `20261224020000`): `rollout.direct_writes` has one row per
   statement that `authenticated` ran on a table itself, with the table, the
   verb and the build that says it sent it. MCP, the sync and the mutations are
   not in it. An upsert is an INSERT row and an UPDATE row; a write that was
   refused is not counted. The iPhone app does not name its build yet, so its
   rows have no `app`. Read it in the SQL editor (no API role can):

   ```sql
   select (at at time zone 'utc')::date as day, table_name, op,
          coalesce(app, 'unnamed') as app, build, count(*)
   from rollout.direct_writes where at > now() - interval '14 days'
   group by 1, 2, 3, 4, 5 order by 1 desc, 6 desc;
   ```

   The PWA also reports each fallback reason and table once per page load
   (`mutationTransport`, `onlineMutation` errors in Sentry).
2. Ship a build that sets `client.build` on every envelope (done) and read
   `client_mutations.client` to see which builds are live.
3. Wait until, for 14 consecutive days, `rollout.direct_writes` has no row for a
   training or plan table, and no Sentry fallback event names one.

## Step 3: the legacy drain (old queues on devices)

A phone can hold an outbox written by a build from before mutation ids, or
with the flag off. Those items have no `mutation_id`; the new build gives each
one a durable id before its first send (`outbox.ts`, flush), so they already
drain through `apply_mutation` once the phone updates. What is left is a
device that never updates.

1. Built, and off (ST-118, `20261224020000`): `rollout.direct_write_policy`
   holds a minimum build time. When set, a direct INSERT, UPDATE or DELETE from
   an older build, or from one that does not say when it was built, is refused
   with a plain "update the app" message. `apply_mutation` is not affected. The
   refusal is a 42501, which every shipped build parks as "blocked" with Retry
   offered while the rest of its queue keeps going, so nothing is lost and the
   queue can still be exported. It is a nudge, not a boundary: the header is the
   client's own claim. RLS and M5's revoke are the boundary.

   ```sql
   update rollout.direct_write_policy set minimum_built = '<built_at of the first build allowed>';
   update rollout.direct_write_policy set minimum_built = null;  -- off again
   ```

   Do not set it before the iPhone app sends `app`, `build` and `built` in its
   `X-Client-Info` header: until then every direct write it makes would be
   refused. Nor before the tables still direct in Step 1 have mutations.
2. Before that, ship one release whose service worker update prompt says an
   update is needed for sync; the update never applies while a session is
   open (offline rules), so this waits for the lifter.
3. The drain is not a server job: the server cannot read a device. It is the
   updated client flushing its own queue. Evidence it worked: Step 2's direct
   write count at zero for authenticated callers.

Never: delete or rewrite a queued item to make it drain, replay one user's
items as another, or treat a refusal during the drain as permission to drop.
`docs/rules/offline.md` applies unchanged.

## Step 4: M5, revoke the writes

One migration, after Steps 1 to 3 have their evidence:

1. `revoke insert, update, delete on <every training and plan table> from
   authenticated`. Keep SELECT (the PWA still reads through RLS). Keep
   `bodyweight_log`'s update and delete policies; they now serve the
   mutations, which run under `app_mutator` with the policies applied.
2. Revoke EXECUTE on the SECURITY INVOKER plan RPCs from `authenticated`
   (`apply_plan_edit*`, `swap_planned_workout_order`,
   `create_planned_workout_atomic`, `apply_session_patch`); `app_mutator`
   keeps it.
3. Remove the direct-write fallback from `mutationTransport.ts` and the
   `transport` export from `sync.ts`; `unsupported` becomes a dead item with
   cause "blocked" (fixable by updating the app), never a direct write.
4. validate-db: turn the M5-readiness test into the permanent state (no
   `begin ... rollback`), and add a check that `authenticated` holds no
   INSERT/UPDATE/DELETE on any public table except an allowlist with a
   decision entry each. Candidate: `coach_consent` (2026-12-24), a setting for
   a feature that only works online, never queued.
5. Rollback is a forward migration that re-grants; write it in the same PR,
   unapplied, and rehearse both on a local `supabase start` stack.

A grant this step forgets fails safe (ST-150, `20261208030000`): inside a
mutation, a 42501 that is neither a row-level security refusal nor one of our
own `raise ... '42501'` refusals is the engine refusing `app_mutator` a
privilege, and `mutations.is_server_fault(sqlstate, message, context)` answers
it `retry/42501`, never ledgered. The writes that hit it wait (the PWA parks
them dead and 'blocked', Retry offered, the rest of the queue keeps flowing)
and land under the same mutation id once the re-grant ships. RLS and RAISEd
refusals stay ledgered `rejected/42501`. The M5-readiness test pins both: it
revokes `app_mutator`'s own `set_voids` insert, sees `void_set` answered retry
with no ledger row, re-grants, and replays the same id to `accepted`; the
permanent form in item 4 keeps that case. The discriminator is described in
`docs/rules/offline.md` ("The visible queue").

**Not changed by M5:** RLS policies (the mutations rely on them), the coach's
disabled tools, MCP's service-role writes, the sync's writes to `activities`.

## Verification for each step

- `node scripts/validate-db.mjs` and `node scripts/check-selects.mjs`
- `node scripts/write-inventory.mjs --check`
- `node scripts/check-invariants.mjs --base origin/main`
- `cd pwa && npm run typecheck && npm test -- --run`
- `node pwa/e2e/live-load-sync.mjs --label <step> --out /tmp/live-e2e`, which
  replays every captured op through `apply_mutation` as well as directly
  (`scripts/replay-payloads.mjs`, second pass)
