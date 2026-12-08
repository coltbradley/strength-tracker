#!/usr/bin/env node
// An independent, encrypted copy of the whole database plus the raw activity
// files in Storage (ST-189). Read-only against the source.
//
//   node scripts/backup/backup.mjs        (configuration from the environment)
//
// Configuration (scripts/backup/backup.env.example has the shape; values come
// from the Keychain or a 0600 file, never the repo):
//   BACKUP_DB_URL              postgresql://... of the project (session pooler or
//                              direct connection). Split into PG* variables for
//                              the child processes, never passed in argv.
//   BACKUP_DEST                directory the owner controls; one folder per run
//                              plus a shared objects/ store
//   BACKUP_AGE_RECIPIENTS      one or more age PUBLIC keys (age1...). The private
//                              identity is not needed here and should not be on
//                              this machine.
//   BACKUP_AGE_RECIPIENTS_FILE alternatively, an age recipients file
//   BACKUP_STORAGE_URL         project URL for Storage downloads (https://<ref>.supabase.co)
//   BACKUP_STORAGE_KEY         a secret / service-role key, Storage reads only
//   BACKUP_STORAGE=skip        explicitly back up the database without the files
//   PG_BINDIR                  where pg_dump, pg_dumpall and psql live (their major
//                              version must be at least the server's)
//   PG_DOCKER_IMAGE            instead: run them inside this Postgres image
//   AGE                        the age binary (default: age on PATH)
//   BACKUP_KEEP                keep only the newest N complete runs (default: all)
//
// One run writes <BACKUP_DEST>/strength-backup-<UTC stamp>/:
//   roles.sql.gz.age, schema.sql.gz.age, data.sql.gz.age,
//   storage-policies.sql.gz.age, cron-jobs.sql.gz.age, manifest.json.age, COMPLETE
// and adds any new Storage object to <BACKUP_DEST>/objects/<key>.age (shared
// across runs; objects are immutable, named by a hash of bucket, path, etag
// and size, so the store reveals no names). Everything but COMPLETE and the
// objects' .sha256 sidecars is age-encrypted; no plaintext dump ever touches
// the disk. COMPLETE is written last and holds only file hashes: a run folder
// without it is incomplete and the drill refuses it.
//
// The manifest (inside, encrypted) records the server and tool versions, the
// migration history, the schema fingerprint, the row count of every table AS
// DUMPED (counted from the COPY blocks in pg_dump's own snapshot), live counts
// taken right after, and every Storage object with its sha256. The restore
// drill (restore-drill.mjs) compares a restore against it.
//
// Output: one JSON line on stdout per run, never a credential.
import { spawn } from "node:child_process";
import { createGzip } from "node:zlib";
import { pipeline } from "node:stream/promises";
import { Readable } from "node:stream";
import { mkdir, readdir, rename, rm, stat, writeFile, open, readFile } from "node:fs/promises";
import { existsSync } from "node:fs";
import { join, resolve } from "node:path";
import { execFileSync } from "node:child_process";
import {
  BACKUP_FORMAT, BACKUP_FORMAT_VERSION, BackupError, DATA_EXCLUDED_SCHEMAS, DATA_EXCLUDED_TABLES, PLATFORM_SCHEMAS,
  CRON_JOBS_SQL, STORAGE_POLICIES_SQL, ageRecipientArgs, hasCron, copyCounter, describeConn, filterRolesLine, filterSchemaLine, fingerprint,
  hasher, lineTransform, liveCountsSql, objectKey, pgCommand, pgEnvFromUrl, queryJson, run, sha256File, stamp,
} from "./lib.mjs";

const RUN_PREFIX = "strength-backup-";

