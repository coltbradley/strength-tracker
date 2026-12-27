---
status: active
---

# Adaptive training: strength, running, wellbeing and seasons

- **Branch:** `feat/native-local-first`
- **Date:** 2026-12-06. Revision 2 folds in an adversarial review and makes
  strength a first-class goal.
- **Status:** Proposed. On approval, record the decisions in `docs/decisions.md`
  and amend the roadmap (section 16).
- **Companion to:** `2026-12-06-native-local-first-design.md`. Clients are
  iPhone and Mac, with no Apple Watch app; the wrist device is the athlete's
  Garmin.
- **Builds on:**
  - `docs/endurance-research.md` (evidence base, the refusals list, the
    two-state model);
  - `docs/endurance-plan.md` (E0 and E1 built);
  - the whole strength system already in production: `programs`,
    `prescriptions`, `sets`, training maxes, e1RM views, coach-parsed programs.

  Changes to earlier decisions are marked **REVISED**.
- **Evidence:** six passes on 2026-12-06: the repo's endurance design,
  integrations, endurance science, strength science, endurance apps, and an
  adversarial review. Sources are at the end.
- **Tracking:** Linear project P-ST-66.

## 1. What this has to be

**One coach for one athlete, across a season whose goals sit anywhere between a
heavy single and a 100 miler:**
- a strength or powerlifting test;
- hypertrophy;
- an AI-built couch-to-5k;
- a 5k or half marathon;
- a 100 km or 100 mile ultra.

Usually several of these in one year. No cycling.

**Strength and running are equals.** Either can lead a block. Both always exist.
Each has its own goals, phases, exit gates, guardrails and progress views. The
owner's season is the reference case: a 100 km/100 mi ultra *and* a half
marathon or 5k, with strength trained throughout and sometimes leading.

### Table stakes

**Running:**
- structured runs on the Garmin calendar with targets that survive;
- automatic replanning;
- thresholds re-estimated from repeated evidence and overridable;
- heat and illness modes;
- visible phases;
- passive sleep, HRV and resting HR;
- a beginner track that beats the free ones.

**Strength:**
- fast set logging that never loses a set (already built);
- supersets, ramps and per-side loads;
- e1RM and PRs;
- RPE-based prescriptions;
- plate maths;
- progression from the real log;
- deloads;
- programs from a human coach.

### Where we win

1. **One training load across lifting and running, with either one leading.**
   - Runna and Garmin bolt generic strength onto running plans.
   - Lifting apps ignore running.
   - We progress strength from a real lifting log and running from real runs,
     and arrange each around the other by the season's priority.
2. **Every change is explained and proposed, then the athlete approves it,**
   citing their own sets, runs and check-ins.
3. **Feelings and injuries come from conversation, not forms.**
4. **Conservative by design, and it remembers:**
   - deterministic guardrails outside the model;
   - injury episodes that persist and escalate;
   - human coaches' programs are protected.
5. **Neutral across sources,** writing workouts back to the athlete's Garmin.
6. **Plans edited in plain language.**

### What users hate, which we never do

- Rigid plans.
- Ignoring runs or lifts that weren't in the plan.
- Unrealistic paces in heat.
- Nagging or gated check-ins.
- Generic AI text.
- Targets lost on the watch.
- Opaque changes.
- Strength treated as an afterthought.

## 2. Decisions carried over (honoured)

| Decision | Source |
| --- | --- |
| **Evidence tags decide authority.** STRONG/MODERATE may gate; CONVENTION is a visible default that **the athlete may override, with the override logged**; WEAK is only reported. **REVISED 2026-12-07:** CONVENTION is called PRACTICE-ONLY in docs and "Common coaching practice" to the athlete; `PERSONAL` evidence (≥3 comparable exposures) may tune a CONVENTION default; a four-test admission rule and a conflict order are added (training picture spec section 7). | research.md:13-23 |
| **The refusals list stands:** no ACWR, TSB/CTL/ATL, composite readiness, injury prediction from passive signals, 10% rule, vendor recovery percentages, sleep staging, injury-prevention claims for strength, or predicted finish time (**REVISED 2026-12-06:** now allowed as a labelled estimate, see section 17). **REVISED 2026-12-07:** CTL/ATL-equivalent EWMA lines are shown as "6-week load" and "7-day load", never Fitness or Fatigue; TSB/Form, every ratio and Banister fitting stay refused (training picture spec section 3.4; research.md "Revisions to this list"). | research.md:25-93 |
| **Two state variables.** Fitness returns fast; tissue tolerance is slow. Return from a gap is gated on the slow one. | research.md:95-121 |
| **Session RPE × duration** is the cross-modality load unit, stored with the time it was collected. | research.md:214 |
| **Injury is self-reported, never predicted.** Escalation is on persistence; red flags refer. | decisions.md:2579-2600 |
| **Sets are append-only; corrections are voids. Derived metrics are SQL views, never stored.** | AGENTS.md |
| **`activities` is the third write class;** endurance is never a dependency of strength. | AGENTS.md |
| **No adherence ratio** of planned to done, in SQL, a tool or the UI. Gates use counts. | AGENTS.md:645 |
| **The coach programs.** A human coach's program is protected: the engine **warns** about a human-authored plan and never rewrites it. It **refuses** a model-authored draft that breaks a guardrail. This is the roadmap's "protected external coach plan" (roadmap:188). | spec.md; roadmap:188 |
| **Plans land unconfirmed and are superseded, never deleted.** | training_plans.sql |
| **The check-in is the one subjective capture;** no daily panel; a skipped prompt is recorded. | decisions.md:2954-2996 |

## 3. Decisions revised

1. **REVISED: Garmin is primary; intervals.icu becomes optional.**
   - Garmin reopened its developer program on 2026-10-21. The Starter tier
     includes the Activity, Health and Training APIs.
   - intervals.icu has become a fragile relay for Garmin data.
   - The Garmin Personal API (free, pull-only, own account) can serve the
     owner's own season immediately.
