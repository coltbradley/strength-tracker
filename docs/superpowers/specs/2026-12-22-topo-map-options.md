---
status: active
---

# Topographic map under the route: options for the owner

- **Branch:** `claude/inspiring-fermat-t2vvdg`
- **Status:** Approved 2026-12-25: the offline region pack, Bay Area first
  (`docs/decisions.md`). The screens draw a plain line until it is built.
- **Question (owner, 2026-12-22):** are there open topo maps we can use?
- **Differs from:** the forward plan, which said "MapKit route" (Lane C, 5).
  Any live map tells its provider roughly where the athlete runs, and ST-177
  made routes owner-only, so the background is the owner's choice.

## Sources, as read on 2026-12-22

| Source | Licence | Offline | Notes |
| --- | --- | --- | --- |
| [Protomaps](https://docs.protomaps.com/basemaps/downloads) | OpenStreetMap data as an ODbL Produced Work; credit required | Yes: a region can be cut out of the world file | Roads, trails, water, land use. No contours |
| [Mapterhorn](https://mapterhorn.com/data-access) | Varies per source dataset ([list](https://download.mapterhorn.com/attribution.json)); credit required | A region can be cut out; no separate offline term found | Elevation, for hill shading and contours |
| [USGS National Map](https://www.usgs.gov/faqs/what-are-terms-uselicensing-map-services-and-data-national-map) | Public domain; credit requested | Yes | US only |
| [OpenTopoMap](https://opentopomap.org/about) | CC BY-SA; credit required | Mass downloads discouraged; caching not addressed | Finished topo style, but live only, so its server sees the places |
| Apple Maps (MapKit) | Apple's terms; not open | Not for our use | Least work on both platforms; Apple sees the places |

Drawing the first two needs [MapLibre Native](https://github.com/maplibre/maplibre-native)
(BSD 2-Clause). Its documented Apple SDK is for iOS and uses UIKit. The README
says the core also builds on macOS, but no Mac app SDK was found, and reading
PMTiles files on Apple platforms is not confirmed.

## Recommended

**A downloaded region pack: Protomaps plus Mapterhorn.** The athlete picks a
training region once. It works with no signal, and the only thing a server
learns is that one large area was downloaded, never a route.

Order of work:

1. **Spike, about a day of agent work plus a run on a Mac:** one region file,
   one route on top, on iPhone and on the Mac. It answers the two unknowns
   above. If the Mac cannot use MapLibre, it can draw pre-rendered local tiles
   in MapKit with Apple's own map switched off.
2. **Pack builder** (`scripts/`): cut the region from both sources, write the
   credits into the pack from the sources' own lists.
3. **The map layer** behind the existing `RouteDrawing` line. No pack for a
   place means the plain line, as now.

## Built so far

- **Pack builder:** `scripts/map-pack/build.mjs`, regions in `regions.json`.
  Its test builds a whole pack from a made-up hill. Contours every 20 m, the
  hundreds marked; an elevation tile the source lacks is reported and left
  without contours, never treated as sea level.
- **The real Bay Area region, built 2026-12-25:** 344 MB (streets 231, contours
  63, elevation 50), no elevation tile missing, about four minutes to build.
  Mount Tamalpais and Mount Diablo show named trails, peaks with heights and
  streams.
- **The look:** `scripts/map-pack/style.mjs`, light and dark. Drawn in Chromium
  at phone size over the real region, it asked for nothing outside its own
  files.
- **Publishing:** the `map-pack` workflow, run by hand, builds a region and
  makes a release `map-<region>-<date>`.
- **iPhone:** `RunMap.swift` draws the run on the map when the whole run lies in
  a region on the phone, else the plain line with an offer to download it.
- **Not yet:** seen on a real iPhone (hill shading, scrolling, a full download
  with the app closed, and no network traffic while a map is open). The Mac
  still draws the plain line.

## Checked again, 2026-12-25

From the projects' own repositories and docs. Nothing was built, and the sizes
are estimates. This wins over the text above where they differ.

- **iPhone: ready.** MapLibre Native reads a local PMTiles file since iOS 6.10.0;
  use 7.1.0 (November 2026), which fixes hill shading over filled areas
  ([changelog](https://github.com/maplibre/maplibre-native/blob/main/platform/ios/CHANGELOG.md),
  [PMTiles guide](https://github.com/maplibre/maplibre-native/blob/main/platform/ios/MapLibre.docc/PMTiles.md)).
- **Mac: a binary now exists** ([macos-v7.0.0](https://github.com/maplibre/maplibre-native/releases/tag/macos-v7.0.0)),
  but its guide calls the AppKit part "not actively maintained". This is the
  largest unknown; spike it early.
- **MapKit with Apple's map switched off is out** as a privacy promise: Apple
  calls that setting a
  [hint](https://developer.apple.com/documentation/mapkit/mkoverlay/canreplacemapcontent()).
- **Contours are not built in.** They are computed when the pack is made
  (GDAL), and stored in the pack.
- **Size for 100 x 100 km:** roughly 100 to 600 MB with trails, peaks and hill
  shading, more where streets are dense.
- **Hosting:** Supabase Storage on Pro can hold a pack. The app downloads it
  whole: reading it in pieces would show the server which part was looked at.
- **Style, fonts and icons ship with the app.** One remote address left in the
  style would tell its server where the athlete runs.
- **Needs a real iPhone:** no network requests while a map is open, smooth hill
  shading, and a large download finishing in the background.
