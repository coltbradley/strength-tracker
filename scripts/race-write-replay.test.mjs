// Sends what the native app sends for a race (native/fixtures/race-writes.json,
// drift-checked by PostgRESTRaceReadsTests.swift) through the whole migration
// chain in PGlite, as the signed-in athlete, the way PostgREST does: an insert
// that leaves a row already there alone, and updates of a live race of theirs.
// Another user can neither see, change nor take a race away, nor tie one to a
// run that is not theirs.
//
//   npm --prefix scripts ci && node --test scripts/race-write-replay.test.mjs

import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { bootChain, root } from "./lib/pglite-chain.mjs";

const OWNER = "00000000-0000-4000-8000-0000000000a1";
const OTHER = "00000000-0000-4000-8000-0000000000a2";
const RUN = "00000000-0000-4000-8000-0000000000f1";

let db;
let steps;

before(async () => {
  steps = JSON.parse(await readFile(join(root, "native/fixtures/race-writes.json"), "utf8")).steps;
  ({ db } = await bootChain({ platformTableGrants: true }));
  await db.query("insert into auth.users (id, email) values ($1, 'runner@example.test'), ($2, 'other@example.test')", [OWNER, OTHER]);
  await db.query(`insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s, distance_m)
    values ($1, $2, 'garmin', 'made-up-1', 'trail_run', '2026-09-12T14:00:00Z', 30000, 50712)`, [RUN, OWNER]);
});

after(async () => { await db?.close(); });

async function as(user, work) {
  await db.exec(`set app.user_id = '${user}'; set role authenticated;`);
  try {
    return await work();
  } finally {
    await db.exec("reset role; reset app.user_id;");
  }
}

const list = (row) => Object.keys(row).map((c) => `"${c}"`).join(", ");

/** Prefer: resolution=ignore-duplicates, return=representation. How many rows came back. */
const insert = (row, user = OWNER) => as(user, async () => (await db.query(
  `insert into events (${list(row)}) select ${list(row)} from json_populate_record(null::events, $1::json) on conflict (id) do nothing returning id`,
  [JSON.stringify(row)])).rows.length);

/** PATCH events?id=eq.&kind=eq.race&discarded_at=is.null */
const update = (id, body, user = OWNER) => as(user, async () => (await db.query(
  `update events e set (${list(body)}) = (select ${list(body)} from json_populate_record(null::events, $1::json))
    where e.id = $2 and e.kind = 'race' and e.discarded_at is null returning e.id`,
  [JSON.stringify(body), id])).rows.length);

const all = async () => (await db.query(`select id, user_id, kind, name, event_on::text, priority, distance_km::float8, ascent_m, descent_m, terrain, notes, goal_time_s,
  activity_id, discarded_at is not null as gone from events order by id`)).rows;

const [next, ridge, change] = [0, 1, 2];

test("the athlete adds two races and changes one, and each is theirs", async () => {
  assert.equal(await insert(steps[next].insert), 1);
  assert.equal(await insert(steps[ridge].insert), 1);
  assert.equal(await update(steps[change].update.id, steps[change].update), 1);
  const rows = await all();
  assert.deepEqual(rows, [
    { ...steps[change].update, kind: "race", user_id: OWNER, gone: false },
    { ...steps[ridge].insert, user_id: OWNER, gone: false },
  ].map((r) => ({ ...rows[0], ...r })));
});

test("the goal the app writes is the one the agent reads, and the other way round", async () => {
  const id = steps[change].update.id;
  const service = async (sql, args) => {
    await db.exec("set role service_role");
    try { return (await db.query(sql, args)).rows[0].r; } finally { await db.exec("reset role"); }
  };
  const ready = async () => (await service("select coach_race_readiness($1, $2) r", [OWNER, id]));
  const row = async () => (await all()).find((r) => r.id === id);
  const was = await row();
  assert.deepEqual([was.goal_time_s, was.notes], [34200, "Bring poles"]);
  assert.equal((await ready()).race.goal_min, 570);
  const told = await service("select record_race($1, null, null, p_event => $2, p_just_finish => true, p_confirm => true) r", [OWNER, id]);
  assert.equal(told.outcome, "updated");
  // What RaceDraft reads: no time, and its own line first.
  assert.deepEqual([(await row()).goal_time_s, (await row()).notes], [null, "Goal: just finish\nBring poles"]);
  const now = await ready();
  assert.deepEqual([now.race.goal_min, now.missing.includes("goal time")], ["just finish", false]);
  // And the app's own way back.
  assert.equal(await update(id, steps[change].update), 1);
  assert.equal((await ready()).race.goal_min, 570);
});

