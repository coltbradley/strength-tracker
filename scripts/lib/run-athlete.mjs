// A made-up runner for scripts/run-status-noise.mjs and run-status.test.mjs:
// a year of runs as a watch writes them, with the ways a year is noisy when
// nothing about the runner has changed. No real person's data.
//
// What varies from day to day (all seeded, so a run of it repeats):
//   - ground per heartbeat: 3.5% (sleep, stress, food), and 0.35% a degree of
//     heat over 12 C, over a year that goes from 5 C to 25 C;
//   - how much a long run slows late on: 4% on average, 3 points either way,
//     more in heat;
//   - lengths (10%), the hills of each route, stops, and how this runner takes
//     hills, which is not how the curve says (`hills`);
//   - the watch: GPS length 1%, speed and barometer noise, a wrist sensor that
//     reads high or locks on to cadence, runs without height or heart rate.
//
// `climate` makes a year with real weather: its swing, humid days, air that warms
// within a run, a runner who takes heat half or half again as badly as most, and the
// weather as a service would give it (up to 1 C off), stored as activity_weather. The
// cost in it is not the server's formula: 0.35% a degree of air over 12, 0.15% a degree
// of dew point over 14, less after hot weeks.
//
// `change(day)` is what really changes: {beat, fade, long} as fractions
// (0.05 is 5%), from that day on.

/** Seeded uniform and normal draws (mulberry32, Box-Muller). */
export function draws(seed) {
  let s = seed >>> 0;
  const r = () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  const n = (sd = 1) => sd * Math.sqrt(-2 * Math.log(1 - r())) * Math.cos(2 * Math.PI * r());
  return { r, n };
}

const cost = (i) => {
  const g = Math.max(-0.45, Math.min(0.45, i));
  return Math.max(0.8, (155.4 * g ** 5 - 30.4 * g ** 4 - 43.3 * g ** 3 + 46.3 * g ** 2 + 19.5 * g + 3.6) / 3.6);
};
const clamp = (x, a, b) => Math.max(a, Math.min(b, x));

/** Between the first and the last third a long run sees all of the warming, a short one a third. */
const minutesOf = (kind) => (kind === "long" ? 1 : 0.35);

