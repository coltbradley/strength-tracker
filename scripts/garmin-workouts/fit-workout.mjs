// FIT workout encoder (ST-99). A structured run workout as data -> the bytes of
// a `.fit` workout file (FIT file type 5) a Garmin watch can import.
//
// Encoding follows the FIT SDK profile, cross-checked against workout files
// Garmin Connect itself wrote to the owner's Fenix 7 Pro Solar:
//   - custom HR targets are bpm + 100 (values 0-100 mean "% of max HR"),
//   - custom power targets are watts + 1000 (0-1000 mean "% of FTP"),
//   - custom speed targets are m/s x 1000 (mm/s), low = the slower pace,
//   - time durations are ms (s x 1000), distance durations are cm (m x 100),
//   - a repeat is its own step: duration_type 6, duration_value = index of the
//     first repeated step, target_value = total number of times through.
// Targets here are absolute values; zone resolution happens upstream (ST-97,
// ST-98). Power is refused unless `allowPower` is set, until a per-device
// read-back test exists.
//
// Pure: no I/O, no clock unless `timeCreated` is omitted. Zero dependencies so
// the Mac app can port it line for line.

export const FIT_EPOCH_MS = Date.UTC(1989, 11, 31, 0, 0, 0);

export const INTENSITY = { active: 0, rest: 1, warmup: 2, cooldown: 3, recovery: 4 };
// "interval" is written as active (0), which is what Garmin Connect writes for
// work steps; the profile's interval (5) value is not used.
export const STEP_KINDS = { warmup: 2, interval: 0, active: 0, recovery: 4, rest: 1, cooldown: 3 };
export const DURATION_TYPE = { time: 0, distance: 1, repeatUntilStepsComplete: 6 };
export const TARGET_TYPE = { speed: 0, heartRate: 1, open: 2, power: 4 };
export const HR_OFFSET = 100;
export const POWER_OFFSET = 1000;

const SPORT_RUNNING = 1;
const SUB_SPORT_GENERIC = 0;
const MANUFACTURER_DEVELOPMENT = 255;
const FILE_TYPE_WORKOUT = 5;
const PROTOCOL_VERSION = 0x10; // 1.0, as Garmin Connect's own workout files
const PROFILE_VERSION = 2194; // 21.94
const MAX_NAME_BYTES = 50;
const MAX_STEPS = 100;

const BASE = {
  enum: { id: 0x00, size: 1 },
  uint16: { id: 0x84, size: 2 },
  uint32: { id: 0x86, size: 4 },
  uint32z: { id: 0x8c, size: 4 },
  string: { id: 0x07, size: null },
};

export class WorkoutError extends Error {}

const enc = new TextEncoder();

function fail(msg) {
  throw new WorkoutError(msg);
}

// eslint-disable-next-line no-control-regex
const INVISIBLE = /[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff]/;

function checkText(label, s, maxBytes) {
  if (typeof s !== 'string' || s.trim() === '') fail(`${label} must be a non-empty string`);
  if (INVISIBLE.test(s)) {
    fail(`${label} contains control or invisible characters`);
  }
  if (enc.encode(s).length > maxBytes) fail(`${label} is longer than ${maxBytes} UTF-8 bytes`);
}

function checkInt(label, v, min, max) {
  if (!Number.isFinite(v) || v < min || v > max) fail(`${label} must be between ${min} and ${max}, got ${v}`);
}

function pair(label, v) {
  if (!Array.isArray(v) || v.length !== 2) fail(`${label} must be a [low, high] pair`);
  return v;
}

/** Speed in mm/s (the FIT raw value) for a pace in seconds per km. */
export function paceToRawSpeed(secPerKm) {
  return Math.round(1e6 / secPerKm);
}

/** Pace in seconds per km for a FIT raw speed (mm/s). */
export function rawSpeedToPace(raw) {
  return 1e6 / raw;
}

