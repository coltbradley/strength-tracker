// The run's line and the trails' names stay readable in the 3D view: at least
// 3 to 1 and 4.5 to 1 (WCAG 1.4.11 and 1.4.3) against every kind of ground, in
// every look, in sun and in shade. Measured on pixels that the real shader
// (native/shaders/scene.wgsl) draws in Chromium, with the numbers the app gives
// it (native/shaders/looks.json, held current by SceneLooksTests.swift).
//
// Skips where there is no Chromium with WebGPU: npm --prefix pwa ci &&
// (cd pwa && npx playwright install chromium).

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { createRequire } from "node:module";
import test from "node:test";

const read = (path) => readFileSync(new URL(`../native/shaders/${path}`, import.meta.url), "utf8");
const source = read("scene.wgsl"), looks = JSON.parse(read("looks.json"));

/** What the block is covered with, west to east: the values of the shader's
 *  `coverT`, `moreT` and `tintT`. The tints are gypsum, red rock and lava as measured from space. */
const GROUNDS = {
  open: [[0, 0, 0, 0], [0, 0]], woods: [[255, 0, 0, 0], [0, 0]], rock: [[0, 255, 0, 0], [0, 0]], water: [[0, 0, 255, 0], [0, 0]], snow: [[0, 0, 0, 255], [0, 0]],
  scrub: [[0, 0, 0, 0], [0, 255]], sand: [[0, 0, 0, 0], [255, 0]], gypsum: [[0, 0, 0, 0], [255, 0], [214, 208, 194, 255]], "red rock": [[0, 255, 0, 0], [0, 0], [142, 115, 97, 255]],
  "red ground": [[0, 0, 0, 0], [0, 0], [142, 115, 97, 255]], lava: [[0, 255, 0, 0], [0, 0], [56, 53, 51, 255]],
};
// In a town: the ground between its houses, its lawns, and what the line may be seen over or run on.
const TOWN = { open: [[0, 0, 0, 0], [0, 0]], town: [[0, 0, 0, 0], [0, 0, 255, 0]], lawn: [[0, 0, 0, 0], [0, 0, 0, 255]],
  "light roofs": [[0, 0, 0, 0], [0, 0, 255, 0]], "dark roofs": [[0, 0, 0, 0], [0, 0, 255, 0]], bridge: [[0, 0, 255, 0], [0, 0]] };
/** A flat top under the line there: a roof's shade, or the road of a bridge. */
const TOPS = { "light roofs": 0, "dark roofs": 7, bridge: "road" };
/** Where it lies: in the sun or not, how open the ground is (`openT`, 191 where it is level) and how
 *  much light gets past what stands there (`feetT`). The last two are the brightest and the darkest there are. */
const PLACES = { sun: [true, 191, 255], shade: [false, 191, 255], "a crest in the sun": [true, 255, 255], "a gully under trees": [false, 0, 0] };
for (const ground of [...Object.values(GROUNDS), ...Object.values(TOWN)]) ground[1] = [...ground[1], 0, 0].slice(0, 4);

async function browser() {
  const require = createRequire(new URL("../pwa/package.json", import.meta.url));
  for (const name of ["@playwright/test", "playwright"]) {
    try {
      return await require(name).chromium.launch({ args: ["--enable-unsafe-webgpu", "--use-webgpu-adapter=swiftshader", "--enable-features=Vulkan", "--ignore-gpu-blocklist"] });
    } catch { /* The next one, or none. */ }
  }
  return null;
}

