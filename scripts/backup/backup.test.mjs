// ST-189 backup and restore drill: the pure pieces, without Docker or a
// running Postgres. The dump filters, credential handling, counting and
// comparison, and the restore prelude and fingerprint SQL run against the real
// migration chain in PGlite. The end-to-end drill (a real dump restored into a
// fresh `supabase start` stack) is scripts/backup/restore-drill.mjs; its
// recorded run is in docs/deploy.md.
//
//   npm --prefix scripts ci
//   node --test scripts/backup/backup.test.mjs
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Readable, Writable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { bootChain } from "../lib/pglite-chain.mjs";
import {
  BackupError,
  DATA_EXCLUDED_SCHEMAS,
  DATA_EXCLUDED_TABLES,
  FINGERPRINT_SQL,
  STORAGE_POLICIES_SQL,
  ageRecipientArgs,
  copyCounter,
  diffCounts,
  diffFingerprint,
  filterRolesLine,
  filterSchemaLine,
  hasher,
  isLoopback,
  lineTransform,
  liveCountsSql,
  objectKey,
  pgCommand,
  pgEnvFromUrl,
  restorePrelude,
  schemaGrantsCreate,
  stamp,
} from "./lib.mjs";

/** Push `text` through a Transform in chunks of `size` bytes; collect output. */
async function through(transform, text, size) {
  const chunks = [];
  for (let i = 0; i < text.length; i += size) chunks.push(Buffer.from(text.slice(i, i + size)));
  const out = [];
  await pipeline(Readable.from(chunks), transform, new Writable({ write(c, _e, done) { out.push(c); done(); } }));
  return Buffer.concat(out).toString("utf8");
}

// --- credentials ---------------------------------------------------------------

test("a connection string becomes PG* variables; the password never reaches argv", () => {
  const env = pgEnvFromUrl("postgresql://postgres.abcd:p%40ss%20word@db.example.test:6543/postgres?sslmode=require");
  assert.deepEqual(env, {
    PGHOST: "db.example.test",
    PGPORT: "6543",
    PGUSER: "postgres.abcd",
    PGPASSWORD: "p@ss word",
    PGDATABASE: "postgres",
    PGAPPNAME: "strength-tracker-backup",
    PGSSLMODE: "require",
  });
  for (const tools of [{}, { bindir: "/opt/homebrew/opt/postgresql@17/bin/" }, { dockerImage: "public.ecr.aws/supabase/postgres:17.11.0.006" }]) {
    const { cmd, argv } = pgCommand("pg_dump", ["--schema-only", "--file", "-"], tools);
    const line = [cmd, ...argv].join(" ");
    assert.ok(!line.includes("p@ss") && !line.includes("p%40ss") && !line.includes("db.example.test"), line);
  }
  // docker passes the variables by name, so `ps` shows `-e PGPASSWORD`, not its value
  const docker = pgCommand("psql", ["-c", "select 1"], { dockerImage: "img" });
  assert.equal(docker.cmd, "docker");
  assert.ok(docker.argv.join(" ").includes("-e PGPASSWORD -e PGDATABASE"));
  assert.equal(pgCommand("psql", [], { bindir: "/usr/lib/postgresql/17/bin/" }).cmd, "/usr/lib/postgresql/17/bin/psql");
  assert.equal(pgCommand("psql", []).cmd, "psql");
});

test("a connection string that is not postgres:// is refused without echoing it", () => {
  assert.throws(() => pgEnvFromUrl("https://user:secret@example.test/db"), (e) => e instanceof BackupError && !e.message.includes("secret"));
  assert.throws(() => pgEnvFromUrl("not a url secret"), (e) => e instanceof BackupError && !e.message.includes("secret"));
  assert.equal(pgEnvFromUrl("postgres://h/x").PGPASSWORD, undefined);
  assert.equal(pgEnvFromUrl("postgres://[::1]:5433/x").PGHOST, "::1");
});

test("loopback detection (the drill and the local seeding refuse anything else)", () => {
  for (const h of ["127.0.0.1", "localhost", "::1", "[::1]"]) assert.ok(isLoopback(h), h);
  for (const h of ["db.abcd.supabase.co", "10.0.0.5", "127.0.0.2.example.test", ""]) assert.ok(!isLoopback(h), h);
});

