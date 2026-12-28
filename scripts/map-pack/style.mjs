// The topo map's look, in light and dark: a MapLibre style over the four files
// build.mjs writes. Quiet on purpose, so the athlete's route is the loudest
// thing on it, and the trails the next: the app gives the places their symbols
// (RunMap.swift, `MapSymbols`), named by their kind. A layer's metadata names the
// parts of the map it belongs to, which the app can turn off (`MapPart`).
//
// Two stylized looks sit beside light and dark, and one for reading in the sun. This is a map of ground, not of
// roads: hills and trails first, and a road is one thin quiet line with no name
// until you stand near it. Buildings, railways and pavements are left out.
//
//   node scripts/map-pack/style.mjs --theme light --base <where the pack is> --glyphs <where the fonts are>
//
// Every address in the style comes from --base and --glyphs. One remote address
// would tell its server where the athlete runs (docs/decisions.md, 2026-12-25).

import { parseArgs } from "node:util";
import { fileURLToPath } from "node:url";

export const THEMES = {
  light: {
    land: "#f3f1ea", wood: "#d9e4c8", grass: "#e7ebd3", park: "#dfe8cc", sand: "#efe5c8", rock: "#e4dfd6",
    water: "#a9cbdf", waterText: "#2f6283", shadow: "#7d7058", lit: "#ffffff", shade: 0.55,
    contour: "#8a6a40", contourText: "#66481f", contourOn: { rock: "#4a4a48", ice: "#2877a8" },
    road: "#c9c0ae", path: "#9a1f0a", pathText: "#7c1d0b", track: "#6b3f14",
    text: "#2b2a27", dim: "#5b574f", halo: "#fbfaf5", line: "#67625a", route: "#5b2bb0", routeEdge: "#ffffff", stream: "#4a8db3", contourFade: [0.45, 0.85],
  },
  dark: {
    land: "#1d201d", wood: "#222c20", grass: "#232a20", park: "#222d21", sand: "#2d2a20", rock: "#292827",
    water: "#17303f", waterText: "#8fbdd6", shadow: "#000000", lit: "#5a604f", shade: 0.6,
    contour: "#94774a", contourText: "#c9aa7c", contourOn: { rock: "#9a9a96", ice: "#5fa8d6" },
    road: "#565955", path: "#ff8f66", pathText: "#ffb79c", track: "#d1a366",
    text: "#ecebe6", dim: "#b3b0a8", halo: "#151715", line: "#9b988f", route: "#f2c14e", routeEdge: "#0d0f0d", stream: "#4d8fb5", contourFade: [0.4, 0.75],
  },
  // Strong hills in two colours, after the old park posters.
  poster: {
    land: "#f2d9a6", wood: "#86ad7b", grass: "#d3c783", park: "#b7c47d", sand: "#f7e6bb", rock: "#dfb385",
    water: "#2f7f8c", waterText: "#17414a", shadow: "#47707a", lit: "#ffe9b0", accent: "#c98a5a", shade: 0.65,
    contour: "#6b5626", contourText: "#4f3f1d", contourFade: [0.4, 0.75],
    road: "#d8bd86", path: "#96140f", pathText: "#6d1010", track: "#5f470c", solid: true,
    text: "#23303a", dim: "#4b4335", halo: "#fbeecb", line: "#5d5238", route: "#ffffff", routeEdge: "#c22f1e", stream: "#1f6873",
  },
  // A pen drawing: the contours carry it, and only the run has a colour.
  ink: {
    land: "#f8f3e6", wood: "#eef0dc", grass: "#f5f2e2", park: "#f1f1de", sand: "#f8f0da", rock: "#f1eadb",
    water: "#c9dfe3", waterText: "#31606b", shadow: "#4a4335", lit: "#ffffff", shade: 0.35,
    contour: "#3d3a33", contourText: "#3d3a33", contourFade: [0.35, 0.6],
    road: "#cfc6b3", path: "#000000", pathText: "#1c1b18", track: "#5c5530",
    text: "#1c1b18", dim: "#5e594d", halo: "#f8f3e6", line: "#6f6858", route: "#c8102e", routeEdge: "#f8f3e6", stream: "#4f8c9a",
  },
  // For reading outside in bright sun: only what a runner looks for, on white.
  // Under the run everything is near black or near white, so the run, between
  // them, stands out from all of it (build.test.mjs).
  sunlight: {
    land: "#ffffff", water: "#b9def2", waterText: "#0b3a57",
    contour: "#241a10", contourText: "#241a10", contourFade: [0.75, 0.75],
    road: "#d0d0d0", path: "#000000", pathText: "#000000", track: "#000000",
    text: "#000000", dim: "#2e2e2e", halo: "#ffffff", line: "#222222", route: "#e00048", routeEdge: "#ffffff", stream: "#0a2540",
    bare: true, letters: 1.25, trails: 1.6, haloWidth: 3, run: [10, 6],
  },
};

