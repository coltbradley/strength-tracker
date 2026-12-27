// ST-29 (register: SS-NEW-WRITE-ACCEPTANCE). A set logged now, and its
// correction, must survive whatever happens between the tap and the server.
//
// The PWA's real queue, transport, session handling and database code
// (scripts/lib/pwa-device.mjs) runs a small workout against the real migration
// chain in PGlite, and one fault is put at every request it makes in turn.
// Every scenario ends by reading the rows back from Postgres by exact UUID.
//
// The unit tests (pwa/src/lib/outbox*.test.ts, mutationTransport.test.ts) prove
// each rule against a mocked transport; rehearse-queue-repair.mjs proves the
// repair of an old broken queue. This proves the whole path at once.
//
// Not proven here: the Session screen, Safari's own IndexedDB, hosted Supabase.
//
//   node --test scripts/write-fault-matrix.test.mjs
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { bootChain } from "./lib/pglite-chain.mjs";
import { createServer, Device, passTime } from "./lib/pwa-device.mjs";

let db;
let server;
before(async () => {
  ({ db } = await bootChain({ platformTableGrants: true }));
  await db.exec(`insert into exercises (id, name, primary_muscles, source) values
    ('Fault_Squat', 'Fault Squat', '{}', 'curated'), ('Fault_Row', 'Fault Row', '{}', 'curated')`);
  server = createServer(db);
});
after(() => db?.close());

const rows = async (sql, params) => (await db.query(sql, params)).rows;

// ---- the workout -------------------------------------------------------------------

/** One lifter, one phone, one workout, and what the server must hold in the end. */
class World {
  constructor(options) {
    this.device = new Device(server, options);
    this.owner = randomUUID();
    this.other = randomUUID();
    this.sessionId = randomUUID();
    this.sets = new Map(); // id -> the row as it was queued
    this.corrections = []; // { original, replacement }
    this.notes = new Map(); // set id -> text
    this.started = false;
    this.endedAt = null;
    this.othersSets = [];
    server.writes = 0;
    server.log = [];
    server.onWrite = null;
    server.authReachable = true;
    // The rule that must hold after EVERY commit, not only at the end.
    server.afterCommit = async () => {
      const bad = await rows(
        `select c.original from jsonb_to_recordset($1::jsonb) as c(original uuid, replacement uuid)
          where exists (select 1 from set_voids v where v.set_id = c.original)
            and not exists (select 1 from sets s where s.id = c.replacement)`,
        [JSON.stringify(this.corrections)],
      );
      if (bad.length > 0) this.violation ??= `set ${bad[0].original} was voided before its replacement landed`;
      const stolen = await rows(`select id from sets where id = any($1) and user_id <> $2`, [[...this.sets.keys()], this.owner]);
      if (stolen.length > 0) this.violation ??= `set ${stolen[0].id} was saved as another account's`;
    };
  }

  async open() {
    await db.query(`insert into auth.users (id) values ($1), ($2)`, [this.owner, this.other]);
    this.app = await this.device.boot();
    await this.app.signIn(this.owner);
    return this;
  }

  async relaunch() {
    this.app.kill();
    this.app = await this.device.boot();
  }

  buildSet(exercise, index, typed, reps) {
    return {
      id: randomUUID(), session_id: this.sessionId, exercise_id: exercise, prescription_id: null,
      set_index: index, set_type: "working", reps, performed_at: this.app.now(), rest_seconds_actual: index ? 90 : null,
      rpe: null, duration_seconds: null,
      ...this.app.setLoad.buildSetLoad({ typedValue: typed, typedUnit: "lb", loadEntry: "total", maxTotalKg: 1000 }),
    };
  }

  async start() {
    await this.app.outbox.enqueue({
      kind: "insert", table: "sessions",
      payload: { id: this.sessionId, planned_workout_id: null, started_at: this.app.now() },
    });
    this.started = true;
  }

  async log(set) {
    await this.app.outbox.enqueue({ kind: "insert", table: "sets", payload: set });
    this.sets.set(set.id, set);
    return set;
  }

