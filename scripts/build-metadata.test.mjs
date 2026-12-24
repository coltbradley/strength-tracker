import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const script = fileURLToPath(new URL("./build-metadata.mjs", import.meta.url));
test("build metadata records exact source, package version and current UTC clock", async () => {
  const sha = "1234567890abcdef1234567890abcdef12345678";
  const before = Date.now();
  const result = spawnSync(process.execPath, [script], {
    env: { GITHUB_SHA: sha }, encoding: "utf8",
  });
  const after = Date.now();
  assert.equal(result.status, 0, result.stderr);
  const fields = Object.fromEntries(result.stdout.trim().split("\n").map((line) => line.split("=")));
  const pkg = JSON.parse(await readFile(new URL("../pwa/package.json", import.meta.url), "utf8"));
  assert.equal(fields.sha, sha);
  assert.equal(fields.version, pkg.version);
  assert.equal(new Date(fields.built_at).toISOString(), fields.built_at);
  assert.ok(Date.parse(fields.built_at) >= before && Date.parse(fields.built_at) <= after);
});

test("invalid or missing source SHA fails before publishing metadata", () => {
  for (const sha of ["", "main", "abc123"]) {
    const result = spawnSync(process.execPath, [script], { env: { GITHUB_SHA: sha }, encoding: "utf8" });
    assert.notEqual(result.status, 0);
    assert.equal(result.stdout, "");
    assert.match(result.stderr, /full source commit/);
  }
});

// ST-118 item 5: replay-payloads.mjs imports pwa/src/lib/mutationOps.ts as it
// is. Node strips types without a flag only from 22.18; before that the script
// fails with ERR_UNKNOWN_FILE_EXTENSION. npm warns (EBADENGINE) from this range.
test("the scripts package asks for a Node that runs replay-payloads.mjs", async () => {
  const read = async (file) => JSON.parse(await readFile(new URL(file, import.meta.url), "utf8"));
  assert.match(await readFile(new URL("./replay-payloads.mjs", import.meta.url), "utf8"), /^import .*\.ts";$/m,
    "it still imports TypeScript");
  const { engines } = await read("./package.json");
  const floor = /^>=(\d+)\.(\d+)/.exec(engines.node);
  assert.ok(floor, `no major.minor floor in "${engines.node}"`);
  const [major, minor] = floor.slice(1).map(Number);
  assert.ok(major > 22 || (major === 22 && minor >= 18), `"${engines.node}" admits a Node without type stripping`);
  assert.deepEqual((await read("./package-lock.json")).packages[""].engines, engines, "the lockfile agrees");
});
