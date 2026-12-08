#!/usr/bin/env node
// Deliver a structured run workout to a Garmin watch over USB (ST-99).
//
//   node scripts/garmin-workouts/deliver.mjs WORKOUT.json [--allow-power] [--dry-run] [--out DIR]
//
// 1. Encode WORKOUT.json to a FIT workout file (fit-workout.mjs).
// 2. Decode it with fitdecode and check every step and target round-trips
//    (check_fit_workout.py, via `uv`).
// 3. Copy it into /GARMIN/Workouts on the watch over MTP (libmtp's tools:
//    `brew install libmtp`).
// 4. Read the file back from the watch by its new object id and byte-compare.
//
// Only after step 4 matches does it print "Copied to your watch". That receipt
// proves the bytes are on the watch's storage. It does NOT prove the watch has
// imported the workout or shows its targets: that is the owner looking at
// Training > Workouts, or ("On your watch") the completed run's FIT
// workout_step messages.
//
// It never deletes, overwrites or renames anything on the watch. A file with
// the same name and identical bytes is reported as already there; a different
// one is refused.
import { execFile } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { WorkoutError, encodeWorkout, workoutFileName } from './fit-workout.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const MTP_ENV = { ...process.env, LANG: 'en_US.UTF-8', LC_ALL: 'en_US.UTF-8' };

export class DeliveryError extends Error {}

function run(cmd, args, opts = {}) {
  return new Promise((res) => {
    execFile(cmd, args, { env: MTP_ENV, maxBuffer: 64 << 20, timeout: 120_000, ...opts }, (err, stdout, stderr) => {
      res({ code: err ? (typeof err.code === 'number' ? err.code : 1) : 0, error: err, stdout, stderr });
    });
  });
}

const noise = (s) => s.split('\n').filter((l) => l && !/association type|UTF-8|diacritics|switch your locale|libmtp version/.test(l)).join('\n');

/** Parse `mtp-folders` output to the id of a folder path such as "/GARMIN/Courses". */
export function findFolderPath(foldersOut, path) {
  const want = path.split('/').filter(Boolean);
  if (want.length === 0) return null;
  const stack = [];
  for (const line of foldersOut.split('\n')) {
    const m = /^(\d+)\t( *)(.+)$/.exec(line);
    if (!m) continue;
    const depth = m[2].length / 2;
    stack.length = depth;
    stack.push(m[3]);
    if (stack.length === want.length && stack.every((n, i) => n === want[i])) return Number(m[1]);
  }
  return null;
}

/** Parse `mtp-folders` output to the id of /GARMIN/<name> (a direct child of GARMIN). */
export function findGarminFolder(foldersOut, name) {
  return findFolderPath(foldersOut, `/GARMIN/${name}`);
}

/** Parse `mtp-detect` output to the first storage's capacity and free bytes. */
export function parseStorage(detectOut) {
  const cap = /MaxCapacity:\s*(\d+)/.exec(detectOut);
  const free = /FreeSpaceInBytes:\s*(\d+)/.exec(detectOut);
  return free ? { capacity: cap ? Number(cap[1]) : null, free: Number(free[1]) } : null;
}

/** Parse `mtp-folders` output to the id of /GARMIN/Workouts. */
export function findWorkoutsFolder(foldersOut) {
  return findGarminFolder(foldersOut, 'Workouts');
}

/** Parse `mtp-files` output to [{id, name, size, parent}]. */
export function parseFiles(filesOut) {
  const files = [];
  let cur = null;
  for (const line of filesOut.split('\n')) {
    let m;
    if ((m = /^File ID: (\d+)/.exec(line))) files.push((cur = { id: Number(m[1]) }));
    else if (!cur) continue;
    else if ((m = /^\s+Filename: (.*)$/.exec(line))) cur.name = m[1];
    else if ((m = /^\s+File size (\d+)/.exec(line))) cur.size = Number(m[1]);
    else if ((m = /^\s+Parent ID: (\d+)/.exec(line))) cur.parent = Number(m[1]);
  }
  return files;
}

