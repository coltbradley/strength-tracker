---
status: active
---

# Feedback platform implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkboxes for tracking.

**Goal:** Resolve current platform defects using witnessed failures and exact readback, while retaining verified completed work.

**Architecture:** Use existing ownership, outbox, formatting and transaction boundaries. Each canonical ID owns one reviewed deliverable; linked aliases are source records of that consequence. Reproduction and decision gates precede speculative changes.

**Tech stack:** React/TypeScript, Vite/Vitest, IndexedDB, Supabase/Postgres, Deno Edge Functions and Node validation scripts.

**Spec:** [Current register](../../roadmaps/issue-register.md), [full evidence](../../roadmaps/issue-register.json), [browser/production observations](../../audits/2026-10-03-remediation-evidence.md), and `platform` domain evidence under `docs/audits/2026-10-03-*`.

Branch for this plan: `docs/feedback-remediation`. Execution candidate: `fix/feedback-platform` after fresh work inventory. Source pin: `c3df56e`; product-equivalent branch base: `260fc91`.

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

<a id="platform-auth-offline"></a>

- [x] PLATFORM-AUTH-OFFLINE: Offline expired-token startup preserves local identity and cache. Evidence: `pwa/src/hooks/useAuth.ts, pwa/src/lib/currentUser.ts`; tests/readback in the register.
<a id="platform-anon-empty"></a>

- [x] PLATFORM-ANON-EMPTY: Do not overwrite good cache with anonymous empty response. Evidence: `pwa/src/lib/data.ts, pwa/src/lib/persistedSession.ts`; tests/readback in the register.
<a id="platform-cache-epoch"></a>

- [x] PLATFORM-CACHE-EPOCH: Late reads cannot repopulate invalidated cache within one context. Evidence: `pwa/src/lib/db.ts, pwa/src/lib/data.ts`; tests/readback in the register.
<a id="platform-cache-claim"></a>

- [x] PLATFORM-CACHE-CLAIM: Cache ownership claims serialize before shell mount. Evidence: `pwa/src/lib/db.ts, pwa/src/hooks/useAuth.ts`; tests/readback in the register.
<a id="platform-idb-recovery"></a>

- [x] PLATFORM-IDB-RECOVERY: Recover rejected and terminated IndexedDB opens. Evidence: `pwa/src/lib/db.ts, pwa/src/lib/db.recovery.test.ts`; tests/readback in the register.
<a id="platform-poison-4xx"></a>

- [x] PLATFORM-POISON-4XX: Deterministic request refusal no longer blocks later writes. Evidence: `pwa/src/lib/outbox.ts, pwa/src/lib/outbox.test.ts`; tests/readback in the register.
<a id="platform-export-semantics"></a>

- [x] PLATFORM-EXPORT-SEMANTICS: Export preserves captured set semantics and additional training tables. Evidence: `pwa/src/lib/export.ts, pwa/src/lib/export.test.ts`; tests/readback in the register.
<a id="platform-getsession-reject"></a>

- [x] PLATFORM-GETSESSION-REJECT: Rejected initial auth lookup resolves instead of infinite splash. Evidence: `pwa/src/lib/persistedSession.ts, pwa/src/hooks/useAuth.ts`; tests/readback in the register.
<a id="platform-new-unknown-owner"></a>

- [x] PLATFORM-NEW-UNKNOWN-OWNER: New unknown-owner writes are held instead of sent as next account. Evidence: `pwa/src/lib/outbox.ts, pwa/src/lib/sync.ts`; tests/readback in the register.
<a id="platform-sw-active-draft"></a>

- [x] PLATFORM-SW-ACTIVE-DRAFT: Service-worker activation waits until workout closes. Evidence: `pwa/src/main.tsx, pwa/src/lib/swUpdate.ts`; tests/readback in the register.
<a id="platform-held-privacy"></a>

- [x] PLATFORM-HELD-PRIVACY: Held queue payload is redacted in sheet and export. Evidence: `pwa/src/components/OutboxSheet.tsx, pwa/src/lib/export.ts`; tests/readback in the register.
<a id="platform-session-zero-update"></a>

- [x] PLATFORM-SESSION-ZERO-UPDATE: Session update requires matching returned server row. Evidence: `pwa/src/lib/sync.ts, pwa/src/lib/outbox.ts`; tests/readback in the register.
<a id="platform-enqueue-post-commit"></a>

- [x] PLATFORM-ENQUEUE-POST-COMMIT: Committed enqueue cannot reject from count refresh failure. Evidence: `pwa/src/lib/outbox.ts, pwa/src/lib/outbox.test.ts`; tests/readback in the register.
<a id="platform-reconcile-discard"></a>

- [x] PLATFORM-RECONCILE-DISCARD: Reconciliation cannot discard a now-completed session. Evidence: `pwa/src/lib/data.ts, pwa/src/lib/openSessions.test.ts`; tests/readback in the register.
<a id="platform-outbox-backoff"></a>

- [x] PLATFORM-OUTBOX-BACKOFF: Foreground transient failures receive bounded retry schedule. Evidence: `pwa/src/lib/outbox.ts, pwa/src/lib/outbox.test.ts`; tests/readback in the register.
<a id="ui-toast-announcements"></a>

- [x] UI-TOAST-ANNOUNCEMENTS: Toasts now expose status and alert roles. Evidence: `pwa/src/components/Toasts.tsx, pwa/src/components/Toasts.test.tsx`; tests/readback in the register.
<a id="ui-subpath-icons"></a>

- [x] UI-SUBPATH-ICONS: Build output honors configured base for icon links. Evidence: `pwa/index.html, pwa/vite.config.ts`; tests/readback in the register.
<a id="record-unsent-sets"></a>

- [x] RECORD-UNSENT-SETS: Record includes unsynced sets with phone provenance. Evidence: `pwa/src/screens/History.tsx, pwa/src/screens/History.record.test.tsx`; tests/readback in the register.
<a id="health-redesign-supersedes-readiness"></a>

- [x] HEALTH-REDESIGN-SUPERSEDES-READINESS: Old daily-readiness bugs no longer describe current capture UI. Evidence: `supabase/migrations/20260916000000_checkin_redesign.sql, pwa/src/components/CheckInSheet.tsx`; tests/readback in the register.
<a id="health-checkin-submit"></a>

- [x] HEALTH-CHECKIN-SUBMIT: Ordinary duplicate check-in submit is guarded during save. Evidence: `pwa/src/components/CheckInSheet.tsx, pwa/src/components/CheckInSheet.render.test.tsx`; tests/readback in the register.
<a id="health-checkin-note-limit"></a>

- [x] HEALTH-CHECKIN-NOTE-LIMIT: Current check-in note UI bounds length before queue. Evidence: `pwa/src/components/CheckInSheet.tsx, pwa/src/lib/checkins.ts`; tests/readback in the register.
<a id="platform-calendar-wake"></a>

- [x] PLATFORM-CALENDAR-WAKE: Device local day refreshes on midnight, wake and reconnect. Evidence: `pwa/src/hooks/useLocalToday.ts, pwa/src/hooks/useLocalToday.test.ts`; tests/readback in the register.
<a id="ui-read-order"></a>

- [x] UI-READ-ORDER: Older Today and Record reads are guarded from replacing newer state. Evidence: `pwa/src/screens/Today.tsx, pwa/src/screens/History.tsx`; tests/readback in the register.
<a id="ui-primary-field-labels"></a>

- [x] UI-PRIMARY-FIELD-LABELS: Originally cited report, End, Plan and Coach fields now have accessible names. Evidence: `pwa/src/components/ReportBugSheet.tsx, pwa/src/screens/End.tsx`; tests/readback in the register.

<a id="platform-proxy-4xx"></a>

### PLATFORM-PROXY-4XX: Bare proxy/captive-portal 403/404 may be falsely permanent

Status: `completed_code`. Sources: `CORE-6`.

Files:

- Modify: `pwa/src/lib/outbox.ts`.
- Modify: `pwa/src/lib/sync.ts`.
- Test: `pwa/src/lib/outbox.test.ts`.
- Create: `pwa/src/lib/outbox.gateway404.test.ts`.

Evidence: pwa/src/lib/outbox.ts:282 bare 400/403/404/409/422 still classify dead; no response-content/provenance distinction

Acceptance assertions:

- Capture portal/proxy response without secrets; transient intermediary response must preserve recoverable pending data..

Implementation boundary: ST-30, branch `fix/small-data-bugs`. Original investigation boundary: Reproduce actual response shape before deciding a transport classification change.

