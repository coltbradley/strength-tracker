# One load system across running and lifting

Research pass, 2026-12-07. The question: how should this app measure and SHOW
training load, fitness and fatigue as ONE system across ultra, half marathon,
5K and strength training, rather than two? The owner widened the brief during
the pass:

- reopen the CTL/ATL/TSB ruling;
- decide which strength charts to keep;
- design a "where am I" view that reads in about 10 seconds;
- say what the coach model needs to make good, repeatable decisions.

This is a research document, not a plan or a spec. It argues against parts of
[endurance-research.md](../endurance-research.md) ("research.md" below) and
[the adaptive training spec](../superpowers/specs/2026-12-06-adaptive-training-design.md)
("the spec"). Anything adopted from it needs a `docs/decisions.md` entry.

## How to read the tags

The tags follow research.md, with one rename:

- `[STRONG]`: replicated, meta-analytic, or a consensus statement.
- `[MODERATE]`: supported but limited (small n, a single site, or extrapolated).
- `[WEAK]`: mixed, methodologically criticised, or contested.
- `[NEGATIVE]`: the evidence supports NOT doing the thing.
- `[PRACTICE-ONLY]`: what credentialed coaches or platforms do, with no
  published validation. research.md calls this `[CONVENTION]`.

A claim tagged from a vendor's own blog or help page is `[PRACTICE-ONLY]`,
whatever the vendor says about it.

---

## 1. Bottom line

**Build one load system with ONE shared currency, session-RPE, shown on
SEPARATE axes.** Do not build one fitness number.

1. **One currency.** Every session, run or lift, gets session-RPE × minutes
   (`load_au`). The app already computes it. It is the only load measure
   validated for both resistance and endurance training. `[MODERATE]`
2. **One stacked total, never one score.** The load chart sums lifting and
   running `load_au`, stacked by modality, so the athlete sees how much load
   there is and what made it. Whether a lifting AU and a running AU are the
   same stress is not established. Stacking shows the parts; a single score
   would hide them.
3. **Reverse the CTL/ATL ban in part.** Show two smoothed lines:
   - a **6-week load trend**, computed exactly like CTL;
   - a **7-day load**, computed exactly like ATL.
   Label them as load, never as "Fitness" and "Fatigue". Show this week
   against **your usual**: the range of the previous 6 weeks, excluding this
   week (uncoupled).
4. **Keep refusing four things:**
   - the TSB/"Form" number and its coloured readiness bands;
   - any ratio (ACWR, Garmin "load ratio");
   - per-athlete Banister fitting;
   - any "fitness", "form" or "readiness" label on a load number.
   The descriptive lines are defensible. The predictive claims are not.
5. **Three axes beside the load line,** because fatigue in a hybrid athlete is
   not one thing:
   - **Legs and tissue:** run time, long run against the cap, descent, and
     lower-body hard sets.
   - **Strength:** e1RM of 2 to 4 primary lifts, with a noise band, plus
     runner benchmarks.
   - **How you feel:** the existing wellbeing panel, every mean with its count.
6. **Strength charts:**
   - Chart only what the program marks `role = primary`, at most four lifts.
     Prefer one per movement pattern (squat, hinge, single-leg, calf).
   - Use **e1RM with a ±5% noise band** for sets of 1 to 8 reps.
   - Use **benchmarks** for runner work that e1RM cannot see: calf-raise reps,
     holds, hops.
   - Show **weekly hard sets per lower-body muscle** against a maintenance
     floor.
   - A biceps curl never gets a chart by default.
7. **A headline without a score.** Today opens with a sentence built by
   deterministic rules ("On plan. Nothing flagged." or "Hold: knee pain
   reported 2 days running"), then a five-line panel. The composite readiness
   score stays refused.
8. **The model chooses; code decides what is allowed.**
   - Each turn the coach gets a compact, versioned **state document**.
   - The guardrails engine returns a closed list of **allowed actions**.
   - The model picks one, cites evidence by id, and writes the explanation.
   - Progression arithmetic, caps, deload triggers and taper are code.
   - Every proposal freezes its inputs (already built), records a hash of the
     state document and the prompt version, and gets an outcome check on a
     check-back date.
9. **Running intensity (section 7):**
   - The engine counts time in **three evidence-backed domains**: moderate
     (below AeT), heavy (AeT to critical speed), severe (above CS).
   - The athlete sees the existing five zones, but the Z2/Z3 boundary becomes
     their measured aerobic threshold rather than 85% of LTHR.
   - Critical speed also updates from training best efforts, as a proposed,
     labelled lower bound.
   - RPE anchors easy and trail work; CS pace anchors intervals; one-device
     power governs climbs.
   - Power is never mixed across devices.
   - RPE is the only scale shared with lifting.

---

## 2. Evidence by question

### 2.1 Session-RPE across lifting and running

**Session-RPE is valid within endurance and within resistance training.**
`[MODERATE]`

- Foster et al. 2001 introduced RPE (CR-10) × minutes and tracked it against
  an HR-based method across steady, interval and team-sport sessions.
  <https://pubmed.ncbi.nlm.nih.gov/11708692/>
- Haddad et al. 2017 is a mini-review: 36 validity and reliability studies,
  good reliability, usable "standing alone" or paired with HR.
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC5673663/>
- Resistance training:
  - Day, McGuigan, Brice and Foster 2004 (JSCR 18:353): ICC 0.88 across
    high, moderate and low intensity lifting.
  - McGuigan, Egan and Foster 2004: ICC 0.95, related to salivary cortisol.
    <https://jssm.org/jssm-03-8.xml-Fulltext>
  - Sweet et al. 2004: in sets to failure, total work drove session RPE more
    than %1RM.
- Scott et al. 2016 (Sports Med 46:687): volume-load and session RPE both
  give useful information, but "there is not yet a consensus" on how to
  combine resistance-training monitoring methods.
  <https://pubmed.ncbi.nlm.nih.gov/26780346/>

**Can a running AU and a lifting AU be added?** `[WEAK]`

- No study shows that 300 AU of lifting and 300 AU of running produce
  equivalent fatigue or adaptation.
- The resistance-training mode changes session RPE independently of load.
  Power-style lifting is rated easier than traditional or slow lifting at
  matched relative intensity.
  <https://www.jssm.org/jssm-05-289.xml-Fulltext>
- Session RPE is a global, mostly central rating. Breathlessness and
  leg-muscle exertion separate (differential RPE: McLaren et al. 2015; the
  Pandolf central versus local split).
- In adolescent distance runners, sRPE, leg dRPE and breath dRPE were all
  valid against HR criteria (r = .74–.89). Late ratings drop more for
  breathlessness than for legs.
  <https://read.qxmd.com/read/30160557/the-validation-of-session-rating-of-perceived-exertion-for-quantifying-internal-training-load-in-adolescent-distance-runners>
- **Conclusion:** sum them as a DESCRIPTION of total effort, stacked by
  modality. Never treat the sum as one physiological quantity. That is the
  case for a stacked chart and against a single score.

**The app's sRPE caveats remain real** (research.md: collection timing, mood,
and the inability to tell 60 minutes at RPE 5 from 30 minutes at RPE 10).
`rpe_recorded_at` is already stored. Two more fall out of the
differential-RPE work:

- an RPE given hours after a lift reads low;
- a long easy run's RPE underweights what it did to the legs.

**TRIMP, hrTSS, rTSS and power TSS.** `[WEAK]` as cross-modality currencies.

- Heart rate cannot see what lifting does. Uphill Athlete, who rely on
  hrTSS, write that it "will dramatically underestimate" a max-strength
  session. <https://uphillathlete.com/trainingpeaks-metrics-ctl-tss/>
- Pace and GAP TSS underestimate descent stress (Koop/CTS).
  <https://trainright.com/ultramarathon-runner-toolkit-monitoring-training/>
- Power-based RSS (Stryd) is grade-independent. Stryd's own 2026 post says
  RSS is the *metabolic* half and builds a separate *mechanical* score (LBSS)
  for structure. LBSS itself has no validation study.
  <https://blog.stryd.com/2026/03/03/why-mechanical-load-deserves-its-own-score/>
- None of these extends to lifting. Keep sRPE as the currency. Show
  HR/power load only as run-side detail.

**Strength-specific load measures.**

