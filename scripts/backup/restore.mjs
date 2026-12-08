#!/usr/bin/env node
// A REAL restore (ST-189): put a backup into a NEW, empty Supabase project when
// the original is lost. It runs the same restore code the drill runs
// (restore-drill.mjs restoreDatabase / analyze / restoreObjects), so the
// monthly drill is what tests it. Runbook: docs/deploy.md, "Restoring for real".
//
//   RESTORE_DB_URL=postgresql://postgres.<new-ref>:<password>@<pooler-host>:5432/postgres \
//   RESTORE_STORAGE_URL=https://<new-ref>.supabase.co \
//   RESTORE_STORAGE_KEY=<the new project's secret key> \
//   BACKUP_AGE_IDENTITY=/path/to/identity.key \
//   node scripts/backup/restore.mjs --backup <BACKUP_DEST or a run folder> --confirm <db host>
//
//   --confirm <host>   the target database's host, typed out: the restore
//                      refuses to run without it matching RESTORE_DB_URL
//   RESTORE_STORAGE=skip  restore the database only. Its storage.objects rows
//                      (file metadata) come back with the data, so until the
//                      files follow, downloads of them fail.
//   --files-only       then upload the files into the restored project (an
//                      upsert of the same bytes, checked by sha256)
//   PG_BINDIR / PG_DOCKER_IMAGE / AGE   as for backup.mjs
//
// It refuses a target that is not empty (any public table, auth user or
// Storage object), and it never connects to anything but the target given.
// The connection string is split into PG* variables, never argv.
import { BackupError, diffCounts, liveCountsSql, pgEnvFromUrl, queryJson } from "./lib.mjs";
import { analyze, locateRun, readManifest, restoreDatabase, restoreObjects, verifyRun } from "./restore-drill.mjs";

function parseArgs(argv) {
  const a = {};
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    const v = () => {
      if (i + 1 >= argv.length) throw new BackupError(`${k} needs a value`);
      return argv[++i];
    };
    if (k === "--backup") a.backup = v();
    else if (k === "--identity") a.identity = v();
    else if (k === "--confirm") a.confirm = v();
    else if (k === "--files-only") a.filesOnly = true;
    else throw new BackupError(`unknown argument ${k}`);
  }
  a.identity = a.identity ?? process.env.BACKUP_AGE_IDENTITY;
  if (!a.backup) throw new BackupError("--backup <run folder or destination> is required");
  if (!a.identity) throw new BackupError("no age identity: --identity <file> or BACKUP_AGE_IDENTITY");
  return a;
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const e = process.env;
  if (!e.RESTORE_DB_URL) throw new BackupError("RESTORE_DB_URL is not set (the NEW project's connection string)");
  const env = pgEnvFromUrl(e.RESTORE_DB_URL);
  if (args.confirm !== env.PGHOST) throw new BackupError(`--confirm must be the target database host (${env.PGHOST}); this writes to it`);
  const storage = e.RESTORE_STORAGE === "skip" ? null : { url: (e.RESTORE_STORAGE_URL ?? "").replace(/\/$/, ""), key: e.RESTORE_STORAGE_KEY };
  if (storage && (!storage.key || !/^(https:\/\/|http:\/\/(127\.0\.0\.1|localhost)(:|\/|$))/.test(storage.url)))
    throw new BackupError("RESTORE_STORAGE_URL (https) and RESTORE_STORAGE_KEY are needed for the raw files, or RESTORE_STORAGE=skip");
  const tools = { bindir: e.PG_BINDIR, dockerImage: e.PG_DOCKER_IMAGE };
  const age = e.AGE || "age";
  const ctx = { env, tools };
  const t0 = Date.now();
  const log = (s) => console.error(s);

  const { run: runDir, store } = await locateRun(args.backup);
  const { bad } = await verifyRun(runDir);
  if (bad.length) throw new BackupError(`backup files are damaged (${bad.join(", ")}); not restoring`);
  const manifest = await readManifest(runDir, args.identity, age);
  log(`restoring ${runDir} (taken ${manifest.created_at}) into ${env.PGUSER}@${env.PGHOST}:${env.PGPORT}/${env.PGDATABASE}`);

  const [target] = await queryJson(
    `select current_setting('server_version_num')::int as v,
            (select count(*) from pg_tables where schemaname = 'public')::int as tables,
            (select count(*) from auth.users)::int as users,
            (select count(*) from storage.objects)::int as objects`, ctx);
  const sourceMajor = Math.floor(manifest.source.server_version_num / 10000);
  if (Math.floor(target.v / 10000) < sourceMajor) throw new BackupError(`the target runs Postgres ${Math.floor(target.v / 10000)}; the backup is from ${sourceMajor}`);
  if (args.filesOnly) {
    if (!storage) throw new BackupError("--files-only needs RESTORE_STORAGE_URL and RESTORE_STORAGE_KEY");
    if (target.tables === 0) throw new BackupError("--files-only is for a project whose database is already restored; this one is empty");
  } else if (target.tables + target.users + target.objects > 0) {
    throw new BackupError(`the target is not empty (${target.tables} public tables, ${target.users} users, ${target.objects} objects); restore only into a new project`);
  }

  if (!args.filesOnly) {
    log("database: one transaction (roles, schema, data, Storage policies, cron jobs, migration history)");
    await restoreDatabase({ runDir, manifest, identity: args.identity, age, env, tools });
    log("analyze");
    await analyze({ env, tools });
  }
  if (storage) {
    log(`storage: ${manifest.storage?.objects?.length ?? 0} objects`);
    await restoreObjects({ store, manifest, identity: args.identity, age, apiUrl: storage.url, key: storage.key });
  }

  const tables = Object.keys(manifest.row_counts);
  const restored = Object.fromEntries((await queryJson(liveCountsSql(tables), ctx)).map((r) => [r.tbl, Number(r.n)]));
  const diffs = diffCounts(manifest.row_counts, restored);
  const out = {
    status: diffs.length ? "counts_differ" : "ok",
    run: runDir,
    seconds: Math.round((Date.now() - t0) / 100) / 10,
    tables: tables.length,
    rows: Object.values(restored).reduce((a, b) => a + b, 0),
    objects: storage ? manifest.storage?.objects?.length ?? 0 : "skipped",
    count_differences: diffs,
    next: [
      "re-enter the Vault secrets (docs/deploy.md, Restoring for real)",
      "deploy the Edge Functions and set their secrets on the new project",
      "point the PWA build and MCP clients at the new project URL and keys",
      "everyone signs in again",
      ...(manifest.sync_schema_present ? ["run select sync.rebase('<which backup, when, why>') before the native apps reconnect (B-11, docs/deploy.md Rollback)"] : []),
    ],
  };
  console.log(JSON.stringify(out));
  process.exit(diffs.length ? 1 : 0);
}

main().catch((err) => {
  console.error(err instanceof BackupError ? `restore: ${err.message}` : err);
  process.exit(1);
});
