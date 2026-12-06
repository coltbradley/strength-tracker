# Platform reconciliation evidence, 2026-10-03

Branch: `docs/feedback-remediation`. Current canonical status lives in [the issue register](../roadmaps/issue-register.md); this is the source/test investigation snapshot. Temporary probe paths below are evidence locations from this run, not prerequisites for later implementation. Rebuild permanent regressions from the specified cases.

# Strength Tracker platform reconciliation

Pinned HEAD `c3df56ee8426c68c57594937f288b63ddf7fd9d4`; refreshed origin/main `260fc9120593923949b890fa75de4de2cdb621e7`. Only CLAUDE.md and scripts/cloud/environment-setup.sh/session-start.sh changed; no PWA/platform source differences.

Read-only source/test work. No product source/docs or remote state changes. Current completed_code dispositions concern implementation only, never live acceptance.

Checks: 25 repository test files / 421 tests passed. Eight temporary probes reproduced residual defects. Subpath Vite build passed and proves icon URL rewriting. No phone/browser/managed service acceptance.

All 42 assigned CORE/G02/G05/G06 source aliases are mapped. Status counts: completed_code 22, needs_reproduction 1, open 22, decision 3, deferred 2. Broad historical aliases sometimes split because an implemented fix and a different residual failure must not be closed together.

## Material residual findings

Eight probes reproduced: multiple-flusher acknowledged-row resurrection; foreign failed row inspection/export disclosure; delayed initial auth overwriting newer event; foreign Supabase project fallback; cross-tab settings overwrite; false persistence success; fresh fetch replaced by stale cache after cache-write error. Foreign DEAD sets also remain eligible for Record merge by source inspection.

G06-F06/A-132 was source-only false evidence: Vite emits both icon links under the configured prefix. CORE-9 unknown owner and CORE-13 stale-pointer worker delay have explicit prior safety decisions. The removed daily-readiness schema makes its old UI bugs stale, while the actual new check-in energy-grid mismatch remains open.

## Canonical records

### PLATFORM-AUTH-OFFLINE

Offline expired-token startup preserves local identity and cache

Status: `completed_code`. Aliases: CORE-1, NEW-CORE-1.

Evidence: pwa/src/hooks/useAuth.ts:64 resolveBootSession owns cold-start answer; listener ignores INITIAL_SESSION(null); pwa/src/lib/currentUser.ts:36 same boot fallback and null-event guard; pwa/src/lib/persistedSession.ts:120 provisional stored identity after 3000ms (250ms offline), retryable failures preserve identity.

Tests: useAuth.test.tsx 12 PASS; useAuth.supabase.test.tsx 1 PASS (real auth-js expired-token/no-network integration in jsdom).

Next action: Record implemented fixes and retain installed offline-expired-token acceptance gate.

Acceptance: Cold-start installed PWA with expired token offline; preserve cache and active workout, open shell promptly, then refresh online as same owner.

Files: pwa/src/hooks/useAuth.ts, pwa/src/lib/currentUser.ts, pwa/src/lib/persistedSession.ts, pwa/src/hooks/useAuth.test.tsx, pwa/src/hooks/useAuth.supabase.test.tsx.

### PLATFORM-ANON-EMPTY

Do not overwrite good cache with anonymous empty response

Status: `completed_code`. Aliases: CORE-2.

Evidence: pwa/src/lib/data.ts:186 empty answer with no live stored token serves cache without writing; pwa/src/lib/data.ts:1920 and :1976 session count/sets refuse unauthenticated empty answer; pwa/src/lib/sessionHistory.ts:180 uses shared guarded fetchWithCache.

Tests: data.test.ts 61 PASS includes CORE-2 cases; data.sessionSets.test.ts 7 PASS; sessionHistory.read.test.ts 4 PASS.

Next action: Mark specific cache-erasure defect implemented; keep managed partial-connectivity acceptance separate.

Acceptance: Auth refresh down with REST available cannot replace cache or present empty session as confirmed zero. General uncached reads still return empty and are not proven authoritative.

Files: pwa/src/lib/data.ts, pwa/src/lib/persistedSession.ts, pwa/src/lib/sessionHistory.ts, pwa/src/lib/data.sessionSets.test.ts.

### PLATFORM-CACHE-EPOCH

Late reads cannot repopulate invalidated cache within one context

Status: `completed_code`. Aliases: CORE-3, G02-F09, A-60.

Evidence: pwa/src/lib/db.ts:240 prefix/full-clear epochs; pwa/src/lib/data.ts:180 capture epoch before fetch; :194 compare before cache write.

Tests: data.test.ts CORE-3 deferred read/invalidation PASS; db.recovery.test.ts prefix and full-clear epoch PASS.

Next action: Mark implemented within context; preserve cross-context acceptance as unknown.

Acceptance: Deferred pre-mutation read cannot overwrite newer invalidated cached data; account switch cannot persist previous owner response in new owner cache.

Files: pwa/src/lib/db.ts, pwa/src/lib/data.ts, pwa/src/lib/data.test.ts, pwa/src/lib/db.recovery.test.ts.

### PLATFORM-CACHE-CLAIM

Cache ownership claims serialize before shell mount

Status: `completed_code`. Aliases: CORE-4, G02-F04, A-09, A-42.

Evidence: pwa/src/lib/db.ts:359 claim chain serializes clears/marker writes; pwa/src/hooks/useAuth.ts:36 claim settles before publishing shell session.

Tests: db.recovery.test.ts concurrent-claim/rejection PASS; useAuth.test.tsx new-owner render waits for claim PASS.

Next action: Mark ordered claim and mount fixes implemented; await two-account browser acceptance.

Acceptance: B never sees A cache during switch and simultaneous claims finish in order.

Files: pwa/src/lib/db.ts, pwa/src/hooks/useAuth.ts, pwa/src/lib/db.recovery.test.ts, pwa/src/hooks/useAuth.test.tsx.

### PLATFORM-IDB-RECOVERY

Recover rejected and terminated IndexedDB opens

Status: `completed_code`. Aliases: CORE-5.

Evidence: pwa/src/lib/db.ts:183 per-promise forget guard; :192 blocking closes own connection; :197 terminated and :199 rejection forget.

Tests: db.recovery.test.ts 7 PASS, includes rejected open, browser termination, blocking.

Next action: Mark implementation and local fault-injection tested; retain WebKit device limit.

Acceptance: After browser termination or first open failure, next enqueue reopens same additive database and retains durable outbox.

Files: pwa/src/lib/db.ts, pwa/src/lib/db.recovery.test.ts.

### PLATFORM-POISON-4XX

Deterministic request refusal no longer blocks later writes

Status: `completed_code`. Aliases: CORE-6.

Evidence: pwa/src/lib/outbox.ts:288 405/413/414/415/431 dead-letter; :339 rejected retry promises for 413/414/415/431.

Tests: outbox.test.ts CORE-6 statuses and later-write progress PASS.

Next action: Mark deterministic poison-item branch implemented.

Acceptance: A 413/415 item remains visible as rejected, and independent later set syncs without endless retry.

Files: pwa/src/lib/outbox.ts, pwa/src/lib/outbox.test.ts.

### PLATFORM-PROXY-4XX

