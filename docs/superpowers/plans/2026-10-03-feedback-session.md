---
status: active
---

# Feedback session implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkboxes for tracking.

**Goal:** Resolve current session defects using witnessed failures and exact readback, while retaining verified completed work.

**Architecture:** Use existing ownership, outbox, formatting and transaction boundaries. Each canonical ID owns one reviewed deliverable; linked aliases are source records of that consequence. Reproduction and decision gates precede speculative changes.

**Tech stack:** React/TypeScript, Vite/Vitest, IndexedDB, Supabase/Postgres, Deno Edge Functions and Node validation scripts.

**Spec:** [Current register](../../roadmaps/issue-register.md), [full evidence](../../roadmaps/issue-register.json), [browser/production observations](../../audits/2026-10-03-remediation-evidence.md), and `session` domain evidence under `docs/audits/2026-10-03-*`.

Branch for this plan: `docs/feedback-remediation`. Execution candidate: `fix/feedback-session` after fresh work inventory. Source pin: `c3df56e`; product-equivalent branch base: `260fc91`.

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

<a id="ss-integrity"></a>

- [x] SS-INTEGRITY: Latest-set actions and durable correction ordering. Evidence: `pwa/src/screens/Session.tsx, pwa/src/lib/corrections.ts`; tests/readback in the register.
<a id="ss-timed"></a>

- [x] SS-TIMED: Timed-set admission and correction retain duration. Evidence: `pwa/src/screens/Session.tsx, pwa/src/lib/data.ts`; tests/readback in the register.
<a id="ss-failed-read"></a>

- [x] SS-FAILED-READ: Failed uncached bootstrap disables LOG. Evidence: `pwa/src/screens/Session.tsx, pwa/src/lib/data.ts`; tests/readback in the register.
<a id="ss-circuit"></a>

- [x] SS-CIRCUIT: Circuits rest only after unfinished members complete. Evidence: `pwa/src/screens/Session.tsx, pwa/src/lib/sessionFocus.ts`; tests/readback in the register.
<a id="ss-finish-draft"></a>

- [x] SS-FINISH-DRAFT: Finish warns before staged-set draft is discarded. Evidence: `pwa/src/screens/Session.tsx`; tests/readback in the register.
<a id="ss-note-freshness"></a>

- [x] SS-NOTE-FRESHNESS: Fresh server note beats acknowledged cached text. Evidence: `pwa/src/screens/Session.tsx`; tests/readback in the register.
<a id="ss-bodyweight"></a>

- [x] SS-BODYWEIGHT: Finish bodyweight preserves typed provenance. Evidence: `pwa/src/screens/End.tsx`; tests/readback in the register.
<a id="ss-terminal-lock"></a>

- [x] SS-TERMINAL-LOCK: End and discard share one synchronous action lock. Evidence: `pwa/src/screens/End.tsx`; tests/readback in the register.
<a id="ss-rest-silent"></a>

- [x] SS-REST-SILENT: Background rest-alert errors cannot interrupt set logging. Evidence: `pwa/src/lib/push.ts, pwa/src/screens/Session.tsx`; tests/readback in the register.
<a id="ss-rest-disable"></a>

- [x] SS-REST-DISABLE: Rest mirror clears when auto-rest is disabled. Evidence: `pwa/src/screens/Session.tsx`; tests/readback in the register.
<a id="ss-start-durable"></a>

- [x] SS-START-DURABLE: Session pointer follows durable session admission. Evidence: `pwa/src/screens/Today.tsx`; tests/readback in the register.
<a id="ss-skips-capture"></a>

- [x] SS-SKIPS-CAPTURE: Finished session preserves skipped entry context. Evidence: `pwa/src/screens/End.tsx, pwa/src/lib/skips.ts`; tests/readback in the register.
<a id="ss-load-display"></a>

- [x] SS-LOAD-DISPLAY: Load units, authored precision and plate defaults have implementations. Evidence: `pwa/src/lib/plates.ts, pwa/src/lib/displayLoad.ts`; tests/readback in the register.
<a id="ss-extra-set"></a>

- [x] SS-EXTRA-SET: Completed exercise offers intentional extra set or advance. Evidence: `pwa/src/screens/Session.tsx`; tests/readback in the register.
<a id="ss-focus-cues"></a>

