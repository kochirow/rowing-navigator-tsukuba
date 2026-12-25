# /// script
# requires-python = ">=3.11"
# dependencies = ["pillow==13.0.0"]
# ///
"""桜川・霞ヶ浦の表示用標高を国土地理院の標高タイルから作成する。

uv run --script tool/river_scene/build_river_elevation.py
river_landscape.json の範囲から各方向に近景3 km、遠景25 kmを追加。
近景はDEM5Aのズーム13を40 m間隔、遠景はDEM10Bのズーム11を200 m間隔で標本化。
元のPNGタイルは build/gsi-elevation に保存し、再生成時は同じタイルを使う。
出典 国土地理院 標高タイル（DEM5A・DEM10B）を加工して作成。
https://maps.gsi.go.jp/development/ichiran.html#dem
https://maps.gsi.go.jp/development/demtile.html
https://maps.gsi.go.jp/development/hyokochi.html
標高は東京湾平均海面基準。水面の表示と水域判定は描画側で行う。
https://www.gsi.go.jp/sokuchikijun/datum-main.html

REL1 に近景・遠景の順で2層を格納。各層は <HH4d（列数、行数、西端、
南端、経度間隔、緯度間隔。角度は度）と南西端から東へ、次の行は北へ
進む符号付き16ビット標高値（リトルエンディアン、0.1 m単位、欠損 -32768）。
"""

import argparse
import io
import json
import math
import struct
import time
from functools import cache
from pathlib import Path
from urllib.request import urlopen

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "assets/data"
BASE = "https://cyberjapandata.gsi.go.jp/xyz"
MISSING = -32768
LAYERS = (("dem5a_png", 13, 3000, 40), ("dem_png", 11, 25000, 200))


def decode(data):
    with Image.open(io.BytesIO(data), formats=["PNG"]) as image:
        if image.size != (256, 256) or image.mode != "RGB":
            raise ValueError(f"unexpected DEM tile: {image.size}, {image.mode}")
        return image.tobytes()


@cache
def tile(folder, layer, x, y):
    path = folder / layer / str(x) / f"{y}.png"
    if path.exists():
        return decode(path.read_bytes())
    for attempt in range(3):
        try:
            with urlopen(f"{BASE}/{layer}/{x}/{y}.png", timeout=20) as response:
                data = response.read()
            pixels = decode(data)
            break
        except OSError:
            if attempt == 2:
                raise
            time.sleep(1 + attempt)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return pixels


def height_cm(folder, layer, x, y):
    rgb = tile(folder, layer, x // 256, y // 256)
    i = ((y % 256) * 256 + x % 256) * 3
    n = (rgb[i] << 16) | (rgb[i + 1] << 8) | rgb[i + 2]
    if n == 0x800000:
        return None
    return n - 0x1000000 if n > 0x800000 else n


def sample(folder, layer, u, v):
    # 周囲4画素の中心間で双線形補間。水域等の欠損にまたがる格子点は欠損とする。
    x, y = math.floor(u), math.floor(v)
    a = height_cm(folder, layer, x, y)
    b = height_cm(folder, layer, x + 1, y)
    c = height_cm(folder, layer, x, y + 1)
    d = height_cm(folder, layer, x + 1, y + 1)
    if None in (a, b, c, d):
        return MISSING
    upper = a + (b - a) * (u - x)
    lower = c + (d - c) * (u - x)
    return round((upper + (lower - upper) * (v - y)) / 10)


def grid(folder, bounds, source, zoom, margin, step):
    w, s, e, n = bounds
    lon, lat = (w + e) / 2, (s + n) / 2
    dy = math.degrees(step / 6378137)  # RiverCamera と同じ局所平面
    dx = dy / math.cos(math.radians(lat))
    cols = math.ceil((e - w) / dx + 2 * margin / step) + 1
    rows = math.ceil((n - s) / dy + 2 * margin / step) + 1
    west, south = lon - dx * (cols - 1) / 2, lat - dy * (rows - 1) / 2
    layer = f"{source}/{zoom}"
    pixels = 256 << zoom
    xs = [(west + i * dx + 180) / 360 * pixels - 0.5 for i in range(cols)]
    heights = []
    for j in range(rows):
        angle = math.radians(south + j * dy)
        v = (1 - math.asinh(math.tan(angle)) / math.pi) * pixels / 2 - 0.5
        heights.extend(sample(folder, layer, u, v) for u in xs)
    valid = [h for h in heights if h != MISSING]
    if not valid:
        raise ValueError(f"empty DEM layer: {layer}")
    print(
        layer,
        f"{cols}×{rows}",
        f"{min(valid) / 10}〜{max(valid) / 10} m",
        f"missing {len(heights) - len(valid)}",
    )
    header = struct.pack("<HH4d", cols, rows, west, south, dx, dy)
    return header + struct.pack(f"<{len(heights)}h", *heights)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache-dir", type=Path, default=ROOT / "build/gsi-elevation")
    args = parser.parse_args()
    bounds = json.loads((ASSETS / "river_landscape.json").read_text("utf-8"))["bounds"]
    data = b"REL1" + b"".join(grid(args.cache_dir, bounds, *layer) for layer in LAYERS)
    output = ASSETS / "river_elevation.bin"
    output.write_bytes(data)
    print(output.name, len(data), "bytes")


if __name__ == "__main__":
    main()
