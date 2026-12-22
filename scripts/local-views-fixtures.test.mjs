// Is native/fixtures/local-views.json still what the real views answer? The
// local views in native/StrengthStore are held to that file (ST-167), so a
// migration that changes one of the views fails here until it is recorded
// again, and then fails the Swift tests until the local view follows.
//
//   npm --prefix scripts ci && node --test scripts/local-views-fixtures.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { root } from "./lib/pglite-chain.mjs";
import { recordLocalViews, PORTED } from "./lib/local-views-fixtures.mjs";

const kept = JSON.parse(await readFile(join(root, "native", "fixtures", "local-views.json"), "utf8"));
const answers = kept.scenarios.flatMap((s) => s.answers);

test("native/fixtures/local-views.json is what the views answer today", async () => {
  // Nothing is blanked before comparing: the recorder sets the clock.
  assert.deepEqual(kept, await recordLocalViews(),
    "stale: run node scripts/build-local-views-fixtures.mjs and commit it, then run the native/StrengthStore tests");
});

test("every ported view has rows, and rows that differ between moments or accounts", () => {
  for (const view of PORTED) {
    const seen = new Set(answers.map((a) => JSON.stringify(a.views[view])));
    assert.ok(answers.some((a) => a.views[view].length > 0), `${view} has no row`);
    assert.ok(seen.size > 1, `${view} always answers the same`);
  }
});

test("the account's midnight changes an answer, at each zone recorded", () => {
  for (const [zone, before, after] of [
    ["America/Denver, winter", "2026-12-08T06:59:59Z", "2026-12-08T07:00:00Z"],
    ["America/Denver, after the clocks changed", "2027-03-15T05:59:59Z", "2027-03-15T06:00:00Z"],
    ["Asia/Tokyo", "2026-12-07T14:59:59Z", "2026-12-07T15:00:00Z"],
    ["Europe/Oslo", "2026-12-08T22:59:59Z", "2026-12-08T23:00:00Z"],
  ]) {
    const changed = kept.scenarios.filter((s) => {
      const at = (t) => JSON.stringify(s.answers.find((a) => a.at === t)?.views);
      return at(before) !== at(after);
    });
    assert.equal(changed.length, 1, `${zone}: only the account that lives there turns its day`);
  }
});

// The case that kept three views off the device until the pull sent hidden
// copies: what the athlete said, or raced, on a copy that no longer counts. If
// the recording loses it, the local views could drop the note unnoticed.
test("a note, a proposal and a race are followed from a hidden copy to the run that counts", () => {
  const { pages, answers: [first] } = kept.scenarios[0];
  const rows = pages.flatMap((p) => JSON.parse(p.page).changes).filter((c) => c.r);
  const row = (t, id) => rows.find((c) => c.t === t && c.k === id).r;
  const linked = (from, to) => from !== to && row("activities", from).duplicate_of === to && row("activities", to).duplicate_of === null;
  const { v_activity_annotations: notes, v_activity_annotation_proposals: proposals, v_race_debriefs: debriefs } = first.views;
  assert.ok(notes.some((n) => linked(row("activity_annotations", n.annotation_id).activity_id, n.activity_id)));
  assert.ok(proposals.some((p) => linked(p.activity_id, p.canonical_activity_id)));
  assert.ok(debriefs.some((d) => d.activity_id && linked(row("events", d.event_id).activity_id, d.activity_id)));
});