2. **REVISED: Strava through the athlete's own export, never the API.**
   - Quote the exact clauses before the decision entry: the AI restriction may
     sit in the API Policy rather than the Agreement, and §3.2 says access is
     free.
   - The athlete's own archive is their data either way.
3. **REVISED: AI eligibility is decided per effort, by the most restrictive
   origin among its duplicates.**
   - This covers raw *and* derived values. A critical speed computed from
     Garmin data is still Garmin data.
   - Garmin-origin values stay out of the model until Garmin answers in writing.
   - Data from an athlete's own upload of the same run is eligible.
   - Attribution (source and device) is shown wherever Garmin data appears.
4. **REVISED: the in-app coach may draft plans,** but a draft **never
   supersedes** the live plan before the athlete confirms it. `set_training_plan`
   supersedes on call today, so drafting goes through a new
   `propose_season`/`propose_phase_change` path instead.
5. **REVISED: capture is event-driven** (section 9).
6. **REVISED: endurance work is no longer deferred to roadmap Phase 5.**
   - Its server-side steps start alongside native M2, and the strength path
     never waits on them.
   - This amends `consolidated-roadmap.md` (Phase 5 gate) and
     `endurance-plan.md`:3-6 in the same change that approves this spec.
7. **REVISED: intervals.icu compliance deadline.**
   - Its new terms take effect **2026-12-31**: multi-user apps must use OAuth,
     and collecting personal API keys is forbidden.
   - The deployed `endurance-sync` stores a personal `api_key`
     (`providers.ts:52`).
   - Either keep it strictly to the owner's own account under personal use, or
     switch to OAuth before that date (section 16, E-0).

## 4. Goals and seasons

A **season** (`training_plans`) holds goals, phases and events.

| Goal kind | Examples | Measured by |
| --- | --- | --- |
| `race` | 5k, half, marathon, 50k, 100 km, 100 mi; road or trail; vert | Event date, distance, vert, terrain |
| `strength_test` | Squat/bench/deadlift 1RM, a powerlifting meet, a rep target at a load | `v_e1rm` / `v_goal_progress` (existing goals) and the test date |
| `hypertrophy` | Muscle groups to build | Weekly fractional sets per muscle (section 6) |
| `general` | Fitness, health, consistency | Session counts |

- **Priority:**
  - Each goal is **A, B or C**.
  - Each block has a **lead**: `strength`, `endurance` or `balanced`.
  - The lead decides whose key sessions are protected when the rules collide
    (section 7, precedence).
- **Bridges move between unlike demands:**
  - ultra → speed;
  - speed → ultra;
  - endurance-led → strength-led;
  - race → off-season.

## 5. Phases

Phase **state is derived from `phase_transitions`**, never stored twice. Date
changes (extend, drop back) are revisions recorded as transitions, not edits in
place.

| Kind | Modality | Purpose |
| --- | --- | --- |
| `accumulation` | Strength | Volume, hypertrophy, work capacity (RIR 0–3) |
| `intensification` | Strength | Heavier loads, lower reps; ≥2 exposures per lift per week, RIR 1–4 |
| `realization` | Strength | Peak for a test or meet |
| `maintenance` | Strength | 1 session a week (2 for age 60+), 1–3 hard sets per main lift, intensity kept |
| `deload` | Strength | Volume −30 to 50%, intensity held, 5–7 days; **proposed, never automatic** |
| `c25k_stage` | Running | Run-walk stages progressed by completion, not the calendar |
| `base` / `build` / `specific` / `taper` / `recovery` | Running | As in research.md; `specific` covers vert, descent, back-to-backs, fuelling, night and heat |
| `return_to_run`, `return_to_lift` | Either | Gated on pain response |
| `bridge` | Either | Between unlike demands (section 4) |

**How the modalities combine:**
- A block runs one strength phase and one running phase concurrently.
- The block's lead says which is in development and which is in maintenance.
- `balanced` develops both with concurrent scheduling rules.

**Periodization model** (linear, undulating, block) is a coach preference
recorded on the phase, not something the engine claims is optimal.
- Periodized beats non-periodized for 1RM by a small margin: STRONG, Moesgaard
  2022.
- Undulating beats linear for 1RM: STRONG, small effect.
- None of the models changes hypertrophy.

## 6. Exit gates (closed vocabulary)

**Every gate is expressed as counts or measured changes, never a done/planned
ratio. Every gate states what a missing answer means.**

| Gate | Modality | Default | Missing answer means | Tag |
| --- | --- | --- | --- | --- |
| `sessions_done` | Either | ≥ N completed sessions of the planned N in the last 3 weeks (shown as "11 of 12", never a percentage) | Not completed | CONVENTION |
| `stage_completed` (c25k) | Running | Every session of the stage completed, session RPE ≤6 when given | RPE missing: does not block. Pain reported: blocks. | CONVENTION, supported by Relph 2023 |
| `long_run_reached` | Running | Target distance (road) or duration (trail) reached within the spike cap | — | MODERATE (distance) / CONVENTION (duration) |
| `no_reported_pain` | Either | No reported pain above 3/10, and no worse next-morning pain, for 14 days | **Not reported counts as not blocking.** A red flag or reported pain blocks. | CONVENTION |
| `retest_not_regressed` | Running | CS or TT retest ≥ previous | Gate waits | CONVENTION |
| `e1rm_gain` | Strength | Rolling best-of-3-sessions e1RM from sets of ≤8 reps rises ≥5% from block start to end; single-session changes under 5% are noise | Gate waits | CONVENTION (noise floor: 1RM test–retest CV is about 4%, Grgic 2020) |
| `rep_pr_at_load` | Strength | More reps at a fixed load than at block start | — | CONVENTION |
| `rpe_drop_at_load` | Strength | RPE at a fixed load and reps down ≥1 | RPE missing: gate not evaluable, never failed | CONVENTION |
| `working_sets_done` | Strength | Prescribed working sets completed, as a count | Not completed | CONVENTION |
| `key_session_done` | Either | The race-specific session or test-day rehearsal completed | — | CONVENTION |
| `no_red_flags` | Either | No open red flag | Not reported counts as not blocking | Refer rule, CONVENTION as a gate |
| `time_in_phase` | Either | Minimum and maximum weeks | — | CONVENTION |

