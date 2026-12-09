//   deno test --allow-env --allow-net tools/library_editors.test.ts
//
// ST-20 (register BE-022, option B): update_exercise changes a shared library
// row (any source but 'custom') only for a caller named in LIBRARY_EDITORS,
// which names nobody by default. Everyone keeps editing their own custom
// exercises. The list never widens what a caller can see, and never lets the
// in-app coach edit. The parse itself is lib/libraryEditors.test.ts.
import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { payload, TEST_USER, toolHarness, withEnv } from "../lib/testing.ts";
import { registerManageExercises } from "./manage_exercises.ts";

const OTHER_USER = "00000000-0000-4000-8000-000000000099";
const SHARED_SOURCES = ["free-exercise-db", "curated", "edited"] as const;

/** Every LIBRARY_EDITORS value that must leave TEST_USER unlisted. */
const NOT_LISTED: [string, string | undefined][] = [
  ["unset", undefined],
  ["empty", ""],
  ["blank", "  ,  "],
  ["junk", "*"],
  ["junk words", "all,everyone,true"],
  ["a near miss", `${TEST_USER}0`],
  ["someone else", OTHER_USER],
];

/** TEST_USER listed, in upper case, padded, beside junk and someone else. */
const LISTED = ` ${OTHER_USER} , * ,${TEST_USER.toUpperCase()} `;

const sharedRow = (source: string) => ({
  exercises: [
    {
      id: "Barbell_Squat",
      name: "Barbell Squat",
      source,
      exercise_owners: null,
    },
  ],
});

const customRow = (owner: string) => ({
  exercises: [
    {
      id: "Pallof_Press",
      name: "Pallof Press",
      source: "custom",
      exercise_owners: { user_id: owner },
    },
  ],
});

const h = (
  fixtures: Record<string, unknown[]>,
  ctx?: { requestId: string; ephemeral?: boolean },
) =>
  toolHarness(
    registerManageExercises,
    "update_exercise",
    fixtures,
    TEST_USER,
    ctx,
  );

Deno.test(
  "ST-20: an unlisted caller's edit of a shared row is refused before any write",
  async () => {
    for (const [label, value] of NOT_LISTED) {
      for (const source of SHARED_SOURCES) {
        const t = h(sharedRow(source));
        const result = await withEnv(
          "LIBRARY_EDITORS",
          value,
          () => t.run({ id: "Barbell_Squat", name: "One Arm Barbell Squat" }),
        );
        const tag = `${label} / ${source}`;
        assertEquals(result.isError, true, tag);
        const text = result.content[0].text;
        assertStringIncludes(text, "shared library row", tag);
        assertStringIncludes(text, `'${source}'`, tag);
        assertStringIncludes(text, "nothing was changed", tag);
        assertStringIncludes(text, "set_exercise_note", tag);
        // Only the lookup ran: no update, insert, delete or RPC.
        assertEquals(t.calls.length, 1, `${tag}: only the lookup`);
        assertEquals(t.calls[0].table, "exercises", tag);
        assertEquals(t.calls[0].update, undefined, `${tag}: nothing updated`);
        assertEquals(t.calls[0].insert, undefined, `${tag}: nothing inserted`);
        assertEquals(t.calls[0].deleted, undefined, `${tag}: nothing deleted`);
        assertEquals(t.rpcCalls.length, 0, `${tag}: no RPC`);
      }
    }
  },
);

Deno.test(
  "ST-20: every editable field is gated, not only the name",
  async () => {
    for (
      const args of [
        { equipment: "dumbbell" },
        { category: "plyometrics" },
        { primary_muscles: ["chest"] },
        { level: "expert" },
        { mechanic: null },
      ]
    ) {
      const t = h(sharedRow("free-exercise-db"));
      const result = await withEnv(
        "LIBRARY_EDITORS",
        undefined,
        () => t.run({ id: "Barbell_Squat", ...args }),
      );
      assertEquals(result.isError, true, JSON.stringify(args));
      assertEquals(t.calls.length, 1, `${JSON.stringify(args)}: no write`);
    }
  },
);

