// Offline write queue. EVERY write goes here first; a flusher replays the
// queue to Supabase strictly in enqueue order. Inserts use upsert with
// ignoreDuplicates (on conflict do nothing) + client-generated UUIDs, so
// replay after a partial failure is idempotent. Session end is a plain
// update, idempotent by nature. A write is NEVER silently dropped.
//
// Error classification (so one bad item can't block the queue forever):
//  - network / 5xx / timeout            -> keep 'pending', retry later, flush stops
//  - 23503 FK on a sets insert with a prescription_id -> the prescription was
//    deleted server-side; null the prescription_id and retry once (the set
//    data must survive)
//  - 401 -> attempt ONE auth refresh per flush, retry; still failing -> 'dead'
//  - other constraint/RLS/client errors (23xxx, 42501, 400/403/404/409/422)
//    -> mark 'dead': kept in IndexedDB with last_error AND the code and status
//    that caused it, skipped by the flusher, listed in <OutboxSheet> where it
//    can be retried or exported
//  - 23503 (or an RLS 42501) on an exercise_prefs upsert -> the exercise is
//    gone or not visible to this person, so the preference has nothing left to
//    describe. It is DISCARDED (removed from the queue, `onDiscarded` told) rather
//    than parked: a dead copy would be re-enqueued by every reconcile and pile
//    up forever. The one deliberate exception to "never silently dropped",
//    because a pref is presentation only and never a training fact.
// The flusher keeps going past dead items.
//
// Dead is not the same as hopeless, and the difference is `deadKind` below:
// a retry is only offered for the failures whose answer can still change.
//
// The outbox knows nothing about screens; screens know nothing about sync.

import { assertAcceptedAuthoredLoad, LOAD_MISMATCH_MESSAGE, repairAuthoredLoad } from "./setLoad";
import type { IDBPTransaction } from "idb";
import { isClockSkewError } from "./clockSkew";
import { cacheKeys, type Database, type OutboxItem, type OutboxOp, type StrengthDB } from "./db";
import { uuid } from "./uuid";
import type { SessionPatchField, SetInsert } from "./types";

export type SyncState = "idle" | "syncing" | "error";

export interface OutboxStatus {
  pending: number;
  dead: number;
  /**
   * How many of `pending` this device must not send: queued by another
   * account, or queued before identity resolved. A SUBSET of `pending`, not a
   * third bucket — the item is queued and healthy, this device is simply not
   * the one to send it, and making it a separate total would have changed
   * what every existing reader of `pending` means.
   */
  held: number;
  state: SyncState;
  lastError: string | null;
  /**
   * Wall-clock ms of the last write the server acknowledged during this app
   * run. Not persisted: after a cold start it is simply unknown, and nothing
   * may show a time it does not have.
   */
  lastSyncedAt?: number | null;
}

export interface TransportError {
  message: string;
  /** Postgres/PostgREST error code, e.g. '23503', '42501', 'PGRST301' */
  code: string | null;
  /** HTTP status of the response, when one was received */
  status: number | null;
}

export interface OutboxTransportContext {
  createdAt: string;
  sessionPatchTimestamps?: Partial<Record<SessionPatchField, string>>;
  /** The item's durable mutation id (see OutboxItem.mutation_id). */
  mutationId?: string;
  /** A correction void's link to its replacement set. */
  correctionLink?: OutboxItem["correction_link"];
  /**
   * Told, before the transport returns success, that the write landed in a
   * different shape than queued: a mutation's `log_set` whose prescription
   * was deleted on the server is kept without the link
   * (`prescription_dropped`). The outbox then reports the op to `onSynced`
   * and the synced listeners as it actually landed.
   */
  onLanded?: (change: { prescriptionDropped: true }) => void;
  /**
   * The identity the flusher checked this item against just before sending
   * (null when none is known). A transport that awaits before its own write
   * (the mutation transport's direct fallback) must not write once the
   * signed-in account is no longer this one.
   */
  ownerId?: string | null;
}

/**
 * A mutation's `retry/parent_missing` (mutationTransport.ts): the session,
 * set or weigh-in this write hangs off is not on the server for this caller.
 * The queue replays in order, so by the time an item is sent its parent has
 * either landed, died, is held for another account, or was never queued on
 * this device. None of those is fixed by stopping the flush, so it is dead,
 * and 'blocked' like the 23503/42501 a direct write got for the same cause:
 * Retry re-runs it once the parent is there.
 */
export const PARENT_MISSING_CODE = "parent_missing";

/**
 * A mutation's `rejected/mutation_id_reused`: the server already holds a
 * different write under this item's mutation id (a build that maps the op to
 * other args than the one that first sent it). Nothing about the row is
 * wrong, so it is 'blocked', not 'rejected': retryDead gives the item a fresh
 * id, and the row's own client UUID still makes a write that did land a no-op.
 */
export const MUTATION_ID_REUSED_CODE = "mutation_id_reused";

/**
 * SQLSTATEs that say the SERVER is wrong, not the write (the dispatcher's
 * `mutations.is_server_fault`, 20261207070000): class 42 except 42501 (an
 * undefined column, table or function is a migration bug; 42501 is the
 * policy judging the caller; the code alone cannot tell it from a missing
 * grant, which the dispatcher answers `retry` and mutationTransport reads,
 * ST-150), 0A feature not supported, 38/39 external routine, 2F SQL routine,
 * and P0 except P0001/P0002 (raised on purpose as refusals). A fixed server
 * answers differently, so such an item is dead, to keep the queue moving past
 * it, and 'unknown', so Retry is offered.
 */
export function isServerFaultCode(code: string | null | undefined): boolean {
  if (typeof code !== "string" || !/^[0-9A-Z]{5}$/.test(code)) return false;
  const cls = code.slice(0, 2);
  if (cls === "42") return code !== "42501";
  if (cls === "0A" || cls === "38" || cls === "39" || cls === "2F") return true;
  if (cls === "P0") return code !== "P0001" && code !== "P0002";
  return false;
}

/** The Supabase calls the outbox needs, abstracted for tests. */
export interface OutboxTransport {
  /** upsert on the table's pk ('set_id' for set_voids/set_notes,
   *  'user_id,exercise_id' for exercise_prefs, 'id' elsewhere); null on
   *  success. set_notes and exercise_prefs MERGE on conflict (last-write-wins;
   *  for exercise_prefs Postgres drops an older `updated_at`); every other
   *  table ignores duplicates. */
  insert(
    table:
      | "sessions"
      | "sets"
      | "set_voids"
      | "set_notes"
      | "bodyweight_log"
      | "daily_readiness"
      | "checkins"
      | "symptom_episodes"
      | "pain_checks"
      | "report_prompts"
      | "feedback"
      | "session_skips"
      | "exercise_prefs",
    payload: unknown,
    context?: OutboxTransportContext,
  ): Promise<TransportError | null>;
  update(
    table: "sessions" | "symptom_episodes",
    id: string,
    patch: unknown,
    context?: OutboxTransportContext,
  ): Promise<TransportError | null>;
  /** try to refresh the auth session; true if a valid session exists after */
  refreshAuth?(): Promise<boolean>;
}

