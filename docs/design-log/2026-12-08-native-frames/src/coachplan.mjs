// The running coach's plan (ST-53): import, source card, provenance, safety copy.
// Spec: docs/superpowers/specs/2026-12-09-protected-plan-and-cross-modality-dashboard.md §3.5.
import { esc, mk, verdict, weekStrip, btnP, btnO, chev } from "./ui.mjs";
import { FOCUS, heroRun, liftNothing, WK } from "./today.mjs";

const SRC = "Hollis Running";
const lock = (s = 12) => `<svg width="${s}" height="${s}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" style="flex:none" aria-hidden="true"><rect x="5" y="11" width="14" height="9" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/></svg>`;
/** The provenance mark: a lock and the source in words, never colour alone. */
const from = (src = SRC) => `<span class="row" style="gap:5px;font-family:var(--font-mono);font-size:11px;color:var(--text-dim)">${lock()}<span>From ${esc(src)}</span></span>`;
/** Saturday could not be read, so it has no planned run (and is never called rest). */
const WEEK = WK.endurance.map((d) => (d.n === 12 ? { d: d.d, n: d.n, unread: true } : d));
const todayEb = `<div class="eb acc">Tuesday 8 December</div>`;
const it = (mod, k, q, { src = false, cls = "", au = "" } = {}) =>
  `<div class="it ${cls}">${mk(mod, cls !== "plan")}<span class="k">${k}</span><span class="q">${q}</span>${au ? `<span class="au">${au}</span>` : ""}</div>${src ? from() : ""}`;
const day = (dn, items, today = false) => `<div class="d${today ? " today" : ""}"><span class="dn">${dn}</span><div>${items.length ? items.join("") : `<div class="it plan"><span class="q">rest</span></div>`}</div></div>`;
const planCard = (cta = true) => `<div class="card"><div class="row sp"><span class="eb ink">Running plan</span>${from()}</div>
<div class="sm">Revision 2 · 7 to 20 Dec · imported Sun 6 Dec</div>
<div class="meta">ONLY YOUR COACH CHANGES THESE RUNS. NEITHER THE APP NOR CLAUDE CAN EDIT THEM.</div>
${cta ? `<div class="row" style="gap:8px">${btnO("Import new version", true)}<span class="bg">Withdraw</span></div>` : ""}</div>`;

// ---- P1: import and confirm ----
const sess = (dt, t, s, tag = "") => `<div class="ar"><span class="dt" style="width:52px;white-space:nowrap">${dt}</span><div class="m"><div class="t">${t}${tag ? ` <span class="tag">${tag}</span>` : ""}</div><div class="s">${s}</div></div>${chev}</div>`;

export function importStart() {
  const way = (t, s) => `<div class="card" style="min-height:76px"><div class="row sp"><span class="ttl3">${t}</span>${chev}</div><div class="sm dim">${s}</div></div>`;
  return `<div class="ttl1">Bring in a running plan</div>
<div class="body dim">For a plan your running coach wrote. You check every run before it counts, and nobody here can change it afterwards.</div>
${way("Workout files", "FIT files, or a ZIP of them, from your coach or their app. You can also share them here from Files or Mail.")}
${way("Screenshot or text", "Opens Coach. Claude reads the week and fills in a draft for you to check.")}
<div class="meta">NOTHING SHOWS IN TODAY OR WEEK UNTIL YOU CONFIRM IT.</div>`;
}

export function importConfirm() {
  return `<div class="eb acc">Draft · not live yet</div>
<div class="ttl1">Is this your coach’s plan?</div>
<div class="row sp"><div><div class="ttl3">${SRC}</div><div class="meta">7–13 DEC · 5 RUNS READ · 1 NOT READ</div></div><span class="bg ink">Rename</span></div>
<div class="card rail"><div class="row sp"><div><div class="eb ink">Could not read</div><div class="sm"><b>Sat 12 Dec</b> · cut off in the screenshot. Add it, or confirm without it.</div></div>${chev}</div></div>
<div class="lst">
${sess("MON 7", "Easy", "40 MIN · RPE 3")}
${sess("TUE 8", "Hill repeats", "15 MIN EASY · 6 × 4 MIN UPHILL · 10 MIN EASY", "Key")}
${sess("WED 9", "Easy", "45 MIN")}
${sess("THU 10", "Easy + strides", "40 MIN · 6 STRIDES")}
${sess("SUN 13", "Long run", "2:50 · HILLY", "Long")}</div>
<div class="card"><div class="eb ink">Worth asking your coach</div><div class="sm">Sunday’s 2:50 is past your next step up (2:34, from a longest of 2:20). It stays in the plan.</div></div>
${btnP("Confirm as my coach’s plan")}${btnO("Not this")}`;
}

export function correctSheet() {
  const f = (k, v) => `<div class="row sp" style="min-height:44px;border-top:var(--rule-hair)"><span class="meta">${k}</span><span class="body" style="text-align:right">${v}</span></div>`;
  return `<div class="scrim"></div><div class="sheet"><span class="grab"></span>
<div class="eb acc">Correct the draft</div><div class="ttl2">Tue 8 Dec · Hill repeats</div>
${f("DAY", "Tue 8 Dec")}${f("NAME", "Hill repeats")}${f("WARM-UP", "15 min easy")}${f("WORK", "6 × 4 min uphill")}${f("COOL-DOWN", "10 min easy")}${f("COACH CALLS IT", "Key")}
<div class="meta">SAVES A NEW DRAFT. AFTER YOU CONFIRM, CHANGES COME ONLY FROM YOUR COACH: IMPORT THE NEW VERSION.</div>
${btnP("Save correction")}${btnO("Remove this run")}</div>`;
}

