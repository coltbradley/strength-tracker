// The file readers: a real FIT (encoded by Garmin's SDK from invented values,
// fixtures/generate-fixture.ts), GPX and TCX samples, and the ZIP reader.
//
//   deno test --allow-read supabase/functions/endurance-sync/parse_zip.test.ts
import { detectFormat, isFit, ParseError, parseActivityFile, parseFit } from "./parse.ts";
import { isZip, unzip, ZipError } from "./zip.ts";
import { assert, assertEquals, assertRejects, FIXTURE, makeZip } from "./test_helpers.ts";

Deno.test("FIT fixture: summary, identity and device", () => {
  assert(isFit(FIXTURE), "fixture has the .FIT signature");
  const p = parseFit(FIXTURE);
  assertEquals(p.format, "fit");
  assertEquals(p.activity.sport_raw, "running:trail");
  assertEquals(p.activity.started_at, "2026-01-15T07:00:00.000Z");
  assertEquals(p.activity.ascent_m, 60, "the source's own ascent");
  assertEquals(p.activity.descent_m, 65, "the source's own descent");
  assertEquals(p.activity.avg_cadence, 171, "strides doubled to steps");
  assertEquals(p.activity.power_source, "native");
  assertEquals(p.activity.fit_file_id, "1234567890:1768460400");
  assert(p.activity.source_device?.startsWith("development"), "device from file_id");
});

Deno.test("FIT fixture: two laps with running dynamics", () => {
  const p = parseFit(FIXTURE);
  assertEquals(p.laps.length, 2);
  assertEquals(p.laps.map((l) => l.lap_index), [0, 1]);
  const l = p.laps[0];
  assertEquals(l.avg_cadence_spm, 171);
  assert(l.avg_gct_ms !== null && Math.abs(l.avg_gct_ms - 245) < 1, `lap gct ${l.avg_gct_ms}`);
});

Deno.test("FIT fixture: thirteen streams, full resolution, stop is unknown not zero", () => {
  const p = parseFit(FIXTURE);
  const ch = new Map(p.streams.map((s) => [s.channel, s]));
  assertEquals(p.streams.length, 13);
  for (const s of p.streams) {
    assertEquals(s.sample_count, 1200, `${s.channel} count`);
    assertEquals(s.samples.length, s.sample_count, `${s.channel} cardinality`);
    assertEquals(s.stride_s, 1, `${s.channel} stride`);
    assertEquals(s.power_source, s.channel === "power" ? "native" : null, `${s.channel} power_source`);
  }
  assertEquals(ch.get("gct")!.samples[305], null, "ground contact while stopped");
  assertEquals(ch.get("gct")!.samples[100], 245);
  assertEquals(ch.get("cadence")!.samples[100], 171);
  assertEquals(ch.get("power")!.samples[100], 280);
  assertEquals(ch.get("gct_balance")!.samples[100], 49.6);
  assertEquals(ch.get("vertical_oscillation")!.samples[100], 85);
  assertEquals(ch.get("step_length")!.samples[100], 1050);
});

Deno.test("FIT: a corrupt or truncated file is a ParseError, not a crash", () => {
  let threw = false;
  try {
    parseFit(FIXTURE.slice(0, 200));
  } catch (e) {
    threw = e instanceof ParseError;
  }
  assert(threw, "truncated FIT throws ParseError");
});

const GPX = `<?xml version="1.0"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
 <trk><name>Morning trail</name><type>trail_running</type><trkseg>
  <trkpt lat="45.0" lon="7.0"><ele>100</ele><time>2026-02-01T08:00:00Z</time></trkpt>
  <trkpt lat="45.001" lon="7.0"><ele>110</ele><time>2026-02-01T08:00:40Z</time></trkpt>
  <trkpt lat="45.002" lon="7.0"><ele>105</ele><time>2026-02-01T08:01:20Z</time></trkpt>
 </trkseg></trk></gpx>`;

