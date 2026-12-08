// Native sync pull (ST-136): parity with RLS, tombstones, resumable paging,
// pings and retention on PGlite over the whole migration chain, and the
// watermark under REAL concurrent writers on a throwaway Postgres 16 cluster.
// Ported from the spike (tag archive/spike/native-sync-server,
// spikes/native-sync/test/b-pull.test.mjs and concurrency.pg.test.mjs).
//
//   npm --prefix scripts ci && node scripts/build-exercise-seed.mjs
//   node --test scripts/sync-pull.test.mjs
//
// The concurrency tests need Postgres server binaries (initdb, pg_ctl). They
// look in PATH and /usr/lib/postgresql/*/bin (GitHub's ubuntu runners ship
// them), or use SYNC_PG_URL. Without either they skip locally and FAIL under
// CI=true, so CI cannot go green without having run them.
import { test, before, after, describe } from "node:test";
import assert from "node:assert/strict";
import { readFile, readdir, mkdtemp, rm, chmod } from "node:fs/promises";
import { existsSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";
import { bootChain, root } from "./lib/pglite-chain.mjs";
import {
  SYNCED, NEVER_SYNC, keyExpr, pgliteAdapter, pgAdapter, rlsReference, pullAll, diff, has, get,
  fixtureSql, mutationWaves, A, B, C, ids, customOf, REALTIME_SHIM,
} from "./lib/sync-harness.mjs";

async function seedSql() {
  const out = [];
  for (const s of ["exercises.generated.sql", "exercises.curated.sql"])
    out.push(await readFile(join(root, "supabase", "seed", s), "utf8"));
  return out;
}

describe("sync.pull on PGlite", () => {
  let db, a;
  const synced = {};

  before(async () => {
    ({ db } = await bootChain({ platformTableGrants: true }));
    for (const s of await seedSql()) await db.exec(s);
    await db.exec(REALTIME_SHIM);
    await db.exec(fixtureSql());
    a = pgliteAdapter(db);
  });
  after(async () => {
    await db?.close();
  });

  test("the registry equals the manifest, and every public table is classified once", async () => {
    const reg = await a.query(`select tbl, stream, pk_cols, exclude, row_filter from sync.tables order by tbl`);
    assert.deepEqual(reg.map((r) => r.tbl), Object.keys(SYNCED).sort(), "sync.tables == SYNCED");
    for (const r of reg) {
      const m = SYNCED[r.tbl];
      assert.equal(r.stream, m.stream, `${r.tbl} stream`);
      assert.deepEqual(r.pk_cols, m.pk, `${r.tbl} key`);
      assert.deepEqual(r.exclude, m.exclude ?? [], `${r.tbl} excluded columns`);
      assert.equal(r.row_filter.replaceAll("t.", ""), m.filter ?? "true", `${r.tbl} stream predicate`);
    }
    const never = (await a.query(`select tbl from sync.never_sync order by 1`)).map((r) => r.tbl);
    assert.deepEqual(never, [...NEVER_SYNC].sort(), "sync.never_sync == NEVER_SYNC");
    const all = (await a.query(`select relname from pg_class where relnamespace = 'public'::regnamespace and relkind in ('r','p') order by 1`)).map((r) => r.relname);
    assert.deepEqual(all.filter((t) => !SYNCED[t] && !NEVER_SYNC.includes(t)), [], "a new table needs a sync decision");
    assert.deepEqual(Object.keys(SYNCED).filter((t) => NEVER_SYNC.includes(t)), [], "never both");
  });

  test("the fixtures put rows of A in every synced table", async () => {
    for (const t of Object.keys(SYNCED)) {
      const where = SYNCED[t].global || t === "exercises" ? "true" : `user_id = '${A}'`;
      const [{ n }] = await a.query(`select count(*)::int n from public.${t} where ${where}`);
      assert.ok(n > 0, `${t} has no fixture row, so parity says nothing about it`);
    }
  });

  test("initial sync: each user's pull equals what RLS lets them SELECT", async () => {
    for (const u of [A, B, C]) {
      const ref = await rlsReference(a, u);
      const got = await pullAll(a, u, { pageSize: 40 });
      assert.deepEqual(diff(ref, got.state), [], `user ${u}`);
      synced[u] = got;
    }
    const s = synced[A].state;
    assert.ok(has(s, "sessions", ids(A).sessionDiscarded), "discarded session is delivered (soft delete)");
    assert.ok(has(s, "programs", ids(A).programDiscarded), "discarded program is delivered");
    assert.ok(has(s, "set_voids", ids(A).set2), "void delivered");
    assert.ok(has(s, "exercises", customOf(A)), "own custom exercise delivered");
    assert.ok(!has(s, "exercises", customOf(C)), "C's custom exercise is invisible to A");
    assert.ok(!has(s, "activities", ids(A).actDiscarded), "discarded activity is outside the stream");
    assert.ok(has(s, "activity_laps", JSON.stringify([ids(A).act, "0"]).replace(",", ", ")), "composite key, JSON array of text");
    assert.equal(get(s, "coach_observations", ids(A).obs).evidence, undefined, "evidence never ships");
    for (const [k] of s) assert.ok(!NEVER_SYNC.includes(k.split("\u0000")[0]), `never-sync table delivered: ${k}`);
    for (const [k, r] of s) if (r.user_id) assert.equal(r.user_id, A, `foreign row ${k}`);
  });

  test("incremental: hard deletes, discards, ownership moves and library edits propagate", async () => {
    for (const w of mutationWaves()) await db.exec(w);
    for (const u of [A, B, C]) {
      const ref = await rlsReference(a, u);
      const got = await pullAll(a, u, { state: synced[u].state, cursor: synced[u].cursor });
      assert.deepEqual(diff(ref, got.state), [], `user ${u}`);
      assert.ok(got.rows < 200, `incremental, not a full resend (${got.rows} rows)`);
      synced[u] = got;
    }
    const sa = synced[A].state, sc = synced[C].state;
    assert.ok(!has(sa, "bodyweight_log", ids(A).bw2), "hard-deleted bodyweight gone");
    assert.ok(!has(sa, "planned_workouts", ids(A).template), "hard-deleted template gone");
    assert.ok(!has(sa, "prescriptions", ids(A).rxTemplate), "cascaded prescription gone");
    assert.ok(!has(sa, "activities", ids(A).act), "discarded activity gone");
    assert.ok(has(sa, "exercises", customOf(C)) && !has(sc, "exercises", customOf(C)), "ownership move moved the row");
    assert.equal(get(sa, "exercises", "Barbell_Squat").name, "Barbell Back Squat", "global edit reached A");
    assert.equal(get(synced[B].state, "exercises", "Barbell_Squat").name, "Barbell Back Squat", "and B");
    assert.ok(get(sa, "phase_transitions", ids(A).transition).dismissed_at, "a dismissed proposal arrives dismissed");
  });

  test("a pull with nothing new returns nothing and keeps the watermark", async () => {
    const got = await pullAll(a, A, { state: synced[A].state, cursor: synced[A].cursor });
    assert.equal(got.rows, 0);
    assert.equal(got.pages, 1);
  });

  test("a no-op update records nothing; a real one records exactly that row", async () => {
    const [{ n: before }] = await a.query(`select count(*)::int n from sync.changes where txid >= $1::xid8`, [synced[A].cursor.w]);
    await db.exec(`update bodyweight_log set weight_kg = weight_kg where user_id = '${A}'`);
    const [{ n: after }] = await a.query(`select count(*)::int n from sync.changes where txid >= $1::xid8`, [synced[A].cursor.w]);
    assert.equal(after, before, "byte-identical update is not a change");
    await db.exec(`update bodyweight_log set weight_kg = 81 where id = '${ids(A).bw}'`);
    const got = await pullAll(a, A, { state: synced[A].state, cursor: synced[A].cursor });
    assert.deepEqual(got.rows, 1);
    synced[A] = got;
  });

  test("resumable paging: a round interrupted after any page resumes to parity", async () => {
    const full = await pullAll(a, B, { pageSize: 15 });
    assert.ok(full.pages > 3, `expected several pages, got ${full.pages}`);
    for (let stopAfter = 1; stopAfter < full.pages; stopAfter += 2) {
      let n = 0, saved;
      const state = new Map();
      await assert.rejects(pullAll(a, B, {
        state, pageSize: 15,
        onPage: (res) => { saved = res.cursor; if (++n === stopAfter) throw new Error("killed"); },
      }), /killed/);
      // a write lands while the device is dead
      await db.exec(`update bodyweight_log set weight_kg = weight_kg + 0.1 where id = '${ids(B).bw}'`);
      const resumed = await pullAll(a, B, { state, cursor: saved, pageSize: 15 });
      const again = await pullAll(a, B, { state: resumed.state, cursor: resumed.cursor, pageSize: 15 });
      assert.deepEqual(diff(await rlsReference(a, B), again.state), [], `stopped after page ${stopAfter}`);
    }
  });

  test("a small transaction is never split across pages (ledger row and data together)", async () => {
    const before = synced[A];
    await db.exec(`begin;
      update bodyweight_log set weight_kg = 82 where id = '${ids(A).bw}';
      update checkins set note = 'x' where id = '${ids(A).checkin}';
      update coach_observations set outcome = 'y' where id = '${ids(A).obs}';
      update exercise_notes set note = 'z' where user_id = '${A}';
      update user_config set tz = 'UTC' where user_id = '${A}';
    commit;`);
    const pages = [];
    const got = await pullAll(a, A, { state: before.state, cursor: before.cursor, pageSize: 2, onPage: (r) => pages.push(r.changes.length) });
    assert.equal(pages[0], 5, `whole transaction in the first page, got ${JSON.stringify(pages)}`);
    synced[A] = got;
  });

  test("streams: a pull limited to some streams returns only their tables", async () => {
    const got = await pullAll(a, A, { streams: ["my_config", "my_plan"] });
    const tables = new Set([...got.state.keys()].map((k) => k.split("\u0000")[0]));
    for (const t of tables) assert.ok(["my_config", "my_plan"].includes(SYNCED[t].stream), `${t} leaked into a filtered pull`);
    assert.ok(tables.has("user_config") && tables.has("planned_workouts"));
    await assert.rejects(pullAll(a, A, { streams: ["nope"] }), /unknown stream/);
  });

  test("the pull runs in a read-only transaction (a replica or GET can serve it)", async () => {
    const res = await db.transaction(async (tx) => {
      await tx.exec(`set transaction read only; set local role authenticated`);
      await tx.query(`select set_config('app.user_id', $1, true)`, [A]);
      return (await tx.query(`select public.sync_pull('{}'::jsonb, 10) p`)).rows[0].p;
    });
    assert.equal(res.changes.length >= 10, true);
  });

  test("anonymous and malformed calls are refused", async () => {
    await assert.rejects(a.withUser("", async (q) => q(`select public.sync_pull('{}')`)), /signed-in|28000/);
    await assert.rejects(a.withUser(A, async (q) => q(`select public.sync_pull('{"w":"garbage"}')`)), /malformed cursor/);
    await assert.rejects(a.withUser(A, async (q) => q(`select public.sync_pull('[]')`)), /JSON object/);
    const [{ anon, authed }] = await a.query(`select has_function_privilege('anon', 'public.sync_pull(jsonb,integer,text[])', 'execute') anon,
                                                     has_function_privilege('authenticated', 'public.sync_pull(jsonb,integer,text[])', 'execute') authed`);
    assert.deepEqual([anon, authed], [false, true]);
  });

  test("the change log is readable only as one's own entries and never writable by a client", async () => {
    const mine = await a.withUser(A, (q) => q(`select distinct user_id::text u from sync.changes order by 1`));
    assert.deepEqual(mine.map((r) => r.u).sort(), ["00000000-0000-0000-0000-000000000000", A].sort());
    await assert.rejects(a.withUser(A, (q) => q(`insert into sync.changes (user_id, tbl, pk, txid, seq) values ('${A}', 'sets', 'x', '1', 1)`)), /permission denied/);
    await assert.rejects(a.withUser(A, (q) => q(`select sync.prune()`)), /permission denied/);
    await assert.rejects(a.withUser(A, (q) => q(`select sync.record('sets', array['${A}'::uuid], array['x'])`)), /permission denied/);
    await assert.rejects(a.withUser(A, (q) => q(`select sync.ping('${B}')`)), /permission denied/);
  });

  test("cross-user isolation does not depend on routing: a mis-routed entry is a tombstone", async () => {
    const before = synced[A];
    // Simulate a routing bug: B's set announced to A.
    await db.exec(`insert into sync.changes (user_id, tbl, pk, txid, seq)
                   values ('${A}', 'sets', '${ids(B).set1}', pg_current_xact_id(), nextval('sync.change_seq'))`);
    let seen;
    const got = await pullAll(a, A, {
      state: before.state, cursor: before.cursor,
      onPage: (r) => { seen ??= r.changes.find((c) => c.k === ids(B).set1); },
    });
    assert.ok(seen, "the mis-routed entry was delivered");
    assert.equal(seen.r, null, "but RLS turned it into a tombstone: no row data leaks");
    synced[A] = got;
  });

  test("the parity test FAILS when a filter is deliberately broken", async () => {
    // 1. stream predicate broken: discarded activities would ship
    const fixed = `t.discarded_at is null and t.duplicate_of is null`;
    await db.exec(`update sync.tables set fetch_sql = replace(fetch_sql, '(${fixed})', '(true)') where tbl = 'activities';
                   update activities set name = 'touch' where user_id = '${A}'`);
    let got = await pullAll(a, A);
    assert.notDeepEqual(diff(await rlsReference(a, A), got.state), [], "broken stream filter detected");
    await db.exec(`update sync.tables set fetch_sql = replace(fetch_sql, 'and (true)', 'and (${fixed})') where tbl = 'activities'`);
    got = await pullAll(a, A);
    assert.deepEqual(diff(await rlsReference(a, A), got.state), [], "restored");

    // 2. RLS broken (the real boundary) AND routing broken: the leak is visible.
    await db.exec(`alter policy sets_select on sets using (true);
                   insert into sync.changes (user_id, tbl, pk, txid, seq)
                   values ('${A}', 'sets', '${ids(B).set3}', pg_current_xact_id(), nextval('sync.change_seq'))`);
    got = await pullAll(a, A);
    assert.ok([...got.state.values()].some((r) => r.user_id === B), "leak of B's set detected");
    await db.exec(`alter policy sets_select on sets using (user_id = (select auth.uid()))`);
  });

  test("Broadcast pings: one per recipient per transaction, no data", async () => {
    await db.exec(`truncate realtime.messages`);
    await db.exec(`begin;
      insert into bodyweight_log (id, user_id, measured_at, weight_kg) values (gen_random_uuid(), '${A}', now(), 80), (gen_random_uuid(), '${A}', now(), 81);
      insert into bodyweight_log (id, user_id, measured_at, weight_kg) values (gen_random_uuid(), '${B}', now(), 70);
      update checkins set note = 'again' where user_id = '${A}';
      update exercises set name = 'Barbell Back Squat (High Bar)' where id = 'Barbell_Squat';
    commit;`);
    const msgs = await a.query(`select topic, event, payload::text, private from realtime.messages order by topic`);
    assert.deepEqual(msgs, [
      { topic: `sync:${A}`, event: "changed", payload: "{}", private: true },
      { topic: `sync:${B}`, event: "changed", payload: "{}", private: true },
      { topic: "sync:library", event: "changed", payload: "{}", private: true },
    ]);
    await db.exec(`truncate realtime.messages; update bodyweight_log set weight_kg = weight_kg where user_id = '${A}'`);
    assert.deepEqual(await a.query(`select topic from realtime.messages`), [], "a no-op write pings nobody");
  });

  test("retention: prune drops old tombstones only, and a client behind the horizon is told to reset", async () => {
    const current = await pullAll(a, A); // has seen every tombstone so far
    const stale = { state: new Map(current.state), cursor: current.cursor }; // will go quiet
    // A deletion the quiet device never hears about.
    await db.exec(`delete from bodyweight_log where id = '${ids(A).bw}'`);
    const caughtUp = await pullAll(a, A, { state: current.state, cursor: current.cursor });
    const [{ n: live }] = await a.query(`select count(*)::int n from sync.changes c where c.user_id = '${A}'`);
    // Age every entry; only those naming rows A can no longer see may go.
    await db.exec(`update sync.changes set changed_at = now() - interval '200 days'`);
    const [{ n: pruned }] = await a.query(`select sync.prune() n`);
    assert.ok(Number(pruned) > 0, "tombstones were pruned");
    const [{ n: left }] = await a.query(`select count(*)::int n from sync.changes c where c.user_id = '${A}'`);
    assert.ok(left < live, `tombstones went (${left} of ${live} left)`);
    // Every row A can see still has its entry, so a resync from {} is whole.
    const entries = new Set((await a.query(`select tbl, pk from sync.changes where user_id in ('${A}', sync.everyone())`)).map((r) => `${r.tbl}\u0000${r.pk}`));
    const orphans = [...(await rlsReference(a, A)).keys()].filter((k) => !entries.has(k));
    assert.deepEqual(orphans, [], "live rows keep their entries");

    // The quiet device: its watermark predates the pruned tombstones.
    let reset = false;
    const res = await a.withUser(A, async (q) => (await q(`select public.sync_pull($1::jsonb) p`, [JSON.stringify(stale.cursor)]))[0].p);
    reset = res.reset;
    assert.equal(reset, true, "watermark behind the horizon resets");
    const again = await pullAll(a, A, { state: stale.state, cursor: stale.cursor });
    assert.equal(again.resets, 1);
    assert.deepEqual(diff(await rlsReference(a, A), again.state), [], "and the resync reaches parity");
    assert.ok(!has(again.state, "bodyweight_log", ids(A).bw), "the deletion it missed is applied");
    // A device that had already seen the pruned tombstones is not reset.
    const after = await pullAll(a, A, { state: caughtUp.state, cursor: caughtUp.cursor });
    assert.equal(after.resets, 0);
    assert.deepEqual(diff(await rlsReference(a, A), after.state), []);
  });

  test("keys: every registered table's fetch matches the manifest's key encoding", async () => {
    for (const t of Object.keys(SYNCED)) {
      const rows = await a.query(`select ${keyExpr(t)} k from public.${t} t limit 3`);
      if (!rows.length) continue;
      const [{ fetch_sql, exclude }] = await a.query(`select fetch_sql, exclude from sync.tables where tbl = $1`, [t]);
      const got = await a.query(`select x.k from (${fetch_sql}) x order by 1`, [rows.map((r) => r.k), exclude]);
      // the stream predicate may drop some (activities), never invent one
      const want = new Set(rows.map((r) => r.k));
      assert.ok(got.length > 0 || SYNCED[t].filter, `${t}: fetch found none of ${[...want]}`);
      for (const r of got) assert.ok(want.has(r.k), `${t}: fetch returned ${r.k}`);
    }
  });
});

// --- real concurrency ------------------------------------------------------

function findPgBin() {
  const dirs = (process.env.PATH ?? "").split(":");
  try {
    const vs = readdirSync("/usr/lib/postgresql").filter((v) => /^\d+$/.test(v)).sort((a, b) => b - a);
    for (const v of vs) dirs.push(`/usr/lib/postgresql/${v}/bin`);
  } catch { /* none installed there */ }
  for (const d of dirs) if (existsSync(join(d, "initdb")) && existsSync(join(d, "pg_ctl"))) return d;
  return null;
}

describe("sync.pull under real concurrent writers (Postgres)", () => {
  let cluster = null, url = process.env.SYNC_PG_URL ?? null, why = null, pg, baseUrl = null, scratch = null;
  let admin, pullerClient, puller;
  const asPg = process.getuid?.() === 0 ? ["runuser", "-u", "postgres", "--"] : [];
  const sh = (cmd, args) => {
    const r = spawnSync(asPg[0] ?? cmd, asPg.length ? [...asPg.slice(1), cmd, ...args] : args, { encoding: "utf8" });
    if (r.status !== 0) throw new Error(`${cmd} ${args.join(" ")}: ${r.stderr || r.stdout}`);
    return r.stdout;
  };

  before(async () => {
    pg = (await import("pg")).default;
    if (!url) {
      const bin = findPgBin();
      if (!bin) { why = "no Postgres server binaries (initdb, pg_ctl) and no SYNC_PG_URL"; return; }
      const dir = await mkdtemp(join(tmpdir(), "sync-pg-"));
      await chmod(dir, 0o777);
      const port = 20000 + Math.floor(Math.random() * 20000);
      sh(join(bin, "initdb"), ["-D", join(dir, "data"), "-U", "postgres", "-A", "trust", "--no-sync"]);
      sh(join(bin, "pg_ctl"), ["-D", join(dir, "data"), "-l", join(dir, "log"), "-w", "-o",
        `-p ${port} -k ${dir} -c listen_addresses='' -c fsync=off -c max_connections=50`, "start"]);
      cluster = { bin, dir };
      url = `postgres://postgres@localhost:${port}/postgres?host=${encodeURIComponent(dir)}`;
    }
    // Same chain and grants as PGlite, on a real server.
    // A database of this run's own, so a shared server (SYNC_PG_URL) never
    // has another run's database dropped under it; removed in after().
    baseUrl = url;
    scratch = `st_sync_pull_${process.pid}_${Math.floor(Math.random() * 1e9)}`;
    const c = new pg.Client({ connectionString: baseUrl });
    await c.connect();
    await c.query(`create database ${scratch}`);
    await c.end();
    const u = new URL(baseUrl);
    u.pathname = `/${scratch}`;
    url = u.toString();
    admin = new pg.Client({ connectionString: url });
    await admin.connect();
    await admin.query(`
      create schema auth;
      create table auth.users (id uuid primary key, email text);
      create function auth.uid() returns uuid language sql stable
        as $$ select nullif(current_setting('app.user_id', true), '')::uuid $$;
      do $$ begin
        if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
        if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
        if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
      end $$;
      grant usage on schema public, auth to authenticated, service_role;
      grant execute on all functions in schema auth to anon, authenticated, service_role;
      alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
      alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
      alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;`);
    const migDir = join(root, "supabase", "migrations");
    for (const m of (await readdir(migDir)).filter((f) => f.endsWith(".sql")).sort()) {
      try { await admin.query(await readFile(join(migDir, m), "utf8")); }
      catch (e) { throw new Error(`${m}: ${e.message}`); }
    }
    for (const s of await seedSql()) await admin.query(s);
    await admin.query(fixtureSql());
    for (let n = 0; n < 10; n++)
      await admin.query(`insert into sessions (id, user_id, started_at) values ('${sessionFor(n)}', '${A}', now())`);
    pullerClient = new pg.Client({ connectionString: url });
    await pullerClient.connect();
    puller = pgAdapter(pullerClient);
  });

  after(async () => {
    await admin?.end();
    await pullerClient?.end();
    if (scratch && !cluster) {
      const c = new pg.Client({ connectionString: baseUrl });
      await c.connect();
      try { await c.query(`drop database if exists ${scratch} with (force)`); } finally { await c.end(); }
    }
    if (cluster) {
      try { sh(join(cluster.bin, "pg_ctl"), ["-D", join(cluster.dir, "data"), "-m", "immediate", "stop"]); } catch { /* already down */ }
      await rm(cluster.dir, { recursive: true, force: true });
    }
  });

  const unavailable = (t) => {
    if (!why) return false;
    if (process.env.CI) assert.fail(`CI must run the concurrency proof: ${why}`);
    t.skip(why);
    return true;
  };
  const connect = async () => { const c = new pg.Client({ connectionString: url }); await c.connect(); return c; };

  // One session per writer: every set insert row-locks its session (late-set
  // restore, plan locks), so writers on one session would simply serialize.
  const sessionFor = (n) => `00000${String(100 + n).padStart(3, "0")}-0000-4000-8000-0000000000a1`;
  const setSql = (setId, idx, n = 0) => `insert into sets (id, user_id, session_id, exercise_id, set_index, load_kg, reps, performed_at)
    values ('${setId}', '${A}', '${sessionFor(n)}', 'Barbell_Squat', ${idx}, 100, 5, now())`;

  test("parity with RLS for three users on a real server", async (t) => {
    if (unavailable(t)) return;
    for (const u of [A, B, C]) {
      const got = await pullAll(puller, u, { pageSize: 50 });
      assert.deepEqual(diff(await rlsReference(puller, u), got.state), [], `user ${u}`);
    }
  });

  test("out-of-order commit: the xid8 watermark catches the late transaction; a seq cursor misses it", async (t) => {
    if (unavailable(t)) return;
    let dev = await pullAll(puller, A);
    const c1 = await connect(), c2 = await connect();
    const s1 = randomUUID(), s2 = randomUUID();
    await c1.query("begin"); await c1.query(setSql(s1, 50, 0)); // T1: lower txid and seq, commits LAST
    await c2.query("begin"); await c2.query(setSql(s2, 51, 1)); await c2.query("commit");

    dev = await pullAll(puller, A, { state: dev.state, cursor: dev.cursor });
    assert.ok(has(dev.state, "sets", s2) && !has(dev.state, "sets", s1));
    const [{ seq: naive }] = await puller.query(`select max(seq) as seq from sync.changes where user_id = $1`, [A]);

    await c1.query("commit");
    dev = await pullAll(puller, A, { state: dev.state, cursor: dev.cursor });
    assert.ok(has(dev.state, "sets", s1), "late-committing transaction delivered");
    assert.deepEqual(diff(await rlsReference(puller, A), dev.state), []);
    const missed = await puller.query(`select pk from sync.changes where user_id = $1 and seq > $2`, [A, naive]);
    assert.ok(!missed.some((r) => r.pk === s1), "a seq or timestamp cursor would never see s1 again");
    await c1.end(); await c2.end();
  });

  test("stress: 8 writers holding transactions open at random while a device pulls: 0 missed", async (t) => {
    if (unavailable(t)) return;
    let dev = await pullAll(puller, A, { pageSize: 25 });
    const writers = await Promise.all(Array.from({ length: 8 }, () => connect()));
    let stop = false, rounds = 0;
    const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
    // A naive device beside it: "entries with seq > the highest seq I have seen".
    const naiveClient = await connect();
    const naiveSeen = new Set();
    let naiveSeq = 0;
    const pulling = (async () => {
      while (!stop) {
        dev = await pullAll(puller, A, { state: dev.state, cursor: dev.cursor, pageSize: 25 });
        rounds++;
        for (const r of (await naiveClient.query(`select tbl, pk, seq from sync.changes where user_id = $1 and seq > $2`, [A, naiveSeq])).rows) {
          naiveSeen.add(`${r.tbl}:${r.pk}`);
          naiveSeq = Math.max(naiveSeq, Number(r.seq));
        }
        await sleep(3);
      }
    })();
    let idx = 1000;
    await Promise.all(writers.map(async (w, wi) => {
      for (let i = 0; i < 40; i++) {
        await w.query("begin");
        await w.query(setSql(randomUUID(), idx++, wi + 2));
        if (i % 5 === 0) await w.query(`insert into bodyweight_log (id, user_id, measured_at, weight_kg) values ('${randomUUID()}', '${A}', now(), 75)`);
        if (i % 7 === 0) await w.query(`delete from bodyweight_log where id = (select id from bodyweight_log where user_id = '${A}' and weight_kg = 75 limit 1 for update skip locked)`);
        await sleep(Math.random() * 25); // hold the transaction open
        await w.query(Math.random() < 0.1 ? "rollback" : "commit");
      }
    }));
    stop = true;
    await pulling;
    dev = await pullAll(puller, A, { state: dev.state, cursor: dev.cursor, pageSize: 25 });
    assert.deepEqual(diff(await rlsReference(puller, A), dev.state), [], `after ${rounds} concurrent pull rounds`);
    assert.ok(rounds > 10, `pulled concurrently (${rounds} rounds)`);
    const sets = (await admin.query(`select id from sets where user_id = $1 and set_index >= 1000`, [A])).rows;
    const missedByWatermark = sets.filter((r) => !has(dev.state, "sets", r.id)).length;
    const naiveMissed = sets.filter((r) => !naiveSeen.has(`sets:${r.id}`)).length;
    t.diagnostic(`xid8 watermark: ${missedByWatermark} missed of ${sets.length} committed sets; naive seq cursor missed ${naiveMissed}`);
    assert.equal(missedByWatermark, 0);
    await naiveClient.end();
    await Promise.all(writers.map((w) => w.end()));
  });
});