  /** The Fix sheet's Save (Session.tsx commitCorrection). */
  async correct(original, typed, reps, note) {
    const next = this.app.corrections.correctedSet(original, {
      ...this.app.setLoad.buildSetLoad({ typedValue: typed, typedUnit: "lb", loadEntry: "total", maxTotalKg: 1000 }),
      reps, set_type: original.set_type, rpe: 8,
    });
    // Before the write: the server rule above has to know the pair in time.
    const pair = { original: original.id, replacement: next.id };
    this.corrections.push(pair);
    try {
      await this.app.outbox.enqueueCorrection(this.sessionId, next, original.id, note);
    } catch (e) {
      this.corrections.splice(this.corrections.indexOf(pair), 1);
      throw e;
    }
    this.sets.set(next.id, next);
    if (note !== undefined) this.notes.set(next.id, note);
    return next;
  }

  async finish() {
    const endedAt = this.app.now();
    await this.app.outbox.enqueue({
      kind: "update", table: "sessions", id: this.sessionId,
      patch: { ended_at: endedAt, session_rpe: 7, bodyweight_kg: null, notes: "done" },
    });
    this.endedAt = endedAt;
  }

  /** The workout as the taps a lifter makes. Set 1 is corrected twice. */
  steps() {
    let first, fixed;
    return [
      () => this.start(),
      async () => { first = await this.log(this.buildSet("Fault_Squat", 0, 225, 5)); },
      () => this.log(this.buildSet("Fault_Row", 0, 135, 8)),
      async () => { fixed = await this.correct(first, 235, 5, "belt on"); },
      () => this.correct(fixed, 245, 4, "belt on"),
      () => this.finish(),
    ];
  }

  /** Someone else uses the phone for a set of their own, then hands it back. */
  async otherPersonLogs() {
    const before = await this.device.queue();
    const session = randomUUID();
    const set = { ...this.buildSet("Fault_Row", 0, 95, 10), session_id: session };
    await this.app.outbox.enqueue({
      kind: "insert", table: "sessions", payload: { id: session, planned_workout_id: null, started_at: this.app.now() },
    });
    await this.app.outbox.enqueue({ kind: "insert", table: "sets", payload: set });
    await this.app.flush();
    this.othersSets.push(set.id);
    const mine = (queue) => queue.filter((i) => i.user_id === this.owner);
    assert.deepEqual(mine(await this.device.queue()), mine(before), "another account's flush touched held writes");
    const seen = (await this.app.outbox.inspect()).filter((e) => e.state === "held");
    assert.equal(seen.length, mine(before).filter((i) => i.status !== "receipt").length, "held writes stay visible as held");
    assert.ok(seen.every((e) => e.op === null), "a held write's contents are not shown to another account");
    await this.app.signOut();
    await this.app.signIn(this.owner);
  }

  /** Every write the app accepted is on the server or still in the queue. */
  async nothingLost() {
    assert.equal(this.violation, undefined);
    const queue = (await this.device.queue()).filter((i) => i.status !== "receipt").map((i) => i.op);
    const queued = (table, id) => queue.some((op) => op.table === table && (op.id ?? op.payload?.set_id ?? op.payload?.id) === id);
    const stored = async (table, key, id, and = "") =>
      (await rows(`select 1 from ${table} where ${key} = $1 ${and}`, [id])).length === 1;
    for (const id of this.sets.keys()) assert.ok(queued("sets", id) || await stored("sets", "id", id), `set ${id} is lost`);
    for (const { original } of this.corrections) {
      assert.ok(queued("set_voids", original) || await stored("set_voids", "set_id", original), `void of ${original} is lost`);
    }
    for (const id of this.notes.keys()) {
      assert.ok(queued("set_notes", id) || await stored("set_notes", "set_id", id), `note on ${id} is lost`);
    }
    if (this.started) assert.ok(queued("sessions", this.sessionId) || await stored("sessions", "id", this.sessionId), "the session is lost");
    if (this.endedAt) {
      assert.ok(queue.some((op) => op.kind === "update") ||
        await stored("sessions", "id", this.sessionId, "and ended_at is not null"), "the finish is lost");
    }
  }

  /** Let the queue finish. `taps` is how often Retry failed may be pressed. */
  async drain(taps = 0) {
    await this.app.flush();
    for (let i = 0; i < taps && this.app.outbox.getStatus().dead > 0; i++) {
      await this.app.outbox.retryDead();
      await this.app.flush();
      await this.nothingLost();
    }
  }