- [x] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [x] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [x] If reproduced, add a permanent regression in `pwa/src/lib/outbox.test.ts` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/lib/outbox.test.ts` to witness failure. Otherwise no speculative product patch is permitted.
- [x] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

Implementation receipt: ST-30 (2026-12-22, fix/small-data-bugs): Checked at 5f8a3065. The reported case does not reproduce: in Chromium a portal's 403, 404 or 200 page, with the preflight intercepted or passed, carries no CORS headers, so supabase-js sees a network error (status 0, no code) and the outbox retries it. A bare 403/404 reaches the outbox only from something that answers with CORS headers; with a body it is parked as dead, visible, with Retry offered, and nothing is lost. One shape did lose data: postgrest-js rewrites a 404 with an EMPTY body to success (204, no error), so a direct write (check-ins, symptoms, prompts, feedback, and the fallback path) left the queue unsaved. pwa/src/lib/sync.ts now hands it back as the 404 it was. classify() and deadKind() are unchanged. ST-30 (2026-12-22): pwa/src/lib/outbox.gateway404.test.ts runs the real supabase-js and transport over a fake fetch. RED before: the empty 404 on insert and on update emptied the queue. PostgREST 14.1 probed locally: an upsert answers 200 or 201 (new, replayed and merged rows) and an update that asks for its row answers 200, never 204; its own 404 has a JSON body.

<a id="platform-flush-coalesce"></a>

### PLATFORM-FLUSH-COALESCE: Every flush call adds another full serial run

Status: `completed_code`. Sources: `CORE-7`.

Files:

- Modify: `pwa/src/lib/outbox.ts`.
- Test: `pwa/src/lib/outbox.test.ts`.

Evidence: pwa/src/lib/outbox.ts:625 chain.then(doFlush,doFlush) per call; no queued-run coalescing; enqueue calls flush at :908/:924

Acceptance assertions:

- Ten writes queued during one failed request must not cause ten serial full retry walks; flush waiter covers all committed work..

Implementation boundary: Keep flush():Promise<void>. Replace one-chain-link-per-call with one active walk and a dirty/rerun flag. Awaiters must cover rows durably committed before their flush call; work committed during a walk gets at most one additional walk. Preserve parent-before-child ordering and one refresh per walk. Assert ten concurrent calls after a transient failure do not schedule ten full walks.

- [x] Add regression `PLATFORM-FLUSH-COALESCE: Every flush call adds another full serial run` to `pwa/src/lib/outbox.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Deferred RED showed21 old retry head attempts versus2coalesced attempts and covered a joined waiter with mid-pass work. Independent initialreview92outboxtests+typepassed. Root identified a finalization gap; deterministic WebLock/microtask RED proved late caller resolved with rowpending. Follow-up fixes ownership release insidecoordinatorfinally;93outboxtests andNode22typepassed. Root reviewed finaldiff/regression, existinglease/CAS/backoff/owner paths unchanged. Pending: Installed browser/phone multi-context acceptance remains pending. No deployed queue was manipulated; tests use controlled transport and IndexedDB.

<a id="platform-multi-flush-resurrect"></a>

### PLATFORM-MULTI-FLUSH-RESURRECT: A failing concurrent flusher resurrects an acknowledged row

Status: `completed_code`. Sources: `CORE-8`.

Files:

- Modify: `pwa/src/lib/outbox.ts`.
- Modify: `pwa/src/lib/sync.ts`.
- Test: `pwa/src/lib/outbox.test.ts`.

Evidence: pwa/src/lib/outbox.ts:650 per-instance flush only; :716 ACK deletes row; :832 retry failure unconditional put re-creates same key; :776/:801/:808/:822 also unconditional failure puts pwa/src/lib/sync.ts:42 set_notes merge-upsert can replay stale text over a newer note

Acceptance assertions:

- Two tabs/PWA contexts cannot re-create deleted row or replay old notes/session patches after newer accepted write; inserts retain idempotency..

Implementation boundary: Coordinate flush ownership across same-origin contexts with an explicit lease or Web Lock and a fallback supported by existing browsers. Every failure/status update must conditionally update the current row/version inside a readwrite transaction, never put an old in-memory item after ACK deleted it. Inject A-read/B-ACK-delete/A-failure and older-note/newer-note interleavings. Retain UUID idempotency and crash recovery.

- [x] Add regression `PLATFORM-MULTI-FLUSH-RESURRECT: A failing concurrent flusher resurrects an acknowledged row` to `pwa/src/lib/outbox.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Partial implementation receipt: Reviewed partial implementation: transactional revision/existence guards prevent stale ACK/failure writes; Web Locks and expiring IndexedDB leases serialize same-origin flushes; cache clearing preserves a live lease. Notes carry immutable enqueue stamps and an additive SQL trigger refuses older/equal timestamps. Node22 outbox/db101tests, PWA typecheck, actual migration-chain replay and568selects pass. Lease-expiry late-note regression and SQL older/equal/finite/future checks pass. Session patches still need field-level server ordering before this canonical consequence can close. No migration was deployed. Native Web Locks and deployed PostgreSQL/PostgREST acceptance remain pending.

Implementation receipt: Node22 second-phase author174 focused tests and independent94 tests passed. Full migration-chain replay and567 selected columns passed, covering older/equal ratings, independent Finish fields, malformed/future stamps, owner isolation and original open-session preconditions. Independent demo/Coach batch40 tests passed; running disposable demo logged one set and End session returned Session done, sRPE7. Screenshot docs/audits/artifacts/2026-10-03-session-patch-finish.jpg. PWA typecheck passed before separate Plan test work. Pending: Deploy the additive set-note and session-field migrations before this client; verify deployed PostgREST and real two-context/phone/offline behavior. Demo support is only an approximation; no migration was deployed.

<a id="platform-ownerless-recovery"></a>

### PLATFORM-OWNERLESS-RECOVERY: Unknown-owner rows are intentionally held, without automatic reassignment

Status: `decision`. Sources: `CORE-9`.

Files:

- Modify: `pwa/src/lib/outbox.ts`.
- Modify: `pwa/src/lib/sync.ts`.
- Modify: `pwa/src/components/OutboxSheet.tsx`.
- Reference: `docs/decisions.md`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: pwa/src/lib/outbox.ts:497 null-owner rows never replay; :674 later replayable rows are not generally held behind ownerless session parent docs/decisions.md:3154 explicit acceptance of manual recovery because owner cannot be proven

Acceptance assertions:

- Unknown-owner session cannot be claimed by a later account; no unsafe reassignment. Reproduce reachability and dependent-set behavior before building recovery..

Decision boundary: Preserve accepted safety boundary; define any manual recovery separately, with independently proven owner.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/lib/outbox.test.ts` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="platform-archive-contract"></a>

### PLATFORM-ARCHIVE-CONTRACT: Server record export and separate queue export are different archives

Status: `decision`. Sources: `A-122`.

Files:

- Modify: `pwa/src/lib/export.ts`.
- Modify: `pwa/src/components/SettingsSheet.tsx`.
- Test: `pwa/src/lib/export.test.ts`.

Evidence: pwa/src/lib/export.ts:155 sets use v_live_sets, so original voided rows/discarded sessions are omitted :205 set_voids and plans exported :337 server bundle excludes pending local writes; separate buildQueueExport carries queue, held rows redacted

Acceptance assertions:

- Product copy names exact content and exclusions; a full-restoration promise requires source rows for voids/discards, schema versioning, queues, and restore mapping..

Decision boundary: Decide whether promised scope is live training record plus separate queue or restorable full account archive; do not infer restore completeness from added tables.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/lib/export.test.ts` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="platform-settings-cross-tab"></a>

### PLATFORM-SETTINGS-CROSS-TAB: Stale settings snapshot overwrites another tab changes

Status: `completed_code`. Sources: `CORE-11, G06-F01, A-187`.

Files:

- Modify: `pwa/src/lib/settings.ts`.
- Test: `pwa/src/lib/settings.test.ts`.
- Modify: `pwa/src/lib/exercisePrefsSync.ts`.

Evidence: pwa/src/lib/settings.ts:697 cached values; :747 persist writes entire ensure() snapshot; :778 reloadSettings has no production caller or storage listener

Acceptance assertions:

- A changes unit, B changes rest/inventory; both unrelated changes survive persisted storage and both tabs render latest state..

Implementation boundary: Use storage events to load and merge the latest preference envelope before applying a field patch. Preserve unrelated fields; for the same field use the accepted last-write-wins timestamp/version policy explicitly. Exercise synced prefs remain owner-scoped. Test two simulated contexts changing unit versus rest/inventory in either order.

- [x] Add regression `PLATFORM-SETTINGS-CROSS-TAB: Stale settings snapshot overwrites another tab changes` to `pwa/src/lib/settings.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/settings.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/settings.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author and independent139tests across settings, sync, load conventions and SettingsSheet pass; Node22typecheck passes. Multiple review rounds reproduced stale whole-map overwrite, nonatomic owner adoption, failed A-write replay over B, foreign reset and false held state after first claim. Final guards cover unknown identity, unchanged-base retry, device settings while account work held, read/write failures and exact first-claim adoption. Pending: Installed-browser cross-tab/account and storage failure acceptance remains pending. localStorage does not offer compare-and-swap for truly simultaneous writes; sequential refresh, merge and owner-hold boundaries are covered by controlled tests.

<a id="platform-sw-stale-pointer"></a>

### PLATFORM-SW-STALE-POINTER: Stale active-session pointer can safely delay update

Status: `decision`. Sources: `CORE-13`.

Files:

- Modify: `pwa/src/main.tsx`.
- Modify: `pwa/src/lib/swUpdate.ts`.
- Modify: `pwa/src/lib/data.ts`.
- Test: `pwa/src/lib/swUpdate.test.ts`.

Evidence: pwa/src/main.tsx:94 sessionInProgress returns true for any active pointer; db error also true pwa/src/lib/swUpdate.ts:26 gate polls until pointer clears docs/decisions.md:3175 deliberately accepts open session delaying update until close/app relaunch

Acceptance assertions:

- Active or unknown session never reloads mid-set. If stale-pointer handling is changed, independently establish closed state or preserve all drafts first..

Decision boundary: Keep deliberate safe-delay decision; require product approval for any stale-pointer override that risks staged input.

- [ ] Produce a concrete comparison of current behavior and the proposed alternatives, with what each preserves/gives up and the assertions above as acceptance criteria.
- [ ] Record Colt's choice in `docs/decisions.md`, including affected source aliases. Existing behavior remains the default until that choice is explicit.
- [ ] If behavior changes, specify its failing regression in `pwa/src/lib/swUpdate.test.ts` and update this task to an approved implementation boundary. If retained, mark accepted behavior with that decision, not as a fixed bug.

<a id="platform-auth-boot-order"></a>

