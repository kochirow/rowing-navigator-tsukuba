"""Blender headless build. See tool/river_scene/README.md for inputs and units."""

import argparse
import json
import math
import struct
import sys
from pathlib import Path

import bpy
from mathutils import Vector

ASSETS = Path(__file__).resolve().parents[2] / "assets" / "data"
# 国土地理院ベクトルタイル Z16 で橋の道路・鉄道中心線を抽出。
# 登録四隅の重心から両端までの東・北の距離(m)。道路橋の全長と全幅は国交省点検表。
# 水面からの高さは、全橋で共通の表示基準。各部の厚さと高欄の寸法は模式値。
SITES = {
    "suigo": (138, 23.8, (25.3, 66.5), (-27.2, -58.6)),
    "railway": (119, 16.4, (18.9, 51.6), (-27.6, -58.1)),
    "sakuragawa": (111.5, 16.8, (29.8, 48.1), (-33.5, -53.3)),
    "nioi": (117, 6.3, (14.8, 58.8), (-16.8, -55.2)),
    "zenigame": (107, 9.8, (19.8, 26.2), (-35.0, -47.5)),
    "tsuchiura": (105, 16.8, (21.1, 31.1), (-36.2, -52.5)),
    "gakuen": (160, 18.8, (94.6, 26.8), (-60.0, -14.0)),
}
# sRGB. 橋桁は低彩度に揃え、画面上の警告と航路の色を優先する。
SLAB, ROAD, CURB, TRIM = 0xD5DFE1, 0x879AA4, 0xE7EFF0, 0x506A78
PIER, CAP, STEEL, TRACK = 0xA9BAC0, 0x7894A1, 0x364F63, 0x5D717C
WHITE, GREEN, BLUE, RUST = 0xF4F3E4, 0x468177, 0x3D7396, 0x985E58


class Model:
    def __init__(self, site, row):
        self.site = site
        length, self.width, a, b = SITES[site]
        self.half = length / 2
        self.u = (Vector(b) - Vector(a)).normalized()
        self.v = Vector((-self.u.y, self.u.x))
        self.center = (Vector(a) + Vector(b)) / 2
        self.objects = []
        self.materials = {}
        self.points = row["points"][:4]
        self.lat, self.lon = [
            sum(p[k] for p in self.points) / 4 for k in ("lat", "lng")
        ]
        self.sy = math.radians(1) * 6378137
        self.sx = self.sy * math.cos(math.radians(self.lat))
        scene = bpy.context.scene
        scene.unit_settings.system = "METRIC"
        scene.name = row["name"]
        scene["bridge_id"] = row["id"]
        scene["origin_lat"] = self.lat
        scene["origin_lon"] = self.lon
        scene["vertical_datum"] = "Visual water level 0 m, nominal deck 5 m"
        scene["plan_source"] = (
            "GSI experimental BVMap Z16 + MLIT bridge inspection, see README"
        )
        self.parts = {}

    def material(self, rgb):
        if rgb not in self.materials:
            mat = bpy.data.materials.new(f"Silk-{rgb:06X}")
            mat["rgb"] = rgb
            mat.diffuse_color = [
                ((c / 255 + 0.055) / 1.055) ** 2.4 for c in rgb.to_bytes(3, "big")
            ] + [1]
            self.materials[rgb] = mat
        return self.materials[rgb]

    def prism(self, part, xy, z, top, side, roof=None, lod=0):
        # 同一部材ごとにメッシュをまとめ、編集可能な区分を残す。
        key = (part, lod)
        vs, fs, colors = self.parts.setdefault(key, ([], [], []))
        offset = len(vs)
        n = len(xy)
        vs.extend((p.x, p.y, h) for h in (z, top) for p in xy)
        for i in range(n):
            j = (i + 1) % n
            fs.append((offset + i, offset + j, offset + n + j, offset + n + i))
            colors.append(side)
        fs.extend(
            [
                tuple(range(offset + n, offset + 2 * n)),
                tuple(reversed(range(offset, offset + n))),
            ]
        )
        colors.extend([roof or side, STEEL])

    def box(self, part, start, end, y, width, z, top, side, roof=None, lod=0):
        a, b = y - width / 2, y + width / 2
        self.prism(
            part,
            [
                self.center + self.u * x + self.v * t
                for x, t in [(start, a), (end, a), (end, b), (start, b)]
            ],
            z,
            top,
            side,
            roof,
            lod,
        )

    def beam(self, part, y, width, z, top, rgb, roof=None, lod=0):
        self.box(part, -self.half, self.half, y, width, z, top, rgb, roof, lod)

    def railing(self, y, rgb, spacing, height=1.05, foot=5.12, layers=1):
        self.beam("Parapet", y, 0.31, foot - 0.15, foot + 0.15, CAP, CURB, 1)
        for i in range(layers):
            level = foot + height - i * 0.36
            self.beam(
                "Handrail", y, 0.17, level - 0.14, level, rgb, lod=1 if i == 0 else 2
            )
        count = math.ceil(self.half * 2 / spacing)
        for i in range(count + 1):
            x = (2 * i / count - 1) * (self.half - 0.15)
            self.box(
                "Posts", x - 0.086, x + 0.086, y, 0.15, foot, foot + height, rgb, lod=2
            )

    def road(self, rgb, walk, *, divider=True, width=None, bottom=4.15):
        w = width or self.width
        self.beam("Girder web", 0, w - 0.85, bottom, 4.83, rgb)
        self.beam(
            "Lower flange", 0, w - 0.55, bottom - 0.11, bottom + 0.08, STEEL, lod=1
        )
        self.beam("Deck slab", 0, w, 4.78, 5, SLAB, ROAD)
        if divider:
            self.beam("Center marking", 0, 0.14, 5, 5.02, WHITE, lod=1)
        for sign in (-1, 1):
            self.beam("Footway", sign * (w - walk) / 2, walk, 5, 5.16, CAP, SLAB, 1)
            self.beam("Kerb", sign * (w / 2 - walk), 0.23, 5, 5.2, CURB, lod=1)
            self.beam(
                "Edge marking", sign * (w / 2 - walk - 0.4), 0.17, 5, 5.02, WHITE, lod=2
            )

    def piers(self, obstacles):
        # アプリでは現在の補正を反映できるよう橋脚を登録ポリゴンから描画する。
        for item in obstacles:
            if item["kind"] != "bridgePier":
                continue
            pts = [
                Vector(
                    ((p["lng"] - self.lon) * self.sx, (p["lat"] - self.lat) * self.sy)
                )
                for p in item["points"]
            ]
            if (sum(pts, Vector((0, 0))) / len(pts)).length > self.half + 2:
                continue
            if sum(a.cross(b) for a, b in zip(pts, pts[1:] + pts[:1])) < 0:
                pts.reverse()
            self.prism("Reference " + item["id"], pts, 0, 4.2, PIER, CAP, -1)

    def finish(self):
        for (part, lod), (vs, fs, colors) in self.parts.items():
            mesh = bpy.data.meshes.new(part)
            mesh.from_pydata(vs, [], fs)
            if mesh.validate():
                raise ValueError(part)
            slots = list(dict.fromkeys(colors))
            for rgb in slots:
                mesh.materials.append(self.material(rgb))
            for face, rgb in zip(mesh.polygons, colors, strict=True):
                face.material_index = slots.index(rgb)
            mesh.update()
            obj = bpy.data.objects.new(part, mesh)
            obj["lod"] = lod
            bpy.context.scene.collection.objects.link(obj)
            self.objects.append(obj)
        for screen in bpy.data.screens:
            for area in screen.areas:
                if area.type == "VIEW_3D":
                    space = area.spaces.active
                    space.shading.color_type = "MATERIAL"
                    space.overlay.show_overlays = False
                    space.region_3d.view_distance = self.half * 1.85
                    space.region_3d.view_rotation = Vector(
                        (-0.55, -0.82, -0.42)
                    ).to_track_quat("-Z", "Y")


