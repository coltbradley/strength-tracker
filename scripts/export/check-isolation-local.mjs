#!/usr/bin/env node
// The personal export's isolation, against REAL PostgREST, GoTrue-shaped
// tokens and Storage on the repo's local `supabase start` stack (ST-189). The
// PGlite test (personal-export.test.mjs) proves the same with a stand-in; this
// proves it with the services production runs.
//
//   supabase start && supabase db reset
//   node scripts/backup/seed-drill-source.mjs     # two fixture lifters + ten more
//   node scripts/export/check-isolation-local.mjs
//
// For each fixture lifter it runs the real CLI client (lib.mjs runExport) with
// that lifter's token and checks, against the database read as postgres:
//   - every exported row is the lifter's (user_id, the activity it hangs off,
//     or an owned custom exercise), and no other user's id appears anywhere;
//   - every row of theirs in a user_id table is in the export (complete);
//   - every raw file is under their own folder, and the other's file is refused.
// And that the export refuses the anon key, the service-role key and a token
// with no user. Refuses a non-loopback stack (local-stack.mjs).
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pgEnvFromUrl, queryJson } from "../backup/lib.mjs";
import { FIXTURE_LIFTERS, mintUserToken, stackStatus } from "../backup/local-stack.mjs";
import { root } from "../lib/pglite-chain.mjs";
import { ExportError, FILES_BUCKET, runExport } from "./lib.mjs";

const tools = { bindir: process.env.PG_BINDIR, dockerImage: process.env.PG_DOCKER_IMAGE };
const results = [];
const check = (name, ok, detail = "") => {
  results.push({ name, ok });
  console.error(`  ${ok ? "ok  " : "FAIL"}  ${name}${!ok && detail ? `\n        ${detail}` : ""}`);
};

