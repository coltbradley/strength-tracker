// Guard for #196: vi.waitFor has no global default (1 s), so every wait in
// the suite goes through viWaitFor (src/test-wait.ts), which carries the
// suite bound. test-wait.ts itself is the only allowed caller.

import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { describe, expect, it } from "vitest";

const SRC = __dirname;
const ALLOWED = new Set(["test-wait.ts", "test-wait.guard.test.ts"]);

function walk(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const p = join(dir, name);
    return statSync(p).isDirectory() ? walk(p) : [p];
  });
}

describe("suite wait bound", () => {
  it("no test calls vi.waitFor directly", () => {
    const offenders = walk(SRC)
      .filter((p) => /\.(ts|tsx)$/.test(p))
      .filter((p) => !ALLOWED.has(relative(SRC, p)))
      .filter((p) => /\bvi\s*\.\s*waitFor\b/.test(readFileSync(p, "utf8")))
      .map((p) => relative(SRC, p));
    expect(offenders, "use viWaitFor from test-wait instead of vi.waitFor").toEqual([]);
  });
});
