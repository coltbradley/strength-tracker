// Local documentation checker. --refresh updates derived status views only.
import fs from "node:fs";
import path from "node:path";
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import { acceptanceProblems, acceptanceSectionCurrent, writeAcceptanceSection } from "./acceptance/registerAcceptance.mjs";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const registerPath = path.join(root, "docs/roadmaps/issue-register.json");
const indexPath = path.join(root, "docs/audits/2026-10-03-issue-source-index.csv");
const summaryPath = path.join(root, "docs/roadmaps/issue-register.md");
const masterPlanPath = path.join(root, "docs/superpowers/plans/2026-10-03-feedback-remediation.md");
const refresh = process.argv.includes("--refresh");
assert(process.argv.slice(2).every((arg) => arg === "--refresh"), "Unknown argument");

function parseCsv(text) {
  const rows = [];
  let row = [], field = "", quoted = false;
  for (let i = 0; i < text.length; i++) {
    const char = text[i];
    if (char === '"') {
      if (quoted && text[i + 1] === '"') { field += '"'; i++; }
      else quoted = !quoted;
    } else if (char === "," && !quoted) { row.push(field); field = ""; }
    else if (char === "\n" && !quoted) {
      row.push(field.replace(/\r$/, "")); rows.push(row); row = []; field = "";
    } else field += char;
  }
  assert(!quoted, "Unclosed CSV quote");
  if (field || row.length) { row.push(field); rows.push(row); }
  const [header, ...values] = rows;
  for (const value of values) assert.equal(value.length, header.length, "CSV column count");
  return { header, rows: values.map((value) => Object.fromEntries(header.map((key, i) => [key, value[i]]))) };
}

