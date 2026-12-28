// How many times the commonest reads wait for the database. Each wait is a
// round trip from the edge to Postgres, which the person sits through. A read
// that does not need another's answer must not queue behind it.
//
//   deno test --allow-env --allow-net lib/roundTrips.test.ts

import { assertEquals } from "jsr:@std/assert@^1";
import { registerExerciseNotes } from "../tools/exercise_notes.ts";
import { registerGetInjuries } from "../tools/get_injuries.ts";
import { registerGetRecentSessions } from "../tools/get_recent_sessions.ts";
import { registerGetStrengthStatus } from "../tools/get_strength_status.ts";
import { registerGetSeason } from "../tools/seasons.ts";
import { registerGetTrainingPlan } from "../tools/training_plan.ts";
import { RoundTrips, TEST_USER, toolHarness } from "./testing.ts";

const SESSION = "bbbbbbbb-0000-4000-8000-000000000001";
const PLAN = { id: "plan-1", confirmed_at: "2026-01-01T00:00:00Z", goals: [] };

type Case = [
  name: string,
  register: Parameters<typeof toolHarness>[0],
  args: Record<string, unknown>,
  fixtures: Record<string, unknown[]>,
  rounds: number,
];

const CASES: Case[] = [
  // Sessions, then four reads over them, then the names and notes of what those found.
  ["get_recent_sessions", registerGetRecentSessions, { include_sets: true }, {
    sessions: [{ id: SESSION, started_at: "2026-09-16T09:00:00Z" }],
    v_session_set_counts: [{ session_id: SESSION, total_sets: 1, working_sets: 1 }],
    v_prescriptions_not_logged: [{ session_id: SESSION, exercise_id: "X", planned_sets: 1 }],
    v_live_sets: [{ id: "s1", session_id: SESSION, exercise_id: "X" }],
    exercises: [{ id: "X", name: "X", source: "curated", exercise_owners: [] }],
  }, 3],
  ["get_strength_status", registerGetStrengthStatus, {}, {}, 1],
  // Injuries, then their check-ins; the proposals go beside the first.
  ["get_injuries", registerGetInjuries, {}, { v_injury_state: [{ episode_id: "e1" }] }, 2],
  ["get_exercise_notes", registerExerciseNotes, {}, {}, 1],
  ["get_season", registerGetSeason, {}, { training_plans: [PLAN] }, 2],
  ["get_training_plan", registerGetTrainingPlan, {}, {
    training_plans: [PLAN],
    plan_phases: [{ id: "p1", primary_exercise_ids: ["X"], starts_on: "2026-01-01", ends_on: "2026-02-01" }],
  }, 3],
];

for (const [name, register, args, fixtures, expected] of CASES) {
  Deno.test(`${name} waits for the database ${expected} time(s), every read scoped to the owner`, async () => {
    const rounds = new RoundTrips();
    const t = toolHarness(register, name, fixtures, TEST_USER, undefined, { rounds });
    const res = await t.run(args);
    assertEquals(res.isError, undefined, res.content[0].text);
    assertEquals(rounds.count, expected);
    for (const c of t.calls) {
      // `exercises` is the shared library, scoped by visibleExerciseNames.
      if (c.table === "exercises") continue;
      assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true, `${c.table} is not scoped`);
    }
  });
}
