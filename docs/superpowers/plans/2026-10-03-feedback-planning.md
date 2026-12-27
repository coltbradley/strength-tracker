---
status: active
---

# Feedback planning implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkboxes for tracking.

**Goal:** Resolve current planning defects using witnessed failures and exact readback, while retaining verified completed work.

**Architecture:** Use existing ownership, outbox, formatting and transaction boundaries. Each canonical ID owns one reviewed deliverable; linked aliases are source records of that consequence. Reproduction and decision gates precede speculative changes.

**Tech stack:** React/TypeScript, Vite/Vitest, IndexedDB, Supabase/Postgres, Deno Edge Functions and Node validation scripts.

**Spec:** [Current register](../../roadmaps/issue-register.md), [full evidence](../../roadmaps/issue-register.json), [browser/production observations](../../audits/2026-10-03-remediation-evidence.md), and `planning` domain evidence under `docs/audits/2026-10-03-*`.

Branch for this plan: `docs/feedback-remediation`. Execution candidate: `fix/feedback-planning` after fresh work inventory. Source pin: `c3df56e`; product-equivalent branch base: `260fc91`.

## Global constraints

- Read all of `AGENTS.md` and the linked evidence before touching product code.
- Fetch real history and run work-inventory on the exact task paths. Reuse active matching work; do not create another copy.
- Never update/delete `sets`, `set_voids` or `session_skips`; correct through the PWA and durable replacement-before-void ordering.
- Bind every cache/queue operation to its initiating owner. Persisted identity is not authorization.
- Never edit applied migrations. New functions preserve owner scope, locks and historical plan integrity. Public definer functions remain uncallable by anon/authenticated.
- Display loads through the existing formatter and preserve typed provenance. Session choices do not become account preferences.
- Unit/mock/browser/installed-phone/provider/coach-client proofs are separate. No production mutation or publishing is authorized by this plan.
- A source-confirmed issue still needs a failing regression before a patch. If the fixture passes on current main, record the newer completion evidence and skip the patch.
- No unknown report is converted into an invented repair. No accepted product behavior is changed without resolving its decision gate.
- Keep one logical change per commit; update register status and evidence in that same commit.

## Review focus

- A different account arrives during async work: the old result must not claim or write the new account's data (auth/queue tasks).
- A write committed but cache or network acknowledgment failed: preserve the exact UUID and a truthful recoverable state (session/platform tasks).
- Equal final-round and unequal-tail supersets: the same counts must distinguish intra-round gap from actual rest (SS-FINAL-REST).
- Cold cache, partial page, and delayed old response: unknown must never masquerade as zero or an older last result (read/pagination tasks).
- Short viewport, keyboard and assistive navigation: every action and its exact saved result remain reachable and named (layout/accessibility tasks).

---
## Completed in code

These checkboxes mark only the exact implementation consequence. Required live/human acceptance remains in the register. Do not rebuild these paths.

<a id="pl-copy-fields"></a>

- [x] PL-COPY-FIELDS: Day and template copies preserve prescription meaning. Evidence: `pwa/src/lib/data.ts, pwa/src/lib/prescriptionCopy.ts`; tests/readback in the register.
<a id="pl-template-first"></a>

- [x] PL-TEMPLATE-FIRST: First template use creates only its intended dated day. Evidence: `pwa/src/screens/Today.tsx, pwa/src/lib/data.ts`; tests/readback in the register.
<a id="pl-tm-close"></a>

- [x] PL-TM-CLOSE: Training-max sheet closes without a page reload. Evidence: `pwa/src/components/TrainingMaxSheet.tsx`; tests/readback in the register.
<a id="pl-coach-retry"></a>

- [x] PL-COACH-RETRY: Retry removes the failed question before refilling it. Evidence: `pwa/src/components/CoachSheet.tsx, pwa/src/lib/coach.ts`; tests/readback in the register.
<a id="pl-coach-recovery"></a>

- [x] PL-COACH-RECOVERY: Pending coach answers remain recoverable. Evidence: `pwa/src/components/CoachSheet.tsx, pwa/src/lib/coach.ts`; tests/readback in the register.
<a id="pl-all-programs"></a>

