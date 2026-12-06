# Planning reconciliation evidence, 2026-10-03

Branch: `docs/feedback-remediation`. Current canonical status lives in [the issue register](../roadmaps/issue-register.md); this is the source/test investigation snapshot. Temporary probe paths below are evidence locations from this run, not prerequisites for later implementation. Rebuild permanent regressions from the specified cases.

# Planning reconciliation

Pinned HEAD: c3df56ee8426c68c57594937f288b63ddf7fd9d4
Read-only PWA planning/history/coach implementation reconciliation. Product files unchanged.
35 files,397 tests passed. Isolated defect probes:4files,19tests (includes copied baseline tests); source failure signatures reproduced, not production incidents.
Deno26tests passed. New isolated Plan failure probe passed with9tests (8copied baseline plus1defect witness). Prior PWA35files397tests and prior defect probes4files19tests unchanged.

Implementation statuses only; no production, installed-phone or human acceptance is claimed.

## PL-COPY-FIELDS: Day and template copies preserve prescription meaning
Status: completed_code. Sources: PLAN-1, PLAN-2, A-40.

Source evidence:

- pwa/src/lib/data.ts:530 duplicate selects PRESCRIPTION_COPY_COLUMNS and copies via copyPrescriptionRow; save at778 and apply at823/870 use the same contract
- pwa/src/lib/prescriptionCopy.ts:61-68 explicitly includes set_type, section, tracking, superset_group, load_entry, entered provenance

Tests:

- pwa/src/lib/planCopy.test.ts:PLAN-1 and PLAN-2, 5 tests passed in focused run

Next action: Mark implementation completed; retain disposable server/phone copy acceptance.
Files: pwa/src/lib/data.ts, pwa/src/lib/prescriptionCopy.ts, pwa/src/lib/planCopy.test.ts

Acceptance:

- Duplicate and save/apply preserve warmups, ramp order, sections, supersets, time/done tracking, per-side and authored units.
- Live round trip must read copied rows back.

## PL-TEMPLATE-FIRST: First template use creates only its intended dated day
Status: completed_code. Sources: PLAN-4, G04-F02, A-41.

Source evidence:

- pwa/src/screens/Today.tsx:1091-1093 obtains ensureConfirmedProgramId without creating a spare day
- pwa/src/lib/data.ts:1056 ensureConfirmedProgramId creates only a confirmed program

Tests:

- pwa/src/lib/planCopy.test.ts:PLAN-4 two tests passed

Next action: Mark first-use extra-day bug completed; keep copy atomicity separate.
Files: pwa/src/screens/Today.tsx, pwa/src/lib/data.ts

Acceptance:

- No initial empty dated day is created to discover the program ID.
- Do not close PLAN-12/A-39, copy failures can still leave their own parent.

## PL-TEMPLATE-WARMUP: Template warmup scaling has conflicting documentation
Status: decision. Sources: PLAN-3.

Source evidence:

- pwa/src/lib/data.ts:804 comment says warmups are left alone
- pwa/src/lib/templateLoads.ts:46-68 scales every positive absolute row in the consecutive same-exercise ramp, including warmups
- pwa/src/lib/data.ts:862-869 now clears unknown refreshed provenance rather than retaining incompatible entered_load

Tests:

- pwa/src/lib/templateLoads.test.ts:22 ramp-rescale test passed; warmup-specific scenario not an explicit test

Next action: Keep existing ramp rule unless Colt chooses otherwise; update the comment after the intended rule is settled.
Files: pwa/src/lib/data.ts, pwa/src/lib/templateLoads.ts, pwa/src/lib/templateLoads.test.ts

Acceptance:

- Choose fixed warmups or proportional warmups, describe that rule consistently.
- Keep %TM and null/bodyweight rows untouched; never keep authored provenance beside a changed incompatible total.

## PL-TM-CLOSE: Training-max sheet closes without a page reload
Status: completed_code. Sources: PLAN-5.

Source evidence:

- pwa/src/components/TrainingMaxSheet.tsx:106-114 dispatches notifyPlanChanged then onClose; explicitly preserves live session start snapshot

Tests:

- pwa/src/components/TrainingMaxSheet.test.tsx:64 closing-write regression passed

Next action: Mark no-reload bug completed; keep external coach invalidation separate.
Files: pwa/src/components/TrainingMaxSheet.tsx

Acceptance:

- Closing after a write announces plan change without reload; staged session input survives.

## PL-COACH-RETRY: Retry removes the failed question before refilling it
Status: completed_code. Sources: PLAN-6.

Source evidence:

- pwa/src/components/CoachSheet.tsx:357-368 uses rewindForRetry and warns for dropped persisted attachments
- pwa/src/lib/coach.ts:rewindForRetry removes failed user/answer pair and returns only available attachment bytes

Tests:

- pwa/src/lib/coach.test.ts:37-67 four retry tests passed

Next action: Mark implementation completed; check retry with real failed turn separately.
Files: pwa/src/components/CoachSheet.tsx, pwa/src/lib/coach.ts

Acceptance:

- A retry sends one user turn and requires stripped attachments to be reattached.

## PL-COACH-RECOVERY: Pending coach answers remain recoverable
Status: completed_code. Sources: PLAN-7.

