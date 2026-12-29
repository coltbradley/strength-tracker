---
status: active
---

# The training picture and the coach's state document

- **Branch:** `docs/training-picture-spec`
- **Date:** 2026-12-07
- **Revises:** [adaptive training](2026-12-06-adaptive-training-design.md)
  sections 2, 7, 10, 14 and 15, and the refusals list in
  [`endurance-research.md`](../../endurance-research.md). Each revision is
  marked **REVISED** there and recorded in `docs/decisions.md`
  (2026-12-07, "The training picture").
- **Evidence:** [unified load](../../research/2026-12-07-unified-load.md)
  ("load research") and
  [methods, evidence and fuelling](../../research/2026-12-07-methods-evidence-fuelling.md)
  ("fuel research"). This spec does not repeat their citations. Its tags are
  theirs.
- **Owner decisions (2026-12-07):** the load chart, unrated sessions, the fuel
  prompt, and screening (section 1).

## 1. Decided

| # | Decision | What it means here |
| --- | --- | --- |
| D1 | **Load chart: two lines, "6-week load" and "7-day load".** EWMA maths, identical to CTL/ATL, but never labelled Fitness, Fatigue or Form. Lifting and running are stacked by colour on session-RPE × minutes. The chart adds "this week vs your usual" (the range of the prior 6 weeks). | Section 3.4. The refusals list gains a dated revision; TSB/Form and its bands, every ratio and per-athlete Banister fitting stay refused. |
| D2 | **Unrated sessions show as a hatched estimate:** minutes × the athlete's median RPE, marked as an estimate. "Vs usual" is hidden when fewer than 70% of sessions are rated. Missing RPE is never zero and never folded into the real load numbers. | Section 3.4 and 7: `load_au` stays NULL when unrated; the estimate lives in its own column, `load_au_est`. |
| D3 | **Fuel prompt after runs over 90 minutes:** carbohydrate as one gram total, built by tapping athlete-defined presets, plus an optional 0–3 gut-symptom tap. g/h comes from the run's duration. Blank means not reported. | Section 6. Builds on ST-111's `activity_annotations.carbs_g`. |
| D4 | **Screening (REDs yes/no items): the in-app coach reads the full answers.** Capture is opt-in. Answers are never a score or a severity. | Section 6.4. The privacy cost is stated there. |

Also decided in this spec, all recorded in the same decision entry:

- The athlete-facing word for `CONVENTION` is "Common coaching practice"
  (PRACTICE-ONLY in docs); the code tag stays `CONVENTION`. `PERSONAL` is
  added as a basis, not a catalogue tag (section 5).
- Protein is shown as a target and never captured, including the weekly tap
  the fuel research offered (section 6.3).
- Fuel presets sync, through an owner table (section 6.1). This is a second
  exception to "settings are device-local", like `ExercisePref`.
- The "classic view" in load research 5.3, which relabels the lines with
  TrainingPeaks names, is refused: those names are Fitness and Fatigue.
- Numbers come from the engine; the model chooses among allowed actions and
  explains (section 4).

## 2. Rules every part keeps

- **No composite.** No readiness, fitness, form or fatigue number; no ratio of
  any kind, including planned/done. Counts are shown as "6 of 7".
- **Counts beside every mean and sum.** Missing data is spelled out as "not
  rated", "not reported" or "not enough data". It is never a blank that reads
  as zero.
- **Derived means a view.** Every number in this spec is a `security_invoker`
  view or an invoker function over `v_live_sets` and `v_live_activities`. The
  only stored things are measurements, the athlete's answers, confirmed
  decisions (anchors) and frozen proposal snapshots.
- **Strength never waits on endurance.** Strength views read no endurance
  relation (EB-19). Everything that combines the two sides is a named
  cross-side rollup on the EB-19 allowlist, like `v_weekly_session_load`.
- **The load line never gates.** After a gap the line recovers on the aerobic
  clock while tissue lags (the two-state model). Returns are gated by the
  spike cap and the detraining table, never by the chart.

## 3. The training picture

One set of reads, three surfaces: **Today** (a 10-second glance), **Week**
and **Trends**. iPhone and Mac read the same views; the Mac lays them out at
desk scale.

### 3.1 Today

**A one-sentence verdict, then a five-line panel.** The sentence is built by
a fixed precedence list in SQL (`training_picture_today`), the guardrail
precedence of adaptive spec section 7 extended. The first matching row wins.
It always points at one line below it. It is never a grade or a colour band.

