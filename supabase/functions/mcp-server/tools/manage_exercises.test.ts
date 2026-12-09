//   deno test --allow-env --allow-net tools/manage_exercises.test.ts
import {
  assertEquals,
  assertRejects,
  assertStringIncludes,
  assertThrows,
} from "jsr:@std/assert@^1";
import { ToolError } from "../lib/errors.ts";
import { TEST_USER, toolHarness } from "../lib/testing.ts";
import {
  assertInstructionsAllowed,
  registerManageExercises,
} from "./manage_exercises.ts";
import { payload } from "../lib/testing.ts";
import { withEnv } from "../lib/testing.ts";

const h = (name: string, fixtures: Record<string, unknown[]> = {}) =>
  toolHarness(registerManageExercises, name, fixtures);

/** Run as a listed library editor: LIBRARY_EDITORS names TEST_USER (ST-20).
 *  Unlisted callers on shared rows: tools/library_editors.test.ts. */
const asLibraryEditor = <T>(fn: () => Promise<T>) =>
  withEnv("LIBRARY_EDITORS", TEST_USER, fn);

// --- assertInstructionsAllowed (pure) ---------------------------------------

Deno.test("a custom exercise may have its instructions set", () => {
  assertInstructionsAllowed("custom"); // does not throw
});

Deno.test(
  "a seeded or edited exercise refuses instructions and points at set_exercise_note",
  () => {
    for (const source of ["free-exercise-db", "curated", "edited"]) {
      const err = assertThrows(
        () => assertInstructionsAllowed(source),
        ToolError,
      );
      assertEquals(err.message.includes(source), true);
      assertEquals(err.message.includes("set_exercise_note"), true);
    }
  },
);

// --- add_exercise ------------------------------------------------------------

Deno.test("BE-008: custom exercise creation uses one owner-bound atomic RPC", async () => {
  const t = toolHarness(
    registerManageExercises,
    "add_exercise",
    {},
    TEST_USER,
    undefined,
    { rpc: { add_custom_exercise: () => ({ data: "Pallof_Press" }) } },
  );
  const result = await t.run({
    name: "Pallof Press",
    primary_muscles: ["abdominals"],
    equipment: "cable",
  });
  assertEquals(result.isError, undefined);
  assertEquals(payload(result), {
    id: "Pallof_Press",
    name: "Pallof Press",
    source: "custom",
  });
  assertEquals(t.calls.length, 0, "no split table writes");
  assertEquals(t.rpcCalls, [{
    name: "add_custom_exercise",
    args: {
      p_owner_id: TEST_USER,
      p_id: "Pallof_Press",
      p_name: "Pallof Press",
      p_primary_muscles: ["abdominals"],
      p_secondary_muscles: [],
      p_equipment: "cable",
      p_mechanic: null,
      p_force: null,
      p_category: "strength",
      p_level: "intermediate",
      p_instructions: [],
    },
  }]);
});

Deno.test(
  "add_exercise writes instructions when given, [] when not",
  async () => {
    const withInstructions = h("add_exercise");
    await withInstructions.run({
      name: "Pallof Press",
      primary_muscles: ["abdominals"],
      equipment: "cable",
      instructions: ["Set the cable at chest height.", "Press straight out."],
    });
    const insert1 = withInstructions.rpcCalls[0].args as Record<
      string,
      unknown
    >;
    assertEquals(insert1.p_instructions, [
      "Set the cable at chest height.",
      "Press straight out.",
    ]);

    const withoutInstructions = h("add_exercise");
    await withoutInstructions.run({
      name: "Pallof Press",
      primary_muscles: ["abdominals"],
      equipment: "cable",
    });
    const insert2 = withoutInstructions.rpcCalls[0].args as Record<
      string,
      unknown
    >;
    assertEquals(insert2.p_instructions, []);
  },
);

Deno.test("BE-023: exercise names trim, accept multilingual text, and reject SQL-invalid names before a query", async () => {
  const valid = h("add_exercise");
  await valid.run({
    id: "mixed_name",
    name: "  Écarté 中文 スクワット  ",
    primary_muscles: ["chest"],
    equipment: "machine",
  });
  assertEquals(
    (valid.rpcCalls[0]!.args as Record<string, unknown>).p_name,
    "Écarté 中文 スクワット",
  );

  for (
    const name of ["   ", "x".repeat(81), "Bench\nPress", "Bench\u200bPress"]
  ) {
    const invalid = h("add_exercise");
    await assertRejects(() =>
      invalid.run({
        name,
        primary_muscles: ["chest"],
        equipment: "machine",
      })
    );
    assertEquals(
      invalid.calls.length,
      0,
      `no DB request for invalid name ${JSON.stringify(name)}`,
    );
  }
});

