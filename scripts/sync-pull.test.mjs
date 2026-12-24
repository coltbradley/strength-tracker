// Native sync pull (ST-136): parity with RLS, tombstones, resumable paging,
// pings and retention on PGlite over the whole migration chain, and the
// watermark under REAL concurrent writers on a throwaway Postgres 16 cluster.
// The audit fixes (ST-164) each have a case named for their finding: B-10
// (ledger rows and data, incl. forward-only compaction on a real server),
// B-11 (schema version, epoch, a reproduced restore stall and sync.rebase),
// B-12 (first-round retention) and B-14 (empty p_streams).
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
import { readFile, readdir, mkdtemp, rm, chmod, chown } from "node:fs/promises";
import { existsSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";
import { PGlite } from "@electric-sql/pglite";
import { bootChain, root } from "./lib/pglite-chain.mjs";
import {
  SYNCED, NEVER_SYNC, keyExpr, pgliteAdapter, pgAdapter, rlsReference, pullAll, diff, has, get,
  fixtureSql, mutationWaves, A, B, C, ids, customOf, REALTIME_SHIM,
} from "./lib/sync-harness.mjs";

/** The entries of `state` whose table is in one of `streams`. */
const only = (state, ...streams) =>
  new Map([...state].filter(([k]) => streams.includes(SYNCED[k.split("\u0000")[0]].stream)));
/** One sync_pull call as `uid`, its response as is (no reset handling). */
const pullOnce = (a, uid, cursor, limit = 1000, streams = null) =>
  a.withUser(uid, async (q) => (await q(`select public.sync_pull($1::jsonb, $2, $3::text[]) p`, [JSON.stringify(cursor), limit, streams]))[0].p);
/** client_mutations' composite key, as the pull encodes it. */
const ledgerKey = (u, m) => JSON.stringify([u, m]).replace(",", ", ");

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
    // Decision 7: the withdrawn sensitive set was then deleted by its owner.
    assert.ok(!has(sa, "screening_answers", ids(A).screeningSensitive), "a withdrawn, then deleted, screening set is gone");
    assert.ok(has(sa, "screening_answers", ids(A).screening), "the live general set stays");
    const left = await a.query(`select count(*)::int as n from screening_answers where id = $1`, [ids(A).screeningSensitive]);
    assert.equal(left[0].n, 0, "the owner's delete removed the row");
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

  test("a date key is the same whatever DateStyle the writer used", async () => {
    // A writer on 'SQL, MDY' would have recorded 12/07/2026 under ::text; the
    // pull (ISO) then misses the row and ships a tombstone for a live one.
    await db.exec(`set datestyle = 'SQL, MDY';
      insert into wellness_daily (user_id, day, source, origin, resting_hr) values ('${A}', date '2026-01-05', 'garmin', 'garmin_api', 47);
      reset datestyle;`);
    const [{ pk }] = await a.query(`select pk from sync.changes where tbl = 'wellness_daily' and pk like '%2026-01-05%'`);
    assert.equal(pk, JSON.stringify([A, "2026-01-05", "garmin"]).replaceAll(",", ", "), "ISO in the change log");
    const got = await pullAll(a, A, { state: synced[A].state, cursor: synced[A].cursor });
    const row = get(got.state, "wellness_daily", pk);
    assert.ok(row, "delivered as a row, not a tombstone");
    assert.equal(row.resting_hr, 47);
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

  test("a small transaction is not split across pages while its entries share it", async () => {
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

  test("B-10: a ledger row can arrive before its data; it proves the data only at the end of a round, ledger group first", async () => {
    const sid = ids(A).session;
    const mutate = (m, notes) => db.exec(`begin;
      update sessions set notes = '${notes}' where id = '${sid}';
      insert into client_mutations (user_id, mutation_id, name, version, status, issued_at)
        values ('${A}', '${m}', 'update_session', 1, 'accepted', now());
    commit;`);

    // 1. One group, page boundary plus compaction. M writes the session and
    // its ledger row in one transaction; a later write to the same session
    // moves the session's entry to that later transaction, so the ledger row
    // pages first and alone. The data still arrives before the round is done.
    const base = await pullAll(a, A);
    const m1 = randomUUID();
    await mutate(m1, "M1");
    await db.exec(`update sessions set notes = 'M1, then another device' where id = '${sid}'`);
    const pages = [];
    const one = await pullAll(a, A, {
      state: base.state, cursor: base.cursor, pageSize: 1,
      onPage: (r) => pages.push({ ledger: r.changes.some((c) => c.k === ledgerKey(A, m1)), data: r.changes.some((c) => c.t === "sessions" && c.k === sid), done: r.done }),
    });
    const ledgerAt = pages.findIndex((p) => p.ledger), dataAt = pages.findIndex((p) => p.data);
    assert.ok(ledgerAt >= 0 && dataAt > ledgerAt, `ledger row on page ${ledgerAt}, session on page ${dataAt}: split`);
    assert.equal(pages[ledgerAt].done, false, "so an overlay dropped on the ledger row's page would hide M1");
    assert.equal(get(one.state, "sessions", sid).notes, "M1, then another device", "by the end of the round the data is there");

    // 2. Separate groups, ledger group LAST: a mutation that commits between
    // the data round and the ledger round shows its ledger row, not its data.
    let data = await pullAll(a, A, { streams: ["my_training"] });
    let ledger = await pullAll(a, A, { streams: ["my_mutations"] });
    const m2 = randomUUID();
    data = await pullAll(a, A, { state: data.state, cursor: data.cursor, streams: ["my_training"] });
    await mutate(m2, "M2");
    ledger = await pullAll(a, A, { state: ledger.state, cursor: ledger.cursor, streams: ["my_mutations"] });
    assert.ok(has(ledger.state, "client_mutations", ledgerKey(A, m2)), "M2's ledger row arrived");
    assert.notEqual(get(data.state, "sessions", sid).notes, "M2", "but its data did not: ledger-last cannot prove anything at the end of the pass");

    // 3. Ledger group FIRST: every ledger row held when the data rounds begin
    // has its data by the time they are done (read-your-writes per round).
    const m3 = randomUUID();
    await mutate(m3, "M3");
    ledger = await pullAll(a, A, { state: ledger.state, cursor: ledger.cursor, streams: ["my_mutations"] });
    assert.ok(has(ledger.state, "client_mutations", ledgerKey(A, m3)));
    data = await pullAll(a, A, { state: data.state, cursor: data.cursor, streams: ["my_training"] });
    assert.equal(get(data.state, "sessions", sid).notes, "M3", "the pass ends with M3's data in");
    synced[A] = await pullAll(a, A, { state: synced[A].state, cursor: synced[A].cursor });
  });

  test("ST-185 (C-6): a purged ledger row reaches a device as a tombstone; it is not an arrival, takes no data, and a resend re-ledgers", async () => {
    // A device as the contract describes it: two groups, `my_mutations` first
    // to done, then the data group; at the end of the pass it may drop the
    // overlay of every mutation whose ledger row was in its store before the
    // data round began. A tombstone (r: null) deletes a local ledger row and
    // is never an arrival.
    const device = { ledger: await pullAll(a, A, { streams: ["my_mutations"] }), data: await pullAll(a, A, { streams: ["my_training"] }) };
    const overlays = new Set();
    const pass = async () => {
      const seen = { ledger: [], data: [] };
      device.ledger = await pullAll(a, A, { state: device.ledger.state, cursor: device.ledger.cursor, streams: ["my_mutations"],
        onPage: (r) => { seen.ledger.push(...r.changes); } });
      const proven = [...overlays].filter((m) => has(device.ledger.state, "client_mutations", ledgerKey(A, m)));
      device.data = await pullAll(a, A, { state: device.data.state, cursor: device.data.cursor, streams: ["my_training"],
        onPage: (r) => { seen.data.push(...r.changes); } });
      for (const m of proven) overlays.delete(m);
      return seen;
    };
    const start = (m, session) => a.withUser(A, async (q) => (await q(`select public.apply_mutation($1::jsonb) r`, [JSON.stringify({
      mutation_id: m, name: "start_session", version: 1, args: { session_id: session, started_at: "2026-12-01T07:00:00Z" } })]))[0].r);
    const purgeOld = async (m) => {
      await db.query(`update client_mutations set created_at = now() - interval '401 days' where user_id = $1 and mutation_id = $2`, [A, m]);
      await db.query(`select public.purge_client_mutations()`);
    };
    const parity = async () => {
      const ref = await rlsReference(a, A);
      assert.deepEqual(diff(only(ref, "my_mutations"), device.ledger.state), [], "ledger group matches the server");
      assert.deepEqual(diff(only(ref, "my_training"), device.data.state), [], "data group matches the server");
    };

    // 1. A mutation the device saw through to its overlay drop, purged later.
    const m1 = randomUUID(), s1 = randomUUID();
    overlays.add(m1);
    assert.equal((await start(m1, s1)).status, "accepted");
    await pass();
    assert.ok(!overlays.has(m1) && has(device.data.state, "sessions", s1), "ledger row then data: overlay dropped, session in");
    await purgeOld(m1);
    const after = await pass();
    assert.deepEqual(after.ledger.map((c) => [c.k, c.r]), [[ledgerKey(A, m1), null]],
      "the purge arrives as one tombstone, for the purged ledger row");
    assert.deepEqual(after.data, [], "and no data row is touched");
    assert.ok(!has(device.ledger.state, "client_mutations", ledgerKey(A, m1)), "the local ledger row is gone");
    assert.ok(has(device.data.state, "sessions", s1), "the session it proved stays");
    assert.ok(!overlays.has(m1), "a dropped overlay stays dropped");
    await parity();

    // 2. A lost response on a device that never saw the ledger row before the
    // purge: its overlay stays (a tombstone is not an arrival) until the
    // resend, under the same id, is ledgered afresh and arrives.
    const m2 = randomUUID(), s2 = randomUUID();
    overlays.add(m2);
    assert.equal((await start(m2, s2)).status, "accepted", "accepted, but the device never hears");
    await purgeOld(m2);
    const missed = await pass();
    assert.deepEqual(missed.ledger.map((c) => [c.k, c.r]), [[ledgerKey(A, m2), null]],
      "compaction leaves only the delete: a tombstone for a row the device never had");
    assert.ok(overlays.has(m2), "so the overlay is not dropped by it");
    assert.ok(has(device.data.state, "sessions", s2), "the data is in all the same");
    const resend = await start(m2, s2);
    assert.deepEqual([resend.status, resend.replayed, resend.data.created], ["accepted", false, false],
      "the resend runs again and creates nothing");
    await pass();
    assert.ok(has(device.ledger.state, "client_mutations", ledgerKey(A, m2)), "the fresh ledger row arrives");
    assert.ok(!overlays.has(m2), "and drops the overlay at the end of the pass");
    const [{ n }] = await a.query(`select count(*)::int n from sessions where id = $1`, [s2]);
    assert.equal(n, 1, "one session, not two");
    await parity();
    synced[A] = await pullAll(a, A, { state: synced[A].state, cursor: synced[A].cursor });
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
    // B-14: an empty stream list selected no table, answered done and moved
    // the watermark on, so a group that committed it skipped its changes.
    await assert.rejects(a.withUser(A, async (q) => q(`select public.sync_pull('{}', 10, '{}'::text[])`)), /at least one stream/);
    await assert.rejects(a.withUser(A, async (q) => q(`select public.sync_pull('{}', 10, array[null]::text[])`)), /at least one stream/);
    await assert.rejects(a.withUser(A, async (q) => q(`select public.sync_pull('{}', 10, array['my_plan', null])`)), /at least one stream/);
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
    const fixed = `t.discarded_at is null or t.duplicate_of is not null`;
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

  // ST-167. A device that has the copy as a live row, or was told it is gone,
  // must learn of every later move of its link.
  test("a hidden duplicate arrives with its link, and each change of the link reaches a device that had it", async () => {
    const run = (n) => `000d0090-0000-4000-8000-00000000000${n}`;
    const row = (n) => get(dev.state, "activities", run(n));
    let dev = await pullAll(a, A);
    const step = async (sql) => {
      await db.exec(sql);
      dev = await pullAll(a, A, { state: dev.state, cursor: dev.cursor });
      assert.equal(dev.resets, 0, "an incremental round");
      assert.deepEqual(diff(await rlsReference(a, A), dev.state), [], sql);
    };
    // Three runs, weeks apart, so that only this test links them.
    await step(`insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s) values
      ('${run(1)}', '${A}', 'manual', 'dup-1', 'run', '2026-01-01T10:00:00Z', 3600),
      ('${run(2)}', '${A}', 'manual', 'dup-2', 'run', '2026-02-01T10:00:00Z', 3600),
      ('${run(3)}', '${A}', 'manual', 'dup-3', 'run', '2026-03-01T10:00:00Z', 3600)`);
    assert.deepEqual([1, 2, 3].map((n) => row(n).duplicate_of), [null, null, null]);
    await step(`update activities set duplicate_of = '${run(2)}' where id = '${run(1)}'`);
    assert.equal(row(1).duplicate_of, run(2), "hidden: the link, not a tombstone");
    await step(`update activities set duplicate_of = '${run(3)}' where id in ('${run(1)}', '${run(2)}')`);
    assert.deepEqual([row(1).duplicate_of, row(2).duplicate_of], [run(3), run(3)], "a new canonical row: the whole group");
    await step(`update activities set discarded_at = now() where id = '${run(1)}'`);
    assert.equal(row(1).duplicate_of, run(3), "discarded while hidden: the server still follows it");
    await step(`update activities set duplicate_of = null where id = '${run(1)}'`);
    assert.ok(!has(dev.state, "activities", run(1)), "discarded and linked to nothing: gone");
    await step(`update activities set duplicate_of = null where id = '${run(2)}'`);
    assert.equal(row(2).duplicate_of, null, "un-hidden");
    await step(`update activities set duplicate_of = '${run(3)}' where id = '${run(2)}'`);
    await step(`delete from activities where id = '${run(3)}'`);
    assert.equal(row(2).duplicate_of, null, "its canonical row hard-deleted: un-hidden");
    assert.deepEqual([...(await pullAll(a, B)).state.keys()].filter((k) => k.includes("000d0090-")), [], "and none of it reaches another account");
  });

  test("a device that synced before hidden duplicates were sent re-pulls the stream and gets them", async () => {
    const [hidden, counts] = ["000d0091-0000-4000-8000-000000000001", "000d0091-0000-4000-8000-000000000002"];
    // The stream as it was, and a copy hidden then.
    await db.exec(`select sync.register('activities', 'my_endurance', 'owner', '{id}', '{}', 't.discarded_at is null and t.duplicate_of is null');
      insert into activities (id, user_id, source, external_id, sport, started_at, elapsed_s, duplicate_of) values
        ('${counts}', '${A}', 'manual', 'dup-5', 'run', '2026-04-01T10:00:00Z', 3600, null),
        ('${hidden}', '${A}', 'manual', 'dup-4', 'run', '2026-05-01T10:00:00Z', 3600, '${counts}')`);
    const old = await pullAll(a, A, { streams: ["my_endurance"] });
    const plan = await pullAll(a, A, { streams: ["my_plan"] });
    assert.ok(has(old.state, "activities", counts) && !has(old.state, "activities", hidden));

    const migration = await readFile(join(root, "supabase", "migrations", "20261223000000_sync_hidden_duplicates.sql"), "utf8");
    const [filter, repull] = migration.split("-- Re-pull:");
    await db.exec(filter);
    const missed = await pullAll(a, A, { state: new Map(old.state), cursor: old.cursor, streams: ["my_endurance"] });
    assert.ok(!has(missed.state, "activities", hidden), "the filter alone leaves the device without it");
    await db.exec("-- " + repull);
    const got = await pullAll(a, A, { state: old.state, cursor: old.cursor, streams: ["my_endurance"] });
    assert.deepEqual([got.resets, got.resetReasons], [1, ["schema"]]);
    assert.equal(get(got.state, "activities", hidden).duplicate_of, counts);
    assert.equal((await pullAll(a, A, { state: plan.state, cursor: plan.cursor, streams: ["my_plan"] })).resets, 0, "no other stream re-pulls");
    await db.exec(`delete from activities where id in ('${hidden}', '${counts}')`);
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
    assert.equal(res.reset_reason, "retention");
    const again = await pullAll(a, A, { state: stale.state, cursor: stale.cursor });
    assert.equal(again.resets, 1);
    assert.deepEqual(diff(await rlsReference(a, A), again.state), [], "and the resync reaches parity");
    assert.ok(!has(again.state, "bodyweight_log", ids(A).bw), "the deletion it missed is applied");
    // A device that had already seen the pruned tombstones is not reset.
    const after = await pullAll(a, A, { state: caughtUp.state, cursor: caughtUp.cursor });
    assert.equal(after.resets, 0);
    assert.deepEqual(diff(await rlsReference(a, A), after.state), []);
  });

  test("B-12: a first round resumed after a prune took a tombstone it needed resets; an older prune does not", async () => {
    // User D: three bodyweight rows, written one transaction each.
    const D = "dddddddd-0000-4000-8000-000000000004";
    const bw = (n) => `0000007${n}-0000-4000-8000-0000000000d4`;
    await db.exec(`insert into auth.users (id, email) values ('${D}', 'd@example.test')`);
    for (const n of [0, 1, 2])
      await db.exec(`insert into bodyweight_log (id, user_id, measured_at, weight_kg) values ('${bw(n)}', '${D}', now(), ${70 + n})`);
    await db.exec(`delete from bodyweight_log where id = '${bw(0)}'`); // a deletion from before the device starts
    const age = (pk) => db.exec(`update sync.changes set changed_at = now() - interval '200 days' where user_id = '${D}' and pk = '${pk}'`);

    // The device's FIRST round (w = 0): it stores page 1, bw1, then stops.
    const page1 = await pullOnce(a, D, {}, 1, ["my_body"]);
    assert.equal(page1.done, false);
    assert.deepEqual(page1.changes.map((c) => [c.k, c.r !== null]), [[bw(1), true]], "bw1 is stored locally");
    assert.equal(page1.cursor.w, "0", "a first round");

    // A prune of a tombstone from BEFORE the round began cannot touch what
    // the device holds: resuming is fine.
    await age(bw(0));
    assert.ok(Number((await a.query(`select sync.prune() n`))[0].n) >= 1, "bw0's tombstone pruned");
    const fine = await pullOnce(a, D, page1.cursor, 1, ["my_body"]);
    assert.equal(fine.reset, false, "an older prune does not reset a first round");

    // bw1 is deleted while the device is away, and that tombstone is pruned
    // before it comes back (in production: more than 90 days later).
    await db.exec(`delete from bodyweight_log where id = '${bw(1)}'`);
    await age(bw(1));
    await a.query(`select sync.prune()`);
    const res = await pullOnce(a, D, page1.cursor, 1, ["my_body"]);
    assert.deepEqual([res.reset, res.reset_reason], [true, "retention"],
      "without the round's horizon stamp the resumed round finished clean and kept bw1 forever");
    // The device does what reset says: clear my_body, pull from {}.
    const again = await pullAll(a, D, { streams: ["my_body"] });
    assert.ok(!has(again.state, "bodyweight_log", bw(1)) && has(again.state, "bodyweight_log", bw(2)));
    assert.deepEqual(diff(only(await rlsReference(a, D), "my_body"), again.state), []);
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

  // --- B-11: schema version and epoch. These rebuild or reshape state, so they run last.

  test("B-11: a column added with a default writes no entry; the shape guard catches it and a bump re-pulls that stream only", async () => {
    const drift = async () => (await a.query(`select stream from sync.streams where shape <> sync.stream_shape(stream) order by 1`)).map((r) => r.stream);
    assert.deepEqual(await drift(), [], "every stream's recorded shape is current (validate-db checks the same)");
    let body = await pullAll(a, A, { streams: ["my_body"] });
    const config = await pullAll(a, A, { streams: ["my_config"] });
    const [{ v: v0 }] = await a.query(`select version v from sync.streams where stream = 'my_body'`);

    const [{ n: before }] = await a.query(`select count(*)::int n from sync.changes`);
    await db.exec(`alter table bodyweight_log add column sync_probe integer not null default 7`);
    const [{ n: after }] = await a.query(`select count(*)::int n from sync.changes`);
    assert.equal(after, before, "no row was touched, so no change entry was written");
    body = await pullAll(a, A, { state: body.state, cursor: body.cursor, streams: ["my_body"] });
    const bodyweights = () => [...body.state].filter(([k]) => k.startsWith("bodyweight_log\u0000")).map(([, r]) => r);
    assert.equal(body.rows, 0, "an incremental pull delivers nothing");
    assert.ok(bodyweights().length > 0 && bodyweights().every((r) => r.sync_probe === undefined),
      "so the device's rows never get the column the server now returns as 7");
    assert.deepEqual(await drift(), ["my_body"], "the guard sees the stream's shape change");

    await db.exec(`select sync.stream_changed('my_body', true, 'test: bodyweight_log.sync_probe added with a default')`);
    assert.deepEqual(await drift(), []);
    const [{ v: v1 }] = await a.query(`select version v from sync.streams where stream = 'my_body'`);
    assert.equal(v1, v0 + 1);
    const res = await pullOnce(a, A, body.cursor, 1000, ["my_body"]);
    assert.deepEqual([res.reset, res.reset_reason], [true, "schema"]);
    body = await pullAll(a, A, { state: body.state, cursor: body.cursor, streams: ["my_body"] });
    assert.deepEqual(body.resetReasons, ["schema"]);
    assert.ok(bodyweights().every((r) => r.sync_probe === 7), "the re-pull brings the default");
    assert.deepEqual(diff(only(await rlsReference(a, A), "my_body"), body.state), []);
    // Another group's cursor is untouched, and a change that needs no re-pull
    // records the shape without bumping the version.
    let cfg = await pullAll(a, A, { state: config.state, cursor: config.cursor, streams: ["my_config"] });
    assert.equal(cfg.resets, 0, "my_config was not bumped");
    await db.exec(`select sync.stream_changed('my_config', false, 'test: re-recorded, no re-pull')`);
    cfg = await pullAll(a, A, { state: cfg.state, cursor: cfg.cursor, streams: ["my_config"] });
    assert.equal(cfg.resets, 0, "repull=false keeps cursors");
    await assert.rejects(a.query(`select sync.stream_changed('my_body', null, 'x')`), /say whether/);
    await assert.rejects(a.query(`select sync.stream_changed('nope', true, 'x')`), /unknown stream/);

    await db.exec(`alter table bodyweight_log drop column sync_probe;
                   select sync.stream_changed('my_body', true, 'test: probe column dropped')`);
    assert.deepEqual(await drift(), []);
  });

  test("B-11: a cursor from another epoch resets: a pre-epoch cursor, xids not issued yet, and sync.rebase", async () => {
    const dev = await pullAll(a, A);
    const [{ e }] = await a.query(`select md5(concat_ws(':', s.system_identifier, c.timeline_id, x.epoch)) e
                                     from pg_control_system() s, pg_control_checkpoint() c, sync.epoch x`);
    assert.equal(dev.cursor.e, e, "the epoch digests the cluster, its timeline and sync.epoch");
    assert.equal(typeof dev.cursor.v, "number", "and the cursor carries the schema version");
    const reason = async (cursor) => { const r = await pullOnce(a, A, cursor); return [r.reset, r.reset_reason ?? null]; };
    assert.deepEqual(await reason(dev.cursor), [false, null]);
    assert.deepEqual(await reason({ w: dev.cursor.w }), [true, "epoch"], "a cursor without an epoch (an older server's)");
    assert.deepEqual(await reason({ ...dev.cursor, e: "0".repeat(32) }), [true, "epoch"], "another epoch");
    assert.deepEqual(await reason({ ...dev.cursor, w: "9999999999" }), [true, "epoch"], "a watermark above every xid issued: a rewind");
    assert.deepEqual(await reason({ ...dev.cursor, v: dev.cursor.v + 1 }), [true, "schema"]);

    const [{ n }] = await a.query(`select sync.rebase('test: restore drill') n`);
    assert.ok(Number(n) > 0);
    assert.deepEqual(await reason(dev.cursor), [true, "epoch"], "every cursor from before the rebase resets");
    const [{ hz }] = await a.query(`select pruned_through::text hz from sync.horizon`);
    assert.equal(hz, "0", "the horizon was in the old timeline's xids");
    const again = await pullAll(a, A, { state: dev.state, cursor: dev.cursor });
    assert.deepEqual(again.resetReasons, ["epoch"]);
    assert.deepEqual(diff(await rlsReference(a, A), again.state), [], "and the re-pull reaches parity");
    for (const u of [B, C]) assert.deepEqual(diff(await rlsReference(a, u), (await pullAll(a, u)).state), [], `user ${u}`);
    // The rebuilt log is one entry per row someone can see, nothing else.
    const entries = new Set((await a.query(`select tbl, pk from sync.changes where user_id in ('${A}', sync.everyone())`)).map((r) => `${r.tbl}\u0000${r.pk}`));
    assert.deepEqual([...(await rlsReference(a, A)).keys()].filter((k) => !entries.has(k)), [], "every visible row has an entry");
    await assert.rejects(a.query(`select sync.rebase('')`), /say what was restored/);
    await assert.rejects(a.withUser(A, (q) => q(`select sync.rebase('x')`)), /permission denied/);
  });

  test("B-11: a restore that rewinds xids on the same cluster and timeline stalls a device silently until sync.rebase", async () => {
    // The backup: a physical snapshot of the data directory, as a disk
    // snapshot or a base backup restored without a new timeline would be.
    const backup = await db.dumpDataDir("none");
    // Life goes on: writes, and a device that keeps up.
    for (const tz of ["UTC", "Europe/Oslo", "UTC", "Asia/Tokyo"])
      await db.exec(`update user_config set tz = '${tz}' where user_id = '${A}'`);
    const dev = await pullAll(a, A);
    // The incident: the database is restored from the backup.
    const restored = new PGlite({ loadDataDir: backup });
    try {
      const r = pgliteAdapter(restored);
      const ident = async (x) => (await x.query(`select s.system_identifier::text sid, c.timeline_id tli, e.epoch::text epoch,
                                                       pg_snapshot_xmax(pg_current_snapshot())::text xmax
                                                  from pg_control_system() s, pg_control_checkpoint() c, sync.epoch e`))[0];
      const [was, now] = [await ident(a), await ident(r)];
      assert.deepEqual([now.sid, now.tli, now.epoch], [was.sid, was.tli, was.epoch], "same cluster, timeline and epoch row");
      assert.ok(BigInt(now.xmax) <= BigInt(dev.cursor.w), `but xids rewound (${was.xmax} -> ${now.xmax}; device holds w=${dev.cursor.w})`);

      // Pulled at once, the device's watermark is above every xid the
      // restored server has issued: it resets by itself.
      assert.deepEqual(await pullOnce(r, A, dev.cursor).then((x) => [x.reset, x.reset_reason]), [true, "epoch"]);

      // Pulled later, it cannot tell. A write lands below the device's
      // watermark, other transactions carry the xids past it, and the
      // device's next pull finishes clean without that write: B-11's stall.
      const lost = randomUUID();
      await restored.exec(`insert into bodyweight_log (id, user_id, measured_at, weight_kg) values ('${lost}', '${A}', now(), 66)`);
      const [{ txid }] = await r.query(`select txid::text from sync.changes where pk = $1`, [lost]);
      assert.ok(BigInt(txid) < BigInt(dev.cursor.w), "the new write's xid is below the device's watermark");
      while (BigInt((await ident(r)).xmax) <= BigInt(dev.cursor.w)) await restored.query(`select pg_current_xact_id()`);
      const stalled = await pullAll(r, A, { state: new Map(dev.state), cursor: dev.cursor });
      assert.equal(stalled.resets, 0, "nothing tells the device");
      assert.ok(!has(stalled.state, "bodyweight_log", lost), "and it never receives the write");
      assert.notDeepEqual(diff(await rlsReference(r, A), stalled.state), [], "it has silently diverged");

      // The runbook step after any restore.
      await restored.exec(`select sync.rebase('test: restored from a disk snapshot')`);
      const fixed = await pullAll(r, A, { state: stalled.state, cursor: stalled.cursor });
      assert.deepEqual(fixed.resetReasons, ["epoch"]);
      assert.ok(has(fixed.state, "bodyweight_log", lost));
      assert.deepEqual(diff(await rlsReference(r, A), fixed.state), [], "parity with the restored database");
    } finally {
      await restored.close();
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
    // LC_ALL: on macOS a postmaster started without a valid locale exits with
    // "postmaster became multithreaded during startup" (as in
    // plan-confirm-race.test.mjs).
    const r = spawnSync(asPg[0] ?? cmd, asPg.length ? [...asPg.slice(1), cmd, ...args] : args,
      { encoding: "utf8", env: { ...process.env, LC_ALL: "C" } });
    if (r.status !== 0) throw new Error(`${cmd} ${args.join(" ")}: ${r.stderr || r.stdout}`);
    return r.stdout;
  };

  before(async () => {
    pg = (await import("pg")).default;
    if (!url) {
      const bin = findPgBin();
      if (!bin) { why = "no Postgres server binaries (initdb, pg_ctl) and no SYNC_PG_URL"; return; }
      // The cluster trusts every local connection, so its socket directory
      // stays private to the runner: mode 0700, owned by the server's user
      // (postgres when we run as root; root reaches it anyway).
      const dir = await mkdtemp(join(tmpdir(), "sync-pg-"));
      if (asPg.length) {
        const uid = Number(spawnSync("id", ["-u", "postgres"], { encoding: "utf8" }).stdout);
        const gid = Number(spawnSync("id", ["-g", "postgres"], { encoding: "utf8" }).stdout);
        await chown(dir, uid, gid);
      }
      await chmod(dir, 0o700);
      const port = 20000 + Math.floor(Math.random() * 20000);
      sh(join(bin, "initdb"), ["-D", join(dir, "data"), "-U", "postgres", "-A", "trust", "--no-sync"]);
      sh(join(bin, "pg_ctl"), ["-D", join(dir, "data"), "-l", join(dir, "log"), "-w", "-o",
        `-p ${port} -k ${dir} -c listen_addresses='' -c unix_socket_permissions=0700 -c fsync=off -c max_connections=50`, "start"]);
      cluster = { bin, dir };
      url = `postgres://postgres@localhost:${port}/postgres?host=${encodeURIComponent(dir)}`;
    }
    // Same chain and grants as PGlite, on a real server.
    // A database of this run's own, so a shared server (SYNC_PG_URL) never
    // has another run's database dropped under it; removed in after().
    // The name becomes cleanup authority only once CREATE DATABASE succeeded,
    // so a refused create (the name taken) never lets after() drop another
    // run's database.
    baseUrl = url;
    const name = `st_sync_pull_${process.pid}_${Math.floor(Math.random() * 1e9)}`;
    const c = new pg.Client({ connectionString: baseUrl });
    await c.connect();
    try {
      await c.query(`create database ${name}`);
      scratch = name;
    } finally {
      await c.end();
    }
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
      -- Roles are cluster-wide, so on a shared server (SYNC_PG_URL) two runs
      -- can race to create one; the loser takes the winner's.
      do $$
      declare r record;
      begin
        for r in select * from (values ('authenticated', 'nologin'), ('anon', 'nologin'), ('service_role', 'nologin bypassrls')) v(name, opts) loop
          if not exists (select 1 from pg_roles where rolname = r.name) then
            begin
              execute format('create role %I %s', r.name, r.opts);
            exception when duplicate_object or unique_violation then null;
            end;
          end if;
        end loop;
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

  test("B-10: a round that begins after a mutation committed ends with its data, even when an older transaction rewrites the row mid-round", async (t) => {
    if (unavailable(t)) return;
    const sid = ids(A).session;
    let dev = await pullAll(puller, A);
    const cD = await connect(), cZ = await connect(), cM = await connect();
    try {
      // D takes an xid first and stays open: the oldest transaction in flight.
      await cD.query("begin");
      await cD.query("select pg_current_xact_id()");
      // Z, then M, commit with higher xids. M is an accepted mutation: the
      // session it wrote and its ledger row, in one transaction.
      await cZ.query(`insert into bodyweight_log (id, user_id, measured_at, weight_kg) values ('${randomUUID()}', '${A}', now(), 79)`);
      const m = randomUUID();
      await cM.query(`begin;
        update sessions set notes = 'M' where id = '${sid}';
        insert into client_mutations (user_id, mutation_id, name, version, status, issued_at) values ('${A}', '${m}', 'update_session', 1, 'accepted', now());
        commit;`);
      // The device's round begins AFTER M committed. Page 1 (one entry) is Z's.
      const p1 = await pullOnce(puller, A, dev.cursor, 1);
      assert.equal(p1.done, false);
      assert.deepEqual(p1.changes.map((c) => c.t), ["bodyweight_log"]);
      for (const c of p1.changes) dev.state.set(`${c.t}\u0000${c.k}`, c.r);
      // Now D, older than both, rewrites the session and commits. Compaction
      // that moved the session's entry back to D's xid would put it behind
      // the round's position (Z's): the round would deliver M's ledger row
      // and finish without the session.
      await cD.query(`update sessions set notes = 'M, then D' where id = '${sid}'`);
      await cD.query("commit");
      let ledgerSeen = false;
      dev = await pullAll(puller, A, {
        state: dev.state, cursor: p1.cursor, pageSize: 1,
        onPage: (r) => { ledgerSeen ||= r.changes.some((c) => c.t === "client_mutations" && c.k === ledgerKey(A, m)); },
      });
      assert.ok(ledgerSeen, "the ledger row arrived in this round");
      assert.equal(get(dev.state, "sessions", sid).notes, "M, then D", "and by its end, so did the session: the overlay may go");
      assert.deepEqual(diff(await rlsReference(puller, A), dev.state), []);
    } finally {
      await cD.query("rollback").catch(() => {});
      await Promise.all([cD.end(), cZ.end(), cM.end()]);
    }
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
    // Any failure (a writer's or the pull loop's) stops the rest, and every
    // worker settles before its client closes, so nothing runs on after the test.
    const halt = (e) => { stop = true; throw e; };
    let idx = 1000;
    const writing = writers.map(async (w, wi) => {
      for (let i = 0; i < 40 && !stop; i++) {
        await w.query("begin");
        await w.query(setSql(randomUUID(), idx++, wi + 2));
        if (i % 5 === 0) await w.query(`insert into bodyweight_log (id, user_id, measured_at, weight_kg) values ('${randomUUID()}', '${A}', now(), 75)`);
        if (i % 7 === 0) await w.query(`delete from bodyweight_log where id = (select id from bodyweight_log where user_id = '${A}' and weight_kg = 75 limit 1 for update skip locked)`);
        await sleep(Math.random() * 25); // hold the transaction open
        await w.query(Math.random() < 0.1 ? "rollback" : "commit");
      }
    }).map((p) => p.catch(halt));
    const pullingOrHalt = pulling.catch(halt);
    try {
      const settled = await Promise.allSettled(writing);
      stop = true;
      const pulled = await Promise.allSettled([pullingOrHalt]);
      const failed = [...settled, ...pulled].find((r) => r.status === "rejected");
      if (failed) throw failed.reason;
      dev = await pullAll(puller, A, { state: dev.state, cursor: dev.cursor, pageSize: 25 });
      assert.deepEqual(diff(await rlsReference(puller, A), dev.state), [], `after ${rounds} concurrent pull rounds`);
      assert.ok(rounds > 10, `pulled concurrently (${rounds} rounds)`);
      const sets = (await admin.query(`select id from sets where user_id = $1 and set_index >= 1000`, [A])).rows;
      const missedByWatermark = sets.filter((r) => !has(dev.state, "sets", r.id)).length;
      const naiveMissed = sets.filter((r) => !naiveSeen.has(`sets:${r.id}`)).length;
      t.diagnostic(`xid8 watermark: ${missedByWatermark} missed of ${sets.length} committed sets; naive seq cursor missed ${naiveMissed}`);
      assert.equal(missedByWatermark, 0);
    } finally {
      stop = true;
      await Promise.allSettled([pullingOrHalt, ...writing]);
      await Promise.allSettled([naiveClient.end(), ...writers.map((w) => w.end())]);
    }
  });
});
