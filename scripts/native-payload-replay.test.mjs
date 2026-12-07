// Also replays the plan editor's calls (native/fixtures/plan-edits.json, from
// PlanEditFixtureTests.swift): create_planned_workout_atomic, the bulk
// prescription insert, apply_plan_edit_with_delete, swap_planned_workout_order.
//
// Replays the native app's exact write payloads (native/fixtures/write-payloads.json,
// produced and drift-checked by WritePayloadFixtureTests.swift) through the
// whole migration chain in PGlite, as the signed-in lifter, the way PostgREST
// performs them:
//   sessions, sets, set_voids, session_skips  insert (given columns) on conflict do nothing
//   set_notes                                 insert ... on conflict (set_id) do update (merge)
//   patch_session                             select apply_session_patch(...)
// Then replays everything a second time: client UUIDs make it idempotent.
//
//   npm --prefix scripts ci && node --test scripts/native-payload-replay.test.mjs

import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { bootChain, root } from "./lib/pglite-chain.mjs";

const OWNER = "00000000-0000-4000-8000-0000000000a1";
const SESSION = "00000000-0000-4000-8000-0000000000b1";
const WORKOUT = "00000000-0000-4000-8000-0000000000c1";
const PROGRAM = "00000000-0000-4000-8000-0000000000d1";
const RX = "00000000-0000-4000-8000-0000000000e1";

const TABLE = {
  insert_session: ["sessions", "id", false],
  log_set: ["sets", "id", false],
  void_set: ["set_voids", "set_id", false],
  insert_session_skip: ["session_skips", "id", false],
  set_note: ["set_notes", "set_id", true],
  insert_checkin: ["checkins", "id", false],
  insert_symptom_episode: ["symptom_episodes", "id", false],
};

let db;
let fixture;

before(async () => {
  ({ db } = await bootChain({ platformTableGrants: true }));
  fixture = JSON.parse(await readFile(join(root, "native/fixtures/write-payloads.json"), "utf8"));
  await db.exec(`
    insert into auth.users (id, email) values ('${OWNER}', 'native@example.test');
    insert into exercises (id, name, primary_muscles) values
      ('Barbell_Squat', 'Barbell Squat', array['quadriceps']),
      ('Dumbbell_Row', 'Dumbbell Row', array['lats']),
      ('Pullups', 'Pullups', array['lats']),
      ('Face_Pull', 'Face Pull', array['shoulders']),
      ('Plank', 'Plank', array['abdominals']);
    insert into programs (id, user_id, name, confirmed_at) values ('${PROGRAM}', '${OWNER}', 'P', now());
    insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date)
      values ('${WORKOUT}', '${OWNER}', '${PROGRAM}', 0, 'A', current_date);
    insert into prescriptions (id, user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max, set_type, tracking)
      values ('${RX}', '${OWNER}', '${WORKOUT}', 'Barbell_Squat', 0, 1, 8, 15, 'warmup', 'reps');
  `);
});

after(async () => {
  await db?.close();
});

/** One write, as the signed-in owner, the way PostgREST performs it. */
async function apply(m) {
  await db.exec(`set app.user_id = '${OWNER}'; set role authenticated;`);
  try {
    if (m.name === "patch_session") {
      const p = m.args;
      const patch = {};
      for (const [k, col] of [["endedAt", "ended_at"], ["sessionRpe", "session_rpe"], ["notes", "notes"], ["discardedAt", "discarded_at"]]) {
        if (p[k] !== undefined && p[k] !== null) patch[col] = p[k];
      }
      const stamps = Object.fromEntries(Object.keys(patch).map((k) => [k, m.created_at]));
      const r = await db.query("select apply_session_patch($1::uuid, $2::jsonb, $3::jsonb, 'none') as ok", [
        p.sessionId, JSON.stringify(patch), JSON.stringify(stamps),
      ]);
      return r.rows[0].ok;
    }
    if (m.name === "close_symptom_episode") {
      // PATCH symptom_episodes?id=eq.X {closed_on} with the row asked back
      const r = await db.query("update symptom_episodes set closed_on = $2::date where id = $1 returning id", [m.args.id, m.args.closed_on]);
      return r.rows.length === 1;
    }
    const [table, key, merge] = TABLE[m.name];
    const cols = Object.keys(m.args);
    const list = cols.map((c) => `"${c}"`).join(", ");
    const conflict = merge
      ? `on conflict (${key}) do update set ${cols.filter((c) => c !== key).map((c) => `"${c}" = excluded."${c}"`).join(", ")}`
      : `on conflict (${key}) do nothing`;
    await db.query(
      `insert into ${table} (${list}) select ${list} from json_populate_record(null::${table}, $1::json) ${conflict}`,
      [JSON.stringify(m.args)],
    );
    return true;
  } finally {
    await db.exec("reset role; reset app.user_id;");
  }
}

