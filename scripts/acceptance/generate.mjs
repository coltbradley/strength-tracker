#!/usr/bin/env node
// Writes docs/acceptance/2026-12-phone-checklist.md from the issue register and
// scripts/acceptance/manifest.mjs, keeping any ticks and Result notes already
// in the file.
//
//   node scripts/acceptance/generate.mjs          # write
//   node scripts/acceptance/generate.mjs --check  # exit 1 if the file is stale
import fs from "node:fs";
import path from "node:path";
import { checklistPath, parseChecklist, readRegister, renderChecklist } from "./checklist.mjs";

const args = process.argv.slice(2);
const check = args.includes("--check");
const outIndex = args.indexOf("--out");
const out = outIndex >= 0 ? path.resolve(args[outIndex + 1]) : checklistPath;
for (const [i, a] of args.entries()) {
  if (a === "--check" || a === "--out" || args[i - 1] === "--out") continue;
  console.error(`Unknown argument ${a}`);
  process.exit(2);
}

const previousText = fs.existsSync(out) ? fs.readFileSync(out, "utf8") : "";
const next = renderChecklist(readRegister(), parseChecklist(previousText));

if (check) {
  if (next !== previousText) {
    console.error(`${path.relative(process.cwd(), out)} is stale: run node scripts/acceptance/generate.mjs`);
    process.exit(1);
  }
  console.log("checklist is current");
} else {
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, next);
  const lines = [...parseChecklist(next).values()];
  const count = (c) => lines.filter((l) => l.channel === c).length;
  console.log(`wrote ${path.relative(process.cwd(), out)}: ${count("phone")} phone, ${count("receipt")} receipt, ${count("operator")} operator, ${count("lab")} lab, ${count("diagnostic")} diagnostic entries`);
}
