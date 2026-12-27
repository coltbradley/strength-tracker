// Activity files -> ParsedActivity. FIT through Garmin's own SDK; GPX and TCX
// through a small tag reader (they are simple XML, and Deno has no DOMParser).
//
// MEASUREMENTS ONLY. Nothing here derives a metric: descent from altitude,
// running-dynamics means and every other summary are SQL views. A parser's job
// is to say what the file said, with NULL where it said nothing. GPS position
// is read only to compute distance for GPX (which carries none) and is never
// returned: the raw file keeps it. The one reader of position is route.ts,
// which trims and simplifies it into activity_routes (ST-178).
import { Decoder, Stream } from "@garmin/fitsdk";
import {
  bpm,
  type Channel,
  fitsNumeric,
  type LapRow,
  nonNeg,
  num,
  type ParsedActivity,
  secs,
  type StreamRow,
} from "./normalize.ts";

export class ParseError extends Error {}

/** Upper bound on points per channel (matches the activity_streams check). */
export const MAX_POINTS = 20_000;

/** activity_laps.lap_index is 0..9999; laps past that are not kept. */
export const MAX_LAPS = 10_000;

/**
 * Every bound below is the column's own (20261207020200 for laps, the
 * activities table for the summary): a value outside it is null, so one bad
 * reading never fails the insert of everything else in the file.
 */
const COL = {
  seconds: (v: unknown) => fitsNumeric(v, 9, 2, { min: 0 }),
  distance: (v: unknown) => fitsNumeric(v, 10, 1, { min: 0 }),
  climb: (v: unknown) => fitsNumeric(v, 8, 1, { min: 0 }),
  speed: (v: unknown) => fitsNumeric(v, 6, 3, { min: 0 }),
  power: (v: unknown) => fitsNumeric(v, 6, 1, { min: 0 }),
  cadence: (v: unknown) => fitsNumeric(v, 5, 1, { min: 0 }),
  gct: (v: unknown) => fitsNumeric(v, 6, 1, { min: 0, exclusiveMin: true }),
  balance: (v: unknown) => fitsNumeric(v, 5, 2, { min: 0, max: 100 }),
  oscillation: (v: unknown) => fitsNumeric(v, 6, 1, { min: 0, exclusiveMin: true }),
  ratio: (v: unknown) => fitsNumeric(v, 5, 2, { min: 0, exclusiveMin: true }),
  stepLength: (v: unknown) => fitsNumeric(v, 7, 1, { min: 0, exclusiveMin: true }),
  temperature: (v: unknown) => fitsNumeric(v, 4, 1, { min: -60, max: 70 }),
};

/** activities.elapsed_s is a non-null int: a file whose span overflows it is not an activity. */
function elapsedOrRefuse(v: number): number {
  const s = secs(v);
  if (s === null) throw new ParseError(`elapsed time ${v} s is out of range`);
  return s;
}

const UNITS: Record<Channel, string> = {
  time: "s",
  distance: "m",
  heart_rate: "bpm",
  speed: "m/s",
  power: "W",
  cadence: "spm",
  altitude: "m",
  gct: "ms",
  gct_balance: "%",
  vertical_oscillation: "mm",
  vertical_ratio: "%",
  step_length: "mm",
  temperature: "C",
  rr: "ms",
};

export function isFit(bytes: Uint8Array): boolean {
  // ".FIT" at bytes 8..11 of the header.
  return bytes.length >= 12 && bytes[8] === 0x2e && bytes[9] === 0x46 &&
    bytes[10] === 0x49 && bytes[11] === 0x54;
}

export function detectFormat(name: string, bytes: Uint8Array): "fit" | "gpx" | "tcx" | null {
  if (isFit(bytes)) return "fit";
  const head = new TextDecoder().decode(bytes.subarray(0, 2048)).toLowerCase();
  if (head.includes("<gpx")) return "gpx";
  if (head.includes("<trainingcenterdatabase")) return "tcx";
  const lower = name.toLowerCase();
  if (lower.endsWith(".gpx")) return "gpx";
  if (lower.endsWith(".tcx")) return "tcx";
  return null;
}

const round = (v: number | null, dp: number): number | null =>
  v === null ? null : Math.round(v * 10 ** dp) / 10 ** dp;

