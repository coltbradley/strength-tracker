//   deno test --allow-env lib/libraryEditors.test.ts
//
// ST-20 (register BE-022): the LIBRARY_EDITORS parse fails closed. Unset,
// empty and junk all name nobody; only well-formed UUIDs count.
import { assertEquals, assertThrows } from "jsr:@std/assert@^1";
import { ToolError } from "./errors.ts";
import {
  assertMayEditLibraryRow,
  libraryEditorsFromEnv,
  parseLibraryEditors,
} from "./libraryEditors.ts";
import { withEnv } from "./testing.ts";

const A = "6f1c2a4e-0b7d-4c1e-9a3f-2d5e8b7c9a01";
const B = "0a9b8c7d-6e5f-4a3b-8c2d-1e0f9a8b7c6d";

const sorted = (s: ReadonlySet<string>) => [...s].sort();

Deno.test("ST-20: unset, empty and blank LIBRARY_EDITORS name nobody", () => {
  for (const raw of [undefined, "", "   ", ",", " , ,, ", "\n\t"]) {
    assertEquals(parseLibraryEditors(raw).size, 0, JSON.stringify(raw));
  }
});

Deno.test("ST-20: junk names nobody, never everyone", () => {
  for (
    const raw of [
      "*",
      "all",
      "true",
      "everyone",
      "1",
      "not-a-uuid",
      `${A}x`, // one character too many
      A.slice(0, -1), // one too few
      `{${A}}`, // braces
      `"${A}"`, // quoted
      A.replaceAll("-", ""), // no dashes
      `${A};${B}`, // wrong separator: one entry, and not a UUID
      `${A} ${B}`, // ditto
      "gggggggg-gggg-4ggg-8ggg-gggggggggggg", // not hex
    ]
  ) {
    assertEquals(parseLibraryEditors(raw).size, 0, raw);
  }
});

Deno.test("ST-20: entries are trimmed and compared in lower case; junk beside them is dropped", () => {
  assertEquals(
    sorted(parseLibraryEditors(`  ${A.toUpperCase()} ,${B},, *, nobody `)),
    sorted(new Set([A, B])),
  );
  assertEquals(sorted(parseLibraryEditors(`${A},${A.toUpperCase()}`)), [A]);
});

Deno.test("ST-20: the list is read from the environment at call time", async () => {
  await withEnv("LIBRARY_EDITORS", undefined, () => {
    assertEquals(libraryEditorsFromEnv().size, 0, "unset");
    return Promise.resolve();
  });
  await withEnv("LIBRARY_EDITORS", ` ${A} `, () => {
    assertEquals(sorted(libraryEditorsFromEnv()), [A], "set");
    return Promise.resolve();
  });
  await withEnv("LIBRARY_EDITORS", "*", () => {
    assertEquals(libraryEditorsFromEnv().size, 0, "junk");
    return Promise.resolve();
  });
});

Deno.test("ST-20: a custom row is never gated, even with nobody listed", () => {
  assertMayEditLibraryRow("Pallof_Press", "custom", A, new Set());
});

Deno.test("ST-20: a shared row needs a listed editor, matched case-insensitively", () => {
  for (const source of ["free-exercise-db", "curated", "edited"]) {
    for (const editors of [new Set<string>(), parseLibraryEditors(B)]) {
      const err = assertThrows(
        () => assertMayEditLibraryRow("Barbell_Squat", source, A, editors),
        ToolError,
      );
      assertEquals(err.message.includes(`'${source}'`), true, err.message);
      assertEquals(err.message.includes("nothing was changed"), true);
      assertEquals(err.message.includes("set_exercise_note"), true);
      // The secret's name and its value stay out of the model's context.
      assertEquals(err.message.includes("LIBRARY_EDITORS"), false);
      assertEquals(err.message.includes(B), false);
    }
    const editors = parseLibraryEditors(A.toUpperCase());
    assertMayEditLibraryRow("Barbell_Squat", source, A, editors);
    assertMayEditLibraryRow("Barbell_Squat", source, A.toUpperCase(), editors);
  }
});