  /** The read-back: exactly these UUIDs, with exactly what was logged. */
  async readBack() {
    await this.nothingLost();
    const left = (await this.device.queue()).filter((i) => i.status !== "receipt");
    assert.deepEqual(left.map((i) => `${i.op.table}: ${i.status} ${i.last_error}`), [], "the queue is empty");
    const status = this.app.outbox.getStatus();
    assert.deepEqual([status.pending, status.dead, status.held], [0, 0, 0]);

    const stored = await rows(`select * from sets where session_id = $1`, [this.sessionId]);
    assert.deepEqual(stored.map((r) => r.id).sort(), [...this.sets.keys()].sort(), "exactly the logged UUIDs, each once");
    const num = (v) => (v == null ? null : Number(v));
    for (const row of stored) {
      const sent = this.sets.get(row.id);
      assert.deepEqual(
        { ...row, load_kg: num(row.load_kg), entered_load: num(row.entered_load), rpe: num(row.rpe), performed_at: row.performed_at.toISOString() },
        { ...row, ...sent, user_id: this.owner },
      );
    }
    const voids = await rows(`select set_id, user_id from set_voids where set_id = any($1)`, [[...this.sets.keys()]]);
    assert.deepEqual(voids.map((v) => v.set_id).sort(), this.corrections.map((c) => c.original).sort());
    assert.ok(voids.every((v) => v.user_id === this.owner));
    const notes = await rows(`select set_id, note from set_notes where set_id = any($1)`, [[...this.sets.keys()]]);
    assert.deepEqual(notes.map((n) => `${n.set_id} ${n.note}`).sort(), [...this.notes].map(([id, note]) => `${id} ${note}`).sort());
    const gone = new Set(this.corrections.map((c) => c.original));
    const live = await rows(`select id from v_live_sets where session_id = $1`, [this.sessionId]);
    assert.deepEqual(live.map((r) => r.id).sort(), [...this.sets.keys()].filter((id) => !gone.has(id)).sort(), "one live row per lifted set");
    const [session] = await rows(`select user_id, ended_at, discarded_at from sessions where id = $1`, [this.sessionId]);
    assert.equal(session.user_id, this.owner);
    assert.equal(session.ended_at?.toISOString() ?? null, this.endedAt);
    assert.equal(session.discarded_at, null);
    const others = await rows(`select id from sets where user_id = $1`, [this.other]);
    assert.deepEqual(others.map((r) => r.id).sort(), [...this.othersSets].sort(), "the other account holds only its own sets");
  }

  close() {
    this.app.kill();
    server.onWrite = null;
    server.afterCommit = null;
  }
}

// ---- the faults --------------------------------------------------------------------
// `hit` stands between the phone and one request. `then` is what happens next,
// once the queue has come to rest. `taps` allows the Retry failed button.
const lost = () => { throw new TypeError("fetch failed"); };
const FAULTS = {
  "request lost before the server": { hit: lost },
  "answer lost after the commit": { hit: async (w, commit) => { await commit(); lost(); } },
  "503, not applied": { hit: () => new Response("upstream unavailable", { status: 503 }) },
  "504 after the commit": { hit: async (w, commit) => { await commit(); return new Response("gateway timeout", { status: 504 }); } },
  "401 and the refresh cannot reach the server": {
    hit: (w) => {
      w.deadBefore = w.app.outbox.getStatus().dead;
      w.device.expireToken();
      server.authReachable = false;
      return new Response(JSON.stringify({ code: "PGRST303", message: "JWT expired" }), { status: 401 });
    },
    then: async (w) => {
      assert.equal(w.app.outbox.getStatus().dead, w.deadBefore, "an unreachable refresh is not a refusal");
      server.authReachable = true;
      passTime(61_000); // auth-js answers from its last failure for a minute
    },
  },
  "401 and the session is really over, then sign in and Retry": {
    hit: (w, commit) => { server.revoke(w.owner); w.device.expireToken(); return commit(); },
    then: (w) => w.app.signIn(w.owner),
    taps: 3,
  },
  "sign-out during the request, answer lost, then back": {
    hit: async (w, commit) => { await w.app.signOut(); await commit(); lost(); },
    then: (w) => w.app.signIn(w.owner),
  },
  "another person signs in during a request that lands": {
    hit: async (w, commit) => { await w.app.signOut(); await w.app.signIn(w.other); return commit(); },
    then: (w) => w.otherPersonLogs(),
  },
  "another person signs in during a request that is lost": {
    hit: async (w) => { await w.app.signOut(); await w.app.signIn(w.other); lost(); },
    then: (w) => w.otherPersonLogs(),
  },
  "app closed before the request arrives": { hit: (w) => w.app.kill(), then: (w) => w.relaunch() },
  "app closed after the commit, before the answer": {
    hit: async (w, commit) => { await commit(); w.app.kill(); },
    then: (w) => w.relaunch(),
  },
  "the phone cannot record the answer (IndexedDB aborts)": {
    hit: async (w, commit) => {
      const answer = await commit();
      w.device.failIdb = (store, method) => store === "outbox" && (method === "delete" || method === "put");
      return answer;
    },
    then: (w) => assert.equal(w.device.idbFaultsHit, 1, "the fault was reached"),
  },
};