Bare proxy/captive-portal 403/404 may be falsely permanent

Status: `needs_reproduction`. Aliases: CORE-6.

Evidence: pwa/src/lib/outbox.ts:282 bare 400/403/404/409/422 still classify dead; no response-content/provenance distinction.

Tests: No real portal/gateway reproduction; same CORE-6 suite tests deterministic request statuses only.

Next action: Reproduce actual response shape before deciding a transport classification change.

Acceptance: Capture portal/proxy response without secrets; transient intermediary response must preserve recoverable pending data.

Files: pwa/src/lib/outbox.ts, pwa/src/lib/sync.ts, pwa/src/lib/outbox.test.ts.

### PLATFORM-FLUSH-COALESCE

Every flush call adds another full serial run

Status: `open`. Aliases: CORE-7.

Evidence: pwa/src/lib/outbox.ts:625 chain.then(doFlush,doFlush) per call; no queued-run coalescing; enqueue calls flush at :908/:924.

Tests: Source-confirmed; existing outbox suite 75 PASS does not test many concurrent enqueue calls with slow retryable head.

Next action: Define and test bounded coalescing while preserving await flush contract and enqueue ordering.

Acceptance: Ten writes queued during one failed request must not cause ten serial full retry walks; flush waiter covers all committed work.

Files: pwa/src/lib/outbox.ts, pwa/src/lib/outbox.test.ts.

### PLATFORM-MULTI-FLUSH-RESURRECT

A failing concurrent flusher resurrects an acknowledged row

Status: `open`. Aliases: CORE-8.

Evidence: pwa/src/lib/outbox.ts:650 per-instance flush only; :716 ACK deletes row; :832 retry failure unconditional put re-creates same key; :776/:801/:808/:822 also unconditional failure puts; pwa/src/lib/sync.ts:42 set_notes merge-upsert can replay stale text over a newer note.

Tests: /private/tmp/strength-platform-probes/residuals.test.ts CORE-8 PASS as defect assertion: two instances over same fake-indexeddb; ACK deletes, second failure re-creates older note.

Next action: Require shared-context coordination and conditional failure writes; add interleaving regression before implementation.

Acceptance: Two tabs/PWA contexts cannot re-create deleted row or replay old notes/session patches after newer accepted write; inserts retain idempotency.

Files: pwa/src/lib/outbox.ts, pwa/src/lib/sync.ts, pwa/src/lib/outbox.test.ts.

### PLATFORM-OWNERLESS-RECOVERY

Unknown-owner rows are intentionally held, without automatic reassignment

Status: `decision`. Aliases: CORE-9.

Evidence: pwa/src/lib/outbox.ts:497 null-owner rows never replay; :674 later replayable rows are not generally held behind ownerless session parent; docs/decisions.md:3154 explicit acceptance of manual recovery because owner cannot be proven.

Tests: outbox.test.ts null owner and persisted-owner stamping PASS; dependent session/null-owner scenario not reproduced in mounted UI.

Next action: Preserve accepted safety boundary; define any manual recovery separately, with independently proven owner.

Acceptance: Unknown-owner session cannot be claimed by a later account; no unsafe reassignment. Reproduce reachability and dependent-set behavior before building recovery.

Files: pwa/src/lib/outbox.ts, pwa/src/lib/sync.ts, pwa/src/components/OutboxSheet.tsx, docs/decisions.md.

### PLATFORM-EXPORT-SEMANTICS

Export preserves captured set semantics and additional training tables

Status: `completed_code`. Aliases: CORE-10, G05-F01, A-98.

Evidence: pwa/src/lib/export.ts:90 set projection includes load convention/authored pair/RPE/duration; :205 additional tables and unavailable list; :238 CSV appends semantic fields; :270 TAB/CR/formula neutralization; :116 keyset pagination replaces offset.

Tests: export.test.ts 9 PASS, CSV columns/legacy/null/guard/keyset/bundle failures; export.queue.test.ts 1 PASS.

Next action: Durably mark listed omission/formula/offset failures implemented; preserve downloaded-file acceptance and archive contract limits.

Acceptance: Downloaded JSON and CSV match entered per-side load, unit, prescription, RPE/duration and notes. Named optional-table failure must never look empty.

Files: pwa/src/lib/export.ts, pwa/src/lib/export.test.ts, pwa/src/lib/export.queue.test.ts.

### PLATFORM-ARCHIVE-CONTRACT

Server record export and separate queue export are different archives

Status: `decision`. Aliases: A-122.

Evidence: pwa/src/lib/export.ts:155 sets use v_live_sets, so original voided rows/discarded sessions are omitted; :205 set_voids and plans exported; :337 server bundle excludes pending local writes; separate buildQueueExport carries queue, held rows redacted.

Tests: Export/queue tests pass; no restore implementation or single account snapshot proved.

Next action: Decide whether promised scope is live training record plus separate queue or restorable full account archive; do not infer restore completeness from added tables.

Acceptance: Product copy names exact content and exclusions; a full-restoration promise requires source rows for voids/discards, schema versioning, queues, and restore mapping.

Files: pwa/src/lib/export.ts, pwa/src/components/SettingsSheet.tsx, pwa/src/lib/export.test.ts.

### PLATFORM-SETTINGS-CROSS-TAB

Stale settings snapshot overwrites another tab changes

Status: `open`. Aliases: CORE-11, G06-F01, A-187.

Evidence: pwa/src/lib/settings.ts:697 cached values; :747 persist writes entire ensure() snapshot; :778 reloadSettings has no production caller or storage listener.

Tests: /private/tmp/strength-platform-probes/residuals.test.ts CORE-11 PASS as defect assertion: A writes unit=lb then stale B writes autoStartRest=false; storage loses unit.

Next action: Reload/merge foreign-tab envelope changes with explicit conflict policy and regression test.

Acceptance: A changes unit, B changes rest/inventory; both unrelated changes survive persisted storage and both tabs render latest state.

Files: pwa/src/lib/settings.ts, pwa/src/lib/settings.test.ts, pwa/src/lib/exercisePrefsSync.ts.

### PLATFORM-GETSESSION-REJECT

Rejected initial auth lookup resolves instead of infinite splash

Status: `completed_code`. Aliases: CORE-12.

Evidence: pwa/src/lib/persistedSession.ts:163 rejection handler reports and delivers stored session or null; both useAuth/currentUser use helper.

Tests: useAuth.test.tsx rejection with/without stored session PASS; persistedSession.test.ts 14 PASS.

Next action: Mark rejection branch implemented; keep actual lock/storage device failure unknown.

Acceptance: Rejected getSession resolves shell/Login with reported error and retains known persisted identity where available.

Files: pwa/src/lib/persistedSession.ts, pwa/src/hooks/useAuth.ts, pwa/src/lib/currentUser.ts.

### PLATFORM-SW-STALE-POINTER

Stale active-session pointer can safely delay update

Status: `decision`. Aliases: CORE-13.

Evidence: pwa/src/main.tsx:94 sessionInProgress returns true for any active pointer; db error also true; pwa/src/lib/swUpdate.ts:26 gate polls until pointer clears; docs/decisions.md:3175 deliberately accepts open session delaying update until close/app relaunch.