- [x] PL-ALL-PROGRAMS: Confirmed dated programs remain reachable. Evidence: `pwa/src/screens/Today.tsx, pwa/src/components/TrainHome.tsx`; tests/readback in the register.
<a id="pl-history-cache"></a>

- [x] PL-HISTORY-CACHE: History cached reads report server refusals. Evidence: `pwa/src/lib/sessionHistory.ts`; tests/readback in the register.
<a id="pl-history-fail"></a>

- [x] PL-HISTORY-FAIL: Expanded and detail history failures show unavailable. Evidence: `pwa/src/screens/History.tsx, pwa/src/components/SessionHistory.tsx`; tests/readback in the register.
<a id="pl-login-paste"></a>

- [x] PL-LOGIN-PASTE: Pasted six-digit OTP tolerates internal whitespace. Evidence: `pwa/src/screens/Login.tsx`; tests/readback in the register.
<a id="pl-route-race"></a>

- [x] PL-ROUTE-RACE: Plan route changes reject late rows from another day. Evidence: `pwa/src/screens/Plan.tsx`; tests/readback in the register.
<a id="pl-section-atomic"></a>

- [x] PL-SECTION-ATOMIC: Plan section and order mutations share a transaction. Evidence: `pwa/src/screens/Plan.tsx, pwa/src/lib/data.ts`; tests/readback in the register.
<a id="ui-plan-draft"></a>

- [x] UI-PLAN-DRAFT: Done planning saves the open prescription draft. Evidence: `pwa/src/screens/Plan.tsx`; tests/readback in the register.
<a id="ui-train-date"></a>

- [x] UI-TRAIN-DATE: Train day links preserve selected Program date. Evidence: `pwa/src/components/TrainHome.tsx, pwa/src/screens/Today.tsx`; tests/readback in the register.
<a id="ui-plan-lock"></a>

- [x] UI-PLAN-LOCK: Referenced days explain permanent structure lock before typing. Evidence: `pwa/src/screens/Plan.tsx, pwa/src/lib/data.ts`; tests/readback in the register.
<a id="ui-record-e1rm"></a>

- [x] UI-RECORD-E1RM: Recent lift quotes identify estimated 1RM. Evidence: `pwa/src/screens/History.tsx`; tests/readback in the register.
<a id="ui-stepper-value"></a>

- [x] UI-STEPPER-VALUE: Stepper accessible descriptions include current value. Evidence: `pwa/src/components/Stepper.tsx`; tests/readback in the register.
<a id="ui-field-labels"></a>

- [x] UI-FIELD-LABELS: Audited form fields have accessible labels. Evidence: `pwa/src/components/CheckInSheet.tsx, pwa/src/components/ReportBugSheet.tsx`; tests/readback in the register.
<a id="ui-program-past"></a>

- [x] UI-PROGRAM-PAST: Program distinguishes earlier work and past missed counts. Evidence: `pwa/src/screens/Today.tsx`; tests/readback in the register.
<a id="ui-exercise-count"></a>

- [x] UI-EXERCISE-COUNT: Plan counts movement names rather than ramp rows or groups. Evidence: `pwa/src/screens/Plan.tsx`; tests/readback in the register.
<a id="ui-report-copy"></a>

- [x] UI-REPORT-COPY: Report no longer claims fixed header controls are draggable. Evidence: `pwa/src/components/ReportBugSheet.tsx`; tests/readback in the register.
<a id="ui-nested-sheets"></a>

- [x] UI-NESTED-SHEETS: Only top nested sheet is exposed to assistive technology. Evidence: `pwa/src/components/Sheet.tsx`; tests/readback in the register.
<a id="ui-library-query"></a>

- [x] UI-LIBRARY-QUERY: Full library receives Record search query. Evidence: `pwa/src/screens/History.tsx, pwa/src/components/ExercisePicker.tsx`; tests/readback in the register.
<a id="ui-volume-week"></a>

- [x] UI-VOLUME-WEEK: Volume label matches its actual calendar bucket. Evidence: `pwa/src/lib/sessionHistory.ts, pwa/src/screens/History.tsx`; tests/readback in the register.
<a id="ui-alternate-tracking"></a>

- [x] UI-ALTERNATE-TRACKING: Record shows timed/done actuals as seconds/completion. Evidence: `pwa/src/components/SetRow.tsx`; tests/readback in the register.
<a id="ui-discard-receipt"></a>

