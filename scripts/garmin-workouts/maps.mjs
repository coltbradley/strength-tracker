#!/usr/bin/env node
// Copy a Garmin map (.img) to the watch over USB with read-back (ST-115).
//
//   node scripts/garmin-workouts/maps.mjs MAP.img [--folder /GARMIN] [--as NAME.img]
//                                         [--reserve-mb 512] [--dry-run] [--out DIR]
//   node scripts/garmin-workouts/maps.mjs --survey      # free space and .img files already on the watch
//
// Before copying it checks that the file is a Garmin IMG (DSKIMG/GARMIN
// signatures), that the watch has room for it plus a reserve (so activities
// can still be recorded), and that no file of that name exists in the target
// folder. After copying it reads the file back and compares SHA-256 hashes;
// only then does it print "Copied to your watch". It never deletes,
// overwrites or renames anything on the watch. It downloads nothing: bring
// your own .img.
import { createHash } from 'node:crypto';
import { constants, copyFileSync, createReadStream, mkdirSync, mkdtempSync, openSync, readSync, closeSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DeliveryError, libmtp } from './deliver.mjs';

export const DEFAULT_RESERVE_MB = 512;
const MB = 1024 * 1024;

/** True when the first bytes look like a Garmin IMG container. */
export function isGarminImg(head) {
  const at = (off, text) => Buffer.from(head.subarray(off, off + text.length)).toString('latin1') === text;
  return head.length >= 0x48 && at(0x10, 'DSKIMG\0') && at(0x41, 'GARMIN\0');
}

export function sha256File(path) {
  return new Promise((res, rej) => {
    const h = createHash('sha256');
    createReadStream(path).on('data', (d) => h.update(d)).on('error', rej).on('end', () => res(h.digest('hex')));
  });
}

function readHead(path) {
  const fd = openSync(path, 'r');
  try {
    const buf = Buffer.alloc(0x200);
    const n = readSync(fd, buf, 0, buf.length, 0);
    return buf.subarray(0, n);
  } finally {
    closeSync(fd);
  }
}

const fmt = (b) => (b >= 1024 * MB ? `${(b / 1024 / MB).toFixed(2)} GB` : `${(b / MB).toFixed(1)} MB`);

/**
 * @returns {{status: 'dry-run'|'copied'|'already-there', remote, id?, sha256, size, free}}
 */
export async function copyMapToWatch({
  localPath, fileName = basename(localPath), folderPath = '/GARMIN', reserveBytes = DEFAULT_RESERVE_MB * MB,
  workDir, dryRun = false, device = libmtp, log = () => {},
}) {
  if (!/^[\w.-]+\.img$/i.test(fileName)) throw new DeliveryError(`device name must be a plain NAME.img, got ${fileName}`);
  const size = statSync(localPath).size;
  if (!isGarminImg(readHead(localPath))) throw new DeliveryError(`${localPath} is not a Garmin IMG map (no DSKIMG/GARMIN signature)`);
  const sha = await sha256File(localPath);
  const { free, capacity } = await device.storage();
  log(`Watch storage: ${fmt(free)} free of ${capacity ? fmt(capacity) : 'unknown'}; map is ${fmt(size)}, reserve ${fmt(reserveBytes)}`);
  if (size + reserveBytes > free) {
    throw new DeliveryError(`not enough space: the map needs ${fmt(size)} plus a ${fmt(reserveBytes)} reserve, the watch has ${fmt(free)} free. Nothing copied or removed.`);
  }
  const folder = await device.folder(folderPath);
  const remote = `${folderPath}/${fileName}`;
  const same = (await device.list()).filter((f) => f.parent === folder.id && f.name.toLowerCase() === fileName.toLowerCase());
  if (same.length > 0) {
    const f = same[0];
    if (f.size === size) {
      const back = join(workDir, `existing-${fileName}`);
      await device.fetch(f.id, back);
      const match = (await sha256File(back)) === sha;
      rmSync(back, { force: true });
      if (match) return { status: 'already-there', remote, id: f.id, sha256: sha, size, free };
    }
    throw new DeliveryError(`${remote} already exists on the watch with different contents (object ${f.id}). Not overwriting it; use --as NEWNAME.img.`);
  }
  if (dryRun) return { status: 'dry-run', remote, sha256: sha, size, free };

  // mtp-sendfile names the device file after the local file, so stage it
  // under the device name (an APFS clone: instant, no extra space).
  let sendPath = localPath;
  if (basename(localPath) !== fileName) {
    sendPath = join(workDir, fileName);
    copyFileSync(localPath, sendPath, constants.COPYFILE_FICLONE);
  }
  await device.send(sendPath, remote);
  const after = (await device.list()).filter((f) => f.parent === folder.id && f.name === fileName);
  if (after.length !== 1) throw new DeliveryError(`Sent ${remote}, but the folder listing shows ${after.length} files with that name. Not claiming it arrived.`);
  const { id } = after[0];
  if (after[0].size !== size) {
    throw new DeliveryError(`${remote} (object ${id}) is ${after[0].size} bytes on the watch, ${size} sent. It was left on the watch; do not use it.`);
  }
  const back = join(workDir, `readback-${fileName}`);
  await device.fetch(id, back);
  const backSha = await sha256File(back);
  rmSync(back, { force: true });
  if (backSha !== sha) {
    throw new DeliveryError(`Read-back of ${remote} (object ${id}) has SHA-256 ${backSha}, sent ${sha}. It was left on the watch; do not use it.`);
  }
  return { status: 'copied', remote, id, sha256: sha, size, free };
}

