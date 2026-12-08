// The Garmin pull lock (ST-142, audit D-6). Pure-rule tests stand in for other
// processes with fake PIDs and a fake `ps`; the crash, signal and
// cross-process tests spawn real Deno processes (testdata/hold-lock.ts), so
// they exercise real PIDs, /bin/ps, flock and signals. No network, no Keychain.
//
//   cd scripts/garmin-mac && deno test --allow-read --allow-write --allow-run --allow-sys=hostname lock.test.ts
import {
  acquireLock,
  type AcquireResult,
  type LockOptions,
  parseEtime,
  parseLock,
  type Probe,
  probePid,
  PS,
  withLock,
} from "./lock.ts";

const FIXTURE = new URL("./testdata/hold-lock.ts", import.meta.url).pathname;
const HOUR = 3_600_000;

function assert(cond: unknown, msg: string): asserts cond {
  if (!cond) throw new Error(msg);
}
function eq<T>(actual: T, expected: T, msg: string): void {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${msg}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
  }
}
const delay = (ms: number) => new Promise((res) => setTimeout(res, ms));

async function lockPath(): Promise<string> {
  // realPath: on macOS the temp dir is under /var, a symlink to /private/var,
  // and an open file's stat() reports the real path. A child granted
  // --allow-read on the /var spelling is then refused on the /private/var one.
  const dir = await Deno.realPath(await Deno.makeTempDir({ prefix: "garmin-lock-" }));
  return `${dir}/garmin-pull.lock`;
}

/** Another run's lock, as pull.ts writes it, with its heartbeat (mtime) `beatAgoMs` old. */
async function seed(
  path: string,
  o: { pid: number; host?: string | null; startedAgoMs?: number; beatAgoMs?: number },
): Promise<string> {
  const text = `${
    JSON.stringify({
      v: 1,
      pid: o.pid,
      host: o.host === undefined ? "this-mac" : o.host,
      started_at: new Date(Date.now() - (o.startedAgoMs ?? 0)).toISOString(),
      mode: "backfill",
      token: crypto.randomUUID(),
    })
  }\n`;
  await Deno.writeTextFile(path, text);
  const t = new Date(Date.now() - (o.beatAgoMs ?? 0));
  await Deno.utime(path, t, t);
  return text;
}

async function exists(path: string): Promise<boolean> {
  return await Deno.stat(path).then(() => true, () => false);
}

/** A fake `ps`: what each PID is, and which PIDs were asked about. */
function fakePs(table: Record<number, Probe>, fallback: Probe = { state: "gone" }) {
  const asked: number[] = [];
  return { asked, probe: (pid: number) => (asked.push(pid), Promise.resolve(table[pid] ?? fallback)) };
}

function opts(path: string, extra: Partial<LockOptions> = {}): LockOptions {
  return { path, pid: 1001, host: "this-mac", heartbeatMs: 60_000, deadMs: 10 * 60_000, graceMs: 50, ...extra };
}

async function done(r: AcquireResult): Promise<void> {
  if (r.acquired) await r.lock.release();
}

// ---------------------------------------------------------------- parsing

Deno.test("parseEtime reads ps's [[dd-]hh:]mm:ss", () => {
  eq(parseEtime("00:07"), 7_000, "mm:ss");
  eq(parseEtime("   12:34\n"), 754_000, "padded");
  eq(parseEtime("01:02:03"), 3_723_000, "hh:mm:ss");
  eq(parseEtime("2-01:02:03"), 2 * 86_400_000 + 3_723_000, "dd-hh:mm:ss");
  eq(parseEtime("garbage"), null, "garbage");
});

Deno.test("parseLock reads this format and the pre-ST-142 one, and nothing else", () => {
  const v1 = parseLock(
    JSON.stringify({ v: 1, pid: 7, host: "m", started_at: "2026-12-08T00:00:00Z", mode: "pull", token: "t" }),
  );
  eq(v1, { pid: 7, host: "m", started_at: "2026-12-08T00:00:00Z", mode: "pull", token: "t" }, "v1");
  const legacy = parseLock("4242 2026-12-08T00:00:00.000Z\n");
  eq(legacy?.pid, 4242, "legacy pid");
  eq(legacy?.legacy, true, "legacy flag");
  eq(legacy?.token, null, "legacy has no token");
  eq(parseLock(""), null, "empty");
  eq(parseLock("{not json"), null, "torn");
  eq(
    parseLock(JSON.stringify({ v: 1, pid: -1, started_at: "x", token: "t", host: null, mode: null })),
    null,
    "bad pid",
  );
});

