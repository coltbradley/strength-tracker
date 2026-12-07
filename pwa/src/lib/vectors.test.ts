// Replays the shared test vectors (vectors/*.json at the repository root)
// against the TypeScript implementation. The Swift StrengthCore port runs the
// same files; a vector that fails here or there is a divergence between the
// two implementations of one rule. See vectors/README.md.
//
//   npm test -- --run src/lib/vectors.test.ts   replay (CI)
//   npm run vectors                             regenerate, then replay

import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { describe, expect, it } from "vitest";
import { canonical } from "./vectors/codec";
import { MODULES } from "./vectors/registry";
import { recordAll, renderFile, run, VECTOR_FORMAT, type VectorFile } from "./vectors/record";

const DIR = resolve(__dirname, "../../../vectors");
const recorded = recordAll();

if (process.env.VECTORS_RECORD === "1") {
  for (const file of recorded.values()) writeFileSync(join(DIR, `${file.module}.json`), renderFile(file));
}

const read = (module: string): VectorFile =>
  JSON.parse(readFileSync(join(DIR, `${module}.json`), "utf8")) as VectorFile;

describe("shared vectors", () => {
  it("there is one file per registered module and no other", () => {
    const files = readdirSync(DIR).filter((f) => f.endsWith(".json")).map((f) => f.replace(/\.json$/, ""));
    expect(files.sort()).toEqual([...MODULES].sort());
  });

  for (const module of MODULES) {
    describe(module, () => {
      const file = read(module);

      it("is a well-formed vector file", () => {
        expect(file.format).toBe(VECTOR_FORMAT);
        expect(file.module).toBe(module);
        expect(file.count).toBe(file.vectors.length);
        expect(file.vectors.length).toBeGreaterThan(0);
        for (const v of file.vectors) expect(v.module).toBe(module);
      });

      it("every vector's output is what the TypeScript implementation returns", () => {
        const mismatches: string[] = [];
        for (const [i, v] of file.vectors.entries()) {
          const actual = canonical(run(v.module, v.fn, v.input));
          const expected = canonical(v.output);
          if (actual !== expected)
            mismatches.push(`#${i} ${v.fn}(${canonical(v.input)}): expected ${expected}, got ${actual}`);
        }
        expect(mismatches.slice(0, 10), `${mismatches.length} of ${file.vectors.length} vectors differ`).toEqual([]);
      });

      it("the file holds exactly the inputs cases.ts generates (regenerate with npm run vectors)", () => {
        const want = recorded.get(module)!.vectors.map((v) => `${v.fn} ${v.tag} ${canonical(v.input)}`);
        const have = file.vectors.map((v) => `${v.fn} ${v.tag} ${canonical(v.input)}`);
        expect(have.length, "vector count").toBe(want.length);
        const firstDiff = have.findIndex((h, i) => h !== want[i]);
        expect(firstDiff === -1 ? null : { at: firstDiff, file: have[firstDiff], generated: want[firstDiff] }).toBeNull();
      });
    });
  }
});