### PLATFORM-AUTH-BOOT-ORDER: Delayed boot answer can overwrite a newer auth event

Status: `completed_code`. Sources: `G02-F03, A-08`.

Files:

- Modify: `pwa/src/hooks/useAuth.ts`.
- Modify: `pwa/src/lib/currentUser.ts`.
- Modify: `pwa/src/lib/persistedSession.ts`.
- Test: `pwa/src/hooks/useAuth.test.tsx`.

Evidence: pwa/src/hooks/useAuth.ts:64 boot settle and :70 auth listener are independent; no boot/event generation check pwa/src/lib/currentUser.ts:36 boot delivery independently writes mirror after event

Acceptance assertions:

- An older getSession result or provisional stored timer cannot undo a newer sign-in/sign-out event or re-claim old owner cache..

Implementation boundary: Capture an auth-event generation before resolveBootSession. A later SIGNED_IN, SIGNED_OUT or refresh event increments it; both provisional fallback callback and final getSession continuation stand down on mismatch. Apply the same policy in useAuth and currentUser, including cache claims. Keep INITIAL_SESSION(null) semantics. Test delayed A boot versus newer B sign-in and explicit sign-out.

- [x] Add regression `PLATFORM-AUTH-BOOT-ORDER: Delayed boot answer can overwrite a newer auth event` to `pwa/src/hooks/useAuth.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/hooks/useAuth.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/hooks/useAuth.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED2 regressions witnessed delayed account A replacing B and the provisional stored identity reappearing after sign-out. GREEN14 useAuth tests, integrated183 tests and full PWA typecheck passed. Pending: Real two-account delayed refresh, installed-phone boot and offline authentication acceptance remain pending.

<a id="platform-persisted-project"></a>

### PLATFORM-PERSISTED-PROJECT: Persisted identity fallback accepts first matching project key

Status: `completed_code`. Sources: `G02-F05, A-158`.

Files:

- Modify: `pwa/src/lib/persistedSession.ts`.
- Modify: `pwa/src/lib/supabase.ts`.
- Test: `pwa/src/lib/persistedSession.test.ts`.

Evidence: pwa/src/lib/persistedSession.ts:28 generic sb-*-auth-token regex; :48 scans storage order without configured URL/project validation; storedSessionIsLive also relies on that choice

Acceptance assertions:

- With foreign and configured keys in either order, only configured-project identity can render, claim cache, stamp writes or prove request-live state..

Implementation boundary: Derive the exact auth storage key from the configured Supabase URL/project, or use the explicitly configured storageKey. Never scan another project key as identity. Validate stored token issuer/project when present. Define legacy configured-key fallback without accepting arbitrary first-match keys. Test both storage insertion orders and malformed/foreign tokens.

- [x] Add regression `PLATFORM-PERSISTED-PROJECT: Persisted identity fallback accepts first matching project key` to `pwa/src/lib/persistedSession.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/persistedSession.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/persistedSession.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt:137focused tests, typecheck/build, independent review and scoped re-review pass. Two-project/two-account phone acceptance remains pending. Configured-key legacy tokens with no issuer retain identity-only fallback; unscoped legacy keys are refused.

<a id="platform-foreign-dead-privacy"></a>

### PLATFORM-FOREIGN-DEAD-PRIVACY: Foreign failed queue rows are exposed as ordinary dead entries

Status: `completed_code`. Sources: `G02-F06`.

Files:

- Modify: `pwa/src/lib/outbox.ts`.
- Modify: `pwa/src/lib/export.ts`.
- Modify: `pwa/src/components/OutboxSheet.tsx`.
- Modify: `pwa/src/screens/History.tsx`.
- Test: `pwa/src/lib/outbox.test.ts`.
- Test: `pwa/src/lib/export.queue.test.ts`.

Evidence: pwa/src/lib/outbox.ts:1129 dead takes precedence over replayable owner check; foreign dead op remains visible pwa/src/components/OutboxSheet.tsx:217 dead list and :508 QueueList show contents pwa/src/lib/export.ts:409 redacts only held; foreign dead payload and queued_by exported pwa/src/screens/History.tsx:175 skips held only, so foreign dead set can be merged into current Record

Acceptance assertions:

- Seed A pending and dead rows, switch to B: only B details/export/Record/retry actions; A rows remain intact and replay only as A..

Implementation boundary: Make initiating owner filtering independent of queue state. Redact foreign dead and held payloads in inspect/export, exclude them from Record merge and owner-dependent helper projections, and refuse retry as another user. Preserve rows and anonymous counts. Test A dead/pending plus B rows before/after switch and ensure A still recovers as A. Coordinate SS-PENDING-VOID-RECOVERY.

- [x] Add regression `PLATFORM-FOREIGN-DEAD-PRIVACY: Foreign failed queue rows are exposed as ordinary dead entries` to `pwa/src/lib/outbox.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED exposed Alice dead payload/error to Bob and then exposed an unstamped dead row to Alice. GREEN8 focused files196tests, full PWA typecheck passed. Session/End/History readers guard redacted operations. Existing cursor audit branch ownerless replay guard inspected and retained by the new exact-owner contract; current main already supersedes the separate lb-input branch. Pending: Real two-account export/replay and installed-phone recovery acceptance remains pending. Unstamped rows require deliberate ownership recovery, never automatic assignment.

Implementation receipt: Actual Node22 RED B showed pending2/dead1/held1 for A dead+A pending+B pending. GREEN81outbox tests assert B3/0/2, unknown3/0/3, A2/1/1 and unchanged durable row states. Full PWA typecheck passed with integrated changes. Pending: Real two-account export/replay and installed-phone recovery acceptance remains pending.

<a id="platform-cache-post-fetch"></a>

### PLATFORM-CACHE-POST-FETCH: Cache write failure can replace successful response with stale data

Status: `completed_code`. Sources: `G02-F08, A-208`.

Files:

- Modify: `pwa/src/lib/data.ts`.
- Test: `pwa/src/lib/data.test.ts`.

Evidence: pwa/src/lib/data.ts:177 fetch and cacheSet share same try; :195 cacheSet throw falls through :199 cached fallback

Acceptance assertions:

- Fresh server response wins even if cache persistence fails; cache failure is reported separately without presenting server response as stale..

Implementation boundary: Once a fetch succeeds, return that fresh result even if best-effort cache persistence fails. Report persistence separately; never take the stale-network fallback branch for a cache-only exception. Preserve epochs/owner guards. Fault-inject cacheSet rejection after fresh response and assert freshness/data.

- [x] Add regression `PLATFORM-CACHE-POST-FETCH: Cache write failure can replace successful response with stale data` to `pwa/src/lib/data.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/data.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/data.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED2failed61passed reproduced fresh data replaced by stale data or rejected without cache. GREEN64factorytests, combined79including weigh-in and UItests, plus Node22typecheck. Independent review approved delayed cache-storage epoch guard and existing live-session/invalidation behavior. Pending: Installed-phone storage fault acceptance remains pending; controlled cache fault and epoch tests do not establish device persistence.

<a id="platform-session-stale-fallback"></a>

### PLATFORM-SESSION-STALE-FALLBACK: Session set fallback still omits stale/error metadata

Status: `completed_code`. Sources: `G02-F10, A-14`.

Files:

- Modify: `pwa/src/lib/data.ts`.
- Modify: `pwa/src/screens/Session.tsx`.
- Modify: `pwa/src/screens/Today.tsx`.
- Modify: `pwa/src/screens/History.tsx`.
- Test: `pwa/src/lib/data.sessionSets.test.ts`.

Evidence: pwa/src/lib/data.ts:1981 catch returns cached rows silently; default no-cache path still reports and returns []; orNull now protects Session bootstrap, but no cache freshness status

Acceptance assertions:

- Cached network error tagged offline; cached server error reported and tagged refresh failure; uncached unknown never creates confirmed-empty log or enables duplicate indexes..

Implementation boundary: Introduce explicit freshness/completeness metadata at the session-read boundary while preserving existing orNull callers until migrated. Adapt Session/Train/Record together. Cached network failure is offline; cached server refusal is reported refresh failure; failed uncached/partial reads are unknown. A cached zero alone must never become server-confirmed emptiness.

- [x] Add regression `PLATFORM-SESSION-STALE-FALLBACK: Session set fallback still omits stale/error metadata` to `pwa/src/lib/data.sessionSets.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/data.sessionSets.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/data.sessionSets.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED regressions covered pagination/count caps and all reviewer failure paths; overlapping pages returned502 rows instead of501 before UUID dedupe. GREEN: author18files312tests before finaldedup; final root16files273/273 including finaldedup and all changed callers; independent reviewer16files306/306 at prior snapshot; fullPWA tsc -b --force passed. Tests cover cached-zero/legacy/nonempty receipt admission, owner/epoch/CAS changes, fresh-cache failure, local during-read admission, remote voided cache exclusion, aggregate2500sets and discarded cached20→19 completeness. Pending: Installed-phone offline resume, large hosted session, cross-device correction/void, and simultaneous page mutation acceptance remain pending. Offset scans are not frozen SQL snapshots; concurrent inserts/deletes can still affect coverage despite UUID dedupe. No live training write was performed.

<a id="platform-consent-start"></a>

### PLATFORM-CONSENT-START: Consent route still triggers global outbox startup

Status: `completed_code`. Sources: `G02-F14, A-15`.

Files:

- Modify: `pwa/src/main.tsx`.
- Modify: `pwa/src/App.tsx`.
- Modify: `pwa/src/lib/oauthConsent.ts`.
- Modify: `pwa/src/lib/outbox.ts`.
- Extend test: `pwa/src/main.consent.test.tsx`.

Evidence: pwa/src/main.tsx:19 unconditional outbox.start before App route; pwa/src/App.tsx:207 comment promises consent no outbox flush; :210 route guard happens after startup

Acceptance assertions:

- Direct consent navigation with pending rows follows stated contract; ordinary app routes flush; no claim that this grants MCP permission..

Implementation boundary: First pin the documented side-effect-free consent contract in a route-level test. If retained, do not start global outbox on direct consent entry; initialize it when entering ordinary authenticated app routes. Preserve local queued data and normal startup.

- [x] Add regression `PLATFORM-CONSENT-START: Consent route still triggers global outbox startup` to `pwa/src/main.consent.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED consent entry called startup once and App did not own ordinary startup. Author and independent12route/entrytests plus133outbox/prefsync tests and Node22typecheck pass. Unresolved and signed-out identity do not start the services; authenticated ordinary entry starts once. Pending: Production OAuth and installed-PWA acceptance pending. Services already started by an ordinary app entry remain active for that page lifetime; later consent navigation does not pause them.

