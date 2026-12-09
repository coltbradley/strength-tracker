// node --test scripts/acceptance/record.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { parseChecklist, readRegister, renderChecklist, requiredChannels } from "./checklist.mjs";
import { applyEvents, eventsFromChecklist, eventsFromReceipt } from "./record.mjs";
import { acceptanceProblems, acceptanceSectionCurrent } from "./registerAcceptance.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "..", "..");
const base = readRegister();
const ctx = (register) => ({
  by: "Tester", build: "a".repeat(40), date: "2026-12-08",
  evidence: "docs/acceptance/2026-12-phone-checklist.md",
  items: new Map(register.items.map((i) => [i.canonical_id, i])),
});
const fill = (text, edits) => {
  for (const [id, channel, result] of edits) {
    const head = `**${id}** \`${channel}\``;
    if (result === "tick") text = text.replace(`- [ ] ${head}`, `- [x] ${head}`);
    else text = text.replace(new RegExp(`(\\*\\*${id}\\*\\* \`${channel}\`[\\s\\S]*?- Result:)`), `$1 ${result}`);
  }
  return text;
};
const item = (register, id) => register.items.find((i) => i.canonical_id === id);

test("a phone pass accepts a phone-only item and records who, when and which build", () => {
  const register = structuredClone(base);
  assert.deepEqual(requiredChannels("SS-WARMUP"), ["phone"]);
  const text = fill(renderChecklist(register), [["SS-WARMUP", "phone", "tick"]]);
  const { events } = eventsFromChecklist(text, ctx(register));
  applyEvents(register, events, { date: "2026-12-08" });
  const w = item(register, "SS-WARMUP");
  assert.equal(w.acceptance_status, "accepted");
  assert.equal(w.accepted_at, "2026-12-08");
  assert.equal(w.accepted_by, "Tester");
  assert.equal(w.acceptance_receipt, "docs/acceptance/2026-12-phone-checklist.md");
  assert.equal(w.status, "completed_code");
  assert.deepEqual(acceptanceProblems(register), []);
});

test("an item that also needs a receipt stays partial after the phone pass", () => {
  const register = structuredClone(base);
  assert.deepEqual(requiredChannels("PLATFORM-MULTI-FLUSH-RESURRECT"), ["phone", "receipt"]);
  const text = fill(renderChecklist(register), [["PLATFORM-MULTI-FLUSH-RESURRECT", "phone", "tick"]]);
  applyEvents(register, eventsFromChecklist(text, ctx(register)).events, { date: "2026-12-08" });
  const r = item(register, "PLATFORM-MULTI-FLUSH-RESURRECT");
  assert.equal(r.acceptance_status, "partial");
  assert.equal(r.accepted_at, undefined);
});

test("recording the same checklist twice adds nothing", () => {
  const register = structuredClone(base);
  const text = fill(renderChecklist(register), [["SS-WARMUP", "phone", "tick"], ["SS-TIMED", "phone", "fail x0 shown"]]);
  const { events } = eventsFromChecklist(text, ctx(register));
  assert.equal(applyEvents(register, events, { date: "2026-12-08" }).added.length, 2);
  assert.equal(applyEvents(register, events, { date: "2026-12-08" }).added.length, 0);
  assert.equal(item(register, "SS-WARMUP").acceptance_events.length, 1);
});

test("a failure is recorded against the same ID, and --reopen reopens it with history", () => {
  const register = structuredClone(base);
  const text = fill(renderChecklist(register), [["SS-TIMED", "phone", "fail Record showed x0"]]);
  const { events } = eventsFromChecklist(text, ctx(register));
  const { reopened } = applyEvents(register, events, { reopen: true, date: "2026-12-08" });
  const t = item(register, "SS-TIMED");
  assert.deepEqual(reopened, ["SS-TIMED"]);
  assert.equal(t.acceptance_status, "failed");
  assert.equal(t.status, "open");
  assert.equal(t.implementation_complete, false);
  assert.equal(t.status_history.at(-1).status, "open");
  assert.match(t.status_history.at(-1).reason, /Record showed x0/);
  assert.equal(register.items.filter((i) => i.canonical_id === "SS-TIMED").length, 1);
});

test("a later pass after a failure accepts again", () => {
  const register = structuredClone(base);
  const failed = fill(renderChecklist(register), [["SS-TIMED", "phone", "fail x0"]]);
  applyEvents(register, eventsFromChecklist(failed, ctx(register)).events, { date: "2026-12-08" });
  const passed = fill(renderChecklist(register), [["SS-TIMED", "phone", "tick"]]);
  applyEvents(register, eventsFromChecklist(passed, { ...ctx(register), date: "2026-12-09", build: "b".repeat(40) }).events, { date: "2026-12-09" });
  assert.equal(item(register, "SS-TIMED").acceptance_status, "accepted");
  assert.equal(item(register, "SS-TIMED").acceptance_events.length, 2);
});

