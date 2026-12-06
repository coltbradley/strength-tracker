import { beforeEach, describe, expect, it, vi } from "vitest";
vi.mock(
  "workbox-precaching",
  () => ({
    cleanupOutdatedCaches: vi.fn(),
    createHandlerBoundToURL: vi.fn(),
    precacheAndRoute: vi.fn(),
  }),
);
vi.mock(
  "workbox-routing",
  () => ({ NavigationRoute: vi.fn(), registerRoute: vi.fn() }),
);
let handlers: Record<string, (event: any) => void>, worker: any;
beforeEach(async () => {
  vi.resetModules();
  handlers = {};
  worker = {
    __WB_MANIFEST: [],
    addEventListener: (name: string, fn: any) => {
      handlers[name] = fn;
    },
    registration: {
      scope: "https://app.test/strength/",
      showNotification: vi.fn(),
      getNotifications: vi.fn().mockResolvedValue([{}, {}]),
    },
    navigator: { setAppBadge: vi.fn(), clearAppBadge: vi.fn() },
    clients: { matchAll: vi.fn().mockResolvedValue([]), openWindow: vi.fn() },
  };
  vi.stubGlobal("self", worker);
  // @ts-ignore Service worker has its own TS build target; this test runs it in a mocked worker.
  await import("./sw");
});
async function invoke(type: string, event: any) {
  let work: Promise<void> | undefined;
  handlers[type]({
    ...event,
    waitUntil: (p: Promise<void>) => {
      work = p;
    },
  });
  await work;
}
describe("BE-122 notification destination and badge", () => {
  it("opens the fixed health destination without trusting a supplied external URL", async () => {
    await invoke("notificationclick", {
      notification: {
        close: vi.fn(),
        data: { kind: "ostrc_weekly", url: "https://evil.test" },
      },
    });
    expect(worker.clients.openWindow).toHaveBeenCalledWith(
      "https://app.test/strength/?checkin=ostrc_weekly",
    );
  });
  it("opens a health sheet in the existing in-scope app without navigating away from a staged workout", async () => {
    const client = {
      url: "https://app.test/strength/session/123",
      visibilityState: "visible",
      focus: vi.fn(),
      postMessage: vi.fn(),
    };
    worker.clients.matchAll.mockResolvedValue([client]);
    await invoke("notificationclick", {
      notification: { close: vi.fn(), data: { kind: "next_morning_pain" } },
    });
    expect(client.focus).toHaveBeenCalled();
    expect(client.postMessage).toHaveBeenCalledWith({
      type: "OPEN_HEALTH_CHECKIN",
      kind: "next_morning_pain",
    });
    expect(worker.clients.openWindow).not.toHaveBeenCalled();
  });
  it("counts the displayed unread notifications instead of guessing one", async () => {
    await invoke("push", {
      data: { json: () => ({ kind: "rest", badge: 99 }) },
    });
    expect(worker.navigator.setAppBadge).toHaveBeenCalledWith(2);
  });
  it("never focuses another origin or another app path", async () => {
    worker.clients.matchAll.mockResolvedValue([{
      url: "https://other.test/",
      focus: vi.fn(),
    }, { url: "https://app.test/other/", focus: vi.fn() }]);
    await invoke("notificationclick", {
      notification: { close: vi.fn(), data: { kind: "rest" } },
    });
    expect(worker.clients.openWindow).toHaveBeenCalledWith(
      "https://app.test/strength/",
    );
  });
});
