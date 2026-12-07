# Native sync spike, server half: findings

Linear ST-87. Plan: `docs/superpowers/plans/2026-12-06-sync-spike.md`, tasks S1, the server part of S3,
the server part of S5, S10 and S12. Spec: `docs/superpowers/specs/2026-12-06-native-local-first-design.md`
§§2–4 and 6. Branch: `spike/native-sync-server`.

This is spike code: it is never merged as-is. The Swift client half (GRDB apply loop, overlay, ATTACH,
S13) has not been run, so every client-side "done when" in the plan is still open.

## What was built and run

| Plan item | Artifact | Ran against |
| --- | --- | --- |
| S1 read boundary, (A) | `powersync/sync-config.yaml`: 10 Sync Streams (edition 3), covering the five in spec §6 plus `my_config`, `app_config`, `my_mutations` and split `library` / `my_custom_exercises` | **The real PowerSync service** (Docker, Open Edition, v1.29.1) replicating Postgres 16, plus a PGlite evaluator that CI can run |
| S1 read boundary, (B) | `sql/20_changelog.sql`: trigger-fed change log, `sync.pull` | PGlite (full migration chain) and real Postgres 16 |
| S3 mutation path (server) | `sql/10_mutations.sql`: `app_mutator`, `client_mutations` ledger, `mutations.apply` with `log_set`, `correct_set` and `start_session` | Both |
| S5 downloads never freeze (server) | A plan edit through `replace_planned_workout_prescriptions` as `service_role`, with rejected items in the ledger | Both |
| S10 slot safety, (A) only | `bench/s10-slot.mjs`, `docs/S10-replication-safety.md` | Real PowerSync and Postgres 16 |
| S12 runner-up (B) | Change log, xid8 watermark, tombstones, paging, Broadcast ping | Both, with concurrency on real Postgres |

`npm test`: **28 tests, 28 passed.** That covers the PGlite suites, the real-Postgres concurrency
suite and the live PowerSync suite.

## Results

### Correctness

Both candidates passed the same parity bar for users A, B and C, initially and after waves of
mutations. The bar is that the rows delivered equal what RLS lets that user `SELECT`. It covers:

- discarded rows delivered;
- hard deletes disappearing (bodyweight, template, coach memory, a custom exercise);
- C's custom exercise visible only to C, then moving to A when ownership moves;
- `coach_observations.evidence` never shipped;
- a global library rename reaching everyone;
- none of the 14 never-sync tables.

Each harness was shown to **fail on purpose**. For (A), three broken streams in the evaluator plus a
live instance with `sets` unfiltered (6 foreign rows caught). For (B), a broken stream filter, a
broken RLS policy plus routing, and a mis-routed change entry.

| | (A) PowerSync | (B) own pull |
| --- | --- | --- |
| Out-of-order commits | Handled by logical replication (commit order) | **Proven on real PG16:** a transaction that commits late is caught by the `pg_snapshot_xmin` watermark. Stress test: 8 writers × 40 transactions with random holds and 10% rollbacks while a device pulls: **0 missed** of about 290. A naive `seq` cursor beside it missed **87–146** in every run. |
| Hard deletes | REMOVE ops | Compacted entry, current row missing, so a tombstone |
| Resumable paging | The engine's checkpoints | Proven: interrupted after every page, resumed, parity. Transactions are never split across pages (an extension is capped at 4× page size). |
| Ledger as overlay watermark | **Proven live:** the checkpoint that delivers a `client_mutations` row also delivers its set | Proven: same page |
| S5 (plan edit with dead items in the ledger) | 27 ms commit to checkpoint | Under 5 s (the pull is immediate; the ping drives it) |
| Recovery from its own failure | Lost slot: self-heals by re-snapshotting everything, with a stale window meanwhile (below) | No slot. A device's state is a cursor, and a bad cursor means a re-pull. |

### Security surface: the core difference

- **(B) keeps RLS as the only read boundary.** `sync.pull` is SECURITY INVOKER. The change log stores
  **no row data**, only (recipient, table, pk, txid). Rows are read through RLS at pull time, and a row
  RLS hides comes back as a tombstone. A routing bug in a trigger can leak at worst **a primary key**
  (a UUID) to the wrong user. It cannot leak content. The test "mis-routed entry → tombstone" proves
  exactly that. The definer surface is two trigger functions in a `sync` schema, with execute
  revoked, plus the ping. Nothing new is definer in `public`, so the empty `validate-db` allowlist
  holds.
