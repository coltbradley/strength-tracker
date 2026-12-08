# Garmin workouts, courses and maps over USB (ST-99, ST-115)

Structured run workouts as data -> a FIT workout file -> the owner's Garmin over
USB from the Mac, with receipts that claim only what was proven.

| File | What |
| --- | --- |
| `fit-workout.mjs` | Pure encoder, no dependencies: validates a workout and writes FIT bytes. The Swift Mac app ports this. |
| `check_fit_workout.py` | Decodes a `.fit` with fitdecode (independent of the encoder, CRCs checked) and asserts every step and target matches the JSON. |
| `deliver.mjs` | Encode, check, copy into `/GARMIN/Workouts` over MTP, read back, byte-compare, re-check. |
| `fit-writer.mjs` | The shared FIT binary writer (header, definitions, CRC). |
| `gpx.mjs` | GPX 1.0/1.1 reader: track or route points with elevation, and waypoints. |
| `fit-course.mjs` | Pure course encoder: route + course points -> FIT course (file type 6). |
| `pace-plan.mjs` | Elevation-adjusted split plan (Minetti 2002 cost of grade, descent floor). |
| `check_fit_course.py` | Decodes a course with fitdecode; checks it against the manifest AND the GPX itself. |
| `course.mjs` | GPX -> course -> check -> copy into `/GARMIN/Courses` -> read-back. |
| `maps.mjs` | Copy a Garmin `.img` map into `/GARMIN` with space check and SHA-256 read-back; `--survey`. |
| `examples/` | One pace and one HR workout, and a synthetic 12 km hill loop GPX (not a real trail). |
| `check_fit_*.py.lock` | uv script lockfiles: fitdecode pinned to a version and its sha256 (ST-183). |

## Use

Needs libmtp (`brew install libmtp`) and uv (`brew install uv`). Quit Garmin
Express and Android File Transfer first; they hold the MTP session.

The checkers run as `uv run --locked --script`: fitdecode's version is pinned
in each checker's `# /// script` block and its artifacts' sha256 in the
`.lock` beside it, and uv refuses a missing or stale lock. To bump fitdecode,
change the pin in both checkers, run `uv lock --script` on each, and check the
new sha256 against PyPI.

```bash
node scripts/garmin-workouts/deliver.mjs scripts/garmin-workouts/examples/pace-intervals.json
node scripts/garmin-workouts/deliver.mjs WORKOUT.json --dry-run     # encode + check only
uv run --locked --script scripts/garmin-workouts/check_fit_workout.py WORKOUT.json FILE.fit
node --test scripts/garmin-workouts/*.test.mjs
```

```bash
node scripts/garmin-workouts/course.mjs RACE.gpx --goal-time 2:45:00 --split-points --points aid.json
node scripts/garmin-workouts/course.mjs RACE.gpx --dry-run           # encode + check only
node scripts/garmin-workouts/maps.mjs --survey                       # free space and maps on the watch
node scripts/garmin-workouts/maps.mjs AREA.img --as ST_Area.img --dry-run
```

## Courses

