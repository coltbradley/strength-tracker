// The topo map's look, in light and dark: a MapLibre style over the four files
// build.mjs writes. Quiet on purpose, so the athlete's route is the loudest
// thing on it, and the trails the next: the app gives the places their symbols
// (RunMap.swift, `MapSymbols`), named by their kind. A layer's metadata names the
// parts of the map it belongs to, which the app can turn off (`MapPart`).
//
// Two stylized looks sit beside light and dark. This is a map of ground, not of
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
    water: "#a9cbdf", waterText: "#2f6283", shadow: "#6b5f4b", lit: "#ffffff", shade: 0.6,
    contour: "#b39a78", contourText: "#7a5a33",
    road: "#c9c0ae", path: "#a3260f", pathText: "#7c1d0b", track: "#7a4a1c",
    text: "#2b2a27", dim: "#5b574f", halo: "#fbfaf5", line: "#8f8a80", route: "#5b2bb0", routeEdge: "#ffffff",
  },
  dark: {
    land: "#1d201d", wood: "#222c20", grass: "#232a20", park: "#222d21", sand: "#2d2a20", rock: "#292827",
    water: "#17303f", waterText: "#8fbdd6", shadow: "#000000", lit: "#5a604f", shade: 0.65,
    contour: "#6b5637", contourText: "#b4966a",
    road: "#4a4c49", path: "#ff8f66", pathText: "#ffb79c", track: "#d1a366",
    text: "#ecebe6", dim: "#b3b0a8", halo: "#151715", line: "#6d6b66", route: "#f2c14e", routeEdge: "#0d0f0d",
  },
  // Strong hills in two colours, after the old park posters.
  poster: {
    land: "#f2d9a6", wood: "#6f9a6a", grass: "#c9bd74", park: "#a9b76d", sand: "#f7e6bb", rock: "#d9a877",
    water: "#2f7f8c", waterText: "#1d4a52", shadow: "#1f3f4d", lit: "#ffe9b0", accent: "#c56a3a", shade: 0.85,
    contour: "#7d6a3c", contourText: "#4f3f1d", contourFade: [0.2, 0.35],
    road: "#d8bd86", path: "#a11d1d", pathText: "#6d1010", track: "#6b4a12", solid: true,
    text: "#23303a", dim: "#4b4335", halo: "#fbeecb", line: "#7f6f4e", route: "#ffffff", routeEdge: "#c22f1e",
  },
  // A pen drawing: the contours carry it, and only the run has a colour.
  ink: {
    land: "#f8f3e6", wood: "#eef0dc", grass: "#f5f2e2", park: "#f1f1de", sand: "#f8f0da", rock: "#f1eadb",
    water: "#c9dfe3", waterText: "#31606b", shadow: "#4a4335", lit: "#ffffff", shade: 0.35,
    contour: "#3d3a33", contourText: "#3d3a33", contourFade: [0.4, 0.7],
    road: "#cfc6b3", path: "#000000", pathText: "#1c1b18", track: "#5c5530",
    text: "#1c1b18", dim: "#5e594d", halo: "#f8f3e6", line: "#a29a88", route: "#c8102e", routeEdge: "#f8f3e6",
  },
};

const NOTHING = { type: "geojson", data: { type: "FeatureCollection", features: [] } };
const at = (...stops) => ["interpolate", ["exponential", 1.5], ["zoom"], ...stops];
/** English where the map has it: the bundled fonts hold Latin letters only. */
const NAME = ["coalesce", ["get", "name:en"], ["get", "name"]];
const kind = (...k) => ["in", ["get", "kind"], ["literal", k]];

