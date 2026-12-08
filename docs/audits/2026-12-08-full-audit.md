# Strength tracker full audit, 2026-12-08

Read-only audit: nothing was edited or deployed during it. Detailed reports from
the seven audit passes sit beside this file in `2026-12-08-full-audit/`
(A iPhone, B Mac and sync, C database, D edge functions, E PWA, F project
state, G external research). The raw test log is not committed (`*.log` is
gitignored); its results are in the "Clean results" table in section 5.
Paths under `/private/tmp/` in the pass reports were scratch copies on the
audit machine and are not in the repository.

Every finding is filed in Linear (team ST). Section 8 maps each finding to its
issue, and `docs/roadmaps/2026-12-08-forward-plan.md` orders them. Production
usage figures gathered during the audit are left out of this public copy.

## Scope pin

| Item             | Value                                                                                                                                                                |
| ---------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Code audited     | `origin/main` at `d8fb384` (2026-12-07 20:42 PT)                                                                                                                     |
| iPhone app       | draft PR #43, `claude/native-iphone-v0-b453d2` at `b3145ce` (47 commits behind main)                                                                                 |
| Sync server half | open PR #86, `feat/sync-pull` at `5da7641`                                                                                                                           |
| Production       | Supabase project, read-only queries and advisors at 2026-12-08 ~14:45 UTC                                                                                            |
| Tracker          | Linear team ST, GitHub PRs and Actions runs, read at the same time                                                                                                   |
| Not covered      | anything needing Xcode or a simulator (not installed here), real device behaviour, hosted write cost of the sync triggers, phone acceptance of the 212 October fixes |

## 1. The short version

The code is in good shape. Every test suite that ran passes (the Swift
`StrengthUI` package did not build without Xcode, so its 28 tests did not run),
production runs exactly
what is on `main`, and seven independent passes found no critical bug and no
cross-user read path. The architecture (RLS as the boundary, append-only sets
with voids, an idempotent mutation contract, TypeScript and Swift held to the
same 28,410 test vectors) is more rigorous than most commercial apps in this
category.

The new write path has never carried a real write in production. The 212 October fixes merged and deployed on
2026-12-06 and 2026-12-07 and were never phone-accepted (ST-3 to ST-6).

The engineering effort is going to the server, not to the apps you want. In
the last three days 70 PRs and 36 migrations merged (guardrails, seasons,
adaptation, Garmin, annotations, debriefs), while the iPhone app is an
unmerged, conflicting draft, the sync client is unwritten and the Mac app
shows fixtures. The forward plan's next agent work is 16 more server-side
training-picture issues plus fuelling and REDs screening.

Native distance, in agent-assisted working days (estimates, see section 4):

| Gate                                               | Work left                | Plus                                                                  |
| -------------------------------------------------- | ------------------------ | --------------------------------------------------------------------- |
| iPhone merged to main                              | 2 to 3 days              | the owner's real-account test of build 9                              |
| iPhone replaces the PWA for the lifter             | 8 to 12 more days        | the spec's four-week soak with zero lost sets                         |
| iPhone on the public App Store                     | 8 to 12 more days        | 1 to 2 weeks of review; a decision on account deletion vs append-only |
| Mac app, read-only on real data                    | about 5 days             | first Xcode build and signing                                         |
| Full local-first sync (Swift client + local store) | about 27 days (20 to 35) |                                                                       |
| Mac as a full daily driver per the spec            | about 25 more days       |                                                                       |

So an iPhone app a lifter can train on is two to three focused weeks away.
The full native spec (local-first, Mac parity) is roughly three months.

## 2. What exists and what is usable

### In production

