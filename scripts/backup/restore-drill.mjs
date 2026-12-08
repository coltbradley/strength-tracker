#!/usr/bin/env node
// Restore drill (ST-189): restore a backup into a FRESH local Supabase stack,
// check it, and compare it against the manifest captured at dump time.
//
//   BACKUP_AGE_IDENTITY=~/path/to/identity.txt \
//   PG_DOCKER_IMAGE=public.ecr.aws/supabase/postgres:17.11.0.006 \
//   node scripts/backup/restore-drill.mjs --backup <BACKUP_DEST or one run folder>
//
//   --backup <path>    a run folder (holds COMPLETE), or the destination folder,
//                      in which case the newest complete run is used
//   --identity <file>  the age identity (private key); or BACKUP_AGE_IDENTITY
//   --report <file>    also write the result as JSON
//   --keep-stack       leave the drill stack running afterwards (ports 5532x)
//   --workdir <dir>    where the drill project lives (default: a temp folder)
//
// It starts its own stack, project id strength-tracker-drill, on ports 55320
// to 55329, so the repo's own stack (5432x) keeps running. That stack is a
// new project as Supabase would hand one out: platform schemas only, public
// empty. Nothing here ever connects anywhere but 127.0.0.1, and no decrypted
// byte touches the disk: each file streams age -> gunzip -> psql.
//
// What it checks (exit 1 if any fails):
//   - every encrypted file matches COMPLETE, every decrypted one the manifest
//   - the restore runs in ONE transaction (roles, schema, data with triggers
//     off, storage policies, cron jobs, migration history)
//   - row counts of every dumped table equal the dump's own counts
//   - the schema fingerprint equals the source's: schemas, tables (and RLS),
//     views (and security_invoker), functions (and SECURITY DEFINER),
//     policies (storage.objects too), triggers, indexes, constraints, roles,
//     cron jobs, migration history
//   - validate-db-style invariants on the restored database: RLS on every
//     public table, every view security_invoker, no public SECURITY DEFINER
//     callable by anon or authenticated, search_path pinned, no update or
//     delete policy on the append-only tables, only v_live_sets reads sets
//   - every view answers as a restored lifter, through RLS
//   - every Storage object is back, byte for byte (sha256)
//   - a personal export through the drill stack's own PostgREST and Storage,
//     as a restored lifter, matches the database
import { spawn } from "node:child_process";
import { createGunzip } from "node:zlib";
import { pipeline } from "node:stream/promises";
import { createHash } from "node:crypto";
import { existsSync } from "node:fs";
import { mkdir, mkdtemp, readFile, readdir, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import {
  BACKUP_FORMAT, BackupError, FINGERPRINT_SQL, diffCounts, diffFingerprint, fingerprint, hasCron, hasher,
  liveCountsSql, pgCommand, pgEnvFromUrl, queryJson, restorePrelude, run, sha256File,
} from "./lib.mjs";
import { downloadObject, mintUserToken, stackStatus, uploadObject } from "./local-stack.mjs";
import { runExport } from "../export/lib.mjs";

const root = resolve(dirname(new URL(import.meta.url).pathname), "..", "..");
const PART_ORDER = ["roles.sql.gz.age", "schema.sql.gz.age", "data.sql.gz.age", "storage-policies.sql.gz.age", "cron-jobs.sql.gz.age"];

function parseArgs(argv) {
  const a = { keepStack: false };
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    const v = () => argv[++i];
    if (k === "--backup") a.backup = v();
    else if (k === "--identity") a.identity = v();
    else if (k === "--report") a.report = v();
    else if (k === "--keep-stack") a.keepStack = true;
    else if (k === "--workdir") a.workdir = v();
    else throw new BackupError(`unknown argument ${k}`);
  }
  a.identity = a.identity ?? process.env.BACKUP_AGE_IDENTITY;
  if (!a.backup) throw new BackupError("--backup <run folder or destination> is required");
  if (!a.identity) throw new BackupError("no age identity: --identity <file> or BACKUP_AGE_IDENTITY");
  return a;
}

