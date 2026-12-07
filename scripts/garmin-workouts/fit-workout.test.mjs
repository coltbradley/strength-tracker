// Unit tests for the FIT workout encoder (ST-99).
//   node --test scripts/garmin-workouts/fit-workout.test.mjs
// The fitdecode round-trip of the same examples runs in
// scripts/garmin-workouts/check_fit_workout.py (see README).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import {
  HR_OFFSET, POWER_OFFSET, TARGET_TYPE, WorkoutError, encodeWorkout, fitCrc,
  flattenWorkout, paceToRawSpeed, rawSpeedToPace, toFitTime, workoutFileName,
} from './fit-workout.mjs';

const example = (n) => JSON.parse(readFileSync(new URL(`./examples/${n}.json`, import.meta.url), 'utf8'));
const T0 = new Date('2026-12-06T12:00:00Z');

const one = (target, step) => ({ name: 'T', target, steps: [step] });

test('HR targets use the +100 offset for custom bpm', () => {
  assert.equal(HR_OFFSET, 100);
  const [s] = flattenWorkout(one('hr', { kind: 'interval', duration: { time_s: 60 }, target: { bpm: [135, 145] } }));
  assert.equal(s.target_type, TARGET_TYPE.heartRate);
  assert.equal(s.target_value, 0); // zone 0 = custom range
  assert.equal(s.custom_target_value_low, 235);
  assert.equal(s.custom_target_value_high, 245);
});

test('pace targets become speed in mm/s, low = slower pace, either input order', () => {
  // 4:20/km = 260 s -> 3.846 m/s; 4:10/km = 250 s -> 4.000 m/s
  assert.equal(paceToRawSpeed(260), 3846);
  assert.equal(paceToRawSpeed(250), 4000);
  assert.equal(paceToRawSpeed(300), 3333); // 5:00/km
  for (const pace of [[260, 250], [250, 260]]) {
    const [s] = flattenWorkout(one('pace', { kind: 'interval', duration: { distance_m: 1000 }, target: { pace_s_per_km: pace } }));
    assert.equal(s.target_type, TARGET_TYPE.speed);
    assert.equal(s.custom_target_value_low, 3846);
    assert.equal(s.custom_target_value_high, 4000);
  }
  // Rounding to whole mm/s moves the pace by under a second per km (0.72 s worst, at 20:00/km).
  for (let p = 120; p <= 1200; p += 7) assert.ok(Math.abs(rawSpeedToPace(paceToRawSpeed(p)) - p) < 1);
});

test('durations: time in ms, distance in cm', () => {
  const steps = flattenWorkout({
    name: 'D', target: 'hr', steps: [
      { kind: 'warmup', duration: { time_s: 600 }, target: { bpm: [100, 120] } },
      { kind: 'cooldown', duration: { distance_m: 400 } },
    ],
  });
  assert.deepEqual([steps[0].duration_type, steps[0].duration_value], [0, 600000]);
  assert.deepEqual([steps[1].duration_type, steps[1].duration_value], [1, 40000]);
});

test('repeats: children then a repeat step pointing at the first child', () => {
  const steps = flattenWorkout(example('pace-intervals'));
  assert.equal(steps.length, 5);
  assert.deepEqual(steps.map((s) => s.message_index), [0, 1, 2, 3, 4]);
  assert.deepEqual(steps.map((s) => s.intensity), [2, 0, 4, undefined, 3]);
  assert.deepEqual(steps[3], { message_index: 3, duration_type: 6, duration_value: 1, target_value: 5 });
});

test('power is refused unless allowed, then uses the +1000 offset', () => {
  assert.equal(POWER_OFFSET, 1000);
  const w = one('power', { kind: 'interval', duration: { time_s: 60 }, target: { watts: [250, 270] } });
  assert.throws(() => flattenWorkout(w), /power targets are off/);
  const [s] = flattenWorkout(w, { allowPower: true });
  assert.equal(s.target_type, TARGET_TYPE.power);
  assert.deepEqual([s.custom_target_value_low, s.custom_target_value_high], [1250, 1270]);
});

