// Tests for map copying (ST-115) against a fake MTP device.
//   node --test scripts/garmin-workouts/maps.test.mjs
import assert from 'node:assert/strict';
import { copyFileSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { findFolderPath, parseStorage } from './deliver.mjs';
import { copyMapToWatch, isGarminImg, surveyMaps } from './maps.mjs';

const MB = 1024 * 1024;
const GARMIN = 16777216;

function fakeImg(dir, name = 'race-area.img', size = 4096, seed = 1) {
  const b = Buffer.alloc(size, seed);
  b.write('DSKIMG\0', 0x10, 'latin1');
  b.write('GARMIN\0', 0x41, 'latin1');
  const p = join(dir, name);
  writeFileSync(p, b);
  return p;
}

function fakeDevice({ free = 1000 * MB, files = [], corrupt = false } = {}) {
  const store = new Map(files.map((f) => [f.id, f]));
  let next = 500;
  const calls = { send: 0 };
  return {
    calls, store,
    async storage() { return { free, capacity: 32000 * MB }; },
    async folder(path) {
      if (path !== '/GARMIN') throw new Error(`unexpected folder ${path}`);
      return { id: GARMIN, device: 'Fake fenix' };
    },
    async list() { return [...store.values()].map(({ id, name, parent, bytes }) => ({ id, name, parent, size: bytes.length })); },
    async send(local, remote) {
      calls.send++;
      let bytes = readFileSync(local);
      if (corrupt) { bytes = Buffer.from(bytes); bytes[100] ^= 0xff; }
      store.set(++next, { id: next, name: remote.split('/').pop(), parent: GARMIN, bytes });
    },
    async fetch(id, path) { writeFileSync(path, store.get(id).bytes); },
  };
}

const work = () => mkdtempSync(join(tmpdir(), 'st-maps-test-'));

test('IMG signature check', () => {
  const d = work();
  assert.ok(isGarminImg(readFileSync(fakeImg(d))));
  assert.equal(isGarminImg(Buffer.alloc(4096)), false);
  assert.equal(isGarminImg(Buffer.from('short')), false);
});

test('copied only after a SHA-256 read-back match', async () => {
  const d = work();
  const device = fakeDevice();
  const r = await copyMapToWatch({ localPath: fakeImg(d), workDir: d, device });
  assert.equal(r.status, 'copied');
  assert.equal(r.remote, '/GARMIN/race-area.img');
  assert.equal(device.calls.send, 1);
});

test('--as stages the file under the device name', async () => {
  const d = work();
  const device = fakeDevice();
  const r = await copyMapToWatch({ localPath: fakeImg(d), fileName: 'ST_Chamonix.img', workDir: d, device });
  assert.equal(r.remote, '/GARMIN/ST_Chamonix.img');
  assert.equal([...device.store.values()][0].name, 'ST_Chamonix.img');
});

test('a corrupted read-back is reported, never "copied"', async () => {
  const d = work();
  await assert.rejects(copyMapToWatch({ localPath: fakeImg(d), workDir: d, device: fakeDevice({ corrupt: true }) }), /SHA-256 .* sent .* left on the watch/);
});

test('refuses when space is short, before touching the device files', async () => {
  const d = work();
  const device = fakeDevice({ free: 600 * MB });
  await assert.rejects(
    copyMapToWatch({ localPath: fakeImg(d, 'big.img', 200 * MB), workDir: d, device }),
    /not enough space: the map needs 200.0 MB plus a 512.0 MB reserve, the watch has 600.0 MB free/,
  );
  assert.equal(device.calls.send, 0);
});

test('same name: identical is already there; different is refused; nothing overwritten', async () => {
  const d = work();
  const p = fakeImg(d);
  const same = fakeDevice({ files: [{ id: 9, name: 'race-area.img', parent: GARMIN, bytes: readFileSync(p) }] });
  assert.equal((await copyMapToWatch({ localPath: p, workDir: d, device: same })).status, 'already-there');
  const other = readFileSync(fakeImg(work(), 'race-area.img', 4096, 2));
  const diff = fakeDevice({ files: [{ id: 9, name: 'RACE-AREA.IMG', parent: GARMIN, bytes: other }] });
  await assert.rejects(copyMapToWatch({ localPath: p, workDir: d, device: diff }), /already exists .* Not overwriting/);
  assert.equal(diff.calls.send, 0);
  assert.deepEqual(diff.store.get(9).bytes, other);
});

test('rejects files that are not Garmin maps and unsafe names', async () => {
  const d = work();
  const p = join(d, 'notes.img');
  writeFileSync(p, Buffer.alloc(1024));
  await assert.rejects(copyMapToWatch({ localPath: p, workDir: d, device: fakeDevice() }), /not a Garmin IMG/);
  const ok = fakeImg(d);
  await assert.rejects(copyMapToWatch({ localPath: ok, fileName: '../x.img', workDir: d, device: fakeDevice() }), /plain NAME.img/);
  copyFileSync(ok, join(d, 'x.txt'));
  await assert.rejects(copyMapToWatch({ localPath: join(d, 'x.txt'), workDir: d, device: fakeDevice() }), /plain NAME.img/);
});

test('dry run checks everything and sends nothing', async () => {
  const d = work();
  const device = fakeDevice();
  const r = await copyMapToWatch({ localPath: fakeImg(d), workDir: d, device, dryRun: true });
  assert.equal(r.status, 'dry-run');
  assert.equal(device.calls.send, 0);
});

test('survey lists .img files and free space', async () => {
  const d = work();
  const device = fakeDevice({ files: [{ id: 3, name: 'gmapsupp.img', parent: GARMIN, bytes: readFileSync(fakeImg(d)) }, { id: 4, name: 'a.fit', parent: GARMIN, bytes: Buffer.alloc(1) }] });
  const s = await surveyMaps(device);
  assert.deepEqual(s.imgs.map((f) => f.name), ['gmapsupp.img']);
  assert.equal(s.storage.free, 1000 * MB);
});

test('parses folder paths at any depth and mtp-detect storage', () => {
  const folders = ['16777216\tGARMIN', '16777239\t  Workouts', '16777711\t    Schedule', '16777240\t  Courses', '99\tOTHER', '100\t  Courses'].join('\n');
  assert.equal(findFolderPath(folders, '/GARMIN'), 16777216);
  assert.equal(findFolderPath(folders, '/GARMIN/Courses'), 16777240);
  assert.equal(findFolderPath(folders, '/GARMIN/Workouts/Schedule'), 16777711);
  assert.equal(findFolderPath(folders, '/OTHER/Courses'), 100);
  assert.equal(findFolderPath(folders, '/GARMIN/Maps'), null);
  assert.deepEqual(parseStorage('   StorageID: 0x00020001\n      MaxCapacity: 32000000000\n      FreeSpaceInBytes: 21000000000\n'), { capacity: 32000000000, free: 21000000000 });
  assert.equal(parseStorage('nothing'), null);
});
