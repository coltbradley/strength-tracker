---
status: active
---

# Subjective prompts: one flow from ask to readback

- **Branch:** `docs/phase5-product-specs`
- **Date:** 2026-12-09
- **Status: Approved 2026-12-24.** The owner accepted every recommendation in
  section 6. Section 10 corrects the design where review found it wrong, and wins
  over the sections it names. Not built yet.
- **Linear:** ST-31. Register: `HEALTH-PROMPT-PRODUCT` (sources A-94, A-95,
  A-190, G05-F06); plan `docs/superpowers/plans/2026-10-03-feedback-platform.md#health-prompt-product`.
- **Builds on:**
  - [adaptive training](2026-12-06-adaptive-training-design.md) §9 (light-touch
    wellbeing, one event-driven ask a day) and §12 (`report_prompts` kinds);
  - [training picture](2026-12-07-training-picture-and-coach-state.md) §6.1
    (the fuel prompt) and §2 (counts, never ratios);
  - [native frames](2026-12-08-native-focus-and-garmin-frames.md) §4 (the
    `phase_advance` "Not yet");
  - [native local-first](2026-12-06-native-local-first-design.md) §5
    (`answer_prompt`, `register_push_device`) and §8 (APNs).
- **Companion:** [injury and health instruments](2026-12-09-injury-and-health-instruments.md)
  (ST-32) defines what each prompt asks. This spec defines the prompt itself.

This is docs only. It adds no code and no migration.

## 1. Problem

- **Nothing asks.** `pwa/src/lib/prompts.ts` decides when an OSTRC or
  next-morning prompt is due, but no production code calls it (A-95). The
  server's `v_event_ask_today` chooses the day's one ask, and its own comment
  says delivery is "not wired yet".
- **Nothing is stamped.** An answer never marks its prompt answered (A-94),
  and an armed prompt never creates the row that counts it (A-190). Without
  that row there is no way to tell "asking works" from "asking stopped working".
- **Two schedulers disagree.** `prompts.ts` asks OSTRC every Sunday at 18:00
  while enabled. Adaptive §9 and `v_event_ask_today` ask it only while a
  confirmed episode is open. The server's rule is the one later work built on.
