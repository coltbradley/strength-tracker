// One Garmin pull at a time on this Mac (ST-142, audit D-6).
//
// The hourly launchd job, its at-wake run and a hand-started backfill (which
// takes hours) can overlap. Ingest is idempotent, so an overlap does not corrupt
// anything, but it doubles the load on Garmin's API. A lock that outlives its
// run makes every later pull skip until someone notices. So:
//
// THE FILE. `garmin-pull.lock` holds one JSON line written before it becomes
// visible (written to a temp file, then hard-linked into place: link() fails if
// the name exists, so creation is atomic and never half-written):
//   {"v":1,"pid":4242,"host":"mac-mini.local","started_at":"…","mode":"backfill","token":"…"}
// The holder refreshes the file's mtime every HEARTBEAT_MS (one minute): that
// mtime is the heartbeat.
//
// THE RULE, for a run that finds the lock already there:
//   1. Same host and the lock names this very PID: a dead run whose PID this
//      process now has. Taken over.
//   2. Same host, `ps` finds no such PID: the holder is dead (crash, kill -9,
//      power loss). Taken over immediately, however fresh the heartbeat.
//   3. Same host, the PID is running but its process started after the lock
//      was written (plus PID_START_SLACK_MS): the PID was reused by an
//      unrelated process. Taken over immediately.
//   4. Same host, the PID is running and started before the lock: held,
//      however long ago it started (a first backfill runs for many hours),
//      unless its heartbeat is CLEARLY DEAD (below). A pre-ST-142 lock
//      (`<pid> <iso>`, no heartbeat) whose PID passes this check is held
//      with no heartbeat test, because it never had a heartbeat.
//   5. Anything that cannot be checked by PID (another host, an unreadable
//      lock, `ps` unavailable): held unless its heartbeat is clearly dead.
// CLEARLY DEAD means the mtime is older than DEAD_MS (ten missed beats) AND
// it does not move during a further GRACE_MS wait (two beats). The wait is for
// a Mac that has just woken from sleep: launchd fires the missed hourly run at
// wake, when a live backfill's mtime is as old as the sleep, and the
// backfill's timer beats within a minute of waking.
//
// Takeover and release run inside an flock on `garmin-pull.lock.guard` (a
// permanent, empty file), so two runs can never both judge the same lock dead
// and both take it. The kernel drops an flock when its process dies, so the
// guard itself can never go stale. It is held for milliseconds, never across
// a run or the grace wait.
//
// A run whose lock was taken over (its heartbeat stopped for longer than
// DEAD_MS) sees `lost` and logs it; the backfill stops at its next pass. The
// lock is released in `finally` and on SIGINT, SIGTERM and SIGHUP, and only
// if it still holds this run's token.

export const HEARTBEAT_MS = 60_000;
export const DEAD_MS = 10 * HEARTBEAT_MS;
export const GRACE_MS = 2 * HEARTBEAT_MS;
/** `ps` reports whole seconds of elapsed time; a holder's start is never later than its lock by more than this. */
export const PID_START_SLACK_MS = 5_000;
export const PS = "/bin/ps";
const MAX_ATTEMPTS = 5;
const PS_TIMEOUT_MS = 5_000;
const SIGNALS = { SIGHUP: 1, SIGINT: 2, SIGTERM: 15 } as const;

export interface LockInfo {
  pid: number;
  host: string | null;
  started_at: string;
  mode: string | null;
  /** Null only for a pre-ST-142 lock, which had none. */
  token: string | null;
  legacy?: true;
}

/** What `ps` says about a PID. `startedAtMs` is now minus its elapsed time. */
export type Probe =
  | { state: "running"; startedAtMs: number | null }
  | { state: "gone" }
  | { state: "unknown"; error: string };

export type TakeoverWhy = "holder_dead" | "pid_reused" | "heartbeat_dead";

export interface Takeover {
  why: TakeoverWhy;
  previous: LockInfo | null;
  heartbeat_age_ms: number;
}

