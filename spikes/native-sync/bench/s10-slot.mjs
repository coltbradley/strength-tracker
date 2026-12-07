// S10 (A only): stop the sync service while writes continue.
//   1. within the WAL budget: lag alert fires, accepted writes stay accepted,
//      the service catches up with no gaps after restart;
//   2. past the budget (max_slot_wal_keep_size): the slot is invalidated
//      instead of filling the disk; what the service does next is recorded.
// Needs Docker + the PowerSync image + Postgres 16 (wal_level=logical).
//   node bench/s10-slot.mjs   -> results/s10-slot.json
import { randomUUID } from "node:crypto";
import { writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import pg from "pg";
import { startPowerSync, syncClient } from "../powersync/run.mjs";
import { A, ids } from "../lib/fixtures.mjs";
import { pgAdapter, rlsReference, fromPowerSync, looseDiff } from "../lib/parity.mjs";
import { PG_ADMIN, spikeDir } from "../lib/boot.mjs";
import { heavyBatches, HEAVY } from "./seed-heavy.mjs";

const BUDGET = "48MB";              // stand-in for production's max_slot_wal_keep_size
const ALERT_BYTES = 4 * 1024 * 1024; // lag alert threshold for the test
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const out = { budget: BUDGET, alert_bytes: ALERT_BYTES, phases: [] };
const admin = new pg.Client({ connectionString: PG_ADMIN });
await admin.connect();
await admin.query(`alter system set max_slot_wal_keep_size = '${BUDGET}'`);
await admin.query(`select pg_reload_conf()`);

// The alert query a monitor runs every minute (docs/S10-replication-safety.md).
const slotQ = `select slot_name, active, wal_status,
  pg_wal_lsn_diff(pg_current_wal_lsn(), confirmed_flush_lsn)::bigint as lag_bytes,
  safe_wal_size::bigint as safe_bytes
  from pg_replication_slots where database = 'st_s10'`;
const slot = async () => (await admin.query(slotQ)).rows[0];

const ps = await startPowerSync({ port: 8082, source: "st_s10", storage: "st_s10_storage" });
const a = pgAdapter(ps.db);
async function converge(c, u, ms) {
  const t0 = performance.now();
  for (;;) {
    const d = looseDiff(await rlsReference(a, u), fromPowerSync(c.state()));
    if (d.length === 0) return { ok: true, ms: Math.round(performance.now() - t0) };
    if (performance.now() - t0 > ms) return { ok: false, diff: d.slice(0, 5) };
    await sleep(250);
  }
}
const apply = (env) => a.withUser(A, async (q) => (await q(`select mutations.apply($1::jsonb) r`, [JSON.stringify(env)]))[0].r);

try {
  let c = syncClient(ps.base, ps.jwt(A));
  await c.waitFor((x) => x.checkpoints > 0, 30000);
  out.baseline = { slot: await slot(), converge: await converge(c, A, 10000) };

  // ---- phase 1: down for a while, within budget
  await c.close();
  ps.pause();
  const p1 = { name: "service stopped, writes within budget" };
  let accepted = 0;
  for (let i = 0; i < 200; i++) {
    const r = await apply({ mutation_id: randomUUID(), name: "log_set", version: 1,
      args: { id: randomUUID(), session_id: ids(A).session, exercise_id: "Barbell_Squat", set_index: 100 + i, load_kg: 100, reps: 5 } });
    if (r.status === "accepted") accepted++;
  }
  for (const b of heavyBatches({ sessions: 300 })) await ps.db.query(b);   // ~6,000 more sets of WAL
  p1.accepted_while_down = accepted;
  p1.slot_while_down = await slot();
  p1.alert_fired = Number(p1.slot_while_down.lag_bytes) > ALERT_BYTES;
  ps.resume();
  const t0 = performance.now();
  for (let i = 0; ; i++) { try { if ((await fetch(`${ps.base}/probes/liveness`)).ok) break; } catch {} await sleep(250); }
  c = syncClient(ps.base, ps.jwt(A));
  await c.waitFor((x) => x.checkpoints > 0, 60000);
  p1.converge_after_restart = await converge(c, A, 60000);
  p1.restart_to_converged_ms = Math.round(performance.now() - t0);
  p1.slot_after = await slot();
  out.phases.push(p1);

  // ---- phase 2: down long enough to exceed the budget
  await c.close();
  ps.pause();
  const p2 = { name: "service stopped, writes exceed max_slot_wal_keep_size" };
  for (const b of heavyBatches({ sessions: 1500, from: 1000, header: false })) await ps.db.query(b);
  for (let i = 0; i < 6; i++) { await admin.query("select pg_switch_wal()"); await admin.query("checkpoint"); }
  p2.slot_while_down = await slot();
  const [{ n: setsAfter }] = (await ps.db.query(`select count(*)::int n from sets`)).rows;
  p2.database_kept_accepting_writes = setsAfter;
  ps.resume();
  const t1 = performance.now();
  for (let i = 0; ; i++) { try { if ((await fetch(`${ps.base}/probes/liveness`)).ok) break; } catch {} await sleep(250); }
  await sleep(5000);
  try {
    c = syncClient(ps.base, ps.jwt(A));
    await c.waitFor((x) => x.checkpoints > 0, 120000);
    p2.converge_after_restart = await converge(c, A, 120000);
    // A's rows did not change while it was down, so "converged" proves nothing.
    // The real question: does a NEW write reach the device after the slot was lost?
    const probe = { mutation_id: randomUUID(), name: "log_set", version: 1,
      args: { id: randomUUID(), session_id: ids(A).session, exercise_id: "Barbell_Squat", set_index: 999, load_kg: 100, reps: 5 } };
    p2.probe_write = (await apply(probe)).status;
    p2.probe_reached_device = await converge(c, A, 90000);
    // The SDK reconnects when the service closes the stream; a raw client does not.
    p2.stream_closed_by_service = c.ended;
    if (!p2.probe_reached_device.ok) {
      await c.close();
      const t2 = performance.now();
      c = syncClient(ps.base, ps.jwt(A));
      await c.waitFor((x) => x.checkpoints > 0, 120000);
      p2.probe_after_reconnect = { ...(await converge(c, A, 90000)), reconnect_ms: Math.round(performance.now() - t2) };
    }
  } catch (e) { p2.client_error = e.message; }
  p2.restart_to_result_ms = Math.round(performance.now() - t1);
  p2.slot_after = await slot();
  p2.service_log_tail = ps.logs().split("\n").filter((l) => /lost|invalid|Activated|slot|snapshot|error|closing/i.test(l)).slice(-25).map((l) => l.slice(0, 400));
  await c.close();
  out.phases.push(p2);
} finally {
  await ps.stop();
  await admin.query(`alter system set max_slot_wal_keep_size = '64MB'`);
  await admin.query(`select pg_reload_conf()`);
  await admin.end();
}
mkdirSync(join(spikeDir, "results"), { recursive: true });
writeFileSync(join(spikeDir, "results", "s10-slot.json"), JSON.stringify(out, null, 2) + "\n");
console.log(JSON.stringify(out, null, 2));
