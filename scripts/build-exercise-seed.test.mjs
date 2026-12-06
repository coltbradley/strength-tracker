import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, cp, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

test('seed generation succeeds with network disabled and produces identical bytes', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'strength-seed-'));
  try {
    const outputs = [join(dir, 'first.sql'), join(dir, 'second.sql')];
    for (const output of outputs) {
      const result = spawnSync(process.execPath, [
        '--import', 'data:text/javascript,globalThis.fetch=()=>Promise.reject(new Error("network forbidden"))',
        'scripts/build-exercise-seed.mjs', '--output', output,
      ], { encoding: 'utf8' });
      assert.equal(result.status, 0, result.stderr);
    }
    const first = await readFile(outputs[0], 'utf8');
    assert.equal(first, await readFile(outputs[1], 'utf8'));
    assert.match(first, /where exercises.source = 'free-exercise-db';/);
    assert.doesNotMatch(first, /-- Generated:/);
  } finally { await rm(dir, { recursive: true, force: true }); }
});

for (const failure of ['corrupt', 'missing', 'wrong revision']) {
  test(`a ${failure} fixture refuses to emit seed SQL`, async () => {
    const dir = await mkdtemp(join(tmpdir(), 'strength-seed-invalid-'));
    try {
      await cp('scripts/build-exercise-seed.mjs', join(dir, 'build-exercise-seed.mjs'));
      await cp('scripts/fixtures', join(dir, 'fixtures'), { recursive: true });
      const input = join(dir, 'fixtures/free-exercise-db/exercises.json');
      if (failure === 'corrupt') await writeFile(input, '[]');
      if (failure === 'missing') await rm(input);
      if (failure === 'wrong revision') {
        const manifestPath = join(dir, 'fixtures/free-exercise-db/source.json');
        const manifest = JSON.parse(await readFile(manifestPath, 'utf8'));
        manifest.revision = 'main';
        await writeFile(manifestPath, JSON.stringify(manifest));
      }
      const output = join(dir, 'seed.sql');
      const result = spawnSync(process.execPath, [join(dir, 'build-exercise-seed.mjs'), '--output', output], { encoding: 'utf8' });
      assert.notEqual(result.status, 0);
      assert.match(result.stderr, failure === 'corrupt' ? /checksum mismatch/ : failure === 'missing' ? /ENOENT/ : /Invalid pinned/);
      await assert.rejects(readFile(output), { code: 'ENOENT' });
    } finally { await rm(dir, { recursive: true, force: true }); }
  });
}