test("age recipients: public keys only, from the list or a file", () => {
  const k1 = `age1${"q".repeat(58)}`;
  const k2 = `age1${"p".repeat(58)}`;
  assert.deepEqual(ageRecipientArgs({ recipients: `${k1}, ${k2}\n` }), ["-r", k1, "-r", k2]);
  assert.deepEqual(ageRecipientArgs({ recipientsFile: "/x/recipients.txt" }), ["-R", "/x/recipients.txt"]);
  assert.deepEqual(ageRecipientArgs({ recipients: k1, recipientsFile: "/r" }), ["-r", k1, "-R", "/r"]);
  assert.throws(() => ageRecipientArgs({}), /no age recipient/);
  // an identity pasted where the public key goes must never be accepted (or echoed whole)
  const identity = `AGE-SECRET-KEY-1${"Q".repeat(58)}`;
  assert.throws(() => ageRecipientArgs({ recipients: identity }), (e) => /not an age public key/.test(e.message) && !e.message.includes(identity));
  assert.throws(() => ageRecipientArgs({ recipients: "ssh-ed25519 AAAAC3Nza" }), /BACKUP_AGE_RECIPIENTS_FILE/);
});

// --- dump filters ----------------------------------------------------------------

test("roles filter: the project's roles and memberships, never the platform's", () => {
  const keep = [
    'CREATE ROLE "app_mutator";',
    'ALTER ROLE "anon" SET "statement_timeout" TO \'3s\';',
    'ALTER ROLE "authenticator" SET "pgrst.db_schemas" TO \'public\';',
    // 20261207010000: the restore's `ALTER ... OWNER TO app_mutator` needs it
    'GRANT "app_mutator" TO "postgres" WITH INHERIT TRUE GRANTED BY "postgres";',
    'GRANT "authenticated" TO "app_mutator" WITH INHERIT TRUE GRANTED BY "postgres";',
    "SET client_encoding = 'UTF8';",
  ];
  for (const l of keep) assert.equal(filterRolesLine(l), l, l);
  assert.equal(
    filterRolesLine('ALTER ROLE "app_mutator" WITH NOSUPERUSER INHERIT NOCREATEROLE NOCREATEDB NOLOGIN NOREPLICATION NOBYPASSRLS;'),
    'ALTER ROLE "app_mutator" WITH INHERIT NOCREATEROLE NOCREATEDB NOLOGIN NOBYPASSRLS;',
  );
  const drop = [
    "\\restrict abc",
    "\\unrestrict abc",
    "-- Roles",
    'CREATE ROLE "postgres";',
    'CREATE ROLE "supabase_admin";',
    'ALTER ROLE "authenticated" WITH NOSUPERUSER INHERIT;',
    'ALTER ROLE "cli_login_postgres" WITH LOGIN;',
    'GRANT "authenticated" TO "authenticator" WITH INHERIT TRUE GRANTED BY "supabase_admin";',
    'GRANT "pg_read_all_data" TO "postgres" GRANTED BY "supabase_admin";',
    // CREATE ROLE's implicit ADMIN grant to its creator; recreated by CREATE ROLE
    'GRANT "app_mutator" TO "postgres" WITH ADMIN OPTION, INHERIT FALSE, SET FALSE GRANTED BY "supabase_admin";',
    // a platform role absent where Realtime is off
    'GRANT SET ON PARAMETER "session_replication_role" TO "supabase_realtime_admin";',
    'GRANT ALL ON PARAMETER "pgrst.db_schemas" TO "postgres" WITH GRANT OPTION GRANTED BY "supabase_admin";',
  ];
  for (const l of drop) assert.equal(filterRolesLine(l), null, l);
});

