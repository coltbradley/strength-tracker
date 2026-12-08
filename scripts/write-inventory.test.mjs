// node --test scripts/write-inventory.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, mkdir, writeFile, readFile, rm } from "node:fs/promises";
import { join, dirname } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import {
  scanSource,
  isScannedFile,
  buildInventory,
  compareInventories,
  INVENTORY_PATH,
} from "./write-inventory.mjs";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");

test("table writes: the first chained call decides, reads are ignored", () => {
  const src = `
    await supabase.from("sets").select("id").eq("x", 1);
    await supabase
      .from("goals")
      .upsert(row, { onConflict: "user_id,exercise_id" });
    await db.from('bodyweight_log').delete().eq("id", id);
    await supabase.from(\`programs\`).update({ a: 1 }).eq("id", id);
    await supabase.from("x").insert([a, b]);
    await supabase.from(table).upsert(payload);
  `;
  assert.deepEqual(scanSource(src), [
    { kind: "upsert", target: "goals" },
    { kind: "delete", target: "bodyweight_log" },
    { kind: "update", target: "programs" },
    { kind: "insert", target: "x" },
    { kind: "upsert", target: "<dynamic:table>" },
  ]);
});

test("rpc calls are listed, literal or not", () => {
  const src = `supabase.rpc("apply_session_patch", { p: 1 }); supabase.rpc(name, args);`;
  assert.deepEqual(scanSource(src), [
    { kind: "rpc", target: "apply_session_patch" },
    { kind: "rpc", target: "<dynamic:name>" },
  ]);
});

test("outbox op literals count only in the PWA, and type members do not count", () => {
  const src = `
    type Op = { kind: "insert"; table: "sets"; payload: SetInsert };
    await outbox.enqueue({ kind: "insert", table: "sets", payload: set });
    await outbox.enqueue({
      kind: "update",
      table: "sessions",
      id,
      patch,
    });
    ops.push({ kind: "insert" as const, table: "session_skips" as const, payload });
    ops.push({ kind: "insert", table, payload });
  `;
  assert.deepEqual(scanSource(src, { isPwa: true }), [
    { kind: "outbox_insert", target: "sets" },
    { kind: "outbox_update", target: "sessions" },
    { kind: "outbox_insert", target: "session_skips" },
    { kind: "outbox_insert", target: "<dynamic:table>" },
  ]);
  assert.deepEqual(scanSource(src, { isPwa: false }), []);
});

test("comments do not create or hide writes", () => {
  const src = `
    // supabase.from("sets").insert(x)
    /* supabase.rpc("old") */
    const s = "// not a comment"; supabase.from("a").insert(s);
  `;
  assert.deepEqual(scanSource(src), [{ kind: "insert", target: "a" }]);
});

test("tests, mocks and declaration files are not scanned", () => {
  assert.equal(isScannedFile("pwa/src/lib/data.ts"), true);
  assert.equal(isScannedFile("pwa/src/screens/End.tsx"), true);
  assert.equal(isScannedFile("supabase/functions/coach/index.ts"), true);
  assert.equal(isScannedFile("pwa/src/lib/data.test.ts"), false);
  assert.equal(isScannedFile("supabase/functions/coach/index_test.ts"), false);
  assert.equal(isScannedFile("pwa/src/dev/mockSupabase.ts"), false);
  // The vector recorder's inputs hold outbox op literals but are never sent (#120).
  assert.equal(isScannedFile("pwa/src/lib/vectors/cases.ts"), false);
  assert.equal(isScannedFile("pwa/src/lib/vectorsLike.ts"), true);
  assert.equal(isScannedFile("pwa/src/types.d.ts"), false);
  assert.equal(isScannedFile("pwa/src/styles.css"), false);
});

test("--check semantics: a new write is missing, a removed one is only stale", () => {
  const committed = { entries: [
    { file: "a.ts", kind: "insert", target: "sets", count: 1 },
    { file: "b.ts", kind: "rpc", target: "gone", count: 1 },
  ] };
  const current = { entries: [
    { file: "a.ts", kind: "insert", target: "sets", count: 2 },
    { file: "c.ts", kind: "update", target: "sessions", count: 1 },
  ] };
  const { missing, stale } = compareInventories(committed, current);
  assert.deepEqual(missing.map((e) => `${e.file}:${e.target}:${e.listed}`), ["a.ts:sets:1", "c.ts:sessions:0"]);
  assert.deepEqual(stale.map((e) => `${e.file}:${e.target}`), ["b.ts:gone"]);
});

test("a write added to a tree fails the comparison against its old inventory", async () => {
  const dir = await mkdtemp(join(tmpdir(), "write-inv-"));
  try {
    await mkdir(join(dir, "pwa/src/lib"), { recursive: true });
    await writeFile(join(dir, "pwa/src/lib/a.ts"), `supabase.from("sets").select("*");\n`);
    const before = await buildInventory(dir);
    assert.deepEqual(before.entries, []);
    await writeFile(join(dir, "pwa/src/lib/a.ts"), `supabase.from("sets").insert(row);\n`);
    const after = await buildInventory(dir);
    assert.equal(compareInventories(before, after).missing.length, 1);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test("the committed inventory lists every write path in this tree", async () => {
  const committed = JSON.parse(await readFile(join(root, INVENTORY_PATH), "utf8"));
  const current = await buildInventory(root);
  const { missing } = compareInventories(committed, current);
  assert.deepEqual(
    missing.map((e) => `${e.file}: ${e.kind} ${e.target}`),
    [],
    "regenerate with `node scripts/write-inventory.mjs`",
  );
});
