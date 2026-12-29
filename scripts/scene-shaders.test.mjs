// The 3D view's shaders are written once (native/shaders/scene.wgsl) and the
// Metal the app ships is generated from it. Nothing here can compile Metal, so
// this holds what can be held: the Metal is of this source, every function the
// app asks for is in it, and Swift fills the uniforms in the shader's order.

import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(`../native/${path}`, import.meta.url), "utf8");
const source = read("shaders/scene.wgsl");
const metal = read("App/Shaders/scene.metal");

test("the Metal is of this source: run native/scripts/shaders.sh after a change", () => {
  const hash = createHash("sha256").update(source).digest("hex");
  assert.equal(/source sha256 ([0-9a-f]{64})/.exec(metal)?.[1], hash);
});

test("every function the app asks for is in both", () => {
  const app = read("App/Sources/SceneRenderer.swift");
  const asked = new Set([...app.matchAll(/"(\w+_[vf])"/g)].map((m) => m[1]));
  assert.ok(asked.size > 20);
  for (const name of asked) {
    assert.match(source, new RegExp(`@(vertex|fragment)\\s+fn ${name}\\(`), name);
    assert.match(metal, new RegExp(`(vertex|fragment) .*\\b${name}\\(`), name);
  }
});

test("Swift fills the uniforms in the order the shader reads them", () => {
  const block = /struct Frame \{([\s\S]*?)\n\}/.exec(source)[1];
  const wanted = [...block.matchAll(/^\s*(\w+): (\w+)(?:<vec4f, (\d+)>)?/gm)].flatMap(([, name, type, many]) => type === "array" ? Array.from({ length: Number(many) }, (_, i) => name + i) : Array(type === "mat4x4f" ? 4 : 1).fill(name));
  const swift = read("StrengthUI/Sources/StrengthPresentation/Terrain/SceneFrame.swift");
  const fields = swift.slice(swift.indexOf("func fields("), swift.indexOf("func numbers("));
  const many = { back: 8, names: 32, plants: 8, shapes: 4, inks: 5 };
  const filled = [...fields.matchAll(/\("(\w+)(\\\(\$0\))?", /g)].flatMap(([, name, each]) => (each ? Array.from({ length: many[name] }, (_, i) => name + i) : [name]));
  // The four columns of the camera are written as a list.
  const order = ["clip", "clip", "clip", "clip", ...filled.filter((n) => n !== "clip")];
  assert.deepEqual(order, wanted);
});
