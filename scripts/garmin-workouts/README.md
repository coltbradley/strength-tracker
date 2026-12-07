# Garmin workouts over USB (ST-99, first slice)

Structured run workouts as data -> a FIT workout file -> the owner's Garmin over
USB from the Mac, with receipts that claim only what was proven.

| File | What |
| --- | --- |
| `fit-workout.mjs` | Pure encoder, no dependencies: validates a workout and writes FIT bytes. The Swift Mac app ports this. |
| `check_fit_workout.py` | Decodes a `.fit` with fitdecode (independent of the encoder, CRCs checked) and asserts every step and target matches the JSON. |
| `deliver.mjs` | Encode, check, copy into `/GARMIN/Workouts` over MTP, read back, byte-compare, re-check. |
| `examples/` | One pace workout and one HR workout (the slice's exit). |

## Use

Needs libmtp (`brew install libmtp`) and uv (`brew install uv`). Quit Garmin
Express and Android File Transfer first; they hold the MTP session.

```bash
node scripts/garmin-workouts/deliver.mjs scripts/garmin-workouts/examples/pace-intervals.json
node scripts/garmin-workouts/deliver.mjs WORKOUT.json --dry-run     # encode + check only
uv run --with fitdecode python3 -I scripts/garmin-workouts/check_fit_workout.py WORKOUT.json FILE.fit
node --test scripts/garmin-workouts/*.test.mjs
```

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

- **"Copied to your watch"**: printed only after the file is listed in
  `/GARMIN/Workouts` and the bytes read back from the device equal the bytes
  sent, and the read-back decodes with every target intact.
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
