import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { EventEmitter } from "node:events";
import { test } from "node:test";

import { readKeychainSecret, supervise } from "./strength-tunnel-supervisor.mjs";

test("reads and trims a Keychain secret without logging it", async () => {
  const logs = [];
  const token = await readKeychainSecret({
    service: "Strength Tracker MCP",
    account: "colt",
    logger: (line) => logs.push(line),
    execFile: async () => ({ stdout: "stl_secret\n" }),
  });

  assert.equal(token, "stl_secret");
  assert.equal(logs.join("\n").includes("stl_secret"), false);
});

test("starts the relay before the tunnel and stops both when one exits", async () => {
  const events = [];
  const children = [];
  const controller = new AbortController();
  const spawnImpl = (command) => {
    const role = command === "relay" ? "relay" : "tunnel";
    const child = new EventEmitter();
    child.exitCode = null;
    child.kill = () => {
      events.push(`${role}:stop`);
      child.exitCode = 0;
      child.emit("exit", 0, "SIGTERM");
      return true;
    };
    events.push(`${role}:start`);
    children.push({ role, child });
    return child;
  };

  const running = supervise({
    spawnImpl,
    relayCommand: ["relay"],
    tunnelCommand: ["tunnel"],
    relayEnv: {},
    tunnelEnv: {},
    waitForRelay: async () => events.push("relay:ready"),
    delay: async () => controller.abort(),
    logger: () => {},
    signal: controller.signal,
  });

  await new Promise((resolve) => setImmediate(resolve));
  children.find(({ role }) => role === "tunnel").child.emit("exit", 1, null);
  await running;

  assert.deepEqual(events.slice(0, 3), ["relay:start", "relay:ready", "tunnel:start"]);
  assert.deepEqual(events.filter((event) => event.endsWith(":stop")), ["tunnel:stop", "relay:stop"]);
});

test("BE-013: drains large child stderr, restarts, and cleans up without logging it", async () => {
  const controller = new AbortController();
  const children = [];
  const logs = [];
  const stderrMarker = "SECRET_STRESS_FIXTURE_MARKER";
  const relayFixture = `process.stderr.write(${JSON.stringify(stderrMarker)} + "\\n" + "x".repeat(256 * 1024), () => process.exit(7))`;
  const tunnelFixture = "setInterval(() => {}, 1000)";
  const watchdog = setTimeout(() => controller.abort(), 3_000);

  const running = supervise({
    spawnImpl: (command, args, options) => {
      const child = spawn(command, args, options);
      children.push(child);
      return child;
    },
    relayCommand: [process.execPath, "-e", relayFixture],
    tunnelCommand: [process.execPath, "-e", tunnelFixture],
    relayEnv: process.env,
    tunnelEnv: process.env,
    waitForRelay: async () => {},
    delay: async () => {
      if (children.length >= 4) controller.abort();
    },
    logger: (event) => logs.push(event),
    signal: controller.signal,
  });

  try {
    await running;
  } finally {
    clearTimeout(watchdog);
    for (const child of children) {
      if (child.exitCode === null && !child.killed) child.kill("SIGTERM");
    }
    await Promise.all(children.map((child) => new Promise((resolve) => {
      if (child.exitCode !== null || child.signalCode !== null) resolve();
      else child.once("close", resolve);
    })));
  }

  assert.ok(children.length >= 4, `expected restart after child exit, got ${children.length} children`);
  assert.ok(children.every((child) => child.exitCode !== null || child.signalCode !== null), "all child processes should exit after cleanup");
  assert.equal(JSON.stringify(logs).includes(stderrMarker), false, "child stderr must not reach logs");
});