Deno.test("GPX: sport, name, distance from position, no position stored", () => {
  const p = parseActivityFile("a.gpx", new TextEncoder().encode(GPX));
  assertEquals(p.format, "gpx");
  assertEquals(p.activity.sport_raw, "trail_running");
  assertEquals(p.activity.name, "Morning trail");
  assertEquals(p.activity.elapsed_s, 80);
  assert(p.activity.distance_m !== null && Math.abs(p.activity.distance_m - 222.4) < 1, `distance ${p.activity.distance_m}`);
  assertEquals(p.activity.ascent_m, null, "a GPX elevation track is not a measured ascent");
  const channels = p.streams.map((s) => s.channel).sort();
  assert(!channels.some((c) => /lat|lon|pos/.test(c)), "no position channel");
});

const TCX = `<?xml version="1.0"?>
<TrainingCenterDatabase><Activities><Activity Sport="Running"><Id>2026-02-02T06:00:00Z</Id>
 <Lap StartTime="2026-02-02T06:00:00Z"><TotalTimeSeconds>60</TotalTimeSeconds><DistanceMeters>180</DistanceMeters>
  <MaximumHeartRateBpm><Value>150</Value></MaximumHeartRateBpm><Intensity>Active</Intensity><TriggerMethod>Manual</TriggerMethod>
  <Track>
   <Trackpoint><Time>2026-02-02T06:00:00Z</Time><DistanceMeters>0</DistanceMeters><HeartRateBpm><Value>120</Value></HeartRateBpm></Trackpoint>
   <Trackpoint><Time>2026-02-02T06:01:00Z</Time><DistanceMeters>180</DistanceMeters><HeartRateBpm><Value>150</Value></HeartRateBpm></Trackpoint>
  </Track></Lap></Activity></Activities></TrainingCenterDatabase>`;

Deno.test("TCX: laps and summary", () => {
  const p = parseActivityFile("a.tcx", new TextEncoder().encode(TCX));
  assertEquals(p.format, "tcx");
  assertEquals(p.activity.sport_raw, "Running");
  assertEquals(p.activity.elapsed_s, 60);
  assertEquals(p.activity.distance_m, 180);
  assertEquals(p.activity.max_hr, 150);
  assertEquals(p.laps.length, 1);
  assertEquals(p.laps[0].intensity, "active");
});

Deno.test("detectFormat: content first, then name", () => {
  assertEquals(detectFormat("x.bin", FIXTURE), "fit");
  assertEquals(detectFormat("x.gpx", new TextEncoder().encode(GPX)), "gpx");
  assertEquals(detectFormat("notes.txt", new TextEncoder().encode("hello")), null);
});

Deno.test("zip: stored and deflated entries round-trip, directories skipped", async () => {
  const z = await makeZip([
    { name: "dir/", bytes: new Uint8Array() },
    { name: "a.fit", bytes: FIXTURE },
    { name: "b.gpx", bytes: new TextEncoder().encode(GPX), deflate: true },
  ]);
  assert(isZip(z), "is a zip");
  const e = await unzip(z);
  assertEquals(e.map((x) => x.name), ["a.fit", "b.gpx"]);
  assertEquals(e[0].bytes.length, FIXTURE.length);
  assertEquals(new TextDecoder().decode(e[1].bytes), GPX);
});

Deno.test("zip: an entry that inflates past the cap stops at the cap", async () => {
  const z = await makeZip([{ name: "bomb.fit", bytes: new Uint8Array(200_000), deflate: true }]);
  assert(z.length < 2_000, "small on disk");
  await assertRejects(() => unzip(z, { maxEntryBytes: 100_000 }), /inflates past|larger than/, "bomb");
});

Deno.test("zip: encrypted entries and non-zips are refused", async () => {
  const z = await makeZip([{ name: "a.fit", bytes: FIXTURE, encrypted: true }]);
  const err = await assertRejects(() => unzip(z), /encrypted/, "encrypted");
  assert(err instanceof ZipError, "ZipError");
  await assertRejects(() => unzip(FIXTURE), /not a zip/, "not a zip");
});