- [x] SS-FOCUS-CUES: Focus has one header and reachable coach cues. Evidence: `pwa/src/App.tsx, pwa/src/screens/Session.tsx`; tests/readback in the register.
<a id="feedback-intake-test"></a>

- [x] FEEDBACK-INTAKE-TEST: Feedback delivery test reached live table. Evidence: `pwa/src/components/ReportBugSheet.tsx`; tests/readback in the register.

<a id="ss-warmup"></a>

### SS-WARMUP: Already warm returns to warmup after logging

Status: `completed_code`. Sources: `04f02d9c-e7da-4b68-84f4-d06832cb927c, ef10d001-8229-4892-90b8-62c6799c8e01, cb2c398c-0c60-48c7-ac9b-798cfa90b62f`.

Files:

- Modify: `pwa/src/screens/Session.tsx`.
- Modify: `pwa/src/lib/skips.ts`.
- Modify: `pwa/src/screens/End.tsx`.
- Test: `pwa/src/screens/Session.focus.test.tsx`.
- Test: `pwa/src/lib/skips.test.ts`.

Evidence: Session.tsx:1661 and3913 only changes draft type; reproduced in VersionD browser

Acceptance assertions:

- Choice survives two working logs, switching entry and reload; manual warmup and undo remain.
- Working exercise progress unaffected; no fake sets; Finish writes warmups scope once.

Implementation boundary: Add isExerciseSkipped(skips:Record<string,SkipRecord>,entryKey:string):boolean and areWarmupsSkipped(skips:Record<string,SkipRecord>,entryKey:string):boolean in skips.ts. Already warm persists a warmups-scope SkipRecord through existing owner-bound session cache, then stages working. Replace key-presence-as-exercise-skip checks in Session and End summaries with scope-aware helpers. Logging a working set must not erase warmup choice; manual warmup logging is permitted and explicit Undo restores automatic warmups. Keep account exercise prefs unchanged.

- [x] Add regression `SS-WARMUP: Already warm returns to warmup after logging` to `pwa/src/screens/Session.focus.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED witnessed warmups returning after the first working log and a deferred-cache rollback race. GREEN119 focused tests; integrated183 tests and full PWA typecheck passed. Disposable browser VersionD at402x812 logged two100kgx5 working sets after Already warm and advanced to Farmers Walk instead of returning to warmups. Pending: Installed-phone reload/suspend and actual service Finish skip receipts remain pending; mock browser service labels are not remote receipts.

<a id="ss-final-rest"></a>

### SS-FINAL-REST: Final paired/circuit member counts round work as rest

Status: `completed_code`. Sources: `06338313-6b19-4d5c-bcf7-e0e6481e5c09`.

Files:

- Modify: `pwa/src/lib/sessionFocus.ts`.
- Test: `pwa/src/lib/sessionFocus.test.ts`.
- Modify: `pwa/src/screens/Session.tsx`.
- Test: `pwa/src/screens/Session.superset.test.tsx`.

Evidence: sessionFocus.ts:243 earlypartnerfinished return;263 finishedfilter; current session finalATG rest253seconds confirmed liveSQL

Acceptance assertions:

- Equal 3 round final A3/B2 yields B second=true, roundOpen=false, rest null.
- Unequal 3/2 later A3 has actual rest; reversed members, skipped/absent and 3 member circuits obey same rule.
- supersetRoundView must not claim independent tail for unfinished final second member.

Implementation boundary: Keep roundPlacement(mine:Pick<RoundCount,"progress">,partner:RoundCount|null):RoundPlacement and circuitPlacement(mine,others). Determine secondOfRound from all actual counts ahead, including just-finished members; determine roundOpenAfter only from unfinished members not ahead. In supersetRoundView, a completed target still ahead of unfinished member belongs to the pending paired round, not tail; skipped partners are independent tails. Update final-round tests and integration payload assertions. Do not rewrite historical rest.

- [x] Add regression `SS-FINAL-REST: Final paired/circuit member counts round work as rest` to `pwa/src/lib/sessionFocus.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/sessionFocus.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/sessionFocus.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED3 new helper regressions failed; GREEN34 helper tests. Equal final-pair screen regression records rest_seconds_actual null, unequal-tail existing regression retains numeric rest. Integrated183 tests and full PWA typecheck passed. Pending: Installed-phone final paired/circuit and unequal-tail timing acceptance remains pending. Circuit helper proof does not establish all native payload timings.