/** spawn; .done resolves on exit 0. */
function child(cmd, argv, env = {}) {
  const p = spawn(cmd, argv, { env: { ...process.env, ...env }, stdio: ["pipe", "pipe", "pipe"] });
  const err = [];
  p.stderr.on("data", (c) => err.push(c));
  p.done = new Promise((ok, fail) => {
    p.on("error", (e) => fail(new BackupError(`${cmd}: ${e.message}`)));
    p.on("close", (code, sig) =>
      code === 0 ? ok() : fail(new BackupError(`${cmd} exited ${code ?? sig}: ${Buffer.concat(err).toString("utf8").trim().slice(-3000)}`)));
  });
  return p;
}

export async function locateRun(path) {
  const p = resolve(path);
  if (existsSync(join(p, "COMPLETE"))) return { run: p, store: join(dirname(p), "objects") };
  const runs = (await readdir(p)).filter((d) => d.startsWith("strength-backup-") && existsSync(join(p, d, "COMPLETE"))).sort();
  if (runs.length === 0) throw new BackupError(`no complete backup run in ${p}`);
  return { run: join(p, runs.at(-1)), store: join(p, "objects") };
}

export async function decryptToBuffer(age, identity, file) {
  const p = child(age, ["-d", "-i", identity, file]);
  p.stdin.end();
  const chunks = [];
  p.stdout.on("data", (c) => chunks.push(c));
  await p.done;
  return Buffer.concat(chunks);
}

export const drillConfig = (major) => `# Written by scripts/backup/restore-drill.mjs: a new, empty project.
project_id = "strength-tracker-drill"

[api]
port = 55321

[db]
port = 55322
shadow_port = 55320
major_version = ${major}

[db.pooler]
enabled = false
port = 55329

[db.seed]
enabled = false

[realtime]
enabled = false

[studio]
enabled = false
port = 55323

[inbucket]
enabled = false
port = 55324

[storage]
enabled = true

[auth]
enabled = true
site_url = "http://127.0.0.1:55321"

[edge_runtime]
enabled = false

[analytics]
enabled = false
port = 55327
`;

function timer() {
  const phases = [];
  return {
    phases,
    async time(name, fn) {
      const t = Date.now();
      try {
        return await fn();
      } finally {
        phases.push({ phase: name, seconds: Math.round((Date.now() - t) / 100) / 10 });
      }
    },
  };
}


/** Verify a run folder's encrypted files against COMPLETE; returns COMPLETE. */
export async function verifyRun(runDir) {
  const complete = JSON.parse(await readFile(join(runDir, "COMPLETE"), "utf8"));
  const bad = [];
  for (const [f, sha] of Object.entries(complete.files)) if ((await sha256File(join(runDir, f))) !== sha) bad.push(f);
  return { complete, bad };
}

/** The run's decrypted manifest. */
export async function readManifest(runDir, identity, age = "age") {
  const manifest = JSON.parse((await decryptToBuffer(age, identity, join(runDir, "manifest.json.age"))).toString("utf8"));
  if (manifest.format !== BACKUP_FORMAT) throw new BackupError(`not a ${BACKUP_FORMAT} manifest`);
  return manifest;
}

/**
 * Restore a run into the database `env` points at, in ONE psql transaction:
 * roles, the default-privilege and CREATE prelude, schema, data with triggers
 * off (session_replication_role = replica, as Supabase's own restore does),
 * Storage policies, pg_cron jobs and the migration history. Each file streams
 * age -> gunzip -> psql; nothing decrypted touches the disk, and a hash that
 * does not match the manifest kills psql before COMMIT. Returns the plaintext
 * hash of each part. The drill and restore.mjs both run this.
 */
