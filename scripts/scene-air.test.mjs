// Clouds and fog in the 3D view stay behind the run: they never lie between the
// camera and the ground the run covers, from low, from high, close by, or along
// a film's way. Measured on what the real shader (native/shaders/scene.wgsl)
// draws in Chromium, in the air of every kind of land.
//
// Skips where there is no Chromium with WebGPU, as scene-contrast.test.mjs does.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { createRequire } from "node:module";
import test from "node:test";

const read = (path) => readFileSync(new URL(`../native/shaders/${path}`, import.meta.url), "utf8");
const source = read("scene.wgsl"), looks = JSON.parse(read("looks.json"));

async function browser() {
  const require = createRequire(new URL("../pwa/package.json", import.meta.url));
  for (const name of ["@playwright/test", "playwright"]) {
    try {
      return await require(name).chromium.launch({ args: ["--enable-unsafe-webgpu", "--use-webgpu-adapter=swiftshader", "--enable-features=Vulkan", "--ignore-gpu-blocklist"] });
    } catch { /* The next one, or none. */ }
  }
  return null;
}

const sub = (a, b) => a.map((v, i) => v - b[i]), times = (a, k) => a.map((v) => v * k), long = (a) => Math.hypot(...a), unit = (a) => times(a, 1 / long(a));
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];

/** The camera's part of `Frame`, as SceneView gives it. */
function camera(eye, target, [w, h]) {
  const half = Math.tan(Math.PI / 9), ahead = unit(sub(target, eye)), right = unit(cross(ahead, [0, 1, 0])), up = cross(right, ahead);
  return { eye: [...eye, 5], look: [...target, long(sub(target, eye))], right: [...times(right, half * w / h), 0], up: [...times(up, half), 0], ahead: [...ahead, 0] };
}

const turned = (target, turn, tilt, far) => [target[0] + Math.sin(turn) * Math.cos(tilt) * far, target[1] + Math.sin(tilt) * far, target[2] + Math.cos(turn) * Math.cos(tilt) * far];

/** Runs in the page: how much of the ground's light comes through the air at each pixel. */
async function draw({ source, order, frames, size: [w, h] }) {
  const adapter = await navigator.gpu?.requestAdapter();
  if (!adapter) return null;
  const d = await adapter.requestDevice(), T = GPUTextureUsage, B = GPUBufferUsage, wrong = [];
  d.addEventListener("uncapturederror", (e) => wrong.push(e.error.message));
  const module = d.createShaderModule({ code: source });
  /** A positive number in two bytes. */
  const two = (v) => { const e = Math.floor(Math.log2(v || 1)); return v < 2 ** -14 ? Math.round(v * 2 ** 24) : (e + 15) * 1024 + Math.floor((v / 2 ** e - 1) * 1024); };
  const texture = (size, format, bytes, row, dimension = "2d") => {
    const t = d.createTexture({ size, format, dimension, usage: T.TEXTURE_BINDING | T.COPY_DST | T.COPY_SRC | (dimension === "2d" ? T.RENDER_ATTACHMENT : 0) });
    if (bytes) d.queue.writeTexture({ texture: t }, bytes, { bytesPerRow: row, rowsPerImage: size[1] }, size);
    return t;
  };
  // Grain as uneven as the app's, so that there are clouds to be seen.
  const side = 16, voxel = (x, y, z) => 128 + 100 * Math.sin((x + 1) * Math.PI / 4) * Math.cos(y * Math.PI / 8) * Math.sin(z * Math.PI / 4 + 1);
  const grain = new Uint8Array(side ** 3 * 2).map((_, i) => { const k = i >> 1; return voxel(k % side, (k / side | 0) % side, k / side ** 2 | 0); });
  const noise = texture([side, side, side], "rg8unorm", grain, side * 2, "3d"), shade = texture([2, 2], "rgba16float", new Uint16Array(Array(4).fill([0xc000, 0, 0, 0]).flat()), 16);
  const made = d.createRenderPipeline({ layout: "auto", vertex: { module, entryPoint: "whole_v" }, fragment: { module, entryPoint: "air_f", targets: [{ format: "rgba16float" }] } });
  const held = d.createSampler({ magFilter: "linear", minFilter: "linear" }), tiled = d.createSampler({ magFilter: "linear", minFilter: "linear", addressModeU: "repeat", addressModeV: "repeat", addressModeW: "repeat" });
  const uniforms = d.createBuffer({ size: order.length * 16, usage: B.UNIFORM | B.COPY_DST }), air = texture([w, h], "rgba16float"), out = [];
  for (const { numbers, near } of frames) {
    d.queue.writeBuffer(uniforms, 0, new Float32Array(numbers));
    const hits = texture([w, h], "r16float", new Uint16Array(near.map(two)), w * 2), q = d.createCommandEncoder();
    const r = q.beginRenderPass({ colorAttachments: [{ view: air.createView(), loadOp: "clear", storeOp: "store" }] });
    r.setPipeline(made);
    r.setBindGroup(0, d.createBindGroup({ layout: made.getBindGroupLayout(0), entries: [[0, { buffer: uniforms }], [1, shade.createView()], [2, noise.createView()], [8, hits.createView()], [12, held], [13, tiled]].map(([binding, resource]) => ({ binding, resource })) }));
    r.draw(3);
    r.end();
    const row = (w * 8 + 255) & ~255, back = d.createBuffer({ size: row * h, usage: B.COPY_DST | B.MAP_READ });
    q.copyTextureToBuffer({ texture: air }, { buffer: back, bytesPerRow: row }, [w, h]);
    d.queue.submit([q.finish()]);
    await back.mapAsync(GPUMapMode.READ);
    const px = new Uint16Array(back.getMappedRange()), half = (v) => (v >> 10 & 31 ? (1 + (v & 1023) / 1024) * 2 ** ((v >> 10 & 31) - 15) : (v & 1023) / 2 ** 24);
    out.push(Array.from({ length: w * h }, (_, i) => half(px[(i / w | 0) * row / 2 + i % w * 4 + 3])));
    back.destroy();
  }
  return { out, wrong };
}

