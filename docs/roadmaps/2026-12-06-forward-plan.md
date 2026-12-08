# Forward plan, 2026-12-06 (superseded by 2026-12-08-forward-plan.md)

This is the single ordered plan for what happens next. The detail lives in the
two approved specs and in Linear. This page only orders the work and says who
does what.

- **Native apps:** `docs/superpowers/specs/2026-12-06-native-local-first-design.md`
  (Linear P-ST-65).
- **Adaptive training:** `docs/superpowers/specs/2026-12-06-adaptive-training-design.md`
  (Linear P-ST-66).
- **Release:** PR #16's 212 fixes (Linear P-ST-62, "Feedback remediation
  release") are deployed. Phone acceptance uses the kit from ST-76
  (`docs/acceptance/`).
- **Owner decisions:** `docs/decisions.md`, entry of 2026-12-06.

**Ground rules:**
- Strength never waits on endurance work.
- The PWA gets fixes only until native reaches parity.
- CI is unreliable, so verify with the local commands in AGENTS.md.

## 1. Now: make production safe (M0)

| # | Work | Who | Linear |
| --- | --- | --- | --- |
| 1 | Rotate `SUPABASE_ACCESS_TOKEN` in the GitHub secrets, then re-run deploy. Production is running the 2026-10-01 PWA against the 2026-12-06 schema. | Colt, then an agent | ST-2 |
| 2 | Confirm `build.json` names `main` and the Edge Functions are current | Agent | ST-2 |
| 2b | **Hotfix the live regression.** `app_tz()` scans `pg_timezone_names` on every row since today's migration apply, so 11 views time out (trends, week summary, coach spend, current TM). Add a new migration that validates timezones at write time only, plus a performance check in `validate-db`. Deploy it with step 1. | Agent | ST-107 |
| 2c | Observability: mcp-server and coach errors and statement timeouts reach Sentry (they don't today), and early 400s are logged | Agent | ST-71 |
| 3 | **Export intervals.icu history first** (it holds the only copy of 2026 scale weight, wellness and ground-contact data), then delete the personal key and disable its ingest **before 2026-12-31**, when its new terms take effect | Colt's go, then an agent | ST-102 |
| 4 | Put the Garmin Personal API key into Supabase Vault, from the clipboard (it is 133 characters, and the hidden prompt truncates at 128) | Colt | ST-94 |
| 5 | Make deploy run the backend checks itself and protect `main` | Agent, with Colt's go | ST-66, ST-23 |
| 6 | Acceptance kit, then phone acceptance of the 212 fixes, data-integrity items first | Agent, then Colt on the phone | ST-76, ST-3–6 |

## 2. Next: three tracks in parallel (agent work)

None of these needs app UI or a sync-engine choice.

| Track | First steps, in order | Linear |
| --- | --- | --- |
| **A. Contract foundation (M2)** | (1) Shared test vectors from the PWA's pure libraries. (2) Write inventory plus a check. (3) Cut AGENTS.md down; turn prose rules into checks. (4) The `mutations` schema and ledger, then session mutations. (5) Move the PWA onto mutations. (6) `confirm_program` (ST-65). (7) Coach context built server-side. | ST-88, ST-73/74/77, ST-65 |
| **B. Training data and rules** | (1) Strength views: goals, fractional sets per muscle, fatigue flags, e1RM gate, prescription roles, non-e1RM benchmarks. These need only existing tables, so start here. (1b) Injury history from chat, confirmed by the athlete (ST-108); the pain gates depend on it. (1c) Scale bodyweight and running-dynamics import (ST-109). (2) Data foundation: server-side Garmin pull, FIT and streams, origin policy, file import, dedupe; retire the intervals.icu and Strava adapters. (3) Guardrails and gates engine. | ST-103, ST-108, ST-109, ST-96, ST-97 |
| **C. Sync spike (M3)** | PowerSync and our own PostgREST pull, both built locally on the real schema, then a go/no-go entry | ST-87 (ST-85 only if PowerSync wins) |

## 3. Then: the native app and the season engine

| # | Work | Depends on | Linear |
| --- | --- | --- | --- |
| 7 | iPhone strength session on TestFlight: mutation log, receipts, Live Activity rest timer, HealthKit, APNs | M2 session mutations, spike go, App Store Connect record and APNs key (ST-86) | ST-89 |
| 8 | Seasons and phases: the owner's 100 km/100 mi plus half/5k season first, on the general engine; the coach proposes, the athlete confirms | Guardrails engine, ST-65 | ST-98 |
| 9 | Workouts to the watch over USB from the Mac, with honest receipts | Seasons | ST-99 |
| 9b | Courses (GPX), maps and PacePro to the watch for race planning | ST-99 | ST-115 |
| 10 | Light-touch listening and the adaptation loop | Seasons | ST-100 |
| 10b | Weekly continuity view, activity annotations (fuelling, shoes, HR source), race debriefs | Seasons | ST-110, ST-111, ST-112 |
| 11 | Close the old write paths (M5) | PWA on mutations plus the drain cutoff | ST-88 |
| 12 | Native training screens (M6): Today with runs, run detail, season timeline, zones | M4, delivery | ST-101 |
| 13 | Native parity and the Mac app (M7); shrink the web (M8) | M4 | ST-91, ST-92 |

## 3a. Status, 2026-12-07

**On main and in production:**
- the deploy is fixed (ST-2; out-of-order migrations, #50);
- ST-107 (time zones);
- ST-71 code (Sentry; the DSN is still to be set);
- ST-114 (clock skew);
- ST-73/74/77 (AGENTS.md cut and checks);
- ST-76 (acceptance kit);
- ST-88 steps 1–5 (vectors, write inventory, mutation contract, session lifecycle mutations);
- ST-103 (strength views, roles, benchmarks);
- ST-108 (injury history);
- ST-98 (seasons, phases, gates);
- ST-99 slice 1 (USB workouts, confirmed listed on the Fenix);
- ST-65 (confirm coach drafts);
- ST-72 (nightly load-sync gate);
- StrengthCore (Swift).

**In review:**
- ST-96/ST-109 Garmin data foundation (#51; review fixes in progress, follow-ups in ST-116);
- ST-87 sync spike (#55, draft);
- ST-89 iPhone v0 (#43, draft; on TestFlight, real sign-in not yet tried).

**In progress (agent sessions):**
- ST-88 rest of the catalogue plus PWA on mutations, and step 9 (coach context server-side);
- ST-97 guardrails;
- ST-100 listening;
- ST-91 Mac app shell;
- ST-82 view budgets;
- ST-115 courses, maps and PacePro;
- dependency updates.

## 3b. What real use has shown (feedback audit, 2026-12-06)

An audit of the app's 50 open feedback entries, Sentry and the Supabase logs
found:
- **30 reports are fixed in code but not deployed.** Users still see them until
  step 1, so phone acceptance matters more than more code.
- **1 live regression** (ST-107).
- **8 gaps,** now filed as ST-108 to ST-114 plus a scope addition to ST-103.

Patterns the native build must prevent:
1. **Schema shipping ahead of clients and checks.** Every view gets a
   performance budget, tested on production-shaped data.
2. **Load, unit and plate display** (5 reports over three builds). Shared
   vectors and the live load-sync harness from day one.
3. **Unclear session state:** which member is active, whether rest is real,
   whether a skipped warm-up stuck, whether a correction saved (15 reports).
   Specify these as vectors, not UI judgement.
4. **Layout under rest, scroll and landscape** (9 reports). Explicit
   size-class acceptance.
5. **The coach could not record facts it heard** (injuries, race debriefs,
   fuelling, gear). Propose-and-confirm covers all of them.
6. **Incidents are found by users, not monitoring.** Fixed by ST-71.

The setup steps for Colt are in `2026-12-06-setup-checklist.md`.

## 4. Waiting on Colt

| Item | When | Linear |
| --- | --- | --- |
| Rotate the Supabase access token | Now | ST-2 |
| Go to delete the intervals.icu key | Before 2026-12-31 (its new terms take effect that day) | ST-102 |
| Garmin key into Vault | Before the data-foundation track ships | ST-94 |
| Approve protecting `main` and deploy gating | Now | ST-66 |
| App Store Connect record, APNs key | Before M4 TestFlight | ST-86 |
| Apply for Garmin Starter | About a month before automatic workout push or a second Garmin athlete | ST-94 |
| The remaining PR #16 owner decisions (`needs-colt`) | Alongside acceptance | P-ST-62 |

## 5. Explicitly not now

- **Apple Watch app:** dropped.
- **Strava and intervals.icu integrations:** dropped.
- **PWA screen refactors:** ST-70, ST-33, ST-81 and ST-7 are deferred because
  native replaces those screens.
- **The remaining deferred activation gates** (P-ST-63) stay deferred.
