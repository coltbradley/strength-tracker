// What a run says (feat/run-status), on made-up runs over the real migrations:
// the shared vectors (vectors/server/run_efforts.json, heart_strap.json and
// race_build.json) against run_efforts, hill_cost, run_facts and race_readiness, and a small version of scripts/run-status-noise.mjs, so a change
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

/** A signed-in athlete, as store() is. */
const athlete = async () => {
  const user = await person(db, ++n);
  await db.query(`select set_config('app.user_id', $1, false)`, [user]);
  return user;
};
const vectors = (name) => JSON.parse(readFileSync(join(root, "vectors/server", name), "utf8"));
/** A run by its totals alone, `ago` days before today. */
const add = async (user, x) => (await db.query(
  `insert into activities (user_id, source, origin, external_id, sport_raw, sport, started_at, elapsed_s, moving_s, distance_m, ascent_m, descent_m)
   values ($1, 'fit_upload', 'athlete_file', gen_random_uuid()::text, $2, $2, (current_date - $3::int + time '07:00') at time zone 'UTC', $4, $5, $6, $7, $8) returning id`,
  [user, x.sport ?? "trail_run", x.ago, x.elapsed * 60, x.moving * 60, x.km * 1000, x.up, x.down])).rows[0].id;

test("the shared vectors: whose heart rate is a strap's", async () => {
  const user = await athlete();
  for (const [i, x] of vectors("heart_strap.json").cases.entries()) {
    const id = await add(user, { ago: i + 1, elapsed: 60, moving: 60, km: 10, up: 0, down: 0 });
    for (const [channel, unit, stride] of [...(x.beats ? [["rr", "ms", null]] : []), ...(x.balance ? [["gct_balance", "pct", 1]] : [])]) {
      await db.query(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s) values ($1, $2, $3, $4, '{50}', 1, $5)`,
        [id, user, channel, unit, stride]);
    }
    if (x.said) await db.query(`insert into activity_annotations (user_id, activity_id, hr_source, proposed_by) values ($1, $2, $3, 'athlete')`, [user, id, x.said]);
    const got = (await db.query(`select strap from run_facts($1, current_date - 40, current_date) where activity_id = $2`, [user, id])).rows[0];
    assert.equal(got.strap, x.strap, x.tag);
  }
});

test("the shared vectors: the weeks before a race, as the app's card counts them", async () => {
  for (const x of vectors("race_build.json").cases) {
    const user = await athlete(), ids = [];
    for (const r of x.runs) ids.push(await add(user, r));
    const race = async (on, r, priority) => (await db.query(
      `insert into events (user_id, kind, name, event_on, priority, distance_km, ascent_m, descent_m, activity_id)
       values ($1, 'race', 'Made-up race', current_date + $2::int, $3, $4, $5, $6, $7) returning id`,
      [user, on, priority, r.km, r.up ?? null, r.down ?? null, r.run === undefined ? null : ids[r.run]])).rows[0].id;
    for (const r of x.races) await race(-r.ago, r, "B");
    const id = await race(x.race.in, x.race, "A");
    const got = (await db.query(`select race_readiness($1, $2) r`, [user, id])).rows[0].r;
    const by = Object.fromEntries(got.measures.map((m) => [m.measure, m]));
    const said = (v) => (v === "unknown" ? null : v);
    const { long_run_min: long, descent_m: down, ascent_m: up } = by;
    assert.deepEqual({ now: said(long.now), now_km: said(long.now_km), own: said(long.own), own_km: said(long.own_km) }, x.long, x.tag);
    assert.deepEqual({ now: said(down.now), own: said(down.own) }, x.descent, x.tag);
    if (x.ascent) assert.deepEqual({ now: said(up.now), own: said(up.own) }, x.ascent, x.tag);
  }
});

const TREND = ["held", "faded", "beat_up", "beat_down"];
/** A race ahead: without one a run says nothing of the trend. */
const race = (user) => db.query(`insert into events (user_id, kind, name, event_on, priority, distance_km, ascent_m, descent_m) values ($1, 'race', 'Made-up 50', current_date + 60, 'A', 50, 2000, 2000)`, [user]);
const half = async (seed, change) => {
  const user = await person(db, ++n);
  await race(user);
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

/** 28 flat runs, one every fourth day, newest last: `of(i)` gives ground per heartbeat beside the usual, and whether the heat is known. */
const plain = async (of) => {
  const user = await person(db, ++n), runs = [];
  await race(user);
  for (let i = 0; i < 28; i++) {
    const { beat = 1, known = true } = of(i), v = 2.8 * beat, c = { time: [], distance: [], altitude: [], heart_rate: [] };
    for (let t = 0; t <= 3000; t += 5) { c.time.push(t); c.distance.push(v * t); c.altitude.push(300); c.heart_rate.push(140); }
    runs.push({ day: i * 4, trail: false, strap: true, moving: 3000, elapsed: 3000, metres: Math.round(3000 * v), up: 0, down: 0, hr: 140, carbs: null, streams: c,
      ...(known ? { weather: { temp: 10, dew: 5, sun: 0, wind: 2, rise: 0 } } : {}) });
  }
  const seen = await statuses(db, user, (await store(db, user, runs, { days: 109 })).slice(-8));
  return seen.map((x) => [x.status.code, ...x.status.also].find((c) => c.startsWith("beat_"))).filter(Boolean);
};

test("a run whose heat nobody knows is not held against runs whose heat is known, while there are enough of those", async () => {
  // Two of three runs before the last six were slowed 8% by heat that nobody knows of.
  assert.deepEqual(await plain((i) => (i < 22 && i % 3 ? { beat: 0.92, known: false } : {})), [], "nothing changed");
  // With no heat known at all a gain is still found.
  assert.deepEqual(await plain((i) => ({ beat: (i < 22 ? 1 : 1.08) * (i % 2 ? 1.01 : 0.99), known: false })), ["beat_up"]);
});

test("ground per heartbeat: a change that chance brings to most runners once a year is not said, a plain one is", async () => {
  const last = (gain) => (i) => ({ beat: (i < 22 ? 1 : 1 + gain) * (i % 2 ? 1.033 : 0.967) });
  assert.deepEqual(await plain(last(0.041)), [], "between 2 and 2.5 of the usual spread");
  assert.deepEqual(await plain(last(0.08)), ["beat_up"]);
});
