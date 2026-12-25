# /// script
# requires-python = ">=3.11"
# dependencies = ["mapbox-vector-tile==2.3.0", "shapely==2.2.0"]
# ///
"""Build the offline, display-only shoreline and structures.

uv run --script tool/river_scene/build_river_landscape.py
Use --cache-dir DIR to save the source tiles for repeatable offline builds.
Tile and feature definitions: https://maps.gsi.go.jp/help/pdf/vector/dataspec.pdf
"""

import argparse
import gzip
import json
import math
import time
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.request import urlopen

import mapbox_vector_tile
from shapely import (
    MultiPolygon,
    Point,
    Polygon,
    box,
    line_merge,
    make_valid,
    set_precision,
    union_all,
)
from shapely.affinity import affine_transform
from shapely.geometry import LineString, shape

ASSETS = Path(__file__).resolve().parents[2] / "assets/data"
SOURCE = "国土地理院ベクトルタイル提供実験（https://maps.gsi.go.jp/development/vt.html）を加工して作成"
# 桜川の河道掘削後を想定した表示用の補正。旧中州の内部点（経度、緯度）と面積 m²。
# 土浦橋上流の B・C だけが対象。工事後の水際は未確認。詳細は COURSE_PROPOSAL.md。
PROVISIONAL_ISLETS = (
    (140.1850736, 36.0808102, 2625),
    (140.1862671, 36.0797780, 1855),
    (140.1888124, 36.0789030, 1904),
)
TILES = "https://cyberjapandata.gsi.go.jp/xyz/experimental_bvmap"
GROUPS = (
    "navigableWaters",
    "mooringAreas",
    "harborAreas",
    "turningAreas",
    "channelCenterlines",
)
GRID_M = 250
# Allow 10 m for curvature, projection and coordinate rounding at the boundary.
MARGIN_M = 510
ZOOM = 16
N = 1 << ZOOM
EXTENT = 4096
ROADS = (2703, 2713, 2723, 2733)
RAILS = (2803, 2813, 2843)
LAYERS = {
    "waterarea": (5000,),
    "river": (5203,),
    "lake": (5233,),
    "landforma": (7401,),  # 湿地
    "road": ROADS,
    "railway": RAILS,
    "wstructurea": (5411,),  # 桟橋
    "structurel": (5514, 5515, 5532),  # せき、水門、透過水制
}


class Area:
    """Local metric plane consistent with RiverCamera's Earth radius."""

    def __init__(self, profile):
        points = [p for key in GROUPS for zone in profile[key] for p in zone["points"]]
        lon, lat = zip(*((p["lng"], p["lat"]) for p in points))
        self.sy = math.radians(1) * 6378137
        self.sx = self.sy * math.cos(math.radians((min(lat) + max(lat)) / 2))
        self.west = min(lon) - MARGIN_M / self.sx
        self.south = min(lat) - MARGIN_M / self.sy
        east = max(lon) + MARGIN_M / self.sx
        north = max(lat) + MARGIN_M / self.sy
        self.bounds = [round(v, 7) for v in (self.west, self.south, east, north)]
        self.width, self.height = self.xy(east, north)
        self.region = box(0, 0, self.width, self.height)
        self.decks = union_all(
            [
                Polygon([self.xy(p["lng"], p["lat"]) for p in area["points"]])
                for area in profile["dangerZoneBaselines"]
                if area["kind"] == "bridge"
            ]
        )
        self.banks = union_all(
            [
                LineString([self.xy(p["lng"], p["lat"]) for p in bank["points"]])
                for bank in profile["dangerZoneBaselines"]
                if bank["kind"] == "shore"
            ]
        )

    def xy(self, lon, lat):
        return (lon - self.west) * self.sx, (lat - self.south) * self.sy

    def tiles(self):
        def key(lon, lat):
            y = math.asinh(math.tan(math.radians(lat)))
            return int((lon + 180) / 360 * N), int((1 - y / math.pi) / 2 * N)

        w, s, e, n = self.bounds
        x0, y0 = key(w, n)
        x1, y1 = key(e, s)
        return [(x, y) for x in range(x0, x1 + 1) for y in range(y0, y1 + 1)]

    def polygons(self, geom):
        # Snap after clipping so holes and tile boundaries survive JSON rounding.
        matrix = [1 / self.sx, 0, 0, 1 / self.sy, self.west, self.south]
        world = set_precision(affine_transform(geom, matrix), 1e-7)
        for poly in parts(world, "Polygon"):
            yield [
                [[round(x, 7), round(y, 7)] for x, y in ring.coords[:-1]]
                for ring in [poly.exterior, *poly.interiors]
            ]


def parts(geometry, kind):
    if geometry.is_empty:
        return
    if geometry.geom_type == kind:
        yield geometry
    else:
        for child in getattr(geometry, "geoms", ()):
            yield from parts(child, kind)


def fetch(key, cache):
    tx, ty = key
    path = cache / f"{ZOOM}_{tx}_{ty}.pbf" if cache else None
    if path and path.exists():
        return path.read_bytes()
    for i in range(3):
        try:
            with urlopen(f"{TILES}/{ZOOM}/{tx}/{ty}.pbf", timeout=30) as response:
                data = response.read()
            if data.startswith(b"\x1f\x8b"):
                data = gzip.decompress(data)
            if not data:
                raise ValueError(f"empty tile {tx}/{ty}")
            if path:
                path.write_bytes(data)
            return data
        except OSError:
            if i == 2:
                raise
            time.sleep(2**i)


