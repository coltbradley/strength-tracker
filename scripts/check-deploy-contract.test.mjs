import assert from "node:assert/strict";
import { readdirSync, statSync } from "node:fs";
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

// ---------------------------------------------------------------------------
// ST-66: the deploy runs the backend checks itself, before anything reaches
// production, so a release never depends on ci.yml having run or passed.

/** The text of one top-level job, from its key to the next job's key. */
function job(text, name) {
  const start = text.indexOf(`\n  ${name}:\n`);
  assert.ok(start >= 0, `no job ${name}`);
  const rest = text.slice(start + 1);
  const next = rest.slice(1).search(/\n  [a-z][\w-]*:\n/);
  return next < 0 ? rest : rest.slice(0, next + 1);
}

/** The text without its comment lines, so prose about a rule cannot trip it. */
const code = (t) => t.split("\n").filter((l) => !l.trimStart().startsWith("#")).join("\n");

/** Steps of a job as text chunks (steps sit at six spaces in both workflows). */
const steps = (jobText) => jobText.split(/\n      - /).slice(1);

/** { "supabase/functions/x": "deno test ..." } for every deno test step. */
function denoTests(jobText) {
  const out = {};
  for (const s of steps(jobText)) {
    const dir = s.match(/working-directory: (\S+)/)?.[1];
    const t = s.match(/(deno test[^\n]*)/)?.[1];
    if (dir && t) out[dir] = t.trim();
  }
  return out;
}

const GATE = [
  "node scripts/build-exercise-seed.mjs",
  "npm --prefix scripts ci",
  "node scripts/validate-db.mjs",
  "node scripts/check-selects.mjs",
  "node scripts/check-invariants.mjs --base",
  "node scripts/write-inventory.mjs --check",
];

test("ST-66: the supabase job runs every backend check before link, db push and any function deploy", async () => {
  const sb = code(job(await yaml(), "supabase"));
  const pushAt = sb.indexOf("run: supabase db push");
  const linkAt = sb.indexOf("run: supabase link");
  const deployAt = sb.indexOf("run: supabase functions deploy");
  assert.ok(pushAt > 0 && linkAt > 0 && deployAt > pushAt, "link, db push, then functions");
  let last = sb.indexOf("- id: gate");
  assert.ok(last > 0, "the secrets gate stays first, so missing settings fail fast");
  for (const cmd of GATE) {
    const at = sb.indexOf(cmd);
    assert.ok(at >= 0, `missing backend check: ${cmd}`);
    assert.ok(at > last, `${cmd} is out of order`);
    assert.ok(at < linkAt && at < pushAt && at < deployAt, `${cmd} must run before anything touches production`);
    last = at;
  }
});

test("ST-66: every function the job deploys is typechecked and tested first, with ci.yml's flags", async () => {
  const text = await yaml();
  const sb = code(job(text, "supabase"));
  const ci = code(job(await readFile(join(root, ".github/workflows/ci.yml"), "utf8"), "mcp-server"));
  const pushAt = sb.indexOf("run: supabase db push");
  const deployed = [...sb.matchAll(/supabase functions deploy ([\w-]+)/g)].map((m) => m[1]);
  assert.deepEqual(deployed.sort(), ["coach", "endurance-sync", "mcp-server", "push-alerts"]);
  const gateTests = denoTests(sb.slice(0, pushAt));
  const ciTests = denoTests(ci);
  for (const fn of deployed) {
    const dir = `supabase/functions/${fn}`;
    assert.ok(gateTests[dir], `${fn} deploys without deno test before db push`);
    assert.equal(gateTests[dir], ciTests[dir], `${fn}: deploy runs a different deno test than ci.yml`);
    const step = steps(sb.slice(0, pushAt)).find((s) => s.includes(`working-directory: ${dir}`));
    assert.match(step, /deno check index\.ts/, `${fn} is not typechecked before deploy`);
  }
});

test("ST-66: the gate fails closed", async () => {
  const sb = code(job(await yaml(), "supabase"));
  assert.equal(sb.includes("continue-on-error"), false, "a check that may fail cannot gate");
  assert.equal(/\|\|\s*true/.test(sb), false, "a check that may fail cannot gate");
  // A status function in a step's `if:` would let it run after a failed check.
  assert.equal(/if:.*\b(always|failure|cancelled)\(\)/.test(sb), false);
  // Pages publishes only behind a supabase job that did not fail.
  const pages = job(await yaml(), "pages");
  assert.match(pages, /needs: \[changes, supabase\]/);
  assert.match(pages, /needs\.supabase\.result != 'failure'/);
});

test("ST-66: no wall-clock or server-backed test in the deploy gate", async () => {
  const sb = code(job(await yaml(), "supabase"));
  for (const t of ["view-perf", "sync-pull", "plan-confirm-race", "advisor-lints", "live-load-sync"]) {
    assert.equal(sb.includes(t), false, `${t} is timing- or server-dependent; keep it in ci.yml`);
  }
});

test("ST-66: check-invariants diffs against the main head this push replaced", async () => {
  const sb = job(await yaml(), "supabase");
  const checkout = steps(sb).find((s) => s.startsWith("uses: actions/checkout@"));
  assert.match(checkout, /fetch-depth: 0/, "a depth-1 checkout has no base to diff against");
  const inv = steps(sb).find((s) => s.includes("node scripts/check-invariants.mjs"));
  assert.match(inv, /github\.event\.before/);
  assert.match(inv, /HEAD\^1/, "a dispatch or force-push falls back to the first parent");
});

