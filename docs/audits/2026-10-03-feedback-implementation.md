# Feedback remediation execution evidence

Branch: `fix/feedback-remediation`. Planning base: `72c26d0`. No deployment or production writes.

The canonical issue register records completed code separately from installed-phone and service acceptance. Reopen the same canonical ID when current evidence contradicts a delivered fix.

## Baseline

Fresh escalated fetch succeeded. Inventory's internal fetch lacked sandbox network access; its ref data follows the successful fetch. Reviewed existing project-identity work from `origin/cursor/phase-1-audit-assessment-a6ec` for selective reuse.

The PWA baseline passed 138 files and 1,948 tests under the initial Node 26 environment. Expected failure-path console reports were present. Actual Node 22.23.3 was then acquired in the npm tool cache for execution; this added no project dependency.

## SS-NODE-PIN

CI already selected Node 22. Added `.nvmrc`, declared `>=22 <23` in both Node packages and their lock metadata, changed CI to read the same version file, and documented `nvm install` / `nvm use` in README.

Ruling: a component test asserting config text would not exercise this contract. Verification uses an actual Node 22 runtime and the existing PWA test/build commands. No application storage guard is bypassed.

Actual Node22.23.3 verified; 17 config/deploy contract tests passed. PWA typecheck and production build passed under22. Luna independently approved the runtime diff. The first integrated run collected1969tests,1966passed and3warmup timing assertions failed while that task was being implemented. They remain tracked under SS-WARMUP; no global green was claimed. Remote CI remains pending an authorized push.

## Shared validation

Full PGlite replay passed; all568selected columns exist. Deno checks and MCP220, coach47, push14 and endurance9tests passed. Node infra36tests passed in sandbox; the6relay cases initially failed with loopback `listen EPERM`, then all6passed when run with approved loopback access. Release-ledger checker passed.

## SS-WAKELOCK-RACE

Deduplicates unresolved wake-lock requests and invalidates them on hide/cleanup. A stale returned sentinel is released; a new request is allowed for the current visible generation. A normal refusal never triggers a tight retry loop.

Actual Node22 RED was3new failures and9passes, duplicate request count and hidden-lock release assertions failed before the patch. GREEN passed all12hook tests. PWA typecheck and build passed. Independent Luna review approved. Installed iPhone lifecycle acceptance remains pending.

Implementation commits so far: `5389c1a` pins Node22. Each following change retains its own register history and pending acceptance.

## PLATFORM-PERSISTED-PROJECT

Reads only the configured project's auth key and validates issuer when a stored JWT supplies one. A throwing global storage getter is contained. The configured-key legacy-token policy remains identity-only; the unscoped old key is refused. This does not verify a signature or authorize a network request.

