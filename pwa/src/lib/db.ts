// IndexedDB layer (idb wrapper). Two stores:
//  - outbox: ordered write queue (auto-increment key preserves enqueue order)
//  - kv: read cache (exercise list, prescriptions, last actuals, active session)

import { openDB, type DBSchema, type IDBPDatabase } from "idb";
import type {
  BodyweightInsert,
  CheckinInsert,
  DailyReadinessUpsert,
  ExercisePrefUpsert,
  FeedbackInsert,
  PainCheckInsert,
  SessionInsert,
  SessionPatch,
  SessionSkipInsert,
  SetInsert,
  SetNoteUpsert,
  SetVoidInsert,
  SessionPatchField,
  SymptomEpisodeInsert,
} from "./types";

/**
 * Rating a session that is ALREADY finished, from Today.
 *
 * Deliberately not `SessionEndPatch`. That shape restates `ended_at`, `notes`
 * and `bodyweight_kg`, and a prompt on Today knows none of them — sending it
 * would blank a note someone typed on the End screen in the act of adding the
 * one number they forgot. One column, and the only column this path may
 * touch. It rides the EXISTING sessions update op rather than a second write
 * path, so it queues, replays, holds for its owner and dead-letters exactly
 * like a finish does.
 */
export interface SessionRatePatch {
  session_rpe: number;
}

/**
 * Every write the app can queue. Growing this union is NOT a version bump:
 * an object store holds whatever shape is put in it, so a new op variant
 * needs no upgrade path — the same reasoning as `last_code` below. The
 * version only moves for a new STORE or index, and then strictly additively.
 */
export type OutboxOp =
  | { kind: "insert"; table: "sessions"; payload: SessionInsert }
  | { kind: "insert"; table: "sets"; payload: SetInsert }
  | { kind: "insert"; table: "set_voids"; payload: SetVoidInsert }
  // set_notes is the one MERGING insert: replaying overwrites (a note edit
  // is last-write-wins), unlike the do-nothing semantics everywhere else
  | { kind: "insert"; table: "set_notes"; payload: SetNoteUpsert }
  // A weigh-in. Client-generated id + do-nothing semantics, so a replay is
  // the same measurement rather than a second one on the same morning.
  | { kind: "insert"; table: "bodyweight_log"; payload: BodyweightInsert }
  | {
      kind: "update";
      table: "sessions";
      id: string;
      // SessionRatePatch is the one-column patch the rate-this-session prompt
      // sends; narrowing this back to SessionPatch would make that write
      // untypeable, and widening the END patch instead would let a prompt on
      // Today blank a note typed on the End screen.
      patch: SessionPatch | SessionRatePatch;
    }
  // Subjective capture rides the SAME queue as sets, which is safe in the one
  // direction that matters: the flusher dead-letters a permanently failing item
  // and keeps going ("keep flushing past dead items"), so a broken check-in
  // cannot hold up somebody's sets. The dependency points endurance -> shared
  // infrastructure, never the reverse.
  //
  // LEGACY: the table is gone (20260916000000). Kept so an op queued before
  // that release still type-checks; it replays, is refused, and shows as dead.
  | { kind: "insert"; table: "daily_readiness"; payload: DailyReadinessUpsert }
  | { kind: "insert"; table: "checkins"; payload: CheckinInsert }
  // A pain check-in with no matching open injury opens one. Queued AHEAD of
  // the check-in that links to it, so the foreign key resolves in replay order.
  | { kind: "insert"; table: "symptom_episodes"; payload: SymptomEpisodeInsert }
  // "Cleared up": the lifter closes an injury. Only closed_on is ever patched.
  | {
      kind: "update";
      table: "symptom_episodes";
      id: string;
      patch: { closed_on: string };
    }
  | { kind: "insert"; table: "pain_checks"; payload: PainCheckInsert }
  // A recorded skip. Same queue, same idempotent replay: "not today" is a fact
  // worth keeping, because report_prompts is the denominator that says whether
  // prompting is working at all.
  | {
      kind: "insert";
      table: "report_prompts";
      payload: {
        id: string;
        user_id: string;
        kind: string;
        scheduled_for: string;
        channel: string;
        skipped: boolean;
      };
    }
  // A problem report from ReportBugSheet. Same queue as everything else,
  // so it survives a dead spot in the gym instead of needing a live
  // connection at the exact moment someone hits send.
  | { kind: "insert"; table: "feedback"; payload: FeedbackInsert }
  // A skipped exercise or skipped warmups, written once at Finish
  // (End.tsx). "on conflict do nothing" like every other append-only insert
  // here — an un-skip earlier in the session never reaches the network.
  | { kind: "insert"; table: "session_skips"; payload: SessionSkipInsert }
  // A per-exercise presentation preference (base weight, plates vs stack,
  // one vs two dumbbells...). The second MERGING insert after set_notes:
  // replay upserts on (user_id, exercise_id), and Postgres keeps whichever
  // write carries the later client-stamped `updated_at`, so an old replay
  // is a no-op rather than a clobber. See lib/exercisePrefsSync.ts.
  | { kind: "insert"; table: "exercise_prefs"; payload: ExercisePrefUpsert };