<a id="ss-saved-quote"></a>

### SS-SAVED-QUOTE: Done superset card shows next draft after saved correction

Status: `completed_code`. Sources: `9d7de3b0-5fbb-4f0a-b674-5c1c452e0c94, 59bd6fd3-0436-4eca-b90e-47b96def21f6, de2bb575-acc1-41ea-b19e-5ec420d99c47, 8d6387c9-d6da-4149-a14d-d11ed99ac9df`.

Files:

- Modify: `pwa/src/screens/Session.tsx`.
- Modify: `pwa/src/components/session/SupersetRound.tsx`.
- Test: `pwa/src/screens/Session.regressions.test.tsx`.

Evidence: Session.tsx:3838 cardLine uses draftOf for DONE; SupersetRound.tsx:28/86 combines line withdone Browser corrected25to27.5; Fixlast read27.5 butdonecard25

Acceptance assertions:

- After A1 correct 25 to 27.5, done card and Fix last quote 27.5.
- A2 draft stays 30x12; exact replacement receipt belongs to replacement UUID.
- No latest-set action targets a voided UUID.

Implementation boundary: Extend RoundMemberCard with valueRole:"logged"|"next" and receipt?:ReactNode (same render contract as RestLastSetCard; caller builds receiptFor(exactSet.id)). Build logged line for done state from latest live set of correct entry and kind in current round, sorted by performed_at/set_index; if no matching logged row, omit value and do not invent one. NEXT/NOW cards quote staged draft with explicit Next label. Current correction and draft remain separate; never copy correction into next draft automatically.

- [x] Add regression `SS-SAVED-QUOTE: Done superset card shows next draft after saved correction` to `pwa/src/screens/Session.regressions.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Session.regressions.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Session.regressions.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED showed DONE25kg after correction27.5kg; GREEN14regression +3component tests and full PWA typecheck. Browser VersionD corrected FacePull25to27.5kgx15: DONEcard and reopened Fixlast quote27.5; A2 remains Next30kgx12. Screenshot saved at docs/audits/artifacts/2026-10-03-corrected-card.jpg; demo receipt is mocked. Pending: Installed-phone and exact remote replacement/void receipts remain pending; browser demo Saved label does not establish production persistence.

<a id="ss-active-name"></a>

### SS-ACTIVE-NAME: Rest dock names A1 but not the next exercise

Status: `completed_code`. Sources: `59bd6fd3-0436-4eca-b90e-47b96def21f6, de2bb575-acc1-41ea-b19e-5ec420d99c47, 8d6387c9-d6da-4149-a14d-d11ed99ac9df`.

Files:

- Modify: `pwa/src/screens/Session.tsx`.
- Modify: `pwa/src/components/RestTimer.tsx`.
- Test: `pwa/src/screens/Session.focusD.test.tsx`.

Evidence: Browser: SupersetArest ->LOADNEXT A1Pin25kg,LogA1; noFacePull name visible Session.tsx:3809 nextSetTag

Acceptance assertions:

- Rest and working dock say A1 Face Pull/A2 Triceps Pushdown; NOW is clear without color.
- Long names wrap without obscuring actions.

Implementation boundary: Build nextSetTag from nowEntry.name and existing round/member tag plus position; retain accessible editor exercise name. Do not add another editor or change member-by-member logging.

- [x] Add regression `SS-ACTIVE-NAME: Rest dock names A1 but not the next exercise` to `pwa/src/screens/Session.focusD.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focusD.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focusD.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED regressions witnessed missing member names; GREEN19 FocusD tests, root integrated34 FocusD/End tests. Earlier task-scoped PWA typecheck passed; current in-flight queue typecheck is being repaired separately. Browser402x812 verified NOW A1 Face Pull, NOW A2 Triceps Pushdown, then NEXT A1 Face Pull set2of3. An80-character unbroken disposable fixture wraps54px without overflow (tag scrollWidth==clientWidth378), End rest44px, geometry probe zero violations. Fixture restored exactly; two screenshots saved under docs/audits/artifacts. Pending: Installed-phone superset switching, VoiceOver and native keyboard/safe-area acceptance remain pending. Demo Saved receipts are mocked, not service proof.