export interface Skip {
  /** `held`: a live run has the lock. `contended`: the lock changed hands on every attempt. */
  reason: "held" | "contended";
  holder: LockInfo | null;
  heartbeat_age_ms: number | null;
  probe: Probe["state"] | "not_checked";
}

export interface HeldLock {
  readonly info: LockInfo;
  /** True once another run has taken this lock over. This run should stop as soon as it can. */
  readonly lost: boolean;
  release(): Promise<void>;
  /** For signal handlers: no await, no guard (the guard may be held by this same process). */
  releaseSync(): void;
}

export type AcquireResult =
  | { acquired: true; lock: HeldLock; took_over: Takeover | null }
  | ({ acquired: false } & Skip);

export interface LockOptions {
  path: string;
  mode?: string;
  heartbeatMs?: number;
  deadMs?: number;
  graceMs?: number;
  /** This process's PID and host as written into the lock; tests stand in for other processes. */
  pid?: number;
  host?: string | null;
  now?: () => number;
  probe?: (pid: number) => Promise<Probe>;
  sleep?: (ms: number) => Promise<void>;
  log?: (fields: Record<string, unknown>) => void;
}

interface Ctx {
  path: string;
  mode: string | null;
  heartbeatMs: number;
  deadMs: number;
  graceMs: number;
  pid: number;
  host: string | null;
  now: () => number;
  probe: (pid: number) => Promise<Probe>;
  sleep: (ms: number) => Promise<void>;
  log: (fields: Record<string, unknown>) => void;
}

function hostName(): string | null {
  try {
    return Deno.hostname();
  } catch {
    return null; // no --allow-sys=hostname: the lock is still written, just without a host
  }
}

function context(o: LockOptions): Ctx {
  const heartbeatMs = o.heartbeatMs ?? HEARTBEAT_MS;
  return {
    path: o.path,
    mode: o.mode ?? null,
    heartbeatMs,
    deadMs: o.deadMs ?? DEAD_MS,
    graceMs: o.graceMs ?? 2 * heartbeatMs,
    pid: o.pid ?? Deno.pid,
    host: o.host !== undefined ? o.host : hostName(),
    now: o.now ?? Date.now,
    probe: o.probe ?? ((pid) => probePid(pid)),
    sleep: o.sleep ?? ((ms) => new Promise((res) => setTimeout(res, ms))),
    log: o.log ?? (() => {}),
  };
}

/** `ps -o etime` output, `[[dd-]hh:]mm:ss`, in milliseconds. */
export function parseEtime(s: string): number | null {
  const m = /^(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+)$/.exec(s.trim());
  if (!m) return null;
  const [d, h, min, sec] = [m[1], m[2], m[3], m[4]].map((x) => Number(x ?? 0));
  return (((d * 24 + h) * 60 + min) * 60 + sec) * 1000;
}

/**
 * Whether a PID is running on this host, and since when, from /bin/ps (the one
 * subprocess run.sh allows besides `security`). `gone` only when ps exits
 * non-zero having printed nothing at all, which is how both macOS and procps
 * report a missing PID; any other failure is `unknown`, never `gone`.
 */
export async function probePid(pid: number, now: () => number = Date.now): Promise<Probe> {
  if (!Number.isSafeInteger(pid) || pid <= 0) return { state: "gone" };
  const ac = new AbortController();
  const timer = setTimeout(() => ac.abort(), PS_TIMEOUT_MS);
  try {
    const out = await new Deno.Command(PS, {
      args: ["-o", "etime=", "-p", String(pid)],
      env: { LC_ALL: "C" },
      clearEnv: true,
      stdout: "piped",
      stderr: "piped",
      signal: ac.signal,
    }).output();
    const text = new TextDecoder().decode(out.stdout).trim();
    if (out.signal !== null) return { state: "unknown", error: `ps ended by ${out.signal}` };
    if (!text) {
      if (!out.success && out.stderr.length === 0) return { state: "gone" };
      return { state: "unknown", error: `ps exited ${out.code}` };
    }
    const elapsed = parseEtime(text);
    return { state: "running", startedAtMs: elapsed === null ? null : now() - elapsed };
  } catch (e) {
    return { state: "unknown", error: e instanceof Error ? e.name : "error" };
  } finally {
    clearTimeout(timer);
  }
}

