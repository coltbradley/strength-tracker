import {
  assertEquals,
  assertStringIncludes,
  assertThrows,
} from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { ToolError } from "../lib/errors.ts";
import {
  assertProposalDates,
  registerProposeInjuryEpisode,
} from "./propose_injury_episode.ts";

const NAME = "propose_injury_episode";
const EPHEMERAL = { requestId: "t", ephemeral: true };

Deno.test(
  "writes an UNCONFIRMED coach proposal stamped with the token's owner",
  async () => {
    const t = toolHarness(
      registerProposeInjuryEpisode,
      NAME,
      { symptom_episodes: [] },
      TEST_USER,
      EPHEMERAL,
    );
    const body = payload(
      await t.run({
        region: "  Knee ",
        side: "left",
        onset: "2026-11-20",
        status: "active",
        note: "patellar tendon, stairs",
      }),
    );
    // The existence read is owner-scoped and ignores dismissed proposals.
    assertEquals(t.calls[0].table, "symptom_episodes");
    assertEquals(t.calls[0].filters, [
      `eq:user_id=${TEST_USER}`,
      "is:dismissed_at=null",
    ]);
    const insert = t.calls[1].insert as Record<string, unknown>;
    assertEquals(t.calls[1].table, "symptom_episodes");
    assertEquals(insert.user_id, TEST_USER);
    assertEquals(insert.proposed_by, "coach");
    assertEquals(insert.confirmed_at, null);
    assertEquals(insert.body_region, "Knee");
    assertEquals(insert.side, "left");
    assertEquals(insert.opened_on, "2026-11-20");
    assertEquals(insert.closed_on, null);
    assertEquals(typeof insert.id, "string");
    assertEquals(body.data.proposal.status, "proposed_unconfirmed");
    assertStringIncludes(body.metadata.note, "NOT confirmed");
  },
);

Deno.test("a backdated resolved history lands closed on resolved_on", async () => {
  const t = toolHarness(registerProposeInjuryEpisode, NAME, {
    symptom_episodes: [],
  });
  await t.run({
    region: "Shin",
    side: "left",
    onset: "2019-06-01",
    status: "resolved",
    resolved_on: "2019-12-01",
    note: "posterior tibial tendon; approximate dates",
  });
  const insert = t.calls[1].insert as Record<string, unknown>;
  assertEquals(insert.opened_on, "2019-06-01");
  assertEquals(insert.closed_on, "2019-12-01");
  assertEquals(insert.side, "left");
});

Deno.test("side defaults to n/a", async () => {
  const t = toolHarness(registerProposeInjuryEpisode, NAME, {
    symptom_episodes: [],
  });
  await t.run({ region: "Lower back", onset: "2026-10-01", status: "active" });
  assertEquals((t.calls[1].insert as Record<string, unknown>).side, "n/a");
});

Deno.test(
  "the same pending proposal twice writes nothing and returns the first",
  async () => {
    const t = toolHarness(registerProposeInjuryEpisode, NAME, {
      symptom_episodes: [
        {
          id: "ep-pending",
          body_region: "knee",
          side: "left",
          opened_on: "2026-11-20",
          closed_on: null,
          confirmed_at: null,
          note: null,
        },
        {
          id: "ep-confirmed",
          body_region: "Knee",
          side: "left",
          opened_on: "2025-01-10",
          closed_on: "2025-03-01",
          confirmed_at: "2025-01-10T00:00:00Z",
          note: null,
        },
      ],
    });
    const body = payload(
      await t.run({
        region: "Knee",
        side: "left",
        onset: "2026-11-20",
        status: "active",
      }),
    );
    assertEquals(t.calls.length, 1, "no insert");
    assertEquals(body.metadata.already_proposed, true);
    assertEquals(body.data.proposal.episode_id, "ep-pending");
    assertEquals(
      body.metadata.similar_existing.map((e: { episode_id: string }) =>
        e.episode_id
      ),
      ["ep-confirmed"],
      "a confirmed episode at the same spot is surfaced, not overwritten",
    );
  },
);

Deno.test("refuses bad dates before touching the database", async () => {
  const t = toolHarness(registerProposeInjuryEpisode, NAME);
  const cases = [
    { onset: "2999-01-01", status: "active" },
    { onset: "2026-02-30", status: "active" },
    { onset: "2021-03-01", status: "resolved" },
    { onset: "2021-03-01", status: "active", resolved_on: "2021-09-01" },
    { onset: "2021-03-01", status: "resolved", resolved_on: "2020-01-01" },
  ];
  for (const c of cases) {
    const r = await t.run({ region: "Ankle", ...c });
    assertEquals(r.isError, true, JSON.stringify(c));
  }
  assertEquals(t.calls.length, 0);
});

Deno.test("assertProposalDates: future resolved_on is refused", () => {
  assertThrows(
    () =>
      assertProposalDates("resolved", "2026-01-01", "2026-12-31", "2026-12-06"),
    ToolError,
  );
  assertProposalDates("resolved", "2026-01-01", "2026-12-06", "2026-12-06");
  assertProposalDates("active", "2026-12-06", undefined, "2026-12-06");
});

Deno.test("is a write, not destructive, and says it is a proposal", () => {
  const t = toolHarness(registerProposeInjuryEpisode, NAME);
  assertEquals(t.meta.readOnly, false);
  const d = t.meta.description.toLowerCase();
  assertStringIncludes(d, "proposal");
  assertStringIncludes(d, "confirms");
  assertStringIncludes(d, "never infer or predict");
  assertStringIncludes(d, "knee, ankle");
});