function serializeCsv(header, rows) {
  const quote = (value) => /[",\r\n]/.test(value) ? `"${value.replaceAll('"', '""')}"` : value;
  return [header, ...rows.map((row) => header.map((key) => row[key] ?? ""))]
    .map((row) => row.map(quote).join(",")).join("\n") + "\n";
}

const register = JSON.parse(fs.readFileSync(registerPath, "utf8"));
const { header, rows } = parseCsv(fs.readFileSync(indexPath, "utf8"));
const items = new Map();
const counts = {};
for (const item of register.items) {
  assert(!items.has(item.canonical_id), `Duplicate canonical ID ${item.canonical_id}`);
  assert(Object.hasOwn(register.status_contract, item.status), `Unknown status ${item.status}`);
  if (refresh) item.implementation_complete = item.status === "completed_code";
  assert.equal(item.implementation_complete, item.status === "completed_code", item.canonical_id);
  assert(item.source_ids.length && item.source_evidence.length && item.acceptance.length, `Missing evidence/acceptance ${item.canonical_id}`);
  assert(item.status_history.length, `Missing history ${item.canonical_id}`);
  assert.equal(item.status_history.at(-1).status, item.status, `Stale history ${item.canonical_id}`);
  for (const file of item.files) assert(fs.existsSync(path.join(root, file)), `Missing reference ${file}`);
  const [plan, anchor] = item.plan.split("#");
  assert(fs.readFileSync(path.join(root, plan), "utf8").includes(`id="${anchor}"`), `Missing plan anchor ${item.plan}`);
  items.set(item.canonical_id, item);
  counts[item.status] = (counts[item.status] ?? 0) + 1;
}
assert.equal(rows.length, register.source_records, "Source record count changed");
for (const row of rows) {
  const references = row.canonical_ids.split(";").map((id) => {
    const item = items.get(id);
    assert(item?.source_ids.includes(row.id), `Unmapped source ${row.id}/${id}`);
    return item;
  });
  const status = [...new Set(references.map((item) => item.status))].join(";");
  if (refresh) row.current_status = status;
  else assert.equal(row.current_status, status, `Stale source status ${row.id}`);
  if (row.source !== "live public.feedback") {
    const line = fs.readFileSync(path.join(root, row.source), "utf8").split("\n")[Number(row.source_line) - 1];
    assert(line?.includes(row.id), `Moved source anchor ${row.id}: ${row.source}:${row.source_line}`);
  }
}

let summary = fs.readFileSync(summaryPath, "utf8");
if (refresh) summary = summary.replace(/^Branch: `[^`]+`/m, `Branch: \`${register.branch}\``);
else assert(summary.includes(`Branch: \`${register.branch}\``), "Stale register branch header");
for (const item of items.values()) {
  const line = summary.split("\n").find((text) => text.includes(`| ${item.canonical_id} |`));
  assert(line, `Missing summary ${item.canonical_id}`);
  const columns = line.split("|");
  const marker = item.implementation_complete ? "[x]" : "[ ]";
  if (refresh) {
    columns[1] = ` ${marker} `; columns[4] = ` ${item.status} `;
    summary = summary.replace(line, columns.join("|"));
  } else {
    assert.equal(columns[1].trim(), marker, `Stale completion marker ${item.canonical_id}`);
    assert.equal(columns[4].trim(), item.status, `Stale summary state ${item.canonical_id}`);
  }
}
const countSentence = `${counts.completed_code ?? 0} consequences are completed in code, ${counts.open ?? 0} are current open defects, ${counts.needs_reproduction ?? 0} need reproduction/operating proof, ${counts.decision ?? 0} need a choice, and ${counts.deferred ?? 0} retain an explicit later gate.`;
const oldCountSentence = summary.split("\n").find((line) => /^\d+ consequences are completed in code,/.test(line));
assert(oldCountSentence, "Missing summary counts");
if (refresh) summary = summary.replace(oldCountSentence, countSentence + " Counts split partial findings and do not imply every open item was reproduced in the app.");
else assert(oldCountSentence.startsWith(countSentence), "Stale summary counts");
let masterPlan = fs.readFileSync(masterPlanPath, "utf8");
for (const [state, label] of Object.entries({ completed_code: "Completed in code", open: "Current open defects", needs_reproduction: "Need reproduction or operating proof", decision: "Need a product/policy decision", deferred: "Explicit later activation gate" })) {
  // The table may be column-padded by a formatter; match by cell, keep padding.
  const cells = (line) => line.split("|").slice(1, -1).map((cell) => cell.trim());
  const previous = masterPlan.split("\n").find((line) => line.startsWith("|") && cells(line)[0] === label);
  assert(previous, `Missing master count ${label}`);
  const expected = String(counts[state] ?? 0);
  if (refresh) {
    const parts = previous.split("|");
    const width = parts[2].length - 2;
    parts[2] = ` ${expected.padStart(Math.max(width, expected.length))} `;
    masterPlan = masterPlan.replace(previous, parts.join("|"));
  } else assert.equal(cells(previous)[1], expected, `Stale master count ${label}`);
}
// Acceptance results recorded by scripts/acceptance/record.mjs.
const acceptanceIssues = acceptanceProblems(register);
assert(acceptanceIssues.length === 0, `Inconsistent acceptance state:\n${acceptanceIssues.join("\n")}`);
if (refresh) summary = writeAcceptanceSection(summary, register);
else assert(acceptanceSectionCurrent(summary, register), "Stale acceptance section in issue-register.md, run --refresh");
if (refresh) {
  register.counts = counts;
  fs.writeFileSync(registerPath, JSON.stringify(register, null, 2) + "\n");
  fs.writeFileSync(indexPath, serializeCsv(header, rows));
  fs.writeFileSync(summaryPath, summary);
  fs.writeFileSync(masterPlanPath, masterPlan);
} else assert.deepEqual(register.counts, counts, "Stale status counts, run --refresh");
console.log(`${items.size} canonical consequences; ${rows.length} source records; ${JSON.stringify(counts)}; ${refresh ? "derived views refreshed" : "valid"}`);