Source evidence:

- pwa/src/components/CoachSheet.tsx:144-187 uses pollForAnswer and patches by recovering turn ID; pending/unknown retains streaming and no interrupted claim
- pwa/src/lib/coach.ts:263 bounded poll distinguishes pending, unknown and answer

Tests:

- pwa/src/lib/coach.test.ts:77-106 polling tests passed
- pwa/src/components/CoachSheet.recovery.test.tsx:46 old recovered answer never overwrites newer turn, passed

Next action: Mark local implementation completed; retain real phone-lock/server-completion acceptance.
Files: pwa/src/components/CoachSheet.tsx, pwa/src/lib/coach.ts

Acceptance:

- Reopen while answer runs must not say interrupted or invite duplicate billing; later answer belongs to original turn.

## PL-COACH-SPEND-DAY: Coach spend today compares UTC to user-local SQL dates
Status: open. Sources: PLAN-8, A-171.

Source evidence:

- pwa/src/lib/coach.ts:335 uses toISOString().slice(0,10)
- supabase/migrations/20260907010000_coach_unpriced_turns.sql:40 buckets by app_tz(user_id)

Tests:

- Isolated actual getCoachSpend probe: at2026-10-03T01:00Z a Pacific2026-10-02 row with3 turns displays0. /private/tmp/strength-planning-probes/spend-probe.test.ts passed as defect witness.

Next action: Implement timezone-aligned day selection.
Files: pwa/src/lib/coach.ts, pwa/src/lib/coach.test.ts, supabase/migrations

Acceptance:

- Pacific evening and timezone-crossing cases select the row for the same app_tz day as SQL.
- Do not alter server billing/cap behavior.

Ready implementation boundary: Replace the UTC lookup with a date derived from the same account timezone as v_coach_spend_daily. If the client has no authoritative app_tz, expose the current account-local date from an owner-readable backend read in a new additive migration. Device-local date alone is insufficient when device and account timezone differ. Add fake-clock tests around UTC midnight and differing account/device zones. Keep since-window and token caps separate.

## PL-ALL-PROGRAMS: Confirmed dated programs remain reachable
Status: completed_code. Sources: PLAN-9, G04-F03, A-162, 3f618723-ab1e-4e4a-8219-b03fd6ddedbb.

Source evidence:

- pwa/src/screens/Today.tsx:602-627 includes all dated confirmed programs; explicitly names other undated programs instead of hiding them

Tests:

- pwa/src/screens/Today.plan-changed.test.tsx:716 and732 two-program tests passed
- pwa/src/components/TrainHome.test.tsx:537 names another confirmed program, passed

Next action: Mark implementation completed; verify affected account shows the expected full program.
Files: pwa/src/screens/Today.tsx, pwa/src/components/TrainHome.tsx

Acceptance:

- Both confirmed dated programs are reachable; extra undated programs are identified and navigable.

## PL-HISTORY-CACHE: History cached reads report server refusals
Status: completed_code. Sources: PLAN-10.

Source evidence:

- pwa/src/lib/sessionHistory.ts:18 imports shared fetchWithCache/throwIf rather than a private catch-only helper

Tests:

- pwa/src/lib/sessionHistory.read.test.ts:40-60 four server-cache/refusal tests passed

Next action: Mark code complete; keep production view failure acceptance separate.
Files: pwa/src/lib/sessionHistory.ts

Acceptance:

- Warm-cache PGRST refusal reports error while preserving cache; no-cache failure propagates.

## PL-HISTORY-FAIL: Expanded and detail history failures show unavailable
Status: completed_code. Sources: PLAN-11, UI-15, A-130.

Source evidence:

- pwa/src/screens/History.tsx:404-439 handles null/throw and sets openFailed
- pwa/src/screens/History.tsx:920 failed record renders retry rather than never-trained
- pwa/src/components/SessionHistory.tsx:openFailed presentation

Tests:

- pwa/src/components/SessionHistory.test.tsx:128 unavailable open day test passed
- pwa/src/screens/History.record.test.tsx:527 failed detail regression passed

Next action: Mark source fix completed; cold-cache/offline phone reproduction remains.
Files: pwa/src/screens/History.tsx, pwa/src/components/SessionHistory.tsx

Acceptance:

- Failed uncached reads render unavailable with retry and never claim empty/no training; spinner ends.

## PL-CREATE-ATOMIC: Day/template creators can leave empty parents and race indexes
Status: open. Sources: PLAN-12, A-39.

Source evidence:

- pwa/src/lib/data.ts:508-539 duplicate reads max+1, inserts parent, then separately reads/inserts children
- pwa/src/lib/data.ts:757-783 save-template and830-886 apply-template retain same parent/child request split
- pwa/src/lib/data.ts:1086-1106 manual create reads max+1 then inserts
- supabase/migrations/20260825120001_schema.sql:72 unique(program_id,day_index)

Tests:

- Isolated actual duplicatePlannedWorkout probe injects a child-insert failure and proves inserted parent remains with no prescriptions. /private/tmp/strength-planning-probes/atomic-probe.test.ts passed as defect witness. Concurrent database race not run.

