---
status: active
branch: feat/resort-maps
---

# The resort's own trail map

A ski day drawn on the resort's painted trail map, with live lifts and grooming, on the
owner's iPhone. The app is for the owner and a friend or two, so the choice is what works
best for them (owner, 2026-12-27).

## What the test showed (Northstar, 2026-12-27)

- **The painted map can be matched.** 14 lifts, both ends marked by eye, place most mapped
  runs on or beside their painted lines with a thin plate spline. Hiding one lift at a time
  and predicting it misses by a median 36 px on a map 4,057 px wide; a flat stretch misses
  by 71 px. The worst are where no lift is near: 190 px at Martis Camp Express.
- **Marked runs help where there is no lift, and can hurt a neighbour.** Five runs fixed the
  far right and bottom; Burnout then landed beside its own line, on Monument Glade.
- **The PDF's runs and lifts are part of the painting,** not lines a program can read. Names
  are text, but curved ones are split into pieces.
- **Northstar's own page has the live state** of each lift (open, wait, hours) and run (open,
  groomed) as JSON in the page. Liftie answers this machine with a browser check, so it is
  not used.
- Not tested: a real track, another resort, or fetching the page from a phone.

## Build

1. [ ] The fit in Swift (StrengthPresentation), checked against the numbers above.
2. [ ] A named run follows its painted line; the fit places only what has no name.
3. [ ] The ski day page: "Trail map" beside the map and 3D, zoomable, offline once fetched.
4. [ ] Live lifts and grooming with the time they were read; old news says so.
5. [ ] "You are here", with a circle as wide as the fit's error there.
6. [ ] Palisades, Heavenly, Kirkwood; then marking a new resort's lifts on the phone.

`scripts/resort-map/northstar.json` holds the marks, as fractions of the page. The picture
itself is fetched by the phone and is not in this public repository. Tracks stay
owner-only, as everywhere (ST-178).
