// ST-189 personal export, without Docker: the real migration chain in PGlite,
// two lifters seeded in every exported table, and the real CLI client
// (scripts/export/lib.mjs) run against a small PostgREST stand-in that
// executes each request as the token's role, exactly as PostgREST does
// (SET ROLE plus the caller's id). RLS decides what comes back.
//
//   npm --prefix scripts ci
//   node --test scripts/export/personal-export.test.mjs
//
// The same isolation is checked against real PostgREST and Storage on a local
// `supabase start` stack by scripts/export/check-isolation-local.mjs.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { mkdtemp, readFile, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { bootChain, root } from "../lib/pglite-chain.mjs";
import { runExport, assertLifterToken, projectUrl, pageUrl, ExportError, FILES_BUCKET } from "./lib.mjs";

const A = "00000000-0000-4000-8000-0000000000a1";
const B = "00000000-0000-4000-8000-0000000000b1";

/** Tables with a user_id column that are deliberately NOT in a personal
 *  export. Adding a table with user_id means listing it in export_catalogue()
 *  (migration) or here, with the reason. */
export const EXCLUDED = {
  mcp_tokens: "credential digests; no client policy",
  integration_credentials: "provider credentials; service role only",
  integration_tokens: "provider OAuth tokens; service role only",
  ingest_devices: "device token digests; service role only",
  push_subscriptions: "push endpoints are capability URLs, never exported or logged",
  push_subscription_revocations: "operational; no client policy",
  rest_alerts: "transient alert scheduling, not training data",
  rest_alert_deliveries: "operational; no client policy",
  client_mutations: "the sync ledger; its results are exported as the rows they wrote",
  plan_creation_receipts: "idempotency receipts, operational",
  integration_status: "sync health, operational",
  coach_access: "an operator's access switch, not the lifter's data",
  endurance_sync_usage: "endurance-sync's daily request budget, operational; service role only",
  weather_fetches: "which runs a weather service is still to be asked about, operational; service role only",
};

let db;
let server;
let base;
const files = new Map(); // storage stand-in: path -> bytes

/** An unsigned token: the stand-in reads the payload as PostgREST would after
 *  verifying the signature. */
const token = (payload) =>
  ["e30", Buffer.from(JSON.stringify({ exp: Math.floor(Date.now() / 1000) + 3600, ...payload })).toString("base64url"), "sig"].join(".");
const lifter = (sub) => token({ sub, role: "authenticated" });

async function asRole(role, sub, sql, params = []) {
  return db.transaction(async (tx) => {
    await tx.exec(`set local role ${role}`);
    await tx.query(`select set_config('app.user_id', $1, true)`, [sub ?? ""]);
    return tx.query(sql, params);
  });
}

const IDENT = /^[a-z_][a-z0-9_]*$/;

