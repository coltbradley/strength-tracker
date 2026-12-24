// Regression coverage for the "today" rule (audit finding a.1).
//
// The MCP server's calendar day must equal Postgres
// `(now() at time zone app_tz())::date`. This half pins the TypeScript
// formatter; the SQL half is pinned in scripts/validate-db.mjs, which asserts
// the same instants against the real migrations. Both files use the instant
// 2026-08-27T02:30:00Z (19:30 the previous day in America/Los_Angeles) -- if
// you change it in one, change it in the other.
//
//   deno test lib/dates.test.ts

import { assertEquals, assertRejects, assertThrows } from "jsr:@std/assert@^1";
import type { Db } from "./db.ts";
import { appTz, assertIsoDate, isoDateInTz, todayIso } from "./dates.ts";
import { ToolError } from "./errors.ts";

Deno.test("isoDateInTz: evening west of UTC stays on the local day", () => {
  // The bug: UTC said 2026-08-27, the lifter and the database said 2026-08-26.
  const instant = new Date("2026-08-27T02:30:00Z");
  assertEquals(isoDateInTz(instant, "America/Los_Angeles"), "2026-08-26");
  assertEquals(isoDateInTz(instant, "UTC"), "2026-08-27");
});

Deno.test("isoDateInTz: morning east of UTC is already the next day", () => {
  // The mirror-image failure, for a lifter who moves the config east.
  const instant = new Date("2026-08-26T23:30:00Z");
  assertEquals(isoDateInTz(instant, "Asia/Tokyo"), "2026-08-27");
  assertEquals(isoDateInTz(instant, "UTC"), "2026-08-26");
});

Deno.test("isoDateInTz: zero-padded and never locale-formatted", () => {
  const instant = new Date("2026-01-05T12:00:00Z");
  assertEquals(isoDateInTz(instant, "UTC"), "2026-01-05");
  // A US locale would render this 1/5/2026; formatToParts must not leak that.
  assertEquals(/^\d{4}-\d{2}-\d{2}$/.test(isoDateInTz(instant, "UTC")), true);
});

Deno.test("isoDateInTz: DST boundary in the configured zone", () => {
  // 2026-11-01 01:30 PDT -> PST transition. Both sides of it are Nov 1 local.
  assertEquals(
    isoDateInTz(new Date("2026-11-01T08:30:00Z"), "America/Los_Angeles"),
    "2026-11-01",
  );
  assertEquals(
    isoDateInTz(new Date("2026-11-01T09:30:00Z"), "America/Los_Angeles"),
    "2026-11-01",
  );
});

Deno.test("isoDateInTz: an unusable stored zone fails loudly", () => {
  // Never degrade to UTC: a silent fallback is the defect being fixed.
  const err = assertThrows(
    () => isoDateInTz(new Date(), "Mars/Olympus_Mons"),
    Error,
    "Mars/Olympus_Mons",
  ) as Error;
  // Since multi-user a zone can come from either place, and the message has to
  // name BOTH or it sends the reader to fix the wrong row.
  assertEquals(err.message.includes("user_config"), true);
  assertEquals(err.message.includes("app_config"), true);
});

Deno.test("assertIsoDate: accepts real dates, rejects impossible ones", () => {
  assertEquals(assertIsoDate("2026-02-28", "effective_date"), "2026-02-28");
  for (const bad of ["2026-02-30", "2026-13-01", "26-01-01", "2026/01/01"]) {
    assertThrows(() => assertIsoDate(bad, "effective_date"), ToolError);
  }
});

// ---------------------------------------------------------------------------
// BE-037 (ST-37): how long a resolved timezone is trusted, and for whom.
//
// The zone is cached for ONE REQUEST: lib/handler.ts builds a fresh Db handle
// per POST (dbFor), and appTz keys its cache by that handle. The bound is
// therefore "the next request": a committed change to user_config.tz or the
// app_config default is used by every request that starts after it. Each test
// below builds handles the way dbFor does, a new object per request sharing
// one service client, and uses its own owner ids, so nothing here leans on
// what another test left in a cache.

/**
 * A fake service client whose app_tz answers from a mutable per-user table,
 * the way the SQL function reads user_config. `fail` queues errors returned
 * before the next real answer.
 */