export interface OutboxItem {
  op: OutboxOp;
  created_at: string;
  retries: number;
  last_error: string | null;
  /** 'dead' = permanently failing, skipped by flush until retryDead() */
  status: "pending" | "dead" | "receipt";
  /**
   * The PostgREST code and HTTP status of the last failure, kept beside the
   * message. `last_error` is prose for a human; these two are what decides
   * whether asking again could ever get a different answer (`deadKind` in
   * outbox.ts). A dead item used to keep only the sentence, so the retry
   * button had to guess — and a retry that cannot work is worse than none.
   *
   * Optional, and NOT a version bump: an object store holds whatever shape
   * you put in it, so a new field on the record needs no upgrade path. Items
   * that died before this shipped carry neither and read as an unknown
   * cause, which is retryable, because refusing to try on no evidence is the
   * worse of the two guesses.
   */
  last_code?: string | null;
  last_status?: number | null;
  /**
   * Who queued this. Payloads leave `user_id` to the database default
   * (auth.uid()), which was safe while one person could ever be signed in and
   * became a data-integrity hazard the moment two could: a set queued offline
   * by one user and flushed after a different user signed in would be stamped,
   * permanently and append-only, with the wrong owner.
   *
   * Optional because items queued before multi-user have no owner recorded.
   * Those are treated as belonging to whoever is signed in, which is exactly
   * what they already were. Null means it was queued while NO identity was
   * known; such an item is held and never claimed by a later sign-in (A-90).
   */
  user_id?: string | null;
  /** Durable join on a correction's original void operation. */
  correction_link?: {
    session_id: string;
    replacement_id: string;
    original_id: string;
  };
  /** Incremented by conditional queue mutations to reject stale flusher writes. */
  revision?: number;
  /** Immutable enqueue-order stamps for mutable session fields. */
  session_patch_timestamps?: Partial<Record<SessionPatchField, string>>;
  /**
   * The id this item is sent under to `apply_mutation` (ST-88). Fixed for the
   * item's life so a retry after a lost response replays the server's first
   * answer instead of writing twice. Replaced only when the item's bytes are
   * rewritten (the prescription link dropped, a load repair) or a dead item is
   * retried: the server ledgers a refusal under the old id, and the same id
   * with other args is refused as `mutation_id_reused`. Optional: items queued
   * before this field get one, persisted, before their first send.
   */
  mutation_id?: string;
}

export interface StrengthDB extends DBSchema {
  outbox: { key: number; value: OutboxItem };
  kv: { key: string; value: unknown };
}

export type Database = IDBPDatabase<StrengthDB>;

let dbPromise: Promise<Database> | null = null;
let dbName = "strength-log";

export function getDb(): Promise<Database> {
  // DATA SAFETY: this database holds unsynced training data (the outbox).
  // App updates must never lose it. If you bump the version, the upgrade
  // callback must be strictly additive (create new stores/indexes, migrate
  // rows forward); never delete the "outbox" or "kv" stores, and never
  // rename the database. Guard old-version branches with
  // `if (oldVersion < N)` so existing data flows through untouched.
  if (dbPromise) return dbPromise;
  // The connection can die underneath a cached promise: WebKit closes it
  // while the PWA is backgrounded (`terminated`), and a newer build's open
  // asks this one to step aside (`blocking`). A cached promise to a dead
  // connection fails every outbox write until a full reload, so both drop it
  // and the next call reopens. A rejected open is dropped for the same
  // reason: one failure must not be remembered forever (CORE-5). Each handler
  // only clears ITS OWN promise, so a late event from an old connection
  // cannot discard a newer, healthy one.
  let mine: Promise<Database> | null = null;
  const forget = () => {
    if (dbPromise === mine) dbPromise = null;
  };
  mine = openDB<StrengthDB>(dbName, 1, {
    upgrade(db) {
      db.createObjectStore("outbox", { autoIncrement: true });
      db.createObjectStore("kv");
    },
    blocking() {
      const p = mine;
      forget();
      void p?.then((db) => db.close()).catch(() => {});
    },
    terminated: forget,
  });
  mine.catch(forget);
  dbPromise = mine;
  return mine;
}

