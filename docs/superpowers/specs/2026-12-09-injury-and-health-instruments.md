---
status: active
---

# Injury and health instruments: next-morning, OSTRC, red flags, cycle

- **Branch:** `docs/phase5-product-specs`
- **Date:** 2026-12-09
- **Status: Approved 2026-12-24.** The owner accepted every recommendation in
  section 6. Section 10 corrects the design where review found it wrong, and wins
  over the sections it names. Not built yet.
- **Linear:** ST-32. Register: `HEALTH-INJURY-SCOPE` (source A-160); plan
  `docs/superpowers/plans/2026-10-03-feedback-platform.md#health-injury-scope`.
- **Builds on:**
  - [adaptive training](2026-12-06-adaptive-training-design.md) §7
    (precedence: red flags and pain first) and §9 (event-driven asks);
  - [training picture](2026-12-07-training-picture-and-coach-state.md) §3.1
    (verdict rows 1, 2 and 4), §3.6 (How you feel) and §6.4 (screening);
  - `docs/rules/endurance-and-wellbeing.md`, "Subjective capture" and "REDs
    screening".
- **Companion:** [subjective prompt flow](2026-12-09-subjective-prompt-flow.md)
  (ST-31) delivers the asks; this spec defines what is asked and stored.

This is docs only. It adds no code and no migration.

## 1. Problem

- **The server half is built; nobody can reach it.** The tables and views for
  OSTRC, pain checks, red flags and cycle tracking have existed since
  `20260907040000`, and `guardrail_safety` and the Today verdict already read
  red flags and pain. No screen writes `symptom_reports`, `red_flags`,
  `cycle_context`, `cycle_events` or a next-morning `pain_checks` row (A-160).
- **What works is narrow.** The PWA's check-in sheet opens, matches and closes
  a pain episode (`pwa/src/lib/checkins.ts:180-218`,
  `CheckInSheet.tsx:137`). That is optional injury tagging, not the
  instruments, and the register says not to equate the two.
- **The OSTRC item text is unverified.** The `symptom_reports` comment and
  `docs/endurance-research.md` (open question 1) say the v2 wording was
  reconstructed and must be checked against Clarsen 2020 before it ships.
- **Persistence has no surface.** `v_symptom_episode_state` flags three
  consecutive weeks in one region, the clinically meaningful signal, and
  nothing shows it.
- **Native has no body capture,** and there are no server mutations for any of
  these tables (`mutation_versions` holds bodyweight only).

## 2. What exists today

| Piece | Where | Notes |
| --- | --- | --- |
| `symptom_episodes` (region 1–60 chars, side, opened/closed) | `20260907040000` §3 | Owner RLS, no delete policy |
| Coach-proposed episodes, athlete confirm, `v_injury_state`, `v_symptom_episode_state`, `v_injury_proposals` | `20261206020000_injury_history.sql` | Trigger refuses a confirmation not from the owner's session |
| `symptom_reports`: `instrument` `ostrc_o1`/`ostrc_o2`/`ostrc_h2`, q1–q4, `recall_end`, one per episode per week | `20260907040000` §3 | Ordinals stored raw |
| `v_ostrc_severity`: 0–100 per instrument version | same, views | A scoring fix is a `CREATE OR REPLACE` |
| `pain_checks`: phase `during`/`post`/`next_morning`, NRS 0–10, episode, session or activity | `20260907040000` §4 | Insert and select only |
| `red_flags`: five booleans, CHECK at least one true, `referred_at`, `referral_acknowledged_at` | `20260907040000` §5 | Any single one refers |
| `cycle_context` (status, typical length) and `cycle_events` | `20260907040000` §3b | Opt-in, deletable |
| `v_cycle_screen`: long gap since a period for someone whose status makes that unexpected | `20260907040000` views | Refers; read by nothing |
| `gr_red_flags`, pain rules in `guardrail_safety` | `20261207060100`, `20261209050000` | Red flags stop running; pain holds a side |
| Today verdict rows 1 (red flag) and 4 (pain or worse next morning) | `20261208170000_tp5_today_verdict.sql` | Built |
| `screening_answers` (incl. the sensitive menstrual item), `screening_catalogue()` | `20261209010000_reds_screening.sql` | The item-catalogue precedent |
| `v_event_ask_today` arms `next_morning_pain` and `ostrc_weekly` | `20261207080100` | No delivery (ST-31) |
| MCP `get_injuries`, `propose_injury_episode` | `supabase/functions/mcp-server/tools/` | Read; propose only |
| Sync: every table above in `my_body` | `20261208010000` | Synced to native |

