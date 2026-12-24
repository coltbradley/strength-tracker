// Supabase stops granting new public tables to its API roles (discussion 45329,
// existing projects from 2026-10-30). The schema must not depend on whether, or
// when, that reached a project: 20261222950000 names every grant, and this
// runs the chain under each history and compares what the roles end up with.
//
//   old       the defaults every earlier migration was written under
//   none      no default privileges at all, functions included
//   part way  the old defaults, then Supabase's own SQL before 20261206000000,
//             the first migration committed after 2026-10-30
import assert from "node:assert/strict";
import { before, test } from "node:test";
import { bootChain } from "./lib/pglite-chain.mjs";

const GRANTS = "20261222950000_explicit_grants.sql";
const CUTOFF = "20261206000000";
const ROLES = ["authenticated", "service_role"];
const DML = ["SELECT", "INSERT", "UPDATE", "DELETE"];
// RLS with no policy: the default let authenticated ask and see nothing. The
// migration does not write that down as a grant.
const NO_POLICY = ["ingest_devices", "integration_credentials", "integration_tokens", "mcp_tokens", "push_config"];

const SUPABASE_CHANGE = `
  alter default privileges in schema public revoke select, insert, update, delete on tables from anon, authenticated, service_role;
  alter default privileges in schema public revoke usage, select on sequences from anon, authenticated, service_role;`;
const NO_DEFAULTS = `
  alter default privileges in schema public revoke all on tables from anon, authenticated, service_role;
  alter default privileges in schema public revoke all on sequences from anon, authenticated, service_role;
  alter default privileges in schema public revoke execute on functions from anon, authenticated, service_role;`;

/** {"r sets": ["authenticated SELECT", ...]}: what each role can really do. */
async function relations(db, roles = ROLES, privileges = DML) {
  const { rows } = await db.query(
    `select c.relkind::text || ' ' || c.relname as name,
            array(select r || ' ' || p from unnest($1::text[]) r, unnest($2::text[]) p
                   where case when c.relkind = 'S' then p in ('SELECT', 'UPDATE') and has_sequence_privilege(r, c.oid, p)
                              else has_table_privilege(r, c.oid, p) end order by 1) as held
       from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'f', 'S')`,
    [roles, privileges]);
  return Object.fromEntries(rows.map((r) => [r.name, r.held]));
}
/** EXECUTE granted BY NAME: every function starts out callable by PUBLIC, which would hide a missing grant. */
async function functions(db, roles = ROLES) {
  const { rows } = await db.query(
    `select 'f ' || p.oid::regprocedure::text as name,
            array(select a.grantee::regrole::text || ' EXECUTE' from aclexplode(p.proacl) a
                   where a.grantee <> 0 and a.grantee::regrole::text = any ($1::text[]) order by 1) as held
       from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prorettype <> 'trigger'::regtype`, [roles]);
  return Object.fromEntries(rows.map((r) => [r.name, r.held]));
}
const grants = async (db) => ({ ...await relations(db), ...await functions(db) });

/** The old-default grants, less what the migration leaves out on purpose. */
const intended = (old) => Object.fromEntries(Object.entries(old).map(([name, held]) =>
  [name, NO_POLICY.includes(name.slice(2)) ? held.filter((g) => !g.startsWith("authenticated ")) : held]));
/** One line per object whose grants differ. */
function differences(want, got) {
  return [...new Set([...Object.keys(want), ...Object.keys(got)])].sort().flatMap((name) => {
    const missing = (want[name] ?? []).filter((g) => !got[name]?.includes(g));
    const extra = (got[name] ?? []).filter((g) => !want[name]?.includes(g));
    return missing.length || extra.length
      ? [`${name}: missing [${missing.join(", ")}] extra [${extra.join(", ")}]`] : [];
  });
}
/** Every ACL as sorted entries; Postgres does not keep their order. */
const acls = async (db) => (await db.query(
  `select name, array(select a::text from unnest(acl) a order by 1) as acl from (
     select 'r ' || relname as name, relacl as acl from pg_class where relnamespace = 'public'::regnamespace and relkind <> 'i'
     union all select 'f ' || oid::regprocedure::text, proacl from pg_proc where pronamespace = 'public'::regnamespace
     union all select 'c ' || attrelid::regclass::text || '.' || attname, attacl from pg_attribute
       where attacl is not null and attrelid in (select oid from pg_class where relnamespace = 'public'::regnamespace)
   ) x order by name`)).rows;

const world = {};
/** The chain with `change` applied before the first migration at or after `from`. */
async function history(key, { from = "", change = null, skip = false } = {}) {
  let changed = false;
  const w = world[key] = {};
  w.db = (await bootChain({ platformTableGrants: true, beforeMigration: async (db, file) => {
    if (change && !changed && file >= from) { await db.exec(change); changed = true; }
    if (file === GRANTS) {
      if (skip) return false;
      w.before = await acls(db);
      w.anonBefore = [await relations(db, ["anon"], [...DML, "TRUNCATE", "REFERENCES", "TRIGGER"]), await functions(db, ["anon"])];
    }
    if (w.before && !w.after && file > GRANTS) w.after = await acls(db);
    return true;
  } })).db;
  if (w.before) w.after ??= await acls(w.db);
}