- **(A) makes the stream YAML a second authorization boundary.** The service replicates with a
  `BYPASSRLS` role and decides who gets what from `auth.user_id()` filters in the YAML. A one-line
  mistake ships **whole foreign rows**, and the live test shows it does. The mitigations are real:
  the parity test (runnable in CI through the evaluator, and against the live service in Docker),
  repo-reviewed YAML and self-hosting. But the boundary exists, and every future table is a new
  chance to get it wrong. It also puts a full copy of all users' synced data in a second datastore,
  the bucket storage. That datastore needs its own backups, encryption and deletion story. Account
  deletion (spec Q3) has to reach it too.
- **Shared by both:** the `app_mutator` write path. Findings:
  1. Policies are `to authenticated`. So `app_mutator` needs `grant authenticated to app_mutator with
     inherit true`; on PG16+ inheritance is per grant. With NOINHERIT every write is denied.
  2. `SELECT … FOR UPDATE` checks the UPDATE policy. `sets` has none, deliberately (append-only). So a
     mutation **cannot row-lock the set it corrects.** The primary key on `set_voids.set_id` is the
     lock instead: a second correction gets 23505, which maps to `already_corrected`. The plan's
     "target locking" should be read as this.
  3. The ledger insert commits in the same transaction as the data. Rejections recorded are class 22,
     class 23, 42501 and P04xx. Anything else is re-raised, so the client retries. A 23514 rejection
     reaches a device that lost the HTTP response through the synced ledger, in both candidates.
  4. RLS still refuses a cross-user write inside a mutation (42501, recorded as `rejected`).

### Operations

| | (A) | (B) |
| --- | --- | --- |
| New moving parts | A sync service (container), its bucket storage (Postgres or MongoDB), a logical replication slot, a publication, a BYPASSRLS replication role. Or PowerSync Cloud, Pro from $49/month, which puts health data with a third party. | Two tables and two triggers' worth of SQL in the existing database; Supabase Realtime Broadcast (already in the platform) |
| Licence | Server is FSL, converting to Apache 2.0 after 2 years; SDKs Apache/MIT (spec §14, not re-checked here) | None beyond Supabase |
| Failure blast radius | Slot loss with `max_slot_wal_keep_size` set: the database keeps accepting writes; the service re-snapshots everything (**under 95 s at about 37,000 sets**, growing with the whole database); devices read stale data meanwhile and must reconnect. Without the setting, a dead service fills the disk and takes the strength app down with it. **Setting it is mandatory** (S10 doc). | No slot. The change log grows with **rows, not WAL**: about 12 MB per 43,500 entries, compacted per pk. Retention means pruning entries older than the oldest live cursor, or forcing a re-pull. Not built. |
| Catch-up after a short outage | 45 s for about 6,000 sets of backlog (not profiled) | None: the pull reads current rows |
| Write-path cost | None on the database | Every synced write runs a definer trigger: one upsert per recipient plus a deduplicated `realtime.send`. Not benchmarked under load. |
| Realtime | Built in (streaming HTTP) | Broadcast ping from `realtime.send` (one per recipient per transaction, proven with a shim). Delivery itself relies on Supabase Realtime, which also uses replication: **untested here**, because Realtime is not in the local stack. If the ping is lost, a device catches up on its next pull (foreground, timer, push). |

### Latency (a 30,000-set user: 1,500 sessions, about 43,500 synced rows; local, same host)

| | (A) PowerSync | (B) pull, PG16 | (B) pull, PGlite |
| --- | --- | --- | --- |
| Full initial sync | **1.3 s** (service already warm with the snapshot) | 1.85 s (p1000) / 1.70 s (p5000) | 3.3 s / 2.2 s |
| Bytes on the wire | **4.2 MB gzip** (32.7 MB decoded) | **2.1 MB gzip** (23.7 MB JSON) at p1000 | same |
| First usable screen | Stream priorities (config 0, plan and training 1) | 221 ms / 0.34 MB: config + plan group, then the last session straight through RLS | 456 ms |
| One new session, incremental | 144 ms commit to device | 6 ms server time per pull (plus ping delivery, untested) | 14 ms |
| Small edit, incremental | 21–306 ms commit to checkpoint | Pull is immediate after the ping | |

