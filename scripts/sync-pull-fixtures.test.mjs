// The Swift pull engine replays recorded sync_pull answers on machines with no
// database. This is what keeps the recording honest: it records again from the
// migrations as they are now and compares (ST-167).
//
//   npm --prefix scripts ci && node --test scripts/sync-pull-fixtures.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { root } from "./lib/pglite-chain.mjs";
import { recordSyncPull, stable } from "./lib/sync-pull-fixtures.mjs";

const kept = JSON.parse(await readFile(join(root, "native", "fixtures", "sync-pull.json"), "utf8"));

test("native/fixtures/sync-pull.json is what sync_pull answers today", async () => {
  const fresh = await recordSyncPull();
  const at = fresh.scenarios.findIndex((s, i) => stable(s) !== stable(kept.scenarios[i] ?? null));
  assert.ok(stable(fresh) === stable(kept),
    `stale at scenario "${fresh.scenarios[at]?.name ?? "(streams)"}": run node scripts/build-sync-pull-fixtures.mjs and commit it, ` +
    "then run the native/StrengthSync tests");
});

test("the recording covers every kind of answer the contract names", () => {
  const pages = kept.scenarios.flatMap((s) => s.calls.map((c) => JSON.parse(c.response)));
  assert.deepEqual([...new Set(pages.filter((p) => p.reset).map((p) => p.reset_reason))].sort(), ["epoch", "retention", "schema"]);
  assert.ok(pages.some((p) => !p.done && !p.reset), "a round of several pages");
  assert.ok(pages.some((p) => p.changes.some((c) => c.r === null)), "a tombstone");
  assert.ok(pages.some((p) => p.done && p.changes.length === 0), "a round with nothing new");
});

test("the check sees a changed value and ignores a changed clock", () => {
  const text = JSON.stringify(kept);
  assert.notEqual(stable(JSON.parse(text.replace("Trail shoe", "Road shoe"))), stable(kept));
  assert.equal(stable(JSON.parse(text.replace(/2026-12-\d\dT\d\d:/g, "2027-01-02T03:"))), stable(kept));
});
