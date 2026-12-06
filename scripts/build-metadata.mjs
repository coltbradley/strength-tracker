import { readFile } from "node:fs/promises";

// Actions supplies the exact checkout SHA for both push and workflow_dispatch.
// The clock is sampled here, immediately before building, not from repo metadata.
const sha = process.env.GITHUB_SHA;
if (!/^[0-9a-f]{40}$/i.test(sha ?? "")) {
  throw new Error("GITHUB_SHA must name the full source commit");
}
const { version } = JSON.parse(await readFile(new URL("../pwa/package.json", import.meta.url), "utf8"));
if (typeof version !== "string" || /[\r\n]/.test(version)) throw new Error("Invalid package version");
console.log(`version=${version}`);
console.log(`sha=${sha}`);
console.log(`built_at=${new Date().toISOString()}`);