Tests: swUpdate.test.ts 4 PASS; openSessions.test.ts 19 PASS clears pointer for known closed remote row, but stale open/absent row not forced clear.

Next action: Keep deliberate safe-delay decision; require product approval for any stale-pointer override that risks staged input.

Acceptance: Active or unknown session never reloads mid-set. If stale-pointer handling is changed, independently establish closed state or preserve all drafts first.

Files: pwa/src/main.tsx, pwa/src/lib/swUpdate.ts, pwa/src/lib/data.ts, pwa/src/lib/swUpdate.test.ts.

### PLATFORM-NEW-UNKNOWN-OWNER

New unknown-owner writes are held instead of sent as next account

Status: `completed_code`. Aliases: G02-F01, A-90.

Evidence: pwa/src/lib/outbox.ts:594 retains explicit null owner; :497 null owner never replayed; :904 owner captured before getDb await; pwa/src/lib/sync.ts:91 initiating owner falls back to persisted identity.

Tests: outbox.test.ts null-owner hold and persisted-owner stamping PASS.

Next action: Mark original new-write misattribution fixed. Keep legacy unstamped rows and manual recovery as separate safety decisions.

Acceptance: Queue while identity null; sign in as another account; no transport request for new null-owner row.

Files: pwa/src/lib/outbox.ts, pwa/src/lib/sync.ts, pwa/src/lib/outbox.test.ts.

### PLATFORM-SW-ACTIVE-DRAFT

Service-worker activation waits until workout closes

Status: `completed_code`. Aliases: G02-F02, A-04.

Evidence: pwa/src/main.tsx:107 gate applies only with no active session; pwa/src/lib/swUpdate.ts:26 poll on visibility and minute; hide alone never applies.

Tests: swUpdate.test.ts 4 PASS.

Next action: Mark active-session hide/reload fix implemented; installed PWA acceptance still required.

Acceptance: Waiting update during staged workout; lock/background/return preserves draft and does not reload; Finish permits update.

Files: pwa/src/main.tsx, pwa/src/lib/swUpdate.ts, pwa/src/lib/swUpdate.test.ts.

### PLATFORM-AUTH-BOOT-ORDER

Delayed boot answer can overwrite a newer auth event

Status: `open`. Aliases: G02-F03, A-08.

Evidence: pwa/src/hooks/useAuth.ts:64 boot settle and :70 auth listener are independent; no boot/event generation check; pwa/src/lib/currentUser.ts:36 boot delivery independently writes mirror after event.

Tests: /private/tmp/strength-platform-probes/residuals.test.ts G02-F03 PASS defect assertion: pending boot resolves older user after later event state; helper overwrites state.

Next action: Add auth event ordering/generation regression for sign-in, sign-out and refresh before choosing fix.

Acceptance: An older getSession result or provisional stored timer cannot undo a newer sign-in/sign-out event or re-claim old owner cache.

Files: pwa/src/hooks/useAuth.ts, pwa/src/lib/currentUser.ts, pwa/src/lib/persistedSession.ts, pwa/src/hooks/useAuth.test.tsx.

### PLATFORM-PERSISTED-PROJECT

Persisted identity fallback accepts first matching project key

Status: `open`. Aliases: G02-F05, A-158.

Evidence: pwa/src/lib/persistedSession.ts:28 generic sb-*-auth-token regex; :48 scans storage order without configured URL/project validation; storedSessionIsLive also relies on that choice.

Tests: /private/tmp/strength-platform-probes/residuals.test.ts foreign-first storage PASS as defect assertion.

Next action: Bind fallback to configured Supabase project; test storage orders/foreign issuer/legacy key policy before changing identity logic.

Acceptance: With foreign and configured keys in either order, only configured-project identity can render, claim cache, stamp writes or prove request-live state.

Files: pwa/src/lib/persistedSession.ts, pwa/src/lib/supabase.ts, pwa/src/lib/persistedSession.test.ts.

### PLATFORM-HELD-PRIVACY

Held queue payload is redacted in sheet and export

Status: `completed_code`. Aliases: G02-F06, A-148.

Evidence: pwa/src/components/OutboxSheet.tsx:628 held group is count/copy only; :657 same in ordinary branch; pwa/src/lib/export.ts:409 held row has null payload/owner/error.

Tests: OutboxSheet.test.tsx held privacy PASS; export.queue.test.ts held redaction PASS.

Next action: Mark the specifically HELD-disclosure fix implemented; foreign dead rows are separately open.

Acceptance: Switch owner while prior pending rows remain; held set names, text and IDs absent from sheet and export.

Files: pwa/src/components/OutboxSheet.tsx, pwa/src/lib/export.ts, pwa/src/lib/export.queue.test.ts.

### PLATFORM-FOREIGN-DEAD-PRIVACY

Foreign failed queue rows are exposed as ordinary dead entries

Status: `open`. Aliases: G02-F06.

Evidence: pwa/src/lib/outbox.ts:1129 dead takes precedence over replayable owner check; foreign dead op remains visible; pwa/src/components/OutboxSheet.tsx:217 dead list and :508 QueueList show contents; pwa/src/lib/export.ts:409 redacts only held; foreign dead payload and queued_by exported; pwa/src/screens/History.tsx:175 skips held only, so foreign dead set can be merged into current Record.

Tests: Two /private/tmp probes PASS defect assertions: foreign DEAD inspect includes note; buildQueueExport includes private payload and foreign owner.

Next action: Filter/redact by initiating owner independently of dead state across inspect consumers, queue export, Record merge and retry; preserve all stored rows.

Acceptance: Seed A pending and dead rows, switch to B: only B details/export/Record/retry actions; A rows remain intact and replay only as A.

Files: pwa/src/lib/outbox.ts, pwa/src/lib/export.ts, pwa/src/components/OutboxSheet.tsx, pwa/src/screens/History.tsx, pwa/src/lib/outbox.test.ts, pwa/src/lib/export.queue.test.ts.

### PLATFORM-SESSION-ZERO-UPDATE

Session update requires matching returned server row

Status: `completed_code`. Aliases: G02-F07, A-91.

Evidence: pwa/src/lib/sync.ts:51 update.select(id).single makes zero match PGRST116; pwa/src/lib/outbox.ts:279 parks zero-row update dead; :328 retryable blocked.

Tests: outbox.test.ts zero-row classification/retry PASS; transport source inspected, managed PostgREST not queried.

Next action: Mark implemented; final server close readback still required.

Acceptance: Zero affected rows never remove close/discard from only durable queue as accepted.

Files: pwa/src/lib/sync.ts, pwa/src/lib/outbox.ts, pwa/src/lib/outbox.test.ts.

### PLATFORM-CACHE-POST-FETCH

Cache write failure can replace successful response with stale data

Status: `open`. Aliases: G02-F08, A-208.

Evidence: pwa/src/lib/data.ts:177 fetch and cacheSet share same try; :195 cacheSet throw falls through :199 cached fallback.

Tests: /private/tmp/strength-platform-probes/cachePrivacy.test.ts PASS defect assertion: fresh server result plus quota error returns stale cache.

Next action: Separate successful fetch from best-effort persistence and fault-test response freshness.

