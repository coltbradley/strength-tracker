# Forward plan, 2026-12-08 (start here)

The native iPhone and Mac apps replace the PWA, and they carry endurance and
Garmin data as well as strength. This page orders the work. Linear (team
Strength Tracker, ST) holds status, detail and blockers. It replaces
`2026-12-06-forward-plan.md`, which stays as history, and was revised after the
full audit (`docs/audits/2026-12-08-full-audit.md`, finding-to-issue map in its
section 8).

**Who it is for (owner, 2026-12-08).** The owner, the second lifter, and a few
people the owner invites. It is not public and not for sale. It reaches phones
through TestFlight, sign-up is by invite, and there is no App Store listing
(`docs/decisions.md`, 2026-12-08). The bar is an excellent daily experience for
those people: most of what the PWA does is ported, and the apps sync without
anyone thinking about it.

**Specs:**

- **Native apps:** `docs/superpowers/specs/2026-12-06-native-local-first-design.md`
- **Training engine:** `docs/superpowers/specs/2026-12-06-adaptive-training-design.md`
- **Training picture and coach state:** `docs/superpowers/specs/2026-12-07-training-picture-and-coach-state.md`
- **Research behind it:** `docs/research/2026-12-07-unified-load.md`, `docs/research/2026-12-07-methods-evidence-fuelling.md`

## When someone says "keep working on this"

1. Finish any open PR from this plan that can proceed: review comments, CI,
   then merge after local verification. A PR that waits on something else
   does not hold the lanes: #240 (which supersedes #43) waits on ST-145.
2. Otherwise take the first item in section 3 that is not Done in Linear, whose
   blockers are Done, and that is not labelled `needs-colt`. Lanes A to D run
   in parallel; within a lane, go in order.
3. Some `needs-colt` issues have an agent half. Do that half and leave the
   owner's step: ST-175 and ST-176 (draft the frames; the owner approves them
   before any screen is built), ST-173 (client changes and the checklist; the
   PWA part can go now, the iPhone part after ST-149), ST-189 (dump script,
   restore drill, docs), ST-190 (scheduled build, expiry warning), ST-188
   (the measurements, where a device or simulator is available).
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
- **Port what worked.** The PWA's session screen, plan editor, history and
  settings are the reference. Native matches them, and beats them where the
  phone allows (lock screen, haptics, Live Activity). Once the owner trains on
  the iPhone (ST-187), real use sets the order of what is ported next.
- **Sync is in scope and should be invisible.** No refresh gesture, no launch
  spinner, everything readable offline (acceptance list in ST-167).