/** Runs of `days` days, oldest first: a summary, its streams and what was said about it. */
export function year({ seed, days = 365, change = () => ({}), stride = 5, straps = 0.7, climate = null }) {
  const { r, n } = draws(seed);
  const hills = { up: 1 + n(0.06), down: 1 + n(0.06) };
  // Draws of its own, so a year without weather stays the year it was.
  const w = draws(seed + 77), own = 0.5 + w.r(), begins = climate?.begins ?? 15;
  const out = [];
  for (let day = 0; day < days; day++) {
    const week = day % 7;
    const kind = { 1: "easy", 3: "hilly", 5: "long", 6: "recovery" }[week];
    if (!kind || r() < 0.1) continue;
    const now = { beat: 0, fade: 0, long: 0, ...change(day) };
    const season = -Math.cos((2 * Math.PI * (day - begins)) / 365);
    const air = (climate?.mean ?? 15) + (climate?.swing ?? 10) * season + n(4);
    const dew = climate ? Math.min(air - 1, air - 9 + w.n(4)) : 0, warms = climate ? Math.max(-3, 1.5 + w.n(2)) : 0;
    // Hot weeks take up to a third of it away.
    const used = climate ? 1 - 0.33 * Math.max(0, season) : 1;
    const heat = climate ? own * used * (Math.max(0, air - 12) + 0.43 * Math.max(0, dew - 14)) : Math.max(0, air - 12);
    const minutes = { easy: 48, hilly: 58, long: 125 * (1 + now.long), recovery: 36 }[kind] * clamp(1 + n(0.1), 0.75, 1.3);
    const hr = { easy: 138, hilly: 143, long: 137, recovery: 128 }[kind] + n(3);
    // Metres a heartbeat on the flat, that day.
    const beat = (170 / 140) * (1 + now.beat) * (1 - 0.0035 * heat) * (1 + n(0.035));
    const fade = 0.04 + now.fade + (climate ? (air > 12 ? 0.0035 * own * warms * minutesOf(kind) : 0) : 0.001 * heat) + n(0.03);
    const trail = kind === "hilly" || kind === "long";
    const rise = trail ? 22 + n(5) : 5 + r() * 3; // metres up a km
    const wave = (trail ? 1500 : 800) * (1 + n(0.2)); // metres between tops
    const high = (rise * wave) / 1000;
    const phase = r() * 6.28;
    const T = Math.round(minutes * 60);
    const strap = r() < straps;
    const noHr = r() < 0.04, noHeight = r() < 0.04;
    const gps = 1 + n(0.01);
    const wrist = { off: n(6), locks: r() < 0.25 ? Math.floor(r() * T) : Infinity };
    const stops = Array.from({ length: Math.floor(r() * (kind === "long" ? 6 : 3)) }, () => ({ at: r() * T, s: 30 + r() * 240, paused: r() < 0.5 }));
    const c = { time: [], distance: [], altitude: [], heart_rate: [], temperature: [] };
    let t = 0, m = 0, d = 0, slow = 0, baro = 0, stopped = 0, i = 0;
    while (m < T) {
      const stop = stops.find((x) => !x.done && m >= x.at);
      if (stop) {
        stop.done = true;
        if (stop.paused) t += stop.s;
        else for (let k = 0; k < stop.s / stride; k++) {
          push(0, 95 + n(3));
          t += stride;
        }
        stopped += stop.s;
      }
      const slope = ((high * 2 * Math.PI) / wave / 2) * Math.cos((d / wave) * 2 * Math.PI + phase);
      slow = 0.97 * slow + n(0.012); // pace wanders 5% within a run
      // Heart rate climbs a little and the runner slows with it.
      const part = m / T;
      const speed = (beat * hr) / 60 * (1 - fade * clamp((part - 0.2) / 0.6, 0, 1)) * (1 + slow);
      const own = slope > 0.05 ? hills.up : slope < -0.05 ? hills.down : 1;
      const v = clamp((speed * own) / cost(slope), 0.7, 6);
      push(v, hr + 4 * part + n(2) + 60 * slope);
      d += v * stride;
      t += stride;
      m += stride;
    }
    function push(v, beats) {
      baro = 0.999 * baro + n(0.05);
      c.time.push(t);
      c.distance.push(Math.round(d * gps * 10) / 10);
      c.altitude.push(Math.round((300 + (high / 2) * Math.sin((d / wave) * 2 * Math.PI + phase) + baro + n(0.15)) * 5) / 5);
      const seen = strap ? beats : m > wrist.locks ? 162 + n(4) : beats + wrist.off + n(4);
      c.heart_rate.push(i++ % 173 === 9 ? null : Math.round(seen));
      c.temperature.push(Math.round(air + 8 + 2 * Math.sin(t / 900)));
    }
    const said = air + w.n(1), sun = 250 + 250 * w.r();
    const weather = climate && { temp: said, dew: Math.min(said, dew + w.n(1)), sun, wind: 1 + 3 * w.r(), rise: warms * minutesOf(kind) };
    if (noHr) delete c.heart_rate;
    if (noHeight) delete c.altitude;
    const mean = (xs) => xs.reduce((a, b) => a + (b ?? 0), 0) / xs.filter((x) => x !== null).length;
    const km = (d * gps) / 1000;
    const up = noHeight ? null : Math.round((d / wave) * high * (1 + n(0.05)));
    out.push({
      day, kind, trail, strap: strap && !noHr, moving: T, elapsed: Math.round(t), metres: Math.round(d * gps), up,
      down: up === null ? null : Math.round((d / wave) * high * (1 + n(0.05))), hr: noHr ? null : Math.round(mean(c.heart_rate)), km,
      // What they ate, on most long runs: about the same, reported by hand.
      carbs: kind === "long" && r() < 0.8 ? Math.round(((50 + n(6)) * T) / 3600) : null, gut: r() < 0.93 ? 0 : 2, streams: c, ...(weather ? { weather } : {}),
    });
  }
  return out;
}