/** Test hook: reset the cached connection so fake-indexeddb starts clean.
 *  We intentionally move to a fresh database name rather than reusing the
 *  same one: backing stores persist across tests in fake-indexeddb, and a
 *  single cached `dbPromise` is enough to leak keys from one test into the
 *  next even when every `beforeEach` sets the same values again.
 */
export function resetDbForTests(): void {
  if (dbPromise) {
    void dbPromise.then((db) => db.close());
  }
  dbPromise = null;
  dbName = `strength-log-${Date.now()}-${Math.random().toString(36).slice(2)}`;
}

// ---- kv cache helpers ------------------------------------------------------

export async function cacheGet<T>(key: string): Promise<T | undefined> {
  const db = await getDb();
  return (await db.get("kv", key)) as T | undefined;
}

interface SessionSetsReceipt {
  version: 1;
  sessionId: string;
  ownerId: string | null;
  revision: number;
  rowCount: number;
  complete: boolean;
}

export interface SessionSetsCacheRead<T> {
  rows: T[] | undefined;
  complete: boolean;
  revision: number;
}

const sessionSetsReceiptKey = (sessionId: string) =>
  "sessionSetsReceipt:" + sessionId;

function sessionIdFromSetCacheKey(key: string): string | null {
  return key.startsWith("sessionSets:")
    ? key.slice("sessionSets:".length)
    : null;
}

function validSessionSetsReceipt(
  value: unknown,
  sessionId: string,
): value is SessionSetsReceipt {
  if (typeof value !== "object" || value === null) return false;
  const receipt = value as Partial<SessionSetsReceipt>;
  return receipt.version === 1 &&
    receipt.sessionId === sessionId &&
    typeof receipt.revision === "number" &&
    Number.isInteger(receipt.revision) &&
    receipt.revision >= 0 &&
    typeof receipt.rowCount === "number" &&
    Number.isInteger(receipt.rowCount) &&
    receipt.rowCount >= 0 &&
    typeof receipt.complete === "boolean" &&
    (receipt.ownerId === null || typeof receipt.ownerId === "string");
}

/** Read the session's array and completeness receipt from one IDB snapshot.
 * Legacy arrays remain displayable but never prove a complete baseline. */
export async function cacheGetSessionSets<T>(
  sessionId: string,
  ownerId: string | null,
): Promise<SessionSetsCacheRead<T>> {
  const db = await getDb();
  const tx = db.transaction("kv", "readonly");
  const [rowsValue, receiptValue] = await Promise.all([
    tx.store.get(cacheKeys.sessionSets(sessionId)),
    tx.store.get(sessionSetsReceiptKey(sessionId)),
  ]);
  await tx.done;
  const rows = Array.isArray(rowsValue) ? rowsValue as T[] : undefined;
  const receipt = validSessionSetsReceipt(receiptValue, sessionId)
    ? receiptValue
    : null;
  const coherent =
    rows !== undefined &&
    receipt !== null &&
    receipt.ownerId === ownerId &&
    receipt.rowCount === rows.length &&
    rows.every((row) =>
      typeof row === "object" &&
      row !== null &&
      (row as { session_id?: unknown }).session_id === sessionId
    );
  const ownerMismatch =
    receipt !== null &&
    receipt.ownerId !== null &&
    receipt.ownerId !== ownerId;
  return {
    rows: ownerMismatch ? undefined : rows,
    complete: coherent && receipt.complete,
    revision: receipt?.revision ?? 0,
  };
}

/** Atomically update the array and its read receipt. Server mode establishes a
 * complete snapshot after a full paged read. Preserve mode is a CAS update
 * from an already complete same-owner snapshot; generic writes invalidate it. */
