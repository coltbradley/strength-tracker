#!/usr/bin/env python3
# /// script
# requires-python = ">=3.9"
# dependencies = ["fitdecode==0.11.0"]
# ///
# Pinned with hashes in the lockfile beside this file (audit D-12): run it as
# `uv run --locked --script`, which refuses a stale or missing lock and checks
# every downloaded artifact against the lock's sha256.
"""Round-trip check for a FIT course file (ST-115).

Usage (no global install needed):
    uv run --locked --script scripts/garmin-workouts/check_fit_course.py ROUTE.gpx MANIFEST.json FILE.fit

Decodes FILE.fit with fitdecode (independent of our encoder, CRCs checked) and asserts:
  1. it is a course file (file_id type 6) with one course, one lap and timer
     start/stop events;
  2. every record and course point equals the encoder's manifest
     (MANIFEST.json, written by course.mjs) raw value for raw value;
  3. independently of the encoder, against the GPX itself:
     - every record position is a GPX point (to semicircle precision) and
       its enhanced_altitude is that point's <ele> (to the FIT 0.2 m step);
     - distances only grow, and the last one is within 0.5% of the GPX
       length computed here;
     - timestamps never go backwards;
     - every GPX waypoint is a course point with the same name, unless the
       manifest names it as shortened.

Exit 0 and prints "round-trip OK" only when everything matches. Read-only.
"""

from __future__ import annotations

import json
import math
import re
import sys

import fitdecode

SEMI = 2**31 / 180
R = 6371008.8


def gpx_points(xml: str) -> tuple[list[tuple[float, float, float | None]], list[str]]:
    xml = re.sub(r"<!--.*?-->", "", xml, flags=re.S)

    def points(tag: str):
        out = []
        for m in re.finditer(rf"<{tag}\b([^>]*?)(?:/>|>(.*?)</{tag}>)", xml, flags=re.S):
            lat = float(re.search(r'lat\s*=\s*["\']([^"\']+)', m.group(1)).group(1))
            lon = float(re.search(r'lon\s*=\s*["\']([^"\']+)', m.group(1)).group(1))
            body = m.group(2) or ""
            ele = re.search(r"<ele>([^<]*)</ele>", body)
            name = re.search(r"<name>(.*?)</name>", body, flags=re.S)
            out.append((lat, lon, float(ele.group(1)) if ele and ele.group(1).strip() else None,
                        unescape(name.group(1)) if name else None))
        return out

    trk = points("trkpt") or points("rtept")
    wpts = [n for (_, _, _, n) in points("wpt") if n]
    return [(a, b, e) for (a, b, e, _) in trk], wpts


def unescape(s: str) -> str:
    s = re.sub(r"<!\[CDATA\[(.*?)\]\]>", r"\1", s, flags=re.S)
    return (s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", '"')
             .replace("&apos;", "'").replace("&amp;", "&").strip())


def js_round(x: float) -> int:
    """JavaScript Math.round (half up), not Python's half-to-even."""
    return math.floor(x + 0.5)


def haversine(a, b) -> float:
    r = math.pi / 180
    dlat = (b[0] - a[0]) * r
    dlon = (b[1] - a[1]) * r
    h = math.sin(dlat / 2) ** 2 + math.cos(a[0] * r) * math.cos(b[0] * r) * math.sin(dlon / 2) ** 2
    return 2 * R * math.asin(min(1, math.sqrt(h)))


def decode(path: str) -> dict:
    found: dict = {}
    with fitdecode.FitReader(path, check_crc=fitdecode.CrcCheck.RAISE) as reader:
        for frame in reader:
            if isinstance(frame, fitdecode.FitDataMessage):
                found.setdefault(frame.name, []).append({f.def_num: f.raw_value for f in frame.fields})
    return found