- **Four writers, four shapes.** `fuel` (TP-10), `phase_advance` (#156),
  `screening` (TP-12) and `session_rpe` each write `report_prompts` their own
  way. The event-driven asks have no writer at all.
- **The PWA is frozen and native has nothing.** No native prompt code, no
  APNs, no answer mutation.

## 2. What exists today

| Piece | Where | State |
| --- | --- | --- |
| `report_prompts` (id, kind, `scheduled_for`, channel push/in_app, `responded_at`, `skipped`) | `20260907040000_subjective_capture.sql` | Owner insert/update RLS. In `sync.never_sync` ("server-side prompt scheduling", `20261208010000`) |
| Kinds widened: `session_rpe`, `red_flag`, `stage_check` | `20261207080000_adaptation_proposals.sql` §5 | Accepted; no writer for the last two |
| Kind `screening` | `20261209010000_reds_screening.sql` | A skipped screen is recorded |
| Kind `fuel` + `activity_id` | `20261209100000_fuel_capture.sql` §3 | One prompt per run; `v_fuel_history.prompt_status` reads it |
| Kind `phase_advance` + `phase_id`, owner-only guard | `20261209140000_row7_not_yet_quiet.sql` §1 | A skip is the athlete's "Not yet" |
| `v_event_ask_today`: the one ask for today (`next_morning_pain`, then `ostrc_weekly`) | `20261207080100_listening_views.sql` | Built, unread by any client |
| `push-alerts` `POST /arm` for `ostrc_weekly` and `next_morning_pain`; `/sweep` delivers | `supabase/functions/push-alerts/index.ts` (`PROMPT_COPY`, `ARMABLE`) | Web Push only; no caller arms a prompt |
| `alert-sweep` cron every 5 min, secrets from Vault | `20260907060000_alert_sweep_cron.sql` | Scheduled |
| `rest_alerts.kind` per kind, so a prompt never cancels a rest | `20260907050000_alert_kinds.sql` | Built |
| PWA scheduler, outbox types for `pain_checks` and `report_prompts` | `pwa/src/lib/prompts.ts`, `pwa/src/lib/db.ts:84-90` | No production caller |
| Native | `native/` | No prompt, check-in or push code |
| Server mutations | `mutation_versions` | None for prompts or body instruments (bodyweight only) |

## 3. Design

### 3.1 Two classes of prompt

| Class | Kinds | Created by | Delivered | Counts toward one-a-day cap |
| --- | --- | --- | --- | --- |
| **Asked** (event-driven) | `next_morning_pain`, `ostrc_weekly`, `red_flag`, `stage_check` | The server's choice (`v_event_ask_today`), or the app on foreground with the same choice | Push if allowed, and always in-app | Yes, at most one a day |
| **Offered** | `session_rpe`, `fuel`, `phase_advance`, `screening` | The surface that offers it, as today | In-app only, never pushed | No |
| **Legacy** | `daily_readiness`, `followup` | Nobody; kept legal so old rows load | — | — |

Offered kinds keep their current rules unchanged (TP-10, #156, TP-12). The
rest of this spec is about asked prompts.

### 3.2 One row per ask, identified by its subject

- **The subject decides the identity.** A `next_morning_pain` ask is about one
  pain check; an `ostrc_weekly` ask is about one episode and one recall week;
  a `red_flag` ask is about one episode or one pain check.
- **The id is deterministic:** the first 16 bytes of SHA-256 over
  `user_id ‖ kind ‖ subject`, formatted as a UUID. The server and the app
  compute the same id, so the cron and an offline phone can both create the
  ask and land one row (`on conflict do nothing`). A shared vector file
  (`vectors/`) keeps the SQL and Swift copies identical, the `setLoad`
  precedent.
- **States are derived, never stored:**

| State | Rule |
| --- | --- |
| answered | `responded_at` is set |
| skipped | `skipped` and no `responded_at` |
| expired | neither, and `expires_at` has passed |
| open | otherwise |

- **Stamping rules:**
  - The first answer wins; `responded_at` is set once.
  - A skip after an answer is a no-op.
  - An answer after a skip is recorded, and `skipped` stays true (it happened).
  - An answer after expiry is recorded with its real time and read as
    "answered late". It is never refused: an answer is a fact.
- **Never repeated.** A skipped or expired ask is not asked again for the same
  subject. Next week's OSTRC is a new subject.

### 3.3 Data (additive)

| Change | Notes |
| --- | --- |
| `report_prompts` gains `local_date` (the athlete's `app_tz` day), `expires_at`, `created_by` (`server` or `app`), and subject columns `episode_id` and `pain_check_id` | Nullable, no defaults (bulk-insert rule). A CHECK ties each asked kind to its subject, as `fuel` ties to `activity_id` |
| `report_prompts` unique `(id, user_id)` | So answer rows can reference a prompt with the owner-composite key |
| `prompt_id` on `pain_checks`, `symptom_reports` and `red_flags` | Nullable composite FK to `report_prompts (id, user_id)`. Which answer closed which ask is a join |
| Prompt preferences | Push on or off, morning time, evening time (decision 3) |
| `report_prompts` moves from `sync.never_sync` to `my_body` | Decision 2. `sync.register`, then `sync.stream_changed('my_body', …)`; the three answer tables end with `stream_changed` for their new column |
| Device tokens | ST-162's APNs device table (native spec §8), service role only like `push_subscriptions` |

### 3.4 Server

- **Creation.** `arm_due_prompts()`, a SQL function run by the scheduler and
  never granted to `anon` or `authenticated`, is called by `run_alert_sweep()`
  before it posts to `/sweep`. For each athlete with a row in
  `v_event_ask_today`, a registered native device (ST-162's table, written at
  sign-in whether or not notifications are allowed) and a local time past the
  prompt time, it inserts the ask (deterministic id, `created_by = 'server'`,
  channel `push` when that device accepts notifications and push is on, else
  `in_app`) and enqueues a
  `rest_alerts` row of that kind carrying the prompt id. One scheduler, the
  existing one.
- **No push mid-session.** While the athlete has a session open today, the
  push is held until Finish or expiry. The ask still exists and still counts.
- **The app path when the cron is off.** On foreground the native app reads
  the day's ask (an RPC over `v_event_ask_today`, cached with its as-of time)
  and, if no row exists, creates it with the same id through `answer_prompt`
  or the instrument mutation. Nothing breaks if the cron stops; only asking
  while the app is closed is lost (`docs/rules/database.md`, "Guarded
  extensions").
- **Delivery.** `push-alerts` gains an APNs path for prompts once ST-162
  provides the transport:
  - payload: kind, prompt id, copy from `PROMPT_COPY` per kind;
  - `apns-collapse-id` per kind, `apns-expiration` = `expires_at`;
  - a "Not today" notification action that queues a skip.
  Web Push stays as it is and carries no prompts (decision 7).
- **Mutations** (queued, `mutations` schema, `app_mutator`, client UUIDs):
  - `answer_prompt` v1: `{prompt_id, kind, subject, outcome}` with outcome
    `skipped` or `answered_none` (a red-flag ask answered "no to all", which
    writes no `red_flags` row; ST-32 decision 4). Creates the ask if absent.
  - Every instrument mutation in ST-32 takes an optional `prompt_id` and
    stamps the ask in the same transaction.
  - Registered in `mutation_versions`; the write inventory regenerated.
- **Readback.** `v_prompt_counts` (`security_invoker`): per athlete, kind and
  local ISO week, the counts asked, answered, answered late, skipped, expired
  and open. Counts only. Nothing divides one by another.

### 3.5 Native UI

- **Today.** An open asked prompt is a card under the verdict, with the
  instrument inline (for example eleven taps, 0 to 10, for next-morning pain)
  and "Not today". It is never a modal and never covers Go.
- **Notification** (iPhone): tapping opens the instrument sheet; "Not today"
  records the skip without opening the app.
- **Mac:** the same card on Today; no push (decision 6).
- **Settings › Check-ins:** push on or off, morning and evening times, and the
  readback as counts: "Last 4 weeks: asked 4 · answered 3 · skipped 1".
- **Offline:** the answer is queued and the card shows the receipt the native
  rules require ("Saved on this phone, sending").
- Offered prompts keep their surfaces: the post-run sheet (fuel, RPE), X4
  (`phase_advance`), the screening sheet.

### 3.6 Coach

- `coach_state` gains `asks_today`: the kind and state of today's ask, so the
  coach does not ask in chat what the athlete just skipped. Additive field,
  `state_version` unchanged (`20261209030000` versioning rule).
- No MCP tool and no coach path creates, answers or skips a prompt. Arming a
  `red_flag` ask from the extraction pass is ST-32's, and it arms only.

## 4. Invariants kept

- **Subjective capture** (AGENTS.md, Endurance and wellbeing): every item is
  optional; no composite readiness score; the one-a-day cap is applied where
  asks are chosen (`v_event_ask_today`), never by refusing a recorded skip.
- **Prompt delivery** (AGENTS.md, Database): `pg_cron` → `push-alerts`,
  `verify_jwt = false`, `/sweep` checks `x-sweep-secret`, secrets from Vault
  at run time, alert kinds and notification tags per kind.
- **No SECURITY DEFINER callable by clients** (AGENTS.md, Database):
  `arm_due_prompts` is revoked from `anon` and `authenticated`; the mutations
  follow the `app_mutator` decision (2026-12-07).
- **Idempotent client writes; queued writes carry their owner; calendar days
  per user** (AGENTS.md, Offline): deterministic ids, `on conflict do
  nothing`, `local_date` from `app_tz(user_id)`.
- **Settings are device-local** (AGENTS.md, Offline): a third synced setting
  needs a decision entry (decision 3).
- **Native sync reads** (AGENTS.md, Database): the stream move and the new
  columns end with `sync.stream_changed`.
- **No ratio of any kind** (training picture §2; AGENTS.md, weekly summary):
  readback is counts.
- **Strength never waits on endurance or on prompts** (forward plan, ground
  rules): no prompt blocks Go, LOG or Finish; with `push-alerts` down the
  session screen is unchanged.

## 5. What the PWA keeps

Nothing new. `prompts.ts`, the `/arm` route and the outbox types stay in place
until M8 shrinks the PWA. The PWA's check-in sheet and injury tagging are
unchanged.

## 6. Owner decisions

All answered as recommended, 2026-12-24.

1. **Which scheduler is canonical.**
   - **Recommend:** the server (`v_event_ask_today` + `arm_due_prompts`).
     OSTRC is asked only while a confirmed episode is open (adaptive §9).
   - **Alternative:** port `prompts.ts` (weekly OSTRC regardless of episodes).
     It contradicts §9 and the one-a-day cap.
2. **Sync `report_prompts`.**
   - **Recommend:** move it to `my_body`, so an ask answered on the iPhone is
     closed on the Mac, and an offline phone can render and answer it.
   - **Alternative:** keep it never-synced and read it by RPC. An offline
     phone could then not show a server-created ask.
3. **Where prompt times live.**
   - **Recommend:** columns on `athlete_training_prefs` (already synced in
     `my_config`): `prompts_push` (null = not asked yet), `prompt_morning_at`
     (default 08:00), `prompt_evening_at` (default 18:00). Needs a decision
     entry as the third synced setting.
   - **Alternative:** fixed times, no setting.
4. **When to ask for notification permission.**
   - **Recommend:** at the first asked prompt, with the reason on screen; in-app
     until granted. Never at onboarding.
5. **Expiry.**
   - **Recommend:** `next_morning_pain` at local 12:00 of its day (later
     answers are kept and read as late, as the old readiness view flagged late
     answers); `ostrc_weekly` 72 hours after it is asked.
6. **Push on the Mac.**
   - **Recommend:** none; the Mac shows the card on Today.
7. **The PWA.**
   - **Recommend:** prompts are native-only; no Web Push prompts. An athlete
     without a native device gets no ask rows, so the counts stay honest.
   - **Alternative:** Web Push to the PWA's check-in sheet. That is new PWA
     work while it is frozen.
8. **During a live session.**
   - **Recommend:** hold the push until Finish.
9. **What the coach sees.**
   - **Recommend:** today's ask and its state only, not the counts.

## 7. Build order

Migration ranges are TBD, one range per phase, allocated at build time.

| Phase | Work | Depends on |
| --- | --- | --- |
| P1 Server lifecycle | Columns and subject CHECKs, unique `(id, user_id)`, deterministic id function and vectors, `prompt_id` on the answer tables, `v_prompt_counts`, `arm_due_prompts` and the `run_alert_sweep` change, sync registration, prefs columns, `answer_prompt` in `mutation_versions`, write inventory. validate-db cases for every stamping rule | Decisions 1–3, 5 |
| P2 Delivery | `push-alerts` APNs path for prompts, per-kind collapse ids, the session-open hold, `PROMPT_COPY` for `red_flag`; Deno tests | ST-162 transport, P1 |
| P3 Native | StrengthCore id port and vectors, Today card, sheet, notification action, Settings › Check-ins, overlay; Swift tests | ST-167 sync client, P1, ST-32 P1 |
| P4 Acceptance | Real next-morning ask on the owner's iPhone; scheduler proof | P1–P3 |

## 8. Acceptance criteria

- A due ask creates exactly one row whether the cron, the app or both create
  it, in either order (validate-db and a Swift test on the shared vectors).
- An answer or skip made offline stamps the right ask on replay; replaying it
  twice changes nothing; the first answer wins; a late answer reads as late.
- No second asked prompt on a day that already has one; no repeat for a
  skipped or expired subject.
- With the cron unscheduled, the app still asks in-app on foreground.
- With no device, push off, or `push-alerts` failing, the ask appears in-app
  and every strength screen behaves as before.
- `v_prompt_counts` returns counts only; a validate-db scan finds no division
  over them.
- A real next-morning ask reaches the owner's iPhone after a logged pain
  check; `cron.job_run_details` shows `alert-sweep` runs.
- Two accounts: B never receives, reads or syncs A's asks (RLS and the sync
  parity test).
- No MCP tool writes `report_prompts` (`coachSurface.test.ts` or a
  check-invariants rule).

## 9. Not in scope

- What each instrument asks, its item text and its scoring (ST-32).
- A daily readiness panel, a morning questionnaire or any readiness score.
- `stage_check` arming (needs return-to phases, which do not exist).
- Rest-timer push (unchanged) and coach-reply push.
- Integration alerts such as Garmin key expiry (ST-48).
- Any PWA screen.

## 10. Corrections (2026-12-24)

From the review of PR #214, checked against the code. None changes a decision in
section 6.

1. **Red-flag asks** (3.4). `v_event_ask_today` knows only `next_morning_pain`
   and `ostrc_weekly`. P1 adds `red_flag` to it, so all three share one choice and
   one cap. The extraction pass records a candidate for that view; it never
   creates the ask.
2. **The cap, offline** (3.2, 3.4). A phone without signal can show one ask
   while the server creates another. Both rows are kept, because an answer is a
   fact. The app never creates an ask from a cached choice made on an earlier day,
   and an ask that no device has shown is withdrawn when another is answered the
   same day. So "at most one a day" is a promise about online asking.
3. **Held pushes** (3.4). The delivery claim drops any non-rest alert six hours
   after `fire_at`, in two places. For a prompt both use its `expires_at`.
4. **Creating an open ask** (3.4). `answer_prompt` only closes one. P1 adds a
   queued `open_prompt` {prompt_id, kind, subject}, which the app uses when the
   cron has not made the row.
5. **A closed ask is not pushed** (3.4). Answering or skipping cancels its
   queued alert in the same transaction.
6. **When it was answered** (3.4). The dispatcher does not pass the envelope's
   time to a mutation. `answer_prompt` and every instrument mutation carry
   `answered_at` in their args, bounded as other client times are.
