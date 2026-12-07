// Parity harness: what each candidate delivers vs what RLS lets the user SELECT.
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import YAML from "yaml";
import { SYNCED, pkExpr } from "./manifest.mjs";
import { spikeDir } from "./boot.mjs";

/** Adapters so one harness drives PGlite and node-postgres alike. */
export function pgliteAdapter(db) {
  return {
    query: async (sql, params = []) => (await db.query(sql, params)).rows,
    exec: (sql) => db.exec(sql),
    withUser: (uid, fn) => db.transaction(async (tx) => {
      await tx.exec(`set local role authenticated`);
      await tx.query(`select set_config('app.user_id', $1, true)`, [uid]);
      return fn(async (sql, params = []) => (await tx.query(sql, params)).rows);
    }),
  };
}
export function pgAdapter(client) {
  return {
    query: async (sql, params = []) => (await client.query(sql, params)).rows,
    exec: (sql) => client.query(sql),
    withUser: async (uid, fn) => {
      await client.query("begin");
      try {
        await client.query(`set local role authenticated`);
        await client.query(`select set_config('app.user_id', $1, true)`, [uid]);
        const out = await fn(async (sql, params = []) => (await client.query(sql, params)).rows);
        await client.query("commit");
        return out;
      } catch (e) { await client.query("rollback"); throw e; }
    },
  };
}

const key = (t, k) => `${t}\u0000${k}`;
const sortDeep = (v) => Array.isArray(v) ? v.map(sortDeep)
  : v && typeof v === "object" ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, sortDeep(v[k])])) : v;
const canon = (v) => JSON.stringify(sortDeep(v));

/** Reference: rows RLS lets uid SELECT, narrowed by the stream predicate. */
export async function rlsReference(a, uid) {
  return a.withUser(uid, async (q) => {
    const state = new Map();
    for (const [t, m] of Object.entries(SYNCED)) {
      const excl = `array[${(m.exclude ?? []).map((c) => `'${c}'`).join(",")}]::text[]`;
      const rows = await q(`select ${pkExpr(t)} as k, to_jsonb(t) - ${excl} as r from public.${t} t where ${m.filter ?? "true"}`);
      for (const r of rows) state.set(key(t, r.k), r.r);
    }
    return state;
  });
}

/** (B): run pull rounds until done, applying to a local map like the device would. */
export async function pullAll(a, uid, { state = new Map(), cursor = {}, pageSize = 1000, onPage, tables = null } = {}) {
  let pages = 0, rows = 0, bytes = 0;
  for (;;) {
    const res = await a.withUser(uid, async (q) =>
      (await q(`select sync.pull($1::jsonb, $2, $3::text[]) as p`, [JSON.stringify(cursor), pageSize, tables]))[0].p);
    pages++; rows += res.changes.length; bytes += JSON.stringify(res).length;
    for (const c of res.changes) {
      if (c.r === null || c.r === undefined) state.delete(key(c.t, c.k));
      else state.set(key(c.t, c.k), c.r);
    }
    cursor = res.cursor;
    if (onPage) await onPage(res);
    if (res.done) return { state, cursor, pages, rows, bytes };
  }
}

/** (A), evaluator: the stream SQL run as the replication role would (no RLS). */
export async function loadStreams() {
  return YAML.parse(await readFile(join(spikeDir, "powersync", "sync-config.yaml"), "utf8")).streams;
}
export async function streamEvaluate(a, uid, streams) {
  streams ??= await loadStreams();
  const state = new Map();
  for (const s of Object.values(streams)) {
    for (const sql of s.queries ?? [s.query]) {
      const t = /\bFROM\s+(\w+)/i.exec(sql)[1];
      if (!SYNCED[t]) throw new Error(`stream names unmanifested table ${t}`);
      const usesAuth = sql.includes("auth.user_id()");
      const pg = sql.replaceAll("auth.user_id()", "$1::text").replace(/\buser_id = \$1::text/g, "user_id::text = $1::text");
      const rows = await a.query(`select to_jsonb(q) as r from (${pg}) q`, usesAuth ? [uid] : []);
      for (const { r } of rows) {
        if (!SYNCED[t].pk.includes("id")) delete r.id; // synthetic PowerSync id
        const k = SYNCED[t].pk.map((c) => String(r[c])).join("|");
        state.set(key(t, k), r);
      }
    }
  }
  return state;
}

/** Diff two states; [] means parity. */
export function diff(expected, actual, limit = 20) {
  const out = [];
  for (const [k, v] of expected) {
    if (!actual.has(k)) out.push(`missing ${k.replace("\u0000", ":")}`);
    else if (canon(v) !== canon(actual.get(k))) out.push(`differs ${k.replace("\u0000", ":")}`);
    if (out.length >= limit) return out;
  }
  for (const k of actual.keys()) {
    if (!expected.has(k)) out.push(`extra ${k.replace("\u0000", ":")}`);
    if (out.length >= limit) return out;
  }
  return out;
}

/** PowerSync delivers SQLite-typed values (text timestamps, numeric as text,
 *  arrays/json as JSON text, booleans as 0/1). Compare meaning, not encoding. */
export function looseEqual(ref, got) {
  if (ref === null || ref === undefined) return got === null || got === undefined;
  if (typeof ref === "boolean") return got === ref || got === (ref ? 1 : 0);
  if (typeof ref === "number") return Number(got) === ref;
  if (typeof ref === "object") {
    let g = got; if (typeof g === "string") { try { g = JSON.parse(g); } catch { return false; } }
    return JSON.stringify(sortKeys(ref)) === JSON.stringify(sortKeys(g));
  }
  if (ref === got) return true;
  if (/^\d{4}-\d\d-\d\dT/.test(ref)) return Date.parse(ref) === Date.parse(String(got).replace(" ", "T"));
  if (!Number.isNaN(Number(ref)) && ref !== "") return Number(ref) === Number(got);
  return false;
}
const sortKeys = (v) => Array.isArray(v) ? v.map(sortKeys)
  : v && typeof v === "object" ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, sortKeys(v[k])])) : v;

/** PowerSync client state (table:id -> row) re-keyed by the manifest pk. */
export function fromPowerSync(state) {
  const out = new Map();
  for (const [k, row] of state) {
    const t = k.split("\u0000")[0];
    if (!SYNCED[t]) { out.set(`${t}\u0000?`, row); continue; }
    const r = { ...row };
    if (!SYNCED[t].pk.includes("id")) delete r.id;
    out.set(`${t}\u0000${SYNCED[t].pk.map((c) => String(r[c])).join("|")}`, r);
  }
  return out;
}

export function looseDiff(expected, actual, limit = 20) {
  const out = [];
  for (const [k, v] of expected) {
    const g = actual.get(k);
    if (!g) { out.push(`missing ${k.replace("\u0000", ":")}`); continue; }
    const cols = new Set([...Object.keys(v), ...Object.keys(g)]);
    for (const c of cols) if (!(c in g) || !(c in v) || !looseEqual(v[c], g[c])) { out.push(`differs ${k.replace("\u0000", ":")}.${c}`); break; }
    if (out.length >= limit) return out;
  }
  for (const k of actual.keys()) if (!expected.has(k)) { out.push(`extra ${k.replace("\u0000", ":")}`); if (out.length >= limit) break; }
  return out;
}