- [x] UI-DISCARD-RECEIPT: Refused discards show refusal instead of success. Evidence: `pwa/src/screens/History.tsx, pwa/src/lib/discardOutcome.ts`; tests/readback in the register.
<a id="fb-notes"></a>

- [x] FB-NOTES: Set notes and previous-set notes are implemented. Evidence: `pwa/src/screens/Session.tsx, pwa/src/components/session/NoteSheet.tsx`; tests/readback in the register.
<a id="fb-howto"></a>

- [x] FB-HOWTO: Focus how-to display and owned custom-exercise instructions editing exist. Evidence: `pwa/src/screens/Session.tsx, pwa/src/components/ExerciseDemoSheet.tsx`; tests/readback in the register.
<a id="fb-done-summary"></a>

- [x] FB-DONE-SUMMARY: Completed day has visible state and session statistics. Evidence: `pwa/src/screens/Today.tsx, pwa/src/components/TrainHome.tsx`; tests/readback in the register.
<a id="pl-checkin-capture"></a>

- [x] PL-CHECKIN-CAPTURE: Check-in redesign and personal review are implemented. Evidence: `pwa/src/components/CheckInSheet.tsx, pwa/src/components/CheckinWeek.tsx`; tests/readback in the register.
<a id="fb-reschedule-bulk"></a>

- [x] FB-RESCHEDULE-BULK: Existing-day reschedule and homogeneous prescription defaults exist. Evidence: `supabase/functions/mcp-server/tools/update_planned_workout.ts, supabase/functions/mcp-server/lib/prescriptions.ts`; tests/readback in the register.

<a id="pl-template-warmup"></a>

### PL-TEMPLATE-WARMUP: Template warmup scaling has conflicting documentation

Status: `decision`. Sources: `PLAN-3`.

Files:

- Modify: `pwa/src/lib/data.ts`.
- Modify: `pwa/src/lib/templateLoads.ts`.
- Test: `pwa/src/lib/templateLoads.test.ts`.

Evidence: pwa/src/lib/data.ts:804 comment says warmups are left alone pwa/src/lib/templateLoads.ts:46-68 scales every positive absolute row in the consecutive same-exercise ramp, including warmups pwa/src/lib/data.ts:862-869 now clears unknown refreshed provenance rather than retaining incompatible entered_load

Acceptance assertions:

- Choose fixed warmups or proportional warmups, describe that rule consistently..
- Keep %TM and null/bodyweight rows untouched; never keep authored provenance beside a changed incompatible total..

Decision boundary: Keep existing ramp rule unless Colt chooses otherwise; update the comment after the intended rule is settled.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/lib/templateLoads.test.ts` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="pl-coach-spend-day"></a>

### PL-COACH-SPEND-DAY: Coach spend today compares UTC to user-local SQL dates

Status: `completed_code`. Sources: `PLAN-8, A-171`.

Files:

- Create: `supabase/migrations/20261004030000_owner_local_coach_spend_day.sql`.
- Modify: `pwa/src/lib/coach.ts`.
- Test: `pwa/src/lib/coach.spend.test.ts`.
- Modify: `supabase/migrations`.

Evidence: pwa/src/lib/coach.ts:335 uses toISOString().slice(0,10) supabase/migrations/20260907010000_coach_unpriced_turns.sql:40 buckets by app_tz(user_id)

Acceptance assertions:

- Pacific evening and timezone-crossing cases select the row for the same app_tz day as SQL..
- Do not alter server billing/cap behavior..

Implementation boundary: Replace the UTC lookup with a date derived from the same account timezone as v_coach_spend_daily. If the client has no authoritative app_tz, expose the current account-local date from an owner-readable backend read in a new additive migration. Device-local date alone is insufficient when device and account timezone differ. Add fake-clock tests around UTC midnight and differing account/device zones. Keep since-window and token caps separate.

- [x] Add regression `PL-COACH-SPEND-DAY: Coach spend today compares UTC to user-local SQL dates` to `pwa/src/lib/coach.spend.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/coach.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/coach.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED4/4: Pacific evening showed next UTC day, differing device/account date showed wrong row, missing clock and foreign account still produced totals. GREEN: exact Node22 coach.spend.test.ts 5/5; coach.test.ts + CoachSheet.recovery.test.tsx combined40/40; full PWA tsc -b --force passed; full migration replay and 571 selected-column checks passed; independent review repeated 5/5 and DB replay. Pending: Deploy schema before client and verify Pacific evening and differing account/device timezone with hosted coach spend. No live DDL, paid coach request, or billing change was performed.

