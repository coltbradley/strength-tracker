// The window get_volume actually asks the database for.
//
// The tool computes a floor on `week_start` and hands it to PostgREST, so the
// thing worth pinning is not the rows that come back (there is no database
// here) but the FILTER that goes out: the coach asking "the last four weeks"
// should narrow the query, not read a whole history and throw most of it away,
// and a caller who names an absolute `since` must not have it silently clipped
// back to the twelve-week default that used to live in the schema.
//
// No port, no network and no Supabase: the client is a recorder that captures
// the chained calls, in the same spirit as lib/protocol.test.ts calling the
// handler directly.
//
//   deno test --allow-env --allow-net tools/get_volume.test.ts

import { assertEquals, assertStringIncludes } from "jsr:@std/assert@^1";
import { z } from "zod";
import type { Db } from "../lib/db.ts";
import type { RequestContext } from "../lib/errors.ts";
import { registerGetVolume } from "./get_volume.ts";

const USER = "00000000-0000-4000-8000-000000000001";

/** One PostgREST call, as the tool built it. */
interface Recorded {
  table: string;
  columns: string;
  /** `op:column=value`, in the order the tool chained them. */
  filters: string[];
  limit: number | null;
  range: [number, number] | null;
  order: { column: string; ascending: boolean }[];
}

/** The chainable, awaitable stand-in for a PostgREST query builder. */
class FakeQuery {
  constructor(
    private readonly rec: Recorded,
    private readonly rows: Record<string, unknown>[],
    private readonly failFrom?: number,
  ) {}
  select(columns: string) {
    this.rec.columns = columns;
    return this;
  }
  eq(column: string, value: unknown) {
    this.rec.filters.push(`eq:${column}=${value}`);
    return this;
  }
  gte(column: string, value: unknown) {
    this.rec.filters.push(`gte:${column}=${value}`);
    return this;
  }
  order(column: string, opts: { ascending?: boolean } = {}) {
    this.rec.order.push({ column, ascending: opts.ascending !== false });
    return this;
  }
  limit(n: number) {
    this.rec.limit = n;
    return this;
  }
  range(from: number, to: number) {
    this.rec.range = [from, to];
    return this;
  }
  // Awaited by must(); a query that was never awaited is a query the tool
  // forgot to run, and would show up as a missing recording.
  then(resolve: (r: { data: unknown[]; error: { message: string } | null }) => unknown) {
    if (this.failFrom !== undefined && this.rec.range?.[0] === this.failFrom)
      return Promise.resolve({ data: [], error: { message: "later page failed" } }).then(resolve);
    const filtered = this.rows.filter((row) => this.rec.filters.every((filter) => {
      const [operation, ...rest] = filter.split(":");
      const [column, value] = rest.join(":").split("=");
      return operation === "eq" ? String(row[column]) === value : String(row[column]) >= value;
    })).sort((a, b) => {
      for (const { column, ascending } of this.rec.order) {
        const comparison = String(a[column]).localeCompare(String(b[column]));
        if (comparison) return ascending ? comparison : -comparison;
      }
      return 0;
    });
    const from = this.rec.range?.[0] ?? 0;
    const requested = this.rec.range ? this.rec.range[1] - from + 1 : this.rec.limit ?? 1000;
    return Promise.resolve({ data: filtered.slice(from, from + Math.min(requested, 1000)), error: null }).then(resolve);
  }
}

interface ToolResult {
  isError?: boolean;
  content: { type: string; text: string }[];
}

/**
 * Register the tool against a recorder and hand back a caller. Arguments are
 * parsed through the tool's OWN inputSchema first, so the zod layer (which is
 * where `weeks` stopped carrying a default) is part of what is under test
 * rather than something the test quietly bypasses.
 */
