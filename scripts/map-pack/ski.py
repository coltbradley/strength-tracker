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
import unicodedata

LIFTS = {"cable_car", "chair_lift", "drag_lift", "gondola", "j-bar", "magic_carpet", "mixed_lift", "platter", "rope_tow", "t-bar", "funicular"}
# OpenStreetMap's own grades. Which colour one is depends on the country, so the phone decides.
GRADES = {"novice", "easy", "intermediate", "advanced", "expert", "freeride", "extreme"}
# Not there to ride: a flag of its own (abandoned=yes), before the tag it switches
# off (disused:aerialway=...), or as a status. abandoned:highway is only the road.
GONE = {"abandoned", "disused", "closed", "planned", "proposed", "construction", "demolished", "dismantled", "razed", "removed"}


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


def gone(tags):
    for key, value in tags.items():
        first, _, rest = key.partition(":")
        if first in GONE and value != "no" and (not rest or rest.startswith(("aerialway", "piste"))):
            return True
        if key in ("status", "piste:status", "aerialway:status", "operational_status") and value in GONE:
            return True
    return False


def latin(text):
    return all("LATIN" in unicodedata.name(c, "") for c in text if c.isalpha())


def called(primary, names):
    """name, in Latin letters when the map has one, and name_local when that is another name.

    `names` are by language: English first, then any other in Latin letters."""
    primary = clean(primary)
    if not primary or latin(primary):
        return {"name": primary, "name_local": None}
    others = [clean(names[k]) for k in sorted(names, key=lambda k: (k != "en", k))]
    name = next((n for n in others if n and latin(n)), None)
    return {"name": name or primary, "name_local": primary if name else None}


def common(row):
    return dict((row["names"] or {}).get("common") or [])


def lift(row):
    if row["class"] not in LIFTS or gone(dict(row["source_tags"] or [])):
        return None
    return {"layer": "lifts", **called((row["names"] or {}).get("primary"), common(row)), "kind": row["class"]}


def piste(row):
    tags = dict(row["source_tags"] or [])
    if "downhill" not in re.split(r"\s*;\s*", tags.get("piste:type", "")) or tags.get("area") == "yes" or gone(tags):
        return None
    # A piste along a road has the road's name and number unless it says its own.
    road = "highway" in tags
    primary = tags.get("piste:name") or (None if road else (row["names"] or {}).get("primary"))
    names = {**({} if road else common(row)), **{k[len("piste:name:"):]: v for k, v in tags.items() if k.startswith("piste:name:")}}
    grade = tags.get("piste:difficulty")
    return {"layer": "pistes", **called(primary, names), "ref": clean(tags.get("piste:ref") or (None if road else tags.get("ref"))),
            "difficulty": grade if grade in GRADES else None, "grooming": clean(tags.get("piste:grooming"))}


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
