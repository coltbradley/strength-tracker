/// <reference lib="webworker" />
// The service worker, written by hand.
//
// Until 6f this file did not exist: vite-plugin-pwa GENERATED the worker
// (`generateSW`) from the config in vite.config.ts. A push handler cannot be
// expressed in that config, so the worker is now source (`injectManifest`), and
// the first job of this file is to be EXACTLY the worker generateSW produced —
// same precache, same navigation fallback, same update semantics — with the
// two push listeners added at the bottom. The built `dist/sw.js` was diffed
// against the generated one when this landed: 11 precache entries before, 11
// after.
//
// WHAT THE GENERATED WORKER DID, reproduced in order:
//
//   1. `skipWaiting` ONLY on the SKIP_WAITING message. registerType is
//      "prompt" (see CLAUDE.md on updates): a new build installs and WAITS, and
//      main.tsx decides when to send this message — never mid-set. An
//      unconditional skipWaiting here, or `clientsClaim()`, would reintroduce
//      the reload-under-a-lifter that "prompt" exists to prevent. generateSW
//      emitted neither, so neither is here.
//   2. Precache the app shell from the manifest the build injects.
//   3. Drop caches left by older Workbox versions.
//   4. Serve index.html for navigations, so a cold offline launch of any
//      route paints the app.
//
// WHAT IT DID NOT DO, and this file does not either: runtime caching. No
// fetch handler touches a cross-origin request. Supabase responses are never
// in the Cache API — the app keeps its own IndexedDB cache — and exercise
// photos are deliberately fetched live.

import {
  cleanupOutdatedCaches,
  createHandlerBoundToURL,
  precacheAndRoute,
  type PrecacheEntry,
} from "workbox-precaching";
import { NavigationRoute, registerRoute } from "workbox-routing";

declare const self: ServiceWorkerGlobalScope & {
  /** injected by vite-plugin-pwa at build time */
  __WB_MANIFEST: Array<PrecacheEntry | string>;
};

// 1. The update handshake. workbox-window's messageSkipWaiting() sends
//    exactly this shape; main.tsx triggers it through registerSW's updateSW.
self.addEventListener("message", (event) => {
  if (event.data && event.data.type === "SKIP_WAITING") self.skipWaiting();
});

// 2 + 3. The app shell.
precacheAndRoute(self.__WB_MANIFEST);
cleanupOutdatedCaches();

// 4. Navigations fall back to the shell. Relative to the worker's scope, so
//    subpath hosting (PAGES_BASE) works unchanged.
registerRoute(new NavigationRoute(createHandlerBoundToURL("index.html")));

// ---- push alerts -----------------------------------------------------------
//
// The push-alerts edge function sends one of these when a rest ends, or when a
// check-in is due, and the app is closed or suspended. The payload is JSON the
// function wrote; it is still treated as DATA -- every field is checked before
// it is shown, because a service worker rendering unchecked strings onto a lock
// screen is the same class of mistake as innerHTML.

interface AlertPayload {
  kind?: unknown;
  title?: unknown;
  body?: unknown;
  url?: unknown;
  badge?: unknown;
  alert_id?: unknown;
  fire_at?: unknown;
}

/**
 * Defaults per kind, used when the server said nothing readable.
 *
 * A push under `userVisibleOnly` MUST show a notification, so there is no
 * branch here that shows nothing: an unreadable payload still means something
 * happened, and saying so vaguely beats a silent push (which browsers punish
 * by revoking the subscription).
 */
const ALERT_KINDS = {
  rest: { title: "Rest over", body: "Next set." },
  ostrc_weekly: { title: "Weekly check", body: "Anything bothering you?" },
  next_morning_pain: {
    title: "How does it feel this morning?",
    body: "The morning after is the one that counts.",
  },
} as const;

type AlertKind = keyof typeof ALERT_KINDS;

function readKind(v: unknown): AlertKind {
  return typeof v === "string" && Object.hasOwn(ALERT_KINDS, v)
    ? (v as AlertKind)
    : "rest";
}

self.addEventListener("push", (event) => {
  let data: AlertPayload = {};
  try {
    const parsed: unknown = event.data?.json();
    if (parsed && typeof parsed === "object") data = parsed as AlertPayload;
  } catch {
    // Not JSON. Still a real event; the defaults below say so.
  }
  const kind = readKind(data.kind);
  const fallback = ALERT_KINDS[kind];
  const title = typeof data.title === "string" && data.title.length > 0
    ? data.title
    : fallback.title;
  const body = typeof data.body === "string" ? data.body : fallback.body;

  // `tag` collapses a backlog into one notification and `renotify` makes a
  // replacement buzz again -- one rest, one alert, even if a phone was offline
  // and two arrive together. TAGGED BY KIND, because the same mechanism that
  // usefully collapses two rest alerts would otherwise let a check-in prompt
  // silently REPLACE a rest alert on the lock screen. The browser requires a
  // notification for a push received under userVisibleOnly, so this is not
  // conditional on whether the app is open: the tone plays too when it is, and
  // two cues beats none.
  event.waitUntil(
    (async () => {
      await self.registration.showNotification(title, {
        body,
        tag: kind,
        renotify: true,
        data,
      } as NotificationOptions);

      await updateUnreadBadge();
    })(),
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  event.waitUntil(
    (async () => {
      await updateUnreadBadge();
      const scope = new URL(self.registration.scope);
      const clients = (await self.clients.matchAll({
        type: "window",
        includeUncontrolled: false,
      }))
        .filter((client) => {
          const url = new URL(client.url);
          return url.origin === scope.origin &&
            url.pathname.startsWith(scope.pathname);
        });
      const target = clients.find((client) =>
        client.visibilityState === "visible"
      ) ?? clients[0];
      const kind = readKind(event.notification.data?.kind);
      if (target) {
        await target.focus();
        if (kind !== "rest") {
          target.postMessage({ type: "OPEN_HEALTH_CHECKIN", kind });
        }
        return;
      }
      const destination = new URL(scope);
      if (kind !== "rest") destination.searchParams.set("checkin", kind);
      await self.clients.openWindow(destination.href);
    })(),
  );
});

/** Badge counts unread displayed notifications, not guessed server work.
 * Foreground means read-all; a click closes only the selected notification. */
async function updateUnreadBadge(): Promise<void> {
  try {
    const count = (await self.registration.getNotifications()).length;
    const badge = self.navigator as WorkerNavigator & {
      setAppBadge?: (n: number) => Promise<void>;
      clearAppBadge?: () => Promise<void>;
    };
    if (count === 0) await badge.clearAppBadge?.();
    else await badge.setAppBadge?.(Math.min(99, count));
  } catch { /* Optional decoration must not prevent delivery or opening. */ }
}