const UNIT = { time: "s", distance: "m", altitude: "m", heart_rate: "bpm", temperature: "C" };
const array = (xs) => `{${xs.map((x) => (x === null ? "NULL" : x)).join(",")}}`;

/** Writes the runs as an uploaded file does, ending `endsAgo` days ago; returns them with their ids. */
export async function store(db, user, runs, { days = 365, endsAgo = 1, origin = "athlete_file", weather = true, thermometer = true } = {}) {
  // `weather` as a share: the other runs have no known place, by a draw of their own.
  const place = draws(runs.length + 9).r;
  // As the athlete: only their own session records a confirmed annotation.
  await db.query(`select set_config('app.user_id', $1, false)`, [user]);
  for (const x of runs) {
    x.id = (await db.query(
      `insert into activities (user_id, source, origin, external_id, sport_raw, sport, started_at, elapsed_s, moving_s, distance_m, ascent_m, descent_m, avg_hr)
       values ($1, 'fit_upload', $2, gen_random_uuid()::text, $3, $3, date_trunc('day', now()) - make_interval(days => $4) + interval '7 hours', $5, $6, $7, $8, $9, $10)
       returning id`,
      [user, origin, x.trail ? "trail_run" : "run", days - 1 - x.day + endsAgo, x.elapsed, x.moving, x.metres, x.up, x.down, x.hr])).rows[0].id;
    for (const [channel, samples] of Object.entries(x.streams)) {
      if (channel === "temperature" && !thermometer) continue;
      await db.query(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s) values ($1, $2, $3, $4, $5::float8[], $6, 5)`,
        [x.id, user, channel, UNIT[channel], array(samples), samples.length]);
    }
    delete x.streams;
    const placed = place() < Number(weather);
    if (x.weather && placed) {
      const { temp, dew, sun, wind, rise } = x.weather, one = (v) => Math.round(v * 10) / 10;
      const early = one(temp - rise / 2), late = one(temp + rise / 2), least = (a) => Math.min(one(dew), a);
      await db.query(
        `insert into activity_weather (activity_id, user_id, source, temp_c, dew_c, wind_mps, sun_wm2, max_temp_c, early_temp_c, early_dew_c, early_wind_mps, early_sun_wm2,
           late_temp_c, late_dew_c, late_wind_mps, late_sun_wm2, fetched_at, version)
         values ($1, $2, 'open_meteo_forecast', $3, $4, $5, $6, $7, $8, $9, $5, $6, $10, $11, $5, $6, now(), 1)`,
        [x.id, user, one(temp), least(one(temp)), one(wind), Math.round(sun), Math.max(early, late, one(temp)), early, least(early), late, least(late)]);
    }
    await db.query(`insert into activity_annotations (user_id, activity_id, hr_source, carbs_g, gi_symptoms, proposed_by) values ($1, $2, $3, $4, $5, 'athlete')`,
      [user, x.id, x.strap ? "chest_strap" : "wrist", x.carbs, x.carbs === null ? null : x.gut]);
  }
  return runs;
}

export async function person(db, n) {
  const id = `00000000-0000-4000-8000-0000005a${String(n).padStart(4, "0")}`;
  await db.query(`insert into auth.users (id, email) values ($1, $2)`, [id, `runner${n}@example.test`]);
  await db.query(`insert into user_config (user_id, tz) values ($1, 'UTC')`, [id]);
  return id;
}

/** Every run's status, oldest first. */
export async function statuses(db, user, runs) {
  const out = [];
  for (let i = 0; i < runs.length; i += 5) {
    const part = runs.slice(i, i + 5);
    const got = (await db.query(`select run_statuses($1, $2::uuid[]) s`, [user, `{${part.map((x) => x.id)}}`])).rows[0].s;
    for (const x of part) out.push({ ...x, status: got.find((s) => s.activity_id === x.id) });
  }
  return out;
}