function median(xs: number[]): number | null {
  if (xs.length === 0) return null;
  const s = [...xs].sort((a, b) => a - b);
  return s[Math.floor(s.length / 2)];
}

/**
 * Columns -> stream rows. A channel with no non-null sample is omitted (not
 * recorded is not the same as a series of nulls). Over MAX_POINTS, every k-th
 * sample is kept, and stride_s records the resulting spacing.
 */
export function buildStreams(
  time: number[],
  cols: Partial<Record<Exclude<Channel, "time" | "rr">, (number | null)[]>>,
  powerSource: "native" | "developer" | null,
  cadenceUnit = "spm",
): StreamRow[] {
  const n = time.length;
  if (n === 0) return [];
  const k = Math.max(1, Math.ceil(n / MAX_POINTS));
  const pick = <T>(xs: T[]): T[] => (k === 1 ? xs : xs.filter((_, i) => i % k === 0));
  const gaps: number[] = [];
  for (let i = 1; i < n; i++) gaps.push(time[i] - time[i - 1]);
  const m = median(gaps);
  // activity_streams.stride_s is positive; samples with no spacing (repeated
  // timestamps) keep their values and an unknown stride.
  // numeric(6,2) > 0: a stride that would overflow it is unknown, not an error.
  const stride = m === null ? null : fitsNumeric(m * k, 6, 2, { min: 0, exclusiveMin: true });
  const rows: StreamRow[] = [];
  const t = pick(time);
  rows.push({ channel: "time", unit: "s", samples: t, sample_count: t.length, stride_s: stride, power_source: null });
  for (const [ch, xs] of Object.entries(cols) as [Exclude<Channel, "time" | "rr">, (number | null)[]][]) {
    if (!xs || !xs.some((v) => v !== null)) continue;
    if (ch === "power" && powerSource === null) continue;
    const s = pick(xs);
    rows.push({
      channel: ch,
      unit: ch === "cadence" ? cadenceUnit : UNITS[ch],
      samples: s,
      sample_count: s.length,
      stride_s: stride,
      power_source: ch === "power" ? powerSource : null,
    });
  }
  return rows;
}

// ---------------------------------------------------------------- FIT

type Msg = Record<string, unknown>;

/** A beat-to-beat interval outside 200-3000 ms (300 to 20 bpm) is not a heartbeat. */
const RR_MIN_MS = 200;
const RR_MAX_MS = 3000;

/**
 * FIT `hrv` messages -> the rr stream (20261208160000): beat-to-beat intervals
 * in ms, in file order, one element per beat. Each message carries up to five
 * intervals in seconds; the SDK decodes an invalid slot (0xFFFF) as null. A
 * message's TRAILING nulls are padding, not beats, and are dropped; an invalid
 * or impossible interval inside the sequence stays null, never zero, so every
 * later beat keeps its place. Not index-aligned with "time" (its clock is its
 * own running sum), so no stride. Beats are never decimated (every DFA window
 * needs consecutive intervals): past MAX_POINTS the FIRST MAX_POINTS are kept.
 * No valid beat at all: no row (not recorded).
 */
export function rrStream(hrv: Msg[]): StreamRow | null {
  const out: (number | null)[] = [];
  for (const h of hrv) {
    if (out.length >= MAX_POINTS) break;
    const xs = Array.isArray(h.time) ? (h.time as unknown[]) : [h.time];
    let end = xs.length;
    while (end > 0 && num(xs[end - 1]) === null) end--;
    for (let i = 0; i < end && out.length < MAX_POINTS; i++) {
      const s = num(xs[i]);
      const ms = s === null ? null : Math.round(s * 1000);
      out.push(ms !== null && ms >= RR_MIN_MS && ms <= RR_MAX_MS ? ms : null);
    }
  }
  if (!out.some((v) => v !== null)) return null;
  return { channel: "rr", unit: UNITS.rr, samples: out, sample_count: out.length, stride_s: null, power_source: null };
}

const isDate = (v: unknown): v is Date => v instanceof Date && !Number.isNaN(v.getTime());
const iso = (v: unknown): string | null => (isDate(v) ? v.toISOString() : null);