<a id="platform-bodyweight-cache-commit"></a>

### PLATFORM-BODYWEIGHT-CACHE-COMMIT: Durable weigh-in can still look rejected if cache patch fails

Status: `completed_code`. Sources: `G02-F15`.

Files:

- Modify: `pwa/src/lib/data.ts`.
- Modify: `pwa/src/components/BodyweightRow.tsx`.
- Test: `pwa/src/lib/data.bodyweightCommit.test.ts`.
- Test: `pwa/src/components/BodyweightRow.test.tsx`.

Evidence: pwa/src/lib/data.ts:2436 enqueue commit precedes :2441 awaited cacheBodyweightPoint; :2412 cache read/:2414 cache write may reject pwa/src/components/BodyweightRow.tsx:99 treats any rejected recordBodyweight as failed

Acceptance assertions:

- Cache failure after enqueue reports one locally saved measurement, retains operation and prevents accidental duplicate re-entry..

Implementation boundary: Separate measurement admission from cache maintenance. Once enqueue commits, return a locally-saved outcome carrying that operation UUID; a cache patch failure reports separately. UI closes/updates from the committed result rather than encouraging a fresh UUID retry. Inject failure after admission and assert one operation.

- [x] Add regression `PLATFORM-BODYWEIGHT-CACHE-COMMIT: Durable weigh-in can still look rejected if cache patch fails` to `pwa/src/lib/data.bodyweightCommit.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/data.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/data.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED2failed1passed reproduced cache read/write rejection after one admitted measurement. Review found an owner-change gap; delayed admission/read/write RED3failed3passed demonstrated it. GREEN6adaptertests and79combinedtests plus Node22typecheck passed. Independent review approved final owner/epoch predicates. Existing BodyweightRow9tests pass. Pending: Installed-phone storage failure and account-switch acceptance remains pending. No real measurements were recorded.

<a id="record-bodyweight-correction"></a>

### RECORD-BODYWEIGHT-CORRECTION: Standalone weigh-ins still have no edit/remove UI

Status: `completed_code`. Sources: `G05-F02, A-185`.

Files:

- Modify: `pwa/src/lib/data.ts`.
- Modify: `pwa/src/components/BodyweightRow.tsx`.
- Modify: `pwa/src/screens/History.tsx`.
- Test: `pwa/src/components/BodyweightRow.test.tsx`.

Evidence: pwa/src/lib/data.ts:2427 only recordBodyweight insert; v_bodyweight projection :2387 omits source_id pwa/src/components/BodyweightRow.tsx:99 save surface exposes only new measurement

Acceptance assertions:

- Correct/remove standalone source=log point; v_bodyweight/cache agree; session-source measurements never get that action..

Implementation boundary: Add owner-scoped correction/removal for log source with row identity and cache readback; preserve session measurements.

- [x] Add regression `RECORD-BODYWEIGHT-CORRECTION: Standalone weigh-ins still have no edit/remove UI` to `pwa/src/components/BodyweightRow.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/components/BodyweightRow.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/components/BodyweightRow.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: 2026-10-04: author management UI regressions failed3cases, missing dataAPI failed5cases; independent real IndexedDB deduplication regression failed1case and failed-read UI regression failed1case before repair. Root57/57focused PWA tests and full PWA typecheck passed; local402x812demo list inspected, session-source row has no edit/remove controls. Screenshot docs/audits/artifacts/2026-10-04-weigh-ins-local.jpg. Pending: Authorized Supabase standalone correction/removal readback, real phone controls, and two-account/two-device acceptance. Changes require a connection; a server write followed by failed confirmation remains unconfirmed, with Refresh weigh-ins to recover visible state. No live data was changed.

<a id="record-log-discard-fill"></a>

### RECORD-LOG-DISCARD-FILL: Pending discards consume limited session-log slots

Status: `completed_code`. Sources: `G05-F03, A-182`.

Files:

- Modify: `pwa/src/lib/sessionHistory.ts`.
- Test: `pwa/src/lib/sessionHistory.test.ts`.
- Test: `pwa/src/lib/sessionHistory.read.test.ts`.

Evidence: pwa/src/lib/sessionHistory.ts:194 server limit 20 before :196 pending-discard filtering; :254 cached filtering does not fill from older rows

Acceptance assertions:

- More than 20 sessions plus pending discards among latest: fetch 20 surviving online; offline either fills cached older rows or clearly names limitation..

Implementation boundary: Page the stable session ordering until 20 visible sessions survive this owner's pending discard filter, or the server is exhausted. Offline return known cached rows with explicit completeness. Do not suppress refused discards.

- [x] Add regression `RECORD-LOG-DISCARD-FILL: Pending discards consume limited session-log slots` to `pwa/src/lib/sessionHistory.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/sessionHistory.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/sessionHistory.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED regressions covered pagination/count caps and all reviewer failure paths; overlapping pages returned502 rows instead of501 before UUID dedupe. GREEN: author18files312tests before finaldedup; final root16files273/273 including finaldedup and all changed callers; independent reviewer16files306/306 at prior snapshot; fullPWA tsc -b --force passed. Tests cover cached-zero/legacy/nonempty receipt admission, owner/epoch/CAS changes, fresh-cache failure, local during-read admission, remote voided cache exclusion, aggregate2500sets and discarded cached20→19 completeness. Pending: Installed-phone offline resume, large hosted session, cross-device correction/void, and simultaneous page mutation acceptance remain pending. Offset scans are not frozen SQL snapshots; concurrent inserts/deletes can still affect coverage despite UUID dedupe. No live training write was performed.

<a id="record-log-set-count"></a>

### RECORD-LOG-SET-COUNT: Session counts silently cap large results

Status: `completed_code`. Sources: `G05-F04, A-111`.

Files:

- Modify: `pwa/src/lib/sessionHistory.ts`.
- Test: `pwa/src/lib/sessionHistory.test.ts`.
- Test: `pwa/src/lib/sessionHistory.read.test.ts`.

Evidence: pwa/src/lib/sessionHistory.ts:49 cap 2000; :231 capped set-id read, :234 tally with no paging/truncation; actual PostgREST cap may be lower

Acceptance assertions:

- Displayed count equals uncapped per-session count above response cap; any partial count is visibly incomplete..

Implementation boundary: Use owner-scoped exact per-session aggregate or stable pagination, not an implicit PostgREST cap. Preserve SQL ownership/live-set semantics. Show unknown/incomplete on partial failure; counts must not silently look exact.

- [x] Add regression `RECORD-LOG-SET-COUNT: Session counts silently cap large results` to `pwa/src/lib/sessionHistory.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/sessionHistory.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/sessionHistory.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED regressions covered pagination/count caps and all reviewer failure paths; overlapping pages returned502 rows instead of501 before UUID dedupe. GREEN: author18files312tests before finaldedup; final root16files273/273 including finaldedup and all changed callers; independent reviewer16files306/306 at prior snapshot; fullPWA tsc -b --force passed. Tests cover cached-zero/legacy/nonempty receipt admission, owner/epoch/CAS changes, fresh-cache failure, local during-read admission, remote voided cache exclusion, aggregate2500sets and discarded cached20→19 completeness. Pending: Installed-phone offline resume, large hosted session, cross-device correction/void, and simultaneous page mutation acceptance remain pending. Offset scans are not frozen SQL snapshots; concurrent inserts/deletes can still affect coverage despite UUID dedupe. No live training write was performed.

<a id="record-checkin-grid"></a>

### RECORD-CHECKIN-GRID: Queued check-ins appear in details but not energy grid

Status: `completed_code`. Sources: `G05-F05`.

Files:

- Modify: `pwa/src/components/CheckinWeek.tsx`.
- Modify: `pwa/src/lib/checkinWeek.ts`.
- Modify: `pwa/src/lib/checkinHistory.ts`.
- Test: `pwa/src/lib/checkinWeek.test.ts`.

Evidence: pwa/src/components/CheckinWeek.tsx:61 buckets server-only; :62 detail merge pending rows; :76 grid from buckets; :80 counts from merged checkins

Acceptance assertions:

- Queued with/without energy in each time bucket: grid, count and detail agree offline and after idempotent sync..

Implementation boundary: Derive detail, day count and energy buckets from one UUID-deduplicated owner-filtered server-plus-outbox set. Preserve account/device day contract and omit absent energy from averaging. Test all three day buckets before and after ACK.

