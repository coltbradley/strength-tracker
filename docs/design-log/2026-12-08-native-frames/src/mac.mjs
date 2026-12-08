// Mac (desk) frames and the entry-point map.
import { esc, mk, verdict, focusLine, pic, btnP, btnO, receipt, segc, loadChart, loadLegend, weeksFor, weeklyBars, e1rmSpark, multiChart, routeMap, zoneBars, bandSpark, mac } from "./ui.mjs";
import { heroLift, heroRun, RUNS, FOCUS, liftNothing, runNothing } from "./today.mjs";
import { DETAIL_CELLS, chartRows, lapsTable, ZONES, annotations, plannedReceipt, wellness as _w } from "./garmin.mjs";
import { transitionSheet } from "./navtransition.mjs";

const seasonStrip = (now) => {
  const blocks = [["Off-season", "Strength", "Jun–Sep"], ["Speed build (half)", "Balanced", "Sep–Nov"], ["Bridge", "Endurance", "Dec–Jan"], ["Ultra specific", "Endurance", "Jan–Apr"], ["Taper and race", "Endurance", "May"], ["Recovery, bridge back", "Strength", "Jun"]];
  return `<div class="strip">${blocks.map(([n, l, d], i) => `<div class="${i === now ? "now" : ""}" style="flex:${i === 3 ? 1.6 : 1}"><span class="k">${l}${i === now ? " · now" : ""}</span>${esc(n)}<br><span class="dim">${d}</span></div>`).join("")}</div>`;
};

const mcard = (eb, inner) => `<div class="card" style="gap:8px;min-width:0"><div class="eb ink">${eb}</div>${inner}</div>`;

const mLoad = (lead, line, id) => mcard("Load · 26 weeks", loadChart({ id, weeks: weeksFor(lead), w: 242, h: 170, gapFrom: 13, gapTo: 16, gapLabel: "gap" }) + loadLegend() + `<div class="cap12">${line}</div><div class="cap12 dim">26-day gap in Oct: tendons and bone recover more slowly than this line suggests.</div>`);
const mStrength = () => mcard("Strength", ["Barbell Squat · 142 kg · steady", "Romanian Deadlift · 128 kg · up", "Bench Press · 104 kg · steady", "Split Squat · 3×8 @ 2×24 kg · RPE 7 → 6"].map((t, i) => `<div class="row sp" style="border-top:var(--rule-hair);padding-top:6px"><span class="cap12">${t}</span>${e1rmSpark({ w: 90, h: 30, vals: [[132, 134, 136, 139, 140, 141, 142, 141, 142], [110, 113, 116, 119, 121, 123, 125, 126, 128], [100, 101, 103, 102, 104, 103, 105, 104, 104], [7.5, 7.5, 7, 7, 7, 6.5, 6.5, 6, 6]][i] })}</div>`).join(""));
const mLegs = (lead) => mcard("Legs", `<div class="meta">LONGEST RUN EACH WEEK (MIN)</div>` + weeklyBars({ w: 242, h: 140, vals: lead === "run" ? [90, 100, 110, 105, 120, 130, 135, 120, 140, 150, 140, 150, 160, 60, 0, 0, 30, 70, 90, 110, 120, 130, 140, 150, 160, 40] : [42, 45, 40, 48, 46, 44, 50, 48, 45, 52, 50, 55, 54, 30, 0, 0, 20, 30, 38, 42, 45, 48, 46, 48, 48, 35], env: null }) + `<div class="cap12">${lead === "run" ? "Ascent 1,960 · descent 1,981 m + 1 unknown last week · usual 1.4–2.3k" : "Ascent 24 · descent 22 m this week"}</div>`);
const mFeel = () => mcard("How you feel", pic([["Energy", "AM 3.6 (n=5)"], ["Rest HR", "52 bpm (n=7) · Garmin"], ["HRV", "61 ms (n=6) · Garmin"], ["Sleep", "7 h 12 (n=7) · Garmin"]]));

