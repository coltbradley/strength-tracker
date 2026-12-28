# Offline, identity and device state (PWA)

Rationale behind the one-line rules in `AGENTS.md`. Moved here verbatim from
AGENTS.md on 2026-12-07 (ST-73); the binding summary stays in AGENTS.md.

## Idempotent client writes

- All client writes carry client-generated UUIDs; replay is idempotent
  (`on conflict do nothing`). Do not break this.
- Each outbox item also carries a durable `mutation_id` (ST-88): the same id
  for every retry of the same bytes, so a lost response replays the server's
  first answer; a NEW id when the bytes are rewritten or a dead item is
  retried, because the server ledgers a refusal under the old id and refuses
  the same id with other args (`mutation_id_reused`). The row's own UUID still
  makes a write that did land a no-op.
- The end-to-end proof is `scripts/write-fault-matrix.test.mjs` (ST-29): a fault
  at every request, then a read-back by UUID. A new kind of failure goes in there.
- The ledger keeps 400 days (`client-mutations-purge`, ST-185), and no outbox
  bounds how long it may resend, so the row's UUID is what keeps a resend past
  the window safe: the server finds no ledger row, runs the mutation again,
  changes nothing and answers `accepted` (`replayed: false`). That is why every
  queued mutation inserts `on conflict do nothing` or updates last-write-wins
  on a client stamp, and a new queued update mutation must too
  (`docs/decisions.md` 2026-12-08, "Low database findings C-5 to C-7").
- A queued DELETE of a row that is gone is `accepted` with `deleted: false`
  (ST-152), never `parent_missing`, which no retry could clear. A row that is
  absent, already deleted or another account's gets that one answer. An edit
  or a void still answers `parent_missing`. So a client sends a delete behind
  the insert it depends on; the server no longer holds it back.
- A last-write-wins mutation answers `current` only when its own VALUE is the
  stored one, not just its stamp; on a stamp tie the loser is told
  `superseded` (ST-118).

## Calendar days

- Calendar days are per user: `app_tz(user_id)`, defaulting to `app_config.tz`
  then UTC. Views pass the user_id OF THE ROW they bucket, not `auth.uid()`,
  so the answer is the same on the PWA and service-role paths. The PWA keeps
  using the device clock — the phone travels with the lifter — but that day has
  to be a value that KEEPS UP with the clock, never one read during render. An
  installed PWA is not a page load: iOS suspends and resumes it with the same
  heap, so a screen left open on Monday evening still offered MONDAY's Start
  button on Tuesday and filed the whole workout against Monday's planned day.
  `useLocalToday` watches a midnight timer, `visibilitychange` and `online`,
  none of which is sufficient alone, and computes the boundary from the
  calendar date so DST lands on the real one. The day-change re-run of
  reconciliation must stand down while this device holds a LIVE session, or a
  23:50 start is auto-completed at its last logged set out from under someone
  still lifting.

## Queued writes carry their owner

- Every queued write carries the id of the user who made it. The flusher HOLDS
  another user's items rather than replaying them (payloads leave `user_id` to
  the DB default, so replaying as the wrong user would misattribute a set
  permanently — `sets` is append-only). Held, never dropped. An UNKNOWN
  identity holds too: `getCurrentUserId()` returns null for "signed out" and
  for "not known yet" alike, and "not known yet" is the state the app BOOTS
  in — start() flushes after two IndexedDB round trips while identity is a
  network token refresh. Treating null as permission is how one person's set
  reaches another's log. Because holding is only safe if something un-holds
  it, `start()` also re-runs the queue when identity arrives.