async function main() {
  const st = await stackStatus(root);
  const ctx = { env: pgEnvFromUrl(st.DB_URL), tools };
  const q = (sql) => queryJson(sql, ctx);
  const allUsers = (await q(`select id::text as id from auth.users`)).map((r) => r.id);
  const userIdTables = new Set(
    (await q(`select table_name as tbl from information_schema.columns where table_schema = 'public' and column_name = 'user_id'
                and table_name in (select tablename from pg_tables where schemaname = 'public')`)).map((r) => r.tbl),
  );
  const lifters = Object.entries(FIXTURE_LIFTERS);
  for (const [, id] of lifters) if (!allUsers.includes(id)) throw new Error(`fixture lifter ${id} is not on this stack: run scripts/backup/seed-drill-source.mjs`);
  console.error(`isolation check: ${allUsers.length} users on the local stack, exporting as ${lifters.length} of them`);

  for (const [tag, me] of lifters) {
    const out = await mkdtemp(join(tmpdir(), `export-isolation-${tag}-`));
    try {
      const m = await runExport({ base: st.API_URL, anonKey: st.ANON_KEY, token: mintUserToken(st.JWT_SECRET, me), out });
      const others = allUsers.filter((u) => u !== me);
      const myActivities = new Set((await q(`select id::text as id from activities where user_id = '${me}'`)).map((r) => r.id));
      const myExercises = new Set((await q(`select exercise_id::text as id from exercise_owners where user_id = '${me}'`)).map((r) => r.id));
      const foreign = [];
      const incomplete = [];
      let rows = 0;
      for (const t of m.tables) {
        const text = await readFile(join(out, t.file), "utf8");
        const data = JSON.parse(text);
        rows += data.length;
        for (const u of others) if (text.includes(u)) foreign.push(`${t.name} mentions ${u}`);
        for (const r of data) {
          if ("user_id" in r && r.user_id !== me) foreign.push(`${t.name} row of ${r.user_id}`);
          else if (!("user_id" in r) && "activity_id" in r && !myActivities.has(r.activity_id)) foreign.push(`${t.name} row of activity ${r.activity_id}`);
          else if (t.name === "exercises" && !myExercises.has(r.id)) foreign.push(`exercise ${r.id} not owned`);
        }
        if (userIdTables.has(t.name)) {
          const [{ n }] = await q(`select count(*)::int as n from public."${t.name}" where user_id = '${me}'`);
          if (n !== data.length) incomplete.push(`${t.name}: ${data.length} of ${n}`);
        }
      }
      const emptyTables = m.tables.filter((t) => t.rows === 0).map((t) => t.name);
      check(`${tag}: ${m.tables.length} tables, ${rows} rows exported, every table non-empty`, emptyTables.length === 0, emptyTables.join(", "));
      check(`${tag}: no row or id of the other ${others.length} users`, foreign.length === 0, foreign.slice(0, 10).join("; "));
      check(`${tag}: every row of theirs in the ${[...userIdTables].filter((t) => m.tables.some((x) => x.name === t)).length} user_id tables`, incomplete.length === 0, incomplete.join("; "));
      check(`${tag}: ${m.files.length} raw file(s), all under ${me}/, none missing`,
        m.files.length > 0 && m.files.every((f) => f.path.startsWith(`${me}/`)) && m.missing_files.length === 0,
        JSON.stringify({ files: m.files.map((f) => f.path), missing: m.missing_files }));
    } finally {
      await rm(out, { recursive: true, force: true });
    }
  }

  // Across: B's token asking for A's rows and A's file directly.
  const [[, a], [, b]] = lifters;
  const tokenB = mintUserToken(st.JWT_SECRET, b);
  const h = { apikey: st.ANON_KEY, Authorization: `Bearer ${tokenB}` };
  const rest = await fetch(`${st.API_URL}/rest/v1/sets?user_id=eq.${a}&select=id`, { headers: h });
  check(`b asking PostgREST for a's sets gets none (HTTP ${rest.status})`, rest.ok && (await rest.json()).length === 0);
  const [{ path }] = await q(`select raw_file_path as path from activities where user_id = '${a}' and raw_file_path is not null limit 1`);
  const file = await fetch(`${st.API_URL}/storage/v1/object/authenticated/${FILES_BUCKET}/${path}`, { headers: h });
  check(`b asking Storage for a's raw file is refused (HTTP ${file.status})`, !file.ok);
  const list = await fetch(`${st.API_URL}/storage/v1/object/list/${FILES_BUCKET}`, {
    method: "POST", headers: { ...h, "Content-Type": "application/json" }, body: JSON.stringify({ prefix: `${a}/`, limit: 100 }),
  });
  check(`b listing a's folder sees nothing (HTTP ${list.status})`, list.ok && (await list.json()).length === 0);

  // Refusals: the catalogue needs a lifter.
  const anon = await fetch(`${st.API_URL}/rest/v1/rpc/export_catalogue`, {
    method: "POST", headers: { apikey: st.ANON_KEY, Authorization: `Bearer ${st.ANON_KEY}`, "Content-Type": "application/json" }, body: "{}",
  });
  check(`export_catalogue refuses the anon key (HTTP ${anon.status})`, !anon.ok);
  const service = st.SECRET_KEY ?? st.SERVICE_ROLE_KEY;
  const out = await mkdtemp(join(tmpdir(), "export-isolation-refuse-"));
  try {
    for (const [label, token] of [["the service-role key", service], ["the anon key", st.ANON_KEY]]) {
      const err = await runExport({ base: st.API_URL, anonKey: st.ANON_KEY, token, out }).then(() => null, (e) => e);
      check(`the CLI refuses ${label}`, err instanceof ExportError, String(err));
    }
  } finally {
    await rm(out, { recursive: true, force: true });
  }

  const failed = results.filter((r) => !r.ok).length;
  console.error(`\n  ${results.length - failed} of ${results.length} checks passed: ${failed ? "FAIL" : "OK"}`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error(e instanceof ExportError ? `check-isolation-local: ${e.message}` : e);
  process.exit(1);
});