| Measure | What it captures | Evidence | Use here |
|---|---|---|---|
| Volume-load (sets × reps × kg) | external work | `[WEAK]` as dose. It rises with light high-rep work that is not a harder stimulus (Scott 2016) | Never a headline. It swaps load for reps, so a 3×5 heavy day reads "less" than 3×15 light |
| Hard sets (sets within about 0–4 RIR), fractional per muscle | stimulus per muscle | `[MODERATE]`. Pelland et al. dose-response meta-regression; the fractional method had the strongest support. <https://link.springer.com/article/10.1007/s40279-024-02006-3> | **Yes.** Already `v_weekly_fractional_sets` |
| Sets × RPE/RIR | proximity to failure | `[MODERATE]`. RIR prediction is about 1 rep off on average, better near failure and at heavy loads (Halperin 2022, I² 98%). <https://pubmed.ncbi.nlm.nih.gov/34542869/> | As a qualifier on hard sets, never required (RPE nulls stay null) |
| "Effective reps" | last about 5 reps before failure | `[WEAK]`. A mechanistic model with no outcome trial | No |
| Tonnage × RPE → TSS (TrainingPeaks blog) | invented conversion | `[PRACTICE-ONLY]`. The author says scores "don't need to be super precise". <https://www.trainingpeaks.com/blog/cycling-strength-training-tss/> | No |
| Session RPE × minutes | whole-session effort | `[MODERATE]` (above) | **Yes**: the shared currency |

### 2.2 Fitness-fatigue models, and combining modalities

**Banister and its variants describe; they do not predict, and not per athlete
from field data.**

- Hellard et al. 2006, nine elite swimmers over a season: the fit looked fine
  (R² 0.79), but the 95% intervals of the useful parameters were wide and
  some parameters were so correlated that their interpretation was
  "worthless". `[STRONG]`
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC1974899/>
- Marchal, Benazieb, Weldegebriel, Méline and Imbach 2025 (Sci Rep), Bayesian
  MCMC on two independent datasets: the model is ill-conditioned; fitness and
  fatigue parameters are hard to identify; adding the fatigue component did
  not meaningfully improve prediction. They question the fatigue term's
  biological relevance. `[STRONG]` (the newest and most direct test)
  <https://www.nature.com/articles/s41598-025-88153-7>
- Imbach et al. 2022 (Sports Med Open) review conceptual issues: linearity,
  one input, a deterministic structure. `[MODERATE]`
  <https://www.ncbi.nlm.nih.gov/pmc/articles/PMC8894528/>
- Busso 2003 (MSSE 35:1188) let the fatigue gain vary with recent load. It fit
  better, and it encodes the inverted-U: more daily load is not always more
  performance. `[MODERATE]` Each added parameter worsens identifiability on
  sparse field data.
  <https://www.paulogentil.com/pdf/Variable%20dose-response%20relationship%20between%20exercise%20training%20and%20performance.pdf>
- Clarke and Skiba 2013 is the teaching reference: CTL/ATL are first-order
  filters of the Banister family. TSB is the Banister model with equal gains
  and conventional time constants. <https://pubmed.ncbi.nlm.nih.gov/23728131/>

**Strength within the same model.**

- Busso et al. 1990 fitted the systems model to six elite weightlifters over a
  year. The fitness index tracked hormonal markers; the fatigue index
  "remains to be clarified". `[WEAK]` A model can be fitted to lifting with
  dense performance testing, but six athletes do not support a product.
  <https://link.springer.com/article/10.1007/BF00236693>
- **No validated model takes lifting and running as two inputs and predicts
  one performance.** `[NEGATIVE]` for building one: nothing exists to
  validate against. The pass found none, and the reviews above do not cite
  one.

**Interference: what it implies for a combined fatigue number.**

- Hickson 1980: concurrent training blunted strength gains, not VO2max gains.
  `[STRONG]` as the founding observation.
  <https://pubmed.ncbi.nlm.nih.gov/7193134/>
- Wilson et al. 2012 (JSCR 26:2293, 21 studies): running, but not cycling,
  impaired hypertrophy and strength. Impairment scaled with endurance
  frequency and duration. `[MODERATE]`
  <https://pesquisa.bvsalud.org/sms/resource/pt/mdl-22002517>
- Schumann et al. 2022 (Sports Med 52:601), the update: no compromise of
  hypertrophy or maximal strength. Explosive strength may be blunted,
  especially in the same session. No moderation by running versus cycling.
  `[STRONG]` <https://pubmed.ncbi.nlm.nih.gov/34757594/>
- Doma et al. 2017: acute residual fatigue from lifting degrades later running
  kinematics and economy for hours to days. `[MODERATE]`
  <https://link.springer.com/article/10.1007/s40279-017-0758-3>
- **Implication.** Interference is direction-specific and time-specific:
  - chronically, endurance can cost explosive strength;
  - acutely, lower-body lifting costs the next run's quality.
  One fatigue number cannot express "fine for an easy run, wrong for
  tomorrow's intervals". This repeats research.md's two-rule finding, and it
  argues for axes, not a scalar.

### 2.3 The critiques, and whether anything since rehabilitated CTL/ATL

- **ACWR coupling.**
  - Lolli et al. 2019 (BJSM 53:921): the acute load is part of the chronic
    load, which produces spurious correlation. `[STRONG]` as mathematics.
    <https://bjsm.bmj.com/content/53/15/921.abstract>
  - Windt and Gabbett's reply (BJSM 53:988) recommended **uncoupled** ratios,
    with the acute week excluded from the chronic load.
    <https://bjsm.bmj.com/content/53/16/988.citation-tools>
- **ACWR as a causal or predictive tool.**
  - Impellizzeri et al. 2020 (IJSPP 15:907), conceptual pitfalls:
    <https://opus.lib.uts.edu.au/handle/10453/141898>
  - Impellizzeri et al. 2021 (Sports Med): chronic load replaced by contrived
    values performed as well as the real one.
    <https://iris.univr.it/retrieve/e34cfb98-e922-4c2f-aab5-18583ab7e31b/Impellizzeri_What%20Role%20Do%20Chronic%20Workloads%20Play_SportMed_2021.pdf>
  - Status: `[NEGATIVE]`.
- **EWMA variants.** Williams et al. 2017 and Murray et al. 2017 (BJSM
  51:749) proposed and tested EWMA acute and chronic loads. EWMA fixed the
  rolling average's equal weighting, not the ratio's causal problems.
  `[WEAK]` as an injury tool.
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC7047972>
- **Rehabilitation as description.** Nothing since 2020 validates CTL/ATL
  as a fitness or readiness measure.
  - The critics' constructive line is to treat load as **exposure** and
    **dose**, described, not as a predictor. Impellizzeri, Marcora and Coutts
    2019, "15 years on": <https://cris.unibo.it/handle/11585/671944>
  - Kalkhoven et al. 2021: separate the mechanical and psycho-physiological
    load-response pathways; current load measures are not validated against
    tissue-level loads. <https://pmc.ncbi.nlm.nih.gov/articles/PMC8329326>
- **Practitioners have independently retreated to description.**
  - Uphill Athlete: CTL is a self-referenced trend; their readiness
    predictions were "likely below 75% accurate"; they stopped predicting for
    athletes they don't know.
  - Fast Talk Labs (Episode 178) calls the "Fitness" label a conceptual error
    and proposes "accumulated training load".
    <https://www.fasttalklabs.com/fast-talk/the-good-the-bad-and-the-ugly-of-chronic-training-load-ctl>
  - Suunto's own page says CTL measures load, not fitness.
  - All `[PRACTICE-ONLY]`, but they agree.

**Net.** The research.md objections land on four things:

1. the ratio;
2. the "form" bands;
3. the labels "fitness", "fatigue" and "form";
4. per-athlete fitting and prediction.

They do not land on a smoothed trend of the athlete's own load. Coupling is a
defect only when a ratio or correlation is read as information. Two lines on
one chart are just two moving averages.

### 2.4 What platforms do (summary; detail in section 3)