export async function cacheSetSessionSets<T>(
  sessionId: string,
  rows: readonly T[],
  options: {
    ownerId: string | null;
    mode: "server" | "preserve";
    expectedRevision: number;
    shouldWrite?: () => boolean;
  },
): Promise<number | null> {
  if (
    !rows.every((row) =>
      typeof row === "object" &&
      row !== null &&
      (row as { session_id?: unknown }).session_id === sessionId
    )
  ) {
    throw new Error("session set cache contains a row for another session");
  }
  const db = await getDb();
  const tx = db.transaction("kv", "readwrite");
  const receiptKey = sessionSetsReceiptKey(sessionId);
  const raw = await tx.store.get(receiptKey);
  const prior = validSessionSetsReceipt(raw, sessionId) ? raw : null;
  const revision = prior?.revision ?? 0;
  const currentOwner = prior?.ownerId ?? null;
  const canWrite =
    options.shouldWrite?.() !== false &&
    revision === options.expectedRevision &&
    (options.mode === "server" ||
      (prior?.complete === true && currentOwner === options.ownerId));
  if (!canWrite) {
    tx.abort();
    try {
      await tx.done;
    } catch {
      // An intentional CAS abort is represented by null.
    }
    return null;
  }
  const nextRevision = revision + 1;
  await tx.store.put([...rows], cacheKeys.sessionSets(sessionId));
  await tx.store.put({
    version: 1,
    sessionId,
    ownerId: options.ownerId,
    revision: nextRevision,
    rowCount: rows.length,
    complete: true,
  } satisfies SessionSetsReceipt, receiptKey);
  await tx.done;
  return nextRevision;
}

/**
 * Invalidation epochs, so a read that was in flight when its key was dropped
 * can tell and decline to write its (now stale) answer back (CORE-3). A prefix
 * delete or a full clear bumps the epoch of everything it covers; the reader
 * compares before and after its fetch. Per prefix rather than one global
 * counter, so logging a set (which drops the session-derived families) does
 * not stop an unrelated read from refreshing its own cache entry.
 */
let clearEpoch = 0;
const prefixEpochs = new Map<string, number>();
let epochTick = 0;

/** Changes whenever `key` has been invalidated since the last reading. Compare
 *  two readings; the number itself means nothing. */
export function cacheEpochFor(key: string): number {
  let e = clearEpoch;
  for (const [prefix, n] of prefixEpochs) {
    if (key.startsWith(prefix) && n > e) e = n;
  }
  return e;
}

function bumpPrefixes(prefixes: readonly string[]): void {
  epochTick += 1;
  for (const p of prefixes) prefixEpochs.set(p, epochTick);
}

export async function cacheSet(
  key: string,
  value: unknown,
  shouldWrite: () => boolean = () => true,
): Promise<void> {
  const db = await getDb();
  const sessionId = sessionIdFromSetCacheKey(key);
  if (sessionId !== null) {
    const tx = db.transaction("kv", "readwrite");
    if (!shouldWrite()) {
      tx.abort();
      try {
        await tx.done;
      } catch {
        // A stale guarded write is intentionally skipped.
      }
      return;
    }
    const receiptKey = sessionSetsReceiptKey(sessionId);
    const raw = await tx.store.get(receiptKey);
    if (!shouldWrite()) {
      tx.abort();
      try {
        await tx.done;
      } catch {
        // The captured owner/epoch changed while the receipt was read.
      }
      return;
    }
    const prior = validSessionSetsReceipt(raw, sessionId) ? raw : null;
    const array = Array.isArray(value) ? value : [];
    await tx.store.put(value, key);
    await tx.store.put({
      version: 1,
      sessionId,
      ownerId: prior?.ownerId ?? null,
      revision: (prior?.revision ?? 0) + 1,
      rowCount: array.length,
      complete: false,
    } satisfies SessionSetsReceipt, receiptKey);
    await tx.done;
    return;
  }
  if (!shouldWrite()) return;
  await db.put("kv", value, key);
}

export async function cacheDelete(
  key: string,
  shouldDelete: () => boolean = () => true,
): Promise<void> {
  if (!shouldDelete()) return;
  const db = await getDb();
  if (!shouldDelete()) return;
  bumpPrefixes([key]);
  const sessionId = sessionIdFromSetCacheKey(key);
  if (sessionId !== null) {
    const tx = db.transaction("kv", "readwrite");
    if (!shouldDelete()) {
      await tx.done;
      return;
    }
    await Promise.all([
      tx.store.delete(key),
      tx.store.delete(sessionSetsReceiptKey(sessionId)),
    ]);
    await tx.done;
    return;
  }
  const tx = db.transaction("kv", "readwrite");
  if (!shouldDelete()) {
    await tx.done;
    return;
  }
  await tx.store.delete(key);
  await tx.done;
}

/** Drop every cache entry whose key starts with one of the prefixes.
 *  Used when a write invalidates a whole family (e.g. discarding a session
 *  touches every exercise's history caches). */
