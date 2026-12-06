import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, writeFile, readFile, rm } from "node:fs/promises";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { randomUUID } from "node:crypto";

const here = dirname(fileURLToPath(import.meta.url));

async function runWithFakeCli(user, check) {
  const dir = await mkdtemp(join(tmpdir(), "strength-fetch-turns-"));
  const marker = join(dir, "called.json");
  const outputName = `test-turns-${randomUUID()}.json`;
  try {
    await writeFile(join(dir, "supabase"), `#!${process.execPath}\n` +
      `import {writeFileSync} from 'node:fs';\n` +
      `writeFileSync(process.env.FETCH_TURNS_MARKER, JSON.stringify(process.argv.slice(2)));\n` +
      `console.log(JSON.stringify({rows:[]}));\n`, {mode: 0o755});
    const result = spawnSync(process.execPath, [join(here, "fetch-turns.mjs"),
      "--user", user, "--out", outputName], {encoding: "utf8",
      env: {...process.env, PATH: `${dir}:${process.env.PATH}`, FETCH_TURNS_MARKER: marker}});
    await check(result, marker, join(here, outputName));
  } finally {
    await rm(dir, {recursive:true, force:true});
    await rm(join(here, outputName), {force:true});
  }
}

test("BE-056: malformed user IDs never invoke the query runner", async () => {
  for (const user of ["' OR true --", "not-a-uuid", "00000000-0000-0000-0000-000000000000\n"]) {
    await runWithFakeCli(user, async (result, marker) => {
      assert.notEqual(result.status, 0);
      await assert.rejects(readFile(marker), {code:"ENOENT"});
      assert.match(result.stderr, /UUID/i);
    });
  }
});

test("a valid UUID keeps the query scoped to that user", async () => {
  const user = "21b6ec8a-4224-4b62-bf4b-2e003bdd5e3a";
  await runWithFakeCli(user, async (result, marker, output) => {
    assert.equal(result.status, 0, result.stderr);
    const args = JSON.parse(await readFile(marker, "utf8"));
    assert.deepEqual(args.slice(0,2), ["db", "query"]);
    assert.match(args[2], new RegExp(`where user_id = '${user}' and prompt is not null`));
    assert.equal(args[3], "--linked");
    assert.deepEqual(JSON.parse(await readFile(output, "utf8")), []);
  });
});
