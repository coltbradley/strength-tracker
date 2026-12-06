# Feedback and historical issue intake, 2026-10-03

Follow-up: all 506 source records are now mapped to the [canonical register](../roadmaps/issue-register.md), with completed implementation checked off and remaining work in the [implementation plan](../superpowers/plans/2026-10-03-feedback-remediation.md). This intake is the earlier proposal snapshot. Current browser reproductions and corrected dispositions are in the [evidence report](2026-10-03-remediation-evidence.md).

Branch: `main`, investigation and proposals only. No implementation branch started.

## Result and scope

The live feedback table contains 54 entries: 44 filed as bugs and 10 as features, all with `resolved_at = null`. Seven were recorded on October 3 between 9:03 and 9:28 a.m. Pacific in the installed iPhone app, build `main+4552678`, during Quads + Laterals. Several older entries repeat today's complaints.

This report groups all 54 feedback entries, proposes a next action for every group, and indexes the earlier numbered audit findings and release-ledger rows in [the source index](2026-10-03-issue-source-index.csv). The index has 506 source records: 54 feedback, 408 audit findings and 44 release-ledger rows. Index rows are records of findings, not a count of current unique bugs. Repeated findings across audits still need semantic deduplication.

Source inspected: local `c3df56ee8426c68c57594937f288b63ddf7fd9d4`; freshly fetched `origin/main` at `260fc9120593923949b890fa75de4de2cdb621e7`. The four new commits concern cloud setup. A scoped diff confirms no differences in PWA, Supabase, audit files, roadmap, decisions or the existing remediation plan. The phone's report establishes its running build at filing time; no current served-build receipt was collected.

Production work was read-only: feedback, the affected session's sets/voids and original prescriptions. No training record, feedback resolution, GitHub issue, remote branch or deployment was changed. GitHub currently returns zero open issues.

## Today's fixes, in proposed order

| Priority | Problem | Evidence and certainty | Proposed change and verification |
| --- | --- | --- | --- |
| 1 | Skipped warmups keep returning | Current source confirms the reset: `onAlreadyWarm` only changes the draft to working; `suggestedKind` and post-log selection count logged warmups without remembering the choice. Same report exists from September 19. | Persist a session-local warmup choice keyed to the exercise entry. Apply it to default type, planned warmup markers and progress. Test Already warm → multiple working sets → switch exercises → reload. Keep manual warmup logging and undo available. |
| 1 | Final superset member records false rest | Helper reproduction confirms `roundPlacement({progress:2}, {progress:3,finished:true})` returns `secondOfRound:false`. The earlier second member returns true. Today's final ATG set is linked to the three-set superset prescription and stores 253 seconds, measured from the previous ATG round end. Its preceding Goblet set was only 96 seconds earlier; neither interval belongs as rest on that second member. | Use round position as well as finished/skipped state. The final second member must have null actual rest; a genuinely later tail/extra set may have actual rest. Check equal targets, unequal tails, reverse order, skipped partners and circuits. Do not rewrite historical append-only rows. |
| 1 | Weight/rep corrections seemed unsaved | Today has 25 raw set rows: 24 live, one voided. One earlier Side Plank set has a replacement at the same index/time; its load/reps did not change. No Goblet/ATG correction void or replacement exists in the server record. Missing intended values and phone-local queue/draft evidence prevent concluding that a submitted correction was lost. | Name exercise, set number and recorded values in the correction action; distinguish editing the next draft from correcting a logged set. Show the exact replacement receipt. Reproduce both members before/during/after rest and after member switches; verify replacement and void UUIDs on the server. Never invent a repair value. |
| 2 | Active superset exercise unclear | Reported twice today. Current dock names an A1/A2 tag, while the main focus heading remains the canonical first member. Cards show staged draft values, including a member marked done, which can confuse proposed and logged values. | Name the active exercise beside its A1/A2 tag at the dock; label each member's next draft separately from its last logged result. Make selection unmistakable beyond color. Preserve the existing member-by-member logging model. |
| 2 | Cramped rest and overlapping scrolling | Reported today and September 30 at 402×812 CSS viewport. Source has an outer `session-scroll`, an inner `focus-middle`, and a sticky dock with a negative gutter offset. These are inspection leads, not a reproduced geometry failure. | Reproduce in portrait and landscape with rest, superset, long names, enlarged text and keyboard. Give each state one clear scrolling region; keep the dock and safe area outside content overlap. Prefer a compact rest clock, exact last-set card and named next exercise. Capture bounding rectangles and screenshots before/after. |
| 3 | Settings/report icons feel out of place | Today's report; settings uses a Unicode gear in `App.tsx`. | Use consistent icon geometry/size and accessible names, retaining at least 44px targets. Review alongside the header layout, not as a new navigation system. |

