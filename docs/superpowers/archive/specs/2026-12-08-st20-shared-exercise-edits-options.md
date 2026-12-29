---
status: done
---

# Who may edit a shared exercise-library row: options for the owner

- **Branch:** `docs/st20-exercise-edit-options`
- **Date:** 2026-12-08
- **Status:** A proposal for the owner to decide. Nothing in code, policies or the register status
  changes here. Once the owner picks an option: record it in `docs/decisions.md`, citing MCP-1,
  BE-022 and ST-20. Then implement it with the tests in section 4 and update register entry BE-022
  in the same change. Archive this file after that.
- **Tracking:** Linear ST-20 (labels `security`, `needs-colt`); register BE-022 (source MCP-1);
  plan [`2026-10-03-feedback-backend.md#be-022`](../../plans/2026-10-03-feedback-backend.md#be-022);
  audit D-3 ([`D-functions.md`](../../../audits/2026-12-08-full-audit/D-functions.md)).
- **Evidence:** read at `origin/main` 9ead8cb. Line numbers below are at that revision. The
  register's own evidence lines (`manage_exercises.ts:46`, `:295`) are from c3df56e and have since
  moved to `:49` and `:272`/`:319`.
- **What the repo cannot show:** hosted state. The repo cannot show whether sign-up is actually off,
  how many accounts hold a permanent MCP credential, or which rows are already `edited`. Section
  1.6 has read-only checks for the owner.

## 0. The short version

Exactly one path in the whole system can change a shared (non-`custom`) row of `exercises` at run
time: the MCP tool `update_exercise`, which runs as the service role. Any caller whose credential is
**permanent** may use it: a pasted `stl_` token, or an OAuth sign-in from ChatGPT or claude.ai. The
in-app coach may not. The edit reaches every other account. It changes the name every other
account's coach reads, and it also changes how their session screen defaults load entry and plate
maths, and where the lift sits on the TP-3 Strength panel. The audit columns record who made the
edit but keep no copy of the previous value.

Options: **A** keep it open (with mitigations), **B** an operator allowlist, **C** fork a private
copy on edit, **D** no run-time shared edits at all. **Recommendation (the owner decides): B**,
backed by a secret that names nobody by default, which makes D its default. See section 5.

## 1. Current state

### 1.1 Who can UPDATE a shared row today

| Path | Identity | Shared row? | Evidence |
| --- | --- | --- | --- |
| PWA or any PostgREST client (RLS) | `authenticated` | **No.** The only UPDATE policy needs `source = 'custom'` and an owner row for `auth.uid()`, and its `with check` keeps it `custom`. | `supabase/migrations/20260827180000_multi_user.sql:186-195`; latest definition `20261207051000_rls_initplan_select_auth_uid.sql:111-115`; asserted by `scripts/validate-db.mjs:1768-1769` and `:1800-1801` |
| PWA code | `authenticated` | No write path exists: the PWA only inserts a `custom` row. | `pwa/src/lib/data.ts:778-812`; `docs/superpowers/specs/native-write-inventory.json:70-75` |
| Native apps | `authenticated` | No write path. The mutation catalogue's Library group is `add_custom_exercise` only, and the Swift code only reads `exercises`. | `docs/superpowers/specs/2026-12-06-native-local-first-design.md:397`; `native/StrengthUI/Sources/StrengthReads/PostgRESTAnalysisReads.swift:105` |
| MCP `update_exercise`, in-app coach | ephemeral per-turn token | **No.** It is off at the connector and refused in code before any query. | `supabase/functions/coach/lib/disabledTools.ts:19-26`; `supabase/functions/mcp-server/tools/manage_exercises.ts:272`; `lib/errors.ts:100-108`; test `manage_exercises.test.ts:309-328` |
| MCP `update_exercise`, pasted bearer token | permanent `stl_` token (`expires_at` null), minted by the operator with `scripts/issue-mcp-token.mjs` | **Yes** | `supabase/functions/mcp-server/lib/auth.ts:158`; `manage_exercises.ts:273-327` |
| MCP `update_exercise`, OAuth client | Supabase OAuth access token with `client_id`, always permanent | **Yes.** Any account that can sign in can register a client: dynamic registration is on. | `supabase/functions/mcp-server/lib/oauth.ts:65`; `supabase/config.toml:19-21` |
| Seeds (`supabase db query`, run by hand) | `postgres` | Only rows still carrying the seed's own source tag, never `edited` or `custom` | `scripts/build-exercise-seed.mjs:83-94`; `supabase/seed/exercises.curated.sql:135-144`; `docs/deploy.md:315-327` |
| Operator SQL (dashboard, service key) | `postgres` / `service_role` | Yes, anything | n/a |

The RLS side is already closed: the service role bypasses it, so the whole question sits in one MCP
tool.

### 1.2 What `update_exercise` does to a shared row

`manage_exercises.ts`, in order:

1. Refuses an ephemeral caller (`:272`).
2. Looks the row up with its owner (`:273-285`). `assertVisible` (`:48-56`) returns immediately for
   any non-`custom` row (`:49`): **shared rows have no access check at all**. Another account's
   `custom` row reports "No exercise", never "forbidden".
3. Patches any of `name`, `primary_muscles`, `secondary_muscles`, `equipment`, `mechanic`, `force`,
   `category`, `level` (`:288-302`). `instructions` is refused on anything but a `custom` row
   (`assertInstructionsAllowed`, `:149-156`, `:303-306`).
4. Re-tags a seeded row `source = 'edited'` (`:319`), which keeps it shared and stops any re-seed
   from reverting it (`20260901010000_edited_exercise_source.sql:24-34`). It never writes
   `exercise_owners`.
5. Stamps `updated_by = db.ownerId` (`:322`). The `before update` trigger keeps an explicit
   service-role actor, lets `auth.uid()` win when one is present, clears an omitted actor, and
   ignores metadata-only writes (`20261004020000_guard_exercise_editor_actor.sql:25-62`).

Both `updated_at` and `updated_by` describe only the **latest** edit. No table keeps previous
values. A bad edit of a free-exercise-db row can be undone by re-tagging it and re-running the
seed (`validate-db.mjs:1770-1771` does exactly that). A bad edit of an already-`edited` row loses
its previous text.

### 1.3 Where an edited shared row goes

**As text in other people's model context:**

- `search_exercises`, `get_program` (`v_resolved_prescriptions.exercise_name`), `resolve_exercises`
  and `find_similar_days`, for every account
  (`20260905020000_exercise_name_bounds.sql:1-11`; `docs/decisions.md:1633-1640`).
- The coach's per-turn context block, through `exerciseLabels` (`supabase/functions/coach/context.ts:852-867`, through
  `oneLine(…, 80)`) and this week's prescriptions (`context.ts:982`, `r.exercise_name` printed
  as-is; the database constraint is the only bound).
