// Every column the code SELECTs must exist.
//
// get_program shipped selecting `programs.starts_on`, a column that has never
// existed. Nothing caught it: it typechecks (PostgREST select strings are just
// strings), the tool registers fine, and the failure only appears when someone
// actually calls that tool — which the connector smoke test did not, because
// it exercised a different one.
//
// So: parse every `.from("relation")` / `.select("a,b,c")` pair out of the MCP
// tools and the PWA data layer, stand the real schema up in PGlite, and check
// each column against it. Embedded selects (`planned_workouts(label)`) and
// aggregate forms are skipped — they are PostgREST syntax, not column lists.

import { readFileSync, readdirSync } from "node:fs";
import { readdir, readFile } from "node:fs/promises";
import { join } from "node:path";
import { PGlite } from "@electric-sql/pglite";
import { swiftConstants, swiftPairs } from "./lib/swift-selects.mjs";

const ROOT = new URL("..", import.meta.url).pathname;

/** The real migration chain, in PGlite — same approach as validate-db.mjs. */
async function standUpSchema(db) {
  await db.exec(`
    create schema auth;
    create table auth.users (id uuid primary key, email text);
    create function auth.uid() returns uuid
      language sql stable
      as $$ select nullif(current_setting('app.user_id', true), '')::uuid $$;
    create role authenticated login;
    create role anon login;
    create role service_role nologin bypassrls;
  `);
  const dir = join(ROOT, "supabase", "migrations");
  const files = (await readdir(dir)).filter((f) => f.endsWith(".sql")).sort();
  for (const f of files) await db.exec(await readFile(join(dir, f), "utf8"));
}

const FILES = [
  ...readdirSync(join(ROOT, "supabase/functions/mcp-server/tools"))
    .filter((f) => f.endsWith(".ts") && !f.endsWith(".test.ts"))
    .map((f) => join("supabase/functions/mcp-server/tools", f)),
  // Shared readers under lib/ select too (prescriptions.ts, lastTime.ts): a
  // column that only a tool file can misname is not the only kind.
  ...readdirSync(join(ROOT, "supabase/functions/mcp-server/lib"))
    .filter((f) => f.endsWith(".ts") && !f.endsWith(".test.ts"))
    .map((f) => join("supabase/functions/mcp-server/lib", f)),
  // The endurance function selects from `activities` and the credential store;
  // it is a reader like any other and a misnamed column there fails a sync
  // rather than a screen, which is harder to notice, not easier.
  ...readdirSync(join(ROOT, "supabase/functions/endurance-sync"))
    .filter((f) => f.endsWith(".ts") && !f.endsWith(".test.ts"))
    .map((f) => join("supabase/functions/endurance-sync", f)),
  // The coach function builds the per-turn context block from the database
  // (ST-88 step 9); every section is a select that must name real columns.
  ...readdirSync(join(ROOT, "supabase/functions/coach"))
    .filter((f) => f.endsWith(".ts") && !f.endsWith(".test.ts"))
    .map((f) => join("supabase/functions/coach", f)),
  "pwa/src/lib/data.ts",
  "pwa/src/lib/coach.ts",
  "pwa/src/lib/adaptationProposals.ts",
  "pwa/src/lib/review.ts",
  // Subjective capture and the coach switch read too. This list is hand-kept,
  // which means it silently stops covering anything nobody remembers to add —
  // the endurance layer merged with none of its readers named here.
  "pwa/src/lib/checkins.ts",
  "pwa/src/lib/coachAccess.ts",
  "pwa/src/lib/sessionHistory.ts",
  "pwa/src/lib/export.ts",
  "pwa/src/lib/prescriptionCopy.ts",
];

/**
 * String-literal column lists declared as constants (`const SET_COLUMNS =
 * "a,b"`), so a `.select(SET_COLUMNS)` is checked like a literal one. Names are
 * resolved in the selecting file first, then across every scanned file, which
 * covers a list exported from one module and selected in another
 * (PRESCRIPTION_COPY_COLUMNS). Without this, moving a literal into a shared
 * constant silently drops it from the check.
 */
function constantsOf(source) {
  const out = new Map();
  const re = /(?:export\s+)?const\s+([A-Z][A-Z0-9_]*)\s*=\s*"([^"]*)"/g;
  let m;
  while ((m = re.exec(source)) !== null) out.set(m[1], m[2]);
  return out;
}

/**
 * `.from("x")` … `.select("a, b")` within the same statement.
 *
 * Deliberately simple: it looks for a `.from(...)` and takes the next
 * `.select(...)` after it. A false pair would only ever cause a spurious
 * failure, which is cheap to notice, unlike the silent one this exists to stop.
 */
