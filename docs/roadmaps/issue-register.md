# Current issue register

Branch: `fix/feedback-remediation`. Reconciled 2026-10-03 against product source `c3df56e` and equivalent fetched base `260fc91`.

Start here before reopening old audits or writing a new bug fix. [Implementation plan](../superpowers/plans/2026-10-03-feedback-remediation.md) owns execution; [JSON](issue-register.json) owns canonical status/evidence/history; [source index](../audits/2026-10-03-issue-source-index.csv) maps all 506 historical/feedback records. Historical finding labels remain dated evidence, not current truth.

225 consequences are completed in code, 0 are current open defects, 17 need reproduction/operating proof, 19 need a choice, and 7 retain an explicit later gate. Counts split partial findings and do not imply every open item was reproduced in the app.

## Open owner decision: this register's role (ST-186)

As of 2026-12-08 this register holds the 268 consequences reconciled on 2026-10-03 and none of the December work. That work lives in Linear (team ST) and [the 2026-12-08 audit](../audits/2026-12-08-full-audit.md). `AGENTS.md` "Before you start" still sends bug and audit work here first and says the register is updated in the change that closes the Linear issue. On 2026-12-08 (ST-186, #96) the stale file references to `pwa/src/lib/coachContext.ts`, its trends test and `endurance-sync/providers.ts` were re-pointed at the current code, each with a `status_history` entry and no state change, so `node scripts/validate-issue-register.mjs` passes again. On 2026-12-09 a sweep recorded fixes merged since: BE-074 and BE-075 (Garmin A-75 and A-76, PR #163) moved from `deferred` to `completed_code`, and BE-091 (PR #171, #159) gained its restored TRENDS tests but stays `needs_reproduction`. Also on 2026-12-09, BE-037 (ST-37: the MCP timezone cache is per request, so a changed zone is used by the next request) and BE-043 (ST-38: `submit_feedback` takes a per-owner `operation_id`) moved from `deferred` to `completed_code` in the change that closed them ([spec](../superpowers/plans/2026-12-09-mcp-tz-cache-and-feedback-idempotency.md)). Also on 2026-12-09, BE-076 to BE-079 (ST-43 to ST-46: Garmin stage deadlines and a pooled sweep, checked bookkeeping with a `partial` outcome, known routes and bounded bodies, a refused out-of-range `since` and one server run per athlete) moved from `deferred` to `completed_code` in the change that closed them ([spec](../superpowers/plans/2026-12-09-endurance-sync-hardening.md)). Nothing else here was brought up to date.

**Question for the owner:** should this register stay the evidence record for all bug and audit work and take in the December findings, or freeze at its 268 October consequences with Linear as the record for everything found since?

1. **Extend.** Add a canonical item for each December finding (audit id, Linear id, evidence, acceptance, plan anchor) and keep the rule for all work.
   - `AGENTS.md` "Before you start" and `docs/rules/process.md` "Before you start" stay as they are.
   - Add `node scripts/validate-issue-register.mjs` to `.github/workflows/ci.yml`. It runs nowhere today, which is how #96 went unnoticed. The source index CSV gains the December sources and the remediation plan gains their anchors.
   - Convention: every Linear issue that closes a finding also updates its register item, in the same PR.
   - Cost: two hand-kept records of every finding.
2. **Freeze for new work (recommended).** The register keeps its 268 October consequences and the acceptance record for the 212 completed ones (ST-3 to ST-6, `scripts/acceptance/`). Linear is the record for anything found after 2026-10-03.
   - `AGENTS.md` "Before you start" becomes: bug and audit work starts in Linear and the latest `docs/audits/` report, and a finding from before 2026-10-04 reopens its canonical ID here. `docs/rules/process.md` "Before you start", `docs/README.md` (bug status row) and the release-ledger header say the same. `AGENTS.md` has about 130 words left under the 3,600 budget that `scripts/check-invariants.mjs` enforces.
   - `scripts/validate-issue-register.mjs` stays as it is and goes into CI, so a later file move that strands a reference fails the PR that moves it. `scripts/check-invariants.mjs` is unchanged.
   - Convention: "close the Linear issue and update the register" applies only to issues that carry a register ID (the remediation and acceptance issues).
   - When the 212 acceptance is done, or the PWA it tests is retired, move to option 3.
3. **Retire now.** Move the register, its JSON, the source index, the remediation plan and `scripts/validate-issue-register.mjs` to `docs/superpowers/archive/`. Linear holds everything.
   - `AGENTS.md`, `docs/rules/process.md`, `docs/README.md` and the release-ledger header lose their pointers in the same change. `scripts/check-invariants.mjs` fails while `AGENTS.md` still names a moved path.
   - `scripts/acceptance/` (`record.mjs`, `manifest.mjs`, `checklist.mjs`, `registerAcceptance.mjs`) reads the register, so the 212 pending acceptance results need a new home first.
   - Convention: dropped.

**Recommendation: option 2.** Linear already holds the December work, with evidence in PRs and the 2026-12-08 audit. A second hand-kept copy drifted within two months (#96). Two things only the register has: the map from 506 historical reports to 268 consequences, and the acceptance record for the 212 fixes still waiting on phone acceptance. Option 2 keeps both until that acceptance is done.

Whichever option is chosen: the register has no state for a consequence whose code path was retired rather than fixed. BE-071 and BE-080 (the intervals.icu and Strava adapters, removed by `5133b38`) keep their old states with a note. A `retired` state would change `validate-issue-register.mjs`'s count sentence and the remediation plan's count table.

## Completion contract

`completed_code` means the exact cited implementation exists. It does not mean every report with a shared alias is resolved or the installed phone accepted it. `open` requires a failing regression before patching; `needs_reproduction` forbids speculative code; `decision` keeps product behavior explicit; `deferred` keeps a missing feature visible with its existing activation gate.

For a new report, search its UUID/title/aliases here first, compare its build to the verified revision, then add evidence to that item. Reopen the same ID if current behavior contradicts completion. Rescan only the affected current paths and acceptance boundary. A source with multiple consequences remains partially open until all required consequences are accepted.

The last pass inspected production Train/Record read-only and a local mocked Version D workout. Warmup return, misleading done-card correction quote and short-height overlap reproduced in the browser; final-second-member rest is also witnessed in today's stored session. A submitted correction loss on today's phone remains unproven. The detailed [evidence report](../audits/2026-10-03-remediation-evidence.md) states the limits and test failure.

## Canonical inventory

Checked boxes below mean implementation complete, not live/human acceptance. Each unresolved row links to one task. The JSON contains exact files, source/test witnesses, acceptance, status history and reopening condition.

| Implementation | ID | Consequence | State | Plan |
| --- | --- | --- | --- | --- |
| [x] | SS-WARMUP | Already warm returns to warmup after logging | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-warmup) |
| [x] | SS-FINAL-REST | Final paired/circuit member counts round work as rest | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-final-rest) |
| [x] | SS-SAVED-QUOTE | Done superset card shows next draft after saved correction | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-saved-quote) |
| [x] | SS-ACTIVE-NAME | Rest dock names A1 but not the next exercise | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-active-name) |
| [x] | SS-SHORT-LAYOUT | Rest region collapses under dock in landscape | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-short-layout) |
| [ ] | SS-ICONS | Header settings/report icon style mismatch | decision | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-icons) |
| [ ] | SS-CORRECTION-INCIDENT | Today reported lost corrections lack intended values | needs_reproduction | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-correction-incident) |
| [x] | SS-INTEGRITY | Latest-set actions and durable correction ordering | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-integrity) |
| [x] | SS-TIMED | Timed-set admission and correction retain duration | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-timed) |
| [x] | SS-FAILED-READ | Failed uncached bootstrap disables LOG | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-failed-read) |
| [x] | SS-CIRCUIT | Circuits rest only after unfinished members complete | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-circuit) |
| [x] | SS-FINISH-DRAFT | Finish warns before staged-set draft is discarded | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-finish-draft) |
| [x] | SS-NOTE-FRESHNESS | Fresh server note beats acknowledged cached text | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-note-freshness) |
| [x] | SS-BODYWEIGHT | Finish bodyweight preserves typed provenance | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-bodyweight) |
| [x] | SS-FINISH-IDEMPOTENCY | Finish retry allocates new skip UUIDs | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-finish-idempotency) |
| [x] | SS-WAKELOCK-RACE | Wake lock pending requests can overwrite sentinels | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-wakelock-race) |
| [x] | SS-NOTES-MOUNT | Local note wins forever after edit during same mount | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-notes-mount) |
| [x] | SS-SESSION-PAGINATION | Session set read has implicit PostgREST row cap | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-session-pagination) |
| [x] | SS-TEST-ISOLATION | End offline-once test fails only in combined run | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-test-isolation) |
| [x] | SS-NODE-PIN | Documented Node22 test runtime is not pinned | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-node-pin) |
| [x] | SS-TERMINAL-LOCK | End and discard share one synchronous action lock | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-terminal-lock) |
| [x] | SS-EXTRA-ADMISSION | Added exercise has no durable save guard | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-extra-admission) |
| [x] | SS-PENDING-VOID-RECOVERY | Session recovery ignores durable queued void IDs | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-pending-void-recovery) |
| [x] | SS-REST-SILENT | Background rest-alert errors cannot interrupt set logging | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-rest-silent) |
| [x] | SS-REST-DISABLE | Rest mirror clears when auto-rest is disabled | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-rest-disable) |
| [x] | SS-START-DURABLE | Session pointer follows durable session admission | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-start-durable) |
| [x] | SS-SKIPS-CAPTURE | Finished session preserves skipped entry context | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-skips-capture) |
| [x] | SS-LOAD-DISPLAY | Load units, authored precision and plate defaults have implementations | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-load-display) |
| [x] | SS-EXTRA-SET | Completed exercise offers intentional extra set or advance | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-extra-set) |
| [x] | SS-FOCUS-CUES | Focus has one header and reachable coach cues | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-focus-cues) |
| [ ] | SS-SUBSTITUTION-CREDIT | Substitution links actual movement to planned slot | decision | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-substitution-credit) |
| [ ] | SS-MOBILE-EXIT | Session exit touch-target report needs current-phone check | needs_reproduction | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-mobile-exit) |
| [ ] | SS-NATIVE-TIMER | Dynamic Island and native timer surfaces need feasibility | decision | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-native-timer) |
| [x] | FEEDBACK-INTAKE-TEST | Feedback delivery test reached live table | completed_code | [session](../superpowers/plans/2026-10-03-feedback-session.md#feedback-intake-test) |
| [ ] | SS-NEW-WRITE-ACCEPTANCE | Fault-handling code exists; newwrite incident acceptance unproven | needs_reproduction | [session](../superpowers/plans/2026-10-03-feedback-session.md#ss-new-write-acceptance) |
| [x] | PLATFORM-AUTH-OFFLINE | Offline expired-token startup preserves local identity and cache | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-auth-offline) |
| [x] | PLATFORM-ANON-EMPTY | Do not overwrite good cache with anonymous empty response | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-anon-empty) |
| [x] | PLATFORM-CACHE-EPOCH | Late reads cannot repopulate invalidated cache within one context | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-cache-epoch) |
| [x] | PLATFORM-CACHE-CLAIM | Cache ownership claims serialize before shell mount | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-cache-claim) |
| [x] | PLATFORM-IDB-RECOVERY | Recover rejected and terminated IndexedDB opens | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-idb-recovery) |
| [x] | PLATFORM-POISON-4XX | Deterministic request refusal no longer blocks later writes | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-poison-4xx) |
| [ ] | PLATFORM-PROXY-4XX | Bare proxy/captive-portal 403/404 may be falsely permanent | needs_reproduction | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-proxy-4xx) |
| [x] | PLATFORM-FLUSH-COALESCE | Every flush call adds another full serial run | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-flush-coalesce) |
| [x] | PLATFORM-MULTI-FLUSH-RESURRECT | A failing concurrent flusher resurrects an acknowledged row | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-multi-flush-resurrect) |
| [ ] | PLATFORM-OWNERLESS-RECOVERY | Unknown-owner rows are intentionally held, without automatic reassignment | decision | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-ownerless-recovery) |
| [x] | PLATFORM-EXPORT-SEMANTICS | Export preserves captured set semantics and additional training tables | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-export-semantics) |
| [ ] | PLATFORM-ARCHIVE-CONTRACT | Server record export and separate queue export are different archives | decision | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-archive-contract) |
| [x] | PLATFORM-SETTINGS-CROSS-TAB | Stale settings snapshot overwrites another tab changes | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-settings-cross-tab) |
| [x] | PLATFORM-GETSESSION-REJECT | Rejected initial auth lookup resolves instead of infinite splash | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-getsession-reject) |
| [ ] | PLATFORM-SW-STALE-POINTER | Stale active-session pointer can safely delay update | decision | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-sw-stale-pointer) |
| [x] | PLATFORM-NEW-UNKNOWN-OWNER | New unknown-owner writes are held instead of sent as next account | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-new-unknown-owner) |
| [x] | PLATFORM-SW-ACTIVE-DRAFT | Service-worker activation waits until workout closes | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-sw-active-draft) |
| [x] | PLATFORM-AUTH-BOOT-ORDER | Delayed boot answer can overwrite a newer auth event | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-auth-boot-order) |
| [x] | PLATFORM-PERSISTED-PROJECT | Persisted identity fallback accepts first matching project key | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-persisted-project) |
| [x] | PLATFORM-HELD-PRIVACY | Held queue payload is redacted in sheet and export | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-held-privacy) |
| [x] | PLATFORM-FOREIGN-DEAD-PRIVACY | Foreign failed queue rows are exposed as ordinary dead entries | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-foreign-dead-privacy) |
| [x] | PLATFORM-SESSION-ZERO-UPDATE | Session update requires matching returned server row | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-session-zero-update) |
| [x] | PLATFORM-CACHE-POST-FETCH | Cache write failure can replace successful response with stale data | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-cache-post-fetch) |
| [x] | PLATFORM-SESSION-STALE-FALLBACK | Session set fallback still omits stale/error metadata | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-session-stale-fallback) |
| [x] | PLATFORM-ENQUEUE-POST-COMMIT | Committed enqueue cannot reject from count refresh failure | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-enqueue-post-commit) |
| [x] | PLATFORM-RECONCILE-DISCARD | Reconciliation cannot discard a now-completed session | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-reconcile-discard) |
| [x] | PLATFORM-OUTBOX-BACKOFF | Foreground transient failures receive bounded retry schedule | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-outbox-backoff) |
| [x] | PLATFORM-CONSENT-START | Consent route still triggers global outbox startup | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-consent-start) |
| [x] | PLATFORM-BODYWEIGHT-CACHE-COMMIT | Durable weigh-in can still look rejected if cache patch fails | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-bodyweight-cache-commit) |
| [x] | RECORD-BODYWEIGHT-CORRECTION | Standalone weigh-ins still have no edit/remove UI | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#record-bodyweight-correction) |
| [x] | RECORD-LOG-DISCARD-FILL | Pending discards consume limited session-log slots | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#record-log-discard-fill) |
| [x] | RECORD-LOG-SET-COUNT | Session counts silently cap large results | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#record-log-set-count) |
| [x] | RECORD-CHECKIN-GRID | Queued check-ins appear in details but not energy grid | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#record-checkin-grid) |
| [ ] | HEALTH-PROMPT-PRODUCT | Subjective prompt arm/respond flow has no production caller | deferred | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#health-prompt-product) |
| [x] | HEALTH-CHECKIN-MEMORY-RETRY | Check-in memory ignores HTTP failure and has no durable retry | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#health-checkin-memory-retry) |
| [x] | UI-TOAST-ANNOUNCEMENTS | Toasts now expose status and alert roles | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-toast-announcements) |
| [x] | UI-ROUTE-FOCUS | Route title and focus policy still absent | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-route-focus) |
| [x] | UI-GLOBAL-MODAL-ROUTE | Browser navigation keeps global sheet over changed route | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-global-modal-route) |
| [x] | UI-UNKNOWN-ROUTE | Unknown URL silently renders Train | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-unknown-route) |
| [x] | UI-SUBPATH-ICONS | Build output honors configured base for icon links | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-subpath-icons) |
| [x] | PLATFORM-SETTINGS-PERSIST-RESULT | Settings success result does not mean durable storage | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-settings-persist-result) |
| [x] | RECORD-UNSENT-SETS | Record includes unsynced sets with phone provenance | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#record-unsent-sets) |
| [x] | RECORD-UNSENT-NOTES | Queued set notes still not merged into Record note reads | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#record-unsent-notes) |
| [x] | RECORD-CACHE-SCOPE | History cache keys omit represented session/set IDs | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#record-cache-scope) |
| [x] | PLATFORM-SIGNOUT-ERROR | Resolved sign-out errors still look successful | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-signout-error) |
| [x] | HEALTH-REDESIGN-SUPERSEDES-READINESS | Old daily-readiness bugs no longer describe current capture UI | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#health-redesign-supersedes-readiness) |
| [x] | HEALTH-CHECKIN-SUBMIT | Ordinary duplicate check-in submit is guarded during save | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#health-checkin-submit) |
| [x] | HEALTH-CHECKIN-NOTE-LIMIT | Current check-in note UI bounds length before queue | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#health-checkin-note-limit) |
| [ ] | HEALTH-INJURY-SCOPE | Current pain episodes are usable, full weekly/next-morning product remains deferred | deferred | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#health-injury-scope) |
| [x] | PLATFORM-CALENDAR-WAKE | Device local day refreshes on midnight, wake and reconnect | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-calendar-wake) |
| [x] | UI-READ-ORDER | Older Today and Record reads are guarded from replacing newer state | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-read-order) |
| [ ] | PLATFORM-BUNDLE-BUDGET | Current initial bundle remains large; user latency effect unmeasured | needs_reproduction | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-bundle-budget) |
| [ ] | PLATFORM-INTEGRATION-COVERAGE | Browser E2E now exists; broader managed failure acceptance remains unverified | needs_reproduction | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-integration-coverage) |
| [x] | DOCS-CURRENT-CONTRACT-DRIFT | OAuth docs improved but authoritative architecture still claims single-user | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#docs-current-contract-drift) |
| [x] | PLATFORM-CONSENT-DISCLOSURE | Consent copy still omits confirmed-program deletion and exercise mutation | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-consent-disclosure) |
| [x] | PLATFORM-SESSION-CACHE-RETENTION | Manual and automatic close still leave some session-scoped cache records | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-session-cache-retention) |
| [x] | UI-NOTIFICATION-PERMISSION | Settings can retain old permission value after outside browser change | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-notification-permission) |
| [x] | UI-UNIVERSAL-INJURY-CHIP | Session note suggestions still include literal Left shoulder | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-universal-injury-chip) |
| [x] | PLATFORM-CROSS-DEVICE-NOTE-TELEMETRY | Failed cross-device set-note fetch is still swallowed | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-cross-device-note-telemetry) |
| [x] | UI-PRIMARY-FIELD-LABELS | Originally cited report, End, Plan and Coach fields now have accessible names | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-primary-field-labels) |
| [x] | UI-NUMBERPAD-DISABLED-DECIMAL | Unavailable decimal key remains only cosmetically disabled | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-numberpad-disabled-decimal) |
| [x] | UI-CHART-NONVISUAL-DATA | Historical chart points still have no accessible data equivalent | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-chart-nonvisual-data) |
| [x] | PLATFORM-SENTRY-CONTEXT | Operation context is not attached to reportError Sentry exception | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-sentry-context) |
| [x] | PLATFORM-BUG-REPORT-DISCLOSURE | Diagnostic privacy copy still understates workout identifiers and free-text errors | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#platform-bug-report-disclosure) |
| [x] | UI-RATING-BEFORE-COMMIT | Rating/skip card still disappears before durable write completes | completed_code | [platform](../superpowers/plans/2026-10-03-feedback-platform.md#ui-rating-before-commit) |
| [x] | PL-COPY-FIELDS | Day and template copies preserve prescription meaning | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-copy-fields) |
| [x] | PL-TEMPLATE-FIRST | First template use creates only its intended dated day | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-template-first) |
| [ ] | PL-TEMPLATE-WARMUP | Template warmup scaling has conflicting documentation | decision | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-template-warmup) |
| [x] | PL-TM-CLOSE | Training-max sheet closes without a page reload | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-tm-close) |
| [x] | PL-COACH-RETRY | Retry removes the failed question before refilling it | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-coach-retry) |
| [x] | PL-COACH-RECOVERY | Pending coach answers remain recoverable | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-coach-recovery) |
| [x] | PL-COACH-SPEND-DAY | Coach spend today compares UTC to user-local SQL dates | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-coach-spend-day) |
| [x] | PL-ALL-PROGRAMS | Confirmed dated programs remain reachable | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-all-programs) |
| [x] | PL-HISTORY-CACHE | History cached reads report server refusals | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-history-cache) |
| [x] | PL-HISTORY-FAIL | Expanded and detail history failures show unavailable | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-history-fail) |
| [x] | PL-CREATE-ATOMIC | Day/template creators can leave empty parents and race indexes | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-create-atomic) |
| [x] | PL-MARKDOWN-DELIMITERS | Coach markdown strips markers inside identifiers and arithmetic | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-markdown-delimiters) |
| [x] | PL-LOGIN-PASTE | Pasted six-digit OTP tolerates internal whitespace | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-login-paste) |
| [x] | PL-CHECKIN-CLOSED | Same-sheet pain can attach to an episode just cleared | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-checkin-closed) |
| [x] | PL-ROUTE-RACE | Plan route changes reject late rows from another day | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-route-race) |
| [x] | PL-SECTION-ATOMIC | Plan section and order mutations share a transaction | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-section-atomic) |
| [x] | PL-COACH-INVALIDATION | Coach TM and goal writes leave mounted PWA reads stale | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-coach-invalidation) |
| [x] | PL-EXERCISE-EQUIPMENT | Custom exercise defaults to consequential dumbbell semantics | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-exercise-equipment) |
| [x] | PL-EXIT-ROUTE | Plan completion switches Program users to Train and leaves editor in Back | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-exit-route) |
| [x] | UI-PLAN-DRAFT | Done planning saves the open prescription draft | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-plan-draft) |
| [x] | UI-TRAIN-DATE | Train day links preserve selected Program date | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-train-date) |
| [x] | UI-PLAN-LOCK | Referenced days explain permanent structure lock before typing | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-plan-lock) |
| [x] | UI-RECORD-E1RM | Recent lift quotes identify estimated 1RM | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-record-e1rm) |
| [x] | UI-STEPPER-VALUE | Stepper accessible descriptions include current value | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-stepper-value) |
| [x] | UI-FIELD-LABELS | Audited form fields have accessible labels | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-field-labels) |
| [x] | UI-PROGRAM-PAST | Program distinguishes earlier work and past missed counts | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-program-past) |
| [x] | UI-EXERCISE-COUNT | Plan counts movement names rather than ramp rows or groups | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-exercise-count) |
| [x] | UI-REPORT-COPY | Report no longer claims fixed header controls are draggable | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-report-copy) |
| [x] | UI-NESTED-SHEETS | Only top nested sheet is exposed to assistive technology | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-nested-sheets) |
| [x] | UI-LIBRARY-QUERY | Full library receives Record search query | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-library-query) |
| [x] | UI-VOLUME-WEEK | Volume label matches its actual calendar bucket | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-volume-week) |
| [x] | UI-ALTERNATE-TRACKING | Record shows timed/done actuals as seconds/completion | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-alternate-tracking) |
| [x] | UI-DISCARD-RECEIPT | Refused discards show refusal instead of success | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#ui-discard-receipt) |
| [ ] | FB-FUTURE-START | Upcoming workout start is explicitly supported against user feedback | decision | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#fb-future-start) |
| [x] | FB-NOTES | Set notes and previous-set notes are implemented | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#fb-notes) |
| [x] | FB-HOWTO | Focus how-to display and owned custom-exercise instructions editing exist | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#fb-howto) |
| [ ] | FB-HOWTO-MAINTENANCE | Periodic custom how-to content updates need policy and ownership | decision | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#fb-howto-maintenance) |
| [x] | FB-DONE-SUMMARY | Completed day has visible state and session statistics | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#fb-done-summary) |
| [ ] | FB-BODYWEIGHT-ENERGY | Bodyweight trend plus energy/body-feeling comparison is only partial | decision | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#fb-bodyweight-energy) |
| [x] | PL-CHECKIN-CAPTURE | Check-in redesign and personal review are implemented | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-checkin-capture) |
| [x] | PL-FAILED-READ | Plan failed reads remain indefinitely loading | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-failed-read) |
| [x] | PL-HISTORY-SELECTION | Historical empty selected-exercise finding changed with Record redesign | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-history-selection) |
| [ ] | PL-OPEN-ACTUALS | Recorded actual-set analytics and completed-session counts use different facts | decision | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#pl-open-actuals) |
| [x] | FB-RESCHEDULE-BULK | Existing-day reschedule and homogeneous prescription defaults exist | completed_code | [planning](../superpowers/plans/2026-10-03-feedback-planning.md#fb-reschedule-bulk) |
| [x] | BE-001 | Account cascade preserves ordinary logged-history guard | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-001) |
| [x] | BE-002 | Training-max correction permission and historical refusal | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-002) |
| [x] | BE-003 | Encryption-key and coach-reservation execution grants | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-003) |
| [x] | BE-004 | Owner-timezone and alternate-tracking SQL semantics | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-004) |
| [x] | BE-005 | Composite SET NULL still clears required owner ID | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-005) |
| [x] | BE-006 | Remaining cross-owner parent links | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-006) |
| [x] | BE-007 | NaN still accepted in goals and activities | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-007) |
| [x] | BE-008 | Custom exercise creation has a two-request ownership gap | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-008) |
| [x] | BE-009 | SELECT parser and MCP health-column fix | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-009) |
| [ ] | BE-010 | Expand constraint-driven DB verification | deferred | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-010) |
| [x] | BE-011 | Public MCP request body has no streamed limit | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-011) |
| [ ] | BE-012 | OAuth resource and permission binding missing locally | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-012) |
| [x] | BE-013 | Tunnel child stderr is never drained | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-013) |
| [x] | BE-014 | Relay disconnect does not cancel upstream request | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-014) |
| [x] | BE-015 | MCP early-route request telemetry absent | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-015) |
| [ ] | BE-016 | Tunnel runtime credentials travel in child environments | decision | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-016) |
| [x] | BE-017 | Atomic planned-day replacement and preserved structure | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-017) |
| [x] | BE-018 | Concurrent phase/same-name program creation still races | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-018) |
| [x] | BE-019 | Atomic training-plan replacement | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-019) |
| [ ] | BE-020 | Permanent bearer approval flag is an authority decision | decision | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-020) |
| [x] | BE-021 | Shared-exercise actor attribution | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-021) |
| [x] | BE-022 | Shared exercise edit policy still permits any permanent account | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-022) |
| [x] | BE-023 | Whitespace and write-field bounds remain incomplete | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-023) |
| [x] | BE-024 | Plan read pagination fixed; nested write size unbounded | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-024) |
| [x] | BE-025 | Activation and repeat annotations remain understated | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-025) |
| [x] | BE-026 | MCP note/history ID chunking | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-026) |
| [x] | BE-027 | Recent sessions cap preserves newest sets | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-027) |
| [x] | BE-028 | Candidate ranking and last nonempty session | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-028) |
| [x] | BE-029 | Complete paged long-program reads | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-029) |
| [x] | BE-030 | Legacy total-load input is intentional | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-030) |
| [x] | BE-031 | Trained-history lookup still has finite recent window | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-031) |
| [x] | BE-032 | Last-time bounded probing can falsely fall back | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-032) |
| [x] | BE-033 | Exercise ID collision disclosure and non-Latin slug fix | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-033) |
| [x] | BE-034 | Local-date bodyweight bounds | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-034) |
| [x] | BE-035 | Similar-day candidates still cap and rank untrained clones first | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-035) |
| [x] | BE-036 | Ephemeral coach destructive/shared-row guards | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-036) |
| [x] | BE-037 | MCP timezone cache lifetime staleness | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-037) |
| [x] | BE-038 | Volume history silently caps at 1000 rows | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-038) |
| [x] | BE-039 | Standing-memory growth/read response unbounded | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-039) |
| [x] | BE-040 | Feedback text size unbounded | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-040) |
| [x] | BE-041 | MCP feedback provenance hardcoded Claude | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-041) |
| [x] | BE-042 | Observation resolution links and terminal state unguarded | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-042) |
| [x] | BE-043 | Feedback retry lacks client idempotency | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-043) |
| [ ] | BE-044 | Coach retention and privacy-mode history | decision | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-044) |
| [x] | BE-045 | Coach recovered answer patches matching turn | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-045) |
| [x] | BE-046 | Stop makes partial answer no longer recoverable in UI | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-046) |
| [x] | BE-047 | Clean stream EOF leaves coach busy | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-047) |
| [x] | BE-048 | Failed generation usage estimate and daily cap | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-048) |
| [x] | BE-049 | Check-in extraction quota has no atomic reservation | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-049) |
| [x] | BE-050 | Extraction claim timestamp strands worker-death sources | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-050) |
| [x] | BE-051 | Mint failure and prior-read error are still unhandled state boundaries | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-051) |
| [x] | BE-052 | Standing-memory failure represented as no facts | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-052) |
| [x] | BE-053 | Coach retry requires reattachment after reload | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-053) |
| [x] | BE-054 | Coach status/error accessibility semantics absent | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-054) |
| [x] | BE-055 | Coach positive tool allowlist | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-055) |
| [x] | BE-056 | Eval transcript user ID interpolated into SQL | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-056) |
| [x] | BE-057 | Stored coach context replay removed | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-057) |
| [x] | BE-058 | Stored conversation has no token budget | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-058) |
| [x] | BE-059 | Coach disabled-tool header still stale | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-059) |
| [x] | BE-060 | Push SSRF endpoint allowlist | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-060) |
| [x] | BE-061 | Push subscription fanout remains unbounded | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-061) |
| [x] | BE-062 | Rest alert failure has no retry | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-062) |
| [x] | BE-063 | Alert sweep gateway and sent-at fixes | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-063) |
| [ ] | BE-064 | Scheduled sweep delivery and monitoring remain unproven | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-064) |
| [x] | BE-065 | Sweep isolates throwing row but concurrent sends still race | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-065) |
| [x] | BE-066 | Concurrent arm/schedule cancel each other | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-066) |
| [x] | BE-068 | Expired subscription revoke errors ignored | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-068) |
| [x] | BE-069 | Push follows redirect after allowlist | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-069) |
| [ ] | BE-070 | Lockscreen alert exercise privacy | decision | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-070) |
| [x] | BE-071 | Intervals timestamp normalization | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-071) |
| [x] | BE-072 | Provider correction refresh preserves owner name | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-072) |
| [x] | BE-073 | Provider-specific checkpoint and error handling | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-073) |
| [x] | BE-074 | Provider pagination still stops after first 200 | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-074) |
| [x] | BE-075 | Successful malformed provider body becomes empty sync | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-075) |
| [x] | BE-076 | Provider reads no deadline and serial | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-076) |
| [x] | BE-077 | Endurance credential bookkeeping still swallows errors | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-077) |
| [x] | BE-078 | Endurance request size/malformed JSON/default routes | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-078) |
| [x] | BE-079 | Endurance backfill window and request frequency unbounded | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-079) |
| [ ] | BE-080 | Strava credential expiry lacks refresh flow | deferred | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-080) |
| [ ] | BE-081 | Phase 5 connection, schedule, sync URL and failure visibility | deferred | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-081) |
| [x] | BE-082 | At-rest endurance encryption is implemented | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-082) |
| [ ] | BE-083 | Deploy still does not require backend CI | decision | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-083) |
| [x] | BE-084 | Served PWA SHA comparison is implemented | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-084) |
| [x] | BE-085 | OAuth README contradiction corrected | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-085) |
| [x] | BE-086 | Malformed relay target still outside catch | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-086) |
| [x] | BE-087 | Workflow action/CLI and permissions hygiene | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-087) |
| [x] | BE-088 | Build version/time metadata still misleading | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-088) |
| [x] | BE-089 | CI dependency freeze and eval-suite coverage gaps | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-089) |
| [x] | BE-090 | Chat quota/allowlist and missing backend config fail closed | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-090) |
| [ ] | BE-091 | Bodyweight and energy trend context exists; body-image acceptance partial | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-091) |
| [x] | BE-092 | Planned versus performed diff and prescription rest exist | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-092) |
| [x] | BE-094 | Standing memory supports owned editing and deletion | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-094) |
| [x] | BE-095 | Session and set notes now feed memory extraction | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-095) |
| [ ] | BE-096 | Block review, role/fatigue/progression/objective proposals | deferred | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-096) |
| [ ] | BE-097 | Protected coach plan and cross-modality/endurance dashboard | deferred | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-097) |
| [x] | BE-098 | Invalid user timezone still reaches SQL | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-098) |
| [ ] | BE-099 | Phase overlap trigger races on direct owner writes | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-099) |
| [x] | BE-100 | coach_enabled anonymous execution grant residue | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-100) |
| [x] | BE-101 | PWA-only release retries pending schema migration | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-101) |
| [x] | BE-102 | Browser build rejects privileged Supabase key | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-102) |
| [x] | BE-103 | Prescription history remains locked after every session reference | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-103) |
| [x] | BE-104 | Late offline sets restore discarded empty sessions | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-104) |
| [x] | BE-105 | Seed input remains mutable and required by CI | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-105) |
| [x] | BE-106 | Test dependency vulnerability claim requires fresh advisory check | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-106) |
| [ ] | BE-107 | Cross-source activity duplicate detection is not serialized | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-107) |
| [x] | BE-108 | Direct client can forge exercise editor audit stamp | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-108) |
| [ ] | BE-109 | Push and prompt retention needs product policy | decision | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-109) |
| [x] | BE-110 | Deployment and login documentation still inconsistent | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-110) |
| [x] | BE-111 | Extraction fact insert and processed stamp remain separate commits | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-111) |
| [ ] | BE-112 | Set ordinal uniqueness conflicts with append-only corrections | decision | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-112) |
| [ ] | BE-113 | Activity measurement cross-field consistency | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-113) |
| [ ] | BE-114 | Referral timestamp chronology | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-114) |
| [x] | BE-115 | Unused dated day conversion into a template | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-115) |
| [x] | BE-116 | PWA last-actual scan caps and timestamp boundary | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-116) |
| [x] | BE-117 | Coach JSON size guard trusts declared Content-Length | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-117) |
| [ ] | BE-118 | Set-note recency and input bounds need current path check | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-118) |
| [x] | BE-119 | Sentry operation context is still dropped | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-119) |
| [ ] | BE-120 | Bug-report diagnostics disclosure needs acceptance | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-120) |
| [ ] | BE-121 | Simultaneous open sessions lack database exclusion | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-121) |
| [x] | BE-122 | Notification destination and badge count remain incomplete | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-122) |
| [ ] | BE-123 | Session terminal lifecycle residual direct writes | decision | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-123) |
| [ ] | BE-124 | Confirmed strategy history and phase parent-date enforcement | needs_reproduction | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-124) |
| [x] | BE-125 | Push OFF can conceal server revocation failure | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#be-125) |
| [x] | COACH-STREAM-OWNER | Buffered stopped stream can patch a following turn | completed_code | [backend](../superpowers/plans/2026-10-03-feedback-backend.md#coach-stream-owner) |

## Acceptance

<!-- acceptance:start (generated by scripts/acceptance/record.mjs; do not hand-edit) -->

Live acceptance recorded against canonical IDs by the [acceptance kit](../acceptance/README.md). Counts cover `completed_code` items and anything with a recorded result; an item is accepted only when every channel it needs has passed.

Accepted 0, partial 0, failed 0, pending 225.

No results recorded yet.

<!-- acceptance:end -->

## Verification and maintenance

Run `node scripts/validate-issue-register.mjs` to check IDs, source mappings, evidence paths, plan anchors, completion markers and counts. After updating a canonical status/history, run it with `--refresh` to synchronize derived register markers, source-index statuses and count tables, then run the normal check. Add or tick the actual execution steps in the linked task separately. Paths under applied migrations are references, never edit instructions. Keep new test cases from temporary probes in the permanent task's named test file before fixing.

Existing live feedback resolution is a separate connected-app action. Close only after required acceptance and a concrete reviewed mapping of IDs; keep completed code recorded here even while live feedback remains unresolved.
