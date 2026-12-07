import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const yaml = () => readFile(join(root, ".github/workflows/deploy.yml"), "utf8");

test("deploy does not wait on CI", async () => {
  const text = await yaml();
  assert.equal(text.includes("workflow_run"), false);
  assert.match(text, /^on:\n  push:\n    branches: \[main\]/m);
  assert.equal(/\n\s+needs:.*\bci\b/.test(text), false);
});

test("a supabase-path push with missing secrets fails the supabase job", async () => {
  const text = await yaml();
  assert.match(text, /if: needs\.changes\.outputs\.supabase == 'true'/);
  const gateStart = text.indexOf("- id: gate");
  const smokeStart = text.indexOf("- name: smoke");
  assert.ok(gateStart >= 0 && smokeStart > gateStart, "gate step must precede smoke");
  const gateSlice = text.slice(gateStart, smokeStart);
  assert.equal(gateSlice.includes('echo "on=false"'), true);
  assert.match(gateSlice, /exit 1/);
  assert.equal(
    /on=false[\s\S]*exit 0/.test(gateSlice),
    false,
    "missing secrets must not skip-success",
  );
});

test("pages still waits on a failed supabase job and proceeds when it is skipped", async () => {
  const text = await yaml();
  assert.match(text, /needs: \[changes, supabase\]/);
  assert.match(text, /needs\.supabase\.result != 'failure'/);
  assert.match(text, /always\(\)/);
});

test("pages runs the PWA env checker before vite build", async () => {
  const text = await yaml();
  const pages = text.slice(text.indexOf("name: publish PWA"));
  const checkAt = pages.indexOf("node scripts/check-pwa-env.mjs");
  const buildAt = pages.indexOf("npm run build");
  assert.ok(checkAt >= 0, "missing check-pwa-env.mjs");
  assert.ok(buildAt > checkAt, "env checker must run before npm run build");
});

test("pages smokes the published app and prints a receipt", async () => {
  const text = await yaml();
  const afterPublish = text.slice(text.indexOf("peaceiris/actions-gh-pages"));
  assert.match(afterPublish, /curl /);
  assert.match(afterPublish, /github\.sha/);
  assert.match(afterPublish, /github\.run_id/);
  assert.equal(afterPublish.includes("SUPABASE_ACCESS_TOKEN"), false);
  assert.equal(afterPublish.includes("SUPABASE_DB_PASSWORD"), false);
  assert.equal(afterPublish.includes("SERVICE_ROLE"), false);
});

test("pages smoke reads the served build SHA back, not the one it meant to publish", async () => {
  const text = await yaml();
  const smoke = text.slice(text.indexOf("- name: smoke"));
  assert.match(smoke, /build\.json/, "smoke must fetch the served build stamp");
  assert.match(smoke, /served_sha/, "smoke must compare a served SHA");
  assert.match(smoke, /"\$served_sha" != "\$\{\{ github\.sha \}\}"/, "a mismatch must fail the job");
});

test("the PWA build emits build.json from VITE_BUILD_SHA", async () => {
  const cfg = await readFile(join(root, "pwa/vite.config.ts"), "utf8");
  assert.match(cfg, /fileName: "build\.json"/);
  assert.match(cfg, /VITE_BUILD_SHA/);
});

test("BE-088: deploy samples the build clock and separates package version from source SHA", async () => {
  const text = await yaml();
  assert.match(text, /id: build_metadata/);
  assert.match(text, /node scripts\/build-metadata\.mjs >> "\$GITHUB_OUTPUT"/);
  assert.match(text, /VITE_APP_VERSION: \$\{\{ steps\.build_metadata\.outputs\.version \}\}/);
  assert.match(text, /VITE_BUILD_SHA: \$\{\{ steps\.build_metadata\.outputs\.sha \}\}/);
  assert.match(text, /VITE_BUILD_TIME: \$\{\{ steps\.build_metadata\.outputs\.built_at \}\}/);
  assert.equal(text.includes("github.event.repository.updated_at"), false);
  const cfg = await readFile(join(root, "pwa/vite.config.ts"), "utf8");
  assert.match(cfg, /built_at: process\.env\.VITE_BUILD_TIME/);
  assert.match(cfg, /package_version: process\.env\.VITE_APP_VERSION/);
});

test("INFRA-1: push-alerts deploys with the gateway JWT check off, pinned in both places", async () => {
  const text = await yaml();
  assert.match(text, /supabase functions deploy push-alerts --no-verify-jwt/);
  const cfg = await readFile(join(root, "supabase/config.toml"), "utf8");
  assert.match(cfg, /\[functions\.push-alerts\]\s*\nverify_jwt = false/);
  // The old comment claimed turning this off opens subscribe/schedule/cancel.
  // It does not: every non-sweep route calls auth.getUser itself.
  assert.equal(text.includes("would open"), false);
  const fn = await readFile(join(root, "supabase/functions/push-alerts/index.ts"), "utf8");
  const sweepAt = fn.indexOf('route === "sweep"');
  const userAt = fn.indexOf("await resolveUser(req)");
  assert.ok(sweepAt >= 0 && userAt > sweepAt, "resolveUser must follow the sweep branch and precede every other route");
  assert.equal(fn.slice(0, userAt).includes('case "POST subscribe"'), false);
});

test("E-B: endurance-sync deploys with the gateway JWT check off, and /sweep checks its own secret", async () => {
  const text = await yaml();
  assert.match(text, /supabase functions deploy endurance-sync --no-verify-jwt/);
  const cfg = await readFile(join(root, "supabase/config.toml"), "utf8");
  assert.match(cfg, /\[functions\.endurance-sync\]\s*\nverify_jwt = false/);
  const fn = await readFile(join(root, "supabase/functions/endurance-sync/handler.ts"), "utf8");
  const sweepAt = fn.indexOf('mode === "sweep"');
  const secretAt = fn.indexOf("secretsEqual(req.headers.get(\"x-sweep-secret\")");
  const userAt = fn.indexOf("await deps.resolveUser(req)");
  assert.ok(sweepAt >= 0 && secretAt > sweepAt && userAt > secretAt, "sweep checks the secret; every other route resolves the user");
});

test("INFRA-2: a pwa-only push still runs db push before pages publishes", async () => {
  const text = await yaml();
  const filter = text.slice(text.indexOf("- id: filter"), text.indexOf("  supabase:\n"));
  // supabase=true whenever pwa=true, so an earlier failed db push is retried
  // instead of being skipped by a path diff that no longer mentions supabase/.
  assert.match(filter, /s=true/);
  assert.match(filter, /if \[ "\$p" = "true" \]/);
});

test("db push applies out-of-order migrations from parallel branches (--include-all)", async () => {
  const text = await readFile(join(root, ".github/workflows/deploy.yml"), "utf8");
  assert.match(text, /supabase db push --remote --yes --include-all/);
});