/** The real device, through libmtp's command-line tools. */
export const libmtp = {
  async workoutsFolder() {
    return this.garminFolder('Workouts');
  },
  async garminFolder(folderName) {
    return this.folder(`/GARMIN/${folderName}`);
  },
  async folder(path) {
    const r = await run('mtp-folders', []);
    const out = r.stdout + r.stderr;
    if (r.error?.code === 'ENOENT') throw new DeliveryError('mtp-folders not found: install libmtp (brew install libmtp)');
    if (/No devices/.test(out)) throw new DeliveryError('No MTP device found: is the watch plugged in and awake? Quit Garmin Express / Android File Transfer if they hold it.');
    const id = findFolderPath(r.stdout, path);
    if (id == null) throw new DeliveryError(`Connected, but no ${path} folder on the device (mtp-folders exit ${r.code}): ${noise(out).slice(0, 500)}`);
    const name = /Device 0 \(.*?\) is a (.+)\./.exec(out)?.[1] ?? 'unknown device';
    return { id, device: name };
  },
  async list() {
    const r = await run('mtp-files', []);
    if (r.code !== 0) throw new DeliveryError(`mtp-files failed (exit ${r.code}): ${noise(r.stderr).slice(0, 500)}`);
    return parseFiles(r.stdout);
  },
  async send(localPath, remotePath) {
    // mtp-sendfile's second argument is the destination FOLDER; the device
    // filename is the local file's basename. It exits 0 even when it skips
    // ("Parent folder could not be found, skipping"), so its output is read
    // too, and the caller still proves arrival by listing and read-back.
    const folder = remotePath.slice(0, remotePath.lastIndexOf('/'));
    if (basename(localPath) !== remotePath.slice(remotePath.lastIndexOf('/') + 1)) {
      throw new DeliveryError(`internal: local name ${basename(localPath)} must equal the device name for ${remotePath}`);
    }
    const r = await run('mtp-sendfile', [localPath, folder], { timeout: 3_600_000 });
    const out = noise(r.stdout + r.stderr);
    if (r.code !== 0 || /error|fail|could not|skipping/i.test(out)) throw new DeliveryError(`mtp-sendfile to ${folder} failed (exit ${r.code}): ${out.slice(0, 500)}`);
  },
  async get(id, localPath) {
    await this.fetch(id, localPath);
    return readFileSync(localPath);
  },
  /** Copy a device object to a local file without loading it (large maps). */
  async fetch(id, localPath) {
    const r = await run('mtp-getfile', [String(id), localPath], { timeout: 3_600_000 });
    if (r.code !== 0) throw new DeliveryError(`mtp-getfile ${id} failed (exit ${r.code}): ${noise(r.stdout + r.stderr).slice(0, 500)}`);
  },
  async storage() {
    const r = await run('mtp-detect', []);
    if (/No raw devices|No devices/.test(r.stdout + r.stderr)) throw new DeliveryError('No MTP device found: is the watch plugged in and awake?');
    const s = parseStorage(r.stdout);
    if (!s) throw new DeliveryError(`could not read free space from mtp-detect (exit ${r.code})`);
    return s;
  },
};

/**
 * How a Python checker runs (audit D-12): under uv, from its own lockfile.
 * `--locked --script` installs fitdecode at the version the checker's PEP 723
 * block pins and checks every downloaded artifact against the sha256 in the
 * `<checker>.lock` beside it; a missing or stale lock is an error, never an
 * unpinned run. Not `--with` / `--with-requirements`: uv ignores hashes there.
 * uv starts the script with plain `python`, so `-I` is rebuilt from the
 * environment: no PYTHON* variable passes through (-E), the script's directory
 * stays off sys.path (PYTHONSAFEPATH, -P) and the user site is skipped
 * (PYTHONNOUSERSITE, -s). `args` is [checker.py, ...its arguments].
 */
export function uvCommand(args) {
  const env = Object.fromEntries(Object.entries(MTP_ENV).filter(([k]) => !k.startsWith('PYTHON')));
  return {
    cmd: 'uv',
    args: ['run', '-q', '--locked', '--script', ...args],
    env: { ...env, PYTHONSAFEPATH: '1', PYTHONNOUSERSITE: '1' },
  };
}

/** Run a Python checker under uv with fitdecode. Resolves to its message; rejects on mismatch. */
export async function runUv(args) {
  const c = uvCommand(args);
  const r = await run(c.cmd, c.args, { env: c.env });
  if (r.error?.code === 'ENOENT') throw new DeliveryError('uv not found, so the file cannot be decoded and checked (brew install uv). Nothing was copied.');
  if (r.code !== 0) throw new DeliveryError(`${args[args.length - 1]}: ${(r.stderr || r.stdout).trim()}`);
  return r.stdout.trim();
}

