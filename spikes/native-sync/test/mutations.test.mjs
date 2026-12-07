// S3 / S5 server part: the mutation entry point, the ledger, and the property
// the overlay depends on (ledger row and data arrive together), against (B).
import { test, before } from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { bootPglite } from "../lib/boot.mjs";
import { fixtureSql, A, B, ids } from "../lib/fixtures.mjs";
import { pgliteAdapter, pullAll } from "../lib/parity.mjs";

let db, a, dev;
before(async () => {
  db = await bootPglite({ spike: ["00_realtime_shim.sql", "10_mutations.sql", "20_changelog.sql"] });
  await db.exec(fixtureSql());
  a = pgliteAdapter(db);
  dev = await pullAll(a, A);
});

const apply = (uid, env) => a.withUser(uid, async (q) => (await q(`select mutations.apply($1::jsonb) as r`, [JSON.stringify(env)]))[0].r);
const logSet = (over = {}) => ({
  mutation_id: randomUUID(), name: "log_set", version: 1,
  args: { id: randomUUID(), session_id: ids(A).session, exercise_id: "Barbell_Squat", set_index: 7, load_kg: 102.5, reps: 3, ...over },
});
const sync = async () => { dev = await pullAll(a, A, { state: dev.state, cursor: dev.cursor }); return dev; };

test("app_mutator is NOLOGIN, not BYPASSRLS, owns no table; the definer lives outside public", async () => {
  const [r] = await a.query(`select rolcanlogin, rolbypassrls, rolsuper from pg_roles where rolname = 'app_mutator'`);
  assert.deepEqual(r, { rolcanlogin: false, rolbypassrls: false, rolsuper: false });
  const owned = await a.query(`select relname from pg_class where relowner = 'app_mutator'::regrole`);
  assert.deepEqual(owned, []);
  const definers = await a.query(`select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prosecdef and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))`);
  assert.deepEqual(definers, [], "public definer allowlist stays empty");
  const [w] = await a.query(`select has_table_privilege('authenticated', 'client_mutations', 'insert') as ins`);
  assert.equal(w.ins, false, "clients cannot forge ledger rows");
});

test("log_set: accepted, and the ledger row arrives in the SAME pull page as the set", async () => {
  const env = logSet();
  assert.deepEqual(await apply(A, env), { status: "accepted" });
  const pages = [];
  dev = await pullAll(a, A, { state: dev.state, cursor: dev.cursor, onPage: (r) => pages.push(r.changes) });
  const page = pages.find((p) => p.some((c) => c.t === "client_mutations"));
  assert.ok(page.some((c) => c.t === "sets" && c.k === env.args.id), "set and its ledger row in one page");
  assert.equal(dev.state.get(`client_mutations\u0000${A}|${env.mutation_id}`).result, "accepted");
});

test("replay is a duplicate and writes nothing", async () => {
  const env = logSet();
  await apply(A, env);
  const [{ n: before }] = await a.query(`select count(*)::int n from sets`);
  assert.equal((await apply(A, env)).status, "duplicate");
  const [{ n: after }] = await a.query(`select count(*)::int n from sets`);
  assert.equal(after, before);
});

test("23514 load mismatch: rejected, ledger says so, nothing else written; the device learns it from sync", async () => {
  const env = logSet({ load_kg: 100, entered_load: 100, entered_unit: "lb", load_entry: "total" });
  const r = await apply(A, env);
  assert.equal(r.status, "rejected");
  assert.equal(r.code, "23514");
  await sync();
  assert.ok(!dev.state.has(`sets\u0000${env.args.id}`));
  assert.equal(dev.state.get(`client_mutations\u0000${A}|${env.mutation_id}`).result, "rejected",
    "a device that lost the HTTP response still learns 'rejected'");
  assert.equal((await apply(A, env)).status, "rejected", "replay of a rejection stays rejected");
});

test("RLS still refuses a cross-user write inside a mutation", async () => {
  const env = logSet({ user_id: B });
  const r = await apply(A, env);
  assert.equal(r.status, "rejected");
  assert.equal(r.code, "42501");
  const [{ n }] = await a.query(`select count(*)::int n from sets where id = $1`, [env.args.id]);
  assert.equal(n, 0);
});

test("correct_set: one transaction (void + replacement with lineage); a second correction is already_corrected", async () => {
  const orig = logSet();
  await apply(A, orig);
  const c1 = { mutation_id: randomUUID(), name: "correct_set", version: 1,
    args: { id: randomUUID(), target_set_id: orig.args.id, load_kg: 105, reps: 3 } };
  assert.equal((await apply(A, c1)).status, "accepted");
  const [row] = await a.query(`select set_index, replaces_set_id from sets where id = $1`, [c1.args.id]);
  assert.deepEqual(row, { set_index: 7, replaces_set_id: orig.args.id }, "same set_index, lineage recorded");
  const c2 = { mutation_id: randomUUID(), name: "correct_set", version: 1,
    args: { id: randomUUID(), target_set_id: orig.args.id, load_kg: 110, reps: 3 } };
  assert.deepEqual(await apply(A, c2), { status: "rejected", code: "already_corrected" });
  const [{ n }] = await a.query(`select count(*)::int n from sets where replaces_set_id = $1`, [orig.args.id]);
  assert.equal(n, 1, "never two live replacements");
});

test("S5 server half: with a dead item in the ledger, an MCP plan edit still reaches the device", async () => {
  // dead head item (rejected) already in the ledger from the 23514 test; add another
  await apply(A, logSet({ load_kg: 50, entered_load: 50, entered_unit: "lb", load_entry: "total" }));
  // the MCP server's whole-day replacement, as the service role, on a day no session references
  await db.exec(`insert into planned_workouts (id, user_id, program_id, day_index, label, scheduled_date)
                 values ('00000044-0000-4000-8000-0000000000a1', '${A}', '${ids(A).program}', 5, 'Day F', current_date + 7)`);
  await sync();
  await db.exec(`begin; set local role service_role; select replace_planned_workout_prescriptions('${A}', '00000044-0000-4000-8000-0000000000a1',
    '[{"exercise_id":"Barbell_Squat","position":0,"sets":5,"reps_min":3,"reps_max":3,"load_kg":120,"set_type":"working","tracking":"reps"}]'::jsonb); commit;`);
  const t0 = performance.now();
  await sync();
  const ms = performance.now() - t0;
  const rx = [...dev.state.values()].filter((r) => r.planned_workout_id === "00000044-0000-4000-8000-0000000000a1");
  assert.equal(rx.length, 1);
  assert.equal(Number(rx[0].load_kg), 120);
  assert.ok(ms < 5000, `pull took ${ms} ms`);
});
