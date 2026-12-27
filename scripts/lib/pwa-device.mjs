// A phone for tests: boots the PWA's REAL write path (pwa/src/lib/sync.ts and
// everything it imports: outbox, mutation transport, owner token, currentUser,
// db.ts, the real supabase-js client) in plain Node, against a real schema in
// PGlite. Used by scripts/write-fault-matrix.test.mjs (ST-29).
//
// What is real: every module under pwa/src/lib, supabase-js and its session
// handling, idb, the migration chain, RLS, `apply_mutation`.
// What is stood in for: IndexedDB (fake-indexeddb), localStorage and Web Locks
// (small fakes below), and the network plus PostgREST/Auth (`createServer`),
// which only has the few routes the outbox sends to.
//
// One `Device` is one phone's storage. `device.boot()` is one launch of the
// app: a fresh copy of the module graph over that storage. `app.kill()` is the
// app being closed: its requests never answer, its timers stop, its database
// connection closes and its lock is freed, and nothing it was doing goes on.
import { registerHooks, stripTypeScriptTypes } from "node:module";
import { setMaxListeners } from "node:events";
import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import "fake-indexeddb/auto";
import { IDBFactory } from "fake-indexeddb";
import { root } from "./pglite-chain.mjs";

const URL_BASE = "https://faults.supabase.co"; // never contacted: fetch is ours
const LIB = pathToFileURL(join(root, "pwa", "src", "lib") + "/").href;
const boots = new Map();
globalThis.__pwaBoots = boots;

// ---- loading pwa/src in Node --------------------------------------------------
// Each launch gets its own copy of the app's modules (`?boot=N`), with that
// launch's fetch, IndexedDB, clock, timers and window as if they were global.
const LAUNCH_GLOBALS =
  "fetch,indexedDB,navigator,window,document,Date,setTimeout,clearTimeout,setInterval,clearInterval";
const ENV = JSON.stringify({ VITE_SUPABASE_URL: URL_BASE, VITE_SUPABASE_ANON_KEY: "anon", DEV: false, PROD: false });

const sources = new Map(); // file URL -> JavaScript, read and stripped once
registerHooks({
  resolve(specifier, context, next) {
    const boot = /\?boot=(\d+)$/.exec(context.parentURL ?? "")?.[0];
    if (!boot) return next(specifier, context);
    if (specifier.startsWith(".")) {
      const url = new URL(specifier, context.parentURL).href;
      for (const ext of ["", ".ts", ".tsx", ".js"]) {
        if (/\.[jt]sx?$/.test(url + ext) && existsSync(fileURLToPath(url + ext))) {
          return { url: url + ext + boot, shortCircuit: true };
        }
      }
      throw new Error(`cannot resolve ${specifier} from ${context.parentURL}`);
    }
    // Packages come from scripts/node_modules: CI's database job installs that
    // and not pwa/node_modules.
    const found = next(specifier, { ...context, parentURL: import.meta.url });
    return specifier === "idb" ? { ...found, url: found.url + boot } : found;
  },
  load(url, context, next) {
    const [file, id] = url.split("?boot=");
    if (!id) return next(url, context);
    if (!sources.has(file)) {
      const text = readFileSync(fileURLToPath(file), "utf8");
      sources.set(file, file.endsWith(".js") ? text : stripTypeScriptTypes(text));
    }
    // One line, so stack traces keep the source's line numbers.
    const prelude = `const {${LAUNCH_GLOBALS}} = globalThis.__pwaBoots.get("${id}"); import.meta.env = ${ENV}; `;
    return { format: "module", source: prelude + sources.get(file), shortCircuit: true };
  },
});