/** What the app can turn off, and the layers of each. A layer shows while all its parts do. */
export const PARTS = {
  trails: ["trail-closed", "trail-edge", "trail-foot", "trail-path", "trail-name"],
  tracks: ["track-edge", "trail-track", "track-name"],
  distances: ["junction", "leg"],
  names: ["stream-name", "road-name", "trail-name", "track-name", "peak", "water-name", "place"],
  contours: ["contour", "contour-height"],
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
  const streets = (id, type, layer, rest) => ({ id, type, source: "streets", "source-layer": layer, ...rest });
  const fill = (id, layer, filter, color) => streets(id, "fill", layer, { ...(filter && { filter }), paint: { "fill-color": color } });
  const line = (id, filter, color, width, rest = {}, layer = "roads") => streets(id, "line", layer, {
    filter, layout: { "line-cap": rest.dash ? "butt" : "round", "line-join": "round" }, ...(rest.minzoom && { minzoom: rest.minzoom }),
    paint: { "line-color": color, "line-width": width, ...(rest.dash && { "line-dasharray": rest.dash }), ...(rest.opacity && { "line-opacity": rest.opacity }) },
  });
  const open = ["!=", ["get", "closed"], 1];
  const trail = (id, filter, color, width, rest = {}) => ({ ...line(id, filter, color, width, rest, "trail"), source: "trails" });
  const text = (font, size, color, rest = {}) => ({
    layout: { "text-field": NAME, "text-font": [`Noto Sans ${font}`], "text-size": size, ...rest },
    paint: { "text-color": color, "text-halo-color": c.halo, "text-halo-width": 1.4 },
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
      { id: "background", type: "background", paint: { "background-color": c.water } },
      fill("land", "earth", null, c.land),
      fill("landcover", "landcover", null, ["match", ["get", "kind"], "forest", c.wood, ["grassland", "scrub", "farmland"], c.grass, "barren", c.rock, c.land]),
      fill("park", "landuse", kind("park", "nature_reserve", "national_park", "protected_area", "golf_course", "recreation_ground", "cemetery"), c.park),
      fill("grass", "landuse", kind("grassland", "grass", "meadow", "scrub", "farmland", "orchard", "vineyard", "pitch"), c.grass),
      fill("wood", "landuse", kind("wood", "forest"), c.wood),
      fill("sand", "landuse", kind("beach", "sand"), c.sand),
      { id: "hills", type: "hillshade", source: "terrain", paint: { "hillshade-shadow-color": c.shadow, "hillshade-highlight-color": c.lit, "hillshade-accent-color": c.accent ?? c.shadow, "hillshade-exaggeration": c.shade } },
      // Over the hills: the sea bed's shading is not part of a trail map.
      streets("water", "fill", "water", { filter: ["==", ["geometry-type"], "Polygon"], paint: { "fill-color": c.water } }),
      line("stream", ["==", ["geometry-type"], "LineString"], c.water, at(11, 0.5, 16, 2.4), { minzoom: 11 }, "water"),
      { id: "contour", type: "line", source: "contours", "source-layer": "contour", minzoom: 11,
        paint: { "line-color": c.contour, "line-width": ["case", ["==", ["to-number", ["get", "major"]], 1], 1.1, 0.5], "line-opacity": ["interpolate", ["linear"], ["zoom"], 11, (c.contourFade ?? [0.3])[0], 14, (c.contourFade ?? [0, 0.6])[1]] } },
      line("minor", kind("minor_road"), c.road, at(13, 0.5, 15, 1.4, 17, 3.5), { minzoom: 13 }),
      line("major", kind("major_road"), c.road, at(10, 0.5, 13, 1.4, 17, 5), { minzoom: 10 }),
      line("highway", kind("highway"), c.road, at(7, 0.6, 12, 1.8, 17, 6)),
      trail("trail-closed", ["==", ["get", "closed"], 1], c.line, at(11, 0.6, 14, 1.6, 17, 3.4), { minzoom: 12, dash: [1, 1.6] }),
      // A pale edge lifts them off the contours, which are lines of the same width.
      ...[["trail-edge", ["!", kind("track")]], ["track-edge", kind("track")]].map(([id, which]) =>
        trail(id, ["all", open, which], c.halo, at(10, 1.6, 12, 3.4, 14, 5, 17, 8), { minzoom: 11, opacity: 0.75 })),
      trail("trail-track", ["all", open, kind("track")], c.track, at(10, 0.7, 12, 1.5, 14, 2.4, 17, 4.6)),
      trail("trail-foot", ["all", open, kind("foot")], c.path, at(12, 0.6, 14, 1.4, 17, 3), { minzoom: 12, dash: [1, 1] }),
      trail("trail-path", ["all", open, kind("trail")], c.path, at(10, 0.7, 12, 1.5, 14, 2.3, 17, 4), c.solid ? {} : { dash: [3, 1.1] }),
      // Under every name, so a trail the run followed keeps its own.
      ...[["route-edge", c.routeEdge, 7], ["route", c.route, 4]].map(([id, color, width]) => (
        { id, type: "line", source: "route", layout: { "line-cap": "round", "line-join": "round" }, paint: { "line-color": color, "line-width": width } })),
      { id: "contour-height", type: "symbol", source: "contours", "source-layer": "contour", minzoom: 13, filter: ["==", ["to-number", ["get", "major"]], 1],
        ...text("Regular", 10, c.contourText, { "text-field": ["to-string", ["get", "ele"]], "symbol-placement": "line", "symbol-spacing": 320 }) },
      streets("stream-name", "symbol", "water", { minzoom: 13, filter: ["==", ["geometry-type"], "LineString"], ...text("Italic", 11, c.waterText, { "symbol-placement": "line" }) }),
      streets("road-name", "symbol", "roads", { minzoom: 15, filter: kind("highway", "major_road", "minor_road"), ...text("Regular", 10.5, c.dim, { "symbol-placement": "line" }) }),
      ...[["track-name", kind("track"), c.track], ["trail-name", ["!", kind("track")], c.pathText]].map(([id, filter, color]) => (
        { id, type: "symbol", source: "trails", "source-layer": "trail_name", minzoom: 12, filter,
          ...text("Medium", at(12, 10.5, 15, 13), color, { "text-field": ["get", "name"], "symbol-placement": "line", "symbol-spacing": 260, "text-max-angle": 50,
            "symbol-sort-key": ["match", ["get", "kind"], "trail", 0, "track", 1, 2] }) })),
      streets("peak", "symbol", "pois", { minzoom: 11, filter: ["all", kind("peak"), ["has", "name"]],
        ...text("Medium", 12, c.text, { "text-field": ["concat", "▲\n", NAME, ["case", ["has", "elevation"], ["concat", "\n", ["to-string", ["get", "elevation"]], " m"], ""]], "text-max-width": 8 }) }),
      streets("water-name", "symbol", "water", { filter: ["==", ["geometry-type"], "Point"], ...text("Italic", 12, c.waterText, { "text-max-width": 7 }) }),
      streets("place", "symbol", "places", { filter: kind("locality"), maxzoom: 14,
        ...text("Regular", at(8, 11, 13, 13), c.dim, { "text-max-width": 8, "symbol-sort-key": ["coalesce", ["get", "sort_rank"], ["get", "min_zoom"], 0] }) }),
      { id: "junction", type: "circle", source: "trails", "source-layer": "junction", minzoom: 13.5,
        paint: { "circle-radius": at(13.5, 1.8, 17, 4.5), "circle-color": c.halo, "circle-stroke-color": c.pathText, "circle-stroke-width": 1.2 } },
      { id: "leg", type: "symbol", source: "trails", "source-layer": "leg", minzoom: 13.5,
        ...text("Regular", 10.5, c.dim, { "text-field": ["concat", ["get", "km"], " km"], "symbol-placement": "line-center", "text-max-angle": 60, "text-offset": [0, 0.9] }) },
      // Water first: it is what a runner cannot do without.
      ...[["place", ["drinking_water", "toilets", "trailhead", "ranger_station"], 12.5], ["place-near", ["spring", "viewpoint", "camp_site", "parking"], 14]].map(([id, kinds, minzoom]) => (
        { id: `trail-${id}`, type: "symbol", source: "trails", "source-layer": "place", minzoom, filter: kind(...kinds),
          ...text("Regular", 11, c.text, { "icon-image": ["get", "kind"], "text-field": ["step", ["zoom"], "", 15, ["coalesce", ["get", "name"], ""]], "text-optional": true,
            "text-anchor": "top", "text-offset": [0, 0.9], "text-max-width": 8, "symbol-sort-key": ["match", ["get", "kind"], "drinking_water", 0, "trailhead", 1, "toilets", 2, 3] }) })),
      { id: "km", type: "symbol", source: "km", ...text("Medium", 13, c.text, { "text-field": ["to-string", ["get", "km"]], "text-allow-overlap": true, "text-offset": [0, -0.9] }) },
      { id: "here", type: "circle", source: "here", paint: { "circle-radius": 8, "circle-color": c.route, "circle-stroke-color": c.routeEdge, "circle-stroke-width": 3 } },
    ].map(parts),
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { values: v } = parseArgs({ options: { theme: { type: "string", default: "light" }, base: { type: "string" }, glyphs: { type: "string" } } });
  if (!v.base || !v.glyphs) {
    console.error("usage: style.mjs --theme light|dark|poster|ink --base <pack address> --glyphs <fonts address>");
    process.exit(2);
  }
  console.log(JSON.stringify(style(v), null, 1));
}