test("schema filter: the CLI's rewrites, comments kept", () => {
  const cases = [
    ["\\restrict abc", "-- \\restrict abc"],
    ['CREATE SCHEMA "mutations";', 'CREATE SCHEMA IF NOT EXISTS "mutations";'],
    ['CREATE TABLE "public"."sets" (', 'CREATE TABLE IF NOT EXISTS "public"."sets" ('],
    ['CREATE VIEW "public"."v_live_sets" WITH (security_invoker=\'true\') AS', 'CREATE OR REPLACE VIEW "public"."v_live_sets" WITH (security_invoker=\'true\') AS'],
    ['CREATE FUNCTION "public"."app_tz"("uid" "uuid") RETURNS "text"', 'CREATE OR REPLACE FUNCTION "public"."app_tz"("uid" "uuid") RETURNS "text"'],
    ['CREATE TRIGGER "sets_guard" BEFORE INSERT ON "public"."sets"', 'CREATE OR REPLACE TRIGGER "sets_guard" BEFORE INSERT ON "public"."sets"'],
    ['CREATE EXTENSION IF NOT EXISTS "pgsodium" WITH SCHEMA "pgsodium";', 'CREATE EXTENSION IF NOT EXISTS "pgsodium";'],
    ['COMMENT ON EXTENSION "pg_cron" IS \'Job scheduler\';', '-- COMMENT ON EXTENSION "pg_cron" IS \'Job scheduler\';'],
    ['CREATE PUBLICATION "supabase_realtime" WITH (publish = \'insert\');', '-- CREATE PUBLICATION "supabase_realtime" WITH (publish = \'insert\');'],
    ['GRANT USAGE ON SCHEMA "cron" TO "postgres" WITH GRANT OPTION;', '-- GRANT USAGE ON SCHEMA "cron" TO "postgres" WITH GRANT OPTION;'],
    ['ALTER DEFAULT PRIVILEGES FOR ROLE "supabase_admin" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";', '-- ALTER DEFAULT PRIVILEGES FOR ROLE "supabase_admin" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";'],
    ["SET transaction_timeout = 0;", "-- SET transaction_timeout = 0;"],
  ];
  for (const [line, want] of cases) assert.equal(filterSchemaLine(line), want, line);
  // the app's own grants and the comment headers pass through untouched
  for (const l of [
    'GRANT ALL ON TABLE "public"."sets" TO "authenticated";',
    'REVOKE ALL ON FUNCTION "public"."export_catalogue"() FROM PUBLIC;',
    "-- Name: sets; Type: TABLE; Schema: public; Owner: postgres",
    'ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";',
  ]) assert.equal(filterSchemaLine(l), l, l);
});

test("the data dump keeps accounts and file metadata, never live credentials or Vault", () => {
  for (const s of ["vault", "net", "supabase_migrations"]) assert.ok(DATA_EXCLUDED_SCHEMAS.includes(s), s);
  for (const s of ["auth", "storage", "cron", "public"]) assert.ok(!DATA_EXCLUDED_SCHEMAS.includes(s), s);
  for (const t of ["auth.sessions", "auth.refresh_tokens", "auth.one_time_tokens", "cron.job_run_details"]) assert.ok(DATA_EXCLUDED_TABLES.includes(t), t);
  for (const t of ["auth.users", "auth.identities", "storage.objects", "storage.buckets"]) assert.ok(!DATA_EXCLUDED_TABLES.includes(t), t);
});

// --- streaming -------------------------------------------------------------------

const DATA_DUMP = [
  "SET statement_timeout = 0;",
  "COPY \"public\".\"sets\" (\"id\", \"user_id\", \"reps\") FROM stdin;",
  "a\tu\t5",
  "b\tu\t\\N",
  "c\tu\t3",
  "\\.",
  "",
  "COPY \"auth\".\"users\" (\"id\", \"email\") FROM stdin;",
  "u\tlifter@example.test",
  "\\.",
  "",
  "COPY \"public\".\"goals\" (\"id\") FROM stdin;",
  "\\.",
  "-- a COPY line inside data is data: \\.",
  "",
].join("\n");

test("COPY row counts from the dump stream, at any chunk boundary", async () => {
  for (const size of [1, 7, 64, DATA_DUMP.length]) {
    const c = copyCounter();
    const out = await through(c, DATA_DUMP, size);
    assert.equal(out, DATA_DUMP, `chunk ${size}: the stream passes through unchanged`);
    assert.deepEqual(c.counts, { "public.sets": 3, "auth.users": 1, "public.goals": 0 }, `chunk ${size}`);
  }
});

test("line filters see whole lines at any chunk boundary; a dropped line leaves no gap", async () => {
  const text = "keep 1\ndrop me\nkeep 2\nlast without newline";
  for (const size of [1, 3, 100]) {
    const out = await through(lineTransform((l) => (l.startsWith("drop") ? null : l.toUpperCase())), text, size);
    assert.equal(out, "KEEP 1\nKEEP 2\nLAST WITHOUT NEWLINE\n", `chunk ${size}`);
  }
});