Device SQLite for this user is about 31 MB stored as JSON text, an overestimate; typed columns would
be smaller. (A) spends about 2× (B)'s wire bytes on an initial sync, because it sends op envelopes
and checksums.

### Code size (spike, lines, excluding node_modules)

| | Lines |
| --- | --- |
| (A) stream YAML | 101 |
| (A) service config template + Docker runner + NDJSON client | 24 + 167 |
| (B) change log, routing, pull, ping | 319 SQL |
| Shared: mutation path + ledger | 138 SQL |
| Shared: harness (boot, fixtures, manifest, parity) | 395 |
| Tests | 550 |

(A) is less code **we own on the server**, and needs an SDK on the client. (B) is about 320 lines of
SQL, plus a GRDB apply loop, plus retention we have not written. The spec puts that loop at a few
hundred lines of Swift; it has not been estimated against real code. The bigger code cost of (B) is
on the client: paging, cursor storage, tombstone apply and priority ordering. PowerSync's core gives
(A) those for free.

### Engine constraints found in (A)

- Every output row needs a single text `id`. Composite keys are concatenated
  (`user_id || '|' || exercise_id`) and `set_id AS id`. The client maps them back.
- All queries in one stream share one parameter pattern, so global data (`app_config`, the shared
  library) needs its own streams.
- `now()` is not allowed in stream queries, so time-windowed syncs (such as "last 90 days of
  ledger") are impossible. Retention has to be a delete job.
- `my_custom_exercises` uses a parameter subquery over `exercise_owners`, which makes **one bucket per
  custom exercise.** That is fine at today's scale. The service has a per-client bucket limit
  (its value was **not verified** in this spike) becomes a ceiling for a heavy custom-exercise user.
- Discarded and template rows **are** synced in both candidates, so that RLS parity holds. The client
  must apply `v_plan_workouts` / `v_live_sets` semantics locally. The same goes for unconfirmed coach
  injury proposals (`symptom_episodes.confirmed_at is null`), which RLS shows to the owner but the
  views hide.

## Recommendation

**Prefer (B), our own pull, unless the Swift half shows the client cost is high.** It is the
recommendation, not the decision; Colt makes the call.

Why:

1. **It keeps RLS as the only read boundary.** That is this repo's founding rule (AGENTS.md: "The PWA
   is not a trust boundary; Postgres RLS is"). The worst bug in (B)'s new code leaks a UUID. The worst
   bug in (A)'s new code leaks rows. (A)'s harness catches that, but only for tables and cases someone
   wrote a fixture for.
2. **No new stateful service and no slot.** Health data stays in one datastore with one backup and
   deletion story. The S10 work shows the slot is manageable, but it is the one thing in (A) that can
   take the strength app down (an unbounded slot) or silently serve stale data for minutes (a lost
   slot).
3. **Correctness is proven where it is hardest.** The xid8 watermark held under real concurrency in
   every run, and the naive alternative failed in every run. Paging, tombstones and routing are
   covered.
4. Performance is comparable: (B) is faster on server time and smaller on the wire; (A) is faster on
   wall-clock initial sync once warm.

What would flip it to (A):

- the Swift apply loop for (B) turns out large or fragile in S2–S8, given that PowerSync's SDK and
  core do that work;
- Broadcast delivery proves unreliable on the real Supabase stack;
- the trigger cost on the write path shows up under load.

Open before the go/no-go:

1. Run the Swift half against both candidates (S2–S8, S13).
2. Test the Broadcast ping on a real Supabase project (not prod) or `supabase start`.
3. Design and test (B)'s change-log retention.
4. Benchmark (B)'s trigger overhead during bulk import.
5. If (A) is chosen: profile the 45 s catch-up, verify Supabase's default `max_slot_wal_keep_size`,
   and confirm the bucket limit.

## Assumptions and caveats

- Everything is local; there are no network RTTs. The latency rows compare server-side cost only.
- PowerSync ran self-hosted, Open Edition, with Postgres bucket storage. Cloud was not tried.
- PGlite has one backend, so every concurrency claim comes from the real-Postgres suite.
- The Broadcast ping is shimmed: `sql/00_realtime_shim.sql` records calls, it does not deliver them.
- The S10 outage was compressed: a 48 MB budget and synthetic WAL, not an hour of real writes.
