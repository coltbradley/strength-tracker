// Candidate (B): our own pull. Runs in PGlite over the full migration chain.
import { test, before } from "node:test";
import assert from "node:assert/strict";
import { bootPglite } from "../lib/boot.mjs";
import { fixtureSql, mutationWaves, A, B, C, ids, customOf, NEVER_SYNC } from "../lib/fixtures.mjs";
import { pgliteAdapter, rlsReference, pullAll, diff } from "../lib/parity.mjs";
import { SYNCED } from "../lib/manifest.mjs";

const SPIKE = ["00_realtime_shim.sql", "10_mutations.sql", "20_changelog.sql"];
let db, a;
const synced = {};

before(async () => {
  db = await bootPglite({ spike: SPIKE });
  await db.exec(fixtureSql());
  a = pgliteAdapter(db);
});

test("initial sync: each user's pull equals what RLS lets them SELECT", async () => {
  for (const u of [A, B, C]) {
    const ref = await rlsReference(a, u);
    const got = await pullAll(a, u, { pageSize: 250 });
    assert.deepEqual(diff(ref, got.state), [], `user ${u}`);
    synced[u] = got;
  }
  const s = synced[A].state;
  const has = (t, k) => s.has(`${t}\u0000${k}`);
  assert.ok(has("sessions", ids(A).sessionDiscarded), "discarded session is delivered (soft delete)");
  assert.ok(has("programs", ids(A).programDiscarded), "discarded program is delivered");
  assert.ok(has("set_voids", ids(A).set2), "void delivered");
  assert.ok(has("exercises", customOf(A)), "own custom exercise delivered");
  assert.ok(!has("exercises", customOf(C)), "C's custom exercise is invisible to A");
  assert.ok(!has("activities", ids(A).actDiscarded), "discarded activity is outside the stream");
  assert.equal(s.get(`coach_observations\u0000${ids(A).obs}`).evidence, undefined, "evidence never ships");
  for (const [k] of s) assert.ok(!NEVER_SYNC.includes(k.split("\u0000")[0]), `never-sync table delivered: ${k}`);
  for (const [k, r] of s) if (r.user_id) assert.equal(r.user_id, A, `foreign row ${k}`);
});

test("every public table is classified: synced or never-synced, not both", async () => {
  const all = (await a.query(`select relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
                              where n.nspname = 'public' and c.relkind = 'r' order by 1`)).map((r) => r.relname);
  const registered = (await a.query(`select tbl from sync.tables order by 1`)).map((r) => r.tbl);
  assert.deepEqual(registered, Object.keys(SYNCED).sort(), "sync.tables == manifest");
  const unclassified = all.filter((t) => !SYNCED[t] && !NEVER_SYNC.includes(t));
  assert.deepEqual(unclassified, [], "new table needs a sync decision");
  assert.deepEqual(registered.filter((t) => NEVER_SYNC.includes(t)), []);
});

test("incremental: hard deletes, discards, ownership moves and library edits propagate", async () => {
  for (const w of mutationWaves()) await db.exec(w);
  for (const u of [A, B, C]) {
    const ref = await rlsReference(a, u);
    const got = await pullAll(a, u, { state: synced[u].state, cursor: synced[u].cursor });
    assert.deepEqual(diff(ref, got.state), [], `user ${u}`);
    synced[u] = got;
  }
  const sa = synced[A].state, sc = synced[C].state;
  assert.ok(!sa.has(`bodyweight_log\u0000${ids(A).bw2}`), "hard-deleted bodyweight gone");
  assert.ok(!sa.has(`planned_workouts\u0000${ids(A).template}`), "hard-deleted template gone");
  assert.ok(!sa.has(`prescriptions\u0000${ids(A).rxTemplate}`), "cascaded prescription gone");
  assert.ok(!sa.has(`activities\u0000${ids(A).act}`), "discarded activity gone");
  assert.ok(sa.has(`exercises\u0000${customOf(C)}`) && !sc.has(`exercises\u0000${customOf(C)}`), "ownership move moved the row");
  assert.equal(sa.get("exercises\u0000Barbell_Squat").name, "Barbell Back Squat", "global edit reached A");
  assert.equal(synced[B].state.get("exercises\u0000Barbell_Squat").name, "Barbell Back Squat", "and B");
});

test("a pull with nothing new returns nothing and keeps the watermark", async () => {
  const got = await pullAll(a, A, { state: synced[A].state, cursor: synced[A].cursor });
  assert.equal(got.rows, 0);
  assert.equal(got.pages, 1);
});

