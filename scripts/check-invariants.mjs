#!/usr/bin/env node
// Static checks for AGENTS.md rules that were enforced only by agents reading
// them (ST-77, ST-73, ST-74). Each check is a pure function over text so its
// test can prove it fires on a bad fixture; the CLI below feeds it the repo.
//
//   node scripts/check-invariants.mjs [--base origin/main]
//
// Checks:
//   1. applied migrations are never edited or deleted (diff against --base)
//   2. no Edge Function writes sets / sessions / set_voids / set_notes / session_skips
//   3. no migration leaves an UPDATE/DELETE policy on an append-only table
//   4. AGENTS.md stays under its word budget and every path it names exists
//   5. every plan/spec carries status front matter and sits in the right folder
//   6. REDs screening answers reach an Edge Function only through coach_safety,
//      called by the coach's context block (TP-12)
//   7. GPS routes (activity_routes) and ski legs are named by no Edge Function but
//      endurance-sync, so no MCP tool or coach context reads one (ST-178)
//
// Schema-level rules that need the replayed database (views read v_live_sets,
// no adherence ratio, no callable SECURITY DEFINER) live in validate-db.mjs.

import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";

// ---------------------------------------------------------------------------
// 1. Applied migrations are append-only.
// `nameStatus` is `git diff --name-status <base>...HEAD -- supabase/migrations`.
// Adding a file is the only legal change; M, D, R, C and T all rewrite history
// that production has already applied.
export function changedAppliedMigrations(nameStatus) {
  const bad = [];
  for (const line of nameStatus.split("\n")) {
    if (!line.trim()) continue;
    const [status, ...paths] = line.split("\t");
    if (status === "A") continue;
    bad.push(`${status} ${paths.join(" -> ")}`);
  }
  return bad;
}

// ---------------------------------------------------------------------------
// 2. sets, sessions, set_voids and set_notes are written only by the PWA.
export const PWA_ONLY_TABLES = ["sets", "sessions", "set_voids", "set_notes", "session_skips"];
// The one service-written exception: the coach's memory extraction stamps
// read markers on rows the lifter wrote (migrations 20260917020000 and
// 20261004091000). An .update() whose keys are ALL markers is allowed; any
// other key in the same payload is a write to the record and fails.
export const EXTRACTION_MARKERS = new Set([
  "memory_extracted_at",
  "memory_claim_id",
  "memory_claimed_until",
  "notes_memory_extracted_at",
  "notes_memory_claim_id",
  "notes_memory_claimed_until",
]);