function encodeTarget(workoutTarget, step, where, allowPower) {
  const t = step.target;
  if (t == null) return { target_type: TARGET_TYPE.open, target_value: 0 };
  if (workoutTarget === 'pace') {
    const [a, b] = pair(`${where}.target.pace_s_per_km`, t.pace_s_per_km);
    checkInt(`${where} pace`, a, 120, 1200);
    checkInt(`${where} pace`, b, 120, 1200);
    const slow = Math.max(a, b);
    const fast = Math.min(a, b);
    return {
      target_type: TARGET_TYPE.speed,
      target_value: 0,
      custom_target_value_low: paceToRawSpeed(slow),
      custom_target_value_high: paceToRawSpeed(fast),
    };
  }
  if (workoutTarget === 'hr') {
    const [lo, hi] = pair(`${where}.target.bpm`, t.bpm);
    for (const v of [lo, hi]) {
      if (!Number.isInteger(v)) fail(`${where} bpm must be whole numbers`);
      checkInt(`${where} bpm`, v, 30, 250);
    }
    if (lo > hi) fail(`${where} bpm low (${lo}) is above high (${hi})`);
    return {
      target_type: TARGET_TYPE.heartRate,
      target_value: 0,
      custom_target_value_low: lo + HR_OFFSET,
      custom_target_value_high: hi + HR_OFFSET,
    };
  }
  if (workoutTarget === 'power') {
    if (!allowPower) fail('power targets are off until a per-device read-back test exists (allowPower)');
    const [lo, hi] = pair(`${where}.target.watts`, t.watts);
    for (const v of [lo, hi]) {
      if (!Number.isInteger(v)) fail(`${where} watts must be whole numbers`);
      checkInt(`${where} watts`, v, 1, 3000);
    }
    if (lo > hi) fail(`${where} watts low (${lo}) is above high (${hi})`);
    return {
      target_type: TARGET_TYPE.power,
      target_value: 0,
      custom_target_value_low: lo + POWER_OFFSET,
      custom_target_value_high: hi + POWER_OFFSET,
    };
  }
  return fail(`unknown workout target ${workoutTarget}`);
}

function encodeDuration(d, where) {
  if (d == null || typeof d !== 'object') fail(`${where}.duration is required ({time_s} or {distance_m})`);
  const keys = Object.keys(d);
  if (keys.length !== 1) fail(`${where}.duration must have exactly one of time_s or distance_m`);
  if ('time_s' in d) {
    checkInt(`${where}.duration.time_s`, d.time_s, 1, 86400);
    return { duration_type: DURATION_TYPE.time, duration_value: Math.round(d.time_s * 1000) };
  }
  if ('distance_m' in d) {
    checkInt(`${where}.duration.distance_m`, d.distance_m, 1, 1_000_000);
    return { duration_type: DURATION_TYPE.distance, duration_value: Math.round(d.distance_m * 100) };
  }
  return fail(`${where}.duration must be {time_s} or {distance_m}`);
}

function encodeStep(workout, step, where, opts) {
  if (!(step.kind in STEP_KINDS)) fail(`${where}.kind must be one of ${Object.keys(STEP_KINDS).join(', ')}`);
  const out = {
    ...encodeDuration(step.duration, where),
    ...encodeTarget(workout.target, step, where, opts.allowPower),
    intensity: STEP_KINDS[step.kind],
  };
  if (step.name != null) {
    checkText(`${where}.name`, step.name, MAX_NAME_BYTES);
    out.wkt_step_name = step.name;
  }
  if (step.notes != null) {
    checkText(`${where}.notes`, step.notes, 200);
    out.notes = step.notes;
  }
  return out;
}

/**
 * Validate a workout and flatten it into FIT workout_step field values (raw,
 * already scaled and offset). Throws WorkoutError with a precise reason.
 */