export async function cacheDeleteByPrefix(
  prefixes: readonly string[],
  shouldDelete: () => boolean = () => true,
): Promise<void> {
  if (!shouldDelete()) return;
  const db = await getDb();
  if (!shouldDelete()) return;
  const tx = db.transaction("kv", "readwrite");
  const keys = await tx.store.getAllKeys();
  if (!shouldDelete()) {
    await tx.done;
    return;
  }
  bumpPrefixes(prefixes);
  for (const key of keys) {
    if (!shouldDelete()) {
      await tx.done;
      return;
    }
    if (typeof key === "string" && prefixes.some((p) => key.startsWith(p))) {
      void tx.store.delete(key);
      const sessionId = sessionIdFromSetCacheKey(key);
      if (sessionId !== null) void tx.store.delete(sessionSetsReceiptKey(sessionId));
    }
  }
  await tx.done;
}

export interface SessionCacheCloseMutation {
  sessionId: string;
  expectedActiveSessionId: string | null;
  shouldCommit: () => boolean;
  deleteKeys?: readonly string[];
  deletePrefixes?: readonly string[];
  writes?: readonly { key: string; value: unknown }[];
  /** Add one ID to each existing array cache under this prefix. */
  appendUniqueToPrefix?: { prefix: string; value: string };
  clearActivePointer?: boolean;
}

/**
 * Atomically apply cache cleanup for a closed session. The expected pointer
 * and caller-supplied owner/epoch predicate are checked inside the same
 * IndexedDB transaction as every deletion and write, so a stale Finish cannot
 * erase or republish state after a replacement session or account arrives.
 */
export async function cacheCommitSessionClose(
  options: SessionCacheCloseMutation,
): Promise<boolean> {
  const db = await getDb();
  const tx = db.transaction("kv", "readwrite");
  const done = tx.done;
  void done.catch(() => undefined);
  const abort = async (): Promise<false> => {
    try {
      tx.abort();
    } catch {
      // It may already have auto-aborted on a failed request.
    }
    try {
      await done;
    } catch {
      // An intentional stale-fence abort or failed transaction.
    }
    return false;
  };

  try {
    const active = await tx.store.get(cacheKeys.activeSession) as
      | { id?: unknown }
      | undefined;
    const activeId = typeof active?.id === "string" ? active.id : null;
    if (!options.shouldCommit() || activeId !== options.expectedActiveSessionId)
      return await abort();

    const keys = await tx.store.getAllKeys();
    if (!options.shouldCommit()) return await abort();
    const writes = [...(options.writes ?? [])];
    if (options.appendUniqueToPrefix) {
      const { prefix, value } = options.appendUniqueToPrefix;
      for (const key of keys) {
        if (typeof key !== "string" || !key.startsWith(prefix)) continue;
        const current = await tx.store.get(key);
        if (!options.shouldCommit()) return await abort();
        const ids = Array.isArray(current) ? current as string[] : [];
        if (!ids.includes(value)) writes.push({ key, value: [...ids, value] });
      }
    }

    const deleteKeys = new Set(options.deleteKeys ?? []);
    const deletePrefixes = options.deletePrefixes ?? [];
    if (deletePrefixes.length > 0) {
      for (const key of keys) {
        if (
          typeof key === "string" &&
          deletePrefixes.some((prefix) => key.startsWith(prefix))
        ) deleteKeys.add(key);
      }
    }
    for (const key of deleteKeys) {
      await tx.store.delete(key);
      const sessionId = sessionIdFromSetCacheKey(key);
      if (sessionId !== null) await tx.store.delete(sessionSetsReceiptKey(sessionId));
    }
    for (const write of writes) await tx.store.put(write.value, write.key);
    const clearedActivePointer = options.clearActivePointer && activeId === options.sessionId;
    if (clearedActivePointer) await tx.store.delete(cacheKeys.activeSession);
    if (!options.shouldCommit()) return await abort();
    await done;

    const invalidated = new Set<string>([
      ...deleteKeys,
      ...deletePrefixes,
      ...writes.map((write) => write.key),
    ]);
    if (clearedActivePointer) invalidated.add(cacheKeys.activeSession);
    if (invalidated.size > 0) bumpPrefixes([...invalidated]);
    return true;
  } catch (error) {
    await abort();
    throw error;
  }
}

/**
 * Drop the ENTIRE server-data cache. The one caller is sign-out.
 *
 * `kv` mirrors this user's programs, sessions, sets, training maxes and coach
 * notes so the app works offline. Signing out cleared the Supabase session and
 * nothing else, so all of it stayed readable on the device — indefinitely, and
 * to whoever signs in next. That is the first thing that has to be true before
 * a second person ever opens this app in the same browser.
 *
 * `outbox` is deliberately NOT touched. It holds sets that exist nowhere else;
 * the sign-out flow already makes the user discard those explicitly, in their
 * own confirmation step, and a cache drop must never be the thing that does it.
 */
