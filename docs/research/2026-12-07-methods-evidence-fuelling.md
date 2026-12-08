# Methods, evidence policy and lightweight fuelling

Research pass, 2026-12-07. Scope: the coaching methodologies the athlete
follows or will be told about, who produces the best research in each area
that matters to an ultra + half + 5k athlete with strength first-class, an
evidence-and-anecdote policy for a deterministic guardrails engine plus an LLM
coach that proposes, and the minimum fuelling and protein capture worth
building. Training-load metrics (CTL/ATL/TSB, sRPE), at-a-glance displays,
strength charts and LLM decision inputs are covered by a separate pass and are
not repeated here.

Inputs read first: [`../endurance-research.md`](../endurance-research.md) (tag
definitions, refusals list) and
[`../superpowers/specs/2026-12-06-adaptive-training-design.md`](../superpowers/specs/2026-12-06-adaptive-training-design.md)
(sections 2, 7, 12). Method: a wide survey of books, coaching companies,
research groups, position stands and communities (appendix A), then drilling
into the richest 9 sources. Every claim carries a tag:

- `[STRONG]` replicated, meta-analytic, or a consensus statement.
- `[MODERATE]` supported but limited (small n, single site, extrapolated).
- `[WEAK]` studied, but mixed, criticised or contested.
- `[NEGATIVE]` the evidence supports not doing it, or contradicts the claim.
- `[PRACTICE-ONLY]` common coaching practice that has **not been studied** (or
  not in this population). Maps to the repo's `[CONVENTION]` (section 4).

Where a figure comes from a secondary summary rather than the paper, it says
so. Nothing here is medical advice; the app screens and refers, it does not
diagnose.

---

## 1. Bottom line

