// Records what the REAL `sync_pull` answers, for the Swift pull engine to
// replay (native/StrengthSync, ST-167). The whole migration chain runs in
// PGlite, the fixture users of sync-harness.mjs write, and a device pulls the
// way PullEngine does: group by group, page by page. Each request and the exact
// text of each answer go in the recording, with the rows RLS lets that account
// SELECT after each pass, computed without the pull.
//
// The recording holds made-up users only.
import { bootChain } from "./pglite-chain.mjs";
import { REALTIME_SHIM, A, B, ids, fixtureSql, mutationWaves, pgliteAdapter, rlsReference } from "./sync-harness.mjs";

/** StreamGroup.all in native/StrengthStore. The replay fails if they differ. */
export const GROUPS = [
  ["ledger", ["my_mutations"]],
  ["plan", ["my_config", "my_plan"]],
  ["training", ["my_training"]],
  ["library", ["library", "my_prefs"]],
  ["body", ["my_body"]],
  ["endurance", ["my_endurance"]],
];
const LIMIT = 12;

export async function recordSyncPull() {
  const { db } = await bootChain({ platformTableGrants: true });
  try {
    // The seed is generated and large; these tests need two library rows.
    await db.exec(`insert into exercises (id, name, source, equipment) values
      ('Barbell_Squat', 'Barbell Squat', 'free-exercise-db', 'barbell'),
      ('Barbell_Deadlift', 'Barbell Deadlift', 'free-exercise-db', 'barbell')`);
    await db.exec(REALTIME_SHIM);
    await db.exec(fixtureSql());
    const a = pgliteAdapter(db);
    const devices = new Map([A, B].map((u) => [u, new Map(GROUPS.map(([g]) => [g, { cursor: "{}", midRound: false }]))]));
    const scenarios = [];

    /** One pass, as PullEngine.pull. `killAfter`: the device dies when it has
     *  saved that many pages; the next pass resumes. */
    const pass = async (name, uid, { killAfter = Infinity } = {}) => {
      const calls = [];
      let pages = 0;
      const device = devices.get(uid);
      recording: for (const [group, streams] of GROUPS) {
        const at = device.get(group);
        let beganHere = !at.midRound;
        for (;;) {
          const response = await a.withUser(uid, async (q) =>
            (await q(`select public.sync_pull($1::jsonb, $2, $3::text[])::text p`, [at.cursor, LIMIT, streams]))[0].p);
          calls.push({ group, request: `{"p_cursor":${at.cursor},"p_limit":${LIMIT},"p_streams":${JSON.stringify(streams)}}`, response });
          const page = JSON.parse(response);
          // The cursor holds strings and small integers only, so this prints it whole.
          at.cursor = JSON.stringify(page.cursor);
          at.midRound = !page.done && !page.reset;
          if (++pages >= killAfter) break recording;
          if (page.reset) beganHere = true;
          else if (page.done) {
            if (beganHere) break;
            beganHere = true;
          }
        }
      }
      const scenario = { name, owner: uid, killed: killAfter !== Infinity, calls };
      if (killAfter === Infinity) {
        const rows = {};
        for (const [k, r] of await rlsReference(a, uid)) {
          const [t, key] = k.split("\u0000");
          (rows[t] ??= {})[key] = r;
        }
        scenario.rows = rows;
        // v_live_sets as the server answers it, for the local port of it.
        scenario.liveSets = Object.fromEntries(await a.withUser(uid, async (q) =>
          (await q(`select s.id, coalesce(array_agg(l.id::text order by l.performed_at, l.set_index, l.id) filter (where l.id is not null), '{}') sets
                      from sessions s left join v_live_sets l on l.session_id = s.id group by s.id order by s.id`)).map((r) => [r.id, r.sets])));
      }
      scenarios.push(scenario);
    };

    await pass("first pass, killed after three pages", A, { killAfter: 3 });
    await db.exec(`update bodyweight_log set weight_kg = 80.25 where id = '${ids(A).bw}'`);
    await pass("resumed to the end", A);
    await pass("another account, from nothing", B);
    for (const w of mutationWaves()) await db.exec(w);
    await pass("after deletes, discards, moves and edits", A);
    await pass("the other account after the same", B);
    await pass("nothing new", A);

    // An incremental round that needs several pages, killed inside one of
    // them, with a write to a row it already holds before it resumes.
    for (let i = 0; i < 30; i++)
      await db.exec(`insert into sessions (id, user_id, started_at, ended_at) values
        ('000001${String(i).padStart(2, "0")}-0000-4000-8000-0000000000a1', '${A}', now() - interval '${40 + i} days', now() - interval '${40 + i} days' + interval '1 hour')`);
    await pass("an incremental round, killed inside training", A, { killAfter: 3 });
    await db.exec(`update sessions set notes = 'edited while the device was off' where id = '00000100-0000-4000-8000-0000000000a1'`);
    await pass("that round resumed", A);

    // A newer server: a column with a default (a schema bump), and a table
    // this build has never heard of in a stream it pulls.
    await db.exec(`alter table bodyweight_log add column sync_probe numeric not null default 7.50;
      select sync.stream_changed('my_body', true, 'fixture: a column added with a default');
      create table sync_probe_things (id uuid primary key, user_id uuid not null, thing jsonb);
      alter table sync_probe_things enable row level security;
      create policy sync_probe_select on sync_probe_things for select to authenticated using (user_id = (select auth.uid()));
      select sync.register('sync_probe_things', 'my_training', 'owner', array['id']);
      select sync.stream_changed('my_training', false, 'fixture: a new table');
      insert into sync_probe_things values ('0000aaaa-0000-4000-8000-0000000000a1', '${A}', '{"nested": [1.50, null, "x"]}')`);
    await pass("a newer server: schema reset, unknown column and table", A);
    const known = await a.withUser(A, async (q) => q(`select id::text k, to_jsonb(t) r from sync_probe_things t`));
    scenarios.at(-1).rows.sync_probe_things = Object.fromEntries(known.map((x) => [x.k, x.r]));
    await db.exec(`delete from sync_probe_things`);

    // Retention: a delete this device never hears about, pruned.
    await db.exec(`delete from bodyweight_log where id = '${ids(A).bw}';
      update sync.changes set changed_at = now() - interval '200 days'; select sync.prune()`);
    await pass("behind the retention horizon", A);

    // A restore, and the runbook's rebase.
    await db.exec(`select sync.rebase('fixture: restore drill')`);
    await pass("after a restore and sync.rebase", A);

    const streams = (await a.query(`select stream from sync.streams order by 1`)).map((r) => r.stream);
    return { streams, scenarios };
  } finally {
    await db.close();
  }
}

/** The recording with what differs from run to run blanked: clocks, days, the
 *  epoch, transaction ids. Two recordings of one schema are equal under it. */
export const stable = (recording) =>
  JSON.stringify(recording)
    .replace(/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(Z|[+-]\d\d:\d\d)?/g, "<time>")
    .replace(/\d{4}-\d\d-\d\d/g, "<day>")
    .replace(/(\\*"(?:e|w|nw|t|h)\\*": ?\\*")(?:\d+|[0-9a-f]{32})(\\*")/g, "$1#$2")
    .replace(/(\\*"s\\*": ?)\d+/g, "$1#");
