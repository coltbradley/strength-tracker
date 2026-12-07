// Runs every vector input through the TypeScript implementation and renders
// the vector files (vectors/<module>.json at the repository root). Used by
// `npm run vectors` to write them and by vectors.test.ts to check them.

import { canonical, decode, encode, outcome, type Encoded } from "./codec";
import { vectorCases, type VectorTag } from "./cases";
import { MODULES, REGISTRY } from "./registry";

export const VECTOR_FORMAT = 1;

export interface Vector {
  module: string;
  fn: string;
  tag: VectorTag;
  input: Encoded;
  output: Encoded;
}

export interface VectorFile {
  format: number;
  module: string;
  count: number;
  vectors: Vector[];
}

/** Call `module.fn` with an encoded argument list; the encoded outcome. */
export function run(module: string, fn: string, input: Encoded): Encoded {
  const f = REGISTRY[module]?.[fn];
  if (!f) throw new Error(`no vector function ${module}.${fn}`);
  const args = decode(input) as unknown[];
  return outcome(() => f(...args));
}

export function recordAll(): Map<string, VectorFile> {
  const files = new Map<string, VectorFile>();
  for (const module of MODULES) files.set(module, { format: VECTOR_FORMAT, module, count: 0, vectors: [] });
  for (const c of vectorCases()) {
    const file = files.get(c.module);
    if (!file) throw new Error(`vector case for unregistered module ${c.module}`);
    const input = encode(c.input);
    file.vectors.push({ module: c.module, fn: c.fn, tag: c.tag, input, output: run(c.module, c.fn, input) });
  }
  for (const file of files.values()) file.count = file.vectors.length;
  return files;
}

/**
 * The file text: a fixed header, then one vector per line so a changed
 * output shows up as a one-line diff. Plain JSON either way.
 */
export function renderFile(file: VectorFile): string {
  const lines = file.vectors.map((v) =>
    canonical({ fn: v.fn, input: v.input, module: v.module, output: v.output, tag: v.tag }),
  );
  return (
    `{"format":${file.format},"module":${JSON.stringify(file.module)},"count":${file.count},"vectors":[\n` +
    lines.join(",\n") +
    `\n]}\n`
  );
}