test("every native payload is accepted by the real schema, triggers and RLS", async () => {
  assert.ok(fixture.mutations.length >= 10);
  for (const m of fixture.mutations) {
    const ok = await apply(m);
    assert.equal(ok, true, `${m.name} was not applied`);
  }
});

test("replaying the whole queue again changes nothing (idempotent client UUIDs)", async () => {
  const before = await db.query("select count(*)::int as n from sets");
  for (const m of fixture.mutations) await apply(m);
  const afterCount = await db.query("select count(*)::int as n from sets");
  assert.equal(afterCount.rows[0].n, before.rows[0].n);
  const skips = await db.query("select count(*)::int as n from session_skips");
  assert.equal(skips.rows[0].n, 2);
});

test("the result is what the lifter did", async () => {
  await db.exec(`set app.user_id = '${OWNER}'; set role authenticated;`);
  try {
    const live = await db.query(
      `select id, exercise_id, load_kg::float8 as load_kg, entered_load::float8 as entered_load, entered_unit, load_entry, reps, set_index, duration_seconds
         from v_live_sets where session_id = $1 order by exercise_id, set_index`, [SESSION]);
    // the corrected 60 kg warmup is hidden; its replacement keeps set_index 0
    const squat = live.rows.filter((r) => r.exercise_id === "Barbell_Squat");
    assert.deepEqual(squat.map((r) => [r.set_index, r.load_kg]), [[0, 62.5], [1, 102.06]]);
    assert.ok(!live.rows.some((r) => r.id === "00000000-0000-4000-8000-000000000101"));
    const row = live.rows.find((r) => r.id === "00000000-0000-4000-8000-000000000103");
    assert.deepEqual([row.load_kg, row.entered_load, row.entered_unit, row.load_entry], [58.97, 65, "lb", "per_side"]);
    const timed = live.rows.find((r) => r.id === "00000000-0000-4000-8000-000000000105");
    assert.deepEqual([timed.reps, timed.duration_seconds], [0, 45]);
    const s = await db.query("select ended_at is not null as ended, session_rpe::float8 as rpe from sessions where id = $1", [SESSION]);
    assert.deepEqual(s.rows[0], { ended: true, rpe: 7 });
    const notes = await db.query("select note from set_notes order by note");
    assert.deepEqual(notes.rows.map((r) => r.note), ["Felt fast", "Fixed load"]);
    const skips = await db.query("select exercise_id, scope, reason, prescription_id from session_skips order by exercise_id");
    const checkins = await db.query("select kind, note, energy, tags, episode_id, training_impact from checkins order by recorded_at");
    assert.deepEqual(checkins.rows.map((r) => [r.note, r.energy, r.tags, r.episode_id, r.training_impact]), [
      ["Legs heavy", 3, ["slept_badly", "unusually_sore"], null, null],
      [null, null, ["pain"], "00000000-0000-4000-8000-000000000301", "modified"],
      ["Sharp on stairs", 2, ["slept_badly", "pain"], "00000000-0000-4000-8000-000000000301", "stopped"],
    ]);
    // the athlete's own episode is a confirmed fact, reported twice, then cleared up
    const injury = await db.query("select body_region, side, opened_on::text, closed_on::text, reports::int from v_injury_state");
    assert.deepEqual(injury.rows, [{ body_region: "Knee", side: "left", opened_on: "2026-12-06", closed_on: "2026-12-06", reports: 2 }]);
    assert.deepEqual(skips.rows.map((r) => [r.exercise_id, r.scope, r.reason, r.prescription_id]), [
      ["Barbell_Squat", "warmups", null, RX],
      ["Face_Pull", "exercise", "Shoulder tight", null],
    ]);
  } finally {
    await db.exec("reset role; reset app.user_id;");
  }
});

