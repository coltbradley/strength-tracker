# E-pwa: audit of `pwa/` (origin/main d8fb384)

Method: static reading plus targeted greps in `/private/tmp/claude-501/s/903824251642/scratchpad/audit-main`. Nothing run (no node_modules). Read in full: `pwa/src/lib/outbox.ts`, `mutationTransport.ts`, `mutationOps.ts`, `mutations.ts`, `sync.ts`, `coachDrafts.ts`, `CoachDraftCard.tsx`, `adaptationProposals.ts`, `trimSession.ts`, `swUpdate.ts`, `main.tsx`, `clockSkew.ts`, `supabase.ts`, `corrections.ts`. Server side read only where needed to judge client behaviour: `mutations.apply` (20261207010000, 20261207070000), `log_set_v1`, `void_set_v1`, `set_set_note_v1`, `skip_entries_v1`, `set_exercise_pref_v1` (20261207070100). Plan doc `2026-12-07-m5-grant-revoke-and-legacy-drain.md`.

No data-loss or wrong-number bug found in the production PWA. Findings below are medium and low. The issue register (`docs/roadmaps/issue-register.md`) has no entry for any of them (grepped mutation, apply_mutation, kill switch, ST-65, ST-88).

## Findings

### E-1 (medium) The `unsupported` and PGRST202 fallback is a direct table write, so the server kill switch does not stop the PWA

- Location: `pwa/src/lib/mutationTransport.ts:106` (`fallBack`), `:146` (PGRST202), `:165` (`case "unsupported"`); plan step 4.3.
- Failure mode: deleting a `mutation_versions` row makes `mutations.apply` answer `unsupported/unknown_mutation` (20261207010000, registry lookup). The transport answers by sending the same write straight to the table (`legacy.insert` / `apply_session_patch`). While `authenticated` still holds table grants (pre-M5), the "kill switch" documented in decisions.md and deploy.md does not stop PWA writes. It reroutes them around the mutation function and its checks (strict args, parent checks, `not_a_correction`, `owner_mismatch`).
- After M5, plan step 4.3 turns `unsupported` into a dead item with cause "blocked". Nothing retries dead items automatically (the only caller of `retryDead` is the OutboxSheet button, `OutboxSheet.tsx:265`). A transient registry mistake during M5 would park every queued write until the lifter taps Retry, and Retry rotates every id (`outbox.ts:1409`).
- Evidence: `case "unsupported": return fallBack(op, result.code ?? "unsupported", context, direct);`. The `mutations.ts` header says "unsupported ... HOLD it and ask for an update", which is not what the transport does.
- Severity: medium. Today the impact is a silently ineffective control (a control the operator believes works). After M5 the impact is a stalled queue that needs a manual step, which is worse. Likelihood is low (the kill switch is rarely pulled).
- Confidence: high on behaviour (code and server read); the M5 consequence is inference from the plan text.
- Verification: unit test with a fake `apply_mutation` returning `unsupported` and a spy legacy transport; confirm `legacy.insert` is called. Server-side: delete a row in a local stack, run `scripts/replay-payloads.mjs`.
- Recommendation for native: do not copy this fallback. Decide up front whether `unsupported` means HELD (visible, auto-retried on app update) or direct write.

### E-2 (medium for parity, low for the PWA) The "reference client" in `mutations.ts` is not what the PWA does

- Location: `pwa/src/lib/mutations.ts:191` (`buildEnvelope`), `:280` (`outcomeOf`), `:307` (`sendMutation`). Repo-wide grep finds no production caller (tests only).
- Difference 1: `sendMutation` maps every PostgREST error (403, 400, 42501, PGRST) to `retry`. The shipping transport (`mutationTransport.ts:147-153`) hands the code and status to `classify`/`deadKind`, so 42501 and 4xx die and are visible.
- Difference 2: reference `unsupported` is `held`; PWA falls back to a direct write (E-1).
- Difference 3: `buildEnvelope`'s local arg validation ("a malformed write throws at the call site") is never used on the queue path. `viaMutation` builds the envelope inline, so a malformed op is discovered as a ledgered `invalid_args` rejection later, and is non-retryable (422 maps to `deadKind` "rejected").
- Consequence: a native port that follows the header as written would stall its queue on a persistent 403, which the PWA avoids.
- Severity: medium for native parity, low for PWA users. Confidence: high. Verification: grep callers.