// ------------------------------------------------ review fixes (PR #51)

import { Encoder, Profile } from "@garmin/fitsdk";
import { buildStreams, parseGpx, rrStream } from "./parse.ts";

/**
 * A tiny FIT, encoded here: `sessions` legs, developer power at scale 10, and
 * `hrv` messages (each up to five beat-to-beat intervals in seconds; 65.535 is
 * the invalid marker, 0xFFFF raw).
 */
function encodeFit({ sessions = 1, devPower = false, hrv = [] as number[][] } = {}): Uint8Array {
  const M = Profile.MesgNum;
  const start = new Date("2026-02-01T08:00:00Z");
  const at = (s: number) => new Date(start.getTime() + s * 1000);
  const dev = { developerDataIndex: 0, applicationId: Array(16).fill(7), applicationVersion: 1 };
  const desc = {
    developerDataIndex: 0, fieldDefinitionNumber: 0, fitBaseTypeId: 0x84, fieldName: "Power",
    units: "Watts", scale: 10, offset: 0, nativeMesgNum: M.RECORD,
  };
  const enc = new Encoder(devPower ? { fieldDescriptions: { 0: { developerDataIdMesg: dev, fieldDescriptionMesg: desc } } } : {});
  // The SDK's Mesg type is narrower than what its encoder accepts.
  const on = (n: number, m: Record<string, unknown>) => (enc.onMesg as (n: number, m: unknown) => void).call(enc, n, m);
  on(M.FILE_ID, { type: "activity", manufacturer: "development", product: 1, serialNumber: 42, timeCreated: start });
  if (devPower) {
    on(M.DEVELOPER_DATA_ID, dev);
    on(M.FIELD_DESCRIPTION, desc);
  }
  for (let i = 0; i < 60; i++) {
    const rec: Record<string, unknown> = { timestamp: at(i), distance: i * 3, heartRate: 140 };
    if (devPower) rec.developerFields = { 0: 2800 };
    on(M.RECORD, rec);
  }
  for (const time of hrv) on(M.HRV, { time });
  for (let s = 0; s < sessions; s++) {
    on(M.SESSION, {
      timestamp: at(59), startTime: at(s * 30), totalElapsedTime: 30, totalTimerTime: 30,
      sport: s === 0 ? "running" : "cycling", subSport: "generic",
    });
  }
  return enc.close();
}

Deno.test("FIT: developer power has the descriptor's scale applied (2800 raw at scale 10 is 280 W)", () => {
  const p = parseFit(encodeFit({ devPower: true }));
  assertEquals(p.activity.power_source, "developer");
  const power = p.streams.find((s) => s.channel === "power")!;
  assertEquals(power.samples[0], 280);
  assertEquals(p.activity.avg_power_w, 280);
});

// ------------------------------------------------ TP-6: the rr channel

Deno.test("FIT: hrv messages become the rr stream in ms, padding dropped, an invalid beat kept as null", () => {
  const p = parseFit(encodeFit({
    hrv: [
      [0.8, 0.812, 0.79, 0.805, 0.801],
      [0.799, 65.535, 0.15, 0.81, 0.82], // an invalid slot and a 150 ms "beat" inside the sequence
      [0.83, 65.535, 65.535],           // the last message's padding
    ],
  }));
  const rr = p.streams.find((s) => s.channel === "rr")!;
  assertEquals(rr.samples, [800, 812, 790, 805, 801, 799, null, null, 810, 820, 830]);
  assertEquals([rr.unit, rr.sample_count, rr.stride_s, rr.power_source], ["ms", 11, null, null]);
  // Every other channel is still index-aligned with time; rr has its own clock.
  const time = p.streams.find((s) => s.channel === "time")!;
  assertEquals(time.sample_count, 60);
});

