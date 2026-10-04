//   deno test --allow-env --allow-net tools/coach_observations.test.ts
import {
  assertEquals,
  assertRejects,
  assertStringIncludes,
  assertThrows,
} from "jsr:@std/assert@^1";
import { ToolError } from "../lib/errors.ts";
import { assertEvidenceWithinRequestLimit } from "../lib/writeValidation.ts";
import { payload, TEST_USER, toolHarness, type HarnessOptions } from "../lib/testing.ts";
import {
  assertResolveShape,
  registerCoachObservations,
} from "./coach_observations.ts";

const h = (name: string, fixtures = {}, opts: HarnessOptions = {}) =>
  toolHarness(registerCoachObservations, name, fixtures, TEST_USER, undefined, opts);

// --- assertResolveShape (pure) -----------------------------------------------

Deno.test("superseded without superseded_by is refused", () => {
  const err = assertThrows(
    () => assertResolveShape("superseded", undefined),
    ToolError,
  );
  assertEquals(err.message.includes("superseded_by"), true);
});

Deno.test("resolved with a superseded_by is refused", () => {
  const err = assertThrows(
    () =>
      assertResolveShape("resolved", "11111111-1111-4111-8111-111111111111"),
    ToolError,
  );
  assertEquals(err.message.includes("only meaningful"), true);
});

Deno.test(
  "superseded with superseded_by, and resolved with none, both pass",
  () => {
    assertResolveShape("superseded", "11111111-1111-4111-8111-111111111111");
    assertResolveShape("resolved", undefined);
  },
);

// --- record_observation -------------------------------------------------------

Deno.test(
  "inserts stamped with the owner, status open, evidence defaulted to {}",
  async () => {
    const t = h("record_observation", {
      coach_observations: [
        {
          id: "aaaaaaaa-0000-4000-8000-000000000001",
          topic: "bodyweight",
          observation: "Down 1.8 kg over 28 days",
          check_back_on: "2026-10-01",
          created_at: "2026-09-16T00:00:00Z",
        },
      ],
    });
    await t.run({
      topic: "bodyweight",
      observation: "Down 1.8 kg over 28 days",
      check_back_on: "2026-10-01",
    });
    const insert = t.calls[0].insert as Record<string, unknown>;
    assertEquals(insert.user_id, TEST_USER);
    assertEquals(insert.status, "open");
    assertEquals(insert.evidence, {});
    assertEquals(insert.recommendation, null);
  },
);

Deno.test("passes evidence through untouched when given", async () => {
  const t = h("record_observation", { coach_observations: [{ id: "x" }] });
  await t.run({
    topic: "lift",
    observation: "e1RM jumped 22% in one session",
    evidence: { bw_28d_slope_kg_per_week: -0.45 },
  });
  const insert = t.calls[0].insert as Record<string, unknown>;
  assertEquals(insert.evidence, { bw_28d_slope_kg_per_week: -0.45 });
});

Deno.test("BE-023: observation write trims text and rejects blank or oversized text before DB", async () => {
  for (const observation of ["   ", "x".repeat(501)]) {
    const t = h("record_observation");
    await assertRejects(() => t.run({ topic: "lift", observation }));
    assertEquals(t.calls.length, 0);
  }
  const accepted = h("record_observation", { coach_observations: [{ id: "x" }] });
  await accepted.run({ topic: "lift", observation: "  Squat feels stronger.  " });
  assertEquals((accepted.calls[0]!.insert as Record<string, unknown>).observation, "Squat feels stronger.");
});

Deno.test("BE-023: observation dates use real calendar validation before DB", async () => {
  const t = h("record_observation");
  const result = await t.run({
    topic: "lift",
    observation: "Squat feels stronger.",
    check_back_on: "2026-02-30",
  });
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0]!.text, "check_back_on");
  assertEquals(t.calls.length, 0);
});

Deno.test("BE-023: evidence byte checks use UTF-8 and a caller-supplied existing request ceiling", () => {
  assertThrows(
    () => assertEvidenceWithinRequestLimit({ note: "é" }, 10),
    ToolError,
    "bytes",
  );
});

Deno.test("record_observation is not read-only", () => {
  assertEquals(h("record_observation").meta.readOnly, false);
});

// --- resolve_observation -------------------------------------------------------