Next action: Implement one transactional, idempotent creation boundary; include all copy paths and coordinate index allocation with MCP writers.
Files: pwa/src/lib/data.ts, pwa/src/lib/planCopy.test.ts, supabase/migrations, supabase/functions/mcp-server/tools/upsert_program.ts, supabase/functions/mcp-server/tools/repeat_planned_workout.ts

Acceptance:

- Fault after parent allocation leaves no visible empty copy.
- Replay same operation UUID returns same day with complete rows.
- Concurrent creates get distinct valid indexes, including MCP/PWA contention.
- Keep RLS owner scope and history locks; preserve every copied column.

Ready implementation boundary: Add a new SECURITY INVOKER RPC for creating the parent and complete prescription payload in one transaction. Lock/allocate the program index at the database boundary, including the cooperating MCP creation paths or explicit conflict-safe retry. Pass stable client operation/day UUIDs through uncertain outcomes; retry must reuse those IDs. Apply authored-load checks before attempting the transaction. Cover duplicate, save-template, apply-template and plain manual create, with failure injection at each boundary and two concurrent callers. Existing used-day mutation locks must remain unchanged.

## PL-MARKDOWN-DELIMITERS: Coach markdown strips markers inside identifiers and arithmetic
Status: open. Sources: PLAN-13.

Source evidence:

- pwa/src/lib/markdown.ts:65 inline italics match paired stars/underscores anywhere in text

Tests:

- Isolated parseInline probe returned gobletsquatset with italic squat for goblet_squat_set;3*5 and4*6 became35 and46. /private/tmp/strength-planning-probes/markdown-probe.test.ts passed as defect witness.

Next action: Fix delimiter eligibility with literal-safe identifier/arithmetic cases.
Files: pwa/src/lib/markdown.ts, pwa/src/lib/markdown.test.ts

Acceptance:

- goblet_squat_set and3*5 and4*6 preserve their literal markers.
- Existing standalone *italic*, _italic_, **bold**, code and unmatched markers retain supported behavior.

Ready implementation boundary: Require valid opening/closing delimiter boundaries before creating inline emphasis, using a bounded parser rule suited to this deliberately small markdown subset. Underscores inside identifier words remain text; stars between numeric operands remain text. Add the two reproduced cases plus normal emphasis and adjacent punctuation cases. Continue rendering React elements only, never HTML.

## PL-LOGIN-PASTE: Pasted six-digit OTP tolerates internal whitespace
Status: completed_code. Sources: PLAN-14.

Source evidence:

- pwa/src/screens/Login.tsx:112-120 uses sixDigitCode(raw) before verifyOtp

Tests:

- pwa/src/screens/Login.test.ts and Login.label.test.tsx:8 tests passed

Next action: Mark implementation completed; real OTP/iOS partition acceptance separate.
Files: pwa/src/screens/Login.tsx

Acceptance:

- 123456 and123 456 submit same token without accepting arbitrary non-digit strings.

## PL-CHECKIN-CLOSED: Same-sheet pain can attach to an episode just cleared
Status: open. Sources: PLAN-15.

Source evidence:

- pwa/src/components/CheckInSheet.tsx:137-146 queues close but leaves injuries unchanged; buildCheckinOps at149-159 still receives original injuries
- pwa/src/lib/checkins.ts:131-143 matches by local closed_on=null;182-184 reuses that ID

Tests:

- Isolated CheckInSheet component probe: Cleared up, Pain/Knee/Left, Check in queued no new episode and reused ep-knee. /private/tmp/strength-planning-probes/checkin-probe.test.tsx passed as defect witness.

Next action: Update local matching state only after durable close enqueue; preserve failure affordance.
Files: pwa/src/components/CheckInSheet.tsx, pwa/src/components/CheckInSheet.render.test.tsx

Acceptance:

- Successful close makes episode unmatchable immediately in this sheet.
- Same-side new pain creates a new episode before the check-in.
- Failed enqueue does not hide a still-open episode or claim success.

Ready implementation boundary: After outbox.enqueue(closeEpisodeOp) succeeds, mark the matched local injuries entry closed_on=localDate before subsequent match/build operations. Move or roll back answered-state suppression so a failed enqueue keeps the close question actionable. Disable or serialize dependent submission while a close enqueue is in flight so a same-sheet report cannot race the local closure. Add component tests for success, failure and in-flight close followed by same-side pain.

## PL-ROUTE-RACE: Plan route changes reject late rows from another day
Status: completed_code. Sources: G04-F01, A-05.

Source evidence:

- pwa/src/screens/Plan.tsx:353-378 loadGen gates late list/prescription results; shownId change clears previous rows

Tests:

- pwa/src/screens/Plan.navigation.test.tsx:132 late A after B regression passed

Next action: Mark implementation completed.
Files: pwa/src/screens/Plan.tsx

Acceptance:

- Late old-day result never creates editable rows under new-day heading.

## PL-SECTION-ATOMIC: Plan section and order mutations share a transaction
Status: completed_code. Sources: G04-F04, A-166, A-38.

Source evidence:

- pwa/src/screens/Plan.tsx:682-712 commitRx sends target patch, mates and canonical order to one applyPlanEdit
- pwa/src/lib/data.ts:608 uses apply_plan_edit_with_delete;474 swaps day order with swap_planned_workout_order

