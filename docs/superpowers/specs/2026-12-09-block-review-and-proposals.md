---
status: active
---

# Block review, and role, cost, progression and priority proposals

- **Branch:** `docs/phase5-product-specs`
- **Date:** 2026-12-09
- **Status: Approved 2026-12-24.** The owner accepted every recommendation in
  section 6. Section 10 corrects the design where review found it wrong, and wins
  over the sections it names. Not built yet.
- **Linear:** ST-52. Register: `BE-096` (six live feedback requests: block
  review, fatigue-cost metadata, exercise roles, progression beyond e1RM,
  objective priorities, primary sets); plan
  `docs/superpowers/plans/2026-10-03-feedback-backend.md#be-096`.
- **Builds on** (all merged this week):
  - TP-7 allowed actions and the progression table (`20261208200000`);
  - TP-8 `coach_state` (`20261209030000`, with `20261209120000`,
    `20261209170000`, `20261209190000`);
  - TP-9 provenance and outcomes (`20261209080000`, `20261209160000`);
  - [training picture](2026-12-07-training-picture-and-coach-state.md) §5;
  - roadmap feedback-intake rows, `docs/roadmaps/2026-09-19-consolidated-roadmap.md`
    ("Automated block-level training review" and the four rows after it).

This is docs only. It adds no code and no migration.

## 1. Problem

- **Nothing looks back over a block.** The engine judges today (allowed
  actions), the next exposure (the progression table) and a confirmed
  adaptation's outcome (TP-9). Nothing reviews a finished phase as a whole and
  says what the next one should change.
- **The feedback asked for five things around that review:** qualitative
  fatigue cost, exercise roles, progression evidence beyond e1RM, objective
  priorities, and primary sets for a short day. Several now exist in part
  (roles, benchmarks, A/B/C goals, trims); none is proposed from a review.
- **The acceptance line is strict:** the review names its exact evidence
  window and what is missing, proposes rather than applies, and never invents
  physiology.

## 2. What exists today

