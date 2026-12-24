// The row builder both plan-writing tools share. Order is the thing worth
// pinning: adjacency is how ramps, supersets and sections are encoded, so a
// builder that reorders or renumbers wrongly reshapes the workout silently.
//
//   deno test --allow-env --allow-net lib/

import { assertEquals, assertThrows } from "jsr:@std/assert@^1";
import type { Db } from "./db.ts";
import { ToolError } from "./errors.ts";
import {
  assertSupersetGroups,
  prescriptionRows,
  prescriptionSchema,
  resolveTrainingMaxes,
  UNRESOLVED_PCT_NOTE,
} from "./prescriptions.ts";

const OWNER = "00000000-0000-4000-8000-000000000001";
const DAY = "22222222-0000-4000-8000-000000000001";

const base = {
  exercise_id: "Barbell_Squat",
  sets: 3,
  reps_min: 5,
  reps_max: 5,
};

Deno.test("position comes from array order, not from the caller", () => {
  const rows = prescriptionRows(OWNER, DAY, [
    { ...base, exercise_id: "A" },
    { ...base, exercise_id: "B" },
    { ...base, exercise_id: "C" },
  ]);
  assertEquals(
    rows.map((r) => [r.exercise_id, r.position]),
    [
      ["A", 0],
      ["B", 1],
      ["C", 2],
    ],
  );
});

Deno.test("a caller-supplied position is ignored rather than trusted", () => {
  // The schema strips it; even if one leaks through, order still wins.
  const parsed = prescriptionSchema.parse({ ...base, position: 7 });
  assertEquals("position" in parsed, false);
});

Deno.test("owner and day are stamped on every row", () => {
  const rows = prescriptionRows(OWNER, DAY, [base, base]);
  for (const r of rows) {
    assertEquals(r.user_id, OWNER);
    assertEquals(r.planned_workout_id, DAY);
  }
});

Deno.test("absent optional fields become null, not undefined", () => {
  const [row] = prescriptionRows(OWNER, DAY, [base]);
  for (
    const k of [
      "load_kg",
      "load_pct_tm",
      "load_entry",
      "entered_load",
      "entered_unit",
      "rest_seconds",
      "notes",
      "superset_group",
      "section",
      "role",
      "target_rpe",
    ]
  ) {
    assertEquals(row[k], null, `${k} should be null`);
  }
});

Deno.test(
  "an empty list produces no rows, which is how a day is cleared",
  () => {
    assertEquals(prescriptionRows(OWNER, DAY, []), []);
  },
);

Deno.test(
  "schema rejects the load contradictions the DB would reject opaquely",
  () => {
    assertThrows(() =>
      prescriptionSchema.parse({ ...base, load_kg: 100, load_pct_tm: 80 })
    );
    assertThrows(() =>
      prescriptionSchema.parse({ ...base, reps_min: 8, reps_max: 5 })
    );
    // per_side with no load has no side to halve
    assertThrows(() =>
      prescriptionSchema.parse({ ...base, load_entry: "per_side" })
    );
  },
);

Deno.test(
  "per_side survives with a load, and doubles nothing on its own",
  () => {
    const [row] = prescriptionRows(OWNER, DAY, [
      { ...base, load_kg: 60, load_entry: "per_side" },
    ]);
    // 60 is the TOTAL the caller already doubled; the builder never touches it.
    assertEquals(row.load_kg, 60);
    assertEquals(row.load_entry, "per_side");
  },
);

Deno.test("authored load objects become canonical totals and keep provenance", () => {
  prescriptionSchema.parse({
    ...base,
    load: { value: 30, unit: "lb", entry: "per_side" },
  });
  const [bar] = prescriptionRows(OWNER, DAY, [
    { ...base, load: { value: 225, unit: "lb", entry: "total" } },
  ]);
  assertEquals(bar.load_kg, 102.06);
  assertEquals(bar.entered_load, 225);
  assertEquals(bar.entered_unit, "lb");
  assertEquals(bar.load_entry, "total");

  const [pair] = prescriptionRows(OWNER, DAY, [
    { ...base, load: { value: 30, unit: "lb", entry: "per_side" } },
  ]);
  assertEquals(pair.load_kg, 27.22);
  assertEquals(pair.entered_load, 30);
  assertEquals(pair.entered_unit, "lb");
  assertEquals(pair.load_entry, "per_side");
});