Tests:

- pwa/src/screens/Plan.active-session.test.tsx:159 combined section/order test passed; database RPC execution not rerun in this slice

Next action: Mark code complete; database replay evidence owned schema reconciliation.
Files: pwa/src/screens/Plan.tsx, pwa/src/lib/data.ts, supabase/migrations

Acceptance:

- Section rename/move/dissolve and order either land wholly or roll back; ramps/supersets stay whole.

## PL-COACH-INVALIDATION: Coach TM and goal writes leave mounted PWA reads stale
Status: open. Sources: G04-F05, A-164.

Source evidence:

- pwa/src/lib/planChanges.ts:8-14 recognizes only four program tools, excludes set_training_max and set_goal
- pwa/src/components/CoachSheet.tsx:280-298 emits change only for that classifier
- pwa/src/components/TrainingMaxSheet.tsx:67-97 reads on mount/own tick; History has no coach invalidation subscription
- pwa/src/components/TrainingMaxSheet.tsx:106-110 documents intentional active-session snapshot

Tests:

- pwa/src/lib/planChanges.test.ts:2 tests pass for current narrow program classifier, no TM/goal integration regression

Next action: Add scoped coach-data invalidation for TM/resolved plan and goals; keep live session snapshot.
Files: pwa/src/lib/planChanges.ts, pwa/src/components/CoachSheet.tsx, pwa/src/components/TrainingMaxSheet.tsx, pwa/src/screens/Today.tsx, pwa/src/screens/History.tsx, pwa/src/lib/data.ts

Acceptance:

- Completed set_training_max refreshes mounted TM sheet and future-plan resolved loads.
- Completed set_goal refreshes mounted goal card/list.
- Read-only tools do not trigger invalidation.
- Open session staged input/start prescription snapshot stays intact.

Ready implementation boundary: Define a typed coach write-to-cache invalidation map and events, for TM and goal writes separately from program schedule writes. On completed turn containing these mutations, invalidate their own cached reads and notify mounted consumers to refetch with normal generation guards. Do not reload the page or revise a live session start snapshot. Add integrated CoachSheet-to-mounted-consumer tests and retain current plan-only tests.

## PL-EXERCISE-EQUIPMENT: Custom exercise defaults to consequential dumbbell semantics
Status: open. Sources: G04-F06, A-167.

Source evidence:

- pwa/src/components/NewExerciseSheet.tsx:73 initializes equipment=dumbbell;95 saves it;194 allows save whenever name is nonempty
- pwa/src/lib/loadEntry.ts:dumbbell inference defaults paired load semantics

Tests:

- No component regression exists for explicit initial equipment choice. Source-proven state/write path.

Next action: Require explicit equipment choice or use neutral unknown equipment.
Files: pwa/src/components/NewExerciseSheet.tsx, pwa/src/lib/loadEntry.test.ts

Acceptance:

- A named new exercise cannot silently become dumbbell without choosing equipment.
- Chosen dumbbell/barbell/bodyweight/machine saves correct equipment; unknown stays neutral.

Ready implementation boundary: Replace initial dumbbell state with an unset selection and require equipment selection before enabling Save. Existing Other option persists null deliberately. Add accessible selection guidance and component tests proving no implicit dumbbell save; preserve downstream actual dumbbell inference. This is a bounded correction to inaccurate default metadata, not a redesign of load modes.

## PL-EXIT-ROUTE: Plan completion switches Program users to Train and leaves editor in Back
Status: open. Sources: G04-F07, A-195.

Source evidence:

- pwa/src/screens/Today.tsx:1806 opens editor with navigate(/plan/id), no return state
- pwa/src/screens/Plan.tsx:774-781 finishPlanning saves draft then navigate(/) with push
- pwa/src/screens/Plan.tsx:1044 back-link also pushes /

Tests:

- Existing Plan.done tests cover successful draft save and failure retention, not origin/back route. Source-proven route destination and history semantics.

Next action: Carry entry origin and use replacement completion navigation after save.
Files: pwa/src/screens/Today.tsx, pwa/src/components/TrainHome.tsx, pwa/src/screens/Plan.tsx, pwa/src/screens/Plan.navigation.test.tsx

Acceptance:

- Program-origin completion returns to Program with selected date.
- Train-origin returns Train.
- Completion replaces editor entry so Back does not resurrect completed editor.
- Save failure retains draft and stays in editor.

Ready implementation boundary: Pass explicit return route/date in location state for every editor entry path (Program Edit/create/template and Train Review). Consume it in Plan with a safe default for directly opened links. After finishPlanning saves successfully, navigate to saved origin with replace:true. Add router-level origin and Back tests. Keep draft-loss fix and used-day lock intact.

## UI-PLAN-DRAFT: Done planning saves the open prescription draft
Status: completed_code. Sources: UI-01.

Source evidence:

- pwa/src/screens/Plan.tsx:774-781 finishPlanning waits for saveRx and refuses navigation on failure

Tests:

- pwa/src/screens/Plan.done.test.tsx:160/174/190 success, failure and no-draft tests passed

Next action: Mark code completed; server readback acceptance still needed.
Files: pwa/src/screens/Plan.tsx