Deno.test("probePid: this process is running and started before now; an exited child is gone", async () => {
  const me = await probePid(Deno.pid);
  assert(me.state === "running", `own pid: ${JSON.stringify(me)}`);
  assert(
    me.startedAtMs !== null && me.startedAtMs <= Date.now() && me.startedAtMs > Date.now() - HOUR,
    "own start time",
  );
  const child = new Deno.Command(Deno.execPath(), { args: ["--version"], stdout: "null", stderr: "null" }).spawn();
  await child.status;
  eq((await probePid(child.pid)).state, "gone", "exited child");
  eq((await probePid(0)).state, "gone", "pid 0 is nobody's");
});

// ---------------------------------------------------------------- the rule

Deno.test("a lock held by a live PID skips, however long ago that run started", async () => {
  const path = await lockPath();
  const text = await seed(path, { pid: 4242, startedAgoMs: 13 * HOUR, beatAgoMs: 30_000 });
  const ps = fakePs({ 4242: { state: "running", startedAtMs: Date.now() - 13 * HOUR - 2_000 } });
  const lines: Record<string, unknown>[] = [];
  let ran = false;
  const r = await withLock(opts(path, { probe: ps.probe, log: (l) => lines.push(l) }), () => {
    ran = true;
    return Promise.resolve(0);
  });
  eq(r.ran, false, "did not run");
  eq(ran, false, "fn not called");
  eq(await Deno.readTextFile(path), text, "the holder's lock is untouched");
  eq(ps.asked, [4242], "asked ps about the holder");
  eq(lines.length, 1, "one log line");
  eq(lines[0].event, "skipped", "skip is logged");
  eq((lines[0].holder as { pid: number }).pid, 4242, "skip names the holder");
  eq(lines[0].probe, "running", "skip says the holder is running");
  eq(lines[0].heartbeat_age_s, 30, "skip carries the heartbeat age");
});

Deno.test("a dead PID's lock is taken over at once, however fresh its heartbeat", async () => {
  const path = await lockPath();
  await seed(path, { pid: 4242, beatAgoMs: 1_000 });
  const lines: Record<string, unknown>[] = [];
  const r = await withLock(
    opts(path, { probe: fakePs({}).probe, deadMs: 24 * HOUR, log: (l) => lines.push(l) }),
    () => {
      return Deno.readTextFile(path);
    },
  );
  assert(r.ran, "ran");
  eq(parseLock(r.value)?.pid, 1001, "the lock is now this run's");
  eq(lines[0].event, "lock_taken_over", "takeover is logged");
  eq(lines[0].why, "holder_dead", "because the holder is dead");
  eq((lines[0].previous as { pid: number }).pid, 4242, "names the dead holder");
  eq(await exists(path), false, "released at the end");
});

Deno.test("a reused PID (its process started after the lock) is taken over at once", async () => {
  const path = await lockPath();
  await seed(path, { pid: 4242, startedAgoMs: 2 * HOUR, beatAgoMs: 1_000 });
  const ps = fakePs({ 4242: { state: "running", startedAtMs: Date.now() - HOUR } });
  const r = await acquireLock(opts(path, { probe: ps.probe, deadMs: 24 * HOUR }));
  assert(r.acquired, "acquired");
  eq(r.took_over?.why, "pid_reused", "PID reuse");
  await done(r);
});

Deno.test("a lock naming this very PID is a dead run's: taken over without asking ps", async () => {
  const path = await lockPath();
  await seed(path, { pid: 1001, beatAgoMs: 1_000 });
  const ps = fakePs({ 1001: { state: "running", startedAtMs: 0 } });
  const r = await acquireLock(opts(path, { probe: ps.probe }));
  assert(r.acquired, "acquired");
  eq(r.took_over?.why, "pid_reused", "own PID");
  eq(ps.asked, [], "ps not asked");
  await done(r);
});

Deno.test("a live PID whose heartbeat is clearly dead is taken over after the grace wait", async () => {
  const path = await lockPath();
  await seed(path, { pid: 4242, startedAgoMs: HOUR, beatAgoMs: 20 * 60_000 });
  const waits: number[] = [];
  const r = await acquireLock(opts(path, {
    probe: fakePs({ 4242: { state: "running", startedAtMs: Date.now() - HOUR - 1_000 } }).probe,
    sleep: async (ms) => {
      waits.push(ms);
      await delay(ms);
    },
    graceMs: 300,
  }));
  assert(r.acquired, "acquired");
  eq(r.took_over?.why, "heartbeat_dead", "dead heartbeat");
  eq(waits, [300], "waited the grace period once");
  const st = await Deno.stat(path);
  assert(st.mtime && Date.now() - st.mtime.getTime() < 200, "the new lock is born with a fresh heartbeat");
  await done(r);
});

