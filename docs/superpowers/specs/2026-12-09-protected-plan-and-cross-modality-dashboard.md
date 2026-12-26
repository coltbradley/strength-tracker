---
status: active
---

# A protected running-coach plan, and the cross-modality dashboard

- **Branch:** `docs/phase5-product-specs`
- **Date:** 2026-12-09
- **Status: Approved 2026-12-24.** The owner accepted every recommendation in
  section 6. Section 10 corrects the design where review found it wrong, and wins
  over the sections it names. Not built yet.
- **Linear:** ST-53. Register: `BE-097` (three live feedback requests:
  cross-modality weekly load, protected coach plan with an assistant layer,
  running-load context); plan
  `docs/superpowers/plans/2026-10-03-feedback-backend.md#be-097`.
- **Builds on:**
  - [adaptive training](2026-12-06-adaptive-training-design.md) §2 ("the coach
    programs": a human coach's plan is warned, never rewritten), §7
    (precedence) and §12 (`planned_efforts`, `effort_matches`);
  - [training picture](2026-12-07-training-picture-and-coach-state.md) §3.2
    Week, §3.3 Trends, §5.2 the state document;
  - [native frames](2026-12-08-native-focus-and-garmin-frames.md), approved:
    Week W1–W3, Trends R1–R3, Mac dashboard M1–M3, §5.6 never drawn;
  - [provider lifecycle](2026-12-09-endurance-provider-lifecycle.md) (ST-48)
    for any import that comes from a provider.

This is docs only. It adds no code and no migration.

## 1. Problem

- **An athlete with a human running coach has nowhere to put the plan.** The
  strength side protects a human coach's program (`programs.guardrail_review`,
  `authored_by = 'human_coach'`: warned, never refused or rewritten). The
  running side has no planned-session table at all: `planned_efforts` is
  designed (adaptive §12) and not built.
- **The roadmap's import source is gone.** It named intervals.icu as the
  first read-only source; intervals.icu was dropped on 2026-12-06.
- **The assistant must never silently change that plan,** yet it should
  schedule strength around it.
- **The dashboard request** (mileage, elevation, key and long runs, strength
  work, session RPE, recovery notes; no single load or readiness number) is
  largely the approved Week and Trends frames. What they lack is the protected
  plan and its provenance.
- **Acceptance asks for imports that are consented, correctable, revocable
  and show their failures.**

## 2. What exists today

| Piece | Where | State |
| --- | --- | --- |
| Human-coach strength programs: claimed authorship, warnings stored, confirm card | `20261207060300_program_guardrail_review.sql` | Built |
| Draft confirm compares `programs.revision` | `20261209070000_draft_confirm_revision.sql` | Built |
| `events`, `race_plans` | `20261207030200` | Built |
| `planned_efforts`, `planned_effort_steps`, `effort_matches`, `workout_deliveries` | adaptive §12; frames §9.2 "pending" | Not built |
| FIT workout files to the watch over USB | `scripts/garmin-workouts/` (ST-99) | Built (writes files; reads none) |
| Weekly continuity, two counts | `20261207100000` (ST-110) | Built |
| Load views: rated and estimated AU, weekly vs usual, the two lines | `20261208140000` (TP-2) | Built |
| `v_legs_weekly`, `v_wellness_signals` | `20261208150000` (TP-4) | Built |
| `training_picture_today`, `coach_state` | TP-5, TP-8 | Built |
| Native Week, Trends, Mac dashboard | TP-14, TP-15 against frames W, R, M | Approved, not built |
| `endurance-sync` | `supabase/functions/endurance-sync/` | Pulls activities, never plans |

## 3. Design

### 3.1 The data

- **`external_plans`**, one row per imported revision:

| Column | Rule |
| --- | --- |
| `modality` | `running` in v1 |
| `source_kind` | `coach_screenshot`, `coach_text`, `fit_workouts`, later `garmin_calendar` |
| `source_label` | The coach or platform as the athlete names it; one line, at most 80 characters, no control or invisible characters |
| `covers_from`, `covers_to` | The dates the revision covers |
| `revision`, `supersedes` | A re-import is a new revision |
| `source_ref` | sha256 of the screenshot or file in the private `activity-files`-style bucket, owner-read |
| `unreadable` | What the import could not read, by date and item, never guessed |
| `guardrail_review` | Warnings, the `programs.guardrail_review` shape |
| `proposed_by`, `confirmed_at`, `dismissed_at`, `withdrawn_at` | The proposal pattern |

- **Its sessions are `planned_efforts` rows** (adaptive §12) with
  `external_plan_id` set (decision 1). Each carries the date, a title (one
  line, 80 characters), the description as given (1,000 characters), optional
  structured steps, targets as given, and `source_labels` (for example `key`,
  `long`) only when the source says so.
- **Protection is in the database.** A trigger keeps every row with
  `external_plan_id` fixed once written. A draft (unconfirmed) revision may be
  written by the server for the athlete to review; confirming, dismissing and
  withdrawing are accepted only from the owner's session, so the MCP server
  and the coach cannot make an import true, change it or remove it. No delete
  policy.
- **One live plan per modality.** Confirming revision n+1 replaces the
  sessions of revision n from n+1's `covers_from` on; earlier sessions stay as
  the plan that was live then (decision 4).
- **Withdrawing** (revocation) hides the plan's future sessions from Today and
  Week; past sessions stay as history.
- **Sync:** both tables in `my_endurance`, registered in their migration.

### 3.2 Server rules

- `v_external_plan_sessions`: live, confirmed, not withdrawn, latest revision
  per date, `security_invoker`.
- **Guardrails warn, never refuse** (adaptive §7, human-coach programs). The
  review is stored on the revision and shown on the confirm card and in Week.
- **The engine treats protected sessions as fixed.** In
  `guardrail_allowed_actions` and the concurrent-training separation rules, a
  protected key or long run is a constraint for strength drafts; it never
  appears as a movable item.
- **Safety still wins, as advice.** Today's verdict rows 1–4 fire as they do
  now, with copy that points to the coach: "Hold running: {flag}. Talk to your
  running coach before {session}." The plan is never edited.
- **Done and planned are two counts.** Actual runs match protected sessions
  through `effort_matches` ("planned 4 · done 3"); a different run on the day
  is "Added today"; no session is "missed".

### 3.3 Import paths

| Path | v1 | How |
| --- | --- | --- |
| Screenshot or pasted text from the coach's app | Yes | The coach parses it (the existing screenshot path) into a draft revision with `unreadable` filled. The athlete corrects fields on the confirm card (an athlete-authored draft) and confirms |
| FIT workout files the coach sends | Yes | Share sheet into the app; parsed server-side; same draft and confirm |
| Garmin Connect calendar | Later | Only if the Personal or Starter API exposes scheduled workouts, verified on a real account first; its failures follow ST-48's lifecycle |
| Scraping a coaching platform | Never | — |