1. **The methodologies agree on the part that is best supported and disagree
   on the parts that are not.** "Most running easy" `[STRONG]` and "lift heavy
   as a runner" `[STRONG]` are shared ground. The distinctive branded
   mechanisms (Uphill Athlete's aerobic deficiency syndrome and 10% AeT–AnT
   gap, Evoke's "muscular endurance before VO2max", Starrett's positional
   faults, Attia's zone 2 for mitochondria) are `[PRACTICE-ONLY]` or `[WEAK]`,
   and one of them, gating all intensity behind the 10% gap, has evidence
   against it for a low-volume athlete `[WEAK→NEGATIVE as a hard gate]`.
   The engine should encode the shared ground and offer the branded mechanisms
   as labelled, overridable options, never as gates.
2. **Strength belongs in the plan on evidence, not as decoration.** Heavy
   strength training improves running economy (Llanos-Lagos 2024, Blagrove
   2018, Rønnestad 2014) `[STRONG]`; the performance effect is real but rests
   on very-low-to-moderate certainty evidence `[MODERATE]`; the injury
   prevention claim for distance runners specifically stays `[WEAK]` (the
   repo's refusal holds).
3. **Ultra performance is limited late-race by muscle damage and durability,
   not aerobic ceiling** `[MODERATE]` (Tiller & Millet 2024 opinion; Jones
   2024 "fourth dimension"). This is the honest scientific core of the Evoke
   / Uphill Athlete ME emphasis, and it supports eccentric/descent work and
   heavy strength more than it supports any specific ME protocol.
4. **Fuelling is where the evidence is best and the app's capture should be
   smallest.** 60 g/h single-source and up to 90 g/h glucose:fructose are
   `[STRONG]`; 120 g/h raises exogenous oxidation `[MODERATE]` with thin
   performance data `[WEAK]`; gut training reduces GI symptoms and
   malabsorption in about two weeks `[MODERATE]`. The useful minimum is **one
   number per long run (carbs taken, grams) and one optional GI-symptom tap**.
   Duration comes from the activity, so g/h is a view.
5. **Protein: show a target, do not track intake.** ~1.6 g/kg/day captures the
   resistance-training benefit `[STRONG]`; endurance athletes may need ~1.8
   `[MODERATE]`; masters athletes need larger per-meal doses (~0.4 g/kg)
   `[MODERATE]`. A weekly "mostly hit / not really" tap is the most the app
   should collect, and only on opt-in.
6. **Refuse:** calorie counting, macro logging, energy-availability
   calculation, REDs severity stratification, fixed ml/h drinking schedules,
   sodium dosing sold as hyponatremia or cramp prevention, LCHF/keto as a
   performance strategy, and body-composition targets.
7. **Evidence policy:** keep the repo's four authority levels, add
   `PRACTICE-ONLY` as the athlete-facing name for `CONVENTION`, split "never
   studied" from "studied and contested", and add a fifth source of authority
   the repo lacks: **the athlete's own logged response** (personal N-of-1),
   which may tune a CONVENTION default but never override STRONG, MODERATE or
   NEGATIVE rows.

---

## 2. Methodologies compared

### 2.1 Table

| | Core principle | Strength and mobility | Periodization | What it measures | Evidence vs experience |
|---|---|---|---|---|---|
| **Uphill Athlete** (*Training for the New Alpinism*, 2014; *Training for the Uphill Athlete*, 2019; House, Johnston, Jornet) | Build the aerobic base first; diagnose "aerobic deficiency" from the AeT–AnT gap; add intensity only once the gap is ≤10% | General strength first, then **muscular endurance (ME)**: loaded steep uphill hiking (5–10% BW to start, 10–30% for fit climbers) or gym circuits, 6–10 sessions over 6–8 weeks | Transition → base (long) → specific → taper; ME in late base and specific | HR drift test for AeT (<5% drift = below AeT), 30–60 min TT for AnT, "same route, faster at same HR" | Principles from Verkhoshansky and "thousands of athletes"; no studies cited for the 10% test or ME doses `[PRACTICE-ONLY]` |
| **Evoke Endurance** (Scott Johnston's coaching collective after leaving Uphill Athlete; coaches Tom Evans, Ruth Croft) | Fatigue resistance is the ultra limiter, so **ME before VO2max**; "we never do any VO2max training" | Weighted steep hiking (10–30% grades, ~5% BW beginners, 12–15% elites), tire drags, stair machine, downhill repeats | Elites: ME early and year-round; most athletes: ME in the last 10–16 weeks | CTL and ramp rate in TrainingPeaks; repeated hill "cairn" test | Durability as a determinant `[MODERATE]`; the protocol and "no VO2max" `[PRACTICE-ONLY]`, two champions are not evidence |
| **Supple Leopard** (Kelly Starrett) | Good positions in daily life and lifting; mobility work to restore range | Mobility "WODs", soft-tissue work, bracing and midline | Not a training periodization | Position checks, range tests | Positional-fault theory of pain `[WEAK]`; stretching for injury prevention `[NEGATIVE]`; foam rolling as warm-up small `[MODERATE]` |
| **Peter Attia** (*Outlive*, 2023) | Train for the "centenarian decathlon": zone 2 base, high VO2max, strength and stability | Heavy strength, grip, stability and carry work | Year-round, longevity frame, not race-driven | VO2max, zone 2 by lactate, strength tests | VO2max–mortality association `[STRONG]` (observational); zone 2 as uniquely best for mitochondria `[WEAK]` |
| **SWAP** (David and Megan Roche) | Mostly easy, intervals run slower than athletes want, strides, joy and long-term development; high carbohydrate fuelling | Strength present, not a core brand claim (not drilled) | Long-term development, race-specific blocks | Not formalised in what was read | Aerobic principles `[STRONG]`; 75–90 g/h on every long run `[PRACTICE-ONLY]` |
| **CTS / Jason Koop** (*Training Essentials for Ultrarunning*) | Least specific work furthest from the race, most specific closest | Not drilled | VO2max intervals (2–4 min, 12–24 min total) early, then threshold, then race-specific endurance | Time at intensity | Interval design consistent with physiology `[MODERATE]`; the ordering `[PRACTICE-ONLY]` |

### 2.2 Uphill Athlete (House, Johnston, Jornet)

**What it prescribes.** The core idea is "aerobic deficiency syndrome" (now
"aerobic deficiency"): an athlete whose aerobic threshold (AeT) is far below
the anaerobic threshold (AnT) has an underdeveloped aerobic system, usually
from too much zone 3+ work. The diagnostic is the **10% test**: AnT ÷ AeT > 1.10
means deficient, so the athlete stays in zones 1–2 until the gap closes; typical
clients show 25–30% spreads and elites 5–7%
(<https://www.uphillathlete.com/when-to-add-intensity-training/>,
<https://uphillathlete.com/aerobic-deficiency-syndrome/>). AeT is found with a
heart-rate drift test: hold a steady pace for 40–60 min after a warm-up; less
than 5% drift means the start HR was below AeT
(<https://uphillathlete.com/heart-rate-drift-test/>). When intensity arrives,
it starts at about 5% of weekly volume, 48–72 h apart, without cutting base
volume. Timelines: under 3 h/week, no change in under six months; 8+ h/week,
2–3 months.

**Strength.** General strength first, then muscular endurance. Hill ME is
loaded zone 3–4 uphill hiking on 30–100% grades with water jugs dumped at the
top, starting at 5–10% of body weight, progressing load *or* vertical, never
both, once a week for 6–8 weeks, with at least three easy days after each, and
only once the 10% gap is closed
(<https://uphillathlete.com/vertical-beast-mode-what-is-muscular-endurance-why-it-is-important-for-any-alpinist-or-mountaineer-and-how-do-you-train-it/>).
Gym ME circuits exist as an alternative
(<https://www.uphillathlete.com/wp-content/uploads/2020/04/ME-Uphill-Athlete-Workout-.pdf>).

**Evidence.**
- Most volume easy, base before specificity: `[STRONG]` for "most easy"
  (repo, Casado 2022); base-then-specific sequencing `[MODERATE]`.
- The 10% gap as a diagnostic: `[PRACTICE-ONLY]`. The pages cite no study;
  their own forum notes the figure is a population heuristic and 20% spreads
  are common (<https://uphillathlete.com/?p=51771>). No peer-reviewed
  validation was found.
- The HR drift test: `[PRACTICE-ONLY]` for locating AeT. Related ideas are
  studied: HR decoupling during long sessions as a **durability** marker
  `[WEAK–MODERATE]` (2025, EJAP, found in search), and DFA-α1 = 0.75 tracks
  the first ventilatory threshold with individual variation `[MODERATE]`
  (<https://pubmed.ncbi.nlm.nih.gov/37916488/>, and the 2023 HRVT review noting
  heterogeneous methods and few female data).
- "No intensity until the gap is closed" as a **hard gate**: `[WEAK]`, and
  `[NEGATIVE]` for a low-volume athlete. Storoschuk et al. 2025 conclude that
  intensities above zone 2 matter more for fitness at lower training volumes
  (<https://pubmed.ncbi.nlm.nih.gov/40560504/>); recreational athletes may do
  better on pyramidal than polarized distributions (Rosenblat 2025, below), and
  pyramidal includes threshold work. For a 5k or half goal, withholding all
  intensity for months has evidence against it.
- Loaded hill ME doses: `[PRACTICE-ONLY]`. Loads above ~10% BW altered trail
  runners' biomechanics and submaximal performance in a 2023 MDPI study cited
  by iRunFar (<https://www.irunfar.com/coaching-the-2025-utmb-champions-scott-johnstons-focus-on-muscular-endurance>)
  `[WEAK]` as a caution.

The book text itself was not read in this pass; the summary above is from the
authors' own site, which presents the same system.

### 2.3 Evoke Endurance

**Who they are.** Evoke Endurance is Scott Johnston's coaching business after
the Uphill Athlete partnership ended: a collective of coaches he selected and
trained, based in Red Lodge, Montana, with a podcast (Evokecast) and a "book
club" video series on his books
(<https://www.trainingpeaks.com/partners/evoke-endurance/>,
<https://www.buzzsprout.com/1822234/episodes/12016250-scott-johnston-co-author-of-training-for-the-uphill-athlete-and-owner-of-evoke-endurance>,
<https://podcasts.apple.com/us/podcast/evokecast/id1652132598>). No official
homepage was found in this pass; the podcast listing showed activity through
2024.

**What they publish and prescribe.** Johnston coached both 2025 UTMB winners.
His stated priority is fatigue resistance (ME) ahead of VO2max or threshold,
including "we never do any VO2max training"; ME is steep loaded hiking (10–30%
grades, ~5% BW for beginners, 12–15% for elites), tire drags or stair
machines, plus downhill repeats for eccentric strength; elites do ME early and
year-round, most athletes in the last 10–16 weeks; monitoring is CTL and ramp
rate in TrainingPeaks and a repeated hill "cairn" test
(<https://www.irunfar.com/coaching-the-2025-utmb-champions-scott-johnstons-focus-on-muscular-endurance>).

**Evidence.** The underlying claim, that late-race fatigue resistance limits
ultra performance, is `[MODERATE]`: physiological resilience is proposed as a
fourth determinant of endurance performance alongside VO2max, threshold and
economy (Jones, J Physiol 2024, <https://pubmed.ncbi.nlm.nih.gov/37606604/>;
Maunder et al. 2021 on "durability"), and Tiller & Millet argue muscle damage
is the main impediment in long ultras (Sports Med 2024,
<https://link.springer.com/article/10.1007/s40279-024-02127-9> per citation;
the 66% figure is from an informal survey of 824 runners, `[WEAK]`). The
specific remedy (loaded ME, no VO2max work) is `[PRACTICE-ONLY]`; the same
article notes Tiller and Millet point to volume, strength and fuelling instead.
CTL is out of scope here and on the repo's refusals list.

### 2.4 *Becoming a Supple Leopard* (Kelly Starrett)

**What it prescribes.** Organise the spine and joints into good positions in
lifting and daily life; daily mobility work (stretching, soft-tissue
smashing, banded distraction) to restore range; faults in position are treated
as the cause of pain and lost performance
(<https://blinkist.com/en/books/becoming-a-supple-leopard-en>).

**Evidence.**
- Static stretching to prevent injury: `[NEGATIVE]`. Lauersen 2014's
  meta-analysis of RCTs found no effect (RR 0.96, 0.85–1.10) while strength
  training cut sports injuries to under a third (RR 0.32)
  (<https://pubmed.ncbi.nlm.nih.gov/24100287/>; 2018 update RR 0.34,
  <https://pubmed.ncbi.nlm.nih.gov/30131332/>). These trials span sports, not
  only distance runners.
- Posture or positional faults as the cause of back pain: `[WEAK]`. An umbrella
  review of 41 reviews found no consensus on causality (Swain 2020, J Biomech,
  <https://pubmed.ncbi.nlm.nih.gov/31451200/>). Physiotherapy critics make the
  same point (<https://www.themanualtherapist.com/2016/05/when-supple-leopard-enters-physio-jungle.html>).
- Foam rolling: `[MODERATE]` for small effects. As a warm-up it gave ~+4%
  flexibility and +0.7% sprint; after exercise it reduced perceived soreness
  (g 0.47) with small performance effects (Wiewelhove 2019,
  <https://pubmed.ncbi.nlm.nih.gov/31024339/>).
- Good lifting technique and bracing as coaching: `[PRACTICE-ONLY]`, low risk,
  near-universal. Fine as cues.

**For the app:** mobility is a permitted, optional session type with no
injury-prevention claim and no gate. A "position" cue may live in
`prescriptions.notes` like any coach cue.

### 2.5 Peter Attia (*Outlive*)

**What it prescribes.** A longevity frame ("centenarian decathlon": train for
the physical tasks you want at 90–100), built on zone 2 volume, a high VO2max,
heavy strength and stability work
(<https://peterattiamd.com/training-for-the-centenarian-decathlon/?tag=diversion>).

**Evidence.**
- Higher cardiorespiratory fitness, lower all-cause mortality, no upper limit
  observed: `[STRONG]` as an association (122,007 patients; elite vs low
  adjusted HR 0.20; Mandsager 2018, JAMA Netw Open,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC6324439>). Causality and effect
  size are less certain `[MODERATE]`: a single treadmill test, retrospective.
- Zone 2 as the optimal intensity for mitochondria and fitness in the general
  population: `[WEAK]`. Storoschuk et al. 2025 found the claim rests largely on
  elite athletes' observational data and that higher intensities matter more at
  low volumes (<https://pubmed.ncbi.nlm.nih.gov/40560504/>); a 2025 expert
  viewpoint found the adaptations are not unique to zone 2
  (<https://pubmed.ncbi.nlm.nih.gov/40010355/>, as reported in search
  summaries). Critiques of the book make the same distinction
  (<https://www.lesswrong.com/posts/QqTiCz2Xz96MuEFsF/outlive-a-critical-review>).
- The centenarian decathlon: a framing device, not a measure
  `[PRACTICE-ONLY]`. Useful to the coach as a way to talk about why strength
  stays first-class in a masters athlete.

### 2.6 SWAP (David Roche) and Jason Koop (CTS), briefly

**SWAP.** "Some Work, All Play": mostly easy running, intervals deliberately
slower than athletes want ("my main job at the track is often to slow athletes
down"), long-term development, and aggressive carbohydrate fuelling
(<https://swaprunning.com>,
<https://www.letsrun.com/news/2026/11/david-roche-says-american-runners-train-too-hard-and-dont-fuel-enough-plus-his-secrets-to-jessica-mcclains-runner-up-finish-in-nyc/>).
Reported guidance: start ~75 g/h on moderate-or-harder runs of two hours,
rising to 90 and sometimes 120 g/h; 40–60 g/h on shorter workouts; Roche
himself took ~150 g/h racing
(<https://marathonhandbook.com/leadville-100-winner-david-roche-details-his-wild-fueling-strategy/>,
secondary). Tags: race-day 60–90 g/h `[STRONG]`; >90 g/h `[MODERATE]` for
oxidation, `[WEAK]` for performance; 75–90 g/h on every training long run
`[PRACTICE-ONLY]` (low risk, widely adopted, little direct study of training
outcomes).

**Koop / CTS.** VO2max intervals of 2–4 min with equal recovery to accumulate
12–24 min near VO2max, hills where possible, 2–3 sessions a week in a focused
block (<https://trainright.com/key-workouts-every-ultrarunner-should-do/>), and
"least specific furthest away, most specific closest to the race"
(<https://strengthrunning.com/2022/02/ultrarunning-jason-koop/>). Interval
design `[MODERATE]` (consistent with time-near-VO2max physiology); the
VO2max-early ordering `[PRACTICE-ONLY]`. Note the direct contradiction with
Evoke ("never VO2max"): two elite coaches, opposite orderings, neither
studied in ultra. This is a textbook case for the conflict rule in section 4.

---

## 3. Research leaders by area

| Area | Groups and people | STRONG | MODERATE | WEAK / NEGATIVE |
|---|---|---|---|---|
| Intensity distribution | Seiler (Agder), Stöggl (Salzburg), Casado, Laursen/Plews (AUT), Rosenblat (Toronto) | Most volume easy | Polarized beats others only for VO2peak, short, highly trained; pyramidal→polarized sequencing; recreational athletes may do better pyramidal | Exact 80/20 `[WEAK]`; polarized superior overall `[WEAK]`; any ultra TID `[WEAK]` |
| Concurrent strength for runners | Rønnestad (Inland Norway), Blagrove (Loughborough), Beattie (Limerick), Llanos-Lagos, Schumann | Heavy strength improves running economy | Performance (TT/TTE) gains; no body-mass penalty | Injury prevention in distance runners `[WEAK]` |
| Ultra physiology and injury | Hoffman (UC Davis, WSER research, ULTRA study), Millet (Saint-Étienne), Knechtle (Zurich), Tiller | Overdrinking causes EAH | Injury prevalence and profile; muscle damage and durability as limiters; finishers eat more | Sodium supplements prevent EAH/cramps `[NEGATIVE]` |
| Female athletes, REDs | Mountjoy, Ackerman, Stellingwerff, Heikura, Tenforde | IOC 2023 REDs consensus | CAT2 validity; Triad risk score predicts BSI; LEAF-Q as a rule-out screen | LEAF-Q as a diagnostic `[NEGATIVE]`; male LEA thresholds `[WEAK]` |
| Fuelling | Burke (ACU/AIS), Jeukendrup, Costa (Monash), Podlogar (Birmingham), Viribay | 60 g/h single source; up to 90 g/h multiple transportable; caffeine 3–6 mg/kg | Gut training; 120 g/h raises oxidation | 120 g/h performance/damage `[WEAK]`; LCHF `[NEGATIVE]`; train-low for performance `[WEAK]` |
| Protein | Phillips (McMaster), Morton (LJMU), Stokes, Moore (Toronto), Witard | ~1.6 g/kg/day captures most RT benefit | Endurance ~1.8 g/kg; per-meal 0.24 (young) to 0.40 (older) g/kg; ~0.5 g/kg post-exercise | Protein during exercise `[WEAK]` |
| Running economy, bone stress | Barnes & Kilding (AUT), Warden (Indiana), Tenforde (Harvard), Hoenig | Prior BSI predicts BSI | BSI as a workload error; low carbohydrate impairs bone formation markers | Single "optimal bone load" `[NEGATIVE]` per Warden |

### 3.1 Intensity distribution

- `[STRONG]` Elite distance runners run ≥80% of volume at low intensity, are
  typically pyramidal, more pyramidal for marathon and more polarized for
  1500 m, moving from pyramidal in preparation to polarized near competition
  (Casado et al. 2022, IJSPP, <https://pubmed.ncbi.nlm.nih.gov/35418513/>;
  practice review, Sports Med Open 2022,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC8975965>). The sequencing advice
  is `[MODERATE]`: descriptive and drawn from ten studies.
- `[MODERATE]` Polarized beats other distributions for VO2peak (Oliveira 2024,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC11329428>), but an
  individual-participant network meta-analysis found **no difference** between
  polarized and pyramidal for VO2max (SMD −0.06) or time trial (SMD −0.05),
  with competitive athletes possibly favouring polarized and recreational
  athletes pyramidal (Rosenblat et al. 2025, Sports Med, DOI
  10.1007/s40279-024-02149-3, abstract via search).
- `[MODERATE]` Stöggl & Sperlich 2014: polarized beat threshold, HIIT-only and
  high-volume blocks over 9 weeks in well-trained athletes
  (<https://www.frontiersin.org/journals/physiology/articles/10.3389/fphys.2014.00033/full>).
  Short, single study.
- `[WEAK]` Ultra-specific distribution: no RCT (repo already says this).
- Anchor papers: Casado 2022; Rosenblat 2025; Oliveira 2024; Seiler 2010
  (IJSPP, "What is best practice…", cited via later reviews).

### 3.2 Concurrent strength for endurance runners

- `[STRONG]` High-load strength training, plyometrics and combined methods
  improve running economy; submaximal and isometric methods less so; the
  high-load effect grows with speed and VO2max, plyometrics' effect is at
  ≤12 km/h (Llanos-Lagos et al. 2024, Sports Med 54:895,
  <https://repository.essex.ac.uk/37272/1/s40279-023-01978-y.pdf>).
- `[STRONG]` 24 studies: RE improved 2–8% vs control; body composition not
  harmed; 2–3 mixed-modality sessions a week suggested (Blagrove 2018,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC5889786/>).
- `[MODERATE]` Time-trial and time-to-exhaustion gains, but "very low to
  moderate" certainty (Llanos-Lagos 2024, Sports Med 54:1801,
  <https://repository.essex.ac.uk/37960/1/s40279-024-02018-z.pdf>).
- `[MODERATE]` 40 weeks of strength training raised maximal and reactive
  strength, RE and VO2max without hypertrophy in 20 competitive runners
  (Beattie 2017, JSCR, <https://pure.ul.ie/en/publications/the-effect-of-strength-training-on-performance-indicators-in-dist/>).
- `[STRONG]` Heavy or explosive strength improves RE; heavy strength has the
  best additive evidence (Rønnestad & Mujika 2014,
  <https://pubmed.ncbi.nlm.nih.gov/23914932/>).
- Masters/hybrid angle: concurrent training does not blunt maximal strength or
  hypertrophy (repo: Schumann 2022) `[STRONG]`; explosive strength is the
  outcome at risk `[STRONG]`.
- Anchor papers: Llanos-Lagos 2024 (RE); Blagrove 2018; Rønnestad & Mujika
  2014; Beattie 2017.

### 3.3 Ultramarathon physiology and injury

- `[MODERATE]` 1,212 ultrarunners: 77% reported an exercise-related injury in
  the past year (933/1,212) and 64.6% lost training time; injured runners were
  younger and less experienced; women had more stress fractures; 48% of stress
  fractures were in the foot (Hoffman & Krishnan 2014, PLoS One,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC3885517/>). Self-selected,
  retrospective.
- `[STRONG]` Overdrinking hypotonic fluid is the main cause of
  exercise-associated hyponatremia; drink to thirst (3rd EAH consensus,
  Hew-Butler 2015, <https://bjsm.bmj.com/content/49/22/1432.long>).
- `[NEGATIVE]` Sodium supplements prevent hyponatremia, cramping, dehydration
  or nausea: at Western States, 93.9% used supplements, 6.6% of finishers were
  hyponatremic, and overhydration, not low sodium, characterised them (Hoffman
  & Stuempfle 2015, <https://pubmed.ncbi.nlm.nih.gov/25551404/>;
  <https://sportsmedicine-open.springeropen.com/articles/10.1186/s40798-015-0040-x>).
  Caveat: mostly cooler conditions, so very hot races are less certain.
- `[MODERATE]` Finishers consumed more energy and carbohydrate per kg per hour
  than non-finishers (WSER, n=16, Stuempfle 2011, via later reviews,
  <https://pubmed.ncbi.nlm.nih.gov/21775906/>); nausea and vomiting are the
  leading reason for 100-mile DNFs (Hoffman & Fogard review, via search).
- `[MODERATE]` Muscle damage (CK up to 100,000–200,000 U/L) and musculoskeletal
  complaints in half or more of long-race participants (Knechtle & Nikolaidis
  2018, <https://www.frontiersin.org/articles/10.3389/fphys.2018.00634/full>);
  fatigue is multifactorial, with running cost, tissue damage and fatigability
  key (Berger, Millet et al. 2024,
  <https://link.springer.com/doi/10.1007/s40279-023-01936-8>).
- Anchor papers: Hoffman & Krishnan 2014; Hew-Butler 2015; Hoffman & Stuempfle
  2015; Tiller & Millet 2024.

### 3.4 Female athletes and REDs

- `[STRONG]` The 2023 IOC consensus (Mountjoy et al., BJSM 57:1073) defines
  REDs, prevalence 15–80% by sport, affects males too with possibly lower
  thresholds, and introduces CAT2
  (<https://pubmed.ncbi.nlm.nih.gov/37752011/>).
- `[MODERATE]` CAT2 is three steps, screen, then severity and risk
  stratification on weighted primary and secondary indicators with a
  traffic-light system, then **physician-led** diagnosis (Stellingwerff et al.
  2023, BJSM 57:1109, via search summary); a 2024 study found it valid for
  current severity and future self-reported BSI.
- `[MODERATE]` LEAF-Q: sensitivity 78%, specificity 90% in its small
  validation; in a mixed-sport cohort useful only to **rule out**
  (NPV 76.5–100%), not to classify high risk `[NEGATIVE]` as a diagnostic;
  not validated in males
  (<https://pubmed.ncbi.nlm.nih.gov/34284349/>, plus search summaries).
- `[MODERATE]` Female Athlete Triad Cumulative Risk Assessment: moderate/high
  risk predicted later BSI, mostly in cross-country runners;
  oligomenorrhea/amenorrhea and prior BSI were independent predictors
  (Tenforde 2017, AJSM, <https://www.pubmed.gov/28038316/>).
- `[MODERATE]` Six days of carbohydrate restriction impaired bone formation
  markers more than low energy availability did, in 28 elite race walkers
  (Fensham 2022, <https://pmc.ncbi.nlm.nih.gov/articles/PMC9804216>).
- `[WEAK]` Male LEA thresholds (<30 kcal/kg FFM may not fit non-elite men).
- Anchor papers: Mountjoy 2023; Stellingwerff 2023 (CAT2); Tenforde 2017;
  Fensham 2022.

### 3.5 Fuelling

- `[STRONG]` Single-source carbohydrate oxidises at up to ~60 g/h; 2–3 h
  efforts ~60 g/h; ultra efforts up to ~90 g/h, which requires multiple
  transportable carbohydrates (glucose + fructose); lower absolute intensity
  and less-trained athletes may need less; <1 h, a mouth rinse may suffice
  (Jeukendrup 2014, <https://pmc.ncbi.nlm.nih.gov/articles/PMC4008807>).
- `[MODERATE]` 120 g/h (0.8:1 fructose:glucose) raised exogenous oxidation over
  90 g/h without further sparing endogenous carbohydrate (Podlogar 2022, EJAP,
  <https://pubmed.ncbi.nlm.nih.gov/35951130/>).
- `[WEAK]` 120 g/h reduced muscle-damage markers and internal load vs 60 and
  90 g/h in a mountain marathon (Viribay 2020, n=20 gut-trained elites,
  <https://pubmed.ncbi.nlm.nih.gov/32403259/>).
- `[MODERATE]` Two weeks of repeated carbohydrate feeding during running
  reduced GI symptoms and malabsorption (Costa 2017, Scand J Med Sci Sports,
  <https://pubmed.ncbi.nlm.nih.gov/28508559/>); a systematic review of eight
  studies agrees on discomfort, upper GI symptoms and malabsorption, other
  outcomes unclear (Martinez, Costa et al. 2023,
  <https://link.springer.com/article/10.1007/s40279-023-01841-0>).
- `[NEGATIVE]` Ketogenic LCHF impaired exercise economy and negated training
  gains in elite race walkers, replicated (Burke 2017,
  <https://pubmed.ncbi.nlm.nih.gov/28012184/>).
- `[WEAK]` Periodised carbohydrate restriction ("train low") gave no overall
  performance benefit (SMD 0.17, p=0.29; Gejl & Nybo 2021,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC8127206>) and compromises session
  quality.
- `[MODERATE]` ISSN ultra position: 150–400 kcal/h, 30–50 g/h carbohydrate,
  450–750 mL/h fluid, sodium perhaps above 575 mg/L, caffeine late in the race,
  daily 5–8 g/kg carbohydrate in training (Tiller 2019,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC6839090/>). Its 30–50 g/h is now
  conservative relative to the gut-training evidence; treat it as a floor.
- `[STRONG]` Caffeine 3–6 mg/kg improves performance, possibly from 2 mg/kg,
  usually ~60 min before (ISSN 2021,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC7777221>).
- `[MODERATE]` Daily carbohydrate scales with load (5–7 g/kg for ~1 h/day,
  6–10 for 1–3 h; ACSM/AND/DC 2016, <https://pubmed.ncbi.nlm.nih.gov/26917108/>,
  figures via secondary sources); pre-event 1–4 g/kg 1–4 h before (guideline
  tables citing Burke 2011, <https://pubmed.ncbi.nlm.nih.gov/21660838/>; not
  verified against the original).
- Anchor papers: Jeukendrup 2014; Costa 2017 + Martinez 2023; Podlogar 2022;
  Burke 2017.

### 3.6 Protein

- `[STRONG]` 49 RCTs, 1,863 participants: protein supplementation adds small
  gains in strength and fat-free mass during resistance training; beyond
  ~1.62 g/kg/day total intake no further FFM gain; older age reduces the
  effect (Morton 2018, BJSM, <https://pubmed.ncbi.nlm.nih.gov/28698222/>).
- `[MODERATE]` Endurance athletes: ~1.8 g/kg/day from indicator-amino-acid
  oxidation studies (Kato 2016 RDA 1.83, n=6,
  <https://pubmed.ncbi.nlm.nih.gov/27322029/>; one study estimated 2.1–2.6,
  <https://pubmed.ncbi.nlm.nih.gov/30779631/>), ~0.5 g/kg post-exercise, no
  benefit shown for protein before or during exercise (Witard 2025, a narrative
  review not a consensus, <https://pmc.ncbi.nlm.nih.gov/articles/PMC12152099/>).
  The older ACSM/NSCA endurance range of 1.2–1.4 g/kg is likely low.
- `[MODERATE]` Per-meal plateau ~0.24 g/kg (young) vs ~0.40 g/kg (older men)
  (Moore 2015, retrospective, p=.055 by body mass,
  <https://pubmed.ncbi.nlm.nih.gov/25056502/>); 0.4 g/kg across ≥4 meals to
  reach ≥1.6 g/kg (Schoenfeld & Aragon 2018,
  <https://jissn.biomedcentral.com/articles/10.1186/s12970-018-0215-1>)
  `[PRACTICE-ONLY]` as a distribution rule.
- Mechanism context: Stokes et al. 2018
  (<https://pmc.ncbi.nlm.nih.gov/articles/PMC5852756/>).
- Anchor papers: Morton 2018; Witard 2025; Moore 2015.

### 3.7 Running economy and bone stress

- `[STRONG]` RE is multifactorial (metabolic, cardiorespiratory,
  biomechanical, neuromuscular) and trainable, with individual responses
  (Barnes & Kilding 2015, <https://pmc.ncbi.nlm.nih.gov/articles/PMC4555089/>).
- `[MODERATE]` Every runner's BSI is a workload error, loading cycles exceeding
  tissue resistance; there is no single optimal bone workload; consider cadence
  after repeat injuries (Warden, Edwards & Willy 2021,
  <https://pmc.ncbi.nlm.nih.gov/articles/PMC8316280>).
- `[MODERATE]` BSIs are up to 20% of injuries in runners (Hoenig, Tenforde et
  al. 2023,
  <https://www.germanjournalsportsmedicine.com/fileadmin/content/archiv2023/Issue_2/DtschZSportmed_ClinicalReview_Hoenig_Bone_Stress_Injuries_2023-2.pdf>;
  Nature Rev Dis Primers 2022, <https://www.nature.com/articles/s41572-022-00352-y>).
- `[STRONG]` Prior injury is the strongest predictor (repo).
- Anchor papers: Barnes & Kilding 2015; Warden 2021; Hoenig 2022; Tenforde
  2017.

---

## 4. The evidence-and-anecdote policy

### 4.1 Tags and their authority

| Tag (athlete-facing) | Repo tag | Meaning | May gate? | Model may change? | Athlete may override? |
|---|---|---|---|---|---|
| Well established | `STRONG` | Replicated or consensus | Yes | No | Only red-flag-free rows, logged, with the reason shown |
| Supported | `MODERATE` | Supported, limited | Yes | No | As STRONG |
| Coaching practice | `CONVENTION` (call it `PRACTICE-ONLY` in copy) | Common, unstudied, low risk | No, a visible default | Proposes changes | Yes, logged |
| Mixed evidence | `WEAK` | Studied, contested | Never; reported only | Can mention | n/a |
| Evidence against | `NEGATIVE` | Do not do it | Blocks it | No | No, for safety rows; otherwise logged with a warning |
| Your own response | new: `PERSONAL` | The athlete's logged response over ≥3 comparable exposures | No | Proposes | Yes |

Two changes to the repo's scheme are recommended:

1. **Split "unstudied" from "studied and contested".** The repo's `WEAK` today
   covers both "mixed" and things that were simply never tested. They should be
   treated differently: an unstudied, low-risk practice (strides, a 75 g/h
   long-run habit) is a reasonable default; a studied-and-mixed claim (exact
   80/20) should never be a default the planner leans on. `PRACTICE-ONLY` is
   the athlete-facing word for `CONVENTION`; `WEAK` keeps its "reported only"
   meaning.
2. **Add `PERSONAL` evidence.** Gut tolerance, the athlete's HR drift on their
   own loop, how they respond to back-to-backs: these are N-of-1 data the app
   holds and the literature cannot. A `PERSONAL` finding may tune a
   `CONVENTION` default for this athlete (for example a gut-training step
   size) but never override `STRONG`, `MODERATE` or `NEGATIVE` rows, and it
   needs at least three comparable exposures, so one bad run does not rewrite
   a plan.

### 4.2 When a coaching heuristic is acceptable

A heuristic may become a `CONVENTION` default only when **all** hold:

1. **No evidence against it** in this population (a `NEGATIVE` or a contrary
   `MODERATE`+ finding disqualifies it: "no intensity until the 10% gap
   closes" fails for a low-volume 5k athlete).
2. **Low and reversible risk**: wrong-headed for a few weeks costs fitness at
   worst, never tissue, health or a race.
3. **Common practice**: found in at least two independent credible coaching
   sources (here, Uphill Athlete and Evoke count as one lineage).
4. **Mechanistically plausible** and **cheap to check** against the athlete's
   own data.

If a heuristic passes, the engine may use it as a visible default; if it
fails (1) or (2), the coach may mention it only as an idea, tagged.

### 4.3 How it is labelled

- **To the athlete:** one plain phrase, never a tag code. "Well established",
  "Supported", "Common coaching practice, not tested in studies", "Mixed
  evidence", "Evidence says don't". Every proposed change shows its rule and
  label, which the spec already requires for opaque changes.
- **To the LLM:** every rule, guardrail and heuristic it reads carries
  `{tag, source, population, risk}` in tool output. The system prompt tells it:
  cite the tag when proposing; never upgrade a tag in prose ("research shows"
  only for STRONG/MODERATE); name the source lineage for PRACTICE-ONLY
  ("Uphill Athlete's 10% test"); never present a single elite's result as
  evidence.

### 4.4 Conflict resolution

In order:

1. **Safety first**: red flags, pain and REDs referral win (existing
   precedence 1).
2. **Higher tag wins**: `NEGATIVE` > `STRONG` > `MODERATE` > `PERSONAL` >
   `CONVENTION` > `WEAK`. `NEGATIVE` beats a `STRONG` benefit only when it
   concerns the same outcome and population.
3. **Population match beats tag level within one step**: a `MODERATE` study in
   trained runners beats a `STRONG` finding extrapolated from cyclists or
   untrained adults for a runner's prescription; record the downgrade.
4. **Two `CONVENTION` heuristics that disagree** (Koop "VO2max early" vs Evoke
   "never VO2max"): the coach presents both, names the lineage, picks the one
   matching the block lead and goal, and the athlete chooses. Neither may gate.
5. **Human coach vs engine**: unchanged; warn, never rewrite.
6. **Every resolution is logged** with the rows compared, so the athlete can see
   why.

### 4.5 Mapping onto the existing tags

- `docs/endurance-research.md` § "How to read the tags" already defines
  STRONG/MODERATE/WEAK/CONVENTION/NEGATIVE; this report's `PRACTICE-ONLY` is
  `CONVENTION`. No existing row changes authority.
- Spec § 2 and § 7 ("STRONG/MODERATE may gate; CONVENTION is a visible default
  the athlete may override, logged; WEAK is only reported") stand. Additions:
  the four-test admission rule (4.2), the `PERSONAL` source, and the conflict
  order (4.4). These are a decision-log entry, not a schema change, except
  that `guardrail_overrides` may want a `basis` column (`athlete_choice` |
  `personal_evidence`).
- Proposed new rows from this pass: in section 6.2.

---

## 5. Fuelling and protein: the minimum capture and how the coach uses it

### 5.1 What the evidence asks for

- **Long runs and races ≥ ~2–2.5 h:** 60 g/h is achievable for most
  `[STRONG]`; 90 g/h with glucose:fructose `[STRONG]`; more only for the
  gut-trained who want it `[MODERATE]` oxidation, `[WEAK]` performance.
- **Gut training:** two weeks of repeated feeding reduced symptoms and
  malabsorption `[MODERATE]`; the repo's 4–6 weeks, practised from 6 weeks
  out, is consistent with that and stays `[MODERATE]`.
- **Ultra races:** eat more per hour, as finishers do `[MODERATE]`; nausea is
  the main DNF reason `[MODERATE]`; drink to thirst `[STRONG]`; do not rely on
  sodium supplements to prevent hyponatremia or cramps `[NEGATIVE]`;
  caffeine late `[STRONG]` for performance, `[MODERATE]` for sleep-deprived
  safety.
- **Pre-run:** carbohydrate 1–4 g/kg 1–4 h before long or hard sessions
  `[MODERATE]` (guideline level).
- **Protein:** target 1.6 `[STRONG]` to 1.8 `[MODERATE]` g/kg/day, ~0.4 g/kg
  per meal for a masters athlete `[MODERATE]`, ~0.5 g/kg after hard sessions
  `[MODERATE]`.

There is no evidence that logging food improves an athlete's outcomes, and
tracking-heavy tools carry an obvious REDs and disordered-eating risk; the
REDs consensus places diagnosis with physicians. `[PRACTICE-ONLY]` for the
judgement that less capture is safer, but it is the conservative choice.

### 5.2 The minimum capture (aligned with ST-111, activity annotations)

ST-111 plans "activity annotations: fuelling taken" (forward plan row 10b).
Recommend these annotation fields on an activity, all nullable, all athlete
written, all propose-and-confirm when the coach heard them in chat:

| Field | Type | When asked | Why |
|---|---|---|---|
| `carbs_g` | integer, total grams taken during the activity | Runs ≥ 75 min and races; never required | g/h is a view: `carbs_g / moving_hours`. The single number that drives gut training and under-fuelling flags |
| fuel presets | athlete-defined items ("my gel = 25 g", "bottle mix = 40 g"), tapped with counts | Same | Makes the number a 3-tap entry rather than arithmetic. Presets live in device settings or a small owner table |
| `gi_symptoms` | 0 none / 1 mild / 2 moderate / 3 severe | Same, one tap | Gut-training progression needs tolerance, not just intake |
| `fluid_ml`, `sodium_mg` | integer | **Races and race rehearsals only**, optional | For the race debrief and `race_plans`, never a target |

Rules that follow repo conventions:
- **NULL means not reported, never zero** (as `ascent_m`/`descent_m`).
- **Never required**, never a nag; the prompt appears once in the post-run
  annotation, like RPE.
- No daily food log. No calories. No per-meal entry.

**Protein:** no intake capture by default. Show a range computed from
`v_bodyweight` (1.6–1.8 g/kg/day, with ~0.4 g/kg per meal for a masters
athlete) on request. On opt-in only, add one **weekly** item to the existing
weekly check-in: "Protein most days this week?" (mostly / some days / rarely).
It is a cadence the repo already has (subjective capture, every item
optional, means carry counts). It is useful during a strength-development
block or when e1RM stalls; outside those, it is noise.

**REDs light touch:** fold a short screen into onboarding and the
quarterly/season check-in as **separate booleans** (unintended weight loss,
recurrent illness, BSI history, persistent fatigue or performance decline
despite rest, and only with the athlete's opt-in, menstrual change or male
libido change). Any yes is a "talk to a sports physician" referral with the
reason, never a score or stratification (repo rule, IOC 2023). Cycle data
stays opt-in, never inferred, never a gate (existing rule).

### 5.3 How the coach uses it

1. **Gut-training progression across a build.** From ~6 weeks before an A
   ultra (existing rule), the coach proposes a per-long-run target g/h,
   starting from the athlete's recent median, stepping up about 10–15 g/h when
   the last comparable run had `gi_symptoms ≤ 1`, holding when it was 2, and
   stepping back when 3, toward the `race_plans` target (60–90 g/h, higher only
   if the athlete asks). The step size is `[PRACTICE-ONLY]`; the progression
   principle `[MODERATE]`; a `PERSONAL` record of tolerance tunes it.
2. **Under-fuelling flag on long runs.** An observation, never a gate: when ≥3
   of the last long runs ≥ 2 h show `carbs_g/h < 30` (the ISSN floor) and
   performance or RPE is drifting, the coach mentions it once with the tag.
   One run is never a pattern.
3. **Race plan and debrief.** `race_plans` holds g/h, timing and caffeine; the
   debrief compares planned vs taken and GI symptoms by segment, and asks one
   question about nausea, since it is the leading DNF cause.
4. **Hydration.** Coach language is "drink to thirst" `[STRONG]`; sodium may be
   discussed for heat and salty sweaters as `[PRACTICE-ONLY]`, explicitly not
   as hyponatremia or cramp prevention `[NEGATIVE]`.
5. **Protein.** Mention the range when a strength block starts, or when the
   athlete asks; read the opt-in weekly tap as context, never as a cause of a
   stall without other evidence.
6. **REDs.** Any screen yes, or a pattern (under-fuelling flags plus BSI plus
   performance decline), produces a referral suggestion. The coach does not
   estimate energy availability or diagnose.

### 5.4 What to refuse

| Refuse | Why | Tag |
|---|---|---|
| Calorie counting, macro tracking, food diaries, meal photos | No outcome evidence; disordered-eating and REDs risk; out of scope | `[PRACTICE-ONLY]` refusal (conservative) |
| Energy-availability calculation | Needs intake and fat-free mass the app cannot measure; LEA/REDs diagnosis is physician-led | `[STRONG]` (IOC 2023) |
| REDs severity stratification or "traffic lights" | CAT2 is for clinicians | `[STRONG]` |
| Fixed ml/h drinking targets | Overdrinking causes EAH | `[STRONG]` |
| Sodium doses presented as hyponatremia or cramp prevention | Not protective | `[NEGATIVE]` |
| LCHF/keto as a performance strategy | Impairs economy | `[NEGATIVE]` |
| "Train low" as a default | No performance benefit, hurts session quality | `[WEAK]` |
| Body-weight or body-fat targets for performance | REDs risk; not the app's role | `[PRACTICE-ONLY]` refusal |
| Supplement recommendations beyond carbohydrate and caffeine | Out of scope | n/a |

---

## 6. Concrete implications for the app

### 6.1 What to track

- Activity annotations (ST-111): `carbs_g`, fuel presets, `gi_symptoms`;
  `fluid_ml`, `sodium_mg` for races only. Views: g/h per activity, rolling
  median g/h on long runs, tolerance history.
- `race_plans`: g/h target, product mix (glucose:fructose yes/no), caffeine
  plan.
- Weekly check-in, opt-in: protein "mostly / some / rarely".
- REDs screen booleans at onboarding and each season, referral only.
- Optional AeT estimate as an athlete- or coach-set value labelled
  `PRACTICE-ONLY` (already CONVENTION in the spec), with the drift-test
  procedure available, never a gate.
- Mobility/ME sessions as session types (gym ME circuit, loaded hike with
  % body weight, descent repeats) so they can be logged and planned, with no
  claims attached.

### 6.2 Rule rows to add or confirm

| Rule | Tag | Source |
|---|---|---|
| Race and long-run fuelling target 60–90 g/h; >90 only on athlete request after gut training | `STRONG` (≤90) / `MODERATE` (>90) | Jeukendrup 2014; Podlogar 2022 |
| Gut-training progression steps by GI tolerance | `MODERATE` principle, `PRACTICE-ONLY` steps | Costa 2017; Martinez 2023 |
| Under-fuelling observation: ≥3 long runs < 30 g/h | `PRACTICE-ONLY`, observation only | Tiller 2019 floor |
| Drink to thirst; no ml/h schedules | `STRONG` | Hew-Butler 2015 |
| Sodium not promised to prevent EAH or cramps | `NEGATIVE` | Hoffman & Stuempfle 2015 |
| Protein range 1.6–1.8 g/kg/day shown, not tracked | `STRONG` / `MODERATE` | Morton 2018; Witard 2025 |
| Intensity is never withheld behind an AeT–AnT gap; the 10% test is an optional, labelled lens | `PRACTICE-ONLY` lens; hard gate `NEGATIVE` for low-volume goals | Uphill Athlete; Storoschuk 2025; Rosenblat 2025 |
| Loaded ME hikes start ≤10% BW; progress load or vertical, not both | `PRACTICE-ONLY`; >10% caution `WEAK` | Uphill Athlete; iRunFar 2025 |
| Heavy strength (≥80% 1RM) 1–3×/week year-round for runners | `STRONG` (economy) | Llanos-Lagos 2024; Blagrove 2018 (already in spec) |
| Static stretching never offered as injury prevention | `NEGATIVE` | Lauersen 2014 |
| VO2max-first vs ME-first ordering: athlete's choice, both labelled | `PRACTICE-ONLY` | Koop; Johnston |

### 6.3 What the coach should know (system-prompt material)

- The shared ground (most easy, heavy strength, durability matters for ultras)
  and that the branded mechanisms are practice, with their lineages.
- The tag vocabulary and section 4's conflict order.
- The fuelling numbers and the refusals list in 5.4, verbatim.
- That 77% of ultrarunners report a yearly injury, women carry more stress
  fractures, and BSI history is the strongest predictor: so a BSI history
  raises the bar for spike-cap overrides.
- That nausea is the leading 100-mile DNF cause, so race debriefs ask about it.
- How to talk about Attia: VO2max and strength matter for longevity
  (association, strong), zone 2 is not magic.

### 6.4 What to refuse

The list in 5.4, plus: no claim that strength training prevents running
injuries (existing refusal), no mobility-as-injury-prevention claim, no
single-athlete anecdote presented as evidence, no "research shows" for a
`PRACTICE-ONLY` row.

---

## 7. Open questions

1. **Does the athlete want ME work at all, and which lineage?** Evoke/Uphill
   Athlete ME and CTS VO2max-early are both defensible practice; the athlete
   should pick a default per season.
2. **Preset storage.** Fuel presets are device-local settings or a small synced
   owner table? Settings are device-local by rule except `ExercisePref`; presets
   used in a race plan probably need to sync, which is a decision entry.
3. **Annotation threshold.** Prompt for fuel on runs ≥ 75 min, ≥ 90 min, or
   only long runs tagged as such? Too low becomes a nag.
4. **Opt-in screens for sensitive items** (menstrual function, male libido):
   who sees them, and can the in-app coach read them? Probably yes only with
   explicit consent, like cycle data.
5. **Is a `PERSONAL` tag worth a schema column**, or is it a property of a
   `coach_observations` evidence snapshot? Keep it in observations first.
6. **120 g/h.** The athlete may copy Roche. The policy allows it on request;
   should the app warn about cost and GI risk, or stay silent?
7. **Gaps in this pass:** the books themselves were not read (their authors'
   sites were); Rosenblat 2025 and Stellingwerff 2023 were read at abstract
   level; mobility ROM evidence and Attia's stability claims were not drilled;
   the pre-event 1–4 g/kg figure was not verified against the original.

---

## Appendix A. Sources surveyed

Wide-net list, with what each offers. **Bold** = drilled.

**Books.** **Training for the New Alpinism / Training for the Uphill Athlete**
(aerobic base, ME, 10% test; via the authors' site); **Becoming a Supple
Leopard** (positions, mobility); **Outlive** (longevity frame); **Koop,
*Training Essentials for Ultrarunning*** (specificity, VO2max intervals); Alex
Hutchinson, *Endure* (limits of endurance, central governor debate, popular
science); Matt Fitzgerald, *80/20 Running* (popularised intensity split; its
exact ratio is `WEAK`); Jay Dicharry, *Running Rewired* (strength and mechanics
for runners); Steve Magness, *Science of Running* (physiology for coaches);
Patrick Wilson, *The Athlete's Gut* (GI physiology, gut training); Stacy Sims,
*Roar* (female-specific claims, several contested; not drilled).

**Coaching companies, blogs, podcasts.** **Uphill Athlete** (articles,
forum); **Evoke Endurance** (Evokecast, TrainingPeaks profile); **SWAP**
(columns, interviews); **CTS / trainright.com** (Koop workouts, KoopCast);
Science of Ultra (Shawn Bearden, research-literate interviews); Mountain
Tactical Institute (mountain strength programs, practice-only); Fast Talk and
similar endurance podcasts (Seiler and others interviewed); Peter Attia's
podcast and site.

**Research groups.** **Seiler (Agder)**, **Rønnestad (Inland Norway)**,
**Burke (ACU/AIS)**, **Jeukendrup**, **Costa (Monash)**, **Hoffman (UC Davis,
WSER)**, **Millet (Saint-Étienne)**, **Phillips (McMaster)**, Morton (LJMU),
Moore (Toronto), Witard, Podlogar (Birmingham), Knechtle (Zurich),
Tenforde (Harvard), Warden (Indiana), Barnes & Kilding (AUT), Llanos-Lagos,
Blagrove (Loughborough), Casado, Stöggl (Salzburg), Laursen/Plews (AUT),
Storoschuk.

**Position stands.** **IOC REDs 2023 + CAT2**; **ISSN ultramarathon 2019**;
**ISSN caffeine 2021**; **EAH consensus 2015**; ACSM/AND/DC nutrition 2016;
ECSS (no relevant stand found in this pass).

**Reviews and journals.** Sports Medicine, BJSM, IJSPP, J Physiol, Frontiers in
Physiology, JISSN, Nutrients, Scand J Med Sci Sports.

**Practitioner communities.** r/ultrarunning, r/AdvancedRunning, the Uphill
Athlete forum: useful for what athletes actually do and where advice breaks
(the forum's own doubts about the 10% figure were informative), never for
authority. Not drilled further.

**Why we drilled where we did.** The scope named the two Uphill Athlete books,
Evoke, Starrett and Attia, so their primary materials were mandatory. Beyond
them, priority went to sources with the strongest evidence for decisions the
app will encode: the IOC REDs consensus and CAT2 (refer-only rule), Jeukendrup
2014 and the Costa gut-training trials and review (the fuelling capture and
progression), Hoffman's WSER work (ultra injury, hydration, sodium refusals),
Morton 2018 and Witard 2025 (protein ranges), Llanos-Lagos 2024 and Blagrove
2018 (strength first-class), and Casado 2022 plus Rosenblat 2025 (intensity,
and the evidence against gating intensity). Popular books, Sims' claims and
community forums were noted but not drilled because they either restate these
primary sources or offer anecdote without new evidence.