- The bound is 80 characters on one line, with no control, line-separator or invisible characters
  (`20260905020000_exercise_name_bounds.sql:35-49`). That stops a forged turn. It does not stop an
  80-character instruction.

**As behaviour on other people's devices.** This part goes beyond labels. It is inferred from
code and has not been reproduced:

- **Load entry default.** `defaultLoadEntry` (`pwa/src/lib/loadEntry.ts:60`) returns `per_side`
  for a `dumbbell` row unless the name matches `UNILATERAL_NAME` (`:50`), for example "one arm",
  "single leg" or "alternating". Renaming `Dumbbell_Bench_Press` ("Dumbbell Bench Press") to "One
  Arm Dumbbell Bench Press" flips the default from per-hand to total. The flip hits every lifter
  who has neither a per-exercise `load_entry` pref nor a prescription that asserts one
  (`resolveLoadEntry`, `:86`). A lifter who types 30 meaning each hand then logs 30 kg total instead
  of 60. `load_entry` records the mode honestly, so the error is in the number, not the record.
  The screen labels the mode, so the lifter has to miss the label.
- **Plates vs stack and the plate calculator.** `defaultLoadStyle` (`pwa/src/lib/loadStyle.ts:66-76`)
  reads `equipment` and the name (`PLATE_MACHINE_NAME`, `:40`).