before(async () => {
  // Two at a time: each is a whole database in this process.
  await Promise.all([history("old"), history("none", { change: NO_DEFAULTS })]);
  await Promise.all([
    history("part", { from: CUTOFF, change: SUPABASE_CHANGE }),
    history("noneWithout", { change: NO_DEFAULTS, skip: true }),
  ]);
});

const HELP = "\nA migration that creates a table, view or callable function in public grants it by name to " +
  "authenticated and/or service_role (docs/rules/database.md, \"Explicit grants\").";

test("with no default privileges, the roles end up with exactly what the old defaults gave them", async () => {
  const diff = differences(intended(await grants(world.old.db)), await grants(world.none.db));
  assert.deepEqual(diff, [], diff.join("\n") + HELP);
});

test("with Supabase's change landing part way, the same", async () => {
  const want = intended(await grants(world.old.db)), got = await grants(world.part.db);
  // Tables older than the change keep the default grant they were made with.
  for (const t of NO_POLICY) if (got[`r ${t}`].some((g) => g.startsWith("authenticated "))) want[`r ${t}`] = (await grants(world.old.db))[`r ${t}`];
  const diff = differences(want, got);
  assert.deepEqual(diff, [], diff.join("\n") + HELP);
});

test("without the migration that fails: the comparison sees the missing grants", async () => {
  const diff = differences(intended(await grants(world.old.db)), await grants(world.noneWithout.db));
  for (const name of ["r sets", "r zone_sets", "v v_live_sets", "f apply_mutation(jsonb)"]) {
    assert.ok(diff.some((d) => d.startsWith(`${name}: missing [`)), `${name} is reported`);
  }
});

test("where the grants are already there, the migration changes no ACL at all", () => {
  assert.ok(world.old.before.length > 300);
  assert.deepEqual(world.old.after, world.old.before);
});

test("anon gains nothing, under any history", async () => {
  for (const key of ["old", "none", "part"]) {
    const { db, anonBefore } = world[key];
    const held = [await relations(db, ["anon"], [...DML, "TRUNCATE", "REFERENCES", "TRIGGER"]), await functions(db, ["anon"])];
    // Objects made after the migration are not its doing.
    for (const i of [0, 1]) for (const [name, was] of Object.entries(anonBefore[i])) {
      if (held[i][name]) assert.deepEqual(held[i][name].filter((g) => !was.includes(g)), [], `${key}: ${name}`);
    }
  }
});

test("a grant is safe to make: every table has RLS, every view is security_invoker, and the exceptions have no policy", async () => {
  const { rows } = await world.old.db.query(
    `select c.relname from pg_class c where c.relnamespace = 'public'::regnamespace and (
       (c.relkind in ('r', 'p') and not c.relrowsecurity)
       or (c.relkind = 'v' and not coalesce(c.reloptions && array['security_invoker=true', 'security_invoker=on'], false))
       or c.relkind in ('m', 'f'))`);
  assert.deepEqual(rows, []);
  const open = await world.old.db.query(
    `select c.relname from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
        and has_table_privilege('authenticated', c.oid, 'SELECT')
        and not exists (select 1 from pg_policy p where p.polrelid = c.oid) order by 1`);
  assert.deepEqual(open.rows.map((r) => r.relname), NO_POLICY, "a table with no policy grants authenticated nothing");
});

test("the migration refuses to run over a table without RLS or a view that is not security_invoker", async () => {
  const { readFile } = await import("node:fs/promises");
  const { root } = await import("./lib/pglite-chain.mjs");
  const sql = await readFile(`${root}/supabase/migrations/${GRANTS}`, "utf8");
  const { db } = world.noneWithout;
  for (const [make, name] of [["create table open_table (id int)", "open_table"], ["create view open_view as select 1 as x", "open_view"]]) {
    await db.exec(`begin; ${make}`);
    await assert.rejects(db.exec(sql), new RegExp(`refusing to grant.*${name}`));
    await db.exec("rollback");
  }
});

test("a later migration that creates an object without grants is caught; with grants it passes", async () => {
  const both = [world.old.db, world.none.db];
  const run = async (sql) => {
    for (const db of both) await db.exec(`begin; ${sql}`);
    const diff = differences(intended(await grants(both[0])), await grants(both[1]));
    for (const db of both) await db.exec("rollback");
    return diff.map((d) => d.split(":")[0]);
  };
  const make = `create table later_t (id int); create view later_v with (security_invoker = true) as select * from later_t;
    create function later_f() returns int language sql as 'select 1';`;
  assert.deepEqual(await run(make), ["f later_f()", "r later_t", "v later_v"]);
  assert.deepEqual(await run(`${make}
    grant select, insert, update, delete on later_t, later_v to authenticated, service_role;
    grant execute on function later_f() to authenticated, service_role;`), []);
  assert.deepEqual(await run(`create table later_t (id int); revoke all on later_t from authenticated;
    grant select, insert, update, delete on later_t to service_role;`), [], "service-role only is fine when it is said");
});
