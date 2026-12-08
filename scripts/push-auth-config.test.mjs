// node --test scripts/push-auth-config.test.mjs
//
// scripts/push-auth-config.sh is the one path from this repo that writes the
// hosted auth config, and the app is invite-only (#93). Each test runs the REAL
// script in a scratch copy of the repo layout, with a stub `supabase` first on a
// PATH that holds no real CLI, and checks whether the stub was asked to
// `config push`. Nothing here reaches a network or a project.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const REAL = readFileSync(join(root, "supabase/config.toml"), "utf8");
const PIN = "\nenable_signup = false\n";

// Answers --version; records any other call instead of running it.
const STUB = `#!/bin/sh
if [ "$1" = "--version" ]; then
  [ -n "$STUB_VERSION" ] && echo "$STUB_VERSION"
  exit 0
fi
echo "$*" >> "$STUB_LOG"
`;

function push(config, { version = "3.5.0", files = {} } = {}) {
  const dir = mkdtempSync(join(tmpdir(), "push-auth-config-"));
  try {
    for (const d of ["scripts", "supabase", "bin"]) mkdirSync(join(dir, d));
    copyFileSync(join(root, "scripts/push-auth-config.sh"), join(dir, "scripts/push-auth-config.sh"));
    writeFileSync(join(dir, "supabase/config.toml"), config);
    writeFileSync(join(dir, ".env.local"), "SMTP_USER=inbox@example.invalid\nSMTP_PASS=placeholder-not-a-key\n");
    for (const [p, text] of Object.entries(files)) writeFileSync(join(dir, p), text);
    writeFileSync(join(dir, "bin/supabase"), STUB);
    chmodSync(join(dir, "bin/supabase"), 0o755);
    const log = join(dir, "stub.log");
    const r = spawnSync("bash", [join(dir, "scripts/push-auth-config.sh")], {
      env: { PATH: `${join(dir, "bin")}:/usr/bin:/bin`, HOME: dir, STUB_LOG: log, STUB_VERSION: version },
      encoding: "utf8",
    });
    return { code: r.status, stderr: r.stderr, pushed: existsSync(log) ? readFileSync(log, "utf8").trim() : null };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

/** The repo's config with its pin line replaced. */
function withPin(replacement) {
  assert.ok(REAL.includes(PIN), "supabase/config.toml no longer has the [auth] enable_signup = false line");
  return REAL.replace(PIN, `\n${replacement}`);
}

function refused(r, pattern) {
  assert.equal(r.code, 1, r.stderr);
  assert.equal(r.pushed, null, "the stub CLI was asked to push");
  assert.match(r.stderr, pattern);
}

test("the repo's own config.toml passes and reaches `config push --yes`", () => {
  const r = push(REAL);
  assert.equal(r.code, 0, r.stderr);
  assert.equal(r.pushed, "config push --yes");
});

test("a pin that is missing, true, an env() value or repeated is refused", () => {
  refused(push(withPin("")), /enable_signup = false exactly once \(found 0\)/);
  refused(push(withPin("enable_signup = true\n")), /line \d+ sets enable_signup/);
  refused(push(withPin('enable_signup = "env(SIGNUP)"\n')), /line \d+ sets enable_signup/);
  refused(push(withPin("enable_signup = false\nenable_signup = false\n")), /exactly once \(found 2\)/);
});

test("enable_signup set anywhere but [auth] is refused, whatever its TOML form", () => {
  // A [remotes.*] override applies to the hosted project instead of the base value.
  refused(push(`${REAL}\n[remotes.prod]\nproject_id = "abcdefghijklmnopqrst"\n\n[remotes.prod.auth]\nenable_signup = true\n`), /line \d+ sets enable_signup/);
  // A dotted or inline key outside the [auth] header, even one that says false.
  refused(push('project_id = "x"\nauth.enable_signup = false\n'), /line 2 sets enable_signup/);
  refused(push('project_id = "x"\nauth = { enable_signup = false }\n'), /line 2 sets enable_signup/);
  // [auth.email] enable_signup is the Email provider's deprecated name, not sign-up.
  refused(push(`${REAL}\n[auth.email]\nenable_signup = false\n`), /line \d+ sets enable_signup/);
});

test("commented-out lines and a quoted [auth] header are read as TOML reads them", () => {
  const r = push(`# enable_signup = true\n${withPin('# enable_signup = true\n  enable_signup=false  # pinned\n')}`.replace("[auth]\n", '[ "auth" ]\n'));
  assert.equal(r.code, 0, r.stderr);
  assert.equal(r.pushed, "config push --yes");
});

test("anonymous sign-ins and a disabled Email provider are refused", () => {
  refused(push(withPin("enable_signup = false\nenable_anonymous_sign_ins = true\n")), /anonymous sign-ins/);
  refused(push(`${REAL}\n[auth.email]\nenabled = false\n`), /Email provider off/);
  refused(push(`${REAL}\n[remotes.prod.auth.email]\nenabled = false\n`), /Email provider off/);
  const on = push(`${REAL}\n[auth.email]\nenabled = true\n`);
  assert.equal(on.code, 0, on.stderr);
});

test("a config.json or config.jsonc beside config.toml is refused", () => {
  refused(push(REAL, { files: { "supabase/config.jsonc": "{}\n" } }), /config\.jsonc exists/);
  refused(push(REAL, { files: { "supabase/config.json": "{}\n" } }), /config\.json exists/);
});

test("a Supabase CLI older than 3, or none, is refused", () => {
  refused(push(REAL, { version: "2.122.1" }), /CLI 3 or later required \(found '2\.122\.1'\)/);
  refused(push(REAL, { version: "" }), /found 'none'/);
  assert.equal(push(REAL, { version: "3.4.0" }).pushed, "config push --yes");
  assert.equal(push(REAL, { version: "v10.0.0" }).pushed, "config push --yes");
});