export async function cacheClearAll(): Promise<void> {
  epochTick += 1;
  clearEpoch = epochTick;
  const db = await getDb();
  // The outbox lease is coordination state, not user cache. Preserve a live
  // lease across sign-out so another tab cannot start a concurrent flush in
  // the middle of cache clearing; expired crash residue is cleared normally.
  const tx = db.transaction("kv", "readwrite");
  const leaseKey = "__outbox_flush_lease__";
  const lease = await tx.store.get(leaseKey) as
    | { owner: string; expiresAt: number }
    | undefined;
  // Extraction intent is owner-stamped coordination metadata, no note text.
  // Holding it across an account change lets its owner recover without a new ACK.
  const ownerPendingEntries: [string, unknown][] = [];
  for (const key of await tx.store.getAllKeys()) {
    if (
      typeof key === "string" &&
      (key.startsWith("checkinMemoryRetry:") || key.startsWith("planCreateOperation:"))
    ) ownerPendingEntries.push([key, await tx.store.get(key)]);
  }
  await tx.store.clear();
  for (const [key, value] of ownerPendingEntries) await tx.store.put(value, key);
  if (lease && lease.expiresAt > Date.now()) await tx.store.put(lease, leaseKey);
  await tx.done;
  for (const key of LOCAL_CACHE_KEYS) {
    try {
      storage()?.removeItem(key);
    } catch {
      // storage blocked; the kv half is cleared, which is the data that matters
    }
  }
}

/**
 * Cached user data that lives in localStorage rather than in `kv`, and must be
 * dropped on the same boundary.
 *
 * The coach thread is the whole list. It sat outside every clearing path, so
 * signing out and handing the phone over left the previous person's questions
 * and the coach's answers about their training verbatim on screen for the next
 * one. It is in localStorage rather than `kv` because it is written on every
 * streamed token and reads have to be synchronous; that is a fine reason to
 * store it there and no reason at all to exempt it from ownership.
 */
const LOCAL_CACHE_KEYS = ["strength-log.coach.thread"] as const;

/** The coach thread's storage key. Defined here, beside the clearing path
 *  that has to know about it, so the two can never drift apart. */
export const COACH_THREAD_KEY = LOCAL_CACHE_KEYS[0];

/**
 * Which user the `kv` cache belongs to. Kept in localStorage rather than in
 * `kv` itself, because `kv` is the thing being cleared.
 *
 * Cache keys are NOT namespaced by user, deliberately: the registry below is
 * the single vocabulary for every key in the app, and threading a user id
 * through it would mean every call site could get the prefix wrong. One marker
 * plus "clear when it changes" has one place to be wrong instead of forty.
 */
const CACHE_OWNER_KEY = "strengthLogCacheOwner";

/** Same access pattern as settings.ts: the bare global, guarded. `window` is
 *  not it — node defines localStorage without a window, and the tests run on
 *  the node environment. */
function storage(): Storage | null {
  try {
    return typeof localStorage === "undefined" ? null : localStorage;
  } catch {
    return null; // storage blocked: treat the cache as unowned, which clears
  }
}

function readCacheOwner(): string | null {
  return storage()?.getItem(CACHE_OWNER_KEY) ?? null;
}

/**
 * Make the device cache belong to `userId`, clearing it if it belonged to
 * anyone else. Returns true when it cleared.
 *
 * Signing out is not the only way the person at the device changes: a refresh
 * token can expire and someone else can sign in, with no SIGNED_OUT in between.
 * That path would have shown one user the other's cached plan, sets and
 * training maxes. The outbox is never touched here — it holds unsynced work,
 * and the flusher already refuses to replay one user's writes as another.
 */
export function claimCacheFor(userId: string | null): Promise<boolean> {
  // One claim at a time. Two callers (the cold-start answer and the auth
  // listener) used to interleave: the second read the owner marker while the
  // first's clear was still running, saw "no change", and returned while the
  // clear it should have waited for was in flight (CORE-1, CORE-4). Run each
  // claim to completion, in arrival order, whatever the previous one did.
  const run = claimChain.then(() => claimNow(userId));
  claimChain = run.then(
    () => undefined,
    () => undefined,
  );
  return run;
}

let claimChain: Promise<void> = Promise.resolve();