Acceptance:

- Four-to-five sets survives Done planning/reopen; rejected save keeps draft visible.

## UI-TRAIN-DATE: Train day links preserve selected Program date
Status: completed_code. Sources: UI-02.

Source evidence:

- pwa/src/components/TrainHome.tsx:week links carry the date query; Today reads selected date from route query

Tests:

- pwa/src/screens/Today.done-summary.test.tsx:184/200 selected-date and Train link tests passed

Next action: Mark code completed; calendar week boundary browser acceptance remains.
Files: pwa/src/components/TrainHome.tsx, pwa/src/screens/Today.tsx

Acceptance:

- Click non-today week cell opens Program on that date without starting a session.

## UI-PLAN-LOCK: Referenced days explain permanent structure lock before typing
Status: completed_code. Sources: UI-03, A-165.

Source evidence:

- pwa/src/screens/Plan.tsx:339-349 reads workoutHasSession;1068 lock explains duplicate/future path
- pwa/src/screens/Plan.tsx:active-session guards refuse writes
- supabase/migrations/20260924045823_session_reference_integrity.sql:37-59 guards updates of referenced parent

Tests:

- pwa/src/screens/Plan.done.test.tsx:200 lock explanation passed
- pwa/src/screens/Plan.active-session.test.tsx:188/201/224 lock guard tests passed

Next action: Mark PWA code completed; rely on schema owner for exact applied migration and DB proof.
Files: pwa/src/screens/Plan.tsx, pwa/src/lib/data.ts, supabase/migrations/20260924045823_session_reference_integrity.sql

Acceptance:

- Referenced day exposes the lock and future duplicate path; active-session deletion cannot bypass DB guard.

## UI-RECORD-E1RM: Recent lift quotes identify estimated 1RM
Status: completed_code. Sources: UI-05.

Source evidence:

- pwa/src/screens/History.tsx:1030-1037 shows e1RM and accessible Estimated1RM from latest session

Tests:

- pwa/src/screens/History.record.test.tsx:recent-row assertions passed

Next action: Mark code completed.
Files: pwa/src/screens/History.tsx

Acceptance:

- The quote identifies estimation and source session; null says no estimated1RM.

## UI-STEPPER-VALUE: Stepper accessible descriptions include current value
Status: completed_code. Sources: UI-06.

Source evidence:

- pwa/src/components/Stepper.tsx:111-136 links live visible display and subtext via aria-describedby

Tests:

- pwa/src/components/Stepper.test.tsx:11 tests passed

Next action: Mark implementation completed; real VoiceOver readout remains.
Files: pwa/src/components/Stepper.tsx

Acceptance:

- Value changes update description; stable control name and delta label remain.

## UI-FIELD-LABELS: Audited form fields have accessible labels
Status: completed_code. Sources: UI-07.

Source evidence:

- pwa/src/components/CheckInSheet.tsx:206-210 note label association
- pwa/src/components/ReportBugSheet.tsx:127 aria-label What went wrong
- pwa/src/screens/Login.tsx:224-229 email aria-labelledby
- pwa/src/components/SetSchemeSheet.tsx:295 section field aria-label

Tests:

- CheckInSheet.render10, ReportBugSheet2, Login.label1, SetSchemeSheet.render6 tests passed

Next action: Mark audited field fixes completed; no broad accessibility completion claim.
Files: pwa/src/components/CheckInSheet.tsx, pwa/src/components/ReportBugSheet.tsx, pwa/src/screens/Login.tsx, pwa/src/components/SetSchemeSheet.tsx

Acceptance:

- Each originally unnamed input has a stable accessible name.

## UI-PROGRAM-PAST: Program distinguishes earlier work and past missed counts
Status: completed_code. Sources: UI-08.

Source evidence:

- pwa/src/screens/Today.tsx:200-237 counts state-specific DONE/TO GO/MISSED/NOT CHECKED
- 250-256 splits outside-week earlier versus later
- 943 outsideWeek used by2112 LATER branch

Tests:

- pwa/src/screens/Today.test.ts:state tally and outside-week tests in42-test passing file

Next action: Mark code completed.
Files: pwa/src/screens/Today.tsx

Acceptance:

- Past days do not contribute to TO GO; earlier outside-week workouts appear under EARLIER.

## UI-EXERCISE-COUNT: Plan counts movement names rather than ramp rows or groups
Status: completed_code. Sources: UI-09.

Source evidence:

- pwa/src/screens/Plan.tsx:count uses distinct exercise IDs while entries preserve ramp/superset grouping

Tests:

- pwa/src/screens/Plan.done.test.tsx:222/228 count tests passed
- pwa/src/screens/Plan.active-session.test.tsx:440 distinct-exercise test passed

Next action: Mark code completed.
Files: pwa/src/screens/Plan.tsx

Acceptance:

- Ramp is one exercise; each superset member counts; header and section labels use same unit.

## UI-REPORT-COPY: Report no longer claims fixed header controls are draggable
Status: completed_code. Sources: UI-10.

Source evidence:

- pwa/src/components/ReportBugSheet.tsx:no obsolete press-and-hold drag instruction

Tests:

- pwa/src/components/ReportBugSheet.test.tsx:UI-10 copy regression passed