| # | When | Sentence (template) | Points at |
| --- | --- | --- | --- |
| 1 | Open red flag | "Stop running: {flag}. See a clinician." | safety line |
| 2 | Screening yes not yet acknowledged | "Worth a word with a sports physician: {item}." | screening card |
| 3 | Fever or chest symptoms reported | "Rest today: {symptom} since {day}." | feel line |
| 4 | Pain over the rule's threshold, or worse next morning | "Hold {side}: {site} {nrs}/10 since {day}." | feel line |
| 5 | Logged gap of 15+ days on a side | "Returning after {n} days off {side}: {detraining action}." | today line |
| 6 | Pending proposal | "Decision waiting: {proposal summary}." | proposal card |
| 7 | A phase's exit gates pass, unless the athlete's "Not yet" to it stands (#156) | "Ready to move to {next phase}." | season card |
| 8 | Strength fatigue flag | "Watch {lift}: {flag}." | strength line |
| 9 | Otherwise | "On plan." plus "Nothing flagged." or one watch item (pain under threshold) | — |

**The five lines**, always in this order:

| Line | Content | Source | Missing |
| --- | --- | --- | --- |
| Today | Planned run and lift, with the delivery receipt | `v_plan_workouts`, planned efforts, `workout_deliveries` | "Nothing planned" |
| Load | This week rated AU + estimate, "n of m rated", vs usual | `v_weekly_load_vs_usual` | "vs usual" hidden under 70% rated |
| Legs | Longest run this week vs next allowed; descent vs usual | `v_legs_weekly`, `guardrail_run_baseline` | "no runs this week" |
| Strength | Today's primary lift, else the first panel lift: e1RM and steady/up/down | `v_primary_lift_trend` | "no primary lift yet" |
| Feel | Energy in the current time-of-day bucket, mean (n); open episode | `v_wellbeing_signals`, `v_injury_state` | "not enough check-ins" |

### 3.2 Week

One row per day, then totals. It extends ST-110's weekly continuity view and
uses its planned and done counts unchanged.

| Row | Shows |
| --- | --- |
| Each session | Modality, kind, minutes, RPE or "unrated", AU or "~AU est" (hatched), descent for runs, fuel g/h when reported |
| Load total | "1,640 AU rated + ~210 est · 6 of 7 rated · usual 1,500–2,100" |
| Running | Minutes, km, ascent and descent separately, domain minutes (moderate / heavy / severe) |
| Legs | Lower-body hard sets per muscle (quads, glutes, hamstrings, calves, adductors) |
| Plan | "Planned 6 · done 6" (two counts, ST-110) and any confirmed disruption |

### 3.3 Trends

Four cards on iPhone, stacked; a 2×2 grid on the Mac under the season
timeline. Default window 26 weeks; Mac offers 52.

| Card | Contents |
| --- | --- |
| **Load** | Section 3.4 |
| **Legs** | Weekly run minutes and km; longest run against the spike-cap envelope; ascent and descent per week against their usual range; lower-body hard sets per muscle against the minimum dose. Raw descent metres stand in for a weighted eccentric dose until one exists, and the label says so. |
| **Strength** | Section 3.5 |
| **How you feel** | Section 3.6 |

### 3.4 The load chart

| Element | Definition |
| --- | --- |
| Bars | Weekly AU stacked by modality: lifting, running, other (walks, hikes, cross-training). The running segment is shaded by domain minutes. Rated load is solid; `load_au_est` is hatched on top. |
| Usual band | Behind each week: min–max of the 6 complete weeks before it, using only weeks with ≥70% of sessions rated. Median tick. Needs ≥3 such weeks, else no band. |
| 6-week load | EWMA of daily AU, `x_t = x_{t−1} + (AU_t − x_{t−1}) / 42`, plotted ×7 so it reads in AU per week. |
| 7-day load | The same with 7. Thinner line. |
| Line inputs | Rated AU plus estimates. A line over rated sessions only would read an unrated session as zero, which D2 forbids. Days with no session are genuine zeros. |
| Coverage | Where fewer than 70% of the 42 days' sessions are rated, the 6-week line is dashed; the same applies to the 7-day line over its 7 days. |
| Gaps | A gap of 14+ days gets a band: "{n}-day gap: tendons and bone recover more slowly than this line suggests." |
| Copy, shown once | "This is how much you've trained, smoothed. It isn't fitness, and it can't tell you you're ready. Use it to see whether you're building, holding or backing off." |
| Numbers printed | Always split: rated, then estimate. Never one summed figure. |
| Not drawn | The gap between the lines as a number; any band or colour zone; any ratio; ramp targets; Garmin Training Status or load ratio; a "classic view". |

**The estimate (D2).** `load_au_est` = minutes × the athlete's median session
RPE for that modality over the previous 28 days. It needs at least 5 rated
sessions of that modality in the window; otherwise there is no estimate, the
session shows "unrated, no estimate" with its minutes, and coverage drops.
The 70% threshold compares two counts (rated sessions, sessions). It is never
displayed as a percentage.

### 3.5 The Strength panel

**Up to four primary lifts, chosen by movement pattern, plus anything the
athlete pinned. Nothing else gets a chart; every lift's history is a tap away
in exercise detail.**

| Step | Rule |
| --- | --- |
| Candidates | Exercises with `role = 'primary'` in a prescription dated in the last 8 weeks. No roles anywhere: the most-trained lifts in 1–8 rep working sets in the last 8 weeks. |
| Pattern | `exercise_pattern()`, an immutable SQL function over name, primary muscles and category (the `v_strength_benchmark_points` precedent): `squat`, `hinge`, `single_leg`, `calf`, `push`, `pull`, `carry`, `core`, `other`. |
| Choice | One lift per pattern, filled in the order squat, hinge, single-leg, calf, then push and pull by exposure count. At most four. Ties go to the lift with more exposures. |
| Pinned | Any exercise with a `goals` row (the PWA pin) is charted in addition and does not take a slot. |
| e1RM chart | For lifts trained in 1–8 rep sets with load: weekly best from `v_e1rm`, a 3-point rolling median and a ±5% band around it. Status compares the latest median with the median 4 weeks earlier: inside the band is "steady", outside is "up" or "down". Rep PRs are markers on the line. |
| Fixed-load chart | For a lift kept submax or outside 1–8 reps: best set at its most common prescription (reps and RPE at that load). |
| Runner benchmarks | `v_strength_benchmarks`: calf-raise reps, holds, single-leg reps, hop contacts at a fixed load, shown when there are 2+ sessions at that load in 12 weeks. |

The ±5% band rests on 1RM test-retest CV (median 4.2%, Grgic 2020, STRONG).
It is not a placeholder.

### 3.6 The How-you-feel panel

Each signal is its own line. Nothing is averaged across signals.

| Signal | Shown as | Source |
| --- | --- | --- |
| Energy, per time-of-day bucket | 7-day mean (n), with "lower than usual" only when evaluable | `v_wellbeing_signals` |
| Check-in tags | Counts over 14 days | `v_checkin_tag_counts` |
| Resting HR, HRV, sleep duration | 7-day mean (n) against the athlete's 28-day band (mean ± 0.5 SD, n) | `wellness_daily`, new `v_wellness_signals` |
| Open injury episodes | Site, worst NRS, trend, next-morning check | `v_injury_state` |
| Gut symptoms on long runs | Last 3 reported, as 0–3 taps | `v_fuel_history` |

Garmin-origin values are shown with their attribution. Sleep stages and vendor
recovery percentages are never shown.

### 3.7 Mockups (illustrative numbers)

**iPhone, Today**

```
┌─────────────────────────────────────────┐
│ On plan. One thing to watch: left knee. │
│ Build · week 3 of 6 · 100k in 27 weeks  │
├─────────────────────────────────────────┤
│ Today   Easy run 45–60 min · Lift: —    │
│         sent to Garmin, targets stored  │
│ Load    1,640 + ~210 est · 6 of 7 rated │
│         usual 1,500–2,100               │
│ Legs    long 2:40 · next allowed ≤ 2:56 │
│         descent 1,950 m (usual 1.4–2.3k)│
│ Squat   142 kg · steady (±5%)           │
│ Feel    energy AM 3.4 (n=6)             │
│         knee L 2/10 since Fri, better AM│
└─────────────────────────────────────────┘
```

**iPhone, Week**

```
Week of Dec 1                      Build wk 3/6
Mon  Lift  maint.  38m  RPE 6        228 AU
Tue  Run   easy    62m  RPE 3        186 AU
Wed  Run   hills   70m  RPE 7        490 AU   ↓620 m
Thu  Lift          38m  unrated    ~210 AU est ░
Fri  Run   easy    55m  RPE 3        165 AU
Sat  Run   long   160m  RPE 5        800 AU   ↓1,330 m · 62 g/h · gut 1
Sun  —
────────────────────────────────────────────────
Load 1,869 rated + ~210 est · 5 of 6 rated
     usual 1,500–2,100
     (under 70% rated this line reads
     "vs usual: not enough rated sessions")
Run  410 min · 58 km · ↑1,900 ↓1,950 m
     moderate 352 · heavy 40 · severe 18 min
Legs quads 6 · glutes 7 · hams 3 · calves 4 hard sets
Plan planned 6 · done 6
```

**iPhone, Trends: Load card**

```
Load · 26 weeks                         ⓘ
 AU/wk
2400 ┤                      ┌──────── usual band
     ┤        ▓▓       ▓▓  ▓▓
1800 ┤ ▓▓  ▓▓ ▓▓  ▓▓   ▓▓░ ▓▓   ── 6-week load
     ┤ ▓▓  ▓▓ ▓▓  ▓▓   ▓▓░ ▓▓   ·· 7-day load
1200 ┤ ▒▒  ▒▒ ▒▒  ▒▒   ▒▒  ▒▒   ▓ run  ▒ lift  ░ est
     └──────────────────────────
       Jul    Aug  │26-day gap│   Oct
This week 1,640 + ~210 est · 6 of 7 rated · usual 1,500–2,100
```

**Mac, Trends**

```
┌ Season ─ Off-season │ Speed build (half) │ Bridge │ Ultra specific │ Taper ┐
├───────────────────────────────┬───────────────────────────────────────────┤
│ Load (52 wk)                  │ Legs                                      │
│ stacked bars, usual band,     │ run min/km · longest vs cap envelope      │
│ 6-week and 7-day lines,       │ ascent / descent vs usual                 │
│ hatched estimates, gap bands  │ hard sets: quads glutes hams calves adds  │
├───────────────────────────────┼───────────────────────────────────────────┤
│ Strength                      │ How you feel                              │
│ squat · RDL · split squat ·   │ energy AM/PM (n) · tags · RHR · HRV ·     │
│ calf raise: e1RM ±5% bands,   │ sleep (each vs own 28-day band, n)        │
│ benchmarks, pinned lifts      │ open episodes · gut symptoms              │
└───────────────────────────────┴───────────────────────────────────────────┘
Hover any point: the sessions behind it, rated or estimated.
```

## 4. Running intensity

### 4.1 Three domains for the engine, five zones for the athlete

| Domain | Range | Zones it covers | Counts toward |
| --- | --- | --- | --- |
| Moderate | below AeT | Z1, Z2 | "most running easy" |
| Heavy | AeT to CS | Z3 (and the lower part of Z4) | quality-cap, threshold work |
| Severe | above CS | the upper part of Z4, and Z5 | quality-cap, VO2 work |

`v_run_domain_time` stores nothing; per counted run it gives seconds in each
domain and its basis. It is an endurance view (EB-19 allowlist).

- **Lower boundary:** HR against AeT HR. AeT is an HR anchor.
- **Upper boundary:** one channel per run, chosen in this order:
  1. power against CP, from the athlete's designated power source;
  2. speed against CS, on road, track and treadmill only;
  3. HR against LTHR, labelled "HR proxy".
- A run with no anchor for a boundary reports that boundary as not
  evaluable. It is never folded into moderate.

### 4.2 The Z2/Z3 boundary is the measured AeT

Today `gr_zones('hr', LTHR)` puts the Z2/Z3 boundary at 0.90 × LTHR (load
research says 85%; the built value is 90%).

- **When an AeT HR is confirmed:** Z2 is AeT − 10% to AeT, and Z3 is AeT to
  0.95 × LTHR. Z4 and Z5 are unchanged. This is CONVENTION (Uphill Athlete),
  and the athlete may override it.
- **Without an AeT:** the existing fractions, labelled "estimated".
- **Speed and power zones** keep their fractions of CS and CP. There is no
  measured AeT speed to anchor them.
- **Timing:** a confirmed change reaches the watch from the next planned
  week, never mid-week. The athlete may apply it at once.

### 4.3 Anchors: how each is obtained, and auto-updated with confidence

| Anchor | High confidence | Medium | Low (labelled default) |
| --- | --- | --- | --- |
| CS / D′ | 2–3 recorded trials of 3–12 min, protocol stored | Best efforts from training: ≥3 durations in the 2–15 min window within 8 weeks, from ≥2 runs. Shown as "may be conservative" (a lower bound) | A recent race plus a second effort |
| AeT HR | Lab VT1/LT1, entered by the athlete | DFA-α1 = 0.75 from a run with `hr_source = 'chest_strap'` and an RR channel; the drift test (< 5% Pa:Hr drift over 40–60 min) | 0.90 × LTHR; MAF (180 − age) on day one only, when no LTHR exists |
| LTHR | 30-min TT (last 20 min) | HR at race efforts of 30–60 min | none: no upper HR zones |
| CP | Per source, from that source's 3–12 min efforts | Auto from that source's bests | never converted between sources |

**Auto-update.**
- Candidates are views (`v_anchor_candidates`) over the last 8 weeks.
- A candidate becomes a **proposal**, never a silent change, when both hold:
  - it differs from the current anchor by more than the method's noise
    (CS 2.5%, HR 3 bpm; placeholders, section 10);
  - at least 2 independent runs support it.
- A nightly job writes the proposal as an unconfirmed `zone_sets` row, with
  `proposed_by = 'engine'`. The athlete confirms it in the app.
- `confirm_zone_set` is OFF for the in-app coach at the connector, like
  `confirm_program`.

**Display.**
- Each anchor shows its basis line, for example "CS 4:05/km (estimated from 3
  training bests, may be conservative; last tested Sep 12)".
