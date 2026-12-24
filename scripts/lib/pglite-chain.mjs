// Boots PGlite with the Supabase platform pieces shimmed and the WHOLE real
// migration chain applied, unmodified. validate-db.mjs does the same inline
// (it predates this helper and also loads the seed and fixtures); anything
// that only needs the schema and its triggers imports this instead.
import { readFile, readdir } from "node:fs/promises";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { PGlite } from "@electric-sql/pglite";

export const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");

// `platformTableGrants` also models Supabase's default TABLE privileges
// (anon, authenticated and service_role get every table in public), granted
// through default privileges BEFORE the migrations run, so a migration that
// revokes a table from authenticated keeps that revoke, as it does on the
// platform. Off by default: existing callers need only the schema.
// `beforeMigration(db, file)` runs before each one; returning false skips it.
export async function bootChain({ platformTableGrants = false, beforeMigration = async () => true } = {}) {
  const db = new PGlite();
  await db.exec(`
    create schema auth;
    create table auth.users (id uuid primary key, email text);
    create function auth.uid() returns uuid
      language sql stable
      as $$ select nullif(current_setting('app.user_id', true), '')::uuid $$;
    create role authenticated login;
    create role anon login;
    create role service_role nologin bypassrls;
    alter default privileges in schema public grant execute on functions to anon, authenticated;
  `);
  if (platformTableGrants) {
    await db.exec(`
      grant usage on schema public to anon, authenticated, service_role;
      grant usage on schema auth to authenticated, service_role;
      grant execute on all functions in schema auth to anon, authenticated, service_role;
      grant select on auth.users to service_role;
      alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
      alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
      alter default privileges in schema public grant execute on functions to service_role;
    `);
  }
  const migDir = join(root, "supabase", "migrations");
  const migrations = (await readdir(migDir)).filter((f) => f.endsWith(".sql")).sort();
  if (migrations.length === 0) throw new Error("no migrations found");
  for (const m of migrations) {
    if (await beforeMigration(db, m) === false) continue;
    await db.exec(await readFile(join(migDir, m), "utf8"));
  }
  return { db, migrations };
}
