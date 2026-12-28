#!/usr/bin/env node
// Generates native/StrengthUI/Sources/StrengthStyle/Tokens.generated.swift from the PWA's ONE token
// layer (pwa/src/styles.css: `:root` light and `:root[data-theme="dark"]`), so
// the native colours, type scale, spacing and radii cannot drift from the web.
//
//   node native/scripts/generate-tokens.mjs          write the Swift file
//   node native/scripts/generate-tokens.mjs --check  exit 1 if it is out of date
//
// Colours are resolved the way the browser resolves them: var() chains,
// rgb(var(--ink-rgb) / a), and color-mix(in srgb, A p%, B). Never hand-edit
// the output; change styles.css and regenerate.

import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const cssPath = join(root, "pwa/src/styles.css");
const outPath = join(root, "native/StrengthUI/Sources/StrengthStyle/Tokens.generated.swift");
const css = readFileSync(cssPath, "utf8").replace(/\/\*[\s\S]*?\*\//g, "");

function block(selector) {
  const start = css.indexOf(selector + " {");
  if (start < 0) throw new Error(`no ${selector} block`);
  let depth = 0;
  for (let i = css.indexOf("{", start); i < css.length; i++) {
    if (css[i] === "{") depth++;
    if (css[i] === "}" && --depth === 0) return css.slice(css.indexOf("{", start) + 1, i);
  }
  throw new Error(`unterminated ${selector}`);
}

function decls(body) {
  const out = {};
  for (const m of body.matchAll(/--([a-z0-9-]+)\s*:\s*([^;]+);/gi)) out[m[1]] = m[2].trim();
  return out;
}

const light = decls(block(":root"));
const dark = { ...light, ...decls(block(':root[data-theme="dark"]')) };

function resolveVars(value, env, seen = new Set()) {
  return value.replace(/var\(--([a-z0-9-]+)\)/gi, (_, name) => {
    if (seen.has(name)) throw new Error(`cycle at --${name}`);
    if (!(name in env)) throw new Error(`unknown --${name}`);
    return resolveVars(env[name], env, new Set([...seen, name]));
  });
}

function parseColor(raw) {
  const v = raw.trim();
  let m;
  if ((m = /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(v))) {
    const h = m[1].length === 3 ? [...m[1]].map((c) => c + c).join("") : m[1];
    return [0, 2, 4].map((i) => parseInt(h.slice(i, i + 2), 16)).concat(1);
  }
  if ((m = /^rgb\(\s*([\d.]+)\s+([\d.]+)\s+([\d.]+)\s*(?:\/\s*([\d.]+%?))?\s*\)$/i.exec(v))) {
    const a = m[4] === undefined ? 1 : m[4].endsWith("%") ? parseFloat(m[4]) / 100 : parseFloat(m[4]);
    return [+m[1], +m[2], +m[3], a];
  }
  if ((m = /^color-mix\(in srgb,\s*(.+?)\s+([\d.]+)%\s*,\s*(.+)\)$/i.exec(v))) {
    const a = parseColor(m[1]), b = parseColor(m[3]), p = parseFloat(m[2]) / 100;
    // srgb mix with premultiplied alpha; both operands here are opaque.
    return [0, 1, 2].map((i) => a[i] * p + b[i] * (1 - p)).concat(a[3] * p + b[3] * (1 - p));
  }
  throw new Error(`cannot parse colour ${v}`);
}

const color = (name, env) => parseColor(resolveVars(env[name], env));

// Role tokens the app uses. Palette names stay in CSS; screens use roles.
const COLORS = {
  paper: "bg", raised: "bg-raised", input: "bg-input", text: "text", textDim: "text-dim",
  textInverse: "text-inverse", textOnAccent: "text-on-accent", ruleHair: "rule-hair-color",
  rule: "rule-color", ruleStrong: "rule-strong-color", controlOutline: "control-border-color",
  accent: "accent", accentPress: "accent-press", restSurface: "rest-surface",
  restReadySurface: "rest-ready-surface", danger: "danger", info: "info",
  current: "focus-set-current", completed: "focus-set-completed", completedMark: "focus-set-completed-mark",
  future: "focus-set-future", card: "surface-card", key: "surface-key", keyPress: "surface-key-press",
  dock: "surface-dock", surfaceCurrent: "surface-current", surfaceDanger: "surface-danger",
  dockEdge: "dock-edge", placeholder: "placeholder",
  plate25: "plate-25", plate20: "plate-20", plate15: "plate-15", plate10: "plate-10", plate5: "plate-5",
  plate2h: "plate-2h", plate1h: "plate-1h", plateSteel: "plate-steel", plateCollar: "plate-collar",
};
const PX = (name) => {
  const v = resolveVars(light[name], light);
  const m = /^([\d.]+)px$/.exec(v);
  if (!m) throw new Error(`--${name} is not px: ${v}`);
  return +m[1];
};
const EM = (name) => +/^(-?[\d.]+)em$/.exec(light[name])[1];
const SIZES = {
  fsMicro: "fs-micro", fsLabel: "fs-label", fsMeta: "fs-meta", fsCaption: "fs-caption", fsSm: "fs-sm",
  fsBody: "fs-body", fsBase: "fs-base", fsLg: "fs-lg", fsTitle: "fs-title", fsDisplay: "fs-display",
  s1: "s-1", s2: "s-2", s3: "s-3", s4: "s-4", s5: "s-5", s6: "s-6", s7: "s-7", s8: "s-8", s9: "s-9", s10: "s-10",
  gutter: "gutter", tap: "tap", tapMin: "tap-min", tapMd: "tap-md", tapKey: "tap-key", tapLog: "tap-log",
  rSeg: "r-seg", rCard: "r-card", rPanel: "r-panel", rDock: "r-dock", radiusCard: "radius-card",
};
const TRACKS = { trackTight: "track-tight", track1: "track-1", track2: "track-2", track3: "track-3" };

const f = (n) => (Math.round(n * 10000) / 10000).toString();
const rgba = ([r, g, b, a]) => `RGBA(${f(r / 255)}, ${f(g / 255)}, ${f(b / 255)}, ${f(a)})`;

let out = `// GENERATED by native/scripts/generate-tokens.mjs from pwa/src/styles.css.
// Do not edit. Change the CSS token layer and regenerate; --check fails CI-style
// when this file is stale. Light is :root, dark is :root[data-theme="dark"].

#if canImport(SwiftUI)
import SwiftUI

public struct RGBA: Equatable, Sendable {
    public let r: Double, g: Double, b: Double, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }
}

public enum Tokens {
`;
out += "    /// (light, dark) for each role token.\n";
for (const [swift, css] of Object.entries(COLORS)) {
  out += `    public static let ${swift} = (light: ${rgba(color(css, light))}, dark: ${rgba(color(css, dark))}) // --${css}\n`;
}
out += "\n";
for (const [swift, css] of Object.entries(SIZES)) out += `    public static let ${swift}: CGFloat = ${PX(css)} // --${css}\n`;
out += "\n    /// Letter spacing in em.\n";
for (const [swift, css] of Object.entries(TRACKS)) out += `    public static let ${swift}: CGFloat = ${EM(css)} // --${css}\n`;
out += "}\n#endif\n";

if (process.argv.includes("--check")) {
  const current = readFileSync(outPath, "utf8");
  if (current !== out) {
    console.error("native/StrengthUI/Sources/StrengthStyle/Tokens.generated.swift is stale: run node native/scripts/generate-tokens.mjs");
    process.exit(1);
  }
  console.log("tokens up to date");
} else {
  writeFileSync(outPath, out);
  console.log(`wrote ${outPath}`);
}
