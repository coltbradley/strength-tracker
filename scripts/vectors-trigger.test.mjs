// The setLoad shared vectors (vectors/setLoad.json) against the REAL
// database: the whole supabase/migrations chain in PGlite, so the
// validate_entered_load_consistency trigger and every table check are the
// production ones. The vectors are what the Swift port must reproduce, so
// this is what makes them a statement about Postgres and not only about the
// TypeScript that recorded them.
//
//   npm --prefix scripts ci && node --test scripts/vectors-trigger.test.mjs
//
// - every buildSetLoad output (that did not throw) inserts into sets, and
//   into prescriptions when the load is above zero: zero refusals;
// - every isAcceptedAuthoredLoad verdict is the database's verdict on the
//   same row in the same table: accepted exactly when the vector says ok;
// - every provenanceForTotal and solveTypedLoad answer that claims a typed
//   number reproduces its total in the database.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import { bootChain, root } from "./lib/pglite-chain.mjs";

const OWNER = "00000000-0000-4000-8000-0000000000a1";
const SESSION = "00000000-0000-4000-8000-0000000000b1";
const WORKOUT = "00000000-0000-4000-8000-0000000000c1";
const EX = "Barbell_Squat";

let db;
let vectors;

/** The tagged JSON encoding of vectors/README.md, decoded. */
function decode(v) {
  if (v === null || typeof v !== "object") return v;
  if (Array.isArray(v)) return v.map(decode);
  const keys = Object.keys(v);
  if (keys.length === 1 && keys[0] === "$undefined") return undefined;
  if (keys.length === 1 && keys[0] === "$number")
    return { NaN, Infinity, "-Infinity": -Infinity, "-0": -0 }[v.$number];
  return Object.fromEntries(keys.map((k) => [k, decode(v[k])]));
}

before(async () => {
  const file = JSON.parse(await readFile(join(root, "vectors", "setLoad.json"), "utf8"));
  vectors = file.vectors.map((v) => ({ ...v, input: decode(v.input), output: decode(v.output) }));
  ({ db } = await bootChain());
  await db.exec(`
    insert into auth.users (id, email) values ('${OWNER}', 'p@example.test');
    insert into exercises (id, name, primary_muscles) values ('${EX}', 'Squat', array['quadriceps']);
    insert into sessions (id, user_id, started_at) values ('${SESSION}', '${OWNER}', now());
    insert into programs (id, user_id, name, confirmed_at) values ('00000000-0000-4000-8000-0000000000d1', '${OWNER}', 'P', now());
    insert into planned_workouts (id, user_id, program_id, day_index, label)
      values ('${WORKOUT}', '${OWNER}', '00000000-0000-4000-8000-0000000000d1', 0, 'A');
  `);
});
after(async () => {
  await db?.close();
});

// numbers travel as the decimal text a JSON body would carry
const str = (v) => (v === null || v === undefined ? null : String(v));

let setIndex = 0;
async function insertSet(row) {
  setIndex += 1;
  try {
    await db.query(
      `insert into sets (id, user_id, session_id, exercise_id, set_index, set_type, load_kg, reps,
                         load_entry, entered_load, entered_unit)
       values ($1, $2, $3, $4, $5, 'working', $6, 5, $7::load_entry_mode, $8, $9::load_unit)`,
      [randomUUID(), OWNER, SESSION, EX, setIndex, str(row.load_kg), row.load_entry ?? null,
        str(row.entered_load), row.entered_unit ?? null],
    );
    return null;
  } catch (e) {
    return e.message;
  }
}
let rxPos = 0;
async function insertRx(row) {
  rxPos += 1;
  try {
    await db.query(
      `insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max,
                                  load_kg, load_pct_tm, load_entry, entered_load, entered_unit)
       values ($1, $2, $3, $4, $5, 3, 5, 5, $6, $7, $8::load_entry_mode, $9, $10::load_unit)`,
      [randomUUID(), OWNER, WORKOUT, EX, rxPos, str(row.load_kg), row.load_pct_tm ?? null,
        row.load_entry ?? null, str(row.entered_load), row.entered_unit ?? null],
    );
    return null;
  } catch (e) {
    return e.message;
  }
}

const of = (fn) => vectors.filter((v) => v.fn === fn);
const threw = (out) => out !== null && typeof out === "object" && "$throws" in out;

test("every buildSetLoad vector output is accepted by the database (sets and prescriptions)", async () => {
  const refusals = [];
  let inserted = 0;
  for (const v of of("buildSetLoad")) {
    if (threw(v.output)) continue;
    const err = await insertSet(v.output);
    if (err !== null) refusals.push({ input: v.input, output: v.output, err });
    inserted++;
    if (v.output.load_kg > 0) {
      const rxErr = await insertRx(v.output);
      if (rxErr !== null) refusals.push({ input: v.input, output: v.output, rxErr });
    }
  }
  assert.ok(inserted > 1000, `only ${inserted} built loads in the vectors`);
  assert.deepEqual(refusals.slice(0, 3), [], `${refusals.length} database refusals`);
  console.log(`  buildSetLoad: ${inserted} vector outputs inserted, 0 refusals`);
});

test("every isAcceptedAuthoredLoad vector verdict is the database's verdict", async () => {
  const disagreements = [];
  let accepted = 0;
  let refused = 0;
  for (const v of of("isAcceptedAuthoredLoad")) {
    const [row, table = "sets"] = v.input;
    const err = table === "sets" ? await insertSet(row) : await insertRx(row);
    const real = err === null;
    if (real !== v.output.ok) disagreements.push({ table, row, vector: v.output, err });
    else real ? accepted++ : refused++;
  }
  assert.deepEqual(disagreements.slice(0, 3), [], `${disagreements.length} disagreements`);
  assert.ok(accepted > 100 && refused > 100, `weak coverage: ${accepted} accepted / ${refused} refused`);
  console.log(`  isAcceptedAuthoredLoad: ${accepted} accepted + ${refused} refused, all identical to the database`);
});

test("every typed number provenanceForTotal or solveTypedLoad claims reproduces its total in the database", async () => {
  const refusals = [];
  let claims = 0;
  for (const v of of("provenanceForTotal")) {
    const [total, , entry] = v.input;
    if (v.output.entered_load === null) continue;
    claims++;
    const row = { load_kg: total, load_entry: entry, ...v.output };
    const err = await insertSet(row);
    if (err !== null) refusals.push({ row, err });
  }
  for (const v of of("solveTypedLoad")) {
    if (v.output === null) continue;
    claims++;
    const row = { load_kg: v.input[0].load_kg, load_entry: v.input[0].load_entry, ...v.output };
    const err = await insertSet(row);
    if (err !== null) refusals.push({ row, err });
  }
  assert.ok(claims > 500, `only ${claims} claims in the vectors`);
  assert.deepEqual(refusals.slice(0, 3), [], `${refusals.length} database refusals`);
  console.log(`  provenance/solve: ${claims} claimed typed numbers, all accepted`);
});