- [x] Add regression `RECORD-CHECKIN-GRID: Queued check-ins appear in details but not energy grid` to `pwa/src/lib/checkinWeek.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/checkinWeek.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/checkinWeek.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author initial regression witnessed missing provisional grid path against old code (1 fail/9 pass). Root source review requested queue-error, owner cache, anonymous-empty, visible-copy and pagination repairs; final root focused checkinHistory.owner/checkinWeek/CheckinWeek suite passed 24/24. Independent follow-up batch with coachContext passed 45/45. Root reviewed owner transitions, atomic cache predicates, page UUID dedup and server-first merge. Whole PWA typecheck passed before adjacent cleanup test edits. Log /private/tmp/strength-checkin-grid-final.log. Pending: Installed-phone offline/acknowledgment and timezone travel acceptance remain pending. Offset pages are not a frozen snapshot. The screen display is provisional and is never written or used as an authoritative coach metric.

<a id="health-prompt-product"></a>

### HEALTH-PROMPT-PRODUCT: Subjective prompt arm/respond flow has no production caller

Status: `deferred`. Sources: `G05-F06, A-94, A-95, A-190`.

Files:

- Modify: `pwa/src/lib/prompts.ts`.
- Modify: `pwa/src/lib/push.ts`.
- Modify: `pwa/src/components/CheckInSheet.tsx`.
- Modify: `pwa/src/lib/checkins.ts`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: pwa/src/lib/prompts.ts:88/:157 pure due/overdue functions have no non-test production caller; pwa/src/lib/checkins.ts:203 writes spontaneous kind; no prompt response linkage docs/roadmaps/2026-09-19-consolidated-roadmap.md:393 Phase5 not started; :417 prompt delivery and next-morning gate

Acceptance assertions:

- Due prompt creates durable row, offline answer/skip stamps correct prompt, no duplicate/stale prompt; later real next-morning device acceptance and scheduler proof..

Activation gate: Existing roadmap/feature gate or bounded later hardening scope, see cited evidence and current roadmap.

Proposed work: Preserve Phase 5 gate and one canonical prompt flow covering creation, delivery, answer/skip denominator and readback; coordinate push operations owner.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="health-checkin-memory-retry"></a>

### HEALTH-CHECKIN-MEMORY-RETRY: Check-in memory ignores HTTP failure and has no durable retry

Status: `completed_code`. Sources: `G05-F07, A-16`.

Files:

- Modify: `pwa/src/lib/checkinMemory.ts`.
- Modify: `pwa/src/lib/sync.ts`.
- Test: `pwa/src/lib/checkinMemory.test.ts`.

Evidence: pwa/src/lib/checkinMemory.ts:50 fetch response; :58 void res ignores ok/status; :34 only another in-flight notification queues follow-up; pwa/src/lib/sync.ts:98 hook fires on checkin note ACK

Acceptance assertions:

- 429/503 followed by recovery gets later eligible attempt without a new check-in, false save failure or duplicate standing facts; terminal outcome observable..

Implementation boundary: Keep check-in capture successful after durable admission. Interpret extraction HTTP status and schedule bounded recoverable retries in durable state, independent of new check-ins. Coordinate server lease/quota/fact-idempotency tasks BE-049/050. Terminal failures are visible without duplicate standing facts.

- [x] Add regression `HEALTH-CHECKIN-MEMORY-RETRY: Check-in memory ignores HTTP failure and has no durable retry` to `pwa/src/lib/checkinMemory.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/checkinMemory.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/checkinMemory.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Client Node22 focused6files128tests pass, including503 recovery across process replacement/cache owner change,429 delay,403 retryable disabled-coach contract, oversized413 reason, identity ABA, later ACK coalescing and owner-only visible retry. Genuine RED: legacy public API ignored503;403contract test blocked retry; real set-note LWW initially suppressed service claim. Coach Deno full suite54/54 pass. Real PostgreSQL/PGlite replay asserts1501usage-row aggregate+reserved weight,exact budget boundary,foreign refund refusal,generating held,atomic fact/usage/stamp rollback on expiry/text mismatch,exact receipt replay and rejection of changed receipt,zero-fact set-note completion,authenticated marker/lease refusal. Logs /private/tmp/strength-health-paired-client-green.log, /private/tmp/strength-memory-server-reviewed.log, /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review fixed retryable403 and client metadata forgery before approval. Pending: Deploy both PWA and coach/migrations; disposable provider/service and installed-phone retry acceptance. Legacy pre-lease stamps require an evidenced recovery list; BE118 processed-note re-extraction policy remains unresolved. Existing normal chat reservations carry zero token bounds, so this closes serialized extraction admission, not a hard cap across concurrent new chat spend. Unknown provider spend remains held, never refunded blindly.

<a id="ui-route-focus"></a>

### UI-ROUTE-FOCUS: Route title and focus policy still absent

Status: `completed_code`. Sources: `G06-F03, A-126`.

Files:

- Modify: `pwa/src/App.tsx`.
- Modify: `pwa/index.html`.
- Extend test: `pwa/src/App.route.test.tsx`.

Evidence: pwa/src/App.tsx:31 reads location without route-title/focus effect; :117 route main replaces content; pwa/index.html:34 static Strength Log title

Acceptance assertions:

- Tab navigation and removed initiating control establish clear page title/location/focus without interrupting live workout entry..

Implementation boundary: On primary route transition set document.title and focus the route heading/main only after navigation from a removed initiating control. Never steal focus during live session typing, same-route data updates or sheet close. Add router-level active-entry and Back tests.

- [x] Add regression `UI-ROUTE-FOCUS: Route title and focus policy still absent` to `pwa/src/App.route.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED reproduced static titles, silent wildcard Train, persistent dialogs and overwritten prefill drafts. Independent review36route/Fab/Coach/Sheet/navigationtests and Node22typecheck passed after exact router-title matching followup. Browser verified Settings Back closure, Coach draft surviving navigation and reopen, unknown URL/title retained, and recovery-link focus reaching Train main. Screenshots route-coach-draft and route-not-found saved. Pending: Installed-phone and assistive technology acceptance remains pending. Coach composition survives client navigation within the user shell, not reload; no paid coach calls or live account changes were made.

<a id="ui-global-modal-route"></a>

### UI-GLOBAL-MODAL-ROUTE: Browser navigation keeps global sheet over changed route

Status: `completed_code`. Sources: `G06-F04, A-194`.

Files:

- Modify: `pwa/src/App.tsx`.
- Modify: `pwa/src/components/FabDock.tsx`.
- Modify: `pwa/src/components/Sheet.tsx`.
- Extend test: `pwa/src/App.route.test.tsx`.

Evidence: pwa/src/App.tsx:27 settings state outlives route; :170 sheet independent of Routes; pwa/src/components/FabDock.tsx:22 open state has no route close effect

Acceptance assertions:

- Back/Forward changes route and closes/records global sheet consistently; focus lands on valid control of current route..

Implementation boundary: Choose deterministic close-on-route-change for Settings/Report; preserve Coach transcript and unsent compose content before closing. Use route location key, restore focus only to an existing control on the new route, and test Back/Forward. If a sheet intentionally owns a history entry, encode that explicitly before implementation.

- [x] Add regression `UI-GLOBAL-MODAL-ROUTE: Browser navigation keeps global sheet over changed route` to `pwa/src/App.route.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED reproduced static titles, silent wildcard Train, persistent dialogs and overwritten prefill drafts. Independent review36route/Fab/Coach/Sheet/navigationtests and Node22typecheck passed after exact router-title matching followup. Browser verified Settings Back closure, Coach draft surviving navigation and reopen, unknown URL/title retained, and recovery-link focus reaching Train main. Screenshots route-coach-draft and route-not-found saved. Pending: Installed-phone and assistive technology acceptance remains pending. Coach composition survives client navigation within the user shell, not reload; no paid coach calls or live account changes were made.

<a id="ui-unknown-route"></a>

### UI-UNKNOWN-ROUTE: Unknown URL silently renders Train

Status: `completed_code`. Sources: `G06-F05, A-196`.

Files:

- Modify: `pwa/src/App.tsx`.
- Extend test: `pwa/src/App.route.test.tsx`.

Evidence: pwa/src/App.tsx:138 wildcard renders Today train without redirect/not-found; NavLinks not active for invalid URL

Acceptance assertions:

- Unknown URL has explicit state or canonical redirect; active navigation and subsequent route context remain valid..

Implementation boundary: Add a visible not-found route with links to Train/Program/Record and preserve URL for diagnosis. Do not render Train under an invalid address. Test unknown direct URL and Back/Forward; use existing route layout.

- [x] Add regression `UI-UNKNOWN-ROUTE: Unknown URL silently renders Train` to `pwa/src/App.route.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED reproduced static titles, silent wildcard Train, persistent dialogs and overwritten prefill drafts. Independent review36route/Fab/Coach/Sheet/navigationtests and Node22typecheck passed after exact router-title matching followup. Browser verified Settings Back closure, Coach draft surviving navigation and reopen, unknown URL/title retained, and recovery-link focus reaching Train main. Screenshots route-coach-draft and route-not-found saved. Pending: Installed-phone and assistive technology acceptance remains pending. Coach composition survives client navigation within the user shell, not reload; no paid coach calls or live account changes were made.

<a id="platform-settings-persist-result"></a>

### PLATFORM-SETTINGS-PERSIST-RESULT: Settings success result does not mean durable storage

Status: `completed_code`. Sources: `G06-F07, A-188`.

Files:

- Modify: `pwa/src/lib/settings.ts`.
- Modify: `pwa/src/components/SettingsSheet.tsx`.
- Test: `pwa/src/lib/settings.test.ts`.

Evidence: pwa/src/lib/settings.ts:747 persist void return catches once/reports; :803 memory changed; :806 returns true despite unavailable or failed localStorage; resets :818/:825 same

Acceptance assertions:

- Failed set/reset/reset-all visibly states persistence failed, no durable-success claim, and successful storage still updates subscribers..

Implementation boundary: Return a typed persistence result from set/reset/reset-all rather than converting exceptions to apparent success. Keep in-memory subscriber behavior explicit, render temporary-versus-saved copy and retain retry. Test all three failed storage writes and normal successful writes.

- [x] Add regression `PLATFORM-SETTINGS-PERSIST-RESULT: Settings success result does not mean durable storage` to `pwa/src/lib/settings.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/settings.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/settings.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author and independent139tests across settings, sync, load conventions and SettingsSheet pass; Node22typecheck passes. Multiple review rounds reproduced stale whole-map overwrite, nonatomic owner adoption, failed A-write replay over B, foreign reset and false held state after first claim. Final guards cover unknown identity, unchanged-base retry, device settings while account work held, read/write failures and exact first-claim adoption. Pending: Installed-browser cross-tab/account and storage failure acceptance remains pending. localStorage does not offer compare-and-swap for truly simultaneous writes; sequential refresh, merge and owner-hold boundaries are covered by controlled tests.