test('one target type per workout: a step target must match the workout target', () => {
  const w = one('hr', { kind: 'interval', duration: { time_s: 60 }, target: { pace_s_per_km: [300, 290] } });
  assert.throws(() => flattenWorkout(w), WorkoutError);
});

test('rejects bad input with a precise reason', () => {
  const ok = { kind: 'interval', duration: { time_s: 60 }, target: { bpm: [140, 150] } };
  const cases = [
    [{ ...one('hr', ok), name: '' }, /name/],
    [{ ...one('hr', ok), name: 'x'.repeat(51) }, /50 UTF-8 bytes/],
    [{ ...one('hr', ok), name: 'bad\u0000name' }, /invisible/],
    [{ ...one('hr', ok), target: 'rpe' }, /target must be/],
    [one('hr', { ...ok, target: { bpm: [150, 140] } }), /above high/],
    [one('hr', { ...ok, target: { bpm: [140.5, 150] } }), /whole numbers/],
    [one('hr', { ...ok, target: { bpm: [20, 150] } }), /between 30 and 250/],
    [one('pace', { ...ok, target: { pace_s_per_km: [60, 50] } }), /between 120 and 1200/],
    [one('hr', { ...ok, duration: { time_s: 60, distance_m: 100 } }), /exactly one/],
    [one('hr', { ...ok, duration: {} }), /exactly one/],
    [one('hr', { ...ok, kind: 'sprint' }), /kind must be/],
    [one('hr', { kind: 'warmup', duration: { time_s: 60 } }), /no step carries/],
    [{ name: 'R', target: 'hr', steps: [{ repeat: 1, steps: [ok] }] }, /between 2 and 99/],
    [{ name: 'R', target: 'hr', steps: [{ repeat: 2, steps: [{ repeat: 2, steps: [ok] }] }] }, /nested/],
    [{ name: 'R', target: 'hr', steps: [] }, /non-empty/],
  ];
  for (const [w, re] of cases) assert.throws(() => flattenWorkout(w), re, JSON.stringify(w));
});

test('file header, data size and CRCs are valid', () => {
  const { bytes } = encodeWorkout(example('hr-aerobic'), { timeCreated: T0 });
  const view = new DataView(bytes.buffer);
  assert.equal(bytes[0], 14);
  assert.equal(new TextDecoder().decode(bytes.subarray(8, 12)), '.FIT');
  assert.equal(view.getUint32(4, true), bytes.length - 16);
  assert.equal(view.getUint16(12, true), fitCrc(bytes.subarray(0, 12)));
  // CRC over the whole file including its trailing CRC is 0.
  assert.equal(fitCrc(bytes), 0);
});

test('encoding is deterministic for a fixed creation time', () => {
  const a = encodeWorkout(example('pace-intervals'), { timeCreated: T0 }).bytes;
  const b = encodeWorkout(example('pace-intervals'), { timeCreated: T0 }).bytes;
  assert.deepEqual(a, b);
  assert.equal(toFitTime(new Date('1989-12-31T00:00:00Z')), 0);
});

test('HR offset bytes are in the file (field 5/6 of workout_step)', () => {
  const { bytes } = encodeWorkout(one('hr', { kind: 'interval', duration: { time_s: 60 }, target: { bpm: [135, 145] } }), { timeCreated: T0 });
  const hex = Buffer.from(bytes).toString('hex');
  // 235 and 245 as little-endian uint32, adjacent (custom low then high).
  assert.ok(hex.includes('eb000000f5000000'), hex);
});

test('device filename is safe and prefixed', () => {
  assert.equal(workoutFileName('ST 5x1k @ 4:10-4:20'), 'ST_5x1k_410-420.fit'); // no doubled prefix
  assert.equal(workoutFileName('5x1k'), 'ST_5x1k.fit');
  assert.equal(workoutFileName('../../etc'), 'ST_etc.fit');
  assert.equal(workoutFileName('***'), 'ST_workout.fit');
});
