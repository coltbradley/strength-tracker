// What a run says (feat/run-status), on made-up runs over the real migrations:
// the shared vectors (vectors/server/run_efforts.json) against run_efforts and
// hill_cost, and a small version of scripts/run-status-noise.mjs, so a change
// that makes the status noisy, or deaf, fails here.
//
//   npm --prefix scripts ci
//   node --test scripts/run-status.test.mjs
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { bootChain, root } from "./lib/pglite-chain.mjs";
import { person, statuses, store, year } from "./lib/run-athlete.mjs";

let db, n = 0;
before(async () => ({ db } = await bootChain()));
after(() => db?.close());

test("the shared vectors: hill cost, held on by like slope, ground per heartbeat", async () => {
  const doc = JSON.parse(readFileSync(join(root, "vectors/server/run_efforts.json"), "utf8"));
  for (const { slope, cost } of doc.hill_cost) {
    const got = (await db.query(`select hill_cost($1) c`, [slope])).rows[0].c;
    assert.ok(Math.abs(got - cost) < 0.001, `hill_cost(${slope}) is ${got}, not ${cost}`);
  }
  const user = await person(db, ++n);
  for (const x of doc.runs) {
    const c = { time: [], distance: [], altitude: [], heart_rate: [] };
    let t = 0, d = 0, up = 500;
    for (const p of x.run) {
      for (let s = 0; s < p.s; s += 5) {
        c.time.push(t); c.distance.push(d); c.altitude.push(up); c.heart_rate.push(p.hr);
        t += 5; d += p.v * 5; up += p.v * 5 * p.slope;
      }
    }
    const [run] = await store(db, user, [{ day: 0, trail: false, strap: true, moving: t, elapsed: t, metres: Math.round(d), up: 0, down: 0, hr: 150, carbs: null, streams: c }], { days: 1 });
    const got = (await db.query(`select * from run_efforts($1, array[$2::uuid])`, [user, run.id])).rows[0];
    for (const [key, col, tol] of [["late_pct", "late_pct", 0.6], ["up", "late_up_pct", 1.5], ["flat", "late_flat_pct", 0.6], ["beat_m", "beat_m", 0.01]]) {
      if (!(key in x)) continue;
      if (x[key] === null) assert.equal(got[col], null, `${x.tag}: ${key}`);
      else assert.ok(got[col] !== null && Math.abs(got[col] - x[key]) <= tol, `${x.tag}: ${key} is ${got[col]}, not ${x[key]}`);
    }
  }
});

const TREND = ["held", "faded", "beat_up", "beat_down"];
const half = async (seed, change) => {
  const user = await person(db, ++n);
  await db.query(`insert into events (user_id, kind, name, event_on, priority, distance_km, ascent_m, descent_m) values ($1, 'race', 'Made-up 50', current_date + 60, 'A', 50, 2000, 2000)`, [user]);
  const runs = await store(db, user, year({ seed, change }));
  return statuses(db, user, runs.filter((x) => x.day >= 240));
};

test("a year in which nothing changed: at most 1 run in 20 claims a change, and 9 in 10 are quiet", async () => {
  const seen = [];
  for (const seed of [1000, 1001, 1002, 1003]) seen.push(...await half(seed));
  assert.ok(seen.length > 200, `${seen.length} runs`);
  const claims = seen.filter((x) => TREND.includes(x.status.code) || x.status.also.some((c) => TREND.includes(c)));
  assert.ok(claims.length <= seen.length / 20, `${claims.length} of ${seen.length} claim a change that is not there`);
  assert.ok(seen.filter((x) => x.status.kind === "quiet").length >= 0.9 * seen.length, "quiet");
  // One headline, one line; and heart rate is never read off a wrist.
  for (const x of seen) {
    assert.equal(typeof x.status.headline, "string");
    if (!x.strap) assert.ok(![x.status.code, ...x.status.also].some((c) => c.startsWith("beat")), "beats from a wrist sensor");
  }
});

test("slowing 10 points more late on is found within 6 long runs", async () => {
  for (const seed of [1000, 1001]) {
    const long = (await half(seed, (day) => (day >= 240 ? { fade: 0.1 } : {}))).filter((x) => x.kind === "long");
    assert.ok(long.slice(0, 6).some((x) => [x.status.code, ...x.status.also].includes("faded")), `runner ${seed}`);
  }
});