| Platform | Strength handling | Validated vs marketing |
|---|---|---|
| TrainingPeaks PMC | Manual strength TSS (blog: tonnage + RPE, or RPE × 10) | CTL/ATL/TSB: `[PRACTICE-ONLY]`. No independent validation; TP's education lead calls CTL "fitness" |
| intervals.icu | Weight training defaults to HR/power/pace load. Users script sRPE in; the forum says session RPE AU run "6-10X" TSS scale | Banister-style fitness/fatigue, `[PRACTICE-ONLY]`. Users note the curve is "a graph of your aerobic state" |
| Runalyze | TRIMP base, ATL/CTL/TSB | `[PRACTICE-ONLY]` |
| Strava Fitness & Freshness | Relative Effort from HR, or from Perceived Exertion when HR is missing, so a lift can count via RPE | Banister-based per Strava's help page; Relative Effort unpublished, `[WEAK]` |
| Garmin | EPOC-based acute load; **load ratio (acute/chronic) with an "optimal" 0.8–1.4 band**; Training Status | Firstbeat white papers only. The load ratio is ACWR, `[NEGATIVE]` per section 2.3 |
| Polar Training Load Pro | **Three separate loads:** cardio (TRIMP), muscle (running power kJ), **perceived (RPE × duration)**; strain/tolerance (7/28 d) | The closest market match to this report's design. Its "cardio load status" = strain/tolerance is a ratio, `[NEGATIVE]` |
| WHOOP Strain | "Muscular load" from IMU or logged sets, added to cardiovascular strain | WHOOP's own repeatability claim only. Merging into one Strain is the composite this report refuses |
| Stryd | RSS (metabolic) + LBSS (mechanical), with RSB = 42 d − 7 d | `[PRACTICE-ONLY]`. A vendor separating metabolic and mechanical axes is a signal in its own right |

Sources:

- <https://help.trainingpeaks.com/hc/en-us/articles/204071884-Fitness-CTL>
- <https://forum.intervals.icu/t/how-to-have-tss-from-strength-workouts-calculated-by-rpe/132732>
- <https://forum.intervals.icu/t/training-load-for-strength-sessions-no-power-hr-unreliable-how-to-make-prescribed-load-count/130900>
- <https://runalyze.com/glossary>
- <https://support.strava.com/en-us/articles/15402032-how-fitness-freshness-is-calculated>
- <https://www8.garmin.com/manuals/webhelp/GUID-ED2FA973-EF10-415C-AAEC-506A6B89AE77/EN-US/GUID-AEDB0872-C5A1-4378-86D5-2239734B59E8.html>
- <https://support.polar.com/en/training-load-pro?product_id=73998>
- <https://www.polar.com/sites/default/files/static/science/white-papers/polar-training-load-pro-white-paper.pdf>
- <https://www.whoop.com/us/en/thelocker/the-research-and-development-behind-strength-trainer/>
- <https://help.stryd.com/en/articles/8118219-understanding-stryd-data-and-features>

### 2.5 Separate fatigue axes

- **Mechanical and physiological pathways are distinct.** `[MODERATE]`
  (conceptual, widely adopted)
  - Vanrenterghem et al. 2017 (Sports Med 47:2135) separate physiological
    from biomechanical load-adaptation pathways; the mechanical one "has been
    largely overlooked". <https://link.springer.com/article/10.1007/s40279-017-0714-2>
  - Kalkhoven 2021 makes this tissue-specific: injury when tissue load
    exceeds that tissue's capacity, with cumulative tissue damage nonlinear in
    load.
- **Bone damage is driven by load magnitude more than cycle count.**
  `[MODERATE]` (model-based) Edwards et al. 2009 (MSSE 41:2177): strain
  magnitude matters more than the number of cycles; added mileage raised
  modelled stress-fracture probability 4–10%.
  <https://pubmed.ncbi.nlm.nih.gov/19915501/>
  Fast running and descent therefore need their own visibility. Minutes at
  RPE do not capture them.
- **Subjective and objective markers move independently.** `[STRONG]` (Saw
  et al. 2016, research.md) This is the case against a composite and for
  per-signal display.
- **Central and peripheral perception separate.** `[MODERATE]` (differential
  RPE, above)
- **Legs are shared tissue.** Lower-body lifting and running load the same
  quads, calves and tendons.
  - Muscle damage from descent (research.md: about 40% knee-extensor loss
    after mountain ultras; 5–9 days to normalise) and from eccentric lifting
    sums in the legs. A session-RPE total does not show it.
  - No validated "leg load" index combines the two. `[NEGATIVE]` for building
    a formula.
  - Showing them side by side on a "legs" panel is `[PRACTICE-ONLY]` but
    honest.
- **Aerobic and tissue time constants differ.** Research.md's two-state
  model (aerobic: fast; tissue: slow) stands, and it bears directly on the
  display. A 6-week load line is an aerobic-ish proxy. After a gap it
  recovers before tendon and bone do. So "load trend recovered" must never
  read as "ready to ramp". The guardrails' spike cap and the
  detraining-by-what-stopped rules, not the load line, gate the return.

### 2.6 Displays that coach without false precision

Monitoring literature, all `[MODERATE]`/`[PRACTICE-ONLY]`:

- Judge an individual change against that athlete's own variation (SD,
  z-score, smallest worthwhile change).
- Visualise with as little distortion as possible.
- Design for the decision the reader makes.

Thornton et al. 2019, IJSPP 14:698: <https://www.pubmed.gov/30676144/>

What that means here:

- **"Vs your usual", not absolute.** Load AUs are self-referenced (Uphill
  Athlete; TP: CTL is not comparable across people). Show this week against
  the athlete's own recent range.
- **Ranges and bands, not point targets.**
  - 1RM test-retest CV has a median of 4.2% (range 0.5–12.1%; Grgic 2020,
    32 studies). `[STRONG]`
    <https://pmc.ncbi.nlm.nih.gov/articles/PMC7367986/>
  - An e1RM from a submax set is noisier still (rep-to-failure prediction is
    off by about 1 rep; Halperin 2022).
  - So a ±5% band is the honest minimum around an e1RM trend. A change
    inside it is "steady", not "down".
- **Counts beside every number.** "Load 1,840 AU (6 of 7 sessions rated)".
  This is the house rule, and it is also the honest uncertainty display.
- **Per-axis panels over a headline score** (Saw; the axes argument above).
- **Persistence over magnitude** for flags (research.md OSTRC finding): two
  or three consecutive sessions, which is what `v_strength_fatigue_flags`
  already does.

---

## 3. What Roche and the other coaches actually do

**Caveat on coverage:** Roche's public written views on CTL/TSS could not be
found. His Trail Runner Magazine columns are behind an Outside login (fetch
redirected to sign-in). SWAP's detailed material is on Patreon. Podcast
episodes have no searchable transcripts for this topic. Everything below is
`[PRACTICE-ONLY]`, from what was reachable.

### David and Megan Roche (SWAP, *The Happy Runner*, *Some Work, All Play*)

- **Stress, not miles.** His column "The Body Doesn't Know Miles, It Knows
  Stress" and the book's opening principle: adaptation follows total stress,
  life stress included. Training should be personalised to the athlete's
  stress, not copied from someone else's.
  <https://trailrunnermag.com/training/the-body-doesnt-know-miles-it-knows-stress.html>,
  <https://consummateathlete.com/notes-from-the-happy-runner-love-the-process-get-faster-run-longer-by-david-and-megan-roche/>
- **Feel first; HR and pace as spot checks.** Easy-run pacing:
  - easy runs float with how the athlete feels, from near marathon effort to
    barely above a walk;
  - HR and AeT are tools to calibrate perceived effort, not the primary
    guide;
  - easy pace is not a measure of fitness.
  <https://www.trailrunnermag.com/training/trail-tips-training/the-science-and-art-of-pacing-easy-runs/>
- **Wary of numbers in general.** In an interview he calls numbers "a
  slippery slope to thinking you are inadequate". In another he warns that
  putting numbers on a feeling ends as superstition. Yet he uses numbers
  sharply where they help:
  - a Leadville pace spreadsheet he finished within 26 seconds of;
  - carbohydrate targets.
  <https://thegetbetterproject.com/david-roche-ultra-runner-coach-author-ep-9/>,
  <https://5280.com/has-david-roche-cracked-the-code-or-is-he-just-another-crackpot/>
- **Consistency and frequency over volume;** strides and hill sprints
  year-round ("build strength from speed").