def suigo(m):
    # 車道橋の両側に独立した歩道橋。
    m.road(0x597B87, 0.68, width=16)
    for s in (-1, 1):
        m.beam("Walkway girder", 10.15 * s, 2.82, 4.18, 4.91, CAP)
        m.beam("Separate footbridge", 10.15 * s, 3.5, 4.87, 5.14, SLAB, CURB)
        m.railing(s * 11.75, TRIM, 5.5)
        m.beam("Inner rail", 8.28 * s, 0.25, 5.08, 5.8, SLAB, lod=1)


def railway(m):
    # 3本の地理院線形に沿って並ぶ鉄道桁、レール、架線門型柱。
    for y in (-5.4, 0, 6.8):
        m.beam("Plate girder", y, 4.42, 4, 5.04, BLUE, TRACK)
        m.beam("Sleepers", y, 2.6, 5.04, 5.14, TRACK, STEEL, 1)
        for side in (-1, 1):
            m.beam("Rail", y + side * 0.535, 0.18, 5.14, 5.34, 0x97ACB7, 0x97ACB7, 1)
            m.beam("Girder rim", y + side * 2.17, 0.24, 4.94, 5.08, BLUE, CAP, 1)
        m.beam("Catenary", y, 0.08, 10.14, 10.23, TRACK, lod=2)
    for x in (-50, -17, 17, 50):
        for side in (-1, 1):
            m.box("Mast", x - 0.18, x + 0.18, 0.7 + side * 8.7, 0.38, 4.84, 11.44, TRIM)
        m.box("Gantry", x - 0.21, x + 0.21, 0.7, 17.9, 11, 11.46, TRIM, SLAB)


def sakuragawa(m):
    m.road(RUST, 2.1)
    for s in (-1, 1):
        m.railing(8.22 * s, GREEN, 4.25, layers=2)
        for x in (-18.58, 18.58):
            m.box(
                "Fascia joint", x - 0.16, x + 0.16, s * 8, 0.24, 4.1, 4.83, STEEL, lod=1
            )


