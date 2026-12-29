// How far off critical power is, from made-up runners whose true value is known
// (docs/decisions.md, "Running power"). Each has eight weeks of runs of one
// kind, a watch that reads up to some 8% off from one day to the next, and a
// heart that lags and has good and bad days. What the server's own view makes of
// them is held against the truth.
//
//   RUNNERS=40 node --test scripts/running-power.test.mjs    # the figures in decisions.md
import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { bootChain } from "./lib/pglite-chain.mjs";

const RUNNERS = Number(process.env.RUNNERS ?? 8);
const STEP = 5;

function chance(seed) {
  let a = seed >>> 0;
  const next = () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  return { of: (x, y) => x + (y - x) * next(), bell: () => Math.sqrt(-2 * Math.log(next() + 1e-12)) * Math.cos(2 * Math.PI * next()) };
}

// Seconds and share of critical power.
const easy = (c) => [[600, 0.6], ...Array.from({ length: 8 }, () => [c.of(200, 600), c.of(0.62, 0.76)])];
const hills = (c) => [[600, 0.6], ...Array.from({ length: 4 }, () => [[c.of(180, 900), c.of(0.82, 1)], [c.of(200, 500), 0.5]]).flat()];
const tempo = (c) => [[900, 0.65], [c.of(900, 1500), c.of(0.9, 0.98)], [600, 0.6]];
const intervals = (c) => { const x = c.of(1.03, 1.1); return [[900, 0.65], ...Array.from({ length: 5 }, () => [[200, x], [150, 0.5]]).flat(), [600, 0.6]]; };
const allOut = (s) => (c, r) => [[900, 0.65], [s, 1 + (r.reserve * c.of(0.85, 1)) / s / r.cp], [600, 0.55]];
const of = (n, f) => Array(n).fill(f);
const KINDS = {
  easy: of(24, easy),
  hilly: [...of(16, easy), ...of(8, hills)],
  tempo: [...of(16, easy), ...of(4, hills), ...of(6, tempo)],
  intervals: [...of(14, easy), ...of(4, hills), ...of(4, tempo), ...of(6, intervals)],
  "all out": [...of(16, easy), ...of(4, hills), allOut(180), allOut(720), allOut(720)],
};

/** One run: a watch 4% off (one standard deviation) and a heart 2% off, that day. */
function run(c, r, pieces) {
  const t = [], p = [], h = [], gain = 1 + 0.04 * c.bell(), day = 1 + 0.02 * c.bell();
  let left = r.reserve, heart = 0.5 * r.top, wobble = 0;
  for (const [seconds, share] of pieces) {
    for (let s = 0; s < seconds; s += STEP) {
      wobble = wobble * 0.95 + 0.011 * c.bell();
      const w = share * r.cp * (1 + wobble);
      left = Math.min(r.reserve, left - (w - r.cp) * (w > r.cp ? 1 : 0.35) * STEP);
      const used = 1 - Math.max(0, left) / r.reserve;
      const to = r.top * (0.46 + 0.44 * Math.min(w / r.cp, 1) + (w > 0.9 * r.cp ? 0.1 * used : 0)) * day;
      heart += (Math.min(to, r.top) - heart) * (1 - Math.exp(-STEP / 40));
      t.push(t.length * STEP);
      p.push(Math.round(w * gain + 4 * c.bell()));
      h.push(Math.round(heart));
    }
  }
  return { t, p, h };
}

let db;
const truth = [];
before(async () => {
  ({ db } = await bootChain({ platformTableGrants: true }));
  let n = 0;
  for (const [kind, runs] of Object.entries(KINDS)) {
    for (let i = 0; i < RUNNERS; i++) {
      n += 1;
      const c = chance(n * 7919), user = `00000000-0000-4000-9000-${String(n).padStart(12, "0")}`;
      const r = { cp: c.of(200, 330), reserve: c.of(8000, 18000), top: c.of(172, 196) };
      truth.push({ kind, user, cp: r.cp });
      await db.query("insert into auth.users (id, email) values ($1, $2)", [user, `p${n}@example.test`]);
      // How high the heart went on the hardest days of the year before.
      for (let k = 0; k < 3; k++) {
        await db.query(`insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, max_hr)
          values ($1, 'fit_upload', $2, 'running', now() - ($3 || ' days')::interval, 3000, $4)`, [user, `y${k}`, String(100 + 40 * k), Math.round(r.top * c.of(0.94, 0.99))]);
      }
      for (const [k, make] of runs.entries()) {
        const { t, p, h } = run(c, r, make(c, r));
        const id = (await db.query(`insert into activities (user_id, source, external_id, sport, started_at, elapsed_s, moving_s, max_hr, avg_power_w, power_source)
          values ($1, 'fit_upload', $2, 'running', now() - ($3 || ' days')::interval, $4, $4, $5, $6, 'native') returning id`,
          [user, `r${k}`, String(1 + (k * 53) / runs.length), t.length * STEP, Math.max(...h), p.reduce((a, b) => a + b, 0) / p.length])).rows[0].id;
        for (const [channel, unit, samples] of [["time", "s", t], ["power", "W", p], ["heart_rate", "bpm", h]]) {
          await db.query(`insert into activity_streams (activity_id, user_id, channel, unit, samples, sample_count, stride_s, power_source)
            values ($1, $2, $3, $4, $5::float8[], $6, 5, $7)`, [id, user, channel, unit, samples, samples.length, channel === "power" ? "native" : null]);
        }
      }
    }
  }
}, { timeout: 600_000 });
after(() => db?.close());

test("critical power against the truth", async (t) => {
  const found = new Map((await db.query("select user_id, method, value from v_anchor_candidates where anchor = 'critical_power'")).rows.map((r) => [r.user_id, r]));
  const at = (v, q) => [...v].sort((a, b) => a - b)[Math.min(v.length - 1, Math.floor(q * v.length))];
  const all = { cp_bests: [], cp_floor: [] };
  for (const kind of Object.keys(KINDS)) {
    const some = truth.filter((x) => x.kind === kind);
    for (const method of ["cp_bests", "cp_floor"]) {
      const off = some.filter((x) => found.get(x.user)?.method === method).map((x) => 100 * (Number(found.get(x.user).value) / x.cp - 1));
      all[method].push(...off);
      t.diagnostic(`${kind}: ${method} for ${off.length} of ${some.length}` + (off.length ? `, ${at(off, 0.5).toFixed(1)}% off in the middle, ${at(off, 0.05).toFixed(1)} to ${at(off, 0.95).toFixed(1)}` : ""));
    }
  }
  // From easy running alone it says nothing: the old rule was 22% too low and called it medium.
  assert.equal(truth.filter((x) => x.kind === "easy" && found.has(x.user)).length, 0);
  // Everyone who ran firmly gets one.
  assert.ok(truth.filter((x) => x.kind !== "easy" && !found.has(x.user)).length <= 0.05 * truth.length);
  // "Probably a little low" has to be so: seldom above the truth, and never by much below.
  assert.ok(all.cp_floor.filter((x) => x > 0).length <= 0.12 * all.cp_floor.length, `${all.cp_floor.filter((x) => x > 0).length} of ${all.cp_floor.length} above the truth`);
  assert.ok(at(all.cp_floor, 0.05) > -18 && at(all.cp_floor, 0.5) < -2);
  assert.ok(Math.abs(at(all.cp_bests, 0.5)) < 5);
});
