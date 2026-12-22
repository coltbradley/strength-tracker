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

// Why three views the contract marks for a local port have none: each follows
// `duplicate_of` through a row the pull filters out. If this fails because the
// device can now follow it, they can be ported.
test("a device cannot follow an annotation or a race to the activity that counts", () => {
  const { pages, answers: [first] } = kept.scenarios[0];
  const rows = pages.flatMap((p) => JSON.parse(p.page).changes).filter((c) => c.r);
  const activities = new Set(rows.filter((c) => c.t === "activities").map((c) => c.k));
  const row = (t, id) => rows.find((c) => c.t === t && c.k === id).r;
  const [note] = first.views.v_activity_annotations, [proposal] = first.views.v_activity_annotation_proposals, [debrief] = first.views.v_race_debriefs;
  assert.ok(activities.has(note.activity_id) && activities.has(proposal.canonical_activity_id) && activities.has(debrief.activity_id));
  assert.ok(!activities.has(row("activity_annotations", note.annotation_id).activity_id));
  assert.ok(!activities.has(proposal.activity_id));
  assert.ok(!activities.has(row("events", debrief.event_id).activity_id));
});
