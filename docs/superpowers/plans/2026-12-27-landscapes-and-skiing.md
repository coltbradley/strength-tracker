---
status: active
branch: feat/map-ground
---

# Landscapes, flat maps and skiing

What the 3D run, the share film and the flat maps look like away from Bay Area forest, and
how ski data is treated. Follows `2026-12-27-run-film.md`.

## Decisions

- **Six places, not one per country:** Forest, Dry hills, Desert, High mountain, Open moor,
  Lush. **Four add-ons** go on any of them: ice, lava, surf, season.
- **The ground decides, patch by patch.** OpenStreetMap wins where someone drew it;
  ESA WorldCover fills the rest; its colour picture tints bare ground, so red rock and pale
  sand need no list of places; RESOLVE Ecoregions chooses which plants may stand there.
  One light and air per run, from most of the ground near it. All three are CC BY 4.0 and
  live in their own file in the pack, `ground.pmtiles`.
- **The athlete can choose** a place, "Winter look" or "Autumn look" for one run. A choice
  changes light, plants and tint. It never adds a glacier, water or snow data.
- **No invented facts.** Snow only from a dated source or the athlete's choice, and the film
  then says "Winter look". No drawn crevasses, no safe or unsafe colour, no "easy" where
  the map is silent. Ice carries "Glacier. Hidden crevasses. Needs rope and skills."
- **Flat maps stop at five:** Standard, Park poster, Ink, then Sunlight (white ground, heavy
  trails, for reading outside), then Relief.
- **The line stays readable:** at least 3 to 1 against every ground, names 4.5 to 1,
  measured on drawn pixels. The 3D line therefore needs a dark and a light edge.
- **Skiing:** lifts and pistes come from Overture's copy of OpenStreetMap, built into the
  pack, with trail signs by region. A resort day leads with descent, a touring day with
  climb. No live lift status, no avalanche rating, no slope shading, and nothing on "how
  much of the resort". Link to the resort and the avalanche centre instead.

## Order

1. [x] Ground file in the pack, with credits and tests on known places.
2. [ ] The line's second edge and the drawn-pixel contrast test.
3. [ ] Round trees and Dry hills (Bay Area).
4. [ ] High mountain, scree and boulders (Tahoe).
5. [ ] Desert: ground tint, ripples, juniper, saguaro only in the Sonoran ecoregion.
6. [ ] Sunlight map; brown, black and blue contours by ground in Standard.
7. [ ] Ice, before the first Alps pack.
8. [ ] Trail surface, difficulty and fords, "mapped as", from a second OSM source.
   - [x] In the pack (`scripts/map-pack/facts.mjs`, `feat/map-trail-facts`).
   - [ ] On the phone, in its own words.
9. [ ] Autumn, moor, lush, lava, surf, Relief, as regions need them.
10. [ ] Snow by date, a whole region at a time so no request reveals a run.

## Tests

Twelve known places with an expected look (Sedona, Kinder Scout and Handies Peak are the
hard ones). No tree above the woods, no saguaro outside its desert, no snow without a source
or a choice. Speed, memory and heat over a whole film on the oldest supported iPhone, and
Sunlight against Standard outdoors at noon, need a person and a phone.
