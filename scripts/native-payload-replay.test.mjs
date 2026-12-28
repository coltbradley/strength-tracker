// Also replays the plan editor's calls (native/fixtures/plan-edits.json, from
// PlanEditFixtureTests.swift) through apply_mutation: create_planned_workout,
// apply_plan_edit, swap_day_order; plus the bulk prescription insert, which
// has no mutation yet.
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
const RUN = "00000000-0000-4000-8000-000000000601";

const TABLE = {
  insert_session: ["sessions", "id", false],
  log_set: ["sets", "id", false],
  void_set: ["set_voids", "set_id", false],
  insert_session_skip: ["session_skips", "id", false],
  set_note: ["set_notes", "set_id", true],
  insert_checkin: ["checkins", "id", false],
  insert_symptom_episode: ["symptom_episodes", "id", false],
  // merges; the exercise_prefs_lww trigger keeps the newer client stamp
  set_exercise_pref: ["exercise_prefs", "user_id, exercise_id", true],
  log_bodyweight: ["bodyweight_log", "id", false],
  record_pain_check: ["pain_checks", "id", false],
};

let db;
let fixture;

const SEED = `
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
    insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s, name)
      values ('${RUN}', '${OWNER}', 'garmin', 'run-1', 'run', '2026-12-05T08:00:00Z', 1800, 'Morning Run');
  `;

/** A whole migration chain in PGlite with the lifter, the exercises and today's planned day. */
async function freshDb() {
  const { db: d } = await bootChain({ platformTableGrants: true });
  await d.exec(SEED);
  return d;
}

before(async () => {
  db = await freshDb();
  fixture = JSON.parse(await readFile(join(root, "native/fixtures/write-payloads.json"), "utf8"));
});

after(async () => {
  await db?.close();
});

