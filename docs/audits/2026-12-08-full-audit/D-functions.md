# Audit D: edge functions and Garmin scripts

Worktree: /private/tmp/claude-501/s/903824251642/scratchpad/audit-main (origin/main d8fb384). Read-only. Nothing edited, deployed or called against production.

## Test results (Deno 2.9.8)

| Function | deno check index.ts | deno test | Result |
|---|---|---|---|
| mcp-server | exit 0 | --allow-env --allow-net | 409 passed, 0 failed |
| coach | exit 0 | --allow-env | 86 passed, 0 failed |
| push-alerts | exit 0 | --allow-env | 30 passed, 0 failed |
| endurance-sync | exit 0 | --allow-env --allow-read | 88 passed, 0 failed |

One mcp-server test deliberately logs a tool_unexpected_error. Logs: scratchpad/audit/deno-*.log.

## Findings

No critical or high findings. No cross-user read or write path found through any MCP tool, the coach, push-alerts or endurance-sync.

### D-1 Direct PostgREST writes can reference another user's private custom exercise
- Where: supabase/migrations/20260825120002_rls.sql (rx_insert, sets_insert policies); readers at get_recent_sessions.ts (~186), lib/lastTime.ts:270, find_similar_days.ts:237, get_session_diff (exercises(name) embed), get_program via v_resolved_prescriptions.
- Failure mode: the policies check only user_id = auth.uid(). Only goals and exercise_prefs got the visible-exercise check (20261001010000). FK validation bypasses RLS, so an authenticated user who guesses a private exercise id/slug can insert a prescription or set against it. That gives an existence oracle, blocks the owner's delete_exercise (FK), and the MCP service-role reads then print the exercise name with no canSeeExercise filter (the coach context.ts does have hiddenExerciseIds).
- Evidence: policy text (read); absence of the filter in the listed readers (read). Name leak is inferred, not reproduced.
- Severity: low to medium. Impact is a private exercise name or existence; likelihood is low because ids are not enumerable beyond name-derived guesses.
- Confidence: medium.
- Verify: PGlite script as user B inserting a prescriptions row with exercise_id of user A's custom exercise, then call get_program as B.
- Register: not found.

### D-2 `forget` and `update_memory` are enabled for the in-app coach with no ephemeral refusal
- Where: mcp-server tools/memory.ts; coach connector configs list.
- Failure mode: a screenshot or uploaded file carrying injected text can make the coach hard-delete or rewrite injury and constraint facts (coach_memory is deletable by design). That conflicts with the stated rule that destructive tools are off at the connector.
- Evidence: disabled list is delete_program, delete_exercise, update_exercise, set_training_plan, confirm_training_plan, confirm_program; memory tools absent from it and from refuseIfEphemeral call sites.
- Severity: low to medium (safety facts silently dropped; requires injection).
- Confidence: medium-high on the gap, medium on exploitability.
- Verify: grep refuseIfEphemeral in tools/memory.ts; unit test with an ephemeral caller.
- Register: related BE-055 (coach positive tool allowlist, deferred), BE-094.

### D-3 update_exercise on shared rows is allowed for any permanent token
- Where: tools/manage_exercises.ts.
- Failure mode: ChatGPT/claude.ai OAuth clients and pasted tokens can rename a shared seeded exercise; the new name reaches every user's search_exercises and get_program output. Name constraints (80 chars, no controls) limit but do not eliminate injection text.
- Severity: low to medium. Confidence: high. Register: BE-022 (decision), still current.

### D-4 tzCache never expires
- Where: lib/dates.ts. A timezone change applies only after a cold start. continuity.ts works around it with freshAppTz; propose_injury_episode and others use the cached todayIso.
- Severity: low. Confidence: high. Register: BE-037 (deferred).

### D-5 endurance-sync /upload, /poll, /backfill have no allowlist, per-user quota or rate limit
- Where: endurance-sync/index.ts, handler.ts, zip.ts.
- Failure mode: sign-up is open, so any account can store up to 25 MB per file (ZIP inflate cap 128 MB, 1000 entries) repeatedly. Unbounded storage and DB growth and parse CPU on the deployment owner's bill. No cross-user impact.
- Severity: low to medium. Confidence: medium (limits read in code; no live test).
- Verify: loop uploads against a local stack and watch storage.
- Register: related BE-078, BE-079 (deferred).

