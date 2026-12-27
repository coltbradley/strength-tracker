import { build, FILE } from "./phone_vectors.ts";
import { assert, assertEquals } from "./test_helpers.ts";

Deno.test("phone vectors: the committed transcript is what runGarmin does now", async () => {
  const now = await build();
  assertEquals(await build(), now, "the recording is deterministic");
  assert(
    await Deno.readTextFile(FILE) === now,
    "native/fixtures/garmin-pull.json is out of date: write it again (phone_vectors.ts says how) and make the Swift pull agree",
  );
});