/**
 * canonical_sport() in 20261227130000, line for line: the parser must decide
 * "on foot" (and so the cadence unit) exactly as the database classifies the
 * row, or a counted run could carry rpm. Same cases in parse_zip.test.ts and
 * validate-db EB-20.
 */
export function canonicalSport(raw: string | null | undefined): string {
  const k = (raw ?? "").replace(/[^A-Za-z]/g, "").toLowerCase();
  if (k === "") return "other";
  if (/(cycl|bik|ride|spin)/.test(k)) return "other";
  if (/(skiing|ski$|skitour|skimo|snowboard)/.test(k) && !/(crosscountry|nordic|skate|roller|water|jet|indoor)/.test(k)) return "ski";
  if (/trail/.test(k) && !/(hik|walk|mountaineer)/.test(k)) return "trail_run";
  if (/(treadmill|virtualrun|indoorrun)/.test(k)) return "treadmill_run";
  if (k === "track" || (/track/.test(k) && /run/.test(k))) return "track";
  if (/run/.test(k)) return "run";
  if (/(hik|mountaineer)/.test(k)) return "hike";
  if (/walk/.test(k)) return "walk";
  if (/(strength|weight)/.test(k)) return "strength";
  return "other";
}

const ON_FOOT = new Set(["run", "trail_run", "treadmill_run", "track", "walk", "hike"]);

function onFoot(sportRaw: string): boolean {
  return ON_FOOT.has(canonicalSport(sportRaw));
}

/** FIT running cadence is strides per minute; steps are twice that. */
function stepsPerMin(whole: unknown, frac: unknown, foot: boolean): number | null {
  const w = num(whole);
  if (w === null) return null;
  const v = w + (num(frac) ?? 0);
  return round(foot ? v * 2 : v, 1);
}

/** Ground-contact balance in FIT is "percent left" with a scale; keep 0..100. */
function pct(v: unknown): number | null {
  const n = num(v);
  return n === null || n <= 0 || n >= 100 ? null : round(n, 2);
}

function positive(v: unknown, dp = 1): number | null {
  const n = num(v);
  return n === null || n <= 0 ? null : round(n, dp);
}

/** One FIT lap message as a row the activity_laps constraints accept. */
export function fitLap(l: Msg, i: number, foot: boolean, powerSource: "native" | "developer" | null): LapRow {
  return {
    lap_index: i,
    started_at: iso(l.startTime)!,
    elapsed_s: COL.seconds(l.totalElapsedTime),
    moving_s: COL.seconds(l.totalMovingTime ?? l.totalTimerTime),
    distance_m: COL.distance(l.totalDistance),
    ascent_m: COL.climb(l.totalAscent),
    descent_m: COL.climb(l.totalDescent),
    avg_hr: bpm(l.avgHeartRate),
    max_hr: bpm(l.maxHeartRate),
    avg_speed_mps: COL.speed(l.enhancedAvgSpeed ?? l.avgSpeed),
    avg_power_w: powerSource === "native" ? COL.power(l.avgPower) : null,
    // The column is steps per minute: a ride's rpm is not written into it.
    avg_cadence_spm: foot ? COL.cadence(stepsPerMin(l.avgRunningCadence ?? l.avgCadence, l.avgFractionalCadence, foot)) : null,
    avg_gct_ms: COL.gct(positive(l.avgStanceTime)),
    avg_gct_balance_left_pct: COL.balance(pct(l.avgStanceTimeBalance)),
    avg_vertical_oscillation_mm: COL.oscillation(positive(l.avgVerticalOscillation)),
    avg_vertical_ratio_pct: COL.ratio(positive(l.avgVerticalRatio, 2)),
    avg_step_length_mm: COL.stepLength(positive(l.avgStepLength)),
    avg_temperature_c: COL.temperature(l.avgTemperature),
    intensity: l.intensity === undefined ? null : String(l.intensity).slice(0, 20),
    lap_trigger: l.lapTrigger === undefined ? null : String(l.lapTrigger).slice(0, 30),
  };
}

/**
 * The SDK's Stream over the caller's bytes without a per-byte JS array (which
 * costs several times the file in memory). A view that is its whole buffer is
 * used as is; a sub-view is copied once.
 */
