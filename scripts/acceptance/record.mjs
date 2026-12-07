#!/usr/bin/env node
// Records acceptance results into the issue register (ST-76), keeping the
// register the evidence record.
//
//   node scripts/acceptance/record.mjs --by Colt --build <served sha>
//       reads docs/acceptance/2026-12-phone-checklist.md: ticked lines are
//       passes, "Result: fail ..." failures, "Result: n/a ..." not applicable
//   node scripts/acceptance/record.mjs --by Colt --receipts docs/acceptance/receipts/<file>.json
//       reads a receipts.mjs --out file; only an HTTP receipt against a REMOTE
//       deployment is accepted (PGlite and local-stack receipts prove code, not
//       the deployment)
//   --reopen    also reopen failed completed_code items (status -> open, with a
//               status_history entry), as the register's contract asks
//   --dry-run   print what would change, write nothing
//   --date YYYY-MM-DD   defaults to today
//
// Events are append-only and de-duplicated, so recording the same checklist
// twice changes nothing. Diagnostic lines (ST-113, ST-114) are not register
// items: their results are printed for Linear and nothing is written.
import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { pathToFileURL } from "node:url";
import {
  checklistPath, outcome, parseChecklist, registerPath, requiredChannels, root,
} from "./checklist.mjs";
import { applyDerived, writeAcceptanceSection } from "./registerAcceptance.mjs";

const summaryDefault = path.join(root, "docs/roadmaps/issue-register.md");

function parseArgs(argv) {
  const opts = { reopen: false, dryRun: false, refresh: true };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => {
      const v = argv[++i];
      if (v === undefined || v.startsWith("--")) throw new Error(`${a} needs a value`);
      return v;
    };
    if (a === "--by") opts.by = next();
    else if (a === "--build") opts.build = next();
    else if (a === "--date") opts.date = next();
    else if (a === "--checklist") opts.checklist = next();
    else if (a === "--receipts") opts.receipts = next();
    else if (a === "--register") opts.register = next();
    else if (a === "--summary") opts.summary = next();
    else if (a === "--reopen") opts.reopen = true;
    else if (a === "--dry-run") opts.dryRun = true;
    else if (a === "--no-refresh") opts.refresh = false;
    else throw new Error(`Unknown argument ${a}`);
  }
  if (!opts.by) throw new Error("--by <name> is required: who did the acceptance");
  if (opts.date && !/^\d{4}-\d{2}-\d{2}$/.test(opts.date)) throw new Error("--date must be YYYY-MM-DD");
  return opts;
}