### E-3 (low) `session` patch timestamps can disagree with the patch keys when a patch holds an `undefined` value

- Location: `pwa/src/lib/mutationOps.ts:62-64`. `fields = Object.keys(patch)` includes keys whose value is `undefined`; `defined(patch)` drops them from `patch`, but `field_timestamps` still has an entry for them.
- Failure mode: server rule "every patched field needs exactly one timestamp" (client mirror in `buildEnvelope`) would then reject `invalid_args`, a final ledgered rejection, no Retry offered. IndexedDB structured clone preserves `undefined`, so a queued patch could carry it.
- Evidence of reachability: not found. The finish patch (`End.tsx`, `SessionEndPatch`) types every field as `number | null | string`, never `undefined`. Hypothetical.
- Severity: low (impact would be a dead finish patch, likelihood near zero). Confidence: low-medium. Verification: unit test `opToMutation({patch:{ended_at:'..', notes: undefined}})` and compare key sets.

### E-4 (low) The OutboxSheet "unknown" copy is wrong for server-fault items

- Location: `pwa/src/components/OutboxSheet.tsx:168`: "The cause was not recorded."
- Since 53ab71e, `deadKind` returns `unknown` for server-fault SQLSTATEs (`isServerFaultCode`) where the code IS recorded and is shown as `last_error`. The sentence under it is therefore false for those items. Cosmetic; the Retry button behaviour is correct.
- Severity: low. Confidence: high.

### E-5 (low) Coach draft confirm is check-then-write, and attestation state survives a draft revision

- Location: `pwa/src/lib/coachDrafts.ts` `confirmCoachDraft` then `decide`; `pwa/src/components/CoachDraftCard.tsx` (`attested` state, `key={d.id}`).
- Failure mode 1: the revision check and the `programs.update(...).is("confirmed_at", null)` are two requests. A coach write landing between them is confirmed unreviewed. The source comment acknowledges this ("not a lock"). The update's WHERE has no revision predicate.
- Failure mode 2: `attested` ("This is the program my coach wrote") is per DraftItem and keyed by program id. If the coach rewrites the same pending program and the card reloads, a checked box stays checked for the new content. `draftRevision` covers day ids, dates, labels and rows only, not `guardrail_review`, so a change from "claude" to "human_coach", or new warnings, with unchanged rows is not detected as "changed since you opened it".
- Also: the write is a direct `programs` table update, and the `confirmed_at` value is the client clock.
- Severity: low (a lifter-facing confirmation card, small window, the server guardrails are the real gate). Confidence: medium-high.
- Verification: unit test in `CoachDraftCard.test.tsx` that reloads a draft with a changed `review` and asserts the checkbox resets.
- M5 note: the inventory lists `coachDrafts.ts` `programs update` (json), but the M5 plan's "what still writes directly" table omits program confirm and discard, and no mutation exists for it. Revoking `UPDATE` on `programs` would break confirm.

### E-6 (low, inference) The coach no longer sees unsynced sets

- Location: `pwa/src/lib/coach.ts` (2cc9fc8). Before, the context block was built from the device cache and included queued sets; now the server builds it from the database.
- Consequence: a set logged seconds ago and still in the outbox is absent from the coach's picture of "today". Offline the coach is unavailable anyway, so this only affects the sync-lag window. Not verified against the new `supabase/functions/coach/context.ts` (other auditors).
- Severity: low. Confidence: medium.

### E-7 (low) Display-precision rule: tonnage bypasses `formatLoad`

