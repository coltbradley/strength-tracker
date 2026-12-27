// Each check in check-invariants.mjs fires on a bad fixture and passes a good
// one, and the real repository passes all of them.
import test from "node:test";
import assert from "node:assert/strict";
import {
  agentsDocProblems,
  appendOnlyPolicyViolations,
  changedAppliedMigrations,
  edgeWritesToPwaTables,
  planFrontMatterProblems,
  routeTableReads,
  runAll,
  screeningAnswerReads,
  sqlStatements,
} from "./check-invariants.mjs";

test("migrations: adding a file passes, editing/deleting/renaming fails", () => {
  assert.deepEqual(changedAppliedMigrations("A\tsupabase/migrations/20261207000000_new.sql\n"), []);
  assert.deepEqual(changedAppliedMigrations(""), []);
  const bad = changedAppliedMigrations(
    [
      "M\tsupabase/migrations/20260825120002_rls.sql",
      "D\tsupabase/migrations/20260905010000_drop.sql",
      "R100\tsupabase/migrations/a.sql\tsupabase/migrations/b.sql",
    ].join("\n"),
  );
  assert.equal(bad.length, 3);
  assert.match(bad[0], /^M .*_rls\.sql$/);
  assert.match(bad[2], /a\.sql -> .*b\.sql/);
});

test("edge writes: a write to any PWA-only table fails", () => {
  for (const verb of ["insert", "upsert", "update", "delete"]) {
    for (const table of ["sets", "sessions", "set_voids", "set_notes"]) {
      const text = `const r = await db\n  .from("${table}")\n  .${verb}({ reps: 5 })\n  .eq("id", id);`;
      const found = edgeWritesToPwaTables([{ path: "f.ts", text }]);
      assert.deepEqual(found, [`f.ts:2 ${table}.${verb}`], `${table}.${verb}`);
    }
  }
});

test("edge writes: reads, other tables and a later chain do not fire", () => {
  const text = [
    `const a = await db.from("sets").select("id").eq("user_id", u);`,
    `const b = await db.from("goals").upsert({ target: 1 });`,
    `const c = await db.from("sessions").select("*").limit(1); await db.from("coach_usage").update({ x: 1 });`,
  ].join("\n");
  assert.deepEqual(edgeWritesToPwaTables([{ path: "f.ts", text }]), []);
});

test("edge writes: extraction read markers are the one allowed update", () => {
  const ok = `await db.from("set_notes").update({ memory_extracted_at: now }).in("set_id", ids);`;
  assert.deepEqual(edgeWritesToPwaTables([{ path: "f.ts", text: ok }]), []);
  const mixed = `await db.from("sessions").update({ notes_memory_extracted_at: now, notes: "x" }).in("id", ids);`;
  assert.equal(edgeWritesToPwaTables([{ path: "f.ts", text: mixed }]).length, 1);
});

test("edge writes: raw SQL in a string fires, the same words in a comment do not", () => {
  assert.equal(
    edgeWritesToPwaTables([{ path: "f.ts", text: "const q = `insert into public.sets (id) values ($1)`;" }]).length,
    1,
  );
  assert.deepEqual(
    edgeWritesToPwaTables([{ path: "f.ts", text: "// we never update sets here\n/* delete from sessions */" }]),
    [],
  );
});

test("sqlStatements drops comments and dollar-quoted bodies", () => {
  const s = sqlStatements(`-- create policy x on sets for delete;\ncreate function f() returns void as $$ begin delete from sets; end $$ language plpgsql;\nselect 1;`);
  assert.equal(s.length, 2);
  assert.ok(!s.join(" ").includes("delete"));
});

