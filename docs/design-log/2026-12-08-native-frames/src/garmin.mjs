// Garmin views (ST-176): activity list, detail, wellness, partial states.
import { esc, mk, segc, btnO, receipt, rpeKeys, multiChart, trailSeries, treadSeries, zoneBars, routeMap, bandSpark, chev } from "./ui.mjs";

// ---------------------------------------------------------------- list ----
const row = (dt, title, tags, l1, l2) => `<div class="ar"><span class="dt">${dt}</span><div class="m"><div class="t">${esc(title)}${tags.map((t) => `<span class="tag">${esc(t)}</span>`).join("")}</div><div class="s">${l1}<br>${l2}</div></div><span class="chev">›</span></div>`;
const wh = (l, r) => `<div class="wh"><span class="eb ink">${l}</span><span class="meta">${r}</span></div>`;

export function activityList({ backfill = false } = {}) {
  const ban = backfill ? `<div class="ban"><span class="sp"></span><div><div class="ttl3">Importing your Garmin history</div><div class="sm dim">Done back to 14 Mar 2025 · 212 activities so far. Older weeks appear as they arrive; nothing to do.</div></div></div>` : "";
  return `<div class="ttl1">Record</div>${segc(["Strength", "Endurance", "Body"], "Endurance")}${ban}<div class="lst">
${wh("Week of 7 Dec", "1 RUN · 40:00 · 7.1 KM")}
${row("MON<br>7 DEC", "Treadmill run", [], "40:00 · 7.1 km · no elevation (indoor)", "<b>RPE 3</b> · Garmin")}
${wh("Week of 30 Nov", "4 RUNS · 5:47 · 55.9 KM · ↑1,960 ↓1,981 M + 1 UNKNOWN")}
${row("SAT<br>5 DEC", "Trail run", ["2 copies"], "2:40:12 · 24.6 km · ↑1,330 ↓1,350 m", "<b>RPE 5</b> · your FIT file (counts) + Garmin")}
${row("FRI<br>4 DEC", "Run", [], "55:02 · 9.8 km · ↑35 ↓31 m", "<b>RPE 3</b> · Garmin")}
${row("WED<br>2 DEC", "Hill repeats", [], "1:10:20 · 11.2 km · ↑560 ↓600 m", "<b>RPE 7</b> · Garmin")}
${row("TUE<br>1 DEC", "Run", [], "1:02:15 · 10.3 km · ↑35 ↓ unknown", "unrated · file import")}
${wh("Week of 23 Nov", "5 RUNS · 1 HIKE · 6:12 · 58.2 KM")}
${row("SUN<br>29 NOV", "Hike", [], "1:30:05 · 5.2 km · ↑410 ↓405 m", "unrated · Garmin")}
${backfill ? `<div class="ar"><span class="dt"></span><div class="m"><div class="s">BEFORE 14 MAR 2025: STILL IMPORTING</div></div></div>` : ""}
</div>`;
}

// -------------------------------------------------------------- detail ----
const S = trailSeries(160);
const hdr = (title, meta, attr) => `<div><div class="ttl1">${esc(title)}</div><div class="meta">${meta}</div></div><div class="attr">${attr}</div>`;
const sg = (cells) => `<div class="sg">${cells.map(([k, v, s]) => `<div><div class="k">${k}</div><div class="v">${v}</div>${s ? `<div class="s">${s}</div>` : ""}</div>`).join("")}</div>`;
const rpeRow = (txt) => `<div class="row sp" style="border-top:var(--rule-hair);border-bottom:var(--rule-hair);min-height:52px"><div><div class="eb">Session RPE</div><div class="ttl3">${txt}</div></div><span class="bg ink">Change</span></div>`;

export const DETAIL_CELLS = [
  ["Time", "2:40:12", "moving 2:31:40"],
  ["Distance", "24.6 <small>km</small>", "5 laps of 5 km"],
  ["Pace", "6:31 <small>/km</small>", "average · descriptive on trail"],
  ["Heart rate", "141 <small>avg</small>", "max 168 · chest strap"],
  ["Power · Stryd", "248 <small>W</small>", "your power source"],
  ["Power · Garmin", "262 <small>W</small>", "shown here only, never mixed"],
  ["Ascent", "↑1,330 <small>m</small>", "as Garmin measured it"],
  ["Descent", "↓1,350 <small>m</small>", "from altitude, smoothed: 1,365 m"],
];

