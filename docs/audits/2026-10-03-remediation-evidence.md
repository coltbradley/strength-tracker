# Remediation evidence, 2026-10-03

Branch: `main`, read-only product investigation. Documentation is the only repository change.

## Source and environment

Local `c3df56ee8426c68c57594937f288b63ddf7fd9d4`; fetched `origin/main` `260fc9120593923949b890fa75de4de2cdb621e7`. The four intervening commits change cloud setup, not the inspected PWA/backend. Production reports came from installed iPhone build `main+4552678`, 402×812 CSS viewport. Desktop Chrome inspection is separate from installed iOS acceptance.

Production inspection used existing signed-in access and read-only Supabase queries. The Train screen showed today's completed Quads + Laterals and no writes waiting on this desktop. Record expanded the session to 24 live sets, including Goblet Squat and ATG Split Squat. No production workout, setting or feedback was written.

Local reproduction used the existing `VITE_DEMO=1` Version D scenario (`npm --prefix pwa run demo`, port 5199). Its mock backend and disposable data do not establish production delivery.

## Browser reproductions

### Warmups return after Already warm

1. Resume the Version D demo at Barbell Squat, two warmups and two working sets.
2. Tap Already warm, working becomes selected and the dock stages 100 kg × 5.
3. Log that working set.
4. The saved-set card shows 100 kg × 5, but the screen returns to SET 1 OF 2 · WARMUP, stages 60 kg × 10 and offers LOG WARMUP / Already warm again.

Source: `Session.tsx` suggestedKind (1661), post-log default, warmupChoice (3913). Already warm changes only the draft. A session-local choice must survive logging, exercise switches and reload. It must not count unperformed warmups as sets or skip working sets.

### Superset correction persists but done card quotes the next draft

1. Jump to A1 Face Pull / A2 Triceps Pushdown in Today's workout.
2. Log A1 at 25 kg × 15. A2 becomes NOW at 30 kg × 12.
3. Tap Fix last. The dialog correctly targets Face Pull set 1, not the A2 draft.
4. Increase its load once, save 27.5 kg × 15. The toast says Set 1 corrected.
5. The A1 card, labelled done this round, still shows 25 kg × 15.
6. Reopen Fix last. It reads Face Pull · logged 27.5 kg × 15. A2's draft remains 30 kg × 12.

Source: `Session.tsx` roundMiddle/cardLine (3838 onward) always formats draftOf(member); `SupersetRound.tsx` combines this with “done this round.” This reproduces a misleading quote, not a dropped correction. Today's phone report has no intended replacement values or local queue readback, so its separate loss claim remains unproven.

After A2 is logged, the rest screen shows Superset A / round 2 of 2, LOAD NEXT A1 · Pin at 25 kg and a Log A1 dock. The name Face Pull is absent from the visible next-action text, though the editor's accessible group names it. Name the exercise in the visible dock.

### Rest-content collapse and overlap

At 402×812, portrait after a single working set:

| Region | Top | Bottom | Client height | Scroll height |
| --- | ---: | ---: | ---: | ---: |
| session-scroll | 68 | 812 | 744 | 744 |
| focus-middle | 189.20 | 552.50 | 363 | 379 |
| focus-dock | 552.50 | 812 | 260 | 260 |

The screenshot shows MORE over the right side of the warmup/Already warm row. Its bounding box starts at y529 while that row spans y507.48–554.48. This is an overlay collision, distinct from the whole dock.

At 812×402, superset rest:

| Region | Top | Bottom | Client height | Scroll height |
| --- | ---: | ---: | ---: | ---: |
| session-scroll | 68 | 402 | 334 | 387 |
| focus-middle-wrap | 189.20 | 189.20 | 0 | 16 |
| focus-middle | 189.20 | 205.20 | 16 | 271 |
| focus-dock | 136 | 402 | 266 | 266 |

The dock overlaps the middle and part of the status band; the rest clock and exact last-set card are not visible. Log remains reachable. Source: `styles.css` focus-deck (3392 onward), focus-middle-wrap (3517), focus-middle (3541), focus-dock (3703), short-height overrides. Use a short-height layout that gives content a real scrollable area rather than shrinking it under a full-height dock. Verify keyboard and iOS safe-area behavior on the phone before acceptance.

## Final-round rest proof

The current helper returns secondOfRound false for mine.progress=2 and partner.progress=3,finished=true, while an unfinished partner ahead returns true. circuitPlacement also filters finished members before deciding whether somebody already performed this round.

Today's Goblet set 3 at 16:21:40.068 UTC is followed by ATG working set 3 at 16:23:16.297, both prescribed for the same three-round superset. ATG stores rest_seconds_actual=253, the interval from the previous ATG round end at 16:19:03.007. A second member must record null, even when its partner just completed its target. A later unpaired tail may record rest. Append-only historical rows stay untouched.

## Live backend metadata

Read-only queries on project `idjjdmtgchcpwqmtkoza` confirmed anon/authenticated EXECUTE false and service_role true for integration_encryption_key, encrypt/decrypt_integration_secret, reserve_coach_turn, refuse_rewriting_used_training_max and refuse_orphaning_logged_sets. This corroborates the grants portion of the merged remediation, not every deployed function's behavior.

cron.job contains active alert-sweep on */5 * * * *, last start 2026-10-03 22:30:00 UTC, SQL job status succeeded. Vault name-only queries matching sweep/endurance and net._http_response each returned no rows. A successful cron SQL invocation does not prove an HTTP request or push delivery. Keep A-137/A-138 acceptance open and inspect run_alert_sweep configuration without printing secrets.

## Root verification

- Previous targeted Session/helper/correction suites: 90 tests passed; see the intake for exact commands.
- `npm --prefix pwa test -- src/screens/End.test.tsx src/hooks/useWakeLock.test.ts src/screens/Session.focus.test.tsx src/screens/Session.notes.test.tsx src/screens/Session.storage.test.tsx`: only the three existing files were collected, 97 passed and one End test failed. The offline-once mock unexpectedly yielded a later confirmed zero.
- Isolated `End.test.tsx -t 'keeps Finish safe when local zero is not confirmed by the server'`: passed. Treat the combined failure as a test isolation/timing investigation, not proof of a production empty-session regression. Do not describe the broad run as green.
- Plate, load, skip and Session port-review checks: seven files, 125 tests passed (`plates.test`, `plates.property.test`, `loadEntry.test`, `loadStyle.test`, `loadPicture.test`, `Session.portreview.test`, `skips.test`). This includes 135/145/225/315 lb exact builds, machine stack/plate choices and current Focus targeting. It does not accept the phone's reported load values.
- Node 26 was in use; the proposed Node 22 pin is absent. No new regression test was committed and no product fix was applied.

The companion issue register includes domain source/test reconciliation. Its completed-in-code status is narrower than installed-phone, provider, push or coach-client acceptance.