Deno.test("a heartbeat that moves during the grace wait is held (a backfill waking with the Mac)", async () => {
  const path = await lockPath();
  const text = await seed(path, { pid: 4242, startedAgoMs: 9 * HOUR, beatAgoMs: 7 * HOUR });
  const r = await acquireLock(opts(path, {
    probe: fakePs({ 4242: { state: "running", startedAtMs: Date.now() - 9 * HOUR - 1_000 } }).probe,
    // The backfill's timer fires within a minute of waking.
    sleep: async () => await Deno.utime(path, new Date(), new Date()),
  }));
  assert(!r.acquired, "not acquired");
  eq(r.reason, "held", "held");
  eq(await Deno.readTextFile(path), text, "untouched");
});

Deno.test("a pre-ST-142 lock: held while its PID lives (it has no heartbeat), taken over once it is dead", async () => {
  const path = await lockPath();
  await Deno.writeTextFile(path, `4242 ${new Date(Date.now() - 3 * HOUR).toISOString()}\n`);
  const old = new Date(Date.now() - 3 * HOUR);
  await Deno.utime(path, old, old);
  const live = await acquireLock(opts(path, {
    probe: fakePs({ 4242: { state: "running", startedAtMs: Date.now() - 3 * HOUR - 3_000 } }).probe,
  }));
  assert(!live.acquired && live.reason === "held", "a live legacy holder is held despite its old mtime");
  const dead = await acquireLock(opts(path, { probe: fakePs({}).probe }));
  assert(dead.acquired && dead.took_over?.why === "holder_dead", "a dead legacy holder is taken over");
  await done(dead);
});

Deno.test("another host's lock, or an unreadable one, is judged by its heartbeat alone", async () => {
  const path = await lockPath();
  const ps = fakePs({});
  await seed(path, { pid: 4242, host: "other-mac", beatAgoMs: 60_000 });
  const fresh = await acquireLock(opts(path, { probe: ps.probe }));
  assert(!fresh.acquired && fresh.reason === "held" && fresh.probe === "not_checked", "other host, fresh: held");
  await seed(path, { pid: 4242, host: "other-mac", beatAgoMs: HOUR });
  const old = await acquireLock(opts(path, { probe: ps.probe }));
  assert(old.acquired && old.took_over?.why === "heartbeat_dead", "other host, dead heartbeat: taken over");
  await done(old);
  eq(ps.asked, [], "never asks ps about another host's PID");

  await Deno.writeTextFile(path, "?!");
  const junkFresh = await acquireLock(opts(path, { probe: ps.probe }));
  assert(!junkFresh.acquired && junkFresh.reason === "held", "unreadable, fresh: held");
  const t = new Date(Date.now() - HOUR);
  await Deno.utime(path, t, t);
  const junkOld = await acquireLock(opts(path, { probe: ps.probe }));
  assert(junkOld.acquired && junkOld.took_over?.why === "heartbeat_dead", "unreadable, dead heartbeat: taken over");
  await done(junkOld);
});

Deno.test("when ps cannot answer, the heartbeat decides (never treated as dead)", async () => {
  const path = await lockPath();
  await seed(path, { pid: 4242, beatAgoMs: 60_000 });
  const unknown = fakePs({ 4242: { state: "unknown", error: "NotCapable" } });
  const r = await acquireLock(opts(path, { probe: unknown.probe }));
  assert(!r.acquired && r.reason === "held" && r.probe === "unknown", "held on a fresh heartbeat");
});

// ---------------------------------------------------------------- heartbeat

