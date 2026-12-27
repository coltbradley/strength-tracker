"""The ski lifts and downhill pistes inside a box, as GeoJSON on stdout.

    python3 scripts/map-pack/ski.py west south east north [release]

OpenStreetMap's, read from Overture Maps' open copy of it on S3 (base theme,
ODbL): the Protomaps build that the streets come from drops chair lifts and
pistes. Only the rows inside the box are fetched. Without a release, the newest;
Overture keeps each for about two months. Nothing found is an empty collection.
Needs pyarrow (pip install pyarrow==27.0.0).
"""

import json
import os
import re
import struct
import sys

LIFTS = {"cable_car", "chair_lift", "drag_lift", "gondola", "j-bar", "magic_carpet", "mixed_lift", "platter", "rope_tow", "t-bar", "funicular"}
# OpenStreetMap's six grades as the four on a trail sign in North America.
DIFFICULTY = {"novice": "easy", "easy": "easy", "intermediate": "intermediate", "advanced": "advanced",
              "expert": "expert", "extreme": "expert", "freeride": "expert"}


def lines(wkb, at=0):
    """The lines of a flat WKB LineString or MultiLineString; [] for a point or an area."""
    order = "<" if wkb[at] == 1 else ">"
    kind, count = struct.unpack_from(order + "II", wkb, at + 1)
    at += 9
    if kind == 2:
        return [[struct.unpack_from(order + "dd", wkb, at + i * 16) for i in range(count)]]
    out = []
    for _ in range(count if kind == 5 else 0):
        out += lines(wkb, at)
        at += 9 + 16 * len(out[-1])
    return out


def clean(text):
    """One line, or None: the name is somebody else's words."""
    return re.sub(r"\s+", " ", text or "").strip()[:80] or None


def lift(row):
    if row["class"] not in LIFTS:
        return None
    return {"layer": "lifts", "name": clean((row["names"] or {}).get("primary")), "kind": row["class"]}


def piste(row):
    tags = dict(row["source_tags"] or [])
    if "downhill" not in re.split(r"\s*;\s*", tags.get("piste:type", "")) or tags.get("area") == "yes":
        return None
    name = clean(tags.get("piste:name") or (None if "highway" in tags else (row["names"] or {}).get("primary")))
    return {"layer": "pistes", "name": name, "difficulty": DIFFICULTY.get(tags.get("piste:difficulty")), "grooming": clean(tags.get("piste:grooming"))}


def main(west, south, east, north, release=None):
    import pyarrow.compute as pc
    import pyarrow.dataset as ds
    import pyarrow.fs as fs

    s3 = fs.S3FileSystem(anonymous=True, region="us-west-2", proxy_options=os.environ.get("HTTPS_PROXY"),
                         tls_ca_file_path=os.environ.get("SSL_CERT_FILE"))
    if not release:
        release = max(f.base_name for f in s3.get_file_info(fs.FileSelector("overturemaps-us-west-2/release")) if re.match(r"\d{4}-", f.base_name))
    box = lambda side: pc.field("bbox", side)
    inside = (box("xmin") <= east) & (box("xmax") >= west) & (box("ymin") <= north) & (box("ymax") >= south)
    features = []
    for kind, subtype, read in (("infrastructure", "aerialway", lift), ("land_use", "winter_sports", piste)):
        table = ds.dataset(f"overturemaps-us-west-2/release/{release}/theme=base/type={kind}", filesystem=s3, format="parquet")
        for row in table.to_table(filter=inside & (pc.field("subtype") == subtype), columns=["geometry", "class", "names", "source_tags"]).to_pylist():
            properties = read(row)
            for line in lines(row["geometry"]) if properties else []:
                features.append({"type": "Feature", "properties": properties, "geometry": {"type": "LineString", "coordinates": line}})
    json.dump({"type": "FeatureCollection", "release": release, "features": features}, sys.stdout)


if __name__ == "__main__":
    main(*map(float, sys.argv[1:5]), *sys.argv[5:6])
