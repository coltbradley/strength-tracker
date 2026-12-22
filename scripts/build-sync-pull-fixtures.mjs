// Writes native/fixtures/sync-pull.json: the real sync_pull's answers, which
// the Swift pull engine's tests replay. Run it after a migration changes what
// a synced table or the pull returns; scripts/sync-pull-fixtures.test.mjs
// fails until then.
//
//   npm --prefix scripts ci && node scripts/build-sync-pull-fixtures.mjs
import { readFile, writeFile, mkdir } from "node:fs/promises";
import { join } from "node:path";
import { root } from "./lib/pglite-chain.mjs";
import { recordSyncPull, stable } from "./lib/sync-pull-fixtures.mjs";

const file = join(root, "native", "fixtures", "sync-pull.json");
const fresh = await recordSyncPull();
const kept = await readFile(file, "utf8").then(JSON.parse, () => null);
if (kept && stable(kept) === stable(fresh)) {
  console.log("native/fixtures/sync-pull.json is current; left as it is");
} else {
  await mkdir(join(root, "native", "fixtures"), { recursive: true });
  await writeFile(file, JSON.stringify(fresh, null, 1) + "\n");
  console.log(`wrote native/fixtures/sync-pull.json (${fresh.scenarios.length} scenarios, ${fresh.scenarios.reduce((n, s) => n + s.calls.length, 0)} pages)`);
}
