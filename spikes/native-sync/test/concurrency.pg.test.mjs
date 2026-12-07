// (B) watermark under REAL concurrency. PGlite has one backend, so this runs
// against a real Postgres 16 (SPIKE_PG_URL, default 127.0.0.1:54329; see
// README). Skipped when none is reachable.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { bootPg, PG_ADMIN } from "../lib/boot.mjs";
import { fixtureSql, A, ids } from "../lib/fixtures.mjs";
import { pgAdapter, rlsReference, pullAll, diff } from "../lib/parity.mjs";

let env, admin, puller, pullerClient, skip = false;
before(async () => {
  try {
    const pg = (await import("pg")).default;
    const c = new pg.Client({ connectionString: PG_ADMIN, connectionTimeoutMillis: 2000 });
    await c.connect(); await c.end();
  } catch { skip = true; return; }
  env = await bootPg("st_concurrency", { spike: ["00_realtime_shim.sql", "10_mutations.sql", "20_changelog.sql"] });
  admin = await env.connect();
  await admin.query(fixtureSql());
  for (let n = 0; n < 10; n++)
    await admin.query(`insert into sessions (id, user_id, started_at) values ('${sessionFor(n)}', '${A}', now())`);
  pullerClient = await env.connect();
  puller = pgAdapter(pullerClient);
});
after(async () => { await admin?.end(); await pullerClient?.end(); });

// One session per writer: every set insert row-locks its session (late-set
// restore, plan locks), so writers on one session would simply serialize.
const sessionFor = (n) => `00000${String(100 + n).padStart(3, "0")}-0000-4000-8000-0000000000a1`;
const setSql = (id, idx, n = 0) => `insert into sets (id, user_id, session_id, exercise_id, set_index, load_kg, reps, performed_at)
  values ('${id}', '${A}', '${sessionFor(n)}', 'Barbell_Squat', ${idx}, 100, 5, now())`;

test("out-of-order commit: the xid8 watermark catches the late transaction; a seq cursor misses it", async (t) => {
  if (skip) return t.skip("no Postgres");
  let dev = await pullAll(puller, A);
  const c1 = await env.connect(), c2 = await env.connect();
  const s1 = randomUUID(), s2 = randomUUID();
  await c1.query("begin"); await c1.query(setSql(s1, 50, 0));   // T1: lower txid, lower seq, commits LAST
  await c2.query("begin"); await c2.query(setSql(s2, 51, 1)); await c2.query("commit");

  dev = await pullAll(puller, A, { state: dev.state, cursor: dev.cursor });
  assert.ok(dev.state.has(`sets\u0000${s2}`) && !dev.state.has(`sets\u0000${s1}`));
  // what a naive "max(seq) seen" cursor would hold now
  const [{ seq: naive }] = await puller.query(`select max(seq) as seq from sync.changes where user_id = $1`, [A]);

  await c1.query("commit");
  dev = await pullAll(puller, A, { state: dev.state, cursor: dev.cursor });
  assert.ok(dev.state.has(`sets\u0000${s1}`), "late-committing transaction delivered");
  assert.deepEqual(diff(await rlsReference(puller, A), dev.state), []);

  const missed = await puller.query(`select pk from sync.changes where user_id = $1 and seq > $2`, [A, naive]);
  assert.ok(!missed.some((r) => r.pk === s1), "a seq/timestamp cursor would never see s1 again");
  await c1.end(); await c2.end();
});

test("stress: 8 writers holding transactions open at random while a device pulls continuously", async (t) => {
  if (skip) return t.skip("no Postgres");
  let dev = await pullAll(puller, A, { pageSize: 25 });
  const writers = await Promise.all(Array.from({ length: 8 }, () => env.connect()));
  let stop = false, rounds = 0;
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  // a naive device beside it: "entries with seq > the highest seq I have seen"
  const naiveClient = await env.connect();
  const naiveSeen = new Set(); let naiveSeq = 0;
  const pulling = (async () => {
    while (!stop) {
      dev = await pullAll(puller, A, { state: dev.state, cursor: dev.cursor, pageSize: 25 }); rounds++;
      for (const r of (await naiveClient.query(`select tbl, pk, seq from sync.changes where user_id = $1 and seq > $2`, [A, naiveSeq])).rows) {
        naiveSeen.add(`${r.tbl}:${r.pk}`); naiveSeq = Math.max(naiveSeq, Number(r.seq));
      }
      await sleep(3);
    }
  })();
  let idx = 1000;
  await Promise.all(writers.map(async (w, wi) => {
    for (let i = 0; i < 40; i++) {
      await w.query("begin");
      const id = randomUUID();
      await w.query(setSql(id, idx++, wi + 2));
      if (i % 3 === 0) await w.query(`update sets set reps = reps where false`); // no-op statement
      if (i % 5 === 0) await w.query(`insert into bodyweight_log (id, user_id, measured_at, weight_kg) values ('${randomUUID()}', '${A}', now(), 75)`);
      if (i % 7 === 0) await w.query(`delete from bodyweight_log where id = (select id from bodyweight_log where user_id = '${A}' and weight_kg = 75 limit 1 for update skip locked)`);
      await sleep(Math.random() * 25);                       // hold the transaction open
      await w.query(Math.random() < 0.1 ? "rollback" : "commit");
    }
  }));
  stop = true; await pulling;
  dev = await pullAll(puller, A, { state: dev.state, cursor: dev.cursor, pageSize: 25 });
  assert.deepEqual(diff(await rlsReference(puller, A), dev.state), [], `after ${rounds} concurrent pull rounds`);
  assert.ok(rounds > 10, `pulled concurrently (${rounds} rounds)`);
  for (const r of (await naiveClient.query(`select tbl, pk, seq from sync.changes where user_id = $1 and seq > $2`, [A, naiveSeq])).rows)
    naiveSeen.add(`${r.tbl}:${r.pk}`);                       // final catch-up, same as the real device got
  const sets = (await admin.query(`select id from sets where user_id = $1 and set_index >= 1000`, [A])).rows;
  const naiveMissed = sets.filter((r) => !naiveSeen.has(`sets:${r.id}`)).length;
  t.diagnostic(`xid8 watermark: 0 missed of ${sets.length} committed sets; naive seq cursor missed ${naiveMissed}`);
  await naiveClient.end();
  await Promise.all(writers.map((w) => w.end()));
});