const glanceS = pic([["Load", "Week so far 469 AU · 2 of 2 rated", "usual week 1,000–1,450"], ["Strength", "Squat 142 kg e1RM · steady"], ["Legs", "Longest run 48 min in 30 days · next ≤ 53 min"], ["Feel", "Energy AM 3.6 (n=5) · no open episodes"]]);
const glanceE = pic([["Load", "Week so far 120 AU · 1 of 1 rated", "usual week 1,500–2,100"], ["Legs", "Longest run 2:20 in 30 days · next ≤ 2:34"], ["Strength", "Squat 138 kg e1RM · steady"], ["Feel", "Left knee 2/10 since Fri, better AM", "energy AM 3.4 (n=6)", "rail"]]);
const glanceB = pic([["Load", "Week so far 336 AU · 1 of 1 rated", "usual week 1,300–1,800"], ["Legs", "Longest run 1:30 in 30 days · next ≤ 1:39"], ["Strength", "Squat 140 kg e1RM · up"], ["Feel", "Energy AM 3.8 (n=4)"]]);

const top = (v, focus, now) => `<div class="mgrid" style="grid-template-columns: 1fr 1.25fr;align-items:end"><div style="display:flex;flex-direction:column;gap:6px"><div class="eb acc">Tuesday 8 December</div>${v}${focus}</div>${seasonStrip(now)}</div>`;

export function dashStrength() {
  return top(verdict({ text: "On plan. Nothing flagged." }), FOCUS.strength, 0) +
    `<div class="mgrid" style="grid-template-columns: 1.1fr 1fr">
<div style="display:flex;flex-direction:column;gap:12px">${heroLift({ button: `<span class="bp inl" style="align-self:flex-start;min-width:180px">Go</span>` })}${runNothing("Runs this week 1 · your minimum 2 · next: Fri easy 40 min")}</div>
<div><div class="eb">At a glance</div>${glanceS}</div></div>
<div class="mgrid" style="grid-template-columns: repeat(4, 1fr)">${mLoad("lift", "This week 469 AU · 2 of 2 rated · usual 1,000–1,450", "mls")}${mStrength()}${mLegs("lift")}${mFeel()}</div>`;
}

export function dashEndurance() {
  return top(verdict({ text: "On plan. One thing to watch: left knee.", ptr: "Feel" }), FOCUS.endurance, 3) +
    `<div class="mgrid" style="grid-template-columns: 1.1fr 1fr">
<div style="display:flex;flex-direction:column;gap:12px">${heroRun({ title: "Hill repeats", meta: "About 70 min · one target: RPE", steps: [["Warm-up", "15 min easy, 4 strides"], ["Work", "6 × 4 min uphill at RPE 7–8, jog down"], ["Cool-down", "10 min easy"]], button: `<div class="row"><span class="bp inl" style="min-width:180px">Open run</span><span class="bo inl">Copy to watch again</span></div>` })}${liftNothing("Lifts this week 0 · your minimum 1 · next: Thu maintenance")}</div>
<div><div class="eb">At a glance</div>${glanceE}</div></div>
<div class="mgrid" style="grid-template-columns: repeat(4, 1fr)">${mLoad("run", "This week 120 AU · 1 of 1 rated · usual 1,500–2,100", "mle")}${mLegs("run")}${mStrength()}${mFeel()}</div>`;
}

export function dashBalanced() {
  return top(verdict({ text: "On plan. Nothing flagged." }), focusLine("Balanced · Speed build to the half", "Thursday's double day: both sessions get the same card"), 1) +
    `<div class="mgrid" style="grid-template-columns: 1fr 1fr 0.9fr">
${heroLift({ title: "Lower B · heavy", meta: "6 movements · 18 sets · about 50 min", first: "<b>Trap Bar Deadlift</b> 4×3 @ 160 kg", then: "then Bulgarian Split Squat 3×8 @ 2×20 kg", cue: "", button: `<span class="bp inl" style="align-self:flex-start;min-width:160px">Go</span>`, eyebrow: "Thu 10 Dec · Lift" })}
${heroRun({ title: "Easy run", meta: "40 min · RPE 2–3 · HR ceiling 146", rc: "Copied to your watch · Tue", button: `<span class="bp inl" style="align-self:flex-start;min-width:160px">Open run</span>`, eyebrow: "Thu 10 Dec · Run", extra: `<div class="sm dim">At least 3 h after the lift, 6 h if you can.</div>` })}
<div><div class="eb">At a glance</div>${glanceB}</div></div>
<div class="mgrid" style="grid-template-columns: repeat(4, 1fr)">${mLoad("both", "This week 336 AU · 1 of 1 rated · usual 1,300–1,800", "mlb")}${mLegs("both")}${mStrength()}${mFeel()}</div>`;
}