export function detailTop() {
  return hdr("Long trail run", "SAT 5 DEC · 07:12–09:52 · FENIX 7 PRO SOLAR", "FROM GARMIN · 2 COPIES: YOUR FIT FILE (COUNTS) AND GARMIN CONNECT") +
    routeMap({}) + rpeRow("RPE 5 · recorded Sat 10:21, 29 min after") + sg(DETAIL_CELLS.slice(0, 6));
}

export const chartRows = ({ noHr = false, noPow = false, noElev = false } = {}) => [
  noHr ? { label: "HR", unit: "bpm", missing: "No heart rate in this activity" } : { label: "HR", unit: "bpm", data: S.hr, lo: 110, hi: 175, scale: "110–175 bpm" },
  { label: "Pace", unit: "/km", data: S.pace, lo: 4.5, hi: 11, invert: true, scale: "11:00–4:30 /km, faster up" },
  noElev ? { label: "Elev", unit: "m", missing: "No elevation indoors" } : { label: "Elev", unit: "m", data: S.elev, lo: 300, hi: 900, area: true, scale: "300–900 m" },
  noPow ? { label: "Power", unit: "W", missing: "No power in this activity" } : { label: "Power", unit: "W", data: S.pow, lo: 150, hi: 340, scale: "Stryd · 150–340 W" },
];

const laps = `<table class="tb2"><thead><tr><th>Lap</th><th>Time</th><th>km</th><th>Pace</th><th>HR</th><th>↑ m</th><th>↓ m</th></tr></thead><tbody>
<tr><td>1</td><td>30:12</td><td>5.0</td><td>6:02</td><td>132</td><td>210</td><td>140</td></tr>
<tr><td>2</td><td>34:40</td><td>5.0</td><td>6:56</td><td>146</td><td>380</td><td>250</td></tr>
<tr><td>3</td><td>31:05</td><td>5.0</td><td>6:13</td><td>139</td><td>180</td><td>330</td></tr>
<tr><td>4</td><td>35:30</td><td>5.0</td><td>7:06</td><td>149</td><td>400</td><td>260</td></tr>
<tr><td>5</td><td>28:45</td><td>4.6</td><td>6:15</td><td>138</td><td>160</td><td>370</td></tr></tbody></table>`;
export const lapsTable = () => laps;

export function detailMid() {
  return sg(DETAIL_CELLS.slice(6)) +
    `<div class="row sp"><span class="eb ink">On one time axis</span><span class="meta">DRAG TO READ</span></div>` +
    multiChart({ rows: chartRows(), xh: 72, readout: "1:12:00 · 152 bpm · 7:48 /km · 812 m · 286 W" }) +
    `<div class="eb ink">Laps</div>` + laps;
}

export const ZONES = [["Z1", 38, "< 131"], ["Z2", 84, "131–146"], ["Z3", 30, "146–160"], ["Z4", 7, "160–168"], ["Z5", 1, "> 168"]];

export function annotations() {
  const r = (k, v, s) => `<div class="r"><span class="k">${k}</span><span class="v">${v}${s ? `<span class="s">${s}</span>` : ""}</span></div>`;
  return `<div class="row sp"><span class="eb ink">Your notes on this run</span><span class="bg ink">Edit</span></div><div class="pic">
${r("Fuel", "180 g carbs · 71 g/h · gut 1 of 3", "per hour over moving time · sodium 900 mg · fluid 1,500 ml")}
${r("Shoes", "Speedgoat 5 · 412 km", "including this run")}
${r("HR from", "Chest strap", "")}
${r("Note", "Felt strong on the last climb.", "")}</div>`;
}