/** Just enough of PostgREST and Storage for the export client. */
function standIn(req, res) {
  const send = (status, body) => {
    res.writeHead(status, { "Content-Type": "application/json" });
    res.end(typeof body === "string" ? body : JSON.stringify(body));
  };
  const auth = (req.headers.authorization ?? "").replace(/^Bearer /, "");
  let claims = {};
  try {
    claims = JSON.parse(Buffer.from(auth.split(".")[1] ?? "", "base64url").toString("utf8"));
  } catch {
    // anon
  }
  const role = ["authenticated", "service_role"].includes(claims.role) ? claims.role : "anon";
  const url = new URL(req.url, "http://x");
  const chunks = [];
  req.on("data", (c) => chunks.push(c));
  req.on("end", async () => {
    try {
      if (req.method === "POST" && url.pathname === "/rest/v1/rpc/export_catalogue") {
        const r = await asRole(role, claims.sub, `select coalesce(json_agg(t order by ordinal), '[]'::json) as j from export_catalogue() t`);
        return send(200, r.rows[0].j);
      }
      const m = url.pathname.match(/^\/rest\/v1\/([a-z_]+)$/);
      if (req.method === "GET" && m) {
        const table = m[1];
        const order = (url.searchParams.get("order") ?? "").split(",").filter(Boolean).map((o) => {
          const [col, dir] = o.split(".");
          if (!IDENT.test(col) || !["asc", "desc"].includes(dir)) throw new Error(`bad order ${o}`);
          return `"${col}" ${dir}`;
        });
        const where = [];
        const params = [];
        for (const [k, v] of url.searchParams) {
          if (["select", "order", "limit", "offset"].includes(k)) continue;
          const f = v.match(/^eq\.(.+)$/);
          if (!IDENT.test(k) || !f) throw new Error(`unsupported filter ${k}=${v}`);
          params.push(f[1]);
          where.push(`"${k}" = $${params.length}`);
        }
        const limit = Number(url.searchParams.get("limit") ?? 1000);
        const offset = Number(url.searchParams.get("offset") ?? 0);
        const sql = `select coalesce(json_agg(t), '[]'::json) as j from (select * from public."${table}"
          ${where.length ? `where ${where.join(" and ")}` : ""} ${order.length ? `order by ${order.join(", ")}` : ""}
          limit ${limit} offset ${offset}) t`;
        const r = await asRole(role, claims.sub, sql, params);
        return send(200, r.rows[0].j);
      }
      // Storage, mirroring policy activity_files_owner_read: a signed-in
      // caller sees only objects under their own first folder.
      if (req.method === "POST" && url.pathname === `/storage/v1/object/list/${FILES_BUCKET}`) {
        const { prefix } = JSON.parse(Buffer.concat(chunks).toString("utf8"));
        const visible = [...files.keys()].filter((p) => role === "authenticated" && p.split("/")[0] === claims.sub);
        return send(200, visible.filter((p) => p.startsWith(prefix)).map((p) => ({ name: p.slice(prefix.length), id: p })));
      }
      const o = url.pathname.match(new RegExp(`^/storage/v1/object/authenticated/${FILES_BUCKET}/(.+)$`));
      if (req.method === "GET" && o) {
        const path = decodeURIComponent(o[1]);
        if (role !== "authenticated" || path.split("/")[0] !== claims.sub || !files.has(path))
          return send(400, { statusCode: "404", error: "not_found", message: "Object not found" });
        res.writeHead(200, { "Content-Type": "application/octet-stream" });
        return res.end(files.get(path));
      }
      send(404, { message: `no route ${req.method} ${url.pathname}` });
    } catch (e) {
      send(e.code === "42501" ? 403 : 400, { code: e.code ?? null, message: e.message });
    }
  });
}

before(async () => {
  ({ db } = await bootChain({ platformTableGrants: true }));
  await db.exec(await readFile(join(root, "scripts", "export", "two-lifters.fixture.sql"), "utf8"));
  await db.exec(`select export_fixture.seed('${A}', 'a'); select export_fixture.seed('${B}', 'b');`);
  for (const u of [A, B]) {
    const r = await db.query(`select raw_file_path from activities where user_id = $1`, [u]);
    files.set(r.rows[0].raw_file_path, Buffer.from(`FIT bytes of ${u}`));
  }
  server = createServer(standIn);
  await new Promise((ok) => server.listen(0, "127.0.0.1", ok));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  await new Promise((ok) => server?.close(ok));
  await db?.close();
});

const catalogue = async (sub) =>
  (await asRole("authenticated", sub, `select table_name, key_columns, rest_filter, row_count::int as n from export_catalogue() order by ordinal`)).rows;

test("every table with a user_id is exported or excluded with a reason, never both", async () => {
  const withUser = (
    await db.query(`select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relkind in ('r', 'p')
        and exists (select 1 from pg_attribute a where a.attrelid = c.oid and a.attname = 'user_id' and not a.attisdropped)
      order by 1`)
  ).rows.map((r) => r.relname);
  const listed = new Set((await catalogue(A)).map((r) => r.table_name));
  const missing = withUser.filter((t) => !listed.has(t) && !(t in EXCLUDED));
  assert.deepEqual(missing, [], `add these to export_catalogue() or to EXCLUDED with a reason: ${missing.join(", ")}`);
  const both = Object.keys(EXCLUDED).filter((t) => listed.has(t));
  assert.deepEqual(both, [], "a table is both exported and excluded");
  const stale = Object.keys(EXCLUDED).filter((t) => !withUser.includes(t));
  assert.deepEqual(stale, [], "EXCLUDED names a table that no longer exists");
});