function fitStream(bytes: Uint8Array): Stream {
  const whole = bytes.buffer instanceof ArrayBuffer && bytes.byteOffset === 0 &&
    bytes.byteLength === bytes.buffer.byteLength;
  return Stream.fromArrayBuffer(whole ? bytes.buffer as ArrayBuffer : bytes.slice().buffer);
}

export function parseFit(bytes: Uint8Array): ParsedActivity {
  const stream = fitStream(bytes);
  if (!Decoder.isFIT(stream)) throw new ParseError("not a FIT file");
  const decoder = new Decoder(stream);
  if (!decoder.checkIntegrity()) throw new ParseError("FIT file failed its integrity check (CRC or size)");
  const { messages, errors } = decoder.read({
    applyScaleAndOffset: true,
    expandSubFields: true,
    expandComponents: true,
    convertTypesToStrings: true,
    convertDateTimesToDates: true,
    mergeHeartRates: true,
  });
  if (errors.length > 0) {
    throw new ParseError(`FIT decode: ${String((errors[0] as Error)?.message ?? errors[0])}`);
  }
  const m = messages as Record<string, Msg[] | undefined>;
  const fileId = (m.fileIdMesgs ?? [])[0] ?? {};
  // A multi-sport file (triathlon, brick) has one session per leg, each with its
  // own sport and records. Until legs are split into activities, refuse it
  // rather than file a run's cadence conversion over a ride's records.
  if ((m.sessionMesgs ?? []).length > 1) {
    throw new ParseError(`FIT holds ${(m.sessionMesgs ?? []).length} sessions (multi-sport); upload each leg separately`);
  }
  const session = (m.sessionMesgs ?? [])[0];
  const records = (m.recordMesgs ?? []).filter((r) => isDate(r.timestamp));
  const lapsIn = m.lapMesgs ?? [];
  if (!session && records.length === 0) throw new ParseError("FIT has no session and no records: not an activity file");

  const sport = String(session?.sport ?? (m.sportMesgs ?? [])[0]?.sport ?? "generic");
  const subSport = String(session?.subSport ?? (m.sportMesgs ?? [])[0]?.subSport ?? "generic");
  const foot = onFoot(`${sport}:${subSport}`);

  const start = iso(session?.startTime) ?? iso(records[0]?.timestamp) ?? iso(fileId.timeCreated);
  if (!start) throw new ParseError("FIT has no start time");
  const startMs = Date.parse(start);

  // Developer power (e.g. Stryd through Connect IQ) is used only when the file
  // has no native power. One series, one source.
  // The SDK returns developer values RAW: the descriptor's scale and offset
  // are applied here (value = raw / scale - offset, the FIT convention).
  const devPowerDesc = (m.fieldDescriptionMesgs ?? [])
    .find((d) => /^power$/i.test(String(d.fieldName ?? "")));
  const devPowerKey = devPowerDesc?.key as number | undefined;
  const devScale = num(devPowerDesc?.scale) ?? 1;
  const devOffset = num(devPowerDesc?.offset) ?? 0;
  const devPowerOf = (r: Msg): number | null => {
    if (devPowerKey === undefined || devScale === 0) return null;
    const raw = num((r.developerFields as Record<number, unknown> | undefined)?.[devPowerKey]);
    return raw === null ? null : nonNeg(raw / devScale - devOffset);
  };
  // Native power counts when the file reports it anywhere: per record, or only
  // as a session or lap average (a session-only file still has a 280 W mean).
  const nativePower = records.some((r) => num(r.power) !== null) ||
    num(session?.avgPower) !== null || lapsIn.some((l) => num(l.avgPower) !== null);
  const devPower = records.some((r) => devPowerOf(r) !== null);
  const powerSource: "native" | "developer" | null = nativePower ? "native" : devPower ? "developer" : null;
  const powerOf = (r: Msg): number | null =>
    powerSource === "native" ? nonNeg(r.power) : powerSource === "developer" ? devPowerOf(r) : null;

  const time = records.map((r) => round(((r.timestamp as Date).getTime() - startMs) / 1000, 2)!);
  const col = (f: (r: Msg) => number | null) => records.map(f);
  const streams = buildStreams(time, {
    distance: col((r) => round(nonNeg(r.distance), 1)),
    heart_rate: col((r) => bpm(r.heartRate)),
    speed: col((r) => round(nonNeg(r.enhancedSpeed ?? r.speed), 3)),
    power: col(powerOf),
    cadence: col((r) => stepsPerMin(r.cadence, r.fractionalCadence, foot)),
    altitude: col((r) => round(num(r.enhancedAltitude ?? r.altitude), 1)),
    gct: col((r) => positive(r.stanceTime)),
    gct_balance: col((r) => pct(r.stanceTimeBalance)),
    vertical_oscillation: col((r) => positive(r.verticalOscillation)),
    vertical_ratio: col((r) => positive(r.verticalRatio, 2)),
    step_length: col((r) => positive(r.stepLength)),
    temperature: col((r) => round(num(r.temperature), 1)),
  }, powerSource, foot ? "spm" : "rpm");
  const rr = rrStream(m.hrvMesgs ?? []);
  if (rr !== null) streams.push(rr);

  const laps: LapRow[] = lapsIn
    .filter((l) => isDate(l.startTime))
    .slice(0, MAX_LAPS)
    .map((l, i) => fitLap(l, i, foot, powerSource));

  const lastT = time.length > 0 ? time[time.length - 1] : 0;
  const elapsed = nonNeg(session?.totalElapsedTime) ?? lastT;
  const devicePart = [fileId.manufacturer, fileId.productName ?? fileId.garminProduct ?? fileId.product]
    .filter((x) => x !== undefined && x !== null && String(x) !== "")
    .map(String)
    .join(" ");
  const serial = num(fileId.serialNumber);
  const created = isDate(fileId.timeCreated) ? Math.floor(fileId.timeCreated.getTime() / 1000) : null;

  const powerMean = (() => {
    if (powerSource === "native") return round(nonNeg(session?.avgPower), 1);
    if (powerSource !== "developer") return null;
    const xs = records.map(powerOf).filter((v): v is number => v !== null);
    return xs.length === 0 ? null : round(xs.reduce((a, b) => a + b, 0) / xs.length, 1);
  })();

  return {
    format: "fit",
    activity: {
      sport_raw: `${sport}:${subSport}`.slice(0, 80),
      started_at: start,
      elapsed_s: elapsedOrRefuse(elapsed),
      moving_s: secs(session?.totalMovingTime ?? session?.totalTimerTime),
      distance_m: COL.distance(session?.totalDistance),
      ascent_m: COL.climb(session?.totalAscent),
      descent_m: COL.climb(session?.totalDescent),
      avg_hr: bpm(session?.avgHeartRate),
      max_hr: bpm(session?.maxHeartRate),
      avg_power_w: COL.power(powerMean),
      // The column is steps per minute: a ride's rpm is not written into it.
      avg_cadence: foot
        ? COL.cadence(stepsPerMin(session?.avgRunningCadence ?? session?.avgCadence, session?.avgFractionalCadence, foot))
        : null,
      source_device: devicePart === "" ? null : devicePart.slice(0, 120),
      power_source: powerSource,
      fit_file_id: serial !== null && created !== null ? `${serial}:${created}` : null,
    },
    laps,
    streams,
  };
}

