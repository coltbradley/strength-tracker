// Build stamp, one source for everyone who quotes a version: the About row in
// Settings, the CSV export header, and the bug report. Vite inlines
// import.meta.env at build time and exposes any VITE_-prefixed variable from
// the build environment, so CI sets these (see .github/workflows/deploy.yml).
// Unset — a local `npm run dev` — they degrade to the package version and
// nulls rather than lying about a commit.
const ENV = import.meta.env as unknown as Record<string, string | undefined>;

// Package version and deployed release identity are separate facts. The SHA
// identifies this release even when the package version hasn't been bumped.
export const PACKAGE_VERSION = ENV.VITE_APP_VERSION ?? "0.1.0";
export const APP_VERSION = PACKAGE_VERSION;
export const BUILD_SHA = ENV.VITE_BUILD_SHA ?? null;
export const BUILD_TIME = ENV.VITE_BUILD_TIME ?? null;

/**
 * What every request says about this build, appended by supabase-js to the
 * X-Client-Info header it already sends (so no new CORS header). The database
 * reads it to count direct table writes by build, and to refuse one from a
 * build older than a set minimum (20261224020000, ST-118).
 */
export function clientInfo(): Record<string, string> {
  return {
    app: "pwa",
    build: `${APP_VERSION}${BUILD_SHA ? `+${BUILD_SHA.slice(0, 7)}` : ""}`,
    ...(BUILD_TIME ? { built: BUILD_TIME } : {}),
  };
}

/** One line naming exactly this build, for a human to paste back at us. */
export function buildStamp(): string {
  const sha = BUILD_SHA ? `+${BUILD_SHA.slice(0, 7)}` : "";
  const mode = import.meta.env.DEV ? " (dev)" : "";
  return `${APP_VERSION}${sha}${mode}`;
}
