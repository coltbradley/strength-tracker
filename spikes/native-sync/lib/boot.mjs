// Boots the WHOLE real migration chain (unmodified) plus the seeds, either in
// PGlite (the repo's validation path, same shim as scripts/lib/pglite-chain.mjs)
// or in a real Postgres 16 (needed for true concurrent transactions and for
// logical replication, which PGlite cannot do). Spike SQL is applied on top.
import { readFile, readdir } from "node:fs/promises";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

export const spikeDir = join(dirname(fileURLToPath(import.meta.url)), "..");
export const root = join(spikeDir, "..", "..");

const AUTH_SHIM = `
  create schema if not exists auth;
  create table auth.users (id uuid primary key, email text);
  create function auth.uid() returns uuid
    language sql stable
    as $$ select nullif(current_setting('app.user_id', true), '')::uuid $$;
  do $$ begin
    if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
    if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
    if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
  end $$;
  alter default privileges in schema public grant execute on functions to anon, authenticated;
`;
const PLATFORM_GRANTS = `
  grant usage on schema public, auth to authenticated;
  grant select, insert, update, delete on all tables in schema public to authenticated;
  grant execute on all functions in schema auth to authenticated;
  grant usage on schema public, auth to service_role;
  grant select, insert, update, delete on all tables in schema public to service_role;
  grant execute on all functions in schema auth to service_role;
`;

export async function sqlFiles() {
  const migDir = join(root, "supabase", "migrations");
  const migrations = (await readdir(migDir)).filter((f) => f.endsWith(".sql")).sort();
  const out = [{ name: "auth-shim", sql: AUTH_SHIM }];
  for (const m of migrations) out.push({ name: m, sql: await readFile(join(migDir, m), "utf8") });
  out.push({ name: "platform-grants", sql: PLATFORM_GRANTS });
  for (const s of ["exercises.generated.sql", "exercises.curated.sql"])
    out.push({ name: s, sql: await readFile(join(root, "supabase", "seed", s), "utf8") });
  return out;
}

export async function spikeSql(names) {
  const out = [];
  for (const n of names) out.push({ name: n, sql: await readFile(join(spikeDir, "sql", n), "utf8") });
  return out;
}

/** exec(sql) adapter so the same fixtures run on PGlite and node-postgres. */
export async function bootPglite({ spike = [] } = {}) {
  const { PGlite } = await import("@electric-sql/pglite");
  const db = new PGlite();
  for (const f of [...(await sqlFiles()), ...(await spikeSql(spike))]) {
    try { await db.exec(f.sql); } catch (e) { throw new Error(`${f.name}: ${e.message}`); }
  }
  return db;
}

export const PG_ADMIN = process.env.SPIKE_PG_URL ?? "postgres://postgres@127.0.0.1:54329/postgres";

/** Fresh database in a real Postgres. Returns a pg.Client factory. */
export async function bootPg(dbname, { spike = [] } = {}) {
  const pg = (await import("pg")).default;
  const admin = new pg.Client({ connectionString: PG_ADMIN });
  await admin.connect();
  await admin.query(`select pg_drop_replication_slot(slot_name) from pg_replication_slots where database = $1 and not active`, [dbname]);
  await admin.query(`drop database if exists ${dbname} with (force)`);
  await admin.query(`create database ${dbname}`);
  await admin.end();
  const url = PG_ADMIN.replace(/\/[^/]*$/, `/${dbname}`);
  const connect = async () => { const c = new pg.Client({ connectionString: url }); await c.connect(); return c; };
  const c = await connect();
  for (const f of [...(await sqlFiles()), ...(await spikeSql(spike))]) {
    try { await c.query(f.sql); } catch (e) { throw new Error(`${f.name}: ${e.message}`); }
  }
  await c.end();
  return { url, connect };
}
