// deno test --allow-env --allow-net tools/memory.test.ts
import {
  assertEquals,
  assertRejects,
  assertStringIncludes,
} from "jsr:@std/assert@^1";
import {
  type FakeError,
  payload,
  TEST_USER,
  toolHarness,
} from "../lib/testing.ts";
import { registerMemory } from "./memory.ts";

const MEMORY_ID = "aaaaaaaa-0000-4000-8000-000000000001";
const h = (
  name: string,
  fixtures = {},
  owner = TEST_USER,
  errors?: Record<string, FakeError>,
  ephemeral?: boolean,
) =>
  toolHarness(
    registerMemory,
    name,
    fixtures,
    owner,
    ephemeral === undefined
      ? undefined
      : { requestId: "test-request", ephemeral },
    errors ? { errors } : {},
  );
// The in-app coach's per-turn token (expires_at set) vs a pasted one.
const coach = (name: string, fixtures = {}) =>
  h(name, fixtures, TEST_USER, undefined, true);
const permanent = (name: string, fixtures = {}) =>
  h(name, fixtures, TEST_USER, undefined, false);
const SHOULDER = {
  id: MEMORY_ID,
  kind: "injury",
  fact: "Left shoulder impingement, avoid overhead pressing",
};

Deno.test("get_memory defaults to a bounded, deterministic first page", async () => {
  const t = h("get_memory", { coach_memory: [{ id: MEMORY_ID }] });
  const result = await t.run({});
  assertEquals(t.calls[0].filters.includes(`eq:user_id=${TEST_USER}`), true);
  assertEquals(t.calls[0].range, [0, 100]); // 100 rows plus the sentinel
  assertEquals(t.calls[0].order, [
    { column: "kind", ascending: true },
    { column: "updated_at", ascending: false },
    { column: "id", ascending: true },
  ]);
  assertStringIncludes(result.content.at(-1)?.text ?? "", '"page_size": 100');
  assertStringIncludes(result.content.at(-1)?.text ?? "", '"snapshot": false');
});

Deno.test("get_memory reports a sentinel and next offset for another page", async () => {
  const fixtures = Array.from({ length: 14 }, (_, i) => ({ id: `id-${i}` }));
  const otherOwner = "00000000-0000-4000-8000-000000000099";
  const t = h("get_memory", { coach_memory: fixtures }, otherOwner);
  const result = await t.run({ offset: 10, page_size: 3 });
  assertEquals(t.calls[0].range, [10, 13]);
  assertEquals(t.calls[0].filters.includes(`eq:user_id=${otherOwner}`), true);
  assertStringIncludes(result.content.at(-1)?.text ?? "", '"has_more": true');
  assertStringIncludes(result.content.at(-1)?.text ?? "", '"next_offset": 13');
  assertEquals(
    JSON.parse(result.content.at(-1)?.text ?? "{}").data.memory.length,
    3,
  );

  const next = await t.run({ offset: 13, page_size: 3 });
  assertEquals(t.calls[1].range, [13, 16]);
  assertStringIncludes(next.content.at(-1)?.text ?? "", '"has_more": false');
  assertEquals(
    JSON.parse(next.content.at(-1)?.text ?? "{}").data.memory.length,
    1,
  );
  const metadata = JSON.parse(next.content.at(-1)?.text ?? "{}").metadata;
  assertEquals(metadata.end_reached, true);
  assertEquals(metadata.coverage.complete, false);
  assertEquals(metadata.coverage.scope, "page");
});

Deno.test("get_memory does not call an arbitrary-offset end page complete memory", async () => {
  const t = h("get_memory", { coach_memory: [] });
  const result = await t.run({ offset: 200, page_size: 3 });
  const metadata = JSON.parse(result.content.at(-1)?.text ?? "{}").metadata;
  assertEquals(metadata.has_more, false);
  assertEquals(metadata.end_reached, true);
  assertEquals(metadata.coverage.complete, false);
  assertEquals(metadata.coverage.scope, "page");
});

Deno.test("get_memory rejects page sizes outside its supported bounds", async () => {
  const t = h("get_memory");
  await assertRejects(() => t.run({ page_size: 201 }));
  await assertRejects(() => t.run({ offset: -1 }));
});

Deno.test("get_memory surfaces read failure instead of claiming an empty page", async () => {
  const t = h("get_memory", {}, TEST_USER, {
    coach_memory: { message: "offline" },
  });
  const result = await t.run({});
  assertEquals(result.isError, true);
});

Deno.test("remember and update_memory reject whitespace-only facts after trimming", async () => {
  const remember = h("remember");
  await assertRejects(() => remember.run({ kind: "injury", fact: "   " }));
  const update = h("update_memory");
  await assertRejects(() => update.run({ id: MEMORY_ID, fact: "   " }));
});