Acceptance: Fresh server response wins even if cache persistence fails; cache failure is reported separately without presenting server response as stale.

Files: pwa/src/lib/data.ts, pwa/src/lib/data.test.ts.

### PLATFORM-SESSION-STALE-FALLBACK

Session set fallback still omits stale/error metadata

Status: `open`. Aliases: G02-F10, A-14.

Evidence: pwa/src/lib/data.ts:1981 catch returns cached rows silently; default no-cache path still reports and returns []; orNull now protects Session bootstrap, but no cache freshness status.

Tests: data.sessionSets.test.ts 7 PASS (uncached orNull safe, anonymous-empty guard); no cached network-vs-server-error status test.

Next action: Align helper/callers with explicit freshness and authoritative-empty contract; do not undo implemented Session LOG safety gate.

Acceptance: Cached network error tagged offline; cached server error reported and tagged refresh failure; uncached unknown never creates confirmed-empty log or enables duplicate indexes.

Files: pwa/src/lib/data.ts, pwa/src/screens/Session.tsx, pwa/src/screens/Today.tsx, pwa/src/screens/History.tsx, pwa/src/lib/data.sessionSets.test.ts.

### PLATFORM-ENQUEUE-POST-COMMIT

Committed enqueue cannot reject from count refresh failure

Status: `completed_code`. Aliases: G02-F11, A-206.

Evidence: pwa/src/lib/outbox.ts:613 refreshCountsAfterCommit catches error and updates status only; enqueue/batch :906/:922 commit before best-effort counts and schedule flush.

Tests: outbox.test.ts:821 single and :851 batch post-commit count failure regressions PASS.

Next action: Mark implemented and locally tested; distinguish later bodyweight-cache issue below.

Acceptance: Fail status count after durable transaction: enqueue returns committed, one operation retained, replay still scheduled.

Files: pwa/src/lib/outbox.ts, pwa/src/lib/outbox.test.ts.

### PLATFORM-RECONCILE-DISCARD

Reconciliation cannot discard a now-completed session

Status: `completed_code`. Aliases: G02-F12, A-204.

Evidence: pwa/src/lib/data.ts:1707 discard predicates ended_at/discarded_at null and returns changed-row boolean; :1792 increments count only on actual discard.

Tests: openSessions.test.ts 19 PASS includes A-204 concurrent-completed zero-row outcome.

Next action: Mark implemented; managed conditional-update race acceptance remains.

Acceptance: Complete between snapshot and discard; completed row never gains discarded_at and pointer reconciles safely.

Files: pwa/src/lib/data.ts, pwa/src/lib/openSessions.test.ts.

### PLATFORM-OUTBOX-BACKOFF

Foreground transient failures receive bounded retry schedule

Status: `completed_code`. Aliases: G02-F13, A-143.

Evidence: pwa/src/lib/outbox.ts:447 retry delays 5s/15s/60s/300s; :630 one retry timer; :838 schedule retry; :644 reset when no retryable writes.

Tests: outbox.test.ts bounded timers/recovery PASS; outbox.visibility.test.ts 2 PASS.

Next action: Mark timer-based foreground recovery implemented; CORE-7 redundant manual runs remain separate.

Acceptance: Transient failure then recovery with no browser event/new write eventually syncs on finite backoff without spinning.

Files: pwa/src/lib/outbox.ts, pwa/src/lib/outbox.test.ts.

### PLATFORM-CONSENT-START

Consent route still triggers global outbox startup

Status: `open`. Aliases: G02-F14, A-15.

Evidence: pwa/src/main.tsx:19 unconditional outbox.start before App route; pwa/src/App.tsx:207 comment promises consent no outbox flush; :210 route guard happens after startup.

Tests: Source confirmed; no main-entry route-level side-effect test.

Next action: Resolve documented consent side-effect contract, then route-gate startup and test normal-route startup if side-effect-free behavior remains promised.

Acceptance: Direct consent navigation with pending rows follows stated contract; ordinary app routes flush; no claim that this grants MCP permission.

Files: pwa/src/main.tsx, pwa/src/App.tsx, pwa/src/lib/oauthConsent.ts, pwa/src/lib/outbox.ts.

### PLATFORM-BODYWEIGHT-CACHE-COMMIT

Durable weigh-in can still look rejected if cache patch fails

Status: `open`. Aliases: G02-F15.

Evidence: pwa/src/lib/data.ts:2436 enqueue commit precedes :2441 awaited cacheBodyweightPoint; :2412 cache read/:2414 cache write may reject; pwa/src/components/BodyweightRow.tsx:99 treats any rejected recordBodyweight as failed.

Tests: BodyweightRow.test.tsx 9 PASS ordinary/save-error cases; no post-enqueue cache fault regression.

Next action: Make cache maintenance best effort or return explicit committed result; fault-test no duplicate UUID retry.

Acceptance: Cache failure after enqueue reports one locally saved measurement, retains operation and prevents accidental duplicate re-entry.

Files: pwa/src/lib/data.ts, pwa/src/components/BodyweightRow.tsx, pwa/src/lib/data.test.ts, pwa/src/components/BodyweightRow.test.tsx.

### RECORD-BODYWEIGHT-CORRECTION

Standalone weigh-ins still have no edit/remove UI

Status: `open`. Aliases: G05-F02, A-185.

Evidence: pwa/src/lib/data.ts:2427 only recordBodyweight insert; v_bodyweight projection :2387 omits source_id; pwa/src/components/BodyweightRow.tsx:99 save surface exposes only new measurement.

Tests: BodyweightRow tests PASS capture only; History.bodyweight tests inspected, only Today-like row/latest affordance.

Next action: Add owner-scoped correction/removal for log source with row identity and cache readback; preserve session measurements.

Acceptance: Correct/remove standalone source=log point; v_bodyweight/cache agree; session-source measurements never get that action.

Files: pwa/src/lib/data.ts, pwa/src/components/BodyweightRow.tsx, pwa/src/screens/History.tsx, pwa/src/components/BodyweightRow.test.tsx.

### RECORD-LOG-DISCARD-FILL

Pending discards consume limited session-log slots

Status: `open`. Aliases: G05-F03, A-182.

Evidence: pwa/src/lib/sessionHistory.ts:194 server limit 20 before :196 pending-discard filtering; :254 cached filtering does not fill from older rows.

Tests: sessionHistory.test.ts 25 PASS pure filter rules; no page-fill regression.

Next action: Page/fill after local exclusions; define honest offline limited-cache outcome.

Acceptance: More than 20 sessions plus pending discards among latest: fetch 20 surviving online; offline either fills cached older rows or clearly names limitation.

Files: pwa/src/lib/sessionHistory.ts, pwa/src/lib/sessionHistory.test.ts, pwa/src/lib/sessionHistory.read.test.ts.

### RECORD-LOG-SET-COUNT

Session counts silently cap large results

Status: `open`. Aliases: G05-F04, A-111.

Evidence: pwa/src/lib/sessionHistory.ts:49 cap 2000; :231 capped set-id read, :234 tally with no paging/truncation; actual PostgREST cap may be lower.

Tests: sessionHistory suites PASS but no >2000 managed-row count scenario.