async function claimNow(userId: string | null): Promise<boolean> {
  // With nowhere to record the owner we cannot detect a change, and treating
  // "unknown" as "someone else" would clear the cache on EVERY load — which
  // would quietly destroy the offline promise for anyone in private mode. Do
  // nothing instead: in those contexts IndexedDB is usually per-session anyway,
  // so the data does not outlive the visit that created it.
  if (storage() === null) return false;

  const previous = readCacheOwner();
  if (previous === userId) return false;

  await cacheClearAll();
  try {
    if (userId === null) storage()?.removeItem(CACHE_OWNER_KEY);
    else storage()?.setItem(CACHE_OWNER_KEY, userId);
  } catch {
    // storage blocked: the cache is cleared, which is the safe half
  }
  return true;
}

/** Every stored kv key under one of the prefixes. Lets a caller PATCH a
 *  cache family instead of dropping it — dropping is wrong offline, where
 *  the refetch that would rebuild it cannot run. */
export async function cacheKeysWithPrefix(
  prefixes: readonly string[],
): Promise<string[]> {
  const db = await getDb();
  const keys = await db.getAllKeys("kv");
  return keys.filter(
    (k): k is string =>
      typeof k === "string" && prefixes.some((p) => k.startsWith(p)),
  );
}

/**
 * THE prefix vocabulary. Every key builder below composes one of these, and
 * every invalidation family is declared from the same constants — so a
 * prefix is written exactly once and "which family does this key belong to"
 * is answered here rather than remembered at each call site. Three screens
 * used to carry hand-copied literal lists, and the one asymmetry between
 * them (finish vs discard) was a real bug.
 */
const P = {
  lastActuals: "lastActuals:",
  loggedExercises: "loggedExercises",
  prescriptions: "rx:",
  sessionRx: "sessionRx:",
  trainingMaxes: "trainingMaxes",
  doneWorkouts: "doneWorkouts:",
  e1rm: "e1rm:",
  volume: "volume:",
  goal: "goal:",
  goals: "goals",
  recordIndex: "recordIndex",
  recentSets: "recent:",
  sessionMeta: "sessionMeta:",
  setNotes: "setNotes:",
  adherence: "adherence:",
  bodyweight: "bodyweight",
  rateSkipped: "rateSkipped:",
} as const;

