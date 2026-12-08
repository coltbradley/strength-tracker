# Loads, units and display precision

Rationale behind the one-line rules in `AGENTS.md`. Moved here verbatim from
AGENTS.md on 2026-12-07 (ST-73); the binding summary stays in AGENTS.md.

## Typed loads are never rounded

- A shown load that feeds a write is never rounded below what was typed: kg
  keeps two decimals (`toTypedDisplay`; the column is numeric(6,2), a 1.25 kg
  step is 21.25), lb one. `toDisplay` is for read-only quotes of a converted
  value. The write path never rounds: `buildSetLoad` takes the typed value.

## Display precision

- Display precision (`pwa/src/lib/displayLoad.ts` is the ONE formatter; route
  every load, total, e1RM, volume, goal, bodyweight and plate total through
  `formatLoad`, never a raw `toFixed` / `Math.round` / `toDisplay` in a string):
  (1) what the lifter typed shows exactly as typed, in the unit typed; (2)
  anything converted shows at most one decimal, no trailing ".0", no float
  artefacts, in both units (never 102.06, 44.09, 225.97); the only second
  decimal is a quarter-kg read in kg with nothing typed (21.25); (3) a
  plan / last-time number arriving from the other unit is STAGED as the nearest
  loadable value on the exercise's step grid (`stageLoad` /
  `loadableDefault`), as a typed number, with the source quoted beside it
  ("plan 100 kg") and logged through `buildSetLoad` like any typed value; (4)
  totals and derived numbers, plate totals and every coach-visible string
  follow (2); (5) a typed bodyweight round-trips, a converted one follows (2).
  Never change a stored value to make the display nice. Weekly tonnage, a
  headline sum, is rule (2) at whole-number precision through
  `formatTonnage` in the same file (ST-184); it was a raw
  `Math.round(...).toLocaleString()` in two places until then. A new surface
  that prints a load needs a case in the decimals sweeps
  (`Session.focus.test.tsx` "decimals sweep", `History.decimals.test.tsx`).

## Units

- Units are kg in the database everywhere. Display conversion is client-side.

## load_kg is the total system load

- `load_kg` is ALWAYS the TOTAL system load — the whole weight moved in one
  rep. A pair of 30 kg dumbbells is stored as 60. Never store a per-hand
  value in `load_kg`; every view, chart and MCP read assumes totals and would
  be silently wrong. `sets.load_entry` / `prescriptions.load_entry`
  (`'total'` | `'per_side'` | NULL) record how the number was ENTERED, so the
  UI can show "30 × 2" and Claude can quote it back honestly. NULL means
  UNKNOWN, never "confirmed total": those rows predate the convention and
  `sets` is append-only, so they can never be corrected. Single-arm work is
  `'total'` (one dumbbell IS the whole system for that rep); what is per side
  there is the reps, which are deliberately not modelled. BOTH write paths
  resolve the convention identically now — the session screen and the plan
  editor (the scheme sheet on the way in, the row editor for rows that already
  exist) derive per-hand from the exercise's `equipment` and name and show the
  same control with the same words, so a prescription typed as "20 per hand" is
  stored as 40 with `load_entry` 'per_side' and reads back as entered. The plan
  editor wrote neither until it learned this, which is why a real user's whole
  plan is stored at half; it is also why the editor loads the exercise library
  on mount rather than when the picker opens, since a row editor that cannot
  tell dumbbells from a barbell is how that happened.

## One derivation: buildSetLoad

- `load_kg`, `load_entry`, `entered_load` and `entered_unit` are derived in ONE
  place: `buildSetLoad({ typedValue, typedUnit, loadEntry })` in
  `pwa/src/lib/setLoad.ts` (byte-identical copy for the Edge Functions in
  `supabase/functions/mcp-server/lib/setLoad.ts`). The typed number and its
  unit are the source of truth; kg is computed from them with the database's
  own exact decimal rounding. Never compute a total with `* 0.45359237`,
  `Math.round`, `toDisplay` or `fromDisplay` and write it beside a separately
  held typed number, never copy `entered_*` across a changed total, and never
  add a second derivation: the database's authored-load trigger refuses any
  row where the four fields disagree, and the refusal arrives after the
  lifter has left the screen, as a dead write on a phone. Every set that
  enters the outbox passes `isAcceptedAuthoredLoad` (the TS mirror of the
  trigger) first, so a violating set raises an error to the lifter instead of
  being queued. The guard is `scripts/load-integrity.test.mjs`, which runs the
  full migration chain in PGlite and inserts thousands of property-generated
  `buildSetLoad` outputs (zero rejections allowed) plus arbitrary
  inconsistent rows (the mirror must agree with SQL on every one). If you
  change the trigger, change `setLoad.ts`, copy it to the MCP directory, and
  keep that test green. Surfaces that print a stored load use
  `shownLoadValue` / `formatAuthoredLoad` so what was typed reads back as
  typed. Root cause and incident timeline: `docs/decisions.md` 2026-10-01.

## Load presentation modes

- Load presentation is a closed set of six modes
  (`pwa/src/lib/loadStyle.ts`: `LoadStyle = 'plates' | 'stack'`, crossed
  with the existing unilateral ×1/×2 and bodyweight cases already in
  `loadEntry.ts`), chosen per exercise in the person's synced
  `ExercisePref`, and it changes ONLY how a load is entered and what the
  plate calculator shows — never `load_kg`, which stays the total system
  load regardless of mode. `ExercisePref.barKg` now means 'base weight'
  (a bar OR a machine's sled/pin start), and there is no `base_kg` column
  on `exercises`, `sets` or `prescriptions` and never will be: the base is
  presentation, resolved the same three-step order `loadEntry` already uses
  (the person's own override, then prescription, then a guess from
  `equipment` and name), and a value that only affects how a number is
  SHOWN has no business on a row that is supposed to be the total someone
  actually moved. `exercise_prefs.bar_kg` is that override, per person.
