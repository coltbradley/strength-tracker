import { describe, expect, it } from "vitest";
import { mergeSetNotes, pendingSetNotes } from "./setNotes";
import type { OutboxEntry } from "./outbox";

const entry = (table: string, set_id: string, note = "x", user_id = "owner-a"): OutboxEntry =>
  ({
    op: { kind: "insert", table, payload: { set_id, note } },
    table,
    user_id,
  }) as never;

describe("mergeSetNotes", () => {
  it("UI-21: a fresh server note replaces an acknowledged stale cached one", () => {
    expect(
      mergeSetNotes(
        { a: "Newer server note" },
        {},
        {},
      ),
    ).toEqual({ a: "Newer server note" });
  });

  it("UI-21: a note still owed to the server keeps its local text", () => {
    expect(
      mergeSetNotes({ a: "server" }, { a: "typed offline" }, {}),
    ).toEqual({ a: "typed offline" });
  });

  it("lets a later fresh server read remove an acknowledged note absent on the server", () => {
    expect(
      mergeSetNotes({ b: "other device" }, {}, {}),
    ).toEqual({ b: "other device" });
  });

  it("keeps a local edit made after this fresh read started", () => {
    expect(
      mergeSetNotes({ a: "other device" }, {}, { a: "edited during read" }),
    ).toEqual({ a: "edited during read" });
  });

  it("pendingSetNotes picks only current-owner set_notes inserts", () => {
    expect(
      pendingSetNotes([
        entry("set_notes", "a", "current owner"),
        entry("set_notes", "b", "foreign owner", "owner-b"),
        entry("set_voids", "c"),
      ], "owner-a"),
    ).toEqual({ a: "current owner" });
  });
});