def check(gpx_xml: str, manifest: dict, path: str) -> list[str]:
    errors: list[str] = []
    got = decode(path)
    if [m.get(0) for m in got.get("file_id", [])] != [6]:
        errors.append(f"file_id: expected one message with type 6 (course), got {got.get('file_id')}")
    if len(got.get("course", [])) != 1 or got["course"][0].get(5) != manifest["name"]:
        errors.append(f"course: expected one message named {manifest['name']!r}, got {got.get('course')}")
    if len(got.get("lap", [])) != 1:
        errors.append(f"lap: expected exactly one, got {len(got.get('lap', []))}")
    events = [(e.get(0), e.get(1)) for e in got.get("event", [])]
    if events != [(0, 0), (0, 9)]:
        errors.append(f"events: expected timer start then stop_disable_all, got {events}")

    # 2. against the manifest
    rec_fields = {"timestamp": 253, "position_lat": 0, "position_long": 1, "enhanced_altitude": 78, "distance": 5}
    cp_fields = {"message_index": 254, "timestamp": 1, "position_lat": 2, "position_long": 3,
                 "distance": 4, "type": 5, "name": 6}
    records = got.get("record", [])
    if len(records) != len(manifest["records"]):
        errors.append(f"records: expected {len(manifest['records'])}, got {len(records)}")
    for i, (want, have) in enumerate(zip(manifest["records"], records)):
        for k, num in rec_fields.items():
            if want.get(k) is not None and have.get(num) != want[k]:
                errors.append(f"record {i} {k}: expected {want[k]}, got {have.get(num)}")
                break
    cps = got.get("course_point", [])
    if len(cps) != len(manifest["course_points"]):
        errors.append(f"course points: expected {len(manifest['course_points'])}, got {len(cps)}")
    for i, (want, have) in enumerate(zip(manifest["course_points"], cps)):
        for k, num in cp_fields.items():
            if have.get(num) != want[k]:
                errors.append(f"course point {i} {k}: expected {want[k]!r}, got {have.get(num)!r}")
    lap = got.get("lap", [{}])[0]
    for k, num in {"total_distance": 9, "total_ascent": 21, "total_descent": 22}.items():
        if manifest["lap"].get(k) is not None and lap.get(num) != manifest["lap"][k]:
            errors.append(f"lap {k}: expected {manifest['lap'][k]}, got {lap.get(num)}")

    # 3. against the GPX, independently of the encoder
    pts, wpt_names = gpx_points(gpx_xml)
    # A GPX can repeat a position with different elevations, so keep them all.
    by_pos: dict = {}
    for (lat, lon, ele) in pts:
        by_pos.setdefault((js_round(lat * SEMI), js_round(lon * SEMI)), []).append(ele)
    for i, r in enumerate(records):
        key = (r.get(0), r.get(1))
        if key not in by_pos:
            errors.append(f"record {i} position {key} is not a GPX point")
            break
        eles = [e for e in by_pos[key] if e is not None]
        if eles and r.get(78) is not None and not any(abs((r[78] / 5 - 500) - e) <= 0.1 + 1e-9 for e in eles):
            errors.append(f"record {i} altitude {r[78] / 5 - 500:.1f} m, GPX says {eles} m")
            break
    dists = [r.get(5) for r in records]
    if any(b < a for a, b in zip(dists, dists[1:])):
        errors.append("record distances go backwards")
    times = [r.get(253) for r in records]
    if any(b < a for a, b in zip(times, times[1:])):
        errors.append("record timestamps go backwards")
    length = sum(haversine(a, b) for a, b in zip(pts, pts[1:]))
    if dists and abs(dists[-1] / 100 - length) > 0.005 * length:
        errors.append(f"course length {dists[-1] / 100:.0f} m, GPX length {length:.0f} m")
    shortened = {w.split('"')[1] for w in manifest.get("warnings", []) if "shortened" in w}
    names = {c.get(6) for c in cps}
    for n in wpt_names:
        if n not in names and n not in shortened:
            errors.append(f"GPX waypoint {n!r} is not a course point")
    return errors


def main(argv: list[str]) -> int:
    if len(argv) != 4:
        print(__doc__, file=sys.stderr)
        return 2
    with open(argv[1], encoding="utf-8") as fh:
        gpx = fh.read()
    with open(argv[2], encoding="utf-8") as fh:
        manifest = json.load(fh)
    try:
        errors = check(gpx, manifest, argv[3])
    except Exception as exc:  # decode failure, bad CRC, truncated file
        print(f"round-trip FAILED: could not decode {argv[3]}: {exc}", file=sys.stderr)
        return 1
    if errors:
        print("round-trip FAILED:", file=sys.stderr)
        for e in errors[:30]:
            print(f"  - {e}", file=sys.stderr)
        return 1
    print(f"round-trip OK: {len(manifest['records'])} records, {len(manifest['course_points'])} course points, "
          f"{manifest['distance_m'] / 1000:.2f} km, +{manifest['ascent_m']} m / -{manifest['descent_m']} m")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