- **The TP-3 Strength panel slot.** `exercise_pattern(name, primary_muscles, category)`
  (`20261208120000_tp3_strength_panel_views.sql:86`) classifies a lift from its name first. A rename
  can move a lift out of the squat or hinge slot on everyone's panel. A `category` change to
  `plyometrics` reclassifies it as a hop test in `20261207040100_strength_benchmarks.sql:57`.
- **Distribution.** The PWA picks the change up on its next cache refresh (`data.ts:1345`). Native
  devices get it on the next pull, because a non-`custom` row's recipient is everyone
  (`20261208010000_sync_changelog.sql:165-179`, `:543`; contract
  `2026-12-08-sync-pull-contract.md:181`).

AGENTS.md requires the live load-sync harness before any release that changes load entry. A shared
rename makes the same kind of change at run time, with no release involved.

### 1.4 Who "any permanent account" is now

- **Invite-only sign-up** (ST-169, ST-173; `docs/decisions.md:5270-5279`). The clients no longer
  create accounts (`pwa/src/screens/Login.tsx:102`, `shouldCreateUser: false`). The server switch is
  a dashboard setting. On 2026-12-08 the forward plan still listed it as waiting on the owner
  (`docs/roadmaps/2026-12-08-forward-plan.md:81`, `:90`). `supabase/config.toml` does not pin
  `[auth] enable_signup`, so a `supabase config push` can turn sign-up back on (`docs/setup.md:540-543`).
- **Every account can get a permanent caller.** OAuth dynamic client registration is on
  (`config.toml:21`), so any account that can sign in can connect ChatGPT or claude.ai to the MCP
  server and become a non-ephemeral caller. A pasted token needs the operator to mint it.
- **The threat model moves.** With sign-up closed, the people who can edit the library are the
  owner and the people the owner invited, through whatever MCP client they connect. The realistic
  harm moves from a stranger planting injection text to a trusted person's assistant "tidying" a
  shared row for their own gym. That changes the owner's load-entry defaults and panel. If sign-up
  is still open on the hosted project, a stranger can also edit, and the earlier model applies
  unchanged.

### 1.5 What already limits the damage

- Shared rows are never deletable (`manage_exercises.ts:371-377`) and never private by accident
  (`edited`, not `custom`: `docs/decisions.md:1403-1430`, `validate-db.mjs:1747-1772`).
- Shared rows cannot gain instructions or image URLs: `instructions` is refused, and `images` is not
  an editable field. A CHECK pins it to upstream paths (`docs/rules/exercises.md`, "Images").
- Names are bounded (1.3). Every edit names an actor (`validate-db.mjs:1804-1857`). The coach cannot
  edit at all (1.1).
- Other accounts' private exercises stay invisible to every caller. The MCP path uses
  `assertVisible`; the RLS path uses `exercises_read`, plus the ST-137 visibility clause on every
  referencing table (`docs/security.md`, "Every row that names an exercise").

### 1.6 Read-only checks for the owner (hosted project)

```sql
select source, count(*) from exercises group by source;
select id, name, updated_by, updated_at from exercises where source = 'edited'
 order by updated_at desc nulls last;
select count(distinct user_id) from mcp_tokens where revoked_at is null and expires_at is null;
```

```bash
curl -s https://<project-ref>.supabase.co/auth/v1/settings -H "apikey: <anon key>" | grep -o '"disable_signup":[a-z]*'
```

The OAuth clients each account has authorized are listed under Authentication → OAuth Apps in the
dashboard.

## 2. The options

Every option keeps these invariants unless it says otherwise:

- ownership only in `exercise_owners`;
- no per-viewer column on `exercises`, and nothing branches on `updated_by`
  (AGENTS.md "Exercise library");
- the `source` vocabulary stays closed;
- another account's private exercise reports as unknown, never forbidden (ST-137);
- the coach's `update_exercise` stays off;
- the actor stamp stays as it is.

### A. Open shared edits: the status quo, accepted explicitly

**What changes:** nothing in behaviour. A decision entry accepts it, and tests pin it. These
mitigations are possible, each a separate choice:

1. Pin `enable_signup = false` in `supabase/config.toml`, so a config push cannot reopen sign-up.
2. Add an append-only `exercise_edits` log (old and new row, actor, time; service-role insert only).
   A bad edit then becomes reversible, not just attributable.