- Records carry position, `enhanced_altitude`, distance and a time. The layout
  mirrors Garmin Connect's own course files on the watch: course points before
  records, capabilities 3. Up to 10,000 records (thinned evenly; distances stay
  the full GPX's).
- **Course points** come from GPX `<wpt>`s, snapped to the nearest route point
  (refused beyond 250 m: give `distance_km` instead), or from `--points`
  JSON: `[{"name": "Aid 3", "type": "aid_station", "distance_km": 31.2}]`.
  Types are FIT `course_point` values (aid_station, water, food, summit,
  checkpoint, toilet, first_aid, ...), guessed from GPX `<type>`/`<sym>`/name
  words. Names are cut to 15 characters (a conservative guess at the display
  limit) and the cut is reported.
- **Times:** with `--goal-time`, the record times follow the elevation-adjusted
  plan; otherwise a constant pace (`--pace`, default 7:00/km).
- `--split-points` adds a course point at each split start named
  `K5 6:12`: split 5's target pace, which the watch announces as you approach.

## PacePro

PacePro plans live on the watch as `/GARMIN/PaceBands/*_bandN.fit`: FIT file
type 56 with undocumented messages 310 and 311. The FIT SDK does not describe
them, so this module does not write them (see `docs/decisions.md`, 2026-12-07).
The supported route: put the course on the watch with `course.mjs`, then on
the watch create a PacePro plan from it (the Fenix 7 manual's "Creating a
PacePro Plan on Your Watch"). Our own plan travels as the split course points
and the course's record times.

## Maps

Garmin's map tiles live directly in `/GARMIN` as `.img` files (on the owner's
Fenix 7 Pro: 19 files, 12.7 GB, plus `gmaptz.img`, `gmapbmap.img`).
`maps.mjs` checks the IMG signature (`DSKIMG` at 0x10, `GARMIN` at 0x41), free
space against the map plus a reserve (default 512 MB), and name collisions,
copies, then compares SHA-256 of a full read-back. It downloads nothing.

## Workout shape

```json
{
  "name": "5x1k @ 4:10-4:20",
  "target": "pace",
  "steps": [
    { "kind": "warmup", "duration": { "time_s": 900 } },
    { "repeat": 5, "steps": [
      { "kind": "interval", "duration": { "distance_m": 1000 }, "target": { "pace_s_per_km": [260, 250] } },
      { "kind": "recovery", "duration": { "time_s": 120 } }
    ] },
    { "kind": "cooldown", "duration": { "time_s": 600 } }
  ]
}
```

- `target` is the workout's ONE target type: `pace` (`pace_s_per_km`), `hr`
  (`bpm`), or `power` (`watts`, refused unless `--allow-power`). A step with no
  `target` is an open step.
- `kind`: warmup, interval, active, recovery, rest, cooldown.
- `duration`: exactly one of `time_s` or `distance_m`.
- `repeat` (2-99) wraps steps; repeats do not nest.
- Targets are absolute. Zone references resolve upstream (ST-97, ST-98).

## Encoding (FIT SDK profile, checked against Garmin Connect's own files)

| Value | Raw |
| --- | --- |
| HR target | type 1, target_value 0, custom low/high = bpm + 100 |
| Pace target | type 0 (speed), custom low/high = mm/s = round(1e6 / s_per_km); low is the slower pace |
| Power target | type 4, custom low/high = watts + 1000 (off by default) |
| Time / distance | duration_type 0 in ms / duration_type 1 in cm |
| Repeat | duration_type 6, duration_value = first repeated step index, target_value = times through |
| Interval step | intensity 0 (active), as Garmin Connect writes it |

The file is FIT protocol 1.0, profile 21.94, `manufacturer` 255 (development),
one local message type redefined as layouts change, as Garmin Connect does.

## Receipts

- **"Copied to your watch"**: printed only after the file is listed in its
  folder (`/GARMIN/Workouts`, `/GARMIN/Courses`, `/GARMIN`) and the bytes read
  back from the device equal the bytes sent, and (for workouts and courses)
  the read-back decodes with every target, record and course point intact.
- On the next disconnect the watch imports a workout and renames the file
  after the workout name (seen 2026-12-07: `ST_5x1k_@_4_10-4_20_workout.fit`,
  bytes unchanged). That shows it accepted the file, not that it displays the
  targets.
- It does not prove the watch imported the workout or displays its targets.
  That is the owner checking Training > Workouts, then (**"On your watch"**,
  not built yet) the completed run's FIT `workout_step` messages.
- Anything else prints `NOT copied to your watch:` and the exact reason.
- It never deletes, overwrites or renames a file on the watch. The same name
  with identical bytes reports "Already on your watch"; with different bytes it
  refuses. Each run stamps a new creation time, so re-sending a workout under
  the same name is refused; rename it.

## Gotcha

`mtp-sendfile LOCAL REMOTE` takes the destination **folder** as `REMOTE`; the
device filename is the local basename. Given a file path it prints "Parent
folder could not be found, skipping" and **exits 0**. `deliver.mjs` reads that
output and, regardless, proves arrival by listing and read-back.