<a id="record-unsent-notes"></a>

### RECORD-UNSENT-NOTES: Queued set notes still not merged into Record note reads

Status: `completed_code`. Sources: `A-113`.

Files:

- Modify: `pwa/src/screens/History.tsx`.
- Modify: `pwa/src/lib/data.ts`.
- Modify: `pwa/src/lib/outbox.ts`.
- Test: `pwa/src/screens/History.record.test.tsx`.

Evidence: pwa/src/screens/History.tsx:522 getSetNotesForExercise then :527 setNotes only returned server/exercise cache; pwa/src/lib/data.ts:1892 note helper uses server read/cache without outbox note merge

Acceptance assertions:

- Save a set note offline, Finish and open Record: same note remains visible with pending provenance; ACK cannot revive stale cache over newer server note..

Implementation boundary: Merge owner-filtered pending set_notes over fresh/cached server baseline for Record reads. Once acknowledged, fresh server wins unless a newer local operation exists. Test offline Finish->Record->reopen and account switch.

- [x] Add regression `RECORD-UNSENT-NOTES: Queued set notes still not merged into Record note reads` to `pwa/src/screens/History.record.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/History.record.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/History.record.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author baseline replay witnessed five real note-refresh/cache-scope failures. Root review added anonymous-empty and A-B-A reader regressions that failed2/4 before repairing per-call owner/cache predicates. Final root setNotes/data.notes/Session.focus/History.record suite136/136 and fullPWA typecheck passed; independent note/data review72/72 (includes overlapping tests) approved final repair. Cache writes use delayed predicate guards; durable admissions survive unmount/account change without late UI/cache publication. Logs /private/tmp/strength-note-owner-red.log, /private/tmp/strength-notes-final.log, /private/tmp/strength-notes-final-type.log. Pending: Installed-phone and live two-device edits, acknowledgments and foreground lifecycle acceptance remain pending. Tests use controlled service/outbox fixtures and IndexedDB; no production notes were changed.

<a id="record-cache-scope"></a>

### RECORD-CACHE-SCOPE: History cache keys omit represented session/set IDs

Status: `completed_code`. Sources: `A-115`.

Files:

- Modify: `pwa/src/lib/data.ts`.
- Modify: `pwa/src/lib/db.ts`.
- Test: `pwa/src/lib/data.test.ts`.

Evidence: pwa/src/lib/data.ts:1843 getSessionMeta uses exercise-level cache key independent of ids; :1892 setNotes(exerciseId) likewise independent of ids

Acceptance assertions:

- Reading a smaller set/session subset cannot replace cache and make other represented history rows lose metadata/notes on next offline read..

Implementation boundary: Include stable requested session/set ID scope in note/metadata cache keys, or maintain a complete keyed collection with coverage metadata. A narrow read cannot overwrite broader coverage. Add narrow-online then broad-offline regression.

- [x] Add regression `RECORD-CACHE-SCOPE: History cache keys omit represented session/set IDs` to `pwa/src/lib/data.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/data.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/data.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author baseline replay witnessed five real note-refresh/cache-scope failures. Root review added anonymous-empty and A-B-A reader regressions that failed2/4 before repairing per-call owner/cache predicates. Final root setNotes/data.notes/Session.focus/History.record suite136/136 and fullPWA typecheck passed; independent note/data review72/72 (includes overlapping tests) approved final repair. Cache writes use delayed predicate guards; durable admissions survive unmount/account change without late UI/cache publication. Logs /private/tmp/strength-note-owner-red.log, /private/tmp/strength-notes-final.log, /private/tmp/strength-notes-final-type.log. Pending: Installed-phone and live two-device edits, acknowledgments and foreground lifecycle acceptance remain pending. Tests use controlled service/outbox fixtures and IndexedDB; no production notes were changed.

<a id="platform-signout-error"></a>

### PLATFORM-SIGNOUT-ERROR: Resolved sign-out errors still look successful

Status: `completed_code`. Sources: `A-186`.

Files:

- Modify: `pwa/src/components/SettingsSheet.tsx`.
- Modify: `pwa/src/screens/OAuthConsent.tsx`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: pwa/src/components/SettingsSheet.tsx:283 signOut.then ignores resolved error and closes sheet; pwa/src/screens/OAuthConsent.tsx:144 fire-and-forget local signOut ignores result

Acceptance assertions:

- Resolved Supabase signOut error leaves actionable error and does not imply signed-out; successful signout clears intended local cache while retaining held queue..

Implementation boundary: Inspect resolved Supabase signOut result.error, as well as throws, before success/closing. Keep local owner/cache truthful and pending rows held. Do not invent a signed-out state when request failed. Cover Settings and consent paths.

- [x] Add regression `PLATFORM-SIGNOUT-ERROR: Resolved sign-out errors still look successful` to `pwa/src/lib/outbox.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: RED Settings resolvederror incorrectlycalledclose; OAuth resolved/thrownerrorswereunreported. GREEN20Settings/consent tests, independent review rerun20/20, PWA typecheck. Tests assert failed consent logout never grants/denies/redirects and Settings successful retry closes. Existing Settings harness gained the identity mock required by current outbox imports. Pending: Real SDK sign-out failure/success and installed-phone account/cache/held-queue acceptance remain pending; tests do not simulate full auth events.

<a id="health-injury-scope"></a>

### HEALTH-INJURY-SCOPE: Current pain episodes are usable, full weekly/next-morning product remains deferred

Status: `deferred`. Sources: `A-160`.

Files:

- Modify: `pwa/src/components/CheckInSheet.tsx`.
- Modify: `pwa/src/lib/checkins.ts`.
- Modify: `pwa/src/lib/prompts.ts`.
- Reference: `docs/roadmaps/2026-09-19-consolidated-roadmap.md`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: pwa/src/lib/checkins.ts:180 opens/matches injury episode; :218 closes episode pwa/src/components/CheckInSheet.tsx:137 cleared-up action and pain input active roadmap:393-420 weekly OSTRC/next-morning gate deferred Phase5

Acceptance assertions:

- When Phase 5 authorized: full intended instruments reachable, linked, reviewed and delivered with real user/device acceptance..

Activation gate: Existing roadmap/feature gate or bounded later hardening scope, see cited evidence and current roadmap.

Proposed work: Keep current optional injury tagging implemented without equating it to full OSTRC/red-flags/cycle/next-morning instrument product.

- [ ] Record a scoped spec for the acceptance assertions above, including all missing-data, ownership and failure behavior.
- [ ] Verify the cited roadmap/activation gate before scheduling product implementation. Keep this item in the register so it is not rediscovered as a missing capability.
- [ ] Once authorized and gated, replace this step with exact interfaces and failing regression steps in the listed files. Do not treat this proposal as completed software.

<a id="platform-bundle-budget"></a>

### PLATFORM-BUNDLE-BUDGET: Current initial bundle remains large; user latency effect unmeasured

Status: `needs_reproduction`. Sources: `A-28`.

Files:

- Modify: `pwa/src/App.tsx`.
- Modify: `pwa/vite.config.ts`.
- Reference: `pwa/e2e/README.md`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: /private/tmp/strength-platform-subpath build: initial JS 898.35kB minified /270.96kB gzip and >500kB Vite warning pwa/src/App.tsx:10 imports screens synchronously

Acceptance assertions:

- Measured initial-load cost and route responsiveness meet explicit phone/network budget; any split retains offline shell and route behavior..

Investigation boundary: Measure supported phone/network cold launch and set budget before treating size itself as blocking defect or planning split.

- [ ] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [ ] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [ ] If reproduced, add a permanent regression in `pwa/src/lib/outbox.test.ts` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/lib/outbox.test.ts` to witness failure. Otherwise no speculative product patch is permitted.
- [ ] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

<a id="platform-integration-coverage"></a>

### PLATFORM-INTEGRATION-COVERAGE: Browser E2E now exists; broader managed failure acceptance remains unverified

Status: `needs_reproduction`. Sources: `A-29`.

Files:

- Modify: `pwa/e2e/phase2.spec.mjs`.
- Modify: `pwa/e2e/live-load-sync.mjs`.
- Reference: `pwa/e2e/README.md`.
- Modify: `.github/workflows/ci.yml`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: pwa/e2e/phase2.spec.mjs and live-load-sync.mjs now exist, so historical no-browser-E2E claim is stale pwa/e2e/README.md defines local/demo lifecycle; those files alone do not prove managed Supabase, HTTP gateway/provider/push acceptance

Acceptance assertions:

- Auth, managed RLS/readback, HTTP writes, provider refusals/malformed replies and real push acceptance each have named scope and result, or explicit unknown/deferred state..