// --- update_exercise ----------------------------------------------------------

Deno.test(
  "update_exercise accepts instructions on a caller-owned custom row",
  async () => {
    const t = h("update_exercise", {
      exercises: [
        {
          id: "Pallof_Press",
          name: "Pallof Press",
          source: "custom",
          exercise_owners: { user_id: TEST_USER },
        },
      ],
    });
    const result = await t.run({
      id: "Pallof_Press",
      instructions: ["Brace the core.", "Press out and back."],
    });
    assertEquals(result.isError, undefined);
    const update = t.calls[1].update as Record<string, unknown>;
    assertEquals(update.instructions, [
      "Brace the core.",
      "Press out and back.",
    ]);
  },
);

Deno.test("update_exercise refuses instructions on a seeded row", async () => {
  const t = h("update_exercise", {
    exercises: [
      {
        id: "Barbell_Squat",
        name: "Barbell Squat",
        source: "free-exercise-db",
        exercise_owners: null,
      },
    ],
  });
  const result = await t.run({
    id: "Barbell_Squat",
    instructions: ["New step"],
  });
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0].text, "set_exercise_note");
  // No update was attempted: the second call, if any, would be the write.
  assertEquals(t.calls.length, 1, "refused before any write");
});

Deno.test(
  "update_exercise refuses instructions on an edited (still-shared) row",
  async () => {
    const t = h("update_exercise", {
      exercises: [
        {
          id: "Barbell_Squat",
          name: "Barbell Back Squat",
          source: "edited",
          exercise_owners: null,
        },
      ],
    });
    const result = await t.run({
      id: "Barbell_Squat",
      instructions: ["New step"],
    });
    assertEquals(result.isError, true);
  },
);

Deno.test(
  "update_exercise refuses instructions on another user's custom exercise, as unknown",
  async () => {
    const t = h("update_exercise", {
      exercises: [
        {
          id: "Owner_Only_Lift",
          name: "Owner Only Lift",
          source: "custom",
          exercise_owners: { user_id: "00000000-0000-4000-8000-000000000099" },
        },
      ],
    });
    const result = await t.run({ id: "Owner_Only_Lift", instructions: ["x"] });
    assertEquals(result.isError, true);
    assertStringIncludes(result.content[0].text, "No exercise");
  },
);

Deno.test("update_exercise is still destructive-hinted", () => {
  assertEquals(h("update_exercise").meta.readOnly, false);
});

// --- audit regressions --------------------------------------------------------

const ephemeralCtx = { requestId: "test-request", ephemeral: true };

Deno.test("MCP-1: update_exercise stamps updated_by with the token's user", async () => {
  const t = h("update_exercise", {
    exercises: [
      {
        id: "Barbell_Squat",
        name: "Barbell Squat",
        source: "free-exercise-db",
        exercise_owners: null,
      },
    ],
  });
  await asLibraryEditor(() =>
    t.run({ id: "Barbell_Squat", name: "Barbell Back Squat" })
  );
  const update = t.calls[1].update as Record<string, unknown>;
  assertEquals(update.updated_by, TEST_USER);
  assertEquals(update.source, "edited");
});

Deno.test("MCP-11: a duplicate id never confirms that the id exists", async () => {
  const t = toolHarness(
    registerManageExercises,
    "add_exercise",
    {},
    TEST_USER,
    undefined,
    {
      rpc: {
        add_custom_exercise: () => ({
          error: { code: "23505", message: "duplicate key value" },
        }),
      },
    },
  );
  const result = await t.run({
    name: "Pallof Press",
    primary_muscles: ["abdominals"],
    equipment: "cable",
  });
  assertEquals(result.isError, true);
  const text = result.content[0].text;
  assertEquals(text.includes("already exists"), false, text);
  assertEquals(text.includes("update_exercise"), false, text);
  assertStringIncludes(text, "different id");
});

