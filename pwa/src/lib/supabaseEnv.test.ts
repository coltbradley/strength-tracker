import { afterEach, describe, it, expect, vi } from "vitest";
import { assertProductionSupabaseEnv } from "./supabaseEnv";

const URL = "https://abcdefghijklmnop.supabase.co";
const KEY =
  "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U";

describe("assertProductionSupabaseEnv", () => {
  it("throws in production when the URL is the placeholder", () => {
    expect(() =>
      assertProductionSupabaseEnv(
        "https://placeholder.supabase.co",
        KEY,
        true,
        false,
      ),
    ).toThrow(/VITE_SUPABASE_URL/);
  });

  it("throws in production when the anon key is missing", () => {
    expect(() =>
      assertProductionSupabaseEnv(URL, undefined, true, false),
    ).toThrow(/VITE_SUPABASE_ANON_KEY/);
  });

  it("does not throw in dev with placeholders", () => {
    expect(() =>
      assertProductionSupabaseEnv(
        "https://placeholder.supabase.co",
        "placeholder-anon-key",
        false,
        false,
      ),
    ).not.toThrow();
  });

  it("does not throw in demo mode", () => {
    expect(() =>
      assertProductionSupabaseEnv(undefined, undefined, true, true),
    ).not.toThrow();
  });

  it("does not throw for a real production pair", () => {
    expect(() =>
      assertProductionSupabaseEnv(URL, KEY, true, false),
    ).not.toThrow();
  });
});

describe("supabase module import configuration order", () => {
  afterEach(() => {
    vi.resetModules();
    vi.unstubAllEnvs();
    vi.doUnmock("../dev/mockSupabase");
  });

  it("loads demo mode even when the unused Supabase URL is malformed", async () => {
    vi.stubEnv("VITE_DEMO", "1");
    vi.stubEnv("VITE_SUPABASE_URL", "not a URL");
    vi.stubEnv("VITE_SUPABASE_ANON_KEY", "");
    vi.doMock("../dev/mockSupabase", () => ({
      createMockSupabase: vi.fn(async () => ({})),
    }));

    await expect(import("./supabase")).resolves.toMatchObject({
      supabaseConfigured: true,
    });
  });

  it("reports missing production configuration before parsing its URL", async () => {
    vi.stubEnv("VITE_DEMO", "0");
    vi.stubEnv("VITE_SUPABASE_URL", "");
    vi.stubEnv("VITE_SUPABASE_ANON_KEY", "");
    vi.stubEnv("PROD", true);

    await expect(import("./supabase")).rejects.toThrow(/VITE_SUPABASE_URL/);
  });
});
