// Sends what the Mac's planning desk sends (native/fixtures/mac-plan-edits.json,
// made and drift-checked by PlanReplayFixtureTests.swift) through the whole
// migration chain in PGlite, as the signed-in lifter, the way PostgREST does:
// named mutations through apply_mutation, and the three direct writes (the bulk
// prescription insert, and the guarded update that decides a draft). Then the
// plan must be, row for row, what the desk shows, and every write that should
// be refused is: a locked day, a day or draft that changed since, another user.
//
//   npm --prefix scripts ci && node --test scripts/mac-plan-replay.test.mjs

import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { bootChain, root } from "./lib/pglite-chain.mjs";

const OWNER = "00000000-0000-4000-8000-0000000000a1";
const OTHER = "00000000-0000-4000-8000-0000000000a2";
const ROW = ["id", "planned_workout_id", "exercise_id", "position", "sets", "reps_min", "reps_max", "rest_seconds", "notes", "load_kg", "load_pct_tm",
  "superset_group", "load_entry", "set_type", "section", "tracking", "entered_load", "entered_unit", "role", "target_rpe"];

let db;
let fixture;

async function seedDay(day, isTemplate = false) {
  await db.query(`insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date, notes, plan_note, is_template)
    values ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
  [day.id, OWNER, day.programId, day.dayIndex, day.label, day.scheduledDate ?? null, day.notes ?? null, day.planNote ?? null, isTemplate]);
  for (const r of day.rows) {
    await db.query(`insert into prescriptions (user_id, ${ROW.join(", ")}) values ($1, ${ROW.map((_, i) => `$${i + 2}`).join(", ")})`,
      [OWNER, ...ROW.map((c) => r[c] ?? null)]);
  }
  if (day.isLocked) await db.query("insert into sessions (id, user_id, planned_workout_id, started_at) values (gen_random_uuid(), $1, $2, now())", [OWNER, day.id]);
}

before(async () => {
  fixture = JSON.parse(await readFile(join(root, "native/fixtures/mac-plan-edits.json"), "utf8"));
  ({ db } = await bootChain({ platformTableGrants: true }));
  const { seed } = fixture;
  await db.query("insert into auth.users (id, email) values ($1, 'mac@example.test'), ($2, 'other@example.test')", [OWNER, OTHER]);
  await db.exec(`insert into exercises (id, name, primary_muscles) values ('Barbell_Squat', 'Barbell Squat', array['quadriceps']),
    ('Dumbbell_Row', 'Dumbbell Row', array['lats']), ('Pullups', 'Pullups', array['lats']), ('Face_Pull', 'Face Pull', array['shoulders']),
    ('Plank', 'Plank', array['abdominals'])`);
  await db.query("insert into programs (id, user_id, name, confirmed_at) values ($1, $2, 'P', now())", [seed.program, OWNER]);
  for (const d of seed.days) await seedDay(d);
  for (const t of seed.templates) await seedDay(t, true);
  for (const p of seed.drafts) {
    await db.query("insert into programs (id, user_id, name) values ($1, $2, 'Draft')", [p.id, OWNER]);
    for (const d of p.days) await seedDay(d);
    // The desk read them at 0; seeding is not a coach's change.
    await db.query("update programs set revision = 0 where id = $1", [p.id]);
  }
});

after(async () => { await db?.close(); });

/** One write as `user`. Answers {status, code, message, replayed}. */
async function send(m, user = OWNER) {
  await db.exec(`set app.user_id = '${user}'; set role authenticated;`);
  try {
    if (m.body) return (await db.query("select apply_mutation($1::jsonb) as r", [JSON.stringify(m.body.p_envelope)])).rows[0].r;
    if (m.insert) {
      const cols = Object.keys(m.insert[0]);
      assert.deepEqual([...cols].sort(), [...ROW].sort(), "a bulk insert names every column");
      const list = cols.map((c) => `"${c}"`).join(", ");
      await db.query(`insert into prescriptions (${list}) select ${list} from json_populate_recordset(null::prescriptions, $1::json) on conflict (id) do nothing`,
        [JSON.stringify(m.insert)]);
      return { status: "accepted" };
    }
    const [column, d] = m.confirm ? ["confirmed_at", m.confirm] : ["discarded_at", m.discard];
    const r = await db.query(`update programs set ${column} = now() where id = $1 and confirmed_at is null and discarded_at is null
      and ($2::int is null or revision = $2) returning id`, [d.draft, d.revision ?? null]);
    return { status: r.rows.length === 1 ? "accepted" : "nothing" };
  } catch (e) {
    return { status: "rejected", code: e.code, message: e.message };
  } finally {
    await db.exec("reset role; reset app.user_id;");
  }
}

/** The plan as the desk reads it, days by date. */
async function plan() {
  const days = await db.query(`select w.id, w.program_id as "programId", w.day_index as "dayIndex", w.label, w.scheduled_date::text as "scheduledDate", w.notes,
      w.plan_note as "planNote" from v_plan_workouts w join programs p on p.id = w.program_id where w.user_id = $1 and p.confirmed_at is not null
      order by w.scheduled_date, w.day_index, w.id`, [OWNER]);
  const numbers = ["load_kg", "load_pct_tm", "entered_load", "target_rpe"];
  const rows = await db.query(`select ${ROW.map((c) => numbers.includes(c) ? `${c}::float8` : c).join(", ")}, resolved_load_kg::float8
    from v_resolved_prescriptions where user_id = $1 order by position, id`, [OWNER]);
  return days.rows.map((d) => ({ ...d, rows: rows.rows.filter((r) => r.planned_workout_id === d.id) }));
}

const tidy = (o) => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== null && v !== undefined));
const shape = (days) => days.map((d) => {
  const { isLocked: _l, isDone: _d, rows, ...day } = d;
  return { ...tidy(day), rows: rows.map(({ exercise_name: _n, ...r }) => tidy(r)) };
});

test("everything the desk does is taken, in order", async () => {
  assert.ok(fixture.steps.length >= 25);
  for (const step of fixture.steps) {
    const r = await send(step);
    assert.equal(r.status, "accepted", `${step.what}: ${JSON.stringify(r)}`);
  }
});

test("afterwards the plan is, row for row, what the desk shows", async () => {
  assert.deepEqual(shape(await plan()), shape(fixture.after));
});

test("the same requests sent again change nothing", async () => {
  const was = await plan();
  for (const step of fixture.steps.filter((s) => s.body)) {
    const r = await send(step);
    assert.deepEqual([r.status, r.replayed], ["accepted", true], step.what);
  }
  // The lift that was added and kept is still there once.
  for (const step of fixture.steps.filter((s) => s.insert)) assert.equal((await send(step)).status, "accepted");
  for (const step of fixture.steps.filter((s) => s.confirm || s.discard)) assert.equal((await send(step)).status, "nothing", step.what);
  assert.deepEqual(await plan(), was);
});

test("a day a session points at refuses every kind of change", async () => {
  const was = await plan();
  for (const m of fixture.refused.locked) {
    const r = await send(m);
    assert.equal(r.status, "rejected", m.what);
    // The two lock answers `PlanEditError.from` puts into words.
    assert.ok(r.code === "23001" || (r.code === "55000" && /session/i.test(r.message)), `${m.what}: ${JSON.stringify(r)}`);
  }
  assert.deepEqual(await plan(), was);
});

test("a day read before it changed is refused, and says it is the order", async () => {
  const was = await plan();
  for (const m of fixture.refused.staleDay) {
    const r = await send(m);
    assert.deepEqual([r.status, r.code], ["rejected", "22023"]);
    assert.match(r.message, /order/);
  }
  assert.deepEqual(await plan(), was);
});

test("a draft the coach changed since it was read is not confirmed", async () => {
  const [m] = fixture.refused.staleDraft;
  await db.query("update programs set discarded_at = null where id = $1", [m.confirm.draft]);
  // Any change to its rows moves the revision on.
  await db.query("update prescriptions set sets = 5 where planned_workout_id in (select id from planned_workouts where program_id = $1)", [m.confirm.draft]);
  await db.query("update programs set revision = revision + 1 where id = $1", [m.confirm.draft]);
  assert.equal((await send(m)).status, "nothing");
  const p = await db.query("select confirmed_at from programs where id = $1", [m.confirm.draft]);
  assert.equal(p.rows[0].confirmed_at, null);
});

test("another account can change none of it", async () => {
  const was = await plan();
  for (const m of fixture.refused.otherUser) {
    const r = await send(m, OTHER);
    assert.notEqual(r.status, "accepted", m.what);
    if (m.body) assert.equal(r.code, "42501", `${m.what}: ${JSON.stringify(r)}`);
  }
  assert.deepEqual(await plan(), was);
});
