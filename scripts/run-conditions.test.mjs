// The weather of a run (feat/run-conditions), over the real migrations on made-up
// rows: the shared vectors (vectors/server/run_heat.json), who may read and write
// what, what the view gives (and that no place is in it), what the sync is asked
// to fetch, how the correction reaches a run's own figures, and the outlook.
//
//   npm --prefix scripts ci
//   node --test scripts/run-conditions.test.mjs
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { bootChain, root } from "./lib/pglite-chain.mjs";
import { person, store, year } from "./lib/run-athlete.mjs";

let db, n = 0;
before(async () => ({ db } = await bootChain({ platformTableGrants: true })));
after(() => db.close());

const one = async (sql, params = []) => (await db.query(sql, params)).rows[0];
const near = (a, b, tol, tag) => assert.ok(a !== null && Math.abs(a - b) <= tol, `${tag}: ${a}, not ${b}`);
const someone = async () => {
  const user = await person(db, 500 + ++n);
  await db.query(`select set_config('app.user_id', $1, false)`, [user]);
  return user;
};
/** A run at `at` (SQL) of so many minutes, with its weather. */
const run = async (user, at, { minutes = 60, sport = "run", temp, dew = 10, late = temp, early = temp, gap = null, sun = 0, wind = 2, pm25 = null } = {}) => {
  const id = (await one(`insert into activities (user_id, source, origin, external_id, sport_raw, sport, started_at, elapsed_s, moving_s, distance_m)
    values ($1, 'fit_upload', 'athlete_file', gen_random_uuid()::text, $2, $2, ${at}, $3, $3, 10000) returning id`, [user, sport, minutes * 60])).id;
  if (temp !== undefined) await db.query(`insert into activity_weather (activity_id, user_id, source, temp_c, dew_c, max_temp_c, early_temp_c, early_dew_c, late_temp_c, late_dew_c,
      sun_wm2, early_sun_wm2, late_sun_wm2, wind_mps, early_wind_mps, late_wind_mps, height_gap_m, air_source, pm25_ugm3, fetched_at, version)
    values ($1, $2, 'nasa_power', $3, $4, $3, $5, $4, $6, $4, $7, $7, $7, $8, $8, $8, $9, $10, $11, now(), 1)`,
    [id, user, temp, dew, early, late, sun, wind, gap, pm25 === null ? null : "open_meteo_cams", pm25]);
  return id;
};
/** As a role, in a transaction undone after. */
const as = async (role, user, sql, params = []) => {
  await db.exec("begin");
  try {
    await db.query(`select set_config('app.user_id', $1, true)`, [user ?? ""]);
    await db.exec(`set local role ${role}`);
    return (await db.query(sql, params)).rows;
  } finally {
    await db.exec("rollback");
  }
};

test("the shared vectors: WBGT, the cost of heat, the watch's fallback, air quality", async () => {
  const v = JSON.parse(readFileSync(join(root, "vectors/server/run_heat.json"), "utf8"));
  for (const x of v.wbgt) near((await one(`select wbgt_c($1, $2, $3, $4) v`, [x.temp, x.dew, x.sun, x.wind])).v, x.wbgt, 0.15, x.tag);
  for (const x of v.slower) near((await one(`select heat_slower($1, $2) v`, [x.wbgt, x.days])).v, x.slower, 1e-9, JSON.stringify(x));
  for (const x of v.by_watch) near((await one(`select heat_slower_by_watch($1) v`, [x.temp])).v, x.slower, 1e-9, JSON.stringify(x));
  for (const x of v.aqi) {
    const got = (await one(`select air_quality_index($1, $2) v`, [x.pm25, x.ozone])).v;
    if (x.aqi === null) assert.equal(got, null);
    else near(got, x.aqi, 2, JSON.stringify(x));
  }
});

