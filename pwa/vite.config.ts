import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import { VitePWA } from "vite-plugin-pwa";

// Service worker precaches the app shell only. Supabase REST responses are
// deliberately NOT cached by the SW — the app does its own IndexedDB caching
// and we never want authed API responses in the Cache API.
// Subpath hosting (e.g. GitHub Pages at /strength-tracker/): build with
// PAGES_BASE=/strength-tracker/ — base, router basename (via BASE_URL), and
// the manifest all follow.
const base = process.env.PAGES_BASE || "/";

// The deploy smoke reads this back from the SERVED site and compares it to the
// commit it meant to publish (A-135): printing github.sha only proved what the
// workflow intended. json is outside the service worker's globPatterns, so
// this file is never precached and always reflects what Pages serves.
const buildStamp = {
  name: "build-stamp",
  apply: "build" as const,
  generateBundle(this: {
    emitFile: (file: { type: "asset"; fileName: string; source: string }) => void;
  }) {
    this.emitFile({
      type: "asset",
      fileName: "build.json",
      source: JSON.stringify({
        sha: process.env.VITE_BUILD_SHA || null,
        package_version: process.env.VITE_APP_VERSION || null,
        built_at: process.env.VITE_BUILD_TIME || null,
      }),
    });
  },
};

export default defineConfig({
  base,
  build: {
    // Vite 6's default ("modules"), written out. Vite 7 and 8 raised the
    // default to Safari 16.4 / Chrome 111, which would quietly stop the app
    // loading on an older iPhone. Dropping browsers is a product decision,
    // not something a dependency bump gets to make.
    target: ["es2020", "edge88", "firefox78", "chrome87", "safari14"],
  },
  plugins: [
    react(),
    buildStamp,
    VitePWA({
      // NOT "autoUpdate". That combination — autoUpdate plus
      // registerSW({immediate:true}) — makes a new deploy call skipWaiting and
      // reload the open page the moment it is noticed. Mid-set, that throws
      // away whatever is staged in the steppers and any half-typed set note,
      // and it does it at the one moment the user is least able to deal with
      // it. "prompt" leaves the new worker WAITING instead, and main.tsx
      // decides when to let it in. Same runtime rule as the additive-only
      // IndexedDB versioning: an update must never cost the user work.
      registerType: "prompt",
      includeAssets: ["icons/icon-192.png", "icons/icon-512.png"],
      manifest: {
        name: "Strength Log",
        short_name: "Strength",
        description: "Offline-first strength training log",
        display: "standalone",
        start_url: base,
        scope: base,
        // keep in sync with --paper in src/styles.css and the theme-color
        // meta in index.html
        background_color: "#f7f6fa",
        theme_color: "#f7f6fa",
        icons: [
          {
            src: "icons/icon-192.png",
            sizes: "192x192",
            type: "image/png",
            purpose: "any",
          },
          {
            src: "icons/icon-512.png",
            sizes: "512x512",
            type: "image/png",
            purpose: "any",
          },
          {
            src: "icons/icon-512.png",
            sizes: "512x512",
            type: "image/png",
            purpose: "maskable",
          },
        ],
      },
      // The worker is SOURCE (src/sw.ts), not generated. Until 6f it was
      // generateSW from the `workbox` block that used to sit here; a push
      // handler cannot be expressed in that block, so the worker moved to a
      // file that reproduces the generated one exactly and adds two listeners.
      // The precache manifest is still built here and injected into it. The
      // navigation fallback and the absence of runtime caching are now
      // statements in sw.ts rather than options — read the comment there.
      strategies: "injectManifest",
      srcDir: "src",
      filename: "sw.ts",
      injectManifest: {
        // woff2 covers the self-hosted Chivo faces in public/fonts, so a cold
        // offline launch still paints in the real typeface.
        globPatterns: ["**/*.{js,css,html,svg,png,woff2}"],
        // ...except the two -latin-ext faces (34.7 kB, 12.6% of first load).
        // Their @font-face unicode-range starts at U+0100; the -latin files
        // cover U+0000-00FF, which is every glyph this app renders: English
        // UI text, exercise names from free-exercise-db (ASCII), numbers.
        // They are still BUILT and SERVED, just fetched on demand rather than
        // downloaded by every install.
        //
        // Accepted tradeoff: a lifter who is fully offline AND has typed a
        // Central-European glyph (a coach note, a custom exercise name) sees
        // the system fallback face for those glyphs only. The surrounding
        // text stays Chivo, because the browser resolves @font-face per
        // character range. Online, the glyph triggers a normal font fetch.
        globIgnores: ["**/*-latin-ext.woff2"],
      },
    }),
  ],
  test: {
    environment: "node",
    include: ["src/**/*.test.ts", "src/**/*.test.tsx"],
    // Storage shim for Node 25+, whose built-in localStorage shadows jsdom's,
    // and the suite's RTL wait bound (src/test-wait.ts).
    setupFiles: ["src/test-setup.ts"],
    // #148, #174: every test and hook may take 60 s, not 5 and 10 s. Under
    // background QoS beside a CPU-heavy job, tests that normally finish in
    // well under 2 s took over 30, and failed on the clock with every value
    // right. A bound here only catches a hang. Waits have their own bound in
    // src/test-wait.ts; a test that asserts on a real timer needs fake timers,
    // not a bigger bound.
    testTimeout: 60_000,
    hookTimeout: 60_000,
  },
});