/** Round-trip check with fitdecode. Resolves to the checker's message; rejects on mismatch. */
export function fitdecodeCheck(jsonPath, fitPath) {
  return runUv([join(HERE, 'check_fit_workout.py'), jsonPath, fitPath]);
}

const sameBytes = (a, b) => a.length === b.length && Buffer.compare(Buffer.from(a), Buffer.from(b)) === 0;

/**
 * Copy a file into /GARMIN/<folderName> (default Workouts) and prove it by read-back.
 * @returns {{status: 'copied'|'already-there', id, device, remote}}
 */
export async function copyToWatch({ bytes, fileName, workDir, folderName = 'Workouts', device = libmtp, check = null, log = () => {} }) {
  const folder = await device.garminFolder(folderName);
  log(`Watch: ${folder.device}; /GARMIN/${folderName} is object ${folder.id}`);
  const remote = `/GARMIN/${folderName}/${fileName}`;
  const before = (await device.list()).filter((f) => f.parent === folder.id && f.name === fileName);
  if (before.length > 0) {
    const existing = await device.get(before[0].id, join(workDir, `existing-${fileName}`));
    if (sameBytes(existing, bytes)) return { status: 'already-there', id: before[0].id, device: folder.device, remote };
    throw new DeliveryError(`${remote} already exists on the watch with different contents (object ${before[0].id}). Not overwriting it; rename the workout.`);
  }
  const local = join(workDir, fileName);
  writeFileSync(local, bytes);
  await device.send(local, remote);
  const after = (await device.list()).filter((f) => f.parent === folder.id && f.name === fileName);
  if (after.length !== 1) {
    throw new DeliveryError(`Sent ${remote}, but listing /GARMIN/${folderName} afterwards shows ${after.length} files with that name. Not claiming it arrived.`);
  }
  const { id } = after[0];
  const readBackPath = join(workDir, `readback-${fileName}`);
  const back = await device.get(id, readBackPath);
  if (!sameBytes(back, bytes)) {
    throw new DeliveryError(`Read-back of ${remote} (object ${id}) does not match what was sent: ${back.length} bytes back vs ${bytes.length} sent. It was left on the watch; do not use it.`);
  }
  if (check) await check(readBackPath);
  return { status: 'copied', id, device: folder.device, remote };
}

function parseArgs(argv) {
  const args = { allowPower: false, dryRun: false, out: null, file: null };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--allow-power') args.allowPower = true;
    else if (a === '--dry-run') args.dryRun = true;
    else if (a === '--out') args.out = argv[++i];
    else if (!args.file && !a.startsWith('--')) args.file = a;
    else throw new DeliveryError(`unknown argument ${a}`);
  }
  if (!args.file) throw new DeliveryError('usage: deliver.mjs WORKOUT.json [--allow-power] [--dry-run] [--out DIR]');
  return args;
}

async function main(argv) {
  const args = parseArgs(argv);
  const jsonPath = resolve(args.file);
  const workout = JSON.parse(readFileSync(jsonPath, 'utf8'));
  const { bytes, steps } = encodeWorkout(workout, { allowPower: args.allowPower });
  const fileName = workoutFileName(workout.name);
  const workDir = args.out ? resolve(args.out) : mkdtempSync(join(tmpdir(), 'st-workout-'));
  mkdirSync(workDir, { recursive: true });
  const localPath = join(workDir, fileName);
  writeFileSync(localPath, bytes);
  console.log(`Encoded "${workout.name}": ${steps.length} steps, ${bytes.length} bytes -> ${localPath}`);
  console.log(await fitdecodeCheck(jsonPath, localPath));
  if (args.dryRun) {
    console.log('Dry run: not copied to the watch.');
    return;
  }
  const result = await copyToWatch({
    bytes, fileName, workDir, log: (m) => console.log(m),
    check: async (p) => console.log(`Read-back decoded: ${await fitdecodeCheck(jsonPath, p)}`),
  });
  if (result.status === 'already-there') {
    console.log(`Already on your watch: ${result.remote} (object ${result.id}) has identical bytes; nothing copied.`);
  } else {
    console.log(`Copied to your watch: ${result.remote} (object ${result.id}, ${bytes.length} bytes, read back byte-identical).`);
  }
  console.log('Not yet proven: that the watch lists it with its targets. Unplug, then check Training > Workouts on the watch.');
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).catch((err) => {
    const known = err instanceof DeliveryError || err instanceof WorkoutError;
    console.error(`NOT copied to your watch: ${known ? err.message : err.stack}`);
    process.exit(1);
  });
}