<a id="pl-create-atomic"></a>

### PL-CREATE-ATOMIC: Day/template creators can leave empty parents and race indexes

Status: `completed_code`. Sources: `PLAN-12, A-39`.

Files:

- Create: `supabase/migrations/20261004120000_atomic_plan_creation.sql`.
- Modify: `pwa/src/lib/data.ts`.
- Test: `pwa/src/lib/planCopy.test.ts`.
- Modify: `supabase/migrations`.
- Modify: `supabase/functions/mcp-server/tools/upsert_program.ts`.
- Modify: `supabase/functions/mcp-server/tools/repeat_planned_workout.ts`.

Evidence: pwa/src/lib/data.ts:508-539 duplicate reads max+1, inserts parent, then separately reads/inserts children pwa/src/lib/data.ts:757-783 save-template and830-886 apply-template retain same parent/child request split pwa/src/lib/data.ts:1086-1106 manual create reads max+1 then inserts supabase/migrations/20260825120001_schema.sql:72 unique(program_id,day_index)

Acceptance assertions:

- Fault after parent allocation leaves no visible empty copy..
- Replay same operation UUID returns same day with complete rows..
- Concurrent creates get distinct valid indexes, including MCP/PWA contention..
- Keep RLS owner scope and history locks; preserve every copied column..

Implementation boundary: Add a new SECURITY INVOKER RPC for creating the parent and complete prescription payload in one transaction. Lock/allocate the program index at the database boundary, including the cooperating MCP creation paths or explicit conflict-safe retry. Pass stable client operation/day UUIDs through uncertain outcomes; retry must reuse those IDs. Apply authored-load checks before attempting the transaction. Cover duplicate, save-template, apply-template and plain manual create, with failure injection at each boundary and two concurrent callers. Existing used-day mutation locks must remain unchanged.

- [x] Add regression `PL-CREATE-ATOMIC: Day/template creators can leave empty parents and race indexes` to `pwa/src/lib/planCopy.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/planCopy.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/planCopy.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Focused Node22 plan/recovery tests 17/17 and forced PWA typecheck pass; MCP upsert/repeat 10/10 pass. Permanent full-chain PGlite tests prove default-parent/day/prescription rollback, whole multi-day rollback retaining prior draft, exact replay after template deletion without resurrection, changed UUID requests refused, service-only MCP and receipt ACLs, owner scope, stable parent allocation and repeat lookup before source preflight. Full validate-db passes. SQL execution is sequential PGlite; overlapping real Postgres transactions remain a separate service gate. Pending: Hosted migrations, real concurrent Postgres callers and installed-phone recovery remain pending. MCP ambiguous retries require the caller-supplied stable operation_id; omission creates a fresh operation and cannot promise replay.

<a id="pl-markdown-delimiters"></a>

### PL-MARKDOWN-DELIMITERS: Coach markdown strips markers inside identifiers and arithmetic

Status: `completed_code`. Sources: `PLAN-13`.

Files:

- Modify: `pwa/src/lib/markdown.ts`.
- Test: `pwa/src/lib/markdown.test.ts`.

Evidence: pwa/src/lib/markdown.ts:65 inline italics match paired stars/underscores anywhere in text

Acceptance assertions:

- goblet_squat_set and 3*5 and 4*6 preserve their literal markers..
- Existing standalone *italic*, _italic_, **bold**, code and unmatched markers retain supported behavior..

Implementation boundary: Require valid opening/closing delimiter boundaries before creating inline emphasis, using a bounded parser rule suited to this deliberately small markdown subset. Underscores inside identifier words remain text; stars between numeric operands remain text. Add the two reproduced cases plus normal emphasis and adjacent punctuation cases. Continue rendering React elements only, never HTML.

- [x] Add regression `PL-MARKDOWN-DELIMITERS: Coach markdown strips markers inside identifiers and arithmetic` to `pwa/src/lib/markdown.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/markdown.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/markdown.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED3 regressions failed for underscored names, multiple multiplication expressions and spaced literal delimiters. GREEN16 markdown tests; integrated183 tests and full PWA typecheck passed. Pending: Real Coach response and assistive readback acceptance remains pending.