test("n/a is recorded but decides nothing; diagnostics are reported, not written", () => {
  const register = structuredClone(base);
  const text = fill(renderChecklist(register), [
    ["SS-WARMUP", "phone", "n/a no barbell today"],
    ["ST-113", "diagnostic", "timeoutFetch at 10 s, LAST SET stayed Sending"],
  ]);
  const { events, diagnostics } = eventsFromChecklist(text, ctx(register));
  applyEvents(register, events, { date: "2026-12-08" });
  assert.equal(item(register, "SS-WARMUP").acceptance_events[0].result, "not_applicable");
  assert.equal(item(register, "SS-WARMUP").acceptance_status, "pending");
  assert.deepEqual(diagnostics.map((d) => d.id), ["ST-113"]);
  assert.equal(register.items.some((i) => i.canonical_id === "ST-113"), false);
});

test("bad input is refused", () => {
  const register = structuredClone(base);
  const text = renderChecklist(register);
  assert.throws(() => eventsFromChecklist(text.replace("**SS-WARMUP** `phone`", "**SS-NOPE** `phone`").replace("- [ ] **SS-NOPE**", "- [x] **SS-NOPE**"), ctx(register)), /SS-NOPE is not in the register/);
  assert.throws(() => eventsFromChecklist(text.replace("- [ ] **SS-WARMUP** `phone`", "- [x] **SS-WARMUP** `operator`"), ctx(register)), /no `operator` channel/);
  const ticked = fill(text, [["SS-WARMUP", "phone", "tick"]]);
  assert.throws(() => eventsFromChecklist(ticked, { ...ctx(register), build: undefined }), /--build/);
});

test("only a remote HTTP receipt counts as acceptance", () => {
  const register = structuredClone(base);
  const receipt = {
    target: "http", remote: true, url_host: "example.supabase.co", generated_at: "2026-12-08T10:00:00Z",
    expect_sha: "c".repeat(40), results: [{ check: "served-build", status: "PASS" }],
    ids: { "BE-084": { checks: ["served-build"], status: "PASS" }, "BE-009": { checks: ["mcp-health"], status: "FAIL" }, "BE-090": { checks: ["x"], status: "SKIP" } },
  };
  const events = eventsFromReceipt(receipt, { ...ctx(register), build: undefined, evidence: "docs/acceptance/receipts/r.json" });
  assert.deepEqual(events.map((e) => [e.id, e.event.result, e.event.build]), [["BE-084", "passed", "c".repeat(40)], ["BE-009", "failed", "c".repeat(40)]]);
  assert.throws(() => eventsFromReceipt({ ...receipt, target: "pglite", remote: false }, ctx(register)), /refused/);
  assert.throws(() => eventsFromReceipt({ ...receipt, remote: false }, ctx(register)), /refused/);
});

test("CLI writes the register and the derived summary section consistently", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "acceptance-record-"));
  const reg = path.join(dir, "issue-register.json");
  const md = path.join(dir, "issue-register.md");
  const list = path.join(dir, "checklist.md");
  fs.copyFileSync(path.join(root, "docs/roadmaps/issue-register.json"), reg);
  fs.copyFileSync(path.join(root, "docs/roadmaps/issue-register.md"), md);
  fs.writeFileSync(list, fill(renderChecklist(base), [["SS-WARMUP", "phone", "tick"], ["SS-TIMED", "phone", "fail x0"]]));
  const run = () => execFileSync(process.execPath, [path.join(here, "record.mjs"), "--by", "Tester", "--build", "d".repeat(40),
    "--date", "2026-12-08", "--checklist", list, "--register", reg, "--summary", md, "--no-refresh"], { encoding: "utf8" });
  const out = run();
  assert.match(out, /2 new result\(s\)/);
  assert.match(out, /Re-run with --reopen/);
  const written = JSON.parse(fs.readFileSync(reg, "utf8"));
  assert.deepEqual(acceptanceProblems(written), []);
  assert.ok(acceptanceSectionCurrent(fs.readFileSync(md, "utf8"), written));
  const pending = written.items.filter((i) => i.status === "completed_code").length - 2;
  assert.match(fs.readFileSync(md, "utf8"), new RegExp(`Accepted 1, partial 0, failed 1, pending ${pending}\\.`));
  assert.match(run(), /0 new result\(s\), 2 already recorded/);
  // The rest of the register is untouched apart from the two items.
  const before = readRegister();
  const changed = written.items.filter((i, n) => JSON.stringify(i) !== JSON.stringify(before.items[n])).map((i) => i.canonical_id);
  assert.deepEqual(changed.sort(), ["SS-TIMED", "SS-WARMUP"]);
  fs.rmSync(dir, { recursive: true });
});

test("parseChecklist refuses duplicate entries", () => {
  const text = renderChecklist(base);
  const dup = text + "\n- [ ] **SS-WARMUP** `phone` again\n  - Result:\n";
  assert.throws(() => parseChecklist(dup), /Duplicate checklist entry SS-WARMUP phone/);
});