// ---------------------------------------------------------- GPX / TCX

// A small scanner, not one regex with a lazy body: `<trk>` repeated with no
// close would make that regex rescan to the end for every opening (quadratic
// on a 25 MB upload). Opening tags stop at the next `<`, a close is searched
// for once, and a missing close ends the scan: nothing after it can close.
function* scan(xml: string, name: string): Generator<{ attrs: string; body: string }> {
  const open = new RegExp(`<(?:[A-Za-z0-9_]+:)?${name}\\b([^<>]*)>`, "gi");
  const close = new RegExp(`</(?:[A-Za-z0-9_]+:)?${name}\\s*>`, "gi");
  for (;;) {
    const o = open.exec(xml);
    if (!o) return;
    if (o[1].endsWith("/")) {
      yield { attrs: o[1].slice(0, -1), body: "" }; // <x .../> has no body or close
      continue;
    }
    close.lastIndex = open.lastIndex;
    const c = close.exec(xml);
    if (!c) return;
    yield { attrs: o[1], body: xml.slice(open.lastIndex, c.index) };
    open.lastIndex = close.lastIndex;
  }
}

export function tag(block: string, name: string): string | null {
  for (const x of scan(block, name)) return x.body.trim();
  return null;
}

export function blocks(xml: string, name: string): { attrs: string; body: string }[] {
  return [...scan(xml, name)];
}