Next action: Use paged counts or exact server aggregate/explicit incomplete state; test boundary split.

Acceptance: Displayed count equals uncapped per-session count above response cap; any partial count is visibly incomplete.

Files: pwa/src/lib/sessionHistory.ts, pwa/src/lib/sessionHistory.test.ts, pwa/src/lib/sessionHistory.read.test.ts.

### RECORD-CHECKIN-GRID

Queued check-ins appear in details but not energy grid

Status: `open`. Aliases: G05-F05.

Evidence: pwa/src/components/CheckinWeek.tsx:61 buckets server-only; :62 detail merge pending rows; :76 grid from buckets; :80 counts from merged checkins.

Tests: checkinWeek.test.ts 9 PASS pure grid and day counts; no pending-energy integration test.

Next action: Derive grid/count/details from one owner-filtered merged set with defined timezone buckets.

Acceptance: Queued with/without energy in each time bucket: grid, count and detail agree offline and after idempotent sync.

Files: pwa/src/components/CheckinWeek.tsx, pwa/src/lib/checkinWeek.ts, pwa/src/lib/checkinHistory.ts, pwa/src/lib/checkinWeek.test.ts.

### HEALTH-PROMPT-PRODUCT

Subjective prompt arm/respond flow has no production caller

Status: `deferred`. Aliases: G05-F06, A-94, A-95, A-190.

Evidence: pwa/src/lib/prompts.ts:88/:157 pure due/overdue functions have no non-test production caller; pwa/src/lib/checkins.ts:203 writes spontaneous kind; no prompt response linkage; docs/roadmaps/2026-09-19-consolidated-roadmap.md:393 Phase5 not started; :417 prompt delivery and next-morning gate.

Tests: Source search only, pure schedule tests do not prove production delivery.

Next action: Preserve Phase5 gate and one canonical prompt flow covering creation, delivery, answer/skip denominator and readback; coordinate push operations owner.

Acceptance: Due prompt creates durable row, offline answer/skip stamps correct prompt, no duplicate/stale prompt; later real next-morning device acceptance and scheduler proof.

Files: pwa/src/lib/prompts.ts, pwa/src/lib/push.ts, pwa/src/components/CheckInSheet.tsx, pwa/src/lib/checkins.ts.

### HEALTH-CHECKIN-MEMORY-RETRY

Check-in memory ignores HTTP failure and has no durable retry

Status: `open`. Aliases: G05-F07, A-16.

Evidence: pwa/src/lib/checkinMemory.ts:50 fetch response; :58 void res ignores ok/status; :34 only another in-flight notification queues follow-up; pwa/src/lib/sync.ts:98 hook fires on checkin note ACK.

Tests: checkinMemory.test.ts 5 PASS current single-flight/best-effort behavior; no 429/503 recovery assertion.

Next action: Define recoverable server outcome and bounded/durable extraction retry independent of capture success.

Acceptance: 429/503 followed by recovery gets later eligible attempt without a new check-in, false save failure or duplicate standing facts; terminal outcome observable.

Files: pwa/src/lib/checkinMemory.ts, pwa/src/lib/sync.ts, pwa/src/lib/checkinMemory.test.ts.

### UI-TOAST-ANNOUNCEMENTS

Toasts now expose status and alert roles

Status: `completed_code`. Aliases: G06-F02, A-123.

Evidence: pwa/src/components/Toasts.tsx:34 role alert for error, status otherwise.

Tests: Toasts.test.tsx 6 PASS includes accessible roles.

Next action: Mark semantics implemented; retain real VoiceOver/screen-reader acceptance.

Acceptance: Info/error queue messages announced with correct urgency and no duplicate/conflicting speech.

Files: pwa/src/components/Toasts.tsx, pwa/src/components/Toasts.test.tsx.

### UI-ROUTE-FOCUS

Route title and focus policy still absent

Status: `open`. Aliases: G06-F03, A-126.

Evidence: pwa/src/App.tsx:31 reads location without route-title/focus effect; :117 route main replaces content; pwa/index.html:34 static Strength Log title.

Tests: Source confirmed; no route-title/focus regression or screen-reader check.

Next action: Define shared route focus/title policy including active workout exceptions and test it.

Acceptance: Tab navigation and removed initiating control establish clear page title/location/focus without interrupting live workout entry.

Files: pwa/src/App.tsx, pwa/index.html.

### UI-GLOBAL-MODAL-ROUTE

Browser navigation keeps global sheet over changed route

Status: `open`. Aliases: G06-F04, A-194.

Evidence: pwa/src/App.tsx:27 settings state outlives route; :170 sheet independent of Routes; pwa/src/components/FabDock.tsx:22 open state has no route close effect.

Tests: Source confirmed; no Back/Forward modal/focus scenario run.

Next action: Define route/modal history policy; test Settings, Coach and Report on Back/Forward.

Acceptance: Back/Forward changes route and closes/records global sheet consistently; focus lands on valid control of current route.

Files: pwa/src/App.tsx, pwa/src/components/FabDock.tsx, pwa/src/components/Sheet.tsx.

### UI-UNKNOWN-ROUTE

Unknown URL silently renders Train

Status: `open`. Aliases: G06-F05, A-196.

Evidence: pwa/src/App.tsx:138 wildcard renders Today train without redirect/not-found; NavLinks not active for invalid URL.

Tests: Source confirmed; no unknown-route runtime regression.

Next action: Choose explicit redirect versus not-found behavior, then test direct and Back/Forward navigation.

Acceptance: Unknown URL has explicit state or canonical redirect; active navigation and subsequent route context remain valid.

Files: pwa/src/App.tsx.

### UI-SUBPATH-ICONS

Build output honors configured base for icon links

Status: `completed_code`. Aliases: G06-F06, A-132.

Evidence: pwa/index.html:32 source root icon URL is rewritten by Vite; /private/tmp/strength-platform-subpath/index.html:32/:33 both emitted links are /strength-tracker/icons/icon-192.png; pwa/vite.config.ts:12 base from PAGES_BASE.

Tests: PAGES_BASE=/strength-tracker/ vite build --outDir /private/tmp/strength-platform-subpath PASS; emitted icon paths inspected and files exist.

Next action: Mark old source-only mismatch superseded by actual build evidence, without claiming deployed/install-icon acceptance.

Acceptance: Subpath emitted HTML/favicon/apple links resolve within prefix; deployed requests return real icon and installed home-screen icon visually accepted.

Files: pwa/index.html, pwa/vite.config.ts.

### PLATFORM-SETTINGS-PERSIST-RESULT

Settings success result does not mean durable storage

Status: `open`. Aliases: G06-F07, A-188.

Evidence: pwa/src/lib/settings.ts:747 persist void return catches once/reports; :803 memory changed; :806 returns true despite unavailable or failed localStorage; resets :818/:825 same.

Tests: /private/tmp/strength-platform-probes/residuals.test.ts PASS defect assertion: throwing store returns true with only memory state; settings.test.ts 50 PASS existing behavior.

Next action: Propagate persistence outcome and distinguish temporary-memory preference from durable save/reset.

Acceptance: Failed set/reset/reset-all visibly states persistence failed, no durable-success claim, and successful storage still updates subscribers.

