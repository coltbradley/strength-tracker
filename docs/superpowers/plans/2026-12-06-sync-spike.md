# Sync spike: local-first core on the real schema

- **Branch:** `feat/native-local-first` (spike code on `spike/native-sync`, never merged as is)
- **Spec:** `docs/superpowers/specs/2026-12-06-native-local-first-design.md`
- **Tracking:** Linear, project "Native apps on a local-first core", milestone M3
- **Prerequisites:** spec approved (ST-83) and hosting decided (ST-85); without
  a hosting decision the spike runs self-hosted. It does not wait for the
  production deploy because it is local only.
- **Build order:** this is milestone M3 (spec section 11). It runs alongside M2;
  S0 and S11 are shared with M2 and done there first.
- **Output:** a written go/no-go in `docs/decisions.md` with evidence for every
  criterion below. The spike proves or kills the design; it does not build the
  app.

## Ground rules

- **Local only:** `supabase start` plus a local sync service, seeded with
  production-shaped synthetic data (two users, a third user's custom exercise,
  about 30,000 sets per user). No production data and no production credentials.
- **Two candidates, both built:**
  - (A) PowerSync Sync Streams for downloads;
  - (B) our own pull through PostgREST with a trigger-fed change log.

  The upload side (our mutation log) is shared.
- **Swift package:** a throwaway `spikes/native-sync/` with a SwiftUI shell that
  runs on the iOS simulator and a real iPhone. A Watch target is added for S9.
- **Evidence per criterion:** a test or script, its output, and a one-line
  verdict.

## Tasks

### S0. Write inventory (shared with M2)

Grep every write path into `docs/superpowers/specs/native-write-inventory.json`:
- `.from(...).insert|upsert|update|delete`;
- `.rpc(...)`;
- every outbox `table:`, in `pwa/src` and `supabase/functions`.

Add a script that fails when a write path is missing.

**Done when:** it runs locally CI-style and the spec catalogue reconciles.

### S1. Read boundary

For (A), write the Sync Streams in spec section 6, then a parity test for users
A and B and user C's custom exercise. For each user, the rows delivered must
equal what RLS lets that user `SELECT`, including:
- discarded rows;
- hard-deleted rows disappearing;
- seeded vs custom `exercises` via `exercise_owners`;
- `coach_observations` without `evidence`;
- none of the never-sync tables.

For (B), the same test runs against the pull RPCs.

**Done when:** both pass, and both fail when a filter is deliberately broken.

### S2. Initial sync and size (phone and Mac)

Measure the cold first sync of 30,000 sets plus the library on Wi‑Fi and on
throttled LTE (Network Link Conditioner), for (A) and (B). Record the on-disk
size and the time to first usable screen (today's plan plus the last session).
The Watch never runs a full sync (see S9).

**Done when:** first usable screen in under 5 s on LTE, with the rest
backfilling in the background. Bucket and parameter limits checked for (A).

### S3. Mutation path

Build:
- the `mutations` schema and the `app_mutator` role (definer, non-owner, not
  BYPASSRLS);
- the `client_mutations` ledger;
- `log_set` and `correct_set`, with `sets.replaces_set_id` and target locking;
- the separate GRDB mutation-log file;
- the overlay;
- the synced ledger stream used as the overlay watermark;
- the local `v_live_sets` port, using ATTACH across the two files.

**Done when:**
- A logged set shows "On this phone" immediately and "Saved" on the server's
  acknowledgement.
- Killing the app mid-upload loses nothing.
- A replay is a `duplicate`.
- Each overlay entry drops exactly when its ledger row arrives, for an insert
  (`log_set`), an update (`patch_session`) and a delete (`delete_bodyweight`).
- RLS still refuses a cross-user write inside a mutation.
- `validate-db` passes with the role's privileges asserted.

### S4. Refusals keep their payload

Force a 23514 load mismatch on `log_set`.

**Done when:**
- The entry is `dead`, still present after several checkpoints, visible and
  exportable.
- A device that lost the HTTP response learns `rejected` from the synced ledger.
- A dependent `set_set_note` becomes `dead` (`parent_dead`).
- An unrelated `check_in` behind it uploads.

### S5. Downloads never freeze

With a dead head item and a held item in the log, edit the plan through MCP
(`update_planned_workout`). For (A), also assert that the engine's own CRUD
queue is empty at all times: synced tables refuse local writes, and the upload
hook asserts emptiness.

**Done when:** the edit reaches the device within 5 s while the log still holds
the bad items.

### S6. Correction edge cases

Cover:
- correcting a never-sent set (compacted in place);
- correcting a `sending` set (a dependent `correct_set` is appended);
- correcting a dead set (repair path);
- two devices correcting one set offline (the second gets `already_corrected`,
  both versions are shown, never two live replacements).

**Done when:** each case passes against PGlite and the local stack.

### S7. Identity

Cover:
- two accounts on one device, each with a pending log;
- a token that expires offline;
- a refresh that throws, versus a refresh that answers "no".

**Done when:**
- no mutation is ever sent under the wrong JWT;
- the throwing refresh leaves the queue held, not signed out;
- the "no" asks for sign-in and keeps the log.

### S8. Views

Port `v_plan_workouts` and `v_resolved_prescriptions` to SQLite, using the
synced `user_config`/`app_config` for the day, and port live e1RM/PR as display
only. Write the PGlite-fixture parity tests. Prototype one RPC-and-cache metric
(`v_e1rm` history).

**Done when:** parity holds across a DST boundary and a timezone change.

### S9. Watch

Build the Watch with:
- its own Supabase session, minted through the phone at pairing;
- its own mutation log;
- a session snapshot from the phone;
- HealthKit workout mirroring as the live relay;
- direct HTTP upload (no WebSockets, no sync engine).

**Done when:**
- sets logged with the phone switched off upload afterwards with no duplicates
  and nothing lost;
- phone and Watch rotate refresh tokens repeatedly without revoking each other;
- battery and latency are noted.

### S10. Replication safety (A only)

Stop the sync service for an hour while writes continue.

**Done when:**
- WAL retention stays bounded (`max_slot_wal_keep_size` or the Supabase
  equivalent);
- an alert fires on slot lag;
- the service catches up with no gaps;
- accepted sets show "Saved" throughout.

### S11. Shared vectors (shared with M2)

Build the vector recorder. Generate JSON vectors from `buildSetLoad`,
`stageLoad`, `isNoopCorrection`, `formatLoad`, `sessionFocus` and e1RM, then run
them in the Swift port.

**Done when:** Swift and TypeScript agree on every vector, and the load vectors
pass the PGlite trigger.

### S12. Build the runner-up (B)

Build:
- a per-user change log fed by triggers, with an `xid8`/snapshot-xmin
  watermark;
- tombstones for hard deletes;
- Realtime Broadcast pings;
- the GRDB apply loop.

Run S1–S8 against it.

**Done when:** the go/no-go compares (A) and (B) on correctness, security
surface (RLS as the only boundary vs a second filter layer), operations
(replication slot, extra service, licence), latency and code size.

### S13. Locked-device logging

From a Lock Screen `LiveActivityIntent`, log a set on a locked phone with the
log under `completeUntilFirstUserAuthentication`.

**Done when:** the write commits, and the same test fails with `complete`
protection.

## Decision

The decision entry states:
- the engine, (A) or (B), and hosting if (A);
- the view classification;
- the `app_mutator` role design;
- any spec changes the spike forced.

Then M4 starts.
