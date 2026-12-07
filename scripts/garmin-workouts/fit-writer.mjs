// Minimal FIT binary writer shared by the workout and course encoders
// (ST-99, ST-115). Little-endian, one local message type (0) redefined
// whenever the field layout changes, as Garmin Connect's own files do.
// Zero dependencies so the Mac app can port it line for line.

export const FIT_EPOCH_MS = Date.UTC(1989, 11, 31, 0, 0, 0);
export const MANUFACTURER_DEVELOPMENT = 255;
const PROTOCOL_VERSION = 0x10; // 1.0, as Garmin Connect's own workout files
const PROFILE_VERSION = 2194; // 21.94

export const BASE = {
  enum: { id: 0x00, size: 1 },
  bool: { id: 0x00, size: 1 },
  uint8: { id: 0x02, size: 1 },
  uint16: { id: 0x84, size: 2 },
  sint32: { id: 0x85, size: 4 },
  uint32: { id: 0x86, size: 4 },
  uint32z: { id: 0x8c, size: 4 },
  string: { id: 0x07, size: null },
};

const enc = new TextEncoder();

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

/** Seconds since the FIT epoch (1989-12-31T00:00:00Z) for a JS Date. */
export function toFitTime(date) {
  return Math.floor((date.getTime() - FIT_EPOCH_MS) / 1000);
}

/** Deterministic, non-zero uint32 (uint32z treats 0 as invalid). */
export function serialFor(name, fitTime) {
  let h = 0x811c9dc5;
  for (const b of enc.encode(`${name}|${fitTime}`)) h = Math.imul(h ^ b, 0x01000193) >>> 0;
  return h === 0 ? 1 : h;
}

/** Degrees to FIT semicircles (sint32). */
export function toSemicircles(deg) {
  return Math.round(deg * (2 ** 31 / 180));
}

/**
 * A message definition is [globalNumber, [[fieldNumber, name, baseType], ...]].
 * Fields whose value is null/undefined are left out of that message.
 */
export class Writer {
  constructor() {
    this.chunks = [];
    this.layout = null;
  }

  message([global, fields], values) {
    const present = fields
      .filter(([, name]) => values[name] != null)
      .map(([num, name, type]) => {
        if (!(type in BASE)) throw new Error(`unknown FIT base type ${type}`);
        const size = type === 'string' ? enc.encode(values[name]).length + 1 : BASE[type].size;
        return { num, name, type, size };
      });
    const key = `${global}:${present.map((f) => `${f.num}/${f.size}/${f.type}`).join(',')}`;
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
      if (f.type === 'string') data.set(enc.encode(v), o); // trailing byte stays 0
      else if (f.type === 'bool') view.setUint8(o, v ? 1 : 0);
      else if (f.size === 1) view.setUint8(o, v);
      else if (f.size === 2) view.setUint16(o, v, true);
      else if (f.type === 'sint32') view.setInt32(o, v, true);
      else view.setUint32(o, v, true);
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