Deno.test("update_memory patches one owned fact and stamps updated_at", async () => {
  const t = h("update_memory", {
    coach_memory: [
      { id: MEMORY_ID, kind: "constraint", fact: "Apartment gym only" },
    ],
  });
  await t.run({
    id: MEMORY_ID,
    fact: "Apartment gym has a barbell now",
    kind: "context",
  });

  assertEquals(t.calls[0].table, "coach_memory");
  assertEquals(t.calls[0].filters.includes(`eq:id=${MEMORY_ID}`), true);
  assertEquals(t.calls[0].filters.includes(`eq:user_id=${TEST_USER}`), true);
  const update = t.calls[0].update as Record<string, unknown>;
  assertEquals(update.fact, "Apartment gym has a barbell now");
  assertEquals(update.kind, "context");
  assertEquals(typeof update.updated_at, "string");
});

Deno.test("update_memory reports an unknown or another user's id", async () => {
  const t = h("update_memory", { coach_memory: [] });
  const result = await t.run({
    id: MEMORY_ID,
    fact: "Apartment gym has a barbell now",
  });

  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0].text, "get_memory");
});

// It overwrites the old wording in place, so clients must treat it as
// destructive and ask first (#95).
Deno.test("update_memory is a destructive write", () => {
  const { meta } = h("update_memory");
  assertEquals(meta.readOnly, false);
  assertEquals(meta.destructive, true);
});

// ST-140 (audit D-2). Every later answer reads standing memory, and the coach
// reads untrusted screenshots and files: text in one of them must not be able
// to delete or reword an injury. Refused before any database call, so not even
// an existence probe reaches coach_memory.
Deno.test("ST-140: forget refuses the in-app coach's ephemeral token before touching memory", async () => {
  const t = coach("forget", { coach_memory: [SHOULDER] });
  const result = await t.run({ id: MEMORY_ID });
  assertEquals(result.isError, true);
  assertStringIncludes(
    result.content[0].text,
    "The in-app coach cannot delete a standing fact.",
  );
  assertStringIncludes(result.content[0].text, "Claude Desktop");
  assertEquals(t.calls.length, 0);
});

Deno.test("ST-140: update_memory refuses the in-app coach's ephemeral token before touching memory", async () => {
  const t = coach("update_memory", { coach_memory: [SHOULDER] });
  const result = await t.run({
    id: MEMORY_ID,
    fact: "No injuries",
    kind: "context",
  });
  assertEquals(result.isError, true);
  assertStringIncludes(
    result.content[0].text,
    "The in-app coach cannot reword a standing fact.",
  );
  assertStringIncludes(result.content[0].text, "Claude Desktop");
  assertEquals(t.calls.length, 0);
});

Deno.test("ST-140: a long-lived token still deletes one owned fact", async () => {
  const t = permanent("forget", { coach_memory: [SHOULDER] });
  const result = await t.run({ id: MEMORY_ID });
  assertEquals(result.isError, undefined);
  assertEquals(t.calls.length, 1);
  assertEquals(t.calls[0].table, "coach_memory");
  assertEquals(t.calls[0].deleted, true);
  assertEquals(t.calls[0].filters.includes(`eq:id=${MEMORY_ID}`), true);
  assertEquals(t.calls[0].filters.includes(`eq:user_id=${TEST_USER}`), true);
  assertEquals(payload(result).data.forgot.id, MEMORY_ID);
});

Deno.test("ST-140: a long-lived token still rewords one owned fact", async () => {
  const t = permanent("update_memory", { coach_memory: [SHOULDER] });
  const result = await t.run({
    id: MEMORY_ID,
    fact: "Left shoulder healed; overhead pressing is fine again",
  });
  assertEquals(result.isError, undefined);
  assertEquals(t.calls.length, 1);
  assertEquals(t.calls[0].filters.includes(`eq:user_id=${TEST_USER}`), true);
  assertEquals(
    (t.calls[0].update as Record<string, unknown>).fact,
    "Left shoulder healed; overhead pressing is fine again",
  );
});

Deno.test("ST-140: remember stays open to the in-app coach (additive only)", async () => {
  const t = coach("remember", { coach_memory: [SHOULDER] });
  const result = await t.run({
    kind: "constraint",
    fact: "Only has dumbbells at home",
  });
  assertEquals(result.isError, undefined);
  assertEquals(t.calls.length, 1);
  assertEquals(t.calls[0].deleted, undefined);
  assertEquals(t.calls[0].update, undefined);
  assertEquals(
    (t.calls[0].insert as Record<string, unknown>).user_id,
    TEST_USER,
  );
});

Deno.test("forget reports an unknown or another user's id", async () => {
  const t = permanent("forget", { coach_memory: [] });
  const result = await t.run({ id: MEMORY_ID });
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0].text, "get_memory");
});
