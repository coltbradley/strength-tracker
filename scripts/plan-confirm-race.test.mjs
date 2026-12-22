// ST-191 (#56): a plan edit and a confirm, interleaved for real, on a
// throwaway Postgres cluster with the whole migration chain applied.
//
//   npm --prefix scripts ci
//   node --test scripts/plan-confirm-race.test.mjs
//
// validate-db (PGlite, one connection) covers the sequential cases. What only
// two connections can show is the lock: an UNCOMMITTED confirm that an edit
// must wait for and then see, and the reverse. Each case below holds one
// transaction open, starts the other, proves from pg_stat_activity that it is
// waiting on a lock, then commits the first.
//
// #111 rides on the same harness: the PWA card's confirm compares
// programs.revision in its own UPDATE, so a Claude edit that commits between
// the card's read and that UPDATE, or one the UPDATE has to wait for, leaves
// it nothing to confirm (the "#111" cases).
//
// The same harness carries ST-185 (audit C-5): two race debrief
// confirmations for one race, interleaved the same way; ST-54 (BE-099), two
// direct owner writes to one plan's phases; and ST-56 (BE-107), two copies of
// one activity arriving at once, by insert or by a file attached to a held
// summary, and #254, an import beside the owner's edit of many activities (the
// cases at the end). ST-118 item 1 sits before them: a set or a skip logged
// through apply_mutation while its prescription is being deleted.
//
// Needs Postgres server binaries (initdb, pg_ctl) in PATH or
// /usr/lib/postgresql/*/bin (GitHub's ubuntu runners ship them), or a server
// in PLAN_RACE_PG_URL (a superuser URL; the test makes and drops its own
// database). Without either it skips locally and FAILS under CI=true, so CI
// cannot go green without having run it. Same harness shape as the native
// sync tests (ST-136).
import { test, before, after, afterEach, describe } from "node:test";
import assert from "node:assert/strict";
import { readFile, readdir, mkdtemp, rm, chmod } from "node:fs/promises";
import { existsSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";
import { root } from "./lib/pglite-chain.mjs";

const OWNER = "00000000-0000-4000-8000-0000000c0191";

function findPgBin() {
  const dirs = (process.env.PATH ?? "").split(":");
  try {
    const vs = readdirSync("/usr/lib/postgresql").filter((v) => /^\d+$/.test(v)).sort((a, b) => b - a);
    for (const v of vs) dirs.push(`/usr/lib/postgresql/${v}/bin`);
  } catch { /* none installed there */ }
  for (const d of dirs) if (existsSync(join(d, "initdb")) && existsSync(join(d, "pg_ctl"))) return d;
  return null;
}

describe("plan edits vs confirm under real concurrency (Postgres)", () => {
  let cluster = null, url = process.env.PLAN_RACE_PG_URL ?? null, why = null, pg, baseUrl = null, scratch = null;
  let admin;
  const open = [];
  const asPg = process.getuid?.() === 0 ? ["runuser", "-u", "postgres", "--"] : [];
  // LC_ALL: on macOS a postmaster started without a valid locale exits with
  // "postmaster became multithreaded during startup".
  const sh = (cmd, args) => {
    const r = spawnSync(asPg[0] ?? cmd, asPg.length ? [...asPg.slice(1), cmd, ...args] : args,
      { encoding: "utf8", env: { ...process.env, LC_ALL: "C" } });
    if (r.status !== 0) throw new Error(`${cmd} ${args.join(" ")}: ${r.stderr || r.stdout}`);
    return r.stdout;
  };

  before(async () => {
    pg = (await import("pg")).default;
    if (!url) {
      const bin = findPgBin();
      if (!bin) { why = "no Postgres server binaries (initdb, pg_ctl) and no PLAN_RACE_PG_URL"; return; }
      const dir = await mkdtemp(join(tmpdir(), "plan-race-pg-"));
      await chmod(dir, 0o777);
      const port = 20000 + Math.floor(Math.random() * 20000);
      cluster = { bin, dir }; // set first, so after() removes the directory even if start fails
      sh(join(bin, "initdb"), ["-D", join(dir, "data"), "-U", "postgres", "-A", "trust", "--no-sync", "-E", "UTF8", "--locale=C"]);
      sh(join(bin, "pg_ctl"), ["-D", join(dir, "data"), "-l", join(dir, "log"), "-w", "-o",
        `-p ${port} -k ${dir} -c listen_addresses='' -c fsync=off -c max_connections=50`, "start"]);
      url = `postgres://postgres@localhost:${port}/postgres?host=${encodeURIComponent(dir)}`;
    }
    // A database of this run's own, so a shared server never has another
    // run's database dropped under it; removed in after().
    baseUrl = url;
    scratch = `st_plan_race_${process.pid}_${Math.floor(Math.random() * 1e9)}`;
    const c = new pg.Client({ connectionString: baseUrl });
    await c.connect();
    await c.query(`create database ${scratch}`);
    await c.end();
    const u = new URL(baseUrl);
    u.pathname = `/${scratch}`;
    url = u.toString();
    admin = new pg.Client({ connectionString: url });
    await admin.connect();
    // The platform shims validate-db uses, with Supabase's default privileges
    // granted BEFORE the migrations so a migration's revoke sticks.
    await admin.query(`
      create schema auth;
      create table auth.users (id uuid primary key, email text);
      create function auth.uid() returns uuid language sql stable
        as $$ select nullif(current_setting('app.user_id', true), '')::uuid $$;
      do $$ begin
        if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
        if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
        if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
      end $$;
      grant usage on schema public, auth to authenticated, service_role;
      grant execute on all functions in schema auth to anon, authenticated, service_role;
      alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
      alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
      alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;`);
    const migDir = join(root, "supabase", "migrations");
    for (const m of (await readdir(migDir)).filter((f) => f.endsWith(".sql")).sort()) {
      try { await admin.query(await readFile(join(migDir, m), "utf8")); }
      catch (e) { throw new Error(`${m}: ${e.message}`); }
    }
    await admin.query(`
      insert into auth.users (id, email) values ('${OWNER}', 'plan-race@example.test');
      insert into exercises (id, name, primary_muscles) values
        ('Race_Squat', 'Race Squat', array['quadriceps']),
        ('Race_Pull', 'Race Pull', array['lats']);`);
  });

  // Each case's own connections: the cluster allows 50.
  afterEach(async () => {
    for (const c of open.splice(0)) await c.end().catch(() => {});
  });

  after(async () => {
    await admin?.end();
    if (scratch && !cluster && baseUrl) {
      const c = new pg.Client({ connectionString: baseUrl });
      await c.connect();
      try { await c.query(`drop database if exists ${scratch} with (force)`); } finally { await c.end(); }
    }
    if (cluster) {
      try { sh(join(cluster.bin, "pg_ctl"), ["-D", join(cluster.dir, "data"), "-m", "immediate", "stop"]); } catch { /* already down */ }
      await rm(cluster.dir, { recursive: true, force: true });
    }
  });

  const unavailable = (t) => {
    if (!why) return false;
    if (process.env.CI) assert.fail(`CI must run the plan-confirm race proof: ${why}`);
    t.skip(why);
    return true;
  };

  /** A connection with its backend pid, closed in afterEach(). */
  const connect = async () => {
    const c = new pg.Client({ connectionString: url });
    await c.connect();
    open.push(c);
    c.pid = (await c.query("select pg_backend_pid() as pid")).rows[0].pid;
    return c;
  };
  // Every transaction gets a lock_timeout, so a regression hangs for seconds,
  // not forever.
  const beginAsService = async (c) => {
    await c.query("begin");
    await c.query("set local lock_timeout = '15s'");
    await c.query("set local role service_role");
  };
  const beginAsOwner = async (c) => {
    await c.query("begin");
    await c.query("set local lock_timeout = '15s'");
    await c.query("set local role authenticated");
    await c.query("select set_config('app.user_id', $1, true)", [OWNER]);
  };

  /** Resolves once backend `pid` is blocked on a heavyweight lock. */
  const waitingOnLock = async (pid) => {
    for (let i = 0; i < 200; i++) {
      const r = await admin.query(`select wait_event_type from pg_stat_activity where pid = $1`, [pid]);
      if (r.rows[0]?.wait_event_type === "Lock") return true;
      await new Promise((res) => setTimeout(res, 25));
    }
    return false;
  };
  /** Settles a pending query into {ok, value} or {ok: false, code, message}. */
  const settle = (p) => p.then(
    (r) => ({ ok: true, value: r }),
    (e) => ({ ok: false, code: e.code, message: e.message }),
  );

  const rx = (exercise_id, position) => ({
    exercise_id, position, sets: 3, reps_min: 5, reps_max: 5,
    set_type: "working", tracking: "reps", superset_group: null, section: null,
    load_kg: null, load_pct_tm: null, load_entry: null, entered_load: null, entered_unit: null,
    rest_seconds: null, notes: null, role: null,
  });
  /** A Claude-written draft program with `days` dated days of one exercise each. */
  const draft = async (days = 1) => {
    const program = (await admin.query(
      `insert into programs (user_id, name, confirmed_at) values ($1, $2, null) returning id`,
      [OWNER, `Race ${randomUUID().slice(0, 8)}`])).rows[0].id;
    const ids = [];
    for (let i = 0; i < days; i++) {
      const day = (await admin.query(
        `insert into planned_workouts (user_id, program_id, day_index, label, scheduled_date)
         values ($1, $2, $3::int, 'Day', current_date + 3 + $3::int) returning id`, [OWNER, program, i])).rows[0].id;
      await admin.query(
        `insert into prescriptions (user_id, planned_workout_id, exercise_id, position, sets, reps_min, reps_max)
         values ($1, $2, 'Race_Squat', 0, 3, 5, 5)`, [OWNER, day]);
      ids.push(day);
    }
    return { program, days: ids, day: ids[0] };
  };
  const replaceSql = `select replace_planned_workout_prescriptions($1, $2, $3::jsonb, '{"label":"Edited"}'::jsonb, $4) as r`;
  const replaceArgs = (day, confirmChange) => [OWNER, day, JSON.stringify([rx("Race_Pull", 0)]), confirmChange];
  // The confirm MCP confirm_program sends (and the PWA card sent before #111).
  const confirmSql = `update programs set confirmed_at = now()
    where id = $1 and user_id = $2 and confirmed_at is null and discarded_at is null`;
  // The PWA card's confirm since #111: the same UPDATE, at the revision the
  // card loaded with the draft it showed.
  const cardConfirmSql = `update programs set confirmed_at = now()
    where id = $1 and confirmed_at is null and discarded_at is null and revision = $2`;
  const programRow = async (program) => (await admin.query(
    `select revision, confirmed_at from programs where id = $1`, [program])).rows[0];
  const dayState = async (day) => (await admin.query(
    `select w.label, array_agg(p.exercise_id order by p.position) as rx
       from planned_workouts w join prescriptions p on p.planned_workout_id = w.id
      where w.id = $1 group by w.label`, [day])).rows[0];

  test("a confirm in flight: an edit without the decision waits for it, then is refused", async (t) => {
    if (unavailable(t)) return;
    const { program, day } = await draft();
    const confirmer = await connect(), editor = await connect();
    await beginAsOwner(confirmer);
    assert.equal((await confirmer.query(confirmSql, [program, OWNER])).rowCount, 1);
    // The pre-check update_planned_workout used to rely on: a plain read sees
    // the draft while the confirm is uncommitted.
    assert.equal((await admin.query(`select confirmed_at from programs where id = $1`, [program])).rows[0].confirmed_at, null,
      "an unlocked read still sees a draft");

    await beginAsService(editor);
    const edit = settle(editor.query(replaceSql, replaceArgs(day, false)));
    assert.ok(await waitingOnLock(editor.pid), "the edit waits on the program lock the confirm holds");
    await confirmer.query("commit");
    const r = await edit;
    await editor.query("rollback");
    assert.deepEqual([r.ok, r.code, r.message], [false, "22023", "confirmed program requires confirm_change"],
      "once the confirm commits, the edit sees it and is refused");
    assert.deepEqual(await dayState(day), { label: "Day", rx: ["Race_Squat"] }, "the live plan is untouched");
  });

  test("a confirm in flight: an edit carrying the decision waits, then lands and reports confirmed", async (t) => {
    if (unavailable(t)) return;
    const { program, day } = await draft();
    const confirmer = await connect(), editor = await connect();
    await beginAsOwner(confirmer);
    await confirmer.query(confirmSql, [program, OWNER]);
    await beginAsService(editor);
    const edit = settle(editor.query(replaceSql, replaceArgs(day, true)));
    assert.ok(await waitingOnLock(editor.pid), "waits on the confirm");
    await confirmer.query("commit");
    const r = await edit;
    assert.ok(r.ok, r.message);
    assert.equal(r.value.rows[0].r.confirmed, true, "reports the state it landed in");
    await editor.query("commit");
    assert.deepEqual(await dayState(day), { label: "Edited", rx: ["Race_Pull"] });
  });

  test("an edit in flight on a draft: the confirm waits for it, then confirms what the edit left", async (t) => {
    if (unavailable(t)) return;
    const { program, day } = await draft();
    const editor = await connect(), confirmer = await connect();
    await beginAsService(editor);
    const r = await editor.query(replaceSql, replaceArgs(day, false));
    assert.equal(r.rows[0].r.confirmed, false, "a draft edit needs no decision");
    await beginAsOwner(confirmer);
    const confirmed = settle(confirmer.query(confirmSql, [program, OWNER]));
    assert.ok(await waitingOnLock(confirmer.pid), "the confirm waits on the edit's program lock");
    await editor.query("commit");
    const c = await confirmed;
    assert.ok(c.ok, c.message);
    assert.equal(c.value.rowCount, 1);
    await confirmer.query("commit");
    // Serial order: the edit landed on a draft, then the program was confirmed.
    assert.deepEqual(await dayState(day), { label: "Edited", rx: ["Race_Pull"] });
    assert.notEqual((await admin.query(`select confirmed_at from programs where id = $1`, [program])).rows[0].confirmed_at, null);
  });

  test("a discard in flight: the edit waits, then is refused", async (t) => {
    if (unavailable(t)) return;
    const { program, day } = await draft();
    const deleter = await connect(), editor = await connect();
    await beginAsService(deleter);
    await deleter.query(`update programs set discarded_at = now() where id = $1 and user_id = $2 and discarded_at is null`, [program, OWNER]);
    await beginAsService(editor);
    const edit = settle(editor.query(replaceSql, replaceArgs(day, true)));
    assert.ok(await waitingOnLock(editor.pid), "waits on the discard");
    await deleter.query("commit");
    const r = await edit;
    await editor.query("rollback");
    assert.deepEqual([r.ok, r.code, r.message], [false, "42501", "program not found"]);
  });

  test("delete_program's draft discard does not take a program confirmed while it waited", async (t) => {
    if (unavailable(t)) return;
    const { program } = await draft();
    const confirmer = await connect(), deleter = await connect();
    await beginAsOwner(confirmer);
    await confirmer.query(confirmSql, [program, OWNER]);
    await beginAsService(deleter);
    // The tool saw a draft, so it discards only while it is still one.
    const del = settle(deleter.query(`update programs set discarded_at = now()
      where user_id = $1 and id = $2 and discarded_at is null and confirmed_at is null returning id`, [OWNER, program]));
    assert.ok(await waitingOnLock(deleter.pid), "waits on the confirm's row lock");
    await confirmer.query("commit");
    const r = await del;
    await deleter.query("commit");
    assert.ok(r.ok, r.message);
    assert.equal(r.value.rowCount, 0, "re-checked after the wait: no longer a draft, nothing discarded");
    const row = (await admin.query(`select confirmed_at, discarded_at from programs where id = $1`, [program])).rows[0];
    assert.ok(row.confirmed_at !== null && row.discarded_at === null, "the confirmed plan stays on the calendar");
  });

  test("two edits to different days of one program queue on the program row, then both land and both count", async (t) => {
    if (unavailable(t)) return;
    // ST-191 ran these side by side under FOR SHARE. #111 makes the program
    // lock the revision bump (an UPDATE): a SHARE lock cannot be upgraded to
    // one without two such edits deadlocking, so the second now waits for the
    // first. Neither fails, and neither bump is lost.
    const { program, days } = await draft(2);
    const before = (await programRow(program)).revision;
    const a = await connect(), b = await connect();
    await beginAsService(a);
    await a.query(replaceSql, replaceArgs(days[0], false));
    await beginAsService(b);
    const second = settle(b.query(replaceSql, replaceArgs(days[1], false)));
    assert.ok(await waitingOnLock(b.pid), "the second edit waits on the first's program lock");
    await a.query("commit");
    const r = await second;
    assert.ok(r.ok, r.message);
    await b.query("commit");
    assert.equal((await programRow(program)).revision, before + 2, "each edit bumped once");
    assert.deepEqual(await dayState(days[1]), { label: "Edited", rx: ["Race_Pull"] });
  });

  // --- #111: the card's confirm compares the revision in its own UPDATE ------
  test("#111: an edit that commits between the card's read and its confirm: the confirm is refused", async (t) => {
    if (unavailable(t)) return;
    const { program, day } = await draft();
    const card = await connect(), editor = await connect();
    // The card loads the draft: the revision first, then what it shows.
    await beginAsOwner(card);
    const loaded = (await card.query(`select revision from programs where id = $1`, [program])).rows[0].revision;
    const shown = (await card.query(
      `select exercise_id from prescriptions where planned_workout_id = $1`, [day])).rows.map((r) => r.exercise_id);
    await card.query("commit");
    assert.deepEqual(shown, ["Race_Squat"]);
    // The coach rewrites the day and commits while the lifter reads.
    await beginAsService(editor);
    await editor.query(replaceSql, replaceArgs(day, false));
    await editor.query("commit");
    // The lifter taps Confirm on what they saw.
    await beginAsOwner(card);
    const refused = await card.query(cardConfirmSql, [program, loaded]);
    await card.query("commit");
    assert.equal(refused.rowCount, 0, "the reviewed revision is gone: nothing to confirm");
    assert.deepEqual(await programRow(program), { revision: loaded + 1, confirmed_at: null },
      "still a draft: the edit the lifter never saw is not on their calendar");
    // The card reloads, shows the edit, and the lifter confirms that.
    await beginAsOwner(card);
    assert.equal((await card.query(cardConfirmSql, [program, loaded + 1])).rowCount, 1, "confirms what is now on screen");
    await card.query("commit");
    assert.deepEqual(await dayState(day), { label: "Edited", rx: ["Race_Pull"] });
  });

  // Every Claude door that changes a draft, holding its transaction open while
  // the card's confirm arrives.
  const inFlightEdits = {
    "update_planned_workout": async (c, { day }) => c.query(replaceSql, replaceArgs(day, false)),
    "repeat_planned_workout": async (c, { day, program }) => {
      const date = "2027-02-01";
      return c.query(`select repeat_planned_workout_atomic($1, $2, $3, $4, false, $5::jsonb, $6::jsonb)`,
        [OWNER, randomUUID(), day, program,
         JSON.stringify({ label: "Again", scheduled_date: date, request: { planned_workout_id: day, scheduled_date: date, confirm_change: false }, tool_details: {} }),
         JSON.stringify([rx("Race_Squat", 0)])]);
    },
    "the guardrail review": async (c, { program }) => c.query(`select record_program_guardrail_review($1, $2, $3::jsonb)`,
      [OWNER, program, JSON.stringify({ authored_by: "human_coach", checked_at: new Date().toISOString(), warnings: [] })]),
  };
  for (const [door, edit] of Object.entries(inFlightEdits)) {
    test(`#111: ${door} in flight when the card confirms: the confirm waits for it, then is refused`, async (t) => {
      if (unavailable(t)) return;
      const d = await draft();
      const loaded = (await programRow(d.program)).revision;
      const editor = await connect(), card = await connect();
      await beginAsService(editor);
      await edit(editor, d);
      await beginAsOwner(card);
      const confirm = settle(card.query(cardConfirmSql, [d.program, loaded]));
      assert.ok(await waitingOnLock(card.pid), "the confirm waits on the edit's program lock");
      await editor.query("commit");
      const r = await confirm;
      await card.query("commit");
      assert.ok(r.ok, r.message);
      assert.equal(r.value.rowCount, 0, "re-checked on the committed row: the revision moved, nothing confirmed");
      assert.deepEqual(await programRow(d.program), { revision: loaded + 1, confirmed_at: null }, "still a draft");
    });
  }

  test("#111: the card's confirm in flight: a Claude edit waits for it, then needs the decision", async (t) => {
    if (unavailable(t)) return;
    // The reverse order is ST-191's rule, unchanged by the revision: the
    // confirm commits first, so the edit lands on a confirmed program or not
    // at all.
    const { program, day } = await draft();
    const card = await connect(), editor = await connect();
    await beginAsOwner(card);
    assert.equal((await card.query(cardConfirmSql, [program, (await programRow(program)).revision])).rowCount, 1);
    await beginAsService(editor);
    const edit = settle(editor.query(replaceSql, replaceArgs(day, false)));
    assert.ok(await waitingOnLock(editor.pid), "the edit waits on the confirm");
    await card.query("commit");
    const r = await edit;
    await editor.query("rollback");
    assert.deepEqual([r.ok, r.code], [false, "22023"], "refused without confirm_change");
    assert.deepEqual(await dayState(day), { label: "Day", rx: ["Race_Squat"] }, "the confirmed day is what was reviewed");
  });

  test("no deadlock among concurrent plan writers on one program", async (t) => {
    if (unavailable(t)) return;
    const { program, days } = await draft(4);
    const workers = await Promise.all(Array.from({ length: 6 }, () => connect()));
    const unexpected = [];
    const counts = {};
    // The property under test: an edit WITHOUT the decision only ever lands on
    // a draft, however it interleaves with the confirm.
    const violations = [];
    const ops = {
      // MCP update_planned_workout, with and without approval in turn.
      async replace(c, day, i) {
        const decision = i % 2 === 0;
        await beginAsService(c);
        const landed = (await c.query(replaceSql, replaceArgs(day, decision))).rows[0].r;
        if (!decision && landed.confirmed) violations.push(`an unapproved edit landed on a confirmed program (${day})`);
      },
      // The PWA plan editor: a patch on the day's first row, whole order passed.
      async edit(c, day) {
        await beginAsOwner(c);
        const ids = (await c.query(`select id from prescriptions where planned_workout_id = $1 order by position`, [day])).rows.map((r) => r.id);
        await c.query(`select apply_plan_edit_with_delete($1, $2, '{"reps_min":6,"reps_max":6}'::jsonb, array[]::uuid[], null, false, $3::uuid[], null)`,
          [day, ids[0], ids]);
      },
      // The PWA "add a day" into this program.
      async create(c) {
        await beginAsOwner(c);
        await c.query(`select create_planned_workout_atomic($1, $2, $3, false, '{"label":"Added"}'::jsonb, $4::jsonb)`,
          [OWNER, randomUUID(), program, JSON.stringify([rx("Race_Squat", 0)])]);
      },
      // MCP repeat_planned_workout, approved.
      async repeat(c, day) {
        await beginAsService(c);
        const date = "2027-01-15";
        await c.query(`select repeat_planned_workout_atomic($1, $2, $3, $4, true, $5::jsonb, $6::jsonb)`,
          [OWNER, randomUUID(), day, program,
           JSON.stringify({ label: "Again", scheduled_date: date, request: { planned_workout_id: day, scheduled_date: date, confirm_change: true }, tool_details: {} }),
           JSON.stringify([rx("Race_Squat", 0)])]);
      },
      // The confirm card, and the guardrail review update_planned_workout records.
      async confirm(c) {
        await beginAsOwner(c);
        await c.query(confirmSql, [program, OWNER]);
      },
      async review(c) {
        await beginAsService(c);
        await c.query(`select record_program_guardrail_review($1, $2, $3::jsonb)`,
          [OWNER, program, JSON.stringify({ authored_by: "claude", checked_at: new Date().toISOString(), warnings: [] })]);
      },
    };
    const names = Object.keys(ops);
    // Refusals that are the system working: the plan editor's stale id list,
    // and an unapproved edit once the program is confirmed.
    const expected = (name, e) =>
      (name === "edit" && (e.code === "22023" || e.code === "42501")) ||
      (name === "replace" && e.code === "22023" && e.message === "confirmed program requires confirm_change");
    await Promise.all(workers.map(async (c, w) => {
      for (let i = 0; i < 40; i++) {
        const name = names[(w * 7 + i * 5) % names.length];
        const day = days[(w + i) % days.length];
        try {
          await ops[name](c, day, i);
          await c.query("commit");
          counts[name] = (counts[name] ?? 0) + 1;
        } catch (e) {
          await c.query("rollback").catch(() => {});
          if (expected(name, e)) counts[`${name} refused`] = (counts[`${name} refused`] ?? 0) + 1;
          else unexpected.push(`${name}: ${e.code} ${e.message}`);
        }
      }
    }));
    assert.deepEqual(unexpected, [], "no deadlock (40P01), lock timeout (55P03) or other failure");
    assert.deepEqual(violations, [], "every unapproved edit landed on a draft");
    for (const n of ["replace", "create", "repeat", "confirm", "replace refused"])
      assert.ok((counts[n] ?? 0) > 0, `${n} happened: ${JSON.stringify(counts)}`);
  });

  // --- ST-185 (audit C-5): race debrief confirmations, same harness ---------
  // One live confirmed debrief per race. Before 20261208220000 two
  // confirmations written at once each missed the other's uncommitted row and
  // the second failed the live index with 23505, which a queue treats as
  // final. Now each takes the athlete's advisory lock (per statement, then
  // again before its supersede), so the second waits, sees the first, and
  // supersedes it.
  /** A race the owner has run, ten days ago. */
  const pastRace = async () => (await admin.query(
    `insert into events (user_id, kind, name, event_on, priority) values ($1, 'race', $2, current_date - 10, 'B') returning id`,
    [OWNER, `Race ${randomUUID().slice(0, 8)}`])).rows[0].id;
  const insertConfirmed = `insert into race_debriefs (user_id, event_id, lessons) values ($1, $2, $3) returning id`;
  const liveDebriefs = async (event) => (await admin.query(
    `select lessons from race_debriefs where event_id = $1 and confirmed_at is not null and superseded_at is null`, [event]))
    .rows.map((r) => r.lessons);
  /** Resolves once backend `pid` waits on an advisory lock (not a row or index). */
  const waitingOnAdvisory = async (pid) => {
    for (let i = 0; i < 200; i++) {
      const r = await admin.query(`select wait_event_type, wait_event from pg_stat_activity where pid = $1`, [pid]);
      if (r.rows[0]?.wait_event_type === "Lock" && r.rows[0]?.wait_event === "advisory") return true;
      await new Promise((res) => setTimeout(res, 25));
    }
    return false;
  };

  // --- ST-118 item 1: a logged set or a skip while its prescription is deleted ---
  // Through apply_mutation, as the phone sends them. The session points at no
  // planned day, so nothing but the prescription's own lock stops the delete.
  const applySql = `select public.apply_mutation($1::jsonb) as r`;
  const envelope = (name, args) => [JSON.stringify({ mutation_id: randomUUID(), name, version: 1,
    client: { platform: "test", build: "0" }, issued_at: new Date().toISOString(), args })];
  const freeSession = async () => (await admin.query(
    `insert into sessions (id, user_id, started_at) values (gen_random_uuid(), $1, now() - interval '1 hour') returning id`, [OWNER])).rows[0].id;
  const rxOf = async (day) => (await admin.query(
    `select id from prescriptions where planned_workout_id = $1 order by position`, [day])).rows.map((r) => r.id);
  const logSet = (session, prescription_id, set_index = 0) => ({ id: randomUUID(), session_id: session, exercise_id: "Race_Squat",
    prescription_id, set_index, set_type: "working", load_kg: 100, reps: 5, performed_at: new Date().toISOString(),
    load_entry: "total", entered_load: 100, entered_unit: "kg" });
  const skipOf = (prescription_id) => ({ id: randomUUID(), exercise_id: "Race_Squat", scope: "exercise", prescription_id });
  const deleteSql = `select apply_plan_edit_with_delete($1, null, '{}'::jsonb, array[]::uuid[], null, false, array[]::uuid[], $2)`;

  test("ST-118: a plan delete in flight: a logged set waits for it, then lands without the link", async (t) => {
    if (unavailable(t)) return;
    const { day } = await draft();
    const [target] = await rxOf(day);
    const args = logSet(await freeSession(), target);
    const planner = await connect(), phone = await connect();
    await beginAsOwner(planner);
    await planner.query(deleteSql, [day, target]);
    await beginAsOwner(phone);
    const logged = settle(phone.query(applySql, envelope("log_set", args)));
    assert.ok(await waitingOnLock(phone.pid), "the set waits for the delete");
    await planner.query("commit");
    const r = await logged;
    assert.ok(r.ok, r.message);
    await phone.query("commit");
    const answer = r.value.rows[0].r;
    assert.deepEqual([answer.status, answer.code, answer.data], ["accepted", undefined,
      { set_id: args.id, created: true, prescription_dropped: true }]);
    assert.deepEqual((await admin.query(`select prescription_id, load_kg::float8 as kg from sets where id = $1`, [args.id])).rows,
      [{ prescription_id: null, kg: 100 }], "the lifted weight is kept");
  });

  test("ST-118: a logged set in flight: the plan delete waits for it, then is refused, and the set keeps its link", async (t) => {
    if (unavailable(t)) return;
    const { day } = await draft();
    const [target] = await rxOf(day);
    const args = logSet(await freeSession(), target);
    const phone = await connect(), planner = await connect();
    await beginAsOwner(phone);
    assert.equal((await phone.query(applySql, envelope("log_set", args))).rows[0].r.status, "accepted");
    await beginAsOwner(planner);
    const deleted = settle(planner.query(deleteSql, [day, target]));
    assert.ok(await waitingOnLock(planner.pid), "the delete waits for the set");
    await phone.query("commit");
    const r = await deleted;
    await planner.query("rollback");
    assert.deepEqual([r.ok, r.code], [false, "23001"], "a prescription with a logged set is history");
    assert.equal((await admin.query(`select prescription_id from sets where id = $1`, [args.id])).rows[0].prescription_id, target);
  });

  test("ST-118: a plan delete in flight: a skip waits for it, then lands without the link", async (t) => {
    if (unavailable(t)) return;
    const { day } = await draft();
    const [target] = await rxOf(day);
    const skip = skipOf(target);
    const session_id = await freeSession();
    const planner = await connect(), phone = await connect();
    await beginAsOwner(planner);
    await planner.query(deleteSql, [day, target]);
    await beginAsOwner(phone);
    const skipped = settle(phone.query(applySql, envelope("skip_entries", { session_id, skips: [skip] })));
    assert.ok(await waitingOnLock(phone.pid), "the skip waits for the delete");
    await planner.query("commit");
    const r = await skipped;
    assert.ok(r.ok, r.message);
    await phone.query("commit");
    assert.deepEqual([r.value.rows[0].r.status, r.value.rows[0].r.data], ["accepted", { session_id, created: 1 }]);
    assert.deepEqual((await admin.query(`select prescription_id from session_skips where id = $1`, [skip.id])).rows, [{ prescription_id: null }]);
  });

  test("ST-118: no deadlock and no lost set or skip among phones and plan writers on the same days", async (t) => {
    if (unavailable(t)) return;
    const clients = await Promise.all(Array.from({ length: 6 }, () => connect()));
    const answers = [], refused = {};
    const attempt = async (c, begin, sql, args, mutation) => {
      await begin(c);
      const r = await settle(c.query(sql, args));
      await c.query(r.ok ? "commit" : "rollback");
      if (mutation) answers.push(r.ok ? `${r.value.rows[0].r.status} ${r.value.rows[0].r.code ?? ""}`.trim() : r.code);
      else if (!r.ok) refused[r.code] = (refused[r.code] ?? 0) + 1;
    };
    const rows = Array.from({ length: 12 }, (_, i) => rx(i % 2 ? "Race_Pull" : "Race_Squat", i));
    let sent = 0;
    for (let round = 0; round < 60; round++) {
      const { days } = await draft(2);
      await beginAsService(clients[2]);
      for (const d of days) await clients[2].query(replaceSql, [OWNER, d, JSON.stringify(rows), false]);
      await clients[2].query("commit");
      const ids = [...await rxOf(days[0]), ...await rxOf(days[1])];
      const session_id = await freeSession();
      const skip = (list) => envelope("skip_entries", { session_id, skips: list.map(skipOf) });
      const jobs = [
        // One Finish names the rows forwards, another backwards, across both days.
        [clients[0], beginAsOwner, applySql, skip(ids), true],
        [clients[1], beginAsOwner, applySql, skip([...ids].reverse()), true],
        // MCP replaces one day; the plan editor deletes a row of the other.
        [clients[2], beginAsService, replaceSql, replaceArgs(days[0], false)],
        [clients[3], beginAsOwner, deleteSql, [days[1], ids[18]]],
        // Every third round a set is logged, which then locks its day for good.
        ...(round % 3 ? [] : [[clients[4], beginAsOwner, applySql, envelope("log_set", logSet(session_id, ids[round % 12])), true]]),
        [clients[5], beginAsOwner, `select swap_planned_workout_order($1, $2)`, [days[1], days[0]]],
      ];
      sent += jobs.filter((j) => j[4]).length;
      const start = round % jobs.length;
      await Promise.all([...jobs.slice(start), ...jobs.slice(0, start)].map((j) => attempt(...j)));
    }
    assert.equal(answers.length, sent);
    assert.deepEqual([...new Set(answers)], ["accepted"], "every phone write lands");
    // The one refusal a plan write may meet: a day with a logged set.
    assert.deepEqual(Object.keys(refused).filter((c) => c !== "23001"), [], `plan writers: ${JSON.stringify(refused)}`);
  });

  test("race debriefs: two devices confirm one race at once; the second waits for the first, then supersedes it", async (t) => {
    if (unavailable(t)) return;
    const race = await pastRace();
    const phone = await connect(), mac = await connect();
    await beginAsOwner(phone);
    await phone.query(insertConfirmed, [OWNER, race, "phone"]);
    await beginAsOwner(mac);
    const second = settle(mac.query(insertConfirmed, [OWNER, race, "mac"]));
    assert.ok(await waitingOnAdvisory(mac.pid), "the second confirmation waits on the athlete lock");
    await phone.query("commit");
    const r = await second;
    assert.ok(r.ok, `the second confirmation lands (it used to fail 23505): ${r.code} ${r.message}`);
    await mac.query("commit");
    assert.deepEqual(await liveDebriefs(race), ["mac"], "one live debrief, the later one");
    const phoneRow = (await admin.query(`select superseded_at from race_debriefs where event_id = $1 and lessons = 'phone'`, [race])).rows[0];
    assert.notEqual(phoneRow.superseded_at, null, "the first is kept, superseded");
  });

  test("race debriefs: a proposal confirmed on one device while another writes a revision; both land, the later is live", async (t) => {
    if (unavailable(t)) return;
    const race = await pastRace();
    const proposal = (await admin.query(`insert into race_debriefs (user_id, event_id, lessons, proposed_by, confirmed_at)
      values ($1, $2, 'proposal', 'coach', null) returning id`, [OWNER, race])).rows[0].id;
    const confirmer = await connect(), writer = await connect();
    await beginAsOwner(confirmer);
    assert.equal((await confirmer.query(`update race_debriefs set confirmed_at = now() where id = $1`, [proposal])).rowCount, 1);
    await beginAsOwner(writer);
    const revision = settle(writer.query(insertConfirmed, [OWNER, race, "revision"]));
    assert.ok(await waitingOnAdvisory(writer.pid), "the revision waits on the athlete lock the confirm holds");
    await confirmer.query("commit");
    const r = await revision;
    assert.ok(r.ok, `${r.code} ${r.message}`);
    await writer.query("commit");
    assert.deepEqual(await liveDebriefs(race), ["revision"], "the revision supersedes the confirmed proposal");
  });

  test("race debriefs: no duplicate-key failure or deadlock among concurrent athlete and coach writes to one race", async (t) => {
    if (unavailable(t)) return;
    const race = await pastRace();
    const workers = await Promise.all(Array.from({ length: 6 }, () => connect()));
    const unexpected = [];
    const counts = {};
    const pending = `select id from race_debriefs where event_id = $1 and confirmed_at is null and dismissed_at is null
                      order by created_at limit 1`;
    const ops = {
      // The athlete's typed debrief or revision, on any device.
      async write(c, i) {
        await beginAsOwner(c);
        await c.query(insertConfirmed, [OWNER, race, `typed ${i}`]);
      },
      // The coach proposes (service role: no lock, supersedes nothing).
      async propose(c, i) {
        await beginAsService(c);
        await c.query(`insert into race_debriefs (user_id, event_id, lessons, proposed_by, confirmed_at)
                       values ($1, $2, $3, 'coach', null)`, [OWNER, race, `proposed ${i}`]);
      },
      // The athlete confirms the oldest waiting proposal (one tap).
      async confirm(c) {
        await beginAsOwner(c);
        await c.query(`update race_debriefs set confirmed_at = now()
          where event_id = $1 and confirmed_at is null and dismissed_at is null and id = (${pending})`, [race]);
      },
      async dismiss(c) {
        await beginAsOwner(c);
        await c.query(`update race_debriefs set dismissed_at = now()
          where event_id = $1 and confirmed_at is null and dismissed_at is null and id = (${pending})`, [race]);
      },
      // The athlete withdraws the live debrief.
      async withdraw(c) {
        await beginAsOwner(c);
        await c.query(`update race_debriefs set superseded_at = now()
          where event_id = $1 and confirmed_at is not null and superseded_at is null`, [race]);
      },
    };
    const names = Object.keys(ops);
    await Promise.all(workers.map(async (c, w) => {
      for (let i = 0; i < 30; i++) {
        const name = names[(w * 3 + i * 7) % names.length];
        try {
          await ops[name](c, w * 100 + i);
          await c.query("commit");
          counts[name] = (counts[name] ?? 0) + 1;
        } catch (e) {
          await c.query("rollback").catch(() => {});
          // The open-proposal cap (#116: 5 waiting debriefs) refusing a
          // proposal is the system working, not a race.
          if (name === "propose" && e.code === "54000") counts.capped = (counts.capped ?? 0) + 1;
          else unexpected.push(`${name}: ${e.code} ${e.message}`);
        }
      }
    }));
    assert.deepEqual(unexpected, [], "no 23505 (live index), deadlock (40P01), lock timeout (55P03) or other failure");
    for (const n of names) assert.ok((counts[n] ?? 0) > 0, `${n} happened: ${JSON.stringify(counts)}`);
    assert.ok((await liveDebriefs(race)).length <= 1, "never two live debriefs");
    const waiting = await admin.query(
      `select count(*)::int as n from race_debriefs where event_id = $1 and confirmed_at is null and dismissed_at is null`,
      [race]);
    assert.ok(waiting.rows[0].n <= 5, `the cap holds under concurrent proposals: ${waiting.rows[0].n} waiting`);
  });

  // ---- ST-54 (BE-099): direct owner writes to plan_phases -------------------
  // The owner's RLS writes, not replace_training_plan. A user of its own per
  // case, because a user has one live plan.
  const newUser = async () => {
    const id = randomUUID();
    await admin.query(`insert into auth.users (id, email) values ($1, $2)`, [id, `${id}@example.test`]);
    return id;
  };
  const beginAs = async (c, user) => {
    await beginAsOwner(c);
    await c.query("select set_config('app.user_id', $1, true)", [user]);
  };
  const newPlan = async (user, lead = null) => (await admin.query(
    `insert into training_plans (user_id, objective, starts_on, ends_on, lead)
     values ($1, 'Race plan', '2027-01-01', '2027-12-31', $2) returning id`, [user, lead])).rows[0].id;
  const phaseSql = `insert into plan_phases (user_id, plan_id, position, name, starts_on, ends_on, modality, block_lead)
    values ($1, $2, $3, $4, $5, $6, $7, $8) returning id`;
  const phaseArgs = (user, plan, position, from, to, modality = "both", lead = null) =>
    [user, plan, position, `P${position}`, from, to, modality, lead];
  const overlaps = async (plan) => (await admin.query(
    `select count(*)::int as n from plan_phases a join plan_phases b on a.plan_id = b.plan_id and a.id < b.id
      where a.plan_id = $1 and (a.modality = 'both' or b.modality = 'both' or a.modality = b.modality)
        and daterange(a.starts_on, a.ends_on, '[]') && daterange(b.starts_on, b.ends_on, '[]')`, [plan])).rows[0].n;

  test("ST-54: two owner inserts of overlapping phases: the second waits for the first, then is refused", async (t) => {
    if (unavailable(t)) return;
    const user = await newUser(), plan = await newPlan(user);
    const one = await connect(), two = await connect();
    await beginAs(one, user);
    await one.query(phaseSql, phaseArgs(user, plan, 0, "2027-01-01", "2027-02-01"));
    await beginAs(two, user);
    const second = settle(two.query(phaseSql, phaseArgs(user, plan, 1, "2027-01-15", "2027-03-01")));
    const waited = await waitingOnLock(two.pid);
    await one.query("commit");
    const r = await second;
    await two.query(r.ok ? "commit" : "rollback");
    assert.equal(await overlaps(plan), 0, "no two phases of one side share a day");
    assert.deepEqual([waited, r.ok, r.code], [true, false, "23P01"]);
  });

  test("ST-54: two owner updates that only together overlap: the second is refused; one that does not, lands", async (t) => {
    if (unavailable(t)) return;
    const user = await newUser(), plan = await newPlan(user);
    const a = (await admin.query(phaseSql, phaseArgs(user, plan, 0, "2027-01-01", "2027-01-31"))).rows[0].id;
    const b = (await admin.query(phaseSql, phaseArgs(user, plan, 1, "2027-03-01", "2027-03-31"))).rows[0].id;
    for (const [bStart, lands] of [["2027-02-10", false], ["2027-02-21", true]]) {
      await admin.query(`update plan_phases set ends_on = '2027-01-31' where id = $1`, [a]);
      const one = await connect(), two = await connect();
      await beginAs(one, user);
      await one.query(`update plan_phases set ends_on = '2027-02-20' where id = $1`, [a]);
      await beginAs(two, user);
      const second = settle(two.query(`update plan_phases set starts_on = $2 where id = $1`, [b, bStart]));
      const waited = await waitingOnLock(two.pid);
      await one.query("commit");
      const r = await second;
      await two.query(r.ok ? "commit" : "rollback");
      assert.equal(await overlaps(plan), 0, "no overlap");
      assert.deepEqual([waited, r.ok, r.code], lands ? [true, true, undefined] : [true, false, "23P01"]);
    }
  });

  test("ST-54: a season lead change and a phase write at once cannot leave two leads in one block", async (t) => {
    if (unavailable(t)) return;
    for (const first of ["lead", "phase"]) {
      const user = await newUser(), plan = await newPlan(user, "strength");
      await admin.query(phaseSql, phaseArgs(user, plan, 0, "2027-01-01", "2027-02-01", "strength"));
      const ops = {
        lead: (c) => c.query(`update training_plans set lead = 'endurance' where id = $1`, [plan]),
        phase: (c) => c.query(phaseSql, phaseArgs(user, plan, 1, "2027-01-10", "2027-02-10", "running", "strength")),
      };
      const one = await connect(), two = await connect();
      await beginAs(one, user);
      await ops[first](one);
      await beginAs(two, user);
      const second = settle(ops[first === "lead" ? "phase" : "lead"](two));
      const waited = await waitingOnLock(two.pid);
      await one.query("commit");
      const r = await second;
      await two.query(r.ok ? "commit" : "rollback");
      assert.deepEqual([waited, r.ok, r.code], [true, false, "23P01"], `${first} first: the other waits, then is refused`);
    }
  });

  test("ST-62: a phase write and a change of its plan at once: the second waits, then is judged on what the first left", async (t) => {
    if (unavailable(t)) return;
    const ops = {
      narrow: (c, { plan }) => c.query(`update training_plans set ends_on = '2027-06-30' where id = $1`, [plan]),
      supersede: (c, { plan }) => c.query(`update training_plans set superseded_at = now() where id = $1`, [plan]),
      late: (c, { user, plan }) => c.query(phaseSql, phaseArgs(user, plan, 1, "2027-07-01", "2027-07-31")),
      text: (c, { phase }) => c.query(`update plan_phases set focus = 'edited' where id = $1`, [phase]),
    };
    for (const [first, second, code] of [
      ["narrow", "late", "23514"], ["late", "narrow", "23514"],
      ["supersede", "late", "23514"], ["supersede", "text", "23514"],
      ["text", "supersede", undefined], // edited while live, then superseded
    ]) {
      const user = await newUser(), plan = await newPlan(user);
      const phase = (await admin.query(phaseSql, phaseArgs(user, plan, 0, "2027-01-01", "2027-01-31"))).rows[0].id;
      const one = await connect(), two = await connect();
      await beginAs(one, user);
      await ops[first](one, { user, plan, phase });
      await beginAs(two, user);
      const pending = settle(ops[second](two, { user, plan, phase }));
      const waited = await waitingOnLock(two.pid);
      await one.query("commit");
      const r = await pending;
      await two.query(r.ok ? "commit" : "rollback");
      assert.deepEqual([waited, r.code], [true, code], `${first} first, then ${second}`);
    }
  });

  test("#257: an owner's edit of many phases waits for another before it locks any phase", async (t) => {
    if (unavailable(t)) return;
    // Both ways round, as in the #254 case: scan order is the planner's.
    for (const [held, next] of [[0, 1], [1, 0]]) {
      const user = await newUser();
      const plan = await newPlan(user);
      const ids = [];
      for (const [i, from, to] of [[0, "2027-01-01", "2027-01-20"], [1, "2027-03-01", "2027-03-20"]]) {
        ids.push((await admin.query(phaseSql, phaseArgs(user, plan, i, from, to))).rows[0].id);
      }
      const one = await connect(), many = await connect();
      const rename = (n) => settle(one.query(`update plan_phases set focus = 'mine' where id = $1`, [ids[n]]));
      await beginAs(one, user);
      assert.ok((await rename(held)).ok);
      await beginAs(many, user);
      const shift = settle(many.query(`update plan_phases set starts_on = starts_on + 1, ends_on = ends_on + 1 where plan_id = $1`, [plan]));
      const waited = await waitingOnLock(many.pid);
      const other = await rename(next);
      await one.query(other.ok ? "commit" : "rollback");
      const shifted = await shift;
      await many.query(shifted.ok ? "commit" : "rollback");
      assert.deepEqual([waited, other.code ?? "ok", shifted.code ?? "ok"], [true, "ok", "ok"], `phase ${held} held: the other waits, and neither is a deadlock victim`);
      const rows = (await admin.query(`select focus, starts_on::text as d from plan_phases where plan_id = $1 order by position`, [plan])).rows;
      assert.deepEqual(rows, [{ focus: "mine", d: "2027-01-02" }, { focus: "mine", d: "2027-03-02" }], "both writes landed on both phases");
    }
  });

  test("ST-54: no deadlock or overlap among concurrent phase writes, lead changes and plan replacements", async (t) => {
    if (unavailable(t)) return;
    const user = await newUser();
    await newPlan(user, "balanced");
    const live = `(select id from training_plans where user_id = '${user}' and superseded_at is null)`;
    const workers = await Promise.all(Array.from({ length: 6 }, () => connect()));
    const counts = {}, unexpected = [];
    const day = (n) => new Date(Date.UTC(2027, 0, 1 + n)).toISOString().slice(0, 10);
    const ops = {
      async insert(c, i) {
        await beginAs(c, user);
        await c.query(`insert into plan_phases (user_id, plan_id, position, name, starts_on, ends_on)
          values ($1, ${live}, $2, 'ins', $3, $4)`, [user, 100 + i, day(i % 300), day((i % 300) + 20)]);
      },
      // Every phase of the plan in one statement: several row locks.
      async shift(c) {
        await beginAs(c, user);
        await c.query(`update plan_phases set starts_on = starts_on + 1, ends_on = ends_on + 1 where plan_id = ${live}`);
      },
      async move(c, i) {
        await beginAs(c, user);
        await c.query(`update plan_phases set ends_on = ends_on + 5
          where id = (select id from plan_phases where plan_id = ${live} order by id offset $1 limit 1)`, [i % 3]);
      },
      async lead(c, i) {
        await beginAs(c, user);
        await c.query(`update training_plans set lead = $1 where id = ${live}`, [["strength", "endurance", "balanced"][i % 3]]);
      },
      async replace(c) {
        await beginAsService(c);
        await c.query(`select replace_training_plan($1, 'Again', '2027-01-01', '2027-12-31', null, $2::jsonb, true)`,
          [user, JSON.stringify([{ name: "A", starts_on: day(0), ends_on: day(20) }, { name: "B", starts_on: day(40), ends_on: day(60) }])]);
      },
    };
    const names = Object.keys(ops);
    await Promise.all(workers.map(async (c, w) => {
      for (let i = 0; i < 30; i++) {
        const name = names[(w * 2 + i * 3) % names.length];
        try {
          await ops[name](c, w * 40 + i);
          await c.query("commit");
          counts[name] = (counts[name] ?? 0) + 1;
        } catch (e) {
          await c.query("rollback").catch(() => {});
          // An overlap refused is the rule working.
          if (e.code === "23P01") counts.refused = (counts.refused ?? 0) + 1;
          // So is a write that waited while its plan was replaced (ST-62).
          else if (e.code === "23514" && /was superseded/.test(e.message)) counts.superseded = (counts.superseded ?? 0) + 1;
          else unexpected.push(`${name}: ${e.code} ${e.message}`);
        }
      }
    }));
    assert.deepEqual(unexpected, [], "no deadlock (40P01), lock timeout (55P03) or other failure");
    for (const n of names) assert.ok((counts[n] ?? 0) > 0, `${n} happened: ${JSON.stringify(counts)}`);
    for (const p of (await admin.query(`select id from training_plans where user_id = $1`, [user])).rows) {
      assert.equal(await overlaps(p.id), 0, "no plan holds an overlap");
    }
  });

  // ---- ST-56 (BE-107): copies of one activity arriving together ---------------
  const actSql = `insert into activities (user_id, source, external_id, sport_raw, sport, started_at, elapsed_s, moving_s, fidelity, fit_file_id, raw_file_path)
    values ($1, $2, $3, 'running', 'running', $4, $5, $5, $6, $7, $8)
    on conflict (user_id, source, external_id) do nothing returning id, duplicate_of`;
  const act = (user, source, at, { secs = 3600, fidelity = 10, file = null, path = null } = {}) =>
    [user, source, randomUUID(), at, secs, fidelity, file, path];
  const upload = (user, at, o = {}) => act(user, "fit_upload", at, { fidelity: 40, path: "u/f.fit", ...o });
  // What store.ts attachFile sends: every measurement, not the name.
  const attachSql = `select attach_activity_file($1, $2, $3::jsonb) as attached`;
  const attachArgs = (user, id, at, { secs = 3600, file = null } = {}) => [user, id, JSON.stringify({
    sport_raw: "running", started_at: at, elapsed_s: secs, moving_s: secs, distance_m: 10000, ascent_m: null, descent_m: null,
    avg_hr: 140, max_hr: 160, avg_power_w: null, avg_cadence: null, origin: "garmin_api", fidelity: 30, source_device: null,
    power_source: null, fit_file_id: file, raw_sha256: "a".repeat(64), raw_file_path: "g/f.fit" })];
  const groups = async (user) => {
    const rows = (await admin.query(`select id, source, duplicate_of from activities where user_id = $1`, [user])).rows;
    const live = rows.filter((r) => r.duplicate_of === null);
    for (const r of rows) if (r.duplicate_of) assert.ok(live.some((l) => l.id === r.duplicate_of), "groups are one level deep");
    return { rows: rows.length, live: live.map((r) => r.source).sort() };
  };

  test("ST-56: two sources insert one effort at once: one live row, both records kept, whichever is first", async (t) => {
    if (unavailable(t)) return;
    const at = "2026-11-01T07:00:00Z";
    for (const order of [["garmin", "upload"], ["upload", "garmin"]]) {
      const user = await newUser();
      const args = { garmin: act(user, "garmin", at), upload: upload(user, "2026-11-01T07:00:30Z") };
      const one = await connect(), two = await connect();
      await beginAsService(one);
      await one.query(actSql, args[order[0]]);
      await beginAsService(two);
      const second = settle(two.query(actSql, args[order[1]]));
      const waited = await waitingOnLock(two.pid);
      await one.query("commit");
      const r = await second;
      assert.ok(r.ok, `${r.code} ${r.message}`);
      await two.query("commit");
      assert.deepEqual([waited, await groups(user)], [true, { rows: 2, live: ["fit_upload"] }], order.join(" then "));
    }
  });

  test("ST-56: distinct efforts inserted at once both stay live, and another athlete's import does not wait", async (t) => {
    if (unavailable(t)) return;
    const user = await newUser(), other = await newUser();
    const one = await connect(), two = await connect(), three = await connect();
    await beginAsService(one);
    await one.query(actSql, act(user, "garmin", "2026-11-02T07:00:00Z", { secs: 1200 }));
    await beginAsService(two);
    const second = settle(two.query(actSql, upload(user, "2026-11-02T07:05:00Z", { secs: 1200 })));
    assert.ok(await waitingOnLock(two.pid), "same athlete: queued");
    await beginAsService(three);
    await three.query(actSql, upload(other, "2026-11-02T07:00:00Z", { secs: 1200 }));
    await three.query("commit");
    await one.query("commit");
    assert.ok((await second).ok);
    await two.query("commit");
    assert.deepEqual(await groups(user), { rows: 2, live: ["fit_upload", "garmin"] }, "five minutes apart is two efforts");
    assert.deepEqual(await groups(other), { rows: 1, live: ["fit_upload"] });
  });

  test("ST-56: a file attached to a held summary while its upload is inserted: one live row, either order", async (t) => {
    if (unavailable(t)) return;
    // The summary's start is 10 minutes off, so only what the FIT says (its
    // file id and start) makes the two copies one effort.
    const real = "2026-11-03T07:10:00Z";
    for (const first of ["attach", "insert"]) {
      const user = await newUser();
      const held = (await admin.query(actSql, act(user, "garmin", "2026-11-03T07:00:00Z"))).rows[0].id;
      const ops = {
        attach: (c) => c.query(attachSql, attachArgs(user, held, real, { file: "55:1" })),
        insert: (c) => c.query(actSql, upload(user, real, { file: "55:1" })),
      };
      const one = await connect(), two = await connect();
      await beginAsService(one);
      await ops[first](one);
      await beginAsService(two);
      const second = settle(ops[first === "attach" ? "insert" : "attach"](two));
      const waited = await waitingOnLock(two.pid);
      await one.query("commit");
      const r = await second;
      assert.ok(r.ok, `${r.code} ${r.message}`);
      await two.query("commit");
      assert.deepEqual(await groups(user), { rows: 2, live: ["fit_upload"] }, `${first} first`);
      assert.ok(waited, `${first} first: the other waits`);
    }
  });

  test("#254: an owner's edit of many activities waits for an import before it locks any row", async (t) => {
    if (unavailable(t)) return;
    // The import holds one row, then needs the other. Which of the two an
    // unguarded edit would lock first is the planner's choice, so both ways.
    for (const [held, next] of [[0, 1], [1, 0]]) {
      const user = await newUser();
      const at = ["2026-11-04T07:00:00Z", "2026-11-05T07:00:00Z"];
      const ids = [];
      for (const a of at) ids.push((await admin.query(actSql, act(user, "garmin", a))).rows[0].id);
      const attach = (c, n) => c.query(attachSql, attachArgs(user, ids[n], at[n], { file: `254:${n}` }));
      const sync = await connect(), owner = await connect();
      await beginAsService(sync);
      await attach(sync, held);
      await beginAs(owner, user);
      const edit = settle(owner.query(`update activities set perceived_rpe = 6, rpe_recorded_at = now() where user_id = $1`, [user]));
      const waited = await waitingOnLock(owner.pid);
      const attached = await settle(attach(sync, next));
      await sync.query(attached.ok ? "commit" : "rollback");
      const edited = await edit;
      await owner.query(edited.ok ? "commit" : "rollback");
      assert.deepEqual([waited, attached.code ?? "ok", edited.code ?? "ok"], [true, "ok", "ok"], `import holds row ${held}: the edit waits, and neither is a deadlock victim`);
      const rows = (await admin.query(`select perceived_rpe, fidelity from activities where user_id = $1`, [user])).rows;
      assert.deepEqual(rows, [{ perceived_rpe: 6, fidelity: 30 }, { perceived_rpe: 6, fidelity: 30 }], "both writes landed on both rows");
    }
  });

  test("ST-56: no deadlock and one live row per effort among concurrent inserts, attaches and the owner's edits", async (t) => {
    if (unavailable(t)) return;
    const user = await newUser();
    const efforts = 12;
    const at = (n, off = 0) => new Date(Date.UTC(2026, 10, 5 + n, 7, off)).toISOString();
    const held = [];
    for (let n = 0; n < efforts; n++) held.push((await admin.query(actSql, act(user, "garmin", at(n)))).rows[0].id);
    const jobs = [];
    for (let n = 0; n < efforts; n++) {
      jobs.push(async (c) => { await beginAsService(c); await c.query(attachSql, attachArgs(user, held[n], at(n, 10), { file: `56:${n}` })); });
      jobs.push(async (c) => { await beginAsService(c); await c.query(actSql, upload(user, at(n, 10), { file: `56:${n}` })); });
      jobs.push(async (c) => { await beginAsService(c); await c.query(actSql, act(user, "archive", at(n, 10), { file: `56:${n}`, fidelity: 40 })); });
      jobs.push(async (c) => { await beginAs(c, user); await c.query(`update activities set perceived_rpe = 6, rpe_recorded_at = now() where user_id = $1`, [user]); });
    }
    // Every order of attach, insert and edit happens for some effort.
    for (let i = jobs.length - 1; i > 0; i--) { const j = (i * 7 + 3) % (i + 1); [jobs[i], jobs[j]] = [jobs[j], jobs[i]]; }
    const workers = await Promise.all(Array.from({ length: 8 }, () => connect()));
    const unexpected = [];
    await Promise.all(workers.map(async (c) => {
      for (let job = jobs.shift(); job; job = jobs.shift()) {
        try { await job(c); await c.query("commit"); }
        catch (e) { await c.query("rollback").catch(() => {}); unexpected.push(`${e.code} ${e.message}`); }
      }
    }));
    assert.deepEqual(unexpected, [], "no deadlock (40P01) or other failure");
    const g = await groups(user);
    assert.deepEqual([g.rows, g.live.length], [efforts * 3, efforts], "every record kept, one live row per effort");
  });
});