function harness(tz = "UTC", ownerId: string = USER, rows: Record<string, unknown>[] = [], failFrom?: number) {
  const calls: Recorded[] = [];
  const client = {
    from(table: string) {
      const rec: Recorded = { table, columns: "", filters: [], limit: null, range: null, order: [] };
      calls.push(rec);
      return new FakeQuery(rec, rows, failFrom);
    },
    // The lookback is counted back from the LIFTER's today, so the tool asks
    // the database for their timezone first. appTz caches per ownerId at
    // module scope, which is why a test wanting a different zone passes a
    // different owner rather than expecting a second answer for the same one.
    rpc(_fn: string, _args: unknown) {
      return Promise.resolve({ data: tz, error: null });
    },
  };
  const db = { client, ownerId } as unknown as Db;
  const ctx: RequestContext = { requestId: "test-request" };

  let schema: z.ZodTypeAny | null = null;
  let handler: ((args: Record<string, unknown>) => Promise<ToolResult>) | null =
    null;
  const server = {
    registerTool(
      name: string,
      config: { inputSchema: z.ZodRawShape },
      fn: (args: Record<string, unknown>) => Promise<ToolResult>,
    ) {
      if (name !== "get_volume") return;
      schema = z.object(config.inputSchema);
      handler = fn;
    },
    // deno-lint-ignore no-explicit-any
  } as any;

  registerGetVolume(server, db, ctx);
  if (schema === null || handler === null) {
    throw new Error("get_volume did not register");
  }
  const parse = schema as z.ZodTypeAny;
  const call = handler as (
    args: Record<string, unknown>,
  ) => Promise<ToolResult>;

  return {
    calls,
    async run(args: Record<string, unknown>): Promise<ToolResult> {
      return await call(parse.parse(args) as Record<string, unknown>);
    },
  };
}

/** Today's calendar date in a zone, computed independently of the tool. */
function todayIn(tz: string): string {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: tz,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(new Date());
}

