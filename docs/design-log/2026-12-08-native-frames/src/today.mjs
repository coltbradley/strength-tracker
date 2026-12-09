// Today frames (ST-175 board 1) and the shared session pieces other boards reuse.
import {
  esc, mk, verdict, focusLine, weekStrip, btnP, btnO, receipt, mline, pic, rpeKeys, chev,
} from "./ui.mjs";

const bubble = `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" style="flex:none;margin-top:3px"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/></svg>`;

// ---- week strips (glyph = modality, filled = done, outline = planned) ----
export const WK = {
  strength: [
    { d: "M", n: 7, lift: "done", run: "done" }, { d: "T", n: 8, lift: "plan", today: true }, { d: "W", n: 9 },
    { d: "T", n: 10, lift: "plan" }, { d: "F", n: 11, run: "plan" }, { d: "S", n: 12, lift: "plan" }, { d: "S", n: 13 },
  ],
  endurance: [
    { d: "M", n: 7, run: "done" }, { d: "T", n: 8, run: "plan", today: true }, { d: "W", n: 9, run: "plan" },
    { d: "T", n: 10, lift: "plan", run: "plan" }, { d: "F", n: 11 }, { d: "S", n: 12, run: "plan" }, { d: "S", n: 13, run: "plan" },
  ],
  balanced: [
    { d: "M", n: 7, lift: "done" }, { d: "T", n: 8, run: "plan", today: true }, { d: "W", n: 9, run: "plan" },
    { d: "T", n: 10, lift: "plan", run: "plan" }, { d: "F", n: 11 }, { d: "S", n: 12, run: "plan" }, { d: "S", n: 13, run: "plan" },
  ],
};
const withToday = (days, i, patch) => days.map((x, j) => (j === i ? { ...x, ...patch, today: true } : { ...x, today: false }));

// ---- session cards ----
export function heroLift({ title = "Lower A · Squat focus", meta = "7 movements · 22 sets · about 55 min", first = "<b>Barbell Squat</b> 3×5 @ 120 kg", then = "then Romanian Deadlift 3×8 @ 90 kg", cue = "Bar speed is the readout today. If the top set grinds, cut the last one.", button = btnP("Go"), eyebrow = "Today · Lift", rail = "" } = {}) {
  return `<div class="card${rail ? " " + rail : ""}">
<div class="eb acc">${mk("lift")}${esc(eyebrow)}</div>
<div class="ttl2">${esc(title)}</div>
<div class="meta">${esc(meta).toUpperCase()}</div>
<div class="sm">${first}${then ? `<br><span class="dim">${esc(then)}</span>` : ""}</div>
${cue ? `<div class="cue">${bubble}<span><b>Coach</b> ${esc(cue)}</span></div>` : ""}
${button}</div>`;
}

export function heroRun({ title, meta, steps = [], rc = "Copied to your watch · Mon", rcDim = false, button = btnP("Open run"), eyebrow = "Today · Run", extra = "", rail = "" }) {
  return `<div class="card${rail ? " " + rail : ""}">
<div class="eb acc">${mk("run")}${esc(eyebrow)}</div>
<div class="ttl2">${esc(title)}</div>
<div class="meta">${esc(meta).toUpperCase()}</div>
${steps.length ? `<div class="steps">${steps.map(([k, v]) => `<div class="st"><span class="k">${esc(k)}</span><span>${v}</span></div>`).join("")}</div>` : ""}
${extra}
${rc ? `<div>${receipt(rc, rcDim)}</div>` : ""}
${button}</div>`;
}

const today = (s = "Tuesday 8 December") => `<div class="eb acc">${esc(s)}</div>`;