Deno.test("resolves through the atomic owner-scoped RPC", async () => {
  const id = "aaaaaaaa-0000-4000-8000-000000000001";
  const t = h("resolve_observation", {}, {
    rpc: {
      resolve_coach_observation: (args) => ({
        data: {
          id,
          user_id: TEST_USER,
          status: "resolved",
          outcome: "Fueling was intentional; bodyweight stable since",
          superseded_by: null,
          observation: "Bodyweight was down",
          recommendation: "Ask first",
          evidence: { bw_slope: -0.45 },
          resolved_at: "2026-10-04T12:00:00Z",
        },
      }),
    },
  });
  const result = payload(await t.run({
    id,
    status: "resolved",
    outcome: "Fueling was intentional; bodyweight stable since",
  }));
  assertEquals(t.calls.length, 0, "resolution is not a read-then-update pair");
  assertEquals(t.rpcCalls, [{
    name: "resolve_coach_observation",
    args: {
      p_user_id: TEST_USER,
      p_id: id,
      p_status: "resolved",
      p_outcome: "Fueling was intentional; bodyweight stable since",
      p_superseded_by: null,
    },
  }]);
  assertEquals(result.data.observation.observation, "Bodyweight was down");
  assertEquals(result.data.observation.evidence, { bw_slope: -0.45 });
});

Deno.test(
  "unknown or foreign source is a ToolError naming get_observations",
  async () => {
    const t = h("resolve_observation", {}, {
      rpc: {
        resolve_coach_observation: () => ({
          error: { code: "P0002", message: "observation not found" },
        }),
      },
    });
    const result = await t.run({
      id: "aaaaaaaa-0000-4000-8000-000000000099",
      status: "resolved",
    });
    assertEquals(result.isError, true);
    assertStringIncludes(result.content[0].text, "get_observations");
  },
);

Deno.test(
  "superseded without superseded_by is refused before any write",
  async () => {
    const t = h("resolve_observation");
    const result = await t.run({
      id: "aaaaaaaa-0000-4000-8000-000000000001",
      status: "superseded",
    });
    assertEquals(result.isError, true);
    assertEquals(
      t.calls.length,
      0,
      "nothing was called before validation failed",
    );
    assertEquals(t.rpcCalls.length, 0);
  },
);

Deno.test("terminal-state and invalid-link refusals are surfaced to the coach", async () => {
  const t = h("resolve_observation", {}, {
    rpc: {
      resolve_coach_observation: () => ({
        error: { code: "22023", message: "observation is already terminal" },
      }),
    },
  });
  const result = await t.run({
    id: "aaaaaaaa-0000-4000-8000-000000000001",
    status: "resolved",
    outcome: "changed result",
  });
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0].text, "terminal");
});

Deno.test("concurrent inverse requests delegate validation to separate atomic RPC calls", async () => {
  const first = "aaaaaaaa-0000-4000-8000-000000000001";
  const second = "aaaaaaaa-0000-4000-8000-000000000002";
  const requests: Record<string, unknown>[] = [];
  const options: HarnessOptions = {
    rpc: {
      resolve_coach_observation: (args) => {
        requests.push(args as Record<string, unknown>);
        return requests.length === 1
          ? { data: { id: first, status: "superseded", superseded_by: second } }
          : { error: { code: "22023", message: "Superseding this observation would create a cycle." } };
      },
    },
  };
  const a = h("resolve_observation", {}, options);
  const b = h("resolve_observation", {}, options);
  const results = await Promise.all([
    a.run({ id: first, status: "superseded", superseded_by: second }),
    b.run({ id: second, status: "superseded", superseded_by: first }),
  ]);
  assertEquals(requests.length, 2);
  assertEquals(requests.map((call) => call.p_user_id), [TEST_USER, TEST_USER]);
  assertEquals(results.filter((result) => result.isError).length, 1);
  assertEquals(a.calls.length + b.calls.length, 0, "callers do not run preflight reads");
});

// --- get_observations -----------------------------------------------------------

Deno.test(
  "reads coach_observations scoped by owner, newest first",
  async () => {
    const t = h("get_observations", {
      coach_observations: [{ id: "1", topic: "lift", status: "open" }],
    });
    await t.run({});
    assertEquals(t.calls[0].table, "coach_observations");
    assertEquals(t.calls[0].filters[0], `eq:user_id=${TEST_USER}`);
    assertEquals(t.calls[0].order[0], {
      column: "created_at",
      ascending: false,
    });
  },
);

Deno.test("filters by status when given", async () => {
  const t = h("get_observations", { coach_observations: [] });
  await t.run({ status: "open" });
  assertEquals(t.calls[0].filters.includes("eq:status=open"), true);
});

Deno.test("no status filter when omitted", async () => {
  const t = h("get_observations", { coach_observations: [] });
  await t.run({});
  assertEquals(
    t.calls[0].filters.some((f) => f.startsWith("eq:status=")),
    false,
  );
});

Deno.test("get_observations is read-only", () => {
  assertEquals(h("get_observations").meta.readOnly, true);
});
