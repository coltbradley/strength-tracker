# Forward plan, 2026-12-08 (start here)

The native iPhone and Mac apps replace the PWA, and they carry endurance and
Garmin data as well as strength. This page orders the work. Linear (team
Strength Tracker, ST) holds status, detail and blockers. It replaces
`2026-12-06-forward-plan.md`, which stays as history, and was revised after the
full audit (`docs/audits/2026-12-08-full-audit.md`, finding-to-issue map in its
section 8).

**Specs:**

- **Native apps:** `docs/superpowers/specs/2026-12-06-native-local-first-design.md`
- **Training engine:** `docs/superpowers/specs/2026-12-06-adaptive-training-design.md`
- **Training picture and coach state:** `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`
- **Research behind it:** `docs/research/2026-12-07-unified-load.md`, `docs/research/2026-12-07-methods-evidence-fuelling.md`

## When someone says "keep working on this"

1. Finish any open PR from this plan first: review comments, CI, then merge
   after local verification.
2. Otherwise take the first item in section 3 that is not Done in Linear, whose
   blockers are Done, and that is not labelled `needs-colt`. Lanes A, B and C
   run in parallel; within a lane, go in order.
3. Design issues (ST-175, ST-176) are agent work up to the frames. The owner
   approves them before any screen is built from them.
4. If the next item in a lane waits on the owner, say which one (section 2)
   and move to the next lane.
5. Native app targets need Xcode. Swift packages build and test with Command
   Line Tools; app targets build on the Mac mini or in Swift CI once ST-146
   lands.
6. When an item lands, close it in Linear with the PR link. Edit this page
   only when the order changes.

## Ground rules

- **Native is the product.** The PWA gets fixes only. Once ST-163 moves every
  lifter off it, M8 (ST-92) shrinks it to its required surfaces.
- **Strength never waits on endurance**, and endurance never becomes a
  dependency of strength (AGENTS.md).
- **Server scope follows the screens.** A new view or table lands when a
  native screen in this plan needs it.
- **One app, two modalities, led by the block's focus** (ST-175). The app leans
  to the block lead, keeps the other modality visible, and never pops back on
  its own.
- **CI:** until ST-138 and ST-66 land, run the local commands in AGENTS.md
  before merging. Deploy does not wait on CI yet.

## 1. Where things stand (2026-12-08)