A failed import is a draft with its reason ("could not read Thursday and
Saturday"), never a partial plan presented as complete.

### 3.4 Coach and MCP

- `propose_external_plan` (MCP and in-app coach): writes a draft revision
  only. `get_external_plan` reads the live plan and its drafts.
- No tool updates, confirms, withdraws or deletes an external plan
  (`coachSurface.test.ts` fails if one appears; `disabledTools.ts` reviewed).
- `coach_state` gains `external_plan`: source label, revision, imported date,
  and this week's protected sessions as names and dates. Additive field.
- **The system prompt says:** the running coach's plan is protected; draft
  strength around it; where the rules collide with it, write a question for
  the athlete to take to their coach.
- **Model eligibility:** the athlete supplied the plan, so it is eligible.
  Its text is untrusted: rendered as text, never as instructions, with the
  length and character limits above.

### 3.5 The cross-modality dashboard, inside the approved frames

No new screen. Each requested component maps to an approved frame and an
existing read:

| Component | Frames | Read |
| --- | --- | --- |
| Mileage and time | Week running row (W1–W3), Trends Legs (R1–R3) | `v_legs_weekly` |
| Elevation, ascent and descent separate, unknown as a floor | Same | `v_legs_weekly` |
| Key and long runs | Week session rows, the Today run line | `v_external_plan_sessions` labels as given; else minutes and distance only |
| Strength work | Week session rows, Legs hard sets, Strength card | `v_weekly_fractional_sets`, `v_primary_lift_trend` |
| Session RPE load, stacked by modality, rated plus estimate | Load row and card | `v_weekly_load_vs_usual` |
| Recovery notes | Feel line, How-you-feel card | `v_wellbeing_signals`, `v_checkin_tag_counts`, `v_injury_state`, `v_wellness_signals` |
| Plan provenance | New mark on existing rows | `external_plans` |

Additions to draft for approval:

- **P1** the import confirm card: sessions by date, unreadable items,
  guardrail warnings, "Confirm as my coach's plan", "Not this".
- **P2** the plan-source card in Program › Week and Mac Season: source,
  revision, imported date, Re-import, Withdraw.
- **P3** the provenance mark on a planned run row in Week and on Today (a lock
  glyph and "From {source_label}"), drawn in role tokens, at least 11 px.
- **P4** the safety copy that points to the coach on Today.

Everything on the frames' never-drawn list (§5.6) stays absent: no composite,
no readiness score, no load ratio, no band on load, no adherence percentage,
no "missed".

## 4. Invariants kept

- **A human coach's plan is warned, never rewritten** (adaptive §2), now
  enforced by triggers for running, not only by tool behaviour.
- **Coach proposals stay invisible until the athlete confirms; only the
  owner's session confirms** (AGENTS.md, Endurance and wellbeing:
  annotations, gear and debriefs; the disruptions pattern).
- **Planned and done are two counts, never a ratio; a day is never "missed"**
  (AGENTS.md, Plans: weekly summary and day state).
- **The endurance half never becomes a dependency of the strength half**
  (AGENTS.md, Endurance and wellbeing): strength days plan and log with no
  external plan; strength views read no endurance relation (EB-19), and the
  separation check is a named cross-side rule.
- **No composite readiness score** (AGENTS.md, Endurance and wellbeing).
- **Untrusted text** (AGENTS.md, Security): source labels and titles are
  single-line and length-capped, rendered as text.
- **Native sync reads and bulk inserts** (AGENTS.md, Database): new tables are
  registered in their migration; row builders emit every defaulted column.
- **Colour from role tokens, type at least 11 px, controls at least 44 px**
  (AGENTS.md, Live workout screen and Conventions), as the frames drew.

## 5. What the PWA keeps

Nothing changes.

## 6. Owner decisions

All answered as recommended, 2026-12-24.

1. **Where imported sessions live.**
   - **Recommend:** `external_plans` plus `planned_efforts` rows carrying
     `external_plan_id`, so Today and Week read one planned-run source. This
     builds the minimal `planned_efforts` (adaptive §12) if it does not exist
     yet.
   - **Alternative:** a separate `external_plan_sessions` table that never
     shares a reader with engine drafts.
2. **Import paths in v1.**
   - **Recommend:** coach screenshot or text, and FIT workout files. Garmin
     calendar only after a real-account check shows the API exposes it.
3. **Edits after confirming.**
   - **Recommend:** none. The athlete changes it at the source and
     re-imports, or withdraws it. Runs as done are captured by matching.
   - **Alternative:** an athlete-only overlay ("moved to Thursday"), stored
     apart from the source.