// ---- the at-a-glance panel: Load first; the lead's line next (decision 2) ----
const P = {
  loadS: ["Load", "Week so far 469 AU · 2 of 2 rated", "usual week 1,000–1,450"],
  strS: ["Strength", "Squat 142 kg e1RM · steady", "inside its ±5% band over 4 weeks"],
  legsS: ["Legs", "Longest run 48 min in 30 days", "next allowed ≤ 53 min"],
  feelS: ["Feel", "Energy AM 3.6 (n=5)", "no open episodes"],
  loadE: ["Load", "Week so far 120 AU · 1 of 1 rated", "usual week 1,500–2,100"],
  legsE: ["Legs", "Longest run 2:20 in 30 days · next allowed ≤ 2:34", "descent last week 1,981 m + 1 run unknown"],
  strE: ["Strength", "Squat 138 kg e1RM · steady", "inside its ±5% band over 4 weeks"],
  feelE: ["Feel", "Left knee 2/10 since Fri, better in the morning", "energy AM 3.4 (n=6)"],
  loadB: ["Load", "Week so far 336 AU · 1 of 1 rated", "usual week 1,300–1,800"],
  legsB: ["Legs", "Longest run 1:30 in 30 days · next allowed ≤ 1:39", "no runs yet this week"],
  strB: ["Strength", "Squat 140 kg e1RM · up", "above its ±5% band, 4 weeks"],
  feelB: ["Feel", "Energy AM 3.8 (n=4)", "no open episodes"],
};
const glance = (rows) => `<div class="eb">At a glance</div>${pic(rows)}`;

// ---- shared scenario bodies (reused by transition + Mac boards) ----
export const runNothing = (sub) => mline({ mod: "run", label: "Endurance", title: "Nothing planned today", sub });
export const liftNothing = (sub) => mline({ mod: "lift", label: "Strength", title: "Nothing planned today", sub });

export const FOCUS = {
  strength: focusLine("Strength focus · Off-season", "Strength: accumulation, week 3 of 6 · Running: maintenance"),
  endurance: focusLine("Endurance focus · Ultra specific", "Running: specific, week 4 of 8 · Strength: maintenance"),
  balanced: focusLine("Balanced · Speed build to the half", "Running: build, week 2 of 5 · Strength: intensification, week 2 of 4"),
};

export const RUNS = {
  hills: () => heroRun({ title: "Hill repeats", meta: "About 70 min · one target: RPE", steps: [["Warm-up", "15 min easy, 4 strides"], ["Work", "6 × 4 min uphill at RPE 7–8, jog down"], ["Cool-down", "10 min easy"]] }),
  threshold: () => heroRun({ title: "Threshold run", meta: "About 60 min · one target: pace", steps: [["Warm-up", "15 min easy"], ["Work", "5 × 5 min at 4:05–4:15 /km, 2 min jog"], ["Cool-down", "10 min easy"]] }),
  easy50: (o = {}) => heroRun({ title: "Easy run", meta: "50 min · RPE 2–3 · HR ceiling 146", steps: [], ...o }),
};

export function todayStrength() {
  return [today(), verdict({ text: "On plan. Nothing flagged." }), FOCUS.strength, weekStrip(WK.strength), heroLift(),
    runNothing("Runs this week 1 · your minimum 2 · next: Fri easy 40 min"),
    glance([P.loadS, P.strS, P.legsS, P.feelS])].join("");
}

export function todayEndurance() {
  return [today(), verdict({ text: "On plan. One thing to watch: left knee.", ptr: "Feel", tone: "watch" }), FOCUS.endurance, weekStrip(WK.endurance), RUNS.hills(),
    liftNothing("Lifts this week 0 · your minimum 1 · next: Thu maintenance"),
    glance([P.loadE, P.legsE, P.strE, [...P.feelE, "rail"]])].join("");
}

export function todayBalanced() {
  return [today(), verdict({ text: "On plan. Nothing flagged." }), FOCUS.balanced, weekStrip(WK.balanced), RUNS.threshold(),
    liftNothing("Lifts this week 1 · next: Thu Lower B"),
    glance([P.loadB, P.legsB, P.strB, P.feelB])].join("");
}

