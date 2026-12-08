import { describe, expect, it } from "vitest";
import { isMutationName, MUTATION_VERSIONS, parseMutationResult } from "./mutations";

// The reference client that used to live beside these (buildEnvelope,
// outcomeOf, sendMutation) had no production caller and answered every
// PostgREST error with "retry", which is not what the PWA does (ST-184, audit
// E-2). The transport and its tests (mutationTransport.test.ts) are the
// reference now; this file covers the shared parser it uses.

const MID = "00000000-0000-4000-8000-0000000d0001";

describe("parseMutationResult", () => {
  it("narrows the four server statuses and keeps what each one carries", () => {
    expect(parseMutationResult({ status: "accepted", mutation_id: MID, data: { created: true }, replayed: false }))
      .toEqual({
        status: "accepted",
        mutation_id: MID,
        name: undefined,
        version: undefined,
        code: undefined,
        message: undefined,
        data: { created: true },
        replayed: false,
        min_version: undefined,
        max_version: undefined,
      });
    expect(parseMutationResult({ status: "accepted", mutation_id: MID, replayed: true })).toMatchObject({ replayed: true });
    expect(parseMutationResult({ status: "rejected", code: "23514", message: "cannot discard" }))
      .toMatchObject({ status: "rejected", code: "23514", message: "cannot discard", replayed: false });
    expect(parseMutationResult({ status: "retry", code: "parent_missing" }))
      .toMatchObject({ status: "retry", code: "parent_missing" });
    expect(parseMutationResult({ status: "unsupported", code: "version_too_old", min_version: 2, max_version: 3 }))
      .toMatchObject({ status: "unsupported", code: "version_too_old", min_version: 2, max_version: 3 });
  });

  it("treats anything unreadable as a retry, never as a final answer", () => {
    for (const raw of [null, "accepted", [], {}, { status: "ok" }]) {
      expect(parseMutationResult(raw)).toEqual({ status: "retry", code: "unreadable_response", replayed: false });
    }
  });

  it("drops fields of the wrong type rather than trusting them", () => {
    const r = parseMutationResult({ status: "accepted", mutation_id: 7, code: 1, data: [1], replayed: "yes", min_version: "2" });
    expect(r.mutation_id).toBeUndefined();
    expect(r.code).toBeUndefined();
    expect(r.data).toBeUndefined();
    expect(r.replayed).toBe(false);
    expect(r.min_version).toBeUndefined();
  });
});

describe("isMutationName", () => {
  it("knows every name this build publishes a version for, and nothing inherited", () => {
    for (const name of Object.keys(MUTATION_VERSIONS)) expect(isMutationName(name)).toBe(true);
    for (const name of ["toString", "__proto__", "constructor", "log_sets", ""]) expect(isMutationName(name)).toBe(false);
  });
});