export interface Outbox {
  enqueue(op: OutboxOp): Promise<void>;
  enqueueBatch(ops: readonly OutboxOp[]): Promise<void>;
  /** Atomically queue replacement, original void, optional note, and durable relations. */
  enqueueCorrection(sessionId: string, replacement: SetInsert, originalId: string, note?: string): Promise<void>;
  flush(): Promise<void>;
  /**
   * Re-queue the dead items a retry could actually help, and flush. Items
   * the server refused on the merits of the row itself are left where they
   * are — see `deadKind`. Returns what it did, so the caller can say so
   * instead of implying a rescue that never happened.
   */
  retryDead(): Promise<RetryOutcome>;
  /** Monotonic client stamps for nonqueued reconciliation patches. */
  nextSessionPatchTimestamps(
    sessionId: string,
    fields: readonly SessionPatchField[],
  ): Promise<Partial<Record<SessionPatchField, string>>>;
  /** After a queue export and explicit review, keep the logged kg total and
   *  retry one rejected set with its inconsistent authored provenance unknown. */
  repairDeadLoadSet(key: number, expected: SetInsert): Promise<boolean>;
  /** Atomically repair every eligible set in one reviewed queue export. A
   *  stale or incomplete snapshot changes nothing. Child writes stay dead. */
  repairDeadLoadSets(expected: readonly OutboxEntry[]): Promise<boolean>;
  /**
   * Every queued item, in replay order, for the pending-writes view. The one
   * READ of the queue as a queue: everything else here asks it a question
   * about one session or one set.
   */
  inspect(): Promise<OutboxEntry[]>;
  getStatus(): OutboxStatus;
  /**
   * Whether the queue has been READ at least once since start. `getStatus()`
   * begins as an all-zero idle snapshot that is indistinguishable from a
   * genuinely empty queue; a screen that claims "nothing is waiting" from it
   * would claim it before it knows (a reload with sets queued, a count read
   * that rejects). True once any count has actually been taken.
   */
  isStatusKnown(): boolean;
  subscribe(fn: () => void): () => void;
  /** Exact server ACKs with the owner captured immediately before transport. */
  subscribeSynced(fn: (
    op: OutboxOp,
    ownerId: string | null | undefined,
    correctionLink?: OutboxItem["correction_link"],
  ) => void): () => void;
  /** Queued (unsynced) set inserts for a session — dead ones included, the
   *  user logged them and the UI must reflect them. */
  pendingSets(sessionId: string): Promise<SetInsert[]>;
  /** Session ids with a queued (unsynced) sessions update — e.g. an ended_at
   *  or discarded_at patch that hasn't reached the server yet. */
  pendingSessionUpdateIds(): Promise<Set<string>>;
  /**
   * Set ids with a queued (unsynced) void. The user removed the set; the
   * server may not know yet, so a read of `v_live_sets` still returns it and
   * would put it back on screen. Screens that render server rows subtract
   * this set to stay honest offline.
   *
   * Dead ones are included, like `pendingSets` and `pendingSessionUpdateIds`:
   * a void that failed to replay has still been ASKED for, and resurrecting
   * the row is the one answer the user already rejected. It stays hidden
   * until retryDead() lands it or the item is dealt with in SyncStatus.
   */
  pendingVoidIds(): Promise<Set<string>>;
  /**
   * Session ids with a queued (unsynced) DISCARD specifically — a strict
   * subset of pendingSessionUpdateIds. The two are not interchangeable and
   * the difference is not cosmetic: an ended_at patch queued offline means
   * the session finished and its sets must keep showing in history, while a
   * discarded_at patch means the whole day should be gone. Filtering history
   * on "has any pending sessions update" would make a session vanish from
   * history for the sole crime of having been finished offline.
   */
  pendingDiscardIds(): Promise<Set<string>>;
  /**
   * Session ids with a queued (unsynced) sRPE rating — the other strict
   * subset of pendingSessionUpdateIds, and needed for the same reason
   * `pendingVoidIds` is. Today asks "which finished session has no rating"
   * of the SERVER, which has not heard about a rating given in a basement
   * gym, so without this the prompt comes straight back on the next render
   * and asks again for a number already given. Dead ones count too: it has
   * been ANSWERED, and re-asking is the one thing that must not happen.
   */
  pendingRatedSessionIds(): Promise<Set<string>>;
  /** Owner-bound correction joins from pending voids and acknowledged witnesses. */
  correctionLinks(sessionId: string): Promise<Record<string, string>>;
  /** Wire up app-start + 'online' triggers. */
  start(): void;
}

interface Deps {
  /**
   * The check every op passes before it is queued. Defaults to
   * `assertQueueable` (a set the database would refuse never enters the
   * queue). The ONLY reason to pass another is a test modelling the dead
   * items an older build left on a phone, which is how the load repair is
   * exercised; production callers never set it.
   */
  admit?: (op: OutboxOp) => void;
  getDb: () => Promise<Database>;
  transport: OutboxTransport;
  isOnline?: () => boolean;
  /**
   * The signed-in user, or null when nobody is — AND null while the answer is
   * still unknown, which is the state the app boots in. Used to stamp queued
   * items with their owner and to refuse to replay one person's writes as
   * another. Omitted in tests that do not exercise identity.
   */
  currentUserId?: () => string | null;
  /**
   * Whose write this is at ENQUEUE time, when that can be known better than
   * `currentUserId`: the app boots with its UI drawn from the session saved on
   * the device while the live identity is still a network refresh away, and a
   * set logged in that window belongs to that saved account. Identity only,
   * never authorization: replay still waits for `currentUserId` to match.
   * Defaults to `currentUserId`.
   */
  stampUserId?: () => string | null;
  /**
   * Subscribe to identity changes; returns an unsubscribe. Because an unknown
   * identity now HOLDS stamped items (see `replayable`), something has to run
   * the queue again once identity arrives, or a queue that was held at boot
   * would sit there until the next `online` event or the next write.
   */
  onIdentityChange?: (fn: (id: string | null) => void) => () => void;
  /**
   * Told about an op right after it actually reaches the server — not when
   * it is enqueued, and not for one that stays pending, held or dead. This
   * is the hook a caller uses to react to a write being CONFIRMED rather than
   * merely queued: the checkin-memory extraction route is fire-and-forget
   * and must ask about a check-in only once the server has it, offline or
   * not. Best-effort: a throwing listener is caught and never turns a
   * successful sync into a failed one.
   */
  onSynced?: (op: OutboxOp, ownerId: string | null) => void;
  /**
   * Told about an op the outbox removed WITHOUT sending it, because the server
   * refused it for a reason that can never change (see `isDiscardable`). The
   * caller drops whatever local state keeps producing that write.
   * Best-effort, like `onSynced`.
   */
  onDiscarded?: (op: OutboxOp) => void;
  /**
   * Delays before retrying after a RETRYABLE failure while online, one per
   * consecutive failure, the last repeating. Without it a timeout on gym wifi
   * left the queue stuck until the next write, an `online` event or a return
   * to the foreground, none of which happens while someone rests between
   * sets with the app open (A-143).
   */
  retryDelaysMs?: readonly number[];
}

type ErrorClass = "retry" | "dead" | "auth" | "fk-prescription" | "discard";

/**
 * A preference for an exercise that does not exist, or that this person cannot
 * see (another account's private custom exercise, which the insert policy
 * reports exactly like a missing one). 23503 is the FK; 42501 is the policy.
 * Only the row-level-security wording counts for 42501: a bare "permission
 * denied" is about the ROLE, which a re-sign-in can fix.
 */
export function isDiscardable(op: OutboxOp, err: TransportError): boolean {
  if (op.kind !== "insert" || op.table !== "exercise_prefs") return false;
  if (err.code === "23503") return true;
  return err.code === "42501" && /row-level security/i.test(err.message);
}

export function classify(op: OutboxOp, err: TransportError): ErrorClass {
  if (isDiscardable(op, err)) return "discard";
  if (
    err.code === "23503" &&
    op.kind === "insert" &&
    op.table === "sets" &&
    op.payload.prescription_id !== null &&
    // only the PRESCRIPTION FK justifies stripping the link — a 23503 on
    // session_id (session insert died earlier) must not destroy it
    /prescription/i.test(err.message)
  ) {
    return "fk-prescription";
  }
  // A 401 that says the token was issued in the FUTURE is two clocks a second
  // apart, not a bad token (ST-114). The transport's fetch already waited and
  // retried once; if it is still skewed, wait for the next flush. Read as
  // "auth" it would refresh (a NEWER iat, so worse) and then dead-letter the
  // write on the second skew answer.
  if (isClockSkewError(err)) return "retry";
  if (err.code === PARENT_MISSING_CODE) return "dead";
  if (err.code === MUTATION_ID_REUSED_CODE) return "dead";
  if (err.status === 401) return "auth";
  // A server bug blocks this write until the server is fixed, not forever,
  // and stalling the flush on it would hold every unrelated write behind it.
  if (isServerFaultCode(err.code)) return "dead";
  // An update that matched no row (the transport asks for it back with
  // .single(), and PostgREST answers zero rows with 406 PGRST116). Nothing
  // changed on the server, so it must not leave the queue as synced (A-91),
  // and it must not block the writes behind it either: dead, and retryable
  // through deadKind below.
  if (err.code === "PGRST116") return "dead";
  if (err.code !== null && (/^23\d{3}$/.test(err.code) || err.code === "42501"))
    return "dead";
  if (err.status !== null && [400, 403, 404, 409, 422].includes(err.status))
    return "dead";
  // Deterministic refusals of the REQUEST itself: too large, wrong media type,
  // method not allowed. The same bytes get the same answer, and "retry" stops
  // the whole flush, so one of these at the head used to stall every write
  // queued behind it for good (CORE-6). Dead keeps flushing past it.
  if (err.status !== null && [405, 413, 414, 415, 431].includes(err.status))
    return "dead";
  return "retry"; // network errors, 5xx, timeouts, anything unknown
}