export function plannedReceipt() {
  return `<div class="card" style="gap:6px"><div class="eb">${mk("run")}Planned effort it fulfilled</div>
<div class="ttl3">Long trail run · 2:30 on feet · RPE 4–5 · HR ceiling 148</div>
<div class="meta">SAT 5 DEC · MATCHED AUTOMATICALLY · <span style="color:var(--text)">CHANGE</span></div>
<div>${receipt("Copied to your watch · Thu 3 Dec")}</div>
<div>${receipt("On your watch · step targets found in this file")}</div></div>`;
}

export function detailBottom() {
  return `<div class="row sp"><span class="eb ink">Time in zone</span><span class="meta">HR ZONES</span></div>
<div class="meta">AET 146 BPM (CONFIRMED 12 OCT) · LTHR 168 BPM</div>` + zoneBars({ zones: ZONES }) +
    `<div class="sm dim">Domains: moderate 122 · heavy 34 · severe 4 min <span class="meta">(UPPER EDGE: POWER VS CP, STRYD)</span></div>` +
    annotations() + plannedReceipt() +
    `<div class="attr">Recorded on Garmin Fenix 7 Pro Solar. Copies: your FIT file (uploaded Sat 12:04, the copy that counts) and Garmin Connect (Garmin API).</div>`;
}

// ------------------------------------------------------ partial states ----
export function treadmill() {
  const T = treadSeries(40);
  return hdr("Treadmill run", "MON 7 DEC · 06:40–07:20 · FENIX 7 PRO SOLAR", "FROM GARMIN") +
    `<div class="card flat" style="border:var(--bw-hair) dashed var(--control-border-color);min-height:74px;justify-content:center"><div class="ttl3">No route: indoor run, no GPS</div><div class="sm dim">Nothing to draw. Distance and pace come from the watch.</div></div>` +
    rpeRow("RPE 3 · recorded Mon 07:48, 28 min after") +
    sg([["Time", "40:00", "moving 40:00"], ["Distance", "7.1 <small>km</small>", "watch estimate (no footpod)"], ["Pace", "5:38 <small>/km</small>", "indoor estimate, may be off"], ["Heart rate", "136 <small>avg</small>", "max 151 · wrist"],
      ["Ascent", "—", "not recorded indoors (not zero)"], ["Descent", "—", "not recorded indoors (not zero)"]]) +
    multiChart({ rows: [{ label: "HR", unit: "bpm", data: T.hr, lo: 110, hi: 160, scale: "110–160" }, { label: "Pace", unit: "/km", data: T.pace, lo: 5, hi: 6.6, invert: true, scale: "5:00–6:36" }, { label: "Elev", unit: "m", missing: "No elevation indoors" }], dur: 40, xh: null, compact: true });
}

export function noHr() {
  return `<div class="ttl2">Run · Thu 26 Nov</div><div class="attr">FROM GARMIN · 48:10 · 8.4 KM · ↑62 ↓60 M</div>` +
    sg([["Heart rate", "—", "no heart rate in this activity"], ["Pace", "5:44 <small>/km</small>", "average"]]) +
    `<div class="eb ink">On one time axis</div>` +
    multiChart({ rows: chartRows({ noHr: true, noPow: true }), xh: null, compact: true, dur: 160 }) +
    `<div class="eb ink">Time in zone</div>` +
    zoneBars({ notEvaluable: "No heart rate, so HR zones cannot be read, and this run is never counted as easy. Moderate and heavy need HR, so they are not evaluable. Pace against CS still reads: severe 0 min." }) +
    `<div class="sm dim">Session load uses your RPE and minutes, so a missing heart rate changes nothing there.</div>`;
}

export function descentUnknown() {
  return hdr("Run", "TUE 1 DEC · 18:05–19:07 · FROM A FILE YOU IMPORTED (TCX)", "FILE IMPORT · NOT FROM GARMIN CONNECT") +
    routeMap({ h: 150 }) +
    sg([["Time", "1:02:15", "moving 1:00:48"], ["Distance", "10.3 <small>km</small>", ""], ["Ascent", "↑35 <small>m</small>", "from the file"], ["Descent", "unknown", "the file has gain only; unknown is not zero"]]) +
    `<div class="card" style="gap:8px"><div class="eb">Session RPE · not rated yet</div><div class="sm">How hard was it? <span class="dim">Optional. A rating today is stored with today's time, a week after the run, and reads as late.</span></div>${rpeKeys()}</div>`;
}

