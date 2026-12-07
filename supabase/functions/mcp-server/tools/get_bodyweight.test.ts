//   deno test --allow-env --allow-net tools/get_bodyweight.test.ts
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerGetBodyweight } from "./get_bodyweight.ts";

// Every origin eligible unless a test says otherwise (the policy is SQL's).
const eligible = (yes: (origin: string) => boolean = () => true) => ({
  rpc: {
    origin_model_eligible: (a: unknown) => ({ data: yes((a as { p_origin: string }).p_origin) }),
  },
});

const h = (fixtures: Record<string, unknown[]> = {}) =>
  toolHarness(
    registerGetBodyweight,
    "get_bodyweight",
    fixtures,
    undefined,
    undefined,
    eligible(),
  );

const iso = (daysAgo: number) =>
  new Date(Date.now() - daysAgo * 86_400_000).toISOString();

Deno.test(
  "reads v_bodyweight scoped by owner, newest first, 90-day default",
  async () => {
    const t = h();
    await t.run({});
    assertEquals(t.calls[0].table, "v_bodyweight");
    assertEquals(t.calls[0].filters[0], `eq:user_id=${TEST_USER}`);
    const gte = t.calls[0].filters.find((f) =>
      f.startsWith("gte:measured_at="),
    )!;
    const expected = new Date(Date.now() - 90 * 86_400_000)
      .toISOString()
      .slice(0, 10);
    assertEquals(
      gte.slice("gte:measured_at=".length, "gte:measured_at=".length + 10),
      expected,
    );
    assertEquals(t.calls[0].order[0], {
      column: "measured_at",
      ascending: false,
    });
  },
);

Deno.test(
  "filters on measured_at when from/to are given, no 90-day gte",
  async () => {
    const t = h();
    await t.run({ from: "2026-09-01", to: "2026-09-10" });
    // UTC deployment default: the local day starts at UTC midnight, and `to`
    // is exclusive at the START of the next day so the whole `to` day counts.
    assertEquals(
      t.calls[0].filters.includes("gte:measured_at=2026-09-01T00:00:00.000Z"),
      true,
    );
    assertEquals(
      t.calls[0].filters.includes("lt:measured_at=2026-09-11T00:00:00.000Z"),
      true,
    );
  },
);

Deno.test("from after to is a ToolError", async () => {
  const result = await h().run({ from: "2026-09-10", to: "2026-09-01" });
  assertEquals(result.isError, true);
});

Deno.test("computes 7d and 28d means, each with its own count", async () => {
  const t = h({
    v_bodyweight: [
      { measured_at: iso(1), weight_kg: 82.0, source: "log", source_id: "a", origin: "manual" },
      { measured_at: iso(3), weight_kg: 82.5, source: "log", source_id: "b", origin: "manual" },
      {
        measured_at: iso(20),
        weight_kg: 84.0,
        source: "session",
        source_id: "c",
        origin: "manual",
      },
    ],
  });
  const body = payload(await t.run({}));
  assertEquals(body.data.latest_kg, 82.0);
  assertEquals(body.data.mean_7d, { mean_kg: 82.25, n: 2 });
  assertEquals(body.data.mean_28d, { mean_kg: 82.83, n: 3 });
});

Deno.test("no points means null means, not a divide-by-zero", async () => {
  const t = h({ v_bodyweight: [] });
  const body = payload(await t.run({}));
  assertEquals(body.data.latest_kg, null);
  assertEquals(body.data.mean_7d, { mean_kg: null, n: 0 });
});

Deno.test("the description explains where the points come from", () => {
  const d = h().meta.description.toLowerCase();
  assertStringIncludes(d, "weigh-in log");
  assertStringIncludes(d, "finish");
});

Deno.test("is read-only", () => {
  assertEquals(h().meta.readOnly, true);
});

Deno.test("MCP-12: from/to bound by the lifter's LOCAL day, so the whole `to` day is included", async () => {
  const t = toolHarness(
    registerGetBodyweight,
    "get_bodyweight",
    {},
    "00000000-0000-4000-8000-0000000000b1",
    undefined,
    { rpc: { app_tz: () => ({ data: "America/Los_Angeles" }) } },
  );
  await t.run({ from: "2026-10-01", to: "2026-10-01" });
  // PDT is UTC-7: Oct 1 local runs 07:00Z to 07:00Z the next day.
  assertEquals(
    t.calls[0].filters.includes("gte:measured_at=2026-10-01T07:00:00.000Z"),
    true,
  );
  assertEquals(
    t.calls[0].filters.includes("lt:measured_at=2026-10-02T07:00:00.000Z"),
    true,
  );
});

Deno.test("MCP-12: an impossible calendar date is a ToolError naming the parameter", async () => {
  const result = await h().run({ from: "2026-02-30" });
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0].text, "from");
  assertStringIncludes(result.content[0].text, "calendar date");
});

Deno.test("MCP-12: rolling means are anchored at the END of a requested window, not at now", async () => {
  const t = h({
    v_bodyweight: [
      // Inside the 7 days before 2026-09-10, long before today.
      { measured_at: "2026-09-09T12:00:00Z", weight_kg: 80, source: "log", source_id: "a", origin: "manual" },
      { measured_at: "2026-09-05T12:00:00Z", weight_kg: 82, source: "log", source_id: "b", origin: "manual" },
    ],
  });
  const body = payload(await t.run({ from: "2026-09-01", to: "2026-09-10" }));
  assertEquals(body.data.mean_7d, { mean_kg: 81, n: 2 });
});

Deno.test("E-B: a scale reading whose origin is not cleared is withheld and counted, and the means skip it", async () => {
  const t = toolHarness(
    registerGetBodyweight,
    "get_bodyweight",
    {
      v_bodyweight: [
        { measured_at: iso(1), weight_kg: 71.4, source: "log", source_id: "s", origin: "garmin_api", source_device: "INDEX_SCALE" },
        { measured_at: iso(2), weight_kg: 72.0, source: "log", source_id: "m", origin: "manual", source_device: null },
      ],
    },
    undefined,
    undefined,
    eligible((o) => o === "manual"),
  );
  const body = payload(await t.run({}));
  assertEquals(body.data.points.map((p: { source_id: string }) => p.source_id), ["m"]);
  assertEquals(body.data.mean_7d, { mean_kg: 72, n: 1 });
  assertEquals(body.metadata.withheld, 1);
  assertStringIncludes(body.metadata.note, "withheld");
  // Asked about the caller, never anyone else.
  assertEquals(t.rpcCalls.every((c) => (c.args as { p_user: string }).p_user === TEST_USER), true);
});

Deno.test("E-B: an unanswered policy question withholds rather than shows", async () => {
  const t = toolHarness(
    registerGetBodyweight,
    "get_bodyweight",
    { v_bodyweight: [{ measured_at: iso(1), weight_kg: 70, source: "log", source_id: "a", origin: "garmin_api" }] },
  );
  const body = payload(await t.run({}));
  assertEquals(body.data.points, []);
  assertEquals(body.metadata.withheld, 1);
});

Deno.test("each shown point carries its origin's attribution", async () => {
  const t = h({
    v_bodyweight: [
      { measured_at: iso(1), weight_kg: 71.0, source: "log", source_id: "a", origin: "garmin_api", source_device: "INDEX_SCALE" },
    ],
    data_origin_policy: [{ origin: "garmin_api", attribution: "Garmin" }],
  });
  const body = payload(await t.run({}));
  assertEquals(body.data.points[0].attribution, "Garmin");
  assertEquals(body.data.points[0].origin, "garmin_api", "raw origin kept alongside");
});
