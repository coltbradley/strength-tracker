# Forward plan, 2026-12-08 (start here)

The native iPhone and Mac apps replace the PWA, and they carry endurance and
Garmin data as well as strength. This page orders the work. Linear (team
Strength Tracker, ST) holds status, detail and blockers. It replaces
`2026-12-06-forward-plan.md`, which stays as history, and was revised after the
full audit (`docs/audits/2026-12-08-full-audit.md`, finding-to-issue map in its
section 8). Last checked against Linear and `main` on 2026-12-29.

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
   then merge after local verification.
2. Otherwise take the first item in section 3 that is not Done in Linear, whose
   blockers are Done, and that is not labelled `needs-colt`. Lanes A to D run
   in parallel; within a lane, go in order.
3. If the next item in a lane waits on the owner, say which one (section 2)
   and move to the next lane.
4. Native app targets need Xcode: they build on the Mac mini or in Swift CI.
   Swift packages build and test with Command Line Tools.
5. When an item lands, close it in Linear with the PR link. Edit this page
   when the order changes, or when a section stops being true.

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
- **CI:** `deploy.yml` runs the backend checks itself before it changes
  production, but it does not wait on CI, and the Supabase GitHub integration
  still deploys without checks (ST-23). Run the local commands in AGENTS.md
  before merging.

## 1. Where things stand (2026-12-29)

| Area | State | Linear |
| --- | --- | --- |
| iPhone | On `main` since 2026-12-28. Build 22 (`5b12c917`) was uploaded to TestFlight on 2026-12-29. Covers the strength session, planning, history, coach, runs, maps, ski days, body signals, trends and season. The four-week exit has not started. | ST-89 |
| Mac | Signs in and reads the real account. Nobody has checked it on a Mac with the real account yet. Full parity not built. | ST-91, ST-165, ST-166 |
| Sync | The server half and the Swift client are built. On the iPhone the local store sits behind a switch in Settings and has not been proven on a phone. | ST-167 (done), `docs/superpowers/plans/2026-12-27-phone-local-store.md` |
| Write contract | The PWA writes through mutations. The iPhone still writes check-ins and injuries directly. Revoking direct writes (M5) is not started. | ST-88, ST-118, ST-151 |
| Running coach's plan | Server and iPhone screens built. The Garmin calendar as a source is open. | ST-53 |
| Prompts, injury instruments, Garmin connection, block review | First server parts live. Most of the screens are open. | ST-31, ST-32, ST-48, ST-52 |
| Coach | Deployed. Asks for consent on the web and on iPhone. | ST-172 |
| Garmin | Pulled by the Mac mini or the owner's iPhone. The history backfill is still open in Linear. | ST-144, ST-179 |
| CI | `ci` and `deploy` pass on `main`. `swift` has failed on `main` since 2026-12-28, on different UI tests each time (PR #325 fixes one). | |
| Backups | Scripts and a restore drill are in the repo. The owner's schedule and key steps are not confirmed done. | ST-189 |

## 2. Waiting on the owner

| # | Action | Unblocks |
| --- | --- | --- |
| 1 | **ST-145** Run the current TestFlight build on the real account: a planned day, a correction, a superset with a skipped member, a note, Finish. | Trusting the iPhone app |
| 2 | **ST-187** Train on the iPhone only, and report every friction point. | The order of iPhone work, and the four-week exit |
| 3 | Turn on the local store in the iPhone's Settings for a week of workouts. | Making it the default, then ST-163 |
| 4 | **ST-188** Feel pass on the session screen, on the phone. | Session-screen polish |
| 5 | **ST-165** Sign in on a Mac and look at History, Lift trends and Season. | Closing ST-165 and ST-166 |
| 6 | **ST-144** Garmin backfill on the Mac mini, then `supabase logout`. | The full running history |
| 7 | **ST-189** Finish the backup steps in `docs/deploy.md`: schedule, key pair, where the independent copy lives. | A backup that exists |
| 8 | **ST-173** Confirm sign-up is closed on the hosted project (the check is in `docs/setup.md`). | Invite-only access |
| 9 | **ST-23** Decide whether the Supabase GitHub integration keeps deploying to production without checks. | One checked path to production |
| 10 | **ST-143** Sentry project and DSNs. **ST-117** Leaked-password protection. **ST-67** Dependabot alerts. | Error and security visibility |
| 11 | **ST-190** Choose internal or external TestFlight testers for each invited person. | Invited people getting the app |
| 12 | **ST-131** Review the REDs question wording and the withdrawal rule. | The native screening screen |
| 13 | **ST-182** Check a third-party map and on-watch PacePro on the Fenix. | Closing the course work |
| 14 | Decide whether a human coach gets access: `docs/superpowers/specs/2026-12-22-human-coach-access-options.md`. | Coach access |
| 15 | **ST-163** Move the other lifters onto iPhone with the PWA outbox drained, after the local store is the default. | The PWA's retirement (ST-92) |

The other `needs-colt` issues are older product decisions in the "Feedback
remediation release" project. None blocks the lanes below.

## 3. Next, in order (agent work)

### Lane A: the iPhone in daily use

1. Whatever the owner reports from ST-145, ST-187 and ST-188 goes first.
2. Get `swift` CI green on `main` and keep it green: merge PR #325, then fix
   whichever UI test still fails.
3. Finish the iPhone halves that were waiting for the app to merge:
   - **ST-151**: check-ins, injuries, plan adds and draft decisions through
     mutations;
   - **ST-118**: send `app`, `build` and `built` in `X-Client-Info`;
   - **ST-172**: remove the exception for existing users in
     `supabase/functions/coach/lib/consent.ts`, now that the iPhone asks.
4. **ST-80** History shows what was planned and not logged, as a list.
5. **ST-113** Find what aborts the receipt reads. It needs a phone.

### Lane B: the local store and the Mac

1. The rest of `docs/superpowers/plans/2026-12-27-phone-local-store.md`: on by
   default after the owner's week, the Realtime ping, the workout screen's plan
   from the store.
2. The Mac on the same store, then full parity (**ST-91**).

### Lane C: endurance and wellbeing on native

1. **ST-179** Re-derive the stored routes at the finer detail, and measure the
   3D map's frame rate on a phone.
2. Screens for server work that is already live: **ST-52** (block review; its
   frames need approval), **ST-48** (Garmin connection), **ST-31** (check-in
   asks), **ST-32** (injury instruments), **ST-131** (after the owner's review).
3. **ST-53** The Garmin calendar as a plan source, after ST-48.
4. Review the remaining map branch `feat/map-trail-facts` for trail surface
   and difficulty in map packs. The phone already paints resort maps. The
   [resort plan](../superpowers/plans/2026-12-27-resort-maps.md) links to the archived prototype.
5. Later: **ST-105** (Mac FIT import over USB).

### Lane D: foundations, small items to interleave

1. **ST-192** An approved AI client's sign-in token can also call the database
   API directly.
2. **ST-36** and **ST-29**: the code is merged. Finish the live acceptance.
3. **ST-75** Keep the issue register and Linear in sync with a script.
4. **ST-35** (database verification), **ST-135** (deferred dependency majors),
   and the open Dependabot PRs.
5. The acceptance lists **ST-3** to **ST-6**, item by item, on the phone and
   live services.

### After the iPhone halves in lane A

- **Close the old write paths (M5):** follow
  `docs/superpowers/plans/2026-12-07-m5-grant-revoke-and-legacy-drain.md`: set a
  minimum build, drain the old queues, then the revoke migration under ST-88.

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