export async function restoreDatabase({ runDir, manifest, identity, age = "age", env, tools }) {
  const parts = PART_ORDER.filter((f) => manifest.files[f]);
  const hashes = {};
  const { cmd, argv } = pgCommand("psql", ["-X", "-q", "-v", "ON_ERROR_STOP=1", "--single-transaction", "-f", "-"], tools);
  const psql = child(cmd, argv, env);
  psql.stdout.resume();
  psql.stdin.setMaxListeners(0); // one pipeline per part, all into this stdin
  const write = (s) => new Promise((ok, fail) => psql.stdin.write(s, (e) => (e ? fail(e) : ok())));
  let failed = null;
  try {
    const prelude = restorePrelude(manifest.fingerprint);
    for (const part of parts) {
      if (part === "schema.sql.gz.age") await write(prelude.before);
      if (part === "data.sql.gz.age") await write("\nSET session_replication_role = replica;\n");
      const dec = child(age, ["-d", "-i", identity, join(runDir, part)]);
      dec.stdin.end();
      const h = hasher();
      await Promise.all([pipeline(dec.stdout, createGunzip(), h, psql.stdin, { end: false }), dec.done]);
      hashes[part] = h.result().sha256;
      if (part === "schema.sql.gz.age") await write(prelude.after);
      // pg_dump's data file sets search_path to ''; put the session back.
      if (part === "data.sql.gz.age") await write("\nRESET ALL;\n");
    }
    const migs = manifest.migrations ?? [];
    await write(`
      create schema if not exists supabase_migrations;
      create table if not exists supabase_migrations.schema_migrations (version text primary key, statements text[], name text);
      ${migs.length ? `insert into supabase_migrations.schema_migrations (version, name) values
        ${migs.map((m) => `('${String(m.version).replace(/'/g, "''")}', '${String(m.name ?? "").replace(/'/g, "''")}')`).join(",\n")}
        on conflict (version) do nothing;` : ""}
      notify pgrst, 'reload schema';
    `);
    const bad = parts.filter((p) => hashes[p] !== manifest.files[p].plaintext_sha256);
    if (bad.length) failed = new BackupError(`decrypted ${bad.join(", ")} does not match the manifest; rolled back`);
  } catch (e) {
    failed = e;
  }
  if (failed) {
    psql.kill("SIGTERM"); // the single transaction never commits
    // A broken pipe means psql stopped first: its own error is the story.
    await psql.done.catch((pe) => {
      if (failed.code === "EPIPE" || /EPIPE|premature close/i.test(failed.message)) failed = pe;
    });
    throw failed;
  }
  psql.stdin.end();
  await psql.done;
  return hashes;
}

/** Planner statistics: pg_dump carries none. Until ANALYZE runs the planner
 *  guesses, and the heavier views take minutes for a lifter with years of
 *  sets (the first drill timed out in app_tz). */
export async function analyze({ env, tools }) {
  const { cmd, argv } = pgCommand("psql", ["-X", "-q", "-v", "ON_ERROR_STOP=1", "-c", "analyze"], tools);
  await run(cmd, argv, { env });
}

/** Every Storage object back through the Storage API, checked by sha256. */
export async function restoreObjects({ store, manifest, identity, age = "age", apiUrl, key }) {
  for (const o of manifest.storage?.objects ?? []) {
    const bytes = await decryptToBuffer(age, identity, join(store, `${o.key}.age`));
    if (createHash("sha256").update(bytes).digest("hex") !== o.sha256) throw new BackupError(`object ${o.bucket}/${o.name} does not match its sha256`);
    await uploadObject(apiUrl, key, o.bucket, o.name, bytes, o.mimetype ?? "application/octet-stream");
  }
}