function zoneServer(zones: Record<string, string | null>) {
  const calls: string[] = [];
  const fail: { message: string; code?: string }[] = [];
  const client = {
    rpc(fn: string, args: { p_user_id: string }) {
      assertEquals(fn, "app_tz");
      calls.push(args.p_user_id);
      const error = fail.shift();
      if (error) return Promise.resolve({ data: null, error });
      return Promise.resolve({ data: zones[args.p_user_id] ?? null, error: null });
    },
  };
  /** One request's handle, as dbFor builds it: a new object, a shared client. */
  const request = (ownerId: string) => ({ client, ownerId }) as unknown as Db;
  return { zones, calls, fail, request };
}

const ALICE = "37000000-0000-4000-8000-00000000a11c";
const BOB = "37000000-0000-4000-8000-000000000b0b";

Deno.test("BE-037: two users never share a cache entry", async () => {
  const s = zoneServer({ [ALICE]: "America/Los_Angeles", [BOB]: "Asia/Tokyo" });
  // Interleaved, in one isolate, through one client: the shape that leaked
  // when the Db handle itself was cached.
  const a = s.request(ALICE);
  const b = s.request(BOB);
  assertEquals(await appTz(a), "America/Los_Angeles");
  assertEquals(await appTz(b), "Asia/Tokyo");
  assertEquals(await appTz(a), "America/Los_Angeles");
  assertEquals(await appTz(b), "Asia/Tokyo");
  // Each read asked for its own owner, once per handle.
  assertEquals(s.calls, [ALICE, BOB]);
});

Deno.test("BE-037: a handle whose owner changed is never answered from the old owner's entry", async () => {
  const owner = "37000000-0000-4000-8000-0000000000c1";
  const other = "37000000-0000-4000-8000-0000000000c2";
  const s = zoneServer({ [owner]: "Europe/London", [other]: "Australia/Sydney" });
  const db = s.request(owner);
  assertEquals(await appTz(db), "Europe/London");
  // The server never does this (a handle is built once per request), but if a
  // handle were ever re-pointed, the entry it carries must not answer for the
  // new owner.
  (db as { ownerId: string }).ownerId = other;
  assertEquals(await appTz(db), "Australia/Sydney");
  assertEquals(s.calls, [owner, other]);
});

Deno.test("BE-037: a changed app_tz is used by the next request", async () => {
  const owner = "37000000-0000-4000-8000-0000000000d1";
  const s = zoneServer({ [owner]: "UTC" });
  const first = s.request(owner);
  assertEquals(await appTz(first), "UTC");
  // The lifter moves: user_config.tz changes and commits.
  s.zones[owner] = "America/Los_Angeles";
  // The request already running keeps the zone it read: one tool call never
  // mixes two zones.
  assertEquals(await appTz(first), "UTC");
  // The next request for the same user sees the change. Before BE-037 this
  // answered UTC until the isolate's next cold start.
  const second = s.request(owner);
  assertEquals(await appTz(second), "America/Los_Angeles");
  assertEquals(s.calls, [owner, owner]);
});

Deno.test("BE-037: one request reads the zone once, concurrent callers included", async () => {
  const owner = "37000000-0000-4000-8000-0000000000e1";
  const s = zoneServer({ [owner]: "Asia/Tokyo" });
  const db = s.request(owner);
  const [a, b, today] = await Promise.all([appTz(db), appTz(db), todayIso(db)]);
  assertEquals([a, b], ["Asia/Tokyo", "Asia/Tokyo"]);
  assertEquals(today, isoDateInTz(new Date(), "Asia/Tokyo"));
  await todayIso(db);
  assertEquals(s.calls.length, 1);
});

Deno.test("BE-037: a failed read is not cached; the same request reads again", async () => {
  const owner = "37000000-0000-4000-8000-0000000000f1";
  const s = zoneServer({ [owner]: "Europe/Berlin" });
  s.fail.push({ message: "connection reset", code: "08006" });
  const db = s.request(owner);
  await assertRejects(() => appTz(db), Error, "resolve app_tz for user");
  assertEquals(await appTz(db), "Europe/Berlin");
  assertEquals(s.calls.length, 2);
});

Deno.test("BE-037: an unusable zone is not cached", async () => {
  const owner = "37000000-0000-4000-8000-0000000000f2";
  const s = zoneServer({ [owner]: "Mars/Olympus_Mons" });
  const db = s.request(owner);
  await assertRejects(() => appTz(db), Error, "Mars/Olympus_Mons");
  s.zones[owner] = "Europe/Berlin"; // the row is fixed
  assertEquals(await appTz(db), "Europe/Berlin");
});

Deno.test("BE-037: a missing row is UTC, as app_tz's coalesce is", async () => {
  const s = zoneServer({});
  assertEquals(await appTz(s.request("37000000-0000-4000-8000-0000000000f3")), "UTC");
});