**Block exit rules:**
- **Strength:** `working_sets_done` **and** any one of `e1rm_gain`,
  `rep_pr_at_load`, `rpe_drop_at_load`.
- **Running:** per phase kind.

**Strength development blocks under 8 weeks** are labelled maintenance, not
development (research.md). Seasons that alternate ultra and speed will hit this
honestly.

**How gates are evaluated:**
- SQL functions; nothing stored.
- Passing proposes an advance; failing at the maximum length proposes extend,
  repeat or drop back.
- The athlete confirms, and the transition records its evaluation snapshot as a
  memory, never as a live metric.

## 7. Guardrails

Deterministic, outside the model, with a precedence order:
- **STRONG/MODERATE rows** cannot be changed by the model.
- **CONVENTION rows** are visible defaults the athlete may override, with the
  override logged.
- **Model drafts** that break a rule are refused with the reason, so the model
  must fix the draft.
- **Human-coach programs** get a warning, never a rewrite.

### Precedence (highest first)

When rules collide, the solver relaxes from the bottom up and reports which rule
it relaxed:

1. Red flags, illness, reported pain.
2. Spike cap.
3. Race and test protection (taper, peaking, race-week rules).
4. The block lead's key sessions.
5. Concurrent-training separation, relaxed in steps: 24 h → same day ≥6 h →
   same day ≥3 h.
6. Volume and intensity defaults.

### Running

| Rule | Tag | Source |
| --- | --- | --- |
| **Spike cap:** no single run longer than 1.10 × the longest run in the previous 30 days, by **distance** | MODERATE (explorative observational; HRs 1.64 / 1.52 / 2.28, not monotonic) | Frandsen 2025, BJSM 59:1203; replaces the runnersconnect citation |
| Duration twin of the cap for trail and ultra | CONVENTION | Extrapolated |
| **Races and goal events are excluded** from the 30-day baseline and from the cap | CONVENTION | Review finding |
| **Absolute floor:** +10 min or +1 km is always allowed (couch-to-5k, return after a gap) | CONVENTION | Review finding |
| **Run-walk** counts total session time on feet; run fraction is tracked separately | CONVENTION | — |
| **Ramp feasibility:** simulated week by week (recovery-week cadence, the rolling 30-day window, the coach-chosen target long run), never a closed-form formula. Says plainly when a race date is not reachable | MODERATE applied | Frandsen 2025 |
| Novices: warn when volume rises more than 30% over 2 weeks | MODERATE | Nielsen 2014 |
| Most running easy; ≤2 threshold or VO2 sessions a week for recreational runners | "Most easy": STRONG. The exact split (75–80%) and the cap: CONVENTION | Oliveira 2024; research.md |
| Taper: about 2 weeks, volume −41 to 60%, **intensity and frequency held** (5k to marathon) | STRONG | Bosquet 2007; Wang 2023 |
| Taper length beyond the marathon | **Asked**, with a default | No meta-analysis covers it |
| Ultra: descent sessions every 10–14 days, ending ≥3 weeks before the race; fuelling 60–90 g/h practised from 6 weeks out | MODERATE | research.md; gut-training evidence |
| Pain, tendon episodes: running allowed at ≤5/10 if it settles by the next morning and is not rising week to week | MODERATE (Achilles tendinopathy) | Silbernagel 2007 |
| Pain, non-tendon or unknown episodes: ≤2–3/10; any bone-stress sign stops running | CONVENTION; bone stress is consensus | Hoenig 2025 |
| Bone-stress red flags (focal tenderness, night pain, pain hopping or walking): stop and refer | Refer: STRONG consensus; flag list: CONVENTION | Hoenig 2025; research.md |
| Illness: fever or chest symptoms mean no training; return gradually. A resting HR more than 10 bpm above baseline is a **flag**, never a stop on its own | CONVENTION | IOC 2022 (thin) |
| REDs: screen and refer; never stratify severity | STRONG | IOC 2023 |

### Strength

| Rule | Tag | Source |
| --- | --- | --- |
| Volume: weekly fractional sets per muscle (direct = 1, indirect = 0.5), from the library's `primary_muscles` / `secondary_muscles`; below about 4 per week is flagged as under the minimum dose | STRONG for dose-response; the 4-set floor is from a preprint | Pelland 2025 |
| Hypertrophy is similar across about 30–85% 1RM near failure; maximal strength needs heavy exposure | STRONG | Schoenfeld 2017; Pelland 2025 |
| Proximity to failure: hypertrophy improves near failure; strength is flat across RIR | MODERATE–STRONG | Robinson 2024; Refalo 2023 |
| Autoregulated (RPE/RIR) loading is equivalent to percentage-based | STRONG ("equivalent", not "better") | Hickmott 2022 |
| RPE given at RIR above 4, or by a novice, is low-confidence. **Nothing requires an RPE** (existing rule) | MODERATE | Helms 2017 |
| **Fatigue flags, compared like with like:** e1RM down over ≥2 sessions of the same lift; RPE +1 at a fixed load and reps over ≥2 sessions; missed prescribed reps on ≥2 sessions in a row. Fatigue is performance down with RPE up; a plateau is flat with flat RPE. **Flags propose; they never act.** | CONVENTION | Bell 2023 (coach consensus) |
| Deload: volume −30 to 50%, intensity held, 5–7 days; planned or proposed, never automatic. A full stop is not free for strength | CONVENTION; Coleman 2024 MODERATE | Bell 2023; Coleman 2024 |
| Peaking for a test or meet: final 7–14 days with volume-load −40 to 60%; a heavy single or double kept; last hard session 3–5 days out | WEAK–MODERATE | Travis 2020; Pritchard 2016 |
| Maintenance: 1 session a week (2 for age 60+), 1–3 hard sets per main lift, intensity kept | STRONG for young adults (Bickel 2011); older adults need more | Spiering 2021; Fragala 2019 |
| Return after a gap of ≥3 weeks: first session at about 90% of the previous load | CONVENTION (strength largely kept for about 3 weeks) | Bosquet 2013 |
| Pain in lifting: ≤5/10 that settles within 24 h, continue; next-morning pain worse, reduce load or range, or substitute; return ramp from 50–70% of the previous working load | MODERATE (tendon) / CONVENTION | Silbernagel 2007; Smith 2017 |