Deno.test("MCP-11: a name with no Latin letters asks for an explicit id instead of colliding on '_'", async () => {
  const t = h("add_exercise");
  const result = await t.run({
    name: "スクワット",
    primary_muscles: ["quadriceps"],
    equipment: "barbell",
  });
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0].text, "pass id explicitly");
  assertEquals(t.calls.length, 0, "refused before any write");
});

Deno.test("MCP-11: accents fold to ASCII in the derived id", async () => {
  const t = h("add_exercise");
  await t.run({
    name: "Écarté Machine",
    primary_muscles: ["chest"],
    equipment: "machine",
  });
  const args = t.rpcCalls[0].args as Record<string, unknown>;
  assertEquals(args.p_id, "Ecarte_Machine");
});

Deno.test("MCP-17: update_exercise and delete_exercise refuse ephemeral callers", async () => {
  for (
    const [tool, args] of [
      ["update_exercise", { id: "X", name: "Y" }],
      ["delete_exercise", { id: "X" }],
    ] as const
  ) {
    const t = toolHarness(
      registerManageExercises,
      tool,
      {},
      TEST_USER,
      ephemeralCtx,
    );
    const result = await t.run(args);
    assertEquals(result.isError, true);
    assertStringIncludes(result.content[0].text, "in-app coach cannot");
    assertEquals(t.calls.length, 0, `${tool} refused before any query`);
  }
});

// --- #168: one visibility rule (canSeeExercise) -------------------------------
//
// update_exercise and delete_exercise decide visibility with canSeeExercise
// from lib/db.ts, not a copy of it. Another account's custom exercise must
// read as unknown, never as forbidden, and nothing may be written. Shared
// library rows and the caller's own custom rows behave exactly as before.

const OTHER_USER = "00000000-0000-4000-8000-000000000099";

/** Every shape PostgREST can hand back for the ownership join on a custom row
 *  this caller does NOT own: object, array, and no owner at all (a claim that
 *  failed midway, which must not become anybody's to edit). */
const FOREIGN_OWNERS: [string, unknown][] = [
  ["object join", { user_id: OTHER_USER }],
  ["array join", [{ user_id: OTHER_USER }]],
  ["no owner (null)", null],
  ["no owner (empty array)", []],
];

/** The same join, owned by the caller, in both shapes. */
const OWN_OWNERS: [string, unknown][] = [
  ["object join", { user_id: TEST_USER }],
  ["array join", [{ user_id: OTHER_USER }, { user_id: TEST_USER }]],
];

const SHARED_SOURCES = ["free-exercise-db", "curated", "edited"] as const;

const UNKNOWN = (id: string) =>
  `No exercise with id '${id}'. Use search_exercises to find the right slug.`;

/** Nothing but the one lookup ran: no update, delete, insert or RPC. */
function assertOnlyTheLookup(
  t: ReturnType<typeof h>,
  id: string,
  label: string,
): void {
  assertEquals(t.calls.length, 1, `${label}: only the lookup ran`);
  const [lookup] = t.calls;
  assertEquals(lookup.table, "exercises", label);
  // The read carries what canSeeExercise needs; without the join every
  // custom row would read as ownerless.
  assertStringIncludes(lookup.columns, "source", label);
  assertStringIncludes(lookup.columns, "exercise_owners(user_id)", label);
  assertEquals(lookup.filters, [`eq:id=${id}`], label);
  assertEquals(lookup.update, undefined, `${label}: nothing updated`);
  assertEquals(lookup.deleted, undefined, `${label}: nothing deleted`);
  assertEquals(lookup.insert, undefined, `${label}: nothing inserted`);
  assertEquals(t.rpcCalls.length, 0, `${label}: no RPC`);
}

Deno.test(
  "#168: update_exercise reads another account's custom exercise as unknown and writes nothing",
  async () => {
    for (const [shape, owners] of FOREIGN_OWNERS) {
      const t = h("update_exercise", {
        exercises: [
          {
            id: "Their_Secret_Lift",
            name: "Their Secret Lift",
            source: "custom",
            exercise_owners: owners,
          },
        ],
      });
      // A plain rename, no instructions: the visibility check is the only
      // thing between this call and the write.
      const result = await t.run({ id: "Their_Secret_Lift", name: "Renamed" });
      assertEquals(result.isError, true, shape);
      const text = result.content[0].text;
      assertEquals(text, UNKNOWN("Their_Secret_Lift"), shape);
      assertEquals(text.includes("Their Secret Lift"), false, shape);
      assertOnlyTheLookup(t, "Their_Secret_Lift", shape);
    }
  },
);