- Location: `pwa/src/screens/History.tsx:1278` and `pwa/src/lib/sessionHistory.ts:420`: `Math.round(convertedLoadValue(tonnage, unit)).toLocaleString()`.
- AGENTS.md says every total goes through `formatLoad`. Integer rounding is within "at most one decimal", so no wrong number is shown, but the `decimals sweep` tests will not catch a future change here. Also `OutboxSheet.tsx:47` prints queue loads as raw kg (`num()`), intentionally diagnostic.
- Severity: low. Confidence: high.

### E-8 (low) Render-time "today" reads outside `useLocalToday`

- `pwa/src/screens/Plan.tsx:1085` (`isToday`), `pwa/src/components/TrainingMaxSheet.tsx:124` (`today`, and `:62` default effective date). A screen left open past midnight keeps yesterday. Effect: a "Move to today" button state in the plan editor and the scheduled-vs-current label in the TM sheet. No write is filed against the wrong day (Today uses `useLocalToday`; `moveToToday` reads the clock once at click).
- Severity: low. Confidence: high.

## Checks that came back clean

- IndexedDB: `openDB(dbName, 1, ...)` only (`db.ts:202`); `mutation_id`, `correction_link`, `revision` are optional record fields, no store or version change. Strictly additive.
- Service worker: `registerType: "prompt"` kept through the vite 8 / vite-plugin-pwa 2 upgrade (`vite.config.ts:56`); `sw.ts` skipWaiting only on message; `swUpdate.ts` gates on the active-session cache key and answers "in progress" when it cannot tell.
- `dangerouslySetInnerHTML`: none (only comments in `Markdown.tsx`, `markdown.ts`).
- Cache keys: no key built with a user id; owner is a receipt field (`db.ts` session-set receipts) and a device marker.
- Identity: `replayable` holds null and unstamped-with-identity-source items; `requestOwner` captured before the await; the mutation transport's direct fallback re-checks `currentUserId() === context.ownerId` (`mutationTransport.ts:106-116`). A thrown `refreshAuth` stays retryable (`outbox.ts` auth branch); `classify` puts clock-skew before the 401 branch.
- Correction pairs: `enqueueCorrection` writes replacement, void (with `correction_link`) and optional note in one transaction; the void is skipped in flush while its replacement is anywhere in the queue, dead included (`correctionReplacementQueued`); server `void_set_v1` enforces the same order (`parent_missing/replacement`) and same session, set_index, performed_at (`not_a_correction`). `correctedSet` copies those fields from a server read whose columns (`SET_COLUMNS`) are exactly the keys `log_set_v1` accepts, so strict `check_keys` does not reject corrections.
- Replay idempotency: `log_set`, `skip_entries`, bodyweight use client UUIDs with `on conflict do nothing`; notes, prefs and session patches are last-write-wins on persisted stamps; ledger lookup precedes the registry check, so an already-accepted item replays as `accepted` even after the kill switch.
- Old-queue drain: items without `mutation_id` get one, persisted via `mutateCurrent`, before first send (`outbox.ts:998`). `opToMutation` maps the old payload shapes field for field; `SessionInsert` has only the three keys `start_session` maps, `SetInsert` equals `log_set`'s key set, `ExercisePrefUpsert.user_id` is an allowed key. Dead items from old builds (no code recorded) read as `unknown`, retryable. Retry rotates the mutation id, which is safe because each row has its own client UUID.
- Error classification for new shapes: `rejected` SQLSTATE keeps PostgREST's HTTP status (23514 -> 400, 23503/23505 -> 409, 42501 -> 403); named codes -> 422 ("rejected", no Retry); `parent_missing` and `mutation_id_reused` -> dead/"blocked"; server-fault codes -> dead/"unknown" (flush continues); other `retry` -> pending with backoff. The exercise_prefs discard rule still triggers (23503, or 42501 with the RLS wording). The load-repair path matches because the mutation message equals `LOAD_MISMATCH_MESSAGE`.
- `rejected` for `set_exercise_pref` with `owner_mismatch` cannot occur in practice: foreign-owner items are held, not sent.
- Raw `toFixed`/`Math.round` in load strings: none outside `displayLoad.ts`, other than E-7. All `Math.round(x*100)/100` hits are on the write path (`buildSetLoad` inputs, kg two decimals) or steppers.
- Hard-rule write ownership: PWA direct writes remaining (plan edits, training maxes, goals, programs confirm/discard, injury and adaptation proposals) are as listed in `docs/superpowers/specs/native-write-inventory.json`; no PWA path writes `sets`, `set_voids`, `set_notes` or sessions except through the outbox.
- ST-103 `trimSession.ts` is pure and unused by the PWA UI (MCP copy only); no write.