Deno.test(
  "ST-20: a listed editor edits a shared row; it is re-tagged 'edited' and stamped with the editor",
  async () => {
    for (const source of SHARED_SOURCES) {
      const t = h(sharedRow(source));
      const result = await withEnv(
        "LIBRARY_EDITORS",
        LISTED,
        () => t.run({ id: "Barbell_Squat", name: "Barbell Back Squat" }),
      );
      assertEquals(result.isError, undefined, source);
      assertEquals(t.calls.length, 2, source);
      assertEquals(t.calls[1].table, "exercises", source);
      assertEquals(t.calls[1].filters, ["eq:id=Barbell_Squat"], source);
      assertEquals(
        t.calls[1].update,
        { name: "Barbell Back Squat", source: "edited", updated_by: TEST_USER },
        `${source}: 'edited', never 'custom', and the actor is the editor`,
      );
      // No ownership is written: the row stays shared.
      assertEquals(
        t.calls.some((c) => c.table === "exercise_owners"),
        false,
        source,
      );
      assertEquals(t.rpcCalls.length, 0, source);
      assertEquals(payload(result).previous_source, source, source);
    }
  },
);

Deno.test(
  "ST-20: a listed editor still cannot put instructions on a shared row",
  async () => {
    const t = h(sharedRow("curated"));
    const result = await withEnv(
      "LIBRARY_EDITORS",
      LISTED,
      () => t.run({ id: "Barbell_Squat", instructions: ["New step"] }),
    );
    assertEquals(result.isError, true);
    assertStringIncludes(
      result.content[0].text,
      "instructions can only be set",
    );
    assertEquals(t.calls.length, 1, "refused before any write");
  },
);

Deno.test(
  "ST-20: an unlisted owner edits their own custom exercise exactly as before",
  async () => {
    for (const [label, value] of NOT_LISTED) {
      const t = h(customRow(TEST_USER));
      const result = await withEnv("LIBRARY_EDITORS", value, () =>
        t.run({
          id: "Pallof_Press",
          name: "Half-Kneeling Pallof",
          instructions: ["Brace.", "Press out."],
        }));
      assertEquals(result.isError, undefined, label);
      assertEquals(t.calls.length, 2, label);
      assertEquals(
        t.calls[1].update,
        {
          name: "Half-Kneeling Pallof",
          instructions: ["Brace.", "Press out."],
          updated_by: TEST_USER,
        },
        `${label}: no source re-tag on a custom row`,
      );
    }
  },
);

Deno.test(
  "ST-20: the list never widens reads; another account's custom row answers the same, listed or not",
  async () => {
    const run = (value: string | undefined) => {
      const t = h(customRow(OTHER_USER));
      return withEnv("LIBRARY_EDITORS", value, async () => ({
        t,
        result: await t.run({ id: "Pallof_Press", name: "Renamed" }),
      }));
    };
    const unlisted = await run(undefined);
    const listed = await run(LISTED);
    for (
      const [label, { t, result }] of [["unlisted", unlisted], [
        "listed",
        listed,
      ]] as const
    ) {
      assertEquals(result.isError, true, label);
      const text = result.content[0].text;
      assertEquals(
        text.includes("shared library row"),
        false,
        `${label}: never the library refusal`,
      );
      assertEquals(
        text.includes("Pallof Press"),
        false,
        `${label}: no private name`,
      );
      assertEquals(t.calls.length, 1, `${label}: only the lookup`);
    }
    assertEquals(
      listed.result.content[0].text,
      unlisted.result.content[0].text,
    );
  },
);

Deno.test(
  "ST-20: a listed account's in-app coach is still refused before any query",
  async () => {
    const t = h(sharedRow("free-exercise-db"), {
      requestId: "test-request",
      ephemeral: true,
    });
    const result = await withEnv(
      "LIBRARY_EDITORS",
      LISTED,
      () => t.run({ id: "Barbell_Squat", name: "Renamed" }),
    );
    assertEquals(result.isError, true);
    assertStringIncludes(result.content[0].text, "in-app coach cannot");
    assertEquals(t.calls.length, 0);
  },
);
