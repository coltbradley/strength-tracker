import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetGear, registerProposeActivityAnnotation } from "./annotations.ts";

const ACT = "11111111-1111-4111-8111-111111111111";
const CANON = "11111111-1111-4111-8111-222222222222";
const SHOE = "33333333-3333-4333-8333-333333333333";

Deno.test("propose_activity_annotation lands unconfirmed on the canonical activity", async () => {
  const t = toolHarness(registerProposeActivityAnnotation, "propose_activity_annotation", {
    activities: [{ id: ACT, duplicate_of: CANON }],
    v_live_activities: [{ id: CANON }],
    gear: [{ id: SHOE, retired_at: null }],
    v_activity_annotation_proposals: [],
  });
  const body = payload(await t.run({ activity_id: ACT, carbs_g: 90, gear_id: SHOE, hr_source: "chest_strap" }));
  const ins = t.calls.find((c) => c.table === "activity_annotations" && c.insert)!.insert as Record<string, unknown>;
  assertEquals(
    [ins.user_id, ins.activity_id, ins.proposed_by, ins.confirmed_at, ins.carbs_g, ins.sodium_mg, ins.hr_source],
    [TEST_USER, CANON, "coach", null, 90, null, "chest_strap"],
  );
  assertEquals(body.data.proposal.status, "proposed_unconfirmed");
  assertEquals(body.metadata.resolved_from, ACT);
  for (const c of t.calls.filter((c) => !c.insert)) {
    assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true, `${c.table} scoped to the owner`);
  }
});

Deno.test("propose_activity_annotation says something, and only with the athlete's own active gear", async () => {
  const empty = toolHarness(registerProposeActivityAnnotation, "propose_activity_annotation", {});
  assertStringIncludes((await empty.run({ activity_id: ACT })).content[0].text, "Nothing to record");

  const retired = toolHarness(registerProposeActivityAnnotation, "propose_activity_annotation", {
    activities: [{ id: ACT, duplicate_of: null }],
    v_live_activities: [{ id: ACT }],
    gear: [{ id: SHOE, retired_at: "2026-11-01T00:00:00Z" }],
  });
  assertStringIncludes((await retired.run({ activity_id: ACT, gear_id: SHOE })).content[0].text, "retired");

  const missing = toolHarness(registerProposeActivityAnnotation, "propose_activity_annotation", {
    activities: [],
  });
  assertStringIncludes((await missing.run({ activity_id: ACT, note: "felt good" })).content[0].text, "No activity");
});

Deno.test("propose_activity_annotation does not repeat an identical pending proposal", async () => {
  const t = toolHarness(registerProposeActivityAnnotation, "propose_activity_annotation", {
    activities: [{ id: ACT, duplicate_of: null }],
    v_live_activities: [{ id: ACT }],
    v_activity_annotation_proposals: [{
      annotation_id: "p1", carbs_g: 60, sodium_mg: null, fluid_ml: null, gear_id: null, hr_source: null, note: null,
    }],
  });
  const body = payload(await t.run({ activity_id: ACT, carbs_g: 60 }));
  assertEquals(body.metadata.already_proposed, true);
  assertEquals(body.data.proposal.annotation_id, "p1");
  assertEquals(t.calls.some((c) => c.insert), false);
  // Looked up by the canonical activity, so a proposal left on an older copy is found.
  const q = t.calls.find((c) => c.table === "v_activity_annotation_proposals")!;
  assertEquals(q.filters, [`eq:user_id=${TEST_USER}`, `eq:canonical_activity_id=${ACT}`]);
});

Deno.test("get_gear reports mileage, and withholds distance built on an uncleared activity", async () => {
  const t = toolHarness(registerGetGear, "get_gear", {
    v_gear_mileage: [
      { gear_id: SHOE, kind: "shoe", name: "Trail", initial_km: 100, retire_at_km: 600, retired_at: null,
        activities: 2, activities_without_distance: 0, distance_km: 121, retire_due: false, last_used_at: null },
      { gear_id: "g2", kind: "shoe", name: "Road", initial_km: 0, retire_at_km: null, retired_at: null,
        activities: 1, activities_without_distance: 0, distance_km: 10, retire_due: false, last_used_at: null },
    ],
    v_activity_annotations: [
      { activity_id: "a1", gear_id: SHOE }, { activity_id: "a2", gear_id: SHOE }, { activity_id: "a3", gear_id: "g2" },
    ],
    v_activity_model_eligibility: [
      { activity_id: "a1", model_eligible: true }, { activity_id: "a2", model_eligible: true },
      { activity_id: "a3", model_eligible: false },
    ],
  });
  const body = payload(await t.run({}));
  assertEquals(body.data.gear.map((g: { distance_km: number | null }) => g.distance_km), [121, null]);
  assertEquals(body.metadata.withheld_activities, 1);
  assertEquals(t.calls.find((c) => c.table === "v_activity_annotations")!.range, [0, 999], "links read a page at a time");
  const q = t.calls.find((c) => c.table === "v_gear_mileage")!;
  assertEquals(q.filters, [`eq:user_id=${TEST_USER}`, "is:retired_at=null"]);
});

Deno.test("get_gear withholds distance for an uncleared run found on the second page of links", async () => {
  const links = Array.from({ length: 1001 }, (_, i) => ({ activity_id: `a${i}`, gear_id: SHOE }));
  const t = toolHarness(registerGetGear, "get_gear", {
    v_gear_mileage: [
      { gear_id: SHOE, kind: "shoe", name: "Trail", initial_km: 0, retire_at_km: 600, retired_at: null,
        activities: 1001, activities_without_distance: 0, distance_km: 900, retire_due: true, last_used_at: null },
    ],
    v_activity_annotations: links,
    v_activity_model_eligibility: links.map((l, i) => ({ activity_id: l.activity_id, model_eligible: i < 1000 })),
  });
  const body = payload(await t.run({}));
  const pages = t.calls.filter((c) => c.table === "v_activity_annotations").map((c) => c.range);
  assertEquals(pages, [[0, 999], [1000, 1999]], "the second page is read");
  assertEquals([body.data.gear[0].distance_km, body.data.gear[0].retire_due], [null, null]);
  assertEquals(body.metadata.withheld_activities, 1);
});