/** Runs the workout with one fault at request `at` (null: none). */
async function play({ options, offlineFirst, fault, at }) {
  const w = await new World(options).open();
  try {
    let due = false;
    server.onWrite = async (n, _request, commit) => {
      if (n !== at) return undefined;
      due = true;
      return fault.hit(w, commit);
    };
    const rest = async () => {
      await w.app.flush();
      if (!due) return;
      due = false;
      server.onWrite = null;
      await w.nothingLost();
      await fault.then?.(w);
      await w.app.flush();
      await w.nothingLost();
    };
    if (offlineFirst) {
      w.device.online = false;
      for (const step of w.steps()) await step();
      await w.relaunch(); // the whole workout waits on disk through a restart
      assert.equal(server.writes, 0);
      w.device.online = true;
      w.app.window.dispatchEvent(new Event("online"));
      await rest();
    } else {
      for (const step of w.steps()) {
        await step();
        await rest();
      }
    }
    await w.drain(fault?.taps);
    await w.readBack();
    return server.writes;
  } finally {
    w.close();
  }
}

// Direct writes are the fallback while the server lacks a mutation (and the
// kill switch). They share the queue, so one way of filling it is enough.
const WAYS = [
  { way: "mutations", options: { mutations: true }, offlineFirst: true },
  { way: "mutations", options: { mutations: true }, offlineFirst: false },
  { way: "direct writes", options: { mutations: false }, offlineFirst: true },
];
for (const { way, options, offlineFirst } of WAYS) {
  test(`${way}, ${offlineFirst ? "logged offline then sent" : "sent as it is logged"}: one fault at every request`, async (t) => {
    const requests = await play({ options, offlineFirst });
    // Session, two sets, two corrections of replacement + void + note, Finish.
    assert.equal(requests, 10, "with no fault each write is sent once");
    for (const [name, fault] of Object.entries(FAULTS)) {
      await t.test(name, async () => {
        for (let at = 1; at <= requests; at++) {
          try {
            await play({ options, offlineFirst, fault, at });
          } catch (e) {
            throw new Error(`at request ${at}: ${e.message}`, { cause: e });
          }
        }
      });
    }
  });
}

test("faults in any order and number: 40 fixed random runs", async () => {
  const list = Object.values(FAULTS);
  for (let seed = 1; seed <= 40; seed++) {
    let x = seed * 2654435761 % 4294967296; // a small fixed generator, so a failing seed can be rerun
    const random = () => (x = (x * 1664525 + 1013904223) % 4294967296) / 4294967296;
    const w = await new World({ mutations: seed % 4 !== 0 }).open();
    try {
      let due = null;
      server.onWrite = async (_n, _request, commit) => {
        if (due || random() > 0.4) return undefined;
        due = list[Math.floor(random() * list.length)];
        w.device.idbFaultsHit = 0;
        return due.hit(w, commit);
      };
      const rest = async () => {
        for (;;) {
          await w.app.flush();
          if (!due) return;
          const fault = due;
          await fault.then?.(w);
          due = null;
          await w.nothingLost();
        }
      };
      for (const step of w.steps()) {
        // Tapped with no signal, so the queue grows until the next `rest`.
        w.device.online = false;
        await step();
        w.device.online = true;
        if (random() > 0.5) await rest();
      }
      await rest();
      server.onWrite = null;
      await w.drain(4);
      await w.readBack();
    } catch (e) {
      throw new Error(`seed ${seed}: ${e.message}`, { cause: e });
    } finally {
      w.close();
    }
  }
});