## 3. Design

### 3.1 The instruments

| Instrument | When | Stores | Read as | Refers when |
| --- | --- | --- | --- | --- |
| **Pain now** ("Anything hurt?") | Offered after Finish (lift) and in the post-run sheet; any time from Record › Body | `pain_checks` phase `post` (or `during`), NRS, region matched to an open episode or a new one | Raw NRS per episode | Feeds verdict row 4 as today |
| **Next-morning** | Asked the morning after a pain check (ST-31 `next_morning_pain`) | `pain_checks` phase `next_morning`, same episode, `prompt_id` | Next-morning trend: the raw points, never smoothed into a score | Worse next morning: row 4 |
| **OSTRC weekly** | Asked while a confirmed episode is open and unreported for 7 days; also any time from the episode screen, one per recall week | `symptom_reports`, `instrument = 'ostrc_o2'` (decision 1) | Answers in words, the OSTRC case definition, consecutive weeks | Three consecutive weeks in one region (persistence, not intensity) |
| **Red flags** | Asked on the triggers in decision 3; always available on an episode | `red_flags`, one boolean per item, only when at least one is yes | Each item by name; never a count | Any single yes: verdict row 1 until acknowledged |
| **Cycle** | Opt-in in Settings › Body; events from Record › Body | `cycle_context`, `cycle_events` | Event list and own typical length | `v_cycle_screen` (decision 7) |

- **Every item is optional.** A half-answered OSTRC is impossible by schema
  (q1–q4 are NOT NULL), so the sheet saves only when all four are answered
  and otherwise records nothing; skipping the ask is ST-31's skip.
- **"Nothing hurts" writes nothing.** No zero-pain rows are invented to fill a
  chart.

### 3.2 One catalogue for wording and scoring

`health_instrument_catalogue()`, a pure SQL function on the
`screening_catalogue()` pattern, returns per instrument and version: item
text, options, the scoring version `v_ostrc_severity` applies, and the
referral copy. Native renders the sheets from it (an RPC cached with its
as-of time), so the words a person answered and the scoring applied to them
share one version. A wording change is a new version, never an edit.

### 3.3 Mutations

Queued, in the `mutations` schema as `app_mutator`, identity only from
`auth.uid()`, client UUIDs, `on conflict do nothing`:

| Mutation | Writes |
| --- | --- |
| `record_pain_check` | `pain_checks`; opens or matches the episode (port of `checkins.ts` matching); optional `prompt_id` |
| `report_symptom` | `symptom_reports` for one episode and recall week; optional `prompt_id` |
| `record_red_flags` | `red_flags` (at least one yes); optional `prompt_id` |
| `acknowledge_referral` | `red_flags.referral_acknowledged_at`, owner session only |
| `open_symptom_episode`, `close_symptom_episode` | Episode rows; only the athlete closes one |
| `confirm_injury_proposal`, `dismiss_injury_proposal` | The ST-108 confirmation, through its existing guard |
| `set_cycle_context`, `log_cycle_event`, `delete_cycle_event`, `stop_cycle_tracking` | Cycle rows; the last two hard-delete (the tables' own delete policies) |

All are registered in `mutation_versions`, added to the native catalogue's
Body group (native spec §5) and to the regenerated write inventory.

### 3.4 Reads

- Lists come from the synced tables in `my_body`.
- Derived reads (`v_ostrc_severity`, `v_symptom_episode_state`,
  `v_injury_state`, `v_cycle_screen`) are RPC and cache with an as-of time
  (native spec §6). Nothing derived is stored on a device.
- **Episode screen:** region, side, opened, state (active, quiet or closed;
  quiet is silence, not recovery), next-morning points, OSTRC weeks as the
  athlete's answers plus the case definition, consecutive weeks, any open
  referral.

### 3.5 Coach

- Reads what it reads today: `get_injuries`, `coach_state.safety` (open
  episodes, red flags, pain trend), plus OSTRC persistence (consecutive weeks).
- Writes none of these tables. It may still propose an episode
  (`propose_injury_episode`).
- The memory-extraction pass may arm a `red_flag` ask when the lifter's
  message names pain (decision 3). It arms only; the one-a-day cap bounds what
  injected text could cause.
- Cycle data never reaches the model (decision 6).

### 3.6 Native UI (frames to draft for approval)

- **B1** the optional "Anything hurt?" step after Finish and in the post-run
  sheet. It never blocks Finish.
- **B2** next-morning card and sheet (one row of eleven taps).
- **B3** OSTRC sheet: four questions, the recall week named ("the last 7
  days, to Sunday").
- **B4** red-flag sheet and the referral card, with "I've seen someone about
  it" to acknowledge.
- **B5** Record › Body › Injuries: list and episode detail, "Cleared up".
- **B6** cycle opt-in in Settings › Body, the event log, and "Stop tracking
  and delete".
- Mac: the same screens in Record › Body at desk scale.

## 4. Invariants kept

- **Subjective capture** (AGENTS.md, Endurance and wellbeing): three
  cadences in three tables; every item optional; every rolling mean with its
  count; no composite readiness score; OSTRC scored per instrument version;
  escalation on persistence; red flags are separate booleans; coach-proposed
  episodes invisible until confirmed; cycle data opt-in, never inferred, never
  gates a rule; custom items never gate a rule.
- **Derived metrics only in views** (AGENTS.md, Database): severity and
  persistence stay in `v_ostrc_severity` and `v_symptom_episode_state`.
- **No new delete policies** (AGENTS.md, Hard rules and Security): the only
  deletes are the cycle tables' existing ones.
- **Idempotent client writes and owned queued writes** (AGENTS.md, Offline).
- **The PWA is not a trust boundary** (AGENTS.md, Security): owner-only
  confirmations and acknowledgements are enforced by triggers, as ST-108's is.
- **Untrusted text** (AGENTS.md, Security): `body_region` is athlete text the
  coach reads; it keeps its 60-character CHECK and is returned as data.
- **Screening answers never enter `guardrail_safety`** (rules, "REDs
  screening"); the cycle screen follows the same route (decision 7).

## 5. What the PWA keeps

Its current optional injury tagging, unchanged. No PWA work.

## 6. Owner decisions

All answered as recommended, 2026-12-24.

1. **OSTRC version and wording.**
   - **Recommend:** ship `ostrc_o2` only, with item text verified against
     Clarsen 2020 and recorded in the catalogue before the sheet ships (a
     blocker for P2's OSTRC piece). `ostrc_o1` and `ostrc_h2` stay legal and
     are not asked; illness is a `disruption`.
2. **Show the 0–100 severity to the athlete?**
   - **Recommend:** no. Show the answers, the case definition in words and
     the consecutive-week count. One athlete's week-to-week change (smallest
     detectable change about 35) is mostly noise, and a number invites reading
     it. MCP keeps severity with that caveat.
3. **What arms a red-flag ask.**
   - **Recommend:** (a) the extraction pass when the lifter's message names
     pain; (b) a pain check at a bone-stress-prone site, the site list a
     CONVENTION catalogue row (shin, foot, hip or groin, lower back); (c)
     always available on the episode screen. Red flag outranks OSTRC when both
     are due.
4. **"No" to every red flag.**
   - **Recommend:** recorded only as the ask's `answered_none` (ST-31). No
     `red_flags` row, so its CHECK and "a row is a report of something" stand.
5. **The "Anything hurt?" step.**
   - **Recommend:** after Finish and in the post-run sheet, one tap to skip,
     never blocking. Alternative: only from Record › Body.
6. **Cycle data and the model.**
   - **Recommend:** never sent to any model in v1, not even to the in-app
     coach. Only the athlete sees it.
7. **Where a cycle-screen referral appears.**
   - **Recommend:** Today row 2, beside the screening referral, acknowledged
     by the athlete. Not through `guardrail_safety`, whose `refer` blocks
     phase gates.
8. **Cycle tracking and the screening menstrual item.**
   - **Recommend:** keep them independent, each with its own opt-in. Neither
     is derived from the other.
9. **Closing an episode.**
   - **Recommend:** only the athlete closes one ("Cleared up"); quiet never
     closes it (existing rule, restated for native).

## 7. Build order

Migration ranges are TBD, one range per phase, allocated at build time.

| Phase | Work | Depends on |
| --- | --- | --- |
| P1 Server | `health_instrument_catalogue()`, the mutations in 3.3, `prompt_id` columns (shared with ST-31 P1, same range), owner-only guards for acknowledgement; validate-db: scoring per version, persistence, one-yes referral, no read of cycle tables from any guardrail function | Decisions 1, 4 |
| P2 Native capture | B1–B5 on iPhone and Mac, after the frames are approved | ST-31 P1, ST-167, OSTRC wording verified |
| P3 Cycle | B6, the cycle-screen referral on row 2 | Decisions 6–8 |
| P4 Acceptance | Real use: a pain check, the next morning, two OSTRC weeks | P1–P3 |

## 8. Acceptance criteria

- Every instrument is reachable on the iPhone from its trigger and by hand;
  answers made offline land through queued mutations, linked to their episode
  and, when asked, their prompt.
- A changed OSTRC scoring is a `CREATE OR REPLACE` of the view; validate-db
  scores the same raw answers under both versions.
- Three consecutive weekly reports in one region surface a referral; one bad
  week does not.
- Any single red flag puts row 1 on Today; no view, column or tool counts red
  flags into a number (validate-db scan).
- Cycle tracking is off by default; nothing infers it; stopping deletes the
  rows from the server and, by tombstone, from every device; no rule reads the
  cycle tables.
- No view or column combines instruments into one score.
- The owner completes a pain check, the next-morning ask and two OSTRC weeks
  on a real phone.

## 9. Not in scope

- A daily readiness panel or custom readiness items (both dropped in
  `20260916000000`).
- Injury prediction, risk scores, or any composite.
- Return-to-run `stage_check` asks (need return-to phases).
- The illness instrument (`ostrc_h2`) and clinical diagnosis.
- Any PWA screen.

## 10. Corrections (2026-12-24)

From the review of PR #214, checked against the code. None changes a decision in
section 6.

1. **Weeks** (3.1). `v_symptom_episode_state` counts only reports exactly seven
   days apart, so three weeks with an eight-day gap read as one. P1 gives each
   report the athlete's local ISO week of `recall_end`, one report a week, and
   persistence is three weeks in a row.
2. **"Pain earlier in each run"** (3.1) alone does not refer. The merged rule
   (`gr_red_flags`) answers `warn` for it and `refer` for the other four, and that
   stays. The sheet's copy for it says what to watch, not "see a clinician", and
   it does not reach Today's row 1.
3. **Zero the next morning** (3.1) is stored. A person who was asked and
   answered 0 reported something. "Nothing hurts" still writes nothing when no
   check was asked.
4. **The wording's version** (3.2) is stored with each answer. `symptom_reports`,
   `pain_checks` and `red_flags` gain `catalogue_version`, null on older rows, and
   both the screen and the score read it.
5. **Acknowledging a referral** (3.3). Nothing reads
   `referral_acknowledged_at` today. After it, row 1 stops asking the athlete to
   see someone. `guardrail_safety` still holds running while the flag's episode is
   open: having seen a clinician is not the same as being cleared.