test("the athlete reads their own, nobody else's; only the service writes; the queue and the holds are nobody's", async () => {
  const a = await someone(), b = await someone(), id = await run(a, "now() - interval '1 day'", { temp: 20 });
  await db.query(`insert into area_forecast (user_id, source, fetched_at, hours) values ($1, 'us_weather_service', now(), '[{"at": "2026-01-01T00:00:00Z"}]')`, [a]);
  for (const t of ["activity_weather", "v_activity_conditions", "area_forecast"]) {
    assert.equal((await as("authenticated", a, `select * from ${t}`)).length, 1, t);
    assert.equal((await as("authenticated", b, `select * from ${t}`)).length, 0, t);
    await assert.rejects(as("anon", null, `select * from ${t}`), /permission denied/, t);
  }
  for (const sql of [`update activity_weather set temp_c = 1`, `delete from activity_weather`, `delete from area_forecast`, `select * from weather_fetches`, `select * from weather_sources`,
    `select * from weather_due(5)`, `select * from forecast_due(5)`, `select * from run_heights('{}')`,
    `insert into activity_weather (activity_id, user_id, source, temp_c, dew_c, max_temp_c, early_temp_c, early_dew_c, late_temp_c, late_dew_c, fetched_at, version)
     values ('${id}', '${a}', 'nasa_power', 1, 1, 1, 1, 1, 1, 1, now(), 1)`]) {
    await assert.rejects(as("authenticated", a, sql), /permission denied/, sql);
  }
  await assert.rejects(as("service_role", null, `delete from activity_weather`), /permission denied/, "the sync deletes nothing");
  await assert.rejects(as("authenticated", b, `select run_outlook($1)`, [a]));
  // Another athlete's run cannot be given weather under one's own name.
  await assert.rejects(db.query(`update activity_weather set user_id = $1 where activity_id = $2`, [b, id]), /foreign key/);
  // It goes with the run, and only then.
  await db.query(`delete from activities where id = $1`, [id]);
  assert.equal((await one(`select count(*)::int n from activity_weather where activity_id = $1`, [id])).n, 0);
});

test("the view: the run's own height above sea, its hot days, and no place", async () => {
  const user = await someone();
  const cols = (await db.query(`select column_name c from information_schema.columns where table_name = 'v_activity_conditions'`)).rows.map((x) => x.c);
  assert.ok(!cols.some((c) => /^(lat|lon|min|max)_?(lat|lon)?$|grid|place|gap/.test(c)), cols.join());
  const high = await run(user, "now() - interval '40 days'", { temp: 20, dew: 10, gap: 1000 }), c = await one(`select * from v_activity_conditions where activity_id = $1`, [high]);
  assert.deepEqual([Number(c.temp_c), Number(c.dew_c), c.heat_days], [13.5, 8, 0]);
  for (let d = 3; d <= 9; d += 2) await run(user, `now() - interval '${d} days'`, { temp: 30, dew: 20, sun: 500 });
  await run(user, `now() - interval '4 days'`, { temp: 30, dew: 20, sun: 500, minutes: 20 }); // too short to count
  await run(user, `now() - interval '20 days'`, { temp: 30, dew: 20, sun: 500 }); // too long ago
  const last = await run(user, "now() - interval '1 day'", { temp: 28, dew: 18, early: 25, late: 31, sun: 500 }), x = await one(`select * from v_activity_conditions where activity_id = $1`, [last]);
  assert.equal(x.heat_days, 4);
  near(Number(x.slower), 0.004 * (Number(x.wbgt_c) - 13) * 0.8, 0.0003, "used to it a little");
  assert.ok(Number(x.late_slower) > 0.008 && Number(x.late_slower) < 0.03, "it grew hotter");
  const cold = await one(`select slower from v_activity_conditions where activity_id = $1`, [await run(user, "now()", { temp: 6, dew: 2 })]);
  assert.equal(Number(cold.slower), 0, "a cool day costs nothing");
});