3. Refuse `equipment` and `category` changes on shared rows. Renaming stays allowed.
4. Warn in the `update_exercise` description that the edit changes every account's defaults.

- **Security:** unchanged. Every invited account, through any OAuth client, can change text that
  every other account's model reads, and defaults their screens use. Mitigation 2 makes the harm
  undoable. Mitigation 3 removes the equipment half of the load-entry risk but not the name half.
- **UX:** fixing a typo in the shared library from any client stays one tool call.
- **Migration/data:** none. Mitigation 2 is one new table, plus a validate-db check that it has no
  authenticated policies.
- **Effort:** XS for the decision and tests alone. S to M with mitigations 1 to 3.
- **Tests:** section 4, "A".

### B. Operator allowlist

**What changes:** `update_exercise` on a non-`custom` row succeeds only for a caller on an operator
list. `custom` rows keep today's rule: the owner only.

- **Who:** the owner, plus anyone the owner names, for example the second lifter.
- **Where it is stored.** Two choices:
  1. **A secret on `mcp-server`,** for example `LIBRARY_EDITORS="<uuid>,<uuid>"`. It is parsed per
     request, like the coach's `parseAllowlist` (`supabase/functions/coach/lib/allowlist.ts:4-13`).
     Unlike the coach, **unset or empty means nobody**, not 503, because every other tool must keep
     working. There is no schema change. Changing it is `supabase secrets set` plus a function
     deploy, the same as `COACH_ALLOWED_USERS` (`docs/setup.md:545-550`).
  2. **A table `library_editors (user_id)`** with RLS on and **no policies**, readable only by the
     service role, like `mcp_tokens` and `push_config` (`docs/security.md`, "Database linter
     baseline"). It is auditable in SQL but needs a migration and a validate-db assertion.

  It must not be a column on `user_config`: a user can update their own row there, and a switch its
  subject can flip is not an administrative control (`docs/setup.md`, the `coach_access`
  reasoning). It must never be derived from `updated_by` (AGENTS.md).
- **How it is enforced:**
  - **RLS needs no change.** `authenticated` already has no UPDATE on shared rows, and the existing
    validate-db checks keep proving it.
  - **The MCP tool is the enforcement point,** because the service role bypasses RLS. Put the check
    after `assertVisible`. Another account's `custom` row then still reports "No exercise". The
    library refusal only ever reveals that a shared row is shared, which everyone can already read.
  - The ephemeral refusal stays first. A listed account's coach is still refused.
  - **Optional defence in depth (M):** move shared edits into a service-role-only function that
    checks `library_editors` (needs storage choice 2).
- **The refusal message** names the per-user remedies that already exist. They cover the usual
  legitimate reasons for an edit:
  - `exercise_prefs` for load entry, plates vs stack, bar and step
    (`20261001000000_exercise_prefs.sql:58-59`);
  - `set_exercise_note` for a private cue;
  - `add_exercise` for one's own variant;
  - "ask the operator" for a real library fix.
- **Security:** the cross-user write shrinks to the people the owner trusts with the library. Their
  edits still reach everyone; that is the role. A listed account's stolen token can still edit the
  library: revoke the token or remove the account from the list.
- **UX:** invited lifters' assistants get a clear refusal with a next step. The owner's Claude
  Desktop is unchanged. The PWA and native apps are unchanged: neither ever had the path.
- **Migration/data:** none with choice 1. Existing `edited` rows stay shared and stay as they are.
  The owner may want to review them with the 1.6 query.
- **Effort:** S. About 30 lines in `manage_exercises.ts`, about 7 Deno tests, the tool description,
  and a paragraph in `docs/setup.md` and in `docs/decisions.md`. Choice 2 adds one migration and one
  validate-db block.
- **Tests:** section 4, "B".

### C. Private copy flow: an edit forks a `custom` copy

**What changes:** an edit to a shared row by a non-operator does not touch the row. It creates a
`custom` copy owned by the editor, through `add_custom_exercise`
(`20261004130000_atomic_custom_exercise_creation.sql`). That function would need extending to copy
`images`, and it needs a fork id in the global namespace that neither collides nor confirms
anything (MCP-11). The copy gets the edit applied.

**What happens to references.** `docs/decisions.md:1426-1430` rejected copy-on-write in 2026-09:
every reference still points at the original id, so on its own the edit "applies to nothing". Each
reference would need its own rule:

| Reference | Can it move to the copy? |
| --- | --- |
| `sets`, `session_skips` | **No.** Append-only, with no update path (AGENTS.md, "The training record"). History stays on the original id. |
| `prescriptions` on any day a session points at | **No.** Locked for good (AGENTS.md, "Plan locks"). |
| `prescriptions` on unlocked future days | Yes, through the locking plan functions (`update_planned_workout`). This is a plan change the lifter has to see. |
| `training_maxes`, `goals` | Copied or moved: owner CRUD. `%TM` prescriptions on the copy need the copied TM. |
| `exercise_prefs`, `exercise_notes` | Copied (per-user). |
| `events`, `adaptation_proposals` | Left on the original id. |

- **Effect on history:** the lifter's history splits across two ids. e1RM and volume views,
  `v_primary_lifts` exposures, "last time" prefill, `find_similar_days` and strength benchmarks are
  all keyed on `exercise_id`, so the trend restarts at the fork. Merging the two series needs a
  link such as `forked_from` and changes to every set-derived view and the native vectors. A
  `forked_from` column would be a global fact, not a per-viewer one, so the rule allows it in
  principle, but the change is cross-cutting.
- **Sync:** the copy and its owner row route only to the editor (`sync.recipient_expr`,
  `sync.cap_exercise_owners`, `20261208010000_sync_changelog.sql:165-179`, `:438-470`). Other
  accounts receive nothing. Native needs a new online mutation (for example `fork_exercise`), an
  entry in the write inventory and an entry in the mutation catalogue.
- **Security:** the strongest isolation. Shared rows become immutable at run time for every MCP
  caller, and the operator edits by SQL or migration, as in D. There is no cross-user effect at all.
- **UX:** a "rename" makes a second movement appear in that lifter's picker and search, beside the
  original. Their plan and history then refer to two movements, and the copy has no history behind
  it.
- **Migration/data:** a new function, or an extension of `add_custom_exercise`, plus the
  reference-moving rules above. No existing row changes.
- **Effort:** L, and it reverses a recorded rejection, which needs its own decision entry.
- **Tests:** section 4, "C".

### D. No shared edits at run time; library fixes ship as reviewed changes

**What changes:** `update_exercise` refuses every non-`custom` row for every caller. It still
reports another account's `custom` row as unknown. Library corrections ship by pull request:

- a `curated` row: edit `supabase/seed/exercises.curated.sql`, then run the seed by hand
  (`docs/deploy.md:315-327`);
- a `free-exercise-db` row: a numbered migration that sets the fields and `source = 'edited'`. It
  applies on merge, and the seed then skips the row. An overrides file in the generator is the M
  alternative.

- **Security:** run-time cross-user writes go away entirely. Every library change is a public,
  reviewed diff.
- **UX:** a typo fix costs a PR and a deploy instead of one tool call. Lifters keep the per-user
  remedies listed under B.
- **Migration/data:** none. Existing `edited` rows stay.
- **Effort:** XS.
- **Tests:** section 4, "D".
- **Relation to B:** B with an empty list behaves exactly like D at run time. Choosing B therefore
  includes D, and adds the option of naming an editor later without a code change.

### Not a separate option: what lifters can already change per account

Most legitimate reasons for an invited lifter to edit a shared row already have a per-account home:
load entry, plates vs stack, bar, step and unit in `exercise_prefs`; a cue in `exercise_notes`; and
a personal variant via `add_exercise`. A per-account display alias, so that "DB Bench" shows only
to me, has no home today. `exercise_prefs` says no view or MCP tool reads it
(`20261001000000_exercise_prefs.sql:68-72`), so an alias would need its own decision. It is worth
raising only if invited lifters ask to rename things after B or D lands.

## 3. Comparison

| | A open | B allowlist | C fork | D none at run time |
| --- | --- | --- | --- | --- |
| Who changes a shared row at run time | every permanent caller | listed accounts | nobody (operator by SQL) | nobody (operator by PR) |
| Cross-user effect of one account's edit | yes | only from trusted editors | none | none |
| Owner's fix-a-typo path | one tool call | one tool call | SQL | PR plus deploy |
| Invited lifter wants their own name | edits everyone's row | refused, pointed to per-user remedies | gets a forked copy, history splits | refused, pointed to per-user remedies |
| Schema change | none (log table if mitigation 2) | none (or one table) | function plus reference rules | none |
| Reverses a recorded decision | no | no | yes (2026-09-01 copy-on-write) | no |
| Effort | XS to M | S | L | XS |

## 4. Tests the acceptance needs

The acceptance line is "Decision and tests cover seeded update permissions without hiding another
account's private exercises." It has two readings, and both should be tested:

1. The rule never makes another account's private exercise visible or confirmable. It stays "No
   exercise", for every caller class.
2. An edit never hides a row. That was the 20260901010000 bug: a shared row re-tagged `custom`
   became readable by nobody and left every plan that named it.

**Every option** (`supabase/functions/mcp-server/tools/manage_exercises.test.ts`):

- Another account's `custom` row returns "No exercise" with no write. Test a name edit as well as
  `instructions`, which `:215-232` already covers, and test it for each caller class the option
  defines.
- A successful shared edit writes `source = 'edited'` (never `custom`) and makes no
  `exercise_owners` call.
- An ephemeral caller is refused before any query (exists: `:309-328`).
- Keep the existing validate-db checks green: `scripts/validate-db.mjs:1747-1772`, `:1789-1802` and
  `:1804-1857`.

**A:** a permanent non-listed caller may edit `free-exercise-db`, `curated` and `edited` rows. For
each, assert source `edited` and `updated_by` set to the caller. Today only `free-exercise-db` is
covered (`:242-257`). With mitigation 2, validate-db asserts the log row and that `authenticated`
reads and writes nothing in it.

**B:**

- an unlisted permanent caller is refused on all three shared sources, with only the lookup query
  made (`t.calls.length === 1`);
- the secret unset or empty refuses everyone;
- a listed caller succeeds, with source `edited` and `updated_by` set to the caller;
- a listed caller asking for another account's `custom` row gets "No exercise": the list never
  widens reads;
- an unlisted owner still edits their own `custom` row, including `instructions`;
- a listed ephemeral caller is still refused;
- UUIDs match case-insensitively and ignore whitespace.

Storage choice 2 adds validate-db checks: RLS on, no policies, and `authenticated` reads 0 rows and
cannot insert.

**C:**

- the fork is `custom`, owned by the caller, and carries the edit, and the shared row is unchanged;
- a third account cannot see the fork;
- unlocked prescriptions are repointed and locked ones are not;
- `sets` are untouched;
- the fork function is executable by `service_role` only;
- the native parity test with a third user (native spec section 6) passes.

**D:** every caller is refused on all three shared sources, and a `custom` owner still edits.
validate-db gains a migration-style edit to an `edited` row that the seed then skips. The existing
`:1747-1772` already shows the seed skipping `edited` rows.

## 5. Recommendation (the owner decides)

**B, with storage choice 1** (a `LIBRARY_EDITORS` secret on `mcp-server`; unset means nobody).
Separately, pin `enable_signup = false` in `supabase/config.toml`. That change sits outside this
issue's files and would be its own small change.

- **Not A:** invite-only shrinks who can edit, but the realistic harm is now an accident that
  crosses accounts: a load-entry default flipping under someone mid-programme, or a lift leaving
  the Strength panel. The audit trail can name who did it but cannot undo it.
- **Not C:** it was rejected on 2026-09-01 for a reason that has only grown since. Append-only sets
  and locked days mean the lifter's history splits, and it is the only L-sized option.
- **B over D:** B with nobody listed is D. It costs a few more lines and keeps the owner's
  one-call fix path for when it is wanted.

## 6. The question for the owner

> Who may change a shared exercise-library row at run time? (A) anyone with a permanent MCP
> connection, as today; (B) only accounts you list — and if B, whose UUIDs, or nobody for now;
> (C) nobody, with an edit forking a private copy; or (D) nobody, with library fixes shipped as
> migrations?