| Area                 | State                                                                                                                                                       | Evidence                                   |
| -------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------ |
| Database             | All 119 migrations on `main` are applied in production, in the same set                                                                                     | `list_migrations` vs `supabase/migrations` |
| Edge functions       | `mcp-server`, `coach`, `push-alerts`, `endurance-sync` active, deployed 2026-12-08                                                                          | `list_edge_functions`                      |
| PWA                  | Deployed from `main`; later commits are docs-only                                                                                                           | F: deploy run 47976763491 on `1928289`     |
| Security advisors    | Leaked-password protection off (ST-117), too few MFA options, `pg_net` in `public`. The seven "RLS on, no policy" tables are the intended service-only ones | `get_advisors security`                    |
| Performance advisors | Only 92 unused-index notices, expected at this volume                                                                                                       | `get_advisors performance`                 |

### By workstream

| Workstream                                                           | State                                                                             | Anchor                                                 |
| -------------------------------------------------------------------- | --------------------------------------------------------------------------------- | ------------------------------------------------------ |
| Deploy pipeline                                                      | Done and deployed; ST-2 token fixed                                               | #39, #40, #50                                          |
| Mutation contract (M2)                                               | Done and deployed: 16 mutations, PWA writes through them                          | #46, #66                                               |
| M5 (revoke direct writes)                                            | Planned only; no drain cutoff, no telemetry, no revoke migration                  | ST-88, ST-118                                          |
| Strength engine (roles, benchmarks, seasons, guardrails, adaptation) | Done and deployed                                                                 | #34, #45, #49, #62, #65, #72                           |
| Training picture (TP-1 to TP-15)                                     | Spec merged, nothing built, 16 issues unassigned                                  | #79, ST-119                                            |
| Coach                                                                | Deployed, server-built context, draft confirm; unused since September             | #53, #64                                               |
| Garmin                                                               | Code deployed; real data waits on the owner backfill                              | #51, #52, #60, #75, #80                                |
| iPhone                                                               | Draft PR, CONFLICTING (one conflict, `docs/decisions.md`), no review, no Swift CI | #43, ST-89                                             |
| Mac                                                                  | Shell merged, hardcoded to `FixtureReads()`                                       | #61, #81, `native/Mac/Sources/StrengthMacApp.swift:21` |
| Sync                                                                 | Decision (B) merged; server half green in open PR; Swift client not started       | #84, #86, ST-136                                       |
| Ops                                                                  | Nightly load-sync gate green; Sentry wired but no DSN                             | ST-71, ST-72                                           |
| PWA                                                                  | Frozen to fixes                                                                   | forward plan                                           |

## 3. Is this the right implementation?

The core design is right, and I would keep all of it. Postgres RLS as the only
read boundary, append-only sets with voids, client UUIDs with idempotent
replay, the mutation envelope with a ledger, and cross-language vectors are
the correct answers to problems this project actually hit in production. The
iPhone write core follows the spec closely: a per-account GRDB log with
`synchronous=FULL`, one envelope per row, identity re-checked before every
send, foreign or unknown identity held, and ports of `classify` and `deadKind`.

Sync option (B), our own pull over PostgREST, is the right call for this
project. PowerSync would add a second permission model (its sync streams
mirror RLS rather than read through it). The server half handles the classic
trap correctly: it serves only below `pg_snapshot_xmin`, so a transaction
that commits out of order is not skipped. B's pass reproduced it on real
Postgres 17 with 20 of 20 tests green.

The problem is sequencing, not design. Three things stand out:

1. Server scope is outrunning every client. Injury and adaptation proposals
   have no PWA screen, the Mac reads fixtures, and the iPhone is unmerged.
   Each new server layer (training picture, fuelling, REDs) is more surface
   the native apps must eventually render and port, for a handful of users.
2. The acceptance loop is missing. "Done" in Linear means code merged:
   ST-91 is Done while its exit criterion is false, and ST-71, ST-96 and
   ST-82 are Done with their owner halves open. The 212 fixes were never
   checked on a phone. The native spec's own M4 exit gate is "two lifters
   train four weeks with zero lost or rejected sets", and that soak has not
   started.
