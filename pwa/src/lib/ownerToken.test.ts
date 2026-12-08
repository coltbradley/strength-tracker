// A queued write goes out only with its owner's token (audit A-7, #124): the
// token is checked at the moment it is attached, and the request carries
// exactly that token. Another account's token sends nothing and leaves the
// item waiting, then held for its owner; never dead, never acknowledged.
import "fake-indexeddb/auto";
import { IDBFactory } from "fake-indexeddb";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { bearerForOwner, jwtSubject, OTHER_ACCOUNT_CODE, type SessionAnswer } from "./ownerToken";
import { classify, createOutbox, type OutboxTransport } from "./outbox";
import { getDb, resetDbForTests, type OutboxItem } from "./db";
import { createMutationTransport, type RawMutationRpc } from "./mutationTransport";
import type { MutationEnvelope } from "./mutations";
import type { SetInsert } from "./types";

const A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";

function b64url(text: string): string {
  const bytes = new TextEncoder().encode(text);
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** An unsigned token with these claims: decoding is all the client does. */
function jwt(claims: Record<string, unknown>): string {
  return `${b64url(JSON.stringify({ alg: "HS256", typ: "JWT" }))}.${b64url(JSON.stringify(claims))}.sig`;
}

const session = (token: string): SessionAnswer => ({ data: { session: { access_token: token } }, error: null });
const neverRetryable = () => false;

const set: SetInsert = {
  id: "22222222-2222-4222-8222-222222222222",
  session_id: "11111111-1111-4111-8111-111111111111",
  exercise_id: "Barbell_Squat",
  prescription_id: null,
  set_index: 0,
  set_type: "working",
  load_kg: 100,
  reps: 5,
  performed_at: "2026-12-08T10:00:00.000Z",
  rest_seconds_actual: null,
};
const op = { kind: "insert", table: "sets", payload: set } as const;

describe("jwtSubject", () => {
  it("decodes the sub of a base64url payload without padding", () => {
    // Claims whose payload needs the url alphabet (`~~~` encodes with a `+`)
    // and had its padding stripped, so the decoder must restore both.
    const token = jwt({ sub: A, k: "~~~" });
    expect(token.split(".")[1]).toMatch(/[-_]/);
    expect(token.split(".")[1].length % 4).not.toBe(0);
    expect(jwtSubject(token)).toBe(A);
    expect(jwtSubject(jwt({ sub: B, name: "Zoë" }))).toBe(B);
  });

  it("is null for anything that is not a readable JWT with a string sub", () => {
    for (const token of ["", "t", "a.b.c", "a.b", "a.b.c.d", "x.!!!.y", "demo-access-token",
      `${b64url("{}")}.${b64url("not json")}.s`, `${b64url("{}")}.${b64url("[1]")}.s`]) {
      expect(jwtSubject(token)).toBeNull();
    }
    expect(jwtSubject(jwt({ role: "anon" }))).toBeNull();
    expect(jwtSubject(jwt({ sub: 42 }))).toBeNull();
  });
});

describe("bearerForOwner", () => {
  it("sends the owner's own token, exactly, in any case", async () => {
    const token = jwt({ sub: A });
    expect(await bearerForOwner(A, async () => session(token), neverRetryable))
      .toEqual({ ok: true, authorization: `Bearer ${token}` });
    expect(await bearerForOwner(A.toUpperCase(), async () => session(token), neverRetryable))
      .toEqual({ ok: true, authorization: `Bearer ${token}` });
  });

  it("refuses another account's token as retryable other_account, never dead", async () => {
    const bearer = await bearerForOwner(A, async () => session(jwt({ sub: B })), neverRetryable);
    expect(bearer.ok).toBe(false);
    if (bearer.ok) return;
    expect(bearer.error).toMatchObject({ code: OTHER_ACCOUNT_CODE, status: null });
    // The message never names the other account.
    expect(bearer.error.message).not.toContain(B);
    expect(classify(op, bearer.error)).toBe("retry");
  });

  it("leaves a token that is not a readable JWT to the server", async () => {
    expect(await bearerForOwner(A, async () => session("demo-access-token"), neverRetryable))
      .toEqual({ ok: true, authorization: "Bearer demo-access-token" });
  });

  it("sends nothing without a session: retryable when it could not ask, the server's 401 otherwise", async () => {
    const unreachable = new Error("fetch failed");
    const noAnswer = await bearerForOwner(
      A,
      async () => ({ data: { session: null }, error: unreachable }),
      (e) => e === unreachable,
    );
    expect(noAnswer).toMatchObject({ ok: false, error: { code: null, status: null } });
    if (!noAnswer.ok) expect(classify(op, noAnswer.error)).toBe("retry");

    const signedOut = await bearerForOwner(A, async () => ({ data: { session: null }, error: null }), neverRetryable);
    expect(signedOut).toMatchObject({ ok: false, error: { code: null, status: 401 } });
    if (!signedOut.ok) expect(classify(op, signedOut.error)).toBe("auth");
  });

  it("checks nothing when no owner is given (a single-user outbox)", async () => {
    const readSession = vi.fn(async () => session(jwt({ sub: B })));
    expect(await bearerForOwner(undefined, readSession, neverRetryable)).toEqual({ ok: true, authorization: null });
    expect(await bearerForOwner(null, readSession, neverRetryable)).toEqual({ ok: true, authorization: null });
    expect(readSession).not.toHaveBeenCalled();
  });
});

describe("outbox: the identity check passes for A but the token attached is B's", () => {
  beforeEach(() => {
    globalThis.indexedDB = new IDBFactory();
    resetDbForTests();
  });

  it("sends nothing; the item stays waiting, is held for A, and goes with A's token", async () => {
    let who: string | null = A;
    let token = jwt({ sub: B });
    // postgrest-js's shape: the call is built, given its headers, then sent
    // when awaited. `sent` records each request with the header it carried.
    const sent: Array<string | undefined> = [];
    const rpc = vi.fn((_fn: "apply_mutation", args: { p_envelope: MutationEnvelope }) => {
      let authorization: string | undefined;
      const answer = { data: { status: "accepted", mutation_id: args.p_envelope.mutation_id, data: {} }, error: null };
      const call = {
        setHeader(name: string, value: string) {
          if (name === "Authorization") authorization = value;
          return call;
        },
        then<T1, T2>(ok?: ((v: typeof answer) => T1) | null, ko?: ((e: unknown) => T2) | null) {
          sent.push(authorization);
          return Promise.resolve(answer).then(ok, ko);
        },
      };
      return call;
    });
    const legacy: OutboxTransport = { insert: vi.fn(async () => null), update: vi.fn(async () => null) };
    const transport = createMutationTransport({
      legacy,
      client: { rpc } as RawMutationRpc,
      enabled: () => true,
      clientInfo: () => ({ platform: "pwa", build: "test" }),
      currentUserId: () => who,
      bearerFor: (owner) => bearerForOwner(owner, async () => session(token), neverRetryable),
    });
    const synced = vi.fn();
    const box = createOutbox({
      getDb,
      transport,
      isOnline: () => true,
      currentUserId: () => who,
      onSynced: synced,
      retryDelaysMs: [3_600_000],
    });
    box.subscribeSynced(synced);
    const stored = async () => (await (await getDb()).getAll("outbox")) as OutboxItem[];

    await box.enqueue(op);
    // enqueue flushes; make sure a pass has run with the identity check
    // passing (who === A) and B's token live.
    await box.flush();
    expect(rpc).not.toHaveBeenCalled();
    expect(sent).toEqual([]);
    expect(legacy.insert).not.toHaveBeenCalled();
    expect(synced).not.toHaveBeenCalled();
    let items = await stored();
    expect(items).toHaveLength(1);
    expect(items[0]).toMatchObject({ user_id: A, status: "pending", last_code: OTHER_ACCOUNT_CODE });
    expect(box.getStatus()).toMatchObject({ pending: 1, dead: 0 });
    expect((await box.inspect())[0]).toMatchObject({ state: "waiting", cause: null });

    // The identity mirror catches up with the session: A's write is held.
    who = B;
    await box.flush();
    expect(rpc).not.toHaveBeenCalled();
    expect(legacy.insert).not.toHaveBeenCalled();
    items = await stored();
    expect(items).toHaveLength(1);
    expect(items[0].status).toBe("pending");
    expect(box.getStatus()).toMatchObject({ pending: 1, held: 1, dead: 0 });
    expect((await box.inspect())[0]).toMatchObject({ state: "held" });

    // A signs back in: it goes, with A's token and nobody else's.
    who = A;
    token = jwt({ sub: A });
    await box.flush();
    expect(rpc).toHaveBeenCalledTimes(1);
    expect(sent).toEqual([`Bearer ${token}`]);
    expect(await stored()).toHaveLength(0);
    expect(synced).toHaveBeenCalled();
    expect(box.getStatus()).toMatchObject({ pending: 0, dead: 0, held: 0 });
  });
});