## Not checked

- Did not run typecheck, build or vitest (the orchestrator runs them). `outbox.mutationId.test.ts` and `mutationTransport.test.ts` were not read in full.
- Did not read most of `Session.tsx` (5083 lines), `Plan.tsx`, `Today.tsx`, `End.tsx`, `History.tsx` line by line; reviewed only the set-logging path (`buildSetInsert`, `setIndexFor`, void), the finish path, and grep hits. Version D invariants (LAST SET receipts, rest tone once per rest, superset round maths) are covered by existing named tests and were not re-derived.
- `created_at` is typed required on `OutboxItem`, but `OutboxEntry.created_at` says "null on items queued before the field existed". If any such item exists on a device, `opToMutation` would produce `field_timestamps` / `updated_at` with `undefined` (dropped from JSON), giving `invalid_args` and a non-retryable dead item. Could not establish that such items exist; `outbox.oldQueue.test.ts` uses `created_at`.
- Live behaviour of PostgREST's response for an aborted fetch (status 0 vs null) was inferred from supabase-js, not observed; both land in `classify` as retry.
- Production state (which builds are live, `client_mutations.client`) not touched.

## Feature inventory (parity baseline for native)

Sizes are lines of the main file (tests excluded). Routes: `/` Train (Today presentation "train"), `/program` (Today presentation "program"), `/session`, `/history`, `/end`, `/plan/:id`, `*` NotFound (`App.tsx:225-246`). Also `/oauth/consent` (`screens/OAuthConsent.tsx`, 165) and Login (`screens/Login.tsx`, 250), outside the router.