/** Free space plus every .img already on the watch, read-only. */
export async function surveyMaps(device = libmtp) {
  const storage = await device.storage();
  const imgs = (await device.list()).filter((f) => /\.img$/i.test(f.name ?? ''));
  return { storage, imgs };
}

function parseArgs(argv) {
  const a = { folder: '/GARMIN', reserveMb: DEFAULT_RESERVE_MB, dryRun: false, survey: false };
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    const val = () => {
      if (argv[i + 1] == null) throw new DeliveryError(`${k} needs a value`);
      return argv[++i];
    };
    if (k === '--folder') a.folder = val();
    else if (k === '--as') a.as = val();
    else if (k === '--reserve-mb') a.reserveMb = Number(val());
    else if (k === '--dry-run') a.dryRun = true;
    else if (k === '--survey') a.survey = true;
    else if (k === '--out') a.out = val();
    else if (!a.map && !k.startsWith('--')) a.map = k;
    else throw new DeliveryError(`unknown argument ${k}`);
  }
  if (!a.survey && !a.map) throw new DeliveryError('usage: maps.mjs MAP.img [--folder /GARMIN] [--as NAME.img] [--dry-run] | --survey');
  if (!/^(\/[\w.-]+)+$/.test(a.folder)) throw new DeliveryError(`--folder must be an absolute device path like /GARMIN, got ${a.folder}`);
  if (!Number.isFinite(a.reserveMb) || a.reserveMb < 0) throw new DeliveryError('--reserve-mb must be a non-negative number');
  return a;
}

async function main(argv) {
  const a = parseArgs(argv);
  if (a.survey) {
    const { storage, imgs } = await surveyMaps();
    console.log(`Storage: ${fmt(storage.free)} free of ${storage.capacity ? fmt(storage.capacity) : 'unknown'}`);
    console.log(imgs.length ? imgs.map((f) => `  object ${f.id} in folder ${f.parent}: ${f.name} (${fmt(f.size)})`).join('\n') : '  no .img files visible over MTP');
    return;
  }
  const workDir = a.out ? resolve(a.out) : mkdtempSync(join(tmpdir(), 'st-map-'));
  mkdirSync(workDir, { recursive: true });
  const r = await copyMapToWatch({
    localPath: resolve(a.map), fileName: a.as ?? basename(a.map), folderPath: a.folder,
    reserveBytes: a.reserveMb * MB, workDir, dryRun: a.dryRun, log: (m) => console.log(m),
  });
  if (r.status === 'dry-run') console.log(`Dry run: ${r.remote} would fit and does not exist yet (sha256 ${r.sha256}). Nothing copied.`);
  else if (r.status === 'already-there') console.log(`Already on your watch: ${r.remote} (object ${r.id}) has the same SHA-256; nothing copied.`);
  else console.log(`Copied to your watch: ${r.remote} (object ${r.id}, ${fmt(r.size)}, read back with the same SHA-256).`);
  if (r.status === 'copied') console.log('Not yet proven: that the watch uses it. Unplug, then check Settings > Map > Map Manager (or Map > Configure Maps) for the map and enable it.');
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).catch((err) => {
    console.error(`NOT copied to your watch: ${err instanceof DeliveryError ? err.message : err.stack}`);
    process.exit(1);
  });
}
