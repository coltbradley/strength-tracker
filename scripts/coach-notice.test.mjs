// The coach notice is one answer per account (coach_consent), so both apps must
// ask the same thing: the same words and the same version (ST-172).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");
const plain = (s) => s.replace(/<[^>]+>/g, " ").replace(/’/g, "'").replace(/\s+/g, " ").trim();

const sheet = read("pwa/src/components/CoachConsentSheet.tsx");
const swift = read("native/Packages/Sources/StrengthSync/CoachConsent.swift");
const one = (name) => swift.match(new RegExp(`static let ${name} = "([^"]+)"`))[1];
const list = (name) =>
  [...swift.match(new RegExp(`static let ${name} = \\[([\\s\\S]*?)\\n    \\]`))[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]);

test("the iPhone notice says what the web notice says", () => {
  const web = plain(sheet.match(/<div className="coach-consent">([\s\S]*?)<\/div>/)[1]);
  const phone = plain([one("intro"), ...list("sent"), ...list("rest")].join(" "));
  // The one difference: each app names its own place to change the answer.
  assert.equal(phone.replace("your answer here in Coach.", "your answer in Settings."), web);
  assert.ok(sheet.includes(`title="${one("title")}"`));
  const buttons = [...sheet.matchAll(/<button[\s\S]*?answer\((true|false)\)\}\s*>([^<]+)</g)].map((m) => [m[1], plain(m[2])]);
  assert.deepEqual(buttons, [["true", one("accept")], ["false", one("decline")]]);
});

test("both apps ask about the same version", () => {
  const web = read("pwa/src/lib/coachConsent.ts").match(/COACH_NOTICE_VERSION = (\d+)/)[1];
  assert.equal(swift.match(/static let version = (\d+)/)[1], web);
});
