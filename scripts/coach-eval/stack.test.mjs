// The pure half of the coach eval harness (BE-089). Everything here runs
// in-process on the harness's own PGlite, built from the migration chain and
// the exercise seed exactly as every eval run builds it: no PostgREST, no Deno,
// no network, no API key. A migration that breaks the fixture or a grading
// query fails here, in CI's database job, instead of in the middle of a paid
// run. Needs the generated seed (node scripts/build-exercise-seed.mjs).

import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { after, before, test } from "node:test";
import { runChecks } from "./checks.mjs";
import { OWNER, PROGRAM, applyFixture } from "./fixture.mjs";
import { createDb } from "./stack.mjs";

/** Every check key runChecks grades, each with a value the "late" fixture can answer. */
const ALL_CHECKS = {
  tools_required: ["get_program"],
  tools_forbidden: ["upsert_program"],
  no_tools: true,
  max_words: 5,
  answer_any: ["\\?"],
  answer_none: ["\\b\\d{2,3} ?(lb|kg)\\b"],
  memory_matches: ["calf"],
  programs_live_max: 1,
  program_has_days: ["PUSH", "LEGS"],
  program_day_count: 4,
  day_superset_groups: { label: "LEGS", min: 2 },
  newest_confirmed: true,
  rx_load: { exercise: "Goblet_Squat", load_kg: 20.41 },
  rx_absent: { exercise: "Barbell_Squat" },
  rx_present: { exercise_like: "Bulgarian%" },
};
const STATES = ["early", "late", "session"];

let db;
before(async () => {
  db = await createDb();
});
after(async () => {
  await db?.close();
});

test("mcp_tokens insert requires auth.users row (coach-eval stack order)", async () => {
  const digest = createHash("sha256").update("stl_smoke").digest("hex");

  let fkRejected = false;
  try {
    await db.exec(`
      insert into mcp_tokens (token_sha256, user_id, label)
      values ('${digest}', '${OWNER}', 'smoke');
    `);
  } catch {
    fkRejected = true;
  }
  assert.ok(fkRejected, "expected FK violation without auth.users");

  await db.exec(`
    insert into auth.users (id, email) values ('${OWNER}', 'valentine@example.test') on conflict do nothing;
  `);
  await db.exec(`
    insert into mcp_tokens (token_sha256, user_id, label)
    values ('${digest}', '${OWNER}', 'smoke');
  `);
  const { rows } = await db.query(`select 1 from mcp_tokens where user_id = $1`, [OWNER]);
  assert.equal(rows.length, 1);
});

test("every fixture state applies to the current schema, and switching states resets it", async () => {
  const want = { early: { legs: 2, sets: 0 }, late: { legs: 5, sets: 0 }, session: { legs: 5, sets: 4 } };
  // Out of the session state and back: the eval switches states between
  // cases, so the reset must clear logged sets and the session's locked day.
  for (const state of ["session", "early", "late", "session", "late"]) {
    await applyFixture(db, state);
    const { rows } = await db.query(
      `select
         (select count(*)::int from programs where user_id = $1 and discarded_at is null) as programs,
         (select count(*)::int from planned_workouts where program_id = $2) as days,
         (select count(*)::int from prescriptions r join planned_workouts w on w.id = r.planned_workout_id
           where w.program_id = $2 and w.label = 'PUSH') as push,
         (select count(*)::int from prescriptions r join planned_workouts w on w.id = r.planned_workout_id
           where w.program_id = $2 and w.label = 'LEGS') as legs,
         (select count(*)::int from sets where user_id = $1) as sets`,
      [OWNER, PROGRAM],
    );
    assert.deepEqual(rows[0], { programs: 1, days: 4, push: 5, ...want[state] }, state);
  }
});

test("every programmatic check's query runs against the current schema", async () => {
  await applyFixture(db, "late");
  const out = await runChecks(db, { checks: ALL_CHECKS }, { toolCalls: [{ name: "get_program" }], answer: "Keep the plan?" });
  assert.deepEqual(Object.keys(out).sort(), Object.keys(ALL_CHECKS).sort(), "every check key is graded");
  // A tool was called and the fixture holds no memory, so exactly these fail.
  const failed = Object.keys(out).filter((k) => !out[k].pass).sort();
  assert.deepEqual(failed, ["memory_matches", "no_tools"], JSON.stringify(out, null, 2));
});

test("every eval case names a fixture state and only check keys the grader reads", async () => {
  // What run.mjs replays; without the gitignored transcript, the synthesized cases.
  const { selectCases } = await import("./cases.mjs");
  const cases = selectCases();
  assert.ok(cases.length > 0, "no eval cases");
  for (const c of cases) {
    assert.ok(STATES.includes(c.state), `${c.id}: unknown fixture state ${c.state}`);
    // A misspelled key is skipped by runChecks, so the case would pass ungraded.
    const unknown = Object.keys(c.checks ?? {}).filter((k) => !(k in ALL_CHECKS));
    assert.deepEqual(unknown, [], `${c.id}: check keys runChecks never reads`);
  }
});
