#!/usr/bin/env python3
"""Compare two FIT files of the same activity, field by field (ST-104).

Usage (no global install needed):
    uv run --with fitdecode scripts/fit-diff.py ORIGINAL.fit API_COPY.fit

ORIGINAL is the watch's own file (USB or Garmin Connect "Export Original").
API_COPY is the same activity as a third party receives it (Garmin API, or
intervals.icu's stored copy). The report answers: which messages, fields and
developer fields the copy lost, and whether the values we rely on still match.
Read-only; it never modifies either file.
"""

from __future__ import annotations

import statistics
import sys
from collections import Counter, defaultdict

import fitdecode

# Values the adaptive training spec depends on (section 13).
KEY_RECORD_FIELDS = [
    "heart_rate", "enhanced_speed", "speed", "cadence", "power",
    "stance_time", "stance_time_balance", "vertical_oscillation",
    "vertical_ratio", "step_length", "enhanced_altitude", "altitude",
    "temperature", "distance", "position_lat", "position_long",
]
KEY_SESSION_FIELDS = [
    "total_ascent", "total_descent", "avg_temperature", "max_temperature",
    "avg_power", "normalized_power", "total_timer_time", "total_distance",
    "avg_heart_rate", "sport", "sub_sport",
]
WATCHED_MESSAGES = {
    0: "file_id", 18: "session", 19: "lap", 20: "record", 21: "event",
    23: "device_info", 26: "workout", 27: "workout_step",
    140: "activity_metrics (undocumented)", 206: "field_description",
    207: "developer_data_id",
}


def read(path: str) -> dict:
    counts: Counter = Counter()
    names: dict[int, str] = {}
    fields: dict[str, set] = defaultdict(set)
    dev_fields: dict[str, set] = defaultdict(set)
    values: dict[str, dict[str, list]] = defaultdict(lambda: defaultdict(list))
    file_id: dict = {}
    header = None
    with fitdecode.FitReader(path, check_crc=fitdecode.CrcCheck.WARN) as fit:
        for frame in fit:
            if isinstance(frame, fitdecode.FitHeader):
                header = (frame.proto_ver, frame.profile_ver)
                continue
            if not isinstance(frame, fitdecode.FitDataMessage):
                continue
            num = frame.global_mesg_num
            counts[num] += 1
            names[num] = frame.name
            for fd in frame.fields:
                is_dev = getattr(fd.field_def, "dev_data_index", None) is not None
                (dev_fields if is_dev else fields)[frame.name].add(fd.name)
                if fd.value is None:
                    continue
                if frame.name == "file_id":
                    file_id[fd.name] = fd.value
                if frame.name in ("record", "session", "lap") or is_dev:
                    key = f"{frame.name}.{fd.name}" + (" [dev]" if is_dev else "")
                    values[frame.name][key].append(fd.value)
    return {
        "path": path, "header": header, "counts": counts, "names": names,
        "fields": fields, "dev_fields": dev_fields, "values": values,
        "file_id": file_id,
    }


def summarize(vals: list) -> str:
    nums = [v for v in vals if isinstance(v, (int, float))]
    if not nums:
        return f"{len(vals)} values (non-numeric)"
    return (f"n={len(nums)} mean={statistics.fmean(nums):.3f} "
            f"min={min(nums):.3f} max={max(nums):.3f}")


def main(a_path: str, b_path: str) -> int:
    a, b = read(a_path), read(b_path)
    print(f"A (original): {a_path}\nB (copy):     {b_path}\n")

    print("== file_id and protocol ==")
    print(f"A header (protocol, profile): {a['header']}  B: {b['header']}")
    for k in sorted(set(a["file_id"]) | set(b["file_id"])):
        va, vb = a["file_id"].get(k), b["file_id"].get(k)
        mark = "" if va == vb else "   <-- differs"
        print(f"  {k}: A={va} B={vb}{mark}")
    same = (a["file_id"].get("serial_number") == b["file_id"].get("serial_number")
            and a["file_id"].get("time_created") == b["file_id"].get("time_created"))
    print(f"  match key (serial_number + time_created) preserved: {same}\n")

    print("== message counts ==")
    nums = sorted(set(a["counts"]) | set(b["counts"]))
    for n in nums:
        name = a["names"].get(n) or b["names"].get(n)
        ca, cb = a["counts"].get(n, 0), b["counts"].get(n, 0)
        watched = "*" if n in WATCHED_MESSAGES else " "
        mark = "" if ca == cb else ("   <-- MISSING in B" if cb == 0 else "   <-- differs")
        print(f" {watched}{n:>5} {name:<28} A={ca:<6} B={cb:<6}{mark}")
    print()

    print("== fields present (A minus B = lost in the copy) ==")
    for msg in sorted(set(a["fields"]) | set(b["fields"])):
        lost = a["fields"].get(msg, set()) - b["fields"].get(msg, set())
        added = b["fields"].get(msg, set()) - a["fields"].get(msg, set())
        if lost or added:
            print(f"  {msg}: lost={sorted(lost) or '-'} added={sorted(added) or '-'}")
    print()

    print("== developer fields (Stryd and other Connect IQ) ==")
    for msg in sorted(set(a["dev_fields"]) | set(b["dev_fields"])):
        da, db = a["dev_fields"].get(msg, set()), b["dev_fields"].get(msg, set())
        print(f"  {msg}: A={sorted(da)}\n  {' ' * len(msg)}  B={sorted(db)}")
    if not a["dev_fields"] and not b["dev_fields"]:
        print("  none in either file (use a run recorded with Stryd to test this)")
    print()

    print("== key values ==")
    for msg, keys in (("record", KEY_RECORD_FIELDS), ("session", KEY_SESSION_FIELDS)):
        for f in keys:
            key = f"{msg}.{f}"
            va, vb = a["values"][msg].get(key), b["values"][msg].get(key)
            if va is None and vb is None:
                continue
            sa = summarize(va) if va else "ABSENT"
            sb = summarize(vb) if vb else "ABSENT"
            mark = "" if sa == sb else "   <-- differs"
            print(f"  {key}\n    A: {sa}\n    B: {sb}{mark}")
    for key in sorted(set(a["values"]["record"]) | set(b["values"]["record"])):
        if key.endswith("[dev]"):
            va, vb = a["values"]["record"].get(key), b["values"]["record"].get(key)
            print(f"  {key}\n    A: {summarize(va) if va else 'ABSENT'}\n"
                  f"    B: {summarize(vb) if vb else 'ABSENT'}")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
