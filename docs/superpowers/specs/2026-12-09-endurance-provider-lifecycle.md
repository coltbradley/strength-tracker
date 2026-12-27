---
status: active
---

# Endurance providers: connection, schedule, failure and unknown state

- **Branch:** `docs/phase5-product-specs`
- **Date:** 2026-12-09
- **Status: Approved 2026-12-24.** The owner accepted every recommendation in
  section 6. Section 10 corrects the design where review found it wrong, and wins
  over the sections it names. Not built yet.
- **Linear:** ST-48. Register: `BE-081` (sources G12-O01 to O03, A-78,
  A-139, A-140, A-141); plan `docs/superpowers/plans/2026-10-03-feedback-backend.md#be-081`.
- **Builds on:**
  - [adaptive training](2026-12-06-adaptive-training-design.md) §13 (the sync
    contract: consented connect and revoke, pagination, upstream edits,
    scheduled sync with visible failure, missing reads as UNKNOWN);
  - [native frames](2026-12-08-native-focus-and-garmin-frames.md) §5.5 (empty
    and partial states) and §5.6 (never drawn);
  - decisions 2026-12-07, "The owner's Garmin pull runs on the Mac mini".

This is docs only. It adds no code and no migration.

## 1. Problem

The Garmin pull works, and this week made it sturdier (#163 pagination and
malformed responses, #165 file-less activities, #166 GPX/TCX originals, #193
the per-athlete budget, ST-142 the Mac lock). What is missing is the product
around it:

- **Connect and revoke are operator scripts.** The owner puts the key in
  Vault and runs `scripts/garmin-mac/register.sh`; there is no in-app
  connection, pause or disconnect (A-141).
- **Failure is recorded and never shown.** `v_integration_health` derives
  `failing`, `stale`, `key_expired` and `key_expires_soon`, and no screen
  reads it.
- **A rejected key is retried hourly forever.** The sweep selects every
  enabled server connection whatever its last error (`store.ts`
  `garminUsers`), and a retryable failure has no backoff beyond the next hour
  (A-78).
- **No manual trigger for the owner.** `/poll` answers `mac_pull` for a Mac
  connection, so the app cannot ask for a pull.
- **Unknown can read as zero.** Nothing tells Today, Week or the coach that
  runs after the last successful pull may be missing.
- **The hosted PWA has no endurance URL** (A-139). The PWA is frozen.

## 2. What exists today