// ---- the browser pieces supabase-js looks for on the real globals ---------------
class MemoryStorage {
  #m = new Map();
  getItem(k) { return this.#m.has(k) ? this.#m.get(k) : null; }
  setItem(k, v) { this.#m.set(String(k), String(v)); }
  removeItem(k) { this.#m.delete(k); }
  clear() { this.#m.clear(); }
}
class PageTarget extends EventTarget {
  visibilityState = "visible";
  constructor() {
    super();
    setMaxListeners(0, this); // every launch's auth client listens on the shared one
  }
}
delete globalThis.BroadcastChannel; // one tab unless a test opens two; it would keep Node alive
globalThis.fetch = () => {
  throw new Error("the fault matrix must never reach the network");
};
// auth-js retries an unreachable refresh for about 25 s of real time. Only its
// own waits are shortened; the number of tries is unchanged.
const realSetTimeout = globalThis.setTimeout;
globalThis.setTimeout = (fn, ms, ...rest) =>
  realSetTimeout(fn, /auth-js/.test(new Error().stack ?? "") ? Math.min(ms ?? 0, 1) : ms, ...rest);
// Time a test skips (`passTime`), for the phone, auth-js and the server alike.
let skippedMs = 0;
const realNow = Date.now;
Date.now = () => realNow() + skippedMs;
export const passTime = (ms) => { skippedMs += ms; };
const realWarn = console.warn;
console.warn = (...args) => {
  if (!/Multiple GoTrueClient instances/.test(String(args[0]))) realWarn(...args);
};

// ---- IndexedDB faults -------------------------------------------------------------
// `device.failIdb = (store, method, value) => boolean`: true aborts the whole
// transaction the way a full disk does, once.
for (const method of ["add", "put", "delete"]) {
  const original = IDBObjectStore.prototype[method];
  IDBObjectStore.prototype[method] = function (...args) {
    const request = original.apply(this, args);
    const device = currentDevice;
    if (device?.failIdb?.(this.name, method, args[0])) {
      device.failIdb = null;
      device.idbFaultsHit++;
      this.transaction.abort();
    }
    return request;
  };
}
let currentDevice = null;

/** Web Locks for one phone: exclusive, first come first served, and freed when
 *  the launch that holds one is killed. */
class Locks {
  #tail = new Map();
  for(app) {
    return {
      request: async (name, _options, run) => {
        const before = this.#tail.get(name) ?? Promise.resolve();
        let free;
        const mine = new Promise((r) => (free = r));
        this.#tail.set(name, before.then(() => mine));
        await before;
        void app.killed.then(free);
        try {
          return await run();
        } finally {
          free();
        }
      },
    };
  }
}

export class Device {
  factory = new IDBFactory();
  storage = new MemoryStorage();
  locks = new Locks();
  failIdb = null;
  idbFaultsHit = 0;
  /** Added to the phone's clock. */
  clockOffsetMs = 0;
  online = true;

  constructor(server, { mutations = true, webLocks = true } = {}) {
    this.server = server;
    this.webLocks = webLocks;
    if (!mutations) this.storage.setItem("strength-log.mutations", "off");
    this.use();
  }

  use() {
    currentDevice = this;
    globalThis.localStorage = this.storage;
    // Set here and not at import: PGlite takes a `window` to mean a browser,
    // so its database has to be booted before the first device is made.
    globalThis.window ??= new PageTarget();
    globalThis.document ??= new PageTarget();
  }

  async boot() {
    this.use();
    const id = String(boots.size + 1);
    const device = this;
    let markKilled;
    const app = { id, device, dead: false, killed: new Promise((r) => (markKilled = r)) };
    const never = () => new Promise(() => {});
    const timers = new Set();
    const connections = new Set();
    const RealDate = Date;
    const alive = (fn) => (...a) => { if (!app.dead) fn(...a); };
    boots.set(id, {
      fetch: async (input, init) => {
        if (app.dead) return never();
        const answer = await device.server.handle(app, input, init).then(
          (response) => ({ response }),
          (error) => ({ error }),
        );
        if (app.dead) return never(); // closed while waiting: nobody hears the answer
        if (answer.error) throw answer.error;
        return answer.response;
      },
      indexedDB: {
        open: (...a) => {
          if (app.dead) throw new DOMException("the app is closed", "InvalidStateError");
          const request = device.factory.open(...a);
          request.addEventListener("success", () => connections.add(request.result));
          return request;
        },
      },
      navigator: {
        get onLine() { return device.online; },
        ...(device.webLocks ? { locks: device.locks.for(app) } : {}),
      },
      window: (app.window = new PageTarget()),
      document: (app.document = new PageTarget()),
      Date: class extends RealDate {
        constructor(...a) {
          if (a.length === 0) super(RealDate.now() + device.clockOffsetMs);
          else super(...a);
        }
        static now() { return RealDate.now() + device.clockOffsetMs; }
      },
      setTimeout: (fn, ms, ...rest) => {
        const t = realSetTimeout(alive(fn), ms, ...rest);
        timers.add(t);
        return t;
      },
      clearTimeout: (t) => { timers.delete(t); clearTimeout(t); },
      setInterval: (fn, ms) => {
        const t = setInterval(alive(fn), ms);
        timers.add(t);
        return t;
      },
      clearInterval: (t) => { timers.delete(t); clearInterval(t); },
    });
    app.kill = () => {
      if (app.dead) return;
      app.dead = true;
      for (const t of timers) clearTimeout(t);
      for (const c of connections) c.close();
      void app.supabase?.auth.stopAutoRefresh();
      markKilled();
    };
    const load = (name) => import(`${LIB}${name}.ts?boot=${id}`);
    app.supabase = (await load("supabase")).supabase;
    app.outbox = (await load("sync")).outbox;
    app.db = await load("db");
    app.currentUser = await load("currentUser");
    app.corrections = await load("corrections");
    app.setLoad = await load("setLoad");
    app.now = () => new (boots.get(id).Date)().toISOString();
    // currentUser reads the stored session before anything is queued.
    await app.supabase.auth.getSession();
    await new Promise((r) => setImmediate(r));
    app.outbox.start(); // main.tsx: flush now, on `online` and on a new identity

    /** Resolves when the work is done or the app was closed under it. */
    app.until = (work) => Promise.race([work, app.killed]);
    app.flush = () => app.until(app.outbox.flush());
    app.signIn = async (userId) => {
      const { error } = await app.supabase.auth.verifyOtp({ email: `${userId}@example.test`, token: "123456", type: "email" });
      if (error) throw error;
      // What useAuth does with every identity change: the cache is one user's.
      await app.db.claimCacheFor(userId);
    };
    app.signOut = async () => {
      await app.supabase.auth.signOut();
      await app.db.claimCacheFor(null);
    };
    return app;
  }

  /** The access token on the phone has run out. */
  expireToken() {
    const key = "sb-faults-auth-token";
    const session = JSON.parse(this.storage.getItem(key));
    session.expires_at = Math.floor(Date.now() / 1000) - 60;
    this.storage.setItem(key, JSON.stringify(session));
  }

  /** The queue as it is on disk, read over a connection of the test's own. */
  async queue() {
    const wait = (request) => new Promise((resolve, reject) => {
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    const db = await wait(this.factory.open("strength-log"));
    try {
      if (!db.objectStoreNames.contains("outbox")) return [];
      return await wait(db.transaction("outbox").objectStore("outbox").getAll());
    } finally {
      db.close();
    }
  }
}

// ---- the server --------------------------------------------------------------------
const lit = (v) => `'${String(v).replaceAll("'", "''")}'`;
const ident = (v) => {
  if (!/^[a-z_]+$/.test(v)) throw new Error(`bad identifier ${v}`);
  return `"${v}"`;
};
const json = (status, body) =>
  new Response(body === null ? null : JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
const httpStatus = (code) =>
  code === "42501" ? 403 : code === "23503" || code === "23505" ? 409 : /^2[23]/.test(code ?? "") ? 400 : 500;
const b64 = (v) => Buffer.from(JSON.stringify(v)).toString("base64url");

/**
 * PostgREST and Auth, as far as the outbox uses them, over one PGlite.
 *
 * `server.onWrite = async (n, request, commit) => Response | undefined` stands
 * between the phone and the n-th data request (1-based). `commit()` runs it for
 * real and returns the true answer; not calling it means it never arrived.
 */
export function createServer(db) {
  const tokens = new Map(); // access token -> user id
  const refreshTokens = new Map();
  const server = {
    onWrite: null,
    afterCommit: null,
    authReachable: true,
    writes: 0,
    log: [],

    session(userId) {
      const now = Math.floor(Date.now() / 1000);
      const access = `${b64({ alg: "none" })}.${b64({ sub: userId, iss: `${URL_BASE}/auth/v1`, exp: now + 3600, jti: randomUUID() })}.sig`;
      const refresh = randomUUID();
      tokens.set(access, userId);
      refreshTokens.set(refresh, userId);
      return {
        access_token: access, refresh_token: refresh, token_type: "bearer", expires_in: 3600, expires_at: now + 3600,
        user: { id: userId, aud: "authenticated", email: `${userId}@example.test`, app_metadata: {}, user_metadata: {}, created_at: "2026-01-01T00:00:00Z" },
      };
    },
    /** End every session the account has, as a revoked sign-in does. */
    revoke(userId) {
      for (const m of [tokens, refreshTokens]) for (const [t, u] of m) if (u === userId) m.delete(t);
    },

    async handle(app, input, init = {}) {
      const url = new URL(typeof input === "string" ? input : (input.url ?? input.href));
      const headers = new Headers(init.headers);
      const body = init.body ? JSON.parse(init.body) : null;
      if (!app.device.online) throw new TypeError("fetch failed");
      if (url.pathname.startsWith("/auth/v1/")) return auth(url, body);
      const n = ++server.writes;
      const commit = async () => {
        const response = await rest(url, headers, body);
        await server.afterCommit?.();
        return response;
      };
      return (await server.onWrite?.(n, { url, body, app }, commit)) ?? commit();
    },
  };

  function auth(url, body) {
    if (!server.authReachable) throw new TypeError("fetch failed");
    if (url.pathname.endsWith("/verify")) return json(200, server.session(body.email.split("@")[0]));
    if (url.pathname.endsWith("/logout")) return json(204, null);
    if (url.pathname.endsWith("/token")) {
      const userId = refreshTokens.get(body.refresh_token);
      return userId
        ? json(200, server.session(userId))
        : json(400, { code: 400, error_code: "refresh_token_not_found", msg: "Invalid Refresh Token: Refresh Token Not Found" });
    }
    throw new Error(`no auth route ${url.pathname}`);
  }

  async function rest(url, headers, body) {
    const token = headers.get("authorization")?.replace(/^Bearer /, "");
    const userId = tokens.get(token);
    if (!userId) return json(401, { code: "PGRST303", message: "JWT expired", details: null, hint: null });
    let sql, params, name, value = false;
    if (url.pathname === "/rest/v1/rpc/apply_mutation") {
      name = body.p_envelope.name;
      sql = "select public.apply_mutation($1::jsonb) as value";
      params = [JSON.stringify(body.p_envelope)];
      value = true;
    } else if (url.pathname === "/rest/v1/rpc/apply_session_patch") {
      name = "apply_session_patch";
      sql = "select public.apply_session_patch($1::uuid, $2::jsonb, $3::jsonb, $4) as value";
      params = [body.p_session_id, JSON.stringify(body.p_patch), JSON.stringify(body.p_field_timestamps), body.p_precondition];
      value = true;
    } else {
      // An upsert, as PostgREST writes it.
      name = url.pathname.replace("/rest/v1/", "");
      const cols = Object.keys(body).map(ident);
      const target = url.searchParams.get("on_conflict").split(",").map(ident).join(", ");
      const merges = /merge-duplicates/.test(headers.get("prefer") ?? "");
      sql = `insert into public.${ident(name)} (${cols.join(", ")})
        select ${cols.join(", ")} from jsonb_populate_record(null::public.${ident(name)}, $1::jsonb)
        on conflict (${target}) do ${merges ? `update set ${cols.map((c) => `${c} = excluded.${c}`).join(", ")}` : "nothing"}`;
      params = [JSON.stringify(body)];
    }
    try {
      const result = await db.transaction(async (tx) => {
        await tx.exec(`set local role authenticated;
          select set_config('app.user_id', ${lit(userId)}, true),
                 set_config('request.headers', ${lit(JSON.stringify(Object.fromEntries(headers)))}, true);`);
        return tx.query(sql, params);
      });
      server.log.push({ name, userId, body, answer: value ? result.rows[0].value : null });
      return value ? json(200, result.rows[0].value) : json(201, null);
    } catch (e) {
      if (!e.code) throw e;
      server.log.push({ name, userId, body, error: `${e.code} ${e.message}` });
      return json(httpStatus(e.code), { code: e.code, message: e.message, details: null, hint: null });
    }
  }
  return server;
}