/**
 * Why the server refused a DEAD item, and therefore whether asking again
 * could ever produce a different answer. `classify` above decides what to do
 * in the moment; this decides what a retry button is allowed to promise, and
 * it reads the recorded CODE and STATUS, never the message — the prose is
 * whatever PostgREST felt like saying that day.
 *
 *  - 'auth'     the refresh answered "no session". A later sign-in changes it.
 *  - 'blocked'  refused by state OUTSIDE the payload. 42501/403 is a row-level
 *               policy judging the CALLER, and a 23503 past the prescription
 *               special case is an ancestor row that never landed — the
 *               session insert sitting AHEAD of this one in the queue. Both
 *               change when the queue is replayed by the right person in
 *               order, which is exactly what retryDead does.
 *               A mutation's `parent_missing` and `mutation_id_reused` are
 *               the same: the parent lands, or Retry sends under a fresh id.
 *  - 'rejected' a judgement on the ROW: not-null, check, unique, or a request
 *               the server could not parse. Same bytes, same answer, forever.
 *               These are the ones a retry button must not offer to fix.
 *  - 'unknown'  no evidence. Items that died before the code was recorded, and
 *               a 404, which is about the ENDPOINT rather than the row and can
 *               come back. Also a server fault (`isServerFaultCode`): the
 *               server's bug, which a deploy fixes. Treated as retryable:
 *               refusing to try on no evidence is the worse of the two guesses.
 */
export type DeadKind = "auth" | "blocked" | "rejected" | "unknown";

export function deadKind(
  code: string | null | undefined,
  status: number | null | undefined,
): DeadKind {
  if (status === 401) return "auth";
  // PGRST116 is an update that found no row to change: usually the session
  // insert that should precede it has not landed, or the row is not visible
  // to this caller. Both are state outside the payload, like 23503 (A-91).
  if (
    code === "42501" ||
    code === "23503" ||
    code === "PGRST116" ||
    code === PARENT_MISSING_CODE ||
    code === MUTATION_ID_REUSED_CODE ||
    status === 403
  )
    return "blocked";
  // The server's own fault (isServerFaultCode): a fix there changes the
  // answer, so it is retryable whatever HTTP status carried it.
  if (isServerFaultCode(code)) return "unknown";
  // codes before statuses, so a 409 carrying 23503 stays 'blocked' and a bare
  // 409 (a conflict on the row) does not
  if (code != null && /^23\d{3}$/.test(code)) return "rejected";
  if (status === 400 || status === 409 || status === 422) return "rejected";
  // The request itself was too big / the wrong type / too long: a judgement on
  // these bytes, which no retry changes. (405 is about the endpoint, like a
  // 404, and stays 'unknown'.)
  if (status === 413 || status === 414 || status === 415 || status === 431)
    return "rejected";
  return "unknown";
}

/** Whether re-queueing this dead item could produce a different answer. */
export function isRetryable(item: OutboxItem): boolean {
  return deadKind(item.last_code, item.last_status) !== "rejected";
}

const LOAD_CONSISTENCY_ERROR = LOAD_MISMATCH_MESSAGE;

/**
 * A set whose load fields the database would refuse never reaches the queue.
 * Refused rows used to be accepted here, retried, and parked as dead writes on
 * the phone (the 2026-09-30 incident); now the writer gets the error at the
 * moment it can still ask the lifter to re-enter the weight. Legacy rows with
 * no authored pair stay accepted, exactly as the database accepts them.
 */
function assertQueueable(op: OutboxOp): void {
  if (op.kind === "insert" && op.table === "sets") {
    assertAcceptedAuthoredLoad(op.payload, "sets", "set");
    // sets.duration_seconds is int, null or 1..7200 (20260906030000). A 0 s
    // hold would be refused as a permanent constraint violation and park the
    // only copy of the set as dead.
    const d = op.payload.duration_seconds;
    if (d != null && !(Number.isInteger(d) && d >= 1 && d <= 7200)) {
      throw new Error(
        "A timed set needs a duration of 1 to 7200 seconds, so it was not saved.",
      );
    }
  }
}

function isLoadRepairCandidate(
  item: OutboxItem,
  owner: string | null,
): item is OutboxItem & { op: Extract<OutboxOp, { kind: "insert"; table: "sets" }> } {
  return (
    item.status === "dead" &&
    item.op.kind === "insert" &&
    item.op.table === "sets" &&
    typeof item.user_id === "string" &&
    item.user_id === owner &&
    // Old builds recorded the code beside the message, but an item that died
    // before that, or an export read back without it, may carry the exact
    // trigger sentence and a 400 (or nothing) instead. The sentence is
    // unique to this trigger, so it is the evidence; a DIFFERENT code is not.
    (item.last_code === "23514" ||
      (item.last_code == null && (item.last_status == null || item.last_status === 400))) &&
    item.last_error === LOAD_CONSISTENCY_ERROR &&
    item.op.payload.entered_load != null &&
    item.op.payload.entered_unit != null
  );
}

export interface RetryOutcome {
  /** dead items put back in the queue */
  requeued: number;
  /** dead items left alone, because the same bytes would be refused again */
  stuck: number;
}

/** One queued write, as the pending-writes view needs to read it. */
export interface OutboxEntry {
  /** IndexedDB key. Also the enqueue order, which is the replay order. */
  key: number;
  /** Null for held entries. Their operation and payload are private to another
   *  account (or identity is still unknown), so readers cannot inspect them. */
  op: OutboxOp | null;
  table: OutboxOp["table"];
  /** null on items queued before the field existed */
  created_at: string | null;
  retries: number;
  last_error: string | null;
  last_code?: string | null;
  last_status?: number | null;
  /** who queued it; undefined on items queued before multi-user, null when
   *  no identity was known at enqueue */
  user_id: string | null | undefined;
  /** Original void keeps the correction join after replacement replay. */
  correction_link?: OutboxItem["correction_link"];
  /**
   * 'waiting' goes on the next flush. 'held' was queued by another account
   * (or before identity resolved) and this device must not send it. 'dead'
   * was refused and the flusher steps over it.
   */
  state: "waiting" | "held" | "dead";
  /** null unless dead */
  cause: DeadKind | null;
  retryable: boolean;
  /** This account may review and repair this exact authored-load failure. */
  loadRepairable?: boolean;
}

interface Row {
  key: number;
  item: OutboxItem;
}

/**
 * An aborted transaction rejects the write being awaited AND its `done`, which
 * the code below then never reaches. The caller already reports the first; an
 * unobserved second one reaches the lifter as an extra "unhandled rejection"
 * toast (ST-29). Awaiting `tx.done` still throws as before.
 */
function observeAbort<T extends { done: Promise<unknown> }>(tx: T): T {
  void tx.done.catch(() => undefined);
  return tx;
}