export const cacheKeys = {
  plannedWorkouts: "plannedWorkouts",
  exercises: "exercises",
  activeSession: "activeSession",
  lastActuals: (excludeSessionId?: string) =>
    `${P.lastActuals}v2:${excludeSessionId ?? "all"}`,
  /** exercise ids with at least one live logged set (History's index) */
  loggedExercises: P.loggedExercises,
  prescriptions: (plannedWorkoutId: string) =>
    `${P.prescriptions}${plannedWorkoutId}`,
  sessionRx: (sessionId: string) => `${P.sessionRx}${sessionId}`,
  sessionExtras: (sessionId: string) => `sessionExtras:${sessionId}`,
  sessionSets: (sessionId: string) => `sessionSets:${sessionId}`,
  /** set ids voided this session (filters merges of server+pending sets) */
  sessionVoids: (sessionId: string) => `sessionVoids:${sessionId}`,
  /** durable replacement set id -> original set id for corrections */
  sessionCorrectionLinks: (sessionId: string) => `sessionCorrectionLinks:${sessionId}`,
  /** entry keys the user marked skipped in this session */
  sessionSkips: (sessionId: string) => `sessionSkips:${sessionId}`,
  /** mid-session exercise substitutions, entry key -> the movement actually
   *  performed. Session-scoped and device-local like extras and skips, and in
   *  no invalidation family for the same reason they are in none: it is a
   *  fact about today's performance, not a projection of anything on the
   *  server, so nothing a set or a session close does can stale it. */
  sessionSwaps: (sessionId: string) => `sessionSwaps:${sessionId}`,
  /** live rest-timer state, so Home round-trips / reloads don't lose it */
  sessionRest: (sessionId: string) => `sessionRest:${sessionId}`,
  /** per-set notes for the in-flight session, set_id -> note */
  sessionSetNotes: (sessionId: string) => `sessionSetNotes:${sessionId}`,
  /** staged End-screen input (sRPE / bodyweight / note), so a trip back to
   *  the session and forward again does not lose what was typed */
  sessionEndDraft: (sessionId: string) => `sessionEndDraft:${sessionId}`,
  /** Stable Finish admission snapshot, isolated by the cache owner and session. */
  sessionFinish: (ownerId: string, sessionId: string) =>
    `sessionFinish:${ownerId}:${sessionId}`,
  /** Session-owned choices live by owner and session, outside derived cache families. */
  sessionPrefs: (ownerId: string, sessionId: string) =>
    `sessionPrefs:${ownerId}:${sessionId}`,
  doneWorkouts: (programId: string) => `${P.doneWorkouts}${programId}`,
  e1rm: (exerciseId: string) => `${P.e1rm}${exerciseId}`,
  volume: (exerciseId: string) => `${P.volume}${exerciseId}`,
  goal: (exerciseId: string) => `${P.goal}${exerciseId}`,
  /** every goal with its progress (v_goal_progress): Record's PINNED set */
  goals: P.goals,
  /** per-exercise last date, recent session count and newest e1RM (Record) */
  recordIndex: P.recordIndex,
  recentSets: (exerciseId: string) => `${P.recentSets}${exerciseId}`,
  /** notes/sRPE/bodyweight for the sessions behind one exercise's history */
  sessionMeta: (exerciseId: string) => `${P.sessionMeta}${exerciseId}`,
  /** per-set notes for one exercise's history */
  setNotes: (exerciseId: string) => `${P.setNotes}${exerciseId}`,
  /** prescribed-vs-achieved for one exercise's history */
  adherence: (exerciseId: string) => `${P.adherence}${exerciseId}`,
  /** every training max ever set */
  trainingMaxes: P.trainingMaxes,
  /** the recent bodyweight series, BOTH sources (v_bodyweight) */
  bodyweight: P.bodyweight,
  /**
   * "Not now" on the rate-this-session prompt, for one session.
   *
   * In NO invalidation family, and that is the whole point: this records an
   * ANSWER the lifter gave, and nothing a later set or session close does can
   * make that answer untrue. Dropping it would put the card back on the screen
   * asking a question they have already declined once, which is the same
   * failure as asking twice for a rating already given.
   */
  rateSkipped: (sessionId: string) => `${P.rateSkipped}${sessionId}`,
  /** the live training plan and its phases (the strategy above programs),
   *  read for the coach's context block. Plan-scoped, so in no invalidation
   *  family: nothing a set or a session does can stale it, and the plan is
   *  written from Claude Desktop, never from this device. */
  trainingPlan: "trainingPlan",
  /** one exercise's demo photos (paths) and how-to steps. Library data, so in
   *  no invalidation family: nothing a set or a session does can stale it,
   *  and a re-seed reaches the device only through the user-change clear. */
  exerciseDemo: (exerciseId: string) => `exerciseDemo:${exerciseId}`,
  // `exercise_prefs` deliberately has NO key here: settings.ts's localStorage
  // envelope already is the device copy, so a kv copy of the server rows
  // would only ever be a staler second answer (see lib/exercisePrefsSync.ts).
};

/**
 * Invalidation families. `data.ts` exposes the verbs (`invalidateForSetChange`
 * / `invalidateForSessionClose`); nothing outside it should name a prefix.
 *
 * Adding a key to `cacheKeys` means deciding which family it joins — and
 * `db.test.ts` fails if it joins none, because it pins the exact survivors.
 */
export const cacheFamilies = {
  /** Future planned prescription reads, excluding a live session's start snapshot. */
  futurePlanPrescriptions: [P.prescriptions],
  /** derived from a session's SETS: changes whenever a set is logged,
   *  voided, or leaves via a discard */
  sessionDerived: [
    P.recentSets,
    P.e1rm,
    P.volume,
    P.goal,
    P.goals,
    P.recordIndex,
    P.sessionMeta,
    P.setNotes,
    P.adherence,
    P.lastActuals,
    P.loggedExercises,
  ],
  /**
   * Derived from whether a session is CLOSED: the week's DONE state, and the
   * bodyweight series.
   *
   * `v_bodyweight` unions the standalone log with the per-session figure, and
   * the session half is a fact about the session's close — it is dated by
   * `ended_at` and it LEAVES the view when the session is discarded. So a
   * discard stales it and it belongs here. It is deliberately not in
   * `sessionDerived`, which every logged set drops: a weigh-in has nothing to
   * do with a set, and dropping this cache mid-workout would leave the row
   * with nothing to show on a phone with no signal. The finish path patches
   * it instead of dropping it, the same way it patches the DONE state and for
   * the same reason.
   */
  sessionClosed: [P.doneWorkouts, P.bodyweight],
  /** live-session snapshot, invalidated only by its session lifecycle */
  planResolved: [P.sessionRx],
} as const;