function pairs(source, local = new Map(), global = new Map()) {
  const out = [];
  // The gap must not contain another `.from(` or the pair spans two
  // statements and the columns get checked against the wrong relation.
  const re =
    /\.from\(\s*"([a-z_0-9]+)"\s*\)((?:(?!\.from\()[\s\S]){0,900}?)\.select\(\s*([\s\S]*?)\)/g;
  let m;
  while ((m = re.exec(source)) !== null) {
    const [, relation, , rawArg] = m;
    // Only literal strings; a built-up variable is not checkable here.
    // The first argument is the PostgREST column list. Other string literals
    // belong to options (for example `{ count: "exact" }`) and are not
    // column names.
    const name = rawArg.match(/^\s*([A-Z][A-Z0-9_]*)\s*(?:,|$)/)?.[1];
    const literal =
      rawArg.match(/^\s*"([^"]*)"/)?.[1] ??
      (name ? (local.get(name) ?? global.get(name) ?? "") : "");
    if (!literal.trim()) continue;
    if (literal.includes("*")) continue;
    out.push({ relation, columns: literal });
  }
  return out;
}

const SWIFT_READS = join(ROOT, "native/StrengthUI/Sources/StrengthReads");
const SWIFT_FILES = readdirSync(SWIFT_READS)
  .filter((f) => f.startsWith("PostgREST") && f.endsWith(".swift"))
  .map((f) => join("native/StrengthUI/Sources/StrengthReads", f));

function columnsOf(list) {
  return list
    .split(",")
    .map((c) => c.trim())
    .filter(Boolean)
    // `planned_workouts(label)` is an embedded resource, `id.count()` an
    // aggregate — neither is a column on the parent relation.
    .filter((c) => !c.includes("(") && !c.includes(")"));
}

const db = new PGlite();
await standUpSchema(db);

const known = new Map();
const rows = await db.query(`
  select table_name, column_name from information_schema.columns
  where table_schema = 'public'
`);
for (const r of rows.rows) {
  if (!known.has(r.table_name)) known.set(r.table_name, new Set());
  known.get(r.table_name).add(r.column_name);
}
const results = await db.query(`
  select 'rpc/' || p.proname as name, a.name as column_name
  from pg_proc p cross join lateral unnest(p.proargnames, p.proargmodes) as a(name, mode)
  where p.pronamespace = 'public'::regnamespace and a.mode = 't'
`);
for (const r of results.rows) {
  if (!known.has(r.name)) known.set(r.name, new Set());
  known.get(r.name).add(r.column_name);
}

let failures = 0;
let checked = 0;
const sources = new Map(
  [...FILES, ...SWIFT_FILES].map((file) => [file, readFileSync(join(ROOT, file), "utf8")]),
);
const allConstants = new Map();
for (const source of sources.values()) {
  for (const [k, v] of constantsOf(source)) allConstants.set(k, v);
}
const nativeConstants = swiftConstants(SWIFT_FILES.map((f) => sources.get(f)));
for (const [file, source] of sources) {
  const swift = file.endsWith(".swift");
  const { found, selects } = swift
    ? swiftPairs(source, nativeConstants)
    : { found: pairs(source, constantsOf(source), allConstants), selects: 0 };
  if (swift && (found.length !== selects || found.some((p) => !p.columns))) {
    console.log(`  FAIL  ${file}: ${selects} selects, ${found.filter((p) => p.columns).length} readable by this check`);
    failures += 1;
  }
  for (const { relation, columns } of found) {
    const cols = known.get(relation);
    if (!cols) {
      console.log(`  FAIL  ${file}: unknown relation "${relation}"`);
      failures += 1;
      continue;
    }
    for (const c of columnsOf(columns)) {
      checked += 1;
      if (!cols.has(c)) {
        console.log(`  FAIL  ${file}: ${relation} has no column "${c}"`);
        failures += 1;
      }
    }
  }
}

/**
 * The native Today and Week screens decode the JSON `training_picture_today`
 * builds, and no select string names its keys. So: the function must take the
 * argument the client sends, and every key TrainingPicture.swift decodes must be
 * one the function (or the verdict function it calls) writes as a literal.
 */
{
  const file = "native/StrengthUI/Sources/StrengthReads/TrainingPicture.swift";
  const { rows: [fn] } = await db.query(`
    select (select proargnames from pg_proc
             where proname = 'training_picture_today' and pronamespace = 'public'::regnamespace) as args,
           string_agg(prosrc, E'\\n') as body
      from pg_proc
     where pronamespace = 'public'::regnamespace
       and proname in ('training_picture_today', 'training_picture_verdict')`);
  const callers = [...sources].filter(([f, s]) => f.endsWith(".swift") && s.includes("rpc/training_picture_today"));
  if (!callers.length || !callers.every(([, s]) => s.includes('"p_user"')) || !fn.args?.includes("p_user")) {
    console.log(`  FAIL  training_picture_today(p_user) and its native caller do not agree`);
    failures += 1;
  }
  const cases = [...readFileSync(join(ROOT, file), "utf8").matchAll(/enum CodingKeys: String, CodingKey \{([^}]*)\}/g)]
    .flatMap((m) => [...m[1].matchAll(/case ([^\n]*)/g)])
    .flatMap((m) => m[1].split(","));
  const keys = new Set(cases.map((c) => c.match(/"([^"]+)"/)?.[1] ?? c.trim()));
  if (keys.size < 40) {
    console.log(`  FAIL  ${file}: only ${keys.size} coding keys readable by this check`);
    failures += 1;
  }
  for (const key of keys) {
    checked += 1;
    if (!fn.body?.includes(`'${key}'`)) {
      console.log(`  FAIL  ${file}: training_picture_today writes no key "${key}"`);
      failures += 1;
    }
  }
}