- Zone edges are drawn soft, ± the noise band.
- An anchor older than 12 weeks, or older than a 14+ day gap, shows as
  "stale".

### 4.4 Session anchors (CONVENTION unless tagged)

One target type per workout (adaptive spec section 10). Secondary anchors are
alerts, never second targets.

| Session | Target | Ceiling or check |
| --- | --- | --- |
| Easy, recovery | RPE 2–3 | HR ceiling at AeT (MODERATE) |
| Long road run | RPE | HR ceiling at AeT; pace descriptive |
| Long trail, ultra simulation | RPE + time | Power ceiling on climbs (one source); HR as a drift check |
| Threshold, tempo (half) | Pace from CS on the flat; power on hills | HR as a check (CS boundary STRONG) |
| VO2, 5k intervals | Pace from CS + D′ on the track | RPE (STRONG) |
| Hill repeats | Power (one source) or RPE | — |
| Race | RPE + fuelling plan; pace guide on road only | HR ceiling in the first third |
| Heat, altitude | RPE + HR ceiling | — |

### 4.5 One power source per athlete

- `athlete_training_prefs.power_source` is `native` or `developer` (Stryd), or
  NULL for no power.
- CP, power zones, power domains and power targets use only that source.
- Power from the other source is shown on run detail, labelled, and used
  nowhere else.