<a id="ss-short-layout"></a>

### SS-SHORT-LAYOUT: Rest region collapses under dock in landscape

Status: `completed_code`. Sources: `daeafae1-2ba9-48b6-81fc-9c9b569dd5a4, 344a9017-ebc1-41cd-8a7d-f1e891da548f, c41ae185-2afd-4007-bf4a-64c2d9d4503b, 1ae06abf-d6d9-420a-8400-22d6543aeeed, 7503c79a-442a-443c-8f8c-bd08e1b49335, 9e2fbdba-0b3c-49e0-a3ed-a583b44464bc, fc9ec7c1-3f22-4cfd-9dbd-dd02436d30fc, 76fb4055-8dd5-46ad-ae11-a1a1039c6b3c, 08815e37-9429-405d-8c15-55580f8757f0, A-128`.

Files:

- Modify: `pwa/src/styles.css`.
- Modify: `pwa/src/components/session/FocusDeck.tsx`.
- Browser probe: `pwa/e2e/focus-layout.mjs`.
- Test: `pwa/src/components/session/FocusDeck.test.tsx`.

Evidence: styles.css:3392/3517/3541/3703; browser812x402 middle16px anddocktop136overlapmiddle189 402x812 MOREy529 overlayswarmuprow507-554

Acceptance assertions:

- No MORE-control collision; no dock over status/rest/receipt.
- 402x812, 812x402, 320x568, long name, enlarged text, keyboard, safe area: every action and receipt reachable.
- 44px targets; type>=11px; role-token colors.

Implementation boundary: Keep normal portrait three-band layout. For short-height/keyboard, use one outer scroll with dock in normal flow or a verified compact dock; never collapse middle under minimum-height controls. Place MORE outside interactive content or reserve its own space. Measure rectangles after scrolling, viewport resize and sheet close; add browser geometry assertions to existing demo/e2e harness without asserting jsdom geometry.

- [x] Add regression `SS-SHORT-LAYOUT: Rest region collapses under dock in landscape` to `pwa/src/components/session/FocusDeck.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/components/session/FocusDeck.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/components/session/FocusDeck.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: ActualChromeRED812x402middle16px with dock overlap. Component adaptive-mode RED1thenGREEN26; combinedSession/FocusDeck185tests and PWA typecheck pass. Browser geometry probe zero violations at402x812,812x402,320x568; long-name landscape and130percent text observed. Numeric sheet survived resize and Cancel restored focus.130percent rest MORE occupies495-518 above dock522; scrolling to working reveals47px control460.7-507.7 and removes MORE. Geometry JSON and responsive-rest screenshot saved under docs/audits/artifacts. Pending: Native iPhone keyboard, home-indicator safe area, service-worker update and human acceptance remain pending. Desktop viewport resize/text emulation do not close those gates.

<a id="ss-icons"></a>

### SS-ICONS: Header settings/report icon style mismatch

Status: `decision`. Sources: `e33aac56-dda3-4d5e-b2d6-033ff4a6f22a`.

Files:

- Modify: `pwa/src/App.tsx`.
- Modify: `pwa/src/styles.css`.
- Extend test: `pwa/src/screens/Session.focus.test.tsx`.

Evidence: App.tsx Unicodegear; phone-sized browser header inspected

Acceptance assertions:

- Settings/report share stroke, size, alignment; targets>=44px; accessible names retained.

Decision boundary: Choose consistent existing SVG geometry while retaining actions

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/screens/Session.focus.test.tsx` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="ss-correction-incident"></a>

### SS-CORRECTION-INCIDENT: Today reported lost corrections lack intended values

Status: `needs_reproduction`. Sources: `9d7de3b0-5fbb-4f0a-b674-5c1c452e0c94`.

Files:

- Modify: `pwa/src/screens/Session.tsx`.
- Modify: `pwa/src/lib/outbox.ts`.
- Modify: `pwa/src/lib/sync.ts`.
- Test: `pwa/src/screens/Session.regressions.test.tsx`.