export const backfillList = () => activityList({ backfill: true });

// ------------------------------------------------------------ wellness ----
const sleep = [7.1, 6.8, 7.4, null, 7.0, 6.6, 7.3, 7.5, 7.2, 6.9, 7.0, 7.6, 7.1, 6.7, 7.2, 7.4, 7.0, 6.9, 7.3, 7.1, 7.6, 7.0, 7.3, 6.8, 7.4, 7.2, 7.1, 7.3];
const rhr = [53, 52, 54, 53, 52, 51, 53, 52, 52, 54, 53, 51, 52, 50, 52, 53, 51, 52, 53, 52, 51, 52, 52, 53, 51, 52, 52, 51];
const hrv = [58, 61, 60, 57, null, 59, 62, 63, 60, 58, 61, 64, 62, null, 59, 60, 63, 61, 62, 60, 64, 61, null, 60, 62, 63, 61, 60];
const wt = [78.9, null, null, 78.7, null, null, null, 78.8, null, null, 78.6, null, null, null, 78.5, null, null, 78.6, null, null, null, 78.4, null, null, 78.5, null, null, 78.4];
const wtO = wt.map((v, i) => (i === 7 || i === 18 ? "m" : "g"));

const wcard = (k, big, n, band, spark, origin) => `<div class="card" style="gap:4px;padding:12px 14px"><div class="row sp"><span class="eb ink">${k}</span><span class="tag">${origin}</span></div>
<div class="row" style="align-items:baseline;gap:8px"><span class="ttl2">${big}</span><span class="meta">${n}</span></div>${band ? `<div class="sm dim">${band}</div>` : ""}${spark}</div>`;

const tile = (k, big, n, band, spark, origin) => `<div class="card" style="gap:3px;padding:10px 12px;min-width:0"><div class="row sp" style="gap:4px"><span class="eb ink" style="letter-spacing:.1em">${k}</span><span class="tag">${origin}</span></div>
<div class="ttl2" style="font-size:20px">${big}</div><div class="meta">${n}</div>${spark}<div class="cap12 dim">${band}</div></div>`;

export function wellness() {
  const sp = (o) => bandSpark({ w: 148, h: 54, ...o });
  return `<div class="ttl1">Record</div>${segc(["Strength", "Endurance", "Body"], "Body")}
<div style="display:grid;grid-template-columns:1fr 1fr;gap:8px">
${tile("Sleep", "7 h 12 min", "7-DAY MEAN · n=7", "Band 6 h 41 – 7 h 29 (n=27)", sp({ vals: sleep, band: [6.68, 7.48], lo: 6.2, hi: 7.9, mean7: 7.2 }), "Garmin")}
${tile("Rest HR", "52 bpm", "7-DAY MEAN · n=7", "Band 50–54 bpm (n=28)", sp({ vals: rhr, band: [50.4, 53.6], lo: 48, hi: 56, mean7: 52 }), "Garmin")}
${tile("HRV", "61 ms", "7-DAY MEAN · n=6", "Overnight · band 55–66 ms (n=25) · 1 night missing", sp({ vals: hrv, band: [55, 66], lo: 50, hi: 70, mean7: 61 }), "Garmin")}
${tile("Weight", "78.4 kg", "LATEST · MON 7 DEC", "9 in 28 days: 7 Garmin scale ●, 2 typed by you ○", sp({ vals: wt, band: [78.4, 78.8], lo: 78.0, hi: 79.2, origins: wtO }), "Garmin + you")}
</div>
<div class="sm dim">Each tile opens its own trend. The band is your own 28-day mean ± half a standard deviation; the bold segment is the 7-day mean.</div>
<div class="meta">EACH SIGNAL ON ITS OWN, WITH ITS COUNT. NO READINESS SCORE, SLEEP STAGES, BODY BATTERY OR TRAINING STATUS, ON PURPOSE.</div>`;
}