/** One write, as the signed-in owner, the way PostgREST performs it. */
async function apply(m, d = db) {
  // A name has no table path: it goes through the contract, below, or waits.
  if (m.name === "rename_session" || m.name === "rename_activity") return true;
  await d.exec(`set app.user_id = '${OWNER}'; set role authenticated;`);
  try {
    if (m.name === "patch_session") {
      const p = m.args;
      const patch = {};
      for (const [k, col] of [["endedAt", "ended_at"], ["sessionRpe", "session_rpe"], ["notes", "notes"], ["discardedAt", "discarded_at"],
        ["bodyweightKg", "bodyweight_kg"]]) {
        if (p[k] !== undefined && p[k] !== null) patch[col] = p[k];
      }
      const stamps = Object.fromEntries(Object.keys(patch).map((k) => [k, m.created_at]));
      const r = await d.query("select apply_session_patch($1::uuid, $2::jsonb, $3::jsonb, 'none') as ok", [
        p.sessionId, JSON.stringify(patch), JSON.stringify(stamps),
      ]);
      return r.rows[0].ok;
    }
    if (m.name === "edit_bodyweight") {
      // PATCH bodyweight_log?id=eq.X {weight_kg} with the row asked back
      const r = await d.query("update bodyweight_log set weight_kg = $2 where id = $1 returning id", [m.args.id, m.args.weight_kg]);
      return r.rows.length === 1;
    }
    if (m.name === "delete_bodyweight") {
      // DELETE bodyweight_log?id=eq.X with the row asked back; a replay finds
      // it gone, which the second pass below allows
      const r = await d.query("delete from bodyweight_log where id = $1 returning id", [m.args.id]);
      return r.rows.length === 1 || "gone";
    }
    if (m.name === "close_symptom_episode") {
      // PATCH symptom_episodes?id=eq.X {closed_on} with the row asked back
      const r = await d.query("update symptom_episodes set closed_on = $2::date where id = $1 returning id", [m.args.id, m.args.closed_on]);
      return r.rows.length === 1;
    }
    const [table, key, merge] = TABLE[m.name];
    const cols = Object.keys(m.args);
    const list = cols.map((c) => `"${c}"`).join(", ");
    const conflict = merge
      ? `on conflict (${key}) do update set ${cols.filter((c) => c !== key).map((c) => `"${c}" = excluded."${c}"`).join(", ")}`
      : `on conflict (${key}) do nothing`;
    await d.query(
      `insert into ${table} (${list}) select ${list} from json_populate_record(null::${table}, $1::json) ${conflict}`,
      [JSON.stringify(m.args)],
    );
    return true;
  } finally {
    await d.exec("reset role; reset app.user_id;");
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
  // The removed weigh-in's insert lands again on replay, and its removal
  // takes it out again: the same end state.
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
    // Bodyweight (ST-154): both homes, one read. The session's weigh-in rode
    // on its Finish; the rest-day one was corrected; the other was removed.
    const bw = await db.query(`select source, source_id::text, weight_kg::float8 as kg from v_bodyweight
        where user_id = $1 order by measured_at desc`, [OWNER]);
    assert.deepEqual(bw.rows, [
      { source: "session", source_id: SESSION, kg: 81.65 },
      { source: "log", source_id: "00000000-0000-4000-8000-000000000501", kg: 81.8 },
    ]);
    const notes = await db.query("select note from set_notes order by note");
    assert.deepEqual(notes.rows.map((r) => r.note), ["Felt fast", "Fixed load"]);
    const skips = await db.query("select exercise_id, scope, reason, prescription_id from session_skips order by exercise_id");
    const checkins = await db.query("select kind, note, energy, tags, episode_id, training_impact from checkins order by recorded_at");
    assert.deepEqual(checkins.rows.map((r) => [r.note, r.energy, r.tags, r.episode_id, r.training_impact]), [
      ["Legs heavy", 3, ["slept_badly", "unusually_sore"], null, null],
      [null, null, ["pain"], "00000000-0000-4000-8000-000000000301", "modified"],
      ["Sharp on stairs", 2, ["slept_badly", "pain"], "00000000-0000-4000-8000-000000000301", "stopped"],
    ]);
    // the number given at the second check-in, once, on the injury it is about
    const pains = await db.query("select episode_id, phase, nrs_0_10, session_id, prompt_id from pain_checks");
    assert.deepEqual(pains.rows, [{ episode_id: "00000000-0000-4000-8000-000000000301", phase: "post", nrs_0_10: 4, session_id: null, prompt_id: null }]);
    // the athlete's own episode is a confirmed fact, reported twice, then cleared up
    const injury = await db.query("select body_region, side, opened_on::text, closed_on::text, reports::int from v_injury_state");
    assert.deepEqual(injury.rows, [{ body_region: "Knee", side: "left", opened_on: "2026-12-06", closed_on: "2026-12-06", reports: 2 }]);
    assert.deepEqual(skips.rows.map((r) => [r.exercise_id, r.scope, r.reason, r.prescription_id]), [
      ["Barbell_Squat", "warmups", null, RX],
      ["Face_Pull", "exercise", "Shoulder tight", null],
    ]);
    // Exercise prefs (ST-153): the cleared one is a tombstone row, never a
    // delete, and the replay of its older value above did not resurrect it.
    const prefs = await db.query(`select exercise_id, bar_kg::float8 as bar_kg, rest_seconds, load_entry, load_style,
        updated_at = '2026-12-06T09:02:00.000Z'::timestamptz as cleared_at
        from exercise_prefs order by exercise_id`);
    assert.deepEqual(prefs.rows, [
      { exercise_id: "Barbell_Squat", bar_kg: null, rest_seconds: null, load_entry: null, load_style: null, cleared_at: true },
      { exercise_id: "Dumbbell_Row", bar_kg: null, rest_seconds: 90, load_entry: "total", load_style: null, cleared_at: false },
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
test("the plan editor's mutations land through apply_mutation and respect the day lock", async () => {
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
    if (step.kind === "mutation") {
      const r = await db.query("select apply_mutation($1::jsonb) as r", [JSON.stringify(b)]);
      return r.rows[0].r;
    }
    if (step.kind === "insert") {
      const cols = Object.keys(b[0]).map((c) => `"${c}"`).join(", ");
      await db.query(`insert into prescriptions (${cols}) select ${cols} from json_populate_recordset(null::prescriptions, $1::json)`,
        [JSON.stringify(b)]);
      return true;
    }
    throw new Error(`unknown step ${step.kind}`);
  });

  const steps = plan.steps.filter((s) => s.kind !== "expect");
  const expected = plan.steps.find((s) => s.kind === "expect").body;
  const named = (name) => steps.filter((s) => s.kind === "mutation" && s.body.name === name);
  const day = named("create_planned_workout")[0].body.args.operation_id;
  const template = named("create_planned_workout").find((s) => s.body.args.workout.is_template).body.args.operation_id;
  for (const step of steps) {
    const r = await run(step);
    if (step.kind === "mutation") assert.equal(r.status, "accepted", `${step.body.name}: ${JSON.stringify(r)}`);
    else assert.ok(r, step.kind);
  }

  const rows = await as(async () => (await db.query(
    "select id, section, sets, position, load_kg::float8 as load_kg, entered_load::float8 as entered_load, entered_unit from prescriptions where planned_workout_id = $1 order by position",
    [day])).rows);
  assert.deepEqual(rows.map((r) => ({ id: r.id, section: r.section, sets: r.sets })), expected, "the day the editor showed is the day stored");
  assert.deepEqual(rows.map((r) => r.position), rows.map((_, i) => i));
  assert.equal(rows[1].entered_load, 225, "the edited top set keeps its typed 225 lb");

  const swapped = await as(async () => (await db.query(
    "select id, scheduled_date::text as d from planned_workouts where id = any($1::uuid[]) order by id",
    [[day, named("swap_day_order")[0].body.args.second_id]])).rows);
  assert.deepEqual(swapped.map((r) => r.d), ["2026-12-12", "2026-12-10"], "the swap traded the two days' dates");

  const tpl = await as(async () => (await db.query(
    "select w.is_template, w.scheduled_date, count(p.id)::int as n from planned_workouts w left join prescriptions p on p.planned_workout_id = w.id where w.id = $1 group by w.id",
    [template])).rows[0]);
  assert.deepEqual(tpl, { is_template: true, scheduled_date: null, n: expected.length });

  const replay = await run(steps[0]);
  assert.equal(replay.status, "accepted");
  assert.equal(replay.replayed, true, "an ambiguous create retried under its mutation id replays from the ledger");
  const reused = await run({ kind: "mutation", body: { ...steps[0].body, name: "swap_day_order", args: { first_id: day, second_id: day } } });
  assert.equal(reused.code, "mutation_id_reused", "one id is one write");

  // A session now points at the day: its structure is locked for good.
  await as(() => db.query("insert into sessions (id, user_id, planned_workout_id, started_at) values ($1, $2, $3, now())",
    ["00000000-0000-4000-8000-000000000499", OWNER, day]));
  const edit = { kind: "mutation", body: { ...named("apply_plan_edit")[0].body, mutation_id: "00000000-0000-4000-8000-000000000799",
    args: { planned_workout_id: day, target_id: rows[2].id, patch: { sets: 5 }, ordered_ids: rows.map((r) => r.id) } } };
  const refused = await run(edit);
  assert.equal(refused.status, "rejected", "a locked day refuses the edit");
  assert.ok(["55000", "23001"].includes(refused.code), refused.code);
  await assert.rejects(run({ kind: "insert", body: steps[1].body.map((r) => ({ ...r, id: r.id.replace("-0000000005", "-0000000008") })) }),
    "and refuses an added exercise");
});

// ---- the queue through the mutation contract (PR #66) ------------------------
// native/fixtures/write-mutations.json (WritePayloadFixtureTests.swift) is the
// same queue as apply_mutation envelopes, built by MutationEnvelopes.swift.
// Writes with no mutation yet (check-ins, symptom episodes) are `direct` steps.

const mutationFixture = async () =>
  JSON.parse(await readFile(join(root, "native/fixtures/write-mutations.json"), "utf8"));

async function asOwner(d, fn) {
  await d.exec(`set app.user_id = '${OWNER}'; set role authenticated;`);
  try {
    return await fn();
  } finally {
    await d.exec("reset role; reset app.user_id;");
  }
}

const send = (d, envelope) =>
  asOwner(d, async () => (await d.query("select apply_mutation($1::jsonb) as r", [JSON.stringify(envelope)])).rows[0].r);

/** What the lifter did, independent of ids: the live sets, the close, notes and skips. */
async function outcome(d) {
  return asOwner(d, async () => ({
    sets: (await d.query(`select exercise_id, set_index, load_kg::float8 as load_kg, reps, entered_load::float8 as entered_load,
        entered_unit, load_entry, rpe::float8 as rpe, duration_seconds from v_live_sets where session_id = $1
        order by exercise_id, set_index`, [SESSION])).rows,
    session: (await d.query("select ended_at is not null as ended, session_rpe::float8 as rpe from sessions where id = $1", [SESSION])).rows,
    notes: (await d.query("select note from set_notes n join sets s on s.id = n.set_id where s.session_id = $1 order by note", [SESSION])).rows,
    skips: (await d.query("select exercise_id, scope, reason from session_skips where session_id = $1 order by exercise_id", [SESSION])).rows,
    prefs: (await d.query(`select exercise_id, bar_kg::float8 as bar_kg, rest_seconds, load_step_kg::float8 as load_step_kg,
        load_unit, load_entry, load_style, updated_at from exercise_prefs order by exercise_id`)).rows,
    bodyweight: (await d.query(`select source, source_id::text, weight_kg::float8 as kg from v_bodyweight
        where user_id = $1 order by measured_at desc`, [OWNER])).rows,
    pains: (await d.query("select id, episode_id, phase, nrs_0_10, captured_at from pain_checks")).rows,
  }));
}

test("every native write with a mutation lands through apply_mutation, with the outcome of the direct path", async () => {
  const f = await mutationFixture();
  const d = await freshDb();
  try {
    const mutations = f.steps.filter((s) => s.kind === "mutation");
    assert.ok(mutations.length >= 10);
    for (const step of f.steps) {
      if (step.kind === "direct") {
        assert.equal(await apply({ name: step.name, args: step.args }, d), true, `${step.name} (direct)`);
        continue;
      }
      const r = await send(d, step.body);
      assert.equal(r.status, "accepted", `${step.body.name}: ${JSON.stringify(r)}`);
      assert.equal(r.mutation_id, step.body.mutation_id);
    }
    // The same envelopes again answer from the ledger: nothing lands twice.
    for (const step of mutations) {
      const r = await send(d, step.body);
      assert.equal(r.status, "accepted");
      assert.equal(r.replayed, true, `${step.body.name} replays from the ledger`);
    }
    const names = await asOwner(d, async () => (await d.query(`select (select name from sessions where id = $1) as workout,
        name as run, source_name from v_live_activities where id = $2`, [SESSION, RUN])).rows[0]);
    assert.deepEqual(names, { workout: "Heavy day", run: "Morning Run", source_name: "Morning Run" }, "the later rename stands after a replay");
    // The direct-path run of the same queue (the tests above) and this one agree.
    assert.deepEqual(await outcome(d), await outcome(db));
    const ledger = await asOwner(d, async () => (await d.query(
      "select count(*)::int as n from client_mutations where client ->> 'platform' = 'ios'")).rows[0].n);
    assert.equal(ledger, mutations.length, "every mutation is in the ledger as the iPhone's");
  } finally {
    await d.close();
  }
});

test("a correction's void waits for its replacement (parent_missing), and one id is one write", async () => {
  const f = await mutationFixture();
  const d = await freshDb();
  try {
    const steps = f.steps.filter((s) => s.kind === "mutation");
    const voidStep = steps.find((s) => s.body.name === "void_set" && s.body.args.replacement_set_id);
    assert.ok(voidStep, "the fixture has a correction");
    const replacement = steps.find((s) => s.body.name === "log_set" && s.body.args.id === voidStep.body.args.replacement_set_id);
    for (const s of steps.slice(0, steps.indexOf(replacement))) assert.equal((await send(d, s.body)).status, "accepted");
    const early = await send(d, voidStep.body);
    assert.equal(early.status, "retry");
    assert.equal(early.code, "parent_missing", "the void is refused, not ledgered, while its replacement is missing");
    assert.equal((await send(d, replacement.body)).status, "accepted");
    const late = await send(d, voidStep.body);
    assert.equal(late.status, "accepted", "the same envelope lands once the replacement is there");
    assert.equal(late.replayed, false, "a retry was never cached");

    const reused = await send(d, { ...replacement.body, name: "set_set_note",
      args: { set_id: replacement.body.args.id, note: "x", updated_at: "2026-12-06T10:00:00.000Z" } });
    assert.equal(reused.status, "rejected");
    assert.equal(reused.code, "mutation_id_reused", "Retry must rotate the id (MutationLog.requeue)");
  } finally {
    await d.close();
  }
});

// M5 (docs/superpowers/plans/2026-12-07-m5-grant-revoke-and-legacy-drain.md):
// with INSERT/UPDATE/DELETE revoked from authenticated on every public table,
// everything the iPhone queues for a session still lands. The check-in and
// symptom-episode writes have no mutation yet and are refused: they are the
// native half of M5 step 1.
test("M5: with every public table's writes revoked, the session queue still lands through apply_mutation", async () => {
  const f = await mutationFixture();
  const d = await freshDb();
  try {
    await d.exec(`do $$ declare t regclass; begin
      for t in select c.oid::regclass from pg_class c
        where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p') loop
        execute format('revoke insert, update, delete on %s from authenticated', t);
      end loop;
    end $$;`);
    const open = await d.query(`select coalesce(array_agg(c.relname::text order by c.relname), '{}') as open from pg_class c
      where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
        and (has_table_privilege('authenticated', c.oid, 'insert') or has_table_privilege('authenticated', c.oid, 'update')
          or has_table_privilege('authenticated', c.oid, 'delete'))`);
    assert.deepEqual(open.rows[0].open, [], "every direct door is shut");
    const refused = [];
    for (const step of f.steps) {
      if (step.kind === "direct") {
        await assert.rejects(apply({ name: step.name, args: step.args }, d), (e) => e.code === "42501", `${step.name} is a direct write`);
        refused.push(step.name);
        continue;
      }
      const r = await send(d, step.body);
      if (step.body.name === "record_pain_check") {
        assert.equal(r.code, "parent_missing", "it waits for the injury, whose own write is still a direct one");
        continue;
      }
      assert.equal(r.status, "accepted", `${step.body.name} under M5: ${JSON.stringify(r)}`);
    }
    assert.deepEqual([...new Set(refused)].sort(), ["close_symptom_episode", "insert_checkin", "insert_symptom_episode"],
      "only the writes with no mutation yet need the direct grants");
    const o = await outcome(d);
    assert.equal(o.session[0].ended, true);
    assert.ok(o.sets.length >= 5);
  } finally {
    await d.close();
  }
});

// A running coach's plan (ST-53): native/fixtures/running-plan-mutations.json is
// what the iPhone and Mac send; PostgRESTRunningPlanReadsTests.swift holds the
// app to it.
test("the running plan's writes are exactly what the server takes", async () => {
  const { mutations } = JSON.parse(await readFile(join(root, "native/fixtures/running-plan-mutations.json"), "utf8"));
  const [imported, corrected, confirmed, withdrawn, again, dismissed] = mutations;
  const land = async (m) => {
    const r = await send(db, m);
    assert.equal(r.status, "accepted", `${m.name}: ${JSON.stringify(r)}`);
    assert.notEqual(r.data.created, false, m.name);
    return r;
  };
  const inForce = () => asOwner(db, async () =>
    (await db.query("select title, source_labels from v_external_plan_sessions order by planned_on, position")).rows);

  await land(imported);
  await land(corrected);
  // As the app finds the waiting draft: the newest revision, when nobody decided it.
  const newest = await asOwner(db, async () =>
    (await db.query("select id, unreadable, confirmed_at, dismissed_at from external_plans order by revision desc limit 1")).rows[0]);
  assert.deepEqual(newest, { id: corrected.args.id, unreadable: corrected.args.unreadable, confirmed_at: null, dismissed_at: null });
  assert.deepEqual(await inForce(), [], "nothing is live before the athlete confirms");
  const asked = await asOwner(db, async () => (await db.query(
    "select guardrail_today($1::uuid)::text as today, external_plan_warnings($2::uuid) as warnings", [OWNER, corrected.args.id])).rows[0]);
  assert.match(asked.today, /^\d{4}-\d{2}-\d{2}$/);
  assert.ok(asked.warnings.every((w) => typeof w.reason === "string"));

  await land(confirmed);
  assert.deepEqual(await inForce(), [{ title: "Hill repeats", source_labels: ["key"] }, { title: "Long run", source_labels: [] }]);
  assert.equal((await send(db, confirmed)).replayed, true, "a retry reads the first answer");
  await land(withdrawn);
  assert.deepEqual(await inForce(), []);

  // A refusal is remembered under its id, so the app asks again under the next one.
  const waiting = { ...again, mutation_id: "00000000-0000-4000-8000-000000000920", args: { ...again.args, id: "00000000-0000-4000-8000-000000000904" } };
  await land(again);
  const refused = await send(db, waiting);
  assert.deepEqual([refused.status, refused.code, refused.message, refused.replayed],
    ["rejected", "external_plan_refused", "a draft plan is already waiting for the athlete", false]);
  await land(dismissed);
  assert.deepEqual([(await send(db, waiting)).status, (await send(db, waiting)).replayed], ["rejected", true]);
  await land({ ...waiting, mutation_id: "00000000-0000-4000-8000-000000000921" });
});
