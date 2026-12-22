// Writes native/fixtures/local-views.json: what the real views answer, which
// native/StrengthStore's local views are held to. Run it after a migration
// changes one of those views or a synced table under them;
// scripts/local-views-fixtures.test.mjs fails until then.
//
//   npm --prefix scripts ci && node scripts/build-local-views-fixtures.mjs
import { writeFile } from "node:fs/promises";
import { join } from "node:path";
import { root } from "./lib/pglite-chain.mjs";
import { recordLocalViews } from "./lib/local-views-fixtures.mjs";

const recording = await recordLocalViews();
await writeFile(join(root, "native", "fixtures", "local-views.json"), JSON.stringify(recording, null, 1) + "\n");
console.log(`wrote native/fixtures/local-views.json (${recording.scenarios.length} scenarios, ${recording.ported.length} views)`);