export function importFailed() {
  return `<div class="eb acc">Workout files</div>
<div class="ttl1">None of these could be read</div>
<div class="body">Nothing was saved, and your current plan has not changed.</div>
<div class="lst">
${sess("—", "week-50.pdf", "NOT A WORKOUT FILE. SEND A FIT FILE, OR A ZIP OF THEM.").replace(chev, "")}
${sess("—", "tuesday.fit", "A RECORDED RUN, NOT A PLANNED ONE.").replace(chev, "")}</div>
<div class="body dim">A PDF or a picture works another way: give it to Coach, and Claude drafts the week for you to check.</div>
${btnP("Choose other files")}${btnO("Open Coach")}`;
}

// ---- P2 and P3: Week ----
export function weekWithPlan() {
  return `<div class="row sp"><div><div class="ttl1">This week</div><div class="meta">7–13 DEC · ENDURANCE FOCUS</div></div><span class="bg ink">‹ Last week</span></div><div class="wv">
${day("MON", [it("run", "Run", "easy · 41m · RPE 3", { src: true, au: "123 AU" })])}
${day("TUE", [it("run", "Run", "key · hill repeats · today", { src: true, cls: "plan" })], true)}
${day("WED", [it("run", "Run", "easy 45 min · planned", { src: true, cls: "plan" })])}
${day("THU", [it("lift", "Lift", "maintenance · planned", { cls: "plan" }), it("run", "Run", "easy 40 min · planned", { src: true, cls: "plan" })])}
${day("FRI", [])}
${day("SAT", [`<div class="it plan"><span class="q">not read from the plan</span></div>`])}
${day("SUN", [it("run", "Run", "long 2:50 · planned", { src: true, cls: "plan" })])}</div>
${planCard()}`;
}

export function withdrawSheet() {
  return `<div class="scrim"></div><div class="sheet"><span class="grab"></span>
<div class="eb acc">Withdraw the running plan</div><div class="ttl2">Stop using ${SRC}’s plan?</div>
<ul><li>Planned runs from today on leave Today and Week.</li><li>Runs you did stay, and so do earlier planned days.</li><li>Lifts do not change.</li><li>To use it again, import it again.</li></ul>
${btnP("Withdraw plan")}${btnO("Keep it")}</div>`;
}

// ---- P3 and P4: Today ----
const hills = (o = {}) => heroRun({ title: "Hill repeats", meta: "About 50 min · your coach calls it key", steps: [["Warm-up", "15 min easy"], ["Work", "6 × 4 min uphill"], ["Cool-down", "10 min easy"]], rc: "", extra: from(), ...o });
export function todayWithPlan() {
  return [todayEb, verdict({ text: "On plan. Nothing flagged." }), FOCUS.endurance, weekStrip(WEEK), hills(),
    liftNothing("Next: Thu maintenance, two days after your hills")].join("");
}

export function todaySafety() {
  return [todayEb, verdict({ text: "Hold running: left shin 4/10 since Sat. Talk to your running coach before Hill repeats.", tone: "safety" }), FOCUS.endurance, weekStrip(WEEK),
    hills({ eyebrow: "Today · Run · on hold", rail: "rail-d", button: btnO("Open run") }),
    `<div class="card"><div class="eb ink">To send your coach</div><div class="sm">“My left shin has been 4/10 since Saturday. Should I skip Tuesday’s hill repeats or swap them?”</div>${btnO("Copy message", true)}</div>`,
    `<div class="meta">THE PLAN IS NOT CHANGED. YOU AND YOUR COACH DECIDE.</div>`].join("");
}

export const PLAN_FRAMES = [
  { id: "P1a", title: "Import · where the plan comes from", purpose: "Two ways in. The iPhone share sheet lands on the same draft as the first.", body: importStart, opts: { tab: "Program" } },
  { id: "P1b", title: "Import · check the draft", purpose: "Unread days come first (tap to add one), then every run by date. Key and Long appear only when the coach’s own words say so. A guardrail is a question for the coach, never an edit. Nothing is live until the filled button.", body: importConfirm, opts: { tab: null, noBar: true, back: "Program" } },
  { id: "P1c", title: "Import · correct one run", purpose: "Saving writes a new draft that replaces this one; nothing is edited in place.", body: importConfirm, opts: { tab: null, noBar: true, back: "Program", overlay: correctSheet } },
  { id: "P1d", title: "Import · nothing could be read", purpose: "Each file says why in plain words, and what to do instead. No draft is made.", body: importFailed, opts: { tab: null, noBar: true, back: "Program" } },
  { id: "P2a", title: "Week · with a coach’s plan", purpose: "Every planned run carries a lock and its source, in words. The plan card says who can change it and offers a new version or Withdraw. A day the import could not read says so; it is never shown as rest.", body: weekWithPlan, opts: { tab: "Program" } },
  { id: "P2b", title: "Week · withdraw", purpose: "Says what leaves and what stays. The history is kept.", body: weekWithPlan, opts: { tab: "Program", overlay: withdrawSheet } },
  { id: "P3", title: "Today · a run from the coach", purpose: "The approved run card with the source mark. Lifting is placed around the run, not the other way round.", body: todayWithPlan },
  { id: "P4", title: "Today · a safety rule against the coach’s run", purpose: "The hold is advice and names who to ask. The run stays on the card with an outlined button; a ready-made message can be copied. Nothing is sent.", body: todaySafety },
];