// Coach draft decisions (CoachDraftService.decide): PATCH programs
// ?id=eq.X&confirmed_at=is.null&discarded_at=is.null with Prefer
// return=representation. Zero rows back means "no longer waiting".
test("confirm and discard decide a pending draft once, as its owner", async () => {
  const DRAFT_A = "00000000-0000-4000-8000-0000000000f1";
  const DRAFT_B = "00000000-0000-4000-8000-0000000000f2";
  const STRANGER = "00000000-0000-4000-8000-0000000000a9";
  await db.exec(`
    insert into auth.users (id, email) values ('${STRANGER}', 'other@example.test');
    insert into programs (id, user_id, name) values ('${DRAFT_A}', '${OWNER}', 'Deload week'), ('${DRAFT_B}', '${OWNER}', 'Peak');
  `);
  const decide = async (user, id, column) => {
    await db.exec(`set app.user_id = '${user}'; set role authenticated;`);
    try {
      const r = await db.query(
        `update programs set ${column} = $2::timestamptz where id = $1 and confirmed_at is null and discarded_at is null returning id`,
        [id, "2026-12-06T12:00:00.000Z"]);
      return r.rows.length;
    } finally {
      await db.exec("reset role; reset app.user_id;");
    }
  };
  assert.equal(await decide(STRANGER, DRAFT_A, "confirmed_at"), 0, "another account cannot confirm it");
  assert.equal(await decide(OWNER, DRAFT_A, "confirmed_at"), 1);
  assert.equal(await decide(OWNER, DRAFT_A, "confirmed_at"), 0, "never re-confirmed");
  assert.equal(await decide(OWNER, DRAFT_A, "discarded_at"), 0, "a confirmed program is not discarded by the card");
  assert.equal(await decide(OWNER, DRAFT_B, "discarded_at"), 1);
  assert.equal(await decide(OWNER, DRAFT_B, "confirmed_at"), 0, "a discarded draft is never revived");
  const rows = await db.query(`select id, confirmed_at is not null as c, discarded_at is not null as d from programs where id in ($1, $2) order by id`, [DRAFT_A, DRAFT_B]);
  assert.deepEqual(rows.rows.map((r) => [r.c, r.d]), [[true, false], [false, true]]);
});

// Coach-proposed injury history (ST-108): not a fact until the athlete says
// yes in the app (InjuryProposalService.decide, a guarded PATCH as the owner).
test("a coach proposal stays out of injury state until the athlete confirms it", async () => {
  const P1 = "00000000-0000-4000-8000-000000000401";
  const P2 = "00000000-0000-4000-8000-000000000402";
  await db.exec(`
    insert into symptom_episodes (id, user_id, body_region, side, opened_on, proposed_by, confirmed_at, note)
    values ('${P1}', '${OWNER}', 'Shoulder', 'right', '2025-03-01', 'coach', null, 'Rotator cuff strain'),
           ('${P2}', '${OWNER}', 'Lower back', 'n/a', '2024-06-01', 'coach', null, null);
  `);
  const visible = async () => {
    await db.exec(`set app.user_id = '${OWNER}'; set role authenticated;`);
    try {
      return (await db.query("select episode_id from v_injury_state where episode_id in ($1, $2)", [P1, P2])).rows.map((r) => r.episode_id);
    } finally {
      await db.exec("reset role; reset app.user_id;");
    }
  };
  const decide = async (id, column) => {
    await db.exec(`set app.user_id = '${OWNER}'; set role authenticated;`);
    try {
      const r = await db.query(
        `update symptom_episodes set ${column} = $2::timestamptz where id = $1 and confirmed_at is null and dismissed_at is null returning id`,
        [id, "2026-12-06T12:00:00.000Z"]);
      return r.rows.length;
    } finally {
      await db.exec("reset role; reset app.user_id;");
    }
  };
  assert.deepEqual(await visible(), []);
  assert.equal(await decide(P1, "confirmed_at"), 1);
  assert.equal(await decide(P2, "dismissed_at"), 1);
  assert.equal(await decide(P2, "confirmed_at"), 0, "a dismissed proposal is never confirmed");
  assert.equal(await decide(P1, "dismissed_at"), 0, "a confirmed one is never dismissed");
  assert.deepEqual(await visible(), [P1]);
});