Files: pwa/src/lib/settings.ts, pwa/src/components/SettingsSheet.tsx, pwa/src/lib/settings.test.ts.

### RECORD-UNSENT-SETS

Record includes unsynced sets with phone provenance

Status: `completed_code`. Aliases: A-112.

Evidence: pwa/src/screens/History.tsx:172 gathers unsent non-held inserts; :300 layers queue over index; :484 detail merges unsent sets with void/discard exclusions; derived charts remain server-view only.

Tests: History.record.test.tsx 24 PASS includes R5 stale/unsent phone display.

Next action: Mark unsent index/detail omission implemented; retain foreign DEAD owner isolation residual above and charts/current-server distinction.

Acceptance: Offline logged set appears in exercise index/detail marked On phone; does not fabricate derived SQL metrics or another owner sets.

Files: pwa/src/screens/History.tsx, pwa/src/screens/History.record.test.tsx.

### RECORD-UNSENT-NOTES

Queued set notes still not merged into Record note reads

Status: `open`. Aliases: A-113.

Evidence: pwa/src/screens/History.tsx:522 getSetNotesForExercise then :527 setNotes only returned server/exercise cache; pwa/src/lib/data.ts:1892 note helper uses server read/cache without outbox note merge.

Tests: Current Record tests pass but no end-session/offline-note history roundtrip.

Next action: Merge only this owner unsent note writes over correct server/cache baseline; test close and reopen offline.

Acceptance: Save a set note offline, Finish and open Record: same note remains visible with pending provenance; ACK cannot revive stale cache over newer server note.

Files: pwa/src/screens/History.tsx, pwa/src/lib/data.ts, pwa/src/lib/outbox.ts, pwa/src/screens/History.record.test.tsx.

### RECORD-CACHE-SCOPE

History cache keys omit represented session/set IDs

Status: `open`. Aliases: A-115.

Evidence: pwa/src/lib/data.ts:1843 getSessionMeta uses exercise-level cache key independent of ids; :1892 setNotes(exerciseId) likewise independent of ids.

Tests: No scoped-read interleaving/offline regression was run; existing cache suite does not establish scope completeness.

Next action: Include represented IDs/scope in cache contract or merge broader cache entries with explicit completeness.

Acceptance: Reading a smaller set/session subset cannot replace cache and make other represented history rows lose metadata/notes on next offline read.

Files: pwa/src/lib/data.ts, pwa/src/lib/db.ts, pwa/src/lib/data.test.ts.

### PLATFORM-SIGNOUT-ERROR

Resolved sign-out errors still look successful

Status: `open`. Aliases: A-186.

Evidence: pwa/src/components/SettingsSheet.tsx:283 signOut.then ignores resolved error and closes sheet; pwa/src/screens/OAuthConsent.tsx:144 fire-and-forget local signOut ignores result.

Tests: Source confirmed, no resolved-error signout regression run.

Next action: Inspect result.error before success/close and verify identity/cache boundary.

Acceptance: Resolved Supabase signOut error leaves actionable error and does not imply signed-out; successful signout clears intended local cache while retaining held queue.

Files: pwa/src/components/SettingsSheet.tsx, pwa/src/screens/OAuthConsent.tsx.

### HEALTH-REDESIGN-SUPERSEDES-READINESS

Old daily-readiness bugs no longer describe current capture UI

Status: `completed_code`. Aliases: A-59, A-64, A-99, A-101, A-189, A-207, A-96, A-97.

Evidence: supabase/migrations/20260916000000_checkin_redesign.sql:117-119 drops v_readiness_trend/readiness_fields/daily_readiness; pwa/src/components/CheckInSheet.tsx:147 per-event capture uses uuid and current instant; pwa/src/components/CheckinWeek.tsx:35 own checkin history; pwa/src/lib/types.ts:394 legacy queue type intentionally retained and replayed/refused.

Tests: CheckInSheet.render.test.tsx 10 PASS; checkins.test.ts 22 PASS; checkinWeek.test.ts 9 PASS.

Next action: Mark removed current-user paths superseded, preserve old readiness queue migration/manual handling as separate evidence. A-101 schema boundary belongs to DB lane too.

Acceptance: Current check-in can capture optional note/tags/energy many times/day with own history. No claim legacy readiness queue rows silently convert into new events.

Files: supabase/migrations/20260916000000_checkin_redesign.sql, pwa/src/components/CheckInSheet.tsx, pwa/src/components/CheckinWeek.tsx, pwa/src/lib/checkins.ts.

### HEALTH-CHECKIN-SUBMIT

Ordinary duplicate check-in submit is guarded during save

Status: `completed_code`. Aliases: A-11.

Evidence: pwa/src/components/CheckInSheet.tsx:148 saving=true while enqueueBatch; :343 submit disabled on saving.

Tests: CheckInSheet.render.test.tsx 10 PASS ordinary capture; exact rapid double-event fault case not explicitly tested.

Next action: Mark visible submit guard present; retain same-tick stress-case acceptance unknown.

Acceptance: Repeated user taps during pending enqueue cannot create duplicate check-ins/episodes.

Files: pwa/src/components/CheckInSheet.tsx, pwa/src/components/CheckInSheet.render.test.tsx.

### HEALTH-CHECKIN-NOTE-LIMIT

Current check-in note UI bounds length before queue

Status: `completed_code`. Aliases: A-161.

Evidence: pwa/src/components/CheckInSheet.tsx:213 maxLength=1000; current redesign replaces older unbounded spontaneous textarea.

Tests: CheckInSheet render suite PASS; no separate pasted/programmatic over-limit test run.

Next action: Mark old unbounded textarea trigger superseded; keep typed builder/direct invocation bounds separate if required.

Acceptance: Typing/pasting in supported UI cannot enqueue note exceeding database bound, and failure never claims server acceptance.

Files: pwa/src/components/CheckInSheet.tsx, pwa/src/lib/checkins.ts.

### HEALTH-INJURY-SCOPE

Current pain episodes are usable, full weekly/next-morning product remains deferred

Status: `deferred`. Aliases: A-160.

Evidence: pwa/src/lib/checkins.ts:180 opens/matches injury episode; :218 closes episode; pwa/src/components/CheckInSheet.tsx:137 cleared-up action and pain input; active roadmap:393-420 weekly OSTRC/next-morning gate deferred Phase5.

Tests: CheckInSheet.render.test.tsx injury creation/matching/still-there/close PASS; no full instrument delivery acceptance.

Next action: Keep current optional injury tagging implemented without equating it to full OSTRC/red-flags/cycle/next-morning instrument product.

Acceptance: When Phase5 authorized: full intended instruments reachable, linked, reviewed and delivered with real user/device acceptance.

Files: pwa/src/components/CheckInSheet.tsx, pwa/src/lib/checkins.ts, pwa/src/lib/prompts.ts, docs/roadmaps/2026-09-19-consolidated-roadmap.md.

### PLATFORM-CALENDAR-WAKE

Device local day refreshes on midnight, wake and reconnect

Status: `completed_code`. Aliases: A-30.

Evidence: pwa/src/hooks/useLocalToday.ts:57 lazy local day; :77 midnight arm; :87 foreground reads clock/rearms; :101 online listener; boundary constructed by calendar date not 24h arithmetic.

