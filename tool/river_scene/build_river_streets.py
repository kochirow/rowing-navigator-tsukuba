# /// script
# requires-python = ">=3.11"
# dependencies = ["mapbox-vector-tile==2.3.0", "shapely==2.2.0"]
# ///
"""桜川・霞ヶ浦の景観用道路を地理院ベクトルタイル提供実験から作る。

uv run --script tool/river_scene/build_river_streets.py --cache-dir build/gsi-tiles
https://maps.gsi.go.jp/help/pdf/vector/dataspec.pdf#page=6
"""

import argparse
import json
import math
import struct
from collections import defaultdict
from pathlib import Path

from build_river_landscape import ASSETS, Area, collect, parts
from shapely import LineString, Polygon, box, line_merge, set_precision, union_all

GRID = 96
CORRIDOR = 200
# Width がない道路には、補助橋面と同じ幅員区分別の表示幅（m）を使う。
WIDTHS = (2, 4, 9, 16, 22)


def streets(area, channels, scene, cache):
    def layer(key):
        def ring(points):
            return [area.xy(*p) for p in points]

        return union_all(
            [
                Polygon(ring(outer), [ring(hole) for hole in holes])
                for outer, *holes in scene[key]
            ],
            grid_size=0.001,
        )

    # 登録護岸の法面が岸から11 m。湿地、護岸面、橋と水域を道路面から除く。
    excluded = union_all(
        [
            area.banks.buffer(11.1),
            area.decks,
            layer("wetlands"),
            layer("embankments"),
            *[Polygon([area.xy(*p) for p in ring]) for ring in scene["bridges"]],
        ],
        grid_size=0.001,
    )
    ground = layer("land").intersection(channels.buffer(CORRIDOR)).difference(excluded)
    # 2701 は通常の地上道路。橋・高架・トンネルは別コード。
    roads = collect(area, cache, layers={"road": (2701,)})[2701]
    axes = defaultdict(list)
    for geometry, props in roads:
        if geometry.distance(channels) > CORRIDOR + 15:
            continue
        width = props.get("Width") or WIDTHS[props["rnkWidth"]]
        axes[width].append(geometry)
    strips = []
    for width, lines in axes.items():
        merged = line_merge(union_all(lines, grid_size=0.01))
        strips.append(merged.simplify(0.4).buffer(width / 2, quad_segs=2))
    # 境界から3cm控えて、1cm単位に丸めた後も道路全面が陸地に収まるようにする。
    shape = union_all(strips).simplify(0.25).intersection(ground.buffer(-0.03))
    shape = set_precision(shape, 0.01)
    if shape.is_empty or not ground.covers(shape):
        raise ValueError("沿岸道路の陸域判定に失敗")
    return shape


def encode(area, roads):
    payload = bytearray()
    count = 0
    for ix in range(math.ceil(area.width / GRID)):
        for iy in range(math.ceil(area.height / GRID)):
            x, y = ix * GRID, iy * GRID
            cell = box(x, y, x + GRID, y + GRID)
            if not roads.intersects(cell):
                continue
            polygons = roads.intersection(cell)
            rings = [
                r
                for p in parts(polygons, "Polygon")
                if p.area >= 1
                for r in (p.exterior, *p.interiors)
            ]
            if not rings:
                continue
            count += 1
            payload.extend(struct.pack("<BBH", ix, iy, len(rings)))
            for ring in rings:
                points = ring.segmentize(30).coords[:-1]
                payload.extend(struct.pack("<H", len(points)))
                for a, b in points:
                    payload.extend(
                        struct.pack("<HH", round((a - x) * 100), round((b - y) * 100))
                    )
    header = struct.pack(
        "<4s4dHH", b"RST1", area.west, area.south, area.sx, area.sy, GRID, count
    )
    return header + payload


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache-dir", type=Path)
    args = parser.parse_args()
    profile = json.loads(
        (ASSETS / "sakuragawa_obstacles.json").read_text(encoding="utf-8")
    )
    area = Area(profile)
    channels = union_all(
        [
            LineString([area.xy(p["lng"], p["lat"]) for p in route["points"]])
            for route in profile["channelCenterlines"]
        ]
    )
    scene = json.loads((ASSETS / "river_landscape.json").read_text(encoding="utf-8"))
    if scene["bounds"] != area.bounds:
        raise ValueError("航路と陸域データの収録範囲が異なります")
    roads = streets(area, channels, scene, args.cache_dir)
    out = ASSETS / "river_streets.bin"
    out.write_bytes(encode(area, roads))
    print(out.name, round(roads.area), "m²,", out.stat().st_size, "bytes")


if __name__ == "__main__":
    main()
