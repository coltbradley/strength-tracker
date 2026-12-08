# F-state: project-state reconciliation (origin/main d8fb384, 2026-12-08)

Evidence: git worktree audit-main; `gh pr/run` (repo coltbradley/strength-tracker); Linear team ST (136 issues, read-only, fully paginated). Production DB not queried (orchestrator). "Deployed" below = a green deploy.yml run whose diff included the code; actual prod state must be confirmed by the DB/readback.

## 1. Status by workstream

| Workstream | State | Anchor |
|---|---|---|
| Deploy pipeline | Done-and-deployed. ST-2 fixed (CLI pin #39, --yes #40, `db push --include-all` #50). 15 of the last 15 deploy runs are success except one cancelled (a18c0fc, superseded by f5d39af 1 min later) | deploy runs 47976763491 (1928289, last code deploy), 47974842164, 47755915513; ST-2 Done 12-07 |
| Mutation contract ST-88 M2 | Done-and-deployed: 16 mutations (apply_plan_edit, create_planned_workout, delete/edit/log_bodyweight, discard_session, finish_session, log_set, patch_session, set_exercise_note, set_exercise_pref, set_set_note, skip_entries, start_session, swap_day_order, void_set) in migrations 20261207010100/070100/070200; PWA writes through them (#66); server-built coach context (#64) | PRs #46 #66 #64 #37; deploy 47742486618 |
| ST-88 M5 (revoke direct writes) | Planned-only. No drain cutoff, no telemetry (ST-118 Backlog), no revoke migration. Linear In Progress though no M5 code exists | ST-88 In Progress, ST-118 Backlog; decisions.md:4401,4445 |
| Strength engine ST-97/98/100/103 | Done-and-deployed (#65 guardrails, #49 seasons, #45/#34 roles+views, #62+#72 listening). Forward plan still says ST-100 "in review"; Linear Done | deploys 47739108711, 47726034173, 47743754938, 47973287513 |
| Training picture ST-119, TP-1..15 (ST-120..134) | Planned-only. Spec merged (#79); zero TP migrations on main (no 1100xx/1200xx/1300xx files); all 16 issues Backlog, unassigned. ST-110/111/112 (continuity, annotations, debriefs) are the only adjacent shipped work (#71, deploy 47976763491) | `ls supabase/migrations`; ST-119..134 Backlog |
| Coach | Done-and-deployed: model `claude-sonnet-5` (coach/index.ts:96), Haiku `claude-haiku-4-5-20251001` for extraction (memory-extract.ts:61); confirm-draft in PWA (#53); coach_state versioning (TP-8) planned | code; PR #53 |
| Garmin ST-96/99/115/116 | Done in code and deployed (#51 foundation, #52 USB workouts, #60 courses/maps, #75 Mac-mini pull, #80 review round 4). Real data: NOT confirmed. Owner backfill not run per plan ("Waiting on Colt" #1); ST-94 (Garmin key/Starter application) still Todo; ST-105 (FIT over USB in Mac app) Backlog | PRs listed; ST-94 Todo; deploy 47974842164 |
| Native iPhone ST-89 | In PR, not merged. #43 is DRAFT, CONFLICTING, 23 commits, last updated 12-07 04:07Z (~27 h stale). Nothing iPhone-side exists on main (native/ has StrengthCore, StrengthUI, Mac only; StrengthStore and StrengthSync "Not started" in native/README.md) | PR #43; native/README.md |
| Mac ST-91 | Merged shell on fixtures (#61, #81). Linear says Done; exit criterion "every PWA training screen has a native equal" is far from met | ST-91 Done; native/README "Shell: history, trends, season, Garmin placeholder" |
| Sync ST-87/136 | ST-87 spike Done; decision (B) own PostgREST pull merged 12-08 04:42 (#84, decisions.md:5248). ST-136 server half in PR #86 (open, mergeable, CI green at 5da7641 after two red runs that were real parity-test failures). Swift client half planned-only | PR #86, #84; runs 47997235760, 47995571405, 47993212354 |
| Ops ST-71/72/82/117 | ST-72 nightly gate done (live-load-sync success 12-07, 12-08). ST-82 view budgets done (#58). ST-71 code wired, DSN not set (owner). ST-117 (leaked-password toggle) Backlog, owner | runs 48010155388, 47771875306; ST-117 Backlog |
| PWA | Frozen to fixes by plan; one real fix stream (#66 on mutations, #72, #82). 98/136 Linear issues open, 41 of them PWA-acceptance Todo from 2026-12-06 | forward plan "Ground rules" |

## 2. Is main deployed?

Yes for everything that touches pwa/ or supabase/. Last deploy: run 47976763491 (12-08 03:10Z) on 1928289 (#71): changes ok, migrations+edge functions success (applied 20261207100000/100100/100200, deployed mcp-server, coach, push-alerts, endurance-sync), "publish PWA" skipped (supabase-only diff). Commits after it (800e53f #83, c934969/d8fb384 #84) are docs only, path-filtered out by deploy.yml `paths:`. So origin/main d8fb384 == deployed code at 1928289. #86 (open) is not deployed. 12-07..12-08: 14 consecutive deploys success; one cancelled (a18c0fc, 47973319861) and covered by the next run. Caveat: I did not read the served build.json; orchestrator should confirm served_sha and that migration ledger matches 119 files.

ST-2 expired token: fixed. Done 12-07; deploys since #39/#40/#50 all pass. Main is protected: ruleset "Protect main" active (id 28896135) but, per setup-checklist step 4, installed WITHOUT required_status_checks, so CI is not a merge gate. Linear ST-66 "Protect main and make deploy run backend checks itself" is still Todo, and deploy.yml still says it does not wait on ci.yml because "GitHub Actions CI billing currently fails that workflow" (header comment). That rationale is stale: CI runs fine. ST-23/A-134 "deploy after failed CI" is therefore still real: 12 of 30 main pushes had red CI and deployed anyway (e.g. 47974842310/47974842164 for 6934246, 47973287495/47973287513 for 7fa7e06).

CI health (last 100 ci.yml runs, 12-07 00:59 to 12-08 05:49): 40 failures / 100 = 40%. PR 28/70, push 12/30. Causes from failed logs:
- 32/40: `scripts/view-perf.test.mjs` tests 266/267 "every view and read RPC is within its budget". Wall-clock thresholds in PGlite on shared runners, e.g. v_strength_fatigue_flags 1338.9 ms > 1200, v_adherence 1280 > 1200 (run 47974842310). Test itself ~110 s, whole job 10-15 min. Same code passes on rerun (47974842310 fail vs d8fb384 pass). This is a flaky timing assertion, not a regression signal.
- 7/40: validate-db "DB-6 ticks and holds" week-straddling fixture, runs 47972106740, 47866383487, 47868519498. Fixed by #82 (12-08 02:44); no DB-6 failures since.
- 1/40: unclassified (47731370703, logs show only a Node deprecation warning).
- Real failures are rare: #86's two red runs (parity/out-of-order tests) were genuine and fixed in 5da7641.
So "CI is unreliable" is accurate (40%) but ~80% is one fixable test; nobody has fixed it (ST-68 CI hygiene Todo). The forward plan's "verify with local commands, then the orchestrator merges" is a workaround for a single flaky budget test.

## 3. Drift (claims vs evidence)

1. Forward plan: "Pick the sync engine" (owner item 3, spike #55 recommends B). Already decided by #84 at 04:42Z, 1.5 h after the plan merged (#83 03:03Z). Plan stale on arrival.
2. Plan: "#71 is being fixed after a merge with main." #71 merged 03:10Z (12-08).
3. Plan table: ST-100 "in review". Merged #62 (12-07 03:38Z), follow-up #72 merged; Linear Done.
4. Plan: Mac "ST-91" listed as next work item 7 while Linear ST-91 (M7 native parity) is Done. Exit "every PWA training screen has a native equal" is false (native/README: shell only). Linear Done is wrong.
5. ST-71 (Sentry) Done in Linear, but plan says DSN not set. Done = code only; the observability goal ("incidents found by monitoring") is not met. Likewise ST-82 Done while ST-117 (its leaked-password half) is Backlog, ST-96 Done while real Garmin history not backfilled.
6. "iPhone v0 on TestFlight (build 9, draft #43)": not verifiable from the repo; no iPhone target/StrengthStore/StrengthSync on main; the TestFlight claim rests on a draft PR that conflicts with main. Treat as owner-asserted.
7. Spec 2026-12-06-native-local-first-design.md header: "Nothing is built yet." (StrengthCore, Mac shell exist). Adaptive spec: "Status: Proposed", yet ST-97/98/99/100/103 shipped. Both front matter say `status: active`.
8. Linear ST-66 (protect main) Todo vs active ruleset; ST-67 (Dependabot) Todo vs Dependabot running (4 Dependabot runs, #69/#76/#77 merged). Stale.
9. deploy.yml comment about CI billing vs CI running (above).
10. Coach model: AGENTS.md "claude-sonnet-5 at effort medium" matches coach/index.ts:96; Haiku id matches. No drift.
11. "16 server mutations": confirmed by migration inserts (16 names). No drift.
12. "Sentry DSN not set": consistent with checklist; can't verify prod secret.
13. Intervals key deadline: plan/checklist "before 2026-12-30", Linear ST-102 title "before 2026-12-31". Minor; ST-102 Done.
14. Release ledger/issue-register: A-74/75/76/139/140/141/156/157 (endurance sync, Strava-era) still `open` in the ledger; Linear ST-41..46, 48 Backlog as deferred. Strava/intervals dropped (plan section 5, ST-47 Canceled) and Garmin ingest replaced endurance-sync, so these likely moot but not closed. Register header reconciled 2026-10-03 at c3df56e; says "0 current open defects, 17 need reproduction, 20 need a choice". Linear Feedback project: ST-3..6 acceptance (212 items) Todo, untouched since 12-06 (only ST-3 touched 12-06 23:34).
15. A-137/A-138 (alert sweep) "needs live proof" in ledger; Linear ST-40 Todo; 12-07 owner-setup PRs #73/#74 aimed at the Vault/sweep secret. No evidence of closure on main.
16. 12-06 plan said ST-87 spike #55 draft "in review"; #55 closed, replaced by #86. Fine, but the plan names ST-136 only in the sync row.

## 4. Waiting on the owner

| Item | Since | Source |
|---|---|---|
| Garmin backfill via scripts/garmin-mac register/install/run backfill | 12-07 (PR #75 merge 05:23Z); blocks real data in every training view | plan 12-08 item 1 |
| Test iPhone build 9 with real account | 12-06 plan ("real sign-in not yet tried"), #43 draft since 12-07 00:38Z | plan items; PR #43 |
| Confirm placeholder numbers in spec 12-07 s10 (progression steps, zone thresholds, 70% coverage cut, gut-training steps) | 12-07 16:36Z (#79) | plan item 4 |
| Watch: check ST Double Dipsea course, build PacePro, pick a map source | 12-07 (#60) | plan item 5, ST-115 |
| Sentry project + DSN (ST-71) | 12-06 (checklist, forward plan 12-06) | plan item 6 |
| Leaked-password protection toggle, pg_net out of public (ST-117) | 12-07 01:55Z | ST-117 |
| ST-94 Garmin Starter application (about a month before workout push or second athlete) | 12-06 | ST-94 Todo |
| 20 owner decisions + 17 reproduction gates from PR #16, and phone acceptance of 212 fixes (ST-3..6) | 2026-10-03 register; Linear 12-06 | register, P-ST-62 (In Progress) |
| Sync engine pick | RESOLVED 12-08 04:42Z (#84) | decisions.md:5248 |

## 5. Coherence

Linear (136 issues): Feedback remediation 5 Done/41 Todo/2 Backlog; Deferred gates 18 Backlog/1 Canceled; Foundations 8 Done/5 Todo/7 Backlog; Native 6 Done/3 In Progress/3 Backlog/1 Canceled; Adaptive 17 Done/1 Todo/18 Backlog. Open: 98. In Progress: 3 (ST-88, ST-89, ST-136). All five projects are "Planned/Backlog/In Progress" with no target dates; no project is Completed.

In flight: 3 active specs (native 848 lines, adaptive 735, training-picture 710), 2 open PRs (#43 draft conflicting, #86), 1 plan page. Started-not-finished: native iPhone (#43), M5 revoke, Garmin real-data validation, sentry DSN, 212-fix acceptance.

Assessment:
- Throughput is real: 70 PRs merged in 3 days (12-06 to 12-08), strength engine, Garmin, mutations and guardrails all deployed, with a nightly load-sync gate and a fixed deploy. The server side is well ahead of every client.
- Biggest incoherence: the stated goal is native iPhone + Mac, but the only iPhone code is an unmerged, conflicting draft, the sync client (the thing that makes it usable offline) is unwritten, and the Mac app is fixtures. Meanwhile the next-in-order work (plan section 3 items 2, 6) is 16 more server-side TP issues plus fuelling/REDs screening for two real users. Native iPhone/Mac gets a single bullet (#3, #4, #7) behind three Linear issues (ST-101, 133, 134) in Backlog with no owner.
- Sequencing hazard: TP-1..15 server views are being started "in parallel" (3 migration ranges) while the iPhone has never been tested on a real account and the 212 shipped feedback fixes were never phone-accepted (ST-3..6 Todo). Acceptance debt is being outrun by new schema (119 migrations; 36 in 3 days).
- Parallel tracks: strength, Garmin/endurance, training picture, native, sync, mutation drain, PWA fixes, CI/ops. Seven concurrent tracks for one owner plus agents; Linear status lags (ST-91 Done wrongly; ST-66/67 Todo wrongly), so Linear cannot be trusted as the source for "what is done" without this kind of reconciliation. Linear Done on ST-71/96/91 means "code merged", not "works for the user".
- Cheap wins: relax or retry the view-perf budget test (explains ~80% of CI red) and make deploy depend on backend CI; close #43 or rebase it; reopen ST-91; update plan items 3 and ST-100/#71 text; set Sentry DSN.
