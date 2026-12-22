// How check-selects reads the columns the native readers ask for. What it
// cannot read has no columns, and check-selects fails on that.
import assert from "node:assert/strict";
import { test } from "node:test";
import { swiftConstants, swiftPairs } from "./lib/swift-selects.mjs";

const user = 'get("v_days", [("select", Self.dayColumns)])\nget("v_days", [\n  ("select", Self.dayColumns), ("id", ids),\n])';
const columns = (...sources) => swiftPairs(sources[0], swiftConstants(sources)).found.map((p) => p.columns);

test("a constant is read from the reader that defines it, at every use", () => {
  assert.deepEqual(columns(user, '    static let dayColumns = "id,label"\n'), ["id,label", "id,label"]);
  assert.deepEqual(columns(`${user}\nstatic let dayColumns = "id,label"`), ["id,label", "id,label"]);
});

test("a name nobody defines has no columns", () => {
  assert.deepEqual(columns(user, 'static let dayColumnsToo = "id"'), ["", ""]);
});

test("a name defined twice has no columns, even in the file that uses it, even if both agree", () => {
  const one = 'static let dayColumns = "id"';
  assert.deepEqual(columns(user, one, one), ["", ""]);
  assert.deepEqual(columns(`${user}\n${one}`, one), ["", ""]);
  assert.deepEqual(columns(user, one, one, one), ["", ""]);
  assert.deepEqual(columns(user, one, "static var dayColumns: String { other }"), ["", ""]);
});

test("a constant that is not one plain string has no columns", () => {
  assert.deepEqual(columns(user, 'static let dayColumns = "id" + more'), ["", ""]);
  assert.deepEqual(columns(user, "static let dayColumns = more"), ["", ""]);
});

test("a select in a form this does not know is still counted", () => {
  const { found, selects } = swiftPairs('get("v_days", [("select", columns)])\nget("v_days", [("select", "id")])', new Map());
  assert.equal(found.length, 1);
  assert.equal(selects, 2);
});