### Concurrent training

| Rule | Tag | Source |
| --- | --- | --- |
| Concurrent training does not blunt maximal strength or whole-muscle hypertrophy; it may blunt explosive strength, more so in the same session | STRONG | Schumann 2022 |
| Same-day lifting and running at least 3 h apart (6 h preferred). In a strength-led block, lift first | MODERATE (≥3 h); CONVENTION (6 h, order) | Schumann 2022 |
| No hard or long run within about 24 h before heavy lower-body work in a strength-led block, and no heavy lower-body work within about 24 h before a key or long run in an endurance-led block | CONVENTION | research.md (interference "hours to days") |
| Runners' strength: heavy loads (≥80% 1RM) improve running economy more than plyometrics | STRONG (heavy, g −0.32); plyometrics MODERATE and speed-restricted | Llanos-Lagos; research.md |
| Race week: maintenance only. Keep intensity (≥85% in maintenance sets) but cut sets; no lower-body *volume* within 5–7 days of an A race | CONVENTION | research.md maintenance floor |
| Power and explosive work tracked separately: the outcome most at risk | STRONG | Wilson 2012; Schumann 2022 |

### Detraining, by what actually stopped

| Gap | Running | Strength |
| --- | --- | --- |
| Up to 7 days | Continue; never make up sessions | Continue |
| 8–14 days | Repeat the last completed week at 70–80% volume | Continue at about 95% |
| 15–28 days | Drop back 2–3 weeks; long run capped against the reduced 30-day maximum | First session at about 90% of the previous load |
| Over 28 days | Restart the phase | Restart the phase at about 85–90%; regained faster than first time |

- **Kinds of gap:** a running-only gap (injury, but lifting continued), total
  inactivity, illness (add one easy day per day of fever) and injury (the
  return-to phase) are distinct gap kinds.
- **Tags:** CONVENTION built on MODERATE evidence (Mujika and Padilla; Bosquet
  2013).

### Ask the human, never decide

- The season's priorities and test dates.
- The periodization model.
- Whether to act on a fatigue flag.
- Exercise substitutions with pain.
- Whether a true 1RM test is appropriate.
- Running volume during a strength block, and strength volume during an ultra
  block.
- Taper beyond the marathon.
- Recovery after a 100 miler.
- Run-walk ratios.
- Heat coefficients.
- Return after cardiopulmonary illness.
- Any REDs or bone-stress suspicion.
- A race date the ramp says is unreachable.
- The zone model.
- Clinical clearance after injury.
- Anything inferred from less than 6 weeks of data.

For older adults, novices and any pain: the engine proposes, a human confirms.

## 8. Seasons in practice: the owner's year

How the engine sequences a 100 miler and a half marathon around strength:

| Block | Lead | Running | Strength |
| --- | --- | --- | --- |
| Off-season | Strength | Maintenance (frequency or volume −1/3 to −2/3, intensity kept) | Accumulation → intensification, 2–3×/week |
| Speed build to the half | Balanced | Base → build (quality sessions, CS retests) → taper | Intensification → maintenance (heavy; plyometrics added in the final 6 weeks) |
| Bridge, half → ultra | Endurance | Long run extended under the spike cap (simulated ramp); vert and descent added | Maintenance plus eccentric quad and descent work |
| Ultra specific | Endurance | Back-to-backs, time on feet, night and heat practice, fuelling | Maintenance 1–2× (heavy, low volume) |
| Taper and race | Endurance | Taper (length asked); pacing by HR or RPE | Maintenance 1×, no lower-body volume in race week |
| Recovery and bridge back | Strength | Recovery exited by gates (no reported pain, resting HR back); then strides → hills → quality; CS retest before any pace targets | Return-to-lift, then accumulation |

Each row is a proposal the athlete confirms. The coach can move any of it by
conversation.

## 9. Light-touch wellbeing

**Infer first, listen always, ask only when it earns it, never block on an
answer.**

| Layer | What |
| --- | --- |
| **Passive** | Garmin resting HR, HRV and sleep duration; runs and sets |
| **Ambient** | Check-ins, coach chat, set and run notes. Extraction **proposes** disruptions, pain and life events, which the athlete confirms in one tap |
| **One tap** | Session RPE after a run or lift, offered when the activity arrives. Its `rpe_recorded_at` is the real time, so a delayed Garmin sync is visible |
| **Event-driven asks** | Next-morning pain check after a reported pain; OSTRC weekly only while an episode is open; return-to stage checks; red-flag questions only when pain words appear |

- **The cap:** at most **one event-driven ask a day**. One-tap RPE does not
  count toward it, because it is offered rather than pushed. A skipped ask is
  recorded in `report_prompts`, whose `kind` check widens for the new kinds.
- **Never:** a morning questionnaire, a readiness score, a gated week, or a
  repeated prompt.

