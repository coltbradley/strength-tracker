#!/usr/bin/env node
// Put a GPX route on a Garmin watch as a FIT course over USB (ST-115).
//
//   node scripts/garmin-workouts/course.mjs ROUTE.gpx [options]
//
//   --name TEXT          course name (default: the GPX track name)
//   --points FILE.json   extra course points: [{name, type?, distance_km | distance_m | lat+lon}]
//   --goal-time H:MM:SS  elevation-adjusted pace plan; record times follow it
//   --split-km N         split length for the plan (default 1)
//   --split-points       add a course point at each split start: "K5 6:12" = split 5's target pace
//   --pace M:SS          constant pace for record times when there is no goal time (default 7:00/km)
//   --sub-sport trail    generic | trail | street | track (default trail)
//   --folder NAME        device folder under /GARMIN (default Courses)
//   --dry-run            encode and check only, copy nothing
//   --out DIR            where the .fit, manifest and plan are written
//
// Receipt rules match deliver.mjs: "Copied to your watch" only after the file
// is listed on the device, read back byte-identical, and the read-back decodes
// with every record and course point. Nothing on the watch is deleted,
// overwritten or renamed.
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DeliveryError, copyToWatch, runUv } from './deliver.mjs';
import { CourseError, courseFileName, encodeCourse, profileOf } from './fit-course.mjs';
import { GpxError, parseGpx } from './gpx.mjs';
import { PlanError, buildPacePlan, formatPace, parseDuration } from './pace-plan.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));

function parseArgs(argv) {
  const a = { subSport: 'trail', folder: 'Courses', splitKm: 1, splitPoints: false, dryRun: false };
  const need = (i) => {
    if (argv[i + 1] == null) throw new DeliveryError(`${argv[i]} needs a value`);
    return argv[i + 1];
  };
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    if (k === '--name') a.name = need(i++);
    else if (k === '--points') a.points = need(i++);
    else if (k === '--goal-time') a.goal = parseDuration(need(i++));
    else if (k === '--split-km') a.splitKm = Number(need(i++));
    else if (k === '--split-points') a.splitPoints = true;
    else if (k === '--pace') a.pace = parseDuration(need(i++));
    else if (k === '--sub-sport') a.subSport = need(i++);
    else if (k === '--folder') a.folder = need(i++);
    else if (k === '--dry-run') a.dryRun = true;
    else if (k === '--out') a.out = need(i++);
    else if (!a.gpx && !k.startsWith('--')) a.gpx = k;
    else throw new DeliveryError(`unknown argument ${k}`);
  }
  if (!a.gpx) throw new DeliveryError('usage: course.mjs ROUTE.gpx [--goal-time H:MM:SS] [--points FILE.json] [--split-points] [--dry-run]');
  if (a.splitPoints && !a.goal) throw new DeliveryError('--split-points needs --goal-time');
  if (!/^[A-Za-z0-9_-]+$/.test(a.folder)) throw new DeliveryError(`--folder must be a plain folder name under /GARMIN, got ${a.folder}`);
  return a;
}

function readPoints(path) {
  const list = JSON.parse(readFileSync(path, 'utf8'));
  if (!Array.isArray(list)) throw new CourseError(`${path} must be a JSON array of points`);
  return list.map((p) => ({ ...p, distance_m: p.distance_m ?? (p.distance_km != null ? p.distance_km * 1000 : undefined) }));
}

/** Build everything course.mjs would send, without touching a device. */
export function buildCourse(gpxText, a) {
  const route = parseGpx(gpxText);
  const name = a.name ?? route.name;
  if (!name) throw new CourseError('the GPX has no track name; pass --name');
  const waypoints = [...route.waypoints, ...(a.extraPoints ?? [])];
  let plan = null;
  const extraPoints = [];
  if (a.goal) {
    const prof = profileOf(route.points);
    if (!prof.ele) throw new PlanError('a pace plan needs elevation in the GPX');
    plan = buildPacePlan(prof, { goalTimeS: a.goal, splitM: a.splitKm * 1000 });
    if (a.splitPoints) {
      for (const s of plan.splits.slice(1)) {
        extraPoints.push({ name: `K${s.index} ${formatPace(s.pace_s_per_km)}`, type: 'general_distance', distance_m: s.from_m });
      }
    }
  }
  const { bytes, summary } = encodeCourse(
    { name, points: route.points, waypoints },
    {
      subSport: a.subSport,
      timeAt: plan?.timeAt,
      paceSecPerKm: a.pace,
      extraPoints,
      timeCreated: a.timeCreated,
    },
  );
  return { bytes, summary, plan, name };
}

async function main(argv) {
  const a = parseArgs(argv);
  const gpxPath = resolve(a.gpx);
  const gpxText = readFileSync(gpxPath, 'utf8');
  if (a.points) a.extraPoints = readPoints(resolve(a.points));
  const { bytes, summary, plan, name } = buildCourse(gpxText, a);
  const fileName = courseFileName(name);
  const workDir = a.out ? resolve(a.out) : mkdtempSync(join(tmpdir(), 'st-course-'));
  mkdirSync(workDir, { recursive: true });
  const localPath = join(workDir, fileName);
  const manifestPath = join(workDir, `${fileName}.manifest.json`);
  writeFileSync(localPath, bytes);
  writeFileSync(manifestPath, JSON.stringify(summary, null, 1));
  console.log(`Encoded course "${name}": ${(summary.distance_m / 1000).toFixed(2)} km, +${summary.ascent_m ?? '?'} / -${summary.descent_m ?? '?'} m, ` +
    `${summary.records.length} records (from ${summary.gpx_points} GPX points), ${summary.course_points.length} course points, ${bytes.length} bytes -> ${localPath}`);
  for (const w of summary.warnings) console.log(`Warning: ${w}`);
  if (plan) {
    const planPath = join(workDir, `${fileName}.plan.json`);
    writeFileSync(planPath, JSON.stringify(plan.splits, null, 1));
    console.log(`Pace plan (${plan.splits.length} splits, elevation-adjusted, WEAK evidence; edit freely) -> ${planPath}`);
    for (const s of plan.splits) {
      console.log(`  ${String(s.index).padStart(3)}  ${(s.from_m / 1000).toFixed(1).padStart(6)}-${(s.to_m / 1000).toFixed(1).padEnd(6)} km  ${formatPace(s.pace_s_per_km)}/km  +${s.gain_m}/-${s.loss_m} m`);
    }
  }
  const check = async (p) => runUv([join(HERE, 'check_fit_course.py'), gpxPath, manifestPath, p]);
  console.log(await check(localPath));
  if (a.dryRun) {
    console.log('Dry run: not copied to the watch.');
    return;
  }
  const result = await copyToWatch({
    bytes, fileName, workDir, folderName: a.folder, log: (m) => console.log(m),
    check: async (p) => console.log(`Read-back decoded: ${await check(p)}`),
  });
  if (result.status === 'already-there') {
    console.log(`Already on your watch: ${result.remote} (object ${result.id}) has identical bytes; nothing copied.`);
  } else {
    console.log(`Copied to your watch: ${result.remote} (object ${result.id}, ${bytes.length} bytes, read back byte-identical).`);
  }
  console.log('Not yet proven: that the watch lists it. Unplug, then check Navigation > Courses (elevation plot, ClimbPro, course points).');
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).catch((err) => {
    const known = [DeliveryError, CourseError, GpxError, PlanError].some((E) => err instanceof E);
    console.error(`NOT copied to your watch: ${known ? err.message : err.stack}`);
    process.exit(1);
  });
}