| Piece | Where | Notes |
| --- | --- | --- |
| `integration_credentials` (provider, enabled, `secret_enc` names the Vault secret, `key_expires_at`, `pull_mode` server/mac) | `20260907030000_activities.sql`, `20261207020400`, `20261207090000` | Service role only (RLS on, no policies). No row = not connected, a supported state |
| `integration_tokens` (24 h bearer, encrypted, key fingerprint) | `20261207020400_garmin_personal_sync.sql` §2 | Service role only |
| `integration_status` (last attempt, success, error, retryable, `last_result`, per-part checkpoints, `pulled_by`) and `v_integration_health` | `20261207020400` §3, `20261207090000` §3–4 | Owner-readable; synced in `my_config` |
| `ingest_devices` (Mac token by sha256, 1-year expiry, `revoked_at`) | `20261207090000` §2 | Service role only |
| `endurance-sweep` cron hourly at :17 (`run_endurance_sweep`, Vault secrets) | `20261207020400` §6 | Skips `pull_mode = 'mac'` |
| Routes `/sweep`, `/poll`, `/backfill`, `/upload`, `/mac`, `/mac/file` | `supabase/functions/endurance-sync/handler.ts` | User routes budgeted (`20261209110000`, #193) |
| 90-day list windows, `activities_pending_from`, `list_capped`, malformed-200 error | `endurance-sync/garmin.ts`, `ingest.ts` (#163) | A-75 and A-76 fixed |
| Mac pull: launchd hourly at :07 and at wake, lock, backfill loop | `scripts/garmin-mac/` (`install.sh`, `run.sh`, `register.sh --revoke`) | Owner's Mac mini |
| Owner setup step 6 | `docs/roadmaps/2026-12-06-setup-checklist.md` | Vault key, registration |
| `data_origin_policy.retention_days` | `20261207020000_data_origin_policy.sql` | Informational; no job deletes |
| PWA `ConnectedApps.tsx` | `pwa/src/components/ConnectedApps.tsx` | MCP OAuth grants only |
| Frames | `docs/design-log/2026-12-08-native-frames/` | "last pull" footer, G3d backfill banner; no failure frames |

## 3. Design

### 3.1 Providers in scope

| Provider | Who | Connect | Built in this spec |
| --- | --- | --- | --- |
| **Garmin Personal API** | The owner (own account only) | Operator steps stay; the app shows state and the steps | Yes |
| **File import** (FIT, GPX, TCX, ZIP) | Everyone, always | No connection | Yes (status only; the route exists) |
| **Garmin Starter** (multi-user OAuth, push webhook) | Other athletes, once Garmin approves | In-app OAuth | Designed here, built only after approval (decision 1) |
| intervals.icu, Strava | Nobody (retired 2026-12-06) | — | No; old rows stay legal |

### 3.2 One lifecycle, derived

`v_integration_health` gains a `state` column (rewritten from
`pg_get_viewdef`, columns appended). Nothing new is stored as state:

| State | Rule | What the athlete sees |
| --- | --- | --- |
| `not_connected` | No status row (the app derives it) | "Not connected" and how to connect |
| `first_pull_pending` | Connected, no attempt yet | "Waiting for the first pull" |
| `backfilling` | A checkpoint (`activities_pending_from`, `wellness_backfill_next`) is set | G3d: "Done back to {date}" |
| `healthy` | Last success within the stale window | "Last pull 09:17 · by your Mac" |
| `stale` | No success within the window, no error | "No pull since {time}. Runs after that may be missing." |
| `retrying` | Failing, retryable | "{provider} is not answering; trying again by {time}." |
| `needs_action` | Failing and not retryable, key expired, or device token expired or revoked | What to do, in one line |
| `paused` | `enabled = false` | "Paused by you" |
| `disconnected` | `disconnected_at` set | "Disconnected on {date}" |

`key_expires_soon` stays a separate flag beside any state.
`integration_status` gains copies of `enabled` and `disconnected_at`
(written by the server, never the client), because the owner cannot read the
credentials row. It also gains `complete_through`, the moment through which
activities are known to be complete: the last success, or the pending
checkpoint when one is set.

### 3.3 Operations

- **Connect.**
  - Personal: unchanged operator steps (Vault, `register.sh`). The
    Connections screen shows the state and links the steps.
  - Starter (when built): `ASWebAuthenticationSession` with PKCE →
    `endurance-sync /connect/garmin` and `/callback` store encrypted tokens in
    `integration_credentials`. The consent sheet names what is pulled and says
    Garmin data does not reach the coach unless `data_origin_policy` allows it.
- **Refresh.** The Personal 24 h bearer is cached and re-minted already. The
  one-year key expiry is warned from 30 days (decision 6). A Starter refresh
  failure is `needs_action`.
- **Pause and resume.** `set_provider_enabled`, an online mutation through an
  authenticated endurance-sync route, flips `enabled` and the status copy.
- **Disconnect.** `/disconnect` (user JWT): `enabled = false`,
  `disconnected_at`, delete `integration_tokens`, revoke `ingest_devices`, and
  for Starter call Garmin's deregistration. Removing the Personal key from
  Vault stays an operator step, and the screen says so. Activities stay
  (decision 3).
- **Retry.**
  - Retryable: the next scheduled run, honouring `Retry-After`.
  - Not retryable: the schedule skips the connection until its key
    fingerprint changes or the athlete taps "Try again" (decision 4).
- **Manual trigger.** Server connections: "Pull now" calls `/poll` (budgeted).
  Mac connections: see decision 2. "Import a file" is always there.
- **Upstream deregistration** (Starter webhook): becomes `needs_action`,
  "Garmin disconnected this app".

### 3.4 Strength works with the provider absent or down

- Strength reads never read an endurance relation (EB-19); the native app's
  `my_training` stream is independent of `my_endurance`.
- No lift screen shows provider state. The lift hero, LOG, Finish, history and
  the plan editor never wait on an endurance read.
- `endurance-sync` answers 200 "nothing connected" when nothing is connected;
  that stays.

### 3.5 Unknown stays unknown

- **Week and Today:** when the state is not `healthy`, days after
  `complete_through` are marked "may be missing runs", and week totals become a
  floor ("at least 32 km"), as unknown descent already does (frames §5.5 G3c).
- **Coach:** `coach_state` gains `sources`: per provider, state, last success
  and `complete_through`. Run fields covering days after it carry
  `possibly_incomplete`. The model may not infer "no runs" from an empty or
  stale source (roadmap, interim endurance-context contract). Additive field,
  `state_version` unchanged.
- **MCP:** no tool connects, disconnects, pauses or triggers a provider. Those
  are the athlete's or the operator's acts.

### 3.6 Native UI (frames to draft for approval)

- **C1** Settings › Connections: provider row with state, last pull, "pulled
  by your Mac" or "by the server", expected next pull, key expiry, Pause,
  Disconnect, Pull now (server only), Import a file.
- **C2** `stale` and `retrying` banners on Record › Endurance and the run line
  on Today; never on the lift hero.
- **C3** `needs_action` with its one action.
- **C4** key expiring and expired.
- **C5** the floor marker on Week totals.
- Mac: C1 in Settings, C2 in the dashboard footer beside "last pull".

### 3.7 Alerts

The key-expiry warning and a new `needs_action` reach the athlete once each by
push, through `push-alerts` as a new alert kind `integration` with its own
collapse id (per kind, never cancelling a rest or a prompt), once ST-31's APNs
path exists.

## 4. Invariants kept

- **Activities** (AGENTS.md, Endurance and wellbeing): written only by the
  sync; the endurance half never becomes a dependency of the strength half;
  NULL ascent or descent is unknown; duplicate matching lives in SQL;
  `integration_credentials` is service role only.
- **Secrets** (AGENTS.md, Security): keys and tokens live in Vault or
  encrypted columns, are never logged and never reach a client.
- **Guarded extensions and Vault at run time** (AGENTS.md, Database).
- **No SECURITY DEFINER callable by clients** (AGENTS.md, Database).
- **Native sync reads** (AGENTS.md, Database): the new `integration_status`
  columns end with `sync.stream_changed('my_config', …)`.
- **Cached reads: no answer vs answered no** (AGENTS.md, Offline): offline,
  the Connections screen shows the last known state with its as-of time, never
  "disconnected".
- **Origin policy** (rules, "Origin policy"): attribution wherever Garmin data
  shows; the coach reads only what `data_origin_policy` allows.

## 5. What the PWA keeps

Nothing changes. A-139 (the hosted PWA's endurance URL) is closed as
superseded by native, if decision 7 is approved.

## 6. Owner decisions

All answered as recommended, 2026-12-24.

1. **What "connect" means in v1.**
   - **Recommend:** Garmin Personal (operator setup, in-app status) plus file
     import. Build the Starter OAuth flow only after Garmin approves Starter
     access (adaptive E-A).
2. **Manual pull for a Mac connection.**
   - **Recommend:** none in v1. Show "Your Mac pulls hourly; next by 10:07"
     and offer file import.
   - **Alternative:** a `pull_requested_at` the Mac checks every 5 minutes
     through a cheap `/mac` call. Twelve times the requests for an
     occasional tap.
3. **Data on disconnect.**
   - **Recommend:** keep the activities (the athlete's history; the dedupe and
     annotations depend on them). Revisit when Starter's terms on
     deregistration are known, which may require enforcing `retention_days`.
4. **Retrying a failure a person must fix.**
   - **Recommend:** stop scheduled retries until the key changes or the
     athlete taps "Try again". Retryable failures keep the hourly schedule and
     honour `Retry-After`.
5. **Stale window.**
   - **Recommend:** keep one day (`v_integration_health`), and always show the
     last pull time, so a shorter gap is visible without an alarm.
6. **Key-expiry notice.**
   - **Recommend:** in-app from 30 days, and one push at 30 and at 7 days.
7. **The PWA.**
   - **Recommend:** no endurance URL and no Connections screen in the PWA;
     close A-139 as superseded by native.
8. **Week totals with a stale source.**
   - **Recommend:** a floor with its reason ("at least 32 km · Garmin last
     pulled Mon"), never a silent sum.

## 7. Build order

Migration ranges are TBD, one range per phase, allocated at build time.

| Phase | Work | Depends on |
| --- | --- | --- |
| P1 Server state | `state` on `v_integration_health`, status copies of `enabled` and `disconnected_at`, `complete_through`, the retry policy in the sweep and in `garminUsers`, `/disconnect` and `set_provider_enabled`, `coach_state.sources`, sync `stream_changed`; Deno and validate-db tests | Decisions 3–5 |
| P2 Native | C1–C5 on iPhone and Mac after frame approval; Week floors | P1, ST-167, ST-179 |
| P3 Alerts | `integration` alert kind in `push-alerts` | ST-31 P2 |
| P4 Starter | OAuth connect, refresh, webhook ingest, deregistration | Garmin approval (decision 1) |

## 8. Acceptance criteria

- Every lifecycle state in 3.2 is reachable in a test and renders its copy;
  none reads as zero runs.
- A rejected key is not called again by the schedule until the key changes or
  "Try again" is tapped; a 429 is retried after its `Retry-After`.
- Disconnect deletes tokens, revokes ingest devices and stops every pull in
  the same request; a later sweep and a later `/mac` call do nothing for that
  athlete.
- With `endurance-sync` returning 5xx, Garmin returning 500, or no connection
  at all: a lift is started, logged, corrected and finished; Today shows the
  lift hero; the strength stream syncs (native UI test with `my_endurance`
  failing; `training_picture_today` with no integration rows).
- When the source is stale, Week marks the days after `complete_through` and
  shows floors; `coach_state` marks those run fields `possibly_incomplete`.
- No MCP tool can connect, disconnect, pause or trigger a provider
  (`coachSurface.test.ts`).
- The owner sees the Mac's real state on the iPhone, including a deliberate
  stale period (Mac asleep for a day).

## 9. Not in scope

- Building Starter before Garmin's approval.
- Strava, intervals.icu, HealthKit workouts, Connect IQ, COROS, Suunto, Polar.
- Workout delivery to the watch (ST-99, USB).
- Route geometry (ST-177, ST-178).
- A remote trigger for the Mac pull (decision 2 alternative).
- Any PWA screen.

## 10. Corrections (2026-12-24)

From the review of PR #214, checked against the code. None changes a decision in
section 6.

1. **Waiting for the first pull** (3.2). `register.sh` creates no
   `integration_status` row, so a new connection would read "Not connected". P1
   makes registration create it.
2. **Which state wins** (3.2). In order: `disconnected`, `paused`,
   `needs_action`, `retrying`, `backfilling`, `stale`, `healthy`. A rejected key
   an hour after a good pull is `needs_action`, not `healthy`.
3. **`complete_through`** (3.2) is not the last success. An activity that
   failed while a newer one landed is a gap. It is the earliest of the last
   success, the pending checkpoint and the start of the oldest activity known to
   have failed and not since stored. P1 records those failures.
4. **Floors** (3.5) do not depend on the state. Any day after
   `complete_through` may be missing runs, also while `healthy`. The mark is quiet
   when healthy ("as of 09:17") and worded as in 3.5 otherwise.
5. **Retries** (3.3) cover the Mac too. Its hourly job calls `runGarmin`
   itself and never passes the sweep, so it asks `/mac` first whether it may pull,
   and stops on the same rule.
