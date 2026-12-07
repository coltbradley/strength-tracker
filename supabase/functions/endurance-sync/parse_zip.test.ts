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
