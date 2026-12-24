import { createClient } from "@supabase/supabase-js";
import { afterEach, describe, expect, it, vi } from "vitest";

afterEach(() => {
  vi.unstubAllEnvs();
  vi.resetModules();
});

async function headerOf(env: Record<string, string>): Promise<string | null> {
  for (const [k, v] of Object.entries(env)) vi.stubEnv(k, v);
  vi.resetModules();
  const { clientInfo } = await import("./build");
  let sent: Headers | null = null;
  const client = createClient("https://example.supabase.co", "anon", {
    auth: { persistSession: false },
    global: {
      clientInfo: clientInfo(),
      fetch: async (_url, init) => {
        sent = new Headers(init?.headers);
        return new Response("[]", { status: 200 });
      },
    },
  });
  await client.from("sets").select("id");
  return sent!.get("x-client-info");
}

// rollout.client_info (20261224020000) reads `key=value` between semicolons,
// values of [A-Za-z0-9.+:_-] only.
const param = (header: string | null, key: string) =>
  header?.split(";").map((p) => p.trim()).find((p) => p.startsWith(`${key}=`))?.match(/^[a-z]+=([A-Za-z0-9.+:_-]{1,64})$/)?.[1];

describe("clientInfo on the wire", () => {
  it("names the app, the build and when it was built, in the form the database reads", async () => {
    const h = await headerOf({ VITE_BUILD_SHA: "abc1234def", VITE_BUILD_TIME: "2026-12-24T10:00:00Z" });
    expect(h).toMatch(/^supabase-js/);
    expect([param(h, "app"), param(h, "build"), param(h, "built")])
      .toEqual(["pwa", expect.stringMatching(/\+abc1234$/), "2026-12-24T10:00:00Z"]);
  });

  it("a local build says nothing about when it was made", async () => {
    expect(param(await headerOf({ VITE_BUILD_TIME: "" }), "built")).toBeUndefined();
  });
});