def collect(area, cache, layers=LAYERS):
    features = defaultdict(list)
    keys = area.tiles()
    if cache:
        cache.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(max_workers=3) as pool:
        for (tx, ty), data in zip(keys, pool.map(lambda k: fetch(k, cache), keys)):

            def to_meters(x, y, tx=tx, ty=ty):
                lon = (tx + x / EXTENT) / N * 360 - 180
                lat = math.degrees(
                    math.atan(math.sinh(math.pi * (1 - 2 * (ty + y / EXTENT) / N)))
                )
                return area.xy(lon, lat)

            tile = mapbox_vector_tile.decode(
                data, default_options={"y_coord_down": True, "transformer": to_meters}
            )
            if not tile:
                raise ValueError(f"no layers in tile {tx}/{ty}")
            for layer, codes in layers.items():
                if layer not in tile:
                    continue
                if tile[layer]["extent"] != EXTENT:
                    raise ValueError(f"unexpected extent in {layer} {tx}/{ty}")
                for obj in tile[layer]["features"]:
                    prop = obj["properties"]
                    if codes is None or prop["ftCode"] in codes:
                        geom = shape(obj["geometry"])
                        if geom.intersects(area.region):
                            features[prop["ftCode"]].append((make_valid(geom), prop))
    print(f"Z{ZOOM}: {len(keys)} tiles", {k: len(v) for k, v in features.items()})
    return features


def provisional_land(area, land):
    """格子分割前の独立した旧中州のみを水面に戻す。地形更新時は再判定する。"""
    keep = list(parts(land, "Polygon"))
    for lon, lat, expected in PROVISIONAL_ISLETS:
        point = Point(area.xy(lon, lat))
        target = next((p for p in keep if p.contains(point)), None)
        if target is None or abs(target.area - expected) > 5:
            raise ValueError(f"旧中州の位置または面積が変化（経度 {lon}、緯度 {lat}）")
        keep.remove(target)
    return MultiPolygon(keep)


def cells(area, surface):
    for x in range(0, math.ceil(area.width), GRID_M):
        for y in range(0, math.ceil(area.height), GRID_M):
            cell = box(x, y, x + GRID_M, y + GRID_M)
            yield from area.polygons(surface.intersection(cell))


def bank_surfaces(area, features, land):
    # 護岸の幅は表示用の1.5m。登録護岸はbanks.dartの法面（11m）を優先する。
    lines = [g for code in (5203, 5233) for g, _ in features[code]]
    shore = line_merge(union_all(lines, grid_size=0.01)).intersection(area.region)
    wetland = union_all([g for g, _ in features[7401]], grid_size=0.01)
    if shore.is_empty or wetland.is_empty:
        raise ValueError("river/lake or wetland missing")
    # 緯度経度の丸め（各点最大8mm）を見込み、描画面は陸側へ2cm控える。
    inland = land.buffer(-0.02, join_style="bevel")
    known = area.banks.buffer(11.05)
    edges = shore.difference(known)
    ribbon = edges.simplify(0.25).buffer(1.5, cap_style="flat", join_style="bevel")
    ribbon = ribbon.simplify(0.18).intersection(inland).difference(known)
    marsh = wetland.intersection(land)
    print(f"shore {shore.length:.1f} m, added {edges.length:.1f} m, wetland {marsh.area:.1f} m2")
    return {
        "wetlands": list(cells(area, marsh.intersection(inland))),
        "embankments": list(cells(area, ribbon)),
    }


def decks(features, water, known):
    # Width is the measured carriageway width. Otherwise use a representative
    # value for its rnkWidth class, or 4.5 m per rail track.
    widths = {0: 2, 1: 4, 2: 9, 3: 16, 4: 22}
    for code in ROADS + RAILS:
        for axis, prop in features[code]:
            if axis.distance(known) < 5 or not axis.intersects(water):
                continue
            width = (
                4.5
                if code in RAILS
                else prop.get("Width") or widths.get(prop.get("rnkWidth"), 5)
            )
            # Resolve overpasses to the spans over water, with short abutments.
            span = axis.intersection(water.buffer(2))
            yield span.buffer(width / 2, cap_style="flat")


def works(features):
    for pier, _ in features[5411]:
        yield pier
    for code in (5514, 5515, 5532):
        merged = line_merge(union_all([g for g, _ in features[code]], grid_size=0.01))
        for line in parts(merged, "LineString"):
            yield Polygon(line) if line.is_ring else line.buffer(0.5, cap_style="flat")


def outlines(area, geometries):
    merged = union_all(list(geometries), grid_size=0.01).intersection(area.region)
    return [p[0] for p in area.polygons(merged.simplify(0.25))]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache-dir", type=Path)
    args = parser.parse_args()
    profile = json.loads(
        (ASSETS / "sakuragawa_obstacles.json").read_text(encoding="utf-8")
    )
    area = Area(profile)
    features = collect(area, args.cache_dir)
    # Union removes overlapping tile buffers. Simplify before cutting adjacent cells.
    water = union_all([g for g, _ in features[5000]], grid_size=0.01)
    water = water.intersection(area.region).simplify(0.3)
    if water.is_empty:
        raise ValueError("waterarea missing")
    land = provisional_land(area, area.region.difference(water))
    doc = {
        "version": 1,
        "bounds": area.bounds,
        "source": SOURCE + "。土浦橋上流の旧中州3か所を暫定的に水面として表示。",
        "land": list(cells(area, land)),
        **bank_surfaces(area, features, land),
        "bridges": outlines(area, decks(features, water, area.decks)),
        "works": outlines(area, works(features)),
    }
    out = ASSETS / "river_landscape.json"
    out.write_text(
        json.dumps(doc, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
        + "\n",
        encoding="utf-8",
        newline="\n",
    )
    print(
        area.bounds,
        {k: len(doc[k]) for k in ("land", "wetlands", "embankments", "bridges", "works")},
        out.stat().st_size,
    )


if __name__ == "__main__":
    main()