const NOTHING = { type: "geojson", data: { type: "FeatureCollection", features: [] } };
const at = (...stops) => ["interpolate", ["exponential", 1.5], ["zoom"], ...stops];
/** English where the map has it: the bundled fonts hold Latin letters only. */
const NAME = ["coalesce", ["get", "name:en"], ["get", "name"]];
const kind = (...k) => ["in", ["get", "kind"], ["literal", k]];

/** What a `bare` look leaves out: the ground's colours, the hills, all but the hundred-metre lines, and all but water and the ways out. */
export const BARE = ["landcover", "park", "grass", "wood", "sand", "hills", "contour-close"];
const BARE_PLACES = [["drinking_water", "trailhead", "parking"], ["spring"]];

/** What the app can turn off, and the layers of each. A layer shows while all its parts do. */
export const PARTS = {
  trails: ["trail-closed", "trail-edge", "trail-foot", "trail-path", "trail-name"],
  tracks: ["track-edge", "trail-track", "track-name"],
  distances: ["junction", "leg"],
  names: ["stream-name", "road-name", "trail-name", "track-name", "peak", "water-name", "place"],
  contours: ["contour", "contour-close", "contour-height"],
  hills: ["hills"],
  places: ["trail-place", "trail-place-near"],
};
const parts = (layer) => {
  const of = Object.keys(PARTS).filter((p) => PARTS[p].includes(layer.id));
  return of.length ? { ...layer, metadata: { parts: of } } : layer;
};

