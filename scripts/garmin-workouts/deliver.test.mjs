// Tests for the USB delivery receipts (ST-99), against a fake MTP device.
//   node --test scripts/garmin-workouts/deliver.test.mjs
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { DeliveryError, copyToWatch, findWorkoutsFolder, parseFiles } from './deliver.mjs';

const FOLDER = 16777239;

function fakeDevice({ files = [], corrupt = false, dropOnSend = false, sendFails = false } = {}) {
  const store = new Map(files.map((f) => [f.id, f]));
  let next = 900;
  const calls = { send: 0, deleted: 0 };
  return {
    calls,
    store,
    async garminFolder(name) {
      return { id: name === 'Workouts' ? FOLDER : FOLDER + 1, device: 'Fake fenix' };
    },
    async list() {
      return [...store.values()].map(({ id, name, parent, bytes }) => ({ id, name, parent, size: bytes.length }));
    },
    async send(_local, remote) {
      calls.send++;
      if (sendFails) throw new DeliveryError('mtp-sendfile failed (exit 1): PTP I/O error');
      if (dropOnSend) return;
      const name = remote.split('/').pop();
      const { readFileSync } = await import('node:fs');
      let bytes = readFileSync(_local);
      if (corrupt) bytes = bytes.subarray(0, bytes.length - 1);
      store.set(++next, { id: next, name, parent: FOLDER, bytes });
    },
    async get(id) {
      return store.get(id).bytes;
    },
  };
}

const bytes = Uint8Array.from([14, 16, 1, 2, 3, 4]);
const work = () => mkdtempSync(join(tmpdir(), 'st-deliver-test-'));

test('copied only after read-back matches, and the read-back is checked', async () => {
  const device = fakeDevice({ files: [{ id: 1, name: 'Other.fit', parent: FOLDER, bytes: Uint8Array.from([9]) }] });
  let checked = null;
  const r = await copyToWatch({ bytes, fileName: 'ST_a.fit', workDir: work(), device, check: async (p) => { checked = p; } });
  assert.equal(r.status, 'copied');
  assert.equal(r.remote, '/GARMIN/Workouts/ST_a.fit');
  assert.ok(checked?.endsWith('readback-ST_a.fit'));
  assert.equal(device.store.size, 2); // the existing file is untouched
});

test('a short read-back is reported, never "copied"', async () => {
  const device = fakeDevice({ corrupt: true });
  await assert.rejects(copyToWatch({ bytes, fileName: 'ST_a.fit', workDir: work(), device }), /does not match what was sent: 5 bytes back vs 6 sent/);
});

test('a send that leaves no file is reported', async () => {
  const device = fakeDevice({ dropOnSend: true });
  await assert.rejects(copyToWatch({ bytes, fileName: 'ST_a.fit', workDir: work(), device }), /shows 0 files with that name/);
});

test('a send failure surfaces the tool error', async () => {
  const device = fakeDevice({ sendFails: true });
  await assert.rejects(copyToWatch({ bytes, fileName: 'ST_a.fit', workDir: work(), device }), /PTP I\/O error/);
});

test('same name, different bytes: refused, nothing sent or overwritten', async () => {
  const device = fakeDevice({ files: [{ id: 7, name: 'ST_a.fit', parent: FOLDER, bytes: Uint8Array.from([1]) }] });
  await assert.rejects(copyToWatch({ bytes, fileName: 'ST_a.fit', workDir: work(), device }), /already exists on the watch with different contents/);
  assert.equal(device.calls.send, 0);
  assert.deepEqual(device.store.get(7).bytes, Uint8Array.from([1]));
});

test('same name, same bytes: already there, nothing sent', async () => {
  const device = fakeDevice({ files: [{ id: 7, name: 'ST_a.fit', parent: FOLDER, bytes }] });
  const r = await copyToWatch({ bytes, fileName: 'ST_a.fit', workDir: work(), device });
  assert.equal(r.status, 'already-there');
  assert.equal(device.calls.send, 0);
});

test('a same-named file in another folder does not count', async () => {
  const device = fakeDevice({ files: [{ id: 7, name: 'ST_a.fit', parent: 123, bytes: Uint8Array.from([1]) }] });
  const r = await copyToWatch({ bytes, fileName: 'ST_a.fit', workDir: work(), device });
  assert.equal(r.status, 'copied');
});

test('parses mtp-folders and mtp-files output', () => {
  const folders = [
    'Friendly name: fenix 7 Pro',
    '16777216\tGARMIN',
    '16777238\t  Activity',
    '16777239\t  Workouts',
    '16777711\t    Schedule',
    '99\tOTHER',
    '100\t  Workouts',
  ].join('\n');
  assert.equal(findWorkoutsFolder(folders), 16777239);
  assert.equal(findWorkoutsFolder('99\tOTHER\n100\t  Workouts'), null);
  const files = parseFiles([
    'File ID: 16777729',
    '   Filename: 20m Threshold _workout.fit',
    '   File size 255 (0x00000000000000FF) bytes',
    '   Parent ID: 16777239',
    '   Storage ID: 0x00020001',
  ].join('\n'));
  assert.deepEqual(files, [{ id: 16777729, name: '20m Threshold _workout.fit', size: 255, parent: 16777239 }]);
});