Source anchors: [Session.tsx](../../pwa/src/screens/Session.tsx), especially suggestedKind, post-log type selection, warmupChoice, roundMiddle and renderDock; [sessionFocus.ts](../../pwa/src/lib/sessionFocus.ts), roundPlacement/circuitPlacement; [SupersetRound.tsx](../../pwa/src/components/session/SupersetRound.tsx); [styles.css](../../pwa/src/styles.css), session-scroll, focus-middle and focus-dock.

The final-round rest defect is observed in the stored record and reproduced at the helper boundary. The warmup cause is confirmed by source tracing, with a full interaction regression still required. A warmup-only skip must not mark working sets skipped or create fake logged sets. Layout and correction-loss claims remain partly unverified.

## All feedback groups

Each row's numbers correspond to the numbered feedback rows in the source index. “Implemented” means current source contains the path, not that the affected phone/client has accepted it.

| Group | Feedback rows | Current disposition | Next action |
| --- | --- | --- | --- |
| layout | 1, 7, 8, 9, 12, 30 | Reported current | Reproduce portrait/landscape, scrolling and safe-area geometry on the reported installed iPhone; then correct scroll/dock ownership. |
| warmup | 2, 31 | Source-confirmed current | Persist a session-local warmup-skip choice and use it in every next-set/default/progress path. |
| superset clarity | 3, 10, 13 | Reported current | Name the active exercise in the dock, show round/member state, distinguish saved sets from staged values. |
| correction confidence | 4 | Unknown save failure; server receipt checked | Show the exact exercise and set being corrected, separate next-set changes, and prove replacement/void UUIDs on readback. |
| rest sequencing | 5 | Helper defect reproduced | Distinguish the final second member from a later independent tail set; keep round completion and rest calculation in sessionFocus. |
| icons | 6 | Reported current polish | Use one consistent icon style and size with accessible labels. |
| load and plates | 11, 14, 16, 32, 42, 46 | Implemented fixes; reported result not accepted | Validate typed load, unit staging, base weight and diagram total together on the affected phone before closing. |
| rest presentation | 15, 34, 48 | Implemented features; UX acceptance outstanding | Use a compact rest scene with next exercise named, saved-set actions and one clear return-to-log transition. |
| future day | 17 | Product decision: current source and tests intentionally permit UPCOMING do-now | Decide whether to retain the explicit early-start action or require rescheduling first. Preserve past/missed recovery separately. |
| extra sets | 18, 33 | Implemented; acceptance outstanding | Verify + Extra set and Next exercise/Finish are reachable, including after a final-set rest. |
| full program | 19 | Implemented fix; acceptance outstanding | Verify all confirmed dated programs appear, plus earlier/later browsing and undated program selection. |
| notes | 20, 35, 47 | Implemented; acceptance outstanding | Verify Note targets the last live set during rest and after correction, with owner-bound durable save. |
| block review | 21 | Phase 4 product candidate | Define an explicit block window and review evidence, missingness and RPE coverage; propose changes for approval. |
| fatigue metadata | 22 | Phase 4 product candidate | Keep qualitative coach-curated context; do not turn labels into a physiological score. |
| role metadata | 23, 43 | Phase 4 product candidate | Define a small role vocabulary and a visible trimming decision before adding metadata. |
| progression | 24 | Phase 4 product candidate | Define rep/timed/unilateral metrics separately and keep derived metrics in SQL. |
| cross-modality | 25 | Phase 5 product candidate | Require trustworthy endurance imports and show components separately. |
| protected coach plan | 26 | Phase 5 product candidate | Preserve external source/provenance; assistant proposes complementary changes without rewriting source. |
| objective priorities | 27 | Phase 4 product candidate | Define primary/secondary/development priorities and how conflicts are resolved. |
| endurance | 28 | Phase 5 product candidate | Verify pagination, correction reconciliation, consent, scheduling, revocation and failure visibility before UI expansion. |
| memory editing | 29 | Implemented; live acceptance outstanding | Exercise owner-scoped update_memory/forget in the affected MCP client, then close only on acceptance. |
| subjective trends | 36 | Partial implementation; product acceptance unknown | Use existing bodyweight, energy and free-text check-ins; verify coach reads together, avoiding additional required form fields. |
| completion summary | 37 | Implemented; acceptance outstanding | Verify Train shows completed state, set/time summary and distinct appearance only after ended_at. |
| plan vs actual | 38 | Implemented; acceptance outstanding | Verify get_session_diff reads actual sets and skip context for a real completed session. |
| how-to | 39, 51 | Implemented editing/display; content coverage unknown | Verify Focus More > How to and owner-scoped custom exercise instructions; review missing custom instructions explicitly. |
| sync recovery | 40 | Implemented safeguards; incident acceptance separate | Fault-inject storage/auth/network failures, then prove local durability and exact server UUIDs after replay. |
| rests and individual skips | 41 | Partial implementation; individual-set skip unresolved | Verify MCP rest_seconds support; define skipping one prescribed set separately from exercise/warmup skips and from a logged set. |
| coach notes/menu | 44 | Implemented changes; acceptance outstanding | Verify one session header and reachable coach cues/How to on phone; remove any repeated heading. |
| next-set and offline feedback | 45 | Partial implementation; warmup defect current | Verify next-set selection and offline feedback queue; include warmup skip persistence in that flow. |
| exercise skips/base weight | 49 | Implemented; acceptance outstanding | Verify exercise skip, base-weight override, and load-next picture without changing stored total load. |
| one/two dumbbells | 50 | Implemented; acceptance outstanding | Verify load_entry and single/pair convention in settings, editor, display and stored total. |
| platform timer | 52 | Feasibility/product decision | Research native timer surfaces and platform requirements; keep PWA notifications/rest clock independent. |
| test feedback | 53 | Intake test, not a defect | Record successful feedback delivery; no product fix needed. |
| reschedule/MCP bulk | 54 | Implemented fixes; acceptance outstanding | Use update_planned_workout scheduled_date for existing days; verify row-builder defaults and do not rewrite confirmed programs. |