- **Strength.**
  - SWAP's published material leans on short, frequent routines: the
    three-minute "mountain legs", a strength cheat sheet with lunges and
    step-ups on most days.
    <https://img1.wsimg.com/blobby/go/aed1457d-022a-41ed-950c-f06374c6ea2b/SWAP%20Strength%20Work%20Cheat%20Sheet.pdf>
  - Hard strength goes on days when the endurance work is lighter
    (Trail Runner cheat sheet).
  - In an early interview he favoured bodyweight single-leg work over heavy
    squats and deadlifts for most runners, citing time and recovery.
  - By 2025 he trained with a home squat bar.
  - Read: strength as frequent, low-cost and running-specific. The evidence
    (Eihara 2022 in research.md) favours heavy loads for economy. The
    product should support both and claim neither as the single answer.
- **What this means for the product.**
  - A Roche-style athlete wants a feel-first log and a coach that reads it.
  - They do not want a numeric "fitness" judge.
  - Self-referenced, low-pressure displays fit; points-to-chase displays
    (CTL ramp targets) do not.

### Jason Koop (CTS Ultrarunning, *Training Essentials for Ultrarunning*)

- Prescribes "time at an RPE".
- Says TSS/NGP/GAP "underestimate the overall stress of downhill running".
- Keeps ATL/CTL for aggregate tracking, read only in the context of trail
  data.
- Says no vertical dose-response is established.
- Puts athlete feedback first, then the numbers.

<https://trainright.com/ultramarathon-runner-toolkit-monitoring-training/>,
<https://trainright.com/tracking-training-trail-ultramarathon-runners/>

### Uphill Athlete (Scott Johnston, Steve House)

- Use TrainingPeaks CTL/ATL/TSB **with hand-assigned strength TSS per hour:**
  - general strength 50–70;
  - max strength 80–90;
  - muscular-endurance sessions about 100.
- Say plainly the "fudge factors" are not scientifically derived.
- Treat CTL as a self-referenced trend, paired with feel notes.

<https://uphillathlete.com/trainingpeaks-metrics-ctl-tss/>

### TrainingPeaks's own strength guidance

- A tonnage + RPE conversion to TSS, entered by hand.
- Joe Friel's RPE-to-TSS estimates (about 30/60/90 TSS per hour for
  easy/moderate/hard).
- TP's season-planning article rates that accuracy low.

<https://www.trainingpeaks.com/learn/articles/estimating-training-stress-score-tss/>

### The pattern across all of them

- Serious coaches who use the PMC **hand-patch strength into it** with
  invented constants, then tell athletes to read it as a rough trend beside
  feel.
- Coaches who don't use it (Roche, Koop in practice) prescribe **time × RPE**.
  That is session-RPE in all but name.
- Nobody with credibility uses TSB bands or ACWR to make decisions for
  ultra athletes.

---

## 4. Proposed model

### 4.1 The numbers

| # | Number | Definition | Window and why | Tag |
|---|---|---|---|---|
| L1 | **Session load** | `load_au` = RPE × minutes, per session, both modalities (exists) | per session | `[MODERATE]` |
| L2 | **This week** | Σ `load_au` for the calendar week, stacked by modality, with `rated n of m` | the athlete's planning unit | `[MODERATE]` |
| L3 | **Your usual** | min–max and median of the 6 previous complete weeks' totals, **excluding this week** (uncoupled), each week shown only if ≥70% of its sessions were rated | 6 weeks ≈ one block; uncoupled per Windt and Gabbett | `[PRACTICE-ONLY]` window, `[STRONG]` reason to uncouple |
| L4 | **6-week load trend** | EWMA of daily `load_au`, time constant 42 d (identical maths to CTL) | Matches TP/Strava/Stryd so the owner's mental model carries over; τ is a smoother, not a physiological constant (Hellard, Marchal) | `[PRACTICE-ONLY]` |
| L5 | **7-day load** | EWMA, τ = 7 d (identical to ATL) | one microcycle | `[PRACTICE-ONLY]` |
| R1 | **Run volume** | weekly run minutes and km, longest run vs the spike cap's allowance, ascent and descent separately | from `activities`; the cap is the guardrail (Frandsen 2025) | `[MODERATE]` |
| R2 | **Descent dose** | weekly descent m (later: grade- and speed-weighted, research.md) vs usual | tissue axis; the repeated-bout window | `[MODERATE]` mechanism, `[PRACTICE-ONLY]` display |
| S1 | **Lower-body hard sets** | fractional working sets per lower-body muscle per week (exists) vs the maintenance floor | Pelland; maintenance 1 session/week (research.md) | `[MODERATE]` |
| S2 | **Primary-lift e1RM** | best e1RM per session from `v_e1rm`, ±5% band | 1RM CV median 4.2% | `[STRONG]` noise, `[MODERATE]` e1RM validity in 1–8 reps |
| S3 | **Benchmarks** | `v_strength_benchmarks` (rep capacity, holds, single-leg, hops) at fixed load | like with like | `[MODERATE]` |
| W1 | **Feel panel** | existing wellbeing signals, each mean with n | Saw 2016 | `[STRONG]` |
| F | **Flags** | strength fatigue flags (exists), safety (exists), gate status (exists) | persistence-based | as tagged in source |

**Missing RPE (the hard part).** An EWMA over days treats a missing day as
zero, which would break "unrated is not easy". The rule:

- **Unrated sessions never contribute zero.** For L2 and L4/L5 an unrated
  session contributes an **estimate**: its minutes × the athlete's median RPE
  for that modality over the last 28 days, or nothing if fewer than 5 rated
  sessions exist. It is drawn hatched.
- The rated count is always printed.
- If less than 70% of the window's sessions are rated, the line is drawn
  dashed and the "vs usual" comparison is withheld with the words "not enough
  rated sessions".
- This is a revision. The view `load_au` stays NULL; the estimate lives in a
  separate column, `load_au_est`, never written back. It needs a decision
  entry.

**How strength enters.**

1. Its `load_au` stacks into L2–L5 as its own colour. That is the
   systemic/whole-person axis.
2. Its stimulus shows in S1/S2/S3. That is the strength axis.
3. Its leg cost shows on the Legs panel next to R1/R2, so the two causes of
   leg fatigue sit side by side. No formula merges them.

Nothing converts sets to TSS.

**Endurance separation (AGENTS.md).** L2–L5 combine both sides only in a
cross-side rollup, never in a strength view. This is the precedent
`v_weekly_session_load` already sets, a view the EB-19 allowlist accepts. The
strength half never reads it.

### 4.2 The CTL/ATL/TSB ruling, reheard

**Steelman for showing them.**

- They are just smoothed load.
- Every serious platform the owner has used shows them, so refusing costs
  familiarity.
- A 6-week trend line is the fastest way to see "am I building, holding or
  backing off", which coaches use (Uphill, Koop).
- Coupling only corrupts ratios and correlations, not two plotted lines.
- The athlete is better served by an honest version than by reaching for
  Garmin's dishonest one (load ratio with "optimal" bands).

**Steelman for refusing them.**

- The labels "Fitness", "Fatigue" and "Form" claim physiology the maths does
  not have (Marchal 2025: the fatigue term adds nothing predictive).
- TSB bands invite decisions with no validation.
- With sparse RPE the lines mislead.
- After a gap the line recovers on the fast clock while tissue lags (the
  two-state model), so it says "ramp" at exactly the wrong time.
- A visible line becomes a target ("get CTL to 80"), which is Goodhart's law
  in a running app.

**Ruling.** Revise research.md's refusal from "do not compute" to "compute
the descriptive lines; refuse the claims".

| Item | Show? | As what | Label |
|---|---|---|---|
| CTL-equivalent (EWMA 42 d of sRPE-AU, stacked) | **Yes**, Trends and Mac | a trend line with rated-coverage shading | "6-week load" |
| ATL-equivalent (EWMA 7 d) | **Yes**, same chart, thinner | a line | "7-day load" |
| TSB number or "Form" | **No** | the gap between the lines is visible; no number, no colour zones | — |
| Any ratio (ACWR, load ratio, strain/tolerance) | **No** | — | — |
| CTL ramp-rate targets ("+5/week") | **No** as a target. The coach may describe the slope in words | — | — |
| Per-athlete Banister fit, predicted performance from load | **No** | — | — |
| Imported Garmin Training Status / load ratio | stored if the feed has it, **never displayed or given to the coach as a judgement** | — | — |

**Copy that ships with the chart, once, in plain words:** "This is how much
you've trained, smoothed. It isn't fitness, and it can't tell you you're
ready. Use it to see whether you're building, holding or backing off."

**Each existing refusal, revisited:**

- *ATL coupled to CTL.* True, and harmless for a plot. Fatal for a ratio. The
  ratio stays refused.
