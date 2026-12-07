// Candidate (A), CI-runnable half: the Sync Streams SQL evaluated in PGlite
// AS THE REPLICATION ROLE WOULD (superuser, no RLS), compared to what RLS lets
// each user SELECT. This is the test that guards the second boundary without a
// running PowerSync service. The real service is exercised by
// test/a-powersync-live.test.mjs when Docker and a logical-replication Postgres
// are available.
import { test, before } from "node:test";
import assert from "node:assert/strict";
import { bootPglite } from "../lib/boot.mjs";
import { fixtureSql, mutationWaves, A, B, C, NEVER_SYNC } from "../lib/fixtures.mjs";
import { pgliteAdapter, rlsReference, streamEvaluate, loadStreams, diff } from "../lib/parity.mjs";
import { SYNCED } from "../lib/manifest.mjs";

let db, a, streams;
before(async () => {
  db = await bootPglite({ spike: ["00_realtime_shim.sql", "10_mutations.sql"] });
  await db.exec(fixtureSql());
  a = pgliteAdapter(db);
  streams = await loadStreams();
});

const tablesOf = (s) => (s.queries ?? [s.query]).map((q) => /\bFROM\s+(\w+)/i.exec(q)[1]);

test("streams name exactly the manifest's tables and no never-sync table", () => {
  const named = Object.values(streams).flatMap(tablesOf).sort();
  assert.deepEqual([...new Set(named)], Object.keys(SYNCED).sort());
  for (const t of named) assert.ok(!NEVER_SYNC.includes(t), t);
  // subqueries may READ a never-sync table (exercise_owners) but never ship it
  for (const s of Object.values(streams))
    for (const q of s.queries ?? [s.query]) assert.ok(!/^\s*SELECT[^]*FROM\s+(coach_usage|mcp_tokens|integration_credentials|push_config|rest_alerts)\b/i.test(q), q);
});

test("every per-user query is scoped by auth.user_id()", () => {
  for (const [name, s] of Object.entries(streams))
    for (const q of s.queries ?? [s.query]) {
      const global = ["library", "app_config"].includes(name);
      assert.equal(q.includes("auth.user_id()"), !global, `${name}: ${q}`);
    }
});

test("parity with RLS for A, B and C (initial)", async () => {
  for (const u of [A, B, C]) assert.deepEqual(diff(await rlsReference(a, u), await streamEvaluate(a, u, streams)), [], u);
});

test("parity with RLS after deletes, discards, ownership moves, library edits", async () => {
  for (const w of mutationWaves()) await db.exec(w);
  for (const u of [A, B, C]) assert.deepEqual(diff(await rlsReference(a, u), await streamEvaluate(a, u, streams)), [], u);
});

test("the parity test FAILS when a stream filter is deliberately broken", async () => {
  const broken = structuredClone(streams);
  broken.my_training.queries[1] = "SELECT * FROM sets";                     // dropped owner filter
  assert.ok(diff(await rlsReference(a, A), await streamEvaluate(a, A, broken)).some((d) => d.startsWith("extra sets")));
  const broken2 = structuredClone(streams);
  broken2.my_custom_exercises.query = "SELECT * FROM exercises WHERE source = 'custom'"; // everyone's custom rows
  assert.ok(diff(await rlsReference(a, A), await streamEvaluate(a, A, broken2)).some((d) => d.startsWith("extra exercises")));
  const broken3 = structuredClone(streams);
  broken3.my_prefs.queries[3] = "SELECT * FROM coach_observations WHERE user_id = auth.user_id()"; // evidence ships
  assert.ok(diff(await rlsReference(a, A), await streamEvaluate(a, A, broken3)).some((d) => d.startsWith("differs coach_observations")));
});
