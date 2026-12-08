#!/usr/bin/env node
// Seed the repo's LOCAL `supabase start` stack so it looks like production
// for the restore drill (ST-189). Never against a hosted project: it refuses
// any non-loopback stack and writes sets and sessions directly, which no app
// path may do.
//
//   supabase start && supabase db reset     # an empty local stack
//   node scripts/backup/seed-drill-source.mjs
//
// What it writes:
//   - the view-perf dataset (scripts/view-perf.mjs seedDataset): two lifters
//     with three years each (~30,000 sets) in two time zones, and eight
//     lighter ones, across plans, the training record, check-ins, symptoms,
//     activities, coach usage and memory;
//   - the two export-fixture lifters (scripts/export/two-lifters.fixture.sql),
//     with a row in every table the personal export reads;
//   - raw activity files in Storage for the fixture lifters and for 20
//     activities of each main lifter, at <user_id>/<sha256>.fit, as the
//     endurance sync stores them.
// The helper schemas both seeds create are dropped at the end, so the source
// has only what production has.
import { readFile } from "node:fs/promises";
import { createHash } from "node:crypto";
import { join } from "node:path";
import { BackupError, pgCommand, pgEnvFromUrl, queryJson, run } from "./lib.mjs";
import { FIXTURE_LIFTERS, stackStatus, uploadObject } from "./local-stack.mjs";
import { root } from "../lib/pglite-chain.mjs";
import { seedDataset, MAIN_USERS, NOISE_USERS } from "../view-perf.mjs";

const tools = { bindir: process.env.PG_BINDIR, dockerImage: process.env.PG_DOCKER_IMAGE };

async function main() {
  const status = await stackStatus(root);
  const env = pgEnvFromUrl(status.DB_URL);
  const ctx = { env, tools };
  const psql = async (sql) => {
    const { cmd, argv } = pgCommand("psql", ["-X", "-q", "-v", "ON_ERROR_STOP=1", "-f", "-"], tools);
    await run(cmd, argv, { env, input: sql });
  };

  const [{ n }] = await queryJson(`select count(*)::int as n from public.sets`, ctx);
  if (n > 0) throw new BackupError(`the local stack already has ${n} sets; run \`supabase db reset\` first`);

  const t0 = Date.now();
  // view-perf seeds through a db.exec/db.query pair; give it psql. Its seed
  // sets app.user_id (PGlite's auth.uid() shim); Supabase reads the JWT
  // claims, so set both.
  const adapter = {
    exec: (sql) =>
      psql(sql.replace(/select set_config\('app\.user_id', '([0-9a-f-]{36})', true\);/g,
        (m, id) => `${m}\nselect set_config('request.jwt.claims', '{"sub":"${id}","role":"authenticated"}', true);`)),
    query: async (sql) => ({ rows: await queryJson(sql, ctx) }),
  };
  const counts = await seedDataset(adapter, { users: [...MAIN_USERS, ...NOISE_USERS], log: (s) => console.error(s) });
  console.error(`view-perf dataset: ${JSON.stringify(counts)}`);

  await psql(await readFile(join(root, "scripts", "export", "two-lifters.fixture.sql"), "utf8"));
  await psql(Object.entries(FIXTURE_LIFTERS).map(([tag, id]) => `select export_fixture.seed('${id}', '${tag}');`).join("\n"));

  // Raw files: the fixture lifters' activities already name a path; give 20
  // activities of each main lifter one too, then upload deterministic bytes.
  for (const u of MAIN_USERS) {
    await psql(`
      update activities a set raw_file_path = a.user_id || '/' || encode(sha256(convert_to('fit-' || a.id, 'UTF8')), 'hex') || '.fit',
                              raw_sha256 = encode(sha256(convert_to('fit-' || a.id, 'UTF8')), 'hex')
       where a.id in (select id from activities where user_id = '${u.id}' and raw_file_path is null order by started_at limit 20);`);
  }
  const files = await queryJson(`select id, raw_file_path from activities where raw_file_path is not null order by raw_file_path`, ctx);
  let bytes = 0;
  for (const f of files) {
    // ~40 KB of bytes that hash differently per activity, like a real FIT file
    const seed = createHash("sha256").update(f.id).digest();
    const body = Buffer.alloc(40 * 1024 + (seed[0] << 4));
    for (let i = 0; i < body.length; i++) body[i] = seed[i % 32] ^ (i & 0xff);
    await uploadObject(status.API_URL, status.SECRET_KEY ?? status.SERVICE_ROLE_KEY, "activity-files", f.raw_file_path, body);
    bytes += body.length;
  }
  console.error(`storage: ${files.length} raw files, ${bytes} bytes`);

  await psql(`drop schema if exists perf_seed cascade; drop schema if exists export_fixture cascade; analyze;`);
  const [totals] = await queryJson(
    `select (select count(*) from auth.users)::int users, (select count(*) from sets)::int sets,
            (select count(*) from sessions)::int sessions, (select count(*) from activities)::int activities,
            (select count(*) from storage.objects)::int objects`,
    ctx,
  );
  console.log(JSON.stringify({ status: "ok", seconds: Math.round((Date.now() - t0) / 100) / 10, ...totals }));
}

if (import.meta.url === `file://${process.argv[1]}`)
  main().catch((e) => {
    console.error(e instanceof BackupError ? `seed-drill-source: ${e.message}` : e);
    process.exit(1);
  });