/** Runs in the page: one picture of a flat block for each look, and how the line and the name stand out in it. */
async function measure({ source, looks, grounds, tops, places }) {
  const adapter = await navigator.gpu?.requestAdapter();
  if (!adapter) return null;
  const d = await adapter.requestDevice(), T = GPUTextureUsage, B = GPUBufferUsage, wrong = [];
  d.addEventListener("uncapturederror", (e) => wrong.push(e.error.message));
  const module = d.createShaderModule({ code: source });
  const texture = (w, h, format, bytes, { depth, samples = 1 } = {}) => {
    const t = d.createTexture({ size: [w, h, depth ?? 1], format, dimension: depth ? "3d" : "2d", sampleCount: samples, usage: (samples > 1 ? 0 : T.TEXTURE_BINDING | T.COPY_DST | T.COPY_SRC) | (depth ? 0 : T.RENDER_ATTACHMENT) });
    if (bytes) d.queue.writeTexture({ texture: t }, bytes, { bytesPerRow: bytes.byteLength / h / (depth ?? 1), rowsPerImage: h }, [w, h, depth ?? 1]);
    return t;
  };
  const buffer = (values, usage) => {
    const b = d.createBuffer({ size: values.byteLength, usage: usage | B.COPY_DST });
    d.queue.writeBuffer(b, 0, values);
    return b;
  };
  const uniforms = d.createBuffer({ size: looks.order.length * 16, usage: B.UNIFORM | B.COPY_DST });
  // A run keeps clear of the block's rim, where fog comes in: nothing is measured there.
  const rim = 2, all = Object.values(grounds), kinds = [...Array(rim).fill(all[0]), ...all, ...Array(rim).fill(all[0])], strip = 64;
  const picture = (part, format, none) => texture(kinds.length * strip, 1, format, new Uint8Array(kinds.flatMap((k) => Array(strip).fill(k[part] ?? none)).flat()));
  const cover = picture(0, "rgba8unorm"), more = picture(1, "rgba8unorm"), tint = picture(2, "rgba8unorm", [0, 0, 0, 0]);
  const byte = (v) => texture(1, 1, "r8unorm", new Uint8Array([v]));
  const side = 16, grain = new Uint8Array(side ** 3 * 2).map((_, i) => 90 + ((i * 7919) % 76));
  const noise = texture(side, side, "rg8unorm", grain, { depth: side });
  // Letters: the left half is a letter's fill, all of it its edge.
  const words = texture(2, 1, "rg8unorm", new Uint8Array([0, 255, 255, 255]));
  const held = d.createSampler({ magFilter: "linear", minFilter: "linear" });
  const tiled = d.createSampler({ magFilter: "linear", minFilter: "linear", addressModeU: "repeat", addressModeV: "repeat", addressModeW: "repeat" });

  // Which slots a function reads, for its bind group.
  const slots = Object.fromEntries([...source.matchAll(/@binding\((\d+)\) var(?:<uniform>)? (\w+):/g)].map((m) => [m[2], +m[1]]));
  const bodies = Object.fromEntries(source.split(/\n(?=(?:@vertex |@fragment )?fn )/).map((s) => [/fn (\w+)/.exec(s)?.[1], s.replace(/\/\/.*/g, "")]).filter(([n]) => n));
  const reads = (name, seen = new Set()) => {
    if (seen.has(name)) return new Set();
    seen.add(name);
    const own = new Set(Object.keys(slots).filter((s) => new RegExp(s === "f" ? "\\bf\\." : `\\b${s}\\b`).test(bodies[name])).map((s) => slots[s]));
    for (const other of Object.keys(bodies)) if (new RegExp(`\\b${other}\\(`).test(bodies[name].replace(/fn \w+\(/, "("))) for (const s of reads(other, seen)) own.add(s);
    return own;
  };
  const over = { color: { srcFactor: "src-alpha", dstFactor: "one-minus-src-alpha" }, alpha: { srcFactor: "one", dstFactor: "one-minus-src-alpha" } };
  const pipeline = (vertex, fragment, floats, formats, solid, blends = solid) => {
    let at = 0;
    const attributes = floats.map((n, shaderLocation) => ({ shaderLocation, offset: (at += n * 4) - n * 4, format: `float32x${n}` }));
    const made = d.createRenderPipeline({ layout: "auto", vertex: { module, entryPoint: vertex, buffers: at ? [{ arrayStride: at, attributes }] : [] },
      fragment: { module, entryPoint: fragment, targets: formats.map((format) => ({ format, blend: blends ? over : undefined })) },
      ...(solid ? { multisample: { count: 4 }, depthStencil: { format: "depth32float", depthWriteEnabled: solid === "writes", depthCompare: "less-equal" } } : {}) });
    return { made, slots: [...new Set([...reads(vertex), ...reads(fragment)])] };
  };
  const both = ["rgba16float", "rg16float"];
  const draws = {
    bake: pipeline("whole_v", "bake_f", [], ["rgba8unorm-srgb", "rg8unorm"]), cut: pipeline("whole_v", "bake_f", [], ["rgba8unorm-srgb", "rgba16float"]), ground: pipeline("ground_v", "ground_f", [3], both, "writes"),
    block: pipeline("block_v", "block_f", [4], both, "writes"), lift: pipeline("lift_v", "lift_f", [3, 3, 3], both, "writes"),
    letter: pipeline("letter_v", "letter_f", [4, 2], both, "reads"), edge: pipeline("line_edge_v", "line_edge_f", [4, 4, 4, 4], both, "reads"),
    line: pipeline("line_v", "line_f", [4, 4, 4, 4], both, "writes"), air: pipeline("whole_v", "air_f", [], ["rgba16float"]), soft: pipeline("whole_v", "soft_f", [], ["rgba16float"]),
    coat: pipeline("whole_v", "coat_f", [], ["rgba8unorm-srgb", "rgba8unorm"]), thin: pipeline("whole_v", "thin_f", [], ["rgba8unorm-srgb"]), daub: pipeline("daub_v", "daub_f", [], ["rgba8unorm-srgb"], "", true),
    wipe: pipeline("wipe_v", "wipe_f", [4, 4, 4, 4], both, "reads"), pull: pipeline("pull_v", "pull_f", [4, 4, 4, 4], both, "writes"), hut: pipeline("hut_v", "block_f", [4], both, "writes"),
    survey: pipeline("whole_v", "survey_f", [], ["rgba8unorm", "rgba8unorm"]), field: pipeline("whole_v", "field_f", [], ["rgba8unorm-srgb"]), dayGround: pipeline("ground_v", "day_ground_f", [3], both, "writes"),
    cottage: pipeline("block_v", "cottage_f", [4], both, "writes"), dayLift: pipeline("lift_v", "day_lift_f", [3, 3, 3], both, "writes"), ribbonEdge: pipeline("ribbon_edge_v", "line_edge_f", [4, 4, 4, 4], both, "reads"),
    ribbon: pipeline("ribbon_v", "ribbon_f", [4, 4, 4, 4], both, "writes"), dayPrint: pipeline("whole_v", "day_print_f", [], ["rgba8unorm-srgb"]),
    rays: pipeline("whole_v", "rays_f", [], ["rgba16float"]), last: pipeline("whole_v", "last_f", [], ["rgba8unorm-srgb"]), print: pipeline("whole_v", "print_f", [], ["rgba8unorm-srgb"]),
  };
  const field = (look, name) => looks.shared[name] ?? looks.looks[look][name];
  const any = Object.keys(looks.looks)[0], [X, Z] = field(any, "ground"), [W, H] = field(any, "size");
  const ground = buffer(new Float32Array([-X, 0, -Z, -X, 0, Z, X, 0, -Z, X, 0, -Z, -X, 0, Z, X, 0, Z]), B.VERTEX);
  // The run, straight across every ground, as SceneLine.band writes it.
  const lineZ = (i) => 0.05 + i * 0.35, nameZ = -0.4, around = 8, turned = (k) => (k * 2 * Math.PI) / around;
  const line = (c, i) => {
    const out = [], corner = (x, k) => out.push(x, 0, lineZ(i), 0, 0, 0, 1, 0, 0, 1, 0, turned(k), c[0], c[1], c[2], 1);
    for (let k = 0; k < around; k++) for (const [x, j] of [[-X, k], [X, k + 1], [-X, k + 1], [-X, k], [X, k], [X, k + 1]]) corner(x, j);
    return buffer(new Float32Array(out), B.VERTEX);
  };
  // Trails' names lie on the ground only.
  const top = (kind, each) => {
    const i = Object.keys(grounds).indexOf(kind) + rim, [x0, x1] = [i, i + 1].map((k) => (k / kinds.length * 2 - 1) * X), [z0, z1] = [lineZ(0) - 0.2, Z * 0.9];
    return buffer(new Float32Array([[x0, z0], [x0, z1], [x1, z0], [x1, z0], [x0, z1], [x1, z1]].flatMap(([x, z]) => [x, 0.002, z, ...each])), B.VERTEX);
  };
  // One bar as tall as a small name's strokes are wide, with its edge on both sides.
  const bar = 0.05, letters = [], quad = (z0, z1, u) => { for (const [x, z] of [[-X, z0], [-X, z1], [X, z0], [X, z0], [-X, z1], [X, z1]]) letters.push(x, z, u, 0.5, 0.002, 0); };
  quad(nameZ - bar * 2, nameZ + bar * 2, 0);
  quad(nameZ - bar, nameZ + bar, 1);
  const name = buffer(new Float32Array(letters), B.VERTEX);

  const half = [Math.ceil(W / 2), Math.ceil(H / 2)], long = 1024;
  const t = { many: texture(W, H, "rgba16float", null, { samples: 4 }), nearMany: texture(W, H, "rg16float", null, { samples: 4 }), depth: texture(W, H, "depth32float", null, { samples: 4 }), solid: texture(W, H, "rgba16float"), near: texture(W, H, "rg16float"),
    air: texture(...half, "rgba16float"), soft: texture(...half, "rgba16float"), rays: texture(...half, "rgba16float"), last: texture(W, H, "rgba8unorm-srgb"), colour: texture(long, long, "rgba8unorm-srgb"), light: texture(long, long, "rg8unorm"), cut: texture(long, long, "rgba16float"), under: texture(long, long, "rgba8unorm-srgb"), sorts: texture(long, long, "rgba8unorm"), what: texture(long, long, "rgba8unorm") };
  const linear = (v) => (v / 255 <= 0.04045 ? v / 255 / 12.92 : ((v / 255 + 0.055) / 1.055) ** 2.4);
  const contrast = (a, b) => (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
  const out = [];
  for (const look of Object.keys(looks.looks)) for (const place of Object.keys(places)) {
    d.queue.writeBuffer(uniforms, 0, new Float32Array(looks.order.flatMap((n) => field(look, n))));
    // Where the shadow ends, the height, and flat.
    const shade = texture(2, 2, "rgba16float", new Uint16Array(Array(4).fill([places[place][0] ? 0xc000 : 0x4400, 0, 0, 0]).flat()));
    const res = { 0: { buffer: uniforms }, 1: shade, 2: noise, 3: cover, 4: t.colour, 5: t.light, 6: words, 7: t.solid, 8: t.near, 9: t.soft, 10: t.rays, 11: more, 14: tint, 15: byte(places[place][1]), 16: byte(places[place][2]), 12: held, 13: tiled };
    const q = d.createCommandEncoder();
    const run = (r, p, more = {}) => {
      r.setPipeline(p.made);
      r.setBindGroup(0, d.createBindGroup({ layout: p.made.getBindGroupLayout(0), entries: p.slots.map((binding) => { const v = more[binding] ?? res[binding]; return { binding, resource: v instanceof GPUTexture ? v.createView() : v }; }) }));
    };
    const whole = (p, targets, more) => {
      const r = q.beginRenderPass({ colorAttachments: targets.map((x) => ({ view: x.createView(), loadOp: "clear", storeOp: "store" })) });
      run(r, p, more);
      r.draw(3);
      r.end();
    };
    // A painting's ground is strokes over a first coat (SceneBase).
    const isPaint = field(look, "style")[0] === 3, isSummer = field(look, "style")[0] === 5;
    const strokes = d.createBuffer({ size: looks.order.length * 16, usage: B.UNIFORM | B.COPY_DST });
    d.queue.writeBuffer(strokes, 0, new Float32Array(looks.order.flatMap((n) => (n === "size" ? [long, long, 96, 0] : field(look, n)))));
    if (isSummer) {
      whole(draws.survey, [t.what, t.sorts], { 0: { buffer: strokes } });
      whole(draws.field, [t.colour], { 0: { buffer: strokes }, 4: t.what, 5: t.sorts });
      res[5] = t.sorts;
    } else if (isPaint) {
      whole(draws.coat, [t.under, t.sorts]);
      const e = q.beginRenderPass({ colorAttachments: [{ view: t.colour.createView(), loadOp: "clear", storeOp: "store" }] });
      run(e, draws.thin, { 4: t.under });
      e.draw(3);
      run(e, draws.daub, { 0: { buffer: strokes }, 4: t.under, 5: t.sorts });
      e.draw(6, (Math.ceil(long / 38.4) + 2) ** 2 * 3);
      e.end();
      res[5] = t.sorts;
    } else if (field(look, "style")[0] === 4) {
      // Paper keeps the ground's height there, which bytes are too coarse for.
      whole(draws.cut, [t.colour, t.cut]);
      res[5] = t.cut;
    } else whole(draws.bake, [t.colour, t.light]);
    const r = q.beginRenderPass({ colorAttachments: [[t.many, t.solid], [t.nearMany, t.near]].map(([a, b]) => ({ view: a.createView(), resolveTarget: b.createView(), loadOp: "clear", storeOp: "discard" })),
      depthStencilAttachment: { view: t.depth.createView(), depthClearValue: 1, depthLoadOp: "clear", depthStoreOp: "discard" } });
    const lines = looks.lines[look].map(line);
    const flat = Object.entries(tops).filter(([kind]) => grounds[kind]).map(([kind, of]) =>
      of === "road" ? [isSummer ? draws.dayLift : draws.lift, top(kind, [0, 1, 0, ...field(look, "street").slice(0, 3)]), 6, 1] : [isPaint ? draws.hut : isSummer ? draws.cottage : draws.block, top(kind, [256 + 512 * of + 4096]), 6, 1]);
    for (const [p, corners, count, times] of [[isSummer ? draws.dayGround : draws.ground, ground, 6, 1], ...flat, [draws.letter, name, 12, 1], ...lines.flatMap((l) => isPaint ? [[draws.wipe, l, around * 6, 1], [draws.pull, l, around * 6, 1]] : [[isSummer ? draws.ribbonEdge : draws.edge, l, around * 6, 2], [isSummer ? draws.ribbon : draws.line, l, around * 6, 1]])]) {
      run(r, p);
      r.setVertexBuffer(0, corners);
      r.draw(count, times);
    }
    r.end();
    // A drawing and a model have no air (SceneRenderer).
    if (field(look, "style")[0] > 0) whole(isSummer ? draws.dayPrint : draws.print, [t.last]);
    else {
      whole(draws.air, [t.air]);
      whole(draws.soft, [t.soft], { 9: t.air });
      whole(draws.rays, [t.rays]);
      whole(draws.last, [t.last]);
    }
    const row = W * 4, back = d.createBuffer({ size: row * H, usage: B.COPY_DST | B.MAP_READ });
    q.copyTextureToBuffer({ texture: t.last }, { buffer: back, bytesPerRow: row }, [W, H]);
    d.queue.submit([q.finish()]);
    await back.mapAsync(GPUMapMode.READ);
    const px = new Uint8Array(back.getMappedRange());
    const clip = looks.order.filter((n) => n.startsWith("clip")).map((n) => field(look, n));
    const at = (x, z) => {
      const c = [0, 1, 2, 3].map((k) => clip[0][k] * x + clip[2][k] * z + clip[3][k]);
      return [Math.round((c[0] / c[3] / 2 + 0.5) * W), Math.round((0.5 - c[1] / c[3] / 2) * H)];
    };
    const bright = (x, y) => {
      // Across a few columns, so that the film's own grain does not count.
      let sum = 0;
      for (let i = -4; i <= 4; i++) { const p = (y * W + x + i) * 4; sum += 0.2126 * linear(px[p]) + 0.7152 * linear(px[p + 1]) + 0.0722 * linear(px[p + 2]); }
      return sum / 9;
    };
    Object.keys(grounds).forEach((kind, i) => {
      const x = ((i + rim + 0.5) / kinds.length * 2 - 1) * X;
      for (const [what, z] of [...looks.lines[look].map((_, i) => [i ? `colour ${i}` : "line", lineZ(i)]), ["name", nameZ]]) {
        const [cx, cy] = at(x, z);
        const column = Array.from({ length: 81 }, (_, k) => bright(cx, cy - 40 + k));
        const land = (bright(cx, cy - 40) + bright(cx, cy + 40)) / 2, middle = column[40];
        // What lies beside it, on the way out to the ground; the brightest and the darkest of all of it.
        const near = column.slice(41, 41 + 26), most = near.reduce((a, b) => (contrast(b, middle) > contrast(a, middle) ? b : a));
        const line = [middle, ...near];
        out.push({ look, place, kind, what, inside: contrast(middle, most), outside: Math.max(...line.map((v) => contrast(v, land))) });
      }
    });
    back.destroy();
  }
  return { out, wrong };
}

// A picture for each set, so that a new one does not move where the others are measured.
for (const [where, grounds] of [["on every ground", GROUNDS], ["in a town", TOWN]]) test(`the line keeps 3 to 1 and names 4.5 to 1 ${where}, in every look`, async (t) => {
  const b = await browser();
  if (!b) return t.skip("no Chromium here");
  const server = createServer((_, r) => r.setHeader("content-type", "text/html").end("<p>")).listen(0, "127.0.0.1");
  try {
    await new Promise((done) => server.once("listening", done));
    const page = await b.newPage();
    await page.goto(`http://127.0.0.1:${server.address().port}`);
    const found = await page.evaluate(measure, { source, looks, grounds, tops: TOPS, places: PLACES });
    if (!found) return t.skip("no WebGPU here");
    assert.deepEqual(found.wrong, []);
    assert.equal(found.out.length, Object.values(looks.lines).reduce((n, lines) => n + lines.length + 1, 0) * Object.keys(PLACES).length * Object.keys(grounds).length);
    // Letters are read against their own edge, which goes all round them; and
    // letters or edge must part from the ground, as the line or its edges do.
    const weak = found.out.filter((m) => m.inside < (m.what === "name" ? 4.5 : 3) || m.outside < 3);
    assert.deepEqual(weak.map((m) => `${m.what} on ${m.kind}, ${m.look}, ${m.place}: ${m.inside.toFixed(1)} from its edge, ${m.outside.toFixed(1)} from the ground`), []);
    for (const what of ["line", "name"]) {
      const least = (side) => Math.min(...found.out.filter((m) => m.what === what).map((m) => m[side])).toFixed(1);
      t.diagnostic(`${what}: at least ${least("inside")} to 1 from its edge, ${least("outside")} to 1 from the ground`);
    }
  } finally {
    server.close();
    await b.close();
  }
});