export function flattenWorkout(workout, opts = {}) {
  if (workout == null || typeof workout !== 'object') fail('workout must be an object');
  checkText('name', workout.name, MAX_NAME_BYTES);
  if ((workout.sport ?? 'running') !== 'running') fail('only running workouts are supported');
  if (!['pace', 'hr', 'power'].includes(workout.target)) fail('target must be "pace" or "hr" (one target type per workout)');
  if (!Array.isArray(workout.steps) || workout.steps.length === 0) fail('steps must be a non-empty array');

  const steps = [];
  workout.steps.forEach((item, i) => {
    const where = `steps[${i}]`;
    if (item && 'repeat' in item) {
      if (!Number.isInteger(item.repeat)) fail(`${where}.repeat must be a whole number`);
      checkInt(`${where}.repeat`, item.repeat, 2, 99);
      if (!Array.isArray(item.steps) || item.steps.length === 0) fail(`${where}.steps must be a non-empty array`);
      const first = steps.length;
      item.steps.forEach((child, j) => {
        if (child && 'repeat' in child) fail(`${where}.steps[${j}]: nested repeats are not supported`);
        steps.push(encodeStep(workout, child, `${where}.steps[${j}]`, opts));
      });
      steps.push({
        duration_type: DURATION_TYPE.repeatUntilStepsComplete,
        duration_value: first,
        target_value: item.repeat,
      });
    } else {
      steps.push(encodeStep(workout, item ?? {}, where, opts));
    }
  });
  if (steps.length > MAX_STEPS) fail(`too many steps (${steps.length} > ${MAX_STEPS})`);
  if (!steps.some((s) => s.target_type != null && s.target_type !== TARGET_TYPE.open)) {
    fail(`no step carries a ${workout.target} target`);
  }
  return steps.map((s, i) => ({ message_index: i, ...s }));
}

// ---- FIT binary writer -----------------------------------------------------

const CRC_TABLE = [
  0x0000, 0xcc01, 0xd801, 0x1400, 0xf001, 0x3c00, 0x2800, 0xe401,
  0xa001, 0x6c00, 0x7800, 0xb401, 0x5000, 0x9c01, 0x8801, 0x4400,
];

export function fitCrc(bytes, crc = 0) {
  for (const byte of bytes) {
    let tmp = CRC_TABLE[crc & 0xf];
    crc = (crc >> 4) & 0x0fff;
    crc = crc ^ tmp ^ CRC_TABLE[byte & 0xf];
    tmp = CRC_TABLE[crc & 0xf];
    crc = (crc >> 4) & 0x0fff;
    crc = crc ^ tmp ^ CRC_TABLE[(byte >> 4) & 0xf];
  }
  return crc;
}

// [field number, name, base type]
const FILE_ID = [0, [
  [0, 'type', 'enum'], [1, 'manufacturer', 'uint16'], [2, 'product', 'uint16'],
  [3, 'serial_number', 'uint32z'], [4, 'time_created', 'uint32'],
]];
const WORKOUT = [26, [
  [8, 'wkt_name', 'string'], [4, 'sport', 'enum'], [11, 'sub_sport', 'enum'],
  [5, 'capabilities', 'uint32z'], [6, 'num_valid_steps', 'uint16'],
]];
const WORKOUT_STEP = [27, [
  [254, 'message_index', 'uint16'], [0, 'wkt_step_name', 'string'],
  [1, 'duration_type', 'enum'], [2, 'duration_value', 'uint32'],
  [3, 'target_type', 'enum'], [4, 'target_value', 'uint32'],
  [5, 'custom_target_value_low', 'uint32'], [6, 'custom_target_value_high', 'uint32'],
  [7, 'intensity', 'enum'], [8, 'notes', 'string'],
]];

class Writer {
  constructor() {
    this.chunks = [];
    this.layout = null;
  }