export function attr(attrs: string, name: string): string | null {
  // XML allows either quote.
  const x = new RegExp(`\\b${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)')`, "i").exec(attrs);
  return x ? (x[1] ?? x[2]) : null;
}

export function haversine(a: [number, number], b: [number, number]): number {
  const R = 6371008.8;
  const rad = Math.PI / 180;
  const dLat = (b[0] - a[0]) * rad;
  const dLon = (b[1] - a[1]) * rad;
  const h = Math.sin(dLat / 2) ** 2 +
    Math.cos(a[0] * rad) * Math.cos(b[0] * rad) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(h));
}

interface Point {
  t: number;
  ele: number | null;
  hr: number | null;
  cad: number | null;
  dist: number | null;
  pos: [number, number] | null;
  /** GPX track segment: distance is never summed across a segment break (signal loss). */
  seg: number;
}

function fromPoints(points: Point[], sportRaw: string, format: "gpx" | "tcx", summary: {
  elapsed?: number | null;
  distance?: number | null;
  avgHr?: number | null;
  maxHr?: number | null;
}, laps: LapRow[]): ParsedActivity {
  if (points.length === 0) throw new ParseError(`${format.toUpperCase()} has no timed points`);
  points.sort((a, b) => a.t - b.t);
  const t0 = points[0].t;
  const time = points.map((p) => round((p.t - t0) / 1000, 2)!);
  // Distance: the file's own when it has one (TCX), else summed from position
  // (GPX). Position itself is not kept.
  let cum = 0;
  const dist = points.map((p, i) => {
    if (p.dist !== null) return round(p.dist, 1);
    const prev = points[i - 1];
    if (i > 0 && p.pos && prev.pos && prev.seg === p.seg) cum += haversine(prev.pos, p.pos);
    return p.pos ? round(cum, 1) : null;
  });
  const foot = onFoot(sportRaw);
  const streams = buildStreams(time, {
    distance: dist,
    heart_rate: points.map((p) => bpm(p.hr)),
    altitude: points.map((p) => round(p.ele, 1)),
    cadence: points.map((p) => (p.cad === null ? null : round(foot ? p.cad * 2 : p.cad, 1))),
  }, null, foot ? "spm" : "rpm");
  const hrs = points.map((p) => bpm(p.hr)).filter((v): v is number => v !== null);
  const lastDist = [...dist].reverse().find((v) => v !== null) ?? null;
  return {
    format,
    activity: {
      sport_raw: sportRaw.slice(0, 80),
      started_at: new Date(t0).toISOString(),
      elapsed_s: elapsedOrRefuse(summary.elapsed ?? time[time.length - 1]),
      moving_s: null,
      distance_m: COL.distance(summary.distance ?? lastDist),
      // A GPX/TCX elevation track is too noisy to call a measured ascent;
      // v_activity_descent computes one from the altitude stream, labelled.
      ascent_m: null,
      descent_m: null,
      avg_hr: summary.avgHr ?? (hrs.length ? bpm(hrs.reduce((a, b) => a + b, 0) / hrs.length) : null),
      max_hr: summary.maxHr ?? (hrs.length ? bpm(hrs.reduce((a, b) => Math.max(a, b))) : null),
      avg_power_w: null,
      avg_cadence: null,
      source_device: null,
      power_source: null,
      fit_file_id: null,
    },
    laps,
    streams,
  };
}