/** files: [{ path, text }]. Returns "path:line table.verb" findings. */
export function edgeWritesToPwaTables(files) {
  const found = [];
  const tables = PWA_ONLY_TABLES.join("|");
  const fromRe = new RegExp(`\\.from\\(\\s*["'\`](${tables})["'\`]\\s*\\)`, "g");
  const sqlRe = new RegExp(
    `\\b(insert\\s+into|update|delete\\s+from)\\s+(?:public\\.)?(${tables})\\b`,
    "gi",
  );
  for (const { path, text } of files) {
    const lineOf = (i) => text.slice(0, i).split("\n").length;
    for (const m of text.matchAll(fromRe)) {
      // The rest of this query chain: up to the next .from( or statement end.
      const rest = text.slice(m.index + m[0].length, m.index + m[0].length + 800);
      const end = rest.search(/\.from\(|;/);
      const chain = end === -1 ? rest : rest.slice(0, end);
      const verb = chain.match(/\.(insert|upsert|update|delete)\s*\(/);
      if (verb?.[1] === "update") {
        const payload = chain.slice(verb.index).match(/\(\s*\{([^}]*)\}/);
        const keys = payload ? [...payload[1].matchAll(/([A-Za-z_]\w*)\s*:/g)].map((k) => k[1]) : [];
        if (keys.length > 0 && keys.every((k) => EXTRACTION_MARKERS.has(k))) continue;
      }
      if (verb) found.push(`${path}:${lineOf(m.index)} ${m[1]}.${verb[1]}`);
    }
    // Raw SQL inside string literals (an rpc body built in TypeScript).
    const code = stripJsComments(text);
    for (const m of code.matchAll(sqlRe)) {
      found.push(`${path}:${lineOf(m.index)} ${m[2]} (${m[1].toLowerCase()})`);
    }
  }
  return found;
}

function stripJsComments(text) {
  // Keep offsets stable: blank comments out instead of removing them.
  return text
    .replace(/\/\*[\s\S]*?\*\//g, (c) => c.replace(/[^\n]/g, " "))
    .replace(/(^|[^:])\/\/[^\n]*/g, (c, pre) => pre + " ".repeat(c.length - pre.length));
}

// ---------------------------------------------------------------------------
// 3. No UPDATE/DELETE policy on an append-only table (net, after replaying
// every create/drop/rename in order). A policy with no FOR clause is FOR ALL.
export const APPEND_ONLY_POLICY_RULES = {
  sets: ["update", "delete"],
  set_voids: ["update", "delete"],
  session_skips: ["update", "delete"],
  sessions: ["delete"],
  programs: ["delete"],
  planned_workouts: ["delete"],
  // ST-110/111/112: the athlete's weekly floor is history; annotations and
  // race debriefs are superseded, never deleted.
  weekly_minimums: ["update", "delete"],
  activity_annotations: ["delete"],
  race_debriefs: ["delete"],
  // TP-6: anchors are confirmed, dismissed or superseded, never deleted; the
  // athlete's training prefs row is updated, never deleted.
  zone_sets: ["delete"],
  athlete_training_prefs: ["delete"],
  // TP-12: a screening answer set is withdrawn (stamped). The owner decided
  // (decisions.md 2026-12-09, Q7) that a WITHDRAWN set may also be deleted by
  // its owner: one allowlisted policy below; any other delete policy fails.
  screening_answers: ["delete"],
  // TP-9: an adaptation's outcome is a frozen measurement, written once by the
  // check-back job; nothing updates or deletes it.
  adaptation_outcomes: ["update", "delete"],
};
// pw_delete_template: a template is dateless by constraint, so nothing can be
// logged against it (AGENTS.md, soft delete; decisions.md 2026-09-05).
// screening_answers_delete_withdrawn: the owner may delete their own REDs
// answer set only once it is withdrawn, which already took it off every read
// and device (decision 7, decisions.md 2026-12-09; 20261209233000). Its
// clause (owner AND withdrawn_at is not null) is held by validate-db.
export const POLICY_ALLOWLIST = new Set([
  "planned_workouts.pw_delete_template",
  "screening_answers.screening_answers_delete_withdrawn",
]);

export function sqlStatements(sql) {
  const clean = sql
    .replace(/\$([A-Za-z_]*)\$[\s\S]*?\$\1\$/g, "''") // dollar-quoted bodies
    .replace(/\/\*[\s\S]*?\*\//g, " ")
    .replace(/--[^\n]*/g, " ");
  return clean.split(";").map((s) => s.replace(/\s+/g, " ").trim()).filter(Boolean);
}

const ident = String.raw`("(?:[^"]|"")+"|[A-Za-z_][\w$]*)`;
const table = String.raw`(?:(?:public|"public")\.)?("?[A-Za-z_][\w$]*"?)`;
const unq = (s) => s.replace(/^"|"$/g, "").toLowerCase();

/** migrations: [{ name, sql }] in apply order. Returns live forbidden policies. */
export function appendOnlyPolicyViolations(migrations) {
  const live = new Map(); // "table.policy" -> { cmd, where }
  const createRe = new RegExp(`^create policy ${ident} on ${table}(.*)$`, "i");
  const dropRe = new RegExp(`^drop policy (?:if exists )?${ident} on ${table}`, "i");
  const renameRe = new RegExp(`^alter policy ${ident} on ${table} rename to ${ident}`, "i");
  for (const { name, sql } of migrations) {
    for (const stmt of sqlStatements(sql)) {
      let m;
      if ((m = stmt.match(createRe))) {
        const cmd = (m[3].match(/\bfor (all|select|insert|update|delete)\b/i)?.[1] ?? "all").toLowerCase();
        live.set(`${unq(m[2])}.${unq(m[1])}`, { cmd, where: name });
      } else if ((m = stmt.match(dropRe))) {
        live.delete(`${unq(m[2])}.${unq(m[1])}`);
      } else if ((m = stmt.match(renameRe))) {
        const key = `${unq(m[2])}.${unq(m[1])}`;
        const v = live.get(key);
        live.delete(key);
        if (v) live.set(`${unq(m[2])}.${unq(m[3])}`, v);
      }
    }
  }
  const bad = [];
  for (const [key, { cmd, where }] of live) {
    const [tbl] = key.split(".");
    const forbidden = APPEND_ONLY_POLICY_RULES[tbl];
    if (!forbidden || POLICY_ALLOWLIST.has(key)) continue;
    if (forbidden.includes(cmd) || cmd === "all") bad.push(`${key} (for ${cmd}, ${where})`);
  }
  return bad;
}

// ---------------------------------------------------------------------------
// 4. AGENTS.md: a word budget, and every repo path it names in backticks
// exists. Placeholders (<...>, *, $VAR, ~) and non-path tokens are skipped.
export const AGENTS_WORD_BUDGET = 3600; // 2026-12-07 cut: ~3,200 words

export function agentsDocProblems(text, exists, budget = AGENTS_WORD_BUDGET) {
  const problems = [];
  const words = text.split(/\s+/).filter(Boolean).length;
  if (words > budget) {
    problems.push(`AGENTS.md is ${words} words; the budget is ${budget}. Move rationale to docs/rules/.`);
  }
  const roots = /^(docs|scripts|pwa|supabase|vectors|\.github|\.claude)\//;
  for (const m of text.matchAll(/`([^`\n]+)`/g)) {
    for (const token of m[1].split(/\s+/)) {
      const p = token.replace(/[),.;:]+$/, "");
      if (!roots.test(p) && !/^[A-Z]+\.md$/.test(p)) continue;
      if (/[<>*$~{}]/.test(p)) continue;
      if (!exists(p.replace(/\/$/, ""))) problems.push(`AGENTS.md names a missing path: ${p}`);
    }
  }
  return problems;
}

// ---------------------------------------------------------------------------
// 5. Plan/spec front matter (ST-74). files: [{ path, text }] under
// docs/superpowers/{plans,specs,archive}.
export const PLAN_STATUSES = new Set(["active", "done", "superseded"]);

export function planFrontMatterProblems(files, exists) {
  const problems = [];
  for (const { path, text } of files) {
    const m = text.match(/^---\n([\s\S]*?)\n---\n/);
    if (!m) {
      problems.push(`${path}: no front matter (status: active|done|superseded)`);
      continue;
    }
    const fields = Object.fromEntries(
      m[1].split("\n").map((l) => l.match(/^([\w-]+):\s*(.*)$/)).filter(Boolean).map((x) => [x[1], x[2].trim()]),
    );
    const status = fields.status;
    if (!PLAN_STATUSES.has(status)) {
      problems.push(`${path}: status "${status ?? ""}" is not active|done|superseded`);
      continue;
    }
    const archived = path.includes("/archive/");
    if (status === "active" && archived) problems.push(`${path}: active but archived`);
    if (status !== "active" && !archived) problems.push(`${path}: ${status} but not in docs/superpowers/archive/`);
    if (status === "superseded") {
      const by = fields.superseded_by;
      if (!by) problems.push(`${path}: superseded without superseded_by`);
      else if (!exists(by)) problems.push(`${path}: superseded_by ${by} does not exist`);
    }
  }
  return problems;
}

// ---------------------------------------------------------------------------
// 6. REDs screening answers (TP-12) reach a model only through the in-app
// coach's per-turn context block, which reads them through coach_safety (the
// opt-in and withdrawal filters live in SQL). No Edge Function names the table
// or its view: the service role bypasses RLS, so a direct read would skip
// those filters, and no service caller may write an answer. Only
// coach/context.ts calls coach_safety. An MCP tool that reads or writes the
// answers is a privacy decision (the opt-in sheet names the in-app coach) and
// is reviewed against coach/lib/disabledTools.ts before it lands here.
export const SCREENING_READERS = {
  coach_safety: ["supabase/functions/coach/context.ts"],
  screening_referral: [],
};

/** files: [{ path, text }]. Returns "path:line name" findings. */
export function screeningAnswerReads(files) {
  const found = [];
  for (const { path, text } of files) {
    const code = stripJsComments(text);
    const lineOf = (i) => code.slice(0, i).split("\n").length;
    for (const m of code.matchAll(/\b(?:v_)?screening_answers\b/g)) found.push(`${path}:${lineOf(m.index)} ${m[0]}`);
    for (const m of code.matchAll(/\b(coach_safety|screening_referral)\b/g)) {
      if (!SCREENING_READERS[m[1]].includes(path)) found.push(`${path}:${lineOf(m.index)} ${m[1]}`);
    }
  }
  return found;
}

// ---------------------------------------------------------------------------
// 7. GPS routes (ST-178) are never sent to the coach or any model (the owner's
// ST-177 decision). activity_routes is written and re-derived by
// endurance-sync alone, and no other Edge Function may name it: the MCP server
// and the coach run as the service role, which bypasses the owner-only RLS, so
// a single read there would put a location trace into a tool result or a
// context block. The SQL side (no view, and no function but export_catalogue,
// reads the table) is validate-db's. A ski day's legs lie on the route by
// fractions of it, so their table and the two views over it are kept the same.
// The raw weather of a run says how far the service's grid point was, so its table
// stays there too: every other reader has v_activity_conditions, without a place.
export const ROUTE_TABLE_DIR = "supabase/functions/endurance-sync/";

/** files: [{ path, text }]. Returns "path:line name" findings outside endurance-sync. */
export function routeTableReads(files) {
  const found = [];
  for (const { path, text } of files) {
    if (path.startsWith(ROUTE_TABLE_DIR)) continue;
    const code = stripJsComments(text);
    const lineOf = (i) => code.slice(0, i).split("\n").length;
    for (const m of code.matchAll(/\b(?:activity_routes|activity_ski_legs|v_ski_legs|v_ski_days|activity_weather|area_forecast|weather_fetches)\b/g)) found.push(`${path}:${lineOf(m.index)} ${m[0]}`);
  }
  return found;
}

// ---------------------------------------------------------------------------
// CLI
const root = join(fileURLToPath(new URL(".", import.meta.url)), "..");

function walk(dir, keep, out = []) {
  if (!existsSync(dir)) return out;
  for (const name of readdirSync(dir)) {
    if (name === "node_modules") continue;
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p, keep, out);
    else if (keep(p)) out.push(p);
  }
  return out;
}
const rel = (p) => relative(root, p).split("\\").join("/");
const read = (p) => ({ path: rel(p), text: readFileSync(p, "utf8") });
const repoExists = (p) => existsSync(join(root, p));

function git(args) {
  return execFileSync("git", args, { cwd: root, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
}

export function runAll({ base = "origin/main", log = console.log } = {}) {
  const failures = [];
  const report = (name, problems) => {
    if (problems.length === 0) log(`ok   ${name}`);
    else {
      log(`FAIL ${name}`);
      for (const p of problems) log(`     ${p}`);
      failures.push(name);
    }
  };

  // 1
  let baseOk = true;
  try {
    git(["rev-parse", "--verify", "--quiet", `${base}^{commit}`]);
  } catch {
    baseOk = false;
  }
  if (baseOk) {
    report(
      `applied migrations unchanged vs ${base}`,
      changedAppliedMigrations(git(["diff", "--name-status", `${base}...HEAD`, "--", "supabase/migrations"])),
    );
  } else if (process.env.CI) {
    report("applied migrations unchanged", [`base ${base} not found; fetch it (checkout fetch-depth: 0)`]);
  } else {
    log(`skip applied migrations unchanged (no ${base}; run git fetch origin main)`);
  }

  // 2
  const fnFiles = walk(join(root, "supabase/functions"), (p) =>
    /\.(ts|js|mjs)$/.test(p) && !/[._]test\.|\/tests?\//.test(p)).map(read);
  report("Edge Functions never write sets/sessions/set_voids/set_notes/session_skips", edgeWritesToPwaTables(fnFiles));

  // 3
  const migDir = join(root, "supabase/migrations");
  const migrations = readdirSync(migDir).filter((f) => f.endsWith(".sql")).sort()
    .map((name) => ({ name, sql: readFileSync(join(migDir, name), "utf8") }));
  report("no UPDATE/DELETE policy on append-only tables", appendOnlyPolicyViolations(migrations));

  // 4
  report("AGENTS.md word budget and named paths", agentsDocProblems(readFileSync(join(root, "AGENTS.md"), "utf8"), repoExists));

  // 5
  const planFiles = walk(join(root, "docs/superpowers"), (p) => p.endsWith(".md")).map(read);
  report("plan/spec status front matter", planFrontMatterProblems(planFiles, repoExists));

  // 6
  report("screening answers reach an Edge Function only through coach_safety, in the coach's context",
    screeningAnswerReads(fnFiles));

  // 7
  report("GPS routes and ski legs are named by no Edge Function but endurance-sync", routeTableReads(fnFiles));

  return failures;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const i = process.argv.indexOf("--base");
  const failures = runAll({ base: i > -1 ? process.argv[i + 1] : "origin/main" });
  process.exit(failures.length ? 1 : 0);
}
