# spikes/native-sync: server half of the sync spike

This is throwaway spike code for ST-87, and it is **never merged as-is**. Read `FINDINGS.md` for the
results and recommendation, and `docs/S10-replication-safety.md` for the replication-slot notes.

Nothing here touches `supabase/migrations/`. Each test replays the real migration chain, then layers
the spike SQL in `sql/` on top.

## Layout

| Path | What |
| --- | --- |
| `sql/00_realtime_shim.sql` | Test-only stand-in for `realtime.send` (records calls) |
| `sql/10_mutations.sql` | `app_mutator`, `client_mutations` ledger, `mutations.apply` (shared by A and B) |
| `sql/20_changelog.sql` | Candidate (B): change log, routing triggers, `sync.pull`, Broadcast ping |
| `powersync/sync-config.yaml` | Candidate (A): Sync Streams |
| `powersync/run.mjs` | Starts the real PowerSync service in Docker against local Postgres; minimal `/sync/stream` client |
| `lib/` | Boot (PGlite or Postgres), fixtures, the synced-table manifest, the RLS parity harness |
| `test/` | `node --test` suites |
| `bench/` | 30k-set initial sync for (A) and (B); S10 slot experiment |
| `results/` | JSON the findings quote |

## Run

```bash
npm install
```

PGlite-only suites. These need no services and are the part CI could run:

```bash
node --test test/b-pull.test.mjs test/a-streams-eval.test.mjs test/mutations.test.mjs
```

The concurrency suite and the live PowerSync suite need real Postgres 16 with logical WAL. Without it
they **skip**. The spike used a throwaway cluster on port 54329 with trust auth:

```bash
/usr/lib/postgresql/16/bin/initdb -D /var/tmp/stpg -U postgres --auth=trust
```

```bash
printf "wal_level = logical\nport = 54329\nlisten_addresses = '127.0.0.1'\n" >> /var/tmp/stpg/postgresql.conf
```

```bash
/usr/lib/postgresql/16/bin/pg_ctl -D /var/tmp/stpg -l /var/tmp/stpg.log start
```

Set `SPIKE_PG_URL` to point somewhere else. The live suite also needs Docker and the
`journeyapps/powersync-service` image. The container uses `--network host`, so it reaches the cluster
above.

```bash
npm test
```

Benches. Each writes to `results/`:

```bash
node bench/initial-sync-b.mjs
```

```bash
node bench/initial-sync-a.mjs
```

```bash
node bench/s10-slot.mjs
```

Notes:

- `s10-slot.mjs` changes `max_slot_wal_keep_size` with `ALTER SYSTEM`, then resets it to 64 MB.
  **Run it only against a throwaway cluster.**
- Every secret here is generated per run: a random HS256 key for the PowerSync JWTs, and placeholder
  passwords that trust auth ignores. None is committed. There is no production access anywhere.