Deno.test("FIT: no hrv messages, or none valid, is no rr row (not recorded, never zeros)", () => {
  assertEquals(parseFit(encodeFit()).streams.some((s) => s.channel === "rr"), false);
  assertEquals(parseFit(encodeFit({ hrv: [[65.535, 65.535]] })).streams.some((s) => s.channel === "rr"), false);
  assertEquals(parseFit(FIXTURE).streams.some((s) => s.channel === "rr"), false, "the fixture has no strap");
});

Deno.test("rrStream: beats are never decimated; past the cap the FIRST 20,000 are kept", () => {
  const msgs = Array.from({ length: 4_001 }, (_, m) => ({ time: [0.6, 0.61, 0.62, 0.63, 0.64].map((v) => v + (m % 2) * 0.1) }));
  const rr = rrStream(msgs)!;
  assertEquals(rr.sample_count, 20_000);
  assertEquals(rr.samples.length, 20_000);
  assertEquals(rr.samples.slice(0, 6), [600, 610, 620, 630, 640, 700]);
  assertEquals(rr.samples[19_999], 740, "the 4,000th message's last beat; the 4,001st is dropped");
});

Deno.test("FIT: a multi-sport file is refused, not merged into one activity", () => {
  let err: unknown = null;
  try {
    parseFit(encodeFit({ sessions: 2 }));
  } catch (e) {
    err = e;
  }
  assert(err instanceof ParseError && /2 sessions/.test(err.message), `refused: ${err}`);
  assertEquals(parseFit(encodeFit({ sessions: 1 })).activity.sport_raw, "running:generic");
});

Deno.test("GPX: single-quoted attributes are read like double-quoted ones", () => {
  const gpx = `<gpx><trk><type>running</type><trkseg>
    <trkpt lat='45.0' lon='7.0'><time>2026-02-01T08:00:00Z</time></trkpt>
    <trkpt lat='45.001' lon='7.0'><time>2026-02-01T08:00:10Z</time></trkpt>
  </trkseg></trk></gpx>`;
  const p = parseGpx(gpx);
  assert(p.activity.distance_m !== null && Math.abs(p.activity.distance_m - 111.2) < 1, `distance ${p.activity.distance_m}`);
});

Deno.test("streams: no spacing between samples keeps the samples, stride unknown", () => {
  const rows = buildStreams([0, 0, 0, 1], { heart_rate: [140, 141, 142, 143] }, null);
  assertEquals(rows.map((r) => r.stride_s), [null, null]);
  assertEquals(rows[1].samples, [140, 141, 142, 143]);
});

Deno.test("zip: an entry that LIES about its size is still stopped while inflating", async () => {
  const z = await makeZip([{ name: "bomb.fit", bytes: new Uint8Array(200_000), deflate: true }]);
  // Claim 1 000 bytes in both headers; the payload still inflates to 200 000.
  const v = new DataView(z.buffer, z.byteOffset, z.byteLength);
  v.setUint32(22, 1_000, true);
  const cd = z.length - 22 - (46 + "bomb.fit".length);
  v.setUint32(cd + 24, 1_000, true);
  const err = await assertRejects(() => unzip(z, { maxEntryBytes: 100_000 }), /inflates past/, "runtime cap");
  assert(err instanceof ZipError, "ZipError");
});

Deno.test("zip: corrupt deflate data is a ZipError, not a TypeError", async () => {
  const z = await makeZip([{ name: "a.gpx", bytes: new TextEncoder().encode("x".repeat(5000)), deflate: true }]);
  const start = 30 + "a.gpx".length;
  z.fill(0xff, start, start + 8);
  const err = await assertRejects(() => unzip(z), /corrupt deflate|inflates past/, "corrupt");
  assert(err instanceof ZipError, `ZipError, got ${err.constructor.name}`);
});

Deno.test("zip: one budget across nested archives", async () => {
  const inner = await makeZip([{ name: "big.fit", bytes: new Uint8Array(60_000), deflate: true }]);
  const outer = await makeZip([
    { name: "one.zip", bytes: inner },
    { name: "two.zip", bytes: inner },
  ]);
  const budget = { bytes: 100_000, entries: 10 };
  const top = await unzip(outer, { budget });
  await unzip(top[0].bytes, { budget });
  await assertRejects(() => unzip(top[1].bytes, { budget }), /inflates past/, "second inner exceeds what is left");
});

