// Week (training-picture 3.2) and Trends (3.3) in each lead.
import { esc, mk, loadChart, loadLegend, weeksFor, weeklyBars, e1rmSpark, segc } from "./ui.mjs";

const it = (mod, k, q, au, cls = "") =>
  `<div class="it ${cls}">${mk(mod, cls !== "plan")}<span class="k">${k}</span><span class="q">${q}</span>${au ? `<span class="au${au.startsWith("~") ? " est" : ""}">${au}${au.startsWith("~") ? ` <i class="hatch-chip"></i>` : ""}</span>` : ""}</div>`;
const day = (dn, items, today = false) => `<div class="d${today ? " today" : ""}"><span class="dn">${dn}</span><div>${items.length ? items.join("") : `<div class="it plan"><span class="q">rest</span></div>`}</div></div>`;
const tot = (rows) => `<div class="tot">${rows.map(([k, v, s]) => `<div class="r"><span class="k">${k}</span><span class="v">${v}${s ? `<span class="s">${s}</span>` : ""}</span></div>`).join("")}</div>`;
const head = (title, meta, nav) => `<div class="row sp"><div><div class="ttl1">${title}</div><div class="meta">${meta}</div></div><span class="bg ink">${nav}</span></div>`;

export function weekStrength() {
  return head("This week", "7–13 DEC · STRENGTH FOCUS", "‹ Last week") + `<div class="wv">
${day("MON", [it("lift", "Lift", "Upper A · 52m · RPE 7", "364 AU"), it("run", "Run", "easy · 35m · RPE 3 · ↓22 m", "105 AU")])}
${day("TUE", [it("lift", "Lift", "Lower A · today", "", "plan")], true)}
${day("WED", [])}
${day("THU", [it("lift", "Lift", "Upper B · planned", "", "plan")])}
${day("FRI", [it("run", "Run", "easy 40 min · planned", "", "plan")])}
${day("SAT", [it("lift", "Lift", "Lower B · planned", "", "plan")])}
${day("SUN", [])}</div>
<div class="eb" style="margin-top:4px">Totals so far</div>` + tot([
    ["Load", "469 AU rated · 2 of 2 rated", "usual week 1,000–1,450"],
    ["Legs", "Lower-body hard sets: none yet", "quads 0 · glutes 0 · hams 0 · calves 0 · adductors 0"],
    ["Run", "35 min · 5.8 km · ↑24 ↓22 m", "moderate 35 · heavy 0 · severe 0 min"],
    ["Plan", "Lifts planned 4 · done 1 · to come 3", "Runs planned 2 · done 1 · to come 1 · your minimums: 3 lifts, 2 runs"],
  ]);
}

export function weekEndurance() {
  return head("Week of 30 Nov", "30 NOV – 6 DEC · ENDURANCE FOCUS", "This week ›") + `<div class="wv">
${day("MON", [it("lift", "Lift", "maintenance · 38m · RPE 6", "228 AU")])}
${day("TUE", [it("run", "Run", "easy · 62m · unrated · ↓ unknown", "~190 AU est")])}
${day("WED", [it("run", "Run", "hills · 70m · RPE 7 · ↓600 m", "490 AU")])}
${day("THU", [it("lift", "Lift", "38m · unrated", "~210 AU est")])}
${day("FRI", [it("run", "Run", "easy · 55m · RPE 3 · ↓31 m", "165 AU")])}
${day("SAT", [it("run", "Run", "long · 160m · RPE 5 · ↓1,350 m · 71 g/h · gut 1", "800 AU")])}
${day("SUN", [it("lift", "Lift", "maintenance · planned, no session", "", "plan")])}</div>` + tot([
    ["Load", "1,683 AU rated + ~400 est", "4 of 6 rated · vs usual: not enough rated sessions"],
    ["Run", "347 min · 55.9 km · ↑1,960 ↓1,981 m", "1 run's descent unknown, so descent is a floor · moderate 290 · heavy 40 · severe 17 min"],
    ["Legs", "quads 6 · glutes 7 · hams 3 · calves 4 · adductors 2", "lower-body hard sets"],
    ["Plan", "Runs planned 4 · done 4", "Lifts planned 3 · done 2 · your minimum: 1 lift"],
  ]);
}

export function weekBalanced() {
  return head("This week", "7–13 DEC · BALANCED", "‹ Last week") + `<div class="wv">
${day("MON", [it("lift", "Lift", "Upper + hinge · 48m · RPE 7", "336 AU")])}
${day("TUE", [it("run", "Run", "threshold 5 × 5 min · today · copied to your watch", "", "plan")], true)}
${day("WED", [it("run", "Run", "easy 45 min · planned", "", "plan")])}
${day("THU", [it("lift", "Lift", "Lower B · planned", "", "plan"), it("run", "Run", "easy 40 min · planned", "", "plan")])}
${day("FRI", [])}
${day("SAT", [it("run", "Run", "long 1:40 · planned", "", "plan")])}
${day("SUN", [it("run", "Run", "easy 30 min · planned", "", "plan")])}</div>
<div class="eb" style="margin-top:4px">Totals so far</div>` + tot([
    ["Load", "336 AU rated · 1 of 1 rated", "usual week 1,300–1,800"],
    ["Run", "No runs yet this week", "5 planned"],
    ["Legs", "glutes 4 · hams 4 · quads 0 · calves 0 · adductors 0", "lower-body hard sets"],
    ["Plan", "Runs planned 5 · done 0 · to come 5", "Lifts planned 2 · done 1 · to come 1 · no minimums set"],
  ]);
}

// ---- Trends cards ----
const card = (eb, inner, info = true) => `<div class="card" style="gap:8px"><div class="row sp"><span class="eb ink">${eb}</span>${info ? `<span class="bg" style="min-width:44px;justify-content:flex-end">ⓘ</span>` : ""}</div>${inner}</div>`;

