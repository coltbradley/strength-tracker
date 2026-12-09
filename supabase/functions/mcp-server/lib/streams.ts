// A stored activity stream (up to 20 000 samples) is far too long for a model
// turn. This reduces one channel to its statistics and a short series of
// bucket means, keyed by elapsed seconds, which is enough to see a running
// dynamics trend across a run (ground contact rising as the legs tire) without
// shipping every sample.
//
// Invalid samples are UNKNOWN, never zero, by the same rule the
// v_activity_running_dynamics view applies: a watch writes 0 ground contact
// while stopped, and averaging it in would describe a run nobody ran.

export interface StoredStream {
  channel: string;
  unit: string;
  samples: (number | null)[];
  sample_count: number;
  stride_s: number | null;
  power_source: "native" | "developer" | null;
}

export interface StreamSummary {
  channel: string;
  unit: string;
  power_source?: "native" | "developer";
  samples: number;
  valid: number;
  min: number | null;
  max: number | null;
  mean: number | null;
  /** [elapsed seconds at bucket start, bucket mean or null]. */
  series: [number, number | null][];
}

const POSITIVE_ONLY = new Set(["gct", "vertical_oscillation", "vertical_ratio", "step_length", "cadence"]);

export function validSample(channel: string, v: number | null): v is number {
  if (v === null || !Number.isFinite(v)) return false;
  if (channel === "gct_balance") return v > 0 && v < 100;
  // Beat-to-beat intervals, ms: 300 to 20 bpm (the parser's own bounds).
  if (channel === "rr") return v >= 200 && v <= 3000;
  if (POSITIVE_ONLY.has(channel)) return v > 0;
  return true;
}

/**
 * The rr channel (TP-6) has one element per heartbeat, not per record, so it
 * is NOT index-aligned with the time channel: its elapsed time is the running
 * sum of its own intervals. An invalid beat adds nothing to that clock.
 */
function rrClock(samples: (number | null)[]): number[] {
  const out: number[] = [];
  let ms = 0;
  for (const v of samples) {
    out.push(ms / 1000);
    if (validSample("rr", v)) ms += v;
  }
  return out;
}

const r2 = (v: number) => Math.round(v * 100) / 100;

export function summarizeStream(
  s: StoredStream,
  time: (number | null)[] | null,
  points: number,
): StreamSummary {
  const n = s.samples.length;
  const valid = s.samples.filter((v) => validSample(s.channel, v)) as number[];
  if (s.channel === "rr") time = rrClock(s.samples);
  const elapsedAt = (i: number) => {
    const t = time?.[i];
    if (typeof t === "number" && Number.isFinite(t)) return Math.round(t);
    return Math.round(i * (s.stride_s ?? 1));
  };
  const series: [number, number | null][] = [];
  const buckets = Math.max(1, Math.min(points, n));
  for (let b = 0; b < buckets && n > 0; b++) {
    const from = Math.floor((b * n) / buckets);
    const to = Math.floor(((b + 1) * n) / buckets);
    let sum = 0;
    let k = 0;
    for (let i = from; i < to; i++) {
      const v = s.samples[i];
      if (validSample(s.channel, v)) {
        sum += v;
        k++;
      }
    }
    series.push([elapsedAt(from), k ? r2(sum / k) : null]);
  }
  return {
    channel: s.channel,
    unit: s.unit,
    ...(s.power_source ? { power_source: s.power_source } : {}),
    samples: n,
    valid: valid.length,
    min: valid.length ? r2(Math.min(...valid)) : null,
    max: valid.length ? r2(Math.max(...valid)) : null,
    mean: valid.length ? r2(valid.reduce((a, b) => a + b, 0) / valid.length) : null,
    series,
  };
}