/**
 * The Season and Zones screens decode JSON too. Every key those two files name
 * must be one the server's functions write (`'key'`), or, for a condition's
 * parameters, one the gate catalogue defines (`"key"`), and the native caller
 * must send the arguments the function takes.
 */
for (const { file, fn, args, bodies, least } of [
  { file: "PhaseGates.swift", fn: "evaluate_phase_gates", args: ["p_user", "p_phase_id"], least: 25,
    bodies: ["evaluate_phase_gates", "evaluate_gate", "exit_gate_catalogue"] },
  { file: "AthleteZones.swift", fn: "zone_set_zones", args: ["p_user"], least: 10,
    bodies: ["zone_set_zones", "gr_hr_zones", "gr_zones", "gr_verdict"] },
  { file: "ZoneWrites.swift", fn: "zone_set_timeline", args: ["p_user"], least: 10, bodies: ["zone_set_timeline", "zone_set_zones_on"] },
  { file: "ThresholdOpinions.swift", fn: "threshold_opinions", args: ["p_user"], least: 6, bodies: ["threshold_opinions"] },
  // Arguments only: it answers with nothing the app reads.
  { file: null, fn: "set_zone_sets", args: ["p_sets", "p_starts_on"], bodies: [] },
  { file: null, fn: "answer_zone_proposal", args: ["p_id", "p_takes"], bodies: [] },
]) {
  const { rows: [row] } = await db.query(`
    select (select proargnames from pg_proc
             where proname = $1 and pronamespace = 'public'::regnamespace) as args,
           (select string_agg(prosrc, E'\n') from pg_proc
             where pronamespace = 'public'::regnamespace and proname = any($2)) as body`, [fn, bodies]);
  const callers = [...sources].filter(([f, s]) => f.endsWith(".swift") && s.includes(`"rpc/${fn}"`));
  if (!callers.length || !args.every((a) => row.args?.includes(a) && callers.every(([, s]) => s.includes(`"${a}"`)))) {
    console.log(`  FAIL  ${fn}(${args.join(", ")}) and its native caller do not agree`);
    failures += 1;
  }
  if (!file) continue;
  const keys = new Set(
    [...readFileSync(join(SWIFT_READS, file), "utf8").matchAll(/enum CodingKeys: String, CodingKey \{([^}]*)\}/g)]
      .flatMap((m) => [...m[1].matchAll(/case ([^\n]*)/g)])
      .flatMap((m) => m[1].split(","))
      .map((c) => c.match(/"([^"]+)"/)?.[1] ?? c.trim())
      .filter((k) => !k.startsWith("p_")), // an argument, checked above
  );
  if (keys.size < least) {
    console.log(`  FAIL  ${file}: only ${keys.size} coding keys readable by this check`);
    failures += 1;
  }
  for (const key of keys) {
    checked += 1;
    if (!row.body?.includes(`'${key}'`) && !row.body?.includes(`"${key}"`)) {
      console.log(`  FAIL  ${file}: ${fn} writes no key "${key}"`);
      failures += 1;
    }
  }
}

// The Zones screen says a threshold goes stale "after 12 weeks, or after 14
// days without a run" (RunningZones.swift). The view decides; the words must match it.
{
  const { rows: [{ def }] } = await db.query(`select pg_get_viewdef('v_zone_sets'::regclass) as def`);
  checked += 1;
  if (!/> 84\b/.test(def) || !/longest_gap_days >= 14\b/.test(def)) {
    console.log(`  FAIL  RunningZones.swift: v_zone_sets no longer goes stale at 84 days or a 14-day gap`);
    failures += 1;
  }
}

console.log(
  failures === 0
    ? `  ok    ${checked} selected columns all exist`
    : `\n${failures} BAD COLUMN REFERENCES`,
);
await db.close();
process.exit(failures === 0 ? 0 : 1);