Evidence: Live25raw/24live/1voided; noGoblet/ATGreplacement Demo reproduction proves one misleadingquote but not the reported lostwrite

Acceptance assertions:

- Both members before/during/after rest correct and read back exact UUIDs.
- Offline enqueue failure keeps original and draft; sending replacement before void.
- Lost values never invented or historical rows repaired without evidence.

Investigation boundary: Capture intended correction and exact replacement/void receipts before a transport patch

- [ ] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [ ] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [ ] If reproduced, add a permanent regression in `pwa/src/screens/Session.regressions.test.tsx` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/screens/Session.regressions.test.tsx` to witness failure. Otherwise no speculative product patch is permitted.
- [ ] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

<a id="ss-finish-idempotency"></a>

### SS-FINISH-IDEMPOTENCY: Finish retry allocates new skip UUIDs

Status: `completed_code`. Sources: `SESS-8`.

Files:

- Modify: `pwa/src/lib/skips.ts`.
- Modify: `pwa/src/screens/End.tsx`.
- Test: `pwa/src/screens/End.test.tsx`.

Evidence: skips.ts:78 sessionSkipRows callsuuid perinvocation; End.tsx:446 close/skips beforefalliblecleanup

Acceptance assertions:

- Failure after enqueue and remount retry reuses skip UUIDs; one row per entry.
- Close and skip dependents remain owner-bound and no fake completion.

Implementation boundary: Persist session-specific Finish operation rows and IDs in owner-bound kv before enqueue; retries read same snapshot. Avoid mapping grouped entries merely by exercise_id. Make post-admission cleanup independently retryable; clear operation only after exact receipts or preserve recovery witness. Test failure after skip enqueue and mid cleanup/remount, not only double tap.

- [x] Add regression `SS-FINISH-IDEMPOTENCY: Finish retry allocates new skip UUIDs` to `pwa/src/screens/End.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/End.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/End.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED changed skip UUIDs on partial-admission retry. Controlled regression RED bypassing snapshot reuse lost skip after mid-cleanup/remount; restored implementation GREEN14End tests and full PWA typecheck. Covers both terminal guard, owner checks before admissions and independently caught post-admission flush/cleanup failures. Pending: Installed-phone interrupted Finish and exact remote close/skip receipts remain pending; retained snapshot is local recovery evidence.

<a id="ss-wakelock-race"></a>

### SS-WAKELOCK-RACE: Wake lock pending requests can overwrite sentinels

Status: `completed_code`. Sources: `SESS-10, A-61`.

Files:

- Modify: `pwa/src/hooks/useWakeLock.ts`.
- Test: `pwa/src/hooks/useWakeLock.test.ts`.

Evidence: useWakeLock.ts:73 sentinel set onlyonresolution; duplicatevisible canrequesttwice

Acceptance assertions:

- Two visibility events while pending issue one current request.
- Hidden/unmount before resolution releases result; future visible can acquire.
- No sentinel survives unmount.

Implementation boundary: Keep useWakeLock(enabled:boolean):void. Track inFlight plus acquisition generation; release stale resolutions and clear pending on resolve/reject. Test deferred promise across hidden/visible/unmount.

