// (B) initial sync of a 30,000-set user: server time, pages, bytes, and an
// on-disk estimate in SQLite (node:sqlite). Run:
//   node bench/initial-sync-b.mjs            # PGlite and, if reachable, real Postgres
// Prints a JSON summary; results/ keeps the copy FINDINGS.md quotes.
import { gzipSync } from "node:zlib";
import { mkdtempSync, statSync, rmSync, writeFileSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { bootPglite, bootPg, PG_ADMIN, spikeDir } from "../lib/boot.mjs";
import { pgliteAdapter, pgAdapter, pullAll } from "../lib/parity.mjs";
import { heavyBatches, HEAVY } from "./seed-heavy.mjs";

const SPIKE = ["00_realtime_shim.sql", "10_mutations.sql", "20_changelog.sql"];
const FIRST_SCREEN = ["user_config", "app_config", "client_mutations", "training_plans", "plan_phases",
  "programs", "planned_workouts", "prescriptions", "training_maxes", "goals"];

async function measure(a, label) {
  const out = { label };
  const [{ n }] = await a.query(`select count(*)::int n from sets where user_id = $1`, [HEAVY]);
  out.sets = n;

  for (const pageSize of [1000, 5000]) {
    let bytes = 0, gz = 0;
    const t0 = performance.now();
    const r = await pullAll(a, HEAVY, { pageSize, onPage: (p) => { const s = JSON.stringify(p); bytes += s.length; gz += gzipSync(s).length; } });
    out[`full_p${pageSize}`] = { ms: Math.round(performance.now() - t0), pages: r.pages, rows: r.rows,
      json_mb: +(bytes / 1e6).toFixed(2), gzip_mb: +(gz / 1e6).toFixed(2) };
    if (pageSize === 1000) out._state = r.state;
  }

  // first usable screen: config + plan group, then the last session straight through RLS
  {
    let bytes = 0;
    const t0 = performance.now();
    const r = await pullAll(a, HEAVY, { pageSize: 1000, tables: FIRST_SCREEN, onPage: (p) => { bytes += gzipSync(JSON.stringify(p)).length; } });
    const last = await a.withUser(HEAVY, (q) => q(`select s.*, (select jsonb_agg(x) from v_live_sets x where x.session_id = s.id) sets
                                                   from sessions s where s.discarded_at is null order by started_at desc limit 1`));
    bytes += gzipSync(JSON.stringify(last)).length;
    out.first_screen = { ms: Math.round(performance.now() - t0), pages: r.pages + 1, rows: r.rows, gzip_mb: +(bytes / 1e6).toFixed(2) };
  }

  // an incremental pull after one more session (the everyday case)
  const cur = (await pullAll(a, HEAVY, { pageSize: 1000 })).cursor;
  for (const b of heavyBatches({ sessions: 1, from: 5000, header: false })) await a.exec(b);
  {
    const t0 = performance.now();
    const r = await pullAll(a, HEAVY, { cursor: cur });
    out.incremental_one_session = { ms: Math.round(performance.now() - t0), rows: r.rows };
  }

  // on-disk estimate: one SQLite table per synced table, row JSON as text
  const dir = mkdtempSync(join(tmpdir(), "sync-bench-"));
  const f = join(dir, "device.sqlite");
  const s = new DatabaseSync(f);
  s.exec("pragma journal_mode = wal; create table rows (tbl text, pk text, data text, primary key (tbl, pk)) without rowid;");
  const ins = s.prepare("insert or replace into rows values (?, ?, ?)");
  s.exec("begin");
  for (const [k, v] of out._state) { const [t, p] = k.split("\u0000"); ins.run(t, p, JSON.stringify(v)); }
  s.exec("commit; pragma wal_checkpoint(truncate);");
  s.close();
  out.sqlite_mb = +(statSync(f).size / 1e6).toFixed(2);
  rmSync(dir, { recursive: true });
  const [{ changes }] = await a.query(`select count(*)::int changes from sync.changes`);
  const [{ sz }] = await a.query(`select pg_total_relation_size('sync.changes')::bigint sz`);
  out.changelog = { entries: changes, mb: +(Number(sz) / 1e6).toFixed(2) };
  delete out._state;
  return out;
}

const results = [];
{
  const db = await bootPglite({ spike: SPIKE });
  const t0 = performance.now();
  for (const b of heavyBatches()) await db.exec(b);
  console.error(`pglite seeded in ${Math.round(performance.now() - t0)} ms`);
  results.push(await measure(pgliteAdapter(db), "pglite (wasm, single backend)"));
}
let pgOk = true;
try { const pg = (await import("pg")).default; const c = new pg.Client({ connectionString: PG_ADMIN, connectionTimeoutMillis: 2000 }); await c.connect(); await c.end(); }
catch { pgOk = false; }
if (pgOk) {
  const env = await bootPg("st_bench", { spike: SPIKE });
  const c = await env.connect();
  for (const b of heavyBatches()) await c.query(b);
  await c.query("vacuum analyze");
  results.push(await measure(pgAdapter(c), "postgres 16 (native)"));
  await c.end();
}
mkdirSync(join(spikeDir, "results"), { recursive: true });
writeFileSync(join(spikeDir, "results", "initial-sync-b.json"), JSON.stringify(results, null, 2) + "\n");
console.log(JSON.stringify(results, null, 2));