def nioi(m):
    m.beam("Footbridge", 0, 6.3, 4.12, 5, 0x789796, SLAB)
    for s in (-1, 1):
        m.railing(3 * s, 0x395F61, 3.8, layers=2, foot=5)
        for x in (-19.5, 19.5):
            m.box("Overlook", x - 2.1, x + 2.1, 3.7 * s, 1.5, 4.58, 5, CAP, CURB)
            m.box("Balcony rail", x - 2.1, x + 2.1, 4.4 * s, 0.16, 5, 6.05, TRIM, SLAB)
            for j in (-2, 2):
                m.box(
                    "Balcony return",
                    x + j - 0.1,
                    x + j + 0.1,
                    3.7 * s,
                    1.5,
                    5,
                    6.05,
                    TRIM,
                    SLAB,
                    1,
                )


def zenigame(m):
    m.road(0x577B90, 1.35, divider=False)
    for s in (-1, 1):
        m.railing(s * 4.75, TRIM, 4.8, height=0.91)
        for x in (-17.8, 17.8):
            m.box(
                "Web stiffener",
                x - 0.75,
                x + 0.75,
                s * 4.4,
                0.49,
                4.08,
                4.75,
                CAP,
                lod=1,
            )


def tsuchiura(m):
    m.road(GREEN, 2.65, bottom=3.87)
    for s in (-1, 1):
        m.railing(8.22 * s, 0x366C68, 4.9, layers=2)
        m.beam("Green belt", 8.34 * s, 0.16, 4.82, 5.03, 0x76A997, lod=1)
        m.beam("Walkway divider", 5.83 * s, 0.2, 5.12, 5.69, CURB, lod=1)


def gakuen(m):
    m.road(0x617886, 2.05, divider=False, bottom=3.78)
    m.beam("Median", 0, 1, 5, 5.48, CAP, CURB)
    for s in (-1, 1):
        m.beam("Lane separator", s * 3.86, 0.14, 5, 5.02, WHITE, lod=1)
        m.beam("Parapet", s * 9.22, 0.36, 5.12, 5.9, SLAB, CURB)
        m.railing(s * 9.19, TRIM, 7, foot=5.68, height=0.54)


def export(m, out):
    # 上から見える面をBlenderの編集済みメッシュから抽出。上部部材を後から重ねる。
    faces, points, palette = [], {}, {}
    for obj in m.objects:
        if obj["lod"] < 0:
            continue
        mesh = obj.data
        for f in mesh.polygons:
            if f.normal.z < -0.01:
                continue
            rgb = mesh.materials[f.material_index]["rgb"]
            assert len(f.vertices) == 4
            faces.append(
                (obj["lod"], f.center.z, rgb, [mesh.vertices[i].co for i in f.vertices])
            )
    quads = []
    for lod, height, rgb, vertices in sorted(faces, key=lambda x: x[0]):
        color = palette.setdefault(rgb, len(palette))
        ids = []
        for v in vertices:
            pt = (*[round(t * 100) for t in v], color)
            ids.append(points.setdefault(pt, len(points)))
        quads.append((height, lod, *ids))
    name = ("bridge_" + m.site).encode()
    out.write(struct.pack("<B", len(name)) + name)
    out.write(
        struct.pack(
            "<8i", *(round(p[k] * 1e7) for p in m.points for k in ("lat", "lng"))
        )
    )
    out.write(struct.pack("<BHH", len(palette), len(points), len(quads)))
    for color in palette:
        out.write(struct.pack("<I", 0xFF000000 | color))
    for p in points:
        out.write(struct.pack("<hhhB", *p))
    for _, *face in sorted(quads, key=lambda q: q[0]):
        out.write(struct.pack("<B4H", *face))
    print(
        m.site,
        "vertices",
        len(points),
        "quads",
        len(quads),
        "reference piers",
        sum(obj["lod"] < 0 for obj in m.objects),
    )


def main():
    args = argparse.ArgumentParser()
    args.add_argument("--blend-dir", type=Path)
    args.add_argument("--asset", type=Path, default=ASSETS / "river_bridges.mesh")
    opt = args.parse_args(sys.argv[sys.argv.index("--") + 1 :])
    if opt.blend_dir:
        opt.blend_dir.mkdir(exist_ok=True, parents=True)
    data = json.loads((ASSETS / "sakuragawa_obstacles.json").read_text(encoding="utf8"))
    rows = {r["id"]: r for r in data["dangerZoneBaselines"] if r["kind"] == "bridge"}
    builders = [suigo, railway, sakuragawa, nioi, zenigame, tsuchiura, gakuen]
    assert set(rows) == {"bridge_" + fn.__name__ for fn in builders}
    import io

    result = io.BytesIO(b"")
    result.write(b"RBR1" + bytes([len(rows)]))
    for fn in builders:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        key = "bridge_" + fn.__name__
        m = Model(fn.__name__, rows[key])
        fn(m)
        m.piers(data["obstacles"])
        m.finish()
        if opt.blend_dir:
            bpy.context.preferences.filepaths.save_version = 0
            bpy.ops.wm.save_as_mainfile(
                filepath=str(opt.blend_dir.resolve() / (key + ".blend")), compress=True
            )
        export(m, result)
    opt.asset.write_bytes(result.getvalue())


if __name__ == "__main__":
    main()
