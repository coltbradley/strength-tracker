# Shared test vectors

Branch of origin: `feat/shared-vectors` (Linear ST-88, step 1). Spec:
`docs/superpowers/specs/2026-12-06-native-local-first-design.md`, sections 3
("Two live implementations, one truth") and 12 ("Moving what exists to Swift").

The pure rules (load maths, staging, display precision, no-op corrections,
round and rest maths, the RPE scale) exist twice until M8: in TypeScript
(`pwa/src/lib`) and in Swift (`StrengthCore`). These files are the one truth
both are held to. They are **generated from the TypeScript** and committed;
**both** suites replay them, and a vector that fails on either side is a
divergence that fails CI.

## The rule

- **Swift must pass the same files, unmodified.** The Swift port reads
  `vectors/*.json` and replays every vector. It never keeps its own copy and
  never skips a vector.
- **Regenerating with a changed OUTPUT is a behaviour change**, not a test
  update. It needs a `docs/decisions.md` entry saying which rule changed and
  why, in the same change, and the Swift implementation must change with it.
  Adding inputs (new cases) whose outputs are new needs no entry.
- The `setLoad` vectors are also checked against the REAL
  `validate_entered_load_consistency` trigger and table checks
  (`scripts/vectors-trigger.test.mjs`, PGlite running the whole migration
  chain): every built load is accepted, every `isAcceptedAuthoredLoad` verdict
  is the database's verdict, and every typed number `provenanceForTotal` or
  `solveTypedLoad` claims reproduces its total.

## Files

One file per module, `vectors/<module>.json`:

| File | Functions |
| --- | --- |
| `setLoad.json` | `buildSetLoad`, `isAcceptedAuthoredLoad`, `provenanceForTotal`, `typedFromDraft`, `shownLoadValue`, `typedLoadCandidates`, `solveTypedLoad`, `repairAuthoredLoad`, `constants` |
| `displayLoad.json` | `convertedLoadValue`, `formatLoad`, `formatLoadWithUnit`, `formatTyped`, `displayLoadNumber`, `loadableDefault`, `formatSetLoad`, `stageLoad`, `formatPlanRef` |
| `units.json` | `kgToLb`, `lbToKg`, `toDisplay`, `toTypedDisplay`, `stagedDisplayLoad`, `fromDisplay`, `toStoredKg`, `constants` |
| `loadEntry.json` | `isBodyweightEquipment`, `defaultLoadEntry`, `resolveLoadEntry`, `offersLoadEntry`, `totalKg`, `enteredKg` |
| `plates.json` | `plateDisplayValue`, `split` |
| `corrections.json` | `isNoopCorrection` |
| `sessionFocus.json` | `memberFinished`, `supersetRoundView`, `roundPlacement`, `circuitPlacement`, `pinnedOverviewEntryKey`, `transitionPresentation` |
| `rpe.json` | `constants` (the set and session scales) |
| `e1rm.json` | `epleyE1rm`, `qualifiesForE1rm` |
| `format.json` | `formatAuthoredLoad`, `formatPlate`, `formatStoredTwin` |
| `sections.json` | `normalizeSection`, `supersetRunIssues`, `sectionRank`, `planEntries`, `planBlocks`, `canonicalRowIds`, `sectionUnit`, `entryBand`, `blockBand`, `moveBlock`, `moveEntry` (a planned day's ramp, superset and section structure; rows carry only `id`, `exercise_id`, `section`, `superset_group`) |
| `entries.json` | `plannedExerciseId`, `isLocalBracket`, `groupRamps`, `bracketKind`, `workingSets`, `warmupSets`, `targetSets`, `progressSets`, `entryMet`, `bracketFor`, `isOrphanSet`, `buildEntries`, `setsForEntry`, `supersetLetter`, `supersetPartner`, `supersetInfo` (a session's exercises and their sets; prescription rows and sets carry only the keys the rules read plus `position`/`id`, which must ride through untouched. `isOrphanSet` and `setsForEntry` take the known prescription ids as an array, `supersetPartner` the done entries' keys, and `supersetInfo` returns its Map as `[key, tag]` pairs in insertion order) |
| `sessionOrder.json` | `reconcileEntryOrder`, `sessionEntryMoveIndex`, `moveSessionEntry`, `orderedEntryBlocks`, `blockMoveIndex` (today's order: whole blocks move, separate runs never join) |
| `loadStyle.json` | `offersLoadStyle`, `defaultLoadStyle`, `resolveLoadStyle`, `offersLoadStyleSwitch` (plates or pin stack, from equipment and name) |
| `setReceipt.json` | `projectSetReceipt`, `setQueueHeld`, `correctionWaiting` (what a set's receipt may claim; the server id sets arrive as arrays) |
| `fuzzy.json` | `score`, `rank` (exercise search and the duplicate check on a new exercise) |
| `settings.json` | `read` (what each device setting means for a stored value: the registry's parser, else its default) |

## Format

```json
{"format":1,"module":"setLoad","count":7380,"vectors":[
{"fn":"buildSetLoad","input":[{"loadEntry":"total","typedUnit":"lb","typedValue":225}],"module":"setLoad","output":{"entered_load":225,"entered_unit":"lb","load_entry":"total","load_kg":102.06},"tag":"test"},
...
]}
```

Each vector is `{module, fn, input, output, tag}`:

- `input` is the **argument list**, positional. A function that takes one
  options object has a one-element list.
- `output` is the return value, or `{"$throws": {"name", "code"}}` when the
  call throws (`code` is present for `LoadIntegrityError`). Error messages are
  not compared; a verdict object's `message` (`isAcceptedAuthoredLoad`) is,
  because it is a return value.
- `tag` says where the input came from: `test` (an input the module's own
  `*.test.ts` exercises), `decimals-sweep` (the stored rows the screen
  decimals sweeps in `Session.focus.test.tsx` and `History.decimals.test.tsx`
  render, through the pure formatters those screens call) or `property`
  (seeded generated cases: kg and lb, per side, bars and machine bases,
  quarter-kg steps, nulls and undefined).

Values JSON cannot hold are tagged:

| Value | Encoded |
| --- | --- |
| `undefined` (an argument, or an object field that is present but undefined) | `{"$undefined":true}` |
| `NaN`, `Infinity`, `-Infinity`, `-0` | `{"$number":"NaN"}` etc. |

Every other number is written as JavaScript prints it: the shortest decimal
text that reads back as the same IEEE-754 double, so a decoder that parses it
as a `Double` gets the exact value. Object keys are sorted. Outputs are
compared as canonical text (sorted keys, no whitespace), so `-0` vs `0`, an
absent key vs `null`, and `1` vs `1.0000000000000002` are all mismatches.
Strings are compared exactly: `formatLoad` returning `"102.1"` is the rule,
not a rendering of it.

An absent object key and a key whose value is `{"$undefined":true}` are
different inputs. Swift models `undefined` as "absent" (an optional that is
`nil` and was not supplied) where the TypeScript distinguishes it from `null`
(for example `stagedDisplayLoad(entryKg, undefined, undefined, unit)` and
`isNoopCorrection`'s `rpe` that predates the column).

## Regenerating

```bash
npm --prefix pwa run vectors        # writes vectors/*.json, then replays them
npm --prefix pwa test -- --run      # replays (src/lib/vectors.test.ts) with everything else
node --test scripts/vectors-trigger.test.mjs   # setLoad vectors vs the real trigger
```

The inputs live in `pwa/src/lib/vectors/cases.ts` (fixed seeds, no clock, no
settings); `registry.ts` lists the functions; `record.ts` runs them;
`codec.ts` is the encoding above. `vectors.test.ts` fails when a file's
outputs differ from the TypeScript, and also when its inputs differ from what
`cases.ts` generates, so a new case cannot be added without regenerating.

## Server-only vectors (`vectors/server/`)

Files under `vectors/server/` are for rules that live in the database or an
Edge Function and are NOT ported to a client. The PWA and native vector
registries scan only the top level of `vectors/`, so a file here needs no port
module. The last two below are the exception: the app has those rules too.
Today: `server/guardrails.json`, `server/exercise_pattern.json`,
`server/run_efforts.json`, `server/heart_strap.json` and `server/race_build.json`.

### Guardrails (`server/guardrails.json`)

The training guardrails (ST-97) are SQL functions, so their vectors are
written by hand against the rule table in
`docs/superpowers/specs/2026-12-06-adaptive-training-design.md` (sections 5
to 7) rather than recorded from TypeScript:

```json
{"functions": {"gr_spike_cap": {"args": ["text", "numeric", ...],
  "cases": [{"name": "spike_cap: ...", "args": [...], "expect": {...}}]}}}
```

- `args` are the SQL types, in order; each case's `args` are positional.
- `expect` is a SUBSET of the returned JSON (numbers compare as numbers);
  `throws` is a SQLSTATE; `absent` lists keys that must not be present.
- A case's name starts with the catalogue rule key it proves, and every key
  in `guardrail_catalogue()` has a case or a `ST-97 <key>` check in
  `scripts/validate-db.mjs`.

`node --test scripts/guardrail-vectors.test.mjs` replays every case through
the whole migration chain in PGlite and checks each verdict's tag and
precedence against the catalogue. A native port runs the same cases against
its own implementation of the rules; the thresholds themselves come from the
catalogue, never from a copy.

What reads data (the 30-day baseline, gate evaluation, safety, the draft
checks) is not vectored: it is proven against a database by the `ST-97`
checks in `scripts/validate-db.mjs`.

The `guardrail_catalogue` and `guardrail_override_valid` cases pin catalogue
rows that no rule function reads yet: the training-picture rows (TP-1,
ST-120). They fix each row's tag, precedence, defaults and bounds, and show
that an override stays inside those bounds. Every number in those rows is a
placeholder awaiting the owner's confirmation (ST-181). Each row's `source`
starts `Unconfirmed placeholder (ST-181):`, and
`scripts/guardrail-vectors.test.mjs` lists the rows. Confirming or changing
one takes a new migration, a `docs/decisions.md` entry and the matching case
here. When the rule functions that read a row land (TP-2, TP-6, TP-7,
TP-11), they add cases of their own: TP-11's are `gr_gut_training` and
`gr_under_fuelling`, the fuel rules with every number as an argument.

### Like slope, held on, ground per heartbeat (`server/run_efforts.json`)

The definitions `run_efforts` and `hill_cost` implement, whole synthetic runs
given as segments, and what each must say. Any code that computes one of the
three elsewhere (a phone page, a chart) replays these. Run by
`node --test scripts/run-status.test.mjs`.

### Strap or not (`server/heart_strap.json`), the weeks before a race (`server/race_build.json`)

Two rules the app has too, so the phone and the agent never differ: whose heart
rate is a chest strap's (`run_facts.strap`, Swift `HeartSource`), and the longest
run, climb and descent of the last 42 days and of what they stand beside
(`race_readiness`, Swift `OnTrackWork`). Written by hand; replayed by
`scripts/run-status.test.mjs` and the `StrengthPresentation` tests.

### Movement patterns (`server/exercise_pattern.json`)

`exercise_pattern(name, primary_muscles, category)` (TP-3, ST-122) maps a
library row to the Strength panel's movement pattern: `squat`, `hinge`,
`single_leg`, `calf`, `push`, `pull`, `carry`, `core` or `other`. It is an
immutable SQL function in
`supabase/migrations/20261208120000_tp3_strength_panel_views.sql`, and the
views that use it (`v_primary_lifts`, `v_primary_lift_trend`) are read by RPC
and cache on native, so it is not ported. The cases are hand-reviewed: each
library case carries the seed's own name, primary muscles and category, and
its name says which rule it proves (the order of the rules matters: "Leg
Press" is a squat, "Pallof Press" is core, "Single Leg Calf Raise" is a calf
raise). Same shape as the guardrails file; `expect` is the returned text.
`node scripts/validate-db.mjs` replays every case ("TP-3 exercise_pattern
vectors") and fails if a pattern has no case.

## Not vectored, and why

Only pure functions are vectored: no settings, clock, randomness or I/O.

- `units.stepKg`, `units.stepKgFor`, `loadEntry.getLoadEntryOverride` read the
  device settings registry. Their inputs are a setting; vector them once the
  Swift `Settings` type exists, with the setting as an explicit argument.
- `corrections.correctedSet` mints a fresh UUID for the replacement row. Its
  rule (same place, new numbers, provenance kept only when the total is
  unchanged) would vector cleanly with the id passed in.
- `sessionFocus` functions over `ExerciseEntry[]` with predicate callbacks
  (`supersetGroupEntries`, `twoMemberSuperset`, `focusEntryKey`,
  `remainingProgress`, `isFocusEligible`, `railState`): callbacks are not
  data. The round and rest maths they feed (`supersetRoundView`,
  `roundPlacement`, `circuitPlacement`) is vectored.
- Set-index allocation (spec section 3) is inline in `Session.tsx`, not a pure
  exported function; extracting it is a separate change.
- The screen decimals sweeps scan rendered DOM; what is vectored is the pure
  formatting of the rows they render.