- *42/7 asserted, not derived.* True. Used as smoothing windows by
  convention, not as physiology, and labelled by their window rather than by
  a physiological name. Per-athlete constants are refused because they cannot
  be estimated (Hellard, Marchal).
- *Banister ill-conditioned.* Upheld and strengthened by Marchal 2025.
  No fitting.
- *hrTSS/rTSS weak.* Upheld. sRPE is the currency; HR, power and pace are
  run-side detail.
- *No composite readiness score.* Upheld (section 6.3).
- *Two-state model.* Upheld, and it constrains the display. The load trend
  never gates a return. After any gap the load chart carries the gap's band
  ("26-day gap: tendons and bone recover more slowly than this line
  suggests").

### 4.3 Strength charts

**Which lifts.**

- Chart lifts that carry `role = 'primary'` in a prescription in the last 8
  weeks. That is the coach's own statement of what the day is for, and it
  adapts to the athlete's goal without a fixed list.
- Cap at four. Choose by pattern coverage: squat-type, hinge-type,
  single-leg, calf/foot. A pressing lift is shown only if it is primary.
- Fall back to a fixed big-three only when the program has no roles.
- For a runner who mostly cares about running, lower-body patterns get the
  space.
- Evidence:
  - heavy lower-body strength is what moves running economy and time trial
    (Eihara 2022, research.md) `[STRONG]`;
  - calf/soleus and single-leg capacity is runner-specific and invisible to
    e1RM `[PRACTICE-ONLY]`, which is why `v_strength_benchmarks` exists.

**Which metric, per lift.**

- **e1RM trend** when the lift is trained in 1–8 rep sets with load: weekly
  best, a 3-point rolling median line, and a ±5% band. "Steady" inside the
  band.
- **Best set at a fixed prescription** (e.g. "3×5 @ 100 kg, RPE 7 → 7.5")
  when e1RM is noisy or the lift is kept submax for maintenance. RPE drift at
  fixed load is the cleanest fatigue read and needs no maximal effort. It is
  already a fatigue flag.
- **Benchmarks** for calf raises, holds, hops and single-leg reps.
- **Rep PRs:** shown as event markers on the e1RM line, not as their own
  chart.
- **Volume:** one weekly bar per lower-body muscle group, fractional hard
  sets, against the maintenance floor during maintenance phases and the
  target range during development. Upper body collapses to one line.

**A biceps curl.**

- Never a default chart. Its history is a tap away in exercise detail.
- It earns a chart only if the athlete pins it, for example as a goal (the
  PWA pin already upserts `goals`).
- Accessory e1RM is noisy (higher reps, outside the 1–8 window) and says
  nothing about running.

### 4.4 What the coach model gets: the decision split

**What stays deterministic (code, existing or extended).**

- Safety and precedence: red flags, pain, illness, REDs (`guardrail_safety`).
- The spike cap and the long-run allowance (`guardrail_run_baseline`).
- Novice ramp warnings, the quality-session cap, taper bands, separation
  hours: the guardrail catalogue with STRONG/MODERATE fixed and CONVENTION
  overridable in bounds.
- Exit gates (counts and measured changes).
- Strength fatigue flags; the detraining band by gap length.
- **New: progression arithmetic.** Given the last session at a prescription
  (load, reps achieved, RPE if rated), compute the next session's candidate
  loads from a closed table:
  - all reps hit at ≤ target RPE → +2.5% (lower body) or +1.25% (upper);
  - hit at target → hold;
  - missed the rep floor or ≥1 RPE over target twice → −5% (or flag);
  - unrated → hold (never infer easy).
  The table is `[PRACTICE-ONLY]` (double progression and RPE
  autoregulation). It is a catalogue row with CONVENTION bounds the athlete
  can see.
- **New: allowed-action list.** For any proposal kind, the engine returns
  the actions the rules permit, with the rule ids that bound them. For
  example: `{deload: volume −30..−50%, intensity held}`; `{long run: ≤ 2:56}`;
  `{squat next: 100 or 102.5 kg}`.

**What the model does.**

- Chooses among allowed actions using what code cannot weigh: the athlete's
  stated life context, preferences, coach_memory, the goal hierarchy, what
  the coach's screenshot says.
- Explains its choice, citing evidence item ids.
- Asks a question when the state document says "unknown".
- Drafts programs (existing `upsert_program` / `update_planned_workout`,
  guardrail review on write).

The model never invents a number outside the allowed range. A proposal
outside it is refused by the existing check seam (`checkGuardrails` in
`mcp-server/lib/adaptation.ts`).

### 4.5 The state document

A compact, versioned block the server builds each turn. Add a structured
section to `coach/context.ts`; don't replace its prose. Fixed field order,
units in field names, counts beside means, `unknown` spelled out. Draft
(about 1.5 KB):

```
STATE v1 as_of=2026-12-07 tz=America/Denver
season: goal=100k_trail(2027-06-14, A) | lead=running | phase=build wk3/6 (since 2026-11-16) | strength=maintenance
safety: red_flags=0 | pain_open=[knee_L 2/10 since 12-05, morning_after=better] | illness=none_reported
load_week: total_au=1840 (rated 6/7, est 1) run_au=1320 lift_au=520 | usual_6wk: min=1500 med=1780 max=2100 (weeks_used=6)
load_trend: au42=255/d slope_4wk=+4%/wk | au7=262/d | coverage_42d=81%
run: week_min=410 km=58 longest=2:40 (cap_next=2:56) ascent_m=1900 descent_m=1950 usual_descent=1400..2300
legs: lower_hard_sets quads=6 glutes=7 calves=4 hams=3 (floor 2/muscle) | descent_vs_usual=inside
strength: back_squat e1rm=142kg (band 135-149, 4wk_ago 140, steady n=5) | rdl e1rm=150kg steady n=4 | split_squat reps@24kg=12 (baseline 10, improved) | calf_raise_sl reps@BW=22 (baseline 18)
flags: strength=[none] | gates: build->specific 2/4 pass (long_run_reached pending, no_reported_pain blocking)
feel_14d: energy=3.4/5 n=11 | soreness=2.1/5 n=11 | sleep_h=7.1 n=13 | rhr=+2bpm vs 28d n=13
gaps: run_last=2026-12-06 lift_last=2026-12-04 | none>7d in 42d
adaptations: active=[deload_lift 12-01..12-07 volume -40%] pending=[]
allowed_today: run=[easy 45-60min | skip] lift=[maintenance: squat 3x5 @100-102.5kg RPE<=7 | skip]
unknown: hrv (no feed), rpe for 12-03 run
```

**Windows and why:**

- 7 d / this week: the decision unit.
- 14 d for feel: enough check-ins to carry n ≥ 7.
- 28 d for RHR/HRV baselines (research.md: at least 4 weeks).
- 6 weeks for "usual": one block.
- 42 d EWMA: the trend.

Strength compares at 4 weeks (`v_trend_digest` already does).

### 4.6 Reproducibility

1. **Same inputs → same candidates.** The engine output is a pure function of
   the state; the shared vectors (`vectors/server/guardrails.json`) already
   pin this.
2. **Hash the inputs.** Store `state_doc_sha256`, `state_version`,
   `prompt_version`, `model_id` and `allowed_actions` on every
   `adaptation_proposals` row, beside the frozen evidence it already carries.
   `mutation_args_hash` (20261207070000) is the precedent.
3. **Temperature 0 for proposal turns.** Note that it reduces variance but
   does not guarantee determinism (clinical-LLM studies found accuracy
   unchanged at temperature 0, and variability persists).
   <https://arxiv.org/pdf/2512.22966>
   Repeated-generation studies found high semantic consistency, but
   **quantitative details, especially intensity, varied** across 20 runs
   (Lee 2026). <https://arxiv.org/abs/2604.11287>
   That is exactly why numbers come from the engine, not the model.
4. **Closed vocabularies.** Proposal kinds and change shapes are already
   closed (`adaptation_proposals` validators). Rationale must cite evidence
   item ids.
5. **Outcome feedback.**
   - Each confirmed adaptation gets a `check_back_on` date. That is the
     coach_observations pattern.
   - A server job evaluates a fixed outcome set at that date: e1RM
     band-relative change, rep floor hit, RPE at fixed load, pain trend,
     long-run completion, feel means with n.
   - It writes `outcome` as a frozen snapshot.
   - The next state document includes the last 3 outcomes.
   - The engine does not learn from outcomes automatically (n = 1 athlete,
     too few events). The coach reads them, and a human revises catalogue
     defaults through a decision entry.

**Evidence for this split.**

- A 2026 systematic review of 52 reports on LLM-generated exercise
  prescription (Wu et al., JSSM 25:1078) found:
  - plans often omitted dose and progression;
  - safety was inconsistent;
  - reproducibility was limited (one study: 100% unique outputs);
  - the evidence "does not support replacing qualified coaches";
  - expert-reviewed, hybrid workflows did best.
  `[MODERATE]` <https://pmc.ncbi.nlm.nih.gov/articles/PMC13826523>
- LLMs asked to emulate a clinical rule set reached 32–71% agreement
  (reasoning models up to 82%). The authors keep human-reviewed rules
  (Sivasothy 2026). `[MODERATE]`
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC12824032/>
- Systems that pair deterministic rule encoding and safety guardrails with
  natural-language justification are the emerging design (AnemiaCare HD,
  Frontiers in AI 2025). `[WEAK]`: simulated cases only.
  <https://public-pages-files-2025.frontiersin.org/journals/artificial-intelligence/articles/10.3389/frai.2025.1728320/pdf>
- A fine-tuned Gemini (PH-LLM, Nature Medicine 2025) matched experts on
  fitness case studies, from **aggregated daily numerical summaries**.
  `[MODERATE]` It supports feeding the model a compact numeric state rather
  than raw streams. <https://doi.org/10.1038/s41591-025-03888-0>

---

## 5. How it looks

House rules hold: no composite, counts beside means, no ratio, missing data
spelled out. Mock-ups are text; numbers are illustrative.

### 5.1 Today (iPhone glance, about 10 seconds)

```
┌─────────────────────────────────────────┐
│ On plan. One thing to watch: left knee. │  ← rule-built sentence, not a score
│ Build · week 3 of 6 · 100k in 27 weeks  │
├─────────────────────────────────────────┤
│ TODAY   Easy run 45–60 min   ·  Lift: — │
│         (squat day moved to Thu)        │
├─────────────────────────────────────────┤
│ Load this week   1,840  ▕████████▏      │
│   usual 1,500–2,100 · 6 of 7 rated      │
│ Long run  2:40   next allowed ≤ 2:56    │
│ Squat     142 kg  steady (±5%)          │
│ Feel      energy 3.4 · sore 2.1 (n=11)  │
│ ⚠ Knee L 2/10 since Fri · better AM     │
└─────────────────────────────────────────┘
```

The headline sentence comes from a fixed precedence list, the same order as
guardrail precedence:

1. open red flag → "Stop: see …";
2. pain or illness → "Hold: …";
3. a pending proposal → "Decision waiting: …";
4. a gate passed → "Ready to move to …";
5. otherwise "On plan."

It is a pointer to a line below, never a grade.

### 5.2 Week (iPhone)

```
Week of Dec 1                 Build wk 3/6
Mon  Lift  maint. 38m  RPE 6   228 AU
Tue  Run   easy   62m  RPE 3   186 AU
Wed  Run   hills  70m  RPE 7   490 AU   ↓620 m
Thu  Lift  38m   (unrated)    ~210 AU est
Fri  Run   easy   55m  RPE 3   165 AU
Sat  Run   long  160m  RPE 5   800 AU   ↓1,330 m
Sun  —
──────────────────────────────────────────
Total 1,870 AU (5 rated · 1 est)  usual 1,500–2,100
Run 410 min · 58 km · ↑1,900 ↓1,950 m
Legs: quads 6 · glutes 7 · calves 4 · hams 3 hard sets
Planned 6 · done 6   (two counts, never a %)
```

### 5.3 Trends (iPhone: four stacked cards; Mac: one dashboard)

1. **Load:** 26 weeks.
   - Stacked weekly bars (run, lift, other), with a "usual" band behind them.
   - A 6-week load line and a 7-day load line on top.
   - Hatched where estimated; dashed where coverage < 70%.
   - Gap bands annotated.
   - No TSB, no zones.
2. **Running:** weekly minutes, longest run (with the cap envelope), and
   descent per week against its usual range.
3. **Strength:** up to four primary-lift panels (e1RM points, rolling
   median, ±5% band, rep-PR markers); benchmark sparklines; lower-body hard
   sets per muscle against the floor.
4. **Feel:** each signal its own sparkline with n per point; Garmin RHR/HRV
   against a 28-day baseline band; check-in tags as counts.

**Mac.** The same four in one 2×2 grid at desk scale, plus:

- the season timeline above them, with blocks and their lead, phases, and
  transitions with reasons;
- hover on any point for the sessions behind it;
- an optional "classic view" that relabels the two load lines with their
  TrainingPeaks names, for the owner's familiarity. The lines are the same
  and still have no TSB.

---

## 6. Open questions

1. **Estimating unrated load.** The `load_au_est` rule needs a decision
   entry. If it is refused, the trend lines must be drawn only over windows
   with ≥70% rating coverage, which on current habits may mean "often
   withheld".
2. **Lift RPE timing.** `session_rpe_updated_at` may be hours late for
   lifts, and late ratings drop (differential-RPE timing data). Should the
   app prompt for lift session RPE at Finish, and store `rpe_recorded_at`
   minus `ended_at` as a validity column?
3. **Differential RPE.** Should a run ask legs and breathing separately
   (two taps)? It would give the Legs axis a perceptual input. `[MODERATE]`
   validity; it costs attention.
4. **Descent dose weighting.** The grade- and speed-weighted eccentric dose
   from research.md is still unbuilt. Until it lands, raw descent metres
   stand in, with the label saying so.
5. **The progression table's constants** (+2.5%/+1.25%, −5%) are
   `[PRACTICE-ONLY]` defaults. They need athlete-visible CONVENTION rows,
   and the owner's coach should confirm or replace them.
6. **Outcome evaluation.** Which fixed outcome set per proposal kind, and
   whether a "did it work" line is shown to the athlete or only to the
   coach.
7. **Roche/SWAP primary sources** behind the Outside login and Patreon were
   not read. If the owner has access, the SWAP Patreon's strength and
   training-load posts should be checked before quoting SWAP practice in the
   product.
8. **Endurance separation.** Confirm the cross-side load EWMA belongs in the
   same allowlisted rollup layer as `v_weekly_session_load` (EB-19), not in
   a strength view.

---

## 7. Running intensity: power, pace, heart rate and zones

Added at the owner's request ("also running power, pace, estimated zones,
etc."). Same method: wide net, then drill.

### 7.0 What the app has now

- `gr_critical_speed`: CS and D′ from two trials (about 3 and 9–12 min) on
  the distance-time model.
- `gr_lthr`: the last 20 minutes of a 30-minute trial.
- `gr_zones`: five zones as fixed fractions:
  - HR: of LTHR (85/90/95/100%);
  - speed: of CS (80/88/95/102%);
  - power: of CP (80/90/100/115%), **refusing efforts from more than one
    power source**.
- Spec §10:
  - LT1 is an estimate from a drift test, or set by hand;
  - zones are recalculated every 6–8 weeks, at a phase boundary, after a
    14+ day gap, or when repeated runs disagree, and never from one run;
  - grade-adjusted views are descriptive only;
  - heat and hills are prescribed by HR or RPE.

The findings below mostly **confirm** this design and add three things:

1. an explicit aerobic-threshold anchor;
2. CS estimated from ordinary training as a labelled lower bound;
3. per-session anchor rules.

### 7.1 Evidence

**Which anchors are physiologically meaningful.**

- Jamnick et al. 2020 (Sports Med 50:1729) reviewed every common
  prescription method against the moderate, heavy and severe domains.
  - Fixed percentages of maximal anchors (%HRmax, %VO2max, %peak power)
    "have little merit".
  - **Only critical power and critical speed** have meaningful support for
    the heavy/severe boundary.
  `[STRONG]` <https://pubmed.ncbi.nlm.nih.gov/32729096/>
- The heavy/severe boundary is CS/CP. The moderate/heavy boundary is the
  first threshold (LT1/VT1, "AeT").
- Seiler's 3-zone model maps onto these two thresholds. It is the model
  research uses to describe intensity distribution.
  `[STRONG]` as a descriptive framework.
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC4621419/>

**Critical speed.**

- CS from 2–15 min efforts on the distance-time line is the standard.
  - Galbraith et al.: 3, 7 and 12 min track trials are reliable.
  - Triska et al. 2017: reliability improved after a familiarisation trial.
  - Different protocol durations (12/7/3 versus 10/5/2 min) give different
    CS and D′. So the protocol must be recorded with the estimate.
  `[STRONG]` method, `[MODERATE]` field precision.
  <https://kar.kent.ac.uk/29227>,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC11933073/>
- **From ordinary training data.** Smyth and Muniz-Pumares 2020 (MSSE
  52:2637), more than 25,000 runners:
  - CS from the fastest 400, 800 and 5000 m segments found in logged training
    predicted marathon time with about 7.7% error;
  - faster runners raced closer to CS (about 93%), slower runners at about
    79%.
  `[MODERATE]` <https://pmc.ncbi.nlm.nih.gov/articles/PMC7664951>
  A 2022 poster from the same group: CS from six weeks of habitual training
  was within the range of time-trial CS, and 7–9% below an unsupervised
  3-minute all-out test. `[WEAK]` (conference abstract).
  <https://www.physoc.org/?p=103384>
- **Reading.** Training-derived CS is a **lower bound** unless the bests were
  true maximal efforts. Show it as an estimate with its basis, never silently
  as "your CS".

**Running power.**

- **Stryd** is the most-studied device:
  - power tracks VO2 (R² 0.82) and external mechanical power (R² 0.88);
  - it **underestimates absolute power** (Imbach et al. 2020).
  `[MODERATE]` <https://pmc.ncbi.nlm.nih.gov/articles/PMC7404478/>
- Multi-device comparisons favour Stryd's repeatability over Garmin, Polar
  and RunScribe. The Garmin and Polar models tested were older.
- **Garmin native (wrist) power** has no independent validation. `[WEAK]`
  - Informal comparisons read it well above Stryd (DC Rainmaker:
    100–150 W higher).
  - Garmin includes wind by default.
  <https://dcrainmaker.com/2017/10/garmin-running-power.html>,
  <https://the5krunner.com/2026/10/25/garmin-running-power-guide/>
- **On trails** (Berzosa et al. 2024, Sensors 24:3570):
  - each brand agreed with its own second unit;
  - Stryd and Garmin **disagreed, especially uphill power**;
  - Stryd's own trail power CV was about 13% uphill and downhill.
  `[MODERATE]` <https://www.mdpi.com/1424-8220/24/11/3570>
- Conclusions:
  - the existing "never mix power sources" rule is right;
  - power is useful **within one device**, mainly as an uphill governor;
  - power is **not** an eccentric or descent dose (Stryd's own split into
    RSS + LBSS, section 2.1, concedes this).

**Grade-adjusted pace.**

- Minetti et al. 2002: the energy cost of running from −45% to +45% grade,
  10 subjects, on a treadmill. Uphill predictions match uphill racing; on
  steep downhills the predicted speeds far exceed what racers reach. `[WEAK]`
  as a trail pace model.
  <https://iris.unibs.it/retrieve/ddc633e4-3c03-4e2e-e053-3705fe0a4c80/Minetti%20JAP%202002.pdf>
- Strava's later GAP is fitted to HR from about 6M runs. It gives more credit
  to downhill than the energy-cost model. `[PRACTICE-ONLY]` (an engineering
  blog and a patent).
  <https://medium.com/strava-engineering/an-improved-gap-model-8b07ae8886c3>
- Both models depend on elevation quality, and neither sees technicality or
  eccentric damage. Keep GAP descriptive, as the spec already does.

**Heart rate anchors.**

- **LTHR from a 30-minute time trial** (Friel). `[PRACTICE-ONLY]`, workable.
  It sits near, not at, CS-pace HR. Keep it as the HR anchor for the upper
  zones.
- **Aerobic threshold (AeT/LT1).**
  - **DFA-α1 = 0.75** from beat-to-beat RR intervals: in recreational runners,
    ICC 0.96 for HR at the gas-exchange VT1 (Rogers et al. 2021).
  - Validity is questioned in elites.
  - It needs a **chest strap with clean RR data** (Polar H10 validated by the
    same group). Optical wrist HR does not qualify.
  `[MODERATE]` <https://pmc.ncbi.nlm.nih.gov/articles/PMC7845545>,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC8875480>
  The repo's FIT pipeline already keeps the `hrv` RR message (research.md),
  so this is computable when the athlete wears a strap.
- **The Uphill Athlete HR drift test.**
  - Run about an hour at steady pace. Under 5% Pa:Hr drift means the starting
    HR was below AeT.
  - Zone 2 = AeT − 10% to AeT.
  - "Aerobic deficiency" is a large AeT–LT gap.
  - No published validation of the cutoffs. `[PRACTICE-ONLY]`
  <https://www.uphillathlete.com/aerobic-anaerobic-threshold-self-assessment/>
- **MAF (180 − age)**: no study validating it against measured VT1 or LT1
  was found. Maffetone's own forum calls it a ballpark of LT1. `[WEAK]`
  Acceptable only as a day-one default, shown as a formula and replaced by
  any measured anchor.
- **Decoupling (Pa:Hr, Pw:Hr) as durability.**
  - Maunder et al. 2021 define durability as when and how much physiology
    deteriorates in prolonged work.
  - In more than 80,000 marathoners, low HR-to-speed decoupling went with
    better performance.
  - But drift is confounded by heat and dehydration, and its link to measured
    durability is still being tested.
  - Friel's "<5%" is a heuristic.
  `[MODERATE]` as a trend on repeated flat fixture runs, `[WEAK]` as a
  single-run grade.
  <https://link.springer.com/article/10.1007/s40279-022-01680-5>,
  <https://www.ncbi.nlm.nih.gov/pmc/articles/PMC12034733/>
- **HR versus RPE in ultras.**
  - At UTMB, HR fell across the second half while RPE rose. `[MODERATE]`
    (observational) <https://pmc.ncbi.nlm.nih.gov/articles/PMC4687124>
  - Marathon data argue against pacing by HR zones.
    <https://pmc.ncbi.nlm.nih.gov/articles/PMC9566186>
  - Koop: heat, altitude, caffeine and dehydration move HR at a given effort;
    RPE holds. `[PRACTICE-ONLY]`
    <https://trainright.com/heart-rate-not-good-training-tool-ultrarunning/>

### 7.2 Recommendations: keep, change, add

**The zone model.**

- **One canonical engine scale: three domains**, stored on every run as
  seconds in each:
  - **moderate:** below AeT;
  - **heavy:** AeT to CS;
  - **severe:** above CS.
- This is the scale the evidence supports (Jamnick, Seiler). It is what
  intensity-distribution and quality-cap rules should count.
- **The athlete-facing 5 zones stay** as subdivisions for watch delivery and
  familiarity. Z1–Z2 sit inside moderate, Z3 is heavy, and Z4–Z5 straddle CS.
- **Change:** today's five zones are fractions of LTHR or CS only. Add the AeT
  anchor so the Z2/Z3 boundary is the athlete's AeT when known, instead of
  85% of LTHR. The AeT–LT gap varies between athletes and changes with
  training (Uphill Athlete), so a fixed fraction misplaces "easy" for exactly
  the base-building athlete. Until an AeT exists, 85% of LTHR stays the
  default, labelled "estimated".

**How each anchor is obtained, in order of preference.**

| Anchor | Best | Acceptable | Default (labelled) |
|---|---|---|---|
| CS / D′ | 2–3 trials of 3–12 min (track or flat), protocol recorded | **auto: best efforts in training** at ≥3 durations in the 2–15 min window within 8 weeks (Smyth 2020), shown as a lower bound | recent race + second effort (spec) |
| AeT HR | lab VT1/LT1 | DFA-α1 0.75 from a chest-strap run with RR data; Uphill drift test (<5%) | 85% LTHR, or MAF formula on day one only |
| LTHR | 30-min TT (last 20 min) | HR at CS-like efforts from races of 30–60 min | none: no upper HR zones until one exists |
| CP (power) | per device, from that device's 3–12 min efforts | auto from that device's bests | never converted between devices |

**Auto-updating, with confidence.**

- Every night the server recomputes **candidate** anchors from the last 8
  weeks of FIT data:
  - CS from best efforts;
  - AeT from any strap-RR steady run (DFA-α1) or any qualifying drift run;
  - LTHR from race-like efforts.
- A candidate becomes a **proposal**, never a silent change, when:
  1. it differs from the current anchor by more than the method's noise
     (CS about 2–3%, HR about 3 bpm: `[PRACTICE-ONLY]` thresholds needing a
     decision entry); and
  2. ≥2 independent runs support it (the spec's "never from one run").
- This reuses the spec's propose-confirm-override pattern and its 6–8 week,
  phase-boundary and gap triggers.
- **Show uncertainty** as the anchor's basis line: "CS 4:05/km (estimated
  from 3 training bests, may be conservative; last tested Sep 12)". Zone
  boundaries are drawn as soft edges (±the noise band), not hairlines.
- An anchor older than 12 weeks or across a 14+ day gap is shown as "stale".

**Which anchor for which session** (prescription rules, `[PRACTICE-ONLY]`
unless tagged).

| Session | Primary target | Secondary / ceiling | Why |
|---|---|---|---|
| Easy / recovery | **RPE 2–3** | HR ceiling = AeT | Roche/Koop practice; HR drifts with heat; AeT is the real boundary `[MODERATE]` |
| Long road run | RPE | HR ceiling AeT; pace descriptive | as above |
| Long trail / ultra sim | **RPE** + time | power ceiling on climbs (one device); HR as a drift check | UTMB HR/RPE divergence; trail power disagreement |
| Threshold / tempo (half marathon) | **pace from CS** on flat; power on hills | HR as a check | CS is the evidence-backed boundary `[STRONG]` |
| VO2 / 5K intervals | **pace from CS + D′** (track) | RPE | severe domain is CS + D′ maths `[STRONG]` |
| Hill repeats | power (one device) or RPE | — | pace meaningless on grade |
| Races | RPE + fuelling plan; pace guide on road only | HR as a ceiling in the first third | spec: predicted times are labelled estimates |
| Heat / altitude days | RPE + HR ceiling | — | spec §10 |

The spec's "one target type per workout" stays. Secondary anchors appear as
alerts or notes, not as second targets.

### 7.3 One intensity scale across running and lifting

There is no physiological domain model for lifting. Moderate, heavy and
severe are aerobic constructs. So the shared scale across modalities is the
one both already use: **RPE (CR-10)**.

- **Per session:** session RPE → `load_au`, the stacked load chart (section 4).
- **Per set (lifting):** RPE/RIR, optional, nulls permanent.
- **Per run:** domain seconds (moderate, heavy, severe) are the run-side
  detail beside session RPE.
- **On the load chart:** each week's run bar can be split by domain time
  (moderate, heavy, severe). The lift bar stays one colour, with hard sets
  shown on the strength axis. That answers "how hard was the running" and
  "how much lifting" on one screen without pretending the units are the same.
- **For the coach model:** add to the state document
  `run_domains_7d: moderate=…min heavy=…min severe=…min` and
  `anchors: cs=… (method, date, conf) aet_hr=… (method, date) lthr=… cp[stryd]=…`.
  Allowed intensity targets in `allowed_today` are always resolved from
  these anchors by code, never typed by the model.

### 7.4 Open questions (intensity)

1. Does the owner run with a chest strap often enough for DFA-α1 AeT? If not,
   the drift test is the practical AeT path.
2. Is the owner's power from Stryd or Garmin native (research.md open
   question 2)? If Garmin native, treat power as descriptive only until
   repeated-run consistency is checked on his own data.