test("the plaintext hash is the hash of the bytes that went past", async () => {
  const h = hasher();
  const out = await through(h, DATA_DUMP, 5);
  assert.equal(out, DATA_DUMP);
  assert.deepEqual(h.result(), { sha256: createHash("sha256").update(DATA_DUMP).digest("hex"), bytes: Buffer.byteLength(DATA_DUMP) });
});

// --- comparison --------------------------------------------------------------------

test("count and fingerprint differences read as lines", () => {
  assert.deepEqual(diffCounts({ "public.sets": 3, "public.goals": 1 }, { "public.sets": 3, "public.goals": 1 }), []);
  assert.deepEqual(diffCounts({ "public.sets": 3, "public.goals": 1 }, { "public.sets": 2, "public.extra": 0 }), [
    "public.extra: dump absent, restored 0",
    "public.goals: dump 1, restored absent",
    "public.sets: dump 3, restored 2",
  ]);
  const fp = { tables: ["public.sets rls"], views: ["public.v_live_sets invoker"] };
  assert.deepEqual(diffFingerprint(fp, structuredClone(fp)), []);
  assert.deepEqual(diffFingerprint(fp, { tables: ["public.sets"], views: ["public.v_live_sets invoker"] }), [
    "tables: missing public.sets rls",
    "tables: unexpected public.sets",
  ]);
  assert.deepEqual(diffFingerprint(fp, { tables: [] }, ["views"]), ["views: missing public.v_live_sets invoker"]);
});

test("schema CREATE grants are read from the normalised ACL lines", () => {
  const acls = [
    "schema mutations owner=postgres =U,app_mutator=UC,postgres=UC",
    "schema public owner=pg_database_owner =U,pg_database_owner=UC",
  ];
  assert.equal(schemaGrantsCreate(acls, "mutations", "app_mutator"), true);
  assert.equal(schemaGrantsCreate(acls, "mutations", "anon"), false);
  assert.equal(schemaGrantsCreate(acls, "public", "app_mutator"), false);
  assert.equal(schemaGrantsCreate(acls, "public", "pg_database_owner"), true);
  assert.equal(schemaGrantsCreate(acls, "absent", "app_mutator"), false);
});

test("Storage objects are keyed by content identity; run folders sort by time", () => {
  const o = { bucket: "activity-files", name: "u/abc.fit", etag: '"e1"', size: 10 };
  assert.match(objectKey(o), /^[0-9a-f]{64}$/);
  assert.equal(objectKey(o), objectKey({ ...o }));
  assert.notEqual(objectKey(o), objectKey({ ...o, etag: '"e2"' }), "a rewritten object is stored again");
  assert.notEqual(objectKey(o), objectKey({ ...o, name: "u/abd.fit" }));
  assert.equal(stamp(new Date("2026-12-08T03:41:07.123Z")), "2026-12-08T03-41-07Z");
});

// --- against the real schema (PGlite) ------------------------------------------------

let db;
before(async () => {
  ({ db } = await bootChain({ platformTableGrants: true }));
});
after(async () => {
  await db?.close();
});

const rows = async (sql) => (await db.query(sql)).rows;