Deno.test(
  "#168: delete_exercise reads another account's custom exercise as unknown and deletes nothing",
  async () => {
    for (const [shape, owners] of FOREIGN_OWNERS) {
      const t = h("delete_exercise", {
        exercises: [
          {
            id: "Their_Secret_Lift",
            name: "Their Secret Lift",
            source: "custom",
            exercise_owners: owners,
          },
        ],
      });
      const result = await t.run({ id: "Their_Secret_Lift" });
      assertEquals(result.isError, true, shape);
      const text = result.content[0].text;
      assertEquals(text, UNKNOWN("Their_Secret_Lift"), shape);
      assertEquals(text.includes("Their Secret Lift"), false, shape);
      assertOnlyTheLookup(t, "Their_Secret_Lift", shape);
    }
  },
);

Deno.test(
  "#168: update_exercise still edits the caller's own custom exercise, which stays custom",
  async () => {
    for (const [shape, owners] of OWN_OWNERS) {
      const t = h("update_exercise", {
        exercises: [
          {
            id: "Pallof_Press",
            name: "Pallof Press",
            source: "custom",
            exercise_owners: owners,
          },
        ],
      });
      const result = await t.run({
        id: "Pallof_Press",
        name: "Half-Kneeling Pallof",
      });
      assertEquals(result.isError, undefined, shape);
      assertEquals(t.calls.length, 2, shape);
      assertEquals(t.calls[1].table, "exercises", shape);
      assertEquals(t.calls[1].filters, ["eq:id=Pallof_Press"], shape);
      assertEquals(
        t.calls[1].update,
        { name: "Half-Kneeling Pallof", updated_by: TEST_USER },
        `${shape}: no source re-tag on a custom row`,
      );
      assertEquals(payload(result).previous_source, "custom", shape);
    }
  },
);

Deno.test(
  "#168: delete_exercise still deletes the caller's own custom exercise",
  async () => {
    for (const [shape, owners] of OWN_OWNERS) {
      const t = h("delete_exercise", {
        exercises: [
          {
            id: "Pallof_Press",
            name: "Pallof Press",
            source: "custom",
            exercise_owners: owners,
          },
        ],
      });
      const result = await t.run({ id: "Pallof_Press" });
      assertEquals(result.isError, undefined, shape);
      assertEquals(
        payload(result),
        { deleted: true, id: "Pallof_Press", name: "Pallof Press" },
        shape,
      );
      assertEquals(t.calls.length, 2, shape);
      assertEquals(t.calls[1].deleted, true, shape);
      assertEquals(t.calls[1].filters, ["eq:id=Pallof_Press"], shape);
    }
  },
);

Deno.test(
  "#168: a library editor still edits every shared library row, re-tagged 'edited'",
  async () => {
    for (const source of SHARED_SOURCES) {
      const t = h("update_exercise", {
        exercises: [
          {
            id: "Barbell_Squat",
            name: "Barbell Squat",
            source,
            exercise_owners: null,
          },
        ],
      });
      const result = await asLibraryEditor(() =>
        t.run({ id: "Barbell_Squat", name: "Barbell Back Squat" })
      );
      assertEquals(result.isError, undefined, source);
      assertEquals(t.calls.length, 2, source);
      assertEquals(
        t.calls[1].update,
        { name: "Barbell Back Squat", source: "edited", updated_by: TEST_USER },
        source,
      );
      assertEquals(payload(result).previous_source, source, source);
    }
  },
);

Deno.test(
  "#168: delete_exercise still refuses a shared library row as seeded, not as unknown",
  async () => {
    for (const source of SHARED_SOURCES) {
      const t = h("delete_exercise", {
        exercises: [
          {
            id: "Barbell_Squat",
            name: "Barbell Squat",
            source,
            exercise_owners: null,
          },
        ],
      });
      const result = await t.run({ id: "Barbell_Squat" });
      assertEquals(result.isError, true, source);
      const text = result.content[0].text;
      assertStringIncludes(text, "is a seeded exercise", source);
      assertStringIncludes(text, `'${source}'`, source);
      assertEquals(text.includes("No exercise"), false, source);
      assertOnlyTheLookup(t, "Barbell_Squat", source);
    }
  },
);