3. Full local-first sync is the single largest native item (about 27 days)
   and it does not change whether the lifter can log a set in a basement.
   The iPhone already has a durable local mutation log and fetch-and-cache
   reads. Ship on that, then build local-first reads. One limit: a plan never
   opened online is not on the phone, so fetch-and-cache needs the day opened
   once with signal. The owner has since put sync in scope beside the parity
   work (recommendation 7), and the other lifters move only after it lands.

The Mac plan is sound as a read-only analysis app first (B and G agree), and
native SwiftUI over Catalyst matches current guidance.

## 4. Native iPhone and Mac: the gap in detail

### iPhone (PR #43)

Present: email-OTP sign-in with Keychain tokens, Today and the week strip,
the live session (Focus and List) with receipts, Fix last with the void held
behind its replacement, ramps, per-session unit, rest timer with a Live
Activity and one notification per rest, set notes, skips at Finish, Finish
with session RPE, queue sheet with Retry and Export, plan editor and
templates (online, through `apply_mutation`), coach chat with attachments and
draft confirm, check-ins and injury episodes.

Partial: supersets (see A-5), history capped at 60 sessions, settings limited
to unit, rest and the kill switch, coach output as plain text, reads are
fetch-and-cache rather than local-first.

Missing: session discard, orphan card and overnight sweep; bodyweight;
exercise prefs and plate or bar inventory (hardcoded at
`App/Sources/SessionModel.swift:530-533`); training max; custom exercise
creation; report a problem; HealthKit, APNs, widgets, App Intents; crash
reporting; account deletion; privacy manifest; AI consent.

