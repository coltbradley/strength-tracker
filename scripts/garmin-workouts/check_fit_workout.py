#!/usr/bin/env python3
# /// script
# requires-python = ">=3.9"
# dependencies = ["fitdecode==0.11.0"]
# ///
# Pinned with hashes in the lockfile beside this file (audit D-12): run it as
# `uv run --locked --script`, which refuses a stale or missing lock and checks
# every downloaded artifact against the lock's sha256.
"""Round-trip check for a FIT workout file against its workout JSON (ST-99).

Usage (no global install needed):
    uv run --locked --script scripts/garmin-workouts/check_fit_workout.py WORKOUT.json FILE.fit

Decodes FILE.fit with fitdecode (an implementation independent of our encoder,
CRCs checked) and asserts that every step and target in WORKOUT.json is in the
file with the FIT SDK's documented encoding. The expected values are computed
here from the JSON, not taken from the encoder, so the two have to agree:

  pace  -> speed target (type 0), custom low/high = round(1e6 / s_per_km) mm/s,
           low is the slower pace
  hr    -> heart-rate target (type 1), custom low/high = bpm + 100
  power -> power target (type 4), custom low/high = watts + 1000
  time  -> duration_type 0, ms;  distance -> duration_type 1, cm
  repeat -> duration_type 6, duration_value = first step index, target_value = count

Exit 0 and prints "round-trip OK" only when everything matches. Read-only.
"""

from __future__ import annotations

import json
import sys

import fitdecode

INTENSITY = {"warmup": 2, "interval": 0, "active": 0, "recovery": 4, "rest": 1, "cooldown": 3}


def expected_steps(workout: dict) -> list[dict]:
    out: list[dict] = []

    def target(step: dict) -> dict:
        t = step.get("target")
        if t is None:
            return {3: 2, 4: 0}
        kind = workout["target"]
        if kind == "pace":
            slow, fast = max(t["pace_s_per_km"]), min(t["pace_s_per_km"])
            return {3: 0, 4: 0, 5: round(1e6 / slow), 6: round(1e6 / fast)}
        if kind == "hr":
            lo, hi = t["bpm"]
            return {3: 1, 4: 0, 5: lo + 100, 6: hi + 100}
        if kind == "power":
            lo, hi = t["watts"]
            return {3: 4, 4: 0, 5: lo + 1000, 6: hi + 1000}
        raise ValueError(kind)

    def duration(step: dict) -> dict:
        d = step["duration"]
        if "time_s" in d:
            return {1: 0, 2: round(d["time_s"] * 1000)}
        return {1: 1, 2: round(d["distance_m"] * 100)}

    def leaf(step: dict) -> dict:
        e = {**duration(step), **target(step), 7: INTENSITY[step["kind"]]}
        if "name" in step:
            e[0] = step["name"]
        if "notes" in step:
            e[8] = step["notes"]
        return e

    for item in workout["steps"]:
        if "repeat" in item:
            first = len(out)
            for child in item["steps"]:
                out.append(leaf(child))
            out.append({1: 6, 2: first, 4: item["repeat"]})
        else:
            out.append(leaf(item))
    for i, e in enumerate(out):
        e[254] = i
    return out


def decode(path: str) -> dict:
    found: dict = {"file_id": [], "workout": [], "workout_step": [], "other": []}
    with fitdecode.FitReader(path, check_crc=fitdecode.CrcCheck.RAISE) as reader:
        for frame in reader:
            if isinstance(frame, fitdecode.FitDataMessage):
                raw = {f.def_num: f.raw_value for f in frame.fields}
                found.get(frame.name, found["other"]).append(raw)
    return found


def check(workout: dict, path: str) -> list[str]:
    errors: list[str] = []
    got = decode(path)
    if len(got["file_id"]) != 1 or got["file_id"][0].get(0) != 5:
        errors.append(f"file_id: expected one message with type 5 (workout), got {got['file_id']}")
    if len(got["workout"]) != 1:
        errors.append(f"workout: expected exactly one message, got {len(got['workout'])}")
    else:
        w = got["workout"][0]
        if w.get(8) != workout["name"]:
            errors.append(f"workout name: expected {workout['name']!r}, got {w.get(8)!r}")
        if w.get(4) != 1:
            errors.append(f"workout sport: expected 1 (running), got {w.get(4)}")
    want = expected_steps(workout)
    have = got["workout_step"]
    if got["workout"] and got["workout"][0].get(6) != len(want):
        errors.append(f"num_valid_steps: expected {len(want)}, got {got['workout'][0].get(6)}")
    if len(have) != len(want):
        errors.append(f"workout_step count: expected {len(want)}, got {len(have)}")
    for i, (w, h) in enumerate(zip(want, have)):
        for field, value in w.items():
            if h.get(field) != value:
                errors.append(f"step {i} field {field}: expected {value!r}, got {h.get(field)!r}")
        extra = {k: v for k, v in h.items() if k not in w and v is not None}
        if extra:
            errors.append(f"step {i}: unexpected fields {extra}")
    if got["other"]:
        errors.append(f"unexpected messages: {len(got['other'])}")
    return errors


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    with open(argv[1], encoding="utf-8") as fh:
        workout = json.load(fh)
    try:
        errors = check(workout, argv[2])
    except Exception as exc:  # decode failure, bad CRC, truncated file
        print(f"round-trip FAILED: could not decode {argv[2]}: {exc}", file=sys.stderr)
        return 1
    if errors:
        print("round-trip FAILED:", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1
    print(f"round-trip OK: {len(expected_steps(workout))} steps, every target and duration matches")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