**Flags.** A 7-day HRV or resting-HR mean beyond 0.5 × the athlete's own SD,
**and** a worse subjective signal, produces a suggestion. It needs at least
6 weeks of data.

## 10. Running: zones, targets, delivery

| What | How | Tag |
| --- | --- | --- |
| Critical speed | **Two time trials by duration**, about 3 and 9–12 minutes (distances chosen to land in that window for the athlete), or a recent race paired with a second effort | MODERATE (Lipková 2025) |
| LT1 | HR at the first ventilatory threshold estimated from a drift test, or set by the athlete or coach; shown as an estimate | CONVENTION |
| LTHR | Last 20 minutes of a 30-minute TT | CONVENTION |
| Power CP | Per power source, never mixed | CONVENTION |
| Couch-to-5k targets | RPE or open targets (Garmin "open" steps); no zone set needed | — |
| Recalculation | Every 6–8 weeks, at a phase boundary, after a 14+ day gap, or when repeated runs disagree. **Never from one run.** Proposed, then confirmed; overridable | CONVENTION |
| Heat, altitude, grade | Temperature at the activity's time and place from a weather source; in heat and on hills prescribe by HR or RPE; grade-adjusted and effort-normalised views for trail are descriptive only | MODERATE / WEAK |
| Treadmill | Pace from a calibrated footpod, or RPE/HR | — |

**Delivery.**
- Zone references resolve to absolute targets at send time. Deliveries go
  through the Garmin Training API, or meanwhile the intervals.icu calendar push,
  or a FIT workout file as the manual fallback. The FIT format encodes absolute
  HR as +100 and power as +1000.
- One target type per workout. Setup checks that a threshold pace is set in
  Garmin Connect.
- Steps carry warm-up, cool-down, strides and repeat semantics.

**Receipts that claim only what was proven:**
- **"Sent to Garmin Connect, targets stored"** after a read-back of what Garmin
  stored.
- **"On your watch"** only when the athlete confirms it, or the completed
  activity's FIT `workout_step` messages show the targets.
- **"Arrived without targets"**, with the fix, when either check fails.

## 11. Strength: what it gains

The strength system already exists. This spec adds what turns it into a
season-aware coach:

| Addition | How |
| --- | --- |
| **Strength goals** | `strength_test` and `hypertrophy` goals on the season; existing `goals` / `v_goal_progress` stay the measure |
| **Strength phases and gates** | Section 5 and section 6, evaluated over `v_live_sets` and `v_e1rm` |
| **Fractional sets per muscle** | A view over `v_live_sets` joined to `exercises.primary_muscles` / `secondary_muscles` (already seeded) |
| **Fatigue and plateau flags** | Views over same-lift, same-load comparisons; flags propose a deload, never act |
| **RPE and RIR prescriptions** | Already supported (`sets.rpe`, prescriptions); staging from the latest comparable set |
| **Peaking for a test** | `realization` phase plus a test-day plan (warm-up ladder, attempts) |
| **Strength for runners vs for lifters** | Goal-dependent views: relative e1RM, unilateral strength and power for runners; absolute e1RM for lifters |
| **Human-coach programs** | Screenshot parsing and `update_planned_workout` unchanged; the engine annotates and warns, never rewrites |

## 12. Data model (additive)

Measurements come from sync or upload; annotations come from the athlete;
derived values are views. Confirmed decisions (zone sets, like training maxes)
are stored as decisions, with their inputs.

| Table or column | Notes |
| --- | --- |
| `activities.sport` | **A canonical enum mapped at ingest:** run, trail_run, treadmill_run, track, walk, hike, ski, strength, other. The raw source value is kept. **Everything is ingested**; cycling and others are excluded in views, so cross-training still counts as session-RPE load. |
| `activities.source` CHECK | Widened to `garmin` and `archive`. |
| `activities.origin`, `source_device`, `power_source` | Power is never mixed across sources. |
| **Dedupe** | Matched on the canonical sport. Uploads use a content hash as `external_id`, so a re-upload is idempotent. The canonical row is chosen by **fidelity rank** (FIT > Garmin API > intervals > summary), not arrival order. Laps and samples attach to the canonical row. AI eligibility is the most restrictive origin among the duplicates. |
| Raw FIT files in object storage | The re-parseable source of truth for streams. |
| `activity_laps`, `activity_streams` | Per-channel arrays (time, distance, HR, speed, power, cadence, altitude), downsampled where needed, readable by SQL functions. Measurements, not derived. |
| Descent | `activities.descent_m` stays the **source's** measurement (NULL = unknown). A smoothed descent computed from altitude lives in a view, with its provenance. |
| `wellness_daily` | Resting HR, HRV, sleep duration, source. Never a composite. |
| `benchmark_efforts` | **Inputs only** (the efforts and activity ids). CS and the rest are computed in views. |
| `zone_sets` | Confirmed decisions citing their benchmark; versioned; proposed, then confirmed. |
| `planned_efforts`, `planned_effort_steps` | Sibling of `prescriptions`: step kinds (warm-up, work, recovery, cool-down, strides), repeats, targets as zone references or RPE or open. |
| `effort_matches` | Planned effort ↔ activity matching (automatic, athlete-correctable), which completion-based gates need. |
| `workout_deliveries` | Destination, stored-targets read-back, watch confirmation, FIT step check, error. |
| `events` | Races and tests (A/B/C, date, distance, vert, terrain; or lift, attempts). Excluded from the spike baseline. |
| `race_plans` | Pacing (HR or RPE bands by segment) and fuelling (g/h, timing) for A races. |
| `athlete_constraints` | Days, time windows, equipment, travel. |
| `disruptions` | Kinds: illness, injury, travel, stress, a running-only gap, total inactivity. Backdatable; proposed by extraction. |
| `training_plans` goals and block lead | A season's goals and each block's lead. |
| `plan_phases.kind`, `modality`, `exit_gates`, `rules`, `model` | No stored state. |
| `phase_transitions` | Append-only: kind, snapshot, proposer, confirmer. **The only source of phase state.** |
| `guardrail_overrides` | The athlete's logged overrides of CONVENTION rows. |
| `report_prompts.kind` | Widened: `session_rpe`, `next_morning_pain`, `red_flag`, `stage_check`. |
| `data_origin_policy` | origin → model-eligible, attribution text, retention. |

