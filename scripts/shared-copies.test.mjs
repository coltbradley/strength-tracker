// Modules that are COPIED rather than shared, because each edge function is its
// own Deno project with its own import map and deploy, and the PWA is a third
// toolchain. A copy that drifts is two behaviours wearing one name, so every
// copy must be byte-identical to its canonical file. setLoad.ts has its own
// check in load-integrity.test.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");

const groups = [
  {
    canonical: "supabase/functions/mcp-server/lib/sentry.ts",
    copies: [
      "supabase/functions/coach/sentry.ts",
      "supabase/functions/push-alerts/lib/sentry.ts",
      "supabase/functions/endurance-sync/sentry.ts",
    ],
  },
  {
    canonical: "pwa/src/lib/clockSkew.ts",
    copies: ["supabase/functions/mcp-server/lib/clockSkew.ts"],
  },
];

for (const { canonical, copies } of groups) {
  for (const copy of copies) {
    test(`${copy} is byte-identical to ${canonical}`, async () => {
      const want = await readFile(join(root, canonical), "utf8");
      const got = await readFile(join(root, copy), "utf8");
      assert.equal(got, want, `copy ${canonical} over ${copy}`);
    });
  }
}