- Changing source starts a new CP: a new `zone_sets` row. History is never
  converted between sources.

## 5. The coach: state document, allowed actions, proposals

### 5.1 The split

| Code (deterministic) | Model |
| --- | --- |
| Safety, precedence, spike cap, taper, separation, gates, fatigue flags, detraining band | Chooses one allowed action, using what code cannot weigh: life context, preferences, `coach_memory`, the goal hierarchy, a coach's screenshot |
| **Progression arithmetic** (section 5.3) and **allowed actions** with the rule ids that bound them | Explains the choice, citing evidence ids |
| Anchors and intensity targets resolved from them | Asks when the state says `unknown` |
| Outcome evaluation on the check-back date | Drafts programs through the existing tools, guardrail-checked on write |

The model never writes a number outside the allowed range. A proposal outside
it is refused at the existing `checkGuardrails` seam, now checked against the
allowed-action list as well.

### 5.2 The state document

`coach_state(p_user)` is a SQL invoker function, granted to `authenticated` and
`service_role` and checked by `guardrail_assert_caller`. It returns versioned
JSON. `coach/context.ts` renders it as a fixed-order text block inside the
existing context, without replacing the prose. MCP gains a read-only
`get_training_state` that returns the same JSON.

- Target 2 KB; hard cap 4 KB.
- Units are in field names.
- A count sits beside every mean.
- Missing data is spelled out: `unknown`, `not_evaluable`, or `withheld`
  (Garmin origin not eligible per `data_origin_policy`).

| Field | Contents | Window | Units |
| --- | --- | --- | --- |
| `state_version`, `as_of`, `tz` | `1`, local date, IANA zone | — | — |
| `season` | Goals (kind, date, A/B/C), block lead, phase per modality with week n of m and start date | current | — |
| `goal_lens` | The A goal's optimisation row (section 5.5) | current | — |
| `race` | Days to the next A race, what is `missing` about it, and per lens measure `now`, `own`, `n`, `asks` (never inferred), or `unknown` / `withheld`; whole in `get_race_readiness` | 42 d; own from the same days before a like race, else the 42 before | in the names |
| `latest_runs` | What the latest two runs say (`run_statuses`), as sentences; the support line on the newest only | 14 d | words |
| `safety` | Red flags, open pain episodes (site, NRS, since, next-morning trend), illness, screening answers when opted in (section 6.4) | open | NRS 0–10 |
| `load_week` | Rated AU and estimated AU per modality; sessions, rated, estimated (counts); usual min, median and max with weeks used, or `hidden_low_coverage` | this week; prior 6 | AU |
| `load_trend` | `au42_per_day`, `au7_per_day`, slope over 4 weeks (described, never a target), rated and total session counts over 42 days | 42 d, 7 d | AU/day |
| `run` | Minutes, km, longest run, `next_allowed_long_km` and `_min`, ascent and descent with the usual descent range | this week | min, km, m |
| `run_domains_7d` | Moderate, heavy, severe and not-evaluable minutes | 7 d | min |
| `anchors` | CS, AeT HR, LTHR, CP with source: value, method, date, confidence, stale flag | current | m/s, bpm, W |
| `legs` | Lower-body fractional hard sets per muscle vs the minimum dose; descent vs usual | this week | sets, m |
| `strength` | Panel lifts: e1RM median, band, status, 4-week-ago median, n; fixed-load bests; benchmarks with baseline and latest | 4 wk compare | kg, reps, s |
| `flags`, `gates` | Strength fatigue flags; gate results as counts | current | — |
| `feel_14d` | Energy per bucket mean (n); tag counts; RHR, HRV and sleep 7-day means vs the 28-day band (n) | 14 d; 28 d baseline | 1–5, bpm, ms, h |
| `fuel` | Last 3 long runs: g/h, gut 0–3 or `not_reported`; the gut-training target if active | last 3 | g/h |
| `gaps` | Last lift, last run, band per side | — | days |
| `adaptations` | Active and pending, with ids | current | — |
| `outcomes` | Last 3 evaluated proposal outcomes (section 5.4) | last 3 | — |
| `allowed_today` | Per modality: allowed actions with ids, ranges and the bounding rule ids | today | as resolved |
| `evidence` | Item ids the model may cite, each `{id, tag, source, population, risk}` | this turn | — |
| `unknown` | Everything asked for and not available, by name | — | — |