test("the Supabase CLI stays pinned to an exact version", async () => {
  const sb = job(await yaml(), "supabase");
  const cli = steps(sb).find((s) => s.includes("uses: supabase/setup-cli@"));
  assert.match(cli, /^\s*version: \d+\.\d+\.\d+$/m);
  assert.equal(/version: latest/.test(cli), false);
});

// Workflow pins (BE-087, docs/deploy.md "Pinned actions and tools"): every
// workflow, not only deploy.yml, runs pinned actions with a least-privilege
// token and one exact Deno version.
const workflowFiles = ["ci.yml", "deploy.yml", "swift.yml", "live-load-sync.yml"];
const workflow = (name) => readFile(join(root, ".github/workflows", name), "utf8");

test("every action in every workflow is pinned to a full commit SHA with its release in a comment", async () => {
  for (const name of workflowFiles) {
    const uses = (await workflow(name))
      .split("\n")
      .filter((l) => /^\s*(- )?uses:/.test(l));
    assert.ok(uses.length > 0, `${name}: expected at least one uses:`);
    for (const l of uses) {
      assert.match(l, /uses: [\w.-]+\/[\w./-]+@[0-9a-f]{40} # v\d+\.\d+\.\d+/, `${name}: ${l.trim()}`);
    }
  }
});

test("every workflow starts with no token permissions and each job asks for its own", async () => {
  for (const name of workflowFiles) {
    const text = await workflow(name);
    assert.match(text, /^permissions: \{\}$/m, `${name}: workflow-level permissions: {}`);
    const jobsText = text.slice(text.indexOf("\njobs:\n"));
    const jobCount = (jobsText.match(/^  [\w-]+:$/gm) ?? []).length;
    const perJob = (jobsText.match(/^    permissions:$/gm) ?? []).length;
    assert.ok(jobCount > 0 && perJob === jobCount, `${name}: ${perJob} of ${jobCount} jobs declare permissions`);
  }
});

test("Deno is pinned to one exact version, the same in ci.yml, deploy.yml and the cloud setup", async () => {
  const versions = [];
  for (const name of ["ci.yml", "deploy.yml"]) {
    const text = code(await workflow(name));
    const env = text.match(/^env:\n  DENO_VERSION: "(\d+\.\d+\.\d+)"$/m);
    assert.ok(env, `${name}: one workflow-level DENO_VERSION with an exact version`);
    assert.equal((text.match(/deno-version:/g) ?? []).length, 1, `${name}: one setup-deno input`);
    assert.match(text, /deno-version: \$\{\{ env\.DENO_VERSION \}\}/, `${name}: setup-deno reads DENO_VERSION`);
    versions.push(env[1]);
  }
  const setup = await readFile(join(root, "scripts/cloud/environment-setup.sh"), "utf8");
  versions.push(setup.match(/npm install -g deno@(\d+\.\d+\.\d+)\b/)?.[1]);
  assert.equal(new Set(versions).size, 1, `Deno versions disagree: ${versions.join(", ")}`);
});

test("ST-68: every *.test.mjs under scripts/ and pwa/e2e/ runs in ci.yml, found by glob or named in its own step", async () => {
  const found = [];
  const walk = (dir) => {
    for (const entry of readdirSync(join(root, dir))) {
      if (entry === "node_modules") continue;
      const rel = `${dir}/${entry}`;
      if (statSync(join(root, rel)).isDirectory()) walk(rel);
      else if (entry.endsWith(".test.mjs")) found.push(rel);
    }
  };
  walk("scripts");
  walk("pwa/e2e");
  const ci = code(await workflow("ci.yml"));
  const sweep = ci.match(/grep -Ev '([^']+)'/);
  assert.ok(sweep, "ci.yml: the node:test sweep with its exclusion pattern");
  assert.match(ci, /find scripts pwa\/e2e -name '\*\.test\.mjs'/, "the sweep covers scripts/ and pwa/e2e/");
  const excluded = new RegExp(sweep[1]);
  for (const file of found) {
    if (!excluded.test(file)) continue; // the sweep runs it
    // Excluded from the sweep: a step of its own must name it.
    assert.ok(ci.includes(file), `${file} is excluded from the sweep but no ci.yml step names it`);
  }
  assert.ok(found.length > 20, "found the test files");
});

test("ST-68: every job in ci.yml, swift.yml and live-load-sync.yml has a timeout of at least 20 minutes", async () => {
  // deploy.yml has none on purpose: a timeout there is a cancellation of a
  // production deploy.
  for (const name of ["ci.yml", "swift.yml", "live-load-sync.yml"]) {
    const text = await workflow(name);
    const jobsText = text.slice(text.indexOf("\njobs:\n"));
    const jobCount = (jobsText.match(/^  [\w-]+:$/gm) ?? []).length;
    const timeouts = [...jobsText.matchAll(/^    timeout-minutes: (\d+)$/gm)].map((m) => Number(m[1]));
    assert.ok(jobCount > 0 && timeouts.length === jobCount, `${name}: ${timeouts.length} of ${jobCount} jobs have timeout-minutes`);
    for (const t of timeouts) assert.ok(t >= 20, `${name}: timeout ${t} is too short`);
  }
});

test("ST-68: ci.yml validates the issue register; deploy.yml's Node comes from .nvmrc", async () => {
  assert.match(code(await workflow("ci.yml")), /run: node scripts\/validate-issue-register\.mjs$/m);
  const deploy = code(await workflow("deploy.yml"));
  assert.doesNotMatch(deploy, /node-version: \d/, "deploy.yml hardcodes a Node version");
  assert.match(deploy, /node-version-file: \.nvmrc/);
});