- [x] Add regression `SS-WAKELOCK-RACE: Wake lock pending requests can overwrite sentinels` to `pwa/src/hooks/useWakeLock.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/hooks/useWakeLock.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/hooks/useWakeLock.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

<a id="ss-notes-mount"></a>

### SS-NOTES-MOUNT: Local note wins forever after edit during same mount

Status: `completed_code`. Sources: `FOLLOWUP-NOTE-MOUNT`.

Files:

- Modify: `pwa/src/screens/Session.tsx`.
- Test: `pwa/src/screens/Session.focus.test.tsx`.

Evidence: Session.tsx:533/1058 notesTouchedRef nevercleared

Acceptance assertions:

- Pending local note preserved; confirmed local note no longer hides newer other phone note.
- Concurrent same-set edit conflict does not silently overwrite newer read.

Implementation boundary: Use existing queued note operations/receipt plus exact note text/version, not a permanent touched-ID set; add two-device ordered re-read fixture.

- [x] Add regression `SS-NOTES-MOUNT: Local note wins forever after edit during same mount` to `pwa/src/screens/Session.focus.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author baseline replay witnessed five real note-refresh/cache-scope failures. Root review added anonymous-empty and A-B-A reader regressions that failed2/4 before repairing per-call owner/cache predicates. Final root setNotes/data.notes/Session.focus/History.record suite136/136 and fullPWA typecheck passed; independent note/data review72/72 (includes overlapping tests) approved final repair. Cache writes use delayed predicate guards; durable admissions survive unmount/account change without late UI/cache publication. Logs /private/tmp/strength-note-owner-red.log, /private/tmp/strength-notes-final.log, /private/tmp/strength-notes-final-type.log. Pending: Installed-phone and live two-device edits, acknowledgments and foreground lifecycle acceptance remain pending. Tests use controlled service/outbox fixtures and IndexedDB; no production notes were changed.

<a id="ss-session-pagination"></a>

### SS-SESSION-PAGINATION: Session set read has implicit PostgREST row cap

Status: `completed_code`. Sources: `A-110`.

Files:

- Modify: `pwa/src/lib/data.ts`.
- Test: `pwa/src/screens/Session.focus.test.tsx`.
- Test: `pwa/src/lib/data.test.ts`.

Evidence: data.ts:1968 selectorderwithoutpagination/limit

Acceptance assertions:

- Over response cap reads all live rows once; last index exact; partial failure disables write when completeness unknown.

Implementation boundary: Add deterministic ordered pagination performed_at,id to getServerSessionSets; preserve cache/read unknown distinction and owner-generation guards. Cache only complete result. Test >page-size, equal timestamps, failure page 2 and no duplicate index.

- [x] Add regression `SS-SESSION-PAGINATION: Session set read has implicit PostgREST row cap` to `pwa/src/screens/Session.focus.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED regressions covered pagination/count caps and all reviewer failure paths; overlapping pages returned502 rows instead of501 before UUID dedupe. GREEN: author18files312tests before finaldedup; final root16files273/273 including finaldedup and all changed callers; independent reviewer16files306/306 at prior snapshot; fullPWA tsc -b --force passed. Tests cover cached-zero/legacy/nonempty receipt admission, owner/epoch/CAS changes, fresh-cache failure, local during-read admission, remote voided cache exclusion, aggregate2500sets and discarded cached20→19 completeness. Pending: Installed-phone offline resume, large hosted session, cross-device correction/void, and simultaneous page mutation acceptance remain pending. Offset scans are not frozen SQL snapshots; concurrent inserts/deletes can still affect coverage despite UUID dedupe. No live training write was performed.

<a id="ss-test-isolation"></a>

### SS-TEST-ISOLATION: End offline-once test fails only in combined run

Status: `needs_reproduction`. Sources: `NEW-END-TEST-ISOLATION`.

Files:

- Test: `pwa/src/screens/End.test.tsx`.
- Modify: `pwa/src/screens/End.tsx`.

Evidence: Combined3files97pass1fail Endtest; isolatedpassed

Acceptance assertions:

- Full End file and combined run consistent; no production guard weakened.

Investigation boundary: Reproduce test teardown race under pinned runtime before product fix

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `pwa/src/screens/End.test.tsx` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/screens/End.test.tsx` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: Pinned Node 22: committed 751b80c snapshot full PWA 152 files/2211 tests pass; current three End files (End.test.tsx, End.finish.test.tsx, End.receipts.test.tsx) 31/31 pass, log /private/tmp/strength-end-isolation-reconcile.log. Fixture owner/lifetime waits landed in ecbd42d. Live feedback read-only refresh 2026-10-04 09:32:29 UTC: 54 rows, all source-indexed, no new UUIDs, none marked resolved in production; artifact docs/audits/artifacts/2026-10-04-feedback-refresh.json. Pending: Reopen this ID if the pinned combined run fails again with current fixture evidence. No phone gate applies to a test-only isolation finding; product acceptance stays on its respective issue.