Deno.test("authored loads use the database's rounding, not float Math.round", () => {
  // Math.round(1.005 * 100) is 100 in a float; Postgres numeric rounds the
  // tie to 1.01, so the old inline arithmetic wrote a total the trigger refused.
  const [tie] = prescriptionRows(OWNER, DAY, [
    { ...base, load: { value: 1.005, unit: "kg", entry: "total" } },
  ]);
  assertEquals([tie.load_kg, tie.entered_load], [1.01, 1.005]);
  // entered_load is numeric(9,3): more decimals are rounded before the
  // trigger sees them, so the total must follow the ROUNDED typed value.
  const [long] = prescriptionRows(OWNER, DAY, [
    { ...base, load: { value: 20.0049, unit: "kg", entry: "total" } },
  ]);
  assertEquals([long.load_kg, long.entered_load], [20.01, 20.005]);
  assertThrows(
    () =>
      prescriptionRows(OWNER, DAY, [
        { ...base, load: { value: 99999, unit: "kg", entry: "total" } },
      ]),
    ToolError,
  );
});

Deno.test("a parsed load number cannot omit its unit or entry convention", () => {
  assertThrows(() => prescriptionSchema.parse({ ...base, load: 225 }));
  assertThrows(() => prescriptionSchema.parse({ ...base, load: { value: 225, unit: "lb" } }));
});

Deno.test("temporary kg compatibility loads retain canonical totals without invented authorship", () => {
  assertThrows(() => prescriptionSchema.parse({ ...base, load_kg: 100 }));
  const rows = prescriptionRows(OWNER, DAY, [
    { ...base, load_kg: 100, load_entry: "total" },
    { ...base, load_kg: 60, load_entry: "per_side" },
  ]);
  assertEquals(rows.map((row) => [row.load_kg, row.load_entry, row.entered_load, row.entered_unit]), [
    [100, "total", null, null],
    [60, "per_side", null, null],
  ]);
});

// A superset group of one. Not a schema question -- "is anything else in
// group A" is a fact about the whole day, so it is checked over the list.

Deno.test("a superset group with one member is refused", () => {
  const err = assertThrows(
    () =>
      assertSupersetGroups(
        [
          { ...base, exercise_id: "Barbell_Row", superset_group: 1 },
          { ...base, exercise_id: "Barbell_Curl" },
        ],
        "day 0",
      ),
    ToolError,
  );
  // The message has to name the day and the exercise, or the model cannot
  // tell WHICH half of the pairing went missing.
  assertEquals(err.message.includes("day 0"), true);
  assertEquals(err.message.includes("Barbell_Row"), true);
  // Groups are reported as the letters the coach wrote, not as 1/2/3.
  assertEquals(err.message.includes("superset_group A"), true);
});

Deno.test("a real pairing passes, and so does a day with no groups", () => {
  assertSupersetGroups(
    [
      { ...base, exercise_id: "Barbell_Row", superset_group: 1 },
      { ...base, exercise_id: "Push_Up", superset_group: 1 },
    ],
    "day 0",
  );
  assertSupersetGroups([base, base], "day 0");
  assertSupersetGroups([], "day 0");
});

Deno.test("a non-contiguous group is refused before Plan and Session disagree", () => {
  const err = assertThrows(
    () =>
      assertSupersetGroups(
        [
          { ...base, exercise_id: "A1", superset_group: 1 },
          { ...base, exercise_id: "Filler" },
          { ...base, exercise_id: "A2", superset_group: 1 },
        ],
        "day 0",
      ),
    ToolError,
  );
  assertEquals(err.message.includes("contiguous"), true);
});

Deno.test("a group needs two distinct exercises, not two brackets of one exercise", () => {
  const err = assertThrows(
    () =>
      assertSupersetGroups(
        [
          { ...base, exercise_id: "Bench", superset_group: 1 },
          { ...base, exercise_id: "Bench", superset_group: 1 },
        ],
        "day 0",
      ),
    ToolError,
  );
  assertEquals(err.message.includes("two distinct exercises"), true);
});

Deno.test("one group reports both distinct-exercise and adjacency failures", () => {
  const err = assertThrows(
    () =>
      assertSupersetGroups(
        [
          { ...base, exercise_id: "Bench", superset_group: 1 },
          { ...base, exercise_id: "Filler" },
          { ...base, exercise_id: "Bench", superset_group: 1 },
        ],
        "day 0",
      ),
    ToolError,
  );
  assertEquals(err.message.includes("two distinct exercises"), true);
  assertEquals(
    (err.message.match(/superset_group A/g) ?? []).length,
    2,
    "the same group needs both violations named so one correction can fix both",
  );
});