export function onboarding() {
  const opt = (t, s, on) => `<div class="card" style="${on ? "border:2px solid var(--text);padding:13px 15px" : ""};min-height:76px">
<div class="row sp"><span class="ttl3">${t}</span><span style="width:22px;height:22px;border-radius:50%;border:2px solid var(--${on ? "text" : "control-border-color"});display:inline-flex;align-items:center;justify-content:center">${on ? `<i style="width:10px;height:10px;border-radius:50%;background:var(--text);display:block"></i>` : ""}</span></div>
<div class="sm dim">${s}</div></div>`;
  return `<div class="eb acc" style="margin-top:18px">Set up · 2 of 3</div>
<div class="ttl1">What leads your training right now?</div>
<div class="body dim">This decides what Today shows first. Nothing is hidden: the other side always keeps its own line, and its history is one tap away.</div>
${opt("Strength", "Lifting leads. Runs keep their line on Today and show when planned.", true)}
${opt("Endurance", "Running leads. Lifts keep their line on Today and show when planned.", false)}
${opt("Balanced", "Both develop. Whatever is planned shows, side by side.", false)}
<div style="flex:1"></div>
<div class="meta">This starts a simple season (a general goal) that you or your coach can replace. It changes only when you confirm a new phase or season, never by itself.</div>
${btnP("Continue")}
<span class="bg" style="align-self:center">Decide later</span>`;
}

export function todayNoSeason() {
  return [today(), verdict({ text: "Nothing flagged." }),
    `<div class="row sp"><div class="fl"><span class="l1">No focus set</span><span class="l2">Shown balanced until you choose one.</span></div><span class="bg ink">Choose ›</span></div>`,
    weekStrip([{ d: "M", n: 7, lift: "done" }, { d: "T", n: 8, lift: "plan", today: true }, { d: "W", n: 9 }, { d: "T", n: 10, lift: "plan" }, { d: "F", n: 11 }, { d: "S", n: 12, lift: "plan" }, { d: "S", n: 13 }]),
    heroLift({ title: "Full Body · Squat Focus", meta: "9 movements · 30 sets", first: "<b>Barbell Squat</b> 1×8–15 @ 60 kg · 1×6–8 @ 85 kg · 3×3–5 @ 112.5 kg", then: "then Barbell Bench Press 4×5 @ 85 kg" }),
    runNothing("Runs this week 0"),
    glance([["Load", "Week so far 412 AU · 1 of 1 rated", "usual: not enough rated weeks yet"], ["Legs", "No runs in the last 30 days", ""], ["Strength", "Squat 128 kg e1RM · steady", ""], ["Feel", "Not enough check-ins", ""]])].join("");
}

export function todayDouble() {
  const sep = `<div class="meta" style="color:var(--text)">KEEP THEM 3 H+ APART (MODERATE EVIDENCE), 6 H IF YOU CAN (COMMON COACHING PRACTICE)</div>`;
  return [today("Thursday 10 December"), verdict({ text: "On plan. Nothing flagged." }), FOCUS.balanced,
    weekStrip(withToday(WK.balanced, 3, {})),
    heroLift({ title: "Lower B · heavy", meta: "6 movements · 18 sets · about 50 min", first: "<b>Trap Bar Deadlift</b> 4×3 @ 160 kg", then: "", cue: "" }),
    sep,
    RUNS.easy50({ title: "Easy run", meta: "40 min · RPE 2–3 · HR ceiling 146", rc: "Copied to your watch · Tue" }),
  ].join("");
}

export function liftOnEnduranceDay() {
  const done = mline({ mod: "lift", label: "Lift · done 12:40", title: `Upper maintenance · 38 min <span class="tag" style="margin-left:4px">Added today</span>`, sub: "14 sets · session RPE 6<br>Lifts this week 1 · your minimum 1" });
  return [today(), verdict({ text: "On plan. Nothing flagged." }), FOCUS.endurance,
    weekStrip(withToday(WK.endurance, 1, { lift: "done", run: "plan" })),
    RUNS.easy50({ rc: "Copied to your watch · Mon" }), done,
    glance([P.loadE, P.legsE, P.strE, P.feelE])].join("");
}

