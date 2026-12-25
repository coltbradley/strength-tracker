// ST-52 P3: a cost label is proposed unconfirmed, once per exercise, from what
// the athlete said; the reads carry only labels in force. The trigger, the cap
// and "never a number" are proven in scripts/validate-db.mjs.
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness } from "../lib/testing.ts";
import { registerProposeCostLabel } from "./cost_labels.ts";
import { registerExerciseNotes } from "./exercise_notes.ts";

const RDL = { id: "RDL", name: "Romanian Deadlift", source: "curated" };
const ASK = { exercise_id: "RDL", eccentric: "high", note: "Hamstrings sore for three days." };
const row = (o = {}) => ({ id: "w", local_cost: null, systemic_cost: null, eccentric_cost: "high", note: "x", ...o });

Deno.test("ST-52 propose_cost_label: lands unconfirmed under the caller, and what was not said stays null", async () => {
  const t = toolHarness(registerProposeCostLabel, "propose_cost_label", { exercises: [RDL], exercise_cost_labels: [] });
  const out = payload(await t.run(ASK));
  assertEquals(out.data.proposal.status, "proposed_unconfirmed");
  const written = t.calls.find((c) => c.insert)!.insert as Record<string, unknown>;
  assertEquals(
    [written.user_id, written.proposed_by, written.confirmed_at, written.local_cost, written.systemic_cost, written.eccentric_cost],
    [TEST_USER, "coach", null, null, null, "high"],
  );
  assertEquals([written.state_version, written.prompt_version, written.model_id], [1, null, null]);
});

Deno.test("ST-52 propose_cost_label: the same label waiting is one label; a different one waits its turn", async () => {
  const again = toolHarness(registerProposeCostLabel, "propose_cost_label", { exercises: [RDL], exercise_cost_labels: [row()] });
  assertEquals(payload(await again.run(ASK)).metadata.already_proposed, true);
  const other = toolHarness(registerProposeCostLabel, "propose_cost_label", { exercises: [RDL], exercise_cost_labels: [row({ local_cost: "low" })] });
  const refused = await other.run(ASK);
  assertStringIncludes(refused.content[0].text, "already waiting");
  assertEquals([...again.calls, ...other.calls].filter((c) => c.insert), []);
});

Deno.test("ST-52 propose_cost_label: refuses an empty label and an exercise the caller cannot see", async () => {
  const empty = toolHarness(registerProposeCostLabel, "propose_cost_label", { exercises: [RDL] });
  assertEquals((await empty.run({ exercise_id: "RDL", note: "x" })).isError, true);
  const hidden = toolHarness(registerProposeCostLabel, "propose_cost_label", { exercises: [{ ...RDL, source: "custom", exercise_owners: [] }] });
  assertEquals((await hidden.run(ASK)).isError, true);
  assertEquals([...empty.calls, ...hidden.calls].filter((c) => c.insert), []);
});

Deno.test("ST-52 get_exercise_notes: carries the caller's labels in force, through the view", async () => {
  const t = toolHarness(registerExerciseNotes, "get_exercise_notes", {
    exercise_notes: [{ exercise_id: "RDL", note: "hinge" }],
    v_exercise_cost_labels: [{ exercise_id: "RDL", eccentric_cost: "high" }],
  });
  const out = payload(await t.run({ exercise_id: "RDL" }));
  assertEquals(out.data.cost_labels, [{ exercise_id: "RDL", eccentric_cost: "high" }]);
  const read = t.calls.find((c) => c.table === "v_exercise_cost_labels")!;
  assertEquals(read.filters.some((f) => f.includes("user_id") && f.includes(TEST_USER)), true, "owner scoped");
  assertStringIncludes(out.metadata.cost_note, "Never turn one into a load");
});