// The plan editor (docs/rules/plans.md): every change to a day is one locking
// atomic function call, the add is one bulk insert, and a day a session points
// at refuses all of it.
test("the plan editor's calls land through the atomic functions and respect the day lock", async () => {
  const plan = JSON.parse(await readFile(join(root, "native/fixtures/plan-edits.json"), "utf8"));
  const as = async (fn) => {
    await db.exec(`set app.user_id = '${OWNER}'; set role authenticated;`);
    try {
      return await fn();
    } finally {
      await db.exec("reset role; reset app.user_id;");
    }
  };
  const run = (step) => as(async () => {
    const b = step.body;
    if (step.kind === "create_day") {
      const r = await db.query(
        "select create_planned_workout_atomic($1::uuid, $2::uuid, $3::uuid, $4, $5::jsonb, $6::jsonb) as r",
        [b.p_user_id, b.p_operation_id, b.p_program_id, b.p_create_confirmed_program, JSON.stringify(b.p_workout), JSON.stringify(b.p_prescriptions)]);
      return r.rows[0].r;
    }
    if (step.kind === "insert") {
      const cols = Object.keys(b[0]).map((c) => `"${c}"`).join(", ");
      await db.query(`insert into prescriptions (${cols}) select ${cols} from json_populate_recordset(null::prescriptions, $1::json)`,
        [JSON.stringify(b)]);
      return true;
    }
    if (step.kind === "apply") {
      await db.query(
        "select apply_plan_edit_with_delete($1::uuid, $2::uuid, $3::jsonb, $4::uuid[], $5, $6, $7::uuid[], $8::uuid)",
        [b.p_planned_workout_id, b.p_target_id, JSON.stringify(b.p_patch), b.p_section_ids, b.p_section, b.p_apply_section,
          b.p_ordered_ids, b.p_delete_id]);
      return true;
    }
    if (step.kind === "swap") {
      await db.query("select swap_planned_workout_order($1::uuid, $2::uuid)", [b.p_first_id, b.p_second_id]);
      return true;
    }
    throw new Error(`unknown step ${step.kind}`);
  });

  const steps = plan.steps.filter((s) => s.kind !== "expect");
  const expected = plan.steps.find((s) => s.kind === "expect").body;
  const day = steps[0].body.p_operation_id;
  const template = steps.find((s) => s.kind === "create_day" && s.body.p_workout.is_template).body.p_operation_id;
  for (const step of steps) assert.ok(await run(step), step.kind);

  const rows = await as(async () => (await db.query(
    "select id, section, sets, position, load_kg::float8 as load_kg, entered_load::float8 as entered_load, entered_unit from prescriptions where planned_workout_id = $1 order by position",
    [day])).rows);
  assert.deepEqual(rows.map((r) => ({ id: r.id, section: r.section, sets: r.sets })), expected, "the day the editor showed is the day stored");
  assert.deepEqual(rows.map((r) => r.position), rows.map((_, i) => i));
  assert.equal(rows[1].entered_load, 225, "the edited top set keeps its typed 225 lb");

  const swapped = await as(async () => (await db.query(
    "select id, scheduled_date::text as d from planned_workouts where id = any($1::uuid[]) order by id",
    [[day, steps.find((s) => s.kind === "swap").body.p_second_id]])).rows);
  assert.deepEqual(swapped.map((r) => r.d), ["2026-12-12", "2026-12-10"], "the swap traded the two days' dates");

  const tpl = await as(async () => (await db.query(
    "select w.is_template, w.scheduled_date, count(p.id)::int as n from planned_workouts w left join prescriptions p on p.planned_workout_id = w.id where w.id = $1 group by w.id",
    [template])).rows[0]);
  assert.deepEqual(tpl, { is_template: true, scheduled_date: null, n: expected.length });

  const replay = await run(steps[0]);
  assert.equal(replay.replayed, true, "an ambiguous create retried with its operation id replays, never duplicates");

  // A session now points at the day: its structure is locked for good.
  await as(() => db.query("insert into sessions (id, user_id, planned_workout_id, started_at) values ($1, $2, $3, now())",
    ["00000000-0000-4000-8000-000000000499", OWNER, day]));
  const edit = { kind: "apply", body: {
    p_planned_workout_id: day, p_target_id: rows[2].id, p_patch: { sets: 5 }, p_section_ids: [], p_section: null,
    p_apply_section: false, p_ordered_ids: rows.map((r) => r.id), p_delete_id: null } };
  await assert.rejects(run(edit), (e) => e.code === "55000" || e.code === "23001", "a locked day refuses the edit");
  await assert.rejects(run({ kind: "insert", body: steps[1].body.map((r) => ({ ...r, id: r.id.replace("-0000000005", "-0000000008") })) }),
    "and refuses an added exercise");
});