/** The lock's content: this format, or the pre-ST-142 `<pid> <iso>`. Null when neither. */
export function parseLock(text: string): LockInfo | null {
  const legacy = /^(\d+) (\S+)\s*$/.exec(text);
  if (legacy) {
    return { pid: Number(legacy[1]), host: null, started_at: legacy[2], mode: null, token: null, legacy: true };
  }
  try {
    const j = JSON.parse(text);
    if (
      j && j.v === 1 && Number.isSafeInteger(j.pid) && j.pid > 0 && typeof j.started_at === "string" &&
      typeof j.token === "string" && (j.host === null || typeof j.host === "string") &&
      (j.mode === null || typeof j.mode === "string")
    ) {
      return { pid: j.pid, host: j.host, started_at: j.started_at, mode: j.mode, token: j.token };
    }
  } catch {
    // not JSON: an unreadable lock, judged by its heartbeat alone
  }
  return null;
}

export interface Observation {
  text: string;
  info: LockInfo | null;
  ino: number | null;
  mtimeMs: number;
}

/** The lock as it is now, content and inode from one open file. Null when there is none. */
async function observe(path: string): Promise<Observation | null> {
  let f: Deno.FsFile;
  try {
    f = await Deno.open(path, { read: true });
  } catch (e) {
    if (e instanceof Deno.errors.NotFound) return null;
    throw e;
  }
  try {
    const st = await f.stat();
    const dec = new TextDecoder();
    const buf = new Uint8Array(4096);
    let text = "";
    for (let n = await f.read(buf); n !== null; n = await f.read(buf)) {
      text += dec.decode(buf.subarray(0, n), { stream: true });
    }
    text += dec.decode();
    return { text, info: parseLock(text), ino: st.ino, mtimeMs: st.mtime?.getTime() ?? 0 };
  } finally {
    f.close();
  }
}

function sameFile(a: Observation, b: Observation): boolean {
  return a.ino === b.ino && a.text === b.text && a.mtimeMs === b.mtimeMs;
}

export type Verdict =
  | { kind: "held"; probe: Probe["state"] | "not_checked" }
  | { kind: "stale"; why: TakeoverWhy; probe: Probe["state"] | "not_checked" }
  /** Heartbeat older than deadMs: stale only if it stays still through the grace wait. */
  | { kind: "suspect"; probe: Probe["state"] | "not_checked" };

/** The rule in the header, for a lock that is already there. */
export async function judge(
  o: Observation,
  ctx: Pick<Ctx, "pid" | "host" | "now" | "deadMs" | "probe">,
): Promise<Verdict> {
  const heartbeatDead = ctx.now() - o.mtimeMs > ctx.deadMs;
  const byHeartbeat = (probe: Verdict["probe"]): Verdict => ({ kind: heartbeatDead ? "suspect" : "held", probe });
  const info = o.info;
  if (!info) return byHeartbeat("not_checked");
  const sameHost = info.host === null || ctx.host === null || info.host === ctx.host;
  if (!sameHost) return byHeartbeat("not_checked");
  if (info.pid === ctx.pid) return { kind: "stale", why: "pid_reused", probe: "not_checked" };
  const p = await ctx.probe(info.pid);
  if (p.state === "gone") return { kind: "stale", why: "holder_dead", probe: p.state };
  if (p.state === "unknown") return byHeartbeat(p.state);
  const lockedAt = Date.parse(info.started_at);
  if (p.startedAtMs !== null && Number.isFinite(lockedAt)) {
    if (p.startedAtMs > lockedAt + PID_START_SLACK_MS) return { kind: "stale", why: "pid_reused", probe: p.state };
    if (info.legacy) return { kind: "held", probe: p.state }; // it never had a heartbeat to judge
  }
  return byHeartbeat(p.state);
}

