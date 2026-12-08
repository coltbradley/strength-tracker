// The personal export client (ST-189). Reads everything of ONE lifter's through
// PostgREST and Storage with that lifter's own access token, so Postgres RLS
// and the Storage policy decide what comes back. The server half is
// public.export_catalogue() (migration 20261208060000).
//
// Never give this a service-role or secret key: assertLifterToken refuses
// anything that is not a signed-in user's token, and the catalogue refuses a
// caller without auth.uid() on its own side too.
import { createHash } from "node:crypto";
import { createWriteStream } from "node:fs";
import { mkdir, writeFile, chmod, readFile, readdir } from "node:fs/promises";
import { dirname, join, relative, sep } from "node:path";
import { once } from "node:events";

export const FORMAT = "strength-tracker-personal-export";
export const FORMAT_VERSION = 1;
export const FILES_BUCKET = "activity-files";

/** Rows per PostgREST page. Supabase caps a response at 1000 rows by default. */
export const DEFAULT_PAGE = 1000;
/** Heavier rows get smaller pages: a stream row holds up to 20,000 samples. */
export const PAGE_OVERRIDES = { activity_streams: 25 };

const LOOPBACK = new Set(["127.0.0.1", "localhost", "::1", "[::1]"]);

export class ExportError extends Error {}

/** Decode a JWT's payload WITHOUT verifying it. Only for refusing the wrong
 *  kind of token early; the server verifies the signature. */
export function jwtPayload(token) {
  const parts = String(token ?? "").split(".");
  if (parts.length !== 3) return null;
  try {
    return JSON.parse(Buffer.from(parts[1].replace(/-/g, "+").replace(/_/g, "/"), "base64").toString("utf8"));
  } catch {
    return null;
  }
}

/** A lifter's access token, or a reason to refuse it. Returns the user id. */
export function assertLifterToken(token) {
  if (!token) throw new ExportError("no access token: sign in with --email, or set STRENGTH_ACCESS_TOKEN");
  if (/^sb_(secret|publishable)_/.test(token))
    throw new ExportError("that is a project API key, not a lifter's access token; a personal export reads as the lifter");
  const p = jwtPayload(token);
  if (!p) throw new ExportError("the access token is not a JWT");
  if (p.role !== "authenticated")
    throw new ExportError(`refusing a token with role '${p.role ?? "none"}': a personal export reads only with a signed-in lifter's token, never service_role or anon`);
  if (!p.sub || !/^[0-9a-f-]{36}$/i.test(p.sub)) throw new ExportError("the access token names no user (sub)");
  if (typeof p.exp === "number" && p.exp * 1000 < Date.now()) throw new ExportError("the access token has expired; sign in again");
  return p.sub;
}

/** The project URL, refusing plain http anywhere but this machine. */
export function projectUrl(raw) {
  if (!raw) throw new ExportError("no project URL: set STRENGTH_SUPABASE_URL or pass --url");
  let u;
  try {
    u = new URL(raw);
  } catch {
    throw new ExportError(`not a URL: ${raw}`);
  }
  if (u.protocol !== "https:" && !(u.protocol === "http:" && LOOPBACK.has(u.hostname)))
    throw new ExportError("refusing to send an access token over plain http to a remote host; use the https project URL");
  return u.origin;
}

const IDENT = /^[a-z_][a-z0-9_]*$/;

/** One PostgREST page of a catalogued table. */
export function pageUrl(base, entry, limit, offset) {
  if (!IDENT.test(entry.table_name)) throw new ExportError(`bad table name in catalogue: ${entry.table_name}`);
  for (const k of entry.key_columns) if (!IDENT.test(k)) throw new ExportError(`bad key column in catalogue: ${k}`);
  const q = new URLSearchParams();
  q.set("select", "*");
  q.set("order", entry.key_columns.map((k) => `${k}.asc`).join(","));
  q.set("limit", String(limit));
  q.set("offset", String(offset));
  let s = `${base}/rest/v1/${entry.table_name}?${q.toString()}`;
  if (entry.rest_filter) {
    // A single column=op.value filter, as the catalogue writes it.
    if (!/^[a-z_][a-z0-9_]*=(eq|neq|is)\.[A-Za-z0-9_.-]+$/.test(entry.rest_filter))
      throw new ExportError(`unexpected rest_filter in catalogue: ${entry.rest_filter}`);
    s += `&${entry.rest_filter}`;
  }
  return s;
}

function headers(anonKey, token, extra = {}) {
  return { apikey: anonKey, Authorization: `Bearer ${token}`, ...extra };
}

async function failure(res, what) {
  let body = "";
  try {
    body = (await res.text()).slice(0, 300);
  } catch {
    // the status alone is the message
  }
  return new ExportError(`${what}: HTTP ${res.status}${body ? ` ${body}` : ""}`);
}