export function parseGpx(text: string): ParsedActivity {
  const trks = blocks(text, "trk");
  if (trks.length === 0) throw new ParseError("GPX has no track");
  // As with a multi-session FIT: refused, never silently cut to the first.
  if (trks.length > 1) throw new ParseError(`GPX holds ${trks.length} tracks; upload each separately`);
  const trk = trks[0];
  const sport = tag(trk.body, "type") ?? "unknown";
  const name = tag(trk.body, "name");
  const points: Point[] = [];
  const segs = blocks(trk.body, "trkseg");
  (segs.length > 0 ? segs.map((x) => x.body) : [trk.body]).forEach((segBody, seg) => {
    for (const p of blocks(segBody, "trkpt")) {
      const t = Date.parse(tag(p.body, "time") ?? "");
      if (Number.isNaN(t)) continue;
      const lat = num(attr(p.attrs, "lat"));
      const lon = num(attr(p.attrs, "lon"));
      points.push({
        t,
        ele: num(tag(p.body, "ele")),
        hr: num(tag(p.body, "hr")),
        cad: num(tag(p.body, "cad")),
        dist: null,
        pos: lat !== null && lon !== null ? [lat, lon] : null,
        seg,
      });
    }
  });
  const parsed = fromPoints(points, sport, "gpx", {}, []);
  parsed.activity.name = name;
  return parsed;
}

export function parseTcx(text: string): ParsedActivity {
  const acts = blocks(text, "Activity");
  if (acts.length === 0) throw new ParseError("TCX has no activity");
  if (acts.length > 1) throw new ParseError(`TCX holds ${acts.length} activities; upload each separately`);
  const act = acts[0];
  const sport = attr(act.attrs, "Sport") ?? "unknown";
  const points: Point[] = [];
  const laps: LapRow[] = [];
  let elapsed = 0;
  let distance = 0;
  let maxHr: number | null = null;
  blocks(act.body, "Lap").forEach((lap, i) => {
    const started = attr(lap.attrs, "StartTime");
    const secsV = nonNeg(tag(lap.body, "TotalTimeSeconds"));
    const distV = nonNeg(tag(lap.body, "DistanceMeters"));
    const avg = bpm(tag(tag(lap.body, "AverageHeartRateBpm") ?? "", "Value"));
    const mx = bpm(tag(tag(lap.body, "MaximumHeartRateBpm") ?? "", "Value"));
    elapsed += secsV ?? 0;
    distance += distV ?? 0;
    if (mx !== null) maxHr = Math.max(maxHr ?? 0, mx);
    if (started && !Number.isNaN(Date.parse(started)) && i < MAX_LAPS) {
      laps.push({
        lap_index: i, started_at: new Date(started).toISOString(), elapsed_s: COL.seconds(secsV), moving_s: null,
        distance_m: COL.distance(distV), ascent_m: null, descent_m: null, avg_hr: avg, max_hr: mx,
        avg_speed_mps: null, avg_power_w: null, avg_cadence_spm: null, avg_gct_ms: null,
        avg_gct_balance_left_pct: null, avg_vertical_oscillation_mm: null, avg_vertical_ratio_pct: null,
        avg_step_length_mm: null, avg_temperature_c: null,
        intensity: tag(lap.body, "Intensity")?.toLowerCase().slice(0, 20) ?? null,
        lap_trigger: tag(lap.body, "TriggerMethod")?.slice(0, 30) ?? null,
      });
    }
    for (const tp of blocks(lap.body, "Trackpoint")) {
      const t = Date.parse(tag(tp.body, "Time") ?? "");
      if (Number.isNaN(t)) continue;
      points.push({
        t,
        ele: num(tag(tp.body, "AltitudeMeters")),
        hr: num(tag(tag(tp.body, "HeartRateBpm") ?? "", "Value")),
        cad: num(tag(tp.body, "RunCadence") ?? tag(tp.body, "Cadence")),
        dist: nonNeg(tag(tp.body, "DistanceMeters")),
        pos: null,
        seg: 0,
      });
    }
  });
  return fromPoints(points, sport, "tcx", {
    elapsed: elapsed > 0 ? elapsed : null,
    distance: distance > 0 ? distance : null,
    maxHr,
  }, laps);
}

export function parseActivityFile(name: string, bytes: Uint8Array): ParsedActivity {
  const fmt = detectFormat(name, bytes);
  if (fmt === "fit") return parseFit(bytes);
  if (fmt === "gpx") return parseGpx(new TextDecoder().decode(bytes));
  if (fmt === "tcx") return parseTcx(new TextDecoder().decode(bytes));
  throw new ParseError(`${name}: not a FIT, GPX or TCX file`);
}