export async function drill(args, log = (s) => console.error(s)) {
  const t0 = Date.now();
  const age = process.env.AGE || "age";
  const tools = { bindir: process.env.PG_BINDIR, dockerImage: process.env.PG_DOCKER_IMAGE };
  const checks = [];
  const check = (name, ok, detail = "") => {
    checks.push({ name, ok, detail });
    log(`  ${ok ? "ok  " : "FAIL"}  ${name}${detail ? `\n        ${detail}` : ""}`);
  };
  const notes = [];
  const T = timer();

  const { run: runDir, store } = await locateRun(args.backup);
  log(`restore drill: ${basename(runDir)}`);

  // 1. files intact
  await T.time("verify encrypted files", async () => {
    const { complete, bad } = await verifyRun(runDir);
    check(`encrypted files match COMPLETE (${Object.keys(complete.files).length})`, bad.length === 0, bad.join(", "));
    if (bad.length) throw new BackupError("backup files are damaged; not restoring");
  });

  const manifest = await T.time("decrypt manifest", () => readManifest(runDir, args.identity, age));
  const major = Math.floor(manifest.source.server_version_num / 10000);

  // 2. a fresh stack
  const workdir = args.workdir ? resolve(args.workdir) : await mkdtemp(join(tmpdir(), "strength-restore-drill-"));
  await mkdir(join(workdir, "supabase"), { recursive: true });
  await writeFile(join(workdir, "supabase", "config.toml"), drillConfig(major));
  const stop = () => run("supabase", ["stop", "--no-backup", "--workdir", workdir], { allowFail: true });
  await T.time("start a fresh stack", async () => {
    await stop(); // a stack left by an earlier --keep-stack drill
    await run("supabase", ["start", "--workdir", workdir]);
  });
  const st = await stackStatus(workdir);
  const env = pgEnvFromUrl(st.DB_URL);
  const ctx = { env, tools };
  const serviceKey = st.SECRET_KEY ?? st.SERVICE_ROLE_KEY;

  try {
    const [empty] = await queryJson(
      `select (select count(*) from pg_tables where schemaname = 'public')::int as tables,
              (select count(*) from auth.users)::int as users,
              (select count(*) from storage.objects)::int as objects`, ctx);
    check("the drill stack starts empty (no public tables, users or objects)", empty.tables + empty.users + empty.objects === 0, JSON.stringify(empty));

    // 3. restore, one transaction, no plaintext on disk
    const parts = PART_ORDER.filter((f) => manifest.files[f]);
    const hashes = {};
    await T.time("restore database", async () => {
      Object.assign(hashes, await restoreDatabase({ runDir, manifest, identity: args.identity, age, env, tools }));
    });
    check(`decrypted files match the manifest (${parts.length})`, parts.every((p) => hashes[p] === manifest.files[p].plaintext_sha256));

    // pg_dump carries no planner statistics. Until ANALYZE runs, the planner
    // guesses, and the heavier views take minutes for a lifter with years of
    // sets (the first drill timed out in app_tz). A real restore runs it too.
    await T.time("analyze (planner statistics)", () => analyze({ env, tools }));

    // 4. Storage objects back through the Storage API, byte for byte
    const objects = manifest.storage?.objects ?? [];
    await T.time(`restore ${objects.length} storage objects`, () =>
      restoreObjects({ store, manifest, identity: args.identity, age, apiUrl: st.API_URL, key: serviceKey }));
    if (!manifest.storage?.included) notes.push("this backup was taken with BACKUP_STORAGE=skip: no raw files to restore");

    // 5. compare with the manifest
    await T.time("compare with the manifest", async () => {
      const tables = Object.keys(manifest.row_counts);
      const restored = Object.fromEntries((await queryJson(liveCountsSql(tables), ctx)).map((r) => [r.tbl, Number(r.n)]));
      const diffs = diffCounts(manifest.row_counts, restored);
      const rows = Object.values(manifest.row_counts).reduce((a, b) => a + b, 0);
      check(`row counts match the dump (${tables.length} tables, ${rows.toLocaleString("en-US")} rows)`, diffs.length === 0, diffs.slice(0, 20).join("; "));

      const fp = await fingerprint(ctx);
      const kinds = Object.keys(FINGERPRINT_SQL).filter((k) => k !== "extensions");
      const fdiff = diffFingerprint(manifest.fingerprint, fp, kinds);
      const n = kinds.map((k) => `${(manifest.fingerprint[k] ?? []).length} ${k}`).join(", ");
      check(`schema matches the source (${n})`, fdiff.length === 0, fdiff.slice(0, 20).join("; "));
      const missingExt = (manifest.fingerprint.extensions ?? []).filter((e) => !fp.extensions.includes(e));
      check("every source extension is installed", missingExt.length === 0, missingExt.join(", "));

      if (manifest.cron_jobs) {
        const got = (await hasCron(ctx)) ? await queryJson(`select jobname, schedule, command, active from cron.job order by jobname nulls last, jobid`, ctx) : [];
        const key = (j) => `${j.jobname}|${j.schedule}|${j.command}|${j.active}`;
        const want = manifest.cron_jobs.map(key).sort();
        const have = got.map(key).sort();
        check(`cron jobs restored (${want.length}: ${manifest.cron_jobs.map((j) => j.jobname).join(", ")})`, JSON.stringify(want) === JSON.stringify(have),
          `want ${want.join(" / ")}; have ${have.join(" / ")}`);
      }

      const migs = (await queryJson(`select version from supabase_migrations.schema_migrations order by version`, ctx)).map((r) => r.version);
      const wantMigs = (manifest.migrations ?? []).map((m) => m.version);
      check(`migration history restored (${wantMigs.length}, last ${wantMigs.at(-1) ?? "none"})`, JSON.stringify(migs) === JSON.stringify(wantMigs));
      const repo = (await readdir(join(root, "supabase", "migrations"))).filter((f) => f.endsWith(".sql")).map((f) => f.split("_")[0]).sort();
      const unknown = wantMigs.filter((v) => !repo.includes(v));
      const newer = repo.filter((v) => !wantMigs.includes(v));
      check("every migration in the backup exists in this checkout", unknown.length === 0, unknown.join(", "));
      if (newer.length) notes.push(`this checkout has ${newer.length} migration(s) newer than the backup (${newer.join(", ")}): \`supabase db push\` applies them after a real restore`);
    });

    // 6. validate-db-style invariants on the restored database
    await T.time("invariants", async () => {
      const one = async (sql) => (await queryJson(sql, ctx)).map((r) => Object.values(r)[0]);
      const noRls = await one(`select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
                                where n.nspname = 'public' and c.relkind in ('r','p') and not c.relrowsecurity order by 1`);
      check("RLS is on for every public table", noRls.length === 0, noRls.join(", "));
      const definerViews = await one(`select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
                                       where n.nspname = 'public' and c.relkind = 'v'
                                         and not coalesce(c.reloptions::text[] && array['security_invoker=true','security_invoker=on'], false) order by 1`);
      check("every public view is security_invoker", definerViews.length === 0, definerViews.join(", "));
      const exposed = await one(`select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                  where n.nspname = 'public' and p.prosecdef
                                    and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))`);
      check("no public SECURITY DEFINER function is callable by anon or authenticated", exposed.length === 0, exposed.join(", "));
      const unpinned = await one(`select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                   where n.nspname = 'public' and p.prokind = 'f'
                                     and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
                                     and not coalesce(exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%'), false)`);
      check("every public function pins search_path", unpinned.length === 0, unpinned.join(", "));
      const appendOnly = await one(`select tablename || ' ' || cmd from pg_policies where schemaname = 'public' and (
                                      (tablename in ('sets', 'set_voids', 'session_skips') and cmd in ('UPDATE', 'DELETE', 'ALL'))
                                      or (tablename = 'sessions' and cmd in ('DELETE', 'ALL')))`);
      check("append-only: no update/delete policy on sets, set_voids, session_skips; no delete on sessions", appendOnly.length === 0, appendOnly.join(", "));
      const readsSets = await one(`select distinct v.relname from pg_rewrite r join pg_class v on v.oid = r.ev_class
                                    join pg_depend d on d.objid = r.oid and d.classid = 'pg_rewrite'::regclass
                                   where d.refobjid = 'public.sets'::regclass and v.relname <> 'sets' order by 1`);
      check("only v_live_sets reads sets directly", JSON.stringify(readsSets) === JSON.stringify(["v_live_sets"]), readsSets.join(", "));
    });

    // 7. as a restored lifter: every view, RLS, and a personal export
    const [top] = await queryJson(`select user_id::text as id, count(*)::int as n from public.sets group by 1 order by 2 desc, 1 limit 1`, ctx);
    if (top) {
      const asLifter = (body) => {
        const claims = JSON.stringify({ sub: top.id, role: "authenticated" }).replace(/'/g, "''");
        const sql = `\\timing on
          begin; set local role authenticated; select set_config('request.jwt.claims', '${claims}', true);
          set local statement_timeout = '120s';
          ${body}
          commit;`;
        const { cmd, argv } = pgCommand("psql", ["-X", "-q", "-A", "-t", "-F", "\t", "-v", "ON_ERROR_STOP=1", "-f", "-"], tools);
        return run(cmd, argv, { env, input: sql, allowFail: true });
      };
      // "<label>\t<count>" then psql's "Time: <ms> ms" for each statement
      const answers = (stdout) => {
        const got = {};
        let last = null;
        for (const l of stdout.split("\n")) {
          if (l.includes("\t")) { const [k, n] = l.split("\t"); got[k] = { n: Number(n) }; last = k; }
          const t = l.match(/^Time: ([0-9.]+) ms/);
          if (t && last) { got[last].ms = Number(t[1]); last = null; }
        }
        return got;
      };
      await T.time("every view as a restored lifter", async () => {
        const views = (await queryJson(`select viewname from pg_views where schemaname = 'public' order by 1`, ctx)).map((r) => r.viewname);
        const r = await asLifter(views.map((v) => `select '${v}' as v, count(*) as n from public."${v}";`).join("\n"));
        const got = answers(r.stdout);
        const silent = views.filter((v) => !(v in got));
        const slowest = Object.entries(got).sort((a, b) => (b[1].ms ?? 0) - (a[1].ms ?? 0))[0];
        check(`every view answers as a restored lifter (${views.length} views; slowest ${slowest ? `${slowest[0]} ${Math.round(slowest[1].ms)} ms` : "none"})`,
          r.code === 0 && silent.length === 0, r.code === 0 ? silent.join(", ") : r.stderr.trim().slice(-500));
      });
      await T.time("RLS as a restored lifter", async () => {
        const r = await asLifter(`select 'sets-visible' as v, count(*) as n from public.sets;
          select 'others-visible' as v, count(*) as n from public.sets where user_id <> '${top.id}';
          select 'other-sessions-visible' as v, count(*) as n from public.sessions where user_id <> '${top.id}';`);
        const got = answers(r.stdout);
        const n = (k) => got[k]?.n;
        check(`RLS: the lifter sees their own ${top.n.toLocaleString("en-US")} sets and nobody else's sets or sessions`,
          r.code === 0 && n("sets-visible") === top.n && n("others-visible") === 0 && n("other-sessions-visible") === 0,
          r.code === 0 ? `visible ${n("sets-visible")}, others ${n("others-visible")}, other sessions ${n("other-sessions-visible")}` : r.stderr.trim().slice(-500));
      });
    } else notes.push("the backup holds no sets: the lifter checks were skipped");

    await T.time("storage objects read back", async () => {
      const bad = [];
      for (const o of objects) {
        const bytes = await downloadObject(st.API_URL, serviceKey, o.bucket, o.name);
        if (createHash("sha256").update(bytes).digest("hex") !== o.sha256) bad.push(`${o.bucket}/${o.name}`);
      }
      const bytes = objects.reduce((a, o) => a + o.bytes, 0);
      check(`storage objects back byte for byte (${objects.length}, ${bytes.toLocaleString("en-US")} bytes)`, bad.length === 0, bad.slice(0, 10).join(", "));
    });

    await T.time("personal export through PostgREST", async () => {
      // The heaviest lifter, and the lifter with the most raw files.
      const [withFiles] = await queryJson(`select (storage.foldername(name))[1] as id, count(*)::int as n from storage.objects
                                             where bucket_id = 'activity-files' group by 1 order by 2 desc, 1 limit 1`, ctx);
      const who = [...new Set([top?.id, withFiles?.id].filter(Boolean))];
      for (const id of who) {
        const out = await mkdtemp(join(tmpdir(), "strength-drill-export-"));
        try {
          const m = await runExport({ base: st.API_URL, anonKey: st.ANON_KEY, token: mintUserToken(st.JWT_SECRET, id), out });
          const [db] = await queryJson(`select (select count(*) from public.sets where user_id = '${id}')::int as sets,
                                               (select count(*) from storage.objects where bucket_id = 'activity-files'
                                                  and (storage.foldername(name))[1] = '${id}')::int as files`, ctx);
          const sets = m.tables.find((t) => t.name === "sets")?.rows;
          const rows = m.tables.reduce((a, t) => a + t.rows, 0);
          check(`export as ${id}: ${m.tables.length} tables, ${rows.toLocaleString("en-US")} rows, ${m.files.length} files, all theirs`,
            sets === db.sets && m.files.length === db.files && m.missing_files.length === 0 && m.files.every((f) => f.path.startsWith(`${id}/`)),
            `sets ${sets} vs ${db.sets}, files ${m.files.length} vs ${db.files}, missing ${m.missing_files.length}`);
        } finally {
          await rm(out, { recursive: true, force: true });
        }
      }
    });

    // B-11 (ST-164, PR #86): a restore rewinds transaction ids, so a native
    // device's sync watermark would skip new writes. The fix ships
    // sync.rebase(reason), which the real-restore runbook runs; the drill runs
    // it too, so the step is proven on every restored copy. Not implemented
    // here: this only calls it where the restored schema has it.
    const [rebase] = await queryJson(`select to_regprocedure('sync.rebase(text)') is not null as ok`, ctx);
    if (rebase.ok) {
      await T.time("sync.rebase (B-11)", async () => {
        const { cmd, argv } = pgCommand("psql", ["-X", "-q", "-v", "ON_ERROR_STOP=1", "-c", `select sync.rebase('restore drill of ${basename(runDir)}')`], tools);
        const r = await run(cmd, argv, { env, allowFail: true });
        check("sync.rebase ran on the restored database (B-11)", r.code === 0, r.stderr.trim().slice(-500));
      });
    } else if (manifest.sync_schema_present)
      notes.push("B-11 / ST-164: this database has a sync schema but no sync.rebase(text); every device must re-pull from zero after a real restore");
  } finally {
    if (!args.keepStack) await T.time("stop the drill stack", stop);
  }

  const failed = checks.filter((c) => !c.ok);
  const report = {
    run: basename(runDir),
    created_at: manifest.created_at,
    drilled_at: new Date(t0).toISOString(),
    source: manifest.source,
    tools: { ...manifest.tools, restore_runner: tools.dockerImage ? `docker ${tools.dockerImage}` : tools.bindir ?? "PATH" },
    seconds: Math.round((Date.now() - t0) / 100) / 10,
    phases: T.phases,
    checks,
    notes,
    status: failed.length ? "fail" : "ok",
  };
  return report;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  try {
    const args = parseArgs(process.argv.slice(2));
    const r = await drill(args);
    console.error("\n  phase                                   seconds");
    for (const p of r.phases) console.error(`  ${p.phase.padEnd(40)}${String(p.seconds).padStart(7)}`);
    console.error(`  ${"total".padEnd(40)}${String(r.seconds).padStart(7)}`);
    for (const n of r.notes) console.error(`\n  note: ${n}`);
    console.error(`\n  ${r.checks.filter((c) => c.ok).length} of ${r.checks.length} checks passed: ${r.status.toUpperCase()}`);
    if (args.report) await writeFile(args.report, `${JSON.stringify(r, null, 2)}\n`);
    process.exit(r.status === "ok" ? 0 : 1);
  } catch (e) {
    console.error(e instanceof BackupError ? `restore-drill: ${e.message}` : e);
    process.exit(1);
  }
}
