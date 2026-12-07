# S10: replication-slot safety on Supabase (candidate A only)

Candidate (B) has no replication slot, so none of this applies to it.

Evidence comes from `bench/s10-slot.mjs` → `results/s10-slot.json`. The setup was the real PowerSync
service, Open Edition `journeyapps/powersync-service:latest`, which reports 1.29.1. It replicated a
local Postgres 16. A 48 MB `max_slot_wal_keep_size` stood in for production's value. The run was
compressed: no hour-long outage, just enough WAL to cross the budget.

## 1. Bound the WAL a dead consumer can pin

- **Setting.** `max_slot_wal_keep_size` is the per-slot WAL retention limit. Postgres defaults it to
  `-1`, which means unlimited. With an unlimited setting, a stopped sync service fills the database
  disk. That takes the database down for the PWA, MCP and coach alike. It is the one failure that
  turns a sync outage into a strength-app outage, and AGENTS.md forbids that ("the endurance half may
  never become a dependency of the strength half", and the same logic applies to sync).
- **Supabase.** The docs list `max_slot_wal_keep_size`, `max_replication_slots`, `wal_keep_size` and
  `checkpoint_timeout` as **CLI only**. They do not appear in the dashboard. Example:
  `supabase --experimental --project-ref <ref> postgres-config update --config max_slot_wal_keep_size=2GB`.
  The docs did not say what Supabase's own default is. An announcement post calls the 2 GB example
  "raising the default", which hints the default is lower, but **this is unverified.** Run
  `show max_slot_wal_keep_size;` on the project before relying on any number. Changing it may restart
  the database; check the CLI's prompt.
- **Sizing.** The limit is the longest tolerated sync outage times the WAL rate. This database is
  small and write-light, so 1–2 GB covers days of outage, not hours. The limit is enforced at
  checkpoint time, so actual retention overshoots it by up to one checkpoint interval.
- **Publication.** Use an explicit publication: the synced tables plus `exercise_owners`, as
  `powersync/run.mjs` creates it. Never use `FOR ALL TABLES`. Otherwise every `coach_usage` row,
  including prompt text, plus `mcp_tokens` digests and push secrets would flow into the service's
  bucket storage. The stream filters would hide them from clients, but they would sit in a second
  datastore.
- **Replication role.** Use a dedicated login role with `REPLICATION` and select on the published
  tables only. PowerSync's snapshot needs `BYPASSRLS` to see every user's rows. That is the
  second-boundary cost FINDINGS.md weighs.

## 2. Alert on lag

Supabase's monitoring guide gives the same query. Run it every minute from `pg_cron` or an external
monitor:

```sql
select slot_name, active, wal_status,
       pg_wal_lsn_diff(pg_current_wal_lsn(), confirmed_flush_lsn) as lag_bytes,
       safe_wal_size                                               as bytes_until_lost
from pg_replication_slots where slot_type = 'logical';
```

Page when any of these holds:

- `active = false` for more than 5 minutes (the service is down);
- `lag_bytes` is over 25% of the budget;
- `wal_status` is `unreserved` (one checkpoint from loss) or `lost`.

In the spike the 4 MB alert fired at 6.8 MB of lag, with the slot still `reserved`. The same query is
the `slotQ` in the bench.

## 3. What was observed

| Phase | Result |
| --- | --- |
| Service stopped, writes within budget | 200 `mutations.apply` sets accepted while it was down. They show "Saved" throughout, because acceptance never depended on the slot. Lag 6.8 MB, `wal_status` reserved, alert fired. After restart the device converged with **no gaps**, but only **45 s** after the service came back. That is the time to stream about 6,000 sets of backlog. The catch-up is not instant, and a device sees stale data for that long. |
| Service stopped past the budget | The slot went `lost` at 120 MB of lag. **The database kept accepting writes** (36,209 sets), which is the point of the limit. On restart the service served the old, stale buckets at first: a probe set written after restart did not reach a connected device within 90 s. Meanwhile it had noticed the lost slot by itself, created a new slot (`powersync_2_*`) and **re-snapshotted every published table**. When that finished it logged "Activated new replication stream", closed client streams ("service closing stream") and dropped the old slot. A client that reconnected, as the SDK does, converged in **243 ms** including the probe. |

So slot loss **self-heals with no data loss on the device**, because Postgres is the source of truth
and the snapshot is complete. The costs:

1. **A stale-read window as long as a full re-snapshot of everyone's data.** That was under 95 s here
   on about 37,000 sets, and it grows with the database, not with the outage. During it, new writes
   from any client, the coach or MCP do not download. Uploads are unaffected. A phone's own sets stay
   "Saved" because the ledger row was written in the same transaction. The ledger row itself is also
   stuck in this window, though, so a set logged on this phone during the window shows "Sending" for
   longer. That is honest, but it can confuse the lifter.
2. The re-snapshot is invisible to clients. The service log is the only signal, so the alert has to
   come from §2, not from users.
3. Each client re-downloads its buckets after the switch. For the 30k-set user that is about 4.2 MB
   of gzip (`results/initial-sync-a.json`).

The 45 s catch-up after a short outage was not profiled. It may be the per-checkpoint bucket work for
one user with about 40,000 rows. **Profile it before the go/no-go if (A) wins.**

## 4. Recommended production settings (if A wins)

- `max_slot_wal_keep_size`: 2 GB, set through the CLI, then verified with `show`.
- `max_replication_slots`: confirm there is headroom for at least 2 PowerSync slots. A sync-rules
  deploy runs old and new slots side by side, as the `powersync_1`/`powersync_2` overlap above
  shows. Leave room for Supabase Realtime's own slot as well.
- The lag alert in §2, plus a Sentry cron-monitor heartbeat from the sync service host.
- Runbook entry: "slot lost → nothing to do; the service re-snapshots. Watch for 'Activated new
  replication stream'. If it does not appear within N minutes, restart the service."