Deno.test("every lonely group is reported at once, in group order", () => {
  const err = assertThrows(
    () =>
      assertSupersetGroups(
        [
          { ...base, exercise_id: "C_only", superset_group: 3 },
          { ...base, exercise_id: "A_only", superset_group: 1 },
          { ...base, exercise_id: "B_one", superset_group: 2 },
          { ...base, exercise_id: "B_two", superset_group: 2 },
        ],
        "this day",
      ),
    ToolError,
  );
  // One call, one list: fixing A and coming back to be told about C is two
  // round trips for a parse the model can correct in one.
  assertEquals(
    err.message.indexOf("A_only") < err.message.indexOf("C_only"),
    true,
  );
  assertEquals(err.message.includes("B_one"), false);
});

// PostgREST bulk inserts use the UNION of keys across the array and fill a
// missing key with NULL, not the column default. A single explicit set_type on
// one row therefore turned every other row's omitted set_type into NULL in a
// NOT NULL column: three 500s on a real "Lower + Activation" day. The builder
// must emit BOTH defaulted columns on EVERY row, so the array is homogeneous.
Deno.test("set_type and tracking are present on every row, defaulted, never omitted", () => {
  const rows = prescriptionRows(OWNER, DAY, [
    { ...base, exercise_id: "Band_Walk", set_type: "warmup", tracking: "done" },
    { ...base, exercise_id: "Barbell_Squat" },
    { ...base, exercise_id: "Leg_Curl", set_type: "backoff" },
  ]);
  assertEquals(
    rows.map((r) => [r.exercise_id, r.set_type, r.tracking]),
    [
      ["Band_Walk", "warmup", "done"],
      ["Barbell_Squat", "working", "reps"],
      ["Leg_Curl", "backoff", "reps"],
    ],
  );
  // every row carries the same key set, which is what PostgREST needs
  const keys = rows.map((r) => Object.keys(r).sort().join(","));
  assertEquals(new Set(keys).size, 1);
  for (const r of rows) {
    assertEquals("set_type" in r, true);
    assertEquals("tracking" in r, true);
  }
});

// %TM with no training max. This REFUSED until 2026-09-05 and the refusal
// pushed a real coach's "60-75% of 1RM" into the notes column as prose, with
// the load empty. Now the percentage is written and the exercise is REPORTED,
// so the review after the first session can propose the TM.
//
// A fake Db: the only two relations this function reads, answered from
// fixtures. Chainable like postgrest-js and awaitable at the end of the chain.

function fakeDb(fixtures: {
  current: { exercise_id: string; value_kg: number }[];
  future: { exercise_id: string; value_kg: number; effective_date: string }[];
}): Db {
  const answer = (table: string) => {
    const data = table === "v_current_tm"
      ? fixtures.current
      : table === "training_maxes"
      ? fixtures.future
      : null;
    // deno-lint-ignore no-explicit-any
    const chain: any = {};
    for (const m of ["select", "eq", "in", "gte", "order"]) {
      chain[m] = () => chain;
    }
    chain.then = (
      resolve: (v: { data: unknown; error: null }) => void,
    ) => resolve({ data, error: null });
    return chain;
  };
  return {
    ownerId: OWNER,
    client: {
      from: answer,
      rpc: () => Promise.resolve({ data: "UTC", error: null }),
      // deno-lint-ignore no-explicit-any
    } as any,
  };
}

Deno.test("a %TM with a current TM resolves, and nothing is unresolved", async () => {
  const res = await resolveTrainingMaxes(
    fakeDb({
      current: [{ exercise_id: "Barbell_Squat", value_kg: 140 }],
      future: [],
    }),
    [{ ...base, load_pct_tm: 75 }],
  );
  assertEquals(res.tms.get("Barbell_Squat"), 140);
  assertEquals(res.unresolved_pct, []);
  assertEquals(res.note, null);
});

Deno.test("a %TM with NO current TM is reported, not refused", async () => {
  // The old behaviour threw a ToolError here. It must not.
  const res = await resolveTrainingMaxes(
    fakeDb({ current: [], future: [] }),
    [
      { ...base, exercise_id: "Leg_Extensions", load_pct_tm: 70 },
      { ...base, exercise_id: "Leg_Extensions", load_pct_tm: 85 },
      { ...base, exercise_id: "Barbell_Squat", load_kg: 100 },
    ],
  );
  assertEquals(res.tms.size, 0);
  // once per exercise, not once per row, and absolute-load rows stay out
  assertEquals(res.unresolved_pct, ["Leg_Extensions"]);
  // the ONE sentence every tool quotes
  assertEquals(res.note?.includes(UNRESOLVED_PCT_NOTE), true);
  assertEquals(res.note?.includes("Leg_Extensions"), true);
});