/** Run `fn` holding the guard flock. Never held across a run or a wait. */
async function guarded<T>(path: string, fn: () => Promise<T>): Promise<T> {
  const g = await Deno.open(`${path}.guard`, { read: true, write: true, create: true });
  try {
    await g.lock(true);
    return await fn();
  } finally {
    g.close(); // closing drops the flock
  }
}

function removeIfMine(path: string, token: string): boolean {
  try {
    if (parseLock(Deno.readTextFileSync(path))?.token !== token) return false;
    Deno.removeSync(path);
    return true;
  } catch (e) {
    if (e instanceof Deno.errors.NotFound) return false;
    throw e;
  }
}

function heldLock(ctx: Ctx, info: LockInfo): HeldLock {
  const token = info.token as string;
  let lost = false;
  let released = false;
  const beat = () => {
    try {
      if (parseLock(Deno.readTextFileSync(ctx.path))?.token !== token) throw new Deno.errors.NotFound();
      const t = new Date(ctx.now());
      Deno.utimeSync(ctx.path, t, t);
    } catch (e) {
      if (e instanceof Deno.errors.NotFound) {
        lost = true;
        clearInterval(timer);
        ctx.log({ event: "lock_lost", note: "another run took this run's lock over", pid: info.pid });
      } else {
        ctx.log({ event: "heartbeat_failed", error: e instanceof Error ? e.name : "error" });
      }
    }
  };
  const timer = setInterval(beat, ctx.heartbeatMs);
  return {
    info,
    get lost() {
      return lost;
    },
    async release() {
      if (released) return;
      released = true;
      clearInterval(timer);
      await guarded(ctx.path, () => Promise.resolve(removeIfMine(ctx.path, token)));
    },
    releaseSync() {
      if (released) return;
      released = true;
      clearInterval(timer);
      removeIfMine(ctx.path, token);
    },
  };
}

type Step =
  | { kind: "won"; took_over: Takeover | null }
  | { kind: "held"; seen: Observation; verdict: Verdict }
  | { kind: "suspect"; seen: Observation; verdict: Verdict }
  | { kind: "again" };

/**
 * Take the lock, or report who holds it. Waits only for a suspect heartbeat's
 * grace period; never for a live holder.
 */