Next action: Mark code completed.
Files: pwa/src/components/ReportBugSheet.tsx

Acceptance:

- Report text describes current controls.

## UI-NESTED-SHEETS: Only top nested sheet is exposed to assistive technology
Status: completed_code. Sources: UI-11.

Source evidence:

- pwa/src/components/Sheet.tsx:51-72 lower sheets set inert and aria-hidden; root inert shared by stack

Tests:

- pwa/src/components/Sheet.test.tsx:10 tests passed

Next action: Mark code completed; actual VoiceOver/focus behavior remains.
Files: pwa/src/components/Sheet.tsx

Acceptance:

- Nested sheet hides underlying sheet and app from focus/readers; close restores correct prior layer.

## UI-LIBRARY-QUERY: Full library receives Record search query
Status: completed_code. Sources: UI-12.

Source evidence:

- pwa/src/screens/History.tsx:1411 passes initialQuery=search
- pwa/src/components/ExercisePicker.tsx:56 initializes search from initialQuery

Tests:

- pwa/src/components/ExercisePicker.test.tsx:2 tests passed
- pwa/src/screens/History.record.test.tsx:query handoff in24 passing tests

Next action: Mark code completed.
Files: pwa/src/screens/History.tsx, pwa/src/components/ExercisePicker.tsx

Acceptance:

- Library handoff preserves query and matching results.

## UI-VOLUME-WEEK: Volume label matches its actual calendar bucket
Status: completed_code. Sources: UI-13.

Source evidence:

- pwa/src/lib/sessionHistory.ts:295-308 returns THIS WEEK, LAST WEEK or WEEK OF actual date

Tests:

- pwa/src/lib/sessionHistory.test.ts:volumeWeekLabel tests in25 passing tests

Next action: Mark code completed.
Files: pwa/src/lib/sessionHistory.ts, pwa/src/screens/History.tsx

Acceptance:

- Current, previous and old buckets have accurate distinct labels.

## UI-ALTERNATE-TRACKING: Record shows timed/done actuals as seconds/completion
Status: completed_code. Sources: UI-17.

Source evidence:

- pwa/src/components/SetRow.tsx:47-65 derives time from duration, done from zero reps and renders formatSetLine

Tests:

- pwa/src/components/SetRow.test.tsx:74 timed row regression;15 tests passed

Next action: Mark original actual-set display bug completed; no blanket claim about all prescribed-plan detail formatting.
Files: pwa/src/components/SetRow.tsx

Acceptance:

- Timed carry shows seconds and load; tick-only shows completion; actual rows never display misleading x0.

## UI-DISCARD-RECEIPT: Refused discards show refusal instead of success
Status: completed_code. Sources: UI-18.

Source evidence:

- pwa/src/screens/History.tsx:769-782 inspect discardOutcome after flush and show refusal/queued/applied copy
- pwa/src/lib/discardOutcome.ts:dead targeted session yields refused

Tests:

- pwa/src/lib/discardOutcome.test.ts:4 tests passed

Next action: Mark code completed; live SQL refusal/visible readback remains.
Files: pwa/src/screens/History.tsx, pwa/src/lib/discardOutcome.ts

Acceptance:

- Dead target discard keeps session in record; held/waiting says queued; applied says discarded.

## FB-FUTURE-START: Upcoming workout start is explicitly supported against user feedback
Status: decision. Sources: 6800f8bc-82ec-4bfe-ba43-c098d2c17d6d.

Source evidence:

- pwa/src/screens/Today.tsx:396-401 canDoWorkoutNow includes UPCOMING
- pwa/src/screens/Today.tsx:1659-1660 derives canDoNow;1726-1735 Do this workout now calls start(w), independently of scheduled date

Tests:

- pwa/src/screens/Today.test.ts:future do-now predicate tests pass as part of42 tests; source explicitly documents intentional behavior

Next action: Colt must choose whether future start is prohibited or an intentional explicit detour.
Files: pwa/src/screens/Today.tsx, pwa/src/screens/Today.test.ts

Acceptance:

- If prohibited, future cards and preview paths cannot start before date while read-only preview remains.
- If retained, clarify why and close feedback only after human acceptance.

## FB-NOTES: Set notes and previous-set notes are implemented
Status: completed_code. Sources: 09b0a512-0086-4bc8-ac06-9bb6703f5e00, 0ac60056-3133-4fda-9f1d-7aee0cb02944, 52f7eefa-43ae-4890-822b-8beaf012636b.

Source evidence:

- pwa/src/screens/Session.tsx:3751 onNote targets keyTargetSet;4023-4034 resolves note target from current sets and opens NoteSheet
- pwa/src/screens/Session.tsx:2826-2828 durable save updates cache

Tests:

- Note targeting/render paths inspected; focused session note end-to-end test not run in this owned slice

Next action: Mark capability implementation completed, retain rest/focus phone acceptance and root-owned note persistence review.
Files: pwa/src/screens/Session.tsx, pwa/src/components/session/NoteSheet.tsx

Acceptance:

- Add/edit note from Focus and previous-set/rest action; persisted note targets current live set UUID and survives reopen.