/** The floor the tool should compute for a lookback of n weeks in a zone. */
function weeksAgo(n: number, tz = "UTC"): string {
  const d = new Date(`${todayIn(tz)}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() - n * 7);
  return d.toISOString().slice(0, 10);
}

function gteOn(rec: Recorded, column: string): string {
  const hit = rec.filters.find((f) => f.startsWith(`gte:${column}=`));
  if (hit === undefined) {
    throw new Error(`no gte on ${column}; filters were ${rec.filters}`);
  }
  return hit.slice(`gte:${column}=`.length);
}

function payload(res: ToolResult): {
  metadata: { since: string; count: number };
  data: { weeks: Record<string, unknown>[] };
} {
  return JSON.parse(res.content[res.content.length - 1].text);
}

const volumeRows = (count: number) => Array.from({ length: count }, (_, i) => ({
  user_id: USER, exercise_id: `exercise_${String(i).padStart(4, "0")}`,
  week_start: "2026-09-28", working_sets: 3, tonnage_kg: i + 1,
})).reverse();

Deno.test("volume returns every exercise-week past the server row cap with stable ties", async () => {
  const rows = volumeRows(1305);
  const h = harness("UTC", USER, [...rows, { ...rows[0], user_id: "another-owner" }]);
  const result = payload(await h.run({ since: "2026-01-01" }));
  assertEquals(result.metadata.count, 1305);
  assertEquals(result.data.weeks.map((row) => row.exercise_id), [...rows].reverse().map((row) => row.exercise_id));
  assertEquals(h.calls.map((call) => call.range), [[0, 999], [1000, 1999]]);
  for (const call of h.calls) {
    assertEquals(call.filters.includes(`eq:user_id=${USER}`), true);
    assertEquals(call.order, [{ column: "week_start", ascending: false }, { column: "exercise_id", ascending: true }]);
  }
});

Deno.test("an exact full volume page checks for the next page, and keeps exercise filtering", async () => {
  const rows = volumeRows(1000).map((row, i) => ({ ...row, exercise_id: "Barbell_Squat", week_start: new Date(Date.UTC(2000, 0, 3 + i * 7)).toISOString().slice(0, 10) }));
  const h = harness("UTC", USER, rows);
  const result = payload(await h.run({ since: "1999-01-01", exercise_id: "Barbell_Squat" }));
  assertEquals(result.metadata.count, 1000);
  assertEquals(h.calls.length, 2);
  assertEquals(h.calls.every((call) => call.filters.includes("eq:exercise_id=Barbell_Squat")), true);
});

Deno.test("a later volume page failure is an error rather than a complete partial answer", async () => {
  const h = harness("UTC", USER, volumeRows(1305), 1000);
  const result = await h.run({ since: "2026-01-01" });
  assertEquals(result.isError, true);
  assertStringIncludes(result.content[0].text, "Unexpected server error");
  assertEquals(result.content[0].text.includes('"weeks"'), false);
});

Deno.test("no since: the twelve-week default, unchanged", async () => {
  // The behaviour every existing caller has. `since` is additive or it is a
  // silent change to every volume answer already being given.
  const h = harness();
  const res = await h.run({});
  assertEquals(res.isError, undefined);
  assertEquals(h.calls.length, 1);
  assertEquals(h.calls[0].table, "v_weekly_volume");
  assertEquals(h.calls[0].filters[0], `eq:user_id=${USER}`);
  assertEquals(gteOn(h.calls[0], "week_start"), weeksAgo(12));
  assertEquals(h.calls[0].limit, null);
  assertEquals(h.calls[0].range, [0, 999]);
  assertEquals(payload(res).metadata.since, weeksAgo(12));
});

Deno.test("no since: an explicit weeks still sets the floor", async () => {
  const h = harness();
  await h.run({ weeks: 4 });
  assertEquals(gteOn(h.calls[0], "week_start"), weeksAgo(4));
});

Deno.test("since narrows the query instead of the answer", async () => {
  // The point of the parameter: the filter goes to Postgres. A tool that
  // fetched everything and sliced it here would pass a rows assertion and
  // still be the bug.
  const h = harness();
  const res = await h.run({ since: "2026-08-03" });
  assertEquals(gteOn(h.calls[0], "week_start"), "2026-08-03");
  assertEquals(payload(res).metadata.since, "2026-08-03");
});

Deno.test("a since older than twelve weeks is not clipped back", async () => {
  // The reason `weeks` lost its zod default. With one, this asked for January
  // and got twelve weeks, with nothing in the answer to say so.
  const h = harness();
  await h.run({ since: "2026-01-01" });
  assertEquals(gteOn(h.calls[0], "week_start"), "2026-01-01");
});

Deno.test("both bounds: the later one wins", async () => {
  // They are floors on the same column, so naming both asks for both.
  const h = harness();
  await h.run({ since: "2026-01-01", weeks: 2 });
  assertEquals(gteOn(h.calls[0], "week_start"), weeksAgo(2));

  const h2 = harness();
  await h2.run({ since: "2099-01-01", weeks: 52 });
  assertEquals(gteOn(h2.calls[0], "week_start"), "2099-01-01");
});

Deno.test("exercise_id still narrows alongside a since", async () => {
  const h = harness();
  await h.run({ since: "2026-08-03", exercise_id: "Barbell_Squat" });
  assertEquals(
    h.calls[0].filters.includes("eq:exercise_id=Barbell_Squat"),
    true,
  );
});

Deno.test(
  "a malformed since is refused by name, and asks for nothing",
  async () => {
    // assertIsoDate throws a ToolError, which guard() turns into a message the
    // model can act on. The alternative is an opaque Postgres 400 arriving as
    // "Unexpected server error", which tells the caller nothing about which
    // argument to fix.
    for (const bad of ["2026-02-30", "not-a-date", "08/03/2026", "2026-8-3"]) {
      const h = harness();
      const res = await h.run({ since: bad });
      assertEquals(res.isError, true, `accepted ${bad}`);
      assertStringIncludes(res.content[0].text, "since");
      assertStringIncludes(res.content[0].text, bad);
      // And it fails BEFORE the query: a bad date must not become a filter.
      assertEquals(h.calls.length, 0);
    }
  },
);

Deno.test(
  "the lookback is counted from the lifter's today, not the server's",
  async () => {
    // Both ends of this comparison are calendar dates in the lifter's zone:
    // week_start is bucketed with app_tz(user_id) in SQL. Counting the floor
    // from a UTC clock puts one end in a different calendar, and the two
    // disagree for the hours either side of local midnight -- which for a
    // Sunday-evening question in Los Angeles is a whole extra week.
    const LA = "America/Los_Angeles";
    const h = harness(LA, "00000000-0000-4000-8000-0000000000la".replace(
      "la",
      "02",
    ));
    await h.run({});
    assertEquals(gteOn(h.calls[0], "week_start"), weeksAgo(12, LA));
  },
);
