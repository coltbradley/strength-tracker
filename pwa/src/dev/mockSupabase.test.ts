// @vitest-environment jsdom
// The demo's stand-in client must speak every query shape the app uses, or a
// harmless demo run paints a red toast that hides a real regression.
import "fake-indexeddb/auto";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { createMockSupabase } from "./mockSupabase";
import { getExercisePrefRows } from "../lib/data";

const h = vi.hoisted(() => ({ client: null as unknown }));
vi.mock("../lib/supabase", () => ({
  supabase: {
    from: (t: string) => (h.client as { from(t: string): unknown }).from(t),
    auth: {
      onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
      getSession: async () => ({ data: { session: null }, error: null }),
    },
  },
}));

type Mock = Awaited<ReturnType<typeof createMockSupabase>>;
beforeEach(async () => {
  h.client = await createMockSupabase();
});
afterEach(() => window.history.replaceState({}, "", "/"));

async function clientForScenario(scenario: string): Promise<Mock> {
  window.history.replaceState({}, "", `/?demo=${scenario}`);
  return await createMockSupabase();
}

describe("mock supabase", () => {
  it(".range returns the inclusive window of the ordered rows", async () => {
    const mock = h.client as Mock;
    const { data } = await mock
      .from("exercises")
      .select("id")
      .order("id", { ascending: true })
      .range(1, 3);
    expect(data).toHaveLength(3);
    const all = await mock.from("exercises").select("id").order("id", { ascending: true });
    expect((data as { id: string }[]).map((r) => r.id)).toEqual(
      (all.data as { id: string }[]).slice(1, 4).map((r) => r.id),
    );
  });

  it("takes the per-request header the outbox attaches its owner's token with (#124)", async () => {
    // Without it every queued write in the demo (and the live load-sync
    // harness, which runs on it) would throw before reaching the store.
    const mock = h.client as Mock;
    const auth = "Bearer demo-access-token";
    const plain = await mock.from("exercises").select("id").order("id", { ascending: true }).limit(2);
    const withHeader = await mock
      .from("exercises")
      .select("id")
      .order("id", { ascending: true })
      .limit(2)
      .setHeader("Authorization", auth);
    expect(withHeader.data).toEqual(plain.data);
    expect(withHeader.error).toBeNull();
    const rpc = await mock.rpc("not_a_supported_rpc", {}).setHeader("Authorization", auth);
    expect(rpc).toEqual(await mock.rpc("not_a_supported_rpc", {}));
  });

  it("lets getExercisePrefRows page exercise_prefs without throwing", async () => {
    await expect(getExercisePrefRows()).resolves.toEqual([]);
  });

  it("serves the coach_observations relation", async () => {
    const { data, error } = await (h.client as Mock)
      .from("coach_observations")
      .select("id, topic, observation, check_back_on")
      .eq("status", "open")
      .order("check_back_on", { ascending: true });
    expect(error).toBeNull();
    expect(data).toEqual([]);
  });

  it("applies newer session fields only to an open session owned by the demo user", async () => {
    const mock = await clientForScenario("active");
    const session = mock.__demo.store.sessions.find((row) => row.id === "sess-active")!;
    const patch = (p_patch: Record<string, unknown>, stamp: string, p_precondition = "open") =>
      mock.rpc("apply_session_patch", {
        p_session_id: session.id,
        p_patch,
        p_field_timestamps: Object.fromEntries(Object.keys(p_patch).map((field) => [field, stamp])),
        p_precondition,
      });

    const first = await patch({ session_rpe: 6, notes: "first" }, "2026-10-01T10:00:00.000Z");
    expect(first).toMatchObject({ data: true, error: null });
    const newer = await patch({ session_rpe: 8 }, "2026-10-01T10:02:00.000Z");
    expect(newer).toMatchObject({ data: true, error: null });
    const stale = await patch({ session_rpe: 4, bodyweight_kg: 72 }, "2026-10-01T10:01:00.000Z");
    expect(stale).toMatchObject({ data: true, error: null });
    expect(session.session_rpe).toBe(8);
    expect(session.bodyweight_kg).toBe(72);
    expect(session.notes).toBe("first");

    mock.__demo.store.sessions.push({ ...session, id: "foreign-session", user_id: "other-user" });
    expect(await mock.rpc("apply_session_patch", {
      p_session_id: "foreign-session", p_patch: { notes: "wrong owner" },
      p_field_timestamps: { notes: "2026-10-01T10:03:00.000Z" }, p_precondition: "none",
    })).toMatchObject({ data: false, error: null });
    expect(await mock.rpc("apply_session_patch", {
      p_session_id: "missing", p_patch: { notes: "missing" },
      p_field_timestamps: { notes: "2026-10-01T10:03:00.000Z" }, p_precondition: "none",
    })).toMatchObject({ data: false, error: null });

    session.ended_at = "2026-10-01T10:04:00.000Z";
    expect(await patch({ notes: "requires open" }, "2026-10-01T10:05:00.000Z", "open"))
      .toMatchObject({ data: false, error: null });
    expect(await patch({ notes: "requires not ended" }, "2026-10-01T10:05:00.000Z", "ended_at_null"))
      .toMatchObject({ data: false, error: null });
    expect(await patch({ notes: "allowed without precondition" }, "2026-10-01T10:05:00.000Z", "none"))
      .toMatchObject({ data: true, error: null });
    expect(session.notes).toBe("allowed without precondition");

    session.ended_at = null;
    session.discarded_at = "2026-10-01T10:06:00.000Z";
    expect(await patch({ notes: "discarded is not open" }, "2026-10-01T10:07:00.000Z", "open"))
      .toMatchObject({ data: false, error: null });
  });

  it("add_custom_exercise makes the id, as the server does (#99)", async () => {
    const mock = await createMockSupabase();
    const r = await mock.rpc("add_custom_exercise", {
      p_owner_id: null, p_name: "Écarté Machine", p_primary_muscles: ["chest"], p_secondary_muscles: [],
      p_equipment: "machine", p_mechanic: "isolation", p_force: null, p_category: "strength",
      p_level: "intermediate", p_instructions: [],
    });
    expect(r.error).toBeNull();
    expect(r.data).toMatch(/^Ecarte_Machine-[0-9a-f]{16}$/);
    const row = mock.__demo.store.exercises.find((e) => e.id === r.data);
    expect(row).toMatchObject({ name: "Écarté Machine", equipment: "machine", source: "custom" });
  });

  it("rejects unknown RPCs explicitly and keeps offline calls offline", async () => {
    const mock = await createMockSupabase();
    const unsupported = await mock.rpc("not_a_supported_rpc", {});
    expect(unsupported.data).toBeNull();
    expect(unsupported.error?.message).toMatch(/unsupported rpc/i);

    const offline = await clientForScenario("offline");
    const offlineSession = offline.__demo.store.sessions[0];
    const before = { ...offlineSession };
    const rejected = await offline.rpc("apply_session_patch", {
      p_session_id: offlineSession.id, p_patch: { session_rpe: 8 },
      p_field_timestamps: { session_rpe: "2026-10-01T10:00:00.000Z" }, p_precondition: "none",
    });
    expect(rejected.data).toBeNull();
    expect(rejected.error?.message).toMatch(/failed to fetch/i);
    expect(rejected.status).toBe(0);
    expect(offlineSession).toEqual(before);
  });
});