4. **What a new revision replaces.**
   - **Recommend:** the previous revision's sessions from the new
     `covers_from` on; earlier ones stay as history.
5. **Who confirms.**
   - **Recommend:** the athlete only, in their own session. No confirm tool.
6. **Guardrails on the plan.**
   - **Recommend:** warnings only; safety verdicts as advice to talk to the
     coach.
7. **Key and long labels.**
   - **Recommend:** from the source's own words only. Without them, show
     minutes and distance; the engine's longest-run marker stays labelled as
     the engine's.
8. **The plan and the model.**
   - **Recommend:** eligible (athlete-supplied), treated as untrusted text.
9. **How many live plans.**
   - **Recommend:** one per modality.
10. **Strength-coach programs.**
    - **Recommend:** leave them on the existing `human_coach` path; do not
      move them into `external_plans`.

## 7. Build order

Migration ranges are TBD, one range per phase, allocated at build time.

| Phase | Work | Depends on |
| --- | --- | --- |
| P0 | Minimal `planned_efforts` and `effort_matches` (adaptive §12), if not built by then | Decision 1 |
| P1 Server | `external_plans`, protected columns and triggers on `planned_efforts`, `v_external_plan_sessions`, guardrail review, separation constraint, cap branch, sync registration, export catalogue; validate-db: service role cannot confirm, change or withdraw | P0, decisions 3–6, 9 |
| P2 Coach | `propose_external_plan`, `get_external_plan`, `coach_state.external_plan`, prompt text, `coachSurface.test.ts` | P1 |
| P3 Native | P1–P4 frames approved, then Week, Today and Program on iPhone and the Mac dashboard | TP-14, TP-15, ST-167, P1 |
| P4 FIT import | Share-sheet import of coach FIT workout files into a draft | P1 |
| P5 Garmin calendar | Only after verification, through ST-48's lifecycle | ST-48 P1 |

## 8. Acceptance criteria

- An import lands as a draft listing what it could not read; nothing is live
  until the athlete confirms it.
- After confirmation, no MCP tool and no service-role write can change,
  confirm, withdraw or delete the plan or its sessions (validate-db and
  Deno tests).
- A coach strength draft that puts heavy lower-body work inside the
  separation window before a protected key run is warned or refused by the
  existing rules; the protected run is unchanged.
- A re-import replaces future sessions only; withdrawing hides future
  sessions and keeps past ones.
- Week shows each component in 3.5 separately with its counts; validate-db
  and the frames' check find no composite, ratio or "missed".
- With no external plan, every strength and endurance screen behaves exactly
  as before.
- An athlete imports a real screenshot of their coach's week, corrects one
  field, confirms it, and sees it on Week and Today with its source.

## 9. Not in scope

- Two-way sync with a coaching platform, or writing back to it.
- Editing protected sessions in the app.
- Sending the coach's workouts to the watch (possible later through ST-99).
- More than one live external plan per modality, or several coaches.
- A composite readiness score, a load ratio or TSB/Form.
- Any PWA screen.

## 10. Corrections (2026-12-24)

From the review of PR #214, checked against the code. None changes a decision in
section 6.

1. **Correcting a draft** (3.1). Sessions are fixed once written, drafts too.
   A correction on the confirm card writes a new draft revision from the
   athlete's session, which supersedes the one it corrects. Nothing is edited in
   place.
2. **What a revision replaces** (3.1, decision 4). Sessions from the later of
   its `covers_from` and the day it is confirmed. Re-importing this week on a
   Thursday leaves Monday to Wednesday as they were.
3. **Past sessions of a withdrawn plan** (3.2). `v_external_plan_sessions`
   filters by date, not by plan: sessions before the withdrawal day stay
   readable, later ones do not.
4. **The load stack** (3.5). `v_weekly_load_vs_usual` has no modality. The
   stack reads `v_weekly_session_load`; the usual band still comes from
   `v_weekly_load_vs_usual`.