<a id="pl-checkin-closed"></a>

### PL-CHECKIN-CLOSED: Same-sheet pain can attach to an episode just cleared

Status: `completed_code`. Sources: `PLAN-15`.

Files:

- Modify: `pwa/src/components/CheckInSheet.tsx`.
- Test: `pwa/src/components/CheckInSheet.render.test.tsx`.

Evidence: pwa/src/components/CheckInSheet.tsx:137-146 queues close but leaves injuries unchanged; buildCheckinOps at149-159 still receives original injuries pwa/src/lib/checkins.ts:131-143 matches by local closed_on=null;182-184 reuses that ID

Acceptance assertions:

- Successful close makes episode unmatchable immediately in this sheet..
- Same-side new pain creates a new episode before the check-in..
- Failed enqueue does not hide a still-open episode or claim success..

Implementation boundary: After outbox.enqueue(closeEpisodeOp) succeeds, mark the matched local injuries entry closed_on=localDate before subsequent match/build operations. Move or roll back answered-state suppression so a failed enqueue keeps the close question actionable. Disable or serialize dependent submission while a close enqueue is in flight so a same-sheet report cannot race the local closure. Add component tests for success, failure and in-flight close followed by same-side pain.

- [x] Add regression `PL-CHECKIN-CLOSED: Same-sheet pain can attach to an episode just cleared` to `pwa/src/components/CheckInSheet.render.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/components/CheckInSheet.render.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/components/CheckInSheet.render.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED: same-sheet Pain reused the cleared episode; failed close hid the question; rapid close admitted twice. Follow-up RED: account switch retained the private draft and blocked the new owner behind the old action. GREEN: exact Node22 CheckInSheet.render.test.tsx + checkins.test.ts 39/39, full PWA tsc -b --force passed. Pending: Installed phone check-in, forced storage failure/retry, account switch and clinical wording acceptance remain pending. No live check-in or injury was written.

<a id="pl-coach-invalidation"></a>

### PL-COACH-INVALIDATION: Coach TM and goal writes leave mounted PWA reads stale

Status: `completed_code`. Sources: `G04-F05, A-164`.

Files:

- Modify: `pwa/src/lib/planChanges.ts`.
- Modify: `pwa/src/components/CoachSheet.tsx`.
- Modify: `pwa/src/components/TrainingMaxSheet.tsx`.
- Modify: `pwa/src/screens/Today.tsx`.
- Modify: `pwa/src/screens/History.tsx`.
- Modify: `pwa/src/lib/data.ts`.
- Extend test: `pwa/src/screens/Plan.navigation.test.tsx`.

Evidence: pwa/src/lib/planChanges.ts:8-14 recognizes only four program tools, excludes set_training_max and set_goal pwa/src/components/CoachSheet.tsx:280-298 emits change only for that classifier pwa/src/components/TrainingMaxSheet.tsx:67-97 reads on mount/own tick; History has no coach invalidation subscription pwa/src/components/TrainingMaxSheet.tsx:106-110 documents intentional active-session snapshot

Acceptance assertions:

- Completed set_training_max refreshes mounted TM sheet and future-plan resolved loads..
- Completed set_goal refreshes mounted goal card/list..
- Read-only tools do not trigger invalidation..
- Open session staged input/start prescription snapshot stays intact..

Implementation boundary: Define a typed coach write-to-cache invalidation map and events, for TM and goal writes separately from program schedule writes. On completed turn containing these mutations, invalidate their own cached reads and notify mounted consumers to refetch with normal generation guards. Do not reload the page or revise a live session start snapshot. Add integrated CoachSheet-to-mounted-consumer tests and retain current plan-only tests.

- [x] Add regression `PL-COACH-INVALIDATION: Coach TM and goal writes leave mounted PWA reads stale` to `pwa/src/screens/Plan.navigation.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Plan.navigation.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Plan.navigation.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: 2026-10-04: root regression against751b80c failed on ignored SSE result metadata. Root focused PWA suite11files206tests passed (including mounted goal/TM refresh and delayed owner-fenced invalidation); author96focusedtests and root isolated Deno coach index/lib14tests passed. PWA fulltypecheck passed alongside current source. Pending: Paired coach edge/PWA deployment and real authorized MCP program/TM/goal write readback; legacy edge tool-start frames alone never imply write success. Live session snapshot behavior needs phone acceptance.

