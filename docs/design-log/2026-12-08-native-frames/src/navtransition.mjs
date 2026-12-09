// Navigation per lead, and the transition moment (ST-175 frames 3 and 4).
import { esc, mk, verdict, focusLine, btnP, btnO, mline, segc, pic, chev } from "./ui.mjs";
import { heroLift, RUNS, FOCUS, liftNothing } from "./today.mjs";
import { activityList } from "./garmin.mjs";

export function recordStrength() {
  const goal = (n, d, v, t) => `<div class="card" style="gap:6px"><div class="row sp"><span class="ttl3">${n}</span><span class="tag ink">◆ Pinned</span></div><div class="meta">${d}</div><div class="row sp"><span class="ttl2">${v}</span><span class="meta">GOAL ${t}</span></div></div>`;
  const ex = (n, d, v) => `<div class="ar"><div class="m"><div class="t">${n}</div><div class="s">${d}</div></div><span class="mono" style="font-size:12px;font-weight:700">${v}</span><span class="chev">›</span></div>`;
  return `<div class="ttl1">Record</div>${segc(["Strength", "Endurance", "Body"], "Strength")}
<div class="card flat" style="padding:12px 14px;border:var(--bw-hair) solid var(--control-border-color);border-radius:12px"><span class="dim">Search your exercises</span></div>
<div class="eb">Pinned goals</div>
${goal("Barbell Back Squat", "THU 3 DEC · 8 SESSIONS IN 90 DAYS", "142 kg", "160 KG")}
${goal("Bench Press", "MON 7 DEC · 7 SESSIONS IN 90 DAYS", "104 kg", "110 KG")}
<div class="eb">Recent</div><div class="lst">
${ex("Barbell Deadlift", "MON 7 DEC · 5 SESSIONS IN 90 DAYS", "E1RM 169 KG")}
${ex("Seated Cable Row", "MON 7 DEC · 5 SESSIONS IN 90 DAYS", "—")}
${ex("Romanian Deadlift", "SAT 5 DEC · 6 SESSIONS IN 90 DAYS", "E1RM 128 KG")}</div>`;
}

export const recordEndurance = () => activityList({});

// ---- transition ----
const seasonCard = () => `<div class="card rail">
<div class="eb acc">Season · next phase ready</div>
<div class="ttl2">Bridge: half → ultra</div>
<div class="sm">Endurance focus · 6 weeks. The long run grows under the spike cap; vert and descent come in. Lifting moves to maintenance.</div>
${pic([["Gate", "Half marathon done · Sun 15 Nov"], ["Gate", "Sessions done 11 of 12 in the last 3 weeks"], ["Gate", "No reported pain in 14 days"]])}
${btnP("Review the change")}</div>`;

const todayEb = `<div class="eb acc">Tuesday 8 December</div>`;

export function transitionProposal() {
  return [todayEb, verdict({ text: "Ready to move to Bridge: half → ultra.", ptr: "Season" }), FOCUS.balanced, seasonCard(),
    RUNS.easy50({ title: "Easy run", meta: "45 min · RPE 2–3 · HR ceiling 146", rc: "Copied to your watch · Mon" })].join("");
}

export function transitionSheet() {
  return `<div class="scrim"></div><div class="sheet">
<span class="grab"></span>
<div class="eb acc">Confirm phase change</div>
<div class="ttl2">Move to Bridge: half → ultra?</div>
<div class="row sp"><span class="sm">From <b>today, Tue 8 Dec</b> · 6 weeks, to Sun 17 Jan</span><span class="bg ink">Change date</span></div>
<div class="eb">What changes</div>
<ul><li>Today leads with your run, and the filled button moves to it.</li><li>Record opens on Endurance.</li><li>Trends puts Legs before Strength; Week lists running totals first.</li><li>The Mac dashboard puts running first.</li></ul>
<div class="eb">What stays</div>
<ul><li>Lifts keep their line on Today and their own Go whenever one is planned.</li><li>Your minimum stays 1 lift a week, shown as a count.</li><li>Strength history is one tap away in Record.</li><li>Pain, red flags and guardrails from either side still come first.</li><li>Same tabs, same colours.</li></ul>
${btnP("Move to Bridge")}${btnO("Not yet")}
<div class="meta">NOTHING SWITCHES BACK ON ITS OWN. THE NEXT CHANGE COMES ONLY FROM A PHASE OR SEASON YOU CONFIRM.</div>
</div>`;
}

export function transitionAfter() {
  const note = `<div class="note"><div class="grow"><div class="ttl3">Endurance focus from today</div><div class="sm dim">Runs lead here now. Lifts keep their line and their Go whenever one is planned.</div></div><span class="x">✕</span></div>`;
  return [todayEb, note, verdict({ text: "On plan. Nothing flagged." }),
    focusLine("Endurance focus · Bridge: half → ultra", "Running: bridge, week 1 of 6 · Strength: maintenance"),
    RUNS.easy50({ title: "Easy run", meta: "45 min · RPE 2–3 · HR ceiling 146", rc: "Copied to your watch · Mon" }),
    liftNothing("Lifts this week 1 · your minimum 1 · next: Fri maintenance")].join("");
}

export function transitionDeclined() {
  const quiet = mline({ mod: "run", label: "Season", title: "Bridge is ready when you are", sub: "You chose Not yet today. Nothing changes until you confirm." }).replace(/<i class="mk[^>]*><\/i>/, "");
  return [todayEb, verdict({ text: "On plan. Nothing flagged." }), FOCUS.balanced, quiet,
    RUNS.easy50({ title: "Easy run", meta: "45 min · RPE 2–3 · HR ceiling 146", rc: "Copied to your watch · Mon" }),
    liftNothing("Lifts this week 1 · next: Thu Lower B")].join("");
}

export const NAV_FRAMES = [
  { id: "N1", title: "Record · strength focus opens on Strength", purpose: "The PWA's Record, ported: pinned goals, recent exercises. Same four tabs in every lead. Endurance and Body are one tap away in the segmented control.", body: recordStrength, opts: { tab: "Record" } },
  { id: "N2", title: "Record · endurance focus opens on Endurance", purpose: "Same tab, same place; only the default segment differs. This is the Garmin activity list (G1).", body: recordEndurance, opts: { tab: "Record" } },
];

export const TRANSITION_FRAMES = [
  { id: "X1", title: "Transition · the proposal", purpose: "Exit gates pass, so verdict row 7 says “Ready to move to …” and points at the season card. Gates are counts and facts. Nothing has changed yet.", body: transitionProposal },
  { id: "X2", title: "Transition · confirm or decline", purpose: "One sheet says exactly what changes and what stays, with the effective date. The athlete confirms or says Not yet.", body: transitionProposal, opts: { overlay: transitionSheet } },
  { id: "X3", title: "Transition · after confirm", purpose: "Today re-lays out once, with a one-time note explaining why. The lift line is still there. Shown once per transition; never a toast that vanishes.", body: transitionAfter },
  { id: "X4", title: "Transition · after Not yet", purpose: "Focus is unchanged. The proposal is dismissed (recorded), so the verdict stops pointing at it; the season line stays quietly available. No repeated prompt (owner decision 6).", body: transitionDeclined },
];