### 5.3 Allowed actions and the progression table

`guardrail_allowed_actions(p_user, p_kind, p_scope)` returns a closed list.
Each entry has an `id`, its parameters as ranges, and the rule ids that bound
it. For example:
- `{id: "deload.lift", volume_pct: [-50, -30], intensity: "held", days: [5, 7]}`
- `{id: "long_run", max_min: 176}`
- `{id: "squat.next", load_kg: [100, 102.5]}`

The progression table is catalogue rows (CONVENTION, athlete-visible,
overridable within bounds). It is applied per lift to the last exposure at a
prescription:

| Last exposure | Next candidate | Rule key |
| --- | --- | --- |
| All prescribed reps hit, every rated set at or below target RPE | +2.5% (lower body) / +1.25% (upper), offered as the two loads either side on the athlete's step | `progression.add` |
| All sets reached `reps_max`, RPE not given | Same step: double progression needs no rating | `progression.double` |
| Reps hit at target RPE | Hold | `progression.hold` |
| Reps hit, RPE not given, `reps_max` not reached | Hold: unrated is never read as easy | `progression.unrated` |
| Missed the rep floor, or ≥1 RPE over target, on 2 exposures in a row | −5%, plus the fatigue flag | `progression.back_off` |

Lower or upper body comes from `exercise_pattern()`: squat, hinge, single-leg
and calf are lower. The step values are placeholders (section 10).

### 5.4 Proposals: provenance and outcome check-back

