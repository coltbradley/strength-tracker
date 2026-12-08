// ST-183 (audit D-10): open coach proposals are capped per athlete in the
// database (cap_open_proposals, 20261208080000), so every writer is bound. The
// count, what it ignores (confirmed, dismissed, stale season drafts) and the
// refusal itself are proven against Postgres in scripts/validate-db.mjs. Here:
// each tool turns that refusal into a clear tool error carrying the database's
// words, still answers an exact repeat at the cap without writing, and does
// not pass any other insert failure through as if it were the cap.
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import type { FakeError } from "../lib/testing.ts";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerProposeInjuryEpisode } from "./propose_injury_episode.ts";
import { registerProposeSeason, registerRecordDisruption } from "./seasons.ts";

const EPHEMERAL = { requestId: "t", ephemeral: true };
const HINT = "Nothing was written. Ask them to confirm or dismiss the waiting ones in the app, then propose again.";
const capError = (n: number, what: string): FakeError => ({
  code: "54000",
  message: `the athlete already has ${n} ${what} waiting, the most allowed at once`,
  hint: HINT,
});

/** Make the INSERT on `table` fail with `error`; every read keeps its fixture. */
function failInsert(t: { db: unknown }, table: string, error: FakeError) {
  const client = (t.db as { client: { from: (name: string) => Record<string, unknown> } }).client;
  const from = client.from.bind(client);
  client.from = (name: string) => {
    const q = from(name);
    if (name !== table) return q;
    const insert = (q.insert as (row: unknown) => unknown).bind(q);
    q.insert = (row: unknown) => {
      insert(row); // still recorded
      return { select: () => Promise.resolve({ data: null, error }) };
    };
    return q;
  };
}

const quietly = async <T>(fn: () => Promise<T>): Promise<T> => {
  const log = console.log, error = console.error;
  console.log = console.error = () => {};
  try {
    return await fn();
  } finally {
    console.log = log;
    console.error = error;
  }
};

const SEASON = {
  objective: "Spring half marathon",
  lead: "endurance",
  phases: [{ name: "Base", kind: "base", modality: "running", starts_on: "2027-01-04", ends_on: "2027-02-28" }],
};

Deno.test("ST-183: propose_season at the cap says how many are waiting and what to do", async () => {
  const t = toolHarness(
    registerProposeSeason,
    "propose_season",
    { exercises: [], training_plans: [], season_proposals: [] },
    TEST_USER,
    EPHEMERAL,
  );
  failInsert(t, "season_proposals", capError(5, "season drafts"));
  const res = await t.run(SEASON);
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This season draft was refused");
  assertStringIncludes(res.content[0].text, "already has 5 season drafts waiting");
  assertStringIncludes(res.content[0].text, HINT);
  assertEquals(t.calls.filter((c) => c.table === "season_proposals" && c.insert).length, 1, "one attempt");
});

Deno.test("ST-183: propose_season answers an exact repeat at the cap without writing", async () => {
  const first = toolHarness(registerProposeSeason, "propose_season", {
    exercises: [],
    training_plans: [],
    season_proposals: [],
  });
  await first.run(SEASON);
  const written = first.calls.find((c) => c.table === "season_proposals" && c.insert)!.insert as Record<string, unknown>;
  const again = toolHarness(registerProposeSeason, "propose_season", {
    exercises: [],
    training_plans: [],
    season_proposals: [JSON.parse(JSON.stringify({ ...written, id: "existing" }))],
  });
  failInsert(again, "season_proposals", capError(5, "season drafts"));
  const body = payload(await again.run(SEASON));
  assertEquals([body.metadata.already_proposed, body.data.proposal.proposal_id], [true, "existing"]);
  assertEquals(again.calls.some((c) => c.insert), false);
});

Deno.test("ST-183: propose_injury_episode at the cap says how many are waiting and what to do", async () => {
  const t = toolHarness(
    registerProposeInjuryEpisode,
    "propose_injury_episode",
    { symptom_episodes: [] },
    TEST_USER,
    EPHEMERAL,
  );
  failInsert(t, "symptom_episodes", capError(10, "injury proposals"));
  const res = await t.run({ region: "Knee", side: "left", onset: "2026-11-20", status: "active" });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This injury proposal was refused");
  assertStringIncludes(res.content[0].text, "already has 10 injury proposals waiting");
  assertStringIncludes(res.content[0].text, HINT);
});

Deno.test("ST-183: record_disruption at the cap says how many are waiting and what to do", async () => {
  const t = toolHarness(
    registerRecordDisruption,
    "record_disruption",
    { disruptions: [] },
    TEST_USER,
    EPHEMERAL,
  );
  failInsert(t, "disruptions", capError(10, "disruption proposals"));
  const res = await t.run({ kind: "illness", starts_on: "2026-11-20", ends_on: "2026-11-27" });
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "This disruption was refused");
  assertStringIncludes(res.content[0].text, "already has 10 disruption proposals waiting");
});

Deno.test("ST-183: any other insert failure stays an unexpected error, not a refusal", async () => {
  const t = toolHarness(registerRecordDisruption, "record_disruption", { disruptions: [] });
  failInsert(t, "disruptions", { code: "23514", message: "new row violates check constraint \"x\"" });
  const res = await quietly(() => t.run({ kind: "illness", starts_on: "2026-11-20" }));
  assertEquals(res.isError, true);
  assertStringIncludes(res.content[0].text, "Unexpected server error");
});