- The identity check and the token are one decision (audit A-7, #124). The
  flusher checks the identity mirror, but supabase-js reads the token later,
  inside the request, so a session that flipped in between would carry one
  account's queued write under another's token. Both transports (the direct
  write and `apply_mutation`) therefore read the session once, compare the
  access token's own `sub` with the item's owner, and send with exactly that
  token as an explicit Authorization header (`pwa/src/lib/ownerToken.ts`). A
  mismatch sends nothing and answers `other_account`, retryable, so the next
  pass HOLDS the item; it is never dead and never acknowledged. A token that
  is not a readable JWT is left to the server. The iPhone does the same
  (`HTTPClient.send(_:owner:)`, ST-160).

## A 401 whose refresh threw

- A 401 whose refresh THREW is not a 401 whose refresh returned false. Only
  the second is an answer; the first means we never found out, and must stay
  retryable. The refresh is attempted once per flush, so treating a timeout as
  a verdict dead-letters the whole queue for a transient condition.

## Null session with a retryable error

- For the same reason, a null session carrying a RETRYABLE error is not a
  sign-out. `getSession()` tries to refresh an expired token and, when it
  cannot reach the server, returns `session: null` with an error — the same
  shape as a real sign-out, which put a lifter in a basement gym on the Login
  screen and HELD every write she queued. `pwa/src/lib/persistedSession.ts`
  reads the session auth-js has on disk so `useAuth`, `currentUser` and the
  outbox transport can tell "no" from "we could not ask". That fallback is
  IDENTITY, NEVER AUTHORIZATION: it answers whose data this device is holding
  so the shell renders and the outbox stamps an owner, and every request still
  carries the real token and is still refused by the server if that token is no
  good. It reads the auth library's private storage key, which is a coupling,
  so it is deliberately loose about it — any unexpected shape, any unreadable
  store, any missing refresh token returns null and puts the app back on the
  old behaviour.

## Cached reads: no answer vs no

- A cached read tells "the server never answered" apart from "the server said
  no". `fetchWithCache` serves the device cache in BOTH cases, because a stale
  plan beats a blank screen in a gym, but only the first is offline. postgrest-js
  marks a fetch that got no response with an EMPTY error code; anything carrying
  a SQLSTATE or PGRST code is an answer, and an answer of no is REPORTED (once
  per message per 30 s, so seven views over one broken column are one toast)
  and shown as "couldn’t refresh", never as "offline". `throwIf` throws
  `QueryError` with the code intact for exactly this reason: collapsing it to
  `Error(message)` is how a missing view column would have read as a basement
  on every device with a cache, while Report-a-problem said RECENT ERRORS: none.

## Device cache owner

- The device cache belongs to one user, tracked by a localStorage marker, and
  is cleared when that changes. Cache keys are NOT namespaced by user on
  purpose: one marker has one place to be wrong, forty key builders do not.

## Settings, synced exercise prefs and fuel presets

- Settings are DEVICE-LOCAL, with two exceptions. They are in a typed registry
  (`pwa/src/lib/settings.ts`) behind a versioned envelope; migrations there are
  additive too. Global settings (plate and bar inventories, display unit, load
  steps, rest defaults, display) never sync and there is no `user_settings`
  table; adding one needs a decision entry. The first exception is the per-exercise
  `ExercisePref` (base weight, plates vs stack, one vs two dumbbells, rest,
  step, unit): since 2026-10-01 (`docs/decisions.md`) it syncs PER USER through
  `exercise_prefs` (20261001000000). Written by the PWA ONLY, through the
  outbox (merging upsert on `(user_id, exercise_id)`, owner RLS, no delete
  policy: clearing is a tombstone row of nulls), last-write-wins on a
  client-stamped `updated_at` that a trigger enforces, so an older replay is a
  no-op. Prefs carry an owner on the device and are dropped, never uploaded,
  when a different account signs in (`pwa/src/lib/exercisePrefsSync.ts`). It is
  presentation only: no view, derived metric or MCP tool reads it, and none
  may.
- The second exception is the athlete's fuel presets, `fuel_presets`
  (20261209100000, TP-10, `docs/decisions.md` 2026-12-09): a label and what
  one holds (carbohydrate in g, and since 20261228100000 fluid in ml and
  sodium in mg, both optional), tapped to build a run's totals. They sync because a preset made on the phone after one run must be
  there after the next, on whichever device asks. An owner table in the
  `my_endurance` stream, written only from the athlete's own session, so no
  service caller (the MCP server, the coach) can put a label on the prompt.
  No merge rule is needed: a row is fixed once written (an edit is a retire
  plus a new preset), and `retired_at` is stamped once and kept, so a stale
  copy replayed from another device, or a second retire, is a no-op and
  never a dead queue item. No delete policy. The annotation stores the total,
  never a reference to a preset, so retiring one changes nothing already
  logged. A third synced setting needs a decision entry.

## App updates never lose device data

- App updates must never lose device data: the IndexedDB database
  ("strength-log") holds unsynced sets in the outbox. Version bumps must be
  strictly additive (see the comment in `pwa/src/lib/db.ts`); never rename
  the database, delete stores, or clear storage in an update path. Postgres
  migrations are equally append-only once deployed. The same rule governs the
  SERVICE WORKER: `registerType` is "prompt", never "autoUpdate", because
  autoUpdate plus `registerSW({immediate:true})` reloads the open page the
  moment a build lands — mid-set that takes the staged reps, the load and any
  half-typed note. But a waiting worker also has to be NOTICED: the browser
  only looks on registration, so main.tsx checks on every return to the
  foreground and hourly, and applies immediately when no session is open.
  While one is open it waits for the session to CLOSE, re-checking on every
  visibility change and every minute (`pwa/src/lib/swUpdate.ts`). It used to
  apply on the next hide, and a phone locked between sets is a hide, so that
  reloaded workouts mid-set (A-04). Deferring without checking is how a
  shipped build sits unnoticed for days; that has happened once.

## Persistent storage

- The outbox is the only copy of an unsynced set, and WebKit clears IndexedDB
  after about a week idle, so `navigator.storage.persist()` is requested at
  startup. Best-effort and never awaited on the boot path.

## An answer that is not PostgREST's

- A captive portal's or proxy's own page has no CORS headers, so the browser
  hides it and supabase-js reports a network error: retryable (checked in
  Chromium, ST-30). A bare 403/404 the app can read comes from something that
  answers with CORS headers; it is dead with Retry offered, never dropped.
- postgrest-js rewrites a 404 with an EMPTY body to success (204, no error).
  PostgREST answers the transport's direct writes with 200 or 201 only, so
  `directWriteError` in `pwa/src/lib/sync.ts` reads a 204 there as that 404.
  Without it the write left the queue unsaved. A new direct write whose real
  success IS a 204 (an update that does not ask for its row) must not use it.

## The visible queue

- Because it is the only copy, the queue is VISIBLE (`OutboxSheet`): every
  waiting write, its state, its age, and the reason a held one is held. Two
  functions answer two different questions and must not be merged. `classify()`
  decides what the flusher does with a failure in the moment; `deadKind()`
  decides what a Retry button may PROMISE, from the recorded code and status
  rather than from the message text. Auth, a policy refusal and a missing
  ancestor row are retryable (the ancestor is usually the session insert
  sitting ahead in the same queue); a constraint violation is not, because the
  same bytes get the same answer, and a button that cannot work is worse than
  no button. A SERVER fault (`isServerFaultCode`: class 42 except 42501, 0A,
  38, 39, 2F, P0 except P0001/P0002) is the opposite case: dead, so a server
  bug does not stall every write behind it, and retryable, because a fixed
  server answers differently (ST-88; the mutation dispatcher never ledgers
  one). Retry looks only at DEAD items, which is what structurally keeps
  it from replaying a HELD one under the wrong identity.
- 42501 is two things, and the code alone cannot tell them apart. A
  row-level security policy refusing the row (ST-137's private exercise) or
  this repo's own `raise ... using errcode = '42501'` ("planned workout not
  found") is a VERDICT: ledgered `rejected/42501`, and the same id replays it.
  Any other 42501 is the engine refusing the SERVER's own code a privilege
  ("permission denied for table ...", "... for function ...", "must be owner
  of ..."): after M5, that is what a mutation path reaching a table
  `app_mutator` was never granted looks like. The dispatcher
  (`mutations.is_server_fault(sqlstate, message, context)`, 20261208030000,
  ST-150) answers it `retry/42501`, never ledgered, so the same mutation id
  lands once a migration restores the grant; ledgering it would have killed
  that write on every phone that sent it, for good. It tells them apart by HOW
  the error was raised, not by a list of privilege messages: a 42501 whose
  message says `violates row-level security policy`, or whose innermost
  PG_EXCEPTION_CONTEXT line is a PL/pgSQL `at RAISE`, is a verdict; every
  other 42501 is a fault. The verdict side is ours and closed, the engine's
  privilege wording is open and changes across Postgres majors, and a misread
  verdict is only retried, never lost. Keep a re-throw a bare `raise;`, which
  keeps the original context; a new `raise ... '42501'` makes anything a
  verdict. The PWA transport reads `retry/42501` exactly as the direct write
  reads the same missing grant (42501, 403): dead and 'blocked', so the queue
  keeps moving past it and Retry runs it once the grant is back.

## unsupported: the PWA falls back, native holds

- `apply_mutation` answers `unsupported`, never ledgered, when it will not
  run a mutation's name and version: too old, too new, unknown, or switched
  off by deleting its `mutation_versions` row (the operator's kill switch).
  The PWA transport answers `unsupported`, and a missing `apply_mutation`
  (PGRST202), by sending the same write straight to the table, and only while
  the signed-in account is still the item's owner
  (`pwa/src/lib/mutationTransport.ts`). So in the PWA the kill switch
  REROUTES writes around a broken mutation function; it does not stop them.
  That is intended (`docs/decisions.md` 2026-12-07, "Kill switch"): until M5
  revokes the table grants, the direct write is the path the PWA used before
  mutations, and the switch exists to take a broken mutation function out of
  the path, not to stop lifters logging. It ends at M5, when no direct path is
  left. The header of `pwa/src/lib/mutations.ts` once said the PWA HOLDS an
  `unsupported` write; it never did (audit E-1, ST-184).
- The native apps have no direct-write path, so they decide this up front, and
  the decision is HELD: an `unsupported` mutation stays in the log as `held`
  with its code (and `min_version` / `max_version` when the server sends
  them), visible in the queue sheet and included in export, never `dead` and
  never deleted. It is retried without a tap, under the SAME mutation id (the
  server ledgered nothing): on every app update, on return to the foreground,
  and on a capped backoff. Mutations that do not depend on it keep flowing,
  as they do past a dead one. Its copy says what will fix it (an app update
  when the server says the version is too old; the server otherwise), never
  that it failed.
- Why held and not the alternatives:
  - Not a direct write: native has no table path to fall back to, and building
    one means a second write path whose grants M5 removes, which skips the
    checks a mutation function exists for (strict args, parent checks,
    `not_a_correction`, owner match). With no path around it, the kill switch
    means "stop and wait" on native, and held is exactly that.
  - Not dead: nothing about the row is wrong. Dead is a judgement on the
    write, and its only recovery is a manual Retry that rotates the id. A
    version gap or a paused mutation is the SERVER's state and changes without
    the lifter, so dead would park every queued write behind a button nobody
    knows to press (audit E-1's M5 failure mode).
  - Held is what the native spec's versioning rule already says ("a client too
    old to upcast holds them and asks for an update") and what held already
    means here: safe, not sendable yet, waiting on a condition outside the
    payload.
- The PWA loses its fallback at M5. The M5 plan
  (`docs/superpowers/plans/2026-12-07-m5-grant-revoke-and-legacy-drain.md`,
  step 3 of the revoke) currently makes `unsupported` a dead "blocked" item
  there; the reasoning above argues for held in the PWA too, and that plan is
  where it is decided.

## Sign-out copy

- Sign-out copy must match what sign-out actually does. It claimed for a while
  that signing out discarded the queue and that this was its only copy; nothing
  in that path touches the outbox (`cacheClearAll` drops the kv cache and the
  coach thread), while the half that IS destructive, the cached log, went
  unmentioned. An over-warning about the safe half and silence about the
  dangerous one is worse than no copy at all.