export function style({ theme, base, glyphs }) {
  const c = THEMES[theme];
  if (!c) throw new Error(`no theme called ${theme}`);
  /** A size, or every size of an `at` from zoom `from` on, times `by`. */
  const times = (by = 1, v, from = 0) => (Array.isArray(v) ? v.map((x, i) => (i > 3 && i % 2 === 0 && v[i - 1] >= from ? +(x * by).toFixed(2) : x)) : v * by);
  const hundreds = ["==", ["to-number", ["get", "major"]], 1];
  const streets = (id, type, layer, rest) => ({ id, type, source: "streets", "source-layer": layer, ...rest });
  const fill = (id, layer, filter, color) => streets(id, "fill", layer, { ...(filter && { filter }), paint: { "fill-color": color } });
  const line = (id, filter, color, width, rest = {}, layer = "roads") => streets(id, "line", layer, {
    filter, layout: { "line-cap": rest.dash ? "butt" : "round", "line-join": "round" }, ...(rest.minzoom && { minzoom: rest.minzoom }),
    paint: { "line-color": color, "line-width": width, ...(rest.dash && { "line-dasharray": rest.dash }), ...(rest.opacity && { "line-opacity": rest.opacity }) },
  });
  const open = ["!=", ["get", "closed"], 1];
  const trail = (id, filter, color, width, rest = {}) => ({ ...line(id, filter, color, times(c.trails, width, 14), rest, "trail"), source: "trails" });
  const text = (font, size, color, rest = {}) => ({
    layout: { "text-field": NAME, "text-font": [`Noto Sans ${font}`], "text-size": times(c.letters, size), ...rest },
    paint: { "text-color": color, "text-halo-color": c.halo, "text-halo-width": c.haloWidth ?? 1.4 },
  });
  const file = (name) => ({ type: "vector", url: `pmtiles://${base}/${name}.pmtiles` });
  return {
    version: 8, name: `Topo ${theme}`, glyphs: `${glyphs}/{fontstack}/{range}.pbf`,
    sources: {
      streets: { ...file("streets"), attribution: "© OpenStreetMap contributors, Protomaps" },
      terrain: { type: "raster-dem", url: `pmtiles://${base}/terrain.pmtiles`, encoding: "terrarium", tileSize: 512, attribution: "© Mapterhorn" },
      contours: file("contours"),
      trails: file("trails"),
      // The caller fills these with the run; they are never fetched.
      route: NOTHING, km: NOTHING, here: NOTHING,
    },
    layers: [
      // Seen where the map ends. The sea is a shape of its own in the tiles, so blank ground is never taken for water.
      { id: "background", type: "background", paint: { "background-color": c.land } },
      fill("land", "earth", null, c.land),
      fill("landcover", "landcover", null, ["match", ["get", "kind"], "forest", c.wood, ["grassland", "scrub", "farmland"], c.grass, "barren", c.rock, c.land]),
      fill("park", "landuse", kind("park", "nature_reserve", "national_park", "protected_area", "golf_course", "recreation_ground", "cemetery"), c.park),
      fill("grass", "landuse", kind("grassland", "grass", "meadow", "scrub", "farmland", "orchard", "vineyard", "pitch"), c.grass),
      fill("wood", "landuse", kind("wood", "forest"), c.wood),
      fill("sand", "landuse", kind("beach", "sand"), c.sand),
      { id: "hills", type: "hillshade", source: "terrain", paint: { "hillshade-shadow-color": c.shadow, "hillshade-highlight-color": c.lit, "hillshade-accent-color": c.accent ?? c.shadow, "hillshade-exaggeration": c.shade } },
      // Over the hills: the sea bed's shading is not part of a trail map.
      streets("water", "fill", "water", { filter: ["==", ["geometry-type"], "Polygon"], paint: { "fill-color": c.water } }),
      line("stream", ["==", ["geometry-type"], "LineString"], c.stream, at(11, 0.5, 16, 2.4), { minzoom: 11 }, "water"),
      ...[["contour", "contour", 11], ["contour-close", "contour_close", 15]].map(([id, layer, minzoom]) => (
        { id, type: "line", source: "contours", "source-layer": layer, minzoom, ...(c.bare && { filter: hundreds }),
          // Brown on earth, dark on rock and blue on ice, as the Swiss maps have it,
          // for a line whose `ground` says which. Brown when it does not.
          paint: { "line-color": c.contourOn ? ["match", ["coalesce", ["get", "ground"], ""], ...Object.entries(c.contourOn).flat(), c.contour] : c.contour, "line-width": ["case", ["==", ["to-number", ["get", "major"]], 1], 1.2, id === "contour" ? 0.6 : 0.4],
            // Zoomed out, every line at once is a grey hill: the hundreds come first.
            "line-opacity": ["interpolate", ["linear"], ["zoom"], ...[[11, 1, 0], [12.5, 1, 0.15], [14, 2, 0.8], [15.5, 2, 1]].flatMap(([z, i, rest]) =>
              [z, ["case", ["==", ["to-number", ["get", "major"]], 1], c.contourFade[i - 1], +(c.contourFade[1] * rest).toFixed(2)]])] } })),
      line("minor", kind("minor_road"), c.road, at(13, 0.5, 15, 1.4, 17, 3.5), { minzoom: 13 }),
      line("major", kind("major_road"), c.road, at(10, 0.5, 13, 1.4, 17, 5), { minzoom: 10 }),
      line("highway", kind("highway"), c.road, at(7, 0.6, 12, 1.8, 17, 6)),
      trail("trail-closed", ["==", ["get", "closed"], 1], c.line, at(11, 0.6, 14, 1.6, 17, 3.4), { minzoom: 12, dash: [1, 1.6] }),
      // A pale edge lifts them off the contours, which are lines of the same width.
      ...[["trail-edge", ["!", kind("track")]], ["track-edge", kind("track")]].map(([id, which]) =>
        trail(id, ["all", open, which], c.halo, at(10, 1.6, 12, 3.4, 14, 5, 17, 8), { minzoom: 11, opacity: 0.95 })),
      trail("trail-track", ["all", open, kind("track")], c.track, at(10, 0.8, 12, 1.7, 14, 2.6, 17, 4.6)),
      trail("trail-foot", ["all", open, kind("foot")], c.path, at(12, 0.6, 14, 1.4, 17, 3), { minzoom: 12, dash: [1, 1] }),
      trail("trail-path", ["all", open, kind("trail")], c.path, at(10, 0.8, 12, 1.7, 14, 2.5, 17, 4), c.solid ? {} : { dash: [3, 1.1] }),
      // Under every name, so a trail the run followed keeps its own.
      ...[["route-edge", c.routeEdge, c.run?.[0] ?? 7], ["route", c.route, c.run?.[1] ?? 4]].map(([id, color, width]) => (
        { id, type: "line", source: "route", layout: { "line-cap": "round", "line-join": "round" }, paint: { "line-color": color, "line-width": width } })),
      { id: "contour-height", type: "symbol", source: "contours", "source-layer": "contour", minzoom: 13, filter: ["==", ["to-number", ["get", "major"]], 1],
        ...text("Regular", 10, c.contourText, { "text-field": ["to-string", ["get", "ele"]], "symbol-placement": "line", "symbol-spacing": 320 }) },
      streets("stream-name", "symbol", "water", { minzoom: 13, filter: ["==", ["geometry-type"], "LineString"], ...text("Italic", 11, c.waterText, { "symbol-placement": "line" }) }),
      streets("road-name", "symbol", "roads", { minzoom: 15, filter: kind("highway", "major_road", "minor_road"), ...text("Regular", 10.5, c.dim, { "symbol-placement": "line" }) }),
      ...[["track-name", kind("track"), c.track], ["trail-name", ["!", kind("track")], c.pathText]].map(([id, filter, color]) => (
        { id, type: "symbol", source: "trails", "source-layer": "trail_name", minzoom: 12, filter,
          ...text("Medium", at(12, 10.5, 15, 13, 18, 16), color, { "text-field": ["get", "name"], "symbol-placement": "line", "symbol-spacing": 260, "text-max-angle": 50,
            "symbol-sort-key": ["match", ["get", "kind"], "trail", 0, "track", 1, 2] }) })),
      streets("peak", "symbol", "pois", { minzoom: 11, filter: ["all", kind("peak"), ["has", "name"]],
        ...text("Medium", 12, c.text, { "text-field": ["concat", "▲\n", NAME, ["case", ["has", "elevation"], ["concat", "\n", ["to-string", ["get", "elevation"]], " m"], ""]], "text-max-width": 8 }) }),
      streets("water-name", "symbol", "water", { filter: ["==", ["geometry-type"], "Point"], ...text("Italic", 12, c.waterText, { "text-max-width": 7 }) }),
      streets("place", "symbol", "places", { filter: kind("locality"), maxzoom: 14,
        ...text("Regular", at(8, 11, 13, 13), c.dim, { "text-max-width": 8, "symbol-sort-key": ["coalesce", ["get", "sort_rank"], ["get", "min_zoom"], 0] }) }),
      { id: "junction", type: "circle", source: "trails", "source-layer": "junction", minzoom: 13.5,
        paint: { "circle-radius": at(13.5, 1.8, 17, 4.5), "circle-color": c.halo, "circle-stroke-color": c.pathText, "circle-stroke-width": 1.2 } },
      { id: "leg", type: "symbol", source: "trails", "source-layer": "leg", minzoom: 13.5,
        ...text("Medium", 11, c.text, { "text-field": ["concat", ["get", "km"], " km"], "symbol-placement": "line-center", "text-max-angle": 60, "text-offset": [0, 0.9] }) },
      // Water first: it is what a runner cannot do without.
      ...[["place", ["drinking_water", "toilets", "trailhead", "ranger_station"], 12.5], ["place-near", ["spring", "viewpoint", "camp_site", "parking"], 14]].map(
        ([id, kinds, minzoom], i) => [id, c.bare ? BARE_PLACES[i] : kinds, minzoom]).map(([id, kinds, minzoom]) => (
        { id: `trail-${id}`, type: "symbol", source: "trails", "source-layer": "place", minzoom, filter: kind(...kinds),
          ...text("Regular", 11, c.text, { "icon-image": ["get", "kind"], "text-field": ["step", ["zoom"], "", 15, ["coalesce", ["get", "name"], ""]], "text-optional": true,
            "text-anchor": "top", "text-offset": [0, 0.9], "text-max-width": 8, "symbol-sort-key": ["match", ["get", "kind"], "drinking_water", 0, "trailhead", 1, "toilets", 2, 3] }) })),
      { id: "km", type: "symbol", source: "km", ...text("Medium", 13, c.text, { "text-field": ["to-string", ["get", "km"]], "text-allow-overlap": true, "text-offset": [0, -0.9] }) },
      { id: "here", type: "circle", source: "here", paint: { "circle-radius": 8, "circle-color": c.route, "circle-stroke-color": c.routeEdge, "circle-stroke-width": 3 } },
    ].filter((l) => !(c.bare && BARE.includes(l.id))).map(parts),
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { values: v } = parseArgs({ options: { theme: { type: "string", default: "light" }, base: { type: "string" }, glyphs: { type: "string" } } });
  if (!v.base || !v.glyphs) {
    console.error("usage: style.mjs --theme light|dark|poster|ink|sunlight --base <pack address> --glyphs <fonts address>");
    process.exit(2);
  }
  console.log(JSON.stringify(style(v), null, 1));
}