Deno.test("a future-dated TM is still explained alongside the report", async () => {
  // Saying "no training max" about a TM the lifter can see in the app is the
  // answer that costs trust; the relaxation must not lose that explanation.
  const res = await resolveTrainingMaxes(
    fakeDb({
      current: [],
      future: [{
        exercise_id: "Pullups",
        value_kg: 95,
        effective_date: "2099-01-01",
      }],
    }),
    [{ ...base, exercise_id: "Pullups", load_pct_tm: 80 }],
  );
  assertEquals(res.unresolved_pct, ["Pullups"]);
  assertEquals(res.note?.includes("future-dated"), true);
  assertEquals(res.note?.includes("2099-01-01"), true);
});

Deno.test("no %TM rows means no lookups and an empty report", async () => {
  let asked = false;
  const db = fakeDb({ current: [], future: [] });
  const inner = db.client.from;
  // deno-lint-ignore no-explicit-any
  (db.client as any).from = (t: string) => {
    asked = true;
    return inner(t);
  };
  const res = await resolveTrainingMaxes(db, [base, { ...base, load_kg: 60 }]);
  assertEquals(asked, false);
  assertEquals(res.unresolved_pct, []);
  assertEquals(res.note, null);
});

Deno.test("MCP-10: tracking 'time' is accepted and written as 'time', not collapsed to reps", () => {
  const parsed = prescriptionSchema.parse({
    ...base,
    exercise_id: "Farmers_Walk",
    reps_min: 1,
    reps_max: 1,
    tracking: "time",
  });
  const rows = prescriptionRows(OWNER, DAY, [
    parsed,
    { ...base, exercise_id: "Barbell_Squat" },
  ]);
  assertEquals(rows.map((r) => r.tracking), ["time", "reps"]);
});

Deno.test("role: on EVERY row of a bulk insert, null when the coach said nothing", () => {
  // PostgREST fills a row's missing key with NULL, not the default
  // (AGENTS.md). role defaults to null anyway, but the builder must not rely
  // on that accident: every row names every key.
  const rows = prescriptionRows(OWNER, DAY, [
    { ...base, role: "primary" },
    base,
    { ...base, role: "optional" },
  ]);
  assertEquals(rows.map((r) => r.role), ["primary", null, "optional"]);
  const keys = rows.map((r) => Object.keys(r).sort().join(","));
  assertEquals(new Set(keys).size, 1, "identical key sets on every row");
});

Deno.test("role: the schema closes the vocabulary", () => {
  for (const role of ["primary", "accessory", "prehab", "optional"]) {
    assertEquals(prescriptionSchema.parse({ ...base, role }).role, role);
  }
  assertEquals(prescriptionSchema.safeParse({ ...base, role: "main" }).success, false);
  assertEquals("role" in prescriptionSchema.parse(base), false, "absent stays absent");
});

// --- #143: the coach's target RPE ---------------------------------------------

Deno.test("#143 target_rpe: the schema takes sets.rpe's scale, 5 to 10 in half points, and nothing else", () => {
  for (const v of [5, 5.5, 6, 7.5, 8, 9.5, 10]) {
    assertEquals(prescriptionSchema.parse({ ...base, target_rpe: v }).target_rpe, v, `${v} is on the scale`);
  }
  for (const v of [4.5, 10.5, 7.3, 7.25, 0, -8, 11]) {
    assertEquals(prescriptionSchema.safeParse({ ...base, target_rpe: v }).success, false, `${v} is refused`);
  }
  assertEquals(prescriptionSchema.safeParse({ ...base, target_rpe: "8" }).success, false, "a number, never text");
  assertEquals("target_rpe" in prescriptionSchema.parse(base), false, "absent stays absent: never required");
});

Deno.test("#143 target_rpe: on EVERY row of a bulk insert, null when the coach wrote none", () => {
  const rows = prescriptionRows(OWNER, DAY, [
    { ...base, target_rpe: 8 },
    base,
    { ...base, target_rpe: 7.5 },
  ]);
  assertEquals(rows.map((r) => r.target_rpe), [8, null, 7.5], "a null stays null, never a default");
  const keys = rows.map((r) => Object.keys(r).sort().join(","));
  assertEquals(new Set(keys).size, 1, "identical key sets on every row");
});
