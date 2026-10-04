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