Reused only the relevant key derivation and storage-order cases from the existing cursor audit branch. Inspected the installed SDK default key derivation. The [Supabase JWT documentation](https://supabase.com/docs/guides/auth/jwts) describes the issuer claim; it is checked against this configured project's auth URL.

RED6identity regressions failed before patch. GREEN130tests passed. Review caught eager URL parsing before demo/env validation; two real import regressions then failed and passed after deferring parsing. The resulting7files/137tests passed, and scoped Luna re-review approved. PWA typecheck/build passed. Two-project/two-account and installed-phone acceptance remain pending.

## SS-WARMUP

Scope-aware skips survive working logs and do not mark the exercise skipped. Durable skip writes are serialized; entry-scoped rollback preserves later choices after a rejected save. Independent review caught the rollback race, then approved the fix.

Actual Node22 RED witnessed warmups returning after the first working log and a deferred-cache rollback race. GREEN119 focused tests; integrated183 tests and full PWA typecheck passed. Disposable browser VersionD at402x812 logged two100kgx5 working sets after Already warm and advanced to Farmers Walk instead of returning to warmups.

Pending: Installed-phone reload/suspend and actual service Finish skip receipts remain pending; mock browser service labels are not remote receipts.

## SS-FINAL-REST

A finished partner that is ahead still proves an intra-round gap; skipped or genuinely completed unequal tails remain ordinary rest. Round cards keep the final pair together. Independent Luna review approved.

Actual Node22 RED3 new helper regressions failed; GREEN34 helper tests. Equal final-pair screen regression records rest_seconds_actual null, unequal-tail existing regression retains numeric rest. Integrated183 tests and full PWA typecheck passed.

Pending: Installed-phone final paired/circuit and unequal-tail timing acceptance remains pending. Circuit helper proof does not establish all native payload timings.

## PLATFORM-AUTH-BOOT-ORDER

Both useAuth and the currentUser mirror guard provisional/final boot delivery with an auth-event generation. Cache claims remain serialized and stale claims cannot publish shell state. Independent Luna review approved.

Actual Node22 RED2 regressions witnessed delayed account A replacing B and the provisional stored identity reappearing after sign-out. GREEN14 useAuth tests, integrated183 tests and full PWA typecheck passed.

Pending: Real two-account delayed refresh, installed-phone boot and offline authentication acceptance remain pending.

## PL-MARKDOWN-DELIMITERS

The small markdown parser recognizes emphasis only at standalone marker boundaries with nonblank content edges. Exercise identifiers and multiplication expressions keep their literal markers. Independent Luna review approved.

Actual Node22 RED3 regressions failed for underscored names, multiple multiplication expressions and spaced literal delimiters. GREEN16 markdown tests; integrated183 tests and full PWA typecheck passed.

Pending: Real Coach response and assistive readback acceptance remains pending.

## PLATFORM-FOREIGN-DEAD-PRIVACY

Queue details and helper projections require the initiating account regardless of pending/dead state. Foreign and unknown-owner rows stay held with no payload/error metadata, and cannot be retried or repaired as another account. Review caught the legacy unstamped-row exception; its failing regression now passes and scoped re-review approved.

Actual Node22 RED exposed Alice dead payload/error to Bob and then exposed an unstamped dead row to Alice. GREEN8 focused files196tests, full PWA typecheck passed. Session/End/History readers guard redacted operations. Existing cursor audit branch ownerless replay guard inspected and retained by the new exact-owner contract; current main already supersedes the separate lb-input branch.

Pending: Real two-account export/replay and installed-phone recovery acceptance remains pending. Unstamped rows require deliberate ownership recovery, never automatic assignment.

## SS-SAVED-QUOTE

Completed superset cards quote the matching latest live set in the current round and use that exact row's receipt. Next cards remain staged drafts with explicit Next copy; corrections never overwrite the partner draft. Independent Luna review approved.

Actual Node22 RED showed DONE25kg after correction27.5kg; GREEN14regression +3component tests and full PWA typecheck. Browser VersionD corrected FacePull25to27.5kgx15: DONEcard and reopened Fixlast quote27.5; A2 remains Next30kgx12. Screenshot saved at docs/audits/artifacts/2026-10-03-corrected-card.jpg; demo receipt is mocked.

Pending: Installed-phone and exact remote replacement/void receipts remain pending; browser demo Saved label does not establish production persistence.

## UI-NUMBERPAD-DISABLED-DECIMAL

Unavailable decimal controls now use the native disabled state, including after the first decimal. Existing styling remains. Corrected the plan's unrelated outbox test target to actual NumberPad component tests. Independent Luna review approved.

Actual Node22 RED2disabled assertions failed, GREEN12NumberPad/Sheet tests; integrated53reviewed UI tests and full PWA typecheck passed. Browser reps pad exposes decimal as disabled and Cancel returns focus to reps trigger. Screenshot docs/audits/artifacts/2026-10-03-numberpad.jpg.

Pending: Installed iOS VoiceOver/keyboard acceptance remains pending.

## PLATFORM-CONSENT-DISCLOSURE

Connection consent now names confirmed-plan deletion and shared exercise editing before Allow. Current delete_program and manage_exercises guards were inspected; copy preserves their explicit approval and ownership boundaries. Independent Luna review approved.

Actual Node22 new disclosure regression failed before copy change, GREEN7OAuthConsent tests; integrated53UI tests and full PWA typecheck passed. No authorization approved or denied in a live client.

Pending: Real connector consent-flow readback remains pending.

## PLATFORM-BUG-REPORT-DISCLOSURE

Report copy now accurately discloses account/workout identifiers and possible entered text in names/error messages above the exact diagnostic rows. Existing payload parity and fields remain unchanged. Independent Luna review approved.

Actual Node22 new disclosure regression failed, GREEN3ReportBugSheet tests plus existing diagnostic/queued payload parity tests; integrated53UI tests and full PWA typecheck passed. Browser showed revised copy beside sess-versiond/name/account diagnostics; screenshot docs/audits/artifacts/2026-10-03-report-disclosure.jpg. No report submitted.

Pending: Installed-phone disclosure and human privacy acceptance remain pending.

## PLATFORM-SENTRY-CONTEXT

Error captures receive an operation tag selected only from app-owned static labels. Arbitrary context becomes other remotely; local console/toast/recent-error context remains unchanged. Independent Luna review approved. BE-119 is the same A-146 consequence and uses this one shared implementation.

Actual Node22 RED2capture-context assertions failed, GREEN14errors tests; integrated53UI tests and full PWA typecheck passed. Installed Sentry capture-context signature inspected. No live DSN enabled or remote exception submitted.

Pending: Actual Sentry event-envelope and operator readback acceptance remains pending.

## BE-119

Error captures receive an operation tag selected only from app-owned static labels. Arbitrary context becomes other remotely; local console/toast/recent-error context remains unchanged. Independent Luna review approved. BE-119 is the same A-146 consequence and uses this one shared implementation.

Actual Node22 RED2capture-context assertions failed, GREEN14errors tests; integrated53UI tests and full PWA typecheck passed. Installed Sentry capture-context signature inspected. No live DSN enabled or remote exception submitted.

Pending: Actual Sentry event-envelope and operator readback acceptance remains pending.

## PLATFORM-FOREIGN-DEAD-PRIVACY

Supplemental owner-first status projection prevents another account's dead rows from appearing as ordinary failures. Their persisted dead status remains unchanged and reappears for their owner. Scoped independent review approved.

Actual Node22 RED B showed pending2/dead1/held1 for A dead+A pending+B pending. GREEN81outbox tests assert B3/0/2, unknown3/0/3, A2/1/1 and unchanged durable row states. Full PWA typecheck passed with integrated changes.

Pending: Real two-account export/replay and installed-phone recovery acceptance remains pending.

## SS-FINISH-IDEMPOTENCY

Finish persists an owner/session-specific snapshot of skip rows and close patch before queue admission. Retries reuse the same IDs and patch; post-admission flush/cleanup errors preserve a recovery witness and do not relabel admitted writes as failed. Independent review approved after adding required mid-cleanup/remount proof.

Actual Node22 RED changed skip UUIDs on partial-admission retry. Controlled regression RED bypassing snapshot reuse lost skip after mid-cleanup/remount; restored implementation GREEN14End tests and full PWA typecheck. Covers both terminal guard, owner checks before admissions and independently caught post-admission flush/cleanup failures.

Pending: Installed-phone interrupted Finish and exact remote close/skip receipts remain pending; retained snapshot is local recovery evidence.

## BE-011

MCP and Coach share a reader that counts actual received bytes before parsing or execution. MCP retains24MiB; Coach uses32MiB to fit existing20MiB decoded attachments after base64 plus bounded escaped thread text. Cancellation is best-effort and preserves typed413. Independent review caught budget/cancel issues and scoped re-review approved their fixes.

Deno RED route requests without truthful length reached parsing/execution instead of413. Further RED valid20MiBdecoded envelope exceeded old24MiB cap, and rejecting cancellation masked413. GREEN23MCP reader/handler/protocol tests +2Coach request tests and both entrypoint typechecks. Overstated length alone does not reject a small actual body; valid large Coach envelope reaches mocked quota refusal with zero model calls.

Pending: Deployed Edge HTTP body refusal and valid attachment/JSON-RPC acceptance remain pending; no function was deployed or model request sent.

## BE-117

MCP and Coach share a reader that counts actual received bytes before parsing or execution. MCP retains24MiB; Coach uses32MiB to fit existing20MiB decoded attachments after base64 plus bounded escaped thread text. Cancellation is best-effort and preserves typed413. Independent review caught budget/cancel issues and scoped re-review approved their fixes.

Deno RED route requests without truthful length reached parsing/execution instead of413. Further RED valid20MiBdecoded envelope exceeded old24MiB cap, and rejecting cancellation masked413. GREEN23MCP reader/handler/protocol tests +2Coach request tests and both entrypoint typechecks. Overstated length alone does not reject a small actual body; valid large Coach envelope reaches mocked quota refusal with zero model calls.

Pending: Deployed Edge HTTP body refusal and valid attachment/JSON-RPC acceptance remain pending; no function was deployed or model request sent.

## BE-013

Immediately consume relay and tunnel stderr so pipe backpressure cannot stall child exit. Bytes are discarded, and lifecycle logs remain bounded structured events. Independent Luna review approved the scoped change.

Actual Node 22 subprocess regression writes a marker plus 256 KiB and failed before the fix with no restart. After draining, 3/3 supervisor tests pass, including restart and cleanup of both child pairs with no marker in logs.

Pending: Installed tunnel and launch-agent operation remain unverified; no runtime configuration changed.

## SS-PENDING-VOID-RECOVERY

Bootstrap combines the cached void mirror with owner-filtered durable void intent before showing sets. Failed queue reads disable logging, and captured owner/epoch guards refuse stale UI/cache results after account changes. Independent review caught a delayed-cache race; the guarded write and regression now pass re-review.

Regression-first three failures reproduced missing-void recovery, unreadable queue and changed identity. Delayed-cache account-switch regression added after review. GREEN85Session focus tests,185combined Session/FocusDeck tests across7files, PWA typecheck. Root added pendingVoidIds to five other Session test harnesses.

Pending: Real IndexedDB reload recovery with refused/witness voids and phone account switching remain pending; owner/refused/witness helper behavior remains covered by existing outbox tests.

## SS-SHORT-LAYOUT

Focus uses its normal three bands when space permits and the existing outer scroller when fixed bands leave less than140px. MORE occupies its own row. Narrow numeric controls keep44px targets. Independent Luna review approved the layout and reusable browser geometry probe. The stale38-day responsive branch predates FocusDeck and does not supply this fix.

ActualChromeRED812x402middle16px with dock overlap. Component adaptive-mode RED1thenGREEN26; combinedSession/FocusDeck185tests and PWA typecheck pass. Browser geometry probe zero violations at402x812,812x402,320x568; long-name landscape and130percent text observed. Numeric sheet survived resize and Cancel restored focus.130percent rest MORE occupies495-518 above dock522; scrolling to working reveals47px control460.7-507.7 and removes MORE. Geometry JSON and responsive-rest screenshot saved under docs/audits/artifacts.

Pending: Native iPhone keyboard, home-indicator safe area, service-worker update and human acceptance remain pending. Desktop viewport resize/text emulation do not close those gates.

## BE-014

The relay cancels upstream header waits and response streams when its caller disconnects, removes lifecycle listeners on completion, and catches malformed request targets before dispatch. Independent Luna review approved both linked consequences.

Actual Node22 loopback RED6passed2failed: pre-header disconnect did not abort and rawPOST // caused unhandled InvalidURL. GREEN8relay tests pass, including streamed-body cancellation, normal completion and valid request after malformed target. Independent reviewer reran8/8 with authorized loopback.

Pending: Installed tunnel relay and hosted MCP service acceptance remain pending; no runtime configuration or deployment changed.

## BE-086

The relay cancels upstream header waits and response streams when its caller disconnects, removes lifecycle listeners on completion, and catches malformed request targets before dispatch. Independent Luna review approved both linked consequences.

Actual Node22 loopback RED6passed2failed: pre-header disconnect did not abort and rawPOST // caused unhandled InvalidURL. GREEN8relay tests pass, including streamed-body cancellation, normal completion and valid request after malformed target. Independent reviewer reran8/8 with authorized loopback.

Pending: Installed tunnel relay and hosted MCP service acceptance remain pending; no runtime configuration or deployment changed.

## PLATFORM-SIGNOUT-ERROR

Settings and OAuth consent inspect resolved SDK errors as well as thrown failures. Settings closes only after success; errors leave the current screen and retry available. Both use the existing fixed sign-out error operation. Independent Luna review approved the bounded change.

RED Settings resolvederror incorrectlycalledclose; OAuth resolved/thrownerrorswereunreported. GREEN20Settings/consent tests, independent review rerun20/20, PWA typecheck. Tests assert failed consent logout never grants/denies/redirects and Settings successful retry closes. Existing Settings harness gained the identity mock required by current outbox imports.

Pending: Real SDK sign-out failure/success and installed-phone account/cache/held-queue acceptance remain pending; tests do not simulate full auth events.

## PLATFORM-MULTI-FLUSH-RESURRECT partial implementation

Reviewed partial implementation: transactional revision/existence guards prevent stale ACK/failure writes; Web Locks and expiring IndexedDB leases serialize same-origin flushes; cache clearing preserves a live lease. Notes carry immutable enqueue stamps and an additive SQL trigger refuses older/equal timestamps. Node22 outbox/db101tests, PWA typecheck, actual migration-chain replay and568selects pass. Lease-expiry late-note regression and SQL older/equal/finite/future checks pass. Session patches still need field-level server ordering before this canonical consequence can close.

No migration was deployed. Native Web Locks and deployed PostgreSQL/PostgREST acceptance remain pending.

## SS-ACTIVE-NAME

Working and rest dock labels derive the active member name and set position from the existing round projection. Completed and skipped entries do not advertise another set. Independent review approved the source and long-name wrapping.

Actual Node22 RED regressions witnessed missing member names; GREEN19 FocusD tests, root integrated34 FocusD/End tests. Earlier task-scoped PWA typecheck passed; current in-flight queue typecheck is being repaired separately. Browser402x812 verified NOW A1 Face Pull, NOW A2 Triceps Pushdown, then NEXT A1 Face Pull set2of3. An80-character unbroken disposable fixture wraps54px without overflow (tag scrollWidth==clientWidth378), End rest44px, geometry probe zero violations. Fixture restored exactly; two screenshots saved under docs/audits/artifacts.

Pending: Installed-phone superset switching, VoiceOver and native keyboard/safe-area acceptance remain pending. Demo Saved receipts are mocked, not service proof.

## UI-UNIVERSAL-INJURY-CHIP

Removed the deployment owner personal injury suggestion. Generic suggestions and blank optional free text remain unchanged. Root reviewed the component diff and its regression.

Actual Node22 RED witnessed the Left shoulder button; GREEN15 End tests, integrated34 End/FocusD tests and current PWA typecheck pass. Browser VersionD Finish note opens blank with Felt strong, Sleep was short and Bar speed good only; screenshot saved under docs/audits/artifacts/2026-10-03-generic-finish-note.jpg. No Finish write submitted.

Pending: Installed-phone and human note-suggestion acceptance remain pending; no existing personal notes or health history were changed.

## PL-EXERCISE-EQUIPMENT

New exercises start with no equipment selected. Save requires an explicit choice, and Other stores neutral null equipment. Independent review approved form, accessible choice state and downstream load semantics.

Actual Node22 RED6 component regressions failed (implicit default and missing pressed state). GREEN24 NewExerciseSheet/loadEntry tests, independent rerun24 and PWA typecheck pass. Browser VersionD New exercise form shows no equipment selected and Add to library disabled; choosing Other enables it. Screenshot explicit-equipment.jpg saved; no exercise was created.

Pending: Installed-phone selection/readback and real custom-exercise persistence acceptance remain pending.

## BE-056

The transcript tool validates the complete UUID before SQL construction or process execution. Its existing explicit transcript consent instruction is preserved. Independent review approved the boundary and fake-runner checks.

Actual Node22 RED quote injection reached the fake CLI and exited successfully; GREEN2 subprocess tests reject quote/non-UUID/control input before runner invocation and preserve the valid UUID-scoped query. Independent combined env/deploy/tooling19 tests pass. Only synthetic empty transcripts were written and cleaned up; no real transcript or service query was performed.

Pending: Authorized real transcript-export operator acceptance remains pending; transcript access still requires explicit person consent.

## PLATFORM-MULTI-FLUSH-RESURRECT

Complete the reviewed concurrency fix with independent immutable session field stamps and an owner-scoped ordinary-invoker database function. The earlier lease/revision and set-note phase is fc01263.

Node22 second-phase author174 focused tests and independent94 tests passed. Full migration-chain replay and567 selected columns passed, covering older/equal ratings, independent Finish fields, malformed/future stamps, owner isolation and original open-session preconditions. Independent demo/Coach batch40 tests passed; running disposable demo logged one set and End session returned Session done, sRPE7. Screenshot docs/audits/artifacts/2026-10-03-session-patch-finish.jpg. PWA typecheck passed before separate Plan test work.

Pending: Deploy the additive set-note and session-field migrations before this client; verify deployed PostgREST and real two-context/phone/offline behavior. Demo support is only an approximation; no migration was deployed.

## COACH-STREAM-OWNER

Fence callbacks to their exact active turn and generation; Stop and unexpected stream termination retain the original turn for read-only recovery. Announce concise lifecycle status.

Author RED-to-GREEN regressions and final independent review passed33 Coach transport/Sheet tests; final review batch40tests including mock/sync passed. Stop/reopen, stale A versus B, unmount, separate recovery epoch, EOF/read rejection, post-terminal frames and status semantics are covered. PWA typecheck passed.

Pending: Verify against a deployed disposable coach turn and real VoiceOver/phone behavior; no paid model request or live service acceptance was performed.

## BE-046

Fence callbacks to their exact active turn and generation; Stop and unexpected stream termination retain the original turn for read-only recovery. Announce concise lifecycle status.

Author RED-to-GREEN regressions and final independent review passed33 Coach transport/Sheet tests; final review batch40tests including mock/sync passed. Stop/reopen, stale A versus B, unmount, separate recovery epoch, EOF/read rejection, post-terminal frames and status semantics are covered. PWA typecheck passed.

Pending: Verify against a deployed disposable coach turn and real VoiceOver/phone behavior; no paid model request or live service acceptance was performed.

## BE-047

Fence callbacks to their exact active turn and generation; Stop and unexpected stream termination retain the original turn for read-only recovery. Announce concise lifecycle status.

Author RED-to-GREEN regressions and final independent review passed33 Coach transport/Sheet tests; final review batch40tests including mock/sync passed. Stop/reopen, stale A versus B, unmount, separate recovery epoch, EOF/read rejection, post-terminal frames and status semantics are covered. PWA typecheck passed.

Pending: Verify against a deployed disposable coach turn and real VoiceOver/phone behavior; no paid model request or live service acceptance was performed.

## BE-054

Fence callbacks to their exact active turn and generation; Stop and unexpected stream termination retain the original turn for read-only recovery. Announce concise lifecycle status.

Author RED-to-GREEN regressions and final independent review passed33 Coach transport/Sheet tests; final review batch40tests including mock/sync passed. Stop/reopen, stale A versus B, unmount, separate recovery epoch, EOF/read rejection, post-terminal frames and status semantics are covered. PWA typecheck passed.

Pending: Verify against a deployed disposable coach turn and real VoiceOver/phone behavior; no paid model request or live service acceptance was performed.

## DOCS-CURRENT-CONTRACT-DRIFT

Replace stale single-user, magic-link and deployment descriptions with current source contracts, and correct the disabled coach tool header. Preserve historical snapshots as historical evidence.

Two independent document review passes approved after code-only template and historical-advisor wording corrections. Actual in-process MCP tools/list returned42 tools; architecture inventory matches including update_memory. Protocol/OAuth24tests passed; deployment/env/tool checks19passed. Workflow, Login, owner-local timezone cache, session replay RPC and six disabled tool entries inspected directly.

Pending: Dashboard auth/advisor and Actions secret configuration require current service readback before release. BE-037 timezone cache lifetime remains deferred; docs describe its existing behavior, not a code fix. No configuration or deployment was changed.

## BE-110

Replace stale single-user, magic-link and deployment descriptions with current source contracts, and correct the disabled coach tool header. Preserve historical snapshots as historical evidence.

Two independent document review passes approved after code-only template and historical-advisor wording corrections. Actual in-process MCP tools/list returned42 tools; architecture inventory matches including update_memory. Protocol/OAuth24tests passed; deployment/env/tool checks19passed. Workflow, Login, owner-local timezone cache, session replay RPC and six disabled tool entries inspected directly.

Pending: Dashboard auth/advisor and Actions secret configuration require current service readback before release. BE-037 timezone cache lifetime remains deferred; docs describe its existing behavior, not a code fix. No configuration or deployment was changed.

## BE-059

Replace stale single-user, magic-link and deployment descriptions with current source contracts, and correct the disabled coach tool header. Preserve historical snapshots as historical evidence.

Two independent document review passes approved after code-only template and historical-advisor wording corrections. Actual in-process MCP tools/list returned42 tools; architecture inventory matches including update_memory. Protocol/OAuth24tests passed; deployment/env/tool checks19passed. Workflow, Login, owner-local timezone cache, session replay RPC and six disabled tool entries inspected directly.

Pending: Dashboard auth/advisor and Actions secret configuration require current service readback before release. BE-037 timezone cache lifetime remains deferred; docs describe its existing behavior, not a code fix. No configuration or deployment was changed.

## PL-EXIT-ROUTE

Show explicit retryable Plan read failures without inventing a zero count; retain same-day refresh data and fence superseded loads. Preserve and validate Program/Train origin and date, save open drafts and replace the editor route when leaving.

RED cold-read failures reproduced indefinite Loading and route assertions reproduced wrong Train return. Exact Node22 author134 tests across7Plan/Today/TrainHome files passed; independent final137tests across8filespassed including14active-session tests after repairing the faithful router mock. PWA typecheckpassed. Running disposable demo Program Edit→Done planning returned /program?date=2026-10-03, Back remained Program without reopening editor. Screenshot docs/audits/artifacts/2026-10-03-plan-program-return.jpg. Used-day lock and failed-draft-save tests passed.

Pending: Phone and deployed service acceptance remain pending. Cold failures are controlled tests; no production read failure was forced. The demo routing check does not validate database writes.

## PL-FAILED-READ

Show explicit retryable Plan read failures without inventing a zero count; retain same-day refresh data and fence superseded loads. Preserve and validate Program/Train origin and date, save open drafts and replace the editor route when leaving.

RED cold-read failures reproduced indefinite Loading and route assertions reproduced wrong Train return. Exact Node22 author134 tests across7Plan/Today/TrainHome files passed; independent final137tests across8filespassed including14active-session tests after repairing the faithful router mock. PWA typecheckpassed. Running disposable demo Program Edit→Done planning returned /program?date=2026-10-03, Back remained Program without reopening editor. Screenshot docs/audits/artifacts/2026-10-03-plan-program-return.jpg. Used-day lock and failed-draft-save tests passed.

Pending: Phone and deployed service acceptance remain pending. Cold failures are controlled tests; no production read failure was forced. The demo routing check does not validate database writes.

## BE-025

Mark one-way program/training-plan activation and potentially live repeats as consequential in connector discovery. Keep draft creation/read hints and all existing approval/history guards.

Actual authenticated in-process tools/list regression failed16pass1fail for understated confirm_program metadata. GREEN32protocol/repeat/trainingplan tests passed. Independent review approved3annotationchanges and reran17protocoltests. Full42-tool annotation inventory remains pinned; harmless draft/read effects also asserted. No service/model request was made.

Pending: Client-specific confirmation behavior and deployed tool discovery need service acceptance; hints do not create authorization or replace approval gates.

## PLATFORM-FLUSH-COALESCE

Use one active queue walk and coalesced follow-up requests, preserving callers awaiting admission during the walk. Release ownership before the promise settles so a late join cannot strand a committed row.

Deferred RED showed21 old retry head attempts versus2coalesced attempts and covered a joined waiter with mid-pass work. Independent initialreview92outboxtests+typepassed. Root identified a finalization gap; deterministic WebLock/microtask RED proved late caller resolved with rowpending. Follow-up fixes ownership release insidecoordinatorfinally;93outboxtests andNode22typepassed. Root reviewed finaldiff/regression, existinglease/CAS/backoff/owner paths unchanged.

Pending: Installed browser/phone multi-context acceptance remains pending. No deployed queue was manipulated; tests use controlled transport and IndexedDB.

## BE-038

Read every exercise-week in the requested window with deterministic week/exercise ordering instead of silently clipping the first1000rows. Preserve SQL-derived metrics and existing owner/date/exercise filters.

RED8passed3failed reproduced1305requestedrows clippedto1000, missing exact-page followup and misleading successful partial on latererror. GREEN11Deno tests passed, including stable equal-week ties, foreign-owner exclusion, exact1000pageemptyfollowup, per-page filters and laterpageerror. Independent review approved and reran11tests.

Pending: Deployed PostgREST/service acceptance remains pending. Offset pagination is not a frozen snapshot during concurrent edits; no derived metrics were calculated in app code and no production volume was queried.

## SS-ACTIVE-NAME verification follow-up

The broad Node22 PWA run passed2063tests and exposed one obsolete duplicate-round
label assertion. Source behavior already names the next exercise and its set
position. The test now checks the round header and exact named next-member dock;
distinct writes and after-round rest assertions remain. Independent review and
41Superset/FocusD tests pass; the production build passes. Full final rerun waits
for the remaining settings batch.

## BE-005

Recreate six composite nullable-parent foreign keys with SET NULL limited to the optional parent column. Preserve required owner IDs and existing historical refusal triggers.

RED replay reproduced all-column composite SET NULL. Author and independent full-chain PostgreSQL/WASM replay passed, including six catalog definitions, allowed unused-template deletion with retained activity, retained child owners and used-day refusal. Exact staged BE005-only script/migration replay also passed.567selects present. Live schema/version17.6 inspected read-only; no live DDL applied.

Pending: Refresh service preflight and apply this additive migration in an authorized release, then verify deployed deletion/owner behavior. Existing used training days remain locked.

## BE-006

Require matching owners on eight remaining phase, program, activity, pain, check-in and observation parent links. Preserve the intended delete actions and ordinary invoker boundaries.

Author RED demonstrated missing owner constraints. Author and independent full-chain replay passed authenticated insert/update rejection and same-owner acceptance, plus service-role observation checks. The separately staged BE006 chain passed all validator checks. Live read-only preflight found zero cross-owner rows on all eight links; no live DDL applied.

Pending: Refresh service preflight before an authorized schema release, apply the additive migration, and verify deployed owner constraints. Service-role writes still require caller scoping.

## BE-007

Reject numeric NaN and infinities for goal targets and all five numeric activity measurements. Keep existing positive and nonnegative limits, finite bounds, and nullable unknown activity values.

Author RED accepted NaN on the prior chain. Author and independent full-chain replay passed all six column probes, NaN and infinity rejection, finite precision bounds and nullable activity checks. Separately staged BE007 replay passed all validator checks. Read-only live preflight found zero non-finite measurements; no repair or live DDL applied.

Pending: Refresh preflight before an authorized schema release and verify the deployed constraints. No live goal or activity values were changed.

## PLATFORM-CACHE-POST-FETCH

Preserve successful server responses when cache persistence fails. Report the cache problem separately and recheck the invalidation epoch inside cache storage before publishing.

RED2failed61passed reproduced fresh data replaced by stale data or rejected without cache. GREEN64factorytests, combined79including weigh-in and UItests, plus Node22typecheck. Independent review approved delayed cache-storage epoch guard and existing live-session/invalidation behavior.

Pending: Installed-phone storage fault acceptance remains pending; controlled cache fault and epoch tests do not establish device persistence.

## PLATFORM-BODYWEIGHT-CACHE-COMMIT

Return the durable measurement and its operation UUID when cache maintenance fails. Reuse the older branch admission boundary, adding epoch guards before and during cache publication so a delayed weigh-in cannot repopulate another account cache.

RED2failed1passed reproduced cache read/write rejection after one admitted measurement. Review found an owner-change gap; delayed admission/read/write RED3failed3passed demonstrated it. GREEN6adaptertests and79combinedtests plus Node22typecheck passed. Independent review approved final owner/epoch predicates. Existing BodyweightRow9tests pass.

Pending: Installed-phone storage failure and account-switch acceptance remains pending. No real measurements were recorded.

## UI-ROUTE-FOCUS

Match titles and accessible main names to router paths, move focus when navigation removes its control, close global sheets on Back/Forward, retain unsent coach composition within the user shell, and show an explicit unknown-address recovery page.

Author RED reproduced static titles, silent wildcard Train, persistent dialogs and overwritten prefill drafts. Independent review36route/Fab/Coach/Sheet/navigationtests and Node22typecheck passed after exact router-title matching followup. Browser verified Settings Back closure, Coach draft surviving navigation and reopen, unknown URL/title retained, and recovery-link focus reaching Train main. Screenshots route-coach-draft and route-not-found saved.

Pending: Installed-phone and assistive technology acceptance remains pending. Coach composition survives client navigation within the user shell, not reload; no paid coach calls or live account changes were made.

## UI-GLOBAL-MODAL-ROUTE

Match titles and accessible main names to router paths, move focus when navigation removes its control, close global sheets on Back/Forward, retain unsent coach composition within the user shell, and show an explicit unknown-address recovery page.

Author RED reproduced static titles, silent wildcard Train, persistent dialogs and overwritten prefill drafts. Independent review36route/Fab/Coach/Sheet/navigationtests and Node22typecheck passed after exact router-title matching followup. Browser verified Settings Back closure, Coach draft surviving navigation and reopen, unknown URL/title retained, and recovery-link focus reaching Train main. Screenshots route-coach-draft and route-not-found saved.

Pending: Installed-phone and assistive technology acceptance remains pending. Coach composition survives client navigation within the user shell, not reload; no paid coach calls or live account changes were made.

## UI-UNKNOWN-ROUTE

Match titles and accessible main names to router paths, move focus when navigation removes its control, close global sheets on Back/Forward, retain unsent coach composition within the user shell, and show an explicit unknown-address recovery page.

Author RED reproduced static titles, silent wildcard Train, persistent dialogs and overwritten prefill drafts. Independent review36route/Fab/Coach/Sheet/navigationtests and Node22typecheck passed after exact router-title matching followup. Browser verified Settings Back closure, Coach draft surviving navigation and reopen, unknown URL/title retained, and recovery-link focus reaching Train main. Screenshots route-coach-draft and route-not-found saved.

Pending: Installed-phone and assistive technology acceptance remains pending. Coach composition survives client navigation within the user shell, not reload; no paid coach calls or live account changes were made.

## PLATFORM-CONSENT-START

Move outbox and exercise preference startup from unconditional entrypoint execution into the ordinary authenticated shell. Start each once across StrictMode and account remounts; direct consent entry has no background queue/pref startup.

RED consent entry called startup once and App did not own ordinary startup. Author and independent12route/entrytests plus133outbox/prefsync tests and Node22typecheck pass. Unresolved and signed-out identity do not start the services; authenticated ordinary entry starts once.

Pending: Production OAuth and installed-PWA acceptance pending. Services already started by an ordinary app entry remain active for that page lifetime; later consent navigation does not pause them.

## BE-031

Return explicit unknown training evidence when bounded recent scans omit a candidate. Use cap-plus-one probes, disclose lower-bound counts, and keep sampled trained-versus-unknown variants ambiguous.

Author cap regressions and trained-top/unknown-runner RED reproduced misleading evidence and clear match. GREEN19resolver/searchtests, combined32retrievaltests, Deno check/fmt passed. Root independent source review and32test rerun approved final ambiguity guard;573selected columns exist.

Pending: Hosted MCP service acceptance remains pending. Recent scans are bounded and may return unknown; no all-time training assertion is made from an incomplete sample.

## BE-032

Use SQL session counts to identify the newest trained session without inferring emptiness from capped detailed sets. Return unresolved and incomplete history explicitly, rank all qualifying similar days before limiting, and refuse repeats before writes when history cannot be confirmed.

Author regressions cover bounded empty-session probes, over-cap details, trained days hidden behind recent clones, and capped no-match disclosure. Author and root independent32Deno retrievaltests pass; Deno check/fmt pass and573selected columns exist. Root reviewed owner scoping, cap-plus-one boundaries and refusal before insert.

Pending: Hosted PostgREST/MCP acceptance remains pending. The session, set and300-day scans are bounded and are not frozen snapshots during concurrent edits; uncertain days remain explicit.

## BE-035

Use SQL session counts to identify the newest trained session without inferring emptiness from capped detailed sets. Return unresolved and incomplete history explicitly, rank all qualifying similar days before limiting, and refuse repeats before writes when history cannot be confirmed.

Author regressions cover bounded empty-session probes, over-cap details, trained days hidden behind recent clones, and capped no-match disclosure. Author and root independent32Deno retrievaltests pass; Deno check/fmt pass and573selected columns exist. Root reviewed owner scoping, cap-plus-one boundaries and refusal before insert.

Pending: Hosted PostgREST/MCP acceptance remains pending. The session, set and300-day scans are bounded and are not frozen snapshots during concurrent edits; uncertain days remain explicit.

## PLATFORM-SETTINGS-CROSS-TAB

Refresh the latest durable envelope before edits, merge stamped exercise preferences, publish preference values and owner together, and distinguish saved, temporary and account-held outcomes. Preserve unsaved intent without overwriting another account and consume safely adopted first-account intent.

Author and independent139tests across settings, sync, load conventions and SettingsSheet pass; Node22typecheck passes. Multiple review rounds reproduced stale whole-map overwrite, nonatomic owner adoption, failed A-write replay over B, foreign reset and false held state after first claim. Final guards cover unknown identity, unchanged-base retry, device settings while account work held, read/write failures and exact first-claim adoption.

Pending: Installed-browser cross-tab/account and storage failure acceptance remains pending. localStorage does not offer compare-and-swap for truly simultaneous writes; sequential refresh, merge and owner-hold boundaries are covered by controlled tests.

## PLATFORM-SETTINGS-PERSIST-RESULT

Refresh the latest durable envelope before edits, merge stamped exercise preferences, publish preference values and owner together, and distinguish saved, temporary and account-held outcomes. Preserve unsaved intent without overwriting another account and consume safely adopted first-account intent.

Author and independent139tests across settings, sync, load conventions and SettingsSheet pass; Node22typecheck passes. Multiple review rounds reproduced stale whole-map overwrite, nonatomic owner adoption, failed A-write replay over B, foreign reset and false held state after first claim. Final guards cover unknown identity, unchanged-base retry, device settings while account work held, read/write failures and exact first-claim adoption.

Pending: Installed-browser cross-tab/account and storage failure acceptance remains pending. localStorage does not offer compare-and-swap for truly simultaneous writes; sequential refresh, merge and owner-hold boundaries are covered by controlled tests.

## SS-EXTRA-ADMISSION

Hold duplicate declaration taps behind a synchronous guard, build from current deduplicated extras, and publish only after durable cache save. Failed saves stay retryable. Owner, identity, session and cache epochs prevent late publication; a submitted save may finish after dismissal without closing another editor or stealing focus.

RED14tests1failed: repeated taps started two cache writes. GREEN115tests across portreview/focus/regressions; independent101portreview/focus tests pass after batched and post-render taps, failed retry, invalidation and newer-editor cases. An isolated HEAD88ce72d plus this two-file patch passes Node22typecheck. Full isolated suite2089pass5fail is under separate fixture/timing followup, plus one omitted fixture copied into snapshot.

Pending: Installed-phone storage failure and user acceptance remain pending. Closing an editor does not cancel an already-submitted save. Full suite needs the separately tracked test followup; no real training was changed.

## BE-040

Reviewed feedback API, PWA queue admission and additive database contract now reject oversized new reports; source labels distinguish external MCP from verified in-app coach without rewriting historical rows.

Task32 author and independent review approved. RED MCP 2 passed/3 failed; GREEN MCP 6/6. Exact Node22 focused PWA 160/160 and typecheck passed. Independent PWA 21/21, local DB replay passed, selected columns 573 passed. Read-only live aggregate: 54 rows, zero beyond new limits. API/PWA count UTF-16 code units, DB char_length counts codepoints, so clients are stricter for astral characters.

Pending: Recheck existing device outboxes for oversized historical reports before applying migration; export/edit recovery may be needed. Recheck live data at release, deploy schema before functions/app, and verify connected submissions and phone UI. No live migration or submission performed.

## BE-041

Reviewed feedback API, PWA queue admission and additive database contract now reject oversized new reports; source labels distinguish external MCP from verified in-app coach without rewriting historical rows.

Task32 author and independent review approved. RED MCP 2 passed/3 failed; GREEN MCP 6/6. Exact Node22 focused PWA 160/160 and typecheck passed. Independent PWA 21/21, local DB replay passed, selected columns 573 passed. Read-only live aggregate: 54 rows, zero beyond new limits. API/PWA count UTF-16 code units, DB char_length counts codepoints, so clients are stricter for astral characters.

Pending: Recheck existing device outboxes for oversized historical reports before applying migration; export/edit recovery may be needed. Recheck live data at release, deploy schema before functions/app, and verify connected submissions and phone UI. No live migration or submission performed.

## BE-015

Public preflight, health and OAuth discovery now finish structured request telemetry with fixed route, HTTP status, duration and request ID. Health failures emit the correlated handler event without raw ping errors.

RED four new public-route tests: 0 passed/4 failed because request events were absent. GREEN Deno handler/health/protocol 26/26 including original streamed body-limit regression. Independent Luna review approved and reran26/26; diff check passed. Header/query/ping-error sentinels absent from logs; public requests never resolve credentials.

Pending: Deploy and verify hosted Supabase request events and uptime probes at release; current proof is direct-handler tests, no hosted traffic or deployment performed.

## BE-042

Resolution now uses an owner-scoped service-only invoker RPC with advisory transaction lock and endpoint row locks. Invalid replacement links and changed terminal outcomes are refused; identical resolution replay preserves the first result and original evidence.

Task42 author and root independent review approved. Deno RED12pass2fail→GREEN15/15 plus check; root reran15/15/check. Exact Node22 full local DB replay passed, owner/link/terminal/replay/evidence/privilege checks passed. Selected columns569 passed. Read-only live aggregate0 rows and0 self/foreign/cycle/inconsistent-open counts.

Pending: Apply additive migration before MCP function at authorized release. Recheck live aggregate and prove simultaneous inverse supersession requests against independent PostgreSQL transactions. Current PGlite connection serializes tests; caller Promise.all is not concurrent database proof. No liveDDL/write/deploy.

## BE-088

Build metadata samples UTC at build execution, records the checkout SHA separately from package version, and includes the exact source/time in shown and queued bug diagnostics.

RED workflow9pass1fail and report3pass1fail; GREEN metadata/deploy12/12, PWAreport/errors21/21. Independent Luna review approved and reran these checks. Isolated production build/typecheck passed; generated build.json exactly matched fullfixtureSHA,package_version0.1.0,built_at2026-10-04T07:20:00.000Z. Demo report explicitly shows unknown source/time for an unstamped local dev build; no report sent.

Pending: Authorized release must verify push and workflow_dispatch served build.json/About/report metadata against the actual release. No deploy or production report performed.

## UI-CHART-NONVISUAL-DATA

Charts now expose every displayed estimate and week through expandable semantic data tables using the existing SQL-derived rows and shared load formatter.

REDcharts1pass2fail→GREEN3/3. Independent review approved and reran charts with affected PWA tests41/41. Isolated typecheck/productionbuild passed. Actual402x812demoAXtree exposes8datedestimates and8weekcounts; bothsummarycontrols44px,nohorizontaloverflow. Screenshot2026-10-04-chart-data-tables.jpg.

Pending: Real VoiceOver navigation and installedphone acceptance remain pending; the demo contains fabricated training data, no real records were edited.

## BE-052

Standing-memory returned errors and thrown failures now produce explicit unknown state, never an empty-constraints assertion. Model context instructs one get_memory retry then asking about relevant constraints before constraint-sensitive training advice if still unavailable.

REDcontext15pass2fail→GREEN17/17; allthreecontext suites35/35 and charts3/3 combined38/38. Independent review approved and reran affected PWA41/41. Isolatedtypecheck/buildpassed. Successful empty reads and knownfacts remain distinct; no cachedfacts substituted.

Pending: Paid/live coach response acceptance remains pending, including model adherence to the retry/constraint clarification instruction. No paid request or connected write performed.

## Integrated test follow-up (2026-10-04)

4f9988c repairs faithful service-start mocks, holds all server-count requests until confirmation, and fixes week-strip fixtures to a stable local Thursday. Independent review and exact Node22 focused run49/49 passed. Full isolated snapshot after feedback fix:2102 passed,1 failed (offline useAuth fixture loading timing); typecheck and production build passed. This remaining failure is being investigated and full-suite completion is not claimed. Snapshot includes tracked old-queue fixture.

## UI-RATING-BEFORE-COMMIT

Rating and Not now actions retain the card until durable queue/cache admission succeeds. A synchronous busy guard prevents repeat writes, and failed admission leaves an actionable retry with visible status. Delayed local declines are fenced against cache owner invalidation.

RED9pass2fail for duplicate pending rating and disappearance on skip failure; GREEN13/13. Independent Luna source review approved and reran11/11 before root added2pending-skip/owner-invalidation tests; root13/13 passed. Isolated exactNode22typecheckpassed. rateSession alreadyawaitsoutbox admission, noDataedit needed.

Pending: Installedphone and failure-injection/human acceptance remain pending. No real rating/decline was written; current proof is controlled component/IndexedDB tests.

## BE-098

The owner timezone write boundary now rejects unrecognized zones. Legacy invalid overrides and invalid configured defaults fall back during reads without silently repairing rows. Root reviewed the ordinary-invoker SQL and reran the full database replay.

RED: invalid timezone persisted and legacy value broke AT TIME ZONE. GREEN: exact Node 22 scripts/validate-db.mjs passed the full migration chain, including owner-local date and invalid-default UTC fallback; scripts/check-selects.mjs passed 569 column checks. Read-only live preflight found zero invalid override/default rows.

Pending: Migration deployment, hosted owner-local date readback, and any explicitly reviewed legacy repair remain pending. No live DDL or row repair was performed.

## BE-108

Authenticated exercise edits now stamp the actual caller, and metadata-only updates preserve the prior audit fields. The trusted MCP service path retains explicitly supplied actors, including repeated edits by the same actor, while omitted actors no longer inherit old attribution. Root independently reviewed the trigger ordering and reran the database replay.

RED: authenticated metadata-only update forged another actor and timestamp. GREEN: exact Node 22 scripts/validate-db.mjs passed full replay with metadata-only, authenticated content edit, service explicit/repeated/omitted actor, and authenticated service cases; scripts/check-selects.mjs passed 569 checks. Read-only live preflight found zero stamped exercise rows.

Pending: Deploy the additive migration and verify direct authenticated and MCP exercise edits in an authorized disposable account. No hosted DDL or exercise write was performed.

## PL-CHECKIN-CLOSED

Closing an injury updates the sheet only after durable enqueue, and a subsequent same-side Pain report opens a new episode. Synchronous admission guards serialize close/submission and failures keep the question retryable. Independent review caught retained state across account changes; a keyed owner instance now resets drafts and injury refs, gates Pain on the current history read, and fences late callbacks. Root reviewed the follow-up and reran the regressions.

RED: same-sheet Pain reused the cleared episode; failed close hid the question; rapid close admitted twice. Follow-up RED: account switch retained the private draft and blocked the new owner behind the old action. GREEN: exact Node22 CheckInSheet.render.test.tsx + checkins.test.ts 39/39, full PWA tsc -b --force passed.

Pending: Installed phone check-in, forced storage failure/retry, account switch and clinical wording acceptance remain pending. No live check-in or injury was written.

## PL-COACH-SPEND-DAY

The PWA reads a one-row security-invoker account clock using app_tz(auth.uid()), matching the SQL daily-spend bucket. Missing clock/authentication returns unknown rather than zero. Reads are owner-scoped and rechecked before publishing after an account change; the since window and server billing caps remain unchanged. Independent Luna review approved source and reran the focused test and full database replay.

RED4/4: Pacific evening showed next UTC day, differing device/account date showed wrong row, missing clock and foreign account still produced totals. GREEN: exact Node22 coach.spend.test.ts 5/5; coach.test.ts + CoachSheet.recovery.test.tsx combined40/40; full PWA tsc -b --force passed; full migration replay and 571 selected-column checks passed; independent review repeated 5/5 and DB replay.

Pending: Deploy schema before client and verify Pacific evening and differing account/device timezone with hosted coach spend. No live DDL, paid coach request, or billing change was performed.

## UI-NOTIFICATION-PERMISSION

Settings refreshes actual notification permission on open, focus and visible foreground without prompting, separately from browser subscription state. Failed reads stay unknown. Server revoke failure retains an owner-scoped endpoint before browser unsubscribe, with explicit authenticated retry; storage failure retains the browser subscription and false unsubscribe cannot claim off. Root reviewed failure/owner paths and required the unknown browser-state and post-permission refresh regressions.

Author RED8 failures with17 baseline passes. GREEN: exact Node22 push.test.ts27 + SettingsSheet.test.tsx17, 44/44; fullPWA tsc -b --force passed. Tests cover reopen/focus/visibility permission, actual subscription under denied permission, browser read failure, server500, browserfalse, reload retry, storage failure and held/foreign cleanup.

Pending: Installed-browser permission change, physical unsubscribe, hosted revoke readback and retry after reload remain pending. Cross-tab storage concurrency is unverified. No permission prompt, physical unsubscribe or live push write was performed.

## BE-125

Settings refreshes actual notification permission on open, focus and visible foreground without prompting, separately from browser subscription state. Failed reads stay unknown. Server revoke failure retains an owner-scoped endpoint before browser unsubscribe, with explicit authenticated retry; storage failure retains the browser subscription and false unsubscribe cannot claim off. Root reviewed failure/owner paths and required the unknown browser-state and post-permission refresh regressions.

Author RED8 failures with17 baseline passes. GREEN: exact Node22 push.test.ts27 + SettingsSheet.test.tsx17, 44/44; fullPWA tsc -b --force passed. Tests cover reopen/focus/visibility permission, actual subscription under denied permission, browser read failure, server500, browserfalse, reload retry, storage failure and held/foreign cleanup.

Pending: Installed-browser permission change, physical unsubscribe, hosted revoke readback and retry after reload remain pending. Cross-tab storage concurrency is unverified. No permission prompt, physical unsubscribe or live push write was performed.

## SS-SESSION-PAGINATION

Session sets are paged deterministically and UUID-deduplicated, with owner-scoped atomic completeness receipts beside the legacy cache array. Session, Today and Record distinguish complete nonempty cache from unknown/legacy/cached-zero reads. The recent log fills slots past pending discards and uses SQL aggregate counts. Review found and fixed cache-write failures preferring old rows, delayed account changes, stale voided row resurrection, missing generic-write fences, and post-discard completeness. Independent Luna review approved the repaired source.

RED regressions covered pagination/count caps and all reviewer failure paths; overlapping pages returned502 rows instead of501 before UUID dedupe. GREEN: author18files312tests before finaldedup; final root16files273/273 including finaldedup and all changed callers; independent reviewer16files306/306 at prior snapshot; fullPWA tsc -b --force passed. Tests cover cached-zero/legacy/nonempty receipt admission, owner/epoch/CAS changes, fresh-cache failure, local during-read admission, remote voided cache exclusion, aggregate2500sets and discarded cached20→19 completeness.

Pending: Installed-phone offline resume, large hosted session, cross-device correction/void, and simultaneous page mutation acceptance remain pending. Offset scans are not frozen SQL snapshots; concurrent inserts/deletes can still affect coverage despite UUID dedupe. No live training write was performed.

## PLATFORM-SESSION-STALE-FALLBACK

Session sets are paged deterministically and UUID-deduplicated, with owner-scoped atomic completeness receipts beside the legacy cache array. Session, Today and Record distinguish complete nonempty cache from unknown/legacy/cached-zero reads. The recent log fills slots past pending discards and uses SQL aggregate counts. Review found and fixed cache-write failures preferring old rows, delayed account changes, stale voided row resurrection, missing generic-write fences, and post-discard completeness. Independent Luna review approved the repaired source.

RED regressions covered pagination/count caps and all reviewer failure paths; overlapping pages returned502 rows instead of501 before UUID dedupe. GREEN: author18files312tests before finaldedup; final root16files273/273 including finaldedup and all changed callers; independent reviewer16files306/306 at prior snapshot; fullPWA tsc -b --force passed. Tests cover cached-zero/legacy/nonempty receipt admission, owner/epoch/CAS changes, fresh-cache failure, local during-read admission, remote voided cache exclusion, aggregate2500sets and discarded cached20→19 completeness.

Pending: Installed-phone offline resume, large hosted session, cross-device correction/void, and simultaneous page mutation acceptance remain pending. Offset scans are not frozen SQL snapshots; concurrent inserts/deletes can still affect coverage despite UUID dedupe. No live training write was performed.

## RECORD-LOG-DISCARD-FILL

Session sets are paged deterministically and UUID-deduplicated, with owner-scoped atomic completeness receipts beside the legacy cache array. Session, Today and Record distinguish complete nonempty cache from unknown/legacy/cached-zero reads. The recent log fills slots past pending discards and uses SQL aggregate counts. Review found and fixed cache-write failures preferring old rows, delayed account changes, stale voided row resurrection, missing generic-write fences, and post-discard completeness. Independent Luna review approved the repaired source.

RED regressions covered pagination/count caps and all reviewer failure paths; overlapping pages returned502 rows instead of501 before UUID dedupe. GREEN: author18files312tests before finaldedup; final root16files273/273 including finaldedup and all changed callers; independent reviewer16files306/306 at prior snapshot; fullPWA tsc -b --force passed. Tests cover cached-zero/legacy/nonempty receipt admission, owner/epoch/CAS changes, fresh-cache failure, local during-read admission, remote voided cache exclusion, aggregate2500sets and discarded cached20→19 completeness.

Pending: Installed-phone offline resume, large hosted session, cross-device correction/void, and simultaneous page mutation acceptance remain pending. Offset scans are not frozen SQL snapshots; concurrent inserts/deletes can still affect coverage despite UUID dedupe. No live training write was performed.

## RECORD-LOG-SET-COUNT

Session sets are paged deterministically and UUID-deduplicated, with owner-scoped atomic completeness receipts beside the legacy cache array. Session, Today and Record distinguish complete nonempty cache from unknown/legacy/cached-zero reads. The recent log fills slots past pending discards and uses SQL aggregate counts. Review found and fixed cache-write failures preferring old rows, delayed account changes, stale voided row resurrection, missing generic-write fences, and post-discard completeness. Independent Luna review approved the repaired source.

RED regressions covered pagination/count caps and all reviewer failure paths; overlapping pages returned502 rows instead of501 before UUID dedupe. GREEN: author18files312tests before finaldedup; final root16files273/273 including finaldedup and all changed callers; independent reviewer16files306/306 at prior snapshot; fullPWA tsc -b --force passed. Tests cover cached-zero/legacy/nonempty receipt admission, owner/epoch/CAS changes, fresh-cache failure, local during-read admission, remote voided cache exclusion, aggregate2500sets and discarded cached20→19 completeness.

Pending: Installed-phone offline resume, large hosted session, cross-device correction/void, and simultaneous page mutation acceptance remain pending. Offset scans are not frozen SQL snapshots; concurrent inserts/deletes can still affect coverage despite UUID dedupe. No live training write was performed.

## BE-023

Shared admission now trims and bounds multilingual names/text using PostgreSQL code-point lengths, rejects SQL-invalid control/invisible names, validates observation calendar dates, and enforces finite numeric(6,2) goal values without silently rounding. Evidence JSON is checked against the existing 24MiB request ceiling; no tighter persistent quota is claimed. Root reviewed validators and mutation ordering.

Root replayed new tests against archived52545e8 tool source with the new helper available only for direct test imports:42passed5failed (exercise/phase names, goal range/precision, observation blank text/date). Current exact Deno47/47 across four tools, four-tool deno check passed; combined with program bounds/long reads52/52. Existing goal/training calendar guards already passed and were preserved.

Pending: Hosted invalid-input responses and disposable valid multilingual/goal writes remain pending. No live tool mutation or migration was performed. A tighter evidence storage quota would require a separate product policy.

## BE-024

The published write contract now allows up to366 workouts,100 prescriptions per workout and10000 prescriptions per submitted program. Schema validation checks every nested count, including the total, before database access. These are per-request limits; existing larger programs remain readable with the established pagination. Root reviewed schema/handler ordering and replayed oversized requests against the old source.

Root isolated52545e8 callback harness RED0pass3fail: old schema admitted each over-limit payload to DB. GREEN exact Deno upsert_program+get_program5/5, combined six suites52/52, tool deno check passed; exact-max payload accepted and existing130-day1040-prescription read remained complete.

Pending: Hosted schema rejection and an authorized maximum-size rehearsal remain pending. No live program was written; this is not a limit on stored program size or a fix for concurrent program creation.

## BE-105

Seed generation now verifies a checked-in immutable upstream fixture and checksum. Default validation never fetches upstream, emits deterministic SQL, and preserves the existing free-exercise-db update guard. The 876-row generated SQL body matches the existing local seed byte for byte. Upstream refresh is a separate reviewable fixture and manifest change.

Node 22 offline subprocess regression failed against the original network-dependent builder (network forbidden). New tests pass 4/4: network disabled and deterministic bytes, corrupt fixture, missing fixture and invalid mutable revision refused before output. Independent Luna review confirmed manifest SHA and unchanged SQL body. Full local database replay passed. Logs: /private/tmp/strength-seed-red.log, /private/tmp/strength-seed-green.log, /private/tmp/strength-seed-db.log.

Pending: Hosted CI execution and any deliberate future upstream refresh or seed application remain separate. This commit does not apply a seed to production.

## BE-039

Coach memory now has validated explicit live pages and page-end metadata separate from whole-read coverage. PWA context reads at most 40 facts plus a sentinel per kind, prioritizes injury and constraint facts, limits standing context to 12,000 characters, and names omitted coverage. Anonymous empty reads and owner transitions remain unknown. These are response budgets, not a persistent storage quota.

Author witnessed missing page schema and unbounded context RED regressions. Independent review reproduced anonymous-empty context failure (20 pass/1 fail) and repaired it; arbitrary-offset empty pages cannot claim full coverage. Root final Deno memory suite 9/9, PWA coachContext 21/21, MCP index typecheck passed. Whole PWA typecheck passed before concurrent cleanup test edits. Independent Luna review approved BE023/024/039. Logs /private/tmp/strength-memory-final.log, /private/tmp/strength-memory-pwa-final.log, /private/tmp/strength-memory-type.log.

Pending: Hosted PostgREST paging and actual coach/model adherence remain pending. Offset pages are live, not a frozen snapshot. Persistent memory retention or quota requires its own policy and is not silently imposed.

## RECORD-CHECKIN-GRID

History grid, counts and details now use one UUID-deduplicated owner-filtered server-plus-outbox read. The energy display uses visibly disclosed device-local provisional buckets, while SQL remains the coach metric authority. Queue inspection failures are unknown with Retry, preserving known local pending rows without replacing fresh server data. Owner-specific caches, epoch fences and paged raw reads prevent cross-account exposure and truncation.

Author initial regression witnessed missing provisional grid path against old code (1 fail/9 pass). Root source review requested queue-error, owner cache, anonymous-empty, visible-copy and pagination repairs; final root focused checkinHistory.owner/checkinWeek/CheckinWeek suite passed 24/24. Independent follow-up batch with coachContext passed 45/45. Root reviewed owner transitions, atomic cache predicates, page UUID dedup and server-first merge. Whole PWA typecheck passed before adjacent cleanup test edits. Log /private/tmp/strength-checkin-grid-final.log.

Pending: Installed-phone offline/acknowledgment and timezone travel acceptance remain pending. Offset pages are not a frozen snapshot. The screen display is provisional and is never written or used as an authoritative coach metric.

## PLATFORM-SESSION-CACHE-RETENTION

Finish, confirmed Discard and overnight reconciliation now close local draft caches atomically with owner-transition and exact active-pointer checks. Local set receipts, correction links, rating declines, Finish recovery and the outbox are retained. Late cleanup cannot clear a replacement session or publish old-account summary/bodyweight state. Persisted offline identity selects only local cache; no server permission is inferred.

Focused author suite passed60. Root review added genuine failing offline-owner and replaced-pointer regressions (22 pass/2 fail), then fixed both; final db/sessionCleanup/End/openSessions suite62/62 and fullPWA typecheck passed. Real IndexedDB transaction abort and deferred A-B-A flush are covered. End partial-cleanup fixture now waits for final navigation rather than an intermediate invalidation. Logs /private/tmp/strength-cleanup-review-red.log, /private/tmp/strength-cleanup-review-green.log, /private/tmp/strength-cleanup-review-type.log.

Pending: Full committed-snapshot PWA rerun and installed-phone lifecycle acceptance remain pending. Retained receipt/recovery evidence does not yet have an expiration policy; this change does not claim globally bounded cache size.

## Committed snapshot verification, c1193fd

A clean archive of c1193fd produced a successful production PWA build. Its full
suite ran 150 files: 147 passed, 3 failed, with 2165 passing and 6 failing tests
plus two failed suite collections. Finish fixtures lacked a known owner; pure
coach-formatting fixtures supplied an empty Supabase mock while importing the
new identity fence. The fixtures now supply their intended owner explicitly.
The three affected suites pass 25/25. A full snapshot rerun is pending; this is
not a claim of a green full suite or deployed acceptance. Logs are
/private/tmp/strength-feedback-v3-tests.log, /private/tmp/strength-feedback-v3-build.log
and /private/tmp/strength-v3-fixture-fix.log.

## BE-051

Prior-turn read errors now stop before quota/token/provider work. Exact pre-generation reservations release on mint failure and allow same-UUID retries. A durable generating marker separates refundable setup from unknown provider spend; only reserved placeholders older than 15 minutes expire. Legacy ambiguous reservations and generation-started/settled usage are retained conservatively. All three lifecycle RPCs are service-only ordinary invoker functions.

Author route RED reproduced history error continuing and mint failure with no release. Coach Deno suite52/52 and index typecheck passed. Root full localDB replay passed including three new lifecycle/privilege regressions: service-only invoker, exact release/retry versus foreign IDs, and owner-scoped expiration preserving generating/settled/foreign rows. Select checker572columns passed. Independent Luna review approved and reran5route tests+DB replay. Logs /private/tmp/strength-coach-recovery-deno.log, /private/tmp/strength-coach-recovery-db.log, /private/tmp/strength-coach-recovery-type.log, /private/tmp/strength-coach-recovery-selects.log.

Pending: Hosted migration and disposable route/concurrent Postgres acceptance remain pending. SQL validator is sequential. A worker dying after the generating marker remains charged as unknown, and extraction quota/lease issues BE049/050 remain separately open; no paid provider call or deployment occurred.

Full snapshot rerun after the explicit identity fixture repair passed all
150 PWA files and 2,189 tests. Snapshot scope is c1193fd plus ecbd42d's three
fixture repairs, excluding later notes/backend changes. Production build passed.
Receipt: /private/tmp/strength-feedback-v3-tests-final.log.

## BE-116

Last-time reads now use a descending timestamp/UUID keyset, UUID deduplication and an explicit 20,000-row budget. Unknown tails and non-advancing scans fail before returning or caching a partial fold; that specific error bypasses cached substitution. Cache v2 excludes old potentially truncated folds. Prefill fields are preserved.

Author RED reproduced three old timestamp/cap failures. Root reviewed composite PostgREST filter and scanner, and final data/data.lastActuals/db tests90/90 passed. New integration calls actual getLastActuals with 1,001 tied rows and asserts exact cursor/order/cache key; tests cover20k full-tail rejection and incomplete-error cache bypass. PWA typecheck passed in author and root notes batch. Log /private/tmp/strength-lastactual-final.log.

Pending: Hosted PostgREST composite-filter and phone prefill acceptance remain pending. Concurrent appends/voids are not a frozen history snapshot. The 20,000-row cap now follows the existing explicit failure path rather than silently using an incomplete result.

## SS-NOTES-MOUNT

Session notes refresh on foreground, online and exact acknowledgment with per-read revisions instead of permanent touched-set protection. Only current-owner pending writes and edits admitted during that read override fresh server text. Record labels pending notes; note/session-metadata caches include owner and requested ID scope. Owner-transition, mounted-generation and cache-epoch fences reject stale callbacks. Unknown note or queue reads report context and offer Retry. Anonymous empty responses preserve cache as stale unknown.

Author baseline replay witnessed five real note-refresh/cache-scope failures. Root review added anonymous-empty and A-B-A reader regressions that failed2/4 before repairing per-call owner/cache predicates. Final root setNotes/data.notes/Session.focus/History.record suite136/136 and fullPWA typecheck passed; independent note/data review72/72 (includes overlapping tests) approved final repair. Cache writes use delayed predicate guards; durable admissions survive unmount/account change without late UI/cache publication. Logs /private/tmp/strength-note-owner-red.log, /private/tmp/strength-notes-final.log, /private/tmp/strength-notes-final-type.log.

Pending: Installed-phone and live two-device edits, acknowledgments and foreground lifecycle acceptance remain pending. Tests use controlled service/outbox fixtures and IndexedDB; no production notes were changed.

## RECORD-UNSENT-NOTES

Session notes refresh on foreground, online and exact acknowledgment with per-read revisions instead of permanent touched-set protection. Only current-owner pending writes and edits admitted during that read override fresh server text. Record labels pending notes; note/session-metadata caches include owner and requested ID scope. Owner-transition, mounted-generation and cache-epoch fences reject stale callbacks. Unknown note or queue reads report context and offer Retry. Anonymous empty responses preserve cache as stale unknown.

Author baseline replay witnessed five real note-refresh/cache-scope failures. Root review added anonymous-empty and A-B-A reader regressions that failed2/4 before repairing per-call owner/cache predicates. Final root setNotes/data.notes/Session.focus/History.record suite136/136 and fullPWA typecheck passed; independent note/data review72/72 (includes overlapping tests) approved final repair. Cache writes use delayed predicate guards; durable admissions survive unmount/account change without late UI/cache publication. Logs /private/tmp/strength-note-owner-red.log, /private/tmp/strength-notes-final.log, /private/tmp/strength-notes-final-type.log.

Pending: Installed-phone and live two-device edits, acknowledgments and foreground lifecycle acceptance remain pending. Tests use controlled service/outbox fixtures and IndexedDB; no production notes were changed.

## RECORD-CACHE-SCOPE

Session notes refresh on foreground, online and exact acknowledgment with per-read revisions instead of permanent touched-set protection. Only current-owner pending writes and edits admitted during that read override fresh server text. Record labels pending notes; note/session-metadata caches include owner and requested ID scope. Owner-transition, mounted-generation and cache-epoch fences reject stale callbacks. Unknown note or queue reads report context and offer Retry. Anonymous empty responses preserve cache as stale unknown.

Author baseline replay witnessed five real note-refresh/cache-scope failures. Root review added anonymous-empty and A-B-A reader regressions that failed2/4 before repairing per-call owner/cache predicates. Final root setNotes/data.notes/Session.focus/History.record suite136/136 and fullPWA typecheck passed; independent note/data review72/72 (includes overlapping tests) approved final repair. Cache writes use delayed predicate guards; durable admissions survive unmount/account change without late UI/cache publication. Logs /private/tmp/strength-note-owner-red.log, /private/tmp/strength-notes-final.log, /private/tmp/strength-notes-final-type.log.

Pending: Installed-phone and live two-device edits, acknowledgments and foreground lifecycle acceptance remain pending. Tests use controlled service/outbox fixtures and IndexedDB; no production notes were changed.

## PLATFORM-CROSS-DEVICE-NOTE-TELEMETRY

Session notes refresh on foreground, online and exact acknowledgment with per-read revisions instead of permanent touched-set protection. Only current-owner pending writes and edits admitted during that read override fresh server text. Record labels pending notes; note/session-metadata caches include owner and requested ID scope. Owner-transition, mounted-generation and cache-epoch fences reject stale callbacks. Unknown note or queue reads report context and offer Retry. Anonymous empty responses preserve cache as stale unknown.

Author baseline replay witnessed five real note-refresh/cache-scope failures. Root review added anonymous-empty and A-B-A reader regressions that failed2/4 before repairing per-call owner/cache predicates. Final root setNotes/data.notes/Session.focus/History.record suite136/136 and fullPWA typecheck passed; independent note/data review72/72 (includes overlapping tests) approved final repair. Cache writes use delayed predicate guards; durable admissions survive unmount/account change without late UI/cache publication. Logs /private/tmp/strength-note-owner-red.log, /private/tmp/strength-notes-final.log, /private/tmp/strength-notes-final-type.log.

Pending: Installed-phone and live two-device edits, acknowledgments and foreground lifecycle acceptance remain pending. Tests use controlled service/outbox fixtures and IndexedDB; no production notes were changed.

## BE-066

Alert replacement now uses one service-only transaction and exact request identity; expired push subscriptions retain owner-scoped retry metadata and stay excluded while revocation retries.

2026-10-04: author red regressions 0/4 against prior source; root Deno 21/21 push-alert tests passed, author Deno typecheck passed. Root full PostgreSQL-in-WASM migration replay passed including three service privilege, rollback/replay, and failed-revoke recovery assertions. Real concurrent hosted transactions and provider delivery remain pending.

Pending: Apply additive migration and paired edge release in an authorized environment; validate concurrent arm/schedule and real 404/410 recovery. Existing PWA calls omit stable request_id, so HTTP replay identity is not claimed. Total database outage cannot guarantee durable revoke admission.

## BE-068

Alert replacement now uses one service-only transaction and exact request identity; expired push subscriptions retain owner-scoped retry metadata and stay excluded while revocation retries.

2026-10-04: author red regressions 0/4 against prior source; root Deno 21/21 push-alert tests passed, author Deno typecheck passed. Root full PostgreSQL-in-WASM migration replay passed including three service privilege, rollback/replay, and failed-revoke recovery assertions. Real concurrent hosted transactions and provider delivery remain pending.

Pending: Apply additive migration and paired edge release in an authorized environment; validate concurrent arm/schedule and real 404/410 recovery. Existing PWA calls omit stable request_id, so HTTP replay identity is not claimed. Total database outage cannot guarantee durable revoke admission.

## PL-COACH-INVALIDATION

The edge stream now identifies completed MCP tool outcomes; successful program, training-max and goal writes invalidate only their matching future-read caches and refresh mounted consumers with owner/turn fences. Tool starts and failed writes cannot imply completion, and live Session prescriptions remain snapshots.

2026-10-04: root regression against751b80c failed on ignored SSE result metadata. Root focused PWA suite11files206tests passed (including mounted goal/TM refresh and delayed owner-fenced invalidation); author96focusedtests and root isolated Deno coach index/lib14tests passed. PWA fulltypecheck passed alongside current source.

Pending: Paired coach edge/PWA deployment and real authorized MCP program/TM/goal write readback; legacy edge tool-start frames alone never imply write success. Live session snapshot behavior needs phone acceptance.

## RECORD-BODYWEIGHT-CORRECTION

Record now offers a bounded weigh-in list and online-only correction/removal for exact owned standalone log rows, with server union-view readback, retained editor errors and account fences. Session-derived measurements remain read-only; cache deduplication retains the incoming measurement, and failed history reads cannot claim an empty history.

2026-10-04: author management UI regressions failed3cases, missing dataAPI failed5cases; independent real IndexedDB deduplication regression failed1case and failed-read UI regression failed1case before repair. Root57/57focused PWA tests and full PWA typecheck passed; local402x812demo list inspected, session-source row has no edit/remove controls. Screenshot docs/audits/artifacts/2026-10-04-weigh-ins-local.jpg.

Pending: Authorized Supabase standalone correction/removal readback, real phone controls, and two-account/two-device acceptance. Changes require a connection; a server write followed by failed confirmation remains unconfirmed, with Refresh weigh-ins to recover visible state. No live data was changed.

## BE-122

Validated health kinds now open the check-in sheet on cold launch or over a mounted workout. Badge semantics are explicitly displayed unread notifications: a click reads one; foreground reads all. Unknown payload kinds fall back to rest and supplied URL/badge guesses are ignored.

Node 22 local worker/browser regression tests: sw.test.ts 4/4 and App.route.test.tsx 13/13 pass; old worker baseline failed all four new worker assertions. Full PWA TypeScript build passes. Local 402x812 demo cold URL opened Check in and removed the one-shot query; screenshot docs/audits/artifacts/2026-10-04-health-notification-local.jpg. No notification permission/provider/installed-phone test.

Pending: Deploy matching worker/PWA and test real health push, click with an active staged workout, unread badge replacement and foreground read-all on installed iPhone.

## SS-TEST-ISOLATION

The earlier combined-run fixture failure is no longer reproducible at the current guarded fixtures. Completed implementation remains distinct from app acceptance; this item concerns deterministic test teardown only. No product guard was weakened.

Pinned Node 22: committed 751b80c snapshot full PWA 152 files/2211 tests pass; current three End files (End.test.tsx, End.finish.test.tsx, End.receipts.test.tsx) 31/31 pass, log /private/tmp/strength-end-isolation-reconcile.log. Fixture owner/lifetime waits landed in ecbd42d. Live feedback read-only refresh 2026-10-04 09:32:29 UTC: 54 rows, all source-indexed, no new UUIDs, none marked resolved in production; artifact docs/audits/artifacts/2026-10-04-feedback-refresh.json.

Pending: Reopen this ID if the pinned combined run fails again with current fixture evidence. No phone gate applies to a test-only isolation finding; product acceptance stays on its respective issue.

## BE-106

Fresh npm advisory evidence reproduced affected Vitest mocker, brace-expansion and fast-uri versions. Upgrade to the supported patched Vitest4.1.11 and compatible transitive fixes; explicit pendingSets reset prevents an old test fixture from surviving between cases under the new runner. No production route or guard changed.

Fresh npm audit baseline: 4 affected packages (2 high,2 moderate); official maintainer advisory GHSA-82fw-gwwq-j7x9 names4.1.11 first maintained patched version and Node22/Vite6 peers supported. Isolated patched npm audit: zero; production-only audit: zero. Node22 patched full PWA155files2236tests pass and production build passes. Initial patched run exposed25 old Session focus fixture failures; explicit per-case pendingSets reset then full green. Artifacts docs/audits/artifacts/2026-10-04-dependency-audit-before.json and -after.json; logs /private/tmp/strength-dependency-patch-tests-v2.log, /private/tmp/strength-dependency-build.log.

Pending: Hosted CI install/test/build with patched lockfile; no installed phone acceptance required for the test-runner upgrade. Shared local node_modules is still the prior runner while in-flight agents finish; final clean install is isolated.

## HEALTH-CHECKIN-MEMORY-RETRY

Owner-stamped durable client retry and exact server source leases now separate a saved check-in from its later coach-memory update. The server reserves the complete prompt bound using full owner SQL usage, then commits facts, actual usage and exact source completion together. Source edits/expired claims roll back the whole receipt. Clients cannot forge extraction markers; metadata-only service updates preserve note LWW.

Client Node22 focused6files128tests pass, including503 recovery across process replacement/cache owner change,429 delay,403 retryable disabled-coach contract, oversized413 reason, identity ABA, later ACK coalescing and owner-only visible retry. Genuine RED: legacy public API ignored503;403contract test blocked retry; real set-note LWW initially suppressed service claim. Coach Deno full suite54/54 pass. Real PostgreSQL/PGlite replay asserts1501usage-row aggregate+reserved weight,exact budget boundary,foreign refund refusal,generating held,atomic fact/usage/stamp rollback on expiry/text mismatch,exact receipt replay and rejection of changed receipt,zero-fact set-note completion,authenticated marker/lease refusal. Logs /private/tmp/strength-health-paired-client-green.log, /private/tmp/strength-memory-server-reviewed.log, /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review fixed retryable403 and client metadata forgery before approval.

Pending: Deploy both PWA and coach/migrations; disposable provider/service and installed-phone retry acceptance. Legacy pre-lease stamps require an evidenced recovery list; BE118 processed-note re-extraction policy remains unresolved. Existing normal chat reservations carry zero token bounds, so this closes serialized extraction admission, not a hard cap across concurrent new chat spend. Unknown provider spend remains held, never refunded blindly.

## BE-049

Owner-stamped durable client retry and exact server source leases now separate a saved check-in from its later coach-memory update. The server reserves the complete prompt bound using full owner SQL usage, then commits facts, actual usage and exact source completion together. Source edits/expired claims roll back the whole receipt. Clients cannot forge extraction markers; metadata-only service updates preserve note LWW.

Client Node22 focused6files128tests pass, including503 recovery across process replacement/cache owner change,429 delay,403 retryable disabled-coach contract, oversized413 reason, identity ABA, later ACK coalescing and owner-only visible retry. Genuine RED: legacy public API ignored503;403contract test blocked retry; real set-note LWW initially suppressed service claim. Coach Deno full suite54/54 pass. Real PostgreSQL/PGlite replay asserts1501usage-row aggregate+reserved weight,exact budget boundary,foreign refund refusal,generating held,atomic fact/usage/stamp rollback on expiry/text mismatch,exact receipt replay and rejection of changed receipt,zero-fact set-note completion,authenticated marker/lease refusal. Logs /private/tmp/strength-health-paired-client-green.log, /private/tmp/strength-memory-server-reviewed.log, /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review fixed retryable403 and client metadata forgery before approval.

Pending: Deploy both PWA and coach/migrations; disposable provider/service and installed-phone retry acceptance. Legacy pre-lease stamps require an evidenced recovery list; BE118 processed-note re-extraction policy remains unresolved. Existing normal chat reservations carry zero token bounds, so this closes serialized extraction admission, not a hard cap across concurrent new chat spend. Unknown provider spend remains held, never refunded blindly.

## BE-050

Owner-stamped durable client retry and exact server source leases now separate a saved check-in from its later coach-memory update. The server reserves the complete prompt bound using full owner SQL usage, then commits facts, actual usage and exact source completion together. Source edits/expired claims roll back the whole receipt. Clients cannot forge extraction markers; metadata-only service updates preserve note LWW.

Client Node22 focused6files128tests pass, including503 recovery across process replacement/cache owner change,429 delay,403 retryable disabled-coach contract, oversized413 reason, identity ABA, later ACK coalescing and owner-only visible retry. Genuine RED: legacy public API ignored503;403contract test blocked retry; real set-note LWW initially suppressed service claim. Coach Deno full suite54/54 pass. Real PostgreSQL/PGlite replay asserts1501usage-row aggregate+reserved weight,exact budget boundary,foreign refund refusal,generating held,atomic fact/usage/stamp rollback on expiry/text mismatch,exact receipt replay and rejection of changed receipt,zero-fact set-note completion,authenticated marker/lease refusal. Logs /private/tmp/strength-health-paired-client-green.log, /private/tmp/strength-memory-server-reviewed.log, /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review fixed retryable403 and client metadata forgery before approval.

Pending: Deploy both PWA and coach/migrations; disposable provider/service and installed-phone retry acceptance. Legacy pre-lease stamps require an evidenced recovery list; BE118 processed-note re-extraction policy remains unresolved. Existing normal chat reservations carry zero token bounds, so this closes serialized extraction admission, not a hard cap across concurrent new chat spend. Unknown provider spend remains held, never refunded blindly.

## BE-111

Owner-stamped durable client retry and exact server source leases now separate a saved check-in from its later coach-memory update. The server reserves the complete prompt bound using full owner SQL usage, then commits facts, actual usage and exact source completion together. Source edits/expired claims roll back the whole receipt. Clients cannot forge extraction markers; metadata-only service updates preserve note LWW.

Client Node22 focused6files128tests pass, including503 recovery across process replacement/cache owner change,429 delay,403 retryable disabled-coach contract, oversized413 reason, identity ABA, later ACK coalescing and owner-only visible retry. Genuine RED: legacy public API ignored503;403contract test blocked retry; real set-note LWW initially suppressed service claim. Coach Deno full suite54/54 pass. Real PostgreSQL/PGlite replay asserts1501usage-row aggregate+reserved weight,exact budget boundary,foreign refund refusal,generating held,atomic fact/usage/stamp rollback on expiry/text mismatch,exact receipt replay and rejection of changed receipt,zero-fact set-note completion,authenticated marker/lease refusal. Logs /private/tmp/strength-health-paired-client-green.log, /private/tmp/strength-memory-server-reviewed.log, /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review fixed retryable403 and client metadata forgery before approval.

Pending: Deploy both PWA and coach/migrations; disposable provider/service and installed-phone retry acceptance. Legacy pre-lease stamps require an evidenced recovery list; BE118 processed-note re-extraction policy remains unresolved. Existing normal chat reservations carry zero token bounds, so this closes serialized extraction admission, not a hard cap across concurrent new chat spend. Unknown provider spend remains held, never refunded blindly.

## BE-061

Registration is serialized and limited to10 active devices per owner; each invocation sends at most50 endpoints at concurrency3. Stable per-device receipts, exact parent leases and bounded retries preserve successes and terminal unknown acceptance instead of blindly resending. Remaining TTL uses the original rest deadline. Cancelled known attempts retain their result; expired unknown closed attempts are reaped as ambiguous. Push requests reject redirects after endpoint validation.

Deno full affected push index+lib suite28/28 and check pass; redirect default-follow regression genuinely failed before redirect:error. Node22 full PostgreSQL/PGlite replay passes real private-table/RPC privileges,10-device cap+refresh/reassignment,exact claims+cleared/cancelled/expired guards,50-of55 legacy pages,truthful55-device expiry count,provider-start deadline,cancelled known result,once-only bounded ambiguous reaper+NULL-limit refusal. Real RPC calls exposed missing max(uuid) and ambiguous subscription_id in mocked-only code; fixed ordered UUID cursor and named conflict constraint. Logs /private/tmp/strength-push-delivery-reviewed.log and /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review caught deadline and cancelled receipt gaps before completion.

Pending: Apply migration/deploy push service and use a disposable supported endpoint/installed-phone acceptance for429/5xx retries,real concurrent workers and sweep scheduling. PGlite sequential interleavings are not overlapping PostgreSQL transaction proof. Provider acceptance before worker death is terminal ambiguous, never promised exactly-once; concurrency cap is per invocation, not global across workers. Legacy owners above10 are paged or visibly expired, not silently truncated.

## BE-062

Registration is serialized and limited to10 active devices per owner; each invocation sends at most50 endpoints at concurrency3. Stable per-device receipts, exact parent leases and bounded retries preserve successes and terminal unknown acceptance instead of blindly resending. Remaining TTL uses the original rest deadline. Cancelled known attempts retain their result; expired unknown closed attempts are reaped as ambiguous. Push requests reject redirects after endpoint validation.

Deno full affected push index+lib suite28/28 and check pass; redirect default-follow regression genuinely failed before redirect:error. Node22 full PostgreSQL/PGlite replay passes real private-table/RPC privileges,10-device cap+refresh/reassignment,exact claims+cleared/cancelled/expired guards,50-of55 legacy pages,truthful55-device expiry count,provider-start deadline,cancelled known result,once-only bounded ambiguous reaper+NULL-limit refusal. Real RPC calls exposed missing max(uuid) and ambiguous subscription_id in mocked-only code; fixed ordered UUID cursor and named conflict constraint. Logs /private/tmp/strength-push-delivery-reviewed.log and /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review caught deadline and cancelled receipt gaps before completion.

Pending: Apply migration/deploy push service and use a disposable supported endpoint/installed-phone acceptance for429/5xx retries,real concurrent workers and sweep scheduling. PGlite sequential interleavings are not overlapping PostgreSQL transaction proof. Provider acceptance before worker death is terminal ambiguous, never promised exactly-once; concurrency cap is per invocation, not global across workers. Legacy owners above10 are paged or visibly expired, not silently truncated.

## BE-065

Registration is serialized and limited to10 active devices per owner; each invocation sends at most50 endpoints at concurrency3. Stable per-device receipts, exact parent leases and bounded retries preserve successes and terminal unknown acceptance instead of blindly resending. Remaining TTL uses the original rest deadline. Cancelled known attempts retain their result; expired unknown closed attempts are reaped as ambiguous. Push requests reject redirects after endpoint validation.

Deno full affected push index+lib suite28/28 and check pass; redirect default-follow regression genuinely failed before redirect:error. Node22 full PostgreSQL/PGlite replay passes real private-table/RPC privileges,10-device cap+refresh/reassignment,exact claims+cleared/cancelled/expired guards,50-of55 legacy pages,truthful55-device expiry count,provider-start deadline,cancelled known result,once-only bounded ambiguous reaper+NULL-limit refusal. Real RPC calls exposed missing max(uuid) and ambiguous subscription_id in mocked-only code; fixed ordered UUID cursor and named conflict constraint. Logs /private/tmp/strength-push-delivery-reviewed.log and /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review caught deadline and cancelled receipt gaps before completion.

Pending: Apply migration/deploy push service and use a disposable supported endpoint/installed-phone acceptance for429/5xx retries,real concurrent workers and sweep scheduling. PGlite sequential interleavings are not overlapping PostgreSQL transaction proof. Provider acceptance before worker death is terminal ambiguous, never promised exactly-once; concurrency cap is per invocation, not global across workers. Legacy owners above10 are paged or visibly expired, not silently truncated.

## BE-069

Registration is serialized and limited to10 active devices per owner; each invocation sends at most50 endpoints at concurrency3. Stable per-device receipts, exact parent leases and bounded retries preserve successes and terminal unknown acceptance instead of blindly resending. Remaining TTL uses the original rest deadline. Cancelled known attempts retain their result; expired unknown closed attempts are reaped as ambiguous. Push requests reject redirects after endpoint validation.

Deno full affected push index+lib suite28/28 and check pass; redirect default-follow regression genuinely failed before redirect:error. Node22 full PostgreSQL/PGlite replay passes real private-table/RPC privileges,10-device cap+refresh/reassignment,exact claims+cleared/cancelled/expired guards,50-of55 legacy pages,truthful55-device expiry count,provider-start deadline,cancelled known result,once-only bounded ambiguous reaper+NULL-limit refusal. Real RPC calls exposed missing max(uuid) and ambiguous subscription_id in mocked-only code; fixed ordered UUID cursor and named conflict constraint. Logs /private/tmp/strength-push-delivery-reviewed.log and /private/tmp/strength-memory-delivery-db-reviewed.log. Independent Luna review caught deadline and cancelled receipt gaps before completion.

Pending: Apply migration/deploy push service and use a disposable supported endpoint/installed-phone acceptance for429/5xx retries,real concurrent workers and sweep scheduling. PGlite sequential interleavings are not overlapping PostgreSQL transaction proof. Provider acceptance before worker death is terminal ambiguous, never promised exactly-once; concurrency cap is per invocation, not global across workers. Legacy owners above10 are paged or visibly expired, not silently truncated.

## PL-HISTORY-SELECTION

The current Record design retains an explicitly selected exercise after its final set is voided. It shows the intentional empty detail and keeps a visible Record return control. Reproduced online and offline without automatically selecting another exercise, so the historical selection-reset finding is superseded. No product patch is needed.

Current Node22 History.record.test.tsx31/31 pass, including two new final-set-void cases asserting durable void admission,pending void filtering,selected Back Squat heading,Nothing logged yet and return to Record online/offline. Real IndexedDB bodyweight cache replacement regression1/1 also passes and now permanently tracks the corrected same-source-id replacement behavior from7deccb8. Log /private/tmp/strength-history-selection-green.log.

Pending: Installed-phone usability acceptance remains separate; reopen this ID only if current explicit detail/empty state or return control fails. This is not evidence of other historical queue incidents.

## BE-008

Reproduced the two-write ownership race by interleaving an authenticated competing claim before the MCP owner insert. Replaced the split writes with a service-only ordinary invoker transaction; independent review found no blocker.

Local PGlite red interleaving allowed the competing owner; green RPC rolls invalid-owner inserts back and refuses competing claims with foreign SELECT empty. Permanent validate-db assertion passes. MCP 272/272 tests and deno check pass. Sequential SQL evidence does not claim overlapping Postgres backend validation.

Pending: Hosted migration rollout and disposable real-service acceptance remain pending.

## BE-058

Reproduced unbounded stored prior turn text despite the 20-pair row cap. Bounded older UTF-8 text to 64 KiB as a contiguous suffix of complete pairs and expose omission in SSE and the corresponding persisted answer notice. Independent Luna review found no blocker.

Synthetic stored history reproduced 720060 prior bytes before the fix. Coach thread regressions prove whole-pair newest-suffix selection, multibyte counting and unchanged current turn. PWA SSE and CoachSheet tests pass 40/40, full coach tests 55/55, deno check and forced PWA typecheck pass. Notice is validated, delivered once, persisted per answer, and stale turn callbacks are ignored. Byte budget does not promise a model token cap.

Pending: Hosted coach rollout and real-device conversation acceptance remain pending; existing current-turn/attachment constraints are unchanged.

## PL-CREATE-ATOMIC

Creation now commits parent, days and prescriptions together, with parent locks before day-index allocation and durable owner-scoped operation receipts. PWA saves exact pending payloads; MCP repeat recovers its receipt before source/history reads. Independent review approved after fixing source-deletion replay.

Focused Node22 plan/recovery tests 17/17 and forced PWA typecheck pass; MCP upsert/repeat 10/10 pass. Permanent full-chain PGlite tests prove default-parent/day/prescription rollback, whole multi-day rollback retaining prior draft, exact replay after template deletion without resurrection, changed UUID requests refused, service-only MCP and receipt ACLs, owner scope, stable parent allocation and repeat lookup before source preflight. Full validate-db passes. SQL execution is sequential PGlite; overlapping real Postgres transactions remain a separate service gate.

Pending: Hosted migrations, real concurrent Postgres callers and installed-phone recovery remain pending. MCP ambiguous retries require the caller-supplied stable operation_id; omission creates a fresh operation and cannot promise replay.

## BE-018

Creation now commits parent, days and prescriptions together, with parent locks before day-index allocation and durable owner-scoped operation receipts. PWA saves exact pending payloads; MCP repeat recovers its receipt before source/history reads. Independent review approved after fixing source-deletion replay.

Focused Node22 plan/recovery tests 17/17 and forced PWA typecheck pass; MCP upsert/repeat 10/10 pass. Permanent full-chain PGlite tests prove default-parent/day/prescription rollback, whole multi-day rollback retaining prior draft, exact replay after template deletion without resurrection, changed UUID requests refused, service-only MCP and receipt ACLs, owner scope, stable parent allocation and repeat lookup before source preflight. Full validate-db passes. SQL execution is sequential PGlite; overlapping real Postgres transactions remain a separate service gate.

Pending: Hosted migrations, real concurrent Postgres callers and installed-phone recovery remain pending. MCP ambiguous retries require the caller-supplied stable operation_id; omission creates a fresh operation and cannot promise replay.

## BE-115

Current SQL already enforces the historical consequence. An unused dated day may become a dateless template; a day referenced by an open or ended session cannot leave the calendar. Reconciled as superseded, with no speculative product patch.

Full-chain owner-authenticated PGlite reproductions and permanent validate-db cases: flag-only dated conversion fails23514, unused flag+date-clear succeeds, open/ended referenced conversion fails55000. Full validate-db passes on the integrated source.

Pending: Reopen the same canonical ID if a hosted referenced day converts despite these guards; local proof does not establish real-service acceptance.

## BE-123 partial lifecycle boundary

Owner-authenticated local SQL reproduced direct reopening and timestamp rewriting. A blanket end-time freeze broke the established newer offline Finish path, and forbidding both terminal columns broke History cleanup of completed empty sessions. The reviewed partial guard therefore refuses reopening/start rewriting and raw end-only changes while preserving ordered Finish, History discard and late-set restoration.

Full validate-db passes, including same-value retries, newer Finish after automatic completion with independent RPE/notes preserved, and the explicit residual: existing owner grants still permit end plus an advancing watermark. BE-123 is decision, not completed_code. Choose the watermark contract or a stronger RPC-only privilege boundary before closing it. No hosted cleanup or migration was performed.

## Final CI route-suite coverage

Final exact-command verification exposed seven coach route tests requiring fake environment values, while CI still invoked bare deno test. The full coach suite passes 55/55 with --allow-env and no network permission. The notification suite also passes 28/28 with the same permission; CI previously selected lib/ only and skipped route regressions. CI and AGENTS.md now run both complete verified suites with only env permission. Existing deployment/config contracts pass 18/18. The stale September coach-coverage branch was inspected; current source already contained its bare test step, so this updates the existing suite rather than introducing a second copy.

## SS-TEST-ISOLATION

Fresh committed-dependency verification exposed an incomplete owner-listener mock and two assertions reading rendered state before asynchronous queue/route updates. Fixed only test harnesses, retaining all behavior and repair assertions; reviewed independently and by root.

Exact Node22.23.3 and committed Vitest4.1.11 in fresh isolated install: full PWA 159files/2263tests pass. Focused sessionSets+Outbox43/43 and route13/13 pass. Queue review awaits its derived seven-set snapshot; navigation waits for rendered route. Production build passed on the same product source (90ece18).

Pending: Remote CI and installed-phone/service acceptance remain pending. Local fixture reliability does not establish those gates.

## Final pinned verification

Product source `90ece18` was archived into a disposable checkout with a fresh committed lockfile install (Node 22.23.3, Vitest 4.1.11). After fixing only incomplete/async test harnesses, all 159 files and 2,263 PWA tests passed. Production build passed. Complete edge suites passed MCP 273, Coach 55, Push 28 and Endurance 9 with all entrypoint typechecks. Infrastructure 46 tests and all repository validators passed. CI now runs Coach and Push routes with environment access but no network permission.

The required lb/kg browser load-sync harness exited 0 and 182/182 captured operations replayed into 82 migrations, with 114 sets, no rejects, invariant violations or readback differences. All 23 mismatches were informational (13 source-to-loadable-grid drifts and10 intentionally refused invalid inputs). All 14 console entries were expected invalid-load refusals or deliberate offline receipt reads. Independent inspection preserved typed provenance rather than patching from a post-log screenshot without matching payload evidence.

Durable artifacts: [final receipt](artifacts/2026-10-04-remediation-final-verification.json), [browser report](artifacts/2026-10-04-remediation-live-report.json), [captured payloads](artifacts/2026-10-04-remediation-live-payloads.json), [SQL replay](artifacts/2026-10-04-remediation-live-replay.json), [edge command results](artifacts/2026-10-04-remediation-edge-verification.md), [infrastructure results](artifacts/2026-10-04-remediation-infra-verification.md).

Final register: 212 consequences completed in code or superseded, 17 reproduction/service-proof gates, 20 decisions and 19 deferred activation gates; 0 ordinary implementation tasks open. The counts split 506 intake records and do not describe 268 independently reproduced incidents. Hosted feedback remains unresolved until acceptance is proven. Fresh remote fetch still identifies origin/main `260fc91`. No push/deploy/live repair was performed.
