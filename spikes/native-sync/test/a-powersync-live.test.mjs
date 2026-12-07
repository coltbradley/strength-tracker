// Candidate (A) against the REAL PowerSync service (Docker image, Open Edition)
// replicating a real Postgres 16. Skipped when Docker, the image or Postgres is
// missing; the evaluator test (a-streams-eval) is the CI-runnable half.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { startPowerSync, syncClient, dockerAvailable } from "../powersync/run.mjs";
import { fixtureSql, mutationWaves, A, B, C, ids, customOf, NEVER_SYNC } from "../lib/fixtures.mjs";
import { pgAdapter, rlsReference, fromPowerSync, looseDiff } from "../lib/parity.mjs";
import { PG_ADMIN, spikeDir } from "../lib/boot.mjs";

let ps, a, clients = {}, skip = false;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

before(async () => {
  try {
    const pg = (await import("pg")).default;
    const c = new pg.Client({ connectionString: PG_ADMIN, connectionTimeoutMillis: 2000 });
    await c.connect(); await c.end();
  } catch { skip = true; return; }
  if (!dockerAvailable()) { skip = true; return; }
  ps = await startPowerSync();
  a = pgAdapter(ps.db);
  for (const u of [A, B, C]) {
    clients[u] = syncClient(ps.base, ps.jwt(u));
    await clients[u].waitFor((x) => x.checkpoints > 0, 30000);
  }
});
after(async () => {
  for (const c of Object.values(clients)) await c.close();
  await ps?.stop();
});

/** Wait until a client's state matches RLS (or time out with the diff). */
async function converge(u, ms = 10000) {
  const t0 = performance.now();
  let d;
  for (;;) {
    d = looseDiff(await rlsReference(a, u), fromPowerSync(clients[u].state()));
    if (d.length === 0) return performance.now() - t0;
    if (performance.now() - t0 > ms) return d;
    await sleep(100);
  }
}

test("initial sync: each user's delivered rows equal what RLS lets them SELECT", async (t) => {
  if (skip) return t.skip("needs Docker + the PowerSync image + Postgres 16 with wal_level=logical");
  for (const u of [A, B, C]) assert.equal(typeof (await converge(u)), "number", `user ${u}: ${await converge(u, 0)}`);
  const s = fromPowerSync(clients[A].state());
  assert.ok(s.has(`sessions\u0000${ids(A).sessionDiscarded}`), "discarded rows delivered");
  assert.ok(!s.has(`exercises\u0000${customOf(C)}`), "C's custom exercise invisible to A");
  assert.equal(s.get(`coach_observations\u0000${ids(A).obs}`).evidence, undefined, "evidence never ships");
  for (const k of s.keys()) assert.ok(!NEVER_SYNC.includes(k.split("\u0000")[0]), k);
});

test("incremental: hard deletes, discards, ownership moves, library edits", async (t) => {
  if (skip) return t.skip();
  for (const w of mutationWaves()) await ps.db.query(w);
  for (const u of [A, B, C]) {
    const r = await converge(u);
    assert.equal(typeof r, "number", `user ${u}: ${r}`);
    t.diagnostic(`user ${u.slice(0, 4)} converged ${Math.round(r)} ms after the last write`);
  }
  const s = fromPowerSync(clients[A].state());
  assert.ok(!s.has(`bodyweight_log\u0000${ids(A).bw2}`), "hard delete propagated");
  assert.ok(!s.has(`planned_workouts\u0000${ids(A).template}`), "template delete propagated");
  assert.ok(s.has(`exercises\u0000${customOf(C)}`), "ownership move: A gained the row");
  assert.ok(!fromPowerSync(clients[C].state()).has(`exercises\u0000${customOf(C)}`), "and C lost it");
});

const apply = (uid, env) => a.withUser(uid, async (q) => (await q(`select mutations.apply($1::jsonb) as r`, [JSON.stringify(env)]))[0].r);

test("overlay watermark: the checkpoint that carries a ledger row also carries its data", async (t) => {
  if (skip) return t.skip();
  const env = { mutation_id: randomUUID(), name: "log_set", version: 1,
    args: { id: randomUUID(), session_id: ids(A).session, exercise_id: "Barbell_Squat", set_index: 9, load_kg: 100, reps: 5 } };
  const ledgerKey = `client_mutations\u0000${A}|${env.mutation_id}`;
  let checked = false;
  const c = clients[A];
  const p = c.waitFor(() => {
    const s = fromPowerSync(c.state());
    if (!s.has(ledgerKey)) return false;
    checked = s.has(`sets\u0000${env.args.id}`);       // evaluated AT the checkpoint that delivered the ledger row
    return true;
  });
  assert.equal((await apply(A, env)).status, "accepted");
  await p;
  assert.ok(checked, "set present in the same checkpoint as its ledger row");
});

test("S5: with dead items in the ledger, an MCP plan edit reaches the device within 5 s", async (t) => {
  if (skip) return t.skip();
  for (let i = 0; i < 2; i++)
    assert.equal((await apply(A, { mutation_id: randomUUID(), name: "log_set", version: 1,
      args: { id: randomUUID(), session_id: ids(A).session, exercise_id: "Barbell_Squat", set_index: 30 + i,
              load_kg: 100, entered_load: 100, entered_unit: "lb", load_entry: "total", reps: 5 } })).status, "rejected");
  const day = "00000045-0000-4000-8000-0000000000a1";
  await ps.db.query(`insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date)
                     values ('${day}', '${A}', '${ids(A).program}', 6, 'Day G', current_date + 8)`);
  const c = clients[A];
  const arrived = c.waitFor(() => [...c.state().values()].some((r) => r.planned_workout_id === day), 5000);
  const t0 = performance.now();
  await ps.db.query(`begin; set local role service_role;
    select replace_planned_workout_prescriptions('${A}', '${day}',
      '[{"exercise_id":"Barbell_Squat","position":0,"sets":5,"reps_min":3,"reps_max":3,"load_kg":120,"set_type":"working","tracking":"reps"}]'::jsonb);
    commit;`);
  await arrived;
  const ms = performance.now() - t0;
  t.diagnostic(`plan edit commit -> device checkpoint: ${Math.round(ms)} ms`);
  assert.ok(ms < 5000);
  const dead = [...fromPowerSync(c.state()).entries()].filter(([k, r]) => k.startsWith("client_mutations") && r.result === "rejected");
  assert.ok(dead.length >= 2, "the rejections themselves reached the device through the ledger stream");
});

test("the live parity test FAILS against a deliberately broken stream", async (t) => {
  if (skip) return t.skip();
  const yaml = (await readFile(join(spikeDir, "powersync", "sync-config.yaml"), "utf8"))
    .replace("SELECT * FROM sets WHERE user_id = auth.user_id()", "SELECT * FROM sets");
  const broken = await startPowerSync({ port: 8081, source: "st_ps_broken", storage: "st_ps_broken_storage", syncConfig: yaml });
  try {
    const c = syncClient(broken.base, broken.jwt(A));
    await c.waitFor((x) => x.checkpoints > 0, 30000);
    const d = looseDiff(await rlsReference(pgAdapter(broken.db), A), fromPowerSync(c.state()));
    await c.close();
    assert.ok(d.some((x) => x.startsWith("extra sets")), `expected B's and C's sets to leak to A, got ${d}`);
    t.diagnostic(`broken stream detected: ${d.filter((x) => x.startsWith("extra")).length} foreign rows delivered`);
  } finally { await broken.stop(); }
});