Investigation boundary: Map each actual boundary to a dated check; do not globally close coverage from browser suite existence.

- [ ] Reconstruct the exact original trigger in a disposable fixture or perform the named read-only live proof. Preserve current revision, inputs and actual output in a dated evidence artifact.
- [ ] Classify the outcome against the assertions above: reproduced current defect, completed/superseded with evidence, or a specific external proof gap. A missing incident detail is recorded as unknown.
- [ ] If reproduced, add a permanent regression in `pwa/src/lib/outbox.test.ts` and an explicit implementation boundary to this task before patching. Run `npm --prefix pwa test -- src/lib/outbox.test.ts` to witness failure. Otherwise no speculative product patch is permitted.
- [ ] Update the canonical register and source aliases with the outcome and reopening condition; commit only authorized artifacts.

<a id="docs-current-contract-drift"></a>

### DOCS-CURRENT-CONTRACT-DRIFT: OAuth docs improved but authoritative architecture still claims single-user

Status: `completed_code`. Sources: `A-36`.

Files:

- Reference: `README.md`.
- Reference: `docs/architecture.md`.
- Reference: `docs/plan.md`.
- Reference: `supabase/functions/mcp-server/README.md`.
- Extend test: `pwa/src/lib/outbox.test.ts`.

Evidence: README.md:4 says Multi-user and :43 OAuth shipped; docs/architecture.md:3 still Single-user, :30 still email magic link though current Login is code flow; :128 tool count now updated to42 docs/plan.md is historical log and should not be treated as active incomplete-feature list

Acceptance assertions:

- Current onboarding/auth/tenant/tool/deploy docs match pinned code; historical build log clearly remains historical. Every broader A-36 claim independently checked..

Implementation boundary: Mark specifically corrected README/OAuth/tool inventory partial completion; correct remaining current-doc contradictions rather than declaring all docs fixed.

- [x] Inspect the current source contracts and identify the specific documentation contradictions. No implementation-mirroring test was added for copy changes.
- [x] Record the source mismatch and current tool/workflow/auth inventory before editing.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Re-check corrected claims against source and run the applicable existing protocol, OAuth, environment and deployment checks cited below.
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Two independent document review passes approved after code-only template and historical-advisor wording corrections. Actual in-process MCP tools/list returned42 tools; architecture inventory matches including update_memory. Protocol/OAuth24tests passed; deployment/env/tool checks19passed. Workflow, Login, owner-local timezone cache, session replay RPC and six disabled tool entries inspected directly. Pending: Dashboard auth/advisor and Actions secret configuration require current service readback before release. BE-037 timezone cache lifetime remains deferred; docs describe its existing behavior, not a code fix. No configuration or deployment was changed.

<a id="platform-consent-disclosure"></a>

### PLATFORM-CONSENT-DISCLOSURE: Consent copy still omits confirmed-program deletion and exercise mutation

Status: `completed_code`. Sources: `A-51`.

Files:

- Modify: `pwa/src/screens/OAuthConsent.tsx`.
- Modify: `supabase/functions/mcp-server/lib/handler.ts`.
- Modify: `supabase/functions/mcp-server/tools/delete_program.ts`.
- Test: `pwa/src/screens/OAuthConsent.test.tsx`.

Evidence: pwa/src/screens/OAuthConsent.tsx:119 generic write plans/goals/trainingmaxes/notes; does not disclose deletion/shared-exercise edits supabase/functions/mcp-server/lib/handler.ts:104 registers delete_program for external MCP callers; ephemeral coach restrictions are a different boundary

Acceptance assertions:

- A connecting person sees material delete/edit authority before Allow; copy never claims capability the caller cannot actually reach..

Implementation boundary: Align readable consent with actual external-client tool surface and destructive/shared-row scope.

- [x] Add regression `PLATFORM-CONSENT-DISCLOSURE: Consent copy still omits confirmed-program deletion and exercise mutation` to `pwa/src/screens/OAuthConsent.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/OAuthConsent.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/OAuthConsent.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 new disclosure regression failed before copy change, GREEN7OAuthConsent tests; integrated53UI tests and full PWA typecheck passed. No authorization approved or denied in a live client. Pending: Real connector consent-flow readback remains pending.

<a id="platform-session-cache-retention"></a>

### PLATFORM-SESSION-CACHE-RETENTION: Manual and automatic close still leave some session-scoped cache records

Status: `completed_code`. Sources: `A-58`.

Files:

- Modify: `pwa/src/screens/End.tsx`.
- Modify: `pwa/src/lib/data.ts`.
- Modify: `pwa/src/lib/db.ts`.
- Test: `pwa/src/lib/openSessions.test.ts`.
- Test: `pwa/src/screens/End.test.tsx`.

Evidence: pwa/src/screens/End.tsx:506 cleanup omits sessionSwaps/rateSkipped/sessionPrefs/correctionLinks pwa/src/lib/data.ts:1789 auto discard clears sessionClosed families and :1802/:1814 active pointer, not every session-scoped key pwa/src/lib/db.ts:462 swaps declared session-local and outside invalidation family

Acceptance assertions:

- Manual and automatic Finish/Discard have documented identical retention; closed-session sensitive data does not grow forever; unsynced queue and required receipt evidence survive..

Implementation boundary: Define retention and clean safe closed-session keys centrally after proven close, preserving needed offline drafts/receipt evidence.

- [x] Add regression `PLATFORM-SESSION-CACHE-RETENTION: Manual and automatic close still leave some session-scoped cache records` to `pwa/src/lib/openSessions.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/openSessions.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/openSessions.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Focused author suite passed60. Root review added genuine failing offline-owner and replaced-pointer regressions (22 pass/2 fail), then fixed both; final db/sessionCleanup/End/openSessions suite62/62 and fullPWA typecheck passed. Real IndexedDB transaction abort and deferred A-B-A flush are covered. End partial-cleanup fixture now waits for final navigation rather than an intermediate invalidation. Logs /private/tmp/strength-cleanup-review-red.log, /private/tmp/strength-cleanup-review-green.log, /private/tmp/strength-cleanup-review-type.log. Pending: Full committed-snapshot PWA rerun and installed-phone lifecycle acceptance remain pending. Retained receipt/recovery evidence does not yet have an expiration policy; this change does not claim globally bounded cache size.

<a id="ui-notification-permission"></a>

### UI-NOTIFICATION-PERMISSION: Settings can retain old permission value after outside browser change

Status: `completed_code`. Sources: `A-63`.

Files:

- Modify: `pwa/src/components/SettingsSheet.tsx`.
- Modify: `pwa/src/lib/push.ts`.
- Extend test: `pwa/src/components/SettingsSheet.test.tsx`.

Evidence: pwa/src/components/SettingsSheet.tsx:139 captures Notification.permission once; :146 open effect refreshes pushSt only; external permission changes do not refresh notifState

Acceptance assertions:

- Change permission outside app then reopen settings: rendered ON/OFF/BLOCKED agrees with current browser answer and actual subscription..

Implementation boundary: Refresh actual permission on open/foreground and reconcile supported subscription status.

- [x] Add regression `UI-NOTIFICATION-PERMISSION: Settings can retain old permission value after outside browser change` to `pwa/src/components/SettingsSheet.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/outbox.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author RED8 failures with17 baseline passes. GREEN: exact Node22 push.test.ts27 + SettingsSheet.test.tsx17, 44/44; fullPWA tsc -b --force passed. Tests cover reopen/focus/visibility permission, actual subscription under denied permission, browser read failure, server500, browserfalse, reload retry, storage failure and held/foreign cleanup. Pending: Installed-browser permission change, physical unsubscribe, hosted revoke readback and retry after reload remain pending. Cross-tab storage concurrency is unverified. No permission prompt, physical unsubscribe or live push write was performed.

<a id="ui-universal-injury-chip"></a>

### UI-UNIVERSAL-INJURY-CHIP: Session note suggestions still include literal Left shoulder

Status: `completed_code`. Sources: `A-67`.

Files:

- Modify: `pwa/src/screens/End.tsx`.
- Test: `pwa/src/screens/End.test.tsx`.

Evidence: pwa/src/screens/End.tsx:74 NOTE_CHIPS includes Left shoulder for every user

Acceptance assertions:

- Another user is never prompted with deployment owner personal injury; optional note suggestions do not manufacture health context..

Implementation boundary: Remove personal default or derive consenting user-specific context under defined source; keep note fully optional.

- [x] Add regression `UI-UNIVERSAL-INJURY-CHIP: Session note suggestions still include literal Left shoulder` to `pwa/src/screens/End.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/End.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/End.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED witnessed the Left shoulder button; GREEN15 End tests, integrated34 End/FocusD tests and current PWA typecheck pass. Browser VersionD Finish note opens blank with Felt strong, Sleep was short and Bar speed good only; screenshot saved under docs/audits/artifacts/2026-10-03-generic-finish-note.jpg. No Finish write submitted. Pending: Installed-phone and human note-suggestion acceptance remain pending; no existing personal notes or health history were changed.

<a id="platform-cross-device-note-telemetry"></a>

### PLATFORM-CROSS-DEVICE-NOTE-TELEMETRY: Failed cross-device set-note fetch is still swallowed

Status: `completed_code`. Sources: `A-68`.

Files:

- Modify: `pwa/src/screens/Session.tsx`.
- Modify: `pwa/src/lib/data.ts`.
- Test: `pwa/src/screens/Session.focus.test.tsx`.

Evidence: pwa/src/screens/Session.tsx:1043 getSetNotesByIds fresh fetch; :1066 catch(()=>undefined) suppresses rejection pwa/src/lib/data.ts:1878 throws query errors; inner cache/queue read errors now report, original outer fetch still does not