3. Noise thresholds for proposing an anchor change (CS 2–3%, HR 3 bpm) are
   placeholders. A within-athlete repeat test would set them properly.
4. Should Z2/Z3 delivery to Garmin switch to the AeT boundary immediately on
   confirmation, or only at the next block, to avoid mid-block target shifts?

---

## Appendix: Sources surveyed

### The wide net

| Source type | Specific sources | What it offers here |
|---|---|---|
| Coaches: endurance | **Roche/SWAP** (Trail Runner columns, *Happy Runner*, podcast, cheat sheet); **Koop/CTS** (TrainRight, KoopCast); **Uphill Athlete** (Johnston/House); Magness; Fitzgerald (80/20); Hutchinson (Sweat Science); Bearden (Science of Ultra); Fast Talk Labs | How load is actually used and labelled; strength-for-runners practice |
| Coaches: strength | Stronger by Science, RP/Israetel, Barbell Medicine, Kinetic Revolution | e1RM/RPE tracking practice, volume landmarks |
| Platforms | **TrainingPeaks**, **intervals.icu** (docs and forum), Runalyze, **Garmin**, **Polar**, **WHOOP**, **Stryd**, Strava, Final Surge | How strength enters load; what is shown; what is claimed |
| Primary literature | Foster 2001; Day/McGuigan/Sweet 2004; Haddad 2017; Scott 2016; Halperin 2022; Grgic 2020; Pelland; Hellard 2006; Busso 1990/2003; Clarke and Skiba 2013; Imbach 2022; **Marchal 2025**; Lolli 2019; Windt and Gabbett 2019; Impellizzeri 2019/2020/2021; Murray/Williams 2017; Hickson 1980; Wilson 2012; Schumann 2022; Doma 2017; Vanrenterghem 2017; Kalkhoven 2021; Edwards 2009; Thornton 2019; differential RPE (McLaren) | Validity, the model critiques, interference, separate axes, display |
| Running intensity (section 7) | Jamnick 2020; Seiler 3-zone; Galbraith/Triska CS protocols; Smyth and Muniz-Pumares 2020; Imbach 2020 (Stryd); Berzosa 2024 (Stryd vs Garmin, trail); Minetti 2002; Strava GAP engineering posts; Rogers 2021 and Gronwald (DFA-α1); Maunder 2021 durability; UTMB HR/RPE; Uphill Athlete drift test; MAF; DC Rainmaker and the5krunner (Garmin power) | Which anchors are real; how to estimate them from training; device agreement |
| AI / decision support | Wu 2026 systematic review (JSSM); Lee 2026 repeated generation; PH-LLM (Nature Med 2025); Sivasothy 2026; AnemiaCare HD (Frontiers AI 2025); temperature-0 clinical study | Reproducibility; the rules-plus-LLM split |
| Forums | intervals.icu forum, TrainerRoad and Slowtwitch threads, r/AdvancedRunning, LetsRun | Real use: hand-patched strength TSS; "the curve is your aerobic state" |