Implementation receipt: Exact Node22.23.3 and committed Vitest4.1.11 in fresh isolated install: full PWA 159files/2263tests pass. Focused sessionSets+Outbox43/43 and route13/13 pass. Queue review awaits its derived seven-set snapshot; navigation waits for rendered route. Production build passed on the same product source (90ece18). Pending: Remote CI and installed-phone/service acceptance remain pending. Local fixture reliability does not establish those gates.

<a id="ss-node-pin"></a>

### SS-NODE-PIN: Documented Node 22 test runtime is not pinned

Status: `completed_code`. Sources: `NEW-SESS-1`.

Files:

- Create: `.nvmrc`.
- Modify: `pwa/package.json`.
- Modify: `scripts/package.json`.
- Modify: `.github/workflows/ci.yml`.
- Extend test: `pwa/src/screens/Session.focus.test.tsx`.

Evidence: No.nvmrc/.node-version or packageengines present; Node26localStoragewarning

Acceptance assertions:

- Local/CI Node 22, no experimental global localStorage drift; required tests pass.

Implementation boundary: Add .nvmrc 22 and engines >=22 <23 to appropriate Node package files if CI still 22; document setup. Run under actual 22, do not simulate by bypassing app guards.

- [x] Add `.nvmrc` and package/lock engine declarations, and make CI read the version file.
- [x] Verify actual Node 22.23.3, run 17 config/deploy contract tests, and pass PWA typecheck and build.
- [x] Complete independent Luna review of the runtime configuration.
- [x] Record the implementation and validation boundary in the register and execution evidence.
- [ ] Confirm remote CI after an authorized push. No remote write was made here.

Ruling: config text in a component test would only mirror implementation. The real runtime and existing behavioral suites exercise this contract. The first integrated Node22 run has three warmup-test timing failures being repaired separately.

<a id="ss-extra-admission"></a>

### SS-EXTRA-ADMISSION: Added exercise has no durable save guard

Status: `completed_code`. Sources: `A-12, G03-F05`.

Files:

- Modify: `pwa/src/screens/Session.tsx`.
- Test: `pwa/src/screens/Session.portreview.test.tsx`.

Evidence: Session.tsx:2343 publishesextras before awaitcache;4561 busy=false; still-open scheme canresubmit

Acceptance assertions:

- Repeated save while pending/failure adds one extra; failed cache retains retryable declaration.
- Jumping to existing exercise creates no duplicate.

Implementation boundary: Add declaration-saving ref plus rendered busy state; build candidate from current extras ref keyed by exercise_id, enforce owner/session epoch, await cache transaction before state. Keep declaration open on failure, no ghost entry. Test second tap before and after React rerender while first cache promise pending.

- [x] Add regression `SS-EXTRA-ADMISSION: Added exercise has no durable save guard` to `pwa/src/screens/Session.portreview.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Session.portreview.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Session.portreview.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED14tests1failed: repeated taps started two cache writes. GREEN115tests across portreview/focus/regressions; independent101portreview/focus tests pass after batched and post-render taps, failed retry, invalidation and newer-editor cases. An isolated HEAD88ce72d plus this two-file patch passes Node22typecheck. Full isolated suite2089pass5fail is under separate fixture/timing followup, plus one omitted fixture copied into snapshot. Pending: Installed-phone storage failure and user acceptance remain pending. Closing an editor does not cancel an already-submitted save. Full suite needs the separately tracked test followup; no real training was changed.

<a id="ss-pending-void-recovery"></a>

### SS-PENDING-VOID-RECOVERY: Session recovery ignores durable queued void IDs

Status: `completed_code`. Sources: `A-177, G03-F06`.

Files:

- Modify: `pwa/src/screens/Session.tsx`.
- Modify: `pwa/src/lib/outbox.ts`.
- Test: `pwa/src/screens/Session.focus.test.tsx`.

Evidence: Session.tsx:1003 cachedvoidsonly;pendingVoidIds exists butnotcalledhere

Acceptance assertions:

- Cached void mirror absent + queued correction/void: old set never reappears; receipt witness not counted.
- Foreign voids never hide current owner data; unreadable queue completeness not assumed.

Implementation boundary: Merge outbox.pendingVoidIds() through owner-filtered helper coordinated with PLATFORM-FOREIGN-DEAD-PRIVACY. Retain refused-void visibility/recovery policy explicitly; do not drop rows. Test reload with cached voids missing and queued replacement/void, queue rejection/read error, and account change.

- [x] Add regression `SS-PENDING-VOID-RECOVERY: Session recovery ignores durable queued void IDs` to `pwa/src/screens/Session.focus.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Regression-first three failures reproduced missing-void recovery, unreadable queue and changed identity. Delayed-cache account-switch regression added after review. GREEN85Session focus tests,185combined Session/FocusDeck tests across7files, PWA typecheck. Root added pendingVoidIds to five other Session test harnesses. Pending: Real IndexedDB reload recovery with refused/witness voids and phone account switching remain pending; owner/refused/witness helper behavior remains covered by existing outbox tests.

