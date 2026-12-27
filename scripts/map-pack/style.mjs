// The topo map's look, in light and dark: a MapLibre style over the four files
// build.mjs writes. Quiet on purpose, so the athlete's route is the loudest
// thing on it, and the trails the next: the app gives the places their symbols
// (RunMap.swift, `MapSymbols`), named by their kind.
//
//   node scripts/map-pack/style.mjs --theme light --base <where the pack is> --glyphs <where the fonts are>
//
// Every address in the style comes from --base and --glyphs. One remote address
// would tell its server where the athlete runs (docs/decisions.md, 2026-12-25).

import { parseArgs } from "node:util";
import { fileURLToPath } from "node:url";

export const THEMES = {
  light: {
    land: "#f3f1ea", wood: "#d9e4c8", grass: "#e7ebd3", park: "#dfe8cc", urban: "#eae6de", sand: "#efe5c8", rock: "#e4dfd6",
    water: "#a9cbdf", waterText: "#2f6283", shadow: "#6b5f4b", lit: "#ffffff", shade: 0.42,
    contour: "#b39a78", contourText: "#7a5a33", building: "#dcd6cc",
    road: "#ffffff", major: "#fbe3a8", highway: "#f1bf6d", casing: "#b9b0a1", path: "#a3260f", pathText: "#7c1d0b", track: "#7a4a1c", rail: "#9a948a",
    text: "#2b2a27", dim: "#5b574f", halo: "#fbfaf5", line: "#8f8a80", route: "#5b2bb0", routeEdge: "#ffffff",
  },
  dark: {
    land: "#1d201d", wood: "#222c20", grass: "#232a20", park: "#222d21", urban: "#232423", sand: "#2d2a20", rock: "#292827",
    water: "#17303f", waterText: "#8fbdd6", shadow: "#000000", lit: "#5a604f", shade: 0.5,
    contour: "#6b5637", contourText: "#b4966a", building: "#2c2d2c",
    road: "#454745", major: "#5f583f", highway: "#7d6636", casing: "#141614", path: "#ff8f66", pathText: "#ffb79c", track: "#d1a366", rail: "#5b5b58",
    text: "#ecebe6", dim: "#b3b0a8", halo: "#151715", line: "#6d6b66", route: "#f2c14e", routeEdge: "#0d0f0d",
  },
};