export function loadCard(lead, line, id) {
  return card("Load · 26 weeks", loadChart({ id, weeks: weeksFor(lead), gapFrom: 13, gapTo: 16, gapLabel: "26-day gap" }) + loadLegend() + `<div class="sm">${line}</div><div class="cap12 dim">26-day gap in Oct: tendons and bone recover more slowly than this line suggests.</div>`);
}

const liftRow = (name, val, status, vals, sub = "") => `<div class="row" style="border-top:var(--rule-hair);padding-top:8px;min-height:52px"><div class="grow"><div class="ttl3">${name}</div><div class="meta">${val} · ${status}${sub ? " · " + sub : ""}</div></div>${e1rmSpark({ vals })}</div>`;
export function strengthCard() {
  return card("Strength · primary lifts", liftRow("Barbell Squat", "142 KG E1RM", "STEADY", [132, 134, 136, 137, 139, 140, 141, 140, 142, 141, 142]) +
    liftRow("Romanian Deadlift", "128 KG E1RM", "UP", [110, 112, 113, 116, 118, 119, 121, 123, 125, 126, 128]) +
    liftRow("Bench Press", "104 KG E1RM", "STEADY", [100, 101, 103, 102, 103, 104, 103, 105, 104, 104, 104]) +
    liftRow("Split Squat", "3×8 @ 2×24 KG", "RPE 7 → 6", [7.5, 7.5, 7, 7, 7, 7, 6.5, 6.5, 6.5, 6, 6], "FIXED LOAD"), false);
}

export function legsCard(lead) {
  const longest = lead === "run" ? [90, 100, 110, 105, 120, 130, 135, 120, 140, 150, 140, 150, 160, 60, 0, 0, 30, 70, 90, 110, 120, 130, 140, 150, 160, 40] :
    [42, 45, 40, 48, 46, 44, 50, 48, 45, 52, 50, 55, 54, 30, 0, 0, 20, 30, 38, 42, 45, 48, 46, 48, 48, 35];
  // Next allowed: 1.10 x the longest of the previous ~30 days, with the +10 min floor.
  const env = longest.map((_, i) => { const prev = Math.max(0, ...longest.slice(Math.max(0, i - 4), i)); return Math.max(prev * 1.1, prev + 10); });
  return card("Legs · 26 weeks", `<div class="meta">LONGEST RUN EACH WEEK (MIN) · DASHED: NEXT ALLOWED UNDER THE SPIKE CAP</div>` +
    weeklyBars({ vals: longest, env }) +
    `<div class="sm">This week ${lead === "run" ? "120 min · 7.1 km · longest 40 min · next allowed ≤ 2:34" : "35 min · 5.8 km · longest 35 min · next allowed ≤ 53 min"}</div>
<div class="meta">ASCENT / DESCENT VS USUAL · LOWER-BODY HARD SETS VS MINIMUM DOSE ›</div>`);
}

export const feelCard = () => card("How you feel", `<div class="sm">Energy AM 3.6 (n=5) · Resting HR 52 (n=7) · HRV 61 ms (n=6) · Sleep 7 h 12 (n=7)</div><div class="meta">EACH AGAINST YOUR OWN 28-DAY BAND · FROM GARMIN WHERE MARKED</div>`, false);

const tHead = `<div class="ttl1">Trends</div>`;
export const trendsStrength = () => tHead + loadCard("lift", "This week 469 AU · 2 of 2 rated · usual 1,000–1,450", "ls") + strengthCard() + legsCard("lift");
export const trendsEndurance = () => tHead + loadCard("run", "This week 120 AU · 1 of 1 rated · usual 1,500–2,100", "le") + legsCard("run") + strengthCard();
export const trendsBalanced = () => tHead + loadCard("both", "This week 336 AU · 1 of 1 rated · usual 1,300–1,800", "lb") + legsCard("both") + strengthCard();

export const WEEK_FRAMES = [
  { id: "W1", title: "Week · strength focus (Program tab)", purpose: "This week, mid-week. Within a day the lead's session is listed first. Totals put the lifting row (lower-body hard sets) before Running. Plan is two counts plus what is still to come; minimums are the athlete's own.", body: weekStrength, opts: { tab: "Program" } },
  { id: "W2", title: "Week · endurance focus, last week", purpose: "A complete week. Running totals lead. A planned lift with no session reads “planned, no session”, never missed. Under 70% rated, “vs usual” is withheld and says why; estimates are hatched and printed apart; a run with unknown descent makes the total a floor.", body: weekEndurance, opts: { tab: "Program" } },
  { id: "W3", title: "Week · balanced", purpose: "Training-picture order for the totals (Load, Run, Legs, Plan). On the double day the lift is listed first because no times are planned (owner decision 5).", body: weekBalanced, opts: { tab: "Program" } },
  { id: "R1", title: "Trends · strength focus", purpose: "Load stays first in every lead (it is cross-modality). Strength comes next, then Legs, then How you feel. The load chart draws only stacked bars, hatched estimates, the usual range and the two lines: no ratio, no zone colours, no Garmin load figures.", body: trendsStrength, opts: { tab: "Trends" } },
  { id: "R2", title: "Trends · endurance focus", purpose: "Load, then Legs (run minutes, the longest-run cap envelope, ascent and descent), then Strength. Same chart grammar; only the order and the data differ.", body: trendsEndurance, opts: { tab: "Trends" } },
  { id: "R3", title: "Trends · balanced", purpose: "The training-picture spec's own order (Load, Legs, Strength, How you feel), unchanged.", body: trendsBalanced, opts: { tab: "Trends" } },
];