<a id="ss-substitution-credit"></a>

### SS-SUBSTITUTION-CREDIT: Substitution links actual movement to planned slot

Status: `decision`. Sources: `A-114`.

Files:

- Modify: `pwa/src/screens/Session.tsx`.
- Modify: `pwa/src/lib/entries.ts`.
- Reference: `docs/decisions.md`.
- Extend test: `pwa/src/screens/Session.focus.test.tsx`.

Evidence: Session.tsx:309 explicitly keeps prescription_id whileactual exercisechanges; SQL adherence intentionally credits slot

Acceptance assertions:

- History actual exercise truthful; plan vs actual names swap; no historical rewrite.

Decision boundary: Choose whether adherence means slot completion or exact movement before changing view

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/screens/Session.focus.test.tsx` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="ss-mobile-exit"></a>

### SS-MOBILE-EXIT: Session exit touch-target report needs current-phone check

Status: `needs_reproduction`. Sources: `A-127`.

Files:

- Modify: `pwa/src/screens/Session.tsx`.
- Modify: `pwa/src/styles.css`.
- Extend test: `pwa/src/screens/Session.focus.test.tsx`.

Evidence: Current header andworkout-sheet exit changed sinceSept19; exactphonegeometrypending

Acceptance assertions:

- Every exit control>=44px with safe area; returns without losing draft.

Investigation boundary: Measure exit controls in current layout before patch

- [ ] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [ ] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [ ] If reproduced, add a permanent regression in `pwa/src/screens/Session.focus.test.tsx` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` to witness failure. Otherwise no speculative product patch is permitted.
- [ ] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

<a id="ss-native-timer"></a>

### SS-NATIVE-TIMER: Dynamic Island and native timer surfaces need feasibility

Status: `decision`. Sources: `45083fc8-4256-4e92-85b5-c9b2c3aff4d0`.

Files:

- Reference: `docs/roadmaps/2026-09-19-consolidated-roadmap.md`.
- Extend test: `pwa/src/screens/Session.focus.test.tsx`.

Evidence: PWA clock/restpush exists; nonativewrapper or LiveActivityextension found

Acceptance assertions:

- Explicit cost/platform choice; PWA rest cue works independently.

Decision boundary: Research native platform route before promising PWA code fix

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/screens/Session.focus.test.tsx` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="ss-new-write-acceptance"></a>

### SS-NEW-WRITE-ACCEPTANCE: Fault-handling code exists; new write incident acceptance unproven

Status: `completed_code`. Sources: `342fcf5b-df92-4e73-831e-f84b392b3edf`.

Files:

- Modify: `pwa/src/lib/outbox.ts`.
- Modify: `pwa/src/lib/sync.ts`.
- Modify: `pwa/src/screens/Session.tsx`.
- Extend test: `pwa/src/screens/Session.focus.test.tsx`.

Evidence: Outboxdurability/owner/receipts code and targetedtests; reportnotserver/phone accepted

Acceptance assertions:

- Pending original and correction survive IDB/network/auth transitions; new record not lost.
- Old failed record waiver does not waive new write durability.

Outcome (ST-29, 2026-12-27): `scripts/write-fault-matrix.test.mjs` puts 12 faults at each request of a workout with a twice-corrected set and reads the rows back by exact UUID. Nothing was lost, doubled or saved under another account. Phone acceptance is still pending.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [ ] If reproduced, add a permanent regression in `pwa/src/screens/Session.focus.test.tsx` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.