// ------------------------------------------------ review round 2 (PR #51)

import { canonicalSport } from "./parse.ts";

Deno.test("canonicalSport: mirrors SQL canonical_sport, trail hiking is a hike", () => {
  assertEquals(canonicalSport("trail_running"), "trail_run");
  assertEquals(canonicalSport("trail_hiking"), "hike");
  assertEquals(canonicalSport("training:treadmill"), "treadmill_run");
  assertEquals(canonicalSport("Running"), "run");
});

Deno.test("streams: a sample spacing past the column's range is an unknown stride", () => {
  const rows = buildStreams([0, 20_000], { heart_rate: [140, 141] }, null);
  assertEquals(rows.map((r) => r.stride_s), [null, null]);
});

Deno.test("GPX: several tracks are refused; gaps between segments add no distance", () => {
  const two = `<gpx><trk><trkseg><trkpt lat="1" lon="1"/></trkseg></trk><trk><trkseg><trkpt lat="2" lon="2"/></trkseg></trk></gpx>`;
  let err: unknown = null;
  try {
    parseGpx(two);
  } catch (e) {
    err = e;
  }
  assert(err instanceof ParseError && /2 tracks|2 trk/.test(err.message), `refused: ${err}`);
  // Two segments 1 km apart: only the in-segment edges (about 111 m each) count.
  const segs = `<gpx><trk><type>running</type>
    <trkseg><trkpt lat="45.0" lon="7.0"><time>2026-02-01T08:00:00Z</time></trkpt>
            <trkpt lat="45.001" lon="7.0"><time>2026-02-01T08:00:30Z</time></trkpt></trkseg>
    <trkseg><trkpt lat="45.010" lon="7.0"><time>2026-02-01T08:10:00Z</time></trkpt>
            <trkpt lat="45.011" lon="7.0"><time>2026-02-01T08:10:30Z</time></trkpt></trkseg></trk></gpx>`;
  const d = parseGpx(segs).activity.distance_m!;
  assert(Math.abs(d - 222.4) < 1, `distance ${d}`);
});

Deno.test("GPX: a self-closing track point does not swallow the points after it", () => {
  const gpx = `<gpx><trk><type>running</type><trkseg>
    <trkpt lat="45.0" lon="7.0"><time>2026-02-01T08:00:00Z</time></trkpt>
    <trkpt lat="45.0005" lon="7.0"/>
    <trkpt lat="45.001" lon="7.0"><time>2026-02-01T08:00:30Z</time></trkpt></trkseg></trk></gpx>`;
  const d = parseGpx(gpx).activity.distance_m!;
  assert(Math.abs(d - 111.2) < 1, `distance ${d}`);
});

Deno.test("TCX: several activities are refused", () => {
  const two = TCX.replace("</Activity></Activities>", `</Activity><Activity Sport="Biking"><Id>x</Id></Activity></Activities>`);
  let err: unknown = null;
  try {
    parseActivityFile("a.tcx", new TextEncoder().encode(two));
  } catch (e) {
    err = e;
  }
  assert(err instanceof ParseError && /2 activit/i.test(err.message), `refused: ${err}`);
});

Deno.test("zip: a stored entry that lies about its size is capped before it is copied", async () => {
  const z = await makeZip([{ name: "big.fit", bytes: new Uint8Array(200_000) }]);
  const v = new DataView(z.buffer, z.byteOffset, z.byteLength);
  v.setUint32(22, 1_000, true);
  const cd = z.length - 22 - (46 + "big.fit".length);
  v.setUint32(cd + 24, 1_000, true);
  const err = await assertRejects(() => unzip(z, { maxEntryBytes: 100_000 }), /stored entry is larger/, "stored cap");
  assert(err instanceof ZipError, "ZipError");
});
