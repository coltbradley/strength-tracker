---
status: active
---

# MCP timezone cache bound and feedback idempotency (ST-37, ST-38)

- **Branch:** `fix/mcp-tz-cache-feedback-idempotency`, from `origin/main` at `d03bf05`.
- **Linear:** ST-37 (register `BE-037`, audit `MCP-18`) and ST-38 (register
  `BE-043`, `G09-O01`). Both were `deferred` in
  `docs/roadmaps/issue-register.json`; the owner gave the go on 2026-12-09.
- **Source plan:** `docs/superpowers/plans/2026-10-03-feedback-backend.md`
  (`#be-037`, `#be-043`). Each item asked for its own spec. This file covers both.
- **Inventory (2026-12-09):** `node scripts/work-inventory.mjs` found no
  duplicate work for these paths. Every remote branch's `docs/` matches
  for the two IDs are older copies of the same main docs.

## Scope

In:

1. `supabase/functions/mcp-server/lib/dates.ts`: the per-user timezone cache
   gets a stated bound, and identities stay isolated.
2. `supabase/functions/mcp-server/tools/feedback.ts`: `submit_feedback` takes
   an optional per-owner request UUID, so a retry returns the original report.
3. A migration for the column and the per-owner unique constraint.
4. Tests for both, a validate-db check for the constraint, and the register
   entries closed in the same change.

Out:

- The PWA's bug-report path. It already sends a client-generated `id` through
  the outbox, so a replay hits the primary key. The PWA is frozen to fixes.
- `get_weekly_continuity`'s `freshAppTz`. It reads the zone twice on purpose
  to detect a change in the middle of a read, and it stays as it is.
- Any fuzzy or title-based duplicate suppression. Two reports with the same
  title are two reports unless they carry the same request UUID.

## Part 1: the timezone cache (BE-037)

### What was there

`appTz(db)` cached the zone in a module-scope `Map<ownerId, tz>` for the life
of the isolate, with no TTL and no eviction. It was keyed by owner, so two users
never shared an entry. But a changed `user_config.tz`, or a changed
`app_config` default, was not seen until a cold start or a redeploy. Until then,
this server's "today" could differ from the `app_tz(user_id)` the SQL views use.
That is the bug class `dates.ts` exists to prevent: an evening training max
stamped with tomorrow's date, which `v_current_tm` then cannot see. The map
also grew by one entry per user for as long as the isolate lived.

### Decision: cache per request, not at module scope with a TTL

The cache now lives with the request. It is a module-level
`WeakMap<Db, { ownerId, tz }>` keyed by the `Db` handle. `lib/handler.ts`
builds that handle fresh for every POST through `dbFor` and never caches it.
Each entry also records the `ownerId` it was read for, and a lookup whose
owner does not match counts as a miss. So even a handle reused or changed
against the rules cannot get another person's zone.

Why per request and not a TTL:

- `docs/rules/coach-and-mcp.md` § MCP identity says nothing derived from a
  user id is cached at module scope. The old map was keyed correctly but broke
  that sentence. A `WeakMap` keyed by the per-request handle is side storage
  on that handle. It holds nothing once the request's handle is unreachable,
  and there is nothing to evict.
- Any TTL above zero leaves a window where this server and the views disagree
  about the date. The request is the shortest boundary that still lets one
  tool call use one zone throughout.
- The cost is small. `app_tz(user_id)` is one RPC: a primary-key read of
  `user_config` with an `app_config` fallback. It now runs once per MCP
  request that needs a date, instead of once per isolate. The tools that call
  `todayIso` already make one to six PostgREST calls each, so this adds one
  round trip at most. Within a request the value is shared, so a tool that
  calls `todayIso` and then `lib/prescriptions.ts` still makes one read.

### The bound

> A committed change to a user's `user_config.tz`, or to the `app_config`
> default, is used by every MCP request that starts after the commit.

Only a request already running when the change commits finishes on the zone it
read first. So staleness is at most the length of one request, which the edge
runtime's wall-clock limit caps (400 s at most on any plan). In practice a
request lasts seconds. Inside one request the zone is fixed, so a tool never
mixes two zones. The exception is `get_weekly_continuity`, whose two fresh
reads exist to notice exactly that case.

### Failure behaviour (unchanged in kind)

- An RPC error throws `dbError` and is not cached. A later call in the same
  request reads again, because a transient error should not spoil the rest of
  the request.
- A zone the runtime cannot use throws, names both config tables, and is not
  cached.
- A missing row falls back to `UTC`, as `coalesce(..., 'UTC')` does in SQL.
- Concurrent callers in one request share the one in-flight read.

### Tests (`supabase/functions/mcp-server/lib/dates.test.ts`)

- `BE-037: two users never share a cache entry`: two handles with different
  owners share one client. Each gets its own zone, and the RPC is called with
  each owner's id.
- `BE-037: a handle whose owner changed is never answered from the old
  owner's entry`: the owner check on the entry.
- `BE-037: a changed app_tz is used by the next request`: request 1 reads
  `UTC`, the stored zone changes, and request 2 for the same user (a new
  handle, as `dbFor` builds) reads `America/Los_Angeles`.