Build: the Swift packages build and test with Command Line Tools (StrengthCore
8 tests and 28,410 vectors; the branch's Packages 77 tests), with an
intermittent `TestingMacros` toolchain flake. The app, widget and UITest
targets need Xcode, which is not on this Mac. Signing and the TestFlight
upload run from `native/scripts/archive.sh` on a machine with Xcode. There is
no Swift CI anywhere. The build number on TestFlight is unverified (the
README says 3, the forward plan says 9).

| Gate                              | Blocking items                                                                                                                                                                                                                                                                                |
| --------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Merge (2 to 3 days)               | the owner real-account run; merge main and rebuild; a macOS CI job; fix A-5 and A-6                                                                                                                                                                                                           |
| Daily driver (8 to 12 days)       | session lifecycle (discard, orphan, sweep); prefs, plates and load style; bodyweight, training max, history paging; check-ins onto mutations; background upload grace and crash reporting; local-first reads optional                                                                         |
| App Store (8 to 12 days + review) | account deletion (needs a decision, it collides with append-only); AI-sharing consent naming Anthropic (guideline 5.1.2(i), November 2025); `PrivacyInfo.xcprivacy`; reviewer login path for email-OTP; signup gating so open signups cannot spend the coach budget; metadata and screenshots |

For two users, TestFlight internal testing (up to 100 App Store Connect
users, no review) covers everything except a public listing. Decided on
2026-12-08 (ST-169): no public listing, so the App Store gate and its days are
dropped; see recommendation 6.

### Mac

Four panes (History, Lift trends, Season, Garmin placeholder), all on
fixtures. `PostgRESTAnalysisReads` exists and is unit-tested but nothing
instantiates it. Read-only on real data needs sign-in, a per-account disk
cache, `app_tz` in place of the Mac's zone, and fixes B-2, B-3 and B-5.
About 5 days.

### Sync

Server half (PR #86) is sound on ordering, RLS and retention. Fix before
merging: B-10 (state that ledger rows prove data only at the end of a pull
round, and pull `my_mutations` first), B-11 (add a server epoch and schema
version to the cursor so a restore or PITR cannot silently stall devices),
B-12 and B-14 (first-round retention stamp, refuse empty `p_streams`). The
Swift apply loop, Realtime on hosted Supabase, and hosted trigger cost are
unmeasured.

### Porting

StrengthCore fidelity is clean (no Swift rounding, string or regex shortcuts
outside `JSNumber`). 10 of 32 spec-listed TypeScript modules are touched,
about 36% of 5,130 lines; 5 are complete. Everything the session screen and
plan editor need beyond load maths (`entries`, `sections`, `sessionOrder`,
`loadStyle`, `setReceipt`, the 1,766-line settings registry) is not started.
The iPhone app re-implemented some of it inline instead (A-5).

## 5. Evidence backlog

No critical findings. Severity reflects impact times likelihood for this
deployment (two accounts, open signup). IDs map to the detailed reports.

### High

| ID  | Where                 | Failure and consequence                                                                                                                                            | Evidence                                                                                  | Verify                                                       |
| --- | --------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------- | ------------------------------------------------------------ |
| A-1 | iPhone, account flows | No in-app account deletion while the app creates accounts (`shouldCreateUser: true`, `AppModel.swift:228`). App Store rejection under 5.1.1(v). Blocks gate 3 only | grep finds no deletion path; decision exists at `docs/decisions.md:4229` with no endpoint | a deletion flow exists end to end                            |
| A-3 | iPhone coach          | Training, injury and check-in text goes to Anthropic with no disclosure or opt-in. Rejection under 5.1.2(i). Gate 3                                                | coach sends context; no consent screen in `App/Sources`                                   | first-run consent naming Anthropic and data classes          |
| A-2 | iPhone bundle         | No `PrivacyInfo.xcprivacy` while UserDefaults (a required-reason API) is used (`AppModel.swift:320`, `RestController.swift:27`). Upload rejection. Gate 3          | `find` shows manifests only in dependencies                                               | manifest present and accepted at upload                      |
| A-6 | iPhone session        | No session discard, orphan card or sweep. An accidental Start can only be finished, marks the planned day DONE and pollutes history. Gate 2                        | only coach-draft discard exists in the UI; the `discard_session` envelope is never called | discard from the session screen; server-confirmed empty rule |
| B-1 | Mac                   | No sign-in; `MacRootView(reads: FixtureReads(), usingFixtures: true)`                                                                                              | `StrengthMacApp.swift:21`                                                                 | real account shows real history                              |

### Medium

| ID            | Where                                                                                                       | Failure and consequence                                                                                                                                                                                                                                                                                                                                    | Evidence                                                                                                                                                                         | Verify                                                                        |
| ------------- | ----------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------- |
| C-1 (= D-1)   | RLS on `sets`, `prescriptions`, `training_maxes`, `exercise_notes`, `session_skips`; `mutations.log_set_v1` | Inserts accept another user's private custom exercise id. Ids are slugs from the name (`manage_exercises.ts:170`), so guessable. Gives an existence oracle, blocks the owner's `delete_exercise`, and service-role readers (`get_recent_sessions.ts:186`, `lib/lastTime.ts:270`) would print the private name into the attacker's coach context (inferred) | probe `p2.mjs` rerun by the orchestrator: inserts into `training_maxes`, `prescriptions`, `exercise_notes` succeed, owner delete fails 23503; `exercise_prefs` correctly refused | visibility check on the five tables and `log_set_v1`, as `exercise_prefs` has |
| C-2           | `mutations.is_server_fault`                                                                                 | After M5, a missing grant ("permission denied", 42501) is ledgered as a permanent rejection and replays as rejected after the grant is fixed. Latent until M5                                                                                                                                                                                              | probe: revoke, `void_set` rejected 42501, re-grant, same id still rejected                                                                                                       | classify permission-denied as retry; extend the M5 readiness test             |
| A-5           | iPhone `SessionModel.swift:216` and rest/advance logic                                                      | Superset round maths re-implemented; `isLast` ignores skipped members, so rest timing and advance can be wrong when a member is skipped. Breaks the "round maths lives in one place" rule; vectored `SessionFocus.swift` has zero call sites                                                                                                               | code read, confirmed by grep                                                                                                                                                     | call StrengthCore; scenario test with a skipped member                        |
| A-10, E-5     | iPhone check-ins, symptom episodes, plan adds; PWA program confirm and discard                              | Still direct table writes, and program confirm is missing from the M5 plan's direct-write inventory. The M5 revoke would break them                                                                                                                                                                                                                        | code and plan read                                                                                                                                                               | mutations exist for each, or the inventory lists them                         |
| A-14, B-7     | CI                                                                                                          | No Swift job anywhere, so TypeScript-to-Swift vector drift and iPhone regressions are unguarded                                                                                                                                                                                                                                                            | `.github/workflows`                                                                                                                                                              | macOS job runs `swift test` on vector or Swift changes                        |
| F-CI          | `deploy.yml`, ruleset                                                                                       | Deploy does not wait on CI and the ruleset has no required checks; 12 of the last 30 main pushes with red CI deployed. 40% of the last 100 CI runs failed, 32 of 40 from one wall-clock budget test (`view-perf.test.mjs`)                                                                                                                                 | `gh run list`                                                                                                                                                                    | deploy needs backend CI; view-perf retries or uses relative budgets           |
| B-10          | sync contract (PR #86)                                                                                      | Ledger row can arrive before its data (separate stream group, or compaction plus a page boundary). A client dropping its overlay on ledger arrival briefly hides the lifter's own accepted edit                                                                                                                                                            | demonstrated with `p_limit=1` on Postgres                                                                                                                                        | contract states the end-of-round rule; Swift client follows it                |
| B-11          | sync cursor                                                                                                 | Bare `xid8` cursor, no epoch or schema version. After restore or PITR, xids rewind and devices silently stop receiving changes; a column added with a default writes no change entry                                                                                                                                                                       | reasoned, not reproduced                                                                                                                                                         | epoch and schema version in cursor; reset path tested                         |
| B-2, B-3, B-4 | Mac reads                                                                                                   | Trends cache key includes a second-precision `since`, so it never hits and grows without bound; cache keys carry no owner; "today" uses the Mac's zone, not `app_tz`                                                                                                                                                                                       | `StrengthMacApp.swift:105`, `PostgRESTAnalysisReads.swift:81`, `StrengthMacApp.swift:72`                                                                                         | fixed keys, owner-scoped store, `app_tz`                                      |
| D-2           | coach connector                                                                                             | `forget` and `update_memory` are on for the in-app coach with no ephemeral-token refusal, so injected text in a screenshot could delete or rewrite injury and constraint facts                                                                                                                                                                             | tool list vs `refuseIfEphemeral` call sites                                                                                                                                      | refuse for ephemeral tokens or disable at the connector                       |
| D-5           | `endurance-sync` `/upload`, `/poll`, `/backfill`                                                            | No allowlist, quota or rate limit with open signup: any account can store 25 MB per file repeatedly. Cost only, no cross-user impact                                                                                                                                                                                                                       | handler read                                                                                                                                                                     | per-user quota or allowlist                                                   |
| C-3           | `scripts/view-perf.mjs` dataset                                                                             | No rows for any December table, so views over activities, laps, wellness and proposals are timed on empty tables. Without `analyze`, three endurance views took ~3.2 s in a probe (18 ms with it); may bite after the Garmin backfill                                                                                                                      | probe with 700 activities, 1000 wellness days, ~9k laps                                                                                                                          | seed December tables in the perf dataset                                      |
| A-15          | iPhone loads                                                                                                | Non-default bars, stacks and plates present wrongly; stored loads stay correct                                                                                                                                                                                                                                                                             | `SessionModel.swift:530-533`                                                                                                                                                     | prefs-driven plate picture                                                    |
| A-17          | iPhone signup                                                                                               | Email-OTP only gives a reviewer no login path; open signup would reach the coach and its spend (inferred)                                                                                                                                                                                                                                                  | auth flow read                                                                                                                                                                   | demo account or review path; signup gate                                      |
| A-4           | iPhone                                                                                                      | No crash reporting, only `print`                                                                                                                                                                                                                                                                                                                           | grep                                                                                                                                                                             | Sentry or MetricKit wired                                                     |

### Low

C-4 duplicate delete of an already-gone row strands a "blocked" item;
C-5 race-debrief confirm has no advisory lock (second device gets 23505);
C-6 `client_mutations` has no retention; C-7 eligibility view counts
discarded duplicates (maybe intended); D-3 `update_exercise` on shared rows
open to any permanent token (BE-022, a recorded decision); D-4 `tzCache`
never expires (BE-037); D-6 Garmin Mac pull lock is 12 hours with no PID
check; D-7 Sentry messages can quote input; D-10 proposal tools have no cap;
D-11 the sweep secret passes through SQL text in setup scripts; D-12
unpinned `uv run --with fitdecode`; D-13 a throw before the coach `try`
leaves a token live for its 10-minute TTL; E-1 the PWA kill switch falls back
to direct writes (documented intent, `docs/decisions.md:4500`, but
`mutations.ts` says "HOLD"); E-2 the reference client in `mutations.ts`
treats every PostgREST error as retry and has no caller (a trap for ports);
E-3 hypothetical `undefined` field timestamps; E-4 wrong OutboxSheet copy for
server faults; E-6 coach context cannot see outbox sets; E-7 tonnage bypasses
`formatLoad`; E-8 render-time `todayLocalIso()` in Plan and TrainingMaxSheet;
A-7 to A-13 and A-16 (non-atomic identity read, blank cover after server
sign-out, log export in temp, `.timeSensitive` without entitlement, no
background upload grace, demo harness in Release, health-adjacent files in
iCloud backup); B-5 Mac history capped at 200 with an ~8.6 KB URL; B-12, B-13,
B-14 (first-round retention stamp, ~20 to 29% insert overhead on `sets`
locally, empty `p_streams`).

### Clean results

| Check                                                                                                      | Result                                                                                                                                          | Owner        |
| ---------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- | ------------ |
| validate-db (full migration chain in PGlite)                                                               | pass, 434 checks                                                                                                                                | C            |
| Migration arrival order vs filename order                                                                  | all 119 replayed both ways, zero schema differences, no collisions                                                                              | C            |
| RLS on every public table; insert policies pin `user_id`; no update or delete policy on append-only tables | clean (except C-1)                                                                                                                              | C            |
| SECURITY DEFINER functions                                                                                 | in `public`: `search_path` pinned, none executable by `anon` or `authenticated`. `mutations.apply` is the intended exception, in its own schema | C            |
| Views                                                                                                      | all 61 `security_invoker`, only `v_live_sets` reads `sets`, `app_tz(row user_id)` throughout                                                    | C            |
| MCP owner scoping                                                                                          | every `.from()`, `.rpc()` and write scoped by `db.ownerId`; `dbFor` per request                                                                 | D            |
| OAuth and coach token lifecycle                                                                            | client_id required; reservation before spend; revoke in `finally`                                                                               | D            |
| Deno suites                                                                                                | mcp-server 409, coach 86, push-alerts 30, endurance-sync 88, all pass; `deno check` clean                                                       | D            |
| PWA invariants                                                                                             | IndexedDB still version 1; `registerType: prompt`; no `dangerouslySetInnerHTML`; identity holding; correction ordering; replay idempotency      | E            |
| PWA suites                                                                                                 | typecheck clean, build ok, 168 files and 2,358 tests pass                                                                                       | orchestrator |
| Node suites                                                                                                | 282 of 282 (CI list), `check-selects` 1,177 columns, `check-invariants` 5 of 5, release ledger ok                                               | orchestrator |
| StrengthCore                                                                                               | 8 tests, 28,410 vectors pass; no JS-semantics violations in Sources                                                                             | A, B         |
| PR #86                                                                                                     | 20 of 20 tests on local Postgres 17                                                                                                             | B            |
| Coach model ids and "16 mutations"                                                                         | match AGENTS.md and the plan                                                                                                                    | D, F         |

### Overlap ledger

C-1 and D-1 merged: same subject (insert policies on sets and prescriptions),
same failure (no exercise-visibility check), same consequence; C reproduced it
with a probe, D inferred it from policy text. A-14 and B-7 merged (no Swift
CI). A-10 and E-5 are linked but distinct: both are M5 blockers, in different
clients. E-1 was downgraded from medium to low after reading the kill-switch
decision. F-CI and C-3 are linked: the view-perf test is both flaky and blind
to December tables.

## 6. Docs and tracker drift

ST-91 (Mac) is Done in Linear but its exit criterion is false. The forward
plan asks you to pick the sync engine, which #84 decided 90 minutes later. It
calls #71 "being fixed" (merged) and ST-100 "in review" (Done). The TestFlight
build number reads 3 in the README and 9 in the plan. `native/README.md` and
the parity ledger call StrengthStore and StrengthSync "not started" while
PR #43 holds a GRDB mutation log and upload worker. The native spec header
still says "Nothing is built yet". Release-ledger endurance-sync rows are
probably moot since Strava was replaced by Garmin. The intervals.icu deadline
reads 12-30 in the plan and 12-31 in ST-102. The issue register is as of
2026-10-03 and holds none of the December work.

## 7. Recommendations, in order

Updated after the audit with the owner's direction: the native apps replace
the PWA entirely and carry endurance and Garmin data as well as strength.

1. Prove the native write path on the real account (ST-145), then merge the
   iPhone app (ST-146 to ST-149). Every native gate depends on it.
2. Sequence server scope behind the screens that need it. Training-picture
   views that feed native Today and Week stay in; fuelling and REDs screening
   (TP-10 to TP-12) wait for the native endurance screens.
3. Fix the cheap integrity items before more writes land: C-1 (ST-137),
   C-2 (ST-150), A-5 and A-6 (ST-147, ST-148) before #43 merges.
4. Make CI trustworthy: fix the view-perf budget (ST-138), make deploy wait on
   backend CI (ST-66), add a macOS Swift job (ST-146).
5. Design before building endurance screens: how lifting and endurance share
   one app under a sticky block focus (ST-175), the Garmin activity, map and
   wellness views (ST-176), and the GPS route storage decision (ST-177).
6. Decided by the owner on 2026-12-08 (ST-169): no public listing and no
   sale. The app is for the owner, the second lifter and invited people,
   through TestFlight, so the App Store days in section 4 drop. Sign-up
   becomes invite-only (ST-173) and TestFlight needs a build cadence inside
   its 90-day expiry (ST-190).
7. Sync is in scope and should be invisible in use. Merge PR #86 after
   ST-164, and start the Swift sync client (ST-167) as soon as the iPhone app
   is merged, beside the parity work.
8. Reopen ST-91 (done) and resolve the issue register's role (ST-186).
9. Found after the audit, on review of the plan: nothing judged how logging a
   set feels on a real phone (ST-188); the owner should train on the iPhone
   early so real use orders the parity work (ST-187); and no backup or
   restore procedure exists (ST-189).

## 8. Finding to Linear

| Finding                                          | Issue                   | Milestone or project |
| ------------------------------------------------ | ----------------------- | -------------------- |
| C-1 (= D-1) private exercise id accepted         | ST-137                  | Foundations          |
| F-CI view-perf flake (GitHub #85)                | ST-138                  | Foundations          |
| F-CI deploy ignores CI                           | ST-66, ST-23 (comments) | Foundations          |
| C-3 perf dataset lacks December tables           | ST-139                  | Foundations          |
| D-2 coach forget and update_memory               | ST-140                  | Foundations          |
| D-5 endurance-sync quota                         | ST-141                  | Foundations          |
| D-6 Garmin pull lock                             | ST-142                  | Adaptive training    |
| D-3, D-4                                         | ST-20, ST-37 (comments) | Foundations          |
| D-7, D-8, D-10 to D-13                           | ST-183                  | Foundations          |
| E-1 to E-4, E-6 to E-8, coach draft confirm race | ST-184                  | Foundations          |
| C-5, C-6, C-7                                    | ST-185                  | Foundations          |
| Section 6 drift                                  | ST-186                  | Foundations          |
| Sentry DSN unset                                 | ST-143                  | Foundations          |
| Real-account test of the TestFlight build        | ST-145                  | M4a                  |
| A-14 (= B-7) no Swift CI                         | ST-146                  | M4a                  |
| A-5 superset skipped members                     | ST-147                  | M4a                  |
| A-6 discard, orphan, sweep                       | ST-148                  | M4a                  |
| #43 behind main and conflicting                  | ST-149                  | M4a                  |
| A-15 prefs, plates, load style                   | ST-153                  | M4b                  |
| Bodyweight, training max                         | ST-154                  | M4b                  |
| History paging, records, goals                   | ST-155                  | M4b                  |
| Custom exercises, demos, report a problem        | ST-156                  | M4b                  |
| Settings parity                                  | ST-157                  | M4b                  |
| Coach output rendering                           | ST-158                  | M4b                  |
| A-4 crash reporting                              | ST-159                  | M4b                  |
| A-7, A-8, A-9, A-11, A-12, A-16                  | ST-160                  | M4b                  |
| StrengthCore module ports                        | ST-161                  | M4b                  |
| HealthKit and APNs                               | ST-162                  | M4b                  |
| A-2 privacy manifest                             | ST-170                  | M4b                  |
| Lifters move off the PWA                         | ST-163                  | M4b                  |
| B-10 to B-14 sync server fixes                   | ST-164                  | M4c                  |
| Swift sync client                                | ST-167                  | M4c                  |
| B-1 Mac on fixtures                              | ST-165                  | M7a (ST-91 reopened) |
| B-2 to B-5 Mac reads                             | ST-166                  | M7a                  |
| First Mac build and signing                      | ST-168                  | M7a                  |
| C-2 permission denied ledgered                   | ST-150                  | M5 to M8             |
| A-10 (and E-5) remaining direct writes           | ST-151                  | M5 to M8             |
| C-4 duplicate delete                             | ST-152                  | M5 to M8             |
| Public listing or TestFlight only                | ST-169 (decided)        | TestFlight, invited  |
| A-1 account deletion                             | ST-171 (canceled)       | Dropped with listing |
| A-3 AI consent, as disclosure to invited people  | ST-172                  | M4b                  |
| A-17 signup gate, as invite-only sign-up         | ST-173                  | Foundations          |
| A-13 release hygiene                             | ST-174                  | M4b                  |
| TestFlight distribution and 90-day expiry        | ST-190                  | M4b                  |
| Owner trains on iPhone early                     | ST-187                  | M4b                  |
| Feel pass on the session screen                  | ST-188                  | M4b                  |
| Backup, restore drill, personal export           | ST-189                  | Foundations          |
| Focus-aware design frames                        | ST-175                  | E-G                  |
| Garmin views and map frames                      | ST-176                  | E-G                  |
| GPS route storage decision                       | ST-177                  | E-G                  |
| Route geometry                                   | ST-178                  | E-G                  |
| Native activity list and detail                  | ST-179                  | E-G                  |
| Native wellness views                            | ST-180                  | E-G                  |
| Garmin backfill                                  | ST-144                  | Adaptive training    |
| Spec §10 placeholders                            | ST-181                  | Adaptive training    |
| Watch map and PacePro check                      | ST-182                  | Adaptive training    |