### Where the pass drilled, and why

1. **The fitness-fatigue statistical literature** (Hellard, Marchal 2025,
   Busso, Clarke and Skiba). It decides the CTL/ATL ruling. Marchal 2025 is
   the newest and most direct test.
2. **The session-RPE validity literature** (Foster, Haddad, Day, McGuigan,
   Scott, differential RPE). It decides the shared currency.
3. **The ACWR critique and replies** (Lolli, Windt and Gabbett, Impellizzeri
   2020/2021). It decides ratio versus lines.
4. **The load-pathway frameworks** (Vanrenterghem, Kalkhoven, Edwards). They
   decide one number versus axes.
5. **Platform documentation** (Polar, Stryd, WHOOP, Garmin, TP, intervals,
   Strava). It shows what is shipped and claimed. Polar and Stryd show the
   market itself splitting axes.
6. **Coaches who publish their method** (Uphill Athlete, Koop, Roche). Uphill
   and Koop publish their load practice openly. Roche was the owner's named
   reference; his material was the thinnest reachable.
7. **Strength noise and dose** (Grgic, Halperin, Pelland). They set the e1RM
   band and the hard-set axis.
8. **LLM prescription and decision support** (Wu 2026 review, Lee 2026,
   Sivasothy, PH-LLM). They decide the model/code split.

9. **Running intensity anchors.** Jamnick 2020 decides which anchors are
   valid. Smyth 2020 decides whether CS can come from training. Berzosa 2024
   and Imbach 2020 decide the power rules. Rogers 2021 decides DFA-α1 for AeT.

**Not drilled, and why:**

- Magness, Fitzgerald, Hutchinson, Bearden, Kinetic Revolution, RP and
  Barbell Medicine. A search for SBS's own tracking guidance returned only
  third-party app pages. These are commentators on the same primary
  literature drilled above, so they were deprioritised behind it.
- Reddit and LetsRun. Search did not surface on-topic threads, and the
  intervals.icu forum supplied the same practitioner signal with more
  specificity.
