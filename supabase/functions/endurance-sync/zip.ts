// A minimal ZIP reader: enough for Garmin's FIT download (a ZIP holding
// `<id>_ACTIVITY.fit`), Export Original, and a small export of several files.
//
// No dependency: Deno's DecompressionStream speaks raw deflate, and a ZIP is a
// central directory pointing at deflated or stored entries. ZIP64 and
// encryption are refused rather than half-read. Sizes are capped on the way in
// AND enforced while inflating, so a small file that claims to be small and
// inflates to gigabytes (a zip bomb) stops at the cap.

export interface ZipEntry {
  name: string;
  bytes: Uint8Array;
}

export class ZipError extends Error {}

const EOCD = 0x06054b50;
const CENTRAL = 0x02014b50;
const LOCAL = 0x04034b50;

export function isZip(bytes: Uint8Array): boolean {
  return bytes.length >= 4 && bytes[0] === 0x50 && bytes[1] === 0x4b &&
    bytes[2] === 0x03 && bytes[3] === 0x04;
}

async function inflateRaw(data: Uint8Array, cap: number): Promise<Uint8Array> {
  const stream = new Blob([new Uint8Array(data)]).stream().pipeThrough(
    new DecompressionStream("deflate-raw"),
  );
  const chunks: Uint8Array[] = [];
  let total = 0;
  for await (const chunk of stream) {
    total += chunk.length;
    if (total > cap) throw new ZipError(`entry inflates past ${cap} bytes`);
    chunks.push(chunk);
  }
  const out = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) {
    out.set(c, off);
    off += c.length;
  }
  return out;
}

/**
 * Read every file entry (directories skipped). `maxEntryBytes` bounds one
 * inflated entry, `maxTotalBytes` the sum, `maxEntries` the count.
 */
export async function unzip(
  bytes: Uint8Array,
  { maxEntryBytes = 64 * 1024 * 1024, maxTotalBytes = 128 * 1024 * 1024, maxEntries = 500 } = {},
): Promise<ZipEntry[]> {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  // The end-of-central-directory record sits in the last 22 + 65535 bytes.
  let eocd = -1;
  for (let i = bytes.length - 22; i >= Math.max(0, bytes.length - 22 - 65535); i--) {
    if (view.getUint32(i, true) === EOCD) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw new ZipError("not a zip (no end of central directory)");
  const count = view.getUint16(eocd + 10, true);
  const cdOffset = view.getUint32(eocd + 16, true);
  if (count === 0xffff || cdOffset === 0xffffffff) {
    throw new ZipError("zip64 archives are not supported");
  }
  if (count > maxEntries) throw new ZipError(`more than ${maxEntries} entries`);

  const decoder = new TextDecoder();
  const out: ZipEntry[] = [];
  let total = 0;
  let p = cdOffset;
  for (let n = 0; n < count; n++) {
    if (p + 46 > bytes.length || view.getUint32(p, true) !== CENTRAL) {
      throw new ZipError("corrupt central directory");
    }
    const flags = view.getUint16(p + 8, true);
    const method = view.getUint16(p + 10, true);
    const compSize = view.getUint32(p + 20, true);
    const size = view.getUint32(p + 24, true);
    const nameLen = view.getUint16(p + 28, true);
    const extraLen = view.getUint16(p + 30, true);
    const commentLen = view.getUint16(p + 32, true);
    const localOff = view.getUint32(p + 42, true);
    const name = decoder.decode(bytes.subarray(p + 46, p + 46 + nameLen));
    p += 46 + nameLen + extraLen + commentLen;

    if (name.endsWith("/")) continue;
    if (flags & 0x1) throw new ZipError(`${name}: encrypted entries are not supported`);
    if (size > maxEntryBytes) throw new ZipError(`${name}: larger than ${maxEntryBytes} bytes`);
    if (localOff + 30 > bytes.length || view.getUint32(localOff, true) !== LOCAL) {
      throw new ZipError(`${name}: corrupt local header`);
    }
    const lNameLen = view.getUint16(localOff + 26, true);
    const lExtraLen = view.getUint16(localOff + 28, true);
    const start = localOff + 30 + lNameLen + lExtraLen;
    if (start + compSize > bytes.length) throw new ZipError(`${name}: truncated`);
    const data = bytes.subarray(start, start + compSize);

    let content: Uint8Array;
    if (method === 0) content = data.slice();
    else if (method === 8) content = await inflateRaw(data, maxEntryBytes);
    else throw new ZipError(`${name}: compression method ${method} not supported`);

    total += content.length;
    if (total > maxTotalBytes) throw new ZipError(`archive inflates past ${maxTotalBytes} bytes`);
    out.push({ name, bytes: content });
  }
  return out;
}