// Also the regression for `observeAbort` in outbox.ts: an abort nobody listened
// to is an unhandled rejection, which fails a node:test file.
test("a tap whose save fails on the phone leaves nothing behind, and tapping again saves it once", async () => {
  const w = await new World().open();
  try {
    await w.start();
    // `nth` counts the IndexedDB writes inside one tap's transaction.
    const failing = async (action) => {
      const queued = await w.device.queue();
      let covered = 0;
      for (let nth = 1; ; nth++) {
        let seen = 0;
        w.device.idbFaultsHit = 0;
        w.device.online = false; // only the tap's own writes, no flush
        w.device.failIdb = () => ++seen === nth;
        const failed = await action().then(() => null, (e) => e);
        w.device.failIdb = null;
        if (w.device.idbFaultsHit === 0) {
          assert.equal(failed, null);
          return covered;
        }
        assert.ok(failed, `write ${nth} aborted, so the tap must report a failure`);
        assert.deepEqual(await w.device.queue(), queued, "no part of the tap was kept");
        covered++;
      }
    };
    let set;
    assert.equal(await failing(async () => { set = await w.log(w.buildSet("Fault_Squat", 0, 225, 5)); }), 1);
    // replacement, void, link, note clock, note, cached notes
    assert.equal(await failing(() => w.correct(set, 235, 5, "belt on")), 6);
    w.device.online = true;
    await w.drain();
    await w.readBack();
  } finally {
    w.close();
  }
});

for (const [name, hours] of [["jumps back an hour", -1], ["runs three hours ahead", 3]]) {
  test(`the phone's clock ${name} between a set and its correction`, async () => {
    const w = await new World().open();
    try {
      w.device.online = false;
      const steps = w.steps();
      for (const step of steps.slice(0, 4)) await step();
      w.device.clockOffsetMs = hours * 3_600_000;
      await steps[4]();
      // An edit of a note made on the moved clock is still the later one.
      const [noted] = [...w.notes.keys()];
      await w.app.outbox.enqueue({ kind: "insert", table: "set_notes", payload: { set_id: noted, note: "belt off" } });
      w.notes.set(noted, "belt off");
      w.device.online = true;
      await w.drain();
      await w.readBack();
      assert.deepEqual(server.log.map((l) => l.name), [
        "start_session", "log_set", "log_set", "log_set", "void_set", "set_set_note",
        "log_set", "void_set", "set_set_note", "set_set_note",
      ], "sent in the order tapped, whatever the clock said");
    } finally {
      w.close();
    }
  });
}

test("two open copies of the app flush one queue without sending anything twice", async () => {
  const w = await new World().open();
  try {
    w.device.online = false;
    for (const step of w.steps()) await step();
    const second = await w.device.boot();
    w.device.online = true;
    await Promise.all([w.app.flush(), second.flush()]);
    await w.app.flush();
    assert.equal(server.writes, 10);
    await w.readBack();
    second.kill();
  } finally {
    w.close();
  }
});

test("without Web Locks: closed mid-flush, the next launch waits out the lease and then sends the rest once", async () => {
  for (let at = 1; at <= 10; at++) {
    const w = await new World({ webLocks: false }).open();
    try {
      w.device.online = false;
      for (const step of w.steps()) await step();
      w.device.online = true;
      server.onWrite = async (n, _request, commit) => {
        if (n !== at) return undefined;
        await commit();
        w.app.kill();
      };
      await w.app.flush();
      await w.relaunch();
      await w.app.flush();
      assert.equal(server.writes, at, "the closed app's lease still stands");
      await w.nothingLost();
      passTime(31_000);
      await w.drain();
      await w.readBack();
      assert.equal(server.writes, 11, "only the unanswered write is sent again");
    } finally {
      w.close();
    }
  }
});