test("clouds and fog never lie over the ground of the run, along a whole film and under a finger", async (t) => {
  const b = await browser();
  if (!b) return t.skip("no Chromium here");
  const server = createServer((_, r) => r.setHeader("content-type", "text/html").end("<p>")).listen(0, "127.0.0.1");
  try {
    await new Promise((done) => server.once("listening", done));
    const page = await b.newPage();
    await page.goto(`http://127.0.0.1:${server.address().port}`);
    const size = [64, 112], route = [0.4, -0.3, 3.6], views = [];
    const spot = (k) => { const a = k * 2 * Math.PI, far = route[2] * (0.75 + 0.25 * Math.sin(3 * a)); return [route[0] + Math.cos(a) * far, 0, route[1] + Math.sin(a) * far]; };
    // A film: from the whole run down to its line, along all of it, and out again.
    for (let i = 0; i <= 24; i++) {
      const k = i / 24, close = Math.sin(k * Math.PI) ** 0.5, whole = [route[0], 0, route[1]], at = spot(k), target = whole.map((v, j) => v + (at[j] - v) * close);
      views.push([`film ${i}`, turned(target, 0.4 + k * 1.8, 0.75 - 0.25 * close, 13 - 8 * close), target]);
    }
    // A finger: as low as it goes and from right above, from every side, far off and zoomed in.
    for (const tilt of [0.21, 0.5, 1.5]) for (const far of [2, 6, 14]) for (const turn of [0, 1.6, 3.1, 4.7]) {
      const target = far < 10 ? spot(turn / 6) : [route[0], 0, route[1]];
      views.push([`tilt ${tilt}, ${far} away, turned ${turn}`, turned(target, turn, tilt, far), target]);
    }
    for (const look of Object.keys(looks.looks).filter((n) => n.endsWith("golden"))) {
      const seen = [], frames = views.map(([, eye, target]) => {
        const own = { ...looks.shared, ...looks.looks[look], ...camera(eye, target, size), route: [...route, 0], steps: [16, 20, 2, 2] };
        const near = [], on = [];
        for (let y = 0; y < size[1]; y++) for (let x = 0; x < size[0]; x++) {
          const u = (x + 0.5) / size[0] * 2 - 1, v = 1 - (y + 0.5) / size[1] * 2, d = unit(own.ahead.slice(0, 3).map((a, i) => a + own.right[i] * u + own.up[i] * v));
          // Level ground as far as the block goes.
          const far = d[1] < 0 ? -eye[1] / d[1] : Infinity, p = eye.map((e, i) => e + d[i] * far), isHit = far < 1e3 && Math.abs(p[0]) < own.ground[0] && Math.abs(p[2]) < own.ground[1];
          near.push(isHit ? 1 / far : 0);
          on.push(isHit ? Math.hypot(p[0] - route[0], p[2] - route[1]) < route[2] ? "run" : "ground" : "sky");
        }
        seen.push(on);
        return { numbers: looks.order.flatMap((n) => own[n]), near };
      });
      const found = await page.evaluate(draw, { source, order: looks.order, frames, size });
      if (!found) return t.skip("no WebGPU here");
      assert.deepEqual(found.wrong, []);
      let least = 1, most = 1;
      found.out.forEach((through, i) => through.forEach((v, k) => {
        if (seen[i][k] === "run") { assert.ok(v > 0.86, `${look}, ${views[i][0]}: only ${v.toFixed(2)} of the run's ground comes through`); least = Math.min(least, v); }
        if (seen[i][k] === "sky") most = Math.min(most, v);
      }));
      assert.ok(most < 0.6, `${look}: there is no cloud or fog at all`);
      t.diagnostic(`${look}: at least ${least.toFixed(2)} of the light from the run's ground comes through; ${most.toFixed(2)} in the thickest air behind it`);
    }
  } finally {
    server.close();
    await b.close();
  }
});