Tests: useLocalToday.test.ts 4 PASS; database timezone semantics not part of this PWA result.

Next action: Mark device-clock wake portion implemented; leave user-configured database timezone/DST policy claims with DB lane.

Acceptance: Installed PWA resumed after midnight offers current local day; live session stands down from automatic rollover reconciliation (session lane acceptance).

Files: pwa/src/hooks/useLocalToday.ts, pwa/src/hooks/useLocalToday.test.ts.

## Evidence limits and memory

No production Supabase, deployed browser, installed PWA, phone, two-account live-device or human acceptance was exercised. Unit probes use mocks/fake-indexeddb. Source state was pinned throughout. Memory registry MEMORY.md:1431-1438 supplied historical authority pointers only; source and checks here independently establish every disposition.

## Follow-up historical alias reconciliation

15 further canonical records. A-127/128 remain root-owned; A-129/183/184 planning-owned. ReportBugSheet/errors/RateSessionCard follow-up3files/23tests passed; unavailable NumberPad test path did not run a test.

### UI-READ-ORDER

Older Today and Record reads are guarded from replacing newer state

Status: `completed_code`. Aliases: A-13.

Evidence: pwa/src/screens/Today.tsx:641 generation guards planned-list reload; :759 effect cancels superseded DONE reads; pwa/src/screens/History.tsx:264 reloadTick effect cancellation guards index at :285 and clears on :335.

Tests: Today.plan-changed.test.tsx has A-13 deferred older-plan test, focused run recorded separately; History.record.test.tsx 24 PASS, no explicit index out-of-order test.

Next action: Mark original read-order paths implemented; keep browser/Record-specific adversarial acceptance unverified.

Acceptance: Resolve older plan/DONE/index read after newer read or void/discard: latest state wins and no stale action reappears.

Files: pwa/src/screens/Today.tsx, pwa/src/screens/History.tsx, pwa/src/screens/Today.plan-changed.test.tsx, pwa/src/screens/History.record.test.tsx.

### PLATFORM-BUNDLE-BUDGET

Current initial bundle remains large; user latency effect unmeasured

Status: `needs_reproduction`. Aliases: A-28.

Evidence: /private/tmp/strength-platform-subpath build: initial JS 898.35kB minified /270.96kB gzip and >500kB Vite warning; pwa/src/App.tsx:10 imports screens synchronously.

Tests: Subpath build passed and size observed; no real gym-network cold-load timing or agreed performance budget.

Next action: Measure supported phone/network cold launch and set budget before treating size itself as blocking defect or planning split.

Acceptance: Measured initial-load cost and route responsiveness meet explicit phone/network budget; any split retains offline shell and route behavior.

Files: pwa/src/App.tsx, pwa/vite.config.ts, pwa/e2e/README.md.

### PLATFORM-INTEGRATION-COVERAGE

Browser E2E now exists; broader managed failure acceptance remains unverified

Status: `needs_reproduction`. Aliases: A-29.

Evidence: pwa/e2e/phase2.spec.mjs and live-load-sync.mjs now exist, so historical no-browser-E2E claim is stale; pwa/e2e/README.md defines local/demo lifecycle; those files alone do not prove managed Supabase, HTTP gateway/provider/push acceptance.

Tests: No live E2E/provider/push/staging checks in this lane; root owns matrix coverage audit.

Next action: Map each actual boundary to a dated check; do not globally close coverage from browser suite existence.

Acceptance: Auth, managed RLS/readback, HTTP writes, provider refusals/malformed replies and real push acceptance each have named scope and result, or explicit unknown/deferred state.

Files: pwa/e2e/phase2.spec.mjs, pwa/e2e/live-load-sync.mjs, pwa/e2e/README.md, .github/workflows/ci.yml.

### DOCS-CURRENT-CONTRACT-DRIFT

OAuth docs improved but authoritative architecture still claims single-user

Status: `open`. Aliases: A-36.

Evidence: README.md:4 says Multi-user and :43 OAuth shipped; docs/architecture.md:3 still Single-user, :30 still email magic link though current Login is code flow; :128 tool count now updated to42; docs/plan.md is historical log and should not be treated as active incomplete-feature list.

Tests: Source/docs comparison only; no full current documentation audit.

Next action: Mark specifically corrected README/OAuth/tool inventory partial completion; correct remaining current-doc contradictions rather than declaring all docs fixed.

Acceptance: Current onboarding/auth/tenant/tool/deploy docs match pinned code; historical build log clearly remains historical. Every broader A-36 claim independently checked.

Files: README.md, docs/architecture.md, docs/plan.md, supabase/functions/mcp-server/README.md.

### PLATFORM-CONSENT-DISCLOSURE

Consent copy still omits confirmed-program deletion and exercise mutation

Status: `open`. Aliases: A-51.

Evidence: pwa/src/screens/OAuthConsent.tsx:119 generic write plans/goals/trainingmaxes/notes; does not disclose deletion/shared-exercise edits; supabase/functions/mcp-server/lib/handler.ts:104 registers delete_program for external MCP callers; ephemeral coach restrictions are a different boundary.

Tests: OAuthConsent.test.tsx not run in follow-up; no external client permission/readback check.

Next action: Align readable consent with actual external-client tool surface and destructive/shared-row scope.

Acceptance: A connecting person sees material delete/edit authority before Allow; copy never claims capability the caller cannot actually reach.

Files: pwa/src/screens/OAuthConsent.tsx, supabase/functions/mcp-server/lib/handler.ts, supabase/functions/mcp-server/tools/delete_program.ts, pwa/src/screens/OAuthConsent.test.tsx.

### PLATFORM-SESSION-CACHE-RETENTION

Manual and automatic close still leave some session-scoped cache records

Status: `open`. Aliases: A-58.

Evidence: pwa/src/screens/End.tsx:506 cleanup omits sessionSwaps/rateSkipped/sessionPrefs/correctionLinks; pwa/src/lib/data.ts:1789 auto discard clears sessionClosed families and :1802/:1814 active pointer, not every session-scoped key; pwa/src/lib/db.ts:462 swaps declared session-local and outside invalidation family.

Tests: openSessions.test.ts 19 PASS lifecycle; no all-key cleanup/inflight offline queue safety regression.

Next action: Define retention and clean safe closed-session keys centrally after proven close, preserving needed offline drafts/receipt evidence.

Acceptance: Manual and automatic Finish/Discard have documented identical retention; closed-session sensitive data does not grow forever; unsynced queue and required receipt evidence survive.

Files: pwa/src/screens/End.tsx, pwa/src/lib/data.ts, pwa/src/lib/db.ts, pwa/src/lib/openSessions.test.ts, pwa/src/screens/End.test.tsx.

### UI-NOTIFICATION-PERMISSION

Settings can retain old permission value after outside browser change

Status: `open`. Aliases: A-63.

Evidence: pwa/src/components/SettingsSheet.tsx:139 captures Notification.permission once; :146 open effect refreshes pushSt only; external permission changes do not refresh notifState.

Tests: No browser/OS permission-change reproduction or mocked reopen regression.

Next action: Refresh actual permission on open/foreground and reconcile supported subscription status.

