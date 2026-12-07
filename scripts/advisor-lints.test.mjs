// The Supabase performance advisor's two schema lints, run against the
// replayed migration chain, so a new table or policy cannot quietly bring the
// warnings back (ST-82).
//
//   npm --prefix scripts ci && node --test scripts/advisor-lints.test.mjs
//
// - lint 0001 unindexed_foreign_keys: every foreign key has an index whose
//   leading columns are the key's columns, in the key's order. The query is
//   the advisor's own, restricted to schema public.
// - lint 0003 auth_rls_initplan: no policy calls auth.uid() / auth.jwt() /
//   auth.role() / current_setting() per row; each is wrapped as
//   (select auth.uid()) so it runs once per statement.
//
// And the proof that 20261207051000 changed no policy's meaning: boot the
// chain WITHOUT that migration, then WITH it, and require every policy to be
// identical (name, table, command, roles, permissive) and every expression to
// be identical once the (select ...) wrapper is taken off again.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import { join } from "node:path";
import { PGlite } from "@electric-sql/pglite";
import { bootChain, root } from "./lib/pglite-chain.mjs";

const INITPLAN_MIGRATION = "20261207051000_rls_initplan_select_auth_uid.sql";
const FOLLOWUP_MIGRATION = "20261207054000_initplan_and_fk_indexes_followup.sql";

let db;
before(async () => {
  ({ db } = await bootChain());
});
after(async () => {
  await db?.close();
});

const POLICIES = `select tablename, policyname, cmd, permissive, roles::text roles, qual, with_check
                  from pg_policies where schemaname = 'public' order by tablename, policyname`;

test("lint 0001: no unindexed foreign keys in public", async () => {
  const rows = (
    await db.query(`
      with foreign_keys as (
        select cl.relname as table_name, cl.oid as table_oid, ct.conname as fkey_name, ct.conkey as col_attnums
        from pg_catalog.pg_constraint ct
        join pg_catalog.pg_class cl on ct.conrelid = cl.oid
        left join pg_catalog.pg_depend d on d.objid = cl.oid and d.deptype = 'e'
        where ct.contype = 'f' and d.objid is null and cl.relnamespace = 'public'::regnamespace
      ),
      index_ as (
        select pi.indrelid as table_oid, indexrelid::regclass as index_,
               string_to_array(indkey::text, ' ')::smallint[] as col_attnums
        from pg_catalog.pg_index pi
        where indisvalid
      )
      select fk.table_name, fk.fkey_name
      from foreign_keys fk
      left join index_ idx
        on fk.table_oid = idx.table_oid
       and fk.col_attnums = idx.col_attnums[1:array_length(fk.col_attnums, 1)]
      where idx.index_ is null
      order by 1, 2`)
  ).rows;
  assert.deepEqual(rows, [], `unindexed foreign keys: ${rows.map((r) => `${r.table_name}.${r.fkey_name}`).join(", ")}`);
});

test("lint 0003: no policy re-evaluates auth.uid() per row", async () => {
  // The advisor's test: the expression mentions the function and does not
  // contain the wrapped form. Stricter here: EVERY occurrence must be wrapped,
  // so a policy cannot pass by wrapping one call and leaving another bare.
  const bare = /(?<!select )\b(auth\.(uid|jwt|role)\(\)|current_setting\()/i;
  const offenders = (await db.query(POLICIES)).rows.filter((p) => bare.test(p.qual ?? "") || bare.test(p.with_check ?? ""));
  assert.deepEqual(
    offenders.map((p) => `${p.tablename}.${p.policyname}`),
    [],
    "wrap auth.uid() as (select auth.uid()) in these policies",
  );
});

test("20261207051000 and its follow-up change no policy's meaning", async () => {
  // Rebuild the chain without the initplan migration (and anything after it).
  const pre = new PGlite();
  try {
    await pre.exec(`
      create schema auth;
      create table auth.users (id uuid primary key, email text);
      create function auth.uid() returns uuid language sql stable
        as $$ select nullif(current_setting('app.user_id', true), '')::uuid $$;
      create role authenticated login;
      create role anon login;
      create role service_role nologin bypassrls;
      alter default privileges in schema public grant execute on functions to anon, authenticated;
    `);
    const migDir = join(root, "supabase", "migrations");
    const all = (await readdir(migDir)).filter((f) => f.endsWith(".sql")).sort();
    assert.ok(all.includes(INITPLAN_MIGRATION), `${INITPLAN_MIGRATION} is in the chain`);
    for (const m of all.filter((f) => f < INITPLAN_MIGRATION)) await pre.exec(await readFile(join(migDir, m), "utf8"));
    const before = (await pre.query(POLICIES)).rows;

    // Apply that migration and everything after it up to the follow-up
    // (20261207054000 does the same for tables added in parallel), then compare.
    for (const m of all.filter((f) => f >= INITPLAN_MIGRATION && f <= FOLLOWUP_MIGRATION)) {
      await pre.exec(await readFile(join(migDir, m), "utf8"));
    }
    const afterRows = (await pre.query(POLICIES)).rows;

    const unwrap = (e) => (e == null ? e : e.replace(/\( SELECT auth\.uid\(\) AS uid\)/g, "auth.uid()"));
    assert.equal(afterRows.length, before.length, "same number of policies");
    let rewritten = 0;
    for (let i = 0; i < before.length; i++) {
      const b = before[i];
      const a = afterRows[i];
      const id = `${b.tablename}.${b.policyname}`;
      assert.deepEqual(
        [a.tablename, a.policyname, a.cmd, a.permissive, a.roles],
        [b.tablename, b.policyname, b.cmd, b.permissive, b.roles],
        `${id}: identity, command, roles and mode unchanged`,
      );
      assert.equal(unwrap(a.qual), b.qual, `${id}: USING unchanged apart from the wrapper`);
      assert.equal(unwrap(a.with_check), b.with_check, `${id}: WITH CHECK unchanged apart from the wrapper`);
      if (a.qual !== b.qual || a.with_check !== b.with_check) rewritten++;
    }
    assert.ok(rewritten >= 100, `expected the 100 flagged policies rewritten, got ${rewritten}`);
  } finally {
    await pre.close();
  }
});