<a id="pl-exercise-equipment"></a>

### PL-EXERCISE-EQUIPMENT: Custom exercise defaults to consequential dumbbell semantics

Status: `completed_code`. Sources: `G04-F06, A-167`.

Files:

- Modify: `pwa/src/components/NewExerciseSheet.tsx`.
- Test: `pwa/src/components/NewExerciseSheet.test.tsx`.

Evidence: pwa/src/components/NewExerciseSheet.tsx:73 initializes equipment=dumbbell;95 saves it;194 allows save whenever name is nonempty pwa/src/lib/loadEntry.ts:dumbbell inference defaults paired load semantics

Acceptance assertions:

- A named new exercise cannot silently become dumbbell without choosing equipment..
- Chosen dumbbell/barbell/bodyweight/machine saves correct equipment; unknown stays neutral..

Implementation boundary: Replace initial dumbbell state with an unset selection and require equipment selection before enabling Save. Existing Other option persists null deliberately. Add accessible selection guidance and component tests proving no implicit dumbbell save; preserve downstream actual dumbbell inference. This is a bounded correction to inaccurate default metadata, not a redesign of load modes.

- [x] Add regression `PL-EXERCISE-EQUIPMENT: Custom exercise defaults to consequential dumbbell semantics` to `pwa/src/components/NewExerciseSheet.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/components/NewExerciseSheet.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/components/NewExerciseSheet.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED6 component regressions failed (implicit default and missing pressed state). GREEN24 NewExerciseSheet/loadEntry tests, independent rerun24 and PWA typecheck pass. Browser VersionD New exercise form shows no equipment selected and Add to library disabled; choosing Other enables it. Screenshot explicit-equipment.jpg saved; no exercise was created. Pending: Installed-phone selection/readback and real custom-exercise persistence acceptance remain pending.

<a id="pl-exit-route"></a>

### PL-EXIT-ROUTE: Plan completion switches Program users to Train and leaves editor in Back

Status: `completed_code`. Sources: `G04-F07, A-195`.

Files:

- Modify: `pwa/src/screens/Today.tsx`.
- Modify: `pwa/src/components/TrainHome.tsx`.
- Modify: `pwa/src/screens/Plan.tsx`.
- Test: `pwa/src/screens/Plan.navigation.test.tsx`.

Evidence: pwa/src/screens/Today.tsx:1806 opens editor with navigate(/plan/id), no return state pwa/src/screens/Plan.tsx:774-781 finishPlanning saves draft then navigate(/) with push pwa/src/screens/Plan.tsx:1044 back-link also pushes /

Acceptance assertions:

- Program-origin completion returns to Program with selected date..
- Train-origin returns Train..
- Completion replaces editor entry so Back does not resurrect completed editor..
- Save failure retains draft and stays in editor..

Implementation boundary: Pass explicit return route/date in location state for every editor entry path (Program Edit/create/template and Train Review). Consume it in Plan with a safe default for directly opened links. After finishPlanning saves successfully, navigate to saved origin with replace:true. Add router-level origin and Back tests. Keep draft-loss fix and used-day lock intact.

- [x] Add regression `PL-EXIT-ROUTE: Plan completion switches Program users to Train and leaves editor in Back` to `pwa/src/screens/Plan.navigation.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Plan.navigation.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Plan.navigation.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED cold-read failures reproduced indefinite Loading and route assertions reproduced wrong Train return. Exact Node22 author134 tests across7Plan/Today/TrainHome files passed; independent final137tests across8filespassed including14active-session tests after repairing the faithful router mock. PWA typecheckpassed. Running disposable demo Program Edit→Done planning returned /program?date=2026-10-03, Back remained Program without reopening editor. Screenshot docs/audits/artifacts/2026-10-03-plan-program-return.jpg. Used-day lock and failed-draft-save tests passed. Pending: Phone and deployed service acceptance remain pending. Cold failures are controlled tests; no production read failure was forced. The demo routing check does not validate database writes.

