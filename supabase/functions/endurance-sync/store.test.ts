// store.ts against a fake supabase-js: what it sends, not what Postgres does
// with it (validate-db and plan-confirm-race.test.mjs cover that).
import type { SupabaseClient } from "@supabase/supabase-js";
import { summaryRow } from "./ingest.ts";
import { supabaseStore } from "./store.ts";
import { assertEquals } from "./test_helpers.ts";

const row = summaryRow({
  activityId: 9,
  activityName: "Mine to rename",
  startTimeGMT: "2026-11-01 07:00:00",
  elapsedDuration: 3600,
  movingDuration: 4000,
  averageHR: 190,
  maxHR: 170,
})!;

Deno.test("attachFile goes through attach_activity_file (ST-56): measurements only, never the name or the row's identity", async () => {
  const calls: { fn: string; args: Record<string, unknown> }[] = [];
  let answer: unknown = true;
  const db = {
    rpc: (fn: string, args: Record<string, unknown>) => {
      calls.push({ fn, args });
      return Promise.resolve({ data: answer, error: null });
    },
  } as unknown as SupabaseClient;
  assertEquals(await supabaseStore(db).attachFile("u1", "a1", row), true);
  assertEquals(calls[0].fn, "attach_activity_file");
  assertEquals([calls[0].args.p_user_id, calls[0].args.p_activity_id], ["u1", "a1"]);
  const { name: _n, source: _s, external_id: _e, ...measurements } = row;
  assertEquals(calls[0].args.p_row, measurements);
  answer = false;
  assertEquals(await supabaseStore(db).attachFile("u1", "a1", row), false, "a row that already has a file");
});

Deno.test("attachFile throws on a database error rather than reading it as already attached", async () => {
  const db = { rpc: () => Promise.resolve({ data: null, error: { message: "deadlock" } }) } as unknown as SupabaseClient;
  const said = await supabaseStore(db).attachFile("u1", "a1", row).then(() => "resolved", (e) => (e as Error).message);
  assertEquals(said, "attach file: deadlock");
});

Deno.test("contradictory measurements reach Postgres as reported (ST-57): its trigger withholds them and keeps the record", () => {
  assertEquals([row.elapsed_s, row.moving_s, row.avg_hr, row.max_hr], [3600, 4000, 190, 170]);
});