const NOTHING = { type: "geojson", data: { type: "FeatureCollection", features: [] } };
const at = (...stops) => ["interpolate", ["exponential", 1.5], ["zoom"], ...stops];
/** English where the map has it: the bundled fonts hold Latin letters only. */
const NAME = ["coalesce", ["get", "name:en"], ["get", "name"]];
const kind = (...k) => ["in", ["get", "kind"], ["literal", k]];
const detail = (...k) => ["in", ["get", "kind_detail"], ["literal", k]];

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
  const minor = kind("minor_road"), major = kind("major_road"), highway = kind("highway");
  const widths = { minor: at(11, 0.4, 14, 2.2, 17, 9), major: at(8, 0.6, 13, 3, 17, 13), highway: at(6, 0.7, 12, 3.4, 17, 16) };
  const casing = (w) => ["interpolate", w[1], w[2], ...w.slice(3).map((v, i) => (i % 2 ? v + 1.4 : v))];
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
      fill("landcover", "landcover", null, ["match", ["get", "kind"], "forest", c.wood, ["grassland", "scrub", "farmland"], c.grass, "urban_area", c.urban, "barren", c.rock, c.land]),
      fill("urban", "landuse", kind("residential", "commercial", "industrial", "school", "university", "hospital", "aerodrome", "railway"), c.urban),
      fill("park", "landuse", kind("park", "nature_reserve", "national_park", "protected_area", "golf_course", "recreation_ground", "cemetery"), c.park),
      fill("grass", "landuse", kind("grassland", "grass", "meadow", "scrub", "farmland", "orchard", "vineyard", "pitch"), c.grass),
      fill("wood", "landuse", kind("wood", "forest"), c.wood),
      fill("sand", "landuse", kind("beach", "sand"), c.sand),
      { id: "hills", type: "hillshade", source: "terrain", paint: { "hillshade-shadow-color": c.shadow, "hillshade-highlight-color": c.lit, "hillshade-accent-color": c.shadow, "hillshade-exaggeration": c.shade } },
      // Over the hills: the sea bed's shading is not part of a trail map.
      streets("water", "fill", "water", { filter: ["==", ["geometry-type"], "Polygon"], paint: { "fill-color": c.water } }),
      line("stream", ["==", ["geometry-type"], "LineString"], c.water, at(11, 0.5, 16, 2.4), { minzoom: 11 }, "water"),
      { id: "contour", type: "line", source: "contours", "source-layer": "contour", minzoom: 11,
        paint: { "line-color": c.contour, "line-width": ["case", ["==", ["to-number", ["get", "major"]], 1], 1.1, 0.5], "line-opacity": ["interpolate", ["linear"], ["zoom"], 11, 0.3, 14, 0.6] } },
      streets("building", "fill", "buildings", { minzoom: 14, paint: { "fill-color": c.building } }),
      line("rail", kind("rail"), c.rail, 1, { minzoom: 11 }),
      line("minor-casing", minor, c.casing, casing(widths.minor), { minzoom: 13 }),
      line("major-casing", major, c.casing, casing(widths.major), { minzoom: 10 }),
      line("highway-casing", highway, c.casing, casing(widths.highway), { minzoom: 8 }),
      line("minor", minor, c.road, widths.minor, { minzoom: 11 }),
      line("major", major, c.major, widths.major),
      line("highway", highway, c.highway, widths.highway),
      // Unnamed footways: the pavements and courtyards of a town, only up close.
      line("footway", ["all", kind("path"), ["!", detail("path", "bridleway", "track")]], c.line, at(14, 0.5, 17, 2), { minzoom: 14 }),
      trail("trail-closed", ["==", ["get", "closed"], 1], c.line, at(11, 0.6, 14, 1.6, 17, 3.4), { minzoom: 12, dash: [1, 1.6] }),
      // A pale edge lifts them off the contours, which are lines of the same width.
      trail("trail-edge", ["!=", ["get", "closed"], 1], c.halo, at(10, 1.6, 12, 3.4, 14, 5, 17, 8), { minzoom: 11, opacity: 0.75 }),
      trail("trail-track", ["all", open, kind("track")], c.track, at(10, 0.7, 12, 1.5, 14, 2.4, 17, 4.6)),
      trail("trail-foot", ["all", open, kind("foot")], c.path, at(12, 0.6, 14, 1.4, 17, 3), { minzoom: 12, dash: [1, 1] }),
      trail("trail-path", ["all", open, kind("trail")], c.path, at(10, 0.7, 12, 1.5, 14, 2.3, 17, 4), { dash: [3, 1.1] }),
      // Under every name, so a trail the run followed keeps its own.
      ...[["route-edge", c.routeEdge, 7], ["route", c.route, 4]].map(([id, color, width]) => (
        { id, type: "line", source: "route", layout: { "line-cap": "round", "line-join": "round" }, paint: { "line-color": color, "line-width": width } })),
      { id: "contour-height", type: "symbol", source: "contours", "source-layer": "contour", minzoom: 13, filter: ["==", ["to-number", ["get", "major"]], 1],
        ...text("Regular", 10, c.contourText, { "text-field": ["to-string", ["get", "ele"]], "symbol-placement": "line", "symbol-spacing": 320 }) },
      streets("stream-name", "symbol", "water", { minzoom: 13, filter: ["==", ["geometry-type"], "LineString"], ...text("Italic", 11, c.waterText, { "symbol-placement": "line" }) }),
      streets("road-name", "symbol", "roads", { minzoom: 13, filter: ["!", kind("path")], ...text("Regular", 11, c.dim, { "symbol-placement": "line" }) }),
      { id: "trail-name", type: "symbol", source: "trails", "source-layer": "trail_name", minzoom: 12,
        ...text("Medium", at(12, 10.5, 15, 13), c.pathText, { "text-field": ["get", "name"], "symbol-placement": "line", "symbol-spacing": 260, "text-max-angle": 50,
          "symbol-sort-key": ["match", ["get", "kind"], "trail", 0, "track", 1, 2] }) },
      streets("peak", "symbol", "pois", { minzoom: 11, filter: ["all", kind("peak"), ["has", "name"]],
        ...text("Medium", 12, c.text, { "text-field": ["concat", "▲\n", NAME, ["case", ["has", "elevation"], ["concat", "\n", ["to-string", ["get", "elevation"]], " m"], ""]], "text-max-width": 8 }) }),
      streets("water-name", "symbol", "water", { filter: ["==", ["geometry-type"], "Point"], ...text("Italic", 12, c.waterText, { "text-max-width": 7 }) }),
      streets("place", "symbol", "places", { filter: ["match", ["get", "kind"], ["locality", "neighbourhood"], true, false],
        ...text("Medium", at(8, 11, 13, 15), c.text, { "text-max-width": 8, "symbol-sort-key": ["coalesce", ["get", "sort_rank"], ["get", "min_zoom"], 0] }) }),
      // Water first: it is what a runner cannot do without.
      ...[["place", ["drinking_water", "toilets", "trailhead", "ranger_station"], 12.5], ["place-near", ["spring", "viewpoint", "camp_site", "parking"], 14]].map(([id, kinds, minzoom]) => (
        { id: `trail-${id}`, type: "symbol", source: "trails", "source-layer": "place", minzoom, filter: kind(...kinds),
          ...text("Regular", 11, c.text, { "icon-image": ["get", "kind"], "text-field": ["step", ["zoom"], "", 15, ["coalesce", ["get", "name"], ""]], "text-optional": true,
            "text-anchor": "top", "text-offset": [0, 0.9], "text-max-width": 8, "symbol-sort-key": ["match", ["get", "kind"], "drinking_water", 0, "trailhead", 1, "toilets", 2, 3] }) })),
      { id: "km", type: "symbol", source: "km", ...text("Medium", 13, c.text, { "text-field": ["to-string", ["get", "km"]], "text-allow-overlap": true, "text-offset": [0, -0.9] }) },
      { id: "here", type: "circle", source: "here", paint: { "circle-radius": 8, "circle-color": c.route, "circle-stroke-color": c.routeEdge, "circle-stroke-width": 3 } },
    ],
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { values: v } = parseArgs({ options: { theme: { type: "string", default: "light" }, base: { type: "string" }, glyphs: { type: "string" } } });
  if (!v.base || !v.glyphs) {
    console.error("usage: style.mjs --theme light|dark --base <pack address> --glyphs <fonts address>");
    process.exit(2);
  }
  console.log(JSON.stringify(style(v), null, 1));
}