test("a goal time in the notes, as the app wrote it before, is moved to its column, and nothing else is touched", async () => {
  const sql = await readFile(join(root, "supabase/migrations/20261228210000_race_goal_time.sql"), "utf8");
  const move = sql.match(/update public\.events e[\s\S]*?;/)[0];
  const old = [["Goal: 9:30:00\nBring poles", 34200, "Bring poles"], ["Goal: 0:25:00", 1500, null], ["Goal: just finish", null, "Goal: just finish"],
    ["Goal: 9:75:00", null, "Goal: 9:75:00"], ["Bring poles\nGoal: 9:30:00", null, "Bring poles\nGoal: 9:30:00"], ["Goal: 0:00:05", null, "Goal: 0:00:05"]];
  const ids = [];
  for (const [i, [notes]] of old.entries()) {
    ids.push((await db.query(`insert into events (user_id, kind, name, event_on, priority, notes) values ($1, 'race', $2, '2027-01-01', 'C', $3) returning id`, [OWNER, `Old ${i}`, notes])).rows[0].id);
  }
  for (const time of [1, 2]) {
    await db.exec(move);
    for (const [i, [, goal, notes]] of old.entries()) {
      const r = (await db.query("select goal_time_s, notes from events where id = $1", [ids[i]])).rows[0];
      assert.deepEqual([r.goal_time_s, r.notes], [goal, notes], `${old[i][0]}, time ${time}`);
    }
  }
  await db.query("delete from events where id = any($1)", [ids]);
});

test("sent again they add nothing, and an insert never undoes a later change", async () => {
  const was = await all();
  assert.equal(await insert(steps[next].insert), 0);
  assert.equal(await insert(steps[ridge].insert), 0);
  assert.equal(await update(steps[change].update.id, steps[change].update), 1);
  assert.deepEqual(await all(), was);
});

test("the page's own views follow the link to the run", async () => {
  await db.query(`insert into activity_laps (activity_id, user_id, lap_index, started_at, elapsed_s, distance_m) values ($1, $2, 0, '2026-09-12T14:00:00Z', 600, 1000)`, [RUN, OWNER]);
  const laps = await as(OWNER, async () => (await db.query("select lap_index from v_race_lap_splits where event_id = $1", [steps[ridge].insert.id])).rows);
  assert.equal(laps.length, 1);
});

test("another user sees none, changes none, takes none away and cannot use the run", async () => {
  const was = await all();
  assert.equal(await as(OTHER, async () => (await db.query("select id from events")).rows.length), 0);
  assert.equal(await update(steps[next].insert.id, steps[change].update, OTHER), 0);
  assert.equal(await update(steps[next].insert.id, { discarded_at: "2026-12-28T00:00:00Z" }, OTHER), 0);
  // The same id: left alone, and nothing said of whose it is.
  assert.equal(await insert(steps[next].insert, OTHER), 0);
  await assert.rejects(insert({ ...steps[ridge].insert, id: "00000000-0000-4000-8000-0000000000e9" }, OTHER), { code: "23503" });
  await assert.rejects(insert({ ...steps[next].insert, id: "00000000-0000-4000-8000-0000000000e8", user_id: OWNER }, OTHER), { code: "42501" });
  assert.deepEqual(await all(), was);
});

test("taken away it is kept, but no longer there to change, and twice is the same as once", async () => {
  const gone = { discarded_at: "2026-12-28T00:00:00Z" }, id = steps[next].insert.id;
  assert.equal(await update(id, gone), 1);
  assert.equal(await update(id, gone), 0);
  assert.equal(await update(id, steps[change].update), 0);
  assert.equal(await insert(steps[next].insert), 0);
  assert.equal((await all()).find((r) => r.id === id).gone, true);
  await assert.rejects(as(OWNER, () => db.query("delete from events where id = $1", [id]).then((r) => { if (r.affectedRows === 0) throw new Error("no row"); })));
});

test("the table refuses what the form refuses", async () => {
  const row = { ...steps[next].insert, id: "00000000-0000-4000-8000-0000000000e7" };
  for (const bad of [{ name: " " }, { name: "x".repeat(121) }, { goal_time_s: 59 }, { distance_km: 0 }, { distance_km: 1001 }, { ascent_m: 30001 }, { notes: "x".repeat(501) }, { priority: "D" }]) {
    await assert.rejects(insert({ ...row, ...bad }), { code: "23514" }, JSON.stringify(bad));
  }
});