// ---- activity list + detail at desk scale ----
const lrow = (on, dt, t, l1, l2, tag = "") => `<div class="ar" style="${on ? "background:var(--surface-key);border-radius:8px;" : ""}padding-left:8px"><span class="dt">${dt}</span><div class="m"><div class="t">${t}${tag ? `<span class="tag">${tag}</span>` : ""}</div><div class="s">${l1}<br>${l2}</div></div></div>`;

export function macActivity() {
  const list = `<div style="width:330px;flex:none;display:flex;flex-direction:column;gap:8px;border-right:var(--rule-hair);padding-right:16px">
${segc(["Strength", "Endurance", "Body"], "Endurance")}
<div class="lst"><div class="wh"><span class="eb ink">Week of 7 Dec</span></div>
${lrow(false, "MON<br>7 DEC", "Treadmill run", "40:00 · 7.1 km · no elevation", "RPE 3 · Garmin")}
<div class="wh"><span class="eb ink">Week of 30 Nov</span><span class="meta">4 RUNS · 55.9 KM</span></div>
${lrow(true, "SAT<br>5 DEC", "Trail run", "2:40:12 · 24.6 km · ↑1,330 ↓1,350", "RPE 5 · file + Garmin", "2 copies")}
${lrow(false, "FRI<br>4 DEC", "Run", "55:02 · 9.8 km · ↑35 ↓31", "RPE 3 · Garmin")}
${lrow(false, "WED<br>2 DEC", "Hill repeats", "1:10:20 · 11.2 km · ↑560 ↓600", "RPE 7 · Garmin")}
${lrow(false, "TUE<br>1 DEC", "Run", "1:02:15 · 10.3 km · ↑35 ↓ unknown", "unrated · file import")}
<div class="wh"><span class="eb ink">Week of 23 Nov</span></div>
${lrow(false, "SUN<br>29 NOV", "Hike", "1:30:05 · 5.2 km · ↑410 ↓405", "unrated · Garmin")}</div>
<span class="bo">Import a file</span></div>`;
  const sgM = `<div class="sg sg4">${DETAIL_CELLS.map(([k, v, s]) => `<div style="min-height:48px"><div class="k">${k}</div><div class="v" style="font-size:17px">${v}</div><div class="s">${s}</div></div>`).join("")}</div>`;
  const detail = `<div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:12px">
<div class="row sp"><div><div class="ttl1">Long trail run</div><div class="meta">SAT 5 DEC · 07:12–09:52 · FENIX 7 PRO SOLAR · FROM GARMIN · 2 COPIES: YOUR FIT FILE (COUNTS), GARMIN CONNECT</div></div>
<div class="row" style="gap:8px"><span class="meta">RPE 5 · RECORDED SAT 10:21</span><span class="bo inl" style="white-space:nowrap">Change RPE</span></div></div>
<div class="mgrid" style="grid-template-columns: 340px 1fr;align-items:start">${routeMap({ w: 340, h: 176 })}${sgM}</div>
<div class="mgrid" style="grid-template-columns: 1.55fr 1fr">
<div>${multiChart({ w: 479, rows: chartRows(), xh: 72, compact: true, readout: "1:12:00 · 152 bpm · 7:48 /km · 812 m · 286 W" })}</div>
<div style="display:flex;flex-direction:column;gap:8px"><div class="eb ink">Laps</div>${lapsTable()}</div></div>
<div class="mgrid" style="grid-template-columns: 0.9fr 1.3fr 0.95fr">
<div><div class="eb ink">Time in zone · HR</div><div class="meta">AET 146 (CONFIRMED 12 OCT) · LTHR 168</div>${zoneBars({ w: 221, zones: ZONES })}</div>
<div>${annotations()}</div><div>${plannedReceipt()}</div></div></div>`;
  return `<div style="display:flex;gap:18px;height:100%">${list}${detail}</div>`;
}