export function createOutbox({
  admit = assertQueueable,
  getDb,
  transport,
  isOnline,
  currentUserId,
  stampUserId,
  onIdentityChange,
  onSynced,
  onDiscarded,
  retryDelaysMs = [5_000, 15_000, 60_000, 300_000],
}: Deps): Outbox {
  let status: OutboxStatus = {
    pending: 0,
    dead: 0,
    held: 0,
    state: "idle",
    lastError: null,
  };
  // One active walk owns this context. Calls made during a walk join it and
  // mark one follow-up pass, so a burst of enqueue/flush triggers cannot turn
  // into a chain of redundant full queue scans.
  let activeFlush: Promise<void> | null = null;
  let flushRequested = false;
  const listeners = new Set<() => void>();
  const syncedListeners = new Set<(
    op: OutboxOp,
    ownerId: string | null | undefined,
    correctionLink?: OutboxItem["correction_link"],
  ) => void>();

  const online = isOnline ?? (() => navigator.onLine);
  const whoAmI = currentUserId ?? (() => null);
  const hasIdentitySource = currentUserId !== undefined;
  // With no identity source at all (a single-user outbox) items stay
  // unstamped, exactly as before multi-user.
  const stampOwner: () => string | null | undefined =
    stampUserId ?? currentUserId ?? (() => undefined);

  /**
   * Whether this item may be replayed right now. An item queued by someone
   * else waits for them; it is never flushed as the current user and never
   * discarded. `sets` is append-only, so a wrong owner could not be corrected
   * afterwards — holding is the only safe answer.
   *
   * An UNKNOWN identity holds too, and that is the whole point of this shape.
   * getCurrentUserId() returns null for "signed out" and for "not known yet"
   * alike, and "not known yet" is exactly the state the app boots in: start()
   * flushes after two IndexedDB round-trips, while identity resolution is a
   * network token refresh whenever the stored access token has expired — any
   * next-morning open. IndexedDB wins that race. Treating null as permission
   * meant the first held item was inserted with no user_id in the payload, so
   * the `default auth.uid()` on the column stamped it with whoever happened to
   * be signed in. One person's set, permanently recorded against another, in
   * an append-only table with no correction path.
   *
   * Nothing is lost by waiting: the item stays pending, and start() re-runs
   * the queue the moment identity arrives.
   */
  function replayable(item: OutboxItem): boolean {
    const owner = item.user_id;
    // A missing owner is safe only for an explicitly single-user instance.
    // Once identity is available, a legacy row has no ownership proof and
    // must stay held like any other unknown-owner write.
    if (owner === undefined) return !hasIdentitySource;
    // Queued while NO identity was known (A-90). Nothing records whose it is,
    // so no later sign-in may claim it: it stays held and visible.
    if (owner === null) return false;
    return whoAmI() === owner;
  }

  function belongsTo(item: OutboxItem, owner: string | null): boolean {
    if (!hasIdentitySource) return true;
    if (!owner) return false;
    return item.user_id === owner;
  }

  function identityStillMatches(owner: string | null): boolean {
    return !hasIdentitySource || whoAmI() === owner;
  }

  // A snapshot is KNOWN only once a count has actually been taken from the
  // store: any patch that carries `pending` came from `counts(...)`.
  let statusKnown = false;
  function setStatus(patch: Partial<OutboxStatus>): void {
    if (patch.pending !== undefined) statusKnown = true;
    status = { ...status, ...patch };
    for (const fn of listeners) fn();
  }

  function normalize(item: OutboxItem): OutboxItem {
    // items written before the dead-letter feature have no status field
    return item.status === "dead" || item.status === "receipt"
      ? item
      : { ...item, status: "pending" };
  }

  const flushLockName = "strength-log-outbox-flush";
  const flushLeaseKey = "__outbox_flush_lease__";
  const leaseMs = 30_000;

  async function withFlushOwnership(run: (leaseOwner?: string) => Promise<void>): Promise<void> {
    const locks = typeof navigator !== "undefined" ? navigator.locks : undefined;
    if (locks) {
      await locks.request(flushLockName, { mode: "exclusive" }, () => run());
      return;
    }
    // IndexedDB transactions provide the cross-context atomic compare-and-set
    // fallback on browsers without Web Locks. The expiry recovers a crashed tab.
    const db = await getDb();
    const leaseOwner = `${Date.now()}-${Math.random().toString(36).slice(2)}`;
    const tx = db.transaction("kv", "readwrite");
    const existing = await tx.store.get(flushLeaseKey) as
      | { owner: string; expiresAt: number }
      | undefined;
    if (existing && existing.expiresAt > Date.now()) {
      await tx.done;
      return;
    }
    await tx.store.put({ owner: leaseOwner, expiresAt: Date.now() + leaseMs }, flushLeaseKey);
    await tx.done;
    const heartbeat = setInterval(() => {
      void (async () => {
        try {
          const renew = db.transaction("kv", "readwrite");
          const current = await renew.store.get(flushLeaseKey) as
            | { owner: string; expiresAt: number }
            | undefined;
          if (current?.owner !== leaseOwner) return;
          else await renew.store.put({ owner: leaseOwner, expiresAt: Date.now() + leaseMs }, flushLeaseKey);
          await renew.done;
        } catch {
          // Expiry lets another context recover if the connection is gone.
        }
      })();
    }, 8_000);
    try {
      await run(leaseOwner);
    } finally {
      clearInterval(heartbeat);
      try {
        const release = db.transaction("kv", "readwrite");
        const current = await release.store.get(flushLeaseKey) as
          | { owner: string; expiresAt: number }
          | undefined;
        if (current?.owner === leaseOwner) await release.store.delete(flushLeaseKey);
        await release.done;
      } catch {
        // A closed IndexedDB connection releases its lease by expiry.
      }
    }
  }

  /** Apply a queue mutation only while the row is still the version read. */
  async function mutateCurrent(
    db: Database,
    key: number,
    expected: OutboxItem,
    next: OutboxItem | null,
    leaseOwner?: string,
  ): Promise<boolean> {
    const tx = observeAbort(db.transaction(["outbox", "kv"], "readwrite"));
    const current = await tx.objectStore("outbox").get(key);
    if (leaseOwner) {
      const lease = await tx.objectStore("kv").get(flushLeaseKey) as
        | { owner: string; expiresAt: number }
        | undefined;
      if (lease?.owner !== leaseOwner || lease.expiresAt <= Date.now()) {
        await tx.done;
        return false;
      }
    }
    const expectedRevision = expected.revision ?? 0;
    if (!current || (current.revision ?? 0) !== expectedRevision) {
      await tx.done;
      return false;
    }
    if (next === null) await tx.objectStore("outbox").delete(key);
    else await tx.objectStore("outbox").put({ ...next, revision: expectedRevision + 1 }, key);
    await tx.done;
    if (next !== null) next.revision = expectedRevision + 1;
    return true;
  }

  async function ownsLease(db: Database, owner: string): Promise<boolean> {
    const lease = await db.get("kv", flushLeaseKey) as
      | { owner: string; expiresAt: number }
      | undefined;
    return lease?.owner === owner && lease.expiresAt > Date.now();
  }

  async function readAll(db: Database): Promise<Row[]> {
    const out: Row[] = [];
    let cursor = await db.transaction("outbox").store.openCursor();
    while (cursor) {
      out.push({ key: cursor.key, item: normalize(cursor.value) });
      cursor = await cursor.continue();
    }
    return out;
  }

  /**
   * A correction's original void must wait while its replacement is anywhere
   * in the durable queue, including dead letters. Read current IndexedDB state
   * here because an earlier row in this flush may just have been acknowledged
   * and deleted; the flush-start snapshot cannot distinguish that from pending.
   */
  async function correctionReplacementQueued(
    db: Database,
    item: OutboxItem,
  ): Promise<boolean> {
    const link = item.correction_link;
    if (!link) return false;
    const rows = await db.getAll("outbox");
    return rows.some((candidate) =>
      candidate.op.kind === "insert" &&
      candidate.op.table === "sets" &&
      candidate.op.payload.id === link.replacement_id
    );
  }

  function counts(rows: Row[]): {
    pending: number;
    dead: number;
    held: number;
  } {
    let pending = 0;
    let dead = 0;
    let held = 0;
    for (const r of rows) {
      if (r.item.status === "receipt") continue;
      // Ownership controls this account's projection before the persisted
      // queue state does. A foreign dead row is still waiting for its owner
      // on this device and must count as held, while its stored dead status
      // remains untouched for that owner to inspect or retry.
      if (!replayable(r.item)) {
        pending++;
        held++;
        continue;
      }
      if (r.item.status === "dead") {
        dead++;
      } else {
        pending++;
      }
    }
    return { pending, dead, held };
  }

  /**
   * Record a failure on the item. The code and status ride along, not just
   * the message: once the item is dead they are the only evidence left of
   * why, and every caller below has to write the same three fields.
   */
  function withFailure(item: OutboxItem, err: TransportError): OutboxItem {
    return {
      ...item,
      retries: item.retries + 1,
      last_error: err.message,
      last_code: err.code,
      last_status: err.status,
    };
  }

  function makePendingItem(
    op: OutboxOp,
    owner: string | null | undefined,
  ): OutboxItem {
    return {
      op,
      created_at: new Date().toISOString(),
      revision: 0,
      retries: 0,
      last_error: null,
      status: "pending",
      mutation_id: uuid(),
      // null is kept, never omitted: omitting it made an unknown owner look
      // like a pre-multi-user item, which replays as whoever signs in next
      // (A-90). Only an outbox with no identity source leaves it off.
      ...(owner === undefined ? {} : { user_id: owner }),
    };
  }

  async function makeEnqueuedItem(
    op: OutboxOp,
    owner: string | null | undefined,
    tx: IDBPTransaction<StrengthDB, ArrayLike<"outbox" | "kv">, "readwrite">,
  ): Promise<OutboxItem> {
    const item = makePendingItem(op, owner);
    if (op.kind === "update" && op.table === "sessions") {
      const fields = Object.keys(op.patch) as SessionPatchField[];
      item.session_patch_timestamps = await issueSessionPatchTimestamps(op.id, fields, tx);
      return item;
    }
    if (op.kind !== "insert" || op.table !== "set_notes") return item;
    const setId = op.payload.set_id;
    const clockKey = `__outbox_note_clock__:${setId}`;
    const outbox = tx.objectStore("outbox");
    const queued = await outbox.getAll();
    let lastQueuedAt = 0;
    for (const candidate of queued) {
      if (candidate.op.kind !== "insert" || candidate.op.table !== "set_notes" ||
          candidate.op.payload.set_id !== setId) continue;
      const saved = candidate.op.payload.updated_at ?? candidate.created_at;
      const timestamp = Date.parse(saved);
      if (Number.isFinite(timestamp)) lastQueuedAt = Math.max(lastQueuedAt, timestamp);
    }
    const kv = tx.objectStore("kv");
    const clockValue = Number(await kv.get(clockKey) ?? 0);
    const savedClock = Number.isFinite(clockValue) ? clockValue : 0;
    const authored = op.payload.updated_at ? Date.parse(op.payload.updated_at) : 0;
    const stampMs = Math.max(Date.now(), lastQueuedAt + 1, savedClock + 1,
      Number.isFinite(authored) ? authored : 0);
    const updatedAt = new Date(stampMs).toISOString();
    item.op = { ...op, payload: { ...op.payload, updated_at: updatedAt } };
    await kv.put(stampMs, clockKey);
    return item;
  }

  async function issueSessionPatchTimestamps(
    sessionId: string,
    fields: readonly SessionPatchField[],
    tx: IDBPTransaction<StrengthDB, ArrayLike<"outbox" | "kv">, "readwrite">,
  ): Promise<Partial<Record<SessionPatchField, string>>> {
    const allowed = new Set<SessionPatchField>([
      "ended_at", "session_rpe", "bodyweight_kg", "notes", "discarded_at",
    ]);
    if (fields.length === 0 || fields.some((field) => !allowed.has(field))) {
      throw new Error("Invalid session patch fields");
    }
    const queued = await tx.objectStore("outbox").getAll();
    const kv = tx.objectStore("kv");
    const timestamps: Partial<Record<SessionPatchField, string>> = {};
    for (const field of fields) {
      const clockKey = `__outbox_session_clock__:${sessionId}:${field}`;
      let lastQueuedAt = 0;
      for (const candidate of queued) {
        if (candidate.op.kind !== "update" || candidate.op.table !== "sessions" ||
            candidate.op.id !== sessionId || !(field in candidate.op.patch)) continue;
        const saved = candidate.session_patch_timestamps?.[field] ?? candidate.created_at;
        const timestamp = Date.parse(saved);
        if (Number.isFinite(timestamp)) lastQueuedAt = Math.max(lastQueuedAt, timestamp);
      }
      const clockValue = Number(await kv.get(clockKey) ?? 0);
      const savedClock = Number.isFinite(clockValue) ? clockValue : 0;
      const stamp = new Date(Math.max(Date.now(), lastQueuedAt + 1, savedClock + 1)).toISOString();
      timestamps[field] = stamp;
      await kv.put(Date.parse(stamp), clockKey);
    }
    return timestamps;
  }

  async function refreshCounts(): Promise<void> {
    const db = await getDb();
    setStatus(counts(await readAll(db)));
  }

  /**
   * Once an enqueue transaction commits, a count refresh is only a status
   * update. Letting that read reject the enqueue promise makes callers treat
   * a durable write as unsaved and can make them append the same training set
   * again under a new id. Keep the read failure visible without changing the
   * successful commit result.
   */
  async function refreshCountsAfterCommit(): Promise<void> {
    try {
      await refreshCounts();
    } catch (e) {
      const message = e instanceof Error ? e.message : String(e);
      setStatus({
        state: "error",
        lastError: `Write saved locally, but queue status refresh failed: ${message}`,
      });
    }
  }

  function flush(): Promise<void> {
    if (activeFlush) {
      flushRequested = true;
      return activeFlush;
    }

    let active!: Promise<void>;
    active = (async () => {
      try {
        do {
          // Only external requests/admissions during this pass request another
          // snapshot. Status/count notifications do not touch this flag.
          flushRequested = false;
          await doFlush();
        } while (flushRequested);
      } finally {
        // Clear ownership before this promise resolves. Attaching `.finally`
        // to the completed run leaves a microtask-sized window where flush()
        // can join it and mark a rerun after the loop has already exited.
        if (activeFlush === active) activeFlush = null;
      }
    })();
    activeFlush = active;
    return active;
  }

  // Backoff after a retryable failure (A-143). One timer at a time; reset
  // once a flush leaves nothing retryable behind.
  let retryTimer: ReturnType<typeof setTimeout> | null = null;
  let retryAttempt = 0;
  function scheduleRetry(): void {
    if (retryTimer !== null || retryDelaysMs.length === 0) return;
    const delay =
      retryDelaysMs[Math.min(retryAttempt, retryDelaysMs.length - 1)];
    retryAttempt += 1;
    retryTimer = setTimeout(() => {
      retryTimer = null;
      void flush();
    }, delay);
  }
  function clearRetry(): void {
    retryAttempt = 0;
    if (retryTimer !== null) clearTimeout(retryTimer);
    retryTimer = null;
  }

  function doFlush(): Promise<void> {
    return withFlushOwnership(runFlush);
  }

  async function runFlush(leaseOwner?: string): Promise<void> {
    try {
      const db = await getDb();
      const rows = await readAll(db);
      const c = counts(rows);
      if (c.pending === 0) {
        clearRetry();
        setStatus({ ...c, state: "idle" });
        return;
      }
      if (!online()) {
        // offline: keep everything queued, no retries burned; the `online`
        // event flushes again, so no timer is needed
        clearRetry();
        setStatus({ ...c, state: "idle" });
        return;
      }
      setStatus({ ...c, state: "syncing" });

      // Replay pending items strictly in key (enqueue) order, one at a time,
      // skipping dead ones. Stop only on a retryable failure so ordering
      // guarantees hold (a session insert always lands before its sets).
      let authRefreshTried = false;

      for (const row of rows) {
        if (row.item.status === "dead" || row.item.status === "receipt") continue;
        // Someone else's queued work: leave it exactly where it is.
        if (!replayable(row.item)) continue;
        let item = row.item;
        let expectedItem = row.item;
        if (
          item.op.kind === "insert" && item.op.table === "set_voids" &&
          item.correction_link && await correctionReplacementQueued(db, item)
        ) {
          // Keep the original set visible until the replacement has actually
          // left the durable queue after an ACK. Continue independent writes.
          continue;
        }

        if (!item.mutation_id) {
          // Queued before mutation ids: give it one, durably, BEFORE the first
          // send, so a lost response is replayed under the same id.
          item = { ...item, mutation_id: uuid() };
          if (!await mutateCurrent(db, row.key, expectedItem, item, leaseOwner)) continue;
          expectedItem = item;
        }

        attempt: for (;;) {
          // Capture the identity used for this request before awaiting transport.
          // For old unstamped rows this is the only owner evidence the ACK can
          // carry; never look up a possibly switched account after the await.
          const requestOwner = whoAmI();
          if (item.user_id !== undefined && item.user_id !== requestOwner) break attempt;
          const operationOwner = item.user_id ?? requestOwner;
          if (leaseOwner && !await ownsLease(db, leaseOwner)) break attempt;
          let prescriptionDropped = false;
          const err = await applyOp(item, requestOwner, (change) => {
            if (change.prescriptionDropped) prescriptionDropped = true;
          });
          if (err === null) {
            // What the server now holds: a set whose prescription it dropped
            // landed without the link, so listeners see it that way (the
            // direct path's fk-prescription rewrite reported the same).
            const landedOp: OutboxOp =
              prescriptionDropped && item.op.kind === "insert" && item.op.table === "sets"
                ? { ...item.op, payload: { ...item.op.payload, prescription_id: null } }
                : item.op;
            let linkedCorrection: OutboxItem["correction_link"];
            if (item.op.kind === "insert" && item.op.table === "sets" && typeof operationOwner === "string") {
              const replacement = item.op.payload;
              linkedCorrection = rows.find(({ item: candidate }) => {
                if (candidate.op.kind !== "insert" || candidate.op.table !== "set_voids") return false;
                const link = candidate.correction_link;
                return typeof candidate.user_id === "string" && candidate.user_id === operationOwner &&
                  link?.session_id === replacement.session_id &&
                  link.replacement_id === replacement.id &&
                  link.original_id === candidate.op.payload.set_id;
              })?.item.correction_link;
            }
            const ackCorrectionLink = item.correction_link ?? linkedCorrection;
            if (item.correction_link && typeof item.user_id === "string") {
              // Keep only the owner-bound relation after the append-only void
              // is acknowledged. Queue readers exclude status=receipt; exact
              // server readback is still required before calling it Synced.
              const receipt = { ...item, status: "receipt" as const };
              if (!await mutateCurrent(db, row.key, expectedItem, receipt, leaseOwner)) break attempt;
              expectedItem = receipt;
            } else {
              if (!await mutateCurrent(db, row.key, expectedItem, null, leaseOwner)) break attempt;
            }
            setStatus({
              ...counts(await readAll(db)),
              lastError: null,
              lastSyncedAt: Date.now(),
            });
            try {
              onSynced?.(landedOp, operationOwner ?? null);
            } catch {
              // A listener's own bug must never look like a sync failure.
            }
            for (const listener of syncedListeners) {
              try {
                listener(landedOp, operationOwner, ackCorrectionLink);
              } catch {
                // Receipt listeners cannot turn an ACK into a transport failure.
              }
            }
            break attempt;
          }

          let kind = classify(item.op, err);

          // A refusal "for good" deletes the item AND (through onDiscarded)
          // the local pref, so it needs more than the response: the request
          // must have gone out as a CONFIRMED identity. A 42501 from a request
          // that ran as `anon` (token missing between a sign-out and this
          // flush) looks identical to "this exercise is not yours to see", and
          // forgetting the lifter's choice for that is not undone by signing
          // back in (L4). Unconfirmed means the item is kept: dead (visible,
          // retryable once signed in) when the session is gone, pending when
          // we could not find out.
          if (kind === "discard") {
            const confirmed = await identityConfirmed(requestOwner);
            if (confirmed === "no") kind = "dead";
            else if (confirmed === "unknown") kind = "retry";
          }

          if (kind === "discard") {
            if (!await mutateCurrent(db, row.key, expectedItem, null, leaseOwner)) break attempt;
            setStatus({ ...counts(await readAll(db)), lastError: null });
            try {
              onDiscarded?.(item.op);
            } catch {
              // best-effort, as onSynced
            }
            break attempt;
          }

          if (kind === "fk-prescription") {
            // prescription deleted server-side: keep the set, drop the link
            const op = item.op as Extract<
              OutboxOp,
              { kind: "insert"; table: "sets" }
            >;
            item = {
              ...withFailure(item, err),
              op: { ...op, payload: { ...op.payload, prescription_id: null } },
              // New bytes, new id: the old one is ledgered with the refusal.
              mutation_id: uuid(),
            };
            if (!await mutateCurrent(db, row.key, expectedItem, item, leaseOwner)) break attempt;
            expectedItem = item;
            continue attempt; // retry once; a second 23503 classifies as dead
          }

          if (kind === "auth" && !authRefreshTried && transport.refreshAuth) {
            authRefreshTried = true;
            let refreshed = false;
            // A refresh that THREW and a refresh that returned false are not
            // the same answer. Returning false means there is no valid
            // session — genuinely an auth failure, and the item is dead.
            // Throwing means we never found out: getSession() timed out on gym
            // wifi, the request was aborted, DNS failed. Treating that as a
            // verdict dead-lettered the entire queue for a transient
            // condition, and because authRefreshTried is per-flush, every
            // following item skipped the refresh and went straight to dead
            // too — a 25-set session showing as 25 failures because one
            // request took too long.
            let unreachable = false;
            try {
              refreshed = await transport.refreshAuth();
            } catch {
              unreachable = true;
            }
            if (refreshed) {
              item = withFailure(item, err);
              if (!await mutateCurrent(db, row.key, expectedItem, item, leaseOwner)) break attempt;
              expectedItem = item;
              continue attempt;
            }
            if (unreachable) {
              // fall through to the retryable path: stay pending, stop the
              // flush, try again on the next trigger
              item = withFailure(item, err);
              if (!await mutateCurrent(db, row.key, expectedItem, item, leaseOwner)) break attempt;
              expectedItem = item;
              setStatus({
                ...counts(await readAll(db)),
                state: "error",
                lastError: err.message,
              });
              scheduleRetry();
              return;
            }
            // refresh answered, and the answer was no: park below
          }

          if (kind === "dead" || kind === "auth") {
            item = { ...withFailure(item, err), status: "dead" };
            if (!await mutateCurrent(db, row.key, expectedItem, item, leaseOwner)) break attempt;
            expectedItem = item;
            setStatus({
              ...counts(await readAll(db)),
              lastError: err.message,
            });
            break attempt; // keep flushing past dead items
          }

          // retryable: record the failure and stop the whole flush
          item = withFailure(item, err);
          if (!await mutateCurrent(db, row.key, expectedItem, item, leaseOwner)) break attempt;
          setStatus({
            ...counts(await readAll(db)),
            state: "error",
            lastError: err.message,
          });
          scheduleRetry();
          return;
        }
      }

      // Nothing retryable is left (sent, dead or held), so stop backing off.
      clearRetry();
      const final = counts(await readAll(db));
      setStatus({ ...final, state: "idle" });
    } catch (e) {
      // IndexedDB itself failed; queue is untouched, surface the error.
      const message = e instanceof Error ? e.message : String(e);
      setStatus({ state: "error", lastError: message });
    }
  }

  /**
   * Was the request that just failed made by a signed-in `owner`? "yes" only
   * when the identity captured BEFORE the request is a real user, is still the
   * live one now, and (where the transport can say) the session is valid.
   * "no": not signed in / a different person. "unknown": the session check
   * itself could not be answered (offline), so nothing may be concluded.
   */
  async function identityConfirmed(owner: string | null): Promise<"yes" | "no" | "unknown"> {
    if (typeof owner !== "string" || whoAmI() !== owner) return "no";
    if (!transport.refreshAuth) return "yes";
    try {
      return (await transport.refreshAuth()) && whoAmI() === owner ? "yes" : "no";
    } catch {
      return "unknown";
    }
  }

  /** The payload `repairDeadLoadSet(s)` writes: the typed weight solved from
   *  the kept total, or an unknown authored pair when none reproduces it. */
  function repairedPayload(payload: SetInsert): SetInsert {
    return repairAuthoredLoad(payload).row;
  }

  /** That payload, run through the admission gate as a sets insert. */
  function repairedPayloadAccepted(payload: SetInsert): boolean {
    try {
      admit({ kind: "insert", table: "sets", payload: repairedPayload(payload) });
      return true;
    } catch {
      return false;
    }
  }

  async function applyOp(
    item: OutboxItem,
    ownerId: string | null,
    onLanded?: OutboxTransportContext["onLanded"],
  ): Promise<TransportError | null> {
    try {
      const ids = {
        ownerId,
        ...(item.mutation_id ? { mutationId: item.mutation_id } : {}),
        ...(item.correction_link ? { correctionLink: item.correction_link } : {}),
        ...(onLanded ? { onLanded } : {}),
      };
      if (item.op.kind === "insert")
        return await transport.insert(item.op.table, item.op.payload, { createdAt: item.created_at, ...ids });
      return await transport.update(item.op.table, item.op.id, item.op.patch, {
        createdAt: item.created_at,
        ...(item.session_patch_timestamps
          ? { sessionPatchTimestamps: item.session_patch_timestamps }
          : {}),
        ...ids,
      });
    } catch (e) {
      return {
        message: e instanceof Error ? e.message : String(e),
        code: null,
        status: null,
      };
    }
  }

  return {
    async nextSessionPatchTimestamps(sessionId, fields) {
      const db = await getDb();
      const tx = db.transaction(["outbox", "kv"], "readwrite");
      const timestamps = await issueSessionPatchTimestamps(sessionId, fields, tx);
      await tx.done;
      return timestamps;
    },

    async enqueue(op) {
      admit(op);
      const owner = stampOwner();
      const db = await getDb();
      const tx = observeAbort(db.transaction(["outbox", "kv"], "readwrite"));
      await tx.objectStore("outbox").add(await makeEnqueuedItem(op, owner, tx));
      await tx.done;
      await refreshCountsAfterCommit();
      void flush();
    },

    async enqueueBatch(ops) {
      // Every op is checked before the transaction opens: a throw half way
      // through would otherwise commit the rows already added.
      for (const op of ops) admit(op);
      const owner = stampOwner();
      if (ops.length === 0) return;
      const db = await getDb();
      if (ops.some((op) =>
        (op.kind === "insert" && op.table === "set_notes") ||
        (op.kind === "update" && op.table === "sessions")
      )) {
        const tx = observeAbort(db.transaction(["outbox", "kv"], "readwrite"));
        for (const op of ops) {
          await tx.objectStore("outbox").add(await makeEnqueuedItem(op, owner, tx));
        }
        await tx.done;
      } else {
        const tx = observeAbort(db.transaction("outbox", "readwrite"));
        for (const op of ops) await tx.store.add(makePendingItem(op, owner));
        await tx.done;
      }
      await refreshCountsAfterCommit();
      void flush();
    },

    async enqueueCorrection(sessionId, replacement, originalId, note) {
      admit({ kind: "insert", table: "sets", payload: replacement });
      const owner = stampOwner();
      const db = await getDb();
      const tx = db.transaction(["outbox", "kv"], "readwrite");
      const txDone = tx.done;
      // Observe aborts immediately, since a request may reject before we
      // reach the await below and IndexedDB then rejects `done` as well.
      void txDone.catch(() => undefined);
      const outboxStore = tx.objectStore("outbox");
      const kvStore = tx.objectStore("kv");
      const linkKey = cacheKeys.sessionCorrectionLinks(sessionId);
      try {
        await outboxStore.add(makePendingItem(
          { kind: "insert", table: "sets", payload: replacement },
          owner,
        ));
        await outboxStore.add({
          ...makePendingItem(
          { kind: "insert", table: "set_voids", payload: { set_id: originalId } },
          owner,
          ),
          correction_link: {
            session_id: sessionId,
            replacement_id: replacement.id,
            original_id: originalId,
          },
        });
        const links = (await kvStore.get(linkKey) as Record<string, string> | undefined) ?? {};
        await kvStore.put({ ...links, [replacement.id]: originalId }, linkKey);
        if (note !== undefined) {
          await outboxStore.add(await makeEnqueuedItem(
            { kind: "insert", table: "set_notes", payload: { set_id: replacement.id, note } },
            owner,
            tx,
          ));
          // KV session notes share the existing account-scoped cache marker.
          // A correction started by A may finish opening IndexedDB after the
          // device has switched to B or has unresolved identity. Keep A's
          // durable queue item held, but never repopulate the current cache
          // with A's note.
          if (owner !== null && owner !== undefined) {
            const notesKey = cacheKeys.sessionSetNotes(sessionId);
            const notes = (await kvStore.get(notesKey) as Record<string, string> | undefined) ?? {};
            if (stampOwner() === owner) {
              const nextNotes = { ...notes, [replacement.id]: note };
              delete nextNotes[originalId];
              await kvStore.put(nextNotes, notesKey);
            }
          }
        }
        await txDone;
      } catch (error) {
        try { tx.abort(); } catch { /* transaction may already have aborted */ }
        await txDone.catch(() => undefined);
        throw error;
      }
      await refreshCountsAfterCommit();
      void flush();
    },

    flush,

    async retryDead() {
      const owner = whoAmI();
      const db = await getDb();
      let requeued = 0;
      let stuck = 0;
      const rows = await readAll(db);
      if (!identityStillMatches(owner)) return { requeued: 0, stuck: 0 };
      const queuedSetIds = new Set(rows.flatMap(({ item }) =>
        item.op.kind === "insert" && item.op.table === "sets" ? [item.op.payload.id] : []));
      const retryingSetIds = new Set(rows.flatMap(({ item }) =>
        item.status === "dead" && isRetryable(item) &&
        item.op.kind === "insert" && item.op.table === "sets"
          ? [item.op.payload.id]
          : []));
      for (const row of rows) {
        if (!identityStillMatches(owner)) return { requeued, stuck };
        if (row.item.status !== "dead" || !belongsTo(row.item, owner)) continue;
        const correctionLink = row.item.correction_link;
        if (correctionLink && row.item.op.kind === "insert" &&
            row.item.op.table === "set_voids") {
          const replacementQueued = await correctionReplacementQueued(db, row.item);
          if (!identityStillMatches(owner)) return { requeued: 0, stuck: 0 };
          if (replacementQueued && !retryingSetIds.has(correctionLink.replacement_id)) {
            stuck++;
            continue;
          }
        }
        // A refused void/note cannot pass RLS until its parent set is on the
        // server. Keep it parked while that set remains anywhere in this queue.
        if (row.item.op.kind === "insert" &&
            (row.item.op.table === "set_voids" || row.item.op.table === "set_notes") &&
            queuedSetIds.has(row.item.op.payload.set_id)) {
          stuck++;
          continue;
        }
        // A row the server rejected on its own merits comes back refused, and
        // a retry that re-queues it only moves it from FAILED to FAILED via a
        // moment of false hope. It stays dead and stays exportable.
        if (!isRetryable(row.item)) {
          stuck++;
          continue;
        }
        if (!identityStillMatches(owner)) return { requeued, stuck };
        await db.put("outbox", {
          ...row.item,
          status: "pending",
          revision: (row.item.revision ?? 0) + 1,
          // The server ledgered the refusal under the old id; asking again
          // means a new mutation. The row's own client UUID still makes a
          // write that did land a no-op.
          mutation_id: uuid(),
        }, row.key);
        requeued++;
      }
      await refreshCounts();
      // Nothing was un-parked, so there is nothing new for a flush to find.
      if (requeued > 0) await flush();
      return { requeued, stuck };
    },

    async repairDeadLoadSet(key, expected) {
      // The rewritten payload meets the same admission gate as a new write
      // (F-4): a repair must not requeue a row the database would refuse again.
      if (!repairedPayloadAccepted(expected)) return false;
      const owner = whoAmI();
      const db = await getDb();
      const tx = db.transaction("outbox", "readwrite");
      const item = await tx.store.get(key);
      if (
        !item ||
        !identityStillMatches(owner) ||
        !isLoadRepairCandidate(item, owner) ||
        JSON.stringify(item.op.payload) !== JSON.stringify(expected)
      ) {
        await tx.done;
        return false;
      }
      // The exported payload retains the original authored value. The typed
      // pair is only ever SOLVED from the kept total (setLoad.ts); null means
      // unknown, never a fabricated claim that the lifter typed kg.
      await tx.store.put(
        {
          ...item,
          op: {
            ...item.op,
            payload: repairedPayload(item.op.payload),
          },
          status: "pending",
          last_error: null,
          last_code: null,
          last_status: null,
          revision: (item.revision ?? 0) + 1,
          mutation_id: uuid(),
        },
        key,
      );
      await tx.done;
      await refreshCountsAfterCommit();
      await flush();
      return true;
    },

    async repairDeadLoadSets(expected) {
      const owner = whoAmI();
      if (!owner || expected.length === 0 || new Set(expected.map((e) => e.key)).size !== expected.length) return false;
      const db = await getDb();
      const tx = db.transaction("outbox", "readwrite");
      const keys = await tx.store.getAllKeys();
      const current = await Promise.all(keys.map(async (key) => ({ key, item: await tx.store.get(key) })));
      const eligible = current.filter((row) => row.item && isLoadRepairCandidate(row.item, owner));
      const selected = new Map(expected.map((row) => [row.key, row]));
      // Compare the whole exported entry, not only the payload: retries,
      // error cause, owner and queue position are part of the reviewed copy.
      const valid = eligible.length === expected.length && eligible.every(({ key, item }) => {
        const saved = selected.get(key);
        return Boolean(item && saved && saved.loadRepairable === true &&
          saved.state === "dead" && saved.user_id === owner &&
          saved.created_at === (item.created_at ?? null) &&
          saved.retries === (item.retries ?? 0) &&
          saved.last_error === (item.last_error ?? null) &&
          saved.last_code === (item.last_code ?? null) &&
          saved.last_status === (item.last_status ?? null) &&
          saved.cause === deadKind(item.last_code, item.last_status) &&
          JSON.stringify(saved.op) === JSON.stringify(item.op));
      });
      // All or nothing: one row the admission gate would refuse again (F-4)
      // leaves every row dead, decided before anything is written.
      const gated = eligible.every(({ item }) => Boolean(item && isLoadRepairCandidate(item, owner) && repairedPayloadAccepted(item.op.payload)));
      if (!valid || !gated || whoAmI() !== owner) {
        await tx.done;
        return false;
      }
      for (const { key, item } of eligible) {
        // All or nothing: one row the gate would refuse leaves every row dead.
        if (!identityStillMatches(owner) || !item || !isLoadRepairCandidate(item, owner)) {
          tx.abort();
          return false;
        }
        await tx.store.put({
          ...item,
          op: { ...item.op, payload: repairedPayload(item.op.payload) },
          status: "pending",
          last_error: null,
          last_code: null,
          last_status: null,
          revision: (item.revision ?? 0) + 1,
          mutation_id: uuid(),
        }, key);
      }
      await tx.done;
      await refreshCountsAfterCommit();
      void flush();
      return true;
    },

    async inspect() {
      const owner = whoAmI();
      const db = await getDb();
      const rows = await readAll(db);
      if (!identityStillMatches(owner)) return [];
      return rows.filter(({ item }) => item.status !== "receipt").map(({ key, item }): OutboxEntry => {
        const dead = item.status === "dead";
        const visible = belongsTo(item, owner);
        const held = !visible || !replayable(item);
        return {
          key,
          op: held ? null : item.op,
          table: item.op.table,
          created_at: item.created_at ?? null,
          retries: item.retries ?? 0,
          last_error: held ? null : item.last_error ?? null,
          last_code: held ? null : item.last_code ?? null,
          last_status: held ? null : item.last_status ?? null,
          user_id: held ? null : item.user_id,
          correction_link: held ? undefined : item.correction_link,
          state: held ? "held" : dead ? "dead" : "waiting",
          cause: held || !dead ? null : deadKind(item.last_code, item.last_status),
          retryable: !held && dead && isRetryable(item),
          loadRepairable: !held && isLoadRepairCandidate(item, owner),
        };
      });
    },

    getStatus: () => status,
    isStatusKnown: () => statusKnown,

    subscribe(fn) {
      listeners.add(fn);
      return () => listeners.delete(fn);
    },

    subscribeSynced(fn) {
      syncedListeners.add(fn);
      return () => syncedListeners.delete(fn);
    },

    async pendingSets(sessionId) {
      const owner = whoAmI();
      const db = await getDb();
      const rows = await readAll(db);
      if (!identityStillMatches(owner)) return [];
      return rows
        .filter((r) => belongsTo(r.item, owner))
        .map((r) => r.item.op)
        .filter(
          (op): op is Extract<OutboxOp, { kind: "insert"; table: "sets" }> =>
            op.kind === "insert" && op.table === "sets",
        )
        .map((op) => op.payload)
        .filter((s) => s.session_id === sessionId);
    },

    async pendingSessionUpdateIds() {
      const owner = whoAmI();
      const db = await getDb();
      const rows = await readAll(db);
      if (!identityStillMatches(owner)) return new Set();
      return new Set(
        rows
          .filter((r) => belongsTo(r.item, owner))
          .map((r) => r.item.op)
          .filter(
            (
              op,
            ): op is Extract<OutboxOp, { kind: "update"; table: "sessions" }> =>
              op.kind === "update" && op.table === "sessions",
          )
          .map((op) => op.id),
      );
    },

    async pendingVoidIds() {
      const owner = whoAmI();
      const db = await getDb();
      const rows = await readAll(db);
      if (!identityStillMatches(owner)) return new Set();
      return new Set(
        rows.filter(({ item }) => item.status !== "receipt")
          .filter((r) => belongsTo(r.item, owner))
          .map((r) => r.item.op)
          .filter(
            (
              op,
            ): op is Extract<
              OutboxOp,
              { kind: "insert"; table: "set_voids" }
            > => op.kind === "insert" && op.table === "set_voids",
          )
          .map((op) => op.payload.set_id),
      );
    },

    async pendingDiscardIds() {
      const owner = whoAmI();
      const db = await getDb();
      const rows = await readAll(db);
      if (!identityStillMatches(owner)) return new Set();
      return new Set(
        rows
          .filter((r) => belongsTo(r.item, owner))
          // A failed discard has been refused by the server. Keeping it in
          // this optimistic-hide set would make the session disappear from
          // this device's history even though Postgres kept it live.
          .filter((r) => r.item.status !== "dead")
          .map((r) => r.item.op)
          .filter(
            (
              op,
            ): op is Extract<OutboxOp, { kind: "update"; table: "sessions" }> =>
              op.kind === "update" && op.table === "sessions",
          )
          // an end patch and a discard patch share a table and an id; only the
          // shape tells them apart
          .filter((op) => "discarded_at" in op.patch)
          .map((op) => op.id),
      );
    },

    async pendingRatedSessionIds() {
      const owner = whoAmI();
      const db = await getDb();
      const rows = await readAll(db);
      if (!identityStillMatches(owner)) return new Set();
      return new Set(
        rows
          .filter((r) => belongsTo(r.item, owner))
          .map((r) => r.item.op)
          .filter(
            (
              op,
            ): op is Extract<OutboxOp, { kind: "update"; table: "sessions" }> =>
              op.kind === "update" && op.table === "sessions",
          )
          // A finish carries session_rpe too, and it counts: a session ended
          // WITH a rating that has not flushed yet is a rated session, and
          // asking again would be the same duplicate prompt. What is excluded
          // is a finish that left it null, and a discard, which has no
          // session_rpe key at all.
          .filter(
            (op) => "session_rpe" in op.patch && op.patch.session_rpe !== null,
          )
          .map((op) => op.id),
      );
    },

    async correctionLinks(sessionId) {
      const owner = whoAmI();
      if (!owner) return {};
      const rows = await readAll(await getDb());
      if (!identityStillMatches(owner)) return {};
      const links: Record<string, string> = {};
      for (const { item } of rows) {
        const link = item.correction_link;
        if (item.user_id === owner && link?.session_id === sessionId) {
          links[link.replacement_id] = link.original_id;
        }
      }
      return links;
    },

    start() {
      window.addEventListener("online", () => void flush());
      // A phone that comes back from being locked or backgrounded does not
      // always fire `online` — the connection was never lost, the tab was
      // just asleep — so a write queued right before it locked could sit
      // there until the next unrelated write nudged the queue. Foreground
      // is exactly when someone is looking at the sync pill wondering why
      // it still says QUEUED. `document` does not exist in every test
      // environment this file runs under (outbox.test.ts is node, not
      // jsdom), so the listener is skippable there rather than a hard
      // dependency.
      if (typeof document !== "undefined") {
        document.addEventListener("visibilitychange", () => {
          if (document.visibilityState === "visible") void flush();
        });
      }
      // Identity arrives asynchronously and usually AFTER this first flush.
      // Items stamped with an owner are held until it does (see `replayable`),
      // so the queue has to be walked again once we know who we are — without
      // this, a boot-time queue waits for the next `online` event or the next
      // write, which for someone who opens the app just to check yesterday is
      // never.
      onIdentityChange?.(() => void flush());
      void refreshCounts().then(() => void flush());
    },
  };
}