Deno.test("the heartbeat keeps a long run's lock fresh; a hung run's lock is taken over", async () => {
  const path = await lockPath();
  // Tight timings: beat every 25 ms, dead after 200 ms. The run outlives that three times over.
  const t: Partial<LockOptions> = { heartbeatMs: 25, deadMs: 200, graceMs: 60 };
  const startedRun = Date.now();
  const holderRun = withLock(opts(path, { ...t, pid: 1001 }), async () => {
    await delay(600);
    return "finished";
  });
  await delay(400);
  const st = await Deno.stat(path);
  assert(st.mtime && st.mtime.getTime() > startedRun + 200, "mtime moved during the run");
  // The other run cannot identify the PID (start unknown), so only the heartbeat keeps it out.
  const other = await acquireLock(opts(path, {
    ...t,
    pid: 2002,
    probe: fakePs({ 1001: { state: "running", startedAtMs: null } }).probe,
  }));
  assert(!other.acquired && other.reason === "held", `fresh heartbeat holds: ${JSON.stringify(other)}`);
  const r = await holderRun;
  assert(r.ran && r.value === "finished", "the long run finished");
  eq(await exists(path), false, "released");

  // The same run with a heartbeat that never fires (a hung event loop).
  const hung = await acquireLock(opts(path, { ...t, heartbeatMs: 3_600_000, pid: 1001 }));
  assert(hung.acquired, "hung run acquired");
  await delay(300);
  const taker = await acquireLock(opts(path, {
    ...t,
    pid: 2002,
    probe: fakePs({ 1001: { state: "running", startedAtMs: null } }).probe,
  }));
  assert(taker.acquired && taker.took_over?.why === "heartbeat_dead", "a dead heartbeat is taken over");
  await done(hung);
  eq(parseLock(await Deno.readTextFile(path))?.pid, 2002, "the hung run's release left the new lock alone");
  await done(taker);
});

Deno.test("a run whose lock was taken over sees lost, logs it, and its release leaves the new lock", async () => {
  const path = await lockPath();
  const lines: Record<string, unknown>[] = [];
  const r = await acquireLock(opts(path, { heartbeatMs: 20, log: (l) => lines.push(l) }));
  assert(r.acquired, "acquired");
  const newer = await seed(path, { pid: 3003 }); // what a takeover leaves behind
  await delay(80);
  eq(r.lock.lost, true, "lost");
  eq(lines.filter((l) => l.event === "lock_lost").length, 1, "logged once");
  await r.lock.release();
  eq(await Deno.readTextFile(path), newer, "the new holder's lock survives");
});

Deno.test("released in finally when the run throws", async () => {
  const path = await lockPath();
  let threw = false;
  try {
    await withLock(opts(path), () => Promise.reject(new Error("boom")));
  } catch (e) {
    threw = (e as Error).message === "boom";
  }
  eq(threw, true, "the error propagates");
  eq(await exists(path), false, "lock removed");
  eq(await exists(`${path}.guard`), true, "the guard file stays (it is never deleted)");
  const left = [...Deno.readDirSync(path.slice(0, path.lastIndexOf("/")))].map((e) => e.name).filter((n) =>
    n.endsWith(".tmp")
  );
  eq(left, [], "no temp files left");
});

// ---------------------------------------------------------------- concurrency

Deno.test("concurrent acquire in one process: exactly one wins", async () => {
  const path = await lockPath();
  const ps = fakePs({}, { state: "running", startedAtMs: 0 });
  const rs = await Promise.all(
    Array.from({ length: 12 }, (_, i) => acquireLock(opts(path, { pid: 5000 + i, probe: ps.probe }))),
  );
  const won = rs.filter((r) => r.acquired);
  eq(won.length, 1, "one winner");
  const winner = won[0] as Extract<AcquireResult, { acquired: true }>;
  for (const r of rs) if (!r.acquired) eq(r.holder?.pid, winner.lock.info.pid, "every loser names the winner");
  await Promise.all(rs.map(done));
});

Deno.test("concurrent takeover of a dead run's lock: exactly one wins", async () => {
  const path = await lockPath();
  await seed(path, { pid: 4242 });
  const ps = fakePs({ 4242: { state: "gone" } }, { state: "running", startedAtMs: 0 });
  const rs = await Promise.all(
    Array.from({ length: 12 }, (_, i) => acquireLock(opts(path, { pid: 5000 + i, probe: ps.probe }))),
  );
  eq(rs.filter((r) => r.acquired).length, 1, "one winner");
  eq(rs.filter((r) => r.acquired && r.took_over?.why === "holder_dead").length, 1, "one takeover");
  eq(rs.filter((r) => !r.acquired && r.reason === "held").length, 11, "the rest see a live holder");
  await Promise.all(rs.map(done));
});

// ---------------------------------------------------------------- real processes

interface Holder {
  child: Deno.ChildProcess;
  events: Record<string, unknown>[];
  waitFor(event: string): Promise<Record<string, unknown>>;
  finish(): Promise<{ code: number; stderr: string }>;
}

