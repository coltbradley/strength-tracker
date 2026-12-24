---
status: active
---

# Topographic map under the route: options for the owner

- **Branch:** `claude/inspiring-fermat-t2vvdg`
- **Status:** Proposal. The screens draw the route as a plain line until this
  is decided (`docs/decisions.md`, 2026-12-22).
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

## Decisions needed

1. Offline pack (recommended), Apple Maps behind a switch, or stay with the
   line?
2. Which region first?
