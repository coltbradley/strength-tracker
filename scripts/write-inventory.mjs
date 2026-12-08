#!/usr/bin/env node
// Write inventory (native spec section 5, spike task S0).
//
// Every client and server write path, generated from the code rather than
// written from memory. It is the source the mutation catalogue is checked
// against: a new direct write that the inventory does not list fails CI, so
// nobody adds a PostgREST table write while the PWA is moving onto mutations
// without someone noticing and deciding which mutation it becomes.
//
//   node scripts/write-inventory.mjs           # rewrite the JSON
//   node scripts/write-inventory.mjs --check   # exit 1 if a write is missing
//
// What counts as a write path, per source file:
//   - `.from(<table>)` whose FIRST chained call is insert|upsert|update|delete
//   - `.rpc(<name>)` (an RPC may or may not write; the inventory lists them
//     all so the catalogue decides, not this grep)
//   - an outbox op literal `{ kind: "insert" | "update", table: "<t>", ... }`
//     in pwa/src (the outbox replays these as table writes)
// A non-literal table or rpc name is recorded as `<dynamic:expr>` so it is
// still visible. Test files, the PWA's dev mocks and the shared test-vector
// recorder (pwa/src/lib/vectors/: inputs run through the TypeScript rules to
// record /vectors, never sent anywhere) are excluded: they are not paths a
// token holder's write can take.
//
// Entries carry a per-file COUNT, not line numbers, so moving code around does
// not churn the file. A write that disappears is reported as stale (a warning,
// regenerate to drop it); a write that appears and is not listed fails --check.
import { readFile, readdir, writeFile } from "node:fs/promises";
import { join, dirname, relative, sep } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
export const ROOTS = ["pwa/src", "supabase/functions"];
export const INVENTORY_PATH = "docs/superpowers/specs/native-write-inventory.json";
const TABLE_WRITES = new Set(["insert", "upsert", "update", "delete"]);