function spawnHolder(path: string, holdMs = 600_000): Holder {
  const dir = path.slice(0, path.lastIndexOf("/"));
  const child = new Deno.Command(Deno.execPath(), {
    args: [
      "run",
      "--no-config",
      `--allow-read=${dir}`,
      `--allow-write=${dir}`,
      `--allow-run=${PS}`,
      "--allow-sys=hostname",
      FIXTURE,
      path,
      String(holdMs),
    ],
    stdout: "piped",
    stderr: "piped",
  }).spawn();
  const events: Record<string, unknown>[] = [];
  const stdout = (async () => {
    let buf = "";
    for await (const chunk of child.stdout.pipeThrough(new TextDecoderStream())) {
      buf += chunk;
      for (let i = buf.indexOf("\n"); i >= 0; i = buf.indexOf("\n")) {
        events.push(JSON.parse(buf.slice(0, i)));
        buf = buf.slice(i + 1);
      }
    }
  })();
  const stderr = new Response(child.stderr).text();
  return {
    child,
    events,
    async waitFor(event) {
      for (let waited = 0; waited < 20_000; waited += 20) {
        const e = events.find((x) => x.event === event);
        if (e) return e;
        await delay(20);
      }
      throw new Error(`no ${event} from ${child.pid}: ${JSON.stringify(events)} ${await stderr}`);
    },
    async finish() {
      const st = await child.status;
      await stdout;
      return { code: st.code, stderr: await stderr };
    },
  };
}

Deno.test("concurrent acquire across processes: exactly one wins, the rest log a skip", async () => {
  const path = await lockPath();
  const hs = Array.from({ length: 6 }, () => spawnHolder(path, 20_000));
  // Every loser exits by itself after its skip line; the winner holds until killed.
  const outcomes = await Promise.all(hs.map(async (h) => {
    for (let waited = 0; waited < 20_000; waited += 20) {
      const e = h.events.find((x) => x.event === "acquired" || x.event === "skipped");
      if (e) return e;
      await delay(20);
    }
    throw new Error(`no outcome from ${h.child.pid}`);
  }));
  const winners = outcomes.filter((e) => e.event === "acquired");
  eq(winners.length, 1, `one winner of ${JSON.stringify(outcomes)}`);
  for (const e of outcomes.filter((x) => x.event === "skipped")) {
    eq((e.holder as { pid: number }).pid, winners[0].pid, "each skip names the winner");
    eq(e.probe, "running", "the winner was checked with ps");
  }
  for (const h of hs) if (h.events.some((x) => x.event === "skipped")) eq((await h.finish()).code, 0, "a skip exits 0");
  const winner = hs.find((h) => h.child.pid === winners[0].pid)!;
  winner.child.kill("SIGTERM");
  eq((await winner.finish()).code, 143, "the winner exits 128+15 on SIGTERM");
  eq(await exists(path), false, "and released the lock");
});

Deno.test("a crashed run's lock (kill -9) is taken over by the next run at once", async () => {
  const path = await lockPath();
  const h = spawnHolder(path);
  await h.waitFor("acquired");
  h.child.kill("SIGKILL");
  await h.finish();
  assert(await exists(path), "a crash leaves the lock behind");
  eq(parseLock(await Deno.readTextFile(path))?.pid, h.child.pid, "naming the crashed run");
  const lines: Record<string, unknown>[] = [];
  // Real ps, and a dead-heartbeat threshold of a day: only the PID check can take it over.
  const r = await withLock(
    { path, mode: "pull", deadMs: 24 * HOUR, log: (l) => lines.push(l) },
    () => Promise.resolve(1),
  );
  assert(r.ran, "the next run ran");
  eq(lines[0].event, "lock_taken_over", "logged");
  eq(lines[0].why, "holder_dead", "because the holder is dead");
  eq((lines[0].previous as { pid: number }).pid, h.child.pid, "names the crashed run");
});

for (const [sig, code] of [["SIGTERM", 143], ["SIGINT", 130], ["SIGHUP", 129]] as const) {
  Deno.test(`${sig} releases the lock and exits ${code}`, async () => {
    const path = await lockPath();
    const h = spawnHolder(path);
    await h.waitFor("acquired");
    h.child.kill(sig);
    const { code: exit } = await h.finish();
    eq(exit, code, "exit code");
    eq(await exists(path), false, "lock released");
    eq(h.events.find((e) => e.event === "interrupted")?.signal, sig, "logged");
  });
}