test("each catalogued table has RLS, an authenticated SELECT policy, and its primary key as the page key", async () => {
  for (const { table_name: t, key_columns } of await catalogue(A)) {
    const r = (
      await db.query(
        `select c.relrowsecurity as rls,
                exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname
                          and p.cmd in ('SELECT', 'ALL') and 'authenticated' = any (p.roles)) as readable,
                (select array_agg(a.attname::text order by array_position(i.indkey::int[], a.attnum::int))
                   from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any (i.indkey)
                  where i.indrelid = c.oid and i.indisprimary) as pk
           from pg_class c join pg_namespace n on n.oid = c.relnamespace
          where n.nspname = 'public' and c.relname = $1`,
        [t],
      )
    ).rows[0];
    assert.ok(r, `${t} exists`);
    assert.equal(r.rls, true, `${t} has RLS`);
    assert.equal(r.readable, true, `${t} has a SELECT policy for authenticated`);
    assert.deepEqual(key_columns, r.pk, `${t} pages by its primary key`);
  }
});

test("export_catalogue is SECURITY INVOKER, pins search_path, and is not executable by anon", async () => {
  const r = (
    await db.query(`select p.prosecdef, p.proconfig, has_function_privilege('anon', p.oid, 'execute') as anon,
                           has_function_privilege('authenticated', p.oid, 'execute') as authed
                      from pg_proc p where p.oid = 'public.export_catalogue()'::regprocedure`)
  ).rows[0];
  assert.equal(r.prosecdef, false, "never SECURITY DEFINER");
  assert.ok((r.proconfig ?? []).some((c) => c.startsWith("search_path=")), "search_path pinned");
  assert.equal(r.anon, false, "anon cannot call it");
  assert.equal(r.authed, true, "a signed-in lifter can");
});

test("a caller without a lifter identity is refused: service role, a bare session, anon", async () => {
  for (const [role, sub] of [["service_role", null], ["authenticated", null], ["anon", null]]) {
    await assert.rejects(asRole(role, sub, `select * from export_catalogue()`), (e) => e.code === "42501", `${role} refused`);
  }
});

test("each lifter's catalogue counts exactly their own rows, and every table has one", async () => {
  for (const [me, tag] of [[A, "a"], [B, "b"]]) {
    for (const { table_name: t, n } of await catalogue(me)) {
      assert.ok(n > 0, `${tag}: fixture seeds ${t}`);
      const own = t === "exercises"
        ? (await db.query(`select count(*)::int as n from exercises e join exercise_owners o on o.exercise_id = e.id
                             where e.source = 'custom' and o.user_id = $1`, [me])).rows[0].n
        : (await db.query(`select count(*)::int as n from public."${t}" where user_id = $1`, [me])).rows[0].n;
      assert.equal(n, own, `${tag}: ${t} counts the caller's rows and nobody else's`);
    }
  }
});

async function exportFor(sub) {
  const out = await mkdtemp(join(tmpdir(), "st-export-"));
  const manifest = await runExport({ base, anonKey: "anon", token: lifter(sub), out });
  return { out, manifest };
}

test("user A's export contains none of user B's rows or files, and all of A's", async () => {
  const dirs = [];
  try {
    for (const [me, other, tag] of [[A, B, "a"], [B, A, "b"]]) {
      const { out, manifest } = await exportFor(me);
      dirs.push(out);
      assert.equal(manifest.user_id, me);
      const cat = new Map((await catalogue(me)).map((r) => [r.table_name, r.n]));
      for (const t of manifest.tables) {
        const rows = JSON.parse(await readFile(join(out, t.file), "utf8"));
        assert.equal(rows.length, cat.get(t.name), `${tag}: ${t.name} complete`);
        const text = JSON.stringify(rows);
        assert.ok(!text.includes(other), `${tag}: ${t.name} mentions no id of the other lifter`);
        for (const row of rows) if ("user_id" in row) assert.equal(row.user_id, me, `${tag}: ${t.name} row belongs to the caller`);
      }
      const ex = JSON.parse(await readFile(join(out, "tables", "exercises.json"), "utf8")).map((e) => e.id);
      assert.deepEqual(ex, [`Export_Fixture_${tag}`], `${tag}: only the caller's custom exercise`);
      const sets = JSON.parse(await readFile(join(out, "tables", "sets.json"), "utf8"));
      const voids = JSON.parse(await readFile(join(out, "tables", "set_voids.json"), "utf8"));
      assert.equal(sets.length, 3, `${tag}: the original, the voided set and its replacement`);
      assert.equal(voids.length, 1, `${tag}: the void that names the corrected set`);
      assert.equal(manifest.files.length, 1, `${tag}: one raw file`);
      assert.ok(manifest.files[0].path.startsWith(`${me}/`), `${tag}: the file is the caller's`);
      assert.deepEqual(manifest.missing_files, []);
      const listed = await readdir(join(out, "files", FILES_BUCKET));
      assert.deepEqual(listed, [me], `${tag}: no folder of the other lifter`);
    }
  } finally {
    for (const d of dirs) await rm(d, { recursive: true, force: true });
  }
});