test("hot days are the athlete's own days: an evening and the next morning in California are two", async () => {
  const user = await someone(), tz = "America/Los_Angeles";
  await db.query(`update user_config set tz = $2 where user_id = $1`, [user, tz]);
  const at = (ago, hour) => `(date_trunc('day', now() at time zone '${tz}') - interval '${ago} days' + interval '${hour} hours') at time zone '${tz}'`;
  // 18:00, and 06:00 the next day: one day by UTC.
  await run(user, at(3, 18), { temp: 30, dew: 20, sun: 500 });
  await run(user, at(2, 6), { temp: 30, dew: 20, sun: 500 });
  const last = await run(user, at(1, 7), { temp: 10, dew: 5 });
  assert.equal((await one(`select heat_days from v_activity_conditions where activity_id = $1`, [last])).heat_days, 2);
  await db.query(`insert into area_forecast (user_id, source, fetched_at, hours) select $1, 'open_meteo_forecast', now(),
    jsonb_agg(jsonb_build_object('at', date_trunc('hour', now()) + h * interval '1 hour', 'temp_c', 32, 'dew_c', 20, 'wind_mps', 2, 'sun_wm2', 0)) from generate_series(-24, 71) h`, [user]);
  const said = (await one(`select run_outlook($1) o`, [user])).o;
  near(said.at(-1).slower, (await one(`select heat_slower(wbgt_c(32, 20, 0, 2), 2) s`)).s, 1e-4, "and before the next run");
});