export async function fetchCatalogue({ base, anonKey, token, fetchImpl = fetch }) {
  const res = await fetchImpl(`${base}/rest/v1/rpc/export_catalogue`, {
    method: "POST",
    headers: headers(anonKey, token, { "Content-Type": "application/json", Accept: "application/json" }),
    body: "{}",
  });
  if (!res.ok) throw await failure(res, "export_catalogue");
  const rows = await res.json();
  if (!Array.isArray(rows) || rows.length === 0) throw new ExportError("export_catalogue returned no tables");
  return rows.map((r) => ({ ...r, row_count: Number(r.row_count) }));
}

const sha256 = () => createHash("sha256");

/** Write one table as a JSON array, one row per line, page by page. */
async function exportTable({ base, anonKey, token, entry, file, fetchImpl, pageSize }) {
  const out = createWriteStream(file, { mode: 0o600 });
  const hash = sha256();
  const write = async (s) => {
    hash.update(s);
    if (!out.write(s)) await once(out, "drain");
  };
  let rows = 0;
  try {
    await write("[");
    for (let offset = 0; ; offset += pageSize) {
      const res = await fetchImpl(pageUrl(base, entry, pageSize, offset), {
        headers: headers(anonKey, token, { Accept: "application/json" }),
      });
      if (!res.ok) throw await failure(res, `reading ${entry.table_name}`);
      const page = await res.json();
      if (!Array.isArray(page)) throw new ExportError(`reading ${entry.table_name}: not a JSON array`);
      for (const row of page) await write(`${rows++ === 0 ? "\n" : ",\n"}${JSON.stringify(row)}`);
      if (page.length < pageSize) break;
    }
    await write(rows === 0 ? "]\n" : "\n]\n");
  } finally {
    out.end();
    await once(out, "close");
  }
  return { rows, sha256: hash.digest("hex") };
}

/** Every object under the lifter's own folder of the files bucket. */
async function listFiles({ base, anonKey, token, userId, fetchImpl }) {
  const found = [];
  const walk = async (prefix) => {
    for (let offset = 0; ; offset += 1000) {
      const res = await fetchImpl(`${base}/storage/v1/object/list/${FILES_BUCKET}`, {
        method: "POST",
        headers: headers(anonKey, token, { "Content-Type": "application/json" }),
        body: JSON.stringify({ prefix, limit: 1000, offset, sortBy: { column: "name", order: "asc" } }),
      });
      if (!res.ok) throw await failure(res, `listing ${FILES_BUCKET}/${prefix}`);
      const page = await res.json();
      for (const e of page) {
        const path = `${prefix}${e.name}`;
        if (e.id === null || e.id === undefined) await walk(`${path}/`); // a folder
        else found.push(path);
      }
      if (page.length < 1000) break;
    }
  };
  await walk(`${userId}/`);
  return found;
}

/** Keep a storage path inside the export directory. */
function safeJoin(root, path) {
  const p = join(root, path);
  const rel = relative(root, p);
  if (rel.startsWith("..") || rel.split(sep).includes("..")) throw new ExportError(`unsafe storage path: ${path}`);
  return p;
}

async function downloadFile({ base, anonKey, token, path, dest, fetchImpl }) {
  const enc = path.split("/").map(encodeURIComponent).join("/");
  const res = await fetchImpl(`${base}/storage/v1/object/authenticated/${FILES_BUCKET}/${enc}`, {
    headers: headers(anonKey, token),
  });
  if (!res.ok) throw await failure(res, `downloading ${FILES_BUCKET}/${path}`);
  const buf = Buffer.from(await res.arrayBuffer());
  await mkdir(dirname(dest), { recursive: true, mode: 0o700 });
  await writeFile(dest, buf, { mode: 0o600 });
  return { bytes: buf.length, sha256: createHash("sha256").update(buf).digest("hex") };
}

const README = `Strength Tracker personal export
================================

Everything the service holds that is yours, read with your own sign-in.

  manifest.json      what is here: every table, its row count and sha256
  tables/<name>.json one JSON array per table, one row per line, as stored
  files/             your raw activity files (FIT and GPX), as uploaded

Units: every load and weight is in kilograms (load_kg is the total system
load, two 30 kg dumbbells = 60). Times are ISO 8601 with a UTC offset.
A set that was corrected appears twice: the original, named in set_voids,
and its replacement at the same set_index and performed_at.

This folder holds personal health data. Keep it somewhere private.
`;

/**
 * Export one lifter's data into `out` (a new or empty directory).
 * Returns the manifest. Throws ExportError on any refusal or mismatch.
 */