| Capability                                                                                                     | Anchor                                                                                                         | Lines                    |
| -------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- | ------------------------ |
| Today / Train home, week strip, orphan-session card, rating prompt, coach draft card                           | `screens/Today.tsx`, `components/TrainHome.tsx`, `CoachDraftCard.tsx`, `RateSessionCard.tsx`                   | 2429, 581, 268, 143      |
| Live session (Version D): focus deck, set editor, LAST SET receipts, overview, header                          | `screens/Session.tsx`, `components/session/*` (FocusDeck 603, SetEditor 332, LoadPicture 346, ReorderList 286) | 5083                     |
| Rest timer, rest cue sound, wake lock                                                                          | `components/RestTimer.tsx`, `lib/restCue.ts`, `hooks/useWakeLock.ts`                                           | 419, 126, 144            |
| Push alerts (rest over, check-in prompt)                                                                       | `lib/push.ts`, `lib/prompts.ts`, `sw.ts`                                                                       | 632, 163, 183            |
| Supersets and circuits (round maths)                                                                           | `lib/sessionFocus.ts`, `components/session/SupersetRound.tsx`                                                  | 286, 119                 |
| Corrections, voids                                                                                             | `lib/corrections.ts`, `components/session/CorrectionSheet.tsx`, `outbox.enqueueCorrection`                     | 70, 150                  |
| Set notes, exercise notes                                                                                      | `lib/setNotes.ts`, `components/session/NoteSheet.tsx`                                                          | 41, 55                   |
| Skips (exercise or warmups)                                                                                    | `lib/skips.ts`, written at Finish in `End.tsx`                                                                 | 80                       |
| Finish and review, sRPE, bodyweight at finish, discard of server-confirmed empty session                       | `screens/End.tsx`, `lib/review.ts`, `lib/sessionCleanup.ts`                                                    | 950, 91, 110             |
| History, session detail, void past set, records, goals pin, e1RM and volume charts                             | `screens/History.tsx`, `components/SessionHistory.tsx`, `lib/record.ts`, `components/charts/*`                 | 1538, 182, 364           |
| Plan editor: day edit, ramps, sections, supersets, scheme sheet, reorder, calendar                             | `screens/Plan.tsx`, `components/SetSchemeSheet.tsx`, `CalendarSheet.tsx`                                       | 2319, 598, 161           |
| Templates and saved workouts (ramp-preserving refresh)                                                         | `components/TemplateSheet.tsx`, `lib/templateLoads.ts`                                                         | 93, ~100                 |
| Training maxes, plate calculator                                                                               | `components/TrainingMaxSheet.tsx`, `PlateSheet.tsx`, `lib/plates.ts`                                           | 344, 200                 |
| Coach chat, image/CSV attachments, spend line, quota                                                           | `components/CoachSheet.tsx`, `lib/coach.ts`                                                                    | 706, 466                 |
| Coach drafts: confirm/discard (ST-65), guardrail notes                                                         | `lib/coachDrafts.ts`                                                                                           | 281                      |
| Injury and adaptation proposals (data layer only, no PWA screen)                                               | `lib/injuryProposals.ts`, `lib/adaptationProposals.ts`                                                         | 59, 60                   |
| Check-ins (spontaneous, chips, energy, readiness disclosure), weekly view, memory status                       | `components/CheckInSheet.tsx`, `CheckinWeek.tsx`, `lib/checkins.ts`                                            | 426, 293, 326            |
| Bodyweight (queued log, edit, delete)                                                                          | `components/BodyweightRow.tsx`                                                                                 | 471                      |
| Settings (units, steps, rest, plate inventory, appearance, week start, per-exercise prefs sync)                | `components/SettingsSheet.tsx`, `lib/settings.ts`, `lib/exercisePrefsSync.ts`                                  | 1187, 1766, 382          |
| Outbox: status pill, queue sheet, retry, export, load repair                                                   | `components/SyncStatus.tsx`, `OutboxSheet.tsx`, `lib/outbox.ts`, `export.ts`                                   | 179, 729, 1705, 456      |
| Mutation transport (apply_mutation)                                                                            | `lib/mutationTransport.ts`, `mutationOps.ts`, `mutations.ts`, `sync.ts`                                        | 204, 108, 323, 168       |
| Report a problem                                                                                               | `components/ReportBugSheet.tsx`                                                                                | 166                      |
| Exercise library: picker, new exercise, demo                                                                   | `ExercisePicker.tsx`, `NewExerciseSheet.tsx`, `ExerciseDemoSheet.tsx`                                          | 144, 212, 109            |
| Offline: IndexedDB cache with epochs, fetchWithCache, persisted-session identity, `useLocalToday`, SW precache | `lib/db.ts`, `lib/data.ts`, `lib/persistedSession.ts`, `hooks/useLocalToday.ts`, `sw.ts`                       | 911, 3015, 230, 106, 183 |
| Update gate (apply only when no session open)                                                                  | `lib/swUpdate.ts`, `main.tsx`                                                                                  | 68, 125                  |
| Theming (light, dark, system; token layer)                                                                     | `lib/theme.ts`, `styles.css`                                                                                   | 98                       |
| Connected apps / MCP OAuth consent                                                                             | `components/ConnectedApps.tsx`, `screens/OAuthConsent.tsx`                                                     | 91, 165                  |
| Auth                                                                                                           | `screens/Login.tsx`, `hooks/useAuth.ts`, `lib/currentUser.ts`                                                  | 250, 97, 68              |

Behaviours the native apps must match (from the hard rules, re-confirmed in code): total system load in `load_kg` with authored `entered_load`/`entered_unit`; corrections as void plus replacement at the same `set_index`, `performed_at`, rest, prescription, void held behind its replacement; one durable mutation id per queued write, replayed unchanged until the bytes change; foreign or unknown-owner items held, never dropped; refresh failure is not a refusal; `session_skips` written at Finish only; unit for a session is session-local, not an account pref.