### D-6 garmin-mac pull.ts lock is stale-prone
- Where: scripts/garmin-mac/pull.ts. Plain lock file, 12-hour stale threshold, mtime never refreshed, PID not checked.
- Failure mode: a backfill longer than 12 h (up to 40 passes of 45 min) lets the hourly run delete the lock and overlap; a crash leaves a lock that makes hourly pulls skip and exit 0 for up to 12 h. Ingest is idempotent, so data is not corrupted.
- Severity: low. Confidence: medium. Register: not found.

### D-7 captureError sends exception messages to Sentry
- Where: mcp-server lib/sentry.ts. The comment says no user content; PostgREST error messages can quote input values. Inferred.
- Severity: low. Confidence: low. Register: not found.

### D-8 adaptation.ts uses z.string().uuid()
- Every other tool uses .guid(). Strict RFC check rejects non-v4/v1-shaped ids. Informational. Confidence: medium.

### D-9 Adaptation proposals bypass guardrails
- pendingEngine stamps not_evaluated; handler comment says the engine plugs in but it is not wired. Documented and by design. Informational.

### D-10 Proposal tools dedupe only exact duplicates
- propose_season, propose_injury_episode, record_disruption have no per-user cap, so an injected coach can flood unconfirmed proposals. Low. Confidence: medium.

### D-11 Setup scripts handle secrets loosely
- owner-setup.sh and register.sh: sweep secret is embedded in SQL text passed to supabase db query (vault.create_secret), so it may persist in pg_stat_statements or server logs; Garmin key passes through pbcopy without a concealed type (cleared on exit); Keychain items written with /usr/bin/security are readable by any same-user process. Email interpolated into SQL is regex-filtered and owner-run.
- Severity: low (informational). Confidence: medium.

### D-12 deliver.mjs runs `uv run --with fitdecode` unpinned
- scripts/garmin-workouts/deliver.mjs. Supply-chain exposure on the owner's machine only. Low.

### D-13 Possible leaked reservation or token on early throw (very low)
- coach/index.ts: a throw in wrapCoachContext or thread.map after begin_coach_turn_generation but before the try block leaves the MCP token live until its 10-minute TTL and the reservation held. Very low. Confidence: low (read only).

## Clean checks

- Every MCP .from(), .rpc() and write is scoped by db.ownerId; scripted scan plus manual review of each flagged query.
- dbFor is built per request; only the service-role client is cached.
- OAuth: requires client_id, role=authenticated, sub, and auth.getUser verification; plain session JWTs refused.
- mcp_tokens: digest lookup, single UPDATE with revoked_at is null and expiry check.
- refuseIfEphemeral present on confirm_program, delete_program (confirmed), training plan tools, manage_exercises update/delete, and confirm_change paths; matches AGENTS.md.
- Coach: disabled-tool list, models (claude-sonnet-5 medium effort, claude-haiku-4-5-20251001 for extraction) match AGENTS.md; allowlist 503 when unset, 403 when omitted; reserve before spend; turn_id UUID check before spend; record() reads its error; revoke in finally; extraction reads only the lifter message; coach_usage.turn_id globally unique; context JSON-wrapped as untrusted; hiddenExerciseIds hides others' custom names; prior history comes from server rows, not client assistant turns.
- search_exercises filter terms sanitised (safeFilterTerm) and visibility restricted.
- push-alerts: x-sweep-secret digest compare, 503 when unset, other routes use auth.getUser, endpoint host allowlist.
- endurance-sync /mac: device token bound to one user (sha256 only stored), revoked and expiry checked, payloads validated, pulled_by stamped server-side, raw files stored under user-id prefix, ZIP bomb limits, Garmin key never logged.
- Mac scripts: secrets kept out of argv and files; Keychain storage.

## Not checked

- Live production state, Vault grants and integration_vault_secret (SQL area), real RLS and trigger behaviour (D-1 is from policy text).
- Only skimmed or unread: race_debriefs.ts get side (partial), get_strength_status, guardrails.ts, get_volume, get_lift_history, set_goal, set_training_max, coach prompt.ts and usage.ts, owner-setup.sh (partial), fit-workout.mjs and maps.mjs (grep only).
- PWA and migrations beyond the policies cited.