export async function runExport({ base, anonKey, token, out, files = true, fetchImpl = fetch, log = () => {} }) {
  const userId = assertLifterToken(token);
  if (!anonKey) throw new ExportError("no anon (publishable) key: set STRENGTH_SUPABASE_ANON_KEY or pass --anon-key");
  const existing = await readdir(out).catch((e) => (e.code === "ENOENT" ? [] : Promise.reject(e)));
  if (existing.length) throw new ExportError(`${out} is not empty; give a new directory`);
  await mkdir(join(out, "tables"), { recursive: true, mode: 0o700 });
  await chmod(out, 0o700);

  const catalogue = await fetchCatalogue({ base, anonKey, token, fetchImpl });
  const tables = [];
  for (const entry of catalogue) {
    const file = join("tables", `${entry.table_name}.json`);
    const pageSize = PAGE_OVERRIDES[entry.table_name] ?? DEFAULT_PAGE;
    const r = await exportTable({ base, anonKey, token, entry, file: join(out, file), fetchImpl, pageSize });
    tables.push({ name: entry.table_name, key_columns: entry.key_columns, rest_filter: entry.rest_filter, rows: r.rows, expected_rows: entry.row_count, file, sha256: r.sha256 });
    log(`  ${entry.table_name.padEnd(22)} ${String(r.rows).padStart(7)} rows`);
  }

  // Counts are taken before the reads; a lifter logging a set mid-export moves
  // them. Ask again and require every table to agree with what was written.
  const after = new Map((await fetchCatalogue({ base, anonKey, token, fetchImpl })).map((e) => [e.table_name, e.row_count]));
  const drift = tables.filter((t) => t.rows !== t.expected_rows || t.rows !== after.get(t.name));
  if (drift.length)
    throw new ExportError(
      `row counts changed during the export (${drift.map((t) => `${t.name}: wrote ${t.rows}, expected ${t.expected_rows}, now ${after.get(t.name)}`).join("; ")}); run it again`,
    );

  const exported = [];
  const missing = [];
  if (files) {
    const paths = await listFiles({ base, anonKey, token, userId, fetchImpl });
    for (const path of paths) {
      const rel = join("files", FILES_BUCKET, path);
      const r = await downloadFile({ base, anonKey, token, path, dest: safeJoin(out, rel), fetchImpl });
      exported.push({ bucket: FILES_BUCKET, path, file: rel, ...r });
    }
    log(`  ${"files".padEnd(22)} ${String(exported.length).padStart(7)} raw activity files`);
    // Every raw file an activity points at should have come down.
    const have = new Set(paths);
    const acts = JSON.parse(await readFile(join(out, "tables", "activities.json"), "utf8"));
    for (const a of acts) if (a.raw_file_path && !have.has(a.raw_file_path)) missing.push(a.raw_file_path);
  }

  const manifest = {
    format: FORMAT,
    format_version: FORMAT_VERSION,
    exported_at: new Date().toISOString(),
    user_id: userId,
    source: new URL(base).host,
    tables,
    files: exported,
    files_included: files,
    missing_files: missing,
  };
  await writeFile(join(out, "manifest.json"), `${JSON.stringify(manifest, null, 2)}\n`, { mode: 0o600 });
  await writeFile(join(out, "README.txt"), README, { mode: 0o600 });
  return manifest;
}

// --- sign-in by emailed code (the same flow as the apps) -------------------

/** Ask for a sign-in code. create_user=false: an export never makes an account. */
export async function requestCode({ base, anonKey, email, fetchImpl = fetch }) {
  const res = await fetchImpl(`${base}/auth/v1/otp`, {
    method: "POST",
    headers: { apikey: anonKey, "Content-Type": "application/json" },
    body: JSON.stringify({ email, create_user: false }),
  });
  if (!res.ok) throw await failure(res, "sending the sign-in code");
}

export async function verifyCode({ base, anonKey, email, code, fetchImpl = fetch }) {
  const res = await fetchImpl(`${base}/auth/v1/verify`, {
    method: "POST",
    headers: { apikey: anonKey, "Content-Type": "application/json" },
    body: JSON.stringify({ type: "email", email, token: code }),
  });
  if (!res.ok) throw await failure(res, "checking the sign-in code");
  const body = await res.json();
  if (!body.access_token) throw new ExportError("sign-in returned no access token");
  return body.access_token;
}

/** End the session the CLI opened, so its token stops refreshing. */
export async function signOut({ base, anonKey, token, fetchImpl = fetch }) {
  const res = await fetchImpl(`${base}/auth/v1/logout`, { method: "POST", headers: headers(anonKey, token) });
  if (!res.ok && res.status !== 401) throw await failure(res, "signing out");
}
