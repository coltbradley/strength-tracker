//   deno test --allow-env --allow-net tools/get_trends.test.ts
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetTrends } from "./get_trends.ts";

const h = (fixtures = {}) =>
  toolHarness(registerGetTrends, "get_trends", fixtures);

const ROW = {
  user_id: TEST_USER,
  bw_latest_kg: 82.0,
  bw_latest_at: "2026-09-15T00:00:00Z",
  bw_7d_mean_kg: 82.25,
  bw_7d_n: 2,
  bw_28d_mean_kg: 82.83,
  bw_28d_n: 3,
  bw_28d_slope_kg_per_week: -0.1,
  energy_14d_mean: 4,
  energy_14d_n: 2,
  lifts: [
    {
      exercise_id: "Barbell_Squat",
      name: "Barbell Squat",
      e1rm_latest_kg: 150,
      e1rm_4w_ago_kg: 140,
      working_sets_this_week: 3,
      working_sets_last_week: 3,
    },
  ],
};

const SQUAT = { id: "Barbell_Squat", name: "Barbell Squat", source: "curated", exercise_owners: [] };

Deno.test("reads v_trend_digest scoped to the owner, one row", async () => {
  const t = h({ v_trend_digest: [ROW] });
  await t.run({});
  assertEquals(t.calls[0].table, "v_trend_digest");
  assertEquals(t.calls[0].filters[0], `eq:user_id=${TEST_USER}`);
  assertEquals(t.calls[0].limit, 1);
});

Deno.test(
  "shapes bodyweight, energy and lifts from the digest row",
  async () => {
    const t = h({ v_trend_digest: [ROW], exercises: [SQUAT] });
    const body = payload(await t.run({}));
    assertEquals(body.data.trends.bodyweight.latest_kg, 82.0);
    assertEquals(body.data.trends.bodyweight.mean_7d, { mean_kg: 82.25, n: 2 });
    assertEquals(body.data.trends.bodyweight.mean_28d, {
      mean_kg: 82.83,
      n: 3,
    });
    assertEquals(body.data.trends.bodyweight.slope_kg_per_week, -0.1);
    assertEquals(body.data.trends.energy, { mean_14d: 4, n_14d: 2 });
    assertEquals(body.data.trends.lifts, ROW.lifts);
  },
);

Deno.test("#98: lifts name only exercises this caller can see, never another account's custom lift", async () => {
  // The caller's top lifts include a set naming another account's private
  // exercise (a row written before ST-137). v_trend_digest joins `exercises`
  // with no visibility check, so the view hands back its name.
  const lift = (exercise_id: string, name: string) => ({ ...ROW.lifts[0], exercise_id, name });
  const t = h({
    v_trend_digest: [{
      ...ROW,
      lifts: [
        lift("Barbell_Squat", "Barbell Squat"),
        lift("My_Lift", "My Lift"),
        lift("Their_Lift", "Their Secret Lift"),
      ],
    }],
    exercises: [
      SQUAT,
      { id: "My_Lift", name: "My Lift", source: "custom", exercise_owners: [{ user_id: TEST_USER }] },
      { id: "Their_Lift", name: "Their Secret Lift", source: "custom", exercise_owners: [{ user_id: "someone-else" }] },
    ],
  });
  const result = await t.run({});
  const body = payload(result);
  assertEquals(
    body.data.trends.lifts.map((l: { exercise_id: string; name: string | null }) => [l.exercise_id, l.name]),
    [["Barbell_Squat", "Barbell Squat"], ["My_Lift", "My Lift"], ["Their_Lift", null]],
  );
  assertEquals(JSON.stringify(result).includes("Their Secret Lift"), false, "the private name is nowhere in the answer");
  const exCall = t.calls.find((c) => c.table === "exercises")!;
  assertStringIncludes(exCall.columns, "exercise_owners(user_id)");
  assertStringIncludes(exCall.columns, "source");
});

Deno.test("no digest row is a null trend, not zeros", async () => {
  const t = h({ v_trend_digest: [] });
  const body = payload(await t.run({}));
  assertEquals(body.data.trends, null);
  assertStringIncludes(body.metadata.note.toLowerCase(), "nothing to trend");
});

Deno.test("the description says every mean carries its own count", () => {
  const d = h().meta.description.toLowerCase();
  assertStringIncludes(d, "own count");
});

Deno.test("is read-only", () => {
  assertEquals(h().meta.readOnly, true);
});
