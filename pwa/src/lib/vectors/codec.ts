// The JSON encoding of the shared test vectors (vectors/README.md).
//
// JSON has no undefined, NaN, Infinity or -0, and the pure rules take and
// return all four (a draft with no typed value, a plate split asked for an
// infinite target, a throw). They are written as tagged objects so the files
// stay plain JSON that Swift's JSONDecoder can read:
//
//   undefined      {"$undefined":true}
//   NaN            {"$number":"NaN"}
//   +/-Infinity    {"$number":"Infinity"} / {"$number":"-Infinity"}
//   -0             {"$number":"-0"}
//   a throw        {"$throws":{"name":"LoadIntegrityError","code":"too_small"}}
//
// Every other number is written as JavaScript prints it (the shortest text
// that reads back as the same double), so a decoder gets the exact value.
// Object keys are sorted, so the same value always encodes to the same text.

export type Encoded =
  | null
  | boolean
  | number
  | string
  | Encoded[]
  | { [key: string]: Encoded };

export function encode(value: unknown): Encoded {
  if (value === undefined) return { $undefined: true };
  if (value === null) return null;
  if (typeof value === "number") {
    if (Number.isNaN(value)) return { $number: "NaN" };
    if (value === Infinity) return { $number: "Infinity" };
    if (value === -Infinity) return { $number: "-Infinity" };
    if (Object.is(value, -0)) return { $number: "-0" };
    return value;
  }
  if (typeof value === "boolean" || typeof value === "string") return value;
  if (Array.isArray(value)) return value.map(encode);
  if (typeof value === "object") {
    const out: { [key: string]: Encoded } = {};
    for (const key of Object.keys(value as object).sort()) {
      out[key] = encode((value as Record<string, unknown>)[key]);
    }
    return out;
  }
  throw new Error(`cannot encode a ${typeof value} in a vector`);
}

export function decode(value: Encoded): unknown {
  if (value === null || typeof value !== "object") return value;
  if (Array.isArray(value)) return value.map(decode);
  const keys = Object.keys(value);
  if (keys.length === 1 && keys[0] === "$undefined") return undefined;
  if (keys.length === 1 && keys[0] === "$number") {
    const n = value.$number;
    if (n === "NaN") return NaN;
    if (n === "Infinity") return Infinity;
    if (n === "-Infinity") return -Infinity;
    if (n === "-0") return -0;
    throw new Error(`unknown $number ${String(n)}`);
  }
  const out: Record<string, unknown> = {};
  for (const key of keys) out[key] = decode(value[key]);
  return out;
}

/** What a call produced: its value, or the error it threw, encoded. */
export function outcome(run: () => unknown): Encoded {
  try {
    return encode(run());
  } catch (e) {
    const err = e as { name?: string; code?: string };
    const thrown: Record<string, unknown> = { name: err?.name ?? "Error" };
    if (typeof err?.code === "string") thrown.code = err.code;
    return { $throws: encode(thrown) };
  }
}

/** Canonical text: sorted keys (encode already sorts), no whitespace. */
export function canonical(value: Encoded): string {
  return JSON.stringify(value);
}