<a id="fb-future-start"></a>

### FB-FUTURE-START: Upcoming workout start is explicitly supported against user feedback

Status: `decision`. Sources: `6800f8bc-82ec-4bfe-ba43-c098d2c17d6d`.

Files:

- Modify: `pwa/src/screens/Today.tsx`.
- Test: `pwa/src/screens/Today.test.ts`.

Evidence: pwa/src/screens/Today.tsx:396-401 canDoWorkoutNow includes UPCOMING pwa/src/screens/Today.tsx:1659-1660 derives canDoNow;1726-1735 Do this workout now calls start(w), independently of scheduled date

Acceptance assertions:

- If prohibited, future cards and preview paths cannot start before date while read-only preview remains..
- If retained, clarify why and close feedback only after human acceptance..

Decision boundary: Colt must choose whether future start is prohibited or an intentional explicit detour.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/screens/Today.test.ts` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="fb-howto-maintenance"></a>

### FB-HOWTO-MAINTENANCE: Periodic custom how-to content updates need policy and ownership

Status: `decision`. Sources: `e3d56118-6f23-4a29-b41e-d0297fb2814b`.

Files:

- Modify: `supabase/functions/mcp-server/tools/manage_exercises.ts`.
- Modify: `pwa/src/components/ExerciseDemoSheet.tsx`.
- Extend test: `pwa/src/screens/Plan.navigation.test.tsx`.

Evidence: Owned custom exercise instructions CRUD exists in manage_exercises.ts; no periodic updater or content coverage proof found in inspected PWA/MCP paths

Acceptance assertions:

- Define which exercises need steps, approved evidence sources, update review policy and cadence; capability existence does not prove content completion..

Decision boundary: Choose manual on-demand curation versus periodic proposals and approve content scope before scheduling.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/screens/Plan.navigation.test.tsx` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="fb-bodyweight-energy"></a>

### FB-BODYWEIGHT-ENERGY: Bodyweight trend plus energy/body-feeling comparison is only partial

Status: `decision`. Sources: `60d99b24-baee-4b37-a187-5b02cf72a258`.

Files:

- Modify: `pwa/src/components/BodyweightRow.tsx`.
- Modify: `pwa/src/components/CheckInSheet.tsx`.
- Modify: `pwa/src/components/CheckinWeek.tsx`.
- Modify: `pwa/src/screens/History.tsx`.
- Extend test: `pwa/src/screens/Plan.navigation.test.tsx`.

Evidence: pwa/src/components/BodyweightRow.tsx:74-99 shared v_bodyweight capture pwa/src/components/CheckInSheet.tsx:317-330 captures energy pwa/src/components/CheckinWeek.tsx:164-174 shows energy cells; no inspected shared bodyweight/energy/body-image trend surface

Acceptance assertions:

- Joint comparison should state time grouping and missing-data behavior; preserve typed bodyweight and avoid causal claims..

Decision boundary: Define desired comparison and feeling capture first; do not call separate bodyweight/energy widgets the requested joint trend.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/screens/Plan.navigation.test.tsx` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="pl-failed-read"></a>

### PL-FAILED-READ: Plan failed reads remain indefinitely loading

Status: `completed_code`. Sources: `A-129`.

Files:

- Modify: `pwa/src/screens/Plan.tsx`.
- Test: `pwa/src/screens/Plan.navigation.test.tsx`.
- Test: `pwa/src/screens/Plan.done.test.tsx`.

Evidence: pwa/src/screens/Plan.tsx:357-369 reports failed plan/prescription promises but stores no failed/loading completion state. pwa/src/screens/Plan.tsx:508 returns Loading whenever list is null;1085 keeps Loading whenever prescriptions are null; no retry control on these failures.

Acceptance assertions:

- Cold failed list read ends Loading and offers retry; retry loads correct day..
- Cold failed prescription read says unavailable instead of indefinite Loading or zero exercises..
- Superseded old-route errors cannot replace current success or fail current route..
- Warm-cache stale content stays available; failed save retains draft..

Implementation boundary: Add per-read status (loading/error/success) for list and prescriptions. Set status only when loadGen equals the active generation, for both success and catch. On cold failure render unavailable with a retry calling reload. Do not equate failed reads with absent day or zero prescriptions. Keep old displayed data during same-day refresh when available; clear old-day rows on navigation as now. Add rejected-list, rejected-prescription, successful retry and late-old-error tests.

- [x] Add regression `PL-FAILED-READ: Plan failed reads remain indefinitely loading` to `pwa/src/screens/Plan.navigation.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Plan.navigation.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Plan.navigation.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED cold-read failures reproduced indefinite Loading and route assertions reproduced wrong Train return. Exact Node22 author134 tests across7Plan/Today/TrainHome files passed; independent final137tests across8filespassed including14active-session tests after repairing the faithful router mock. PWA typecheckpassed. Running disposable demo Program Edit→Done planning returned /program?date=2026-10-03, Back remained Program without reopening editor. Screenshot docs/audits/artifacts/2026-10-03-plan-program-return.jpg. Used-day lock and failed-draft-save tests passed. Pending: Phone and deployed service acceptance remain pending. Cold failures are controlled tests; no production read failure was forced. The demo routing check does not validate database writes.