## Existing fixes to validate instead of rebuilding

The October 1 remediation is merged into the inspected main history. It covers database history/grants, auth/cache ownership, deterministic queue errors, timed-set readback, failed-read logging guards, circuit rest, Finish draft protection, note precedence, structured plan copies, exports, history errors, honest discard outcomes, plan save/lock behavior, coach recovery, and accessibility.

The source index labels these “implemented per merge/decision; fresh acceptance required”. It does not resolve their live feedback automatically. Particular stale records include:

- A-98 still says exports are incomplete, while `11198ed` implements CORE-10/UI-04.
- The remediation plan header says pending push, while main has the integration merges.
- CORE-5's old dead-connection finding has blocking/terminated/rejected-open recovery in current `db.ts`.
- Earlier browser audit findings were taken against `902266d`, before those remediation merges.
- The release roadmap and ledger include older acceptance snapshots. Read their dated proof, not just their open/closed label.

The source index retains September 19 A-numbers, September 23 G-numbers, October 1 repository findings, all three deployed UI audits, and the release-ledger rows. Historical records without a fresh source mapping remain “unknown; re-check before implementation”, with a link to their original diagnosis and verification proposal. They have been taken into the intake, not independently reproduced in this pass.

## Remaining work beyond today's session bugs

The existing remediation plan explicitly leaves these areas:

- Shared seeded-exercise edit policy (MCP-1): audit fields and coach-token refusals exist; who may edit shared rows still needs a product decision.
- Alert sweep operation (A-137/A-138): requires fresh live scheduler, delivery and operator-alert receipts. Do not call an old missing-secret snapshot current.
- Deferred repository P3 list: DB-8..DB-12 (DB-11 has later remediation), MCP-7/14/15/16/18, EDGE-6/7/9/10/11/13/14/15, INFRA-4..7, CORE-7/8/9/11/13, SESS-8/10, PLAN-3/8/12/13/15. The list is itself historical; verify each before fixing it.
- Integration-review follow-ups: device-clock trust in `storedSessionIsLive`; notes edited during this mount keep local precedence through `notesTouchedRef`; chunk-capped last-time reads may fall back to older sessions.
- Phone, offline, two-account, two-device, push and coach/MCP acceptance remain separate from unit test results.

Future-workout starts are intentionally allowed and tested by `canDoWorkoutNow("UPCOMING")`, despite the September 24 feedback asking to remove them. Retaining an explicit early start versus requiring rescheduling is a product choice, not a justified automatic bug patch. Keep past/missed recovery separate.

Individual-set skipping is not the same feature as exercise/warmup skipping. The mixed feedback row should remain open until its intended behavior is defined and tested.

The feature requests for block reviews, role/fatigue labels, wider progression and objective priorities are Phase 4 candidates; protected coach plans, endurance context and cross-modality dashboards are Phase 5. They are included here with proposals. Building all of them as part of a session bug patch would create a much larger product change. Native timer surfaces also require a platform feasibility decision.

## Execution and closure

1. Land warmup-choice persistence and final-round rest fixes as separate tested changes.
2. Reproduce correction/member selection with recorded intent and exact receipts; fix whichever boundary fails.
3. Verify and adjust session layout and superset labels on the reported phone dimensions, then review on the installed iPhone.
4. Validate the already-implemented feedback groups rather than building duplicate paths.
5. Re-check remaining historical audit items by area, deduplicate them against current fixes, then make bounded patches.
6. Keep feature proposals and platform/policy decisions explicit.
7. Mark feedback resolved only after the required acceptance evidence. A passing test, a code merge and a live result are different evidence.

Rollback for proposed client fixes is a source revert and normal new build. No storage wipe, database replacement or destructive migration is proposed. Historical rest values remain untouched.

## Work-in-flight reconciliation

Fresh fetch succeeded. The inventory script's internal fetch/gh lookup failed under its sandbox, so its warnings do not supersede the successful separate fetch and GitHub check.

Possible matches include `origin/feat/live-workout-d`, `origin/cursor/fix-lb-display-unit-f781` and `origin/cursor/phase-1-audit-assessment-a6ec`. Their old branch heads contain unique commit hashes. The live-workout branch is 214 commits behind main and would remove later dark-theme and correctness changes if treated as the integration base. Main contains the Version D port and follow-up fixes. The Cursor unit patch's intent is also present in current main (`inputUnit = unit`, staged load formatting and single load derivation).

No branch cleanup or merge was performed. Use latest main as the candidate base only after confirming no newly active session-remediation work has appeared; do not port an old whole branch over it.

## Verification performed

- Read-only live feedback and affected-session/prescription SQL, including void status and prescription-linked final-round rest.
- Fresh fetch, topic/path work inventory, remote plans/specs search, matching-branch comparison and current GitHub open-issue read.
- Scoped diff of local main against latest origin/main: no app/backend/audit-authority changes.
- `npm --prefix pwa test -- src/lib/sessionFocus.test.ts src/lib/corrections.test.ts`: 41 tests passed in the run that also named a nonexistent third file; only these two actual files were collected.
- `npm --prefix pwa test -- src/screens/Session.focusD.test.tsx src/screens/Session.superset.test.tsx src/screens/Session.regressions.test.tsx`: 49 tests passed.
- Bundled current `sessionFocus.ts` into a temporary file and executed ordinary-second/final-second/tail inputs. Final second incorrectly returns `secondOfRound:false`. Existing test “a finished or absent partner means every set is its own round” expects that result.
- No new production fix, browser geometry reproduction, installed-phone interaction, provider import, live push delivery or full test suite was run.