| Piece | Where | Use in a review |
| --- | --- | --- |
| `prescriptions.role` (primary, accessory, prehab, optional; NULL = not told) and `suggest_trim` | `20261207040000_prescription_role.sql` | Role proposals; what a short day drops |
| `v_strength_benchmarks`: rep capacity, hold time, unilateral, hop test at a fixed load | `20261207040100_strength_benchmarks.sql` | Progression beyond e1RM |
| Season goals with A/B/C priority; `plan_phases.primary_exercise_ids`, phase kinds, exit gates | `20261207030000` | Objective priorities |
| `phase_transitions`, the only source of phase state; `v_phase_state` | `20261207030100` | The block's exact window |
| `evaluate_phase_gates` with catalogue evidence | `20261209090000` (#109) | Gate results at the block's end |
| `v_strength_fatigue_flags`, fatigue flags as a catalogue rule | `20261209060000` (#155) | Flags raised in the window |
| `v_primary_lifts`, `v_primary_lift_trend`, `v_e1rm` band | `20261208120000` (TP-3) | e1RM start vs end with n |
| `guardrail_allowed_actions`, progression table | `20261208200000` (TP-7) | The only numbers a load proposal may carry |
| `coach_state`, evidence items with ids | `20261209030000` (TP-8) | What the model may cite |
| Provenance columns, `adaptation_evidence_cites`, `adaptation_outcomes` | `20261209080000`, `20261209160000` (TP-9) | The review's provenance and citations |
| `adaptation_proposals`, `season_proposals`, `propose_phase_change` | `20261207080000`, `20261207030300`, MCP tools | The paths a review's proposals take |
| Open-proposal caps | `cap_open_proposals()` (`20261208080000`, `20261208230000`) | One more branch |
| `session_skips`, `set_notes`, `exercise_notes`, `v_weekly_continuity` | various | Skipped movements, notes, counts |
| Fatigue-cost labels, per-set primary marks | — | Do not exist |

## 3. Design

### 3.1 What a block is

- **A block is one phase run on one track:** from the effective date of the
  `phase_transitions` row that started it to the effective date of the next
  one, or today when it is current.
- **On request, a custom window** of up to 16 weeks (decision 1).
- **The window is stated exactly** in every review: from, to, days, time zone.

### 3.2 The evidence: code computes, nothing is recomputed

`block_review_evidence(p_user, p_phase_id, p_from, p_to)`, a
`security_invoker` function checked by `guardrail_assert_caller`, composed
from existing views as `coach_state` is. It returns versioned JSON:

| Section | Contents (counts beside every mean) |
| --- | --- |
| `window` | from, to, days, `tz`, track, phase name and kind |
| `plan` | Per week: planned and done as two counts; skipped entries by exercise (`session_skips`); confirmed disruptions |
| `strength` | Per primary lift: e1RM median and band at start and end with n; benchmarks baseline and latest at the same load; fixed-load bests; fatigue flags with dates; weekly hard sets per muscle |
| `rpe` | Sets rated (n of m), sessions rated (n of m) |
| `notes` | Counts and ids of set, exercise and session notes in the window |
| `running` | Runs, minutes, km, longest run, ascent and descent with unknown counts, domain minutes, withheld runs |
| `feel` | Energy means (n), open episodes, pain checks |
| `adaptations` | Confirmed adaptations in the window and their frozen outcomes |
| `gates` | Gate results at the end, as counts |
| `missing` | Every gap by name (below) |

`missing` always names: unrated sets and sessions (never read as easy),
lifts with fewer than two exposures, benchmarks with no baseline, weeks with
unknown descent, runs withheld by origin, weeks without a check-in, gates not
evaluable, and anything the function could not read.

### 3.3 The review: a frozen document, not an action

`block_reviews`, an owner table:

| Column | Rule |
| --- | --- |
| `phase_id` or custom window, `window_from`, `window_to` | Required |
| `evidence`, `missing` | Frozen at insert, server-built, never typed by the model and never recomputed (the `coach_observations.evidence` rule) |
| `explanation` | The model's text, at most 2,000 characters, citing at least one evidence id (`adaptation_evidence_cites` pattern) |
| TP-9 provenance | `state_doc_sha256`, `state_version`, `prompt_version`, `model_id`, `cited_evidence_ids`; server-set, NULL when not known, never guessed |
| `proposal_refs` | Ids of the proposals filed with it (3.4) |
| `proposed_by`, `created_at`, `read_at`, `dismissed_at` | Owner session stamps `read_at` and `dismissed_at`; content fixed once written |

No delete policy. Open reviews are capped per athlete in
`cap_open_proposals()` (decision 10).

### 3.4 What a review may propose, and the path each takes

Every proposal goes through a path that already confirms, with provenance and
a cap. A review applies nothing.

| Proposal | Path | Confirmed by |
| --- | --- | --- |
| Next block (kind, lead, primary lifts, gates) | `propose_phase_change` | The athlete in the app |
| Objective priorities (goal A/B/C) | `propose_season` revision | The athlete in the app |
| Load or volume for the next block | `propose_adjustment` / `propose_deload`, numbers only from `guardrail_allowed_actions` | The athlete in the app |
| Roles and structure of days | `upsert_program` draft (lands unconfirmed) or `update_planned_workout` with `confirm_change` | Approval in chat, then the existing confirm rules |
| A progression measure beyond e1RM | `set_goal` on a benchmark, after approval in chat | Existing goals rule |
| Fatigue-cost label for an exercise | New `exercise_cost_labels` proposal (3.5) | The athlete in the app |

### 3.5 Fatigue-cost labels (qualitative only)

- **`exercise_cost_labels`**, per athlete and exercise: `local`, `systemic`
  and `eccentric`, each `low`, `moderate` or `high`, plus an optional note.
- **The proposal pattern:** a coach row lands unconfirmed and is invisible to
  every read until the athlete confirms it in their own session; content fixed;
  a revision supersedes; no delete policy; capped.
- **Context, never a number.** No view multiplies a label into load, recovery
  time or readiness. The coach reads labels as words ("you said RDLs leave
  your hamstrings sore for three days: high local cost"), and a trim or a
  separation choice may cite them.
- **Never on `exercises`.** That table never gains a per-viewer column
  (AGENTS.md, Exercise library); the label row may name only an exercise its
  writer can see.

### 3.6 Native UI (frames to draft for approval)

- **Mac, Season › Block review** (desk scale, the primary surface): window
  header, the sections as counts, `missing` given its own panel near the top,
  the explanation, and each linked proposal as its own confirm card.
- **iPhone:** a summary card on the season card ("Block review ready: 6
  weeks, 3 proposals") opening the same sections, stacked.
- **"Review this block"** on the X1 proposal card (native frames §4) and on
  the season card. Never pushed.
- **Exercise detail:** confirmed cost labels as words, with Edit (the
  athlete's own revision).

### 3.7 Coach and MCP

- `review_block` (MCP and in-app coach): the server builds the evidence; the
  model passes the explanation, the cited ids and the refs of proposals it
  filed with the existing tools. Refused when a cited id is absent, when the
  window is malformed, or over the cap.
- `get_block_review` (read) and `propose_cost_label` (proposal only).
- No confirm tool for reviews or labels; confirmation is the athlete's session
  alone (`coachSurface.test.ts` fails if one appears).
- The system prompt: numbers come from the evidence; physiology is never
  asserted beyond what a cited item says; missing data is named, not filled.

## 4. Invariants kept

- **Claude-written programs land unconfirmed; every plan mutation goes
  through a locking function with `confirm_change`** (AGENTS.md, Plans).
- **`v_weekly_summary` is two counts, never a ratio** (AGENTS.md, Plans), and
  no ratio anywhere in the review (training picture §2).
- **Derived metrics only in views; a frozen snapshot is never a current
  metric** (AGENTS.md, Database).
- **`sets.rpe` nulls are permanent** (AGENTS.md, Training record): coverage is
  counted, unrated is never easy.
- **`exercises` never gains a per-viewer column; every MCP read of exercises
  scopes by owner; a row may only name an exercise its writer can see**
  (AGENTS.md, Exercise library; decisions ST-137).
- **MCP identity** (AGENTS.md, MCP server and coach): every tool filters and
  stamps `db.ownerId`.
- **Proposal caps live in the database** (rules, "Subjective capture").
- **Strength never reads endurance** (EB-19): the strength sections read no
  endurance relation; the running section is a separate block of the same
  document, withheld per effort by origin.

## 5. What the PWA keeps

Nothing changes.

## 6. Owner decisions

All answered as recommended, 2026-12-24.

1. **The window.**
   - **Recommend:** a phase run by default; a custom window up to 16 weeks on
     request.
2. **When a review is produced.**
   - **Recommend:** on request (chat or the button) and offered at X1. Never
     automatic, never pushed.
3. **Storage.**
   - **Recommend:** `block_reviews` as a frozen document whose proposals go
     through the existing proposal paths.
   - **Alternative:** one review row holding every proposal inline with its
     own confirm. A second confirm path beside the ones that exist.
4. **Role vocabulary.**
   - **Recommend:** keep the four roles. No new "development" role.
5. **Fatigue-cost labels.**
   - **Recommend:** per athlete, qualitative (`low`/`moderate`/`high` on
     local, systemic, eccentric), proposal and confirm.
   - **Alternative:** a global library attribute set by the seed generator. It
     waits on the shared-edit decision (ST-20) and cannot reflect what one
     athlete reports.
6. **Objective priorities.**
   - **Recommend:** reuse A/B/C goals, phase primary lifts and roles. No new
     priority table.
7. **Progression beyond e1RM.**
   - **Recommend:** `v_strength_benchmarks` only in v1. Athlete-defined
     metrics wait for beta evidence.
8. **Running in the review.**
   - **Recommend:** included, in its own section, from existing views.
9. **Primary sets for a short day.**
   - **Recommend:** out of scope. Roles and `suggest_trim` work per entry; a
     per-set mark needs its own design.
10. **Cap.**
    - **Recommend:** at most 2 open reviews and 10 open cost labels per
      athlete.

## 7. Build order

Migration ranges are TBD, one range per phase, allocated at build time.

| Phase | Work | Depends on |
| --- | --- | --- |
| P1 Evidence | `block_review_evidence`, `missing` names, server vectors, view-perf budget, validate-db (window exactness, unrated never easy, withheld runs) | Decisions 1, 7, 8 |
| P2 Review | `block_reviews`, provenance CHECKs, cap branch, `review_block`, `get_block_review`, coach prompt text, sync registration (`my_plan`), export catalogue | P1, decisions 2, 3, 10 |
| P3 Cost labels | `exercise_cost_labels`, `propose_cost_label`, the athlete's confirm mutation, sync, export | Decision 5 |
| P4 Native | Mac panel, iPhone card, exercise-detail labels, after frame approval | P2, ST-167, TP-14 |
| P5 Acceptance | A real finished block reviewed with the owner | P1–P4 |

## 8. Acceptance criteria

- A review states its window exactly and lists what is missing; a test with
  unrated sets, a withheld run and a lift with one exposure names all three.
- Filing a review changes no program, prescription, goal, phase or label;
  every proposal shows as its own pending card.
- Every number in the review traces to the frozen evidence; an explanation
  citing an absent id is refused.
- No view or tool turns a cost label into a number (validate-db scan of view
  and function bodies).
- An unrated set never counts as easy in any section.
- Another account's private exercise is never named in a review or a label.
- The owner reviews one real finished block and acts on at least one proposal
  through its normal confirm.

## 9. Not in scope

- Applying anything automatically, or a scheduled review.
- Per-set primary marks.
- Athlete-defined metrics.
- Recovery-time estimates, fatigue scores, readiness or any composite.
- Library-wide cost labels.
- Any PWA screen.

## 10. Corrections (2026-12-24)

From the review of PR #214, checked against the code. None changes a decision in
section 6.

1. **The window's end** (3.1). An `extend` does not end a block: it stays in the
   same run. The end is the next confirmed transition on that track that starts
   a run (`start`, `advance`, `repeat`, `restart`, `drop_back` or `skip`), as
   `v_phase_state` already reads it.
2. **Gates** (3.2). `evaluate_phase_gates` measures from the current phase's
   start, and falls back to the planned start for a finished one. P1 adds an
   as-of form that takes the reviewed run's own start and end. The existing
   function is not called for a finished block.
3. **The next block** (3.4). `propose_phase_change` only picks a phase that
   already exists. A block with a new lead, primary lifts or gates is a
   `propose_season` revision; `propose_phase_change` is only for moving to a
   phase already in the season.
4. **Days of a live program** (3.4). `update_planned_workout` with
   `confirm_change` changes the calendar at once, so a review never calls it. Its
   structure proposals are an `upsert_program` draft.
5. **Progress beyond e1RM** (3.4). `set_goal` holds only a target e1RM, and it
   writes at once. v1 names the benchmark in the review's text and files no
   proposal for it. A benchmark goal needs its own table change and its own
   decision.
6. **The no-confirm-tool test** (3.7). `coachSurface.test.ts` does not refuse
   these names yet. P2 adds `confirm_block_review`, P3 `confirm_cost_label`.