export function macWellness() {
  const sleep = [7.1, 6.8, 7.4, null, 7.0, 6.6, 7.3, 7.5, 7.2, 6.9, 7.0, 7.6, 7.1, 6.7, 7.2, 7.4, 7.0, 6.9, 7.3, 7.1, 7.6, 7.0, 7.3, 6.8, 7.4, 7.2, 7.1, 7.3];
  const rhr = [53, 52, 54, 53, 52, 51, 53, 52, 52, 54, 53, 51, 52, 50, 52, 53, 51, 52, 53, 52, 51, 52, 52, 53, 51, 52, 52, 51];
  const hrv = [58, 61, 60, 57, null, 59, 62, 63, 60, 58, 61, 64, 62, null, 59, 60, 63, 61, 62, 60, 64, 61, null, 60, 62, 63, 61, 60];
  const wt = [78.9, null, null, 78.7, null, null, null, 78.8, null, null, 78.6, null, null, null, 78.5, null, null, 78.6, null, null, null, 78.4, null, null, 78.5, null, null, 78.4];
  const c = (k, big, n, band, sp, o) => `<div class="card" style="gap:6px"><div class="row sp"><span class="eb ink">${k}</span><span class="tag">${o}</span></div><div class="row" style="gap:10px;align-items:baseline"><span class="ttl1">${big}</span><span class="meta">${n}</span></div><div class="sm dim">${band}</div>${sp}</div>`;
  return `<div class="row sp"><div class="ttl1">Body</div>${segc(["Strength", "Endurance", "Body"], "Body").replace('class="segc"', 'class="segc" style="width:420px"')}</div>
<div class="mgrid" style="grid-template-columns:1fr 1fr">
${c("Sleep duration", "7 h 12 min", "7-DAY MEAN (n=7)", "Your 28-day band 6 h 41 – 7 h 29 (n=27) · from Garmin, Fenix 7 Pro Solar", bandSpark({ w: 534, h: 110, vals: sleep, band: [6.68, 7.48], lo: 6.2, hi: 7.9, mean7: 7.2 }), "Garmin")}
${c("Resting HR", "52 bpm", "7-DAY MEAN (n=7)", "Your 28-day band 50–54 bpm (n=28) · from Garmin", bandSpark({ w: 534, h: 110, vals: rhr, band: [50.4, 53.6], lo: 48, hi: 56, mean7: 52 }), "Garmin")}
${c("HRV, overnight", "61 ms", "7-DAY MEAN (n=6) · 1 NIGHT MISSING", "Your 28-day band 55–66 ms (n=25) · from Garmin", bandSpark({ w: 534, h: 110, vals: hrv, band: [55, 66], lo: 50, hi: 70, mean7: 61 }), "Garmin")}
${c("Weight", "78.4 kg", "LATEST · MON 7 DEC", "9 readings in 28 days: 7 from your Garmin scale (●), 2 typed by you (○)", bandSpark({ w: 534, h: 110, vals: wt, band: [78.4, 78.8], lo: 78.0, hi: 79.2, origins: wt.map((_, i) => (i === 7 || i === 18 ? "m" : "g")) }), "Garmin + you")}
</div><div class="meta">EACH SIGNAL ON ITS OWN, WITH ITS COUNT. NO READINESS SCORE, SLEEP STAGES, BODY BATTERY OR TRAINING STATUS, ON PURPOSE.</div>`;
}