function today() {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

const rel = (file) => path.relative(root, path.resolve(file)).split(path.sep).join("/");

/** Events from a filled-in checklist. Pure apart from reading `text`. */
export function eventsFromChecklist(text, { by, build, date, evidence, items }) {
  const events = [];
  const diagnostics = [];
  const warnings = [];
  for (const entry of parseChecklist(text).values()) {
    if (entry.channel === "diagnostic") {
      // A diagnostic's finding is its note; report it whether or not ticked.
      if (entry.checked || entry.result) diagnostics.push({ id: entry.id, result: outcome(entry) ?? "noted", note: entry.result });
      continue;
    }
    const result = outcome(entry);
    if (!result) continue;
    if (entry.channel === "receipt") {
      warnings.push(`${entry.id}: receipt lines are recorded with --receipts, not by ticking; ignored`);
      continue;
    }
    if (!items.has(entry.id)) throw new Error(`${entry.id} is not in the register`);
    if (!requiredChannels(entry.id).includes(entry.channel))
      throw new Error(`${entry.id} has no \`${entry.channel}\` channel in the manifest`);
    if (!build) throw new Error("--build <sha> is required to record checklist results (the SHA Settings shows)");
    events.push({ id: entry.id, event: { date, channel: entry.channel, result, by, build, evidence, note: entry.result || null } });
  }
  return { events, diagnostics, warnings };
}

/** Events from a receipts.mjs --out file. */
export function eventsFromReceipt(receipt, { by, build, date, evidence, items }) {
  if (receipt.target !== "http" || receipt.remote !== true)
    throw new Error(`refused: ${evidence} is a ${receipt.target}${receipt.remote ? "" : " (local)"} receipt; only an HTTP receipt against the deployment counts as acceptance`);
  // The served build is known only if the served-build check proved it.
  const served = receipt.results?.some((r) => r.check === "served-build" && r.status === "PASS") ? receipt.expect_sha : null;
  const sha = build ?? served;
  const events = [];
  for (const [id, s] of Object.entries(receipt.ids ?? {})) {
    if (!["PASS", "FAIL"].includes(s.status)) continue;
    if (!items.has(id)) throw new Error(`${id} is not in the register`);
    events.push({
      id,
      event: {
        date: receipt.generated_at?.slice(0, 10) ?? date, channel: "receipt",
        result: s.status === "PASS" ? "passed" : "failed", by, build: sha ?? "unknown",
        evidence, note: `${s.checks.join(", ")} on ${receipt.url_host}`,
      },
    });
  }
  return events;
}

const sameEvent = (a, b) => JSON.stringify(a) === JSON.stringify(b);

/** Applies events to a register object in place; returns what changed. */
export function applyEvents(register, events, { reopen = false, date }) {
  const items = new Map(register.items.map((i) => [i.canonical_id, i]));
  const added = [];
  for (const { id, event } of events) {
    const item = items.get(id);
    item.acceptance_events ??= [];
    if (item.acceptance_events.some((e) => sameEvent(e, event))) continue;
    item.acceptance_events.push(event);
    added.push({ id, event });
  }
  const touched = new Set(added.map((a) => a.id));
  const reopened = [];
  for (const id of touched) {
    const item = items.get(id);
    applyDerived(item);
    if (reopen && item.acceptance_status === "failed" && item.status === "completed_code") {
      const failure = item.acceptance_events.filter((e) => e.result === "failed").at(-1);
      item.status = "open";
      item.implementation_complete = false;
      item.status_history.push({
        date,
        status: "open",
        reason: `Acceptance failed (${failure.channel}, build ${failure.build}, ${failure.by}): ${failure.note ?? "see acceptance_events"}. Reopened under the same ID; commit a regression witnessing it before patching.`,
      });
      reopened.push(id);
    }
  }
  return { added, reopened };
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const date = opts.date ?? today();
  const regFile = path.resolve(opts.register ?? registerPath);
  const summaryFile = path.resolve(opts.summary ?? summaryDefault);
  const register = JSON.parse(fs.readFileSync(regFile, "utf8"));
  const items = new Map(register.items.map((i) => [i.canonical_id, i]));

  let events = [];
  let diagnostics = [];
  if (opts.receipts) {
    const file = path.resolve(opts.receipts);
    if (!file.startsWith(root + path.sep)) throw new Error("keep the receipt file inside the repository (docs/acceptance/receipts/) so its evidence path resolves");
    events = eventsFromReceipt(JSON.parse(fs.readFileSync(file, "utf8")), { by: opts.by, build: opts.build, date, evidence: rel(file), items });
  } else {
    const file = path.resolve(opts.checklist ?? checklistPath);
    const parsed = eventsFromChecklist(fs.readFileSync(file, "utf8"), { by: opts.by, build: opts.build, date, evidence: rel(file), items });
    events = parsed.events;
    diagnostics = parsed.diagnostics;
    for (const w of parsed.warnings) console.warn(`warning: ${w}`);
  }

  const { added, reopened } = applyEvents(register, events, { reopen: opts.reopen, date });
  for (const { id, event } of added) console.log(`${event.result.padEnd(14)} ${id} (${event.channel})${event.note ? `: ${event.note}` : ""}`);
  console.log(`${added.length} new result(s), ${events.length - added.length} already recorded`);
  for (const id of reopened) console.log(`reopened ${id}`);
  const failedNotReopened = added.filter((a) => a.event.result === "failed" && !reopened.includes(a.id) && items.get(a.id).status === "completed_code");
  if (failedNotReopened.length && !opts.reopen)
    console.log(`failed and still completed_code: ${[...new Set(failedNotReopened.map((a) => a.id))].join(", ")}. Re-run with --reopen to reopen them under the same IDs.`);
  for (const d of diagnostics) console.log(`diagnostic ${d.id}: ${d.result}${d.note ? `: ${d.note}` : ""} (copy to Linear; not a register item)`);

  if (opts.dryRun || added.length === 0) return;
  fs.writeFileSync(regFile, JSON.stringify(register, null, 2) + "\n");
  fs.writeFileSync(summaryFile, writeAcceptanceSection(fs.readFileSync(summaryFile, "utf8"), register));
  if (reopened.length && opts.refresh) {
    // Status changed: refresh the derived markers, source index and counts.
    execFileSync(process.execPath, [path.join(root, "scripts/validate-issue-register.mjs"), "--refresh"], { stdio: "inherit" });
  }
  if (opts.refresh) execFileSync(process.execPath, [path.join(root, "scripts/validate-issue-register.mjs")], { stdio: "inherit" });
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  main().catch((e) => { console.error(e.message); process.exit(1); });
}