**Native mutation catalogue additions:**
- `annotate_activity`, `upload_activity_file`;
- `confirm_zone_set`, `confirm_phase_transition`, `confirm_season`;
- `record_disruption`, `set_constraints`, `set_event`;
- `override_guardrail`, `match_effort`, `confirm_delivery_on_watch`.

## 13. Integrations

| Path | Use | Status and risk |
| --- | --- | --- |
| **Garmin Personal API** | The owner's own account now: pull activities, FIT and wellness | Free, pull-only, own account only. Check its AI terms. |
| **Garmin Starter** | Multi-user ingest by push webhook; Training API workout push | Free tier (the user cap is unverified); no history; public site and privacy policy needed; AI services declared. Fields stripped from API FIT files, so verify descent on a real file. Terms can change without notice. |
| **FIT / GPX / TCX and archives** (Garmin, Strava, Stryd) | Backfill; always available | The athlete's own data. |
| **intervals.icu OAuth** | Interim workout push only (not a FIT source; see below) | **OAuth required by 2026-12-31 for multi-user use.** Strava-derived data is excluded from its API. Garmin-origin data relayed through it follows Garmin's policy. |
| **HealthKit** (read) | Low-fidelity fallback | Garmin writes only summaries there. |
| **Not used** | Strava API, unofficial Garmin APIs, paid aggregators | Terms, credentials, cost. |
| **Later** | A Connect IQ app (only if the Training API is refused); COROS, Suunto, Polar by demand | — |