- `BE-037: one request reads the zone once`: repeated `appTz` and `todayIso`
  calls on one handle make one RPC, concurrent calls included.
- `BE-037: a failed read is not cached`: an error and then success on the
  same handle. The second call reads again and returns the zone.
- `BE-037: an unusable zone is not cached`.

## Part 2: feedback request idempotency (BE-043)

### What was there

`submit_feedback` inserted a server-generated row on every call. A client that
retried after an ambiguous failure, such as a timeout or a dropped connection
after the commit, filed the same report twice.

### Interface

- New optional tool argument `operation_id`: a UUID (`z.string().guid()`). The
  name matches the existing retry key on `upsert_program` and
  `repeat_planned_workout`. It is deliberately not `request_id`, because the
  guard's unexpected-error message already gives the model a server
  `request_id`. Retrying with that value would file a duplicate.
- New column `feedback.operation_id uuid` (nullable, no default) and a
  constraint `feedback_operation_unique unique (user_id, operation_id)` in
  `supabase/migrations/20261209200000_feedback_operation_id.sql`. The
  constraint covers the full column, not a partial index, so the NULLs of
  every report filed without a key never collide (Postgres default
  `NULLS DISTINCT`). It is also scoped by `user_id`, so two owners who send
  the same UUID file two rows and never see each other's.

### Behaviour

1. No `operation_id`: unchanged. Every call files a new report.
2. With `operation_id`, the tool inserts the row with the key. A fresh key
   returns the new id with `replayed: false`.
3. If the insert fails with `23505` on `feedback_operation_unique`, an earlier
   attempt with this key committed. The tool reads that row with
   `user_id = db.ownerId and operation_id = <key>`, so it reads the caller's
   own row and nothing else.
   - If the stored `kind`, `title` (trimmed), `detail` and `context` match the
     request, it returns the stored id, `created_at` and `replayed: true`, and
     writes nothing.
   - If they differ, it returns a `ToolError`: the key was already used for a
     different report, and a separate report needs a new `operation_id`. The
     second report is refused, never silently merged into the first, so
     separate intentional reports survive.
4. Any other database error is reported as before (`must`, `dbError`).

The insert runs first and the lookup only on conflict. One query covers the
normal case, and two concurrent retries cannot both insert, because the
constraint decides and the loser takes the replay path. `source` is provenance
and is not compared.

### Database rules checked

- **Sync:** `feedback` is in `sync.never_sync` ("bug reports read by the
  maintainer, not the app", `20261208010000_sync_changelog.sql`). No stream
  returns it, so a new column changes no stream's shape and needs no
  `sync.stream_changed`.
- **Bulk inserts:** the column has no default, so PostgREST's NULL-fill of a
  missing key equals the default. The MCP row builder still emits
  `operation_id` on every row (`null` when absent), as AGENTS.md requires.
  The PWA's outbox row needs no change.
- **RLS:** unchanged. The owner-only select, insert and update policies cover
  the new column. There is still no delete policy.
- **Export:** the personal export pages `select=*` per catalogue table, so the
  column is exported with no catalogue change.
- **Append-only migrations:** a new numbered file in the
  `20261209200000` range assigned to this branch, dated after the newest sync
  migration.

### Tests

`supabase/functions/mcp-server/tools/feedback.test.ts` uses a small stateful
fake of the `feedback` table that enforces the unique constraint per
`(user_id, operation_id)` and answers `23505` as PostgREST does:

- `BE-043: an identical operation_id replay returns the same feedback id`:
  two calls, one row, the same id, and `replayed` false then true.
- `BE-043: separate reports without operation_id both survive`, including
  identical titles: no title suppression.
- `BE-043: separate reports with different operation_ids both survive`.
- `BE-043: reusing an operation_id for a different report is refused, not
  merged`: one row stays and the error names the fix.
- `BE-043: the same operation_id from two owners files two rows`: each
  owner's replay returns their own id, never the other's.
- `BE-043: the row builder always emits operation_id`: `null` when absent.
- `BE-043: a non-UUID operation_id is rejected before storage`.
- `BE-043: a database error other than the key conflict is reported, not
  replayed`.

`scripts/validate-db.mjs`, feedback section, against the real migrations:

- `feedback operation_id is unique per owner, NULLs never collide`: a second
  row with the same `(user_id, operation_id)` is rejected with `23505`. The
  same key under another owner is accepted. Two keyless rows from one owner
  are accepted.

## Verification

```bash
cd supabase/functions/mcp-server && deno check index.ts && deno test --allow-env --allow-net
cd supabase/functions/coach && deno check index.ts && deno test --allow-env
node scripts/build-exercise-seed.mjs && node scripts/check-invariants.mjs --base origin/main
node scripts/write-inventory.mjs --check
node scripts/validate-issue-register.mjs
npx -y -p node@22 node scripts/validate-db.mjs
npx -y -p node@22 node scripts/check-selects.mjs
npx -y -p node@22 node --test scripts/sync-pull.test.mjs
```

## Register

`BE-037` and `BE-043` move from `deferred` to `completed_code` in the same
change, with source and test evidence and a `status_history` entry. Their
sections in `2026-10-03-feedback-backend.md` record the receipt. Live acceptance
stays pending: no hosted request was made against production.