## FB-HOWTO: Focus how-to display and owned custom-exercise instructions editing exist
Status: completed_code. Sources: 2d605d53-0988-4111-af51-bd2012fa5701.

Source evidence:

- pwa/src/screens/Session.tsx:4182-4188 How to opens selected exercise demo
- pwa/src/components/ExerciseDemoSheet.tsx:56 reads instruction steps
- supabase/functions/mcp-server/tools/manage_exercises.ts:121 instructions schema;310-312 custom-own instruction patch

Tests:

- pwa/src/components/ExerciseDemoSheet.render.test.tsx:4 tests passed; MCP manage_exercises tests inspected, not run

Next action: Mark display/edit capability completed; content and periodic maintenance remain separate.
Files: pwa/src/screens/Session.tsx, pwa/src/components/ExerciseDemoSheet.tsx, supabase/functions/mcp-server/tools/manage_exercises.ts

Acceptance:

- How to reachable in Focus; owned custom exercise steps can be added via permitted MCP client; seeded/shared rows preserve existing write restrictions.

## FB-HOWTO-MAINTENANCE: Periodic custom how-to content updates need policy and ownership
Status: decision. Sources: e3d56118-6f23-4a29-b41e-d0297fb2814b.

Source evidence:

- Owned custom exercise instructions CRUD exists in manage_exercises.ts; no periodic updater or content coverage proof found in inspected PWA/MCP paths

Tests:

- No periodic-content test or source proof

Next action: Choose manual on-demand curation versus periodic proposals and approve content scope before scheduling.
Files: supabase/functions/mcp-server/tools/manage_exercises.ts, pwa/src/components/ExerciseDemoSheet.tsx

Acceptance:

- Define which exercises need steps, approved evidence sources, update review policy and cadence; capability existence does not prove content completion.

## FB-DONE-SUMMARY: Completed day has visible state and session statistics
Status: completed_code. Sources: ee6c2e73-3a84-4dd2-8f30-4ff3dde22625.

Source evidence:

- pwa/src/screens/Today.tsx:1665-1669 DONE detail shows set count and duration; TrainHome done card has distinct state

Tests:

- pwa/src/screens/Today.done-summary.test.tsx:165 summary test passed
- pwa/src/components/TrainHome.test.tsx:done card regressions in34 passing tests

Next action: Mark implementation completed; verify desired visual prominence on phone.
Files: pwa/src/screens/Today.tsx, pwa/src/components/TrainHome.tsx

Acceptance:

- Finished workout reads DONE with count/duration once known; open session does not read DONE.

## FB-BODYWEIGHT-ENERGY: Bodyweight trend plus energy/body-feeling comparison is only partial
Status: decision. Sources: 60d99b24-baee-4b37-a187-5b02cf72a258.

Source evidence:

- pwa/src/components/BodyweightRow.tsx:74-99 shared v_bodyweight capture
- pwa/src/components/CheckInSheet.tsx:317-330 captures energy
- pwa/src/components/CheckinWeek.tsx:164-174 shows energy cells; no inspected shared bodyweight/energy/body-image trend surface

Tests:

- pwa/src/screens/History.bodyweight.test.tsx:2 tests passed; checkinWeek9 tests passed

Next action: Define desired comparison and feeling capture first; do not call separate bodyweight/energy widgets the requested joint trend.
Files: pwa/src/components/BodyweightRow.tsx, pwa/src/components/CheckInSheet.tsx, pwa/src/components/CheckinWeek.tsx, pwa/src/screens/History.tsx

Acceptance:

- Joint comparison should state time grouping and missing-data behavior; preserve typed bodyweight and avoid causal claims.

## PL-CHECKIN-CAPTURE: Check-in redesign and personal review are implemented
Status: completed_code. Sources: A-96, A-97.

Source evidence:

- pwa/src/components/CheckInSheet.tsx:206 onward note/tags/energy/pain form
- pwa/src/screens/History.tsx:1328 CheckinWeek mounts personal review

Tests:

- CheckInSheet.render10 tests and checkinWeek9 tests passed

Next action: Mark implementation completed; prompt delivery/response stamping is separately owned.
Files: pwa/src/components/CheckInSheet.tsx, pwa/src/components/CheckinWeek.tsx, pwa/src/screens/History.tsx

Acceptance:

- Spontaneous check-ins persist and can be read by day/time; do not imply alert prompt engine or injury close flow is complete.

## PL-FAILED-READ: Plan failed reads remain indefinitely loading
Status: open. Sources: A-129.

Source evidence:

- pwa/src/screens/Plan.tsx:357-369 reports failed plan/prescription promises but stores no failed/loading completion state.
- pwa/src/screens/Plan.tsx:508 returns Loading whenever list is null;1085 keeps Loading whenever prescriptions are null; no retry control on these failures.

Tests:

- Isolated actual Plan probe rejects getPlannedWorkouts, waits for reportError, and observes Loading with no retry button. /private/tmp/strength-planning-probes/plan-failure-probe.test.tsx passed as defect witness.

Next action: Add separate plan-list and prescription read-failure states with retry while retaining generation guards.
Files: pwa/src/screens/Plan.tsx, pwa/src/screens/Plan.navigation.test.tsx, pwa/src/screens/Plan.done.test.tsx

Acceptance:

- Cold failed list read ends Loading and offers retry; retry loads correct day.
- Cold failed prescription read says unavailable instead of indefinite Loading or zero exercises.
- Superseded old-route errors cannot replace current success or fail current route.
- Warm-cache stale content stays available; failed save retains draft.

Ready implementation boundary: Add per-read status (loading/error/success) for list and prescriptions. Set status only when loadGen equals the active generation, for both success and catch. On cold failure render unavailable with a retry calling reload. Do not equate failed reads with absent day or zero prescriptions. Keep old displayed data during same-day refresh when available; clear old-day rows on navigation as now. Add rejected-list, rejected-prescription, successful retry and late-old-error tests.

## PL-HISTORY-SELECTION: Historical empty selected-exercise finding changed with Record redesign
Status: needs_reproduction. Sources: A-183.

Source evidence:

- pwa/src/screens/History.tsx:215 selected exercise now starts null and is an explicit detail route within Record, independent of the logged-only list.
- pwa/src/screens/History.tsx:885-895 explicit Record back control and selectedName header let user return;1197-1199 explains empty recent history as Nothing logged yet.
- pwa/src/components/charts/E1rmChart.tsx:23 and VolumeChart.tsx:16 explicitly explain missing data; full library deliberately permits selecting unlogged exercises.

Tests:

- History.record existing24 tests passed, including empty detail failure distinction, but no test voids the final selected set then asserts the chosen screen.

Next action: Reproduce final-set void while selected under online and offline conditions. Do not automatically select a different exercise from an explicit library detail.
Files: pwa/src/screens/History.tsx, pwa/src/screens/History.record.test.tsx

Acceptance:

- After final-set void detail either explains no remaining live data for that named exercise or intentionally returns to Record.
- No stale actual set reappears from cache; no silent switch to a different exercise.
- Unlogged full-library detail remains supported.

## PL-OPEN-ACTUALS: Recorded actual-set analytics and completed-session counts use different facts
Status: decision. Sources: A-184.

Source evidence:

- supabase/migrations/20260924003054_native_load_units.sql:85-94 latest v_live_sets definition excludes discarded sessions and voids, and intentionally has no ended_at filter.
- supabase/migrations/20260906040000_v_weekly_summary.sql:19-25 trained CTE measures v_live_sets actuals;29-35 sessed CTE counts only ended sessions.
- pwa/src/screens/History.tsx:481-501 explicitly treats sets logged on this phone as real actual sets, while SQL-derived charts use server rows.

Tests:

- No new SQL replay or production open-session comparison in this slice. Existing PWA history tests passed. Platform owner agrees completion versus captured-actual meaning requires decision.

Next action: Choose whether analytics should reflect recorded work immediately or only finished sessions; default preserves captured actuals and clarifies completed-session labels.
Files: supabase/migrations/20260924003054_native_load_units.sql, supabase/migrations/20260906040000_v_weekly_summary.sql, pwa/src/screens/History.tsx, pwa/src/components/SessionHistory.tsx

Acceptance:

- Metric labels distinguish recorded working sets/tonnage from completed sessions.
- Do not silently exclude valid actual sets solely because session is open or abandoned.
- If finished-only metrics are chosen, define how late offline sets and abandoned sessions are represented before changing views.

## FB-RESCHEDULE-BULK: Existing-day reschedule and homogeneous prescription defaults exist
Status: completed_code. Sources: f7f60fa3-3f26-4537-bb6e-64a3e1c5a1ef.

Source evidence:

- supabase/functions/mcp-server/tools/update_planned_workout.ts:98 supports scheduled_date;180-183 validates date;276-288 includes date in the owner-scoped transactional day patch.
- supabase/functions/mcp-server/lib/prescriptions.ts:383-438 emits set_type and tracking defaults on every row;upsert_program.ts:450 and622 uses the shared builder.
- AGENTS.md requires update_planned_workout for existing days, with confirm_change for confirmed program writes;upsert_program creates genuinely new programs.

Tests:

- deno test --allow-env --allow-net lib/prescriptions.test.ts tools/update_planned_workout.test.ts passed26tests. Bulk defaults regression at prescriptions.test.ts:288 covers mixed warmup/backoff/default/done rows. Scheduled-date success readback was not tested; update test covers DB lock error translation.

Next action: Mark original missing capability and bulk-default bug implemented; retain exact original account reschedule/readback acceptance.
Files: supabase/functions/mcp-server/tools/update_planned_workout.ts, supabase/functions/mcp-server/lib/prescriptions.ts, supabase/functions/mcp-server/lib/prescriptions.test.ts, supabase/functions/mcp-server/tools/update_planned_workout.test.ts

Acceptance:

- Existing unused day changes date with same day/program IDs and correct approval flag; referenced day stays locked.
- Mixed default and explicit prescription rows contain the same keys and do not produce NOT NULL failures.
- Do not rewrite or duplicate a confirmed program to reschedule one day.

Excluded/handed off:
- UI-04 and exports are platform owner
- UI-14/UI-16/session layout and latest completed-A1 stale draft quote are root owner
- UI-19/UI-20/UI-21 root owner
- Prompt delivery/response stamps/readiness second-device and MCP program race integration require other owning slices