  message([global, fields], values) {
    const present = fields
      .filter(([, name]) => values[name] != null)
      .map(([num, name, type]) => {
        const bytes = type === 'string' ? enc.encode(values[name]).length + 1 : BASE[type].size;
        return { num, name, type, size: bytes };
      });
    const key = `${global}:${present.map((f) => `${f.num}/${f.size}`).join(',')}`;
    if (key !== this.layout) {
      const def = [0x40, 0, 0, global & 0xff, global >> 8, present.length];
      for (const f of present) def.push(f.num, f.size, BASE[f.type].id);
      this.chunks.push(Uint8Array.from(def));
      this.layout = key;
    }
    const data = new Uint8Array(1 + present.reduce((n, f) => n + f.size, 0));
    const view = new DataView(data.buffer);
    let o = 1; // record header 0x00: data message, local type 0
    for (const f of present) {
      const v = values[f.name];
      if (f.type === 'string') {
        data.set(enc.encode(v), o); // trailing byte stays 0 (terminator)
      } else if (f.size === 1) {
        view.setUint8(o, v);
      } else if (f.size === 2) {
        view.setUint16(o, v, true);
      } else {
        view.setUint32(o, v, true);
      }
      o += f.size;
    }
    this.chunks.push(data);
  }

  bytes() {
    const size = this.chunks.reduce((n, c) => n + c.length, 0);
    const out = new Uint8Array(14 + size + 2);
    const view = new DataView(out.buffer);
    out[0] = 14;
    out[1] = PROTOCOL_VERSION;
    view.setUint16(2, PROFILE_VERSION, true);
    view.setUint32(4, size, true);
    out.set(enc.encode('.FIT'), 8);
    view.setUint16(12, fitCrc(out.subarray(0, 12)), true);
    let o = 14;
    for (const c of this.chunks) {
      out.set(c, o);
      o += c.length;
    }
    view.setUint16(o, fitCrc(out.subarray(0, o)), true);
    return out;
  }
}

/** Seconds since the FIT epoch (1989-12-31T00:00:00Z) for a JS Date. */
export function toFitTime(date) {
  return Math.floor((date.getTime() - FIT_EPOCH_MS) / 1000);
}

function serialFor(name, fitTime) {
  // Deterministic, non-zero uint32 (uint32z treats 0 as invalid).
  let h = 0x811c9dc5;
  for (const b of enc.encode(`${name}|${fitTime}`)) h = Math.imul(h ^ b, 0x01000193) >>> 0;
  return h === 0 ? 1 : h;
}

/**
 * Encode a workout to FIT bytes.
 * @param workout {name, target: 'pace'|'hr'|'power', steps: [...]}
 * @param opts {timeCreated?: Date, allowPower?: boolean}
 * @returns {bytes: Uint8Array, steps: object[]} steps are the raw values written
 */
export function encodeWorkout(workout, opts = {}) {
  const steps = flattenWorkout(workout, opts);
  const fitTime = toFitTime(opts.timeCreated ?? new Date());
  const w = new Writer();
  w.message(FILE_ID, {
    type: FILE_TYPE_WORKOUT,
    manufacturer: MANUFACTURER_DEVELOPMENT,
    product: 0,
    serial_number: serialFor(workout.name, fitTime),
    time_created: fitTime,
  });
  w.message(WORKOUT, {
    wkt_name: workout.name,
    sport: SPORT_RUNNING,
    sub_sport: SUB_SPORT_GENERIC,
    capabilities: 0x20, // as Garmin Connect writes for run workouts
    num_valid_steps: steps.length,
  });
  for (const s of steps) w.message(WORKOUT_STEP, s);
  return { bytes: w.bytes(), steps };
}

/** A safe device filename for a workout name. */
export function workoutFileName(name) {
  const slug = name
    .normalize('NFKD')
    .replace(/[^\w\- ]+/g, '')
    .trim()
    .replace(/\s+/g, '_')
    .slice(0, 40);
  return `ST_${slug || 'workout'}.fit`;
}
