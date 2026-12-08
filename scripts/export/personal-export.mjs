#!/usr/bin/env node
// Everything of one lifter's, in an open format, read as that lifter (ST-189).
//
//   export STRENGTH_SUPABASE_URL=https://<project-ref>.supabase.co
//   export STRENGTH_SUPABASE_ANON_KEY=<the public anon / publishable key>
//
//   node scripts/export/personal-export.mjs --email you@example.com --out ./my-export
//       sends a sign-in code to that address, asks for it, exports, signs out
//   STRENGTH_ACCESS_TOKEN=<a lifter's access token> node scripts/export/personal-export.mjs --out ./my-export
//       uses a token you already hold (it is never printed or written)
//
//   --zip        also write <out>.zip next to the folder
//   --no-files   skip the raw activity files (tables only)
//   --url, --anon-key   instead of the two variables above
//
// Output: <out>/manifest.json, <out>/tables/<table>.json (one JSON array per
// table), <out>/files/activity-files/<your id>/... and a README.txt. The folder
// is created owner-only (0700, files 0600): it is personal health data.
//
// The identity is the lifter's, never the service role: Postgres RLS and the
// Storage policy decide what comes back, and both the CLI and the server
// (export_catalogue) refuse any other kind of token.
import { chmodSync } from "node:fs";
import { createInterface } from "node:readline/promises";
import { spawnSync } from "node:child_process";
import { basename, dirname, resolve } from "node:path";
import { ExportError, projectUrl, runExport, requestCode, verifyCode, signOut } from "./lib.mjs";

function parseArgs(argv) {
  const a = { files: true, zip: false };
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    const v = () => {
      if (i + 1 >= argv.length) throw new ExportError(`${k} needs a value`);
      return argv[++i];
    };
    if (k === "--out") a.out = v();
    else if (k === "--email") a.email = v();
    else if (k === "--url") a.url = v();
    else if (k === "--anon-key") a.anonKey = v();
    else if (k === "--zip") a.zip = true;
    else if (k === "--no-files") a.files = false;
    else if (k === "--help" || k === "-h") a.help = true;
    else throw new ExportError(`unknown argument ${k}`);
  }
  return a;
}

async function ask(question) {
  if (!process.stdin.isTTY) throw new ExportError("--email needs a terminal to type the code into");
  const rl = createInterface({ input: process.stdin, output: process.stderr });
  try {
    return (await rl.question(question)).trim();
  } finally {
    rl.close();
  }
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.help || !args.out) {
    console.error("usage: personal-export.mjs --out <new folder> [--email <address>] [--zip] [--no-files]");
    process.exit(args.help ? 0 : 2);
  }
  const base = projectUrl(args.url ?? process.env.STRENGTH_SUPABASE_URL);
  const anonKey = args.anonKey ?? process.env.STRENGTH_SUPABASE_ANON_KEY;
  let token = process.env.STRENGTH_ACCESS_TOKEN;
  let opened = false;
  if (args.email) {
    await requestCode({ base, anonKey, email: args.email });
    const code = await ask(`Sign-in code sent to ${args.email}. Code: `);
    token = await verifyCode({ base, anonKey, email: args.email, code });
    opened = true;
  }
  const out = resolve(args.out);
  try {
    console.error(`exporting to ${out}`);
    const m = await runExport({ base, anonKey, token, out, files: args.files, log: (s) => console.error(s) });
    const rows = m.tables.reduce((n, t) => n + t.rows, 0);
    console.error(`done: ${m.tables.length} tables, ${rows} rows, ${m.files.length} files`);
    if (m.missing_files.length) console.error(`warning: ${m.missing_files.length} activity file(s) named by an activity were not in storage`);
    if (args.zip) {
      const r = spawnSync("zip", ["-r", "-q", `${basename(out)}.zip`, basename(out)], { cwd: dirname(out), stdio: "inherit" });
      if (r.status !== 0) throw new ExportError("zip failed (is the zip command installed?)");
      chmodSync(`${out}.zip`, 0o600); // as private as the folder
      console.error(`wrote ${out}.zip`);
    }
  } finally {
    if (opened) await signOut({ base, anonKey, token }).catch((e) => console.error(`warning: sign-out failed: ${e.message}`));
  }
}

main().catch((e) => {
  console.error(e instanceof ExportError ? `personal-export: ${e.message}` : e);
  process.exit(1);
});