Acceptance: Change permission outside app then reopen settings: rendered ON/OFF/BLOCKED agrees with current browser answer and actual subscription.

Files: pwa/src/components/SettingsSheet.tsx, pwa/src/lib/push.ts.

### UI-UNIVERSAL-INJURY-CHIP

Session note suggestions still include literal Left shoulder

Status: `open`. Aliases: A-67.

Evidence: pwa/src/screens/End.tsx:74 NOTE_CHIPS includes Left shoulder for every user.

Tests: Source confirmed; no second-user note-suggestion acceptance.

Next action: Remove personal default or derive consenting user-specific context under defined source; keep note fully optional.

Acceptance: Another user is never prompted with deployment owner personal injury; optional note suggestions do not manufacture health context.

Files: pwa/src/screens/End.tsx, pwa/src/screens/End.test.tsx.

### PLATFORM-CROSS-DEVICE-NOTE-TELEMETRY

Failed cross-device set-note fetch is still swallowed

Status: `open`. Aliases: A-68.

Evidence: pwa/src/screens/Session.tsx:1043 getSetNotesByIds fresh fetch; :1066 catch(()=>undefined) suppresses rejection; pwa/src/lib/data.ts:1878 throws query errors; inner cache/queue read errors now report, original outer fetch still does not.

Tests: Session focus tests root-run; no fresh note fetch failure telemetry regression in this lane.

Next action: Report original fresh-fetch rejection and retain stale/unknown note state without overwriting local pending text.

Acceptance: Fail cross-device note read: error recorded with context, pending local note retained, no false fresh/empty claim and safe retry path.

Files: pwa/src/screens/Session.tsx, pwa/src/lib/data.ts, pwa/src/screens/Session.focus.test.tsx.

### UI-PRIMARY-FIELD-LABELS

Originally cited report, End, Plan and Coach fields now have accessible names

Status: `completed_code`. Aliases: A-125.

Evidence: pwa/src/components/ReportBugSheet.tsx:127 What went wrong; End.tsx:772 Session note; Plan.tsx:1984 Scheduled day,:2043 Plan note,:2113 Duplicate to day; CoachSheet.tsx:528 Message to your coach.

Tests: ReportBugSheet.test.tsx 2 PASS includes stable name; other cited fields source inspected, no broad input/screen-reader audit.

Next action: Mark exact cited fields implemented, retain all-other-inputs and screen-reader acceptance unknown.

Acceptance: Each exact original field exposes stable programmatic name after typing; representative screen reader can identify purpose. This is not a claim about all app fields.

Files: pwa/src/components/ReportBugSheet.tsx, pwa/src/screens/End.tsx, pwa/src/screens/Plan.tsx, pwa/src/components/CoachSheet.tsx, pwa/src/components/ReportBugSheet.test.tsx.

### UI-NUMBERPAD-DISABLED-DECIMAL

Unavailable decimal key remains only cosmetically disabled

Status: `open`. Aliases: A-131.

Evidence: pwa/src/components/NumberPad.tsx:60 pad-key-off class for unavailable dot, no disabled or aria-disabled attribute at :57-64.

Tests: Source confirmed; no NumberPad.test.tsx file exists, requested path matched zero tests; add focused semantic regression.

Next action: Expose unavailable-key semantics and test keyboard/screen-reader behavior.

Acceptance: Decimal-disabled pad conveys unavailable state and cannot activate via pointer/keyboard, with unambiguous focus policy.

Files: pwa/src/components/NumberPad.tsx, pwa/src/styles.css.

### UI-CHART-NONVISUAL-DATA

Historical chart points still have no accessible data equivalent

Status: `open`. Aliases: A-133.

Evidence: pwa/src/components/charts/E1rmChart.tsx:71 only latest e1RM aria-label; historical SVG points unnamed; VolumeChart.tsx:31 generic weekly working sets aria-label; rects lack per-week values; no data table/list.

Tests: Source confirmed; no nonvisual chart browser/screen-reader test.

Next action: Provide actual point/week values in accessible text/table with dates/units, preserving SQL-derived data source.

Acceptance: Nonvisual user can inspect every displayed historical point and week value with date/unit, not only latest/generic summary.

Files: pwa/src/components/charts/E1rmChart.tsx, pwa/src/components/charts/VolumeChart.tsx, pwa/src/screens/History.tsx.

### PLATFORM-SENTRY-CONTEXT

Operation context is not attached to reportError Sentry exception

Status: `open`. Aliases: A-146.

Evidence: pwa/src/lib/errors.ts:331 reportError receives context; :337 console prefix includes it; :339 captureException(err) has no context tags/extra; :344 local recent buffer includes context.

Tests: errors.test.ts 12 PASS diagnostics/report queue behavior; no captured-exception operation context regression.

Next action: Attach context to exception capture and assert remote payload fields with mocked Sentry.

Acceptance: Identical raw errors from save check-in/load plan are distinguishable in Sentry by operation context, with privacy-safe attached values.

Files: pwa/src/lib/errors.ts, pwa/src/lib/errors.test.ts.

### PLATFORM-BUG-REPORT-DISCLOSURE

Diagnostic privacy copy still understates workout identifiers and free-text errors

Status: `open`. Aliases: A-153.

Evidence: pwa/src/components/ReportBugSheet.tsx:135 Nothing you have written or logged is in here; pwa/src/lib/errors.ts:203 session label/id and :216 last sync error; :231 user UUID and :232 recent error strings enter shown/sent diagnostics; routeLabel also includes plan UUID.

Tests: ReportBugSheet tests 2 PASS labels; errors.test.ts 12 PASS exact displayed diagnostics/payload mapping, does not prove disclosure accuracy.

Next action: Use concrete truthful diagnostic disclosure while preserving shown-payload parity; assess identifiers/error-text inclusion policy.

Acceptance: Before report submit, copy accurately describes included workout/account identifiers and error messages; transmitted diagnostics equal displayed approved rows.

Files: pwa/src/components/ReportBugSheet.tsx, pwa/src/lib/errors.ts, pwa/src/lib/errors.test.ts.

### UI-RATING-BEFORE-COMMIT

Rating/skip card still disappears before durable write completes

Status: `open`. Aliases: A-181.

Evidence: pwa/src/components/RateSessionCard.tsx:77 setRow(null) before awaited/void rateSession; :87 removes before cacheSet skip; catches report only without restoring row; pwa/src/lib/data.ts rateSession uses outbox enqueue.

Tests: RateSessionCard.test.tsx 9 PASS current success/hide-on-tap; lacks enqueue/cache failure restoration; follow-up total3files/23testsPASS.

Next action: Retain/restore actionable card on pre-commit failure, distinguish post-commit best-effort counts already fixed.

Acceptance: Reject rating enqueue or skip cache save before durable commit: card remains/reappears with safe retry, no duplicate rating on successful commit.

Files: pwa/src/components/RateSessionCard.tsx, pwa/src/lib/data.ts, pwa/src/components/RateSessionCard.test.tsx.


Follow-up final test readback: Today A-13 focused regression1PASS,23unrelated skipped. Combined repository checks29files/445testsPASS; eight temporary defect assertions separately pass. All65records and referenced paths validated.