test("policies: a delete/update/all policy on an append-only table fails", () => {
  const cases = [
    ["create policy sets_delete on sets for delete to authenticated using (true);", /sets\.sets_delete \(for delete/],
    ["create policy sv_upd on public.set_voids for update using (true);", /set_voids\.sv_upd/],
    ["create policy skips_any on session_skips using (true);", /session_skips\.skips_any \(for all/],
    ["create policy s_del on sessions\n  for delete to authenticated\n  using (user_id = auth.uid());", /sessions\.s_del/],
    ['create policy "Programs delete" on "programs" for delete using (true);', /programs\.programs delete/],
  ];
  for (const [sql, re] of cases) {
    const bad = appendOnlyPolicyViolations([{ name: "m.sql", sql }]);
    assert.equal(bad.length, 1, sql);
    assert.match(bad[0], re);
  }
});

test("policies: allowed shapes pass", () => {
  const sql = `
    create policy sets_select on sets for select using (true);
    create policy sets_insert on sets for insert with check (true);
    create policy sessions_update on sessions for update using (true);
    create policy bw_delete on bodyweight_log for delete using (true);
    create policy pw_delete_template on planned_workouts for delete using (is_template);
  `;
  assert.deepEqual(appendOnlyPolicyViolations([{ name: "m.sql", sql }]), []);
});

test("policies: screening_answers allows exactly its withdrawn-only delete policy (decision 7)", () => {
  const allowed = `create policy screening_answers_delete_withdrawn on screening_answers
    for delete to authenticated using (user_id = (select auth.uid()) and withdrawn_at is not null);`;
  assert.deepEqual(appendOnlyPolicyViolations([{ name: "m.sql", sql: allowed }]), []);
  for (const sql of [
    "create policy screening_answers_delete on screening_answers for delete to authenticated using (user_id = auth.uid());",
    "create policy screening_answers_all on public.screening_answers using (true);",
  ]) {
    const bad = appendOnlyPolicyViolations([{ name: "m.sql", sql }]);
    assert.equal(bad.length, 1, sql);
    assert.match(bad[0], /^screening_answers\./);
  }
  // Renaming the allowlisted policy is a new name, which is not allowed.
  const renamed = appendOnlyPolicyViolations([
    { name: "1.sql", sql: allowed },
    { name: "2.sql", sql: "alter policy screening_answers_delete_withdrawn on screening_answers rename to sa_delete;" },
  ]);
  assert.deepEqual(renamed, ["screening_answers.sa_delete (for delete, 1.sql)"]);
});

test("policies: a later drop clears it, a rename keeps it", () => {
  const created = { name: "1.sql", sql: "create policy programs_delete on programs for delete using (true);" };
  assert.deepEqual(
    appendOnlyPolicyViolations([created, { name: "2.sql", sql: "drop policy if exists programs_delete on public.programs;" }]),
    [],
  );
  const renamed = appendOnlyPolicyViolations([
    created,
    { name: "2.sql", sql: "alter policy programs_delete on programs rename to programs_remove;" },
  ]);
  assert.deepEqual(renamed, ["programs.programs_remove (for delete, 1.sql)"]);
});

test("AGENTS.md: over budget and missing paths fire", () => {
  const exists = (p) => p === "docs/decisions.md" || p === "scripts";
  assert.deepEqual(agentsDocProblems("see `docs/decisions.md` and `scripts/`", exists, 10), []);
  const p = agentsDocProblems("a b c d e `docs/gone.md` `node scripts/nope.mjs --x <y>`", exists, 3);
  assert.equal(p.length, 3);
  assert.match(p[0], /budget/);
  assert.match(p[1], /docs\/gone\.md/);
  assert.match(p[2], /scripts\/nope\.mjs/);
  assert.deepEqual(agentsDocProblems("`supabase/migrations/*.sql` `docs/rules/<topic>.md`", () => false, 10), []);
});

test("plan front matter: missing, wrong folder and dangling superseded_by fire", () => {
  const exists = (p) => p === "docs/x.md";
  const fm = (s, by) => `---\nstatus: ${s}\n${by ? `superseded_by: ${by}\n` : ""}---\n\n# T\n`;
  const ok = [
    { path: "docs/superpowers/plans/a.md", text: fm("active") },
    { path: "docs/superpowers/archive/plans/b.md", text: fm("done") },
    { path: "docs/superpowers/archive/specs/c.md", text: fm("superseded", "docs/x.md") },
  ];
  assert.deepEqual(planFrontMatterProblems(ok, exists), []);
  const bad = planFrontMatterProblems(
    [
      { path: "docs/superpowers/plans/n.md", text: "# no front matter\n" },
      { path: "docs/superpowers/plans/d.md", text: fm("done") },
      { path: "docs/superpowers/archive/plans/a.md", text: fm("active") },
      { path: "docs/superpowers/archive/plans/s.md", text: fm("superseded") },
      { path: "docs/superpowers/archive/plans/t.md", text: fm("superseded", "docs/missing.md") },
      { path: "docs/superpowers/plans/w.md", text: fm("wip") },
    ],
    exists,
  );
  assert.equal(bad.length, 6);
});

test("screening: an Edge Function naming the answers, or calling coach_safety outside the coach's context, fires", () => {
  const bad = screeningAnswerReads([
    { path: "supabase/functions/mcp-server/tools/x.ts", text: `db.client.from("screening_answers").select("*")` },
    { path: "supabase/functions/mcp-server/tools/y.ts", text: "const q = `select * from v_screening_answers`;" },
    { path: "supabase/functions/mcp-server/tools/z.ts", text: `await db.client.rpc("coach_safety", { p_user: id })` },
    { path: "supabase/functions/coach/index.ts", text: `await db.rpc("screening_referral", { p_user: id })` },
  ]);
  assert.deepEqual(bad, [
    "supabase/functions/mcp-server/tools/x.ts:1 screening_answers",
    "supabase/functions/mcp-server/tools/y.ts:1 v_screening_answers",
    "supabase/functions/mcp-server/tools/z.ts:1 coach_safety",
    "supabase/functions/coach/index.ts:1 screening_referral",
  ]);
});

test("screening: the coach's context read, and the words in a comment, pass", () => {
  assert.deepEqual(screeningAnswerReads([
    { path: "supabase/functions/coach/context.ts", text: `const r = await db.rpc("coach_safety", { p_user: userId });` },
    { path: "supabase/functions/mcp-server/tools/w.ts", text: "// never reads screening_answers\n/* nor coach_safety */" },
  ]), []);
});

test("routes: an MCP tool or the coach naming activity_routes fires; endurance-sync and comments pass (ST-178)", () => {
  const bad = routeTableReads([
    { path: "supabase/functions/mcp-server/tools/endurance.ts", text: `await db.client.from("activity_routes").select("segments")` },
    { path: "supabase/functions/coach/context.ts", text: "const sql = `select * from public.activity_routes`;" },
    { path: "supabase/functions/push-alerts/index.ts", text: `\n\nrpc("x", { t: "activity_routes" })` },
    { path: "supabase/functions/mcp-server/tools/endurance.ts", text: `from("v_ski_legs"), from("v_ski_days"), from("activity_ski_legs")` },
  ]);
  assert.deepEqual(bad, [
    "supabase/functions/mcp-server/tools/endurance.ts:1 activity_routes",
    "supabase/functions/coach/context.ts:1 activity_routes",
    "supabase/functions/push-alerts/index.ts:3 activity_routes",
    ...["v_ski_legs", "v_ski_days", "activity_ski_legs"].map((t) => `supabase/functions/mcp-server/tools/endurance.ts:1 ${t}`),
  ]);
  assert.deepEqual(routeTableReads([
    { path: "supabase/functions/endurance-sync/store.ts", text: `await db.from("activity_routes").upsert(row)` },
    { path: "supabase/functions/mcp-server/tools/w.ts", text: "// activity_routes is never read here\n/* activity_routes */" },
    { path: "supabase/functions/mcp-server/tools/v.ts", text: `from("activity_routes_x")` },
  ]), []);
});

test("the repository passes every check", () => {
  const lines = [];
  const failures = runAll({ log: (l) => lines.push(l) });
  assert.deepEqual(failures, [], lines.join("\n"));
});