export async function acquireLock(opts: LockOptions): Promise<AcquireResult> {
  const ctx = context(opts);
  await Deno.mkdir(ctx.path.slice(0, ctx.path.lastIndexOf("/")) || ".", { recursive: true });
  const info: LockInfo = {
    pid: ctx.pid,
    host: ctx.host,
    started_at: new Date(ctx.now()).toISOString(),
    mode: ctx.mode,
    token: crypto.randomUUID(),
  };
  const tmp = `${ctx.path}.${info.token}.tmp`;
  await Deno.writeTextFile(tmp, `${JSON.stringify({ v: 1, ...info })}\n`);
  const age = (o: Observation) => Math.max(0, ctx.now() - o.mtimeMs);
  /** link() fails if the name exists: the atomic create. Then a first beat, as the temp file may predate a grace wait. */
  const install = async () => {
    await Deno.link(tmp, ctx.path);
    const t = new Date(ctx.now());
    await Deno.utime(ctx.path, t, t);
  };
  const take = async (seen: Observation, why: TakeoverWhy): Promise<Step> => {
    await Deno.remove(ctx.path).catch((e) => {
      if (!(e instanceof Deno.errors.NotFound)) throw e;
    });
    await install();
    return { kind: "won", took_over: { why, previous: seen.info, heartbeat_age_ms: age(seen) } };
  };
  let last: Step = { kind: "again" };
  try {
    for (let attempt = 0; attempt < MAX_ATTEMPTS; attempt++) {
      last = await guarded(ctx.path, async (): Promise<Step> => {
        try {
          await install();
          return { kind: "won", took_over: null };
        } catch (e) {
          if (!(e instanceof Deno.errors.AlreadyExists)) throw e;
        }
        const seen = await observe(ctx.path);
        if (!seen) return { kind: "again" };
        const verdict = await judge(seen, ctx);
        if (verdict.kind === "stale") return await take(seen, verdict.why);
        return { kind: verdict.kind, seen, verdict };
      });
      if (last.kind === "won") return { acquired: true, lock: heldLock(ctx, info), took_over: last.took_over };
      if (last.kind === "held") break;
      if (last.kind === "suspect") {
        const before = last.seen;
        await ctx.sleep(ctx.graceMs);
        const after = await guarded(ctx.path, async (): Promise<Step> => {
          const now = await observe(ctx.path);
          if (now && sameFile(before, now)) return await take(now, "heartbeat_dead");
          return { kind: "again" }; // it beat, or changed hands: judge it afresh
        });
        if (after.kind === "won") return { acquired: true, lock: heldLock(ctx, info), took_over: after.took_over };
      }
    }
  } finally {
    await Deno.remove(tmp).catch(() => {});
  }
  if (last.kind === "held" || last.kind === "suspect") {
    return {
      acquired: false,
      reason: last.kind === "held" ? "held" : "contended",
      holder: last.seen.info,
      heartbeat_age_ms: age(last.seen),
      probe: last.verdict.probe,
    };
  }
  return { acquired: false, reason: "contended", holder: null, heartbeat_age_ms: null, probe: "not_checked" };
}

export type LockRun<T> = { ran: true; value: T } | ({ ran: false } & Skip);

/**
 * Run `fn` under the lock, or log one `skipped` line and return without
 * running it. Logs a takeover. Releases in `finally` and on SIGINT, SIGTERM and
 * SIGHUP (exiting 128 + the signal number, as a shell would report it).
 */
export async function withLock<T>(opts: LockOptions, fn: (lock: HeldLock) => Promise<T>): Promise<LockRun<T>> {
  const log = opts.log ?? (() => {});
  const r = await acquireLock(opts);
  if (!r.acquired) {
    const { acquired: _, ...skip } = r;
    log({
      event: "skipped",
      note: skip.reason === "held" ? "another pull holds the lock" : "the lock kept changing hands",
      reason: skip.reason,
      holder: skip.holder &&
        { pid: skip.holder.pid, host: skip.holder.host, mode: skip.holder.mode, started_at: skip.holder.started_at },
      heartbeat_age_s: skip.heartbeat_age_ms === null ? null : Math.round(skip.heartbeat_age_ms / 1000),
      probe: skip.probe,
    });
    return { ran: false, ...skip };
  }
  const lock = r.lock;
  if (r.took_over) {
    const p = r.took_over.previous;
    log({
      event: "lock_taken_over",
      why: r.took_over.why,
      previous: p && { pid: p.pid, host: p.host, mode: p.mode, started_at: p.started_at },
      heartbeat_age_s: Math.round(r.took_over.heartbeat_age_ms / 1000),
    });
  }
  const handlers = (Object.keys(SIGNALS) as (keyof typeof SIGNALS)[]).map((sig) => {
    const h = () => {
      lock.releaseSync();
      log({ event: "interrupted", signal: sig, note: "lock released" });
      Deno.exit(128 + SIGNALS[sig]);
    };
    Deno.addSignalListener(sig, h);
    return [sig, h] as const;
  });
  try {
    return { ran: true, value: await fn(lock) };
  } finally {
    for (const [sig, h] of handlers) Deno.removeSignalListener(sig, h);
    // Logged, not thrown: a failed release must not hide the run's own result
    // or error. A lock left behind names this PID, which is dead by the next run.
    await lock.release().catch((e) => log({ event: "release_failed", error: e instanceof Error ? e.name : "error" }));
  }
}