Acceptance assertions:

- Fail cross-device note read: error recorded with context, pending local note retained, no false fresh/empty claim and safe retry path..

Implementation boundary: Report original fresh-fetch rejection and retain stale/unknown note state without overwriting local pending text.

- [x] Add regression `PLATFORM-CROSS-DEVICE-NOTE-TELEMETRY: Failed cross-device set-note fetch is still swallowed` to `pwa/src/screens/Session.focus.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/screens/Session.focus.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Author baseline replay witnessed five real note-refresh/cache-scope failures. Root review added anonymous-empty and A-B-A reader regressions that failed2/4 before repairing per-call owner/cache predicates. Final root setNotes/data.notes/Session.focus/History.record suite136/136 and fullPWA typecheck passed; independent note/data review72/72 (includes overlapping tests) approved final repair. Cache writes use delayed predicate guards; durable admissions survive unmount/account change without late UI/cache publication. Logs /private/tmp/strength-note-owner-red.log, /private/tmp/strength-notes-final.log, /private/tmp/strength-notes-final-type.log. Pending: Installed-phone and live two-device edits, acknowledgments and foreground lifecycle acceptance remain pending. Tests use controlled service/outbox fixtures and IndexedDB; no production notes were changed.

<a id="ui-numberpad-disabled-decimal"></a>

### UI-NUMBERPAD-DISABLED-DECIMAL: Unavailable decimal key remains only cosmetically disabled

Status: `completed_code`. Sources: `A-131`.

Files:

- Modify: `pwa/src/components/NumberPad.tsx`.
- Modify: `pwa/src/styles.css`.
- Create test: `pwa/src/components/NumberPad.test.tsx`.

Evidence: pwa/src/components/NumberPad.tsx:60 pad-key-off class for unavailable dot, no disabled or aria-disabled attribute at :57-64

Acceptance assertions:

- Decimal-disabled pad conveys unavailable state and cannot activate via pointer/keyboard, with unambiguous focus policy..

Implementation boundary: Expose unavailable-key semantics and test keyboard/screen-reader behavior.

- [x] Add regression `UI-NUMBERPAD-DISABLED-DECIMAL: Unavailable decimal key remains only cosmetically disabled` to `pwa/src/components/NumberPad.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/components/NumberPad.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/components/NumberPad.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED2disabled assertions failed, GREEN12NumberPad/Sheet tests; integrated53reviewed UI tests and full PWA typecheck passed. Browser reps pad exposes decimal as disabled and Cancel returns focus to reps trigger. Screenshot docs/audits/artifacts/2026-10-03-numberpad.jpg. Pending: Installed iOS VoiceOver/keyboard acceptance remains pending.

<a id="ui-chart-nonvisual-data"></a>

### UI-CHART-NONVISUAL-DATA: Historical chart points still have no accessible data equivalent

Status: `completed_code`. Sources: `A-133`.

Files:

- Modify: `pwa/src/components/charts/E1rmChart.tsx`.
- Modify: `pwa/src/components/charts/VolumeChart.tsx`.
- Reference: `pwa/src/screens/History.tsx` (existing chart consumers).
- Extend test: `pwa/src/components/charts/Charts.accessibility.test.tsx`.

Evidence: pwa/src/components/charts/E1rmChart.tsx:71 only latest e1RM aria-label; historical SVG points unnamed VolumeChart.tsx:31 generic weekly working sets aria-label; rects lack per-week values; no data table/list

Acceptance assertions:

- Nonvisual user can inspect every displayed historical point and week value with date/unit, not only latest/generic summary..

Implementation boundary: Provide actual point/week values in accessible text/table with dates/units, preserving SQL-derived data source.

- [x] Add regression `UI-CHART-NONVISUAL-DATA: Historical chart points still have no accessible data equivalent` to `pwa/src/components/charts/Charts.accessibility.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/components/charts/Charts.accessibility.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/components/charts/Charts.accessibility.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: REDcharts1pass2fail→GREEN3/3. Independent review approved and reran charts with affected PWA tests41/41. Isolated typecheck/productionbuild passed. Actual402x812demoAXtree exposes8datedestimates and8weekcounts; bothsummarycontrols44px,nohorizontaloverflow. Screenshot2026-10-04-chart-data-tables.jpg. Pending: Real VoiceOver navigation and installedphone acceptance remain pending; the demo contains fabricated training data, no real records were edited.

<a id="platform-sentry-context"></a>

### PLATFORM-SENTRY-CONTEXT: Operation context is not attached to reportError Sentry exception

Status: `completed_code`. Sources: `A-146`.

Files:

- Modify: `pwa/src/lib/errors.ts`.
- Test: `pwa/src/lib/errors.test.ts`.

Evidence: pwa/src/lib/errors.ts:331 reportError receives context; :337 console prefix includes it; :339 captureException(err) has no context tags/extra; :344 local recent buffer includes context

Acceptance assertions:

- Identical raw errors from save check-in/load plan are distinguishable in Sentry by operation context, with privacy-safe attached values..

Implementation boundary: Attach context to exception capture and assert remote payload fields with mocked Sentry.

- [x] Add regression `PLATFORM-SENTRY-CONTEXT: Operation context is not attached to reportError Sentry exception` to `pwa/src/lib/errors.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/errors.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/errors.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 RED2capture-context assertions failed, GREEN14errors tests; integrated53UI tests and full PWA typecheck passed. Installed Sentry capture-context signature inspected. No live DSN enabled or remote exception submitted. Pending: Actual Sentry event-envelope and operator readback acceptance remains pending.

<a id="platform-bug-report-disclosure"></a>

### PLATFORM-BUG-REPORT-DISCLOSURE: Diagnostic privacy copy still understates workout identifiers and free-text errors

Status: `completed_code`. Sources: `A-153`.

Files:

- Modify: `pwa/src/components/ReportBugSheet.tsx`.
- Modify: `pwa/src/lib/errors.ts`.
- Test: `pwa/src/lib/errors.test.ts`.

Evidence: pwa/src/components/ReportBugSheet.tsx:135 Nothing you have written or logged is in here pwa/src/lib/errors.ts:203 session label/id and :216 last sync error; :231 user UUID and :232 recent error strings enter shown/sent diagnostics; routeLabel also includes plan UUID

Acceptance assertions:

- Before report submit, copy accurately describes included workout/account identifiers and error messages; transmitted diagnostics equal displayed approved rows..

Implementation boundary: Use concrete truthful diagnostic disclosure while preserving shown-payload parity; assess identifiers/error-text inclusion policy.

- [x] Add regression `PLATFORM-BUG-REPORT-DISCLOSURE: Diagnostic privacy copy still understates workout identifiers and free-text errors` to `pwa/src/lib/errors.test.ts`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/lib/errors.test.ts` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/lib/errors.test.ts` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.

Implementation receipt: Actual Node22 new disclosure regression failed, GREEN3ReportBugSheet tests plus existing diagnostic/queued payload parity tests; integrated53UI tests and full PWA typecheck passed. Browser showed revised copy beside sess-versiond/name/account diagnostics; screenshot docs/audits/artifacts/2026-10-03-report-disclosure.jpg. No report submitted. Pending: Installed-phone disclosure and human privacy acceptance remain pending.

<a id="ui-rating-before-commit"></a>

### UI-RATING-BEFORE-COMMIT: Rating/skip card still disappears before durable write completes

Status: `completed_code`. Sources: `A-181`.

Files:

- Modify: `pwa/src/components/RateSessionCard.tsx`.
- Modify: `pwa/src/lib/data.ts`.
- Test: `pwa/src/components/RateSessionCard.test.tsx`.

Evidence: pwa/src/components/RateSessionCard.tsx:77 setRow(null) before awaited/void rateSession; :87 removes before cacheSet skip; catches report only without restoring row pwa/src/lib/data.ts rateSession uses outbox enqueue

Acceptance assertions:

- Reject rating enqueue or skip cache save before durable commit: card remains/reappears with safe retry, no duplicate rating on successful commit..

Implementation boundary: Retain/restore actionable card on pre-commit failure, distinguish post-commit best-effort counts already fixed.

- [x] Add regression `UI-RATING-BEFORE-COMMIT: Rating/skip card still disappears before durable write completes` to `pwa/src/components/RateSessionCard.test.tsx`, asserting the specific outcomes above, including the witnessed failure input from evidence.
- [x] Run `npm --prefix pwa test -- src/components/RateSessionCard.test.tsx` and confirm the targeted assertion fails against the then-current source. Record actual failure; if it passes, reconcile completion rather than patching.
- [x] Implement the boundary above in the listed files, preserving existing public interfaces except the explicit new contract. Coordinate linked tasks before shared-file changes.
- [x] Run `npm --prefix pwa test -- src/components/RateSessionCard.test.tsx` again and confirm all collected tests pass. Run the affected package's typecheck (and DB replay/select checker for schema/read-column changes).
- [x] Complete the stated browser/service/phone acceptance in a disposable authorized environment, or record the exact pending boundary. Mock results do not close it.
- [x] Update this checkbox/register history with fix revision and evidence, then commit this logical change. Mark `completed_code` only after the source checks pass; mark acceptance separately.
Implementation receipt: RED9pass2fail for duplicate pending rating and disappearance on skip failure; GREEN13/13. Independent Luna source review approved and reran11/11 before root added2pending-skip/owner-invalidation tests; root13/13 passed. Isolated exactNode22typecheckpassed. rateSession alreadyawaitsoutbox admission, noDataedit needed. Pending: Installedphone and failure-injection/human acceptance remain pending. No real rating/decline was written; current proof is controlled component/IndexedDB tests.