function config(env = process.env) {
  const need = (k) => {
    if (!env[k]) throw new BackupError(`${k} is not set (see scripts/backup/backup.env.example)`);
    return env[k];
  };
  const storage = env.BACKUP_STORAGE === "skip" ? null : { url: need("BACKUP_STORAGE_URL").replace(/\/$/, ""), key: need("BACKUP_STORAGE_KEY") };
  if (storage && !/^https:\/\//.test(storage.url) && !/^http:\/\/(127\.0\.0\.1|localhost)(:|\/|$)/.test(storage.url))
    throw new BackupError("BACKUP_STORAGE_URL must be https (plain http only to this machine)");
  const keep = env.BACKUP_KEEP ? Number(env.BACKUP_KEEP) : null;
  if (keep !== null && !(Number.isInteger(keep) && keep >= 1)) throw new BackupError("BACKUP_KEEP must be a whole number >= 1");
  return {
    pg: pgEnvFromUrl(need("BACKUP_DB_URL")),
    dest: resolve(need("BACKUP_DEST")),
    recipients: ageRecipientArgs({ recipients: env.BACKUP_AGE_RECIPIENTS, recipientsFile: env.BACKUP_AGE_RECIPIENTS_FILE }),
    storage,
    tools: { bindir: env.PG_BINDIR, dockerImage: env.PG_DOCKER_IMAGE },
    age: env.AGE || "age",
    keep,
  };
}

/** spawn, resolving when it exits 0 and rejecting with its stderr otherwise. */
function child(cmd, argv, env) {
  const p = spawn(cmd, argv, { env: { ...process.env, ...env }, stdio: ["pipe", "pipe", "pipe"] });
  const err = [];
  p.stderr.on("data", (c) => err.push(c));
  p.done = new Promise((ok, fail) => {
    p.on("error", (e) => fail(new BackupError(`${cmd}: ${e.message}`)));
    p.on("close", (code) => (code === 0 ? ok() : fail(new BackupError(`${cmd} ${argv[0] ?? ""} exited ${code}: ${Buffer.concat(err).toString("utf8").trim().slice(-2000)}`))));
  });
  return p;
}

/** source stream -> [transforms] -> hash -> gzip -> age -> file. */
async function encryptStream(cfg, source, transforms, file, { gzip = true } = {}) {
  const h = hasher();
  const age = child(cfg.age, [...cfg.recipients, "-o", file], {});
  await Promise.all([
    pipeline(source, ...transforms, h, ...(gzip ? [createGzip({ level: 6 })] : []), age.stdin),
    age.done,
  ]);
  return h.result();
}

/** Run a pg tool and encrypt its stdout. */
async function dumpTool(cfg, tool, args, transforms, file) {
  const { cmd, argv } = pgCommand(tool, args, cfg.tools);
  const p = child(cmd, argv, cfg.pg);
  p.stdin.end();
  const [r] = await Promise.all([encryptStream(cfg, p.stdout, transforms, file), p.done]);
  return r;
}

async function encryptText(cfg, text, file, opts) {
  return encryptStream(cfg, Readable.from([Buffer.from(text, "utf8")]), [], file, opts);
}

function storageHeaders(key) {
  // A legacy service-role JWT goes in both headers; a new sb_secret_ key is an
  // API key only.
  return key.startsWith("sb_") ? { apikey: key } : { apikey: key, Authorization: `Bearer ${key}` };
}

/** Back up every Storage object not already in the shared store. */
async function backupObjects(cfg, ctx, storeDir) {
  const rows = await queryJson(
    `select bucket_id as bucket, name, (metadata->>'size')::bigint as size, metadata->>'eTag' as etag,
            metadata->>'mimetype' as mimetype
       from storage.objects order by bucket_id, name`,
    ctx,
  );
  await mkdir(storeDir, { recursive: true, mode: 0o700 });
  const objects = [];
  let fetched = 0;
  let fetchedBytes = 0;
  for (const o of rows) {
    const key = objectKey(o);
    const enc = join(storeDir, `${key}.age`);
    const side = join(storeDir, `${key}.sha256`);
    if (existsSync(enc) && existsSync(side)) {
      const [sha256, bytes] = (await readFile(side, "utf8")).trim().split(/\s+/);
      objects.push({ ...o, key, sha256, bytes: Number(bytes) });
      continue;
    }
    const path = o.name.split("/").map(encodeURIComponent).join("/");
    const res = await fetch(`${cfg.storage.url}/storage/v1/object/${encodeURIComponent(o.bucket)}/${path}`, { headers: storageHeaders(cfg.storage.key) });
    if (!res.ok) throw new BackupError(`Storage download ${o.bucket}/${o.name}: HTTP ${res.status}`);
    const tmp = `${enc}.partial`;
    const r = await encryptStream(cfg, Readable.fromWeb(res.body), [], tmp, { gzip: false });
    if (o.size !== null && Number(o.size) !== r.bytes) throw new BackupError(`Storage object ${o.bucket}/${o.name}: expected ${o.size} bytes, got ${r.bytes}`);
    await rename(tmp, enc);
    await writeFile(side, `${r.sha256} ${r.bytes}\n`, { mode: 0o600 });
    objects.push({ ...o, key, sha256: r.sha256, bytes: r.bytes });
    fetched++;
    fetchedBytes += r.bytes;
  }
  return { objects, fetched, fetchedBytes };
}

async function lock(dest) {
  const file = join(dest, ".backup.lock");
  try {
    const h = await open(file, "wx", 0o600);
    await h.writeFile(String(process.pid));
    await h.close();
  } catch (e) {
    if (e.code !== "EEXIST") throw e;
    const pid = Number(await readFile(file, "utf8").catch(() => "0"));
    let alive = false;
    try {
      process.kill(pid, 0);
      alive = pid > 0;
    } catch {
      alive = false;
    }
    if (alive) throw new BackupError(`another backup (pid ${pid}) is running`);
    await rm(file, { force: true });
    return lock(dest);
  }
  return () => rm(file, { force: true });
}

async function prune(dest, keep) {
  const runs = [];
  for (const d of await readdir(dest)) {
    if (d.startsWith(RUN_PREFIX) && existsSync(join(dest, d, "COMPLETE"))) runs.push(d);
    else if (d.startsWith(".partial-")) {
      const s = await stat(join(dest, d));
      if (Date.now() - s.mtimeMs > 24 * 3600 * 1000) await rm(join(dest, d), { recursive: true, force: true });
    }
  }
  runs.sort();
  const gone = keep ? runs.slice(0, Math.max(0, runs.length - keep)) : [];
  for (const d of gone) await rm(join(dest, d), { recursive: true, force: true });
  return gone;
}

function repoCommit() {
  try {
    return execFileSync("git", ["rev-parse", "HEAD"], { cwd: new URL(".", import.meta.url).pathname, stdio: ["ignore", "pipe", "ignore"] }).toString().trim();
  } catch {
    return null;
  }
}

export async function backup(cfg, log = () => {}) {
  const t0 = Date.now();
  process.umask(0o077); // every file this run writes is the owner's only
  const ctx = { env: cfg.pg, tools: cfg.tools };
  await mkdir(cfg.dest, { recursive: true, mode: 0o700 });
  const unlock = await lock(cfg.dest);
  const runName = `${RUN_PREFIX}${stamp()}`;
  const partial = join(cfg.dest, `.partial-${runName}`);
  try {
    const [server] = await queryJson(`select version() as version, current_setting('server_version_num')::int as num`, ctx);
    const pgDump = (await run(...Object.values(pgCommand("pg_dump", ["--version"], cfg.tools)), { env: cfg.pg })).stdout.trim();
    const dumpMajor = Number(pgDump.match(/(\d+)(\.\d+)?/)?.[1]);
    const serverMajor = Math.floor(server.num / 10000);
    if (!(dumpMajor >= serverMajor))
      throw new BackupError(`${pgDump} cannot dump a PostgreSQL ${serverMajor} server; point PG_BINDIR at a client of version ${serverMajor} or newer`);
    const ageVersion = (await run(cfg.age, ["--version"])).stdout.trim();
    await mkdir(partial, { mode: 0o700 });

    const migrations = await queryJson(
      `select version, name from supabase_migrations.schema_migrations order by version`,
      ctx,
    ).catch(() => []);
    const fp = await fingerprint(ctx);
    const policies = await queryJson(STORAGE_POLICIES_SQL, ctx);
    const cronJobs = (await hasCron(ctx)) ? await queryJson(CRON_JOBS_SQL, ctx) : null;
    log(`dumping ${describeConn(cfg.pg)} (server ${serverMajor}, ${pgDump})`);

    const files = {};
    const t1 = Date.now();
    files["roles.sql.gz.age"] = await dumpTool(cfg, "pg_dumpall",
      ["--roles-only", "--role", "postgres", "--quote-all-identifier", "--no-role-passwords", "--no-comments"],
      [lineTransform(filterRolesLine)], join(partial, "roles.sql.gz.age"));
    files["schema.sql.gz.age"] = await dumpTool(cfg, "pg_dump",
      ["--schema-only", "--quote-all-identifier", "--role", "postgres", ...PLATFORM_SCHEMAS.flatMap((s) => ["--exclude-schema", s])],
      [lineTransform(filterSchemaLine)], join(partial, "schema.sql.gz.age"));
    const counter = copyCounter();
    files["data.sql.gz.age"] = await dumpTool(cfg, "pg_dump",
      ["--data-only", "--quote-all-identifier", "--role", "postgres",
        ...DATA_EXCLUDED_SCHEMAS.flatMap((s) => ["--exclude-schema", s]),
        ...DATA_EXCLUDED_TABLES.flatMap((t) => ["--exclude-table", t]),
        "--schema", "*"],
      [counter], join(partial, "data.sql.gz.age"));
    const policySql = policies.map((p) => `drop policy if exists "${p.policyname.replace(/"/g, '""')}" on storage.objects;\n${p.ddl}\n`).join("");
    files["storage-policies.sql.gz.age"] = await encryptText(cfg, policySql, join(partial, "storage-policies.sql.gz.age"));
    files["cron-jobs.sql.gz.age"] = await encryptText(cfg, (cronJobs ?? []).map((j) => `${j.ddl}\n`).join(""), join(partial, "cron-jobs.sql.gz.age"));
    const dumpMs = Date.now() - t1;

    const rowCounts = Object.fromEntries(Object.entries(counter.counts).sort(([a], [b]) => a.localeCompare(b)));
    const live = Object.fromEntries((await queryJson(liveCountsSql(Object.keys(rowCounts)), ctx)).map((r) => [r.tbl, Number(r.n)]));

    const t2 = Date.now();
    const storage = cfg.storage
      ? { included: true, ...(await backupObjects(cfg, ctx, join(cfg.dest, "objects"))) }
      : { included: false, objects: [], fetched: 0, fetchedBytes: 0 };
    const storageMs = Date.now() - t2;

    const manifest = {
      format: BACKUP_FORMAT,
      format_version: BACKUP_FORMAT_VERSION,
      run: runName,
      created_at: new Date(t0).toISOString(),
      source: { conn: describeConn(cfg.pg), server_version: server.version, server_version_num: server.num },
      tools: { pg_dump: pgDump, age: ageVersion, runner: cfg.tools.dockerImage ? `docker ${cfg.tools.dockerImage}` : cfg.tools.bindir ?? "PATH" },
      repo_commit: repoCommit(),
      migrations,
      // ST-164 (B-11): a sync cursor is a bare transaction id until the cursor
      // epoch lands; after a restore every device must re-pull from zero.
      sync_schema_present: fp.schemas.includes("sync"),
      files: Object.fromEntries(Object.entries(files).map(([f, r]) => [f, { plaintext_sha256: r.sha256, plaintext_bytes: r.bytes }])),
      row_counts: rowCounts,
      live_row_counts_after: live,
      fingerprint: fp,
      storage_policies: policies.map((p) => p.policyname),
      cron_jobs: cronJobs === null ? null : cronJobs.map(({ jobname, schedule, command, active }) => ({ jobname, schedule, command, active })),
      storage: { included: storage.included, objects: storage.objects },
      excluded: { data_schemas: DATA_EXCLUDED_SCHEMAS, data_tables: DATA_EXCLUDED_TABLES },
      timings_ms: { dump: dumpMs, storage: storageMs },
    };
    await encryptText(cfg, `${JSON.stringify(manifest, null, 2)}\n`, join(partial, "manifest.json.age"), { gzip: false });

    const complete = { run: runName, created_at: manifest.created_at, files: {} };
    for (const f of [...Object.keys(files), "manifest.json.age"]) complete.files[f] = await sha256File(join(partial, f));
    await writeFile(join(partial, "COMPLETE"), `${JSON.stringify(complete, null, 2)}\n`, { mode: 0o600 });
    await rename(partial, join(cfg.dest, runName));
    const pruned = await prune(cfg.dest, cfg.keep);

    const drift = Object.entries(rowCounts).filter(([t, n]) => live[t] !== n).map(([t, n]) => `${t} ${n}->${live[t]}`);
    return {
      status: "ok",
      run: runName,
      dest: cfg.dest,
      seconds: Math.round((Date.now() - t0) / 100) / 10,
      tables: Object.keys(rowCounts).length,
      rows: Object.values(rowCounts).reduce((a, b) => a + b, 0),
      bytes: Object.values(files).reduce((a, r) => a + r.bytes, 0),
      objects: storage.objects.length,
      objects_fetched: storage.fetched,
      objects_fetched_bytes: storage.fetchedBytes,
      changed_during_dump: drift,
      pruned,
    };
  } catch (e) {
    await rm(partial, { recursive: true, force: true });
    throw e;
  } finally {
    await unlock();
  }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  try {
    const result = await backup(config(), (s) => console.error(s));
    console.log(JSON.stringify({ at: new Date().toISOString(), ...result }));
  } catch (e) {
    console.log(JSON.stringify({ at: new Date().toISOString(), status: "error", error: e instanceof BackupError ? e.message : String(e?.stack ?? e) }));
    process.exit(1);
  }
}
