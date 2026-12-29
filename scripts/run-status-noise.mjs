#!/usr/bin/env node
// How often a run's status speaks when nothing changed, and how soon it finds
// a real change (feat/run-status). Made-up runners over the real migrations.
//
//   npm --prefix scripts ci
//   node scripts/run-status-noise.mjs [runners per case, default 12]
//
// The figures in docs/decisions.md 2026-12-28 "What a run says" come from here.
import { bootChain } from "./lib/pglite-chain.mjs";
import { person, statuses, store, year } from "./lib/run-athlete.mjs";

const RUNNERS = Number(process.argv[2] ?? 12);
const FROM = 180; // half a year of history before a run is counted
const CHANGE = 240; // the day the real change begins
const step = (x) => (day) => (day >= CHANGE ? x : {});
const CASES = {
  "nothing changed": { change: () => ({}) },
  "5% more ground per heartbeat": { change: step({ beat: 0.05 }), code: "beat_up" },
  "5% less ground per heartbeat": { change: step({ beat: -0.05 }), code: "beat_down" },
  "10% more ground per heartbeat": { change: step({ beat: 0.1 }), code: "beat_up" },
  "slows 5 points more late on": { change: step({ fade: 0.05 }), code: "faded" },
  "slows 10 points more late on": { change: step({ fade: 0.1 }), code: "faded" },
  "long runs grow 5% a week": { change: (day) => ({ long: day < CHANGE ? 0 : ((day - CHANGE) / 7) * 0.05 }), code: "longest" },
};

// Years of real weather (lib/run-athlete.mjs `climate`), the summer in the part
// that is counted: what the correction for heat is measured on. BEFORE=1 leaves
// the correction and its weather out (up to 20261229230000).
const HOT = { mean: 18, swing: 12, begins: 105 }, MILD = { mean: 13, swing: 6, begins: 105 };
CASES["nothing changed, mild summers"] = { change: () => ({}), climate: MILD };
CASES["nothing changed, hot summers"] = { change: () => ({}), climate: HOT };
CASES["hot summers, 5% more ground per heartbeat"] = { change: step({ beat: 0.05 }), code: "beat_up", climate: HOT };
CASES["hot summers, 10% more ground per heartbeat"] = { change: step({ beat: 0.1 }), code: "beat_up", climate: HOT };

const only = process.env.CASE, before = !!process.env.BEFORE;
const { db } = await bootChain({ beforeMigration: async (_, file) => !before || file < "20261230" });
let k = 0;
const pct = (a, b) => `${((100 * a) / b).toFixed(1)}%`;
for (const [name, c] of Object.entries(CASES)) {
  if (only && !name.includes(only)) continue;
  const codes = {}, silent = {}, first = [];
  let runs = 0, quiet = 0, also = 0, claims = 0;
  for (let i = 0; i < RUNNERS; i++) {
    const user = await person(db, ++k);
    await db.query(`insert into events (user_id, kind, name, event_on, priority, distance_km, ascent_m, descent_m) values ($1, 'race', 'Made-up 50', current_date + 60, 'A', 50, 2000, 2000)`, [user]);
    const all = await store(db, user, year({ seed: 1000 + i, change: c.change, climate: c.climate }), { weather: !before });
    await db.exec("analyze"); // plans as on a database that has lived a while
    const seen = await statuses(db, user, all.filter((x) => x.day >= (c.code ? CHANGE : FROM)));
    runs += seen.length;
    for (const x of seen) {
      codes[x.status.code] = (codes[x.status.code] ?? 0) + 1;
      if (x.status.kind === "quiet") quiet++;
      also += x.status.also.length;
      if ([x.status.code, ...x.status.also].some((y) => ["held", "faded", "beat_up", "beat_down"].includes(y))) claims++;
    }
    if (c.code) {
      const testable = seen.filter((x) => (c.code.startsWith("beat") ? x.strap : x.kind === "long"));
      const at = testable.findIndex((x) => x.status.code === c.code || x.status.also.includes(c.code));
      first.push(at < 0 ? null : at + 1);
    }
    for (const x of seen) for (const [m, why] of Object.entries(x.status.checked)) if (typeof why === "string") (silent[m] ??= {})[why] = (silent[m][why] ?? 0) + 1;
    if (process.env.SHOW) for (const x of seen) if (x.status.kind !== "quiet") console.log(`   ${x.day} ${x.kind} ${x.status.headline} | ${x.status.support}`);
  }
  if (process.env.WHY) console.log(silent);
  const found = first.filter((x) => x !== null).sort((a, b) => a - b);
  console.log(`${name}: ${runs} runs, ${pct(quiet, runs)} quiet, ${pct(claims, runs)} claim a change, ${JSON.stringify(codes)}` +
    (c.code ? `\n   ${c.code}: found for ${found.length} of ${RUNNERS} runners, after a median of ${found[Math.floor(found.length / 2)] ?? "-"} runs that could test it (${found.join(", ")})` : ""));
}
process.exit(0);