<a id="pl-history-selection"></a>

### PL-HISTORY-SELECTION: Historical empty selected-exercise finding changed with Record redesign

Status: `completed_code`. Sources: `A-183`.

Files:

- Modify: `pwa/src/screens/History.tsx`.
- Test: `pwa/src/screens/History.record.test.tsx`.

Evidence: pwa/src/screens/History.tsx:215 selected exercise now starts null and is an explicit detail route within Record, independent of the logged-only list. pwa/src/screens/History.tsx:885-895 explicit Record back control and selectedName header let user return;1197-1199 explains empty recent history as Nothing logged yet. pwa/src/components/charts/E1rmChart.tsx:23 and VolumeChart.tsx:16 explicitly explain missing data; full library deliberately permits selecting unlogged exercises.

Acceptance assertions:

- After final-set void detail either explains no remaining live data for that named exercise or intentionally returns to Record..
- No stale actual set reappears from cache; no silent switch to a different exercise..
- Unlogged full-library detail remains supported..

Investigation boundary: Reproduce final-set void while selected under online and offline conditions. Do not automatically select a different exercise from an explicit library detail.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `pwa/src/screens/History.record.test.tsx` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/screens/History.record.test.tsx` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: Current Node22 History.record.test.tsx31/31 pass, including two new final-set-void cases asserting durable void admission,pending void filtering,selected Back Squat heading,Nothing logged yet and return to Record online/offline. Real IndexedDB bodyweight cache replacement regression1/1 also passes and now permanently tracks the corrected same-source-id replacement behavior from7deccb8. Log /private/tmp/strength-history-selection-green.log. Pending: Installed-phone usability acceptance remains separate; reopen this ID only if current explicit detail/empty state or return control fails. This is not evidence of other historical queue incidents.

<a id="pl-open-actuals"></a>

### PL-OPEN-ACTUALS: Recorded actual-set analytics and completed-session counts use different facts

Status: `decision`. Sources: `A-184`.

Files:

- Reference: `supabase/migrations/20260924003054_native_load_units.sql`.
- Reference: `supabase/migrations/20260906040000_v_weekly_summary.sql`.
- Modify: `pwa/src/screens/History.tsx`.
- Modify: `pwa/src/components/SessionHistory.tsx`.
- Extend test: `pwa/src/screens/Plan.navigation.test.tsx`.

Evidence: supabase/migrations/20260924003054_native_load_units.sql:85-94 latest v_live_sets definition excludes discarded sessions and voids, and intentionally has no ended_at filter. supabase/migrations/20260906040000_v_weekly_summary.sql:19-25 trained CTE measures v_live_sets actuals;29-35 sessed CTE counts only ended sessions. pwa/src/screens/History.tsx:481-501 explicitly treats sets logged on this phone as real actual sets, while SQL-derived charts use server rows.

Acceptance assertions:

- Metric labels distinguish recorded working sets/tonnage from completed sessions..
- Do not silently exclude valid actual sets solely because session is open or abandoned..
- If finished-only metrics are chosen, define how late offline sets and abandoned sessions are represented before changing views..

Decision boundary: Choose whether analytics should reflect recorded work immediately or only finished sessions; default preserves captured actuals and clarifies completed-session labels.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/screens/Plan.navigation.test.tsx` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.