/** Is this repo-relative path a source file whose writes count? */
export function isScannedFile(path) {
  const p = path.split(sep).join("/");
  if (!/\.(ts|tsx|js|mjs)$/.test(p)) return false;
  if (/\.d\.ts$/.test(p)) return false;
  if (/(\.|_)(test|spec)\.(ts|tsx|js|mjs)$/.test(p)) return false;
  if (/(^|\/)(__tests__|test|tests|__mocks__)\//.test(p)) return false;
  if (p.startsWith("pwa/src/dev/")) return false;
  if (p.startsWith("pwa/src/lib/vectors/")) return false;
  return true;
}

/** Strip // and /* *\/ comments, keeping string literals and line count. */
function stripComments(src) {
  let out = "";
  let i = 0;
  let quote = null;
  while (i < src.length) {
    const c = src[i];
    const n = src[i + 1];
    if (quote) {
      out += c;
      if (c === "\\") { out += n ?? ""; i += 2; continue; }
      if (c === quote) quote = null;
      i++;
      continue;
    }
    if (c === '"' || c === "'" || c === "`") { quote = c; out += c; i++; continue; }
    if (c === "/" && n === "/") {
      while (i < src.length && src[i] !== "\n") i++;
      continue;
    }
    if (c === "/" && n === "*") {
      i += 2;
      while (i < src.length && !(src[i] === "*" && src[i + 1] === "/")) {
        if (src[i] === "\n") out += "\n";
        i++;
      }
      i += 2;
      continue;
    }
    out += c;
    i++;
  }
  return out;
}

const nameOf = (literal, expr) => literal ?? `<dynamic:${expr.trim()}>`;

/**
 * Scan one file's text. `isPwa` turns on outbox op detection.
 * Returns [{kind, target}] in source order.
 */
export function scanSource(text, { isPwa = false } = {}) {
  const src = stripComments(text);
  const found = [];

  // .from(<arg>)<ws>.<method>(  -- the first chained method decides.
  const fromRe = /\.from\(\s*(?:(["'`])([\w.-]+)\1|([^()]*?))\s*\)\s*\.\s*(\w+)\s*\(/g;
  for (const m of src.matchAll(fromRe)) {
    const method = m[4];
    if (!TABLE_WRITES.has(method)) continue;
    found.push({ kind: method, target: nameOf(m[2], m[3] ?? "") });
  }

  const rpcRe = /\.rpc\(\s*(?:(["'`])([\w.-]+)\1|([^,()]+))/g;
  for (const m of src.matchAll(rpcRe)) {
    found.push({ kind: "rpc", target: nameOf(m[2], m[3] ?? "") });
  }

  if (isPwa) {
    // An object LITERAL: `table: "x",` (type members end in ; or |).
    const tableRe = /table:\s*"(\w+)"(?:\s+as\s+const)?\s*,/g;
    for (const m of src.matchAll(tableRe)) {
      const before = src.slice(Math.max(0, m.index - 240), m.index);
      const kinds = [...before.matchAll(/kind:\s*"(\w+)"/g)];
      const opKind = kinds.length ? kinds[kinds.length - 1][1] : "unknown";
      found.push({ kind: `outbox_${opKind}`, target: m[1] });
    }
    // An op whose table is a variable (`table,` or `table: t,`): still a
    // write path, just not one grep can name.
    const dynRe = /kind:\s*"(\w+)"(?:\s+as\s+const)?\s*,\s*table(?:\s*:\s*([A-Za-z_$][\w$.]*))?\s*[,}]/g;
    for (const m of src.matchAll(dynRe)) {
      found.push({ kind: `outbox_${m[1]}`, target: `<dynamic:${m[2] ?? "table"}>` });
    }
  }
  return found;
}

async function walk(dir) {
  const out = [];
  let entries;
  try {
    entries = await readdir(dir, { withFileTypes: true });
  } catch (e) {
    if (e.code === "ENOENT") return out;
    throw e;
  }
  for (const e of entries) {
    if (e.name === "node_modules" || e.name.startsWith(".")) continue;
    const full = join(dir, e.name);
    if (e.isDirectory()) out.push(...(await walk(full)));
    else out.push(full);
  }
  return out;
}

const keyOf = (e) => `${e.file}\u0000${e.kind}\u0000${e.target}`;

/** Build the inventory for a tree rooted at `base`. */
export async function buildInventory(base = root) {
  const counts = new Map();
  for (const r of ROOTS) {
    for (const full of await walk(join(base, r))) {
      const file = relative(base, full).split(sep).join("/");
      if (!isScannedFile(file)) continue;
      const text = await readFile(full, "utf8");
      for (const w of scanSource(text, { isPwa: file.startsWith("pwa/src/") })) {
        const entry = { file, kind: w.kind, target: w.target };
        const k = keyOf(entry);
        const prev = counts.get(k);
        counts.set(k, prev ? { ...prev, count: prev.count + 1 } : { ...entry, count: 1 });
      }
    }
  }
  const entries = [...counts.values()].sort((a, b) =>
    a.file.localeCompare(b.file) || a.kind.localeCompare(b.kind) || a.target.localeCompare(b.target));
  return {
    format: 1,
    generated_by: "scripts/write-inventory.mjs",
    roots: ROOTS,
    note: "Every direct write path. Regenerate with `node scripts/write-inventory.mjs`; CI runs --check. A new entry is a write the mutation catalogue (native spec section 5) must account for.",
    entries,
  };
}

/**
 * Compare a fresh scan against the committed inventory.
 * missing: written in code but not listed (or more occurrences than listed).
 * stale: listed but no longer in code (or fewer occurrences).
 */
export function compareInventories(committed, current) {
  const have = new Map((committed.entries ?? []).map((e) => [keyOf(e), e]));
  const now = new Map(current.entries.map((e) => [keyOf(e), e]));
  const missing = [];
  const stale = [];
  for (const [k, e] of now) {
    const c = have.get(k);
    if (!c || c.count < e.count) missing.push({ ...e, listed: c?.count ?? 0 });
  }
  for (const [k, c] of have) {
    const e = now.get(k);
    if (!e || e.count < c.count) stale.push({ ...c, found: e?.count ?? 0 });
  }
  return { missing, stale };
}

const show = (e) => `${e.file}: ${e.kind} ${e.target}`;

async function main(argv) {
  const current = await buildInventory(root);
  const path = join(root, INVENTORY_PATH);
  if (!argv.includes("--check")) {
    await writeFile(path, JSON.stringify(current, null, 2) + "\n");
    console.log(`wrote ${INVENTORY_PATH}: ${current.entries.length} entries`);
    return 0;
  }
  let committed;
  try {
    committed = JSON.parse(await readFile(path, "utf8"));
  } catch (e) {
    console.error(`cannot read ${INVENTORY_PATH}: ${e.message}`);
    return 1;
  }
  const { missing, stale } = compareInventories(committed, current);
  for (const e of stale) console.warn(`  stale  ${show(e)} (listed ${e.count}, found ${e.found})`);
  if (missing.length) {
    for (const e of missing) console.error(`  NEW    ${show(e)} (found ${e.count}, listed ${e.listed})`);
    console.error(
      `\n${missing.length} write path(s) not in ${INVENTORY_PATH}.\n` +
        "Decide which mutation each becomes (native spec section 5), then run\n" +
        "  node scripts/write-inventory.mjs\nand commit the regenerated inventory.",
    );
    return 1;
  }
  console.log(`write inventory ok: ${current.entries.length} entries${stale.length ? `, ${stale.length} stale` : ""}`);
  return 0;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  process.exit(await main(process.argv.slice(2)));
}
