---
status: active
branch: feat/build-17 (archive notes: docs/archive-resort-maps)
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

## The better answer: our own, in the painted style

The owner asked for the look of a classic resort map, the resort's picture only where it is
good, hills that hide what is behind them, stylised rather than real, and air that fades the
distance. The archived Python prototype draws that from heights, lifts and runs in about 15 seconds a
picture. A track lands on its run because both use one projection; no matching is needed, and
it works for any resort with mapped runs.

- Seen from the resort's foot, turned 15 degrees: from straight north, hills hid 62% of
  Promised Land Express and 45% of Backside Express; turned, no lift is hidden. The angle is
  chosen by counting what can be seen. What a hill does hide is not drawn.
- Four styles from one scene: Painted, Golden hour, Poster, Frost. The owner picks.
- Woods have a dark floor, so no snow shows between trees and the pistes stay clean:
  `contrast.py` measures piste against woods at 5.5 to 1 (Painted), 6.1 (Poster), 4.8 (Golden
  hour) and 3.2 (Frost), at a phone's size.
- Not tested: a resort other than Northstar, a real track, a phone's screen.

## Build

The phone paints any resort itself from the map it already fetches (docs/decisions.md,
2026-12-28), so nothing is made or published per resort. The owner picked Golden hour and Frost.

1. [x] The painter on the phone (`StrengthPresentation/Painted`). Looked at for Northstar,
       Niseko, Chamonix and Grands Montets; ground, view and picture took 2 to 6 seconds on a
       Linux machine. Not measured on a phone.
2. [x] The ski day page and full screen: "Trail map" beside 2D and 3D, zoomable, offline; the
       day drawn on it, hidden where a hill hides it.
3. [x] Lifts that never look like runs, on the painted map, the flat map and in 3D.
4. [ ] Live lifts, waits and grooming with the time they were read; old news says so.
5. [ ] "You are here".
6. [ ] The resort's own picture as a second choice, only where the match is good.

The [Python painter and Northstar reference points](https://github.com/coltbradley/strength-tracker/tree/archive/feat/resort-maps/scripts/resort-map)
are preserved in the tag `archive/feat/resort-maps`. The resort's picture is not in this public repository. Tracks stay
owner-only (ST-178).