test("what is asked next: outdoor runs that are over, newest first, one athlete's or everyone's, until done", async () => {
  await db.exec(`delete from activity_weather; delete from activities`);
  const a = await someone(), b = await someone();
  const old = await run(a, "now() - interval '9 days'"), fresh = await run(a, "now() - interval '2 hours'"), other = await run(b, "now() - interval '3 days'");
  await run(a, "now() - interval '1 day'", { sport: "treadmill_run" });
  await run(a, "now() - interval '1 day'", { sport: "ride" });
  await run(a, "now() - interval '10 minutes'"); // still going
  const due = async (user = null, limit = 9) => (await as("service_role", null, `select * from weather_due($1, $2)`, [limit, user])).map((x) => x.activity_id);
  assert.deepEqual(await due(), [fresh, other, old]);
  assert.deepEqual(await due(a, 1), [fresh]);
  const set = (id, user, state, at) => db.query(`insert into weather_fetches (activity_id, user_id, attempts, next_at, state) values ($1, $2, 1, ${at}, $3)`, [id, user, state]);
  await set(fresh, a, "waiting", "now() + interval '1 hour'");
  await set(other, b, "done", "now()");
  await set(old, a, "no_place", "now() - interval '1 minute'");
  assert.deepEqual(await due(), [old], "a route may have come since");
  await db.query(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s) values ($1, $2, 'altitude', 'm', '{100,NULL,200}', 3, 5)`, [old, a]);
  assert.equal((await one(`select height_m from weather_due(5, $1)`, [a])).height_m, 150);
});

test("a run's own figures: late slowing less what the day explains, the watch's thermometer where there is no weather", async () => {
  const user = await someone();
  const runs = await store(db, user, year({ seed: 4, days: 60, climate: { mean: 24, swing: 2 } })), ids = `{${runs.map((x) => x.id)}}`;
  const read = async () => new Map((await db.query(`select * from run_efforts($1, $2::uuid[])`, [user, ids])).rows.map((x) => [x.activity_id, x]));
  const seen = new Map((await db.query(`select activity_id, slower::float8 s, late_slower::float8 l from v_activity_conditions where user_id = $1`, [user])).rows.map((x) => [x.activity_id, x]));
  const withIt = await read();
  await db.query(`delete from activity_weather where user_id = $1`, [user]);
  const without = await read();
  let told = 0;
  for (const [id, x] of withIt) {
    const w = seen.get(id), y = without.get(id);
    near(x.slower, w.s, 1e-9, "the weather's");
    if (y.temp_c !== null) near(y.slower, 0.003 * Math.max(0, y.temp_c - 18), 1e-9, "the watch's");
    assert.equal(x.beat_m, y.beat_m, "the ground per heartbeat is as run");
    if (x.late_pct === null) continue;
    told++;
    near(1 + x.late_pct / 100, (1 + y.late_pct / 100) * Math.exp(w.l), 1e-9, "late");
    near(x.late_heat, 100 * (Math.exp(w.l) - 1), 1e-9, "late heat");
    assert.equal(y.late_heat, 0);
  }
  assert.ok(told >= 3, `${told} long runs`);
});

test("the outlook: heat with the hours that halve it, smoke before heat, and nothing on a fine day or from an old forecast", async () => {
  const user = await someone();
  // They run at 16:00 for an hour.
  for (let d = 2; d < 20; d += 3) await run(user, `date_trunc('day', now() at time zone 'UTC') at time zone 'UTC' - interval '${d} days' + interval '16 hours 10 minutes'`, { minutes: 55 });
  const outlook = async (temp, { pm25 = () => 5, ago = "0 hours", height = null } = {}) => {
    const hours = [];
    for (let h = 0; h < 48; h++) hours.push({ h, temp_c: temp(h % 24, h >= 24), dew_c: 16, wind_mps: 2, sun_wm2: h % 24 > 8 && h % 24 < 18 ? 600 : 0, pm25: pm25(h >= 24), ozone: 40 });
    await db.query(`insert into area_forecast (user_id, source, fetched_at, height_gap_m, hours)
      select $1, 'open_meteo_forecast', now() - $3::interval, $4, (select jsonb_agg(x || jsonb_build_object('at', to_char(date_trunc('day', now() at time zone 'UTC') + (x ->> 'h')::int * interval '1 hour', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))) from jsonb_array_elements($2::jsonb) x)
      on conflict (user_id) do update set hours = excluded.hours, fetched_at = excluded.fetched_at, height_gap_m = excluded.height_gap_m`, [user, JSON.stringify(hours), ago, height]);
    // Tomorrow alone: what is left of today depends on when this test runs.
    const o = (await one(`select run_outlook($1) o, (now() at time zone 'UTC')::date + 1 = any (select (x ->> 'on')::date from jsonb_array_elements(coalesce(run_outlook($1), '[]')) x) t,
      ((now() at time zone 'UTC')::date + 1)::text d`, [user]));
    return (o.o ?? []).find((x) => x.on === o.d) ?? null;
  };
  const hot = (h) => 18 + 14 * Math.max(0, Math.sin(((h - 7) / 14) * Math.PI));
  const heat = await outlook(hot);
  assert.deepEqual([heat.kind, heat.hour, heat.temp_c > 28, heat.slower >= 0.03], ["heat", 16, true, true]);
  assert.ok(heat.before >= 5 && heat.before <= 10 && heat.after >= 18, JSON.stringify(heat));
  assert.equal(await outlook(() => 14), null, "a cool day says nothing");
  assert.equal(await outlook(hot, { height: 3000 }), null, "it is cool up there");
  assert.equal(await outlook(hot, { ago: "19 hours" }), null, "an old forecast says nothing");
  const smoke = await outlook(hot, { pm25: (tomorrow) => (tomorrow ? 80 : 5) });
  assert.deepEqual([smoke.kind, smoke.aqi > 150, smoke.other_day_ok], ["air", true, false], "today is clean but hot: no better");
  const past = (await one(`select extract(hour from now() at time zone 'UTC')::int h`)).h >= 16;
  assert.equal((await outlook(() => 14, { pm25: (tomorrow) => (tomorrow ? 80 : 5) })).other_day_ok, !past, "today is clean and cool, while its hour is to come");
  assert.equal((await outlook(() => 14, { pm25: (tomorrow) => (tomorrow ? 37 : 33) })).other_day_ok, false, "hardly cleaner is not better");
  const both = await outlook(hot, { pm25: (tomorrow) => (tomorrow ? 80 : 5) });
  assert.deepEqual([both.before, both.after], [null, null]);
  assert.equal((await one(`select run_outlook($1) o`, [await someone()])).o, null, "no forecast");
});