| Addition | Where | Rule |
| --- | --- | --- |
| `state_doc_sha256`, `state_version`, `prompt_version`, `model_id`, `allowed_actions`, `chosen_action_id` | New columns on `adaptation_proposals`; the same shape on `season_proposals`, phase-change proposals and `zone_sets` proposals | Written by the server at insert, never by the model. Hash = SHA-256 of the canonical JSON (sorted keys) of `coach_state`. `prompt_version` is a constant in `coach/prompt.ts`. `model_id` is from the API response. The `mutation_args_hash` precedent. |
| Evidence ids | Each item in the frozen `evidence` gains a stable `id` | The explanation must cite at least one id that is present. Refused otherwise. |
| `check_back_on` | `adaptation_proposals` | Default `ends_on + 7`. Set at insert. |
| `adaptation_outcomes` | New append-only table, written by the service role | A job evaluates on `check_back_on` and writes a frozen outcome. The proposal row stays fixed. |
| ~~Temperature 0~~ | Proposal turns | Dropped (owner decision 2026-12-09, #179): there is no temperature requirement. The model rejects sampling parameters, and a proposal turn is not known before it starts. Determinism comes from the allowed actions and the provenance above; numbers come from code. |

**Outcome sets (fixed per kind; measurements only, never a verdict word):**

| Kind | Outcome |
| --- | --- |
| `deload` | e1RM change relative to the band for the affected lifts; RPE at a fixed load; feel means with n; pain trend |
| `load_adjustment` | Rep floor hit (count); RPE at a fixed load |
| `volume_adjustment` | Hard sets done (count); feel means with n |
| `detraining_replan` | Long run completed (yes/no); pain trend; sessions done (count) |
| `illness_swap`, `stress_swap` | Sessions done (count); feel means with n |

Outcomes are shown to the athlete in proposal history and to the coach as the
last 3 in the state document. The engine does not learn from them. A human
changes catalogue defaults through a decision entry.

### 5.5 Goal-specific optimisation

`goal_lens` is chosen by the season's A goal. It sets what the engine protects
first and which allowed actions are listed first. It never relaxes a rule.
A race within 10% of 5 km, 10 km, 21.1 km or 42.2 km takes the 5k, 10k, half
or marathon lens; a longer race (at or above `ultra.descent`'s 42.2 km and
past the marathon's band) takes the ultra lens. The 10k and marathon rows were
added by owner decision (`docs/decisions.md` 2026-12-09, #179).

| Goal | Protect | Key sessions | Intensity default | Strength | Primary measures |
| --- | --- | --- | --- | --- | --- |
| **5k** | Quality sessions, CS retests | VO2 intervals at CS + D′; threshold | Pyramidal, moving toward polarized near the race (MODERATE); quality cap 2 | Heavy (≥80% 1RM) 1–2×/week; plyometrics in the last 6 weeks | CS, 5k TT, severe-domain minutes |
| **10k** | Quality sessions, CS retests | Intervals at CS pace; threshold | Pyramidal; quality cap 2 | Heavy (≥80% 1RM) 1–2×/week | CS, 10k TT, heavy- and severe-domain minutes |
| **Half** | Threshold work, long run to about 2 h | Tempo at CS pace on the flat | Pyramidal; quality cap 2 | Heavy maintenance | CS, long run, heavy-domain minutes |
| **Marathon** | Long run to about 3 h under the spike cap; marathon-pace work | Long runs with marathon-pace blocks; threshold | Pyramidal, mostly easy; quality cap 2 | Heavy maintenance | Long run duration, heavy-domain minutes, fuel g/h and gut tolerance, decoupling trend (descriptive) |
| **Ultra** | Long run and back-to-backs under the spike cap; descent every 10–14 days ending 3 weeks out; gut training from 6 weeks | Long trail runs at RPE, descent sessions, race simulations | Most easy (STRONG); VO2-first (Koop) or ME-first (Evoke) is the athlete's choice per season, both labelled PRACTICE-ONLY | Maintenance 1–2×, heavy, low volume; eccentric quad work | Long run duration, descent dose, fuel g/h and gut tolerance, decoupling trend on fixture runs (descriptive) |
| **Strength** | Heavy lower-body days; no hard run within 24 h before them | Primary lifts at prescription | Running at maintenance: frequency or volume −1/3 to −2/3, intensity kept | Accumulation → intensification → realization | e1RM gate, rep PRs, RPE drop at a fixed load |

## 6. Fuelling, protein and screening

### 6.1 The minimum capture

| Field | Where | When asked | Rule |
| --- | --- | --- | --- |
| `carbs_g` | `activity_annotations` (ST-111) | After a run of more than 90 min moving time, and after races | The total is built by tapping presets; tapping a preset again removes it. NULL means not reported, never zero. |
| `gi_symptoms` | New column on `activity_annotations`, 0 none / 1 mild / 2 moderate / 3 severe | Same prompt, one optional tap | NULL means not reported. |
| `fluid_ml`, `sodium_mg` | ST-111 columns | Races and race rehearsals only | For the debrief and `race_plans`, never a target. |
| Presets | New `fuel_presets`: label (≤40 chars, one line), `carbs_g` (1–200), `retired_at` | Made inline the first time | Owner table, synced. Retired, never deleted. |
| g/h | `v_activity_annotations.carbs_g_per_h` (ST-111) | — | carbs ÷ moving hours |

- The prompt appears once, in the post-run annotation, like one-tap RPE.
- It does not count toward the one-ask-a-day cap.
- A skip is recorded in `report_prompts` (kind `fuel`), so the prompt never
  repeats.
- No daily food log, no calories, no per-meal entry.

### 6.2 What the coach does with it

| Rule | Engine or coach | Tag |
| --- | --- | --- |
| **Gut-training progression.** From 6 weeks before an A race of 42.2 km or more (`ultra.fuelling`), the engine computes the next long run's g/h target: start at the median of the last 3 reported long runs (45 g/h if none); +10 g/h after gut ≤ 1; hold after gut 2 or not reported; −10 after gut 3. Ceiling: the `race_plans` target, else 90. Above 90 only when the athlete asks. | Engine computes the target (an allowed action); the coach explains it | MODERATE principle; CONVENTION steps; PERSONAL may tune the step after ≥3 comparable runs |
| **Under-fuelling observation.** Among the last 5 runs of 2 h or more with a reported `carbs_g`, at least 3 are below 30 g/h. The coach mentions it once, with the tag, as a `coach_observation`, at most once every 6 weeks. A run with nothing reported never counts. | Coach, observation only, never a gate | PRACTICE-ONLY |
| Race plan and debrief compare planned vs taken g/h and gut by segment, and ask one question about nausea | Coach | MODERATE (nausea is the leading 100-mile DNF cause) |
| Hydration language is "drink to thirst" | Coach | STRONG |

The fuel research made "performance or RPE drifting" a second condition of
the under-fuelling observation. That condition is dropped. Drift has no
defined measure yet, and an observation that never acts does not need one.

### 6.3 Protein: shown, not tracked

- Shown on request, and once when a strength development block starts:
  1.6–1.8 g/kg/day × the latest `v_bodyweight` (STRONG / MODERATE), and about
  0.3–0.4 g/kg per meal (MODERATE).
- Nothing is captured.
- The coach never names protein as the cause of a stall.

### 6.4 Screening (REDs yes/no items)

| Item | Opt-in |
| --- | --- |
| Unintended weight loss | Screening opt-in |
| Recurrent illness | Screening opt-in |
| Bone stress injury, ever | Screening opt-in |
| Persistent fatigue or performance decline despite rest | Screening opt-in |
| Menstrual change (missed or irregular periods) | Separate opt-in |
| Libido change | Separate opt-in |

- **Capture.** It is offered at onboarding and at each season start. The
  athlete opts in, and every item is optional.
- **Storage.** One row per answer set in `screening_answers`, with a separate
  boolean column per item. NULL means not answered.
- **Never a score.** Nothing sums, counts or stratifies the answers.
- **A yes produces a referral:** "worth a word with a sports physician",
  naming the item. It is verdict row 2 until the athlete acknowledges it.
  `gr_reds_screen` reads the yes items alongside what the data already shows.
- **The coach reads the full answers (D4)** in `safety`, while the athlete is
  opted in.
- **Withdrawing** stamps `withdrawn_at`. Every read excludes withdrawn rows.

**Privacy, stated in the opt-in sheet:**
- The answers go to the model provider on every coach turn while the athlete
  is opted in.
- `coach_usage` stores the coach's response text unless `COACH_LOG_CONTENT=off`,
  so a reply that mentions an answer is logged.
- Memory extraction reads only the lifter's message, so answers do not become
  `coach_memory` unless the athlete types them.
- Answers are owner-RLS. They never reach another user or a shared row, and
  never appear in an observation's frozen evidence.

### 6.5 Refused

| Refused | Tag |
| --- | --- |
| Calorie counting, macro tracking, food diaries, meal photos | PRACTICE-ONLY refusal (no outcome evidence; REDs and disordered-eating risk) |
| Protein intake capture, including a weekly tap | Owner decision |
| Energy-availability calculation | STRONG (IOC 2023: physician-led) |
| REDs severity, traffic lights, a screening score | STRONG |
| Fixed ml/h drinking targets | STRONG (overdrinking causes EAH) |
| Sodium promised as hyponatremia or cramp prevention | NEGATIVE |
| LCHF/keto as a performance strategy | NEGATIVE |
| "Train low" as a default | WEAK |
| Bodyweight or body-fat targets for performance | PRACTICE-ONLY refusal |
| Supplements beyond carbohydrate and caffeine | Out of scope |

## 7. Evidence policy

**This updates the tag definitions** in `endurance-research.md` ("How to read
the tags") and adaptive spec section 2. Both are amended by a dated revision.

| Level | Code tag | Athlete-facing | May gate | Model may change | Athlete may override |
| --- | --- | --- | --- | --- | --- |
| Strong | `STRONG` | "Well established" | Yes | No | Red-flag-free rows only, logged with the reason |
| Moderate | `MODERATE` | "Supported" | Yes | No | As STRONG |
| Practice-only | `CONVENTION` | "Common coaching practice, not tested in studies" | No: a visible default | Proposes changes | Yes, logged |
| Weak | `WEAK` | "Mixed evidence" | Never; reported only | Can mention | n/a |
| Negative | `NEGATIVE` | "Evidence says don't" | Blocks | No | Never for safety rows; otherwise logged with a warning |
| Personal | basis `personal_evidence` | "Your own response" | No | Proposes | Yes |

- **PRACTICE-ONLY** means never studied. **WEAK** means studied and contested.
  They are no longer the same bucket.
- **PERSONAL** is the athlete's logged response over at least 3 comparable
  exposures, held as a `coach_observations` evidence snapshot.
  - It may tune a CONVENTION default; the override is logged in
    `guardrail_overrides` with the new `basis` column.
  - It never overrides STRONG, MODERATE or NEGATIVE.

**A heuristic may become a CONVENTION default only if it passes all four
tests:**
1. **No evidence against it** in this population.
2. **Low, reversible risk.** Wrong for a few weeks costs fitness at worst,
   never tissue, health or a race.
3. **Common practice** in at least two independent credible lineages. Uphill
   Athlete and Evoke count as one lineage.
4. **Mechanistically plausible**, and cheap to check against the athlete's own
   data.

If it fails test 1 or 2, it is an idea the coach may mention, tagged. Example:
"no intensity until the 10% AeT–AnT gap closes" fails test 1 for a low-volume
5k athlete.

**Conflict order:**
1. Safety: red flags, pain, a screening referral.
2. Higher tag wins: NEGATIVE > STRONG > MODERATE > PERSONAL > CONVENTION >
   WEAK. NEGATIVE beats a STRONG benefit only for the same outcome and
   population.
3. Population match beats one tag level. Record the downgrade.
4. Two CONVENTION heuristics that disagree (Koop VO2-first vs Evoke ME-first):
   - present both, naming the lineage;
   - default to the one that matches the block lead;
   - the athlete chooses;
   - neither gates.
5. A human coach's program: the engine warns, never rewrites.
6. Every resolution is logged with the rows compared.

**What the model is told.** Every rule in tool output and in `evidence`
carries `{tag, source, population, risk}`. The model:
- cites the tag when it proposes;
- says "research shows" only for STRONG or MODERATE;
- names the lineage for PRACTICE-ONLY;
- never presents one elite athlete's result as evidence.

## 8. Data model and views

**Stored (new):**

| Object | Kind | RLS and writes |
| --- | --- | --- |
| `zone_sets` | Confirmed anchors with inputs, method, confidence, power source; `proposed_by` athlete / coach / engine; confirm, dismiss and supersede, never delete | Owner select and insert; confirm only from the owner's session (the disruptions trigger pattern); no delete policy |
| `athlete_training_prefs` | One row per user: `power_source`, `screening_opt_in`, `screening_sensitive_opt_in` | Owner select, insert and update; no delete |
| `fuel_presets` | Label, `carbs_g`, `retired_at` | Owner; no delete policy |
| `screening_answers` | One boolean per item (NULL = not answered), `asked_at`, `acknowledged_at`, `withdrawn_at` | Owner select and insert; update only the stamps; no delete |
| `adaptation_outcomes` | `proposal_id`, `evaluated_on`, frozen `outcome` jsonb | Owner select; service-role insert; append-only |
| `activity_annotations.gi_symptoms` | smallint 0–3, nullable | ST-111 rules; joins the "says something" CHECK |
| `adaptation_proposals` provenance | Section 5.4 columns, nullable, no defaults (NULL = written before provenance existed) | Server-set; the existing guard keeps rows fixed once decided |
| `guardrail_overrides.basis` | `athlete_choice` / `personal_evidence`, default `athlete_choice` | Existing policies |
| `activity_streams.channel` | Widened with `rr` (beat-to-beat intervals, ms) | Sync only, as today |
| `report_prompts.kind` | Widened with `fuel` and `screening`; `phase_advance` with `phase_id` (#156: a gates-only "Not yet" to row 7) | Existing; a `phase_advance` prompt only from the athlete's own session |
| `guardrail_catalogue()` | New CONVENTION rows: `load.coverage`, `load.estimate`, `load.usual`, `progression.*`, `fuel.gut_training`, `fuel.under_fuelling`, `zones.change_threshold`, `zones.aet_bands` | A replacing migration plus vectors (`vectors/server/guardrails.json`) |

**Derived (views and invoker functions, nothing stored):**

| Object | Side | Reads |
| --- | --- | --- |
| `v_strength_session_load`, `v_endurance_session_load` + `load_au_est` | Each its own side (columns appended, `pg_get_viewdef` first) | as today |
| `v_daily_session_load` | Cross-side rollup (EB-19 allowlist) | the two session-load views |
| `v_load_trend` (daily EWMA 42/7, coverage counts) | Cross-side rollup | `v_daily_session_load` |
| `v_weekly_load_vs_usual` | Cross-side rollup | `v_weekly_session_load` (gains `load_au_est`, `estimated_sessions`) |
| `v_legs_weekly` | Cross-side rollup | `v_live_activities`, `v_weekly_fractional_sets` |
| `exercise_pattern()` | Strength (immutable function) | arguments only |
| `v_primary_lifts`, `v_primary_lift_trend` | Strength | `v_resolved_prescriptions`, `v_e1rm`, `goals`, `v_strength_benchmarks` |
| `v_wellness_signals` | Endurance (allowlist) | `wellness_daily` |
| `v_run_best_efforts`, `v_anchor_candidates`, `v_run_domain_time` | Endurance (allowlist) | `v_live_activities`, `activity_streams`, `zone_sets`, `athlete_training_prefs` |
| `v_fuel_history` | Endurance (allowlist) | `v_activity_annotations` |
| `training_picture_today(uuid)`, `coach_state(uuid)`, `guardrail_allowed_actions(uuid, text, jsonb)` | Invoker functions; `guardrail_assert_caller` | the above |

**Rules each change keeps:**
- `security_invoker` on every view; no SECURITY DEFINER in `public`.
- Set-derived reads go through `v_live_sets`, activity reads through
  `v_live_activities`.
- Every new endurance or cross-side view is named on the EB-19 allowlist in
  the same change.
- Advisor lints (`scripts/advisor-lints.test.mjs`):
  - every new foreign key has a covering index;
  - every policy wraps `(select auth.uid())`.
- No new delete policies.
- Row builders emit every defaulted column (the bulk-insert rule).
- Every new view meets the `scripts/view-perf.mjs` budget. The EWMA (a
  recursive CTE over days) and the stream scans in `v_run_best_efforts` and
  `v_run_domain_time` are the risks: bound them to 400 days and 8 weeks.
- Coach reads respect `data_origin_policy` per effort.
- Run `validate-db`, `check-selects` and the advisor lints after each
  migration.

## 9. Build order

Each row is a Linear-sized piece (proposed, team ST). Strength pieces never
wait on endurance ones.

| # | Piece | Scope | Depends on |
| --- | --- | --- | --- |
| TP-1 | Catalogue rows for the picture | New CONVENTION rows and bounds, server vectors, decision entry | — |
| TP-2 | Load views | `load_au_est`, daily load, EWMA trend, weekly vs usual, EB-19 allowlist, view-perf budgets | TP-1 |
| TP-3 | Strength panel views | `exercise_pattern()`, primary-lift choice, e1RM weekly band and status, pinned lifts | — |
| TP-4 | Legs and feel views | `v_legs_weekly`, `v_wellness_signals` (closes ST-100's RHR/HRV seam) | TP-1 |
| TP-5 | Today verdict | `training_picture_today` with the precedence table and the five lines; vectors | TP-2, TP-3, TP-4 |
| TP-6 | Running intensity | `rr` channel, `zone_sets`, `athlete_training_prefs.power_source`, best efforts, anchor candidates, nightly proposals, domain time, AeT zone bands; `propose_zone_set` (MCP), confirm OFF for the coach | ST-96/#51 merged, TP-1 |
| TP-7 | Allowed actions and progression | `guardrail_allowed_actions`, the progression table, the `checkGuardrails` allowed-action match | TP-1, TP-3 |
| TP-8 | State document | `coach_state`, its rendering in `coach/context.ts`, MCP `get_training_state`, `PROMPT_VERSION`, temperature 0 for proposal turns | TP-2–TP-7 (ships incrementally; missing parts print `unknown`) |
| TP-9 | Proposal provenance and outcomes | Section 5.4 columns, evidence ids, `adaptation_outcomes` and its job, last 3 outcomes in the state | TP-8 |
| TP-10 | Fuel capture | `fuel_presets`, `gi_symptoms`, `report_prompts` `fuel`, the native post-run prompt | ST-111 (#71) merged; ST-101 for the run-detail surface |
| TP-11 | Fuel and protein coach rules | Gut-training target as an allowed action, under-fuelling observation, protein display | TP-10, TP-7 |
| TP-12 | Screening | `screening_answers`, opt-ins, referral copy, verdict row 2, coach `safety` field, privacy sheet | Server: —; UI: ST-89 / ST-101 |
| TP-13 | Evidence policy wiring | `{tag, source, population, risk}` in tool output and `evidence`, `guardrail_overrides.basis`, system-prompt text | — |
| TP-14 | Native Today and Week (iPhone) | Section 3.1, 3.2, 3.7 | ST-89, ST-101, ST-110 (#71), TP-5 |
| TP-15 | Native Trends (iPhone cards, Mac dashboard) | Section 3.3–3.7 | ST-101, TP-2, TP-3, TP-4, TP-6 |

## 10. Open questions

**Placeholders to confirm** (each a CONVENTION catalogue row with bounds; a
change is a migration and a decision entry):

| Number | Placeholder | Where |
| --- | --- | --- |
| Progression steps | +2.5% lower / +1.25% upper; −5% after 2 bad exposures | 5.3 |
| Zone-change thresholds | CS 2.5%, HR 3 bpm, ≥2 independent runs | 4.3 |
| Coverage cutoff | 70% of sessions rated | 3.4 |
| Estimate | 28-day median, ≥5 rated sessions of that modality | 3.4 |
| Usual range | 6 prior weeks, ≥3 qualifying | 3.4 |
| Gut training | Start 45 g/h if no history; ±10 g/h steps | 6.2 |
| Under-fuelling | < 30 g/h on ≥3 of the last 5 reported runs of 2 h+ | 6.2 |
| AeT bands | Z2 = AeT − 10% to AeT | 4.2 |

**Other questions:**
1. Should Finish prompt for a lift's session RPE, and should the delay between
   `ended_at` and `rpe_recorded_at` be a validity column? Late lift ratings
   read low.
2. Differential RPE (legs and breathing) on long runs: two taps would give the
   Legs panel a perceived input.
3. The weighted eccentric descent dose. Until it exists, raw descent stands in.
4. Does the owner wear a chest strap often enough for DFA-α1? If not, the
   drift test is the AeT path.
5. Is the owner's power Stryd or Garmin native? If native, keep power
   descriptive until repeat consistency on his own runs is checked.
6. Should `exercise_pattern()` become an `exercises` column set by the seed
   generator if the name heuristics misplace lifts? It must never be a
   per-viewer column.
7. Should withdrawing screening hard-delete the answers? Today the design
   stamps `withdrawn_at`. Health data may warrant a real delete, which would
   be the second delete policy after `bodyweight_log`.
8. 120 g/h: should the app warn about cost and gut risk when the athlete asks
   for it, or stay silent?
9. Roche/SWAP primary sources behind the Outside login and Patreon are still
   unread.