export function runOnStrengthDay() {
  const arrived = `<div class="card">
<div class="row sp"><div class="eb">${mk("run")}Run · arrived 07:52</div><span class="tag">Added today</span></div>
<div class="row sp"><div><div class="ttl3">Run · 35:40 · 6.1 km</div><div class="meta">↑48 M ↓51 M · UNRATED · FROM GARMIN</div></div>${chev}</div>
<div class="sm">How hard was it? <span class="dim">0 is rest, 10 is maximal. Optional.</span></div>
${rpeKeys()}</div>`;
  return [today(), verdict({ text: "On plan. Nothing flagged." }), FOCUS.strength,
    weekStrip(withToday(WK.strength, 1, { lift: "plan", run: "done" })),
    heroLift({ cue: "" }), arrived,
    glance([P.loadS, P.strS])].join("");
}

export function guardrailWins() {
  const held = mline({ mod: "run", label: "Run · on hold", rail: "rail-d", title: "Easy run 30 min", sub: "Shin pain is over the running rule (2–3/10). The plan is not changed; you decide." });
  return [today(), verdict({ text: "Hold running: left shin 4/10 since Sat.", tone: "safety", ptr: "Feel" }), FOCUS.strength,
    weekStrip(withToday(WK.strength, 1, { lift: "plan", run: "plan" })),
    heroLift({ cue: "" }), held,
    glance([P.loadS, P.strS, ["Legs", "Longest run 48 min in 30 days", "running on hold"], ["Feel", "Left shin 4/10 since Sat", "next-morning check due tomorrow", "rail-d"]])].join("");
}

export const TODAY_FRAMES = [
  { id: "T1", title: "Today · strength focus", purpose: "Off-season. The lift is the hero with the filled Go. Running keeps a full line: nothing planned today, runs this week against the athlete's own minimum (two counts), one tap to its history. At-a-glance lines: Load, then the lead's line (Strength), then Legs, Feel.", body: todayStrength },
  { id: "T2", title: "Today · endurance focus", purpose: "Ultra specific. The run is the hero: steps, one target type, the receipt that claims only what was proven. Lifting keeps its line with a short week shown as plain counts, never as failure. Verdict row 9 points at the Feel line (accent rail).", body: todayEndurance },
  { id: "T3", title: "Today · balanced", purpose: "Speed build. Whichever session is planned is the hero; the other side keeps its line. No minimum is set, so the line shows the count alone. At-a-glance keeps the training-picture order (Legs before Strength).", body: todayBalanced },
  { id: "T4a", title: "No season · onboarding pick", purpose: "Shown once, when the account has no confirmed season. A pick creates a minimal general season with that lead (owner decision 1). Nothing new is stored per user.", body: onboarding, opts: { tab: null, noBar: true } },
  { id: "T4b", title: "No season · Today after “Decide later”", purpose: "No focus: laid out as balanced and said so in words. A quiet Choose link, no card, no repeated prompt.", body: todayNoSeason },
  { id: "T5", title: "A double day (balanced)", purpose: "Lift and run both planned. Balanced gives both the same card and its own filled button; with no planned times the lift comes first (owner decision 5). The separation rule shows its evidence level.", body: todayDouble },
  { id: "T6", title: "A lift on an endurance-led day", purpose: "The athlete added a lift that was not planned. After Finish, Today keeps the run first; the lift shows done in its own slot. Same tabs, same accent, no retheme.", body: liftOnEnduranceDay },
  { id: "T7", title: "A run on a strength-led day", purpose: "A Garmin run arrived. It lands in the run slot under the lift, which keeps the hero and its Go. One-tap RPE is offered inline, optional, never a modal.", body: runOnStrengthDay },
  { id: "T8", title: "A guardrail from the maintained side wins", purpose: "Strength focus, but a running pain rule fires. The verdict (precedence row 4) sits above the lead's hero and points at Feel; the held run and the Feel line carry the danger rail. The lift is untouched.", body: guardrailWins },
];