export function wellnessPartial() {
  return `<div class="ttl1">Record</div>${segc(["Strength", "Endurance", "Body"], "Body")}
<div class="ban"><span class="sp"></span><div><div class="ttl3">Importing wellness history</div><div class="sm dim">Done back to 2 Oct. Bands fill in as nights arrive.</div></div></div>
${wcard("Sleep", "6 h 58 min", "7-DAY MEAN (n=5)", "Band: not enough nights yet (n=9)", "", "Garmin")}
${wcard("Resting HR", "54 bpm", "7-DAY MEAN (n=5)", "Band: not enough nights yet (n=9)", "", "Garmin")}
${wcard("HRV, overnight", "Not enough data", "n=3", "The watch has recorded HRV on 3 nights. Nothing is estimated in between.", "", "Garmin")}
<div class="card" style="gap:6px;padding:12px 14px"><div class="eb ink">Weight</div><div class="ttl3">No weigh-ins in the last 28 days</div><div class="sm dim">From your Garmin scale when it syncs, or typed here.</div>${btnO("Log weight")}</div>`;
}

export const GARMIN_FRAMES = [
  { id: "G1", title: "Activity list (Record › Endurance)", purpose: "Date, sport, duration, distance, ascent and descent apart, RPE or “unrated”, source. One row per effort: “2 copies” marks an effort both sources hold and names the copy that counts. Week headers are counts and sums; an unknown descent is said, never folded into the sum.", body: () => activityList({}), opts: { tab: "Record" } },
  { id: "G2a", title: "Activity detail · top", purpose: "Name, time, device and Garmin attribution first. Route map drawn with its ST-177 note. One-tap RPE with the time it was recorded. Summary: time, distance, pace, HR with its source, power by source (never mixed).", body: detailTop, opts: { tab: "Record", back: "Endurance" } },
  { id: "G2b", title: "Activity detail · charts and laps (scrolled)", purpose: "Ascent and descent as two numbers, the source's descent beside the smoothed one. HR, pace, elevation and power on ONE time axis with a shared scrubber. Laps table with ↑ and ↓ per lap.", body: detailMid, opts: { tab: "Record", back: "Endurance" } },
  { id: "G2c", title: "Activity detail · zones, notes, plan, receipt (scrolled)", purpose: "Time in zone in one neutral fill with its basis line. The athlete's notes (fuel, shoes and mileage, HR source; ST-111). The planned effort it fulfilled with both receipts, each claiming only what was proven. Attribution footer.", body: detailBottom, opts: { tab: "Record", back: "Endurance" } },
  { id: "G3a", title: "Partial · treadmill, no GPS", purpose: "No map is drawn and the space says why. Ascent and descent are “not recorded indoors (not zero)”. The elevation chart row says so instead of drawing a flat line.", body: treadmill, opts: { tab: "Record", back: "Endurance" } },
  { id: "G3b", title: "Partial · no heart rate (scrolled)", purpose: "The HR row and time in zone say “not evaluable”. The run is never folded into easy (training-picture 4.1). Session load is unaffected.", body: noHr, opts: { tab: "Record", back: "Endurance" } },
  { id: "G3c", title: "Partial · descent unknown, rated late", purpose: "A file with gain only: descent reads “unknown”, never 0, and the week's total becomes a floor (W2, G1). An unrated run offers one-tap RPE and says a late rating is stored with its real time.", body: descentUnknown, opts: { tab: "Record", back: "Endurance" } },
  { id: "G3d", title: "Partial · backfill still running", purpose: "The list works while history imports, says how far back it has reached, and asks nothing of the athlete.", body: backfillList, opts: { tab: "Record" } },
  { id: "G4a", title: "Wellness (Record › Body)", purpose: "Sleep duration, resting HR, overnight HRV and weight, each a trend with its 7-day mean and count against the athlete's own 28-day band, each labelled with Garmin as origin. Weight marks which readings came from the scale and which were typed.", body: wellness, opts: { tab: "Record" } },
  { id: "G4b", title: "Wellness · partial and empty", purpose: "While history imports: means with small counts, “not enough nights yet” instead of a band, nothing estimated, and an empty weight card with one action.", body: wellnessPartial, opts: { tab: "Record" } },
];