export function macTransition() {
  return dashBalanced().replace(verdict({ text: "On plan. Nothing flagged." }), verdict({ text: "Ready to move to Bridge: half → ultra.", ptr: "Season" }));
}
const macSheet = () => `<div class="scrim"></div><div class="sheet" style="left:50%;top:50%;bottom:auto;right:auto;transform:translate(-50%,-50%);width:560px;border-radius:18px;padding:22px 26px">${transitionSheet().replace(/^.*?<div class="sheet">/s, "").replace(/<\/div>\s*$/, "").replace('<span class="grab"></span>', "")}</div>`;

// ---- entry-point map (desk-size documentation frame, in tokens) ----
export function entryMap() {
  const chip = (where, what) => `<div class="card" style="gap:2px;padding:10px 14px"><span class="eb">${where}</span><span class="ttl3">${what}</span></div>`;
  const rows = [
    ["iPhone · Today", "Run line, done or arrived", "", "Activity detail; RPE keys on top while unrated"],
    ["iPhone · Today", "Feel line", "", "Record › Body, that signal"],
    ["iPhone · Program › Week", "A day's run row", "", "Activity detail"],
    ["iPhone · Record › Endurance", "A list row", "", "Activity detail"],
    ["iPhone · Trends › Legs", "Tap a week", "", "That week's activities, then detail"],
    ["iPhone · Trends › How you feel", "Resting HR, HRV, sleep", "", "Record › Body, that signal"],
    ["iPhone · Program day", "A planned run, after it is done", "", "Activity detail at “Planned effort it fulfilled”"],
    ["Notification", "“How hard was this morning's run?”", "", "Activity detail with the RPE keys"],
    ["Settings › Gear", "A shoe and its mileage", "", "Activities on that shoe, then detail"],
    ["Mac · Dashboard / Record › Endurance", "Run card, or the list", "", "List and detail side by side (M4)"],
  ];
  return `<div class="row sp"><div><div class="ttl1">Ways into an activity and the Garmin views</div><div class="sm dim">Every entry is one tap from where the athlete already is. None changes the focus, the tab order or the default tab.</div></div><div class="legend"><span>${mk("run")} endurance</span><span>${mk("lift")} strength</span></div></div>
<div class="emap">${rows.map(([w, x, , to]) => `${chip(w, x)}<span class="arw">→</span>${chip(to.startsWith("Record") ? "Opens · Garmin wellness" : "Opens", to)}`).join("")}</div>`;
}

export const MAC_FRAMES = [
  { id: "M1", title: "Mac dashboard · strength focus", purpose: "Lift card first with Go; the run line beside it never disappears. The four Trends cards keep Load first, then the lead's card (Strength), then Legs and How you feel. Season strip names each block's lead.", body: dashStrength, nav: "Today" },
  { id: "M2", title: "Mac dashboard · endurance focus", purpose: "Run card first, with the receipt and a re-copy action (USB delivery lives on the Mac). Lift line second. Cards: Load, Legs, Strength, How you feel.", body: dashEndurance, nav: "Today" },
  { id: "M3", title: "Mac dashboard · balanced, double day", purpose: "Two equal session cards side by side, lift first because no times are planned. Training-picture card order.", body: dashBalanced, nav: "Today" },
  { id: "M4", title: "Mac · activity list and detail (desk)", purpose: "List and detail side by side. Map and summary on top; HR, pace, elevation and power on one axis beside the laps; zones, the athlete's notes, and the planned effort with its receipts along the bottom. File import lives here.", body: macActivity, nav: "Record", sub: "Endurance" },
  { id: "M5", title: "Mac · wellness (desk)", purpose: "The four signals at desk scale, each with its count, its own band and its Garmin origin.", body: macWellness, nav: "Record", sub: "Body" },
  { id: "M6", title: "Mac · the transition sheet", purpose: "The same confirm sheet, centred as Mac sheets are, over the balanced dashboard whose verdict now reads “Ready to move …”.", body: macTransition, nav: "Today", overlay: macSheet },
];

export const ENTRY_FRAMES = [
  { id: "E1", title: "Entry points into activity detail and Garmin views", purpose: "Where each Garmin view is reached from, on iPhone and Mac. Read with G1–G4 and M4–M5.", body: entryMap, nav: "Record", sub: "" },
];
