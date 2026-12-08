# Forward plan, 2026-12-08 (start here)

The single ordered plan for what happens next. Detail lives in the specs and in
Linear (team Strength Tracker, ST). This page orders the work and says who does
what. It replaces `2026-12-06-forward-plan.md`, which stays as history.

**Specs:**
- **Native apps:** `docs/superpowers/specs/2026-12-06-native-local-first-design.md`
- **Training engine:** `docs/superpowers/specs/2026-12-06-adaptive-training-design.md`
- **Training picture + coach state (newest):** `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`
- **Research behind it:** `docs/research/2026-12-07-unified-load.md`, `docs/research/2026-12-07-methods-evidence-fuelling.md`

**Ground rules:**
- Strength never waits on endurance work.
- The PWA gets fixes only.
- CI is unreliable: verify with the local commands in AGENTS.md, then the orchestrator merges.

## 1. Where things stand (in production)

| Area | State | Linear |
| --- | --- | --- |
| Deploy pipeline | Green. Migrations apply with `--include-all`. `main` needs a PR; merges are made after local verification. | ST-2 |
| Write contract (M2) | 16 server mutations. The PWA and iPhone write through them. Kill switch: delete a `mutation_versions` row. | ST-88 (M5 still open) |
| Strength engine | Roles, benchmarks, views, seasons, phases, gates, guardrails, listening/adaptation | ST-97, ST-98, ST-100 (in review), ST-103 |
| Coach | Context is built on the server. Coach drafts are confirmed in the app, with guardrail warnings and attestation. | ST-65, ST-88 |
| Garmin | Personal API ingest with full FIT, laps, streams, wellness and weight. Pulls from the Mac mini (Garmin refuses the cloud). Workouts, courses and maps go to the watch over USB. | ST-96, ST-99, ST-115 |
| Native | iPhone v0 on TestFlight (build 9, draft #43). StrengthCore is on main. The Mac shell runs on fixtures. | ST-89, ST-91 |
| Ops | Sentry code is wired; the DSN is not set. Nightly load-sync gate. View performance budgets. Advisor lints. | ST-71, ST-72, ST-82 |

## 2. Waiting on Colt (blocks the next steps)

| # | Action | Unblocks |
| --- | --- | --- |
| 1 | **Backfill Garmin history.** Run `scripts/garmin-mac/register.sh` with `coltbradley@gmail.com`, then `install.sh`, then `run.sh backfill`. Afterwards `supabase logout`. | Real data in every training view |
| 2 | **Test iPhone build 9 on the real account.** Sign in, log a session, use Fix last, Finish, ask the coach once. | Review and merge of #43; ST-89 done |
| 3 | **Pick the sync engine.** The spike (#55, ST-87) recommends (B): our own PostgREST pull. RLS stays the only read boundary; no replication slot. | ST-87 Swift half, then native offline sync |
| 4 | **Confirm the placeholder numbers** in spec 2026-12-07 §10: progression steps, zone thresholds, the 70% coverage cut, the gut-training steps. | TP-1 catalogue values |
| 5 | On the watch: check the "ST Double Dipsea" course and build PacePro from it. Choose a map source. | ST-115 close-out |
| 6 | Create the Sentry project and set the DSN (ST-71). Flip leaked-password protection (ST-117). | Error visibility |

## 3. Next, in order (agent work)

1. **Finish the in-flight PRs.** #71 (weekly continuity, annotations, debriefs) is being fixed after a merge with main.
2. **Training picture, server side** (ST-119). Start TP-1 to TP-5 (load, strength, legs/feel views, Today verdict), TP-6 (running intensity) and TP-13 (evidence tags) in parallel. They use separate migration ranges: 1100xx, 1200xx, 1300xx. Then TP-7 (allowed actions and progression table), then TP-8 (versioned coach state), then TP-9 (provenance and outcomes).
3. **iPhone to merge** (ST-89). Address what Colt's real test finds, review #43, merge. Then native Today/Week and Trends on the training-picture views (TP-14, TP-15, ST-101).
4. **Sync** (ST-87, after decision 3). The Swift client half of the chosen engine, then local-first reads in the iPhone and Mac apps.
5. **Close the old write paths** (ST-88 M5). Drain cutoff, then role-aware direct-write telemetry (ST-118), then a revoke migration.
6. **Fuelling and screening** (TP-10 to TP-12), after ST-111 lands.
7. **Mac with real data** (ST-91). Owner-scoped caches, `app_tz`, the Trends dashboard, Garmin USB from the app.
8. **Follow-ups as capacity allows:** ST-116 (Garmin), ST-118 (mutations), ST-135 (deferred dependency majors), ST-117.

## 4. Explicitly not now

- **Ratios and TSB/Form numbers.** ACWR, TSB/Form, per-athlete Banister fitting and composite readiness scores are refused (decisions 2026-12-07).
- **Nutrition.** No calorie or macro tracking.
- **Cycling and Apple Watch.**
- **PWA screen refactors.** The PWA is frozen to fixes.
