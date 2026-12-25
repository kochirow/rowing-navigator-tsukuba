# /// script
# requires-python = ">=3.11"
# dependencies = ["mapbox-vector-tile==2.3.0", "shapely==2.2.0"]
# ///
"""Build the display-only, near-field building layer from the GSI Z16 tiles.

uv run --script tool/river_scene/build_river_footprints.py --cache-dir build/gsi-tiles
Reuses the same source tiles, projection and land mask as build_river_landscape.
国土地理院ベクトルタイル提供実験（https://maps.gsi.go.jp/development/vt.html）を加工。
"""

import argparse
import json
import struct
from collections import defaultdict
from pathlib import Path

from build_river_landscape import ASSETS, Area, collect, parts
from shapely import LineString, Polygon, box, union_all

GRID = 128
CORRIDOR = 200


def buildings(area, channels, water, cache):
    by_class = collect(area, cache, layers={"building": None})
    # Rejoin adjacent tiles before testing area or distance. Keep all vertices
    # and courtyards, snapping only to the 1 cm storage grid.
    for features in by_class.values():
        group = [
            g for g, _ in features
            if "Polygon" in g.geom_type and g.distance(channels) <= CORRIDOR
        ]
        for p in parts(union_all(group, grid_size=0.01), "Polygon"):
            if p.area < 12 or p.distance(channels) > CORRIDOR:
                continue
            if area.region.contains(p) and p.intersection(water).area <= 0.01:
                if not p.is_valid:
                    raise ValueError("invalid footprint")
                yield p


def encode(area, polygons):
    blocks = defaultdict(list)
    for index, p in enumerate(polygons):
        left, bottom, right, top = p.bounds
        key = int((left + right) / 2 // GRID), int((bottom + top) / 2 // GRID)
        blocks[key].append((index, p))
    header = struct.pack(
        "<4sI4dHH", b"RFT2", len(polygons), area.west, area.south,
        area.sx, area.sy, GRID, len(blocks),
    )
    directory, payload = bytearray(), bytearray()
    for (ix, iy), items in sorted(blocks.items()):
        directory.extend(struct.pack("<BBHI", ix, iy, len(items), len(payload)))
        cx, cy = (ix + 0.5) * GRID, (iy + 0.5) * GRID
        for index, polygon in items:
            rings = [polygon.exterior, *polygon.interiors]
            payload.extend(struct.pack("<HB", index, len(rings)))
            for ring in rings:
                payload.extend(struct.pack("<H", len(ring.coords) - 1))
                for x, y in ring.coords[:-1]:
                    u, v = round((x - cx) * 100), round((y - cy) * 100)
                    if abs(cx + u / 100 - x) > 1e-6 or abs(cy + v / 100 - y) > 1e-6:
                        raise ValueError("footprint outside the centimetre grid")
                    payload.extend(struct.pack("<hh", u, v))
    return header + directory + payload


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache-dir", type=Path)
    args = parser.parse_args()
    profile = json.loads(
        (ASSETS / "sakuragawa_obstacles.json").read_text(encoding="utf-8")
    )
    area = Area(profile)
    channels = union_all([
        LineString([area.xy(p["lng"], p["lat"]) for p in route["points"]])
        for route in profile["channelCenterlines"]
    ])
    scene = json.loads((ASSETS / "river_landscape.json").read_text(encoding="utf-8"))
    if scene["bounds"] != area.bounds:
        raise ValueError("regenerate river_landscape.json for this course first")

    def local(ring):
        return [area.xy(lon, lat) for lon, lat in ring]

    land = union_all([
        Polygon(local(rings[0]), [local(r) for r in rings[1:]])
        for rings in scene["land"]
    ], grid_size=0.001)
    water = box(*land.bounds).difference(land)

    def order(p):
        center = p.centroid
        return round(center.x / GRID), round(center.y / GRID), center.x

    rows = sorted(buildings(area, channels, water, args.cache_dir), key=order)
    if not rows:
        raise ValueError("building layer missing")
    out = ASSETS / "river_footprints.bin"
    out.write_bytes(encode(area, rows))
    print(out.name, len(rows), "polygons,", out.stat().st_size, "bytes")


if __name__ == "__main__":
    main()