test("resumable paging: a round interrupted after any page resumes to parity", async () => {
  const ref = await rlsReference(a, B);
  const full = await pullAll(a, B, { pageSize: 50 });
  assert.ok(full.pages > 3, `expected several pages, got ${full.pages}`);
  for (let stopAfter = 1; stopAfter < full.pages; stopAfter += 2) {
    let n = 0, saved, state = new Map();
    try {
      await pullAll(a, B, {
        state, pageSize: 50,
        onPage: (res) => { saved = res.cursor; if (++n === stopAfter) throw new Error("killed"); },
      });
    } catch (e) { assert.equal(e.message, "killed"); }
    // a write lands while the device is dead
    await db.exec(`update bodyweight_log set weight_kg = weight_kg + 0.1 where id = '${ids(B).bw}'`);
    const resumed = await pullAll(a, B, { state, cursor: saved, pageSize: 50 });
    const again = await pullAll(a, B, { state: resumed.state, cursor: resumed.cursor, pageSize: 50 });
    assert.deepEqual(diff(await rlsReference(a, B), again.state), [], `stopped after page ${stopAfter}`);
  }
  assert.ok(ref.size > 0);
});

test("a small transaction is never split across pages (ledger row + data together)", async () => {
  const before = await pullAll(a, A, { state: synced[A].state, cursor: synced[A].cursor });
  // one transaction touching 5 rows
  await db.exec(`begin;
    update sets set reps = reps where false;
    update bodyweight_log set weight_kg = 81 where id = '${ids(A).bw}';
    update checkins set note = 'x' where id = '${ids(A).checkin}';
    update coach_observations set outcome = 'y' where id = '${ids(A).obs}';
    update exercise_notes set note = 'z' where user_id = '${A}';
    update user_config set tz = 'UTC' where user_id = '${A}';
  commit;`);
  const pages = [];
  await pullAll(a, A, { state: before.state, cursor: before.cursor, pageSize: 2, onPage: (r) => pages.push(r.changes.length) });
  assert.equal(pages[0], 5, `whole transaction in the first page, got ${JSON.stringify(pages)}`);
});

test("cross-user isolation does not depend on routing: a mis-routed entry is a tombstone", async () => {
  const before = await pullAll(a, A, { state: synced[A].state, cursor: synced[A].cursor });
  // Simulate a routing bug: B's set announced to A.
  await db.exec(`insert into sync.changes (user_id, tbl, pk, txid, seq)
                 values ('${A}', 'sets', '${ids(B).set1}', pg_current_xact_id(), nextval('sync.change_seq'))`);
  let seen;
  await pullAll(a, A, { state: before.state, cursor: before.cursor,
    onPage: (r) => { seen ??= r.changes.find((c) => c.k === ids(B).set1); } });
  assert.ok(seen, "the mis-routed entry was delivered");
  assert.equal(seen.r, null, "but RLS turned it into a tombstone: no row data leaks");
});

test("the parity test FAILS when a filter is deliberately broken", async () => {
  // 1. stream predicate broken: discarded activities would ship
  await db.exec(`update sync.tables set fetch_sql = replace(fetch_sql, 't.discarded_at is null and t.duplicate_of is null', 'true') where tbl = 'activities';
                 update activities set name = 'touch' where user_id = '${A}'`);
  let got = await pullAll(a, A);
  assert.notDeepEqual(diff(await rlsReference(a, A), got.state), [], "broken stream filter detected");
  await db.exec(`update sync.tables set fetch_sql = replace(fetch_sql, 'and (true)', 'and (t.discarded_at is null and t.duplicate_of is null)') where tbl = 'activities'`);
  got = await pullAll(a, A);
  assert.deepEqual(diff(await rlsReference(a, A), got.state), [], "restored");

  // 2. RLS broken (the real boundary) AND routing broken: the leak is visible.
  await db.exec(`alter policy sets_select on sets using (true);
                 insert into sync.changes (user_id, tbl, pk, txid, seq)
                 values ('${A}', 'sets', '${ids(B).set3}', pg_current_xact_id(), nextval('sync.change_seq'))`);
  got = await pullAll(a, A);
  const refOwnerOnly = new Map([...got.state].filter(([, r]) => !r.user_id || r.user_id === A));
  assert.ok(got.state.size > refOwnerOnly.size, "leak of B's set detected");
  await db.exec(`alter policy sets_select on sets using (user_id = auth.uid())`);
});

test("Broadcast pings: one per recipient per transaction, no data", async () => {
  await db.exec(`truncate realtime.messages`);
  await db.exec(`begin;
    insert into bodyweight_log (id, user_id, measured_at, weight_kg) values (gen_random_uuid(), '${A}', now(), 80), (gen_random_uuid(), '${A}', now(), 81);
    insert into bodyweight_log (id, user_id, measured_at, weight_kg) values (gen_random_uuid(), '${B}', now(), 70);
  commit;`);
  const msgs = await a.query(`select topic, event, payload::text, private from realtime.messages order by topic`);
  assert.deepEqual(msgs, [
    { topic: `sync:${A}`, event: "changed", payload: "{}", private: true },
    { topic: `sync:${B}`, event: "changed", payload: "{}", private: true },
  ]);
});
