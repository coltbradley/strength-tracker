// node --test scripts/acceptance/generate.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import {
  checklistPath, checkCoverage, outcome, parseChecklist, readRegister, renderChecklist, requiredChannels,
} from "./checklist.mjs";
import { DIAGNOSTICS, PHONE, RECEIPT } from "./manifest.mjs";

const register = readRegister();
const completed = register.items.filter((i) => i.status === "completed_code");

test("every completed_code item has at least one acceptance channel", () => {
  checkCoverage(register);
  for (const item of completed) assert.ok(requiredChannels(item.canonical_id).length > 0, item.canonical_id);
  // A floor, not an exact count: items close over time and each needs a channel
  // (checked above). Fewer than the 212 the kit was built for means items fell out.
  assert.ok(completed.length >= 212, `completed_code count ${completed.length}`);
});

test("a newly completed item without a channel fails generation", () => {
  const extra = structuredClone(register);
  extra.items.push({ ...structuredClone(completed[0]), canonical_id: "SS-NEW-THING" });
  assert.throws(() => renderChecklist(extra), /SS-NEW-THING is completed_code but has no acceptance channel/);
});

test("a manifest entry for a non-completed item is refused", () => {
  const changed = structuredClone(register);
  changed.items.find((i) => i.canonical_id === "SS-WARMUP").status = "open";
  assert.throws(() => renderChecklist(changed), /PHONE\.SS-WARMUP is open/);
});

test("the committed checklist is current", () => {
  const text = fs.readFileSync(checklistPath, "utf8");
  assert.equal(renderChecklist(register, parseChecklist(text)), text,
    "run node scripts/acceptance/generate.mjs");
});

test("each item appears once per channel, with its ID and a checkbox", () => {
  const entries = parseChecklist(renderChecklist(register));
  for (const item of completed) {
    for (const channel of requiredChannels(item.canonical_id))
      assert.ok(entries.has(`${item.canonical_id} ${channel}`), `${item.canonical_id} ${channel}`);
  }
  // Backend-only items get no phone step.
  for (const id of Object.keys(RECEIPT)) if (!PHONE[id]) assert.ok(!entries.has(`${id} phone`), id);
  for (const d of DIAGNOSTICS) assert.ok(entries.has(`${d.id} diagnostic`), d.id);
  assert.ok(entries.has("ST-113 diagnostic") && entries.has("ST-114 diagnostic"));
});

test("pass 1 holds exactly the data-integrity items, in station order, before everything else", () => {
  const text = renderChecklist(register);
  const pass1 = text.slice(text.indexOf("## Pass 1"), text.indexOf("## Pass 2"));
  const rest = text.slice(text.indexOf("## Pass 2"));
  const integrity = Object.keys(PHONE).filter((id) => PHONE[id].integrity);
  assert.ok(integrity.length >= 30);
  for (const id of integrity) {
    assert.ok(pass1.includes(`**${id}** \`phone\``), `${id} missing from pass 1`);
    assert.ok(!rest.includes(`**${id}** \`phone\``), `${id} repeated after pass 1`);
  }
  for (const id of Object.keys(PHONE).filter((id) => !PHONE[id].integrity))
    assert.ok(!pass1.includes(`**${id}** \`phone\``), `${id} is not integrity but is in pass 1`);
  // Station order inside pass 1: the workout comes before planning and accounts.
  assert.ok(pass1.indexOf("**SS-WARMUP**") < pass1.indexOf("**SS-FINISH-DRAFT**"));
  assert.ok(pass1.indexOf("**SS-FINISH-DRAFT**") < pass1.indexOf("**PL-COPY-FIELDS**"));
  assert.ok(pass1.indexOf("**PL-COPY-FIELDS**") < pass1.indexOf("**PLATFORM-CACHE-CLAIM**"));
});

test("phone entries carry steps, an expected result and the register text", () => {
  const text = renderChecklist(register);
  const block = text.slice(text.indexOf("**SS-WARMUP**"), text.indexOf("- Result:", text.indexOf("**SS-WARMUP**")));
  assert.match(block, /- Do: On Back Squat, tap Already warm\./);
  assert.match(block, /- Expect: Warmups stay skipped/);
  assert.match(block, /- Register: Choice survives two working logs/);
});

test("regenerating keeps ticks and Result notes", () => {
  const first = renderChecklist(register);
  const filled = first
    .replace("- [ ] **SS-WARMUP** `phone`", "- [x] **SS-WARMUP** `phone`")
    .replace(/(\*\*SS-TIMED\*\* `phone`[\s\S]*?- Result:)/, "$1 fail showed x0 after the fix");
  const again = renderChecklist(register, parseChecklist(filled));
  assert.equal(again, filled);
  const entries = parseChecklist(again);
  assert.equal(outcome(entries.get("SS-WARMUP phone")), "passed");
  assert.equal(outcome(entries.get("SS-TIMED phone")), "failed");
  assert.equal(outcome(entries.get("SS-INTEGRITY phone")), null);
});

test("outcome reads fail and n/a whatever the box says", () => {
  assert.equal(outcome({ checked: true, result: "FAIL: lost the set" }), "failed");
  assert.equal(outcome({ checked: false, result: "n/a no second device" }), "not_applicable");
  assert.equal(outcome({ checked: true, result: "fine, slow on 3G" }), "passed");
  assert.equal(outcome({ checked: false, result: "failing to see why" }), null);
});
