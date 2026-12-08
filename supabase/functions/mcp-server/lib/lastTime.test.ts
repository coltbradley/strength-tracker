//   deno test --allow-env --allow-net lib/lastTime.test.ts

import { assertEquals } from "jsr:@std/assert@^1";
import { lastTimeFor } from "./lastTime.ts";
import { fakeDb, TEST_USER } from "./testing.ts";

const dbWith = (fixtures: Record<string, unknown[]>) => fakeDb(fixtures);

const DAY = "day-1";
const session = (id: string, started_at: string) => ({
  id,
  planned_workout_id: DAY,
  started_at,
  ended_at: null,
  session_rpe: null,
  notes: null,
});
const set = (
  id: string,
  session_id: string,
  exercise_id = "Barbell_Squat",
) => ({
  id,
  session_id,
  exercise_id,
  set_index: 0,
  set_type: "working",
  load_kg: 100,
  load_entry: "total",
  entered_load: null,
  entered_unit: null,
  reps: 5,
  performed_at: "2026-09-10T10:00:00Z",
});

Deno.test("MCP-8: an empty newer session does not mask the real last session", async () => {
  const { db } = dbWith({
    sessions: [
      session("empty-new", "2026-09-20T09:00:00Z"),
      session("real-old", "2026-09-10T09:00:00Z"),
    ],
    v_live_sets: [set("s1", "real-old")],
    v_session_set_counts: [{ session_id: "real-old" }],
    exercises: [{ id: "Barbell_Squat", name: "Barbell Squat" }],
  });
  const { byDay, unresolved_day_ids } = await lastTimeFor(db, [DAY]);
  const last = byDay.get(DAY);
  assertEquals(last?.session.id, "real-old");
  assertEquals(last?.sets.length, 1);
  assertEquals(unresolved_day_ids, []);
});

Deno.test("MCP-8: a day whose only sessions are empty reads as never trained", async () => {
  const { db } = dbWith({
    sessions: [session("empty-a", "2026-09-20T09:00:00Z")],
    v_live_sets: [],
  });
  const { byDay } = await lastTimeFor(db, [DAY]);
  assertEquals(byDay.has(DAY), false);
});

Deno.test("MCP-8: the newest session WITH sets wins when both have sets", async () => {
  const { db } = dbWith({
    sessions: [
      session("new", "2026-09-20T09:00:00Z"),
      session("old", "2026-09-10T09:00:00Z"),
    ],
    v_live_sets: [set("a", "new"), set("b", "old")],
    v_session_set_counts: [{ session_id: "new" }, { session_id: "old" }],
    exercises: [{ id: "Barbell_Squat", name: "Barbell Squat" }],
  });
  const { byDay } = await lastTimeFor(db, [DAY]);
  assertEquals(byDay.get(DAY)?.session.id, "new");
});

Deno.test("bounded empty-session probes never fall back to an older day", async () => {
  const ids = Array.from({ length: 11 }, (_, i) => `empty-${i}`);
  const sessions = ids.map((id, i) =>
    session(id, `2026-09-${String(30 - i).padStart(2, "0")}T09:00:00Z`)
  );
  sessions.push(session("older-trained", "2026-09-01T09:00:00Z"));
  const { db } = dbWith({
    sessions,
    v_session_set_counts: [{ session_id: "older-trained" }],
    v_live_sets: [set("older-set", "older-trained")],
    exercises: [{ id: "Barbell_Squat", name: "Barbell Squat" }],
  });
  const result = await lastTimeFor(db, [DAY]);
  assertEquals(result.byDay.has(DAY), false);
  assertEquals(result.unresolved_day_ids, [DAY]);
});

Deno.test("a selected session with more than the set cap is explicitly incomplete", async () => {
  const rows = Array.from({ length: 1001 }, (_, i) => ({
    ...set(`set-${String(i).padStart(4, "0")}`, "large-session"),
    performed_at: new Date(Date.UTC(2026, 8, 30, 10, 0, -i)).toISOString(),
  }));
  const { db } = dbWith({
    sessions: [session("large-session", "2026-09-30T09:00:00Z")],
    v_session_set_counts: [{ session_id: "large-session" }],
    v_live_sets: rows,
    exercises: [{ id: "Barbell_Squat", name: "Barbell Squat" }],
  });
  const result = await lastTimeFor(db, [DAY]);
  assertEquals(result.byDay.get(DAY)?.sets.length, 1000);
  assertEquals(result.sets_truncated, true);
  assertEquals(result.incomplete_set_day_ids, [DAY]);
});

Deno.test("MCP-4: lastTimeFor chunks a long day-id list", async () => {
  const ids = Array.from({ length: 250 }, (_, i) => `d-${i}`);
  const { db, calls } = dbWith({ sessions: [] });
  await lastTimeFor(db, ids);
  const sessionCalls = calls.filter((c) => c.table === "sessions");
  assertEquals(sessionCalls.length, 3);
  for (const c of sessionCalls) {
    const f = c.filters.find((x) => x.startsWith("in:"))!;
    assertEquals(f.slice(f.indexOf("=") + 1).split(",").length <= 100, true);
    assertEquals(c.filters.includes(`eq:user_id=${TEST_USER}`), true);
  }
});

Deno.test("ST-137: last-time sets name only exercises this caller can see, never another account's custom lift", async () => {
  const { db, calls } = dbWith({
    sessions: [session("s", "2026-09-10T09:00:00Z")],
    v_session_set_counts: [{ session_id: "s" }],
    v_live_sets: [set("a", "s"), set("b", "s", "My_Lift"), set("c", "s", "Their_Lift")],
    exercises: [
      { id: "Barbell_Squat", name: "Barbell Squat", source: "free-exercise-db", exercise_owners: [] },
      { id: "My_Lift", name: "My Lift", source: "custom", exercise_owners: { user_id: TEST_USER } },
      { id: "Their_Lift", name: "Their Secret Lift", source: "custom", exercise_owners: [{ user_id: "someone-else" }] },
    ],
  });
  const { byDay } = await lastTimeFor(db, [DAY]);
  const names = Object.fromEntries(
    (byDay.get(DAY)?.sets ?? []).map((s) => [s.exercise_id, s.exercise_name]),
  );
  assertEquals(names, { Barbell_Squat: "Barbell Squat", My_Lift: "My Lift", Their_Lift: null });
  const exCall = calls.find((c) => c.table === "exercises")!;
  assertEquals(exCall.columns, "id, name, source, exercise_owners(user_id)");
});