**Sync behaviour** (the roadmap's beta contract):
- consented connect and revoke;
- pagination;
- upstream edits reconciled;
- scheduled sync with visible failure;
- missing data reads as UNKNOWN.

### Getting the complete FIT file

The goal intervals.icu was serving is the full original FIT file: every record,
lap and session field, native and Stryd power, running dynamics, descent,
temperature, workout steps and device info. **intervals.icu cannot provide it.**
It receives Garmin data through the same Garmin API, which since March 2026
re-encodes files and removes "undocumented" messages and fields before they
reach third parties. Workout steps and the activity-metrics message are
reported missing; Garmin called the workout-step removal intended. intervals.icu
is also moving to block Garmin data in its API.

**So intervals.icu is dropped as a FIT source.** Its remaining use is optional
interim workout push.

**Verified 2026-12-06 on the owner's account (ST-104).** The Garmin
**Personal API** FIT download (`/download-service/files/activity/{id}`, returned
as a ZIP) is **byte-identical** to the watch's own file and to Export Original:
the same SHA-256 for a 26 km run on a Fenix 7 Pro Solar. That file includes the
undocumented messages, per-beat HRV and running dynamics. So, at least for the
Personal tier, the API delivers the complete original, and the stripping
reported in March 2026 does not apply here. Whether the Starter tier
(multi-user) also delivers originals is still unverified; repeat this check
once Starter access exists.

**Default and fallback (owner decision, 2026-12-06).**
- **Default:** the Garmin API (Personal tier for the owner, Starter for other
  athletes once approved) is the source for every run.
- **Fallback:** the watch plugged into the Mac is used only when the API is
  unavailable, a run is missing, or a tier turns out to strip fields.
- Export Original and the account archive are manual and backfill paths only.

**Decided by the owner, 2026-12-06 (ST-106, ST-102):**
- **The pull runs on the server.**
  - A scheduled edge function holds the owner's Personal API key in **Supabase
    Vault** (service role only, never in a table column, never logged).
  - It exchanges the key for the 24-hour token, caches the token server-side
    until expiry, and pulls new activities and wellness.
  - Failures are visible in the app. Key expiry (one year) gets a warning
    30 days ahead.
  - The owner puts the key into Vault themselves; no agent moves it.
- **Workouts reach the watch over USB from the Mac** (FIT workout files copied
  into the watch's workout folder) until Garmin's Training API access exists.
  Apply for Starter later for automatic push.
- **The owner's own Garmin data may reach the Claude coach.** Other athletes'
  Garmin data still waits for Garmin's written OK.
- **intervals.icu is dropped:**
  - stop its ingest;
  - delete the stored personal key before 2026-12-31;
  - retire its adapter together with the Strava one.

**Key-handling gotcha.** The personal API key is 133 characters. macOS's
hidden password prompt (`security add-generic-password -w` with no value)
silently truncates input at 128 characters, which produced a valid-looking key
that Garmin answered with 401. Store it from the clipboard
(`-w "$(pbpaste)"`), or through the app's own Keychain code, never through that
prompt.

| Rank | Method | Completeness | Automation | Use |
| --- | --- | --- | --- | --- |
| 1 | **Garmin Personal API** (owner, verified byte-identical) / Starter (multi-user, unverified) | Original for Personal | Automatic | The primary path |
| 2 | **The Mac app reads the watch over USB** (MTP through an embedded libmtp, from `/GARMIN/Activity/*.fit`; verified on the owner's watch) | Original bytes | Plug in | Fallback when an API copy is incomplete or access fails; also works offline |
| 3 | **Export Original** from Garmin Connect web, shared into the iPhone app (share-sheet import of the ZIP) | Original | Manual, per run | Away from the Mac |
| 4 | **Garmin account data export** (ZIP of every uploaded original) | Original | One-time, up to about 30 days | History backfill |

**Two copies, one effort.**
- The API copy lands first.
- When an original arrives (from USB, an export, or a backfill), it is matched by
  `file_id` (serial number plus time created), becomes the canonical row
  (fidelity rank: original FIT > API FIT), and both raw files are kept in object
  storage.
- Derived views re-read from the canonical file.
- An original the athlete supplied is their own upload, so it stays outside
  Garmin's onward-transfer restriction. AI eligibility follows that.

**Never:** scripted logins to Garmin Connect web. Cloudflare fingerprinting has
broken them, and they carry terms-of-service and account-block risk.

**Verify before building:** on one real structured-workout run with Stryd,
decode the watch original and the Personal API copy with the FIT SDK's
FitCSVTool (or `fitdecode`), then diff:
- `file_id` and protocol version;
- the message counts (0, 18, 19, 20, 21, 23, 27, 140, 206, 207, and any unknown
  numbers);
- the fields present in session, lap and record messages;
- the developer fields (Stryd);
- record values for power, stance time, vertical oscillation and ratio, step
  length, altitude and temperature;
- `total_descent` and the workout steps.

The diff fixes which fields need the original and whether the API copy alone is
enough for each feature.

**Unverified risks:**
- whether the Personal tier strips less than Starter;
- whether Stryd developer fields survive the API;
- whether a libmtp USB reader can ship through the Mac App Store sandbox
  (direct distribution with notarization is the fallback).

## 14. The coach and MCP

- **Reads:**
  - activities;
  - laps and summarised streams;
  - wellness;
  - zones and benchmarks;
  - phases with gate status;
  - strength phase status (e1RM trend, fractional sets, fatigue flags);
  - disruptions;
  - deliveries.

  All filtered per effort by `data_origin_policy`.
- **Writes, proposals only:**
  - `propose_season`;
  - `propose_phase_change`;
  - `propose_zone_set`;
  - `draft_planned_efforts`;
  - `propose_deload`;
  - `record_disruption`.

  These are validated by the guardrails (refused if the model authored them;
  warned if a human did) and never supersede anything before the athlete
  confirms.
- **The athlete confirms** a diff with an explanation in the app (extends
  ST-65).
- **The context block** gains the season, each modality's current phase and its
  gate progress ("e1RM +3% of 5%", "long run 2 of 3"), this week's runs and
  lifts, and today's delivery status.

## 15. Native surfaces (iPhone and Mac)

- **Today:** today's lift and run together, with the delivery receipt.
- **Season:** goals in both modalities; the block timeline showing each block's
  lead; each phase's gate progress; past transitions with their reasons.
- **Strength:** e1RM and goal progress, fractional sets per muscle, fatigue
  flags, peaking plan.
- **Run detail:** pace, HR, power by source, descent, time in zone, one-tap RPE.
- **Zones:** with proposed updates and a retest scheduler.
- **The Mac:** the season and plan editor at desk scale.

## 16. Build order, grounded in what exists

**What exists:**
- **Strength:** complete and in production.
- **Endurance:**
  - `activities` with dedup;
  - `endurance-sync` (deployed, unscheduled, personal key);
  - check-ins, symptom episodes, pain checks, red flags and OSTRC scoring (no
    UI);
  - `training_plans` / `plan_phases` without gates.

Strength is never blocked by any of the steps below.

| # | Milestone | Work | Depends on | Exit gate |
| --- | --- | --- | --- | --- |
| E-0 | **Compliance** (before 2026-12-31) | Stop using intervals.icu for ingest (it cannot supply full FIT files anyway), or keep it owner-only under personal use; quote the Strava clauses for the decision entry | — | Compliant on 2026-12-31 |
| E-A ∥ | **Access** | Garmin Personal API for the owner now; **the FIT field diff on one real run** (section 13); apply for Starter; written AI guidance from Garmin | Colt | Answers on file |
| E-B ∥ | **Data foundation** | Section 12 migrations (canonical sport, fidelity dedupe, content hash, streams, origin policy, effort matching), file import (FIT, export ZIPs, account archive), Personal API pull, scheduled sync | Native M2 (annotations as mutations) | Real runs from a FIT file and from Garmin Personal land deduplicated, with laps, streams and power source; the parity test passes |
| E-C | **Rules engine** | Every section 7 rule with its precedence order and tags; gates with missing-answer semantics; the ramp simulator; strength views (fractional sets, fatigue flags, e1RM gate) | E-B (strength views need only existing tables and can start now) | Every rule has a test named for it; a draft breaking one is refused, a human program warned |
| E-D | **Seasons and phases** | Goals in both modalities, phase kinds, transitions, the propose/confirm flow, archetypes (the owner's season first, then couch-to-5k, then strength-only and hybrid) | E-C, ST-65 | The owner's season and a couch-to-5k are drafted, validated, confirmed and advanced by gates on synthetic data |
| E-E | **Delivery** | Zone resolution, intervals.icu then Garmin push, the three-level receipts | E-D, E-A | Pace and HR workouts on a real Garmin; the receipt claims only what was proven |
| E-F | **Listening and adapting** | Extraction proposals, one-tap RPE, event-driven asks, replanning by gap kind, deload proposals | E-D | Four weeks of real use with zero forced prompts; every replan explained and confirmed |
| E-G | **Native surfaces** (native M6) | Section 15 | Native M4, E-E | Every screen has its native form |

**Roadmap amendment.** On approval, the roadmap's Phase 5 deferral and
`endurance-plan.md`:3-6 are updated to point here. The native spec's line
saying endurance is deferred until after M4 changes to "server-side endurance
runs from M2; app surfaces in M6".

## 17. Decisions

**Decided 2026-12-06** (`docs/decisions.md`):
- **Garmin:** Personal API by default on a server schedule, key in Vault;
  workouts over USB; the owner's Garmin data may reach the coach.
- **intervals.icu** is dropped.
- **The coach** drafts seasons that the athlete confirms in the app.
- **Predicted finish times** are shown as labelled estimates with their basis
  and range, never as gates or targets, and withheld where the evidence cannot
  support one (e.g. 100 mile trail). This **revises the refusals list.**
- **Build order:** the owner's season first, on the general engine, so it
  serves other athletes unchanged.
- **Streams:** raw FIT files in object storage plus per-channel arrays
  (default accepted).

**Decided 2026-12-07** (`docs/decisions.md`, "The training picture"): the
load chart, unrated-session estimates, the fuel prompt and screening. The
design is [the training picture spec](2026-12-07-training-picture-and-coach-state.md).
It **REVISES** section 2 (tags, refusals), section 10 (the Z2/Z3 boundary
moves to a measured AeT; anchors are auto-proposed with confidence; one power
source per athlete), section 14 (the context block gains a versioned state
document; proposals carry provenance and an outcome check-back) and
section 15 (Today, Week and Trends are specified there).

- **Strava is dropped** (decided 2026-12-06).
  - No Strava integration; the Strava API adapter is retired.
  - Strava's copy of a Garmin run carries less (no running dynamics, no descent
    field), its API needs a paid developer subscription, and its data cannot
    reach the coach.
  - Runs from other devices, including a Strava data export, come in through
    the generic FIT/GPX/TCX import.

## Sources

Strength:
- [Moesgaard 2022](https://pubmed.ncbi.nlm.nih.gov/35044672/)
- [Pelland 2025](https://colab.ws/articles/10.1007/s40279-025-02344-w)
- [Robinson 2024](https://rke.abertay.ac.uk/en/publications/exploring-the-dose-response-relationship-between-estimated-resist/)
- [Refalo 2023](https://pubmed.ncbi.nlm.nih.gov/36334240/)
- [Hickmott 2022](https://pmc.ncbi.nlm.nih.gov/articles/PMC8762534)
- [Bell 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10511399/)
- [Coleman 2024](https://peerj.com/articles/16777)
- [Travis 2020](https://doaj.org/article/886093729f784abda2365f6ae95125f9)
- [Bosquet 2013](https://pubmed.ncbi.nlm.nih.gov/23347054)
- [Spiering 2021](https://pubmed.ncbi.nlm.nih.gov/33629972)
- [Schumann 2022](https://pubmed.ncbi.nlm.nih.gov/34757594/)
- [Lundberg 2022](https://pubmed.ncbi.nlm.nih.gov/34878640/)
- [Wilson 2012](https://pesquisa.bvsalud.org/sms/resource/pt/mdl-22002517)
- [Grgic 2020](https://pmc.ncbi.nlm.nih.gov/articles/PMC7367986)
- [Fragala 2019](https://pubmed.ncbi.nlm.nih.gov/31343601/)

Running:
- [Frandsen 2025](https://pure.au.dk/portal/en/publications/how-much-running-is-too-much-identifying-high-risk-running-sessio/)
- [Frandsen 2025 (PMC)](https://pmc.ncbi.nlm.nih.gov/articles/PMC12421110)
- [Nielsen 2014](https://www.jospt.org/doi/10.2519/jospt.2014.5164)
- [Buist 2008](https://pubmed.ncbi.nlm.nih.gov/17940147/)
- [Relph 2023](https://pmc.ncbi.nlm.nih.gov/articles/PMC10487403/)
- [Oliveira 2024](https://link.springer.com/content/pdf/10.1007/s40279-024-02034-z.pdf)
- [Lipková 2025](https://pmc.ncbi.nlm.nih.gov/articles/PMC11933073/)
- [Bosquet 2007](https://pubmed.ncbi.nlm.nih.gov/17762369/)
- [Wang 2023](https://pubmed.ncbi.nlm.nih.gov/37163550/)
- [Saw 2016](https://pmc.ncbi.nlm.nih.gov/articles/PMC4789708/)
- [IOC REDs 2023](https://pubmed.ncbi.nlm.nih.gov/37752011/)
- [Hoenig 2025](https://pubmed.ncbi.nlm.nih.gov/39638438/)

Integrations:
- [Garmin program overview](https://developer.garmin.com/gc-developer-program/overview)
- [Garmin Training API](https://developer.garmin.com/gc-developer-program/training-api)
- [Garmin Personal API](https://the5krunner.com/2026/10/22/garmin-personal-api/)
- [Garmin API terms changes](https://www.paincave.io/blog/garmin-api-changes-training-data-2026)
- [Garmin pace-target bug](https://forums.garmin.com/apps-software/mobile-apps-web/f/garmin-connect-web/438551/externally-generated-running-workouts-lose-pace-targets-while-hr-targets-remain-functional)
- [intervals.icu API terms](https://www.intervals.icu/api-terms/)
- [Garmin, intervals.icu and third-party apps](https://the5krunner.com/2026/10/14/garmin-api-intervals-third-party-apps/)
- [Strava API agreement](https://www.strava.com/legal/api)
- [FIT workout file](https://developer.garmin.com/fit/articles/file-types/workout.html)
- [Garmin running power guide](https://the5krunner.com/2026/10/25/garmin-running-power-guide/)

Market:
- [Runna](https://the5krunner.com/runna/)
- [Is Runna AI?](https://the5krunner.com/2026/09/28/is-runna-ai/)
- [Garmin buys TrainingPeaks](https://bicycleretailer.com/industry-news/2026/07/22/garmin-acquires-trainingpeaks-trainheroic-platforms)
- [Strava and Claude](https://www.t3.com/active/strava-claude-ai-training-data-integration-0626)
- [Stryd adaptive training](https://the5krunner.com/2026/06/03/stryd-assistant-adaptive-training/)
- [Type to Run](https://the5krunner.com/2026/03/30/type-to-run-weekly-coach/)