test("the stand-in refuses the service role at the catalogue, as the server does", async () => {
  const out = await mkdtemp(join(tmpdir(), "st-export-"));
  try {
    // Bypass the client-side guard to prove the server-side one.
    const res = await fetch(`${base}/rest/v1/rpc/export_catalogue`, {
      method: "POST",
      headers: { Authorization: `Bearer ${token({ role: "service_role" })}`, apikey: "x" },
      body: "{}",
    });
    assert.equal(res.status, 403);
    assert.equal((await res.json()).code, "42501");
  } finally {
    await rm(out, { recursive: true, force: true });
  }
});

test("a row written mid-export fails the export instead of shipping a short copy", async () => {
  const out = await mkdtemp(join(tmpdir(), "st-export-"));
  let injected = false;
  const fetchImpl = async (url, init) => {
    const res = await fetch(url, init);
    if (!injected && String(url).includes("/rest/v1/bodyweight_log?")) {
      injected = true;
      await db.query(`insert into bodyweight_log (id, user_id, measured_at, weight_kg) values (gen_random_uuid(), $1, now(), 81)`, [A]);
    }
    return res;
  };
  try {
    await assert.rejects(
      runExport({ base, anonKey: "anon", token: lifter(A), out, fetchImpl }),
      (e) => e instanceof ExportError && /row counts changed during the export/.test(e.message),
    );
  } finally {
    await db.query(`delete from bodyweight_log where user_id = $1 and weight_kg = 81`, [A]);
    await rm(out, { recursive: true, force: true });
  }
});

test("the client refuses tokens that are not a signed-in lifter's, and plain http to a remote host", () => {
  assert.throws(() => assertLifterToken(token({ role: "service_role" })), /never service_role/);
  assert.throws(() => assertLifterToken(token({ role: "anon" })), /role 'anon'/);
  assert.throws(() => assertLifterToken("sb_secret_abc"), /project API key/);
  assert.throws(() => assertLifterToken(token({ role: "authenticated" })), /names no user/);
  assert.throws(() => assertLifterToken(token({ role: "authenticated", sub: A, exp: 1 })), /expired/);
  assert.equal(assertLifterToken(lifter(A)), A);
  assert.throws(() => projectUrl("http://example.supabase.co"), /plain http/);
  assert.equal(projectUrl("http://127.0.0.1:54321/"), "http://127.0.0.1:54321");
  assert.equal(projectUrl("https://abc.supabase.co/rest/v1"), "https://abc.supabase.co");
});

test("page URLs order by the key and carry only a simple catalogue filter", () => {
  const u = pageUrl("https://x.test", { table_name: "exercises", key_columns: ["id"], rest_filter: "source=eq.custom" }, 1000, 2000);
  assert.equal(u, "https://x.test/rest/v1/exercises?select=*&order=id.asc&limit=1000&offset=2000&source=eq.custom");
  assert.throws(() => pageUrl("https://x.test", { table_name: "sets;drop", key_columns: ["id"] }, 1, 0), /bad table name/);
  assert.throws(() => pageUrl("https://x.test", { table_name: "sets", key_columns: ["id"], rest_filter: "or=(a.eq.1)" }, 1, 0), /unexpected rest_filter/);
});