- **Invite-only.** No work is done for App Store review. Work that protects
  invited people's data (ST-173, ST-189, ST-172) stays.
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
| Garmin              | Personal API ingest from the Mac mini; workouts, courses and maps to the watch over USB. History backfill not run. Routes are stored (ST-178) once the backfill runs. Activity list, detail and wellness screens exist in StrengthUI and the Mac shell, on sample data (2026-12-22), and so do the Trends cards (ST-134). | ST-144, ST-179, ST-180       |
| iPhone              | PR #240 is #43 brought up to `main` (2026-12-22); it waits on ST-145. Swift CI tests its packages but does not compile the app itself.                                                                         | ST-89                        |
| Mac                 | Read-only on the signed-in account (ST-165, ST-166, 2026-12-22): history, endurance, body, trends, season. Plan editor and Garmin delivery not built.                            | ST-91 (reopened)             |
| Sync                | Option (B) decided (#84). Server half in PR #86 needs fixes; Swift client not started.                                                                                           | ST-136, ST-164, ST-167       |
| Access              | Sign-up is open and the iPhone app creates an account for any email. TestFlight is the only distribution; builds expire after 90 days.                                           | ST-173, ST-190               |
| Backups             | No backup or restore procedure is documented, and no restore has been tested.                                                                                                    | ST-189                       |
| Ops                 | Sentry wired with no DSN. Leaked-password protection off.                                                                                                                        | ST-143, ST-117               |

## 2. Waiting on the owner

| #   | Action                                                                                                                                          | Unblocks                             |
| --- | ----------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------ |
| 1   | **ST-145** Run the current TestFlight build on the real account: a planned day, a correction, a superset with a skipped member, a note, Finish. | Merging the iPhone app (ST-149)      |
| 2   | **ST-173** Turn off "Allow new users to sign up" in the Supabase dashboard; add people by invite from then on.                                  | Closes the open-signup risks         |
| 3   | **ST-144** Garmin backfill on the Mac mini (`register.sh`, `install.sh`, `run.sh backfill`), then `supabase logout`. Best after ST-142.         | Real data in every endurance view    |
| 4   | Pick the map under the route, and whether a human coach gets access: `docs/superpowers/specs/2026-12-22-topo-map-options.md`, `2026-12-22-human-coach-access-options.md`. | Maps; coach access                   |
| 5   | **ST-189** Check the Supabase backup schedule and whether point-in-time recovery is on; pick where the independent copy lives.                  | Backup and restore drill             |
| 6   | **ST-175, ST-176** Review and approve the design frames once drafted.                                                                           | Every native endurance screen        |
| 7   | **ST-181** Confirm the training-picture placeholder numbers and answer spec §10.                                                                | TP-1 catalogue values                |
| 8   | **ST-143** Create the Sentry project and set the DSNs. **ST-117** Turn on leaked-password protection.                                           | Error visibility                     |
| 9   | **ST-187** Train on the iPhone only, once ST-149, ST-153 and ST-154 land, and report every friction point.                                      | The order of the rest of M4b         |
| 10  | **ST-188** Sign off the ranked list from the feel pass on the session screen.                                                                   | Session-screen polish                |
| 11  | **ST-190** Choose internal or external TestFlight testers for each invited person.                                                              | Invited people getting the app       |
| 12  | **ST-182** Check a third-party map and on-watch PacePro on the Fenix.                                                                           | ST-115 close-out                     |
| 13  | **ST-163** Move the other lifters onto iPhone with the PWA outbox drained, after ST-167.                                                        | M4 exit (four weeks, zero lost sets) |
| 14  | **ST-85** Cancel it: the sync decision made it moot.                                                                                            | Tracker hygiene                      |

## 3. Next, in order (agent work)

### Lane A: native strength, the critical path

1. **M4a, merge the iPhone app.** ST-146 (Swift CI), ST-147 (superset skipped
   members through StrengthCore), ST-148 (discard, orphan card, sweep). Then
   ST-149: bring #43 up to main, fix its stale docs and merge, once ST-145 is
   done.
2. **M4b, first cut for the owner.** ST-161 (StrengthCore ports: entries,
   sections, sessionOrder, loadStyle, setReceipt) first, because later items
   call it. Then ST-153 (prefs, plates, load style) and ST-154 (bodyweight,
   training max). At that point the owner moves to the iPhone (ST-187).
3. **ST-188, the feel pass** on the session screen, on a real phone, as soon
   as ST-149 is merged: taps per set, one-handed reach, lock screen and Live
   Activity, haptics, receipts. Its ranked list becomes issues under ST-89.
4. **M4b, the rest.** The owner's reports from ST-187 and the ST-188 list go
   first each week. Otherwise: ST-159 (crash reporting), ST-160 (hardening),
   ST-155 (history, records, goals), ST-157 (settings), ST-158 (coach
   rendering), ST-156 (custom exercises, demos, report a problem), ST-162
   (HealthKit, APNs), ST-170 (privacy manifest), ST-190 (TestFlight for
   invited people, monthly builds, expiry warning), ST-172 (tell invited
   people what the coach sends and who can read it), ST-174 (demo harness out
   of Release builds).
5. Then the other lifters move (ST-163), once ST-167 has landed, and the
   four-week exit for ST-89. Until the local store exists, a plan never opened
   online is not on the phone, so the owner (ST-187) opens the day with signal
   before training offline.

### Lane B: sync and the Mac

Starts now; it does not wait for lane A to exit.

1. **ST-164** sync server fixes (end-of-round rule, cursor epoch and schema
   version, the rest of B-10 to B-14), then merge PR #86.
2. **ST-167** Swift sync client, as soon as ST-149 is merged: local store,
   pull engine, overlay, local read views, Broadcast ping. Its acceptance
   list is what "seamless" means. The iPhone's screens move from
   fetch-and-cache to the local store as it lands.
3. **Mac on real data (M7a):** ST-168 (first signed Mac build, Mac CI) can
   start now. ST-166 (read fixes) and ST-165 (sign-in and real reads) are
   built ahead of ST-149, with their own sign-in over the iPhone's design
   (`docs/decisions.md` 2026-12-22). The Mac adopts the ST-167 store
   when it exists. Full Mac parity stays under ST-91.

### Lane C: endurance and Garmin on native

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
   (activity list and detail; the route is a plain line until the owner
   picks a map, `docs/superpowers/specs/2026-12-22-topo-map-options.md`),
   ST-180 (wellness), then
   TP-14 (ST-133) native Today and Week, TP-15 (ST-134) native Trends, and the
   rest of ST-101 (zones, phase timeline, receipts).
6. Later: ST-105 (Mac FIT import over USB), TP-7 to TP-9 (ST-126 to ST-128),
   then fuelling and REDs screening, TP-10 to TP-12 (ST-129 to ST-131).

### Lane D: foundations, small items to interleave

1. ST-173 (invite-only sign-up: `shouldCreateUser: false`, an "ask for an
   invite" message on every client, an "add a person" checklist), ST-137
   (private exercise id accepted by five tables; security), ST-189 (backup,
   restore drill, personal export).
2. ST-140 (coach can forget memory with an ephemeral token), ST-138
   (view-perf flake), then ST-66 (deploy waits on backend CI; also closes
   ST-23).
3. ST-139 (perf dataset for December tables), ST-150 (permission denied must
   stay retryable before M5), ST-191 (a day edit can land on a program
   confirmed after its check; GitHub #56, needs review before it merges).
4. ST-183, ST-184, ST-185 (grouped low findings), ST-186 (docs drift and the
   issue register's role), ST-20, ST-37, ST-141 (endurance-sync quota; low
   once sign-up is closed).

### After M4b

- **Close the old write paths (M5):** ST-151 (remaining direct writes), ST-152,
  ST-118, then the revoke migration under ST-88.

## 4. Explicitly not now

- **Ratios and TSB/Form numbers.** ACWR, TSB/Form, per-athlete Banister fitting
  and composite readiness scores are refused (decisions 2026-12-07).
- **Nutrition tracking.** No calorie or macro tracking.
- **Cycling and Apple Watch.**
- **Writing PacePro files to the watch** (decisions 2026-12-07).
- **PWA screen work** beyond fixes.
- **App Store listing and review work.** No public listing, no sale (ST-169).
  In-app account deletion (ST-171) is canceled with it; an invited person who
  leaves is removed by the owner.