test("every fingerprint query runs on the migrated schema and sees the app", async () => {
  const fp = {};
  for (const [k, sql] of Object.entries(FINGERPRINT_SQL)) fp[k] = (await rows(sql)).map((r) => r.k);
  assert.ok(fp.schemas.includes("public") && fp.schemas.includes("mutations"), fp.schemas.join(","));
  assert.ok(fp.tables.includes("public.sets rls"));
  assert.ok(fp.views.includes("public.v_live_sets invoker"));
  assert.ok(fp.functions.includes("public.export_catalogue()"), "the export catalogue is SECURITY INVOKER");
  assert.ok(fp.roles.includes("app_mutator"));
  assert.ok(fp.acls.some((l) => l.startsWith("func public.export_catalogue() owner=")));
  // the grantor is normalised away
  assert.ok(fp.acls.every((l) => !/=[a-zA-Z*]+\//.test(l)), fp.acls.find((l) => /=[a-zA-Z*]+\//.test(l)));
  const exportAcl = fp.acls.find((l) => l.startsWith("func public.export_catalogue() owner="));
  assert.ok(!/(^| |,)anon=/.test(exportAcl) && !/(^| |,)=X/.test(exportAcl) && /authenticated=X/.test(exportAcl), exportAcl);
  await rows(STORAGE_POLICIES_SQL);
});

test("live counts are exact per table", async () => {
  const got = await rows(liveCountsSql(["public.sets", "public.goals"]));
  assert.deepEqual(got.map((r) => r.tbl), ["public.sets", "public.goals"]);
  assert.deepEqual(await rows(liveCountsSql([])), []);
});

test("the restore prelude clears a new project's default grants and leaves CREATE as the source had it", async () => {
  const fpSource = { schemas: [], acls: [], roles: [] };
  for (const [k, sql] of Object.entries({ schemas: FINGERPRINT_SQL.schemas, acls: FINGERPRINT_SQL.acls, roles: FINGERPRINT_SQL.roles }))
    fpSource[k] = (await rows(sql)).map((r) => r.k);
  // A new project's postgres hands every new function to anon by default.
  await db.exec(`
    alter default privileges for role postgres in schema public grant execute on functions to anon;
    alter default privileges for role postgres grant select on tables to anon;`);
  const before = await rows(`select count(*)::int as n from pg_default_acl a, aclexplode(a.defaclacl) x
                               where a.defaclrole = 'postgres'::regrole and x.grantee = 'anon'::regrole`);
  assert.ok(before[0].n >= 2);

  const { before: pre, after: post } = restorePrelude(fpSource);
  await db.exec(pre);
  const anonDefaults = await rows(`select count(*)::int as n from pg_default_acl a, aclexplode(a.defaclacl) x
                                    where a.defaclrole = 'postgres'::regrole and x.grantee = 'anon'::regrole`);
  assert.equal(anonDefaults[0].n, 0, "no default grant to anon survives into the restore");
  const during = await rows(`select has_schema_privilege('app_mutator', 'public', 'create') as ok`);
  assert.equal(during[0].ok, true, "ALTER ... OWNER TO app_mutator needs CREATE while the schema loads");
  await db.exec(post);
  const fpAfter = (await rows(FINGERPRINT_SQL.acls)).map((r) => r.k).filter((l) => l.startsWith("schema "));
  assert.deepEqual(fpAfter, fpSource.acls.filter((l) => l.startsWith("schema ")), "schema grants end as the source had them");
});

// --- age, when installed (the backup host always has it) ------------------------------

const hasAge = spawnSync("age", ["--version"]).status === 0 && spawnSync("age-keygen", ["--help"]).status !== null;

test("age round trip: encrypted to the public key, readable only with the identity", { skip: !hasAge && "age is not installed" }, async () => {
  const dir = await mkdtemp(join(tmpdir(), "backup-age-test-"));
  try {
    const keygen = spawnSync("age-keygen", ["-o", join(dir, "identity.txt")], { encoding: "utf8" });
    assert.equal(keygen.status, 0, keygen.stderr);
    const pub = keygen.stderr.match(/age1[0-9a-z]{58}/)[0];
    const other = spawnSync("age-keygen", ["-o", join(dir, "other.txt")], { encoding: "utf8" });
    assert.equal(other.status, 0);
    await writeFile(join(dir, "plain.sql"), DATA_DUMP);
    const enc = spawnSync("age", [...ageRecipientArgs({ recipients: pub }), "-o", join(dir, "data.sql.age"), join(dir, "plain.sql")]);
    assert.equal(enc.status, 0, String(enc.stderr));
    const cipher = await readFile(join(dir, "data.sql.age"));
    assert.ok(!cipher.includes(Buffer.from("lifter@example.test")));
    const dec = spawnSync("age", ["-d", "-i", join(dir, "identity.txt"), join(dir, "data.sql.age")]);
    assert.equal(dec.status, 0, String(dec.stderr));
    assert.equal(dec.stdout.toString("utf8"), DATA_DUMP);
    const wrong = spawnSync("age", ["-d", "-i", join(dir, "other.txt"), join(dir, "data.sql.age")]);
    assert.notEqual(wrong.status, 0, "another identity cannot read it");
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});