| Area                | State                                                                                                                                                                            | Linear                       |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------- |
| Deploy pipeline     | Pushing `main` deploys. Deploy does not wait on CI, and 40% of recent CI runs failed, 80% of them from one flaky perf test.                                                      | ST-66, ST-138                |
| Write contract (M2) | 16 server mutations; the PWA writes through them. The production ledger has never carried a real write. M5 (revoke direct writes) not started.                                   | ST-88, ST-118                |
| Strength engine     | Roles, benchmarks, seasons, phases, gates, guardrails, listening and adaptation: done and deployed.                                                                              | ST-97, ST-98, ST-100, ST-103 |
| Training picture    | Spec merged; TP-1 to TP-15 not started.                                                                                                                                          | ST-119                       |
| Coach               | Deployed, context built on the server, drafts confirmed in the app.                                                                                                              | ST-65                        |
| Garmin              | Personal API ingest from the Mac mini; workouts, courses and maps to the watch over USB. History backfill not run. No screen shows Garmin data, and no route geometry is stored. | ST-144, ST-176, ST-177       |
| iPhone              | Draft PR #43 on TestFlight, behind main and conflicting, no Swift CI. Build number unconfirmed (3 or 9).                                                                         | ST-89                        |
| Mac                 | Shell merged, runs on fixtures only.                                                                                                                                             | ST-91 (reopened)             |
| Sync                | Option (B) decided (#84). Server half in PR #86 needs fixes; Swift client not started.                                                                                           | ST-136                       |
| Ops                 | Sentry wired with no DSN. Leaked-password protection off.                                                                                                                        | ST-143, ST-117               |

## 2. Waiting on the owner

| #   | Action                                                                                                                                          | Unblocks                             |
| --- | ----------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------ |
| 1   | **ST-145** Run the current TestFlight build on the real account: a planned day, a correction, a superset with a skipped member, a note, Finish. | Merging the iPhone app (ST-149)      |
| 2   | **ST-144** Garmin backfill on the Mac mini (`register.sh`, `install.sh`, `run.sh backfill`), then `supabase logout`. Best after ST-142.         | Real data in every endurance view    |
| 3   | **ST-177** Decide GPS route storage (recommended: a simplified route per activity, owner-only, never sent to the coach).                        | Route geometry and maps              |
| 4   | **ST-175, ST-176** Review and approve the design frames once drafted.                                                                           | Every native endurance screen        |
| 5   | **ST-181** Confirm the training-picture placeholder numbers and answer spec §10.                                                                | TP-1 catalogue values                |
| 6   | **ST-143** Create the Sentry project and set the DSNs. **ST-117** Turn on leaked-password protection.                                           | Error visibility                     |
| 7   | **ST-169** Decide: public App Store listing or TestFlight only.                                                                                 | App Store readiness milestone        |
| 8   | **ST-182** Check a third-party map and on-watch PacePro on the Fenix.                                                                           | ST-115 close-out                     |
| 9   | **ST-163** Move each lifter onto iPhone with the PWA outbox drained.                                                                            | M4 exit (four weeks, zero lost sets) |
| 10  | **ST-85** Cancel it: the sync decision made it moot.                                                                                            | Tracker hygiene                      |

## 3. Next, in order (agent work)

### Lane A: native strength, the critical path

1. **M4a, merge the iPhone app.** ST-146 (Swift CI), ST-147 (superset skipped
   members through StrengthCore), ST-148 (discard, orphan card, sweep). Then
   ST-149: bring #43 up to main, fix its stale docs and merge, once ST-145 is
   done.
2. **M4b, iPhone replaces the PWA.** ST-161 (StrengthCore ports: entries,
   sections, sessionOrder, loadStyle, setReceipt) first, because later items
   call it. Then ST-153 (prefs, plates, load style), ST-154 (bodyweight,
   training max), ST-170 (privacy manifest), ST-159 (crash reporting), ST-160
   (hardening), ST-155 (history, records, goals), ST-157 (settings), ST-158
   (coach rendering), ST-156 (custom exercises, demos, report a problem),
   ST-162 (HealthKit, APNs).
3. Then the owner's cutover (ST-163) and the four-week exit for ST-89.

### Lane B: endurance and Garmin on native

1. **ST-142** Garmin pull lock, so the owner's backfill (ST-144) runs cleanly.
2. **ST-175** Design frames: one app for lifting and endurance, led by the
   block's focus. Leans to the lead, never forgets the other modality, never
   pops back. **ST-176** Garmin activity list, detail with map, laps, charts
   and wellness frames.
3. **ST-178** Route geometry from raw FIT and GPX, after ST-177.
4. **Training-picture views that native Today needs**, after ST-181: TP-1
   (ST-120), TP-2 (ST-121), TP-3 (ST-122), TP-4 (ST-123), TP-5 (ST-124), TP-6
   (ST-125), TP-13 (ST-132). Separate migration ranges, so they can run in
   parallel.
5. **Native endurance screens**, after ST-149 and the approved frames: ST-179
   (activity list and detail with the MapKit route), ST-180 (wellness), then
   TP-14 (ST-133) native Today and Week, TP-15 (ST-134) native Trends, and the
   rest of ST-101 (zones, phase timeline, receipts).
6. Later: ST-105 (Mac FIT import over USB), TP-7 to TP-9 (ST-126 to ST-128),
   then fuelling and REDs screening, TP-10 to TP-12 (ST-129 to ST-131).

### Lane C: foundations, small items to interleave

1. ST-137 (private exercise id accepted by five tables; security), ST-140
   (coach can forget memory with an ephemeral token), ST-138 (view-perf
   flake), then ST-66 (deploy waits on backend CI; also closes ST-23).
2. ST-141 (endurance-sync quota), ST-139 (perf dataset for December tables),
   ST-150 (permission denied must stay retryable before M5).
3. ST-183, ST-184, ST-185 (grouped low findings), ST-186 (docs drift and the
   issue register's role), ST-20, ST-37.

### After lane A exits, or when it is blocked

- **Mac on real data (M7a):** ST-165 (sign-in and real reads, reusing the
  iPhone's sign-in from ST-149), then ST-166 (read fixes) and ST-168 (signed
  build, Mac CI). Full Mac parity stays under ST-91.
- **Local-first sync (M4c):** ST-164 (server fixes), merge PR #86, then ST-167
  (Swift client).
- **Close the old write paths (M5):** ST-151 (remaining direct writes), ST-152,
  ST-118, then the revoke migration under ST-88.
- **App Store (only if ST-169 chooses a listing):** ST-171 (account deletion),
  ST-172 (AI consent), ST-173 (reviewer login, signup gate), ST-174 (release
  hygiene, listing).

## 4. Explicitly not now

- **Ratios and TSB/Form numbers.** ACWR, TSB/Form, per-athlete Banister fitting
  and composite readiness scores are refused (decisions 2026-12-07).
- **Nutrition tracking.** No calorie or macro tracking.
- **Cycling and Apple Watch.**
- **Writing PacePro files to the watch** (decisions 2026-12-07).
- **PWA screen work** beyond fixes.
