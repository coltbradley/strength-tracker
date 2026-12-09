---
status: active
---

# Native focus and Garmin frames

- **Branch:** `docs/native-focus-garmin-frames`
- **Date:** 2026-12-08
- **Status:** Approved by the owner on 2026-12-09: all 12 decisions in §8
  as recommended (decision entry 2026-12-09, "Native focus and Garmin
  frames approved"). Screens are built from these frames.
- **Linear:** ST-175 (one app for lifting and endurance, led by the block's
  focus) and ST-176 (Garmin views).
- **Builds on:**
  - [adaptive training](2026-12-06-adaptive-training-design.md): seasons,
    block lead, phases and guardrails (§4–§7, §15);
  - [training picture](2026-12-07-training-picture-and-coach-state.md):
    verdict, the five lines, Week, Trends, the load chart and zones (§3–§4);
  - [native local-first](2026-12-06-native-local-first-design.md): the app
    shell and the mutation catalogue (§5).
- **Frames:** [`docs/design-log/2026-12-08-native-frames/`](../../design-log/2026-12-08-native-frames/)
  (open `index.html`; contact sheets are in `sheets/`).
- **Becomes acceptance criteria for:** ST-101, TP-14 (ST-133), TP-15
  (ST-134), ST-179 and ST-180, once approved (section 9).

This is docs and design only. It adds no app code and no migration.

## 1. Summary

- **One app, two modalities.** The block's lead decides which modality the
  app leans to.
- **What leaning gives the lead modality:**
  - first place on Today, Week, Trends and the Mac dashboard;
  - the filled start button;
  - the default segment in Record.
- **The other modality is never forgotten.** It always keeps a visible line,
  its weekly counts and one-tap history. Safety rules from either side
  always win placement.
- **Focus is sticky.** Only two things change it:
  - a phase transition the athlete confirms;
  - a change of season.
- **Nothing changes focus on its own:** not a session of the other kind, not
  a launch, an update, a time of day or a new device.
- **Garmin views:**
  - an activity list;
  - an activity detail with map, summary, laps, charts on one time axis,
    zones, notes, RPE and the planned effort with its receipt;
  - a wellness page;
  - every partial state.
  
  All of these are drawn with Garmin attribution. Nothing on the
  never-drawn list appears.
- **Owner decisions.** Twelve are listed in section 8, each with a
  recommendation.

## 2. Focus: what it is and where it comes from

**Focus is the block lead that already exists. Nothing new is stored.**

- **Current phase.** `v_phase_state` gives the current phase per track
  (strength, running). It is derived only from confirmed `phase_transitions`.
- **Lead.** The lead is that phase's `plan_phases.block_lead`. If that is
  null, it falls back to `training_plans.lead` (strength, endurance or
  balanced).
- **The app never infers focus** from recent training, time of day or the
  last screen used.
- **Two tracks disagree.** If the strength and running phases current today
  carry different leads, the app treats the block as balanced and says so on
  the season card (decision 8).
- **No season.** A person with no confirmed season is asked once, at
  onboarding, which modality leads (frame T4a). The pick creates a minimal
  `general` season with that lead through `confirm_season`, so it needs no
  new per-user setting (decision 1).
  - "Decide later" leaves a layout that is balanced in behaviour and labelled
    "No focus set" (T4b).
  - A quiet "Choose" link stays on Today. The question is not repeated.

### 2.1 Sticky by construction

| Event | Focus |
| --- | --- |
| Athlete confirms a phase transition whose phase has a different lead | Changes on the effective date (X2–X3) |
| Athlete confirms a new or revised season | Changes |
| A phase passes its planned end with no transition confirmed | Unchanged: the phase stays current (`v_phase_state`) |
| A lift on an endurance-led day, or a run on a strength-led day | Unchanged: the session shows in its own slot (T6, T7) |
| Launch, sign-in, update, offline, a new device | Unchanged. Offline uses the last-known lead from the device cache. |
| Time of day, days since the last session, the last screen used | Never read |
| Exit gates pass | Unchanged. The verdict proposes; it never moves the athlete (X1). |

Nothing time-based reverts focus. There is no "you seem to be running more"
nudge.

## 3. What the lead changes, and what it never changes

### 3.1 Leans

- **Today:**
  - The lead's planned session is the hero card, with the filled button.
    The lift's button is "Go". The run's is "Open run", because runs are
    started on the watch.
  - The lead slot comes first even when it is empty ("Nothing planned
    today").
- **Today at-a-glance:** Load first, then the lead's line (decision 2).
  - Strength focus: Load · Strength · Legs · Feel.
  - Endurance focus and balanced: Load · Legs · Strength · Feel, which is
    training-picture §3.1's order.
- **Week (top of the Program tab, decision 4):**
  - Within a day, the lead's session is listed first.
  - The totals put the lead's row after Load.
- **Trends:** Load first in every lead, because it is cross-modality. Then
  the lead's card.
- **Record:** opens on the lead's segment (Strength, Endurance or Body).
  Balanced and no focus open on Strength.
- **Mac dashboard:** the lead's session card first. Trends cards in the same
  order as iPhone.

### 3.2 Never forgets

- **The maintained modality always has a line on Today.**
  - The line shows its planned session, or "Nothing planned today".
  - It shows this week's count against the athlete's own `weekly_minimums`,
    as two counts ("Runs this week 1 · your minimum 2"). It is never a
    ratio, a bar or a percentage.
  - A chevron opens its history in one tap.
- **Its sessions appear in Week and in the activity list** in full.
- **Its Trends card is always on the page.** Only its position changes.
- **Guardrails win placement.** A guardrail or red flag from either side
  takes the verdict row by training-picture §3.1 precedence (rows 1–4 are
  safety). It carries the danger rail on the line it points at, above the
  lead's hero (T8). The lead does not soften or reorder safety.

### 3.3 Never changes with the lead

- **Tab set and order (decision 3):** TRAIN · PROGRAM · RECORD · TRENDS on
  iPhone in every lead. The app opens on Train.
- **Mac sidebar:** Today · Week · Program · Record · Trends · Season · Coach.
- **Theme and accent.**
  - There is no per-modality retheme.
  - Modality is marked by shape: square = lift, circle = run; filled = done,
    outline = planned.
  - Two chart-only colour aliases are proposed (decision 9).
- **Content.** Both modalities are on every surface. The lead changes order,
  never what is shown.

### 3.4 Today, session by session

- **Strength focus:**
  - The lift is the hero.
  - The run line sits under it.
  - A Garmin run that arrives lands in the run slot, with inline one-tap RPE
    (T7).
- **Endurance focus:**
  - The run is the hero, showing its steps, one target type and the receipt
    (§5.3).
  - The lift line sits under it.
  - An added lift shows done in its own slot. Today does not reorder (T6).
- **Balanced:**
  - Whatever is planned is the hero.
  - On a double day, both sessions get equal cards with filled buttons. They
    are ordered by planned time if both have one, else lift first
    (decision 5).
  - The 3 h / 6 h separation line shows its evidence levels (adaptive §7,
    concurrent training).
- **Unplanned sessions** are tagged "Added today".
- **A past planned day with no session** reads "planned, no session". It is
  never "missed" (`AGENTS.md`, day state).

## 4. The transition moment

1. **Proposal (X1).** Exit gates pass, so the verdict row 7 reads "Ready to
   move to {next phase}." and points at the season card. The card lists the
   gates as facts and counts ("Sessions done 11 of 12"). Nothing has changed
   yet.
2. **Confirm or decline (X2, M6).** One sheet shows:
   - what changes (which session leads Today, the Record default, Trends
     order);
   - what stays (both modalities, tabs, history, minimums);
   - the effective date, which defaults to today and can be changed
     (decision 7).
   
   The actions are "Move to {phase}" (`confirm_phase_transition`) and
   "Not yet".
3. **After confirming (X3).** Today re-lays out once. A one-time,
   dismissible note explains why. It is not a toast that vanishes.
4. **After "Not yet" (X4).** Focus is unchanged.
   - The proposal is dismissed. Where it is a coach proposal row, this sets
     `phase_transitions.dismissed_at`.
   - The verdict stops pointing at it, and the season line stays quietly
     available.
   - No repeated prompt (decision 6).
   - Where row 7 fires from gates alone, there is no row to dismiss. The
     app records the answer as a skipped `report_prompts` row of kind
     `phase_advance` naming the phase (#156), not a new per-user setting.
     Either way, `training_picture_today` stays quiet for that phase until a
     new gate passes or a new phase run starts (decision entry "Row 7 stays
     quiet after Not yet (#156)").

## 5. Garmin views (ST-176)

### 5.1 Activity list (G1, M4)

- **Each row shows:**
  - date;
  - sport;
  - duration;
  - distance;
  - ascent and descent as two numbers;
  - RPE or "unrated";
  - source ("Garmin", "file import").
- **Duplicates.** One row per effort. When both sources hold it, a
  "2 copies" marker names the copy that counts, by fidelity (athlete's
  original FIT > Garmin API FIT > GPX/TCX > summary) (decision 12).
- **Week headers** are counts and sums. An unknown descent is stated ("+ 1
  unknown") and never folded into the sum.
- **"Import a file"** lives at the foot of the list (Mac) and in the list
  menu (iPhone).

### 5.2 Activity detail (G2a–G2c, M4)

- **Header:** name, time, device and "From Garmin" (or the file's origin).
- **Route map:** drawn as an illustrative placeholder tagged "route storage
  undecided (ST-177)" (decision 10).
- **Summary:**
  - time and moving time;
  - distance;
  - pace, described on trail;
  - HR with its source;
  - power by source.
  
  The athlete's chosen power source is primary. The other source is shown
  here only, labelled and never mixed (training-picture §4.5).
- **Ascent and descent** are separate. The source's descent and the smoothed
  `v_activity_descent` value are shown side by side.
- **Charts:** HR, pace, elevation and power share one time axis and one
  scrubber, with a readout line.
- **Laps table:** time, km, pace, HR, ↑ and ↓ per lap.
- **Time in zone:**
  - one neutral fill;
  - a basis line (AeT and its confirmation date, LTHR);
  - domain minutes (moderate, heavy, severe).
- **The athlete's notes** (`activity_annotations`, ST-111):
  - fuel as g, g/h over moving time, and gut;
  - shoes, with mileage from `v_gear_mileage`;
  - HR source (chest strap, wrist, arm band, none, or not said);
  - a free note.
- **RPE:** one tap, shown with the time it was recorded ("29 min after").
  A late rating is stored with its real time.
- **Planned effort:** the effort it fulfilled ("matched automatically ·
  change"), with its delivery receipts.
- **Attribution footer** naming Garmin as origin.

### 5.3 Receipts

A receipt claims only what was proven:

| Receipt | When it shows |
| --- | --- |
| "Copied to your watch" | The USB delivery (ST-99) succeeded |
| "On your watch · step targets found in this file" | The activity's FIT `workout_step` messages show the targets, or the athlete confirmed |
| "Sent to Garmin Connect, targets stored" | Training API delivery |
| "Arrived without targets" | The workout reached the watch without its targets |

### 5.4 Wellness (G4a–G4b, M5)

- **Signals:** sleep duration, resting HR, overnight HRV and weight. Each is
  its own trend, each labelled with Garmin as origin.
- **Counts and bands.** Each shows a 7-day mean with its count against the
  athlete's own 28-day band, which also carries its count.
- **Weight origin.** Weight marks each reading as Garmin scale (●) or typed
  by the athlete (○).
- **No composite.** There is no readiness score, sleep stages, Body Battery
  or Training Status. The page says so.

### 5.5 Empty and partial states

| State | Frame | What it says |
| --- | --- | --- |
| No GPS (treadmill, indoor) | G3a | No map, and the space says why. Ascent and descent "not recorded indoors (not zero)". The elevation row says so instead of drawing a flat line. |
| No HR | G3b | HR row and time in zone "not evaluable". The run is never folded into easy (training-picture §4.1). Session load is unaffected. |
| Descent unknown | G3c | "unknown", never 0 (NULL is unknown, never flat). Week totals become a floor and say so (W2, G1). |
| Backfill running | G3d, G4b | The list works while history imports and says how far back it has reached. Wellness shows small counts and "not enough nights yet" instead of a band. Nothing is estimated. |

### 5.6 Never drawn

These are absent from every frame:

- Garmin Training Status;
- Body Battery;
- load ratio (acute:chronic or any other);
- any composite or readiness score;
- any band or colour zone on load;
- the gap between the load lines as a number;
- predicted finish times (decision 11);
- adherence percentages;
- a "missed" label.

## 6. Shared constraints, as drawn

| Constraint | How the frames meet it |
| --- | --- |
| Planned vs done is two counts | "Lifts planned 4 · done 1 · to come 3"; minimums as "1 · your minimum 2" |
| A deviation is never failure | "planned, no session", "Added today", a short week shown as plain counts |
| Garmin attribution | "Garmin" source on every list row, wellness tile and detail header; footer on detail |
| Colour from role tokens | Token blocks are copied from `pwa/src/styles.css` at build time (`build.mjs`); app UI inside each device uses only tokens |
| Light and dark | Every frame is rendered in both |
| Type ≥ 11 px, controls ≥ 44 px | `check.mjs` on every rendered frame, SVG text included after scaling (section 7) |
| WCAG AA | `check.mjs` measures every text run against its composited background in both themes; chart bars use `--control-border-color` (3:1 by design) |

**Known simplification.** Training-picture §3.4 shades the running segment of
the load bars by domain minutes. These frames draw it in one fill. The rule
stands, and TP-15 draws it.

## 7. Self-review

Each frame was checked against the brief.

**Automated:** `node docs/design-log/2026-12-08-native-frames/check.mjs`. It
exits 1 on any violation. Over all 76 rendered frames it checks:

- text at least 11 px, measuring computed font size, and SVG text after
  viewBox scaling;
- controls at least 44 × 44 px (604 controls);
- WCAG AA contrast for 4,240 HTML and SVG text runs, each against its
  composited background.

Current result: 0 problems, with the lowest text contrast at 4.76:1. The first
run found scaled chart text on the Mac (8–9 px), a 10 px receipt glyph and a
32 px-wide Edit link, and all three were fixed.

**By hand, frame by frame:**

- **No adherence ratio or percentage.** The only "%" on any frame is the
  e1RM "±5% band", training-picture §3.5's measurement band.
- **No failure framing.** No "missed", "failed" or "behind".
- **Garmin attribution** appears wherever Garmin data shows.
- **The §5.6 terms** appear only in the wellness page's sentence saying they
  are left out on purpose.
- **The maintained modality** is visible on every Today and dashboard frame.
- **Safety sits above the lead (T8).**
- **Unknown descent** is never shown as 0.
- **Colour literals.** App UI inside each device uses only tokens. Literals
  appear only in the board chrome around the frames and in device hardware:
  the iPhone island and the Mac window outline.

## 8. Owner decisions

Each decision comes with a recommendation.

1. **No season.**
   - **Recommend:** a one-time onboarding pick creates a minimal `general`
     season with that lead through `confirm_season`. "Decide later" lays the
     app out as balanced, labelled "No focus set".
   - **Alternatives:**
     - a per-user focus setting (needs a decision entry and a new column);
     - no focus until a season exists.
2. **At-a-glance and Trends order.**
   - **Recommend:** Load stays first, and Strength and Legs swap by lead.
   - This revises training-picture §3.1's "always in this order" for the
     strength lead only. If approved, it is recorded in `docs/decisions.md`.
3. **Tabs.**
   - **Recommend:** one fixed tab set for every lead; the lead sets defaults
     only.
   - **Alternative:** per-lead tab order. It breaks motor memory at every
     transition.
4. **Where Week lives on iPhone.**
   - **Recommend:** at the top of Program.
   - The alternative, a fifth tab, crowds the bar.
5. **Balanced double-day order.**
   - **Recommend:** by planned time when both have one, else lift first.
6. **"Not yet" on a transition.**
   - **Recommend:** it dismisses the proposal. The verdict stops pointing at
     it, and a quiet season line remains.
   - Where the proposal comes from gates alone, TP-5 adds a way to stay
     quiet for that phase (#156: a `phase_advance` prompt, skipped).
7. **Effective date of a confirmed transition.**
   - **Recommend:** today by default, shown in the sheet and changeable
     (backdating is already allowed by `phase_transitions.effective_on`).
8. **Conflicting leads in one block.**
   - **Recommend:** treat the block as balanced and say so on the season
     card. Open a follow-up for a server check that refuses conflicting
     `block_lead` values in one block.
9. **Modality colour.**
   - **Recommend:** two role aliases, `--mod-strength: var(--accent)` and
     `--mod-endurance: var(--info)`, used only in charts and the small
     modality marks.
   - Shape carries the meaning, so colour is never the only signal.
   - Adding them to `pwa/src/styles.css` is a native-time change, not part of
     this PR.
10. **Map before ST-177.**
    - **Recommend:** ship activity detail without a map, or with the
      placeholder, rather than block ST-179 on route storage.
11. **Predicted finish times.**
    - **Recommend:** keep them off these screens, though 2026-12-06 allows
      them as labelled estimates.
12. **Duplicates.**
    - **Recommend:** one row per effort with a "2 copies" marker that names
      the copy that counts. Tapping it shows both.

## 9. Frames and acceptance mapping

### 9.1 Frame index

Every frame is iPhone 393 × 852 or Mac 1440 × 900, in light and dark.

| Group | Frames | Board |
| --- | --- | --- |
| Today | T1 strength · T2 endurance · T3 balanced · T4a onboarding pick · T4b no focus · T5 double day · T6 lift on an endurance day · T7 run on a strength day · T8 guardrail wins | `today.html` |
| Week and Trends | W1–W3 Week per lead (Program tab) · R1–R3 Trends per lead | `week-trends.html` |
| Navigation | N1 Record opens on Strength · N2 Record opens on Endurance, plus the per-lead defaults table | `navigation-transition.html` |
| Transition | X1 proposal · X2 confirm or decline · X3 after confirm · X4 after Not yet | `navigation-transition.html` |
| Entry points | E1 where each Garmin view is reached from, iPhone and Mac | `entry-points.html` |
| Garmin | G1 list · G2a–G2c detail · G3a treadmill · G3b no HR · G3c descent unknown · G3d backfill · G4a wellness · G4b wellness partial | `garmin.html` |
| Mac | M1–M3 dashboard per lead · M4 activity list and detail · M5 wellness · M6 transition sheet | `mac.html` |

Data in the frames is illustrative.

To rebuild and render:

```bash
node docs/design-log/2026-12-08-native-frames/build.mjs
node docs/design-log/2026-12-08-native-frames/render.mjs /tmp/frames
node docs/design-log/2026-12-08-native-frames/sheets.mjs
```

- `build.mjs` writes the HTML boards.
- `render.mjs` writes the per-frame PNGs to an uncommitted directory.
- `sheets.mjs` rewrites the committed contact sheets.

### 9.2 Data each frame needs

| Built | Pending |
| --- | --- |
| `v_phase_state`, `block_lead` / `lead`, `phase_transitions` (incl. `dismissed_at`) | `training_picture_today` (TP-5) |
| `weekly_minimums`, `v_weekly_continuity` | load views and `load_au_est` (TP-2) |
| `v_live_activities`, laps and streams, `activity_copies` | `v_legs_weekly`, `v_wellness_signals` (TP-4) |
| `v_activity_descent` | `v_primary_lift_trend` (TP-3) |
| `activity_annotations`, `v_gear_mileage` | `v_run_domain_time`, `zone_sets` (TP-6) |
| `wellness_daily`, `v_bodyweight`, `integration_status` | `planned_efforts`, `workout_deliveries`, `effort_matches` (adaptive §12) |
| | route geometry (ST-177, ST-178) |

**Native mutations used:**
- `confirm_season` (onboarding pick);
- `confirm_phase_transition`;
- a dismissal for "Not yet" (a coach proposal), or a skipped
  `phase_advance` prompt (a gates-only card, #156);
- `record_session_rpe`;
- `annotate_activity`;
- `upload_activity_file`;
- `match_effort`;
- `confirm_delivery_on_watch`.

"Dismiss phase transition" is not yet in native-spec §5's catalogue. Add it
when TP-14 lands.

### 9.3 Acceptance mapping, once approved

| Issue | Frames that become its acceptance criteria |
| --- | --- |
| TP-14 (ST-133) native Today and Week | T1–T8, W1–W3, X1–X4, N1–N2 and the defaults table; M1–M3 and M6 on Mac |
| TP-15 (ST-134) native Trends | R1–R3; the Trends cards in M1–M3 |
| ST-179 activity list and detail | G1, G2a–G2c, G3a–G3d, M4, E1 (map per ST-177) |
| ST-180 wellness | G4a–G4b, M5 |
| ST-101 (the rest: zones, phase timeline, receipts) | Time in zone in G2c and M4, the season strip in M1–M3, the receipts in §5.3 |
