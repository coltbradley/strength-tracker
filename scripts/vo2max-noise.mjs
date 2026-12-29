// How far off our own VO2 max is, and how often it would claim a change that is
// not there: made-up runners whose true value is known. Evidence for
// docs/decisions.md 2026-12-28 "Our own VO2 max". Not a test.
//   node scripts/vo2max-noise.mjs [runners]
const N = Number(process.argv[2] ?? 4000);
let seed = 3;
const unit = () => { seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const normal = (m = 0, s = 1) => m + s * Math.sqrt(-2 * Math.log(unit() || 1e-12)) * Math.cos(2 * Math.PI * unit());
const mean = (x) => x.reduce((a, b) => a + b, 0) / x.length;
const cost = (v) => { const k = v * 3.6; return 2.209 + 3.163 * k + 0.000525542 * k ** 3; };
const speed = (o) => { let a = 0, b = 9; for (let i = 0; i < 40; i++) { const m = (a + b) / 2; if (cost(m) < o) a = m; else b = m; } return a; };
const people = Array.from({ length: N }, () => {
  const top = normal(187, 9), rest = normal(52, 7);
  return { v: 35 + 30 * unit(), eco: normal(1, 0.06), a: normal(10.43, 4), top, rest, seen: top + 4 * Math.log(unit() || 1e-12), restSeen: rest + normal(0, 2) };
});
// A run at 68% of the reserve. `heat`: beats a hot day adds at the height of summer.
function year(p, { days = 365, runs = 40, change = 0, heat = 5, noise = 0.03 } = {}) {
  const hr = p.rest + 0.68 * (p.top - p.rest);
  return Array.from({ length: runs }, () => days * unit()).sort((x, y) => x - y).map((d) => {
    const warm = heat * Math.max(0, Math.sin((2 * Math.PI * (d + (days < 100 ? 0 : 60))) / 365));
    const share = (((hr - warm - p.rest) / (p.top - p.rest)) * 100 - p.a) / 90.95;
    return { d, hr, v: speed((Math.max(5, p.v + (change * d) / days) * share) / p.eco) * Math.exp(normal(0, noise)) };
  });
}
const own = (p, r, top = p.seen) => cost(r.v) / ((((r.hr - p.restSeen) / (top - p.restSeen)) * 100 - 10.43) / 90.95);
function show(name, e) {
  const s = e.map((x) => 100 * x).sort((a, b) => a - b), m = mean(s);
  console.log(`${name.padEnd(54)} bias ${m.toFixed(1).padStart(6)}%  sd ${Math.sqrt(mean(s.map((x) => (x - m) ** 2))).toFixed(1).padStart(4)}  8 in 10 from ${s[Math.floor(N * 0.1)].toFixed(0)} to ${s[Math.floor(N * 0.9)].toFixed(0)}`);
}
const level = (o, top) => people.map((p) => mean(year(p, o).map((r) => own(p, r, top?.(p)))) / p.v - 1);
show("level, 40 runs over a year", level());
show("  no heat", level({ heat: 0 }));
show("  heat of 10 beats", level({ heat: 10 }));
for (const off of [-15, -10, 0, 10]) show(`  highest heart rate off by ${off}`, level({}, (p) => p.top + off));

// The first rule, MonthsChange.swift's, which heat fools. The app now reads HeldTrend; its figures come from OwnVO2MaxTests.swift.
function clear(r, y) {
  const w = (r.at(-1).d - r[0].d) / 3, E = y.filter((_, i) => r[i].d - r[0].d <= w), L = y.filter((_, i) => r.at(-1).d - r[i].d <= w);
  if (E.length < 4 || L.length < 4) return 0;
  const ss = (x) => { const m = mean(x); return x.reduce((a, b) => a + (b - m) ** 2, 0); };
  const f = E.length + L.length - 2, s = Math.sqrt((ss(E) + ss(L)) / f), z = 2.5758;
  const t = z + (z ** 3 + z) / (4 * f) + (5 * z ** 5 + 16 * z ** 3 + 3 * z) / (96 * f * f), by = mean(L) - mean(E);
  return Math.abs(by) >= Math.max(0.02 * mean(y), 1.25 * s, t * s * Math.sqrt(1 / E.length + 1 / L.length)) ? Math.sign(by) : 0;
}
const some = people.slice(0, 2000);
for (const [name, days, runs] of [["year", 365, 40], ["quarter", 91, 14]]) {
  for (const heat of [0, 5, 10]) {
    const said = (change) => some.map((p) => { const r = year(p, { days, runs, heat, change }); return clear(r, r.map((x) => own(p, x))); });
    const pct = (x) => ((100 * x.filter(Boolean).length) / some.length).toFixed(0).padStart(3);
    console.log(`a ${name}, heat ${String(heat).padStart(2)}: a change said when there is none ${pct(said(0).map((x) => x !== 0))} in 100; 4 points more, seen ${pct(said(4).map((x) => x > 0))} in 100`);
  }
}

// The other way: the hardest efforts of 20 to 60 minutes (Daniels and Gilbert's share by time).
const held = (t) => 0.8 + 0.1894393 * Math.exp(-0.012778 * t) + 0.2989558 * Math.exp(-0.1932605 * t);
function effort(p, t, share) {
  const f = Math.min(1, held(t) * Math.exp(normal(0, 0.035))) * share;
  return { v: speed((p.v * f) / p.eco), hr: ((p.a + 90.95 * f) / 100) * (p.top - p.rest) + p.rest + normal(0, 3), t };
}
const from = (e) => cost(e.v) / held(e.t), printed = (e) => { const k = e.v * 60; return (-4.6 + 0.182258 * k + 0.000104 * k * k) / held(e.t); };
const race = people.map((p) => effort(p, 20 + 40 * unit(), 0.97 + 0.03 * unit())), again = people.map((p, i) => effort(p, race[i].t, 0.97 + 0.03 * unit()));
const hard = people.map((p, i) => effort(p, race[i].t, 0.84 + 0.11 * unit()));
show("efforts: an all-out race", race.map((e, i) => from(e) / people[i].v - 1));
show("  Daniels and Gilbert's own cost of running", race.map((e, i) => printed(e) / people[i].v - 1));
for (const bar of [0.9, 0.94]) {
  const kept = (x) => ((100 * x.filter((e, i) => e.hr >= bar * people[i].seen).length) / N).toFixed(0);
  console.log(`heart rate over ${100 * bar}% of the highest seen: keeps ${kept(race)} in 100 all-out races, and ${kept(hard)} in 100 hard runs that were not`);
}
console.log(`two all-out races, no real change, over 4% apart: ${((100 * race.filter((e, i) => Math.abs(from(e) / from(again[i]) - 1) > 0.04).length) / N).toFixed(0)} in 100`);
